import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../account_ui.dart';
import '../accounts.dart';
import '../app_language.dart';
import '../cloud_collection.dart';
import '../cloud_library.dart';
import '../cloud_playback.dart';
import '../collection_page.dart'
    show albumArtistName, albumDisplayName, artistDisplayName;
import '../collection_store.dart';
import '../design.dart';
import '../library.dart';
import '../playback.dart';
import '../representative_art.dart';
import '../sense/controller.dart';
import '../track_art.dart';
import '../unified_music.dart';
import 'library_actions.dart';
import 'library_collections.dart'
    show
        MobileLibraryCompactAction,
        MobileLibraryCompactBar,
        MobileLibraryRefreshButton,
        mobileCloudSourceLabel;
import 'library_local_mix.dart';
import 'neon.dart';

String _sortLabel(BuildContext context, LibraryOrder sort) => switch (sort) {
  LibraryOrder.defaultOrder => tr(context, '默认排序', 'Default'),
  LibraryOrder.title => tr(context, '按歌名', 'Title'),
  LibraryOrder.artist => tr(context, '按歌手', 'Artist'),
  LibraryOrder.album => tr(context, '按专辑', 'Album'),
  LibraryOrder.duration => tr(context, '按时长', 'Duration'),
};

/// Mobile Local Music list tab inside [MobileLibraryPage].
class MobileLocalMusicView extends StatefulWidget {
  const MobileLocalMusicView({
    required this.catalog,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.sense,
    required this.onImport,
    required this.onAccounts,
    required this.onRemove,
    required this.onSearch,
    required this.onPlayAll,
    required this.onShuffleAll,
    required this.onPlayAnchor,
    super.key,
  });

  final Catalog catalog;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final SenseController sense;
  final VoidCallback onImport;
  final VoidCallback onAccounts;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final VoidCallback onPlayAll;
  final VoidCallback onShuffleAll;
  final ValueChanged<LibraryTrack> onPlayAnchor;

  @override
  State<MobileLocalMusicView> createState() => _MobileLocalMusicViewState();
}

