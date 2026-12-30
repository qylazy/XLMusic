part of '../global_music_search.dart';

class MobileSearchPage extends GlobalMusicSearch {
  const MobileSearchPage({
    super.key,
    required super.library,
    required super.cloud,
    required super.playback,
    required super.store,
    required super.focus,
    super.request,
    required this.onAccounts,
    required this.onImport,
    required this.onMore,
    required this.onStarting,
    required this.playlistDetail,
  }) : super(wide: false);

  final VoidCallback onAccounts, onImport;
  final VoidCallback onStarting;
  final Widget Function(PlaylistSearchResult hit, VoidCallback close)
  playlistDetail;
  final void Function(LibraryTrack track, {CloudMusicRow? cloudRow}) onMore;

  @override
  State<MobileSearchPage> createState() => MobileSearchPageState();
}

/// Retain the source selection and scroll bucket while browsing an artist.
/// Query responses still go through the shared session and account checks.
class MobileSearchPageState extends _SearchSession<MobileSearchPage> {
  ({CloudSource? source})? _filter;
  ({CloudSource? source})? _artistFilter;
  bool _albumsSelected = false;
  bool _loadingMore = false;
  @override
  int get _localPageSize => Catalog.pageSize;
  String t(String zh, String en) => tr(context, zh, en);
  double get pad => context.neonMetrics.pagePadding;
  _Kind get _kind => _albumsSelected ? _Kind.albums : _search.kind;
  bool get _busy => _debounce?.isActive == true || _search.busy;
  bool _matches(CloudSource? source) =>
      _filter == null || _filter!.source == source;

  @override
  void _change(String raw, {_Kind? kind}) {
    if (kind != null) _albumsSelected = kind == _Kind.albums;
    _filter = null;
    _artistFilter = null;
    super._change(raw, kind: kind == _Kind.albums ? _Kind.songs : kind);
  }

  // Offstage tabs remain mounted. A slow request must not replace the queue
  // even if the user returns to this tab before the request finishes.
  void cancelPendingPlayback() {
    if (_playingPlaylist == null) {
      _playRequest++;
    } else {
      setState(_cancelPlaylistPlay);
    }
  }

