import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/kugou_qr.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';
import 'package:xl_music/src/cloud_library.dart';
import 'package:xl_music/src/sources.dart' show PluginQuery;

const _userId = 12345678;
const _userName = '集成测试账号';
const _listId = 7;
const _listName = '集成测试歌单';
const _trackId = 41;
const _trackName = '集成测试曲目';
const _kugouTrackHash = '11111111111111111111111111111111';
const _qrKey = 'integration-qr-key';
const _token = 'integration-private-token';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final cases =
      <
        (
          AccountPlatform,
          String,
          QrAccountProvider Function({QrTransport? transport}),
          QrResponse Function(QrRequest),
        )
      >[
        (AccountPlatform.netease, 'app', NeteaseQrProvider.new, _neteaseReply),
        (AccountPlatform.qq, 'wechat', QqQrProvider.new, _qqReply),
        (AccountPlatform.kugou, 'kugou', KugouQrProvider.new, _kugouReply),
        (AccountPlatform.soda, 'douyin', SodaQrProvider.new, _sodaReply),
      ];
  for (final (platform, method, provider, fixture) in cases) {
    test('${platform.name} QR login, library, restore, and logout', () async {
      final root = await Directory.systemTemp.createTemp('xl-qr-integration-');
      addTearDown(() => root.delete(recursive: true));
      final credentials = <String, String>{};
      final nativeCalls = <String>[];
      final requests = <Uri>[];

      AccountController createController() =>
          AccountController.withDependencies(
            root: root,
            qrProviders: {
              platform: provider(
                transport: (request, operation) async {
                  operation.check();
                  expect(request.uri.scheme, 'https');
                  requests.add(request.uri);
                  return fixture(request);
                },
              ),
            },
            nativeCall: (method, args) async {
              expect(args['provider'], platform.name);
              nativeCalls.add(method);
              switch (method) {
                case 'secretWrite':
                  credentials[platform.name] = args['value'] as String;
                case 'secretRead':
                  return credentials[platform.name];
                case 'secretDelete':
                  credentials.remove(platform.name);
                case 'webClear':
                  break;
                default:
                  fail('Unexpected native method $method');
              }
              return null;
            },
            spotifyTransport: (_, _) async =>
                fail('Unexpected Spotify request'),
          );

      final settings = File('${root.path}/accounts-v1/${platform.name}.json');
      Future<void> expectSettings({required bool linked}) async {
        expect(jsonDecode(await settings.readAsString()), {
          'version': 1,
          'installed': true,
          'enabled': true,
          'linked': linked,
        });
      }

      var controller = createController();
      addTearDown(() => controller.dispose());
      await controller.install(platform);
      await controller.setEnabled(platform, true);

      final phases = <QrPhase>[];
      QrLoginView? challenge;
      AccountAuthorization? authorizationWhileVerifying;
      controller.addListener(() {
        if (controller.qrLogin(platform) case final view?) {
          phases.add(view.phase);
          if (view.phase == QrPhase.waiting) challenge = view;
          if (view.phase == QrPhase.verifying) {
            authorizationWhileVerifying = controller
                .state(platform)
                .authorization;
          }
        }
      });
      await controller.startQrLogin(platform, method: method);
      expect(
        phases,
        containsAllInOrder([
          QrPhase.preparing,
          QrPhase.waiting,
          QrPhase.verifying,
          QrPhase.confirmed,
        ]),
      );
      final qr = challenge!;
      expect(qr.method, method);
      if (platform == AccountPlatform.qq) {
        expect(qr.image, orderedEquals(_qrImage));
      } else {
        expect(qr.data, contains(_qrKey));
      }
      expect(authorizationWhileVerifying, AccountAuthorization.authorizing);
      expect(controller.qrLogin(platform)?.data, isNull);
      expect(controller.qrLogin(platform)?.image, isNull);
      _expectAuthorized(controller.state(platform));
      expect(nativeCalls, ['secretWrite']);
      if (platform == AccountPlatform.soda ||
          platform == AccountPlatform.kugou) {
        expect(
          requests,
          hasLength(3),
          reason: 'QR creation, confirmation and one identity exchange',
        );
      }
      expect(credentials.keys, [platform.name]);
      expect(credentials[platform.name], contains(_token));

      final cloud = CloudLibrary(controller);
      final source = cloud.sources(CloudSection.playlists).single;
      expect(source, (platform: platform, web: false));
      expect(source.platform.id, 'org.xlmusic.account.${platform.name}');
      expect(source.platform.hostManaged, isTrue);
      expect(source.platform.apiVersion, 2);
      for (final section in CloudSection.values) {
        if (!platform.allows('library.${section.name}')) {
          expect(cloud.sources(section), isEmpty);
        }
      }
      final playlist = (await cloud.catalog.query(
        source,
        PluginQuery.playlists,
        offset: 0,
      )).items.single;
      expect((playlist.id, playlist.name), ('$_listId', _listName));
      final tracks = await cloud.catalog.query(
        source,
        PluginQuery.tracks,
        playlistId: playlist.id,
        section: 'playlists',
        offset: 0,
        limit: 1,
      );
      expect(
        (tracks.items.single.id, tracks.items.single.name),
        (
          platform == AccountPlatform.kugou ? _kugouTrackHash : '$_trackId',
          _trackName,
        ),
      );
      expect(tracks.nextOffset, 1);
      await expectSettings(linked: true);
      cloud.dispose();

      controller.dispose();
      controller = createController();
      final restored = Completer<AccountState>();
      controller.addListener(() {
        final state = controller.state(platform);
        if (state.authorized && !restored.isCompleted) restored.complete(state);
      });
      final requestsBeforeRestore = requests.length;
      await controller.load();
      _expectAuthorized(
        await restored.future.timeout(const Duration(seconds: 5)),
      );
      expect(controller.qrLogin(platform), isNull);
      expect(nativeCalls, ['secretWrite', 'secretRead']);
      expect(requests.length, requestsBeforeRestore + 1);

      final returned = CloudLibrary(controller);
      addTearDown(returned.dispose);
      expect(returned.sources(CloudSection.playlists), [source]);
      await controller.logout(platform);
      expect(returned.sources(CloudSection.playlists), isEmpty);
      expect(returned.catalog.searchSources, isEmpty);
      expect(
        controller.state(platform).authorization,
        AccountAuthorization.signedOut,
      );
      expect(controller.state(platform).profile, isNull);
      expect(credentials, isEmpty);
      expect(nativeCalls, [
        'secretWrite',
        'secretRead',
        if (platform != AccountPlatform.soda) 'webClear',
        'secretDelete',
      ]);
      await expectSettings(linked: false);
      await expectLater(
        controller.playlists(platform),
        throwsA(
          isA<AccountException>().having(
            (error) => error.code,
            'code',
            AccountErrorCode.unauthorized,
          ),
        ),
      );
      expect(requests.length, requestsBeforeRestore + 1);
    }, timeout: const Timeout(Duration(seconds: 20)));
  }

  for (final platform in [AccountPlatform.kugou, AccountPlatform.soda]) {
    test(
      '${platform.name} persists rotated sessions, a transient restore failure keeps the link',
      () async {
        final root = await Directory.systemTemp.createTemp('xl-qr-rotate-');
        addTearDown(() => root.delete(recursive: true));
        final isSoda = platform == AccountPlatform.soda;
        final dir = Directory('${root.path}/accounts-v1')..createSync();
        final config = File('${dir.path}/${platform.name}.json')
          ..writeAsStringSync(
            '{"version":1,"installed":true,"enabled":true,"linked":true}',
          );
        String? vault = jsonEncode({
          'version': 1,
          if (isSoda) ...{
            'id': '$_userId',
            'sessionid': 'old',
          } else ...{
            'cookie': 'KugooID=$_userId&t=old&a_id=1014&NickName=Test',
            'mid': '0123456789abcdef0123456789abcdef',
            'expires': DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
          },
        });
        var offline = true;
        var count = 0;
        var writes = 0;
        Future<QrResponse> transport(
          QrRequest request,
          AccountOperation op,
        ) async {
          if (offline) return const QrResponse(503, []);
          if (request.uri.path == '/uc/getdata.php') {
            expect(request.headers['cookie'], contains('t=new$count'));
            return _kugouReply(request);
          }
          if (request.uri.path == '/luna/pc/me/playlist') {
            expect(request.headers['cookie'], 'sessionid=new$count');
            return _json({
              'status_code': 0,
              'playlists': [],
              'has_more': false,
            });
          }
          expect(
            request.headers['cookie'],
            contains(count == 0 ? 'old' : 'new$count'),
          );
          count++;
          if (isSoda) {
            return _json(
              {
                'status_code': 0,
                'my_info': {'id': _userId, 'nickname': _userName},
              },
              headers: {
                'set-cookie': ['sessionid=new$count; Path=/; Secure'],
              },
            );
          }
          return QrResponse(
            200,
            _kugouEnvelope(null).bytes,
            headers: {
              'set-cookie': [
                'KuGoo=KugooID=$_userId&t=new$count&a_id=1014&NickName=Test; Domain=.kugou.com; Path=/; Max-Age=3600',
              ],
            },
          );
        }

        AccountController create() => AccountController.withDependencies(
          root: root,
          qrProviders: {
            platform: isSoda
                ? SodaQrProvider(transport: transport)
                : KugouQrProvider(transport: transport),
          },
          nativeCall: (method, args) async {
            switch (method) {
              case 'secretRead':
                return vault;
              case 'secretWrite':
                vault = args['value'] as String;
                writes++;
              case 'secretDelete':
                vault = null;
              case 'webClear':
                break;
              default:
                fail('Unexpected native method $method');
            }
            return null;
          },
        );
        var c = create();
        addTearDown(() => c.dispose());
        await c.load();
        await expectLater(
          c.recheckQrLogin(platform),
          throwsA(isA<AccountException>()),
        );
        expect(vault, contains('old'));
        expect(jsonDecode(config.readAsStringSync())['linked'], true);
        offline = false;
        await c.recheckQrLogin(platform);
        expect(c.state(platform).authorized, true);
        expect(vault, contains('new1'));
        await c.playlists(platform);
        expect(vault, contains('new2'));
        c.dispose();
        c = create();
        await c.load();
        await c.recheckQrLogin(platform);
        expect(c.state(platform).authorized, true);
        expect(vault, contains('new3'));
        expect(writes, 3);
        expect(config.readAsStringSync(), isNot(contains('new3')));
        await c.logout(platform);
        expect(vault, isNull);
      },
    );
  }

  test(
    'production controller registers offline QR account capabilities',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-qr-registration-');
      addTearDown(() => root.delete(recursive: true));
      final controller = AccountController(root);
      addTearDown(controller.dispose);

      for (final (platform, methods) in [
        (AccountPlatform.netease, ['app']),
        (AccountPlatform.qq, ['qq', 'wechat']),
        (AccountPlatform.kugou, ['kugou']),
      ]) {
        final capabilities = controller.state(platform).capabilities;
        expect(controller.qrMethods(platform).keys, unorderedEquals(methods));
        expect(capabilities.canAuthorize, isTrue, reason: platform.name);
        expect(capabilities.canReadPlaylists, isTrue, reason: platform.name);
        expect(capabilities.canOpenWebsite, isTrue, reason: platform.name);
        expect(capabilities.canControlPlayback, isFalse, reason: platform.name);
      }
    },
  );
}

