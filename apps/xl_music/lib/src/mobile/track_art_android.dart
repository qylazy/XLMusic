import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../design.dart';

/// Deterministic acoustic-edition placeholder artwork tailored for Android.
///
/// Drawn locally with fewer details at thumbnail sizes. No additional
/// images are decoded, downloaded or retained by the fallback.
class AndroidTrackPlaceholderArt extends StatelessWidget {
  const AndroidTrackPlaceholderArt({
    required LibraryTrack this._track,
    required this.size,
    required this.borderRadius,
    this.elevated = false,
    super.key,
  }) : _seed = null;

  const AndroidTrackPlaceholderArt.fromSeed({
    required int this._seed,
    required this.size,
    required this.borderRadius,
    this.elevated = false,
    super.key,
  }) : _track = null;

  final LibraryTrack? _track;
  final int? _seed;
  final double size;
  final BorderRadius borderRadius;
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final spec = _track == null
        ? _AndroidCoverSpec.fromSeed(_seed!)
        : _AndroidCoverSpec.fromTrack(_track);
    final palette = spec.palette(isDark: p.isDark);

    final art = CustomPaint(
      size: Size.square(size),
      isComplex: false,
      willChange: false,
      painter: _AndroidCoverPainter(
        spec: spec,
        palette: palette,
        isDark: p.isDark,
        borderRadius: borderRadius,
      ),
    );

    if (!elevated) return art;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: p.isDark
                ? Colors.black.withValues(alpha: .46)
                : palette.ink.withValues(alpha: .20),
            blurRadius: size * .24,
            spreadRadius: -size * .04,
            offset: Offset(0, size * .07),
          ),
          BoxShadow(
            color: p.shadow,
            blurRadius: size * .14,
            offset: Offset(0, size * .03),
          ),
        ],
      ),
      child: art,
    );
  }
}

@immutable
final class _CoverPalette {
  const _CoverPalette({
    required this.baseStart,
    required this.baseEnd,
    required this.plane,
    required this.ink,
    required this.accent,
  });

  final Color baseStart;
  final Color baseEnd;
  final Color plane;
  final Color ink;
  final Color accent;
}

@immutable
final class _AndroidCoverSpec {
  const _AndroidCoverSpec({
    required this.paletteIndex,
    required this.motif,
    required this.variant,
    required this.bias,
  });

  factory _AndroidCoverSpec.fromTrack(LibraryTrack track) {
    final title = track.title.trim().toLowerCase();
    final artist = track.artist.trim().toLowerCase();
    final album = track.album.trim().toLowerCase();
    final key = (title.isNotEmpty || artist.isNotEmpty || album.isNotEmpty)
        ? '$title\u0000$artist\u0000$album'
        : track.path;

    return _AndroidCoverSpec.fromSeed(_stableHash32(key));
  }

  factory _AndroidCoverSpec.fromSeed(int seed) {
    final h1 = seed & 0x7fffffff;
    final h2 = _mix32(h1 ^ 0x9e3779b9);

    return _AndroidCoverSpec(
      paletteIndex: h1 % _lightPalettes.length,
      motif: (h1 ~/ _lightPalettes.length) % 6,
      variant: h2 & 0x3,
      bias: (((h2 >>> 4) % 7) - 3) / 100.0,
    );
  }

  final int paletteIndex;
  final int motif;
  final int variant;
  final double bias;

  _CoverPalette palette({required bool isDark}) =>
      (isDark ? _darkPalettes : _lightPalettes)[paletteIndex];

