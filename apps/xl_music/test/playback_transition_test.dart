import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/playback.dart';

class _Output implements PlaybackOutput {
  final _clock = StreamController<({int source, Duration time})>.broadcast(
    sync: true,
  );
  final _end = StreamController<({int source, bool failed})>.broadcast(
    sync: true,
  );
  final paths = <String>[];
  final resumedAt = <double>[];
  final gains = <double>[];
  final seeks = <Duration>[];
  bool playing = false;
  bool failLoad = false;
  bool failResume = false;
  bool disposed = false;
  double volume = 100;
  int source = 0;
  int seconds = 24;

  @override
  Stream<({int source, Duration time})> get clock => _clock.stream;
  @override
  Stream<({int source, bool failed})> get endings => _end.stream;
  void tick(int ms) =>
      _clock.add((source: source, time: Duration(milliseconds: ms)));
  void finish({bool failed = false, int? id}) =>
      _end.add((source: id ?? source, failed: failed));

  @override
  Future<Duration?> load(
    String path,
    int source, {
    required bool Function() cancelled,
  }) async {
    paths.add(path);
    this.source = source;
    playing = false;
    if (cancelled() || failLoad) return null;
    return Duration(seconds: seconds);
  }

  @override
  Future<void> resume() async {
    if (failResume) throw StateError('offline output failure');
    resumedAt.add(volume);
    playing = true;
  }

  @override
  Future<void> pause() async => playing = false;
  @override
  Future<void> stop() async => playing = false;
  @override
  Future<void> seek(Duration time) async => seeks.add(time);
  @override
  Future<void> setVolume(double value) async {
    if (disposed) throw StateError('write after close');
    gains.add(value);
    volume = value;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    playing = false;
    await _end.close();
    await _clock.close();
  }
}

Future<void> _waitFor(bool Function() condition) async {
  final time = Stopwatch()..start();
  while (!condition() && time.elapsed < const Duration(seconds: 3)) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(condition(), isTrue);
}

