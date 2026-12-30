#ifndef XLMUSIC_PLAYER_HOST_H_
#define XLMUSIC_PLAYER_HOST_H_

#include <map>
#include "channels.h"

namespace xl {
// App-specific controls for an explicitly connected external player. The
// player's own published media session is managed separately by MediaHost.
class PlayerHost {
 public:
  explicit PlayerHost(HWND window);
  ~PlayerHost();
  void Invoke(const Call& call, Reply reply);
  bool Message(UINT message, WPARAM request);
  static bool CheckPolicy();

 private:
  struct Mailbox;
  std::shared_ptr<Mailbox> mailbox_;
  std::map<WPARAM, Reply> replies_;
  WPARAM next_ = 0;
};
}  // namespace xl
#endif
