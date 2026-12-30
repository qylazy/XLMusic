import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../accounts.dart' hide AccountPage;

/// Checks the standard 8-byte PNG magic header.
bool isPngBytes(Uint8List bytes) =>
    bytes.length >= 8 &&
    bytes[0] == 0x89 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x4E &&
    bytes[3] == 0x47 &&
    bytes[4] == 0x0D &&
    bytes[5] == 0x0A &&
    bytes[6] == 0x1A &&
    bytes[7] == 0x0A;

/// Checks the standard 3-byte JPEG SOI + marker prefix.
bool isJpegBytes(Uint8List bytes) =>
    bytes.length >= 3 &&
    bytes[0] == 0xFF &&
    bytes[1] == 0xD8 &&
    bytes[2] == 0xFF;

/// Renders [view] into a crisp, pure-white PNG with a generous quiet zone
/// suitable for Android gallery QR recognition.
///
/// Supports both:
/// - string payload challenges ([QrLoginView.data], e.g. NetEase, KuGou, Soda)
/// - raster image challenges ([QrLoginView.image], PNG or JPEG, e.g. QQ, WeChat)
///
/// Never logs or persists QR content, never copies to clipboard, and returns
/// `null` when the QR code is hidden for security verification or unavailable.
Future<Uint8List?> exportQrToPng(
  QrLoginView view, {
  int size = 880,
  int quietZone = 96,
}) async {
  if (view.needsVerification) return null;
  final clampedSize = size.clamp(256, 2048);
  final maxQuiet = (clampedSize * 0.25).floor();
  final clampedQuiet = quietZone.clamp(32, maxQuiet);
  final inner = (clampedSize - clampedQuiet * 2).toDouble();

  final data = view.data?.trim();
  if (data != null && data.isNotEmpty) {
    return _renderDataQrPng(
      data,
      size: clampedSize,
      quietZone: clampedQuiet.toDouble(),
      inner: inner,
    );
  }

  final imageBytes = view.image;
  if (imageBytes != null && imageBytes.isNotEmpty) {
    return _renderRasterQrPng(
      imageBytes,
      size: clampedSize,
      quietZone: clampedQuiet.toDouble(),
      inner: inner,
    );
  }
  return null;
}

Future<Uint8List?> _renderDataQrPng(
  String data, {
  required int size,
  required double quietZone,
  required double inner,
}) async {
  ui.Picture? picture;
  ui.Image? rendered;
  try {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      Paint()..color = Colors.white,
    );
    canvas.save();
    canvas.translate(quietZone, quietZone);
    final painter = QrPainter(
      data: data,
      version: QrVersions.auto,
      errorCorrectionLevel: QrErrorCorrectLevel.M,
      gapless: true,
      eyeStyle: const QrEyeStyle(
        eyeShape: QrEyeShape.square,
        color: Colors.black,
      ),
      dataModuleStyle: const QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: Colors.black,
      ),
    );
    painter.paint(canvas, Size(inner, inner));
    canvas.restore();

    picture = recorder.endRecording();
    rendered = await picture.toImage(size, size);
    final byteData = await rendered.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return null;
    return byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
  } catch (_) {
    return null;
  } finally {
    rendered?.dispose();
    picture?.dispose();
  }
}

Future<Uint8List?> _renderRasterQrPng(
  Uint8List sourceBytes, {
  required int size,
  required double quietZone,
  required double inner,
}) async {
  ui.Codec? codec;
  ui.Image? decoded;
  ui.Picture? picture;
  ui.Image? rendered;
  try {
    codec = await ui.instantiateImageCodec(sourceBytes);
    final frame = await codec.getNextFrame();
    decoded = frame.image;
    if (decoded.width <= 0 || decoded.height <= 0) return null;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      Paint()..color = Colors.white,
    );

    final srcW = decoded.width.toDouble();
    final srcH = decoded.height.toDouble();
    final scale = math.min(inner / srcW, inner / srcH);
    final dstW = srcW * scale;
    final dstH = srcH * scale;
    final dstLeft = quietZone + (inner - dstW) / 2;
    final dstTop = quietZone + (inner - dstH) / 2;

    // Nearest-neighbor keeps sharp black/white QR grid modules on PNG sources,
    // while medium filtering avoids ringing artifacts on JPEG sources (WeChat).
    final quality = isJpegBytes(sourceBytes)
        ? FilterQuality.medium
        : FilterQuality.none;

    canvas.drawImageRect(
      decoded,
      Rect.fromLTWH(0, 0, srcW, srcH),
      Rect.fromLTWH(dstLeft, dstTop, dstW, dstH),
      Paint()
        ..isAntiAlias = quality != FilterQuality.none
        ..filterQuality = quality,
    );

    picture = recorder.endRecording();
    rendered = await picture.toImage(size, size);
    final byteData = await rendered.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return null;
    return byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
  } catch (_) {
    return null;
  } finally {
    rendered?.dispose();
    picture?.dispose();
    decoded?.dispose();
    codec?.dispose();
  }
}
