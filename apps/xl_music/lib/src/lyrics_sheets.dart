part of 'lyrics_page.dart';

Future<void> _showCandidatesDialog(
  BuildContext context,
  LyricsController controller,
) => showDialog<void>(
  context: context,
  builder: (_) => _CandidatesModal(controller: controller),
);

Future<void> _showSourcesDialog(
  BuildContext context,
  LyricsController controller,
) => showDialog<void>(
  context: context,
  builder: (_) => _SourcesModal(controller: controller),
);

/// Explicit consent dialog required before installing one or more lyric sources.
///
/// Clearly informs the user that XLMusic will connect directly to the selected
/// site(s) and send public song metadata (title, artist, album, duration), and
/// lists every allowed domain before calling [LyricsController.install].
Future<void> _confirmAndInstallSources(
  BuildContext context,
  LyricsController controller,
  List<LyricSource> targets,
) async {
  if (targets.isEmpty) return;
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 420 || screen.height < 420;
  final isAll = targets.length == LyricSource.values.length;

  final approved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 12 : 28,
          vertical: tight ? 12 : 24,
        ),
        titlePadding: EdgeInsets.fromLTRB(
          tight ? 16 : 24,
          tight ? 16 : 22,
          tight ? 16 : 24,
          tight ? 8 : 12,
        ),
        contentPadding: EdgeInsets.fromLTRB(
          tight ? 16 : 24,
          0,
          tight ? 16 : 24,
          tight ? 10 : 16,
        ),
        actionsPadding: EdgeInsets.fromLTRB(
          tight ? 12 : 20,
          0,
          tight ? 12 : 20,
          tight ? 12 : 16,
        ),
        title: Text(
          targets.length == 1
              ? tr(
                  context,
                  '安装「${targets.single.labelFor(context)}」歌词源？',
                  'Install “${targets.single.labelFor(context)}” as a lyrics source?',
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
                ),
          style: TextStyle(fontSize: tight ? 15.5 : 18),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 460,
            maxHeight: (screen.height * 0.54).clamp(110.0, 420.0),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(tight ? 10 : 12),
                  decoration: BoxDecoration(
                    color: p.accentWarm.withValues(alpha: p.isDark ? .13 : .08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: p.accentWarm.withValues(alpha: .30),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.public_rounded, size: 17, color: p.accentWarm),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr(
                            context,
                            '安装后，播放歌曲时会直连已启用的歌词源，按需发送歌名、歌手、录音时长或搜索词。音频文件和本地路径留在设备上。',
                            'Enabled sources receive song titles, artists, durations, or search terms when needed. Audio and file paths stay on this device.',
                          ),
                          style: TextStyle(
                            fontSize: tight ? 12 : 13,
                            color: p.ink,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: tight ? 10 : 14),
                Text(
                  targets.length == 1
                      ? tr(context, '允许访问的域名', 'Allowed domains')
                      : tr(
                          context,
                          '即将安装的歌词源及允许访问的域名',
                          'Lyrics sources and allowed domains',
                        ),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.muted,
                  ),
                ),
                const SizedBox(height: 8),
                for (final source in targets) ...[
                  _InstallDomainGroup(
                    source: source,
                    domains: controller.domains(source).toList()..sort(),
                    showTitle: targets.length > 1,
                    compact: tight,
                  ),
                  if (source != targets.last) const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              targets.length == 1
                  ? tr(context, '同意并安装', 'Agree and install')
                  : tr(context, '同意并安装全部', 'Agree and install all'),
            ),
          ),
        ],
      );
    },
  );

  if (approved == true) {
    await controller.install(targets);
  }
}

Future<void> _confirmUninstallSource(
  BuildContext context,
  LyricsController controller,
  LyricSource source,
) async {
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 420 || screen.height < 420;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 12 : 28,
          vertical: tight ? 12 : 24,
        ),
        title: Text(
          tr(
            context,
            '卸载「${source.labelFor(context)}」？',
            'Uninstall “${source.labelFor(context)}”?',
          ),
          style: TextStyle(fontSize: tight ? 15.5 : 18),
        ),
        content: Text(
          tr(
            context,
            '卸载后将不再连接「${source.labelFor(context)}」查询歌词，之后随时可以重新安装。',
            'XLMusic will stop requesting lyrics from “${source.labelFor(context)}”. You can reinstall it later.',
          ),
          style: TextStyle(fontSize: tight ? 12.5 : 13.5, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: p.onDanger,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr(context, '卸载', 'Uninstall')),
          ),
        ],
      );
    },
  );

  if (confirmed == true) {
    await controller.uninstall(source);
  }
}

