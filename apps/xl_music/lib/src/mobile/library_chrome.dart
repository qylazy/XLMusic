part of 'library_collections.dart';

/// Localized concise platform label for a [CloudSource], intentionally hiding
/// the account username/nickname by default.
String mobileCloudSourceLabel(BuildContext context, CloudSource source) {
  final name = localizedPlatformName(context, source.platform);
  return source.web ? '$name · ${tr(context, '官网', 'Web')}' : name;
}

/// Optional account nickname shown only inside explicitly opened picker sheets,
/// never on the resting library chrome.
String? mobileCloudSourceAccountHint(
  AccountController accounts,
  CloudSource source,
) {
  if (source.platform is! AccountPlatform) return null;
  final raw = source.web
      ? accounts.webSnapshot(source.account)?.name
      : accounts.state(source.account).profile?.name;
  final trimmed = raw?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// Descriptor for one primary section in [MobileLibrarySectionBar].
@immutable
final class MobileLibraryTabItem<T> {
  const MobileLibraryTabItem({
    required this.value,
    required this.label,
    required this.fullLabel,
    required this.icon,
  });

  final T value;
  final String label;
  final String fullLabel;
  final IconData icon;
}

/// Lightweight editorial underline tab strip for top-level Library categories.
///
/// Measures exact rendered label widths so every visible tab renders in full
/// without half-clipped text. On narrow viewports or large accessibility font
/// scales, trailing overflow tabs fold cleanly into a trailing menu sheet while
/// keeping the active section visible.
class MobileLibrarySectionBar<T> extends StatelessWidget {
  const MobileLibrarySectionBar({
    required this.items,
    required this.selected,
    required this.onChanged,
    required this.moreTooltip,
    required this.sheetTitle,
    super.key,
  });

  final List<MobileLibraryTabItem<T>> items;
  final T selected;
  final ValueChanged<T> onChanged;
  final String moreTooltip;
  final String sheetTitle;

  void _openOverflowSheet(BuildContext context) {
    unawaited(
      showMobileLibraryPickerSheet<T>(
        context,
        title: sheetTitle,
        options: [
          for (final item in items)
            MobileLibraryPickerOption<T>(
              value: item.value,
              label: item.fullLabel,
              icon: item.icon,
              selected: item.value == selected,
            ),
        ],
        onSelected: (value) {
          if (value != selected) onChanged(value);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    assert(items.isNotEmpty);
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final scaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final fontSize = metrics.isCompact ? 14.0 : 14.5;
    final activeStyle = NeonTypography.labelLarge(t).copyWith(
      fontSize: fontSize,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
      color: t.ink,
    );
    final inactiveStyle = activeStyle.copyWith(
      fontWeight: FontWeight.w500,
      letterSpacing: -0.15,
      color: t.muted,
    );
    final barHeight = math.max(38.0, scaler.scale(fontSize) * 1.45 + 14);
    final minGap = metrics.isCompact ? 10.0 : 12.0;
    const maxGap = 28.0;
    const moreWidth = 34.0;
    final selectedIndex = math.max(
      0,
      items.indexWhere((item) => item.value == selected),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.hairline, width: 0.7)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: pad),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = constraints.maxWidth;
            final textWidths = <double>[];
            for (final item in items) {
              final painter = TextPainter(
                text: TextSpan(text: item.label, style: activeStyle),
                textDirection: textDirection,
                textScaler: scaler,
                maxLines: 1,
              )..layout();
              textWidths.add(painter.width.ceilToDouble() + 2);
              painter.dispose();
            }

            final totalTextWidth = textWidths.fold<double>(0, (a, b) => a + b);
            final minTotalWidth =
                totalTextWidth + minGap * math.max(0, items.length - 1);
            final allFit = items.length <= 1 || minTotalWidth <= contentWidth;

            if (allFit) {
              final gap = items.length <= 1
                  ? 0.0
                  : ((contentWidth - totalTextWidth) / (items.length - 1))
                        .clamp(minGap, maxGap);
              return _buildTabTrack(
                context: context,
                indices: [for (var i = 0; i < items.length; i++) i],
                textWidths: textWidths,
                gap: gap,
                barHeight: barHeight,
                selectedIndex: selectedIndex,
                activeStyle: activeStyle,
                inactiveStyle: inactiveStyle,
              );
            }

            final budget = math.max(0.0, contentWidth - moreWidth - minGap);
            final visible = <int>[];
            var used = 0.0;
            for (var i = 0; i < items.length; i++) {
              final needed = visible.isEmpty
                  ? textWidths[i]
                  : minGap + textWidths[i];
              if (used + needed <= budget) {
                visible.add(i);
                used += needed;
              } else {
                break;
              }
            }
            if (visible.isEmpty) {
              visible.add(selectedIndex);
            } else if (!visible.contains(selectedIndex)) {
              while (visible.isNotEmpty) {
                visible.removeLast();
                final prefixWidth = visible.isEmpty
                    ? 0.0
                    : visible.fold<double>(0, (s, idx) => s + textWidths[idx]) +
                          minGap * visible.length;
                if (prefixWidth + textWidths[selectedIndex] <= budget ||
                    visible.isEmpty) {
                  visible.add(selectedIndex);
                  break;
                }
              }
            }

            final singleClipped =
                visible.length == 1 && textWidths[visible.single] > budget;
            final visTextTotal = visible.fold<double>(
              0,
              (sum, idx) => sum + textWidths[idx],
            );
            final visGap = visible.length <= 1
                ? 0.0
                : ((budget - visTextTotal) / (visible.length - 1)).clamp(
                    minGap,
                    maxGap,
                  );

            return SizedBox(
              height: barHeight,
              child: Row(
                children: [
                  Expanded(
                    child: singleClipped
                        ? _buildSingleConstrainedTab(
                            context: context,
                            item: items[visible.single],
                            barHeight: barHeight,
                            activeStyle: activeStyle,
                          )
                        : Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: _buildTabTrack(
                              context: context,
                              indices: visible,
                              textWidths: textWidths,
                              gap: visGap,
                              barHeight: barHeight,
                              selectedIndex: selectedIndex,
                              activeStyle: activeStyle,
                              inactiveStyle: inactiveStyle,
                            ),
                          ),
                  ),
                  SizedBox(width: minGap),
                  Tooltip(
                    message: moreTooltip,
                    child: NeonPress(
                      key: const ValueKey('mobile-library-sections-more'),
                      onTap: () => _openOverflowSheet(context),
                      pressedScale: 0.92,
                      haptic: NeonHapticKind.selection,
                      semanticsLabel: moreTooltip,
                      child: SizedBox(
                        width: moreWidth,
                        height: barHeight,
                        child: Center(
                          child: Icon(
                            Icons.more_horiz_rounded,
                            size: 20,
                            color: t.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSingleConstrainedTab({
    required BuildContext context,
    required MobileLibraryTabItem<T> item,
    required double barHeight,
    required TextStyle activeStyle,
  }) {
    final t = context.neon;
    return SizedBox(
      height: barHeight,
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          NeonPress(
            onTap: () => _openOverflowSheet(context),
            selected: true,
            semanticsLabel: item.fullLabel,
            haptic: NeonHapticKind.selection,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: ExcludeSemantics(
                excluding: item.fullLabel != item.label,
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: activeStyle,
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: 0,
            bottom: 0,
            width: 24,
            height: 2.5,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.accent,
                borderRadius: BorderRadius.circular(NeonRadius.pill),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabTrack({
    required BuildContext context,
    required List<int> indices,
    required List<double> textWidths,
    required double gap,
    required double barHeight,
    required int selectedIndex,
    required TextStyle activeStyle,
    required TextStyle inactiveStyle,
  }) {
    final t = context.neon;
    final textStarts = <double>[];
    var cursor = 0.0;
    for (var pos = 0; pos < indices.length; pos++) {
      textStarts.add(cursor);
      cursor += textWidths[indices[pos]];
      if (pos < indices.length - 1) cursor += gap;
    }
    final trackWidth = cursor;
    final selectedPos = math.max(0, indices.indexOf(selectedIndex));
    final activeTextW = textWidths[indices[selectedPos]];
    final indicatorW = math.min(
      activeTextW,
      math.max(18.0, activeTextW * 0.72),
    );
    final indicatorStart =
        textStarts[selectedPos] + (activeTextW - indicatorW) / 2;

    return SizedBox(
      width: trackWidth,
      height: barHeight,
      child: Stack(
        children: [
          Row(
            children: [
              for (var pos = 0; pos < indices.length; pos++) ...[
                Builder(
                  builder: (context) {
                    final idx = indices[pos];
                    final item = items[idx];
                    final isSelected = idx == selectedIndex;
                    final leadingPad = pos == 0 ? 0.0 : gap / 2;
                    final trailingPad = pos == indices.length - 1
                        ? 0.0
                        : gap / 2;
                    final slotWidth =
                        leadingPad + textWidths[idx] + trailingPad;
                    return SizedBox(
                      width: slotWidth,
                      height: barHeight,
                      child: NeonPress(
                        pressedScale: 0.96,
                        haptic: NeonHapticKind.selection,
                        selected: isSelected,
                        semanticsLabel: item.fullLabel,
                        onTap: () {
                          if (!isSelected) onChanged(item.value);
                        },
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: leadingPad,
                            end: trailingPad,
                            bottom: 2,
                          ),
                          child: Align(
                            alignment: Alignment.center,
                            child: ExcludeSemantics(
                              excluding: item.fullLabel != item.label,
                              child: AnimatedDefaultTextStyle(
                                duration: NeonMotion.resolve(
                                  context,
                                  NeonMotion.quick,
                                ),
                                curve: NeonMotion.easeOut,
                                style: isSelected ? activeStyle : inactiveStyle,
                                child: Text(
                                  item.label,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.visible,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
          AnimatedPositionedDirectional(
            duration: NeonMotion.resolve(context, NeonMotion.control),
            curve: NeonMotion.emphasized,
            start: indicatorStart,
            bottom: 0,
            width: indicatorW,
            height: 2.5,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: t.accent,
                  borderRadius: BorderRadius.circular(NeonRadius.pill),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact tappable menu trigger for playlist mode or platform source filters.
class MobileLibraryMenuTrigger extends StatelessWidget {
  const MobileLibraryMenuTrigger({
    required this.label,
    required this.onTap,
    super.key,
    this.leading,
    this.icon,
    this.active = false,
    this.showChevron = true,
    this.semanticsLabel,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget? leading;
  final IconData? icon;
  final bool active;
  final bool showChevron;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final fg = active ? t.accentInk : t.ink;
    final bg = active ? t.accentSoft : t.surface;
    final border = active
        ? t.activeBorder
        : t.hairlineStrong.withValues(alpha: t.isDark ? .65 : .78);

    final child = AnimatedContainer(
      duration: NeonMotion.resolve(context, NeonMotion.quick),
      curve: NeonMotion.easeOut,
      constraints: const BoxConstraints(minHeight: 34),
      padding: EdgeInsetsDirectional.fromSTEB(
        leading != null || icon != null ? 9 : 12,
        6,
        showChevron ? 8 : 11,
        6,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(NeonRadius.pill),
        border: Border.all(color: border, width: active ? 0.9 : 0.75),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final text = Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: NeonTypography.labelLarge(t)
                .copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: fg),
          );
          return Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              if (leading != null)
                leading!
              else if (icon != null)
                Icon(icon, size: 15, color: active ? t.accentInk : t.muted),
              if (constraints.hasBoundedWidth) Flexible(child: text) else text,
              if (showChevron)
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: active ? t.accentInk : t.subtle,
                ),
            ],
          );
        },
      ),
    );

    return NeonPress(
      onTap: onTap,
      pressedScale: 0.96,
      haptic: NeonHapticKind.selection,
      semanticsLabel: semanticsLabel ?? label,
      child: ExcludeSemantics(
        excluding: semanticsLabel != null && semanticsLabel != label,
        child: child,
      ),
    );
  }
}

/// Compact pill CTA matching [MobileLibraryMenuTrigger]'s height (34dp) so
/// play/create/sync actions align seamlessly on a single toolbar baseline.
class MobileLibraryCompactAction extends StatelessWidget {
  const MobileLibraryCompactAction({
    required this.label,
    required this.onPressed,
    super.key,
    this.icon,
    this.tone = NeonButtonTone.primary,
    this.loading = false,
    this.semanticsLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final NeonButtonTone tone;
  final bool loading;
  final String? semanticsLabel;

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
        t.hairlineStrong.withValues(alpha: t.isDark ? .7 : .82),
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

    return NeonPress(
      enabled: enabled,
      onTap: onPressed,
      pressedScale: 0.96,
      haptic: NeonHapticKind.light,
      semanticsLabel: semanticsLabel ?? label,
      child: ExcludeSemantics(
        excluding: semanticsLabel != null && semanticsLabel != label,
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(NeonRadius.pill),
            border: border == Colors.transparent
                ? null
                : Border.all(color: border, width: 0.8),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final text = Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.labelLarge(t).copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              );
              return Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  if (loading)
                    SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.9,
                        color: fg,
                      ),
                    )
                  else if (icon != null)
                    Icon(icon, size: 16, color: fg),
                  if (constraints.hasBoundedWidth)
                    Flexible(child: text)
                  else
                    text,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Quiet 36dp refresh icon button that transitions smoothly to an inline
/// progress indicator without changing layout bounds.
class MobileLibraryRefreshButton extends StatelessWidget {
  const MobileLibraryRefreshButton({
    required this.loading,
    required this.tooltip,
    required this.onPressed,
    super.key,
  });

  final bool loading;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    if (loading) {
      return Tooltip(
        message: tooltip,
        child: Semantics(
          label: tooltip,
          child: SizedBox.square(
            dimension: 36,
            child: Center(
              child: NeonMotion.reduced(context)
                  ? Icon(Icons.hourglass_top_rounded, size: 17, color: t.subtle)
                  : SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: t.accent,
                      ),
                    ),
            ),
          ),
        ),
      );
    }
    return NeonIconPill(
      icon: Icons.refresh_rounded,
      size: 36,
      iconSize: 19,
      color: t.muted,
      tooltip: tooltip,
      onPressed: onPressed,
    );
  }
}

/// Adaptive single-row contextual toolbar for Library tabs.
///
/// Renders on a crisp single baseline on phones/tablets and wraps gracefully on
/// narrow viewports or large accessibility font scales with zero overflow.
class MobileLibraryCompactBar extends StatelessWidget {
  const MobileLibraryCompactBar({
    this.leading = const [],
    this.trailing = const [],
    this.padding,
    super.key,
  });

  final List<Widget> leading;
  final List<Widget> trailing;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    if (leading.isEmpty && trailing.isEmpty) return const SizedBox.shrink();
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;

    return Padding(
      padding: padding ?? EdgeInsets.fromLTRB(pad, 6, pad, 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final useWrap = metrics.isLargeText || constraints.maxWidth < 300;
          if (useWrap) {
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                for (final item in leading)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                    child: item,
                  ),
                if (trailing.isNotEmpty)
                  Wrap(
                    spacing: 2,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final item in trailing)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth,
                          ),
                          child: item,
                        ),
                    ],
                  ),
              ],
            );
          }

          return Row(
            spacing: 6,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, leadingConstraints) {
                    if (leading.isEmpty) return const SizedBox.shrink();
                    if (leading.length == 1) {
                      return Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: leadingConstraints.maxWidth,
                          ),
                          child: leading.single,
                        ),
                      );
                    }
                    final maxFirst = math.max(
                      0.0,
                      leadingConstraints.maxWidth * 0.48,
                    );
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxFirst),
                          child: leading.first,
                        ),
                        for (final item in leading.skip(1))
                          Flexible(child: item),
                      ],
                    );
                  },
                ),
              ),
              if (trailing.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: trailing,
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Option descriptor for [showMobileLibraryPickerSheet].
@immutable
final class MobileLibraryPickerOption<T> {
  const MobileLibraryPickerOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.leading,
    this.selected = false,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final Widget? leading;
  final bool selected;
}

/// Footer action inside [showMobileLibraryPickerSheet] (e.g. Refresh or Accounts).
@immutable
final class MobileLibraryPickerAction {
  const MobileLibraryPickerAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.subtitle,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final String? subtitle;
}

/// Clean one-handed bottom sheet picker supporting real platform icons,
/// selected checkmarks, optional subtle account subtitles, and extra actions.
Future<void> showMobileLibraryPickerSheet<T>(
  BuildContext context, {
  required String title,
  required List<MobileLibraryPickerOption<T>> options,
  required ValueChanged<T> onSelected,
  String? subtitle,
  List<MobileLibraryPickerAction> footerActions = const [],
}) => showNeonSheet<void>(
  context,
  builder: (sheetContext) {
    final t = sheetContext.neon;
    final pad = sheetContext.neonMetrics.pagePadding;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonSheetHeader(title: title, subtitle: subtitle),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final option in options)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2.5),
                    child: NeonPress(
                      pressedScale: 0.985,
                      haptic: NeonHapticKind.selection,
                      selected: option.selected,
                      semanticsLabel: option.label,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        onSelected(option.value);
                      },
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 52),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: option.selected
                              ? t.accentSoft.withValues(alpha: .55)
                              : null,
                          borderRadius: NeonRadius.control,
                        ),
                        child: Row(
                          spacing: 12,
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: option.selected
                                    ? t.accentSoft
                                    : t.surfaceMuted,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              alignment: Alignment.center,
                              child:
                                  option.leading ??
                                  Icon(
                                    option.icon ?? Icons.check_circle_outline,
                                    size: 20,
                                    color: option.selected
                                        ? t.accentInk
                                        : t.ink,
                                  ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    option.label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: NeonTypography.bodyLarge(t).copyWith(
                                      color: option.selected
                                          ? t.accentInk
                                          : t.ink,
                                    ),
                                  ),
                                  if (option.subtitle != null &&
                                      option.subtitle!.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      option.subtitle!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: NeonTypography.bodySmall(t),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (option.selected)
                              Icon(
                                Icons.check_rounded,
                                size: 20,
                                color: t.accentInk,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (footerActions.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Divider(
                      height: 0.7,
                      thickness: 0.7,
                      color: t.hairline,
                    ),
                  ),
                  for (final action in footerActions)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.5),
                      child: NeonPress(
                        pressedScale: 0.985,
                        haptic: NeonHapticKind.selection,
                        semanticsLabel: action.label,
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          action.onTap();
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: const BoxDecoration(
                            borderRadius: NeonRadius.control,
                          ),
                          child: Row(
                            spacing: 12,
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: t.surfaceMuted,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  action.icon,
                                  size: 18,
                                  color: t.muted,
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      action.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: NeonTypography.bodyLarge(t)
                                          .copyWith(fontSize: 14.5),
                                    ),
                                    if (action.subtitle != null &&
                                        action.subtitle!.isNotEmpty) ...[
                                      const SizedBox(height: 1),
                                      Text(
                                        action.subtitle!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: NeonTypography.bodySmall(t),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 19,
                                color: t.subtle,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  },
);