void main() {
  late Directory root;
  late PlaybackDeck deck;
  late _Output first;
  late _Output spare;
  late List<LibraryTrack> songs;
  late List<String> errors;
  late int spareCreations;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-transition-');
    songs = [
      for (var i = 0; i < 6; i++)
        LibraryTrack(
          path: '${root.path}/$i.wav',
          title: 'song $i',
          album: '',
          artist: '',
          durationMs: 24000,
        ),
    ];
    for (final track in songs) {
      await File(track.path).create();
    }
    first = _Output();
    spare = _Output();
    spareCreations = 0;
    deck = PlaybackDeck(
      first,
      root: root,
      random: Random(7),
      createTransitionOutput: () async {
        spareCreations++;
        return spare;
      },
    );
    errors = [];
    deck.errors.stream.listen(errors.add);
  });
  tearDown(() async {
    deck.dispose();
    await deck.closed;
    expect(first.disposed, isTrue);
    if (spareCreations != 0) expect(spare.disposed, isTrue);
    expect(errors, isEmpty);
    await root.delete(recursive: true);
  });

  Future<void> startMix([List<LibraryTrack>? rows]) async {
    deck.smartTransition = true;
    await deck.open(rows ?? songs, 0);
    first.tick(18000);
    await _waitFor(() => spare.paths.isNotEmpty);
    expect(spare.playing, isFalse);
    first.tick(20000);
    await _waitFor(() => spare.playing);
    expect(spare.resumedAt.last, 0);
    first.tick(22000);
    await deck.savePlaybackState();
    expect(first.playing && spare.playing, isTrue);
  }

  test(
    'off by default, no duplicate play for repeat-one or very short clips',
    () async {
      await deck.open(songs, 0);
      first.tick(22000);
      await deck.savePlaybackState();
      await deck.setMode(PlayMode.repeatOne);
      deck.smartTransition = true;
      await deck.savePlaybackState();
      expect(spareCreations, 0);
      await deck.openInMode([songs[0], songs[0]], 0, PlayMode.repeatAll);
      first.tick(22000);
      await deck.savePlaybackState();
      first.seconds = 4;
      await deck.open(songs, 0);
      first.tick(3000);
      await deck.savePlaybackState();
      expect(spareCreations, 0);
    },
  );

  test(
    'power remains constant and EOF transfers the playing decoder exactly once',
    () async {
      await startMix();
      expect(deck.current, same(songs[0]));
      expect(first.volume, closeTo(100 / sqrt2, .01));
      expect(spare.volume, closeTo(first.volume, .01));
      await deck.setVolume(44);
      expect(
        first.volume * first.volume + spare.volume * spare.volume,
        closeTo(44 * 44, .01),
      );
      spare.tick(2100);
      expect(deck.position.value, const Duration(seconds: 22));
      final old = first.source;
      first.finish();
      await deck.savePlaybackState();
      expect(deck.current, same(songs[1]));
      expect(deck.position.value.inMilliseconds, 2100);
      expect(spare.volume, 44);
      expect(spare.paths, [songs[1].path]);
      expect(spare.resumedAt, hasLength(1));
      expect(first.playing, isFalse);
      expect(deck.playing, isTrue);
      first.finish(failed: true, id: old);
      spare.tick(21000);
      await _waitFor(() => first.playing);
      spare.finish();
      await deck.savePlaybackState();
      expect(deck.current, same(songs[2]));
      expect(first.volume, 44);
      expect(spareCreations, 1);
    },
  );

  test('pause, fade in and system suspension affect both decoders', () async {
    await startMix();
    deck.fadePlayback = true;
    await deck.toggle();
    expect(first.playing || spare.playing || deck.playing, isFalse);
    expect(first.gains, contains(0));
    expect(spare.gains.skip(1), contains(0));
    await deck.toggle();
    expect(first.playing && spare.playing && deck.playing, isTrue);
    expect(spare.resumedAt.last, 0);
    expect(first.volume, closeTo(spare.volume, .01));
    await deck.suspendPlayback(sleeping: true);
    await deck.wakePlayback();
    expect(first.playing || spare.playing || deck.playing, isFalse);
    await deck.toggle();
    await deck.seek(const Duration(seconds: 10));
    expect(first.playing, isTrue);
    expect(spare.playing, isFalse);
    expect(first.volume, deck.volume);
    expect(deck.current, same(songs[0]));
  });

  test('restart restores the audible queue item and master volume on each side of EOF', () async {
    Future<PlaybackDeck> restart() async {
      await deck.savePlaybackState();
      final folder = await root.createTemp('snapshot-');
      await File('${root.path}/playback.json')
          .copy('${folder.path}/playback.json');
      final output = _Output();
      final restored = PlaybackDeck(output, root: folder);
      addTearDown(() async {
        restored.dispose();
        await restored.closed;
      });
      await restored.restorePlaybackState();
      expect(restored.playing, isFalse);
      expect(output.paths, isEmpty);
      expect(restored.volume, 52);
      expect(output.volume, 52);
      expect(restored.mode, PlayMode.repeatOne);
      final position = restored.position.value;
      await restored.toggle();
      expect(output.seeks.single, position);
      expect(restored.playing, isTrue);
      return restored;
    }

    deck.smartTransition = true;
    await deck.openInMode(songs, 0, PlayMode.repeatOne);
    await deck.setVolume(52);
    await deck.playNext(songs.last);
    first.tick(20000);
    await _waitFor(() => spare.playing);
    first.tick(22000);
    spare.tick(2000);
    final before = await restart();
    expect(before.current, songs.first);
    expect(before.position.value, const Duration(seconds: 22));
    await before.step(1);
    expect(before.current, songs.last);
    first.finish();
    final after = await restart();
    expect(after.current, songs.last);
    expect(after.position.value, const Duration(seconds: 2));
    await after.step(1);
    expect(after.current, songs[1]);
  });

  test(
    'cloud to local releases only the completed stream, even after logout',
    () async {
      final audio = await File('${root.path}/session-only').create();
      var releases = 0;
      final cloud = TransientTrack(
        owner: Object(),
        title: 'session',
        artist: '',
        durationMs: 24000,
        resolve: (_) async => (
          path: audio.path,
          release: () async {
            releases++;
            await audio.delete();
          },
        ),
      );
      await startMix([cloud, songs.first, songs.last]);
      expect(await audio.exists(), isTrue);
      spare.tick(1700);
      first.finish();
      await deck.savePlaybackState();
      expect(deck.current, same(songs.first));
      expect(deck.position.value.inMilliseconds, 1700);
      expect(releases, 1);
      expect(await audio.exists(), isFalse);
      final saved = File('${root.path}/playback.json').readAsStringSync();
      expect(saved, isNot(contains(cloud.path)));
      expect(saved, isNot(contains(audio.path)));
      expect(saved, isNot(contains(jsonEncode(audio.path))));
      expect(saved, isNot(contains(cloud.title)));
      final tracks = jsonDecode(saved)['tracks'] as List;
      expect(tracks.whereType<Map>().map((row) => row['path']), contains(songs.first.path));
      await deck.revokeTransientPlayback(cloud.owner);
      expect(deck.index, 0);
      expect(deck.current, same(songs.first));
      expect(spare.playing && deck.playing, isTrue);
      expect(spare.paths, [songs.first.path]);
      expect(releases, 1);
      expect(File(songs.first.path).existsSync(), isTrue);
    },
  );

  for (final pause in [false, true]) {
    test(
      'removing the outgoing song mid-fade preserves the pause state ($pause)',
      () async {
        await startMix();
        if (pause) await deck.toggle();
        final old = first.source;
        final pending = spare.source;
        await deck.removeAt(0);
        first.finish(id: old);
        spare.finish(id: pending);
        await deck.savePlaybackState();
        expect(deck.current, same(songs[1]));
        expect(deck.index, 0);
        expect(deck.playing, !pause);
        expect(spare.playing, isFalse);
        expect(first.playing, !pause);
        expect(first.volume, deck.volume);
        expect(first.paths.last, songs[1].path);
      },
    );
  }

  test(
    'the shorter track limits overlap and setting controls subsequent starts',
    () async {
      spare.seconds = 8;
      deck.smartTransition = true;
      deck.transitionSeconds = 6;
      await deck.open(songs, 0);
      first.tick(18000);
      await _waitFor(() => spare.paths.isNotEmpty);
      first.tick(21000);
      await deck.savePlaybackState();
      expect(spare.playing, isFalse);
      first.tick(22000);
      await _waitFor(() => spare.playing);
      first.tick(23000);
      await deck.savePlaybackState();
      expect(first.volume, closeTo(spare.volume, .01));
      deck.smartTransition = false;
      await deck.savePlaybackState();
      expect(spare.playing, isFalse);
      expect(first.volume, 100);
      expect(deck.current, same(songs[0]));
    },
  );

  test(
    'changing next or deleting a preview keeps the outgoing song uninterrupted',
    () async {
      await startMix();
      await deck.moveToNext(4, songs[4]);
      expect(first.playing, isTrue);
      expect(spare.playing, isFalse);
      expect(first.volume, 100);
      first.tick(22100);
      await _waitFor(() => spare.playing);
      expect(spare.paths.last, songs[4].path);
      await deck.removeAt(1);
      expect(spare.playing, isFalse);
      first.finish();
      await deck.savePlaybackState();
      expect(deck.current, same(songs[1]));
      expect(deck.playing, isTrue);
    },
  );

  test(
    'an explicit insert wins even in repeat-one mode and is consumed at EOF',
    () async {
      deck.smartTransition = true;
      await deck.openInMode(songs.take(2).toList(), 0, PlayMode.repeatOne);
      await deck.playNext(songs[5]);
      await deck.playNext(songs[4]);
      first.tick(21000);
      await _waitFor(() => spare.playing);
      expect(spare.paths.single, songs[5].path);
      first.finish();
      await deck.savePlaybackState();
      expect(deck.current, same(songs[5]));
      spare.finish();
      await deck.savePlaybackState();
      expect(deck.current, same(songs[4]));
      spare.finish();
      await deck.savePlaybackState();
      expect(deck.current, same(songs[4]));
    },
  );

  test(
    'previewing shuffle does not advance the order or its back button',
    () async {
      final plain = _Output();
      final reference = PlaybackDeck(plain, random: Random(7));
      addTearDown(() async {
        reference.dispose();
        await reference.closed;
      });
      deck.smartTransition = true;
      await deck.openInMode(songs, 0, PlayMode.shuffle);
      await reference.openInMode(songs, 0, PlayMode.shuffle);
      var active = first;
      for (var step = 0; step < songs.length * 2; step++) {
        final other = active == first ? spare : first;
        active.tick(22000);
        await _waitFor(() => other.playing);
        active.finish();
        plain.finish();
        await Future.wait([
          deck.savePlaybackState(),
          reference.savePlaybackState(),
        ]);
        expect(deck.current, same(reference.current));
        active = other;
      }
      await deck.step(-1);
      await reference.step(-1);
      expect(deck.current, same(reference.current));
    },
  );

  test(
    'late cloud resolution cannot interrupt playback or leak a temporary file',
    () async {
      final owner = Object();
      final pending = Completer<TransientPlaybackFile>();
      final started = Completer<PlaybackLoad>();
      var releases = 0;
      final next = TransientTrack(
        owner: owner,
        title: 'private',
        artist: '',
        durationMs: 24000,
        resolve: (request) {
          started.complete(request);
          return pending.future;
        },
      );
      deck.smartTransition = true;
      await deck.open([songs.first, next, songs.last], 0);
      first.tick(16000);
      final request = await started.future;
      await deck
          .revokeTransientPlayback(owner)
          .timeout(const Duration(seconds: 1));
      expect(request.isCancelled, isTrue);
      expect(deck.current, same(songs.first));
      expect(first.playing, isTrue);
      pending.complete((path: songs[3].path, release: () async => releases++));
      await _waitFor(() => releases == 1);
      expect(spare.paths, isEmpty);
      expect(deck.tracks, [songs.first, songs.last]);
    },
  );

  test(
    'a successful cloud handoff moves file ownership once and logout stops it',
    () async {
      var starts = 0;
      var releases = 0;
      final owner = Object();
      final next = TransientTrack(
        owner: owner,
        title: 'private',
        artist: '',
        durationMs: 24000,
        resolve: (request) async {
          starts++;
          return (path: songs.last.path, release: () async => releases++);
        },
      );
      await startMix([songs.first, next]);
      first.finish();
      await deck.savePlaybackState();
      expect(deck.current, same(next));
      expect(starts, 1);
      expect(releases, 0);
      await deck.revokeTransientPlayback(owner);
      expect(releases, 1);
      expect(deck.playing || spare.playing, isFalse);
      expect(deck.tracks, [songs.first]);
    },
  );

  for (final action in ['wait', 'seek', 'pause']) {
    test('one late cloud download at EOF, while user may $action', () async {
      final pending = Completer<TransientPlaybackFile>();
      var starts = 0;
      var releases = 0;
      final next = TransientTrack(
        owner: Object(),
        title: 'private',
        artist: '',
        durationMs: 24000,
        resolve: (request) {
          starts++;
          return pending.future;
        },
      );
      deck.smartTransition = true;
      await deck.open([songs.first, next], 0);
      first.tick(18000);
      await _waitFor(() => starts == 1);
      first.finish();
      await deck.savePlaybackState().timeout(const Duration(seconds: 1));
      if (action == 'seek') await deck.seek(const Duration(seconds: 3));
      if (action == 'pause') await deck.pause();
      pending.complete((
        path: songs.last.path,
        release: () async => releases++,
      ));
      if (action == 'wait') {
        await _waitFor(() => deck.current == next);
        expect(spare.playing, isTrue);
        await deck.clearQueue();
      } else {
        expect(deck.current, same(songs.first));
        expect(deck.playing, action == 'seek');
      }
      await _waitFor(() => releases == 1);
      expect(starts, 1);
    });
  }

  for (final action in [
    'jump',
    'clear',
    'disable',
    'logout',
    'exit',
    'dispose',
  ]) {
    test('a mixing cloud preview is released once on $action', () async {
      var releases = 0;
      final next = TransientTrack(
        owner: Object(),
        title: 'private',
        artist: '',
        durationMs: 24000,
        resolve: (request) async =>
            (path: songs.last.path, release: () async => releases++),
      );
      await startMix([songs.first, next, songs[1]]);
      switch (action) {
        case 'jump':
          await deck.jump(2);
        case 'clear':
          await deck.clearQueue();
        case 'disable':
          deck.smartTransition = false;
          await deck.savePlaybackState();
        case 'logout':
          await deck.revokeTransientPlayback(next.owner);
        case 'exit':
          await deck.prepareForExit();
        case 'dispose':
          deck.dispose();
          await deck.closed;
      }
      expect(releases, 1);
      expect(spare.playing, isFalse);
      if (first.playing) expect(first.volume, deck.volume);
    });
  }

  for (final failure in ['decode', 'start', 'interruption']) {
    test(
      'secondary $failure failure falls back to normal EOF with no queue jump',
      () async {
        deck.smartTransition = true;
        spare.failLoad = failure == 'decode';
        spare.failResume = failure == 'start';
        await deck.open(songs, 0);
        first.tick(21000);
        await _waitFor(() => spare.paths.isNotEmpty);
        if (failure == 'interruption') {
          await _waitFor(() => spare.playing);
          spare.finish(failed: true);
        }
        await deck.savePlaybackState();
        first.tick(23000);
        await deck.savePlaybackState();
        expect(deck.current, same(songs[0]));
        expect(first.volume, 100);
        expect(first.playing, isTrue);
        expect(spare.paths, hasLength(1));
        first.finish();
        await deck.savePlaybackState();
        expect(deck.current, same(songs[1]));
        expect(first.paths.last, songs[1].path);
      },
    );
  }
}
