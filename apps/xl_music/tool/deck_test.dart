// Desktop integration test. No system media sessions or audio output.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/playback.dart';

import 'check_decoder.dart' as decoder;

Future<void> until(FutureOr<bool> Function() ready, {String? reason}) async {
  for (var i = 0; i < 120; i++) {
    if (await ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
  fail('Timed out waiting for ${reason ?? 'a native media event'}');
}

Future<(NativeDeck, NativePlayer)> openSilentDeck() async {
  final deck = await NativeDeck.create(systemSession: false);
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
    final path = file.resolveSymbolicLinksSync();
    return MapEntry(name, tracks.singleWhere((item) => item.path == path));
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

  test(
    'macOS CAF PCM and bare E-AC-3 keep the original queue and media clock',
    () async {
      final temp = await Directory.systemTemp.createTemp('xl-deck-fallback-');
      addTearDown(() => temp.delete(recursive: true));
      final (deck, backend) = await openSilentDeck();
      final dir = Directory('${temp.path}/media')..createSync();
      final files = generateSamples(dir, {'pcm.caf', 'dolby.eac3', 'pcm.wav'});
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

      Future<File> playingTemporaryWave(LibraryTrack track) async {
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
          startsWith('pcm_'),
        );
        expect(await backend.getProperty('audio-params/samplerate'), '48000');
        expect(
          deck.duration.inMilliseconds,
          closeTo(decoder.sampleSeconds * 1000, 150),
        );
        final wave = File(await backend.getProperty('path'));
        expect(wave.path, isNot(track.path));
        expect(wave.path, endsWith('.wav'));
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
      final cafWave = await playingTemporaryWave(caf);
      await pauseAndSeek(cafWave);

      await deck.jump(1);
      final eac3Wave = await playingTemporaryWave(eac3);
      expect(await cafWave.exists(), isFalse);
      await pauseAndSeek(eac3Wave);
      expect(errors, isEmpty);

      await deck.step(1);
      await until(
        () => deck.current == wav && deck.playing && errors.isNotEmpty,
      );
      expect(errors.single, contains('无法解码「${damaged.title}」'));
      expect(await backend.getProperty('path'), wav.path);
      expect(await eac3Wave.exists(), isFalse);

      await deck.jump(0);
      final clearedWave = await playingTemporaryWave(caf);
      await deck.pause();
      await deck.clearQueue();
      expect(deck.current, isNull);
      expect(deck.position.value, Duration.zero);
      expect(await clearedWave.exists(), isFalse);

      await deck.open([eac3], 0);
      final disposedWave = await playingTemporaryWave(eac3);
      deck.dispose();
      await deck.closed;
      expect(await disposedWave.exists(), isFalse);
    },
    skip: !Platform.isMacOS,
  );
}
