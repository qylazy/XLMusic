#include "web_host.h"
#include "qq_web_request.h"
#include "netease_verification.h"

#include <wrl.h>
#if defined(_MSC_VER)
#include <wrl/event.h>
#endif
#include <WebView2.h>
#include <algorithm>
#include <shlwapi.h>
#include "qq_consent.h"
#include <set>
#include "resource.h"

namespace xl {
namespace {
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
constexpr wchar_t kClass[] = L"XLMusic.AccountWindow";
constexpr UINT_PTR kLimit = 1;
constexpr UINT_PTR kQqDeadline = 2;
constexpr UINT kPageFailed = WM_APP + 82;
constexpr UINT kVerified = WM_APP + 81;

struct Site {
  std::wstring title;
  std::wstring english;
  std::wstring host;
  std::wstring library;
  std::set<std::wstring> login;
};

// Same top-level and subframe allowlist as AccountPolicy.swift. Never pass
// arbitrary hosts to the system browser when an isolated page rejects them.
const std::map<std::string, Site> kSites{
    {"apple",
     {L"Apple Music", L"Apple Music",
      L"music.apple.com",
      L"/library/recently-added",
      {L"account.apple.com", L"appleid.apple.com", L"idmsa.apple.com"}}},
    {"netease",
     {L"网易云音乐", L"NetEase Cloud Music",
      L"music.163.com",
      L"/#/my",
      {L"y.music.163.com", L"reg.163.com", L"dl.reg.163.com", L"dl2.reg.163.com",
       L"passport.163.com", L"ac.dun.163.com"}}},
    {"qq",
     {L"QQ 音乐", L"QQ Music",
      L"y.qq.com",
      L"/n/ryqq_v2/profile",
      {L"i.y.qq.com", L"u.y.qq.com", L"graph.qq.com", L"ptlogin2.qq.com",
       L"ui.ptlogin2.qq.com", L"xui.ptlogin2.qq.com", L"ssl.xui.ptlogin2.qq.com",
       L"x.ptlogin2.qq.com", L"ssl.ptlogin2.qq.com", L"ssl.ptlogin2.graph.qq.com",
       L"captcha.qq.com", L"t.captcha.qq.com", L"open.weixin.qq.com",
       L"login.weixin.qq.com"}}},
    {"kugou",
     {L"酷狗音乐", L"Kugou Music",
      L"www.kugou.com",
      L"/newuc/user/uc/type=edit",
      {L"kugou.com", L"m.kugou.com", L"login.kugou.com", L"login-user.kugou.com",
       L"user.kugou.com"}}},
};

std::wstring Host(const std::wstring& url) {
  if (url.size() > 16384 || url.rfind(L"https://", 0) != 0 ||
      url.find_first_of(L"\\\r\n\t ") != std::wstring::npos)
    return {};
  auto host = url.substr(8, url.find_first_of(L"/?#", 8) - 8);
  if (host.size() > 4 && host.substr(host.size() - 4) == L":443")
    host.resize(host.size() - 4);
  // WebView2 supplies normalized URIs. Reject ambiguous authorities, user
  // information, escaped hosts, and ports other than the default.
  if (host.find_first_not_of(L"abcdefghijklmnopqrstuvwxyz0123456789.-") !=
      std::wstring::npos) {
    return {};
  }
  return host;
}

bool Allowed(const Site& site, const std::wstring& url, bool frame = false) {
  if (frame && (url == L"about:blank" || url == L"about:srcdoc")) return true;
  auto host = Host(url);
  return host == site.host || site.login.count(host) != 0;
}

bool Readable(const Site& site, const std::wstring& url) {
  const auto host = Host(url);
  return (host == site.host || (site.host == L"www.kugou.com" && host == L"kugou.com")) &&
         url.find(L"wx_redirect.html") == std::wstring::npos;
}

std::wstring Destination(const std::string& id, const std::string& action) {
  const Site& site = kSites.at(id);
  const auto origin = L"https://" + site.host;
  if (action.empty()) return origin + L"/";
  if (action == "library") return origin + site.library;
  if (action == "login") {
    if (id == "netease") return origin + L"/#/login";
    if (id != "qq") return origin + L"/";
    GUID state{};
    wchar_t value[40]{};
    if (FAILED(CoCreateGuid(&state)) || !StringFromGUID2(state, value, 40)) return {};
    return std::wstring(
               L"https://graph.qq.com/oauth2.0/authorize?client_id=100497308"
               L"&response_type=code&scope=get_user_info&display=pc&state=") +
           std::wstring(value + 1, 36) +
           L"&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3Flogin_type%"
           L"3D1"
           L"%26surl%3Dhttps%253A%252F%252Fy.qq.com%252Fn%252Fryqq_v2%252Fprofile";
  }
  // Dart checks exact membership in the last verified snapshot. Re-check
  // the fixed origin and canonical, public item routes at this boundary.
  const auto url = Wide(action);
  if (url.size() > 2048 || url.rfind(origin + L"/", 0) != 0 || Host(url) != site.host ||
      url.find(L"..") != std::wstring::npos ||
      url.find_first_not_of(
          L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/#?=") !=
          std::wstring::npos)
    return {};
  const auto path = url.substr(origin.size());
  if (id == "qq" && (path.rfind(L"/n/ryqq_v2/playlist/", 0) == 0 ||
                     path.rfind(L"/n/ryqq_v2/songDetail/", 0) == 0))
    return url;
  if (id == "netease" &&
      (path.rfind(L"/#/playlist?id=", 0) == 0 || path.rfind(L"/#/song?id=", 0) == 0))
    return url;
  if (id == "kugou" &&
      (path.rfind(L"/songlist/gcid_", 0) == 0 || path.rfind(L"/mixsong/", 0) == 0))
    return url;
  if (id == "apple" && (path.rfind(L"/library/playlist/p.", 0) == 0 ||
                        path.find(L"/playlist/pl.") == 3 || path.find(L"/song/") == 3))
    return url;
  return {};
}

std::wstring Reader(WORD resource = 201) {
  const auto module = GetModuleHandleW(nullptr);
  const auto entry = FindResourceW(module, MAKEINTRESOURCEW(resource), RT_RCDATA);
  const auto data = entry ? LoadResource(module, entry) : nullptr;
  const auto bytes = data ? static_cast<const char*>(LockResource(data)) : nullptr;
  return bytes ? Wide(std::string(bytes, SizeofResource(module, entry))) : std::wstring();
}

std::wstring JsString(const std::wstring& input) {
  // Escape every UTF-16 code unit, including quotes, backslashes and line
  // separators. Only the compiled resource can supply executable source.
  std::wstring result = L"\"";
  constexpr wchar_t hex[] = L"0123456789abcdef";
  for (auto c : input) {
    result += L"\\u";
    for (int shift = 12; shift >= 0; shift -= 4) result += hex[(c >> shift) & 15];
  }
  return result + L'"';
}

std::string Utf8(PCWSTR input) {
  if (!input || wcsnlen_s(input, 512001) > 512000) return {};
  const int count = static_cast<int>(wcslen(input));
  if (!count) return {};
  const int size = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, input, count, nullptr,
                                       0, nullptr, nullptr);
  if (size <= 0 || size > 1048576) return {};
  std::string output(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, input, count, output.data(), size,
                      nullptr, nullptr);
  return output;
}

std::wstring Take(PWSTR text) {
  std::wstring out = text ? text : L"";
  CoTaskMemFree(text);
  return out;
}

std::wstring Source(ICoreWebView2* view) {
  PWSTR text = nullptr;
  if (view) view->get_Source(&text);
  return Take(text);
}
}  // namespace

struct WebHost::Page : std::enable_shared_from_this<Page> {
  Channel& accounts;
  const std::string id;
  const Site& site;
  const std::wstring directory;
  bool chinese;
  HWND window = nullptr;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> view;
  std::wstring target;
  std::string selection;
  Reply pending;
  unsigned generation = 0;
  unsigned navigation = 0;
  bool clearing = false;
  bool loading = false;
  bool personalQQ = false;
  QqWebRequest qq;
  const bool verifying;
  NeteaseVerification challenge;
  QqConsent consent;
  bool IsConsent() const { return verifying && id == "qq"; }
  ULONGLONG deadline = 0;

