import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'neon_tokens.dart';
import 'render_budget.dart';

/// Physics-inspired durations, curves, and spring presets for XLMusic Android.
///
/// Every transition checks [reduced] so users with system Reduced Motion enabled
/// get instant or subtle fade-only feedback with zero spatial displacement.
abstract final class NeonMotion {
  static const Duration tap = Duration(milliseconds: 110);
  static const Duration quick = Duration(milliseconds: 160);
  static const Duration release = Duration(milliseconds: 220);
  static const Duration control = Duration(milliseconds: 240);
  static const Duration page = Duration(milliseconds: 280);
  static const Duration sheet = Duration(milliseconds: 360);
  static const Duration artwork = Duration(milliseconds: 420);
  static const Duration ambient = Duration(milliseconds: 550);

  static const Curve tapCurve = Cubic(0.20, 0.0, 0.0, 1.0);
  static const Curve easeOut = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Curve emphasized = Cubic(0.20, 1.0, 0.32, 1.0);
  static const Curve springOut = Cubic(0.22, 1.12, 0.34, 1.0);
  static const Curve springSoft = Cubic(0.24, 1.06, 0.36, 1.0);
  static const Curve sheetCurve = Cubic(0.26, 0.88, 0.22, 1.0);

  static const SpringDescription snappySpring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 32.0,
  );

  static const SpringDescription sheetSpring = SpringDescription(
    mass: 1.0,
    stiffness: 340.0,
    damping: 32.0,
  );

  static const SpringDescription artworkSpring = SpringDescription(
    mass: 1.0,
    stiffness: 260.0,
    damping: 24.0,
  );

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  static Duration resolve(
    BuildContext context,
    Duration base, {
    Duration reducedDuration = Duration.zero,
  }) => reduced(context) ? reducedDuration : base;
}

/// Tactile feedback levels aligned with Android and iOS interaction conventions.
enum NeonHapticKind { none, selection, light, medium }

/// Fires lightweight platform haptics without throwing on unsupported devices.
abstract final class NeonHaptics {
  static void trigger(NeonHapticKind kind) {
    switch (kind) {
      case NeonHapticKind.none:
        return;
      case NeonHapticKind.selection:
        unawaited(HapticFeedback.selectionClick());
      case NeonHapticKind.light:
        unawaited(HapticFeedback.lightImpact());
      case NeonHapticKind.medium:
        unawaited(HapticFeedback.mediumImpact());
    }
  }
}

/// Touch-first spring press surface with crisp tactile scale, subtle highlight,
/// optional haptics, and accessible tap/long-press semantics.
class NeonPress extends StatefulWidget {
  const NeonPress({
    required this.child,
    super.key,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.pressedOpacity = 0.92,
    this.borderRadius = NeonRadius.control,
    this.haptic = NeonHapticKind.none,
    this.enabled = true,
    this.semanticsLabel,
    this.selected,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final double pressedOpacity;
  final BorderRadius borderRadius;
  final NeonHapticKind haptic;
  final bool enabled;
  final String? semanticsLabel;
  final bool? selected;

  @override
  State<NeonPress> createState() => _NeonPressState();
}

class _NeonPressState extends State<NeonPress> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  void didUpdateWidget(NeonPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pressed) _pressed = false;
  }

