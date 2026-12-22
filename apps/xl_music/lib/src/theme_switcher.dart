import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'appearance.dart';
import 'design.dart';
import 'motion.dart';
import 'playback_popover.dart';

const _modes = [
  (ThemeMode.light, '白天', Icons.wb_sunny_rounded, '清爽明亮的日间配色'),
  (ThemeMode.dark, '夜间', Icons.dark_mode_rounded, '柔和舒适的夜间配色'),
  (ThemeMode.system, '跟随系统', Icons.brightness_auto_rounded, '随系统外观自动切换'),
];

String appearanceLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.light => appLanguage.value.text('白天', 'Light'),
  ThemeMode.dark => appLanguage.value.text('夜间', 'Dark'),
  ThemeMode.system => appLanguage.value.text('跟随系统', 'System'),
};

String appearanceDescription(ThemeMode mode) => switch (mode) {
  ThemeMode.light => appLanguage.value.text('当前为清爽明亮的白天模式', 'Light appearance'),
  ThemeMode.dark => appLanguage.value.text('当前为柔和护眼的夜间模式', 'Dark appearance'),
  ThemeMode.system => appLanguage.value.text(
    '跟随系统外观自动切换白天与夜间',
    'Follow system appearance',
  ),
};

IconData appearanceIcon(ThemeMode mode) => switch (mode) {
  ThemeMode.light => Icons.wb_sunny_rounded,
  ThemeMode.dark => Icons.dark_mode_rounded,
  ThemeMode.system => Icons.brightness_auto_rounded,
};

/// Smooth 3-way segmented control for switching between 「白天」「夜间」「跟随系统」.
/// Directly reads and updates the shared [appearance] notifier.
class AppearanceSegmentedControl extends StatelessWidget {
  const AppearanceSegmentedControl({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearance,
      builder: (context, current, _) {
        final index = _modes.indexWhere((m) => m.$1 == current).clamp(0, 2);
        final alignX = index == 0
            ? -1.0
            : index == 1
            ? 0.0
            : 1.0;

        return Container(
          height: compact ? 50 : 42,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: p.isDark
                ? p.panelMuted
                : Color.lerp(p.panelMuted, p.line, .35),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: p.line),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final segmentWidth = constraints.maxWidth / _modes.length;
              return Stack(
                children: [
                  AnimatedAlign(
                    duration: Motion.duration(context, Motion.page),
                    curve: Motion.emphasized,
                    alignment: Alignment(alignX, 0),
                    child: Container(
                      width: segmentWidth,
                      height: double.infinity,
                      decoration: BoxDecoration(
                        color: p.panel,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: p.accent.withValues(
                            alpha: p.isDark ? .30 : .22,
                          ),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: p.isDark
                                ? p.accent.withValues(alpha: .10)
                                : p.shadow.withValues(alpha: .12),
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (final (mode, label, icon, _) in _modes)
                        Expanded(
                          child: _SegmentTile(
                            label: tr(context, label, switch (mode) {
                              ThemeMode.light => 'Light',
                              ThemeMode.dark => 'Dark',
                              ThemeMode.system => 'System',
                            }),
                            icon: icon,
                            selected: current == mode,
                            compact: compact || segmentWidth < 88,
                            onTap: () => appearance.value = mode,
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _SegmentTile extends StatefulWidget {
  const _SegmentTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  State<_SegmentTile> createState() => _SegmentTileState();
}

class _SegmentTileState extends State<_SegmentTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final selected = widget.selected;
    final fg = selected
        ? p.accentInk
        : _hovered
        ? p.ink
        : p.muted;

    final reduced = Motion.reduced(context);
    final glyph = AnimatedScale(
      scale: selected && !reduced ? 1.12 : 1.0,
      duration: Motion.duration(context, Motion.normal),
      curve: selected ? Motion.spring : Motion.easeOut,
      child: Icon(widget.icon, size: 15.5, color: fg),
    );
    return Tooltip(
      message: widget.label,
      child: Semantics(
        button: true,
        selected: selected,
        label: widget.label,
        child: TactilePress(
          onTap: widget.onTap,
          pressedScale: 0.94,
          onHoverChanged: (v) => setState(() => _hovered = v),
          child: Center(
            child: widget.compact
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      glyph,
                      const SizedBox(height: 2),
                      Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: selected ? p.ink : fg,
                          height: 1.1,
                        ),
                      ),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        glyph,
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: selected ? p.ink : fg,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Compact header button that opens a crisp menu to switch between
/// 「白天」「夜间」「跟随系统」 on mobile and narrow viewports.
class AppearanceMenuButton extends StatefulWidget {
  const AppearanceMenuButton({super.key, this.showLabel = false});

  final bool showLabel;

  @override
  State<AppearanceMenuButton> createState() => _AppearanceMenuButtonState();
}

class _AppearanceMenuButtonState extends State<AppearanceMenuButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appearance,
      builder: (context, current, _) {
        final icon = appearanceIcon(current);
        final label = appearanceLabel(current);
        return TactilePress(
          pressedScale: 0.94,
          onHoverChanged: (v) => setState(() => _hovered = v),
          child: PlaybackPopover(
            label: tr(context, '切换外观主题', 'Change theme'),
            icon: icon,
            width: 166,
            tooltip: true,
            above: false,
            openOnHover: false,
            builder: (_, dismiss) => MusicMenuList(
              items: [
                for (final (mode, _, modeIcon, _) in _modes)
                  (
                    label: appearanceLabel(mode),
                    icon: modeIcon,
                    selected: current == mode,
                    action: () {
                      dismiss();
                      appearance.value = mode;
                    },
                  ),
              ],
            ),
            trigger: AnimatedContainer(
              duration: Motion.duration(context, Motion.fast),
              height: 36,
              padding: EdgeInsets.symmetric(
                horizontal: widget.showLabel ? 11 : 9,
              ),
              decoration: BoxDecoration(
                color: _hovered ? p.panelHover : p.panel,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: _hovered ? p.lineStrong : p.line),
                boxShadow: p.isDark
                    ? const []
                    : [
                        BoxShadow(
                          color: p.shadow,
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: Motion.duration(context, Motion.fast),
                    transitionBuilder: (child, anim) => Motion.reduced(context)
                        ? child
                        : FadeTransition(
                            opacity: anim,
                            child: ScaleTransition(
                              scale: Tween<double>(
                                begin: 0.8,
                                end: 1.0,
                              ).animate(anim),
                              child: child,
                            ),
                          ),
                    child: Icon(
                      icon,
                      key: ValueKey(current),
                      size: 17,
                      color: p.accentInk,
                    ),
                  ),
                  if (widget.showLabel) ...[
                    const SizedBox(width: 5),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 15,
                      color: p.subtle,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
