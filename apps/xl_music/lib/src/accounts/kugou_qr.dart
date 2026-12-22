import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

import 'catalog_media.dart';
import 'cloud_cover_url.dart';
import 'connection.dart';
import 'models.dart';
import 'qr.dart';
import 'qr_http.dart';

part 'kugou_library.dart';

/// KuGou's public Web client flow. The phone app handles scanning and consent.
/// The Web account's cloud collections are read through its official website.
final class KugouQrProvider
    with CatalogMedia
    implements QrAccountProvider, QrDailyProvider {
  KugouQrProvider({QrTransport? transport})
    : _transport = transport ?? qrTransportFor(_hosts);

  @override
  AccountPlatform get mediaPlatform => AccountPlatform.kugou;
  @override
  Future<QrResponse> catalogRequest(
    QrRequest request,
    AccountOperation op,
  ) async {
    try {
      return await _send(request, op);
    } on AccountException catch (e) {
      // A search or a per-track denial is not a session revocation.
      if (e.code == AccountErrorCode.unauthorized) {
        throw const AccountException(AccountErrorCode.forbidden, '此请求未获授权');
      }
      rethrow;
    }
  }

  @override
  Future<Uri> streamUri(
    String credential,
    String trackId,
    AccountOperation op, {
    int? albumId,
    AccountItem? track,
  }) async {
    if (!_trackHash.hasMatch(trackId)) throw qrStreamInvalidResponse;
    final (web, _) = await _verifiedSession(credential, op);
    Future<Uri> resolve(int? album) async {
      final response = await catalogRequest(
        QrRequest(
          Uri.https(kugouMediaHost, '/app/i/getSongInfo.php', {
            'hash': trackId.toUpperCase(),
            'cmd': 'playInfo',
            if (album != null && album > 0) 'album_id': album.toString(),
          }),
          headers: {..._headers, 'cookie': web.cookieHeader},
        ),
        op,
      );
      return kugouGrant(response, trackId);
    }

    // Older bookmarks and queues may lack the release ID. A recording hash
    // can refer to several releases, including an obsolete default release.
    try {
      return await resolve(albumId);
    } on AccountException catch (failure) {
      if (failure != qrStreamNotAuthorized &&
          failure != qrStreamAddressMissing) {
        rethrow;
      }
      op.check();
      if (albumId != null && albumId > 0) {
        try {
          return await resolve(null);
        } on AccountException catch (error) {
          if (error != qrStreamNotAuthorized &&
              error != qrStreamAddressMissing) {
            rethrow;
          }
        }
      }
      if (track == null || track.id.toLowerCase() != trackId.toLowerCase()) {
        rethrow;
      }
      final query = '${track.name.trim()} ${track.subtitle.trim()}'.trim();
      if (track.name.trim().isEmpty ||
          query.length > 128 ||
          RegExp(r'[\\/\x00-\x1f]').hasMatch(query)) {
        rethrow;
      }
      // Consult only KuGou's own public catalog. Never substitute a cover,
      // alternate recording or another account for the requested track.
      final page = await searchTracks(null, query, 0, 10, op);
      op.check();
      final current = page.items
          .where((row) => row.id == trackId.toLowerCase())
          .firstOrNull
          ?.kugouAlbumId;
      if (current == null || current == albumId) rethrow;
      return resolve(current);
    }
  }

  final QrTransport _transport;

  @override
  Map<String, String> get methods => const {'kugou': '酷狗音乐扫码'};

  @override
  List<String> get hosts => _hosts;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async {
    op.check();
    if (!methods.containsKey(method)) {
      throw const AccountException(AccountErrorCode.invalidInput, '酷狗扫码方式无效');
    }
    final mid = _randomText('0123456789abcdef', 32);
    final data = _data(
      op,
      await _signed(_loginHost, '/v2/qrcode', {
        ..._webParameters(mid, DateTime.now().millisecondsSinceEpoch),
        'type': '1',
        'qrcode_txt': 'https://$_qrHost$_qrPath?appid=$_appId&',
      }, op),
    );
    final key = data['qrcode'];
    if (key is! String || !_qrKey.hasMatch(key)) throw invalidAccountResponse;
    final session = _KugouChallenge(this, key, mid);
    return QrChallenge(
      session: session,
      data: Uri.https(_qrHost, _qrPath, {
        'appid': _appId,
        'qrcode': key,
      }).toString(),
      ttl: _qrLifetime,
    );
  }

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async {
    op.check();
    final session = challenge.session;
    if (session is! _KugouChallenge || !identical(session.owner, this)) {
      throw const AccountException(AccountErrorCode.invalidInput, '酷狗扫码会话无效');
    }
    if (session.clock.elapsed >= _qrLifetime) return _expired(session);
    if (session.terminal case final phase?) return QrPoll(phase);
    if (session.polling) {
      throw const AccountException(AccountErrorCode.busy, '正在查询酷狗扫码状态');
    }
    session.polling = true;
    try {
      final data = _data(
        op,
        await _signed(_loginHost, '/v2/get_userinfo_qrcode', {
          ..._webParameters(session.mid, DateTime.now().millisecondsSinceEpoch),
          'qrcode': session.key,
        }, op),
      );
      if (session.clock.elapsed >= _qrLifetime) return _expired(session);
      if ((data['qrcode'] != null && data['qrcode'] != session.key) ||
          (data['appid'] != null && _id(data['appid']) != _appId)) {
        throw invalidAccountResponse;
      }
      switch (_integer(data['status'])) {
        case 0:
          return _expired(session);
        case 1:
          return const QrPoll(QrPhase.waiting);
        case 2:
        case 3:
          return const QrPoll(QrPhase.scanned);
        case 4:
          // Consume the authorization even if the exchange fails. A new user
          // confirmation is required to retry this one-time operation.
          session.terminal = QrPhase.failed;
          op.reportQrVerifying();
          final uid = _id(data['userid'] ?? data['user_id']);
          final token = data['token'];
          if (uid == null ||
              token is! String ||
              !_validToken(token) ||
              (data['user_id'] != null && _id(data['user_id']) != uid)) {
            throw const AccountException(
              AccountErrorCode.invalidResponse,
              '酷狗已收到扫码，但缺少完整的账号确认信息',
            );
          }
          final web = await _exchange(uid, token, session.mid, op);
          return QrPoll(
            QrPhase.confirmed,
            credential: web.encode(session.mid),
            verifiedProfile: AccountProfile(web.uid, web.name),
          );
        default:
          throw invalidAccountResponse;
      }
    } finally {
      session.polling = false;
    }
  }

  @override
  Future<AccountProfile> profile(String credential, AccountOperation op) async {
    op.check();
    final (web, _) = await _verifiedSession(credential, op);
    return AccountProfile(web.uid, web.name);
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
    if (offset < 0 ||
        limit < 1 ||
        (playlistId != null && _opaqueId(playlistId) == null)) {
      throw const AccountException(AccountErrorCode.invalidInput, '酷狗歌单分页参数无效');
    }
    op.qrStage = QrStage.session;
    final (web, mid) = await _verifiedSession(credential, op);
    if (playlistId != null && playlistId.startsWith('cloud:')) {
      return _cloudPage(web, mid, op, playlistId, offset, limit);
    }
    final List<AccountItem> lists;
    final _KugouWebSession latest;
    try {
      (lists, latest) = await _library(web, mid, op);
    } on AccountException catch (e) {
      if (playlistId != null ||
          e != _libraryPageInsteadOfData ||
          op.providerError != 302) {
        rethrow;
      }
      return _cloudPage(web, mid, op, null, offset, limit);
    }
    if (playlistId == null) return _page(lists, offset, limit);
    if (!lists.any((item) => item.id == playlistId)) {
      throw const AccountException(
        AccountErrorCode.notFound,
        '当前酷狗账号的云收藏中没有这个歌单',
      );
    }
    final (songs, _) = await _library(latest, mid, op, playlistId: playlistId);
    return _page(songs, offset, limit);
  }

  // Never follow a website redirect. Use a fixed HTTPS service after the
  // account exchange, without forwarding the browser cookie or location.
  Future<List<Object?>> _gateway(
    _KugouWebSession web,
    String mid,
    AccountOperation op,
    String path,
    Map<String, String> params, {
    String? router,
    Map<String, Object?>? body,
  }) async {
    final QrResponse response;
    try {
      response = await _signed(
        _gatewayHost,
        path,
        {
          ..._webParameters(mid, DateTime.now().millisecondsSinceEpoch ~/ 1000),
          'userid': web.uid,
          'token': web.token,
          ...params,
        },
        op,
        headers: router == null
            ? null
            : {'x-router': router, 'content-type': 'application/json'},
        payload: body == null ? null : jsonEncode(body),
      );
    } on AccountException catch (e) {
      if (e.code != AccountErrorCode.unauthorized) rethrow;
      throw const AccountException(AccountErrorCode.forbidden, '酷狗未授权读取此内容');
    }
    final envelope = _map(_json(response));
    _acceptEnvelope(envelope, op);
    final data = envelope['data'];
    for (final fields in [envelope, if (data is Map<String, Object?>) data]) {
      for (final key in ['userid', 'user_id', 'userId']) {
        if (fields.containsKey(key) && _id(fields[key]) != web.uid) {
          throw invalidAccountResponse;
        }
      }
    }
    if (data is List<Object?>) return data;
    final fields = _map(data);
    return _items(
      fields['info'] ??
          fields['list'] ??
          fields['songs'] ??
          fields['song_list'] ??
          fields['songlist'],
    );
  }

  Future<AccountPage> _cloudPage(
    _KugouWebSession web,
    String mid,
    AccountOperation op,
    String? id,
    int offset,
    int limit,
  ) async {
    op.qrStage = QrStage.libraryGateway;
    const size = 30;
    final page = id == null
        ? offset ~/ size + 1
        : int.tryParse(id.split(':').elementAt(1));
    if (page == null || page < 1 || page > 10000) throw invalidAccountResponse;
    final rows = await _gateway(
      web,
      mid,
      op,
      '/v7/get_all_list',
      {'plat': '1'},
      router: 'cloudlist.service.kugou.com',
      body: {
        'userid': int.parse(web.uid),
        'token': web.token,
        'total_ver': 979,
        'type': 2,
        'page': page,
        'pagesize': size,
      },
    );
    final lists = <AccountItem>[];
    for (final value in rows) {
      final row = _map(value);
      final key = _opaqueId(
        row['global_collection_id'] ?? row['globalCollectionId'],
      );
      if (key == null) continue;
      lists.add(
        AccountItem(
          'cloud:$page:$key',
          _name(row['name'] ?? row['list_name'] ?? row['listName']),
          '',
        ),
      );
    }
    if (rows.isNotEmpty && lists.isEmpty) throw invalidAccountResponse;
    if (id == null) {
      final start = offset % size;
      final items = lists.skip(start).take(limit).toList();
      return AccountPage(
        items,
        start + items.length < lists.length
            ? offset + items.length
            : rows.length >= size
            ? page * size
            : null,
      );
    }
    if (!lists.any((item) => item.id == id)) {
      throw const AccountException(AccountErrorCode.notFound, '请刷新酷狗歌单后再试');
    }
    op.qrStage = QrStage.libraryTracks;
    final songs = await _gateway(
      web,
      mid,
      op,
      '/pubsongs/v2/get_other_list_file_nofilt',
      {
        'area_code': '1',
        'begin_idx': '$offset',
        'plat': '1',
        'type': '1',
        'mode': '1',
        'personal_switch': '1',
        'pagesize': '$limit',
        'global_collection_id': id.substring('cloud:$page:'.length),
      },
    );
    return AccountPage(
      songs.take(limit).map(_song),
      songs.length >= limit ? offset + limit : null,
    );
  }

  @override
  Future<AccountPage> daily(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    if (offset < 0 || limit < 1) throw invalidAccountResponse;
    op.qrStage = QrStage.session;
    final (web, mid) = await _verifiedSession(credential, op);
    op.qrStage = QrStage.libraryDaily;
    final songs = await _gateway(web, mid, op, '/everyday_song_recommend', {
      'platform': 'ios',
    }, router: 'everydayrec.service.kugou.com');
    final page = _page(songs.map(_song).toList(), offset, limit);
    return AccountPage(page.items, page.nextOffset, personalized: true);
  }

  Future<(_KugouWebSession, String)> _verifiedSession(
    String credential,
    AccountOperation op,
  ) async {
    if (credential.length > 24576) throw _unauthorized;
    final Map<String, Object?> stored;
    try {
      stored = _map(jsonDecode(credential));
    } on FormatException {
      throw _unauthorized;
    } on AccountException {
      throw _unauthorized;
    }
    final mid = stored['mid'];
    final rawCookie = stored['cookie'];
    final expiry = stored['expires'];
    if (stored['version'] != 1 ||
        mid is! String ||
        !_trackHash.hasMatch(mid) ||
        rawCookie is! String ||
        expiry is! int ||
        expiry <= DateTime.now().millisecondsSinceEpoch) {
      throw _unauthorized;
    }
    final web = _KugouWebSession.parse(rawCookie, expiry);
    final fresh = await _exchange(web.uid, web.token, mid, op, previous: web);
    _reportRenewal(op, mid, web, fresh);
    return (fresh, mid);
  }

  void _reportRenewal(
    AccountOperation op,
    String mid,
    _KugouWebSession web,
    _KugouWebSession fresh,
  ) {
    // Renew sliding expirations without rewriting the Keychain on every page.
    if (fresh.cookie != web.cookie ||
        fresh.expires - web.expires >
            const Duration(minutes: 5).inMilliseconds ||
        fresh.expires < web.expires) {
      op.reportQrRenewal(fresh.uid, fresh.encode(mid));
    }
  }

  Future<_KugouWebSession> _exchange(
    String uid,
    String token,
    String mid,
    AccountOperation op, {
    _KugouWebSession? previous,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final encrypted = _encryptWebToken(token, now);
    final response = await _signed(
      _sessionHost,
      '/v1/login_by_token_get',
      {
        ..._webParameters(mid, now ~/ 1000),
        'clienttime_ms': '$now',
        'dev': 'web',
        'userid': uid,
        // Request KuGou's remembered-login window. Only the expiry
        // actually granted in Set-Cookie applies to the saved session.
        'expire_day': '30',
        'pk': encrypted.pk,
        'params': encrypted.params,
      },
      op,
      headers: {
        'origin': 'https://$_loginHost',
        'referer': 'https://$_loginHost/',
        'content-type': 'application/x-www-form-urlencoded',
        if (previous != null) 'cookie': previous.cookieHeader,
      },
    );
    final _KugouWebSession web;
    try {
      _acceptEnvelope(_map(_json(response)), op);
      op.qrStage = QrStage.session;
      web = _KugouWebSession.fromResponse(response);
    } on AccountException catch (error) {
      if (error.code != AccountErrorCode.invalidResponse) rethrow;
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '酷狗已确认扫码，但网页会话不完整。可改用官网登录同步歌单',
      );
    }
    if (web.uid != uid) throw _unauthorized;
    return web;
  }

  Future<(List<AccountItem>, _KugouWebSession)> _library(
    _KugouWebSession web,
    String mid,
    AccountOperation op, {
    String? playlistId,
  }) async {
    // These are full, unpaged collections. Only request a detail after its
    // ID was returned by the directory for this verified session.
    op.qrStage = playlistId == null
        ? QrStage.libraryDirectory
        : QrStage.libraryTracks;
    final response = await _send(
      QrRequest(
        Uri.https(_libraryHost, '/uc/getdata.php', {
          'type': playlistId == null ? '16' : '17',
          'listid': ?playlistId,
        }),
        method: 'POST',
        headers: {
          ..._headers,
          'origin': 'https://$_libraryHost',
          'referer': 'https://$_libraryHost/uc/view/ikugou.html',
          'content-type': 'application/x-www-form-urlencoded',
          'cookie': web.cookieHeader,
        },
        body: ascii.encode('n=${Random.secure().nextDouble()}'),
      ),
      op,
    );
    final items = _libraryItems(response, web.uid, playlistId, op);
    var latest = web;
    if (response.cookies.containsKey('KuGoo') ||
        (response.headers[HttpHeaders.setCookieHeader] ?? const <String>[]).any(
          (line) => line.trimLeft().startsWith('KuGoo='),
        )) {
      latest = _KugouWebSession.fromResponse(response);
      if (latest.uid != web.uid) throw _unauthorized;
    }
    if (!identical(latest, web)) _reportRenewal(op, mid, web, latest);
    return (items, latest);
  }

  Future<QrResponse> _signed(
    String host,
    String path,
    Map<String, String> parameters,
    AccountOperation op, {
    Map<String, String>? headers,
    String? payload,
  }) {
    // This constant is the signing prefix published by KuGou's Web JS.
    const salt = 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt';
    final sorted = parameters.keys.toList()..sort();
    final plain = StringBuffer(salt);
    for (final key in sorted) {
      plain.write('$key=${parameters[key]}');
    }
    if (payload != null) plain.write(payload);
    plain.write(salt);
    return _send(
      QrRequest(
        Uri.https(host, path, {
          ...parameters,
          'signature': md5
              .convert(utf8.encode(plain.toString()))
              .toString()
              .toUpperCase(),
        }),
        method: headers == null ? 'GET' : 'POST',
        headers: {..._headers, ...?headers},
        body: headers == null ? null : utf8.encode(payload ?? ''),
      ),
      op,
    );
  }

  Future<QrResponse> _send(QrRequest request, AccountOperation op) async {
    op.check();
    op.providerError = null;
    final response = await op.wait(_transport(request, op));
    op.check();
    if (response.status >= 300 && response.status < 600) {
      op.providerError = response.status;
    }
    if (response.headers.containsKey('ssa-code')) throw _deviceVerification;
    switch (response.status) {
      case 200:
        return response;
      case >= 300 && < 400 when request.uri.host == _libraryHost:
        // A redirect to the home/login page is not proof that the verified
        // account was revoked. Never send its cookie to the redirect target.
        throw _libraryPageInsteadOfData;
      case 401:
        throw _unauthorized;
      case 403:
        throw const AccountException(
          AccountErrorCode.forbidden,
          '酷狗拒绝了网页客户端请求',
        );
      case 429:
        throw const AccountException(
          AccountErrorCode.rateLimited,
          '酷狗请求过于频繁，请稍后重试',
        );
      case >= 500 && <= 599:
        throw const AccountException(AccountErrorCode.network, '酷狗服务暂不可用');
      default:
        throw invalidAccountResponse;
    }
  }
}

