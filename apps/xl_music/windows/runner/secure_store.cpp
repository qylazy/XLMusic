#include "secure_store.h"

#include <shlobj.h>
#include <shellapi.h>
#include <wincrypt.h>

#include <algorithm>
#include <map>
#include <charconv>
#include <set>
#include <string_view>

namespace xl {
namespace {
constexpr DWORD kLimit = 1024 * 1024;

bool MakeDirectory(const std::wstring& path) {
  if (CreateDirectoryW(path.c_str(), nullptr)) return true;
  const auto flags = GetFileAttributesW(path.c_str());
  return flags != INVALID_FILE_ATTRIBUTES && (flags & FILE_ATTRIBUTE_DIRECTORY) &&
         !(flags & FILE_ATTRIBUTE_REPARSE_POINT);
}

// DataBlob owns only the result buffers allocated by Windows.
struct DataBlob {
  DATA_BLOB value{};
  ~DataBlob() {
    if (value.pbData) {
      SecureZeroMemory(value.pbData, value.cbData);
      LocalFree(value.pbData);
    }
  }
};

bool Replace(const std::wstring& path, const DATA_BLOB& bytes) {
  std::wstring temp = path + L"." + std::to_wstring(GetCurrentProcessId()) + L".new";
  HANDLE out = CreateFileW(temp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                           FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (out == INVALID_HANDLE_VALUE) return false;
  DWORD n = 0;
  const bool ok = WriteFile(out, bytes.pbData, bytes.cbData, &n, nullptr) &&
                  bytes.cbData == n && FlushFileBuffers(out);
  CloseHandle(out);
  if (ok && MoveFileExW(temp.c_str(), path.c_str(),
                        MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
    return true;
  DeleteFileW(temp.c_str());
  return false;
}

bool Read(const std::wstring& path, DWORD* read_error, Bytes* output) {
  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE,
                            nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    *read_error = GetLastError();
    return false;
  }
  LARGE_INTEGER size{};
  bool ok = GetFileSizeEx(file, &size) && size.QuadPart > 0 && size.QuadPart < kLimit + 65536;
  if (ok) {
    DWORD n = 0;
    output->resize(static_cast<size_t>(size.QuadPart));
    ok = ReadFile(file, output->data(), static_cast<DWORD>(output->size()), &n, nullptr) &&
         n == output->size();
  }
  CloseHandle(file);
  return ok;
}

int Hex(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  return -1;
}

std::string Decode(std::string_view item) {
  std::string result;
  for (size_t i = 0; i < item.size(); i++) {
    if (item[i] == '%') {
      if (i + 2 >= item.size()) return {};
      const int hi = Hex(item[i + 1]), lo = Hex(item[i + 2]);
      if (hi < 0 || lo < 0) return {};
      result.push_back(static_cast<char>(hi * 16 + lo));
      i += 2;
    } else {
      result.push_back(item[i] == '+' ? ' ' : item[i]);
    }
  }
  return result;
}

bool AllowedUrl(const std::string& url, bool ai) {
  if (url.empty() || url.size() > 16384 ||
      std::any_of(url.begin(), url.end(), [](unsigned char c) {
        return c <= 32 || c >= 127 || c == '"' || c == '#' || c == '\\';
      }))
    return false;
  if (ai && url == "https://chatgpt.com/settings/usage") return true;
  if (!ai && (url == "https://developer.spotify.com/dashboard" ||
              url == "https://www.spotify.com/account/apps/"))
    return true;
  const std::string prefix = ai ? "https://auth.openai.com/api/accounts/authorize?"
                                : "https://accounts.spotify.com/authorize?";
  if (url.rfind(prefix, 0) != 0) return false;
  std::map<std::string, std::string> params;
  std::string_view query(url);
  query.remove_prefix(prefix.size());
  while (!query.empty()) {
    auto end = query.find('&');
    auto pair = query.substr(0, end);
    auto eq = pair.find('=');
    if (eq == std::string_view::npos || eq == 0) return false;
    std::string key(pair.substr(0, eq));
    if (key.find_first_not_of("abcdefghijklmnopqrstuvwxyz_0123456789") != std::string::npos ||
        !params.emplace(key, Decode(pair.substr(eq + 1))).second)
      return false;
    if (end == std::string_view::npos) break;
    query.remove_prefix(end + 1);
  }
  const auto& redirect = params["redirect_uri"];
  const std::string local = "http://127.0.0.1:";
  if (redirect.rfind(local, 0) != 0 || params["response_type"] != "code" ||
      params["code_challenge_method"] != "S256" || params["code_challenge"].empty() ||
      params["state"].empty() || params["client_id"].empty())
    return false;
  const auto end = redirect.find('/', local.size());
  if (end == std::string::npos ||
      redirect.substr(end) != (ai ? "/auth/callback" : "/callback"))
    return false;
  unsigned port = 0;
  auto value = std::from_chars(redirect.data() + local.size(), redirect.data() + end, port);
  if (value.ec != std::errc{} || value.ptr != redirect.data() + end || !port || port > 65535)
    return false;
  if (!ai) return true;
  static const std::set<std::string> allowed = {"response_type",
                                                "client_id",
                                                "agent_name_hint",
                                                "id_token_hint",
                                                "ext_agent_host_id",
                                                "redirect_uri",
                                                "scope",
                                                "resource",
                                                "state",
                                                "nonce",
                                                "code_challenge_method",
                                                "code_challenge"};
  return std::all_of(params.begin(), params.end(),
                     [](const auto& pair) { return allowed.count(pair.first) != 0; }) &&
         params["resource"] == "https://api.openai.com/v1" && !params["nonce"].empty() &&
         params["ext_agent_host_id"].rfind("urn:uuid:", 0) == 0;
}
}  // namespace

bool OpenHttps(const std::string& url) {
  if (url.rfind("https://", 0) != 0) return false;
  auto target = Wide(url);
  if (target.empty()) return false;
  auto opened =
      ShellExecuteW(nullptr, L"open", target.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(opened) > 32;
}

SecureStore::SecureStore(bool verification) : verification_(verification) {
  if (verification) {
    wchar_t parent[MAX_PATH + 1]{}, temp[MAX_PATH + 1]{};
    const auto length = GetTempPathW(MAX_PATH, parent);
    if (length && length < MAX_PATH && GetTempFileNameW(parent, L"xlv", 0, temp) &&
        DeleteFileW(temp) && CreateDirectoryW(temp, nullptr))
      root_ = temp;
    return;
  }
  PWSTR base = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE, nullptr, &base)))
    return;
  std::wstring app = std::wstring(base) + L"\\XLMusic";
  CoTaskMemFree(base);
  if (MakeDirectory(app)) root_ = app;
}

SecureStore::~SecureStore() {
  if (verification_ && !root_.empty()) RemoveDirectoryW(root_.c_str());
}

bool SecureStore::Handle(const Call& call, Result* reply) const {
  const std::string& method = call.method_name();
  const auto args = call.arguments();
  const auto provider = Text(args, "provider");
  if (method == "aiOpenExternal" || method == "openExternal") {
    auto url = Text(args, "url");
    const bool ai = method == "aiOpenExternal";
    if ((!ai && provider != "spotify") || !AllowedUrl(url, ai)) {
      reply->Error("invalid_arguments", "Unexpected authorization destination");
    } else if (verification_ || !OpenHttps(url)) {
      reply->Error("web_open_failed", "Could not launch the browser");
    } else {
      reply->Success();
    }
    return true;
  }
  const bool ai = method.rfind("aiSecret", 0) == 0;
  if (!ai && method.rfind("secret", 0) != 0) return false;
  static const std::set<std::string> services = {
      "chatgpt",  "openai", "anthropic", "gemini",     "deepseek", "qwen",
      "moonshot", "zhipu",  "doubao",    "openrouter", "ollama",   "custom"};
  static const std::set<std::string> platforms = {"spotify", "qq",   "kugou",
                                                  "netease", "soda", "apple"};
  if (!(ai ? services : platforms).count(provider)) {
    reply->Error("invalid_arguments", "Unknown credential scope");
    return true;
  }
  std::string key = (ai ? "ai-" : "account-") + provider;
  const auto path = root_ + L"\\" + Wide(key) + L".dat";
  DATA_BLOB scope{static_cast<DWORD>(key.size()), reinterpret_cast<BYTE*>(key.data())};
  DataBlob output;
  if (root_.empty()) {
    reply->Error("keychain", "User storage unavailable");
  } else if (method == "aiSecretDelete" || method == "secretDelete") {
    if (DeleteFileW(path.c_str()) || GetLastError() == ERROR_FILE_NOT_FOUND)
      reply->Success();
    else
      reply->Error("keychain", "Could not remove the credential");
  } else if (method == "aiSecretWrite" || method == "secretWrite") {
    auto secret = Text(args, "value");
    if (secret.empty() || secret.size() > kLimit) {
      reply->Error("invalid_arguments", "Invalid credential");
      return true;
    }
    DATA_BLOB input{static_cast<DWORD>(secret.size()),
                    reinterpret_cast<BYTE*>(secret.data())};
    const bool ok = CryptProtectData(&input, L"XLMusic", &scope, nullptr, nullptr,
                                     CRYPTPROTECT_UI_FORBIDDEN, &output.value) &&
                    Replace(path, output.value);
    SecureZeroMemory(secret.data(), secret.size());
    if (ok)
      reply->Success();
    else
      reply->Error("keychain", "Could not protect the credential");
  } else if (method == "aiSecretRead" || method == "secretRead") {
    Bytes data;
    DWORD error = 0;
    if (!Read(path, &error, &data)) {
      if (error == ERROR_FILE_NOT_FOUND)
        reply->Success();
      else
        reply->Error("keychain", "Could not read the credential");
    } else {
      DATA_BLOB encrypted{static_cast<DWORD>(data.size()), data.data()};
      if (CryptUnprotectData(&encrypted, nullptr, &scope, nullptr, nullptr,
                             CRYPTPROTECT_UI_FORBIDDEN, &output.value)) {
        reply->Success(Value(std::string(reinterpret_cast<const char*>(output.value.pbData),
                                         output.value.cbData)));
      } else {
        reply->Error("keychain", "The current Windows account cannot unlock this credential");
      }
    }
  } else {
    reply->NotImplemented();
  }
  return true;
}
}  // namespace xl
