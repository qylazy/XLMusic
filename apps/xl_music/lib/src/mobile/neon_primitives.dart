import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../design.dart';
import 'neon_motion.dart';
import 'neon_tokens.dart';
import 'track_art_android.dart';

/// Visual tones for [NeonPillButton].
enum NeonButtonTone { primary, tonal, secondary, ghost, danger }

/// Semantic tones for [NeonStatusPill].
enum NeonStatusTone { neutral, accent, success, warning, danger }

/// Tactile square artwork vessel with optional real cover widget/provider,
/// deterministic [RecordArt] fallback, subtle inner rim for OLED contrast, and
/// optional platform corner badge.
class NeonArtwork extends StatelessWidget {
  const NeonArtwork({
    super.key,
    this.image,
    this.imageProvider,
    this.seed = 0,
    this.size = 48,
    this.radius,
    this.elevated = false,
    this.cornerBadge,
    this.overlay,
  });

  /// Custom pre-built cover widget (e.g. `TrackArt` or cached `Image`).
  final Widget? image;

  /// Optional [ImageProvider] when callers pass raw providers directly.
  final ImageProvider? imageProvider;

  /// Stable seed for a locally generated cover.
  final int seed;
  final double size;
  final double? radius;
  final bool elevated;
  final Widget? cornerBadge;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final r = radius ?? (size >= 140 ? 18.0 : (size >= 72 ? 14.0 : 10.0));
    final borderRadius = BorderRadius.circular(r);

