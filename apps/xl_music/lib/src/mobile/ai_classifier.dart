import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../classifier.dart';
import '../track_art.dart';
import 'neon.dart';

class MobileClassifierPage extends StatefulWidget {
  const MobileClassifierPage({
    super.key,
    required this.controller,
    required this.onAiSettings,
    required this.onPlaylists,
  });
  final MusicClassifier controller;
  final VoidCallback onAiSettings, onPlaylists;
  @override
  State<MobileClassifierPage> createState() => _MobileClassifierPageState();
}

class _MobileClassifierPageState extends State<MobileClassifierPage> {
  MusicClassifier get c => widget.controller;
  String t(String zh, String en) => tr(context, zh, en);
  String? _group;
  bool _refresh = false;
  double get pad => context.neonMetrics.pagePadding;
  String _label(String? name) => name ?? t('待确认', 'Review');
  int get _fresh => _refresh ? c.total : c.total - c.reused;

  Future<void> _pickScope() => showNeonActionSheet(
    context,
    title: t('分类范围', 'Music to classify'),
    actions: [
      for (final entry in c.scopes.entries)
        NeonActionItem(
          label: entry.value,
          icon: entry.key == 'all'
              ? Icons.library_music_outlined
              : entry.key == 'favorites'
              ? Icons.favorite_outline_rounded
              : Icons.queue_music_rounded,
          selected: c.scope == entry.key,
          onTap: () => c.selectScope(entry.key),
        ),
    ],
  );

  Future<void> _start() async {
    if (c.useAi && _fresh > 0) {
      final model = c.model;
      final provider = c.aiProvider;
      final scope = c.scope;
      final count = _fresh;
      final ok = await showNeonConfirmSheet(
        context,
        title: t('使用 $provider 分类？', 'Use $provider to classify?'),
        message: t(
          '将向 $model 发送 $count 首歌的歌名、歌手和专辑，预计 ${(count + 23) ~/ 24} 次请求，可能产生费用。音频和文件路径留在本机。',
          'Send titles, artists and albums for $count tracks to $model in about ${(count + 23) ~/ 24} requests. Charges may apply. Audio and file paths stay on this device.',
        ),
        confirmLabel: t('开始分类', 'Start classification'),
        cancelLabel: t('取消', 'Cancel'),
        icon: Icons.auto_awesome_outlined,
      );
      if (!ok ||
          !mounted ||
          c.model != model ||
          c.aiProvider != provider ||
          c.scope != scope ||
          count != _fresh ||
          !c.useAi) {
        return;
      }
    }
    _group = null;
    await c.start(refresh: _refresh);
  }

