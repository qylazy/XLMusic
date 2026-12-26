import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/cloud_collection_art.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/lyric_readings.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/lyrics_page.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/track_art.dart';
import 'package:xl_music/src/word_lyric_text.dart';

class _Deck extends Deck {
  _Deck() {
    tracks = [
      LibraryTrack(
        title: '傍晚的轮廓',
        artist: '晴川',
        album: '经过旧日的海岸线',
        durationMs: 240000,
        path: '/fixtures/sun.flac',
      ),
    ];
    duration = const Duration(minutes: 4);
    position.value = const Duration(milliseconds: 230);
  }

  @override
  Future<void> seek(Duration value) async => position.value = value;

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> open(List<LibraryTrack> items, int start) =>
      throw UnimplementedError();
  @override
  Future<void> jump(int index) => throw UnimplementedError();
  @override
  Future<void> setVolume(double value) => throw UnimplementedError();
}

class _BilingualSource implements LyricProvider {
  @override
  LyricSource get source => LyricSource.soda;

  @override
  Set<String> get hosts => const {'example.invalid'};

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
  Future<LyricPayload> fetch(LyricHttp http, LyricCandidate candidate) async {
    String stamp(int index) => '[${index ~/ 30}:${index * 2 % 60}]';
    return LyricPayload(
      text: [
        '[00:00]落日',
        '[00:02]暮色',
        for (var i = 2; i < 120; i++) '${stamp(i)}沿着很长很长的海岸线一直走到第 $i 站',
      ].join('\n'),
      translation: [
        '[00:00]Sunset',
        '[00:02]Dusk',
        for (var i = 2; i < 120; i++) '${stamp(i)}Stop $i',
      ].join('\n'),
      wordTimings: const {
        0: [
          LyricWord(text: '落', startMs: 0, endMs: 650),
          LyricWord(text: '日', startMs: 650, endMs: 1450),
        ],
      },
    );
  }
}

