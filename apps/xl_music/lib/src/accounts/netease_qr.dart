import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

import 'cloud_cover_url.dart';
import 'connection.dart';
import 'models.dart';
import 'qr.dart';
import 'qr_http.dart';

part 'netease_playback.dart';

final class NeteaseQrProvider
    implements
        QrAccountProvider,
        QrLikesProvider,
        QrSearchProvider,
        QrArtistSearchProvider,
        QrPlaylistSearchProvider,
        QrFavoriteProvider,
        QrRecommendationsProvider,
        QrDailyProvider,
        QrStreamProvider,
        QrStandardMp3StreamProvider,
        QrAlternateMp3StreamProvider,
        QrLibraryCache {
  NeteaseQrProvider({QrTransport? transport})
    : _transport = transport ?? qrTransportFor(_hosts),
      _system = Platform.operatingSystem,
      _random = Random.secure();

  /// Allows offline tests to inspect the encrypted request with known entropy.
  NeteaseQrProvider.forTesting(this._transport, this._random, {String? system})
    : _system = system ?? Platform.operatingSystem;

  final String _system;

  static const _host = 'music.163.com';
  static const _hosts = [_host];
  static const _method = 'app';
  // The official web login uses type 1 for both issuing and polling the code.
  static const _qrType = 1;
  static const _startPath = '/login/qrcode/unikey';
  static const _pollPath = '/login/qrcode/client/login';
  static const _accountPath = '/nuser/account/get';
  static const _loginStatusPath = '/w/nuser/account/get';
  static const _editPlaylistPath = '/playlist/manipulate/tracks';
  static const _likedPlaylistType = 5;
  static const _maxPageSize = 50;
  static const _maxSnapshotTracks = 20000;
  static const _maxOffset = 2147483647;
  static const _unauthorized = AccountException(
    AccountErrorCode.unauthorized,
    '网易云音乐会话无效，请重新扫码登录',
  );
  static const _invalidResponse = AccountException(
    AccountErrorCode.invalidResponse,
    '网易云音乐返回了无法识别的响应',
  );

  final QrTransport _transport;
  final Random _random;
  ({
    String ownerId,
    crypto.Digest session,
    List<AccountItem> items,
    bool personalized,
  })?
  _recommendationSnapshot;
  ({String ownerId, crypto.Digest session, List<AccountItem> items})?
  _dailySnapshot;
  ({
    String ownerId,
    crypto.Digest session,
    String playlistId,
    bool likes,
    List<String> ids,
    int next,
  })?
  _trackSnapshot;
  Object _trackRead = Object();
  void Function()? _removeTrackCancellation;

  @override
  Map<String, String> get methods => const {_method: '网易云音乐 App 扫码'};

  @override
  List<String> get hosts => _hosts;

  @override
  void clearLibraryCache() {
    _recommendationSnapshot = null;
    _dailySnapshot = null;
    _clearTrackSnapshot();
  }

  void _clearTrackSnapshot() {
    _trackRead = Object();
    _trackSnapshot = null;
    _removeTrackCancellation?.call();
    _removeTrackCancellation = null;
  }

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async {
    op.check();
    if (method != _method) {
      throw const AccountException(
        AccountErrorCode.unsupported,
        '网易云音乐不支持此扫码方式',
      );
    }
    final (body, response) = await _post(_startPath, {'type': _qrType}, op);
    _requireSuccess(body['code'], response, _startPath);
    final key = body['unikey'];
    if (key is! String || !_qrKey.hasMatch(key)) {
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '网易云音乐未返回有效的登录二维码，请重新获取',
      );
    }
    final session = _NeteaseQrSession(this, key)..updateCookies(response);
    return QrChallenge(
      session: session,
      data: Uri.https(_host, '/login', {'codekey': key}).toString(),
    );
  }

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async {
    op.check();
    final session = challenge.session;
    if (session is! _NeteaseQrSession || !identical(session.provider, this)) {
      throw const AccountException(
        AccountErrorCode.invalidInput,
        '网易云音乐扫码会话无效',
      );
    }
    final data = {'type': _qrType, 'key': session.key};
    final cookies = Map<String, String>.of(session.cookies);
    var (body, response) = await _post(_pollPath, data, op, cookies: cookies);
    if (body['code'] == 8821 && !session.verificationRequested) {
      final verification = op.requestNeteaseQrVerification();
      if (verification != null) {
        session.verificationRequested = true;
        final secureCaptcha = await op.wait(verification);
        (body, response) = await _post(
          _pollPath,
          {...data, 'secureCaptcha': secureCaptcha},
          op,
          cookies: cookies,
        );
      }
    }
    switch (body['code']) {
      case 800:
        session.cookies.clear();
        return const QrPoll(QrPhase.expired);
      case 801:
        session.updateCookies(response);
        return const QrPoll(QrPhase.waiting);
      case 802:
        session.updateCookies(response);
        return const QrPoll(QrPhase.scanned);
      case 803:
        session.cookies.clear();
        // Only a successful poll can supply the account token via Set-Cookie.
        final musicU = response.cookies['MUSIC_U'];
        final csrf = response.cookies['__csrf'];
        if (!_validCookie(musicU) ||
            (csrf != null && csrf.isNotEmpty && !_validCookie(csrf))) {
          throw const AccountException(
            AccountErrorCode.invalidResponse,
            '网易云音乐已确认扫码，但未返回有效登录凭据，请重新获取二维码',
          );
        }
        return QrPoll(
          QrPhase.confirmed,
          credential: jsonEncode({
            'MUSIC_U': musicU,
            if (csrf != null && csrf.isNotEmpty) '__csrf': csrf,
          }),
        );
      default:
        throw _responseError(body['code'], response, _pollPath);
    }
  }

  @override
  Future<AccountProfile> profile(String credential, AccountOperation op) async {
    op.check();
    final read = _trackRead;
    try {
      final cookies = _readCredential(credential);
      final owner = await _profile(cookies, op);
      final snapshot = _trackSnapshot;
      if (identical(_trackRead, read) &&
          snapshot != null &&
          (snapshot.ownerId != owner.id ||
              snapshot.session != _trackSession(cookies))) {
        _clearTrackSnapshot();
      }
      return owner;
    } on AccountException catch (error) {
      if (identical(_trackRead, read) &&
          error.code == AccountErrorCode.unauthorized) {
        _clearTrackSnapshot();
      }
      rethrow;
    }
  }

  Future<AccountProfile> _profile(
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    Map<String, dynamic>? body;
    try {
      body = await _read(_accountPath, const {}, cookies, op);
    } on AccountException catch (error) {
      if (error.code != AccountErrorCode.notFound) rethrow;
    }
    switch (body) {
      case null || {'account': null, 'profile': null}:
        // The web login status route also reports the current account.
        return _accountProfile(
          await _read(_loginStatusPath, const {}, cookies, op),
        );
      default:
        return _accountProfile(body);
    }
  }

  static AccountProfile _accountProfile(Map<String, dynamic> body) {
    if (body case {'account': null} || {'profile': null}) throw _unauthorized;
    if (body['account']
        case {'anonimousUser': true} || {'anonymousUser': true}) {
      throw _unauthorized;
    }
    if (body
        case {
          'account': {'id': final accountId},
          'profile': {'userId': final userId, 'nickname': String name},
        }
        when name.trim().isNotEmpty) {
      final id = _id(userId);
      if (id != null && id == _id(accountId)) return AccountProfile(id, name);
    }
    throw const AccountException(
      AccountErrorCode.invalidResponse,
      '网易云音乐返回的本人账号资料不完整或不一致，请重新扫码登录',
    );
  }

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    op.check();
    _checkPage(offset, limit, playlistId: playlistId);
    if (playlistId != null) {
      return _tracks(credential, playlistId, offset, limit, op);
    }
    final cookies = _readCredential(credential);
    final owner = await _profile(cookies, op);
    final (lists, next) = await _userPlaylists(
      owner.id,
      offset,
      limit,
      cookies,
      op,
    );
    // Removed/private entries may be incomplete. Keep the server offset,
    // including skipped rows, so later pages don't repeat the same records.
    final items = lists.map(_tryPlaylistItem).whereType<AccountItem>().toList();
    if (lists.isNotEmpty && items.isEmpty) {
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '网易云音乐返回的个人歌单缺少有效编号或名称，请稍后刷新',
      );
    }
    return AccountPage(items, next);
  }

  @override
  Future<AccountPage> likes(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    op.check();
    _checkPage(offset, limit);
    return _tracks(credential, null, offset, limit, op);
  }

  @override
  Future<AccountPage> searchTracks(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    if (credential == null) throw _unauthorized;
    _checkPage(offset, limit);
    final body = await _read(
      '/cloudsearch/pc',
      {'s': query, 'type': 1, 'limit': limit, 'offset': offset, 'total': true},
      _readCredential(credential),
      op,
    );
    if (body['result'] case {'songs': List rows, 'songCount': int count}
        when rows.length <= limit && count >= 0) {
      return AccountPage(
        rows.map(_trackItem),
        rows.isNotEmpty && offset + rows.length < count
            ? offset + rows.length
            : null,
      );
    }
    if (body['result'] case {'songCount': 0}) {
      return AccountPage(const [], null);
    }
    throw invalidAccountResponse;
  }

  @override
  Future<AccountPage> searchPlaylists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    if (credential == null) throw _unauthorized;
    op.check();
    _checkPage(offset, limit);
    final response = await _read(
      '/cloudsearch/pc',
      {
        's': query,
        'type': 1000,
        'limit': limit,
        'offset': offset,
        'total': true,
      },
      _readCredential(credential),
      op,
    );
    final result = response['result'];
    if (result case {'playlistCount': 0}) return AccountPage(const [], null);
    if (result case {'playlists': List rows, 'playlistCount': int count}
        when rows.length <= limit && count > 0) {
      final end = offset + rows.length;
      return AccountPage(
        rows.map(_playlistItem),
        rows.isNotEmpty && end < count ? end : null,
      );
    }
    throw invalidAccountResponse;
  }

  @override
  Future<AccountPage> searchArtists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    if (credential == null) throw _unauthorized;
    _checkPage(offset, limit);
    final body = await _read(
      '/cloudsearch/pc',
      {
        's': query,
        'type': 100,
        'limit': limit,
        'offset': offset,
        'total': true,
      },
      _readCredential(credential),
      op,
    );
    final result = body['result'];
    if (result case {'artistCount': 0}) return AccountPage(const [], null);
    if (result case {'artists': List rows, 'artistCount': int count}
        when rows.length <= limit && count >= 0) {
      return AccountPage(
        rows.map(_artistItem),
        rows.isNotEmpty && offset + rows.length < count
            ? offset + rows.length
            : null,
      );
    }
    throw invalidAccountResponse;
  }

  static AccountItem _artistItem(Object? row) {
    if (row case {'id': final id, 'name': String name}
        when _id(id) != null && name.trim().isNotEmpty) {
      final artist = row as Map;
      return AccountItem(
        _id(id)!,
        name,
        '',
        coverUrl:
            cloudCoverUrl(AccountPlatform.netease, artist['img1v1Url']) ??
            cloudCoverUrl(AccountPlatform.netease, artist['picUrl']),
      );
    }
    throw invalidAccountResponse;
  }

  @override
  Future<void> setFavorite(
    String credential,
    String trackId,
    bool favorite,
    AccountOperation op,
  ) async {
    if (_id(trackId) == null) throw invalidAccountResponse;
    final cookies = _readCredential(credential);
    final owner = await _profile(cookies, op);
    final playlist = await _likedPlaylistId(owner.id, cookies, op);
    final (body, response) = await _post(
      _editPlaylistPath,
      {
        'op': favorite ? 'add' : 'del',
        'pid': int.parse(playlist),
        'trackIds': jsonEncode([int.parse(trackId)]),
      },
      op,
      cookies: cookies,
    );
    // A successful add and an already-present item have the same desired state.
    if (body['code'] != 200 && !(favorite && body['code'] == 502)) {
      _requireSuccess(body['code'], response, _editPlaylistPath);
    }
    _clearTrackSnapshot();
  }

  Future<String> _likedPlaylistId(
    String ownerId,
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    final seen = <String>{};
    var playlistOffset = 0;
    while (true) {
      final (lists, next) = await _userPlaylists(
        ownerId,
        playlistOffset,
        _maxPageSize,
        cookies,
        op,
      );
      final previousSize = seen.length;
      final matches = <String>{};
      for (final value in lists) {
        if (value is! Map) throw invalidAccountResponse;
        final id = _id(value['id']) ?? (throw invalidAccountResponse);
        seen.add(id);
        if (value['specialType'] == _likedPlaylistType &&
            _ownedBy(value, ownerId)) {
          matches.add(id);
        }
      }
      if (matches.length > 1) throw invalidAccountResponse;
      if (matches.isNotEmpty) return matches.single;
      if (next == null) {
        throw const AccountException(
          AccountErrorCode.notFound,
          '网易云音乐未返回本人的喜欢歌单',
        );
      }
      if (seen.length == previousSize || next > _maxOffset - _maxPageSize) {
        throw invalidAccountResponse;
      }
      playlistOffset = next;
    }
  }

  @override
  Future<AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    op.check();
    _checkPage(offset, limit);
    final cookies = _readCredential(credential);
    final owner = await _profile(cookies, op);
    op.check();
    final session = crypto.sha256.convert(utf8.encode(cookies['MUSIC_U']!));
    var snapshot = _recommendationSnapshot;
    // Use one feed response for a run of pages because ordering can change.
    if (offset == 0 ||
        snapshot == null ||
        snapshot.ownerId != owner.id ||
        snapshot.session != session) {
      _recommendationSnapshot = null;
      final (items, personalized) = await _readRecommendations(cookies, op);
      op.check();
      snapshot = _recommendationSnapshot = (
        ownerId: owner.id,
        session: session,
        items: items,
        personalized: personalized,
      );
    }
    final items = snapshot.items;
    final end = min(offset + limit, items.length);
    return AccountPage(
      offset < end ? items.getRange(offset, end) : const [],
      end < items.length ? end : null,
      personalized: snapshot.personalized,
    );
  }

  Future<(List<AccountItem>, bool)> _readRecommendations(
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    try {
      final body = await _read(
        '/v1/discovery/recommend/resource',
        const {},
        cookies,
        op,
      );
      final items = _recommendationItems(body['recommend']);
      if (items.isNotEmpty) return (items, true);
    } on AccountException catch (error) {
      if (error.code != AccountErrorCode.notFound) rethrow;
    }
    final body = await _read(
      '/personalized/playlist',
      const {'limit': 30, 'total': true, 'n': 1000},
      const {},
      op,
    );
    return (_recommendationItems(body['result']), false);
  }

  @override
  Future<AccountPage> daily(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    op.check();
    _checkPage(offset, limit);
    final cookies = _readCredential(credential);
    final owner = await _profile(cookies, op);
    op.check();
    final session = crypto.sha256.convert(utf8.encode(cookies['MUSIC_U']!));
    var snapshot = _dailySnapshot;
    if (offset == 0 ||
        snapshot == null ||
        snapshot.ownerId != owner.id ||
        snapshot.session != session) {
      _dailySnapshot = null;
      final body = await _read(
        '/v3/discovery/recommend/songs',
        const {},
        cookies,
        op,
      );
      if (body['data'] case {'dailySongs': List<Object?> songs}) {
        op.check();
        snapshot = _dailySnapshot = (
          ownerId: owner.id,
          session: session,
          items: songs.map(_trackItem).toList(growable: false),
        );
      } else {
        throw invalidAccountResponse;
      }
    }
    final items = snapshot.items;
    final end = min(offset + limit, items.length);
    return AccountPage(
      offset < end ? items.getRange(offset, end) : const [],
      end < items.length ? end : null,
      personalized: true,
    );
  }

  @override
  Future<Uri> streamUri(
    String credential,
    String trackId,
    AccountOperation op,
  ) => _streamUri(credential, trackId, op, standardMp3: false);

  @override
  Future<Uri> standardMp3StreamUri(
    String credential,
    String trackId,
    AccountOperation op,
  ) => _streamUri(credential, trackId, op, standardMp3: true);

  @override
  Future<Uri> alternateMp3StreamUri(
    String credential,
    String trackId,
    AccountOperation op,
  ) async {
    final standard = await standardMp3StreamUri(credential, trackId, op);
    final cookies = _readCredential(credential);
    // The QR transport leaves redirects unfollowed on this credentialed GET.
    final response = await _send(
      QrRequest(
        Uri.https(_host, _outerMediaPath, {'id': '$trackId.mp3'}),
        headers: {
          'Cache-Control': 'no-cache, no-store',
          'Referer': 'https://$_host/',
          'Cookie': _cookieHeader(cookies),
        },
      ),
      op,
    );
    op.check();
    if (response.status != HttpStatus.found) {
      if (response.status >= 200 && response.status < 400) {
        throw qrStreamAddressMissing;
      }
      throw _responseError(response.status, response, _outerMediaPath);
    }
    final locations = response.headers.entries
        .where((entry) => entry.key.toLowerCase() == HttpHeaders.locationHeader)
        .expand((entry) => entry.value)
        .toList();
    final location = locations.singleOrNull;
    if (location == null || location.contains(',')) {
      throw qrStreamAddressMissing;
    }
    return _signedTrackUri(location, standard.pathSegments.last) ??
        (throw qrStreamAddressMissing);
  }

  Future<Uri> _streamUri(
    String credential,
    String trackId,
    AccountOperation op, {
    required bool standardMp3,
  }) async {
    op.check();
    if (_id(trackId) == null) {
      throw const AccountException(
        AccountErrorCode.invalidInput,
        '网易云音乐歌曲标识无效',
      );
    }
    final cookies = _readCredential(credential);
    await _profile(cookies, op);
    final details = await _songDetails([trackId], cookies, op);
    final authorization = _authorizePlayback(details, trackId);
    final level = standardMp3 ? _PlaybackLevel.standard : authorization.level;
    final (body, response) = await _post(
      _playerPath,
      {
        'ids': jsonEncode([int.parse(trackId)]),
        'level': level.name,
        'encodeType': standardMp3 ? 'mp3' : 'aac',
      },
      op,
      // Scope the client OS to playback grants, never the persisted session.
      cookies: {
        ...cookies,
        if (_system == 'macos') 'os': 'osx',
        if (_system == 'android') 'os': 'android',
      },
    );
    op.check();
    _requireSuccess(body['code'], response, _playerPath);
    return _fullTrackUri(
      body,
      response,
      trackId,
      authorization,
      requestedLevel: level,
      requireMp3: standardMp3,
    );
  }

  Future<(List<Object?>, int?)> _userPlaylists(
    String ownerId,
    int offset,
    int limit,
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    final body = await _read(
      '/user/playlist',
      {'uid': ownerId, 'offset': offset, 'limit': limit, 'includeVideo': true},
      cookies,
      op,
    );
    if (body case {'playlist': List<Object?> lists, 'more': bool more}
        when lists.length <= limit && (!more || lists.isNotEmpty)) {
      return (lists, more ? offset + lists.length : null);
    }
    throw const AccountException(
      AccountErrorCode.invalidResponse,
      '网易云音乐返回的歌单列表或分页信息不完整，请稍后刷新',
    );
  }

  Future<AccountPage> _tracks(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    final previous = _trackSnapshot;
    _clearTrackSnapshot();
    final read = _trackRead;
    final cookies = _readCredential(credential);
    final session = _trackSession(cookies);
    final likes = playlistId == null;
    final String ownerId;
    final String id;
    List<String>? ids;
    List<Object?>? rows;
    if (offset != 0 &&
        previous != null &&
        previous.next == offset &&
        previous.session == session &&
        previous.likes == likes &&
        (likes || previous.playlistId == playlistId)) {
      ownerId = previous.ownerId;
      id = previous.playlistId;
      ids = previous.ids;
    } else {
      final owner = await _profile(cookies, op);
      ownerId = owner.id;
      id = playlistId ?? await _likedPlaylistId(ownerId, cookies, op);
      rows = await _playlistTrackRows(id, cookies, op);
    }

    final length = ids?.length ?? rows!.length;
    if (offset >= length) return AccountPage(const [], null);
    final end = min(offset + limit, length);
    final pageIds =
        ids?.getRange(offset, end) ??
        rows!
            .getRange(offset, end)
            .map(
              (row) => _playlistTrackId(row) ?? (throw invalidAccountResponse),
            );
    final items = await _trackItems(pageIds, cookies, op);
    op.check();
    final next = end < length ? end : null;
    // Keep only one verified traversal. Small lists and oversized responses
    // use the regular reads, and gaps or refreshes start a new traversal.
    if (identical(_trackRead, read) &&
        next != null &&
        length > _maxPageSize &&
        length <= _maxSnapshotTracks) {
      final snapshotIds = ids ?? _snapshotTrackIds(rows!);
      if (snapshotIds != null) {
        _trackSnapshot = (
          ownerId: ownerId,
          session: session,
          playlistId: id,
          likes: likes,
          ids: snapshotIds,
          next: next,
        );
        _removeTrackCancellation = op.onCancel(_clearTrackSnapshot);
      }
    }
    return AccountPage(items, next);
  }

  Future<List<Object?>> _playlistTrackRows(
    String playlistId,
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    // The embedded tracks can be partial. Only the ordered trackIds are paged.
    final body = await _read(
      '/v6/playlist/detail',
      {'id': playlistId, 'n': 1, 's': 0},
      cookies,
      op,
    );
    final playlist = body['playlist'];
    if (playlist is! Map ||
        _id(playlist['id']) != playlistId ||
        playlist['trackIds'] is! List<Object?>) {
      throw invalidAccountResponse;
    }
    final tracks = playlist['trackIds'] as List<Object?>;
    final count = playlist['trackCount'];
    if (count != null && count != tracks.length) throw invalidAccountResponse;
    return tracks;
  }

  Future<Iterable<AccountItem>> _trackItems(
    Iterable<String> ids,
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    final requested = ids.toSet();
    final details = await _songDetails(requested, cookies, op);
    final songs = details['songs'];
    if (songs is! List<Object?>) throw invalidAccountResponse;
    final unavailable = <String?>{
      if (details['privileges'] case final List privileges)
        for (final privilege in privileges)
          if (privilege case {'id': final id, 'st': -200, 'pl': 0}) _id(id),
    };
    final byId = <String, AccountItem>{};
    for (final value in songs) {
      final item = _trackItem(value, unavailable: unavailable);
      if (!requested.contains(item.id) || byId.containsKey(item.id)) {
        throw invalidAccountResponse;
      }
      byId[item.id] = item;
    }
    if (byId.length != requested.length) throw invalidAccountResponse;
    return ids.map((id) => byId[id]!);
  }

  Future<Map<String, dynamic>> _songDetails(
    Iterable<String> ids,
    Map<String, String> cookies,
    AccountOperation op,
  ) => _read(
    '/v3/song/detail',
    {
      'c': jsonEncode([
        for (final id in ids) {'id': int.parse(id)},
      ]),
    },
    cookies,
    op,
  );

  Future<Map<String, dynamic>> _read(
    String path,
    Map<String, Object?> data,
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    final (body, response) = await _post(path, data, op, cookies: cookies);
    _requireSuccess(body['code'], response, path);
    return body;
  }

  Future<(Map<String, dynamic>, QrResponse)> _post(
    String path,
    Map<String, Object?> data,
    AccountOperation op, {
    Map<String, String> cookies = const {},
  }) async {
    op.check();
    final csrf = cookies['__csrf'] ?? '';
    final request = QrRequest(
      Uri.https(
        _host,
        '/weapi$path',
        path == _editPlaylistPath ? {'csrf_token': csrf} : null,
      ),
      method: 'POST',
      headers: {
        'Accept': 'application/json',
        'Cache-Control': 'no-cache, no-store',
        'Content-Type': 'application/x-www-form-urlencoded',
        'Origin': 'https://$_host',
        'Referer': 'https://$_host/',
        if (cookies.isNotEmpty) 'Cookie': _cookieHeader(cookies),
      },
      body: utf8.encode(_weapi({...data, 'csrf_token': csrf}, _random)),
    );
    final response = await _send(request, op);
    op.check();
    final status = response.status;
    if (status >= 300 && status < 400) {
      throw const AccountException(AccountErrorCode.forbidden, '已拒绝网易云音乐请求重定向');
    }
    if (status != 200) throw _responseError(status, response, path);
    try {
      final body = jsonDecode(response.text);
      if (body is Map<String, dynamic> && body['code'] is int) {
        return (body, response);
      }
    } on FormatException {
      throw _invalidResponse;
    }
    throw _invalidResponse;
  }

  Future<QrResponse> _send(QrRequest request, AccountOperation op) async {
    op.check();
    try {
      return await op.wait(_transport(request, op));
    } on FormatException {
      throw _invalidResponse;
    } on TimeoutException {
      throw const AccountException(AccountErrorCode.timeout, '网易云音乐请求超时');
    } on IOException {
      op.check();
      throw const AccountException(AccountErrorCode.network, '无法连接网易云音乐');
    }
  }

  static void _checkPage(int offset, int limit, {String? playlistId}) {
    if (offset < 0 ||
        limit < 1 ||
        limit > _maxPageSize ||
        offset > _maxOffset - limit ||
        (playlistId != null && _id(playlistId) == null)) {
      throw const AccountException(
        AccountErrorCode.invalidInput,
        '网易云音乐歌单或分页参数无效',
      );
    }
  }

  static void _requireSuccess(Object? code, QrResponse response, String path) {
    if (code != 200) throw _responseError(code, response, path);
  }

  static AccountException _responseError(
    Object? code,
    QrResponse response,
    String path,
  ) {
    if (code is! int) return _invalidResponse;
    final stage = switch (path) {
      _startPath => '获取二维码',
      _pollPath => '查询扫码状态',
      _accountPath || _loginStatusPath => '核验本人资料',
      _playerPath || _outerMediaPath => '读取歌曲播放地址',
      _editPlaylistPath => '同步收藏',
      '/user/playlist' => '读取个人歌单',
      _ => '读取曲库',
    };
    final status = '网易云音乐$stage（$code）';
    return switch (code) {
      301 || 302 || 401 => AccountException(
        AccountErrorCode.unauthorized,
        '$status时会话无效，请重新扫码登录',
      ),
      -462 || 8821 => AccountException(
        AccountErrorCode.forbidden,
        '$status要求安全验证，请前往网易云音乐官网完成验证并登录',
      ),
      -460 || 460 when path == _editPlaylistPath => const AccountException(
        AccountErrorCode.forbidden,
        '网易云音乐要求验证后才能同步收藏，请在官方窗口确认账号',
      ),
      403 || 412 => AccountException(
        AccountErrorCode.forbidden,
        '$status时平台拒绝访问，请前往网易云音乐官网登录',
      ),
      404 when path == _playerPath || path == _outerMediaPath =>
        qrStreamAddressMissing,
      404 => AccountException(AccountErrorCode.notFound, '$status时内容不可用'),
      429 => AccountException(
        AccountErrorCode.rateLimited,
        '$status时请求过于频繁，请稍后重试',
        retryAfter: _retryAfter(response),
      ),
      >= 500 && < 600 => AccountException(
        AccountErrorCode.network,
        '$status时服务暂时不可用',
      ),
      _ => AccountException(
        AccountErrorCode.invalidResponse,
        '$status返回意外状态，请前往网易云音乐官网登录',
      ),
    };
  }
}

