import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/qq_consent.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/cloud_library.dart';

const _qq = AccountPlatform.qq;
const _source = (platform: _qq, web: false);
const _favorites = CloudSection.favorites;
const _daily = CloudSection.daily;
const _accountId = '70000001';
const _nickname = '合成 QQ 本人';
const _musicKey = 'fixture-music-key';
const _owner = 'fixture-encrypted-owner';
const _oauthCode = '0123456789abcdef0123456789abcdef';
const _graphCookies = [
  {'name': 'p_uin', 'path': '/', 'value': 'fixture-uin', 'httpOnly': true},
  {'name': 'p_skey', 'path': '/', 'value': 'fixture-skey', 'httpOnly': false},
];
const _favoriteCount = 103;
const _dailyId = 51001;
const _mediaMid = 'FixtureMedia';
const _filename = 'M500$_mediaMid.mp3';
const _audioHost = 'dl.stream.qqmusic.qq.com';
const _vkey = 'fixture-stream-key';
const _consentSteps = [
  'ptqrshow',
  'ptqrlogin',
  'check_sig',
  'login_jump',
  'authorize POST',
  'native authorize',
];
final _image = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9xkAAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Flow flow;

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('xl-qq-consent-');
    addTearDown(() => root.delete(recursive: true));
    flow = _Flow(root);
    addTearDown(flow.accounts.dispose);
    addTearDown(flow.cloud.dispose);
    await flow.accounts.install(_qq);
    await flow.accounts.setEnabled(_qq, true);
  });

  test('phone QQ consent publishes the verified library and resolves a track past 100', () async {
    await flow.expectLibraryHidden();
    final login = flow.startScan();
    await flow.waitForConsent(login);
    flow.expectInteractiveConsent();
    await flow.expectLibraryHidden();
    expect(flow.secrets, isEmpty);

    flow.nativeReply.complete(flow.callback());
    await login;
    expect(flow.events, [
      ..._consentSteps,
      'QQLogin',
      'GetLoginUserInfo',
      'secretWrite',
    ]);
    expect(flow.accounts.qrLogin(_qq)?.phase, QrPhase.confirmed);
    final state = flow.accounts.state(_qq);
    expect(state.authorization, AccountAuthorization.authorized);
    expect((state.profile?.id, state.profile?.name), (_accountId, _nickname));
    expect(jsonDecode(flow.secrets[_qq.name]!), {
      'v': 1,
      'id': _accountId,
      'key': _musicKey,
      'type': 2,
      'encryptedUin': _owner,
      'expiresAt': null,
    });

    final cloud = flow.cloud;
    expect(cloud.label(_source), contains(_nickname));
    for (final section in [_favorites, _daily]) {
      expect(cloud.sources(section), [_source]);
      await cloud.loadAll(section, _source);
    }

    final likes = cloud.page(_favorites, _source);
    expect(likes.error, isNull);
    expect(likes.loaded, isTrue);
    expect(likes.hasMore, isFalse);
    expect(likes.items.map((track) => track.id), [
      for (var i = 0; i < _favoriteCount; i++) 'FixtureLike$i',
    ]);
    expect(flow.likeOffsets, [0, 20, 40, 60, 80, 100]);

    final daily = cloud.page(_daily, _source);
    expect(daily.error, isNull);
    expect(daily.loaded, isTrue);
    expect(daily.personalized, isTrue);
    expect(daily.items.map((track) => (track.id, track.name)), [
      ('FixtureDaily1', '合成每日第一首'),
      ('FixtureDaily2', '合成每日第二首'),
    ]);
    expect(flow.events.sublist(flow.events.length - 3), [
      'GetLoginUserInfo',
      'get_recommend_feed',
      'CgiGetDiss:daily',
    ]);

    final track = likes.items.last;
    expect(
      await flow.accounts.streamUri(_qq, track.id),
      Uri.https(_audioHost, '/$_filename', {'vkey': _vkey}),
    );
    expect(flow.events.sublist(flow.events.length - 3), [
      'GetLoginUserInfo',
      'get_song_detail_yqq',
      'CgiGetVkey',
    ]);
  });

  for (final (result, code, phase) in [
    ('window closed', AccountErrorCode.cancelled, QrPhase.cancelled),
    ('wrong state', AccountErrorCode.invalidResponse, QrPhase.failed),
    ('expired consent', AccountErrorCode.timeout, QrPhase.failed),
  ]) {
    testWidgets('phone QQ $result cannot publish the personal library', (
      tester,
    ) async {
      final published = <CloudSection>{};
      flow.cloud.addListener(() {
        for (final section in [_favorites, _daily]) {
          if (flow.cloud.sources(section).contains(_source)) {
            published.add(section);
          }
        }
      });
      final login = flow.startScan();
      final failed = expectLater(
        login,
        throwsA(
          isA<AccountException>().having((error) => error.code, 'code', code),
        ),
      );
      await tester.pump();
      flow.expectInteractiveConsent();
      final attempt = flow.consentArgs['attempt'];
      switch (result) {
        case 'window closed':
          flow.nativeReply.complete(null);
        case 'wrong state':
          final state = flow.submittedState;
          final changed =
              '${state.startsWith('a') ? 'b' : 'a'}${state.substring(1)}';
          flow.nativeReply.complete(flow.callback(state: changed));
        case 'expired consent':
          const finalSecond = Duration(seconds: 1);
          await tester.pump(qqConsentReplyLimit - finalSecond);
          expect(flow.accounts.qrLogin(_qq)?.phase, QrPhase.verifying);
          await tester.pump(finalSecond);
      }

      await failed;
      expect(flow.accounts.qrLogin(_qq)?.phase, phase);
      if (result == 'expired consent') {
        expect(flow.accounts.qrLogin(_qq)?.message, contains('超时'));
        flow.nativeReply.complete(flow.callback());
        await tester.pump();
      }
      if (result == 'wrong state') {
        expect(flow.accounts.qrLogin(_qq)?.message, contains('扫码会话不匹配'));
      }
      expect(flow.cancelledCalls, [
        if (result != 'wrong state') {'attempt': attempt},
      ]);
      expect(flow.accounts.state(_qq).profile, isNull);
      expect(flow.accounts.state(_qq).authorized, isFalse);
      await flow.expectLibraryHidden();
      expect(published, isEmpty);
      expect(flow.secrets, isEmpty);
      expect(flow.events, _consentSteps);
    });
  }
}

