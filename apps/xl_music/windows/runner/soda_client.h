#ifndef XLMUSIC_SODA_CLIENT_H_
#define XLMUSIC_SODA_CLIENT_H_

namespace xl {
enum class SodaLaunch { opened, missing, untrusted, failed };
SodaLaunch OpenSodaClient();
bool CheckSodaClientPolicy();
}  // namespace xl
#endif
