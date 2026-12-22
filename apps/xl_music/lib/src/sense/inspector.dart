import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../design.dart';
import '../ai/ai_usage_view.dart';
import '../unified_music.dart';
import 'catalog.dart';
import 'controller.dart';
import 'models.dart';
import 'progress_ui.dart';
import 'recommend.dart';
import 'profile.dart';

Future<void> showSenseInspector(BuildContext context, SenseController c) =>
    showDialog<void>(context: context, builder: (_) => _Inspector(c));

String _stamp(DateTime value) {
  final date = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.month)}/${two(date.day)}  ${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
}

String _signed(double n) => '${n > 0 ? '+' : ''}${n.toStringAsFixed(2)}';

class _Inspector extends StatefulWidget {
  const _Inspector(this.c);
  final SenseController c;
  @override
  State<_Inspector> createState() => _InspectorState();
}

class _InspectorState extends State<_Inspector> {
  SenseController get c => widget.c;
  String t(String zh, String en) => tr(context, zh, en);
  bool _recent = false;
  int _dimension = 0;
  String _scene = '';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
      backgroundColor: p.panel,
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 780,
        height: 690,
        child: DefaultTabController(
          length: 4,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                child: Row(
                  children: [
                    Icon(Icons.manage_search_rounded, color: p.accentInk),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        t('学习记录', 'Learning activity'),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: p.ink,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: t('关闭', 'Close'),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              TabBar(
                labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                labelStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                labelColor: p.accentInk,
                unselectedLabelColor: p.muted,
                indicatorColor: p.accent,
                dividerColor: p.line,
                tabs: [
                  Tab(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(t('行为记录', 'Activity')),
                    ),
                  ),
                  Tab(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(t('偏好记忆', 'Taste')),
                    ),
                  ),
                  Tab(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(t('标签与规则', 'Tags & rules')),
                    ),
                  ),
                  Tab(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(t('推荐过程', 'Ranking')),
                    ),
                  ),
                ],
              ),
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
                  builder: (_, _) {
                    final catalog = c.inspectionCatalog();
                    final songs = catalog.songs();
                    return TabBarView(
                      children: [
                        _activity(catalog),
                        _taste(catalog, songs),
                        _rules(catalog, songs),
                        _ranking(),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _note(String title, String body) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(15),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: p.accentSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: p.accentInk,
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 5),
          Text(body, style: TextStyle(color: p.ink, fontSize: 13, height: 1.5)),
        ],
      ),
    );
  }

  Widget _row(String title, String detail, [String? value]) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontWeight: FontWeight.w600, color: p.ink),
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                Text(
                  value,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: p.accentInk,
                  ),
                ),
              ],
            ],
          ),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              detail,
              style: TextStyle(fontSize: 13, height: 1.5, color: p.muted),
            ),
          ],
        ],
      ),
    );
  }

  // Build only visible records, even with the full 90-day listening window.
  Widget _list(
    String key,
    List<Widget> header,
    int count,
    Widget Function(int) item,
  ) => ListView.builder(
    key: PageStorageKey(key),
    primary: false,
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
    itemCount: header.length + count,
    itemBuilder: (_, i) =>
        i < header.length ? header[i] : item(i - header.length),
  );

  String _title(SenseCatalog catalog, String id) {
    final row = catalog.rows[id];
    if (row == null) return t('曲目未在当前曲库中', 'Track outside the current library');
    return [row.title, if (row.artist.isNotEmpty) row.artist].join('  ·  ');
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

  Widget _live() => ValueListenableBuilder(
    valueListenable: c.deck.position,
    builder: (_, _, _) {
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
      return _note(
        [state, if (sample != null) c.deck.current?.title ?? ''].join('  ·  '),
        sample == null
            ? t(
                '播放结束或切歌时才结算。只有同时开启学习和播放历史，并启用推荐插件，才会记录新行为。',
                'Listens settle at track end or on skip. Learning, history and a recommendation plugin must all be enabled.',
              )
            : [
                t(
                  '有效收听 ${(sample.heardMs / 1000).toStringAsFixed(1)} 秒',
                  '${(sample.heardMs / 1000).toStringAsFixed(1)} s heard',
                ),
                t('进度推进 ${sample.advances} 次', '${sample.advances} advances'),
                if (sample.recommended) t('来自推荐', 'Recommended'),
                if (sample.scene.isNotEmpty) sample.scene,
                if (sample.seeked) t('已跳过拖动时长', 'Seek excluded'),
                t('结束后结算', 'Pending track end'),
              ].join('  ·  '),
      );
    },
  );

  Widget _activity(SenseCatalog catalog) {
    final events = c.memory.events;
    final log = c.memory.decisions;
    final sessions = <String, int>{};
    for (final event in events) {
      sessions.putIfAbsent(event.session, () => sessions.length + 1);
    }
    return _list(
      'events-$_recent',
      [
        _live(),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: Text(t('已记住 ${events.length}', 'Saved ${events.length}')),
              selected: !_recent,
              onSelected: (_) => setState(() => _recent = false),
            ),
            ChoiceChip(
              label: Text(t('本次判定 ${log.length}', 'Decisions ${log.length}')),
              selected: _recent,
              onSelected: (_) => setState(() => _recent = true),
            ),
          ],
        ),
        _row(
          _recent
              ? t('最近 100 次判定，仅本次运行可见', 'Last 100 decisions in this session')
              : t(
                  '本地明细保留 90 天，平台明细仅本次有效',
                  '90 days for local tracks. Platform details are session only.',
                ),
          _recent
              ? t(
                  '进度实际推进两次后，收听满 30 秒可计入。听满 80% 并自然结束可算完成。未拖动且听了 2 至 15 秒、未到全曲 25% 时切歌才算早跳。',
                  'Two advances are required. Listen for 30 s, or finish with at least 80% heard. Early skips require 2 to under 15 s, less than 25%, and no seek.',
                )
              : t(
                  '右侧为原始权重。同一天反复收藏只保留最后一次。推荐曲听完的权重减半。',
                  'Raw weights at right. The last daily favorite wins. Recommended completions carry half weight.',
                ),
        ),
      ],
      _recent ? log.length : events.length,
      (i) {
        if (_recent) {
          final d = log[log.length - 1 - i];
          return _row(
            _title(catalog, d.id),
            [
              _stamp(d.time),
              _action(d.reason),
              if (d.heardMs != null)
                '${(d.heardMs! / 1000).toStringAsFixed(1)} s',
              if (d.seeked) t('拖动', 'Seek'),
              if (d.recommended) t('推荐', 'Recommended'),
              _outcome(d.outcome),
            ].join('  ·  '),
          );
        }
        final e = events[events.length - 1 - i];
        return _row(
          _title(catalog, e.id),
          [
            _stamp(e.time),
            _action(e.reason),
            t('第 ${sessions[e.session]} 段', 'Session ${sessions[e.session]}'),
            if (e.scene.isNotEmpty) e.scene,
            e.id.startsWith('cloud:') ? t('平台', 'Platform') : t('本地', 'Local'),
          ].join('  ·  '),
          _signed(e.weight),
        );
      },
    );
  }

  Widget _taste(SenseCatalog catalog, List<SenseSong> songs) {
    final events = c.memory.events;
    final profile = senseProfile(songs, events, scene: _scene);
    final dimensions = [
      (t('歌手', 'Artists'), profile.artists),
      (t('歌曲', 'Songs'), profile.tracks),
      (t('标签', 'Tags'), profile.tags),
    ];
    final rows = dimensions[_dimension].$2.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return _list(
      'taste-$_dimension-$_scene',
      [
        if (c.portraitTrace case final trace? when trace.$1 == c.portraitGuard)
          ExpansionTile(
            title: Text('XL Sense $portraitVersion · ${c.portraitUsage ?? ""}'),
            children: [
              _note(
                c.journal.portrait == trace.$3.summary
                    ? t('已确认', 'Confirmed')
                    : t('分析预览', 'Preview'),
                trace.$3.summary,
              ),
              for (final card in trace.$2.refs.values)
                _note(
                  '${card.note.value} · ${card.kind}',
                  '${trace.$3.notes.any((n) => n.id == card.note.id) ? t("采用", "Selected") : t("未采用", "Omitted")} · ${card.metrics}',
                ),
              SelectableText(trace.$2.prompt),
            ],
          ),

        _note(
          c.memory.sampling
              ? t(
                  '已关联 ${profile.matched} / ${events.length} 条记录',
                  '${profile.matched} / ${events.length} signals matched',
                )
              : t(
                  '学习暂停，以下为已保留的偏好',
                  'Learning paused. Showing retained preferences.',
                ),
          t(
            '用当前曲库和标签计算。正值越高越偏好，负值降低推荐机会。近期与长期权重分别每 7 天和 90 天减半。早跳只影响这首歌，同一场景累计 3 天后才计入负偏好。',
            'Uses loaded tracks and tags. Higher values indicate preference. Recent and long-term weights halve every 7 and 90 days. Early skips only affect the track, with negative evidence after three days in this context.',
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (var i = 0; i < dimensions.length; i++)
              ChoiceChip(
                label: Text(dimensions[i].$1),
                selected: _dimension == i,
                onSelected: (_) => setState(() => _dimension = i),
              ),
          ],
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final scene in ['', ...senseScenes])
                TextButton(
                  onPressed: () => setState(() => _scene = scene),
                  style: TextButton.styleFrom(
                    foregroundColor: scene == _scene
                        ? context.palette.accentInk
                        : context.palette.muted,
                    backgroundColor: scene == _scene
                        ? context.palette.accentSoft
                        : null,
                  ),
                  child: Text(scene.isEmpty ? t('当前时段', 'Time of day') : scene),
                ),
            ],
          ),
        ),
        if (rows.isEmpty)
          _row(
            t('还没有这类偏好', 'No preferences here yet'),
            t(
              '收藏一首歌，或完整听完后再查看。标签偏好还需要歌曲有对应标签。',
              'Favorite a song or finish a listen. Tag preferences also require tagged tracks.',
            ),
          ),
      ],
      rows.length,
      (i) {
        final e = rows[i];
        return _row(
          _dimension == 1 ? _title(catalog, e.key) : e.key,
          '',
          _signed(e.value),
        );
      },
    );
  }

  Widget _rules(SenseCatalog catalog, List<SenseSong> songs) {
    final labeled = songs
        .where(
          (s) => s.tags.isNotEmpty || s.favorite || s.inPlaylist || s.recent,
        )
        .toList();
    final rules = c.book.rules;
    return _list(
      'rules',
      [
        _note(
          t('长期排除条件 · ${rules.length}', 'Saved exclusions · ${rules.length}'),
          t(
            '在「音乐记忆」里管理排除条件。保存的听法只在你主动使用时生效。收藏、歌单和最近播放也能直接影响选歌。',
            'Manage exclusions in Music memory. Recipes apply when used. Favorites, playlists and recent plays also influence ranking.',
          ),
        ),
        for (final rule in rules)
          _row(
            describeIntent(rule, english: c.english),
            rule.scene.isEmpty ? t('所有场景', 'All activities') : rule.scene,
          ),
        for (final entry in c.book.recipes.entries)
          _row(
            entry.key,
            [
              t('已保存的听法', 'Saved recipe'),
              describeIntent(entry.value, english: c.english),
            ].join('  ·  '),
          ),
        _row(
          t('曲库线索 · ${labeled.length}', 'Library signals · ${labeled.length}'),
          t(
            '仅显示当前可用曲目。没有已保存的标签时，才参考歌名与专辑。',
            'Loaded tracks only. Title and album hints apply when saved tags are absent.',
          ),
        ),
      ],
      labeled.length,
      (i) {
        final s = labeled[i];
        final row = catalog.rows[s.id];
        final source = row is LocalMusicRow
            ? c.tags.labelOrigins(row.track)
            : const <String, String>{};
        return _row(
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
          ].join('  ·  '),
        );
      },
    );
  }

  String _filter(SenseFilter filter) => switch (filter) {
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

  Widget _ranking() {
    final runs = [
      if (c.previewRun case final r?) (t('最近预览', 'Latest preview'), r),
      if (c.refillRun case final r?) (t('最近续播', 'Latest refill'), r),
    ];
    final budget = c.budget;
    return ListView(
      key: const PageStorageKey('ranking'),
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        _note(
          t(
            '今日 AI 解析 · ${budget.calls} 次',
            'AI requests today · ${budget.calls}',
          ),
          '${budget.estimated ? '≈ ' : ''}${budget.used} tokens  ·  ${t('查看记录、学习和续播不消耗额度', 'Viewing, learning and refills use no tokens')}',
        ),
        if (c.ai case final service?)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => showAiUsage(context, service),
              icon: const Icon(Icons.receipt_long_outlined, size: 16),
              label: Text(t('AI 请求明细', 'AI request history')),
            ),
          ),
        if (c.busy)
          SenseProgressView(
            key: ObjectKey(c.selectionProgress),
            activity: c.selectionProgress,
            compact: true,
            fallbackStatus: t('正在整理推荐…', 'Building recommendations…'),
            onCancel: c.cancel,
            margin: const EdgeInsets.only(bottom: 12),
          ),
        if (c.notice case final notice?) _row(t('运行提示', 'Status'), notice),
        if (runs.isEmpty && !c.busy)
          _row(
            t('本次运行暂无推荐记录', 'No rankings this session'),
            t(
              '在 XL Sense 生成预览后，这里会显示筛选过程和每首歌的分数。',
              'Generate a preview in XL Sense to see filtering and score details.',
            ),
          ),
        for (final (name, run) in runs) ..._run(name, run),
      ],
    );
  }

  Iterable<Widget> _run(String name, SenseRun run) sync* {
    final stats = run.stats;
    final intent = describeIntent(run.intent, english: c.english);
    final model = run.fallback
        ? t('AI 回退到本地解析', 'AI fallback to local')
        : run.model == null
        ? t('本地解析', 'Local')
        : run.model!.isEmpty
        ? 'AI'
        : run.model!;
    yield _row(
      '$name  ·  ${_stamp(run.time)}',
      [
        intent.isEmpty ? t('自由推荐', 'Open mix') : intent,
        '$model  ·  ${run.estimated ? '≈ ' : ''}${run.tokens} tokens',
      ].join('\n'),
    );
    if (run.platforms.isNotEmpty) {
      yield _row(
        run.platforms.join('  ·  '),
        '${run.terms.join('  /  ')}\n${t('返回 ${run.platformResults} 首 · 命中 ${run.discovered} 首', '${run.platformResults} returned · ${run.discovered} matched')}',
      );
    }
    yield _row(
      t(
        '候选 ${stats.candidates}  →  筛选后 ${stats.eligible}  →  选中 ${run.order.length}',
        'Pool ${stats.candidates}  →  Eligible ${stats.eligible}  →  Picks ${run.order.length}',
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
          '${_filter(entry.key)}  −${entry.value}',
      ].join('\n'),
    );
    if (run.order.isEmpty) return;
    yield _row(
      t('排序插件 · ${run.plugin}', 'Ranker · ${run.plugin}'),
      t(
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
      yield _row(
        '${i + 1}   ${item.title}',
        [
          [
            if (item.artist.isNotEmpty) item.artist,
            p.reason,
            t('插件排序前第 ${item.rank}', 'Pre-plugin rank ${item.rank}'),
          ].join('  ·  '),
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
              'Library and recency ${_signed(p.libraryWeight)}',
            ),
            t(
              '匹配与探索 ${_signed(match)}',
              'Match and discovery ${_signed(match)}',
            ),
            t(
              '随机变化 ${_signed(p.variation)}',
              'Variation ${_signed(p.variation)}',
            ),
          ].join('  ·  '),
        ].join('\n'),
        _signed(p.score),
      );
    }
  }
}