class _MobileLocalMusicViewState extends State<MobileLocalMusicView> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _showSearch = false;
  LibraryOrder get _sort => widget.catalog.order;

  @override
  void initState() {
    super.initState();
    if (widget.catalog.query.isNotEmpty) {
      _search.text = widget.catalog.query;
      _showSearch = true;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    final active = _showSearch || widget.catalog.query.isNotEmpty;
    if (active) {
      _search.clear();
      widget.catalog.filter('');
      _searchFocus.unfocus();
      setState(() => _showSearch = false);
      return;
    }
    setState(() => _showSearch = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showSearch) _searchFocus.requestFocus();
    });
  }

  Future<void> _openTools() async {
    final catalog = widget.catalog;
    await showNeonActionSheet(
      context,
      title: tr(context, '本地曲库工具', 'Local library tools'),
      actions: [
        NeonActionItem(
          label: tr(context, '本机选歌', 'Local picks'),
          icon: Icons.auto_awesome_motion_rounded,
          onTap: () =>
              unawaited(showMobileLocalMixSheet(context, widget.collections)),
        ),
        NeonActionItem(
          label: tr(context, '找相似', 'Similar'),
          icon: Icons.graphic_eq_rounded,
          onTap: () =>
              unawaited(showMobileLocalAudioSheet(context, widget.collections)),
        ),
        NeonActionItem(
          label: tr(context, '重新载入', 'Reload'),
          icon: Icons.refresh_rounded,
          onTap: catalog.loading || catalog.importing
              ? null
              : () => unawaited(
                  Future.wait([catalog.reload(), widget.collections.refresh()]),
                ),
        ),
      ],
    );
  }

  Future<void> _pickSort() async {
    await showNeonActionSheet(
      context,
      title: tr(context, '排序方式', 'Sort by'),
      actions: [
        for (final mode in LibraryOrder.values)
          NeonActionItem(
            label: _sortLabel(context, mode),
            icon: switch (mode) {
              LibraryOrder.defaultOrder => Icons.sort_rounded,
              LibraryOrder.title => Icons.sort_by_alpha_rounded,
              LibraryOrder.artist => Icons.person_outline_rounded,
              LibraryOrder.album => Icons.album_outlined,
              LibraryOrder.duration => Icons.schedule_rounded,
            },
            selected: mode == _sort,
            onTap: () => unawaited(widget.catalog.orderBy(mode)),
          ),
      ],
    );
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.extentAfter < 360 &&
        widget.catalog.hasMore &&
        !widget.catalog.loading) {
      unawaited(widget.catalog.reload(append: true));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final catalog = widget.catalog;
    final tracks = catalog.tracks;
    final searching = catalog.query.isNotEmpty;
    final total = searching
        ? catalog.matchCount
        : widget.collections.allTracks.isNotEmpty
        ? widget.collections.allTracks.length
        : catalog.matchCount;
    final hasAudioIndex = widget.collections.audio != null;
    final searchOpen = _showSearch || searching;

    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: RefreshIndicator(
        color: t.accent,
        backgroundColor: t.surfaceElevated,
        onRefresh: () async {
          await Future.wait([catalog.reload(), widget.collections.refresh()]);
        },
        child: CustomScrollView(
          key: const PageStorageKey('mobile-local-music'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (tracks.isNotEmpty || searchOpen)
              SliverToBoxAdapter(
                child: MobileLibraryCompactBar(
                  leading: [
                    if (tracks.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          Flexible(
                            child: MobileLibraryCompactAction(
                              key: const ValueKey('mobile-local-play-all'),
                              label: tr(context, '播放全部', 'Play all'),
                              icon: Icons.play_arrow_rounded,
                              onPressed: widget.onPlayAll,
                            ),
                          ),
                          NeonIconPill(
                            key: const ValueKey('mobile-local-shuffle'),
                            icon: Icons.shuffle_rounded,
                            filled: true,
                            size: 36,
                            iconSize: 18,
                            tooltip: tr(context, '随机播放', 'Shuffle'),
                            onPressed: widget.onShuffleAll,
                          ),
                        ],
                      ),
                  ],
                  trailing: [
                    NeonIconPill(
                      key: const ValueKey('mobile-local-search-toggle'),
                      icon: searchOpen
                          ? Icons.close_rounded
                          : Icons.search_rounded,
                      size: 36,
                      iconSize: 19,
                      active: searchOpen,
                      color: searchOpen ? t.accentInk : t.muted,
                      tooltip: searchOpen
                          ? tr(context, '关闭筛选', 'Close filter')
                          : tr(context, '筛选本地音乐', 'Filter local music'),
                      onPressed: _toggleSearch,
                    ),
                    if (catalog.canSort)
                      NeonIconPill(
                        key: const ValueKey('mobile-local-sort'),
                        icon: Icons.swap_vert_rounded,
                        size: 36,
                        iconSize: 19,
                        active: _sort != LibraryOrder.defaultOrder,
                        color: _sort != LibraryOrder.defaultOrder
                            ? t.accentInk
                            : t.muted,
                        tooltip: _sortLabel(context, _sort),
                        onPressed: _pickSort,
                      ),
                    if (hasAudioIndex)
                      NeonIconPill(
                        key: const ValueKey('mobile-local-more'),
                        icon: Icons.more_horiz_rounded,
                        size: 36,
                        iconSize: 20,
                        color: t.muted,
                        tooltip: tr(context, '更多工具', 'More tools'),
                        onPressed: () => unawaited(_openTools()),
                      )
                    else
                      MobileLibraryRefreshButton(
                        loading: catalog.loading || catalog.importing,
                        tooltip: tr(context, '重新载入', 'Reload'),
                        onPressed: () => unawaited(
                          Future.wait([
                            catalog.reload(),
                            widget.collections.refresh(),
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
            if (searchOpen || catalog.importing)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, 6),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      if (searchOpen)
                        NeonSearchField(
                          controller: _search,
                          focusNode: _searchFocus,
                          hintText: tr(
                            context,
                            '筛选本地歌曲、歌手或专辑',
                            'Filter local songs, artists, or albums',
                          ),
                          loading: catalog.loading && searching,
                          onChanged: catalog.filter,
                          onClear: () => catalog.filter(''),
                        ),
                      if (searching && total != null && total > 0)
                        Text(
                          tr(context, '匹配 $total 首', '$total matches'),
                          style: NeonTypography.tabularCaption(t),
                        ),
                      if (catalog.importing)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: t.surface,
                            borderRadius: NeonRadius.card,
                            border: Border.all(color: t.hairline, width: 0.8),
                          ),
                          child: Row(
                            spacing: 10,
                            children: [
                              if (!NeonMotion.reduced(context))
                                SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: t.accent,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.download_rounded,
                                  size: 17,
                                  color: t.accentInk,
                                ),
                              Expanded(
                                child: Text(
                                  tr(
                                    context,
                                    '正在导入本地音乐…',
                                    'Importing local music…',
                                  ),
                                  style: NeonTypography.bodySmall(t)
                                      .copyWith(color: t.ink),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (catalog.error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomInset),
                  child: NeonEmptyState(
                    icon: Icons.error_outline_rounded,
                    title: tr(context, '无法读取本地曲库', 'Could not load library'),
                    description: catalog.error!,
                    primaryLabel: tr(context, '重试', 'Retry'),
                    primaryIcon: Icons.refresh_rounded,
                    onPrimary: () => unawaited(catalog.reload()),
                  ),
                ),
              )
            else if (tracks.isEmpty && catalog.loading)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomInset),
                  child: Center(
                    child: NeonMotion.reduced(context)
                        ? Icon(
                            Icons.hourglass_top_rounded,
                            color: t.accentInk,
                            size: 28,
                          )
                        : CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: t.accent,
                          ),
                  ),
                ),
              )
            else if (tracks.isEmpty && searching)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomInset),
                  child: NeonEmptyState(
                    icon: Icons.search_off_rounded,
                    title: tr(context, '没有匹配的歌曲', 'No matching songs'),
                    description: '',
                    primaryLabel: tr(context, '清除筛选', 'Clear filter'),
                    onPrimary: () {
                      _search.clear();
                      catalog.filter('');
                    },
                  ),
                ),
              )
            else if (tracks.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomInset),
                  child: NeonEmptyState(
                    icon: Icons.library_music_rounded,
                    title: tr(context, '还没有本地音乐', 'No local music'),
                    description: tr(
                      context,
                      '导入本机音频离线听，或连接音乐平台。',
                      'Import local audio, or connect an account.',
                    ),
                    primaryLabel: catalog.importing
                        ? tr(context, '正在导入…', 'Importing…')
                        : tr(context, '导入本地音乐', 'Import local music'),
                    primaryIcon: Icons.add_rounded,
                    onPrimary: catalog.importing ? null : widget.onImport,
                    secondaryLabel: tr(context, '连接音乐平台', 'Connect accounts'),
                    secondaryIcon: Icons.cloud_outlined,
                    onSecondary: widget.onAccounts,
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 2, pad, bottomInset),
                sliver: SliverList.builder(
                  itemCount: tracks.length + (catalog.hasMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == tracks.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Center(
                          child: NeonPillButton(
                            label: catalog.loading
                                ? tr(context, '载入中…', 'Loading…')
                                : tr(context, '加载更多', 'Load more'),
                            tone: NeonButtonTone.secondary,
                            compact: true,
                            loading: catalog.loading,
                            onPressed: catalog.loading
                                ? null
                                : () => unawaited(catalog.reload(append: true)),
                          ),
                        ),
                      );
                    }
                    final track = tracks[index];
                    final isCurrent = widget.deck.current?.path == track.path;
                    final artist = track.artist.trim().isEmpty
                        ? tr(context, '未知艺术家', 'Unknown artist')
                        : track.artist.trim();
                    final subtitle = [
                      artist,
                      if (track.album.trim().isNotEmpty &&
                          track.album.trim() != track.title.trim())
                        track.album.trim(),
                    ].join(' · ');

                    void openMenu() => unawaited(
                      showMobileTrackActions(
                        context,
                        track: track,
                        collections: widget.collections,
                        deck: widget.deck,
                        cloudLibrary: widget.cloudLibrary,
                        cloudPlayback: widget.cloudPlayback,
                        sense: widget.sense,
                        onRemove: widget.onRemove,
                        onSearch: widget.onSearch,
                      ),
                    );

                    return NeonSwipeActionTile(
                      key: ValueKey('mob_local_${track.path}'),
                      startActionIcon: Icons.queue_play_next_rounded,
                      startActionLabel: tr(context, '下一首播', 'Play next'),
                      onStartAction: () => unawaited(
                        mobileGuard(context, () async {
                          await widget.deck.playNext(track);
                          if (context.mounted) {
                            showNeonToast(
                              context,
                              tr(
                                context,
                                '已加入下一首播放 · ${track.title}',
                                'Playing next · ${track.title}',
                              ),
                              tone: NeonNoticeTone.success,
                            );
                          }
                        }),
                      ),
                      child: NeonTrackTile(
                        title: track.title,
                        subtitle: subtitle,
                        artwork: TrackArt(
                          track: track,
                          size: 48,
                          showBadge: false,
                        ),
                        artworkSeed: track.path.hashCode,
                        durationText: track.durationMs > 0
                            ? clockText(
                                Duration(milliseconds: track.durationMs),
                              )
                            : null,
                        isCurrent: isCurrent,
                        isPlaying: isCurrent && widget.deck.playing,
                        position: widget.deck.position,
                        isFavorite: widget.collections.isFavorite(track),
                        favoriteTooltip: widget.collections.isFavorite(track)
                            ? tr(context, '取消收藏', 'Remove from favorites')
                            : tr(context, '收藏', 'Add to favorites'),
                        onToggleFavorite: () => unawaited(
                          mobileGuard(
                            context,
                            () => widget.collections.toggleFavorite(track),
                          ),
                        ),
                        moreTooltip: tr(context, '更多操作', 'More actions'),
                        onMore: openMenu,
                        onLongPress: openMenu,
                        onTap: () {
                          if (isCurrent) {
                            unawaited(mobileGuard(context, widget.deck.toggle));
                          } else {
                            widget.onPlayAnchor(track);
                          }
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
}

/// Mobile Albums responsive grid view.
class MobileAlbumsView extends StatefulWidget {
  const MobileAlbumsView({
    required this.collections,
    required this.onImport,
    required this.onOpenAlbum,
    required this.onPlayTracks,
    super.key,
  });

  final CollectionStore collections;
  final VoidCallback onImport;
  final ValueChanged<String> onOpenAlbum;
  final Future<void> Function(List<LibraryTrack> tracks, int start)
  onPlayTracks;

  @override
  State<MobileAlbumsView> createState() => _MobileAlbumsViewState();
}

class _MobileAlbumsViewState extends State<MobileAlbumsView> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';
  bool _showSearch = false;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    if (_showSearch || _query.isNotEmpty) {
      _search.clear();
      _searchFocus.unfocus();
      setState(() {
        _showSearch = false;
        _query = '';
      });
      return;
    }
    setState(() => _showSearch = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showSearch) _searchFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final albums = widget.collections.albums;
    final q = _query.trim().toLowerCase();
    final entries = albums.entries.where((entry) {
      if (q.isEmpty) return true;
      return albumDisplayName(entry.value).toLowerCase().contains(q) ||
          albumArtistName(entry.value).toLowerCase().contains(q);
    }).toList();
    final searchOpen = _showSearch || _query.isNotEmpty;
    final showBar = albums.length > 4 || searchOpen;

    return CustomScrollView(
      key: const PageStorageKey('mobile-albums-grid'),
      slivers: [
        if (showBar)
          SliverToBoxAdapter(
            child: MobileLibraryCompactBar(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, 4),
              leading: [
                Text(
                  q.isNotEmpty
                      ? tr(
                          context,
                          '匹配 ${entries.length} 张专辑',
                          '${entries.length} matches',
                        )
                      : tr(
                          context,
                          '${albums.length} 张专辑',
                          englishCount(albums.length, 'album'),
                        ),
                  style: NeonTypography.tabularCaption(t),
                ),
              ],
              trailing: [
                NeonIconPill(
                  key: const ValueKey('mobile-albums-search-toggle'),
                  icon: searchOpen ? Icons.close_rounded : Icons.search_rounded,
                  size: 36,
                  iconSize: 19,
                  active: searchOpen,
                  color: searchOpen ? t.accentInk : t.muted,
                  tooltip: searchOpen
                      ? tr(context, '关闭筛选', 'Close filter')
                      : tr(context, '筛选专辑或歌手', 'Filter albums or artists'),
                  onPressed: _toggleSearch,
                ),
              ],
            ),
          ),
        if (searchOpen)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 8),
            sliver: SliverToBoxAdapter(
              child: NeonSearchField(
                controller: _search,
                focusNode: _searchFocus,
                hintText: tr(context, '筛选专辑或歌手', 'Filter albums or artists'),
                onChanged: (v) => setState(() => _query = v),
                onClear: () => setState(() => _query = ''),
              ),
            ),
          ),
        if (albums.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: NeonEmptyState(
                icon: Icons.album_outlined,
                title: tr(context, '还没有专辑', 'No albums yet'),
                description: '',
                primaryLabel: tr(context, '导入本地音乐', 'Import music'),
                primaryIcon: Icons.add_rounded,
                onPrimary: widget.onImport,
              ),
            ),
          )
        else if (entries.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: NeonEmptyState(
                icon: Icons.search_off_rounded,
                title: tr(context, '没有匹配的专辑', 'No matching albums'),
                description: '',
                primaryLabel: tr(context, '清除筛选', 'Clear filter'),
                onPrimary: () {
                  _search.clear();
                  setState(() => _query = '');
                },
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 6, pad, bottomInset),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                final cols = metrics.gridColumns;
                const spacing = 12.0;
                final tileWidth = math.max(
                  110.0,
                  (constraints.crossAxisExtent - spacing * (cols - 1)) / cols,
                );
                final textHeight =
                    MediaQuery.textScalerOf(context).scale(14) * 3.7 + 20;
                return SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: spacing,
                    mainAxisExtent: tileWidth + textHeight,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) {
                    final entry = entries[i];
                    final tracks = entry.value;
                    final title = albumDisplayName(tracks);
                    return NeonShelfCard(
                      key: ValueKey('mob_alb_${entry.key}'),
                      width: tileWidth,
                      title: title,
                      subtitle: albumArtistName(tracks),
                      artwork: RepresentativeArt(
                        tracks: tracks,
                        size: tileWidth,
                        elevated: false,
                      ),
                      artworkSeed: entry.key.hashCode,
                      quickPlayTooltip: tr(context, '播放专辑', 'Play album'),
                      onQuickPlay: () => unawaited(
                        mobileGuard(
                          context,
                          () => widget.onPlayTracks(tracks, 0),
                        ),
                      ),
                      onTap: () => widget.onOpenAlbum(entry.key),
                    );
                  },
                );
              },
            ),
          ),
      ],
    );
  }
}

