import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/desktop_platform.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/ai/ai_connections.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/cloud_library.dart';
import 'package:xl_music/src/cloud_playback.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/desktop_controls.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/local_cover_lookup.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/mobile/neon.dart' show neonMobileTheme;
import 'package:xl_music/src/mobile/sense.dart' show MobileSensePage;
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/motion.dart';
import 'package:xl_music/src/music_row_ui.dart';
import 'package:xl_music/src/player_preferences.dart';
import 'package:xl_music/src/plugin_registry.dart';
import 'package:xl_music/src/sense/budget.dart';
import 'package:xl_music/src/sense/controller.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/learning_card.dart';
import 'package:xl_music/src/sense/page.dart';
import 'package:xl_music/src/sense/portrait_axes.dart';
import 'package:xl_music/src/sense/recommend.dart';
import 'package:xl_music/src/settings_group.dart';
import 'package:xl_music/src/settings_page.dart';
import 'package:xl_music/src/sources.dart';
import 'package:xl_music/src/track_art.dart';
import 'package:xl_music/src/unified_music.dart';

import 'cloud_ui_output.dart';
import 'review_frame.dart';

final class _Catalog extends Fake
    implements QrAccountProvider, QrStreamProvider, QrSearchProvider {
  final searches = <String>[];
  final lists = <String?>[];
  bool libraryOnly = false;
  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    lists.add(playlistId);
    return AccountPage([
      if (libraryOnly && playlistId == null) ...[
        const AccountItem('101', '每日歌曲推荐', ''),
        const AccountItem('102', 'Daily Mix 1', ''),
        const AccountItem('103', '周末旅行', ''),
      ] else if (playlistId == '103')
        const AccountItem('110', '沿途', '旅行乐团', durationMs: 180000),
    ], null);
  }

  @override
  final methods = const {'app': 'App'};
  @override
  final hosts = const ['example.invalid'];
  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'fixture',
        interval: const Duration(milliseconds: 1),
      );
  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: 'fixture');
  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => const AccountProfile('test', '测试');
  @override
  Future<AccountPage> searchTracks(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    searches.add(query);
    if (query == '甲歌手 潮汐') {
      return AccountPage(const [
        AccountItem('101', '潮汐', '甲歌手', durationMs: 182000),
      ], null);
    }
    return AccountPage(const [], null);
  }
}

class _Library extends Fake implements LocalLibrary {
  final songs = [
    for (final title in [
      '静夜',
      '风的方向',
      '浅蓝色的清晨',
      'Drifting into the sea',
      '夏日 (Live)',
    ])
      LibraryTrack(
        path: '/offline/$title.flac',
        title: title,
        artist: '南岸乐队',
        album: 'Night Jazz',
        durationMs: 212000,
      ),
  ];
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => songs.skip(offset).take(limit).toList();
}

class _Deck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    index = start;
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> jump(int target) async => index = target;
  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async => position.value = value;
  @override
  Future<void> setVolume(double value) async => volume = value;
}