  @override
  Widget build(BuildContext context) {
    final interactive =
        widget.enabled && (widget.onTap != null || widget.onLongPress != null);
    final reduced = NeonMotion.reduced(context);
    final scale = !interactive || reduced || !_pressed
        ? 1.0
        : widget.pressedScale;
    final opacity = !interactive || !_pressed ? 1.0 : widget.pressedOpacity;

    Widget content = AnimatedScale(
      scale: scale,
      duration: NeonMotion.resolve(
        context,
        _pressed ? NeonMotion.tap : NeonMotion.release,
      ),
      curve: _pressed ? NeonMotion.tapCurve : NeonMotion.springSoft,
      child: AnimatedOpacity(
        opacity: opacity,
        duration: NeonMotion.resolve(
          context,
          _pressed ? NeonMotion.tap : NeonMotion.quick,
          reducedDuration: const Duration(milliseconds: 60),
        ),
        child: widget.child,
      ),
    );

    if (interactive) {
      content = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap == null
            ? null
            : () {
                NeonHaptics.trigger(widget.haptic);
                widget.onTap!();
              },
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _setPressed(false);
                NeonHaptics.trigger(NeonHapticKind.medium);
                widget.onLongPress!();
              },
        child: content,
      );
    }

    if (widget.semanticsLabel != null || widget.selected != null) {
      return Semantics(
        button: interactive,
        enabled: widget.enabled,
        selected: widget.selected,
        label: widget.semanticsLabel,
        child: content,
      );
    }
    return content;
  }
}

/// Interruptible tab and view transition that immediately disables hit-testing,
/// focus, and semantics on outgoing views while keeping a smooth depth glide.
class NeonFadeSlide extends StatelessWidget {
  const NeonFadeSlide({
    required this.child,
    super.key,
    this.duration = NeonMotion.page,
    this.slideOffset = 8,
  });

  final Widget child;
  final Duration duration;
  final double slideOffset;

  @override
  Widget build(BuildContext context) {
    final instant = NeonMotion.reduced(context) || duration == Duration.zero;
    return AnimatedSwitcher(
      duration: instant ? Duration.zero : duration,
      reverseDuration: instant ? Duration.zero : NeonMotion.quick,
      switchInCurve: NeonMotion.emphasized,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [
          if (!instant && previousChildren.isNotEmpty)
            _wrapPane(previousChildren.last, outgoing: true),
          if (currentChild != null) _wrapPane(currentChild, outgoing: false),
        ],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, content) {
            final remaining = 1.0 - animation.value;
            return Transform.translate(
              offset: Offset(0, slideOffset * remaining),
              child: content,
            );
          },
        ),
      ),
      child: child,
    );
  }

  static Widget _wrapPane(Widget child, {required bool outgoing}) =>
      IgnorePointer(
        key: child.key,
        ignoring: outgoing,
        child: ExcludeFocus(
          excluding: outgoing,
          child: ExcludeSemantics(excluding: outgoing, child: child),
        ),
      );
}

/// In-pane details use the same rightward exit as Navigator routes.
/// Keep the list underneath while the detail is leaving.
class NeonDetailSwitch extends StatelessWidget {
  const NeonDetailSwitch({
    super.key,
    required this.detail,
    required this.child,
  });

  final bool detail;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = NeonMotion.resolve(context, NeonMotion.page);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: NeonMotion.emphasized,
        switchOutCurve: NeonMotion.emphasized.flipped,
        transitionBuilder: (child, animation) {
          if (child.key == const ValueKey(false)) return child;
          return SlideTransition(
            position: Tween(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          );
        },
        layoutBuilder: (current, previous) {
          final outgoing = previous.isEmpty || duration == Duration.zero
              ? null
              : NeonFadeSlide._wrapPane(previous.last, outgoing: true);
          return Stack(
            fit: StackFit.expand,
            children: [
              if (detail && outgoing != null) outgoing,
              if (current != null)
                NeonFadeSlide._wrapPane(current, outgoing: false),
              if (!detail && outgoing != null) outgoing,
            ],
          );
        },
        child: ColoredBox(
          key: ValueKey(detail),
          color: context.neon.canvas,
          child: child,
        ),
      ),
    );
  }
}

/// Leading-group entrance reveal capped to the first 6 items so scrolled rows
/// in large libraries never wait on delayed entrance animations.
class NeonStagger extends StatelessWidget {
  const NeonStagger({
    required this.child,
    super.key,
    this.index = 0,
    this.offsetY = 10,
    this.duration = NeonMotion.page,
  });

