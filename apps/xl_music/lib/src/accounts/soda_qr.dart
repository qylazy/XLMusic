import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'catalog_media.dart';
import 'connection.dart';
import 'models.dart';
import 'qr.dart';
import 'qr_http.dart';
import 'soda_library.dart';

final class SodaQrProvider
    with CatalogMedia
    implements
        QrAccountProvider,
        QrLikesProvider,
        QrRecommendationsProvider,
        QrLibraryCache {
  SodaQrProvider({QrTransport? transport, this._root})
    : _transport = transport ?? qrTransportFor(_hosts);

  @override
  AccountPlatform get mediaPlatform => AccountPlatform.soda;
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
    AccountOperation op,
  ) async {
    if (!_idPattern.hasMatch(trackId)) throw qrStreamInvalidResponse;
    final (_, cookies) = await _verifyCredential(credential, op);
    final response = await catalogRequest(
      QrRequest(
        Uri.https(_host, '/luna/pc/track_v2', {
          'track_id': trackId,
          'media_type': 'track',
          'aid': _aid,
          'device_platform': 'web',
          'channel': 'pc_web',
        }),
        headers: {'cookie': _cookieHeader(cookies)},
      ),
      op,
    );
    return sodaGrant(response, trackId);
  }

  final QrTransport _transport;
  final Directory? _root;
  Future<Map<String, String>>? _identity;
  bool _retryWithWebParams = false;

  // Per-install identifiers scoped to the two Passport routes only.
  // Never use hardware identifiers or store the challenge or cookies here.
  Future<Map<String, String>> _installation() async {
    final random = Random.secure();
    String digits(int length) => List.generate(
      length,
      (i) => i == 0 ? 1 + random.nextInt(9) : random.nextInt(10),
    ).join();
    var device = digits(16), install = digits(15);
    if (_root case final dir?) {
      final file = File('${dir.path}/soda-installation.txt');
      await dir.create(recursive: true);
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        await file.create(exclusive: true);
        await file.writeAsString('$device:$install', flush: true);
      } else {
        if (type != FileSystemEntityType.file || await file.length() != 32) {
          throw invalidAccountResponse;
        }
        final value = await file.readAsString();
        if (!RegExp(r'^[0-9]{16}:[0-9]{15}$').hasMatch(value)) {
          throw invalidAccountResponse;
        }
        device = value.substring(0, 16);
        install = value.substring(17);
      }
    }
    return {
      'device_id': device,
      'did': device,
      'install_id': install,
      'iid': install,
    };
  }

  final _library = SodaLibraryPagination();

  @override
  void clearLibraryCache() => _library.clear();

  @override
  Map<String, String> get methods => const {'douyin': '抖音扫码'};

  @override
  List<String> get hosts => _hosts;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async {
    op.check();
    if (!methods.containsKey(method)) {
      throw const AccountException(AccountErrorCode.invalidInput, '汽水扫码方式无效');
    }
    final identity = await (_identity ??= _installation());
    // Only a fresh user-initiated challenge can change the request format.
    // Never replay a rejected token or exchange credentials across flows.
    final web = _retryWithWebParams;
    op.check();
    final response = await _send(
      QrRequest(
        Uri.https(_host, _startPath, {
          if (web) ..._webPassport else ...{..._passport, ...identity},
          ..._flow,
        }),
      ),
      op,
    );
    final (data, code) = _passportData(response, op);
    if (code != 0) throw invalidAccountResponse;
    final token = data['token'];
    final scanUrl = data['qrcode_index_url'];
    final prompt = data['copywriting'];
    if (token is! String ||
        !_tokenPattern.hasMatch(token) ||
        scanUrl is! String ||
        !_validScanUrl(scanUrl, token) ||
        prompt is! String ||
        !prompt.contains('抖音') ||
        !_matches(data['scan_app'], 'douyin') ||
        !_matches(data['aid'], _aid)) {
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '汽水未返回有效的抖音扫码二维码',
      );
    }
    final session = _SodaChallenge(
      this,
      op,
      token,
      _lifetime(data['expire_time']),
      _passportFlag(data['is_frontier']) == true,
      web
          ? {..._webPassport, 'iid': identity['iid']!}
          : {..._passport, ...identity},
    );
    _updatePassportCookies(session, response, _startPath);
    return QrChallenge(
      session: session,
      data: scanUrl,
      ttl: session.ttl,
      interval: const Duration(seconds: 3),
    );
  }

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async {
    op.check();
    final session = challenge.session;
    if (session is! _SodaChallenge ||
        !identical(session.owner, this) ||
        !identical(session.operation, op)) {
      throw const AccountException(AccountErrorCode.invalidInput, '汽水扫码会话无效');
    }
    if (session.terminal case final result?) return result;
    if (session.expired) return session.finish(_expired);
    if (session.polling) {
      throw const AccountException(AccountErrorCode.busy, '正在查询汽水扫码状态');
    }
    session.polling = true;
    op.providerError = null;
    try {
      final response = await _send(
        QrRequest(
          Uri.https(_host, _pollPath, session.pollParams),
          method: 'POST',
          headers: {
            'content-type': 'application/x-www-form-urlencoded',
            'x-tt-passport-csrf-token': ?session.cookies['passport_csrf_token'],
            if (session.cookies.isNotEmpty)
              HttpHeaders.cookieHeader: _cookieHeader(session.cookies),
          },
          body: ascii.encode(
            Uri(
              queryParameters: {
                ..._flow,
                'is_frontier': '${session.frontier}',
                'token': session.token,
              },
            ).query,
          ),
        ),
        op,
      );
      if (session.expired) return session.finish(_expired);
      op.qrStage = QrStage.passportEnvelope;
      final (data, code) = _passportData(response, op);
      op.qrStage = QrStage.passportBinding;
      if (!_matches(data['token'], session.token) ||
          !_matches(data['aid'], _aid) ||
          !_matches(data['scan_app'], 'douyin')) {
        throw invalidAccountResponse;
      }
      op.qrStage = QrStage.passportStatus;
      // The scan and the issuing of the browser session may be two different
      // polls. Only a new cookie from this response is eligible, and an
      // explicit waiting, cancellation, denial or error always wins.
      final rawStatus = _status(data['status']);
      final missingStatus = data['status'] == null || rawStatus == '';
      final sessionField = data['session_cookie'];
      final cookieIssued = _hasSessionHeader(response);
      final status =
          missingStatus &&
              (_passportFlag(data['logged_in']) == true ||
                  (sessionField is String && sessionField.trim().isNotEmpty) ||
                  (session.scanned && cookieIssued))
          ? 'confirmed'
          : rawStatus;
      if (status == 'cancel' || status == 'cancelled') {
        return session.finish(_cancelled);
      }
      if (code == 2 ||
          const ['expired', 'expire', 'timeout'].contains(status)) {
        return session.finish(_expired);
      }
      if (code != 0) throw invalidAccountResponse;
      if (missingStatus &&
          status != 'confirmed' &&
          data['logged_in'] == null &&
          session.scanned &&
          ++session.emptyChecks <= 2) {
        _updatePassportCookies(session, response, _pollPath);
        return session.awaitingSession ? _pendingSession : _scanned;
      }

      switch (status) {
        case 'new' || 'waiting' || 'scanned':
          _updatePassportCookies(session, response, _pollPath);
          if (status == 'scanned') session.scanned = true;
          if (session.awaitingSession) {
            op.qrStage = QrStage.pendingSession;
            return session.waitForSession();
          }
          return session.scanned ? _scanned : _waiting;
        case 'confirmed':
          if (data['logged_in'] != null &&
              _passportFlag(data['logged_in']) != true) {
            throw _unauthorized;
          }
          if (!cookieIssued &&
              (sessionField == null || sessionField == '') &&
              !_hasDestination(data['redirect_url']) &&
              data['sessionid'] == null &&
              data['session_id'] == null) {
            op.qrStage = QrStage.pendingSession;
            _updatePassportCookies(session, response, _pollPath);
            return session.waitForSession();
          }
          // Consume this challenge only once the response can be exchanged.
          // Never retry the callback or reuse a cookie from an earlier poll.
          session.finish(_consumed);
          op.reportQrVerifying();
          op.qrStage = QrStage.session;
          final cookies = await _confirmedCookies(response, data, op);
          op.qrStage = QrStage.profile;
          // Passport can identify a Douyin user; only Luna /me supplies
          // the library owner ID. Restore must match this exact ID.
          final profile = await _confirmedProfile(cookies, op);
          _retryWithWebParams = false;
          return QrPoll(
            QrPhase.confirmed,
            credential: _encode(profile.id, cookies),
            verifiedProfile: profile,
          );
        default:
          throw const AccountException(
            AccountErrorCode.invalidResponse,
            '汽水未返回扫码状态，请在已登录的抖音里使用扫一扫',
          );
      }
    } on AccountException catch (error) {
      if (session.terminal == null && op.providerError == 2156) {
        _retryWithWebParams = session.pollParams.containsKey('device_id');
      }
      if (session.terminal == null &&
          error.code != AccountErrorCode.network &&
          error.code != AccountErrorCode.timeout &&
          error.code != AccountErrorCode.rateLimited) {
        session.finish(QrPoll(QrPhase.failed, message: error.message));
      }
      rethrow;
    } finally {
      session.polling = false;
    }
  }

  // The phone confirmation cannot be replayed. Once the session is issued,
  // only the idempotent library identity read may be retried.
  Future<AccountProfile> _confirmedProfile(
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    try {
      return await _readProfile(cookies, op);
    } on AccountException catch (error) {
      if (error.code != AccountErrorCode.network &&
          error.code != AccountErrorCode.timeout) {
        rethrow;
      }
      op.check();
      await op.wait(Future<void>.delayed(const Duration(milliseconds: 650)));
      op.check();
      return _readProfile(cookies, op);
    }
  }

  Future<Map<String, String>> _confirmedCookies(
    QrResponse response,
    Map<String, Object?> data,
    AccountOperation op,
  ) async {
    final cookies = <String, String>{};
    void collect(QrResponse result, String path) {
      for (final key in _sessionNames) {
        final cookie = _responseCookie(result, key, path, '/luna/pc/');
        if (cookie.present && cookie.value == null) {
          throw invalidAccountResponse;
        }
        if (cookie.value case final value?) cookies[key] = value;
      }
    }

    collect(response, _pollPath);
    // Some desktop confirmations return the session in a dedicated cookie
    // field. Never promote cookies from waiting/scanned or raw profile data.
    if (data['session_cookie'] case final String field) {
      if (field.length > 8192 || _control.hasMatch(field)) {
        throw invalidAccountResponse;
      }
      // A single Set-Cookie string has path/domain/expiry constraints.
      // A Cookie header, in contrast, contains pairs only.
      final scoped = RegExp(
        r';\s*(domain|path|max-age|expires)\s*=',
        caseSensitive: false,
      ).hasMatch(field);
      if (scoped) {
        final first = field.split('=').first.trim();
        if (!_sessionNames.contains(first)) throw invalidAccountResponse;
        final parsed = _responseCookie(
          QrResponse(
            200,
            const [],
            headers: {
              HttpHeaders.setCookieHeader: [field],
            },
          ),
          first,
          _pollPath,
          '/luna/pc/',
        );
        if (parsed.value == null) throw invalidAccountResponse;
      }
      final seen = <String>{};
      for (final pair in field.split(';')) {
        final split = pair.indexOf('=');
        if (split <= 0) continue;
        final key = pair.substring(0, split).trim();
        if (!_sessionNames.contains(key)) continue;
        final value = pair.substring(split + 1).trim();
        if ((scoped && seen.isNotEmpty) ||
            !seen.add(key) ||
            !_validCookie(value) ||
            (cookies.containsKey(key) && cookies[key] != value)) {
          throw invalidAccountResponse;
        }
        cookies[key] = value;
      }
    }
    if (cookies.isEmpty && _hasDestination(data['redirect_url'])) {
      final callback = _loginCallback(data['redirect_url']);
      if (callback == null) throw _verification;
      // No automatic redirects. Send only cookies scoped to this exact path
      // by this response, never a previously stored account session.
      final passport = <String, String>{};
      for (final key in _passportCookies) {
        final ticket = _responseCookie(response, key, _pollPath, callback.path);
        if (ticket.value case final v?) passport[key] = v;
      }
      final result = await _send(
        QrRequest(
          callback,
          headers: {
            if (passport.isNotEmpty)
              HttpHeaders.cookieHeader: _cookieHeader(passport),
          },
        ),
        op,
        callback: true,
      );
      collect(result, callback.path);
    }
    if (cookies.isEmpty) {
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '手机已确认，汽水未签发可用会话。请在抖音内重新扫码',
      );
    }
    return cookies;
  }

  @override
  Future<AccountProfile> profile(String credential, AccountOperation op) async {
    op.check();
    final (profile, _) = await _verifyCredential(credential, op);
    return profile;
  }

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) => _library.read(
    transport: _transport,
    verify: () => _verifyCredential(credential, op),
    playlistId: playlistId,
    likes: false,
    offset: offset,
    limit: limit,
    op: op,
  );

  @override
  Future<AccountPage> likes(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => _library.read(
    transport: _transport,
    verify: () => _verifyCredential(credential, op),
    playlistId: null,
    likes: true,
    offset: offset,
    limit: limit,
    op: op,
  );

  @override
  Future<AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    op.check();
    validateSodaLibraryPage(offset, limit);
    final (_, cookies) = await _verifyCredential(credential, op);
    return readSodaRecommendations(
      transport: _transport,
      cookies: cookies,
      offset: offset,
      limit: limit,
      op: op,
    );
  }

  Future<(AccountProfile, Map<String, String>)> _verifyCredential(
    String credential,
    AccountOperation op,
  ) async {
    if (credential.length > 8192) throw _unauthorized;
    final Object? value;
    try {
      value = jsonDecode(credential);
    } on FormatException {
      throw _unauthorized;
    }
    if (value is! Map<String, Object?> || value['version'] != 1) {
      throw _unauthorized;
    }
    final uid = _userId(value['id']);
    final cookies = <String, String>{};
    for (final key in _sessionNames) {
      if (!value.containsKey(key)) continue;
      if (!_validCookie(value[key])) throw _unauthorized;
      cookies[key] = value[key] as String;
    }
    if (uid == null || cookies.isEmpty) throw _unauthorized;
    final before = _encode(uid, cookies);
    final profile = await _readProfile(cookies, op);
    if (profile.id != uid) throw _unauthorized;
    if (before != _encode(uid, cookies)) {
      op.reportQrRenewal(uid, _encode(uid, cookies));
    }
    return (profile, cookies);
  }

  String _encode(String uid, Map<String, String> cookies) =>
      jsonEncode({'version': 1, 'id': uid, ...cookies});

  Future<AccountProfile> _readProfile(
    Map<String, String> cookies,
    AccountOperation op,
  ) async {
    final response = await _send(
      QrRequest(
        Uri.https(_host, _mePath, const {'aid': _aid}),
        headers: {HttpHeaders.cookieHeader: _cookieHeader(cookies)},
      ),
      op,
    );
    final body = _json(response);
    final payload = body['data'];
    switch (_integer(body['status_code'])) {
      case 0:
        break;
      case 1000016:
        throw _unauthorized;
      case 1000006 || 2046:
        throw _verification;
      case 7 || 429:
        throw _rateLimited;
      default:
        throw invalidAccountResponse;
    }
    final wrapped = payload is Map<String, Object?> ? payload : null;
    final info = body['my_info'] ?? wrapped?['my_info'];
    if (info is! Map<String, Object?> ||
        (wrapped?['status_code'] != null &&
            _integer(wrapped?['status_code']) != 0) ||
        (body['my_info'] != null && wrapped?['my_info'] != null)) {
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '已收到扫码确认，但未能读取汽水音乐的账号资料，请稍后重试',
      );
    }
    if (_passportFlag(info['is_guest']) == true ||
        _passportFlag(body['is_login']) == false ||
        _passportFlag(wrapped?['is_login']) == false ||
        _passportFlag(info['is_login']) == false) {
      throw _unauthorized;
    }
    final id = _userId(info['id_str'] ?? info['id']);
    if (info['id'] != null &&
        (_userId(info['id']) == null || _userId(info['id']) != id)) {
      throw invalidAccountResponse;
    }
    final name = info['nickname'];
    if (id == null ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 256 ||
        _control.hasMatch(name)) {
      throw invalidAccountResponse;
    }
    if (const {
      '游客',
      'guest',
      'anonymous',
    }.contains(name.trim().toLowerCase())) {
      throw _unauthorized;
    }
    for (final key in _sessionNames) {
      final renewed = _responseCookie(response, key, _mePath, '/luna/pc/');
      if (renewed.present) {
        if (renewed.value == null) throw invalidAccountResponse;
        cookies[key] = renewed.value!;
      }
    }
    return AccountProfile(id, name.trim());
  }

  Future<QrResponse> _send(
    QrRequest request,
    AccountOperation op, {
    bool callback = false,
  }) async {
    op.check();
    final response = await op.wait(
      _transport(
        QrRequest(
          request.uri,
          method: request.method,
          headers: {
            HttpHeaders.acceptHeader: 'application/json',
            ...request.headers,
          },
          body: request.body,
        ),
        op,
      ),
    );
    op.check();
    op.providerError = response.status < 200 || response.status >= 300
        ? response.status
        : null;
    if (response.headers.containsKey('ssa-code') ||
        response.headers.containsKey('bdturing-verify')) {
      throw _verification;
    }
    if (callback && response.status == 302) {
      final to = response.headers[HttpHeaders.locationHeader];
      if (to == null ||
          to.length != 1 ||
          !const {'/', _origin, '$_origin/'}.contains(to.first)) {
        throw _verification;
      }
      return response;
    }
    switch (response.status) {
      case 200:
        return response;
      case 401:
        throw _unauthorized;
      case >= 300 && < 400:
      case 403:
        throw _verification;
      case 429:
        throw _rateLimited;
      case >= 500 && < 600:
        throw const AccountException(AccountErrorCode.network, '汽水音乐服务暂不可用');
      default:
        throw invalidAccountResponse;
    }
  }
}

