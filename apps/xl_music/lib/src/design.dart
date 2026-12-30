import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'diagnostic_log.dart';
import 'motion_tokens.dart';

String appBrandAsset(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? 'assets/branding/xlmusic-app-icon-dark.png'
    : 'assets/branding/xlmusic-app-icon.png';

const playbackQueueIcon = Icons.queue_music_rounded;

const actionButtonHeight = 40.0;
const actionButtonRadius = BorderRadius.all(Radius.circular(12));
const actionButtonStyle = ButtonStyle(
  visualDensity: VisualDensity.standard,
  minimumSize: WidgetStatePropertyAll(Size.zero),
  fixedSize: WidgetStatePropertyAll(Size.fromHeight(actionButtonHeight)),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: actionButtonRadius),
  ),
);

class SettingsDetailHeading extends StatelessWidget {
  const SettingsDetailHeading({required this.title, this.onBack, super.key});

  final String title;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 800;
    final lowHeight = size.height < 520;
    return Row(
      spacing: 8,
      children: [
        if (onBack != null)
          IconButton(
            tooltip: tr(context, '返回设置', 'Back to settings'),
            onPressed: onBack,
            style: IconButton.styleFrom(
              minimumSize: const Size.square(actionButtonHeight),
              fixedSize: const Size.square(actionButtonHeight),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
          ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              color: p.ink,
              fontSize: wide ? (lowHeight ? 24 : 28) : 22,
            ),
          ),
        ),
      ],
    );
  }
}

/// Keep the progress slot steady without announcing a fictitious percentage.
class InlineBusyIndicator extends StatelessWidget {
  const InlineBusyIndicator({required this.label, super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Motion.reduced(context)
      ? Semantics(
          label: label,
          liveRegion: true,
          child: SizedBox(
            height: 2,
            child: ColoredBox(color: context.palette.accent),
          ),
        )
      : LinearProgressIndicator(minHeight: 2, semanticsLabel: label);
}

class PlayPauseGlyph extends StatelessWidget {
  const PlayPauseGlyph({
    required this.playing,
    required this.color,
    required this.size,
    super.key,
  });

  final bool playing;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween<double>(end: playing ? 1 : 0),
    duration: Motion.duration(context, Motion.normal),
    curve: Motion.easeOut,
    builder: (context, value, _) => AnimatedIcon(
      icon: AnimatedIcons.play_pause,
      progress: AlwaysStoppedAnimation(value),
      color: color,
      size: size,
    ),
  );
}

class TrackPlayGlyph extends StatelessWidget {
  const TrackPlayGlyph({
    required this.playing,
    required this.color,
    this.size = 28,
    super.key,
  });

  final bool playing;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: Motion.duration(context, Motion.normal),
    curve: Motion.emphasized,
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(playing ? size * .32 : size / 2),
      boxShadow: playing
          ? [
              BoxShadow(
                color: color.withValues(alpha: .36),
                blurRadius: 10,
                spreadRadius: -2,
                offset: const Offset(0, 2),
              ),
            ]
          : null,
    ),
    child: PlayPauseGlyph(
      playing: playing,
      color: context.palette.onAccent,
      size: size * .67,
    ),
  );
}

/// The same fill travels up or down across the shelf, rows and lyric page,
/// accented with a spring pop and radial sparkle burst on commit.
/// The icon only commits after the backing favorite state has changed.
class FavoriteGlyph extends StatelessWidget {
  const FavoriteGlyph({
    required this.selected,
    required this.size,
    required this.color,
    super.key,
  });

