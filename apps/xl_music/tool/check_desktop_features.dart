// Compare the Windows decoder against the accelerated Mac implementation
// on exactly the same generated files. No raw samples leave the test folder.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:xl_core_bridge/xl_core_bridge.dart';

Future<void> main(List<String> args) async {
  await RustLib.init();
  var count = 0;
  var energy = 0.0, dynamicRange = 0.0, tempo = 0.0, confidence = 0.0;
  await for (final file in Directory(args.single).list()) {
    if (!file.path.endsWith('.json')) continue;
    final expected = jsonDecode(await File(file.path).readAsString()) as List?;
    final path = file.path.substring(0, file.path.length - 5);
    final actual = await analyzeLocalAudio(path: path);
    count++;
    if (expected == null && actual == null) continue;
    if (actual == null || expected == null || actual.length != 13) {
      throw StateError(
        'Decoder disagreement for ${file.uri.pathSegments.last}',
      );
    }
    double delta(int i) => (actual[i] - (expected[i] as num)).abs();
    for (var i = 0; i < 10; i++) {
      energy = math.max(energy, delta(i));
    }
    dynamicRange = math.max(dynamicRange, delta(10));
    confidence = math.max(confidence, delta(12));
    if ((actual[12] >= .18) != ((expected[12] as num) >= .18)) {
      throw StateError(
        'Beat visibility differs for ${file.uri.pathSegments.last}',
      );
    }
    if (actual[12] >= .18) tempo = math.max(tempo, delta(11));
  }
  stdout.writeln(
    'Desktop feature comparison for $count files. Worst differences '
    'band $energy, range $dynamicRange, BPM $tempo, confidence $confidence',
  );
  if (count < 27 ||
      energy > .001 ||
      dynamicRange > .001 ||
      tempo > .1 ||
      confidence > .01) {
    throw StateError('Desktop audio analysis exceeded tolerance');
  }
}
