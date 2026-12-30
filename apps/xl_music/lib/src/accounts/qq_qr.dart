import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart'
    show GCMBlockCipher, AESEngine, AEADParameters, KeyParameter;

import 'cloud_cover_url.dart';
import 'connection.dart';
import 'models.dart';
import 'qq_consent.dart';
import 'qq_qr_wechat.dart';
import 'qr.dart';
import 'qr_http.dart';

part 'qq_qr_library.dart';
part 'qq_discovery.dart';
part 'qq_qr_stream.dart';
part 'qq_interaction.dart';

const _ptlogin = 'xui.ptlogin2.qq.com';
const _signatureHost = 'ssl.ptlogin2.graph.qq.com';
const _graph = 'graph.qq.com';
const _graphOrigin = 'https://$_graph';
const _musicSite = 'y.qq.com';
const _musicOrigin = 'https://y.qq.com';
const _musicHome = '$_musicOrigin/';
const _musicuHost = 'u.y.qq.com';
const _signedMusicHost = 'u6.y.qq.com';
const _qqCatalogHost = 'c.y.qq.com';
const _wechat = 'open.weixin.qq.com';
const _wechatPoll = 'lp.open.weixin.qq.com';
const _jumpPath = '/oauth2.0/login_jump';
const _authorizePath = '/oauth2.0/authorize';
const _showPath = '/oauth2.0/show';
const _callbackPath = '/portal/wx_redirect.html';
// Public application IDs of the QQ Music website's own login widgets.
const _ptApp = '716027609';
const _qqApp = '100497308';
const _wechatApp = 'wx48db31d50e334801';
const _loginJump = '$_graphOrigin$_jumpPath';
const _ptReferer = 'https://$_ptlogin/';
const _noCache = 'no-cache, no-store';
const _graphCookieNames = {'p_uin', 'p_skey', 'pt_oauth_token'};
const _qqScope = 'get_user_info';
const _qrTtl = Duration(seconds: 120);
const _hosts = [
  _ptlogin,
  _signatureHost,
  _graph,
  _musicSite,
  _musicuHost,
  _signedMusicHost,
  _qqCatalogHost,
  _wechat,
  _wechatPoll,
];
const _unauthorized = AccountException(
  AccountErrorCode.unauthorized,
  'QQ 音乐登录无效或已过期，请重新扫码',
);
const _forbidden = AccountException(
  AccountErrorCode.forbidden,
  'QQ 音乐拒绝了此请求，请在官方客户端查看账号状态',
);