class _InstallDomainGroup extends StatelessWidget {
  const _InstallDomainGroup({
    required this.source,
    required this.domains,
    required this.showTitle,
    required this.compact,
  });

  final LyricSource source;
  final List<String> domains;
  final bool showTitle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 8 : 10),
      decoration: BoxDecoration(
        color: p.panelMuted.withValues(alpha: p.isDark ? .65 : .80),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showTitle) ...[
            _LyricSourceBadge(source: source, compact: true),
            const SizedBox(height: 6),
          ],
          if (domains.isEmpty)
            Text(
              tr(context, '无额外域名', 'No additional domains'),
              style: TextStyle(fontSize: 11.5, color: p.subtle),
            )
          else
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final domain in domains)
                  _DomainChip(domain: domain, compact: compact),
              ],
            ),
        ],
      ),
    );
  }
}

/// Shared adaptive modal shell that fits comfortably from 290x275 to desktop.
class _LyricsModalShell extends StatelessWidget {
  const _LyricsModalShell({
    required this.maxWidth,
    required this.maxHeight,
    required this.child,
  });

  final double maxWidth;
  final double maxHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final screen = MediaQuery.sizeOf(context);
    final tightW = screen.width < 420;
    final tightH = screen.height < 420;
    final hInset = tightW ? 10.0 : 24.0;
    final vInset = tightH ? 10.0 : 24.0;

    return Dialog(
      backgroundColor: p.panel,
      surfaceTintColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(horizontal: hInset, vertical: vInset),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tightW ? 16 : 22),
        side: BorderSide(color: p.line),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.min(
            maxWidth,
            math.max(240.0, screen.width - hInset * 2),
          ),
          maxHeight: math.min(
            maxHeight,
            math.max(220.0, screen.height - vInset * 2),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(tightW ? 16 : 22),
          child: child,
        ),
      ),
    );
  }
}

/// Live-listening modal for viewing scored candidates, manual searching,
/// switching lyric source, and re-running automatic matching.
class _CandidatesModal extends StatefulWidget {
  const _CandidatesModal({required this.controller});

  final LyricsController controller;

  @override
  State<_CandidatesModal> createState() => _CandidatesModalState();
}

