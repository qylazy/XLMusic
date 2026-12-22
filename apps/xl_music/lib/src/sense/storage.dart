import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

/// Local Sense snapshots. Callers own schema validation and queueing. The
/// isolate receives only the path and plain JSON, never the playback state.
Future<Map<String, dynamic>?> readSenseFile(
  String path, {
  int limit = 2 * 1024 * 1024,
}) => Isolate.run(() async {
  try {
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final file = await File(path).open();
    final List<int> bytes;
    try {
      final size = await file.length();
      if (size > limit) return null;
      bytes = await file.read(size);
    } finally {
      await file.close();
    }
    final data = jsonDecode(utf8.decode(bytes));
    return data is Map<String, dynamic> ? data : null;
  } on FormatException {
    return null;
  } on PathNotFoundException {
    return null;
  }
});

Future<void> writeSenseFile(
  String path,
  Map<String, dynamic> data, {
  int limit = 2 * 1024 * 1024,
}) => Isolate.run(() async {
  final bytes = utf8.encode(jsonEncode(data));
  if (bytes.length > limit) throw const FileSystemException('音乐记忆超出容量限制');
  final file = File(path);
  await file.parent.create(recursive: true);
  final temporary = await file.parent.createTemp('.sense-');
  try {
    final staged = File(p.join(temporary.path, 'data'));
    await staged.writeAsBytes(bytes, flush: true);
    await staged.rename(path);
  } finally {
    try {
      await temporary.delete(recursive: true);
    } on FileSystemException {
      // The temporary directory is no longer needed after a successful rename.
    }
  }
});
