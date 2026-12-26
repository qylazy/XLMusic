import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/cloud_playback.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/sense/memory.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/unified_music.dart';

class _Library extends Fake implements Library {
  _Library(this.songs);
  final List<LibraryTrack> songs;
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => songs;
}

final class _Output extends Fake implements PlaybackOutput {
  final _clock = StreamController<({int source, Duration time})>.broadcast(
    sync: true,
  );
  final _end = StreamController<({int source, bool failed})>.broadcast(
    sync: true,
  );
  final loaded = <String>[];
  int source = 0;
  bool playing = false;

  @override
  Stream<({int source, Duration time})> get clock => _clock.stream;
  @override
  Stream<({int source, bool failed})> get endings => _end.stream;

  void tick(int second) =>
      _clock.add((source: source, time: Duration(seconds: second)));
  void done({bool failed = false}) =>
      _end.add((source: source, failed: failed));

  @override
  Future<Duration?> load(
    String path,
    int source, {
    required bool Function() cancelled,
  }) async {
    this.source = source;
    loaded.add(path);
    return const Duration(seconds: 30);
  }

  @override
  Future<void> seek(Duration time) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> pause() async => playing = false;
  @override
  Future<void> resume() async => playing = true;
  @override
  Future<void> stop() async => playing = false;
  @override
  Future<void> dispose() async {
    await _clock.close();
    await _end.close();
  }
}

final class _Account extends Fake
    implements QrAccountProvider, QrStreamProvider {
  @override
  final methods = const {'app': '音乐 App'};
  @override
  final hosts = const ['example.invalid'];
  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'mock',
        interval: const Duration(milliseconds: 1),
      );
  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: 'mock');
  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => const AccountProfile('mock-account', '测试');
}

