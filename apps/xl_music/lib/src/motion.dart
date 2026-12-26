import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'design.dart';

import 'motion_tokens.dart';

export 'motion_tokens.dart';

/// Keeps the front edge moving while its trailing edge catches up.
class SlidingHighlightTween extends Tween<Rect> {
  SlidingHighlightTween(Rect target, {this.axis = Axis.vertical})
    : super(end: target);

  final Axis axis;

  @override
  Rect lerp(double t) {
    final from = begin!;
    final to = end!;
    final rest = Rect.lerp(from, to, Motion.emphasized.transform(t))!;
    final stretchWave = math.sin(math.pi * t);
    if (axis == Axis.horizontal) {
      final distance = to.center.dx - from.center.dx;
      final trail = math.min(13.0, distance.abs() * .15) * stretchWave;
      return Rect.fromLTRB(
        rest.left - (distance > 0 ? trail : 0),
        rest.top,
        rest.right + (distance < 0 ? trail : 0),
        rest.bottom,
      );
    }
    final distance = to.center.dy - from.center.dy;
    final trail = math.min(10.0, distance.abs() * .13) * stretchWave;
    return Rect.fromLTRB(
      rest.left,
      rest.top - (distance > 0 ? trail : 0),
      rest.right,
      rest.bottom + (distance < 0 ? trail : 0),
    );
  }
}

