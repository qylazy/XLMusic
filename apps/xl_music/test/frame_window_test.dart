import 'package:flutter_test/flutter_test.dart';

import '../tool/profile.dart' show FrameWindow;

void main() {
  test('p95 and over-budget counts use the reported display rate', () {
    final sample = FrameWindow(120);
    final standard = FrameWindow(60);
    for (var i = 1; i <= 100; i++) {
      sample.record(i * 100, i * 110);
      standard.record(i * 100, i * 110);
    }
    expect(sample.slowFrames, 25);
    expect(standard.slowFrames, 0);
    expect(sample.report, contains('UI p95 9.50 ms'));
    expect(sample.report, contains('Raster p95 10.45 ms'));
    expect(sample.length, 100);
  });
}