  static int _stableHash32(String input) {
    var hash = 0x811c9dc5;
    for (var i = 0; i < input.length; i++) {
      hash ^= input.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return _mix32(hash);
  }

  static int _mix32(int value) {
    var h = value & 0xffffffff;
    h ^= h >>> 16;
    h = (h * 0x7feb352d) & 0xffffffff;
    h ^= h >>> 15;
    h = (h * 0x846ca68b) & 0xffffffff;
    h ^= h >>> 16;
    return h & 0x7fffffff;
  }

  /// 12 curated editorial palettes tuned for Gallery Paper light surfaces.
  static const List<_CoverPalette> _lightPalettes = [
    // Fjord Slate
    _CoverPalette(
      baseStart: Color(0xffe3eff9),
      baseEnd: Color(0xffc4ddf2),
      plane: Color(0xff9bbfe0),
      ink: Color(0xff264b73),
      accent: Color(0xff4d89c4),
    ),
    // Aegean Teal
    _CoverPalette(
      baseStart: Color(0xffdff2f2),
      baseEnd: Color(0xffbce0e2),
      plane: Color(0xff8ac2c7),
      ink: Color(0xff1f5a63),
      accent: Color(0xff3e929d),
    ),
    // Botanical Sage
    _CoverPalette(
      baseStart: Color(0xffe6f1e8),
      baseEnd: Color(0xffc7dec9),
      plane: Color(0xff98bf9d),
      ink: Color(0xff2f593a),
      accent: Color(0xff568e64),
    ),
    // Terracotta Clay
    _CoverPalette(
      baseStart: Color(0xfff8e8de),
      baseEnd: Color(0xffecc9b5),
      plane: Color(0xffdba080),
      ink: Color(0xff8a4324),
      accent: Color(0xffc46d45),
    ),
    // Amber Vinyl
    _CoverPalette(
      baseStart: Color(0xfff8f0dc),
      baseEnd: Color(0xffecd9ac),
      plane: Color(0xffd9ba76),
      ink: Color(0xff7c5714),
      accent: Color(0xffbc8b2f),
    ),
    // Cedar Rust
    _CoverPalette(
      baseStart: Color(0xfff8e5e3),
      baseEnd: Color(0xffecc4c0),
      plane: Color(0xffd99690),
      ink: Color(0xff8b3534),
      accent: Color(0xffc45c58),
    ),
    // Dusty Fig
    _CoverPalette(
      baseStart: Color(0xfff4e6ee),
      baseEnd: Color(0xffe3c7d7),
      plane: Color(0xffc79ab4),
      ink: Color(0xff73395b),
      accent: Color(0xffa8608b),
    ),
    // Nocturne Indigo
    _CoverPalette(
      baseStart: Color(0xffe6e9fa),
      baseEnd: Color(0xffc9d0f2),
      plane: Color(0xff9fa9e0),
      ink: Color(0xff354087),
      accent: Color(0xff6370c4),
    ),
    // Mineral Jade
    _CoverPalette(
      baseStart: Color(0xffdff1ec),
      baseEnd: Color(0xffbce0d6),
      plane: Color(0xff89c1b3),
      ink: Color(0xff1e5c4e),
      accent: Color(0xff3d9480),
    ),
    // Cinnamon Sand
    _CoverPalette(
      baseStart: Color(0xfff2ebe2),
      baseEnd: Color(0xffdfd0be),
      plane: Color(0xffc2ac92),
      ink: Color(0xff6b5034),
      accent: Color(0xff9e7a55),
    ),
    // Dusk Cobalt
    _CoverPalette(
      baseStart: Color(0xffe2ecfa),
      baseEnd: Color(0xffc0d6f5),
      plane: Color(0xff8fb3e8),
      ink: Color(0xff254a8a),
      accent: Color(0xff4d7fd1),
    ),
    // Plum Graphite
    _CoverPalette(
      baseStart: Color(0xffede7f6),
      baseEnd: Color(0xffd7cbeb),
      plane: Color(0xffb4a0d6),
      ink: Color(0xff4e397a),
      accent: Color(0xff7d63b5),
    ),
  ];

  /// 12 anodized obsidian-toned palettes tuned for pure-black OLED surfaces.
  static const List<_CoverPalette> _darkPalettes = [
    // Fjord Slate (Night)
    _CoverPalette(
      baseStart: Color(0xff1a2b3d),
      baseEnd: Color(0xff0f1a26),
      plane: Color(0xff26415e),
      ink: Color(0xffa6cff2),
      accent: Color(0xff6eb2ea),
    ),
    // Aegean Teal (Night)
    _CoverPalette(
      baseStart: Color(0xff152e33),
      baseEnd: Color(0xff0d1e22),
      plane: Color(0xff214a52),
      ink: Color(0xff9adce0),
      accent: Color(0xff5cc2c9),
    ),
    // Botanical Sage (Night)
    _CoverPalette(
      baseStart: Color(0xff1b2e22),
      baseEnd: Color(0xff111e16),
      plane: Color(0xff2a4834),
      ink: Color(0xffacdab6),
      accent: Color(0xff72ba84),
    ),
    // Terracotta Clay (Night)
    _CoverPalette(
      baseStart: Color(0xff362018),
      baseEnd: Color(0xff22130e),
      plane: Color(0xff543124),
      ink: Color(0xfff2bca0),
      accent: Color(0xffe08e67),
    ),
    // Amber Vinyl (Night)
    _CoverPalette(
      baseStart: Color(0xff332815),
      baseEnd: Color(0xff20180c),
      plane: Color(0xff4f3e1e),
      ink: Color(0xfff0d594),
      accent: Color(0xffd9b259),
    ),
    // Cedar Rust (Night)
    _CoverPalette(
      baseStart: Color(0xff361c1d),
      baseEnd: Color(0xff221112),
      plane: Color(0xff562b2d),
      ink: Color(0xfff2b3b1),
      accent: Color(0xffdf7e7b),
    ),
    // Dusty Fig (Night)
    _CoverPalette(
      baseStart: Color(0xff311e2a),
      baseEnd: Color(0xff1f121b),
      plane: Color(0xff4e2e42),
      ink: Color(0xffe8b5d2),
      accent: Color(0xffce84ae),
    ),
    // Nocturne Indigo (Night)
    _CoverPalette(
      baseStart: Color(0xff1d223e),
      baseEnd: Color(0xff121529),
      plane: Color(0xff2d3561),
      ink: Color(0xffb6c0f5),
      accent: Color(0xff8492e8),
    ),
    // Mineral Jade (Night)
    _CoverPalette(
      baseStart: Color(0xff152e28),
      baseEnd: Color(0xff0d1e1a),
      plane: Color(0xff204a40),
      ink: Color(0xff9cdcc9),
      accent: Color(0xff5dc2a8),
    ),
    // Cinnamon Sand (Night)
    _CoverPalette(
      baseStart: Color(0xff2e251c),
      baseEnd: Color(0xff1d1711),
      plane: Color(0xff493a2c),
      ink: Color(0xffe3ceb4),
      accent: Color(0xffc4a581),
    ),
    // Dusk Cobalt (Night)
    _CoverPalette(
      baseStart: Color(0xff192742),
      baseEnd: Color(0xff0f182b),
      plane: Color(0xff273e6b),
      ink: Color(0xffa8c9f7),
      accent: Color(0xff6fa3ed),
    ),
    // Plum Graphite (Night)
    _CoverPalette(
      baseStart: Color(0xff271f3a),
      baseEnd: Color(0xff181326),
      plane: Color(0xff3d305c),
      ink: Color(0xffcbbbf2),
      accent: Color(0xffa088e0),
    ),
  ];

  @override
  bool operator ==(Object other) =>
      other is _AndroidCoverSpec &&
      other.paletteIndex == paletteIndex &&
      other.motif == motif &&
      other.variant == variant &&
      other.bias == bias;

  @override
  int get hashCode => Object.hash(paletteIndex, motif, variant, bias);
}

class _AndroidCoverPainter extends CustomPainter {
  const _AndroidCoverPainter({
    required this.spec,
    required this.palette,
    required this.isDark,
    required this.borderRadius,
  });

