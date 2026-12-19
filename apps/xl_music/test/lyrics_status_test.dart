import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/lyrics_page.dart';
import 'package:xl_music/src/playback.dart';

import 'review_frame.dart';

class _Deck extends Deck {
  _Deck() {
    tracks = [
      LibraryTrack(
        path: '/private/fixtures/sky.flac',
        title: 'Sky',
        artist: 'Mira',
        album: 'Light',
        durationMs: 90000,
      ),
    ];
    duration = const Duration(seconds: 90);
    position.value = const Duration(seconds: 1);
  }

  @override
  Future<void> seek(Duration value) => throw UnimplementedError();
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

class _Source implements LyricProvider {
  Completer<void>? pending;
  bool empty = false;
  bool fail = false;
  bool instrumental = false;

  @override
  LyricSource get source => LyricSource.netease;
  @override
  Set<String> get hosts => const {'lyrics.invalid'};

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    if (pending case final wait?) await wait.future;
    if (fail) throw const FormatException();
    if (empty) return const [];
    return [
      LyricCandidate(
        source: source,
        id: 'studio',
        title: 'Sky',
        artist: 'Mira',
        album: 'Light',
        durationMs: 90000,
      ),
    ];
  }

  @override
  Future<LyricPayload> fetch(LyricHttp http, LyricCandidate candidate) async =>
      instrumental
      ? const LyricPayload(instrumental: true)
      : const LyricPayload(
          text: '[00:00.00]First\n[00:04.50]Second\n[00:09.25]Third',
          translation: '[00:00.00]第一行\n[00:04.50]第二行\n[00:09.25]第三行',
        );
}

Future<LyricsController> _controller(_Source source) async {
  final deck = _Deck();
  final controller = LyricsController(
    deck,
    providers: [source],
    debounce: Duration.zero,
  );
  addTearDown(deck.dispose);
  addTearDown(controller.dispose);
  await controller.initialized;
  return controller;
}

Future<GlobalKey> _show(
  WidgetTester tester,
  LyricsController controller, {
  required Size size,
  required bool queue,
  required Brightness brightness,
  bool reduced = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: musicTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: Scaffold(
          body: queue
              ? QueueLyrics(
                  controller: controller,
                  track: controller.deck.current!,
                  palette: TrackPalette.of(1, brightness: brightness),
                )
              : LyricsPage(controller, immersive: true),
        ),
      ),
    ),
  );
  return key;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);
  final placeholder = find.byKey(const ValueKey('lyric-placeholder'));
  final action = find.byKey(const ValueKey('lyric-state-action'));

  for (final (size, queue, brightness, reduced) in [
    (const Size(1100, 740), false, Brightness.light, false),
    (const Size(805, 420), false, Brightness.dark, true),
    (const Size(360, 410), true, Brightness.dark, false),
    (const Size(228, 146), true, Brightness.light, true),
  ]) {
    final name = '${queue ? 'queue' : 'player'}-${brightness.name}';
    testWidgets(
      '$name shares the lyric viewport and respects motion settings',
      (tester) async {
        final source = _Source()..pending = Completer<void>();
        final controller = await _controller(source);
        await controller.install([source.source]);
        if (reduced) await controller.setDisplay(romanization: true);
        final key = await _show(
          tester,
          controller,
          size: size,
          queue: queue,
          brightness: brightness,
          reduced: reduced,
        );
        await tester.pump(const Duration(milliseconds: 760));
        expect(controller.busy, isTrue);
        expect(placeholder, findsOneWidget);
        expect(find.bySemanticsLabel('正在匹配歌词'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(action, findsNothing);
        final bounds = tester.getRect(placeholder);
        final painter = tester.widget<CustomPaint>(placeholder).painter!;
        var ticks = 0;
        void repaint() => ticks++;
        painter.addListener(repaint);
        await tester.pump(const Duration(milliseconds: 300));
        painter.removeListener(repaint);
        expect(ticks > 0, !reduced);
        await captureReviewFrame(tester, key, 'lyrics-$name');

        source.pending!.complete();
        await tester.pumpAndSettle();
        expect(placeholder, findsNothing);
        expect(tester.getRect(find.byType(ListView)), bounds);
        final line = find.text('First');
        final element = tester.element(line);
        final before = tester.getRect(line);

        source.pending = Completer<void>();
        final request = controller.search('Second take');
        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.busy, isTrue);
        expect(placeholder, findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(tester.element(line), same(element));
        expect(tester.getRect(line), before);
        source.pending!.complete();
        await tester.pumpAndSettle();
        await request;
        expect(tester.getRect(line), before);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('compact queue shows a single relevant action for each outcome', (
    tester,
  ) async {
    final source = _Source()..empty = true;
    final controller = await _controller(source);
    await _show(
      tester,
      controller,
      size: const Size(210, 112),
      queue: true,
      brightness: Brightness.dark,
    );
    await tester.pumpAndSettle();
    expect(find.text('尚未安装歌词源'), findsOneWidget);
    expect(find.text('管理歌词源'), findsOneWidget);
    expect(action, findsOneWidget);
    await controller.install([source.source]);
    await tester.pumpAndSettle();
    expect(find.text('暂无匹配歌词'), findsOneWidget);
    expect(find.text('手动搜索'), findsOneWidget);

    source.fail = true;
    await controller.search('retry');
    await tester.pumpAndSettle();
    expect(find.text('暂时无法获取歌词'), findsOneWidget);
    expect(action, findsOneWidget);

    source
      ..empty = false
      ..fail = false;
    await controller.search('studio');
    await tester.pumpAndSettle();
    expect(find.text('找到 1 个歌词版本'), findsOneWidget);
    expect(find.text('选择版本'), findsOneWidget);
    expect(action, findsOneWidget);

    await controller.setEnabled(source.source, false);
    await tester.pumpAndSettle();
    expect(find.text('歌词源均已停用'), findsOneWidget);
    expect(find.text('管理歌词源'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('instrumental label stays visible during manual search', (
    tester,
  ) async {
    final source = _Source()..instrumental = true;
    final controller = await _controller(source);
    await controller.install([source.source]);
    final key = await _show(
      tester,
      controller,
      size: const Size(360, 320),
      queue: true,
      brightness: Brightness.dark,
    );
    await tester.pumpAndSettle();
    expect(find.text('纯音乐'), findsOneWidget);
    await captureReviewFrame(tester, key, 'lyrics-instrumental');
    source.pending = Completer<void>();
    final request = controller.search('studio');
    await tester.pump();
    expect(find.text('纯音乐'), findsOneWidget);
    expect(placeholder, findsNothing);
    source.pending!.complete();
    await tester.pumpAndSettle();
    await request;
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('single action opens the version picker in the player', (
    tester,
  ) async {
    final source = _Source()..empty = true;
    final controller = await _controller(source);
    await controller.install([source.source]);
    final key = await _show(
      tester,
      controller,
      size: const Size(800, 520),
      queue: false,
      brightness: Brightness.light,
    );
    await tester.pumpAndSettle();
    source.empty = false;
    await controller.search('studio');
    await tester.pumpAndSettle();
    await captureReviewFrame(tester, key, 'lyrics-choices');
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
