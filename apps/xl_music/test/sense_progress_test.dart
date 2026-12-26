import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/sense/controller.dart';
import 'package:xl_music/src/sense/progress_ui.dart';

void main() {
  testWidgets(
    'an instant result draws every check in sequence without a long backlog',
    (tester) async {
      final flow = SenseActivity('', true)..step('Preparing');
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(Brightness.light),
          home: Scaffold(
            body: SenseProgressView(
              activity: flow,
              compact: true,
              collapsibleWhenDone: true,
            ),
          ),
        ),
      );
      for (var i = 1; i < 8; i++) {
        flow.step('Stage $i');
      }
      flow.finish(20);
      await tester.pump();
      final seen = <int>{};
      for (var frame = 0; frame < 78; frame++) {
        for (var i = 0; i < 8; i++) {
          if (find.byKey(ValueKey('sense-check-$i')).evaluate().isNotEmpty) {
            seen.add(i);
          }
        }
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(seen, orderedEquals(List.generate(8, (i) => i)));
      expect(find.byKey(const ValueKey('sense-progress')), findsOneWidget);
      await tester.pumpAndSettle();
    },
  );
  testWidgets('elapsed time rolls over to minutes and seconds across stages', (
    tester,
  ) async {
    final flow = SenseActivity('', false)..step('分析音乐记忆');
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(Brightness.light),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: SenseProgressView(activity: flow, compact: true),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 59));
    expect(find.text('59 秒'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1 分 00 秒'), findsOneWidget);
    flow.step('复核');
    await tester.pump(const Duration(seconds: 53));
    expect(find.text('1 分 53 秒'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('2 分 00 秒'), findsOneWidget);
    flow.finish(1);
    await tester.pumpAndSettle();
    expect(find.text('2 分 00 秒'), findsNothing);
  });

  testWidgets(
    'long runs keep the active stage visible and reveal history on demand',
    (tester) async {
      final flow = SenseActivity('', false);
      for (var i = 1; i <= 12; i++) {
        flow.step('阶段 $i');
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(Brightness.light),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: SenseProgressView(
                activity: flow,
                compact: true,
                collapsibleWhenDone: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('阶段 1'), findsNothing);
      expect(find.text('阶段 11'), findsOneWidget);
      expect(find.text('阶段 12'), findsOneWidget);
      flow.finish(8);
      await tester.pumpAndSettle();
      expect(find.text('阶段 12'), findsNothing);
      expect(find.text('已选出 8 首歌'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sense-progress')));
      await tester.pumpAndSettle();
      expect(find.text('阶段 1'), findsOneWidget);
      expect(find.text('阶段 12'), findsOneWidget);
    },
  );
}
