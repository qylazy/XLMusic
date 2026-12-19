import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

/// Loads a bounded, local thumbnail. A null result lets the caller use its
/// generated cover. Album artwork is never shared across track paths.
final class CoverStore {
  CoverStore._();

  static final instance = CoverStore._();
  static const _channel = MethodChannel('com.xinglanzhenke.xlmusic/cover');
  static const _maxBytes = 16 * 1024 * 1024;
  static const _maxThumbnailBytes = 1024 * 1024;
  static const _maxEntries = 128;
  static const _maxReads = 4;

  final _cache = <(String, String), _CoverEntry>{};
  final _pending = <(String, String), Future<Uint8List?>>{};
  final _waiting = Queue<Completer<void>>();
  int _cachedBytes = 0;
  int _reading = 0;
  int _generation = 0;

  void clearCache() {
    _generation++;
    _cache.clear();
    _pending.clear();
    _cachedBytes = 0;
  }

  Future<Uint8List?> load(LibraryTrack track, {bool highResolution = false}) =>
      _request(track, highResolution ? 'largeArtwork' : 'thumbnail');

  Future<Uint8List?> loadArtist(LibraryTrack track) =>
      _request(track, 'artistThumbnail');

  Future<Uint8List?> _request(LibraryTrack track, String method) {
    final path = track.path;
    if (!Platform.isMacOS || !path.startsWith('/')) return Future.value();
    final key = (method, path);
    return _pending.putIfAbsent(key, () {
      final generation = _generation;
      return _load(key).whenComplete(() {
        if (generation == _generation) _pending.remove(key);
      });
    });
  }

  Future<Uint8List?> _load((String, String) key) async {
    final (method, path) = key;
    final generation = _generation;
    if (_reading == _maxReads) {
      final ready = Completer<void>();
      _waiting.add(ready);
      await ready.future;
    } else {
      _reading++;
    }

    try {
      final stat = await FileStat.stat(path);
      if (generation != _generation) return null;
      final previous = _cache.remove(key);
      if (previous != null) {
        if (stat.type == FileSystemEntityType.file &&
            stat.modified == previous.modified &&
            stat.changed == previous.changed &&
            stat.size == previous.size) {
          _cache[key] = previous;
          return previous.bytes;
        }
        _cachedBytes -= previous.bytes?.length ?? 0;
      }
      if (stat.type != FileSystemEntityType.file || stat.size == 0) return null;

      final result = await _channel.invokeMethod<Uint8List>(method, path);
      final bytes =
          result != null &&
              result.isNotEmpty &&
              result.length <= _maxThumbnailBytes
          ? result.asUnmodifiableView()
          : null;
      if (generation != _generation) return bytes;
      _cache[key] = _CoverEntry(stat, bytes);
      _cachedBytes += bytes?.length ?? 0;
      while (_cache.length > _maxEntries || _cachedBytes > _maxBytes) {
        _cachedBytes -= _cache.remove(_cache.keys.first)?.bytes?.length ?? 0;
      }
      return bytes;
    } on FileSystemException {
      return null;
    } on ArgumentError {
      return null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } finally {
      if (_waiting.isEmpty) {
        _reading--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }
}

final class _CoverEntry {
  _CoverEntry(FileStat stat, this.bytes)
    : modified = stat.modified,
      changed = stat.changed,
      size = stat.size;

  final Uint8List? bytes;
  final DateTime modified;
  final DateTime changed;
  final int size;
}
