import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/desktop_lyrics.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/mobile/neon.dart';
import 'package:xl_music/src/mobile/player.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/track_art.dart';
import 'package:xl_music/src/word_lyric_text.dart';

class _TestDeck extends Deck {
  _TestDeck([List<LibraryTrack>? initialTracks]) {
    tracks = List.unmodifiable(
      initialTracks ??
          const [
            LibraryTrack(
              path: '/fixtures/sunset.flac',
              title: '傍晚的轮廓',
              artist: '晴川',
              album: '海岸线',
              durationMs: 180000,
            ),
            LibraryTrack(
              path: '/fixtures/midnight.mp3',
              title: 'Midnight Echo',
              artist: 'Mira',
              album: 'Neon Drift',
              durationMs: 210000,
            ),
            LibraryTrack(
              path: '/fixtures/dawn.flac',
              title: '清晨微光',
              artist: '林远',
              album: '初晴',
              durationMs: 195000,
            ),
          ],
    );
    duration = tracks.isEmpty
        ? Duration.zero
        : Duration(milliseconds: tracks.first.durationMs);
    position.value = const Duration(milliseconds: 200);
  }

  Duration? lastSeek;

  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    index = start;
    duration = current == null
        ? Duration.zero
        : Duration(milliseconds: current!.durationMs);
    position.value = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> jump(int target) async {
    if (target < 0 || target >= tracks.length) return;
    index = target;
    duration = Duration(milliseconds: tracks[index].durationMs);
    position.value = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async {
    lastSeek = value;
    position.value = value;
  }

  @override
  Future<void> setVolume(double value) async {
    volume = value.clamp(0.0, 100.0);
    notifyListeners();
  }
}

class _TestLyricProvider implements LyricProvider {
  _TestLyricProvider([this.source = LyricSource.netease]);

  @override
  final LyricSource source;

  @override
  Set<String> get hosts => {'lyrics.${source.name}.example.invalid'};

  final queries = <String>[];

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    queries.add(query.keyword);
    final live = query.title.toLowerCase().contains('live');
    return [
      LyricCandidate(
        source: source,
        id: live ? 'live' : 'studio',
        title: live ? '${query.title} (Live)' : '傍晚的轮廓',
        artist: '晴川',
        album: '海岸线',
        durationMs: 180000,
      ),
    ];
  }

  @override
  Future<LyricPayload> fetch(LyricHttp http, LyricCandidate candidate) async {
    if (candidate.id == 'live') {
      return const LyricPayload(
        text: '[00:00.00]Live Intro\n[00:05.00]Live Chorus',
        translation: '[00:00.00]现场序曲\n[00:05.00]现场副歌',
      );
    }
    String stamp(int i) =>
        '[${(i * 2 ~/ 60).toString().padLeft(2, '0')}:${(i * 2 % 60).toString().padLeft(2, '0')}.00]';
    return LyricPayload(
      text: [
        '[00:00.00]AA BB',
        '[00:04.00]暮色温柔',
        for (var i = 4; i < 60; i++) '${stamp(i)}沿着海岸线走过第 $i 站',
      ].join('\n'),
      translation: [
        '[00:00.00]Alpha Beta',
        '[00:04.00]Gentle Dusk',
        for (var i = 4; i < 60; i++) '${stamp(i)}Station $i',
      ].join('\n'),
      romanization: [
        '[00:00.00]ei ei bi bi',
        '[00:04.00]mù sè wēn róu',
        for (var i = 4; i < 60; i++) '${stamp(i)}di $i zhan',
      ].join('\n'),
      wordTimings: const {
        0: [
          LyricWord(text: 'AA ', startMs: 0, endMs: 1000),
          LyricWord(text: 'BB', startMs: 1500, endMs: 2800),
        ],
      },
    );
  }
}

Widget _wrapApp({
  required Widget home,
  Brightness brightness = Brightness.dark,
  AppLanguage language = AppLanguage.chinese,
  bool reducedMotion = false,
}) {
  return AppLanguageScope(
    language: language,
    child: MaterialApp(
      theme: neonMobileTheme(brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
        child: child!,
      ),
      home: home,
    ),
  );
}

