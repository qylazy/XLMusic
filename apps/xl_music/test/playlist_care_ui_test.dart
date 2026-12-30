import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/collection_page.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/playlist_actions.dart';
import 'package:xl_music/src/playlist_check_ui.dart';
import 'package:xl_music/src/playlist_health.dart';
import 'package:xl_music/src/queue_page.dart';
import 'package:xl_music/src/track_art.dart';
import 'package:xl_music/src/unified_music.dart';

import 'playlist_care_test.dart' show MemoryLibrary, TestDeck, song;
import 'review_frame.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestDeck deck;
  late CollectionStore store;
  late MemoryLibrary library;
  late GlobalKey frame;
  final a = song(0, title: '江南', artist: '林俊杰', album: '第二天堂');
  final b = song(1, title: '江南', artist: '林俊杰', album: '精选作品', ms: 210540);
  final c = song(2, title: '空白格', artist: '蔡健雅', album: 'Goodbye & Hello');
  final d = song(3, title: '积雨云', artist: '火车', album: '夏日');
  final e = song(4, title: '背对背拥抱', artist: '林俊杰', album: '100 天');
  final f = song(5, title: '背对背拥抱', artist: '林俊杰', album: '经典回顾', ms: 209942);
  final entries = [a, b, c, d, e, f];
  setUpAll(loadReviewFonts);
  Future<void> prepare() async {
    frame = GlobalKey();
    deck = TestDeck();
    library = MemoryLibrary([for (final row in entries) row.track]);
    store = CollectionStore(null, deck, library);
    final old = TrackArt.defaultLoader;
    TrackArt.defaultLoader = (_) async => null;
    await store.load();
    for (final row in entries) {
      await store.toggleFavorite(row.track);
    }
    addTearDown(() {
      store.dispose();
      deck.dispose();
      TrackArt.defaultLoader = old;
      TrackArt.clearCache();
    });
  }

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1040, 720),
    bool english = false,
    bool dark = false,
    double scale = 1,
    Widget? body,
    CollectionSection section = CollectionSection.favorites,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: AppLanguageScope(
          language: english ? AppLanguage.english : AppLanguage.chinese,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: musicTheme(
              dark ? Brightness.dark : Brightness.light,
              dark ? ThemeAccent.citrus : ThemeAccent.sky,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child:
                    body ??
                    CollectionPage(
                      section: section,
                      store: store,
                      deck: deck,
                      wide: size.width >= 800,
                      lowHeight: size.height < 550,
                      onPlayTracks: deck.open,
                      onPlayNext: deck.playNext,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String label) => find.byKey(ValueKey(label));
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'check favorites, preview one group, apply, undo, batch, play originals independently',
    (tester) async {
      await prepare();
      await mount(tester, dark: true);
      await captureReviewFrame(tester, frame, 'favorites');
      await tap(tester, key('check-list'));
      await captureReviewFrame(tester, frame, 'duplicates');
      expect(find.text('疑似重复  2'), findsOneWidget);
      await tap(tester, key('inspect-${a.key}'));
      await captureReviewFrame(tester, frame, 'compare');
      await tap(tester, key('use-${b.key}'));
      expect(store.versions, hasLength(1));
      expect(store.favorites, hasLength(6));
      await tap(tester, find.text('撤销'));
      expect(store.versions, isEmpty);
      await tap(tester, key('batch-versions'));
      expect(store.versions, isEmpty);
      await tap(tester, key('batch-versions'));
      expect(store.versions, hasLength(2));
      expect(store.favorites, hasLength(6));
      await captureReviewFrame(tester, frame, 'saved');
      await tap(tester, find.text('完成'));
      await tap(tester, find.text('播放全部'));
      expect(deck.tracks, [a.track, c.track, d.track, e.track]);
      expect(deck.mode, PlayMode.repeatAll);
      expect(deck.automaticSelection, isTrue);
      await tap(tester, find.byKey(ValueKey('fav_${b.key}')));
      expect(deck.current?.path, b.key);
      expect(store.favorites, hasLength(6));
    },
  );

  testWidgets(
    'file outside the library can be linked and restored without deleting the playlist',
    (tester) async {
      await prepare();
      library.items.remove(d.track);
      await store.refresh();
      await mount(tester);
      expect(key('locate-${d.key}'), findsOneWidget);
      await captureReviewFrame(tester, frame, 'missing-row');
      await tap(tester, key('locate-${d.key}'));
      expect(key('search-versions'), findsOneWidget);
      await tap(tester, find.byTooltip('关闭'));
      await tap(tester, find.text('播放全部'));
      expect(deck.tracks, isNot(contains(d.track)));
      await tap(tester, key('fav_${e.key}'));
      expect(deck.current, e.track);
      expect(deck.tracks, isNot(contains(d.track)));
      await tap(tester, key('check-list'));
      await captureReviewFrame(tester, frame, 'missing');
      expect(find.text('待处理  1'), findsOneWidget);
      await tap(tester, key('inspect-${d.key}'));
      await tester.enterText(key('search-versions'), '空白格');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      await captureReviewFrame(tester, frame, 'find-local');
      await tap(tester, key('use-${c.key}'));
      expect(store.versions, isEmpty);
      expect(find.text('确认关联'), findsOneWidget);
      await tap(tester, find.text('确认关联'));
      expect(store.versions, hasLength(1));
      await tap(tester, key('check-tab-2'));
      await tap(tester, find.text('恢复原样'));
      expect(store.versions, isEmpty);
      expect(store.inspectionRows().map((e) => e.key), contains(d.key));
    },
  );

  testWidgets(
    'repair preview finds moved files in the library without changing the original',
    (tester) async {
      await prepare();
      final copy = song(
        77,
        title: d.title,
        artist: d.artist,
        ms: d.track.durationMs + 250,
      );
      library.items
        ..remove(d.track)
        ..add(copy.track);
      await store.refresh();
      await mount(tester);
      await tap(tester, key('check-list'));
      expect(find.textContaining('1 首找到了相近版本'), findsOneWidget);
      expect(store.versions, isEmpty);
      await tap(tester, find.text('核对 1 首'));
      expect(store.versions, isEmpty);
      expect(deck.current, isNull);
      await captureReviewFrame(tester, frame, 'repair');
      await tap(tester, find.text('确认使用'));
      expect(store.versions.length, 1);
      expect(store.inspectionRows().map((e) => e.key), contains(d.key));
      expect(store.favorites, isNot(contains(copy.track)));
      await tap(tester, find.byTooltip('关闭'));
      await tap(tester, find.text('播放全部'));
      expect(deck.tracks, contains(copy.track));
      expect(deck.tracks, isNot(contains(d.track)));
    },
  );

  testWidgets(
    'rediscover only uses filtered rows, preserves active track and supports undo',
    (tester) async {
      await prepare();
      await deck.open([d.track, c.track, e.track], 0);
      await deck.playNext(f.track);
      await mount(tester);
      await tester.enterText(find.byType(TextField).first, '林俊杰');
      await tester.pumpAndSettle();
      final prior = deck.tracks;
      await tap(tester, key('rotate-list'));
      expect(deck.current, same(d.track));
      expect(deck.tracks, [d.track, f.track, a.track]);
      await tap(tester, find.text('撤销'));
      expect(deck.tracks, prior);
    },
  );

  testWidgets(
    'keep both copies in future passes and avoid starting a second decoder on inspection',
    (tester) async {
      await prepare();
      await mount(tester, english: true);
      await tap(tester, key('check-list'));
      await tap(tester, key('inspect-${a.key}'));
      await tap(tester, find.text('Keep separate'));
      expect(deck.current, isNull);
      expect(store.versions, hasLength(2));
      await tap(tester, find.byTooltip('Close'));
      await tap(tester, key('rotate-list'));
      expect(deck.tracks, hasLength(5));
      expect(deck.tracks, containsAll([a.track, b.track]));
      expect(deck.mode, PlayMode.sequential);
      expect(deck.playing, isTrue);
    },
  );

  testWidgets(
    'local playlist detail uses its own tracks and recovered original order',
    (tester) async {
      await prepare();
      await store.createPlaylist('早晨的风');
      final id = store.playlists.single.id;
      for (final item in [d, a, b]) {
        await store.addToPlaylist(id, item.track);
      }
      await mount(tester, section: CollectionSection.playlists);
      await tap(tester, find.text('早晨的风').first);
      await tap(tester, key('check-list'));
      expect(find.text('疑似重复  1'), findsOneWidget);
      await tap(tester, key('inspect-${a.key}'));
      await tap(tester, key('use-${b.key}'));
      await tap(tester, find.text('完成'));
      await tap(tester, find.text('播放全部'));
      expect(deck.tracks, [d.track, b.track]);
      expect(store.playlists.single.tracks, [d.track, a.track, b.track]);
    },
  );

  testWidgets(
    'missing playlist rows keep their position, move and remove cleanly',
    (tester) async {
      await prepare();
      await store.createPlaylist('调整顺序');
      final list = store.playlists.single.id;
      for (final row in [c, d, a]) {
        await store.addToPlaylist(list, row.track);
      }
      library.items.remove(d.track);
      await store.refresh();
      await mount(tester, section: CollectionSection.playlists);
      await tap(tester, find.text('调整顺序').first);
      expect(key('locate-${d.key}'), findsOneWidget);
      await tap(tester, key('pl_${list}_${a.key}'));
      expect(deck.tracks, [c.track, a.track]);
      expect(deck.current, a.track);
      await store.moveTrack(list, 1, 0, includeMissing: true);
      await tester.pumpAndSettle();
      expect(store.inspectionRows(playlistId: list).first.key, d.key);
      await tap(
        tester,
        find
            .descendant(
              of: key('missing-pl-$list-${d.key}'),
              matching: find.byType(IconButton),
            )
            .first,
      );
      expect(store.missingIn(store.playlists.single), 0);
      expect(store.playlists.single.tracks, [c.track, a.track]);
    },
  );

  testWidgets('tidy mixed queue from queue tools', (tester) async {
    await prepare();
    await deck.open([a.track, b.track, c.track, d.track], 0);
    await mount(
      tester,
      body: QueuePage(deck: deck, store: store, wide: true, lowHeight: false),
    );
    await tap(tester, find.byTooltip('少播重复，重排待播歌曲'));
    expect(deck.current, same(a.track));
    expect(deck.tracks, hasLength(3));
    expect(find.text('接下来 2 首'), findsOneWidget);
    await captureReviewFrame(tester, frame, 'upcoming');
    await tap(tester, find.text('撤销'));
    expect(deck.tracks, hasLength(4));
    expect(key('playlist-pass'), findsNothing);
  });

  testWidgets('finish only the planned tail, then explicitly reshuffle it', (
    tester,
  ) async {
    await prepare();
    await deck.open([a.track, b.track, c.track, d.track], 0);
    await mount(
      tester,
      dark: true,
      body: QueuePage(deck: deck, store: store, wide: true, lowHeight: false),
    );
    await tap(tester, find.byTooltip('少播重复，重排待播歌曲'));
    await deck.jump(1);
    await tester.pumpAndSettle();
    expect(find.text('本轮第 1 / 2 首'), findsOneWidget);
    await deck.jump(2);
    final last = deck.current;
    deck.ended(PlaybackEndReason.completed);
    await deck.toggle();
    await tester.pumpAndSettle();
    expect(deck.playing, isFalse);
    expect(find.text('这轮已结束'), findsOneWidget);
    await captureReviewFrame(tester, frame, 'pass-finished');
    await tap(tester, find.text('重新洗牌'));
    expect(deck.tracks.toSet(), {c.track, d.track});
    expect(deck.current, isNot(last));
    expect(deck.playing, isTrue);
    expect(find.text('本轮第 1 / 2 首'), findsOneWidget);
    await deck.playNext(a.track);
    await tester.pumpAndSettle();
    expect(key('playlist-pass'), findsNothing);
  });

  testWidgets(
    'incomplete duration requires explicit comparison and stays out of bulk and rotation',
    (tester) async {
      await prepare();
      final missing = song(82, title: c.title, artist: c.artist, ms: 0);
      library.items.add(missing.track);
      await store.refresh();
      final items = [c, missing];
      await mount(
        tester,
        body: PlaylistActions(
          store: store,
          label: 'partial',
          items: () => items,
        ),
      );
      await tap(tester, key('rotate-list'));
      expect(deck.tracks, hasLength(2));
      await tap(tester, key('check-list'));
      expect(find.textContaining('缺少时长，请试听核对'), findsOneWidget);
      expect(key('batch-versions'), findsNothing);
      await tap(tester, key('inspect-${c.key}'));
      await tap(tester, key('use-${c.key}'));
      expect(store.versions, isEmpty);
      await tap(tester, find.text('确认关联'));
      expect(store.versions, hasLength(1));
    },
  );

  testWidgets(
    'incomplete collection warns, disallows bulk changes and never implies full coverage',
    (tester) async {
      await prepare();
      await mount(
        tester,
        body: PlaylistActions(
          store: store,
          label: 'partial',
          items: () => entries,
          complete: false,
        ),
      );
      expect(
        tester.widget<OutlinedButton>(key('rotate-list')).onPressed,
        isNull,
      );
      await tap(tester, key('check-list'));
      expect(find.textContaining('仅检查已载入'), findsOneWidget);
      expect(key('batch-versions'), findsNothing);
      await store.toggleFavorite(e.track);
      await tester.pumpAndSettle();
      expect(find.text('曲库或账号已更改'), findsOneWidget);
      expect(find.text('江南'), findsNothing);
    },
  );

  for (final (width, height, scale) in [
    (390.0, 520.0, 1.0),
    (620.0, 430.0, 1.15),
    (820.0, 540.0, 1.2),
    (1280.0, 820.0, 1.0),
  ]) {
    testWidgets(
      'English check window and selection at $width × $height, $scale',
      (tester) async {
        await prepare();
        final rows = <MusicRow>[...entries];
        await mount(
          tester,
          english: true,
          size: Size(width, height),
          scale: scale,
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPlaylistCheck(
                context,
                PlaylistSession(store, rows),
                'A very long playlist title to test truncation in the header and details',
              ),
              child: const Text('check'),
            ),
          ),
        );
        await tap(tester, find.text('check'));
        if (Platform.environment['XL_FRAME_DIR'] != null) {
          await captureReviewFrame(tester, frame, 'check-en-$width');
        }
        await tap(tester, key('inspect-${a.key}'));
        await captureReviewFrame(tester, frame, 'versions-en-$width');
        expect(find.text('Choose a version'), findsOneWidget);
      },
    );
  }
}
