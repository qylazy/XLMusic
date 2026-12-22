import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'design.dart';
import 'motion.dart';

/// Neighboring transport tools share one hover surface.
class PlaybackPopoverGroup {
  bool Function()? _yieldOpenPanel;

  bool claim(bool Function() yieldPanel) {
    final previous = _yieldOpenPanel;
    if (previous != null && previous != yieldPanel && !previous()) return false;
    _yieldOpenPanel = yieldPanel;
    return true;
  }

  void release(bool Function() yieldPanel) {
    if (_yieldOpenPanel == yieldPanel) _yieldOpenPanel = null;
  }
}

/// A playback tool that opens on pointer hover. Touch and keyboard activation
/// remain available on devices that cannot hover.
class PlaybackPopover extends StatefulWidget {
  const PlaybackPopover({
    required this.label,
    required this.icon,
    required this.width,
    required this.builder,
    this.size = 36,
    this.above = true,
    this.selected = false,
    this.quietSelection = false,
    this.tooltip = false,
    this.panelColor,
    this.panelRadius = 14,
    this.preferredHeight = 142,
    this.group,
    this.openOnHover = true,
    this.enabled = true,
    this.trigger,
    super.key,
  });

  final String label;
  final IconData icon;
  final double width;
  final Widget Function(BuildContext context, VoidCallback dismiss) builder;
  final double size;
  final bool above;
  final bool selected;
  final bool quietSelection;
  final bool tooltip;
  final Color? panelColor;
  final double panelRadius;
  final double preferredHeight;
  final PlaybackPopoverGroup? group;
  final bool openOnHover;
  final bool enabled;
  final Widget? trigger;

  @override
  State<PlaybackPopover> createState() => _PlaybackPopoverState();
}