  Page(Channel& channel, const std::string& name, const std::wstring& root,
       bool use_chinese, bool verify = false)
      : accounts(channel),
        id(name),
        site(kSites.at(name)),
        directory(root + L"\\web-" + Wide(name) + (verify ? L"-verification" : L"")),
        chinese(use_chinese),
        verifying(verify) {}
  ~Page() { Close(false); }

  void Event(const char* name) {
    Send(accounts, name, Value(Map{{Value("provider"), Value(id)}}));
  }

  void Close(bool notify) {
    ++generation;
    personalQQ = false;
    qq.Invalidate();
    const auto old = window;
    window = nullptr;
    if (old) {
      KillTimer(old, kLimit);
      SetWindowLongPtrW(old, GWLP_USERDATA, 0);
    }
    if (controller) controller->Close();
    view.Reset();
    controller.Reset();
    if (old) DestroyWindow(old);
    loading = clearing = false;
    selection.clear();
    if (auto reply = std::move(pending)) {
      if (verifying)
        reply->Success();
      else
        reply->Error("web_closed", "官网窗口已关闭");
    }
    if (verifying) {
      challenge = {};
      consent = {};
      target.clear();
    }
    if (notify && old && !verifying) Event("webClosed");
  }

  void Resize() {
    RECT rect{};
    if (window && controller && GetClientRect(window, &rect)) controller->put_Bounds(rect);
  }