  void focusSearch() {
    final restoring = _detail != null;
    if (restoring) _closePlaylist();
    if (_previous != null) back();
    if (!restoring) {
      widget.focus.requestFocus();
      return;
    }
    // ExcludeFocus disables the outgoing results during the detail transition.
    // Wait for the newly mounted search field to own the focus node.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _detail == null && widget.focus.canRequestFocus) {
        widget.focus.requestFocus();
      }
    });
  }

  bool back() {
    if (_detail != null) {
      _closePlaylist();
      return true;
    }
    if (_search.album != null) {
      setState(() => _search.album = null);
      return true;
    }
    if (_previous == null) return false;
    _albumsSelected = false;
    _filter = _artistFilter;
    _artistFilter = null;
    _back();
    return true;
  }

  void _selectArtist(_Artist artist) {
    widget.focus.unfocus();
    _artistFilter = _filter;
    _filter = null;
    _openArtist(artist);
  }

  void _selectMode(_Kind tab) {
    if (tab == _kind) return;
    if (_search.artist != null ||
        (_search.kind == _Kind.songs && tab == _Kind.albums)) {
      setState(() {
        _albumsSelected = tab == _Kind.albums;
        _search.album = null;
      });
    } else if (_albumsSelected && tab == _Kind.songs) {
      setState(() {
        _albumsSelected = false;
        _search.album = null;
      });
    } else {
      _change(_field.text, kind: tab);
    }
  }

  void _submit(String term) {
    if (term.trim().isEmpty) return;
    widget.focus.unfocus();
    if (_debounce?.isActive == true) _start();
    if (_search.artist == null) _record(term.trim());
  }

  void _more(MusicRow row) {
    switch (row) {
      case LocalMusicRow(:final track):
        widget.onMore(track);
      case CloudMusicRow(:final item):
        widget.onMore(
          LibraryTrack(
            path: row.key,
            title: item.name,
            artist: item.subtitle,
            album: item.album,
            durationMs: item.durationMs,
          ),
          cloudRow: row,
        );
    }
  }

  void _play(MusicRow row) {
    _playRequest++;
    widget.focus.unfocus();
    if (_search.artist == null) _record(_search.term);
    if (widget.playback.canQueue(row)) {
      unawaited(
        mobileGuard(
          context,
          () => widget.playback.insertAndPlay(row, limit: _queueLimit),
        ),
      );
      return;
    }
    if (row is! CloudMusicRow ||
        !canCloudSourceControlPlayback(_accounts, row.source)) {
      _more(row);
      return;
    }
    unawaited(
      mobileGuard(context, () async {
        try {
          await _accounts.play(row.source.account, row.item.id);
        } on AccountException catch (error) {
          if (!mounted) return;
          if (row.source.account == AccountPlatform.spotify &&
              error.code == AccountErrorCode.noDevice) {
            await showMobileSpotifyDeviceSheet(
              context,
              _accounts,
              trackId: row.item.id,
            );
          } else {
            rethrow;
          }
        }
      }),
    );
  }

  Future<void> _playAll(List<MusicRow> visible) async {
    final request = ++_playRequest;
    final query = _query;
    final search = _search;
    final filter = _filter;
    final album = search.album;
    final activeQueue = widget.playback.deck.tracks;
    if (search.artist == null) _record(search.term);
    widget.focus.unfocus();
    var rows = visible;
    if (_matches(null) && search.next.containsKey(null)) {
      void ensureCurrent() {
        if (!mounted ||
            request != _playRequest ||
            query != _query ||
            filter != _filter ||
            album != search.album ||
            !identical(activeQueue, widget.playback.deck.tracks) ||
            !TickerMode.valuesOf(context).enabled) {
          throw const CatalogRequestCancelled();
        }
      }

      try {
        final matches = await Catalog.readAllMatches(
          widget.library,
          search.term,
          ensureCurrent,
        );
        ensureCurrent();
        // Keep the visible ordering, album and source filter. Complete only
        // the local portion. An online search can span thousands of pages.
        final local = {
          for (final track in matches)
            if (album == null || track.album.trim() == album)
              track.path: LocalMusicRow(track),
        };
        rows = [
          for (final row in visible)
            if (row is CloudMusicRow) row else ?local.remove(row.key),
          ...local.values,
        ];
      } on CatalogRequestCancelled {
        return;
      }
    }
    if (rows.isNotEmpty) {
      await widget.playback.playRows(rows, 0, pickedTrack: false);
    }
  }

  Widget _art(MusicRow row, {double size = 48}) => switch (row) {
    LocalMusicRow(:final track) => TrackArt(
      track: track,
      size: size,
      prioritizeCover: true,
    ),
    CloudMusicRow(:final item, :final source) => CloudPlaylistArt(
      seed: row.key.hashCode,
      platform: source.platform,
      coverUrl: item.coverUrl,
      loadOriginal: CloudArtPreference.enabledOf(context),
      size: size,
      showBadge: true,
      isWeb: source.web,
    ),
  };

  Widget _track(MusicRow row) {
    final local = row is LocalMusicRow;
    final liked = local ? widget.store.isFavorite(row.track) : false;
    final deck = widget.playback.deck;
    final artist = row.artist.trim();
    final album = _albumName(row);
    return NeonTrackTile(
      key: ValueKey('search-track-${row.key}'),
      title: row.title,
      subtitle: [
        if (artist.isNotEmpty) artist,
        if (album.isNotEmpty && _search.album == null && album != artist) album,
      ].join(' · '),
      artwork: _art(row),
      isCurrent: widget.playback.matchesRow(row, deck.current),
      isPlaying: deck.playing,
      isFavorite: liked,
      favoriteTooltip: liked
          ? t('取消喜欢', 'Remove favorite')
          : t('喜欢', 'Favorite'),
      onToggleFavorite: local
          ? () => mobileGuard(
              context,
              () => widget.store.toggleFavorite(row.track),
            )
          : null,
      onTap: () => _play(row),
      onMore: () => _more(row),
      onLongPress: () => _more(row),
      moreTooltip: t('更多操作', 'More options'),
    );
  }

  Widget _inset(Widget child, {double bottom = 0}) =>
      Padding(padding: EdgeInsets.fromLTRB(pad, 0, pad, bottom), child: child);

  Future<void> _clearHistory() async {
    final yes = await showNeonConfirmSheet(
      context,
      title: t('清空搜索记录？', 'Clear recent searches?'),
      confirmLabel: t('清空', 'Clear'),
      cancelLabel: t('取消', 'Cancel'),
      destructive: true,
      icon: Icons.history_rounded,
    );
    if (yes && mounted) {
      await mobileGuard(context, widget.store.clearSearchHistory);
    }
  }

  List<Widget> _empty() {
    final neon = context.neon;
    final terms = widget.store.searchHistory;
    final sources = _activeSources().keys.toList();
    final emptyLocal = widget.store.allTracks.isEmpty;
    return [
      if (terms.isNotEmpty) ...[
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 6, pad, 8),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    t('最近搜索', 'Recent'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.labelLarge(neon)
                        .copyWith(color: neon.muted),
                  ),
                ),
              ),
              NeonPress(
                onTap: _clearHistory,
                haptic: NeonHapticKind.selection,
                semanticsLabel: t('清空最近搜索', 'Clear recent searches'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Text(
                    t('清空', 'Clear'),
                    style: NeonTypography.labelSmall(neon)
                        .copyWith(color: neon.subtle, fontSize: 12.5),
                  ),
                ),
              ),
            ],
          ),
        ),
        _inset(
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final term in terms)
                GestureDetector(
                  onLongPress: () => showNeonActionSheet(
                    context,
                    title: term,
                    actions: [
                      NeonActionItem(
                        icon: Icons.delete_outline_rounded,
                        label: t('删除记录', 'Remove'),
                        destructive: true,
                        onTap: () => mobileGuard(
                          context,
                          () => widget.store.removeSearch(term),
                        ),
                      ),
                    ],
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width - 2 * pad - 64,
                    ),
                    child: NeonChip(
                      label: term,
                      icon: Icons.history_rounded,
                      onTap: () {
                        _change(term, kind: _kind);
                        _submit(term);
                      },
                    ),
                  ),
                ),
            ],
          ),
          bottom: 16,
        ),
      ],
      if (emptyLocal && sources.isEmpty)
        _inset(
          NeonGroupCard(
            children: [
              NeonListRow(
                title: t('导入本地音乐', 'Import music'),
                icon: Icons.add_rounded,
                showChevron: true,
                onTap: widget.onImport,
              ),
              NeonListRow(
                title: t('连接音乐平台', 'Connect a service'),
                icon: Icons.add_link_rounded,
                showChevron: true,
                onTap: widget.onAccounts,
              ),
            ],
          ),
        )
      else
        Padding(
          padding: EdgeInsets.fromLTRB(pad, terms.isEmpty ? 6 : 0, pad, 0),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!emptyLocal)
                      Icon(
                        Icons.library_music_outlined,
                        size: 17,
                        color: neon.subtle,
                        semanticLabel: t('本地音乐', 'Local music'),
                      ),
                    for (final source in sources)
                      Tooltip(
                        message: localizedPlatformName(
                          context,
                          source.platform,
                        ),
                        child: AccountPlatformIcon(
                          platform: source.platform,
                          size: 18,
                        ),
                      ),
                  ],
                ),
              ),
              if (emptyLocal)
                NeonIconPill(
                  icon: Icons.add_rounded,
                  size: 36,
                  iconSize: 19,
                  color: neon.muted,
                  tooltip: t('导入音乐', 'Import music'),
                  onPressed: widget.onImport,
                ),
              NeonIconPill(
                icon: Icons.add_link_rounded,
                size: 36,
                iconSize: 19,
                color: neon.muted,
                tooltip: t('连接音乐平台', 'Connect a service'),
                onPressed: widget.onAccounts,
              ),
            ],
          ),
        ),
    ];
  }

  void _loadNext({bool manual = false}) {
    if (_busy || _loadingMore || !mounted || _search.term.isEmpty) return;
    final search = _search;
    final sources = search.next.keys
        .where((source) => _matches(source) && !search.errors.contains(source))
        .toList();
    if (sources.isEmpty ||
        (!manual && search.rounds >= PlatformCatalog.maxSongContinuations)) {
      return;
    }
    _loadingMore = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadingMore = false;
      if (!mounted ||
          _search != search ||
          _busy ||
          !TickerMode.valuesOf(context).enabled) {
        return;
      }
      search.rounds++;
      _loadPages(sources);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Widget _scopeBar() {
    final options = <CloudSource?>[null, ..._scope.keys];
    return NeonFilterChipBar<int>(
      items: [
        NeonChipItem(value: -1, label: t('全部', 'All')),
        for (final (i, source) in options.indexed)
          NeonChipItem(
            value: i,
            label: _label(source),
            icon: source == null ? Icons.music_note_rounded : null,
            leading: source == null
                ? null
                : AccountPlatformIcon(platform: source.platform, size: 19),
            badge: _search.issues.contains(source)
                ? '!'
                : _search.loading.contains(source) ||
                      _search.indexing.contains(source)
                ? '…'
                : _search.cachedOnly.contains(source)
                ? t('已载入', 'Loaded')
                : null,
          ),
      ],
      selected: _filter == null ? -1 : options.indexOf(_filter!.source),
      onSelected: (i) => setState(() {
        _cancelPlaylistPlay();
        _filter = i < 0 ? null : (source: options[i]);
        _search.album = null;
      }),
    );
  }

  List<Widget> _resultSlivers() {
    final search = _search;
    final isPlaylists = _kind == _Kind.playlists;
    final playlists = isPlaylists
        ? _playlistResults().where((entry) => _matches(entry.source)).toList()
        : const <PlaylistSearchResult>[];
    final artists = _kind == _Kind.artists
        ? _artists().where((entry) => _matches(entry.source)).toList()
        : <_Artist>[];
    final songs = <String, MusicRow>{};
    if (_kind != _Kind.artists && !isPlaylists) {
      for (final row in _songs()) {
        final source = row is CloudMusicRow ? row.source : null;
        if (!_matches(source)) continue;
        songs[row.key] = row;
      }
    }
    final albums = <String, List<MusicRow>>{};
    if (_albumsSelected) {
      for (final row in songs.values) {
        final album = _albumName(row);
        if (album.isNotEmpty) (albums[album] ??= []).add(row);
      }
    }
    final more = search.next.keys.any(
      (s) => _matches(s) && !search.errors.contains(s),
    );
    final list = _albumsSelected
        ? albums[search.album] ?? const <MusicRow>[]
        : songs.values.toList();
    final albumNames = albums.keys.toList();
    final shown = _albumsSelected && search.album == null
        ? albums.length
        : artists.length + list.length + playlists.length;
    if (shown < 8 && more) _loadNext();
    final playable = list.where(widget.playback.canQueue).toList();
    final localPending = _matches(null) && search.next.containsKey(null);
    final neon = context.neon;
    return [
      if (search.artist == null && _scope.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _scopeBar(),
          ),
        ),
      for (final source in search.issues.where(_matches))
        SliverToBoxAdapter(
          child: _inset(
            Container(
              decoration: BoxDecoration(
                color: neon.dangerSoft,
                borderRadius: NeonRadius.card,
                border: Border.all(
                  color: neon.danger.withValues(alpha: .32),
                  width: 0.8,
                ),
              ),
              child: NeonListRow(
                title: _label(source),
                icon: Icons.cloud_off_rounded,
                iconColor: neon.danger,
                subtitle: t('点按重试', 'Tap to retry'),
                trailing: Icon(Icons.refresh_rounded, color: neon.ink),
                onTap: () => _retry(source),
              ),
            ),
            bottom: 8,
          ),
        ),
      if (search.album != null)
        SliverToBoxAdapter(
          child: NeonPageHeader(
            title: search.album!,
            onBack: back,
            backTooltip: t('返回搜索结果', 'Back to results'),
          ),
        ),
      if (playable.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 4),
            child: NeonPress(
              key: const ValueKey('mobile-search-play-all'),
              pressedScale: 0.985,
              haptic: NeonHapticKind.light,
              borderRadius: NeonRadius.control,
              semanticsLabel: t('播放全部', 'Play all'),
              onTap: () {
                unawaited(mobileGuard(context, () => _playAll(playable)));
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Row(
                  spacing: 8,
                  children: [
                    Icon(
                      Icons.play_circle_fill_rounded,
                      size: 24,
                      color: neon.accent,
                    ),
                    Text(
                      t('播放全部', 'Play all'),
                      style: NeonTypography.labelLarge(neon),
                    ),
                    Text(
                      localPending
                          ? '${playable.length}+'
                          : '${playable.length}',
                      style: NeonTypography.tabularCaption(neon)
                          .copyWith(color: neon.subtle),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      if (playlists.isNotEmpty)
        SliverList.builder(
          itemCount: playlists.length,
          itemBuilder: (_, index) {
            final hit = playlists[index];
            return _inset(
              MobileSearchPlaylistTile(
                key: ValueKey(('search-playlist', hit.key)),
                artwork: _playlistArt(hit),
                title: hit.item.name,
                subtitle: _playlistSubtitle(hit),
                busy: _playingPlaylist?.key == hit.key,
                onTap: () => _openPlaylist(hit),
                onPlay: _canPlayPlaylist(hit) ? () => _playPlaylist(hit) : null,
                playLabel: t(
                  '播放歌单「${hit.item.name}」',
                  'Play playlist “${hit.item.name}”',
                ),
              ),
              bottom: 2,
            );
          },
        ),
      if (artists.isNotEmpty)
        SliverList.builder(
          itemCount: artists.length,
          itemBuilder: (_, i) {
            final entry = artists[i];
            return _inset(
              NeonListRow(
                leading: entry.source == null
                    ? const Icon(Icons.person_outline_rounded)
                    : AccountPlatformIcon(
                        platform: entry.source!.platform,
                        size: 36,
                      ),
                title: entry.item.name,
                showChevron: true,
                subtitle: [
                  if (entry.item.subtitle.isNotEmpty) entry.item.subtitle,
                  _label(entry.source),
                ].join(' · '),
                onTap: () => _selectArtist(entry),
              ),
            );
          },
        ),
      if (_albumsSelected && search.album == null)
        SliverList.builder(
          itemCount: albumNames.length,
          itemBuilder: (_, i) {
            final name = albumNames[i];
            final tracks = albums[name]!;
            return _inset(
              NeonListRow(
                title: name,
                leading: _art(tracks.first, size: 44),
                showChevron: true,
                subtitle: t(
                  '${tracks.length} 首歌曲',
                  englishCount(tracks.length, 'track'),
                ),
                onTap: () => setState(() => search.album = name),
              ),
            );
          },
        )
      else
        SliverList.builder(
          itemCount: list.length,
          itemBuilder: (_, i) => _track(list[i]),
        ),
      if (!_busy && shown == 0 && !search.issues.any(_matches))
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 44),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 10,
              children: [
                Icon(Icons.search_off_rounded, size: 32, color: neon.subtle),
                Text(
                  isPlaylists
                      ? t('无匹配歌单', 'No playlists')
                      : t('无匹配结果', 'No matches'),
                  style: NeonTypography.bodyLarge(neon)
                      .copyWith(color: neon.muted),
                ),
              ],
            ),
          ),
        ),
      if (more && !_busy)
        SliverToBoxAdapter(
          child: _inset(
            NeonPillButton(
              label: t('加载更多', 'Load more'),
              tone: NeonButtonTone.ghost,
              compact: true,
              expanded: true,
              onPressed: () => _loadNext(manual: true),
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.cloud,
      widget.store,
      widget.playback.deck,
      _accounts,
    ]),
    builder: (context, _) {
      final detail = _detail;
      return NeonDetailSwitch(
        detail: detail != null,
        child: detail == null
            ? _results(context)
            : widget.playlistDetail(detail, _closePlaylist),
      );
    },
  );

  Widget _results(BuildContext context) {
    final metrics = context.neonMetrics;
    final artist = _search.artist;
    final compact = metrics.keyboardVisible || metrics.isLowHeight;
    final controls = _inset(
      NeonSegmentedControl<_Kind>(
        segments: [
          NeonSegment(value: _Kind.songs, label: t('歌曲', 'Songs')),
          if (artist == null)
            NeonSegment(value: _Kind.artists, label: t('歌手', 'Artists')),
          NeonSegment(value: _Kind.albums, label: t('专辑', 'Albums')),
          if (artist == null)
            NeonSegment(value: _Kind.playlists, label: t('歌单', 'Playlists')),
        ],
        selected: _kind,
        onChanged: _selectMode,
      ),
      bottom: 10,
    );
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (artist != null)
            NeonPageHeader(
              title: artist.item.name,
              onBack: back,
              backTooltip: t('返回搜索', 'Back to search'),
            )
          else
            Padding(
              padding: EdgeInsets.fromLTRB(
                pad,
                compact ? 6 : 10,
                pad,
                compact ? 8 : 10,
              ),
              child: NeonSearchField(
                key: const ValueKey('mobile-search-field'),
                controller: _field,
                focusNode: widget.focus,
                onChanged: _change,
                onSubmitted: _submit,
                loading: _busy,
                hintText: _kind == _Kind.playlists
                    ? t('搜索歌单', 'Search playlists')
                    : t('搜索歌曲、歌手、专辑', 'Songs, artists, albums'),
              ),
            ),
          if (!compact) controls,
          Expanded(
            child: PageStorage(
              bucket: _search.scroll,
              child: NotificationListener<ScrollNotification>(
                onNotification: (event) {
                  if (event.depth == 0 &&
                      event.metrics.axis == Axis.vertical &&
                      event.metrics.extentAfter < 280 &&
                      event is ScrollUpdateNotification) {
                    _loadNext();
                  }
                  return false;
                },
                child: CustomScrollView(
                  key: PageStorageKey((_search, _kind, _filter, _search.album)),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    if (compact) SliverToBoxAdapter(child: controls),
                    if (_search.term.isEmpty)
                      SliverList.list(children: _empty())
                    else
                      ..._resultSlivers(),
                    SliverToBoxAdapter(
                      child: SizedBox(height: NeonDockInset.of(context) + 18),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
