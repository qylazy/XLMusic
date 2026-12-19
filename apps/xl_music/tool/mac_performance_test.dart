// Headless macOS UI performance acceptance suite for XLMusic (M10).
//
// Runs completely off-screen under `flutter test --no-pub tool/mac_performance_test.dart`
// with zero window creation, zero foreground/input takeover, zero network calls,
// and zero native audio output.
//
// IMPORTANT: Timings measured here are wall-clock Stopwatch durations inside
// Flutter's headless TestWidgetsFlutterBinding (debug Dart VM + software test
// surface), NOT physical macOS GPU/Metal VSync frame timings. For physical
// display UI/Raster VSync timings, run `flutter run --profile -t tool/profile.dart`.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/main.dart';
import 'package:xl_music/src/appearance.dart';
import 'package:xl_music/src/collection_page.dart' show CollectionTrackRow;
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/lyrics_page.dart';
import 'package:xl_music/src/motion.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sources.dart';
import 'package:xl_music/src/word_lyric_text.dart';

const _kTrackCount = 12000;
const _kLyricLineCount = 120;
const _kMacViewport = Size(1440, 900);
const _kFrameStep = Duration(milliseconds: 16);
const _k120HzFrameStep = Duration(microseconds: 8333);

/// Generates a deterministic in-memory library of [_kTrackCount] tracks.
List<LibraryTrack> _buildMockCatalog(int count) {
  const genres = ['室乐', '夜曲', '海岸线', '午后散步', '星云回声', '微光序曲'];
  return List<LibraryTrack>.unmodifiable(
    List<LibraryTrack>.generate(count, (i) {
      final albumIndex = (i ~/ 12) + 1;
      final artistIndex = (i % 64) + 1;
      final tag = genres[i % genres.length];
      final padded = (i + 1).toString().padLeft(5, '0');
      return LibraryTrack(
        path: '/perf-memory/album_$albumIndex/track_$padded.flac',
        title: '曲目 $padded · $tag',
        artist: '乐团 $artistIndex',
        album: '试音集 $albumIndex',
        // Exceeds the 240s 120-line lyric fixture so auto-match safety checks pass.
        durationMs: 260000 + (i % 60) * 1000,
      );
    }, growable: false),
  );
}

class _MemoryLibrary implements Library {
  _MemoryLibrary(this.tracks);

  final List<LibraryTrack> tracks;

  @override
  Future<List<LibraryTrack>> search(String query, int offset, int limit) async {
    if (offset >= tracks.length || limit <= 0) return const [];
    if (query.isEmpty) {
      final end = math.min(offset + limit, tracks.length);
      return tracks.sublist(offset, end);
    }
    final needle = query.toLowerCase();
    final matched = <LibraryTrack>[];
    var skipped = 0;
    for (final track in tracks) {
      if (track.title.toLowerCase().contains(needle) ||
          track.artist.toLowerCase().contains(needle) ||
          track.album.toLowerCase().contains(needle)) {
        if (skipped < offset) {
          skipped++;
          continue;
        }
        matched.add(track);
        if (matched.length >= limit) break;
      }
    }
    return matched;
  }

  @override
  Future<int?> pick({required bool folder}) async => 0;

  @override
  Future<void> remove(LibraryTrack track) async {}
}

/// Pure in-memory silent deck that never initializes media_kit or OS audio.
class _SilentPerfDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    if (items.isEmpty) return;
    tracks = items;
    await jump(start.clamp(0, items.length - 1));
  }

  @override
  Future<void> jump(int target) async {
    if (tracks.isEmpty) return;
    index = target.clamp(0, tracks.length - 1);
    playing = true;
    duration = Duration(milliseconds: current!.durationMs);
    position.value = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async {
    position.value = value;
  }

  @override
  Future<void> setVolume(double value) async {
    if (volume == value) return;
    volume = value;
    notifyListeners();
  }
}

/// Deterministic offline lyric provider with 120 timed word-synced lines and
/// bilingual translations, zero network I/O.
class _FixtureWordLyricProvider implements LyricProvider {
  const _FixtureWordLyricProvider();

  static final _cachedPayload = _buildPayload();

  static LyricPayload _buildPayload() {
    final textBuffer = StringBuffer();
    final transBuffer = StringBuffer();
    final wordTimings = <int, List<LyricWord>>{};
    for (var i = 0; i < _kLyricLineCount; i++) {
      final lineStartMs = 2000 + i * 2000;
      final mm = (lineStartMs ~/ 60000).toString().padLeft(2, '0');
      final ss = ((lineStartMs % 60000) ~/ 1000).toString().padLeft(2, '0');
      final cs = ((lineStartMs % 1000) ~/ 10).toString().padLeft(2, '0');
      final tag = '[$mm:$ss.$cs]';
      final seq = (i + 1).toString().padLeft(3, '0');
      final tokens = <String>['第$seq句', '晨光', '落在', '你的', '肩上', ' Light'];
      final lineText = tokens.join();
      textBuffer.writeln('$tag$lineText');
      transBuffer.writeln(
        '${tag}Line $seq morning light rests softly across the horizon',
      );
      var cursor = lineStartMs;
      final words = <LyricWord>[];
      for (var w = 0; w < tokens.length; w++) {
        final start = cursor;
        final end = start + 240;
        words.add(LyricWord(text: tokens[w], startMs: start, endMs: end));
        // Include a 40ms inter-word pause to exercise silence handling.
        cursor = end + 40;
      }
      wordTimings[lineStartMs] = words;
    }
    return LyricPayload(
      text: textBuffer.toString(),
      wordTimings: wordTimings,
      translation: transBuffer.toString(),
    );
  }

  @override
  LyricSource get source => LyricSource.amll;

  @override
  Set<String> get hosts => const {'perf.fixture.invalid'};

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async =>
      [
        LyricCandidate(
          source: source,
          id: 'perf-${query.title.hashCode}',
          title: query.title,
          artist: query.artist,
          album: query.album,
          durationMs: query.durationMs,
        ),
      ];

  @override
  Future<LyricPayload> fetch(LyricHttp http, LyricCandidate candidate) async =>
      _cachedPayload;
}

