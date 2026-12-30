#ifndef XLMUSIC_WEB_HOST_H_
#define XLMUSIC_WEB_HOST_H_

#include <map>
#include "channels.h"

namespace xl {
// Each site owns an independent WebView2 profile, window and navigation
// policy. The account channel has no generic eval, arbitrary URL or cookie API.
class WebHost {
 public:
  WebHost(Channel& accounts, std::wstring root);
  ~WebHost();
  void Invoke(const Call& call, Reply reply);
  void Consent(const Call& call, Reply reply);
  void SetLanguage(bool chinese);
  bool chinese() const { return chinese_; }
  static bool CheckPolicy();

 private:
  struct Page;
  Channel& accounts_;
  const std::wstring root_;
  bool chinese_;
  std::map<std::string, std::shared_ptr<Page>> pages_;
};
}  // namespace xl
#endif