  Widget _setup() {
    final n = context.neon;
    final mode = c.mode;
    return ListView(
      key: const ValueKey('classifier-setup'),
      padding: EdgeInsets.fromLTRB(pad, 8, pad, 24),
      children: [
        NeonGroupCard(
          title: t('选择音乐', 'Choose music'),
          children: [
            NeonListRow(
              title: c.scopes[c.scope] ?? t('请选择', 'Choose a collection'),
              icon: Icons.library_music_outlined,
              showChevron: true,
              valueText: t('${c.total} 首', englishCount(c.total, 'track')),
              onTap: _pickScope,
            ),
          ],
        ),
        const SizedBox(height: 18),
        NeonGroupCard(
          title: t('分类方式', 'Group by'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  NeonFilterChipBar<String>(
                    padding: EdgeInsets.zero,
                    selected: mode?.id,
                    items: [
                      for (final item in c.modes)
                        NeonChipItem(value: item.id, label: item.title),
                    ],
                    onSelected: c.selectMode,
                  ),
                  if (mode != null && mode.labels.isNotEmpty)
                    Text(
                      mode.labels.join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodySmall(n)
                          .copyWith(color: n.subtle),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        NeonGroupCard(
          title: t('分析模式', 'Analysis'),
          children: [
            NeonListRow(
              title: t('AI 辅助', 'AI assistance'),
              icon: Icons.auto_awesome_outlined,
              subtitle: c.model == null
                  ? t('尚未连接 AI 服务', 'No AI service connected')
                  : '${c.aiProvider} · ${c.model}',
              trailing: Switch.adaptive(
                value: c.useAi,
                onChanged: c.model == null ? null : c.setUseAi,
              ),
            ),
            if (c.aiAvailable)
              NeonListRow(
                title: c.model == null
                    ? t('去连接 AI 服务', 'Connect an AI service')
                    : t('更换服务或模型', 'Change service or model'),
                onTap: widget.onAiSettings,
                showChevron: true,
                icon: Icons.hub_outlined,
              ),
            if (c.reused > 0)
              NeonListRow(
                title: t(
                  '重新分析已缓存的 ${c.reused} 首',
                  'Reanalyze ${c.reused} cached tracks',
                ),
                trailing: Switch.adaptive(
                  value: _refresh,
                  onChanged: (value) => setState(() => _refresh = value),
                ),
              ),
            if (c.useAi)
              NeonListRow(
                title: t('预计请求', 'Estimated requests'),
                valueText: '${(_fresh + 23) ~/ 24}',
              ),
          ],
        ),
        const SizedBox(height: 24),
        NeonPillButton(
          key: const ValueKey('classifier-start'),
          icon: Icons.auto_awesome_rounded,
          expanded: true,
          label: c.total == 0
              ? t('所选范围内没有歌曲', 'No tracks in this selection')
              : c.useAi
              ? t('开始 AI 分类', 'Start AI classification')
              : t('开始离线分类', 'Classify offline'),
          onPressed: c.total == 0 ? null : _start,
        ),
      ],
    );
  }

  Widget _meter() => NeonProgressMeter(
    label: t('正在分类', 'Classifying'),
    valueLabel: '${c.processed} / ${c.total}',
    caption: c.reused == 0
        ? null
        : t('已复用 ${c.reused} 首的结果', 'Reused ${c.reused} cached results'),
    fraction: c.total == 0 ? 0 : c.processed / c.total,
  );

  Widget _status() {
    final stage = c.stage;
    final running = stage == ClassificationStage.running;
    final saved = stage == ClassificationStage.saved;
    final failed = stage == ClassificationStage.failed;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(pad + 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            if (running)
              _meter()
            else if (saved || failed) ...[
              Icon(
                saved
                    ? Icons.check_circle_outline_rounded
                    : Icons.error_outline_rounded,
                size: 54,
                color: saved ? context.neon.accent : context.neon.warning,
              ),
              Text(
                saved
                    ? t(
                        '已创建 ${c.savedCount} 个歌单',
                        'Created ${c.savedCount} playlists',
                      )
                    : t('分类未完成', 'Classification interrupted'),
                style: NeonTypography.titleLarge(context.neon),
                textAlign: TextAlign.center,
              ),
              if (c.error != null) Text(c.error!, textAlign: TextAlign.center),
            ] else ...[
              Center(
                child: NeonMotion.reduced(context)
                    ? Icon(
                        Icons.auto_awesome_outlined,
                        size: 30,
                        color: context.neon.accentInk,
                      )
                    : CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: context.neon.accent,
                      ),
              ),
              Text(
                stage == ClassificationStage.saving
                    ? t('正在创建歌单…', 'Creating playlists…')
                    : t('正在读取分类规则…', 'Loading classification rules…'),
                textAlign: TextAlign.center,
              ),
            ],
            if (saved)
              NeonPillButton(
                label: t('查看歌单', 'View playlists'),
                onPressed: widget.onPlaylists,
                expanded: true,
              ),
            if (failed)
              NeonPillButton(
                label: t('重试', 'Retry'),
                onPressed: c.retry,
                expanded: true,
              ),
            if (running)
              NeonPillButton(
                label: t('停止分类', 'Stop classification'),
                onPressed: c.cancel,
                tone: NeonButtonTone.secondary,
                expanded: true,
              ),
            if (saved || (failed && c.modes.isNotEmpty))
              NeonPillButton(
                label: t('重新分类', 'Start again'),
                onPressed: c.reset,
                expanded: true,
                tone: NeonButtonTone.tonal,
              ),
          ],
        ),
      ),
    );
  }

  void _correct(LibraryTrack track, String? before) {
    showNeonActionSheet(
      context,
      title: track.title,
      subtitle: track.artist,
      actions: [
        for (final label in <String?>[...?c.mode?.labels, null])
          NeonActionItem(
            label: _label(label),
            selected: label == before,
            icon: label == null
                ? Icons.help_outline_rounded
                : Icons.label_outline_rounded,
            onTap: () => c.correct(track, label),
          ),
      ],
    );
  }

  Widget _preview() {
    final groups = c.groups;
    final keys = groups.keys.toList();
    if (keys.isEmpty) return _status();
    final selected = groups.containsKey(_group) ? _group : keys.first;
    final tracks = groups[selected]!;
    final selectedCount = c.selected.length;
    final pending = c.cancelled || (c.error != null && !c.saveFailed);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, 6, pad, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      if (pending || c.error != null)
                        Container(
                          decoration: BoxDecoration(
                            color: context.neon.warningSoft,
                            borderRadius: NeonRadius.card,
                            border: Border.all(
                              color: context.neon.warning.withValues(
                                alpha: .32,
                              ),
                              width: 0.8,
                            ),
                          ),
                          child: NeonListRow(
                            title:
                                c.error ??
                                t(
                                  '已停止，保留 ${c.processed} 首的结果',
                                  'Stopped after ${c.processed} tracks',
                                ),
                            icon: Icons.info_outline_rounded,
                            iconColor: context.neon.warning,
                            trailing: TextButton(
                              onPressed: c.retry,
                              child: Text(
                                pending
                                    ? t('继续分类', 'Continue')
                                    : t('重试', 'Retry'),
                              ),
                            ),
                          ),
                        ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final label in keys)
                            NeonChip(
                              label: _label(label),
                              badge: '${groups[label]!.length}',
                              icon: label == null
                                  ? Icons.help_outline_rounded
                                  : c.selected.contains(label)
                                  ? Icons.check_circle_rounded
                                  : Icons.circle_outlined,
                              selected: selected == label,
                              onTap: () => setState(() => _group = label),
                            ),
                        ],
                      ),
                      if (selected != null)
                        NeonGroupCard(
                          children: [
                            NeonListRow(
                              title: t(
                                '保存「$selected」为歌单',
                                'Save “$selected” as playlist',
                              ),
                              trailing: Switch.adaptive(
                                value: c.selected.contains(selected),
                                onChanged: (v) => c.setSelected(selected, v),
                              ),
                            ),
                          ],
                        )
                      else
                        Text(
                          t(
                            '点按歌曲调整分组，待确认不写入歌单。',
                            'Tap a track to assign a group.',
                          ),
                          style: NeonTypography.bodySmall(context.neon)
                              .copyWith(color: context.neon.warning),
                        ),
                    ],
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: tracks.length,
                itemBuilder: (_, i) {
                  final track = tracks[i];
                  return NeonTrackTile(
                    key: ValueKey(track.path),
                    title: track.title,
                    subtitle: track.artist,
                    artwork: TrackArt(track: track, size: 44),
                    onTap: () => _correct(track, selected),
                    trailing: IconButton(
                      icon: const Icon(Icons.drive_file_rename_outline_rounded),
                      tooltip: t('调整分组', 'Change group'),
                      onPressed: () => _correct(track, selected),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: context.neon.surface,
            border: Border(
              top: BorderSide(color: context.neon.hairline, width: 0.8),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, 10, pad, 12),
            child: NeonPillButton(
              label: t(
                '创建本地歌单（$selectedCount 个）',
                'Create playlists ($selectedCount)',
              ),
              icon: Icons.playlist_add_rounded,
              expanded: true,
              onPressed: selectedCount == 0 ? null : c.save,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (_, _) {
      final neon = context.neon;
      final metrics = context.neonMetrics;
      return Scaffold(
        backgroundColor: neon.canvas,
        appBar: AppBar(
          backgroundColor: neon.canvas,
          foregroundColor: neon.ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            t('歌曲分类', 'Classification'),
            style: NeonTypography.titleMedium(neon).copyWith(fontSize: 18),
          ),
          actions: [
            if (c.stage == ClassificationStage.preview)
              TextButton(onPressed: c.reset, child: Text(t('重新分类', 'Reset'))),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: metrics.maxContentWidth),
              child: NeonFadeSlide(
                child: KeyedSubtree(
                  key: ValueKey(c.stage),
                  child: switch (c.stage) {
                    ClassificationStage.ready => _setup(),
                    ClassificationStage.preview => _preview(),
                    _ => _status(),
                  },
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
