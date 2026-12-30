import 'dart:ui' show PointerDeviceKind;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/main.dart';
import 'package:xl_music/src/appearance.dart';
import 'package:xl_music/src/collection_page.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/lyrics_page.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/queue_page.dart';
import 'package:xl_music/src/sources.dart';
import 'package:xl_music/src/track_art.dart';

// Valid 1x1 teal PNG for deterministic embedded-cover rendering tests.
final Uint8List _validPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

LibraryTrack _makeTrack(
  int n, {
  String? title,
  String? artist,
  String? album,
  int durationMs = 200000,
}) => LibraryTrack(
  path: '/music/track_$n.flac',
  title: title ?? '曲目 $n',
  artist: artist ?? '歌手 ${(n % 5) + 1}',
  album: album ?? '专辑 ${(n % 4) + 1}',
  durationMs: durationMs,
);

class _MemoryLibrary implements Library {
  _MemoryLibrary(List<LibraryTrack> initial) : files = [...initial];

  final List<LibraryTrack> files;

  @override
  Future<int?> pick({required bool folder}) async => 0;

  @override
  Future<void> remove(LibraryTrack track) async {
    files.removeWhere((t) => t.path == track.path);
  }

  @override
  Future<List<LibraryTrack>> search(String query, int offset, int limit) async {
    final q = query.trim().toLowerCase();
    final matched = q.isEmpty
        ? files
        : files
              .where(
                (t) =>
                    t.title.toLowerCase().contains(q) ||
                    t.artist.toLowerCase().contains(q) ||
                    t.album.toLowerCase().contains(q),
              )
              .toList();
    return matched.skip(offset).take(limit).toList();
  }
}