final class _Flow {
  _Flow(Directory root) {
    accounts = AccountController.withDependencies(
      root: root,
      nativeCall: _keychain,
      qrProviders: {
        _qq: QqQrProvider(
          consent: QqConsent(nativeCall: _nativeConsent),
          transport: _http,
        ),
      },
      spotifyTransport: (_, _) async => fail('Unexpected Spotify request'),
    );
    cloud = CloudLibrary(accounts);
  }

  late final AccountController accounts;
  late final CloudLibrary cloud;
  final events = <String>[];
  final likeOffsets = <int>[];
  final secrets = <String, String>{};
  final cancelledCalls = <Map<String, Object?>>[];
  late final Completer<void> consentOpened;
  late final Completer<String?> nativeReply;
  late Map<String, Object?> consentArgs;
  late String submittedState;
  late String submittedUI;
  QrLoginView? challenge;

  Future<void> startScan() async {
    consentOpened = Completer<void>();
    nativeReply = Completer<String?>();

    void requestFirstCheck() {
      final view = accounts.qrLogin(_qq);
      if (view == null || view.phase != QrPhase.waiting || view.checking) {
        return;
      }
      challenge = view;
      accounts.removeListener(requestFirstCheck);
      accounts.requestQrCheck(_qq);
    }

    accounts.addListener(requestFirstCheck);
    try {
      await accounts.startQrLogin(_qq, method: 'qq');
    } finally {
      accounts.removeListener(requestFirstCheck);
    }
  }

  Future<void> waitForConsent(Future<void> login) => Future.any([
    consentOpened.future,
    login.then((_) => fail('Login finished before interactive consent')),
  ]);

