import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'cloud_cover_url.dart';
import 'connection.dart';
import 'models.dart';

const _libraryScope = 'user-library-read';
const _existingScopes = {
  'playlist-read-private',
  'user-read-playback-state',
  'user-modify-playback-state',
};
const spotifyScopes = {..._existingScopes, _libraryScope};

bool isSpotifyClientId(String value) =>
    RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(value);

bool isSpotifyId(String value) =>
    RegExp(r'^[A-Za-z0-9]{1,64}$').hasMatch(value);

const spotifyReauthorize = AccountException(
  AccountErrorCode.unauthorized,
  'Spotify 授权已失效，请重新连接',
);

final class SpotifyGrant {
  const SpotifyGrant({
    required this.clientId,
    required this.access,
    required this.refresh,
    required this.expiresAt,
    required this.authorizedAt,
    this.canReadLibrary,
  });

  static SpotifyGrant decode(String value) {
    final data = jsonDecode(value);
    if (data
        case {
          'clientId': String clientId,
          'access': String access,
          'refresh': String refresh,
          'expiresAt': int expiresAt,
          'authorizedAt': int authorizedAt,
        }
        when isSpotifyClientId(clientId) &&
            access.isNotEmpty &&
            refresh.isNotEmpty) {
      return SpotifyGrant(
        clientId: clientId,
        access: access,
        refresh: refresh,
        expiresAt: DateTime.fromMillisecondsSinceEpoch(expiresAt, isUtc: true),
        authorizedAt: DateTime.fromMillisecondsSinceEpoch(
          authorizedAt,
          isUtc: true,
        ),
        canReadLibrary: switch (data['canReadLibrary']) {
          final bool granted => granted,
          _ => null,
        },
      );
    }
    throw const FormatException('Invalid Spotify grant');
  }

  final String clientId;
  final String access;
  final String refresh;
  final DateTime expiresAt;
  final DateTime authorizedAt;
  final bool? canReadLibrary;

  bool refreshExpiredAt(DateTime now) {
    final date = authorizedAt.toUtc();
    final lastDay = DateTime.utc(date.year, date.month + 7, 0).day;
    final expiry = DateTime.utc(
      date.year,
      date.month + 6,
      min(date.day, lastDay),
      date.hour,
      date.minute,
      date.second,
      date.millisecond,
    );
    return !now.isBefore(expiry);
  }

  String encode() => jsonEncode({
    'clientId': clientId,
    'access': access,
    'refresh': refresh,
    'expiresAt': expiresAt.millisecondsSinceEpoch,
    'authorizedAt': authorizedAt.millisecondsSinceEpoch,
    'canReadLibrary': ?canReadLibrary,
  });
}

final class SpotifyClient {
  SpotifyClient(this._transport, this._callbackFactory, this._clock);

  final SpotifyTransport _transport;
  final SpotifyCallbackFactory _callbackFactory;
  final DateTime Function() _clock;
  final _random = Random.secure();
  DateTime? _limitedUntil;

  DateTime get now => _clock().toUtc();

  String _randomUrlSafe() => base64Url
      .encode(List.generate(32, (_) => _random.nextInt(256)))
      .replaceAll('=', '');

