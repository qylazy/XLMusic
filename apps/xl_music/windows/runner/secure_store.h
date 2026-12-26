#ifndef XLMUSIC_SECURE_STORE_H_
#define XLMUSIC_SECURE_STORE_H_

#include "channels.h"

namespace xl {
// DPAPI is scoped to the interactive user. The path and protection scope are
// both fixed by the native host, never supplied by a method-channel caller.
class SecureStore {
 public:
  explicit SecureStore(bool verification);
  ~SecureStore();
  SecureStore(const SecureStore&) = delete;
  SecureStore& operator=(const SecureStore&) = delete;
  bool Handle(const Call& call, Result* reply) const;
  std::wstring profile_root() const { return root_; }

 private:
  std::wstring root_;
  bool verification_;
};

bool OpenHttps(const std::string& url);
}  // namespace xl
#endif