String _cookieHeader(Map<String, String> cookies) =>
    cookies.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');

crypto.Digest _trackSession(Map<String, String> cookies) =>
    crypto.sha256.convert(utf8.encode(jsonEncode(cookies)));

String? _playlistTrackId(Object? row) => switch (row) {
  {'id': final id} => _id(id),
  _ => null,
};

List<String>? _snapshotTrackIds(List<Object?> rows) {
  final ids = <String>[];
  for (final row in rows) {
    final id = _playlistTrackId(row);
    if (id == null) return null;
    ids.add(id);
  }
  return ids;
}

final class _NeteaseQrSession {
  _NeteaseQrSession(this.provider, this.key);

  final NeteaseQrProvider provider;
  final String key;
  final cookies = <String, String>{};
  bool verificationRequested = false;

  void updateCookies(QrResponse response) {
    for (final name in _qrCookieNames) {
      final value = response.cookies[name];
      if (value == null) continue;
      if (_validCookie(value)) {
        cookies[name] = value;
      } else {
        cookies.remove(name);
      }
    }
  }
}

const _qrCookieNames = ['__csrf', 'NMTID'];
final _qrKey = RegExp(r'^[A-Za-z0-9._~+/=-]{1,512}$');
final _cookieOctets = RegExp(r'^[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]+$');
final _positiveId = RegExp(r'^[1-9][0-9]{0,18}$');

