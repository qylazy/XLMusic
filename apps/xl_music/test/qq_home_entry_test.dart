import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/accounts.dart' as accounts show AccountPage;
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/cloud_collection.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/home.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sources.dart';

const _publicPlaylistUrl = 'https://y.qq.com/n/ryqq_v2/playlist/8801';
const _privatePlaylistUrl = 'https://y.qq.com/n/ryqq_v2/playlist/8802';
const _likedTrackUrl1 = 'https://y.qq.com/n/ryqq_v2/songDetail/001HomeLikeA';
const _likedTrackUrl2 = 'https://y.qq.com/n/ryqq_v2/songDetail/002HomeLikeB';

class _EmptyLibrary implements Library {
  @override
  Future<int?> pick({required bool folder}) async => 0;

  @override
  Future<void> remove(LibraryTrack track) async {}

  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => const [];
}

class _TestDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    index = start;
    playing = items.isNotEmpty;
    notifyListeners();
  }

  @override
  Future<void> jump(int target) async {
    index = target;
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async => position.value = value;

  @override
  Future<void> setVolume(double value) async {
    volume = value;
    notifyListeners();
  }
}

final class _FakeNetEaseQrProvider
    implements QrAccountProvider, QrLikesProvider {
  @override
  final Map<String, String> methods = const {'qr': '网易云扫码'};

  @override
  final List<String> hosts = const ['music.163.com'];

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      const QrChallenge(
        session: 'ne-home-session',
        data: 'https://example.com/netease-qr',
        ttl: Duration(minutes: 2),
        interval: Duration(milliseconds: 20),
      );

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: 'ne-cred-home');

  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => const AccountProfile('ne-uid-1', '网易林深听众');

  @override
  Future<accounts.AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    if (playlistId == null) {
      return accounts.AccountPage(const [
        AccountItem('ne-pl-1', '网易默认歌单', '12 首'),
      ], null);
    }
    return accounts.AccountPage(const [
      AccountItem('ne-tr-1', '网易单曲甲', '网易歌手'),
    ], null);
  }

  @override
  Future<accounts.AccountPage> likes(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async => accounts.AccountPage(const [
    AccountItem('ne-like-1', '网易默认喜欢曲', '网易歌手'),
  ], null);
}

QrResponse _musicuJson(Map<String, Object?> data) => QrResponse(
  200,
  utf8.encode(
    jsonEncode({
      'code': 0,
      'req': {'code': 0, 'data': data},
    }),
  ),
);

Map<String, Object?> _songRow(String mid, String title, String singer) => {
  'mid': mid,
  'title': title,
  'singer': [
    {'name': singer},
  ],
};

QqQrProvider _fakeQqProvider() {
  return QqQrProvider(
    transport: (request, op) async {
      final decoded = jsonDecode(
        utf8.decode(request.body ?? const <int>[]),
      ) as Map<String, Object?>;
      final req = decoded['req']! as Map<String, Object?>;
      final method = req['method']! as String;
      final param = Map<String, Object?>.from(
        req['param']! as Map<String, Object?>,
      );

      if (method == 'get_hot_recommend') {
        return _musicuJson({
          'v_hot': [
            {
              'type': 10014,
              'content_id': 9901,
              'title': 'QQ 官方华语精选',
              'listen_num': 128000,
            },
          ],
        });
      }

      if (method == 'CgiGetDiss') {
        final disstid = param['disstid'] as int;
        if (disstid == 8801) {
          return _musicuJson({
            'code': 0,
            'total_song_num': 2,
            'songlist': [
              _songRow('001PubA', '起风了', '买辣椒也用券'),
              _songRow('002PubB', '夜曲', '周杰伦'),
            ],
          });
        }
        if (disstid == 8802) {
          return _musicuJson({'code': 20450});
        }
      }

      fail('Unexpected QQ musicu request: $method $param');
    },
  );
}

Map<String, Object?> _qqAutoSnapshot() => {
  'state': 'signedIn',
  'name': '青岚QQ听众',
  'message': '已自动读取本轮可见曲库',
  'showsFavorites': true,
  'playlists': [
    {'id': _publicPlaylistUrl, 'name': '晨跑公开歌单', 'subtitle': '2 首公开曲目'},
    {'id': _privatePlaylistUrl, 'name': '私密收藏歌单', 'subtitle': ''},
  ],
  'tracks': [
    {'id': _likedTrackUrl1, 'name': '晴天', 'subtitle': '周杰伦 · 叶惠美'},
    {'id': _likedTrackUrl2, 'name': '稻香', 'subtitle': '周杰伦 · 魔杰座'},
  ],
};