  final _AndroidCoverSpec spec;
  final _CoverPalette palette;
  final bool isDark;
  final BorderRadius borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.shortestSide;
    if (d <= 0) return;

    final rect = Offset.zero & size;
    final hasRadius = borderRadius != BorderRadius.zero;
    final rrect = hasRadius ? borderRadius.toRRect(rect) : null;

    canvas.save();
    if (rrect != null) {
      canvas.clipRRect(rrect);
    } else {
      canvas.clipRect(rect);
    }

    canvas.save();
    canvas.scale(d, d);
    const unit = Rect.fromLTWH(0, 0, 1, 1);

    // 1. Satin editorial substrate
    final flipGrad = spec.variant.isOdd;
    final bgPaint = Paint()
      ..isAntiAlias = true
      ..shader = LinearGradient(
        begin: flipGrad ? Alignment.topRight : Alignment.topLeft,
        end: flipGrad ? Alignment.bottomLeft : Alignment.bottomRight,
        colors: [palette.baseStart, palette.baseEnd],
      ).createShader(unit);
    canvas.drawRect(unit, bgPaint);

    // Soft studio corner sheen (no blur filters)
    final sheenPaint = Paint()
      ..isAntiAlias = true
      ..shader = RadialGradient(
        center: flipGrad
            ? const Alignment(0.75, -0.78)
            : const Alignment(-0.75, -0.78),
        radius: 1.05,
        colors: [
          Colors.white.withValues(alpha: isDark ? .09 : .34),
          Colors.white.withValues(alpha: 0),
        ],
      ).createShader(unit);
    canvas.drawRect(unit, sheenPaint);