  void expectInteractiveConsent() {
    expect(events, _consentSteps);
    expect(consentOpened.isCompleted, isTrue);
    expect(challenge?.method, 'qq');
    expect(challenge?.image, orderedEquals(_image));
    expect(accounts.qrLogin(_qq)?.phase, QrPhase.verifying);
    expect(accounts.qrLogin(_qq)?.message, contains('请在 QQ 互联窗口'));
    expect(accounts.qrLogin(_qq)?.image, isNull);
    expect(accounts.qrLogin(_qq)?.data, isNull);
    expect(accounts.state(_qq).authorization, AccountAuthorization.authorizing);
    expect(consentArgs, {
      'attempt': allOf(matches(r'^[0-9a-f]{32}$'), isNot(submittedState)),
      'state': submittedState,
      'ui': submittedUI,
      'page': Uri.https('graph.qq.com', '/oauth2.0/authorize', {
        'response_type': 'code',
        'client_id': '100497308',
        'redirect_uri': 'https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F',
        'scope': 'get_user_info',
        'state': submittedState,
      }).toString(),
      'cookies': _graphCookies,
    });
  }

  Future<void> expectLibraryHidden() async {
    for (final section in [_favorites, _daily]) {
      expect(cloud.sources(section), isEmpty);
      await cloud.loadAll(section, _source);
      final page = cloud.page(section, _source);
      expect(page.items, isEmpty);
      expect(page.loaded, isFalse);
    }
  }

  String callback({String? state}) => Uri.https(
    'y.qq.com',
    '/portal/wx_redirect.html',
    {'code': _oauthCode, 'state': state ?? submittedState},
  ).toString();

  Future<Object?> _nativeConsent(
    String method,
    Map<String, Object?> args,
  ) async {
    switch (method) {
      case 'authorize':
        events.add('native authorize');
        consentArgs = args;
        consentOpened.complete();
        return nativeReply.future;
      case 'cancel':
        cancelledCalls.add(args);
        return null;
      default:
        fail('Unexpected consent call: $method');
    }
  }

  Future<Object?> _keychain(String method, Map<String, Object?> args) async {
    events.add(method);
    expect(method, 'secretWrite');
    expect(args['provider'], _qq.name);
    expect(accounts.qrLogin(_qq)?.phase, QrPhase.verifying);
    expect(accounts.state(_qq).profile, isNull);
    await expectLibraryHidden();
    secrets[_qq.name] = args['value']! as String;
    return null;
  }

  Future<QrResponse> _http(QrRequest request, AccountOperation op) async {
    op.check();
    expectSync(request.uri.scheme, 'https');
    switch ((request.uri.host, request.uri.path, request.method)) {
      case ('xui.ptlogin2.qq.com', '/ssl/ptqrshow', 'GET'):
        events.add('ptqrshow');
        return QrResponse(200, _image, cookies: {'qrsig': 'fixture-qr'});
      case ('xui.ptlogin2.qq.com', '/ssl/ptqrlogin', 'GET'):
        events.add('ptqrlogin');
        expectSync(request.headers['cookie'], 'qrsig=fixture-qr');
        return QrResponse(
          200,
          utf8.encode(
            "ptuiCB('0','0','https://ssl.ptlogin2.graph.qq.com/check_sig','0','ok','fixture');",
          ),
        );
      case ('ssl.ptlogin2.graph.qq.com', '/check_sig', 'GET'):
        events.add('check_sig');
        return const QrResponse(
          302,
          [],
          headers: {
            'location': ['https://graph.qq.com/oauth2.0/login_jump'],
            'set-cookie': [
              'p_uin=fixture-uin; Domain=graph.qq.com; Secure',
              'p_skey=fixture-skey; Domain=graph.qq.com; Secure',
            ],
          },
        );
      case ('graph.qq.com', '/oauth2.0/login_jump', 'GET'):
        events.add('login_jump');
        return const QrResponse(200, []);
      case ('graph.qq.com', '/oauth2.0/authorize', 'POST'):
        events.add('authorize POST');
        final form = Uri.splitQueryString(utf8.decode(request.body!));
        submittedState = form['state']!;
        submittedUI = form['ui']!;
        expectSync(submittedState, matches(r'^[0-9a-f]{32}$'));
        return QrResponse(
          302,
          [],
          headers: {
            'location': [
              'https://graph.qq.com/oauth2.0/show?which=Login&state=$submittedState',
            ],
          },
        );
      case ('u.y.qq.com', '/cgi-bin/musicu.fcg', 'POST'):
        return _musicu(request);
      default:
        fail(
          'Unexpected synthetic HTTP endpoint: ${request.uri.host}${request.uri.path}',
        );
    }
  }