/// A single movable selection shared by compact tabs and search. Only the
/// painted position changes, so hit targets stay fixed during a rapid reversal.
class SlidingIndicator extends StatelessWidget {
  const SlidingIndicator({
    required this.index,
    required this.count,
    required this.width,
    required this.height,
    required this.color,
    required this.markerKey,
    super.key,
  });
  final int index, count;
  final double width, height;
  final Color color;
  final Key markerKey;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final offset = rtl ? count - index - 1 : index;
    final p = context.palette;
    return TweenAnimationBuilder<Rect>(
      tween: SlidingHighlightTween(
        Rect.fromLTWH(width * offset, 0, width, height),
        axis: Axis.horizontal,
      ),
      duration: Motion.duration(context, Motion.page),
      builder: (_, area, child) => Transform.translate(
        offset: Offset(area.left, 0),
        child: Transform.scale(
          scaleX: area.width / width,
          alignment: Alignment.centerLeft,
          child: child,
        ),
      ),
      child: Container(
        key: markerKey,
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: color,
          border: Border.all(
            color: p.accent.withValues(alpha: p.isDark ? .30 : .22),
          ),
          boxShadow: [
            BoxShadow(
              color: p.isDark
                  ? p.accent.withValues(alpha: .10)
                  : p.shadow.withValues(alpha: .11),
              blurRadius: p.isDark ? 10 : 7,
              offset: Offset(0, p.isDark ? 0 : 2),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tactile interactive wrapper with crisp hover feedback and press-down
/// micro-scale physics. Works both as a standalone tappable surface (when
/// [onTap] is provided) and as a non-interfering press wrapper around native
/// buttons such as [FilledButton] or [OutlinedButton] (via [Listener]).
class TactilePress extends StatefulWidget {
  const TactilePress({
    required this.child,
    super.key,
    this.onTap,
    this.pressedScale = 0.97,
    this.hoverScale = 1.02,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.enabled = true,
    this.cursor,
    this.onHoverChanged,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final double hoverScale;
  final BorderRadius borderRadius;
  final bool enabled;
  final MouseCursor? cursor;
  final ValueChanged<bool>? onHoverChanged;

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  void _setFocused(bool value) {
    if (_focused != value) setState(() => _focused = value);
  }

  void _setHover(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
    widget.onHoverChanged?.call(value);
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  void didUpdateWidget(TactilePress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _pressed = false;
      _hovered = false;
      _focused = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ownsTap = widget.onTap != null;
    final active = widget.enabled;
    final reduced = Motion.reduced(context);
    final targetScale = reduced || !active
        ? 1.0
        : _pressed
        ? widget.pressedScale
        : _hovered
        ? widget.hoverScale
        : 1.0;

    final scaled = AnimatedScale(
      scale: targetScale,
      duration: Motion.duration(
        context,
        _pressed
            ? Motion.press
            : _hovered
            ? Motion.fast
            : Motion.release,
      ),
      curve: Motion.easeOut,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: widget.borderRadius,
          border: _focused
              ? Border.all(color: context.palette.accentInk)
              : null,
        ),
        child: widget.child,
      ),
    );

    final interactive = ownsTap
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: active ? (_) => _setPressed(true) : null,
            onTapUp: active ? (_) => _setPressed(false) : null,
            onTapCancel: active ? () => _setPressed(false) : null,
            onTap: active ? widget.onTap : null,
            child: scaled,
          )
        : Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: active ? (_) => _setPressed(true) : null,
            onPointerUp: active ? (_) => _setPressed(false) : null,
            onPointerCancel: active ? (_) => _setPressed(false) : null,
            child: scaled,
          );

    final keyboardAccessible = ownsTap
        ? FocusableActionDetector(
            enabled: active,
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  widget.onTap?.call();
                  return null;
                },
              ),
            },
            onShowFocusHighlight: _setFocused,
            child: interactive,
          )
        : interactive;
    return MouseRegion(
      cursor:
          widget.cursor ??
          (ownsTap
              ? (active ? SystemMouseCursors.click : SystemMouseCursors.basic)
              : MouseCursor.defer),
      onEnter: (event) {
        if (active && event.kind == PointerDeviceKind.mouse) _setHover(true);
      },
      onExit: (_) {
        _setHover(false);
        _setPressed(false);
      },
      child: keyboardAccessible,
    );
  }
}

/// Expressive cross-fade + vertical depth glide for page switching.
class PageFadeSlide extends StatelessWidget {
  const PageFadeSlide({
    required this.child,
    super.key,
    this.duration = Motion.page,
  });

  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final instant = Motion.reduced(context) || duration == Duration.zero;
    return AnimatedSwitcher(
      duration: instant ? Duration.zero : duration,
      reverseDuration: instant ? Duration.zero : Motion.press,
      switchInCurve: Motion.emphasized,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [
          // Outgoing panes must never receive a click, steal the search focus
          // or keep building up beneath the new one on rapid navigation.
          if (!instant && previousChildren.isNotEmpty)
            _pane(previousChildren.last, outgoing: true),
          if (currentChild != null) _pane(currentChild, outgoing: false),
        ],
      ),
      transitionBuilder: _glide,
      child: child,
    );
  }

  static Widget _pane(Widget child, {required bool outgoing}) => IgnorePointer(
    key: child.key,
    ignoring: outgoing,
    child: ExcludeFocus(
      excluding: outgoing,
      child: ExcludeSemantics(excluding: outgoing, child: child),
    ),
  );

  static Widget _glide(Widget child, Animation<double> animation) =>
      FadeTransition(
        opacity: animation,
        child: AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final remaining = 1.0 - animation.value;
            return Transform.translate(
              offset: Offset(0, 14 * remaining),
              child: Transform.scale(
                scale: 1.0 - 0.014 * remaining,
                alignment: Alignment.topCenter,
                child: child,
              ),
            );
          },
        ),
      );
}

/// Reveal just the leading group. A lazy list should never hold newly
/// scrolled-in items invisible while waiting for an entrance delay.
class StaggeredEntrance extends StatelessWidget {
  const StaggeredEntrance({
    required this.child,
    this.index = 0,
    this.offsetY = 14.0,
    this.scaleBegin = 0.985,
    this.duration = Motion.smooth,
    super.key,
  });

  final Widget child;
  final int index;
  final double offsetY;
  final double scaleBegin;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    if (index >= 6 || duration == Duration.zero || Motion.reduced(context)) {
      return child;
    }
    final delayMs = math.max(0, index) * 18;
    final total = Duration(milliseconds: duration.inMilliseconds + delayMs);
    final startFrac = delayMs / total.inMilliseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: total,
      builder: (context, raw, content) {
        final local = startFrac >= 1.0
            ? 1.0
            : ((raw - startFrac) / (1.0 - startFrac)).clamp(0.0, 1.0);
        final t = Motion.emphasized.transform(local);
        final remaining = 1.0 - t;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, offsetY * remaining),
            child: scaleBegin == 1
                ? content
                : Transform.scale(
                    scale: scaleBegin + (1.0 - scaleBegin) * t,
                    alignment: Alignment.topCenter,
                    child: content,
                  ),
          ),
        );
      },
      child: child,
    );
  }
}

