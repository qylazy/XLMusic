import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/accounts.dart' as accounts show AccountPage;
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/cloud_art_preference.dart';
import 'package:xl_music/src/mobile/account_mobile_channel.dart'
    show MobileCatalogSong, MobileTonePill;
import 'package:xl_music/src/mobile/accounts.dart';
import 'package:xl_music/src/mobile/neon_tokens.dart';

final class _StubQrProvider implements QrAccountProvider {
  _StubQrProvider({required this.methods, required this.hosts});

  @override
  final Map<String, String> methods;

  @override
  final List<String> hosts;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'https://example.com/xlmusic-stub-$method',
      );

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.waiting);

  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => const AccountProfile('u-100', '测试音乐人');

  @override
  Future<accounts.AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async => accounts.AccountPage(const [], null);
}

Widget _wrapMobileApp({
  required Widget home,
  Brightness brightness = Brightness.light,
  AppLanguage language = AppLanguage.chinese,
  bool disableAnimations = false,
  double textScale = 1.0,
  bool cloudArt = true,
}) {
  return AppLanguageScope(
    language: language,
    child: CloudArtPreference(
      enabled: cloudArt,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: neonMobileTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disableAnimations,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
}

Future<void> _setPhoneSize(
  WidgetTester tester, [
  Size size = const Size(390, 844),
]) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mobileAccountsChannel, null);
    appLanguage.value = AppLanguage.chinese;
  });

  test('local player launch passes only a supported provider name', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mobileAccountsChannel, (call) async {
          calls.add(call);
          return call.arguments['provider'] == 'apple';
        });
    const bridge = MobileAccountBridge();
    expect(await bridge.openPlayerApp(AccountPlatform.apple), isTrue);
    expect(await bridge.openPlayerApp(AccountPlatform.spotify), isFalse);
    expect(await bridge.openPlayerApp(AccountPlatform.netease), isFalse);
    expect(calls.map((call) => call.method), [
      'openPlayerApp',
      'openPlayerApp',
    ]);
    expect(calls.map((call) => call.arguments), [
      {'provider': 'apple'},
      {'provider': 'spotify'},
    ]);
  });

  for (final platform in [AccountPlatform.apple, AccountPlatform.spotify]) {
    testWidgets(
      'first local $platform connection reveals the grant before any native action',
      (tester) async {
        await _setPhoneSize(tester, const Size(360, 640));
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(mobileAccountsChannel, (call) async {
              calls.add(call.method);
              if (call.method == 'mediaAccess') return false;
              return null;
            });
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            calls.add(method);
            return method == 'appleStatus' ? 'unavailable' : null;
          },
        );
        addTearDown(controller.dispose);
        await controller.load();
        await tester.pumpWidget(
          _wrapMobileApp(
            language: AppLanguage.english,
            disableAnimations: platform == AccountPlatform.spotify,
            home: MobileAccountsPage(
              controller: controller,
              initialPlatform: platform,
              onLibrary: (_, _) => fail('no linked library'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final first = find.byKey(
          ValueKey('mobile-hero-local-connect-${platform.name}'),
        );
        final grant = find.byKey(
          ValueKey('mobile-media-access-request-${platform.name}'),
        );
        expect(first.hitTestable(), findsOneWidget);
        expect(grant.hitTestable(), findsNothing);
        await tester.tap(first);
        await tester.pumpAndSettle();
        expect(grant.hitTestable(), findsOneWidget);
        expect(find.textContaining('请先授权'), findsNothing);
        expect(calls, isNot(contains('requestMediaAccess')));
        expect(calls, isNot(contains('desktopConnect')));
        expect(calls, isNot(contains('openPlayerApp')));
      },
    );

    testWidgets(
      'opening $platform is explicit and needs no notification grant',
      (tester) async {
        await _setPhoneSize(tester, const Size(360, 640));
        final calls = <MethodCall>[];
        final lateReply = Completer<bool>();
        var deferReply = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(mobileAccountsChannel, (call) async {
              calls.add(call);
              if (call.method == 'mediaAccess') return false;
              if (call.method == 'openPlayerApp') {
                if (deferReply) return lateReply.future;
                return false;
              }
              return null;
            });
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async =>
              method == 'appleStatus' ? 'unavailable' : null,
        );
        addTearDown(controller.dispose);
        await controller.load();
        await controller.install(platform);
        await controller.setEnabled(platform, true);
        await tester.pumpWidget(
          _wrapMobileApp(
            home: MobileAccountsPage(
              controller: controller,
              initialPlatform: platform,
              onLibrary: (_, _) =>
                  fail('launch must not assume library access'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byKey(
          ValueKey('mobile-local-open-app-${platform.name}'),
        );
        await tester.scrollUntilVisible(
          button,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(calls.any((call) => call.method == 'openPlayerApp'), isFalse);
        expect(button.hitTestable(), findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(
          calls.singleWhere((call) => call.method == 'openPlayerApp').arguments,
          {'provider': platform.name},
        );
        expect(
          calls.any((call) => call.method == 'requestMediaAccess'),
          isFalse,
        );
        expect(find.textContaining('请先在本机安装官方应用'), findsOneWidget);
        final overview = find.byKey(
          const ValueKey('mobile-accounts-all-platforms'),
        );
        await tester.tap(overview);
        await tester.pumpAndSettle();
        expect(find.textContaining('请先在本机安装官方应用'), findsNothing);

        final row = find.byKey(
          ValueKey('mobile-platform-row-${platform.name}'),
        );
        await tester.scrollUntilVisible(
          row,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(row);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          button,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        deferReply = true;
        await tester.tap(button);
        await tester.pump();
        expect(calls.where((c) => c.method == 'openPlayerApp'), hasLength(2));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        lateReply.complete(false);
        await tester.pumpAndSettle();
        expect(find.textContaining('请先在本机安装官方应用'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'late transport events cannot reconnect or grant library access',
    () async {
      const provider = AccountPlatform.spotify;
      const event = {
        'state': 'playing',
        'library': false,
        'track': {'id': 'desktop:now', 'name': 'One'},
      };
      final controller = AccountController.withDependencies(
        nativeCall: (method, arguments) async =>
            method == 'desktopConnect' ? event : null,
      );
      addTearDown(controller.dispose);
      controller.updateLinkedPlayer(provider, event);
      expect(controller.playerStatus(provider), isNull);
      await controller.connectPlayer(provider);
      controller.updateLinkedPlayer(provider, {
        ...event,
        'state': 'stopped',
        'library': true,
      });
      controller.updateLinkedPlayer(provider, {...event, 'state': 'invalid'});
      expect(controller.playerStatus(provider)?.playing, isTrue);
      expect(controller.playerStatus(provider)?.hasLibrary, isFalse);
      await controller.logout(provider);
      controller.updateLinkedPlayer(provider, event);
      expect(controller.playerStatus(provider), isNull);
      expect(controller.state(provider).authorized, isFalse);
    },
  );

  test('official song handoff passes public catalog IDs only', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mobileAccountsChannel, (call) async {
          calls.add(call);
          return true;
        });
    const songs = {
      AccountPlatform.apple: 'https://music.apple.com/cn/song/123',
      AccountPlatform.netease: 'https://music.163.com/#/song?id=123',
      AccountPlatform.kugou: 'https://www.kugou.com/mixsong/123.html',
      AccountPlatform.qq: 'https://y.qq.com/n/ryqq_v2/songDetail/123',
    };
    for (final entry in songs.entries) {
      final song = MobileCatalogSong.parse(entry.key, entry.value)!;
      expect(await const MobileAccountBridge().openCatalogSong(song), isTrue);
      expect(calls.last.method, 'openCatalogSong');
      expect(calls.last.arguments, {
        'provider': entry.key.name,
        'id': '123',
        if (entry.key == AccountPlatform.apple) 'region': 'cn',
      });
      for (final invalid in [
        '${entry.value}?state=private',
        '${entry.value}#extra',
        '${entry.value}\n',
        ' ${entry.value}',
        entry.value.replaceFirst('https:', 'http:'),
        entry.value.replaceFirst('123', '../123'),
        entry.value.replaceFirst('123', '123%26id=42'),
      ]) {
        expect(MobileCatalogSong.parse(entry.key, invalid), isNull);
      }
    }
    expect(
      MobileCatalogSong.parse(
        AccountPlatform.apple,
        'https://music.apple.com/library/playlist/p.private',
      ),
      isNull,
    );
  });

  testWidgets(
    'overview lists all 6 platforms, enters detail, and pops Scaffold cleanly',
    (tester) async {
      await _setPhoneSize(tester);
      final secrets = <String, String>{};
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            case 'appleStatus':
              return 'unavailable';
            default:
              return null;
          }
        },
        qrProviders: {
          AccountPlatform.netease: _StubQrProvider(
            methods: const {'app': '网易云音乐 App 扫码'},
            hosts: const ['music.163.com'],
          ),
          AccountPlatform.qq: _StubQrProvider(
            methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
            hosts: const ['y.qq.com'],
          ),
          AccountPlatform.kugou: _StubQrProvider(
            methods: const {'kugou': '酷狗音乐扫码'},
            hosts: const ['www.kugou.com'],
          ),
          AccountPlatform.soda: _StubQrProvider(
            methods: const {'douyin': '抖音扫码'},
            hosts: const ['qishui.douyin.com'],
          ),
        },
      );
      addTearDown(controller.dispose);
      await controller.load();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mobileAccountsChannel, (call) async {
            if (call.method == 'mediaAccess') return false;
            return true;
          });

      var popped = false;
      final libraries = <(AccountPlatform, bool)>[];

      await tester.pumpWidget(
        _wrapMobileApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  key: const ValueKey('open-accounts'),
                  onPressed: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => MobileAccountsPage(
                          controller: controller,
                          onLibrary: (platform, web) =>
                              libraries.add((platform, web)),
                        ),
                      ),
                    );
                    popped = true;
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('open-accounts')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mobile-accounts-scaffold')),
        findsOneWidget,
      );
      for (final platform in AccountPlatform.values) {
        final row = find.byKey(
          ValueKey('mobile-platform-row-${platform.name}'),
        );
        await tester.scrollUntilVisible(
          row,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        expect(row, findsOneWidget);
      }

      // Tap NetEase row -> enters detail inside same Scaffold
      final neteaseRow = find.byKey(
        const ValueKey('mobile-platform-row-netease'),
      );
      await tester.scrollUntilVisible(
        neteaseRow,
        -160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(neteaseRow);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-account-detail-netease')),
        findsOneWidget,
      );

      // Back button returns to overview first, then second back pops page
      await tester.tap(find.byKey(const ValueKey('mobile-accounts-back')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-accounts-overview')),
        findsOneWidget,
      );
      expect(popped, isFalse);

      await tester.tap(find.byKey(const ValueKey('mobile-accounts-back')));
      await tester.pumpAndSettle();
      expect(popped, isTrue);
      expect(libraries, isEmpty);
    },
  );

  testWidgets(
    'initialPlatform opens detail directly and Escape pops page cleanly',
    (tester) async {
      await _setPhoneSize(tester);
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async => null,
      );
      addTearDown(controller.dispose);
      await controller.load();

      var popped = false;
      await tester.pumpWidget(
        _wrapMobileApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                key: const ValueKey('launch-qq'),
                onPressed: () async {
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => MobileAccountsPage(
                        controller: controller,
                        initialPlatform: AccountPlatform.qq,
                        onLibrary: (_, _) {},
                      ),
                    ),
                  );
                  popped = true;
                },
                child: const Text('QQ'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('launch-qq')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mobile-account-detail-qq')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mobile-accounts-all-platforms')),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(popped, isTrue);
    },
  );

  testWidgets(
    'mediaAccess & requestMediaAccess flow and Apple Music local + web sync',
    (tester) async {
      await _setPhoneSize(tester);
      MockStreamHandlerEventSink? session;
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('com.xinglanzhenke.xlmusic/linked-player'),
        MockStreamHandler.inline(
          onListen: (arguments, sink) {
            expect(arguments, 'apple');
            session = sink;
          },
          onCancel: (_) => session = null,
        ),
      );
      var mediaGranted = false;
      final mobileCalls = <(String, Object?)>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mobileAccountsChannel, (call) async {
            mobileCalls.add((call.method, call.arguments));
            switch (call.method) {
              case 'mediaAccess':
                return mediaGranted;
              case 'requestMediaAccess':
                return true;
              default:
                return null;
            }
          });

      var appleWebSignedIn = false;
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'appleStatus':
              return 'unavailable';
            case 'desktopConnect':
            case 'desktopStatus':
              return {
                'state': 'playing',
                'library': false,
                'track': {
                  'id': 'desktop:now',
                  'name': 'Midnight City',
                  'subtitle': 'M83',
                  'album': 'Hurry Up',
                },
              };
            case 'desktopPause':
              return null;
            case 'webNavigate':
              if (args['destination'] == 'login') appleWebSignedIn = true;
              return null;
            case 'webSnapshot':
              if (!appleWebSignedIn) {
                return {
                  'state': 'signedOut',
                  'name': '',
                  'message': '未登录',
                  'playlists': const <Object>[],
                  'tracks': const <Object>[],
                };
              }
              return {
                'state': 'signedIn',
                'name': 'Apple Listener',
                'message': '',
                'playlists': [
                  {
                    'id': 'https://music.apple.com/library/playlist/p.abc123',
                    'name': '夜跑精选',
                    'subtitle': '12 首',
                  },
                ],
                'tracks': const <Object>[],
              };
            case 'webClose':
            case 'webClear':
              appleWebSignedIn = false;
              return null;
            default:
              return null;
          }
        },
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.install(AccountPlatform.apple);
      await controller.setEnabled(AccountPlatform.apple, true);

      final libraryCalls = <(AccountPlatform, bool)>[];
      await tester.pumpWidget(
        _wrapMobileApp(
          home: MobileAccountsPage(
            controller: controller,
            initialPlatform: AccountPlatform.apple,
            onLibrary: (platform, web) => libraryCalls.add((platform, web)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      IconData? capability(String name) => tester
          .widget<MobileTonePill>(
            find.byWidgetPredicate(
              (w) => w is MobileTonePill && w.label == name,
            ),
          )
          .icon;
      expect(capability('平台搜索'), Icons.remove_rounded);
      expect(capability('个人歌单'), Icons.remove_rounded);
      // Honest Android Apple Music guidance visible
      expect(
        find.byKey(const ValueKey('mobile-apple-android-note')),
        findsOneWidget,
      );

      // Request notification access via mobile MethodChannel (no args)
      final grantMediaBtn = find.byKey(
        const ValueKey('mobile-media-access-request-apple'),
      );
      await tester.scrollUntilVisible(
        grantMediaBtn,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(grantMediaBtn, findsOneWidget);
      await tester.ensureVisible(grantMediaBtn);
      await tester.pumpAndSettle();
      await tester.tap(grantMediaBtn);
      await tester.pumpAndSettle();
      expect(
        mobileCalls.any((c) => c.$1 == 'requestMediaAccess' && c.$2 == null),
        isTrue,
      );

      // Grant permission & resume app -> badge updates automatically
      mediaGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-media-access-request-apple')),
        findsNothing,
      );

      // Open Apple Music web login and sync snapshot -> invokes onLibrary(apple, true)
      final webLoginBtn = find.byKey(const ValueKey('mobile-web-login-apple'));
      await tester.scrollUntilVisible(
        webLoginBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(webLoginBtn);
      await tester.pumpAndSettle();
      await tester.tap(webLoginBtn);
      await tester.pumpAndSettle();

      final webSyncBtn = find.byKey(const ValueKey('mobile-web-sync-apple'));
      await tester.ensureVisible(webSyncBtn);
      await tester.tap(webSyncBtn);
      await tester.pumpAndSettle();

      expect(capability('个人歌单'), Icons.check_rounded);
      expect(capability('平台搜索'), Icons.remove_rounded);
      expect(capability('应用内点播'), Icons.remove_rounded);
      expect(find.text('夜跑精选'), findsOneWidget);
      final openWebLibBtn = find.byKey(
        const ValueKey('mobile-web-open-library-apple'),
      );
      await tester.ensureVisible(openWebLibBtn);
      await tester.tap(openWebLibBtn);
      await tester.pumpAndSettle();
      expect(libraryCalls, [(AccountPlatform.apple, true)]);

      expect(session, isNull);
      // Connect local Apple Music player -> displays live now playing controls
      final localConnectBtn = find.byKey(
        const ValueKey('mobile-local-connect-apple'),
      );
      await tester.scrollUntilVisible(
        localConnectBtn,
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(localConnectBtn);
      await tester.pumpAndSettle();
      await tester.tap(localConnectBtn);
      await tester.pumpAndSettle();
      expect(capability('个人歌单'), Icons.remove_rounded);
      expect(capability('本机播控'), Icons.check_rounded);
      expect(find.text('Midnight City'), findsOneWidget);
      expect(session, isNotNull);
      const second = {
        'state': 'paused',
        'library': false,
        'track': {'id': 'desktop:now', 'name': 'Song B', 'subtitle': 'A'},
      };
      session!.success(second);
      await tester.pumpAndSettle();
      expect(find.text('Song B'), findsOneWidget);
      expect(controller.playerStatus(AccountPlatform.apple)?.playing, isFalse);
      session!.success(null);
      await tester.pumpAndSettle();
      expect(controller.playerStatus(AccountPlatform.apple), isNull);
      expect(session, isNotNull);
      session!.success({...second, 'state': 'playing'});
      await tester.pumpAndSettle();
      expect(controller.playerStatus(AccountPlatform.apple)?.playing, isTrue);

      mediaGranted = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(session, isNull);
      expect(controller.playerStatus(AccountPlatform.apple), isNull);
      expect(find.text('Song B'), findsNothing);
      expect(
        find.byKey(const ValueKey('mobile-media-access-request-apple')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Spotify Client ID validation, Connect devices, pause/resume, and onLibrary',
    (tester) async {
      await _setPhoneSize(tester);
      const validClientId = '0123456789abcdef0123456789abcdef';
      final secrets = <String, String>{};
      final spotifyRequests = <String>[];

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            case 'openExternal':
              return null;
            default:
              return null;
          }
        },
        spotifyTransport: (request, op) async {
          spotifyRequests.add('${request.method} ${request.uri.path}');
          if (request.uri.path == '/v1/me') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'account_id': 'sp-acc-1',
                'display_name': 'Neon Fan',
              }),
            );
          }
          if (request.uri.path == '/v1/me/player/devices') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'devices': [
                  {
                    'id': 'dev-pixel',
                    'name': 'Pixel 9 Pro',
                    'type': 'Smartphone',
                    'is_active': true,
                    'is_restricted': false,
                    'is_private_session': false,
                  },
                ],
              }),
            );
          }
          if (request.uri.path == '/v1/me/player/pause') {
            return const SpotifyResponse(204);
          }
          return const SpotifyResponse(200, body: '{}');
        },
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.install(AccountPlatform.spotify);
      await controller.setEnabled(AccountPlatform.spotify, true);

      final libraryCalls = <(AccountPlatform, bool)>[];
      await tester.pumpWidget(
        _wrapMobileApp(
          home: MobileAccountsPage(
            controller: controller,
            initialPlatform: AccountPlatform.spotify,
            onLibrary: (platform, web) => libraryCalls.add((platform, web)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Invalid Client ID shows validation error
      final input = find.byKey(
        const ValueKey('mobile-spotify-client-id-input'),
      );
      await tester.scrollUntilVisible(
        input,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(input, 'bad-id');
      final saveOnlyBtn = find.byKey(const ValueKey('mobile-spotify-save-id'));
      await tester.scrollUntilVisible(
        saveOnlyBtn,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(saveOnlyBtn);
      await tester.pumpAndSettle();
      expect(controller.spotifyClientId, isNull);

      // Valid 32-hex Client ID saves cleanly
      await tester.scrollUntilVisible(
        input,
        -180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(input, validClientId);
      await tester.scrollUntilVisible(
        saveOnlyBtn,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(saveOnlyBtn);
      await tester.pumpAndSettle();
      expect(controller.spotifyClientId, validClientId);

      // Authorize Spotify via stored grant and reload to verify Connect panel
      secrets['spotify'] = jsonEncode({
        'clientId': validClientId,
        'access': 'access-token',
        'refresh': 'refresh-token',
        'expiresAt': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        'authorizedAt': DateTime.now().toUtc().millisecondsSinceEpoch,
        'canReadLibrary': true,
      });
      await controller.setEnabled(AccountPlatform.spotify, false);
      // Re-create a linked controller state via login callback simulation
      final linkedController = AccountController.withDependencies(
        defaultSpotifyClientId: validClientId,
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            case 'openExternal':
              return null;
            default:
              return null;
          }
        },
        spotifyCallback: (state, timeout) async => _ImmediateSpotifyCallback(),
        spotifyTransport: (request, op) async {
          spotifyRequests.add('${request.method} ${request.uri.path}');
          if (request.uri.path == '/api/token') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'access_token': 'acc-tok',
                'refresh_token': 'ref-tok',
                'expires_in': 3600,
                'token_type': 'Bearer',
                'scope': 'playlist-read-private user-read-playback-state user-modify-playback-state user-library-read',
              }),
            );
          }
          if (request.uri.path == '/v1/me') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'account_id': 'sp-acc-1',
                'display_name': 'Neon Fan',
              }),
            );
          }
          if (request.uri.path == '/v1/me/player/devices') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'devices': [
                  {
                    'id': 'dev-pixel',
                    'name': 'Pixel 9 Pro',
                    'type': 'Smartphone',
                    'is_active': true,
                    'is_restricted': false,
                    'is_private_session': false,
                  },
                ],
              }),
            );
          }
          if (request.uri.path == '/v1/me/player/pause') {
            return const SpotifyResponse(204);
          }
          return const SpotifyResponse(200, body: '{}');
        },
      );
      addTearDown(linkedController.dispose);
      await linkedController.load();
      await linkedController.install(AccountPlatform.spotify);
      await linkedController.setEnabled(AccountPlatform.spotify, true);
      await linkedController.login(AccountPlatform.spotify);

      await tester.pumpWidget(
        _wrapMobileApp(
          home: MobileAccountsPage(
            controller: linkedController,
            initialPlatform: AccountPlatform.spotify,
            onLibrary: (platform, web) => libraryCalls.add((platform, web)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Neon Fan'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('mobile-detail-open-library-spotify')),
      );
      await tester.pumpAndSettle();
      expect(libraryCalls, [(AccountPlatform.spotify, false)]);

      final refreshDevices = find.byKey(
        const ValueKey('mobile-spotify-refresh-devices'),
      );
      await tester.scrollUntilVisible(
        refreshDevices,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(refreshDevices);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mobile-spotify-device-dev-pixel')),
        findsOneWidget,
      );

      final pauseBtn = find.byKey(const ValueKey('mobile-spotify-pause'));
      await tester.scrollUntilVisible(
        pauseBtn,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(pauseBtn);
      await tester.pumpAndSettle();
      expect(spotifyRequests, contains('PUT /v1/me/player/pause'));
    },
  );

  testWidgets(
    'renders cleanly in English, dark mode, reduced motion, 320dp width & 2.0x text scale',
    (tester) async {
      await _setPhoneSize(tester, const Size(320, 568));
      appLanguage.value = AppLanguage.english;
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async => null,
      );
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        _wrapMobileApp(
          brightness: Brightness.dark,
          language: AppLanguage.english,
          disableAnimations: true,
          textScale: 2.0,
          cloudArt: false,
          home: MobileAccountsPage(
            controller: controller,
            onLibrary: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Music accounts'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

final class _ImmediateSpotifyCallback implements SpotifyCallback {
  @override
  Uri get redirectUri => Uri.parse('http://127.0.0.1:43210/callback');

  @override
  Future<String> get code async => 'auth-code-123';

  @override
  Future<void> close() async {}
}