  final Widget child;
  final int index;
  final double offsetY;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    if (index >= 6 ||
        duration == Duration.zero ||
        NeonMotion.reduced(context)) {
      return child;
    }
    final delayMs = math.max(0, index) * 20;
    final total = Duration(milliseconds: duration.inMilliseconds + delayMs);
    final start = delayMs / total.inMilliseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      builder: (context, raw, content) {
        final local = start >= 1
            ? 1.0
            : ((raw - start) / (1.0 - start)).clamp(0.0, 1.0);
        final eased = NeonMotion.emphasized.transform(local);
        return Opacity(
          opacity: eased.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, offsetY * (1.0 - eased)),
            child: content,
          ),
        );
      },
      child: child,
    );
  }
}

/// 120Hz-safe dual-bloom ambient backdrop driven purely by radial gradients
/// (zero blur shaders) that smoothly cross-fades when switching tracks.
class NeonAmbientBackdrop extends StatelessWidget {
  const NeonAmbientBackdrop({
    required this.primary,
    super.key,
    this.secondary,
    this.intensity,
    this.primaryAlignment = const Alignment(-0.45, -0.85),
    this.secondaryAlignment = const Alignment(0.65, 0.72),
  });

  final Color primary;
  final Color? secondary;
  final double? intensity;
  final Alignment primaryAlignment;
  final Alignment secondaryAlignment;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final second = secondary ?? t.accentSecondary;
    final alpha = intensity ?? (t.isDark ? 0.22 : 0.11);
    final duration = NeonMotion.resolve(
      context,
      NeonMotion.ambient,
      reducedDuration: const Duration(milliseconds: 120),
    );
    return RepaintBoundary(
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: primaryAlignment,
                  radius: 1.25,
                  colors: [
                    primary.withValues(alpha: alpha),
                    second.withValues(alpha: alpha * .35),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.48, 1.0],
                ),
              ),
            ),
            AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: secondaryAlignment,
                  radius: 1.15,
                  colors: [
                    second.withValues(alpha: alpha * .62),
                    primary.withValues(alpha: alpha * .16),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.44, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Adaptive frosted glass container used for the floating dock, mini player,
/// and pinned headers. Automatically degrades cleanly to an opaque high-contrast
/// chrome surface when Reduced Motion is active or [blur] is false.
class NeonFrostedSurface extends StatelessWidget {
  const NeonFrostedSurface({
    required this.child,
    super.key,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(NeonRadius.dock),
    ),
    this.padding,
    this.blurSigma = 22,
    this.blur = true,
    this.color,
    this.borderColor,
    this.shadows,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final bool blur;
  final Color? color;
  final Color? borderColor;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    // Once the collapsing header is opaque there is no backdrop to sample.
    final useBlur =
        blur &&
        MobileRenderBudget.allowsBlur(context) &&
        !NeonMotion.reduced(context) &&
        blurSigma > 0 &&
        (color ?? t.chrome).a < 1.0;
    final fill = color ?? (useBlur ? t.chrome : t.chromeSolid);
    final border = borderColor ?? t.chromeHairline;
    final boxShadows =
        shadows ??
        [
          BoxShadow(
            color: t.shadow.withValues(alpha: t.isDark ? .48 : .11),
            blurRadius: 24,
            spreadRadius: -4,
            offset: const Offset(0, 8),
          ),
        ];

    final inner = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
        border: Border.all(color: border, width: 0.75),
      ),
      child: child,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: boxShadows,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: useBlur
            ? BackdropFilter.grouped(
                filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
                child: inner,
              )
            : inner,
      ),
    );
  }
}

/// Signature morphing Play/Pause control that transitions between a crisp circle
/// (paused) and a soft squircle with subtle ambient glow (playing).
class NeonPlayPauseButton extends StatelessWidget {
  const NeonPlayPauseButton({
    required this.playing,
    required this.onPressed,
    super.key,
    this.size = 56,
    this.loading = false,
    this.prominent = true,
    this.accentColor,
    this.tooltip,
  });