void _expectAuthorized(AccountState state) {
  expect(state.installed, isTrue);
  expect(state.enabled, isTrue);
  expect(state.authorization, AccountAuthorization.authorized);
  expect((state.profile?.id, state.profile?.name), ('$_userId', _userName));
}

QrResponse _json(
  Object? body, {
  Map<String, String> cookies = const {},
  Map<String, List<String>> headers = const {},
}) => QrResponse(
  200,
  utf8.encode(jsonEncode(body)),
  cookies: cookies,
  headers: headers,
);

QrResponse _neteaseReply(QrRequest request) {
  final path = request.uri.path;
  if (path == '/weapi/login/qrcode/unikey') {
    return _json({'code': 200, 'unikey': _qrKey});
  }
  if (path == '/weapi/login/qrcode/client/login') {
    return _json({'code': 803}, cookies: {'MUSIC_U': _token});
  }
  expect(request.headers['Cookie'], 'MUSIC_U=$_token');
  return _json({
    'code': 200,
    ...switch (path) {
      '/weapi/nuser/account/get' => {
        'account': {'id': _userId},
        'profile': {'userId': _userId, 'nickname': _userName},
      },
      '/weapi/user/playlist' => {
        'playlist': [
          {'id': _listId, 'name': _listName},
        ],
        'more': false,
      },
      '/weapi/v6/playlist/detail' => {
        'playlist': {
          'id': _listId,
          'trackIds': [
            {'id': _trackId},
            {'id': _trackId + 1},
          ],
        },
      },
      '/weapi/v3/song/detail' => {
        'songs': [
          {'id': _trackId, 'name': _trackName, 'ar': []},
        ],
      },
      _ => fail('Unexpected Netease request $path'),
    },
  });
}

