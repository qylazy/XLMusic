import 'dart:ui' show FlutterView, FramePhase, FrameTiming;

import 'package:flutter/widgets.dart';

/// Detect sustained pressure on the raster thread, not slow Dart work or a
/// single shader/upload spike. Counters are local to this app instance.
class MobileRasterBudget {
  int _lastFrameUs = -1;
  int _frames = 0;
  int _late = 0;
  int _overloadedWindows = 0;
  double _rate = 0;

  bool record(int vsyncUs, int rasterUs, double refreshRate) {
    if (!refreshRate.isFinite || refreshRate <= 0) return false;
    if (_rate != refreshRate ||
        vsyncUs - _lastFrameUs > 1000000 ||
        vsyncUs < _lastFrameUs) {
      _rate = refreshRate;
      _frames = _late = _overloadedWindows = 0;
    }
    _lastFrameUs = vsyncUs;
    if (rasterUs * refreshRate > 1000000) _late++;
    if (++_frames < 60) return false;
    _overloadedWindows = _late >= 12 ? _overloadedWindows + 1 : 0;
    _frames = _late = 0;
    return _overloadedWindows >= 2;
  }
}

/// Prefer the normal frosted surfaces. On consistently slow hardware use the
/// same solid backgrounds as reduced motion while keeping gestures, physics,
/// and transitions intact. Latch until restart to avoid oscillation.
class MobileRenderBudget extends StatefulWidget {
  const MobileRenderBudget({required this.child, super.key});

  final Widget child;

  static bool allowsBlur(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ChromeBudget>()?.blur ?? true;

  @override
  State<MobileRenderBudget> createState() => _MobileRenderBudgetState();
}

class _MobileRenderBudgetState extends State<MobileRenderBudget> {
  final _budget = MobileRasterBudget();
  late FlutterView _view;
  bool _blur = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addTimingsCallback(_measure);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context);
  }

  void _measure(List<FrameTiming> timings) {
    if (!mounted || !_blur) return;
    final rate = _view.display.refreshRate;
    for (final frame in timings) {
      if (_budget.record(
        frame.timestampInMicroseconds(FramePhase.vsyncStart),
        frame.rasterDuration.inMicroseconds,
        rate,
      )) {
        WidgetsBinding.instance.removeTimingsCallback(_measure);
        setState(() => _blur = false);
        return;
      }
    }
  }

  @override
  void dispose() {
    if (_blur) WidgetsBinding.instance.removeTimingsCallback(_measure);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ChromeBudget(blur: _blur, child: widget.child);
}

class _ChromeBudget extends InheritedWidget {
  const _ChromeBudget({required this.blur, required super.child});
  final bool blur;

  @override
  bool updateShouldNotify(_ChromeBudget oldWidget) => blur != oldWidget.blur;
}
