import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/mobile/neon.dart';

class _ListenerCounter extends AnimationController {
  _ListenerCounter(TickerProvider vsync) : super(vsync: vsync, value: 1);

  int statuses = 0;

  @override
  void addStatusListener(AnimationStatusListener listener) {
    super.addStatusListener(listener);
    statuses++;
  }

  @override
  void removeStatusListener(AnimationStatusListener listener) {
    statuses--;
    super.removeStatusListener(listener);
  }
}

Future<void> _back(
  WidgetTester t,
  String method, [
  double? amount,
  int edge = 0,
]) async {
  final data = const StandardMethodCodec().encodeMethodCall(
    MethodCall(
      method,
      amount == null
          ? null
          : {
              'touchOffset': <double>[
                edge == 0 ? 5 + 800 * amount : 795 - 800 * amount,
                300,
              ],
              'progress': amount,
              'swipeEdge': edge,
            },
    ),
  );
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    data,
    (_) {},
  );
  await t.pump();
}

const _bottom = ValueKey('library');
const _top = ValueKey('settings');

Future<NavigatorState> _open(
  WidgetTester t, {
  bool canPop = true,
  bool reduced = false,
}) async {
  final navigator = GlobalKey<NavigatorState>();
  await t.pumpWidget(
    MaterialApp(
      theme: neonMobileTheme(Brightness.light),
      navigatorKey: navigator,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: child!,
      ),
      home: const Scaffold(key: _bottom),
    ),
  );
  navigator.currentState!.push<void>(
    MaterialPageRoute<void>(
      builder: (_) => PopScope(
        canPop: canPop,
        child: const Scaffold(key: _top),
      ),
    ),
  );
  await t.pumpAndSettle();
  return navigator.currentState!;
}

void main() {
  testWidgets(
    'rebuilt routes release animation listeners on swap and dispose',
    (t) async {
      final route = MaterialPageRoute<void>(builder: (_) => const SizedBox());
      addTearDown(route.dispose);
      final primary = _ListenerCounter(t);
      final secondary = _ListenerCounter(t);
      final next = _ListenerCounter(t);
      for (final controller in [primary, secondary, next]) {
        addTearDown(controller.dispose);
      }
      Future<void> build(Animation<double> incoming) => t.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) =>
                  const NeonPageTransitionsBuilder().buildTransitions(
                    route,
                    context,
                    incoming,
                    secondary,
                    const SizedBox(),
                  ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        await build(primary);
        expect(primary.statuses, 1);
        expect(secondary.statuses, 1);
      }
      await build(next);
      expect(primary.statuses, 0);
      expect(next.statuses, 1);
      await t.pumpWidget(const SizedBox());
      expect(secondary.statuses, 0);
      expect(next.statuses, 0);
    },
  );

  for (final edge in [0, 1]) {
    testWidgets(
      'Android predictive back slides right from edge $edge and returns on cancel',
      (t) async {
        final navigator = await _open(t);
        final top = find.byKey(_top);
        final bottom = find.byKey(_bottom);
        final width = t.getSize(top).width;
        await _back(t, 'startBackGesture', 0, edge);
        await _back(t, 'updateBackGestureProgress', .35, edge);
        await t.pump();
        expect(navigator.userGestureInProgress, isTrue);
        expect(t.getTopLeft(top).dx, closeTo(.35 * width, .01));
        expect(t.getTopLeft(bottom).dx, closeTo(-.65 * .24 * width, .01));
        await _back(t, 'cancelBackGesture');
        await t.pumpAndSettle();
        expect(navigator.userGestureInProgress, isFalse);
        expect(t.getTopLeft(top).dx, 0);
        expect(bottom, findsNothing);
      },
    );
  }
  testWidgets('inline detail slides right over its list on back', (t) async {
    Widget view(bool detail) => MaterialApp(
      theme: neonMobileTheme(Brightness.light),
      home: NeonDetailSwitch(
        detail: detail,
        child: SizedBox.expand(key: detail ? _top : _bottom),
      ),
    );
    await t.pumpWidget(view(false));
    await t.pumpWidget(view(true));
    await t.pumpAndSettle();
    await t.pumpWidget(view(false));
    await t.pump(const Duration(milliseconds: 84));
    expect(t.getTopLeft(find.byKey(_top)).dx, greaterThan(0));
    expect(t.getTopLeft(find.byKey(_bottom)).dx, 0);
    await t.pumpAndSettle();
    expect(find.byKey(_top), findsNothing);
  });

  testWidgets('ordinary pop slides right', (t) async {
    final navigator = await _open(t);
    navigator.pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 84));
    expect(t.getTopLeft(find.byKey(_top)).dx, greaterThan(0));
    await t.pumpAndSettle();
    expect(find.byKey(_top), findsNothing);
  });

  testWidgets(
    'back commit keeps the release distance then pops just one page',
    (t) async {
      final navigator = await _open(t);
      final top = find.byKey(_top);
      final width = t.getSize(top).width;
      await _back(t, 'startBackGesture', 0);
      await _back(t, 'updateBackGestureProgress', .52);
      await _back(t, 'commitBackGesture');
      expect(t.getTopLeft(top).dx, closeTo(.52 * width, .01));
      await t.pump(const Duration(milliseconds: 36));
      expect(t.getTopLeft(top).dx, greaterThan(.52 * width));
      await t.pumpAndSettle();
      expect(navigator.userGestureInProgress, isFalse);
      expect(top, findsNothing);
      expect(t.getTopLeft(find.byKey(_bottom)).dx, 0);
      expect(navigator.canPop(), isFalse);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets(
      reduced
          ? 'reduced motion pops without spatial preview'
          : 'PopScope veto keeps the current page',
      (t) async {
        final navigator = await _open(t, reduced: reduced, canPop: reduced);
        await _back(t, 'startBackGesture', 0);
        await _back(t, 'updateBackGestureProgress', .65);
        expect(navigator.userGestureInProgress, isFalse);
        expect(t.getTopLeft(find.byKey(_top)).dx, 0);
        await _back(t, 'commitBackGesture');
        await t.pumpAndSettle();
        expect(find.byKey(_top), reduced ? findsNothing : findsOneWidget);
      },
    );
  }
}
