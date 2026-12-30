// Run with flutter test -r expanded tool/sense_performance_test.dart.
// Measures synthetic data only. Keep machine-dependent timings informational.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/cloud_track_reference.dart';
import 'package:xl_music/src/collection_data.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/recommend.dart';
import 'package:xl_music/src/unified_music.dart';

import '../test/cloud_ui_output.dart';

class _Library extends Fake implements Library {
  _Library(this.tracks);
  final List<LibraryTrack> tracks;
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => tracks.skip(offset).take(limit).toList();
}

void benchmark(String label, int count, int Function() run) {
  final expected = run();
  final samples = <int>[];
  for (var i = 0; i < count + 3; i++) {
    final watch = Stopwatch()..start();
    final actual = run();
    watch.stop();
    expect(actual, expected);
    if (i >= 3) samples.add(watch.elapsedMicroseconds);
  }
  samples.sort();
  double ms(double percentile) =>
      samples[((count - 1) * percentile).round()] / 1000;
  // ignore: avoid_print
  print(
    '$label (n=$count, result=$expected) median=${ms(.5)}ms p95=${ms(.95)}ms',
  );
}

void main() {
  test('restored history, repeated catalog snapshots and ranking', () async {
    final dir = await Directory.systemTemp.createTemp('xl-perf-');
    addTearDown(() => dir.delete(recursive: true));
    var owner = 'a' * 64;
    final rows = [
      for (var i = 0; i < 12000; i++)
        CloudMusicRow(
          (platform: AccountPlatform.netease, web: false),
          AccountItem(
            '${i + 1}',
            'Track $i',
            'Artist ${i % 600}',
            durationMs: 200000,
          ),
        ),
    ];
    final library = _Library([
      for (var i = 0; i < rows.length; i++)
        LibraryTrack(
          path: '/fixture/$i',
          title: rows[i].title,
          artist: rows[i].artist,
          album: 'Example ${i ~/ 12}',
          durationMs: 200000,
        ),
    ]);
    await CollectionFile(dir).write(
      CollectionData(
        favorites: library.tracks.take(3000).map((s) => s.path).toSet(),
        playlists: [
          for (var i = 0; i < 48; i++)
            PlaylistData('$i', 'List $i', [
              for (var j = 0; j < 512; j++) library.tracks[i * 240 + j].path,
            ]),
        ],
        history: [
          for (final row in rows.take(CollectionData.historyLimit))
            'xlmusic-cloud-history:${jsonEncode(cloudTrackReference(row, owner, 200000))}',
        ],
      ),
    );
    final deck = PlaybackDeck(OfflineCloudOutput());
    addTearDown(deck.dispose);
    final store = CollectionStore(
      dir,
      deck,
      library,
      historyAccount: (_) => owner,
    );
    addTearDown(store.dispose);
    await store.load();
    expect(store.historyRows, hasLength(200));
    benchmark('history 200', 101, () => store.historyRows.length);
    expect(store.favorites, hasLength(3000));
    expect(store.playlists, hasLength(48));
    benchmark(
      '3k favorites + 48 playlists of 512',
      51,
      () => store.playlists.fold(
        store.favorites.length,
        (n, list) => n + list.tracks.length,
      ),
    );
    owner = 'b' * 64;
    expect(store.historyRows, isEmpty);
    final ids = rows.map((row) => senseCloudId(row, owner)).toList();
    benchmark('streaming ids 12k', 21, () {
      var hits = 0;
      for (var i = 0; i < rows.length; i++) {
        if (senseCloudId(rows[i], owner) == ids[i]) hits++;
      }
      return hits;
    });
    final tracks = [
      for (var i = 0; i < rows.length; i++)
        SenseSong(
          id: ids[i],
          title: rows[i].title,
          artist: rows[i].artist,
          tags: [i.isEven ? '摇滚' : '流行'],
          durationMs: 200000,
        ),
    ];
    final now = DateTime(2026, 12, 26, 12);
    final history = [
      for (var i = 0; i < 2000; i++)
        SenseEvent(
          id: ids[i],
          time: now.subtract(Duration(hours: i)),
          weight: 1,
          scene: '',
          session: 's${i ~/ 6}',
          reason: 'completed',
          automatic: i.isEven,
        ),
    ];
    benchmark(
      'rank 12k + 2k events',
      15,
      () => recommendSense(
        songs: tracks,
        events: history,
        intent: const SenseIntent(),
        dailyDiscovery: true,
        now: now,
        limit: 64,
      ).length,
    );
    // Same workload with cached daily works and platform-only suggestions.
    // A service may return a different edition or omit spaces in a title.
    final filters = (
      unconfirmed: ids.skip(4000).take(6000).toSet(),
      dailyWorks: {for (var i = 0; i < 30; i++) senseWork('Track$i (Live)')},
    );
    List<SensePick> memoryMix([SenseRankStats? stats]) => recommendSense(
      songs: tracks,
      events: history,
      intent: const SenseIntent(mode: SenseMode.discover),
      dailyDiscovery: true,
      memoryFilters: filters,
      now: now,
      limit: 64,
      stats: stats,
    );
    final stats = SenseRankStats();
    final picks = memoryMix(stats);
    expect(picks, hasLength(64));
    expect(stats.duplicateDaily, 30);
    expect(
      picks.map((row) => row.id).toSet().intersection(ids.take(30).toSet()),
      isEmpty,
    );
    benchmark(
      'memory mix 12k + 2k events + daily exclusions',
      15,
      () => memoryMix().length,
    );
    await store.clearHistory();
    expect(store.historyRows, isEmpty);
  });
}
