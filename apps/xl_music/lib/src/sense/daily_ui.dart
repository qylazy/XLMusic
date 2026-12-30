part of 'page.dart';

Future<bool> _dailyConsent(BuildContext ctx, AiConnections ai, bool upgrade) {
  String t(String zh, String en) => tr(ctx, zh, en);
  return _confirm(
    ctx,
    upgrade
        ? t('每日 AI 推荐现在会结合音乐记忆', 'Daily mixes now use music memory')
        : t('开启每日 AI 推荐？', 'Enable daily AI mixes?'),
    t(
      hasDesktopWorkspace
          ? '资料足够或确认画像后，每天首次打开时结合本机曲库、平台收藏和每日推荐，避开收藏和听过的作品。新歌不足时，只用 AI 建议的歌名和歌手在已连接平台搜索，可在每日推荐里关闭。\n\n'
                '${ai.selected.label} (${senseTarget(ai).model}) 会收到画像、偏好、互动回答、标签汇总、候选歌名与歌手、收藏和近 7 天收听概况。不限额度时会分批提炼符合条件的作品。每周最多自动更新一次画像，设置限额时为手动使用预留 2,400 tokens。'
          : '学习达标或确认画像后，每天首次打开 XL Sense 时会向 ${ai.selected.label} (${senseTarget(ai).model}) 发送临时编号、音乐标签和汇总统计，自动生成推荐并最多每周更新一次画像。设置限额时会保留 2,400 tokens 供主动使用。',
      hasDesktopWorkspace
          ? 'Once ready, read favorites and daily feeds to avoid saved and previously heard tracks. When short of new music, search connected services using only suggested titles and artists. You can turn this off in Daily Mix.\n\n'
                'Share your profile, preferences, answers, tag summary, candidate credits, favorites and 7-day listening summary with ${ai.selected.label} (${senseTarget(ai).model}). Unlimited mode processes eligible tracks in batches. Profiles update at most weekly. Daily caps reserve 2,400 tokens for manual use.'
          : 'After readiness or profile confirmation, send anonymous IDs, music tags and aggregates to ${ai.selected.label} (${senseTarget(ai).model}) for daily mixes and weekly profile updates. With a daily cap, reserves 2,400 tokens for manual requests.',
    ),
    t('允许自动生成', 'Allow automatic generation'),
    decline: upgrade ? t('使用本机选歌', 'Choose on device') : null,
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
  await guard(
    ctx,
    () => c.configureDaily(
      accepted,
      c.daily.count,
      searchMissing: accepted && hasDesktopWorkspace,
    ),
  );
}

class _DailyReadiness extends StatelessWidget {
  const _DailyReadiness(this.progress, {required this.hasProfile});

  final ListeningProgress progress;
  final bool hasProfile;

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final g = progress;
    final muted = TextStyle(
      fontSize: 12,
      height: 1.45,
      color: context.palette.muted,
    );
    Widget heading(String title, String amount) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            amount,
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );

    final status = hasProfile
        ? t('已有画像', 'Profile available')
        : '${(g.fraction * 100).floor()}%';
    return _DisclosureSection(
      storageId: 'daily-readiness',
      title: t('每日 AI 推荐准备度 · $status', 'Daily AI mix readiness · $status'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (g.platformArtistDays > 0) ...[
              Text(
                hasProfile
                    ? t(
                        '已确认画像，可用于每日 AI 推荐。',
                        'Your confirmed profile is ready for daily AI mixes.',
                      )
                    : t(
                        '近 90 天，以下两项任意一项达标即可。',
                        'Either measure can qualify over the last 90 days.',
                      ),
                style: muted,
              ),
              const SizedBox(height: 12),
              heading(
                t('平台点播', 'Platform picks'),
                '${g.platformArtistDays} / ${ListeningProgress.platformGoal}',
              ),
              Text(
                t(
                  '同一天每位歌手计一次，每天最多计 ${ListeningProgress.dailyArtistLimit} 位。',
                  'Each artist counts once per day, up to ${ListeningProgress.dailyArtistLimit} artists.',
                ),
                style: muted,
              ),
              Divider(height: 24, color: context.palette.line),
              heading(
                t('收听与收藏', 'Listening and favorites'),
                '${(100 * g.detailedFraction).floor()}%',
              ),
              Text(
                t(
                  '平台歌曲数和时长只计本次运行。',
                  'Platform tracks and hours only count for this session.',
                ),
                style: muted,
              ),
            ] else
              Text(
                t(
                  '统计近 90 天的主动点播、当前收藏和搜索。平台歌曲数和时长只计本次运行。',
                  'Based on 90 days of deliberate plays, favorites and searches. Platform tracks and hours count for this session.',
                ),
                style: muted,
              ),
            const SizedBox(height: 8),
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
                        semanticsLabel: label,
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
      ],
    );
  }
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
                if (hasDesktopWorkspace && !c.canDaily) ...[
                  Text(
                    c.learning
                        ? t(
                            '每天在本机按音乐记忆选歌，不用 AI，也不消耗 token。',
                            'Music memory picks songs on this device each day. No AI or tokens needed.',
                          )
                        : t(
                            '按收藏和已保存的偏好选歌。开启学习后，也会参考你的听歌习惯。',
                            'Daily picks use favorites and saved preferences. Turn on learning to include listening habits.',
                          ),
                    style: TextStyle(color: ctx.palette.muted, fontSize: 13),
                  ),
                  if (c.connected) ...[
                    SwitchListTile(
                      key: const ValueKey('sense-memory-platforms'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        t('从已登录平台发现新歌', 'Find music on connected services'),
                      ),
                      subtitle: Text(
                        t(
                          '用平台歌单补充，避开已载入的日推。关闭后只选本机歌曲。',
                          'Use playlists and skip loaded daily picks. Turn off for local tracks only.',
                        ),
                      ),
                      value: c.daily.memoryPlatforms,
                      onChanged: (v) =>
                          guard(ctx, () => c.configureMemoryMix(platforms: v)),
                    ),
                    if (c.learning &&
                        c.daily.memoryPlatforms &&
                        c.canSearchMemoryArtists)
                      SwitchListTile(
                        key: const ValueKey('sense-memory-artist-search'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          t('按偏好歌手找新歌', 'Search by favorite artists'),
                        ),
                        subtitle: Text(
                          t(
                            '每天选歌时，最多向已登录的音乐平台发送 3 个歌手名。不会发送画像或听歌记录。',
                            'Send up to 3 artist names to signed-in services per mix. Your profile and listening history stay on this device.',
                          ),
                        ),
                        value: c.daily.memorySearch,
                        onChanged: (v) => guard(
                          ctx,
                          () => c.configureMemoryMix(searchArtists: v),
                        ),
                      ),
                  ],
                ],
                const SizedBox(height: 8),
                Text(t('每次推荐数量', 'Songs per mix')),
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
                if (c.showingDaily && c.canDaily || c.showingMemoryMix)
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
                if (hasDesktopWorkspace &&
                    c.dailyEnabled &&
                    c.daily.platformDiscovery)
                  SwitchListTile(
                    key: const ValueKey('sense-daily-search'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(t('新歌不足时联网补选', 'Find more songs online')),
                    subtitle: Text(
                      t(
                        '只用 AI 建议的歌名和歌手搜索已连接平台，核对版本后加入歌单。',
                        'Search connected catalogs by suggested title and artist, then verify each version.',
                      ),
                    ),
                    value: c.daily.searchMissing,
                    onChanged: c.busy
                        ? null
                        : (v) => guard(ctx, () => c.setDailySearch(v)),
                  ),
                if (!allowed)
                  Text(
                    !c.store.historyEnabled
                        ? t('请先开启播放历史', 'Enable listening history first')
                        : !c.learning
                        ? t('请先开启学习', 'Enable learning first')
                        : t(
                            '使用 AI 选歌需要连接 AI 服务并开启额度',
                            'AI mixes require a connected AI service and a token budget',
                          ),
                  ),
                const SizedBox(height: 8),
                _DailyReadiness(g, hasProfile: c.journal.portrait.isNotEmpty),
                if (c.hasModel && c.budget.enabled)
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

class _OnlineSupplement extends StatelessWidget {
  const _OnlineSupplement(this.c);
  final SenseController c;

  static bool available(SenseController c) =>
      c.canDaily &&
      c.daily.personalized &&
      c.daily.platformDiscovery &&
      !c.daily.searchMissing &&
      c.canSearchPlatforms;

  Future<void> _search(BuildContext context) async {
    if (!available(c) || c.busy) return;
    final target = senseTarget(c.ai!);
    final revision = c.sourceRevision;
    final ok = await _confirm(
      context,
      tr(context, '让每日推荐联网补选？', 'Find more songs online?'),
      tr(
        context,
        '这次会重新生成歌单并消耗 AI 额度。以后新歌不足时，用 AI 建议的歌名和歌手在已连接平台搜索。不会把听歌记录发给搜索平台。可在「每日推荐」中关闭。',
        'Refresh this mix using your AI budget. When future mixes need more music, search connected services by suggested title and artist only. Your listening history stays out of searches. Turn off in Daily Mix.',
      ),
      tr(context, '开启并刷新', 'Enable and refresh'),
    );
    if (!ok ||
        !context.mounted ||
        !available(c) ||
        c.busy ||
        revision != c.sourceRevision ||
        target != senseTarget(c.ai!)) {
      return;
    }
    await c.setDailySearch(true);
    if (context.mounted &&
        c.canDaily &&
        revision == c.sourceRevision &&
        c.daily.searchMissing &&
        target == senseTarget(c.ai!)) {
      await c.refreshDailyMix();
    }
  }

  @override
  Widget build(BuildContext context) => TextButton(
    key: const ValueKey('sense-platform-retry'),
    onPressed: c.busy ? null : () => guard(context, () => _search(context)),
    child: Text(tr(context, '联网补选', 'Find online')),
  );
}

class _PlatformGap extends StatelessWidget {
  const _PlatformGap(this.c);
  final SenseController c;

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final p = context.palette;
    final report = c.daily.sources;
    final line = switch (report) {
      _ when !c.connected => t(
        '音乐平台连接未恢复，这次只从本机曲库选歌。',
        'Music services could not reconnect. This mix uses your local library.',
      ),
      null => t('这份已保存的歌单只包含本机歌曲。', 'This saved mix only has local tracks.'),
      _ when report.unanswered > 0 && report.verified == 0 => t(
        '联网补选时有 ${report.unanswered} 首搜索失败，本次没有补入平台歌曲。',
        'Search failed for ${report.unanswered} suggestions. No streaming tracks were added.',
      ),
      _ when report.searched > 0 && report.verified == 0 => t(
        '联网核对了 ${report.searched} 首，未找到可用的匹配版本。',
        'No eligible versions matched ${report.searched} extra suggestions.',
      ),
      _ when report.feeds == 0 => t(
        '已连接的平台没有提供每日歌单。',
        'Connected services did not offer a daily playlist.',
      ),
      _ when report.failed == report.feeds => t(
        '平台歌单加载失败。',
        'Could not load the platform playlists.',
      ),
      _ when report.received == 0 => t(
        '平台今日没有返回歌曲。',
        'Today’s platform feeds returned no tracks.',
      ),
      _ when report.eligible == 0 => t(
        '平台返回 ${report.received} 首，排除熟歌、重复和不可用版本后没有新歌。',
        'No new eligible tracks remained after filtering ${report.received} feed results.',
      ),
      _ => t('这次只选中了本机歌曲。', 'Only local tracks were selected for this mix.'),
    };
    return Padding(
      key: const ValueKey('sense-platform-gap'),
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(Icons.cloud_outlined, size: 16, color: p.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(line, style: TextStyle(color: p.muted, fontSize: 13)),
          ),
          if (_OnlineSupplement.available(c))
            _OnlineSupplement(c)
          else if (c.canDaily &&
              (report == null || report.feeds > 0 || c.canSearchPlatforms))
            TextButton(
              key: const ValueKey('sense-platform-retry'),
              onPressed: () => guard(context, c.refreshDailyMix),
              child: Text(t('重新选歌', 'Refresh mix')),
            ),
        ],
      ),
    );
  }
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
          if (c.results.isEmpty && _OnlineSupplement.available(c))
            _OnlineSupplement(c)
          else
            Tooltip(
              message: tr(
                context,
                '重新请求 AI 选歌，会消耗 token',
                'Request a new AI mix. Uses tokens.',
              ),
              child: TextButton.icon(
                key: const ValueKey('sense-daily-retry'),
                onPressed: c.busy
                    ? null
                    : () => guard(context, c.retryDailyMix),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(tr(context, '重试', 'Retry')),
              ),
            ),
        ],
      ),
    );
  }
}
