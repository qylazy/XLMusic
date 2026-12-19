part of 'lyrics_page.dart';

/// The queue and player share the same viewport. Background searches leave
/// the timeline mounted, including its scroll position and keyboard focus.
class _LyricStageBody extends StatelessWidget {
  const _LyricStageBody({
    required this.controller,
    required this.track,
    required this.trackPalette,
    required this.compact,
    required this.ultraCompact,
    required this.immersive,
  });

  final LyricsController controller;
  final LibraryTrack track;
  final TrackPalette trackPalette;
  final bool compact;
  final bool ultraCompact;
  final bool immersive;

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (controller.lines.isNotEmpty) {
      child = _LyricsStreamView(
        controller: controller,
        track: track,
        trackPalette: trackPalette,
        display: controller.display,
        compact: compact,
        ultraCompact: ultraCompact,
        immersive: immersive,
      );
    } else if (!controller.ready ||
        (controller.busy && !controller.instrumental)) {
      child = _LyricPlaceholder(
        display: controller.display,
        compact: compact,
        ultraCompact: ultraCompact,
        immersive: immersive,
      );
    } else {
      child = _LyricOutcome(controller: controller);
    }

    // Fade only the new view. Old lyrics and their actions must leave the
    // tree immediately when the track changes.
    return TweenAnimationBuilder<double>(
      key: ValueKey(child.runtimeType),
      tween: Tween(begin: 0, end: 1),
      duration: Motion.duration(context, Motion.menu),
      curve: Motion.easeOut,
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: child,
    );
  }
}

class _LyricPlaceholder extends StatelessWidget {
  const _LyricPlaceholder({
    required this.display,
    required this.compact,
    required this.ultraCompact,
    required this.immersive,
  });

  final LyricsDisplay display;
  final bool compact, ultraCompact, immersive;

  @override
  Widget build(BuildContext context) {
    _LyricRowMetrics metrics(bool active) => _lyricRowMetrics(
      immersive: immersive,
      compact: compact,
      ultraCompact: ultraCompact,
      active: active,
    );
    return _MatchSweep(
      paintKey: const ValueKey('lyric-placeholder'),
      label: tr(context, '正在匹配歌词', 'Matching lyrics'),
      painter: (context, phase) => _LyricPlaceholderPainter(
        phase: phase,
        palette: context.palette,
        textScaler: MediaQuery.textScalerOf(context),
        focus: metrics(true),
        rest: metrics(false),
        anchor: _lyricAnchor(immersive),
        trailing: _lyricTrailingInset(ultraCompact),
        annotations:
            (display.translation ? 1 : 0) + (display.romanization ? 1 : 0),
      ),
    );
  }
}

/// Use the same quiet sweep in the timeline and in manual searches. The
/// repaint boundary keeps the rest of the player independent of the ticker.
class _MatchSweep extends StatefulWidget {
  const _MatchSweep({
    required this.paintKey,
    required this.label,
    required this.painter,
  });
  final Key paintKey;
  final String label;
  final CustomPainter Function(BuildContext, Animation<double>) painter;
  @override
  State<_MatchSweep> createState() => _MatchSweepState();
}

class _MatchSweepState extends State<_MatchSweep>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2300),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _sweep.value = .46;
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: widget.label,
    child: RepaintBoundary(
      child: CustomPaint(
        key: widget.paintKey,
        size: Size.infinite,
        painter: widget.painter(context, _sweep),
      ),
    ),
  );
}

/// One repaint-only pass for the viewport. Words form short phrases with a
/// quieter second line. The sweep runs on the same baseline as karaoke.
class _LyricPlaceholderPainter extends CustomPainter {
  _LyricPlaceholderPainter({
    required this.phase,
    required this.palette,
    required this.textScaler,
    required this.focus,
    required this.rest,
    required this.anchor,
    required this.trailing,
    required this.annotations,
  }) : super(repaint: phase);

  final Animation<double> phase;
  final MusicPalette palette;
  final TextScaler textScaler;
  final _LyricRowMetrics focus, rest;
  final double anchor, trailing;
  final int annotations;

  // Fractions of the lyric column, split point, and translation length.
  static const _phrases = [
    (.81, .46, .53),
    (.63, .62, .43),
    (.87, .33, .57),
    (.54, .55, .36),
    (.72, .41, .52),
    (.58, .35, .41),
    (.89, .57, .62),
  ];

  double _blockHeight(_LyricRowMetrics row, int count) =>
      textScaler.scale(row.primary) * row.height +
      count * (row.annotationGap + textScaler.scale(row.annotation) * 1.42);

