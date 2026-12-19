import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

final artworkDiskCache = ArtworkDiskCache();

/// Stores validated public artwork by its request key.
final class ArtworkDiskCache {
  Directory? _directory;
  static const maxEntryBytes = 2 * 1024 * 1024;
  static const _maxBytes = 32 * 1024 * 1024;
  static const _maxEntries = 192;
  static final _namePattern = RegExp(r'^[a-f0-9]{64}\.image$');
  Future<void> _tail = Future.value();
  int _generation = 0;
  int get generation => _generation;
  bool get enabled => _directory != null;

  void configure(Directory root) {
    _generation++;
    _directory = Directory(p.join(root.path, 'artwork-cache'));
  }

  Future<T> _serial<T>(Future<T> Function() job) {
    final next = _tail.then((_) => job());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  String _name(String key) => '${sha256.convert(utf8.encode(key))}.image';

  Future<Directory?> _safeDirectory({bool create = false}) async {
    final dir = _directory;
    if (dir == null) return null;
    var type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound && create) {
      await dir.create();
      type = await FileSystemEntity.type(dir.path, followLinks: false);
    }
    return type == FileSystemEntityType.directory ? dir : null;
  }

  Future<Uint8List?> read(String key) => _serial(() async {
    try {
      final dir = await _safeDirectory();
      if (dir == null) return null;
      final file = File(p.join(dir.path, _name(key)));
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final size = await file.length();
      if (size < 1 || size > maxEntryBytes) return null;
      return await file
          .openRead(0, maxEntryBytes + 1)
          .fold(BytesBuilder(copy: false), (bytes, chunk) => bytes..add(chunk))
          .then(
            (bytes) => bytes.length <= maxEntryBytes ? bytes.takeBytes() : null,
          );
    } on FileSystemException {
      return null;
    }
  });

  Future<void> remember(String key, Uint8List bytes, int generation) =>
      _serial(() async {
        if (generation != _generation ||
            bytes.isEmpty ||
            bytes.length > maxEntryBytes) {
          return;
        }
        try {
          final dir = await _safeDirectory(create: true);
          if (dir == null || generation != _generation) return;
          final staging = await dir.createTemp('.write-');
          try {
            final file = File(p.join(staging.path, 'image'));
            await file.writeAsBytes(bytes, flush: true);
            if (generation != _generation) return;
            await file.rename(p.join(dir.path, _name(key)));
          } finally {
            await staging.delete(recursive: true);
          }
          final entries = await _entries(dir);
          entries.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
          var remaining = entries.length,
              size = entries.fold(0, (n, item) => n + item.stat.size);
          for (final item in entries) {
            if (remaining <= _maxEntries && size <= _maxBytes) break;
            await item.file.delete();
            remaining--;
            size -= item.stat.size;
          }
        } on FileSystemException {
          // Artwork can still be shown if caching is unavailable.
        }
      });

  Future<List<({File file, FileStat stat})>> _entries(Directory? dir) async {
    if (dir == null) return [];
    return [
      await for (final entry in dir.list(followLinks: false))
        if (entry is File && _namePattern.hasMatch(p.basename(entry.path)))
          (file: entry, stat: await entry.stat()),
    ];
  }

  Future<({int entries, int bytes})> usage() => _serial(() async {
    final entries = await _entries(await _safeDirectory());
    return (
      entries: entries.length,
      bytes: entries.fold(0, (n, item) => n + item.stat.size),
    );
  });

  Future<void> clear() {
    _generation++;
    return _serial(() async {
      for (final item in await _entries(await _safeDirectory())) {
        await item.file.delete();
      }
    });
  }
}
