import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sense/memory.dart';
import 'package:xl_music/src/sense/journal.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/unified_music.dart';

const _song = LibraryTrack(
  path: '/private/song.mp3',
  title: 'Track',
  artist: 'Artist',
  album: 'Album',
  durationMs: 60000,
);
const _other = LibraryTrack(
  path: '/private/second.mp3',
  title: 'Another',
  artist: '',
  album: '',
  durationMs: 60000,
);

class _Library extends Fake implements Library {
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => [_song, _other];
}

class _Deck extends Deck {
  Duration elapsed = Duration.zero;
  @override
  bool seeking = false;

  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = items;
    await jump(start);
  }

  @override
  Future<void> jump(int target) async {
    index = target;
    position.value = Duration.zero;
    duration = Duration(milliseconds: current!.durationMs);
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async {
    seeking = true;
    position.value = value;
    seeking = false;
    notifyListeners();
  }

  void playSeconds(int seconds) {
    for (var i = 0; i < seconds; i++) {
      elapsed += const Duration(seconds: 1);
      position.value += const Duration(seconds: 1);
    }
  }

  void end([PlaybackEndReason reason = PlaybackEndReason.completed]) {
    reportEnd(current!, reason);
    playing = false;
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> setVolume(double value) async {}
}

void main() {
  late _Deck deck;
  late CollectionStore store;
  late SenseMemory memory;
  late Directory dir;
  late DateTime now;
  String? account;

  SenseMemory open() => SenseMemory(
    dir,
    deck,
    store,
    now: () => now,
    elapsed: () => deck.elapsed,
  );
  Future<void> reopen() async {
    await memory.flush();
    memory.dispose();
    memory = open();
    await memory.load();
  }

  setUp(() async {
    now = DateTime(2026, 1, 5, 12);
    dir = await Directory.systemTemp.createTemp('xl-sense-memory-');
    deck = _Deck();
    store = CollectionStore(
      null,
      deck,
      _Library(),
      historyAccount: (source) => account,
    );
    await store.load();
    memory = open();
    await memory.load();
  });

  tearDown(() async {
    await memory.flush();
    memory.dispose();
    store.dispose();
    deck.dispose();
    await dir.delete(recursive: true);
  });

  test('inspector reports effective playback, skipped samples and replacement without persisting the trace', () async {
    await memory.setEnabled(true);
    await deck.open([_song], 0);
    deck.playSeconds(4);
    await deck.seek(const Duration(seconds: 40));
    expect(memory.sample!.heardMs, 4000);
    expect(memory.sample!.advances, 4);
    deck.end(PlaybackEndReason.skipped);
    expect(memory.events, isEmpty);
    expect(memory.decisions.single.outcome, 'seek');
    await store.toggleFavorite(_song);
    await store.toggleFavorite(_song);
    expect(memory.decisions.last.outcome, 'updated');
    expect(memory.events.single.weight, -3);
    await reopen();
    expect(memory.decisions, isEmpty);
    expect(memory.events, hasLength(1));
    await deck.jump(0);
    deck.playSeconds(5);
    deck.end(PlaybackEndReason.skipped);
    expect(memory.decisions.single.outcome, 'recorded');
    expect(memory.events.last.reason, 'skip');
    await store.clearHistory();
    expect(memory.events, isEmpty);
    expect(memory.decisions, isEmpty);
  });

  test('learning is opt-in; disabling, history suspension, and removing plugin veto active listens', () async {
    await deck.open([_song], 0);
    deck.playSeconds(60);
    deck.end();
    await store.toggleFavorite(_song);
    expect(memory.events, isEmpty);
    expect(await dir.list().isEmpty, isTrue);
    await memory.setEnabled(true);
    await deck.jump(0);
    deck.playSeconds(58);
    final disabling = store.setHistoryEnabled(false);
    deck.end();
    await disabling;
    await store.toggleFavorite(_song);
    expect(memory.events, isEmpty);
    await store.setHistoryEnabled(true);
    await deck.jump(0);
    deck.playSeconds(58);
    memory.setAvailable(false);
    deck.end();
    await store.toggleFavorite(_song);
    expect(memory.events, isEmpty);
    memory.setAvailable(true);
    await deck.jump(0);
    deck.playSeconds(58);
    await memory.setEnabled(false);
    deck.end();
    await reopen();
    expect(memory.enabled, isFalse);
    expect(memory.events, isEmpty);
  });

  test('explicit feedback persists only after success, deduplicates and clear erases even with empty recent list', () async {
    await memory.setEnabled(true);
    await store.toggleFavorite(_song);
    await store.toggleFavorite(_song);
    await store.toggleFavorite(_song);
    await store.createPlaylist('A');
    final id = store.playlists.single.id;
    await store.addToPlaylist(id, _song);
    await store.addToPlaylist(id, _song);
    await store.addToPlaylist('missing', _other);
    await store.createClassifiedPlaylists({
      'batch': [_other],
    }, active: () => true);
    await store.refresh();
    await reopen();
    expect(memory.enabled, isTrue);
    expect(memory.events.map((e) => e.reason), ['favorite', 'playlist']);
    expect(store.history, isEmpty);
    final json = await File('${dir.path}/sense-memory.json').readAsString();
    expect(json, isNot(contains('private')));
    expect(json, isNot(contains('Artist')));
    expect(json, contains(senseTrackId(_song)));
    await store.clearHistory();
    await reopen();
    expect(memory.count, 0);
    expect(memory.enabled, isTrue);
  });

  test('pending feedback cannot cross a consent or erasure boundary', () async {
    final disabled = store.toggleFavorite(_song);
    await memory.setEnabled(true);
    await disabled;
    expect(memory.events, isEmpty);
    final beforeClear = store.toggleFavorite(_other);
    await memory.clear();
    await beforeClear;
    await store.createPlaylist('A');
    final pending = store.addToPlaylist(store.playlists.single.id, _other);
    memory.setAvailable(false);
    memory.setAvailable(true);
    await pending;
    await reopen();
    expect(memory.events, isEmpty);
  });

  test('counts completed listens once, caps repeat-one, applies session intent and prunes on reload', () async {
    await memory.setEnabled(true);
    await deck.setMode(PlayMode.repeatOne);
    await deck.openRecommendations([_song], 0, scene: '专注');
    deck.playSeconds(58);
    expect(memory.count, 0);
    deck.end();
    deck.end();
    await deck.jump(0);
    deck.playSeconds(60);
    deck.end();
    await deck.appendTracks([_other], recommendationScene: '专注');
    await deck.jump(1);
    deck.playSeconds(60);
    deck.end();
    await reopen();
    expect(memory.count, 2);
    expect(memory.events.map((e) => e.id), [
      senseTrackId(_song),
      senseTrackId(_other),
    ]);
    expect(memory.events.map((e) => e.heardMs), [58000, 60000]);
    expect(memory.events.first.session, memory.events.last.session);
    expect(memory.events.last.scene, '专注');
    expect(memory.events.map((e) => e.weight), [1, 1]);
    now = now.add(const Duration(days: 91));
    expect(memory.count, 0);
    await reopen();
    expect(memory.count, 0);
    await memory.flush();
    expect(
      await File('${dir.path}/sense-memory.json').readAsString(),
      isNot(contains(senseTrackId(_song))),
    );
  });

  test(
    'only an explicit session carries a scene into a replacement queue',
    () async {
      await memory.setEnabled(true);
      await deck.open([_song], 0);
      deck.playSeconds(35);
      deck.end(PlaybackEndReason.replaced);
      await deck.openRecommendations([_other], 0, scene: '运动');
      deck.playSeconds(35);
      deck.end(PlaybackEndReason.replaced);
      await deck.open([_other], 0);
      deck.playSeconds(60);
      deck.end();
      expect(memory.events.map((e) => e.scene), ['', '运动', '']);
      expect(memory.events.last.weight, 2);
    },
  );

  test('a real manual skip is distinct from seeks, errors, interruption and abandoned loads', () async {
    await memory.setEnabled(true);
    await deck.open([_song], 0);
    deck.end(PlaybackEndReason.skipped);
    await deck.jump(0);
    await deck.seek(const Duration(seconds: 55));
    deck.playSeconds(5);
    deck.end();
    for (final reason in [
      PlaybackEndReason.failed,
      PlaybackEndReason.interrupted,
      PlaybackEndReason.removed,
    ]) {
      await deck.jump(0);
      deck.playSeconds(59);
      deck.end(reason);
    }
    await deck.jump(0);
    await deck.toggle();
    deck.elapsed += const Duration(minutes: 2);
    await deck.toggle();
    deck.playSeconds(3);
    await deck.seek(const Duration(seconds: 4));
    deck.end(PlaybackEndReason.skipped);
    expect(memory.events, isEmpty);
    await deck.jump(0);
    deck.playSeconds(6);
    deck.end(PlaybackEndReason.skipped);
    expect(memory.events.single.reason, 'skip');
    expect(memory.events.single.weight, -2);
    await deck.jump(0);
    deck.playSeconds(42);
    deck.end(PlaybackEndReason.replaced);
    expect(memory.events.last.reason, 'listen');
    await deck.jump(0);
    deck.playSeconds(56);
    await memory.clear();
    deck.end();
    expect(memory.events, isEmpty);
  });

  test(
    'old events retain time and history without inventing a manual choice',
    () async {
      final id = senseTrackId(_song)!;
      final at = now.millisecondsSinceEpoch;
      await File('${dir.path}/sense-memory.json').writeAsString(
        jsonEncode({
          'enabled': true,
          'version': 1,
          'events': [
            [
              id,
              at - const Duration(days: 90).inMilliseconds,
              '',
              8,
              'ab',
              'favorite',
            ],
            [id, at + 1, '', 8, 'ab', 'favorite'],
            [id, at - 2, '', 2, 'ab', 'completed'],
            [id, at - 1, '', 2, 'ab', 'completed', false, 59000],
            [id, at, '', 1, 'ab', 'listen', true, 40000],
          ],
        }),
      );
      await reopen();
      expect(memory.events.map((e) => e.preferenceWeight), [1, 1, 0]);
      expect(memory.events.every((e) => e.automatic && !e.direct), isTrue);
      expect(memory.week.localUnknown, 2);
      expect(memory.week.localRecommended, 1);
      expect(memory.week.localAutomatic, 0);
      await deck.open([_other], 0);
      deck.playSeconds(60);
      deck.end();
      await reopen();
      expect(memory.events.map((e) => e.direct), [false, false, false, true]);
      expect(memory.events.map((e) => e.heardMs), [0, 59000, 40000, 60000]);
      expect(memory.week.localUnknown, 2);
      expect(memory.week.localPicks, 1);
      now = DateTime(2026, 1, 11, 23, 59);
      expect(memory.week.localPicks, 1);
      now = DateTime(2026, 1, 12);
      expect(memory.week.localPicks, 0);
      expect(memory.week.localUnknown, 0);
      now = now.add(const Duration(days: 90));
      memory.expire();
      await reopen();
      expect(memory.events, isEmpty);
    },
  );

  test(
    'an explicit play supersedes a full day of autopilot, never vice versa',
    () async {
      await memory.setEnabled(true);
      for (final selected in [false, false, false, true, false]) {
        await deck.openRecommendations([_song], 0, pickedTrack: selected);
        deck.playSeconds(60);
        deck.end();
      }
      await reopen();
      expect(memory.events, hasLength(3));
      expect(memory.events.where((e) => e.direct), hasLength(1));
      expect(memory.events.where((e) => e.recommended), hasLength(2));
    },
  );

  test(
    'history pause discards partial progress and resumes from the new position',
    () async {
      await memory.setEnabled(true);
      await deck.open([_song], 0);
      deck.playSeconds(31);
      await store.setHistoryEnabled(false);
      deck.playSeconds(14);
      expect(memory.sample, isNull);
      await store.setHistoryEnabled(true);
      deck.playSeconds(15);
      expect(memory.sample!.heardMs, 15000);
      deck.end();
      expect(memory.events, isEmpty);
    },
  );

  test(
    'one distinct platform choice a day can teach without saving song IDs',
    () async {
      account = 'private-account';
      await memory.setEnabled(true);
      await memory.setPlatformLearning(true);
      Future<void> play(int day, String title, {bool picked = true}) async {
        now = DateTime(2026, 1, day, 12);
        final track = TransientTrack(
          owner: Object(),
          historyAccount: account,
          title: title,
          artist: '青山',
          durationMs: 60000,
          musicRow: CloudMusicRow((
            platform: AccountPlatform.qq,
            web: true,
          ), AccountItem('item-$day', title, '青山')),
          resolve: (_) => throw StateError('unused'),
        );
        await deck.openRecommendations(
          [track],
          0,
          pickedTrack: picked,
          scene: '专注',
        );
        deck.playSeconds(60);
        deck.end();
      }

      final journal = SenseJournal(null);
      Future<void> learn([Set<String> isolated = const {}]) => journal.refresh(
        [],
        [],
        [],
        now: now,
        totals: memory.preferenceTotals(isolated),
      );
      await play(5, '第一首');
      await play(6, '第一首');
      await play(7, '第一首');
      await play(7, '自动续播', picked: false);
      await learn();
      expect(journal.entries, isEmpty);
      expect(journal.observing!.support.works, 1);
      expect(journal.observing!.support.days, 3);
      await play(8, '第二首');
      await learn();
      final note = journal.entries.single;
      final proof = journal.supportFor(note)!;
      expect((note.value, proof.days, proof.works), ('青山', 4, 2));
      expect(memory.week.platformDays, {'青山': 4});
      await learn({memory.events.last.id});
      expect(journal.entries, isEmpty);
      await learn({memory.events.where((e) => e.direct).elementAt(2).id});
      expect(journal.entries, isEmpty);
      await learn();
      expect(journal.entries.single.value, '青山');
      await reopen();
      await learn();
      expect(journal.entries.single.value, '青山');
      expect(memory.events, isEmpty);
      final disk = await File('${dir.path}/sense-memory.json').readAsString();
      for (final text in [
        '第一首',
        '第二首',
        '自动续播',
        'item-',
        'cloud:',
        'private-account',
      ]) {
        expect(disk, isNot(contains(text)));
      }
      now = DateTime(2026, 4, 7, 12);
      await reopen();
      expect(memory.totals.keys.any((k) => k.$4 == 'differentWork'), isFalse);
      expect(memory.totals.keys.any((k) => k.$1 == '2026-01-08'), isTrue);
      await learn();
      expect(journal.entries, isEmpty);
      journal.dispose();
    },
  );

  test(
    'cross-scene breadth counts different works only, never extra days',
    () async {
      account = 'demo';
      await memory.setEnabled(true);
      await memory.setPlatformLearning(true);
      Future<void> choose(String name, String scene) async {
        final track = TransientTrack(
          owner: Object(),
          historyAccount: account,
          title: name,
          artist: '青山',
          durationMs: 60000,
          musicRow: CloudMusicRow((
            platform: AccountPlatform.qq,
            web: true,
          ), AccountItem('item-$name', name, '青山')),
          resolve: (_) => throw StateError('unused'),
        );
        await deck.openRecommendations(
          [track],
          0,
          pickedTrack: true,
          scene: scene,
        );
        deck.playSeconds(60);
        deck.end();
        now = now.add(const Duration(hours: 1));
      }

      const breadth = ('2026-01-05', '青山', '', 'breadth');
      await choose('第一首', '专注');
      await choose('第一首', '通勤');
      expect(memory.totals[breadth], isNull);
      await choose('第二首', '运动');
      expect(memory.totals[breadth], 2);
      expect(memory.preferenceTotals({memory.events.last.id})[breadth], isNull);
      expect(memory.week.platformDays, {'青山': 1});
      memory.purgeCloud();
      await reopen();
      expect(memory.totals[breadth], 2);
      expect(memory.week.platformDays, {'青山': 1});
      final data = await File('${dir.path}/sense-memory.json').readAsString();
      expect(data, isNot(contains('第一首')));
      expect(data, isNot(contains('第二首')));
      await memory.setPlatformLearning(false);
      expect(memory.hasPlatformSummaries, isFalse);
    },
  );

  test(
    'active platform dates reject impossible days and passive totals',
    () async {
      now = DateTime(2026, 3, 1, 15);
      await memory.flush();
      await File('${dir.path}/sense-memory.json').writeAsString(
        jsonEncode({
          'version': 1,
          'enabled': true,
          'platformLearning': true,
          'events': [],
          'totals': [
            ['2026-02-28', 'Solo', '晚间', 'chosen', 1],
            ['2026-02-28', 'Solo', '上午', 'chosen', 2],
            ['2026-02-30', 'Bad date', '晚间', 'chosen', 1],
            ['2026-02-27', 'Autoplay', '晚间', 'completed', 12],
            ['2026-03-02', 'Future', '晚间', 'chosen', 1],
            ['2026-03-01', 'Saved', '晚间', 'favorite', 8],
          ],
        }),
      );
      await reopen();
      expect(memory.platformActivity.dates, {'2026-02-28'});
      expect(memory.platformActivity.artistDays, 1);
      expect(memory.totals, hasLength(4));
      expect(memory.week.platformDays, {'Solo': 1});
      now = DateTime(2026, 5, 29);
      expect(memory.platformActivity.dates, isEmpty);
      expect(memory.platformActivity.artistDays, 0);
      memory.expire();
      expect(memory.week.platformDays, isEmpty);
    },
  );

  test(
    'platform opt-in retains only minimal daily breadth and respects opt-out',
    () async {
      account = 'secret-account';
      await memory.setEnabled(true);
      memory.platformFavorite('cloud:x', '山海', true);
      await memory.setPlatformLearning(true);
      memory.platformFavorite('cloud:x', '山海', false);
      expect(memory.totals.values.single, -3);
      for (final (id, picked) in [
        ('first', false),
        ('second', true),
        ('third', true),
      ]) {
        final track = TransientTrack(
          owner: Object(),
          historyAccount: account,
          title: '秘密曲名$id',
          artist: '山海',
          durationMs: 60000,
          musicRow: CloudMusicRow((
            platform: AccountPlatform.qq,
            web: true,
          ), AccountItem('private-id-$id', '秘密曲名$id', '山海')),
          resolve: (_) => throw StateError('unused'),
        );
        await deck.openRecommendations(
          [track],
          0,
          pickedTrack: picked,
          scene: '专注',
        );
        deck.playSeconds(60);
        deck.end();
        final key = ('2026-01-05', '山海', '专注', 'chosen');
        expect(memory.totals[key], switch (id) {
          'first' => null,
          'second' => 1,
          _ => 2,
        });
      }
      final chosen = memory.events
          .where((e) => e.isPlay && e.direct)
          .map((e) => e.id)
          .toSet();
      const bucket = ('2026-01-05', '山海', '专注', 'chosen');
      expect(chosen, hasLength(2));
      expect(memory.preferenceTotals({chosen.first})[bucket], 1);
      expect(memory.preferenceTotals(chosen), isNot(contains(bucket)));
      expect(memory.preferenceTotals({})[bucket], 2);
      expect(memory.totals[bucket], 2);
      memory.purgeCloud();
      await reopen();
      expect(memory.events, isEmpty);
      expect(memory.totals[('2026-01-05', '山海', '专注', 'chosen')], 2);
      expect(memory.week.platformDays, {'山海': 1});
      expect(memory.week.localPicks, 0);
      final disk = await File('${dir.path}/sense-memory.json').readAsString();
      for (final value in ['秘密曲名', 'private-id', 'cloud:', 'secret-account']) {
        expect(disk, isNot(contains(value)));
      }
      await memory.setPlatformLearning(false);
      await memory.setPlatformLearning(true);
      expect(memory.week.platformDays, isEmpty);
      await memory.setPlatformLearning(false);
      await reopen();
      expect(memory.totals, isEmpty);
      expect(
        await File('${dir.path}/sense-memory.json').readAsString(),
        isNot(contains('山海')),
      );
    },
  );

  test('a song-only vote prevents automatic artist evidence and other owners survive logout', () async {
    account = 'mine';
    await memory.setEnabled(true);
    await memory.setPlatformLearning(true);
    const row = CloudMusicRow((
      platform: AccountPlatform.qq,
      web: false,
    ), AccountItem('42', 'Test', 'Solo'));
    final song = TransientTrack(
      owner: Object(),
      historyAccount: account,
      title: 'Test',
      artist: 'Solo',
      durationMs: 60000,
      musicRow: row,
      resolve: (_) => throw StateError('no network'),
    );
    memory.trackOnly = (id) => id == senseTrackId(song);
    await deck.open([song], 0);
    deck.playSeconds(60);
    deck.end();
    expect(memory.week.platformDays, isEmpty);
    memory.platformFavorite('cloud:other', 'Other', true, owner: 'other');
    await deck.jump(0);
    deck.playSeconds(32);
    memory.purgeCloud(keepAccounts: {'mine'});
    expect(memory.events.single.id, senseTrackId(song));
    expect(memory.sample?.heardMs, greaterThan(0));
    memory.trackOnly = null;
    deck.end();
    expect(memory.week.platformDays, {'Solo': 1});
    await reopen();
    expect(memory.week.platformDays, {'Solo': 1});
    await memory.clear();
    expect(memory.week.platformDays, isEmpty);
    expect(memory.totals, isEmpty);
  });

  test(
    'platform learning retains daily totals only with consent and revokes them',
    () async {
      await memory.setEnabled(true);
      memory.platformFavorite('cloud:x', '南岸', true);
      expect(memory.totals, isEmpty);
      await memory.setPlatformLearning(true);
      memory.platformFavorite('cloud:y', '北岸', true);
      await reopen();
      expect(memory.platformLearning, true);
      expect(memory.events, isEmpty);
      expect(memory.totals.keys.single.$2, '北岸');
      await memory.setPlatformLearning(false);
      await reopen();
      expect(memory.totals, isEmpty);
      expect(memory.platformLearning, false);
    },
  );

  test(
    'cloud listens are account-bound, purged on logout and never serialized',
    () async {
      account = 'session-account';
      final cloud = TransientTrack(
        owner: Object(),
        historyAccount: account,
        title: 'Cloud',
        artist: 'Artist',
        durationMs: 60000,
        musicRow: const CloudMusicRow((
          platform: AccountPlatform.qq,
          web: true,
        ), AccountItem('track-id', 'Cloud', 'Artist')),
        resolve: (_) => throw StateError('never used'),
      );
      await memory.setEnabled(true);
      await deck.open([cloud], 0);
      deck.playSeconds(60);
      deck.end();
      await store.toggleFavorite(_song);
      expect(memory.events.first.id, startsWith('cloud:'));
      await memory.flush();
      final json = await File('${dir.path}/sense-memory.json').readAsString();
      expect(json, isNot(contains('cloud:')));
      expect(json, isNot(contains(account)));
      await deck.jump(0);
      deck.playSeconds(60);
      account = 'changed';
      memory.purgeCloud();
      deck.end();
      expect(memory.events.single.reason, 'favorite');
      await deck.jump(0);
      deck.playSeconds(60);
      deck.end();
      expect(memory.count, 1);
      await reopen();
      expect(memory.events.single.reason, 'favorite');
    },
  );
}