final class QqQrProvider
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
        QrLibraryCache {
  QqQrProvider({QrTransport? transport, this._consent})
    : _transport = transport ?? _qqTransport;

  final QrTransport _transport;
  final QqConsent? _consent;
  final _sessionOwner = Object();
  _QqPlaylistSnapshot? _playlistSnapshot;
  List<AccountItem>? _featuredPlaylists;
  Object? _featuredLoad;
  final _shownFeaturedIds = <String>{};

  @override
  void clearLibraryCache() {
    _playlistSnapshot = null;
    _featuredPlaylists = null;
    _featuredLoad = null;
    _shownFeaturedIds.clear();
  }

  @override
  Map<String, String> get methods => const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'};

  @override
  List<String> get hosts => _hosts;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async {
    op.check();
    final (token, image) = await switch (method) {
      'qq' => _startQq(op),
      'wechat' => _startWechat(op),
      _ => throw const AccountException(
        AccountErrorCode.unsupported,
        'QQ 音乐不支持此扫码方式',
      ),
    };
    return QrChallenge(
      session: _QqChallengeSession(_sessionOwner, op, method, token),
      image: image,
      ttl: _qrTtl,
    );
  }

  Future<(String, Uint8List)> _startQq(AccountOperation op) async {
    final response = await _send(
      QrRequest(
        Uri.https(_ptlogin, '/ssl/ptqrshow', {
          'appid': _ptApp,
          'daid': '383',
          'pt_3rd_aid': _qqApp,
          'u1': _loginJump,
          'e': '2',
          'l': 'M',
          's': '3',
          'd': '72',
          'v': '4',
          't': '${Random.secure().nextDouble()}',
        }),
        headers: {'referer': _ptReferer},
      ),
      op,
    );
    final token = response.cookies['qrsig'];
    if (token == null || !_cookieValue.hasMatch(token)) {
      throw invalidAccountResponse;
    }
    return (token, _qrImage(response));
  }

  Future<(String, Uint8List)> _startWechat(AccountOperation op) async {
    final page = Uri.https(_wechat, '/connect/qrconnect', {
      'appid': _wechatApp,
      'redirect_uri': _callback('2').toString(),
      'response_type': 'code',
      'scope': 'snsapi_login',
      'state': _randomState(),
      'href':
          '$_musicOrigin/mediastyle/music_v17/src/css/popup_wechat.css#wechat_redirect',
    });
    final response = await _send(QrRequest(page), op);
    final token = RegExp(
      r'''\bsrc=["'](?:https://open\.weixin\.qq\.com)?/connect/qrcode/([A-Za-z0-9_-]{8,128})["']''',
    ).firstMatch(_smallText(response, 128 * 1024))?.group(1);
    if (token == null) throw invalidAccountResponse;
    final image = await _send(
      QrRequest(
        Uri.https(_wechat, '/connect/qrcode/$token'),
        headers: {'referer': 'https://$_wechat/connect/qrconnect'},
      ),
      op,
    );
    return (token, _qrImage(image, allowJpeg: true));
  }

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async {
    op.check();
    final session = challenge.session;
    if (session is! _QqChallengeSession ||
        session.owner != _sessionOwner ||
        session.operation != op) {
      throw invalidAccountResponse;
    }
    if (session.polling) {
      throw const AccountException(AccountErrorCode.busy, '正在检查 QQ 音乐扫码状态');
    }
    if (session.terminal case final result?) return result;
    if (session.age.elapsed >= _qrTtl) return session.finish(QrPhase.expired);
    session.polling = true;
    try {
      return session.method == 'qq'
          ? await _pollQq(session, op)
          : await _pollWechat(session, op);
    } finally {
      session.polling = false;
    }
  }

  Future<QrPoll> _pollQq(
    _QqChallengeSession session,
    AccountOperation op,
  ) async {
    final match = await _pollStatus(
      QrRequest(
        Uri.https(_ptlogin, '/ssl/ptqrlogin', {
          'u1': _loginJump,
          'from_ui': '1',
          'aid': _ptApp,
          'daid': '383',
          'pt_3rd_aid': _qqApp,
          'ptqrtoken': '${_hash33(session.token, 0)}',
          'ptredirect': '0',
          'action': '0-0-${session.nextPollTimestamp()}',
        }),
        headers: {
          'cookie': 'qrsig=${session.token}',
          'referer': _ptReferer,
          'cache-control': _noCache,
        },
      ),
      _ptCallback,
      '检查手机 QQ 扫码状态',
      op,
    );
    return switch (match.group(1)) {
      '66' => session.scanStatus(),
      '67' => session.scanStatus(detected: true),
      '65' => session.finish(QrPhase.expired),
      '68' => session.finish(QrPhase.cancelled, '已在手机 QQ 取消登录'),
      '0' => _confirm(session, op, () => _exchangeQq(match.group(2)!, op)),
      final status => session.finish(
        QrPhase.failed,
        '手机 QQ 返回了未知扫码状态（$status）',
      ),
    };
  }

  Future<QrPoll> _pollWechat(
    _QqChallengeSession session,
    AccountOperation op,
  ) async {
    final match = await _pollStatus(
      QrRequest(
        Uri.https(_wechatPoll, '/connect/l/qrconnect', {
          'uuid': session.token,
          if (session.scanned) 'last': '404',
          '_': '${session.nextPollTimestamp()}',
        }),
        headers: {'referer': 'https://$_wechat/'},
      ),
      _wechatCallback,
      '检查微信扫码状态',
      op,
    );
    switch (match.group(1)) {
      case '408':
        return session.scanStatus();
      case '404':
        return session.scanStatus(detected: true);
      case '402':
        return session.finish(QrPhase.expired);
      case '403':
        return session.finish(QrPhase.cancelled, '已在微信取消登录');
      case '405':
        final code = match.group(2);
        return _confirm(session, op, () async {
          if (code == null || !_wechatOauthCode.hasMatch(code)) {
            throw const AccountException(
              AccountErrorCode.invalidResponse,
              '微信确认响应缺少有效的授权码，请重新扫码',
            );
          }
          return _loginMusicu(
            'music.login.LoginServer',
            'Login',
            {'strAppid': _wechatApp, 'code': code},
            1,
            op,
          );
        });
      case final status:
        return session.finish(QrPhase.failed, '微信返回了未知扫码状态（$status）');
    }
  }

  Future<RegExpMatch> _pollStatus(
    QrRequest request,
    RegExp pattern,
    String stage,
    AccountOperation op,
  ) => _atQqStage(stage, () async {
    final response = await _send(request, op);
    final match = pattern.firstMatch(_smallText(response));
    if (match == null) throw invalidAccountResponse;
    return match;
  });

  Future<QrPoll> _confirm(
    _QqChallengeSession session,
    AccountOperation op,
    Future<_QqCredential> Function() exchange,
  ) async {
    // A platform authorization response is single use, even if exchange fails.
    session.finish(QrPhase.failed, '本次扫码确认已使用，请重新扫码');
    op.check();
    op.reportQrVerifying();
    try {
      final credential = await exchange();
      op.check();
      return QrPoll(QrPhase.confirmed, credential: credential.encode());
    } on AccountException catch (error) {
      session.finish(QrPhase.failed, error.message);
      rethrow;
    }
  }

  Future<_QqCredential> _exchangeQq(
    String rawSignature,
    AccountOperation op,
  ) async {
    final graphCookies = _QqGraphCookies();
    final jump = await _atQqStage('建立手机 QQ 授权会话', () async {
      final signature =
          _trustedUrl(
            _decodeCallbackUrl(rawSignature),
            _signatureHost,
            '/check_sig',
          ) ??
          (throw _untrustedQqRedirect);
      final checked = await _send(
        QrRequest(signature, headers: {'referer': _ptReferer}),
        op,
        statuses: const {302},
        unexpectedStatusHint: '，请重新扫码',
      );
      final jump = _trustedLocation(checked, _graph, _jumpPath);
      graphCookies.update(checked);
      return jump;
    });
    await _atQqStage('打开 QQ 互联授权页', () async {
      final jumpCookies = graphCookies.headerFor(_jumpPath);
      final jumped = await _send(
        QrRequest(
          jump,
          headers: {
            'referer': _ptReferer,
            if (jumpCookies.isNotEmpty) 'cookie': jumpCookies,
          },
        ),
        op,
        unexpectedStatusHint: '，请重新扫码',
      );
      graphCookies.update(jumped, fromGraph: true);
    });
    final pSkey = graphCookies.valueFor('p_skey', _authorizePath);
    if (pSkey == null ||
        graphCookies.valueFor('p_uin', _authorizePath) == null) {
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '缺少有效的 QQ 互联会话 Cookie，请重新扫码。',
      );
    }
    final state = _randomState();
    // The official page uses one temporary UI identifier in both the cookie
    // and the authorization form. Carry it through the native continuation.
    final ui = _randomUuid().toUpperCase();
    final entryFields = {
      'response_type': 'code',
      'client_id': _qqApp,
      'redirect_uri': _callback('1').toString(),
      'scope': _qqScope,
      'state': state,
    };
    var consentEntry = Uri.https(
      _graph,
      _authorizePath,
      entryFields,
    ).toString();
    final form = Uri(
      queryParameters: {
        ...entryFields,
        'switch': '',
        'from_ptlogin': '1',
        'src': '1',
        'update_auth': '1',
        'openapi': '1010',
        'g_tk': '${_hash33(pSkey, 5381)}',
        'auth_time': '${DateTime.now().millisecondsSinceEpoch}',
        'ui': ui,
      },
    ).query;
    final code = await _atQqStage('读取 QQ 互联授权结果', () async {
      final authorized = await _send(
        QrRequest(
          Uri.https(_graph, _authorizePath),
          method: 'POST',
          headers: {
            'cookie': '${graphCookies.headerFor(_authorizePath)}; ui=$ui',
            'content-type': 'application/x-www-form-urlencoded',
            'origin': _graphOrigin,
            // Send the form's same-origin referrer without the jump query.
            'referer': _loginJump,
          },
          body: utf8.encode(form),
        ),
        op,
        statuses: const {200, 302, 303},
        unexpectedStatusHint: '，请重新扫码',
      );
      if (authorized.status != 200) {
        final location = _qqAuthorizationLocation(authorized);
        if (_isQqConsentRedirect(location, state)) {
          final page = Uri.parse(location);
          final fields = page.queryParameters;
          if ((page.path == _showPath || page.path == _authorizePath) &&
              entryFields.keys.every(fields.containsKey)) {
            consentEntry = location;
          }
        } else {
          try {
            return _readQqAuthorizationCode(location, state);
          } on AccountException catch (error) {
            if (!identical(error, _qqLoginRequired)) rethrow;
          }
        }
      } else {
        _checkQqConsentPage(authorized, state);
      }
      if (_consent == null) throw qqConsentRequired;
      graphCookies.update(authorized, fromGraph: true);
      return null;
    });
    final confirmedCode =
        code ??
        await _continueQqConsent(state, ui, consentEntry, graphCookies, op);
    return _loginMusicu(
      'QQConnectLogin.LoginServer',
      'QQLogin',
      {'code': confirmedCode},
      2,
      op,
    );
  }

  Future<String> _continueQqConsent(
    String state,
    String ui,
    String page,
    _QqGraphCookies cookies,
    AccountOperation op,
  ) => _atQqStage('继续 QQ 互联授权', () async {
    op.reportQqConsent(active: true);
    var attempt = _randomState();
    while (attempt == state) {
      attempt = _randomState();
    }
    final callback = await _consent!.authorize(
      operation: op,
      attempt: attempt,
      state: state,
      ui: ui,
      page: page,
      cookies: cookies.nativeValues,
    );
    op.check();
    final code = _readQqAuthorizationCode(callback, state);
    op.reportQqConsent(active: false);
    return code;
  });

  Future<_QqCredential> _loginMusicu(
    String module,
    String method,
    Map<String, Object> param,
    int type,
    AccountOperation op,
  ) => _atQqStage('换取 QQ 音乐登录凭据', () async {
    final data = await _musicuRequest(
      this,
      module,
      method,
      param,
      op,
      loginType: type,
    );
    final reportedType = data['loginType'];
    if (reportedType != null && _nonNegative(reportedType) != type) {
      throw const AccountException(
        AccountErrorCode.invalidResponse,
        '返回的登录方式与本次扫码不符',
      );
    }
    return _QqCredential.fromMusicu(data, type);
  });

  @override
  Future<AccountProfile> profile(String credential, AccountOperation op) =>
      _readQqProfile(this, credential, op);

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) => _readQqPage(this, credential, playlistId, offset, limit, op);

  @override
  Future<AccountPage> likes(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => _readQqPage(this, credential, '0:$_qqLikesDirectory', offset, limit, op);

  @override
  Future<AccountPage> searchTracks(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) => _searchQq(this, credential, query, offset, limit, op);

  @override
  Future<AccountPage> searchPlaylists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) => _searchQqPlaylists(this, credential, query, offset, limit, op);

  @override
  Future<AccountPage> searchArtists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) => _searchQq(this, credential, query, offset, limit, op, artists: true);

  @override
  Future<void> setFavorite(
    String credential,
    String trackId,
    bool favorite,
    AccountOperation op,
  ) => _setQqFavorite(this, credential, trackId, favorite, op);

  @override
  Future<AccountPage> daily(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => _readQqDaily(this, credential, offset, limit, op);

  @override
  Future<Uri> streamUri(
    String credential,
    String trackId,
    AccountOperation op,
  ) => _readQqStream(this, credential, trackId, op);

  @override
  Future<AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    _checkQqPage(offset, limit, op);
    _QqCredential.decode(credential);
    return publicRecommendations(offset, limit, op);
  }

  Future<AccountPage> publicRecommendations(
    int offset,
    int limit,
    AccountOperation op,
  ) => _readQqRecommendations(this, offset, limit, op);

  static bool isPublicPlaylist(String id) =>
      id.startsWith(_qqPublicPlaylistPrefix);

  Future<AccountPage> recommendedPlaylistTracks(
    String id,
    int offset,
    int limit,
    AccountOperation op, {
    String? credential,
  }) async {
    _checkQqPage(offset, limit, op);
    if (credential != null) _QqCredential.decode(credential);
    if (!_shownFeaturedIds.contains(id)) {
      throw const AccountException(
        AccountErrorCode.notFound,
        '此歌单不在当前 QQ 音乐平台精选中',
      );
    }
    final featured = _featuredPlaylists;
    final page = await publicPlaylistTracks(
      int.parse(id.substring(_qqPublicPlaylistPrefix.length)),
      offset,
      limit,
      op,
    );
    op.check();
    if (!identical(_featuredPlaylists, featured)) throw accountCancelled;
    return page;
  }

  Future<AccountPage> publicPlaylistTracks(
    int playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    _checkQqPage(offset, limit, op);
    if (playlistId <= 0) {
      throw const AccountException(
        AccountErrorCode.invalidInput,
        'QQ 音乐歌单标识无效',
      );
    }
    return _qqPlaylistTracks(this, playlistId, 0, offset, limit, op);
  }

  Future<QrResponse> _send(
    QrRequest request,
    AccountOperation op, {
    Set<int> statuses = const {200},
    String unexpectedStatusHint = '',
  }) async {
    op.check();
    final response = await op.wait(_transport(request, op));
    op.check();
    if (statuses.contains(response.status)) return response;
    throw switch (response.status) {
      401 => _unauthorized,
      403 => _forbidden,
      429 => const AccountException(
        AccountErrorCode.rateLimited,
        'QQ 音乐请求过于频繁，请稍后重试',
      ),
      >= 500 => const AccountException(AccountErrorCode.network, 'QQ 音乐暂时无法响应'),
      _ => AccountException(
        AccountErrorCode.invalidResponse,
        'QQ 音乐返回了意外的 HTTP 状态（${response.status}）$unexpectedStatusHint',
      ),
    };
  }
}

