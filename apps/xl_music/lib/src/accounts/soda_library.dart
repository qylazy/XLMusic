import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;

import 'connection.dart';
import 'cloud_cover_url.dart';
import 'models.dart';
import 'qr_http.dart';

const _sessionKeys = {'sessionid', 'sessionid_ss', 'sid_guard', 'sid_tt'};
final _invalidCookieOctet = RegExp(
  r'[^\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]',
);
final _invalidCursorChar = RegExp(r'[^\x21-\x7E]');
final _decimalId = RegExp(r'^[1-9][0-9]{0,31}$');
const _pageSize = 50;
const _directoryPath = '/luna/pc/me/playlist';
const _detailPath = '/luna/pc/playlist/detail';
const _recommendationsPath = '/luna/me/playlist/recommend';
const _invalidResponse = AccountException(
  AccountErrorCode.invalidResponse,
  '汽水音乐未返回可读取的歌单数据，请稍后重试',
);
const _unauthorized = AccountException(
  AccountErrorCode.unauthorized,
  '汽水音乐会话无效或已过期，请重新授权',
);
const _verificationRequired = AccountException(
  AccountErrorCode.forbidden,
  '汽水音乐要求额外安全验证，请在官方客户端完成后重试',
);
const _network = AccountException(AccountErrorCode.network, '暂时无法连接汽水音乐，请稍后重试');
const _timeout = AccountException(AccountErrorCode.timeout, '读取汽水音乐歌单超时，请稍后重试');

Future<AccountPage> readSodaLibrary({
  required QrTransport transport,
  required Map<String, String> cookies,
  required String? playlistId,
  required int offset,
  required int limit,
  required AccountOperation op,
}) async {
  op.check();
  _validatePage(playlistId, offset, limit);
  final page = await _SodaPageCursor(playlistId)
      .read(transport, op, _cookieHeader(cookies), offset, limit);
  op.check();
  return page;
}

/// Retains a single traversal without keeping the credential or page requests.
final class SodaLibraryPagination {
  ({
    String ownerId,
    crypto.Digest session,
    String? playlistId,
    bool likes,
    int next,
    _SodaPageCursor cursor,
  })?
  _checkpoint;
  Object _read = Object();
  void Function()? _removeCancellation;

  void clear() {
    _read = Object();
    _checkpoint = null;
    _removeCancellation?.call();
    _removeCancellation = null;
  }

  Future<AccountPage> read({
    required QrTransport transport,
    required Future<(AccountProfile, Map<String, String>)> Function() verify,
    required String? playlistId,
    required bool likes,
    required int offset,
    required int limit,
    required AccountOperation op,
  }) async {
    op.check();
    if (likes) validateSodaLibraryPage(offset, limit);
    final previous = _checkpoint;
    clear();
    final read = _read;
    final (owner, cookies) = await verify();
    op.check();
    _validatePage(playlistId, offset, limit);
    final cookie = _cookieHeader(cookies);
    final session = crypto.sha256.convert(utf8.encode(cookie));
    final resume =
        offset != 0 &&
        previous != null &&
        previous.next == offset &&
        previous.ownerId == owner.id &&
        previous.session == session &&
        previous.playlistId == playlistId &&
        previous.likes == likes;
    final cursor = resume
        ? previous.cursor
        : _SodaPageCursor(
            likes
                ? await _likedPlaylistId(transport, op, cookie, owner.id)
                : playlistId,
            likesOwner: likes ? owner.id : null,
          );
    final page = await cursor.read(transport, op, cookie, offset, limit);
    op.check();
    final next = page.nextOffset;
    // A short list already exhausted on its first read needs no checkpoint.
    if (identical(_read, read) &&
        next != null &&
        cursor.canKeep &&
        (resume ||
            cursor.upstream.next != null ||
            next + cursor.pending.length > _pageSize)) {
      _checkpoint = (
        ownerId: owner.id,
        session: session,
        playlistId: playlistId,
        likes: likes,
        next: next,
        cursor: cursor,
      );
      _removeCancellation = op.onCancel(clear);
    }
    return page;
  }
}

Future<String> _likedPlaylistId(
  QrTransport transport,
  AccountOperation op,
  String cookie,
  String userId,
) async {
  String? likedId;
  // The PC library uses playlist type 1 for likes and 4 for Douyin favorites.
  // https://github.com/lane128/mygo-music-qishui/blob/dfdc0083f90d668947bb9f83fb1f2f6cb356863e/helper/library-actions.mjs
  final directory = _SodaUpstreamCursor();
  while (directory.next != null) {
    final (body, first, more) = await directory.read(
      transport,
      op,
      cookie,
      null,
    );
    for (final playlist in _playlistRows(body, first: first, more: more)) {
      final id = _id(playlist['id']);
      if (id == null) throw _invalidResponse;
      if (!_isLikedPlaylist(playlist) || _ownerId(playlist) != userId) continue;
      if (likedId != null && likedId != id) throw _invalidResponse;
      likedId = id;
    }
  }
  op.check();
  if (likedId == null) {
    throw const AccountException(
      AccountErrorCode.unsupported,
      '汽水音乐未返回当前账号的「我喜欢」歌单标记',
    );
  }
  return likedId;
}

