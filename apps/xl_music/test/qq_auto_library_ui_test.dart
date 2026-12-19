import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/cloud_collection.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/home.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sources.dart';

import 'cloud_ui_output.dart';

const _publicPlaylistUrl = 'https://y.qq.com/n/ryqq_v2/playlist/8801';
const _privatePlaylistUrl = 'https://y.qq.com/n/ryqq_v2/playlist/8802';
const _likedTrackUrl1 = 'https://y.qq.com/n/ryqq_v2/songDetail/001LikeTrackA';
const _likedTrackUrl2 = 'https://y.qq.com/n/ryqq_v2/songDetail/002LikeTrackB';

String? _resolvedReviewDir() {
  final dir = Platform.environment['XL_QQ_AUTO_REVIEW_DIR']?.trim();
  if (dir != null && dir.isNotEmpty) return dir;
  return null;
}

Future<void> _loadReviewFonts() async {
  Future<void> register(String family, File file) async {
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }

  final cjkOverride = Platform.environment['XL_CJK_FONT']?.trim();
  final chinese = File(
    cjkOverride != null && cjkOverride.isNotEmpty
        ? cjkOverride
        : '/System/Library/Fonts/STHeiti Light.ttc',
  );
  final latin = File('/System/Library/Fonts/SFNS.ttf');
  for (final family in [
    'Roboto',
    'Ahem',
    'FlutterTest',
    '.AppleSystemUIFont',
    'SF Pro Text',
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
  ]) {
    await register(family, chinese);
    await register(family, latin);
  }
  await register('PingFang SC', chinese);
  await register('PingFang SC', latin);
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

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

Widget _wrapHome({
  required AccountController accountsController,
  Deck? deck,
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  GlobalKey? boundaryKey,
}) {
  Widget app = MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: musicTheme(brightness),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(disableAnimations: disableAnimations),
      child: inner!,
    ),
    home: Home(
      library: _EmptyLibrary(),
      deck: deck ?? _TestDeck(),
      sources: SourceStore(Directory.systemTemp),
      lyricProviders: const <LyricProvider>[],
      accounts: accountsController,
    ),
  );
  if (boundaryKey != null) {
    app = RepaintBoundary(key: boundaryKey, child: app);
  }
  return app;
}

Future<void> _pumpCloudIdle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 40));
  await tester.pumpAndSettle();
}

