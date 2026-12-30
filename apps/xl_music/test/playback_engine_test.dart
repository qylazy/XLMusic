import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/playback.dart';

const _length = Duration(seconds: 10);

Future<Map<String, dynamic>> _readState(File file) async =>
    jsonDecode(await file.readAsString()) as Map<String, dynamic>;

Future<Map<String, dynamic>> _waitForCursor(
  File file,
  bool Function(Map<String, dynamic>) matches,
) async {
  final timeout = Stopwatch()..start();
  while (timeout.elapsed < const Duration(seconds: 3)) {
    if (await file.exists()) {
      final state = await _readState(file);
      if (matches(state)) return state;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Playback cursor did not reach the expected state');
}

class _Output implements PlaybackOutput {
  final _clock = StreamController<({int source, Duration time})>.broadcast(
    sync: true,
  );
  final _endings = StreamController<({int source, bool failed})>.broadcast(
    sync: true,
  );
  final loads = <String>[];
  final seeks = <Duration>[];
  final bad = <String>{};
  Future<void> Function(String, int)? beforeLoad;
  int? source;
  int resumes = 0;
  double volume = 100;
  final volumeChanges = <double>[];

  @override
  Stream<({int source, Duration time})> get clock => _clock.stream;
  @override
  Stream<({int source, bool failed})> get endings => _endings.stream;

  @override
  Future<Duration?> load(
    String path,
    int source, {
    required bool Function() cancelled,
  }) async {
    loads.add(path);
    this.source = source;
    await beforeLoad?.call(path, source);
    return cancelled() || bad.contains(path) ? null : _length;
  }

  void tick(Duration time) => _clock.add((source: source!, time: time));
  void finish({int? source, bool failed = false}) =>
      _endings.add((source: source ?? this.source!, failed: failed));

  @override
  Future<void> resume() async => resumes++;
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seek(Duration time) async => seeks.add(time);
  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
    volumeChanges.add(volume);
  }

  @override
  Future<void> dispose() async {
    await _clock.close();
    await _endings.close();
  }
}

class _FocusDeck extends PlaybackDeck {
  _FocusDeck(super.output);
  bool deny = false;
  int requests = 0;
  int releases = 0;

  @override
  Future<void> activateOutput() async {
    requests++;
    if (deny) throw StateError('focus denied');
  }

  @override
  Future<void> deactivateOutput() async {
    releases++;
  }
}

void main() {
  late Directory root;
  late List<LibraryTrack> songs;
  late _Output output;
  late PlaybackDeck deck;
  late File snapshotFile;
  late File cursorFile;

  Future<({PlaybackDeck deck, _Output output})> restartFromCheckpoint() async {
    final copy = await root.createTemp('checkpoint-');
    await snapshotFile.copy('${copy.path}/playback.json');
    if (await cursorFile.exists()) {
      await cursorFile.copy('${copy.path}/playback-cursor.json');
    }
    final output = _Output();
    final restored = PlaybackDeck(output, root: copy);
    addTearDown(() async {
      restored.dispose();
      await restored.closed;
      await copy.delete(recursive: true);
    });
    await restored.restorePlaybackState();
    return (deck: restored, output: output);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-playback-test-');
    snapshotFile = File('${root.path}/playback.json');
    cursorFile = File('${root.path}/playback-cursor.json');
    songs = [
      for (var i = 0; i < 12; i++)
        LibraryTrack(
          path: '${root.path}/$i.wav',
          title: '第 $i 首',
          artist: '歌手',
          album: '专辑',
          durationMs: _length.inMilliseconds,
        ),
    ];
    for (final song in songs) {
      await File(song.path).create();
    }
    output = _Output();
    deck = PlaybackDeck(output, root: root, random: Random(17));
  });

  test(
    'focus is held on pause and change, released on stop, end and clear',
    () async {
      final output = _Output();
      final player = _FocusDeck(output);
      final session = SystemMediaSession(player);
      addTearDown(() async {
        session.detach();
        player.dispose();
        await player.closed;
      });
      await player.open(songs.take(2).toList(), 0);
      final first = session.mediaItem.value!.id;
      expect(first, isNot(contains(root.path)));
      await session.pause();
      expect(session.mediaItem.value!.id, first);
      expect(player.releases, 0);
      await session.play();
      output.finish();
      await player.savePlaybackState();
      expect(player.playing, isTrue);
      expect(player.releases, 0);
      expect(session.mediaItem.value!.id, isNot(first));
      await session.stop();
      expect(player.releases, 1);
      expect(player.current, songs[1]);
      await session.play();
      output.finish();
      await player.savePlaybackState();
      expect(player.releases, 2);
      expect(player.playing, isFalse);
      await session.play();
      await player.clearQueue();
      expect(player.releases, 3);
      await session.stop();
      expect(player.releases, 3);
    },
  );

  test(
    'denied audio focus keeps the track loaded for an explicit retry',
    () async {
      final output = _Output();
      final player = _FocusDeck(output)
        ..deny = true
        ..skipOnFailure = true;
      addTearDown(() async {
        player.dispose();
        await player.closed;
      });
      final error = player.errors.stream.first;
      await player.open(songs, 3);
      expect(await error, contains('音频焦点'));
      expect(player.requests, 1);
      expect(player.current, songs[3]);
      expect(player.playing, isFalse);
      expect(output.resumes, 0);
      player.deny = false;
      await player.toggle();
      expect(player.requests, 2);
      expect(output.loads, [songs[3].path]);
      expect(player.playing, isTrue);
    },
  );

  test(
    'system cover updates after metadata and rejects stale completions',
    () async {
      final session = SystemMediaSession(deck);
      addTearDown(session.detach);
      final slow = Completer<Uint8List?>();
      final image = await File('assets/branding/xlmusic-app-icon.png')
          .readAsBytes();
      session.setCoverLoader((track) async {
        if (track == songs.first) return slow.future;
        return track == songs[1] ? image : null;
      });
      await deck.open(songs.take(3).toList(), 0);
      expect(session.mediaItem.value?.title, songs.first.title);
      expect(session.mediaItem.value?.artUri, isNull);
      await deck.step(1);
      final item = await session.mediaItem
          .firstWhere((item) => item?.artUri != null)
          .timeout(const Duration(seconds: 5));
      expect(item!.title, songs[1].title);
      final cover = File.fromUri(item.artUri!);
      expect(await cover.readAsBytes(), session.thumbnail);
      expect(session.thumbnail!.length, lessThan(512 * 1024));
      await deck.pause();
      expect(session.mediaItem.value?.artUri, cover.uri);
      await deck.step(1);
      slow.complete(image);
      await Future<void>.delayed(Duration.zero);
      expect(session.mediaItem.value?.title, songs[2].title);
      expect(session.mediaItem.value?.artUri, isNull);
      expect(session.thumbnail, isNull);
    },
  );

  test('local segue queues in order without replacing playback or duplicating the tail', () async {
    await deck.open(songs.take(4).toList(), 0);
    await deck.queueLocalMix(songs.first, [songs[3], songs[5]]);
    expect(deck.current, songs.first);
    expect(deck.tracks, [songs[0], songs[3], songs[5], songs[1], songs[2]]);
    expect(deck.upcomingTrack, songs[3]);
    await deck.step(1);
    expect(deck.upcomingTrack, songs[5]);
    await expectLater(
      deck.queueLocalMix(songs.first, [songs[6]]),
      throwsStateError,
    );
    expect(deck.current, songs[3]);
  });

  tearDown(() async {
    deck.dispose();
    await deck.closed;
    await root.delete(recursive: true);
  });

  test(
    'moving an existing occurrence takes next priority without restarting',
    () async {
      await deck.open([songs[0], songs[1], songs[2], songs[0], songs[3]], 2);
      await deck.seek(const Duration(seconds: 3));
      await deck.setMode(PlayMode.shuffle);
      await deck.moveToNext(0, songs[0]);
      expect(deck.tracks, [songs[1], songs[2], songs[0], songs[0], songs[3]]);
      expect(deck.current, same(songs[2]));
      expect(deck.position.value, const Duration(seconds: 3));
      expect(output.loads, [songs[2].path]);
      await deck.moveToNext(4, songs[3]);
      expect(deck.tracks, [songs[1], songs[2], songs[3], songs[0], songs[0]]);
      await deck.step(1);
      expect(deck.current, same(songs[3]));
      await deck.step(1);
      expect(deck.current, same(songs[0]));
    },
  );

  test(
    'fade ramps playback gain without changing the saved user volume',
    () async {
      await deck.open(songs.take(2).toList(), 0);
      await deck.setVolume(65);
      deck.fadePlayback = true;
      output.volumeChanges.clear();
      await deck.toggle();
      expect(output.volumeChanges.first, lessThan(65));
      expect(output.volumeChanges, contains(0));
      expect(output.volumeChanges.last, 65);
      expect(deck.playing, false);
      expect(deck.volume, 65);
      output.volumeChanges.clear();
      await deck.toggle();
      expect(output.volumeChanges.first, 0);
      expect(output.volumeChanges.last, 65);
      expect(deck.playing, true);
      output.volumeChanges.clear();
      await deck.suspendPlayback();
      expect(output.volumeChanges, isEmpty);
      expect(deck.playing, false);
    },
  );

  test(
    'collection pass keeps decoder, explicit next, metadata and undo intact',
    () async {
      await deck.openRecommendations(songs.take(5).toList(), 1, scene: 'focus');
      await deck.seek(const Duration(seconds: 3));
      await deck.setMode(PlayMode.shuffle);
      await deck.playNext(songs[6]);
      await deck.playNext(songs[7]);
      final old = deck.tracks;
      final edit = await deck.reviseUpcoming(
        snapshot: old,
        anchor: 1,
        add: [songs[10], songs[9]],
        stillValid: () => true,
      );
      expect(deck.mode, PlayMode.sequential);
      expect(deck.tracks, [
        songs[0],
        songs[1],
        songs[6],
        songs[7],
        songs[10],
        songs[9],
      ]);
      expect(deck.upcomingTrack, same(songs[6]));
      expect(deck.recommendationScene, 'focus');
      expect(deck.playing, isTrue);
      expect(deck.position.value, const Duration(seconds: 3));
      expect(output.loads, [songs[1].path]);
      expect(await edit!.undo(), isTrue);
      expect(await edit.undo(), isFalse);
      expect(deck.tracks, old);
      expect(deck.mode, PlayMode.shuffle);
      expect(deck.pendingPositions, [2, 3]);
      final tidy = await deck.reviseUpcoming(
        snapshot: deck.tracks,
        anchor: 1,
        keep: [6, 4],
        stillValid: () => true,
      );
      expect(output.loads, [songs[1].path]);
      await deck.step(1);
      expect(deck.current, same(songs[6]));
      expect(deck.automaticSelection, isFalse);
      expect(await tidy!.undo(), isFalse);
      await deck.step(1);
      await deck.step(1);
      expect(deck.current, same(songs[4]));
      expect(deck.automaticSelection, isTrue);
      expect(deck.recommendationScene, 'focus');
    },
  );

  test(
    'queue-only edit respects repeat one and refuses stale or repeated indices',
    () async {
      await deck.open(songs, 0);
      await deck.setMode(PlayMode.repeatOne);
      final initial = deck.tracks;
      Future<UpcomingEdit?> apply(List<int> keep, {bool valid = true}) =>
          deck.reviseUpcoming(
            snapshot: initial,
            anchor: 0,
            keep: keep,
            stillValid: () => valid,
          );
      expect(await apply([1, 1]), isNull);
      expect(await apply([1], valid: false), isNull);
      expect(await apply([12]), isNull);
      expect(await apply([0, 1]), isNull);
      expect(deck.tracks, same(initial));
      final edit = await apply([3, 2]);
      expect(deck.mode, PlayMode.repeatOne);
      expect(deck.upcomingTrack, same(songs[0]));
      expect(await apply([5]), isNull);
      final fromPlaylist = await deck.reviseUpcoming(
        snapshot: deck.tracks,
        anchor: 0,
        add: [songs[6], songs[2]],
        stillValid: () => true,
      );
      expect(deck.mode, PlayMode.repeatOne);
      expect(deck.upcomingTrack, same(songs[0]));
      expect(await fromPlaylist!.undo(), isTrue);
      await deck.playNext(songs[6]);
      expect(await edit!.undo(), isFalse);
      expect(deck.upcomingTrack, same(songs[6]));
    },
  );

  test('sequential playback stops at the end and repeat-all wraps', () async {
    await deck.open(songs.take(2).toList(), 0);
    output.finish();
    await deck.savePlaybackState();
    expect(deck.index, 1);
    expect(deck.playing, isTrue);
    output.finish();
    await deck.savePlaybackState();
    expect(deck.index, 1);
    expect(deck.playing, isFalse);
    expect(deck.position.value, _length);
    expect(output.loads, songs.take(2).map((song) => song.path));

    await deck.setMode(PlayMode.repeatAll);
    await deck.toggle();
    output.finish();
    await deck.savePlaybackState();
    expect(deck.index, 0);
    expect(deck.playing, isTrue);
  });

  test(
    'repeat-one applies to natural EOF, with inserts ahead of all modes',
    () async {
      await deck.setMode(PlayMode.repeatOne);
      await deck.open(songs.take(2).toList(), 0);
      output.finish();
      await deck.savePlaybackState();
      expect(deck.current, songs[0]);
      await deck.step(1);
      expect(deck.current, songs[1]);

      await deck.playNext(songs[2]);
      await deck.playNext(songs[3]);
      expect(deck.upcomingTrack, songs[2]);
      output.finish();
      await deck.savePlaybackState();
      expect(deck.current, songs[2]);
      output.finish();
      await deck.savePlaybackState();
      expect(deck.current, songs[3]);
    },
  );

  test(
    'shuffle visits each row once per round and supports back and forward',
    () async {
      final queue = songs.take(5).toList();
      await deck.open(queue, 0);
      await deck.setMode(PlayMode.shuffle);
      final first = [deck.current];
      for (var i = 1; i < queue.length; i++) {
        final expected = deck.upcomingTrack;
        expect(deck.upcomingTrack, expected);
        await deck.step(1);
        expect(deck.current, expected);
        first.add(deck.current);
      }
      expect(first.toSet(), queue.toSet());
      await deck.step(-1);
      expect(deck.current, first[3]);
      await deck.step(1);
      expect(deck.current, first[4]);
      final second = <LibraryTrack?>[];
      for (var i = 0; i < queue.length; i++) {
        await deck.step(1);
        second.add(deck.current);
      }
      expect(second.first, isNot(first.last));
      expect(second.toSet(), queue.toSet());
    },
  );

  test(
    'queue moves and non-current removes leave the active load and time alone',
    () async {
      await deck.open(songs.take(4).toList(), 1);
      output.tick(const Duration(seconds: 3));
      await deck.move(1, 3);
      expect(deck.tracks, [songs[0], songs[2], songs[3], songs[1]]);
      expect(deck.index, 3);
      await deck.removeAt(0);
      expect(deck.current, songs[1]);
      expect(deck.index, 2);
      expect(deck.position.value, const Duration(seconds: 3));
      expect(output.loads, [songs[1].path]);
      await deck.removeAt(2);
      expect(deck.current, songs[3]);
      expect(deck.playing, isTrue);
      await deck.clearQueue();
      expect(deck.current, isNull);
      expect(deck.position.value, Duration.zero);
      expect(deck.playing, isFalse);
    },
  );

  test('a large queue keeps duplicate paths as distinct queue rows', () async {
    final many = List.generate(5000, (i) => songs[i % songs.length]);
    await deck.open(many, 4000);
    final selected = deck.current;
    await deck.move(4000, 4900);
    await deck.removeAt(20);
    expect(deck.index, 4899);
    expect(deck.current, selected);
    expect(deck.tracks, hasLength(4999));
    expect(output.loads, [selected!.path]);
    await deck.step(1);
    expect(output.loads, hasLength(2));
  });

  test('clock checkpoints stay small and restart a 12000-row queue', () async {
    await deck.open(songs, 0);
    await deck.seek(const Duration(seconds: 3));
    await deck.pause();
    final smallCursorSize = await cursorFile.length();
    expect(smallCursorSize, lessThan(256));

    final many = List.generate(12000, (i) => songs[i % songs.length]);
    await deck.open(many, 0);
    await deck.savePlaybackState();
    final full = await snapshotFile.readAsString();
    final modified = await snapshotFile.lastModified();
    final generation = (await _readState(snapshotFile))['generation'];
    expect(generation, isA<String>());
    expect(full.length, greaterThan(1000000));
    expect(await cursorFile.exists(), isFalse);

    for (final seconds in [3, 6]) {
      await Future<void>.delayed(const Duration(milliseconds: 5050));
      output.tick(Duration(seconds: seconds));
      final cursor = await _waitForCursor(
        cursorFile,
        (state) => state['positionMs'] == seconds * 1000,
      );
      expect(cursor['generation'], generation);
      expect(cursor, isNot(contains('tracks')));
      expect(await cursorFile.length(), smallCursorSize);
      expect(await snapshotFile.lastModified(), modified);
      expect(await snapshotFile.readAsString(), full);
    }

    output.tick(const Duration(seconds: 7));
    await deck.pause();
    final restored = await restartFromCheckpoint();
    expect(restored.deck.tracks, hasLength(12000));
    expect(restored.deck.playing, isFalse);
    expect(restored.output.loads, isEmpty);
    expect(restored.deck.position.value, const Duration(seconds: 7));
    await restored.deck.toggle();
    expect(restored.output.seeks, [const Duration(seconds: 7)]);
  });

  test(
    'queue snapshots round-trip disc and track tags alongside legacy rows',
    () async {
      final tagged = LibraryTrack(
        path: songs.first.path,
        title: 'Second disc',
        artist: 'Artist',
        album: 'Live',
        durationMs: songs.first.durationMs,
        discNumber: 2,
        trackNumber: 12,
      );
      await deck.open([tagged, songs[1]], 0);
      await deck.savePlaybackState();
      final restored = await restartFromCheckpoint();
      expect(restored.deck.tracks, [tagged, songs[1]]);
    },
  );

  test(
    'cursor restores selection and consumes inserts across missing files',
    () async {
      await deck.open(songs.take(4).toList(), 0);
      await deck.playNext(songs[4]);
      await deck.playNext(songs[5]);
      await deck.playNext(songs[6]);
      await deck.savePlaybackState();
      final snapshot = await snapshotFile.readAsString();
      await deck.jump(1);
      await deck.jump(5);
      await deck.setMode(PlayMode.repeatAll);
      await deck.setVolume(37);
      await deck.seek(const Duration(seconds: 4));
      await deck.pause();
      expect(await snapshotFile.readAsString(), snapshot);
      expect((await _readState(cursorFile))['next'], [2, 3]);
      await File(songs[0].path).delete();
      await File(songs[5].path).delete();

      final restored = (await restartFromCheckpoint()).deck;
      expect(restored.index, 3);
      expect(restored.current, songs[2]);
      expect(restored.volume, 37);
      expect(restored.mode, PlayMode.repeatAll);
      expect(restored.position.value, const Duration(seconds: 4));
      await restored.step(1);
      expect(restored.current, songs[6]);
    },
  );

  test('invalid or stale cursors fall back to the latest snapshot', () async {
    await deck.open(songs, 0);
    await deck.seek(const Duration(seconds: 2));
    await deck.savePlaybackState();
    await deck.jump(3);
    await deck.seek(const Duration(seconds: 4));
    await deck.pause();
    final cursor = await _readState(cursorFile);
    final invalid = [
      '{',
      List.filled(1024, ' ').join() + jsonEncode(cursor),
      jsonEncode({...cursor, 'index': songs.length}),
      jsonEncode({...cursor, 'positionMs': -1}),
      jsonEncode({
        ...cursor,
        'next': [4],
      }),
      jsonEncode({...cursor, 'generation': 'other'}),
    ];
    for (final contents in invalid) {
      await cursorFile.writeAsString(contents);
      final restored = (await restartFromCheckpoint()).deck;
      expect(restored.current, songs[0]);
      expect(restored.position.value, const Duration(seconds: 2));
    }

    await deck.savePlaybackState();
    final latest = await _readState(snapshotFile);
    expect(latest['generation'], isNot(cursor['generation']));
    expect(await cursorFile.exists(), isFalse);
    await cursorFile.writeAsString(jsonEncode({...cursor, 'positionMs': 9000}));
    final restored = (await restartFromCheckpoint()).deck;
    expect(restored.current, songs[3]);
    expect(restored.position.value, const Duration(seconds: 4));
  });

  test('autoplay never substitutes a neighbor or a fresh library after a missing selection', () async {
    await deck.open(songs, 3);
    await deck.seek(const Duration(seconds: 2));
    await deck.savePlaybackState();
    await File(songs[3].path).delete();
    final after = await restartFromCheckpoint();
    expect(after.deck.missingStartupTrack, isTrue);
    expect(after.deck.canStartLibrary, isFalse);
    await after.deck.resumeOnStartup();
    expect(after.output.loads, isEmpty);
    expect(after.deck.position.value, Duration.zero);
    await after.deck.toggle();
    expect(after.output.loads, [songs[4].path]);
  });

  test('a failed startup decode stays on the saved song, and explicit clearing stays empty', () async {
    await deck.open(songs, 3);
    await deck.savePlaybackState();
    final after = await restartFromCheckpoint();
    after.output.bad.add(songs[3].path);
    await after.deck.resumeOnStartup();
    expect(after.output.loads, [songs[3].path]);
    expect(after.deck.current, songs[3]);
    expect(after.deck.playing, isFalse);
    await deck.clearQueue();
    final cleared = await restartFromCheckpoint();
    expect(cleared.deck.canStartLibrary, isFalse);
    expect(cleared.deck.missingStartupTrack, isFalse);
    expect(cleared.deck.tracks, isEmpty);
  });

  test('legacy snapshots get a generation on the next save', () async {
    await snapshotFile.writeAsString(
      jsonEncode({
        'version': 1,
        'tracks': [
          {'path': songs[1].path, 'title': songs[1].title},
        ],
        'index': 0,
        'positionMs': 2000,
      }),
    );
    await deck.restorePlaybackState();
    expect(deck.current?.path, songs[1].path);
    expect(deck.position.value, const Duration(seconds: 2));
    await deck.pause();
    final snapshot = await _readState(snapshotFile);
    expect(snapshot['version'], 1);
    expect(snapshot['generation'], isA<String>());
    expect(snapshot['positionMs'], 2000);

    await deck.setVolume(20);
    await deck.pause();
    expect(
      (await _readState(cursorFile))['generation'],
      snapshot['generation'],
    );
    final restored = (await restartFromCheckpoint()).deck;
    expect(restored.volume, 20);
    expect(restored.position.value, const Duration(seconds: 2));
  });

  test(
    'clearing during writes commits an empty queue and invalidates its cursor',
    () async {
      await deck.open(songs, 0);
      await deck.savePlaybackState();
      await deck.seek(const Duration(seconds: 5));
      await deck.pause();
      final cursor = await cursorFile.readAsString();

      await Future.wait([deck.jump(4), deck.setVolume(27), deck.clearQueue()]);
      expect((await _readState(snapshotFile))['tracks'], isEmpty);
      expect(await cursorFile.exists(), isFalse);
      await cursorFile.writeAsString(cursor);
      final restored = (await restartFromCheckpoint()).deck;
      expect(restored.tracks, isEmpty);
      expect(restored.volume, 27);
      expect(restored.position.value, Duration.zero);
    },
  );

  test('restore is silent, filters missing files, and preserves persisted position', () async {
    await deck.open(songs.take(4).toList(), 2);
    await deck.playNext(songs[4]);
    await deck.setMode(PlayMode.repeatAll);
    await deck.setVolume(37);
    await deck.seek(const Duration(seconds: 4));
    await deck.savePlaybackState();
    final restoredRoot = await root.createTemp('before-restart-');
    await File('${root.path}/playback.json')
        .copy('${restoredRoot.path}/playback.json');
    await File(songs[0].path).delete();
    final restoredOutput = _Output();
    final restored = PlaybackDeck(restoredOutput, root: restoredRoot);
    addTearDown(() async {
      restored.dispose();
      await restored.closed;
      await restoredRoot.delete(recursive: true);
    });
    await restored.restorePlaybackState();
    expect(restored.tracks, [songs[1], songs[2], songs[4], songs[3]]);
    expect(restored.current, songs[2]);
    expect(restored.position.value, const Duration(seconds: 4));
    expect(restored.mode, PlayMode.repeatAll);
    expect(restored.volume, 37);
    expect(restoredOutput.volume, 37);
    expect(restoredOutput.loads, isEmpty);
    expect(restored.playing, isFalse);
    await restored.toggle();
    expect(restoredOutput.seeks, [const Duration(seconds: 4)]);
    expect(restored.playing, isTrue);
    await restored.step(1);
    expect(restored.current, songs[4]);
    await restored.savePlaybackState();
  });

  test(
    'the newest jump supersedes an in-flight load and ignores its EOF',
    () async {
      await deck.open(songs, 0);
      final entered = Completer<int>();
      final unblock = Completer<void>();
      output.beforeLoad = (path, source) async {
        if (path != songs[1].path) return;
        entered.complete(source);
        await unblock.future;
      };
      final first = deck.jump(1);
      final staleSource = await entered.future;
      final latest = deck.jump(2);
      output.finish(source: staleSource);
      unblock.complete();
      await Future.wait([first, latest]);
      expect(deck.current, songs[2]);
      expect(deck.playing, isTrue);
      expect(output.resumes, 2);
      output.finish(source: staleSource);
      await deck.savePlaybackState();
      expect(deck.current, songs[2]);
    },
  );

  test(
    'sleep and route changes preserve the anchor and require user playback',
    () async {
      await deck.open(songs, 0);
      output.tick(const Duration(seconds: 3));
      await deck.suspendPlayback(sleeping: true);
      expect(deck.playing, isFalse);
      expect(deck.position.value, const Duration(seconds: 3));
      await deck.toggle();
      expect(output.resumes, 1);

      await deck.wakePlayback();
      expect(deck.playing, isFalse);
      await deck.toggle();
      expect(deck.playing, isTrue);
      await deck.suspendPlayback();
      expect(deck.position.value, const Duration(seconds: 3));
      expect(deck.playing, isFalse);
      await deck.toggle();
      expect(output.loads, [songs[0].path]);
      expect(deck.playing, isTrue);
    },
  );

  test('skip failures is opt-in and covers cloud and local tracks', () async {
    output.bad.add(songs.first.path);
    await deck.open(songs, 0);
    expect(deck.index, 0);
    expect(deck.playing, isFalse);
    deck.skipOnFailure = true;
    final cloud = TransientTrack(
      owner: Object(),
      title: 'Cloud',
      artist: '',
      resolve: (_) async => throw const TransientPlaybackFailure('Unavailable'),
    );
    await deck.open([cloud, ...songs], 0);
    expect(deck.current, songs[1]);
    expect(deck.playing, isTrue);
  });

  test('immediate decoder interruptions cannot loop a failed queue', () async {
    deck.skipOnFailure = true;
    await deck.setMode(PlayMode.repeatAll);
    await deck.open(songs.take(2).toList(), 0);
    output.finish(failed: true);
    await deck.savePlaybackState();
    expect(deck.index, 1);
    output.finish(failed: true);
    await deck.savePlaybackState();
    expect(deck.playing, isFalse);
    expect(output.loads, hasLength(2));
  });

  test(
    'invalid files report a friendly error and are skipped within a bound',
    () async {
      deck.skipOnFailure = true;
      await deck.setMode(PlayMode.repeatAll);
      output.bad.addAll(songs.map((song) => song.path));
      final error = deck.errors.stream.first;
      await deck.open(songs, 0);
      expect(output.loads, hasLength(8));
      expect(deck.playing, isFalse);
      expect(await error, contains('无法解码'));

      output.bad.clear();
      await File(songs[0].path).delete();
      final missing = deck.errors.stream.first;
      await deck.open(songs, 0);
      expect(deck.current, songs[1]);
      expect(deck.playing, isTrue);
      expect(await missing, contains('请重新导入'));
    },
  );
}