final _qrImage = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==',
);

QrResponse _qqReply(QrRequest request) {
  switch (request.uri.path) {
    case '/connect/qrconnect':
      return QrResponse(
        200,
        utf8.encode('<img src="/connect/qrcode/$_qrKey">'),
      );
    case '/connect/qrcode/$_qrKey':
      return QrResponse(200, _qrImage);
    case '/connect/l/qrconnect':
      return QrResponse(
        200,
        utf8.encode(
          "window.wx_errcode=405; window.wx_code='integration-wx-code';",
        ),
      );
    case '/cgi-bin/musicu.fcg':
      final body =
          jsonDecode(utf8.decode(request.body!)) as Map<String, dynamic>;
      final slot = body.containsKey('req') ? 'req' : 'req_0';
      if (slot == 'req_0') {
        expect(request.headers['cookie'], contains('qm_keyst=$_token'));
      }
      final data = switch (body[slot]['method']) {
        'Login' => {'musicid': _userId, 'musickey': _token},
        'GetLoginUserInfo' => {
          'info': {'nick': _userName},
        },
        'GetPlaylistByUin' => {
          'v_playlist': [
            {'tid': _listId, 'dirName': _listName},
          ],
        },
        'CgiGetDiss' => {
          'songlist': [
            {'id': _trackId, 'name': _trackName},
          ],
          'total_song_num': 2,
        },
        final method => fail('Unexpected QQ musicu method $method'),
      };
      return _json({
        'code': 0,
        slot: {'code': 0, 'data': data},
      });
    default:
      fail('Unexpected QQ request ${request.uri.path}');
  }
}

