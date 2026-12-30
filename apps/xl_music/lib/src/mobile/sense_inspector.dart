import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../sense/catalog.dart';
import '../sense/controller.dart';
import '../sense/models.dart';
import '../sense/profile.dart';
import '../sense/recommend.dart';
import '../unified_music.dart';
import 'neon.dart';
import 'sense_shared.dart';
import 'sense_sheets.dart' show showMobileAiUsageSheet;

/// Opens the read-only offline XL Sense Learning Activity & Ranking Inspector
/// as a dedicated mobile subpage.
Future<void> openMobileSenseInspector(
  BuildContext context,
  SenseController controller, {
  bool ranking = false,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => MobileSenseInspectorPage(
      controller: controller,
      initialRanking: ranking,
    ),
  ),
);

enum _InspectorTab { activity, taste, rules, ranking }

/// Purely offline mobile inspector for listening signals, computed taste
/// weights, track tag origins/rules, and ranking funnel diagnostics.
class MobileSenseInspectorPage extends StatefulWidget {
  const MobileSenseInspectorPage({
    required this.controller,
    super.key,
    this.initialRanking = false,
  });

  final SenseController controller;
  final bool initialRanking;

  @override
  State<MobileSenseInspectorPage> createState() =>
      _MobileSenseInspectorPageState();
}

class _MobileSenseInspectorPageState extends State<MobileSenseInspectorPage> {
  late _InspectorTab _tab = widget.initialRanking
      ? _InspectorTab.ranking
      : _InspectorTab.activity;
  bool _recentDecisions = false;
  int _dimension = 0;
  String _scene = '';

  SenseController get c => widget.controller;
  String t(String zh, String en) => tr(context, zh, en);

