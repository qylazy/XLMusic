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

// These actions can span the retention window. A saved song on its own
// should never be presented as one of this week's deliberate plays.
String _tasteBasis(BuildContext context, TasteSupport support) {
  String t(String zh, String en) => tr(context, zh, en);
  final actions = [
    if (support.picks) t('点播', 'Direct picks'),
    if (support.favorites) t('收藏', 'Favorites'),
    if (support.playlists) t('加入歌单', 'Playlist adds'),
  ].join(t('、', ', '));
  final days = support.days;
  return t(
    '近 90 天 · $actions记录（$days 天）',
    '$actions on $days ${days == 1 ? "day" : "days"} in the last 90 days',
  );
}

class _LearningStatus extends StatelessWidget {
  const _LearningStatus(this.c);
  final SenseController c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final journal = c.journal;
    final learned = journal.entries
        .where((n) => journal.supportFor(n) != null)
        .toList();
    final main = learned.where((n) => n.scene.isEmpty).firstOrNull;
    final support = main == null ? null : journal.supportFor(main);
    final resumeCloud =
        c.daily.recipient.isNotEmpty || c.interactions.aiRecipient.isNotEmpty;
    final canEnable =
        c.ready && c.store.historyEnabled && c.plugins.firstRecommender != null;
    final title = !c.memory.enabled
        ? t('本机学习已关闭', 'On-device learning is off')
        : !c.learning
        ? t('学习已暂停', 'Learning paused')
        : learned.isEmpty
        ? t('正在了解你的听歌习惯', 'Learning from your listening')
        : t(
            '从听歌记录学到 ${learned.length} 条偏好',
            '${learned.length} preferences learned from plays',
          );
    final observing = journal.observing;
    return Column(
      key: const ValueKey('sense-learning-status'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              c.learning
                  ? Icons.graphic_eq_rounded
                  : Icons.pause_circle_outline,
              color: c.learning ? p.accentInk : p.muted,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: p.ink,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        DefaultTextStyle(
          style: DefaultTextStyle.of(context).style
              .copyWith(color: p.muted, height: 1.55, fontSize: 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!c.learning) ...[
                Text(
                  !c.store.historyEnabled
                      ? t(
                          '播放历史已关闭。可以在设置里重新开启，再从这里开始学习。',
                          'Turn on listening history in Settings to start learning.',
                        )
                      : c.plugins.firstRecommender == null
                      ? t(
                          '启用推荐插件后，就能从你的听歌记录学习。',
                          'Enable the recommendation plugin to learn from listening.',
                        )
                      : t(
                          '开启后，根据主动点播和收藏调整推荐。本地记录最多保留 90 天，平台明细仅在本次打开期间使用。',
                          'Learn from picks and favorites. Local activity lasts up to 90 days. Platform details stay in this session.',
                        ),
                ),
                if (!c.memory.enabled && canEnable) ...[
                  if (resumeCloud)
                    Text(
                      t(
                        '恢复时，之前授权的 AI 互动或每日推荐也可能恢复并消耗用量。',
                        'Resuming may also resume authorized AI prompts or daily picks and use tokens.',
                      ),
                    ),
                  if (c.memory.platformLearning)
                    Text(
                      t(
                        '已允许在本机跨账号保留平台歌手和场景汇总 90 天。',
                        'Artist and context summaries may be kept across accounts for 90 days.',
                      ),
                    ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const ValueKey('sense-start-local-learning'),
                    style: actionButtonStyle,
                    onPressed: () =>
                        guard(context, () => c.memory.setEnabled(true)),
                    icon: const Icon(Icons.graphic_eq_rounded, size: 17),
                    label: Text(
                      resumeCloud
                          ? t('恢复学习', 'Resume learning')
                          : t('开启本机学习', 'Start learning on this device'),
                    ),
                  ),
                ],
              ] else ...[
                if (hasDesktopWorkspace)
                  _WeeklySummary(c)
                else if (c.memory.events.isNotEmpty)
                  Text(
                    t(
                      '近 7 天有 ${c.memory.week.localPicks} 次本机点播。',
                      '${c.memory.week.localPicks} local picks this week.',
                    ),
                  ),
                if (main != null && support != null) ...[
                  Text(_tasteBasis(context, support)),
                  Text(
                    t(
                      '其中有${support.platform ? "至少 " : ""}${support.works} 首${main.tag ? "“${main.value}”风格的歌" : "${main.value} 的歌"}，会优先推荐。',
                      'I’ll recommend more ${main.value} based on ${support.platform ? "at least " : ""}${support.works} tracks.',
                    ),
                  ),
                ] else if (observing != null &&
                    journal.eligible(TasteNote(observing.artist))) ...[
                  Text(_tasteBasis(context, observing.support)),
                  Text(
                    observing.support.works < 2
                        ? t(
                            '还不确定你是否也喜欢${observing.artist}的其他歌，暂不记为长期偏好。',
                            'I’ll wait for more evidence before remembering ${observing.artist} as a long-term favorite.',
                          )
                        : t(
                            '你选过${observing.artist}的多首歌。再听一段时间，看看是否要长期多推荐这位歌手。',
                            'You chose several songs by ${observing.artist}. More recent picks can turn this into a long-term preference.',
                          ),
                  ),
                  if (observing.support.days >= 2 &&
                      observing.support.works < 2)
                    TextButton.icon(
                      key: const ValueKey('sense-confirm-artist'),
                      icon: const Icon(Icons.push_pin_outlined, size: 16),
                      label: Text(
                        t(
                          '也喜欢其他歌，记为长期偏好',
                          'I like their other songs too · Remember artist',
                        ),
                      ),
                      onPressed: c.busy
                          ? null
                          : () => guard(context, () async {
                              final note = TasteNote(
                                observing.artist,
                                locked: true,
                              );
                              if (journal.eligible(note)) {
                                await journal.edit(null, note);
                              }
                            }),
                    ),
                ] else
                  Text(
                    t(
                      '不同天主动听过的多首歌，才会影响长期偏好。自动播放不会单独算作喜欢。',
                      'Repeated choices across songs and days shape long-term taste. Autoplay alone doesn’t count as a like.',
                    ),
                  ),
                if (!c.memory.platformLearning &&
                    c.memory.events.any((e) => e.id.startsWith('cloud:')))
                  Text(
                    t(
                      '平台播放仅统计本次运行。可在「学习与隐私」里允许保留歌手汇总。',
                      'Platform plays count for this session. Enable artist summaries in Learning & Privacy to retain them.',
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Use concrete units. Totals and detailed plays overlap in the current
/// session, so they must never be displayed as a combined play count.
class _WeeklySummary extends StatelessWidget {
  const _WeeklySummary(this.c);
  final SenseController c;

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final p = context.palette;
    final week = c.memory.week;
    final active = c.activeAnswers.length;
    final platform =
        c.memory.platformLearning ||
        week.platformDays.isNotEmpty ||
        c.connected;
    final metrics = [
      (
        t('本机点播 · 7 天', 'Local · 7 days'),
        t('${week.localPicks} 次', '${week.localPicks} picks'),
      ),
      if (platform)
        (
          c.memory.platformLearning
              ? t('平台点播 · 7 天', 'Streaming · 7 days')
              : t('本次平台点播', 'This session'),
          t(
            '${week.platformDays.length} 位歌手',
            '${week.platformDays.length} artists',
          ),
        ),
      (t('生效的回答', 'Active answers'), t('$active 条', '$active')),
    ];
    if (week.localPicks == 0 &&
        week.platformDays.isEmpty &&
        active == 0 &&
        c.memory.events.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: const ValueKey('sense-weekly-summary'),
      padding: const EdgeInsets.only(top: 6, bottom: 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.panelMuted,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
          child: LayoutBuilder(
            builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
              final columns =
                  box.maxWidth >=
                      metrics.length * (c.english ? 113 : 96) * scale
                  ? metrics.length
                  : 1;
              return Wrap(
                runSpacing: 8,
                children: [
                  for (final (label, value) in metrics)
                    SizedBox(
                      width: box.maxWidth / columns,
                      child: Flex(
                        direction: columns == 1
                            ? Axis.horizontal
                            : Axis.vertical,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: columns == 1
                            ? CrossAxisAlignment.center
                            : CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: TextStyle(color: p.muted, fontSize: 12),
                          ),
                          AnimatedSwitcher(
                            duration: Motion.duration(context, Motion.menu),
                            reverseDuration: Motion.duration(
                              context,
                              Motion.release,
                            ),
                            switchInCurve: Motion.easeOut,
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween(
                                      begin: const Offset(0, .14),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: Text(
                              value,
                              key: ValueKey(value),
                              style: TextStyle(
                                color: p.ink,
                                fontWeight: FontWeight.w600,
                                fontSize: columns == 1 ? 13 : 16,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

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
        if (c.store.audio case final index? when c.learning)
          ListenableBuilder(
            listenable: index,
            builder: (context, _) {
              if (index.incomplete || c.memory.events.length < 6) {
                return const SizedBox.shrink();
              }
              final trend = localTempoTrend(
                tracks: index.tracks,
                events: c.memory.events,
                vector: index.vector,
                now: DateTime.now(),
              );
              if (trend == null ||
                  trend.previous == null ||
                  (trend.median - trend.previous!).abs() < 10) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Tooltip(
                  message: t(
                    '本机主动点播 · 近 7 天节奏中位数约 ${trend.median} BPM，上周约 ${trend.previous} BPM',
                    'Local picks · Median tempo ~${trend.median} BPM, previously ~${trend.previous} BPM',
                  ),
                  child: Text(
                    trend.median > trend.previous!
                        ? t(
                            '这周你主动点的本机歌曲，节奏比上周快一些。',
                            'Your local picks this week have been faster.',
                          )
                        : t(
                            '这周你主动点的本机歌曲，节奏比上周慢一些。',
                            'Your local picks this week have been slower.',
                          ),
                    style: TextStyle(color: p.muted),
                  ),
                ),
              );
            },
          ),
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
  String platformName() => switch (item.row) {
    CloudMusicRow(:final source) => localizedPlatformName(
      context,
      source.platform,
    ),
    _ => t('音乐平台', 'your music service'),
  };
  final explanation = switch (SenseFallbackReason.read(item.reason)) {
    SenseFallbackReason.aiFeed => t(
      '这首歌也在${platformName()}的每日推荐里。AI 从候选中选中了它，没有注明具体参考了哪首歌。',
      'This song was also in the daily mix on ${platformName()}. The AI selected it without citing a specific song.',
    ),
    SenseFallbackReason.fillFeed => t(
      '这首歌也在${platformName()}的每日推荐里。AI 没有选它，XL Sense 按本机排序补进了歌单。',
      'This song was also in the daily mix on ${platformName()}. XL Sense added it using the on-device ranking, outside the AI selection.',
    ),
    SenseFallbackReason.ai => t(
      'AI 从候选歌里选了这首，没有注明具体参考了哪首歌。',
      'The AI picked this track without citing a specific song.',
    ),
    SenseFallbackReason.fill => t(
      '这首歌不在 AI 返回的名单里，XL Sense 按本机排序选它补进歌单。',
      'This track was outside the AI selection. XL Sense added it using the on-device ranking.',
    ),
    SenseFallbackReason.variety => t(
      '这首歌没有可展示的收藏、收听记录或偏好依据。',
      'There is no specific favorite, play or preference to show for this pick.',
    ),
    null => null,
  };
  final decision = await showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 460),
      title: Text(t('为什么推荐这首歌？', 'Why this song?')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('《${item.row.title}》  $artist'),
          const SizedBox(height: 10),
          Text(
            item.reason,
            style: TextStyle(color: ctx.palette.accentInk, height: 1.45),
          ),
          if (explanation != null) ...[
            const SizedBox(height: 6),
            Text(explanation),
          ],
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
        // On desktop leave the track title and, when there is room, the
        // favorite / play controls clickable while a question is visible.
        final trailing = (area.width - 380 - 360).clamp(0.0, 144.0);
        final overlapsUndo =
            area.right - trailing - 380 - 12 < (overlay.width + 320) / 2;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            math.max(0, area.left),
            12,
            math.max(0, overlay.width - area.right) + trailing,
            // Reserve a fixed lane only where the centered undo would overlap.
            math.max(0, overlay.height - area.bottom) + (overlapsUndo ? 72 : 0),
          ),
          child: Align(
            alignment: Alignment.bottomRight,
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
                    alignment: Alignment.bottomRight,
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
                            alignment: Alignment.bottomRight,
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
    final draft = sensePreference(input, allowArtist: true);
    if (draft == null || !validTaste(draft.value)) {
      message(
        context,
        tr(
          context,
          '一次写一个偏好，例如“多听粤语”或“少听摇滚”。',
          'Enter one preference, such as “prefer Adele” or “less rock”.',
        ),
      );
      return;
    }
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
