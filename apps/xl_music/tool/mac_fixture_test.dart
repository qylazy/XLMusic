// Opt-in macOS acceptance test. Run from apps/xl_music:
// XL_FIXTURE_DIR=/path/to/test-music XL_TEST_BUNDLE_DIR=/path/to/XLMusic.app/Contents/MacOS \
//   flutter test --no-pub -j1 -r expanded tool/mac_fixture_test.dart
import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';

import 'check_decoder.dart' as decoder;

const _fixtureNames = [
  'Nine Inch Nails - Discipline.flac',
  'Nine Inch Nails - Echoplex.ogg',
  'TheFatRat - Fly Away (feat. Anjulie).mp3',
  'TheFatRat - MAYDAY (feat. Laura Brehm).mp3',
  'TheFatRat - Monody (feat. Laura Brehm).mp3',
  'TheFatRat - The Calling (feat. Laura Brehm).mp3',
  'TheFatRat - Unity.wav',
  'TheFatRat - Xenogenesis.wav',
  '崔子格 - 梦想明月曲.mp3',
  '肖然心 - 梦想少年行.mp3',
  '许嵩 - 今年勇.mp3',
];

Future<String> _loadMpv(Directory bundle, Directory root) async {
  final frameworks = p.join(bundle.parent.path, 'Frameworks');
  final bundled = await root.createTemp('bundled-mpv-');
  // Preload disposable binaries in dependency order so dyld can resolve
  // their existing @rpath install names inside the Flutter test runner.
  const names = [
    'Mbedcrypto',
    'Mbedx509',
    'Mbedtls',
    'Avutil',
    'Swresample',
    'Swscale',
    'Avcodec',
    'Avformat',
    'Avfilter',
    'Mpv',
  ];
  try {
    for (final name in names) {
      final source = File(p.join(frameworks, '$name.framework', name));
      final copy = await source.copy(p.join(bundled.path, name));
      final signed = await Process.run('/usr/bin/codesign', [
        '--force',
        '--sign',
        '-',
        copy.path,
      ]);
      if (signed.exitCode != 0) {
        throw StateError(
          'Could not sign the disposable $name: ${signed.stderr}',
        );
      }
    }
    for (final name in names) {
      DynamicLibrary.open(p.join(bundled.path, name));
    }
    stdout.writeln('libmpv source: Release app Frameworks ($frameworks)');
    return p.join(bundled.path, 'Mpv');
  } catch (error) {
    stderr.writeln('Could not load the Release app libmpv: $error');
  }
  final fallback = await root.createTemp('pub-mpv-');
  await decoder.openMpv(fallback);
  stdout.writeln(
    'libmpv source: package cache fallback; app libmpv unverified',
  );
  return p.join(fallback.path, 'Mpv');
}

Future<
  ({Digest digest, int size, int mode, DateTime modified, DateTime changed})
>
_snapshot(File file) async {
  expect(
    await FileSystemEntity.type(file.path, followLinks: false),
    FileSystemEntityType.file,
    reason: file.path,
  );
  final stat = await file.stat();
  return (
    digest: await sha256.bind(file.openRead()).single,
    size: stat.size,
    mode: stat.mode,
    modified: stat.modified,
    changed: stat.changed,
  );
}