  static LRESULT CALLBACK Proc(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
    auto self = reinterpret_cast<Page*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (msg == WM_NCCREATE) {
      self = static_cast<Page*>(reinterpret_cast<CREATESTRUCTW*>(l)->lpCreateParams);
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    if (self) {
      switch (msg) {
        case kPageFailed:
          if (self->verifying && self->pending && self->generation == w)
            self->Fail(l ? "navigation_blocked" : "load_failed", "验证页面未能加载");
          return 0;
        case kVerified:
          if (self->verifying && self->pending && self->generation == w) {
            if (self->IsConsent()) {
              if (GetTickCount64() >= self->deadline)
                self->Fail("timeout", "QQ 互联授权超时");
              else {
                auto callback = Utf8(self->consent.result.c_str());
                auto reply = std::move(self->pending);
                self->Close(false);
                reply->Success(Value(callback));
              }
              return 0;
            }
            auto value = Utf8(self->challenge.answer().c_str());
            if (value.empty() || value.size() > 4096 || GetTickCount64() >= self->deadline) {
              self->Fail("verification_unavailable",
                         "暂时无法完成网易云音乐安全验证，请重试");
            } else {
              auto reply = std::move(self->pending);
              self->Close(false);
              reply->Success(Value(value));
            }
          }
          return 0;
        case WM_CLOSE:
          self->Close(true);
          return 0;
        case WM_SIZE:
          self->Resize();
          return 0;
        case WM_SETFOCUS:
          if (self->controller)
            self->controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
          break;
        case WM_TIMER:
          if (w == kQqDeadline) {
            KillTimer(hwnd, kQqDeadline);
            self->qq.Cancel("timeout");
          }
          if (w == kLimit && self->pending) self->Fail("timeout", "官网窗口响应超时，请重试");
          return 0;
        case WM_DPICHANGED: {
          const auto r = reinterpret_cast<RECT*>(l);
          SetWindowPos(hwnd, nullptr, r->left, r->top, r->right - r->left, r->bottom - r->top,
                       SWP_NOZORDER | SWP_NOACTIVATE);
          return 0;
        }
      }
    }
    return DefWindowProcW(hwnd, msg, w, l);
  }

  std::wstring Title() const {
    if (IsConsent()) return chinese ? L"XLMusic · QQ 互联授权" : L"XLMusic · QQ Connect";
    if (verifying)
      return chinese ? L"XLMusic · 网易云音乐安全验证"
                     : L"XLMusic · NetEase Cloud Music verification";
    return L"XLMusic · " + (chinese ? site.title : site.english) + L" · https://" + site.host;
  }

  bool MakeWindow() {
    WNDCLASSW wc{};
    wc.lpfnWndProc = Proc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = kClass;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hIcon = LoadIconW(wc.hInstance, MAKEINTRESOURCEW(IDI_APP_ICON));
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
    const auto title = Title();
    const auto dpi = GetDpiForSystem();
    window = CreateWindowExW(0, kClass, title.c_str(), WS_OVERLAPPEDWINDOW, CW_USEDEFAULT,
                             CW_USEDEFAULT, MulDiv(verifying && !IsConsent() ? 434 : 1050, dpi, 96),
                             MulDiv(verifying && !IsConsent() ? 470 : 740, dpi, 96), nullptr, nullptr,
                             wc.hInstance, this);
    return window != nullptr;
  }

  void Fail(const char* code, const char* message) {
    auto reply = std::move(pending);
    Close(false);
    if (reply) reply->Error(code, message);
  }

  void EnvironmentFailed(HRESULT status) {
    Fail(status == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND) ? "web_runtime_missing"
                                                          : "web_runtime_failed",
         "WebView2 could not start");
  }

  void Finish() {
    if (window) KillTimer(window, kLimit);
    auto reply = std::move(pending);
    if (clearing) Close(false);
    if (reply) reply->Success();
  }

