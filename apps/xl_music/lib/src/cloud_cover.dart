import 'dart:async';
import 'dart:convert';

import 'accounts/qr_http.dart';

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'accounts/cloud_cover_url.dart';
import 'accounts/connection.dart';
import 'accounts/models.dart';
import 'artwork_disk_cache.dart';

const _loadTimeout = Duration(seconds: 5);
const _maxLoads = 4;
const _maxThumbnailBytes = 512 * 1024;
const _maxArtworkBytes = 2 * 1024 * 1024;
int _activeLoads = 0;

final class _CoverTooLarge implements Exception {
  const _CoverTooLarge();
}

/// Fetches public artwork without account credentials while covers are enabled.
Future<Uint8List?> loadCloudCover(
  AccountPlatform platform,
  Uri url,
  AccountOperation operation, {
  bool highResolution = false,
}) async {
  final thumbnail = cloudCoverRequestUrl(
    platform,
    url,
    highResolution: highResolution,
  );
  final maxBytes = highResolution ? _maxArtworkBytes : _maxThumbnailBytes;
  final maxDimension = highResolution
      ? cloudCoverHighResolutionSize
      : cloudCoverMaxDimension;
  if (thumbnail == null || _activeLoads >= _maxLoads) return null;

  final lookup =
      platform == AccountPlatform.kugou && thumbnail.host == 'm.kugou.com';
  final key =
      '${platform.name}:$thumbnail${lookup && highResolution ? ":hd" : ""}';
  final generation = artworkDiskCache.generation;
  _activeLoads++;
  HttpClient? client;
  StreamIterator<List<int>>? body;
  var stopped = false;
  var decoding = false;
  var diskHit = false;

  void closeTransport() {
    body?.cancel().ignore();
    body = null;
    client?.close(force: true);
    client = null;
  }

  Future<Uint8List?> loadThumbnail(Uri target) async {
    operation.check();
    final transport = client = HttpClient();
    late final String mimeType;
    late final Uint8List payload;
    try {
      transport
        ..connectionTimeout = _loadTimeout
        ..autoUncompress = false
        ..userAgent = null
        ..findProxy = (_) => 'DIRECT';
      final request = await transport.getUrl(target);
      if (stopped) return null;
      request
        ..followRedirects = false
        ..persistentConnection = false;
      request.headers
        ..set(HttpHeaders.acceptHeader, 'image/jpeg, image/png')
        ..set(HttpHeaders.acceptEncodingHeader, 'identity');

      final response = await request.close();
      if (stopped ||
          response.statusCode != HttpStatus.ok ||
          response.contentLength == 0) {
        return null;
      }
      final type = response.headers.contentType?.mimeType.toLowerCase();
      if (type == null ||
          (type != 'image/jpeg' &&
              type != 'image/jpg' &&
              type != 'image/png')) {
        return null;
      }
      mimeType = type;
      final encoding = response.headers.value(
        HttpHeaders.contentEncodingHeader,
      );
      if (encoding != null && encoding.toLowerCase() != 'identity') return null;
      if (response.contentLength > maxBytes) throw const _CoverTooLarge();

      final stream = body = StreamIterator(response);
      final bytes = BytesBuilder(copy: false);
      while (await stream.moveNext()) {
        if (stopped) return null;
        final chunk = stream.current;
        if (bytes.length + chunk.length > maxBytes) {
          throw const _CoverTooLarge();
        }
        bytes.add(chunk);
      }
      if (stopped) return null;
      payload = bytes.takeBytes();
    } finally {
      closeTransport();
    }

    final allowMislabeledPng =
        mimeType == 'image/jpg' &&
        platform == AccountPlatform.netease &&
        neteaseThumbnailMayBeMislabeledPng(target);
    if (!_matchesFormat(payload, mimeType, allowMislabeledPng)) return null;

    // Keep the slot until Flutter finishes any decode already in flight.
    decoding = true;
    try {
      return await _validateImage(payload, maxDimension, () => stopped);
    } finally {
      decoding = false;
      if (stopped) _activeLoads--;
    }
  }

  Future<Uint8List?> load() async {
    final stored = artworkDiskCache.enabled
        ? await artworkDiskCache.read(key)
        : null;
    if (stopped) return null;
    operation.check();
    if (generation == artworkDiskCache.generation &&
        stored != null &&
        _matchesFormat(stored, 'image/jpeg', true)) {
      decoding = true;
      try {
        final valid = await _validateImage(stored, maxDimension, () => stopped);
        if (valid != null) {
          diskHit = true;
          return valid;
        }
      } catch (_) {
        // An unreadable cached image can be replaced by a fresh thumbnail.
      } finally {
        decoding = false;
        if (stopped) _activeLoads--;
      }
    }
    if (stopped) return null;
    try {
      if (lookup) {
        final response = await qrTransportFor(const ['m.kugou.com'])(
          QrRequest(thumbnail),
          operation,
        );
        if (stopped || response.status != 200) return null;
        final data = jsonDecode(response.text);
        if (data is! Map ||
            data['hash'] != thumbnail.queryParameters['hash'] ||
            data['album_img'] is! String) {
          return null;
        }
        final cover = cloudCoverUrl(
          platform,
          (data['album_img'] as String).replaceAll(
            '{size}',
            highResolution ? '800' : '300',
          ),
        );
        if (cover == null || cover.host != 'imge.kugou.com') return null;
        return await loadThumbnail(cover);
      }
      return await loadThumbnail(thumbnail);
    } on _CoverTooLarge {
      if (stopped || highResolution) return null;
      // Retry only size failures and keep both requests inside one deadline.
      final smaller = cloudCoverRequestUrl(platform, url, smaller: true);
      if (smaller == null) return null;
      return loadThumbnail(smaller);
    }
  }

  try {
    operation.check();
    final result = await operation.wait(load().timeout(_loadTimeout));
    operation.check();
    if (result != null && !diskHit && artworkDiskCache.enabled) {
      unawaited(artworkDiskCache.remember(key, result, generation));
    }
    return result;
  } catch (_) {
    return null;
  } finally {
    stopped = true;
    closeTransport();
    if (!decoding) _activeLoads--;
  }
}

