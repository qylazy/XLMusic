import 'dart:typed_data';

import 'connection.dart';
import 'models.dart';

abstract interface class QrSearchProvider {
  Future<AccountPage> searchTracks(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  );
}

abstract interface class QrArtistSearchProvider {
  Future<AccountPage> searchArtists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  );
}

/// Catalog playlist search is distinct from listing the user's library.
/// Only a connector with this capability receives playlist search terms.
abstract interface class QrPlaylistSearchProvider {
  Future<AccountPage> searchPlaylists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  );
}

abstract interface class QrFavoriteProvider {
  Future<void> setFavorite(
    String credential,
    String trackId,
    bool favorite,
    AccountOperation op,
  );
}

abstract interface class QrAccountProvider {
  Map<String, String> get methods;
  List<String> get hosts;
  Future<QrChallenge> start(String method, AccountOperation op);
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op);
  Future<AccountProfile> profile(String credential, AccountOperation op);
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  );
}

abstract interface class QrLibraryCache {
  /// Releases library data for the current session. Pending requests must check
  /// their [AccountOperation] before storing data in the cache.
  void clearLibraryCache();
}

abstract interface class QrLikesProvider {
  Future<AccountPage> likes(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  );
}

abstract interface class QrRecommendationsProvider {
  Future<AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  );
}

abstract interface class QrDailyProvider {
  Future<AccountPage> daily(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  );
}

abstract interface class QrStreamProvider {
  Future<Uri> streamUri(String credential, String trackId, AccountOperation op);
}

abstract interface class QrStandardMp3StreamProvider {
  /// Requests a fresh, fully authorized standard MP3 for the same account and
  /// track after the audio CDN rejects the original request.
  Future<Uri> standardMp3StreamUri(
    String credential,
    String trackId,
    AccountOperation op,
  );
}

abstract interface class QrAlternateMp3StreamProvider {
  /// Revalidates the current grant before resolving an alternate official MP3.
  /// Call only after the CDN rejects the original and refreshed full-track URLs.
  Future<Uri> alternateMp3StreamUri(
    String credential,
    String trackId,
    AccountOperation op,
  );
}

const qrStreamVersionUnavailable = AccountException(
  AccountErrorCode.forbidden,
  '网易云音乐当前版本不可播放，请尝试其他版本或平台',
);

const qrStreamNotAuthorized = AccountException(
  AccountErrorCode.forbidden,
  '当前账号没有这首歌曲的完整播放权限',
);

const qrStreamAddressMissing = AccountException(
  AccountErrorCode.notFound,
  '音乐平台未返回这首歌曲的播放地址',
);

const qrStreamInvalidResponse = AccountException(
  AccountErrorCode.invalidResponse,
  '音乐平台返回的播放信息无法识别',
);

const qrStreamUnsafeMedia = AccountException(
  AccountErrorCode.forbidden,
  '音乐平台返回的播放地址或音频格式无法安全使用',
);

class QrChallenge {
  const QrChallenge({
    required this.session,
    this.data,
    this.image,
    this.ttl = const Duration(seconds: 120),
    this.interval = const Duration(seconds: 2),
  });

  final Object session;
  final String? data;
  final Uint8List? image;
  final Duration ttl;
  final Duration interval;
}

class QrPoll {
  const QrPoll(
    this.phase, {
    this.credential,
    this.message,
    this.verifiedProfile,
    this.awaitingSession = false,
  });
  final bool awaitingSession;

  final QrPhase phase;
  final String? credential;

  /// Only set after a separate authenticated exchange has established the
  /// owner of [credential]. A scan status or an unverified nickname is insufficient.
  final AccountProfile? verifiedProfile;
  final String? message;
}

enum QrPhase {
  preparing,
  waiting,
  scanned,
  verifying,
  confirmed,
  expired,
  cancelled,
  failed,
}

class QrLoginView {
  const QrLoginView({
    required this.phase,
    required this.method,
    this.data,
    this.image,
    this.expiresAt,
    this.message,
    this.pollCount = 0,
    this.checking = false,
    this.manualCheck = false,
    this.retrying = false,
    this.needsVerification = false,
    this.verificationOpen = false,
    this.awaitingSession = false,
  });

  final QrPhase phase;
  final String method;
  final String? data;
  final Uint8List? image;
  final DateTime? expiresAt;
  final String? message;
  final int pollCount;
  final bool checking;
  final bool manualCheck;
  final bool retrying;

  /// Scan status requires the user to complete an interactive safety check.
  final bool needsVerification;

  /// The native verification window is waiting for the user to finish or close it.
  final bool verificationOpen;
  final bool awaitingSession;
}
