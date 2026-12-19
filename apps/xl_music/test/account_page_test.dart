import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/account_page.dart';
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/design.dart';

const _validSpotifyClientId = '0123456789abcdef0123456789abcdef';

final class _FakeSpotifyCallback implements SpotifyCallback {
  _FakeSpotifyCallback(this._completer);

  final Completer<String> _completer;
  bool closed = false;

  @override
  Uri get redirectUri => Uri.parse('http://127.0.0.1:43210/callback');

  @override
  Future<String> get code => _completer.future;

  @override
  Future<void> close() async {
    closed = true;
    if (!_completer.isCompleted) {
      _completer.completeError(
        const AccountException(AccountErrorCode.cancelled, '操作已取消'),
      );
    }
  }
}

Widget _wrapHost({
  required Widget child,
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  Size? embeddedConstraint,
  bool includeScaffold = false,
}) {
  Widget body = child;
  if (embeddedConstraint != null) {
    body = Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: embeddedConstraint.width,
        height: embeddedConstraint.height,
        child: body,
      ),
    );
  }
  final home = includeScaffold ? Scaffold(body: body) : Material(child: body);
  return MaterialApp(
    theme: musicTheme(brightness),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(disableAnimations: disableAnimations),
      child: inner!,
    ),
    home: home,
  );
}

