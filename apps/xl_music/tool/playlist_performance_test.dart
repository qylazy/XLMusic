import 'dart:isolate';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/playlist_health.dart';
import 'package:xl_music/src/playlist_match.dart';
import 'package:xl_music/src/playlist_rotation.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/unified_music.dart';

import '../test/playlist_care_test.dart' show MemoryLibrary, TestDeck, song;

/// Synthetic metadata only. Run explicitly to avoid hardware-dependent CI
/// cutoffs. Assertions are about content and preservation of user intent.
void main() {
  test('a mixed pass groups copies off the UI isolate without sending a plugin callback or mixing accounts', () async {
    final handle = ReceivePort();
    addTearDown(handle.close);
    final platform = PluginPlatform(
      id: 'test.sources',
      displayName: 'Test',
      badge: 'TS',
      color: '#222222',
      iconPng: null,
      actions: const [],
      permissions: const [],
      // Capture an unsendable object, as in a live plugin activation.
      loadArtwork: (_, _, _) async {
        handle.close();
        fail('Inspecting a playlist must not call the artwork loader');
      },
    );
    final entries = [
      for (var i = 0; i < 640; i++)
        CloudMusicRow(
          (platform: platform, web: false),
          AccountItem(
            'id-$i',
            'Song $i',
            'Artist ${i % 100}',
            durationMs: 210000,
          ),
        ),
    ];
    final local = song(77, title: 'Song 0', artist: 'Artist 0', ms: 210100);
    final rows = <MusicRow>[...entries, local];
    final worker = PlaylistWorkerRows();
    final groups = await groupLargePlaylist(rows.map(worker.copy).toList());
    expect(groups, hasLength(640));
    expect(groups.first, [0, 640]);
    final owner = 'a' * 64;
    final now = DateTime(2026, 12, 24, 15);
    final store = CollectionStore(
      null,
      TestDeck(),
      MemoryLibrary([local.track]),
      historyAccount: (_) => owner,
    );
    addTearDown(() {
      store.dispose();
      store.deck.dispose();
    });
    await store.load();
    store.readListens = () => [
      for (final i in [0, 1])
        SenseEvent(
          id: senseCloudId(entries[i], i == 0 ? owner : 'b' * 64),
          time: now,
          reason: 'completed',
          scene: '',
          session: 'test-session',
          weight: 1,
          automatic: false,
          recommended: false,
          heardMs: 210000,
        ),
    ];
    final session = PlaylistSession(store, rows);
    final pass = await RotationRequest(store, now: now).collection(
      session,
      PlaylistReport(
        attention: const [],
        duplicates: const [],
        saved: const [],
        playable: rows,
        separate: const {},
        aliases: const {},
        unavailable: 0,
      ),
    );
    expect(pass.recent, 1);
    expect(pass.folded, 1);
    expect(pass.order.toSet(), {for (var i = 1; i <= 640; i++) i});
    expect(pass.order.last, 640);
    expect(platform.loadArtwork, isNotNull);
  });

  test('12k list, 2k copies and 1k effective listens stay in scope', () async {
    final rows = [
      for (var i = 0; i < 12000; i++)
        song(
          i,
          title: '歌单示例 ${i % 10000}',
          artist: '艺人 ${i % 100}',
          ms: i < 10000 ? 215200 : 215900,
        ),
    ];
    final store = CollectionStore(
      null,
      TestDeck(),
      MemoryLibrary(rows.map((e) => e.track).toList()),
    );
    addTearDown(() {
      store.dispose();
      store.deck.dispose();
    });
    await store.load();
    final now = DateTime(2026, 12, 24, 15);
    final events = [
      for (final row in rows.skip(10000).take(1000))
        SenseEvent(
          id: senseTrackId(row.track)!,
          time: now,
          reason: 'completed',
          scene: '',
          session: 'session',
          weight: 1,
          automatic: true,
          recommended: false,
          heardMs: 200000,
        ),
    ];
    store.readListens = () => events;
    final watch = Stopwatch()..start();
    final session = PlaylistSession(store, rows);
    await session.check();
    final check = watch.elapsedMilliseconds;
    watch.reset();
    final report = (await session.scanReport())!;
    final group = watch.elapsedMilliseconds;
    watch.reset();
    final pass = await RotationRequest(
      store,
      now: now,
      random: Random(7),
    ).collection(session, session.plan());
    final mix = watch.elapsedMilliseconds;
    watch.reset();
    final alternatives = await session.alternatives(rows.last);
    final search = watch.elapsedMilliseconds;
    expect(alternatives.single.key, rows[1999].key);
    expect(report.duplicates, hasLength(2000));
    expect(pass.order.map((i) => rows[i].title).toSet(), hasLength(10000));
    expect(pass.folded, 2000);
    expect(pass.recent, 1000);
    expect(pass.order.take(9000).every((i) => i >= 1000 && i < 10000), isTrue);
    expect(pass.order.skip(9000).every((i) => i < 1000), isTrue);
    expect(store.deck.tracks, isEmpty);
    // ignore: avoid_print
    print(
      '12k synthetic · prepare ${check}ms · group ${group}ms · order ${mix}ms · find ${search}ms',
    );
  });
}
