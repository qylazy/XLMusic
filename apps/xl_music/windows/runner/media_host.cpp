#include "media_host.h"

#include <systemmediatransportcontrolsinterop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <chrono>

namespace xl {
namespace {
using namespace winrt::Windows::Media;
using winrt::Windows::Foundation::Uri;
using winrt::Windows::Storage::Streams::RandomAccessStreamReference;
constexpr UINT kMedia = WM_APP + 29;
constexpr UINT kSeek = WM_APP + 30;
}  // namespace

struct MediaHost::Session {
  SystemMediaTransportControls controls{nullptr};
  winrt::event_token buttons{}, seeking{};
  std::string title, artist, album, thumbnail;
  bool initialized = false;

  explicit Session(HWND window) {
    try {
      winrt::init_apartment(winrt::apartment_type::single_threaded);
      initialized = true;
      auto factory = winrt::get_activation_factory<SystemMediaTransportControls,
                                                   ISystemMediaTransportControlsInterop>();
      winrt::check_hresult(factory->GetForWindow(
          window, winrt::guid_of<ISystemMediaTransportControls>(), winrt::put_abi(controls)));
      controls.IsPlayEnabled(true);
      controls.IsPauseEnabled(true);
      controls.IsStopEnabled(true);
      controls.IsPreviousEnabled(true);
      controls.IsNextEnabled(true);
      buttons = controls.ButtonPressed([window](auto const&, auto const& args) {
        PostMessageW(window, kMedia, static_cast<WPARAM>(args.Button()), 0);
      });
      seeking =
          controls.PlaybackPositionChangeRequested([window](auto const&, auto const& args) {
            const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                args.RequestedPlaybackPosition());
            PostMessageW(window, kSeek, 0, static_cast<LPARAM>(ms.count()));
          });
    } catch (const winrt::hresult_error&) {
      // N editions and headless hosts can lack the system media component.
      Release();
    }
  }

  void Release() {
    if (!controls) return;
    try {
      if (buttons.value) controls.ButtonPressed(buttons);
      if (seeking.value) controls.PlaybackPositionChangeRequested(seeking);
      controls.IsEnabled(false);
      controls.DisplayUpdater().ClearAll();
    } catch (const winrt::hresult_error&) {
    }
    controls = nullptr;
  }

  ~Session() {
    Release();
    if (initialized) winrt::uninit_apartment();
  }

  void Update(const Value* data) {
    if (!controls) return;
    const auto name = Text(data, "title"), performer = Text(data, "artist");
    const auto record = Text(data, "album"), cover = Text(data, "artUri");
    if (!Find(data, "title")) {
      controls.PlaybackStatus(MediaPlaybackStatus::Closed);
      controls.DisplayUpdater().ClearAll();
      controls.DisplayUpdater().Update();
      controls.IsEnabled(false);
      title.clear();
      artist.clear();
      album.clear();
      thumbnail.clear();
      return;
    }
    if (title != name || performer != artist || album != record || thumbnail != cover) {
      auto updater = controls.DisplayUpdater();
      updater.ClearAll();
      updater.Type(MediaPlaybackType::Music);
      auto props = updater.MusicProperties();
      props.Title(winrt::hstring(Wide(name)));
      props.Artist(winrt::hstring(Wide(performer)));
      props.AlbumTitle(winrt::hstring(Wide(record)));
      if (cover.rfind("file:///", 0) == 0 &&
          cover.find("/xl-now-playing-") != std::string::npos) {
        try {
          updater.Thumbnail(
              RandomAccessStreamReference::CreateFromUri(Uri(winrt::hstring(Wide(cover)))));
        } catch (const winrt::hresult_error&) {
        }
      }
      updater.Update();
      title = name;
      artist = performer;
      album = record;
      thumbnail = cover;
    }
    controls.IsEnabled(true);
    controls.PlaybackStatus(Flag(Find(data, "playing")) ? MediaPlaybackStatus::Playing
                                                        : MediaPlaybackStatus::Paused);
    auto duration = Number(data, "duration");
    if (duration <= 0 || duration > INT_MAX) return;
    using namespace std::chrono;
    SystemMediaTransportControlsTimelineProperties timeline;
    timeline.StartTime(milliseconds(0));
    timeline.MinSeekTime(milliseconds(0));
    timeline.Position(
        milliseconds(std::clamp<int64_t>(Number(data, "position"), 0, duration)));
    timeline.EndTime(milliseconds(duration));
    timeline.MaxSeekTime(milliseconds(duration));
    controls.UpdateTimelineProperties(timeline);
  }
};

MediaHost::MediaHost(flutter::BinaryMessenger* messenger, HWND window, bool verification)
    : channel_(messenger, "com.xinglanzhenke.xlmusic/windows-media", Codec()) {
  if (!verification) session_ = std::make_unique<Session>(window);
  channel_.SetMethodCallHandler([this](const Call& call, Reply reply) {
    if (call.method_name() != "update") return reply->NotImplemented();
    try {
      if (session_) session_->Update(call.arguments());
      reply->Success();
    } catch (const winrt::hresult_error&) {
      reply->Error("media_unavailable", "System media controls are unavailable");
    }
  });
}
MediaHost::~MediaHost() { channel_.SetMethodCallHandler(nullptr); }
void MediaHost::Event(const std::string& name) { Send(channel_, "event", Value(name)); }
bool MediaHost::Message(UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == kSeek) {
    if (lparam >= 0) Send(channel_, "event", Value(static_cast<int64_t>(lparam)));
    return true;
  }
  if (message != kMedia) return false;
  switch (static_cast<SystemMediaTransportControlsButton>(wparam)) {
    case SystemMediaTransportControlsButton::Next:
      Event("next");
      break;
    case SystemMediaTransportControlsButton::Previous:
      Event("previous");
      break;
    case SystemMediaTransportControlsButton::Play:
      Event("play");
      break;
    case SystemMediaTransportControlsButton::Pause:
      Event("pause");
      break;
    case SystemMediaTransportControlsButton::Stop:
      Event("stop");
      break;
    default:
      break;
  }
  return true;
}
}  // namespace xl