final _sharedQqTransport = qrTransportFor(_hosts);

Future<QrResponse> _qqTransport(QrRequest request, AccountOperation op) =>
    request.uri.host == _wechatPoll
    ? sendQqWechatPoll(request, op)
    : _sharedQqTransport(request, op);

final class _QqChallengeSession {
  _QqChallengeSession(this.owner, this.operation, this.method, this.token);

  final Object owner;
  final AccountOperation operation;
  final String method;
  final age = Stopwatch()..start();
  String token;
  bool polling = false;
  bool scanned = false;
  int _lastPoll = 0;
  QrPoll? terminal;

  int nextPollTimestamp() =>
      _lastPoll = max(DateTime.now().millisecondsSinceEpoch, _lastPoll + 1);

  QrPoll scanStatus({bool detected = false}) {
    scanned = scanned || detected;
    return QrPoll(scanned ? QrPhase.scanned : QrPhase.waiting);
  }

  QrPoll finish(QrPhase phase, [String? message]) {
    token = '';
    age.stop();
    return terminal = QrPoll(phase, message: message);
  }
}

// Ignore the display arguments. Decode only the URL of a confirmed callback.
const _jsString = r"'(?:[^'\\\r\n]|\\[^\r\n])*'";
const _jsEscape = r"\\(?:x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|['\\nrt])";
final _ptCallback = RegExp(
  r"^\s*ptuiCB\(\s*'(\d{1,9})'\s*,\s*"
  '$_jsString'
  r'''\s*,\s*'((?:[^'\\\r\n]|'''
  '$_jsEscape'
  r''')*)'(?:\s*,\s*'''
  '$_jsString'
  r'){3,4}\s*\)\s*;?\s*$',
);
final _wechatCallback = RegExp(
  r"^\s*window\.wx_errcode\s*=\s*(\d{3})\s*;"
  r"(?:\s*window\.wx_code\s*=\s*'([^'\\\r\n]*)'\s*;?)?\s*$",
);
final _cookieValue = RegExp(
  r'^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]{1,2048}$',
);
final _wechatOauthCode = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
final _qqOauthCode = RegExp(r'^[A-Fa-f0-9]{32}$');
final _unsafeUrl = RegExp(
  r"[^A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%-]|%(?![0-9A-Fa-f]{2})",
);
final _httpsUrlStart = RegExp(
  r'^https://([^/?#]+)(/[^?#]*)',
  caseSensitive: false,
);
final _encodedSlash = RegExp('%2f', caseSensitive: false);
final _callbackEscape = RegExp(_jsEscape);

