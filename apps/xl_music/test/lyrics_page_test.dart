import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/lyrics_page.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/track_art.dart';

class _Deck extends Deck {
  _Deck() {
    tracks = [
      LibraryTrack(
        path: '/private/fixtures/song.flac',
        title: 'Prism',
        artist: 'Mira',
        album: 'Light',
        durationMs: 90000,
      ),
    ];
    duration = const Duration(seconds: 90);
    position.value = const Duration(seconds: 1);
  }

  Duration? lastSeek;

  @override
  Future<void> seek(Duration value) async {
    lastSeek = value;
    position.value = value;
  }

  @override
  Future<void> open(List<LibraryTrack> items, int start) =>
      throw UnimplementedError();
  @override
  Future<void> jump(int index) => throw UnimplementedError();
  @override
  Future<void> toggle() => throw UnimplementedError();
  @override
  Future<void> setVolume(double value) => throw UnimplementedError();
}

class _OfflineSource implements LyricProvider {
  _OfflineSource([this.source = LyricSource.netease]);
  Completer<void>? pending;
  final queries = <String>[];
  final fetched = <String>[];

  @override
  final LyricSource source;
  @override
  Set<String> get hosts => const {'lyrics.example.org'};

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    queries.add(query.keyword);
    if (pending case final completer?) await completer.future;
    final live = query.title == 'Prism live';
    return [
      LyricCandidate(
        source: source,
        id: live ? 'live' : 'studio',
        title: live ? 'Prism (Live)' : 'Prism',
        artist: 'Mira',
        album: 'Light',
        durationMs: 90000,
      ),
    ];
  }

  @override
  Future<LyricPayload> fetch(LyricHttp http, LyricCandidate candidate) async {
    fetched.add(candidate.id);
    return candidate.id == 'live'
        ? const LyricPayload(
            text: '[00:00.00]Encore\n[00:06.00]Applause',
            wordTimings: {
              0: [
                LyricWord(text: 'En', startMs: 0, endMs: 300),
                LyricWord(text: 'core', startMs: 330, endMs: 790),
              ],
            },
          )
        : const LyricPayload(
            text: '[00:00.00]First\n[00:04.50]Second\n[00:09.25]Third',
            translation: '[00:00.00]第一行\n[00:04.50]第二行\n[00:09.25]第三行',
          );
  }
}