  void Go() {
    if (verifying) {
      if (IsConsent() && !consent.Seed(view.Get()))
        return Fail("load_failed", "无法初始化 QQ 互联授权");
      if (FAILED(controller->put_IsVisible(TRUE)) ||
          FAILED(view->Navigate(IsConsent() ? target.c_str() : NeteaseVerification::kPage)))
        return Fail("load_failed", "无法打开验证页面");
      ShowWindow(window, SW_SHOW);
      SetForegroundWindow(window);
      return;
    }
    if (clearing) {
      ComPtr<ICoreWebView2_13> api;
      ComPtr<ICoreWebView2Profile> profile;
      ComPtr<ICoreWebView2Profile2> clear;
      if (FAILED(view.As(&api)) || FAILED(api->get_Profile(&profile)) || !profile ||
          FAILED(profile.As(&clear)) ||
          FAILED(clear->ClearBrowsingDataAll(
              Callback<ICoreWebView2ClearBrowsingDataCompletedHandler>(
                  [weak = weak_from_this(), token = generation](HRESULT hr) -> HRESULT {
                    if (auto self = weak.lock(); self && token == self->generation) {
                      if (SUCCEEDED(hr))
                        self->Finish();
                      else
                        self->Fail("web_clear_failed", "无法清除官网会话");
                    }
                    return S_OK;
                  })
                  .Get()))) {
        Fail("web_clear_failed", "无法清除官网会话，请更新 WebView2 后重试");
      }
      return;
    }
    if (FAILED(view->Navigate(target.c_str())))
      return Fail("web_navigate_failed", "无法打开官网");
    loading = true;
    ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(window);
    Finish();
  }

  // Serve only the bundled document. A stable origin keeps navigation and
  // WebMessageReceived checks independent of NavigateToString URI handling.
  bool ServeChallenge() {
    ComPtr<ICoreWebView2_2> api;
    ComPtr<ICoreWebView2Environment> env;
    EventRegistrationToken event{};
    if (FAILED(view.As(&api)) || FAILED(api->get_Environment(&env)) || !env ||
        FAILED(view->AddWebResourceRequestedFilter(
            NeteaseVerification::kPage, COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT)))
      return false;
    return SUCCEEDED(view->add_WebResourceRequested(
        Callback<ICoreWebView2WebResourceRequestedEventHandler>(
            [weak = weak_from_this(), token = generation, env](
                ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != token || !self->pending) return E_ABORT;
              const auto bytes = Utf8(self->challenge.html().c_str());
              ComPtr<IStream> stream;
              stream.Attach(SHCreateMemStream(reinterpret_cast<const BYTE*>(bytes.data()),
                                             static_cast<UINT>(bytes.size())));
              ComPtr<ICoreWebView2WebResourceResponse> response;
              if (!stream || bytes.empty() ||
                  FAILED(env->CreateWebResourceResponse(
                      stream.Get(), 200, L"OK",
                      L"Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store",
                      &response)) || !response || FAILED(args->put_Response(response.Get()))) {
                PostMessageW(self->window, kPageFailed, token, 0);
                return E_FAIL;
              }
              return S_OK;
            }).Get(), &event));
  }