String _decodeCallbackUrl(String raw) =>
    raw.replaceAllMapped(_callbackEscape, (match) {
      final escaped = match[0]!.substring(1);
      return switch (escaped) {
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        final hex when hex.length > 1 => String.fromCharCode(
          int.parse(hex.substring(1), radix: 16),
        ),
        _ => escaped,
      };
    });

String _smallText(QrResponse response, [int maxBytes = 16 * 1024]) {
  if (response.bytes.length > maxBytes) throw invalidAccountResponse;
  return response.text;
}

Uint8List _qrImage(QrResponse response, {bool allowJpeg = false}) {
  final bytes = response.bytes;
  if (bytes.length < 33 || bytes.length > 128 * 1024) {
    throw invalidAccountResponse;
  }
  final image = Uint8List.fromList(bytes);
  final data = ByteData.sublistView(image);
  final png =
      data.getUint32(0) == 0x89504e47 &&
      data.getUint32(4) == 0x0d0a1a0a &&
      data.getUint32(8) == 13 &&
      data.getUint32(12) == 0x49484452 &&
      data.getUint32(16) > 0 &&
      data.getUint32(16) <= 1024 &&
      data.getUint32(20) > 0 &&
      data.getUint32(20) <= 1024 &&
      data.getUint32(image.length - 12) == 0 &&
      data.getUint32(image.length - 8) == 0x49454e44;
  final jpeg =
      allowJpeg &&
      data.getUint16(0) == 0xffd8 &&
      data.getUint8(2) == 0xff &&
      data.getUint16(image.length - 2) == 0xffd9;
  if (!png && !jpeg) throw invalidAccountResponse;
  return image;
}

