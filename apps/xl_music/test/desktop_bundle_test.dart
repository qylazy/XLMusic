import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/windows_verification.dart';

import 'cloud_ui_output.dart';

class _Catalog extends Fake implements Library {
  _Catalog(this.song);
  final LibraryTrack song;

  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => offset == 0 ? [song] : [];
}

class _LockedDirectory extends Fake implements Directory {
  _LockedDirectory(this.errors);
  final List<int> errors;
  int attempts = 0;
  @override
  Future<bool> exists() async => true;
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    expect(recursive, isTrue);
    if (attempts++ < errors.length) {
      throw FileSystemException(
        'fixture',
        '',
        OSError('', errors[attempts - 1]),
      );
    }
    return this;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'package cleanup tolerates released handles and concurrent writers',
    () async {
      final root = _LockedDirectory([32, 145, 2]);
      await cleanVerificationDirectory(root);
      expect(root.attempts, 4);
      final missing = await Directory.systemTemp.createTemp('xl-gone-');
      await missing.delete();
      await cleanVerificationDirectory(missing);
    },
  );
  test('package cleanup fails on a permanent error', () async {
    final root = _LockedDirectory([87]);
    await expectLater(
      cleanVerificationDirectory(root),
      throwsA(isA<FileSystemException>()),
    );
    expect(root.attempts, 1);
  });
  test('desktop package runs the worker and reopens music memory', () async {
    final root = File('Cargo.toml').existsSync()
        ? Directory.current
        : Directory.current.parent.parent;
    final target =
        Platform.environment['CARGO_TARGET_DIR'] ?? p.join(root.path, 'target');
    final worker = p.join(
      Platform.environment['XL_TEST_BUNDLE_DIR'] ?? p.join(target, 'debug'),
      Platform.isWindows ? 'xl-source-worker.exe' : 'xl-source-worker',
    );
    final sandbox = await Directory.systemTemp.createTemp('xl 发行验证 ');
    final deck = PlaybackDeck(OfflineCloudOutput());
    try {
      final song = LibraryTrack(
        path: p.join(sandbox.path, '本机 音频.wav'),
        title: '本机 音频',
        artist: '',
        album: '',
        durationMs: 6000,
      );
      await File(song.path).create();
      await verifyDesktopSense(
        sandbox,
        _Catalog(song),
        deck,
        song,
        workerPath: worker,
      );
      expect(deck.playing, isFalse);
      expect(deck.tracks, isEmpty);
    } finally {
      deck.dispose();
      await deck.closed;
      await cleanVerificationDirectory(sandbox);
    }
  });
}