void main() {
  testWidgets('cloud sleeve shares the cover and omits the corner badge', (
    tester,
  ) async {
    final original = CloudPlaylistArt.defaultLoader;
    CloudPlaylistArt.clearCache();
    var requests = 0;
    CloudPlaylistArt.defaultLoader = (_, _, _) async {
      requests++;
      return base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
      );
    };
    addTearDown(() {
      CloudPlaylistArt.defaultLoader = original;
      CloudPlaylistArt.clearCache();
    });
    final deck = _Deck();
    addTearDown(deck.dispose);
    final track = TransientTrack(
      owner: Object(),
      title: '云端封面',
      artist: '晴川',
      resolve: (_) => throw StateError('Artwork must not open audio'),
      coverPlatform: AccountPlatform.netease,
      coverUrl: Uri.parse('https://p1.music.126.net/abcdef/1234567890123.jpg'),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: AlbumSleeve(
              track: track,
              palette: TrackPalette.of(1, brightness: Brightness.dark),
              position: deck.position,
              side: 240,
              playing: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final artwork = tester.widgetList<CloudPlaylistArt>(
      find.byType(CloudPlaylistArt),
    );
    expect(artwork, hasLength(2));
    expect(artwork.every((art) => !art.showBadge), isTrue);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('disc-center-art')),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
    expect(requests, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [
    const Size(640, 460),
    const Size(1100, 740),
    const Size(1640, 940),
  ]) {
    for (final mode in Brightness.values) {
      final reduced = mode == Brightness.dark;
      testWidgets('immersive artwork, timing and seeking at $size, $mode', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final originalLoader = TrackArt.defaultLoader;
        TrackArt.clearCache();
        TrackArt.defaultLoader = (_) async => reduced
            ? null
            : base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
              );
        addTearDown(() {
          TrackArt.clearCache();
          TrackArt.defaultLoader = originalLoader;
        });
        final deck = _Deck();
        final source = _BilingualSource();
        final lyrics = LyricsController(
          deck,
          providers: [source],
          debounce: Duration.zero,
        );
        addTearDown(deck.dispose);
        addTearDown(lyrics.dispose);
        await lyrics.install([source.source]);

        var likes = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: musicTheme(mode),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
            home: Scaffold(
              // Leave space for the containing sheet's handle and transport.
              body: Padding(
                padding: const EdgeInsets.only(top: 40, bottom: 100),
                child: LyricsPage(
                  lyrics,
                  immersive: true,
                  onToggleFavorite: () => likes++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final art = find.byKey(const ValueKey('sleeve-cover-art'));
        final disc = find.byKey(const ValueKey('sleeve-disc'));
        final rotation = find.byKey(const ValueKey('sleeve-disc-rotation'));
        final title = find.text('傍晚的轮廓');
        final cover = tester.getRect(art);
        final sleeve = tester.widget<TrackArt>(art);
        expect(sleeve.borderRadius, albumCoverRadius(sleeve.size));
        final clip = tester
            .widgetList<ClipRRect>(
              find.ancestor(of: art, matching: find.byType(ClipRRect)),
            )
            .first;
        expect(clip.borderRadius, sleeve.borderRadius);
        double discOffset() => tester.getTopLeft(disc).dx;
        final pausedOffset = discOffset();
        final pausedRotation = tester.widget<Transform>(rotation).transform;
        expect(cover.width, greaterThan(size.width.clamp(0, 1400) * .24));
        final viewport = tester.getRect(find.byType(ListView));
        expect(size.width - viewport.right, lessThanOrEqualTo(44.1));
        if (size.width > 1400) {
          expect(viewport.width, greaterThan(size.width * .50));
        }
        expect(cover.bottom, lessThan(tester.getRect(title).top));
        expect(cover.right, lessThan(tester.getRect(find.text('落日')).left));
        final vinylTexture = find.descendant(
          of: rotation,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Image &&
                widget.image ==
                    const AssetImage('assets/branding/vinyl-lp.png'),
          ),
        );
        expect(vinylTexture, findsOneWidget);
        expect(
          find.descendant(of: art, matching: find.byType(Image)),
          reduced ? findsNothing : findsOneWidget,
        );
        expect(find.byType(WordLyricText), findsOneWidget);
        expect(find.text('Sunset'), findsOneWidget);
        expect(find.byTooltip('歌词匹配').hitTestable(), findsOneWidget);
        expect(find.byTooltip('管理歌词源插件').hitTestable(), findsOneWidget);
        final motion = tester.widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.byType(WordLyricText),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        );
        expect(motion.duration == Duration.zero, reduced);

        Future<void> tap(Finder target) async {
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await tap(find.byTooltip('收藏'));
        expect(likes, 1);
        expect(find.byTooltip('切换为逐行'), findsNothing);
        await lyrics.setDisplay(words: false);
        await tester.pumpAndSettle();
        expect(find.byType(WordLyricText), findsNothing);
        await lyrics.setDisplay(words: true, translation: false);
        await tester.pumpAndSettle();
        expect(find.byType(WordLyricText), findsOneWidget);
        expect(find.text('Sunset'), findsNothing);
        await tap(find.text('暮色'));
        expect(deck.position.value, const Duration(seconds: 2));
        await tap(find.byTooltip('显示歌词译文'));
        expect(lyrics.display.translation, isTrue);
        await lyrics.setDisplay(romanization: false);
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => missingReadings(lyrics.lines, '', ReadingMode.automatic),
        );
        await tap(find.byTooltip('显示罗马音'));
        expect(lyrics.romanizationFor(lyrics.lines[1]), 'mù sè');
        expect(find.text('mù sè'), findsOneWidget);
        await tap(find.byTooltip('隐藏罗马音'));
        expect(find.text('mù sè'), findsNothing);
        await tap(find.byTooltip('显示罗马音'));
        expect(lyrics.display.romanization, isTrue);

        await deck.toggle();
        await tester.pumpAndSettle();
        expect(tester.getRect(art), cover);
        final playingOffset = discOffset();
        expect(playingOffset, greaterThan(pausedOffset));
        await tap(art);
        expect(discOffset(), greaterThan(playingOffset));
        await tap(art);
        expect(discOffset(), playingOffset);
        deck.position.value = const Duration(seconds: 214);
        await tester.pumpAndSettle();
        final playingRotation = tester.widget<Transform>(rotation).transform;
        if (reduced) {
          expect(playingRotation, pausedRotation);
        } else {
          expect(playingRotation, isNot(pausedRotation));
        }
        expect(find.text('Stop 107').hitTestable(), findsOneWidget);
        expect(find.byType(Scrollbar), findsNothing);
        await tester.drag(find.byType(ListView), const Offset(0, 200));
        await tester.pumpAndSettle();
        expect(find.byTooltip('回到当前行'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.drag(find.byType(ListView), const Offset(0, 200));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 3));
        expect(find.byTooltip('回到当前行'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.byTooltip('回到当前行'), findsNothing);
        expect(find.text('Stop 107').hitTestable(), findsOneWidget);
        await tester.drag(find.byType(ListView), const Offset(0, 200));
        await tester.pumpAndSettle();
        await tap(find.byTooltip('回到当前行'));
        expect(find.byTooltip('回到当前行'), findsNothing);
        expect(find.text('Stop 107').hitTestable(), findsOneWidget);
        await deck.toggle();
        await tester.pumpAndSettle();
        expect(discOffset(), pausedOffset);
        deck.position.value = const Duration(seconds: 215);
        await tester.pumpAndSettle();
        expect(tester.widget<Transform>(rotation).transform, playingRotation);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
