import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'neon_motion.dart';
import 'neon_navigation.dart';
import 'neon_tokens.dart';

/// Semantic tone for banners, toasts, and inline notices.
enum NeonNoticeTone { info, success, warning, danger }

/// Presents a thumb-friendly rounded bottom sheet with grabber, safe-area
/// insets, keyboard avoidance, and adaptive max height for portrait & landscape.
/// Use [waitForDismissal] when the caller owns a text controller that the
/// outgoing route still needs while the keyboard and sheet are animating out.
Future<T?> showNeonSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool isDismissible = true,
  bool enableDrag = true,
  bool showGrabber = true,
  bool waitForDismissal = false,
  double maxHeightFraction = 0.92,
  Color? backgroundColor,
}) async {
  final t = context.neon;
  Future<Object?>? removed;
  final result = await showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: t.scrim,
    sheetAnimationStyle: AnimationStyle(
      duration: NeonMotion.resolve(
        context,
        NeonMotion.sheet,
        reducedDuration: const Duration(milliseconds: 120),
      ),
      reverseDuration: NeonMotion.resolve(
        context,
        NeonMotion.control,
        reducedDuration: const Duration(milliseconds: 90),
      ),
      curve: NeonMotion.sheetCurve,
      reverseCurve: Curves.easeInCubic,
    ),
    builder: (sheetContext) {
      if (waitForDismissal) {
        removed ??= ModalRoute.of(sheetContext)?.completed;
      }
      final metrics = NeonLayoutMetrics.of(sheetContext);
      final tokens = sheetContext.neon;
      final maxHeight = metrics.height * maxHeightFraction.clamp(0.4, 0.96);
      final maxWidth = metrics.isExpanded
          ? math.min(560.0, metrics.width - 32)
          : double.infinity;
      return Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.only(bottom: metrics.viewInsets.bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: maxHeight,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: backgroundColor ?? tokens.surfaceElevated,
                borderRadius: NeonRadius.topSheet,
                border: Border(
                  top: BorderSide(color: tokens.chromeHairline, width: 0.8),
                  left: BorderSide(color: tokens.chromeHairline, width: 0.5),
                  right: BorderSide(color: tokens.chromeHairline, width: 0.5),
                ),
                boxShadow: [
                  BoxShadow(
                    color: tokens.shadow.withValues(
                      alpha: tokens.isDark ? .62 : .16,
                    ),
                    blurRadius: 32,
                    offset: const Offset(0, -8),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: NeonRadius.topSheet,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showGrabber && !metrics.compactEditor)
                        const NeonSheetGrabber(),
                      Flexible(child: builder(sheetContext)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
  if (removed != null) await removed;
  return result;
}

/// Top pill handle indicating drag-to-dismiss sheets.
class NeonSheetGrabber extends StatelessWidget {
  const NeonSheetGrabber({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Center(
        child: Container(
          width: 38,
          height: 4.5,
          decoration: BoxDecoration(
            color: color ?? t.hairlineStrong,
            borderRadius: BorderRadius.circular(NeonRadius.pill),
          ),
        ),
      ),
    );
  }
}

/// Consistent header for bottom sheets with title, optional subtitle, and actions.
class NeonSheetHeader extends StatelessWidget {
  const NeonSheetHeader({
    required this.title,
    super.key,
    this.subtitle,
    this.leading,
    this.trailing,
    this.showDivider = true,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    if (metrics.compactEditor) return const SizedBox.shrink();
    final pad = metrics.pagePadding;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 6, pad, 12),
          child: Row(
            spacing: 10,
            children: [
              ?leading,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.titleMedium(t),
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t),
                      ),
                    ],
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
        if (showDivider) Divider(height: 1, thickness: 0.8, color: t.hairline),
      ],
    );
  }
}

/// Descriptor for one option inside [NeonActionSheet].
@immutable
final class NeonActionItem {
  const NeonActionItem({
    required this.label,
    required this.icon,
    this.subtitle,
    this.onTap,
    this.destructive = false,
    this.selected = false,
    this.trailing,
  });

  final String label;
  final IconData icon;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool destructive;
  final bool selected;
  final Widget? trailing;
}

/// Shows a one-handed contextual action sheet (tracks, playlists, accounts,
/// queue actions) with an optional preview header.
Future<void> showNeonActionSheet(
  BuildContext context, {
  required List<NeonActionItem> actions,
  Widget? header,
  String? title,
  String? subtitle,
}) => showNeonSheet<void>(
  context,
  builder: (ctx) => NeonActionSheet(
    actions: actions,
    header: header,
    title: title,
    subtitle: subtitle,
  ),
);

/// Scrollable one-handed contextual action sheet widget.
class NeonActionSheet extends StatelessWidget {
  const NeonActionSheet({
    required this.actions,
    super.key,
    this.header,
    this.title,
    this.subtitle,
  });

  final List<NeonActionItem> actions;
  final Widget? header;
  final String? title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) ...[
          Padding(padding: EdgeInsets.fromLTRB(pad, 6, pad, 12), child: header),
          Divider(height: 1, thickness: 0.8, color: t.hairline),
        ] else if (title != null)
          NeonSheetHeader(title: title!, subtitle: subtitle),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in actions) _NeonActionRow(item: item),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _NeonActionRow extends StatelessWidget {
  const _NeonActionRow({required this.item});

  final NeonActionItem item;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final enabled = item.onTap != null;
    final fg = !enabled
        ? t.subtle
        : item.destructive
        ? t.danger
        : item.selected
        ? t.accentInk
        : t.ink;
    final iconBg = !enabled
        ? t.surfaceMuted
        : item.destructive
        ? t.dangerSoft
        : item.selected
        ? t.accentSoft
        : t.surfaceMuted;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: NeonPress(
        enabled: enabled,
        pressedScale: 0.985,
        haptic: item.destructive
            ? NeonHapticKind.medium
            : NeonHapticKind.selection,
        onTap: !enabled
            ? null
            : () {
                Navigator.of(context).pop();
                item.onTap?.call();
              },
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: item.selected ? t.accentSoft.withValues(alpha: .55) : null,
            borderRadius: NeonRadius.control,
          ),
          child: Row(
            spacing: 12,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: Icon(item.icon, size: 20, color: fg),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodyLarge(t).copyWith(color: fg),
                    ),
                    if (item.subtitle != null && item.subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t),
                      ),
                    ],
                  ],
                ),
              ),
              if (item.trailing != null)
                item.trailing!
              else if (item.selected)
                Icon(Icons.check_rounded, size: 20, color: t.accentInk),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mobile-first confirmation & consent sheet (ideal for cache clears, uninstalls,
/// lyric-source domain consent, and AI disclosure confirmations).
Future<bool> showNeonConfirmSheet(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  required String cancelLabel,
  String? message,
  Widget? body,
  bool destructive = false,
  IconData? icon,
}) async {
  final result = await showNeonSheet<bool>(
    context,
    builder: (ctx) {
      final t = ctx.neon;
      final pad = ctx.neonMetrics.pagePadding;
      final accent = destructive ? t.danger : t.accent;
      final accentBg = destructive ? t.dangerSoft : t.accentSoft;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad, 8, pad, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 12,
                      children: [
                        if (icon != null)
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: accentBg,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              icon,
                              size: 21,
                              color: destructive ? t.danger : t.accentInk,
                            ),
                          ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  style: NeonTypography.titleMedium(t),
                                ),
                              ),
                              if (message != null && message.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  message,
                                  style: NeonTypography.bodyMedium(t)
                                      .copyWith(color: t.muted),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (body != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(pad, 14, pad, 4),
                      child: body,
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 18, pad, 16),
            child: Row(
              spacing: 10,
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: Text(
                      cancelLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    style: destructive
                        ? FilledButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: t.onDanger,
                          )
                        : null,
                    onPressed: () {
                      NeonHaptics.trigger(
                        destructive
                            ? NeonHapticKind.medium
                            : NeonHapticKind.light,
                      );
                      Navigator.of(ctx).pop(true);
                    },
                    child: Text(
                      confirmLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
  return result == true;
}

/// Apple Music-inspired expanding progress bar with a 44dp thumb hit zone,
/// zero-jank [ValueListenable] updates, and tabular timestamp readouts.
class NeonScrubber extends StatefulWidget {
  const NeonScrubber({
    required this.position,
    required this.duration,
    required this.onSeek,
    super.key,
    this.buffered,
    this.onScrubPreview,
    this.enabled = true,
    this.showTimestamps = true,
    this.activeColor,
    this.semanticLabel,
  });

  final ValueListenable<Duration> position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final ValueListenable<Duration>? buffered;
  final ValueChanged<Duration>? onScrubPreview;
  final bool enabled;
  final bool showTimestamps;
  final Color? activeColor;
  final String? semanticLabel;

  @override
  State<NeonScrubber> createState() => _NeonScrubberState();
}

class _NeonScrubberState extends State<NeonScrubber> {
  double? _dragFraction;
  bool _atEdgeHaptic = false;

  bool get _canScrub => widget.enabled && widget.duration.inMilliseconds > 0;

  void _updateFromLocalX(double dx, double width) {
    if (!_canScrub || width <= 0) return;
    final next = (dx / width).clamp(0.0, 1.0);
    final hitEdge = next <= 0.001 || next >= 0.999;
    if (hitEdge && !_atEdgeHaptic) {
      NeonHaptics.trigger(NeonHapticKind.selection);
    }
    _atEdgeHaptic = hitEdge;
    setState(() => _dragFraction = next);
    widget.onScrubPreview?.call(
      Duration(milliseconds: (next * widget.duration.inMilliseconds).round()),
    );
  }

  void _commitDrag() {
    final value = _dragFraction;
    if (value == null) return;
    setState(() {
      _dragFraction = null;
      _atEdgeHaptic = false;
    });
    widget.onSeek(
      Duration(milliseconds: (value * widget.duration.inMilliseconds).round()),
    );
  }

  static String _formatClock(Duration d) {
    final clamped = d.isNegative ? Duration.zero : d;
    final totalSeconds = clamped.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final secText = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:$secText';
    }
    return '$minutes:$secText';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final active = widget.activeColor ?? t.accent;
    final dragging = _dragFraction != null;
    final totalMs = widget.duration.inMilliseconds;

    return ValueListenableBuilder<Duration>(
      valueListenable: widget.position,
      builder: (context, pos, _) {
        final liveFraction = totalMs <= 0
            ? 0.0
            : (pos.inMilliseconds / totalMs).clamp(0.0, 1.0);
        final fraction = _dragFraction ?? liveFraction;
        final shownPos = _dragFraction != null
            ? Duration(milliseconds: (fraction * totalMs).round())
            : pos;
        final remaining = widget.duration - shownPos;

        return Semantics(
          slider: true,
          enabled: _canScrub,
          label: widget.semanticLabel,
          value: _formatClock(shownPos),
          increasedValue: _formatClock(
            Duration(
              milliseconds: math.min(totalMs, shownPos.inMilliseconds + 10000),
            ),
          ),
          decreasedValue: _formatClock(
            Duration(
              milliseconds: math.max(0, shownPos.inMilliseconds - 10000),
            ),
          ),
          onIncrease: _canScrub
              ? () => widget.onSeek(
                  Duration(
                    milliseconds: math.min(
                      totalMs,
                      shownPos.inMilliseconds + 10000,
                    ),
                  ),
                )
              : null,
          onDecrease: _canScrub
              ? () => widget.onSeek(
                  Duration(
                    milliseconds: math.max(0, shownPos.inMilliseconds - 10000),
                  ),
                )
              : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final trackHeight = dragging ? 8.5 : 4.2;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: _canScrub
                        ? (d) {
                            NeonHaptics.trigger(NeonHapticKind.selection);
                            _updateFromLocalX(d.localPosition.dx, width);
                          }
                        : null,
                    onTapUp: _canScrub ? (_) => _commitDrag() : null,
                    onHorizontalDragStart: _canScrub
                        ? (d) {
                            NeonHaptics.trigger(NeonHapticKind.selection);
                            _updateFromLocalX(d.localPosition.dx, width);
                          }
                        : null,
                    onHorizontalDragUpdate: _canScrub
                        ? (d) => _updateFromLocalX(d.localPosition.dx, width)
                        : null,
                    onHorizontalDragEnd: _canScrub
                        ? (_) => _commitDrag()
                        : null,
                    onHorizontalDragCancel: _canScrub
                        ? () => setState(() => _dragFraction = null)
                        : null,
                    child: SizedBox(
                      height: 36,
                      child: Center(
                        child: AnimatedContainer(
                          duration: NeonMotion.resolve(
                            context,
                            NeonMotion.quick,
                          ),
                          curve: NeonMotion.easeOut,
                          height: trackHeight,
                          width: width,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: t.trackInactive,
                            borderRadius: BorderRadius.circular(
                              NeonRadius.pill,
                            ),
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (widget.buffered != null && totalMs > 0)
                                ValueListenableBuilder<Duration>(
                                  valueListenable: widget.buffered!,
                                  builder: (context, buf, _) {
                                    final bf = (buf.inMilliseconds / totalMs)
                                        .clamp(0.0, 1.0);
                                    return FractionallySizedBox(
                                      alignment:
                                          AlignmentDirectional.centerStart,
                                      widthFactor: bf,
                                      child: ColoredBox(
                                        color: active.withValues(alpha: .26),
                                      ),
                                    );
                                  },
                                ),
                              FractionallySizedBox(
                                alignment: AlignmentDirectional.centerStart,
                                widthFactor: fraction,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: _canScrub
                                        ? active
                                        : t.subtle.withValues(alpha: .45),
                                    borderRadius: BorderRadius.circular(
                                      NeonRadius.pill,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (widget.showTimestamps)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _formatClock(shownPos),
                      style: NeonTypography.tabularCaption(t)
                          .copyWith(color: dragging ? t.ink : t.muted),
                    ),
                    Text(
                      totalMs > 0 ? '-${_formatClock(remaining)}' : '--:--',
                      style: NeonTypography.tabularCaption(t)
                          .copyWith(color: dragging ? t.ink : t.subtle),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Floating pill status banner with optional action (e.g. Undo / Retry).
class NeonBanner extends StatelessWidget {
  const NeonBanner({
    required this.message,
    super.key,
    this.tone = NeonNoticeTone.info,
    this.actionLabel,
    this.onAction,
    this.icon,
  });

  final String message;
  final NeonNoticeTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final (accent, defaultIcon) = switch (tone) {
      NeonNoticeTone.info => (t.accentInk, Icons.info_outline_rounded),
      NeonNoticeTone.success => (t.success, Icons.check_circle_outline_rounded),
      NeonNoticeTone.warning => (t.warning, Icons.warning_amber_rounded),
      NeonNoticeTone.danger => (t.danger, Icons.error_outline_rounded),
    };

    return NeonFrostedSurface(
      borderRadius: BorderRadius.circular(NeonRadius.lg),
      blurSigma: 18,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        spacing: 10,
        children: [
          Icon(icon ?? defaultIcon, size: 19, color: accent),
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: NeonTypography.bodyMedium(t)
                  .copyWith(fontSize: 13.5, fontWeight: FontWeight.w500),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                foregroundColor: accent,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
        ],
      ),
    );
  }
}

/// Shows a floating Neon toast cleanly above the bottom dock and mini player.
///
/// Automatically respects [NeonDockInset] when [bottomMargin] is omitted.
void showNeonToast(
  BuildContext context,
  String message, {
  NeonNoticeTone tone = NeonNoticeTone.info,
  String? actionLabel,
  VoidCallback? onAction,
  double? bottomMargin,
  Duration duration = const Duration(seconds: 3),
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final inset = NeonDockInset.of(context);
  final resolvedBottom = bottomMargin ?? (inset > 0 ? inset + 10 : 16.0);
  messenger
    ..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: Colors.transparent,
        duration: duration,
        padding: EdgeInsets.zero,
        margin: EdgeInsets.fromLTRB(16, 0, 16, resolvedBottom),
        content: NeonBanner(
          message: message,
          tone: tone,
          actionLabel: actionLabel,
          onAction: onAction == null
              ? null
              : () {
                  messenger.hideCurrentSnackBar();
                  onAction();
                },
        ),
      ),
    );
}