/// Mobile Album detail page with hero artwork and track list.
class MobileAlbumDetailView extends StatelessWidget {
  const MobileAlbumDetailView({
    required this.albumKey,
    required this.tracks,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.sense,
    required this.onBack,
    required this.onRemove,
    required this.onSearch,
    required this.onPlayTracks,
    required this.onShuffleTracks,
    this.onOpenArtist,
    super.key,
  });

  final String albumKey;
  final List<LibraryTrack> tracks;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final SenseController sense;
  final VoidCallback onBack;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final Future<void> Function(List<LibraryTrack> tracks, int start)
  onPlayTracks;
  final Future<void> Function(List<LibraryTrack> tracks) onShuffleTracks;
  final ValueChanged<String>? onOpenArtist;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final title = albumDisplayName(tracks);
    final artist = albumArtistName(tracks);
    final artistKey = tracks.isEmpty ? '' : tracks.first.artist.trim();
    final duration = formatMobileLibraryDuration(context, tracks);
    final artSize = metrics.isCompact ? 92.0 : 112.0;

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        key: ValueKey('mob_album_detail_$albumKey'),
        slivers: [
          SliverToBoxAdapter(
            child: NeonPageHeader(
              title: '',
              onBack: onBack,
              backTooltip: tr(context, '返回专辑', 'Back to albums'),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 2, pad, 14),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    spacing: 14,
                    children: [
                      NeonArtwork(
                        image: RepresentativeArt(
                          tracks: tracks,
                          size: artSize,
                          elevated: false,
                        ),
                        seed: albumKey.hashCode,
                        size: artSize,
                        radius: 16,
                        elevated: true,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 5,
                          children: [
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: NeonTypography.titleLarge(
                                t,
                                compact: metrics.isCompact,
                              ),
                            ),
                            NeonPress(
                              onTap: artistKey.isEmpty
                                  ? null
                                  : () {
                                      if (onOpenArtist != null &&
                                          collections.artists.containsKey(
                                            artistKey,
                                          )) {
                                        onOpenArtist!(artistKey);
                                      } else {
                                        onSearch(artistKey, true);
                                      }
                                    },
                              child: Text(
                                artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NeonTypography.labelLarge(t)
                                    .copyWith(color: t.accentInk),
                              ),
                            ),
                            Text(
                              [
                                tr(
                                  context,
                                  '${tracks.length} 首',
                                  englishCount(tracks.length, 'track'),
                                ),
                                if (duration.isNotEmpty) duration,
                              ].join(' · '),
                              style: NeonTypography.bodySmall(t),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      MobileLibraryCompactAction(
                        label: tr(context, '播放全部', 'Play all'),
                        icon: Icons.play_arrow_rounded,
                        onPressed: () => unawaited(
                          mobileGuard(context, () => onPlayTracks(tracks, 0)),
                        ),
                      ),
                      NeonIconPill(
                        icon: Icons.shuffle_rounded,
                        filled: true,
                        size: 36,
                        iconSize: 18,
                        tooltip: tr(context, '随机播放', 'Shuffle'),
                        onPressed: () => unawaited(
                          mobileGuard(context, () => onShuffleTracks(tracks)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, bottomInset),
            sliver: SliverList.builder(
              itemCount: tracks.length,
              itemBuilder: (context, i) {
                final track = tracks[i];
                final isCurrent = deck.current?.path == track.path;
                void openMenu() => unawaited(
                  showMobileTrackActions(
                    context,
                    track: track,
                    collections: collections,
                    deck: deck,
                    cloudLibrary: cloudLibrary,
                    cloudPlayback: cloudPlayback,
                    sense: sense,
                    onRemove: onRemove,
                    onSearch: onSearch,
                  ),
                );
                return NeonSwipeActionTile(
                  key: ValueKey('mob_alb_row_${track.path}'),
                  startActionIcon: Icons.queue_play_next_rounded,
                  startActionLabel: tr(context, '下一首播', 'Play next'),
                  onStartAction: () => unawaited(
                    mobileGuard(context, () async {
                      await deck.playNext(track);
                      if (context.mounted) {
                        showNeonToast(
                          context,
                          tr(
                            context,
                            '已加入下一首播放 · ${track.title}',
                            'Playing next · ${track.title}',
                          ),
                          tone: NeonNoticeTone.success,
                        );
                      }
                    }),
                  ),
                  child: NeonTrackTile(
                    title: track.title,
                    subtitle: [
                      [
                        if (track.discNumber case final disc?) '$disc',
                        '${track.trackNumber ?? i + 1}'.padLeft(2, '0'),
                      ].join('–'),
                      if (track.artist.trim().isNotEmpty &&
                          track.artist.trim() != artist)
                        track.artist.trim(),
                    ].join(' · '),
                    artwork: TrackArt(track: track, size: 48, showBadge: false),
                    artworkSeed: track.path.hashCode,
                    durationText: track.durationMs > 0
                        ? clockText(Duration(milliseconds: track.durationMs))
                        : null,
                    isCurrent: isCurrent,
                    isPlaying: isCurrent && deck.playing,
                    position: deck.position,
                    isFavorite: collections.isFavorite(track),
                    onToggleFavorite: () => unawaited(
                      mobileGuard(
                        context,
                        () => collections.toggleFavorite(track),
                      ),
                    ),
                    onMore: openMenu,
                    onLongPress: openMenu,
                    onTap: () => unawaited(
                      mobileGuard(
                        context,
                        () =>
                            isCurrent ? deck.toggle() : onPlayTracks(tracks, i),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Mobile Artists list view (representative circular art, name, track & album counts).
class MobileArtistsView extends StatefulWidget {
  const MobileArtistsView({
    required this.collections,
    required this.onImport,
    required this.onOpenArtist,
    required this.onPlayTracks,
    super.key,
  });

  final CollectionStore collections;
  final VoidCallback onImport;
  final ValueChanged<String> onOpenArtist;
  final Future<void> Function(List<LibraryTrack> tracks, int start)
  onPlayTracks;

  @override
  State<MobileArtistsView> createState() => _MobileArtistsViewState();
}

class _MobileArtistsViewState extends State<MobileArtistsView> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';
  bool _showSearch = false;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    if (_showSearch || _query.isNotEmpty) {
      _search.clear();
      _searchFocus.unfocus();
      setState(() {
        _showSearch = false;
        _query = '';
      });
      return;
    }
    setState(() => _showSearch = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showSearch) _searchFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final artists = widget.collections.artists;
    final q = _query.trim().toLowerCase();
    final entries = artists.entries.where((entry) {
      if (q.isEmpty) return true;
      return artistDisplayName(entry.key).toLowerCase().contains(q);
    }).toList();
    final searchOpen = _showSearch || _query.isNotEmpty;
    final showBar = artists.length > 4 || searchOpen;

    return CustomScrollView(
      key: const PageStorageKey('mobile-artists-list'),
      slivers: [
        if (showBar)
          SliverToBoxAdapter(
            child: MobileLibraryCompactBar(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, 4),
              leading: [
                Text(
                  q.isNotEmpty
                      ? tr(
                          context,
                          '匹配 ${entries.length} 位歌手',
                          '${entries.length} matches',
                        )
                      : tr(
                          context,
                          '${artists.length} 位歌手',
                          englishCount(artists.length, 'artist'),
                        ),
                  style: NeonTypography.tabularCaption(t),
                ),
              ],
              trailing: [
                NeonIconPill(
                  key: const ValueKey('mobile-artists-search-toggle'),
                  icon: searchOpen ? Icons.close_rounded : Icons.search_rounded,
                  size: 36,
                  iconSize: 19,
                  active: searchOpen,
                  color: searchOpen ? t.accentInk : t.muted,
                  tooltip: searchOpen
                      ? tr(context, '关闭筛选', 'Close filter')
                      : tr(context, '筛选歌手名称', 'Filter artists'),
                  onPressed: _toggleSearch,
                ),
              ],
            ),
          ),
        if (searchOpen)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 8),
            sliver: SliverToBoxAdapter(
              child: NeonSearchField(
                controller: _search,
                focusNode: _searchFocus,
                hintText: tr(context, '筛选歌手名称', 'Filter artists'),
                onChanged: (v) => setState(() => _query = v),
                onClear: () => setState(() => _query = ''),
              ),
            ),
          ),
        if (artists.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: NeonEmptyState(
                icon: Icons.person_outline_rounded,
                title: tr(context, '还没有歌手', 'No artists yet'),
                description: '',
                primaryLabel: tr(context, '导入本地音乐', 'Import music'),
                primaryIcon: Icons.add_rounded,
                onPrimary: widget.onImport,
              ),
            ),
          )
        else if (entries.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: NeonEmptyState(
                icon: Icons.search_off_rounded,
                title: tr(context, '没有匹配的歌手', 'No matching artists'),
                description: '',
                primaryLabel: tr(context, '清除筛选', 'Clear filter'),
                onPrimary: () {
                  _search.clear();
                  setState(() => _query = '');
                },
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 4, pad, bottomInset),
            sliver: SliverList.separated(
              itemCount: entries.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 0.7, indent: 68, color: t.hairline),
              itemBuilder: (context, i) {
                final entry = entries[i];
                final tracks = entry.value;
                final albumCount = {
                  for (final track in tracks) CollectionStore.albumKey(track),
                }.length;
                final name = artistDisplayName(entry.key);
                return NeonPress(
                  key: ValueKey('mob_art_${entry.key}'),
                  onTap: () => widget.onOpenArtist(entry.key),
                  pressedScale: 0.99,
                  haptic: NeonHapticKind.selection,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      spacing: 12,
                      children: [
                        RepresentativeArt(
                          tracks: tracks,
                          size: 50,
                          circular: true,
                          elevated: false,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NeonTypography.bodyLarge(t),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  tr(
                                    context,
                                    '${tracks.length} 首',
                                    englishCount(tracks.length, 'track'),
                                  ),
                                  if (albumCount > 1)
                                    tr(
                                      context,
                                      '$albumCount 张专辑',
                                      englishCount(albumCount, 'album'),
                                    ),
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NeonTypography.bodySmall(t),
                              ),
                            ],
                          ),
                        ),
                        NeonIconPill(
                          icon: Icons.play_arrow_rounded,
                          filled: true,
                          size: 38,
                          iconSize: 20,
                          tooltip: tr(context, '播放歌手歌曲', 'Play artist'),
                          onPressed: () => unawaited(
                            mobileGuard(
                              context,
                              () => widget.onPlayTracks(tracks, 0),
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: t.subtle,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// Mobile Artist detail page with album shelf and track list.
class MobileArtistDetailView extends StatelessWidget {
  const MobileArtistDetailView({
    required this.artistKey,
    required this.tracks,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.sense,
    required this.onBack,
    required this.onOpenAlbum,
    required this.onRemove,
    required this.onSearch,
    required this.onPlayTracks,
    required this.onShuffleTracks,
    super.key,
  });

  final String artistKey;
  final List<LibraryTrack> tracks;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final SenseController sense;
  final VoidCallback onBack;
  final ValueChanged<String> onOpenAlbum;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final Future<void> Function(List<LibraryTrack> tracks, int start)
  onPlayTracks;
  final Future<void> Function(List<LibraryTrack> tracks) onShuffleTracks;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final name = artistDisplayName(artistKey);
    final duration = formatMobileLibraryDuration(context, tracks);
    final byAlbum = <String, List<LibraryTrack>>{};
    for (final track in tracks) {
      (byAlbum[CollectionStore.albumKey(track)] ??= []).add(track);
    }
    final artSize = metrics.isCompact ? 80.0 : 96.0;

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        key: ValueKey('mob_artist_detail_$artistKey'),
        slivers: [
          SliverToBoxAdapter(
            child: NeonPageHeader(
              title: '',
              onBack: onBack,
              backTooltip: tr(context, '返回歌手', 'Back to artists'),
              actions: [
                if (artistKey.trim().isNotEmpty)
                  NeonIconPill(
                    icon: Icons.search_rounded,
                    tooltip: tr(context, '跨源搜索', 'Search all'),
                    onPressed: () => onSearch(artistKey.trim(), true),
                  ),
              ],
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 2, pad, 12),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  Row(
                    spacing: 14,
                    children: [
                      RepresentativeArt(
                        tracks: tracks,
                        size: artSize,
                        circular: true,
                        elevated: true,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 5,
                          children: [
                            Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: NeonTypography.titleLarge(
                                t,
                                compact: metrics.isCompact,
                              ),
                            ),
                            Text(
                              [
                                tr(
                                  context,
                                  '${tracks.length} 首',
                                  englishCount(tracks.length, 'track'),
                                ),
                                if (byAlbum.length > 1)
                                  tr(
                                    context,
                                    '${byAlbum.length} 张专辑',
                                    englishCount(byAlbum.length, 'album'),
                                  ),
                                if (duration.isNotEmpty) duration,
                              ].join(' · '),
                              style: NeonTypography.bodySmall(t),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      MobileLibraryCompactAction(
                        label: tr(context, '播放全部', 'Play all'),
                        icon: Icons.play_arrow_rounded,
                        onPressed: () => unawaited(
                          mobileGuard(context, () => onPlayTracks(tracks, 0)),
                        ),
                      ),
                      NeonIconPill(
                        icon: Icons.shuffle_rounded,
                        filled: true,
                        size: 36,
                        iconSize: 18,
                        tooltip: tr(context, '随机播放', 'Shuffle'),
                        onPressed: () => unawaited(
                          mobileGuard(context, () => onShuffleTracks(tracks)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (byAlbum.length > 1) ...[
            SliverToBoxAdapter(
              child: NeonSectionHeader(
                title: tr(context, '专辑', 'Albums'),
                countLabel: '${byAlbum.length}',
              ),
            ),
            SliverToBoxAdapter(
              child: NeonHorizontalShelf(
                children: [
                  for (final entry in byAlbum.entries)
                    NeonShelfCard(
                      width: 132,
                      title: albumDisplayName(entry.value),
                      subtitle: tr(
                        context,
                        '${entry.value.length} 首',
                        englishCount(entry.value.length, 'track'),
                      ),
                      artwork: RepresentativeArt(
                        tracks: entry.value,
                        size: 132,
                        elevated: false,
                      ),
                      artworkSeed: entry.key.hashCode,
                      onQuickPlay: () => unawaited(
                        mobileGuard(
                          context,
                          () => onPlayTracks(entry.value, 0),
                        ),
                      ),
                      onTap: () => onOpenAlbum(entry.key),
                    ),
                ],
              ),
            ),
          ],
          SliverToBoxAdapter(
            child: NeonSectionHeader(
              title: tr(context, '全部歌曲', 'All songs'),
              countLabel: '${tracks.length}',
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, bottomInset),
            sliver: SliverList.builder(
              itemCount: tracks.length,
              itemBuilder: (context, i) {
                final track = tracks[i];
                final isCurrent = deck.current?.path == track.path;
                void openMenu() => unawaited(
                  showMobileTrackActions(
                    context,
                    track: track,
                    collections: collections,
                    deck: deck,
                    cloudLibrary: cloudLibrary,
                    cloudPlayback: cloudPlayback,
                    sense: sense,
                    onRemove: onRemove,
                    onSearch: onSearch,
                  ),
                );
                return NeonSwipeActionTile(
                  key: ValueKey('mob_art_row_${track.path}'),
                  startActionIcon: Icons.queue_play_next_rounded,
                  startActionLabel: tr(context, '下一首播', 'Play next'),
                  onStartAction: () => unawaited(
                    mobileGuard(context, () async {
                      await deck.playNext(track);
                      if (context.mounted) {
                        showNeonToast(
                          context,
                          tr(
                            context,
                            '已加入下一首播放 · ${track.title}',
                            'Playing next · ${track.title}',
                          ),
                          tone: NeonNoticeTone.success,
                        );
                      }
                    }),
                  ),
                  child: NeonTrackTile(
                    title: track.title,
                    subtitle: track.album.trim().isEmpty
                        ? tr(context, '未知专辑', 'Unknown album')
                        : track.album.trim(),
                    artwork: TrackArt(track: track, size: 48, showBadge: false),
                    artworkSeed: track.path.hashCode,
                    durationText: track.durationMs > 0
                        ? clockText(Duration(milliseconds: track.durationMs))
                        : null,
                    isCurrent: isCurrent,
                    isPlaying: isCurrent && deck.playing,
                    position: deck.position,
                    isFavorite: collections.isFavorite(track),
                    onToggleFavorite: () => unawaited(
                      mobileGuard(
                        context,
                        () => collections.toggleFavorite(track),
                      ),
                    ),
                    onMore: openMenu,
                    onLongPress: openMenu,
                    onTap: () => unawaited(
                      mobileGuard(
                        context,
                        () =>
                            isCurrent ? deck.toggle() : onPlayTracks(tracks, i),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Mobile Recently Played (History) view supporting mixed local & cloud tracks,
/// swipe-to-remove, clear-history confirmation, and disabled-history guidance.
class MobileHistoryView extends StatelessWidget {
  const MobileHistoryView({
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.accounts,
    required this.sense,
    required this.loadOriginalCovers,
    required this.bufferingKey,
    required this.favoriteBusyKeys,
    required this.onSettings,
    required this.onRemove,
    required this.onSearch,
    required this.onPlayRows,
    required this.onToggleCloudFavorite,
    required this.onPlayExternal,
    super.key,
  });

  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final AccountController accounts;
  final SenseController sense;
  final bool loadOriginalCovers;
  final String? bufferingKey;
  final Set<String> favoriteBusyKeys;
  final VoidCallback onSettings;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final Future<void> Function(
    List<MusicRow> rows,
    int start, {
    bool pickedTrack,
  })
  onPlayRows;
  final Future<void> Function(CloudMusicRow row, bool currentlyLiked)
  onToggleCloudFavorite;
  final Future<void> Function(CloudMusicRow row) onPlayExternal;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final history = collections.historyRows;
    final enabled = collections.historyEnabled;

    return CustomScrollView(
      key: const PageStorageKey('mobile-history-list'),
      slivers: [
        if (!enabled)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 6),
            sliver: SliverToBoxAdapter(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: t.warningSoft,
                  borderRadius: NeonRadius.card,
                  border: Border.all(
                    color: t.warning.withValues(alpha: .34),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  spacing: 10,
                  children: [
                    Icon(
                      Icons.history_toggle_off_rounded,
                      size: 19,
                      color: t.warning,
                    ),
                    Expanded(
                      child: Text(
                        tr(context, '播放历史已暂停', 'Playback history is paused'),
                        style: NeonTypography.bodySmall(t)
                            .copyWith(color: t.ink),
                      ),
                    ),
                    NeonPillButton(
                      label: tr(context, '去设置', 'Settings'),
                      tone: NeonButtonTone.secondary,
                      compact: true,
                      onPressed: onSettings,
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (history.isNotEmpty)
          SliverToBoxAdapter(
            child: MobileLibraryCompactBar(
              leading: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 10,
                  children: [
                    Flexible(
                      child: MobileLibraryCompactAction(
                        label: tr(context, '播放全部', 'Play all'),
                        icon: Icons.play_arrow_rounded,
                        onPressed: () => unawaited(
                          onPlayRows(history, 0, pickedTrack: false),
                        ),
                      ),
                    ),
                    Text(
                      tr(
                        context,
                        '${history.length} 首',
                        englishCount(history.length, 'track'),
                      ),
                      style: NeonTypography.tabularCaption(t),
                    ),
                  ],
                ),
              ],
              trailing: [
                NeonIconPill(
                  key: const ValueKey('mobile-clear-history'),
                  icon: Icons.delete_sweep_outlined,
                  size: 36,
                  iconSize: 19,
                  color: t.muted,
                  tooltip: tr(context, '清空历史', 'Clear history'),
                  onPressed: () => unawaited(
                    confirmMobileClearHistory(context, collections, sense),
                  ),
                ),
              ],
            ),
          ),
        if (history.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: NeonEmptyState(
                icon: Icons.history_rounded,
                title: enabled
                    ? tr(context, '暂无最近播放', 'No recent plays')
                    : tr(context, '播放历史已关闭', 'Listening history is off'),
                description: '',
                primaryLabel: !enabled
                    ? tr(context, '去设置开启', 'Open Settings')
                    : null,
                primaryIcon: !enabled ? Icons.settings_outlined : null,
                onPrimary: !enabled ? onSettings : null,
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, bottomInset),
            sliver: SliverList.builder(
              itemCount: history.length,
              itemBuilder: (context, index) {
                final row = history[index];
                final active = cloudPlayback.matchesRow(row, deck.current);
                Future<void> removeOne() async {
                  await collections.removeHistoryRow(row);
                  if (context.mounted) {
                    showNeonToast(
                      context,
                      tr(context, '已删除此条播放记录', 'Removed from history'),
                    );
                  }
                }

                if (row is LocalMusicRow) {
                  final track = row.track;
                  void openMenu() => unawaited(
                    showMobileTrackActions(
                      context,
                      track: track,
                      collections: collections,
                      deck: deck,
                      cloudLibrary: cloudLibrary,
                      cloudPlayback: cloudPlayback,
                      sense: sense,
                      onRemove: onRemove,
                      onSearch: onSearch,
                      onRemoveFromHistory: removeOne,
                    ),
                  );
                  return NeonSwipeActionTile(
                    key: ValueKey('mob_hist_${row.key}'),
                    startActionIcon: Icons.queue_play_next_rounded,
                    startActionLabel: tr(context, '下一首播', 'Play next'),
                    onStartAction: () => unawaited(
                      mobileGuard(context, () async {
                        await deck.playNext(track);
                        if (context.mounted) {
                          showNeonToast(
                            context,
                            tr(
                              context,
                              '已加入下一首播放 · ${track.title}',
                              'Playing next · ${track.title}',
                            ),
                            tone: NeonNoticeTone.success,
                          );
                        }
                      }),
                    ),
                    endActionIcon: Icons.delete_outline_rounded,
                    endActionLabel: tr(context, '删除', 'Delete'),
                    onEndAction: () =>
                        unawaited(mobileGuard(context, removeOne)),
                    child: NeonTrackTile(
                      title: track.title,
                      subtitle: track.artist.trim().isEmpty
                          ? tr(context, '未知艺术家', 'Unknown artist')
                          : track.artist.trim(),
                      artwork: TrackArt(
                        track: track,
                        size: 48,
                        showBadge: false,
                      ),
                      artworkSeed: track.path.hashCode,
                      durationText: track.durationMs > 0
                          ? clockText(Duration(milliseconds: track.durationMs))
                          : null,
                      isCurrent: active,
                      isPlaying: active && deck.playing,
                      position: deck.position,
                      isFavorite: collections.isFavorite(track),
                      onToggleFavorite: () => unawaited(
                        mobileGuard(
                          context,
                          () => collections.toggleFavorite(track),
                        ),
                      ),
                      onMore: openMenu,
                      onLongPress: openMenu,
                      onTap: () => unawaited(
                        active
                            ? mobileGuard(context, deck.toggle)
                            : onPlayRows(history, index, pickedTrack: true),
                      ),
                    ),
                  );
                }

                final cloudRow = row as CloudMusicRow;
                final item = cloudRow.item;
                final source = cloudRow.source;
                final canStream = cloudPlayback.canPlay(source);
                final canExternal =
                    !canStream &&
                    canCloudSourceControlPlayback(accounts, source);
                final bookmark = collections.canBookmark(cloudRow);
                final favPage = cloudLibrary.page(
                  CloudSection.favorites,
                  source,
                );
                final isFavorite = bookmark
                    ? collections.bookmarked(cloudRow)
                    : favPage.items.any((e) => e.id == item.id);
                final canFav =
                    bookmark ||
                    (favPage.loaded && source.canFavorite(accounts));
                final isBuffering = bufferingKey == cloudRow.key;

                void openMenu() => unawaited(
                  showMobileTrackActions(
                    context,
                    track: LibraryTrack(
                      path: cloudRow.key,
                      title: item.name,
                      artist: item.subtitle,
                      album: item.album,
                      durationMs: item.durationMs,
                    ),
                    cloudRow: cloudRow,
                    collections: collections,
                    deck: deck,
                    cloudLibrary: cloudLibrary,
                    cloudPlayback: cloudPlayback,
                    sense: sense,
                    onRemove: onRemove,
                    onSearch: onSearch,
                    onRemoveFromHistory: removeOne,
                    loadOriginalCovers: loadOriginalCovers,
                  ),
                );

                return NeonSwipeActionTile(
                  key: ValueKey('mob_hist_${cloudRow.key}'),
                  startActionIcon: canStream
                      ? Icons.queue_play_next_rounded
                      : null,
                  startActionLabel: canStream
                      ? tr(context, '下一首播', 'Play next')
                      : null,
                  onStartAction: canStream
                      ? () => unawaited(
                          mobileGuard(context, () async {
                            await cloudPlayback.playNextRow(cloudRow);
                            if (context.mounted) {
                              showNeonToast(
                                context,
                                tr(
                                  context,
                                  '已加入下一首播放 · ${item.name}',
                                  'Playing next · ${item.name}',
                                ),
                                tone: NeonNoticeTone.success,
                              );
                            }
                          }),
                        )
                      : null,
                  endActionIcon: Icons.delete_outline_rounded,
                  endActionLabel: tr(context, '删除', 'Delete'),
                  onEndAction: () => unawaited(mobileGuard(context, removeOne)),
                  child: NeonTrackTile(
                    title: item.name,
                    subtitle: item.subtitle.trim().isEmpty
                        ? mobileCloudSourceLabel(context, source)
                        : item.subtitle.trim(),
                    artwork: CloudPlaylistArt(
                      seed: cloudRow.key.hashCode,
                      platform: source.platform,
                      coverUrl: item.coverUrl,
                      loadOriginal: loadOriginalCovers,
                      size: 48,
                      showBadge: false,
                    ),
                    artworkSeed: cloudRow.key.hashCode,
                    titleBadge: AccountPlatformIcon(
                      platform: source.platform,
                      size: 15,
                    ),
                    durationText: item.durationMs > 0
                        ? clockText(Duration(milliseconds: item.durationMs))
                        : null,
                    isCurrent: active && canStream,
                    isPlaying: active && canStream && deck.playing,
                    position: deck.position,
                    isFavorite: isFavorite,
                    favoriteBusy: favoriteBusyKeys.contains(cloudRow.key),
                    onToggleFavorite: canFav
                        ? () => unawaited(
                            onToggleCloudFavorite(cloudRow, isFavorite),
                          )
                        : null,
                    trailing: isBuffering
                        ? SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: t.accent,
                            ),
                          )
                        : null,
                    onMore: openMenu,
                    onLongPress: openMenu,
                    onTap: canStream
                        ? () => unawaited(
                            active
                                ? mobileGuard(context, deck.toggle)
                                : onPlayRows(history, index, pickedTrack: true),
                          )
                        : canExternal
                        ? () => unawaited(onPlayExternal(cloudRow))
                        : openMenu,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
