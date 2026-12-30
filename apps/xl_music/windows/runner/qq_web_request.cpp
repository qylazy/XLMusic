#include "qq_web_request.h"

#include <objbase.h>
#include <set>

namespace xl {
namespace {
constexpr char kPlaylist[] = "https://y.qq.com/n/ryqq_v2/playlist/";
constexpr char kTrack[] = "https://y.qq.com/n/ryqq_v2/songDetail/";

bool ItemId(const std::string& id, bool playlist) {
  if (id.empty()) return false;
  if (playlist) {
    return id.size() <= 20 && id[0] != '0' &&
           id.find_first_not_of("0123456789") == std::string::npos;
  }
  return id.size() <= 32 &&
         id.find_first_not_of(
             "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ") ==
             std::string::npos;
}

bool AccountKey(const std::string& key) {
  return key.size() == 66 && (key[0] == 'u' || key[0] == 'e') && key[1] == ':' &&
         key.find_first_not_of("0123456789abcdef", 2) == std::string::npos;
}

const std::set<std::string> kFailures{
    "unsupported",    "forbidden",     "not_found",
    "unavailable",    "web_changed",   "stream_not_authorized",
    "stream_missing", "stream_unsafe", "stream_invalid"};
}  // namespace

bool QqWebQuery::Parse(const Call& call) {
  const auto method = call.method_name();
  const auto args = call.arguments();
  if (Text(args, "provider") != "qq") return false;
  if (method == "qqLibraryPage") {
    section = Text(args, "section");
    offset = Number(args, "offset", -1);
    limit = Number(args, "limit", -1);
    if (limit < 1 || limit > 100 || offset < 0 || offset > INT_MAX - limit) return false;
    if (section == "tracks") {
      auto url = Text(args, "playlistId");
      if (url.rfind(kPlaylist, 0) != 0) return false;
      item = url.substr(sizeof(kPlaylist) - 1);
      return ItemId(item, true);
    }
    return !Find(args, "playlistId") &&
           (section == "favorites" || section == "playlists" || section == "daily");
  }
  if (method == "qqStreamUri") {
    section = "stream";
  } else if (method == "qqSetFavorite") {
    const auto value = std::get_if<bool>(Find(args, "favorite"));
    if (!value) return false;
    section = *value ? "favoriteAdd" : "favoriteRemove";
  } else {
    return false;
  }
  item = Text(args, "trackId");
  if (item.rfind(kTrack, 0) == 0) item.erase(0, sizeof(kTrack) - 1);
  return ItemId(item, false);
}

bool QqWebRequest::PersonalPage(std::wstring url) {
  if (!url.empty() && url.back() == L'/') url.pop_back();
  for (auto root :
       {L"https://y.qq.com/n/ryqq/profile", L"https://y.qq.com/n/ryqq_v2/profile"}) {
    if (url.rfind(root, 0) != 0) continue;
    const auto path = url.substr(wcslen(root));
    return path.empty() || path == L"/create" || path == L"/like/song" ||
           path == L"/like/playlist";
  }
  return false;
}

std::wstring QqWebRequest::Start(const std::wstring& url, const QqWebQuery& query,
                                 Reply reply) {
  if (!PersonalPage(url) || (query.section != "verify" && owner_.empty()) ||
      (!owner_.empty() && url_ != url)) {
    reply->Error("web_changed", "官网页面已变化，请重新扫码");
    return {};
  }
  if (pending_) {
    reply->Error("busy", "请等待当前官网操作完成");
    return {};
  }
  GUID nonce{};
  wchar_t word[40]{};
  if (FAILED(CoCreateGuid(&nonce)) || !StringFromGUID2(nonce, word, 40)) {
    reply->Error("unavailable", "无法开始官网操作");
    return {};
  }
  url_ = url;
  section_ = query.section;
  ticket_ = std::wstring(word + 1, 36);
  pending_ = std::move(reply);
  return ticket_;
}

void QqWebRequest::Cancel(const char* code) {
  if (auto reply = std::move(pending_)) reply->Error(code, "QQ 音乐官网暂时无法提供此内容");
}

void QqWebRequest::Invalidate() {
  owner_.clear();
  url_.clear();
  Cancel("web_changed");
}

void QqWebRequest::Receive(const std::wstring& origin, const std::wstring& current,
                           const std::string& message) {
  if (!pending_ || origin != url_) return;
  if (current != url_) return Invalidate();
  if (message.size() > 1048576 || message.find('\0') != std::string::npos ||
      message.find('|') != 36 || Wide(message.substr(0, 36)) != ticket_)
    return;
  const auto boundary = message.find('|', 37);
  if (boundary == std::string::npos || boundary > 70) return;
  const auto end = message.find('|', boundary + 1);
  if (end == std::string::npos || end - boundary > 67) return;
  const auto status = message.substr(37, boundary - 37);
  const auto key = message.substr(boundary + 1, end - boundary - 1);
  const auto data = message.substr(end + 1);
  if (section_ == "verify" &&
      (status == "loading" || status == "not_signed_in" || status == "expired")) {
    owner_.clear();
    auto reply = std::move(pending_);
    return reply->Success(
        Value(Map{{Value("xlWebsiteEvidence"), Value("{\"loading\":true}")}}));
  }
  if (status == "web_changed") return Invalidate();
  if (status != "ok") return Cancel(kFailures.count(status) ? status.c_str() : "unavailable");
  if (!AccountKey(key) || (!owner_.empty() && Wide(key) != owner_)) return Invalidate();
  auto reply = std::move(pending_);
  if (section_ == "verify") {
    owner_ = Wide(key);
    return reply->Success(Value(Map{{Value("xlWebsiteEvidence"), Value(data)},
                                    {Value("verifiedAccountKey"), Value(key)}}));
  }
  if (section_ == "stream") {
    return reply->Success(Value(Map{{Value("xlQqPlayback"), Value(data)}}));
  }
  if (section_ == "favoriteAdd" || section_ == "favoriteRemove") return reply->Success();
  reply->Success(Value(Map{{Value("xlQqPage"), Value(data)}}));
}

bool QqWebRequest::CheckPolicy() {
  return PersonalPage(L"https://y.qq.com/n/ryqq_v2/profile/like/song") &&
         !PersonalPage(L"https://y.qq.com/n/ryqq_v2/profile?user=example") &&
         !PersonalPage(L"https://example.org/n/ryqq_v2/profile") && !AccountKey("u:") &&
         !ItemId("../1", true) && !ItemId("x?y", false);
}
}  // namespace xl