  bool Configure() {
    if (verifying && !IsConsent() && !ServeChallenge()) return false;
    const bool messages = !IsConsent() && (id == "qq" || verifying);
    ComPtr<ICoreWebView2Settings> settings;
    ComPtr<ICoreWebView2Settings4> privacy;
    ComPtr<ICoreWebView2_4> downloads;
    if (FAILED(view->get_Settings(&settings)) || !settings || FAILED(settings.As(&privacy)) ||
        FAILED(view.As(&downloads)) || FAILED(settings->put_AreDevToolsEnabled(FALSE)) ||
        FAILED(settings->put_AreHostObjectsAllowed(FALSE)) ||
        FAILED(settings->put_AreDefaultContextMenusEnabled(FALSE)) ||
        FAILED(settings->put_IsWebMessageEnabled(messages)) ||
        (verifying && FAILED(settings->put_AreDefaultScriptDialogsEnabled(FALSE))) ||
        FAILED(privacy->put_IsGeneralAutofillEnabled(FALSE)) ||
        FAILED(privacy->put_IsPasswordAutosaveEnabled(FALSE)))
      return false;
    const auto weak = weak_from_this();
    const auto token = generation;
    EventRegistrationToken event{};
    // Only bounded replies to a pending native action are accepted. Match
    // the exact top-level URL, active window and one-use ticket.
    if (messages &&
        FAILED(view->add_WebMessageReceived(
            Callback<ICoreWebView2WebMessageReceivedEventHandler>(
                [weak, token](
                    ICoreWebView2*,
                    ICoreWebView2WebMessageReceivedEventArgs* eventArgs) -> HRESULT {
                  auto self = weak.lock();
                  if (!self || self->generation != token ||
                      (self->verifying ? !self->pending : !self->qq.pending()))
                    return S_OK;
                  PWSTR source = nullptr, value = nullptr;
                  if (FAILED(eventArgs->get_Source(&source))) return S_OK;
                  const auto origin = Take(source);
                  if (FAILED(eventArgs->TryGetWebMessageAsString(&value)) || !value)
                    return S_OK;
                  if (self->verifying) {
                    const auto signal = wcsnlen_s(value, 4161) > 4160
                                            ? NeteaseVerification::Signal::ignored
                                            : self->challenge.Receive(
                                                  origin, Source(self->view.Get()), value);
                    CoTaskMemFree(value);
                    if (signal == NeteaseVerification::Signal::ready) {
                      const auto now = GetTickCount64();
                      if (now < self->deadline)
                        SetTimer(self->window, kLimit,
                                 static_cast<UINT>(self->deadline - now), nullptr);
                    } else if (signal != NeteaseVerification::Signal::ignored) {
                      // Close the controller after leaving the WebView2 callback.
                      PostMessageW(self->window, kVerified, token, 0);
                    }
                    return S_OK;
                  }
                  const auto message = Utf8(value);
                  CoTaskMemFree(value);
                  self->qq.Receive(origin, Source(self->view.Get()), message);
                  if (!self->qq.pending()) KillTimer(self->window, kQqDeadline);
                  return S_OK;
                })
                .Get(),
            &event)))
      return false;
    auto guard = [weak, token](bool frame) {
      return Callback<ICoreWebView2NavigationStartingEventHandler>(
          [weak, token, frame](ICoreWebView2*,
                               ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
            auto self = weak.lock();
            PWSTR uri = nullptr;
            args->get_Uri(&uri);
            const auto url = Take(uri);
            if (self && self->generation == token && self->verifying) {
              if (self->IsConsent() ? self->consent.Allow(url, frame)
                                    : self->challenge.AllowNavigation(url, frame)) return S_OK;
              args->put_Cancel(TRUE);
              if (!frame && self->consent.result.empty()) {
                if (self->IsConsent() && url.size() <= 8192 &&
                    url.rfind(L"https://y.qq.com/portal/wx_redirect.html?", 0) == 0) {
                  // Never load the callback. Dart checks state and code before exchange.
                  self->consent.result = url;
                  PostMessageW(self->window, kVerified, token, 0);
                } else {
                  PostMessageW(self->window, kPageFailed, token, 1);
                }
              }
              return S_OK;
            }
            if (!self || self->generation != token || !Allowed(self->site, url, frame)) {
              return args->put_Cancel(TRUE);
            }
            if (!frame) {
              self->qq.Invalidate();
              KillTimer(self->window, kQqDeadline);
              self->loading = true;
              ++self->navigation;
              if (url != self->target) self->selection.clear();
              SetWindowTextW(
                  self->window,
                  (L"XLMusic · " + self->site.title + L" · https://" + Host(url)).c_str());
              self->Event("webInvalidated");
            }
            return S_OK;
          });
    };
    if (FAILED(view->add_NavigationStarting(guard(false).Get(), &event)) ||
        FAILED(view->add_FrameNavigationStarting(guard(true).Get(), &event)))
      return false;
    if (FAILED(view->add_NavigationCompleted(
            Callback<ICoreWebView2NavigationCompletedEventHandler>(
                [weak, token](ICoreWebView2*,
                              ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
                  if (auto self = weak.lock(); self && token == self->generation) {
                    self->loading = false;
                    BOOL ok = FALSE;
                    if (self->verifying && self->consent.result.empty() &&
                        (FAILED(args->get_IsSuccess(&ok)) || !ok))
                      PostMessageW(self->window, kPageFailed, token, 0);
                  }
                  return S_OK;
                })
                .Get(),
            &event)))
      return false;
    if (FAILED(view->add_PermissionRequested(
            Callback<ICoreWebView2PermissionRequestedEventHandler>(
                [](ICoreWebView2*,
                   ICoreWebView2PermissionRequestedEventArgs* args) -> HRESULT {
                  return args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
                })
                .Get(),
            &event)))
      return false;
    if (FAILED(downloads->add_DownloadStarting(
            Callback<ICoreWebView2DownloadStartingEventHandler>(
                [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* args) -> HRESULT {
                  return args->put_Cancel(TRUE);
                })
                .Get(),
            &event)))
      return false;
    return SUCCEEDED(view->add_NewWindowRequested(
        Callback<ICoreWebView2NewWindowRequestedEventHandler>(
            [weak, token](ICoreWebView2* current,
                          ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
              args->put_Handled(TRUE);
              PWSTR uri = nullptr;
              BOOL gesture = FALSE;
              args->get_Uri(&uri);
              args->get_IsUserInitiated(&gesture);
              const auto url = Take(uri);
              auto self = weak.lock();
              if (gesture && self && !self->verifying && token == self->generation &&
                  Allowed(self->site, url)) {
                current->Navigate(url.c_str());
              }
              return S_OK;
            })
            .Get(),
        &event));
  }

