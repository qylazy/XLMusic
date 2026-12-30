import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'neon_motion.dart';
import 'neon_tokens.dart';

/// The route owns the entire vertical displacement. Moving a widget inside an
/// opaque Scaffold would reveal only its canvas, while a permanently transparent
/// route would keep the library painting for the whole listening session.
class MobilePlayerRoute extends PageRouteBuilder<void> {
  MobilePlayerRoute({required this.reduced, required super.pageBuilder})
    : super(
        settings: const RouteSettings(name: '/player'),
        transitionDuration: reduced ? _fade : NeonMotion.sheet,
        reverseTransitionDuration: reduced ? _fade : NeonMotion.control,
      );

  final bool reduced;
  static const _fade = Duration(milliseconds: 120);
  bool _pulled = false;
  double? _exitStart;
  double _visibleOnExit = 1;
  Curve _exitCurve = NeonMotion.easeOut;
  double? _releaseSpeed;

  // The page underneath should stay exactly where the user left it.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  double _visible(double value) {
    final start = _exitStart;
    if (start == null) {
      return _pulled ? value : NeonMotion.sheetCurve.transform(value);
    }
    if (start == 0) return 0;
    final elapsed = (1 - value / start).clamp(0.0, 1.0);
    return _visibleOnExit * (1 - _exitCurve.transform(elapsed));
  }

  /// Linear distance under the finger, including when a second drag catches
  /// the spring mid-flight. TransitionRoute reveals the underlying overlay as
  /// soon as its controller leaves the completed state.
  double pullBy(double dy, double height) {
    final driver = controller;
    if (driver == null || !isCurrent || _exitStart != null || height <= 0) {
      return 0;
    }
    final distance = ((1 - _visible(driver.value)) * height + dy).clamp(
      0.0,
      height,
    );
    if (reduced) return 0;
    _pulled = true;
    driver.value = 1 - distance / height;
    return distance;
  }

  void cancelPull({double velocity = 0}) {
    _releaseSpeed = null;
    final driver = controller;
    if (!_pulled || driver == null || _exitStart != null) return;
    if (driver.value == 1 || reduced) {
      driver.value = 1;
      return;
    }
    unawaited(
      driver.animateWith(
        ScrollSpringSimulation(
          NeonMotion.sheetSpring,
          driver.value,
          1,
          -velocity,
        ),
      ),
    );
  }

  /// Downward finger speed in viewports per second.
  void release(double speed) {
    _releaseSpeed = speed.clamp(0.0, double.infinity);
  }

  @override
  bool didPop(void result) {
    final driver = controller!;
    final value = driver.value;
    _visibleOnExit = _visible(value);
    _exitStart = value;
    final speed = _releaseSpeed;
    if (speed != null && _pulled && value > 0.01 && !reduced) {
      // AnimationController.reverse scales time by the fraction left. Keep
      // the real settling time bounded, and match the incoming derivative
      // with a monotone cubic that comes to rest at the bottom edge.
      final seconds = (.28 - .05 * speed / value).clamp(.18, .28);
      driver.reverseDuration = Duration(
        microseconds: (seconds * Duration.microsecondsPerSecond / value)
            .round(),
      );
      final slope = (speed * seconds / value).clamp(0.0, 3.0);
      _exitCurve = Cubic(1 / 3, slope / 3, 2 / 3, 1);
    }
    final accepted = super.didPop(result);
    if (!accepted) {
      _exitStart = null;
      _exitCurve = NeonMotion.easeOut;
      driver.reverseDuration = reverseTransitionDuration;
    }
    return accepted;
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduced || NeonMotion.reduced(context)) {
      return FadeTransition(opacity: animation, child: child);
    }
    final t = context.neon;
    final shift = 1 - _visible(animation.value);
    // A back action exits right. An interrupted entrance or a pull-down
    // continues on its original axis so the player never jumps on release.
    final exitRight = _exitStart == 1 && _releaseSpeed == null;
    final progress = exitRight ? 0.0 : (shift / .22).clamp(0.0, 1.0);
    final radius = BorderRadius.vertical(
      top: Radius.circular(progress * NeonRadius.sheet),
    );
    final darkEdge = t.isDark && progress > 0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: shift == 0
            ? null
            : Colors.black.withValues(
                alpha: (t.isDark ? .52 : .26) * (1 - shift),
              ),
      ),
      child: FractionalTranslation(
        translation: exitRight ? Offset(shift, 0) : Offset(0, shift),
        child: Transform.scale(
          alignment: Alignment.topCenter,
          scale: 1 - progress * .025,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: darkEdge
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: .18 * progress),
                        blurRadius: 8,
                        offset: const Offset(0, -2),
                      ),
                    ]
                  : null,
            ),
            child: ClipRRect(
              clipBehavior: progress == 0 ? Clip.none : Clip.antiAlias,
              borderRadius: radius,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: darkEdge
                      ? Border.all(
                          width: .8,
                          color: t.chromeHairline.withValues(
                            alpha: t.chromeHairline.a * progress,
                          ),
                        )
                      : null,
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