  QrResponse _musicu(QrRequest request) {
    final body = jsonDecode(utf8.decode(request.body!)) as Map<String, Object?>;
    final slot = body.containsKey('req_0') ? 'req_0' : 'req';
    final rpc = body[slot]! as Map<String, Object?>;
    final method = rpc['method'];
    final params = rpc['param']! as Map<String, Object?>;
    final comm = body['comm']! as Map<String, Object?>;
    expect(comm['tmeLoginType'], '2');
    if (method == 'QQLogin') {
      expect(slot, 'req');
      expect(request.headers['cookie'], isNull);
    } else {
      expect(slot, 'req_0');
      expect(comm['uin'], _accountId);
      expect(request.headers['cookie'], contains('qm_keyst=$_musicKey'));
    }

    final Object data;
    switch (method) {
      case 'QQLogin':
        expect(params, {'code': _oauthCode});
        data = {
          'musicid': _accountId,
          'musickey': _musicKey,
          'encryptUin': _owner,
        };
      case 'GetLoginUserInfo':
        data = {
          'info': {'musicid': _accountId, 'nick': _nickname},
        };
      case 'get_recommend_feed':
        expect(comm['authst'], _musicKey);
        data = {
          'v_shelf': [
            {
              'v_niche': [
                {
                  'v_card': [
                    {
                      'subtype': 510,
                      'id': _dailyId,
                      'time': DateTime.now().millisecondsSinceEpoch ~/ 1000,
                    },
                  ],
                },
              ],
            },
          ],
        };
      case 'CgiGetDiss':
        expect(comm['authst'], _musicKey);
        return _rpcResult(slot, _songs(params));
      case 'get_song_detail_yqq':
        expect(params, {'song_mid': 'FixtureLike102'});
        data = {
          'track_info': {
            'mid': params['song_mid'],
            'file': {'media_mid': _mediaMid, 'size_128mp3': 5000},
          },
        };
      case 'CgiGetVkey':
        expect(comm['authst'], _musicKey);
        expect(params['uin'], _accountId);
        expect(params['songmid'], ['FixtureLike102']);
        expect(params['filename'], [_filename]);
        expect(params['platform'], '20');
        expect(params['guid'], isNotEmpty);
        expect(body['req'], {
          'module': 'CDN.SrfCdnDispatchServer',
          'method': 'GetCdnDispatch',
          'param': {'guid': params['guid'], 'calltype': 0, 'userip': ''},
        });
        data = {
          'sip': ['http://unsupported.invalid/'],
          'midurlinfo': [
            {
              'songmid': 'FixtureLike102',
              'filename': _filename,
              'result': 0,
              'purl': '$_filename?vkey=$_vkey',
            },
          ],
        };
      default:
        fail('Unexpected QQ RPC: $method');
    }
    events.add(method as String);
    return _rpcResult(slot, data, withDispatch: method == 'CgiGetVkey');
  }

  Object _songs(Map<String, Object?> params) {
    final offset = params['song_begin']! as int;
    final limit = params['song_num']! as int;
    if (params['disstid'] == 0) {
      events.add('CgiGetDiss:likes');
      expect(params['dirid'], 201);
      expect(params['enc_host_uin'], _owner);
      likeOffsets.add(offset);
      return {
        'dirinfo': {'dirid': 201, 'owndir': 1, 'encrypt_uin': _owner},
        'total_song_num': _favoriteCount,
        'songlist': [
          for (var i = offset; i < min(offset + limit, _favoriteCount); i++)
            {'mid': 'FixtureLike$i', 'title': '合成喜欢 $i'},
        ],
      };
    }
    events.add('CgiGetDiss:daily');
    expect(params['disstid'], _dailyId);
    expect(params['dirid'], 0);
    expect(offset, 0);
    return {
      'dirinfo': {'id': _dailyId},
      'total_song_num': 2,
      'songlist': [
        {'mid': 'FixtureDaily1', 'title': '合成每日第一首'},
        {'mid': 'FixtureDaily2', 'title': '合成每日第二首'},
      ],
    };
  }
}

QrResponse _rpcResult(String slot, Object data, {bool withDispatch = false}) =>
    QrResponse(
      200,
      utf8.encode(
        jsonEncode({
          'code': 0,
          if (withDispatch)
            'req': {
              'code': 0,
              'data': {
                'sip': ['http://$_audioHost/'],
              },
            },
          slot: {'code': 0, 'data': data},
        }),
      ),
    );
