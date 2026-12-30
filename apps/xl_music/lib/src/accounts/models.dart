import '../music_platform.dart';

export '../music_platform.dart';

enum AccountAuthorization {
  signedOut,
  authorizing,
  authorized,
  denied,
  restricted,
  unavailable,
}

final class AccountCapabilities {
  const AccountCapabilities({
    required this.name,
    required this.description,
    required this.hosts,
    this.website,
    this.canAuthorize = false,
    this.canReadPlaylists = false,
    this.canControlPlayback = false,
  });

  final String name;
  final String description;
  final List<String> hosts;
  final Uri? website;
  final bool canAuthorize;
  final bool canReadPlaylists;
  final bool canControlPlayback;
  bool get canOpenWebsite => website != null;
}

final class AccountState {
  const AccountState({
    required this.platform,
    required this.installed,
    required this.enabled,
    required this.busy,
    required this.authorization,
    required this.capabilities,
    this.profile,
    this.desktop = false,
  });

  final AccountPlatform platform;
  final bool installed;
  final bool enabled;
  final bool busy;
  final AccountAuthorization authorization;
  final AccountCapabilities capabilities;
  final AccountProfile? profile;
  final bool desktop;
  bool get authorized => authorization == AccountAuthorization.authorized;
}

final class AccountProfile {
  const AccountProfile(this.id, this.name);
  final String id;
  final String name;
}

final class AccountItem {
  const AccountItem(
    this.id,
    this.name,
    this.subtitle, {
    this.sourceUrl,
    this.coverUrl,
    this.kugouAlbumId,
    this.versionUnavailable = false,
    this.album = '',
    this.durationMs = 0,
  });
  final String id;
  final String name;
  final String subtitle;
  final Uri? sourceUrl;
  final Uri? coverUrl;
  final int? kugouAlbumId;
  final bool versionUnavailable;
  final String album;
  final int durationMs;
}

int? kugouAlbumIdOf(Object? raw) {
  if (raw is int) return raw > 0 ? raw : null;
  if (raw is! String || !RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(raw)) {
    return null;
  }
  return int.tryParse(raw);
}

int accountTrackDuration(Object? value, {bool seconds = false}) {
  final number = switch (value) {
    int value => value,
    String value => int.tryParse(value) ?? 0,
    _ => 0,
  };
  final scale = seconds ? 1000 : 1;
  return number > 0 && number <= 0x7fffffff ~/ scale ? number * scale : 0;
}

final class AccountWebSnapshot {
  AccountWebSnapshot({
    required this.state,
    required this.name,
    required this.message,
    required Iterable<AccountItem> playlists,
    required Iterable<AccountItem> tracks,
    this.showsFavorites = false,
    this.historyAccountKey,
  }) : playlists = List.unmodifiable(playlists),
       tracks = List.unmodifiable(tracks);

  final String state;
  final String name;
  final String message;
  final List<AccountItem> playlists;
  final List<AccountItem> tracks;
  final bool showsFavorites;
  final String? historyAccountKey;
}

final class AccountDevice {
  const AccountDevice(this.id, this.name, this.type, this.active);
  final String id;
  final String name;
  final String type;
  final bool active;
}

final class AccountPage {
  AccountPage(
    Iterable<AccountItem> items,
    this.nextOffset, {
    this.personalized = false,
  }) : items = List.unmodifiable(items);

  final List<AccountItem> items;
  final int? nextOffset;
  final bool personalized;
  bool get hasMore => nextOffset != null;
}

enum AccountErrorCode {
  inactive,
  busy,
  unsupported,
  unauthorized,
  cancelled,
  timeout,
  invalidInput,
  invalidResponse,
  network,
  rateLimited,
  forbidden,
  notFound,
  noDevice,
  storage,
  native,
  webClosed,
  webRuntime,
}

final class AccountException implements Exception {
  const AccountException(this.code, this.message, {this.retryAfter});

  final AccountErrorCode code;
  final String message;
  final Duration? retryAfter;

  @override
  String toString() => message;
}

const accountCancelled = AccountException(AccountErrorCode.cancelled, '操作已取消');
const invalidAccountResponse = AccountException(
  AccountErrorCode.invalidResponse,
  '音乐平台返回了无法识别的响应',
);

final _invalidHttpsUrlCharacter = RegExp(r'[\s\\\x00-\x1f\x7f]');

Uri? accountHttpsUri(Object? value) {
  if (value is! String || _invalidHttpsUrlCharacter.hasMatch(value)) {
    return null;
  }
  final uri = Uri.tryParse(value);
  return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          !uri.authority.contains('@')
      ? uri
      : null;
}