  String _stamp(DateTime value) {
    final date = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.month)}/${two(date.day)} ${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }

  String _signed(double n) => '${n > 0 ? '+' : ''}${n.toStringAsFixed(2)}';

  String _title(SenseCatalog catalog, String id) {
    final row = catalog.rows[id];
    if (row == null) return t('曲目未在当前曲库中', 'Track outside the current library');
    return [row.title, if (row.artist.isNotEmpty) row.artist].join(' · ');
  }

  String _action(String name) => switch (name) {
    'favorite' => t('收藏', 'Favorite'),
    'unfavorite' => t('取消收藏', 'Unfavorite'),
    'playlist' => t('加入歌单', 'Added to playlist'),
    'skip' => t('早跳', 'Early skip'),
    'skipped' => t('切歌', 'Skipped'),
    'listen' => t('有效收听', 'Listened'),
    'completed' => t('播放完成', 'Completed'),
    'failed' => t('播放失败', 'Playback failed'),
    'removed' => t('移出队列', 'Removed'),
    'interrupted' => t('播放中断', 'Interrupted'),
    'replaced' => t('切换播放', 'Replaced'),
    _ => name,
  };

  String _outcome(String reason) => switch (reason) {
    'recorded' => t('已计入', 'Counted'),
    'updated' => t('更新今日收藏状态', 'Updated today’s favorite'),
    'daily' => t('当日同类行为已满 3 次', 'Daily limit of 3 reached'),
    'inPlaylist' => t('今日已记过加入歌单', 'Playlist addition counted today'),
    'repeat' => t('单曲循环去重', 'Repeat-one duplicate'),
    'seek' => t('拖动后不算早跳', 'Seek excluded from early skips'),
    'samples' => t('有效进度不足两次', 'Fewer than two progress samples'),
    'interrupted' => t('中断不计入', 'Interruption ignored'),
    'paused' => t('暂停时结束，不计入', 'Ended while paused'),
    _ => t('未达到收听或早跳条件', 'Listening threshold not met'),
  };

  String _filterLabel(SenseFilter filter) => switch (filter) {
    SenseFilter.reference => t('缺少参考歌曲或历史', 'Missing reference or history'),
    SenseFilter.keyword => t('关键词不符', 'Keyword'),
    SenseFilter.removed => t('已排除或已在队列中', 'Excluded or queued'),
    SenseFilter.artist => t('歌手不符', 'Artist'),
    SenseFilter.rule => t('命中排除条件', 'Exclusion'),
    SenseFilter.tags => t('缺少必选标签', 'Required tags'),
    SenseFilter.familiar => t('尚不熟悉', 'Unfamiliar'),
    SenseFilter.style => t('风格或场景不符', 'Style or context'),
    SenseFilter.duplicate => t('重复歌名', 'Duplicate titles'),
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;

    return Scaffold(
      key: const ValueKey('mobile-sense-inspector'),
      backgroundColor: tokens.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonPageHeader(
              title: t('学习记录', 'Learning activity'),
              subtitle: t('离线 · 0 tokens', 'Offline · 0 tokens'),
              onBack: () => Navigator.of(context).pop(),
              backTooltip: t('返回', 'Back'),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 2, pad, 10),
              child: NeonSegmentedControl<_InspectorTab>(
                selected: _tab,
                onChanged: (next) => setState(() => _tab = next),
                segments: [
                  NeonSegment(
                    value: _InspectorTab.activity,
                    label: t('行为记录', 'Activity'),
                  ),
                  NeonSegment(
                    value: _InspectorTab.taste,
                    label: t('偏好记忆', 'Taste'),
                  ),
                  NeonSegment(
                    value: _InspectorTab.rules,
                    label: t('标签与规则', 'Tags'),
                  ),
                  NeonSegment(
                    value: _InspectorTab.ranking,
                    label: t('推荐过程', 'Ranking'),
                  ),
                ],
              ),
            ),
            Divider(height: 0.8, thickness: 0.8, color: tokens.hairline),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  c,
                  c.memory,
                  c.store,
                  c.book,
                  c.tags,
                  c.deck,
                  c.budget,
                ]),
                builder: (context, _) {
                  late final catalog = c.inspectionCatalog();
                  late final songs = catalog.songs();
                  return NeonFadeSlide(
                    child: KeyedSubtree(
                      key: ValueKey(_tab),
                      child: switch (_tab) {
                        _InspectorTab.activity => _activityTab(catalog),
                        _InspectorTab.taste => _tasteTab(catalog, songs),
                        _InspectorTab.rules => _rulesTab(catalog, songs),
                        _InspectorTab.ranking => _rankingTab(),
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoCard(
    String title,
    String body, {
    NeonStatusTone tone = NeonStatusTone.accent,
    Widget? footer,
  }) {
    final tokens = context.neon;
    final (bg, border, fg) = switch (tone) {
      NeonStatusTone.accent => (
        tokens.accentSoft,
        tokens.activeBorder,
        tokens.accentInk,
      ),
      NeonStatusTone.success => (
        tokens.successSoft,
        tokens.success.withValues(alpha: .32),
        tokens.success,
      ),
      NeonStatusTone.warning => (
        tokens.warningSoft,
        tokens.warning.withValues(alpha: .34),
        tokens.warning,
      ),
      NeonStatusTone.danger => (
        tokens.dangerSoft,
        tokens.danger.withValues(alpha: .34),
        tokens.danger,
      ),
      NeonStatusTone.neutral => (tokens.surface, tokens.hairline, tokens.ink),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: NeonRadius.card,
        border: Border.all(color: border, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 5,
        children: [
          Text(
            title,
            style: NeonTypography.bodyLarge(tokens)
                .copyWith(color: fg, fontSize: 14.5),
          ),
          if (body.isNotEmpty)
            Text(
              body,
              style: NeonTypography.bodySmall(tokens)
                  .copyWith(color: tokens.ink, height: 1.48),
            ),
          if (footer != null) ...[const SizedBox(height: 4), footer],
        ],
      ),
    );
  }

  Widget _metricRow(String title, String detail, {String? value}) {
    final tokens = context.neon;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: NeonRadius.control,
        border: Border.all(color: tokens.hairline, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(
            spacing: 10,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: NeonTypography.bodyLarge(tokens)
                      .copyWith(fontSize: 14),
                ),
              ),
              if (value != null)
                Text(
                  value,
                  style: NeonTypography.tabularCaption(tokens)
                      .copyWith(color: tokens.accentInk, fontSize: 13),
                ),
            ],
          ),
          if (detail.isNotEmpty)
            Text(
              detail,
              style: NeonTypography.bodySmall(tokens).copyWith(height: 1.45),
            ),
        ],
      ),
    );
  }

  Widget _liveCard() => ValueListenableBuilder<Duration>(
    valueListenable: c.deck.position,
    builder: (context, _, _) {
      final sample = c.memory.sample;
      final state = !c.memory.enabled
          ? t('学习已关闭', 'Learning is off')
          : !c.store.historyEnabled
          ? t('播放历史已关闭', 'History is off')
          : c.plugins.firstRecommender == null
          ? t('推荐插件未启用', 'No active recommendation plugin')
          : !c.memory.sampling
          ? t('学习暂停', 'Learning paused')
          : sample == null
          ? t('等待有效播放', 'Waiting for playback')
          : sample.playing
          ? t('正在采样', 'Listening')
          : t('采样暂停', 'Sampling paused');
      final tone = sample != null && sample.playing
          ? NeonStatusTone.success
          : !c.memory.sampling
          ? NeonStatusTone.neutral
          : NeonStatusTone.accent;
      return _infoCard(
        [state, if (sample != null) c.deck.current?.title ?? ''].join(' · '),
        sample == null
            ? ''
            : [
                t(
                  '有效收听 ${(sample.heardMs / 1000).toStringAsFixed(1)} 秒',
                  '${(sample.heardMs / 1000).toStringAsFixed(1)} s heard',
                ),
                t('进度推进 ${sample.advances} 次', '${sample.advances} advances'),
                if (sample.recommended) t('来自推荐', 'Recommended'),
                if (sample.automatic && !sample.recommended)
                  t('队列续播', 'Queue advance'),
                if (sample.scene.isNotEmpty) sample.scene,
                if (sample.seeked) t('已跳过拖动时长', 'Seek excluded'),
                t('结束后结算', 'Pending track end'),
              ].join(' · '),
        tone: tone,
      );
    },
  );

  Widget _pagedList(
    String storageKey,
    List<Widget> header,
    int itemCount,
    Widget Function(int index) itemBuilder,
  ) {
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    return ListView.builder(
      key: PageStorageKey(storageKey),
      padding: EdgeInsets.fromLTRB(pad, 14, pad, metrics.padding.bottom + 24),
      itemCount: header.length + itemCount,
      itemBuilder: (context, index) => index < header.length
          ? header[index]
          : itemBuilder(index - header.length),
    );
  }

  Widget _activityTab(SenseCatalog catalog) {
    final events = c.memory.events;
    final week = c.memory.week;
    final log = c.memory.decisions;
    final sessions = <String, int>{};
    for (final event in events) {
      sessions.putIfAbsent(event.session, () => sessions.length + 1);
    }

    return _pagedList(
      'mobile-inspector-events-$_recentDecisions',
      [
        _liveCard(),
        if (c.learning &&
            !_recentDecisions &&
            (events.isNotEmpty || week.platformDays.isNotEmpty))
          _metricRow(
            t('近 7 天的收听依据', 'Last 7 days of listening'),
            [
              t(
                '本机 · 主动点播 ${week.localPicks} 次，队列续播 ${week.localAutomatic} 次，推荐续播 ${week.localRecommended} 次，早跳 ${week.localSkipped} 次。',
                'Local · ${week.localPicks} picks, ${week.localAutomatic} queue advances, ${week.localRecommended} automatic recommendations, ${week.localSkipped} early skips.',
              ),
              if (week.localUnknown > 0)
                t(
                  '另有 ${week.localUnknown} 次旧播放无法确认来源，未算入主动点播。',
                  '${week.localUnknown} older plays with unknown origin do not count as picks.',
                ),
              if (week.platformDays.isNotEmpty)
                c.memory.platformLearning
                    ? t(
                        '平台 · 主动点播过 ${week.platformDays.length} 位歌手。按天汇总，无法还原播放次数。',
                        'Streaming · ${week.platformDays.length} artists chosen. Daily summaries are not play counts.',
                      )
                    : t(
                        '平台 · 本次运行主动点播过 ${week.platformDays.length} 位歌手。',
                        'Streaming · ${week.platformDays.length} artists chosen this session.',
                      ),
            ].join('\n'),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: NeonSegmentedControl<bool>(
            selected: _recentDecisions,
            onChanged: (v) => setState(() => _recentDecisions = v),
            segments: [
              NeonSegment(
                value: false,
                label: t('已记住', 'Saved'),
                badge: '${events.length}',
              ),
              NeonSegment(
                value: true,
                label: t('本次判定', 'Decisions'),
                badge: '${log.length}',
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: MobileSenseDisclosureCard(
            icon: Icons.info_outline_rounded,
            title: _recentDecisions
                ? t('判定规则说明（最近 100 次）', 'Decision rules (last 100)')
                : t('记录规则说明（本地 90 天）', 'Retention rules (90d local)'),
            child: Text(
              _recentDecisions
                  ? t(
                      '进度实际推进两次后，收听满 30 秒可计入。听满 80% 并自然结束可算完成。未拖动且听了 2 至 15 秒、未到全曲 25% 时切歌才算早跳。',
                      'Two advances are required. Listen for 30 s, or finish with at least 80% heard. Early skips require 2 to under 15 s, less than 25%, and no seek.',
                    )
                  : t(
                      '本地明细保留 90 天，平台明细仅本次有效。右侧是原始记录分。取消收藏撤回原加分。自动续播只轻微影响单曲，推荐播放用于去重。',
                      '90 days for local tracks; platform details are session only. Raw scores at right. Unsaving retracts the bonus.',
                    ),
              style: NeonTypography.bodySmall(context.neon)
                  .copyWith(height: 1.48),
            ),
          ),
        ),
      ],
      _recentDecisions ? log.length : events.length,
      (i) {
        if (_recentDecisions) {
          final d = log[log.length - 1 - i];
          return _metricRow(
            _title(catalog, d.id),
            [
              _stamp(d.time),
              _action(d.reason),
              if (d.heardMs != null)
                '${(d.heardMs! / 1000).toStringAsFixed(1)} s',
              if (d.seeked) t('拖动', 'Seek'),
              if (d.recommended) t('推荐', 'Recommended'),
              _outcome(d.outcome),
            ].join(' · '),
          );
        }
        final e = events[events.length - 1 - i];
        return _metricRow(
          _title(catalog, e.id),
          [
            _stamp(e.time),
            _action(e.reason),
            if (e.isPlay)
              e.recommended
                  ? t('推荐播放', 'Recommended')
                  : e.unknownOrigin
                  ? t('旧记录 · 来源未知', 'Legacy · origin unknown')
                  : e.automatic
                  ? t('队列续播', 'Queue advance')
                  : t('主动点播', 'Direct play'),
            t('第 ${sessions[e.session]} 段', 'Session ${sessions[e.session]}'),
            if (e.scene.isNotEmpty) e.scene,
            e.id.startsWith('cloud:') ? t('平台', 'Platform') : t('本地', 'Local'),
          ].join(' · '),
          value: _signed(e.weight),
        );
      },
    );
  }

  Widget _tasteTab(SenseCatalog catalog, List<SenseSong> songs) {
    final tokens = context.neon;
    final events = c.preferenceHistory;
    final profile = senseProfile(songs, events, scene: _scene);
    final dimensions = [
      (t('歌手', 'Artists'), profile.artists),
      (t('歌曲', 'Songs'), profile.tracks),
      (t('标签', 'Tags'), profile.tags),
    ];
    final rows = dimensions[_dimension].$2.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return _pagedList(
      'mobile-inspector-taste-$_dimension-$_scene',
      [
        if (c.portraitTrace case final trace? when trace.$1 == c.portraitGuard)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: MobileSenseDisclosureCard(
              icon: Icons.auto_awesome_outlined,
              title: 'XL Sense $portraitVersion · ${c.portraitUsage ?? ""}',
              subtitle: c.journal.portrait == trace.$3.summary
                  ? t('已确认画像依据', 'Confirmed profile trace')
                  : t('分析预览依据', 'Analysis preview trace'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Text(
                    trace.$3.summary,
                    style: NeonTypography.bodyMedium(tokens),
                  ),
                  for (final card in trace.$2.refs.values)
                    _metricRow(
                      '${card.note.value} · ${card.kind}',
                      '${trace.$3.notes.any((n) => n.id == card.note.id) ? t("采用", "Selected") : t("未采用", "Omitted")} · ${card.metrics}',
                    ),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tokens.surfaceMuted,
                      borderRadius: NeonRadius.control,
                    ),
                    child: SelectableText(
                      trace.$2.prompt,
                      style: NeonTypography.bodySmall(tokens)
                          .copyWith(fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (c.learning &&
            c.memory.platformLearning &&
            c.memory.week.platformDays.isNotEmpty)
          _metricRow(
            t(
              '平台主动点播 · 近 7 天',
              'Artists chosen on streaming services · 7 days',
            ),
            [
              t(
                '同一歌手每天计一次。仅供近期选歌参考，手动偏好和排除条件优先。',
                'Counted once per artist per day. Explicit preferences and exclusions take priority.',
              ),
              c.memory.week.platformDays.entries
                  .take(8)
                  .map(
                    (e) =>
                        t('${e.key} · ${e.value} 天', '${e.key} · ${e.value}d'),
                  )
                  .join(' · '),
            ].join('\n'),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: MobileSenseDisclosureCard(
            icon: Icons.info_outline_rounded,
            title: c.memory.sampling
                ? t(
                    '已关联 ${profile.matched} / ${events.length} 条记录',
                    '${profile.matched} / ${events.length} signals matched',
                  )
                : t('学习暂停 · 已保留偏好', 'Learning paused · retained taste'),
            child: Text(
              t(
                '根据当前曲库和标签计算。近期与长期影响分别每 7 天和 30 天减半。近 7 天同一场景或时段有 3 天早跳，才会进一步降低这首歌的优先级。',
                'Based on loaded tracks and tags. Short and long-term weights halve every 7 and 30 days. Early skips on three days within a week in this context lower only this track.',
              ),
              style: NeonTypography.bodySmall(tokens).copyWith(height: 1.48),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: NeonSegmentedControl<int>(
            selected: _dimension,
            onChanged: (i) => setState(() => _dimension = i),
            segments: [
              for (var i = 0; i < dimensions.length; i++)
                NeonSegment(value: i, label: dimensions[i].$1),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: NeonFilterChipBar<String>(
            padding: EdgeInsets.zero,
            selected: _scene,
            onSelected: (scene) => setState(() => _scene = scene),
            items: [
              for (final scene in ['', ...senseScenes])
                NeonChipItem(
                  value: scene,
                  label: scene.isEmpty ? t('当前时段', 'Time of day') : scene,
                ),
            ],
          ),
        ),
        if (rows.isEmpty)
          _metricRow(
            t('还没有这类偏好', 'No preferences here yet'),
            t(
              '试试主动点播或收藏。风格判断需要至少 3 位歌手的不同作品带有同一标签。',
              'Pick or save a song. Styles require distinct works from at least three artists with the same tag.',
            ),
          ),
      ],
      rows.length,
      (i) {
        final e = rows[i];
        return _metricRow(
          _dimension == 1 ? _title(catalog, e.key) : e.key,
          '',
          value: _signed(e.value),
        );
      },
    );
  }

  Widget _rulesTab(SenseCatalog catalog, List<SenseSong> songs) {
    final labeled = songs
        .where(
          (s) => s.tags.isNotEmpty || s.favorite || s.inPlaylist || s.recent,
        )
        .toList();
    final rules = c.book.rules;
    return _pagedList(
      'mobile-inspector-rules',
      [
        _infoCard(
          t('长期排除条件 · ${rules.length}', 'Saved exclusions · ${rules.length}'),
          '',
        ),
        for (final rule in rules)
          _metricRow(
            describeIntent(rule, english: c.english),
            rule.scene.isEmpty ? t('所有场景', 'All activities') : rule.scene,
          ),
        for (final entry in c.book.recipes.entries)
          _metricRow(
            entry.key,
            [
              t('已保存的听法', 'Saved recipe'),
              describeIntent(entry.value, english: c.english),
            ].join(' · '),
          ),
        _metricRow(
          t('曲库线索 · ${labeled.length}', 'Library signals · ${labeled.length}'),
          '',
        ),
      ],
      labeled.length,
      (i) {
        final s = labeled[i];
        final row = catalog.rows[s.id];
        final source = row is LocalMusicRow
            ? c.tags.labelOrigins(row.track)
            : const <String, String>{};
        return _metricRow(
          _title(catalog, s.id),
          [
            if (s.favorite) t('已收藏', 'Favorite'),
            if (s.inPlaylist) t('在歌单中', 'In playlist'),
            if (s.recent) t('最近播放', 'Recent'),
            for (final tag in s.tags)
              '$tag（${switch (source[tag]) {
                'manual' => t('手动', 'manual'),
                'corrected' => t('已纠正', 'corrected'),
                'classified' => t('分类', 'classifier'),
                _ => t('曲目信息', 'metadata'),
              }}）',
          ].join(' · '),
        );
      },
    );
  }

  Widget _rankingTab() {
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final savedPlatform = c.daily.ids
        .where((id) => id.startsWith('cloud:'))
        .length;
    final runs = [
      if (c.previewRun case final r?) (t('最近预览', 'Latest preview'), r),
      if (c.refillRun case final r?) (t('最近续播', 'Latest refill'), r),
    ];
    final budget = c.budget;
    return ListView(
      key: const PageStorageKey('mobile-inspector-ranking'),
      padding: EdgeInsets.fromLTRB(pad, 14, pad, metrics.padding.bottom + 24),
      children: [
        if (c.daily.sources case final report? when c.showingDaily)
          _infoCard(
            c.previewRun == null
                ? t('今日歌单 · 已从本机恢复', 'Today’s mix · Saved locally')
                : t('今日歌单来源', 'Where today’s mix came from'),
            [
              if (report.feeds == 0)
                t('本次没有可用的平台每日歌单。', 'No platform daily playlist was available.')
              else
                t(
                  '已读取 ${report.feeds - report.failed} / ${report.feeds} 个平台推荐源，返回 ${report.received} 首。',
                  'Read ${report.feeds - report.failed} of ${report.feeds} feeds, returning ${report.received} tracks.',
                ),
              t(
                '合并已载入曲库并筛选去重后，平台歌曲剩 ${report.eligible} 首。',
                '${report.eligible} platform tracks remained after merging and filtering the library.',
              ),
              if (report.total > 0)
                t(
                  '交给 AI 排序的 ${report.total} 首中，平台 ${report.sent} 首，本机 ${report.total - report.sent} 首。',
                  'Sent ${report.total} candidates for ranking · ${report.sent} streaming and ${report.total - report.sent} local.',
                ),
              if (report.searched > 0)
                t(
                  '另按歌名和歌手联网核对 ${report.searched} 首，匹配 ${report.verified} 首。',
                  'Verified ${report.verified} of ${report.searched} additional suggestions.',
                ),
              if (report.unanswered > 0)
                t(
                  '有 ${report.unanswered} 首未能完成平台搜索。',
                  'Search failed for ${report.unanswered} suggestions.',
                ),
              t(
                '生成时选入平台 $savedPlatform 首，本机 ${c.daily.ids.length - savedPlatform} 首。',
                'Saved mix · $savedPlatform streaming and ${c.daily.ids.length - savedPlatform} local.',
              ),
            ].join('\n'),
          ),
        _infoCard(
          t(
            '今日 AI 解析 · ${budget.calls} 次',
            'AI requests today · ${budget.calls}',
          ),
          '${budget.estimated ? '≈ ' : ''}${mobileSenseNumber(budget.used)} tokens · ${t('查看记录、学习和续播不消耗额度', 'Viewing, learning and refills use no tokens')}',
          footer: c.ai == null
              ? null
              : NeonPillButton(
                  label: t('AI 请求明细', 'AI request history'),
                  icon: Icons.receipt_long_outlined,
                  tone: NeonButtonTone.secondary,
                  compact: true,
                  onPressed: () => showMobileAiUsageSheet(context, c.ai!),
                ),
        ),
        if (c.busy)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: MobileSenseProgressCard(
              key: ObjectKey(c.selectionProgress),
              activity: c.selectionProgress,
              compact: true,
              fallbackStatus: t('正在整理推荐…', 'Building recommendations…'),
              onCancel: c.cancel,
            ),
          ),
        if (c.notice case final notice?)
          _metricRow(t('运行提示', 'Status'), notice),
        if (runs.isEmpty &&
            !c.busy &&
            !(c.showingDaily && c.daily.sources != null))
          _metricRow(
            t('本次运行暂无推荐记录', 'No rankings this session'),
            t(
              '在 XL Sense 生成预览后，这里会显示筛选过程和每首歌的分数。',
              'Generate a preview in XL Sense to see filtering and score details.',
            ),
          ),
        for (final (name, run) in runs) ..._runWidgets(name, run),
      ],
    );
  }

  Iterable<Widget> _runWidgets(String name, SenseRun run) sync* {
    final stats = run.stats;
    final daily = c.showingDaily && identical(run, c.previewRun);
    final extra = daily ? c.daily.sources?.verified ?? 0 : 0;
    final intent = describeIntent(run.intent, english: c.english);
    final model = run.fallback
        ? t('AI 回退到本地解析', 'AI fallback to local')
        : run.model == null
        ? t('本地解析', 'Local')
        : run.model!.isEmpty
        ? 'AI'
        : run.model!;
    yield _metricRow(
      '$name · ${_stamp(run.time)}',
      [
        intent.isEmpty ? t('自由推荐', 'Open mix') : intent,
        '$model · ${run.estimated ? '≈ ' : ''}${mobileSenseNumber(run.tokens)} tokens',
      ].join('\n'),
    );
    if (run.platforms.isNotEmpty) {
      yield _metricRow(
        run.platforms.join(' · '),
        '${run.terms.join(' / ')}\n${t('返回 ${run.platformResults} 首 · 命中 ${run.discovered} 首', '${run.platformResults} returned · ${run.discovered} matched')}',
      );
    }
    yield _metricRow(
      extra > 0
          ? t(
              '原候选 ${stats.candidates} → 符合 ${stats.eligible} · 另核实 $extra 首 → 选中 ${run.order.length}',
              'Pool ${stats.candidates} → ${stats.eligible} eligible + $extra verified → ${run.order.length} picks',
            )
          : t(
              '候选 ${stats.candidates} → 筛选后 ${stats.eligible} → 选中 ${run.order.length}',
              'Pool ${stats.candidates} → Eligible ${stats.eligible} → Picks ${run.order.length}',
            ),
      [
        t(
          '本地 ${run.local} · 平台 ${stats.candidates - run.local} · 关联行为 ${stats.history}/${run.events}',
          'Local ${run.local} · Cloud ${stats.candidates - run.local} · Signals ${stats.history}/${run.events}',
        ),
        if (run.failures > 0)
          t(
            '平台请求失败 ${run.failures} 次',
            '${run.failures} failed platform requests',
          ),
        for (final entry in stats.filtered.entries)
          '${_filterLabel(entry.key)} −${entry.value}',
      ].join('\n'),
    );
    if (run.order.isEmpty) return;
    yield _metricRow(
      t('排序插件 · ${run.plugin}', 'Ranker · ${run.plugin}'),
      daily
          ? t(
              '右侧是本机初选得分。插件调整候选顺序后，AI 再结合音乐记忆选歌，最后核对版本、排除条件和来源。',
              'Scores reflect the initial local ranking. AI uses music memory after plugin ranking. Version, exclusion and source checks shape the saved mix.',
            )
          : t(
              '右侧为本地总分。先按曲风、偏好与曲库线索评分，再平衡歌手和新歌比例，最后交给插件排序。',
              'Local score at right. Artist spacing and discovery are balanced before the plugin orders the tracks.',
            ),
    );
    for (final (i, item) in run.order.indexed) {
      final p = item.pick;
      final match =
          p.score -
          p.noteWeight -
          p.songWeight -
          p.artistWeight -
          p.tagWeight -
          p.libraryWeight -
          p.variation;
      yield _metricRow(
        '${i + 1}. ${item.title}',
        [
          [
            if (item.artist.isNotEmpty) item.artist,
            p.reason,
            t('插件排序前第 ${item.rank}', 'Pre-plugin rank ${item.rank}'),
          ].join(' · '),
          [
            if (p.noteWeight != 0)
              t(
                '长期记忆 ${_signed(p.noteWeight)}',
                'Memory ${_signed(p.noteWeight)}',
              ),
            t('歌曲 ${_signed(p.songWeight)}', 'Track ${_signed(p.songWeight)}'),
            t(
              '歌手 ${_signed(p.artistWeight)}',
              'Artist ${_signed(p.artistWeight)}',
            ),
            t('标签 ${_signed(p.tagWeight)}', 'Tags ${_signed(p.tagWeight)}'),
            t(
              '曲库与近期收听 ${_signed(p.libraryWeight)}',
              'Library & recency ${_signed(p.libraryWeight)}',
            ),
            t('匹配与探索 ${_signed(match)}', 'Match & discovery ${_signed(match)}'),
            t(
              '随机变化 ${_signed(p.variation)}',
              'Variation ${_signed(p.variation)}',
            ),
          ].join(' · '),
        ].join('\n'),
        value: _signed(p.score),
      );
    }
  }
}
