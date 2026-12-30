import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'desktop_platform.dart';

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
    if (!hasMusicWorkspace ||
        !p.isAbsolute(path) ||
        path.contains('\u0000')) {
      return Future.value();
    }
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

      final result = Platform.isWindows || Platform.isAndroid
          ? await _portableThumbnail(method, path)
          : await _channel.invokeMethod<Uint8List>(method, path);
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

  static Future<Uint8List?> _portableThumbnail(
    String method,
    String path,
  ) async {
    final bytes = await localArtwork(
      path: path,
      artist: method == 'artistThumbnail',
    );
    if (bytes == null || bytes.isEmpty) return null;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width, height = descriptor.height;
      if (width < 1 || height < 1 || width * height > 64000000) return null;
      final edge = method == 'largeArtwork' ? 500 : 160;
      if (bytes.length <= _maxThumbnailBytes &&
          math.max(width, height) <= edge) {
        return bytes;
      }
      final scale = math.min(1.0, edge / math.max(width, height));
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (width * scale).round()),
        targetHeight: math.max(1, (height * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } on Exception {
      // A malformed image should fall back to the generated cover.
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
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