/// Plugin artwork uses the same bounded decoder. Its transport belongs to
/// the activation so the host can revoke it independently of account covers.
Future<Uint8List?> loadPluginArtwork(
  PluginPlatform platform,
  Uri uri,
  AccountOperation operation, {
  required bool highResolution,
}) async {
  final loader = platform.loadArtwork;
  if (loader == null) return null;
  final limit = highResolution ? _maxArtworkBytes : _maxThumbnailBytes;
  final cancelled = Completer<void>();
  var stopped = false;
  try {
    operation.check();
    final data = await operation.wait(
      loader(uri, limit, cancelled.future).timeout(_loadTimeout),
    );
    if (data == null ||
        data.length > limit ||
        !_matchesFormat(data, 'image/jpeg', true)) {
      return null;
    }
    operation.check();
    return await operation.wait(
      _validateImage(
        data,
        highResolution ? cloudCoverHighResolutionSize : cloudCoverMaxDimension,
        () => stopped,
      ),
    );
  } finally {
    stopped = true;
    cancelled.complete();
  }
}

const _pngSignature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

bool _matchesFormat(Uint8List bytes, String mimeType, bool allowMislabeledPng) {
  if (mimeType != 'image/png' &&
      bytes.length >= 5 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff &&
      bytes[bytes.length - 2] == 0xff &&
      bytes.last == 0xd9) {
    return true;
  }
  return (mimeType == 'image/png' || allowMislabeledPng) && _isStaticPng(bytes);
}

bool _isStaticPng(Uint8List bytes) {
  if (bytes.length < _pngSignature.length) return false;
  for (var index = 0; index < _pngSignature.length; index++) {
    if (bytes[index] != _pngSignature[index]) return false;
  }
  final data = ByteData.sublistView(bytes);
  var offset = _pngSignature.length;
  while (offset + 12 <= bytes.length) {
    final length = data.getUint32(offset);
    final end = offset + 12 + length;
    if (end > bytes.length) return false;
    final type = data.getUint32(offset + 4);
    if (offset == _pngSignature.length &&
        (type != 0x49484452 || length != 13)) {
      return false; // IHDR
    }
    // Flutter may expose an animated PNG as a single frame.
    if (type == 0x6163544c || type == 0x6663544c || type == 0x66644154) {
      return false; // acTL, fcTL, fdAT
    }
    if (type == 0x49454e44) {
      return length == 0 &&
          end == bytes.length &&
          data.getUint32(offset + 8) == 0xae426082; // IEND
    }
    offset = end;
  }
  return false;
}

Future<Uint8List?> _validateImage(
  Uint8List bytes,
  int maxDimension,
  bool Function() stopped,
) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    if (stopped()) return null;
    final image = descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (stopped() || image.width < 1 || image.height < 1) return null;
    if (image.width > maxDimension || image.height > maxDimension) {
      throw const _CoverTooLarge();
    }
    final decoder = codec = await image.instantiateCodec();
    if (stopped() || decoder.frameCount != 1) return null;
    final frame = await decoder.getNextFrame();
    frame.image.dispose();
    return stopped() ? null : bytes.asUnmodifiableView();
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
