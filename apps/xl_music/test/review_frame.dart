import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Load system type only for opt-in, offscreen review on macOS.
Future<void> loadReviewFonts() async {
  if (!Platform.isMacOS || Platform.environment['XL_FRAME_DIR'] == null) {
    return;
  }
  final fonts = [
    File(
      Platform.environment['XL_CJK_FONT'] ??
          '/System/Library/Fonts/STHeiti Light.ttc',
    ),
    File('/System/Library/Fonts/SFNS.ttf'),
  ];
  final bytes = [
    for (final file in fonts)
      if (await file.exists()) ByteData.sublistView(await file.readAsBytes()),
  ];
  for (final family in [
    'PingFang SC',
    'Microsoft YaHei UI',
    'Roboto',
    'Segoe UI',
    'Ahem',
    'FlutterTest',
    '.AppleSystemUIFont',
    'SF Pro Text',
  ]) {
    final loader = FontLoader(family);
    for (final data in bytes) {
      loader.addFont(Future.value(data));
    }
    await loader.load();
  }
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

Future<void> captureReviewFrame(
  WidgetTester tester,
  GlobalKey key,
  String name,
) async {
  final out = Platform.environment['XL_FRAME_DIR'];
  if (out == null) return;
  await tester.runAsync(() async {
    final view =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await view.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(out).create(recursive: true);
      await File('$out/$name.png').writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
