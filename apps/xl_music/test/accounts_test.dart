import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/app_language.dart';

const apple = AccountPlatform.apple;
const spotify = AccountPlatform.spotify;
const netease = AccountPlatform.netease;
const qq = AccountPlatform.qq;
const kugou = AccountPlatform.kugou;
const soda = AccountPlatform.soda;
const clientId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const changedClientId = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const neteasePlaylist = 'https://music.163.com/#/playlist?id=17';
const neteaseTrack = 'https://music.163.com/#/song?id=19';

Map<String, Object?> siteSnapshot({
  String state = 'signedIn',
  String name = '',
  List<Object?> playlists = const [],
  List<Object?> tracks = const [],
}) => {
  'state': state,
  'name': name,
  'message': '官网会话状态',
  'playlists': playlists,
  'tracks': tracks,
};

Map<String, Object?> siteItem(String id) => {
  'id': id,
  'name': '收藏项目',
  'subtitle': '音乐人',
};

TypeMatcher<AccountException> failure(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

SpotifyResponse jsonReply(Object body, {int status = 200}) =>
    SpotifyResponse(status, body: jsonEncode(body));

SpotifyResponse token({
  String access = 'access-fake',
  String? refresh = 'refresh-fake',
}) => jsonReply({
  'access_token': access,
  'token_type': 'Bearer',
  'expires_in': 3600,
  'refresh_token': ?refresh,
});

final class FakeCallback implements SpotifyCallback {
  final result = Completer<String>();
  bool closed = false;
  @override
  Uri get redirectUri => Uri.parse('http://127.0.0.1:17293/callback');
  @override
  Future<String> get code => result.future;
  @override
  Future<void> close() async => closed = true;
}

final class Harness {
  Harness(this.root) {
    app = create();
  }
  final Directory root;
  late AccountController app;
  final calls = <(String, Map<String, Object?>)>[];
  final requests = <SpotifyRequest>[];
  final secrets = <String, String>{};
  final callback = FakeCallback();
  final browser = Completer<Uri>();
  late String state;
  var date = DateTime.utc(2026, 1, 31, 12);
  var appleStatus = 'notDetermined';
  var failDelete = false;
  FutureOr<SpotifyResponse> Function(SpotifyRequest, AccountOperation)? respond;
  Future<void> Function()? beforeWrite;
  Future<Object?>? Function(String, Map<String, Object?>)? onNative;

  AccountController create() => AccountController.withDependencies(
    root: root,
    defaultSpotifyClientId: clientId,
    nativeCall: native,
    spotifyTransport: (request, operation) async {
      requests.add(request);
      if (respond case final handle?) return handle(request, operation);
      return switch (request.uri.path) {
        '/api/token' => token(),
        '/v1/me' => jsonReply({'id': 'demo-user', 'display_name': '试听账号'}),
        _ => throw StateError('Unexpected Spotify request ${request.uri.path}'),
      };
    },
    spotifyCallback: (state, timeout) async {
      expect(timeout, const Duration(minutes: 3));
      this.state = state;
      return callback;
    },
    clock: () => date,
  );

  Future<Object?> native(String method, Map<String, Object?> args) async {
    calls.add((method, args));
    if (onNative?.call(method, args) case final response?) return response;
    final platform = args['provider'] as String;
    switch (method) {
      case 'secretRead':
        return secrets[platform];
      case 'secretWrite':
        if (beforeWrite case final hook?) await hook();
        secrets[platform] = args['value'] as String;
      case 'secretDelete':
        if (failDelete) throw PlatformException(code: 'keychain_denied');
        secrets.remove(platform);
      case 'openExternal':
        final uri = Uri.parse(args['url'] as String);
        if (uri.path == '/authorize') browser.complete(uri);
      case 'appleStatus':
        return appleStatus;
      case 'appleAuthorize':
        return appleStatus = 'authorized';
      case 'applePlaylists':
      case 'appleTracks':
        return {
          'hasMore': args['offset'] == 0,
          'items': [
            {'id': 'apple-id', 'name': '项目名称', 'subtitle': '作者'},
          ],
        };
      case 'webOpen':
      case 'webClose':
      case 'webClear':
      case 'webNavigate':
      case 'applePlay':
      case 'applePause':
      case 'appleResume':
        break;
      default:
        throw StateError('Unexpected method $method');
    }
    return null;
  }

  Future<void> enable(AccountPlatform platform) async {
    await app.install(platform);
    await app.setEnabled(platform, true);
  }

  Future<Uri> login() async {
    await enable(spotify);
    final login = app.login(spotify);
    final url = await browser.future;
    callback.result.complete('one-time-code');
    await login;
    return url;
  }

  Future<void> restart() async {
    app.dispose();
    app = create();
    await app.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Harness h;
  AccountController app() => h.app;
  setUp(() async {
    h = Harness(await Directory.systemTemp.createTemp('xl-accounts-test-'));
  });
  tearDown(() async {
    app().dispose();
    await h.root.delete(recursive: true);
  });

  test(
    'website startup errors stay distinct from platform login errors',
    () async {
      final previous = appLanguage.selection;
      addTearDown(() => appLanguage.select(previous));
      await app().load();
      await h.enable(netease);
      for (final (language, code, text) in [
        (AppLanguage.chinese, 'web_runtime_missing', '请安装'),
        (AppLanguage.english, 'web_runtime_missing', 'was not found'),
        (AppLanguage.english, 'web_runtime_failed', 'folder permissions'),
      ]) {
        appLanguage.value = language;
        h.onNative = (method, args) => method == 'webOpen'
            ? Future<Object?>.error(
                PlatformException(code: code, message: 'native detail'),
              )
            : null;
        await expectLater(
          app().openWebsite(netease),
          throwsA(
            isA<AccountException>()
                .having((e) => e.code, 'code', AccountErrorCode.webRuntime)
                .having(
                  (e) => e.message,
                  'detail',
                  allOf(
                    contains(text),
                    contains('WebView2'),
                    isNot(contains('native detail')),
                  ),
                ),
          ),
        );
        expect(app().state(netease).authorized, isFalse);
      }
    },
  );

  test(
    'a missing Windows media session never suggests Spotify Connect',
    () async {
      await app().load();
      h.onNative = (method, args) => method == 'desktopConnect'
          ? Future<Object?>.error(PlatformException(code: 'no_device'))
          : null;
      await expectLater(
        app().connectPlayer(apple),
        throwsA(
          isA<AccountException>()
              .having((e) => e.code, 'code', AccountErrorCode.inactive)
              .having(
                (e) => e.message,
                'detail',
                allOf(contains('Windows'), isNot(contains('Spotify'))),
              ),
        ),
      );
    },
  );

  test('local installs default off and each website is isolated', () async {
    await app().load();
    expect(app().loaded, isTrue);
    expect(app().states.map((state) => state.platform), AccountPlatform.values);
    expect(
      app().states.every((state) => !state.installed && !state.enabled),
      isTrue,
    );
    await Future.wait(AccountPlatform.values.map(app().install));
    expect(
      app().states.every((state) => state.installed && !state.enabled),
      isTrue,
    );
    expect(h.calls, isEmpty);
    for (final platform in [netease, qq, kugou, soda]) {
      await app().setEnabled(platform, true);
    }
    await h.restart();
    expect(app().state(qq).enabled, isTrue);
    expect(app().state(apple).enabled, isFalse);
    expect(h.calls, isEmpty);
    for (final platform in [netease, qq, kugou]) {
      await app().openWebsite(platform);
      expect(app().state(platform).authorized, isFalse);
    }
    expect(app().state(soda).capabilities.hosts, ['qishui.douyin.com']);
    expect(app().state(soda).capabilities.canOpenWebsite, isFalse);
    await expectLater(
      app().login(soda),
      throwsA(failure(AccountErrorCode.unsupported)),
    );
    await expectLater(
      app().playlists(qq),
      throwsA(failure(AccountErrorCode.unsupported)),
    );
    await app().setEnabled(netease, false);
    await expectLater(
      app().openWebsite(netease),
      throwsA(failure(AccountErrorCode.inactive)),
    );
    await app().logout(qq);
    await app().uninstall(kugou);
    expect(app().state(qq).enabled, isTrue);
    expect(app().state(kugou).installed, isFalse);
    expect(h.calls.map((call) => (call.$1, call.$2['provider'])), [
      ('webOpen', 'netease'),
      ('webOpen', 'qq'),
      ('webOpen', 'kugou'),
      ('webClose', 'netease'),
      ('webClose', 'qq'),
      ('webClear', 'qq'),
      ('webClose', 'kugou'),
      ('webClear', 'kugou'),
    ]);
  });

  test(
    'Apple Music fallback, explicit opt-in, pagination and authorized control',
    () async {
      h.appleStatus = 'unavailable';
      await h.enable(apple);
      expect(
        app().state(apple).authorization,
        AccountAuthorization.unavailable,
      );
      expect(app().state(apple).capabilities.canReadPlaylists, isFalse);
      await app().openWebsite(apple);
      await expectLater(
        app().login(apple),
        throwsA(failure(AccountErrorCode.unsupported)),
      );
      expect(app().state(apple).authorized, isFalse);
      await app().setEnabled(apple, false);
      h.appleStatus = 'authorized';
      await app().setEnabled(apple, true);
      expect(app().state(apple).authorized, isFalse);
      await app().login(apple);
      expect(app().state(apple).authorized, isTrue);
      final first = await app().playlists(apple, limit: 1);
      expect(first.nextOffset, 1);
      final tracks = await app().tracks(
        apple,
        first.items.single.id,
        offset: 1,
        limit: 1,
      );
      expect(tracks.nextOffset, isNull);
      expect(h.calls.last.$2, {
        'provider': 'apple',
        'offset': 1,
        'limit': 1,
        'id': 'apple-id',
      });
      await app().play(apple, tracks.items.single.id);
      await app().setEnabled(apple, false);
      expect(h.calls.last.$1, 'applePause');
      await app().setEnabled(apple, true);
      expect(app().state(apple).authorized, isTrue);
      await app().logout(apple);
      await h.restart();
      expect(app().state(apple).authorized, isFalse);
      expect(
        h.calls.where((call) => call.$1 == 'appleAuthorize'),
        hasLength(1),
      );
    },
  );

  test('default constructor uses the fixed macOS method channel', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 'denied';
    });
    final production = AccountController(h.root);
    try {
      await production.install(apple);
      await production.setEnabled(apple, true);
      expect(
        production.state(apple).authorization,
        AccountAuthorization.denied,
      );
      expect(calls.single.method, 'appleStatus');
      expect(calls.single.arguments, {'provider': 'apple'});
    } finally {
      production.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  test(
    'only an enabled Soda plugin can request one parameterless launch',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
      final calls = <MethodCall>[];
      final launch = Completer<void>();
      final launched = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        launched.complete();
        await launch.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controller = AccountController(h.root);
      addTearDown(controller.dispose);

      await expectLater(
        controller.openSodaClient(),
        throwsA(failure(AccountErrorCode.inactive)),
      );
      await controller.install(soda);
      await expectLater(
        controller.openSodaClient(),
        throwsA(failure(AccountErrorCode.inactive)),
      );
      await controller.setEnabled(soda, true);
      expect(calls, isEmpty);
      final opening = controller.openSodaClient();
      await launched.future;
      expect(controller.state(soda).busy, isTrue);
      await expectLater(
        controller.openSodaClient(),
        throwsA(failure(AccountErrorCode.busy)),
      );
      launch.complete();
      await opening;

      expect(calls.single.method, 'openSodaClient');
      expect(calls.single.arguments, isNull);
      expect(controller.state(soda).busy, isFalse);
      expect(
        controller.state(soda).authorization,
        AccountAuthorization.signedOut,
      );
      expect(controller.state(soda).profile, isNull);
      expect(controller.webSnapshot(soda), isNull);
      await controller.setEnabled(soda, false);
      await expectLater(
        controller.openSodaClient(),
        throwsA(failure(AccountErrorCode.inactive)),
      );
      expect(calls, hasLength(1));
    },
  );

  test(
    'Soda launch errors preserve Chinese messages and account settings',
    () async {
      await h.enable(soda);
      final config = File('${h.root.path}/accounts-v1/soda.json');
      final savedConfig = await config.readAsString();
      final errors = [
        ('not_found', AccountErrorCode.notFound, '未找到汽水音乐客户端，请从汽水音乐官网下载安装'),
        (
          'soda_signature_invalid',
          AccountErrorCode.forbidden,
          '汽水音乐客户端签名验证失败，请从汽水音乐官网重新下载安装',
        ),
        ('soda_open_failed', AccountErrorCode.native, '无法打开汽水音乐客户端，请尝试从访达打开'),
      ];
      for (final (nativeCode, code, message) in errors) {
        h.onNative = (method, _) => method == 'openSodaClient'
            ? Future.error(
                PlatformException(code: nativeCode, message: message),
              )
            : null;
        await expectLater(
          app().openSodaClient(),
          throwsA(
            failure(code).having((error) => error.message, 'message', message),
          ),
        );
        final state = app().state(soda);
        expect(state.installed, isTrue);
        expect(state.enabled, isTrue);
        expect(state.busy, isFalse);
        expect(state.authorization, AccountAuthorization.signedOut);
        expect(state.profile, isNull);
        expect(app().webSnapshot(soda), isNull);
      }
      expect(await config.readAsString(), savedConfig);
      expect(
        h.calls.map((call) => call.$1),
        List.filled(errors.length, 'openSodaClient'),
      );
      expect(h.calls.every((call) => call.$2.isEmpty), isTrue);
    },
  );

  test('a host without a library directory keeps settings in memory and skips native accounts', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => calls.add(call),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final transient = AccountController();
    addTearDown(transient.dispose);
    await transient.load();
    expect(transient.loaded, isTrue);
    await transient.install(apple);
    await transient.setEnabled(apple, true);
    expect(transient.state(apple).enabled, isTrue);
    expect(transient.state(apple).capabilities.canAuthorize, isFalse);
    await expectLater(
      transient.login(apple),
      throwsA(failure(AccountErrorCode.unsupported)),
    );
    await expectLater(
      transient.openWebsite(apple),
      throwsA(failure(AccountErrorCode.unsupported)),
    );
    await expectLater(
      transient.openSpotifyAccessSettings(),
      throwsA(failure(AccountErrorCode.unsupported)),
    );
    await transient.install(spotify);
    await transient.logout(spotify);
    expect(calls, isEmpty);

    final fresh = AccountController();
    addTearDown(fresh.dispose);
    await fresh.load();
    expect(fresh.state(apple).installed, isFalse);
  });

  test(
    'a host without a library directory accepts an explicitly mocked adapter',
    () async {
      final calls = <String>[];
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          calls.add(method);
          if (method == 'webSnapshot') return siteSnapshot();
          return null;
        },
      );
      addTearDown(controller.dispose);
      await controller.install(qq);
      await controller.setEnabled(qq, true);
      await controller.navigateWebsite(qq, 'library');
      await controller.syncWebsite(qq);
      expect(controller.webSnapshot(qq)?.state, 'signedIn');
      expect(calls, ['webNavigate', 'webSnapshot']);
    },
  );

  test(
    'an inaccessible settings directory leaves the account controller usable',
    () async {
      final file = File('${h.root.path}/file');
      await file.writeAsString('occupied');
      final controller = AccountController(Directory(file.path));
      addTearDown(controller.dispose);
      await controller.load();
      expect(controller.loaded, isTrue);
      expect(controller.states.every((state) => !state.installed), isTrue);
      await expectLater(
        controller.install(netease),
        throwsA(failure(AccountErrorCode.storage)),
      );
      expect(controller.state(netease).installed, isFalse);
    },
  );

  test(
    'disposing a controller while restoring native state ends load quietly',
    () async {
      await h.enable(apple);
      final requested = Completer<void>();
      final reply = Completer<Object?>();
      h.onNative = (method, _) {
        if (method != 'appleStatus') return null;
        requested.complete();
        return reply.future;
      };
      final controller = h.create();
      var notifications = 0;
      controller.addListener(() => notifications++);
      final load = controller.load();
      await requested.future;
      controller.dispose();
      reply.complete('authorized');
      await load;
      await controller.load();
      expect(controller.loaded, isFalse);
      expect(controller.state(apple).authorized, isFalse);
      expect(notifications, 0);
    },
  );

  test(
    'website fallback reads only on demand and clears on switch or restart',
    () async {
      final routes = {
        netease: (neteasePlaylist, neteaseTrack),
        qq: (
          'https://y.qq.com/n/ryqq_v2/playlist/23',
          'https://y.qq.com/n/ryqq_v2/songDetail/ABC123',
        ),
        kugou: (
          'https://www.kugou.com/songlist/gcid_demo/',
          'https://www.kugou.com/mixsong/demo.html',
        ),
        apple: (
          'https://music.apple.com/library/playlist/p.demo',
          'https://music.apple.com/cn/song/28',
        ),
      };
      h.appleStatus = 'unavailable';
      h.onNative = (method, args) {
        if (method != 'webSnapshot') return null;
        final platform = AccountPlatform.values.byName(
          args['provider'] as String,
        );
        final (playlist, track) = routes[platform]!;
        return Future.value(
          siteSnapshot(
            name: '试听用户',
            playlists: [siteItem(playlist), siteItem(playlist)],
            tracks: [siteItem(track)],
          ),
        );
      };
      AccountPlatform? previous;
      for (final entry in routes.entries) {
        final platform = entry.key;
        await h.enable(platform);
        expect(app().webSnapshot(platform), isNull);
        await expectLater(
          app().syncWebsite(platform),
          throwsA(failure(AccountErrorCode.webClosed)),
        );
        await app().openWebsite(platform);
        if (previous != null) expect(app().webSnapshot(previous), isNull);
        expect(app().webSnapshot(platform), isNull);
        expect(h.calls.last.$1, 'webOpen');
        await app().syncWebsite(platform);
        expect(h.calls.last.$1, 'webSnapshot');
        expect(h.calls.last.$2, {'provider': platform.name});
        final snapshot = app().webSnapshot(platform)!;
        expect(snapshot.state, 'signedIn');
        expect(snapshot.name, '试听用户');
        expect(snapshot.playlists.single.id, entry.value.$1);
        expect(snapshot.tracks.single.sourceUrl.toString(), entry.value.$2);
        expect(snapshot.playlists.clear, throwsUnsupportedError);
        expect(app().state(platform).authorized, isFalse);
        previous = platform;
      }
      for (final platform in [spotify, soda]) {
        await h.enable(platform);
        await expectLater(
          app().syncWebsite(platform),
          throwsA(failure(AccountErrorCode.unsupported)),
        );
        await expectLater(
          app().navigateWebsite(platform, 'library'),
          throwsA(failure(AccountErrorCode.unsupported)),
        );
      }
      expect(h.calls.where((call) => call.$1 == 'webSnapshot'), hasLength(4));
      final settings = Directory('${h.root.path}/accounts-v1');
      await for (final file in settings.list()) {
        final stored = await (file as File).readAsString();
        expect(stored, isNot(contains('试听用户')));
        expect(stored, isNot(contains('https://')));
      }
      await h.restart();
      expect(app().webSnapshot(apple), isNull);
      expect(h.calls.where((call) => call.$1 == 'webSnapshot'), hasLength(4));
    },
  );

  test('website navigation accepts only the current canonical items and entry commands', () async {
    var response = siteSnapshot(
      playlists: [siteItem(neteasePlaylist)],
      tracks: [siteItem(neteaseTrack)],
    );
    h.onNative = (method, _) =>
        method == 'webSnapshot' ? Future.value(response) : null;
    await h.enable(netease);
    await app().openWebsite(netease);
    await app().syncWebsite(netease);
    for (final target in [
      'https://music.163.com/#/playlist?id=82',
      '$neteasePlaylist&secret=x',
      'https://evil.example/#/playlist?id=17',
      'https://y.qq.com/n/ryqq_v2/playlist/23',
    ]) {
      await expectLater(
        app().navigateWebsite(netease, target),
        throwsA(failure(AccountErrorCode.invalidInput)),
      );
    }
    expect(h.calls.last.$1, 'webSnapshot');
    for (final target in [neteasePlaylist, 'library', 'login']) {
      await app().navigateWebsite(netease, target);
      expect(h.calls.last.$1, 'webNavigate');
      expect(h.calls.last.$2, {'provider': 'netease', 'destination': target});
      expect(app().webSnapshot(netease), isNull);
    }
    await expectLater(
      app().navigateWebsite(netease, neteaseTrack),
      throwsA(failure(AccountErrorCode.invalidInput)),
    );
    await app().syncWebsite(netease);
    await app().navigateWebsite(netease, neteaseTrack);
    response = siteSnapshot(state: 'signedOut');
    await app().syncWebsite(netease);
    final expired = app().webSnapshot(netease)!;
    expect(expired.state, 'signedOut');
    expect(expired.playlists, isEmpty);
    expect(expired.tracks, isEmpty);
    await expectLater(
      app().navigateWebsite(netease, neteasePlaylist),
      throwsA(failure(AccountErrorCode.invalidInput)),
    );
  });

  test(
    'website rejects false status and malformed or over-limit data',
    () async {
      Object? response;
      h.onNative = (method, _) =>
          method == 'webSnapshot' ? Future.value(response) : null;
      await h.enable(netease);
      await app().openWebsite(netease);
      for (final malformed in [
        null,
        {...siteSnapshot(), 'state': true},
        siteSnapshot(state: 'authorized'),
        siteSnapshot(state: 'unknown', name: '试听用户'),
        siteSnapshot(state: 'loading', tracks: [siteItem(neteaseTrack)]),
        siteSnapshot(
          state: 'signedOut',
          playlists: [siteItem(neteasePlaylist)],
        ),
        siteSnapshot(name: 'demo@example.com'),
        siteSnapshot(name: '名' * 161),
        {...siteSnapshot(), 'message': '字' * 513},
        siteSnapshot(playlists: List.filled(101, siteItem(neteasePlaylist))),
        siteSnapshot(playlists: [siteItem(neteaseTrack)]),
        siteSnapshot(playlists: [siteItem('$neteasePlaylist&cookie=hidden')]),
        siteSnapshot(
          playlists: [
            siteItem('https://music.163.com@host.example/#/playlist?id=17'),
          ],
        ),
        siteSnapshot(
          playlists: [siteItem('https://music.163.com:443/#/playlist?id=17')],
        ),
        siteSnapshot(
          playlists: [
            {...siteItem(neteasePlaylist), 'subtitle': '歌\u0000曲'},
          ],
        ),
      ]) {
        response = malformed;
        await expectLater(
          app().syncWebsite(netease),
          throwsA(failure(AccountErrorCode.invalidResponse)),
        );
        expect(app().webSnapshot(netease), isNull);
        expect(app().state(netease).authorized, isFalse);
      }
      for (final state in ['unknown', 'loading', 'signedOut', 'signedIn']) {
        response = siteSnapshot(state: state);
        await app().syncWebsite(netease);
        expect(app().webSnapshot(netease)?.state, state);
      }
      await expectLater(
        app().playlists(netease),
        throwsA(failure(AccountErrorCode.unsupported)),
      );
    },
  );

  test('website repeats, switches and reopen ignore prior replies', () async {
    final reads = StreamController<Completer<Object?>>();
    addTearDown(reads.close);
    final pending = StreamIterator(reads.stream);
    addTearDown(pending.cancel);
    h.onNative = (method, _) {
      if (method != 'webSnapshot') return null;
      final request = Completer<Object?>();
      reads.add(request);
      return request.future;
    };
    await h.enable(netease);
    await h.enable(qq);
    await app().openWebsite(netease);
    final first = app().syncWebsite(netease);
    final firstCancelled = expectLater(
      first,
      throwsA(failure(AccountErrorCode.cancelled)),
    );
    expect(await pending.moveNext(), isTrue);
    final firstReply = pending.current;
    expect(app().webSnapshot(netease)?.state, 'loading');

    final second = app().syncWebsite(netease);
    expect(await pending.moveNext(), isTrue);
    pending.current.complete(siteSnapshot(name: '最新用户'));
    await second;
    await firstCancelled;
    firstReply.complete(siteSnapshot(name: '旧用户'));
    await Future<void>.delayed(Duration.zero);
    expect(app().webSnapshot(netease)?.name, '最新用户');

    for (final platform in [qq, netease]) {
      final current = app().syncWebsite(netease);
      final cancelled = expectLater(
        current,
        throwsA(failure(AccountErrorCode.cancelled)),
      );
      expect(await pending.moveNext(), isTrue);
      await app().openWebsite(platform);
      await cancelled;
      pending.current.complete(siteSnapshot(name: '已过期'));
      await Future<void>.delayed(Duration.zero);
      expect(app().webSnapshot(netease), isNull);
      expect(app().webSnapshot(qq), isNull);
    }
  });

  test(
    'native website invalidation and close clear data and cancel pending reads',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
      final production = AccountController(h.root);
      final readStarted = Completer<void>();
      final lateReply = Completer<Object?>();
      var holdRead = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'webSnapshot') return null;
        if (holdRead) {
          readStarted.complete();
          return lateReply.future;
        }
        return siteSnapshot(name: '试听用户', tracks: [siteItem(neteaseTrack)]);
      });
      Future<void> event(String method, AccountPlatform platform) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall(method, {'provider': platform.name}),
          ),
          null,
        );
      }

      try {
        await production.install(netease);
        await production.setEnabled(netease, true);
        await production.openWebsite(netease);
        await production.syncWebsite(netease);
        await event('webClosed', qq);
        expect(production.webSnapshot(netease)?.state, 'signedIn');
        await event('webInvalidated', netease);
        expect(production.webSnapshot(netease), isNull);
        await production.syncWebsite(netease);
        expect(production.webSnapshot(netease)?.tracks.single.id, neteaseTrack);

        holdRead = true;
        final read = production.syncWebsite(netease);
        final closed = expectLater(
          read,
          throwsA(failure(AccountErrorCode.webClosed)),
        );
        await readStarted.future;
        await event('webClosed', netease);
        expect(production.webSnapshot(netease), isNull);
        await closed;
        await expectLater(
          production.syncWebsite(netease),
          throwsA(failure(AccountErrorCode.webClosed)),
        );
        holdRead = false;
        await production.openWebsite(netease);
        expect(production.webSnapshot(netease), isNull);
        await production.syncWebsite(netease);
        lateReply.complete(siteSnapshot(name: '关闭前用户'));
        await Future<void>.delayed(Duration.zero);
        expect(production.webSnapshot(netease)?.name, '试听用户');
      } finally {
        production.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
  );

  for (final action in ['disable', 'logout', 'uninstall', 'restart']) {
    test(
      'website $action clears the session before delayed work can finish',
      () async {
        await h.enable(netease);
        await app().openWebsite(netease);
        final started = Completer<void>();
        final reply = Completer<Object?>();
        h.onNative = (method, _) {
          if (method != 'webSnapshot') return null;
          started.complete();
          return reply.future;
        };
        final read = app().syncWebsite(netease);
        final cancelled = expectLater(
          read,
          throwsA(failure(AccountErrorCode.cancelled)),
        );
        await started.future;
        final cleanup = switch (action) {
          'disable' => app().setEnabled(netease, false),
          'logout' => app().logout(netease),
          'restart' => h.restart(),
          _ => app().uninstall(netease),
        };
        expect(app().webSnapshot(netease), isNull);
        await cleanup;
        await cancelled;
        reply.complete(siteSnapshot(name: '已过期'));
        await Future<void>.delayed(Duration.zero);
        expect(app().webSnapshot(netease), isNull);
        expect(h.calls.map((call) => call.$1), [
          'webOpen',
          'webSnapshot',
          'webClose',
          if (action == 'logout' || action == 'uninstall') 'webClear',
        ]);
      },
    );
  }

  test(
    'website reports native closure and timeout and allows explicit retry',
    () async {
      await h.enable(netease);
      await app().openWebsite(netease);
      h.onNative = (method, _) => switch (method) {
        'webSnapshot' => Future.error(PlatformException(code: 'web_closed')),
        _ => null,
      };
      await expectLater(
        app().syncWebsite(netease),
        throwsA(
          failure(AccountErrorCode.webClosed)
              .having((error) => error.message, 'message', contains('重新打开')),
        ),
      );
      expect(app().webSnapshot(netease), isNull);
      await app().navigateWebsite(netease, 'login');
      expect(h.calls.last.$1, 'webNavigate');
      final lateRead = Completer<Object?>();
      h.onNative = (method, _) =>
          method == 'webSnapshot' ? lateRead.future : null;
      await runZoned(
        () => expectLater(
          app().syncWebsite(netease),
          throwsA(failure(AccountErrorCode.timeout)),
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (_, parent, zone, duration, callback) =>
              parent.createTimer(
                zone,
                duration == const Duration(seconds: 5)
                    ? Duration.zero
                    : duration,
                callback,
              ),
        ),
      );
      expect(app().webSnapshot(netease), isNull);
      h.onNative = (method, _) =>
          method == 'webSnapshot' ? Future.value(siteSnapshot()) : null;
      await app().syncWebsite(netease);
      lateRead.complete(siteSnapshot(name: '超时回包'));
      await Future<void>.delayed(Duration.zero);
      expect(app().webSnapshot(netease)?.state, 'signedIn');
      expect(app().webSnapshot(netease)?.name, isEmpty);
      expect(h.calls.where((call) => call.$1 == 'webSnapshot'), hasLength(3));
    },
  );

  test(
    'Apple website login grants no MusicKit access and clears once connected',
    () async {
      await h.enable(apple);
      await app().openWebsite(apple);
      h.onNative = (method, _) =>
          method == 'webSnapshot' ? Future.value(siteSnapshot()) : null;
      await app().syncWebsite(apple);
      await expectLater(
        app().playlists(apple),
        throwsA(failure(AccountErrorCode.unauthorized)),
      );
      await app().login(apple);
      expect(app().state(apple).authorized, isTrue);
      expect(app().webSnapshot(apple), isNull);
      await expectLater(
        app().syncWebsite(apple),
        throwsA(failure(AccountErrorCode.unsupported)),
      );
      expect((await app().playlists(apple)).items, hasLength(1));

      h.onNative = (method, _) => method == 'applePlaylists'
          ? Future.error(PlatformException(code: 'unauthorized'))
          : null;
      await expectLater(
        app().playlists(apple),
        throwsA(failure(AccountErrorCode.unauthorized)),
      );
      expect(app().state(apple).authorized, isFalse);
      await h.restart();
      expect(app().state(apple).authorized, isFalse);
      await app().login(apple);
      expect(app().state(apple).authorized, isTrue);
    },
  );

  test(
    'Apple authorization timeout leaves the previous request unable to link',
    () async {
      await h.enable(apple);
      final lateAuthorization = Completer<Object?>();
      h.onNative = (method, _) =>
          method == 'appleAuthorize' ? lateAuthorization.future : null;
      await runZoned(
        () => expectLater(
          app().login(apple),
          throwsA(failure(AccountErrorCode.timeout)),
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (_, parent, zone, duration, callback) =>
              parent.createTimer(
                zone,
                duration == const Duration(minutes: 3)
                    ? Duration.zero
                    : duration,
                callback,
              ),
        ),
      );
      lateAuthorization.complete('authorized');
      await Future<void>.delayed(Duration.zero);
      expect(app().state(apple).authorization, AccountAuthorization.signedOut);
      h.onNative = null;
      await app().login(apple);
      expect(app().state(apple).authorized, isTrue);
    },
  );

  test(
    'a transient Spotify Keychain read failure can be retried while enabled',
    () async {
      await h.login();
      h.onNative = (method, _) => method == 'secretRead'
          ? Future.error(PlatformException(code: 'keychain_denied'))
          : null;
      await h.restart();
      expect(
        app().state(spotify).authorization,
        AccountAuthorization.unavailable,
      );
      h.onNative = null;
      await app().setEnabled(spotify, true);
      expect(app().state(spotify).authorized, isTrue);
      expect(h.requests, hasLength(2));
    },
  );

  test('Spotify API rejection after a proactive refresh signs out without a second refresh', () async {
    await h.login();
    h.date = h.date.add(const Duration(hours: 2));
    h.respond = (request, _) => request.uri.path == '/api/token'
        ? token(access: 'updated-token')
        : const SpotifyResponse(401);
    await expectLater(
      app().readSpotifyProfile(),
      throwsA(failure(AccountErrorCode.unauthorized)),
    );
    expect(h.requests.skip(2).map((request) => request.uri.path), [
      '/api/token',
      '/v1/me',
    ]);
    expect(h.secrets, isEmpty);
    expect(app().state(spotify).authorized, isFalse);
  });

  test(
    'Spotify PKCE, least scopes, profile and Keychain-only credentials',
    () async {
      final url = await h.login();
      final params = url.queryParameters;
      expect(url.origin, 'https://accounts.spotify.com');
      expect(url.path, '/authorize');
      expect(params['client_id'], clientId);
      expect(params['state'], h.state);
      expect(h.state, matches(r'^[A-Za-z0-9_-]{43}$'));
      expect(params['code_challenge_method'], 'S256');
      expect(params['scope']!.split(' ').toSet(), {
        'playlist-read-private',
        'user-library-read',
        'user-read-playback-state',
        'user-modify-playback-state',
      });
      final exchange = h.requests.first;
      final fields = Uri.splitQueryString(exchange.body!);
      final verifier = fields['code_verifier']!;
      expect(exchange.uri.toString(), 'https://accounts.spotify.com/api/token');
      expect(exchange.method, 'POST');
      expect(fields['grant_type'], 'authorization_code');
      expect(fields['code'], 'one-time-code');
      expect(fields['redirect_uri'], h.callback.redirectUri.toString());
      expect(params['redirect_uri'], fields['redirect_uri']);
      expect(verifier, matches(r'^[A-Za-z0-9_-]{43}$'));
      expect(verifier, isNot(h.state));
      expect(
        params['code_challenge'],
        base64Url
            .encode(sha256.convert(ascii.encode(verifier)).bytes)
            .replaceAll('=', ''),
      );
      expect(fields.containsKey('client_secret'), isFalse);
      expect(h.callback.closed, isTrue);
      expect(h.requests.last.headers['Authorization'], 'Bearer access-fake');
      expect(app().state(spotify).profile!.name, '试听账号');
      expect(h.secrets['spotify'], contains('refresh-fake'));
      final files = await h.root
          .list(recursive: true)
          .where((entry) => entry is File)
          .toList();
      final settings = await (files.single as File).readAsString();
      for (final secret in ['access-fake', 'refresh-fake', 'demo-user']) {
        expect(settings, isNot(contains(secret)));
      }
      await h.restart();
      expect(app().state(spotify).authorized, isTrue);
      expect(app().state(spotify).profile, isNull);
      expect(h.requests, hasLength(2));
      await app().openSpotifyAccessSettings();
      expect(h.calls.last.$2['url'], 'https://www.spotify.com/account/apps/');
    },
  );

  test(
    'Spotify uses the stable account identity with legacy profile support',
    () async {
      await h.login();
      expect(app().state(spotify).profile!.id, 'demo-user');
      for (final (response, expected) in [
        ({'account_id': 'public42', 'id': 'old', 'display_name': '乐迷'}, '乐迷'),
        ({'account_id': 'public42', 'id': 'renamed'}, 'renamed'),
        ({'account_id': 'public42'}, 'Spotify 用户'),
      ]) {
        h.respond = (request, _) => jsonReply(response);
        final profile = await app().readSpotifyProfile();
        expect(profile.id, 'public42');
        expect(profile.name, expected);
      }
      h.respond = (request, _) =>
          jsonReply({'account_id': ' ', 'display_name': '乐迷'});
      await expectLater(
        app().readSpotifyProfile(),
        throwsA(failure(AccountErrorCode.invalidResponse)),
      );
    },
  );

  test('Spotify playlist search skips unavailable rows and never follows remote links', () async {
    expect(app().supportsPlaylistSearch(spotify), isFalse);
    await h.login();
    expect(app().supportsPlaylistSearch(spotify), isTrue);
    expect(app().supportsPlaylistSearch(spotify, web: true), isFalse);
    await expectLater(
      app().searchPlaylists(
        spotify,
        'private',
        web: true,
        search: AccountOperation(),
      ),
      throwsA(failure(AccountErrorCode.unsupported)),
    );
    h.respond = (request, _) {
      expect(request.uri.path, '/v1/search');
      expect(request.uri.queryParameters, {
        'q': 'Late night',
        'type': 'playlist',
        'limit': '4',
        'offset': '4',
      });
      return jsonReply({
        'playlists': {
          'items': [
            null,
            {'name': 'invalid', 'id': 'path/x'},
            {'name': ' ', 'id': 'bad'},
            {
              'name': 'Quiet',
              'id': '1BxfuPKGuaTgP7aM0Bbdwr',
              'owner': {'display_name': 'Luna'},
            },
          ],
          'next': 'https://example.invalid/next',
        },
      });
    };
    final page = await app().searchPlaylists(
      spotify,
      '  Late night ',
      offset: 4,
      limit: 4,
      search: AccountOperation(),
    );
    expect(page.nextOffset, 8);
    expect(page.items.single.name, 'Quiet');
    expect(page.items.single.subtitle, 'Luna');
    expect(
      page.items.single.sourceUrl.toString(),
      'https://open.spotify.com/playlist/1BxfuPKGuaTgP7aM0Bbdwr',
    );
    h.respond = (request, _) {
      expect(request.uri.path, '/v1/playlists/1BxfuPKGuaTgP7aM0Bbdwr/items');
      return jsonReply({
        'next': null,
        'items': [
          {
            'item': {
              'type': 'track',
              'id': '1',
              'name': 'Midnight',
              'artists': [
                {'name': 'Luna'},
              ],
            },
          },
        ],
      });
    };
    final songs = await app().tracks(spotify, page.items.single.id);
    expect(songs.items.single.name, 'Midnight');
  });

  test('Spotify uses current playlist endpoint and ignores returned pagination URLs', () async {
    await h.login();
    h.respond = (request, _) => switch (request.uri.path) {
      '/v1/me/playlists' => jsonReply({
        'limit': 2,
        'next': 'https://example.invalid/server-supplied',
        'items': [
          {
            'id': 'p1',
            'name': '我的歌单',
            'owner': {'display_name': '我'},
          },
        ],
      }),
      '/v1/playlists/p1/items' => jsonReply({
        'next': null,
        'items': [
          {
            'item': {
              'id': 't1',
              'name': '音乐',
              'type': 'track',
              'artists': [
                {'name': '歌手'},
              ],
            },
          },
          {'item': null},
          {
            'is_local': true,
            'item': {'id': 'local', 'name': '本地', 'type': 'track'},
          },
          {
            'item': {'id': 'ep', 'name': '播客', 'type': 'episode'},
          },
          {
            'track': {'id': 't2', 'name': '早期字段', 'type': 'track'},
          },
          {
            'item': {
              'id': 'off',
              'name': '不可播',
              'type': 'track',
              'is_playable': false,
            },
          },
        ],
      }),
      _ => throw StateError('Unexpected request'),
    };
    final page = await app().playlists(spotify, offset: 20, limit: 2);
    expect(
      page.items.first.sourceUrl.toString(),
      'https://open.spotify.com/playlist/p1',
    );
    expect(page.nextOffset, 22);
    expect(h.requests.last.uri.queryParameters, {'offset': '20', 'limit': '2'});
    final tracks = await app().tracks(spotify, 'p1');
    expect(tracks.items.map((item) => item.id), ['t1', 't2']);
    expect(tracks.items.first.subtitle, '歌手');
    expect(tracks.hasMore, isFalse);
    await expectLater(
      app().tracks(spotify, '../me'),
      throwsA(failure(AccountErrorCode.invalidInput)),
    );
    await expectLater(
      app().playlists(spotify, limit: 51),
      throwsA(failure(AccountErrorCode.invalidInput)),
    );
    expect(
      h.requests.every((request) => request.uri.host.endsWith('.spotify.com')),
      isTrue,
    );
  });

  test(
    'Spotify selects a fresh, unrestricted Connect device for each command',
    () async {
      await h.login();
      h.respond = (request, _) => request.uri.path.endsWith('/devices')
          ? jsonReply({
              'devices': [
                {
                  'id': 'denied',
                  'name': '不可控',
                  'type': 'Computer',
                  'is_active': true,
                  'is_restricted': true,
                  'is_private_session': false,
                },
                {
                  'id': 'speaker',
                  'name': '音箱',
                  'type': 'Speaker',
                  'is_active': false,
                  'is_restricted': false,
                  'is_private_session': false,
                },
                {
                  'id': 'desktop',
                  'name': '电脑',
                  'type': 'Computer',
                  'is_active': true,
                  'is_restricted': false,
                  'is_private_session': false,
                },
              ],
            })
          : const SpotifyResponse(204);
      expect((await app().playbackDevices(spotify)).map((item) => item.id), [
        'speaker',
        'desktop',
      ]);
      await app().play(spotify, 'song42', deviceId: 'speaker');
      expect(h.requests.last.uri.path, '/v1/me/player/play');
      expect(h.requests.last.uri.queryParameters, {'device_id': 'speaker'});
      expect(jsonDecode(h.requests.last.body!), {
        'uris': ['spotify:track:song42'],
      });
      await app().pause(spotify);
      expect(h.requests.last.uri.path, '/v1/me/player/pause');
      expect(h.requests.last.uri.queryParameters, {'device_id': 'desktop'});
      await app().resume(spotify);
      expect(h.requests.last.method, 'PUT');
      expect(h.requests.last.body, isNull);
      await expectLater(
        app().pause(spotify, deviceId: 'denied'),
        throwsA(failure(AccountErrorCode.noDevice)),
      );
      expect(h.requests.last.uri.path, '/v1/me/player/devices');
    },
  );

  test(
    'Spotify refreshes an expired access token and clears the six-month grant',
    () async {
      await h.login();
      h.date = h.date.add(const Duration(minutes: 61));
      h.respond = (request, _) {
        if (request.uri.path == '/api/token') {
          expect(Uri.splitQueryString(request.body!), {
            'grant_type': 'refresh_token',
            'refresh_token': 'refresh-fake',
            'client_id': clientId,
          });
          return token(access: 'new-access', refresh: null);
        }
        expect(request.headers['Authorization'], 'Bearer new-access');
        return jsonReply({'items': [], 'next': null});
      };
      await app().playlists(spotify);
      expect(h.secrets['spotify'], contains('new-access'));
      expect(h.secrets['spotify'], contains('refresh-fake'));
      h.date = DateTime.utc(2026, 7, 31, 12);
      await expectLater(
        app().playlists(spotify),
        throwsA(failure(AccountErrorCode.unauthorized)),
      );
      expect(h.secrets, isEmpty);
      expect(app().state(spotify).authorized, isFalse);
      expect(h.requests, hasLength(4));
    },
  );

  for (final invalidGrant in [true, false]) {
    test(
      'Spotify clears the grant on ${invalidGrant ? 'invalid_grant' : 'repeated 401'}',
      () async {
        await h.login();
        h.respond = (request, _) => request.uri.path == '/api/token'
            ? (invalidGrant
                  ? jsonReply({'error': 'invalid_grant'}, status: 400)
                  : token(access: 'rotated'))
            : const SpotifyResponse(401);
        await expectLater(
          app().readSpotifyProfile(),
          throwsA(failure(AccountErrorCode.unauthorized)),
        );
        expect(h.requests.skip(2).map((request) => request.uri.path), [
          '/v1/me',
          '/api/token',
          if (!invalidGrant) '/v1/me',
        ]);
        expect(h.secrets, isEmpty);
      },
    );
  }

  test(
    'Spotify rejects redirects and backs off without automatic retries',
    () async {
      await h.login();
      h.respond = (_, _) =>
          const SpotifyResponse(302, body: 'https://example.invalid');
      await expectLater(
        app().playlists(spotify),
        throwsA(failure(AccountErrorCode.forbidden)),
      );
      expect(h.requests, hasLength(3));
      h.respond = (_, _) => const SpotifyResponse(429, retryAfter: '30');
      await expectLater(
        app().playlists(spotify),
        throwsA(
          failure(AccountErrorCode.rateLimited).having(
            (error) => error.retryAfter,
            'retryAfter',
            const Duration(seconds: 30),
          ),
        ),
      );
      h.date = h.date.add(const Duration(seconds: 10));
      await expectLater(
        app().playlists(spotify),
        throwsA(failure(AccountErrorCode.rateLimited)),
      );
      expect(h.requests, hasLength(4));
      h.date = h.date.add(const Duration(seconds: 20));
      h.respond = (_, _) => jsonReply({'items': [], 'next': null});
      await app().playlists(spotify);
      expect(h.requests, hasLength(5));
    },
  );

  for (final disable in [true, false]) {
    test('${disable ? 'disable' : 'cancel'} closes a pending login', () async {
      await h.enable(spotify);
      final login = app().login(spotify);
      final expectation = expectLater(
        login,
        throwsA(failure(AccountErrorCode.cancelled)),
      );
      await h.browser.future;
      if (disable) {
        await app().setEnabled(spotify, false);
      } else {
        app().cancelLogin(spotify);
      }
      h.callback.result.complete('late-code');
      await expectation;
      expect(h.callback.closed, isTrue);
      expect(h.requests, isEmpty);
      expect(h.secrets, isEmpty);
      expect(app().state(spotify).enabled, !disable);
    });
  }

  test('uninstall cancels HTTP and ignores a late success', () async {
    await h.login();
    final started = Completer<void>();
    final cancelled = Completer<void>();
    final reply = Completer<SpotifyResponse>();
    h.respond = (_, operation) {
      operation.onCancel(cancelled.complete);
      started.complete();
      return reply.future;
    };
    final page = app().playlists(spotify);
    final expectation = expectLater(
      page,
      throwsA(failure(AccountErrorCode.cancelled)),
    );
    await started.future;
    await app().uninstall(spotify);
    await cancelled.future;
    reply.complete(jsonReply({'items': [], 'next': null}));
    await expectation;
    expect(h.requests, hasLength(3));
    expect(h.secrets, isEmpty);
    await h.restart();
    expect(app().state(spotify).installed, isFalse);
  });

  test('logout wins over an in-flight Keychain write', () async {
    final writing = Completer<void>();
    final release = Completer<void>();
    h.beforeWrite = () {
      writing.complete();
      return release.future;
    };
    await h.enable(spotify);
    final login = app().login(spotify);
    final expectation = expectLater(
      login,
      throwsA(failure(AccountErrorCode.cancelled)),
    );
    await h.browser.future;
    h.callback.result.complete('late-write');
    await writing.future;
    final logout = app().logout(spotify);
    release.complete();
    await logout;
    await expectation;
    expect(h.secrets, isEmpty);
    expect(app().state(spotify).authorized, isFalse);
  });

  test(
    'disabled Spotify restores local access on re-enable without starting HTTP',
    () async {
      await h.login();
      await app().setEnabled(spotify, false);
      expect(app().state(spotify).authorized, isFalse);
      expect(h.secrets, isNotEmpty);
      await h.restart();
      expect(app().state(spotify).enabled, isFalse);
      await expectLater(
        app().playlists(spotify),
        throwsA(failure(AccountErrorCode.inactive)),
      );
      await app().setEnabled(spotify, true);
      expect(app().state(spotify).authorized, isTrue);
      expect(h.requests, hasLength(2));
    },
  );

  test('failed uninstall stays off and can retry cleanup', () async {
    await h.login();
    h.failDelete = true;
    await expectLater(
      app().uninstall(spotify),
      throwsA(failure(AccountErrorCode.storage)),
    );
    expect(app().state(spotify).enabled, isFalse);
    expect(app().state(spotify).installed, isTrue);
    await h.restart();
    expect(app().state(spotify).enabled, isFalse);
    h.failDelete = false;
    await app().uninstall(spotify);
    expect(app().state(spotify).installed, isFalse);
    expect(h.secrets, isEmpty);
  });

  test('failed Keychain deletion does not re-link on restart', () async {
    await h.login();
    h.failDelete = true;
    await expectLater(
      app().logout(spotify),
      throwsA(failure(AccountErrorCode.storage)),
    );
    expect(h.secrets, isNotEmpty);
    await h.restart();
    expect(app().state(spotify).authorized, isFalse);
  });

  test(
    'changing public Client ID clears the grant and override persists',
    () async {
      await h.login();
      await expectLater(
        app().setSpotifyClientId('bad'),
        throwsA(failure(AccountErrorCode.invalidInput)),
      );
      expect(app().state(spotify).authorized, isTrue);
      await app().setSpotifyClientId(changedClientId);
      expect(h.secrets, isEmpty);
      expect(app().state(spotify).authorized, isFalse);
      await h.restart();
      expect(app().spotifyClientId, changedClientId);
      await app().setSpotifyClientId(null);
      expect(app().spotifyClientId, clientId);
    },
  );
}