  Future<SpotifyGrant> authorize(
    String clientId,
    AccountOperation operation,
    Future<void> Function(Uri) openExternal,
  ) async {
    final state = _randomUrlSafe();
    final verifier = _randomUrlSafe();
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final callback = await _callbackFactory(state, const Duration(minutes: 3));
    try {
      operation.check();
      final redirect = callback.redirectUri;
      if (redirect.scheme != 'http' ||
          redirect.host != '127.0.0.1' ||
          !redirect.hasPort ||
          redirect.port == 0 ||
          redirect.path != '/callback' ||
          redirect.userInfo.isNotEmpty ||
          redirect.hasQuery ||
          redirect.hasFragment) {
        throw invalidAccountResponse;
      }
      final url = Uri.https('accounts.spotify.com', '/authorize', {
        'response_type': 'code',
        'client_id': clientId,
        'redirect_uri': redirect.toString(),
        'scope': spotifyScopes.join(' '),
        'state': state,
        'code_challenge_method': 'S256',
        'code_challenge': challenge,
      });
      final results = await operation.wait(
        Future.wait<Object?>([
          callback.code,
          openExternal(url)
              .timeout(const Duration(seconds: 15))
              .then<Object?>((_) => null),
        ], eagerError: true),
      );
      operation.check();
      // Close the listener before sending the code to Spotify.
      await callback.close();
      return await _token(clientId, operation, {
        'grant_type': 'authorization_code',
        'code': results.first as String,
        'redirect_uri': redirect.toString(),
        'code_verifier': verifier,
      }, authorizedAt: now);
    } on TimeoutException {
      throw const AccountException(
        AccountErrorCode.timeout,
        '打开 Spotify 登录页超时',
      );
    } on IOException {
      operation.check();
      throw const AccountException(
        AccountErrorCode.network,
        '无法完成本机 Spotify 登录回调',
      );
    } finally {
      await callback.close();
    }
  }

  Future<SpotifyGrant> refresh(SpotifyGrant grant, AccountOperation operation) {
    if (grant.refreshExpiredAt(now)) throw spotifyReauthorize;
    return _token(
      grant.clientId,
      operation,
      {'grant_type': 'refresh_token', 'refresh_token': grant.refresh},
      previous: grant,
      authorizedAt: grant.authorizedAt,
    );
  }

  Future<SpotifyGrant> _token(
    String clientId,
    AccountOperation operation,
    Map<String, String> fields, {
    SpotifyGrant? previous,
    required DateTime authorizedAt,
  }) async {
    final response = await _send(
      SpotifyRequest(
        'POST',
        Uri.https('accounts.spotify.com', '/api/token'),
        headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
        body: Uri(queryParameters: {...fields, 'client_id': clientId}).query,
      ),
      operation,
    );
    if (response.status == HttpStatus.badRequest &&
        _json(response.body)['error'] == 'invalid_grant') {
      throw spotifyReauthorize;
    }
    checkSpotifyStatus(response);
    final json = _json(response.body);
    final access = json['access_token'];
    final expiresIn = json['expires_in'];
    final refresh = json['refresh_token'] ?? previous?.refresh;
    final type = json['token_type'];
    final scope = json['scope'];
    if (access is! String ||
        access.isEmpty ||
        refresh is! String ||
        refresh.isEmpty ||
        expiresIn is! int ||
        expiresIn < 1 ||
        expiresIn > 86400 ||
        type is! String ||
        type.toLowerCase() != 'bearer') {
      throw invalidAccountResponse;
    }
    final scopes = scope is String ? scope.split(RegExp(r'\s+')).toSet() : null;
    // Older grants can still refresh the scopes required by the original features.
    if (scope != null &&
        (scopes == null || !scopes.containsAll(_existingScopes))) {
      throw const AccountException(
        AccountErrorCode.forbidden,
        'Spotify 尚未授予读取歌单和控制设备所需的权限',
      );
    }
    return SpotifyGrant(
      clientId: clientId,
      access: access,
      refresh: refresh,
      expiresAt: now.add(Duration(seconds: expiresIn)),
      authorizedAt: authorizedAt,
      canReadLibrary:
          scopes?.contains(_libraryScope) ?? previous?.canReadLibrary,
    );
  }

  Future<SpotifyResponse> api(
    SpotifyGrant grant,
    AccountOperation operation,
    String path, {
    Map<String, String>? query,
    String method = 'GET',
    Map<String, Object?>? body,
  }) => _send(
    SpotifyRequest(
      method,
      Uri.https('api.spotify.com', '/v1$path', query),
      headers: {
        'Authorization': 'Bearer ${grant.access}',
        if (body != null) 'Content-Type': 'application/json',
      },
      body: body == null ? null : jsonEncode(body),
    ),
    operation,
  );

