import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import '../app_language.dart';
import '../design.dart';
import '../lyric_readings.dart';
import '../lyric_source_names.dart';
import '../lyrics_controller.dart';
import 'neon.dart';

/// Render only the lookup engine's status text. Keep track names, lyrics and
/// artist credits in the language used by their source.
String _lyricNotice(BuildContext context, String text) {
  if (languageOf(context) != AppLanguage.english) return text;
  final gap = RegExp(r'^(.+)，时长差 ([0-9.]+) 秒$').firstMatch(text);
  if (gap != null) {
    final evidence = gap[1] == '曲目 ID 已交叉核验'
        ? 'Verified track ID'
        : 'Title, artist and version match';
    return '$evidence · ${gap[2]} s difference';
  }
  return switch (text) {
    '歌名不一致' => 'Different title',
    '录音版本不同' => 'Different recording',
    '缺少主唱信息' => 'Missing artist credits',
    '主唱不一致' => 'Different main artist',
    '合作歌手不同' => 'Different featured artists',
    '缺少录音时长' => 'Duration unavailable',
    '时长差异过大' => 'Duration mismatch',
    '匹配证据不足' => 'Not enough information to verify this recording',
    '多个录音得分接近，可核对版本' => 'Similar scores. Check the version before choosing.',
    '与首选录音信息不同' => 'Does not match the leading recording',
    '歌词内标注了其他录音版本，请手动核对' =>
      'The lyrics list another version. Check the recording.',
    '无法读取本地歌词源设置' => 'Could not read lyric source settings.',
    '无法保存歌词源设置，请检查本机存储空间' =>
      'Could not save source settings. Check available storage.',
    '未能加载歌词，请稍后重试' => 'Could not load lyrics. Please try again.',
    '缺少可搜索的歌名，请手动搜索' => 'The title is missing. Search for lyrics manually.',
    '暂未找到歌词，可尝试其他关键词' => 'No lyrics found. Try another search.',
    '部分歌词源不可用，可重试或手动搜索' =>
      'Some sources are unavailable. Retry or search manually.',
    '候选歌词暂不可用，可重试或手动搜索' => 'No usable lyrics yet. Retry or search manually.',
    '未能核对歌名、歌手或版本，请手动选择歌词' =>
      'Check the title, artist and recording, then choose a version.',
    '请输入歌名或歌手，避免使用文件路径和网址' =>
      'Enter a song or artist name without paths or URLs.',
    '没有找到匹配的歌词' => 'No matching lyrics found.',
    '该候选暂无可用歌词，请选择其他版本' =>
      'This recording has no usable lyrics. Choose another version.',
    '已选用歌词，时间轴可能与当前录音不一致' => 'The timing may differ from this recording.',
    '已载入歌词，本机缓存写入失败' => 'Lyrics loaded but could not be cached.',
    '请求超时' => 'Request timed out',
    '响应格式异常' => 'Unexpected response',
    '暂时无法连接' => 'Temporarily unavailable',
    _ => text,
  };
}

/// Opens the standalone mobile Lyric Sources management bottom sheet.
///
/// Can be invoked directly from anywhere (Player, Settings, Plugin Hub).
Future<void> showMobileLyricSources(
  BuildContext context,
  LyricsController controller,
) => showNeonSheet<void>(
  context,
  maxHeightFraction: 0.90,
  builder: (_) => _MobileLyricSourcesSheet(controller: controller),
);

/// Opens the mobile Lyric Candidates & Manual Search bottom sheet.
Future<void> showMobileLyricCandidates(
  BuildContext context,
  LyricsController controller,
) => showNeonSheet<void>(
  context,
  maxHeightFraction: 0.92,
  builder: (_) => _MobileLyricCandidatesSheet(controller: controller),
);

/// Opens the mobile Lyric Display, Reading Mode, Language & Offset sheet.
Future<void> showMobileLyricSettings(
  BuildContext context,
  LyricsController controller,
) => showNeonSheet<void>(
  context,
  maxHeightFraction: 0.86,
  builder: (_) => _MobileLyricSettingsSheet(controller: controller),
);

