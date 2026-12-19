import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'classifier.dart';
import 'design.dart';
import 'motion.dart';
import 'playback_popover.dart';

/// Host-owned interface for an installed classifier. Viewing the page only
/// describes the plugin. The user starts each classification and save.
class ClassifierPage extends StatelessWidget {
  const ClassifierPage({
    super.key,
    required this.controller,
    required this.onAiSettings,
    required this.onPlaylists,
  });

  final MusicClassifier controller;
  final VoidCallback onAiSettings, onPlaylists;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final child = switch (controller.stage) {
        ClassificationStage.ready => _Setup(controller, onAiSettings),
        ClassificationStage.preview => _Preview(controller),
        _ => _Status(controller, onPlaylists),
      };
      return TweenAnimationBuilder<double>(
        key: ValueKey((controller, controller.stage)),
        tween: Tween(begin: 0, end: 1),
        duration: Motion.duration(context, Motion.normal),
        curve: Motion.easeOut,
        builder: (_, value, child) => Transform.translate(
          offset: Offset(0, (1 - value) * 6),
          child: Opacity(opacity: value, child: child),
        ),
        child: child,
      );
    },
  );
}

String _count(BuildContext context, int count) =>
    tr(context, '$count 首', count == 1 ? '1 song' : '$count songs');

String _groupName(BuildContext context, String? label) =>
    label ?? tr(context, '待确认', 'Needs review');

class _Heading extends StatelessWidget {
  const _Heading(this.title, {this.leading, this.trailing});
  final String title;
  final Widget? leading, trailing;
  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      ?leading,
      Expanded(
        child: Semantics(
          header: true,
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontSize: MediaQuery.sizeOf(context).width < 800 ? 21 : 27,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      ?trailing,
    ],
  );
}

