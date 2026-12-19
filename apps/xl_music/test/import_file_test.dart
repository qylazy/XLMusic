import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/import_file.dart';

void main() {
  test(
    'transient file imports deduplicate and preserve same-name variants',
    () async {
      final dir = await Directory.systemTemp.createTemp('xl-import-test-');
      addTearDown(() => dir.delete(recursive: true));
      Future<File> save(int byte) =>
          persistAudio(dir, '../歌名.flac', Stream.value([byte]));
      final first = await save(1);
      final same = await save(1);
      final other = await save(2);
      expect(same.path, first.path);
      expect(first.path, startsWith(dir.path));
      expect(other.path, isNot(first.path));
      expect(await first.readAsBytes(), [1]);
      expect(await other.readAsBytes(), [2]);
      await expectLater(
        persistAudio(dir, '..', const Stream.empty()),
        throwsFormatException,
      );
      await expectLater(
        persistAudio(dir, 'broken', Stream.error(StateError('cancelled'))),
        throwsStateError,
      );
      expect(
        await dir
            .list(recursive: true)
            .where((f) => f.path.contains('.incoming-'))
            .isEmpty,
        isTrue,
      );
    },
  );
}
