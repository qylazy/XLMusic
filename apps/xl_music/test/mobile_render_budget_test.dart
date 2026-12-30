import 'dart:ui' show FrameTiming;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/mobile/neon.dart';
import 'package:xl_music/src/mobile/render_budget.dart';

void main() {
  test('short spikes, idle gaps and refresh changes reset raster pressure', () {
    final budget = MobileRasterBudget();
    var vsync = 0;
    bool window(int overdue, {double rate = 60, int cost = 18000}) {
      var fellBack = false;
      for (var i = 0; i < 60; i++) {
        vsync += (1000000 / rate).round();
        fellBack |= budget.record(vsync, i < overdue ? cost : 5000, rate);
      }
      return fellBack;
    }

    expect(window(59), isFalse);
    expect(window(11), isFalse);
    expect(window(60), isFalse);
    vsync += 1500000;
    expect(window(60), isFalse);
    expect(window(12, rate: 120, cost: 9200), isFalse);
    expect(window(12, rate: 120, cost: 9200), isTrue);
  });

  test('unknown display rates and on-budget frames never trigger fallback', () {
    final budget = MobileRasterBudget();
    for (final rate in [0.0, double.nan, double.infinity, 60.0]) {
      for (var i = 0; i < 300; i++) {
        expect(budget.record(i * 16667, 16666, rate), isFalse);
      }
    }
  });

  testWidgets('sustained GPU load removes blur and keeps content mounted', (
    tester,
  ) async {
    final content = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: MobileRenderBudget(
          child: NeonFrostedSurface(child: SizedBox(key: content)),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    final element = content.currentContext;
    final frames = List.generate(120, (index) {
      final at = index * 33333;
      return FrameTiming(
        vsyncStart: at,
        buildStart: at,
        buildFinish: at + 200,
        rasterStart: at + 200,
        rasterFinish: at + 34000,
        rasterFinishWallTime: at + 34000,
      );
    });
    final report = tester.platformDispatcher.onReportTimings!;
    report(frames.sublist(0, 60));
    await tester.pump();
    expect(find.byType(BackdropFilter), findsOneWidget);
    report(frames.sublist(60));
    await tester.pump();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(content.currentContext, same(element));
    await tester.pumpWidget(const SizedBox.shrink());
    report(frames);
    expect(tester.takeException(), isNull);
  });
}
