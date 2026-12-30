import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'neon_motion.dart';
import 'neon_primitives.dart';
import 'neon_tokens.dart';

/// Destination descriptor for [NeonBottomDock] and [NeonSideRail].
@immutable
final class NeonNavItem {
  const NeonNavItem({
    required this.id,
    required this.label,
    required this.icon,
    required this.activeIcon,
    this.badgeText,
    this.showDot = false,
    this.tooltip,
  });

  final String id;
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final String? badgeText;
  final bool showDot;
  final String? tooltip;
}

/// Pure UI view-model for [NeonMiniPlayer], completely decoupled from playback
/// engines or platform controllers.
@immutable
final class NeonMiniPlayerData {
  const NeonMiniPlayerData({
    required this.title,
    required this.subtitle,
    required this.playing,
    this.artwork,
    this.artworkSeed = 0,
    this.buffering = false,
    this.progress,
    this.accentColor,
    this.hasPrevious = true,
    this.hasNext = true,
    this.trackKey,
  });

  final String title;
  final String subtitle;
  final bool playing;
  final Widget? artwork;
  final int artworkSeed;
  final bool buffering;

  /// Normalized progress in `[0.0, 1.0]`. Only the thin bottom hairline listens
  /// to this value so high-frequency ticks never rebuild the mini player.
  final ValueListenable<double>? progress;
  final Color? accentColor;
  final bool hasPrevious;
  final bool hasNext;

  /// Optional stable key (e.g. track path or ID) to animate track transitions.
  final Object? trackKey;
}

/// Publishes the exact bottom clearance occupied by the floating dock + mini
/// player so descendant scroll views never have to hardcode magic paddings.
class NeonDockInset extends InheritedWidget {
  const NeonDockInset({
    required this.bottomClearance,
    required super.child,
    super.key,
  });

  final double bottomClearance;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<NeonDockInset>()
          ?.bottomClearance ??
      0.0;

  @override
  bool updateShouldNotify(NeonDockInset oldWidget) =>
      bottomClearance != oldWidget.bottomClearance;
}

/// Floating frosted-glass bottom navigation dock with sliding active capsule,
/// tactile spring feedback, dynamic 3–5 item support, and large-font resilience.
class NeonBottomDock extends StatelessWidget {
  const NeonBottomDock({
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    super.key,
    this.onReselect,
  });

  final List<NeonNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final ValueChanged<int>? onReselect;

