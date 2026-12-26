// Headless layout checks. Set XL_FRAME_DIR to save local PNGs for inspection.
// Fixtures are injected at the service boundary and never enter the app.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/main.dart';
import 'package:xl_music/src/appearance.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/lyrics_page.dart';
import 'package:xl_music/src/motion.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/plugin_hub.dart';
import 'package:xl_music/src/queue_page.dart';
import 'package:xl_music/src/sources.dart';
import 'package:xl_music/src/theme_switcher.dart';

class _Catalog implements Library {
  final tracks = <LibraryTrack>[];
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => tracks.skip(offset).take(limit).toList();
  @override
  Future<int?> pick({required bool folder}) async {
    for (final (i, title) in [
      '晨间序曲',
      '海面之下',
      'Prelude in E Minor',
      '傍晚列车',
      '夏夜 · 现场版',
      '山谷回声',
    ].indexed) {
      tracks.add(
        LibraryTrack(
          path: '/fixture/$i.flac',
          title: title,
          artist: '演示艺术家',
          album: '试音集 ${i + 1}',
          durationMs: 183000 + i * 11100,
        ),
      );
    }
    return tracks.length;
  }

  @override
  Future<void> remove(LibraryTrack track) async => tracks.remove(track);
}

class _FixtureLyrics implements LyricProvider {
  const _FixtureLyrics();
  @override
  LyricSource get source => LyricSource.amll;
  @override
  Set<String> get hosts => const {'fixture.invalid'};
  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async =>
      [
        LyricCandidate(
          source: source,
          id: '1',
          title: query.title,
          artist: query.artist,
          album: query.album,
          durationMs: query.durationMs,
        ),
      ];
  @override
  Future<LyricPayload> fetch(LyricHttp http, LyricCandidate candidate) async =>
      const LyricPayload(
        text: '[00:26]起风了，窗帘轻轻飘起\n[00:32]早班车从桥上开过\n[00:38]沿着河堤慢慢走\n[00:44]白色的船停在岸边\n[00:50]晨光落在你的肩上\n[00:56]你听见远方的回声\n[01:02]第一声汽笛响了\n[01:08]我们向海的方向出发',
        wordTimings: {
          50000: [
            LyricWord(text: '晨光', startMs: 50000, endMs: 50640),
            LyricWord(text: '落在', startMs: 50780, endMs: 51400),
            LyricWord(text: '你的', startMs: 51450, endMs: 52350),
            LyricWord(text: '肩上', startMs: 52500, endMs: 54300),
          ],
        },
        translation: '[00:26]Curtains stir in a breeze\n[00:32]An early bus crosses the bridge\n[00:38]We stroll along the riverbank\n[00:44]A white boat waits by the shore\n[00:50]Morning light rests on your shoulders\n[00:56]You hear a distant echo\n[01:02]The first whistle sounds\n[01:08]We set out for the sea',
      );
}

class _SilentDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = items;
    await jump(start);
  }

  @override
  Future<void> jump(int index) async {
    this.index = index;
    playing = true;
    duration = Duration(milliseconds: current!.durationMs);
    position.value = const Duration(seconds: 51);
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
  Future<void> setVolume(double value) async => volume = value;
}

