import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qq_consent.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _oauthCode = '00112233445566778899AABBCCDDEEFF';
const _qqCallback = 'https://y.qq.com/portal/wx_redirect.html';
const _doubleEncodedQqReturnSite = 'https%253A%252F%252Fy.qq.com%252F';
const _qqConsentRequiredMessage = 'QQ 互联仍需授权（Q02），当前应用无法在本次扫码中继续授权。';
const _confirmedQq = 'https://ssl.ptlogin2.graph.qq.com/check_sig';
const _fixtureId = '12345';
const _fixtureKey = 'offline-music-key';
const _fixtureOwner = 'offline-encrypted-uin';
final _credential = jsonEncode({
  'v': 1,
  'id': _fixtureId,
  'key': _fixtureKey,
  'type': 2,
  'encryptedUin': _fixtureOwner,
  'expiresAt': null,
});
final _image = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9xkAAAAASUVORK5CYII=',
);

void main() {
  test('phone QQ requests an official image and parses waiting, scanned and expiry', () async {
    var lastAction = 0;
    final fixture = _Fixture([
      _show,
      for (final status in ['66', '67', '66', '65'])
        (request) {
          final response = _poll(status)(request);
          final action = request.uri.queryParameters['action']!.split('-');
          expect(action.take(2), ['0', '0']);
          final timestamp = int.parse(action.last);
          expect(timestamp, greaterThan(lastAction));
          lastAction = timestamp;
          return response;
        },
    ]);
    final op = AccountOperation();
    final challenge = await fixture.provider.start('qq', op);
    expect(challenge.image, _image);
    expect(challenge.data, isNull);
    expect(challenge.ttl, const Duration(seconds: 120));
    for (final phase in [
      QrPhase.waiting,
      QrPhase.scanned,
      QrPhase.scanned,
      QrPhase.expired,
      QrPhase.expired,
    ]) {
      final poll = await fixture.provider.poll(challenge, op);
      expect(poll.phase, phase);
      expect(poll.credential, isNull);
    }
    fixture.done();
  });

  test('phone refusal terminates the challenge without exchange', () async {
    final fixture = _Fixture([_show, _poll('68')]);
    final op = AccountOperation();
    final challenge = await fixture.provider.start('qq', op);
    expect(
      (await fixture.provider.poll(challenge, op)).phase,
      QrPhase.cancelled,
    );
    expect(
      (await fixture.provider.poll(challenge, op)).phase,
      QrPhase.cancelled,
    );
    fixture.done();
  });

  test(
    'WeChat uses its official image, status cursor and web exchange',
    () async {
      const wechatId = '8765432109876543210';
      final fixture = _Fixture([
        _wechatPage,
        _wechatImage,
        _wechatStatus(408),
        _wechatStatus(404),
        _wechatStatus(408, last: '404'),
        _wechatStatus(405, last: '404', code: _oauthCode),
        (request) {
          final body = jsonDecode(utf8.decode(request.body!)) as Map;
          expect(body['comm']['tmeLoginType'], '1');
          expect(request.headers.containsKey('cookie'), isFalse);
          return _musicu(
            request,
            'Login',
            {'musicid': 0, 'str_musicid': wechatId, 'musickey': _fixtureKey},
            slot: 'req',
            params: {'strAppid': 'wx48db31d50e334801', 'code': _oauthCode},
          );
        },
        (request) {
          final body = jsonDecode(utf8.decode(request.body!)) as Map;
          expect(body['req_0']['method'], 'GetLoginUserInfo');
          expect(body['comm']['uin'], wechatId);
          expect(request.headers['cookie'], contains('qqmusic_uin=$wechatId'));
          return _text(
            jsonEncode({
              'code': 0,
              'req_0': {
                'code': 0,
                'data': {
                  'errMsg': 'OK',
                  'info': {
                    'nick': '',
                    'logo': 'https://pic6.y.qq.com/offline-avatar',
                    'str_musicid': wechatId,
                    'musicid': 0,
                  },
                },
              },
            }),
          );
        },
      ]);
      final op = AccountOperation();
      final challenge = await fixture.provider.start('wechat', op);
      expect(challenge.image, _image);
      for (final phase in [QrPhase.waiting, QrPhase.scanned, QrPhase.scanned]) {
        final result = await fixture.provider.poll(challenge, op);
        expect(result.phase, phase);
        expect(result.credential, isNull);
      }
      final result = await fixture.provider.poll(challenge, op);
      expect(result.phase, QrPhase.confirmed);
      final profile = await fixture.provider.profile(result.credential!, op);
      expect(profile.id, wechatId);
      expect(profile.name, wechatId);
      fixture.done();
    },
  );

  test(
    'WeChat refusal and expiry terminate before credential exchange',
    () async {
      for (final (status, phase) in [
        (402, QrPhase.expired),
        (403, QrPhase.cancelled),
      ]) {
        final fixture = _Fixture([
          _wechatPage,
          _wechatImage,
          _wechatStatus(status),
        ]);
        final op = AccountOperation();
        final challenge = await fixture.provider.start('wechat', op);
        final result = await fixture.provider.poll(challenge, op);
        expect(result.phase, phase);
        expect(result.credential, isNull);
        fixture.done();
      }
    },
  );

  test(
    'WeChat 405 without a code consumes the confirmation with a clear error',
    () async {
      for (final script in [
        'window.wx_errcode=405;',
        "window.wx_errcode=405;window.wx_code='';",
        "window.wx_errcode=405;window.wx_code='invalid code';",
      ]) {
        final fixture = _Fixture([
          _wechatPage,
          _wechatImage,
          (_) => _text(script),
        ]);
        final op = AccountOperation();
        var verifying = 0;
        listenForQrVerifying(op, () => verifying++);
        final challenge = await fixture.provider.start('wechat', op);
        await expectLater(
          fixture.provider.poll(challenge, op),
          throwsA(
            _errorMessage(AccountErrorCode.invalidResponse, '微信确认响应缺少有效的授权码'),
          ),
        );
        final retried = await fixture.provider.poll(challenge, op);
        expect(retried.phase, QrPhase.failed);
        expect(retried.message, contains('微信确认响应缺少有效的授权码'));
        expect(verifying, 1);
        fixture.done();
      }
    },
  );

  test('confirmation exchanges only on official hosts and verifies the signed-in profile separately', () async {
    const code = '00112233445566778899AaBbCcDdEeFf';
    var verifying = 0;
    final fixture = _Fixture([
      _show,
      _poll(
        '0',
        r'https://ssl.ptlogin2.graph.qq.com/check_sig?uin=10001\x26service=ptqrlogin\u0026ptsigx=offline',
      ),
      (request) {
        expect(verifying, 1);
        expect(request.uri.queryParameters, {
          'uin': '10001',
          'service': 'ptqrlogin',
          'ptsigx': 'offline',
        });
        return _signature(request, combined: true);
      },
      _jump,
      _authorize(
        status: 303,
        cookie: 'p_skey=offline-skey; p_uin=offline-uin',
        locations: (state) => [
          '$_qqCallback?login_type=1&surl=$_doubleEncodedQqReturnSite'
              '&code=$code&state=$state#_=_',
        ],
      ),
      (request) {
        expect(request.headers.containsKey('cookie'), isFalse);
        final body = jsonDecode(utf8.decode(request.body!)) as Map;
        expect(body['comm']['tmeLoginType'], '2');
        return _musicu(
          request,
          'QQLogin',
          {
            'musicid': int.parse(_fixtureId),
            'musickey': _fixtureKey,
            'encryptUin': _fixtureOwner,
            'refresh_token': 'discarded-fixture-secret',
          },
          slot: 'req',
          params: {'code': code},
        );
      },
      (request) => _musicu(request, 'GetLoginUserInfo', {
        'errMsg': 'OK',
        'identify': <String, Object>{},
        'info': {'nick': '示例账号'},
        'celebrityInfo': <String, Object>{},
      }, params: {}),
    ]);
    final op = AccountOperation();
    listenForQrVerifying(op, () => verifying++);
    final challenge = await fixture.provider.start('qq', op);
    final confirmation = await fixture.provider.poll(challenge, op);
    expect(confirmation.phase, QrPhase.confirmed);
    expect(confirmation.credential, _credential);
    final profile = await fixture.provider.profile(
      confirmation.credential!,
      op,
    );
    expect(profile.id, _fixtureId);
    expect(profile.name, '示例账号');
    expect((await fixture.provider.poll(challenge, op)).credential, isNull);
    expect(verifying, 1);
    fixture.done();
  });

  test('a confirmation request failure preserves its stage and does not poll again', () async {
    final fixture = _Fixture([
      _show,
      _poll('0', 'https://ssl.ptlogin2.graph.qq.com/check_sig'),
      (_) => throw const AccountException(AccountErrorCode.timeout, '连接超时'),
    ]);
    final op = AccountOperation();
    final challenge = await fixture.provider.start('qq', op);
    await expectLater(
      fixture.provider.poll(challenge, op),
      throwsA(_errorMessage(AccountErrorCode.timeout, '建立手机 QQ 授权会话失败。连接超时')),
    );
    final retried = await fixture.provider.poll(challenge, op);
    expect(retried.phase, QrPhase.failed);
    expect(retried.message, '建立手机 QQ 授权会话失败。连接超时');
    expect(retried.credential, isNull);
    fixture.done();
  });

  test('rejects executable callback payloads and cross-origin authorization redirects', () async {
    for (final reply in [
      _text("ptuiCB('66','0','','0','offline',''); other()"),
      _ptReply('0', 'https://not-qq.example/check_sig'),
      _ptReply('0', 'http://ssl.ptlogin2.graph.qq.com/check_sig'),
      _ptReply('0', 'https://user@ssl.ptlogin2.graph.qq.com/check_sig'),
      _ptReply(
        '0',
        r'https://ssl.ptlogin2.graph.qq.com\x5c@not-qq.example/check_sig',
      ),
    ]) {
      final fixture = _Fixture([_show, (_) => reply]);
      final op = AccountOperation();
      final challenge = await fixture.provider.start('qq', op);
      await expectLater(
        fixture.provider.poll(challenge, op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      fixture.done();
    }
  });

  group('QQ OAuth callback', () {
    for (final (name, buildLocation) in <(String, String Function(String))>[
      (
        'literal nested URL and a trailing query separator',
        (state) =>
            '$_qqCallback?login_type=1&surl=https://y.qq.com/'
            '&code=$_oauthCode&state=$state&',
      ),
      (
        'default HTTPS port, encoded path and code, and empty fragment',
        (state) =>
            'https://Y.QQ.COM:443/portal/%77x_redirect%2ehtml'
            '?login_type=%31&surl=https%3a%2f%2fy.qq.com%2f'
            '&state=$state&code=%30${_oauthCode.substring(1)}#',
      ),
      (
        'query response with the underscore marker',
        (state) => '$_qqCallback?code=$_oauthCode&state=$state#_',
      ),
      (
        'query response with the underscore-equals marker',
        (state) =>
            '$_qqCallback?login_type=1&code=$_oauthCode&state=$state#_=_',
      ),
      (
        'the double-encoded return URL with the underscore-equals marker',
        (state) =>
            '$_qqCallback?login_type=1&surl=$_doubleEncodedQqReturnSite'
            '&code=$_oauthCode&state=$state#_=_',
      ),
      (
        'the double-encoded return URL with lowercase escapes in the fragment',
        (state) =>
            '$_qqCallback?login_type=1#surl=https%253a%252f%252fy.qq.com%252f'
            '&code=$_oauthCode&state=$state',
      ),
      (
        'query response with the root fragment marker',
        (state) => '$_qqCallback?code=$_oauthCode&state=$state#/',
      ),
      (
        'authorization result entirely in the fragment',
        (state) =>
            '$_qqCallback?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F'
            '#code=$_oauthCode&state=$state',
      ),
      (
        'browser callback metadata and literal comma-separated scopes',
        (state) =>
            '$_qqCallback?login_type=1&surl=HTTPS://Y.QQ.COM:443'
            '&use_customer_cb=1&auth_time=1234&from=web'
            '&code=$_oauthCode&state=$state&scope=get_user_info,get_app_friends&&',
      ),
      (
        'fragment result with harmless fields in both carriers',
        (state) =>
            '$_qqCallback?tracking.id=callback-private&login_type=1'
            '#surl=https%3A%2F%2Fy.qq.com&code=$_oauthCode&state=$state'
            '&scope=get_user_info,get_app_friends&use_customer_cb=1&',
      ),
      (
        'query result with fragment metadata and an encoded comma',
        (state) =>
            '$_qqCallback?code=$_oauthCode&state=$state'
            '&extension%5Btrack%5D=callback-private%2Cextra#use_customer_cb=1&',
      ),
    ]) {
      test('exchanges one validated code with $name', () async {
        final fixture = _Fixture([
          _show,
          _poll('0', _confirmedQq),
          _signature,
          _jump,
          _authorize(locations: (state) => [buildLocation(state)]),
          (request) => _musicu(
            request,
            'QQLogin',
            {
              'musicid': _fixtureId,
              'musickey': _fixtureKey,
              'encryptUin': _fixtureOwner,
            },
            slot: 'req',
            params: {'code': _oauthCode},
          ),
        ]);
        final op = AccountOperation();
        final challenge = await fixture.provider.start('qq', op);
        final confirmed = await fixture.provider.poll(challenge, op);
        expect(confirmed.phase, QrPhase.confirmed);
        expect(confirmed.credential, _credential);
        expect((await fixture.provider.poll(challenge, op)).credential, isNull);
        fixture.done();
      });
    }

    for (final (name, target) in [
      ('cleartext', 'http://y.qq.com/portal/wx_redirect.html'),
      (
        'another host',
        'https://callback-private.example/portal/wx_redirect.html',
      ),
      (
        'suffix host',
        'https://y.qq.com.callback-private.example/portal/wx_redirect.html',
      ),
      (
        'host encoded in the authority',
        'https://%79.qq.com/portal/wx_redirect.html',
      ),
      ('non-default port', 'https://y.qq.com:444/portal/wx_redirect.html'),
      ('userinfo', 'https://callback-private@y.qq.com/portal/wx_redirect.html'),
      ('empty userinfo', 'https://@y.qq.com/portal/wx_redirect.html'),
      ('relative reference', '//y.qq.com/portal/wx_redirect.html'),
      ('another path', 'https://y.qq.com/portal/wx_redirect.html/'),
      ('dot segment', 'https://y.qq.com/portal/../portal/wx_redirect.html'),
      ('encoded dot segment', 'https://y.qq.com/portal/%2e/wx_redirect.html'),
      ('encoded path separator', 'https://y.qq.com/portal%2fwx_redirect.html'),
      ('backslash in the path', r'https://y.qq.com/portal\wx_redirect.html'),
      ('raw whitespace', '$_qqCallback\t'),
      ('invalid percent escape', 'https://y.qq.com/portal/wx%_redirect.html'),
    ]) {
      test(
        'rejects $name',
        () => _expectQqAuthorizationFailure(
          _authorize(
            locations: (state) => ['$target?code=$_oauthCode&state=$state'],
          ),
          '跳转地址未通过安全校验',
        ),
      );
    }

    for (final (name, suffix, message) in [
      ('unknown fragment', '#unexpected', '跳转地址未通过安全校验'),
      ('state in both carriers', '#state=other', '重复或冲突'),
      ('code in both carriers', '#code=$_oauthCode', '重复或冲突'),
      ('duplicate encoded code key', '&%63ode=$_oauthCode', '重复或冲突'),
      ('duplicate state', '&state=other', '重复或冲突'),
      ('code alongside error', '&error=access_denied', '重复或冲突'),
      ('detail alongside code', '&error_description=callback-private', '重复或冲突'),
      ('wrong login method', '&login_type=2', '跳转地址未通过安全校验'),
      (
        'external return URL',
        '&surl=https%3A%2F%2Fcallback-private.example%2F',
        '跳转地址未通过安全校验',
      ),
      (
        'double-encoded external return URL',
        '&surl=https%253A%252F%252Fcallback-private.example%252F',
        'Q06 · 返回站点不符',
      ),
      (
        'double-encoded return URL without the submitted slash',
        '&surl=https%253A%252F%252Fy.qq.com',
        'Q06 · 返回站点不符',
      ),
      (
        'double-encoded return URL with another path',
        '&surl=https%253A%252F%252Fy.qq.com%252Fcallback-private',
        'Q06 · 返回站点不符',
      ),
      (
        'double-encoded return URL with a query',
        '&surl=https%253A%252F%252Fy.qq.com%252F%253F',
        'Q06 · 返回站点不符',
      ),
      (
        'double-encoded return URL with userinfo',
        '&surl=https%253A%252F%252Fcallback-private%2540y.qq.com%252F',
        'Q06 · 返回站点不符',
      ),
      (
        'partially double-encoded return URL',
        '&surl=https%253A%252F/y.qq.com%252F',
        'Q06 · 返回站点不符',
      ),
      (
        'triple-encoded return URL',
        '&surl=https%25253A%25252F%25252Fy.qq.com%25252F',
        'Q06 · 返回站点不符',
      ),
      (
        'duplicate return URL across carriers',
        '&surl=$_doubleEncodedQqReturnSite#surl=https://y.qq.com/',
        '重复或冲突',
      ),
      (
        'unexpected redirect parameter',
        '&next=https%3A%2F%2Fcallback-private.example',
        '跳转地址未通过安全校验',
      ),
      ('invalid UTF-8', '&%FF=callback-private', '参数编码无效'),
      ('duplicate metadata', '&from=web&from=desktop', '重复或冲突'),
      ('duplicate metadata across carriers', '&from=web#from=desktop', '重复或冲突'),
      (
        'duplicate login method across carriers',
        '&login_type=1#login_type=1',
        '重复或冲突',
      ),
      ('another login method in the fragment', '#login_type=2', 'Q07 · 登录方式不符'),
      (
        'a return URL with a query',
        '&surl=https://y.qq.com/%3F',
        'Q06 · 返回站点不符',
      ),
      ('return URL with userinfo', '&surl=https://@y.qq.com/', 'Q06 · 返回站点不符'),
      (
        'return URL with a non-default port',
        '&surl=https://y.qq.com:444/',
        'Q06 · 返回站点不符',
      ),
      (
        'return URL with an escaped slash',
        '&surl=https://y.qq.com/%252F',
        'Q06 · 返回站点不符',
      ),
      (
        'another return URL in the fragment',
        '#surl=https://callback-private.example/',
        'Q06 · 返回站点不符',
      ),
      (
        'token result in the query',
        '&access_token=callback-private',
        'Q09 · 回调含异常控制参数',
      ),
      (
        'token result in the fragment',
        '#id_token=callback-private',
        'Q09 · 回调含异常控制参数',
      ),
      (
        'bracketed token result',
        '&access_token%5B%5D=callback-private',
        'Q09 · 回调含异常控制参数',
      ),
      (
        'encoded redirect alias',
        '#redirect%55rl=https://callback-private.example/',
        'Q09 · 回调含异常控制参数',
      ),
      (
        'nested fragment marker',
        '#from=web#use_customer_cb=1',
        'Q08 · 回调片段格式不符',
      ),
      ('a fragment route', '#/callback-private=1', 'Q08 · 回调片段格式不符'),
      ('an encoded fragment route', '#%2fcallback-private=1', 'Q08 · 回调片段格式不符'),
      ('the root marker with fields', '#/&from=web', 'Q08 · 回调片段格式不符'),
    ]) {
      test(
        'rejects $name',
        () => _expectQqAuthorizationFailure(
          _authorize(
            locations: (state) => [
              '$_qqCallback?code=$_oauthCode&state=$state$suffix',
            ],
          ),
          message,
        ),
      );
    }

    for (final path in [
      '/oauth2.0/show',
      '/oauth2.0/authorize',
      '/oauth2.0/login_jump',
    ]) {
      test('an older host classifies $path as requiring consent', () async {
        await _expectQqAuthorizationFailure(
          _authorize(
            locations: (state) => ['https://graph.qq.com$path?state=$state'],
          ),
          _qqConsentRequiredMessage,
          retryWithQr: false,
        );
      });

      for (final (name, target) in [
        ('HTTP', 'http://graph.qq.com$path'),
        ('relative URL', '//graph.qq.com$path'),
        (
          'lookalike host',
          'https://graph.qq.com.callback-private.example$path',
        ),
        ('userinfo', 'https://callback-private@graph.qq.com$path'),
        ('non-default port', 'https://graph.qq.com:444$path'),
        ('trailing slash', 'https://graph.qq.com$path/'),
      ]) {
        test('rejects $path with $name as Q03', () async {
          await _expectQqAuthorizationFailure(
            _authorize(
              locations: (state) => ['$target?code=$_oauthCode&state=$state'],
            ),
            '跳转地址未通过安全校验（Q03 · 跳转站点不符）',
          );
        });
      }
    }

    for (final (target, classification) in [
      ('https://graph.qq.com/oauth2.0/token', 'Q03 · 跳转站点不符'),
      ('https://y.qq.com', 'Q04 · 回调路径不符'),
      ('https://y.qq.com/portal/%FF', 'Q05 · 授权回调的参数编码无效'),
    ]) {
      test('classifies the redirect destination as $classification', () async {
        await _expectQqAuthorizationFailure(
          _authorize(
            locations: (state) => ['$target?code=$_oauthCode&state=$state'],
          ),
          '跳转地址未通过安全校验（$classification）',
        );
      });
    }

    test(
      'rejects OAuth fields split between the query and fragment',
      () => _expectQqAuthorizationFailure(
        _authorize(
          locations: (state) => ['$_qqCallback?state=$state#code=$_oauthCode'],
        ),
        '重复或冲突',
      ),
    );

    test(
      'rejects a successful callback with the wrong state',
      () => _expectQqAuthorizationFailure(
        _authorize(
          locations: (_) => [
            '$_qqCallback?surl=$_doubleEncodedQqReturnSite'
                '&code=$_oauthCode&state=callback-private#_=_',
          ],
        ),
        '授权回调与当前扫码会话不匹配',
      ),
    );

    test(
      'rejects a successful callback without state',
      () => _expectQqAuthorizationFailure(
        _authorize(locations: (_) => ['$_qqCallback#code=$_oauthCode']),
        '授权回调与当前扫码会话不匹配',
      ),
    );

    test(
      'rejects a callback without an authorization code',
      () => _expectQqAuthorizationFailure(
        _authorize(locations: (state) => ['$_qqCallback?state=$state#_=_']),
        '缺少有效的授权码',
      ),
    );

    test(
      'rejects a code with encoded whitespace',
      () => _expectQqAuthorizationFailure(
        _authorize(
          locations: (state) => [
            '$_qqCallback?state=$state&code=$_oauthCode%0A',
          ],
        ),
        '缺少有效的授权码',
      ),
    );

    test(
      'does not apply the extra return-site decoding to the authorization code',
      () => _expectQqAuthorizationFailure(
        _authorize(
          locations: (state) => [
            '$_qqCallback?surl=$_doubleEncodedQqReturnSite'
                '&code=%2530${_oauthCode.substring(1)}&state=$state#_=_',
          ],
        ),
        '缺少有效的授权码',
      ),
    );

    test(
      'QQ denial is reported without exposing upstream values',
      () => _expectQqAuthorizationFailure(
        _authorize(
          locations: (state) => [
            '$_qqCallback?error=access_denied&error_description=callback-private&state=$state',
          ],
        ),
        'QQ 互联未授予登录权限',
        code: AccountErrorCode.forbidden,
      ),
    );

    test(
      'denial takes precedence over extra fields in a current fragment result',
      () => _expectQqAuthorizationFailure(
        _authorize(
          locations: (state) => [
            '$_qqCallback?use_customer_cb=1'
                '#error=temporarily_unavailable&state=$state&from=web'
                '&error_uri=https://callback-private.example/&surl=invalid',
          ],
        ),
        'QQ 互联未授予登录权限',
        code: AccountErrorCode.forbidden,
      ),
    );

    test('rejects a replayed callback in a new scan', () async {
      late String firstState;
      final fixture = _Fixture([
        _show,
        _poll('0', _confirmedQq),
        _signature,
        _jump,
        _authorize(
          locations: (state) {
            firstState = state;
            return ['$_qqCallback?code=$_oauthCode&state=$state'];
          },
        ),
        (request) => _musicu(request, 'QQLogin', {
          'musicid': _fixtureId,
          'musickey': _fixtureKey,
        }, slot: 'req'),
        _show,
        _poll('0', _confirmedQq),
        _signature,
        _jump,
        _authorize(
          locations: (state) {
            expect(state, isNot(firstState));
            return ['$_qqCallback?code=$_oauthCode&state=$firstState'];
          },
        ),
      ]);
      final firstOp = AccountOperation();
      final first = await fixture.provider.start('qq', firstOp);
      expect(
        (await fixture.provider.poll(first, firstOp)).phase,
        QrPhase.confirmed,
      );
      final secondOp = AccountOperation();
      final second = await fixture.provider.start('qq', secondOp);
      await expectLater(
        fixture.provider.poll(second, secondOp),
        throwsA(
          _errorMessage(AccountErrorCode.invalidResponse, '授权回调与当前扫码会话不匹配'),
        ),
      );
      fixture.done();
    });
  });

  test('a platform device limit stops the exchange without fallback', () async {
    final fixture = _Fixture([
      _show,
      _poll('0', 'https://ssl.ptlogin2.graph.qq.com/check_sig'),
      _signature,
      _jump,
      _authorize(),
      (request) => _musicu(request, 'QQLogin', {'code': 20279}, slot: 'req'),
    ]);
    final op = AccountOperation();
    final challenge = await fixture.provider.start('qq', op);
    await expectLater(
      fixture.provider.poll(challenge, op),
      throwsA(_errorMessage(AccountErrorCode.forbidden, '登录设备达到平台限制')),
    );
    expect((await fixture.provider.poll(challenge, op)).phase, QrPhase.failed);
    fixture.done();
  });

  test(
    'expired or wrong-domain graph cookies cannot start OAuth authorization',
    () async {
      for (final cookie in [
        'p_skey=offline-skey; Domain=.qq.com; Secure',
        'p_skey=offline-skey; Domain=.graph.qq.com; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Secure',
        'p_skey=offline-skey; Domain=.graph.qq.com; Path=/other; Secure',
      ]) {
        final fixture = _Fixture([
          _show,
          _poll('0', 'https://ssl.ptlogin2.graph.qq.com/check_sig'),
          (_) => QrResponse(
            302,
            const [],
            headers: {
              'location': ['https://graph.qq.com/oauth2.0/login_jump'],
              'set-cookie': [
                'p_uin=offline-uin; Domain=.graph.qq.com; Secure',
                cookie,
              ],
            },
          ),
          (request) {
            expect(request.uri.path, '/oauth2.0/login_jump');
            expect(request.headers['cookie'], 'p_uin=offline-uin');
            return const QrResponse(200, []);
          },
        ]);
        final op = AccountOperation();
        final challenge = await fixture.provider.start('qq', op);
        await expectLater(
          fixture.provider.poll(challenge, op),
          throwsA(
            _errorMessage(
              AccountErrorCode.invalidResponse,
              '缺少有效的 QQ 互联会话 Cookie',
            ),
          ),
        );
        fixture.done();
      }
    },
  );

  test('QQ reports the authorization HTTP result without retrying the confirmed code', () async {
    for (final (status, code, message) in [
      (403, AccountErrorCode.forbidden, '读取 QQ 互联授权结果失败'),
      (200, AccountErrorCode.invalidResponse, '未返回授权跳转（HTTP 200）'),
      (307, AccountErrorCode.invalidResponse, '意外的 HTTP 状态（307）'),
    ]) {
      final fixture = _Fixture([
        _show,
        _poll('0', 'https://ssl.ptlogin2.graph.qq.com/check_sig'),
        _signature,
        _jump,
        _authorize(status: status),
      ]);
      final op = AccountOperation();
      final challenge = await fixture.provider.start('qq', op);
      await expectLater(
        fixture.provider.poll(challenge, op),
        throwsA(_errorMessage(code, message)),
      );
      final retried = await fixture.provider.poll(challenge, op);
      expect(retried.phase, QrPhase.failed);
      expect(retried.message, contains(message));
      fixture.done();
    }
  });

  test(
    'the authorize POST never treats a 200 consent page as a callback',
    () => _expectQqAuthorizationFailure(
      _authorize(
        status: 200,
        contentType: 'text/html; charset=UTF-8',
        locations: (state) => ['$_qqCallback?code=$_oauthCode&state=$state'],
        body: '<a href="$_qqCallback?code=$_oauthCode">callback-private</a>',
      ),
      '返回了授权页面（HTTP 200）',
    ),
  );

  for (final page in ['redirect', 'HTML', 'login_required']) {
    test(
      'continues the same phone QQ session after a $page consent response',
      () async {
        late Map<String, String> submitted;
        late String officialPage;
        final progress = <bool>[];
        final fixture = _Fixture(
          [
            _show,
            _poll('0', _confirmedQq),
            _signature,
            (request) {
              _jump(request);
              return const QrResponse(
                200,
                [],
                headers: {
                  'set-cookie': [
                    'p_skey=offline-skey2; Path=/oauth2.0/authorize; Secure; HttpOnly',
                    'pt_oauth_token=; Max-Age=0; Domain=graph.qq.com; Path=/; Secure',
                    'pt_oauth_token=wrong-domain; Domain=.qq.com; Secure',
                  ],
                },
              );
            },
            (request) async {
              submitted = Uri.splitQueryString(utf8.decode(request.body!));
              final state = submitted['state']!;
              officialPage = Uri.https('graph.qq.com', '/oauth2.0/show', {
                'which': 'Login',
                'display': 'pc',
                for (final key in [
                  'client_id',
                  'response_type',
                  'scope',
                  'state',
                  'redirect_uri',
                ])
                  key: submitted[key]!,
              }).toString();
              final result = await _authorize(
                status: page == 'HTML' ? 200 : 302,
                cookie: 'p_skey=offline-skey2; p_uin=offline-uin; p_skey=offline-skey',
                gtk: '1257272579',
                locations: (_) => switch (page) {
                  'HTML' => [],
                  'login_required' => [
                    '$_qqCallback?state=$state&error=login_required',
                  ],
                  _ => [officialPage],
                },
                contentType: 'text/html; charset=UTF-8',
                body: _consentHtml(state),
              )(request);
              return QrResponse(
                result.status,
                result.bytes,
                headers: {
                  ...result.headers,
                  'set-cookie': [
                    'pt_oauth_token=offline-renewed; Path=/oauth2.0; Secure',
                    'qrsig=unrelated; Domain=graph.qq.com; Secure',
                  ],
                },
              );
            },
            (request) {
              expect(progress, [true, false]);
              expect(request.headers['cookie'], isNull);
              return _musicu(
                request,
                'QQLogin',
                {
                  'musicid': _fixtureId,
                  'musickey': _fixtureKey,
                  'encryptUin': _fixtureOwner,
                },
                slot: 'req',
                params: {'code': _oauthCode},
              );
            },
          ],
          consent: QqConsent(
            nativeCall: (method, args) async {
              expect(progress, [true]);
              expect(method, 'authorize');
              final state = submitted['state']!;
              expect(args, {
                'attempt': allOf(matches(r'^[0-9a-f]{32}$'), isNot(state)),
                'state': state,
                'ui': submitted['ui'],
                'page': page == 'redirect'
                    ? officialPage
                    : Uri.https('graph.qq.com', '/oauth2.0/authorize', {
                        for (final key in [
                          'response_type',
                          'client_id',
                          'redirect_uri',
                          'scope',
                          'state',
                        ])
                          key: submitted[key]!,
                      }).toString(),
                'cookies': [
                  {
                    'name': 'p_uin',
                    'value': 'offline-uin',
                    'path': '/',
                    'httpOnly': true,
                  },
                  {
                    'name': 'p_skey',
                    'value': 'offline-skey',
                    'path': '/',
                    'httpOnly': false,
                  },
                  {
                    'name': 'p_skey',
                    'value': 'offline-skey2',
                    'path': '/oauth2.0/authorize',
                    'httpOnly': true,
                  },
                  {
                    'name': 'pt_oauth_token',
                    'value': 'offline-renewed',
                    'path': '/oauth2.0',
                    'httpOnly': true,
                  },
                ],
              });
              return '$_qqCallback?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F'
                  '&code=$_oauthCode&state=$state';
            },
          ),
        );
        final op = AccountOperation();
        listenForQqConsent(op, progress.add);
        final challenge = await fixture.provider.start('qq', op);
        expect(
          (await fixture.provider.poll(challenge, op)).credential,
          _credential,
        );
        expect((await fixture.provider.poll(challenge, op)).credential, isNull);
        fixture.done();
      },
    );
  }

  test('untrusted or terminal authorization responses never open the native window', () async {
    for (final (authorize, code) in [
      (
        _authorize(
          locations: (state) => [
            'https://graph.qq.com/oauth2.0/show?state=$state#code=$_oauthCode',
          ],
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        _authorize(
          locations: (_) => ['https://graph.qq.com/oauth2.0/show?state=wrong'],
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        _authorize(
          locations: (state) => [
            'https://graph.qq.com/oauth2.0/show?state=$state&error=access_denied',
          ],
        ),
        AccountErrorCode.forbidden,
      ),
      (
        _authorize(
          locations: (state) => [
            'https://graph.qq.com/oauth2.0/show?state=$state&%73tate=$state',
          ],
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        _authorize(
          locations: (state) => [
            'https://graph.qq.com/oauth2.0/show?state=$state&redirect_uri=https%3A%2F%2Fexample.com',
          ],
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        _authorize(
          locations: (state) => [
            '$_qqCallback?state=$state&error=access_denied',
          ],
        ),
        AccountErrorCode.forbidden,
      ),
      (
        _authorize(
          locations: (state) => [
            '$_qqCallback?state=$state&error=login_required&surl=https%3A%2F%2Felsewhere.invalid',
          ],
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        _authorize(
          locations: (_) => ['$_qqCallback?state=wrong&error=login_required'],
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        _authorize(
          status: 200,
          contentType: 'text/html',
          body: '<h1>QQ 互联</h1>unknown',
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        _authorize(
          status: 200,
          contentType: 'text/html',
          body: _consentHtml('wrong'),
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        _authorize(
          status: 200,
          contentType: 'text/html',
          body: '<p>授权失败</p>${_consentHtml()}',
        ),
        AccountErrorCode.forbidden,
      ),
    ]) {
      final fixture = _Fixture(
        [_show, _poll('0', _confirmedQq), _signature, _jump, authorize],
        consent: QqConsent(
          nativeCall: (_, _) async => fail('unexpected consent'),
        ),
      );
      final op = AccountOperation();
      final challenge = await fixture.provider.start('qq', op);
      await expectLater(
        fixture.provider.poll(challenge, op),
        throwsA(_error(code)),
      );
      expect((await fixture.provider.poll(challenge, op)).credential, isNull);
      fixture.done();
    }
  });

  test('native authorization uses the same strict callback validation', () async {
    for (final (callback, code) in <(String Function(String), AccountErrorCode)>[
      (
        (state) =>
            '$_qqCallback?state=$state&code=$_oauthCode&code=$_oauthCode',
        AccountErrorCode.invalidResponse,
      ),
      (
        (state) => '$_qqCallback?state=previous&code=$_oauthCode',
        AccountErrorCode.invalidResponse,
      ),
      (
        (state) => '$_qqCallback?state=$state&error=access_denied',
        AccountErrorCode.forbidden,
      ),
      (
        (state) =>
            '$_qqCallback?state=$state&error_description=callback-private&code=$_oauthCode',
        AccountErrorCode.invalidResponse,
      ),
      (
        (state) =>
            'http://y.qq.com/portal/wx_redirect.html?state=$state&code=$_oauthCode',
        AccountErrorCode.invalidResponse,
      ),
      (
        (state) => 'https://graph.qq.com/oauth2.0/show?state=$state',
        AccountErrorCode.invalidResponse,
      ),
    ]) {
      final fixture = _Fixture(
        [
          _show,
          _poll('0', _confirmedQq),
          _signature,
          _jump,
          _authorize(locations: _needsQqConsent),
        ],
        consent: QqConsent(
          nativeCall: (method, arguments) async {
            expect(method, 'authorize');
            return callback(arguments['state']! as String);
          },
        ),
      );
      final op = AccountOperation();
      final challenge = await fixture.provider.start('qq', op);
      await expectLater(
        fixture.provider.poll(challenge, op),
        throwsA(_errorMessage(code, '继续 QQ 互联授权失败')),
      );
      final terminal = await fixture.provider.poll(challenge, op);
      expect(terminal.credential, isNull);
      expect(terminal.message, isNot(contains('callback-private')));
      fixture.done();
    }
  });

  for (final termination in [
    'operation',
    'window',
    'native timeout',
    'deadline',
  ]) {
    testWidgets('QQ consent cancels its own attempt on $termination', (
      tester,
    ) async {
      final reply = Completer<String?>();
      final started = Completer<Map<String, Object?>>();
      final cancellations = <(String, Map<String, Object?>)>[];
      final fixture = _Fixture(
        [
          _show,
          _poll('0', _confirmedQq),
          _signature,
          _jump,
          _authorize(locations: _needsQqConsent),
        ],
        consent: QqConsent(
          nativeCall: (method, arguments) async {
            if (method == 'authorize') {
              started.complete(arguments);
              return reply.future;
            }
            cancellations.add((method, arguments));
            return null;
          },
        ),
      );
      final op = AccountOperation();
      final challenge = await fixture.provider.start('qq', op);
      final poll = fixture.provider.poll(challenge, op);
      final isTimeout =
          termination.contains('timeout') || termination == 'deadline';
      final outcome = expectLater(
        poll,
        throwsA(
          _error(
            isTimeout ? AccountErrorCode.timeout : AccountErrorCode.cancelled,
          ),
        ),
      );
      final arguments = await started.future;
      switch (termination) {
        case 'operation':
          op.cancel();
        case 'window':
          reply.complete(null);
        case 'native timeout':
          reply.completeError(qqConsentTimeout);
        case 'deadline':
          await tester.pump(qqConsentReplyLimit);
      }
      await outcome;
      expect(cancellations.single.$1, 'cancel');
      expect(cancellations.single.$2, {'attempt': arguments['attempt']});
      if (!reply.isCompleted) {
        reply.complete(
          '$_qqCallback?state=${arguments['state']}&code=$_oauthCode',
        );
        await tester.pump();
      }
      fixture.done();
    });
  }

  test(
    'an absent authorization redirect is classified separately',
    () => _expectQqAuthorizationFailure(
      _authorize(locations: (_) => []),
      '缺少授权跳转地址',
    ),
  );

  test('QQ rejects duplicate and coalesced Location fields', () async {
    for (final joinFields in [true, false]) {
      await _expectQqAuthorizationFailure(
        _authorize(
          locations: (state) {
            final callback = '$_qqCallback?code=$_oauthCode&state=$state';
            return joinFields ? ['$callback,$callback'] : [callback, callback];
          },
        ),
        '跳转地址未通过安全校验（Q01 · 收到多个跳转地址）',
      );
    }
    for (final appended in [
      ' https://callback-private.example/',
      'https://callback-private.example/',
      '//callback-private.example/',
      '/callback-private',
      '?code=callback-private',
    ]) {
      await _expectQqAuthorizationFailure(
        _authorize(
          locations: (state) => [
            '$_qqCallback?code=$_oauthCode&state=$state'
                '&scope=get_user_info,get_app_friends,$appended',
          ],
        ),
        '跳转地址未通过安全校验（Q01 · 收到多个跳转地址）',
      );
    }
  });

  test('QQ login jump retains its strict Location handling', () async {
    for (final suffix in ['?scope=get_user_info,get_app_friends', '#_']) {
      final fixture = _Fixture([
        _show,
        _poll('0', _confirmedQq),
        (_) => QrResponse(
          302,
          const [],
          headers: {
            'location': ['https://graph.qq.com/oauth2.0/login_jump$suffix'],
          },
        ),
      ]);
      final op = AccountOperation();
      final challenge = await fixture.provider.start('qq', op);
      await expectLater(
        fixture.provider.poll(challenge, op),
        throwsA(
          _errorMessage(
            AccountErrorCode.invalidResponse,
            '建立手机 QQ 授权会话失败。QQ 互联跳转地址未通过安全校验',
          ),
        ),
      );
      expect(
        (await fixture.provider.poll(challenge, op)).phase,
        QrPhase.failed,
      );
      fixture.done();
    }
  });

  test('official HTML in place of the image is rejected', () async {
    final fixture = _Fixture([
      (_) => _text(
        '<html>Additional verification required</html>',
        cookies: {'qrsig': 'offline-qr'},
      ),
    ]);
    await expectLater(
      fixture.provider.start('qq', AccountOperation()),
      throwsA(_error(AccountErrorCode.invalidResponse)),
    );
    fixture.done();
  });

  test(
    'cancelled operations and challenges from another instance do not poll',
    () async {
      final fixture = _Fixture([_show]);
      final op = AccountOperation();
      final challenge = await fixture.provider.start('qq', op);
      final other = _Fixture([]);
      await expectLater(
        other.provider.poll(challenge, op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      await expectLater(
        fixture.provider.poll(challenge, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      op.cancel();
      await expectLater(
        fixture.provider.poll(challenge, op),
        throwsA(_error(AccountErrorCode.cancelled)),
      );
      fixture.done();
      other.done();
    },
  );

  test('cancellation of a pending poll discards its response', () async {
    final response = Completer<QrResponse>();
    final fixture = _Fixture([_show, (_) => response.future]);
    final op = AccountOperation();
    final challenge = await fixture.provider.start('qq', op);
    final pending = fixture.provider.poll(challenge, op);
    op.cancel();
    response.complete(
      _ptReply('0', 'https://ssl.ptlogin2.graph.qq.com/check_sig'),
    );
    await expectLater(pending, throwsA(_error(AccountErrorCode.cancelled)));
    fixture.done();
  });

  test(
    'missing and rejected identity responses cannot validate a credential',
    () async {
      final fixture = _Fixture([
        (request) =>
            _musicu(request, 'GetLoginUserInfo', {'message': 'no profile'}),
        (request) => _musicu(request, 'GetLoginUserInfo', {}, code: 1000),
      ]);
      for (final code in [
        AccountErrorCode.invalidResponse,
        AccountErrorCode.unauthorized,
      ]) {
        await expectLater(
          fixture.provider.profile(_credential, AccountOperation()),
          throwsA(_error(code)),
        );
      }
      await expectLater(
        fixture.provider.profile('qqmusic_key=offline', AccountOperation()),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      fixture.done();
    },
  );

  test('guest avatars and QQ numbers cannot verify a profile', () async {
    const logo = 'https://pic6.y.qq.com/offline-avatar';
    final fixture = _Fixture([
      _profile({'logo': logo}),
      _profile({'logo': logo, 'nick': '  ', 'musicid': 0, 'uin': _fixtureId}),
    ]);
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        fixture.provider.profile(_credential, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
    }
    fixture.done();
  });

  test(
    'a conflicting music ID invalidates an otherwise usable profile',
    () async {
      final fixture = _Fixture([
        _profile({'musicid': 12399, 'nick': 'other'}),
        _profile({
          'str_musicid': _fixtureId,
          'musicid': 12399,
          'nick': 'other',
        }),
        _profile({'str_musicid': '12399', 'musicid': _fixtureId}),
      ]);
      for (var attempt = 0; attempt < 3; attempt++) {
        await expectLater(
          fixture.provider.profile(_credential, AccountOperation()),
          throwsA(_error(AccountErrorCode.unauthorized)),
        );
      }
      fixture.done();
    },
  );

  test('a nickname or matching music ID verifies a profile with a distinct QQ number', () async {
    final fixture = _Fixture([
      _profile({'nickname': '  本人资料  ', 'uin': '12399'}),
      _profile({'musicid': int.parse(_fixtureId), 'uin': '12399'}),
    ]);
    final op = AccountOperation();
    final byName = await fixture.provider.profile(_credential, op);
    expect(byName.id, _fixtureId);
    expect(byName.name, '本人资料');
    final byId = await fixture.provider.profile(_credential, op);
    expect(byId.id, _fixtureId);
    expect(byId.name, _fixtureId);
    fixture.done();
  });

  test('personal playlists page across created and favorite lists with the signed-in IDs', () async {
    final fixture = _Fixture([
      _created,
      (request) => _favorites(request, 0, 1, [501]),
      (request) => _favorites(request, 0, 1, [501]),
      (request) => _favorites(request, 1, 1, [502]),
      (request) => _favorites(request, 2, 1, []),
    ]);
    final op = AccountOperation();
    final first = await fixture.provider.page(_credential, null, 0, 2, op);
    expect(first.items.map((item) => item.id), ['0:201', '198:7']);
    expect(first.items.last.subtitle, '3 首歌曲');
    expect(first.nextOffset, 2);
    final second = await fixture.provider.page(
      _credential,
      null,
      first.nextOffset!,
      1,
      op,
    );
    expect(second.items.single.id, '501');
    expect(second.nextOffset, 3);
    final third = await fixture.provider.page(
      _credential,
      null,
      second.nextOffset!,
      1,
      op,
    );
    expect(third.items.single.id, '502');
    expect(third.hasMore, isFalse);
    final end = await fixture.provider.page(_credential, null, 4, 1, op);
    expect(end.items, isEmpty);
    expect(end.hasMore, isFalse);
    fixture.done();
  });

  test('tracks pass the private directory and requested offset, and stop on an empty page', () async {
    final fixture = _Fixture([
      (request) => _tracks(request, 5, [
        {
          'mid': 'OfflineMid',
          'title': '示例曲目',
          'singer': [
            {'name': '甲'},
            {'name': '乙'},
          ],
        },
        {
          'musicData': {'songid': 11, 'songname': '第二首'},
        },
      ]),
      (request) => _tracks(request, 7, []),
    ]);
    final op = AccountOperation();
    final page = await fixture.provider.page(_credential, '198:7', 5, 2, op);
    expect(page.items.map((item) => item.id), ['OfflineMid', '11']);
    expect(page.items.first.subtitle, '甲 / 乙');
    expect(page.items.first.sourceUrl?.host, 'y.qq.com');
    expect(page.nextOffset, 7);
    final end = await fixture.provider.page(
      _credential,
      '198:7',
      page.nextOffset!,
      2,
      op,
    );
    expect(end.items, isEmpty);
    expect(end.hasMore, isFalse);
    fixture.done();
  });

  test(
    'missing collections and user-controlled URL strings fail closed',
    () async {
      final fixture = _Fixture([
        (request) => _musicu(request, 'GetPlaylistByUin', {}),
        (request) => _musicu(request, 'CgiGetDiss', {
          'songlist': [
            {'name': 'missing-id'},
          ],
        }),
      ]);
      final op = AccountOperation();
      await expectLater(
        fixture.provider.page(_credential, null, 0, 2, op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      await expectLater(
        fixture.provider.page(_credential, '198:7', 0, 2, op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      await expectLater(
        fixture.provider.page(_credential, 'https://not-qq.example/', 0, 2, op),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
      fixture.done();
    },
  );
}

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

Matcher _errorMessage(AccountErrorCode code, String message) => allOf(
  _error(code),
  isA<AccountException>().having(
    (error) => error.message,
    'message',
    contains(message),
  ),
);

typedef _Step = FutureOr<QrResponse> Function(QrRequest);

final class _Fixture {
  _Fixture(List<_Step> steps, {QqConsent? consent}) : _steps = steps {
    provider = QqQrProvider(
      consent: consent,
      transport: (request, op) async {
        op.check();
        expect(request.uri.scheme, 'https');
        expect(provider.hosts, contains(request.uri.host));
        expect(
          _index,
          lessThan(_steps.length),
          reason: 'unexpected network request',
        );
        return _steps[_index++](request);
      },
    );
  }

  final List<_Step> _steps;
  int _index = 0;
  late final QqQrProvider provider;

  void done() => expect(_index, _steps.length);
}

QrResponse _show(QrRequest request) {
  expect(request.uri.host, 'xui.ptlogin2.qq.com');
  expect(request.uri.path, '/ssl/ptqrshow');
  expect(request.uri.queryParameters['pt_3rd_aid'], '100497308');
  expect(request.headers.containsKey('cookie'), isFalse);
  return QrResponse(200, _image, cookies: {'qrsig': 'offline-qr'});
}

QrResponse _wechatPage(QrRequest request) {
  expect(request.uri.host, 'open.weixin.qq.com');
  expect(request.uri.path, '/connect/qrconnect');
  expect(request.uri.queryParameters['scope'], 'snsapi_login');
  expect(request.uri.queryParameters['state'], matches(r'^[0-9a-f]{32}$'));
  return _text('<img class="qrcode" src="/connect/qrcode/OfflineWxQr">');
}

QrResponse _wechatImage(QrRequest request) {
  expect(request.uri.host, 'open.weixin.qq.com');
  expect(request.uri.path, '/connect/qrcode/OfflineWxQr');
  return QrResponse(200, _image);
}

_Step _wechatStatus(int status, {String? last, String code = ''}) => (request) {
  expect(request.uri.host, 'lp.open.weixin.qq.com');
  expect(request.uri.path, '/connect/l/qrconnect');
  expect(request.uri.queryParameters['uuid'], 'OfflineWxQr');
  expect(request.uri.queryParameters['last'], last);
  return _text("window.wx_errcode=$status;window.wx_code='$code';");
};

_Step _poll(String code, [String signature = '']) => (request) {
  expect(request.uri.host, 'xui.ptlogin2.qq.com');
  expect(request.uri.path, '/ssl/ptqrlogin');
  expect(request.headers['cookie'], 'qrsig=offline-qr');
  expect(request.headers['cache-control'], 'no-cache, no-store');
  expect(request.headers['referer'], 'https://xui.ptlogin2.qq.com/');
  expect(request.uri.queryParameters['ptqrtoken'], isNotEmpty);
  return _ptReply(code, signature);
};

QrResponse _ptReply(String code, [String signature = '']) =>
    _text("ptuiCB('$code','0','$signature','0','status','escaped\\'nick');");

QrResponse _text(String text, {Map<String, String> cookies = const {}}) =>
    QrResponse(200, utf8.encode(text), cookies: cookies);

QrResponse _signature(QrRequest request, {bool combined = false}) {
  expect(request.uri.host, 'ssl.ptlogin2.graph.qq.com');
  expect(request.uri.path, '/check_sig');
  expect(request.headers.containsKey('cookie'), isFalse);
  if (combined) {
    return const QrResponse(
      302,
      [],
      headers: {
        'location': ['https://graph.qq.com/oauth2.0/login_jump'],
        'set-cookie': [
          'p_uin=offline-uin; Domain=.graph.qq.com; Expires=Fri, 01 Jan 2100 00:00:00 GMT; Secure, '
              'p_skey=offline-skey; Domain=graph.qq.com; Path=/oauth2.0; Secure',
        ],
      },
    );
  }
  return const QrResponse(
    302,
    [],
    headers: {
      'location': ['https://graph.qq.com/oauth2.0/login_jump'],
      'set-cookie': [
        'p_uin=offline-uin; Domain=.graph.qq.com; Secure',
        'p_skey=offline-skey; Domain=graph.qq.com; Secure',
        'pt_oauth_token=offline-graph; Domain=.graph.qq.com; Secure',
        'p_skey=incorrect-domain; Domain=.qq.com; Secure',
        'unrelated=ignore; Domain=graph.qq.com; Secure',
      ],
    },
  );
}

QrResponse _jump(QrRequest request) {
  expect(request.uri.host, 'graph.qq.com');
  expect(request.uri.path, '/oauth2.0/login_jump');
  expect(request.headers['referer'], 'https://xui.ptlogin2.qq.com/');
  expect(
    request.headers['cookie']?.split('; '),
    containsAll(['p_uin=offline-uin', 'p_skey=offline-skey']),
  );
  return const QrResponse(200, []);
}

List<String> _needsQqConsent(String state) => [
  'https://graph.qq.com/oauth2.0/show?which=Login&state=$state',
];

String _consentHtml([String? state]) {
  final hidden = state == null ? '' : '<input name="state" value="$state">';
  return '''
<title>QQ 互联</title>
<form method="post" action="/oauth2.0/authorize">
  $hidden
  <button type="submit">同意授权</button>
</form>
''';
}

_Step _authorize({
  int status = 302,
  List<String> Function(String state)? locations,
  String? contentType,
  String body = '',
  String? cookie,
  String gtk = '1599905457',
}) => (request) {
  expect(request.uri.host, 'graph.qq.com');
  expect(request.uri.path, '/oauth2.0/authorize');
  expect(request.method, 'POST');
  final cookiePrefix =
      cookie ??
      'p_uin=offline-uin; p_skey=offline-skey; pt_oauth_token=offline-graph';
  expect(request.headers['content-type'], 'application/x-www-form-urlencoded');
  expect(request.headers['origin'], 'https://graph.qq.com');
  expect(
    request.headers['referer'],
    'https://graph.qq.com/oauth2.0/login_jump',
  );
  final submitted = Uri(query: utf8.decode(request.body!));
  expect(submitted.queryParametersAll['scope'], ['get_user_info']);
  expect(submitted.queryParametersAll['openapi'], ['1010']);
  final form = submitted.queryParameters;
  expect(form['client_id'], '100497308');
  expect(form['response_type'], 'code');
  expect(form['from_ptlogin'], '1');
  expect(form['g_tk'], gtk); // hash33 of the synthetic p_skey.
  expect(form['auth_time'], matches(r'^\d{13}$'));
  expect(
    form['ui'],
    matches(
      r'^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$',
    ),
  );
  expect(request.headers['cookie'], '$cookiePrefix; ui=${form['ui']}');
  final state = form['state']!;
  expect(state, matches(r'^[a-f0-9]{32}$'));
  expect(
    form['redirect_uri'],
    '$_qqCallback?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F',
  );
  final redirects =
      locations?.call(state) ??
      [
        if (status == 302 || status == 303)
          '${form['redirect_uri']}&code=$_oauthCode&state=$state',
      ];
  return QrResponse(
    status,
    utf8.encode(body),
    headers: {
      if (redirects.isNotEmpty) 'location': redirects,
      if (contentType != null) 'content-type': [contentType],
    },
  );
};

Future<void> _expectQqAuthorizationFailure(
  _Step authorize,
  String message, {
  AccountErrorCode code = AccountErrorCode.invalidResponse,
  bool retryWithQr = true,
}) async {
  final fixture = _Fixture([
    _show,
    _poll('0', _confirmedQq),
    _signature,
    _jump,
    authorize,
  ]);
  final op = AccountOperation();
  final challenge = await fixture.provider.start('qq', op);
  const stage = '读取 QQ 互联授权结果失败。';
  final expectedMessage = retryWithQr
      ? allOf(startsWith(stage), contains(message), contains('请重新扫码'))
      : equals('$stage$message');
  await expectLater(
    fixture.provider.poll(challenge, op),
    throwsA(
      isA<AccountException>()
          .having((error) => error.code, 'code', code)
          .having((error) => error.message, 'message', expectedMessage),
    ),
  );
  final retried = await fixture.provider.poll(challenge, op);
  expect(retried.phase, QrPhase.failed);
  expect(retried.credential, isNull);
  expect(retried.message, expectedMessage);
  for (final private in [
    'callback-private',
    'offline-uin',
    'offline-skey',
    'offline-graph',
    _oauthCode,
    'https://',
    'graph.qq.com',
    'state=',
    'access_token',
    'redirectUrl',
    'temporarily_unavailable',
  ]) {
    expect(retried.message, isNot(contains(private)));
  }
  fixture.done();
}

_Step _profile(Map<String, Object?> info) =>
    (request) =>
        _musicu(request, 'GetLoginUserInfo', {'errMsg': 'OK', 'info': info});

QrResponse _musicu(
  QrRequest request,
  String method,
  Map<String, Object?> data, {
  String slot = 'req_0',
  int code = 0,
  Map<String, Object>? params,
}) {
  expect(request.uri.host, 'u.y.qq.com');
  expect(request.uri.path, '/cgi-bin/musicu.fcg');
  expect(request.method, 'POST');
  final body = jsonDecode(utf8.decode(request.body!)) as Map;
  expect(body[slot]['method'], method);
  final comm = body['comm'] as Map;
  expect(comm['ct'], 24);
  expect(comm.keys, isNot(contains('QIMEI')));
  if (slot == 'req_0') {
    expect(comm['uin'], _fixtureId);
    expect(request.headers['cookie'], contains('qqmusic_key=$_fixtureKey'));
  }
  if (params != null) expect(body[slot]['param'], params);
  return _text(
    jsonEncode({
      'code': 0,
      slot: {'code': code, 'data': data},
    }),
  );
}

QrResponse _created(QrRequest request) => _musicu(
  request,
  'GetPlaylistByUin',
  {
    'v_playlist': [
      {'tid': 0, 'dirId': 201, 'dirName': '我喜欢'},
      {'tid': 198, 'dirId': 7, 'dirName': '自建歌单', 'songNum': 3},
    ],
  },
  params: {'uin': _fixtureId},
);

QrResponse _favorites(
  QrRequest request,
  int offset,
  int limit,
  List<int> ids,
) => _musicu(
  request,
  'GetPlaylistFavInfo_v2',
  {
    'v_list': ids.map((id) => {'tid': id, 'name': '收藏歌单 $id'}).toList(),
    'total': 2,
    'hasmore': offset + ids.length < 2,
  },
  params: {'uin': _fixtureOwner, 'offset': offset, 'size': limit},
);

QrResponse _tracks(QrRequest request, int offset, List<Object> songs) =>
    _musicu(
      request,
      'CgiGetDiss',
      {'songlist': songs, 'total_song_num': 20, 'hasmore': 1},
      params: {
        'disstid': 198,
        'dirid': 7,
        'tag': true,
        'song_begin': offset,
        'song_num': 2,
        'userinfo': true,
        'orderlist': true,
        'enc_host_uin': _fixtureOwner,
      },
    );
