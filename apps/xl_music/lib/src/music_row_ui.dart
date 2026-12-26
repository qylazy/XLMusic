import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

import 'account_ui.dart';
import 'accounts/models.dart';
import 'design.dart';
import 'motion_tokens.dart';

/// Compact desktop actions share the row's material and keep an independent
/// keyboard outline. No per-cell ink animation or theme resolution on scroll.
class MusicRowAction extends StatefulWidget {
  const MusicRowAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.favorite = false,
    super.key,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback? onPressed;
  final bool favorite;

  @override
  State<MusicRowAction> createState() => _MusicRowActionState();
}

class _MusicRowActionState extends State<MusicRowAction> {
  bool _hover = false;
  bool _focus = false;
  bool _press = false;

  void _pressing(bool down) {
    if (mounted && down != _press) setState(() => _press = down);
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.onPressed;
    final enabled = action != null;
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      child: Tooltip(
        message: widget.tooltip,
        positionDelegate: widget.favorite ? favoriteTooltipPosition : null,
        child: FocusableActionDetector(
          enabled: enabled,
          mouseCursor: enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                action?.call();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: action,
            onTapDown: enabled ? (_) => _pressing(true) : null,
            onTapUp: enabled ? (_) => _pressing(false) : null,
            onTapCancel: enabled ? () => _pressing(false) : null,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: enabled && (_hover || _press)
                    ? p.ink.withValues(alpha: _press ? .13 : .07)
                    : null,
                border: _focus && enabled
                    ? Border.all(color: p.accentInk)
                    : null,
              ),
              child: Center(
                child: _press && !Motion.reduced(context)
                    ? Transform.scale(scale: .92, child: widget.icon)
                    : widget.icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Keep the label on this row, clear of the adjacent play control.
Offset favoriteTooltipPosition(TooltipPositionContext p) => Offset(
  (p.target.dx - p.targetSize.width / 2 - 56 - p.tooltipSize.width).clamp(
    4.0,
    double.infinity,
  ),
  (p.target.dy - p.tooltipSize.height / 2).clamp(
    4.0,
    (p.overlaySize.height - p.tooltipSize.height - 4).clamp(
      4.0,
      double.infinity,
    ),
  ),
);

/// Hover has no exit animation. Keyboard focus uses an independent outline.
class MusicRowSurface extends StatefulWidget {
  const MusicRowSurface({
    required this.onTap,
    required this.builder,
    super.key,
  });

  final VoidCallback? onTap;
  final Widget Function(bool hovered, bool focused) builder;

  @override
  State<MusicRowSurface> createState() => _MusicRowSurfaceState();
}

class _MusicRowSurfaceState extends State<MusicRowSurface> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final activate = widget.onTap;
    final content = widget.builder(_hovered, activate != null && _focused);
    return MouseRegion(
      onEnter: (event) {
        if (event.kind == PointerDeviceKind.mouse) {
          setState(() => _hovered = true);
        }
      },
      onExit: (_) => setState(() => _hovered = false),
      cursor: activate == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: activate == null
          ? content
          : FocusableActionDetector(
              onShowFocusHighlight: (value) => setState(() => _focused = value),
              actions: {
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    activate();
                    return null;
                  },
                ),
              },
              child: Semantics(
                button: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: activate,
                  child: content,
                ),
              ),
            ),
    );
  }
}

class MusicTrackTitle extends StatelessWidget {
  const MusicTrackTitle({
    required this.title,
    required this.color,
    required this.sourceLabel,
    this.platform,
    super.key,
  });

  final String title;
  final Color color;
  final MusicPlatform? platform;
  final String sourceLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              height: 1.32,
              color: color,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.15,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: sourceLabel,
          child: Opacity(
            opacity: platform == null ? .62 : 1.0,
            child: AccountPlatformIcon(
              platform: platform,
              size: platform == null ? 15 : 18,
            ),
          ),
        ),
      ],
    );
  }
}

BoxDecoration musicRowDecoration(
  MusicPalette p,
  bool hovered,
  bool focused, {
  bool active = false,
  bool emphasizeCurrent = false,
}) => active
    ? BoxDecoration(
        color: Color.alphaBlend(
          p.accent.withValues(
            alpha: emphasizeCurrent
                ? (hovered ? (p.isDark ? .26 : .22) : (p.isDark ? .19 : .14))
                : (hovered ? (p.isDark ? .20 : .15) : (p.isDark ? .13 : .085)),
          ),
          p.canvas,
        ),
        borderRadius: actionButtonRadius,
        border: Border.all(
          color: focused
              ? p.accent
              : p.accent.withValues(
                  alpha: emphasizeCurrent
                      ? (p.isDark ? .36 : .30)
                      : (p.isDark ? .26 : .20),
                ),
        ),
      )
    : _idleMusicRowDecoration(p, hovered, focused);

BoxDecoration _idleMusicRowDecoration(
  MusicPalette p,
  bool hovered,
  bool focused,
) => BoxDecoration(
  color: hovered ? p.rowHover : Colors.transparent,
  borderRadius: actionButtonRadius,
  border: Border.all(color: focused ? p.accent : Colors.transparent),
);

String musicPlatformName(MusicPlatform? platform) =>
    platform?.displayName ?? appLanguage.value.text('本地音乐', 'Local music');
