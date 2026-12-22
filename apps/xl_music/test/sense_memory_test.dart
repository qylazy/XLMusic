import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sense/memory.dart';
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
    memory.setSession(scene: '专注', recommended: {senseTrackId(_song)!});
    await deck.setMode(PlayMode.repeatOne);
    await deck.open([_song, _other], 0);
    deck.playSeconds(58);
    expect(memory.count, 0);
    deck.end();
    deck.end();
    await deck.jump(0);
    deck.playSeconds(60);
    deck.end();
    memory.extendSession({senseTrackId(_other)!});
    await deck.jump(1);
    deck.playSeconds(60);
    deck.end();
    await reopen();
    expect(memory.count, 2);
    expect(memory.events.map((e) => e.id), [
      senseTrackId(_song),
      senseTrackId(_other),
    ]);
    expect(memory.events.map((e)=>e.heardMs),[58000,60000]);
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
      memory.setSession(scene: '运动', recommended: {senseTrackId(_other)!});
      deck.end(PlaybackEndReason.replaced);
      await deck.open([_other], 0);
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