/// Real Stopwatch statistics collector.
class _PerfStats {
  _PerfStats(this.label);

  final String label;
  final _samplesUs = <int>[];

  void recordUs(int microseconds) => _samplesUs.add(microseconds);

  int get count => _samplesUs.length;

  double _percentileMs(double q) {
    if (_samplesUs.isEmpty) return 0;
    final sorted = [..._samplesUs]..sort();
    final idx = ((sorted.length * q).ceil() - 1).clamp(0, sorted.length - 1);
    return sorted[idx] / 1000.0;
  }

  double get minMs =>
      _samplesUs.isEmpty ? 0 : _samplesUs.reduce(math.min) / 1000.0;

  double get p50Ms => _percentileMs(0.50);

  double get p95Ms => _percentileMs(0.95);

  double get maxMs =>
      _samplesUs.isEmpty ? 0 : _samplesUs.reduce(math.max) / 1000.0;

  double get meanMs => _samplesUs.isEmpty
      ? 0
      : (_samplesUs.reduce((a, b) => a + b) / _samplesUs.length) / 1000.0;
}

class _ScenarioReport {
  const _ScenarioReport({
    required this.name,
    required this.samples,
    required this.p50Ms,
    required this.p95Ms,
    required this.maxMs,
    required this.meanMs,
    required this.boundedItems,
    required this.renderObjects,
    required this.rssMiB,
    required this.rssDeltaMiB,
    required this.notes,
  });

  final String name;
  final int samples;
  final double p50Ms;
  final double p95Ms;
  final double maxMs;
  final double meanMs;
  final String boundedItems;
  final String renderObjects;
  final double rssMiB;
  final double rssDeltaMiB;
  final String notes;
}

double _currentRssMiB() => ProcessInfo.currentRss / (1024 * 1024);

double _maxRssMiB() => ProcessInfo.maxRss / (1024 * 1024);

int _countRenderObjects(RenderObject root) {
  var count = 0;
  void visit(RenderObject node) {
    count++;
    node.visitChildren(visit);
  }

  visit(root);
  return count;
}

int _totalSceneRenderObjects(WidgetTester tester) =>
    _countRenderObjects(tester.binding.renderViews.first);

/// Counts direct materialized box children inside the first
/// [RenderSliverMultiBoxAdaptor] found under [root], independent of row widget
/// class names so it stays resilient across parallel UI refactors.
int _countSliverChildren(RenderObject root) {
  RenderSliverMultiBoxAdaptor? sliver;
  void findSliver(RenderObject node) {
    if (sliver != null) return;
    if (node is RenderSliverMultiBoxAdaptor) {
      sliver = node;
      return;
    }
    node.visitChildren(findSliver);
  }

  findSliver(root);
  final target = sliver;
  if (target == null) return 0;
  var count = 0;
  var child = target.firstChild;
  while (child != null) {
    count++;
    child = target.childAfter(child);
  }
  return count;
}

Finder get _queueList => find.byKey(const ValueKey('play_queue_reorder_list'));
Finder get _lyricsStage => find.byType(LyricsPage);

/// The lyrics sheet leaves the wider library mounted underneath. Scope each
/// measurement to the visible feature, not to the widest list in the app.
StatefulElement _listElement(Finder owner) {
  expect(owner, findsOneWidget);
  final viewport = find.descendant(
    of: owner,
    matching: find.byElementPredicate((element) {
      if (element is! StatefulElement || element.state is! ScrollableState) {
        return false;
      }
      final scrollable = element.state as ScrollableState;
      final box = element.renderObject;
      return axisDirectionToAxis(scrollable.widget.axisDirection) ==
              Axis.vertical &&
          box is RenderBox &&
          box.hasSize &&
          _countSliverChildren(box) > 0;
    }),
  );
  expect(
    viewport,
    findsOneWidget,
    reason: 'Expected a single vertical list inside $owner',
  );
  return viewport.evaluate().single as StatefulElement;
}

ScrollPosition _listPosition(Finder owner) =>
    (_listElement(owner).state as ScrollableState).position;

int _mountedItems(Finder owner) =>
    _countSliverChildren(_listElement(owner).renderObject!);

Rect _listRect(WidgetTester tester, Finder owner) {
  final element = _listElement(owner);
  return tester.getRect(find.byElementPredicate((e) => e == element));
}

Future<void> _openQueue(WidgetTester tester) async {
  await tester.tap(find.byTooltip('打开播放队列').hitTestable());
  await tester.pumpAndSettle();
  expect(_queueList.hitTestable(), findsOneWidget);
}

Future<int> _pumpTimed(WidgetTester tester, Duration delta) async {
  final sw = Stopwatch()..start();
  await tester.pump(delta);
  sw.stop();
  return sw.elapsedMicroseconds;
}

Future<Map<String, int>> _recordDirtyRebuilds(
  Future<void> Function() action,
) async {
  final counts = <String, int>{};
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
    final name = element.widget.runtimeType.toString();
    counts[name] = (counts[name] ?? 0) + 1;
    previous?.call(element, builtOnce);
  };
  try {
    await action();
  } finally {
    debugOnRebuildDirtyWidget = previous;
  }
  return counts;
}

Future<
  ({
    _MemoryLibrary library,
    _SilentPerfDeck deck,
    Directory tempDir,
    int coldMountUs,
  })