  final bool selected;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selected ? 1.0 : 0.0),
      duration: Motion.duration(
        context,
        selected ? Motion.celebration : Motion.fast,
      ),
      curve: selected ? Curves.easeOutCubic : Motion.easeOut,
      builder: (context, value, _) {
        if (value == 0 || value == 1 || reduced) {
          return Icon(
            (reduced ? selected : value == 1)
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            size: size,
            color: color,
          );
        }
        final fillLevel = selected
            ? (value * 1.45).clamp(0.0, 1.0)
            : value.clamp(0.0, 1.0);
        final pop = !reduced && selected && value > 0.01 && value < 0.99
            ? 1.0 + 0.26 * math.sin(math.pi * math.min(1.0, value * 1.35))
            : 1.0;
        final burst = !reduced && selected && value > 0.04 && value < 0.96
            ? value
            : 0.0;
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            if (burst > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _FavoriteBurstPainter(
                      progress: burst,
                      color: color,
                    ),
                  ),
                ),
              ),
            Transform.scale(
              scale: pop,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (fillLevel < 1)
                    Icon(
                      Icons.favorite_border_rounded,
                      size: size,
                      color: color,
                    ),
                  if (fillLevel > 0)
                    ClipRect(
                      clipper: _FillClip(fillLevel),
                      child: Icon(
                        Icons.favorite_rounded,
                        size: size,
                        color: color,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FavoriteBurstPainter extends CustomPainter {
  const _FavoriteBurstPainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final baseR = size.shortestSide * .48;
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    // Subtle expanding halo ring
    if (progress < 0.72) {
      final ringT = progress / 0.72;
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.8 * (1.0 - ringT)).clamp(0.3, 1.8)
        ..color = color.withValues(alpha: (1.0 - ringT) * .45);
      canvas.drawCircle(center, baseR * (.65 + ringT * .92), ringPaint);
    }
    // 6 delicate radiating sparkle dots
    final dotPaint = Paint()..style = PaintingStyle.fill;
    const count = 6;
    for (var i = 0; i < count; i++) {
      final angle = -math.pi / 2 + i * (2 * math.pi / count);
      final dist = baseR * (.72 + progress * .95);
      final dotR = (2.1 * fade).clamp(0.4, 2.2);
      dotPaint.color = color.withValues(alpha: fade * .78);
      canvas.drawCircle(
        center + Offset(math.cos(angle) * dist, math.sin(angle) * dist),
        dotR,
        dotPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_FavoriteBurstPainter old) =>
      old.progress != progress || old.color != color;
}

class _FillClip extends CustomClipper<Rect> {
  const _FillClip(this.level);
  final double level;
  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, (1 - level) * size.height, size.width, size.height);
  @override
  bool shouldReclip(_FillClip oldClipper) => level != oldClipper.level;
}

enum ThemeAccent {
  sky('天蓝', 'Sky blue', Color(0xff74c6f5), Color(0xff196b9e)),
  sage('鼠尾草', 'Sage', Color(0xffa4bfaa), Color(0xff426b4c)),
  lavender('淡紫', 'Lavender', Color(0xffb9aae2), Color(0xff665396)),
  rose('雾粉', 'Dusty rose', Color(0xffdfaaba), Color(0xff884a61)),
  sand('浅杏', 'Almond', Color(0xffdec39d), Color(0xff7a5c34)),
  slate('雾灰', 'Slate', Color(0xffaab9ca), Color(0xff4e6177)),
  cobalt('钴蓝', 'Cobalt blue', Color(0xff6aa3ff), Color(0xff245db3)),
  iris('鸢尾紫', 'Iris violet', Color(0xffab90ff), Color(0xff6847ad)),
  coral('珊瑚红', 'Coral red', Color(0xffff7f87), Color(0xffae3b54)),
  citrus('柚子黄', 'Citrus yellow', Color(0xfffad35f), Color(0xff805a05));

  const ThemeAccent(this.zh, this.en, this.color, this.lightInk);
  final String zh, en;
  final Color color, lightInk;

  MusicPalette apply(MusicPalette palette) {
    if (this == sky) return palette;
    final dark = palette.isDark;
    final ink = dark ? Color.lerp(color, Colors.white, .21)! : lightInk;
    return palette.copyWith(
      accent: color,
      accentBright: Color.lerp(color, Colors.white, .23),
      accentInk: ink,
      accentSoft: Color.alphaBlend(
        color.withValues(alpha: dark ? .18 : .19),
        palette.canvas,
      ),
      accentSecondary: dark ? ink : Color.lerp(lightInk, color, .32),
      panelHover: dark
          ? Color.alphaBlend(color.withValues(alpha: .08), palette.panelHover)
          : Color.alphaBlend(color.withValues(alpha: .12), palette.canvas),
      onAccent: const Color(0xff142029),
    );
  }
}

/// Semantic color palette for XLMusic, supporting seamless animated transitions
/// between paper white and flat black surfaces.
@immutable
final class MusicPalette extends ThemeExtension<MusicPalette> {
  const MusicPalette({
    required this.brightness,
    required this.canvas,
    required this.rail,
    required this.panel,
    required this.panelMuted,
    required this.panelHover,
    required this.line,
    required this.lineStrong,
    required this.ink,
    required this.muted,
    required this.subtle,
    required this.accent,
    required this.accentBright,
    required this.accentInk,
    required this.accentSoft,
    required this.accentSecondary,
    required this.accentWarm,
    required this.danger,
    required this.onAccent,
    required this.onDanger,
    required this.shadow,
    required this.sliderInactive,
  });

  final Brightness brightness;
  final Color canvas;
  final Color rail;
  final Color panel;
  final Color panelMuted;
  final Color panelHover;
  final Color line;
  final Color lineStrong;
  final Color ink;
  final Color muted;
  final Color subtle;
  final Color accent;
  final Color accentBright;
  final Color accentInk;
  final Color accentSoft;
  final Color accentSecondary;
  final Color accentWarm;
  final Color danger;
  final Color onAccent;
  final Color onDanger;
  final Color shadow;
  final Color sliderInactive;

  bool get isDark => brightness == Brightness.dark;

  Color get rowHover =>
      Color.alphaBlend(accent.withValues(alpha: isDark ? .12 : .09), canvas);

  static const light = MusicPalette(
    brightness: Brightness.light,
    canvas: Color(0xffffffff),
    rail: Color(0xfff7f9fc),
    panel: Color(0xffffffff),
    panelMuted: Color(0xfff2f5fa),
    panelHover: Color(0xffecf6fe),
    line: Color(0xffe3e9f1),
    lineStrong: Color(0xffcdd8e6),
    ink: Color(0xff131f33),
    muted: Color(0xff4a5c73),
    subtle: Color(0xff677890),
    accent: Color(0xff74c6f5),
    accentBright: Color(0xff8cd2f8),
    accentInk: Color(0xff146496),
    accentSoft: Color(0xffe7f5ff),
    accentSecondary: Color(0xff4a88b5),
    accentWarm: Color(0xff9c5d0b),
    danger: Color(0xffc93452),
    onAccent: Color(0xff0f263b),
    onDanger: Color(0xffffffff),
    shadow: Color(0x14122238),
    sliderInactive: Color(0xffd9e3f0),
  );

  static const dark = MusicPalette(
    brightness: Brightness.dark,
    canvas: Color(0xff000000),
    rail: Color(0xff000000),
    panel: Color(0xff0f1218),
    panelMuted: Color(0xff171c25),
    panelHover: Color(0xff202734),
    line: Color(0xff222936),
    lineStrong: Color(0xff343e50),
    ink: Color(0xfff3f6fa),
    muted: Color(0xffbcc5d3),
    subtle: Color(0xff8a96a8),
    accent: Color(0xff74c6f5),
    accentBright: Color(0xffa6ddf9),
    accentInk: Color(0xff94d5fa),
    accentSoft: Color(0xff102230),
    accentSecondary: Color(0xff9cbcd9),
    accentWarm: Color(0xfff5c46c),
    danger: Color(0xffff8aa0),
    onAccent: Color(0xff0c2233),
    onDanger: Color(0xff2a0b15),
    shadow: Color(0x78000000),
    sliderInactive: Color(0xff283140),
  );

  @override
  MusicPalette copyWith({
    Brightness? brightness,
    Color? canvas,
    Color? rail,
    Color? panel,
    Color? panelMuted,
    Color? panelHover,
    Color? line,
    Color? lineStrong,
    Color? ink,
    Color? muted,
    Color? subtle,
    Color? accent,
    Color? accentBright,
    Color? accentInk,
    Color? accentSoft,
    Color? accentSecondary,
    Color? accentWarm,
    Color? danger,
    Color? onAccent,
    Color? onDanger,
    Color? shadow,
    Color? sliderInactive,
  }) => MusicPalette(
    brightness: brightness ?? this.brightness,
    canvas: canvas ?? this.canvas,
    rail: rail ?? this.rail,
    panel: panel ?? this.panel,
    panelMuted: panelMuted ?? this.panelMuted,
    panelHover: panelHover ?? this.panelHover,
    line: line ?? this.line,
    lineStrong: lineStrong ?? this.lineStrong,
    ink: ink ?? this.ink,
    muted: muted ?? this.muted,
    subtle: subtle ?? this.subtle,
    accent: accent ?? this.accent,
    accentBright: accentBright ?? this.accentBright,
    accentInk: accentInk ?? this.accentInk,
    accentSoft: accentSoft ?? this.accentSoft,
    accentSecondary: accentSecondary ?? this.accentSecondary,
    accentWarm: accentWarm ?? this.accentWarm,
    danger: danger ?? this.danger,
    onAccent: onAccent ?? this.onAccent,
    onDanger: onDanger ?? this.onDanger,
    shadow: shadow ?? this.shadow,
    sliderInactive: sliderInactive ?? this.sliderInactive,
  );

  @override
  MusicPalette lerp(ThemeExtension<MusicPalette>? other, double t) {
    if (other is! MusicPalette) return this;
    return MusicPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      rail: Color.lerp(rail, other.rail, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      panelMuted: Color.lerp(panelMuted, other.panelMuted, t)!,
      panelHover: Color.lerp(panelHover, other.panelHover, t)!,
      line: Color.lerp(line, other.line, t)!,
      lineStrong: Color.lerp(lineStrong, other.lineStrong, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      subtle: Color.lerp(subtle, other.subtle, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentBright: Color.lerp(accentBright, other.accentBright, t)!,
      accentInk: Color.lerp(accentInk, other.accentInk, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
      accentWarm: Color.lerp(accentWarm, other.accentWarm, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      sliderInactive: Color.lerp(sliderInactive, other.sliderInactive, t)!,
    );
  }
}

extension MusicPaletteContext on BuildContext {
  MusicPalette get palette {
    final theme = Theme.of(this);
    return theme.extension<MusicPalette>() ??
        (theme.brightness == Brightness.dark
            ? MusicPalette.dark
            : MusicPalette.light);
  }
}

/// Sleeve palettes mapped deterministically from track/album seeds,
/// with harmonious variants tuned separately for Day and Night readability.
final class TrackPalette {
  const TrackPalette({
    required this.primary,
    required this.secondary,
    required this.soft,
    required this.text,
    required this.glow,
    required this.motif,
  });

  final Color primary;
  final Color secondary;
  final Color soft;
  final Color text;
  final Color glow;
  final int motif;

  static const _lightPresets = [
    // Burnt orange
    TrackPalette(
      primary: Color(0xffb44a1c),
      secondary: Color(0xfff3a56b),
      soft: Color(0xfffbe6d7),
      text: Color(0xff993b12),
      glow: Color(0xffed803e),
      motif: 0,
    ),
    // Mulberry
    TrackPalette(
      primary: Color(0xff935571),
      secondary: Color(0xffd798ad),
      soft: Color(0xfff9ebee),
      text: Color(0xff793957),
      glow: Color(0xffb76283),
      motif: 1,
    ),
    // Coral
    TrackPalette(
      primary: Color(0xffb94e31),
      secondary: Color(0xfff3b286),
      soft: Color(0xfffdf0ea),
      text: Color(0xff9e3e26),
      glow: Color(0xffef9774),
      motif: 2,
    ),
    // Iris
    TrackPalette(
      primary: Color(0xff7260be),
      secondary: Color(0xffa99df0),
      soft: Color(0xffefedfc),
      text: Color(0xff5448b5),
      glow: Color(0xff8f85ea),
      motif: 3,
    ),
    // Ochre
    TrackPalette(
      primary: Color(0xff96630e),
      secondary: Color(0xffe9c76c),
      soft: Color(0xfffcf5e3),
      text: Color(0xff815209),
      glow: Color(0xffe2b254),
      motif: 4,
    ),
    // Raspberry
    TrackPalette(
      primary: Color(0xffb23e68),
      secondary: Color(0xfff09ab9),
      soft: Color(0xfffcecf2),
      text: Color(0xffa83d65),
      glow: Color(0xffe77ca3),
      motif: 5,
    ),
  ];

  static const _darkPresets = [
    // Amber
    TrackPalette(
      primary: Color(0xffffa66b),
      secondary: Color(0xff623824),
      soft: Color(0xff492e23),
      text: Color(0xffffb783),
      glow: Color(0xffe97c3b),
      motif: 0,
    ),
    // Rosewood
    TrackPalette(
      primary: Color(0xffe9a5bb),
      secondary: Color(0xff593345),
      soft: Color(0xff3a242c),
      text: Color(0xfff1b8cd),
      glow: Color(0xffcd759d),
      motif: 1,
    ),
    // Dusk peach
    TrackPalette(
      primary: Color(0xfff2a482),
      secondary: Color(0xff54342b),
      soft: Color(0xff3a2521),
      text: Color(0xfff7b89c),
      glow: Color(0xffe58d68),
      motif: 2,
    ),
    // Twilight iris
    TrackPalette(
      primary: Color(0xffafa4f8),
      secondary: Color(0xff34305f),
      soft: Color(0xff262344),
      text: Color(0xffc2b9fb),
      glow: Color(0xff9689ef),
      motif: 3,
    ),
    // Warm amber
    TrackPalette(
      primary: Color(0xffe8c673),
      secondary: Color(0xff4e4122),
      soft: Color(0xff362e1b),
      text: Color(0xfff1d48d),
      glow: Color(0xffd9b255),
      motif: 4,
    ),
    // Evening rose
    TrackPalette(
      primary: Color(0xffef97b6),
      secondary: Color(0xff522a3b),
      soft: Color(0xff3a202d),
      text: Color(0xfff5afc8),
      glow: Color(0xffe17b9f),
      motif: 5,
    ),
  ];

  static TrackPalette of(int seed, {Brightness brightness = Brightness.light}) {
    final presets = brightness == Brightness.dark
        ? _darkPresets
        : _lightPresets;
    return presets[seed.abs() % presets.length];
  }
}

const musicFontFallback = [
  'PingFang SC',
  'Microsoft YaHei UI',
  'Noto Sans CJK SC',
];

Widget _buttonMotion(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) {
  final disabled = states.contains(WidgetState.disabled);
  final pressed = states.contains(WidgetState.pressed);
  final hovered = states.contains(WidgetState.hovered);
  final scale = disabled || Motion.reduced(context)
      ? 1.0
      : (pressed ? .965 : (hovered ? 1.022 : 1.0));
  return AnimatedScale(
    duration: Motion.duration(
      context,
      pressed
          ? Motion.press
          : hovered
          ? Motion.fast
          : Motion.release,
    ),
    curve: pressed ? Motion.easeOut : Motion.springSoft,
    scale: scale,
    child: child,
  );
}

class PillSliderThumbShape extends SliderComponentShape {
  const PillSliderThumbShape({this.width = 16, this.height = 9});

  final double width;
  final double height;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      isEnabled ? Size(width, height) : Size.zero;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final color = ColorTween(
      begin: sliderTheme.disabledThumbColor ?? Colors.transparent,
      end: sliderTheme.thumbColor,
    ).evaluate(enableAnimation);
    if (color == null) return;
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: width, height: height),
        Radius.circular(height / 2),
      ),
      Paint()..color = color,
    );
  }
}

ThemeData musicTheme([
  Brightness brightness = Brightness.light,
  ThemeAccent accent = ThemeAccent.sky,
]) {
  final p = accent.apply(
    brightness == Brightness.dark ? MusicPalette.dark : MusicPalette.light,
  );
  final isDark = p.isDark;

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    extensions: [p],
    fontFamilyFallback: musicFontFallback,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: p.accent,
          brightness: brightness,
        ).copyWith(
          primary: p.accent,
          onPrimary: p.onAccent,
          primaryContainer: p.accentSoft,
          onPrimaryContainer: p.accentInk,
          secondary: p.accentSecondary,
          onSecondary: p.onAccent,
          surface: p.canvas,
          surfaceContainerLow: p.rail,
          surfaceContainer: p.panel,
          surfaceContainerHigh: p.panelMuted,
          surfaceContainerHighest: p.panelHover,
          onSurface: p.ink,
          onSurfaceVariant: p.muted,
          outline: p.lineStrong,
          outlineVariant: p.line,
          error: p.danger,
          onError: p.onDanger,
        ),
    scaffoldBackgroundColor: p.canvas,
    canvasColor: p.panel,
    dividerColor: p.line,
    splashFactory: NoSplash.splashFactory,
    hoverColor: p.accent.withValues(alpha: isDark ? .15 : .11),
    highlightColor: p.accent.withValues(alpha: isDark ? .22 : .16),
    focusColor: p.accent.withValues(alpha: .16),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.accent,
      selectionColor: p.accent.withValues(alpha: isDark ? .28 : .20),
      selectionHandleColor: p.accent,
    ),
    textTheme: TextTheme(
      headlineMedium: TextStyle(
        color: p.ink,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        fontFamilyFallback: musicFontFallback,
      ),
      titleMedium: TextStyle(
        color: p.ink,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        fontFamilyFallback: musicFontFallback,
      ),
      bodyMedium: TextStyle(
        color: p.ink,
        height: 1.48,
        fontFamilyFallback: musicFontFallback,
      ),
      bodySmall: TextStyle(
        color: p.muted,
        height: 1.44,
        fontFamilyFallback: musicFontFallback,
      ),
      labelLarge: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        fontFamilyFallback: musicFontFallback,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.accent,
      linearTrackColor: p.accentSoft,
      circularTrackColor: p.accentSoft,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        disabledBackgroundColor: p.panelMuted,
        disabledForegroundColor: p.subtle,
        elevation: 0,
        minimumSize: const Size(0, actionButtonHeight),
        fixedSize: const Size.fromHeight(actionButtonHeight),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 0),
        textStyle: const TextStyle(
          fontFamily: 'PingFang SC',
          fontFamilyFallback: musicFontFallback,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
        ),
        shape: const RoundedRectangleBorder(borderRadius: actionButtonRadius),
      ).copyWith(foregroundBuilder: _buttonMotion),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: p.panel,
        foregroundColor: p.ink,
        disabledForegroundColor: p.subtle,
        elevation: 0,
        minimumSize: const Size(0, actionButtonHeight),
        fixedSize: const Size.fromHeight(actionButtonHeight),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        side: BorderSide(color: p.lineStrong),
        textStyle: const TextStyle(
          fontFamily: 'PingFang SC',
          fontFamilyFallback: musicFontFallback,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        shape: const RoundedRectangleBorder(borderRadius: actionButtonRadius),
      ).copyWith(foregroundBuilder: _buttonMotion),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.accentInk,
        minimumSize: const Size(0, actionButtonHeight),
        fixedSize: const Size.fromHeight(actionButtonHeight),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
        textStyle: const TextStyle(
          fontFamily: 'PingFang SC',
          fontFamilyFallback: musicFontFallback,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ).copyWith(foregroundBuilder: _buttonMotion),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        overlayColor: p.accent,
        shape: const RoundedRectangleBorder(borderRadius: actionButtonRadius),
        foregroundColor: p.ink.withValues(alpha: .84),
        disabledForegroundColor: p.subtle.withValues(alpha: .55),
      ).copyWith(foregroundBuilder: _buttonMotion),
    ),
    elevatedButtonTheme: const ElevatedButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(0, actionButtonHeight)),
        fixedSize: WidgetStatePropertyAll(Size.fromHeight(actionButtonHeight)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundBuilder: _buttonMotion,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.canvas,
      foregroundColor: p.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.panel,
      surfaceTintColor: Colors.transparent,
      elevation: isDark ? 16 : 12,
      shadowColor: p.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: p.line),
      ),
      titleTextStyle: TextStyle(
        fontFamily: 'PingFang SC',
        fontFamilyFallback: musicFontFallback,
        color: p.ink,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      contentTextStyle: TextStyle(
        fontFamily: 'PingFang SC',
        fontFamilyFallback: musicFontFallback,
        color: p.muted,
        fontSize: 14,
        height: 1.55,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.panel,
      surfaceTintColor: Colors.transparent,
      elevation: isDark ? 12 : 8,
      shadowColor: p.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.line),
      ),
      textStyle: TextStyle(
        color: p.ink,
        fontSize: 13.5,
        fontFamily: 'PingFang SC',
        fontFamilyFallback: musicFontFallback,
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: isDark ? p.panelHover : p.ink,
        borderRadius: BorderRadius.circular(9),
        border: isDark ? Border.all(color: p.lineStrong) : null,
        boxShadow: [
          BoxShadow(
            color: p.shadow,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      textStyle: TextStyle(
        color: isDark ? p.ink : Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        fontFamily: 'PingFang SC',
        fontFamilyFallback: musicFontFallback,
      ),
      waitDuration: const Duration(milliseconds: 420),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return isDark ? p.subtle : Colors.white.withValues(alpha: .7);
        }
        if (states.contains(WidgetState.selected)) {
          return isDark ? p.onAccent : Colors.white;
        }
        return isDark ? p.muted : Colors.white;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return isDark ? p.accent : p.accentInk;
        }
        return isDark ? p.panelHover : p.lineStrong;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.transparent;
        return isDark ? p.lineStrong : Colors.transparent;
      }),
      trackOutlineWidth: const WidgetStatePropertyAll(1),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.panel,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: p.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: p.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: p.accent.withValues(alpha: .72),
          width: 1.3,
        ),
      ),
      labelStyle: TextStyle(
        color: p.muted,
        fontSize: 13.5,
        fontFamily: 'PingFang SC',
        fontFamilyFallback: musicFontFallback,
      ),
      hintStyle: TextStyle(
        color: p.subtle,
        fontSize: 14,
        fontFamily: 'PingFang SC',
        fontFamilyFallback: musicFontFallback,
      ),
    ),
    sliderTheme: SliderThemeData(
      padding: const EdgeInsets.symmetric(vertical: 10),
      trackHeight: 3.2,
      activeTrackColor: p.accent,
      inactiveTrackColor: p.sliderInactive,
      disabledActiveTrackColor: p.subtle.withValues(alpha: .35),
      disabledInactiveTrackColor: p.sliderInactive.withValues(alpha: .55),
      thumbColor: isDark ? p.ink : p.accent,
      overlayColor: p.accent.withValues(alpha: .15),
      thumbShape: const PillSliderThumbShape(),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.panel,
      contentTextStyle: TextStyle(
        fontFamily: 'PingFang SC',
        fontFamilyFallback: musicFontFallback,
        color: p.ink,
        fontSize: 13.5,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(color: p.line),
      ),
      elevation: 2,
    ),
    scrollbarTheme: ScrollbarThemeData(
      radius: const Radius.circular(8),
      thickness: const WidgetStatePropertyAll(5),
      thumbColor: WidgetStatePropertyAll(p.subtle.withValues(alpha: .35)),
    ),
  );
}

