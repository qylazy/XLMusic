#include "desktop_host.h"

#include <dwmapi.h>
#include <shellapi.h>

#include "resource.h"

namespace xl {
namespace {
constexpr UINT kTray = WM_APP + 18;
constexpr UINT kRestore = 1;
constexpr UINT kQuit = 2;
constexpr UINT kPlay = 3;
constexpr UINT kNext = 4;
constexpr UINT kPrevious = 5;
constexpr int kHotKey = 0x1d10;

UINT Key(int64_t key) {
  if (key >= 'a' && key <= 'z') return static_cast<UINT>(key - 'a' + 'A');
  if (key >= '0' && key <= '9') return static_cast<UINT>(key);
  if (key >= 0x100000801 && key <= 0x100000818)
    return VK_F1 + static_cast<UINT>(key - 0x100000801);
  switch (key) {
    case 0x20:
      return VK_SPACE;
    case 0x100000008:
      return VK_BACK;
    case 0x10000000d:
      return VK_RETURN;
    case 0x100000301:
      return VK_DOWN;
    case 0x100000302:
      return VK_LEFT;
    case 0x100000303:
      return VK_RIGHT;
    case 0x100000304:
      return VK_UP;
    case '-':
      return VK_OEM_MINUS;
    case '=':
      return VK_OEM_PLUS;
    case ',':
      return VK_OEM_COMMA;
    case '.':
      return VK_OEM_PERIOD;
    case '/':
      return VK_OEM_2;
    default:
      return 0;
  }
}
UINT Modifiers(int64_t mask) {
  return MOD_NOREPEAT | ((mask & 1) ? MOD_SHIFT : 0) | ((mask & 2) ? MOD_CONTROL : 0) |
         ((mask & 4) ? MOD_ALT : 0) | ((mask & 8) ? MOD_WIN : 0);
}
NOTIFYICONDATAW TrayIcon(HWND window) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = 1;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  data.uCallbackMessage = kTray;
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(data.szTip, L"XLMusic");
  return data;
}
}  // namespace

DesktopHost::DesktopHost(HWND window, flutter::BinaryMessenger* messenger, bool verification)
    : window_(window),
      verification_(verification),
      store_(verification),
      lyrics_(messenger, window, verification),
      controls_(messenger, "com.xinglanzhenke.xlmusic/controls", Codec()),
      accounts_(messenger, "com.xinglanzhenke.xlmusic/accounts", Codec()),
      consent_(messenger, "com.xinglanzhenke.xlmusic/qq-consent", Codec()),
      window_channel_(messenger, "com.xinglanzhenke.xlmusic/window", Codec()),
      playback_(messenger, window, verification),
      players_(window),
      web_(accounts_, store_.profile_root()),
      taskbar_created_(RegisterWindowMessageW(L"TaskbarCreated")) {
  controls_.SetMethodCallHandler(
      [this](const Call& call, Reply reply) { Controls(call, std::move(reply)); });
  consent_.SetMethodCallHandler([this](const Call& call, Reply reply) {
    if (verification_) return reply->NotImplemented();
    web_.Consent(call, std::move(reply));
  });
  accounts_.SetMethodCallHandler([this](const Call& call, Reply reply) {
    if (call.method_name() == "verification") {
      return reply->Success(
          Value(verification_ && PlayerHost::CheckPolicy() && WebHost::CheckPolicy()));
    }
    if (call.method_name() == "appleStatus") return reply->Success(Value("unavailable"));
    if (!verification_ && (call.method_name().rfind("desktop", 0) == 0 ||
                           call.method_name() == "openSodaClient")) {
      return players_.Invoke(call, std::move(reply));
    }
    if (!verification_ &&
        (call.method_name().rfind("web", 0) == 0 || call.method_name() == "neteaseVerify" ||
         call.method_name() == "neteaseVerifyCancel" ||
         call.method_name() == "qqLibraryPage" || call.method_name() == "qqStreamUri" ||
         call.method_name() == "qqSetFavorite")) {
      return web_.Invoke(call, std::move(reply));
    }
    if (store_.Handle(call, reply.get())) return;
    reply->NotImplemented();
  });
  window_channel_.SetMethodCallHandler([this](const Call& call, Reply reply) {
    if (call.method_name() == "language") {
      const auto language = String(call.arguments());
      if (language != "zh" && language != "en")
        return reply->Error("invalid_language", "Unknown interface language");
      web_.SetLanguage(language == "zh");
      return reply->Success(Value(std::string(web_.chinese() ? "zh" : "en")));
    }
    if (call.method_name() != "appearance") return reply->NotImplemented();
    Appearance(String(call.arguments()));
    reply->Success(Value(0));
  });
}