/// All three menus use the same host popover as playback and settings.
class _Picker<T> extends StatelessWidget {
  const _Picker({
    super.key,
    required this.label,
    required this.value,
    required this.values,
    required this.name,
    required this.onPick,
    this.inline = false,
  });
  final String label;
  final T value;
  final List<T> values;
  final String Function(T) name;
  final ValueChanged<T> onPick;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final title = name(value);
    return LayoutBuilder(
      builder: (context, box) => PlaybackPopover(
        label: '$label · $title',
        icon: Icons.keyboard_arrow_down_rounded,
        above: false,
        openOnHover: false,
        width: box.maxWidth.clamp(224.0, 420.0),
        preferredHeight: values.length * 36.0 + 10,
        builder: (context, close) => MusicMenuList(
          items: [
            for (final option in values)
              (
                label: name(option),
                icon: null,
                selected: value == option,
                action: () {
                  close();
                  if (option != value) onPick(option);
                },
              ),
          ],
        ),
        trigger: Container(
          constraints: BoxConstraints(
            minHeight: inline ? 34 : actionButtonHeight,
          ),
          padding: EdgeInsets.symmetric(horizontal: inline ? 9 : 12),
          decoration: BoxDecoration(
            color: inline ? p.panelMuted : p.panel,
            borderRadius: BorderRadius.circular(11),
            border: inline ? null : Border.all(color: p.lineStrong),
          ),
          child: Row(
            spacing: 5,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: inline ? 12.5 : 14,
                    color: p.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.expand_more_rounded, size: 17, color: p.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _Setup extends StatelessWidget {
  const _Setup(this.c, this.onSettings);
  final MusicClassifier c;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 760;
        final compact = box.maxHeight < 435 || (!wide && box.maxHeight < 600);
        final paired = !wide && box.maxWidth >= 484;
        final gap = compact ? 9.0 : 22.0;
        final mode = c.mode;
        Widget section(String title, Widget child) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: compact ? 5 : 8,
          children: [
            Text(
              title,
              style: TextStyle(
                color: p.muted,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            child,
          ],
        );
        final scopeLabel = t('分类范围', 'Music source');
        final scopes = c.scopes;
        final scope = section(
          scopeLabel,
          _Picker<String>(
            key: const ValueKey('classifier-scope'),
            value: c.scope,
            values: scopes.keys.toList(),
            label: scopeLabel,
            name: (key) => switch (key) {
              'all' => t('本地音乐', 'Local music'),
              'favorites' => t('本地喜欢', 'Local favorites'),
              _ => scopes[key] ?? '',
            },
            onPick: c.selectScope,
          ),
        );
        final modes = section(t('分类维度', 'Group by'), _Modes(c));
        final form = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (paired)
              Row(
                spacing: 14,
                children: [
                  Expanded(flex: 2, child: scope),
                  Expanded(flex: 3, child: modes),
                ],
              )
            else ...[
              scope,
              SizedBox(height: gap),
              modes,
            ],
            if (mode != null) ...[
              SizedBox(height: compact ? 7 : 12),
              TweenAnimationBuilder<double>(
                key: ValueKey(mode.id),
                tween: Tween(begin: 0, end: 1),
                duration: Motion.duration(context, Motion.normal),
                builder: (_, value, child) =>
                    Opacity(opacity: value, child: child),
                child: compact
                    ? Tooltip(
                        message: mode.labels.join(' · '),
                        child: Text(
                          mode.labels.join('  ·  '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: p.muted,
                          ),
                        ),
                      )
                    : Wrap(
                        spacing: 14,
                        runSpacing: 8,
                        children: [
                          for (final label in mode.labels)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Icon(Icons.circle, size: 5, color: p.accent),
                                Flexible(
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 13,
                                      height: 1.55,
                                      color: p.muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
              ),
            ],
          ],
        );
        final review = _Plan(
          c,
          key: ValueKey((c.scope, mode?.id, c.aiProvider)),
          compact: compact,
          paired: compact && paired,
          onSettings: onSettings,
        );
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: compact ? 0 : 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Heading(
                    c.name,
                    trailing: c.aiAvailable && c.aiProvider != null
                        ? IconButton(
                            key: const ValueKey('classifier-settings'),
                            tooltip: t('AI 服务设置', 'AI settings'),
                            icon: const Icon(Icons.tune_rounded, size: 20),
                            onPressed: onSettings,
                          )
                        : null,
                  ),
                  if (!compact)
                    Text(
                      t(
                        '先预览分组，再选择要创建的本地歌单。',
                        'Preview groups before creating local playlists.',
                      ),
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 14,
                        height: 1.6,
                      ),
                    ),
                  SizedBox(
                    height: compact
                        ? 8
                        : wide
                        ? 36
                        : gap,
                  ),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 36,
                      children: [
                        Expanded(child: form),
                        Expanded(child: review),
                      ],
                    )
                  else ...[
                    form,
                    SizedBox(height: gap),
                    review,
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Modes extends StatelessWidget {
  const _Modes(this.c);
  final MusicClassifier c;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final modes = c.modes;
    final index = modes.indexWhere((m) => m.id == c.mode?.id);
    if (index < 0) return Text(tr(context, '暂无分类维度', 'No modes available'));
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth - 8) / modes.length;
        final fits = modes.every(
          (m) =>
              MediaQuery.textScalerOf(context).scale(13) *
                  (m.title.runes.length + 1) <=
              width,
        );
        if (!fits) {
          return _Picker(
            key: const ValueKey('classifier-mode'),
            label: tr(context, '分类维度', 'Group by'),
            value: modes[index].id,
            values: [for (final mode in modes) mode.id],
            name: (id) => modes.firstWhere((m) => m.id == id).title,
            onPick: c.selectMode,
          );
        }
        return Container(
          height: actionButtonHeight,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: p.panelMuted,
            border: Border.all(color: p.line),
            borderRadius: actionButtonRadius,
          ),
          child: Stack(
            children: [
              SlidingIndicator(
                index: index,
                count: modes.length,
                width: width,
                height: actionButtonHeight - 8,
                color: p.panel,
                markerKey: const ValueKey('classifier-mode-marker'),
              ),
              Row(
                children: [
                  for (final (i, mode) in modes.indexed)
                    Expanded(
                      child: Semantics(
                        selected: i == index,
                        child: TextButton(
                          key: ValueKey('classifier-mode-${mode.id}'),
                          onPressed: () => c.selectMode(mode.id),
                          style: TextButton.styleFrom(
                            minimumSize: Size.zero,
                            padding: EdgeInsets.zero,
                            foregroundColor: i == index ? p.accentInk : p.muted,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            mode.title,
                            maxLines: 1,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Plan extends StatefulWidget {
  const _Plan(
    this.c, {
    required this.onSettings,
    required this.compact,
    required this.paired,
    super.key,
  });
  final MusicClassifier c;
  final VoidCallback onSettings;
  final bool compact, paired;
  @override
  State<_Plan> createState() => _PlanState();
}

class _PlanState extends State<_Plan> {
  bool _refresh = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = widget.c;
    String t(String zh, String en) => tr(context, zh, en);
    final total = c.total;
    final ai = c.useAi;
    final provider = c.aiProvider;
    final force = _refresh && c.reused > 0;
    final batches = force ? (total / 24).ceil() : c.batches;
    final sent = force ? total : total - c.reused;
    final refreshLabel = t(
      '重新分析已缓存的 ${c.reused} 首',
      'Reclassify ${c.reused} cached songs',
    );
    final model = [
      provider,
      c.model,
    ].nonNulls.where((s) => s.isNotEmpty).join(' · ');
    final enabled = total > 0 && c.mode != null && (!ai || provider != null);
    final compact = widget.compact;
    final info = Text(
      total == 0
          ? t('这个范围没有本地歌曲。', 'No local songs in this selection.')
          : ai
          ? batches == 0
                ? t(
                    '全部命中缓存，无需调用 AI。',
                    'Cached results cover all songs. No AI calls needed.',
                  )
                : t(
                    '只发送 $sent 首的歌名、歌手和专辑，预计 $batches 次请求，可能产生费用。音频和文件路径留在本机。',
                    'Only titles, artists and albums for $sent songs are sent. About $batches requests. Charges may apply. Audio and paths stay on your device.',
                  )
          : t(
              '在本机按歌曲信息分类，不联网。无法判断的歌曲将列为「待确认」。',
              'Uses local metadata offline. Uncertain songs go to Needs review.',
            ),
      style: TextStyle(fontSize: 12.5, color: p.muted, height: 1.5),
    );
    final cached = total > 0 && c.reused > 0;
    final refresh = Row(
      children: [
        Checkbox(
          key: const ValueKey('classifier-refresh'),
          materialTapTargetSize: compact
              ? MaterialTapTargetSize.shrinkWrap
              : null,
          semanticLabel: refreshLabel,
          value: force,
          onChanged: (value) => setState(() => _refresh = value == true),
        ),
        Expanded(
          child: Text(
            refreshLabel,
            style: TextStyle(color: p.ink, fontSize: 13),
          ),
        ),
      ],
    );
    final start = FilledButton.icon(
      key: const ValueKey('classifier-start'),
      style: actionButtonStyle,
      onPressed: enabled ? () => c.start(refresh: force) : null,
      icon: Icon(
        ai ? Icons.auto_awesome_rounded : Icons.category_outlined,
        size: 17,
      ),
      label: Text(
        ai
            ? t('开始 AI 分类', 'Start AI classification')
            : t('开始离线分类', 'Start offline'),
      ),
    );
    final plan = DecoratedBox(
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 14 : 21,
          vertical: compact ? 9 : 21,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 6,
              children: [
                Expanded(
                  child: Text(
                    _count(context, total),
                    style: TextStyle(
                      color: p.ink,
                      fontSize: compact ? 19 : 23,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (provider != null) ...[
                  Text(
                    t('AI 辅助', 'Use AI'),
                    style: TextStyle(color: p.ink, fontSize: 13),
                  ),
                  Semantics(
                    label: t('AI 辅助', 'Use AI'),
                    child: Switch(
                      key: const ValueKey('classifier-ai'),
                      materialTapTargetSize: compact
                          ? MaterialTapTargetSize.shrinkWrap
                          : null,
                      value: ai,
                      onChanged: (value) {
                        _refresh = false;
                        c.setUseAi(value);
                      },
                    ),
                  ),
                ] else if (c.aiAvailable)
                  TextButton.icon(
                    key: const ValueKey('classifier-connect'),
                    onPressed: widget.onSettings,
                    icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                    label: Text(t('连接 AI', 'Connect AI')),
                  ),
              ],
            ),
            if (ai && model.isNotEmpty)
              Text(
                model,
                style: TextStyle(
                  color: p.accentInk,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            SizedBox(height: compact ? 3 : 8),
            info,
            if (widget.paired && cached)
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(child: refresh),
                    start,
                  ],
                ),
              )
            else ...[
              if (cached) refresh,
              SizedBox(height: compact ? 8 : 18),
              start,
            ],
          ],
        ),
      ),
    );
    if (Motion.reduced(context)) return plan;
    return AnimatedSize(
      alignment: Alignment.topCenter,
      duration: Motion.normal,
      curve: Motion.easeOut,
      child: plan,
    );
  }
}

class _Status extends StatelessWidget {
  const _Status(this.c, this.onPlaylists);
  final MusicClassifier c;
  final VoidCallback onPlaylists;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final loading = c.stage == ClassificationStage.loading;
    final running = c.stage == ClassificationStage.running;
    final saving = c.stage == ClassificationStage.saving;
    final saved = c.stage == ClassificationStage.saved;
    final title = switch (c.stage) {
      ClassificationStage.loading => t('正在读取分类维度', 'Loading categories'),
      ClassificationStage.running => t(
        '正在按「${c.mode?.title ?? c.name}」分类',
        'Grouping by ${c.mode?.title ?? c.name}',
      ),
      ClassificationStage.saving => t('正在创建歌单', 'Creating playlists'),
      ClassificationStage.saved => t(
        '已创建 ${c.savedCount} 个本地歌单',
        'Created ${c.savedCount} local playlists',
      ),
      _ =>
        c.cancelled
            ? t('已停止分类', 'Classification stopped')
            : t('分类未完成', 'Classification interrupted'),
    };
    final progress = c.total > 0
        ? (c.processed / c.total).clamp(0.0, 1.0)
        : 0.0;
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                saved
                    ? Icons.library_add_check_rounded
                    : loading || running || saving
                    ? Icons.library_music_outlined
                    : Icons.info_outline_rounded,
                color: p.accentInk,
                size: 34,
              ),
              const SizedBox(height: 14),
              Semantics(
                liveRegion: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 20,
                    color: p.ink,
                  ),
                ),
              ),
              if (running) ...[
                const SizedBox(height: 8),
                Text(
                  '${c.processed} / ${c.total}',
                  style: TextStyle(
                    fontSize: 14,
                    color: p.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 14),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: progress),
                  curve: Motion.easeOut,
                  duration: Motion.duration(context, Motion.smooth),
                  builder: (context, value, _) => LinearProgressIndicator(
                    value: value,
                    minHeight: 5,
                    borderRadius: BorderRadius.circular(4),
                    color: p.accent,
                    backgroundColor: p.line,
                  ),
                ),
                const SizedBox(height: 18),
                TextButton(
                  key: const ValueKey('classifier-stop'),
                  onPressed: c.cancel,
                  child: Text(t('停止分类', 'Stop')),
                ),
              ] else if (loading || saving) ...[
                const SizedBox(height: 18),
                InlineBusyIndicator(label: title),
              ] else ...[
                if (!saved && c.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      c.error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: p.muted),
                    ),
                  ),
                const SizedBox(height: 22),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (saved || c.modes.isNotEmpty)
                      OutlinedButton(
                        key: const ValueKey('classifier-reset'),
                        style: actionButtonStyle,
                        onPressed: c.reset,
                        child: Text(t('重新选择', 'Start over')),
                      ),
                    FilledButton(
                      key: ValueKey(
                        saved ? 'classifier-playlists' : 'classifier-retry',
                      ),
                      style: actionButtonStyle,
                      onPressed: saved ? onPlaylists : c.retry,
                      child: Text(
                        saved ? t('查看歌单', 'View playlists') : t('重试', 'Retry'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The only local state is the open group. Its tracks, destination and
/// checked state always come from the host's current preview.
class _Preview extends StatefulWidget {
  const _Preview(this.c);
  final MusicClassifier c;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  String? _open;
  MusicClassifier get c => widget.c;

  @override
  void didUpdateWidget(_Preview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final groups = c.groups;
    if (!groups.containsKey(_open)) _open = groups.keys.firstOrNull;
  }

  @override
  void initState() {
    super.initState();
    final groups = c.groups;
    if (!groups.containsKey(null)) _open = groups.keys.firstOrNull;
  }

  Widget _check(String? label) {
    if (label == null) {
      return Tooltip(
        message: tr(
          context,
          '待确认歌曲不会自动加入歌单',
          'Review these songs before adding them',
        ),
        child: Icon(
          Icons.help_outline_rounded,
          size: 19,
          color: context.palette.muted,
        ),
      );
    }
    return Checkbox(
      key: ValueKey('classifier-include-$label'),
      value: c.selected.contains(label),
      semanticLabel: tr(
        context,
        '创建「AI · $label」歌单',
        'Create the playlist “AI · $label”',
      ),
      onChanged: (value) => c.setSelected(label, value == true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final groups = c.groups;
    // Open unassigned songs first. Keep their row visible even if the plugin
    // offers many categories and the sidebar must scroll.
    final order = <String?>[
      if (groups.containsKey(null)) null,
      ...groups.keys.nonNulls,
    ];
    final active = _open;
    final tracks = groups[active] ?? const <LibraryTrack>[];
    final chosen = c.selected
        .where((label) => groups[label]?.isNotEmpty == true)
        .length;
    final incomplete = !c.saveFailed && (c.cancelled || c.error != null);
    final count = groups[null]?.length ?? 0;
    final issue = c.error;
    final title = t('分类预览', 'Preview');
    String itemName(String? label) =>
        '${_groupName(context, label)} · ${groups[label]?.length ?? 0}';
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 600;
        final short = box.maxHeight < 390;
        final gap = short ? 6.0 : 14.0;
        final summary =
            issue ??
            (c.cancelled
                ? t(
                    '已停止，保留 ${c.processed} / ${c.total} 首',
                    'Stopped after ${c.processed} of ${c.total} songs',
                  )
                : count > 0
                ? t(
                    '$count 首待确认，归类后才会加入歌单。',
                    '$count songs need a group to be included.',
                  )
                : t(
                    '勾选要保存的组，可逐首调整分类。',
                    'Choose groups to save and adjust individual songs.',
                  ));
        final list = ListView.builder(
          key: ValueKey(('classifier-tracks', active)),
          primary: false,
          itemCount: tracks.length,
          itemBuilder: (context, i) => _Song(
            track: tracks[i],
            index: i,
            label: active,
            options: c.mode?.labels ?? const [],
            onChange: (label) {
              c.correct(tracks[i], label);
              if (!c.groups.containsKey(active) &&
                  c.groups.containsKey(label)) {
                setState(() => _open = label);
              }
            },
          ),
        );
        final groupList = ListView.builder(
          primary: false,
          itemCount: order.length,
          itemBuilder: (context, index) {
            final label = order[index];
            final focused = active == label;
            final name = _groupName(context, label);
            return AnimatedContainer(
              duration: Motion.duration(context, Motion.fast),
              curve: Motion.easeOut,
              margin: const EdgeInsets.only(bottom: 4),
              decoration: BoxDecoration(
                color: focused
                    ? p.accentSoft
                    : p.accentSoft.withValues(alpha: 0),
                borderRadius: actionButtonRadius,
              ),
              child: Row(
                children: [
                  SizedBox(width: 40, child: Center(child: _check(label))),
                  Expanded(
                    child: Semantics(
                      selected: focused,
                      child: TextButton(
                        key: ValueKey(
                          label == null
                              ? 'classifier-review'
                              : 'classifier-group-$label',
                        ),
                        onPressed: () => setState(() => _open = label),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.only(right: 12),
                          foregroundColor: focused ? p.accentInk : p.ink,
                        ),
                        child: Row(
                          spacing: 8,
                          children: [
                            Expanded(
                              child: Text(
                                name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              '${groups[label]?.length ?? 0}',
                              style: TextStyle(color: p.muted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Heading(
              title,
              leading: IconButton(
                key: const ValueKey('classifier-reset'),
                onPressed: c.reset,
                tooltip: t('重新选择', 'Start over'),
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
              ),
              trailing: incomplete
                  ? TextButton(
                      key: const ValueKey('classifier-retry'),
                      onPressed: c.retry,
                      child: Text(
                        c.cancelled ? t('继续分类', 'Resume') : t('重试', 'Retry'),
                      ),
                    )
                  : Text(
                      _count(context, c.processed),
                      style: TextStyle(color: p.muted),
                    ),
            ),
            Tooltip(
              message: summary,
              excludeFromSemantics: true,
              child: Semantics(
                liveRegion: issue != null,
                child: Text(
                  summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: issue == null ? p.muted : p.danger,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ),
            ),
            SizedBox(height: gap),
            if (compact) ...[
              Row(
                children: [
                  SizedBox(width: 40, child: Center(child: _check(active))),
                  Expanded(
                    child: _Picker<String?>(
                      key: const ValueKey('classifier-groups'),
                      label: t('预览分组', 'Preview group'),
                      value: active,
                      values: order,
                      name: itemName,
                      onPick: (label) => setState(() => _open = label),
                    ),
                  ),
                ],
              ),
              SizedBox(height: gap),
              Expanded(child: list),
            ] else
              Expanded(
                child: Row(
                  children: [
                    SizedBox(
                      width: (box.maxWidth * .26).clamp(185.0, 310.0),
                      child: groupList,
                    ),
                    VerticalDivider(width: 34, color: p.line),
                    Expanded(child: list),
                  ],
                ),
              ),
            Divider(height: 1, color: p.line),
            SizedBox(height: gap),
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('已选 $chosen 组', '$chosen selected'),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      color: p.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey('classifier-save'),
                  style: actionButtonStyle,
                  onPressed: chosen == 0 ? null : c.save,
                  icon: const Icon(Icons.playlist_add_rounded, size: 19),
                  label: Text(
                    c.saveFailed
                        ? t('重试保存', 'Retry save')
                        : t('创建歌单', 'Create playlists'),
                  ),
                ),
              ],
            ),
            SizedBox(height: short ? 2 : 8),
          ],
        );
      },
    );
  }
}

class _Song extends StatelessWidget {
  const _Song({
    required this.track,
    required this.index,
    required this.label,
    required this.options,
    required this.onChange,
  });
  final LibraryTrack track;
  final int index;
  final String? label;
  final List<String> options;
  final ValueChanged<String?> onChange;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final title = track.title.isEmpty
        ? tr(context, '未知歌曲', 'Unknown song')
        : track.title;
    final subtitle = [
      track.artist,
      track.album,
    ].where((s) => s.isNotEmpty).join(' · ');
    return LayoutBuilder(
      builder: (context, box) => Padding(
        padding: EdgeInsets.symmetric(
          vertical: MediaQuery.sizeOf(context).height < 530 ? 4 : 7,
        ),
        child: Row(
          spacing: 10,
          children: [
            if (box.maxWidth >= 365)
              SizedBox(
                width: 31,
                child: Text(
                  '${index + 1}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: p.subtle,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 3,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.muted),
                    ),
                ],
              ),
            ),
            SizedBox(
              width: (box.maxWidth * .32).clamp(94.0, 162.0),
              child: _Picker<String?>(
                key: ValueKey('classifier-correct-$index'),
                label: tr(context, '调整「$title」分类', 'Change group for $title'),
                value: label,
                values: [...options, null],
                name: (option) => _groupName(context, option),
                onPick: onChange,
                inline: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
