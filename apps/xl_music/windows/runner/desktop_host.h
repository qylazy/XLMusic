#ifndef XLMUSIC_DESKTOP_HOST_H_
#define XLMUSIC_DESKTOP_HOST_H_

#include <map>
#include <optional>

#include "channels.h"
#include "secure_store.h"

namespace xl {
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
  void PlaybackEvent(const std::string& event);

  HWND window_;
  bool verification_;
  SecureStore store_;
  Channel controls_;
  Channel accounts_;
  Channel window_channel_;
  Channel playback_;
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