Future<AccountPage> readSodaRecommendations({
  required QrTransport transport,
  required Map<String, String> cookies,
  required int offset,
  required int limit,
  required AccountOperation op,
}) async {
  op.check();
  validateSodaLibraryPage(offset, limit);
  // GetRecommendPlaylist returns the signed-in account's playlist selection in
  // one response, using the same playlist IDs as the PC detail endpoint.
  // https://github.com/sodahub-org/libresoda/blob/b60422e7f49b28ba9d9851e73aa92d79661d9c72/src/soda/playlist.rs
  final body = await _request(
    transport,
    op,
    _cookieHeader(cookies),
    _recommendationsPath,
  );
  op.check();
  if (body['has_more'] != null && body['has_more'] != false) {
    throw _invalidResponse;
  }
  final playlists = _playlistRows(
    body,
    first: true,
    more: false,
  ).map(_playlist).toList();
  final start = min(offset, playlists.length);
  final end = min(start + limit, playlists.length);
  return AccountPage(
    playlists.getRange(start, end),
    end < playlists.length ? end : null,
    personalized: true,
  );
}

void validateSodaLibraryPage(int offset, int limit) {
  if (limit < 1 ||
      limit > _pageSize ||
      offset < 0 ||
      offset > 2147483647 - limit) {
    throw const AccountException(AccountErrorCode.invalidInput, '汽水音乐分页参数无效');
  }
}

void _validatePage(String? playlistId, int offset, int limit) {
  validateSodaLibraryPage(offset, limit);
  if (playlistId != null && _id(playlistId) != playlistId) {
    throw const AccountException(AccountErrorCode.invalidInput, '汽水音乐歌单标识无效');
  }
}

final class _SodaPageCursor {
  _SodaPageCursor(this.playlistId, {this.likesOwner})
    : _seenTracks = likesOwner == null ? null : <String>{};

  final String? playlistId;
  final String? likesOwner;
  final upstream = _SodaUpstreamCursor();
  final Set<String>? _seenTracks;
  List<AccountItem> pending = const [];
  int _position = 0;

  bool get canKeep =>
      pending.length <= _pageSize &&
      upstream._seen.length <= 1024 &&
      (_seenTracks?.length ?? 0) <= 20000;

  Future<AccountPage> read(
    QrTransport transport,
    AccountOperation op,
    String cookie,
    int offset,
    int limit,
  ) async {
    final items = <AccountItem>[];
    final id = playlistId;
    while (true) {
      final skip = min(max(0, offset - _position), pending.length);
      final end = min(skip + limit - items.length, pending.length);
      items.addAll(pending.getRange(skip, end));
      _position += end;
      if (end < pending.length) {
        pending = pending.sublist(end);
        return AccountPage(items, _position);
      }
      if (upstream.next == null) return AccountPage(items, null);

      final (body, first, more) = await upstream.read(
        transport,
        op,
        cookie,
        id,
      );
      final batch = id == null
          ? _playlistRows(
              body,
              first: first,
              more: more,
            ).map(_playlist).toList()
          : _tracks(body, id, first: first, more: more, likesOwner: likesOwner);
      final seenTracks = _seenTracks;
      pending = seenTracks == null
          ? batch
          : batch.where((item) => seenTracks.add(item.id)).toList();
    }
  }
}

final class _SodaUpstreamCursor {
  String? next = '';
  final _seen = {''};
  int? _directoryTotal;
  int _directoryRows = 0;

  // Platform cursors are independent of the visible offset, especially when a
  // detail page contains video entries.
  Future<(Map<String, Object?>, bool, bool)> read(
    QrTransport transport,
    AccountOperation op,
    String cookie,
    String? playlistId,
  ) async {
    op.check();
    final cursor = next!;
    final body = await _request(
      transport,
      op,
      cookie,
      playlistId == null ? _directoryPath : _detailPath,
      cursor: cursor,
      playlistId: playlistId,
    );
    final first = cursor.isEmpty;
    final continuation = _nextCursor(body, cursor, tracks: playlistId != null);
    if (continuation != null && !_seen.add(continuation)) {
      throw _invalidResponse;
    }
    if (body['playlists'] case final List<Object?> rows
        when playlistId == null) {
      if (first) _directoryTotal = _number(body['total_num']);
      _directoryRows += rows.length;
      if (continuation == null && (_directoryTotal ?? 0) > _directoryRows) {
        throw _invalidResponse;
      }
    }
    next = continuation;
    return (body, first, continuation != null);
  }
}