final class _SodaChallenge {
  _SodaChallenge(
    this.owner,
    this.operation,
    this.token,
    this.ttl,
    this.frontier,
    this.pollParams,
  );

  final SodaQrProvider owner;
  final AccountOperation operation;
  final String token;
  final Duration ttl;
  final bool frontier;
  final Map<String, String> pollParams;
  final cookies = <String, String>{};
  final clock = Stopwatch()..start();
  bool polling = false;
  bool scanned = false;
  int emptyChecks = 0;
  int _pendingChecks = 0;
  bool get awaitingSession => _pendingChecks > 0;
  QrPoll? terminal;

  QrPoll waitForSession() {
    scanned = true;
    if (++_pendingChecks > 4) {
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '手机已确认，汽水未及时返回登录会话，请稍后重新扫码',
      );
    }
    return _pendingSession;
  }

  bool get expired => clock.elapsed >= ttl;

  QrPoll finish(QrPoll result) {
    cookies.clear();
    return terminal = result;
  }
}

const _host = 'api.qishui.com';
const _hosts = [_host, sodaSearchHost];
const _origin = 'https://$_host';
const _aid = '386088';
const _startPath = '/passport/web/get_qrcode/';
const _pollPath = '/passport/web/check_qrconnect/';
const _mePath = '/luna/pc/me';
const _sessionNames = ['sessionid', 'sessionid_ss'];
const _passportCookies = ['passport_csrf_token', 'passport_csrf_token_default'];
const _pollCookies = [..._passportCookies, 'reg-store-region'];
const _scanHost = 'bff-pc.qishui.com';
const _scanPath = '/ucenter_web/app/sdk-next';
const _scanPage = 'https://$_scanHost$_scanPath';
const _webPassport = {
  'aid': _aid,
  'passport_jssdk_version': '2.4.13',
  'passport_jssdk_type': 'normal',
  'is_from_ttaccountsdk': '1',
};
const _passport = {
  ..._webPassport,
  'is_from_iesaccountsaas': '1',
  'account_sdk_source_info': '00',
  'p_zt': '3.3.5',
  'p_bd': '1.0.0.41',
  'device_platform': 'PC',
  'account_sdk_source': 'web',
  'language': 'zh',
  'p_js_v': '2.4.13',
  'p_js_t': 'pro',
  'p_ver': '1.0.29',
  'is_new_login': '1',
};
const _flow = {
  'next': _origin,
  'need_logo': 'false',
  'need_short_url': 'false',
  'is_new_login': '1',
};
const _waiting = QrPoll(QrPhase.waiting);
const _scanned = QrPoll(QrPhase.scanned, message: '已扫码，请在抖音确认登录');
const _pendingSession = QrPoll(
  QrPhase.scanned,
  message: '手机已确认，正在等待汽水返回登录会话',
  awaitingSession: true,
);
const _expired = QrPoll(QrPhase.expired, message: '汽水二维码已过期，请重新获取');
const _cancelled = QrPoll(QrPhase.cancelled, message: '已取消汽水扫码登录');
const _consumed = QrPoll(QrPhase.failed, message: '汽水扫码会话已使用，请重新扫码');
const _unauthorized = AccountException(
  AccountErrorCode.unauthorized,
  '汽水音乐登录会话无效，请重新扫码',
);
const _verification = AccountException(
  AccountErrorCode.forbidden,
  '汽水音乐需要额外验证，请在官方客户端完成验证后重试',
);
const _rateLimited = AccountException(
  AccountErrorCode.rateLimited,
  '汽水扫码请求过于频繁，请稍后重试',
  retryAfter: Duration(seconds: 5),
);

