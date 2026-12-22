part of 'page.dart';

String _trendText(BuildContext context, ListeningTrend a) => tr(
  context,
  '近 7 天，你听了 ${a.artist} 的 ${a.tracks} 首歌，共 ${a.plays} 次。',
  'You listened to ${a.tracks} tracks by ${a.artist} ${a.plays} times in the last 7 days.',
);

String _changeText(BuildContext context, String artist, String reason) =>
    switch (reason) {
      'favorite' => tr(
        context,
        '你收藏了 $artist 的歌',
        'You saved music by $artist',
      ),
      'unfavorite' => tr(
        context,
        '你取消收藏了 $artist 的歌',
        'You removed music by $artist from favorites',
      ),
      _ => tr(
        context,
        '你把 $artist 的歌加入了歌单',
        'You added music by $artist to a playlist',
      ),
    };

class _RecentListening extends StatelessWidget {
  const _RecentListening(this.c);
  final SenseController c;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final trends = c.trends;
    final top = trends.take(4).toList()
      ..sort((a, b) => b.last.compareTo(a.last));
    final today = DateUtils.dateOnly(DateTime.now());
    final previous = DateTime(today.year, today.month, today.day - 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (top.isNotEmpty) ...[
          Text(
            t('最近常听 · 近 7 天', 'Recent artists · 7 days'),
            style: TextStyle(color: p.ink, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          for (final a in top)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(
                      !a.last.isBefore(today)
                          ? t('今天', 'Today')
                          : !a.last.isBefore(previous)
                          ? t('昨天', 'Yesterday')
                          : '${a.last.month}/${a.last.day}',
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 5),
                        LinearProgressIndicator(
                          value: a.plays / trends.first.plays,
                          color: p.accent,
                          backgroundColor: p.line,
                          minHeight: 3,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    t('${a.plays} 次', '${a.plays} plays'),
                    style: TextStyle(color: p.ink, fontSize: 13),
                  ),
                  if (a.previous > 0 && MediaQuery.sizeOf(context).width > 480)
                    Text(
                      t(
                        ' · 前 7 天 ${a.previous} 次',
                        ' · prior week ${a.previous}',
                      ),
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                ],
              ),
            ),
        ],
        if (c.changes.isNotEmpty) ...[
          Text(
            t('最近的变化', 'Recent changes'),
            style: TextStyle(color: p.ink, fontWeight: FontWeight.w700),
          ),
          for (final e in c.changes)
            Padding(
              padding: const EdgeInsets.only(top: 7, bottom: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    child: Text(
                      !e.time.isBefore(today)
                          ? t('今天', 'Today')
                          : !e.time.isBefore(previous)
                          ? t('昨天', 'Yesterday')
                          : '${e.time.month}/${e.time.day}',
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      _changeText(context, e.artist, e.reason),
                      style: TextStyle(color: p.ink, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (c.book.rules.isNotEmpty)
          Text(
            '${t('已排除', 'Exclusions')}  ·  ${c.book.rules.map((i) => describeIntent(i, english: c.english)).join('、')}',
            style: TextStyle(color: p.muted, height: 1.5),
          ),
      ],
    );
  }
}

String _impact(BuildContext context, SenseController c, SenseRun run) {
  String t(String zh, String en) => tr(context, zh, en);
  if (c.showingDaily && run.model == null) return '';
  final boosted = c.results.where((r) => run.influenced.contains(r.id)).length;
  final personal = c.results
      .where((r) => run.byListening.contains(r.id))
      .length;
  final saved = c.results.where((r) => run.favorites.contains(r.id)).length;
  final excluded = run.stats.filtered[SenseFilter.rule] ?? 0;
  final repeats = run.stats.filtered[SenseFilter.duplicate] ?? 0;
  return [
    if (boosted > 0)
      t('$boosted 首匹配你的音乐偏好', '$boosted matched your preferences'),
    if (boosted == 0 && personal > 0)
      t(
        '$personal 首参考了你的收听和收藏记录',
        '$personal informed by listening and favorites',
      ),
    if (saved > 0) t('$saved 首来自收藏', '$saved favorites'),
    if (excluded > 0) t('按要求排除 $excluded 首', '$excluded excluded by rules'),
    if (repeats > 0) t('合并 $repeats 个重复版本', '$repeats duplicates omitted'),
  ].join('  ·  ');
}

Future<void> _why(
  BuildContext context,
  SenseController c,
  SenseResult item,
) async {
  String t(String zh, String en) => tr(context, zh, en);
  final artist = item.row.artist.trim();
  final decision = await showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(t('为什么推荐这首歌？', 'Why this song?')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('《${item.row.title}》  $artist'),
          const SizedBox(height: 10),
          Text(item.reason, style: TextStyle(color: ctx.palette.accentInk)),
          const SizedBox(height: 15),
          if (validTaste(artist)) ...[
            Text(
              t(
                '调整今后的歌手偏好，已生成的队列保持不变。',
                'Adjust future mixes without changing the queue.',
              ),
            ),
            for (final (id, label) in [
              (1, t('多推荐 $artist', 'More by $artist')),
              (2, t('少推荐 $artist', 'Less by $artist')),
            ])
              TextButton(
                onPressed: () => Navigator.pop(ctx, id),
                child: Text(label),
              ),
          ],
          TextButton(
            onPressed: () => Navigator.pop(ctx, 3),
            child: Text(t('这次不听这首', 'Skip this song in this mix')),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(t('完成', 'Done')),
        ),
      ],
    ),
  );
  if (!context.mounted || decision == null) return;
  if (decision == 3) {
    c.remove(item.id);
    return;
  }
  await c.journal.edit(
    null,
    TasteNote(artist, less: decision == 2, locked: true),
  );
  if (context.mounted) {
    message(context, t('已记住，下次选歌时生效', 'Saved for your next mix'));
  }
}

/// Keep the portal above the navigator and its modal routes.
class SenseOverlayHost extends StatefulWidget {
  const SenseOverlayHost({required this.child, super.key});
  final Widget child;
  @override
  State<SenseOverlayHost> createState() => _SenseOverlayHostState();
}

class _SenseOverlayHostState extends State<SenseOverlayHost> {
  late final _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(SenseOverlayHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.child != widget.child) _entry.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

class SenseLearningPulse extends StatefulWidget {
  const SenseLearningPulse(this.controller, {super.key});
  final SenseController controller;
  @override
  State<SenseLearningPulse> createState() => _PulseState();
}

class _PulseState extends State<SenseLearningPulse> {
  Timer? _timer;
  ListeningTrend? _trend;
  final _portal = OverlayPortalController()..show();
  @override
  void initState() {
    super.initState();
    widget.controller.pulse.addListener(_show);
  }