  double _rowHeight(_LyricRowMetrics row, int count) =>
      _blockHeight(row, count) + 2 * (row.margin + row.vertical + 1);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    var count = annotations;
    while (count > 0 && _blockHeight(focus, count) > size.height) {
      count--;
    }
    final focusHeight = _rowHeight(focus, count);
    final spacing = _rowHeight(rest, count);
    final center =
        (size.height - focusHeight).clamp(0.0, size.height) * anchor +
        math.min(size.height, focusHeight) / 2;
    final rowCount = (size.height / spacing).ceil();
    final paint = Paint();
    final time = phase.value;
    final falloff = math.min(122.0, size.height * .24);
    double visibility(double y) => Curves.easeOut.transform(
      (math.min(y, size.height - y) / falloff).clamp(0.0, 1.0),
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = -rowCount; i <= rowCount; i++) {
      final active = i == 0;
      final mid = center + spacing * i + i.sign * (focusHeight - spacing) / 2;
      if (mid < -spacing / 2 || mid > size.height + spacing / 2) continue;
      final row = active ? focus : rest;
      final left = row.horizontal + 1;
      final width =
          (size.width - 2 * left - trailing - row.timestamp) * row.scale;
      if (width <= 8) continue;
      final (fraction, split, translation) = _phrases[i % _phrases.length];
      final primary = textScaler.scale(row.primary) * row.scale;
      final secondary = textScaler.scale(row.annotation) * row.scale;
      final start = mid - _blockHeight(row, count) * row.scale / 2;
      final y = start + primary * row.height / 2;
      final length = math.min(width, 22 * primary) * fraction;
      final gap = math.min(length * .05, primary * .37);
      final height = primary * .68;
      final pulse = math.sin(2 * math.pi * time - i * .68);
      final opacity =
          (palette.isDark ? .16 : .115) +
          pulse * .016 -
          math.min(i.abs(), 4) * .012;
      paint
        ..shader = null
        ..color = palette.ink.withValues(alpha: opacity * visibility(y));
      if (active) {
        final base = Color.lerp(
          palette.ink,
          palette.accent,
          .63,
        )!.withValues(alpha: .22);
        final shine = Color.lerp(
          palette.accent,
          palette.accentInk,
          .24,
        )!.withValues(alpha: .67);
        final band = length * .84;
        final progress = Curves.easeInOut.transform(time);
        // A shader still multiplies by the paint's previous alpha.
        paint.color = Colors.white;
        paint.shader =
            LinearGradient(
              colors: [base, shine, base],
              stops: const [0, .57, 1],
            ).createShader(
              Rect.fromLTWH(
                left + (length + band) * progress - band,
                y,
                band,
                height,
              ),
            );
      }
      void phrase(double x, double y, double w, double h) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y - h / 2, w, h),
            Radius.circular(h * .42),
          ),
          paint,
        );
      }

      phrase(left, y, length * split - gap / 2, height);
      phrase(
        left + length * split + gap / 2,
        y,
        length * (1 - split) - gap / 2,
        height,
      );
      paint.shader = null;
      for (var n = 0; n < count; n++) {
        final baseline =
            start +
            primary * row.height +
            (n + 1) * (row.annotationGap * row.scale + secondary * 1.42);
        final line = baseline - secondary * .71;
        paint.color = palette.ink.withValues(
          alpha: (active ? .17 : opacity * .72) * visibility(line),
        );
        phrase(
          left,
          line,
          math.min(width, 29 * secondary) * translation * (n == 0 ? 1 : .78),
          secondary * .56,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LyricPlaceholderPainter old) =>
      phase != old.phase ||
      palette != old.palette ||
      textScaler != old.textScaler ||
      focus != old.focus ||
      rest != old.rest ||
      anchor != old.anchor ||
      trailing != old.trailing ||
      annotations != old.annotations;
}

class _LyricOutcome extends StatelessWidget {
  const _LyricOutcome({required this.controller});

  final LyricsController controller;

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final p = context.palette;
    final sources = controller.installedSources;
    final count = controller.candidates.length;
    final manage = !controller.instrumental && !sources.any(controller.enabled);
    final (icon, title, action) = switch (controller) {
      LyricsController(instrumental: true) => (
        Icons.piano_rounded,
        t('纯音乐', 'Instrumental'),
        t('搜索歌词', 'Search lyrics'),
      ),
      _ when manage => (
        Icons.library_music_outlined,
        sources.isEmpty
            ? t('尚未安装歌词源', 'No lyric sources installed')
            : t('歌词源均已停用', 'All lyric sources are off'),
        t('管理歌词源', 'Manage sources'),
      ),
      _ when count > 0 => (
        Icons.lyrics_outlined,
        t(
          '找到 $count 个歌词版本',
          count == 1 ? 'One lyric version' : '$count lyric versions',
        ),
        t('选择版本', 'Choose lyrics'),
      ),
      _ when controller.failures.isNotEmpty => (
        Icons.cloud_off_rounded,
        t('暂时无法获取歌词', 'Lyrics unavailable'),
        t('手动搜索', 'Search lyrics'),
      ),
      _ => (
        Icons.music_note_rounded,
        t('暂无匹配歌词', 'No matching lyrics'),
        t('手动搜索', 'Search lyrics'),
      ),
    };
    return LayoutBuilder(
      builder: (context, size) {
        final compact = size.maxWidth < 360 || size.maxHeight < 220;
        final showMark = size.maxHeight >= 145;
        return Center(
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showMark) ...[
                  ExcludeSemantics(
                    child: Icon(
                      icon,
                      size: compact ? 26 : 34,
                      color: p.accentInk,
                    ),
                  ),
                  SizedBox(height: compact ? 9 : 14),
                ],
                Semantics(
                  liveRegion: true,
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: compact ? 15.5 : 20,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.25,
                    ),
                  ),
                ),
                SizedBox(height: compact ? 10 : 16),
                TactilePress(
                  child: TextButton.icon(
                    key: const ValueKey('lyric-state-action'),
                    onPressed: () => manage
                        ? _showSourcesDialog(context, controller)
                        : _showCandidatesDialog(context, controller),
                    style: TextButton.styleFrom(
                      minimumSize: Size(0, compact ? 34 : actionButtonHeight),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: p.accentInk,
                      backgroundColor: p.accentSoft,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: const StadiumBorder(),
                    ),
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.chevron_right_rounded, size: 17),
                    label: Text(action, textAlign: TextAlign.center),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