final _control = RegExp(r'[\x00-\x1f\x7f]');
final _scanUnsafe = RegExp(r'[\s\\\x00-\x1f\x7f]');
final _tokenPattern = RegExp(r'^[A-Za-z0-9._~%+/=-]{1,512}$');
final _cookiePattern = RegExp(r'^[A-Za-z0-9._~%+/=-]{1,2048}$');
final _idPattern = RegExp(r'^[1-9][0-9]{0,31}$');

bool _validScanUrl(String raw, String token) {
  if (raw.length > 4096 ||
      !raw.startsWith('$_scanPage?') ||
      _scanUnsafe.hasMatch(raw)) {
    return false;
  }
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.hasFragment) return false;
  try {
    final query = uri.queryParametersAll;
    final tokens = query['token'];
    final next = query['next_url'];
    return tokens != null &&
        tokens.length == 1 &&
        tokens.single == token &&
        _queryMatches(query['qr_source_aid'], _aid) &&
        _queryMatches(query['uc_sdk'], 'scan-auth') &&
        (next == null ||
            (next.length == 1 &&
                const {_scanPage, _origin, '$_origin/'}.contains(next.single)));
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
}

bool _queryMatches(List<String>? values, String expected) =>
    values == null || (values.length == 1 && values.single == expected);

