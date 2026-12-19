import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/artwork_disk_cache.dart';

void main() {
  test(
    'artwork reopens from disk, clears only its entries and drops stale writes',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-artwork-test-');
      addTearDown(() => root.delete(recursive: true));
      final cache = ArtworkDiskCache()..configure(root);
      const key = 'netease:https://example.com/image.png';
      final bytes = Uint8List.fromList([1, 2, 3]);
      await cache.remember(key, bytes, cache.generation);
      final reopened = ArtworkDiskCache()..configure(root);
      expect(await reopened.read(key), bytes);
      expect(await reopened.usage(), (entries: 1, bytes: 3));
      final unrelated = File('${root.path}/artwork-cache/leave.txt');
      await unrelated.writeAsString('preserve');
      final formerGeneration = reopened.generation;
      await reopened.clear();
      await reopened.remember(key, bytes, formerGeneration);
      expect(await reopened.usage(), (entries: 0, bytes: 0));
      expect(await reopened.read(key), isNull);
      expect(await unrelated.readAsString(), 'preserve');
    },
  );
}