Uri _callback(String type) => Uri.https(_musicSite, _callbackPath, {
  'login_type': type,
  'surl': _musicHome,
});

Uri? _trustedUrl(String value, String host, String path) {
  if (_unsafeUrl.hasMatch(value)) return null;
  final parts = _httpsUrlStart.firstMatch(value);
  if (parts == null) return null;
  final authority = parts[1]!.toLowerCase();
  if (authority != host && authority != '$host:443') return null;
  try {
    if (!_matchesQqPath(parts[2]!, path)) return null;
  } on FormatException {
    return null;
  }
  final uri = Uri.tryParse(value);
  return uri?.hasFragment == true ? null : uri;
}

// Check the raw path before URI normalization can remove dot segments.
bool _matchesQqPath(String rawPath, String path) =>
    !_encodedSlash.hasMatch(rawPath) && Uri.decodeComponent(rawPath) == path;

const _untrustedQqRedirect = AccountException(
  AccountErrorCode.invalidResponse,
  'QQ 互联跳转地址未通过安全校验，请重新扫码。若仍失败，请使用官方客户端确认登录状态。',
);
const _missingQqRedirect = AccountException(
  AccountErrorCode.invalidResponse,
  'QQ 互联缺少授权跳转地址，请重新扫码。',
);

Uri _trustedLocation(QrResponse response, String host, String path) {
  final locations = response.headers['location'];
  if (locations == null || locations.isEmpty || locations.singleOrNull == '') {
    throw _missingQqRedirect;
  }
  final value = locations.singleOrNull;
  if (value == null || value.contains(',')) throw _untrustedQqRedirect;
  return _trustedUrl(value, host, path) ?? (throw _untrustedQqRedirect);
}

final _qqCallbackUrl = RegExp(
  r'^https://([^/?#]+)(/[^?#]*)?(?:\?([^#]*))?(?:#([\s\S]*))?$',
  caseSensitive: false,
);
final _qqReturnSite = RegExp(
  r'^https://y\.qq\.com(?::443)?/?$',
  caseSensitive: false,
);
// After query decoding, only the exact encoded form of our submitted home URL
// may retain a percent-encoding layer.
final _encodedQqReturnSite = Uri.encodeComponent(_musicHome).toLowerCase();
final _qqCommaScope = RegExp(r'^scope=[A-Za-z0-9_-]+(?:,[A-Za-z0-9_-]+)+$');
final _qqTrailingSeparators = RegExp(r'&+$');
final _qqControlNameSeparators = RegExp(r'[-_]');
const _qqResponseFields = {
  'state',
  'code',
  'error',
  'error_description',
  'error_uri',
};
// Also reserve common spellings and bracket forms of control names. The
// actual authorization fields are recognized only by their literal names.
const _qqCallbackControlFields = {
  'state',
  'code',
  'authorizationcode',
  'oauthcode',
  'error',
  'errordescription',
  'erroruri',
  'logintype',
  'loginmethod',
  'tmelogintype',
  'wxcode',
  'surl',
  'token',
  'accesstoken',
  'refreshtoken',
  'idtoken',
  'tokentype',
  'expiresin',
  'expiresat',
  'oauthtoken',
  'ptoauthtoken',
  'response',
  'responsemode',
  'responsetype',
  'redirect',
  'redirectto',
  'redirecturi',
  'redirecturl',
  'return',
  'returnto',
  'returnuri',
  'returnurl',
  'next',
  'nexturl',
  'url',
  'target',
  'targeturl',
  'continue',
  'continueurl',
  'callback',
  'callbackuri',
  'callbackurl',
};
const _ambiguousQqCallback = AccountException(
  AccountErrorCode.invalidResponse,
  'QQ 互联授权回调含有重复或冲突的参数，请重新扫码。',
);