class _TestDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    if (tracks.isEmpty) {
      index = 0;
      playing = false;
      duration = Duration.zero;
      position.value = Duration.zero;
      notifyListeners();
      return;
    }
    await jump(start);
  }

  @override
  Future<void> jump(int target) async {
    index = target;
    duration = Duration(milliseconds: current!.durationMs);
    position.value = Duration.zero;
    playing = true;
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

Widget _appShell(_MemoryLibrary library, _TestDeck deck) => ProviderScope(
  overrides: [
    servicesProvider.overrideWith(
      (ref) async => (
        library: library,
        deck: deck,
        sources: SourceStore(Directory.systemTemp),
      ),
    ),
  ],
  child: const MusicApp(lyricProviders: <LyricProvider>[]),
);

void main() {
  tearDown(() {
    TrackArt.defaultLoader = (track) async => null;
    TrackArt.clearCache();
    appearance.value = ThemeMode.light;
  });

  testWidgets(
    'local music header paints three equally tall action buttons',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(_appShell(_MemoryLibrary([_makeTrack(0)]), deck));
      await tester.pumpAndSettle();

      Finder bodyOf(Finder button, Type type) =>
          find.descendant(of: button, matching: find.byType(type)).first;
      final play = bodyOf(find.widgetWithText(FilledButton, '播放全部'), Material);
      final importButton = bodyOf(find.byTooltip('添加音乐'), AnimatedContainer);
      final reload = bodyOf(
        find.widgetWithText(OutlinedButton, '重新载入'),
        Material,
      );

      void expectSameHeight() {
        final surfaces = [
          play,
          importButton,
          reload,
        ].map(tester.getRect).toList();
        for (final surface in surfaces) {
          expect(surface.height, closeTo(40, 0.01));
          expect(surface.top, closeTo(surfaces.first.top, 0.01));
          expect(surface.bottom, closeTo(surfaces.first.bottom, 0.01));
        }
      }

      expectSameHeight();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(importButton));
      await tester.pumpAndSettle();
      expectSameHeight();
      await mouse.removePointer();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'M03 & M10: play-all & row-click cross pagination boundary with lazy list',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 140 tracks > Catalog.pageSize (100)
      final tracks = [
        for (var i = 0; i < 140; i++)
          _makeTrack(
            i,
            title: i < 115 ? '星海 $i' : '暮色 $i',
            artist: '织梦乐队',
            album: '远航',
          ),
      ];
      final library = _MemoryLibrary(tracks);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(_appShell(library, deck));
      await tester.pumpAndSettle();

      // Show the exact library total while building only the visible rows.
      expect(find.text('140 首'), findsOneWidget);
      final builtRows = tester.widgetList(find.byType(CollectionTrackRow));
      expect(builtRows.length, lessThan(35));

      // Play All fetches ALL 140 tracks across pages.
      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(deck.tracks.length, 140);
      expect(deck.index, 0);
      expect(deck.current?.title, '星海 0');

      // Filter search to 115 matching tracks (> pageSize), click row #2.
      await tester.tap(find.byTooltip('筛选本地音乐'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '星海');
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pumpAndSettle();
      expect(find.text('115 首'), findsOneWidget);

      await tester.tap(find.text('星海 2'));
      await tester.pumpAndSettle();
      expect(deck.tracks.length, 115);
      expect(deck.index, 2);
      expect(deck.current?.title, '星海 2');

      // Clear search, load page 2 via '加载更多', click a page-2 track (#105)
      // and verify exact cross-page index 105 out of 140.
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('加载更多'),
        600,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.text('加载更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加载更多'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('星海 105'),
        500,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.text('星海 105'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('星海 105'));
      await tester.pumpAndSettle();
      expect(deck.tracks.length, 140);
      expect(deck.index, 105);
      expect(deck.current?.title, '星海 105');

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'M03 contract: silent cancel on CatalogRequestCancelled and missing anchor path',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Case 1: Slow page-2 search superseded by a newer filter -> CatalogRequestCancelled
      final gate = Completer<void>();
      final tracks = [
        for (var i = 0; i < 120; i++)
          _makeTrack(i, title: i < 110 ? '海风 $i' : '山岚 $i'),
      ];
      final library = _GatedLibrary(tracks, page2Gate: gate);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(_appShell(library, deck));
      await tester.pumpAndSettle();

      // Trigger Play All (blocks on page 2 inside allTracks())
      await tester.tap(find.text('播放全部'));
      await tester.pump();

      // User starts typing a new search before page 2 completes -> cancels allTracks()
      await tester.tap(find.byTooltip('筛选本地音乐'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '山岚');
      gate.complete();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pumpAndSettle();

      // Must cancel silently: deck stays idle and no error snackbar appears.
      expect(deck.tracks, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('山岚 110'), findsOneWidget);

      // Case 2: Clicked track disappears before allTracks() finishes -> MUST NOT play index 0!
      library.dropPathOnNextSearch = tracks[110].path;
      await tester.tap(find.text('山岚 110'));
      await tester.pumpAndSettle();
      expect(deck.tracks, isEmpty);
      expect(deck.current, isNull);
      expect(find.byType(SnackBar), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'M04: four play modes, playNext, queue remove, reorder, and clearQueue',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final t0 = _makeTrack(0, title: '晨光', artist: '林浅', album: '清晨');
      final t1 = _makeTrack(1, title: '微风', artist: '林浅', album: '清晨');
      final t2 = _makeTrack(2, title: '雨夜', artist: '陈澄', album: '夜色');
      final library = _MemoryLibrary([t0, t1, t2]);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(_appShell(library, deck));
      await tester.pumpAndSettle();

      // Start playing t0
      await tester.tap(find.text('晨光'));
      await tester.pumpAndSettle();
      expect(deck.tracks.map((e) => e.title), ['晨光', '微风', '雨夜']);

      await deck.seek(const Duration(seconds: 12));
      await tester.tap(find.byTooltip('暂停「晨光」'));
      await tester.pumpAndSettle();
      expect(deck.playing, isFalse);
      await tester.tap(find.byTooltip('播放「晨光」'));
      await tester.pumpAndSettle();
      expect(deck.playing, isTrue);
      expect(deck.position.value, const Duration(seconds: 12));
      expect(deck.tracks.map((e) => e.title), ['晨光', '微风', '雨夜']);

      // The mode menu opens above its trigger and supports direct selection.
      expect(deck.mode, PlayMode.sequential);
      final modeButton = find.byKey(const ValueKey('transport-play-mode'));
      Finder menuLabel(String label) => find.text(label);
      expect(menuLabel('顺序播放'), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      Future<void> hover(Finder trigger) async {
        await mouse.moveTo(const Offset(1, 1));
        await tester.pumpAndSettle();
        await mouse.moveTo(tester.getCenter(trigger));
        await tester.pump(const Duration(milliseconds: 160));
        await tester.pumpAndSettle();
      }

      for (final (name, mode) in [
        ('随机播放', PlayMode.shuffle),
        ('列表循环', PlayMode.repeatAll),
        ('单曲循环', PlayMode.repeatOne),
        ('顺序播放', PlayMode.sequential),
      ]) {
        final previous = deck.mode;
        await hover(modeButton);
        expect(deck.mode, previous);
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
        expect(
          tester.getBottomRight(menuLabel('随机播放')).dy,
          lessThan(tester.getTopLeft(modeButton).dy),
        );
        await mouse.moveTo(tester.getCenter(menuLabel(name)));
        await tester.pump(const Duration(milliseconds: 230));
        expect(menuLabel(name), findsOneWidget);
        await tester.tap(menuLabel(name));
        await tester.pumpAndSettle();
        expect(deck.mode, mode);
      }

      // Play next (插播) t2 right after t0
      final playNextButtons = find.byTooltip('下一首播放');
      await tester.tap(playNextButtons.at(2));
      await tester.pumpAndSettle();
      expect(deck.tracks.map((e) => e.title), ['晨光', '雨夜', '微风', '雨夜']);

      // Open the queue over the current library.
      await tester.tap(find.byTooltip('打开播放队列'));
      await tester.pumpAndSettle();
      final queue = find.byType(QueuePage);
      expect(queue, findsOneWidget);
      expect(find.text('本地音乐'), findsNothing);

      // Change play mode from Queue mode selector
      await hover(find.byKey(const ValueKey('queue-play-mode')));
      await tester.tap(find.text('单曲循环').last);
      await tester.pumpAndSettle();
      expect(deck.mode, PlayMode.repeatOne);
      await mouse.removePointer();

      // Remove duplicate last track via removeAt
      await tester.tap(find.byTooltip('移出队列').last);
      await tester.pumpAndSettle();
      expect(deck.tracks.map((e) => e.title), ['晨光', '雨夜', '微风']);

      // Reorder via ReorderableListView.onReorderItem callback (move index 2 -> 0)
      final reorderList = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      reorderList.onReorderItem!(2, 0);
      await tester.pumpAndSettle();
      expect(deck.tracks.map((e) => e.title), ['微风', '晨光', '雨夜']);
      expect(deck.current?.title, '晨光');

      // In the queue, an existing occurrence moves after the current song.
      final art = find.descendant(
        of: queue,
        matching: find.byWidgetPredicate(
          (widget) => widget is TrackArt && widget.track.title == '微风',
        ),
      );
      final originalCover = tester.state(art);
      await tester.tap(find.byTooltip('下一首播放').first);
      await tester.pump();
      expect(find.byKey(const ValueKey('queue-next-flight')), findsOneWidget);
      // A painted snapshot must not remove or duplicate the real song for
      // assistive technologies during the move.
      expect(find.bySemanticsLabel(RegExp('微风')), findsOneWidget);
      expect(tester.state(art), same(originalCover));
      await tester.pumpAndSettle();
      expect(tester.state(art), same(originalCover));
      expect(deck.tracks.map((e) => e.title), ['晨光', '微风', '雨夜']);
      expect(deck.current?.title, '晨光');

      // Hovering opens song options without duplicating visible row actions.
      final options = find.descendant(
        of: queue,
        matching: find.byKey(const ValueKey('song-options')),
      );
      final menuMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await menuMouse.addPointer(location: tester.getCenter(options.first));
      await tester.pump(const Duration(milliseconds: 140));
      await tester.pumpAndSettle();
      expect(find.text('下一首播放'), findsNothing);
      expect(find.text('取消收藏'), findsNothing);
      await tester.tap(find.text('下移一位'));
      await menuMouse.removePointer();
      await tester.pumpAndSettle();
      expect(deck.tracks.map((e) => e.title), ['微风', '晨光', '雨夜']);

      // Clear queue
      await tester.tap(find.byTooltip('清空队列'));
      await tester.pumpAndSettle();
      expect(deck.tracks, isEmpty);
      expect(find.text('播放歌曲后，队列会显示在这里'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'next action scrolls back to the playing row from a distant row',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1190, 650);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final tracks = List.generate(42, _makeTrack);
      final deck = _TestDeck();
      addTearDown(deck.dispose);
      await deck.open(tracks, 2);
      await tester.pumpWidget(_appShell(_MemoryLibrary(tracks), deck));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开播放队列'));
      await tester.pumpAndSettle();
      final list = find.byKey(const ValueKey('play_queue_reorder_list'));
      final controller = tester
          .widget<ReorderableListView>(list)
          .scrollController!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final start = controller.offset;
      final lastRow = find
          .descendant(of: list, matching: find.byTooltip('下一首播放'))
          .last;
      await tester.tap(lastRow);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(find.byKey(const ValueKey('queue-next-flight')), findsOneWidget);
      expect(controller.offset, lessThan(start));
      await tester.pumpAndSettle();
      expect(deck.tracks[3], same(tracks.last));
      expect(deck.current, same(tracks[2]));
      expect(deck.tracks, hasLength(tracks.length));
      expect(controller.offset, lessThan(180));
    },
  );

  testWidgets(
    'M15: favorites and full local playlist CRUD, reorder, and track management',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 820);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final t0 = _makeTrack(0, title: '山海', artist: '青禾', album: '旅途');
      final t1 = _makeTrack(1, title: '晚风', artist: '青禾', album: '旅途');
      final t2 = _makeTrack(2, title: '灯塔', artist: '白屿', album: '港湾');
      final library = _MemoryLibrary([t0, t1, t2]);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(_appShell(library, deck));
      await tester.pumpAndSettle();

      // Favorite t0 from local library row
      await tester.tap(find.byTooltip('收藏').first);
      await tester.pumpAndSettle();

      // Open Favorites tab
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await tester.pumpAndSettle();
      expect(find.text('山海'), findsOneWidget);
      expect(find.text('晚风'), findsNothing);

      // Play from Favorites
      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(deck.current?.title, '山海');

      // Switch to Playlists tab
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await tester.pumpAndSettle();
      expect(find.text('还没有本地歌单'), findsOneWidget);

      // Create playlist 1
      await tester.tap(find.text('新建歌单').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '晨间轻音');
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();
      expect(find.text('晨间轻音'), findsOneWidget);

      // Create playlist 2
      await tester.tap(find.text('新建歌单').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '深夜爵士');
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();
      expect(find.text('深夜爵士'), findsOneWidget);

      // Rename first playlist -> '清晨民谣'
      await tester.tap(find.byTooltip('歌单选项').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '清晨民谣');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('清晨民谣'), findsOneWidget);
      expect(find.text('晨间轻音'), findsNothing);

      final first = find.text('清晨民谣');
      final second = find.text('深夜爵士');
      final drag = await tester.startGesture(tester.getCenter(first));
      await tester.pump(const Duration(milliseconds: 550));
      await drag.moveTo(tester.getCenter(second));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(tester.getCenter(second).dx, lessThan(tester.getCenter(first).dx));

      // Open '清晨民谣' detail
      await tester.tap(find.text('清晨民谣'));
      await tester.pumpAndSettle();
      expect(find.text('返回歌单'), findsOneWidget);

      // Add tracks via picker dialog
      await tester.tap(find.text('添加歌曲').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('山海').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('灯塔').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('灯塔'), findsOneWidget);

      // Reorder tracks inside playlist (move index 1 -> 0)
      final trackReorder = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      trackReorder.onReorderItem!(1, 0);
      await tester.pumpAndSettle();

      // Play playlist from detail -> first track should now be '灯塔'
      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(deck.current?.title, '灯塔');
      expect(deck.tracks.map((e) => e.title), ['灯塔', '山海']);

      // Remove one track from playlist
      await tester.tap(find.byTooltip('从歌单移除').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 首歌曲'), findsOneWidget);

      // Delete playlist with confirmation (library untouched)
      await tester.tap(find.byTooltip('删除歌单'));
      await tester.pumpAndSettle();
      expect(find.textContaining('不会移除本地曲库'), findsOneWidget);
      await tester.tap(find.text('删除歌单'));
      await tester.pumpAndSettle();
      expect(find.text('清晨民谣'), findsNothing);
      expect(find.text('深夜爵士'), findsOneWidget);
      expect(library.files.length, 3);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'M16: real embedded cover rendering, fallback to RecordArt, albums & artists browse',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 820);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final withCover = _makeTrack(
        10,
        title: '有封面曲',
        artist: '星澜',
        album: '极光集',
      );
      final noCover = _makeTrack(11, title: '无封面曲', artist: '云野', album: '雾林');

      var coverCalls = 0;
      TrackArt.defaultLoader = (track) async {
        coverCalls++;
        if (track.path == withCover.path) return _validPng;
        return null;
      };

      final library = _MemoryLibrary([withCover, noCover]);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(_appShell(library, deck));
      await tester.pumpAndSettle();

      // Track with embedded cover renders Image; track without falls back to RecordArt.
      final embeddedImages = find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith('cover_'),
      );
      expect(embeddedImages, findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CollectionTrackRow),
          matching: find.byType(RecordArt),
        ),
        findsOneWidget,
      );
      final idleSleeve = find.descendant(
        of: find.byKey(const ValueKey('fixed-playing-art')),
        matching: find.byType(RecordArt),
      );
      expect(idleSleeve, findsOneWidget);
      expect(coverCalls, 2);

      // The transport and fixed shelf reuse the embedded cover from the cache.
      await tester.tap(find.text('有封面曲'));
      await tester.pumpAndSettle();
      expect(idleSleeve, findsNothing);
      expect(embeddedImages, findsNWidgets(4));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('fixed-playing-art')),
          matching: embeddedImages,
        ),
        findsNWidgets(2),
      );
      expect(coverCalls, 2);

      // Switch to Lyrics page -> real cover rendered on Lyrics stage too!
      await tester.tap(find.byTooltip('查看歌词'));
      await tester.pumpAndSettle();
      expect(find.byType(LyricsPage), findsOneWidget);
      expect(
        find.descendant(of: find.byType(LyricsPage), matching: embeddedImages),
        findsNWidgets(2),
      );

      await tester.tap(find.byTooltip('收起播放页'));
      await tester.pumpAndSettle();
      // Browse Albums -> displays clean album/artist from first track (never composite key)
      await tester.tap(find.byKey(const ValueKey('nav-library')));
      await tester.pumpAndSettle();
      final libraryViews = find.byKey(const ValueKey('local-library-view'));
      await tester.tap(
        find.descendant(of: libraryViews, matching: find.text('专辑')),
      );
      await tester.pumpAndSettle();
      expect(find.text('极光集'), findsOneWidget);
      expect(find.text('雾林'), findsOneWidget);
      expect(find.textContaining('2:星澜'), findsNothing);
      expect(find.textContaining('2:云野'), findsNothing);

      // Drill down into album & play all
      await tester.tap(find.text('雾林'));
      await tester.pumpAndSettle();
      expect(find.text('返回专辑'), findsOneWidget);
      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(deck.current?.title, '无封面曲');

      // Browse Artists -> drill down & play
      await tester.tap(
        find.descendant(of: libraryViews, matching: find.text('歌手')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(CollectionPage),
          matching: find.text('星澜'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(CollectionPage),
          matching: find.text('云野'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('星澜').first);
      await tester.pumpAndSettle();
      expect(find.text('返回歌手'), findsOneWidget);
      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(deck.current?.title, '有封面曲');

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'M16: LyricsPage falls back cleanly to RecordArt when cover is null',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 750);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TrackArt.defaultLoader = (_) async => null;
      final deck = _TestDeck();
      await deck.open([
        _makeTrack(1, title: '月光', artist: '林深', album: '夜'),
      ], 0);
      final controller = LyricsController(
        deck,
        providers: const [],
        debounce: Duration.zero,
      );
      addTearDown(deck.dispose);
      addTearDown(controller.dispose);
      await controller.initialized;

      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(body: LyricsPage(controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsNothing);
      expect(find.byType(RecordArt), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'M17: recently played history single delete, toggle off/on, and clear all',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final t0 = _makeTrack(0, title: '春风', artist: '阿肆', album: '季节');
      final t1 = _makeTrack(1, title: '夏雨', artist: '阿肆', album: '季节');
      final library = _MemoryLibrary([t0, t1]);
      final deck = _TestDeck();
      final store = CollectionStore(null, deck, library);
      addTearDown(deck.dispose);
      addTearDown(store.dispose);
      await store.load();

      // Advance playback clock in realistic <750ms increments so CollectionStore records history
      await deck.open([t0, t1], 0);
      deck.position.value = const Duration(milliseconds: 250);
      deck.position.value = const Duration(milliseconds: 500);
      await tester.pump();
      await deck.jump(1);
      deck.position.value = const Duration(milliseconds: 250);
      deck.position.value = const Duration(milliseconds: 500);
      await tester.pump();
      expect(store.history.map((e) => e.title), ['夏雨', '春风']);

      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: CollectionPage(
                section: CollectionSection.history,
                store: store,
                deck: deck,
                wide: true,
                lowHeight: false,
                onPlayTracks: deck.open,
                onPlayNext: deck.playNext,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('夏雨'), findsOneWidget);
      expect(find.text('春风'), findsOneWidget);

      final older = find.byTooltip('播放「春风」');
      await tester.tap(older);
      await tester.pump();
      expect(store.history.map((e) => e.title), ['夏雨', '春风']);
      deck.position.value = const Duration(milliseconds: 250);
      deck.position.value = const Duration(milliseconds: 500);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final flight = find.byKey(const ValueKey('history-row-flight'));
      expect(flight, findsOneWidget);
      expect(store.history.map((e) => e.title), ['春风', '夏雨']);
      await tester.pumpAndSettle();
      expect(flight, findsNothing);
      expect(
        tester.getCenter(find.text('春风')).dy,
        lessThan(tester.getCenter(find.text('夏雨')).dy),
      );

      await tester.tap(find.byTooltip('删除此条记录').first);
      await tester.pumpAndSettle();
      expect(store.history.map((e) => e.title), ['夏雨']);
      expect(find.text('春风'), findsNothing);

      // Toggle history recording OFF
      expect(find.byType(Switch), findsNothing);
      await store.setHistoryEnabled(false);
      await tester.pumpAndSettle();
      expect(store.historyEnabled, isFalse);
      expect(find.textContaining('已暂停记录播放历史'), findsOneWidget);

      // Clear remaining history
      await tester.tap(find.text('清空记录'));
      await tester.pumpAndSettle();
      expect(store.history, isEmpty);

      // Toggle recording back ON
      await store.setHistoryEnabled(true);
      await tester.pumpAndSettle();
      expect(store.historyEnabled, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final size in const [
    Size(640, 460),
    Size(810, 480),
    Size(1080, 720),
    Size(1440, 900),
  ]) {
    testWidgets(
      'M10: responsive layout across all collection sections & themes at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tracks = [
          _makeTrack(0, title: '清风', artist: '林栖', album: '初夏'),
          _makeTrack(1, title: '薄雾', artist: '林栖', album: '初夏'),
        ];
        final library = _MemoryLibrary(tracks);
        final deck = _TestDeck();
        addTearDown(deck.dispose);

        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: size, disableAnimations: true),
            child: _appShell(library, deck),
          ),
        );
        await tester.pumpAndSettle();

        // Check brand on desktop widths & navigate all collection tabs
        if (size.width >= 800) {
          expect(find.bySemanticsLabel('XLMusic'), findsOneWidget);
        }
        for (final id in const [
          'favorites',
          'playlists',
          'history',
          'library',
        ]) {
          await tester.tap(find.byKey(ValueKey('nav-$id')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        for (final view in const ['专辑', '歌手']) {
          await tester.tap(find.text(view).first);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        // Switch to Night theme and check Queue + PluginHub (scroll sidebar on short desktop)
        appearance.value = ThemeMode.dark;
        await tester.pumpAndSettle();
        final queueEntry = find.byTooltip('打开播放队列');
        await tester.ensureVisible(queueEntry);
        await tester.tap(queueEntry);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('关闭播放队列'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('nav-settings')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const ValueKey('nav-plugins')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('nav-plugins')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'M10: prototypeItem scales cleanly with 1.5x accessibility textScaler on QueuePage',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tracks = [for (var i = 0; i < 40; i++) _makeTrack(i)];
      final library = _MemoryLibrary(tracks);
      final deck = _TestDeck();
      final store = CollectionStore(null, deck, library);
      addTearDown(deck.dispose);
      addTearDown(store.dispose);
      await store.load();
      await deck.open(tracks, 0);

      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(14),
              child: QueuePage(
                deck: deck,
                store: store,
                wide: false,
                lowHeight: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(CollectionTrackRow), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _GatedLibrary extends _MemoryLibrary {
  _GatedLibrary(super.initial, {required this.page2Gate});

  final Completer<void> page2Gate;
  String? dropPathOnNextSearch;

  @override
  Future<List<LibraryTrack>> search(String query, int offset, int limit) async {
    if (offset > 0 && !page2Gate.isCompleted) {
      await page2Gate.future;
    }
    final list = await super.search(query, offset, limit);
    final drop = dropPathOnNextSearch;
    if (drop != null) {
      dropPathOnNextSearch = null;
      return list.where((t) => t.path != drop).toList();
    }
    return list;
  }
}