/// Zero-blur dual-bloom radial ambient wash that smoothly shifts tint to match
/// the active track's palette. Pure gradient fill — crisp, airy, and 120Hz-safe.
class AmbientAura extends StatelessWidget {
  // Keep the desktop dark canvas black without affecting artwork or dialog accents.
  static bool showPageBackground(BuildContext context) =>
      !context.palette.isDark ||
      (defaultTargetPlatform != TargetPlatform.macOS &&
          defaultTargetPlatform != TargetPlatform.windows);

  const AmbientAura({
    required this.color,
    super.key,
    this.secondaryColor,
    this.alignment = const Alignment(-0.35, -1.18),
    this.secondaryAlignment,
    this.radius = 1.32,
    this.intensity = 0.09,
  });

  final Color color;
  final Color? secondaryColor;
  final Alignment alignment;
  final Alignment? secondaryAlignment;
  final double radius;
  final double intensity;

  @override
  Widget build(BuildContext context) {
    final secondary = secondaryColor ?? context.palette.accentSecondary;
    final bloomAlignment =
        secondaryAlignment ?? Alignment(-alignment.x * .8, -alignment.y * .55);
    return RepaintBoundary(
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedContainer(
              duration: Motion.duration(context, Motion.ambient),
              curve: Motion.easeOut,
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: alignment,
                  radius: radius,
                  colors: [
                    color.withValues(alpha: intensity),
                    secondary.withValues(alpha: intensity * .38),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.50, 1.0],
                ),
              ),
            ),
            AnimatedContainer(
              duration: Motion.duration(context, Motion.ambient),
              curve: Motion.easeOut,
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: bloomAlignment,
                  radius: radius * .92,
                  colors: [
                    secondary.withValues(alpha: intensity * .58),
                    color.withValues(alpha: intensity * .18),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.45, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Refined 3-bar acoustic equalizer glyph.
///
/// Animates smoothly between resting (paused) and active (playing) heights,
/// and modulates gently in real time as [position] advances during playback —
/// achieving lively audio-synced motion with zero infinite animation tickers
/// so `pumpAndSettle()` always settles cleanly.
class LiveEqGlyph extends StatelessWidget {
  const LiveEqGlyph({
    required this.playing,
    required this.position,
    super.key,
    this.color,
    this.size = 16,
  });

  final bool playing;
  final ValueListenable<Duration> position;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    final tone = color ?? context.palette.accent;
    final barWidth = (size * .21).clamp(1.8, 3.4);
    Widget bars(Duration time) {
      final sec = time.inMilliseconds / 1000.0;
      final heights = playing
          ? [
              .42 + .44 * (.5 + .5 * math.sin(sec * 5.2 + .4)),
              .56 + .42 * (.5 + .5 * math.sin(sec * 6.8 + 2.1)),
              .38 + .48 * (.5 + .5 * math.sin(sec * 5.9 + 4)),
            ]
          : const [.26, .26, .26];
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final height in heights)
            TweenAnimationBuilder<double>(
              duration: Motion.duration(
                context,
                playing ? Motion.menu : Motion.release,
              ),
              curve: Motion.easeOut,
              tween: Tween(end: height),
              builder: (context, scale, child) => Transform.scale(
                scaleY: scale,
                alignment: Alignment.bottomCenter,
                child: child,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: playing ? tone : tone.withValues(alpha: .52),
                  borderRadius: BorderRadius.circular(barWidth),
                ),
                child: SizedBox(width: barWidth, height: size),
              ),
            ),
        ],
      );
    }

    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: ValueListenableBuilder<Duration>(
          valueListenable: playing && !reduced ? position : _rest,
          builder: (_, time, _) => bars(time),
        ),
      ),
    );
  }

  // Paused and reduced-motion glyphs do not subscribe to the playback clock.
  static final _rest = ValueNotifier(Duration.zero);
}