  Future<SpotifyResponse> _send(
    SpotifyRequest request,
    AccountOperation operation,
  ) async {
    operation.check();
    if (_limitedUntil case final until? when now.isBefore(until)) {
      throw _limited(until.difference(now));
    }
    try {
      final response = await operation.wait(_transport(request, operation));
      operation.check();
      if (response.status == HttpStatus.tooManyRequests) {
        final delay = _retryDelay(response.retryAfter);
        _limitedUntil = now.add(delay);
        throw _limited(delay);
      }
      if (response.status >= 300 && response.status < 400) {
        throw const AccountException(
          AccountErrorCode.forbidden,
          '已拒绝 Spotify 请求重定向',
        );
      }
      return response;
    } on TimeoutException {
      throw const AccountException(AccountErrorCode.timeout, 'Spotify 请求超时');
    } on IOException {
      operation.check();
      throw const AccountException(AccountErrorCode.network, '无法连接 Spotify');
    } on FormatException {
      throw invalidAccountResponse;
    }
  }

  Duration _retryDelay(String? header) {
    if (header == null) return const Duration(seconds: 1);
    final seconds = int.tryParse(header.trim());
    if (seconds != null) {
      return Duration(seconds: seconds.clamp(0, 2147483647));
    }
    try {
      final delay = HttpDate.parse(header).difference(now);
      return delay.isNegative ? Duration.zero : delay;
    } on HttpException {
      return const Duration(seconds: 1);
    }
  }

  AccountException _limited(Duration delay) => AccountException(
    AccountErrorCode.rateLimited,
    'Spotify 请求过于频繁，请稍后重试',
    retryAfter: delay,
  );
}

Map<String, dynamic> _json(String body) {
  try {
    final value = jsonDecode(body);
    if (value is Map<String, dynamic>) return value;
  } on FormatException {
    throw invalidAccountResponse;
  }
  throw invalidAccountResponse;
}

Map<String, dynamic> spotifyJson(SpotifyResponse response) {
  checkSpotifyStatus(response);
  return _json(response.body);
}

void checkSpotifyStatus(SpotifyResponse response) {
  switch (response.status) {
    case >= 200 && < 300:
      return;
    case HttpStatus.unauthorized:
      throw spotifyReauthorize;
    case HttpStatus.forbidden:
      throw const AccountException(
        AccountErrorCode.forbidden,
        'Spotify 拒绝访问，请检查应用准入、账号订阅和当前设备权限',
      );
    case HttpStatus.notFound:
      throw const AccountException(
        AccountErrorCode.notFound,
        'Spotify 内容或设备不可用',
      );
    case >= 500:
      throw const AccountException(AccountErrorCode.network, 'Spotify 服务暂时不可用');
    default:
      throw invalidAccountResponse;
  }
}

AccountProfile spotifyProfile(SpotifyResponse response) {
  final data = spotifyJson(response);
  // User IDs can change. Prefer the account identifier on newer /me
  // responses. Keep support for grants returning the legacy payload.
  String? nonBlank(Object? raw) {
    if (raw is! String ||
        raw.trim().isEmpty ||
        raw.length > 512 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw)) {
      return null;
    }
    return raw.trim();
  }

  final user = nonBlank(data['id']);
  final id = nonBlank(data['account_id']) ?? user;
  if (id == null) throw invalidAccountResponse;
  final name = nonBlank(data['display_name']) ?? user ?? 'Spotify 用户';
  return AccountProfile(id, name);
}

AccountPage spotifyPage(
  SpotifyResponse response,
  int offset,
  int limit, {
  required bool tracks,
}) {
  final json = spotifyJson(response);
  final records = json['items'];
  if (records is! List) throw invalidAccountResponse;
  final reportedLimit = json['limit'];
  final step =
      reportedLimit is int && reportedLimit > 0 && reportedLimit <= limit
      ? reportedLimit
      : limit;
  return AccountPage(
    records.map(tracks ? _track : _playlist).whereType<AccountItem>(),
    json['next'] is String && records.isNotEmpty ? offset + step : null,
  );
}

