#include "netease_verification.h"

#include <windows.h>
#include <objbase.h>
#include <algorithm>
#include <string_view>

namespace xl {
namespace {
constexpr std::wstring_view kMarker = L"__XL_NONCE__";
}  // namespace

bool NeteaseVerification::Prepare(const std::string& attempt, std::wstring source) {
  if (attempt.size() != 32 ||
      attempt.find_first_not_of("0123456789abcdef") != std::string::npos ||
      source.size() < 1500 || source.find(L"Content-Security-Policy") == std::wstring::npos ||
      source.find(L"window.chrome.webview") == std::wstring::npos)
    return false;
  GUID id{};
  wchar_t word[40]{};
  if (FAILED(CoCreateGuid(&id)) || !StringFromGUID2(id, word, 40)) return false;
  std::wstring nonce(word + 1, 36);
  nonce.erase(std::remove(nonce.begin(), nonce.end(), L'-'), nonce.end());
  unsigned replaced = 0;
  for (auto at = source.find(kMarker); at != std::wstring::npos; at = source.find(kMarker)) {
    source.replace(at, kMarker.size(), nonce);
    ++replaced;
  }
  if (replaced != 2) return false;
  *this = {};
  attempt_ = attempt;
  prefix_ = nonce + L'|';
  html_ = std::move(source);
  return true;
}

bool NeteaseVerification::AllowNavigation(const std::wstring& url, bool frame) {
  if (done_ || attempt_.empty()) return false;
  if (frame) return started_ && (url == L"about:blank" || url == L"about:srcdoc");
  if (url != kPage || started_) return false;
  started_ = true;
  return true;
}

NeteaseVerification::Signal NeteaseVerification::Receive(const std::wstring& origin,
                                                         const std::wstring& current,
                                                         const std::wstring& payload) {
  if (done_ || !started_ || origin != kPage || current != kPage ||
      payload.rfind(prefix_, 0) != 0 || payload.size() > 4160)
    return Signal::ignored;
  auto value = payload.substr(prefix_.size());
  if (value == L"ready" && !ready_) {
    ready_ = true;
    return Signal::ready;
  }
  if (value == L"unavailable") {
    done_ = true;
    return Signal::failed;
  }
  if (!ready_ || value.rfind(L"verified|", 0) != 0) return Signal::ignored;
  done_ = true;
  auto proof = value.substr(9);
  if (proof.empty() || proof.size() > 4096 || proof.front() == L' ' || proof.back() == L' ' ||
      std::any_of(proof.begin(), proof.end(),
                  [](wchar_t c) { return c < 32 || (c >= 127 && c <= 159); }))
    return Signal::failed;
  answer_ = std::move(proof);
  return Signal::finished;
}

bool NeteaseVerification::CheckPolicy(const std::wstring& source) {
  NeteaseVerification page;
  if (page.Prepare("invalid", source) || !page.Prepare(std::string(32, 'a'), source) ||
      page.Matches(std::string(32, 'b')) ||
      page.AllowNavigation(L"https://music.163.com/", false) ||
      page.AllowNavigation(L"about:blank", false) || !page.AllowNavigation(kPage, false) ||
      !page.AllowNavigation(L"about:blank", true) || page.AllowNavigation(kPage, false))
    return false;
  const std::wstring local(kPage);
  auto ready = page.prefix_ + L"ready";
  return page.Receive(local, L"about:srcdoc", ready) == Signal::ignored &&
         page.Receive(local, local, L"other|ready") == Signal::ignored &&
         page.Receive(local, local, ready) == Signal::ready &&
         page.Receive(local, local, ready) == Signal::ignored &&
         page.Receive(local, local, page.prefix_ + L"unavailable") == Signal::failed &&
         page.Receive(local, local, ready) == Signal::ignored && page.answer_.empty();
}
}  // namespace xl
