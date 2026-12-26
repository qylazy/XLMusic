import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

// Silence on the left, synthetic pulses on the right. No audio device, user
// library, network connection, or codec command-line tools are required.
Uint8List _pulse(int rate, int bpm, {int seconds = 6}) {
  final size = rate * seconds * 4;
  final data = ByteData(44 + size);
  final bytes = data.buffer.asUint8List();
  void u16(int at, int value) => data.setUint16(at, value, Endian.little);
  void u32(int at, int value) => data.setUint32(at, value, Endian.little);
  bytes.setAll(0, 'RIFF'.codeUnits);
  u32(4, size + 36);
  bytes.setAll(8, 'WAVEfmt '.codeUnits);
  u32(16, 16);
  u16(20, 1);
  u16(22, 2);
  u32(24, rate);
  u32(28, rate * 4);
  u16(32, 4);
  u16(34, 16);
  bytes.setAll(36, 'data'.codeUnits);
  u32(40, size);
  for (var i = 0; i < rate * seconds; i++) {
    final t = i / rate;
    final gain = .1 + .9 * math.exp(-10 * (t * bpm / 60 % 1));
    final value = 24000 * gain * math.sin(2 * math.pi * 225 * t);
    data.setInt16(46 + i * 4, value.round(), Endian.little);
  }
  return bytes;
}

void main() {
  late Directory root;
  setUpAll(() async {
    final bundle = Platform.environment['XL_TEST_BUNDLE_DIR'];
    if (bundle == null) {
      await RustLib.init();
    } else {
      await initializeBundledCore(executableDirectory: Directory(bundle));
    }
    root = await Directory.systemTemp.createTemp('xl portable ');
  });
  tearDownAll(() => root.delete(recursive: true));

  test(
    'the packaged decoder recognizes pulses, rejects silence and avoids fake beats',
    () async {
      final file = File('${root.path}/测试 立体声.wav');
      for (final (rate, bpm) in [
        (16000, 80),
        (44100, 120),
        (48000, 150),
        (96000, 0),
      ]) {
        await file.writeAsBytes(
          _pulse(rate, bpm, seconds: rate == 44100 ? 15 : 6),
        );
        final features = (await analyzeLocalAudio(path: file.path))!;
        expect(features, hasLength(13));
        expect(features.take(10).reduce((a, b) => a + b), closeTo(1, .0001));
        expect(features[2], greaterThan(.9));
        if (bpm == 0) {
          expect(features[12], lessThan(.18));
        } else {
          expect(features[11], closeTo(bpm, 1));
          expect(features[12], greaterThan(.18));
        }
      }
      final silent = _pulse(16000, 0)..fillRange(44, 44 + 16000 * 4 * 6, 0);
      await file.writeAsBytes(silent);
      expect(await analyzeLocalAudio(path: file.path), isNull);
      await file.writeAsBytes([1, 2, 3]);
      expect(await analyzeLocalAudio(path: file.path), isNull);
    },
    skip: !(Platform.isMacOS || Platform.isWindows),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('cover resolution keeps album and artist artwork separate', () async {
    final audio = await File('${root.path}/cover test.wav')
        .writeAsBytes(_pulse(16000, 90));
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    await File('${root.path}/cover.png').writeAsBytes(png);
    expect(
      await localArtwork(path: audio.path, artist: false),
      orderedEquals(png),
    );
    expect(await localArtwork(path: audio.path, artist: true), isNull);
    await File('${root.path}/artist.jpg').writeAsBytes([1, 2, 3]);
    expect(await localArtwork(path: audio.path, artist: true), isNull);
    await File('${root.path}/artist.png').writeAsBytes(png);
    expect(
      await localArtwork(path: audio.path, artist: true),
      orderedEquals(png),
    );
    await audio.writeAsBytes([1, 2, 3]);
    expect(await localArtwork(path: audio.path, artist: false), isNull);
  });

  test(
    'audio cache survives reopening and removes only obsolete paths',
    () async {
      final db = '${root.path}/local_audio.sqlite';
      const a = AudioFeatureRow(path: '甲.wav', stamp: 'v1', data: '[1]');
      const b = AudioFeatureRow(path: 'B.wav', stamp: 'v2', data: '[2]');
      expect(await readAudioCache(dbPath: db), isEmpty);
      await updateAudioCache(dbPath: db, remove: [], rows: [a, b]);
      expect(await readAudioCache(dbPath: db), unorderedEquals([a, b]));
      await updateAudioCache(dbPath: db, remove: [a.path], rows: []);
      expect(await readAudioCache(dbPath: db), [b]);
    },
  );
}
