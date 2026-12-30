import 'dart:ui' show FontFeature, lerpDouble;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design.dart';
import 'neon_motion.dart';

/// Viewport width categories for adaptive mobile layouts.
enum NeonSizeClass {
  /// Narrow phones (< 360dp wide).
  compact,

  /// Standard smartphones (360dp – 599dp wide).
  standard,

  /// Wide phones in landscape, foldables, or compact tablets (>= 600dp wide).
  expanded,
}

/// Snapshot of mobile viewport metrics, safe-area insets, text scaling, and
/// layout orientation decisions for responsive rendering.
@immutable
final class NeonLayoutMetrics {
  const NeonLayoutMetrics({
    required this.size,
    required this.padding,
    required this.viewInsets,
    required this.textScale,
  });

  factory NeonLayoutMetrics.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return NeonLayoutMetrics(
      size: size,
      padding: padding,
      viewInsets: viewInsets,
      textScale: textScale,
    );
  }

  final Size size;
  final EdgeInsets padding;
  final EdgeInsets viewInsets;
  final double textScale;

  double get width => size.width;
  double get height => size.height;

  NeonSizeClass get sizeClass {
    if (width < 360) return NeonSizeClass.compact;
    if (width >= 600) return NeonSizeClass.expanded;
    return NeonSizeClass.standard;
  }

  bool get isCompact => sizeClass == NeonSizeClass.compact;
  bool get isExpanded => sizeClass == NeonSizeClass.expanded;
  bool get isLandscape => width > height;
  static const lowHeightThreshold = 500.0;
  bool get isLowHeight => height < lowHeightThreshold;
  bool get isLargeText => textScale >= 1.25;
  bool get keyboardVisible => viewInsets.bottom > 40;

  // A landscape IME can leave just one line of usable height. Keep the
  // focused editor visible until Android dismisses the keyboard.
  bool get compactEditor =>
      keyboardVisible && height - viewInsets.bottom < (isLargeText ? 260 : 200);

  /// Switch bottom dock to a compact left rail on landscape phones and
  /// wide screens so vertical reading and browsing space is preserved.
  bool get useSideRail => (isLandscape && width >= 540) || width >= 720;

  /// Horizontal page margin tailored to screen width.
  double get pagePadding => switch (sizeClass) {
    NeonSizeClass.compact => 14,
    NeonSizeClass.standard => 18,
    NeonSizeClass.expanded => 24,
  };

  /// Optimal grid column count for album or playlist cards.
  int get gridColumns {
    if (width >= 880) return 4;
    if (width >= 600) return 3;
    return 2;
  }

  /// Maximum readable content width inside wide/landscape layouts.
  double get maxContentWidth => isExpanded ? 760 : double.infinity;

  /// Standard floating bottom dock height (excluding system safe area).
  double get dockHeight =>
      (38.0 + 22.0 * textScale.clamp(1.0, 1.55)).clamp(60.0, 74.0);

  /// Standard floating mini player height.
  double get miniPlayerHeight =>
      (36.0 + 24.0 * textScale.clamp(1.0, 1.65)).clamp(60.0, 78.0);

  /// Vertical gap between floating mini player and floating bottom dock.
  double get dockGap => 8;
}

/// Consistent 4dp spacing scale for mobile layouts.
abstract final class NeonSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Corner radii defining the Neon acoustic-craft geometry.
abstract final class NeonRadius {
  static const double xs = 8;
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 18;
  static const double xl = 22;
  static const double sheet = 26;
  static const double dock = 28;
  static const double pill = 999;

  static const BorderRadius card = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius control = BorderRadius.all(Radius.circular(md));
  static const BorderRadius artworkSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius artworkMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius artworkLg = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius topSheet = BorderRadius.vertical(
    top: Radius.circular(sheet),
  );
}

/// Mobile-specific layered semantic surfaces and colors for XLMusic Android.
///
/// Automatically derives from [MusicPalette] so all 10 [ThemeAccent] choices
/// and Day/Night themes stay completely unified with the core app.
@immutable
final class NeonTokens extends ThemeExtension<NeonTokens> {
  const NeonTokens({
    required this.brightness,
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceMuted,
    required this.surfacePressed,
    required this.chrome,
    required this.chromeSolid,
    required this.chromeHairline,
    required this.hairline,
    required this.hairlineStrong,
    required this.ink,
    required this.muted,
    required this.subtle,
    required this.accent,
    required this.accentBright,
    required this.accentInk,
    required this.accentSoft,
    required this.accentSecondary,
    required this.onAccent,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.onDanger,
    required this.shadow,
    required this.scrim,
    required this.trackInactive,
  });