>
_mountRealApp(
  WidgetTester tester, {
  required List<LibraryTrack> catalog,
  bool disableAnimations = false,
  Size viewport = _kMacViewport,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = viewport;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  appearance.value = ThemeMode.light;
  addTearDown(() => appearance.value = ThemeMode.light);

  final tempDir = Directory.systemTemp.createTempSync('xl-mac-perf-');
  addTearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  final library = _MemoryLibrary(catalog);
  final deck = _SilentPerfDeck();
  addTearDown(deck.dispose);

  final sw = Stopwatch()..start();
  Widget app = ProviderScope(
    overrides: [
      servicesProvider.overrideWith(
        (ref) async =>
            (library: library, deck: deck, sources: SourceStore(tempDir)),
      ),
    ],
    child: const MusicApp(lyricProviders: [_FixtureWordLyricProvider()]),
  );
  if (disableAnimations) {
    app = MediaQuery(
      data: MediaQueryData(size: viewport, disableAnimations: true),
      child: app,
    );
  }
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
  sw.stop();
  return (
    library: library,
    deck: deck,
    tempDir: tempDir,
    coldMountUs: sw.elapsedMicroseconds,
  );
}

Future<void> _openWordLyricsInHome(
  WidgetTester tester,
  _SilentPerfDeck deck,
  List<LibraryTrack> catalog, {
  Duration initialPosition = const Duration(milliseconds: 2200),
}) async {
  await deck.open(catalog, 0);
  await deck.seek(initialPosition);
  await tester.pumpAndSettle();

  await tester.tap(find.byTooltip('查看歌词').hitTestable().first);
  await tester.pumpAndSettle();

  final lyricsFinder = find.byType(LyricsPage);
  expect(lyricsFinder, findsOneWidget);
  final controller = tester.widget<LyricsPage>(lyricsFinder).controller;
  await controller.initialized;
  if (!controller.installed(LyricSource.amll)) {
    await controller.install(const [LyricSource.amll]);
  }
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
  expect(controller.lines.length, _kLyricLineCount);
  expect(controller.wordSynced, isTrue);
  expect(controller.showWords, isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final reports = <_ScenarioReport>[];
  late final List<LibraryTrack> catalog12k;
  late final double baselineRssMiB;
  late final double postCatalogRssMiB;

  setUpAll(() {
    baselineRssMiB = _currentRssMiB();
    catalog12k = _buildMockCatalog(_kTrackCount);
    postCatalogRssMiB = _currentRssMiB();
  });

  tearDownAll(() {
    final buffer = StringBuffer()
      ..writeln('')
      ..writeln(
        '================================================================================',
      )
      ..writeln(
        'XLMusic M10 macOS Headless UI Performance Report (flutter test / Stopwatch)',
      )
      ..writeln(
        '================================================================================',
      )
      ..writeln(
        'Environment: headless TestWidgetsFlutterBinding (debug Dart VM, '
        '${_kMacViewport.width.toInt()}x${_kMacViewport.height.toInt()}@1x, '
        'tracks=$_kTrackCount, word-synced lines=$_kLyricLineCount).',
      )
      ..writeln(
        'Disclaimer: Stopwatch frame pump durations reflect headless CPU '
        'build/layout/paint work, NOT physical macOS Metal VSync intervals. '
        'Use `flutter run --profile -t tool/profile.dart` for real display VSync.',
      )
      ..writeln(
        'RSS baseline=${baselineRssMiB.toStringAsFixed(1)} MiB -> '
        'after 12k catalog=${postCatalogRssMiB.toStringAsFixed(1)} MiB -> '
        'final current=${_currentRssMiB().toStringAsFixed(1)} MiB, '
        'process peak maxRss=${_maxRssMiB().toStringAsFixed(1)} MiB.',
      )
      ..writeln(
        '| Scenario | Samples | p50 (ms) | p95 (ms) | max (ms) | mean (ms) | '
        'Mounted Items | RenderObjects | RSS (MiB) | Notes |',
      )
      ..writeln(
        '| --- | ---: | ---: | ---: | ---: | ---: | --- | --- | ---: | --- |',
      );
    for (final r in reports) {
      buffer.writeln(
        '| ${r.name} | ${r.samples} | ${r.p50Ms.toStringAsFixed(2)} | '
        '${r.p95Ms.toStringAsFixed(2)} | ${r.maxMs.toStringAsFixed(2)} | '
        '${r.meanMs.toStringAsFixed(2)} | ${r.boundedItems} | '
        '${r.renderObjects} | ${r.rssMiB.toStringAsFixed(1)} '
        '(${r.rssDeltaMiB >= 0 ? "+" : ""}${r.rssDeltaMiB.toStringAsFixed(1)}) | '
        '${r.notes} |',
      );
    }
    buffer.writeln(
      '================================================================================',
    );
    // Print cleanly to stdout so test runners capture the full report table.
    // ignore: avoid_print
    print(buffer.toString());
  });

  testWidgets('S1: 12,000-track Home queue & library window scrolling', (
    tester,
  ) async {
    final rssStart = _currentRssMiB();
    final env = await _mountRealApp(tester, catalog: catalog12k);
    final deck = env.deck;

    // Open all 12,000 tracks in memory (mirrors play-all full catalog queue)
    // and switch to the real Home Queue page (`播放队列`).
    await deck.open(catalog12k, 0);
    await tester.pumpAndSettle();
    expect(deck.tracks.length, _kTrackCount);
    expect(deck.tracks.length, greaterThanOrEqualTo(10000));

    await _openQueue(tester);

    final listRect = _listRect(tester, _queueList);
    final dragStart = listRect.center;

    // Warm-up scroll frames before recording steady-state timings.
    final warmup = await tester.startGesture(dragStart);
    for (var i = 0; i < 6; i++) {
      await warmup.moveBy(const Offset(0, -90));
      await tester.pump(_kFrameStep);
    }
    await warmup.up();
    await tester.pumpAndSettle();

    final stats = _PerfStats('S1 Queue Scroll');
    var minMounted = 1 << 30;
    var maxMounted = 0;
    var minRenderObjects = 1 << 30;
    var maxRenderObjects = 0;

    void sampleBounds() {
      final mounted = _mountedItems(_queueList);
      final roCount = _totalSceneRenderObjects(tester);
      minMounted = math.min(minMounted, mounted);
      maxMounted = math.max(maxMounted, mounted);
      minRenderObjects = math.min(minRenderObjects, roCount);
      maxRenderObjects = math.max(maxRenderObjects, roCount);
      expect(
        mounted,
        inInclusiveRange(1, 80),
        reason: '12,000-track queue list must materialize only viewport+cache items',
      );
    }

    sampleBounds();

    // 1) Sustained downward window drag across 60 frames (~8,100 px).
    final downGesture = await tester.startGesture(dragStart);
    for (var frame = 0; frame < 60; frame++) {
      await downGesture.moveBy(const Offset(0, -135));
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      if (frame % 10 == 0) sampleBounds();
    }
    await downGesture.up();
    for (var settle = 0; settle < 4; settle++) {
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
    }
    sampleBounds();

    // 2) Sustained upward drag back (30 frames) to exercise reverse recycling.
    final upGesture = await tester.startGesture(dragStart);
    for (var frame = 0; frame < 30; frame++) {
      await upGesture.moveBy(const Offset(0, 135));
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      if (frame % 10 == 0) sampleBounds();
    }
    await upGesture.up();
    for (var settle = 0; settle < 4; settle++) {
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
    }
    sampleBounds();

    final scrolledOffset = _listPosition(_queueList).pixels;
    expect(scrolledOffset, greaterThan(1000));

    // 2b) Direct O(1) huge-span jumpTo across all 12,000 rows (end -> mid -> top):
    //     proves prototypeItem eliminates O(n) sequential height measurement.
    final scrollPos = _listPosition(_queueList);
    final maxExtent = scrollPos.maxScrollExtent;
    expect(maxExtent, greaterThan(500000));
    var jumpUs = 0;
    scrollPos.jumpTo(maxExtent);
    jumpUs += await _pumpTimed(tester, _kFrameStep);
    sampleBounds();
    expect(
      find
          .descendant(
            of: _queueList,
            matching: find.text(catalog12k.last.title),
          )
          .hitTestable(),
      findsOneWidget,
    );
    scrollPos.jumpTo(maxExtent * 0.5);
    jumpUs += await _pumpTimed(tester, _kFrameStep);
    sampleBounds();
    scrollPos.jumpTo(0);
    jumpUs += await _pumpTimed(tester, _kFrameStep);
    sampleBounds();
    final jumpMs = jumpUs / 1000.0;

    // 3) Close the full-screen queue, then exercise actual page append and
    // the collapsed library filter. A hidden search field must fail the test.
    await tester.tap(find.byTooltip('关闭播放队列').hitTestable());
    await tester.pumpAndSettle();
    expect(_queueList, findsNothing);
    await tester.tap(find.byKey(const ValueKey('nav-library')).hitTestable());
    await tester.pumpAndSettle();
    final library = find.byKey(const ValueKey(('library', '')));
    final page = _listPosition(library);
    final firstExtent = page.maxScrollExtent;
    page.jumpTo(firstExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多').hitTestable());
    await tester.pumpAndSettle();
    expect(page.pixels, closeTo(firstExtent, 1));
    expect(page.maxScrollExtent, greaterThan(firstExtent));
    expect(
      find.byKey(ValueKey(catalog12k[Catalog.pageSize].path)),
      findsOneWidget,
    );
    expect(_mountedItems(library), inInclusiveRange(1, 80));

    await tester.tap(find.byTooltip('筛选本地音乐').hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).hitTestable(), '06000');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(find.text(catalog12k[5999].title).hitTestable(), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
    expect(deck.tracks, same(catalog12k));

    expect(tester.takeException(), isNull);
    expect(
      maxRenderObjects,
      lessThan(minRenderObjects * 2 + 200),
      reason: 'RenderObject count must stay bounded across 12,000-track scroll',
    );
    expect(stats.count, greaterThanOrEqualTo(90));

    final rssEnd = _currentRssMiB();
    reports.add(
      _ScenarioReport(
        name: 'S1: 12k 队列窗口滚动',
        samples: stats.count,
        p50Ms: stats.p50Ms,
        p95Ms: stats.p95Ms,
        maxMs: stats.maxMs,
        meanMs: stats.meanMs,
        boundedItems: '$minMounted..$maxMounted / $_kTrackCount',
        renderObjects: '$minRenderObjects..$maxRenderObjects',
        rssMiB: rssEnd,
        rssDeltaMiB: rssEnd - rssStart,
        notes:
            'coldMount=${(env.coldMountUs / 1000).toStringAsFixed(1)}ms; '
            '90 帧双向滚动+万曲大跨度jump(${jumpMs.toStringAsFixed(1)}ms)+12k 搜索',
      ),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('S2: 12,000-track consecutive switching & theme stability', (
    tester,
  ) async {
    final rssStart = _currentRssMiB();
    final env = await _mountRealApp(tester, catalog: catalog12k);
    final deck = env.deck;

    await deck.open(catalog12k, 0);
    await tester.pumpAndSettle();
    await _openQueue(tester);

    final initialRo = _totalSceneRenderObjects(tester);
    final initialMounted = _mountedItems(_queueList);
    var maxRo = initialRo;
    var maxMounted = initialMounted;

    // Warm up 3 switches.
    for (var i = 0; i < 3; i++) {
      await deck.step(1);
      await tester.pump(_kFrameStep);
    }
    await tester.pumpAndSettle();

    // Verify O(1) track-switch rebuild isolation: switching tracks across the
    // 12,000-track queue must trigger 0 QueuePage / ReorderableListView
    // rebuilds and 0 row rebuilds for out-of-viewport jumps.
    final switchRebuilds = await _recordDirtyRebuilds(() async {
      await deck.jump(1000);
      await tester.pump(_kFrameStep);
      await deck.jump(6000);
      await tester.pump(_kFrameStep);
      await deck.jump(11999);
      await tester.pump(_kFrameStep);
      await deck.jump(0);
      await tester.pump(_kFrameStep);
      await deck.jump(1);
      await tester.pump(_kFrameStep);
    });
    expect(switchRebuilds['QueuePage'] ?? 0, 0);
    expect(switchRebuilds['ReorderableListView'] ?? 0, 0);
    expect(switchRebuilds['_LibraryTrackRowSlot'] ?? 0, 0);
    expect(switchRebuilds['_QueueTrackRowSlot'] ?? 0, lessThanOrEqualTo(4));
    expect(
      switchRebuilds['CollectionTrackRow'] ?? 0,
      lessThanOrEqualTo(4),
      reason: 'Only visible rows whose active state changed should rebuild',
    );
    await tester.pumpAndSettle();

    void expectCurrentVisible() {
      expect(
        find
            .descendant(
              of: _queueList,
              matching: find.text(deck.current!.title),
            )
            .hitTestable(),
        findsOneWidget,
        reason: 'Queue must follow the latest track, not an earlier jump',
      );
    }

    expect(deck.index, 1);
    expect(_listPosition(_queueList).pixels, 0);
    expectCurrentVisible();
    // Interrupt a short automatic scroll, then start browsing manually.
    await deck.jump(12);
    await tester.pump(_kFrameStep);
    await tester.pump(_kFrameStep);
    expect(_listPosition(_queueList).isScrollingNotifier.value, isTrue);
    await deck.jump(11999);
    await tester.pumpAndSettle();
    expectCurrentVisible();
    final browsing = await tester.startGesture(
      _listRect(tester, _queueList).center,
    );
    await browsing.moveBy(const Offset(0, 120));
    await tester.pump(_kFrameStep);
    final browsingOffset = _listPosition(_queueList).pixels;
    await deck.jump(0);
    await tester.pump(_kFrameStep);
    await tester.pump(_kFrameStep);
    expect(_listPosition(_queueList).pixels, browsingOffset);
    await browsing.up();
    await tester.pumpAndSettle();

    // A settled distant jump must still reveal the actual destination.
    for (final index in [11999, 1]) {
      await deck.jump(index);
      await tester.pumpAndSettle();
      expectCurrentVisible();
      expect(_mountedItems(_queueList), inInclusiveRange(1, 80));
    }
    final stats = _PerfStats('S2 Consecutive Switch');
    const switchTargets = <int>[
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      100,
      500,
      1500,
      3000,
      6000,
      9000,
      11998,
      11999,
      0,
      1,
      2,
      3,
      4,
      5,
      250,
      750,
      2000,
      4500,
      8000,
      11500,
    ];

    // A middle viewport has an extra cache of rows above it. Measure at the
    // same destination on both sides of the stress run, then check the top too.
    await deck.jump(switchTargets.last);
    await tester.pumpAndSettle();
    expectCurrentVisible();
    final middleRo = _totalSceneRenderObjects(tester);
    final middleMounted = _mountedItems(_queueList);
    await deck.jump(1);
    await tester.pumpAndSettle();
    expectCurrentVisible();

    // Rapid consecutive switches via UI transport buttons + large queue jumps.
    final nextButton = find.byTooltip('下一首').hitTestable();
    final prevButton = find.byTooltip('上一首').hitTestable();
    for (var i = 0; i < 10; i++) {
      await tester.tap(nextButton);
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      expect(deck.index, i + 2);
      maxRo = math.max(maxRo, _totalSceneRenderObjects(tester));
      maxMounted = math.max(maxMounted, _mountedItems(_queueList));
    }
    for (var i = 0; i < 4; i++) {
      await tester.tap(prevButton);
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      expect(deck.index, 10 - i);
    }
    for (final target in switchTargets) {
      await deck.jump(target);
      expect(deck.index, target);
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      maxRo = math.max(maxRo, _totalSceneRenderObjects(tester));
      maxMounted = math.max(maxMounted, _mountedItems(_queueList));
    }

    // Exercise Light -> Dark -> Light switch while playback is active.
    appearance.value = ThemeMode.dark;
    for (var f = 0; f < 6; f++) {
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
    }
    appearance.value = ThemeMode.light;
    await tester.pumpAndSettle();

    expectCurrentVisible();
    final settledRo = _totalSceneRenderObjects(tester);
    maxRo = math.max(maxRo, settledRo);
    maxMounted = math.max(maxMounted, _mountedItems(_queueList));
    expect(_mountedItems(_queueList), middleMounted);
    expect(
      settledRo,
      lessThan(middleRo + 300),
      reason: 'The same middle viewport must have bounded retained nodes',
    );
    await deck.jump(0);
    await tester.pumpAndSettle();
    expectCurrentVisible();
    expect(_mountedItems(_queueList), initialMounted);
    final finalRo = _totalSceneRenderObjects(tester);
    expect(maxMounted, inInclusiveRange(1, 80));
    expect(
      finalRo,
      lessThan(initialRo + 300),
      reason: 'Rapid switching must not leak AnimatedSwitcher or overlay nodes',
    );
    expect(deck.current, isNotNull);
    expect(tester.takeException(), isNull);

    final rssEnd = _currentRssMiB();
    reports.add(
      _ScenarioReport(
        name: 'S2: 12k 连续切歌与主题切换',
        samples: stats.count,
        p50Ms: stats.p50Ms,
        p95Ms: stats.p95Ms,
        maxMs: stats.maxMs,
        meanMs: stats.meanMs,
        boundedItems: 'max $maxMounted / $_kTrackCount',
        renderObjects: '$initialRo..$maxRo (end $finalRo)',
        rssMiB: rssEnd,
        rssDeltaMiB: rssEnd - rssStart,
        notes:
            '44 次连续切歌(按钮+跨万曲跳转)+日夜切换; '
            'QueuePage/List/隐藏曲库重建=0，曲目行重建=${switchRebuilds['CollectionTrackRow'] ?? 0}',
      ),
    );

    await deck.jump(1);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭播放队列').hitTestable());
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey(('library', ''))),
        matching: find.byWidgetPredicate(
          (w) =>
              w is CollectionTrackRow &&
              w.active &&
              w.playing &&
              w.track.path == deck.current!.path,
        ),
      ),
      findsOneWidget,
      reason: 'The previously hidden library must show the latest track',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'S3: Active word-by-word lyrics sweep & per-frame localized update isolation',
    (tester) async {
      final rssStart = _currentRssMiB();
      final env = await _mountRealApp(tester, catalog: catalog12k);
      final deck = env.deck;

      await _openWordLyricsInHome(
        tester,
        deck,
        catalog12k,
        initialPosition: const Duration(milliseconds: 2050),
      );

      final wordLyricFinder = find.byType(WordLyricText);
      expect(wordLyricFinder, findsOneWidget);
      // Confirm WordLyricText owns a RepaintBoundary for layer-isolated clips.
      expect(
        find.descendant(
          of: wordLyricFinder,
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );

      Rect activeClipBounds() {
        final clip = find.descendant(
          of: find.byType(WordLyricText),
          matching: find.byType(ClipPath),
        );
        return tester
            .widget<ClipPath>(clip)
            .clipper!
            .getClip(tester.getSize(clip))
            .getBounds();
      }

      // Warm up 3 position ticks so one-shot playback-history recording settles
      // before verifying steady-state per-frame rebuild isolation.
      for (var w = 0; w < 3; w++) {
        deck.position.value += _kFrameStep;
        await tester.pump(_kFrameStep);
      }

      // 1) Verify per-frame localized update isolation WITHIN a single line:
      //    advancing position within line 0 ([2000ms, 4000ms)) must NOT rebuild
      //    LyricsPage, _LyricsStreamView, _LyricLineRow, or WordLyricText.
      final activeWidgetBefore = tester.widget<WordLyricText>(wordLyricFinder);
      final initialWidth = activeClipBounds().width;
      final inLineRebuilds = await _recordDirtyRebuilds(() async {
        for (var f = 0; f < 30; f++) {
          deck.position.value += _kFrameStep;
          await tester.pump(_kFrameStep);
        }
      });
      final afterWidth = activeClipBounds().width;
      expect(afterWidth, greaterThan(initialWidth));
      expect(
        tester.widget<WordLyricText>(wordLyricFinder),
        same(activeWidgetBefore),
        reason: 'Active WordLyricText widget must stay identical during sweep',
      );
      expect(inLineRebuilds['LyricsPage'] ?? 0, 0);
      expect(inLineRebuilds['_LyricsStreamView'] ?? 0, 0);
      expect(inLineRebuilds['_LyricLineRow'] ?? 0, 0);
      expect(inLineRebuilds['WordLyricText'] ?? 0, 0);

      // 2) Uninstrumented Stopwatch timing across 120 frames covering multiple
      //    word sweeps and line transitions on the real Home+LyricsPage stage.
      final stats = _PerfStats('S3 Real LyricsPage Word Sweep');
      var minMountedLines = 1 << 30;
      var maxMountedLines = 0;
      var minRo = 1 << 30;
      var maxRo = 0;

      for (var frame = 0; frame < 120; frame++) {
        // Advance 32ms per frame so 120 frames cover ~3.84s (2 line changes +
        // continuous intra-word sweep across 12+ timed words).
        deck.position.value += const Duration(milliseconds: 32);
        stats.recordUs(await _pumpTimed(tester, _kFrameStep));
        if (frame % 10 == 0) {
          final mounted = _mountedItems(_lyricsStage);
          final ro = _totalSceneRenderObjects(tester);
          minMountedLines = math.min(minMountedLines, mounted);
          maxMountedLines = math.max(maxMountedLines, mounted);
          minRo = math.min(minRo, ro);
          maxRo = math.max(maxRo, ro);
        }
      }

      expect(
        maxMountedLines,
        inInclusiveRange(1, 45),
        reason:
            '120-line lyric ListView must keep mounted rows strictly bounded',
      );
      expect(tester.takeException(), isNull);

      final rssAfterStage = _currentRssMiB();
      reports.add(
        _ScenarioReport(
          name: 'S3a: 真实歌词页逐词扫亮',
          samples: stats.count,
          p50Ms: stats.p50Ms,
          p95Ms: stats.p95Ms,
          maxMs: stats.maxMs,
          meanMs: stats.meanMs,
          boundedItems:
              '$minMountedLines..$maxMountedLines / $_kLyricLineCount',
          renderObjects: '$minRo..$maxRo',
          rssMiB: rssAfterStage,
          rssDeltaMiB: rssAfterStage - rssStart,
          notes: '句内扫亮 0 次 LyricsPage/WordLyricText 重建; 跨句正常推进',
        ),
      );

      // 3) Isolated WordLyricText micro-benchmark at 120Hz cadence (8.33ms/frame):
      //    proves zero widget rebuilds across 180 continuous frames with wrapping.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      final isolatedDeck = _SilentPerfDeck();
      addTearDown(isolatedDeck.dispose);
      await isolatedDeck.open(catalog12k.take(1).toList(), 0);
      await isolatedDeck.seek(const Duration(milliseconds: 2000));

      const wrappedLine = LyricLine(
        timeMs: 2000,
        text: '晨光落在你的肩上 Morning light drifts across the silent harbor',
        words: [
          LyricWord(text: '晨光', startMs: 2000, endMs: 2300),
          LyricWord(text: '落在', startMs: 2340, endMs: 2640),
          LyricWord(text: '你的', startMs: 2680, endMs: 2980),
          LyricWord(text: '肩上 ', startMs: 3020, endMs: 3320),
          LyricWord(text: 'Morning ', startMs: 3360, endMs: 3700),
          LyricWord(text: 'light ', startMs: 3740, endMs: 4040),
          LyricWord(text: 'drifts ', startMs: 4080, endMs: 4380),
          LyricWord(text: 'across ', startMs: 4420, endMs: 4740),
          LyricWord(text: 'the ', startMs: 4780, endMs: 4980),
          LyricWord(text: 'silent ', startMs: 5020, endMs: 5340),
          LyricWord(text: 'harbor', startMs: 5380, endMs: 5750),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 260,
              child: DefaultTextStyle(
                style: const TextStyle(fontSize: 22, height: 1.38),
                child: WordLyricText(
                  line: wrappedLine,
                  deck: isolatedDeck,
                  highlight: Colors.teal,
                  baseColor: Colors.grey,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Verify 0 dirty widget rebuilds during continuous 120Hz sweep.
      final microRebuilds = await _recordDirtyRebuilds(() async {
        for (var i = 0; i < 30; i++) {
          isolatedDeck.position.value += _k120HzFrameStep;
          await tester.pump(_k120HzFrameStep);
        }
      });
      expect(
        microRebuilds,
        isEmpty,
        reason: 'WordLyricText clip sweep must trigger zero widget rebuilds',
      );

      final microStats = _PerfStats('S3b Isolated WordLyricText 120Hz');
      for (var i = 0; i < 180; i++) {
        isolatedDeck.position.value += _k120HzFrameStep;
        microStats.recordUs(await _pumpTimed(tester, _k120HzFrameStep));
      }
      expect(tester.takeException(), isNull);

      final rssEnd = _currentRssMiB();
      reports.add(
        _ScenarioReport(
          name: 'S3b: 逐词组件 120Hz 离屏基准',
          samples: microStats.count,
          p50Ms: microStats.p50Ms,
          p95Ms: microStats.p95Ms,
          maxMs: microStats.maxMs,
          meanMs: microStats.meanMs,
          boundedItems: '1 active line (wrapped)',
          renderObjects: '${_totalSceneRenderObjects(tester)}',
          rssMiB: rssEnd,
          rssDeltaMiB: rssEnd - rssAfterStage,
          notes: '连续扫亮期间 0 次 Widget 重建 (纯 ClipPath 重绘)',
        ),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'S4: Manual lyrics dragging, browse detachment & return-to-active',
    (tester) async {
      final rssStart = _currentRssMiB();
      final env = await _mountRealApp(tester, catalog: catalog12k);
      final deck = env.deck;

      await _openWordLyricsInHome(
        tester,
        deck,
        catalog12k,
        initialPosition: const Duration(milliseconds: 6200),
      );

      final listRect = _listRect(tester, _lyricsStage);
      final dragCenter = listRect.center;

      final stats = _PerfStats('S4 Lyrics Manual Drag');
      var minMounted = 1 << 30;
      var maxMounted = 0;
      var minRo = 1 << 30;
      var maxRo = 0;

      // Drag downward through the 120-line lyric stream while playback clock
      // keeps advancing (must detach auto-follow and never fight user drag).
      final gesture = await tester.startGesture(dragCenter);
      for (var step = 0; step < 40; step++) {
        await gesture.moveBy(const Offset(0, -65));
        deck.position.value += _kFrameStep;
        stats.recordUs(await _pumpTimed(tester, _kFrameStep));
        if (step % 5 == 0) {
          final mounted = _mountedItems(_lyricsStage);
          final ro = _totalSceneRenderObjects(tester);
          minMounted = math.min(minMounted, mounted);
          maxMounted = math.max(maxMounted, mounted);
          minRo = math.min(minRo, ro);
          maxRo = math.max(maxRo, ro);
        }
      }
      await gesture.up();
      for (var settle = 0; settle < 6; settle++) {
        deck.position.value += _kFrameStep;
        stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      }

      final offsetAfterManualDrag = _listPosition(_lyricsStage).pixels;
      expect(offsetAfterManualDrag, greaterThan(400));

      // Advance across a lyric line boundary while user is browsing: scroll
      // position must remain under user control and "回到当前行" must be usable.
      deck.position.value = const Duration(milliseconds: 8500);
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      expect(
        (_listPosition(_lyricsStage).pixels - offsetAfterManualDrag).abs(),
        lessThan(250),
      );

      final returnPill = find
          .descendant(of: _lyricsStage, matching: find.byTooltip('回到当前行'))
          .hitTestable();
      expect(returnPill, findsOneWidget);
      await tester.tap(returnPill);
      for (var f = 0; f < 10; f++) {
        stats.recordUs(await _pumpTimed(tester, _kFrameStep));
      }
      await tester.pumpAndSettle();

      // Returning to active line moves back near the top-active region.
      expect(returnPill, findsNothing);
      expect(
        find
            .descendant(
              of: _lyricsStage,
              matching: find.byWidgetPredicate(
                (w) => w is WordLyricText && w.line.timeMs == 8000,
              ),
            )
            .hitTestable(),
        findsOneWidget,
        reason: 'The active word-synced line must be onscreen after return',
      );
      expect(
        _listPosition(_lyricsStage).pixels,
        lessThan(offsetAfterManualDrag),
      );
      expect(maxMounted, inInclusiveRange(1, 45));
      expect(tester.takeException(), isNull);

      final rssEnd = _currentRssMiB();
      reports.add(
        _ScenarioReport(
          name: 'S4: 歌词手动拖动与回位',
          samples: stats.count,
          p50Ms: stats.p50Ms,
          p95Ms: stats.p95Ms,
          maxMs: stats.maxMs,
          meanMs: stats.meanMs,
          boundedItems: '$minMounted..$maxMounted / $_kLyricLineCount',
          renderObjects: '$minRo..$maxRo',
          rssMiB: rssEnd,
          rssDeltaMiB: rssEnd - rssStart,
          notes: '拖动脱离自动跟随+时钟并行推进+回到当前行正常',
        ),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('S5: Home playback position tick localized rebuild isolation', (
    tester,
  ) async {
    final rssStart = _currentRssMiB();
    final env = await _mountRealApp(tester, catalog: catalog12k);
    final deck = env.deck;

    await deck.open(catalog12k, 0);
    await tester.pumpAndSettle();
    await _openQueue(tester);

    // Warm up 3 position ticks so one-shot history recording settles before
    // verifying steady-state per-frame rebuild isolation.
    for (var w = 0; w < 3; w++) {
      deck.position.value += _kFrameStep;
      await tester.pump(_kFrameStep);
    }

    // Verify that advancing deck.position does NOT rebuild Home, ListView, or
    // inactive _TrackRow items — only localized position listeners rebuild.
    const checkFrames = 20;
    final rebuilds = await _recordDirtyRebuilds(() async {
      for (var i = 0; i < checkFrames; i++) {
        deck.position.value += _kFrameStep;
        await tester.pump(_kFrameStep);
      }
    });
    expect(rebuilds['Home'] ?? 0, 0);
    expect(rebuilds['QueuePage'] ?? 0, 0);
    expect(rebuilds['ListView'] ?? 0, 0);
    expect(rebuilds['ReorderableListView'] ?? 0, 0);
    expect(rebuilds['_TrackRow'] ?? 0, 0);
    expect(rebuilds['CollectionTrackRow'] ?? 0, 0);
    final totalRebuilds = rebuilds.values.fold<int>(0, (a, b) => a + b);
    final avgRebuildsPerFrame = totalRebuilds / checkFrames;
    expect(
      avgRebuildsPerFrame,
      lessThan(60),
      reason: 'Per-frame position ticks must stay localized, not scale with 12k tracks',
    );

    // Uninstrumented 60-frame timing pass for steady playback position ticks.
    final stats = _PerfStats('S5 Home Position Ticks');
    for (var i = 0; i < 60; i++) {
      deck.position.value += _kFrameStep;
      stats.recordUs(await _pumpTimed(tester, _kFrameStep));
    }
    final mounted = _mountedItems(_queueList);
    final ro = _totalSceneRenderObjects(tester);
    expect(mounted, inInclusiveRange(1, 80));
    expect(tester.takeException(), isNull);

    final rssEnd = _currentRssMiB();
    reports.add(
      _ScenarioReport(
        name: 'S5: 主界面播放时钟局部更新',
        samples: stats.count,
        p50Ms: stats.p50Ms,
        p95Ms: stats.p95Ms,
        maxMs: stats.maxMs,
        meanMs: stats.meanMs,
        boundedItems: '$mounted / $_kTrackCount',
        renderObjects: '$ro',
        rssMiB: rssEnd,
        rssDeltaMiB: rssEnd - rssStart,
        notes:
            'Home/QueuePage/Row 重建=0; '
            '均帧局部重建 ${avgRebuildsPerFrame.toStringAsFixed(1)} 个元素',
      ),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'S6: Accessibility degradation (disableAnimations + active Semantics)',
    (tester) async {
      final rssStart = _currentRssMiB();
      final semantics = tester.ensureSemantics();
      try {
        final env = await _mountRealApp(
          tester,
          catalog: catalog12k,
          disableAnimations: true,
        );
        final deck = env.deck;

        // Verify Motion tokens degrade to zero duration across the real Home tree.
        final homeContext = tester.element(find.byType(Scaffold).first);
        expect(Motion.reduced(homeContext), isTrue);
        expect(Motion.duration(homeContext, Motion.smooth), Duration.zero);
        expect(Motion.duration(homeContext, Motion.ambient), Duration.zero);

        await _openWordLyricsInHome(
          tester,
          deck,
          catalog12k,
          initialPosition: const Duration(milliseconds: 2050),
        );

        // Verify WordLyricText schedules zero transient animation callbacks under
        // reduced motion and advances by whole timed word units.
        expect(tester.binding.transientCallbackCount, 0);
        final clipFinder = find.descendant(
          of: find.byType(WordLyricText),
          matching: find.byType(ClipPath),
        );
        double clipWidth() => tester
            .widget<ClipPath>(clipFinder)
            .clipper!
            .getClip(tester.getSize(clipFinder))
            .getBounds()
            .width;

        // Confirm overlay uses ExcludeSemantics so screen readers never double-read.
        expect(
          find.descendant(
            of: find.byType(WordLyricText),
            matching: find.byType(ExcludeSemantics),
          ),
          findsOneWidget,
        );
        // Active lyric line exposes selected Semantics within LyricsPage.
        expect(
          find.descendant(
            of: find.byType(LyricsPage),
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.selected == true,
            ),
          ),
          findsOneWidget,
        );

        final firstWordWidth = clipWidth();
        expect(firstWordWidth, greaterThan(0));
        // Moving within the same word [2000, 2240] must hold the whole word width.
        await deck.seek(const Duration(milliseconds: 2180));
        await tester.pump();
        expect(clipWidth(), firstWordWidth);
        expect(tester.binding.transientCallbackCount, 0);

        // Entering next word (startMs=2280) jumps cleanly to include second word.
        await deck.seek(const Duration(milliseconds: 2300));
        await tester.pump();
        expect(clipWidth(), greaterThan(firstWordWidth));
        expect(tester.binding.transientCallbackCount, 0);

        // Measure reduced-motion + semantics-enabled frame timings across clock
        // ticks within the active line (verifying zero continuous tickers), a
        // line boundary jump, track switches, and theme flips.
        final stats = _PerfStats('S6 Reduced Motion + Semantics');
        for (var i = 0; i < 30; i++) {
          deck.position.value += const Duration(milliseconds: 40);
          stats.recordUs(await _pumpTimed(tester, _kFrameStep));
          expect(
            tester.binding.transientCallbackCount,
            0,
            reason: 'Reduced motion must not schedule continuous tickers',
          );
        }

        // Cross into the next lyric line under reduced motion.
        deck.position.value = const Duration(milliseconds: 4200);
        stats.recordUs(await _pumpTimed(tester, _kFrameStep));

        for (var i = 0; i < 10; i++) {
          await deck.step(1);
          stats.recordUs(await _pumpTimed(tester, _kFrameStep));
        }
        appearance.value = ThemeMode.dark;
        stats.recordUs(await _pumpTimed(tester, _kFrameStep));
        appearance.value = ThemeMode.light;
        stats.recordUs(await _pumpTimed(tester, _kFrameStep));

        // Allow debounced lyric fetch for the final track to complete cleanly.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        final mounted = _mountedItems(_lyricsStage);
        final ro = _totalSceneRenderObjects(tester);
        expect(mounted, inInclusiveRange(1, 45));
        expect(tester.takeException(), isNull);

        final rssEnd = _currentRssMiB();
        reports.add(
          _ScenarioReport(
            name: 'S6: 无障碍降级与语义树',
            samples: stats.count,
            p50Ms: stats.p50Ms,
            p95Ms: stats.p95Ms,
            maxMs: stats.maxMs,
            meanMs: stats.meanMs,
            boundedItems: '$mounted / $_kLyricLineCount',
            renderObjects: '$ro',
            rssMiB: rssEnd,
            rssDeltaMiB: rssEnd - rssStart,
            notes: 'disableAnimations=true, transientCallbacks=0, Semantics 启用',
          ),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      } finally {
        semantics.dispose();
      }
    },
  );
}