void main() {
  testWidgets('switching providers searches now and discards a late result', (
    tester,
  ) async {
    final first = _OfflineSource();
    final second = _OfflineSource(LyricSource.qq);
    final deck = _Deck();
    final controller = LyricsController(
      deck,
      providers: [first, second],
      debounce: Duration.zero,
    );
    addTearDown(deck.dispose);
    addTearDown(controller.dispose);
    await controller.initialized;
    await controller.install([first.source, second.source]);
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(),
        home: Scaffold(body: LyricsPage(controller)),
      ),
    );
    await tester.pumpAndSettle();
    final current = controller.selected;
    expect(current, isNotNull);
    await tester.tap(find.byTooltip('歌词匹配'));
    await tester.pumpAndSettle();
    first.queries.clear();
    second.queries.clear();
    await tester.enterText(find.byType(TextField), 'Prism live');
    Finder chip(String name) => find.widgetWithText(TextButton, name);
    first.pending = Completer<void>();
    await tester.tap(chip(first.source.label));
    await tester.pump();
    expect(first.queries, ['Prism live']);
    expect(second.queries, isEmpty);
    expect(controller.candidates, isEmpty);
    final placeholders = find.byKey(const ValueKey('candidate-placeholder'));
    expect(placeholders, findsOneWidget);
    expect(tester.getSize(placeholders).height, greaterThan(100));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byKey(const ValueKey('lyric-placeholder')), findsNothing);
    expect(controller.lines.first.text, 'First');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.tap(chip(second.source.label));
    await tester.pumpAndSettle();
    expect(second.queries, ['Prism live']);
    expect(placeholders, findsNothing);
    expect(controller.candidates.single.candidate.source, second.source);
    first.pending!.complete();
    await tester.pumpAndSettle();
    expect(controller.candidates.single.candidate.source, second.source);
    await tester.tap(chip(second.source.label));
    await tester.pumpAndSettle();
    expect(second.queries, ['Prism live']);
    await tester.tap(chip('全部已启用'));
    await tester.pumpAndSettle();
    expect(first.queries, ['Prism live', 'Prism live']);
    expect(second.queries, ['Prism live', 'Prism live']);
    expect(controller.candidates, hasLength(2));
    expect(controller.selected, same(current));
    expect(controller.lines.first.text, 'First');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (size, brightness) in [
    (const Size(290, 275), Brightness.dark),
    (const Size(740, 420), Brightness.light),
  ]) {
    testWidgets('now playing cover and controlled favorite at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _Deck();
      final controller = LyricsController(deck, providers: const []);
      addTearDown(deck.dispose);
      addTearDown(controller.dispose);
      await controller.initialized;

      var requests = 0;
      Future<void> render({
        bool liked = false,
        bool busy = false,
        bool supported = true,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: musicTheme(brightness),
            home: Scaffold(
              body: LyricsPage(
                controller,
                isFavorite: liked,
                favoriteSource: 'QQ 音乐',
                favoriteBusy: busy,
                onToggleFavorite: supported ? () => requests++ : null,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }

      await render();
      final cover = find.byType(TrackArt);
      final title = find.text('Prism');
      expect(find.byType(SpinningVinyl), findsNothing);
      if (size.width < 740) {
        expect(
          tester.getRect(cover).right,
          lessThan(tester.getRect(title).left),
        );
      } else {
        expect(
          tester.getRect(cover).bottom,
          lessThan(tester.getRect(title).top),
        );
      }
      expect(find.byTooltip('收藏 · QQ 音乐'), findsOneWidget);
      final heart = find.byIcon(Icons.favorite_border_rounded);
      Focus.of(tester.element(heart)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(requests, 1);
      expect(heart, findsOneWidget);

      await render(busy: true);
      final pending = find.byTooltip('正在同步收藏 · QQ 音乐');
      expect(pending, findsOneWidget);
      await tester.tap(pending);
      expect(requests, 1);

      await render(liked: true);
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      await tester.tap(find.byTooltip('取消收藏 · QQ 音乐'));
      expect(requests, 2);

      await render(supported: false);
      final disabled = find.byTooltip('暂不支持收藏 · QQ 音乐');
      expect(disabled, findsOneWidget);
      await tester.tap(disabled);
      expect(requests, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final (size, reduced) in [
    (const Size(320, 640), true),
    (const Size(1100, 750), false),
  ]) {
    testWidgets('consent, timed lyrics, seek and manual selection at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _Deck();
      final source = _OfflineSource();
      final controller = LyricsController(
        deck,
        providers: [source],
        debounce: Duration.zero,
      );
      addTearDown(deck.dispose);
      addTearDown(controller.dispose);
      await controller.initialized;
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
          home: Scaffold(body: LyricsPage(controller)),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> openConsent() async {
        await tester.tap(find.text('安装').first);
        // The source sheet keeps its progress indicator running during consent.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      await tap(find.byTooltip('管理歌词源插件'));
      await openConsent();
      expect(find.text('安装「网易云音乐」歌词源？'), findsOneWidget);
      expect(find.textContaining('音频文件和本地路径留在设备上'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(source.hosts.single),
        ),
        findsOneWidget,
      );
      await tap(find.text('取消'));
      expect(controller.installed(source.source), isFalse);
      expect(source.queries, isEmpty);
      expect(source.fetched, isEmpty);

      await openConsent();
      await tap(find.text('同意并安装'));
      expect(controller.installed(source.source), isTrue);
      expect(controller.enabled(source.source), isTrue);
      expect(find.text('已启用'), findsOneWidget);
      expect(source.queries, ['Prism Mira']);
      expect(source.fetched, ['studio']);
      await tap(find.byTooltip('关闭'));

      void expectActive(String line) {
        final active = find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.selected == true,
        );
        expect(active, findsOneWidget);
        expect(
          find.descendant(of: active, matching: find.text(line)),
          findsOneWidget,
        );
      }

      double fontSize(String line) =>
          DefaultTextStyle.of(tester.element(find.text(line))).style.fontSize!;

      expectActive('First');
      if (!reduced) {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        final fills = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).color ==
                  MusicPalette.light.rowHover,
        );
        for (final line in ['Second', 'Third']) {
          await mouse.moveTo(tester.getCenter(find.text(line)));
          await tester.pump();
          expect(fills, findsOneWidget);
          expect(
            find.descendant(of: fills, matching: find.text(line)),
            findsOneWidget,
          );
          expectActive('First');
        }
        await mouse.removePointer();
        await tester.pumpAndSettle();
        expect(fills, findsNothing);
      }
      expect(fontSize('First'), greaterThan(fontSize('Second')));
      expect(find.text('第一行'), findsOneWidget);
      final transition = tester.widget<AnimatedDefaultTextStyle>(
        find
            .ancestor(
              of: find.text('First'),
              matching: find.byType(AnimatedDefaultTextStyle),
            )
            .first,
      );
      expect(transition.duration == Duration.zero, reduced);
      // Advancing the playback clock within a line keeps the row widget.
      final first = tester.widget<Text>(find.text('First'));
      deck.position.value = const Duration(milliseconds: 4499);
      await tester.pumpAndSettle();
      expectActive('First');
      expect(tester.widget<Text>(find.text('First')), same(first));
      deck.position.value = const Duration(milliseconds: 4500);
      await tester.pumpAndSettle();
      expectActive('Second');
      expect(fontSize('First'), lessThan(fontSize('Second')));
      if (reduced) {
        await tap(find.text('Third'));
      } else {
        Focus.of(tester.element(find.text('Third'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }
      expect(deck.lastSeek, const Duration(milliseconds: 9250));
      expectActive('Third');
      await controller.setDisplay(translation: false);
      await tester.pumpAndSettle();
      expect(find.text('第三行'), findsNothing);

      await tap(find.byTooltip('歌词匹配'));
      expect(find.text('歌词匹配'), findsOneWidget);
      final dialog = find.byType(Dialog);
      expect(
        find.descendant(of: dialog, matching: find.text('逐行')),
        findsWidgets,
      );
      await tester.enterText(find.byType(TextField), 'Prism live');
      await tap(find.text('搜索'));
      expect(source.queries, ['Prism Mira', 'Prism live']);
      expect(find.text('Prism (Live)'), findsOneWidget);
      expect(controller.selected?.candidate.id, 'studio');
      expect(source.fetched, ['studio', 'live']);
      expect(
        find.descendant(of: dialog, matching: find.text('逐词')),
        findsOneWidget,
      );
      await tap(find.text('选用'));
      expect(source.fetched, ['studio', 'live']);
      expect(controller.manual, isTrue);
      expect(find.text('歌词匹配'), findsNothing);
      expect(find.text('Third'), findsNothing);
      expectActive('Applause');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