  /// Constructs mobile [NeonTokens] from XLMusic's core [MusicPalette].
  factory NeonTokens.fromPalette(MusicPalette p) {
    final dark = p.isDark;
    final canvas = dark ? const Color(0xff000000) : const Color(0xfff6f8fb);
    final surface = dark ? const Color(0xff11141b) : const Color(0xffffffff);
    final surfaceElevated = dark
        ? const Color(0xff181d27)
        : const Color(0xffffffff);
    final surfaceMuted = dark
        ? const Color(0xff1c222e)
        : const Color(0xffedf1f7);
    final surfacePressed = dark
        ? const Color(0xff252c3b)
        : const Color(0xffe3eaf4);
    final success = dark ? const Color(0xff52d69b) : const Color(0xff138356);
    return NeonTokens(
      brightness: p.brightness,
      canvas: canvas,
      surface: surface,
      surfaceElevated: surfaceElevated,
      surfaceMuted: surfaceMuted,
      surfacePressed: surfacePressed,
      chrome: dark ? const Color(0xd8131720) : const Color(0xe3ffffff),
      chromeSolid: dark ? const Color(0xff131720) : const Color(0xfffafcff),
      chromeHairline: dark ? const Color(0x1fffffff) : const Color(0xffdae3ef),
      hairline: dark ? const Color(0xff222938) : const Color(0xffe4eaf2),
      hairlineStrong: dark ? const Color(0xff343f54) : const Color(0xffcbd6e4),
      ink: dark ? const Color(0xfff4f7fb) : const Color(0xff111b2b),
      muted: dark ? const Color(0xffa9b4c4) : const Color(0xff506177),
      subtle: dark ? const Color(0xff788496) : const Color(0xff75869c),
      accent: p.accent,
      accentBright: p.accentBright,
      accentInk: p.accentInk,
      accentSoft: Color.alphaBlend(
        p.accent.withValues(alpha: dark ? .18 : .14),
        surface,
      ),
      accentSecondary: p.accentSecondary,
      onAccent: p.onAccent,
      success: success,
      successSoft: Color.alphaBlend(
        success.withValues(alpha: dark ? .18 : .12),
        surface,
      ),
      warning: p.accentWarm,
      warningSoft: Color.alphaBlend(
        p.accentWarm.withValues(alpha: dark ? .18 : .12),
        surface,
      ),
      danger: p.danger,
      dangerSoft: Color.alphaBlend(
        p.danger.withValues(alpha: dark ? .18 : .11),
        surface,
      ),
      onDanger: p.onDanger,
      shadow: dark ? const Color(0x88000000) : const Color(0x16111e33),
      scrim: dark ? const Color(0xa6000000) : const Color(0x520e1726),
      trackInactive: dark ? const Color(0xff2b3344) : const Color(0xffd7e0ec),
    );
  }

  final Brightness brightness;
  final Color canvas;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceMuted;
  final Color surfacePressed;
  final Color chrome;
  final Color chromeSolid;
  final Color chromeHairline;
  final Color hairline;
  final Color hairlineStrong;
  final Color ink;
  final Color muted;
  final Color subtle;
  final Color accent;
  final Color accentBright;
  final Color accentInk;
  final Color accentSoft;
  final Color accentSecondary;
  final Color onAccent;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color onDanger;
  final Color shadow;
  final Color scrim;
  final Color trackInactive;

  bool get isDark => brightness == Brightness.dark;

  /// Subtle tinted active background for currently playing track rows.
  Color get activeRowFill =>
      Color.alphaBlend(accent.withValues(alpha: isDark ? .17 : .11), surface);

  /// Border tint for active cards and playing rows.
  Color get activeBorder => accent.withValues(alpha: isDark ? .34 : .28);

