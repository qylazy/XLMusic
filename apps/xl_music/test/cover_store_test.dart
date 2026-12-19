import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/cover_store.dart';

const _channel = MethodChannel('com.xinglanzhenke.xlmusic/cover');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'coalesces requests and invalidates cached covers after a file changes',
    () async {
      final dir = await Directory.systemTemp.createTemp('xl-cover-cache-');
      addTearDown(() => dir.delete(recursive: true));
      final file = await File('${dir.path}/track.flac').writeAsString('old');
      final track = _track(file.path);
      final store = CoverStore.instance;
      final mock = binding.defaultBinaryMessenger;
      addTearDown(() => mock.setMockMethodCallHandler(_channel, null));
      var reads = 0;
      mock.setMockMethodCallHandler(_channel, (method) async {
        expect(method.arguments, track.path);
        if (method.method == 'largeArtwork') return Uint8List.fromList([8]);
        expect(method.method, 'thumbnail');
        reads++;
        return Uint8List.fromList([reads]);
      });

      final first = store.load(track);
      expect(store.load(track), same(first));
      expect(await first, [1]);
      expect(await store.load(track), [1]);
      expect(await store.load(track, highResolution: true), [8]);
      expect(await store.load(track), [1]);
      expect(reads, 1);

      await file.writeAsString('replacement with different size');
      expect(await store.load(track), [2]);
      await file.delete();
      expect(await store.load(track), isNull);
      expect(reads, 2);
    },
    skip: !Platform.isMacOS,
  );

  test('bounds concurrent reads and remembers null thumbnails', () async {
    final dir = await Directory.systemTemp.createTemp('xl-cover-limit-');
    addTearDown(() => dir.delete(recursive: true));
    final tracks = <LibraryTrack>[];
    for (var i = 0; i < 10; i++) {
      final file = await File('${dir.path}/$i.flac').writeAsString('none');
      tracks.add(_track(file.path));
    }

    final mock = binding.defaultBinaryMessenger;
    addTearDown(() => mock.setMockMethodCallHandler(_channel, null));
    final saturated = Completer<void>();
    final release = Completer<void>();
    var active = 0;
    var peak = 0;
    var reads = 0;
    mock.setMockMethodCallHandler(_channel, (_) async {
      reads++;
      active++;
      if (active > peak) peak = active;
      if (active == 4 && !saturated.isCompleted) saturated.complete();
      await release.future;
      active--;
      return null;
    });

    final store = CoverStore.instance;
    final result = Future.wait(tracks.map(store.load));
    await saturated.future;
    release.complete();
    expect(await result, everyElement(isNull));
    expect(peak, 4);
    expect(await store.load(tracks.first), isNull);
    expect(reads, 10);
  }, skip: !Platform.isMacOS);

  test(
    'native reader extracts real FLAC, MP3 and M4A covers off-app',
    () async {
      final dir = await Directory.systemTemp.createTemp('xl-cover-samples-');
      addTearDown(() => dir.delete(recursive: true));
      final runner = File('macos/Runner/CoverReader.swift').absolute.path;
      final harness = await File('${dir.path}/main.swift').writeAsString('''
import Foundation
import ImageIO

let files = CommandLine.arguments.dropFirst()
let large = files.first == "--large"
for path in large ? files.dropFirst() : files {
  if let data = CoverReader.thumbnail(for: path, large: large),
     let source = CGImageSourceCreateWithData(data as CFData, nil),
     let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
    print("\\(image.width)x\\(image.height)")
  } else {
    print("none")
  }
}
''');
      final executable = '${dir.path}/read-cover';
      await Future.wait([
        _run('xcrun', ['swiftc', runner, harness.path, '-o', executable]),
        _run('ffmpeg', [
          '-nostdin',
          '-v',
          'error',
          '-f',
          'lavfi',
          '-i',
          'color=blue:s=800x400',
          '-frames:v',
          '1',
          '-threads',
          '1',
          '${dir.path}/front.png',
        ]),
      ]);
      final files = await Future.wait([
        for (final (extension, codec) in [
          ('flac', 'flac'),
          ('mp3', 'libmp3lame'),
          ('m4a', 'aac'),
        ])
          _embed(dir, extension, codec),
      ]);
      final naked = '${dir.path}/bare.flac';
      await _run('ffmpeg', [
        '-nostdin',
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=44100',
        '-t',
        '0.2',
        naked,
      ]);
      final broken = await File('${dir.path}/broken.flac')
          .writeAsBytes([102, 76, 97, 67, 134, 255, 255, 255, 0, 0, 0, 0]);
      final output = await _run(executable, [...files, naked, broken.path]);
      expect(output.trim().split('\n'), [
        '512x256',
        '512x256',
        '512x256',
        '512x256',
        'none',
      ]);
      final large = await _run(executable, ['--large', ...files, naked]);
      expect(large.trim().split('\n'), List.filled(4, '800x400'));
    },
    skip: _nativeTestSkip(),
  );

  test('an unavailable channel falls back and can recover later', () async {
    final dir = await Directory.systemTemp.createTemp('xl-cover-missing-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File('${dir.path}/track.flac').writeAsString('cover');
    final track = _track(file.path);
    final mock = binding.defaultBinaryMessenger;
    addTearDown(() => mock.setMockMethodCallHandler(_channel, null));
    expect(await CoverStore.instance.load(track), isNull);
    mock.setMockMethodCallHandler(
      _channel,
      (_) async => Uint8List.fromList([1]),
    );
    expect(await CoverStore.instance.load(track), [1]);
  }, skip: !Platform.isMacOS);
}

LibraryTrack _track(String path) =>
    LibraryTrack(path: path, title: '', artist: '', album: '', durationMs: 0);

String? _nativeTestSkip() {
  if (!Platform.isMacOS) return 'Native cover reader requires macOS';
  if (Process.runSync('/usr/bin/which', ['ffmpeg']).exitCode != 0) {
    return 'ffmpeg is needed to encode the sample tracks';
  }
  return null;
}

Future<String> _embed(Directory dir, String extension, String codec) async {
  final path = '${dir.path}/artwork.$extension';
  await _run('ffmpeg', [
    '-nostdin',
    '-v',
    'error',
    '-f',
    'lavfi',
    '-i',
    'anullsrc=r=44100',
    '-i',
    '${dir.path}/front.png',
    '-t',
    '0.2',
    '-map',
    '0:a',
    '-map',
    '1:v',
    '-c:a',
    codec,
    '-c:v',
    'copy',
    '-disposition:v',
    'attached_pic',
    '-metadata:s:v',
    'comment=Cover (front)',
    path,
  ]);
  return path;
}

Future<String> _run(String executable, List<String> arguments) async {
  final result = await Process.run(executable, arguments);
  expect(result.exitCode, 0, reason: '$executable ${result.stderr}');
  return result.stdout as String;
}
