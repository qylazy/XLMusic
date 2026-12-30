#ifndef XLMUSIC_DESKTOP_HOST_H_
#define XLMUSIC_DESKTOP_HOST_H_

#include <map>
#include <optional>

#include "channels.h"
#include "lyrics_host.h"
#include "media_host.h"
#include "player_host.h"
#include "secure_store.h"
#include "web_host.h"

namespace xl {
inline constexpr UINT kReopen = WM_APP + 47;

class DesktopHost {
 public:
  DesktopHost(HWND window, flutter::BinaryMessenger* messenger, bool verification);
  ~DesktopHost();
  std::optional<LRESULT> Message(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  struct Shortcut {
    UINT key;
    UINT modifiers;
    std::string command;
  };
  void Controls(const Call& call, Reply reply);
  void SetShortcut(const Value* args, Result& reply);
  void RegisterKeys(bool active);
  void Appearance(const std::string& mode);
  void Reveal();
  bool ShowIcon();
  void DropIcon();
  void Menu();

  HWND window_;
  bool verification_;
  SecureStore store_;
  LyricsHost lyrics_;
  Channel controls_;
  Channel accounts_;
  Channel consent_;
  Channel window_channel_;
  MediaHost playback_;
  PlayerHost players_;
  WebHost web_;
  std::map<int, Shortcut> shortcuts_;
  bool paused_ = false;
  bool background_ = false;
  bool exiting_ = false;
  bool icon_ = false;
  std::string appearance_ = "system";
  UINT taskbar_created_;
};
}  // namespace xl
#endif