  @override
  NeonTokens copyWith({
    Brightness? brightness,
    Color? canvas,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceMuted,
    Color? surfacePressed,
    Color? chrome,
    Color? chromeSolid,
    Color? chromeHairline,
    Color? hairline,
    Color? hairlineStrong,
    Color? ink,
    Color? muted,
    Color? subtle,
    Color? accent,
    Color? accentBright,
    Color? accentInk,
    Color? accentSoft,
    Color? accentSecondary,
    Color? onAccent,
    Color? success,
    Color? successSoft,
    Color? warning,
    Color? warningSoft,
    Color? danger,
    Color? dangerSoft,
    Color? onDanger,
    Color? shadow,
    Color? scrim,
    Color? trackInactive,
  }) => NeonTokens(
    brightness: brightness ?? this.brightness,
    canvas: canvas ?? this.canvas,
    surface: surface ?? this.surface,
    surfaceElevated: surfaceElevated ?? this.surfaceElevated,
    surfaceMuted: surfaceMuted ?? this.surfaceMuted,
    surfacePressed: surfacePressed ?? this.surfacePressed,
    chrome: chrome ?? this.chrome,
    chromeSolid: chromeSolid ?? this.chromeSolid,
    chromeHairline: chromeHairline ?? this.chromeHairline,
    hairline: hairline ?? this.hairline,
    hairlineStrong: hairlineStrong ?? this.hairlineStrong,
    ink: ink ?? this.ink,
    muted: muted ?? this.muted,
    subtle: subtle ?? this.subtle,
    accent: accent ?? this.accent,
    accentBright: accentBright ?? this.accentBright,
    accentInk: accentInk ?? this.accentInk,
    accentSoft: accentSoft ?? this.accentSoft,
    accentSecondary: accentSecondary ?? this.accentSecondary,
    onAccent: onAccent ?? this.onAccent,
    success: success ?? this.success,
    successSoft: successSoft ?? this.successSoft,
    warning: warning ?? this.warning,
    warningSoft: warningSoft ?? this.warningSoft,
    danger: danger ?? this.danger,
    dangerSoft: dangerSoft ?? this.dangerSoft,
    onDanger: onDanger ?? this.onDanger,
    shadow: shadow ?? this.shadow,
    scrim: scrim ?? this.scrim,
    trackInactive: trackInactive ?? this.trackInactive,
  );

