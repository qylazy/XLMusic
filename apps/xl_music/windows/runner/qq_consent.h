#pragma once

#include "channels.h"
#include <WebView2.h>
#include <wrl.h>
#include <set>
#include <map>

namespace xl {
// Only used in an isolated InPrivate controller for one QR attempt. Dart
// validates the full entry and callback (including the CSRF state) as well.
struct QqConsent {
  std::string attempt;
  std::wstring state;
  std::wstring result;
  List cookies;

  static bool Nonce(const std::string& text) {
    return text.size() == 32 && text.find_first_not_of("0123456789abcdef") == std::string::npos;
  }

  bool Entry(const std::wstring& url) const {
    if (url.size() > 8192 || url.find_first_of(L"#\\\r\n\t ") != std::wstring::npos ||
        (url.rfind(L"https://graph.qq.com/oauth2.0/authorize?", 0) != 0 &&
         url.rfind(L"https://graph.qq.com/oauth2.0/show?", 0) != 0)) return false;
    std::map<std::wstring, std::wstring> fields;
    for (auto start = url.find(L'?') + 1; start < url.size();) {
      const auto end = url.find(L'&', start);
      const auto field = url.substr(start, end - start);
      const auto sep = field.find(L'=');
      if (sep == std::wstring::npos ||
          !fields.emplace(field.substr(0, sep), field.substr(sep + 1)).second) return false;
      if (end == std::wstring::npos) break;
      start = end + 1;
    }
    return fields[L"state"] == state && fields[L"client_id"] == L"100497308" &&
           fields[L"response_type"] == L"code" && fields[L"scope"] == L"get_user_info" &&
           fields[L"redirect_uri"].rfind(L"https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3F", 0) == 0;
  }

  bool Allow(const std::wstring& url, bool frame) const {
    if (frame)
      return url == L"about:blank" || url == L"about:srcdoc" ||
             url.rfind(L"https://xui.ptlogin2.qq.com/cgi-bin/xlogin?", 0) == 0 ||
             url.rfind(L"https://ssl.ptlogin2.graph.qq.com/check_sig?", 0) == 0 ||
             // check_sig can redirect to the exact s_url without a query.
             url == L"https://graph.qq.com/oauth2.0/login_jump" ||
             url.rfind(L"https://graph.qq.com/oauth2.0/login_jump?", 0) == 0;
    return url == L"https://graph.qq.com/oauth2.0/authorize" || Entry(url);
  }

  bool Parse(const Value* args) {
    attempt = Text(args, "attempt");
    const auto token = Text(args, "state");
    state = Wide(token);
    const auto ui = Text(args, "ui");
    const auto values = std::get_if<List>(Find(args, "cookies"));
    if (!Nonce(attempt) || !Nonce(token) || attempt == token || !values ||
        values->size() > 18 || ui.size() != 36 ||
        ui.find_first_not_of("0123456789ABCDEF-") != std::string::npos ||
        !Entry(Wide(Text(args, "page")))) return false;
    const std::set<std::string> paths{"/", "/oauth2.0", "/oauth2.0/", "/oauth2.0/show",
                                      "/oauth2.0/authorize", "/oauth2.0/login_jump"};
    std::set<std::string> seen;
    for (const auto& item : *values) {
      const auto name = Text(&item, "name");
      const auto path = Text(&item, "path");
      const auto value = Text(&item, "value");
      if ((name != "p_uin" && name != "p_skey" && name != "pt_oauth_token") ||
          !paths.count(path) || !seen.insert(name + path).second ||
          value.empty() || value.size() > 4096 || Wide(value).empty() ||
          value.find_first_of(";\r\n") != std::string::npos ||
          !std::get_if<bool>(Find(&item, "httpOnly"))) return false;
    }
    cookies = *values;
    cookies.emplace_back(Map{{Value("name"), Value("ui")}, {Value("value"), Value(ui)},
                             {Value("path"), Value("/")}, {Value("httpOnly"), Value(false)}});
    return true;
  }

  bool Seed(ICoreWebView2* view) {
    using Microsoft::WRL::ComPtr;
    ComPtr<ICoreWebView2_2> api;
    ComPtr<ICoreWebView2CookieManager> jar;
    if (FAILED(view->QueryInterface(IID_PPV_ARGS(&api))) ||
        FAILED(api->get_CookieManager(&jar)) || !jar || FAILED(jar->DeleteAllCookies())) return false;
    for (const auto& item : cookies) {
      ComPtr<ICoreWebView2Cookie> cookie;
      if (FAILED(jar->CreateCookie(Wide(Text(&item, "name")).c_str(),
                                   Wide(Text(&item, "value")).c_str(), L"graph.qq.com",
                                   Wide(Text(&item, "path")).c_str(), &cookie)) || !cookie ||
          FAILED(cookie->put_IsSecure(TRUE)) ||
          FAILED(cookie->put_IsHttpOnly(Flag(Find(&item, "httpOnly")))) ||
          FAILED(jar->AddOrUpdateCookie(cookie.Get()))) return false;
    }
    cookies.clear();
    return true;
  }
};
}  // namespace xl
