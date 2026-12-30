#ifndef XLMUSIC_QQ_WEB_REQUEST_H_
#define XLMUSIC_QQ_WEB_REQUEST_H_

#include "channels.h"

namespace xl {
// One authorized request, bound to an exact personal page and account.
// The page cannot send commands to Flutter or select arbitrary operations.
struct QqWebQuery {
  std::string section;
  std::string item;
  int64_t offset = 0;
  int64_t limit = 1;

  bool Parse(const Call& call);
};

class QqWebRequest {
 public:
  static bool PersonalPage(std::wstring url);
  static bool CheckPolicy();
  std::wstring Start(const std::wstring& url, const QqWebQuery& query, Reply reply);
  void Receive(const std::wstring& origin, const std::wstring& current,
               const std::string& message);
  void Cancel(const char* code);
  void Invalidate();
  bool matches(const std::wstring& ticket) const { return pending_ && ticket == ticket_; }
  bool pending() const { return pending_ != nullptr; }
  const std::wstring& ticket() const { return ticket_; }
  const std::wstring& owner() const { return owner_; }

 private:
  std::wstring url_;
  std::wstring owner_;
  std::wstring ticket_;
  std::string section_;
  Reply pending_;
};
}  // namespace xl
#endif