String clockText(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.inMinutes}:${two(d.inSeconds % 60)}';
}

void message(
  BuildContext context,
  Object text, {
  VoidCallback? onRetry,
  String? actionLabel,
}) {
  final width = MediaQuery.sizeOf(context).width;
  final wide = width >= 800;
  final label = text.toString();
  const style = TextStyle(
    fontSize: 13.5,
    height: 1.4,
    fontWeight: FontWeight.w500,
  );
  final painter = TextPainter(
    text: TextSpan(text: label, style: style),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: Directionality.of(context),
  )..layout(maxWidth: 380);
  final toastWidth = (painter.width + (onRetry == null ? 63 : 122)).clamp(
    178.0,
    500.0,
  );
  painter.dispose();
  ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        width: wide ? toastWidth : null,
        margin: wide ? null : const EdgeInsets.fromLTRB(12, 0, 12, 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        persist: false,
        action: onRetry == null
            ? null
            : SnackBarAction(
                label: actionLabel ?? tr(context, '重试', 'Retry'),
                textColor: context.palette.accentInk,
                onPressed: onRetry,
              ),
        content: Builder(
          builder: (ctx) {
            final p = ctx.palette;
            return Row(
              spacing: 9,
              children: [
                Icon(
                  onRetry == null
                      ? Icons.info_outline_rounded
                      : actionLabel != null
                      ? Icons.check_circle_outline_rounded
                      : Icons.error_outline_rounded,
                  color: onRetry == null || actionLabel != null
                      ? p.accentInk
                      : p.accentWarm,
                  size: 17,
                ),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(color: p.ink),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
}

Future<void> guard(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e, stack) {
    diagnosticLog.record(DiagnosticEvent.actionFailed, error: e, stack: stack);
    if (context.mounted) message(context, e);
  }
}

/// The XLMusic app icon and wordmark.
class Mark extends StatelessWidget {
  const Mark({super.key, this.subtitle, this.compact = false});

  final String? subtitle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final badgeSize = compact ? 28.0 : 34.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: badgeSize,
          child: DecoratedBox(
            decoration: BoxDecoration(
              image: DecorationImage(
                image: ResizeImage.resizeIfNeeded(
                  (badgeSize * MediaQuery.devicePixelRatioOf(context)).ceil(),
                  null,
                  AssetImage(appBrandAsset(context)),
                ),
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ),
        SizedBox(width: compact ? 9 : 11),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'XLMusic',
                  style: TextStyle(
                    fontSize: compact ? 15.5 : 17.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.45,
                    color: p.ink,
                    height: 1.1,
                  ),
                ),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.2,
                      color: p.muted,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A small two-ink sleeve for tracks without artwork. Stable across list,
/// queue and player, including the label in the centre of a spinning record.
class RecordArt extends StatelessWidget {
  const RecordArt({
    super.key,
    this.size = 162,
    this.seed = 0,
    this.elevated = false,
  });

  final double size;
  final int seed;
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tone = const [
      Color(0xff456381),
      Color(0xff467e88),
      Color(0xff746895),
      Color(0xff587567),
      Color(0xffa7685d),
      Color(0xff91647a),
      Color(0xff8a7557),
    ][seed % 7];
    final ink = Color.lerp(tone, p.ink, p.isDark ? .55 : .14)!;
    final paper = Color.lerp(p.canvas, tone, p.isDark ? .40 : .16)!;
    final radius = BorderRadius.circular(size * .18);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: paper,
        borderRadius: radius,
        boxShadow: elevated
            ? [
                BoxShadow(
                  color: p.isDark
                      ? tone.withValues(alpha: .28)
                      : tone.withValues(alpha: .22),
                  blurRadius: size * .22,
                  spreadRadius: -size * .04,
                  offset: Offset(0, size * .06),
                ),
                BoxShadow(
                  color: p.shadow,
                  blurRadius: size * .14,
                  offset: Offset(0, size * .03),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: CustomPaint(
          size: Size.square(size),
          painter: _SleevePrint(seed, paper, ink, p.isDark),
        ),
      ),
    );
  }
}

class _SleevePrint extends CustomPainter {
  const _SleevePrint(this.seed, this.paper, this.ink, this.isDark);
  final int seed;
  final Color paper;
  final Color ink;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.shortestSide;
    if (d <= 0) return;
    canvas.save();
    canvas.scale(d, d);
    // Subtle satin surface gradient
    final bg = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.lerp(paper, Colors.white, isDark ? .07 : .24)!,
          paper,
          Color.lerp(paper, ink, isDark ? .14 : .08)!,
        ],
      ).createShader(const Rect.fromLTWH(0, 0, 1, 1));
    canvas.drawRect(const Rect.fromLTWH(0, 0, 1, 1), bg);

    // Three overlapping sound arcs are readable even at row-thumbnail size.
    final fill = Paint();
    final bias = (seed % 9 - 4) / 70;
    for (int i = 0; i < 3; i++) {
      final centre = Offset(.08 + i * .44, .93 - i * .18 + bias);
      fill.color = Color.lerp(paper, ink, .15 + i * .09)!;
      canvas.drawCircle(centre, .53 + bias * i, fill);
    }
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = d < 64 ? .018 : .007
      ..color = (isDark ? Colors.white : paper).withValues(
        alpha: isDark ? .14 : .64,
      );
    canvas.drawCircle(Offset(.96, .57 + bias), .45, groove);
    if (d >= 64) {
      canvas.drawCircle(Offset(.96, .57 + bias), .405, groove);
      canvas.drawCircle(Offset(.08, .93 + bias), .47, groove);
    }
    final wave = Paint()
      ..color = ink
      ..strokeWidth = .054
      ..strokeCap = StrokeCap.round;
    final levels = const [
      [.10, .23, .38, .16, .06],
      [.07, .30, .16, .36, .12],
      [.09, .19, .40, .27, .07],
      [.14, .34, .21, .09, .17],
    ][(seed ~/ 7) % 4];
    for (final (i, h) in levels.indexed) {
      final x = .5 + (i - 2) * .096;
      canvas.drawLine(Offset(x, .49 - h / 2), Offset(x, .49 + h / 2), wave);
    }
    // Delicate inner glass rim
    if (d >= 36) {
      final rim = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.0 / d).clamp(.004, .022)
        ..color = (isDark ? Colors.white : Colors.white).withValues(
          alpha: isDark ? .12 : .42,
        );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(.005, .005, .99, .99),
          const Radius.circular(.18),
        ),
        rim,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SleevePrint old) =>
      old.seed != seed ||
      old.paper != paper ||
      old.ink != ink ||
      old.isDark != isDark;
}

// Use one contour for the image, its placeholder and the sleeve shadow.
BorderRadius albumCoverRadius(double side) => BorderRadius.circular(side * .2);

double pageSidePadding(double width) => width >= 1360
    ? 32
    : width >= 800
    ? 24
    : width < 360
    ? 10
    : 16;