QrResponse _musicuJson(Map<String, Object?> data, {int reqCode = 0}) =>
    QrResponse(
      200,
      utf8.encode(
        jsonEncode({
          'code': 0,
          'req': {'code': reqCode, 'data': data},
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

QqQrProvider _fakeQqProvider({
  required bool Function() privatePlaylistBlocked,
  List<Map<String, Object?>>? customRecommendations,
  void Function(String method, Map<String, Object?> param)? onRequest,
}) {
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
      onRequest?.call(method, param);

      if (method == 'get_hot_recommend') {
        return _musicuJson({
          'v_hot':
              customRecommendations ??
              [
                {
                  'type': 10014,
                  'content_id': 9901,
                  'title': 'QQ 官方华语精选',
                  'listen_num': 128000,
                },
                {
                  'type': 10014,
                  'content_id': 9902,
                  'title': '夜色城市氛围集',
                  'listen_num': 64200,
                },
              ],
        });
      }

      if (method == 'CgiGetDiss') {
        final disstid = param['disstid'] as int;
        final begin = param['song_begin'] as int;
        if (disstid == 8801) {
          if (begin == 0) {
            return _musicuJson({
              'code': 0,
              'total_song_num': 3,
              'songlist': [
                _songRow('001PubA', '起风了', '买辣椒也用券'),
                _songRow('002PubB', '夜曲', '周杰伦'),
              ],
            });
          }
          return _musicuJson({
            'code': 0,
            'total_song_num': 3,
            'songlist': [_songRow('003PubC', '七里香', '周杰伦')],
          });
        }
        if (disstid == 8802) {
          if (privatePlaylistBlocked()) {
            return _musicuJson({'code': 20450});
          }
          return _musicuJson({
            'code': 0,
            'total_song_num': 1,
            'songlist': [_songRow('004PrivOk', '解禁公开曲', '青岚乐队')],
          });
        }
        if (disstid == 9901) {
          return _musicuJson({
            'code': 0,
            'total_song_num': 1,
            'songlist': [_songRow('005RecA', '官方精选曲一', '精选歌手')],
          });
        }
      }

      fail('Unexpected QQ musicu request: $method $param');
    },
  );
}

Map<String, Object?> _qqAutoSnapshot({
  String name = '青岚听众',
  bool showsFavorites = true,
  List<Map<String, Object?>>? playlists,
  List<Map<String, Object?>>? tracks,
}) => {
  'state': 'signedIn',
  'name': name,
  'message': '已自动读取可见内容',
  'showsFavorites': showsFavorites,
  'playlists':
      playlists ??
      [
        {'id': _publicPlaylistUrl, 'name': '晨跑公开歌单', 'subtitle': '3 首公开曲目'},
        {'id': _privatePlaylistUrl, 'name': '私密收藏歌单', 'subtitle': ''},
      ],
  'tracks':
      tracks ??
      [
        {'id': _likedTrackUrl1, 'name': '晴天', 'subtitle': '周杰伦 · 叶惠美'},
        {'id': _likedTrackUrl2, 'name': '稻香', 'subtitle': '周杰伦 · 魔杰座'},
      ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final reviewDir = _resolvedReviewDir();
  final explicitCjkFont = Platform.environment['XL_CJK_FONT']?.trim();

  setUpAll(() async {
    if (!Platform.isMacOS) return;
    if (reviewDir == null &&
        (explicitCjkFont == null || explicitCjkFont.isEmpty)) {
      return;
    }
    await _loadReviewFonts();
  });

  testWidgets(
    'Legacy QQ host without qqLibraryPage retains the preview with an error, paginates public playlist detail and keeps curated recommendations without manual sync',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeMethods = <String>[];
      var privateBlocked = true;
      final musicuCalls = <(String, int?)>[];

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
              fail('Automatic QQ session must never call $method');
            default:
              return null;
          }
        },
        qrProviders: {
          AccountPlatform.qq: _fakeQqProvider(
            privatePlaylistBlocked: () => privateBlocked,
            onRequest: (method, param) =>
                musicuCalls.add((method, param['disstid'] as int?)),
          ),
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      await controller.signInQqWindow();
      expect(controller.hasAutomaticQqLibrary, isTrue);
      expect(nativeMethods, ['qqWebSignIn']);

      await tester.pumpWidget(_wrapHome(accountsController: controller));
      await _pumpCloudIdle(tester);

      // 1. Favorites: shows QQ automatic snapshot likes, read-only, NO manual sync or web open
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await _pumpCloudIdle(tester);

      expect(find.byTooltip('QQ 音乐 官网 · 青岚听众'), findsWidgets);
      expect(find.byKey(const ValueKey('cloud-auto-qq-badge')), findsOneWidget);
      expect(find.text('登录后自动读取'), findsNothing);
      expect(find.text('只读浏览'), findsNothing);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('稻香'), findsOneWidget);
      expect(find.textContaining('暂不支持自动读取完整 QQ 音乐曲库'), findsOneWidget);

      // Zero manual sync wording or controls
      expect(find.textContaining('手动同步'), findsNothing);
      expect(find.textContaining('重新打开官网'), findsNothing);
      expect(find.text('官网打开'), findsNothing);
      expect(find.byKey(const ValueKey('cloud-web-sync-qq')), findsNothing);
      expect(
        find.byKey(const ValueKey('cloud-play-$_likedTrackUrl1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('cloud-web-open-$_likedTrackUrl1')),
        findsNothing,
      );

      // Tapping a liked track must NOT navigate website or drop snapshot
      await tester.tap(find.text('晴天'));
      await tester.pumpAndSettle();
      expect(controller.hasAutomaticQqLibrary, isTrue);
      expect(controller.webSnapshot(AccountPlatform.qq), isNotNull);
      expect(
        find.byKey(const ValueKey('cloud-web-guidance-banner')),
        findsNothing,
      );
      expect(find.text('晴天'), findsOneWidget);

      // 2. Personal Playlists: shows snapshot playlists directly without mixing snapshot tracks
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);

      expect(find.byKey(const ValueKey('cloud-auto-qq-badge')), findsOneWidget);
      expect(find.text('登录后自动读取'), findsNothing);
      expect(find.text('只读浏览'), findsNothing);
      expect(find.text('晨跑公开歌单'), findsOneWidget);
      expect(find.text('私密收藏歌单'), findsOneWidget);
      expect(find.text('点击查看歌单曲目'), findsNothing);
      expect(find.textContaining('手动同步'), findsNothing);
      expect(find.text('官网打开'), findsNothing);
      expect(find.textContaining('当前官网页已同步曲目'), findsNothing);
      expect(find.text('晴天'), findsNothing);

      // 3. Tap public playlist -> opens in-app CloudPlaylistDetailView, loads page 1 & paginates page 2
      await tester.tap(find.text('晨跑公开歌单'));
      await _pumpCloudIdle(tester);

      expect(find.byType(CloudPlaylistDetailView), findsOneWidget);
      expect(
        tester
            .widget<CloudTracksView>(find.byType(CloudTracksView))
            .isAutomaticQq,
        isTrue,
      );
      expect(find.text('只读浏览'), findsNothing);
      expect(find.text('起风了'), findsOneWidget);
      expect(find.text('夜曲'), findsOneWidget);
      expect(find.textContaining('手动同步'), findsNothing);
      expect(find.byKey(const ValueKey('cloud-play-001PubA')), findsNothing);
      expect(
        find.byKey(const ValueKey('cloud-web-open-001PubA')),
        findsNothing,
      );

      // Tapping a track in detail must NOT open website or lose snapshot
      await tester.tap(find.text('起风了'));
      await tester.pumpAndSettle();
      expect(controller.hasAutomaticQqLibrary, isTrue);

      // Public fallback detail also loads every page without a click.
      expect(find.text('七里香'), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud-load-more')), findsNothing);

      // Back to personal playlists
      await tester.tap(find.byKey(const ValueKey('cloud-detail-back')));
      await tester.pumpAndSettle();
      expect(find.text('晨跑公开歌单'), findsOneWidget);

      // 4. Tap private playlist -> honest unavailable error -> retry succeeds once accessible
      await tester.tap(find.text('私密收藏歌单'));
      await _pumpCloudIdle(tester);
      expect(find.byType(CloudPlaylistDetailView), findsOneWidget);
      expect(find.text('未能读取账号曲目'), findsOneWidget);
      expect(find.text('此 QQ 音乐歌单的公开曲目不可用'), findsOneWidget);
      expect(find.textContaining('手动同步'), findsNothing);

      privateBlocked = false;
      await tester.tap(find.byKey(const ValueKey('cloud-empty-retry')));
      await _pumpCloudIdle(tester);
      expect(find.text('解禁公开曲'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('cloud-detail-back')));
      await tester.pumpAndSettle();

      // 5. Recommendations use web:false QQ public curated source, clearly labeled 平台精选
      await tester.tap(
        find.byKey(const ValueKey('playlist-mode-recommendations')),
      );
      await _pumpCloudIdle(tester);

      expect(
        find.byKey(const ValueKey('cloud-source-recommendations-qq-api')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cloud-rec-curated-badge')),
        findsOneWidget,
      );
      expect(find.text('平台精选'), findsOneWidget);
      expect(find.text('个性化推荐'), findsNothing);
      expect(find.text('QQ 官方华语精选'), findsOneWidget);
      expect(find.textContaining('手动同步'), findsNothing);

      // Open curated recommendation detail
      await tester.tap(find.text('QQ 官方华语精选'));
      await _pumpCloudIdle(tester);
      expect(find.text('官方精选曲一'), findsOneWidget);
      expect(find.text('平台精选'), findsOneWidget);

      // Verify zero webNavigate / webSnapshot throughout the entire flow
      expect(nativeMethods.where((m) => m != 'qqLibraryPage'), ['qqWebSignIn']);
      expect(nativeMethods.where((m) => m == 'qqLibraryPage'), hasLength(6));
      expect(
        musicuCalls,
        containsAll([
          ('CgiGetDiss', 8801),
          ('CgiGetDiss', 8802),
          ('get_hot_recommend', null),
          ('CgiGetDiss', 9901),
        ]),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Automatic QQ reads beyond the login snapshot, opens item 101 and plays daily and playlist rows by QQ website id',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const base = 'https://y.qq.com/n/ryqq_v2';
      final pages = <String, List<int>>{};
      final played = <String>[];
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'qqWebSignIn':
              return _qqAutoSnapshot();
            case 'qqStreamUri':
              played.add(args['trackId'] as String);
              throw PlatformException(code: 'forbidden');
            case 'qqLibraryPage':
              final section = args['section'] as String;
              final offset = args['offset'] as int;
              final limit = args['limit'] as int;
              (pages[section] ??= []).add(offset);
              if (section == 'tracks') {
                expect(args['playlistId'], '$base/playlist/101');
              }
              final last = section == 'daily' ? 1 : 100;
              return {
                'items': [
                  for (var i = offset; i <= last && i < offset + limit; i++)
                    {
                      'id': section == 'playlists'
                          ? '$base/playlist/${i + 1}'
                          : '$base/songDetail/$section$i',
                      'name': '$section 第 ${i + 1} 项',
                      'subtitle': section == 'playlists' ? '已收藏' : '歌手',
                    },
                ],
                if (offset + limit <= last) 'nextOffset': offset + limit,
              };
            default:
              fail('Unexpected native method $method');
          }
        },
        qrProviders: {
          AccountPlatform.qq: _fakeQqProvider(
            privatePlaylistBlocked: () => false,
          ),
        },
      );
      await controller.load();
      addTearDown(controller.dispose);
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      await controller.signInQqWindow();
      final deck = PlaybackDeck(OfflineCloudOutput());
      addTearDown(deck.dispose);
      await tester.pumpWidget(
        _wrapHome(accountsController: controller, deck: deck),
      );
      await _pumpCloudIdle(tester);
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await _pumpCloudIdle(tester);
      const offsets = [0, 20, 40, 60, 80, 100];
      expect(pages['favorites'], offsets);
      expect(find.text('晴天'), findsNothing);
      expect(find.text('101 首'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cloud-source-favorites-qq-web')),
          matching: find.image(
            const AssetImage('assets/platforms/qq-music.png'),
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('favorites 第 2 项'));
      await _pumpCloudIdle(tester);
      expect(played.single, '$base/songDetail/favorites1');
      expect(deck.index, 1);
      expect(deck.tracks, hasLength(101));
      expect(find.textContaining('播放失败'), findsOneWidget);
      expect(find.textContaining('已发送播放指令'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      expect(pages['playlists'], offsets);
      expect(find.text('101 个'), findsOneWidget);
      expect(find.text('晨跑公开歌单'), findsNothing);
      final target = find.text('playlists 第 101 项');
      await tester.scrollUntilVisible(
        target,
        480,
        scrollable: find.descendant(
          of: find.byType(CloudPlaylistsView),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await _pumpCloudIdle(tester);
      expect(pages['tracks'], offsets);
      await tester.tap(find.text('tracks 第 1 项'));
      await _pumpCloudIdle(tester);
      expect(played.last, '$base/songDetail/tracks0');
      expect(deck.tracks, hasLength(101));
      await tester.tap(find.byKey(const ValueKey('cloud-detail-back')));
      await _pumpCloudIdle(tester);
      await tester.tap(find.byKey(const ValueKey('playlist-mode-daily')));
      await _pumpCloudIdle(tester);
      expect(pages['daily'], [0]);
      expect(
        find.byKey(const ValueKey('cloud-source-daily-qq-web')),
        findsOneWidget,
      );
      await tester.tap(find.text('daily 第 2 项'));
      await _pumpCloudIdle(tester);
      expect(played.last, '$base/songDetail/daily1');
      expect(deck.index, 1);
      expect(deck.tracks, hasLength(2));
      expect(find.textContaining('手动同步'), findsNothing);
      expect(controller.hasAutomaticQqLibrary, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpCloudIdle(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Automatic QQ empty likes and playlists allow reloading without manual sync prompts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeMethods = <String>[];
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          nativeMethods.add(method);
          if (method == 'qqLibraryPage') return {'items': []};
          if (method == 'qqWebSignIn') {
            return _qqAutoSnapshot(
              name: '清风听众',
              showsFavorites: true,
              playlists: const [],
              tracks: const [],
            );
          }
          return null;
        },
        qrProviders: {
          AccountPlatform.qq: _fakeQqProvider(
            privatePlaylistBlocked: () => false,
          ),
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      await controller.signInQqWindow();

      await tester.pumpWidget(_wrapHome(accountsController: controller));
      await _pumpCloudIdle(tester);

      // Empty favorites
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await _pumpCloudIdle(tester);
      expect(find.text('该账号暂无已喜欢歌曲'), findsOneWidget);
      expect(find.textContaining('手动同步'), findsNothing);
      expect(find.byKey(const ValueKey('cloud-empty-retry')), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud-web-sync-qq')), findsNothing);

      // Empty playlists
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      expect(find.text('该账号暂无可展示的个人歌单'), findsOneWidget);
      expect(find.textContaining('手动同步'), findsNothing);
      expect(find.byKey(const ValueKey('cloud-empty-retry')), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud-web-sync-qq')), findsNothing);

      expect(nativeMethods, ['qqWebSignIn', 'qqLibraryPage', 'qqLibraryPage']);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Manual QQ website sync remains completely intact and distinct from automatic QQ signInQqWindow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final navigated = <(String, String)>[];
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'webOpen':
              return null;
            case 'webSnapshot':
              return _qqAutoSnapshot(name: '手动网页听众');
            case 'webNavigate':
              navigated.add((
                args['provider'] as String,
                args['destination'] as String,
              ));
              return null;
            case 'qqWebSignIn':
              return _qqAutoSnapshot(name: '自动扫码听众');
            case 'qqLibraryPage':
              return {'items': _qqAutoSnapshot()['playlists']};
            default:
              return null;
          }
        },
        qrProviders: {
          AccountPlatform.qq: _fakeQqProvider(
            privatePlaylistBlocked: () => false,
          ),
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      await controller.openWebsite(AccountPlatform.qq);
      await controller.syncWebsite(AccountPlatform.qq);
      expect(controller.hasAutomaticQqLibrary, isFalse);

      await tester.pumpWidget(_wrapHome(accountsController: controller));
      await _pumpCloudIdle(tester);

      // Manual QQ favorites retains manual sync disclosure
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await _pumpCloudIdle(tester);
      expect(find.text('官网当前页手动同步'), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud-web-sync-qq')), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud-auto-qq-badge')), findsNothing);

      // Manual QQ playlists retains navigateWebsite + guidance banner
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      expect(find.text('官网打开'), findsNWidgets(2));
      await tester.tap(find.text('晨跑公开歌单'));
      await tester.pumpAndSettle();
      expect(navigated, [('qq', _publicPlaylistUrl)]);
      expect(
        find.byKey(const ValueKey('cloud-web-guidance-banner')),
        findsOneWidget,
      );

      // Upgrading to signInQqWindow clears stale manual guidance and switches to automatic QQ
      await controller.signInQqWindow();
      await _pumpCloudIdle(tester);
      expect(controller.hasAutomaticQqLibrary, isTrue);
      expect(
        find.byKey(const ValueKey('cloud-web-guidance-banner')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('cloud-auto-qq-badge')), findsOneWidget);
      expect(find.textContaining('手动同步'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Offscreen Day/Night & wide/compact matrix (1100x740 & 640x460) renders automatic QQ likes, playlists, detail, and curated recommendations cleanly without overflow or web calls',
    (tester) async {
      final captureDir = reviewDir == null ? null : Directory(reviewDir);
      if (captureDir != null && !captureDir.existsSync()) {
        captureDir.createSync(recursive: true);
      }

      Future<void> capture(GlobalKey key, String filename) async {
        if (captureDir == null) return;
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2.0);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File(p.join(captureDir.path, filename));
          await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);
        });
      }

      final configs = [
        (const Size(1100, 740), Brightness.light, false, '1100x740_light'),
        (const Size(1100, 740), Brightness.dark, false, '1100x740_dark'),
        (const Size(640, 460), Brightness.light, true, '640x460_light'),
        (const Size(640, 460), Brightness.dark, true, '640x460_dark'),
      ];

      for (final (size, brightness, reduced, tag) in configs) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nativeMethods = <String>[];
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            nativeMethods.add(method);
            if (method == 'qqWebSignIn') return _qqAutoSnapshot();
            if (method == 'qqLibraryPage') {
              if (args['section'] == 'tracks') {
                return {
                  'items': [
                    {
                      'id': _likedTrackUrl1,
                      'name': '起风了',
                      'subtitle': '买辣椒也用券',
                    },
                  ],
                };
              }
              return {
                'items':
                    _qqAutoSnapshot()[args['section'] == 'playlists'
                        ? 'playlists'
                        : 'tracks'],
              };
            }
            if (method == 'webNavigate' || method == 'webSnapshot') {
              fail('Unexpected $method in $tag');
            }
            return null;
          },
          qrProviders: {
            AccountPlatform.qq: _fakeQqProvider(
              privatePlaylistBlocked: () => false,
            ),
          },
        );
        await controller.load();
        await controller.install(AccountPlatform.qq);
        await controller.setEnabled(AccountPlatform.qq, true);
        await controller.signInQqWindow();

        final boundaryKey = GlobalKey();
        final deck = PlaybackDeck(OfflineCloudOutput());
        await tester.pumpWidget(
          _wrapHome(
            accountsController: controller,
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            deck: deck,
          ),
        );
        await _pumpCloudIdle(tester);

        // Favorites
        await tester.tap(find.byKey(const ValueKey('nav-favorites')));
        await _pumpCloudIdle(tester);
        expect(find.text('晴天'), findsOneWidget);
        expect(find.textContaining('手动同步'), findsNothing);
        expect(tester.takeException(), isNull);
        await capture(boundaryKey, 'qq_auto_favorites_$tag.png');

        // Personal playlists
        await tester.tap(find.byKey(const ValueKey('nav-playlists')));
        await _pumpCloudIdle(tester);
        expect(find.text('晨跑公开歌单'), findsOneWidget);
        expect(find.textContaining('手动同步'), findsNothing);
        expect(tester.takeException(), isNull);
        await capture(boundaryKey, 'qq_auto_playlists_$tag.png');

        // In-app playlist detail
        await tester.tap(find.text('晨跑公开歌单'));
        await _pumpCloudIdle(tester);
        expect(find.text('起风了'), findsOneWidget);
        expect(find.textContaining('手动同步'), findsNothing);
        expect(tester.takeException(), isNull);
        await capture(boundaryKey, 'qq_auto_detail_$tag.png');

        // Back -> Curated recommendations
        await tester.tap(find.byKey(const ValueKey('cloud-detail-back')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('playlist-mode-recommendations')),
        );
        await _pumpCloudIdle(tester);
        expect(find.text('平台精选'), findsOneWidget);
        expect(find.text('QQ 官方华语精选'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture(boundaryKey, 'qq_auto_recommendations_$tag.png');

        expect(nativeMethods, [
          'qqWebSignIn',
          'qqLibraryPage',
          'qqLibraryPage',
          'qqLibraryPage',
        ]);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        controller.dispose();
        deck.dispose();
        await deck.closed;
      }
    },
  );
}