enum _QqCallbackRejection {
  multipleLocations('Q01 · 收到多个跳转地址'),
  origin('Q03 · 跳转站点不符'),
  path('Q04 · 回调路径不符'),
  encoding('Q05 · 授权回调的参数编码无效'),
  returnSite('Q06 · 返回站点不符'),
  loginMethod('Q07 · 登录方式不符'),
  fragment('Q08 · 回调片段格式不符'),
  controlField('Q09 · 回调含异常控制参数');

  const _QqCallbackRejection(this.hint);

  final String hint;

  AccountException get error => AccountException(
    AccountErrorCode.invalidResponse,
    'QQ 互联跳转地址未通过安全校验（$hint），请重新扫码。',
  );
}

String _qqAuthorizationLocation(QrResponse response) {
  final locations = response.headers['location'];
  if (locations == null || locations.isEmpty || locations.singleOrNull == '') {
    throw _missingQqRedirect;
  }
  return locations.singleOrNull ??
      (throw _QqCallbackRejection.multipleLocations.error);
}

const _qqConsentPaths = {_authorizePath, _jumpPath, _showPath};
const _qqLoginRequired = AccountException(
  AccountErrorCode.forbidden,
  'QQ 互联要求重新登录，请重新发起扫码。',
);
const _qqAuthorizationDenied = AccountException(
  AccountErrorCode.forbidden,
  'QQ 互联未授予登录权限，请重新扫码并在手机 QQ 确认授权。',
);
const _qqStateMismatch = AccountException(
  AccountErrorCode.invalidResponse,
  '授权回调与当前扫码会话不匹配，请重新扫码。',
);

bool _isQqConsentRedirect(String location, String state) {
  final parts = _qqCallbackUrl.firstMatch(location);
  final authority = parts?[1]?.toLowerCase();
  final path = parts?[2];
  if ((authority != _graph && authority != '$_graph:443') ||
      !_qqConsentPaths.contains(path)) {
    return false;
  }
  if (location.contains(',')) {
    throw _QqCallbackRejection.multipleLocations.error;
  }
  if (_unsafeUrl.hasMatch(location)) throw _QqCallbackRejection.encoding.error;
  if (parts?[4] != null) throw _QqCallbackRejection.fragment.error;
  final query = _readQqCallbackFields(parts?[3] ?? '');
  if (query case {'state': final returnedState} when returnedState != state) {
    throw _qqStateMismatch;
  }
  if (query.containsKey('error') && !query.containsKey('code')) {
    throw _qqAuthorizationDenied;
  }
  for (final MapEntry(:key, :value) in query.entries) {
    final allowed = switch (key) {
      'state' => true,
      'client_id' => value == _qqApp,
      'response_type' => value == 'code',
      'redirect_uri' => _isQqConsentReturnUrl(value),
      'scope' => value == _qqScope,
      'which' => const {
        'login',
        'authorize',
        'auth',
      }.contains(value.toLowerCase()),
      'display' => value == 'pc',
      'from_ptlogin' || 'src' || 'update_auth' => value == '1',
      'openapi' => value == '1010',
      'switch' => value.isEmpty,
      _ => false,
    };
    if (!allowed) throw _QqCallbackRejection.controlField.error;
  }
  return true;
}

bool _isQqConsentReturnUrl(String value) {
  final uri = _trustedUrl(value, _musicSite, _callbackPath);
  if (uri == null) return false;
  final fields = _readQqCallbackFields(uri.query);
  final site = fields['surl'];
  return fields.length == 2 &&
      fields['login_type'] == '1' &&
      site != null &&
      (_qqReturnSite.hasMatch(site) ||
          site.toLowerCase() == _encodedQqReturnSite);
}

final _qqConsentForms = RegExp(
  r'<form\b([^>]*)>([\s\S]*?)</form\s*>',
  caseSensitive: false,
);
final _qqConsentInputs = RegExp(r'<input\b([^>]*)>', caseSensitive: false);
final _qqConsentButtons = RegExp(
  r'<button\b[^>]*>([\s\S]*?)</button\s*>',
  caseSensitive: false,
);
final _qqConsentMarkup = RegExp(
  r'<!--[\s\S]*?-->|<script\b[^>]*>[\s\S]*?</script\s*>',
  caseSensitive: false,
);
final _qqConsentBrand = RegExp(r'QQ\s*互联', caseSensitive: false);
final _qqConsentAction = RegExp(r'授权并登录|授权登录|同意授权|确认授权|继续授权');
final _qqConsentFailure = RegExp(
  r'\b(?:access_denied|invalid_request|invalid_client|server_error)\b|已拒绝授权|授权已被拒绝|授权已取消|授权失败|登录失败',
  caseSensitive: false,
);

