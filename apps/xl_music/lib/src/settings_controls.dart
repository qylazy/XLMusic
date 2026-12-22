part of 'settings_page.dart';

/// A shared sliding selection for duration and shortcut scope. Native buttons
/// keep keyboard activation, focus states and accessible labels.
class _SettingsSegments<T> extends StatelessWidget {
  const _SettingsSegments({
    required this.values,
    required this.selected,
    required this.label,
    required this.onSelect,
    this.enabled,
    this.keyFor,
  });
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelect;
  final bool Function(T)? enabled;
  final Key Function(T)? keyFor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final x = 2 * values.indexOf(selected) / (values.length - 1) - 1;
    return Container(
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(4),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              duration: Motion.duration(context, Motion.page),
              curve: Motion.emphasized,
              alignment: Alignment(x, 0),
              child: FractionallySizedBox(
                widthFactor: 1 / values.length,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.panel,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: p.accent.withValues(alpha: p.isDark ? .28 : .20),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: p.shadow.withValues(alpha: p.isDark ? .35 : .10),
                        blurRadius: 6,
                        offset: const Offset(0, 1.5),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final value in values)
                Expanded(
                  child: Semantics(
                    selected: value == selected,
                    child: TextButton(
                      key: keyFor?.call(value),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        foregroundColor: value == selected
                            ? p.accentInk
                            : p.muted,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      onPressed: enabled?.call(value) == false
                          ? null
                          : () => onSelect(value),
                      child: Text(
                        label(value),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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

class _TransitionLength extends StatelessWidget {
  const _TransitionLength({required this.preferences});
  final PlayerPreferences preferences;

  @override
  Widget build(BuildContext context) {
    final enabled = preferences.smartTransition;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: enabled ? 1.0 : 0.0),
      duration: Motion.duration(context, enabled ? Motion.smooth : Motion.menu),
      curve: Motion.easeOut,
      builder: (context, progress, child) {
        if (progress == 0) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            heightFactor: progress,
            child: IgnorePointer(
              ignoring: !enabled,
              child: Opacity(opacity: progress, child: child),
            ),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: _SettingsSegments<int>(
          values: PlayerPreferences.transitionDurations,
          selected: preferences.transitionSeconds,
          label: (seconds) => tr(context, '$seconds 秒', '$seconds s'),
          keyFor: (seconds) => ValueKey('settings-transition-$seconds'),
          onSelect: (seconds) => guard(
            context,
            () => preferences.update(transitionSeconds: seconds),
          ),
        ),
      ),
    );
  }
}

class _AccentPalette extends StatelessWidget {
  const _AccentPalette({required this.preferences});
  final PlayerPreferences preferences;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const colors = ThemeAccent.values;
      final count = constraints.maxWidth < 36 * colors.length
          ? 5
          : colors.length;
      return Column(
        spacing: 4,
        children: [
          for (int start = 0; start < colors.length; start += count)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final accent in colors.skip(start).take(count))
                  Flexible(
                    child: _AccentSwatch(
                      accent: accent,
                      selected: preferences.accent == accent,
                      onTap: () => guard(
                        context,
                        () => preferences.update(accent: accent),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      );
    },
  );
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.accent,
    required this.selected,
    required this.onTap,
  });
  final ThemeAccent accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = tr(context, accent.zh, accent.en);
    return Tooltip(
      message: name,
      child: Semantics(
        selected: selected,
        label: name,
        button: true,
        child: TactilePress(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          pressedScale: .90,
          hoverScale: 1.12,
          child: AnimatedContainer(
            key: ValueKey('accent-${accent.name}'),
            duration: Motion.duration(context, Motion.normal),
            curve: Motion.emphasized,
            width: 36,
            height: 36,
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? p.accentInk
                    : p.accentInk.withValues(alpha: 0),
                width: 2,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: accent.color.withValues(
                          alpha: p.isDark ? .42 : .34,
                        ),
                        blurRadius: 12,
                        spreadRadius: -2,
                      ),
                    ]
                  : null,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(accent.color, Colors.white, .20)!,
                    accent.color,
                  ],
                ),
              ),
              child: AnimatedScale(
                scale: selected ? 1 : 0,
                duration: Motion.duration(context, Motion.normal),
                curve: selected ? Motion.spring : Motion.easeOut,
                child: const Icon(
                  Icons.check_rounded,
                  size: 16,
                  color: Color(0xff142029),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OffsetControl extends StatefulWidget {
  const _OffsetControl({required this.controller});
  final LyricsController controller;

  @override
  State<_OffsetControl> createState() => _OffsetControlState();
}

class _OffsetControlState extends State<_OffsetControl> {
  double? _draft;

  void _save(int value) {
    setState(() => _draft = null);
    guard(context, () => widget.controller.setOffset(value));
  }

  @override
  Widget build(BuildContext context) {
    const limit = LyricsController.maxOffsetMs;
    final offset = _draft ?? widget.controller.offsetMs.toDouble();
    final direction = offset > 0
        ? tr(context, '延后', 'Later')
        : tr(context, '提前', 'Earlier');
    final text = offset == 0
        ? tr(context, '无偏移', 'No offset')
        : '$direction ${(offset.abs() / 1000).toStringAsFixed(1)} s';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: context.palette.accentInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: offset == 0 ? null : () => _save(0),
              child: Text(tr(context, '重置', 'Reset')),
            ),
          ],
        ),
        Row(
          children: [
            IconButton(
              tooltip: tr(context, '提前 0.1 秒', 'Shift earlier 0.1 s'),
              onPressed: offset <= -limit
                  ? null
                  : () => _save(offset.round() - 100),
              icon: const Icon(Icons.remove_rounded),
            ),
            Expanded(
              child: Slider(
                key: const ValueKey('settings-lyric-offset'),
                min: -limit.toDouble(),
                max: limit.toDouble(),
                divisions: limit ~/ 50,
                value: offset,
                label: text,
                semanticFormatterCallback: (_) => text,
                onChanged: (value) => setState(() => _draft = value),
                onChangeEnd: (value) => _save(value.round()),
              ),
            ),
            IconButton(
              tooltip: tr(context, '延后 0.1 秒', 'Shift later 0.1 s'),
              onPressed: offset >= limit
                  ? null
                  : () => _save(offset.round() + 100),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
      ],
    );
  }
}
