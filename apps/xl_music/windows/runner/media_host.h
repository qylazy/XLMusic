#ifndef XLMUSIC_MEDIA_HOST_H_
#define XLMUSIC_MEDIA_HOST_H_
#include "channels.h"

namespace xl {
class MediaHost {
 public:
  MediaHost(flutter::BinaryMessenger* messenger, HWND window, bool verification);
  ~MediaHost();
  bool Message(UINT message, WPARAM wparam, LPARAM lparam);
  void Event(const std::string& name);

 private:
  struct Session;
  std::unique_ptr<Session> session_;
  Channel channel_;
};
}  // namespace xl
#endif
