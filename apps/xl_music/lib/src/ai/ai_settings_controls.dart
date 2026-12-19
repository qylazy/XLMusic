part of 'ai_settings.dart';

class _TileIcon extends StatelessWidget {
  const _TileIcon(this.icon, {required this.active});
  final IconData icon;
  final bool active;
  @override
  Widget build(BuildContext context) => Icon(
    icon,
    size: 18,
    color: active ? context.palette.accentInk : context.palette.muted,
  );
}

class _Picker<T> extends StatelessWidget {
  const _Picker({
    required this.value,
    required this.values,
    required this.label,
    required this.onPick,
    super.key,
  });
  final T value;
  final List<T> values;
  final String Function(T) label;
  final ValueChanged<T>? onPick;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return LayoutBuilder(
      builder: (context, bounds) => PlaybackPopover(
        label: label(value),
        width: math.min(400, bounds.maxWidth),
        icon: Icons.keyboard_arrow_down_rounded,
        enabled: onPick != null,
        above: false,
        openOnHover: false,
        preferredHeight: values.length * 36.0 + 10,
        builder: (context, dismiss) => MusicMenuList(
          items: [
            for (final v in values)
              (
                label: label(v),
                icon: null,
                selected: value == v,
                action: () {
                  dismiss();
                  if (v != value) onPick?.call(v);
                },
              ),
          ],
        ),
        trigger: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            color: p.panelMuted,
            border: Border.all(color: p.line),
          ),
          child: Row(
            spacing: 6,
            children: [
              Expanded(
                child: Text(
                  label(value),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: p.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.keyboard_arrow_down_rounded, size: 17, color: p.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A single entrance, with no background ticker while the dialog is idle.
class _ListeningMark extends StatelessWidget {
  const _ListeningMark();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 90,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Motion.duration(context, Motion.ambient),
        curve: Motion.easeOut,
        builder: (context, t, child) => CustomPaint(
          painter: _Pulse(context.palette.accentInk, t),
          child: child,
        ),
        child: Center(
          child: Image.asset(appBrandAsset(context), width: 80, height: 80),
        ),
      ),
    );
  }
}

class _Pulse extends CustomPainter {
  const _Pulse(this.color, this.progress);
  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final width = math.min(center.dx - 49, 135.0);
    final pen = Paint()
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 22; ++i) {
      final u = i / 21;
      final amplitude = (1 - u) * (1 - .75 * u);
      final rise = (progress * 1.6 - u * .6).clamp(0.0, 1.0);
      pen.color = color.withValues(alpha: (.1 + .68 * amplitude) * rise);
      for (final sign in [-1, 1]) {
        final pos = center.translate(sign * (48 + width * u), 0);
        final h =
            1 + 29 * amplitude * (.62 + .38 * math.sin(1.34 * i + sign)) * rise;
        canvas.drawLine(pos.translate(0, -h), pos.translate(0, h), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_Pulse oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