Duration _lifetime(Object? value) {
  const maxTtl = Duration(minutes: 2);
  if (value == null) return maxTtl;
  final expiry = _integer(value);
  if (expiry == null) throw invalidAccountResponse;
  final now = DateTime.now().millisecondsSinceEpoch;
  final remaining = switch (expiry) {
    >= 1000000000000 => expiry - now,
    >= 1000000000 => expiry * 1000 - now,
    _ => expiry.clamp(0, maxTtl.inSeconds) * 1000,
  };
  if (remaining <= 0) {
    throw const AccountException(AccountErrorCode.timeout, '汽水二维码已过期，请重新获取');
  }
  return Duration(milliseconds: remaining.clamp(1, maxTtl.inMilliseconds));
}

Map<String, Object?> _json(QrResponse response) {
  try {
    final Object? value = jsonDecode(response.text);
    if (value is Map<String, Object?>) return value;
  } on FormatException {
    throw invalidAccountResponse;
  }
  throw invalidAccountResponse;
}

// Passport returns boolean flags as JSON booleans, 0/1, or form strings.
// An omitted is_frontier means no push channel for this specific challenge.
bool? _passportFlag(Object? raw) =>
    switch (raw is String ? raw.trim().toLowerCase() : raw) {
      true || 1 || 'true' || '1' => true,
      false || 0 || 'false' || '0' => false,
      _ => null,
    };

