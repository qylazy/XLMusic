#include "player_host.h"
#include "soda_client.h"

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>
#include <algorithm>
#include <chrono>
#include <mutex>
#include <thread>

namespace xl {
namespace {
using namespace winrt::Windows::Media::Control;
using Status = GlobalSystemMediaTransportControlsSessionPlaybackStatus;
using Manager = GlobalSystemMediaTransportControlsSessionManager;
constexpr UINT kPlayerResult = WM_APP + 36;

bool Matches(std::string const& provider, std::wstring id) {
  // Ignore browsers and similarly named third-party sessions. Never fall
  // back to the system default, which might belong to a different app.
  std::transform(id.begin(), id.end(), id.begin(), [](wchar_t c) {
    return static_cast<wchar_t>(c >= L'A' && c <= L'Z' ? c + 32 : c);
  });
  if (provider == "spotify") {
    return id == L"spotify.exe" || id.rfind(L"spotifyab.spotifymusic_zpdnekdrzrea0!", 0) == 0;
  }
  return provider == "apple" && (id == L"applemusic.exe" ||
                                 id.rfind(L"appleinc.applemusicwin_nzyj5cx40ttqa!", 0) == 0);
}

template <typename T>
T Await(const winrt::Windows::Foundation::IAsyncOperation<T>& task) {
  if (task.wait_for(std::chrono::seconds(5)) ==
      winrt::Windows::Foundation::AsyncStatus::Started) {
    task.Cancel();
    throw winrt::hresult_error(HRESULT_FROM_WIN32(ERROR_TIMEOUT));
  }
  return task.GetResults();
}

struct Response {
  std::string error;
  std::string message;
  Map body;
};

std::string Display(const winrt::hstring& value) {
  if (value.size() > 512) return {};
  auto text = winrt::to_string(value);
  text.erase(std::remove_if(text.begin(), text.end(),
                            [](unsigned char c) { return c < 32 || c == 127; }),
             text.end());
  return text;
}

Response Run(const std::string& provider, const std::string& method) {
  if (method == "openSodaClient") {
    switch (OpenSodaClient()) {
      case SodaLaunch::opened:
        return {};
      case SodaLaunch::missing:
        return {"not_found", "Soda Music is not installed", {}};
      case SodaLaunch::untrusted:
        return {"forbidden", "Could not verify the Soda Music signature", {}};
      case SodaLaunch::failed:
        return {"unavailable", "Could not start Soda Music", {}};
    }
  }
  const auto manager = Await(Manager::RequestAsync());
  for (const auto& session : manager.GetSessions()) {
    if (!Matches(provider, std::wstring(session.SourceAppUserModelId().c_str()))) continue;
    const auto playback = session.GetPlaybackInfo();
    if (!playback || playback.PlaybackStatus() == Status::Closed) continue;
    if (method == "desktopStatus" || method == "desktopConnect") {
      const auto status = playback.PlaybackStatus();
      Map body{{Value("state"), Value(status == Status::Playing  ? "playing"
                                      : status == Status::Paused ? "paused"
                                                                 : "stopped")},
               {Value("library"), Value(false)}};
      if (const auto props = Await(session.TryGetMediaPropertiesAsync())) {
        auto name = Display(props.Title());
        if (!name.empty()) {
          // System media sessions supply display metadata only. A display
          // item must never be treated as a catalog or a playable URI.
          body[Value("track")] =
              Value(Map{{Value("id"), Value("desktop:now")},
                        {Value("name"), Value(name)},
                        {Value("subtitle"), Value(Display(props.Artist()))},
                        {Value("album"), Value(Display(props.AlbumTitle()))}});
        }
      }
      return {"", "", std::move(body)};
    }
    bool ok = false;
    if (method == "desktopPause") ok = Await(session.TryPauseAsync());
    if (method == "desktopResume") ok = Await(session.TryPlayAsync());
    if (method == "desktopNext") ok = Await(session.TrySkipNextAsync());
    if (method == "desktopPrevious") ok = Await(session.TrySkipPreviousAsync());
    if (!ok) return {"unavailable", "播放器没有接受此操作", {}};
    return {};
  }
  return {"no_device", "请先在对应的 Windows 播放器中播放一首歌，再连接", {}};
}
}  // namespace

struct PlayerHost::Mailbox {
  std::mutex lock;
  HWND window = nullptr;
  std::map<WPARAM, Response> completed;
};

PlayerHost::PlayerHost(HWND window) : mailbox_(std::make_shared<Mailbox>()) {
  mailbox_->window = window;
}

PlayerHost::~PlayerHost() {
  std::lock_guard<std::mutex> guard(mailbox_->lock);
  mailbox_->window = nullptr;
}

void PlayerHost::Invoke(const Call& call, Reply reply) {
  const auto provider = Text(call.arguments(), "provider");
  const auto method = call.method_name();
  if (method != "openSodaClient" &&
      ((provider != "apple" && provider != "spotify") ||
       (method != "desktopConnect" && method != "desktopStatus" && method != "desktopPause" &&
        method != "desktopResume" && method != "desktopNext" &&
        method != "desktopPrevious"))) {
    return reply->Error("unsupported", "此播放器仅支持当前会话的播放控制");
  }
  if (replies_.size() >= 4) return reply->Error("busy", "正在等待播放器响应");
  const auto id = ++next_;
  replies_.emplace(id, std::move(reply));
  // WinRT waits must stay off the UI thread. Only the UI thread owns
  // Flutter replies. Late completions cannot access a destroyed engine.
  try {
    std::thread([box = mailbox_, id, provider, method]() {
      Response result;
      bool initialized = false;
      try {
        winrt::init_apartment();
        initialized = true;
        result = Run(provider, method);
      } catch (const winrt::hresult_error& e) {
        result = {e.code() == E_ACCESSDENIED ? "forbidden" : "unavailable",
                  "无法访问系统媒体会话，请检查播放器是否正在运行",
                  {}};
      } catch (...) {
        result = {"unavailable", "无法读取播放器状态", {}};
      }
      if (initialized) winrt::uninit_apartment();
      std::lock_guard<std::mutex> guard(box->lock);
      if (box->window) {
        box->completed.emplace(id, std::move(result));
        PostMessageW(box->window, kPlayerResult, id, 0);
      }
    }).detach();
  } catch (...) {
    auto pending = replies_.extract(id);
    pending.mapped()->Error("unavailable", "无法启动播放器控制");
  }
}

bool PlayerHost::Message(UINT message, WPARAM id) {
  if (message != kPlayerResult) return false;
  Response result;
  {
    std::lock_guard<std::mutex> guard(mailbox_->lock);
    auto completion = mailbox_->completed.extract(id);
    if (completion.empty()) return true;
    result = std::move(completion.mapped());
  }
  auto pending = replies_.extract(id);
  if (pending.empty()) return true;
  if (result.error.empty())
    pending.mapped()->Success(Value(result.body));
  else
    pending.mapped()->Error(result.error, result.message);
  return true;
}

bool PlayerHost::CheckPolicy() {
  return CheckSodaClientPolicy() && Matches("spotify", L"Spotify.exe") &&
         Matches("apple", L"AppleInc.AppleMusicWin_nzyj5cx40ttqa!App") &&
         !Matches("apple", L"Spotify.exe") && !Matches("spotify", L"MySpotify.exe") &&
         !Matches("apple", L"msedge.exe");
}
}  // namespace xl