/// Empty-library artwork responds only to a hovering pointer.
class AcousticHeroStage extends StatefulWidget {
  const AcousticHeroStage({super.key, this.scale = 1.0});

  final double scale;

  @override
  State<AcousticHeroStage> createState() => _AcousticHeroStageState();
}

class _AcousticHeroStageState extends State<AcousticHeroStage> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final reduced = Motion.reduced(context);
    final active = _hovered && !reduced;
    final w = 252.0 * widget.scale;
    final h = 170.0 * widget.scale;

    return MouseRegion(
      onEnter: (event) {
        if (event.kind == PointerDeviceKind.mouse && !reduced) {
          setState(() => _hovered = true);
        }
      },
      onExit: (_) => setState(() => _hovered = false),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: active ? 1.0 : 0.0),
        duration: Motion.duration(
          context,
          active ? Motion.menu : Motion.release,
        ),
        curve: Motion.easeOut,
        builder: (context, engage, _) => SizedBox(
          width: w,
          height: h,
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(w, h),
              painter: _HeroStagePainter(palette: palette, engage: engage),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroStagePainter extends CustomPainter {
  const _HeroStagePainter({required this.palette, required this.engage});

  final MusicPalette palette;
  final double engage;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final isDark = palette.isDark;
    final paint = Paint()..isAntiAlias = true;
    final center = Offset(w * .53, h * .52);

    // 1. Seamless airy dual-tone ambient halo behind illustration (zero hard rim)
    final haloRadius = h * .50;
    paint
      ..style = PaintingStyle.fill
      ..color = Colors.white
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 0.5,
        colors: [
          palette.accentBright.withValues(
            alpha: (isDark ? .18 : .20) + engage * .06,
          ),
          palette.accentSecondary.withValues(
            alpha: (isDark ? .09 : .10) + engage * .04,
          ),
          Colors.transparent,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: haloRadius));
    canvas.drawCircle(center, haloRadius, paint);
    paint.shader = null;

    // 2. Delicate concentric acoustic ripple arcs
    paint.style = PaintingStyle.stroke;
    for (int i = 0; i < 3; i++) {
      final radius = h * (.42 + i * .11) + engage * 3.0;
      paint
        ..strokeWidth = 1.0
        ..color = palette.accent.withValues(
          alpha: ((isDark ? .15 : .14) - i * .035) + engage * .04,
        );
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi * .74,
        math.pi * .42,
        false,
        paint,
      );
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        math.pi * .16,
        math.pi * .40,
        false,
        paint,
      );
    }

    // 3. Sliding luminous pearlescent disc emerging from right of sleeve
    final discR = h * .365;
    final discCenter = Offset(w * .635 + engage * (w * .042), h * .51);

    // Soft diffused shadow under disc
    paint
      ..style = PaintingStyle.fill
      ..color = isDark
          ? Colors.black.withValues(alpha: .36)
          : palette.ink.withValues(alpha: .10);
    canvas.drawCircle(discCenter.translate(0, h * .042), discR * 1.01, paint);

    canvas.save();
    canvas.translate(discCenter.dx, discCenter.dy);
    canvas.rotate(engage * 0.36);

    // Optical / satin disc body
    paint
      ..style = PaintingStyle.fill
      ..color = Colors.white
      ..shader = SweepGradient(
        transform: const GradientRotation(-math.pi * .25),
        colors: isDark
            ? const [
                Color(0xff182230),
                Color(0xff3e526b),
                Color(0xff1e2a3b),
                Color(0xff131b26),
                Color(0xff344b60),
                Color(0xff1d2838),
                Color(0xff182230),
              ]
            : const [
                Color(0xffe2edf7),
                Color(0xffffffff),
                Color(0xffd2ebe7),
                Color(0xfff3f8fd),
                Color(0xffcfe0f6),
                Color(0xffffffff),
                Color(0xffe2edf7),
              ],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: discR));
    canvas.drawCircle(Offset.zero, discR, paint);
    paint.shader = null;

    // Fine acoustic grooves
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65
      ..color = isDark
          ? Colors.white.withValues(alpha: .10)
          : palette.ink.withValues(alpha: .10);
    for (int i = 0; i < 11; i++) {
      canvas.drawCircle(Offset.zero, discR * (.44 + i * .046), paint);
    }

    // Outer pearlescent rim
    paint
      ..strokeWidth = 1.15
      ..color = isDark
          ? palette.accent.withValues(alpha: .30 + engage * .12)
          : palette.accent.withValues(alpha: .28);
    canvas.drawCircle(Offset.zero, discR * .97, paint);

    // Disc center label (fresh lagoon-to-sky gradient)
    paint
      ..style = PaintingStyle.fill
      ..color = Colors.white
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [palette.accentBright, palette.accent, palette.accentSecondary]
            : [
                const Color(0xff2ec6b4),
                palette.accent,
                palette.accentSecondary,
              ],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: discR * .35));
    canvas.drawCircle(Offset.zero, discR * .35, paint);
    paint.shader = null;

    // Subtle rotation indicator arc on center label
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: discR * .24),
      -math.pi * .3,
      math.pi * .45,
      false,
      Paint()
        ..isAntiAlias = true
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: isDark ? .45 : .80),
    );

    // Clean center spindle
    paint.color = isDark ? palette.canvas : Colors.white;
    canvas.drawCircle(Offset.zero, discR * .095, paint);
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = palette.accent.withValues(alpha: .35);
    canvas.drawCircle(Offset.zero, discR * .095, paint);

    canvas.restore();

    // 4. Floating editorial album sleeve on the left
    final sleeveSize = h * .76;
    final sleeveOrigin = Offset(w * .115 - engage * (w * .014), h * .125);
    canvas.save();
    canvas.translate(
      sleeveOrigin.dx + sleeveSize * .5,
      sleeveOrigin.dy + sleeveSize * .5,
    );
    canvas.rotate(-0.055 - engage * 0.024);
    final sleeveRect = Rect.fromCenter(
      center: Offset.zero,
      width: sleeveSize,
      height: sleeveSize,
    );
    final sleeveRRect = RRect.fromRectAndRadius(
      sleeveRect,
      Radius.circular(sleeveSize * .16),
    );

    // Diffused floating shadow
    paint
      ..style = PaintingStyle.fill
      ..color = isDark
          ? Colors.black.withValues(alpha: .42)
          : palette.ink.withValues(alpha: .11);
    canvas.drawRRect(sleeveRRect.shift(Offset(4, h * .05)), paint);

    // Sleeve surface (opaque frosted porcelain in Day, layered slate in Night)
    canvas.save();
    canvas.clipRRect(sleeveRRect);
    paint
      ..style = PaintingStyle.fill
      ..color = Colors.white
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                const Color(0xff263549),
                const Color(0xff1b2535),
                const Color(0xff141c29),
              ]
            : [Colors.white, const Color(0xffeff9f7), const Color(0xffdfeefb)],
      ).createShader(sleeveRect);
    canvas.drawRRect(sleeveRRect, paint);
    paint.shader = null;

    // Soft pastel corner wash inside sleeve
    paint
      ..style = PaintingStyle.fill
      ..color = Colors.white
      ..shader = RadialGradient(
        center: const Alignment(-0.55, -0.65),
        radius: 1.25,
        colors: [
          palette.accentBright.withValues(alpha: isDark ? .26 : .22),
          palette.accentSecondary.withValues(alpha: isDark ? .09 : .10),
          Colors.transparent,
        ],
      ).createShader(sleeveRect);
    canvas.drawRect(sleeveRect, paint);
    paint.shader = null;

    // Gentle concentric acoustic circles inside sleeve
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = palette.accent.withValues(alpha: isDark ? .22 : .18);
    for (int i = 1; i <= 3; i++) {
      canvas.drawCircle(
        Offset(-sleeveSize * .28, sleeveSize * .32),
        sleeveSize * i * .24,
        paint,
      );
    }

    // Minimalist sun/moon acoustic orb at upper right of sleeve
    paint
      ..style = PaintingStyle.fill
      ..color = palette.accentSecondary.withValues(alpha: isDark ? .38 : .24);
    canvas.drawCircle(
      Offset(sleeveSize * .24, -sleeveSize * .24),
      sleeveSize * .09,
      paint,
    );

    // Clean rhythmic acoustic bars
    final barHeights = [0.14, 0.28, 0.19, 0.34, 0.22, 0.13];
    final startX = -sleeveSize * .22;
    for (int i = 0; i < barHeights.length; i++) {
      final bh = sleeveSize * barHeights[i];
      final bx = startX + i * (sleeveSize * .086);
      paint.color = i == 3
          ? palette.accent
          : i == 1
          ? palette.accentSecondary.withValues(alpha: isDark ? .85 : .78)
          : palette.ink.withValues(alpha: isDark ? .55 : .22);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(bx, sleeveSize * .02),
            width: sleeveSize * .038,
            height: bh,
          ),
          Radius.circular(sleeveSize * .02),
        ),
        paint,
      );
    }

    // Delicate rule accent near bottom of sleeve
    paint.color = palette.accent.withValues(alpha: isDark ? .55 : .44);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          -sleeveSize * .30,
          sleeveSize * .31,
          sleeveSize * .32,
          2.2,
        ),
        const Radius.circular(2),
      ),
      paint,
    );

    canvas.restore();

    // Crisp frosted edge rim
    paint
      ..style = PaintingStyle.stroke
      ..color = Colors.white
      ..strokeWidth = 1.1
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: .20),
                Colors.white.withValues(alpha: .04),
                palette.accent.withValues(alpha: .16),
              ]
            : [
                Colors.white.withValues(alpha: .95),
                palette.lineStrong.withValues(alpha: .65),
                palette.accent.withValues(alpha: .22),
              ],
      ).createShader(sleeveRect);
    canvas.drawRRect(sleeveRRect.deflate(0.55), paint);
    paint.shader = null;
    canvas.restore();

    // 5. Floating subtle acoustic dots / breeze accents on upper-right
    final drift = engage * 4.5;
    paint.style = PaintingStyle.fill;
    paint.color = palette.accent.withValues(alpha: isDark ? .65 : .55);
    canvas.drawCircle(
      Offset(w * .84 + drift, h * .24 - drift * .6),
      3.6,
      paint,
    );
    paint.color = palette.accentSecondary.withValues(alpha: isDark ? .55 : .45);
    canvas.drawCircle(
      Offset(w * .89 + drift * .5, h * .34 - drift * .3),
      2.3,
      paint,
    );
    paint.color = palette.accentBright.withValues(alpha: isDark ? .45 : .4);
    canvas.drawCircle(
      Offset(w * .10 - drift * .4, h * .76 + drift * .4),
      2.6,
      paint,
    );
  }

  @override
  bool shouldRepaint(_HeroStagePainter oldDelegate) =>
      oldDelegate.palette != palette ||
      (oldDelegate.engage - engage).abs() > 0.001;
}