String? _status(Object? raw) => switch (raw is String
    ? raw.trim().toLowerCase()
    : raw is int
    ? '$raw'
    : raw) {
  '1' => 'new',
  '2' => 'scanned',
  '3' || 'success' => 'confirmed',
  final String value => value,
  _ => null,
};

Uri? _loginCallback(Object? value) {
  if (value is! String ||
      value.length > 4096 ||
      _scanUnsafe.hasMatch(value) ||
      !value.startsWith(_origin)) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.authority != _host ||
      uri.hasFragment ||
      !const {
        '',
        '/',
        '/passport/web/qrconnect/',
        '/passport/web/redirect/',
      }.contains(uri.path)) {
    return null;
  }
  return uri;
}

bool _hasSessionHeader(QrResponse response) =>
    (response.headers[HttpHeaders.setCookieHeader] ?? const <String>[]).any(
      (line) =>
          _sessionNames.contains(line.split(';').first.split('=').first.trim()),
    );

(Map<String, Object?>, int) _passportData(
  QrResponse response,
  AccountOperation op,
) {
  final json = _json(response);
  final data = json['data'];
  final outerCode = _integer(json['error_code'] ?? 0);
  op.providerError = outerCode;
  if (outerCode == 2156 ||
      (data is Map<String, Object?> && _integer(data['error_code']) == 2156)) {
    op.providerError = 2156;
    throw const AccountException(
      AccountErrorCode.forbidden,
      '汽水未接受本次授权（2156）。请重新取码，用已登录的抖音 App 扫描新码并确认。',
    );
  }
  if (data is! Map<String, Object?>) {
    if (outerCode == 7) throw _rateLimited;
    if (outerCode == 2046) throw _verification;
    throw invalidAccountResponse;
  }
  final code = _integer(data['error_code'] ?? outerCode);
  if (outerCode == null || (outerCode != 0 && outerCode != code)) {
    throw invalidAccountResponse;
  }
  op.providerError = code;
  final description = data['description'];
  if (code == 7 ||
      (description is String &&
          (description.contains('访问太频繁') || description.contains('操作频繁')))) {
    throw _rateLimited;
  }
  final status = _status(data['status']);
  final redirect = data['redirect_url'] ?? json['redirect_url'];
  if (code == 2046 ||
      _status(data['account_flow']) == 'verify' ||
      _status(json['account_flow']) == 'verify' ||
      const [
        'verify',
        'verifying',
        'need_verify',
        'risk_control',
      ].contains(status) ||
      _hasDestination(data['verify_url']) ||
      _hasDestination(json['verify_url']) ||
      (_hasDestination(redirect) && _loginCallback(redirect) == null) ||
      (json['redirect_url'] != null && json['redirect_url'] != redirect)) {
    throw _verification;
  }
  if (code == null) throw invalidAccountResponse;
  if (code != 0 && code != 2) {
    throw const AccountException(
      AccountErrorCode.invalidResponse,
      '汽水未接受本次扫码请求，请在抖音中检查登录提示后重试',
    );
  }
  if (json['message'] != 'success' && code != 2) throw invalidAccountResponse;
  final outerCookie = json['session_cookie'];
  // The desktop response can use "cookie" for a signed-in Cookie header.
  // Only an explicit confirmation may promote that alternate field.
  final alternate =
      status == 'confirmed' || _passportFlag(data['logged_in']) == true
      ? data['cookie'] ?? json['cookie']
      : null;
  if (outerCookie is String &&
      data['session_cookie'] != null &&
      data['session_cookie'] != outerCookie) {
    throw invalidAccountResponse;
  }
  return (
    {
      ...data,
      'redirect_url': ?redirect,
      if (outerCookie is String)
        'session_cookie': outerCookie
      else if (data['session_cookie'] == null &&
          alternate is String &&
          alternate.isNotEmpty)
        'session_cookie': alternate,
    },
    code,
  );
}