// Flutter's default test target is Android, even on a Windows runner.
// Exercise both real desktop themes for every desktop-sized viewport.
void _layout(Size size, String name, WidgetTesterCallback run) {
  if (size.width < 640) {
    testWidgets(name, run);
    return;
  }
  testWidgets(
    name,
    run,
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey key,
  Size size,
  String state,
  String? frames,
) async {
  await tester.pump();
  await tester.pumpAndSettle();
  if (frames == null) return;
  final variant = defaultTargetPlatform == TargetPlatform.windows
      ? '-windows'
      : '';
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(frames).create(recursive: true);
      await File('$frames/${size.width.toInt()}-$state$variant.png')
          .writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final frames = Platform.environment['XL_FRAME_DIR'];
  setUpAll(() async {
    if (frames == null || !Platform.isMacOS) return;
    Future<void> register(String family, File file) async {
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }

    final chinese = File(
      Platform.environment['XL_CJK_FONT'] ??
          '/System/Library/Fonts/STHeiti Light.ttc',
    );
    final latin = File('/System/Library/Fonts/SFNS.ttf');
    for (final family in [
      'Roboto',
      'Segoe UI',
      'Ahem',
      'FlutterTest',
      '.AppleSystemUIFont',
      'SF Pro Text',
    ]) {
      await register(family, chinese);
      await register(family, latin);
    }
    await register('PingFang SC', chinese);
    await register('Microsoft YaHei UI', chinese);
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final (size, scale) in const [
    (Size(1100, 740), 1.0),
    (Size(393, 852), 1.0),
    (Size(320, 640), 1.0),
    (Size(810, 480), 1.0),
    (Size(640, 460), 1.0),
    (Size(1440, 900), 1.0),
    // Logical client space after display scaling, taskbar and window borders.
    (Size(930.4, 460), 1.25),
    (Size(1092, 542), 1.5),
  ]) {
    _layout(size, 'layout ${size.width} at rest and during playback · ${scale}x', (
      tester,
    ) async {
      tester.view.physicalSize = size * scale;
      tester.view.devicePixelRatio = scale;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final originalShadows = debugDisableShadows;
      if (frames != null) debugDisableShadows = false;
      addTearDown(() => debugDisableShadows = originalShadows);
      final platform = tester.platformDispatcher;
      platform.platformBrightnessTestValue = Brightness.dark;
      addTearDown(platform.clearPlatformBrightnessTestValue);
      appearance.value = ThemeMode.light;
      addTearDown(() => appearance.value = ThemeMode.light);
      final temporary = Directory.systemTemp.createTempSync('xl-layout-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      var starts = 0;
      final key = GlobalKey();
      final deck = _SilentDeck();
      final library = _Catalog();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ProviderScope(
            overrides: [
              servicesProvider.overrideWith((ref) async {
                starts++;
                return (
                  library: library,
                  deck: deck,
                  sources: SourceStore(temporary),
                );
              }),
            ],
            child: const MusicApp(lyricProviders: [_FixtureLyrics()]),
          ),
        ),
      );
      Future<void> capture(String state) =>
          _capture(tester, key, size, state, frames);

      Future<void> choose(String label) async {
        await tester.tap(find.byKey(const ValueKey('nav-settings')));
        await tester.pumpAndSettle();
        final choice = find.descendant(
          of: find.byType(AppearanceSegmentedControl),
          matching: find.text(label),
        );
        expect(choice, findsOneWidget);
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('nav-library')));
        await tester.pumpAndSettle();
      }

      Brightness currentTheme() =>
          Theme.of(tester.element(find.byType(Scaffold).first)).brightness;
      await capture('light-empty');
      expect(currentTheme(), Brightness.light);
      final add = find.text('添加音乐').first;
      expect(add.hitTestable(), findsOneWidget);
      await choose('夜间');
      await capture('dark-empty');
      expect(currentTheme(), Brightness.dark);
      expect(add.hitTestable(), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('晨间序曲').first);
      await capture('dark-playing');
      expect(deck.playing, isTrue);
      final initialQueue = deck.tracks;
      final initialPosition = deck.position.value;
      await choose('白天');
      await tester.pump();
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(deck.tracks, same(initialQueue));
        expect(deck.position.value, initialPosition);
        expect(deck.current?.title, '晨间序曲');
        expect(deck.playing, isTrue);
      }
      await capture('light-playing');
      expect(currentTheme(), Brightness.light);
      await choose('跟随系统');
      await tester.pumpAndSettle();
      expect(appearance.value, ThemeMode.system);
      expect(currentTheme(), Brightness.dark);
      platform.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(currentTheme(), Brightness.light);
      expect(deck.tracks, same(initialQueue));
      expect(deck.playing, isTrue);
      for (var i = 0; i < 30; i++) {
        deck.position.value += const Duration(milliseconds: 16);
        await tester.pump(const Duration(milliseconds: 16));
      }
      Future<void> openNav(String label) async {
        if (label == '关于与更新') {
          await tester.tap(find.byKey(const ValueKey('nav-settings')));
          await tester.pumpAndSettle();
        }
        final target = switch (label) {
          '插件中心' => find.byKey(const ValueKey('nav-plugins')),
          '歌词' => find.byTooltip('查看歌词'),
          '播放队列' => find.byTooltip('打开播放队列'),
          _ => find.text(label),
        };
        if (label == '插件中心' || label == '关于与更新') {
          await tester.ensureVisible(target.last);
          await tester.pumpAndSettle();
        }
        if (size.width >= 800 && target.hitTestable().evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            target,
            120,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
        }
        final hit = target.hitTestable();
        expect(
          hit,
          findsWidgets,
          reason:
              'Navigation target "$label" must be visible & hit-testable at $size',
        );
        await tester.tap(hit.last);
      }

      Future<void> waitForVisible(
        Finder finder, {
        Duration timeout = const Duration(seconds: 5),
      }) async {
        await tester.pump();
        await tester.pumpAndSettle();
        final watch = Stopwatch()..start();
        for (
          var attempt = 0;
          attempt < 250 && finder.evaluate().isEmpty && watch.elapsed < timeout;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      // Rebuild routes in both themes without recreating the audio services.
      for (final (label, name) in [
        ('播放队列', 'queue'),
        ('歌词', 'lyrics'),
        ('插件中心', 'plugins'),
        ('关于与更新', 'about'),
      ]) {
        await openNav(label);
        if (name == 'plugins') {
          final emptySources = find.textContaining('还没有安装音源');
          await waitForVisible(emptySources);
          expect(
            emptySources,
            findsOneWidget,
            reason:
                'PluginHub sources empty state must finish loading before capture at $size',
          );
        }
        await capture('light-$name');
        if (name == 'queue') expect(find.byType(QueuePage), findsOneWidget);
        if (name == 'plugins') {
          expect(find.byType(PluginHub), findsOneWidget);
          expect(find.textContaining('还没有安装音源'), findsOneWidget);
        }
        if (name == 'about') {
          expect(find.textContaining('当前版本'), findsOneWidget);
        }
        appearance.value = ThemeMode.dark;
        await capture('dark-$name');
        if (name == 'plugins') {
          expect(find.textContaining('还没有安装音源'), findsOneWidget);
        }
        if (name == 'queue') {
          await tester.tap(find.byTooltip('关闭播放队列'));
          await tester.pumpAndSettle();
        }
        if (name == 'lyrics') {
          final lyrics = tester
              .widget<LyricsPage>(find.byType(LyricsPage))
              .controller;
          await lyrics.install([LyricSource.amll]);
          await tester.pump(const Duration(milliseconds: 300));
          await capture('dark-synced');
          expect(lyrics.activeIndex(deck.position.value), 4);
          expect(find.text('晨光落在你的肩上'), findsOneWidget);
          appearance.value = ThemeMode.light;
          await capture('light-synced');
          expect(lyrics.showWords, isTrue);
          await lyrics.setDisplay(words: false);
          await capture('light-line');
          expect(lyrics.showWords, isFalse);
          await lyrics.setDisplay(words: true);
          await tester.pumpAndSettle();
          expect(lyrics.showWords, isTrue);
          await tester.tap(find.byTooltip('收起播放页'));
          await tester.pumpAndSettle();
        }
        appearance.value = ThemeMode.light;
        await tester.pumpAndSettle();
        expect(deck.tracks, same(initialQueue));
        expect(deck.playing, isTrue);
      }
      // Exercise the top-level destinations as a user would. A navigation
      // change must keep the playing queue and both themes free of overflow.
      for (final (route, name) in const [
        ('global-search-entry', 'search'),
        ('nav-favorites', 'favorites'),
        ('nav-playlists', 'playlists'),
        ('nav-history', 'history'),
        ('nav-settings', 'settings'),
      ]) {
        final entry = find.byKey(ValueKey(route));
        await tester.ensureVisible(entry);
        await tester.pumpAndSettle();
        expect(entry.hitTestable(), findsOneWidget, reason: '$route at $size');
        await tester.tap(entry);
        await capture('light-$name');
        appearance.value = ThemeMode.dark;
        await capture('dark-$name');
        appearance.value = ThemeMode.light;
        await tester.pumpAndSettle();
        expect(deck.tracks, same(initialQueue));
        expect(deck.playing, isTrue);
      }
      if (size.width >= 960) {
        await openNav('播放队列');
        await tester.pumpAndSettle();
        final nowPlaying = find.byKey(const ValueKey('queue-now-playing-pane'));
        expect(
          tester.getSize(nowPlaying).width,
          lessThanOrEqualTo(size.width * .32),
        );
        Rect trackDetail(String id) =>
            tester.getRect(find.byKey(ValueKey('queue-current-$id')));
        expect(
          trackDetail('title').top,
          greaterThan(trackDetail('cover').bottom),
        );
        expect(
          trackDetail('album').top,
          greaterThanOrEqualTo(trackDetail('title').bottom),
        );
        expect(
          trackDetail('artist').top,
          greaterThanOrEqualTo(trackDetail('album').bottom),
        );
        expect(find.byType(QueueLyrics), findsOneWidget);
        expect(find.text('晨光落在你的肩上'), findsOneWidget);
        await capture('light-queue-lyrics');
        await tester.tap(find.byTooltip('关闭播放队列'));
        await tester.pumpAndSettle();
      }
      expect(starts, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      deck.dispose();
    });
  }

  for (final size in [const Size(640, 460), const Size(1440, 900)]) {
    _layout(size, 'reduced motion play-all and word lyrics at ${size.width}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final originalShadows = debugDisableShadows;
      if (frames != null) debugDisableShadows = false;
      addTearDown(() => debugDisableShadows = originalShadows);
      appearance.value = ThemeMode.light;
      addTearDown(() => appearance.value = ThemeMode.light);
      final temporary = Directory.systemTemp.createTempSync('xl-layout-rm-');
      addTearDown(() => temporary.deleteSync(recursive: true));
      final key = GlobalKey();
      final deck = _SilentDeck();
      final library = _Catalog();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MediaQuery(
            data: MediaQueryData(size: size, disableAnimations: true),
            child: ProviderScope(
              overrides: [
                servicesProvider.overrideWith(
                  (ref) async => (
                    library: library,
                    deck: deck,
                    sources: SourceStore(temporary),
                  ),
                ),
              ],
              child: const MusicApp(lyricProviders: [_FixtureLyrics()]),
            ),
          ),
        ),
      );

      Future<void> capture(String state) =>
          _capture(tester, key, size, state, frames);

      await tester.pumpAndSettle();
      final ctx = tester.element(find.byType(Scaffold).first);
      expect(Motion.reduced(ctx), isTrue);
      expect(Motion.duration(ctx, Motion.smooth), Duration.zero);

      await tester.tap(find.text('添加音乐').first);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('播放全部').hitTestable().first);
      await capture('reduced-light-playall');
      expect(deck.playing, isTrue);
      expect(deck.tracks.length, library.tracks.length);
      expect(deck.current?.title, '晨间序曲');

      await tester.tap(find.byTooltip('查看歌词'));
      await tester.pumpAndSettle();
      final lyrics = tester
          .widget<LyricsPage>(find.byType(LyricsPage))
          .controller;
      await lyrics.install([LyricSource.amll]);
      await tester.pump(const Duration(milliseconds: 300));
      await capture('reduced-light-synced');
      expect(lyrics.showWords, isTrue);
      expect(tester.binding.transientCallbackCount, 0);

      appearance.value = ThemeMode.dark;
      await capture('reduced-dark-synced');
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      deck.dispose();
    });
  }
}
