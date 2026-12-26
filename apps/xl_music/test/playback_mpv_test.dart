import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/playback.dart';

import '../tool/check_decoder.dart' as decoder;

Future<void> _waitFor(bool Function() condition) async {
  final timer = Stopwatch()..start();
  while (!condition() && timer.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue);
}

Future<void> _silentWav(String path, {int seconds = 2}) async {
  const sampleRate = 16000;
  final bytes = 2 * sampleRate * seconds;
  final wave = ByteData(44 + bytes)
    ..setUint32(0, 0x52494646)
    ..setUint32(4, bytes + 36, Endian.little)
    ..setUint32(8, 0x57415645)
    ..setUint32(12, 0x666d7420)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x64617461)
    ..setUint32(40, bytes, Endian.little);
  await File(path).writeAsBytes(wave.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (!decoder.nativeDecoderAvailable) return;
    final root = await Directory.systemTemp.createTemp('xl-mpv-frameworks-');
    addTearDown(() => root.delete(recursive: true));
    MediaKit.ensureInitialized(libmpv: await decoder.preparePlayer(root));
  });

  test('smart transition overlaps muted native decoders at EOF', () async {
    final root = await Directory.systemTemp.createTemp('xl-transition-mpv-');
    addTearDown(() => root.delete(recursive: true));
    final deck = await NativeDeck.create(systemSession: false);
    addTearDown(() async {
      deck.dispose();
      await deck.closed;
    });
    final original = deck.player;
    final native = original.platform as NativePlayer;
    await native.setProperty('ao', 'null');
    await native.setProperty('mute', 'yes');
    final songs = <LibraryTrack>[];
    for (final title in ['一', '二']) {
      final path = p.join(root.path, '$title.wav');
      await _silentWav(path, seconds: 8);
      songs.add(
        LibraryTrack(
          path: path,
          title: title,
          artist: '',
          album: '',
          durationMs: 8000,
        ),
      );
    }
    deck.smartTransition = true;
    await deck.open(songs, 0);
    await deck.seek(const Duration(seconds: 5));
    await _waitFor(() => original.state.volume < 98);
    expect(deck.index, 0);
    expect(deck.volume, 100);
    await _waitFor(() => deck.index == 1 && deck.playing);
    final incoming = deck.player.platform as NativePlayer;
    expect(identical(incoming, native), isFalse);
    expect(await incoming.getProperty('current-ao'), 'null');
    expect(await incoming.getProperty('mute'), 'yes');
    expect(deck.position.value.inMilliseconds, inInclusiveRange(1000, 3000));
    await deck.toggle();
    expect(deck.playing, isFalse);
  }, skip: !decoder.nativeDecoderAvailable);

  test('libmpv moves past a bad local file at EOF using null output', () async {
    final root = await Directory.systemTemp.createTemp('xl-playback-mpv-');
    addTearDown(() => root.delete(recursive: true));
    final deck = await NativeDeck.create(systemSession: false);
    addTearDown(() async {
      deck.dispose();
      await deck.closed;
    });
    final native = deck.player.platform as NativePlayer;
    await native.setProperty('ao', 'null');
    await native.setProperty('mute', 'yes');
    expect(await native.getProperty('ao'), 'null');
    expect(await native.getProperty('mute'), 'yes');

    final songs = [
      for (final title in ['春\n天', '损坏', '海浪'])
        LibraryTrack(
          path: p.join(
            root.path,
            Platform.isWindows
                ? '${title.replaceAll('\n', ' ')}.wav'
                : '$title.wav',
          ),
          title: title,
          artist: '',
          album: '',
          durationMs: 2000,
        ),
    ];
    await _silentWav(songs.first.path);
    await File(songs[1].path).writeAsString('invalid audio');
    await _silentWav(songs.last.path);
    deck.skipOnFailure = true;
    final error = deck.errors.stream.first;
    await deck.open(songs, 0);
    await _waitFor(
      () => deck.playing && deck.position.value.inMilliseconds > 100,
    );
    expect(deck.current, songs.first);
    expect(await native.getProperty('current-ao'), 'null');

    await deck.toggle();
    await deck.seek(const Duration(milliseconds: 1400));
    expect(deck.playing, isFalse);
    await deck.toggle();
    await _waitFor(() => deck.current == songs.last && deck.playing);
    expect(await error, contains('无法解码'));
    await _waitFor(() => !deck.playing);
    expect(deck.position.value, const Duration(seconds: 2));
    expect(await native.getProperty('current-ao'), 'null');
  }, skip: !decoder.nativeDecoderAvailable);
}
