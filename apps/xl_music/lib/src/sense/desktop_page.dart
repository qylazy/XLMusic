part of 'page.dart';

class _DesktopSensePageState extends _SensePageState {
  SenseTarget? _promptedTarget;
  bool _importing = false;

  Future<void> _add(bool folder) async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await widget.addMusic!(folder);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Widget _emptyLibrary() => Column(
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              'XL Sense',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
          ),
          _DesktopMemoryEntryButton(
            active: c.learning || c.journal.entries.isNotEmpty,
            narrow: true,
            onPressed: () => _memoryHub(context, c),
          ),
        ],
      ),
      Expanded(
        child: Center(
          child: SingleChildScrollView(
            child: LocalEmpty(
              title: t('先把喜欢的歌加到曲库', 'Add music to get started'),
              detail: t(
                '添加后就能选歌、找相似的歌，不用登录。',
                'Get picks and find similar tracks without signing in.',
              ),
              action: _importing
                  ? Text(t('正在添加歌曲…', 'Adding music…'))
                  : Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: () => _add(true),
                          icon: const Icon(
                            Icons.create_new_folder_outlined,
                            size: 18,
                          ),
                          label: Text(t('添加文件夹', 'Add folder')),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _add(false),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(t('添加歌曲', 'Add songs')),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    ],
  );

  void _checkDailyConsent() {
    if (!c.ready || !c.needsDailyConsent || !c.learning || !c.budget.enabled) {
      return;
    }
    final target = senseTarget(c.ai!);
    if (_promptedTarget == target) return;
    _promptedTarget = target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          c.localOnly == true ||
          !c.needsDailyConsent ||
          !c.learning ||
          !c.budget.enabled ||
          senseTarget(c.ai!) != target ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      _authorizeDaily(context, c, upgrade: true);
    });
  }

  static const _wideComposerBreakpoint = 760.0;
  static const _tableBreakpoint = 680.0;
  static const _durationBreakpoint = 820.0;
  static const _albumBreakpoint = 1040.0;

  @override
  Widget buildLayout(BuildContext context) {
    final p = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        if (c.ready &&
            widget.addMusic != null &&
            c.store.audio != null &&
            c.store.allTracks.isEmpty &&
            !c.connected &&
            c.store.bookmarks.isEmpty &&
            c.results.isEmpty &&
            !c.busy) {
          return _emptyLibrary();
        }
        final localAvailable =
            c.store.audio != null && c.store.allTracks.isNotEmpty;
        final defaultLocal = !c.connected && c.daily.recipient.isEmpty;
        if (localAvailable && (c.localOnly ?? defaultLocal)) {
          return LocalMixPanel(
            store: c.store,
            embedded: true,
            memory: () => _memoryHub(context, c),
            otherSource: c.connected
                ? t('含平台音乐', 'Include streaming')
                : c.hasModel && c.budget.enabled
                ? t('AI 选歌', 'AI mixes')
                : t('更多推荐', 'More mixes'),
            onExit: () => setState(() => c.localOnly = false),
          );
        }
        _checkDailyConsent();
        _startOnce();
        final narrow = box.maxWidth < 540;
        final wideComposer = box.maxWidth >= _wideComposerBreakpoint;
        _short = box.maxHeight < 590;
        final ready = c.ready && !c.busy;
        final hasMemory =
            c.journal.portrait.isNotEmpty ||
            c.journal.entries.isNotEmpty ||
            c.learning;
        final working = c.busy && c.activity != null;
        final selected = working ? <SenseResult>[] : c.results;
        final retrySearch =
            c.connected &&
            _search &&
            c.activity?.canRetry == true &&
            c.previewRun?.terms.isEmpty == true;
        final intent = c.intent;
        final style =
            intent.tags.contains('嘻哈') &&
                c.activity?.request.contains('旋律说唱') == true
            ? '旋律说唱'
            : '';
        final searchIntent = style.isNotEmpty
            ? intent.copyWith(queries: [style])
            : intent;
        final canSearch =
            searchIntent.tags.isNotEmpty ||
            searchIntent.artist.isNotEmpty ||
            searchIntent.keyword.isNotEmpty ||
            searchIntent.referenceArtist.isNotEmpty;
        final quickModes = <(SenseMode, IconData, String)>[
          if (c.learning &&
              c.memory.events.any(
                (e) =>
                    e.weight > 0 &&
                    (e.reason == 'listen' || e.reason == 'completed'),
              ))
            (SenseMode.resume, Icons.history_rounded, t('最近常听', 'Recent')),
          (SenseMode.discover, Icons.explore_outlined, t('发现新歌', 'Discover')),
          if (c.deck.current != null)
            (SenseMode.similar, Icons.waves_rounded, t('相似歌曲', 'Similar')),
        ];
        final spec = _DesktopTableSpec.of(
          width: box.maxWidth,
          results: selected,
          showReason: c.savedName == null,
        );

        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: _short ? 0 : 6),
                  Row(
                    spacing: 6,
                    children: [
                      Expanded(
                        child: Text(
                          'XL Sense',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: narrow ? 20 : 24,
                            letterSpacing: -1.0,
                            fontWeight: FontWeight.w700,
                            color: p.ink,
                          ),
                        ),
                      ),
                      if (working) ...[
                        Tooltip(
                          message: t('取消生成', 'Cancel'),
                          child: OutlinedButton.icon(
                            onPressed: c.cancel,
                            icon: const Icon(Icons.stop_rounded, size: 16),
                            label: Text(t('停止', 'Stop')),
                          ),
                        ),
                      ] else ...[
                        if (c.book.mixes.isNotEmpty ||
                            c.book.recipes.isNotEmpty)
                          IconButton(
                            tooltip: t('保存的歌单和听法', 'Saved mixes and recipes'),
                            style: IconButton.styleFrom(
                              minimumSize: const Size.square(36),
                              fixedSize: const Size.square(36),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: ready
                                ? () => _saved(context, c, _preview)
                                : null,
                            icon: const Icon(
                              Icons.bookmarks_outlined,
                              size: 20,
                            ),
                          ),
                        Tooltip(
                          message: t('学习进度与每日推荐', 'Learning and daily mix'),
                          child: TextButton(
                            key: const ValueKey('sense-growth'),
                            onPressed: c.ready
                                ? () => _dailyDialog(context, c)
                                : null,
                            style: TextButton.styleFrom(
                              foregroundColor: p.muted,
                              minimumSize: const Size.square(34),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                const Icon(Icons.insights_rounded, size: 16),
                                if (!narrow)
                                  Text(
                                    c.dailyEnabled
                                        ? t('每日 AI 推荐', 'Daily AI mix')
                                        : t('每日推荐', 'Daily mix'),
                                    style: const TextStyle(fontSize: 13),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        _DesktopMemoryEntryButton(
                          active: hasMemory,
                          narrow: narrow,
                          onPressed: c.ready
                              ? () => _memoryHub(context, c)
                              : null,
                        ),
                      ],
                    ],
                  ),
                  if (!working) ...[
                    const SizedBox(height: 10),
                    _composer(box, quickModes, ready),
                    if (!wideComposer && !_typing)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            spacing: 8,
                            children: [
                              if (c.store.audio != null &&
                                  c.store.allTracks.isNotEmpty)
                                _DesktopQuickSceneChip(
                                  icon: Icons.graphic_eq_rounded,
                                  label: tr(context, '本机选歌', 'Local picks'),
                                  onPressed: () =>
                                      setState(() => c.localOnly = true),
                                ),
                              for (final (mode, icon, label) in quickModes)
                                _DesktopQuickSceneChip(
                                  key: ValueKey('sense-${mode.name}'),
                                  icon: icon,
                                  label: label,
                                  onPressed: ready
                                      ? () => _preview(SenseIntent(mode: mode))
                                      : null,
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  SenseSmoothSize(
                    child: c.activity != null
                        ? SenseProgressView(
                            key: ObjectKey(c.activity),
                            activity: c.activity,
                            showRequest: true,
                            collapsibleWhenDone: true,
                            margin: const EdgeInsets.only(top: 12),
                            retry: () {
                              final activity = c.activity!;
                              if (activity.discoverShortcut) {
                                _preview(
                                  const SenseIntent(mode: SenseMode.discover),
                                );
                                return;
                              }
                              if (activity.similarShortcut) {
                                _preview(
                                  const SenseIntent(mode: SenseMode.similar),
                                );
                                return;
                              }
                              _input.text = activity.request;
                              _requestChanged(activity.request);
                              _preview();
                            },
                          )
                        : c.busy
                        ? SenseProgressView(
                            key: ObjectKey(c.selectionProgress),
                            activity: c.selectionProgress,
                            compact: true,
                            fallbackStatus: t('正在选歌…', 'Picking songs…'),
                            onCancel: c.cancel,
                            margin: const EdgeInsets.only(top: 12),
                          )
                        : const SizedBox.shrink(),
                  ),
                  if (c.generated)
                    SizedBox(key: _previewStart, height: _short ? 10 : 14),
                  if (c.notice case final warning?) _DailyNotice(c, warning),
                  if (!working && c.missing.isNotEmpty)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      children: [
                        _Note(c.missingSummary),
                        if (c.showingDaily && c.canDaily)
                          TextButton.icon(
                            onPressed: ready
                                ? () => guard(context, c.refreshDailyMix)
                                : null,
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: Text(t('刷新今日推荐', 'Refresh daily mix')),
                          ),
                      ],
                    ),
                  if (!c.busy &&
                      selected.isEmpty &&
                      c.activity?.failed != true &&
                      (c.generated || c.notice != null)) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (retrySearch && canSearch)
                          OutlinedButton.icon(
                            key: const ValueKey('sense-search-without-ai'),
                            icon: const Icon(Icons.travel_explore_rounded),
                            label: Text(
                              t(
                                style.isEmpty
                                    ? '直接搜曲库 · 不用 AI'
                                    : '搜「$style」· 不用 AI',
                                'Search catalogs without AI',
                              ),
                            ),
                            onPressed: () => c.generate(
                              template: searchIntent,
                              search: _approve,
                            ),
                          ),
                        if (c.connected && !_search && _typing)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.travel_explore_rounded),
                            label: Text(t('去平台找歌', 'Search catalogs')),
                            onPressed: () {
                              setState(() => _search = true);
                              _preview();
                            },
                          ),
                        if (c.connected && !_refresh && !retrySearch)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.cloud_download_outlined),
                            label: Text(
                              t('加入平台收藏和歌单后再选', 'Load playlists and retry'),
                            ),
                            onPressed: () {
                              setState(() => _refresh = true);
                              _preview();
                            },
                          ),
                        if (_typing ||
                            c.generated && c.intent.mode != SenseMode.auto)
                          TextButton(
                            onPressed: () {
                              _input.clear();
                              _requestChanged('');
                              _preview(const SenseIntent());
                            },
                            child: Text(t('不限条件，帮我选', 'Start fresh')),
                          ),
                      ],
                    ),
                  ],
                  if (selected.isNotEmpty) _resultsHeader(box, spec),
                ],
              ),
            ),
            SliverAnimatedOpacity(
              opacity: c.busy ? .45 : 1.0,
              duration: Motion.duration(context, Motion.normal),
              curve: Motion.easeOut,
              sliver: _songs(box, selected, ready, spec),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 36)),
          ],
        );
      },
    );
  }

  Widget _composer(
    BoxConstraints box,
    List<(SenseMode, IconData, String)> quickModes,
    bool ready,
  ) {
    final p = context.palette;
    final narrow = box.maxWidth < 540;
    final wide = box.maxWidth >= _wideComposerBreakpoint;
    final showRefresh = c.connected && _refresh;
    final showSearch = c.connected && _search;
    final showAi = _ai && _aiAvailable;
    final hasOptions = c.connected || _aiAvailable;
    final primary = _typing || c.results.isEmpty;
    final activeSummary = [
      if (showAi) ...[
        t('AI 选歌', 'AI picks'),
        if (c.ai!.selected.label.isNotEmpty) c.ai!.selected.label,
        if (c.ai!.state(c.ai!.selected).model.isNotEmpty)
          c.ai!.state(c.ai!.selected).model,
      ],
      if (showRefresh) t('含平台歌单', 'With playlists'),
      if (showSearch) t('联网找歌', 'Catalog search'),
      if (showAi) t('消耗 token', 'Uses tokens'),
    ].join(' · ');

    final field = TextField(
      key: const ValueKey('sense-request'),
      controller: _input,
      focusNode: _inputFocus,
      onChanged: _requestChanged,
      minLines: 1,
      maxLines: narrow ? 2 : 3,
      maxLength: 256,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(
        suffixIcon: _typing
            ? IconButton(
                tooltip: t('清空输入', 'Clear request'),
                onPressed: () {
                  _input.clear();
                  _requestChanged('');
                },
                icon: const Icon(Icons.close_rounded, size: 18),
              )
            : null,
        suffixIconConstraints: const BoxConstraints(
          minWidth: 32,
          minHeight: 32,
        ),
        counterText: '',
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
        hintText: t('想听什么？比如：薛之谦，别放现场版', 'What would you like to hear?'),
        hintMaxLines: 2,
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      ),
    );

    final optionsButton = hasOptions
        ? Tooltip(
            message: activeSummary.isEmpty
                ? t('仅从已有歌曲中选', 'From loaded music only')
                : activeSummary,
            child: _SenseOptionsButton(
              connected: c.connected,
              aiAvailable: _aiAvailable,
              aiProviderLabel: c.ai?.selected.label,
              refresh: _refresh,
              search: _search,
              ai: _ai && _aiAvailable,
              onRefreshChanged: (v) => setState(() => _refresh = v),
              onSearchChanged: (v) => setState(() => _search = v),
              onAiChanged: (v) => setState(() => _ai = v),
            ),
          )
        : null;

    final actionButton = !primary
        ? OutlinedButton.icon(
            key: const ValueKey('sense-generate'),
            style: _mixButton,
            onPressed: ready ? _submit : null,
            icon: const Icon(Icons.shuffle_rounded, size: 16),
            label: Text(t('换一批', 'New mix')),
          )
        : FilledButton(
            key: const ValueKey('sense-generate'),
            style: _mixButton,
            onPressed: ready ? _submit : null,
            child: Text(
              _typing ? t('按要求选歌', 'Find songs') : t('帮我选歌', 'Pick songs'),
            ),
          );

    final showWideBar =
        optionsButton != null || (!_typing && quickModes.isNotEmpty);

    return AnimatedContainer(
      key: const ValueKey('sense-composer'),
      duration: Motion.duration(context, Motion.fast),
      curve: Motion.easeOut,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.isDark ? p.panel : p.panelMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _inputFocused
              ? p.accentInk.withValues(alpha: p.isDark ? .85 : .55)
              : p.line,
        ),
      ),
      child: Column(
        children: [
          if (wide) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 12, 6),
              child: Row(
                spacing: 10,
                children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 18,
                    color: _inputFocused ? p.accentInk : p.subtle,
                  ),
                  Expanded(child: field),
                  actionButton,
                ],
              ),
            ),
            if (showWideBar) ...[
              Divider(height: 1, color: p.line.withValues(alpha: .72)),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
                child: Row(
                  spacing: 10,
                  children: [
                    ?optionsButton,
                    if (!_typing && quickModes.isNotEmpty) ...[
                      if (optionsButton != null)
                        SizedBox(
                          height: 18,
                          child: VerticalDivider(
                            width: 1,
                            thickness: 1,
                            color: p.line,
                          ),
                        ),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            spacing: 6,
                            children: [
                              if (c.store.audio != null &&
                                  c.store.allTracks.isNotEmpty)
                                _DesktopQuickSceneChip(
                                  compact: true,
                                  icon: Icons.graphic_eq_rounded,
                                  label: tr(context, '本机选歌', 'Local picks'),
                                  onPressed: () =>
                                      setState(() => c.localOnly = true),
                                ),
                              for (final (mode, icon, label) in quickModes)
                                _DesktopQuickSceneChip(
                                  key: ValueKey('sense-${mode.name}'),
                                  icon: icon,
                                  label: label,
                                  compact: true,
                                  onPressed: ready
                                      ? () => _preview(SenseIntent(mode: mode))
                                      : null,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ] else
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 12, 8),
              child: Column(
                children: [
                  field,
                  Row(
                    spacing: 8,
                    children: [?optionsButton, const Spacer(), actionButton],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _resultsHeader(BoxConstraints box, _DesktopTableSpec spec) {
    final p = context.palette;
    final ready = c.ready && !c.busy;
    final selected = c.results;
    final impact = c.previewRun == null
        ? ''
        : _impact(context, c, c.previewRun!);
    final summary = describeIntent(c.intent, english: c.english);
    final usage = !c.busy && c.savedName == null && c.previewRun != null
        ? _usage(c.previewRun!)
        : '';
    final sharedReason = spec.sharedReason;
    final showUsage = usage.isNotEmpty && c.previewRun!.tokens > 0;
    final infoLines = [
      if (summary.isNotEmpty) summary,
      if (!c.busy && c.savedName == null && impact.isNotEmpty) impact,
      if (usage.isNotEmpty) usage,
    ].join('\n');
    final actions = Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          style: _mixButton.copyWith(
            backgroundColor: _typing
                ? WidgetStatePropertyAll(p.panelMuted)
                : null,
            foregroundColor: _typing ? WidgetStatePropertyAll(p.ink) : null,
          ),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(t('播放全部', 'Play all')),
          onPressed: ready
              ? () => guard(context, () => c.play(continuous: _radio))
              : null,
        ),
        if (c.deck.current != null && box.maxWidth >= 480)
          OutlinedButton.icon(
            style: _mixButton,
            icon: const Icon(Icons.playlist_add_rounded),
            label: Text(t('追加队列', 'Append')),
            onPressed: ready ? () => guard(context, c.append) : null,
          ),
        Tooltip(
          message: t(
            '顺序播放，剩余 3 首时自动补歌；手动改队列即停止。',
            'Plays sequentially and adds local tracks with 3 left. Stops on queue edits.',
          ),
          child: _Option(
            label: t('智能续播', 'Auto-fill'),
            icon: Icons.all_inclusive_rounded,
            selected: _radio,
            onChanged: (v) => setState(() => _radio = v),
          ),
        ),
        PopupMenuButton<String>(
          key: const ValueKey('sense-more'),
          tooltip: t('更多操作', 'More actions'),
          enabled: ready,
          icon: const Icon(Icons.more_horiz_rounded, size: 20),
          style: IconButton.styleFrom(
            minimumSize: const Size.square(34),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onSelected: (value) {
            if (!mounted || c.busy || !c.ready) return;
            switch (value) {
              case 'append':
                guard(context, c.append);
              case 'save':
                _save(context, c);
              case 'recipe':
                _save(context, c, recipe: true);
              case 'refreshDaily':
                guard(context, c.refreshDailyMix);
              case 'remix':
                _preview(c.intent, true);
              case 'remember':
                _remember(context, c);
              case 'inspect':
                showSenseInspector(context, c, ranking: true);
            }
          },
          itemBuilder: (_) => [
            if (c.deck.current != null && box.maxWidth < 480)
              PopupMenuItem(value: 'append', child: Text(t('追加队列', 'Append'))),
            if (c.showingDaily && c.canDaily)
              PopupMenuItem(
                value: 'refreshDaily',
                child: Text(t('刷新今日推荐', 'Refresh daily mix')),
              ),
            PopupMenuItem(value: 'save', child: Text(t('保存歌单', 'Save mix'))),
            if (c.savedName == null)
              PopupMenuItem(
                value: 'recipe',
                child: Text(t('保存听法', 'Save recipe')),
              ),
            if (c.savedName == null && _typing && summary.isNotEmpty)
              PopupMenuItem(value: 'remix', child: Text(t('换一批', 'Remix'))),
            if (c.canRemember)
              PopupMenuItem(
                value: 'remember',
                child: Text(t('记住排除条件', 'Remember exclusions')),
              ),
            if (c.savedName == null && c.previewRun != null)
              PopupMenuItem(
                value: 'inspect',
                child: Text(t('推荐详情', 'Mix details')),
              ),
          ],
        ),
      ],
    );

    final platform = selected.where((r) => r.row is CloudMusicRow).length;
    final local = selected.length - platform;
    final sourceText = [
      if (platform > 0) t('平台 $platform 首', '$platform streaming'),
      if (local > 0) t('本机 $local 首', '$local local'),
    ].join(' · ');
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text:
                      c.savedName ??
                      (c.showingDaily
                          ? t('今日 AI 推荐', 'Daily AI mix')
                          : t('推荐预览', 'Your mix')),
                ),
                TextSpan(
                  text: '   $sourceText',
                  style: TextStyle(
                    color: p.muted,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.ink,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (infoLines.isNotEmpty || c.showingDaily) ...[
          const SizedBox(width: 4),
          Tooltip(
            message: [
              if (infoLines.isNotEmpty) infoLines,
              t('查看推荐过程', 'View ranking details'),
            ].join('\n'),
            child: IconButton(
              key: const ValueKey('sense-mix-details'),
              onPressed: () => showSenseInspector(context, c, ranking: true),
              style: IconButton.styleFrom(
                foregroundColor: p.subtle,
                minimumSize: const Size.square(28),
                fixedSize: const Size.square(28),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.info_outline_rounded, size: 16),
            ),
          ),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 1, color: p.line),
        const SizedBox(height: 12),
        if (box.maxWidth >= (c.deck.current == null ? 480 : 580))
          Row(
            spacing: 12,
            children: [
              Expanded(child: title),
              actions,
            ],
          )
        else ...[
          title,
          const SizedBox(height: 6),
          actions,
        ],
        if (!c.busy &&
            c.savedName == null &&
            (showUsage || impact.isNotEmpty || sharedReason != null))
          Padding(
            key: const ValueKey('sense-mix-context'),
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 12,
              runSpacing: 3,
              children: [
                if (impact.isNotEmpty)
                  Text(impact, style: TextStyle(color: p.muted, fontSize: 12)),
                if (sharedReason != null)
                  Tooltip(
                    message: sharedReason,
                    child: Text(
                      sharedReason,
                      key: const ValueKey('sense-shared-reason'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ),
                if (showUsage)
                  Text(usage, style: TextStyle(color: p.muted, fontSize: 12)),
              ],
            ),
          ),
        if (!c.busy &&
            c.showingDaily &&
            platform == 0 &&
            (c.connected || c.cloud.accounts.connectionIssues.isNotEmpty) &&
            c.missing.isEmpty &&
            !c.dailyFailed)
          _PlatformGap(c),
        SenseQueueBar(controller: c),
        if (spec.table) ...[
          const SizedBox(height: 12),
          _DesktopSenseTableHeader(spec: spec),
          const SizedBox(height: 4),
        ] else
          const SizedBox(height: 10),
      ],
    );
  }

  Widget _songs(
    BoxConstraints box,
    List<SenseResult> selected,
    bool ready,
    _DesktopTableSpec spec,
  ) {
    final p = context.palette;
    final narrow = box.maxWidth < 540;
    return SliverList.builder(
      itemCount: selected.length,
      itemBuilder: (context, index) {
        final item = selected[index];
        final row = item.row;
        final local = row is LocalMusicRow;
        final active = c.player.matchesRow(row, c.deck.current);
        final artist = row.artist.trim().isEmpty
            ? t('未知艺术家', 'Unknown artist')
            : row.artist;
        final album = _albumOf(row).trim();
        final durationMs = _durationMsOf(row);
        return StaggeredEntrance(
          key: ValueKey(item.id),
          index: index,
          offsetY: 6,
          scaleBegin: 1,
          duration: Motion.press,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: MusicRowSurface(
              onTap: ready
                  ? () => guard(
                      context,
                      () => c.play(index: index, continuous: _radio),
                    )
                  : null,
              builder: (hovered, focused) {
                final artSize = spec.table ? 38.0 : (narrow ? 38.0 : 40.0);
                final artwork = AnimatedScale(
                  scale: hovered && !Motion.reduced(context) ? 1.045 : 1.0,
                  duration: Motion.duration(
                    context,
                    hovered ? Motion.fast : Motion.release,
                  ),
                  curve: hovered ? Motion.springSoft : Motion.easeOut,
                  child: switch (row) {
                    LocalMusicRow(:final track) => TrackArt(
                      track: track,
                      size: artSize,
                    ),
                    CloudMusicRow(:final source, :final item) =>
                      CloudPlaylistArt(
                        seed: row.key.hashCode,
                        platform: source.platform,
                        coverUrl: item.coverUrl,
                        isWeb: source.web,
                        size: artSize,
                      ),
                  },
                );
                final titleRow = trackTitle(row, active);
                final actionButtons = AnimatedOpacity(
                  opacity: hovered || focused || narrow ? 1 : .48,
                  duration: Motion.duration(context, Motion.fast),
                  child: IconButtonTheme(
                    data: IconButtonThemeData(
                      style: IconButton.styleFrom(
                        foregroundColor: hovered || focused ? p.ink : p.subtle,
                        minimumSize: const Size.square(32),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (spec.sharedReason != null)
                          IconButton(
                            key: ValueKey('sense-why-${item.id}'),
                            tooltip: t(
                              '查看推荐理由，调整偏好',
                              'Why this song? Adjust preferences',
                            ),
                            icon: const Icon(Icons.tune_rounded, size: 18),
                            onPressed: ready
                                ? () => guard(
                                    context,
                                    () => _why(context, c, item),
                                  )
                                : null,
                          ),
                        if (local)
                          IconButton(
                            tooltip: t('编辑标签', 'Edit tags'),
                            icon: const Icon(Icons.sell_outlined, size: 18),
                            onPressed: ready
                                ? () => _editTags(context, c, row)
                                : null,
                          ),
                        IconButton(
                          tooltip: t('从预览移除', 'Remove from preview'),
                          icon: const Icon(Icons.close_rounded, size: 19),
                          onPressed: ready ? () => c.remove(item.id) : null,
                        ),
                      ],
                    ),
                  ),
                );

                if (!spec.table) {
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: musicRowDecoration(
                      p,
                      hovered,
                      focused,
                      active: active,
                    ),
                    child: Row(
                      children: [
                        artwork,
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              titleRow,
                              const SizedBox(height: 2),
                              Text(
                                row.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.muted, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (active) ...[
                          playingIndicator(),
                          const SizedBox(width: 6),
                        ],
                        if (spec.showReason)
                          Tooltip(
                            message: t(
                              '查看推荐理由，调整偏好',
                              'Why this song? Adjust preferences',
                            ),
                            child: TextButton(
                              key: ValueKey('sense-why-${item.id}'),
                              onPressed: ready
                                  ? () => guard(
                                      context,
                                      () => _why(context, c, item),
                                    )
                                  : null,
                              style: TextButton.styleFrom(
                                foregroundColor: hovered || focused
                                    ? p.accentInk
                                    : p.muted,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                minimumSize: const Size(32, 32),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: narrow
                                  ? const Icon(
                                      Icons.info_outline_rounded,
                                      size: 17,
                                    )
                                  : ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: (box.maxWidth * .32).clamp(
                                          130.0,
                                          210.0,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              item.reason,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w400,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          const Icon(
                                            Icons.chevron_right_rounded,
                                            size: 15,
                                          ),
                                        ],
                                      ),
                                    ),
                            ),
                          ),
                        actionButtons,
                      ],
                    ),
                  );
                }

                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _DesktopTableSpec.edge,
                    vertical: 7,
                  ),
                  decoration: musicRowDecoration(
                    p,
                    hovered,
                    focused,
                    active: active,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: _DesktopTableSpec.indexWidth,
                        child: Center(
                          child: active
                              ? playingIndicator()
                              : hovered
                              ? Icon(
                                  Icons.play_arrow_rounded,
                                  size: 18,
                                  color: p.ink,
                                )
                              : Text(
                                  '${index + 1}'.padLeft(2, '0'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.subtle,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(width: _DesktopTableSpec.indexGap),
                      artwork,
                      const SizedBox(width: _DesktopTableSpec.artGap),
                      Expanded(flex: spec.songFlex, child: titleRow),
                      const SizedBox(width: _DesktopTableSpec.columnGap),
                      Expanded(
                        flex: spec.artistFlex,
                        child: Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 13),
                        ),
                      ),
                      if (spec.showAlbum) ...[
                        const SizedBox(width: _DesktopTableSpec.columnGap),
                        Expanded(
                          flex: spec.albumFlex,
                          child: Text(
                            album.isEmpty ? '—' : album,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.subtle, fontSize: 12.5),
                          ),
                        ),
                      ],
                      if (spec.showReason) ...[
                        const SizedBox(width: _DesktopTableSpec.columnGap),
                        Expanded(
                          flex: spec.reasonFlex,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Tooltip(
                              message: t(
                                '查看推荐理由，调整偏好',
                                'Why this song? Adjust preferences',
                              ),
                              child: TextButton(
                                key: ValueKey('sense-why-${item.id}'),
                                onPressed: ready
                                    ? () => guard(
                                        context,
                                        () => _why(context, c, item),
                                      )
                                    : null,
                                style: TextButton.styleFrom(
                                  foregroundColor: hovered || focused
                                      ? p.accentInk
                                      : p.muted,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: _DesktopTableSpec.reasonPad,
                                    vertical: 4,
                                  ),
                                  minimumSize: const Size(32, 30),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  alignment: Alignment.centerLeft,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        item.reason,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w400,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 15,
                                      color: hovered || focused
                                          ? p.accentInk
                                          : p.subtle,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (spec.showDuration) ...[
                        const SizedBox(width: _DesktopTableSpec.metaGap),
                        SizedBox(
                          width: _DesktopTableSpec.durationWidth,
                          child: Text(
                            durationMs > 0
                                ? clockText(Duration(milliseconds: durationMs))
                                : '–:––',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 12,
                              color: p.subtle,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: _DesktopTableSpec.actionGap),
                      SizedBox(
                        width: spec.actionsWidth,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: actionButtons,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

String _albumOf(MusicRow row) => switch (row) {
  LocalMusicRow(:final track) => track.album,
  CloudMusicRow(:final item) => item.album,
};

int _durationMsOf(MusicRow row) => switch (row) {
  LocalMusicRow(:final track) => track.durationMs,
  CloudMusicRow(:final item) => item.durationMs,
};

class _DesktopTableSpec {
  const _DesktopTableSpec({
    required this.table,
    required this.showReason,
    required this.sharedReason,
    required this.showAlbum,
    required this.showDuration,
    required this.actionsWidth,
    required this.songFlex,
    required this.artistFlex,
    required this.albumFlex,
    required this.reasonFlex,
  });

  factory _DesktopTableSpec.of({
    required double width,
    required List<SenseResult> results,
    required bool showReason,
  }) {
    final table = width >= _DesktopSensePageState._tableBreakpoint;
    // A single explanation for the whole mix belongs above the rows.
    // Keep a focusable feedback action for each track in either layout.
    final sharedReason =
        showReason &&
            results.length >= 3 &&
            results.first.reason.isNotEmpty &&
            results.every((e) => e.reason == results.first.reason)
        ? results.first.reason
        : null;
    showReason = showReason && sharedReason == null;
    final hasLocal = results.any((e) => e.row is LocalMusicRow);
    final hasAlbum = results.any((e) => _albumOf(e.row).trim().isNotEmpty);
    final hasDuration = results.any((e) => _durationMsOf(e.row) > 0);
    final showAlbum =
        table &&
        hasAlbum &&
        (showReason ? width >= _DesktopSensePageState._albumBreakpoint : true);
    final showDuration =
        table &&
        hasDuration &&
        width >= _DesktopSensePageState._durationBreakpoint;
    final (songFlex, artistFlex, albumFlex, reasonFlex) = switch ((
      showAlbum,
      showReason,
    )) {
      (true, true) => (5, 3, 3, 4),
      (false, true) => (4, 3, 0, 4),
      (true, false) => (5, 3, 3, 0),
      (false, false) => (5, 3, 0, 0),
    };
    return _DesktopTableSpec(
      table: table,
      showReason: showReason,
      sharedReason: sharedReason,
      showAlbum: showAlbum,
      showDuration: showDuration,
      actionsWidth: (hasLocal ? 68.0 : 34.0) + (sharedReason == null ? 0 : 34),
      songFlex: songFlex,
      artistFlex: artistFlex,
      albumFlex: albumFlex,
      reasonFlex: reasonFlex,
    );
  }

  static const edge = 12.0;
  static const indexWidth = 28.0;
  static const indexGap = 10.0;
  static const artSize = 38.0;
  static const artGap = 12.0;
  static const columnGap = 16.0;
  static const metaGap = 12.0;
  static const durationWidth = 48.0;
  static const actionGap = 10.0;
  static const reasonPad = 8.0;

  final bool table;
  final bool showReason;
  final String? sharedReason;
  final bool showAlbum;
  final bool showDuration;
  final double actionsWidth;
  final int songFlex;
  final int artistFlex;
  final int albumFlex;
  final int reasonFlex;
}

class _DesktopSenseTableHeader extends StatelessWidget {
  const _DesktopSenseTableHeader({required this.spec});

  final _DesktopTableSpec spec;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final style = TextStyle(
      color: p.subtle,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            _DesktopTableSpec.edge + 1,
            0,
            _DesktopTableSpec.edge + 1,
            8,
          ),
          child: DefaultTextStyle.merge(
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: Row(
              children: [
                const SizedBox(
                  width: _DesktopTableSpec.indexWidth,
                  child: Text('#', textAlign: TextAlign.center),
                ),
                const SizedBox(
                  width:
                      _DesktopTableSpec.indexGap +
                      _DesktopTableSpec.artSize +
                      _DesktopTableSpec.artGap,
                ),
                Expanded(flex: spec.songFlex, child: Text(t('歌曲', 'Song'))),
                const SizedBox(width: _DesktopTableSpec.columnGap),
                Expanded(flex: spec.artistFlex, child: Text(t('歌手', 'Artist'))),
                if (spec.showAlbum) ...[
                  const SizedBox(width: _DesktopTableSpec.columnGap),
                  Expanded(flex: spec.albumFlex, child: Text(t('专辑', 'Album'))),
                ],
                if (spec.showReason) ...[
                  const SizedBox(width: _DesktopTableSpec.columnGap),
                  Expanded(
                    flex: spec.reasonFlex,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        left: _DesktopTableSpec.reasonPad,
                      ),
                      child: Text(t('推荐理由', 'Why this')),
                    ),
                  ),
                ],
                if (spec.showDuration) ...[
                  const SizedBox(width: _DesktopTableSpec.metaGap),
                  SizedBox(
                    width: _DesktopTableSpec.durationWidth,
                    child: Text(t('时长', 'Time'), textAlign: TextAlign.right),
                  ),
                ],
                SizedBox(
                  width: _DesktopTableSpec.actionGap + spec.actionsWidth,
                ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: p.line),
      ],
    );
  }
}

final _mixButton = actionButtonStyle.copyWith(
  fixedSize: const WidgetStatePropertyAll(Size.fromHeight(34)),
);

class _DesktopMemoryEntryButton extends StatelessWidget {
  const _DesktopMemoryEntryButton({
    required this.active,
    required this.narrow,
    required this.onPressed,
  });

  final bool active;
  final bool narrow;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final label = tr(context, '音乐记忆', 'Music memory');
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: OutlinedButton.icon(
          key: const ValueKey('sense-memory-entry'),
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 34),
            fixedSize: const Size.fromHeight(34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 12),
            backgroundColor: p.panel,
            foregroundColor: p.ink,
            side: BorderSide(color: p.line),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFamilyFallback: musicFontFallback,
            ),
            shape: const RoundedRectangleBorder(
              borderRadius: actionButtonRadius,
            ),
          ),
          icon: Icon(
            Icons.circle,
            size: 7,
            color: active ? p.accentInk : p.subtle,
          ),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

class _DesktopQuickSceneChip extends StatefulWidget {
  const _DesktopQuickSceneChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool compact;

  @override
  State<_DesktopQuickSceneChip> createState() => _DesktopQuickSceneChipState();
}

class _DesktopQuickSceneChipState extends State<_DesktopQuickSceneChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = widget.onPressed != null;
    final radius = BorderRadius.circular(widget.compact ? 10 : 15);
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: TactilePress(
        enabled: enabled,
        onTap: widget.onPressed,
        pressedScale: .96,
        hoverScale: 1.02,
        borderRadius: radius,
        onHoverChanged: (v) => setState(() => _hovered = v),
        child: AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          curve: Motion.easeOut,
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 10 : 11,
            vertical: widget.compact ? 5 : 6,
          ),
          decoration: BoxDecoration(
            color: _hovered && enabled
                ? p.panelHover
                : (widget.compact && !p.isDark
                      ? p.panel.withValues(alpha: .72)
                      : Colors.transparent),
            borderRadius: radius,
            border: Border.all(
              color: _hovered && enabled
                  ? p.accent.withValues(alpha: p.isDark ? .38 : .30)
                  : p.line,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(
                widget.icon,
                size: widget.compact ? 14 : 15,
                color: enabled ? p.muted : p.subtle,
              ),
              Text(
                widget.label,
                style: TextStyle(
                  color: enabled ? (_hovered ? p.ink : p.muted) : p.subtle,
                  fontSize: widget.compact ? 12.5 : 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