String _cookieHeader(Map<String, String> cookies) {
  if ((!cookies.containsKey('sessionid') && !cookies.containsKey('sessionid_ss')) ||
      cookies.keys.any((key) => !_sessionKeys.contains(key))) {
    throw _unauthorized;
  }
  final pairs = <String>[];
  for (final MapEntry(:key, :value) in cookies.entries) {
    if (value.isEmpty ||
        value.length > 4096 ||
        _invalidCookieOctet.hasMatch(value)) {
      throw _unauthorized;
    }
    pairs.add('$key=$value');
  }
  final header = pairs.join('; ');
  if (header.length > 8192) throw _unauthorized;
  return header;
}

Future<Map<String, Object?>> _request(
  QrTransport transport,
  AccountOperation op,
  String cookie,
  String path, {
  String? cursor,
  String? playlistId,
}) async {
  final request = QrRequest(
    Uri.https('api.qishui.com', path, {
      'aid': '386088',
      if (cursor != null) ...{'count': '$_pageSize', 'cursor': cursor},
      'playlist_id': ?playlistId,
    }),
    headers: {'accept': 'application/json', 'cookie': cookie},
  );
  final QrResponse response;
  try {
    response = await op.wait(transport(request, op));
  } on TimeoutException {
    op.check();
    throw _timeout;
  } on AccountException catch (error) {
    op.check();
    throw switch (error.code) {
      AccountErrorCode.timeout => _timeout,
      AccountErrorCode.invalidResponse => _invalidResponse,
      AccountErrorCode.cancelled => accountCancelled,
      _ => _network,
    };
  } on Exception {
    op.check();
    throw _network;
  }
  op.check();

  final status = response.status;
  if (status >= 300 && status < 400) {
    throw const AccountException(
      AccountErrorCode.invalidResponse,
      '汽水音乐返回了意外的重定向',
    );
  }
  if (_header(response, 'bdturing-verify') != null ||
      _header(response, 'ssa-code') != null) {
    throw _verificationRequired;
  }
  if (status == 408) throw _timeout;
  if (status == 429) throw _rateLimited(response);
  if (status >= 500) throw _network;

  Map<String, Object?>? body;
  try {
    body = _map(jsonDecode(utf8.decode(response.bytes)));
  } on FormatException {
    // Error responses can be plain text or have no body.
  }
  final statusInfo = _map(body?['status_info']);
  final codes = [
    body?['status_code'],
    statusInfo?['code'],
    body?['error_code'],
    _map(body?['data'])?['error_code'],
  ].where((value) => value != null).map(_number).toSet();
  if (codes.contains(2046) || codes.contains(1000006)) {
    throw _verificationRequired;
  }
  if (codes.contains(7) || codes.contains(429)) throw _rateLimited(response);
  if (status == 401 || codes.contains(1000016)) throw _unauthorized;
  if (status == 404 || codes.contains(404)) {
    if (playlistId == null) throw _invalidResponse;
    throw const AccountException(AccountErrorCode.notFound, '该汽水音乐歌单不存在或已不可用');
  }
  if (status == 403 || codes.contains(403)) {
    throw AccountException(
      AccountErrorCode.forbidden,
      playlistId == null ? '汽水音乐拒绝读取账号歌单' : '汽水音乐拒绝读取此歌单',
    );
  }
  if (status != 200 || body == null || codes.any((code) => code != 0)) {
    throw _invalidResponse;
  }
  return body;
}

String? _header(QrResponse response, String name) {
  for (final entry in response.headers.entries) {
    if (entry.key.toLowerCase() == name) {
      for (final value in entry.value) {
        if (value.trim().isNotEmpty) return value.trim();
      }
    }
  }
  return null;
}

AccountException _rateLimited(QrResponse response) {
  final seconds = int.tryParse(_header(response, 'retry-after') ?? '');
  return AccountException(
    AccountErrorCode.rateLimited,
    '汽水音乐当前请求过于频繁，请稍后重试',
    retryAfter: seconds != null && seconds > 0
        ? Duration(seconds: seconds.clamp(1, 3600))
        : null,
  );
}

String? _nextCursor(
  Map<String, Object?> body,
  String current, {
  required bool tracks,
}) {
  final more = body['has_more'];
  if (more != null && more is! bool) throw _invalidResponse;
  if (more == false) return null;
  // List responses can use `cursor`, while detail responses use `next_cursor`.
  final raw = body['next_cursor'] ?? (tracks ? null : body['cursor']);
  final cursor = switch (raw) {
    null => '',
    String value => value,
    int value when value >= 0 => '$value',
    _ => throw _invalidResponse,
  };
  if (cursor.length > 8192 || _invalidCursorChar.hasMatch(cursor)) {
    throw _invalidResponse;
  }
  if (cursor.isEmpty || cursor == '0') {
    if (more == true) throw _invalidResponse;
    return null;
  }
  if (cursor == current) {
    if (tracks && more == null && body['media_resources'] == null) return null;
    throw _invalidResponse;
  }
  return cursor;
}