    final showMedium = d >= 68;
    final showLarge = d >= 118;

    // 2. Motif geometry
    switch (spec.motif) {
      case 0:
        _paintOffsetVinyl(canvas, showMedium: showMedium, showLarge: showLarge);
      case 1:
        _paintHarmonicRings(
          canvas,
          showMedium: showMedium,
          showLarge: showLarge,
        );
      case 2:
        _paintAcousticAperture(
          canvas,
          showMedium: showMedium,
          showLarge: showLarge,
        );
      case 3:
        _paintRibbonSoundscape(
          canvas,
          showMedium: showMedium,
          showLarge: showLarge,
        );
      case 4:
        _paintStudioPillars(
          canvas,
          showMedium: showMedium,
          showLarge: showLarge,
        );
      default:
        _paintBauhausQuarter(
          canvas,
          showMedium: showMedium,
          showLarge: showLarge,
        );
    }

    canvas.restore();

    // 3. Crisp hairline rim matching the exact target corner radius
    if (rrect != null && d >= 36) {
      final rimPaint = Paint()
        ..isAntiAlias = true
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75
        ..color = Colors.white.withValues(alpha: isDark ? .14 : .48);
      canvas.drawRRect(rrect.deflate(0.375), rimPaint);
    }

    canvas.restore();
  }

