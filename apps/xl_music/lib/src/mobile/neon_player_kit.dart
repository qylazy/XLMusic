import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../design.dart';
import 'neon_motion.dart';
import 'neon_primitives.dart';
import 'neon_tokens.dart';

/// Hero artwork container for the full-screen Now Playing stage.
///
/// Smoothly spring-scales between resting paused (`0.88x`) and playing (`1.0x`),
/// casts an ambient color halo, and supports horizontal swipe gestures to skip
/// tracks with rubber-band tactile feedback.
class NeonArtworkStage extends StatefulWidget {
  const NeonArtworkStage({
    required this.playing,
    super.key,
    this.artwork,
    this.artworkSeed = 0,
    this.haloColor,
    this.maxSize = 330,
    this.onTap,
    this.onPrevious,
    this.onNext,
    this.trackKey,
  });

  final bool playing;
  final Widget? artwork;
  final int artworkSeed;
  final Color? haloColor;
  final double maxSize;
  final VoidCallback? onTap;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final Object? trackKey;

  @override
  State<NeonArtworkStage> createState() => _NeonArtworkStageState();
}

class _NeonArtworkStageState extends State<NeonArtworkStage> {
  static const _skipThreshold = 68.0;
  double _dragX = 0;
  bool _crossed = false;

  void _onDragUpdate(DragUpdateDetails details) {
    final next = (_dragX + details.delta.dx * 0.78).clamp(-104.0, 104.0);
    final allowed = next < 0
        ? widget.onNext != null
        : widget.onPrevious != null;
    final damped = allowed ? next : next * 0.22;
    final crossed = allowed && damped.abs() >= _skipThreshold;
    if (crossed && !_crossed) NeonHaptics.trigger(NeonHapticKind.light);
    _crossed = crossed;
    setState(() => _dragX = damped);
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (widget.onNext != null &&
        (_dragX <= -_skipThreshold || velocity < -540)) {
      if (!_crossed) NeonHaptics.trigger(NeonHapticKind.light);
      widget.onNext?.call();
    } else if (widget.onPrevious != null &&
        (_dragX >= _skipThreshold || velocity > 540)) {
      if (!_crossed) NeonHaptics.trigger(NeonHapticKind.light);
      widget.onPrevious?.call();
    }
    setState(() {
      _dragX = 0;
      _crossed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final halo = widget.haloColor ?? t.accent;
    final scale = reduced ? 0.96 : (widget.playing ? 1.0 : 0.88);

    return LayoutBuilder(
      builder: (context, constraints) {
        final side = math
            .min(
              widget.maxSize,
              math.min(constraints.maxWidth, constraints.maxHeight),
            )
            .clamp(120.0, widget.maxSize);

        return Center(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onHorizontalDragUpdate:
                reduced || (widget.onNext == null && widget.onPrevious == null)
                ? null
                : _onDragUpdate,
            onHorizontalDragEnd:
                reduced || (widget.onNext == null && widget.onPrevious == null)
                ? null
                : _onDragEnd,
            onHorizontalDragCancel: () => setState(() {
              _dragX = 0;
              _crossed = false;
            }),
            child: AnimatedScale(
              scale: scale,
              duration: NeonMotion.resolve(context, NeonMotion.artwork),
              curve: widget.playing
                  ? NeonMotion.springSoft
                  : NeonMotion.easeOut,
              child: AnimatedContainer(
                duration: _dragX == 0
                    ? NeonMotion.resolve(context, NeonMotion.release)
                    : Duration.zero,
                curve: NeonMotion.springSoft,
                transform: Matrix4.translationValues(
                  reduced ? 0 : _dragX * 0.55,
                  0,
                  0,
                ),
                width: side,
                height: side,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: halo.withValues(
                        alpha: widget.playing
                            ? (t.isDark ? .34 : .24)
                            : (t.isDark ? .14 : .10),
                      ),
                      blurRadius: widget.playing ? 38 : 20,
                      spreadRadius: widget.playing ? -4 : -8,
                      offset: Offset(0, widget.playing ? 16 : 8),
                    ),
                    BoxShadow(
                      color: t.shadow.withValues(alpha: t.isDark ? .55 : .14),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: AnimatedSwitcher(
                  duration: NeonMotion.resolve(context, NeonMotion.control),
                  switchInCurve: NeonMotion.easeOut,
                  switchOutCurve: Curves.easeInCubic,
                  child: KeyedSubtree(
                    key: ValueKey(widget.trackKey ?? widget.artworkSeed),
                    child: NeonArtwork(
                      image: widget.artwork,
                      seed: widget.artworkSeed,
                      size: side,
                      radius: 22,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Mobile lyric line widget supporting reading/pronunciation (Pinyin, Jyutping,
/// Romaji), word-by-word highlight injection via [primaryChild], translation,
/// browsing timestamp cue, and tap-to-seek feedback.
class NeonLyricLineTile extends StatelessWidget {
  const NeonLyricLineTile({
    required this.active,
    super.key,
    this.primaryText,
    this.primaryChild,
    this.readingText,
    this.translationText,
    this.timestampText,
    this.past = false,
    this.compact = false,
    this.textAlign = TextAlign.start,
    this.onTap,
  }) : assert(primaryText != null || primaryChild != null);

  final bool active;
  final String? primaryText;

  /// Optional custom primary widget (for example, XLMusic's `WordLyricText`).
  final Widget? primaryChild;
  final String? readingText;
  final String? translationText;
  final String? timestampText;
  final bool past;
  final bool compact;
  final TextAlign textAlign;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final align = switch (textAlign) {
      TextAlign.center => CrossAxisAlignment.center,
      TextAlign.end || TextAlign.right => CrossAxisAlignment.end,
      _ => CrossAxisAlignment.start,
    };
    final scaleAlignment = switch (textAlign) {
      TextAlign.center => Alignment.center,
      TextAlign.end || TextAlign.right => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };

    final primaryStyle =
        NeonTypography.lyricPrimary(
          t,
          active: active,
          compact: compact,
        ).copyWith(
          color: active
              ? t.ink
              : t.ink.withValues(
                  alpha: past ? (t.isDark ? .34 : .30) : (t.isDark ? .48 : .42),
                ),
        );

    final content = AnimatedScale(
      scale: reduced || active ? 1.0 : 0.94,
      alignment: scaleAlignment,
      duration: NeonMotion.resolve(context, NeonMotion.control),
      curve: NeonMotion.emphasized,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 12,
          vertical: compact ? 8 : 11,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: align,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (readingText != null &&
                      readingText!.trim().isNotEmpty) ...[
                    Text(
                      readingText!,
                      textAlign: textAlign,
                      style: NeonTypography.lyricReading(
                        t,
                        active: active,
                        compact: compact,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  DefaultTextStyle(
                    style: primaryStyle,
                    textAlign: textAlign,
                    child:
                        primaryChild ??
                        Text(primaryText!, textAlign: textAlign),
                  ),
                  if (translationText != null &&
                      translationText!.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      translationText!,
                      textAlign: textAlign,
                      style: NeonTypography.lyricTranslation(
                        t,
                        active: active,
                        compact: compact,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (timestampText != null && timestampText!.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8, top: 4),
                child: Text(
                  timestampText!,
                  style: NeonTypography.tabularCaption(t).copyWith(
                    color: active ? t.accentInk : t.subtle,
                    fontSize: 11.5,
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (onTap == null) return content;
    return NeonPress(
      onTap: onTap,
      pressedScale: 0.985,
      haptic: NeonHapticKind.selection,
      child: content,
    );
  }
}

/// Visual lifecycle phase for [NeonQrCard].
enum NeonQrPhase {
  loading,
  ready,
  scanned,
  verifying,
  needsSecurityCheck,
  verified,
  expired,
  error,
}

/// One step in the Android one-phone QR login guidance rail.
@immutable
final class NeonQrStep {
  const NeonQrStep({
    required this.label,
    this.done = false,
    this.active = false,
  });

  final String label;
  final bool done;
  final bool active;
}

/// Mobile-first QR authorization card engineered for Android's one-phone flow
/// (Save QR -> Switch to 3rd-party App -> Auto-verify on resume) as well as
/// QR scanning from a second device.
class NeonQrCard extends StatelessWidget {
  const NeonQrCard({
    required this.platformTitle,
    required this.phase,
    required this.statusText,
    super.key,
    this.platformIcon,
    this.qrWidget,
    this.steps = const [],
    this.primaryActionLabel,
    this.primaryActionIcon,
    this.onPrimaryAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.crossDeviceLabel,
    this.onShowCrossDevice,
    this.onRefresh,
    this.refreshLabel,
    this.qrSize = 212,
  });

  final String platformTitle;
  final Widget? platformIcon;
  final NeonQrPhase phase;
  final String statusText;
  final Widget? qrWidget;
  final List<NeonQrStep> steps;
  final String? primaryActionLabel;
  final IconData? primaryActionIcon;
  final VoidCallback? onPrimaryAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final String? crossDeviceLabel;
  final VoidCallback? onShowCrossDevice;
  final VoidCallback? onRefresh;
  final String? refreshLabel;
  final double qrSize;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final blockedOverlay = switch (phase) {
      NeonQrPhase.loading ||
      NeonQrPhase.verifying ||
      NeonQrPhase.verified ||
      NeonQrPhase.expired ||
      NeonQrPhase.error => true,
      _ => false,
    };
    final statusTone = switch (phase) {
      NeonQrPhase.verified => NeonStatusTone.success,
      NeonQrPhase.scanned || NeonQrPhase.verifying => NeonStatusTone.accent,
      NeonQrPhase.needsSecurityCheck ||
      NeonQrPhase.expired => NeonStatusTone.warning,
      NeonQrPhase.error => NeonStatusTone.danger,
      _ => NeonStatusTone.neutral,
    };

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(NeonRadius.xl),
        border: Border.all(color: t.hairline, width: 0.9),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 10,
            children: [
              ?platformIcon,
              Expanded(
                child: Text(
                  platformTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.titleMedium(t),
                ),
              ),
              NeonStatusPill(
                label: statusText,
                tone: statusTone,
                showDot:
                    phase == NeonQrPhase.ready ||
                    phase == NeonQrPhase.scanned ||
                    phase == NeonQrPhase.verifying,
                compact: true,
              ),
            ],
          ),
          if (steps.isNotEmpty) ...[
            const SizedBox(height: 14),
            _QrStepRail(steps: steps),
          ],
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final effectiveQr = math.min(
                qrSize,
                math.max(140.0, constraints.maxWidth - 36),
              );
              return Center(
                child: Container(
                  width: effectiveQr + 32,
                  height: effectiveQr + 32,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: t.hairlineStrong, width: 0.8),
                    boxShadow: [
                      BoxShadow(
                        color: t.shadow.withValues(alpha: t.isDark ? .42 : .10),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (qrWidget != null)
                        Opacity(
                          opacity: blockedOverlay ? 0.16 : 1.0,
                          child: SizedBox.square(
                            dimension: effectiveQr,
                            child: qrWidget,
                          ),
                        ),
                      if (blockedOverlay)
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 10,
                          children: [
                            if (phase == NeonQrPhase.loading ||
                                phase == NeonQrPhase.verifying)
                              reduced
                                  ? Icon(
                                      Icons.sync_rounded,
                                      size: 32,
                                      color: t.accentInk,
                                    )
                                  : SizedBox.square(
                                      dimension: 30,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.6,
                                        color: t.accentInk,
                                      ),
                                    )
                            else if (phase == NeonQrPhase.verified)
                              Icon(
                                Icons.check_circle_rounded,
                                size: 44,
                                color: t.success,
                              )
                            else if (phase == NeonQrPhase.expired)
                              Icon(
                                Icons.schedule_rounded,
                                size: 38,
                                color: t.warning,
                              )
                            else
                              Icon(
                                Icons.error_outline_rounded,
                                size: 38,
                                color: t.danger,
                              ),
                            Text(
                              statusText,
                              textAlign: TextAlign.center,
                              style: NeonTypography.labelLarge(t)
                                  .copyWith(color: const Color(0xff142030)),
                            ),
                            if ((phase == NeonQrPhase.expired ||
                                    phase == NeonQrPhase.error) &&
                                onRefresh != null &&
                                refreshLabel != null)
                              NeonPillButton(
                                label: refreshLabel!,
                                icon: Icons.refresh_rounded,
                                compact: true,
                                onPressed: onRefresh,
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          if (primaryActionLabel != null && onPrimaryAction != null) ...[
            const SizedBox(height: 18),
            NeonPillButton(
              label: primaryActionLabel!,
              icon: primaryActionIcon,
              expanded: true,
              loading: phase == NeonQrPhase.verifying,
              onPressed:
                  phase == NeonQrPhase.ready ||
                      phase == NeonQrPhase.scanned ||
                      phase == NeonQrPhase.needsSecurityCheck
                  ? onPrimaryAction
                  : null,
            ),
          ],
          if ((secondaryActionLabel != null && onSecondaryAction != null) ||
              (crossDeviceLabel != null && onShowCrossDevice != null)) ...[
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (secondaryActionLabel != null && onSecondaryAction != null)
                  NeonPillButton(
                    label: secondaryActionLabel!,
                    tone: NeonButtonTone.secondary,
                    compact: true,
                    onPressed: onSecondaryAction,
                  ),
                if (crossDeviceLabel != null && onShowCrossDevice != null)
                  NeonPillButton(
                    label: crossDeviceLabel!,
                    icon: Icons.qr_code_scanner_rounded,
                    tone: NeonButtonTone.tonal,
                    compact: true,
                    onPressed: onShowCrossDevice,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _QrStepRail extends StatelessWidget {
  const _QrStepRail({required this.steps});

  final List<NeonQrStep> steps;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: t.surfaceMuted,
        borderRadius: BorderRadius.circular(NeonRadius.md),
      ),
      child: Row(
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 5,
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: steps[i].done
                          ? t.success
                          : steps[i].active
                          ? t.accent
                          : t.hairlineStrong,
                    ),
                    child: steps[i].done
                        ? const Icon(
                            Icons.check_rounded,
                            size: 12,
                            color: Colors.white,
                          )
                        : Text(
                            '${i + 1}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: NeonTypography.tabular,
                              color: steps[i].active ? t.onAccent : t.ink,
                            ),
                          ),
                  ),
                  Flexible(
                    child: Text(
                      steps[i].label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.labelSmall(t).copyWith(
                        fontSize: 11,
                        color: steps[i].active || steps[i].done
                            ? t.ink
                            : t.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (i < steps.length - 1)
              Icon(Icons.chevron_right_rounded, size: 14, color: t.subtle),
          ],
        ],
      ),
    );
  }
}

/// Truthful metric & progress meter for XL Sense readiness, AI token budgets,
/// local audio analysis, and cache breakdowns.
class NeonProgressMeter extends StatelessWidget {
  const NeonProgressMeter({
    required this.label,
    required this.valueLabel,
    required this.fraction,
    super.key,
    this.caption,
    this.tone = NeonStatusTone.accent,
  });

  final String label;
  final String valueLabel;
  final double fraction;
  final String? caption;
  final NeonStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final clamped = fraction.clamp(0.0, 1.0);
    final fill = switch (tone) {
      NeonStatusTone.accent => t.accent,
      NeonStatusTone.success => t.success,
      NeonStatusTone.warning => t.warning,
      NeonStatusTone.danger => t.danger,
      NeonStatusTone.neutral => t.muted,
    };

    return Semantics(
      label: '$label, $valueLabel',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.labelLarge(t).copyWith(fontSize: 13.5),
                ),
              ),
              Text(
                valueLabel,
                style: NeonTypography.tabularCaption(t)
                    .copyWith(color: t.ink, fontSize: 12.5),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 6,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(NeonRadius.pill),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: t.trackInactive),
                  AnimatedFractionallySizedBox(
                    duration: NeonMotion.resolve(context, NeonMotion.control),
                    curve: NeonMotion.emphasized,
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: clamped,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(NeonRadius.pill),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (caption != null && caption!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              caption!,
              style: NeonTypography.bodySmall(t)
                  .copyWith(fontSize: 11.5, color: t.subtle),
            ),
          ],
        ],
      ),
    );
  }
}

/// Tactile horizontal color-orb selector for XLMusic's 10 [ThemeAccent] themes.
class NeonAccentPicker extends StatelessWidget {
  const NeonAccentPicker({
    required this.selected,
    required this.onSelect,
    required this.labelOf,
    super.key,
    this.values = ThemeAccent.values,
  });

  final ThemeAccent selected;
  final ValueChanged<ThemeAccent> onSelect;
  final String Function(ThemeAccent accent) labelOf;
  final List<ThemeAccent> values;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: 10,
        children: [
          for (final accent in values)
            _AccentOrb(
              accent: accent,
              label: labelOf(accent),
              selected: accent == selected,
              ringColor: t.ink,
              onTap: () => onSelect(accent),
            ),
        ],
      ),
    );
  }
}

class _AccentOrb extends StatelessWidget {
  const _AccentOrb({
    required this.accent,
    required this.label,
    required this.selected,
    required this.ringColor,
    required this.onTap,
  });

  final ThemeAccent accent;
  final String label;
  final bool selected;
  final Color ringColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final fill = accent.color;
    final checkColor = fill.computeLuminance() > 0.45
        ? const Color(0xff101c28)
        : Colors.white;
    return NeonPress(
      onTap: onTap,
      pressedScale: 0.90,
      haptic: NeonHapticKind.selection,
      selected: selected,
      semanticsLabel: label,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          AnimatedContainer(
            duration: NeonMotion.resolve(context, NeonMotion.quick),
            curve: NeonMotion.easeOut,
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? ringColor : Colors.transparent,
                width: 2,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fill,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.black.withValues(alpha: .12),
                  width: 0.6,
                ),
              ),
              child: selected
                  ? Icon(Icons.check_rounded, size: 17, color: checkColor)
                  : null,
            ),
          ),
          Text(
            label,
            style: NeonTypography.labelSmall(t)
                .copyWith(fontSize: 10.5, color: selected ? t.ink : t.muted),
          ),
        ],
      ),
    );
  }
}

/// Live WYSIWYG preview card for Android System Floating Lyrics and Mini Island
/// settings, showing real font size, color, alignment, opacity, and island pill.
class NeonOverlayPreview extends StatelessWidget {
  const NeonOverlayPreview({
    required this.lyricLine,
    super.key,
    this.translationLine,
    this.trackMeta,
    this.showIsland = true,
    this.showFloatingLyrics = true,
    this.showTrackInfo = false,
    this.locked = false,
    this.textColor = Colors.white,
    this.fontSize = 18,
    this.backgroundOpacity = 0.72,
    this.textAlign = TextAlign.center,
    this.islandTitle,
    this.lockedLabel,
  });

  final String lyricLine;
  final String? translationLine;
  final String? trackMeta;
  final bool showIsland;
  final bool showFloatingLyrics;
  final bool showTrackInfo;
  final bool locked;
  final Color textColor;
  final double fontSize;
  final double backgroundOpacity;
  final TextAlign textAlign;
  final String? islandTitle;
  final String? lockedLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final clampedSize = fontSize.clamp(13.0, 28.0);
    final bgAlpha = backgroundOpacity.clamp(0.0, 1.0);
    final align = switch (textAlign) {
      TextAlign.start || TextAlign.left => CrossAxisAlignment.start,
      TextAlign.end || TextAlign.right => CrossAxisAlignment.end,
      _ => CrossAxisAlignment.center,
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(NeonRadius.xl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: t.isDark
              ? const [Color(0xff141c2b), Color(0xff0b0f17)]
              : const [Color(0xffdce7f6), Color(0xffeef3fb)],
        ),
        border: Border.all(color: t.hairline, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            children: [
              Icon(
                Icons.music_note_rounded,
                size: 14,
                color: t.ink.withValues(alpha: .65),
              ),
              Expanded(
                child: Center(
                  child: AnimatedOpacity(
                    opacity: showIsland ? 1.0 : 0.25,
                    duration: NeonMotion.resolve(context, NeonMotion.quick),
                    child: Container(
                      height: 26,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xff0b0d12),
                        borderRadius: BorderRadius.circular(NeonRadius.pill),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: .14),
                          width: 0.6,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 7,
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 13,
                            color: t.accent,
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 140),
                            child: Text(
                              islandTitle ?? lyricLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                fontFamilyFallback: NeonTypography.fontFallback,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Icon(
                Icons.layers_outlined,
                size: 14,
                color: t.ink.withValues(alpha: .65),
              ),
            ],
          ),
          AnimatedOpacity(
            opacity: showFloatingLyrics ? 1.0 : 0.28,
            duration: NeonMotion.resolve(context, NeonMotion.quick),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: bgAlpha),
                borderRadius: BorderRadius.circular(NeonRadius.md),
                border: Border.all(
                  color: locked
                      ? t.warning.withValues(alpha: .45)
                      : Colors.white.withValues(alpha: bgAlpha > .1 ? .14 : .0),
                  width: 0.8,
                ),
              ),
              child: Column(
                crossAxisAlignment: align,
                mainAxisSize: MainAxisSize.min,
                spacing: 3,
                children: [
                  if (showTrackInfo &&
                      trackMeta != null &&
                      trackMeta!.isNotEmpty)
                    Text(
                      trackMeta!,
                      textAlign: textAlign,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor.withValues(alpha: .74),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        fontFamilyFallback: NeonTypography.fontFallback,
                      ),
                    ),
                  Text(
                    lyricLine,
                    textAlign: textAlign,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: textColor,
                      fontSize: clampedSize,
                      fontWeight: FontWeight.w700,
                      height: 1.28,
                      shadows: bgAlpha < 0.25
                          ? [
                              Shadow(
                                color: Colors.black.withValues(alpha: .65),
                                blurRadius: 6,
                              ),
                            ]
                          : null,
                      fontFamilyFallback: NeonTypography.fontFallback,
                    ),
                  ),
                  if (translationLine != null && translationLine!.isNotEmpty)
                    Text(
                      translationLine!,
                      textAlign: textAlign,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor.withValues(alpha: .82),
                        fontSize: math.max(11.5, clampedSize * 0.68),
                        fontWeight: FontWeight.w500,
                        fontFamilyFallback: NeonTypography.fontFallback,
                      ),
                    ),
                  if (locked && lockedLabel != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          Icon(
                            Icons.lock_outline_rounded,
                            size: 11.5,
                            color: t.warning,
                          ),
                          Text(
                            lockedLabel!,
                            style: TextStyle(
                              color: t.warning,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              fontFamilyFallback: NeonTypography.fontFallback,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