bool _validCookie(Object? value) =>
    value is String && value.length <= 4096 && _cookieOctets.hasMatch(value);

Map<String, String> _readCredential(String credential) {
  if (credential.length <= 8250) {
    try {
      final value = jsonDecode(credential);
      if (value case final Map<String, dynamic> values
          when _validCookie(values['MUSIC_U'])) {
        final musicU = values['MUSIC_U'] as String;
        if (value.length == 1) return {'MUSIC_U': musicU};
        if (value case {'__csrf': String csrf}
            when value.length == 2 && _validCookie(csrf)) {
          return {'MUSIC_U': musicU, '__csrf': csrf};
        }
      }
    } on FormatException {
      // Keep stored content and parser details out of account errors.
    }
  }
  throw NeteaseQrProvider._unauthorized;
}

String? _id(Object? value) {
  if (value is int && value > 0) return value.toString();
  if (value is String &&
      _positiveId.hasMatch(value) &&
      int.tryParse(value) != null) {
    return value;
  }
  return null;
}

bool _ownedBy(Map<Object?, Object?> playlist, String ownerId) {
  final userId = playlist['userId'];
  final creatorId = switch (playlist['creator']) {
    {'userId': final id} => id,
    _ => null,
  };
  return (userId != null || creatorId != null) &&
      (userId == null || _id(userId) == ownerId) &&
      (creatorId == null || _id(creatorId) == ownerId);
}