void _checkQqConsentPage(QrResponse response, String state) {
  final contentType = response.headers['content-type']?.singleOrNull
      ?.split(';')
      .first
      .trim()
      .toLowerCase();
  final html =
      contentType == 'text/html' || contentType == 'application/xhtml+xml';
  if (html && !response.headers.containsKey('location')) {
    final body = _smallText(
      response,
      128 * 1024,
    ).replaceAll(_qqConsentMarkup, '');
    if (_qqConsentFailure.hasMatch(body)) throw _qqAuthorizationDenied;
    if (_qqConsentBrand.hasMatch(body)) {
      for (final form in _qqConsentForms.allMatches(body)) {
        final action = _htmlAttribute(form[1]!, 'action');
        final elements = form[2]!;
        if ((action == _authorizePath ||
                action == '$_graphOrigin$_authorizePath') &&
            _htmlAttribute(form[1]!, 'method')?.toLowerCase() == 'post' &&
            (_qqConsentButtons
                    .allMatches(elements)
                    .any((button) => _qqConsentAction.hasMatch(button[1]!)) ||
                _qqConsentInputs
                    .allMatches(elements)
                    .any(
                      (input) =>
                          _htmlAttribute(input[1]!, 'type')?.toLowerCase() ==
                              'submit' &&
                          _qqConsentAction.hasMatch(
                            _htmlAttribute(input[1]!, 'value') ?? '',
                          ),
                    ))) {
          _checkQqConsentInputs(elements, state);
          return;
        }
      }
    }
  }
  final result = html ? '返回了授权页面' : '未返回授权跳转';
  throw AccountException(
    AccountErrorCode.invalidResponse,
    'QQ 互联$result（HTTP 200），无法验证本次授权，请重新扫码。',
  );
}

void _checkQqConsentInputs(String form, String state) {
  final seen = <String>{};
  for (final input in _qqConsentInputs.allMatches(form)) {
    final name = _htmlAttribute(input[1]!, 'name')?.toLowerCase();
    if (name == null) continue;
    final value = _htmlAttribute(input[1]!, 'value') ?? '';
    if (!const {
      'state',
      'client_id',
      'redirect_uri',
      'scope',
      'response_type',
    }.contains(name)) {
      if (_qqCallbackControlFields.contains(_qqControlName(name))) {
        throw _QqCallbackRejection.controlField.error;
      }
      continue;
    }
    if (!seen.add(name)) throw _ambiguousQqCallback;
    if (name == 'state' && value != state) throw _qqStateMismatch;
    final allowed = switch (name) {
      'client_id' => value == _qqApp,
      'redirect_uri' => _isQqConsentReturnUrl(value.replaceAll('&amp;', '&')),
      'scope' => value == _qqScope,
      'response_type' => value == 'code',
      _ => true,
    };
    if (!allowed) throw _QqCallbackRejection.controlField.error;
  }
}

String _qqControlName(String key) =>
    key.split('[').first.toLowerCase().replaceAll(_qqControlNameSeparators, '');

final _htmlAttributes = RegExp(
  r'''\s+([-\w:]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>]+)))?''',
);

String? _htmlAttribute(String tag, String name) {
  final matches = _htmlAttributes
      .allMatches(tag)
      .where((attribute) => attribute[1]!.toLowerCase() == name);
  if (matches.length > 1) throw _ambiguousQqCallback;
  final match = matches.singleOrNull;
  return match?[2] ?? match?[3] ?? match?[4];
}

String _readQqAuthorizationCode(String location, String state) {
  final parts = _qqCallbackUrl.firstMatch(location);
  final authority = parts?[1]?.toLowerCase() ?? '';
  final path = parts?[2] ?? '';
  final rawQuery = parts?[3] ?? '';
  final rawFragment = parts?[4] ?? '';
  // Location is a singleton. Only the simple QQ scope list may contain a
  // literal comma, so an appended URL or path still fails this check.
  if (location.contains(',') &&
      (parts == null ||
          authority.contains(',') ||
          path.contains(',') ||
          [...rawQuery.split('&'), ...rawFragment.split('&')].any(
            (field) => field.contains(',') && !_qqCommaScope.hasMatch(field),
          ))) {
    throw _QqCallbackRejection.multipleLocations.error;
  }
  if (_unsafeUrl.hasMatch(location)) throw _QqCallbackRejection.encoding.error;
  if (authority != _musicSite && authority != '$_musicSite:443') {
    throw _QqCallbackRejection.origin.error;
  }

  final Map<String, String> query;
  final Map<String, String> fragment;
  try {
    if (!_matchesQqPath(path, _callbackPath)) {
      throw _QqCallbackRejection.path.error;
    }
    query = _readQqCallbackFields(rawQuery);
    final fragmentFields = rawFragment.replaceFirst(_qqTrailingSeparators, '');
    fragment = switch (fragmentFields) {
      '' || '_' || '_=_' => const {},
      '/' when rawFragment == '/' => const {},
      _ => _readQqCallbackFields(fragmentFields, fragment: true),
    };
  } on FormatException {
    throw _QqCallbackRejection.encoding.error;
  }
  // QQ's redirect page reads both carriers. Keep the authorization result
  // together and reject duplicate fields even when one is percent-encoded.
  final resultInFragment = fragment.keys.any(_qqResponseFields.contains);
  if (fragment.keys.any(query.containsKey) ||
      (resultInFragment && query.keys.any(_qqResponseFields.contains))) {
    throw _ambiguousQqCallback;
  }
  final result = resultInFragment ? fragment : query;
  if (result['state'] != state) throw _qqStateMismatch;
  final error = result['error'];
  if (result.containsKey('error')) {
    if (result.containsKey('code')) throw _ambiguousQqCallback;
    if (error != 'login_required') throw _qqAuthorizationDenied;
  } else if (result.containsKey('error_description') ||
      result.containsKey('error_uri')) {
    throw _ambiguousQqCallback;
  }
  for (final MapEntry(:key, :value) in {...query, ...fragment}.entries) {
    if (_qqResponseFields.contains(key)) continue;
    switch (key) {
      case 'login_type':
        if (value != '1') throw _QqCallbackRejection.loginMethod.error;
      case 'surl':
        if (!_qqReturnSite.hasMatch(value) &&
            value.toLowerCase() != _encodedQqReturnSite) {
          throw _QqCallbackRejection.returnSite.error;
        }
      default:
        if (_qqCallbackControlFields.contains(_qqControlName(key))) {
          throw _QqCallbackRejection.controlField.error;
        }
    }
  }
  if (error == 'login_required') throw _qqLoginRequired;
  final code = result['code'];
  if (code == null || !_qqOauthCode.hasMatch(code)) {
    throw const AccountException(
      AccountErrorCode.invalidResponse,
      'QQ 互联回调缺少有效的授权码，请重新扫码并在手机 QQ 确认授权。',
    );
  }
  return code;
}

