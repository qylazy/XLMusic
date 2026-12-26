#include "soda_client.h"

#include <windows.h>
#include <shlobj.h>
#include <softpub.h>
#include <wincrypt.h>
#include <wintrust.h>

#include <cstring>
#include <chrono>
#include <string>
#include <vector>

namespace xl {
namespace {
constexpr auto kUninstall =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\"
    L"{87285ABF-B326-46A4-B8BD-FFDD150917DE}_is1";
constexpr auto kLauncher = L"\\SodaMusicLauncher.exe";

bool LocalFolder(const std::wstring& path) {
  if (path.size() < 4 || path.size() >= MAX_PATH - wcslen(kLauncher) ||
      path.substr(1, 2) != L":\\" || path.find_first_of(L"\"/:\r\n", 2) != std::wstring::npos)
    return false;
  return GetDriveTypeW(path.substr(0, 3).c_str()) == DRIVE_FIXED;
}

// Check the signer of the chain that actually passed WinVerifyTrust. Never
// accept a matching certificate found somewhere else in the signed file.
template <typename T>
T Helper(const char* name) {
  auto module = GetModuleHandleW(L"wintrust.dll");
  auto proc = module ? GetProcAddress(module, name) : nullptr;
  T result = nullptr;
  static_assert(sizeof(result) == sizeof(proc));
  std::memcpy(&result, &proc, sizeof(result));
  return result;
}

bool Publisher(HANDLE state) {
  auto data =
      Helper<decltype(&WTHelperProvDataFromStateData)>("WTHelperProvDataFromStateData");
  auto signer =
      Helper<decltype(&WTHelperGetProvSignerFromChain)>("WTHelperGetProvSignerFromChain");
  if (!data || !signer || !state) return false;
  auto provider = data(state);
  auto chain = provider ? signer(provider, 0, FALSE, 0) : nullptr;
  if (!chain || !chain->csCertChain || !chain->pasCertChain || !chain->pasCertChain[0].pCert)
    return false;
  wchar_t name[160]{};
  char organization[] = szOID_ORGANIZATION_NAME;
  return CertGetNameStringW(chain->pasCertChain[0].pCert, CERT_NAME_ATTR_TYPE, 0,
                            organization, name, 160) > 1 &&
         std::wstring(name) == L"Douyin Vision Co., Ltd.";
}

bool Official(const std::wstring& path, HANDLE file) {
  WINTRUST_FILE_INFO info{};
  info.cbStruct = sizeof(info);
  info.hFile = file;
  info.pcwszFilePath = path.c_str();
  WINTRUST_DATA trust{};
  trust.cbStruct = sizeof(trust);
  trust.dwUIChoice = WTD_UI_NONE;
  trust.fdwRevocationChecks = WTD_REVOKE_WHOLECHAIN;
  trust.dwUnionChoice = WTD_CHOICE_FILE;
  trust.pFile = &info;
  trust.dwStateAction = WTD_STATEACTION_VERIFY;
  trust.dwProvFlags = WTD_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT;
  if (!file) trust.dwProvFlags |= WTD_CACHE_ONLY_URL_RETRIEVAL;  // Offline smoke test.
  GUID action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
  const bool ok = WinVerifyTrust(nullptr, &action, &trust) == ERROR_SUCCESS &&
                  Publisher(trust.hWVTStateData);
  trust.dwStateAction = WTD_STATEACTION_CLOSE;
  WinVerifyTrust(nullptr, &action, &trust);
  if (!ok) return false;

  DWORD ignored = 0;
  DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
  if (!size || size > 1024 * 1024) return false;
  std::vector<BYTE> bytes(size);
  void* name = nullptr;
  UINT length = 0;
  if (!GetFileVersionInfoW(path.c_str(), 0, size, bytes.data()) ||
      !VerQueryValueW(bytes.data(), L"\\StringFileInfo\\040904b0\\ProductName", &name,
                      &length) ||
      !name || !length)
    return false;
  return std::wstring(static_cast<const wchar_t*>(name), length - 1) == L"汽水音乐";
}

SodaLaunch Launch(std::wstring folder) {
  while (!folder.empty() && folder.back() == L'\\') folder.pop_back();
  if (!LocalFolder(folder)) return SodaLaunch::missing;
  auto path = folder + kLauncher;
  const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(12);
  // Keep the verified image open without write/delete sharing until launch.
  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                            OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (file == INVALID_HANDLE_VALUE) return SodaLaunch::missing;
  wchar_t finalPath[MAX_PATH + 4]{};
  BY_HANDLE_FILE_INFORMATION info{};
  auto length =
      GetFinalPathNameByHandleW(file, finalPath, MAX_PATH + 4, FILE_NAME_NORMALIZED);
  if (!length || length >= MAX_PATH + 4 ||
      _wcsicmp(finalPath, (L"\\\\?\\" + path).c_str()) != 0 ||
      !GetFileInformationByHandle(file, &info) ||
      (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)) ||
      !Official(path, file)) {
    CloseHandle(file);
    return SodaLaunch::untrusted;
  }
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  if (std::chrono::steady_clock::now() >= deadline) {
    CloseHandle(file);
    return SodaLaunch::failed;
  }
  PROCESS_INFORMATION process{};
  const BOOL opened = CreateProcessW(path.c_str(), nullptr, nullptr, nullptr, FALSE, 0,
                                     nullptr, folder.c_str(), &startup, &process);
  CloseHandle(file);
  if (!opened) return SodaLaunch::failed;
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return SodaLaunch::opened;
}
}  // namespace

SodaLaunch OpenSodaClient() {
  // Read only the install directory. Never execute an uninstall string or
  // command provided by the registry, a website or an account plugin.
  for (auto root : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
    for (DWORD view : {RRF_SUBKEY_WOW6464KEY, RRF_SUBKEY_WOW6432KEY}) {
      wchar_t value[MAX_PATH]{};
      DWORD size = sizeof(value);
      if (RegGetValueW(root, kUninstall, L"InstallLocation", RRF_RT_REG_SZ | view, nullptr,
                       value, &size) == ERROR_SUCCESS) {
        auto result = Launch(value);
        if (result != SodaLaunch::missing) return result;
      }
    }
  }
  wchar_t folder[MAX_PATH]{};
  if (FAILED(SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr, SHGFP_TYPE_CURRENT,
                              folder)))
    return SodaLaunch::missing;
  return Launch(std::wstring(folder) + L"\\Programs\\Soda Music");
}

bool CheckSodaClientPolicy() {
  wchar_t file[MAX_PATH]{};
  const auto size = GetModuleFileNameW(nullptr, file, MAX_PATH);
  return !LocalFolder(L"\\\\server\\Soda Music") && !LocalFolder(L"relative") &&
         !LocalFolder(L"C:\\Soda Music:other") && size > 0 && size < MAX_PATH &&
         !Official(file, nullptr);
}
}  // namespace xl
