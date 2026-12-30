import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

void main() {
  test(
    'real Dart ↔ Rust bridge indexes and forgets a file without deleting it',
    () async {
      final bundle = Platform.environment['XL_TEST_BUNDLE_DIR'];
      if (bundle == null) {
        await RustLib.init();
      } else {
        await initializeBundledCore(executableDirectory: Directory(bundle));
      }
      final root = await Directory.systemTemp.createTemp('xl-bridge-');
      addTearDown(() => root.delete(recursive: true));
      final db = '${root.path}/index.sqlite';
      final audio = File('${root.path}/春天.wav');
      final wav = ByteData(16044);
      final bytes = wav.buffer.asUint8List();
      void tag(int offset, String text) => bytes.setAll(offset, text.codeUnits);
      void u16(int offset, int value) =>
          wav.setUint16(offset, value, Endian.little);
      void u32(int offset, int value) =>
          wav.setUint32(offset, value, Endian.little);
      tag(0, 'RIFF');
      u32(4, 16036);
      tag(8, 'WAVEfmt ');
      u32(16, 16);
      u16(20, 1);
      u16(22, 1);
      u32(24, 8000);
      u32(28, 16000);
      u16(32, 2);
      u16(34, 16);
      tag(36, 'data');
      u32(40, 16000);
      await audio.writeAsBytes(bytes);
      expect(await importTracks(dbPath: db, paths: [audio.path]), 1);
      expect(await importTracks(dbPath: db, paths: [audio.path]), 0);
      Future<List<LibraryTrack>> query() =>
          findTracks(dbPath: db, query: '春', limit: 20, offset: 0);
      final row = (await query()).single;
      expect(row.durationMs, 1000);
      await removeTrack(dbPath: db, path: row.path);
      expect(await query(), isEmpty);
      expect(await audio.exists(), isTrue);
      final batch = [for (var i = 0; i < 129; i++) audio.path];
      final steps = await importMusicFiles(dbPath: db, paths: batch).toList();
      expect(steps.map((event) => event.checked), [128, 129]);
      expect(steps.map((event) => event.updated), [null, 1]);
      final next = await importMusicFiles(dbPath: db, paths: [audio.path]).last;
      expect(next.updated, 0);
      expect((await query()).single.durationMs, 1000);
      await expectLater(
        importMusicFiles(dbPath: db, paths: ['${root.path}/missing.mp3']).last,
        throwsA(anything),
      );
      await expectLater(updateEndpoint(repo: 'foo/../bad'), throwsA(anything));
    },
  );
}
