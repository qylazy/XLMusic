import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../design.dart';
import '../motion.dart';
import 'controller.dart';

/// Smoothly animates size transitions while bypassing [AnimatedSize] when
/// reduced motion is active (avoiding [RenderAnimatedSize] zero-duration layout
/// mutation assertions).
class SenseSmoothSize extends StatelessWidget {
  const SenseSmoothSize({
    required this.child,
    super.key,
    this.duration = Motion.normal,
    this.curve = Motion.emphasized,
    this.alignment = Alignment.topCenter,
  });

  final Widget child;
  final Duration duration;
  final Curve curve;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context) || duration == Duration.zero) return child;
    return AnimatedSize(
      duration: duration,
      curve: curve,
      alignment: alignment,
      child: child,
    );
  }
}

/// Shared step-by-step progress presentation for XL Sense AI and selection flows.
///
/// Renders completed steps with animated checkmarks, an active step with elapsed
/// time, real stage details, streaming response hints, and optional live song
/// draft candidates. Respects reduced motion and settles cleanly once done.
class SenseProgressView extends StatefulWidget {
  const SenseProgressView({
    super.key,
    this.activity,
    this.fallbackStatus = '',
    this.compact = false,
    this.showRequest = false,
    this.collapsibleWhenDone = false,
    this.onCancel,
    this.retry,
    this.margin = EdgeInsets.zero,
  });

  final SenseActivity? activity;
  final String fallbackStatus;
  final bool compact;
  final bool showRequest;
  final bool collapsibleWhenDone;
  final VoidCallback? onCancel;
  final VoidCallback? retry;
  final EdgeInsetsGeometry margin;

  @override
  State<SenseProgressView> createState() => _SenseProgressViewState();
}