List<Map<String, Object?>> _playlistRows(
  Map<String, Object?> body, {
  required bool first,
  required bool more,
}) {
  final rows = body['playlists'];
  if (rows is! List) throw _invalidResponse;
  final total = _number(body['total_num']);
  if (first && !more && (total ?? 0) > rows.length) throw _invalidResponse;
  return [for (final row in rows) _map(row) ?? (throw _invalidResponse)];
}

AccountItem _playlist(Map<String, Object?> playlist) {
  final id = _id(playlist['id']);
  final name = _label(playlist['title']) ?? _label(playlist['public_title']);
  if (id == null || name == null) throw _invalidResponse;
  final count = _trackCount(playlist);
  return AccountItem(id, name, count == null ? '' : '$count 首');
}

List<AccountItem> _tracks(
  Map<String, Object?> body,
  String playlistId, {
  required bool first,
  required bool more,
  String? likesOwner,
}) {
  final rawPlaylist = body['playlist'];
  final playlist = _map(rawPlaylist);
  final id = playlist?['id'];
  if ((rawPlaylist != null && playlist == null) ||
      (id != null && _id(id) != playlistId)) {
    throw _invalidResponse;
  }
  if (likesOwner != null &&
      ((first && id == null) ||
          (playlist?['owner'] != null && _ownerId(playlist!) != likesOwner) ||
          (playlist?['type'] != null && !_isLikedPlaylist(playlist!)))) {
    throw _invalidResponse;
  }
  final count = playlist == null ? null : _trackCount(playlist);
  final rows = body['media_resources'];
  if (rows == null && !more && id != null) {
    final zeroCursor = const [0, '0'].contains(body['next_cursor']);
    if (!first || count == 0 || (count == null && zeroCursor)) return const [];
  }
  if (rows is! List || (rows.isEmpty && id == null && !more)) {
    throw _invalidResponse;
  }
  if (first && !more && (count ?? 0) > rows.length) {
    throw _invalidResponse;
  }
  return [for (final row in rows) ?_track(row)];
}

AccountItem? _track(Object? row) {
  final resource = _map(row);
  if (resource == null) throw _invalidResponse;
  final entity = _map(resource['entity']);
  switch (resource['type']) {
    case 'video' || 'ugc_video' || 'mv' || 'ugc_clip':
      return null;
  }
  if (entity?['video'] != null || entity?['video_wrapper'] != null) return null;
  final raw =
      entity?['track'] ??
      _map(entity?['track_wrapper'])?['track'] ??
      resource['track'];
  final track = _map(raw);
  final id = _id(track?['id']);
  final name = _label(track?['name']);
  if (track == null || id == null || name == null) throw _invalidResponse;
  final artists = track['artists'];
  final names = [
    if (artists is List)
      for (final artist in artists) ?_label(_map(artist)?['name']),
  ];
  final covers=_map(_map(track['album'])?['url_cover'])?['urls'];
  return AccountItem(id, name, names.join('、'),
    coverUrl:cloudCoverUrl(AccountPlatform.soda,track['cover_url']??(covers is List?covers.firstOrNull:null)),
    album: _label(_map(track['album'])?['name']) ?? _label(track['album_name']) ?? '',
    durationMs: accountTrackDuration(track['duration_ms'] ?? track['duration']),
  );
}

int? _trackCount(Map<String, Object?> playlist) {
  final primary = _number(playlist['count_tracks']);
  final resource = _number(_map(playlist['resource_cnt'])?['track_cnt']);
  if (primary != null && primary > 0) return primary;
  if (resource != null && resource >= 0) return resource;
  return primary == 0 ? 0 : null;
}

Map<String, Object?>? _map(Object? value) =>
    value is Map<String, Object?> ? value : null;
int? _number(Object? value) => switch (value) {
  int value => value,
  String value => int.tryParse(value),
  _ => null,
};

String? _id(Object? value) {
  final text = switch (value) {
    int value => '$value',
    String value => value,
    _ => '',
  };
  final match = _decimalId.firstMatch(text);
  return match != null && match.end == text.length ? text : null;
}

String? _label(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

String? _ownerId(Map<String, Object?> playlist) =>
    _id(_map(playlist['owner'])?['id']);

bool _isLikedPlaylist(Map<String, Object?> playlist) {
  final type = playlist['type'];
  return type is int && type == 1;
}
