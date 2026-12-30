#ifndef XLMUSIC_NETEASE_VERIFICATION_H_
#define XLMUSIC_NETEASE_VERIFICATION_H_

#include <string>

namespace xl {
// A one-use page for user interaction with the official sign-in widget.
// The sign-in service, not the WebView, ultimately verifies the response.
class NeteaseVerification {
 public:
  static constexpr wchar_t kPage[] = L"https://verification.xlmusic.invalid/";
  enum class Signal { ignored, ready, finished, failed };
  bool Prepare(const std::string& attempt, std::wstring source);
  bool AllowNavigation(const std::wstring& url, bool frame);
  Signal Receive(const std::wstring& origin, const std::wstring& current,
                 const std::wstring& payload);
  const std::wstring& html() const { return html_; }
  const std::wstring& answer() const { return answer_; }
  bool Matches(const std::string& id) const { return !id.empty() && id == attempt_; }
  static bool CheckPolicy(const std::wstring& source);

 private:
  std::string attempt_;
  std::wstring html_;
  std::wstring prefix_;
  std::wstring answer_;
  bool started_ = false;
  bool ready_ = false;
  bool done_ = false;
};
}  // namespace xl
#endif