void main() {
  late Directory root;
  late PlaybackDeck deck;
  late _Output output, spare;
  late List<LibraryTrack> songs;
  late List<PlaybackEnd> ends;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-sense-deck-');
    songs = [
      for (var i = 0; i < 6; i++)
        LibraryTrack(
          path: '${root.path}/$i.wav',
          title: 'Track $i',
          artist: '',
          album: '',
          durationMs: 30000,
        ),
    ];
    for (final item in songs) {
      await File(item.path).create();
    }
    output = _Output();
    spare = _Output();
    deck = PlaybackDeck(
      output,
      random: Random(123),
      createTransitionOutput: () async => spare,
    );
    ends = [];
    deck.ends.listen(ends.add);
  });
  tearDown(() async {
    deck.dispose();
    await deck.closed;
    await root.delete(recursive: true);
  });

  test('play all and shuffle cannot create a direct artist preference from their first song', () async {
    final store = CollectionStore(null, deck, _Library(songs));
    addTearDown(store.dispose);
    await store.load();
    var elapsed = Duration.zero;
    final memory = SenseMemory(null, deck, store, elapsed: () => elapsed);
    addTearDown(memory.dispose);
    await memory.setEnabled(true);
    await deck.openQueue(songs, 0);
    expect(memory.sample!.automatic, isTrue);
    expect(memory.sample!.recommended, isFalse);
    for (final second in [10, 20, 30]) {
      elapsed += const Duration(seconds: 10);
      output.tick(second);
    }
    output.done();
    await deck.savePlaybackState();
    expect(memory.events.single.direct, isFalse);
    expect(memory.events.single.recommended, isFalse);
    await deck.openQueue(songs, 2, mode: PlayMode.shuffle);
    expect(deck.mode, PlayMode.shuffle);
    expect(memory.sample!.automatic, isTrue);
    await deck.jump(0);
    expect(memory.sample!.automatic, isFalse);
    await deck.open(songs, 0);
    expect(memory.sample!.automatic, isFalse);
  });

  test('real deck assigns selection provenance per occurrence, including repeats and undo', () async {
    final store = CollectionStore(null, deck, _Library(songs));
    addTearDown(store.dispose);
    await store.load();
    var elapsed = Duration.zero;
    final memory = SenseMemory(null, deck, store, elapsed: () => elapsed);
    addTearDown(memory.dispose);
    await memory.setEnabled(true);
    Future<void> finish() async {
      for (final second in [10, 20, 30]) {
        elapsed += const Duration(seconds: 10);
        output.tick(second);
      }
      output.done();
      await deck.savePlaybackState();
    }

    await deck.openRecommendations([songs[0], songs[1]], 0, scene: '专注');
    expect(memory.sample!.recommended, isTrue);
    final more = await deck.appendTracks([songs[3]], recommendationScene: '驾驶');
    expect(await more!.undo(), 1);
    await deck.playNext(songs[0]);
    await finish();
    expect(memory.events.single.scene, '专注');
    expect(memory.events.single.recommended, isTrue);
    expect(memory.sample!.recommended, isFalse);
    expect(memory.sample!.automatic, isFalse);
    await finish();
    expect(memory.events.last.direct, isTrue);
    expect(memory.sample!.scene, '专注');
    await deck.open([songs[2], songs[3]], 0);
    expect(memory.sample!.automatic, isFalse);
    await finish();
    expect(memory.sample!.automatic, isTrue);
    await deck.queueLocalMix(songs[3], [songs[4]]);
    await finish();
    expect(memory.sample!.recommended, isTrue);
    await deck.open([songs[5]], 0);
    await deck.setMode(PlayMode.repeatOne);
    await finish();
    expect(memory.sample!.automatic, isTrue);
    await deck.jump(0);
    expect(memory.sample!.automatic, isFalse);
    await deck.setMode(PlayMode.sequential);
    await deck.openRecommendations(
      [songs[2], songs[3]],
      0,
      scene: '阅读',
      pickedTrack: true,
    );
    expect(memory.sample!.recommended, isFalse);
    await finish();
    expect(memory.events.last.direct, isTrue);
    expect(memory.events.last.scene, '阅读');
    expect(memory.sample!.recommended, isTrue);
    await deck.jump(1);
    expect(memory.sample!.recommended, isFalse);
  });

  test(
    'only foreground listens end, and system interruption cannot count as skip',
    () async {
      await deck.open(songs, 0);
      final seeking = <bool>[];
      deck.position.addListener(() => seeking.add(deck.seeking));
      await deck.seek(const Duration(seconds: 5));
      output.tick(6);
      expect(seeking, [true, false]);
      await deck.pause();
      await deck.toggle();
      expect(ends, isEmpty);
      await deck.suspendPlayback(sleeping: true);
      await deck.wakePlayback();
      await deck.step(1);
      await deck.jump(3);
      await deck.open(songs, 4);
      await deck.removeAt(4);
      await deck.clearQueue();
      expect(ends, [
        (track: songs[0], reason: PlaybackEndReason.interrupted),
        (track: songs[1], reason: PlaybackEndReason.skipped),
        (track: songs[3], reason: PlaybackEndReason.replaced),
        (track: songs[4], reason: PlaybackEndReason.removed),
        (track: songs[5], reason: PlaybackEndReason.removed),
      ]);
    },
  );

  test(
    'repeat, duplicate EOF, missing files and decoder failures are distinct',
    () async {
      deck.skipOnFailure = true;
      await deck.open(songs, 0);
      await deck.setMode(PlayMode.repeatOne);
      output.done();
      output.done();
      await deck.savePlaybackState();
      expect(deck.current, songs.first);
      await deck.setMode(PlayMode.sequential);
      await File(songs[1].path).delete();
      output.done(failed: true);
      await deck.savePlaybackState();
      expect(deck.current, songs[2]);
      expect(ends, [
        (track: songs[0], reason: PlaybackEndReason.completed),
        (track: songs[0], reason: PlaybackEndReason.failed),
        (track: songs[1], reason: PlaybackEndReason.failed),
      ]);
    },
  );

  test(
    'append and undo maintain explicit play-next, index, clock and decoder',
    () async {
      await deck.open([songs[0], songs[1]], 1);
      await deck.playNext(songs[3]);
      output.tick(8);
      final result = await deck.appendTracks([
        songs[4],
        songs[5],
        songs[0],
      ], limit: 5);
      expect(result!.tracks, [songs[4], songs[5]]);
      expect(deck.upcomingTrack, songs[3]);
      expect(await result.undo(), 2);
      expect(await result.undo(), 0);
      expect(deck.tracks, [songs[0], songs[1], songs[3]]);
      expect(deck.index, 1);
      expect(deck.position.value, const Duration(seconds: 8));
      expect(deck.playing, isTrue);
      expect(output.loaded, [songs[1].path]);
      expect(ends, isEmpty);
    },
  );

  test(
    'edited and previously played occurrences are protected from undo',
    () async {
      await deck.open([songs[0]], 0);
      final receipt = await deck.appendTracks([songs[1], songs[1], songs[2]]);
      await deck.step(1);
      await deck.jump(0);
      expect(await receipt!.undo(), 2);
      expect(deck.tracks, [songs[0], songs[1]]);
      final second = await deck.appendTracks([songs[3], songs[4]]);
      await deck.moveToNext(2, songs[3]);
      expect(await second!.undo(), 1);
      expect(deck.tracks, [songs[0], songs[3], songs[1]]);
      expect(deck.upcomingTrack, songs[3]);
    },
  );

  test(
    'reject stale plans, queue edits and cancellation before applying',
    () async {
      await deck.open(songs, 0);
      final edit = deck.move(1, 3);
      final raced = deck.appendTracks([songs[5]]);
      await edit;
      expect(await raced, isNull);
      var valid = true;
      final cancelled = deck.appendTracks([songs[2]], stillValid: () => valid);
      valid = false;
      expect(await cancelled, isNull);
      expect(deck.tracks.length, songs.length);
      expect(ends, isEmpty);
    },
  );

  test(
    'shuffle preserves its preview and visits the appended tail before refill',
    () async {
      await deck.open([songs[0], songs[1]], 0);
      await deck.setMode(PlayMode.shuffle);
      final preview = deck.upcomingTrack;
      final receipt = await deck.appendTracks([songs[2], songs[3]]);
      expect(deck.upcomingTrack, preview);
      await deck.step(1);
      expect(deck.current, songs[1]);
      await deck.step(1);
      expect(deck.current, songs[2]);
      expect(await receipt!.undo(), 1);
      for (var i = 0; i < 10; i++) {
        await deck.step(1);
        expect(deck.current, isNot(songs[3]));
      }
    },
  );

  test(
    'crossfade reserves an appended song and only reports at handoff',
    () async {
      deck.smartTransition = true;
      await deck.open([songs[0]], 0);
      final receipt = await deck.appendTracks([
        songs[1],
        songs[2],
      ], recommendationScene: '通勤');
      output.tick(27);
      final wait = Stopwatch()..start();
      while (!spare.playing && wait.elapsed < const Duration(seconds: 3)) {
        await Future<void>.delayed(const Duration(milliseconds: 3));
      }
      expect(spare.playing, isTrue);
      expect(await receipt!.undo(), 1);
      expect(ends, isEmpty);
      output.done();
      await deck.savePlaybackState();
      expect(deck.current, songs[1]);
      expect(deck.recommendationScene, '通勤');
      expect(ends, [(track: songs[0], reason: PlaybackEndReason.completed)]);
      await deck.clearQueue();
      expect(ends.last, (track: songs[1], reason: PlaybackEndReason.removed));
    },
  );

  test(
    'mixed append validates cloud owner again before commit, revokes on logout',
    () async {
      const platform = AccountPlatform.qq;
      final accounts = AccountController.withDependencies(
        qrProviders: {platform: _Account()},
        nativeCall: (_, _) async => null,
      );
      final cloud = CloudPlayback(deck, accounts);
      addTearDown(accounts.dispose);
      addTearDown(cloud.dispose);
      await accounts.install(platform);
      await accounts.setEnabled(platform, true);
      await accounts.startQrLogin(platform);
      await deck.open([songs[0]], 0);
      const row = CloudMusicRow((
        platform: platform,
        web: false,
      ), AccountItem('372', '合成歌曲', '测试'));
      final receipt = await cloud.appendRows([row, LocalMusicRow(songs[1])]);
      expect(receipt!.tracks.first, isA<TransientTrack>());
      expect(output.loaded, [songs[0].path]);
      final pending = cloud.appendRows([row]);
      await accounts.logout(platform);
      expect(await pending, isNull);
      await deck.savePlaybackState();
      expect(deck.tracks, [songs[0], songs[1]]);
      expect(deck.playing, isTrue);
      expect(ends, isEmpty);
    },
  );
}
