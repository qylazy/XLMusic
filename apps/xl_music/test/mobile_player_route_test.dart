import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/mobile/lyrics_scroll.dart';
import 'package:xl_music/src/mobile/player_route.dart';

const _music = ValueKey('music-list');
const _player = ValueKey('player-page');

Future<MobilePlayerRoute> _open(WidgetTester t, {bool reduced = false}) async {
  final nav = GlobalKey<NavigatorState>();
  await t.pumpWidget(
    MaterialApp(
      navigatorKey: nav,
      home: const ColoredBox(key: _music, color: Colors.blue),
    ),
  );
  final page = MobilePlayerRoute(
    reduced: reduced,
    pageBuilder: (_, _, _) =>
        const ColoredBox(key: _player, color: Colors.black),
  );
  nav.currentState!.push<void>(page);
  await t.pumpAndSettle();
  expect(page.overlayEntries.first.opaque, isTrue);
  return page;
}

void main() {
  double y(WidgetTester t) => t.getTopLeft(find.byKey(_player)).dy;

  testWidgets(
    'lyric scrolling chooses one owner per drag and cancels cleanly',
    (t) async {
      var moved = 0.0;
      var ended = 0;
      var cancelled = 0;
      final controller = LyricsScrollController(
        () => (
          update: (details) => moved += details.delta.dy,
          end: (_) => ended++,
          cancel: () => cancelled++,
        ),
      );
      addTearDown(controller.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: ListView.builder(
            controller: controller,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            itemExtent: 48,
            itemCount: 100,
            itemBuilder: (_, i) => Text('Line $i'),
          ),
        ),
      );
      final list = find.byType(ListView);
      await t.drag(list, const Offset(0, 160));
      await t.pumpAndSettle();
      expect(controller.offset, 0);
      expect(moved, greaterThan(80));
      expect(ended, 1);
      expect(cancelled, 0);
      moved = 0;
      await t.drag(list, const Offset(0, -180));
      await t.pumpAndSettle();
      expect(controller.offset, greaterThan(60));
      controller.jumpTo(90);
      await t.drag(list, const Offset(0, 240));
      await t.pumpAndSettle();
      expect(controller.offset, closeTo(0, .1));
      expect(moved, 0);
      expect(ended, 1);
      final finger = await t.startGesture(t.getCenter(list));
      await finger.moveBy(const Offset(0, 30));
      await finger.moveBy(const Offset(0, 110));
      await t.pump();
      expect(moved, greaterThan(0));
      // An external seek can take over a scroll before pointer up.
      controller.jumpTo(0);
      await finger.cancel();
      await t.pumpAndSettle();
      expect(cancelled, 1);
      expect(ended, 1);
      expect(controller.position.isScrollingNotifier.value, isFalse);
    },
  );

  for (final speed in [0.0, 1.2, 10.0]) {
    testWidgets(
      'player release follows the finger, then settles at speed $speed',
      (t) async {
        final page = await _open(t);
        final height = t.getSize(find.byKey(_player)).height;
        page.pullBy(135, height);
        await t.pump();
        page.release(speed);
        page.navigator!.pop();
        await t.pump();
        expect(y(t), closeTo(135, .01));
        await t.pump(const Duration(milliseconds: 16));
        expect(y(t), inInclusiveRange(135, height));
        final early = y(t);
        await t.pump(const Duration(milliseconds: 144));
        expect(y(t), greaterThan(early));
        await t.pump(const Duration(milliseconds: 128));
        await t.pump();
        expect(find.byKey(_player), findsNothing);
        expect(find.byKey(_music), findsOneWidget);
      },
    );
  }

  testWidgets('drag reveals stationary library and cancel restores occlusion', (
    t,
  ) async {
    final page = await _open(t);
    final height = t.getSize(find.byKey(_player)).height;
    page.pullBy(86, height);
    await t.pump();
    expect(page.overlayEntries.first.opaque, isFalse);
    expect(t.getTopLeft(find.byKey(_music)), Offset.zero);
    expect(y(t), closeTo(86, .01));
    page.cancelPull();
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    final mid = y(t);
    expect(mid, inExclusiveRange(0, 86));
    page.pullBy(24, height);
    await t.pump();
    expect(y(t), closeTo(mid + 24, .01));
    page.cancelPull(velocity: .2);
    await t.pumpAndSettle();
    expect(page.isCurrent, isTrue);
    expect(page.overlayEntries.first.opaque, isTrue);
    expect(y(t), 0);
  });

  testWidgets('ordinary player back exits right without vertical drift', (
    t,
  ) async {
    final page = await _open(t);
    page.navigator!.pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 72));
    expect(t.getTopLeft(find.byKey(_player)).dx, greaterThan(0));
    expect(y(t), 0);
    await t.pumpAndSettle();
    expect(find.byKey(_music), findsOneWidget);
  });

  testWidgets('player dismiss continues from the actual release point', (
    t,
  ) async {
    final page = await _open(t);
    final height = t.getSize(find.byKey(_player)).height;
    page.pullBy(193, height);
    await t.pump();
    expect(y(t), closeTo(193, .01));
    page.navigator!.pop();
    await t.pump();
    expect(y(t), closeTo(193, .01));
    await t.pump(const Duration(milliseconds: 28));
    expect(y(t), inExclusiveRange(193, height));
    await t.pumpAndSettle();
    expect(find.byKey(_player), findsNothing);
    expect(find.byKey(_music), findsOneWidget);
  });

  testWidgets('a pull beyond the viewport still pops exactly one route', (
    t,
  ) async {
    final page = await _open(t);
    final height = t.getSize(find.byKey(_player)).height;
    expect(page.pullBy(2 * height, height), height);
    await t.pump();
    expect(page.isCurrent, isTrue);
    page.navigator!.pop();
    await t.pumpAndSettle();
    expect(find.byKey(_player), findsNothing);
    expect(find.byKey(_music), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('reduced motion avoids preview displacement', (t) async {
    final page = await _open(t, reduced: true);
    page.pullBy(193, 600);
    await t.pump();
    expect(y(t), 0);
    expect(page.overlayEntries.first.opaque, isTrue);
    page.navigator!.pop();
    await t.pumpAndSettle();
    expect(find.byKey(_music), findsOneWidget);
  });
}