    Widget placeholder() => AndroidTrackPlaceholderArt.fromSeed(
      seed: seed,
      size: size,
      borderRadius: borderRadius,
    );
    Widget content;
    if (image != null) {
      content = SizedBox.square(dimension: size, child: image);
    } else if (imageProvider != null) {
      content = Image(
        image: imageProvider!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => placeholder(),
      );
    } else {
      content = placeholder();
    }

    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: elevated
              ? [
                  BoxShadow(
                    color: t.shadow.withValues(alpha: t.isDark ? .52 : .18),
                    blurRadius: size * 0.20,
                    spreadRadius: -size * 0.04,
                    offset: Offset(0, size * 0.07),
                  ),
                ]
              : null,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ClipRRect(
              borderRadius: borderRadius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  content,
                  ?overlay,
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: borderRadius,
                        border: Border.all(
                          color: t.ink.withValues(alpha: t.isDark ? .14 : .08),
                          width: 0.7,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (cornerBadge != null)
              PositionedDirectional(
                end: -3,
                bottom: -3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.surfaceElevated,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: t.canvas, width: 1.5),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(1.5),
                    child: cornerBadge,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// iOS-style collapsible editorial header built on [SliverAppBar] with a
/// smooth frosted backdrop and hairline divider when scrolled.
class NeonSliverHeader extends StatelessWidget {
  const NeonSliverHeader({
    required this.title,
    super.key,
    this.subtitle,
    this.leading,
    this.actions = const [],
    this.bottom,
    this.pinned = true,
    this.floating = false,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;
  final PreferredSizeWidget? bottom;
  final bool pinned;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final scaleFactor = metrics.textScale.clamp(1.0, 1.55);
    final expanded = metrics.isLowHeight
        ? 58.0
        : ((subtitle != null ? 102.0 : 86.0) * (0.65 + 0.35 * scaleFactor));

    return SliverAppBar(
      pinned: pinned,
      floating: floating,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      automaticallyImplyLeading: false,
      leading: leading,
      leadingWidth: leading == null ? 0 : 52,
      titleSpacing: leading == null ? pad : 4,
      expandedHeight: expanded + (bottom?.preferredSize.height ?? 0),
      toolbarHeight: 54,
      actions: [
        ...actions,
        SizedBox(width: math.max(4, pad - 8)),
      ],
      bottom: bottom,
      flexibleSpace: LayoutBuilder(
        builder: (context, constraints) {
          final minH =
              54 + metrics.padding.top + (bottom?.preferredSize.height ?? 0);
          final maxH =
              expanded +
              metrics.padding.top +
              (bottom?.preferredSize.height ?? 0);
          final span = math.max(1.0, maxH - minH);
          final collapseT = (1.0 - ((constraints.maxHeight - minH) / span))
              .clamp(0.0, 1.0);
          final showBackdrop = collapseT > 0.12;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (showBackdrop)
                NeonFrostedSurface(
                  borderRadius: BorderRadius.zero,
                  blurSigma: 20,
                  shadows: const [],
                  borderColor: Colors.transparent,
                  color:
                      (NeonMotion.reduced(context) ? t.chromeSolid : t.chrome)
                          .withValues(alpha: collapseT.clamp(0.0, 1.0)),
                  child: const SizedBox.expand(),
                ),
              if (collapseT > 0.75)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Divider(
                    height: 0.8,
                    thickness: 0.8,
                    color: t.hairline.withValues(
                      alpha: ((collapseT - 0.75) / 0.25).clamp(0.0, 1.0),
                    ),
                  ),
                ),
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: bottom?.preferredSize.height ?? 0,
                  ),
                  child: Stack(
                    children: [
                      // Collapsed inline title
                      Positioned.fill(
                        child: Opacity(
                          opacity: ((collapseT - 0.55) / 0.45).clamp(0.0, 1.0),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Padding(
                              padding: EdgeInsetsDirectional.only(
                                start: leading == null ? pad : 56,
                                end: math.max(pad, actions.length * 46.0 + pad),
                              ),
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NeonTypography.titleMedium(t),
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Expanded editorial title
                      if (collapseT < 0.85)
                        PositionedDirectional(
                          start: pad,
                          end: pad,
                          bottom: 8,
                          child: Opacity(
                            opacity: (1.0 - collapseT * 1.45).clamp(0.0, 1.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Semantics(
                                  header: true,
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: NeonTypography.displayLarge(
                                      t,
                                      compact: metrics.isCompact,
                                    ),
                                  ),
                                ),
                                if (subtitle != null &&
                                    subtitle!.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: NeonTypography.bodySmall(t),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Lightweight pinned header for subpages and non-sliver views.
class NeonPageHeader extends StatelessWidget {
  const NeonPageHeader({
    required this.title,
    super.key,
    this.subtitle,
    this.onBack,
    this.backTooltip,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final String? backTooltip;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        onBack != null ? math.max(6, pad - 10) : pad,
        8,
        pad,
        8,
      ),
      child: Row(
        spacing: 6,
        children: [
          if (onBack != null)
            NeonIconPill(
              icon: Icons.arrow_back_ios_new_rounded,
              iconSize: 18,
              tooltip: backTooltip,
              onPressed: onBack,
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: onBack != null
                        ? NeonTypography.titleLarge(
                            t,
                            compact: metrics.isCompact,
                          )
                        : NeonTypography.displayLarge(
                            t,
                            compact: metrics.isCompact,
                          ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.bodySmall(t),
                  ),
                ],
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// Editorial section heading with optional numeric count and action trigger.
class NeonSectionHeader extends StatelessWidget {
  const NeonSectionHeader({
    required this.title,
    super.key,
    this.countLabel,
    this.actionLabel,
    this.onAction,
    this.padding,
  });

  final String title;
  final String? countLabel;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    return Padding(
      padding: padding ?? EdgeInsets.fromLTRB(pad, 16, pad, 8),
      child: Row(
        children: [
          Expanded(
            child: Row(
              spacing: 8,
              children: [
                Flexible(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.titleMedium(t),
                    ),
                  ),
                ),
                if (countLabel != null && countLabel!.isNotEmpty)
                  Text(countLabel!, style: NeonTypography.tabularCaption(t)),
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            NeonPress(
              onTap: onAction,
              haptic: NeonHapticKind.selection,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: [
                    Text(
                      actionLabel!,
                      style: NeonTypography.labelLarge(t)
                          .copyWith(color: t.accentInk, fontSize: 13.5),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: t.accentInk,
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

/// iOS inset-grouped card container with automatic indented hairline dividers.
class NeonGroupCard extends StatelessWidget {
  const NeonGroupCard({
    required this.children,
    super.key,
    this.title,
    this.footer,
    this.dividerIndent = 56,
    this.padding,
  });

  final List<Widget> children;
  final String? title;
  final String? footer;
  final double dividerIndent;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Padding(
      padding: padding ?? EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null && title!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
              child: Semantics(
                header: true,
                child: Text(
                  title!,
                  style: NeonTypography.labelSmall(t)
                      .copyWith(fontSize: 12.5, color: t.muted),
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: t.surface,
              borderRadius: NeonRadius.card,
              border: Border.all(color: t.hairline, width: 0.8),
              boxShadow: t.isDark
                  ? null
                  : [
                      BoxShadow(
                        color: t.shadow.withValues(alpha: .05),
                        blurRadius: 16,
                        spreadRadius: -4,
                        offset: const Offset(0, 4),
                      ),
                    ],
            ),
            child: ClipRRect(
              borderRadius: NeonRadius.card,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    children[i],
                    if (i < children.length - 1)
                      Divider(
                        height: 0.7,
                        thickness: 0.7,
                        indent: dividerIndent,
                        color: t.hairline,
                      ),
                  ],
                ],
              ),
            ),
          ),
          if (footer != null && footer!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 7, 6, 0),
              child: Text(
                footer!,
                style: NeonTypography.bodySmall(t)
                    .copyWith(fontSize: 12, color: t.subtle),
              ),
            ),
        ],
      ),
    );
  }
}

/// Tactile grouped list row for Settings, Accounts, Plugins, and Sense panels.
/// Gracefully handles long bilingual text and large accessibility font scales.
class NeonListRow extends StatelessWidget {
  const NeonListRow({
    required this.title,
    super.key,
    this.subtitle,
    this.valueText,
    this.icon,
    this.iconColor,
    this.leading,
    this.trailing,
    this.showChevron = false,
    this.destructive = false,
    this.enabled = true,
    this.onTap,
    this.stackedBottom,
  });

  final String title;
  final String? subtitle;
  final String? valueText;
  final IconData? icon;
  final Color? iconColor;
  final Widget? leading;
  final Widget? trailing;
  final bool showChevron;
  final bool destructive;
  final bool enabled;
  final VoidCallback? onTap;
  final Widget? stackedBottom;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final fg = !enabled
        ? t.subtle
        : destructive
        ? t.danger
        : t.ink;
    final badgeFg = !enabled
        ? t.subtle
        : destructive
        ? t.danger
        : (iconColor ?? t.accentInk);
    final badgeBg = !enabled
        ? t.surfaceMuted
        : destructive
        ? t.dangerSoft
        : (iconColor != null
              ? iconColor!.withValues(alpha: t.isDark ? .18 : .12)
              : t.accentSoft);

    final value = valueText;
    final metrics = context.neonMetrics;
    // At large text sizes a second column can leave just a few characters
    // for the setting name. Use the subtitle column for longer values.
    final stackValue =
        value != null &&
        value.runes.length > 3 &&
        (metrics.isCompact || metrics.isLargeText || trailing != null);
    final valueStyle = NeonTypography.bodySmall(t).copyWith(color: t.muted);
    final stackStatus =
        trailing != null &&
        (metrics.isCompact || metrics.isLargeText) &&
        (showChevron ||
            trailing is NeonStatusPill ||
            trailing is TextButton ||
            trailing is NeonPillButton);
    final row = Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            spacing: 12,
            children: [
              if (leading != null)
                leading!
              else if (icon != null)
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 18, color: badgeFg),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: metrics.isLargeText ? null : 2,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodyLarge(t)
                          .copyWith(color: fg, fontSize: 14.5),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: metrics.isLargeText ? null : 3,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t),
                      ),
                    ],
                    if (stackValue) ...[
                      const SizedBox(height: 2),
                      Text(
                        value,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: valueStyle,
                      ),
                    ],
                    if (stackStatus) ...[const SizedBox(height: 6), trailing!],
                  ],
                ),
              ),
              if (!stackValue && value != null && value.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 132),
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: valueStyle,
                  ),
                ),
              if (!stackStatus) ?trailing,
              if (showChevron)
                Icon(Icons.chevron_right_rounded, size: 20, color: t.subtle),
            ],
          ),
          if (stackedBottom != null) ...[
            const SizedBox(height: 10),
            stackedBottom!,
          ],
        ],
      ),
    );

    if (onTap == null) return row;
    return NeonPress(
      enabled: enabled,
      onTap: onTap,
      pressedScale: 0.992,
      haptic: NeonHapticKind.selection,
      child: row,
    );
  }
}

/// Segment descriptor for [NeonSegmentedControl].
@immutable
final class NeonSegment<T> {
  const NeonSegment({
    required this.value,
    required this.label,
    this.icon,
    this.badge,
  });

  final T value;
  final String label;
  final IconData? icon;
  final String? badge;
}

/// Fluid pill segmented control with spring-animated selection indicator.
/// Automatically switches to horizontal scrolling when text is wide or scaled.
class NeonSegmentedControl<T> extends StatelessWidget {
  const NeonSegmentedControl({
    required this.segments,
    required this.selected,
    required this.onChanged,
    super.key,
    this.expand = true,
  });

  final List<NeonSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    assert(segments.isNotEmpty);
    final t = context.neon;
    final scaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final selectedIndex = math.max(
      0,
      segments.indexWhere((s) => s.value == selected),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final style = NeonTypography.labelLarge(t).copyWith(fontSize: 13);
        final widths = <double>[];
        for (final seg in segments) {
          final painter = TextPainter(
            text: TextSpan(text: seg.label, style: style),
            textDirection: textDirection,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          var w = painter.width.ceilToDouble() + 26;
          painter.dispose();
          if (seg.icon != null) w += 20;
          if (seg.badge != null) w += 26;
          widths.add(w);
        }

        final naturalTotal = widths.fold<double>(0, (a, b) => a + b);
        // Container includes the decoration border in its effective padding.
        const borderWidth = .7;
        final available = constraints.hasBoundedWidth
            ? math.max(0.0, constraints.maxWidth - 2 * (4 + borderWidth))
            : naturalTotal;
        final equalWidth = segments.isEmpty ? 0.0 : available / segments.length;
        final fitsEqual =
            expand &&
            constraints.hasBoundedWidth &&
            widths.every((w) => w <= equalWidth + 1);

        final resolvedWidths = fitsEqual
            ? List<double>.filled(segments.length, equalWidth)
            : widths;
        final offsets = <double>[];
        var cursor = 0.0;
        for (final w in resolvedWidths) {
          offsets.add(cursor);
          cursor += w;
        }

        final height = math.max(38.0, scaler.scale(13) * 1.55 + 16);
        final pillLeft = offsets[selectedIndex];
        final pillWidth = resolvedWidths[selectedIndex];

        Widget buildContent([
          GlobalKey Function(int index)? itemKey,
        ]) => Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: t.surfaceMuted,
            borderRadius: BorderRadius.circular(NeonRadius.md),
            border: Border.all(color: t.hairline, width: borderWidth),
          ),
          child: SizedBox(
            width: cursor,
            height: height,
            child: Stack(
              children: [
                AnimatedPositionedDirectional(
                  duration: NeonMotion.resolve(context, NeonMotion.control),
                  curve: NeonMotion.emphasized,
                  start: pillLeft,
                  top: 0,
                  width: pillWidth,
                  height: height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.surfaceElevated,
                      borderRadius: BorderRadius.circular(NeonRadius.sm),
                      border: Border.all(
                        color: t.accent.withValues(alpha: t.isDark ? .30 : .22),
                        width: 0.8,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: t.shadow.withValues(
                            alpha: t.isDark ? .34 : .09,
                          ),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < segments.length; i++)
                      SizedBox(
                        key: itemKey?.call(i),
                        width: resolvedWidths[i],
                        height: height,
                        child: NeonPress(
                          pressedScale: 0.96,
                          haptic: NeonHapticKind.selection,
                          selected: i == selectedIndex,
                          semanticsLabel: segments[i].label,
                          onTap: () {
                            if (segments[i].value != selected) {
                              onChanged(segments[i].value);
                            }
                          },
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            spacing: 5,
                            children: [
                              if (segments[i].icon != null)
                                Icon(
                                  segments[i].icon,
                                  size: 15,
                                  color: i == selectedIndex
                                      ? t.accentInk
                                      : t.muted,
                                ),
                              Flexible(
                                child: Text(
                                  segments[i].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: style.copyWith(
                                    color: i == selectedIndex ? t.ink : t.muted,
                                  ),
                                ),
                              ),
                              if (segments[i].badge != null)
                                Text(
                                  segments[i].badge!,
                                  style: NeonTypography.tabularCaption(t)
                                      .copyWith(
                                        fontSize: 11,
                                        color: i == selectedIndex
                                            ? t.accentInk
                                            : t.subtle,
                                      ),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );

        if (fitsEqual) return buildContent();
        final layoutSignature = <Object?>[
          textDirection,
          scaler.scale(13),
          scaler.scale(11),
        ];
        final itemSignatures = <Object>[
          for (var i = 0; i < segments.length; i++)
            (
              segments[i].value,
              segments[i].label,
              resolvedWidths[i],
              segments[i].icon,
              segments[i].badge,
            ),
        ];
        return _NeonHorizontalReveal(
          itemCount: segments.length,
          selectedIndex: selectedIndex,
          selectedIdentity: selected,
          viewportWidth: constraints.maxWidth,
          revealMargin: const EdgeInsets.symmetric(horizontal: 8),
          layoutSignature: layoutSignature,
          itemSignatures: itemSignatures,
          builder: (context, itemKey) => buildContent(itemKey),
        );
      },
    );
  }
}

/// Chip descriptor for [NeonFilterChipBar].
@immutable
final class NeonChipItem<T> {
  const NeonChipItem({
    required this.value,
    required this.label,
    this.icon,
    this.leading,
    this.badge,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Widget? leading;
  final String? badge;
}

/// Horizontally scrollable filter pill strip for platforms, playlist sources,
/// lyric providers, and quick XL Sense prompts.
class NeonFilterChipBar<T> extends StatelessWidget {
  const NeonFilterChipBar({
    required this.items,
    required this.selected,
    required this.onSelected,
    super.key,
    this.padding,
  });

  final List<NeonChipItem<T>> items;
  final T? selected;
  final ValueChanged<T> onSelected;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final pad = context.neonMetrics.pagePadding;
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final resolvedPadding = (padding ?? EdgeInsets.symmetric(horizontal: pad))
        .resolve(textDirection);
    final selectedIndex = selected == null
        ? -1
        : items.indexWhere((item) => item.value == selected);
    final revealMargin = EdgeInsets.only(
      left: math.max(8.0, resolvedPadding.left),
      right: math.max(8.0, resolvedPadding.right),
    );
    final layoutSignature = <Object?>[
      textDirection,
      textScaler.scale(13),
      textScaler.scale(11),
      resolvedPadding,
    ];
    final itemSignatures = <Object>[
      for (var i = 0; i < items.length; i++)
        (
          items[i].value,
          items[i].label,
          items[i].icon,
          items[i].leading?.runtimeType,
          items[i].badge,
        ),
    ];

    return _NeonHorizontalReveal(
      itemCount: items.length,
      selectedIndex: selectedIndex,
      selectedIdentity: selected,
      padding: resolvedPadding,
      revealMargin: revealMargin,
      layoutSignature: layoutSignature,
      itemSignatures: itemSignatures,
      builder: (context, itemKey) => Row(
        spacing: 8,
        children: [
          for (var i = 0; i < items.length; i++)
            NeonChip(
              key: itemKey(i),
              label: items[i].label,
              icon: items[i].icon,
              leading: items[i].leading,
              badge: items[i].badge,
              selected: items[i].value == selected,
              onTap: () => onSelected(items[i].value),
            ),
        ],
      ),
    );
  }
}

/// Keeps the selected item of a horizontal strip visible on initial layout,
/// selection changes, and viewport/typography/option changes without scrolling
/// any ancestor vertical scrollable or snapping back manual horizontal drags.
class _NeonHorizontalReveal extends StatefulWidget {
  const _NeonHorizontalReveal({
    required this.itemCount,
    required this.selectedIndex,
    required this.selectedIdentity,
    required this.layoutSignature,
    required this.itemSignatures,
    required this.revealMargin,
    required this.builder,
    this.viewportWidth,
    this.padding,
  });

  final int itemCount;
  final int selectedIndex;
  final Object? selectedIdentity;
  final List<Object?> layoutSignature;
  final List<Object> itemSignatures;
  final EdgeInsets revealMargin;
  final Widget Function(BuildContext context, GlobalKey Function(int index))
  builder;
  final double? viewportWidth;
  final EdgeInsets? padding;

  @override
  State<_NeonHorizontalReveal> createState() => _NeonHorizontalRevealState();
}

class _NeonHorizontalRevealState extends State<_NeonHorizontalReveal> {
  final ScrollController _controller = ScrollController();
  final List<GlobalKey> _itemKeys = <GlobalKey>[];

  double? _lastViewportDimension;
  double? _lastMaxScrollExtent;
  bool _userDragging = false;
  bool _revealScheduled = false;
  bool _pendingAnimate = false;
  bool _pendingForce = false;

  @override
  void initState() {
    super.initState();
    _syncItemKeys();
    _scheduleReveal(animate: false, force: true);
  }

  @override
  void didUpdateWidget(_NeonHorizontalReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncItemKeys();
    final selectionChanged =
        oldWidget.selectedIndex != widget.selectedIndex ||
        oldWidget.selectedIdentity != widget.selectedIdentity;
    final layoutChanged =
        oldWidget.viewportWidth != widget.viewportWidth ||
        oldWidget.padding != widget.padding ||
        oldWidget.revealMargin != widget.revealMargin ||
        !listEquals(oldWidget.layoutSignature, widget.layoutSignature) ||
        _leadingItemsChanged(
          oldWidget.itemSignatures,
          widget.itemSignatures,
          widget.selectedIndex,
        );
    if (layoutChanged) {
      _scheduleReveal(animate: false, force: selectionChanged);
    } else if (selectionChanged) {
      _scheduleReveal(animate: true, force: true);
    }
  }

  static bool _leadingItemsChanged(
    List<Object> previous,
    List<Object> current,
    int selectedIndex,
  ) {
    if (previous.length != current.length) return true;
    if (selectedIndex < 0) return false;
    final limit = math.min(selectedIndex, current.length - 1);
    for (var i = 0; i <= limit; i++) {
      if (previous[i] != current[i]) return true;
    }
    return false;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _syncItemKeys() {
    while (_itemKeys.length < widget.itemCount) {
      _itemKeys.add(GlobalKey());
    }
    if (_itemKeys.length > widget.itemCount) {
      _itemKeys.length = widget.itemCount;
    }
  }

  GlobalKey _keyFor(int index) => _itemKeys[index];

  void _scheduleReveal({required bool animate, required bool force}) {
    if (!_revealScheduled) {
      _revealScheduled = true;
      _pendingAnimate = animate;
      _pendingForce = force;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _revealScheduled = false;
        final shouldAnimate = _pendingAnimate;
        final shouldForce = _pendingForce;
        _pendingAnimate = false;
        _pendingForce = false;
        _revealSelected(animate: shouldAnimate, force: shouldForce);
      });
    } else {
      _pendingAnimate = _pendingAnimate && animate;
      _pendingForce = _pendingForce || force;
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _userDragging = notification.dragDetails != null;
    } else if (notification is ScrollUpdateNotification) {
      _userDragging = notification.dragDetails != null;
    } else if (notification is ScrollEndNotification) {
      _userDragging = false;
    } else if (notification is UserScrollNotification &&
        notification.direction == ScrollDirection.idle) {
      _userDragging = false;
    }
    return false;
  }

  bool _handleMetricsNotification(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;
    final viewport = notification.metrics.viewportDimension;
    final maxExtent = notification.metrics.maxScrollExtent;
    final prevViewport = _lastViewportDimension;
    final prevMaxExtent = _lastMaxScrollExtent;
    _lastViewportDimension = viewport;
    _lastMaxScrollExtent = maxExtent;
    if (prevViewport == null) return false;
    final viewportChanged = (prevViewport - viewport).abs() > 0.5;
    final becameScrollable = (prevMaxExtent ?? 0) <= 0.5 && maxExtent > 0.5;
    if (viewportChanged || becameScrollable) {
      if (_revealScheduled) {
        _pendingAnimate = false;
      } else {
        _revealSelected(animate: false, force: false);
      }
    }
    return false;
  }

  void _revealSelected({required bool animate, required bool force}) {
    if (!mounted) return;
    if (!force && _userDragging) return;
    if (!_controller.hasClients || _controller.positions.length != 1) return;
    final position = _controller.position;
    if (!position.hasContentDimensions || !position.hasViewportDimension) {
      return;
    }
    final viewportWidth = position.viewportDimension;
    _lastViewportDimension = viewportWidth;
    _lastMaxScrollExtent = position.maxScrollExtent;
    if (viewportWidth <= 0 ||
        position.maxScrollExtent <= position.minScrollExtent) {
      return;
    }
    if (widget.selectedIndex < 0 || widget.selectedIndex >= _itemKeys.length) {
      return;
    }

    final targetObject = _itemKeys[widget.selectedIndex].currentContext
        ?.findRenderObject();
    if (targetObject is! RenderBox ||
        !targetObject.attached ||
        !targetObject.hasSize) {
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(targetObject);
    if (viewport == null || !viewport.attached) return;

    final targetWidth = targetObject.size.width;
    final leftMargin = widget.revealMargin.left;
    final rightMargin = widget.revealMargin.right;
    final totalMargin = leftMargin + rightMargin;
    final double effLeft;
    final double effRight;
    if (totalMargin <= 0 || targetWidth >= viewportWidth) {
      effLeft = 0;
      effRight = 0;
    } else {
      final availableExtra = viewportWidth - targetWidth;
      if (totalMargin > availableExtra) {
        final scale = availableExtra / totalMargin;
        effLeft = leftMargin * scale;
        effRight = rightMargin * scale;
      } else {
        effLeft = leftMargin;
        effRight = rightMargin;
      }
    }

    final paddedRect = Rect.fromLTRB(
      -effLeft,
      0,
      targetWidth + effRight,
      targetObject.size.height,
    );
    final leadingReveal = viewport
        .getOffsetToReveal(targetObject, 0.0, rect: paddedRect)
        .offset;
    final trailingReveal = viewport
        .getOffsetToReveal(targetObject, 1.0, rect: paddedRect)
        .offset;

    final current = position.pixels;
    final double rawTarget;
    if (trailingReveal > leadingReveal) {
      rawTarget = leadingReveal;
    } else if (current < trailingReveal) {
      rawTarget = trailingReveal;
    } else if (current > leadingReveal) {
      rawTarget = leadingReveal;
    } else {
      return;
    }

    final target = rawTarget.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - current).abs() < 0.5) return;

    final shouldAnimate =
        animate &&
        !NeonMotion.reduced(context) &&
        TickerMode.valuesOf(context).enabled;
    if (shouldAnimate) {
      unawaited(
        position.animateTo(
          target,
          duration: NeonMotion.control,
          curve: NeonMotion.emphasized,
        ),
      );
    } else {
      position.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _handleMetricsNotification,
        child: NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: SingleChildScrollView(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            padding: widget.padding,
            child: widget.builder(context, _keyFor),
          ),
        ),
      );
}

/// Single tactile filter/action pill chip.
class NeonChip extends StatelessWidget {
  const NeonChip({
    required this.label,
    super.key,
    this.icon,
    this.leading,
    this.badge,
    this.selected = false,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final Widget? leading;
  final String? badge;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return NeonPress(
      onTap: onTap,
      pressedScale: 0.96,
      haptic: NeonHapticKind.selection,
      selected: selected,
      semanticsLabel: label,
      child: AnimatedContainer(
        duration: NeonMotion.resolve(context, NeonMotion.quick),
        curve: NeonMotion.easeOut,
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? t.accentSoft : t.surface,
          borderRadius: BorderRadius.circular(NeonRadius.pill),
          border: Border.all(
            color: selected ? t.activeBorder : t.hairline,
            width: selected ? 1.0 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            if (leading != null)
              leading!
            else if (icon != null)
              Icon(icon, size: 16, color: selected ? t.accentInk : t.muted),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NeonTypography.labelLarge(
                t,
              ).copyWith(fontSize: 13, color: selected ? t.accentInk : t.ink),
            ),
            if (badge != null && badge!.isNotEmpty)
              Text(
                badge!,
                style: NeonTypography.tabularCaption(t).copyWith(
                  fontSize: 11,
                  color: selected ? t.accentInk : t.subtle,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Thumb-friendly pill search bar with animated clear button and busy indicator.
class NeonSearchField extends StatelessWidget {
  const NeonSearchField({
    required this.controller,
    required this.hintText,
    super.key,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.loading = false,
    this.autofocus = false,
    this.trailing,
  });

  final TextEditingController controller;
  final String hintText;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final bool loading;
  final bool autofocus;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final hasText = value.text.isNotEmpty;
        return Row(
          spacing: 8,
          children: [
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 46),
                decoration: BoxDecoration(
                  color: t.surfaceMuted,
                  borderRadius: BorderRadius.circular(NeonRadius.md),
                  border: Border.all(color: t.hairline, width: 0.8),
                ),
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: 14,
                        end: 8,
                      ),
                      child: loading && !NeonMotion.reduced(context)
                          ? SizedBox.square(
                              dimension: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: t.accent,
                              ),
                            )
                          : Icon(
                              Icons.search_rounded,
                              size: 20,
                              color: t.muted,
                            ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        autofocus: autofocus,
                        textInputAction: TextInputAction.search,
                        onChanged: onChanged,
                        onSubmitted: onSubmitted,
                        style: NeonTypography.bodyMedium(t)
                            .copyWith(fontSize: 15),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 12,
                          ),
                          hintText: hintText,
                          hintStyle: TextStyle(
                            color: t.subtle,
                            fontSize: 14.5,
                            fontFamilyFallback: NeonTypography.fontFallback,
                          ),
                        ),
                      ),
                    ),
                    if (hasText)
                      NeonPress(
                        onTap: () {
                          controller.clear();
                          onChanged?.call('');
                          onClear?.call();
                        },
                        haptic: NeonHapticKind.selection,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Icon(
                            Icons.cancel_rounded,
                            size: 18,
                            color: t.subtle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            ?trailing,
          ],
        );
      },
    );
  }
}

/// Expressive pill button with consistent touch target height and no width jitter.
class NeonPillButton extends StatelessWidget {
  const NeonPillButton({
    required this.label,
    required this.onPressed,
    super.key,
    this.icon,
    this.tone = NeonButtonTone.primary,
    this.loading = false,
    this.expanded = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final NeonButtonTone tone;
  final bool loading;
  final bool expanded;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final enabled = onPressed != null && !loading;
    final (bg, fg, border) = switch (tone) {
      NeonButtonTone.primary => (
        enabled ? t.accent : t.surfaceMuted,
        enabled ? t.onAccent : t.subtle,
        Colors.transparent,
      ),
      NeonButtonTone.tonal => (
        enabled ? t.accentSoft : t.surfaceMuted,
        enabled ? t.accentInk : t.subtle,
        enabled ? t.activeBorder : Colors.transparent,
      ),
      NeonButtonTone.secondary => (
        t.surface,
        enabled ? t.ink : t.subtle,
        t.hairlineStrong,
      ),
      NeonButtonTone.ghost => (
        Colors.transparent,
        enabled ? t.accentInk : t.subtle,
        Colors.transparent,
      ),
      NeonButtonTone.danger => (
        enabled ? t.danger : t.surfaceMuted,
        enabled ? t.onDanger : t.subtle,
        Colors.transparent,
      ),
    };

    final inner = Container(
      constraints: BoxConstraints(minHeight: compact ? 40 : 46),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 18,
        vertical: compact ? 8 : 11,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(NeonRadius.control.topLeft.x),
        border: border == Colors.transparent
            ? null
            : Border.all(color: border, width: 0.9),
      ),
      child: Row(
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 7,
        children: [
          if (loading)
            SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            )
          else if (icon != null)
            Icon(icon, size: compact ? 17 : 18, color: fg),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NeonTypography.labelLarge(t)
                  .copyWith(color: fg, fontSize: compact ? 13.5 : 14.5),
            ),
          ),
        ],
      ),
    );

    return NeonPress(
      enabled: enabled,
      onTap: onPressed,
      pressedScale: 0.97,
      haptic: tone == NeonButtonTone.danger
          ? NeonHapticKind.medium
          : NeonHapticKind.light,
      semanticsLabel: label,
      child: inner,
    );
  }
}

/// Tactile circular/squircle icon button meeting 44dp minimum hit targets.
class NeonIconPill extends StatelessWidget {
  const NeonIconPill({
    required this.icon,
    required this.onPressed,
    super.key,
    this.tooltip,
    this.size = 42,
    this.iconSize = 20,
    this.active = false,
    this.filled = false,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double iconSize;
  final bool active;
  final bool filled;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final enabled = onPressed != null;
    final fg = !enabled ? t.subtle : color ?? (active ? t.accentInk : t.ink);
    final bg = active
        ? t.accentSoft
        : filled
        ? t.surfaceMuted
        : Colors.transparent;

    final widget = NeonPress(
      enabled: enabled,
      onTap: onPressed,
      pressedScale: 0.92,
      haptic: NeonHapticKind.selection,
      semanticsLabel: tooltip,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(size / 2),
          border: active ? Border.all(color: t.activeBorder, width: 0.8) : null,
        ),
        child: Icon(icon, size: iconSize, color: fg),
      ),
    );

    if (tooltip == null) return widget;
    return Tooltip(message: tooltip!, child: widget);
  }
}

/// Truthful semantic status badge for accounts, signing verification, lyrics,
/// and playback quality.
class NeonStatusPill extends StatelessWidget {
  const NeonStatusPill({
    required this.label,
    super.key,
    this.tone = NeonStatusTone.neutral,
    this.icon,
    this.showDot = false,
    this.compact = false,
  });

  final String label;
  final NeonStatusTone tone;
  final IconData? icon;
  final bool showDot;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final (bg, fg, border) = switch (tone) {
      NeonStatusTone.neutral => (t.surfaceMuted, t.muted, t.hairline),
      NeonStatusTone.accent => (t.accentSoft, t.accentInk, t.activeBorder),
      NeonStatusTone.success => (
        t.successSoft,
        t.success,
        t.success.withValues(alpha: .32),
      ),
      NeonStatusTone.warning => (
        t.warningSoft,
        t.warning,
        t.warning.withValues(alpha: .34),
      ),
      NeonStatusTone.danger => (
        t.dangerSoft,
        t.danger,
        t.danger.withValues(alpha: .34),
      ),
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 4.5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(NeonRadius.pill),
        border: Border.all(color: border, width: 0.75),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          if (showDot)
            DecoratedBox(
              decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
              child: const SizedBox.square(dimension: 6),
            )
          else if (icon != null)
            Icon(icon, size: compact ? 12.5 : 13.5, color: fg),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NeonTypography.labelSmall(t)
                  .copyWith(color: fg, fontSize: compact ? 11 : 11.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Editorial, honest, useful empty state that never shows fake placeholders
/// and adapts cleanly to landscape heights and large text scaling.
class NeonEmptyState extends StatelessWidget {
  const NeonEmptyState({
    required this.icon,
    required this.title,
    required this.description,
    super.key,
    this.primaryLabel,
    this.primaryIcon,
    this.onPrimary,
    this.secondaryLabel,
    this.secondaryIcon,
    this.onSecondary,
    this.footnote,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? primaryLabel;
  final IconData? primaryIcon;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final IconData? secondaryIcon;
  final VoidCallback? onSecondary;
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: metrics.pagePadding + 8,
          vertical: metrics.isLowHeight ? 16 : 32,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: metrics.isLowHeight ? 56 : 68,
                height: metrics.isLowHeight ? 56 : 68,
                decoration: BoxDecoration(
                  color: t.accentSoft,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: t.activeBorder, width: 0.9),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: metrics.isLowHeight ? 28 : 32,
                  color: t.accentInk,
                ),
              ),
              SizedBox(height: metrics.isLowHeight ? 14 : 20),
              Text(
                title,
                textAlign: TextAlign.center,
                style: NeonTypography.titleLarge(t, compact: metrics.isCompact),
              ),
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: NeonTypography.bodyMedium(t).copyWith(color: t.muted),
              ),
              if (primaryLabel != null || secondaryLabel != null) ...[
                SizedBox(height: metrics.isLowHeight ? 16 : 24),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    if (primaryLabel != null && onPrimary != null)
                      NeonPillButton(
                        label: primaryLabel!,
                        icon: primaryIcon,
                        onPressed: onPrimary,
                      ),
                    if (secondaryLabel != null && onSecondary != null)
                      NeonPillButton(
                        label: secondaryLabel!,
                        icon: secondaryIcon,
                        tone: NeonButtonTone.secondary,
                        onPressed: onSecondary,
                      ),
                  ],
                ),
              ],
              if (footnote != null && footnote!.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  footnote!,
                  textAlign: TextAlign.center,
                  style: NeonTypography.bodySmall(t)
                      .copyWith(fontSize: 12, color: t.subtle),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// High-performance decoupled mobile track row with live EQ state, inline
/// favorite animation, optional Sense reason / warning chip, and overflow menu.
class NeonTrackTile extends StatelessWidget {
  const NeonTrackTile({
    required this.title,
    required this.subtitle,
    super.key,
    this.artwork,
    this.artworkSeed = 0,
    this.titleBadge,
    this.reasonChip,
    this.durationText,
    this.isCurrent = false,
    this.isPlaying = false,
    this.position,
    this.isFavorite = false,
    this.favoriteBusy = false,
    this.favoriteTooltip,
    this.onToggleFavorite,
    this.moreTooltip,
    this.onMore,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.enabled = true,
  });

  final String title;
  final String subtitle;
  final Widget? artwork;
  final int artworkSeed;
  final Widget? titleBadge;
  final Widget? reasonChip;
  final String? durationText;
  final bool isCurrent;
  final bool isPlaying;
  final ValueListenable<Duration>? position;
  final bool isFavorite;
  final bool favoriteBusy;
  final String? favoriteTooltip;
  final VoidCallback? onToggleFavorite;
  final String? moreTooltip;
  final VoidCallback? onMore;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final heartColor = isFavorite
        ? (t.isDark ? const Color(0xfff47892) : const Color(0xffde4a6b))
        : t.muted;

    final tile = Container(
      constraints: const BoxConstraints(minHeight: 66),
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isCurrent ? t.activeRowFill : Colors.transparent,
        borderRadius: NeonRadius.control,
        border: isCurrent
            ? Border.all(color: t.activeBorder, width: 0.8)
            : null,
      ),
      child: Row(
        spacing: 12,
        children: [
          NeonArtwork(
            image: artwork,
            seed: artworkSeed,
            size: 48,
            radius: 10,
            overlay: isCurrent
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .46),
                    ),
                    child: Center(
                      child: NeonEqBars(
                        playing: isPlaying,
                        position: position,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  )
                : null,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  spacing: 6,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodyLarge(t).copyWith(
                          color: !enabled
                              ? t.subtle
                              : isCurrent
                              ? t.accentInk
                              : t.ink,
                        ),
                      ),
                    ),
                    ?titleBadge,
                  ],
                ),
                if (subtitle.trim().isNotEmpty ||
                    (durationText != null && durationText!.isNotEmpty)) ...[
                  const SizedBox(height: 2.5),
                  Row(
                    spacing: 6,
                    children: [
                      if (subtitle.trim().isNotEmpty)
                        Expanded(
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: NeonTypography.bodySmall(t)
                                .copyWith(color: !enabled ? t.subtle : t.muted),
                          ),
                        ),
                      if (durationText != null && durationText!.isNotEmpty)
                        Text(
                          durationText!,
                          style: NeonTypography.tabularCaption(t)
                              .copyWith(color: t.subtle, fontSize: 11.5),
                        ),
                    ],
                  ),
                ],
                if (reasonChip != null) ...[
                  const SizedBox(height: 5),
                  reasonChip!,
                ],
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onToggleFavorite != null)
                SizedBox(
                  width: 40,
                  height: 40,
                  child: NeonPress(
                    enabled: !favoriteBusy,
                    pressedScale: 0.88,
                    haptic: NeonHapticKind.light,
                    semanticsLabel: favoriteTooltip,
                    onTap: onToggleFavorite,
                    child: Center(
                      child: favoriteBusy
                          ? SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.9,
                                color: t.accent,
                              ),
                            )
                          : FavoriteGlyph(
                              selected: isFavorite,
                              size: 20,
                              color: heartColor,
                            ),
                    ),
                  ),
                ),
              if (onMore != null)
                NeonIconPill(
                  icon: Icons.more_horiz_rounded,
                  size: 38,
                  iconSize: 20,
                  color: t.muted,
                  tooltip: moreTooltip,
                  onPressed: onMore,
                ),
              ?trailing,
            ],
          ),
        ],
      ),
    );

    return NeonPress(
      enabled: enabled,
      onTap: onTap,
      onLongPress: onLongPress,
      pressedScale: 0.985,
      haptic: NeonHapticKind.selection,
      child: tile,
    );
  }
}