  @override
  Widget build(BuildContext context) {
    assert(items.isNotEmpty);
    final t = context.neon;
    final metrics = context.neonMetrics;
    final clampedIndex = selectedIndex.clamp(0, items.length - 1);
    final height = metrics.dockHeight;
    final hideLabels = metrics.textScale >= 1.55 && items.length >= 5;

    return NeonFrostedSurface(
      borderRadius: BorderRadius.circular(NeonRadius.dock),
      blurSigma: 24,
      padding: const EdgeInsets.all(5),
      child: SizedBox(
        height: height - 10,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final itemWidth = constraints.maxWidth / items.length;
            return Stack(
              children: [
                AnimatedPositionedDirectional(
                  duration: NeonMotion.resolve(context, NeonMotion.control),
                  curve: NeonMotion.emphasized,
                  start: itemWidth * clampedIndex,
                  top: 0,
                  width: itemWidth,
                  height: height - 10,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: t.accentSoft,
                      borderRadius: BorderRadius.circular(NeonRadius.dock - 5),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: _DockItemTile(
                          item: items[i],
                          selected: i == clampedIndex,
                          hideLabel: hideLabels,
                          onTap: () {
                            if (i == clampedIndex) {
                              onReselect?.call(i);
                            } else {
                              onSelect(i);
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DockItemTile extends StatelessWidget {
  const _DockItemTile({
    required this.item,
    required this.selected,
    required this.hideLabel,
    required this.onTap,
  });

  final NeonNavItem item;
  final bool selected;
  final bool hideLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final fg = selected ? t.accentInk : t.muted;

    final tile = NeonPress(
      onTap: onTap,
      pressedScale: 0.93,
      haptic: NeonHapticKind.selection,
      selected: selected,
      semanticsLabel: item.tooltip ?? item.label,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedScale(
                    scale: selected && !NeonMotion.reduced(context) ? 1.07 : 1,
                    duration: NeonMotion.resolve(context, NeonMotion.control),
                    curve: NeonMotion.springSoft,
                    child: Icon(
                      selected ? item.activeIcon : item.icon,
                      size: hideLabel ? 24 : 21.5,
                      color: fg,
                    ),
                  ),
                  if (item.badgeText != null && item.badgeText!.isNotEmpty)
                    PositionedDirectional(
                      top: -5,
                      end: -12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4.5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: t.accent,
                          borderRadius: BorderRadius.circular(NeonRadius.pill),
                        ),
                        child: Text(
                          item.badgeText!,
                          style: TextStyle(
                            color: t.onAccent,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            fontFeatures: NeonTypography.tabular,
                            height: 1.1,
                          ),
                        ),
                      ),
                    )
                  else if (item.showDot)
                    PositionedDirectional(
                      top: -1,
                      end: -3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: t.accent,
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox.square(dimension: 6.5),
                      ),
                    ),
                ],
              ),
              if (!hideLabel) ...[
                const SizedBox(height: 2),
                Flexible(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.labelSmall(t).copyWith(
                      color: fg,
                      fontSize: 10.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (item.tooltip == null && !hideLabel) return tile;
    return Tooltip(message: item.tooltip ?? item.label, child: tile);
  }
}

/// Compact vertical side rail automatically used in landscape / wide viewports
/// so vertical browsing space is preserved without squashing content.
class NeonSideRail extends StatelessWidget {
  const NeonSideRail({
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    super.key,
    this.onReselect,
    this.header,
  });

  final List<NeonNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final ValueChanged<int>? onReselect;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final clampedIndex = selectedIndex.clamp(0, items.length - 1);
    final metrics = context.neonMetrics;
    final compact =
        metrics.isLargeText ||
        metrics.height - metrics.padding.vertical < 16 + 60 * items.length;
    return SafeArea(
      right: false,
      child: Container(
        width: 74,
        decoration: BoxDecoration(
          color: t.surface,
          border: Border(right: BorderSide(color: t.hairline, width: 0.8)),
        ),
        child: Column(
          children: [
            if (header != null) ...[
              const SizedBox(height: 10),
              header!,
              const SizedBox(height: 6),
            ],
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: compact ? 4 : 8,
                ),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final selected = index == clampedIndex;
                  return Padding(
                    padding: EdgeInsets.symmetric(vertical: compact ? 2 : 3),
                    child: AnimatedContainer(
                      duration: NeonMotion.resolve(context, NeonMotion.control),
                      curve: NeonMotion.emphasized,
                      height: compact ? 48 : 54,
                      decoration: BoxDecoration(
                        color: selected ? t.accentSoft : Colors.transparent,
                        borderRadius: BorderRadius.circular(NeonRadius.md),
                        border: selected
                            ? Border.all(color: t.activeBorder, width: 0.75)
                            : null,
                      ),
                      child: _DockItemTile(
                        item: items[index],
                        selected: selected,
                        hideLabel: compact,
                        onTap: () {
                          if (index == clampedIndex) {
                            onReselect?.call(index);
                          } else {
                            onSelect(index);
                          }
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tactile floating mini player capsule docked above the navigation bar.
///
/// Supports:
/// - Tap or swipe up to open the full Now Playing sheet ([onExpand])
/// - Horizontal swipe left/right with rubber-band physics & haptic detent to
///   skip to next / previous track ([onNext], [onPrevious])
/// - Zero-rebuild bottom progress hairline driven by [NeonMiniPlayerData.progress]
class NeonMiniPlayer extends StatefulWidget {
  const NeonMiniPlayer({
    required this.data,
    required this.onExpand,
    required this.onTogglePlay,
    super.key,
    this.onPrevious,
    this.onNext,
    this.onOpenQueue,
    this.playTooltip,
    this.pauseTooltip,
    this.queueTooltip,
  });

  final NeonMiniPlayerData data;
  final VoidCallback onExpand;
  final VoidCallback onTogglePlay;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onOpenQueue;
  final String? playTooltip;
  final String? pauseTooltip;
  final String? queueTooltip;

  @override
  State<NeonMiniPlayer> createState() => _NeonMiniPlayerState();
}

class _NeonMiniPlayerState extends State<NeonMiniPlayer> {
  static const _swipeThreshold = 46.0;
  double _dragX = 0;
  bool _crossedThreshold = false;

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    final next = (_dragX + details.delta.dx * 0.72).clamp(-64.0, 64.0);
    final canGo = next < 0
        ? widget.onNext != null && widget.data.hasNext
        : widget.onPrevious != null && widget.data.hasPrevious;
    final damped = canGo ? next : next * 0.25;
    final crossed = canGo && damped.abs() >= _swipeThreshold;
    if (crossed && !_crossedThreshold) {
      NeonHaptics.trigger(NeonHapticKind.light);
    }
    _crossedThreshold = crossed;
    setState(() => _dragX = damped);
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final goNext =
        (widget.onNext != null && widget.data.hasNext) &&
        (_dragX <= -_swipeThreshold || velocity < -480);
    final goPrev =
        (widget.onPrevious != null && widget.data.hasPrevious) &&
        (_dragX >= _swipeThreshold || velocity > 480);
    if (goNext) {
      if (!_crossedThreshold) NeonHaptics.trigger(NeonHapticKind.light);
      widget.onNext?.call();
    } else if (goPrev) {
      if (!_crossedThreshold) NeonHaptics.trigger(NeonHapticKind.light);
      widget.onPrevious?.call();
    }
    setState(() {
      _dragX = 0;
      _crossedThreshold = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final d = widget.data;
    final metrics = context.neonMetrics;
    final reduced = NeonMotion.reduced(context);
    final accent = d.accentColor ?? t.accent;
    final height = metrics.miniPlayerHeight;

    final swipeStrength = (_dragX.abs() / _swipeThreshold).clamp(0.0, 1.0);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) < -240) {
          NeonHaptics.trigger(NeonHapticKind.light);
          widget.onExpand();
        }
      },
      onHorizontalDragUpdate: reduced ? null : _onHorizontalDragUpdate,
      onHorizontalDragEnd: reduced ? null : _onHorizontalDragEnd,
      onHorizontalDragCancel: () => setState(() {
        _dragX = 0;
        _crossedThreshold = false;
      }),
      child: NeonFrostedSurface(
        borderRadius: BorderRadius.circular(NeonRadius.lg),
        blurSigma: 24,
        child: SizedBox(
          height: height,
          child: Stack(
            children: [
              // Directional skip cue during horizontal drag
              if (_dragX.abs() > 6)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Align(
                        alignment: _dragX > 0
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        child: Opacity(
                          opacity: swipeStrength,
                          child: Icon(
                            _dragX > 0
                                ? Icons.skip_previous_rounded
                                : Icons.skip_next_rounded,
                            size: 22,
                            color: _crossedThreshold ? accent : t.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              // Main capsule content with rubber-band horizontal offset
              AnimatedContainer(
                duration: _dragX == 0
                    ? NeonMotion.resolve(context, NeonMotion.release)
                    : Duration.zero,
                curve: NeonMotion.springSoft,
                transform: Matrix4.translationValues(
                  reduced ? 0 : _dragX * 0.45,
                  0,
                  0,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
                  child: Row(
                    spacing: 10,
                    children: [
                      Expanded(
                        child: NeonPress(
                          onTap: widget.onExpand,
                          pressedScale: 0.985,
                          haptic: NeonHapticKind.selection,
                          semanticsLabel: '${d.title}, ${d.subtitle}',
                          child: Row(
                            spacing: 10,
                            children: [
                              NeonArtwork(
                                image: d.artwork,
                                seed: d.artworkSeed,
                                size: 44,
                                radius: 10,
                              ),
                              Expanded(
                                child: AnimatedSwitcher(
                                  duration: NeonMotion.resolve(
                                    context,
                                    NeonMotion.quick,
                                  ),
                                  layoutBuilder: (current, previous) => Stack(
                                    alignment: AlignmentDirectional.centerStart,
                                    children: [...previous, ?current],
                                  ),
                                  child: Column(
                                    key: ValueKey(
                                      d.trackKey ?? '${d.title}|${d.subtitle}',
                                    ),
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        d.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: NeonTypography.bodyLarge(t)
                                            .copyWith(fontSize: 14),
                                      ),
                                      if (d.subtitle.trim().isNotEmpty) ...[
                                        const SizedBox(height: 1),
                                        Text(
                                          d.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: NeonTypography.bodySmall(t)
                                              .copyWith(fontSize: 12),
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
                      NeonPlayPauseButton(
                        playing: d.playing,
                        loading: d.buffering,
                        size: 38,
                        prominent: false,
                        accentColor: accent,
                        tooltip: d.playing
                            ? widget.pauseTooltip
                            : widget.playTooltip,
                        onPressed: widget.onTogglePlay,
                      ),
                      if (widget.onOpenQueue != null)
                        NeonIconPill(
                          icon: Icons.queue_music_rounded,
                          size: 38,
                          iconSize: 20,
                          color: t.ink,
                          tooltip: widget.queueTooltip,
                          onPressed: widget.onOpenQueue,
                        )
                      else if (widget.onNext != null)
                        NeonIconPill(
                          icon: Icons.skip_next_rounded,
                          size: 38,
                          iconSize: 22,
                          color: t.ink,
                          onPressed: d.hasNext ? widget.onNext : null,
                        ),
                    ],
                  ),
                ),
              ),
              // Razor-thin progress hairline along bottom edge
              if (d.progress != null)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 0,
                  child: RepaintBoundary(
                    child: ValueListenableBuilder<double>(
                      valueListenable: d.progress!,
                      builder: (context, value, _) {
                        final clamped = value.clamp(0.0, 1.0);
                        return SizedBox(
                          height: 2.4,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              NeonRadius.pill,
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ColoredBox(
                                  color: t.trackInactive.withValues(alpha: .55),
                                ),
                                FractionallySizedBox(
                                  alignment: AlignmentDirectional.centerStart,
                                  widthFactor: clamped,
                                  child: ColoredBox(color: accent),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Coordinates the floating [NeonMiniPlayer] + [NeonBottomDock] stack at the
/// bottom of the viewport with smooth collapse when the keyboard opens.
class NeonDockStack extends StatelessWidget {
  const NeonDockStack({
    required this.navItems,
    required this.selectedIndex,
    required this.onSelectNav,
    super.key,
    this.onReselectNav,
    this.miniPlayer,
    this.showNav = true,
  });

  final List<NeonNavItem> navItems;
  final int selectedIndex;
  final ValueChanged<int> onSelectNav;
  final ValueChanged<int>? onReselectNav;
  final Widget? miniPlayer;
  final bool showNav;

  @override
  Widget build(BuildContext context) {
    final metrics = context.neonMetrics;
    final hPad = math.min(metrics.pagePadding, 16.0);
    final bottomPad = math.max(10.0, metrics.padding.bottom + 6);

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, bottomPad),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonAnimatedSize(
              alignment: Alignment.bottomCenter,
              child: miniPlayer == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: EdgeInsets.only(
                        bottom: showNav ? metrics.dockGap : 0,
                      ),
                      child: miniPlayer,
                    ),
            ),
            if (showNav)
              NeonBottomDock(
                items: navItems,
                selectedIndex: selectedIndex,
                onSelect: onSelectNav,
                onReselect: onReselectNav,
              ),
          ],
        ),
      ),
    );
  }
}

/// Top-level adaptive mobile application shell.
///
/// Automatically renders a floating frosted bottom dock on portrait phones and
/// switches to a compact left [NeonSideRail] on landscape / wide screens, while
/// publishing exact scroll clearance through [NeonDockInset].
class NeonAppScaffold extends StatelessWidget {
  const NeonAppScaffold({
    required this.body,
    required this.navItems,
    required this.selectedIndex,
    required this.onSelectNav,
    super.key,
    this.onReselectNav,
    this.miniPlayer,
    this.railHeader,
    this.ambientPrimary,
    this.ambientSecondary,
    this.hideDockOnKeyboard = true,
    this.showDock = true,
  });

  final Widget body;
  final List<NeonNavItem> navItems;
  final int selectedIndex;
  final ValueChanged<int> onSelectNav;
  final ValueChanged<int>? onReselectNav;
  final Widget? miniPlayer;
  final Widget? railHeader;
  final Color? ambientPrimary;
  final Color? ambientSecondary;
  final bool hideDockOnKeyboard;
  final bool showDock;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final sideRail = metrics.useSideRail && showDock;
    final hideBottom = hideDockOnKeyboard && metrics.keyboardVisible;
    final showBottomNav = showDock && !sideRail && !hideBottom;
    final showMini = miniPlayer != null && !hideBottom;

    final bottomClearance =
        (showBottomNav ? metrics.dockHeight : 0.0) +
        (showMini ? metrics.miniPlayerHeight : 0.0) +
        (showBottomNav && showMini ? metrics.dockGap : 0.0) +
        (showBottomNav || showMini
            ? math.max(12.0, metrics.padding.bottom + 8)
            : metrics.padding.bottom);

    final mainContent = NeonDockInset(
      bottomClearance: bottomClearance,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (ambientPrimary != null)
            NeonAmbientBackdrop(
              primary: ambientPrimary!,
              secondary: ambientSecondary,
              intensity: t.isDark ? 0.14 : 0.075,
            ),
          body,
          // A full-bleed list can scroll behind the transparent Android bars.
          // Keep its text clear of both the three keys and the gesture handle.
          if (!hideBottom && metrics.padding.bottom > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: metrics.padding.bottom + 32,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, 22 / (metrics.padding.bottom + 32)],
                      colors: [t.canvas.withValues(alpha: 0), t.canvas],
                    ),
                  ),
                ),
              ),
            ),
          if (showBottomNav || showMini)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Align(
                alignment: Alignment.bottomCenter,
                // These two equal-radius blur filters never overlap. Share a
                // backdrop pass without grouping content or modal surfaces.
                child: BackdropGroup(
                  child: NeonDockStack(
                    navItems: navItems,
                    selectedIndex: selectedIndex,
                    onSelectNav: onSelectNav,
                    onReselectNav: onReselectNav,
                    miniPlayer: showMini ? miniPlayer : null,
                    showNav: showBottomNav,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: t.canvas,
      resizeToAvoidBottomInset: true,
      body: sideRail
          ? Row(
              children: [
                NeonSideRail(
                  items: navItems,
                  selectedIndex: selectedIndex,
                  onSelect: onSelectNav,
                  onReselect: onReselectNav,
                  header: railHeader,
                ),
                Expanded(child: mainContent),
              ],
            )
          : mainContent,
    );
  }
}
