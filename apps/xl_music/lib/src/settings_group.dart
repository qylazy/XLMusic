import 'package:material_ui/material_ui.dart';

import 'design.dart';
import 'motion.dart';
import 'playback_popover.dart';

/// Shared card framing for preferences and optional connection settings.
class SettingsGroup extends StatelessWidget {
  static const compactWidth = 326.0;

  const SettingsGroup({
    required this.title,
    required this.rows,
    this.icon,
    super.key,
  });
  final String title;
  final List<Widget> rows;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: p.shadow.withValues(alpha: p.isDark ? .38 : .08),
              blurRadius: p.isDark ? 18 : 20,
              spreadRadius: -4,
              offset: Offset(0, p.isDark ? 8 : 6),
            ),
          ],
        ),
        child: Material(
          animationDuration: Motion.duration(context, Motion.normal),
          color: p.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: p.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 15, 18, 12),
                child: Row(
                  spacing: 11,
                  children: [
                    if (icon != null)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: p.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: p.accent.withValues(
                              alpha: p.isDark ? .30 : .22,
                            ),
                          ),
                        ),
                        child: SizedBox.square(
                          dimension: 30,
                          child: Icon(icon, size: 17, color: p.accentInk),
                        ),
                      ),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: p.ink,
                                fontSize: 16.5,
                                height: 1.25,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.25,
                                fontFamilyFallback: musicFontFallback,
                              ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 18,
                endIndent: 18,
                color: p.line.withValues(alpha: p.isDark ? .85 : .75),
              ),
              const SizedBox(height: 6),
              for (var index = 0; index < rows.length; index++) ...[
                if (index > 0)
                  LayoutBuilder(
                    builder: (context, bounds) => Divider(
                      height: 1,
                      indent: bounds.maxWidth < compactWidth ? 18 : 58,
                      endIndent: 18,
                      color: p.line.withValues(alpha: p.isDark ? .75 : .65),
                    ),
                  ),
                rows[index],
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingRow extends StatelessWidget {
  const SettingRow({
    required this.icon,
    required this.title,
    this.description,
    this.trailing,
    this.stacked,
    this.expansion,
    this.onTap,
    this.singleLine = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? description;
  final Widget? trailing, stacked, expansion;
  final VoidCallback? onTap;
  final bool singleLine;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final row = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: onTap == null ? 16 : 8,
        vertical: 8,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxWidth < SettingsGroup.compactWidth - 32;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                child: Row(
                  spacing: compact ? 8 : 12,
                  children: [
                    if (!compact)
                      SizedBox(
                        width: 28,
                        child: Icon(icon, size: 18, color: p.muted),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          Text(
                            title,
                            maxLines: singleLine ? 1 : null,
                            overflow: singleLine ? TextOverflow.ellipsis : null,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: p.ink,
                            ),
                          ),
                          if (description case final detail?)
                            Text(
                              detail,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.4,
                                color: p.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (trailing case final control?)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth * .48,
                        ),
                        child: control,
                      )
                    else if (onTap != null)
                      Icon(
                        Icons.chevron_right_rounded,
                        color: p.muted,
                        size: 20,
                      ),
                  ],
                ),
              ),
              if (stacked != null || expansion != null)
                Padding(
                  padding: EdgeInsets.only(
                    top: expansion == null ? 4 : 0,
                    left: compact ? 0 : 40,
                  ),
                  child: expansion ?? stacked,
                ),
            ],
          );
        },
      ),
    );
    if (onTap == null) return row;
    return _SettingsLink(onTap: onTap!, child: row);
  }
}

class _SettingsLink extends StatefulWidget {
  const _SettingsLink({required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_SettingsLink> createState() => _SettingsLinkState();
}

class _SettingsLinkState extends State<_SettingsLink> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      child: TactilePress(
        onTap: widget.onTap,
        pressedScale: .985,
        hoverScale: 1,
        onHoverChanged: (hovered) => setState(() => _hovered = hovered),
        child: AnimatedContainer(
          margin: const EdgeInsets.symmetric(horizontal: 8),
          transform: Matrix4.translationValues(
            _hovered && !Motion.reduced(context) ? 3 : 0,
            0,
            0,
          ),
          duration: Motion.duration(context, Motion.fast),
          curve: Motion.emphasized,
          decoration: BoxDecoration(
            color: _hovered ? p.rowHover : p.rowHover.withValues(alpha: 0),
            borderRadius: actionButtonRadius,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class SettingChoice<T> extends StatelessWidget {
  const SettingChoice({
    required this.selection,
    required this.values,
    required this.label,
    this.onSelect,
    this.menuWidth = 174,
    super.key,
  });
  final T selection;
  final double menuWidth;
  final List<T> values;
  final String Function(T) label;
  final ValueChanged<T>? onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PlaybackPopover(
      label: label(selection),
      icon: Icons.keyboard_arrow_down_rounded,
      width: menuWidth,
      above: false,
      openOnHover: false,
      enabled: onSelect != null,
      preferredHeight: values.length * 36.0 + 10,
      builder: (context, dismiss) => MusicMenuList(
        items: [
          for (final value in values)
            (
              label: label(value),
              icon: null,
              selected: selection == value,
              action: () {
                dismiss();
                onSelect?.call(value);
              },
            ),
        ],
      ),
      trigger: TactilePress(
        enabled: onSelect != null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          decoration: BoxDecoration(
            color: p.panelMuted,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.line),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Flexible(
                child: Text(
                  label(selection),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: onSelect == null ? p.subtle : p.ink,
                  ),
                ),
              ),
              Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: p.muted),
            ],
          ),
        ),
      ),
    );
  }
}