  @override
  NeonTokens lerp(ThemeExtension<NeonTokens>? other, double t) {
    if (other is! NeonTokens) return this;
    return NeonTokens(
      brightness: t < 0.5 ? brightness : other.brightness,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      surfacePressed: Color.lerp(surfacePressed, other.surfacePressed, t)!,
      chrome: Color.lerp(chrome, other.chrome, t)!,
      chromeSolid: Color.lerp(chromeSolid, other.chromeSolid, t)!,
      chromeHairline: Color.lerp(chromeHairline, other.chromeHairline, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      hairlineStrong: Color.lerp(hairlineStrong, other.hairlineStrong, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      subtle: Color.lerp(subtle, other.subtle, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentBright: Color.lerp(accentBright, other.accentBright, t)!,
      accentInk: Color.lerp(accentInk, other.accentInk, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      success: Color.lerp(success, other.success, t)!,
      successSoft: Color.lerp(successSoft, other.successSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      trackInactive: Color.lerp(trackInactive, other.trackInactive, t)!,
    );
  }
}

/// Editorial bilingual typography tokens tailored for Android screens.
abstract final class NeonTypography {
  static const List<String> fontFallback = [
    'Noto Sans CJK SC',
    ...musicFontFallback,
  ];

  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  static TextStyle displayLarge(NeonTokens t, {bool compact = false}) =>
      TextStyle(
        color: t.ink,
        fontSize: compact ? 24 : 28,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.65,
        height: 1.18,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle titleLarge(NeonTokens t, {bool compact = false}) =>
      TextStyle(
        color: t.ink,
        fontSize: compact ? 19 : 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        height: 1.24,
        fontFamilyFallback: fontFallback,
      );

  static TextStyle titleMedium(NeonTokens t) => TextStyle(
    color: t.ink,
    fontSize: 17,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.25,
    height: 1.28,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle bodyLarge(NeonTokens t) => TextStyle(
    color: t.ink,
    fontSize: 15,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.15,
    height: 1.34,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle bodyMedium(NeonTokens t) => TextStyle(
    color: t.ink,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.48,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle bodySmall(NeonTokens t) => TextStyle(
    color: t.muted,
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    height: 1.38,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle labelLarge(NeonTokens t) => TextStyle(
    color: t.ink,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
    height: 1.25,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle labelSmall(NeonTokens t) => TextStyle(
    color: t.muted,
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.05,
    height: 1.25,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle tabularCaption(NeonTokens t) => TextStyle(
    color: t.muted,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    fontFeatures: tabular,
    height: 1.2,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle lyricPrimary(
    NeonTokens t, {
    required bool active,
    bool compact = false,
  }) => TextStyle(
    color: active ? t.ink : t.ink.withValues(alpha: t.isDark ? .42 : .36),
    fontSize: compact ? (active ? 21 : 18.5) : (active ? 26 : 22),
    fontWeight: FontWeight.w700,
    letterSpacing: active ? -0.45 : -0.25,
    height: 1.30,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle lyricTranslation(
    NeonTokens t, {
    required bool active,
    bool compact = false,
  }) => TextStyle(
    color: active ? t.muted : t.muted.withValues(alpha: t.isDark ? .48 : .45),
    fontSize: compact ? 13.5 : 15,
    fontWeight: FontWeight.w500,
    height: 1.38,
    fontFamilyFallback: fontFallback,
  );

  static TextStyle lyricReading(
    NeonTokens t, {
    required bool active,
    bool compact = false,
  }) => TextStyle(
    color: active
        ? t.accentInk.withValues(alpha: .88)
        : t.subtle.withValues(alpha: .62),
    fontSize: compact ? 11.5 : 12.5,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.15,
    height: 1.32,
    fontFamilyFallback: fontFallback,
  );
}

/// Builds a complete mobile [ThemeData] layered on top of [musicTheme] with
/// [NeonTokens], tactile mobile button targets, and smooth iOS-like transitions.
ThemeData neonMobileTheme(
  Brightness brightness, [
  ThemeAccent accent = ThemeAccent.sky,
]) {
  final base = musicTheme(brightness, accent);
  final palette =
      base.extension<MusicPalette>() ??
      (brightness == Brightness.dark ? MusicPalette.dark : MusicPalette.light);
  final neon = NeonTokens.fromPalette(palette);

  return base.copyWith(
    extensions: [palette, neon],
    // SliverAppBar otherwise estimates contrast from its transparent fill.
    appBarTheme: base.appBarTheme.copyWith(
      systemOverlayStyle:
          (neon.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemStatusBarContrastEnforced: false,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarContrastEnforced: false,
                systemNavigationBarIconBrightness: neon.isDark
                    ? Brightness.light
                    : Brightness.dark,
              ),
    ),
    scaffoldBackgroundColor: neon.canvas,
    canvasColor: neon.surface,
    dividerColor: neon.hairline,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: NeonPageTransitionsBuilder(),
        TargetPlatform.iOS: NeonPageTransitionsBuilder(),
        TargetPlatform.macOS: NeonPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: neon.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: neon.scrim,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: NeonRadius.topSheet),
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: neon.accent,
        foregroundColor: neon.onAccent,
        disabledBackgroundColor: neon.surfaceMuted,
        disabledForegroundColor: neon.subtle,
        elevation: 0,
        minimumSize: const Size(44, 46),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        shape: const RoundedRectangleBorder(borderRadius: NeonRadius.control),
        textStyle: NeonTypography.labelLarge(neon),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: neon.surface,
        foregroundColor: neon.ink,
        disabledForegroundColor: neon.subtle,
        elevation: 0,
        minimumSize: const Size(44, 46),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        side: BorderSide(color: neon.hairlineStrong),
        shape: const RoundedRectangleBorder(borderRadius: NeonRadius.control),
        textStyle: NeonTypography.labelLarge(neon),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: neon.accentInk,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: const RoundedRectangleBorder(borderRadius: NeonRadius.control),
        textStyle: NeonTypography.labelLarge(neon),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: neon.surfaceMuted,
      isDense: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: NeonRadius.control,
        borderSide: BorderSide(color: neon.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: NeonRadius.control,
        borderSide: BorderSide(color: neon.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: NeonRadius.control,
        borderSide: BorderSide(
          color: neon.accent.withValues(alpha: .78),
          width: 1.4,
        ),
      ),
      hintStyle: TextStyle(
        color: neon.subtle,
        fontSize: 14.5,
        fontFamilyFallback: NeonTypography.fontFallback,
      ),
    ),
  );
}

/// Convenience accessors for Neon design tokens and layout metrics.
extension NeonContext on BuildContext {
  NeonTokens get neon {
    final theme = Theme.of(this);
    return theme.extension<NeonTokens>() ?? NeonTokens.fromPalette(palette);
  }

  NeonLayoutMetrics get neonMetrics => NeonLayoutMetrics.of(this);
}

/// Utility lerp for custom animations using [lerpDouble].
double neonLerp(double a, double b, double t) => lerpDouble(a, b, t) ?? b;
