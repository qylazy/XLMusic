import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/collection_data.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/playlist_health.dart';
import 'package:xl_music/src/playlist_match.dart';
import 'package:xl_music/src/playlist_rotation.dart';
import 'package:xl_music/src/sense/memory.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/unified_music.dart';
import 'package:xl_music/src/version_choice.dart';

class MemoryLibrary extends Fake implements Library {
  MemoryLibrary(this.items);
  final List<LibraryTrack> items;
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => items.skip(offset).take(limit).toList();
}

class TestDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = items;
    await jump(start);
  }

  @override
  Future<void> jump(int target) async {
    index = target;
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
  Future<void> seek(Duration value) async => position.value = value;
  @override
  Future<void> setVolume(double value) async => volume = value;
  void ended(PlaybackEndReason reason) {
    reportEnd(current!, reason);
  }
}

LocalMusicRow song(
  int id, {
  String title = '归途',
  String artist = '小林',
  String album = '旧照片',
  int ms = 210000,
}) => LocalMusicRow(
  LibraryTrack(
    path: '/private/test/$id.flac',
    title: title,
    artist: artist,
    album: album,
    durationMs: ms,
  ),
);

void main() {
  late TestDeck deck;
  late MemoryLibrary library;
  late CollectionStore store;
  final now = DateTime(2026, 12, 20, 15);
  final a = song(0), b = song(1, ms: 210650), c = song(2, title: '夜航');
  final d = song(3, title: '夏天', artist: '白露');
  const platform = (platform: AccountPlatform.netease, web: false);
  final net = CloudMusicRow(
    platform,
    AccountItem(
      '779',
      '归途',
      '小林',
      album: '精选',
      durationMs: 210030,
      sourceUrl: Uri.parse('https://example.org/private?t=session'),
      coverUrl: Uri.parse('https://example.org/cover?secret=1'),
    ),
  );
  setUp(() async {
    deck = TestDeck();
    library = MemoryLibrary([
      for (final row in [a, b, c, d]) row.track,
    ]);
    store = CollectionStore(null, deck, library);
    await store.load();
    addTearDown(() {
      store.dispose();
      deck.dispose();
    });
  });

  SenseEvent event(
    MusicRow row,
    int days, {
    String reason = 'completed',
    bool auto = false,
    bool recommended = false,
  }) => SenseEvent(
    id: savedRowId(row, (_) => 'a' * 64)!,
    time: now.subtract(Duration(days: days)),
    reason: reason,
    session: 'abc',
    scene: '',
    weight: 1,
    automatic: auto,
    recommended: recommended,
    heardMs: 120000,
  );

  test(
    'suspicious copies keep versions, languages and complete credits separate',
    () {
      final rows = [
        a,
        b,
        net,
        song(4, title: '归途 (Live)'),
        song(5, album: '2020演唱会'),
        song(6, title: '归途 (国语版)'),
        song(7, title: '归途 (粤语版)'),
        song(8, title: '归途 - 伴奏'),
        song(9, artist: '阿飞'),
        song(10, artist: '小林、白露'),
        song(11, artist: '小林 & 白露'),
        song(12, artist: ''),
        song(13, artist: ''),
        song(14, ms: 0),
        song(15, title: '归途 (Remix)'),
        song(16, album: 'Acoustic Concert'),
        song(17, ms: 212000),
        song(18, title: '归途 (Live)', album: '另一场'),
      ];
      final groups = recordingGroups(rows);
      expect(groups.where((g) => g.length > 1), [
        [0, 1, 2],
        [9, 10],
      ]);
      expect(versionMatchScore(a, net), 100);
      expect(versionMatchScore(a, rows[8]), 0);
      expect(versionMatchScore(a, rows[16]), 80);
      expect(recordingGroups([a, b, net], separate: {b.key}), [
        [0, 2],
        [1],
      ]);
    },
  );

  test('no transitive length drift and no unknown or short track collapse', () {
    expect(recordingGroups([song(0, ms: 211300), song(1, ms: 212600), a]), [
      [0, 2],
      [1],
    ]);
    // 210.0 is close to 211.3, which is close to 212.6. Only the first
    // candidate is actually close to the protected 210.0 second song.
    final tail = rotateRecordings(
      [song(20, ms: 211300), song(21, ms: 212600)],
      protected: [a],
      events: const [],
      ownerOf: (_) => null,
      now: now,
      random: Random(1),
    );
    expect(tail.order, [1]);
    expect(tail.folded, 1);
    expect(
      recordingGroups([for (var i = 0; i < 5; i++) song(i, ms: 16000)]),
      hasLength(5),
    );
    expect(
      recordingGroups([song(0, artist: '未知歌手'), song(1, artist: '未知歌手')]),
      hasLength(2),
    );
    expect(
      recordingGroups([
        song(0, title: 'Live Forever'),
        song(1, title: 'Forever'),
      ]),
      hasLength(2),
    );
  });

  test('file checks only touch indexed rows, distinguish placeholders, and never play', () async {
    await store.toggleFavorite(a.track);
    await store.toggleFavorite(b.track);
    await store.toggleFavorite(c.track);
    library.items.remove(c.track);
    await store.refresh();
    expect(store.favorites, hasLength(2));
    final checked = <String>[];
    final session = PlaylistSession(
      store,
      store.inspectionRows(),
      checkFile: (path) async {
        checked.add(path);
        return path != a.key;
      },
    );
    await session.check();
    final report = session.report();
    expect(checked, [a.key, b.key]);
    expect(report.attention.map((i) => i.concern), [
      TrackConcern.unreadable,
      TrackConcern.outsideLibrary,
    ]);
    expect(report.attention.first.suggested?.key, b.key);
    expect(report.playable.map((i) => i.key), [b.key]);
    expect((await session.alternatives(a)).map((e) => e.key), [b.key]);
    expect(deck.current, isNull);
    expect(store.inspectionRows(), hasLength(3));
    expect(
      await session.commit({session.rows.last: d}, store.versions),
      isTrue,
    );
    expect(session.ordinary().map((r) => r.key), [a.key, b.key, d.key]);
    expect(store.favorites, [a.track, b.track]);
    session.close();
    expect(await session.commit({a: b}, store.versions), isFalse);
  });

  test(
    'recheck each selected file once and reject the whole edit if a drive left',
    () async {
      var online = true;
      final probes = <String>[];
      final session = PlaylistSession(
        store,
        [a, b, c, d],
        checkFile: (path) async {
          probes.add(path);
          return path != b.key || online;
        },
      );
      await session.check();
      final original = store.versions;
      online = false;
      probes.clear();
      expect(await session.commit({a: b, c: b, d: d}, original), isFalse);
      expect(probes, unorderedEquals([b.key, d.key]));
      expect(session.problem(b), TrackConcern.unreadable);
      expect(store.versions, same(original));
      expect(deck.current, isNull);
      online = true;
      expect(await session.commit({a: b}, original), isTrue);
      expect(session.problem(b), isNull);
      probes.clear();
      expect(await session.commit({a: null}, store.versions), isTrue);
      expect(probes, isEmpty);
    },
  );

  test('a batch is atomic and durable, reversible, and cannot overrule newer edits', () async {
    final dir = await Directory.systemTemp.createTemp('xl-shelf-');
    addTearDown(() => dir.delete(recursive: true));
    final current = CollectionStore(dir, deck, library);
    addTearDown(current.dispose);
    await current.load();
    final rows = [a, b, c, d];
    for (final row in rows) {
      await current.toggleFavorite(row.track);
    }
    await current.createPlaylist('My list');
    final id = current.playlists.single.id;
    for (final row in rows) {
      await current.addToPlaylist(id, row.track);
    }
    final plan = PlaylistSession(current, rows);
    final original = current.versions;
    expect(plan.report().duplicates.single.members, [a, b]);
    expect(await plan.commit({a: b}, original), isTrue);
    expect(await plan.commit({a: c}, original), isFalse);
    expect(plan.ordinary().map((r) => r.key), [b.key, c.key, d.key]);
    final afterRestart = CollectionStore(dir, deck, library);
    addTearDown(afterRestart.dispose);
    await afterRestart.load();
    expect(afterRestart.favorites, rows.map((r) => r.track));
    expect(afterRestart.playlists.single.tracks, rows.map((r) => r.track));
    final restored = PlaylistSession(
      afterRestart,
      afterRestart.inspectionRows(playlistId: id),
    );
    expect(restored.report().saved, hasLength(1));
    expect(restored.ordinary().map((r) => r.key), [b.key, c.key, d.key]);
    expect(await restored.commit({b: a}, afterRestart.versions), isFalse);
    expect(await restored.commit({a: null}, afterRestart.versions), isTrue);
    expect(restored.ordinary(), hasLength(4));
    await restored.commit({a: a, b: b}, afterRestart.versions);
    expect(restored.report().duplicates, isEmpty);
    expect(restored.report().separate, {a.key, b.key});
    expect(restored.ordinary(), hasLength(4));
  });

  test('stored metadata identifies a moved file after restart and is pruned on removal', () async {
    final dir = await Directory.systemTemp.createTemp('xl-saved-local-');
    addTearDown(() => dir.delete(recursive: true));
    final first = CollectionStore(dir, deck, library);
    addTearDown(first.dispose);
    await first.load();
    await first.toggleFavorite(a.track);
    await first.createPlaylist('test');
    final list = first.playlists.single.id;
    await first.addToPlaylist(list, c.track);
    expect((await CollectionFile(dir).read()).savedTags.keys.toSet(), {
      a.key,
      c.key,
    });
    library.items
      ..remove(a.track)
      ..remove(c.track);
    final next = CollectionStore(dir, deck, library);
    addTearDown(next.dispose);
    await next.load();
    final saved = next.inspectionRows().single;
    expect(saved.title, a.title);
    expect(saved.artist, a.artist);
    expect(saved.lengthMs, a.lengthMs);
    expect(next.inspectionRows(playlistId: list).single.title, c.title);
    expect(next.missingFavorites, 1);
    final session = PlaylistSession(next, [saved]);
    expect((await session.alternatives(saved)).single.key, b.key);
    expect(await session.commit({saved: b}, next.versions), isTrue);
    expect(session.ordinary().single.key, b.key);
    await next.deletePlaylist(list);
    expect((await CollectionFile(dir).read()).savedTags.keys, [a.key]);
  });

  test(
    'a transient failure is an actionable warning, a retry clears it',
    () async {
      final view = PlaylistSession(store, [a, c]);
      await deck.open([a.track], 0);
      deck.ended(PlaybackEndReason.failed);
      expect(
        view.report().attention.single.concern,
        TrackConcern.recentFailure,
      );
      expect(view.report().playable, [c]);
      expect(view.ordinary(), [a, c]);
      expect(store.history, isEmpty);
      await deck.toggle();
      await deck.toggle();
      expect(view.report().attention, isEmpty);
      deck.ended(PlaybackEndReason.failed);
      await store.clearHistory();
      expect(view.report().attention, isEmpty);
    },
  );

  test(
    'redirect chains and cycles never silently change an approved version',
    () async {
      final s = PlaylistSession(store, [a, b, c, d]);
      expect(await s.commit({a: b, b: c}, store.versions), isFalse);
      expect(await s.commit({a: b, b: a}, store.versions), isFalse);
      expect(await s.commit({a: b}, store.versions), isTrue);
      expect(await s.commit({b: c}, store.versions), isFalse);
      expect(await s.commit({d: a}, store.versions), isFalse);
      expect(s.preferred(a)?.key, b.key);
      final malicious = [
        VersionChoice.choose(a, b, (_) => null)!,
        VersionChoice.choose(b, a, (_) => null)!,
      ];
      final raw = jsonEncode(
        CollectionData(
          versions: {for (final link in malicious) link.origin: link},
        ),
      );
      expect(CollectionData.fromJson(jsonDecode(raw)).versions, isEmpty);
    },
  );

  test('queue honors a preferred version regardless of order, including held targets', () async {
    final s = PlaylistSession(store, [a, b, c, d]);
    expect(await s.commit({a: c}, store.versions), isTrue);
    for (final tail in [
      [a, c],
      [c, a],
    ]) {
      await deck.open([d.track, ...tail.map((r) => r.track)], 0);
      final summary = await RotationRequest(store).tidyQueue();
      expect(summary.edit, isNotNull);
      expect(deck.tracks, [d.track, c.track]);
    }
    await deck.open([a.track, c.track, d.track], 0);
    await RotationRequest(store).tidyQueue();
    expect(deck.tracks, [a.track, d.track]);
    await deck.open([c.track, a.track, d.track], 0);
    await RotationRequest(store).tidyQueue();
    expect(deck.tracks, [c.track, d.track]);
  });

  test('cross-list choices respect the current original, Play Next and local history', () async {
    final old = PlaylistSession(store, [a, c]);
    // Matching by metadata cannot connect these different titles.
    expect(await old.commit({a: c}, store.versions), isTrue);
    Future<Rotation> plan() async {
      final list = PlaylistSession(store, [c, d]);
      return RotationRequest(store, now: now).collection(list, list.plan());
    }

    await deck.open([a.track], 0);
    expect((await plan()).order, [1]);
    await deck.open([d.track], 0);
    await deck.playNext(a.track);
    expect((await plan()).order, isEmpty);
    await deck.clearQueue();
    store.readListens = () => [event(a, 1)];
    final next = await plan();
    expect(next.recent, 1);
    expect(next.order, [1, 0]);
    // A reused path with different tags must stop linking the old history.
    library.items[0] = song(0, title: 'Replacement').track;
    await store.refresh();
    expect((await plan()).recent, 0);
  });

  test('replaced local targets cannot hijack an approved slot', () async {
    final session = PlaylistSession(store, [a, b]);
    await session.commit({a: b}, store.versions);
    library.items[1] = song(1, title: 'Other song').track;
    await store.refresh();
    expect(session.active, isFalse);
    final fresh = PlaylistSession(store, [a]);
    expect(fresh.preferred(a), isNull);
    expect(
      fresh.report().attention.single.concern,
      TrackConcern.replacementUnavailable,
    );
    expect(fresh.ordinary().single.key, a.key);
    expect(fresh.choiceFor(song(0, title: 'Reused name')), isNull);
  });

  test('only complete comparable scans mark changed problems and previous failures may disappear', () async {
    final files = <String>{};
    PlaylistSession check({bool complete = true, String scope = 'favorites'}) =>
        PlaylistSession(
          store,
          [a, c, d],
          scope: scope,
          complete: complete,
          checkFile: (path) async => !files.contains(path),
        );
    Future<PlaylistSession> scan({
      bool complete = true,
      String scope = 'favorites',
    }) async {
      final s = check(complete: complete, scope: scope);
      await s.check();
      await s.scanReport();
      return s;
    }

    expect((await scan()).changes, isNull);
    files.add(a.key);
    expect((await scan(complete: false)).changes, isNull);
    expect((await scan(scope: 'another list')).changes, isNull);
    expect((await scan()).changes, (added: 1, gone: 0));
    files.add(d.key);
    final next = check();
    await next.check();
    final issues = (await next.scanReport())!.attention;
    expect(issues.first.original.key, d.key);
    expect(issues.first.newIssue, isTrue);
    expect(issues.last.newIssue, isFalse);
    files.clear();
    expect((await scan()).changes, (added: 0, gone: 2));
    expect((await scan()).changes, (added: 0, gone: 0));
  });

  test(
    'a changed page stops file probing and rejects pending writes',
    () async {
      var valid = true;
      final block = Completer<bool>();
      final entries = [for (var i = 0; i < 48; i++) song(i)];
      library.items
        ..clear()
        ..addAll(entries.map((r) => r.track));
      await store.refresh();
      var reads = 0;
      final s = PlaylistSession(
        store,
        entries,
        listValid: () => valid,
        checkFile: (path) {
          reads++;
          return block.future;
        },
      );
      final pending = s.check();
      valid = false;
      block.complete(true);
      await pending;
      expect(reads, lessThanOrEqualTo(12));
      expect(await s.scanReport(), isNull);
      expect(await s.commit({a: b}, store.versions), isFalse);
      expect(store.versions, isEmpty);
    },
  );

  test('cloud links are account scoped, with no credential, URL or additional path', () {
    var account = 'a' * 64;
    final choice = VersionChoice.choose(a, net, (_) => account)!;
    final encoded = jsonEncode(
      CollectionData(versions: {choice.origin: choice}),
    );
    for (final literal in ['https://', 'private', 'secret', 'session', a.key]) {
      expect(encoded, isNot(contains(literal)));
    }
    final saved = CollectionData.fromJson(jsonDecode(encoded))
        .versions
        .values
        .single;
    expect(
      saved.resolve((_) => account, (_) => null, (_) => null)?.key,
      net.key,
    );
    account = 'b' * 64;
    expect(saved.resolve((_) => account, (_) => null, (_) => null), isNull);
    expect(saved.resolve((_) => null, (_) => null, (_) => null), isNull);
    final raw = jsonDecode(encoded);
    raw['versions'][choice.origin]['track']['id'] = 'https://bad.com/#x';
    expect(CollectionData.fromJson(raw).versions, isEmpty);
    expect(VersionChoice.choose(a, net, (_) => null), isNull);
  });

  test('aged and unknown first, heard copies, wrong dates and failed actions handled', () {
    final result = rotateRecordings(
      [a, b, c, d, net],
      events: [
        event(b, 1, auto: true, recommended: true),
        event(c, 54),
        event(d, 4, reason: 'favorite'),
        event(d, 1, reason: 'skip'),
        event(d, -1),
        event(d, 100),
      ],
      ownerOf: (_) => 'a' * 64,
      now: now,
      random: Random(1),
    );
    expect(result.order.last, 0);
    expect(result.order.toSet(), {0, 2, 3});
    expect(result.folded, 2);
    expect(result.recent, 1);
    expect(result.forgotten, 1);
    expect(result.skipped, 0);
  });

  test('no singer streaks when equally fresh alternatives are available', () {
    final rows = [
      for (var i = 0; i < 24; i++)
        song(i, title: 'song$i', artist: 'artist${i % 4}'),
    ];
    final result = rotateRecordings(
      rows,
      events: const [],
      ownerOf: (_) => null,
      now: now,
      random: Random(5),
    );
    expect(result.order.toSet(), {for (var i = 0; i < 24; i++) i});
    for (var i = 1; i < 24; i++) {
      expect(
        rows[result.order[i]].artist,
        isNot(rows[result.order[i - 1]].artist),
      );
    }
  });

  test('a dominant singer is spaced throughout the list, not left in one long streak', () {
    final rows = [
      for (var i = 0; i < 11; i++)
        song(i, title: 'album $i', artist: i < 6 ? 'A' : 'artist $i'),
    ];
    for (var seed = 0; seed < 30; seed++) {
      final pass = rotateRecordings(
        rows,
        events: const [],
        ownerOf: (_) => null,
        now: now,
        random: Random(seed),
      );
      expect(pass.order.map((i) => rows[i].artist == 'A'), [
        for (var i = 0; i < 11; i++) i.isEven,
      ]);
    }
  });

  test('a partially played pause and repeat one survive a pass', () async {
    await deck.open([a.track, b.track], 0);
    await deck.seek(const Duration(seconds: 27));
    await deck.toggle();
    await deck.setMode(PlayMode.repeatOne);
    final request = RotationRequest(store);
    final s = PlaylistSession(store, [c, d]);
    expect(request.continuing, isTrue);
    final edit = await request.schedule(s, [c, d]);
    expect(deck.position.value, const Duration(seconds: 27));
    expect(deck.playing, isFalse);
    expect(deck.current, a.track);
    expect(deck.mode, PlayMode.repeatOne);
    expect(deck.tracks, [a.track, c.track, d.track]);
    expect(await edit!.undo(), isTrue);
  });

  test(
    'three separate skip days cool a recording down without banning the artist',
    () {
      final result = rotateRecordings(
        [a, b, c, d],
        events: [
          for (final days in [1, 2, 3]) event(a, days, reason: 'skip'),
          for (var i = 0; i < 4; i++) event(c, 1, reason: 'skip'),
        ],
        ownerOf: (_) => null,
        now: now,
        random: Random(3),
      );
      expect(result.order.last, 0);
      expect(result.order.toSet(), {0, 2, 3});
      expect(result.skipped, 1);
    },
  );

  test(
    'manual pin, live song, position and queue edits survive a rotation',
    () async {
      await deck.open([a.track, b.track, c.track, d.track], 0);
      await deck.seek(const Duration(seconds: 48));
      await deck.playNext(c.track);
      final request = RotationRequest(store);
      final changes = await request.tidyQueue();
      expect(deck.current, same(a.track));
      expect(deck.position.value, const Duration(seconds: 48));
      expect(deck.tracks, [a.track, c.track, d.track]);
      expect(await changes.edit!.undo(), isTrue);
      expect(deck.tracks, same(request.snapshot));
      expect(await changes.edit!.undo(), isFalse);
      final next = await RotationRequest(store).tidyQueue();
      await deck.playNext(a.track);
      expect(await next.edit!.undo(), isFalse);
      expect(deck.tracks, contains(a.track));
    },
  );

  test(
    'stale preparation and a cleared history never replace the queue',
    () async {
      await deck.open([a.track, b.track], 0);
      final ready = Completer<bool>();
      final session = PlaylistSession(store, [
        d,
        c,
      ], checkFile: (_) => ready.future);
      final request = RotationRequest(store);
      final work = session.check();
      await store.clearHistory();
      ready.complete(true);
      await work;
      expect(request.active, isFalse);
      expect(await request.schedule(session, [d, c]), isNull);
      expect(deck.tracks, [a.track, b.track]);
      final stale = store.versions;
      await store.toggleFavorite(d.track);
      expect(await session.commit({a: b}, stale), isFalse);
    },
  );

  test('real progress affects the next pass, seeking, failure and disabling history do not', () async {
    var elapsed = Duration.zero;
    final memory = SenseMemory(
      null,
      deck,
      store,
      now: () => now,
      elapsed: () => elapsed,
    );
    addTearDown(memory.dispose);
    await memory.load();
    await memory.setEnabled(true);
    await deck.open([a.track, b.track, c.track, d.track], 0);
    void advance(int seconds) {
      elapsed += Duration(seconds: seconds);
      deck.position.value += Duration(seconds: seconds);
    }

    advance(17);
    advance(17);
    deck.ended(PlaybackEndReason.skipped);
    await deck.jump(2);
    await deck.seek(const Duration(seconds: 100));
    advance(1);
    advance(1);
    deck.ended(PlaybackEndReason.skipped);
    await deck.jump(3);
    advance(20);
    advance(20);
    deck.ended(PlaybackEndReason.failed);
    await deck.clearQueue();
    final session = PlaylistSession(store, [a, b, c, d]);
    final report = session.report();
    Future<Rotation> rotate() => RotationRequest(
      store,
      now: now,
      random: Random(7),
    ).collection(session, report);
    expect((await rotate()).recent, 1);
    expect((await rotate()).order.last, 0);
    await store.setHistoryEnabled(false);
    expect((await rotate()).recent, 0);
    await store.setHistoryEnabled(true);
    await store.clearHistory();
    expect((await rotate()).recent, 0);
  });
}