AccountItem? _playlist(Object? data) {
  if (data case {'id': String id, 'name': String name}
      when isSpotifyId(id) && name.trim().isNotEmpty) {
    final owner = switch (data) {
      {'owner': {'display_name': String value}} => value,
      _ => '',
    };
    return AccountItem(
      id,
      name,
      owner,
      sourceUrl: Uri.https('open.spotify.com', '/playlist/$id'),
      coverUrl: _spotifyCover(data['images']),
    );
  }
  return null;
}

AccountItem? _track(Object? data) {
  if (data is! Map || data['is_local'] == true) return null;
  final track = data.containsKey('item') ? data['item'] : data['track'];
  return _catalogTrack(track);
}

AccountPage spotifySearchPage(
  SpotifyResponse response,
  int offset,
  int limit, {
  bool artists = false,
  bool playlists = false,
}) {
  final json = spotifyJson(response);
  final key = playlists
      ? 'playlists'
      : artists
      ? 'artists'
      : 'tracks';
  if (json[key] case {'items': List rows, 'next': final next}
      when rows.length <= limit) {
    return AccountPage(
      rows
          .map(
            playlists
                ? _playlist
                : artists
                ? _catalogArtist
                : _catalogTrack,
          )
          .whereType<AccountItem>(),
      rows.isNotEmpty && next is String ? offset + rows.length : null,
    );
  }
  throw invalidAccountResponse;
}

AccountItem? _catalogArtist(Object? row) {
  if (row case {'id': String id, 'name': String name, 'type': 'artist'}
      when isSpotifyId(id) && name.trim().isNotEmpty) {
    return AccountItem(id, name, '', coverUrl: _spotifyCover(row['images']));
  }
  return null;
}

AccountItem? _catalogTrack(Object? track) {
  if (track case {'id': String id, 'name': String name, 'type': 'track'}
      when isSpotifyId(id) &&
          track['is_local'] != true &&
          track['is_playable'] != false) {
    final artists = switch (track['artists']) {
      final List values =>
        values
            .map(
              (artist) => switch (artist) {
                {'name': String name} => name,
                _ => null,
              },
            )
            .whereType<String>()
            .join('、'),
      _ => '',
    };
    return AccountItem(
      id,
      name,
      artists,
      sourceUrl: Uri.https('open.spotify.com', '/track/$id'),
      album: switch (track['album']) {
        {'name': String name} => name,
        _ => '',
      },
      durationMs: accountTrackDuration(track['duration_ms']),
      coverUrl: switch (track['album']) {
        {'images': final images} => _spotifyCover(images),
        _ => null,
      },
    );
  }
  return null;
}

Uri? _spotifyCover(Object? images) {
  if (images is! List) return null;
  Uri? best;
  Uri? mosaic;
  var bestDistance = 2 * cloudCoverMaxDimension + 1;
  for (final image in images) {
    if (image is! Map) continue;
    final cover = cloudCoverUrl(AccountPlatform.spotify, image['url']);
    if (cover == null) continue;
    if (cover.host == 'mosaic.scdn.co') {
      mosaic ??= cover;
      continue;
    }
    final width = _coverDimensionDistance(image['width']);
    final height = _coverDimensionDistance(image['height']);
    if (width == null || height == null || width + height >= bestDistance) {
      continue;
    }
    best = cover;
    bestDistance = width + height;
    if (bestDistance == 0) break;
  }
  return best ?? mosaic;
}

int? _coverDimensionDistance(Object? size) => switch (size) {
  int value when value > 0 && value <= cloudCoverMaxDimension =>
    (value - cloudCoverThumbnailSize).abs(),
  null => cloudCoverMaxDimension,
  _ => null,
};

List<AccountDevice> spotifyDevices(SpotifyResponse response) {
  final devices = spotifyJson(response)['devices'];
  if (devices is! List) throw invalidAccountResponse;
  return List.unmodifiable([
    for (final device in devices)
      if (device
          case {
            'id': String id,
            'name': String name,
            'type': String type,
            'is_active': bool active,
            'is_restricted': false,
            'is_private_session': false,
          }
          when id.isNotEmpty)
        AccountDevice(id, name, type, active),
  ]);
}