List<AccountItem> _recommendationItems(Object? values) {
  if (values is! List<Object?>) throw invalidAccountResponse;
  final items = <String, AccountItem>{};
  for (final value in values) {
    final item = _playlistItem(value);
    items.putIfAbsent(item.id, () => item);
  }
  return items.values.toList(growable: false);
}

AccountItem _playlistItem(Object? value) =>
    _tryPlaylistItem(value) ?? (throw invalidAccountResponse);

AccountItem? _tryPlaylistItem(Object? value) {
  if (value
      case final Map<Object?, Object?> playlist &&
          {'id': final id, 'name': String name}
      when name.trim().isNotEmpty) {
    final itemId = _id(id);
    if (itemId != null) {
      final creator = switch (playlist) {
        {'creator': {'nickname': String nickname}} => nickname,
        _ => '',
      };
      return AccountItem(
        itemId,
        name,
        creator,
        sourceUrl: Uri.https(NeteaseQrProvider._host, '/playlist', {
          'id': itemId,
        }),
        coverUrl:
            cloudCoverUrl(AccountPlatform.netease, playlist['picUrl']) ??
            cloudCoverUrl(AccountPlatform.netease, playlist['coverImgUrl']),
      );
    }
  }
  return null;
}

AccountItem _trackItem(Object? value, {Set<String?> unavailable = const {}}) {
  if (value
      case final Map<Object?, Object?> song &&
          {'id': final id, 'name': String name, 'ar': List<Object?> artists}
      when name.trim().isNotEmpty) {
    final itemId = _id(id);
    if (itemId != null) {
      return AccountItem(
        itemId,
        name,
        [
          for (final artist in artists)
            if (artist case {'name': String name})
              name
            else
              throw invalidAccountResponse,
        ].join('、'),
        sourceUrl: Uri.https(NeteaseQrProvider._host, '/song', {'id': itemId}),
        album: switch (song['al']) {
          {'name': String album} => album.trim(),
          _ => '',
        },
        versionUnavailable:
            unavailable.contains(itemId) ||
            song['st'] == -1 ||
            (switch (song['privilege']) {
              {'st': -200, 'pl': 0} => true,
              _ => false,
            }),
        durationMs: accountTrackDuration(song['dt']),
        coverUrl: switch (song['al']) {
          {'picUrl': final cover} => cloudCoverUrl(
            AccountPlatform.netease,
            cover,
          )?.replace(query: 'param=300y300'),
          _ => null,
        },
      );
    }
  }
  throw invalidAccountResponse;
}