bool _hasDestination(Object? value) => value != null && value != '';

int? _integer(Object? value) =>
    value is int ? value : (value is String ? int.tryParse(value) : null);

bool _matches(Object? value, String expected) =>
    value == null ||
    value == expected ||
    (value is int && '$value' == expected);

String? _userId(Object? raw) {
  final value = raw is int ? '$raw' : raw;
  return value is String && _idPattern.hasMatch(value) ? value : null;
}

bool _validCookie(Object? value) =>
    value is String && _cookiePattern.hasMatch(value);

String _cookieHeader(Map<String, String> cookies) =>
    cookies.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');

void _updatePassportCookies(
  _SodaChallenge session,
  QrResponse response,
  String sourcePath,
) {
  for (final name in _pollCookies) {
    final result = _responseCookie(response, name, sourcePath, _pollPath);
    if (result.value case final value?) {
      session.cookies[name] = value;
    } else if (result.present) {
      session.cookies.remove(name);
    }
  }
}

({bool present, String? value}) _responseCookie(
  QrResponse response,
  String name,
  String sourcePath,
  String targetPath,
) {
  final matching =
      (response.headers[HttpHeaders.setCookieHeader] ?? const <String>[])
          .where(
            (entry) =>
                entry.trimLeft().split(';').first.split('=').first.trim() ==
                name,
          )
          .toList();
  if (matching.isEmpty) return (present: false, value: null);
  if (matching.length != 1 || _control.hasMatch(matching.single)) {
    throw invalidAccountResponse;
  }
  final raw = matching.single;
  final Cookie cookie;
  try {
    cookie = Cookie.fromSetCookieValue(raw.trimLeft());
  } on FormatException {
    throw invalidAccountResponse;
  } on ArgumentError {
    throw invalidAccountResponse;
  } on HttpException {
    throw invalidAccountResponse;
  }
  final attributes = <String>{};
  for (final part in raw.split(';').skip(1)) {
    final key = part.split('=').first.trim().toLowerCase();
    if (!attributes.add(key)) throw invalidAccountResponse;
  }
  final domain = cookie.domain?.toLowerCase();
  final path =
      cookie.path ?? sourcePath.substring(0, sourcePath.lastIndexOf('/'));
  if ((attributes.contains('domain') &&
          !const {
            _host,
            '.$_host',
            'qishui.com',
            '.qishui.com',
          }.contains(domain)) ||
      (targetPath != path &&
          !targetPath.startsWith(path.endsWith('/') ? path : '$path/')) ||
      !_validCookie(cookie.value)) {
    return (present: true, value: null);
  }
  final age = cookie.maxAge;
  final expires = cookie.expires;
  if (attributes.contains('max-age')
      ? age == null || age <= 0
      : attributes.contains('expires') &&
            (expires == null || !expires.isAfter(DateTime.now()))) {
    return (present: true, value: null);
  }
  return (present: true, value: cookie.value);
}