  void Attach(ICoreWebView2Environment* environment) {
    auto callback = Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
        [weak = weak_from_this(), token = generation](
            HRESULT status, ICoreWebView2Controller* host) -> HRESULT {
          auto self = weak.lock();
          if (!self || self->generation != token) {
            if (host) host->Close();
            return S_OK;
          }
          self->controller = host;
          if (FAILED(status) || !host || FAILED(host->get_CoreWebView2(&self->view)) ||
              !self->view || !self->Configure()) {
            self->Fail("web_open_failed", "无法创建隔离窗口，请检查 WebView2 运行时");
          } else {
            self->Resize();
            self->Go();
          }
          return S_OK;
        });
    HRESULT hr;
    if (verifying) {
      ComPtr<ICoreWebView2Environment10> api;
      ComPtr<ICoreWebView2ControllerOptions> options;
      if (FAILED(environment->QueryInterface(IID_PPV_ARGS(&api))) ||
          FAILED(api->CreateCoreWebView2ControllerOptions(&options)) || !options ||
          FAILED(options->put_IsInPrivateModeEnabled(TRUE))) {
        return Fail("verification_unavailable", "验证需要支持隐私窗口的 WebView2 版本");
      }
      hr =
          api->CreateCoreWebView2ControllerWithOptions(window, options.Get(), callback.Get());
    } else {
      hr = environment->CreateCoreWebView2Controller(window, callback.Get());
    }
    if (FAILED(hr)) Fail("web_open_failed", "无法初始化官网窗口");
  }

  void Open(const std::string& action, bool erase, Reply reply) {
    if (pending) return reply->Error("busy", "正在处理官网窗口");
    if (IsConsent()) {
      target = Wide(action);
      deadline = GetTickCount64() + 90000;
    } else if (verifying) {
      if (!challenge.Prepare(action, Reader(203)))
        return reply->Error("verification_unavailable", "无效的验证请求");
      deadline = GetTickCount64() + 120000;
    } else {
      target = Destination(id, action);
      if (target.empty()) return reply->Error("web_unsafe_destination", "无效的官网入口");
    }
    selection = action.find("/playlist") != std::string::npos ||
                        action.find("/songlist/") != std::string::npos
                    ? action
                    : "";
    if (erase && window) Close(false);
    qq.Invalidate();
    personalQQ = id == "qq" && action == "login" && !erase;
    const DWORD flags = GetFileAttributesW(directory.c_str());
    const DWORD error = GetLastError();
    if (flags != INVALID_FILE_ATTRIBUTES &&
        ((flags & FILE_ATTRIBUTE_REPARSE_POINT) || !(flags & FILE_ATTRIBUTE_DIRECTORY)))
      return reply->Error("forbidden", "无效的官网数据目录");
    if (erase && flags == INVALID_FILE_ATTRIBUTES &&
        (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND))
      return reply->Success();
    if (!window && !MakeWindow()) return reply->Error("web_open_failed", "无法创建官网窗口");
    pending = std::move(reply);
    clearing = erase;
    if (!SetTimer(window, kLimit, IsConsent() ? 90000 : verifying ? 30000 : (erase ? 12000 : 10000), nullptr))
      return Fail("timeout", "无法启动官网窗口");
    if (view) return Go();
    const auto hr = CreateCoreWebView2EnvironmentWithOptions(
        nullptr, directory.c_str(), nullptr,
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak = weak_from_this(), token = generation](
                HRESULT status, ICoreWebView2Environment* env) -> HRESULT {
              if (auto self = weak.lock(); self && token == self->generation) {
                if (FAILED(status) || !env)
                  self->EnvironmentFailed(status);
                else
                  self->Attach(env);
              }
              return S_OK;
            })
            .Get());
    if (FAILED(hr)) EnvironmentFailed(hr);
  }

  void Qq(const QqWebQuery& query, Reply reply) {
    if (!personalQQ || !view || loading || clearing) {
      return reply->Error("web_changed", "请在官网重新扫码");
    }
    const auto url = Source(view.Get());
    const auto ticket = qq.Start(url, query, std::move(reply));
    if (ticket.empty()) return;
    static const std::wstring script = Reader(202);
    const bool checking = query.section == "verify";
    if (script.empty() || !SetTimer(window, kQqDeadline, checking ? 4200 : 21000, nullptr))
      return qq.Cancel("unavailable");
    const auto js = script + L"(" + JsString(ticket) + L"," + JsString(url) + L"," +
                    JsString(Wide(query.section)) + L"," + std::to_wstring(query.offset) +
                    L"," + std::to_wstring(query.limit) + L"," + JsString(Wide(query.item)) +
                    L"," + JsString(qq.owner()) + L")";
    const auto hr = view->ExecuteScript(
        js.c_str(),
        Callback<ICoreWebView2ExecuteScriptCompletedHandler>([weak = weak_from_this(),
                                                              ticket](HRESULT status,
                                                                      LPCWSTR) -> HRESULT {
          if (auto self = weak.lock(); self && FAILED(status) && self->qq.matches(ticket))
            self->qq.Cancel("unavailable");
          return S_OK;
        }).Get());
    if (FAILED(hr)) qq.Cancel("unavailable");
  }

  void Read(Reply reply) {
    if (!view || clearing) return reply->Error("web_closed", "官网窗口已关闭");
    const auto url = Source(view.Get());
    if (personalQQ && !loading && QqWebRequest::PersonalPage(url)) {
      QqWebQuery query;
      query.section = "verify";
      return Qq(query, std::move(reply));
    }
    if (personalQQ || loading || !Readable(site, url)) {
      return reply->Success(Value(
          Map{{Value("xlWebsiteEvidence"), Value(loading ? "{\"loading\":true}" : "{}")}}));
    }
    // Compare the page before execution, within the script and in the
    // completion handler. Never run the reader on any sign-in origin.
    static const std::wstring script = Reader();
    if (script.empty()) return reply->Error("web_snapshot_failed", "缺少官网页面读取组件");
    const std::string selected = target == url ? selection : "";
    const auto js = L"(function(site,expected,personalQQ,selectedPlaylist){\n" + script +
                    L"})(" + JsString(Wide(id)) + L"," + JsString(url) + L",false," +
                    JsString(Wide(selected)) + L")";
    std::shared_ptr<Result> once = std::move(reply);
    const auto hr = view->ExecuteScript(
        js.c_str(),
        Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
            [weak = weak_from_this(), token = generation, page = navigation, url, selected,
             once](HRESULT status, LPCWSTR value) -> HRESULT {
              auto self = weak.lock();
              if (!self || self->generation != token || !self->view) {
                once->Error("web_closed", "官网窗口已关闭");
              } else if (page != self->navigation || Source(self->view.Get()) != url) {
                once->Error("web_changed", "官网页面已切换，请重新同步");
              } else {
                const auto json = Utf8(value);
                if (FAILED(status) || json.empty() || json.front() != '{') {
                  once->Error("web_snapshot_failed", "无法读取官网页面，请重试");
                } else {
                  once->Success(Value(Map{{Value("xlWebsiteEvidence"), Value(json)},
                                          {Value("selectedPlaylist"), Value(selected)}}));
                }
              }
              return S_OK;
            })
            .Get());
    if (FAILED(hr)) once->Error("web_snapshot_failed", "无法读取官网页面");
  }
};