Duration? _retryAfter(QrResponse response) {
  final value = response.headers['retry-after']?.firstOrNull?.trim();
  if (value == null) return null;
  final seconds = int.tryParse(value);
  if (seconds != null && seconds >= 0 && seconds <= 2147483647) {
    return Duration(seconds: seconds);
  }
  try {
    final delay = HttpDate.parse(value).difference(DateTime.now());
    return delay.isNegative ? Duration.zero : delay;
  } on HttpException {
    return null;
  }
}

// The public web request format uses two AES-CBC passes and the server's RSA
// public key. Each request has its own random, base-62 AES key.
String _weapi(Map<String, Object?> body, Random random) {
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final key = Uint8List.fromList(
    List.generate(
      16,
      (_) => alphabet.codeUnitAt(random.nextInt(alphabet.length)),
    ),
  );
  final encrypted = _aesBase64(
    utf8.encode(jsonEncode(body)),
    ascii.encode('0CoJUm6Qyw8W8jud'),
  );
  final rsaInput = BigInt.parse(_hex(key.reversed), radix: 16);
  final encSecKey = rsaInput
      .modPow(BigInt.from(65537), _webPublicModulus)
      .toRadixString(16)
      .padLeft(256, '0');
  return Uri(
    queryParameters: {
      'params': _aesBase64(ascii.encode(encrypted), key),
      'encSecKey': encSecKey,
    },
  ).query;
}

String _aesBase64(List<int> data, List<int> key) {
  final cipher = PaddedBlockCipher('AES/CBC/PKCS7')
    ..init(
      true,
      PaddedBlockCipherParameters(
        ParametersWithIV(
          KeyParameter(Uint8List.fromList(key)),
          ascii.encode('0102030405060708'),
        ),
        null,
      ),
    );
  return base64Encode(cipher.process(Uint8List.fromList(data)));
}

String _hex(Iterable<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

final _webPublicModulus = BigInt.parse(
  'e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b725152b'
  '3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ecbda9'
  '2557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d813cfe4'
  '875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7',
  radix: 16,
);
