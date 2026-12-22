import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';

void main() {
  test('Soda checks the owner before requesting a direct track', () async {
    final api = _Fixture([
      _me(),
      _json({
        'track': {
          'id': '123',
          'duration': 180000,
          'audio_info': {
            'play_info_list': [
              {
                'main_play_url': 'https://v3-luna.douyinvod.com/test',
                'duration': 180,
              },
            ],
          },
        },
      }),
    ]);
    final credential = jsonEncode({
      'version': 1,
      'id': '42',
      'sessionid': 'fixture-token',
    });
    final url = await api.provider.streamUri(credential, '123', api.op);
    expect(url.host, 'v3-luna.douyinvod.com');
    expect(api.requests.last.uri.host, 'api.qishui.com');
    expect(api.requests.last.headers['cookie'], 'sessionid=fixture-token');
    expect(api.requests.last.uri.queryParameters['track_id'], '123');
    final mismatch = _Fixture([_me(id: 99)]);
    await expectLater(
      mismatch.provider.streamUri(credential, '123', mismatch.op),
      throwsA(_error(AccountErrorCode.unauthorized)),
    );
    expect(mismatch.requests, hasLength(1));
  });

  test(
    'reuses the installation on restart without retaining login data',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final ids = <String>{};
      for (var i = 0; i < 2; i++) {
        final provider = SodaQrProvider(
          root: dir,
          transport: (request, op) async {
            ids.add(request.uri.queryParameters['did']!);
            return _create();
          },
        );
        await provider.start('douyin', AccountOperation());
      }
      expect(ids, hasLength(1));
    },
  );
  test('2156 is a rejected authorization, never a confirmed session', () async {
    final api = _Fixture([
      _create(),
      _status(
        'confirmed',
        fields: {'error_code': 2156},
        headers: _sessionHeaders,
      ),
    ]);
    final challenge = await api.start();
    await expectLater(
      api.provider.poll(challenge, api.op),
      throwsA(_error(AccountErrorCode.forbidden)),
    );
    expect(api.op.providerError, 2156);
  });
  test(
    '2156 retry starts a separate web challenge with scoped cookies',
    () async {
      final api = _Fixture([
        _create(),
        _status('scanned', fields: {'error_code': 2156}),
        _create(
          headers: {
            'set-cookie': [
              'reg-store-region=cn; Path=/',
              'passport_csrf_token=nonce; Path=/',
            ],
          },
        ),
        _status(
          'new',
          headers: {
            'set-cookie': ['reg-store-region=gone; Path=/; Max-Age=0'],
          },
        ),
        _status('scanned'),
      ]);
      final first = await api.start();
      await expectLater(
        api.provider.poll(first, api.op),
        throwsA(_error(AccountErrorCode.forbidden)),
      );
      expect(api.requests, hasLength(2));
      final retry = await api.start();
      expect(
        api.requests.last.uri.queryParameters,
        isNot(contains('device_id')),
      );
      expect((await api.provider.poll(retry, api.op)).phase, QrPhase.waiting);
      final poll = api.requests.last;
      expect(
        poll.uri.queryParameters['iid'],
        api.requests.first.uri.queryParameters['iid'],
      );
      expect(poll.headers['cookie'], contains('reg-store-region=cn'));
      expect(poll.headers['x-tt-passport-csrf-token'], 'nonce');
      expect((await api.provider.poll(retry, api.op)).phase, QrPhase.scanned);
      expect(api.requests.last.headers['cookie'], 'passport_csrf_token=nonce');
    },
  );
  test(
    'keeps the official scan link and polls only the issued token',
    () async {
      final api = _Fixture([
        _create(
          headers: {
            'set-cookie': [
              'passport_csrf_token=fixture-csrf; Domain=qishui.com; Path=/',
              'passport_csrf_token_default=foreign; Domain=example.org; Path=/',
              'sessionid=stale-session; Path=/',
            ],
          },
        ),
        _status('new', headers: _sessionHeaders),
        _status('waiting'),
        _status('scanned'),
        _status('expired'),
      ]);
      expect(api.provider.methods, {'douyin': '抖音扫码'});
      expect(api.provider.hosts, [
        'api.qishui.com',
        'api-vehicle.volcengine.com',
      ]);

      final challenge = await api.start();
      expect(challenge.data, _scanUrl);
      for (final phase in [
        QrPhase.waiting,
        QrPhase.waiting,
        QrPhase.scanned,
        QrPhase.expired,
        QrPhase.expired,
      ]) {
        final result = await api.provider.poll(challenge, api.op);
        expect(result.phase, phase);
        expect(result.credential, isNull);
      }
      expect(api.requests, hasLength(5));
      final first = api.requests.first;
      expect(first.method, 'GET');
      expect(first.uri.path, '/passport/web/get_qrcode/');
      expect(first.headers['cookie'], isNull);
      for (final request in api.requests) {
        expect(request.uri.scheme, 'https');
        expect(request.uri.host, 'api.qishui.com');
        expect(request.uri.queryParameters['aid'], '386088');
        final params = request.uri.queryParameters;
        expect(params['iid'], matches(r'^\d{15}$'));
        expect(params['did'], matches(r'^\d{16}$'));
        expect(params['install_id'], first.uri.queryParameters['iid']);
        expect(params['device_id'], first.uri.queryParameters['did']);
        expect(request.headers.containsKey('user-agent'), isFalse);
      }
      for (final poll in api.requests.skip(1)) {
        expect(poll.method, 'POST');
        expect(poll.uri.path, '/passport/web/check_qrconnect/');
        expect(poll.uri.queryParameters.containsKey('token'), isFalse);
        final form = Uri.splitQueryString(ascii.decode(poll.body!));
        expect(form['token'], _token);
        expect(form['next'], 'https://api.qishui.com');
        expect(poll.headers['cookie'], 'passport_csrf_token=fixture-csrf');
      }
    },
  );

  test('poll uses the frontier flag of this challenge only', () async {
    for (final flag in [null, false, true, 1, 0, 'true', 'false', '0', '1']) {
      final api = _Fixture([
        _create(fields: {'is_frontier': ?flag}),
        _status('new'),
      ]);
      final challenge = await api.start();
      expect(
        (await api.provider.poll(challenge, api.op)).phase,
        QrPhase.waiting,
      );
      final body = Uri.splitQueryString(ascii.decode(api.requests.last.body!));
      final enabled = [true, 1, 'true', '1'].contains(flag);
      expect(body['is_frontier'], enabled.toString(), reason: 'flag=$flag');
    }
  });

  test('rejects other apps and scan targets before exposing the QR', () async {
    final bad = [
      _create(fields: {'copywriting': '请使用汽水扫码'}),
      _create(fields: {'scan_app': 'soda'}),
      _create(fields: {'aid': '9'}),
      _create(fields: {'token': 'other'}),
      _create(fields: {'qrcode_index_url': '$_scanUrl&token=$_token'}),
      _create(
        fields: {
          'qrcode_index_url': _scanUrl.replaceFirst(
            'next_url=https%3A%2F%2Fbff-pc.qishui.com',
            'next_url=https%3A%2F%2Fevil.example',
          ),
        },
      ),
      _create(fields: {'qrcode_index_url': '$_scanUrl#fragment'}),
      _create(
        fields: {'qrcode_index_url': _scanUrl.replaceFirst('https:', 'http:')},
      ),
      _create(
        fields: {
          'qrcode_index_url': _scanUrl.replaceFirst('bff-pc.', 'evil.bff-pc.'),
        },
      ),
      _create(
        fields: {
          'qrcode_index_url': _scanUrl.replaceFirst(
            'bff-pc.',
            'attacker@bff-pc.',
          ),
        },
      ),
      _create(
        fields: {
          'qrcode_index_url': _scanUrl.replaceFirst('sdk-next', 'elsewhere'),
        },
      ),
    ];
    final api = _Fixture(bad);
    await expectLater(
      api.provider.start('soda', api.op),
      throwsA(_error(AccountErrorCode.invalidInput)),
    );
    for (var i = 0; i < bad.length; i++) {
      await expectLater(
        api.start(),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
    }
    expect(api.requests, hasLength(bad.length));
  });

  test(
    'binds confirmation to the verified account and checks restored identity',
    () async {
      final api = _Fixture([
        _create(),
        _status(
          'confirmed',
          fields: {'token': _token},
          headers: _sessionHeaders,
        ),
        _me(),
        _me(name: '新昵称'),
        _me(id: '93'),
      ]);
      final challenge = await api.start();
      final result = await api.provider.poll(challenge, api.op);
      expect(result.phase, QrPhase.confirmed);
      final credential = result.credential!;
      expect(jsonDecode(credential), {
        'version': 1,
        'id': '42',
        'sessionid': _sid,
      });
      expect((await api.provider.poll(challenge, api.op)).credential, isNull);
      final profile = await api.provider.profile(credential, api.op);
      expect(profile.id, '42');
      expect(profile.name, '新昵称');
      await expectLater(
        api.provider.page(credential, '91', 0, 10, api.op),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      expect(api.requests, hasLength(5));
      for (final me in api.requests.skip(2)) {
        expect(me.uri.path, '/luna/pc/me');
        expect(me.uri.queryParameters, {'aid': '386088'});
        expect(me.headers['cookie'], 'sessionid=$_sid');
      }
    },
  );

  test(
    'waits through split confirmation without promoting stale cookies',
    () async {
      for (final confirmed in [
        _status('confirmed'),
        _status('success'),
        _passport({'logged_in': true}),
      ]) {
        final api = _Fixture([
          _create(headers: _sessionHeaders),
          _status('scanned', headers: _sessionHeaders),
          confirmed,
          _status('waiting', headers: _sessionHeaders),
          _passport(
            {},
            headers: {
              'set-cookie': ['sessionid=fresh-session; Path=/; Secure'],
            },
          ),
          _me(),
        ]);
        final challenge = await api.start();
        expect(
          (await api.provider.poll(challenge, api.op)).phase,
          QrPhase.scanned,
        );
        for (var i = 0; i < 2; i++) {
          final pending = await api.provider.poll(challenge, api.op);
          expect(pending.phase, QrPhase.scanned);
          expect(pending.awaitingSession, isTrue);
          expect(pending.credential, isNull);
          expect(api.op.qrStage, QrStage.pendingSession);
        }
        final result = await api.provider.poll(challenge, api.op);
        expect(result.phase, QrPhase.confirmed);
        expect(result.verifiedProfile?.id, '42');
        expect(api.requests.last.headers['cookie'], 'sessionid=fresh-session');
        expect(
          api.requests.take(5).every((r) => r.headers['cookie'] == null),
          isTrue,
        );
        expect(
          api.requests.where((r) => r.uri.path == '/luna/pc/me'),
          hasLength(1),
        );
      }
    },
  );

  test('session delay has a limit and can be cancelled or denied', () async {
    final api = _Fixture([_create(), ...List.filled(5, _status('confirmed'))]);
    final challenge = await api.start();
    for (var i = 0; i < 4; i++) {
      expect(
        (await api.provider.poll(challenge, api.op)).awaitingSession,
        isTrue,
      );
    }
    await expectLater(
      api.provider.poll(challenge, api.op),
      throwsA(_error(AccountErrorCode.invalidResponse)),
    );
    expect((await api.provider.poll(challenge, api.op)).phase, QrPhase.failed);
    for (final last in ['expired', 'cancelled']) {
      final f = _Fixture([
        _create(),
        _status('confirmed'),
        _status(last, headers: _sessionHeaders),
      ]);
      final qr = await f.start();
      await f.provider.poll(qr, f.op);
      final result = await f.provider.poll(qr, f.op);
      expect(result.phase.name, last);
      expect(result.credential, isNull);
      expect(f.requests, hasLength(3));
    }
  });

  test(
    'binds new desktop cookie to this scan and verifies the owner',
    () async {
      for (final reply in [
        _passport({}, headers: _sessionHeaders),
        _status('confirmed', fields: {'cookie': 'sessionid=$_sid; Path=/'}),
      ]) {
        final f = _Fixture([
          _create(),
          _status('scanned'),
          _passport({}),
          reply,
          _me(),
        ]);
        final qr = await f.start();
        await f.provider.poll(qr, f.op);
        expect((await f.provider.poll(qr, f.op)).phase, QrPhase.scanned);
        final result = await f.provider.poll(qr, f.op);
        expect(result.verifiedProfile?.id, '42');
        expect(f.requests.last.headers['cookie'], 'sessionid=$_sid');
      }
      final direct = _Fixture([
        _create(),
        _passport({}, headers: _sessionHeaders),
      ]);
      await expectLater(
        direct.provider.poll(await direct.start(), direct.op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
    },
  );

  test(
    'stops on account challenges and records only bounded numeric error codes',
    () async {
      for (final (fields, error, expected)
          in <(Map<String, Object?>, AccountErrorCode, int?)>[
            ({'account_flow': 'verify'}, AccountErrorCode.forbidden, null),
            ({'error_code': 2046}, AccountErrorCode.forbidden, 2046),
            ({'error_code': 3031}, AccountErrorCode.invalidResponse, 3031),
            ({'error_code': 123456789}, AccountErrorCode.invalidResponse, null),
            (
              {'error_code': -9223372036854775808},
              AccountErrorCode.invalidResponse,
              null,
            ),
          ]) {
        final f = _Fixture([
          _create(),
          _status('scanned'),
          _status('confirmed', fields: fields, headers: _sessionHeaders),
        ]);
        final qr = await f.start();
        await f.provider.poll(qr, f.op);
        await expectLater(f.provider.poll(qr, f.op), throwsA(_error(error)));
        expect(f.op.providerError, expected);
        expect(f.requests, hasLength(3));
      }
    },
  );

  test(
    'requires an explicit confirmation and a newly scoped session',
    () async {
      final fixtures = [
        [
          _status(
            'confirmed',
            fields: {'token': 'other'},
            headers: _sessionHeaders,
          ),
        ],
        [
          _status('confirmed', fields: {'aid': '9'}, headers: _sessionHeaders),
        ],
        [
          _status('scanned', headers: _sessionHeaders),
          _status(
            'confirmed',
            fields: {'session_cookie': 'sessionid=bad value'},
          ),
        ],
        [
          _status('confirmed', fields: {'sessionid': _sid}),
        ],
        [
          _status(
            'confirmed',
            headers: {
              'set-cookie': ['sessionid=$_sid; Domain=evil.example; Path=/'],
            },
          ),
        ],
        [
          _status(
            'confirmed',
            headers: {
              'set-cookie': ['sessionid=$_sid; Path=/passport/web'],
            },
          ),
        ],
        [
          _status(
            'confirmed',
            headers: {
              'set-cookie': ['sessionid=$_sid; Path=/luna/pc/me'],
            },
          ),
        ],
        [
          _status(
            'confirmed',
            headers: {
              'set-cookie': ['sessionid=$_sid; Path=/; Max-Age=0'],
            },
          ),
        ],
        [
          _status(
            'confirmed',
            headers: {
              'set-cookie': [
                'sessionid=$_sid; Path=/',
                'sessionid=another; Path=/',
              ],
            },
          ),
        ],
      ];
      for (final replies in fixtures) {
        final api = _Fixture([_create(headers: _sessionHeaders), ...replies]);
        final challenge = await api.start();
        if (replies.length == 2) {
          final scanned = await api.provider.poll(challenge, api.op);
          expect(scanned.phase, QrPhase.scanned);
          expect(scanned.credential, isNull);
        }
        await expectLater(
          api.provider.poll(challenge, api.op),
          throwsA(_error(AccountErrorCode.invalidResponse)),
        );
        expect((await api.provider.poll(challenge, api.op)).credential, isNull);
        expect(api.requests, hasLength(1 + replies.length));
        expect(api.requests.every((r) => r.headers['cookie'] == null), isTrue);
      }
    },
  );

  test(
    'accepts desktop status forms only after a fresh, identified /me',
    () async {
      for (final status in [3, '3', 'success', 'confirmed']) {
        final api = _Fixture([
          _create(),
          _status('new', fields: {'status': 1}),
          _status('scanned', fields: {'status': '2'}),
          _status(
            'confirmed',
            fields: {
              'status': status,
              'session_cookie': 'sessionid_ss=$_sid; Path=/; irrelevant=no',
            },
          ),
          _me(),
        ]);
        final challenge = await api.start();
        expect(api.requests.first.uri.queryParameters['device_platform'], 'PC');
        for (final phase in [
          QrPhase.waiting,
          QrPhase.scanned,
          QrPhase.confirmed,
        ]) {
          final result = await api.provider.poll(challenge, api.op);
          expect(result.phase, phase);
          if (phase == QrPhase.confirmed) {
            expect(result.verifiedProfile?.id, '42');
            expect(jsonDecode(result.credential!), {
              'version': 1,
              'id': '42',
              'sessionid_ss': _sid,
            });
          }
        }
        expect(api.requests.last.headers['cookie'], 'sessionid_ss=$_sid');
      }
    },
  );

  test(
    'Passport confirmation without status still requires a new Luna identity',
    () async {
      for (final reply in [
        _passport({
          'logged_in': true,
          'user_id': '9001',
        }, headers: _sessionHeaders),
        _passport({
          'session_cookie':
              'sessionid_ss=$_sid; Secure; Path=/; Domain=.qishui.com',
        }),
        for (final positive in [1, '1', 'true'])
          _passport({'logged_in': positive}, headers: _sessionHeaders),
        _json({
          'message': 'success',
          'data': {'status': 'confirmed'},
          'session_cookie': 'sessionid_ss=$_sid; Secure; Path=/',
        }),
        _status(' CONFIRMED ', headers: _sessionHeaders),
      ]) {
        final api = _Fixture([
          _create(),
          reply,
          _json({
            'status_code': 0,
            'data': {
              'my_info': {'id_str': '42', 'nickname': '测试'},
            },
          }),
        ]);
        final result = await api.provider.poll(await api.start(), api.op);
        expect(result.verifiedProfile?.id, '42');
        expect(result.verifiedProfile?.name, '测试');
        expect(jsonDecode(result.credential!)['id'], '42');
        expect(api.requests, hasLength(3));
      }
      for (final reply in [
        for (final negative in [false, 0, '0', 'FALSE', 2])
          _passport({'logged_in': negative}, headers: _sessionHeaders),
        _json({
          'message': 'success',
          'data': {'status': 'confirmed', 'session_cookie': 'sessionid=$_sid'},
          'session_cookie': 'sessionid=conflicting',
        }),
        _passport({
          'session_cookie': 'sessionid_ss=$_sid; Domain=evil.example; Path=/',
        }),
        _passport({'session_cookie': 'sessionid_ss=$_sid; Path=/passport'}),
        _passport({'session_cookie': 'sessionid_ss=$_sid; Max-Age=0; Path=/'}),
        _status(
          'confirmed',
          fields: {'logged_in': false},
          headers: _sessionHeaders,
        ),
      ]) {
        final api = _Fixture([_create(), reply]);
        await expectLater(
          api.provider.poll(await api.start(), api.op),
          throwsA(isA<AccountException>()),
        );
        expect(api.requests, hasLength(2));
      }
    },
  );

  test(
    'follows only a same-site confirmation, with no previous login cookie',
    () async {
      final api = _Fixture([
        _create(headers: _sessionHeaders),
        _status(
          'confirmed',
          fields: {'redirect_url': 'https://api.qishui.com/?ticket=fixture'},
        ),
        const QrResponse(
          302,
          [],
          headers: {
            'location': ['/'],
            'set-cookie': ['sessionid=$_sid; Path=/; Secure'],
          },
        ),
        _me(),
      ]);
      final challenge = await api.start();
      final result = await api.provider.poll(challenge, api.op);
      expect(result.verifiedProfile?.name, '账号昵称');
      expect(api.requests[2].headers['cookie'], isNull);
      expect(api.requests[2].uri.host, 'api.qishui.com');
      expect(api.requests[3].headers['cookie'], 'sessionid=$_sid');
      for (final invalid in [
        'https://api.qishui.com@other.example/',
        'https://api.qishui.com/other',
        'https://api.qishui.com.evil.example/',
      ]) {
        final bad = _Fixture([
          _create(),
          _status('confirmed', fields: {'redirect_url': invalid}),
        ]);
        final challenge = await bad.start();
        await expectLater(
          bad.provider.poll(challenge, bad.op),
          throwsA(_error(AccountErrorCode.forbidden)),
        );
        expect(bad.requests, hasLength(2));
      }
    },
  );

  test('checks the current account before reading its playlists', () async {
    final api = _Fixture([
      _me(),
      _json({
        'status_code': 0,
        'has_more': false,
        'playlists': [
          {'id': '91', 'title': '本人的歌单'},
        ],
      }),
    ]);
    final page = await api.provider.page(
      '{"version":1,"id":"42","sessionid":"$_sid","cookie":"ignored=1"}',
      null,
      0,
      1,
      api.op,
    );
    expect(page.items.single.id, '91');
    expect(page.items.single.name, '本人的歌单');
    expect(page.nextOffset, isNull);
    expect(api.requests.map((request) => request.uri.path), [
      '/luna/pc/me',
      '/luna/pc/me/playlist',
    ]);
    for (final request in api.requests) {
      expect(request.uri.host, 'api.qishui.com');
      expect(request.headers['cookie'], 'sessionid=$_sid');
    }
  });

  test(
    'after confirmation retries only the profile on a transient failure',
    () async {
      final api = _Fixture([
        _create(),
        _status('confirmed', headers: _sessionHeaders),
        QrResponse(503, const []),
        _me(),
      ]);
      final challenge = await api.start();
      final result = await api.provider.poll(challenge, api.op);
      expect(result.verifiedProfile?.id, '42');
      expect(api.requests.map((request) => request.uri.path), [
        '/passport/web/get_qrcode/',
        '/passport/web/check_qrconnect/',
        '/luna/pc/me',
        '/luna/pc/me',
      ]);
      expect((await api.provider.poll(challenge, api.op)).credential, isNull);
      expect(api.requests, hasLength(4));
    },
  );

  test('rejects guest, incomplete and signed-out /me responses', () async {
    final cases = [
      (_me(fields: {'is_guest': true}), AccountErrorCode.unauthorized),
      (_me(name: '游客'), AccountErrorCode.unauthorized),
      (_me(id: '0'), AccountErrorCode.invalidResponse),
      (_me(name: ''), AccountErrorCode.invalidResponse),
      (_json({'status_code': 0}), AccountErrorCode.invalidResponse),
      (_json({'status_code': 1000016}), AccountErrorCode.unauthorized),
      (
        _json({
          'my_info': {'id': '42', 'nickname': '缺少状态'},
        }),
        AccountErrorCode.invalidResponse,
      ),
    ];
    for (final (me, code) in cases) {
      final api = _Fixture([
        _create(),
        _status('confirmed', headers: _sessionHeaders),
        me,
      ]);
      final challenge = await api.start();
      await expectLater(
        api.provider.poll(challenge, api.op),
        throwsA(_error(code)),
      );
      expect((await api.provider.poll(challenge, api.op)).credential, isNull);
      expect(api.requests, hasLength(3));
    }
  });

  test(
    'rejects unsupported credential formats and only sends the session ID',
    () async {
      final api = _Fixture([_me()]);
      for (final credential in [
        'sessionid=$_sid',
        '{"version":2,"id":"42","sessionid":"$_sid"}',
        '{"version":1,"id":"42","sessionid":"abc; sid=xyz"}',
        '{"version":1,"id":"42","sessionid":"abc\\r\\nextra"}',
        '{"version":1,"id":"42","cookie":"sessionid=$_sid"}',
      ]) {
        await expectLater(
          api.provider.profile(credential, api.op),
          throwsA(_error(AccountErrorCode.unauthorized)),
        );
      }
      expect(api.requests, isEmpty);
      final profile = await api.provider.profile(
        '{"version":1,"id":"42","sessionid":"$_sid","cookie":"extra=none"}',
        api.op,
      );
      expect(profile.id, '42');
      expect(api.requests.single.headers['cookie'], 'sessionid=$_sid');
    },
  );

  test('stops on verification, redirects and rate limits', () async {
    final cases = [
      (
        _status('scanned', fields: {'error_code': 2046}),
        AccountErrorCode.forbidden,
        '官方客户端',
      ),
      (
        _status(
          'confirmed',
          fields: {'redirect_url': 'https://evil.example'},
          headers: _sessionHeaders,
        ),
        AccountErrorCode.forbidden,
        '官方客户端',
      ),
      (
        const QrResponse(
          302,
          [],
          headers: {
            'location': ['https://evil.example'],
          },
        ),
        AccountErrorCode.forbidden,
        '官方客户端',
      ),
      (
        _status('scanned', fields: {'error_code': 7}),
        AccountErrorCode.rateLimited,
        '稍后重试',
      ),
      (const QrResponse(429, []), AccountErrorCode.rateLimited, '稍后重试'),
      (const QrResponse(200, [0xff]), AccountErrorCode.invalidResponse, '响应'),
    ];
    for (final (response, code, message) in cases) {
      final api = _Fixture([_create(), response, _status('new')]);
      final challenge = await api.start();
      await expectLater(
        api.provider.poll(challenge, api.op),
        throwsA(
          _error(code).having((e) => e.message, 'message', contains(message)),
        ),
      );
      final retry = code == AccountErrorCode.rateLimited;
      expect(
        (await api.provider.poll(challenge, api.op)).phase,
        retry ? QrPhase.waiting : QrPhase.failed,
      );
      expect(api.requests, hasLength(retry ? 3 : 2));
    }
  });

  test('maps remote cancellation separately from expiry', () async {
    final api = _Fixture([
      _create(),
      _status('cancelled', fields: {'error_code': 2}),
    ]);
    final challenge = await api.start();
    expect(
      (await api.provider.poll(challenge, api.op)).phase,
      QrPhase.cancelled,
    );
    expect(
      (await api.provider.poll(challenge, api.op)).phase,
      QrPhase.cancelled,
    );
    expect(api.requests, hasLength(2));
  });

  test('does not let a confirmation arrive after local expiry', () async {
    final pending = Completer<QrResponse>();
    var requests = 0;
    final provider = SodaQrProvider(
      transport: (_, _) {
        if (++requests == 1) {
          return Future.value(_create(fields: {'expire_time': 1}));
        }
        return pending.future;
      },
    );
    final op = AccountOperation();
    final challenge = await provider.start('douyin', op);
    expect(challenge.ttl, const Duration(seconds: 1));
    final poll = provider.poll(challenge, op);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    pending.complete(_status('confirmed', headers: _sessionHeaders));
    expect((await poll).phase, QrPhase.expired);
    expect((await provider.poll(challenge, op)).phase, QrPhase.expired);
    expect(requests, 2);
  });

  test('checks platform expiry expressed as a timestamp', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final api = _Fixture([
      _create(fields: {'expire_time': (now - 30000) ~/ 1000}),
      _create(fields: {'expire_time': now + 30000}),
    ]);
    await expectLater(api.start(), throwsA(_error(AccountErrorCode.timeout)));
    final challenge = await api.start();
    expect(challenge.ttl.inSeconds, inInclusiveRange(25, 30));
  });

  test(
    'cancellation stops the request and prevents reuse with another operation',
    () async {
      final pending = Completer<QrResponse>();
      var requests = 0;
      final provider = SodaQrProvider(
        transport: (_, _) {
          if (++requests == 1) return Future.value(_create());
          return pending.future;
        },
      );
      final op = AccountOperation();
      final challenge = await provider.start('douyin', op);
      final result = provider.poll(challenge, op);
      await expectLater(
        provider.poll(challenge, op),
        throwsA(_error(AccountErrorCode.busy)),
      );
      final cancelled = expectLater(
        result,
        throwsA(_error(AccountErrorCode.cancelled)),
      );
      op.cancel();
      await cancelled;
      pending.complete(_status('confirmed', headers: _sessionHeaders));
      await expectLater(
        provider.poll(challenge, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
      await expectLater(
        provider.poll(challenge, op),
        throwsA(_error(AccountErrorCode.cancelled)),
      );
      expect(requests, 2);
    },
  );
}

const _token = 'fixture_qr-42';
const _sid = 'synthetic-session-42';
const _scanUrl =
    'https://bff-pc.qishui.com/ucenter_web/app/sdk-next?'
    'uc_sdk=scan-auth&token=fixture_qr%2D42&qr_source_aid=386088'
    '&next_url=https%3A%2F%2Fbff-pc.qishui.com%2Fucenter_web%2Fapp%2Fsdk-next';
const _sessionHeaders = {
  'set-cookie': [
    'sessionid=$_sid; Domain=.qishui.com; Path=/; Secure; HttpOnly',
    'third_party=ignored; Path=/',
  ],
};

QrResponse _create({
  Map<String, Object?> fields = const {},
  Map<String, List<String>> headers = const {},
}) => _passport({
  'token': _token,
  'qrcode_index_url': _scanUrl,
  'copywriting': '请使用抖音 App 扫码登录',
  ...fields,
}, headers: headers);

QrResponse _status(
  String phase, {
  Map<String, Object?> fields = const {},
  Map<String, List<String>> headers = const {},
}) => _passport({'status': phase, ...fields}, headers: headers);

QrResponse _passport(
  Map<String, Object?> data, {
  Map<String, List<String>> headers = const {},
}) => _json({'message': 'success', 'data': data}, headers: headers);

QrResponse _me({
  Object id = 42,
  String name = '账号昵称',
  Map<String, Object?> fields = const {},
}) => _json({
  'status_code': 0,
  'my_info': {'id': id, 'nickname': name, ...fields},
});

QrResponse _json(
  Object value, {
  Map<String, List<String>> headers = const {},
}) => QrResponse(200, utf8.encode(jsonEncode(value)), headers: headers);

TypeMatcher<AccountException> _error(AccountErrorCode code) =>
    isA<AccountException>().having((e) => e.code, 'code', code);

final class _Fixture {
  _Fixture(this.responses);

  final List<QrResponse> responses;
  final requests = <QrRequest>[];
  final op = AccountOperation();
  late final provider = SodaQrProvider(
    transport: (request, operation) async {
      operation.check();
      final index = requests.length;
      requests.add(request);
      return responses[index];
    },
  );

  Future<QrChallenge> start() => provider.start('douyin', op);
}