WebHost::WebHost(Channel& accounts, std::wstring root)
    : accounts_(accounts), root_(std::move(root)),
      chinese_(PRIMARYLANGID(GetUserDefaultUILanguage()) == LANG_CHINESE) {}
WebHost::~WebHost() = default;

void WebHost::SetLanguage(bool chinese) {
  chinese_ = chinese;
  for (const auto& entry : pages_) {
    const auto& page = entry.second;
    if (!page) continue;
    page->chinese = chinese;
    if (page->window) SetWindowTextW(page->window, page->Title().c_str());
  }
}

void WebHost::Consent(const Call& call, Reply reply) {
  auto& page = pages_["qq-consent"];
  if (call.method_name() == "cancel") {
    if (page && page->pending && page->consent.attempt == Text(call.arguments(), "attempt"))
      page->Close(false);
    return reply->Success();
  }
  if (call.method_name() != "authorize") return reply->NotImplemented();
  if (page && page->pending) return reply->Error("busy", "QQ 授权正在进行");
  QqConsent request;
  if (root_.empty() || !request.Parse(call.arguments()))
    return reply->Error("invalid_arguments", "无效的 QQ 互联授权请求");
  page = std::make_shared<Page>(accounts_, "qq", root_, chinese_, true);
  page->consent = std::move(request);
  page->Open(Text(call.arguments(), "page"), false, std::move(reply));
  if (!page->pending) page->Close(false);
}