  /// Motif 0: Asymmetric sleeve edge + emerging audiophile vinyl disc.
  void _paintOffsetVinyl(
    Canvas canvas, {
    required bool showMedium,
    required bool showLarge,
  }) {
    final fill = Paint()..isAntiAlias = true;
    final stroke = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke;

    canvas.save();
    // 4 clean orientations across variants
    if (spec.variant == 1) {
      canvas.translate(1, 0);
      canvas.scale(-1, 1);
    } else if (spec.variant == 2) {
      canvas.translate(0, 1);
      canvas.scale(1, -1);
    } else if (spec.variant == 3) {
      canvas.translate(1, 1);
      canvas.scale(-1, -1);
    }

    // Left sleeve spine band
    fill.color = palette.plane.withValues(alpha: isDark ? .52 : .42);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 0.34, 1), fill);

    final center = Offset(0.66 + spec.bias * .5, 0.52 + spec.bias * .4);
    const radius = 0.39;

    // Disc silhouette
    fill.color = isDark
        ? Color.lerp(palette.baseEnd, Colors.black, .28)!
        : Color.lerp(palette.ink, palette.plane, .22)!;
    canvas.drawCircle(center, radius, fill);

    // Disc rim sheen
    stroke
      ..strokeWidth = showMedium ? 0.012 : 0.022
      ..color = isDark
          ? palette.ink.withValues(alpha: .32)
          : Colors.white.withValues(alpha: .28);
    canvas.drawCircle(center, radius - 0.008, stroke);

    // Pressed grooves at card/player sizes
    if (showMedium) {
      stroke
        ..strokeWidth = 0.0065
        ..color = (isDark ? palette.ink : palette.baseStart).withValues(
          alpha: isDark ? .14 : .22,
        );
      canvas.drawCircle(center, radius * 0.80, stroke);
      canvas.drawCircle(center, radius * 0.64, stroke);
      if (showLarge) {
        canvas.drawCircle(center, radius * 0.72, stroke);
        canvas.drawCircle(center, radius * 0.55, stroke);
      }
    }

    // Center label
    fill.color = isDark ? palette.accent : palette.baseStart;
    canvas.drawCircle(center, radius * 0.36, fill);

    stroke
      ..strokeWidth = showMedium ? 0.016 : 0.024
      ..color = isDark
          ? palette.ink.withValues(alpha: .70)
          : palette.accent.withValues(alpha: .78);
    canvas.drawCircle(center, radius * 0.25, stroke);

    // Spindle hole
    fill.color = isDark ? palette.baseEnd : palette.ink;
    canvas.drawCircle(center, radius * 0.105, fill);

    // Archival spine detail on cards/large covers
    if (showMedium) {
      stroke
        ..strokeWidth = 0.007
        ..color = palette.ink.withValues(alpha: isDark ? .26 : .18);
      canvas.drawLine(const Offset(0.34, 0.0), const Offset(0.34, 1.0), stroke);
      fill.color = palette.ink.withValues(alpha: isDark ? .58 : .42);
      canvas.drawCircle(const Offset(0.17, 0.20), 0.026, fill);
      if (showLarge) {
        fill.color = palette.accent.withValues(alpha: .75);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(0.125, 0.79, 0.09, 0.022),
            const Radius.circular(0.011),
          ),
          fill,
        );
      }
    }

    canvas.restore();
  }

  /// Motif 1: Off-axis concentric acoustic resonance rings.
  void _paintHarmonicRings(
    Canvas canvas, {
    required bool showMedium,
    required bool showLarge,
  }) {
    final fill = Paint()..isAntiAlias = true;
    final stroke = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke;

    final centers = const [
      Offset(0.58, 0.45),
      Offset(0.42, 0.46),
      Offset(0.56, 0.56),
      Offset(0.44, 0.55),
    ];
    final focal = centers[spec.variant].translate(spec.bias, -spec.bias * .6);
    final counter = Offset(1 - focal.dx, 1 - focal.dy);

    // Counter-corner quiet field
    fill.color = palette.plane.withValues(alpha: isDark ? .48 : .36);
    canvas.drawCircle(counter, 0.34, fill);

    // Outer resonance field
    fill.color = palette.plane.withValues(alpha: isDark ? .62 : .48);
    canvas.drawCircle(focal, 0.48, fill);

    // Mid harmonic wash
    fill.color = palette.accent.withValues(alpha: isDark ? .24 : .26);
    canvas.drawCircle(focal, 0.31, fill);

    // Crisp harmonic ring
    stroke
      ..strokeWidth = showMedium ? 0.044 : 0.060
      ..color = palette.ink.withValues(alpha: isDark ? .88 : .86);
    canvas.drawCircle(focal, 0.175, stroke);

    // Acoustic nucleus
    fill.color = palette.accent;
    canvas.drawCircle(focal, 0.072, fill);

    if (showMedium) {
      stroke
        ..strokeWidth = 0.0075
        ..color = palette.ink.withValues(alpha: isDark ? .26 : .22);
      canvas.drawCircle(focal, 0.41, stroke);
      if (showLarge) {
        stroke
          ..strokeWidth = 0.0065
          ..color = Colors.white.withValues(alpha: isDark ? .16 : .44);
        canvas.drawCircle(focal, 0.26, stroke);
        canvas.drawCircle(counter, 0.24, stroke);
      }
    }
  }

  /// Motif 2: Die-cut 12" studio jacket aperture framing a tonal disc.
  void _paintAcousticAperture(
    Canvas canvas, {
    required bool showMedium,
    required bool showLarge,
  }) {
    final fill = Paint()..isAntiAlias = true;
    final stroke = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke;

    // Diagonal background tonal plane
    final slope = Path();
    if (spec.variant.isEven) {
      slope
        ..moveTo(0, 0.56 + spec.bias)
        ..lineTo(1, 0.34 - spec.bias)
        ..lineTo(1, 1)
        ..lineTo(0, 1)
        ..close();
    } else {
      slope
        ..moveTo(0, 0.34 + spec.bias)
        ..lineTo(1, 0.58 - spec.bias)
        ..lineTo(1, 1)
        ..lineTo(0, 1)
        ..close();
    }
    fill.color = palette.plane.withValues(alpha: isDark ? .55 : .44);
    canvas.drawPath(slope, fill);

    // Recessed architectural window
    final windowRect = Rect.fromLTWH(0.16, 0.16, 0.68, 0.68);
    final windowRRect = RRect.fromRectAndRadius(
      windowRect,
      Radius.circular(spec.variant >= 2 ? 0.34 : 0.16),
    );
    fill.color = isDark
        ? Color.lerp(palette.baseEnd, palette.plane, .34)!
        : Color.lerp(palette.baseStart, Colors.white, .38)!;
    canvas.drawRRect(windowRRect, fill);

    // Core acoustic disc inside aperture
    final discCenter = Offset(0.5 + spec.bias * .5, 0.5);
    fill.color = palette.ink.withValues(alpha: isDark ? .88 : .86);
    canvas.drawCircle(discCenter, 0.185, fill);

    // Contrasting inner ring / phase mark
    fill.color = palette.accent;
    canvas.drawCircle(
      discCenter.translate(spec.variant.isEven ? 0.03 : -0.03, -0.025),
      0.068,
      fill,
    );

    fill.color = isDark ? palette.baseEnd : palette.baseStart;
    canvas.drawCircle(discCenter, 0.034, fill);

    if (showMedium) {
      stroke
        ..strokeWidth = 0.008
        ..color = palette.ink.withValues(alpha: isDark ? .26 : .20);
      canvas.drawRRect(windowRRect, stroke);

      if (showLarge) {
        stroke
          ..strokeWidth = 0.006
          ..color = (isDark ? palette.baseEnd : palette.baseStart).withValues(
            alpha: .36,
          );
        canvas.drawCircle(discCenter, 0.135, stroke);

        // Stereo alignment dots at top jacket margin
        fill.color = palette.ink.withValues(alpha: isDark ? .46 : .34);
        canvas.drawCircle(const Offset(0.45, 0.085), 0.014, fill);
        fill.color = palette.accent.withValues(alpha: .85);
        canvas.drawCircle(const Offset(0.55, 0.085), 0.014, fill);
      }
    }
  }

  /// Motif 3: Layered smooth Bezier acoustic ribbon waves + harmonic orb.
  void _paintRibbonSoundscape(
    Canvas canvas, {
    required bool showMedium,
    required bool showLarge,
  }) {
    final fill = Paint()..isAntiAlias = true;
    final stroke = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke;

    canvas.save();
    if (spec.variant.isOdd) {
      canvas.translate(1, 0);
      canvas.scale(-1, 1);
    }

    final b = spec.bias;
    final wave1 = Path()
      ..moveTo(-0.04, 0.64 + b)
      ..cubicTo(0.28, 0.42 - b, 0.62, 0.80 + b, 1.04, 0.50 - b)
      ..lineTo(1.04, 1.04)
      ..lineTo(-0.04, 1.04)
      ..close();
    fill.color = palette.plane.withValues(alpha: isDark ? .68 : .56);
    canvas.drawPath(wave1, fill);

    final wave2 = Path()
      ..moveTo(-0.04, 0.78 - b)
      ..cubicTo(0.32, 0.58 + b, 0.64, 0.92 - b, 1.04, 0.66 + b)
      ..lineTo(1.04, 1.04)
      ..lineTo(-0.04, 1.04)
      ..close();
    fill.color = palette.accent.withValues(alpha: isDark ? .34 : .32);
    canvas.drawPath(wave2, fill);

    if (showMedium) {
      final crest = Path()
        ..moveTo(-0.02, 0.64 + b)
        ..cubicTo(0.28, 0.42 - b, 0.62, 0.80 + b, 1.02, 0.50 - b);
      stroke
        ..strokeWidth = 0.011
        ..color = palette.ink.withValues(alpha: isDark ? .46 : .34);
      canvas.drawPath(crest, stroke);
      if (showLarge) {
        final echo = Path()
          ..moveTo(-0.02, 0.56 + b)
          ..cubicTo(0.28, 0.34 - b, 0.62, 0.72 + b, 1.02, 0.42 - b);
        stroke
          ..strokeWidth = 0.0065
          ..color = palette.ink.withValues(alpha: isDark ? .22 : .18);
        canvas.drawPath(echo, stroke);
      }
    }

    // Floating harmonic orb in calm upper space
    final orb = spec.variant >= 2
        ? Offset(0.32 + b * .6, 0.31 - b * .4)
        : Offset(0.66 - b * .6, 0.29 + b * .4);

    fill.color = palette.ink.withValues(alpha: isDark ? .90 : .86);
    canvas.drawCircle(orb, 0.115, fill);

    if (showMedium) {
      stroke
        ..strokeWidth = 0.010
        ..color = palette.accent.withValues(alpha: .72);
      canvas.drawCircle(orb, 0.175, stroke);
    }

    canvas.restore();
  }

  /// Motif 4: Editorial 4-column acoustic cadence with tonal hierarchy.
  void _paintStudioPillars(
    Canvas canvas, {
    required bool showMedium,
    required bool showLarge,
  }) {
    final fill = Paint()..isAntiAlias = true;
    final stroke = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke;

    // Quiet geometric studio backdrop arch
    final archCenter = spec.variant.isEven
        ? const Offset(0.18, 0.88)
        : const Offset(0.82, 0.16);
    fill.color = palette.plane.withValues(alpha: isDark ? .52 : .42);
    canvas.drawCircle(archCenter, 0.58, fill);

    const patterns = [
      [0.24, 0.46, 0.34, 0.18],
      [0.19, 0.34, 0.48, 0.26],
      [0.32, 0.46, 0.22, 0.36],
      [0.26, 0.20, 0.46, 0.32],
    ];
    final heights = patterns[spec.variant];
    final peakIndex = spec.variant == 0 || spec.variant == 2 ? 1 : 2;
    final accentIndex = (peakIndex + 1) % 4;
    const barW = 0.072;
    const step = 0.145;
    const baseline = 0.68;

    for (var i = 0; i < heights.length; i++) {
      final h = heights[i];
      final cx = 0.5 + (i - 1.5) * step;
      final top = baseline - h;
      fill.color = i == peakIndex
          ? palette.ink
          : i == accentIndex
          ? palette.accent
          : palette.ink.withValues(alpha: isDark ? .44 : .36);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(cx - barW / 2, top, barW, h),
          const Radius.circular(barW / 2),
        ),
        fill,
      );
    }

    if (showMedium) {
      stroke
        ..strokeWidth = 0.008
        ..strokeCap = StrokeCap.round
        ..color = palette.ink.withValues(alpha: isDark ? .28 : .22);
      canvas.drawLine(
        const Offset(0.20, baseline + 0.065),
        const Offset(0.80, baseline + 0.065),
        stroke,
      );
      if (showLarge) {
        fill.color = palette.accent.withValues(alpha: .80);
        canvas.drawCircle(const Offset(0.80, 0.20), 0.022, fill);
        stroke
          ..strokeWidth = 0.0065
          ..color = palette.ink.withValues(alpha: isDark ? .22 : .18);
        canvas.drawCircle(const Offset(0.80, 0.20), 0.052, stroke);
      }
    }
  }

  /// Motif 5: Swiss modernist quarter-turn vinyl jacket composition.
  void _paintBauhausQuarter(
    Canvas canvas, {
    required bool showMedium,
    required bool showLarge,
  }) {
    final fill = Paint()..isAntiAlias = true;
    final stroke = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke;

    canvas.save();
    canvas.translate(0.5, 0.5);
    canvas.rotate(spec.variant * math.pi / 2);
    canvas.translate(-0.5, -0.5);

    // Lower-left generous quarter-disc sweep
    fill.color = palette.plane.withValues(alpha: isDark ? .68 : .56);
    canvas.drawArc(
      const Rect.fromLTWH(-0.52, 0.02, 1.04, 1.04),
      -math.pi / 2,
      math.pi / 2,
      true,
      fill,
    );

    // Upper-right bold geometric quarter-wedge
    fill.color = palette.ink.withValues(alpha: isDark ? .82 : .80);
    canvas.drawArc(
      const Rect.fromLTWH(0.50, -0.50, 1.0, 1.0),
      math.pi / 2,
      math.pi / 2,
      true,
      fill,
    );

    // Lower-right accent disc with spindle cutout
    const orb = Offset(0.73, 0.73);
    fill.color = palette.accent;
    canvas.drawCircle(orb, 0.145, fill);
    fill.color = isDark ? palette.baseEnd : palette.baseStart;
    canvas.drawCircle(orb, 0.044, fill);

    if (showMedium) {
      stroke
        ..strokeWidth = 0.0075
        ..color = palette.ink.withValues(alpha: isDark ? .24 : .18);
      canvas.drawLine(const Offset(0.5, 0.0), const Offset(0.5, 1.0), stroke);
      canvas.drawLine(const Offset(0.0, 0.5), const Offset(1.0, 0.5), stroke);

      if (showLarge) {
        stroke
          ..strokeWidth = 0.0065
          ..color = (isDark ? palette.ink : Colors.white).withValues(
            alpha: isDark ? .20 : .42,
          );
        canvas.drawArc(
          const Rect.fromLTWH(-0.36, 0.18, 0.72, 0.72),
          -math.pi / 2,
          math.pi / 2,
          false,
          stroke,
        );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_AndroidCoverPainter oldDelegate) =>
      oldDelegate.spec != spec ||
      oldDelegate.isDark != isDark ||
      oldDelegate.borderRadius != borderRadius;
}
