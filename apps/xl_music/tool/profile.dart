// Run on a physical display with flutter run --profile -t tool/profile.dart.
// This entry point is excluded from the regular build. Only aggregate timings
// are printed locally. No track names, paths or other user data are sampled.
import 'dart:math';
import 'dart:ui' show FrameTiming;

import 'package:flutter/widgets.dart';
import 'package:xl_music/main.dart' as player;

class FrameWindow {
  FrameWindow(this.refreshRate);

  final double refreshRate;
  final _ui = <int>[];
  final _raster = <int>[];
  int _slowFrames = 0;
  int get length => _ui.length;
  double get budgetUs => 1000000 / refreshRate;
  int get slowFrames => _slowFrames;

  void record(int buildUs, int rasterUs) {
    _ui.add(buildUs);
    _raster.add(rasterUs);
    // The two pipeline stages run on separate threads. Count a frame once
    // when at least one stage alone takes longer than the display interval.
    if (max(buildUs, rasterUs) > budgetUs) _slowFrames++;
  }

  String _p95(List<int> samples) {
    final sorted = [...samples]..sort();
    final index = (sorted.length * .95).ceil() - 1;
    return (sorted[index] / 1000).toStringAsFixed(2);
  }

  String get report {
    if (length == 0) return '暂无帧样本';
    return 'XLMusic ${refreshRate.toStringAsFixed(1)} Hz  '
        '预算 ${(budgetUs / 1000).toStringAsFixed(2)} ms  '
        'UI p95 ${_p95(_ui)} ms  '
        'Raster p95 ${_p95(_raster)} ms  '
        '超预算 $_slowFrames/$length';
  }
}

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  FrameWindow? window;
  binding.addTimingsCallback((List<FrameTiming> frames) {
    final rate = binding.platformDispatcher.implicitView?.display.refreshRate;
    if (rate == null || !rate.isFinite || rate <= 0) return;
    var sample = window ?? FrameWindow(rate);
    if (sample.refreshRate != rate) {
      sample = FrameWindow(rate);
    }
    for (final frame in frames) {
      sample.record(
        frame.buildDuration.inMicroseconds,
        frame.rasterDuration.inMicroseconds,
      );
      if (sample.length == 120) {
        debugPrint(sample.report);
        sample = FrameWindow(rate);
      }
    }
    window = sample;
  });
  await player.main();
}