  @override
  void didUpdateWidget(SenseLearningPulse old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.pulse.removeListener(_show);
      widget.controller.pulse.addListener(_show);
      _timer?.cancel();
      _trend = null;
    }
  }

  void _show() {
    _timer?.cancel();
    setState(() => _trend = widget.controller.pulse.value);
    if (_trend != null) {
      _timer = Timer(
        const Duration(seconds: 5),
        () => setState(() => _trend = null),
      );
    }
  }

  @override
  void dispose() {
    widget.controller.pulse.removeListener(_show);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Motion.reduced(context)) return _overlay();
    // With no transitions, the idle portal can be removed immediately.
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) =>
          c.showLearningCard || c.askingAI || _trend != null
          ? _overlay()
          : const SizedBox.expand(),
    );
  }

  Widget _overlay() {
    final c = widget.controller;
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      child: const SizedBox.expand(),
      overlayChildBuilder: (context, info) {
        final area = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        final overlay = info.overlaySize;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            math.max(0, area.left),
            12,
            math.max(0, overlay.width - area.right),
            // Reserve a fixed lane only where the centered undo would overlap.
            math.max(0, overlay.height - area.bottom) +
                (area.left + 380 + 12 > (overlay.width - 320) / 2 ? 72 : 0),
          ),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ListenableBuilder(
              listenable: c,
              builder: (context, _) {
                return AnimatedSwitcher(
                  duration: Motion.duration(context, Motion.page),
                  reverseDuration: Motion.duration(context, Motion.menu),
                  switchInCurve: Motion.easeOut,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (current, previous) => Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.bottomLeft,
                    children: [
                      for (final old in previous)
                        IgnorePointer(child: ExcludeFocus(child: old)),
                      ?current,
                    ],
                  ),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: AnimatedBuilder(
                      animation: animation,
                      child: child,
                      builder: (context, child) {
                        final remaining = 1 - animation.value;
                        return Transform.translate(
                          offset: Offset(0, 12 * remaining),
                          child: Transform.scale(
                            alignment: Alignment.bottomLeft,
                            scale: 1 - .045 * remaining,
                            child: child,
                          ),
                        );
                      },
                    ),
                  ),
                  child: c.showLearningCard
                      ? _TimedLearningCard(c, c.pendingQuestion!)
                      : c.askingAI
                      ? Material(
                          type: MaterialType.transparency,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 380),
                            child: SenseProgressView(
                              activity: c.followUpProgress,
                              compact: true,
                              onCancel: c.dismissQuestion,
                            ),
                          ),
                        )
                      : _insight(),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _insight() {
    final p = context.palette;
    final trend = _trend;
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: Motion.duration(context, Motion.smooth),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: ScaleTransition(
            scale: Tween(
              begin: .94,
              end: 1.0,
            ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
            alignment: Alignment.bottomLeft,
            child: child,
          ),
        ),
        child: trend == null
            ? const SizedBox.shrink()
            : Container(
                key: ValueKey(trend),
                constraints: const BoxConstraints(maxWidth: 360),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: p.panel,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: p.accent.withValues(alpha: .42)),
                  boxShadow: [
                    BoxShadow(
                      color: p.accent.withValues(alpha: .12),
                      blurRadius: 18,
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      color: p.accentInk,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        _trendText(context, trend),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.ink, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _PreferenceInput extends StatefulWidget {
  const _PreferenceInput(this.controller);
  final SenseController controller;
  @override
  State<_PreferenceInput> createState() => _PreferenceInputState();
}

class _PreferenceInputState extends State<_PreferenceInput> {
  final text = TextEditingController();
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> _review() async {
    final input = text.text.trim();
    if (input.isEmpty) {
      await _editNote(context, widget.controller);
      return;
    }
    final match = RegExp(
      r'^(?:最近|以后)?(?:我)?(?:想)?(多听|少听|多推荐|少推荐|prefer |less )\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(input);
    final value = (match?[2] ?? input).trim();
    if (!validTaste(value)) {
      message(context, tr(context, '请填写歌手或曲风', 'Enter an artist or genre'));
      return;
    }
    final verb = match?[1]?.toLowerCase() ?? '';
    final draft = TasteNote(
      value,
      tag: senseTags.contains(value),
      less: verb.startsWith('少') || verb == 'less ',
    );
    await _editNote(context, widget.controller, null, draft);
    if (mounted &&
        widget.controller.journal.entries.any(
          (n) => n.id == draft.id && n.less == draft.less && n.locked,
        )) {
      text.clear();
    }
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('sense-preference-input'),
    controller: text,
    textInputAction: TextInputAction.done,
    onSubmitted: (_) => _review(),
    decoration: InputDecoration(
      labelText: tr(context, '想让我记住什么？', 'What should I remember?'),
      hintText: tr(context, '多听粤语、少听摇滚，任选一条', 'Try “prefer Adele”'),
      suffixIcon: IconButton(
        tooltip: tr(context, '添加偏好', 'Add preference'),
        onPressed: _review,
        icon: const Icon(Icons.arrow_forward_rounded),
      ),
    ),
  );
}