DesktopHost::~DesktopHost() {
  controls_.SetMethodCallHandler(nullptr);
  accounts_.SetMethodCallHandler(nullptr);
  consent_.SetMethodCallHandler(nullptr);
  window_channel_.SetMethodCallHandler(nullptr);
  RegisterKeys(false);
  DropIcon();
}

void DesktopHost::Appearance(const std::string& mode) {
  appearance_ = mode;
  DWORD light = 1;
  DWORD size = sizeof(light);
  RegGetValueW(HKEY_CURRENT_USER,
               L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
               L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  const BOOL dark = mode == "dark" || (mode == "system" && !light);
  DwmSetWindowAttribute(window_, 20, &dark, sizeof(dark));
}

void DesktopHost::Controls(const Call& call, Reply reply) {
  const auto& method = call.method_name();
  auto args = call.arguments();
  if (method == "background") {
    background_ = Flag(args);
    if (!background_ && IsWindowVisible(window_)) DropIcon();
  } else if (method == "reveal") {
    Reveal();
  } else if (method == "openLyricsWebsite") {
    const auto url = String(args);
    if (verification_ || url != "https://gc.xinglanzhenke.com/" || !OpenHttps(url)) {
      return reply->Error("open", "Could not open the lyrics website");
    }
  } else if (method == "authorizeNotifications") {
    return reply->Success(Value(ShowIcon()));
  } else if (method == "nowPlaying") {
    if (ShowIcon()) {
      auto data = TrayIcon(window_);
      data.uFlags = NIF_INFO;
      data.dwInfoFlags = NIIF_NOSOUND | NIIF_RESPECT_QUIET_TIME;
      wcsncpy_s(data.szInfoTitle, Wide(Text(args, "title")).c_str(), _TRUNCATE);
      auto artist = Wide(Text(args, "artist"));
      wcsncpy_s(data.szInfo, artist.empty() ? L"XLMusic" : artist.c_str(), _TRUNCATE);
      Shell_NotifyIconW(NIM_MODIFY, &data);
    }
  } else if (method == "pauseShortcuts") {
    const bool pause = Flag(args);
    if (paused_ != pause) RegisterKeys(!pause);
    paused_ = pause;
  } else if (method == "setShortcut") {
    return SetShortcut(args, *reply);
  } else {
    return reply->NotImplemented();
  }
  reply->Success();
}

void DesktopHost::SetShortcut(const Value* args, Result& reply) {
  auto command = Number(args, "command", -1);
  if (command < 0 || command >= 7) return reply.Error("unsupported", "Unknown command");
  const int id = kHotKey + static_cast<int>(command);
  const Value* binding = Find(args, "binding");
  if (!binding || binding->IsNull()) {
    UnregisterHotKey(window_, id);
    shortcuts_.erase(id);
    return reply.Success();
  }
  auto mask = Number(binding, "modifiers");
  Shortcut key{Key(Number(binding, "key")), Modifiers(mask), Text(args, "name")};
  if (!key.key || !(mask & 14) || mask > 15 || mask < 0 || (key.key == VK_F4 && mask == 4) ||
      verification_) {
    return reply.Error("unsupported", "Unsupported shortcut");
  }
  UnregisterHotKey(window_, id);
  if (!RegisterHotKey(window_, id, key.modifiers, key.key)) {
    auto old = shortcuts_.find(id);
    if (!paused_ && old != shortcuts_.end()) {
      RegisterHotKey(window_, id, old->second.modifiers, old->second.key);
    }
    return reply.Error("occupied", "The key is already used");
  }
  if (paused_) UnregisterHotKey(window_, id);
  shortcuts_[id] = key;
  reply.Success();
}

void DesktopHost::RegisterKeys(bool active) {
  for (const auto& [id, value] : shortcuts_) {
    if (active)
      RegisterHotKey(window_, id, value.modifiers, value.key);
    else
      UnregisterHotKey(window_, id);
  }
}

void DesktopHost::Reveal() {
  if (verification_) return;
  ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window_);
}