void main() {
  setUp(() {
    TrackArt.clearCache();
    TrackArt.defaultLoader = (_) async => null;
  });

  tearDown(() {
    TrackArt.clearCache();
  });

  testWidgets(
    'MobilePlayer syncs external favorite state, pops cleanly, and fires callbacks',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final deck = _TestDeck();
      final source = _TestLyricProvider();
      final lyrics = LyricsController(
        deck,
        providers: [source],
        debounce: Duration.zero,
      );
      final desktopLyrics = DesktopLyricsController(null, deck, lyrics);
      addTearDown(desktopLyrics.dispose);
      addTearDown(lyrics.dispose);
      addTearDown(deck.dispose);
      await lyrics.initialized;
      await lyrics.install([source.source]);

      final liked = ValueNotifier<bool>(false);
      final busy = ValueNotifier<bool>(false);
      addTearDown(liked.dispose);
      addTearDown(busy.dispose);

      var overlayTaps = 0;
      var moreTaps = 0;
      var addMusicTaps = 0;

      await tester.pumpWidget(
        _wrapApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () {
                    unawaited(
                      Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => ListenableBuilder(
                            listenable: Listenable.merge([liked, busy]),
                            builder: (_, _) => MobilePlayer(
                              controller: lyrics,
                              desktopLyrics: desktopLyrics,
                              isFavorite: liked.value,
                              favoriteBusy: busy.value,
                              favoriteSource: '网易云音乐',
                              onToggleFavorite: () =>
                                  liked.value = !liked.value,
                              onOverlaySettings: () => overlayTaps++,
                              onMore: () => moreTaps++,
                              onAddMusic: () => addMusicTaps++,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Player'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Player'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mobile-player-scaffold')),
        findsOneWidget,
      );
      expect(find.text('傍晚的轮廓'), findsOneWidget);
      expect(find.text('本机 · FLAC'), findsOneWidget);

      // Switch to Lyrics tab and ensure external favorite update preserves page!
      await tester.tap(find.byKey(const ValueKey('mobile-tab-lyrics')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-lyrics-list')), findsOneWidget);

      // Toggle favorite from external ListenableBuilder
      await tester.tap(find.byIcon(Icons.favorite_border_rounded));
      await tester.pumpAndSettle();
      expect(liked.value, isTrue);
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-lyrics-list')), findsOneWidget);

      // Overlay & More callbacks
      await tester.tap(
        find.byKey(const ValueKey('mobile-player-overlay-button')),
      );
      await tester.tap(find.byKey(const ValueKey('mobile-player-more-button')));
      await tester.pump();
      expect(overlayTaps, 1);
      expect(moreTaps, 1);

      // Collapse pops route cleanly
      await tester.tap(find.byKey(const ValueKey('mobile-player-collapse')));
      await tester.pumpAndSettle();
      expect(find.text('Open Player'), findsOneWidget);
      expect(addMusicTaps, 0);
    },
  );

  testWidgets('MobilePlayer empty state triggers onAddMusic callback', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final deck = _TestDeck(const []);
    final lyrics = LyricsController(deck, providers: const []);
    final desktopLyrics = DesktopLyricsController(null, deck, lyrics);
    addTearDown(desktopLyrics.dispose);
    addTearDown(lyrics.dispose);
    addTearDown(deck.dispose);
    await lyrics.initialized;

    var added = 0;
    await tester.pumpWidget(
      _wrapApp(
        home: MobilePlayer(
          controller: lyrics,
          desktopLyrics: desktopLyrics,
          isFavorite: false,
          favoriteBusy: false,
          onToggleFavorite: null,
          onOverlaySettings: () {},
          onMore: () {},
          onAddMusic: () => added++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('等待歌曲开始播放'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-empty-add-music')));
    await tester.pump();
    expect(added, 1);
  });

  testWidgets(
    'Word-by-word lyrics, bilingual, readings, word seek, browse follow, and offset',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final deck = _TestDeck();
      final source = _TestLyricProvider();
      final lyrics = LyricsController(
        deck,
        providers: [source],
        debounce: Duration.zero,
      );
      final desktopLyrics = DesktopLyricsController(null, deck, lyrics);
      addTearDown(desktopLyrics.dispose);
      addTearDown(lyrics.dispose);
      addTearDown(deck.dispose);
      await lyrics.initialized;
      await lyrics.install([source.source]);

      await tester.pumpWidget(
        _wrapApp(
          home: MobilePlayer(
            controller: lyrics,
            desktopLyrics: desktopLyrics,
            isFavorite: false,
            favoriteBusy: false,
            onToggleFavorite: () {},
            onOverlaySettings: () {},
            onMore: () {},
            onAddMusic: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Lyrics page
      await tester.tap(find.byKey(const ValueKey('mobile-tab-lyrics')));
      await tester.pumpAndSettle();

      expect(find.byType(WordLyricText), findsOneWidget);
      expect(find.text('Alpha Beta'), findsOneWidget);

      // Enable readings (romanization)
      await tester.tap(
        find.byKey(const ValueKey('mobile-lyric-toggle-reading')),
      );
      await tester.pumpAndSettle();
      expect(lyrics.display.romanization, isTrue);
      expect(find.text('ei ei bi bi'), findsOneWidget);

      // Word-level tap-to-seek (`点词跳转`): tap right half of "AA BB" -> seeks to "BB" (1500ms)
      final wordWidget = find.byType(WordLyricText);
      final rect = tester.getRect(wordWidget);
      await tester.tapAt(Offset(rect.right - 4, rect.center.dy));
      await tester.pumpAndSettle();
      expect(deck.lastSeek, const Duration(milliseconds: 1500));

      // Line-level seek on non-word-synced line
      await tester.tap(find.text('暮色温柔'));
      await tester.pumpAndSettle();
      expect(deck.lastSeek, const Duration(seconds: 4));

      // Manual scroll activates browse guide + recenter pill, then auto-resumes
      await tester.drag(
        find.byKey(const ValueKey('mobile-lyrics-list')),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-lyric-recenter')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mobile-lyric-guide-seek')),
        findsOneWidget,
      );

      // Auto-follow resumes after 4.5s
      await tester.pump(const Duration(milliseconds: 4600));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-lyric-recenter')), findsNothing);

      // Timing offset adjustment via Lyric Settings sheet
      await tester.tap(
        find.byKey(const ValueKey('mobile-lyric-offset-button')),
      );
      await tester.pumpAndSettle();
      final step = find.byKey(const ValueKey('mobile-offset-step-500'));
      final before = tester.getCenter(step);
      await tester.tap(step);
      await tester.pumpAndSettle();
      expect(lyrics.offsetMs, 500);
      expect(tester.getCenter(step), before);
      expect(find.byKey(const ValueKey('mobile-offset-reset')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('mobile-offset-reset')));
      await tester.pumpAndSettle();
      expect(lyrics.offsetMs, 0);
    },
  );

  testWidgets(
    'Standalone showMobileLyricSources consent, install, toggle, uninstall & match search',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final deck = _TestDeck();
      final source = _TestLyricProvider(LyricSource.netease);
      final lyrics = LyricsController(
        deck,
        providers: [source],
        debounce: Duration.zero,
      );
      addTearDown(lyrics.dispose);
      addTearDown(deck.dispose);
      await lyrics.initialized;

      await tester.pumpWidget(
        _wrapApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton(
                    onPressed: () =>
                        unawaited(showMobileLyricSources(context, lyrics)),
                    child: const Text('Sources'),
                  ),
                  FilledButton(
                    onPressed: () =>
                        unawaited(showMobileLyricCandidates(context, lyrics)),
                    child: const Text('Match'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open standalone showMobileLyricSources
      await tester.tap(find.text('Sources'));
      await tester.pumpAndSettle();

      // Install requires explicit privacy consent with domain disclosure
      await tester.tap(
        find.byKey(const ValueKey('mobile-install-source-netease')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('音频文件和本地路径留在设备上'), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.textContaining('音频文件和本地路径留在设备上'),
            matching: find.byType(BottomSheet),
          ),
          matching: find.text('lyrics.netease.example.invalid'),
        ),
        findsOneWidget,
      );

      // Cancel keeps source uninstalled
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(lyrics.installed(LyricSource.netease), isFalse);

      // Confirm installs and enables source
      await tester.tap(
        find.byKey(const ValueKey('mobile-install-source-netease')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('同意并安装'));
      await tester.pumpAndSettle();
      expect(lyrics.installed(LyricSource.netease), isTrue);
      expect(lyrics.enabled(LyricSource.netease), isTrue);

      // Close sources sheet and test manual search & pick in candidates sheet
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Match'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mobile-lyric-search-field')),
        'Sunset live',
      );
      await tester.tap(
        find.byKey(const ValueKey('mobile-lyric-search-submit')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sunset live (Live)'), findsOneWidget);

      await tester.tap(find.text('选用'));
      await tester.pumpAndSettle();
      expect(lyrics.manual, isTrue);
      expect(lyrics.selected?.candidate.id, 'live');
      expect(lyrics.lines.first.text, 'Live Intro');

      // Reopen sources and uninstall with confirmation
      await tester.tap(find.text('Sources'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('mobile-uninstall-source-netease')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('卸载'));
      await tester.pumpAndSettle();
      expect(lyrics.installed(LyricSource.netease), isFalse);
    },
  );

  testWidgets(
    'Standalone showMobileQueue supports play-next, jump, remove & mode',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(
        _wrapApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => unawaited(showMobileQueue(context, deck)),
                  child: const Text('Queue'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Queue'));
      await tester.pumpAndSettle();

      expect(find.text('播放队列'), findsOneWidget);
      expect(find.text('傍晚的轮廓'), findsOneWidget);
      expect(find.text('清晨微光'), findsOneWidget);

      // Move track 2 ("清晨微光") to play next (index 1)
      await tester.tap(find.byKey(const ValueKey('mobile-queue-next-2')));
      await tester.pumpAndSettle();
      expect(deck.tracks[1].title, '清晨微光');

      // Jump to index 1
      await tester.tap(find.text('清晨微光'));
      await tester.pumpAndSettle();
      expect(deck.index, 1);

      // Remove index 2 ("Midnight Echo")
      await tester.tap(find.byKey(const ValueKey('mobile-queue-remove-2')));
      await tester.pumpAndSettle();
      expect(deck.tracks, hasLength(2));
    },
  );

  testWidgets(
    'queue keeps measured plugin time while swiping to insert and remove',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _TestDeck();
      addTearDown(deck.dispose);
      await deck.open([
        const LibraryTrack(
          path: '/fixtures/plugin.ogg',
          title: 'Prelude',
          artist: 'Bach',
          album: 'Suite',
          durationMs: 0,
        ),
        ...deck.tracks.take(2),
      ], 0);
      deck.duration = const Duration(seconds: 154);
      await tester.pumpWidget(
        _wrapApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => unawaited(showMobileQueue(context, deck)),
                child: const Text('Open queue'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open queue'));
      await tester.pumpAndSettle();
      expect(find.textContaining('3 首歌曲 · 9 分钟'), findsOneWidget);
      await tester.timedDrag(
        find.text('Midnight Echo'),
        const Offset(152, 0),
        const Duration(milliseconds: 360),
      );
      await tester.pumpAndSettle();
      expect(deck.tracks[1].title, 'Midnight Echo');
      await deck.jump(1);
      await tester.pumpAndSettle();
      expect(find.textContaining('Bach · 2:34'), findsOneWidget);
      expect(find.textContaining('3 首歌曲 · 9 分钟'), findsOneWidget);
      await tester.timedDrag(
        find.text('傍晚的轮廓'),
        const Offset(-158, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(deck.tracks, hasLength(2));
      expect(deck.current?.title, 'Midnight Echo');
      expect(find.textContaining('2 首歌曲 · 6 分钟'), findsOneWidget);
    },
  );

  testWidgets(
    'queue, play modes and lyrics scale to large type on a compact phone',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      final deck = _TestDeck();
      addTearDown(deck.dispose);
      await deck.moveToNext(2, deck.tracks[2]);
      final lyrics = LyricsController(
        deck,
        providers: [_TestLyricProvider()],
        debounce: Duration.zero,
      );
      addTearDown(lyrics.dispose);
      await lyrics.initialized;
      await lyrics.install([LyricSource.netease]);
      await tester.pumpWidget(
        _wrapApp(
          language: AppLanguage.english,
          home: Builder(
            builder: (context) => Scaffold(
              resizeToAvoidBottomInset: false,
              body: Column(
                children: [
                  FilledButton(
                    onPressed: () => unawaited(showMobileQueue(context, deck)),
                    child: const Text('Queue'),
                  ),
                  FilledButton(
                    onPressed: () =>
                        unawaited(showMobileLyricCandidates(context, lyrics)),
                    child: const Text('Match'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Queue'));
      await tester.pumpAndSettle();
      expect(find.text('Playback queue'), findsOneWidget);
      expect(find.text('清晨微光'), findsOneWidget);
      expect(find.text('Drag handle to reorder'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('mobile-queue-mode-chip')));
      await tester.pumpAndSettle();
      expect(find.text('Repeat all'), findsOneWidget);
      await tester.tap(find.text('Repeat all'));
      await tester.pumpAndSettle();
      expect(deck.mode, PlayMode.repeatAll);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Match'));
      await tester.pumpAndSettle();
      expect(find.text('Match lyrics'), findsOneWidget);
      final search = find.byKey(const ValueKey('mobile-lyric-search-field'));
      await tester.enterText(search, 'Blue');
      tester.view.viewInsets = const FakeViewPadding(bottom: 310);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(640, 320);
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 221);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(search).dy, lessThanOrEqualTo(99));
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(search).controller!.text, 'Blue');
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Match lyrics'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Small portrait dark/reduced and landscape English light render without overflow',
    (tester) async {
      final deck = _TestDeck();
      final source = _TestLyricProvider();
      final lyrics = LyricsController(
        deck,
        providers: [source],
        debounce: Duration.zero,
      );
      final desktopLyrics = DesktopLyricsController(null, deck, lyrics);
      addTearDown(desktopLyrics.dispose);
      addTearDown(lyrics.dispose);
      addTearDown(deck.dispose);
      await lyrics.initialized;
      await lyrics.install([source.source]);

      // 1. Small portrait, Dark, Chinese, Reduced Motion
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 520);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapApp(
          brightness: Brightness.dark,
          language: AppLanguage.chinese,
          reducedMotion: true,
          home: MobilePlayer(
            controller: lyrics,
            desktopLyrics: desktopLyrics,
            isFavorite: true,
            favoriteBusy: false,
            onToggleFavorite: () {},
            onOverlaySettings: () {},
            onMore: () {},
            onAddMusic: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-player-pager')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Landscape, Light, English, Normal Motion
      tester.view.physicalSize = const Size(720, 360);
      await tester.pumpWidget(
        _wrapApp(
          brightness: Brightness.light,
          language: AppLanguage.english,
          reducedMotion: false,
          home: MobilePlayer(
            controller: lyrics,
            desktopLyrics: desktopLyrics,
            isFavorite: false,
            favoriteBusy: false,
            onToggleFavorite: () {},
            onOverlaySettings: () {},
            onMore: () {},
            onAddMusic: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-player-landscape')),
        findsOneWidget,
      );
      expect(find.text('Local · FLAC'), findsOneWidget);
      expect(find.byKey(const ValueKey('mobile-lyrics-list')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