void main() {
  for (final platform in [AccountPlatform.apple, AccountPlatform.spotify]) {
    testWidgets(
      '${platform.name} cloud onboarding continues straight through authorization',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1100, 740);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final opened = <Uri>[];
        final calls = <String>[];
        final callback = _FakeSpotifyCallback(Completer<String>());
        final controller = AccountController.withDependencies(
          spotifyCallback: (state, timeout) async => callback,
          nativeCall: (method, args) async {
            calls.add(method);
            if (method == 'appleStatus') return 'notDetermined';
            if (method == 'appleAuthorize') return 'authorized';
            if (method == 'openExternal') {
              opened.add(Uri.parse(args['url'] as String));
            }
            return null;
          },
        );
        await controller.load();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _wrapHost(
            includeScaffold: true,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tapVisible(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await tapVisible(
          find.byKey(ValueKey('account-cloud-setup-${platform.name}')),
        );
        if (platform == AccountPlatform.apple) {
          expect(find.textContaining('user-library-read'), findsNothing);
        }
        await tapVisible(find.text('启用并连接'));
        expect(controller.state(platform).enabled, isTrue);
        expect(calls, isNot(contains('desktopConnect')));
        if (platform == AccountPlatform.apple) {
          expect(
            calls.where((method) => method == 'appleAuthorize'),
            hasLength(1),
          );
          expect(controller.state(platform).authorized, isTrue);
          expect(opened, isEmpty);
          return;
        }
        final dashboard = find.byKey(
          const ValueKey('spotify-developer-dashboard'),
        );
        await tapVisible(dashboard);
        expect(
          opened.single.toString(),
          'https://developer.spotify.com/dashboard',
        );
        final field = find.descendant(
          of: find.byKey(const ValueKey('account-card-spotify')),
          matching: find.byType(TextField),
        );
        await tester.enterText(field, 'bad');
        final save = find.text('保存并连接');
        await tapVisible(save);
        expect(opened, hasLength(1));
        await tester.enterText(field, _validSpotifyClientId);
        await tester.ensureVisible(save);
        await tester.pumpAndSettle();
        await tester.tap(save);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(controller.spotifyClientId, _validSpotifyClientId);
        expect(opened, hasLength(2));
        expect(opened.last.host, 'accounts.spotify.com');
        expect(
          opened.last.queryParameters['redirect_uri'],
          callback.redirectUri.toString(),
        );
        expect(opened.last.queryParameters['code_challenge_method'], 'S256');
        final cancel = find.text('取消登录');
        await tester.ensureVisible(cancel);
        await tester.pump();
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(callback.closed, isTrue);
        expect(controller.state(platform).authorized, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'AccountPage renders without Scaffold across 640x460, 1080x720, Day/Night, and reduced motion',
    (tester) async {
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async => null,
      );
      await controller.load();
      addTearDown(controller.dispose);

      final configs = [
        (const Size(640, 460), const Size(440, 320), Brightness.light, false),
        (const Size(640, 460), const Size(440, 320), Brightness.dark, true),
        (const Size(1080, 720), const Size(820, 560), Brightness.light, false),
        (const Size(1080, 720), const Size(820, 560), Brightness.dark, false),
      ];

      for (final (viewport, tabBox, brightness, reduced) in configs) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = viewport;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            embeddedConstraint: tabBox,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: find.byType(AccountPage),
            matching: find.byType(Scaffold),
          ),
          findsNothing,
        );
        expect(find.text('音乐平台账号'), findsOneWidget);
        expect(find.text('已安装 0 / 6'), findsOneWidget);
        expect(find.text('已授权 0'), findsOneWidget);
        expect(find.text('Apple Music'), findsOneWidget);

        // Scroll to bottom to verify all 6 platforms render cleanly.
        await tester.scrollUntilVisible(
          find.text('汽水音乐'),
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('汽水音乐'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Apple Music install, enable, authorize, paginated library, playback, disable/logout, and unavailable fallback',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final calls = <(String, Map<String, Object?>)>[];
      var appleStatus = 'notDetermined';

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          calls.add((method, Map<String, Object?>.from(args)));
          switch (method) {
            case 'appleStatus':
              return appleStatus;
            case 'appleAuthorize':
              appleStatus = 'authorized';
              return appleStatus;
            case 'applePlaylists':
              final offset = args['offset'] as int;
              if (offset == 0) {
                return {
                  'items': [
                    {'id': 'pl-1', 'name': '清晨器乐', 'subtitle': '12 首'},
                  ],
                  'hasMore': true,
                };
              }
              return {
                'items': [
                  {'id': 'pl-2', 'name': '深夜爵士', 'subtitle': '8 首'},
                ],
                'hasMore': false,
              };
            case 'appleTracks':
              final offset = args['offset'] as int;
              if (offset == 0) {
                return {
                  'items': [
                    {'id': 'tr-1', 'name': '海风序曲', 'subtitle': '林间乐团'},
                  ],
                  'hasMore': true,
                };
              }
              return {
                'items': [
                  {'id': 'tr-2', 'name': '月光回响', 'subtitle': '林间乐团'},
                ],
                'hasMore': false,
              };
            case 'applePlay':
            case 'applePause':
            case 'appleResume':
            case 'webOpen':
            case 'webClear':
            case 'webClose':
              return null;
            default:
              return null;
          }
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(
          includeScaffold: true,
          child: AccountPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      final appleCard = find.byKey(const ValueKey('account-card-apple'));
      expect(appleCard, findsOneWidget);

      // 1. Install Apple Music via consent dialog
      await tester.tap(
        find.descendant(of: appleCard, matching: find.text('云端接入')),
      );
      await tester.pumpAndSettle();
      expect(find.text('安装「Apple Music」账号插件？'), findsOneWidget);
      expect(find.text('music.apple.com'), findsOneWidget);
      expect(find.textContaining('当前无法单独读取 Apple Music'), findsOneWidget);
      expect(find.textContaining('分页读取已喜欢歌曲'), findsNothing);

      await tester.tap(find.text('安装插件'));
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.apple).installed, isTrue);
      expect(controller.state(AccountPlatform.apple).enabled, isFalse);
      // Installing must never trigger authorization or web window.
      expect(calls.where((c) => c.$1 == 'appleAuthorize'), isEmpty);

      // 2. Enable Apple Music (still must NOT auto-authorize!)
      await tester.tap(
        find.descendant(of: appleCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.apple).enabled, isTrue);
      expect(controller.state(AccountPlatform.apple).authorized, isFalse);
      expect(calls.where((c) => c.$1 == 'appleAuthorize'), isEmpty);
      expect(
        find.descendant(of: appleCard, matching: find.text('未授权')),
        findsOneWidget,
      );

      // 3. Explicit user click to authorize Apple Music
      await tester.tap(
        find.descendant(of: appleCard, matching: find.text('授权 Apple Music')),
      );
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.apple).authorized, isTrue);
      expect(
        find.descendant(
          of: appleCard,
          matching: find.textContaining('MusicKit · 个人歌单'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: appleCard, matching: find.text('已授权')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: appleCard, matching: find.text('连接本机')),
        findsNothing,
      );

      // 4. Open library & playback drawer, verify pagination and playback calls
      await tester.tap(
        find.descendant(of: appleCard, matching: find.text('浏览歌单与控制')),
      );
      await tester.pumpAndSettle();
      expect(find.text('清晨器乐'), findsOneWidget);
      expect(find.text('加载更多歌单'), findsOneWidget);

      await tester.ensureVisible(find.text('加载更多歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多歌单'));
      await tester.pumpAndSettle();
      expect(find.text('深夜爵士'), findsOneWidget);

      await tester.ensureVisible(find.text('清晨器乐'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清晨器乐'));
      await tester.pumpAndSettle();
      expect(find.text('海风序曲'), findsOneWidget);
      expect(find.text('加载更多曲目'), findsOneWidget);

      await tester.ensureVisible(find.text('加载更多曲目'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多曲目'));
      await tester.pumpAndSettle();
      expect(find.text('月光回响'), findsOneWidget);

      // Play track, pause, resume
      await tester.ensureVisible(find.byTooltip('播放「海风序曲」'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('播放「海风序曲」'));
      await tester.pumpAndSettle();
      expect(
        calls.any((c) => c.$1 == 'applePlay' && c.$2['id'] == 'tr-1'),
        isTrue,
      );

      await tester.ensureVisible(
        find.descendant(of: appleCard, matching: find.text('暂停')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: appleCard, matching: find.text('暂停')),
      );
      await tester.pumpAndSettle();
      expect(calls.any((c) => c.$1 == 'applePause'), isTrue);

      await tester.tap(
        find.descendant(of: appleCard, matching: find.text('继续')),
      );
      await tester.pumpAndSettle();
      expect(calls.any((c) => c.$1 == 'appleResume'), isTrue);

      // Open isolated Apple Music website
      await tester.ensureVisible(
        find.descendant(of: appleCard, matching: find.text('打开官网')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: appleCard, matching: find.text('打开官网')),
      );
      await tester.pumpAndSettle();
      expect(calls.any((c) => c.$1 == 'webOpen'), isTrue);

      // 5. Disable while authorized: clears drawer and still allows clearing local auth
      await tester.ensureVisible(
        find.descendant(of: appleCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: appleCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(find.text('清晨器乐'), findsNothing);
      expect(
        find.descendant(of: appleCard, matching: find.text('清除本机授权')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: appleCard, matching: find.text('清除本机授权')),
      );
      await tester.pumpAndSettle();
      expect(calls.any((c) => c.$1 == 'webClear'), isTrue);

      // 6. When MusicKit reports unavailable, UI shows unavailable but still allows website
      appleStatus = 'unavailable';
      await tester.tap(
        find.descendant(of: appleCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: appleCard, matching: find.text('本机可连接')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: appleCard, matching: find.text('授权 Apple Music')),
        findsNothing,
      );
      expect(
        find.descendant(of: appleCard, matching: find.text('打开官网')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Spotify Client ID config, PKCE cancel & success, paginated playlists/tracks, Connect devices & playback, and rate-limit notice',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final openedUrls = <String>[];
      final playedRequests = <(String, String, String?)>[];
      Completer<String>? pendingCode;
      String? storedSecret;
      var triggerRateLimit = false;

      final controller = AccountController.withDependencies(
        clock: () => DateTime.utc(2026, 6, 1, 12, 0),
        nativeCall: (method, args) async {
          switch (method) {
            case 'openExternal':
              openedUrls.add(args['url'] as String);
              return null;
            case 'secretWrite':
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        spotifyCallback: (state, timeout) async {
          pendingCode = Completer<String>();
          return _FakeSpotifyCallback(pendingCode!);
        },
        spotifyTransport: (request, operation) async {
          if (triggerRateLimit) {
            return const SpotifyResponse(429, retryAfter: '45');
          }
          final path = request.uri.path;
          if (path == '/api/token') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'access_token': 'acc-token-1',
                'token_type': 'Bearer',
                'expires_in': 3600,
                'refresh_token': 'ref-token-1',
                'scope': 'playlist-read-private user-read-playback-state user-modify-playback-state',
              }),
            );
          }
          if (path == '/v1/me') {
            return SpotifyResponse(
              200,
              body: jsonEncode({'id': 'sp-user-42', 'display_name': '星岚听众'}),
            );
          }
          if (path == '/v1/me/playlists') {
            final offset = int.parse(request.uri.queryParameters['offset']!);
            if (offset == 0) {
              return SpotifyResponse(
                200,
                body: jsonEncode({
                  'items': [
                    {
                      'id': 'spPl1',
                      'name': '工作专注',
                      'owner': {'display_name': '星岚听众'},
                    },
                  ],
                  'next': 'https://api.spotify.com/v1/me/playlists?offset=20',
                }),
              );
            }
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'items': [
                  {
                    'id': 'spPl2',
                    'name': '晚风漫步',
                    'owner': {'display_name': '星岚听众'},
                  },
                ],
                'next': null,
              }),
            );
          }
          if (path == '/v1/playlists/spPl1/items') {
            final offset = int.parse(request.uri.queryParameters['offset']!);
            if (offset == 0) {
              return SpotifyResponse(
                200,
                body: jsonEncode({
                  'items': [
                    {
                      'track': {
                        'id': 'spTr1',
                        'name': 'Blue Horizon',
                        'type': 'track',
                        'artists': [
                          {'name': 'Kaito'},
                        ],
                      },
                    },
                  ],
                  'next': 'https://api.spotify.com/v1/playlists/spPl1/items?offset=20',
                }),
              );
            }
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'items': [
                  {
                    'track': {
                      'id': 'spTr2',
                      'name': 'Quiet Harbor',
                      'type': 'track',
                      'artists': [
                        {'name': 'Kaito'},
                      ],
                    },
                  },
                ],
                'next': null,
              }),
            );
          }
          if (path == '/v1/me/player/devices') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'devices': [
                  {
                    'id': 'dev-mac',
                    'name': 'MacBook Pro',
                    'type': 'Computer',
                    'is_active': true,
                    'is_restricted': false,
                    'is_private_session': false,
                  },
                  {
                    'id': 'dev-speaker',
                    'name': '客厅音箱',
                    'type': 'Speaker',
                    'is_active': false,
                    'is_restricted': false,
                    'is_private_session': false,
                  },
                ],
              }),
            );
          }
          if (path == '/v1/me/player/play' || path == '/v1/me/player/pause') {
            playedRequests.add((
              path,
              request.uri.queryParameters['device_id'] ?? '',
              request.body,
            ));
            return const SpotifyResponse(204);
          }
          return const SpotifyResponse(404);
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(
          includeScaffold: true,
          child: AccountPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      final spotifyCard = find.byKey(const ValueKey('account-card-spotify'));
      await tester.scrollUntilVisible(
        spotifyCard,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // 1. Install and enable Spotify
      await tester.tap(
        find.descendant(of: spotifyCard, matching: find.text('云端接入')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('安装插件'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(of: spotifyCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: spotifyCard, matching: find.text('本机可连接')),
        findsOneWidget,
      );
      expect(find.text('http://127.0.0.1:8000/callback'), findsNothing);
      final cloud = find.byKey(const ValueKey('account-spotify-cloud-options'));
      await tester.ensureVisible(cloud);
      await tester.pumpAndSettle();
      await tester.tap(cloud);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: spotifyCard,
          matching: find.text('http://127.0.0.1:8000/callback'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: spotifyCard, matching: find.textContaining('<端口>')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('spotify-copy-redirect-uri')),
        findsOneWidget,
      );

      // 2. Validate invalid Client ID, then save valid 32-char hex Client ID
      final idField = find.descendant(
        of: spotifyCard,
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(idField);
      await tester.pumpAndSettle();
      await tester.enterText(idField, 'not-a-valid-id');
      final saveClientId = find.text('保存 Client ID');
      await tester.ensureVisible(saveClientId);
      await tester.pumpAndSettle();
      await tester.tap(saveClientId);
      await tester.pumpAndSettle();
      expect(find.textContaining('32 位十六进制'), findsWidgets);

      await tester.ensureVisible(idField);
      await tester.pumpAndSettle();
      await tester.enterText(idField, _validSpotifyClientId);
      await tester.ensureVisible(saveClientId);
      await tester.pumpAndSettle();
      await tester.tap(saveClientId);
      await tester.pumpAndSettle();
      expect(controller.spotifyClientId, _validSpotifyClientId);

      // 3. Start PKCE login, verify cancel works cleanly
      final connectSpotify = find.descendant(
        of: spotifyCard,
        matching: find.text('连接 Spotify 云曲库'),
      );
      await tester.ensureVisible(connectSpotify);
      await tester.pumpAndSettle();
      await tester.tap(connectSpotify);
      await tester.pump();
      expect(
        find.descendant(of: spotifyCard, matching: find.text('授权中…')),
        findsOneWidget,
      );
      final cancelLogin = find.descendant(
        of: spotifyCard,
        matching: find.text('取消登录'),
      );
      expect(cancelLogin, findsOneWidget);

      await tester.ensureVisible(cancelLogin);
      await tester.pump();
      await tester.tap(cancelLogin);
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.spotify).authorized, isFalse);

      // 4. Complete PKCE login
      await tester.ensureVisible(connectSpotify);
      await tester.pumpAndSettle();
      await tester.tap(connectSpotify);
      await tester.pump();
      pendingCode!.complete('auth-code-xyz');
      await tester.pumpAndSettle();

      expect(controller.state(AccountPlatform.spotify).authorized, isTrue);
      expect(find.textContaining('星岚听众'), findsOneWidget);
      expect(
        find.descendant(of: spotifyCard, matching: find.text('已授权')),
        findsOneWidget,
      );

      // 5. Expand library & Connect devices, select non-active speaker, paginate & play
      final browseLibrary = find.descendant(
        of: spotifyCard,
        matching: find.text('浏览歌单与控制'),
      );
      await tester.ensureVisible(browseLibrary);
      await tester.pumpAndSettle();
      await tester.tap(browseLibrary);
      await tester.pumpAndSettle();
      expect(find.text('工作专注'), findsOneWidget);
      expect(find.textContaining('客厅音箱'), findsOneWidget);

      await tester.ensureVisible(find.textContaining('客厅音箱'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('客厅音箱'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('加载更多歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多歌单'));
      await tester.pumpAndSettle();
      expect(find.text('晚风漫步'), findsOneWidget);

      await tester.ensureVisible(find.text('工作专注'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('工作专注'));
      await tester.pumpAndSettle();
      expect(find.text('Blue Horizon'), findsOneWidget);

      await tester.ensureVisible(find.text('加载更多曲目'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多曲目'));
      await tester.pumpAndSettle();
      expect(find.text('Quiet Harbor'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('播放「Blue Horizon」'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('播放「Blue Horizon」'));
      await tester.pumpAndSettle();
      expect(
        playedRequests.any(
          (r) =>
              r.$1 == '/v1/me/player/play' &&
              r.$2 == 'dev-speaker' &&
              (r.$3 ?? '').contains('spotify:track:spTr1'),
        ),
        isTrue,
      );

      // 6. Rate-limit error shows cooldown notice
      triggerRateLimit = true;
      await tester.ensureVisible(
        find.descendant(of: spotifyCard, matching: find.text('暂停')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: spotifyCard, matching: find.text('暂停')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('45 秒'), findsWidgets);

      // 7. Open Spotify official app access settings
      triggerRateLimit = false;
      await tester.ensureVisible(
        find.descendant(of: spotifyCard, matching: find.text('云端设置')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: spotifyCard, matching: find.text('云端设置')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('管理应用授权'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理应用授权'));
      await tester.pumpAndSettle();
      expect(
        openedUrls.any((u) => u == 'https://www.spotify.com/account/apps/'),
        isTrue,
      );
    },
  );

  testWidgets(
    'NetEase/QQ/Kugou use isolated website sessions truthfully and Soda shows explicit no-open-login notice',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final webCalls = <(String, String)>[];
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          webCalls.add((args['provider'] as String, method));
          return null;
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      // Pre-install and enable NetEase, QQ, Kugou, and Soda cleanly via real controller
      for (final platform in [
        AccountPlatform.netease,
        AccountPlatform.qq,
        AccountPlatform.kugou,
        AccountPlatform.soda,
      ]) {
        await controller.install(platform);
        await controller.setEnabled(platform, true);
      }

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // NetEase: isolated website only, never claims logged in
      final neteaseCard = find.byKey(const ValueKey('account-card-netease'));
      await tester.scrollUntilVisible(
        neteaseCard,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: neteaseCard, matching: find.text('仅隔离官网')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: neteaseCard, matching: find.text('已授权')),
        findsNothing,
      );
      expect(
        find.descendant(of: neteaseCard, matching: find.text('登录：仅站内隔离会话')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: neteaseCard, matching: find.text('打开官网')),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(of: neteaseCard, matching: find.text('打开官网')),
      );
      await tester.pumpAndSettle();
      expect(webCalls, contains(('netease', 'webOpen')));
      expect(controller.state(AccountPlatform.netease).authorized, isFalse);

      await tester.tap(
        find.descendant(of: neteaseCard, matching: find.text('清除网页会话')),
      );
      await tester.pumpAndSettle();
      expect(webCalls, contains(('netease', 'webClear')));

      // Soda: explicit no-open-login notice, zero login button, zero open-website button
      final sodaCard = find.byKey(const ValueKey('account-card-soda'));
      await tester.scrollUntilVisible(
        sodaCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: sodaCard, matching: find.text('仅本机客户端')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('登录：仅在客户端')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('打开官网')),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('已授权')),
        findsNothing,
      );
      expect(find.textContaining('当前版本不支持扫码登录'), findsOneWidget);

      // Summary count must still show 0 authorized!
      await tester.scrollUntilVisible(
        find.text('音乐平台账号'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('已授权 0'), findsOneWidget);
    },
  );
}