/// Explicit privacy consent sheet required before installing any lyric source.
///
/// Clearly discloses that XLMusic connects directly to each selected site,
/// sends only public track metadata (title, artist, duration, or search terms),
/// keeps audio files and local paths strictly on device, and lists all domains.
Future<void> _confirmAndInstallSources(
  BuildContext context,
  LyricsController controller,
  List<LyricSource> targets,
) async {
  if (targets.isEmpty) return;
  final isAll = targets.length == LyricSource.values.length;
  final title = targets.length == 1
      ? tr(
          context,
          '安装「${targets.single.labelFor(context)}」歌词源？',
          'Install “${targets.single.labelFor(context)}”?',
        )
      : isAll
      ? tr(
          context,
          '一键安装全部 ${targets.length} 个歌词源？',
          'Install all ${targets.length} lyrics sources?',
        )
      : tr(
          context,
          '安装 ${targets.length} 个歌词源？',
          'Install ${targets.length} lyrics sources?',
        );

  final approved = await showNeonConfirmSheet(
    context,
    title: title,
    icon: Icons.public_rounded,
    cancelLabel: tr(context, '取消', 'Cancel'),
    confirmLabel: targets.length == 1
        ? tr(context, '同意并安装', 'Agree & install')
        : tr(context, '同意并安装全部', 'Agree & install all'),
    body: Builder(
      builder: (ctx) {
        final t = ctx.neon;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: t.warningSoft,
                borderRadius: BorderRadius.circular(NeonRadius.md),
                border: Border.all(color: t.warning.withValues(alpha: .32)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 9,
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 18,
                    color: t.warning,
                  ),
                  Expanded(
                    child: Text(
                      tr(
                        ctx,
                        '安装后，播放歌曲时会直连已启用的歌词源，按需发送歌名、歌手、录音时长或搜索词。音频文件和本地路径留在设备上。',
                        'Enabled sources receive song titles, artists, durations, or search terms when needed. Audio files and local paths stay on this device.',
                      ),
                      style: NeonTypography.bodySmall(ctx.neon)
                          .copyWith(color: t.ink, height: 1.48),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              targets.length == 1
                  ? tr(ctx, '允许访问的域名', 'Allowed domains')
                  : tr(
                      ctx,
                      '即将安装的歌词源及允许访问的域名',
                      'Lyrics sources and allowed domains',
                    ),
              style: NeonTypography.labelSmall(t),
            ),
            const SizedBox(height: 8),
            for (final source in targets) ...[
              _MobileDomainGroup(
                source: source,
                domains: controller.domains(source).toList()..sort(),
                showTitle: targets.length > 1,
              ),
              if (source != targets.last) const SizedBox(height: 8),
            ],
          ],
        );
      },
    ),
  );

  if (approved) {
    await controller.install(targets);
  }
}

Future<void> _confirmUninstallSource(
  BuildContext context,
  LyricsController controller,
  LyricSource source,
) async {
  final confirmed = await showNeonConfirmSheet(
    context,
    title: tr(
      context,
      '卸载「${source.labelFor(context)}」？',
      'Uninstall “${source.labelFor(context)}”?',
    ),
    message: tr(
      context,
      '停止从「${source.labelFor(context)}」获取歌词并清理其缓存。',
      'Stops fetching lyrics from “${source.labelFor(context)}” and clears its cache.',
    ),
    icon: Icons.delete_outline_rounded,
    destructive: true,
    cancelLabel: tr(context, '取消', 'Cancel'),
    confirmLabel: tr(context, '卸载', 'Uninstall'),
  );
  if (confirmed) {
    await controller.uninstall(source);
  }
}

class _MobileDomainGroup extends StatelessWidget {
  const _MobileDomainGroup({
    required this.source,
    required this.domains,
    required this.showTitle,
  });

  final LyricSource source;
  final List<String> domains;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.surfaceMuted,
        borderRadius: BorderRadius.circular(NeonRadius.md),
        border: Border.all(color: t.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showTitle) ...[
            _SourceBadge(source: source),
            const SizedBox(height: 6),
          ],
          if (domains.isEmpty)
            Text(
              tr(context, '无额外域名', 'No additional domains'),
              style: NeonTypography.bodySmall(t).copyWith(color: t.subtle),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final domain in domains) _DomainTag(domain: domain),
              ],
            ),
        ],
      ),
    );
  }
}

class _MobileLyricSourcesSheet extends StatefulWidget {
  const _MobileLyricSourcesSheet({required this.controller});

  final LyricsController controller;

  @override
  State<_MobileLyricSourcesSheet> createState() =>
      _MobileLyricSourcesSheetState();
}

class _MobileLyricSourcesSheetState extends State<_MobileLyricSourcesSheet> {
  bool _configuring = false;