class _SenseProgressViewState extends State<SenseProgressView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _tick = AnimationController(
    vsync: this,
    duration: Motion.page,
  )..addStatusListener(_advance);

  int _shown = 0;
  Timer? _elapsed;
  int _seconds = 0;
  bool _expanded = false;
  bool _reduced = false;

  SenseActivity? get _activity => widget.activity;

  @override
  void initState() {
    super.initState();
    _attach(_activity);
  }

  @override
  void didUpdateWidget(SenseProgressView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.activity, widget.activity)) {
      oldWidget.activity?.removeListener(_sync);
      _elapsed?.cancel();
      _elapsed = null;
      _tick.stop();
      _shown = 0;
      _seconds = 0;
      _expanded = false;
      _attach(widget.activity);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _sync();
  }

  void _attach(SenseActivity? activity) {
    activity?.addListener(_sync);
    if (activity == null || !activity.done) {
      _startTimer();
    }
    _sync();
  }

  void _startTimer() {
    _elapsed?.cancel();
    _elapsed = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _seconds = timer.tick);
    });
  }

  // Play the visual step queue smoothly independent of network/model bursts.
  void _sync() {
    final a = _activity;
    if (a == null) {
      _tick.stop();
      _shown = 0;
      return;
    }
    if (a.done) {
      _elapsed?.cancel();
      _elapsed = null;
    } else if (_elapsed == null) {
      _startTimer();
    }
    if (_reduced) {
      _tick.stop();
      _shown = a.steps.length;
    } else if (!_tick.isAnimating && _shown < a.steps.length) {
      // Network responses can finish several stages in a single frame.
      // Draw every check, but catch up before showing an obsolete status.
      final waiting = a.steps.length - _shown;
      _tick
        ..duration = waiting >= 4
            ? const Duration(milliseconds: 90)
            : waiting > 1 || a.done
            ? Motion.fast
            : Motion.menu
        ..forward(from: 0);
    }
  }

  void _advance(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    setState(() => _shown++);
    _sync();
  }

  @override
  void dispose() {
    _elapsed?.cancel();
    _activity?.removeListener(_sync);
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = _activity;
    if (a == null) {
      return _buildContent(context, null);
    }
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) => _buildContent(context, a),
    );
  }

  String _elapsedLabel(BuildContext context) {
    final minutes = _seconds ~/ 60;
    if (minutes == 0) return tr(context, '$_seconds 秒', '${_seconds}s');
    final seconds = (_seconds % 60).toString().padLeft(2, '0');
    return tr(context, '$minutes 分 $seconds 秒', '${minutes}m ${seconds}s');
  }

  String _cleanStep(String raw) =>
      raw.replaceFirst('正在', '').replaceFirst('等待确认联网找歌', '确认联网找歌');

  Widget _buildContent(BuildContext context, SenseActivity? a) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);

    final done = a?.done ?? false;
    final failed = a?.failed ?? false;
    final stepCount = a?.steps.length ?? 0;
    final settled = a != null && done && _shown >= stepCount;
    final collapsed = settled && widget.collapsibleWhenDone && !_expanded;
    final showDetails = !settled || !widget.collapsibleWhenDone || _expanded;

    final entries =
        a?.candidates.entries ??
        const Iterable<MapEntry<String, String>>.empty();
    final pendingCredit = a?.pendingCredit ?? '';
    final candidateCount = entries.length + (pendingCredit.isEmpty ? 0 : 1);

    final activeStatus = () {
      final raw = a?.status ?? '';
      if (raw.isNotEmpty) return raw;
      if (widget.fallbackStatus.isNotEmpty) return widget.fallbackStatus;
      return t('正在准备…', 'Preparing…');
    }();

    final detail = a?.detail ?? '';
    final hint = !done ? (a?.responseHint ?? '') : '';
    final showHint = hint.isNotEmpty && !detail.contains(hint);

    final smallStyle = TextStyle(color: p.muted, fontSize: 13, height: 1.45);
    final metaStyle = TextStyle(
      color: p.subtle,
      fontSize: 12,
      height: 1.35,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final activeColor = p.accent;
    final cardSurface = collapsed
        ? (p.isDark ? p.panel : p.panelMuted)
        : !done
        ? (p.isDark
              ? Color.alphaBlend(activeColor.withValues(alpha: .045), p.panel)
              : Color.alphaBlend(p.accentSoft.withValues(alpha: .36), p.panel))
        : (p.isDark ? p.panel : p.panelMuted);

    final cardBorder = failed
        ? p.danger.withValues(alpha: p.isDark ? .45 : .36)
        : !done
        ? activeColor.withValues(alpha: p.isDark ? .34 : .26)
        : p.line;

    final radius = BorderRadius.circular(widget.compact ? 13 : 15);
    final pad = collapsed
        ? const EdgeInsets.symmetric(horizontal: 6, vertical: 2)
        : widget.compact
        ? const EdgeInsets.fromLTRB(12, 10, 12, 10)
        : const EdgeInsets.fromLTRB(14, 12, 14, 12);

    // Keep the current action in view even with many rounds. The completed
    // selection still exposes its entire history when expanded.
    final firstVisible = settled
        ? 0
        : math.max(0, _shown - (widget.compact ? 1 : 2));
    final visibleIndices = <int>[
      if (a == null)
        0
      else
        for (int i = firstVisible; i <= _shown && (i < stepCount || !done); i++)
          i,
    ];

    return Padding(
      padding: widget.margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showRequest && a != null && a.request.isNotEmpty)
            SenseSmoothSize(
              alignment: Alignment.topRight,
              child: (!done || _expanded)
                  ? Align(
                      alignment: Alignment.centerRight,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 520),
                        decoration: BoxDecoration(
                          color: p.panelMuted,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: p.line.withValues(alpha: .72),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 8,
                        ),
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          a.request,
                          style: TextStyle(
                            color: p.ink,
                            fontSize: 13.5,
                            height: 1.45,
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          AnimatedContainer(
            duration: Motion.duration(context, Motion.normal),
            curve: Motion.easeOut,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: cardSurface,
              borderRadius: radius,
              border: Border.all(color: cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!done)
                  SizedBox(
                    height: 1.5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            activeColor.withValues(alpha: 0),
                            activeColor.withValues(alpha: p.isDark ? .52 : .38),
                            activeColor.withValues(alpha: 0),
                          ],
                          stops: const [0.0, 0.35, 1.0],
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: pad,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (settled && widget.collapsibleWhenDone)
                        _buildSettledHeader(context, a, p, t),
                      SenseSmoothSize(
                        child: showDetails
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (settled && widget.collapsibleWhenDone)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: 4,
                                        bottom: 6,
                                      ),
                                      child: Divider(
                                        height: 1,
                                        color: p.line.withValues(alpha: .72),
                                      ),
                                    ),
                                  for (
                                    int idx = 0;
                                    idx < visibleIndices.length;
                                    idx++
                                  ) ...[
                                    if (idx > 0)
                                      Align(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: Padding(
                                          padding:
                                              const EdgeInsetsDirectional.only(
                                                start: 9.75,
                                              ),
                                          child: Container(
                                            width: 1.5,
                                            height: widget.compact ? 6 : 8,
                                            decoration: BoxDecoration(
                                              color: p.accent.withValues(
                                                alpha: p.isDark ? .28 : .22,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(1),
                                            ),
                                          ),
                                        ),
                                      ),
                                    _buildStepRow(
                                      context: context,
                                      a: a,
                                      index: visibleIndices[idx],
                                      stepCount: stepCount,
                                      done: done,
                                      activeStatus: activeStatus,
                                      smallStyle: smallStyle,
                                      metaStyle: metaStyle,
                                      t: t,
                                    ),
                                  ],
                                  if (detail.isNotEmpty || showHint)
                                    Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                        start: 30,
                                        top: 3,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        spacing: 4,
                                        children: [
                                          if (detail.isNotEmpty)
                                            Text(
                                              detail,
                                              style: smallStyle.copyWith(
                                                fontSize: widget.compact
                                                    ? 12
                                                    : 12.5,
                                              ),
                                            ),
                                          if (showHint)
                                            _ResponseHintBadge(
                                              hint: hint,
                                              reduced: _reduced,
                                            ),
                                        ],
                                      ),
                                    ),
                                  if (entries.isNotEmpty ||
                                      pendingCredit.isNotEmpty)
                                    _buildCandidates(
                                      context: context,
                                      a: a!,
                                      entries: entries,
                                      pendingCredit: pendingCredit,
                                      candidateCount: candidateCount,
                                      done: done,
                                      smallStyle: smallStyle,
                                      t: t,
                                    ),
                                  if (settled &&
                                      !widget.collapsibleWhenDone &&
                                      a.canRetry &&
                                      widget.retry != null)
                                    Align(
                                      alignment: AlignmentDirectional.centerEnd,
                                      child: Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: TextButton.icon(
                                          onPressed: widget.retry,
                                          icon: const Icon(
                                            Icons.refresh_rounded,
                                            size: 15,
                                          ),
                                          label: Text(t('重试', 'Retry')),
                                        ),
                                      ),
                                    ),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                      if (settled && failed && a.tokens > 0)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: 10,
                            top: 2,
                            bottom: 4,
                          ),
                          child: Text(
                            '${a.estimated ? "≈" : ""}${a.tokens} tokens',
                            style: metaStyle,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettledHeader(
    BuildContext context,
    SenseActivity a,
    MusicPalette p,
    String Function(String, String) t,
  ) {
    final stepTotal = a.steps.length;
    return Row(
      children: [
        Expanded(
          child: TextButton(
            key: const ValueKey('sense-progress'),
            onPressed: () => setState(() => _expanded = !_expanded),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              alignment: AlignmentDirectional.centerStart,
            ),
            child: Row(
              children: [
                Icon(
                  a.failed
                      ? Icons.error_outline_rounded
                      : Icons.auto_awesome_rounded,
                  size: 16,
                  color: a.failed ? p.danger : p.accentInk,
                ),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    a.status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (stepTotal > 1) ...[
                  const SizedBox(width: 8),
                  Text(
                    t('$stepTotal 步', '$stepTotal steps'),
                    style: TextStyle(color: p.subtle, fontSize: 12),
                  ),
                ],
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0.0,
                  duration: Motion.duration(context, Motion.fast),
                  curve: Motion.easeOut,
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 18,
                    color: p.subtle,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (a.canRetry && widget.retry != null)
          TextButton.icon(
            onPressed: widget.retry,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: Text(t('重试', 'Retry')),
          ),
      ],
    );
  }

  Widget _buildStepRow({
    required BuildContext context,
    required SenseActivity? a,
    required int index,
    required int stepCount,
    required bool done,
    required String activeStatus,
    required TextStyle smallStyle,
    required TextStyle metaStyle,
    required String Function(String, String) t,
  }) {
    final p = context.palette;
    final isActive = a == null || index == stepCount;
    final isCompleted = a != null && index < _shown;
    final isFailedStep = a != null && a.failedSteps.contains(index);
    final label = isActive
        ? activeStatus
        : isCompleted
        ? _cleanStep(a.steps[index])
        : a.steps[index];

    final showTimer = index == _shown && !done && _seconds > 0;
    final showCancel = index == _shown && !done && widget.onCancel != null;

    final iconWidget = SizedBox.square(
      dimension: 17,
      child: isActive
          ? (_reduced
                ? Icon(Icons.more_horiz_rounded, size: 17, color: p.accentInk)
                : Padding(
                    padding: const EdgeInsets.all(1),
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: p.accentInk,
                    ),
                  ))
          : isFailedStep
          ? Icon(Icons.error_outline_rounded, size: 17, color: p.danger)
          : CustomPaint(
              key: ValueKey('sense-check-$index'),
              painter: _StepCheck(
                isCompleted ? const AlwaysStoppedAnimation<double>(1) : _tick,
                p.accentInk,
              ),
            ),
    );

    return _RevealSlide(
      key: ValueKey('sense-step-row-$index'),
      enabled: !_reduced,
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: widget.compact ? 3 : 4,
          horizontal: 2,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            iconWidget,
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                label,
                style: isCompleted
                    ? smallStyle
                    : smallStyle.copyWith(
                        color: p.ink,
                        fontWeight: FontWeight.w600,
                      ),
              ),
            ),
            if (showTimer || showCancel) ...[
              const SizedBox(width: 8),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (showTimer) Text(_elapsedLabel(context), style: metaStyle),
                  if (showCancel)
                    Tooltip(
                      message: t('取消生成', 'Cancel'),
                      child: TextButton.icon(
                        onPressed: widget.onCancel,
                        style: TextButton.styleFrom(
                          foregroundColor: p.muted,
                          minimumSize: const Size(0, 26),
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.stop_rounded, size: 14),
                        label: Text(
                          t('停止', 'Stop'),
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCandidates({
    required BuildContext context,
    required SenseActivity a,
    required Iterable<MapEntry<String, String>> entries,
    required String pendingCredit,
    required int candidateCount,
    required bool done,
    required TextStyle smallStyle,
    required String Function(String, String) t,
  }) {
    final p = context.palette;
    return Container(
      margin: const EdgeInsetsDirectional.only(start: 9, top: 10, bottom: 4),
      padding: const EdgeInsetsDirectional.only(start: 18),
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(
            color: done ? p.lineStrong : p.accent.withValues(alpha: .36),
            width: 1.5,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            t(
              'AI 候选 $candidateCount 首 · 已匹配 ${a.matchedCount} 首',
              'AI suggestions $candidateCount · Matched ${a.matchedCount}',
            ),
            style: smallStyle.copyWith(
              color: p.accentInk,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final entry in entries)
            _RevealSlide(
              key: ValueKey(entry.key),
              enabled: !_reduced,
              offsetY: 6,
              child: Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text.rich(
                  TextSpan(
                    style: smallStyle,
                    children: [
                      TextSpan(
                        text: entry.key,
                        style: TextStyle(
                          color: p.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (entry.value.isNotEmpty)
                        TextSpan(text: '   ${entry.value}'),
                    ],
                  ),
                ),
              ),
            ),
          if (pendingCredit.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                pendingCredit,
                style: smallStyle.copyWith(color: p.ink),
              ),
            ),
        ],
      ),
    );
  }
}

class _ResponseHintBadge extends StatelessWidget {
  const _ResponseHintBadge({required this.hint, required this.reduced});

  final String hint;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: p.accentSoft.withValues(alpha: p.isDark ? .65 : .78),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5.5,
            height: 5.5,
            decoration: BoxDecoration(
              color: p.accentInk,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: AnimatedSwitcher(
              duration: reduced ? Duration.zero : Motion.fast,
              layoutBuilder: (current, previous) => Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [...previous, ?current],
              ),
              child: Text(
                hint,
                key: ValueKey(hint),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.accentInk,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RevealSlide extends StatelessWidget {
  const _RevealSlide({
    required this.child,
    required this.enabled,
    this.offsetY = 5,
    super.key,
  });

  final Widget child;
  final bool enabled;
  final double offsetY;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Motion.normal,
      curve: Motion.emphasized,
      builder: (context, t, content) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, offsetY * (1.0 - t)),
          child: content,
        ),
      ),
      child: child,
    );
  }
}

class _StepCheck extends CustomPainter {
  _StepCheck(this.animation, this.color) : super(repaint: animation);
  final Animation<double> animation;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final progress = animation.value;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2
      ..color = color;
    final bounds = (Offset.zero & size).deflate(1.5);
    if (progress < .55) {
      canvas.drawArc(
        bounds,
        -math.pi / 2 + progress * math.pi * 2,
        math.pi * 1.45 * (1 - progress / .55),
        false,
        pen,
      );
    }
    final draw = Curves.easeOut.transform(
      ((progress - .22) / .65).clamp(0.0, 1.0),
    );
    if (draw == 0) return;
    final path = Path()
      ..moveTo(2, 8.5)
      ..lineTo(6.5, 13)
      ..lineTo(15, 4);
    final metric = path.computeMetrics().first;
    canvas.drawPath(metric.extractPath(0, metric.length * draw), pen);
  }

  @override
  bool shouldRepaint(_StepCheck old) =>
      old.animation != animation || old.color != color;
}