class _PlaybackPopoverState extends State<PlaybackPopover>
    with SingleTickerProviderStateMixin {
  final _portal = OverlayPortalController();
  final _triggerFocus = FocusNode();
  final _panelFocus = FocusScopeNode();
  final _pressedPointers = <int>{};
  late final _animation = AnimationController(vsync: this);
  Timer? _pending;
  bool _overTrigger = false;
  bool _overPanel = false;
  bool _focusVisible = false;
  bool _open = false;

  void _show({bool focus = false}) {
    if (!widget.enabled) return;
    _pending?.cancel();
    if (!_open) {
      if (widget.group?.claim(_supersede) == false) return;
      setState(() => _open = true);
      _portal.show();
      _animation.duration = focus
          ? Duration.zero
          : Motion.duration(context, Motion.normal);
      _animation.reverseDuration = Motion.duration(context, Motion.fast);
      _animation.animateTo(1, curve: Motion.emphasized);
    }
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _open) _panelFocus.nextFocus();
      });
    }
  }

  bool _supersede() {
    if (_pressedPointers.isNotEmpty) return false;
    _close(immediate: true);
    return true;
  }

  void _close({bool immediate = false}) {
    _pending?.cancel();
    if (!_open && !immediate) return;
    final restoreFocus = _open && _panelFocus.hasFocus;
    if (_open) setState(() => _open = false);
    _overPanel = false;
    _pressedPointers.clear();
    if (restoreFocus) _triggerFocus.requestFocus();
    if (immediate || restoreFocus || Motion.reduced(context)) {
      widget.group?.release(_supersede);
      _animation.value = 0;
      _portal.hide();
      return;
    }
    unawaited(
      _animation.animateBack(0, curve: Motion.easeOut).then((_) {
        if (mounted && !_open) {
          widget.group?.release(_supersede);
          _portal.hide();
        }
      }),
    );
  }

  void _scheduleClose() {
    _pending?.cancel();
    if (widget.openOnHover &&
        !_overTrigger &&
        !_overPanel &&
        _pressedPointers.isEmpty) {
      _pending = Timer(const Duration(milliseconds: 190), _close);
    }
  }

  void _release(PointerEvent event) {
    _pressedPointers.remove(event.pointer);
    _scheduleClose();
  }

  void _activate() => _open ? _close(immediate: true) : _show(focus: true);

  void _tap() => _open ? _close() : _show();

  Widget _triggerTooltip(Widget child) =>
      widget.tooltip ? Tooltip(message: widget.label, child: child) : child;

  @override
  void dispose() {
    _pending?.cancel();
    widget.group?.release(_supersede);
    _animation.dispose();
    _triggerFocus.dispose();
    _panelFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final group = widget.group != null;
    final highlighted = _open || _overTrigger;
    final tinted = highlighted || (widget.selected && !widget.quietSelection);
    final tint = group
        ? p.accent.withValues(alpha: tinted ? (p.isDark ? .17 : .12) : 0)
        : (tinted ? p.accentSoft : p.accentSoft.withValues(alpha: 0));
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) {
        final target = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        final aboveSpace = target.top;
        final belowSpace = info.overlaySize.height - target.bottom;
        final available = widget.above ? aboveSpace : belowSpace;
        final other = widget.above ? belowSpace : aboveSpace;
        final above = available < widget.preferredHeight && other > available
            ? !widget.above
            : widget.above;
        final layout = _PlaybackPopoverLayout(target, widget.width, above);
        final anchor = layout.anchor(info.overlaySize);
        return CustomSingleChildLayout(
          delegate: layout,
          child: IgnorePointer(
            ignoring: !_open,
            child: FadeTransition(
              opacity: _animation.drive(CurveTween(curve: Curves.easeOutCubic)),
              child: AnimatedBuilder(
                animation: _animation,
                builder: (context, child) {
                  if (Motion.reduced(context)) return child!;
                  final remaining = 1 - _animation.value;
                  return Transform.translate(
                    offset: Offset(0, (above ? 8 : -8) * remaining),
                    transformHitTests: false,
                    child: Transform.scale(
                      scale: 1 - .07 * remaining,
                      transformHitTests: false,
                      alignment: anchor,
                      child: child,
                    ),
                  );
                },
                child: MouseRegion(
                  onEnter: (_) {
                    _overPanel = true;
                    _pending?.cancel();
                  },
                  onExit: (_) {
                    _overPanel = false;
                    _scheduleClose();
                  },
                  child: TapRegion(
                    groupId: this,
                    onTapOutside: (_) => _close(),
                    child: Listener(
                      onPointerDown: (event) {
                        _pressedPointers.add(event.pointer);
                        _pending?.cancel();
                      },
                      onPointerUp: _release,
                      onPointerCancel: _release,
                      child: CallbackShortcuts(
                        bindings: {
                          const SingleActivator(
                            LogicalKeyboardKey.escape,
                          ): () =>
                              _close(immediate: true),
                        },
                        child: FocusScope(
                          node: _panelFocus,
                          child: Material(
                            color: widget.panelColor ?? p.panel,
                            surfaceTintColor: Colors.transparent,
                            clipBehavior: Clip.antiAlias,
                            elevation: p.isDark ? 12 : 8,
                            shadowColor: p.shadow,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                widget.panelRadius,
                              ),
                              side: BorderSide(color: p.lineStrong),
                            ),
                            child: widget.builder(context, _close),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: TapRegion(
        groupId: this,
        child: MouseRegion(
          cursor: widget.enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (event) {
            if (event.kind != PointerDeviceKind.mouse || !widget.enabled) {
              return;
            }
            setState(() => _overTrigger = true);
            _pending?.cancel();
            if (widget.openOnHover && !_open) {
              _pending = Timer(const Duration(milliseconds: 100), _show);
            }
          },
          onExit: (_) {
            setState(() => _overTrigger = false);
            _scheduleClose();
          },
          child: FocusableActionDetector(
            enabled: widget.enabled,
            focusNode: _triggerFocus,
            onShowFocusHighlight: (value) =>
                setState(() => _focusVisible = value),
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  _activate();
                  return null;
                },
              ),
            },
            child: Semantics(
              label: widget.tooltip ? null : widget.label,
              button: true,
              enabled: widget.enabled,
              expanded: _open,
              onTap: widget.enabled ? _activate : null,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                supportedDevices: !widget.openOnHover
                    ? null
                    : const {
                        PointerDeviceKind.touch,
                        PointerDeviceKind.stylus,
                        PointerDeviceKind.invertedStylus,
                      },
                onTap: widget.enabled ? _tap : null,
                child: _triggerTooltip(
                  widget.trigger ??
                      AnimatedContainer(
                        duration: Motion.duration(context, Motion.fast),
                        curve: Motion.easeOut,
                        width: widget.size,
                        height: widget.size,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: tint,
                          border: Border.all(
                            color: _focusVisible
                                ? p.accentInk
                                : _open && !group
                                ? p.lineStrong
                                : p.lineStrong.withValues(alpha: 0),
                          ),
                        ),
                        child: Icon(
                          widget.icon,
                          size: 19,
                          color: highlighted || widget.selected
                              ? p.accentInk
                              : p.muted,
                        ),
                      ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaybackPopoverLayout extends SingleChildLayoutDelegate {
  const _PlaybackPopoverLayout(this.target, this.width, this.above);

  final Rect target;
  final double width;
  final bool above;

  static const _gap = 6.0;

  double _panelWidth(double available) =>
      width.clamp(0.0, (available - 2 * _gap).clamp(0.0, double.infinity));

  double _left(double available, double panelWidth) =>
      (target.center.dx - panelWidth / 2).clamp(
        _gap,
        (available - panelWidth - _gap).clamp(_gap, double.infinity),
      );

  // A menu against a window edge is clamped inwards. Its attachment point
  // still belongs to the button rather than to the panel's geometric centre.
  Alignment anchor(Size overlay) {
    final span = _panelWidth(overlay.width);
    final x = span == 0
        ? .5
        : ((target.center.dx - _left(overlay.width, span)) / span).clamp(
            0.0,
            1.0,
          );
    return Alignment(2 * x - 1, above ? 1 : -1);
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: _panelWidth(constraints.maxWidth))
          .copyWith(
            maxHeight:
                (above ? target.top : constraints.maxHeight - target.bottom)
                    .clamp(_gap * 2, constraints.maxHeight) -
                _gap * 2,
          );

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    _left(size.width, childSize.width),
    above ? target.top - childSize.height - _gap : target.bottom + _gap,
  );

  @override
  bool shouldRelayout(_PlaybackPopoverLayout oldDelegate) =>
      target != oldDelegate.target ||
      width != oldDelegate.width ||
      above != oldDelegate.above;
}

typedef MusicMenuItem = ({
  String label,
  IconData? icon,
  bool selected,
  VoidCallback action,
});

/// The same inset panel and moving accent used by the loop selector.
class MusicMenuList extends StatefulWidget {
  const MusicMenuList({required this.items, super.key});

  final List<MusicMenuItem> items;

  @override
  State<MusicMenuList> createState() => _MusicMenuListState();
}

class _MusicMenuListState extends State<MusicMenuList> {
  int? _hovered;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    const extent = 36.0;
    final selected = widget.items.indexWhere((item) => item.selected);
    final index = _hovered ?? selected;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(5),
      child: Stack(
        children: [
          if (index >= 0)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                child: TweenAnimationBuilder<Rect>(
                  tween: SlidingHighlightTween(
                    Rect.fromLTWH(0, index * extent, 0, extent),
                  ),
                  duration: Motion.duration(context, Motion.menu),
                  builder: (_, area, child) => Transform.translate(
                    offset: Offset(0, area.top),
                    child: Transform.scale(
                      scaleY: area.height / extent,
                      child: child,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: p.isDark ? .20 : .15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: p.accent.withValues(alpha: p.isDark ? .24 : .18),
                      ),
                    ),
                    child: const SizedBox(height: extent),
                  ),
                ),
              ),
            ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, item) in widget.items.indexed)
                MouseRegion(
                  onEnter: (event) {
                    if (event.kind == PointerDeviceKind.mouse) {
                      setState(() => _hovered = i);
                    }
                  },
                  onExit: (_) {
                    if (_hovered == i) setState(() => _hovered = null);
                  },
                  child: SizedBox(
                    height: extent,
                    child: Semantics(
                      selected: item.selected,
                      child: TextButton(
                        style: actionButtonStyle.copyWith(
                          fixedSize: const WidgetStatePropertyAll(
                            Size.fromHeight(extent),
                          ),
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 10),
                          ),
                          foregroundColor: WidgetStatePropertyAll(
                            item.selected || _hovered == i
                                ? p.accentInk
                                : p.ink,
                          ),
                          overlayColor: WidgetStateProperty.resolveWith(
                            (states) =>
                                states.contains(WidgetState.pressed) ||
                                    states.contains(WidgetState.focused)
                                ? p.accent.withValues(alpha: .13)
                                : p.accent.withValues(alpha: 0),
                          ),
                        ),
                        onPressed: item.action,
                        child: Row(
                          spacing: 8,
                          children: [
                            if (item.icon != null) Icon(item.icon, size: 17),
                            Expanded(
                              child: Text(
                                item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (item.selected)
                              const Icon(Icons.check_rounded, size: 15),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