bool DesktopHost::ShowIcon() {
  if (verification_) return false;
  if (!icon_) {
    auto data = TrayIcon(window_);
    icon_ = Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
  }
  return icon_;
}
void DesktopHost::DropIcon() {
  if (icon_) {
    auto data = TrayIcon(window_);
    Shell_NotifyIconW(NIM_DELETE, &data);
    icon_ = false;
  }
}
void DesktopHost::Menu() {
  POINT cursor{};
  if (!GetCursorPos(&cursor)) return;
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kRestore, L"XLMusic");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  const bool zh = web_.chinese();
  AppendMenuW(menu, MF_STRING, kPrevious, zh ? L"上一曲" : L"Previous");
  AppendMenuW(menu, MF_STRING, kPlay, zh ? L"播放 / 暂停" : L"Play / Pause");
  AppendMenuW(menu, MF_STRING, kNext, zh ? L"下一曲" : L"Next");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kQuit, zh ? L"退出" : L"Quit");
  SetForegroundWindow(window_);
  const int command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, cursor.x,
                                     cursor.y, 0, window_, nullptr);
  DestroyMenu(menu);
  switch (command) {
    case kRestore:
      Reveal();
      break;
    case kPrevious:
      Send(controls_, "shortcut", Value("previous"));
      break;
    case kNext:
      Send(controls_, "shortcut", Value("next"));
      break;
    case kPlay:
      Send(controls_, "shortcut", Value("toggle"));
      break;
    case kQuit:
      exiting_ = true;
      PostMessageW(window_, WM_CLOSE, 0, 0);
      break;
  }
}

std::optional<LRESULT> DesktopHost::Message(UINT message, WPARAM wparam, LPARAM lparam) {
  if (playback_.Message(message, wparam, lparam)) return 0;
  if (players_.Message(message, wparam)) return 0;
  if (taskbar_created_ && message == taskbar_created_ && icon_) {
    icon_ = false;
    if (!ShowIcon() && !IsWindowVisible(window_)) Reveal();
  }
  switch (message) {
    case kReopen:
      if (!exiting_) Reveal();
      return 0;
    case WM_HOTKEY: {
      auto key = shortcuts_.find(static_cast<int>(wparam));
      if (key == shortcuts_.end()) break;
      if (!paused_) Send(controls_, "shortcut", Value(key->second.command));
      return 0;
    }
    case WM_CLOSE:
      if (background_ && !exiting_ && ShowIcon()) {
        ShowWindow(window_, SW_HIDE);
        return 0;
      }
      break;
    case kTray:
      if (lparam == WM_LBUTTONUP)
        Reveal();
      else if (lparam == WM_RBUTTONUP)
        Menu();
      return 0;
    case WM_SETTINGCHANGE:
      Appearance(appearance_);
      break;
    case WM_POWERBROADCAST:
      if (wparam == PBT_APMSUSPEND) playback_.Event("sleep");
      if (wparam == PBT_APMRESUMEAUTOMATIC) playback_.Event("wake");
      break;
  }
  return std::nullopt;
}
}  // namespace xl