Finder _key(String name) => find.byKey(ValueKey('sense-$name'));
Finder _inDialog(Finder finder) =>
    find.descendant(of: find.byType(AlertDialog).last, matching: finder);

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }
  expect(finder.hitTestable(), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _reveal(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);
  final root = File('Cargo.toml').existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  final target =
      Platform.environment['CARGO_TARGET_DIR'] ?? p.join(root.path, 'target');
  final worker = p.join(
    Platform.environment['XL_TEST_BUNDLE_DIR'] ?? p.join(target, 'debug'),
    Platform.isWindows ? 'xl-source-worker.exe' : 'xl-source-worker',
  );
  final bundle = File(
    p.join(
      root.path,
      'apps',
      'xl_music',
      'assets',
      'plugins',
      'sense.xlplugin',
    ),
  );
  final loader = TrackArt.defaultLoader;
  late Directory temp;
  late AccountController accounts;
  late CloudLibrary cloud;
  late CloudPlayback player;
  late PluginRegistry plugins;
  late CollectionStore store;
  late SenseController c;
  late Deck deck;

  setUp(() async {
    TrackArt.defaultLoader = (_) async => null;
    temp = await Directory.systemTemp.createTemp('xl-sense-ui-');
    final sourceStore = SourceStore(temp, workerPath: worker);
    plugins = PluginRegistry(sourceStore);
    await sourceStore.install(await sourceStore.inspect(bundle));
  });
  tearDown(() async {
    c.dispose();
    store.dispose();
    player.dispose();
    cloud.dispose();
    accounts.dispose();
    plugins.dispose();
    deck.dispose();
    TrackArt.defaultLoader = loader;
    TrackArt.clearCache();
    appLanguage.value = AppLanguage.chinese;
    await temp.delete(recursive: true);
  });

  Widget settingsOverview() {
    final lyrics = LyricsController(deck, providers: const []);
    final covers = LocalCoverLookup(accounts, store);
    final prefs = PlayerPreferences();
    final unavailable = ValueNotifier(<PlayerCommand>{});
    addTearDown(lyrics.dispose);
    addTearDown(covers.dispose);
    addTearDown(prefs.dispose);
    addTearDown(unavailable.dispose);
    return SettingsPage(
      lyrics: lyrics,
      collections: store,
      localCovers: covers,
      library: cloud,
      sources: plugins.store,
      preferences: prefs,
      desktop: DesktopControls(),
      unavailableShortcuts: unavailable,
      setGlobalShortcut: (_, _) async {},
      aiConnections: c.ai,
      sense: c,
    );
  }

  Future<void> waitForRanking(WidgetTester tester) async {
    final wait = Stopwatch()..start();
    while (c.busy) {
      if (wait.elapsed > const Duration(seconds: 8)) fail('Ranking timed out');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 12)),
      );
      await tester.pump(const Duration(milliseconds: 15));
    }
  }

  Future<GlobalKey> show(
    WidgetTester tester,
    Size size, {
    bool settings = false,
    bool onDevice = false,
    bool restoreMemory = false,
    _Library? library,
    Future<void> Function(bool folder)? addMusic,
    bool overlay = false,
    _Catalog? catalog,
    Future<String>? restore,
    AiConnections? ai,
    Brightness brightness = Brightness.light,
    ThemeAccent accent = ThemeAccent.sky,
    AppLanguage language = AppLanguage.chinese,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    appLanguage.value = language;
    accounts = AccountController.withDependencies(
      qrProviders: {AccountPlatform.qq: ?catalog},
      nativeCall: (method, _) async =>
          method == 'secretRead' ? await restore : null,
    );
    deck = catalog == null ? _Deck() : PlaybackDeck(OfflineCloudOutput());
    cloud = CloudLibrary(accounts, plugins: plugins);
    player = CloudPlayback(deck, accounts, plugins: plugins);
    store = CollectionStore(
      onDevice ? temp : null,
      deck,
      library ?? _Library(),
    );
    if (onDevice) store.audio!.toggle();
    Future<void> loadController() async {
      c = SenseController(
        restoreMemory ? temp : null,
        store,
        cloud,
        player,
        plugins,
        ai,
      );
      await c.load(store.load());
    }

    if (onDevice || restoreMemory) {
      await tester.runAsync(loadController);
    } else {
      await loadController();
    }
    c.select(plugins.firstRecommender!);
    if (catalog != null) {
      const qq = AccountPlatform.qq;
      await accounts.install(qq);
      await accounts.setEnabled(qq, true);
      final login = accounts.startQrLogin(qq);
      for (var i = 0; i < 30 && !accounts.state(qq).authorized; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(accounts.state(qq).authorized, isTrue);
      await login;
    }
    final frame = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: musicTheme(brightness, accent),
          builder: (context, child) => AppLanguageScope(
            language: language,
            child: MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(disableAnimations: size.width < 800),
              child: overlay ? SenseOverlayHost(child: child!) : child!,
            ),
          ),
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.fromLTRB(
                size.width >= 640 ? 106 : 12,
                24,
                12,
                80,
              ),
              child: settings
                  ? settingsOverview()
                  : overlay
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        SensePage(controller: c),
                        SenseLearningPulse(c),
                      ],
                    )
                  : SensePage(controller: c, addMusic: addMusic),
            ),
          ),
        ),
      ),
    );
    await waitForRanking(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    return frame;
  }

  // The runtime is an actual subprocess. Pump its I/O without advancing the
  // widget test clock through a permanently animating progress indicator.
  Future<void> generate(
    WidgetTester tester,
    Finder button, {
    String? confirm,
  }) async {
    await _reveal(tester, button);
    await tester.tap(button);
    final wait = Stopwatch()..start();
    await tester.pump();
    if (confirm != null) {
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('在平台曲库找歌'), findsOneWidget);
      await tester.tap(_inDialog(find.text(confirm)));
      await tester.pump();
    }
    while (c.busy) {
      if (wait.elapsed > const Duration(seconds: 8)) {
        fail('Recommendation timeout');
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 12)),
      );
      await tester.pump(const Duration(milliseconds: 15));
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(c.generated, isTrue, reason: c.notice);
  }

  testWidgets('phone waits for a settled Sense tab before automatic ranking', (
    tester,
  ) async {
    await show(tester, const Size(390, 844), settings: true);
    final entrance = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 280),
    );
    addTearDown(entrance.dispose);
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    entrance.forward();
    await tester.pumpWidget(
      MaterialApp(
        theme: neonMobileTheme(Brightness.light),
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, active, _) => MobileSensePage(
              entrance: entrance,
              active: active,
              controller: c,
              addMusic: (_) async {},
              onAiSettings: () {},
              onAccounts: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 90));
    expect(c.busy || c.generated, isFalse);
    visible.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(c.busy || c.generated, isFalse);
    entrance.forward(from: 0);
    visible.value = true;
    await tester.pump();
    expect(c.busy || c.generated, isFalse);
    await tester.pump(const Duration(milliseconds: 310));
    await waitForRanking(tester);
    expect(c.generated, isTrue, reason: c.notice);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'phone recipes stay offline and mix consent ends when leaving Sense',
    (tester) async {
      var calls = 0;
      String? secret;
      final ai = AiConnections(
        root: temp,
        nativeCall: (method, args) async {
          if (method == 'aiSecretWrite') secret = args['value'] as String;
          if (method == 'aiSecretRead') return secret;
          return null;
        },
        transport: (_) async {
          calls++;
          return AiReply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {'content': '{"order":[0,1]}'},
                },
              ],
              'usage': {'total_tokens': 12},
            }),
          );
        },
      );
      addTearDown(ai.dispose);
      await tester.runAsync(
        () => ai.save(AiProvider.deepseek, apiKey: 'fixture-key'),
      );
      await show(tester, const Size(390, 844), ai: ai);
      await c.book.saveRecipe('只用现有歌单', const SenseIntent(excludeLive: true));
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: neonMobileTheme(Brightness.light),
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: active,
              builder: (_, visible, _) => MobileSensePage(
                active: visible,
                controller: c,
                addMusic: (_) async {},
                onAiSettings: () {},
                onAccounts: () {},
              ),
            ),
          ),
        ),
      );
      await waitForRanking(tester);
      await tester.pumpAndSettle();
      Future<void> replay() async {
        await _tap(
          tester,
          find.byKey(const ValueKey('mobile-sense-saved-btn')),
        );
        await tester.tap(find.text('只用现有歌单'));
        await tester.pump(const Duration(milliseconds: 410));
        await waitForRanking(tester);
        await tester.pumpAndSettle();
        expect(c.intent.excludeLive, isTrue);
        expect(find.text('允许并选歌'), findsNothing);
        expect(c.previewRun?.tokens, 0);
      }

      await replay();
      expect(calls, 0);
      await _tap(
        tester,
        find.byKey(const ValueKey('mobile-sense-generate-btn')),
      );
      await tester.tap(find.text('允许并选歌'));
      await tester.pump(const Duration(milliseconds: 460));
      await waitForRanking(tester);
      await tester.pumpAndSettle();
      expect(calls, 1);
      await replay();
      expect(calls, 1);
      active.value = false;
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.byKey(const ValueKey('mobile-sense-generate-btn')),
      );
      expect(find.text('允许并选歌'), findsOneWidget);
      expect(calls, 1);
      await _tap(tester, find.text('取消'));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('an empty library opens straight into local picks after import', (
    tester,
  ) async {
    final library = _Library()..songs.clear();
    final actions = <bool>[];
    final frame = await show(
      tester,
      const Size(820, 550),
      onDevice: true,
      library: library,
      addMusic: (folder) async {
        actions.add(folder);
        if (!folder) return;
        library.songs.addAll(_Library().songs);
        await store.refresh();
      },
    );
    expect(find.text('先把喜欢的歌加到曲库'), findsOneWidget);
    expect(_key('generate'), findsNothing);
    await captureReviewFrame(tester, frame, 'sense-local-empty');
    await _tap(tester, find.text('添加歌曲'));
    await _tap(tester, find.text('添加文件夹'));
    expect(actions, [false, true]);
    // CollectionStore serializes work behind the asynchronous disk restore.
    for (var i = 0; i < 60 && store.allTracks.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(store.allTracks, hasLength(5));
    expect(find.text('为你推荐'), findsOneWidget);
    expect(find.text('播放 5 首'), findsOneWidget);
    expect(c.budget.calls, 0);
    expect(c.learning, isFalse);
    await captureReviewFrame(tester, frame, 'sense-local-ready');
    await tester.tap(find.text('更多推荐'));
    await tester.pump();
    await waitForRanking(tester);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('本机选歌'));
    expect(find.text('播放 5 首'), findsOneWidget);
    expect(deck.tracks, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !hasDesktopWorkspace);

  testWidgets(
    'local XL Sense is usable before audio analysis, toggle learning and favorites without AI',
    (tester) async {
      await show(tester, const Size(1000, 690), onDevice: true);
      expect(find.text('为你推荐'), findsOneWidget);
      expect(find.text('找相似的歌'), findsOneWidget);
      expect(find.text('播放 5 首'), findsOneWidget);
      expect(find.textContaining('声音分析'), findsNothing);
      expect(find.text('生成音乐画像'), findsNothing);
      expect(c.learning, isFalse);
      await _tap(tester, find.text('音乐记忆'));
      expect(find.text('本机学习已关闭'), findsOneWidget);
      await _tap(tester, _key('start-local-learning'));
      expect(c.learning, isTrue);
      expect(find.text('正在了解你的听歌习惯'), findsOneWidget);
      await _tap(tester, find.text('完成').last);
      Future<void> favorite(String hint, int count) async {
        await tester.tap(find.byTooltip(hint).first);
        for (var i = 0; i < 80 && store.favorites.length != count; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(store.favorites.length, count);
      }

      await favorite('收藏', 1);
      expect(c.memory.events.single.reason, 'favorite');
      await _tap(tester, find.text('我的收藏'));
      expect(find.text('播放 1 首'), findsOneWidget);
      await favorite('取消收藏', 0);
      expect(c.memory.events.last.reason, 'unfavorite');
      expect(find.text('还没有本机收藏'), findsOneWidget);
      expect(c.budget.calls, 0);
      expect(deck.tracks, isEmpty);
      await _tap(tester, find.text('看看为你推荐'));
      await _tap(tester, find.text('找相似的歌'));
      await _tap(tester, find.text('静夜').last);
      expect(find.text('同一位歌手'), findsNWidgets(4));
      expect(find.text('继续分析'), findsOneWidget);
      expect(deck.tracks, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !hasDesktopWorkspace,
  );
  testWidgets('profile axis can be rejected from music memory', (tester) async {
    await show(tester, const Size(1100, 740));
    await tester.runAsync(
      () => c.journal.confirm(
        [],
        portrait: '偏爱旋律',
        axes: const [
          TasteAxis('melody', '喜欢明快旋律', sources: ['收藏记录']),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, _key('memory-entry'));
    final update = find
        .ancestor(
          of: find.text('更新音乐画像'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        )
        .first;
    final axes = find
        .ancestor(
          of: find.textContaining('口味分析'),
          matching: find.byType(ExpansionTile),
        )
        .first;
    expect(
      tester.getTopLeft(axes).dy - tester.getBottomLeft(update).dy,
      greaterThanOrEqualTo(12),
    );
    await _tap(tester, find.textContaining('口味分析'));
    await _tap(tester, find.text('旋律').first);
    expect(find.textContaining('收藏记录'), findsWidgets);
    await _tap(tester, find.text('不准确'));
    await tester.runAsync(c.journal.flush);
    expect(c.journal.axes['melody']?.trust, AxisTrust.rejected);
  });

  for (final size in [const Size(320, 640), const Size(1100, 740)]) {
    testWidgets('initialize, confirm and inspect the music profile at $size', (
      tester,
    ) async {
      var requests = 0;
      var discuss = false;
      final firstReply = Completer<void>();
      String? secret;
      AiConnections connection() => AiConnections(
        root: temp,
        nativeCall: (method, args) async {
          if (method == 'aiSecretWrite') secret = args['value'] as String;
          if (method == 'aiSecretRead') return secret;
          return null;
        },
        transport: (req) async {
          requests++;
          if (requests == 1) await firstReply.future;
          if (discuss && requests == 2) {
            // While the named request is in flight, answer a player prompt.
            c.askNow();
            await c.answerLearning(c.pendingQuestion!, -1, written: '喜欢温柔的旋律');
          }
          expect(req.body, isNot(contains('/offline/')));
          expect(req.body, isNot(contains('fixture-key')));
          expect(
            req.body,
            !discuss
                ? isNot(contains('南岸乐队'))
                : requests == 2
                ? contains('南岸乐队')
                : isNot(contains('静夜')),
          );
          expect(req.body, isNot(contains('再多一些爵士')));
          final prompt =
              jsonDecode(req.body!)['messages'][0]['content'] as String;
          final data = jsonDecode(prompt.split('\n').last);
          final cards = data['evidence'] as List? ?? const [];
          final replied = data['dialogue'] != null;
          if (replied) {
            expect(data['dialogue']['answer'], isNotEmpty);
            expect(data.containsKey('rows'), isFalse);
            expect(data.containsKey('favorites'), isFalse);
            expect(cards, isEmpty);
          }
          final artist = replied
              ? ''
              : cards.firstWhere((e) => e['dimension'] == 'artist')['subject'];

          return AiReply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': jsonEncode({
                      'status': 'draft',
                      'summary': replied ? '你更在意旋律的起伏。' : '你收藏了 $artist 的作品。',
                      'question': discuss && !replied
                          ? '听抒情歌时，你更喜欢哪种感觉？'
                          : null,
                      if (discuss && !replied)
                        'choices': ['旋律更重要', '我更喜欢《空白格》那样克制'],
                      if (replied) 'directions': ['治愈', '民谣'],
                      'next': '可以继续探索。',
                      'findings': [
                        for (final e in cards.take(3))
                          {
                            'subject': e['subject'],
                            'kind': e['ceiling'],
                            'action': e['action'],
                            'scope': e['scope'],
                            'support': [e['id']],
                            'against': e['against'],
                          },
                      ],
                    }),
                  },
                },
              ],
              'usage': {'total_tokens': 98},
            }),
          );
        },
      );
      final setup = connection();
      await tester.runAsync(
        () => setup.save(AiProvider.deepseek, apiKey: 'fixture-key'),
      );
      setup.dispose();
      final ai = connection();
      addTearDown(ai.dispose);
      await tester.runAsync(ai.load);
      expect(ai.state(ai.selected).model, isEmpty);
      Future<void> analyze(String label) async {
        for (
          var i = 0;
          i < 80 && find.textContaining('查看发送内容').evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 15));
        }
        await _reveal(tester, find.text(label));
        await tester.tap(find.text(label));
        await tester.pump();
        if (!firstReply.isCompleted) {
          for (var i = 0; i < 100 && requests == 0; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(requests, 1);
          await tester.tapAt(const Offset(3, 3));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump(const Duration(milliseconds: 350));
          await tester.binding.handlePopRoute();
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.text('分析中…'), findsOneWidget);
          await tester.tap(find.text('停止').last);
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.text('停止并关闭'), findsOneWidget);
          await tester.tap(find.text('继续'));
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.text('分析中…'), findsOneWidget);
          firstReply.complete();
        }
        for (
          var i = 0;
          i < 100 && find.text('分析中…').evaluate().isNotEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 12)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
      }

      final frame = await show(tester, size, ai: ai);
      await tester.runAsync(() async {
        for (final song in c.store.allTracks.take(2).toList()) {
          await c.store.toggleFavorite(song);
        }
      });
      await tester.pumpAndSettle();
      await _tap(tester, _key('memory-entry'));
      await captureReviewFrame(
        tester,
        frame,
        'sense-hub-${size.width.toInt()}',
      );
      await _tap(tester, find.text('生成音乐画像'));
      await captureReviewFrame(
        tester,
        frame,
        'sense-setup-${size.width.toInt()}',
      );
      expect(requests, 0);
      expect(find.byType(CheckboxListTile), findsNothing);
      await analyze('开始 AI 分析');
      expect(requests, 1);
      await tester.tapAt(const Offset(3, 3));
      await tester.pumpAndSettle();
      expect(_key('seed-confirm'), findsOneWidget);
      expect(c.journal.entries, isEmpty);
      expect(c.journal.portrait, isEmpty);
      await _tap(tester, find.text('取消'));
      expect(c.journal.entries, isEmpty);
      await _tap(tester, find.text('生成音乐画像'));
      await analyze('开始 AI 分析');
      expect(find.text('已复用 · 0 tokens'), findsOneWidget);
      expect(find.text('补充或修正（可选）'), findsNothing);
      expect(_key('seed-correction'), findsNothing);
      expect(requests, 1);
      expect(c.budget.used, 98);
      await _tap(tester, find.text('确认画像'));

      expect(c.journal.portrait, contains('南岸乐队'));

      if (size.width < 800) await _tap(tester, find.text('偏好管理'));
      expect(find.text('多听 · 南岸乐队'), findsOneWidget);
      if (size.width < 800) await _tap(tester, find.text('画像与近况'));
      await _tap(tester, find.byTooltip('画像选项'));
      await _tap(tester, find.text('移除 AI 画像及其偏好'));
      await _tap(tester, _inDialog(find.text('移除')));
      expect(c.journal.entries, isEmpty);
      await c.memory.setEnabled(true);
      await tester.pumpAndSettle();
      discuss = true;
      await _tap(tester, find.text('生成音乐画像'));
      await _tap(tester, find.text('结合具体作品分析与对话'));
      await analyze('开始 AI 分析');
      expect(find.textContaining('账号或记忆已变化'), findsNothing);
      expect(c.interactions.current.first.text, contains('喜欢温柔的旋律'));
      await captureReviewFrame(
        tester,
        frame,
        'sense-discussion-${size.width.toInt()}',
      );
      final longChoice = find.textContaining('我更喜欢《空白格》');
      final card = find
          .ancestor(of: longChoice, matching: find.byType(InkWell))
          .first;
      expect(
        tester.getSize(card).height,
        greaterThanOrEqualTo(tester.getSize(longChoice).height + 24),
      );
      await _tap(tester, find.text('旋律更重要'));
      expect(_key('seed-confirm'), findsNothing);
      expect(_key('seed-send').hitTestable(), findsOneWidget);
      expect(requests, 2);
      expect(c.journal.portrait, isEmpty);
      await analyze('发送回答');
      expect(requests, 3);
      expect(find.textContaining('本次对话 196 tokens'), findsOneWidget);
      for (final reply in ['更偏爱慢歌', '也喜欢现场版', '想多听新歌']) {
        await tester.enterText(_inDialog(find.byType(TextField)), reply);
        await tester.pumpAndSettle();
        await analyze('发送回答');
      }
      expect(requests, 6);
      expect(find.textContaining('本次对话 490 tokens'), findsOneWidget);
      expect(find.textContaining('上次 98'), findsNothing);
      expect(find.byTooltip(RegExp('上次 98.*今日 588 /')), findsOneWidget);
      expect(find.text('想多听新歌'), findsOneWidget);
      expect(find.text('你更在意旋律的起伏。'), findsOneWidget);
      expect(c.journal.portrait, isEmpty);
      expect(find.text('未来 7 天多推荐（可选）'), findsOneWidget);
      final disclosure = find
          .ancestor(
            of: find.text('查看判断依据'),
            matching: find.byType(ExpansionTile),
          )
          .first;
      final surface = find
          .ancestor(of: disclosure, matching: find.byType(Material))
          .first;
      expect(tester.widget<Material>(surface).clipBehavior, Clip.antiAlias);
      final folk = find.widgetWithText(FilterChip, '民谣');
      expect(tester.widget<FilterChip>(folk).selected, isTrue);
      await _tap(tester, folk);
      expect(tester.widget<FilterChip>(folk).selected, isFalse);
      c.askNow();
      await c.answerLearning(c.pendingQuestion!, -1, written: '喜欢轻松的歌');
      await _tap(tester, find.text('确认画像'));
      expect(c.interactions.current.length, 2);
      expect(c.journal.entries.any((n) => n.value == '民谣'), isFalse);
      expect(c.journal.portrait, '你更在意旋律的起伏。');
      expect(
        c.journal.entries.any(
          (n) => n.tag && n.value == '治愈' && n.kind == 'explore',
        ),
        isTrue,
      );
    });

    testWidgets(
      'learning inspector displays real evidence and filters at $size',
      (tester) async {
        final frame = await show(
          tester,
          size,
          brightness: size.width < 400 ? Brightness.dark : Brightness.light,
        );
        await c.memory.setEnabled(true);
        final song = c.store.allTracks.first;
        await c.store.toggleFavorite(song);
        await c.tags.setLabels(song, ['爵士']);
        await tester.pumpAndSettle();
        await tester.enterText(_key('request'), '想听爵士，别放现场版');
        await generate(tester, _key('generate'));
        final run = c.previewRun!;
        expect(run.stats.history, 1);
        expect(run.order, hasLength(4));
        expect(
          run.stats.filtered.values.fold<int>(0, (a, b) => a + b) +
              run.stats.eligible,
          run.stats.candidates,
        );
        await _tap(tester, _key('memory-entry'));
        await _tap(tester, _key('memory-inspector'));
        expect(find.text('已记住 1'), findsOneWidget);
        expect(find.text('+8.00'), findsOneWidget);
        await captureReviewFrame(
          tester,
          frame,
          'sense-activity-${size.width.toInt()}',
        );
        await _tap(tester, find.text('本次判定 1'));
        expect(find.textContaining('已计入'), findsOneWidget);
        await _tap(tester, find.text('偏好记忆'));
        expect(find.textContaining('已关联 1 / 1'), findsOneWidget);
        await _tap(tester, find.text('标签与规则'));
        expect(find.textContaining('爵士（手动）'), findsOneWidget);
        await _tap(tester, find.text('推荐过程'));
        expect(find.textContaining('筛选后 4'), findsOneWidget);
        expect(find.textContaining('命中排除条件'), findsOneWidget);
        await captureReviewFrame(
          tester,
          frame,
          'sense-rank-${size.width.toInt()}',
        );
        expect(c.budget.calls, 0);
        expect(c.previewRun, same(run));
        await c.memory.clear();
        await tester.pumpAndSettle();
        expect(c.previewRun, isNull);
        expect(find.textContaining('筛选后 4'), findsNothing);
        await _tap(tester, find.byTooltip('关闭').last);
      },
    );
  }

  for (final (size, brightness) in [
    (const Size(320, 640), Brightness.light),
    (const Size(640, 460), Brightness.dark),
    (const Size(1100, 740), Brightness.light),
  ]) {
    testWidgets('offline preview, edit, save and reopen at $size', (
      tester,
    ) async {
      final frame = await show(tester, size, brightness: brightness);
      final width = size.width.toInt();
      expect(c.results, isNotEmpty);
      expect(deck.tracks, isEmpty);
      expect(c.budget.calls, 0);
      expect(find.text('从已有歌曲中选'), findsNothing);
      expect(_key('mix-details'), findsOneWidget);
      expect(find.text('AI 理解'), findsNothing);
      expect(find.text('联网找歌'), findsNothing);
      expect(_key('generate').hitTestable(), findsOneWidget);
      await captureReviewFrame(tester, frame, 'sense-ready-$width');
      await tester.enterText(_key('request'), '想听爵士，别放现场版');
      await generate(tester, _key('generate'));
      expect(c.results, hasLength(4), reason: c.notice);
      expect(c.intent.excludeLive, isTrue);
      expect(c.book.rules, isEmpty);
      expect(deck.tracks, isEmpty);
      expect(c.budget.calls, 0);
      if (width < 800) {
        await tester.ensureVisible(find.textContaining('推荐预览'));
        await tester.pumpAndSettle();
      }
      await captureReviewFrame(tester, frame, 'sense-preview-$width');
      final edited = (c.results.first.row as LocalMusicRow).track;
      final first = find.byKey(ValueKey(c.results.first.id));
      if (first.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          first,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }
      await _tap(
        tester,
        find.descendant(of: first, matching: find.byTooltip('编辑标签')),
      );
      await _tap(tester, _inDialog(find.text('钢琴')));
      await _tap(tester, _inDialog(find.text('保存')));
      expect(c.tags.labels(edited), ['钢琴']);
      await _tap(tester, find.byTooltip('从预览移除').first);
      expect(c.results, hasLength(3));
      expect(store.allTracks, hasLength(5));
      if (hasDesktopWorkspace) await _tap(tester, _key('more'));
      await _tap(tester, find.text('保存歌单'));
      expect(
        tester
            .widget<FilledButton>(_inDialog(find.byType(FilledButton)))
            .onPressed,
        isNull,
      );
      await tester.enterText(_inDialog(find.byType(TextField)), '深夜');
      await tester.pumpAndSettle();
      await _tap(tester, _inDialog(find.text('保存')));
      expect(c.book.mixes['深夜'], hasLength(3));
      await _tap(tester, find.byTooltip('保存的歌单和听法'));
      await _tap(tester, _inDialog(find.text('深夜')));
      expect(c.savedName, '深夜');
      expect(deck.tracks, isEmpty);
      expect(find.text('追加队列'), findsNothing);
      await deck.open([edited], 0);
      await tester.pumpAndSettle();
      if (hasDesktopWorkspace && width < 480) await _tap(tester, _key('more'));
      await _tap(tester, find.text('追加队列'));
      expect(deck.current, same(edited));
      expect(deck.tracks, hasLength(4));
      await _tap(tester, find.byTooltip('撤销追加'));
      expect(deck.tracks, [edited]);
      expect(find.byTooltip('撤销追加'), findsNothing);
      await _tap(tester, find.text('播放全部'));
      expect(deck.tracks, hasLength(3));
      expect(deck.playing, isTrue);
      final glyph = find.byType(LiveEqGlyph);
      final active = find.byKey(ValueKey(c.results.first.id));
      expect(find.descendant(of: active, matching: glyph), findsOneWidget);
      expect(tester.widget<LiveEqGlyph>(glyph).playing, isTrue);
      final title = find.descendant(
        of: active,
        matching: find.byType(MusicTrackTitle),
      );
      expect(
        tester.widget<MusicTrackTitle>(title).color,
        tester.element(title).palette.accentInk,
      );
      if (width >= 1100) {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: tester.getCenter(title));
        await tester.pumpAndSettle();
        expect(find.descendant(of: active, matching: glyph), findsOneWidget);
        expect(
          find.descendant(
            of: active,
            matching: find.byIcon(Icons.play_arrow_rounded),
          ),
          findsNothing,
        );
        await mouse.removePointer();
        await tester.pumpAndSettle();
      }
      await deck.toggle();
      await tester.pumpAndSettle();
      expect(tester.widget<LiveEqGlyph>(glyph).playing, isFalse);
      await deck.open(deck.tracks, 1);
      await tester.pumpAndSettle();
      expect(find.descendant(of: active, matching: glyph), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(ValueKey(c.results[1].id)),
          matching: glyph,
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets(
    'only approved online previews skip future catalog prompts until revoked',
    (tester) async {
      final catalog = _Catalog();
      await show(tester, const Size(1100, 740), catalog: catalog);
      final option = find.text('联网找歌');
      final prompt = find.text('在平台曲库找歌');
      await tester.enterText(_key('request'), '想听薛之谦');
      if (hasDesktopWorkspace) {
        expect(find.text('已开启联网找歌'), findsNothing);
        expect(find.byTooltip(RegExp('联网找歌')), findsOneWidget);
      } else {
        await _tap(tester, _key('options'));
        await _tap(tester, option);
      }
      await generate(tester, _key('generate'), confirm: '跳过');
      expect(c.memory.alwaysAllowSearch, isFalse);
      expect(catalog.searches, isEmpty);
      await generate(tester, _key('generate'), confirm: '始终允许搜索');
      expect(c.memory.alwaysAllowSearch, isTrue);
      expect(catalog.searches, ['薛之谦']);
      await generate(tester, _key('generate'));
      expect(prompt, findsNothing);
      expect(catalog.searches, ['薛之谦', '薛之谦']);
      if (hasDesktopWorkspace) await _tap(tester, _key('options'));
      await _tap(tester, option);
      await generate(tester, _key('generate'));
      expect(catalog.searches, hasLength(2));
      await _tap(tester, _key('memory-entry'));
      await _tap(tester, _key('memory-settings'));
      await _tap(tester, _key('allow-search'));
      await _tap(tester, find.text('完成').last);
      await _tap(tester, find.text('完成'));
      expect(c.memory.alwaysAllowSearch, isFalse);
      await _tap(tester, _key('options'));
      await _tap(tester, option);
      await generate(tester, _key('generate'), confirm: '跳过');
      expect(catalog.searches, hasLength(2));
      expect(c.memory.enabled, isFalse);
    },
  );

  testWidgets(
    'exclusions and recipes need explicit confirmation and can be removed',
    (tester) async {
      await show(tester, const Size(1100, 740));
      await tester.enterText(_key('request'), '别放现场版');
      await generate(tester, _key('generate'));
      if (hasDesktopWorkspace) await _tap(tester, _key('more'));
      await _tap(tester, find.text('记住排除条件'));
      await _tap(tester, _inDialog(find.text('取消')));
      expect(c.book.rules, isEmpty);
      if (hasDesktopWorkspace) await _tap(tester, _key('more'));
      await _tap(tester, find.text('记住排除条件'));
      await _tap(tester, _inDialog(find.text('记住')));
      expect(c.book.rules.single.excludeLive, isTrue);
      if (hasDesktopWorkspace) await _tap(tester, _key('more'));
      await _tap(
        tester,
        hasDesktopWorkspace ? find.text('保存听法') : find.byTooltip('保存听法'),
      );
      await tester.enterText(_inDialog(find.byType(TextField)), '录音室精选');
      await tester.pumpAndSettle();
      await _tap(tester, _inDialog(find.text('保存')));
      expect(c.book.recipes['录音室精选']!.excludeLive, isTrue);
      expect(c.book.mixes, isEmpty);
      await _tap(tester, find.byTooltip('保存的歌单和听法'));
      await _tap(tester, _inDialog(find.byTooltip('删除')));
      await _tap(tester, _inDialog(find.text('删除')));
      expect(c.book.recipes, isEmpty);
      expect(c.book.rules, hasLength(1));
      expect(find.byType(AlertDialog), findsNothing);
      expect(c.budget.calls, 0);
      expect(deck.tracks, isEmpty);
    },
  );

  testWidgets(
    'memory starts off, clears signals and tags separately and retains recipes',
    (tester) async {
      final frame = await show(
        tester,
        const Size(640, 460),
        brightness: Brightness.dark,
      );
      await _tap(tester, _key('memory-entry'));
      await _tap(tester, _key('memory-settings'));
      expect(c.learning, isFalse);
      await _tap(tester, _key('learning'));
      expect(c.learning, isTrue);
      final track = store.allTracks.first;
      await store.toggleFavorite(track);
      await c.tags.setLabels(track, ['流行']);
      const intent = SenseIntent(excludeLive: true);
      await c.book.saveRecipe('录音室', intent);
      await c.book.remember(intent);
      await tester.pumpAndSettle();
      await captureReviewFrame(tester, frame, 'sense-memory-640');
      Finder clear(String title) => find.descendant(
        of: find.widgetWithText(ListTile, title),
        matching: find.text('清空'),
      );
      expect(find.text('清空'), findsNothing);
      await _tap(tester, find.text('管理记录、标签与排除条件'));
      await _tap(tester, clear('听歌行为 · 1'));
      await _tap(tester, _inDialog(find.text('取消')));
      expect(c.memory.count, 1);
      await _tap(tester, clear('听歌行为 · 1'));
      await _tap(tester, _inDialog(find.text('清空')));
      expect(c.memory.count, 0);
      expect(store.favorites, [track]);
      expect(c.tags.count, 1);
      await _tap(tester, clear('本地歌曲标签 · 1'));
      await _tap(tester, _inDialog(find.text('清空')));
      expect(c.tags.count, 0);
      await _tap(tester, find.byTooltip('忘记'));
      expect(c.book.rules, isEmpty);
      expect(c.book.recipes.keys, ['录音室']);
      await _tap(tester, find.text('自定义'));
      await tester.enterText(
        find.byKey(const ValueKey('custom-budget-input')),
        '3000',
      );
      await _tap(tester, find.text('保存'));
      expect(c.budget.limit, 3000);
      await _tap(tester, find.text('完成').last);
      await _tap(tester, find.text('完成').last);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  for (final language in [AppLanguage.chinese, AppLanguage.english]) {
    testWidgets(
      'daily readiness explains retained platform picks in $language',
      (tester) async {
        final today = DateTime.now().toIso8601String().substring(0, 10);
        await tester.runAsync(() async {
          await File('${temp.path}/sense-memory.json').writeAsString(
            jsonEncode({
              'version': 1,
              'platformLearning': true,
              'enabled': true,
              'events': [],
              'totals': [
                [today, 'Tides', '下午', 'chosen', 2],
                [today, 'Tides', '上午', 'chosen', 1],
                [today, 'Vale', '下午', 'chosen', 1],
              ],
            }),
          );
        });
        final frame = await show(
          tester,
          const Size(640, 460),
          restoreMemory: true,
          language: language,
        );
        await _tap(tester, _key('growth'));
        final en = language == AppLanguage.english;
        await _tap(
          tester,
          find.textContaining(en ? 'Daily AI mix readiness' : '每日 AI 推荐准备度'),
        );
        expect(find.text(en ? 'Platform picks' : '平台点播'), findsOneWidget);
        expect(find.text('2 / 100'), findsOneWidget);
        expect(find.text('0 / 100'), findsOneWidget);
        expect(find.text('0.0 / 5'), findsOneWidget);
        await captureReviewFrame(
          tester,
          frame,
          'daily-platform-${language.name}',
        );
        expect(c.budget.calls, 0);
        expect(c.dailyEnabled, isFalse);
        expect(tester.takeException(), isNull);
        await _tap(tester, find.text(en ? 'Done' : '完成').last);
      },
    );
  }

  testWidgets(
    'a service without recommendations contributes personal playlists but never daily shortcuts',
    (tester) async {
      final catalog = _Catalog()..libraryOnly = true;
      await show(
        tester,
        const Size(980, 740),
        library: _Library()..songs.clear(),
        catalog: catalog,
      );
      expect(c.showingMemoryMix, isTrue, reason: c.notice);
      expect(catalog.lists, [null, '103']);
      expect(c.results.single.row.title, '沿途');
      expect(c.results.single.reason, '来自你在平台上的歌单');
      expect(catalog.searches, isEmpty);
      expect(c.budget.calls, 0);
      expect(deck.tracks, isEmpty);
    },
    skip: !hasDesktopWorkspace,
  );

  testWidgets(
    'daily settings separate on-device discovery, artist consent and paid AI',
    (tester) async {
      final catalog = _Catalog();
      final frame = await show(
        tester,
        const Size(980, 740),
        catalog: catalog,
        brightness: Brightness.dark,
      );
      expect(c.showingMemoryMix, isTrue);
      expect(catalog.searches, isEmpty);
      expect(find.textContaining('0 tokens'), findsWidgets);
      await _tap(tester, _key('growth'));
      expect(
        tester.widget<SwitchListTile>(_key('memory-platforms')).value,
        isTrue,
      );
      expect(_key('memory-artist-search'), findsNothing);
      await c.memory.setEnabled(true);
      await c.journal.edit(null, const TasteNote('甲歌手', locked: true));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(_key('memory-artist-search')).value,
        isFalse,
      );
      expect(catalog.searches, isEmpty);
      await captureReviewFrame(tester, frame, 'sense-memory-mix-settings');
      await generate(tester, _key('memory-artist-search'));
      expect(catalog.searches, ['甲歌手']);
      expect(c.dailyEnabled, isFalse);
      expect(c.budget.calls, 0);
      await _tap(tester, find.text('完成').last);
      await generate(tester, _key('generate'));
      expect(c.showingMemoryMix, isTrue);
      expect(catalog.searches, ['甲歌手', '甲歌手']);
      await _tap(tester, _key('growth'));
      await generate(tester, _key('memory-platforms'));
      expect(catalog.searches, ['甲歌手', '甲歌手']);
      expect(_key('memory-artist-search'), findsNothing);
      expect(c.daily.memorySearch, isFalse);
      expect(c.results.every((r) => r.id.startsWith('local:')), isTrue);
      expect(c.showingMemoryMix, isTrue);
    },
    skip: !hasDesktopWorkspace,
  );

  testWidgets(
    'growth shows five signals and daily size without AI or a ready profile',
    (tester) async {
      await show(tester, const Size(320, 640));
      await _tap(tester, _key('growth'));
      expect(find.text('活跃天数'), findsNothing);
      await _tap(tester, find.textContaining('每日 AI 推荐准备度 ·'));
      expect(find.text('活跃天数'), findsOneWidget);
      expect(find.text('有效收听（小时）'), findsOneWidget);
      await _tap(tester, find.text('20 首'));
      expect(c.daily.count, 20);
      expect(c.dailyEnabled, isFalse);
      expect(c.budget.calls, 0);
      await _tap(tester, find.text('完成'));
    },
  );

  testWidgets(
    'single overlay question above music memory, custom answer and pause in memory settings',
    (tester) async {
      await show(tester, const Size(1000, 680), overlay: true);
      await c.memory.setEnabled(true);
      await c.configureInteractions(LearningFrequency.quiet);
      c.askNow();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('稍后'));
      await _tap(tester, _key('memory-entry'));
      await _tap(tester, find.text('继续回答'));
      expect(find.text('自己说说'), findsOneWidget);
      await _tap(tester, find.text('自己说说'));
      await tester.enterText(find.byType(TextFormField).last, '下雨时想一个人散步');
      await tester.pumpAndSettle();
      expect(find.textContaining('只作备注'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).last, '最近少听摇滚');
      await _tap(tester, find.text('7 天'));
      expect(find.text('少推荐 摇滚 · 7 天'), findsOneWidget);
      expect(c.interactions.current, isEmpty);
      await _tap(tester, find.text('保存'));
      expect(c.interactions.current.first.less, isTrue);
      expect(c.interactions.current.first.scope, LearningScope.week);
      expect(find.textContaining('还没有歌手或风格偏好'), findsNothing);
      expect(find.text('7 天 · 少推荐 摇滚'), findsOneWidget);

      await _tap(tester, find.textContaining('提问频率 ·'));
      await _tap(tester, find.text('更常问'));
      expect(c.interactions.frequency, LearningFrequency.deep);
      await _tap(tester, find.text('现在问我'));
      await _tap(tester, find.text('暂停互动'));
      expect(c.interactions.paused, isTrue);
    },
  );

  testWidgets('portrait update time uses minutes, hours and then local date', (
    tester,
  ) async {
    await show(tester, const Size(640, 460));
    final now = DateTime.now();
    Future<void> stamp(DateTime? date, String expected) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(body: PortraitUpdateTime(date)),
        ),
      );
      expect(find.text(expected), findsOneWidget);
    }

    await stamp(null, '上次更新时间未知');
    await stamp(now, '刚刚更新');
    await stamp(now.subtract(const Duration(minutes: 17)), '17 分钟前更新');
    await stamp(now.subtract(const Duration(hours: 3)), '3 小时前更新');
    final old = now.subtract(const Duration(hours: 24));
    await stamp(
      old,
      '更新于 ${old.toIso8601String().substring(0, 16).replaceFirst("T", " ")}',
    );
  });

  testWidgets(
    'one tap answers the question, shows the actual scope and supports undo',
    (tester) async {
      await show(tester, const Size(460, 620));
      await c.memory.setEnabled(true);
      await c.configureInteractions(LearningFrequency.deep);
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(
            body: Stack(
              fit: StackFit.expand,
              children: [
                SenseLearningPulse(c),
                const ColoredBox(color: Colors.white),
              ],
            ),
            bottomNavigationBar: const SizedBox(height: 80),
          ),
        ),
      );
      await store.toggleFavorite(store.allTracks.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final card = find.byType(LearningCard);
      final fade = find
          .ancestor(of: card, matching: find.byType(FadeTransition))
          .first;
      expect(
        tester.widget<FadeTransition>(fade).opacity.value,
        inExclusiveRange(0, 1),
      );
      await tester.pumpAndSettle();
      expect(find.text('仅这首 · 长期'), findsOneWidget);
      await tester.tap(find.text('只喜欢这首'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(card, findsOneWidget);
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(c.pendingQuestion, isNull);
      expect(c.interactions.current.single.onlySong, isTrue);
      expect(find.textContaining('只记这首'), findsOneWidget);
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(c.interactions.current, isEmpty);
      await deck.open([store.allTracks[1]], 0);
      c.askNow();
      await tester.pumpAndSettle();
      // An unplayed track may not be used for a comparison.
      expect(find.text('A'), findsNothing);
      await tester.tap(find.text('说不准'));
      await tester.pumpAndSettle();
      expect(c.interactions.current, isEmpty);
    },
  );

  testWidgets(
    'a question leaves desktop track names and playback actions accessible',
    (tester) async {
      final frame = await show(tester, const Size(1050, 730), overlay: true);
      await c.memory.setEnabled(true);
      await c.configureInteractions(LearningFrequency.deep);
      await store.toggleFavorite(store.allTracks.first);
      await tester.pumpAndSettle();
      final card = tester.getRect(find.byType(LearningCard));
      expect(card.left, greaterThan(450));
      expect(card.right, lessThan(920));
      expect(find.text('说不准'), findsOneWidget);
      await captureReviewFrame(tester, frame, 'sense-learning-card');
      expect(find.text('还没听过其他的'), findsNothing);
      await _tap(tester, find.text('只喜欢这首'));
      final votes = c.interactions.current.single.votes;
      await _tap(tester, _key('memory-entry'));
      final answer = find
          .ancestor(of: find.text('只喜欢这首'), matching: find.byType(ListTile))
          .first;
      await _tap(
        tester,
        find.descendant(
          of: answer,
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await _tap(tester, find.text('纠正'));
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).last)
            .initialValue,
        '只喜欢这首',
      );
      await _tap(tester, find.text('7 天'));
      await _tap(tester, find.text('保存'));
      expect(c.interactions.current.single.scope, LearningScope.week);
      expect(c.interactions.current.single.onlySong, isTrue);
      expect(c.interactions.current.single.votes, votes);
    },
  );

  testWidgets(
    'memory confirmation floats centered above transport and undo works',
    (tester) async {
      await show(tester, const Size(1500, 800));
      await c.memory.setEnabled(true);
      await c.configureInteractions(LearningFrequency.deep);
      const bar = Key('transport');
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(
            body: SenseLearningPulse(c),
            bottomNavigationBar: const SizedBox(key: bar, height: 84),
          ),
        ),
      );
      c.askNow();
      await tester.pumpAndSettle();
      await tester.tap(find.text('轻松欢快'));
      await tester.pumpAndSettle();
      final surface = find
          .descendant(
            of: find.byType(SnackBar),
            matching: find.byType(Material),
          )
          .first;
      final rect = tester.getRect(surface);
      expect(rect.width, lessThanOrEqualTo(320));
      expect(rect.center.dx, 750);
      expect(
        tester.getTopLeft(find.byKey(bar)).dy - rect.bottom,
        greaterThanOrEqualTo(10),
      );
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(c.interactions.current, isEmpty);
    },
  );

  testWidgets(
    'interactive player prompts defer and resume without focus at narrow width',
    (tester) async {
      await show(tester, const Size(320, 640));
      await c.memory.setEnabled(true);
      await c.configureInteractions(LearningFrequency.deep);
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(
            body: SizedBox(width: 280, child: SenseLearningPulse(c)),
          ),
        ),
      );
      c.askNow();
      await tester.pumpAndSettle();
      expect(find.text('自己说说'), findsOneWidget);
      await tester.pump(const Duration(seconds: 19));
      await tester.pumpAndSettle();
      expect(find.text('自己说说'), findsNothing);
      expect(c.questionDeferred, isTrue);
      c.resumeQuestion();
      await tester.pumpAndSettle();
      await tester.tap(find.text('轻松欢快'));
      await tester.pumpAndSettle();
      expect(c.interactions.current.first.tag, '轻快');
      expect(c.pendingQuestion, isNull);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('撤销'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(c.interactions.current.first.tag, '轻快');
    },
  );

  testWidgets(
    'player insight appears briefly and clears without blocking taps',
    (tester) async {
      await show(tester, const Size(640, 460));
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(body: SenseLearningPulse(c)),
        ),
      );
      c.pulse.value = (
        artist: '南岸乐队',
        plays: 3,
        tracks: 2,
        previous: 0,
        last: DateTime.now(),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('共 3 次'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.textContaining('共 3 次'), findsNothing);
    },
  );

  testWidgets(
    'only the listener can confirm an artist from ambiguous daily summaries',
    (tester) async {
      await show(tester, const Size(1000, 680));
      await c.memory.setEnabled(true);
      await c.memory.setPlatformLearning(true);
      await tester.pumpAndSettle();
      final now = DateTime.now();
      await c.journal.refresh(
        [],
        [],
        [],
        now: now,
        totals: {
          for (var i = 1; i <= 3; i++)
            (
              DateTime(
                now.year,
                now.month,
                now.day - i,
              ).toIso8601String().substring(0, 10),
              '蓝岸',
              '通勤',
              'chosen',
            ): 1,
        },
      );
      await _tap(tester, _key('memory-entry'));
      expect(c.journal.entries, isEmpty);
      expect(find.text('近 90 天 · 点播记录（3 天）'), findsOneWidget);
      expect(find.textContaining('还不确定你是否也喜欢蓝岸的其他歌'), findsOneWidget);
      await _tap(tester, _key('confirm-artist'));
      expect(c.journal.entries.single.value, '蓝岸');
      expect(c.journal.entries.single.locked, isTrue);
      expect(_key('confirm-artist'), findsNothing);
      expect(c.budget.used, 0);
      await _tap(tester, find.text('完成'));
    },
    skip: !hasDesktopWorkspace,
  );

  for (final language in [AppLanguage.chinese, AppLanguage.english]) {
    testWidgets(
      'open memory distinguishes saves from plays and responds to removal · $language',
      (tester) async {
        final zh = language == AppLanguage.chinese;
        await show(tester, const Size(920, 610), language: language);
        await c.memory.setEnabled(true);
        final song = store.allTracks.first;
        await store.toggleFavorite(song);
        await store.createPlaylist('Autumn');
        final id = store.playlists.single.id;
        await store.addToPlaylist(id, song);
        await tester.pumpAndSettle();
        await _tap(tester, _key('memory-entry'));
        for (final entry in ['daily', 'inspector', 'settings', 'files']) {
          expect(_key('memory-$entry').hitTestable(), findsOneWidget);
        }
        final both = find.textContaining(
          zh ? '收藏、加入歌单记录（1 天）' : 'Favorites, Playlist adds on 1 day',
        );
        expect(both, findsOneWidget);
        expect(c.memory.week.localPicks, 0);
        await store.deletePlaylist(id);
        await tester.pumpAndSettle();
        expect(both, findsNothing);
        final saved = find.textContaining(
          zh ? '收藏记录（1 天）' : 'Favorites on 1 day',
        );
        expect(saved, findsOneWidget);
        await store.toggleFavorite(song);
        await tester.pumpAndSettle();
        expect(saved, findsNothing);
        expect(c.journal.observing, isNull);
        expect(tester.takeException(), isNull);
      },
      skip: !hasDesktopWorkspace,
    );
  }

  testWidgets(
    'long profile and preferences scroll separately with a fixed header',
    (tester) async {
      final frame = await show(
        tester,
        const Size(1000, 680),
        brightness: Brightness.dark,
      );
      await c.memory.setEnabled(true);
      await store.toggleFavorite(store.allTracks.first);
      await c.journal.confirm([
        for (var i = 0; i < 24; i++) TasteNote('歌手 ${i + 1}', locked: true),
      ], portrait: '你喜欢旋律清晰、情绪细腻的歌，也会在晚间选择轻快的爵士乐。' * 18);
      await tester.pumpAndSettle();
      await _tap(tester, _key('memory-entry'));
      final list = find.byKey(const PageStorageKey('memory-preferences'));
      final overview = find.byKey(const PageStorageKey('memory-overview'));
      expect(
        tester.getRect(overview).right,
        lessThan(tester.getRect(list).left),
      );
      final input = tester.getTopLeft(_key('preference-input'));
      expect(find.text('近 90 天 · 收藏记录（1 天）'), findsOneWidget);
      expect(find.textContaining('点播记录'), findsNothing);
      await captureReviewFrame(tester, frame, 'sense-full-hub');
      expect(find.text('刚刚更新'), findsOneWidget);
      await _tap(tester, find.text('展开全文'));
      expect(find.text('收起'), findsOneWidget);
      await tester.drag(list, const Offset(0, -1200));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(_key('preference-input')), input);
      expect(find.text('多听 · 歌手 24'), findsOneWidget);
      expect(find.text('音乐画像').hitTestable(), findsOneWidget);
      await _tap(tester, find.text('完成'));
    },
  );

  testWidgets(
    'daily waits for an in-flight account restore before spending tokens',
    (tester) async {
      final restore = Completer<String>();
      String? secret;
      var requests = 0;
      final ai = AiConnections(
        root: temp,
        nativeCall: (method, args) async {
          if (method == 'aiSecretWrite') secret = args['value'] as String;
          if (method == 'aiSecretRead') return secret;
          return null;
        },
        transport: (_) async {
          requests++;
          return AiReply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': '{"order":[0],"more":[["潮汐","甲歌手","轻快"]]}',
                  },
                },
              ],
              'usage': {'total_tokens': 235},
            }),
          );
        },
      );
      addTearDown(ai.dispose);
      await tester.runAsync(
        () => ai.save(AiProvider.deepseek, apiKey: 'fixture-key'),
      );
      final catalog = _Catalog();
      await show(
        tester,
        const Size(1040, 740),
        catalog: catalog,
        ai: ai,
        restore: restore.future,
      );
      await waitForRanking(tester);
      await accounts.setEnabled(AccountPlatform.qq, false);
      await accounts.setEnabled(AccountPlatform.qq, true);
      expect(c.connected, isFalse);
      await c.memory.setEnabled(true);
      await c.journal.confirm([], portrait: '喜欢轻快的电子乐');
      await c.configureDaily(true, 10, searchMissing: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(c.selectionProgress?.status, '正在恢复音乐平台连接');
      expect(requests, 0);
      expect(c.daily.attempt, isEmpty);
      restore.complete('fixture');
      await tester.pump();
      await tester.pump();
      await waitForRanking(tester);
      await tester.pumpAndSettle();
      expect(c.connected, isTrue);
      expect(requests, 1);
      expect(catalog.searches, ['甲歌手 潮汐']);
      expect(find.textContaining('平台 1 首'), findsOneWidget);
    },
    skip: !hasDesktopWorkspace,
  );

  for (final empty in [false, true]) {
    testWidgets(
      'daily reports a missing feed and searches only after consent (empty=$empty)',
      (tester) async {
        String? secret;
        var requests = 0;
        final ai = AiConnections(
          root: temp,
          nativeCall: (method, args) async {
            if (method == 'aiSecretWrite') secret = args['value'] as String;
            if (method == 'aiSecretRead') return secret;
            return null;
          },
          transport: (_) async {
            requests++;
            return AiReply(
              200,
              jsonEncode({
                'choices': [
                  {
                    'message': {
                      'content':
                          '{"order":[1,0],"more":[["潮汐","甲歌手","明亮的合成器"]]}',
                    },
                  },
                ],
                'usage': {'total_tokens': 235},
              }),
            );
          },
        );
        addTearDown(ai.dispose);
        await tester.runAsync(
          () => ai.save(AiProvider.deepseek, apiKey: 'fixture-key'),
        );
        final catalog = _Catalog();
        final library = _Library();
        if (empty) library.songs.clear();
        final frame = await show(
          tester,
          const Size(1040, 740),
          catalog: catalog,
          ai: ai,
          library: library,
        );
        await c.memory.setEnabled(true);
        await c.journal.confirm([], portrait: '喜欢轻快的电子乐');
        await c.configureDaily(true, 10);
        await tester.pump();
        await tester.pump();
        await waitForRanking(tester);
        await tester.pumpAndSettle();
        expect(requests, empty ? 0 : 1);
        expect(catalog.searches, isEmpty);
        if (!empty) {
          expect(_key('platform-gap'), findsOneWidget);
          await captureReviewFrame(tester, frame, 'sense-daily-gap');
          await _tap(tester, _key('mix-details'));
          expect(find.text('今日歌单来源').hitTestable(), findsOneWidget);
          await captureReviewFrame(tester, frame, 'sense-daily-details');
          await _tap(tester, find.byTooltip('关闭').last);
        } else {
          expect(c.dailyFailed, isTrue);
          expect(c.results, isEmpty);
          await captureReviewFrame(tester, frame, 'sense-daily-empty');
        }
        await _tap(tester, _key('platform-retry'));
        expect(catalog.searches, isEmpty);
        await tester.tap(find.text('开启并刷新'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 360));
        await waitForRanking(tester);
        await tester.pumpAndSettle();
        expect(catalog.searches, ['甲歌手 潮汐']);
        expect(requests, empty ? 1 : 2);
        expect(_key('platform-gap'), findsNothing);
        expect(find.textContaining('平台 1 首'), findsOneWidget);
        await captureReviewFrame(
          tester,
          frame,
          'sense-daily-supplement-$empty',
        );
      },
      skip: !hasDesktopWorkspace,
    );
  }

  testWidgets('daily failure offers a retry and then shows the AI mix', (
    tester,
  ) async {
    var requests = 0;
    String? secret;
    final ai = AiConnections(
      root: temp,
      nativeCall: (method, args) async {
        if (method == 'aiSecretWrite') secret = args['value'] as String;
        if (method == 'aiSecretRead') return secret;
        return null;
      },
      transport: (_) async {
        requests++;
        return AiReply(
          200,
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': requests == 1 ? '{}' : '{"order":[1,0]}',
                },
              },
            ],
            'usage': {'total_tokens': 125},
          }),
        );
      },
    );
    addTearDown(ai.dispose);
    await tester.runAsync(
      () => ai.save(AiProvider.deepseek, apiKey: 'fixture-key'),
    );
    final frame = await show(tester, const Size(1000, 700), ai: ai);
    await c.memory.setEnabled(true);
    await c.journal.confirm([], portrait: '喜欢爵士乐');
    await c.configureDaily(true, 10);
    c.daily.personalized =
        false; // Simulate an existing anonymous authorization.
    await tester.pumpAndSettle();
    expect(requests, 0);
    expect(find.text('每日 AI 推荐现在会结合音乐记忆'), findsOneWidget);
    await tester.tap(find.text('允许自动生成'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await waitForRanking(tester);
    await tester.pumpAndSettle();
    expect(c.daily.personalized, isTrue);
    expect(find.textContaining('歌单格式'), findsOneWidget, reason: c.notice);
    expect(requests, 1);
    await captureReviewFrame(tester, frame, 'sense-daily-retry');
    await generate(tester, _key('daily-retry'));
    expect(requests, 2);
    expect(c.showingDaily, isTrue, reason: c.notice);
    expect(_key('daily-retry'), findsNothing);
    expect(find.textContaining('125 tokens').hitTestable(), findsOneWidget);
    expect(find.byTooltip(RegExp('125 tokens')), findsOneWidget);
    expect(find.textContaining('已结合音乐记忆').hitTestable(), findsOneWidget);
    expect(find.byTooltip(RegExp('已结合音乐记忆')), findsOneWidget);
    await _tap(tester, _key('growth'));
    expect(_key('daily-memory'), findsNothing);
    expect(tester.widget<SwitchListTile>(_key('daily-switch')).value, isTrue);
    await tester.tap(_key('daily-switch'));
    await tester.pump();
    await tester.pump();
    await waitForRanking(tester);
    await tester.pumpAndSettle();
    expect(c.dailyEnabled, isFalse);
    expect(c.showingMemoryMix, isTrue);
    expect(requests, 2);
    await _tap(tester, _key('daily-switch'));
    await tester.tap(find.text('允许自动生成'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await waitForRanking(tester);
    await tester.pumpAndSettle();
    expect(c.daily.personalized, isTrue);
    expect(c.showingDaily, isTrue);
    expect(requests, 3);
    await _tap(tester, _inDialog(find.text('完成')));
    await _tap(tester, _key('more'));
    await generate(tester, find.text('刷新今日推荐'));
    expect(requests, 4);
    expect(c.showingDaily, isTrue, reason: c.notice);
  }, skip: !hasDesktopWorkspace);

  for (final (language, brightness, size) in [
    (AppLanguage.chinese, Brightness.dark, const Size(1000, 650)),
    (AppLanguage.english, Brightness.light, const Size(1440, 900)),
  ]) {
    testWidgets(
      'macOS and Windows share the desktop controls and layout at $size',
      (tester) async {
        await show(tester, size, language: language, brightness: brightness);
        await deck.open(_Library().songs, 0);
        await tester.pumpAndSettle();
        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        final previous = debugDefaultTargetPlatformOverride;
        Future<List<Rect>> positions(TargetPlatform platform) async {
          debugDefaultTargetPlatformOverride = platform;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(platform),
              theme: musicTheme(brightness, ThemeAccent.sky),
              builder: app.builder,
              home: app.home,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final controls = [
            _key('request'),
            _key('generate'),
            _key('memory-entry'),
            _key('similar'),
            find.byKey(ValueKey(c.results[0].id)),
            find.byKey(ValueKey(c.results[2].id)),
          ];
          for (final control in controls) {
            expect(
              control.hitTestable(),
              findsOneWidget,
              reason: platform.name,
            );
          }
          return controls.map(tester.getRect).toList();
        }

        try {
          final mac = await positions(TargetPlatform.macOS);
          expect(await positions(TargetPlatform.windows), mac);
        } finally {
          debugDefaultTargetPlatformOverride = previous;
        }
      },
      skip: !hasDesktopWorkspace,
    );
  }

  testWidgets('desktop Sense uses the available width when resizing', (
    tester,
  ) async {
    final frame = await show(
      tester,
      const Size(1440, 900),
      brightness: Brightness.dark,
      accent: ThemeAccent.citrus,
    );
    await deck.open(_Library().songs, 0);
    for (final width in [1440, 1920, 980, 740]) {
      tester.view.physicalSize = Size(width.toDouble(), 900);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(find.byType(SensePage));
      final request = tester.getRect(_key('composer'));
      expect(
        tester.getSize(_key('request')).width,
        greaterThan(bounds.width - 200),
      );
      final song = tester.getRect(find.byKey(ValueKey(c.results.first.id)));
      if (width == 1440) {
        await captureReviewFrame(tester, frame, 'sense-mac-wide');
      }
      expect(request.left - bounds.left, inInclusiveRange(0, 1));
      expect(bounds.right - request.right, inInclusiveRange(0, 1));
      expect(song.width, greaterThanOrEqualTo(bounds.width - 2));
      expect(tester.takeException(), isNull);
    }
  }, skip: !hasDesktopWorkspace);

  for (final language in AppLanguage.values) {
    testWidgets(
      'mixed desktop reasons keep specific evidence and open full details (${language.name})',
      (tester) async {
        final frame = await show(
          tester,
          const Size(1200, 900),
          language: language,
        );
        final done = language.text('完成', 'Done');
        final specific = language.text(
          '你收藏过 TA 的《夜航》',
          'You saved Night Flight by this artist',
        );
        final other = language.text(
          '你最近听过 TA 的《初夏》',
          'You recently played Early Summer by this artist',
        );
        final aiPick = language.text(
          'AI 为你选了这首，换换口味',
          'AI pick · Try something different',
        );
        final short = language.text('AI 选中', 'AI pick');
        final local = language.text('本机补选，换换口味', 'Added on device for variety');
        final reasons = [
          specific,
          specific,
          aiPick,
          aiPick,
          local,
          local,
          other,
        ];
        final songs = [
          ..._Library().songs,
          for (final name in ['山风', '树影'])
            LibraryTrack(
              path: '/offline/$name.flac',
              title: name,
              artist: '南岸乐队',
              album: 'Summer',
              durationMs: 190000,
            ),
        ];
        c.results = [
          for (final (i, reason) in reasons.indexed)
            (id: songs[i].path, row: LocalMusicRow(songs[i]), reason: reason),
        ];
        tester.view.physicalSize = const Size(1440, 900);
        await tester.pumpAndSettle();
        expect(_key('shared-reason'), findsNothing);
        expect(find.text(specific), findsNWidgets(2));
        expect(find.text(other), findsOneWidget);
        expect(find.text(aiPick), findsOneWidget);
        expect(find.text(short), findsOneWidget);
        expect(find.text(local), findsOneWidget);
        expect(
          find.text(language.text('本机补选', 'On-device pick')),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Tooltip &&
                w.message ==
                    '$aiPick\n${language.text('查看推荐理由，调整偏好', 'Why this song? Adjust preferences')}',
          ),
          findsNWidgets(2),
        );
        final button = _key('why-${c.results[3].id}');
        expect(tester.getSemantics(button).label, contains(aiPick));
        await captureReviewFrame(
          tester,
          frame,
          'sense-mixed-reasons-${language.name}',
        );
        Focus.of(tester.element(find.text(short))).requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(_inDialog(find.text(aiPick)), findsOneWidget);
        expect(
          _inDialog(
            find.textContaining(language.text('没有注明', 'without citing')),
          ),
          findsOneWidget,
        );
        expect(_inDialog(find.textContaining(songs[3].title)), findsOneWidget);
        await _tap(tester, _inDialog(find.text(done)));
        for (final width in [740.0, 620.0]) {
          tester.view.physicalSize = Size(width, 900);
          await tester.pumpAndSettle();
          await _tap(tester, _key('why-${c.results[5].id}'));
          expect(_inDialog(find.text(local)), findsOneWidget);
          expect(
            _inDialog(
              find.textContaining(language.text('按本机排序', 'on-device ranking')),
            ),
            findsOneWidget,
          );
          await _tap(tester, _inDialog(find.text(done)));
        }
        expect(deck.tracks, isEmpty);
      },
      skip: !hasDesktopWorkspace,
    );
  }

  testWidgets('desktop mix exposes playback and songs above the fold', (
    tester,
  ) async {
    final frame = await show(
      tester,
      const Size(1000, 650),
      brightness: Brightness.dark,
      accent: ThemeAccent.citrus,
    );
    await deck.open(_Library().songs, 0);
    await tester.pumpAndSettle();
    expect(_key('similar').hitTestable(), findsOneWidget);
    expect(_key('memory-entry').hitTestable(), findsOneWidget);
    expect(find.text('播放全部').hitTestable(), findsOneWidget);
    await captureReviewFrame(tester, frame, 'sense-desktop-mix');
    expect(_key('shared-reason').hitTestable(), findsOneWidget);
    expect(find.text(c.results.first.reason), findsOneWidget);
    expect(find.text('推荐理由'), findsNothing);
    await _tap(tester, _key('why-${c.results.first.id}'));
    expect(find.text('这次不听这首'), findsOneWidget);
    await _tap(tester, find.text('完成'));
    expect(find.byKey(ValueKey(c.results[2].id)).hitTestable(), findsOneWidget);
    await _tap(tester, _key('memory-entry'));
    await _tap(tester, _key('memory-daily'));
    expect(find.text('音乐记忆与每日推荐'), findsOneWidget);
  }, skip: !hasDesktopWorkspace);

  testWidgets(
    'memory input previews a preference and reasons change the next mix',
    (tester) async {
      final frame = await show(
        tester,
        const Size(1100, 740),
        brightness: Brightness.dark,
      );
      await _tap(tester, _key('memory-entry'));
      await tester.enterText(_key('preference-input'), '不喜欢说唱');
      await _tap(tester, find.byTooltip('添加偏好'));
      expect(find.text('嘻哈'), findsWidgets);
      expect(find.textContaining('只减少推荐'), findsOneWidget);
      await _tap(tester, find.text('取消').last);
      await tester.enterText(_key('preference-input'), '多听南岸乐队');
      await _tap(tester, find.byTooltip('添加偏好'));
      expect(c.journal.entries, isEmpty);
      await _tap(tester, find.text('保存并锁定'));
      expect(c.journal.entries.single.value, '南岸乐队');
      await captureReviewFrame(tester, frame, 'sense-learning-hub');
      await _tap(tester, find.text('完成'));
      await generate(tester, _key('generate'));
      expect(find.textContaining('首匹配你的音乐偏好').hitTestable(), findsOneWidget);
      expect(find.byTooltip(RegExp('首匹配你的音乐偏好')), findsOneWidget);
      await captureReviewFrame(tester, frame, 'sense-learning-home');
      final id = c.results.first.id;
      await _tap(tester, _key('why-$id'));
      expect(deck.tracks, isEmpty);
      await _tap(tester, find.text('少推荐 南岸乐队'));
      expect(c.journal.entries.single.less, isTrue);
      expect(deck.tracks, isEmpty);
      await tester.pump(const Duration(seconds: 6));
    },
  );

  testWidgets(
    'Mac failed AI mix offers explicit catalog search without another model call',
    (tester) async {
      var calls = 0;
      String? secret;
      final ai = AiConnections(
        root: temp,
        nativeCall: (method, args) async {
          if (method == 'aiSecretWrite') secret = args['value'] as String;
          if (method == 'aiSecretRead') return secret;
          return null;
        },
        transport: (_) async {
          calls++;
          throw AiException.outputLimit;
        },
      );
      addTearDown(ai.dispose);
      await tester.runAsync(
        () => ai.save(AiProvider.deepseek, apiKey: 'fixture-key'),
      );
      final catalog = _Catalog();
      await show(tester, const Size(1100, 740), ai: ai, catalog: catalog);
      await tester.enterText(_key('request'), '想听一些旋律说唱');
      await tester.pump();
      await _tap(tester, _key('generate'));
      await generate(tester, _inDialog(find.text('允许并选歌')));
      expect(calls, 1);
      expect(catalog.searches, isEmpty);
      expect(find.textContaining('达到输出上限'), findsOneWidget);
      expect(find.textContaining('试试联网找歌'), findsNothing);
      expect(find.textContaining('0 首'), findsNothing);
      await generate(tester, _key('search-without-ai'), confirm: '始终允许搜索');
      expect(catalog.searches, ['旋律说唱']);
      expect(calls, 1);
    },
    skip: !hasDesktopWorkspace,
  );

  testWidgets(
    'quick mix shows its current step and clears it on cancellation',
    (tester) async {
      final pending = Completer<AiReply>();
      String? secret;
      final ai = AiConnections(
        root: temp,
        nativeCall: (method, args) async {
          if (method == 'aiSecretWrite') secret = args['value'] as String;
          if (method == 'aiSecretRead') return secret;
          return null;
        },
        transport: (_) => pending.future,
      );
      addTearDown(ai.dispose);
      await tester.runAsync(
        () => ai.save(AiProvider.deepseek, apiKey: 'fixture-test'),
      );
      await show(tester, const Size(360, 600), ai: ai);
      final old = c.results;
      var finished = false;
      final operation = c
          .generate(
            template: const SenseIntent(mode: SenseMode.discover),
            mixTarget: senseTarget(ai),
          )
          .whenComplete(() => finished = true);
      for (
        var i = 0;
        i < 150 && c.selectionProgress?.status != 'AI 编排歌单';
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('AI 编排歌单'), findsWidgets);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(c.results, same(old));
      c.cancel();
      pending.complete(const AiReply(503));
      await tester.pumpAndSettle();
      expect(find.textContaining('AI 编排歌单'), findsNothing);
      expect(c.selectionProgress, isNull);
      for (var i = 0; i < 100 && !finished; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(finished, isTrue);
      await operation;
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mac live song drafts stay separate from playback and stop immediately',
    (tester) async {
      final pending = Completer<AiReply>();
      String? secret;
      final ai = AiConnections(
        root: temp,
        nativeCall: (method, args) async {
          if (method == 'aiSecretWrite') secret = args['value'] as String;
          if (method == 'aiSecretRead') return secret;
          return null;
        },
        transport: (_) => pending.future,
      );
      addTearDown(ai.dispose);
      await tester.runAsync(
        () => ai.save(AiProvider.deepseek, apiKey: 'fixture-test'),
      );
      final frame = await show(
        tester,
        const Size(1100, 740),
        ai: ai,
        brightness: Brightness.dark,
        accent: ThemeAccent.citrus,
      );
      await c.budget.setLimit(SenseBudget.unlimited);
      final old = c.results;
      var settled = false;
      final task = c
          .generate(text: '想听一些中文旋律说唱', useAi: true, mixTarget: senseTarget(ai))
          .whenComplete(() => settled = true);
      await tester.pump();
      final activity = c.activity!;
      expect(find.byType(LinearProgressIndicator), findsNothing);
      activity.preview('{"songs":[["星球');
      await tester.pump();
      expect(find.text('星球'), findsOneWidget);
      activity.preview('坠落","艾热","副歌的旋律');
      await tester.pump();
      expect(activity.candidates.length, 1);
      expect(find.textContaining('副歌的旋律', findRichText: true), findsOneWidget);
      activity.preview('和说唱交替"],["目不转睛","王以太","轻快的节奏配上旋律化的说唱"]]}');
      activity.step('正在搜索平台曲库', '网易云音乐 · 王以太 目不转睛   本轮命中 1/2');
      await tester.pump();
      expect(activity.candidates.length, 2);
      expect(activity.candidates.values.first, '副歌的旋律和说唱交替');
      expect(find.textContaining('本轮命中 1/2'), findsOneWidget);
      expect(find.text('AI 候选 2 首 · 已匹配 0 首'), findsOneWidget);
      expect(c.results, same(old));
      expect(find.text('播放全部'), findsNothing);
      expect(find.byKey(const ValueKey('sense-check-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('sense-check-1')), findsNothing);
      await tester.pump(const Duration(milliseconds: 145));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('sense-check-1')), findsOneWidget);
      for (var i = 0; i < activity.steps.length; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await captureReviewFrame(tester, frame, 'sense-live');
      for (var i = 3; i <= 18; i++) {
        activity.candidates['歌曲 $i · 歌手'] = '推荐理由';
      }
      activity.matchedCount = 15;
      activity.step('正在补选，还差 3 首');
      await tester.pump();
      expect(find.text('AI 候选 18 首 · 已匹配 15 首'), findsOneWidget);
      for (final credit in activity.candidates.keys) {
        expect(find.byKey(ValueKey(credit)), findsOneWidget);
      }
      tester.view.physicalSize = const Size(360, 550);
      await tester.pump();
      await tester.tap(find.byTooltip('取消生成'));
      pending.complete(const AiReply(500));
      await tester.pumpAndSettle();
      for (var i = 0; i < 100 && !settled; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(settled, isTrue);
      await task;
      expect(c.activity, isNull);
      expect(c.results, same(old));
      expect(tester.takeException(), isNull);
    },
    skip: !hasDesktopWorkspace,
  );

  testWidgets(
    'manual AI defaults on before learning and sends only on submit',
    (tester) async {
      String? secret;
      var requests = 0;
      AiConnections create() => AiConnections(
        root: temp,
        nativeCall: (method, args) async {
          if (method == 'aiSecretWrite') secret = args['value'] as String;
          if (method == 'aiSecretRead') return secret;
          return null;
        },
        transport: (_) async {
          requests++;
          return const AiReply(
            200,
            '{"choices":[{"message":{"content":"{}"}}],"usage":{"total_tokens":123}}',
          );
        },
      );
      final saved = create();
      await tester.runAsync(
        () => saved.save(AiProvider.deepseek, apiKey: 'fixture-key'),
      );
      saved.dispose();
      final ai = create();
      addTearDown(ai.dispose);
      await tester.runAsync(ai.load);
      expect(ai.state(ai.selected).model, isEmpty);
      await show(tester, const Size(1100, 740), ai: ai);
      await _tap(tester, _key('memory-entry'));
      await _tap(tester, _key('memory-settings'));
      await _tap(tester, find.text('不限制').last);
      await _tap(tester, find.text('完成').last);
      expect(find.text('AI 选歌'), findsNothing);
      expect(find.byTooltip(RegExp('AI 选歌')), findsOneWidget);
      await _tap(tester, find.text('完成'));
      if (hasDesktopWorkspace) {
        await generate(tester, _key('generate'));
        expect(c.showingMemoryMix, isTrue);
        expect(find.byType(AlertDialog), findsNothing);
        expect(requests, 0);
      }
      await tester.enterText(_key('request'), '想听爵士');
      await tester.pump();
      expect(
        find.byTooltip(RegExp(hasDesktopWorkspace ? 'AI 选歌' : 'AI 理解')),
        findsOneWidget,
      );
      expect(requests, 0);
      if (hasDesktopWorkspace) {
        await tester.tap(_key('generate'));
        for (
          var i = 0;
          i < 80 && find.byType(AlertDialog).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(ai.state(ai.selected).model, isNotEmpty);
        expect(requests, 0);
        final panel = find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Material),
            )
            .first;
        expect(tester.getSize(panel).width, lessThanOrEqualTo(500));
        expect(find.textContaining('（）'), findsNothing);
        await generate(tester, _inDialog(find.text('允许并选歌')));
        expect(c.activity!.failed, isFalse);
        await _tap(tester, _key('progress'));
        expect(find.text('整理音乐记忆'), findsOneWidget);
        await _tap(tester, _key('progress'));
      } else {
        await generate(tester, _key('generate'));
      }
      expect(requests, 1);
      expect(c.budget.used, 123);
      await tester.enterText(_key('request'), '');
      await tester.pumpAndSettle();
      await _tap(tester, _key('discover'));
      expect(requests, 1);
      await _tap(tester, _inDialog(find.text('取消')));
      expect(requests, 1);
      await _tap(tester, _key('discover'));
      await generate(tester, _inDialog(find.text('允许并选歌')));
      expect(requests, 2);
      expect(c.previewRun!.fallback, isTrue);
      expect(find.textContaining('本地推荐 · 本次 123 tokens'), findsNothing);
      expect(
        find.textContaining('本次 AI 用量 123 tokens').hitTestable(),
        findsOneWidget,
      );
      expect(find.byTooltip(RegExp('本次 AI 用量 123 tokens')), findsOneWidget);
      await generate(tester, _key('discover'));
      expect(requests, 3);
      await c.budget.setLimit(0);
      await tester.pumpAndSettle();
      expect(find.text('AI 理解'), findsNothing);
    },
  );

  testWidgets('desktop settings balance shortcuts and share the Sense budget', (
    tester,
  ) async {
    final ai = AiConnections(root: temp, nativeCall: (_, _) async => null);
    addTearDown(ai.dispose);
    final frame = await show(
      tester,
      const Size(1400, 930),
      settings: true,
      ai: ai,
      brightness: Brightness.dark,
    );
    Rect card(String title) => tester.getRect(
      find.ancestor(of: find.text(title), matching: find.byType(SettingsGroup)),
    );
    final shortcuts = card('快捷键');
    final management = card('应用管理');
    expect(shortcuts.right, lessThan(management.left));
    expect((shortcuts.bottom - management.bottom).abs(), lessThan(160));
    final memory = tester.getTopLeft(find.text('音乐记忆'));
    expect(memory.dx, closeTo(tester.getTopLeft(find.text('缓存管理')).dx, 1));
    expect(memory.dx, closeTo(tester.getTopLeft(find.text('AI 解析每日额度')).dx, 1));
    await _tap(tester, _key('budget'));
    await _tap(tester, find.text('不限制').last);
    expect(c.budget.limit, SenseBudget.unlimited);
    expect(c.budget.calls, 0);
    await tester.ensureVisible(find.text('关于与更新'));
    await tester.pumpAndSettle();
    await captureReviewFrame(tester, frame, 'sense-settings-dark');
    await _tap(tester, find.text('学习与隐私'));
    expect(
      tester
          .widget<ChoiceChip>(_inDialog(find.widgetWithText(ChoiceChip, '不限制')))
          .selected,
      isTrue,
    );
    await _tap(tester, _inDialog(find.text('500 万')));
    await _tap(tester, find.text('完成'));
    expect(
      find.descendant(of: _key('budget'), matching: find.text('500 万')),
      findsOneWidget,
    );
  });

  testWidgets(
    'narrow English settings expose the model-free budget and history pause',
    (tester) async {
      await show(
        tester,
        const Size(320, 480),
        settings: true,
        language: AppLanguage.english,
      );
      await store.setHistoryEnabled(false);
      await tester.pumpAndSettle();
      await _tap(tester, _key('budget'));
      await _tap(tester, find.text('Unlimited').last);
      expect(c.budget.limit, SenseBudget.unlimited);
      await _tap(tester, find.text('Learning & privacy'));
      expect(find.textContaining('Listening history is off'), findsOneWidget);
      expect(find.textContaining('Local mixes need no setup'), findsOneWidget);
      await _tap(tester, find.text('Custom'));
      await tester.enterText(
        find.byKey(const ValueKey('custom-budget-input')),
        '0',
      );
      await _tap(tester, find.text('Save'));
      expect(c.budget.limit, 0);
      await _tap(tester, find.text('Done'));
      expect(find.text('Learning paused'), findsOneWidget);
    },
  );
}