QrResponse _kugouReply(QrRequest request) {
  const cookie = 'KugooID=$_userId&t=$_token&a_id=1014&NickName=';
  final session = '$cookie${Uri.encodeComponent(_userName)}';
  return switch (request.uri.path) {
    '/v2/qrcode' => _kugouEnvelope({'qrcode': _qrKey}),
    '/v2/get_userinfo_qrcode' => _kugouEnvelope({
      'status': 4,
      'userid': _userId,
      'token': 'integration-qr-token',
    }),
    '/v1/login_by_token_get' => QrResponse(
      200,
      _kugouEnvelope(null).bytes,
      headers: {
        'set-cookie': [
          'KuGoo=$session; Domain=.kugou.com; Path=/; Max-Age=3600',
        ],
      },
      cookies: {'KuGoo': session},
    ),
    '/uc/getdata.php' => switch (request.uri.queryParameters['type']) {
      '16' => _json({
        'totalSize': 0,
        'list': [
          {'listID': _listId, 'listName': _listName},
        ],
      }),
      '17' => _json([
        {'fileHash': _kugouTrackHash, 'fileName': _trackName},
        {'fileHash': '22222222222222222222222222222222', 'fileName': '第二首'},
      ]),
      final type => fail('Unexpected KuGou library type $type'),
    },
    final path => fail('Unexpected KuGou request $path'),
  };
}

QrResponse _kugouEnvelope(Object? data) =>
    _json({'status': 1, 'error_code': 0, 'data': data});

QrResponse _sodaReply(QrRequest request) {
  expect(request.uri.host, 'api.qishui.com');
  switch (request.uri.path) {
    case '/passport/web/get_qrcode/':
      expect(request.headers[HttpHeaders.cookieHeader], isNull);
      return _json({
        'message': 'success',
        'data': {
          'token': _qrKey,
          'qrcode_index_url':
              'https://bff-pc.qishui.com/ucenter_web/app/sdk-next?token=$_qrKey',
          'copywriting': '请使用抖音扫码',
        },
      });
    case '/passport/web/check_qrconnect/':
      expect(request.method, 'POST');
      expect(Uri.splitQueryString(utf8.decode(request.body!))['token'], _qrKey);
      return _json(
        {
          'message': 'success',
          'data': {'status': 'confirmed', 'token': _qrKey},
        },
        headers: {
          HttpHeaders.setCookieHeader: ['sessionid=$_token; Path=/; Secure'],
        },
      );
    case '/luna/pc/me':
      expect(request.headers[HttpHeaders.cookieHeader], 'sessionid=$_token');
      return _json({
        'status_code': 0,
        'my_info': {'id': _userId, 'nickname': _userName},
      });
    case '/luna/pc/me/playlist':
      expect(request.headers[HttpHeaders.cookieHeader], 'sessionid=$_token');
      return _json({
        'status_code': 0,
        'has_more': false,
        'playlists': [
          {'id': _listId, 'title': _listName},
        ],
      });
    case '/luna/pc/playlist/detail':
      expect(request.headers[HttpHeaders.cookieHeader], 'sessionid=$_token');
      expect(request.uri.queryParameters['playlist_id'], '$_listId');
      return _json({
        'status_code': 0,
        'has_more': false,
        'playlist': {'id': _listId},
        'media_resources': [
          {
            'track': {'id': _trackId, 'name': _trackName},
          },
          {
            'track': {'id': _trackId + 1, 'name': '第二首'},
          },
        ],
      });
    default:
      fail('Unexpected Soda request ${request.uri.path}');
  }
}
