#ifndef XLMUSIC_LYRICS_HOST_H_
#define XLMUSIC_LYRICS_HOST_H_

#include "channels.h"

namespace xl {
class LyricsHost {
 public:
  LyricsHost(flutter::BinaryMessenger* messenger, HWND window, bool verification);
  ~LyricsHost();

 private:
  struct State;
  Channel channel_;
  std::unique_ptr<State> state_;
};
}  // namespace xl
#endif