/// Airy acoustic wave motif painted softly behind identity / feature cards.
class StudioWaveBackdrop extends StatelessWidget {
  const StudioWaveBackdrop({super.key, this.color, this.opacity = 0.12});

  final Color? color;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _WaveBackdropPainter(
            color: color ?? p.accent,
            secondary: p.accentSecondary,
            opacity: opacity,
          ),
        ),
      ),
    );
  }
}

class _WaveBackdropPainter extends CustomPainter {
  const _WaveBackdropPainter({
    required this.color,
    required this.secondary,
    required this.opacity,
  });

  final Color color;
  final Color secondary;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15;

    for (int layer = 0; layer < 3; layer++) {
      final path = Path();
      final amp = size.height * (0.11 + layer * 0.04);
      final baseY = size.height * (0.56 + layer * 0.09);
      final freq = (2.0 + layer * 0.5) * math.pi / math.max(1.0, size.width);
      final phase = layer * 1.15;

      for (double x = 0; x <= size.width; x += 6) {
        final y = baseY + math.sin(x * freq + phase) * amp;
        if (x == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final baseColor = layer == 1 ? secondary : color;
      paint.color = baseColor.withValues(alpha: opacity * (1.0 - layer * 0.22));
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_WaveBackdropPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.secondary != secondary ||
      oldDelegate.opacity != opacity;
}