  Future<void> _runConfig(Future<void> Function() action) async {
    if (_configuring) return;
    setState(() => _configuring = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _configuring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final pad = context.neonMetrics.pagePadding;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final t = context.neon;
        final allSources = LyricSource.values;
        final installedSources = controller.installedSources.toList();
        final enabledCount = allSources.where(controller.enabled).length;
        final missing = [
          for (final s in allSources)
            if (!controller.installed(s)) s,
        ];

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: tr(context, '歌词源', 'Lyrics sources'),
              subtitle: tr(
                context,
                '已启用 $enabledCount / ${allSources.length}',
                '$enabledCount / ${allSources.length} enabled',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  if (missing.isNotEmpty)
                    FilledButton.icon(
                      key: const ValueKey('mobile-install-all-sources'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        textStyle: NeonTypography.labelSmall(
                          t,
                        ).copyWith(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      onPressed: _configuring
                          ? null
                          : () => unawaited(
                              _runConfig(
                                () => _confirmAndInstallSources(
                                  context,
                                  controller,
                                  missing,
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.download_rounded, size: 15),
                      label: Text(
                        missing.length == allSources.length
                            ? tr(context, '全装', 'Install all')
                            : tr(
                                context,
                                '装其余 ${missing.length} 个',
                                'Install ${missing.length}',
                              ),
                      ),
                    ),
                  IconButton(
                    tooltip: tr(context, '关闭', 'Close'),
                    constraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 38,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: t.muted),
                  ),
                ],
              ),
            ),
            if (controller.busy)
              NeonMotion.reduced(context)
                  ? SizedBox(height: 2, child: ColoredBox(color: t.accent))
                  : const LinearProgressIndicator(minHeight: 2.5),
            Flexible(
              child: ListView(
                padding: EdgeInsets.fromLTRB(pad, 10, pad, 18),
                children: [
                  if (installedSources.length > 1) ...[
                    _PreferredSourceSelector(
                      installed: installedSources,
                      selected: controller.preferredSource,
                      busy: _configuring,
                      onSelect: (source) => unawaited(
                        _runConfig(
                          () => guard(
                            context,
                            () => controller.setPreferredSource(source),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (controller.message.trim().isNotEmpty) ...[
                    _NoticeBox(
                      text: _lyricNotice(context, controller.message),
                      warning: controller.failures.isNotEmpty,
                    ),
                    const SizedBox(height: 10),
                  ],
                  for (final source in allSources) ...[
                    _MobileSourceCard(
                      source: source,
                      installed: controller.installed(source),
                      enabled: controller.enabled(source),
                      domains: controller.domains(source).toList()..sort(),
                      failure: controller.failures[source],
                      busy: _configuring,
                      onInstall: () => unawaited(
                        _runConfig(
                          () => _confirmAndInstallSources(context, controller, [
                            source,
                          ]),
                        ),
                      ),
                      onToggle: (value) => unawaited(
                        _runConfig(() => controller.setEnabled(source, value)),
                      ),
                      onUninstall: () => unawaited(
                        _runConfig(
                          () => _confirmUninstallSource(
                            context,
                            controller,
                            source,
                          ),
                        ),
                      ),
                    ),
                    if (source != allSources.last) const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PreferredSourceSelector extends StatelessWidget {
  const _PreferredSourceSelector({
    required this.installed,
    required this.selected,
    required this.busy,
    required this.onSelect,
  });

  final List<LyricSource> installed;
  final LyricSource? selected;
  final bool busy;
  final ValueChanged<LyricSource?> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(color: t.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(context, '优先歌词源', 'Preferred lyric source'),
            style: NeonTypography.labelSmall(t).copyWith(color: t.muted),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 6,
              children: [
                _FilterPill(
                  label: tr(context, '自动匹配', 'Automatic'),
                  selected: selected == null,
                  onTap: busy ? null : () => onSelect(null),
                ),
                for (final source in installed)
                  _FilterPill(
                    label: source.labelFor(context),
                    selected: selected == source,
                    onTap: busy ? null : () => onSelect(source),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileSourceCard extends StatelessWidget {
  const _MobileSourceCard({
    required this.source,
    required this.installed,
    required this.enabled,
    required this.domains,
    required this.failure,
    required this.busy,
    required this.onInstall,
    required this.onToggle,
    required this.onUninstall,
  });

  final LyricSource source;
  final bool installed;
  final bool enabled;
  final List<String> domains;
  final String? failure;
  final bool busy;
  final VoidCallback onInstall;
  final ValueChanged<bool> onToggle;
  final VoidCallback onUninstall;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final active = installed && enabled;

    return AnimatedContainer(
      duration: NeonMotion.resolve(context, NeonMotion.quick),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(
          color: active ? t.activeBorder : t.hairline,
          width: 0.85,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 10,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? t.accent
                      : installed
                      ? t.subtle
                      : Colors.transparent,
                  border: installed
                      ? null
                      : Border.all(color: t.subtle, width: 1.4),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.labelFor(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodyLarge(t),
                    ),
                    if (domains.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        domains.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.labelSmall(t).copyWith(
                          color: t.subtle,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (!installed)
                OutlinedButton(
                  key: ValueKey('mobile-install-source-${source.name}'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  onPressed: busy ? null : onInstall,
                  child: Text(tr(context, '安装', 'Install')),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      key: ValueKey('mobile-toggle-source-${source.name}'),
                      value: enabled,
                      onChanged: busy ? null : onToggle,
                    ),
                    IconButton(
                      key: ValueKey('mobile-uninstall-source-${source.name}'),
                      tooltip: tr(
                        context,
                        '卸载「${source.labelFor(context)}」',
                        'Uninstall “${source.labelFor(context)}”',
                      ),
                      onPressed: busy ? null : onUninstall,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                        color: busy ? t.subtle : t.muted,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (failure != null && failure!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: t.dangerSoft,
                borderRadius: BorderRadius.circular(NeonRadius.sm),
                border: Border.all(color: t.danger.withValues(alpha: .28)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Icon(Icons.error_outline_rounded, size: 15, color: t.danger),
                  Expanded(
                    child: Text(
                      _lyricNotice(context, failure!),
                      style: NeonTypography.bodySmall(t).copyWith(color: t.ink),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MobileLyricCandidatesSheet extends StatefulWidget {
  const _MobileLyricCandidatesSheet({required this.controller});

  final LyricsController controller;

  @override
  State<_MobileLyricCandidatesSheet> createState() =>
      _MobileLyricCandidatesSheetState();
}

class _MobileLyricCandidatesSheetState
    extends State<_MobileLyricCandidatesSheet> {
  late final TextEditingController _queryController;
  LyricSource? _sourceFilter;
  String? _choosingKey;
  LyricLookup _preview = LyricLookup();
  final _queued = <LyricMatch>{};
  final _attempted = <LyricMatch>{};
  bool _previewing = false;
  LyricMatch? _inspecting;
  LibraryTrack? _track;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(
      text: widget.controller.searchHint,
    );
    _track = widget.controller.deck.current;
    widget.controller.addListener(_syncTrack);
  }

  void _syncTrack() {
    final next = widget.controller.deck.current;
    if (next == _track) return;
    _track = next;
    _sourceFilter = null;
    _resetPreviews();
    _queryController.text = widget.controller.searchHint;
  }

  void _resetPreviews() {
    _preview.close();
    _preview = LyricLookup();
    _queued.clear();
    _attempted.clear();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncTrack);
    _preview.close();
    _queryController.dispose();
    super.dispose();
  }

  void _previewTiming(LyricMatch match) {
    if (_inspecting == match ||
        _attempted.contains(match) ||
        widget.controller.timingLabel(match) != null) {
      return;
    }
    _queued.add(match);
    if (_previewing) return;
    _previewing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        while (mounted && _queued.isNotEmpty) {
          final next = _inspecting = _queued.first;
          _queued.remove(next);
          final preview = _preview;
          await widget.controller.inspectTiming(next, preview);
          _inspecting = null;
          if (mounted && identical(preview, _preview)) {
            setState(() => _attempted.add(next));
          }
        }
      } finally {
        _previewing = false;
      }
    });
  }

  void _switchSource(LyricSource? source) {
    if (_sourceFilter == source || _choosingKey != null) return;
    setState(() => _sourceFilter = source);
    unawaited(_submitSearch());
  }

  Future<void> _submitSearch() async {
    _resetPreviews();
    await widget.controller.search(
      _queryController.text.trim(),
      source: _sourceFilter,
    );
  }

  Future<void> _rematch() async {
    _resetPreviews();
    setState(() => _sourceFilter = null);
    await widget.controller.rematch();
  }

  Future<void> _chooseCandidate(LyricMatch match) async {
    final key = '${match.candidate.source.name}:${match.candidate.id}';
    setState(() => _choosingKey = key);
    try {
      await widget.controller.choose(match);
      if (!mounted) return;
      final selected = widget.controller.selected;
      final applied =
          selected != null &&
          selected.candidate.source == match.candidate.source &&
          selected.candidate.id == match.candidate.id &&
          (widget.controller.lines.isNotEmpty ||
              widget.controller.instrumental);
      if (applied) {
        NeonHaptics.trigger(NeonHapticKind.light);
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted && _choosingKey == key) {
        setState(() => _choosingKey = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final pad = context.neonMetrics.pagePadding;

    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.deck]),
      builder: (context, _) {
        final t = context.neon;
        final track = controller.deck.current;
        final enabledSources = [
          for (final s in LyricSource.values)
            if (controller.enabled(s)) s,
        ];
        if (_sourceFilter != null && !controller.enabled(_sourceFilter!)) {
          _sourceFilter = null;
        }
        final candidates = controller.candidates;
        final selected = controller.selected;

        // Search input + source chips
        final filters = Padding(
          padding: EdgeInsets.fromLTRB(pad, 12, pad, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _queryController,
                builder: (_, value, _) {
                  final canSearch =
                      enabledSources.isNotEmpty && _choosingKey == null;
                  return Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('mobile-lyric-search-field'),
                          controller: _queryController,
                          enabled: enabledSources.isNotEmpty,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) {
                            if (canSearch) unawaited(_submitSearch());
                          },
                          style: NeonTypography.bodyMedium(t),
                          decoration: InputDecoration(
                            hintText: tr(context, '歌名或歌手', 'Song or artist'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              size: 19,
                              color: t.subtle,
                            ),
                            suffixIcon: value.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: tr(context, '清空', 'Clear'),
                                    onPressed: _queryController.clear,
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 17,
                                      color: t.subtle,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      FilledButton(
                        key: const ValueKey('mobile-lyric-search-submit'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(64, 46),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                        ),
                        onPressed: canSearch
                            ? () => unawaited(_submitSearch())
                            : null,
                        child: Text(tr(context, '搜索', 'Search')),
                      ),
                    ],
                  );
                },
              ),
              if (enabledSources.isNotEmpty) ...[
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 6,
                    children: [
                      _FilterPill(
                        label: tr(context, '全部', 'All'),
                        selected: _sourceFilter == null,
                        onTap: () => _switchSource(null),
                      ),
                      for (final source in enabledSources)
                        _FilterPill(
                          label: source.labelFor(context),
                          selected: _sourceFilter == source,
                          onTap: () => _switchSource(source),
                        ),
                    ],
                  ),
                ),
              ] else ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: t.warningSoft,
                    borderRadius: BorderRadius.circular(NeonRadius.md),
                    border: Border.all(color: t.warning.withValues(alpha: .32)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(context, '未启用歌词源', 'No lyrics sources enabled'),
                          style: NeonTypography.bodySmall(t)
                              .copyWith(color: t.ink),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            showMobileLyricSources(context, controller),
                        child: Text(tr(context, '去管理', 'Manage')),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );

        final metrics = context.neonMetrics;
        final compact =
            metrics.height < 560 ||
            MediaQuery.textScalerOf(context).scale(16) > 21;
        return Column(
          mainAxisSize: MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: tr(context, '歌词匹配', 'Match lyrics'),
              subtitle: track == null
                  ? null
                  : [
                      track.title,
                      if (track.artist.isNotEmpty) track.artist,
                    ].join(' · '),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (enabledSources.isNotEmpty && track != null)
                    context.neonMetrics.isCompact
                        ? IconButton(
                            key: const ValueKey('mobile-lyric-rematch'),
                            tooltip: tr(
                              context,
                              '重新自动匹配',
                              'Rematch automatically',
                            ),
                            onPressed: controller.busy || _choosingKey != null
                                ? null
                                : () => unawaited(_rematch()),
                            icon: Icon(
                              Icons.auto_fix_high_rounded,
                              size: 20,
                              color: t.accentInk,
                            ),
                          )
                        : TextButton.icon(
                            key: const ValueKey('mobile-lyric-rematch'),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            onPressed: controller.busy || _choosingKey != null
                                ? null
                                : () => unawaited(_rematch()),
                            icon: const Icon(
                              Icons.auto_fix_high_rounded,
                              size: 16,
                            ),
                            label: Text(tr(context, '自动重配', 'Rematch')),
                          ),
                  IconButton(
                    tooltip: tr(context, '关闭', 'Close'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: t.muted),
                  ),
                ],
              ),
            ),

            if (!compact) filters,
            Expanded(
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (compact) SliverToBoxAdapter(child: filters),
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (controller.busy && candidates.isNotEmpty)
                          NeonMotion.reduced(context)
                              ? SizedBox(
                                  height: 2,
                                  child: ColoredBox(color: t.accent),
                                )
                              : const LinearProgressIndicator(minHeight: 2),
                        if (controller.message.trim().isNotEmpty)
                          Padding(
                            padding: EdgeInsets.fromLTRB(pad, 4, pad, 4),
                            child: _NoticeBox(
                              text: _lyricNotice(context, controller.message),
                              warning: controller.failures.isNotEmpty,
                            ),
                          ),
                        if (controller.failures.isNotEmpty)
                          Padding(
                            padding: EdgeInsets.fromLTRB(pad, 4, pad, 4),
                            child: _FailuresBox(failures: controller.failures),
                          ),
                      ],
                    ),
                  ),
                  if (candidates.isEmpty)
                    SliverToBoxAdapter(
                      child: controller.busy
                          ? Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: pad,
                                vertical: 28,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (NeonMotion.reduced(context))
                                    Icon(
                                      Icons.search_rounded,
                                      size: 26,
                                      color: t.accentInk,
                                    )
                                  else
                                    CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: t.accent,
                                    ),
                                  const SizedBox(height: 12),
                                  Text(
                                    tr(
                                      context,
                                      '正在搜索候选歌词…',
                                      'Searching for lyrics…',
                                    ),
                                    style: NeonTypography.bodySmall(t),
                                  ),
                                ],
                              ),
                            )
                          : Padding(
                              padding: EdgeInsets.fromLTRB(pad, 14, pad, 24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (selected != null) ...[
                                    _CurrentSelectionBanner(
                                      match: selected,
                                      timingLabel: controller.timingLabel(
                                        selected,
                                      ),
                                      cached: controller.cached,
                                      manual: controller.manual,
                                    ),
                                    const SizedBox(height: 16),
                                  ],
                                  Icon(
                                    Icons.search_rounded,
                                    size: 28,
                                    color: t.subtle,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    selected != null && controller.cached
                                        ? tr(context, '使用本地缓存', 'Cached lyrics')
                                        : tr(context, '暂无结果', 'No matches'),
                                    style: NeonTypography.bodyLarge(t)
                                        .copyWith(color: t.muted),
                                  ),
                                ],
                              ),
                            ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(pad, 8, pad, 18),
                      sliver: SliverList.separated(
                        itemCount: candidates.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final match = candidates[index];
                          final c = match.candidate;
                          final isSelected =
                              selected != null &&
                              selected.candidate.source == c.source &&
                              selected.candidate.id == c.id;
                          final itemKey = '${c.source.name}:${c.id}';
                          _previewTiming(match);
                          return _MobileCandidateCard(
                            match: match,
                            timingLabel:
                                controller.timingLabel(match) ??
                                (_attempted.contains(match)
                                    ? tr(context, '未识别格式', 'Unknown format')
                                    : tr(context, '检测格式…', 'Checking…')),
                            isSelected: isSelected,
                            isManual: isSelected && controller.manual,
                            choosing: _choosingKey == itemKey,
                            disabled: _choosingKey != null,
                            onChoose: () => unawaited(_chooseCandidate(match)),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MobileCandidateCard extends StatelessWidget {
  const _MobileCandidateCard({
    required this.match,
    required this.timingLabel,
    required this.isSelected,
    required this.isManual,
    required this.choosing,
    required this.disabled,
    required this.onChoose,
  });

  final LyricMatch match;
  final String timingLabel;
  final bool isSelected;
  final bool isManual;
  final bool choosing;
  final bool disabled;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final c = match.candidate;
    final meta = [
      if (c.artist.trim().isNotEmpty) c.artist.trim(),
      if (c.album.trim().isNotEmpty) c.album.trim(),
      if (c.durationMs > 0) clockText(Duration(milliseconds: c.durationMs)),
    ];
    final timingText = _localizedTiming(context, timingLabel);
    final infoLine = [
      c.source.labelFor(context),
      if (timingText.isNotEmpty) timingText,
      tr(context, '${match.score}分', '${match.score}'),
      if (isSelected && isManual) tr(context, '手动', 'Pinned'),
    ].join(' · ');

    return NeonPress(
      enabled: !disabled,
      pressedScale: 0.985,
      haptic: NeonHapticKind.selection,
      borderRadius: NeonRadius.card,
      onTap: onChoose,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        decoration: BoxDecoration(
          color: isSelected ? t.activeRowFill : t.surface,
          borderRadius: NeonRadius.card,
          border: Border.all(
            color: isSelected ? t.activeBorder : t.hairline,
            width: isSelected ? 1.0 : 0.8,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: 10,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.bodyLarge(t)
                        .copyWith(color: isSelected ? t.accentInk : t.ink),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      meta.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodySmall(t)
                          .copyWith(fontFeatures: NeonTypography.tabular),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    spacing: 6,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _sourceTone(t, c.source),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          infoLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NeonTypography.labelSmall(t).copyWith(
                            color: timingLabel == '逐词' ? t.accentInk : t.subtle,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            fontFeatures: NeonTypography.tabular,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!match.eligible && match.reason.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      _lyricNotice(context, match.reason),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.labelSmall(t).copyWith(
                        color: t.warning,
                        fontWeight: FontWeight.w500,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (choosing)
              Padding(
                padding: const EdgeInsets.all(8),
                child: SizedBox.square(
                  dimension: 18,
                  child: NeonMotion.reduced(context)
                      ? Icon(Icons.sync_rounded, size: 18, color: t.accentInk)
                      : CircularProgressIndicator(
                          strokeWidth: 2,
                          color: t.accent,
                        ),
                ),
              )
            else if (isSelected)
              Icon(Icons.check_circle_rounded, size: 22, color: t.accent)
            else
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: disabled ? null : onChoose,
                child: Text(tr(context, '选用', 'Use')),
              ),
          ],
        ),
      ),
    );
  }
}

class _MobileLyricSettingsSheet extends StatefulWidget {
  const _MobileLyricSettingsSheet({required this.controller});

  final LyricsController controller;

  @override
  State<_MobileLyricSettingsSheet> createState() =>
      _MobileLyricSettingsSheetState();
}

class _MobileLyricSettingsSheetState extends State<_MobileLyricSettingsSheet> {
  double? _draftOffset;

  void _commitOffset(int ms) {
    setState(() => _draftOffset = null);
    NeonHaptics.trigger(NeonHapticKind.selection);
    unawaited(guard(context, () => widget.controller.setOffset(ms)));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final pad = context.neonMetrics.pagePadding;
    const limit = LyricsController.maxOffsetMs;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final t = context.neon;
        final display = c.display;
        final offset = _draftOffset ?? c.offsetMs.toDouble();
        final offsetTitle = offset == 0
            ? '0.0s'
            : '${offset > 0 ? '+' : '-'}${(offset.abs() / 1000).toStringAsFixed(1)}s';

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: tr(context, '歌词设置', 'Lyrics settings'),
              trailing: IconButton(
                tooltip: tr(context, '关闭', 'Close'),
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: t.muted),
              ),
            ),
            Flexible(
              child: ListView(
                padding: EdgeInsets.fromLTRB(pad, 12, pad, 20),
                children: [
                  // 1. Offset control card
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: t.surface,
                      borderRadius: NeonRadius.card,
                      border: Border.all(color: t.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.timer_outlined,
                              size: 18,
                              color: t.accentInk,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr(context, '时间偏移', 'Timing offset'),
                                style: NeonTypography.bodyLarge(t),
                              ),
                            ),
                            Text(
                              offsetTitle,
                              key: const ValueKey('mobile-offset-readout'),
                              style: NeonTypography.labelSmall(t).copyWith(
                                color: t.accentInk,
                                fontFeatures: NeonTypography.tabular,
                              ),
                            ),
                            const SizedBox(width: 6),
                            TextButton(
                              key: const ValueKey('mobile-offset-reset'),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 30),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              onPressed: offset == 0
                                  ? null
                                  : () => _commitOffset(0),
                              child: Text(tr(context, '重置', 'Reset')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Slider(
                          key: const ValueKey('mobile-lyric-offset-slider'),
                          min: -limit.toDouble(),
                          max: limit.toDouble(),
                          divisions: limit ~/ 50,
                          value: offset.clamp(
                            -limit.toDouble(),
                            limit.toDouble(),
                          ),
                          label: offsetTitle,
                          semanticFormatterCallback: (_) => offsetTitle,
                          onChanged: (v) => setState(() => _draftOffset = v),
                          onChangeEnd: (v) => _commitOffset(v.round()),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          spacing: 6,
                          children: [
                            for (final delta in const [-500, -100, 100, 500])
                              Expanded(
                                child: OutlinedButton(
                                  key: ValueKey('mobile-offset-step-$delta'),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 38),
                                    padding: EdgeInsets.zero,
                                    textStyle: NeonTypography.labelSmall(t)
                                        .copyWith(
                                          fontFeatures: NeonTypography.tabular,
                                        ),
                                  ),
                                  onPressed: () =>
                                      _commitOffset(offset.round() + delta),
                                  child: Text(
                                    '${delta > 0 ? '+' : ''}${(delta / 1000).toStringAsFixed(1)}s',
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // 2. Display switches card
                  Container(
                    decoration: BoxDecoration(
                      color: t.surface,
                      borderRadius: NeonRadius.card,
                      border: Border.all(color: t.hairline),
                    ),
                    child: Column(
                      children: [
                        _SettingSwitchRow(
                          key: const ValueKey('mobile-setting-words'),
                          icon: Icons.auto_awesome_rounded,
                          title: tr(context, '逐词高亮', 'Word sync'),
                          value: display.words,
                          onChanged: (v) =>
                              guard(context, () => c.setDisplay(words: v)),
                        ),
                        Divider(height: 1, indent: 48, color: t.hairline),
                        _SettingSwitchRow(
                          key: const ValueKey('mobile-setting-translation'),
                          icon: Icons.translate_rounded,
                          title: tr(context, '双语译文', 'Translation'),
                          value: display.translation,
                          onChanged: (v) => guard(
                            context,
                            () => c.setDisplay(translation: v),
                          ),
                        ),
                        if (display.translation)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr(context, '语言', 'Language'),
                                  style: NeonTypography.labelSmall(t)
                                      .copyWith(color: t.subtle),
                                ),
                                const SizedBox(height: 6),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    spacing: 6,
                                    children: [
                                      for (final lang in LyricLanguage.values)
                                        _FilterPill(
                                          label: lang == LyricLanguage.automatic
                                              ? tr(context, '自动', 'Auto')
                                              : lang.label,
                                          selected: display.language == lang,
                                          onTap: () => unawaited(
                                            guard(
                                              context,
                                              () =>
                                                  c.setDisplay(language: lang),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Divider(height: 1, indent: 48, color: t.hairline),
                        _SettingSwitchRow(
                          key: const ValueKey('mobile-setting-romanization'),
                          icon: Icons.record_voice_over_outlined,
                          title: tr(context, '读音注音', 'Readings'),
                          value: display.romanization,
                          onChanged: (v) => guard(
                            context,
                            () => c.setDisplay(romanization: v),
                          ),
                        ),
                        if (display.romanization)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr(context, '中文注音', 'Chinese'),
                                  style: NeonTypography.labelSmall(t)
                                      .copyWith(color: t.subtle),
                                ),
                                const SizedBox(height: 6),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    spacing: 6,
                                    children: [
                                      for (final mode in ReadingMode.values)
                                        _FilterPill(
                                          label: switch (mode) {
                                            ReadingMode.automatic => tr(
                                              context,
                                              '自动识别',
                                              'Automatic',
                                            ),
                                            ReadingMode.jyutping => tr(
                                              context,
                                              '粤拼',
                                              'Jyutping',
                                            ),
                                            ReadingMode.pinyin => tr(
                                              context,
                                              '普通话拼音',
                                              'Pinyin',
                                            ),
                                            ReadingMode.sourceOnly => tr(
                                              context,
                                              '仅来源',
                                              'Source only',
                                            ),
                                          },
                                          selected: c.readingMode == mode,
                                          onTap: () => unawaited(
                                            guard(
                                              context,
                                              () => c.setDisplay(
                                                readingMode: mode,
                                              ),
                                            ),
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
                  ),
                  const SizedBox(height: 12),
                  // 3. Quick jumps to Match & Sources
                  Row(
                    spacing: 10,
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(context).pop();
                            unawaited(showMobileLyricCandidates(context, c));
                          },
                          icon: const Icon(
                            Icons.find_in_page_outlined,
                            size: 18,
                          ),
                          label: Text(tr(context, '歌词匹配', 'Match lyrics')),
                        ),
                      ),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(context).pop();
                            unawaited(showMobileLyricSources(context, c));
                          },
                          icon: const Icon(Icons.tune_rounded, size: 18),
                          label: Text(tr(context, '歌词源', 'Sources')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        spacing: 12,
        children: [
          Icon(icon, size: 19, color: t.muted),
          Expanded(
            child: Text(
              title,
              style: NeonTypography.bodyLarge(t).copyWith(fontSize: 14.5),
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return NeonPress(
      enabled: onTap != null,
      pressedScale: 0.94,
      haptic: NeonHapticKind.selection,
      borderRadius: BorderRadius.circular(NeonRadius.pill),
      selected: selected,
      semanticsLabel: label,
      onTap: onTap,
      child: AnimatedContainer(
        duration: NeonMotion.resolve(context, NeonMotion.quick),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? t.accentSoft : t.surfaceMuted,
          borderRadius: BorderRadius.circular(NeonRadius.pill),
          border: Border.all(
            color: selected ? t.accent.withValues(alpha: .40) : t.hairline,
          ),
        ),
        child: Text(
          label,
          style: NeonTypography.labelSmall(t).copyWith(
            color: selected ? t.accentInk : t.muted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _CurrentSelectionBanner extends StatelessWidget {
  const _CurrentSelectionBanner({
    required this.match,
    required this.timingLabel,
    required this.cached,
    required this.manual,
  });

  final LyricMatch match;
  final String? timingLabel;
  final bool cached;
  final bool manual;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final c = match.candidate;
    final summary = [
      c.source.labelFor(context),
      if (timingLabel != null) _localizedTiming(context, timingLabel!),
      if (manual) tr(context, '手动', 'Pinned'),
      if (cached) tr(context, '缓存', 'Cached'),
    ].join(' · ');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: t.activeRowFill,
        borderRadius: NeonRadius.card,
        border: Border.all(color: t.activeBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(context, '当前 · ${c.title}', 'Current · ${c.title}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: NeonTypography.bodyLarge(t),
          ),
          const SizedBox(height: 3),
          Text(
            summary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: NeonTypography.bodySmall(t)
                .copyWith(color: t.accentInk, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

Color _sourceTone(NeonTokens t, LyricSource source) {
  final tones = [
    t.accent,
    t.accentSecondary,
    t.warning,
    t.isDark ? const Color(0xffafa4f8) : const Color(0xff6759cf),
    t.isDark ? const Color(0xffef97b6) : const Color(0xffc7537d),
    t.isDark ? const Color(0xff70e6d2) : const Color(0xff138c9e),
  ];
  return tones[source.index % tones.length];
}

String _localizedTiming(BuildContext context, String label) => switch (label) {
  '逐词' => tr(context, '逐词', 'Word-by-word'),
  '逐行' => tr(context, '逐行', 'Line-synced'),
  '纯文本' => tr(context, '纯文本', 'Plain text'),
  '纯音乐' => tr(context, '纯音乐', 'Instrumental'),
  _ => label,
};

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.source});

  final LyricSource source;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final tone = _sourceTone(t, source);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: t.isDark ? .17 : .11),
        borderRadius: BorderRadius.circular(NeonRadius.xs),
        border: Border.all(color: tone.withValues(alpha: t.isDark ? .34 : .25)),
      ),
      child: Text(
        source.labelFor(context),
        style: NeonTypography.labelSmall(t).copyWith(
          color: t.isDark ? tone : Color.lerp(tone, t.ink, .22)!,
          fontSize: 11,
        ),
      ),
    );
  }
}

class _DomainTag extends StatelessWidget {
  const _DomainTag({required this.domain});

  final String domain;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: t.surfaceMuted,
        borderRadius: BorderRadius.circular(NeonRadius.xs),
        border: Border.all(color: t.hairline),
      ),
      child: Text(
        domain,
        style: NeonTypography.labelSmall(t).copyWith(
          color: t.muted,
          fontSize: 11,
          fontFeatures: NeonTypography.tabular,
        ),
      ),
    );
  }
}

class _NoticeBox extends StatelessWidget {
  const _NoticeBox({required this.text, this.warning = false});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final tone = warning ? t.warning : t.accent;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: warning ? t.warningSoft : t.accentSoft,
        borderRadius: BorderRadius.circular(NeonRadius.sm),
        border: Border.all(color: tone.withValues(alpha: .28)),
      ),
      child: Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: NeonTypography.bodySmall(t).copyWith(color: t.ink),
      ),
    );
  }
}

class _FailuresBox extends StatelessWidget {
  const _FailuresBox({required this.failures});

  final Map<LyricSource, String> failures;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final entries = failures.entries.toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.dangerSoft,
        borderRadius: BorderRadius.circular(NeonRadius.sm),
        border: Border.all(color: t.danger.withValues(alpha: .28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            spacing: 6,
            children: [
              Icon(Icons.error_outline_rounded, size: 15, color: t.danger),
              Text(
                tr(
                  context,
                  '歌词源请求异常（${entries.length}）',
                  'Lyrics requests failed (${entries.length})',
                ),
                style: NeonTypography.labelSmall(t)
                    .copyWith(color: t.danger, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '${entry.key.labelFor(context)} · ${_lyricNotice(context, entry.value)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.bodySmall(t).copyWith(color: t.ink),
              ),
            ),
        ],
      ),
    );
  }
}