class _CandidatesModalState extends State<_CandidatesModal> {
  late final TextEditingController _queryController;
  LyricSource? _sourceFilter;
  String? _choosingKey;
  LyricLookup _preview = LyricLookup();
  final _queued = <LyricMatch>{};
  final _attempted = <LyricMatch>{};
  bool _previewing = false;
  LyricMatch? _inspecting;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(
      text: widget.controller.searchHint,
    );
    _track = widget.controller.deck.current;
    widget.controller.addListener(_syncTrack);
  }

  LibraryTrack? _track;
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
    final query = _queryController.text.trim();
    await widget.controller.search(query, source: _sourceFilter);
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
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.width < 460 || screen.height < 420;
    final ultraCompact = screen.width < 340 || screen.height < 320;

    return _LyricsModalShell(
      maxWidth: 640,
      maxHeight: 680,
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, controller.deck]),
        builder: (context, _) {
          final p = context.palette;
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

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Modal Header
              Padding(
                padding: EdgeInsets.fromLTRB(
                  ultraCompact ? 12 : 20,
                  ultraCompact ? 10 : 16,
                  ultraCompact ? 8 : 14,
                  ultraCompact ? 6 : 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            tr(context, '歌词匹配', 'Match lyrics'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: ultraCompact ? 15 : 17.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: p.ink,
                            ),
                          ),
                          if (track != null && !ultraCompact) ...[
                            const SizedBox(height: 2),
                            Text(
                              [
                                track.title,
                                if (track.artist.isNotEmpty) track.artist,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: tr(context, '关闭', 'Close'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close_rounded, size: 20, color: p.muted),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.line),
              // Manual Search & Source Filter Area
              Padding(
                padding: EdgeInsets.fromLTRB(
                  ultraCompact ? 10 : 18,
                  ultraCompact ? 8 : 12,
                  ultraCompact ? 10 : 18,
                  ultraCompact ? 6 : 10,
                ),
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
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _queryController,
                                enabled: enabledSources.isNotEmpty,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (_) {
                                  if (canSearch) {
                                    unawaited(_submitSearch());
                                  }
                                },
                                style: TextStyle(
                                  fontSize: ultraCompact ? 12.5 : 13.5,
                                  color: p.ink,
                                ),
                                decoration: InputDecoration(
                                  hintText: tr(
                                    context,
                                    '输入歌名、歌手搜索候选…',
                                    'Search by song or artist…',
                                  ),
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: ultraCompact ? 10 : 13,
                                    vertical: ultraCompact ? 8 : 10,
                                  ),
                                  prefixIcon: Icon(
                                    Icons.search_rounded,
                                    size: 18,
                                    color: p.subtle,
                                  ),
                                  prefixIconConstraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 34,
                                  ),
                                  suffixIcon: value.text.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: tr(context, '清空', 'Clear'),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: _queryController.clear,
                                          icon: Icon(
                                            Icons.close_rounded,
                                            size: 16,
                                            color: p.subtle,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TactilePress(
                              enabled: canSearch,
                              pressedScale: 0.95,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  minimumSize: Size(
                                    ultraCompact ? 54 : 68,
                                    ultraCompact ? 36 : 40,
                                  ),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: ultraCompact ? 10 : 16,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: canSearch
                                    ? () => unawaited(_submitSearch())
                                    : null,
                                child: Text(tr(context, '搜索', 'Search')),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    if (enabledSources.isNotEmpty) ...[
                      SizedBox(height: ultraCompact ? 6 : 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _SourceFilterChip(
                              label: tr(context, '全部已启用', 'All enabled'),
                              selected: _sourceFilter == null,
                              compact: ultraCompact,
                              onTap: () => _switchSource(null),
                            ),
                            for (final source in enabledSources) ...[
                              const SizedBox(width: 6),
                              _SourceFilterChip(
                                label: source.labelFor(context),
                                selected: _sourceFilter == source,
                                compact: ultraCompact,
                                onTap: () => _switchSource(source),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ] else ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: p.accentWarm.withValues(
                            alpha: p.isDark ? .13 : .08,
                          ),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: p.accentWarm.withValues(alpha: .30),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                tr(
                                  context,
                                  '当前没有已启用的歌词源，无法在线搜索。',
                                  'Enable a lyrics source to search online.',
                                ),
                                style: TextStyle(fontSize: 12, color: p.ink),
                              ),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 30),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                              onPressed: () =>
                                  _showSourcesDialog(context, controller),
                              child: Text(
                                tr(context, '管理歌词源', 'Manage lyrics sources'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (!ultraCompact) ...[
                      const SizedBox(height: 6),
                      Text(
                        tr(
                          context,
                          '搜索会保留当前歌词。选用后会记住这首歌的版本。',
                          'Searching keeps the current lyrics. Your selection will be saved for this song.',
                        ),
                        style: TextStyle(fontSize: 11.5, color: p.subtle),
                      ),
                    ],
                  ],
                ),
              ),
              // Status & Failure Banners
              if (controller.message.trim().isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    ultraCompact ? 10 : 18,
                    6,
                    ultraCompact ? 10 : 18,
                    2,
                  ),
                  child: _InlineStatusNotice(
                    text: controller.message,
                    isWarning: controller.failures.isNotEmpty,
                  ),
                ),
              if (controller.failures.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    ultraCompact ? 10 : 18,
                    6,
                    ultraCompact ? 10 : 18,
                    2,
                  ),
                  child: _LyricFailuresBanner(
                    failures: controller.failures,
                    compact: compact,
                  ),
                ),
              // Candidate List
              Expanded(
                child: candidates.isEmpty && controller.busy
                    ? Padding(
                        padding: EdgeInsets.fromLTRB(
                          ultraCompact ? 10 : 18,
                          8,
                          ultraCompact ? 10 : 18,
                          0,
                        ),
                        child: _MatchSweep(
                          paintKey: const ValueKey('candidate-placeholder'),
                          label: tr(
                            context,
                            '正在搜索候选歌词',
                            'Searching for lyrics',
                          ),
                          painter: (context, phase) =>
                              _CandidatePlaceholderPainter(
                                phase,
                                context.palette,
                                compact,
                                ultraCompact,
                              ),
                        ),
                      )
                    : candidates.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.all(ultraCompact ? 12 : 22),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (selected != null) ...[
                                _CurrentSelectedSummary(
                                  match: selected,
                                  timingLabel: controller.timingLabel(selected),
                                  cached: controller.cached,
                                  manual: controller.manual,
                                  compact: compact,
                                ),
                                const SizedBox(height: 14),
                              ],
                              Icon(
                                Icons.search_rounded,
                                size: ultraCompact ? 22 : 28,
                                color: p.subtle,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                selected != null && controller.cached
                                    ? tr(
                                        context,
                                        '当前使用本地缓存歌词',
                                        'Using cached lyrics',
                                      )
                                    : tr(context, '暂无候选结果', 'No matches'),
                                style: TextStyle(
                                  fontSize: ultraCompact ? 13 : 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                enabledSources.isEmpty
                                    ? tr(
                                        context,
                                        '请先安装并启用至少一个歌词源',
                                        'Install and enable a lyrics source first',
                                      )
                                    : tr(
                                        context,
                                        '切换歌词源会自动搜索，也可以输入关键词查找',
                                        'Choose another source or enter search terms.',
                                      ),
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, color: p.subtle),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                        padding: EdgeInsets.fromLTRB(
                          ultraCompact ? 10 : 18,
                          8,
                          ultraCompact ? 10 : 18,
                          ultraCompact ? 10 : 18,
                        ),
                        itemCount: candidates.length,
                        separatorBuilder: (_, _) =>
                            SizedBox(height: ultraCompact ? 6 : 8),
                        itemBuilder: (context, index) {
                          final match = candidates[index];
                          final c = match.candidate;
                          final isSelected =
                              selected != null &&
                              selected.candidate.source == c.source &&
                              selected.candidate.id == c.id;
                          final itemKey = '${c.source.name}:${c.id}';
                          _previewTiming(match);
                          return _CandidateCard(
                            match: match,
                            timingLabel:
                                controller.timingLabel(match) ??
                                (_attempted.contains(match)
                                    ? tr(context, '未识别格式', 'Unknown format')
                                    : tr(context, '检测格式', 'Detected format')),
                            isSelected: isSelected,
                            isManual: isSelected && controller.manual,
                            choosing: _choosingKey == itemKey,
                            disabled: _choosingKey != null,
                            compact: compact,
                            onChoose: () => unawaited(_chooseCandidate(match)),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Silhouettes follow the actual title, credits, tags and action, rather
/// than moving the header or blanking the result pane between providers.
class _CandidatePlaceholderPainter extends CustomPainter {
  _CandidatePlaceholderPainter(
    this.phase,
    this.colors,
    this.compact,
    this.small,
  ) : super(repaint: phase);

  final Animation<double> phase;
  final MusicPalette colors;
  final bool compact, small;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final h = compact ? 85.0 : 96.0;
    final pad = compact ? 10.0 : 13.0;
    final w = size.width - 2 * pad;
    final unit = math.max(0.0, w - 60);
    final card = Paint()..color = colors.panelMuted.withValues(alpha: .45);
    final gray = colors.ink.withValues(alpha: colors.isDark ? .12 : .075);
    final light = Color.lerp(
      colors.ink,
      colors.accent,
      .65,
    )!.withValues(alpha: colors.isDark ? .28 : .18);
    final band = size.width * .66;
    final x =
        (size.width + band) * Curves.easeInOut.transform(phase.value) - band;
    final paint = Paint()
      ..shader = LinearGradient(
        colors: [gray, light, gray],
        begin: Alignment.topLeft,
        end: const Alignment(1, -.7),
      ).createShader(Rect.fromLTWH(x, 0, band, size.height));
    void block(double left, double top, double width, double height) {
      if (width > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(pad + left, top, width, height),
            const Radius.circular(6),
          ),
          paint,
        );
      }
    }

    final pitch = h + (small ? 6 : 8);
    for (var i = 0; i * pitch < size.height; i++) {
      final y = i * pitch;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, y, size.width, h),
          const Radius.circular(14),
        ),
        card,
      );
      block(0, y + h * .17, unit * const [.44, .32, .61, .38][i % 4], 12);
      block(0, y + h * .42, unit * (i.isEven ? .29 : .39), 8);
      for (var j = 0; j < 3; j++) {
        final tag = math.min(60.0, unit / 3);
        block(j * tag, y + h * .66, tag - 6, 15);
      }
      if (w > 85) block(w - 46, y + h * .17, 46, 27);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CandidatePlaceholderPainter old) =>
      phase != old.phase ||
      colors != old.colors ||
      compact != old.compact ||
      small != old.small;
}

class _SourceFilterChip extends StatelessWidget {
  const _SourceFilterChip({
    required this.label,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          minimumSize: Size(0, compact ? 30 : 34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11),
          backgroundColor: selected ? p.accentSoft : p.panelMuted,
          foregroundColor: selected ? p.accentInk : p.muted,
          textStyle: TextStyle(
            fontSize: compact ? 11.5 : 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

class _CandidateCard extends StatefulWidget {
  const _CandidateCard({
    required this.match,
    required this.timingLabel,
    required this.isSelected,
    required this.isManual,
    required this.choosing,
    required this.disabled,
    required this.compact,
    required this.onChoose,
  });

  final LyricMatch match;
  final String? timingLabel;
  final bool isSelected;
  final bool isManual;
  final bool choosing;
  final bool disabled;
  final bool compact;
  final VoidCallback onChoose;

  @override
  State<_CandidateCard> createState() => _CandidateCardState();
}

class _CandidateCardState extends State<_CandidateCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final match = widget.match;
    final c = match.candidate;
    final metaParts = [
      if (c.artist.trim().isNotEmpty) c.artist.trim(),
      if (c.album.trim().isNotEmpty) c.album.trim(),
      if (c.durationMs > 0) clockText(Duration(milliseconds: c.durationMs)),
    ];

    return TactilePress(
      enabled: !widget.disabled,
      onTap: widget.onChoose,
      pressedScale: 0.985,
      onHoverChanged: (v) => setState(() => _hovered = v),
      child: Container(
        padding: EdgeInsets.all(widget.compact ? 10 : 13),
        decoration: BoxDecoration(
          color: _hovered && !widget.disabled
              ? p.panelHover.withValues(alpha: p.isDark ? .65 : .72)
              : p.panelMuted.withValues(alpha: p.isDark ? .48 : .60),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: widget.isSelected
                ? p.accent.withValues(alpha: p.isDark ? .55 : .42)
                : _hovered
                ? p.lineStrong
                : p.line,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: widget.compact ? 13 : 14,
                            fontWeight: FontWeight.w700,
                            color: p.ink,
                          ),
                        ),
                      ),
                      if (widget.isSelected) ...[
                        const SizedBox(width: 6),
                        _MiniTag(
                          label: widget.isManual
                              ? tr(context, '当前 · 手动', 'Selected manually')
                              : tr(context, '当前使用', 'Current'),
                          color: p.accentInk,
                          background: p.accent.withValues(
                            alpha: p.isDark ? .22 : .14,
                          ),
                          compact: true,
                        ),
                      ],
                    ],
                  ),
                  if (metaParts.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: widget.compact ? 11.5 : 12.5,
                        color: p.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _LyricSourceBadge(source: c.source, compact: true),
                      _LyricScoreBadge(
                        score: match.score,
                        eligible: match.eligible,
                        reason: match.reason,
                        compact: true,
                      ),
                      if (widget.timingLabel != null)
                        _CandidateTimingBadge(
                          label: widget.timingLabel!,
                          compact: true,
                        ),
                    ],
                  ),
                  if (match.reason.trim().isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      match.reason,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.subtle,
                        height: 1.4,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Align(
              alignment: Alignment.centerRight,
              child: widget.choosing
                  ? const Padding(
                      padding: EdgeInsets.all(6),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : widget.isSelected
                  ? Icon(Icons.check_circle_rounded, size: 20, color: p.accent)
                  : OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(0, widget.compact ? 30 : 34),
                        padding: EdgeInsets.symmetric(
                          horizontal: widget.compact ? 10 : 12,
                        ),
                        textStyle: TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: widget.compact ? 11.5 : 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: widget.disabled ? null : widget.onChoose,
                      child: Text(tr(context, '选用', 'Use')),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Live-listening modal for independently installing, enabling/disabling, and
/// uninstalling the 6 lyric source plugins.
class _SourcesModal extends StatefulWidget {
  const _SourcesModal({required this.controller});

  final LyricsController controller;

  @override
  State<_SourcesModal> createState() => _SourcesModalState();
}

class _SourcesModalState extends State<_SourcesModal> {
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
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.width < 460 || screen.height < 420;
    final ultraCompact = screen.width < 340 || screen.height < 320;

    return _LyricsModalShell(
      maxWidth: 620,
      maxHeight: 680,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final p = context.palette;
          final allSources = LyricSource.values;
          final installedCount = allSources.where(controller.installed).length;
          final enabledCount = allSources.where(controller.enabled).length;
          final missing = [
            for (final s in allSources)
              if (!controller.installed(s)) s,
          ];

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Padding(
                padding: EdgeInsets.fromLTRB(
                  ultraCompact ? 12 : 20,
                  ultraCompact ? 10 : 16,
                  ultraCompact ? 8 : 14,
                  ultraCompact ? 6 : 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            tr(context, '歌词源', 'Lyrics sources'),
                            style: TextStyle(
                              fontSize: ultraCompact ? 15.5 : 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.35,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            tr(
                              context,
                              '已安装 $installedCount / ${allSources.length} · 已启用 $enabledCount',
                              'Installed $installedCount / ${allSources.length} · $enabledCount enabled',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: p.muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (missing.isNotEmpty) ...[
                      TactilePress(
                        enabled: !_configuring,
                        pressedScale: 0.95,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: Size(0, ultraCompact ? 32 : 36),
                            padding: EdgeInsets.symmetric(
                              horizontal: ultraCompact ? 10 : 13,
                            ),
                            textStyle: TextStyle(
                              fontFamily: 'PingFang SC',
                              fontFamilyFallback: musicFontFallback,
                              fontSize: ultraCompact ? 11.5 : 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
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
                            ultraCompact
                                ? tr(context, '装全部', 'Install all')
                                : missing.length == allSources.length
                                ? tr(context, '一键安装全部', 'Install all')
                                : tr(
                                    context,
                                    '安装其余 ${missing.length} 个',
                                    'Install ${missing.length} more',
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    IconButton(
                      tooltip: tr(context, '关闭', 'Close'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close_rounded, size: 20, color: p.muted),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.line),
              if (_configuring || controller.busy)
                const LinearProgressIndicator(minHeight: 2.5),
              if (!ultraCompact)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 2),
                  child: Text(
                    tr(
                      context,
                      '所有歌词源初始均未安装，可按需独立安装、启停或卸载。安装后会直连对应允许域名并发送歌曲元数据。',
                      'Choose which sources to install. Enabled sources receive track metadata at the listed domains.',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      color: p.muted,
                      height: 1.45,
                    ),
                  ),
                ),
              if (controller.message.trim().isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    ultraCompact ? 10 : 18,
                    8,
                    ultraCompact ? 10 : 18,
                    2,
                  ),
                  child: _InlineStatusNotice(
                    text: controller.message,
                    isWarning: controller.failures.isNotEmpty,
                  ),
                ),
              Expanded(
                child: ListView.separated(
                  padding: EdgeInsets.fromLTRB(
                    ultraCompact ? 10 : 18,
                    ultraCompact ? 8 : 12,
                    ultraCompact ? 10 : 18,
                    ultraCompact ? 10 : 18,
                  ),
                  itemCount: allSources.length,
                  separatorBuilder: (_, _) =>
                      SizedBox(height: ultraCompact ? 8 : 10),
                  itemBuilder: (context, index) {
                    final source = allSources[index];
                    return _LyricSourceCard(
                      source: source,
                      installed: controller.installed(source),
                      enabled: controller.enabled(source),
                      domains: controller.domains(source).toList()..sort(),
                      failure: controller.failures[source],
                      busy: _configuring,
                      compact: compact,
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
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CurrentSelectedSummary extends StatelessWidget {
  const _CurrentSelectedSummary({
    required this.match,
    required this.timingLabel,
    required this.cached,
    required this.manual,
    required this.compact,
  });

  final LyricMatch match;
  final String? timingLabel;
  final bool cached;
  final bool manual;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = match.candidate;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 10 : 13),
      decoration: BoxDecoration(
        color: p.accentSoft.withValues(alpha: p.isDark ? .45 : .60),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: p.accent.withValues(alpha: .32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(context, '当前使用 · ${c.title}', 'Current · ${c.title}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 12.5 : 13.5,
              fontWeight: FontWeight.w700,
              color: p.ink,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              _LyricSourceBadge(source: c.source, compact: true),
              _LyricScoreBadge(
                score: match.score,
                eligible: match.eligible,
                reason: match.reason,
                compact: true,
              ),
              if (timingLabel != null)
                _CandidateTimingBadge(label: timingLabel!, compact: true),
              if (manual)
                _MiniTag(
                  label: tr(context, '手动选择', 'Manual'),
                  color: p.accentSecondary,
                  background: p.accentSecondary.withValues(
                    alpha: p.isDark ? .16 : .10,
                  ),
                  compact: true,
                ),
              if (cached)
                _MiniTag(
                  label: tr(context, '本地缓存', 'Cached'),
                  color: p.muted,
                  background: p.panel,
                  compact: true,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LyricSourceCard extends StatelessWidget {
  const _LyricSourceCard({
    required this.source,
    required this.installed,
    required this.enabled,
    required this.domains,
    required this.failure,
    required this.busy,
    required this.compact,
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
  final bool compact;
  final VoidCallback onInstall;
  final ValueChanged<bool> onToggle;
  final VoidCallback onUninstall;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final active = installed && enabled;
    final statusLabel = !installed
        ? tr(context, '未安装', 'Not installed')
        : enabled
        ? tr(context, '已启用', 'Enabled')
        : tr(context, '已停用', 'Disabled');
    final statusColor = active
        ? p.accentInk
        : installed
        ? p.muted
        : p.subtle;
    final statusBg = active ? p.accentSoft : p.panel;

    return AnimatedContainer(
      duration: Motion.duration(context, Motion.fast),
      padding: EdgeInsets.all(compact ? 11 : 15),
      decoration: BoxDecoration(
        color: p.panelMuted.withValues(alpha: p.isDark ? .52 : .65),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: active
              ? p.accent.withValues(alpha: p.isDark ? .34 : .26)
              : p.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AnimatedContainer(
                duration: Motion.duration(context, Motion.normal),
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? p.accent
                      : installed
                      ? p.subtle
                      : Colors.transparent,
                  border: installed
                      ? null
                      : Border.all(color: p.subtle, width: 1.4),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        source.labelFor(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 13.5 : 15,
                          fontWeight: FontWeight.w700,
                          color: p.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: active
                              ? p.accent.withValues(alpha: .22)
                              : p.line,
                        ),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!installed)
                TactilePress(
                  enabled: !busy,
                  pressedScale: 0.95,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(0, compact ? 30 : 34),
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 11 : 14,
                      ),
                      textStyle: TextStyle(
                        fontFamily: 'PingFang SC',
                        fontFamilyFallback: musicFontFallback,
                        fontSize: compact ? 12 : 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: busy ? null : onInstall,
                    child: Text(tr(context, '安装', 'Install')),
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Transform.scale(
                      scale: compact ? 0.84 : 0.92,
                      child: Switch(
                        value: enabled,
                        onChanged: busy ? null : onToggle,
                      ),
                    ),
                    Tooltip(
                      message: tr(
                        context,
                        '卸载「${source.labelFor(context)}」',
                        'Uninstall “${source.labelFor(context)}”',
                      ),
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: busy ? null : onUninstall,
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: busy ? p.subtle : p.muted,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (domains.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final domain in domains)
                  _DomainChip(domain: domain, compact: compact),
              ],
            ),
          ],
          if (failure != null && failure!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: p.danger.withValues(alpha: p.isDark ? .14 : .08),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.danger.withValues(alpha: .28)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline_rounded, size: 14, color: p.danger),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      failure!,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.ink,
                        height: 1.38,
                      ),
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

class _LyricSourceBadge extends StatelessWidget {
  const _LyricSourceBadge({required this.source, this.compact = false});

  final LyricSource source;
  final bool compact;

  Color _tone(MusicPalette p) {
    final tones = [
      p.accent,
      p.accentSecondary,
      p.accentWarm,
      p.isDark ? const Color(0xffafa4f8) : const Color(0xff6759cf),
      p.isDark ? const Color(0xffef97b6) : const Color(0xffc7537d),
      p.isDark ? const Color(0xff70e6d2) : const Color(0xff138c9e),
    ];
    return tones[source.index % tones.length];
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tone = _tone(p);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: p.isDark ? .17 : .11),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tone.withValues(alpha: p.isDark ? .34 : .25)),
      ),
      child: Text(
        source.labelFor(context),
        style: TextStyle(
          fontSize: compact ? 11 : 12,
          fontWeight: FontWeight.w600,
          color: p.isDark ? tone : Color.lerp(tone, p.ink, .22)!,
        ),
      ),
    );
  }
}

/// Match score and verification are independent signals.
class _LyricScoreBadge extends StatelessWidget {
  const _LyricScoreBadge({
    required this.score,
    required this.eligible,
    required this.reason,
    this.compact = false,
  });

  final int score;
  final bool eligible;
  final String reason;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final high = score >= 88;
    final tone = high ? p.accent : p.accentWarm;
    final textTone = high
        ? p.accentInk
        : (p.isDark ? p.accentWarm : Color.lerp(p.accentWarm, p.ink, .18)!);
    return Tooltip(
      message: reason,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 7 : 9,
          vertical: compact ? 2.5 : 4,
        ),
        decoration: BoxDecoration(
          color: high
              ? p.accentSoft
              : p.accentWarm.withValues(alpha: p.isDark ? .16 : .11),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: tone.withValues(alpha: p.isDark ? .34 : .26),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              eligible ? Icons.verified_outlined : Icons.help_outline_rounded,
              size: compact ? 12 : 13.5,
              color: textTone,
            ),
            const SizedBox(width: 4),
            Text(
              tr(
                context,
                '$score 分 · ${high ? '高匹配' : '低匹配'}',
                '$score · ${high ? "Strong match" : "Weak match"}',
              ),
              style: TextStyle(
                fontSize: compact ? 11 : 12,
                fontWeight: FontWeight.w600,
                color: textTone,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Displays a probed candidate's verified timing type (`逐词`, `逐行`, `纯文本`,
/// `纯音乐`) or the current detection state.
class _CandidateTimingBadge extends StatelessWidget {
  const _CandidateTimingBadge({required this.label, this.compact = false});

  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (IconData icon, Color fg, Color bg, Color border) = switch (label) {
      '逐词' => (
        Icons.auto_awesome_rounded,
        p.accentInk,
        p.accent.withValues(alpha: p.isDark ? .20 : .12),
        p.accent.withValues(alpha: p.isDark ? .44 : .32),
      ),
      '纯文本' => (
        Icons.subject_rounded,
        p.isDark ? p.accentWarm : Color.lerp(p.accentWarm, p.ink, .18)!,
        p.accentWarm.withValues(alpha: p.isDark ? .16 : .10),
        p.accentWarm.withValues(alpha: p.isDark ? .34 : .25),
      ),
      '纯音乐' => (
        Icons.piano_rounded,
        p.isDark
            ? p.accentSecondary
            : Color.lerp(p.accentSecondary, p.ink, .16)!,
        p.accentSecondary.withValues(alpha: p.isDark ? .16 : .10),
        p.accentSecondary.withValues(alpha: p.isDark ? .34 : .25),
      ),
      _ => (Icons.notes_rounded, p.muted, p.panel, p.line),
    };

    return Semantics(
      label: tr(context, '时间轴类型：$label', 'Timing: $label'),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 6.5 : 8.5,
          vertical: compact ? 2.5 : 4,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: compact ? 11.5 : 13, color: fg),
            SizedBox(width: compact ? 3.5 : 4),
            Text(
              label,
              style: TextStyle(
                fontSize: compact ? 11 : 12,
                fontWeight: label == tr(context, '逐词', 'Word by word')
                    ? FontWeight.w700
                    : FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({
    required this.label,
    required this.color,
    required this.background,
    this.compact = false,
  });

  final String label;
  final Color color;
  final Color background;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6.5 : 8,
        vertical: compact ? 2.5 : 3.5,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: p.line),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: compact ? 10.5 : 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _DomainChip extends StatelessWidget {
  const _DomainChip({required this.domain, this.compact = false});

  final String domain;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 8.5,
        vertical: compact ? 2.5 : 3.5,
      ),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: p.line),
      ),
      child: Text(
        domain,
        style: TextStyle(
          fontSize: compact ? 10.5 : 11.5,
          color: p.muted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _LyricFailuresBanner extends StatelessWidget {
  const _LyricFailuresBanner({required this.failures, this.compact = false});

  final Map<LyricSource, String> failures;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final entries = failures.entries.toList();
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 9 : 11),
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: p.isDark ? .12 : .07),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.danger.withValues(alpha: .28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline_rounded, size: 14.5, color: p.danger),
              const SizedBox(width: 6),
              Text(
                tr(
                  context,
                  '歌词源请求异常（${entries.length}）',
                  'Lyrics requests failed (${entries.length})',
                ),
                style: TextStyle(
                  fontSize: compact ? 11.5 : 12,
                  fontWeight: FontWeight.w700,
                  color: p.danger,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '${entry.key.labelFor(context)} · ${entry.value}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 11 : 12,
                  color: p.ink,
                  height: 1.38,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