Widget _wrapHome({
  required AccountController accountsController,
  Brightness brightness = Brightness.light,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: musicTheme(brightness),
    home: Home(
      library: _EmptyLibrary(),
      deck: _TestDeck(),
      sources: SourceStore(Directory.systemTemp),
      lyricProviders: const <LyricProvider>[],
      accounts: accountsController,
    ),
  );
}

Future<void> _pumpCloudIdle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 40));
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _goToPlatformAccounts(WidgetTester tester) async {
  await _tapVisible(tester, find.byKey(const ValueKey('nav-plugins')));
  await _tapVisible(tester, find.text('平台账号').first);
  await _tapVisible(tester, find.byKey(const ValueKey('account-manage-qq')));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Home -> PluginHub -> AccountPage wires automatic QQ favorites, playlists, banner pills, and auto web panel items into in-app QQ source (even when another platform is authorized) with zero webNavigate/webSnapshot',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeMethods = <String>[];
      final secrets = <String, String>{};
      Completer<Object?>? pendingSignIn;

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          nativeMethods.add(method);
          switch (method) {
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            case 'qqWebSignIn':
              pendingSignIn = Completer<Object?>();
              return pendingSignIn!.future;
            case 'qqLibraryPage':
              throw MissingPluginException();
            case 'webNavigate':
            case 'webSnapshot':
              fail('Automatic QQ flow must never invoke $method');
            default:
              return null;
          }
        },
        qrProviders: {
          AccountPlatform.netease: _FakeNetEaseQrProvider(),
          AccountPlatform.qq: _fakeQqProvider(),
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      // Authorize NetEase first so it precedes QQ in CloudLibrary.sources().
      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);
      unawaited(controller.startQrLogin(AccountPlatform.netease));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (controller.state(AccountPlatform.netease).authorized) break;
      }
      expect(controller.state(AccountPlatform.netease).authorized, isTrue);

      await tester.pumpWidget(_wrapHome(accountsController: controller));
      await _pumpCloudIdle(tester);

      // Navigate from real Home -> 插件中心 -> 平台账号.
      await _goToPlatformAccounts(tester);

      // 1-click consent + official QQ window sign-in.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qq-window-signin')),
      );
      expect(
        find.byKey(const ValueKey('account-qr-consent-qq')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('account-qr-consent-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      pendingSignIn!.complete(_qqAutoSnapshot());
      await _pumpCloudIdle(tester);

      expect(controller.hasAutomaticQqLibrary, isTrue);
      final banner = find.byKey(const ValueKey('qq-signin-success-banner'));
      expect(banner, findsOneWidget);

      // 1. Open Favorites from banner -> selects QQ automatic source, NOT NetEase.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('qq-banner-open-favorites')),
      );
      await _pumpCloudIdle(tester);
      expect(find.byKey(const ValueKey('cloud-auto-qq-badge')), findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('稻香'), findsOneWidget);
      expect(find.text('网易默认喜欢曲'), findsNothing);
      expect(find.textContaining('手动同步'), findsNothing);

      // The sidebar clears the QQ-only favorites link and shows both platforms.
      await _tapVisible(tester, find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      expect(find.text('网易默认歌单'), findsOneWidget);
      expect(find.text('晨跑公开歌单'), findsOneWidget);
      expect(
        tester.widget<CloudSourceBar>(find.byType(CloudSourceBar)).allSelected,
        isTrue,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cloud-source-playlists-qq-web')),
          matching: find.image(
            const AssetImage('assets/platforms/qq-music.png'),
          ),
        ),
        findsOneWidget,
      );

      // 2. Return to 平台账号 -> Open Playlists from banner -> selects QQ automatic source, NOT NetEase.
      await _goToPlatformAccounts(tester);
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('qq-banner-open-playlists')),
      );
      await _pumpCloudIdle(tester);
      expect(find.byKey(const ValueKey('cloud-auto-qq-badge')), findsOneWidget);
      expect(find.text('晨跑公开歌单'), findsOneWidget);
      expect(find.text('私密收藏歌单'), findsOneWidget);
      expect(find.text('网易默认歌单'), findsNothing);

      // 3. Return to 平台账号 -> Tap playlist pill on success banner -> directly opens in-app playlist detail!
      await _goToPlatformAccounts(tester);
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('qq-top-playlist-$_publicPlaylistUrl')),
      );
      await _pumpCloudIdle(tester);
      expect(find.byType(CloudPlaylistDetailView), findsOneWidget);
      expect(
        tester
            .widget<CloudTracksView>(find.byType(CloudTracksView))
            .isAutomaticQq,
        isTrue,
      );
      expect(find.text('起风了'), findsOneWidget);
      expect(find.text('夜曲'), findsOneWidget);
      expect(controller.hasAutomaticQqLibrary, isTrue);
      expect(controller.webSnapshot(AccountPlatform.qq), isNotNull);

      // Back from detail returns to QQ automatic personal playlists list.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('cloud-detail-back')),
      );
      await _pumpCloudIdle(tester);
      expect(find.byKey(const ValueKey('cloud-auto-qq-badge')), findsOneWidget);
      expect(find.text('晨跑公开歌单'), findsOneWidget);

      expect(find.text('网易默认歌单'), findsNothing);
      // Re-selecting the same sidebar section clears the explicit QQ link.
      await _tapVisible(tester, find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      expect(find.text('网易默认歌单'), findsOneWidget);
      expect(find.text('晨跑公开歌单'), findsOneWidget);

      // 4. Return to 平台账号 -> Tap playlist item inside QQ auto web session panel -> in-app detail (zero webNavigate).
      await _goToPlatformAccounts(tester);
      final qqWebPanel = find.byKey(const ValueKey('account-web-panel-qq'));
      final accountList = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(qqWebPanel, 240, scrollable: accountList);
      await tester.pumpAndSettle();

      await _tapVisible(
        tester,
        find.descendant(of: qqWebPanel, matching: find.text('私密收藏歌单')),
      );
      await _pumpCloudIdle(tester);
      expect(find.byType(CloudPlaylistDetailView), findsOneWidget);
      expect(find.text('此 QQ 音乐歌单的公开曲目不可用'), findsOneWidget);
      expect(controller.hasAutomaticQqLibrary, isTrue);
      expect(controller.webSnapshot(AccountPlatform.qq), isNotNull);

      // 5. Return to 平台账号 -> Tap liked track inside QQ auto web session panel -> in-app QQ favorites (zero webNavigate).
      await _goToPlatformAccounts(tester);
      final qqWebPanelAgain = find.byKey(
        const ValueKey('account-web-panel-qq'),
      );
      await tester.scrollUntilVisible(
        qqWebPanelAgain,
        240,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();

      await _tapVisible(
        tester,
        find.descendant(of: qqWebPanelAgain, matching: find.text('晴天')),
      );
      await _pumpCloudIdle(tester);
      expect(find.byKey(const ValueKey('cloud-auto-qq-badge')), findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('网易默认喜欢曲'), findsNothing);

      expect(nativeMethods, isNot(contains('webNavigate')));
      expect(nativeMethods, isNot(contains('webSnapshot')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home -> PluginHub -> AccountPage automatic QQ flow works across Light/Dark themes and compact 640x460 & desktop 1100x740 windows with zero webNavigate/webSnapshot',
    (tester) async {
      final matrix = [
        (const Size(640, 460), Brightness.light),
        (const Size(640, 460), Brightness.dark),
        (const Size(1100, 740), Brightness.light),
        (const Size(1100, 740), Brightness.dark),
      ];

      for (final (size, brightness) in matrix) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nativeMethods = <String>[];
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            nativeMethods.add(method);
            switch (method) {
              case 'qqWebSignIn':
                return _qqAutoSnapshot();
              case 'qqLibraryPage':
                throw MissingPluginException();
              case 'webNavigate':
              case 'webSnapshot':
                fail('Automatic QQ flow must never invoke $method');
              default:
                return null;
            }
          },
          qrProviders: {AccountPlatform.qq: _fakeQqProvider()},
        );
        await controller.load();
        await controller.install(AccountPlatform.qq);
        await controller.setEnabled(AccountPlatform.qq, true);

        await tester.pumpWidget(
          _wrapHome(accountsController: controller, brightness: brightness),
        );
        await _pumpCloudIdle(tester);

        await _goToPlatformAccounts(tester);

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('account-qq-window-signin')),
        );
        await _pumpCloudIdle(tester);

        expect(
          find.byKey(const ValueKey('qq-signin-success-banner')),
          findsOneWidget,
        );

        // Tap Favorites button on banner.
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('qq-banner-open-favorites')),
        );
        await _pumpCloudIdle(tester);
        expect(
          find.byKey(const ValueKey('cloud-auto-qq-badge')),
          findsOneWidget,
        );
        expect(find.text('晴天'), findsOneWidget);

        // Return to 平台账号 and tap playlist pill -> directly opens in-app playlist detail.
        await _goToPlatformAccounts(tester);
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('qq-top-playlist-$_publicPlaylistUrl')),
        );
        await _pumpCloudIdle(tester);
        expect(find.byType(CloudPlaylistDetailView), findsOneWidget);
        expect(find.text('起风了'), findsOneWidget);
        expect(controller.hasAutomaticQqLibrary, isTrue);

        expect(nativeMethods, [
          'qqWebSignIn',
          'qqLibraryPage',
          'qqLibraryPage',
        ]);
        expect(nativeMethods, isNot(contains('webNavigate')));
        expect(nativeMethods, isNot(contains('webSnapshot')));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        controller.dispose();
      }
    },
  );
}