final class _KugouChallenge {
  _KugouChallenge(this.owner, this.key, this.mid);

  final KugouQrProvider owner;
  final String key;
  final String mid;
  final Stopwatch clock = Stopwatch()..start();
  bool polling = false;
  QrPhase? terminal;
}

final class _KugouWebSession {
  const _KugouWebSession(
    this.cookie,
    this.expires,
    this.uid,
    this.token,
    this.name,
  );

  final String cookie;
  final int expires;
  final String uid;
  final String token;
  final String name;

  String get cookieHeader => 'KuGoo=$cookie';

  String encode(String mid) => jsonEncode({
    'version': 1,
    'mid': mid,
    'cookie': cookie,
    'expires': expires,
  });

  static _KugouWebSession fromResponse(QrResponse response) {
    final matching = (response.headers['set-cookie'] ?? const <String>[]).where(
      (value) => value.trimLeft().startsWith('KuGoo='),
    );
    if (matching.length != 1) throw invalidAccountResponse;
    final raw = matching.single.trimLeft();
    if (raw.length > 20480 || _control.hasMatch(raw)) {
      throw invalidAccountResponse;
    }
    final Cookie cookie;
    try {
      cookie = Cookie.fromSetCookieValue(raw);
    } on FormatException {
      throw invalidAccountResponse;
    } on ArgumentError {
      throw invalidAccountResponse;
    } on HttpException {
      throw invalidAccountResponse;
    }
    final domain = cookie.domain?.toLowerCase();
    if ((domain != '.kugou.com' && domain != 'kugou.com') ||
        cookie.path != '/') {
      throw const AccountException(
        AccountErrorCode.forbidden,
        '酷狗网页会话未授权访问云收藏',
      );
    }
    final attributes = <String>{};
    for (final part in raw.split(';').skip(1)) {
      final key = part.split('=').first.trim().toLowerCase();
      if (_cookieAttributes.contains(key) && !attributes.add(key)) {
        throw invalidAccountResponse;
      }
    }
    if ((attributes.contains('expires') && cookie.expires == null) ||
        (attributes.contains('max-age') && cookie.maxAge == null)) {
      throw invalidAccountResponse;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    // Respect a server-issued sliding lifetime on both exchange and renewal.
    // Without either directive retain the conservative one-day fallback.
    var expires =
        cookie.expires?.millisecondsSinceEpoch ??
        now + const Duration(days: 1).inMilliseconds;
    if (cookie.maxAge case final age?) {
      if (age <= 0) throw _unauthorized;
      // Cap before multiplying so even an invalid integer cannot wrap around.
      expires = now + min(age, const Duration(days: 400).inSeconds) * 1000;
    }
    if (expires <= now || cookie.value.isEmpty) throw _unauthorized;
    return parse(cookie.value, expires);
  }

  static _KugouWebSession parse(String cookie, int expires) {
    if (cookie.length > 16384 || !_cookieValue.hasMatch(cookie)) {
      throw _unauthorized;
    }
    final fields = <String, String>{};
    for (final pair in cookie.split('&')) {
      if (pair.isEmpty) continue;
      final separator = pair.indexOf('=');
      if (separator <= 0) throw _unauthorized;
      final key = pair.substring(0, separator);
      if (fields.containsKey(key)) throw _unauthorized;
      fields[key] = pair.substring(separator + 1);
    }
    final uid = _id(fields['KugooID']);
    final token = fields['t'];
    final appId = fields['a_id'];
    if (uid == null ||
        token == null ||
        !_validToken(token) ||
        (appId != null && appId != _appId)) {
      throw _unauthorized;
    }
    final String nickname;
    try {
      nickname = _decodeWebName(
        fields['NickName']?.isNotEmpty == true
            ? fields['NickName']!
            : fields['UserName'] ?? '',
      );
    } on FormatException {
      throw invalidAccountResponse;
    } on ArgumentError {
      throw invalidAccountResponse;
    }
    // A confirmed web user ID and token remain valid when no display name
    // is set. Avoid exposing a raw account number in the UI.
    return _KugouWebSession(
      cookie,
      expires,
      uid,
      token,
      nickname.isEmpty ? '酷狗用户' : _name(nickname),
    );
  }
}

// KuGoo uses JavaScript escape() UTF-16 (%uXXXX) as well as UTF-8
// percent escapes. Decode only the display name, never the cookie sent back.
String _decodeWebName(String raw) {
  if (raw.length > 16384) throw invalidAccountResponse;
  String decodeSegment(String segment) {
    try {
      return Uri.decodeComponent(segment);
    } on FormatException {
      // JavaScript escape() encodes Latin-1 characters as single %XX bytes.
      // Keep '+' literal and continue to reject malformed percent triplets.
      return Uri.decodeQueryComponent(
        segment.replaceAll('+', '%2B'),
        encoding: latin1,
      );
    }
  }

  final name = StringBuffer();
  var start = 0;
  for (final match in RegExp(r'%[uU]([0-9a-fA-F]{4})').allMatches(raw)) {
    name.write(decodeSegment(raw.substring(start, match.start)));
    name.writeCharCode(int.parse(match[1]!, radix: 16));
    start = match.end;
  }
  name.write(decodeSegment(raw.substring(start)));
  final value = name.toString();
  if (value.runes.any((r) => r >= 0xd800 && r <= 0xdfff)) {
    throw invalidAccountResponse;
  }
  return value;
}

const _loginHost = 'login-user.kugou.com';
const _sessionHost = 'loginservice.kugou.com';
const _libraryHost = 'www.kugou.com';
const _gatewayHost = 'gateway.kugou.com';
const _hosts = [
  _loginHost,
  _sessionHost,
  _libraryHost,
  _gatewayHost,
  kugouSearchHost,
  kugouMediaHost,
];
const _qrHost = 'h5.kugou.com';
const _qrPath = '/apps/loginQRCode/html/index.html';
const _appId = '1014'; // KuGou's public Web client protocol selector.
const _qrLifetime = Duration(seconds: 120);
const _headers = {'accept': 'application/json', 'user-agent': 'XLMusic'};
const _unauthorized = AccountException(
  AccountErrorCode.unauthorized,
  '酷狗会话无效或已过期，请重新扫码',
);
const _deviceVerification = AccountException(
  AccountErrorCode.forbidden,
  '酷狗要求额外验证，请前往酷狗官方客户端处理',
);
const _cookieAttributes = {'domain', 'path', 'expires', 'max-age'};
final _qrKey = RegExp(r'^[A-Za-z0-9_-]{1,512}$');
final _userId = RegExp(r'^[1-9][0-9]{0,19}$');
final _trackHash = RegExp(r'^[a-fA-F0-9]{32}$');
final _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');
final _cookieValue = RegExp(r'^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]+$');
final _tokenValue = RegExp(r'^[\x21-\x7e]+$');

Map<String, String> _webParameters(String mid, int time) => {
  'appid': _appId,
  'srcappid': '2919',
  'clientver': '1000',
  'clienttime': '$time',
  'plat': '4',
  'mid': mid,
  'uuid': mid,
  // KuGou's Web script defaults to "-" for an unregistered local session.
  'dfid': '-',
};

QrPoll _expired(_KugouChallenge session) {
  session.terminal = QrPhase.expired;
  return const QrPoll(QrPhase.expired);
}

Object? _json(QrResponse response) {
  try {
    return jsonDecode(response.text);
  } on FormatException {
    throw invalidAccountResponse;
  }
}

Map<String, Object?> _map(Object? value) {
  if (value is Map<String, Object?>) return value;
  throw invalidAccountResponse;
}

List<Object?> _items(Object? value) {
  if (value is List<Object?>) return value;
  throw invalidAccountResponse;
}

int? _integer(Object? value) => switch (value) {
  int number => number,
  String text when RegExp(r'^-?[0-9]+$').hasMatch(text) => int.tryParse(text),
  _ => null,
};

String? _id(Object? value) {
  final text = value is int ? '$value' : value;
  return text is String && _userId.hasMatch(text) ? text : null;
}

String? _opaqueId(Object? value) {
  final text = value is int && value >= 0 ? '$value' : value;
  if (text is String &&
      text.isNotEmpty &&
      text.length <= 512 &&
      text.trim() == text &&
      !_control.hasMatch(text)) {
    return text;
  }
  return null;
}

String _optionalName(Object? value) {
  if (value is! String || value.length > 4096 || _control.hasMatch(value)) {
    return '';
  }
  return value.trim();
}

String _name(Object? value) {
  if (value is! String || value.length > 4096 || _control.hasMatch(value)) {
    throw invalidAccountResponse;
  }
  final name = value.trim();
  if (name.isEmpty) throw invalidAccountResponse;
  return name;
}

bool _validToken(String value) =>
    value.length <= 16384 &&
    value != 'null' &&
    value != 'undefined' &&
    _tokenValue.hasMatch(value);

void _acceptEnvelope(Map<String, Object?> envelope, AccountOperation op) {
  final status = _integer(envelope['status']);
  // The web success form can omit the optional error field. A malformed
  // or non-zero field is still a failure even with an otherwise valid cookie.
  final code = envelope.containsKey('error_code')
      ? _integer(envelope['error_code'])
      : 0;
  if (status == 1 && code == 0) return;
  op.providerError = code;
  switch (code) {
    case 20017 || 20018 || 20028:
      throw _deviceVerification;
    default:
      throw invalidAccountResponse;
  }
}

Map<String, Object?> _data(AccountOperation op, QrResponse response) {
  final envelope = _map(_json(response));
  _acceptEnvelope(envelope, op);
  return _map(envelope['data']);
}

AccountPage _page(List<AccountItem> items, int offset, int limit) {
  if (offset >= items.length) return AccountPage(const [], null);
  final end = offset + min<int>(limit, items.length - offset);
  return AccountPage(
    items.getRange(offset, end),
    end < items.length ? end : null,
  );
}

String _randomText(String alphabet, int length) {
  final random = Random.secure();
  return List.generate(
    length,
    (_) => alphabet[random.nextInt(alphabet.length)],
  ).join();
}

// Public RSA key from KuGou's Web client. It encrypts a random per-request
// AES seed and a timestamp. Both formats follow the official Web exchange.
final _webPublicModulus = BigInt.parse(
  'B1B1EC76A1BBDBF0D18E8CD9A87E53FA3881E2F004C67C9DDA2CA677DBEFA3D61'
  'DF8463FE12D84FF4B4699E02C9D41CAB917F5A8FB9E35580C4BDF97763A0420A4'
  '76295D763EE10174E6F9EBF7DF8A77BA5B20CDA4EE705DEF5BBA3C88567B9656E'
  '52C9CD5CD95CA735FF2D25F762B133273EEEB7B4F3EA8B6DA29040F3B67CD',
  radix: 16,
);

({String pk, String params}) _encryptWebToken(String token, int time) {
  final seed = _randomText('0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ', 16);
  final key = ascii.encode(md5.convert(ascii.encode(seed)).toString());
  final cipher = PaddedBlockCipher('AES/CBC/PKCS7')
    ..init(
      true,
      PaddedBlockCipherParameters(
        ParametersWithIV(KeyParameter(key), key.sublist(16)),
        null,
      ),
    );
  final encrypted = cipher.process(utf8.encode(jsonEncode({'token': token})));
  final rsaPlain = ascii.encode(
    jsonEncode({'clienttime_ms': time, 'key': seed}),
  );
  final rsa = BigInt.parse(
    _hex(rsaPlain).padRight(256, '0'),
    radix: 16,
  ).modPow(BigInt.from(65537), _webPublicModulus).toRadixString(16);
  return (
    pk: rsa.padLeft(((rsa.length + 3) ~/ 4) * 4, '0'),
    params: _hex(encrypted),
  );
}

String _hex(Iterable<int> value) =>
    value.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