Future<void> _waitFor(String action, FutureOr<bool> Function() ready) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 5)) {
    if (await ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for $action');
}

Future<({NativeDeck deck, NativePlayer native, Future<void> Function() close})>
_openSilentDeck(Directory root) async {
  final deck = await NativeDeck.create(root: root, systemSession: false);
  final native = deck.player.platform as NativePlayer;
  Future<void>? closed;
  Future<void> close() {
    if (closed case final Future<void> pending) return pending;
    deck.dispose();
    return closed = deck.closed;
  }

  addTearDown(close);
  const options = {
    'ao': 'null',
    'mute': 'yes',
    'vo': 'null',
    'force-window': 'no',
    'cache-on-disk': 'no',
    'save-position-on-quit': 'no',
  };
  for (final MapEntry(key: name, value: value) in options.entries) {
    await native.setProperty(name, value);
    expect(await native.getProperty(name), value, reason: 'mpv $name');
  }
  expect(await native.getProperty('options/config'), 'no');
  expect(
    (await native.getProperty('demuxer-lavf-o')).split(','),
    contains('protocol_whitelist=file'),
  );
  return (deck: deck, native: native, close: close);
}

const _clockAdvance = Duration(milliseconds: 120);

Future<void> _expectPlaying(
  NativeDeck deck,
  NativePlayer native,
  LibraryTrack track,
  int index, {
  Duration start = Duration.zero,
}) async {
  final name = p.basename(track.path);
  await _waitFor('$name at queue index $index', () async {
    return deck.index == index &&
        deck.current?.path == track.path &&
        deck.playing &&
        deck.position.value > start + _clockAdvance &&
        await native.getProperty('path') == track.path;
  });
  expect(await native.getProperty('current-ao'), 'null', reason: name);
  expect(await native.getProperty('mute'), 'yes', reason: name);
  final codec = switch (p.extension(name)) {
    '.flac' => 'flac',
    '.mp3' => 'mp3',
    '.ogg' => 'vorbis',
    '.wav' => 'pcm_',
    _ => throw StateError('Unexpected fixture format: $name'),
  };
  expect(await native.getProperty('audio-codec-name'), startsWith(codec));
  expect(deck.duration.inMilliseconds, closeTo(track.durationMs, 1000));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixtures = Platform.environment['XL_FIXTURE_DIR'] ?? '';
  final bundle = Platform.environment['XL_TEST_BUNDLE_DIR'] ?? '';

  test(
    'Release core imports local fixtures and the silent native deck restores playback',
    () async {
      final fixture = Directory(
        await Directory(fixtures).resolveSymbolicLinks(),
      );
      final executableDirectory = Directory(
        await Directory(bundle).resolveSymbolicLinks(),
      );
      final originals = {
        for (final name in _fixtureNames)
          p.join(fixture.path, name): await _snapshot(
            File(p.join(fixture.path, name)),
          ),
      };
      addTearDown(() async {
        for (final original in originals.entries) {
          expect(
            await _snapshot(File(original.key)),
            original.value,
            reason: 'Original fixture changed: ${original.key}',
          );
        }
      });

      final root = await Directory.systemTemp.createTemp('xl-mac-fixture-');
      addTearDown(() => root.delete(recursive: true));
      await initializeBundledCore(executableDirectory: executableDirectory);
      final library = LocalLibrary(root);
      final catalog = Catalog(library);
      addTearDown(catalog.dispose);
      expect(
        await importTracks(dbPath: library.db, paths: [fixture.path]),
        _fixtureNames.length,
      );
      final tracks = await catalog.allTracks();
      expect(
        tracks.map((track) => track.path),
        unorderedEquals(originals.keys),
      );
      expect(
        tracks.map((track) => track.durationMs),
        everyElement(greaterThan(0)),
      );

      final dreams = await library.search('梦想', 0, 12);
      expect(
        dreams.map((track) => track.title),
        unorderedEquals(['梦想明月曲', '梦想少年行']),
      );
      final selected = (await library.search('许嵩', 0, 12)).single;
      expect(selected.title, '今年勇');
      expect(selected.artist, '许嵩');
      expect(await library.search('今年勇', 0, 12), [selected]);

      MediaKit.ensureInitialized(
        libmpv: await _loadMpv(executableDirectory, root),
      );
      final first = await _openSilentDeck(root);
      final errors = <String>[];
      final subscription = first.deck.errors.stream.listen(errors.add);
      addTearDown(subscription.cancel);
      final deck = first.deck;
      final native = first.native;

      await deck.open([selected], 0);
      await _expectPlaying(deck, native, selected, 0);
      expect(deck.tracks, [selected]);
      await deck.toggle();
      expect(deck.playing, isFalse);
      expect(await native.getProperty('pause'), 'yes');
      final paused = deck.position.value;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(deck.position.value, paused);

      const target = Duration(seconds: 12);
      await deck.seek(target);
      expect(deck.position.value, target);
      await _waitFor('the paused seek to reach libmpv', () async {
        final time = double.tryParse(await native.getProperty('time-pos'));
        return time != null &&
            (time - target.inSeconds).abs() < 0.35 &&
            await native.getProperty('seeking') == 'no';
      });
      expect(deck.playing, isFalse);
      expect(await native.getProperty('pause'), 'yes');
      await deck.toggle();
      await _expectPlaying(deck, native, selected, 0, start: target);

      await deck.open(tracks, 0);
      for (var i = 0; i < tracks.length; i++) {
        if (i > 0) await deck.step(1);
        await _expectPlaying(deck, native, tracks[i], i);
      }
      expect(errors, isEmpty);
      await deck.seek(target);
      final index = tracks.length - 1;
      await _expectPlaying(deck, native, tracks[index], index, start: target);
      final savedPosition = deck.position.value;
      final savedDuration = deck.duration;
      await first.close();

      final restored = await _openSilentDeck(root);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(restored.deck.tracks, tracks);
      expect(restored.deck.index, index);
      expect(
        restored.deck.position.value.inMilliseconds,
        savedPosition.inMilliseconds,
      );
      expect(
        restored.deck.duration.inMilliseconds,
        savedDuration.inMilliseconds,
      );
      expect(restored.deck.playing, isFalse);
      expect(await restored.native.getProperty('pause'), 'yes');
      expect(await restored.native.getProperty('idle-active'), 'yes');
      await restored.deck.toggle();
      await _expectPlaying(
        restored.deck,
        restored.native,
        tracks[index],
        index,
        start: savedPosition,
      );
    },
    skip: !Platform.isMacOS
        ? 'macOS only'
        : fixtures.isEmpty || bundle.isEmpty
        ? 'Set both XL_FIXTURE_DIR and XL_TEST_BUNDLE_DIR to opt in'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