void WebHost::Invoke(const Call& call, Reply reply) {
  const auto& method = call.method_name();
  const auto id = Text(call.arguments(), "provider");
  if (root_.empty()) return reply->Error("web_open_failed", "无法打开本机数据目录");
  if (!kSites.count(id)) return reply->Error("unsupported", "此平台不支持官网窗口");
  if (id == "netease" && (method == "neteaseVerify" || method == "neteaseVerifyCancel")) {
    auto& verification = pages_["netease-verification"];
    const auto attempt = Text(call.arguments(), "attempt");
    if (method == "neteaseVerifyCancel") {
      if (verification && verification->challenge.Matches(attempt))
        verification->Close(false);
      return reply->Success();
    }
    if (!verification)
      verification = std::make_shared<Page>(accounts_, id, root_, chinese_, true);
    return verification->Open(attempt, false, std::move(reply));
  }
  auto& page = pages_[id];
  if (!page) page = std::make_shared<Page>(accounts_, id, root_, chinese_);
  if (method == "qqLibraryPage" || method == "qqStreamUri" || method == "qqSetFavorite") {
    QqWebQuery request;
    if (!request.Parse(call)) return reply->Error("invalid_arguments", "无效的 QQ 曲库请求");
    return page->Qq(request, std::move(reply));
  }
  if (method == "webSnapshot") return page->Read(std::move(reply));
  if (method == "webClose") {
    page->Close(false);
    return reply->Success();
  }
  if (method == "webNavigate" || method == "webOpen" || method == "webClear") {
    const auto action = method == "webNavigate" ? Text(call.arguments(), "destination") : "";
    if (method == "webNavigate" && action.empty())
      return reply->Error("invalid_arguments", "缺少官网入口");
    return page->Open(action, method == "webClear", std::move(reply));
  }
  reply->NotImplemented();
}

bool WebHost::CheckPolicy() {
  QqConsent request;
  request.state = std::wstring(32, L'a');
  const std::wstring jump = L"https://graph.qq.com/oauth2.0/login_jump";
  if (!request.Allow(jump, true) || !request.Allow(jump + L"?trace=1", true) ||
      request.Allow(jump, false) || request.Allow(jump + L"/other", true) ||
      request.Allow(L"https://graph.qq.com.example.com/oauth2.0/login_jump", true)) return false;
  const std::wstring url =
      L"https://graph.qq.com/oauth2.0/authorize?client_id=100497308&response_type=code"
      L"&scope=get_user_info&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3F"
      L"login_type%3D1&state=" + request.state;
  if (!request.Allow(url, false) || request.Allow(url, true) || request.Allow(url + L"b", false) ||
      request.Allow(url + L"&state=" + request.state, false) ||
      request.Allow(L"https://graph.qq.com.example.com/oauth2.0/authorize", false)) return false;
  const auto& site = kSites.at("apple");
  return Reader().size() > 10000 && Reader(202).size() > 30000 &&
         NeteaseVerification::CheckPolicy(Reader(203)) && QqWebRequest::CheckPolicy() &&
         Allowed(site, L"https://music.apple.com/library/") &&
         Allowed(site, L"https://idmsa.apple.com/") &&
         !Readable(site, L"https://idmsa.apple.com/") &&
         Allowed(site, L"about:blank", true) && !Allowed(site, L"about:blank") &&
         !Allowed(site, L"https://music.apple.com.example.com/") &&
         !Allowed(site, L"https://music.apple.com:8443/") &&
         !Allowed(site, L"https://example.com@music.apple.com/") &&
         !Allowed(site, L"http://music.apple.com/") && !Allowed(site, L"https://y.qq.com/") &&
         Destination("apple", "https://music.apple.com/login").empty() &&
         !Destination("apple", "https://music.apple.com/library/playlist/p.TEST").empty() &&
         !Destination("netease", "https://music.163.com/#/song?id=7").empty();
}
}  // namespace xl
