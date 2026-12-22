part of 'page.dart';

Future<bool> _dailyConsent(BuildContext ctx, AiConnections ai, bool upgrade) {
  String t(String zh, String en) => tr(ctx, zh, en);
  return _confirm(
    ctx,
    upgrade
        ? t('每日 AI 推荐现在会结合音乐记忆', 'Daily mixes now use music memory')
        : t('开启每日 AI 推荐？', 'Enable daily AI mixes?'),
    t(
      Platform.isMacOS
          ? '学习达标或确认画像后，每天首次打开时读取已连接平台的收藏和每日推荐，排除已收藏和听过的歌曲。向 ${ai.selected.label} (${senseTarget(ai).model}) 发送画像、偏好及互动回答、曲库标签汇总、候选歌名和歌手、标签、收藏与近 7 天收听概况（不限额度时分批提炼全部符合条件的作品），生成歌单。每周最多自动更新一次画像。设置限额时会保留 2,400 tokens 供手动使用。'
          : '学习达标或确认画像后，每天首次打开 XL Sense 时会向 ${ai.selected.label} (${senseTarget(ai).model}) 发送临时编号、音乐标签和汇总统计，自动生成推荐并最多每周更新一次画像。设置限额时会保留 2,400 tokens 供主动使用。',
      Platform.isMacOS
          ? 'Once ready, load favorites and daily feeds from connected services to filter out saved and previously heard tracks. Share your profile, preferences and learning answers, library tag summary, candidate titles, artists, tags, favorites and 7-day listening summary (all eligible tracks in batches with unlimited budget) with ${ai.selected.label} (${senseTarget(ai).model}) for daily mixes and weekly profile updates. With a daily cap, reserves 2,400 tokens for manual use.'
          : 'After readiness or profile confirmation, send anonymous IDs, music tags and aggregates to ${ai.selected.label} (${senseTarget(ai).model}) for daily mixes and weekly profile updates. With a daily cap, reserves 2,400 tokens for manual requests.',
    ),
    t('允许自动生成', 'Allow automatic generation'),
    decline: upgrade ? t('仅用本地推荐', 'Use local picks') : null,
  );
}

Future<void> _authorizeDaily(
  BuildContext ctx,
  SenseController c, {
  bool upgrade = false,
}) async {
  final ai = c.ai;
  if (ai == null || !c.hasModel) return;
  try {
    await c.prepareDailyTarget();
  } on AiException catch (error) {
    if (ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(content: Text(tr(ctx, error.message, error.english))),
      );
    }
    return;
  }
  if (!ctx.mounted) return;
  final target = senseTarget(ai);
  final accepted = await _dailyConsent(ctx, ai, upgrade);
  if (!ctx.mounted || !c.hasModel || target != senseTarget(ai)) return;
  if (upgrade && !c.needsDailyConsent) return;
  if (!accepted && !upgrade) return;
  await guard(ctx, () => c.configureDaily(accepted, c.daily.count));
}

Future<void> _dailyDialog(BuildContext context, SenseController c) async {
  String t(String zh, String en) => tr(context, zh, en);
  final seed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(t('音乐记忆与每日推荐', 'Memory & daily mix')),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            c,
            c.memory,
            c.journal,
            c.store,
            c.ai,
            c.budget,
          ]),
          builder: (ctx, _) {
            final g = c.progress;
            final allowed = c.learning && c.hasModel && c.budget.enabled;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t('从听歌习惯学习', 'Learn from listening')),
                  value: c.memory.enabled,
                  onChanged: (v) => guard(ctx, () => c.memory.setEnabled(v)),
                ),
                _DisclosureSection(
                  title: t(
                    '学习进度 · ${(g.fraction * 100).floor()}%',
                    'Learning · ${(g.fraction * 100).floor()}%',
                  ),
                  children: [
                    Text(
                      t(
                        '综合近 90 天记录，无需每项达标。平台收听仅计本次。',
                        'Based on up to 90 days of listens, saved songs and search history. Platform listens count this session only.',
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final (label, value, goal) in [
                      (t('有效收听（小时）', 'Listening hours'), g.hours, 5),
                      (t('不同歌曲', 'Distinct tracks'), g.distinct, 100),
                      (t('不同搜索词', 'Saved searches'), g.searches, 10),
                      (t('收藏', 'Favorites'), g.favorites, 20),
                      (t('活跃天数', 'Active days'), g.days, 5),
                    ])
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            Expanded(child: Text(label)),
                            Expanded(
                              child: LinearProgressIndicator(
                                value: (value / goal).clamp(0.0, 1.0),
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            SizedBox(
                              width: 84,
                              child: Text(
                                '${value is double ? value.toStringAsFixed(1) : value} / $goal',
                                textAlign: TextAlign.end,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                TextButton.icon(
                  onPressed: () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: Text(
                    t(
                      '用收藏和歌单生成画像',
                      'Build profile from favorites and playlists',
                    ),
                  ),
                ),
                const Divider(),
                SwitchListTile(
                  key: const ValueKey('sense-daily-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(t('每日 AI 推荐', 'Daily AI mix')),
                  value: c.dailyEnabled,
                  onChanged: !allowed && !c.dailyEnabled
                      ? null
                      : (v) async {
                          if (!v) {
                            await guard(
                              ctx,
                              () => c.configureDaily(false, c.daily.count),
                            );
                            return;
                          }
                          await _authorizeDaily(ctx, c);
                        },
                ),
                if (!allowed)
                  Text(
                    !c.store.historyEnabled
                        ? t('请先开启播放历史', 'Enable listening history first')
                        : !c.learning
                        ? t('请先开启学习', 'Enable learning first')
                        : t(
                            '请先连接 AI 并开启额度',
                            'Connect AI and enable the budget first',
                          ),
                  ),
                if (c.showingDaily && c.canDaily)
                  TextButton.icon(
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(t('刷新今日推荐', 'Refresh daily mix')),
                    onPressed: c.busy
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            guard(context, c.refreshDailyMix);
                          },
                  ),
                if (allowed) Text(t('下次生成', 'Next mix')),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final n in [10, 20, 30, 50])
                      ChoiceChip(
                        label: Text(t('$n 首', '$n tracks')),
                        showCheckmark: false,
                        selected: c.daily.count == n,
                        onSelected: (_) => guard(ctx, () => c.setDailyCount(n)),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(t('完成', 'Done')),
        ),
      ],
    ),
  );
  if (seed == true && context.mounted) await _seed(context, c);
}

class _DailyNotice extends StatelessWidget {
  const _DailyNotice(this.c, this.message);
  final SenseController c;
  final String message;

  @override
  Widget build(BuildContext context) {
    if (!c.dailyFailed || !c.canDaily) return _Note(message);
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: p.muted),
          const SizedBox(width: 8),
          Expanded(child: _Note(message)),
          const SizedBox(width: 8),
          Tooltip(
            message: tr(
              context,
              '重新请求 AI 选歌，会消耗 token',
              'Request a new AI mix. Uses tokens.',
            ),
            child: TextButton.icon(
              key: const ValueKey('sense-daily-retry'),
              onPressed: c.busy ? null : () => guard(context, c.retryDailyMix),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(tr(context, '重试', 'Retry')),
            ),
          ),
        ],
      ),
    );
  }
}
