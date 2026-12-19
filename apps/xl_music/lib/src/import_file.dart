import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// A picker can hand out transient URIs on mobile. Take an app-private copy
/// without buffering the file in the UI isolate. Keep the original basename
/// for untagged music. A repeat import reuses the same file and index row.
Future<File> persistAudio(
  Directory root,
  String name,
  Stream<List<int>> bytes,
) async {
  final basename = p.basename(name);
  if (basename.isEmpty || basename == '.' || basename == '..') {
    throw const FormatException('文件名无效');
  }
  final imports = await Directory(p.join(root.path, 'imports'))
      .create(recursive: true);
  final pending = await imports.createTemp('.incoming-');
  try {
    final data = File(p.join(pending.path, 'audio'));
    await bytes.pipe(data.openWrite());
    final digest = await _digest(data.path);
    final target = File(p.join(imports.path, digest, basename));
    if (!await target.exists()) {
      await target.parent.create(recursive: true);
      await data.rename(target.path);
    }
    return target;
  } finally {
    await pending.delete(recursive: true);
  }
}

Future<String> _digest(String path) => Isolate.run(
  () async => (await sha256.bind(File(path).openRead()).single).toString(),
);