  final bool playing;
  final VoidCallback? onPressed;
  final double size;
  final bool loading;
  final bool prominent;
  final Color? accentColor;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final bg = prominent
        ? (accentColor ?? t.accent)
        : (playing ? t.accentSoft : t.surfaceMuted);
    final fg = prominent
        ? (accentColor != null
              ? (accentColor!.computeLuminance() > 0.45
                    ? const Color(0xff101c28)
                    : Colors.white)
              : t.onAccent)
        : (playing ? t.accentInk : t.ink);
    final radius = playing && prominent ? size * 0.34 : size / 2;

    final button = NeonPress(
      onTap: loading ? null : onPressed,
      pressedScale: 0.92,
      haptic: NeonHapticKind.light,
      borderRadius: BorderRadius.circular(radius),
      semanticsLabel: tooltip,
      child: AnimatedContainer(
        duration: NeonMotion.resolve(context, NeonMotion.control),
        curve: NeonMotion.emphasized,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: prominent && playing
              ? [
                  BoxShadow(
                    color: bg.withValues(alpha: t.isDark ? .38 : .32),
                    blurRadius: 18,
                    spreadRadius: -3,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: loading
            ? SizedBox.square(
                dimension: size * 0.38,
                child: reduced
                    ? Icon(
                        Icons.hourglass_top_rounded,
                        color: fg,
                        size: size * 0.4,
                      )
                    : CircularProgressIndicator(strokeWidth: 2.3, color: fg),
              )
            : TweenAnimationBuilder<double>(
                tween: Tween<double>(end: playing ? 1.0 : 0.0),
                duration: NeonMotion.resolve(context, NeonMotion.control),
                curve: NeonMotion.easeOut,
                builder: (context, progress, _) => AnimatedIcon(
                  icon: AnimatedIcons.play_pause,
                  progress: AlwaysStoppedAnimation(progress),
                  color: fg,
                  size: size * 0.48,
                ),
              ),
      ),
    );

    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// 3-bar acoustic equalizer synced to playback [position] without infinite
/// animation tickers. Rests cleanly when paused or in Reduced Motion.
class NeonEqBars extends StatelessWidget {
  const NeonEqBars({
    required this.playing,
    super.key,
    this.position,
    this.color,
    this.size = 16,
  });

  final bool playing;
  final ValueListenable<Duration>? position;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final barColor = color ?? t.accent;
    final barWidth = (size * 0.21).clamp(2.0, 3.4);

    Widget buildBars(Duration time) {
      final sec = time.inMilliseconds / 1000.0;
      final heights = !playing
          ? const [0.28, 0.28, 0.28]
          : reduced
          ? const [0.58, 0.92, 0.68]
          : [
              0.38 + 0.50 * (0.5 + 0.5 * math.sin(sec * 5.4 + 0.3)),
              0.52 + 0.44 * (0.5 + 0.5 * math.sin(sec * 6.9 + 2.0)),
              0.34 + 0.54 * (0.5 + 0.5 * math.sin(sec * 5.8 + 4.1)),
            ];
      return SizedBox.square(
        dimension: size,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final h in heights)
              TweenAnimationBuilder<double>(
                duration: NeonMotion.resolve(
                  context,
                  playing ? NeonMotion.quick : NeonMotion.tap,
                ),
                curve: NeonMotion.easeOut,
                tween: Tween<double>(end: h),
                builder: (context, scale, child) => Transform.scale(
                  scaleY: scale,
                  alignment: Alignment.bottomCenter,
                  child: child,
                ),
                child: SizedBox(
                  width: barWidth,
                  height: size,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: playing
                          ? barColor
                          : barColor.withValues(alpha: .55),
                      borderRadius: BorderRadius.circular(barWidth),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final clock = position;
    if (!playing || reduced || clock == null) {
      return ExcludeSemantics(child: buildBars(Duration.zero));
    }
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: ValueListenableBuilder<Duration>(
          valueListenable: clock,
          builder: (context, time, _) => buildBars(time),
        ),
      ),
    );
  }
}

/// Expand settings, progress panels and the player dock. An AnimatedSize with
/// a zero duration can invalidate itself synchronously during layout. Bypass
/// the render object entirely when the user disables animation.
class NeonAnimatedSize extends StatelessWidget {
  const NeonAnimatedSize({
    required this.child,
    this.alignment = Alignment.topCenter,
    super.key,
  });

  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => NeonMotion.reduced(context)
      ? child
      : AnimatedSize(
          duration: NeonMotion.control,
          curve: NeonMotion.emphasized,
          alignment: alignment,
          child: child,
        );
}

/// iOS-like parallax horizontal page transition for Android push/pop routes.
///
/// Incoming pages glide smoothly from the trailing edge with a subtle edge
/// shadow while the underlying page shifts `-24%` horizontally for physical
/// depth. Honors Reduced Motion with an instant cut.
class NeonPageTransitionsBuilder extends PageTransitionsBuilder {
  const NeonPageTransitionsBuilder();

  @override
  Duration get transitionDuration => NeonMotion.page;

  @override
  Duration get reverseTransitionDuration => NeonMotion.page;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _NeonPageSlide(
    key: ObjectKey(route),
    route: route,
    animation: animation,
    secondary: secondaryAnimation,
    child: child,
  );
}

class _NeonPageSlide extends StatefulWidget {
  const _NeonPageSlide({
    required super.key,
    required this.route,
    required this.animation,
    required this.secondary,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final Animation<double> animation;
  final Animation<double> secondary;
  final Widget child;

  @override
  State<_NeonPageSlide> createState() => _NeonPageSlideState();
}

class _NeonPageSlideState extends State<_NeonPageSlide>
    with WidgetsBindingObserver {
  late CurvedAnimation _primary;
  late CurvedAnimation _secondary;
  NavigatorState? _gesture;
  bool _reduced = false;

  CurvedAnimation _curve(Animation<double> parent) => CurvedAnimation(
    parent: parent,
    curve: NeonMotion.emphasized,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void initState() {
    super.initState();
    _primary = _curve(widget.animation);
    _secondary = _curve(widget.secondary);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(_NeonPageSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The route can rebuild for every change to the surrounding navigator.
    // CurvedAnimation installs a status listener even when nobody is ticking.
    if (!identical(widget.animation, oldWidget.animation)) {
      _primary.dispose();
      _primary = _curve(widget.animation);
    }
    if (!identical(widget.secondary, oldWidget.secondary)) {
      _secondary.dispose();
      _secondary = _curve(widget.secondary);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final owner = _gesture;
    if (owner != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (owner.mounted) owner.didStopUserGesture();
      });
    }
    _primary.dispose();
    _secondary.dispose();
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final route = widget.route;
    if (defaultTargetPlatform != TargetPlatform.android ||
        _reduced ||
        backEvent.isButtonEvent ||
        !route.isCurrent ||
        route.popGestureInProgress ||
        !route.popGestureEnabled) {
      return false;
    }
    final navigator = route.navigator!;
    _gesture = navigator;
    route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (_gesture == null) return;
    widget.route.handleUpdateBackGestureProgress(
      progress: 1 - backEvent.progress,
    );
  }

  @override
  void handleCancelBackGesture() {
    if (_gesture == null) return;
    _gesture = null;
    widget.route.handleCancelBackGesture();
  }

  @override
  void handleCommitBackGesture() {
    final owner = _gesture;
    if (owner == null) return;
    final route = widget.route;
    if (!route.isCurrent ||
        route.willHandlePopInternally ||
        route.popDisposition != RoutePopDisposition.pop) {
      handleCancelBackGesture();
      return;
    }
    // The platform's default Material commit restarts its animation at 1.
    // Continue the two parallax layers from the actual release position.
    _gesture = null;
    final animation = route.animation!;
    owner.pop();
    if (!animation.isAnimating) {
      owner.didStopUserGesture();
      return;
    }
    void finish(AnimationStatus status) {
      animation.removeStatusListener(finish);
      if (owner.mounted) owner.didStopUserGesture();
    }

    animation.addStatusListener(finish);
  }

  @override
  Widget build(BuildContext context) {
    _reduced = NeonMotion.reduced(context);
    if (_reduced) return widget.child;
    // Android always dismisses to the right, regardless of the gesture edge.
    final direction =
        defaultTargetPlatform != TargetPlatform.android &&
            Directionality.of(context) == TextDirection.rtl
        ? -1.0
        : 1.0;
    final navigator = widget.route.navigator;
    final tracking = navigator?.userGestureInProgressNotifier;
    return AnimatedBuilder(
      animation: Listenable.merge([_primary, _secondary, tracking]),
      child: widget.child,
      builder: (context, content) {
        final linear = tracking?.value ?? false;
        final enter = linear ? widget.animation.value : _primary.value;
        final exit = linear ? widget.secondary.value : _secondary.value;
        return FractionalTranslation(
          translation: Offset(direction * (1 - enter - 0.24 * exit), 0),
          child: DecoratedBox(
            decoration: enter == 1 || enter == 0
                ? const BoxDecoration()
                : BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: .16 * enter),
                        blurRadius: 24,
                        offset: Offset(-4 * direction, 0),
                      ),
                    ],
                  ),
            child: content,
          ),
        );
      },
    );
  }
}

/// Interactive vertical pull-to-dismiss wrapper designed for the full-screen
/// Now Playing stage. Tracks finger position smoothly with rounded corners as
/// the user pulls down, firing [onDismiss] on threshold or downward flick.
class NeonDragToDismiss extends StatefulWidget {
  const NeonDragToDismiss({
    required this.child,
    required this.onDismiss,
    super.key,
    this.enabled = true,
    this.dismissThreshold = 128,
  });

  final Widget child;
  final VoidCallback onDismiss;
  final bool enabled;
  final double dismissThreshold;

  @override
  State<NeonDragToDismiss> createState() => _NeonDragToDismissState();
}

class _NeonDragToDismissState extends State<NeonDragToDismiss> {
  double _dragY = 0;
  bool _crossed = false;

  void _onUpdate(DragUpdateDetails details) {
    final next = math.max(0.0, _dragY + details.delta.dy);
    final crossed = next >= widget.dismissThreshold;
    if (crossed && !_crossed) {
      NeonHaptics.trigger(NeonHapticKind.selection);
    }
    _crossed = crossed;
    setState(() => _dragY = next);
  }

  void _onEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragY >= widget.dismissThreshold || velocity > 680) {
      if (!_crossed) NeonHaptics.trigger(NeonHapticKind.light);
      widget.onDismiss();
      return;
    }
    setState(() {
      _dragY = 0;
      _crossed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduced = NeonMotion.reduced(context);
    final progress = (_dragY / 260).clamp(0.0, 1.0);
    final radius = reduced ? 0.0 : progress * 28.0;
    final scale = reduced ? 1.0 : 1.0 - progress * 0.045;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: widget.enabled ? _onUpdate : null,
      onVerticalDragEnd: widget.enabled ? _onEnd : null,
      onVerticalDragCancel: () => setState(() {
        _dragY = 0;
        _crossed = false;
      }),
      child: AnimatedContainer(
        duration: _dragY == 0
            ? NeonMotion.resolve(context, NeonMotion.release)
            : Duration.zero,
        curve: NeonMotion.springSoft,
        transform: Matrix4.translationValues(0, reduced ? 0 : _dragY, 0),
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.topCenter,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