Map<String, String> _readQqCallbackFields(String raw, {bool fragment = false}) {
  final fields = <String, String>{};
  for (final field in raw.split('&')) {
    if (field.isEmpty) continue;
    final separator = field.indexOf('=');
    if (fragment && (separator < 1 || field.contains('#'))) {
      throw _QqCallbackRejection.fragment.error;
    }
    final key = Uri.decodeQueryComponent(
      separator < 0 ? field : field.substring(0, separator),
    );
    if (key.isEmpty) throw _QqCallbackRejection.encoding.error;
    if (fragment && key.startsWith('/')) {
      throw _QqCallbackRejection.fragment.error;
    }
    if (fields.containsKey(key)) throw _ambiguousQqCallback;
    fields[key] = separator < 0
        ? ''
        : Uri.decodeQueryComponent(field.substring(separator + 1));
  }
  return fields;
}

// A combined header can also contain a comma inside an Expires date.
final _combinedCookie = RegExp(r',(?=\s*[^;,=\s]+=)');

// Track path separately so a rotation or deletion on one route cannot
// replace a cookie scoped to another route. Only Graph receives these values.
final class _QqGraphCookies {
  final _values = <(String, String), Cookie>{};

  void update(QrResponse response, {bool fromGraph = false}) {
    final now = DateTime.now();
    for (final header in response.headers['set-cookie'] ?? const <String>[]) {
      for (final entry in header.split(_combinedCookie)) {
        final Cookie cookie;
        try {
          cookie = Cookie.fromSetCookieValue(entry);
        } on FormatException {
          continue;
        } on HttpException {
          continue;
        }
        final domain = cookie.domain?.toLowerCase();
        if (!_graphCookieNames.contains(cookie.name) ||
            (domain != _graph &&
                domain != '.$_graph' &&
                !(fromGraph && domain == null))) {
          continue;
        }
        final path = cookie.path ?? (fromGraph ? '/oauth2.0' : '/');
        if (!const {
          '/',
          '/oauth2.0',
          '/oauth2.0/',
          ..._qqConsentPaths,
        }.contains(path)) {
          continue;
        }
        final key = (cookie.name, path);
        final maxAge = cookie.maxAge;
        final expired = maxAge != null
            ? maxAge <= 0
            : cookie.expires?.isAfter(now) == false;
        if (expired || !_cookieValue.hasMatch(cookie.value)) {
          _values.remove(key);
        } else {
          _values[key] = cookie;
        }
      }
    }
  }

  Iterable<MapEntry<(String, String), Cookie>> _forPath(String path) {
    final selected = _values.entries.where((entry) {
      final scope = entry.key.$2;
      return path == scope ||
          path.startsWith(scope.endsWith('/') ? scope : '$scope/');
    }).toList();
    selected.sort(
      (first, second) => second.key.$2.length.compareTo(first.key.$2.length),
    );
    return selected;
  }

  String? valueFor(String name, String path) =>
      _forPath(path)
          .where((entry) => entry.key.$1 == name)
          .firstOrNull
          ?.value
          .value;

  String headerFor(String path) =>
      _forPath(path)
          .map((entry) => '${entry.key.$1}=${entry.value.value}')
          .join('; ');

  List<Map<String, Object>> get nativeValues => [
    for (final entry in _values.entries)
      {
        'name': entry.key.$1,
        'path': entry.key.$2,
        'value': entry.value.value,
        'httpOnly': entry.key.$1 != 'p_skey' || entry.value.httpOnly,
      },
  ];
}

Future<T> _atQqStage<T>(String stage, Future<T> Function() action) async {
  try {
    return await action();
  } on FormatException {
    throw AccountException(
      AccountErrorCode.invalidResponse,
      '$stage失败。${invalidAccountResponse.message}',
    );
  } on AccountException catch (error) {
    if (error.code == AccountErrorCode.cancelled) rethrow;
    throw AccountException(
      error.code,
      '$stage失败。${error.message}',
      retryAfter: error.retryAfter,
    );
  }
}

String _cookies(Map<String, String> values) =>
    values.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');

int _hash33(String value, int hash) {
  for (final character in value.codeUnits) {
    hash = (hash * 33 + character) & 0x7fffffff;
  }
  return hash;
}

String _randomState() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String _randomUuid() {
  final hex = _randomState();
  final variant = (8 | (int.parse(hex[16], radix: 16) & 3)).toRadixString(16);
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-4${hex.substring(13, 16)}'
      '-$variant${hex.substring(17, 20)}-${hex.substring(20)}';
}