/// Editorial square card for horizontal shelves (Recently Played, Recommended
/// Playlists, Albums, Quick Mixes).
class NeonShelfCard extends StatelessWidget {
  const NeonShelfCard({
    required this.title,
    required this.onTap,
    super.key,
    this.subtitle,
    this.artwork,
    this.artworkSeed = 0,
    this.width = 148,
    this.topBadge,
    this.onQuickPlay,
    this.quickPlayTooltip,
    this.onLongPress,
  });

  final String title;
  final String? subtitle;
  final Widget? artwork;
  final int artworkSeed;
  final double width;
  final Widget? topBadge;
  final VoidCallback onTap;
  final VoidCallback? onQuickPlay;
  final String? quickPlayTooltip;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return SizedBox(
      width: width,
      child: NeonPress(
        onTap: onTap,
        onLongPress: onLongPress,
        pressedScale: 0.965,
        haptic: NeonHapticKind.selection,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              children: [
                NeonArtwork(
                  image: artwork,
                  seed: artworkSeed,
                  size: width,
                  radius: 16,
                  elevated: true,
                ),
                if (topBadge != null)
                  PositionedDirectional(top: 8, start: 8, child: topBadge!),
                if (onQuickPlay != null)
                  PositionedDirectional(
                    end: 8,
                    bottom: 8,
                    child: NeonPress(
                      onTap: onQuickPlay,
                      pressedScale: 0.90,
                      haptic: NeonHapticKind.light,
                      semanticsLabel: quickPlayTooltip,
                      child: NeonFrostedSurface(
                        borderRadius: BorderRadius.circular(NeonRadius.pill),
                        blurSigma: 14,
                        padding: const EdgeInsets.all(7),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 18,
                          color: t.ink,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: NeonTypography.bodyLarge(t)
                  .copyWith(fontSize: 13.5, height: 1.28),
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.bodySmall(t).copyWith(fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Horizontal scrolling card shelf with consistent edge padding and spacing.
class NeonHorizontalShelf extends StatelessWidget {
  const NeonHorizontalShelf({
    required this.children,
    super.key,
    this.spacing = 12,
    this.padding,
  });

  final List<Widget> children;
  final double spacing;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final pad = context.neonMetrics.pagePadding;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: padding ?? EdgeInsets.symmetric(horizontal: pad),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: spacing,
        children: children,
      ),
    );
  }
}

/// Damped horizontal swipe-action wrapper for list rows (e.g. swipe right to
/// "Play next" in library lists, or swipe left to remove from Queue/History).
///
/// Only attach this inside vertically scrolling lists that do not compete with
/// horizontal `PageView` / `TabBarView` swipes.
class NeonSwipeActionTile extends StatefulWidget {
  const NeonSwipeActionTile({
    required this.child,
    super.key,
    this.startActionIcon,
    this.startActionLabel,
    this.startActionColor,
    this.onStartAction,
    this.endActionIcon,
    this.endActionLabel,
    this.endActionColor,
    this.onEndAction,
  });

  final Widget child;
  final IconData? startActionIcon;
  final String? startActionLabel;
  final Color? startActionColor;
  final VoidCallback? onStartAction;
  final IconData? endActionIcon;
  final String? endActionLabel;
  final Color? endActionColor;
  final VoidCallback? onEndAction;

  @override
  State<NeonSwipeActionTile> createState() => _NeonSwipeActionTileState();
}

class _NeonSwipeActionTileState extends State<NeonSwipeActionTile> {
  static const _triggerDistance = 68.0;
  double _offset = 0;
  bool _crossed = false;

  void _onDragUpdate(DragUpdateDetails details) {
    final raw = _offset + details.delta.dx * 0.78;
    final allowRight = widget.onStartAction != null;
    final allowLeft = widget.onEndAction != null;
    var next = raw;
    if (next > 0 && !allowRight) next = 0;
    if (next < 0 && !allowLeft) next = 0;
    next = next.clamp(-104.0, 104.0);
    final crossed = next.abs() >= _triggerDistance;
    if (crossed && !_crossed) {
      NeonHaptics.trigger(NeonHapticKind.light);
    }
    _crossed = crossed;
    setState(() => _offset = next);
  }

  void _onDragEnd(DragEndDetails details) {
    if (_offset >= _triggerDistance && widget.onStartAction != null) {
      widget.onStartAction!.call();
    } else if (_offset <= -_triggerDistance && widget.onEndAction != null) {
      widget.onEndAction!.call();
    }
    setState(() {
      _offset = 0;
      _crossed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final active = widget.onStartAction != null || widget.onEndAction != null;
    if (!active || reduced) return widget.child;

    final progress = (_offset.abs() / _triggerDistance).clamp(0.0, 1.0);
    final isStart = _offset > 0;
    final bg = isStart
        ? (widget.startActionColor ?? t.accentSoft)
        : (widget.endActionColor ?? t.dangerSoft);
    final fg = isStart
        ? (widget.startActionColor != null ? Colors.white : t.accentInk)
        : (widget.endActionColor != null ? Colors.white : t.danger);
    final icon = isStart
        ? (widget.startActionIcon ?? Icons.playlist_play_rounded)
        : (widget.endActionIcon ?? Icons.delete_outline_rounded);
    final label = isStart ? widget.startActionLabel : widget.endActionLabel;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: () => setState(() {
        _offset = 0;
        _crossed = false;
      }),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_offset.abs() > 4)
            Positioned.fill(
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: bg.withValues(alpha: 0.45 + 0.55 * progress),
                  borderRadius: NeonRadius.control,
                ),
                alignment: isStart
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: Opacity(
                  opacity: progress,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(icon, size: 19, color: fg),
                      if (label != null && label.isNotEmpty)
                        Text(
                          label,
                          style: NeonTypography.labelLarge(t)
                              .copyWith(color: fg, fontSize: 13),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          AnimatedContainer(
            duration: _offset == 0
                ? NeonMotion.resolve(context, NeonMotion.release)
                : Duration.zero,
            curve: NeonMotion.springSoft,
            transform: Matrix4.translationValues(_offset, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
