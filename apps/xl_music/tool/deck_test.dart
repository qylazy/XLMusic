// Desktop integration test. No system media sessions or audio output.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/audio_fallback.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/playlist_health.dart';
import 'package:xl_music/src/playlist_rotation.dart';
import 'package:xl_music/src/unified_music.dart';

import 'check_decoder.dart' as decoder;

Future<void> until(FutureOr<bool> Function() ready, {String? reason}) async {
  for (var i = 0; i < 120; i++) {
    if (await ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
  fail('Timed out waiting for ${reason ?? 'a native media event'}');
}

Future<(NativeDeck, NativePlayer)> openSilentDeck({
  bool portable = false,
}) async {
  final deck = await NativeDeck.create(
    systemSession: false,
    audioFallback: portable ? WindowsAudioFallback.new : null,
  );
  // Both recovery scenarios exercise the optional automatic skip policy.
  deck.skipOnFailure = true;
  addTearDown(() async {
    deck.dispose();
    await deck.closed;
  });
  final backend = deck.player.platform as NativePlayer;
  const options = {
    'ao': 'null',
    'vo': 'null',
    'force-window': 'no',
    'mute': 'yes',
    'cache-on-disk': 'no',
    'save-position-on-quit': 'no',
  };
  for (final MapEntry(key: name, value: value) in options.entries) {
    await backend.setProperty(name, value);
    expect(await backend.getProperty(name), value, reason: name);
  }
  return (deck, backend);
}

Map<String, File> generateSamples(Directory dir, Set<String> names) => {
  for (final MapEntry(key: format, value: file)
      in decoder
          .generateFormats(
            dir,
            cases: decoder.formats.where(
              (format) => names.contains(format.filename),
            ),
          )
          .entries)
    format.filename: file,
};

Future<Map<String, LibraryTrack>> indexSamples(
  Directory dir,
  Map<String, File> files,
) async {
  final db = '${dir.parent.path}/tracks.db';
  expect(await importTracks(dbPath: db, paths: [dir.path]), files.length);
  final tracks = await findTracks(dbPath: db, query: '', limit: 10, offset: 0);
  return files.map((name, file) {
    return MapEntry(
      name,
      tracks.singleWhere(
        (item) => FileSystemEntity.identicalSync(item.path, file.path),
      ),
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? mpvDirectory;
  setUpAll(() async {
    if (!decoder.nativeDecoderAvailable) return;
    final temp = mpvDirectory = await Directory.systemTemp.createTemp(
      'xl-deck-mpv-',
    );
    MediaKit.ensureInitialized(libmpv: await decoder.preparePlayer(temp));
    if (Platform.isWindows) {
      await initializeBundledCore(
        executableDirectory: Directory(
          Platform.environment['XL_TEST_BUNDLE_DIR']!,
        ),
      );
    } else {
      await RustLib.init();
    }
  });
  tearDownAll(() async {
    await mpvDirectory?.delete(recursive: true);
  });

  test(
    'SQLite → Flutter queue → libmpv with null output and error recovery',
    () async {
      final temp = await Directory.systemTemp.createTemp('xl-deck-');
      addTearDown(() => temp.delete(recursive: true));
      final (deck, backend) = await openSilentDeck();
      final dir = Directory('${temp.path}/media')..createSync();
      const names = {
        'pcm.wav',
        'lossless24.flac',
        'lossless24.m4a',
        'dsd64.dsf',
      };
      final tracks = await indexSamples(dir, generateSamples(dir, names));
      final flac = tracks['lossless24.flac']!;
      final alac = tracks['lossless24.m4a']!;
      final stale = tracks['pcm.wav']!;
      final dsd = tracks['dsd64.dsf']!;
      File(stale.path)
          .writeAsStringSync('file replaced with invalid data after indexing');
      final errors = <String>[];
      final subscription = deck.errors.stream.listen(errors.add);
      addTearDown(subscription.cancel);

      Future<void> plays(int index, String codec) async {
        await until(
          () =>
              deck.index == index &&
              deck.playing &&
              deck.position.value.inMilliseconds > 120,
          reason: '$codec at queue index $index',
        );
        expect(
          await backend.getProperty('audio-codec-name'),
          startsWith(codec),
        );
        expect(await backend.getProperty('current-ao'), 'null');
        expect(
          deck.duration.inMilliseconds,
          closeTo(decoder.sampleSeconds * 1000, 150),
        );
      }

      await deck.open([flac, alac, stale, dsd], 0);
      await plays(0, 'flac');
      await deck.toggle();
      await until(() => !deck.playing);
      await deck.seek(const Duration(seconds: 2));
      await deck.toggle();
      await until(
        () => deck.playing && deck.position.value.inMilliseconds > 2120,
      );
      await deck.step(1);
      await plays(1, 'alac');
      expect(errors, isEmpty);
      await deck.step(1);
      await until(
        () => errors.isNotEmpty,
        reason: 'native error for replaced file',
      );
      expect(errors.first.trim(), isNotEmpty);
      await plays(3, 'dsd');
      await deck.jump(0);
      await plays(0, 'flac');
      await deck.clearQueue();
    },
    skip: !decoder.nativeDecoderAvailable,
  );

  test('Repair a missing indexed version and rotate without restarting libmpv or losing Play Next', () async {
    final temp = await Directory.systemTemp.createTemp('xl-deck-playlist-');
    addTearDown(() => temp.delete(recursive: true));
    final (deck, backend) = await openSilentDeck();
    final dir = Directory('${temp.path}/media')..createSync();
    generateSamples(dir, {'pcm.wav', 'lossless24.m4a', 'lossless24.flac'});
    final original = File('${dir.path}/original.flac');
    decoder.ffmpeg([
      '-f',
      'lavfi',
      '-i',
      'anullsrc=r=44100',
      '-t',
      '24',
      '-metadata',
      'title=Mountain Road',
      '-metadata',
      'artist=XL Audio',
      original.path,
    ]);
    await original.copy('${dir.path}/copy.flac');
    final library = LocalLibrary(temp);
    expect(await importTracks(dbPath: library.db, paths: [dir.path]), 5);
    final store = CollectionStore(null, deck, library);
    addTearDown(store.dispose);
    await store.load();
    LocalMusicRow row(String filename) => LocalMusicRow(
      store.allTracks.singleWhere((item) => item.path.endsWith(filename)),
    );
    final playing = row('pcm.wav'), pinned = row('lossless24.m4a');
    final other = row('lossless24.flac');
    final missing = row('original.flac'), replacement = row('copy.flac');
    await original.delete();
    final session = PlaylistSession(store, [
      missing,
      replacement,
      playing,
      pinned,
    ]);
    addTearDown(session.close);
    await session.check();
    final report = await session.scanReport();
    final issue = report!.attention.single;
    expect(issue.concern, TrackConcern.unreadable);
    expect(issue.suggested?.key, replacement.key);
    expect(
      await session.commit({missing: replacement}, store.versions),
      isTrue,
    );
    expect(session.ordinary().map((r) => r.key), [
      replacement.key,
      playing.key,
      pinned.key,
    ]);
    expect(deck.current, isNull);

    await deck.open([playing.track, other.track], 0);
    await until(() => deck.playing && deck.position.value.inMilliseconds > 200);
    await deck.toggle();
    await until(() => !deck.playing);
    await deck.playNext(pinned.track);
    final path = await backend.getProperty('path');
    final position = await backend.getProperty('time-pos');
    expect(double.parse(position), greaterThan(0));
    final previous = deck.tracks;

    Future<UpcomingEdit> schedule() async {
      final request = RotationRequest(store);
      final plan = session.plan();
      final pass = await request.collection(session, plan);
      final picks = [for (final index in pass.order) plan.playable[index]];
      expect(picks.map((r) => r.key), [replacement.key]);
      final change = await request.schedule(session, picks);
      expect(deck.tracks.map((t) => t.path), [
        playing.key,
        pinned.key,
        replacement.key,
      ]);
      expect(deck.pendingPositions, [1]);
      expect(deck.playing, isFalse);
      expect(await backend.getProperty('path'), path);
      expect(await backend.getProperty('time-pos'), position);
      return change!;
    }

    final edit = await schedule();
    expect(await edit.undo(), isTrue);
    expect(deck.tracks, previous);
    expect(deck.pendingPositions, [1]);
    expect(await backend.getProperty('time-pos'), position);
    final second = await schedule();
    await deck.step(1);
    await until(() => deck.current?.path == pinned.key && deck.playing);
    expect(await second.undo(), isFalse);
    await deck.step(1);
    await until(
      () =>
          deck.current?.path == replacement.key &&
          deck.playing &&
          deck.position.value.inMilliseconds > 120,
    );
    expect(await backend.getProperty('audio-codec-name'), startsWith('flac'));
    expect(deck.duration.inMilliseconds, closeTo(24000, 150));
    await deck.clearQueue();
  }, skip: !decoder.nativeDecoderAvailable);

  for (final windows in [if (Platform.isMacOS) false, true]) {
    test(
      '${windows ? "Windows" : "macOS"} CAF PCM and bare E-AC-3 keep the queue and media clock',
      () async {
        final temp = await Directory.systemTemp.createTemp('xl-deck-fallback-');
        addTearDown(() => temp.delete(recursive: true));
        final (deck, backend) = await openSilentDeck(
          portable: windows && !Platform.isWindows,
        );
        final dir = Directory('${temp.path}/media')..createSync();
        final files = generateSamples(dir, {
          'pcm.caf',
          'dolby.eac3',
          'pcm.wav',
        });
        files['damaged.caf'] = files['pcm.caf']!.copySync(
          '${dir.path}/damaged.caf',
        );
        final tracks = await indexSamples(dir, files);
        final caf = tracks['pcm.caf']!;
        final eac3 = tracks['dolby.eac3']!;
        final damaged = tracks['damaged.caf']!;
        final wav = tracks['pcm.wav']!;
        final broken = File(damaged.path).openSync(mode: FileMode.append);
        try {
          broken.truncateSync(broken.lengthSync() - 1);
        } finally {
          broken.closeSync();
        }
        final errors = <String>[];
        final subscription = deck.errors.stream.listen(errors.add);
        addTearDown(subscription.cancel);

        Future<File> playingFile(LibraryTrack track) async {
          final original = windows && track == eac3;
          await until(
            () =>
                deck.current == track &&
                deck.playing &&
                deck.position.value.inMilliseconds > 120,
            reason: '${track.title} clock starts',
          );
          expect(deck.current?.path, track.path);
          expect(await backend.getProperty('current-ao'), 'null');
          expect(
            await backend.getProperty('audio-codec-name'),
            original ? equals('eac3') : startsWith('pcm_'),
          );
          expect(await backend.getProperty('audio-params/samplerate'), '48000');
          expect(
            deck.duration.inMilliseconds,
            closeTo(decoder.sampleSeconds * 1000, 150),
          );
          final wave = File(await backend.getProperty('path'));
          expect(
            FileSystemEntity.identicalSync(wave.path, track.path),
            original,
          );
          expect(wave.path, endsWith(original ? '.eac3' : '.wav'));
          expect(await wave.exists(), isTrue);
          return wave;
        }

        Future<void> pauseAndSeek(File wave) async {
          const target = Duration(seconds: 2);
          await deck.pause();
          expect(deck.playing, isFalse);
          expect(await backend.getProperty('pause'), 'yes');
          await deck.seek(target);
          expect(deck.position.value, target);
          await until(() async {
            final time = double.tryParse(await backend.getProperty('time-pos'));
            return await backend.getProperty('seeking') == 'no' &&
                time != null &&
                (time - target.inSeconds).abs() < 0.3;
          }, reason: 'native paused seek');
          expect(await backend.getProperty('path'), wave.path);
          expect(await wave.exists(), isTrue);
          await deck.toggle();
          await until(
            () => deck.playing && deck.position.value.inMilliseconds > 2120,
            reason: 'clock resumes from the seek target',
          );
        }

        expect(eac3.durationMs, 0);
        await deck.open([caf, eac3, damaged, wav], 0);
        final cafWave = await playingFile(caf);
        await pauseAndSeek(cafWave);

        await deck.jump(1);
        final eac3File = await playingFile(eac3);
        expect(await cafWave.exists(), isFalse);
        await pauseAndSeek(eac3File);
        expect(errors, isEmpty);

        await deck.step(1);
        await until(
          () => deck.current == wav && deck.playing && errors.isNotEmpty,
        );
        expect(errors.single, contains('无法解码「${damaged.title}」'));
        expect(
          FileSystemEntity.identicalSync(
            await backend.getProperty('path'),
            wav.path,
          ),
          isTrue,
        );
        expect(await eac3File.exists(), windows);
        expect(
          await backend.getProperty('audio-codec-name'),
          startsWith('pcm_'),
        );

        await deck.jump(0);
        final clearedWave = await playingFile(caf);
        await deck.pause();
        await deck.clearQueue();
        expect(deck.current, isNull);
        expect(deck.position.value, Duration.zero);
        expect(await clearedWave.exists(), isFalse);

        await deck.open([eac3], 0);
        final disposedFile = await playingFile(eac3);
        deck.dispose();
        await deck.closed;
        expect(await disposedFile.exists(), windows);
        expect(File(eac3.path).existsSync(), isTrue);
        expect(File(caf.path).existsSync(), isTrue);
      },
      skip: !decoder.nativeDecoderAvailable,
    );
  }
}
