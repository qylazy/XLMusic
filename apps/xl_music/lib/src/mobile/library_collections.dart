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
import '../collection_store.dart';
import '../design.dart';
import '../playback.dart';
import '../playlist_health.dart';
import '../playlist_order.dart';
import '../plugin_features.dart';
import '../sense/controller.dart';
import '../track_art.dart';
import '../unified_music.dart';
import '../version_choice.dart';
import 'library_actions.dart';
import 'library_care.dart';
import 'neon.dart';

part 'library_chrome.dart';

/// Neon-styled inline error card for a single failed cloud source.
class MobileCloudErrorBar extends StatelessWidget {
  const MobileCloudErrorBar({
    required this.message,
    required this.onRetry,
    this.busy = false,
    super.key,
  });

  final String message;
  final VoidCallback onRetry;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: t.dangerSoft,
        borderRadius: NeonRadius.control,
        border: Border.all(color: t.danger.withValues(alpha: .35), width: 0.8),
      ),
      child: Row(
        spacing: 10,
        children: [
          Icon(Icons.cloud_off_rounded, size: 18, color: t.danger),
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: NeonTypography.bodySmall(t).copyWith(color: t.ink),
            ),
          ),
          NeonPillButton(
            label: tr(context, '重试', 'Retry'),
            tone: NeonButtonTone.secondary,
            compact: true,
            loading: busy,
            onPressed: busy ? null : onRetry,
          ),
        ],
      ),
    );
  }
}

/// Neon-styled guidance banner for manual isolated-website sync sources.
class MobileWebGuidanceBanner extends StatelessWidget {
  const MobileWebGuidanceBanner({
    required this.targetName,
    required this.platformName,
    required this.busy,
    required this.onSync,
    required this.onDismiss,
    this.statusMessage,
    super.key,
  });

  final String targetName;
  final String platformName;
  final String? statusMessage;
  final bool busy;
  final VoidCallback onSync;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final body = statusMessage != null && statusMessage!.isNotEmpty
        ? statusMessage!
        : tr(
            context,
            '已在隔离窗口打开「$platformName · $targetName」，加载完成后请点击同步当前页。',
            'Opened “$platformName · $targetName”. Sync the page once it loads.',
          );
    return Container(
      key: const ValueKey('mobile-web-guidance-banner'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: t.accentSoft,
        borderRadius: NeonRadius.card,
        border: Border.all(color: t.activeBorder, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Icon(Icons.language_rounded, size: 18, color: t.accentInk),
              Expanded(
                child: Text(
                  body,
                  style: NeonTypography.bodySmall(t).copyWith(color: t.ink),
                ),
              ),
              NeonIconPill(
                icon: Icons.close_rounded,
                size: 32,
                iconSize: 16,
                tooltip: tr(context, '关闭提示', 'Dismiss'),
                onPressed: onDismiss,
              ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: NeonPillButton(
              label: busy
                  ? tr(context, '同步中…', 'Syncing…')
                  : tr(context, '手动同步当前页', 'Sync current page'),
              icon: Icons.sync_rounded,
              tone: NeonButtonTone.primary,
              compact: true,
              loading: busy,
              onPressed: busy ? null : onSync,
            ),
          ),
        ],
      ),
    );
  }
}

/// Missing local track row inside Favorites or Local Playlists with direct
/// "找回 / Find copy" entry into Smart Playlist Care.
class MobileMissingTrackTile extends StatelessWidget {
  const MobileMissingTrackTile({
    required this.track,
    required this.collections,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.onAccounts,
    this.playlist,
    this.dragIndex,
    super.key,
  });

  final LibraryTrack track;
  final CollectionStore collections;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final VoidCallback onAccounts;
  final LocalPlaylist? playlist;
  final int? dragIndex;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final row = LocalMusicRow(track);
    final choice = collections.versions[savedRowId(row, (_) => null)];
    final linked =
        choice != null &&
        !choice.separate &&
        choice.appliesTo(row, (_) => null);

    void openRecover() => unawaited(
      showMobilePlaylistCheckSheet(
        context,
        PlaylistSession(
          collections,
          [row],
          cloud: cloudLibrary,
          playback: cloudPlayback,
        ),
        playlist?.name ?? tr(context, '我喜欢的', 'Favorites'),
        single: true,
        onAccounts: onAccounts,
      ),
    );

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: NeonRadius.control,
        border: Border.all(
          color: linked ? t.activeBorder : t.warning.withValues(alpha: .32),
          width: 0.8,
        ),
      ),
      child: Row(
        spacing: 10,
        children: [
          if (dragIndex != null)
            ReorderableDragStartListener(
              index: dragIndex!,
              child: Icon(Icons.drag_handle_rounded, color: t.subtle, size: 20),
            ),
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: linked ? t.accentSoft : t.warningSoft,
              borderRadius: NeonRadius.artworkSm,
            ),
            alignment: Alignment.center,
            child: Icon(
              linked ? Icons.link_rounded : Icons.folder_off_outlined,
              size: 20,
              color: linked ? t.accentInk : t.warning,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.bodyLarge(t),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (track.artist.trim().isNotEmpty) track.artist.trim(),
                    linked
                        ? tr(context, '已选替代版本', 'Alternate copy linked')
                        : tr(context, '文件不在曲库中', 'File outside library'),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.bodySmall(t)
                      .copyWith(color: linked ? t.accentInk : t.warning),
                ),
              ],
            ),
          ),
          NeonPillButton(
            key: ValueKey('mob-locate-${row.key}'),
            label: linked
                ? tr(context, '查看', 'View')
                : tr(context, '找回', 'Find'),
            tone: NeonButtonTone.tonal,
            compact: true,
            onPressed: openRecover,
          ),
          NeonIconPill(
            icon: playlist == null
                ? Icons.favorite_rounded
                : Icons.remove_circle_outline_rounded,
            size: 36,
            iconSize: 18,
            color: playlist == null
                ? (t.isDark ? const Color(0xfff47892) : const Color(0xffde4a6b))
                : t.muted,
            tooltip: playlist == null
                ? tr(context, '取消收藏', 'Remove from favorites')
                : tr(context, '从歌单移除', 'Remove from playlist'),
            onPressed: () => unawaited(
              mobileGuard(
                context,
                () => playlist == null
                    ? collections.toggleFavorite(track)
                    : collections.removeFromPlaylist(playlist!.id, track),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared track tile for mixed local + cloud rows across Favorites, Daily Picks,
/// and Cloud Playlist Details.
class MobileUnifiedTrackTile extends StatelessWidget {
  const MobileUnifiedTrackTile({
    required this.row,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.accounts,
    required this.sense,
    required this.loadOriginalCovers,
    required this.buffering,
    required this.favoriteBusy,
    required this.onTap,
    required this.onToggleCloudFavorite,
    required this.onOpenWeb,
    required this.onPlayExternal,
    required this.onRemove,
    required this.onSearch,
    this.showLocalBadge = false,
    this.favoritesList = false,
    super.key,
  });

  final MusicRow row;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final AccountController accounts;
  final SenseController sense;
  final bool loadOriginalCovers;
  final bool buffering;
  final bool favoriteBusy;
  final VoidCallback onTap;
  final Future<void> Function(CloudMusicRow row, bool currentlyLiked)
  onToggleCloudFavorite;
  final ValueChanged<CloudMusicRow>? onOpenWeb;
  final Future<void> Function(CloudMusicRow row) onPlayExternal;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final bool showLocalBadge;
  final bool favoritesList;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final active = cloudPlayback.matchesRow(row, deck.current);

    if (row is LocalMusicRow) {
      final track = (row as LocalMusicRow).track;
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
          collections: collections,
          deck: deck,
          cloudLibrary: cloudLibrary,
          cloudPlayback: cloudPlayback,
          sense: sense,
          onRemove: onRemove,
          onSearch: onSearch,
          loadOriginalCovers: loadOriginalCovers,
        ),
      );
      return NeonSwipeActionTile(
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
          subtitle: subtitle,
          artwork: TrackArt(track: track, size: 48, showBadge: false),
          artworkSeed: track.path.hashCode,
          titleBadge: showLocalBadge
              ? Icon(Icons.smartphone_rounded, size: 14, color: t.subtle)
              : null,
          durationText: track.durationMs > 0
              ? clockText(Duration(milliseconds: track.durationMs))
              : null,
          isCurrent: active,
          isPlaying: active && deck.playing,
          position: deck.position,
          isFavorite: collections.isFavorite(track),
          onToggleFavorite: () => unawaited(
            mobileGuard(context, () => collections.toggleFavorite(track)),
          ),
          onMore: openMenu,
          onLongPress: openMenu,
          onTap: onTap,
        ),
      );
    }

    final cloudRow = row as CloudMusicRow;
    final item = cloudRow.item;
    final source = cloudRow.source;
    final canStream = cloudPlayback.canPlay(source);
    final canExternal =
        !canStream && canCloudSourceControlPlayback(accounts, source);
    final isManualWeb =
        source.web && !cloudLibrary.isAutomaticQq(source) && onOpenWeb != null;
    final bookmark = collections.canBookmark(cloudRow);
    final favPage = cloudLibrary.page(CloudSection.favorites, source);
    final isFavorite = bookmark
        ? collections.bookmarked(cloudRow)
        : favoritesList
        ? true
        : favPage.items.any((entry) => entry.id == item.id);
    final canToggleFav =
        bookmark ||
        (source.canFavorite(accounts) && (favoritesList || favPage.loaded));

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
        loadOriginalCovers: loadOriginalCovers,
      ),
    );

    final subtitle = [
      if (item.subtitle.trim().isNotEmpty) item.subtitle.trim(),
      if (item.album.trim().isNotEmpty && item.album.trim() != item.name.trim())
        item.album.trim(),
    ].join(' · ');

    Widget? trailing;
    if (buffering) {
      trailing = Padding(
        padding: const EdgeInsets.only(right: 4),
        child: SizedBox.square(
          dimension: 18,
          child: NeonMotion.reduced(context)
              ? Icon(Icons.hourglass_top_rounded, size: 17, color: t.accentInk)
              : CircularProgressIndicator(strokeWidth: 2, color: t.accent),
        ),
      );
    } else if (canExternal) {
      trailing = NeonIconPill(
        icon: Icons.devices_rounded,
        size: 36,
        iconSize: 18,
        color: t.accentInk,
        tooltip: tr(
          context,
          '在 ${localizedPlatformName(context, source.platform)} 播放',
          'Play on ${localizedPlatformName(context, source.platform)}',
        ),
        onPressed: () => unawaited(onPlayExternal(cloudRow)),
      );
    } else if (isManualWeb) {
      trailing = NeonIconPill(
        icon: Icons.open_in_new_rounded,
        size: 36,
        iconSize: 18,
        color: t.accentInk,
        tooltip: tr(context, '在官网打开', 'Open on website'),
        onPressed: () => onOpenWeb!(cloudRow),
      );
    }

    return NeonSwipeActionTile(
      startActionIcon: canStream ? Icons.queue_play_next_rounded : null,
      startActionLabel: canStream ? tr(context, '下一首播', 'Play next') : null,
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
      child: NeonTrackTile(
        title: item.name,
        subtitle: subtitle.isEmpty
            ? mobileCloudSourceLabel(context, source)
            : subtitle,
        artwork: CloudPlaylistArt(
          seed: cloudRow.key.hashCode,
          platform: source.platform,
          coverUrl: item.coverUrl,
          loadOriginal: loadOriginalCovers,
          size: 48,
          showBadge: false,
        ),
        artworkSeed: cloudRow.key.hashCode,
        titleBadge: AccountPlatformIcon(platform: source.platform, size: 15),
        reasonChip: item.versionUnavailable
            ? NeonStatusPill(
                label: tr(context, '版本不可用', 'Unavailable'),
                tone: NeonStatusTone.warning,
                compact: true,
              )
            : null,
        durationText: item.durationMs > 0
            ? clockText(Duration(milliseconds: item.durationMs))
            : null,
        isCurrent: active && canStream,
        isPlaying: active && canStream && deck.playing,
        position: deck.position,
        isFavorite: isFavorite,
        favoriteBusy: favoriteBusy,
        onToggleFavorite: canToggleFav
            ? () => unawaited(onToggleCloudFavorite(cloudRow, isFavorite))
            : null,
        trailing: trailing,
        onMore: openMenu,
        onLongPress: openMenu,
        onTap: canStream
            ? onTap
            : canExternal
            ? () => unawaited(onPlayExternal(cloudRow))
            : isManualWeb
            ? () => onOpenWeb!(cloudRow)
            : openMenu,
      ),
    );
  }
}

/// Mobile Favorites tab combining local favorites, local cloud bookmarks
/// (Kugou/Soda), and live connected cloud favorites.
class MobileFavoritesView extends StatefulWidget {
  const MobileFavoritesView({
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.accounts,
    required this.sense,
    required this.sources,
    required this.selectedSource,
    required this.preferLocal,
    required this.pages,
    required this.webGuidance,
    required this.loadOriginalCovers,
    required this.bufferingKey,
    required this.favoriteBusyKeys,
    required this.onSelectSource,
    required this.onRefreshSources,
    required this.onRetrySource,
    required this.onSyncWebsite,
    required this.onOpenWebItem,
    required this.onDismissGuidance,
    required this.onPlayAll,
    required this.onPlayRows,
    required this.onToggleCloudFavorite,
    required this.onPlayExternal,
    required this.onAccounts,
    required this.onRemove,
    required this.onSearch,
    required this.onStarting,
    super.key,
  });

  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final AccountController accounts;
  final SenseController sense;
  final List<CloudSource> sources;
  final CloudSource? selectedSource;
  final bool preferLocal;
  final Map<CloudSource, CloudPage> pages;
  final ({CloudSource source, String targetName, String? statusMessage})?
  webGuidance;
  final bool loadOriginalCovers;
  final String? bufferingKey;
  final Set<String> favoriteBusyKeys;
  final void Function(CloudSource? source, {bool local}) onSelectSource;
  final Future<void> Function(List<CloudSource>) onRefreshSources;
  final ValueChanged<CloudSource> onRetrySource;
  final ValueChanged<CloudSource> onSyncWebsite;
  final void Function(CloudSource source, AccountItem item) onOpenWebItem;
  final VoidCallback onDismissGuidance;
  final Future<void> Function(
    List<MusicRow> rows, {
    bool repeatAll,
    bool Function()? listValid,
  })
  onPlayAll;
  final Future<void> Function(
    List<MusicRow> rows,
    int index, {
    bool repeatAll,
    bool pickedTrack,
  })
  onPlayRows;
  final Future<void> Function(CloudMusicRow row, bool currentlyLiked)
  onToggleCloudFavorite;
  final Future<void> Function(CloudMusicRow row) onPlayExternal;
  final VoidCallback onAccounts;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final VoidCallback onStarting;

  @override
  State<MobileFavoritesView> createState() => _MobileFavoritesViewState();
}

class _MobileFavoritesViewState extends State<MobileFavoritesView> {
  final TextEditingController _filter = TextEditingController();
  final FocusNode _filterFocus = FocusNode();
  String _query = '';
  bool _showSearch = false;
  bool _rotating = false;

  @override
  void dispose() {
    _filter.dispose();
    _filterFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      if (_showSearch || _query.isNotEmpty) {
        _showSearch = false;
        _filter.clear();
        _query = '';
        _filterFocus.unfocus();
      } else {
        _showSearch = true;
      }
    });
    if (_showSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showSearch) _filterFocus.requestFocus();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final cloud = widget.cloudLibrary;
    final selected = widget.selectedSource;
    final allSelected = !widget.preferLocal && selected == null;
    final favorites = widget.collections.favorites;
    final bookmarks = widget.collections.bookmarks;

    final manualSources = widget.pages.keys
        .where((s) => s.web && !cloud.isAutomaticQq(s))
        .toList();
    final autoSources = widget.pages.keys
        .where((s) => !manualSources.contains(s))
        .toList();
    final loading = widget.pages.values.any(
      (page) => page.loading || (!page.loaded && page.error == null),
    );
    final hasMore = widget.pages.values.any((page) => page.hasMore);
    final errors = widget.pages.keys
        .where((s) => widget.pages[s]!.error != null)
        .toList();

    final rows = <MusicRow>[
      for (final entry in widget.pages.entries)
        for (final item in entry.value.items) CloudMusicRow(entry.key, item),
      if (selected == null && widget.collections.missingFavorites > 0)
        ...widget.collections.inspectionRows()
      else if (selected == null)
        for (final track in favorites) LocalMusicRow(track),
    ];
    if (selected == null) {
      final seen = rows.map((r) => r.key).toSet();
      rows.addAll(bookmarks.where((r) => seen.add(r.key)));
    }
    final hasAnyTracks = rows.isNotEmpty;
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      rows.removeWhere(
        (row) =>
            !row.title.toLowerCase().contains(q) &&
            !row.artist.toLowerCase().contains(q) &&
            !(row is LocalMusicRow &&
                row.track.album.toLowerCase().contains(q)),
      );
    }

    final missingCount = selected != null
        ? 0
        : q.isEmpty
        ? widget.collections.missingFavorites
        : rows
              .whereType<LocalMusicRow>()
              .where((r) => !widget.collections.indexed(r.key))
              .length;

    final watched = [
      for (final s in widget.pages.keys)
        cloud.watchPage(CloudSection.favorites, s),
    ];
    bool listValid() => watched.every((fn) => fn());
    final complete = !loading && !hasMore && errors.isEmpty;
    final checkLabel = q.isNotEmpty
        ? tr(context, '筛选结果', 'Filtered favorites')
        : selected != null
        ? mobileCloudSourceLabel(context, selected)
        : widget.preferLocal
        ? tr(context, '本机收藏', 'Local favorites')
        : tr(context, '我喜欢的', 'Favorites');

    final selectedChipValue = allSelected
        ? '__all__'
        : widget.preferLocal
        ? '__local__'
        : '${selected!.platform.name}:${selected.web}';
    final localCount = favorites.length + bookmarks.length;
    final searchOpen = _showSearch || _query.isNotEmpty;

    Future<void> runRediscover() async {
      if (_rotating) return;
      setState(() => _rotating = true);
      try {
        await runMobilePlaylistRotation(
          context,
          store: widget.collections,
          items: rows,
          label: checkLabel,
          cloud: cloud,
          playback: widget.cloudPlayback,
          favorites: true,
          complete: complete,
          listValid: listValid,
          scope: ('mobile-favorites', selected, widget.preferLocal, q),
          onStarting: widget.onStarting,
        );
      } finally {
        if (mounted) setState(() => _rotating = false);
      }
    }

    void openCheck() => unawaited(
      showMobilePlaylistCheckSheet(
        context,
        PlaylistSession(
          widget.collections,
          rows,
          cloud: cloud,
          playback: widget.cloudPlayback,
          complete: complete,
          listValid: listValid,
          scope: ('mobile-favorites', selected, widget.preferLocal, q),
        ),
        checkLabel,
        onAccounts: widget.onAccounts,
        onLoadAll: !complete && autoSources.isNotEmpty
            ? () => widget.onRefreshSources(autoSources)
            : null,
      ),
    );

    void openSourcePicker() => unawaited(
      showMobileLibraryPickerSheet<String>(
        context,
        title: tr(context, '收藏来源', 'Favorites source'),
        options: [
          MobileLibraryPickerOption<String>(
            value: '__all__',
            label: tr(context, '全部来源', 'All sources'),
            icon: Icons.apps_rounded,
            selected: selectedChipValue == '__all__',
          ),
          MobileLibraryPickerOption<String>(
            value: '__local__',
            label: tr(context, '本机', 'Local'),
            subtitle: localCount > 0
                ? tr(
                    context,
                    '$localCount 首歌曲',
                    englishCount(localCount, 'track'),
                  )
                : null,
            icon: Icons.smartphone_rounded,
            selected: selectedChipValue == '__local__',
          ),
          for (final s in widget.sources)
            MobileLibraryPickerOption<String>(
              value: '${s.platform.name}:${s.web}',
              label: mobileCloudSourceLabel(context, s),
              subtitle: mobileCloudSourceAccountHint(widget.accounts, s),
              leading: AccountPlatformIcon(platform: s.platform, size: 20),
              selected: selectedChipValue == '${s.platform.name}:${s.web}',
            ),
        ],
        onSelected: (value) {
          if (value == '__all__') {
            widget.onSelectSource(null, local: false);
          } else if (value == '__local__') {
            widget.onSelectSource(null, local: true);
          } else {
            for (final s in widget.sources) {
              if ('${s.platform.name}:${s.web}' == value) {
                widget.onSelectSource(s, local: false);
                break;
              }
            }
          }
        },
        footerActions: [
          MobileLibraryPickerAction(
            label: tr(context, '平台账号管理', 'Music accounts'),
            icon: Icons.cloud_outlined,
            onTap: widget.onAccounts,
          ),
        ],
      ),
    );

    void openMoreActions() => unawaited(
      showNeonActionSheet(
        context,
        title: checkLabel,
        subtitle: rows.isNotEmpty
            ? tr(
                context,
                '共 ${rows.length}${hasMore ? "+" : ""} 首',
                '${rows.length}${hasMore ? "+" : ""} tracks',
              )
            : null,
        actions: [
          if (rows.isNotEmpty)
            NeonActionItem(
              label: tr(context, '听遍收藏', 'Rediscover'),
              icon: Icons.shuffle_rounded,
              onTap: _rotating ? null : () => unawaited(runRediscover()),
            ),
          if (rows.isNotEmpty)
            NeonActionItem(
              label: tr(context, '检查收藏', 'Check favorites'),
              subtitle: missingCount > 0
                  ? tr(context, '$missingCount 首缺失', '$missingCount missing')
                  : null,
              icon: Icons.playlist_add_check_rounded,
              onTap: openCheck,
            ),
          if (autoSources.isNotEmpty)
            NeonActionItem(
              label: tr(context, '刷新云端收藏', 'Refresh cloud favorites'),
              icon: Icons.refresh_rounded,
              onTap: loading
                  ? null
                  : () => unawaited(widget.onRefreshSources(autoSources)),
            ),
        ],
      ),
    );

    final sourceLabel = allSelected
        ? tr(context, '全部来源', 'All sources')
        : widget.preferLocal
        ? tr(context, '本机', 'Local')
        : mobileCloudSourceLabel(context, selected!);

    final showTopBar =
        widget.sources.isNotEmpty || rows.isNotEmpty || searchOpen;

    final scrollView = CustomScrollView(
      key: const PageStorageKey('mobile-favorites-list'),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (showTopBar)
          SliverToBoxAdapter(
            child: MobileLibraryCompactBar(
              leading: [
                if (widget.sources.isNotEmpty)
                  MobileLibraryMenuTrigger(
                    key: const ValueKey('mobile-fav-source-menu'),
                    label: sourceLabel,
                    semanticsLabel: tr(
                      context,
                      '切换收藏来源，当前：$sourceLabel',
                      'Favorites source: $sourceLabel',
                    ),
                    leading: selected != null
                        ? AccountPlatformIcon(
                            platform: selected.platform,
                            size: 15,
                          )
                        : null,
                    icon: selected != null
                        ? null
                        : widget.preferLocal
                        ? Icons.smartphone_rounded
                        : Icons.apps_rounded,
                    active: !allSelected,
                    onTap: openSourcePicker,
                  )
                else if (rows.isNotEmpty)
                  MobileLibraryCompactAction(
                    key: const ValueKey('mobile-fav-play-all'),
                    label: tr(context, '播放全部', 'Play all'),
                    icon: Icons.play_arrow_rounded,
                    onPressed: () => unawaited(
                      widget.onPlayAll(
                        rows,
                        repeatAll: true,
                        listValid: listValid,
                      ),
                    ),
                  ),
              ],
              trailing: [
                if (widget.sources.isNotEmpty && rows.isNotEmpty)
                  MobileLibraryCompactAction(
                    key: const ValueKey('mobile-fav-play-all'),
                    label: tr(context, '播放', 'Play'),
                    semanticsLabel: tr(context, '播放全部', 'Play all'),
                    icon: Icons.play_arrow_rounded,
                    onPressed: () => unawaited(
                      widget.onPlayAll(
                        rows,
                        repeatAll: true,
                        listValid: listValid,
                      ),
                    ),
                  ),
                if (hasAnyTracks || searchOpen)
                  NeonIconPill(
                    key: const ValueKey('mobile-fav-search-toggle'),
                    icon: searchOpen
                        ? Icons.close_rounded
                        : Icons.search_rounded,
                    size: 36,
                    iconSize: 19,
                    active: searchOpen,
                    color: searchOpen ? t.accentInk : t.muted,
                    tooltip: searchOpen
                        ? tr(context, '关闭筛选', 'Close filter')
                        : tr(context, '筛选喜欢的歌曲', 'Filter favorites'),
                    onPressed: _toggleSearch,
                  ),
                if (rows.isNotEmpty)
                  Badge(
                    isLabelVisible: missingCount > 0,
                    backgroundColor: t.warning,
                    smallSize: 8,
                    child: NeonIconPill(
                      key: const ValueKey('mobile-fav-more'),
                      icon: Icons.more_horiz_rounded,
                      size: 36,
                      iconSize: 20,
                      color: t.muted,
                      tooltip: tr(context, '更多操作', 'More actions'),
                      onPressed: openMoreActions,
                    ),
                  )
                else if (autoSources.isNotEmpty)
                  MobileLibraryRefreshButton(
                    loading: loading,
                    tooltip: tr(context, '刷新云端收藏', 'Refresh'),
                    onPressed: () =>
                        unawaited(widget.onRefreshSources(autoSources)),
                  ),
              ],
            ),
          ),
        if (searchOpen ||
            manualSources.isNotEmpty ||
            widget.webGuidance != null ||
            errors.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 6),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  if (searchOpen)
                    NeonSearchField(
                      controller: _filter,
                      focusNode: _filterFocus,
                      hintText: tr(context, '筛选喜欢的歌曲', 'Filter favorites'),
                      onChanged: (v) => setState(() => _query = v),
                      onClear: () => setState(() => _query = ''),
                    ),
                  if (q.isNotEmpty && rows.isNotEmpty)
                    Text(
                      tr(
                        context,
                        '匹配 ${rows.length} 首',
                        '${rows.length} matches',
                      ),
                      style: NeonTypography.tabularCaption(t),
                    ),
                  for (final manual in manualSources)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: t.surface,
                        borderRadius: NeonRadius.control,
                        border: Border.all(color: t.hairline, width: 0.8),
                      ),
                      child: Row(
                        spacing: 8,
                        children: [
                          AccountPlatformIcon(
                            platform: manual.platform,
                            size: 18,
                          ),
                          Expanded(
                            child: Text(
                              mobileCloudSourceLabel(context, manual),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: NeonTypography.bodySmall(t),
                            ),
                          ),
                          NeonPillButton(
                            label: tr(context, '同步', 'Sync'),
                            icon: Icons.sync_rounded,
                            tone: NeonButtonTone.tonal,
                            compact: true,
                            onPressed: () => widget.onSyncWebsite(manual),
                          ),
                        ],
                      ),
                    ),
                  if (widget.webGuidance case final guidance?)
                    MobileWebGuidanceBanner(
                      targetName: guidance.targetName,
                      platformName: widget.accounts
                          .state(guidance.source.account)
                          .capabilities
                          .name,
                      statusMessage: guidance.statusMessage,
                      busy: widget.accounts.state(guidance.source.account).busy,
                      onSync: () => widget.onSyncWebsite(guidance.source),
                      onDismiss: widget.onDismissGuidance,
                    ),
                  for (final source in errors)
                    MobileCloudErrorBar(
                      message:
                          '${mobileCloudSourceLabel(context, source)} · ${widget.pages[source]!.error}',
                      onRetry: () => widget.onRetrySource(source),
                    ),
                ],
              ),
            ),
          ),
        if (rows.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: loading
                  ? Center(
                      child: Semantics(
                        label: tr(context, '正在读取喜欢的歌曲', 'Loading favorites'),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: t.accent,
                        ),
                      ),
                    )
                  : q.isNotEmpty
                  ? NeonEmptyState(
                      icon: Icons.search_off_rounded,
                      title: tr(context, '没有匹配的歌曲', 'No matching songs'),
                      description: '',
                      primaryLabel: tr(context, '清除筛选', 'Clear filter'),
                      onPrimary: () {
                        _filter.clear();
                        setState(() => _query = '');
                      },
                    )
                  : manualSources.length == 1 && widget.pages.length == 1
                  ? NeonEmptyState(
                      icon: Icons.language_rounded,
                      title: tr(context, '尚未同步喜欢歌曲', 'Favorites not synced'),
                      description: tr(
                        context,
                        '在官网打开喜欢列表后点击同步。',
                        'Open Favorites on the site, then sync.',
                      ),
                      primaryLabel: tr(context, '同步当前页', 'Sync current page'),
                      primaryIcon: Icons.sync_rounded,
                      onPrimary: () =>
                          widget.onSyncWebsite(manualSources.first),
                    )
                  : errors.isNotEmpty
                  ? const SizedBox.shrink()
                  : NeonEmptyState(
                      icon: Icons.favorite_border_rounded,
                      title: selected != null
                          ? tr(context, '暂无喜欢的歌曲', 'No favorites yet')
                          : tr(context, '还没有喜欢的歌曲', 'No favorites yet'),
                      description: selected != null
                          ? ''
                          : tr(
                              context,
                              '点亮喜欢的歌曲，或连接音乐平台。',
                              'Heart songs you like, or connect an account.',
                            ),
                      primaryLabel: selected != null && autoSources.isNotEmpty
                          ? tr(context, '重新加载', 'Reload')
                          : widget.sources.isEmpty
                          ? tr(context, '连接音乐平台', 'Connect accounts')
                          : null,
                      onPrimary: selected != null && autoSources.isNotEmpty
                          ? () =>
                                unawaited(widget.onRefreshSources(autoSources))
                          : widget.sources.isEmpty
                          ? widget.onAccounts
                          : null,
                    ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 2, pad, bottomInset),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                if (row is LocalMusicRow &&
                    !widget.collections.indexed(row.key)) {
                  return MobileMissingTrackTile(
                    key: ValueKey('mob_missing_fav_${row.key}'),
                    track: row.track,
                    collections: widget.collections,
                    cloudLibrary: cloud,
                    cloudPlayback: widget.cloudPlayback,
                    onAccounts: widget.onAccounts,
                  );
                }
                return MobileUnifiedTrackTile(
                  key: ValueKey('mob_fav_${row.key}'),
                  row: row,
                  collections: widget.collections,
                  deck: widget.deck,
                  cloudLibrary: cloud,
                  cloudPlayback: widget.cloudPlayback,
                  accounts: widget.accounts,
                  sense: widget.sense,
                  loadOriginalCovers: widget.loadOriginalCovers,
                  buffering: widget.bufferingKey == row.key,
                  favoriteBusy: widget.favoriteBusyKeys.contains(row.key),
                  showLocalBadge: widget.sources.isNotEmpty && allSelected,
                  favoritesList: true,
                  onToggleCloudFavorite: widget.onToggleCloudFavorite,
                  onOpenWeb: (cloudRow) =>
                      widget.onOpenWebItem(cloudRow.source, cloudRow.item),
                  onPlayExternal: widget.onPlayExternal,
                  onRemove: widget.onRemove,
                  onSearch: widget.onSearch,
                  onTap: () {
                    final playable = widget.collections.missingFavorites > 0
                        ? rows
                              .where(
                                (r) =>
                                    r is! LocalMusicRow ||
                                    widget.collections.indexed(r.key),
                              )
                              .toList()
                        : rows;
                    final pos = playable.indexOf(row);
                    if (pos < 0) return;
                    final current = widget.deck.current;
                    final active = switch (row) {
                      LocalMusicRow(:final track) =>
                        track.path == current?.path,
                      CloudMusicRow() =>
                        current is TransientTrack &&
                            widget.cloudPlayback.matchesRow(row, current) &&
                            widget.cloudPlayback.isCurrentCloudTrack(current),
                    };
                    if (active) {
                      unawaited(mobileGuard(context, widget.deck.toggle));
                    } else {
                      unawaited(
                        widget.onPlayRows(
                          playable,
                          pos,
                          repeatAll: true,
                          pickedTrack: true,
                        ),
                      );
                    }
                  },
                );
              },
            ),
          ),
      ],
    );

    if (autoSources.isEmpty) return scrollView;
    return RefreshIndicator(
      color: t.accent,
      backgroundColor: t.surfaceElevated,
      onRefresh: () => widget.onRefreshSources(autoSources),
      child: scrollView,
    );
  }
}

/// Mobile Playlists overview supporting:
/// - Local playlists (responsive grid + dedicated touch reorder mode + CRUD)
/// - Personal cloud playlists (merged with local when All selected, or per source)
/// - Daily picks (interleaved or single-source track list)
/// - Recommended playlists (responsive grid with truthful personalized/curated badges)
class MobilePlaylistsView extends StatefulWidget {
  const MobilePlaylistsView({
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.accounts,
    required this.sense,
    required this.modes,
    required this.activeMode,
    required this.sources,
    required this.activeSource,
    required this.pages,
    required this.webGuidance,
    required this.loadOriginalCovers,
    required this.bufferingKey,
    required this.favoriteBusyKeys,
    required this.order,
    required this.itemKey,
    required this.onSelectMode,
    required this.onSelectSource,
    required this.onOpenLocalPlaylist,
    required this.onOpenCloudPlaylist,
    required this.onRefreshSources,
    required this.onRetrySource,
    required this.onSyncWebsite,
    required this.onOpenWebItem,
    required this.onDismissGuidance,
    required this.onPlayLocalTracks,
    required this.onPlayCloudRows,
    required this.onToggleCloudFavorite,
    required this.onPlayExternal,
    required this.onRemove,
    required this.onSearch,
    this.onAccounts,
    super.key,
  });

  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final AccountController accounts;
  final SenseController sense;
  final List<PlaylistViewMode> modes;
  final PlaylistViewMode activeMode;
  final List<CloudSource> sources;
  final CloudSource? activeSource;
  final Map<CloudSource, CloudPage> pages;
  final ({CloudSource source, String targetName, String? statusMessage})?
  webGuidance;
  final bool loadOriginalCovers;
  final String? bufferingKey;
  final Set<String> favoriteBusyKeys;
  final PlaylistOrder? order;
  final String Function(CloudSource source, AccountItem item)? itemKey;
  final ValueChanged<PlaylistViewMode> onSelectMode;
  final ValueChanged<CloudSource?> onSelectSource;
  final ValueChanged<String> onOpenLocalPlaylist;
  final void Function(CloudSource source, AccountItem item) onOpenCloudPlaylist;
  final Future<void> Function(List<CloudSource>) onRefreshSources;
  final ValueChanged<CloudSource> onRetrySource;
  final ValueChanged<CloudSource> onSyncWebsite;
  final void Function(CloudSource source, AccountItem item) onOpenWebItem;
  final VoidCallback onDismissGuidance;
  final Future<void> Function(List<LibraryTrack> tracks, int start)
  onPlayLocalTracks;
  final Future<void> Function(
    List<MusicRow> rows,
    int index, {
    bool pickedTrack,
  })
  onPlayCloudRows;
  final Future<void> Function(CloudMusicRow row, bool currentlyLiked)
  onToggleCloudFavorite;
  final Future<void> Function(CloudMusicRow row) onPlayExternal;
  final VoidCallback? onAccounts;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;

  @override
  State<MobilePlaylistsView> createState() => _MobilePlaylistsViewState();
}

class _MobilePlaylistsViewState extends State<MobilePlaylistsView> {
  bool _reorderingLocal = false;

  @override
  void didUpdateWidget(MobilePlaylistsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeMode != PlaylistViewMode.local && _reorderingLocal) {
      _reorderingLocal = false;
    }
  }

  Future<void> _openLocalPlaylistMenu(LocalPlaylist playlist) async {
    await showNeonActionSheet(
      context,
      title: playlist.name,
      subtitle: tr(
        context,
        '${playlist.tracks.length} 首歌曲',
        englishCount(playlist.tracks.length, 'track'),
      ),
      actions: [
        if (playlist.tracks.isNotEmpty)
          NeonActionItem(
            label: tr(context, '播放全部', 'Play all'),
            icon: Icons.play_arrow_rounded,
            onTap: () => unawaited(
              mobileGuard(
                context,
                () => widget.onPlayLocalTracks(playlist.tracks, 0),
              ),
            ),
          ),
        NeonActionItem(
          label: tr(context, '重命名歌单', 'Rename playlist'),
          icon: Icons.edit_outlined,
          onTap: () => unawaited(
            showMobileRenamePlaylistSheet(
              context,
              widget.collections,
              playlist,
            ),
          ),
        ),
        if (widget.collections.playlists.length > 1)
          NeonActionItem(
            label: tr(context, '调整歌单顺序', 'Reorder playlists'),
            icon: Icons.swap_vert_rounded,
            onTap: () => setState(() => _reorderingLocal = true),
          ),
        NeonActionItem(
          label: tr(context, '删除歌单', 'Delete playlist'),
          icon: Icons.delete_outline_rounded,
          destructive: true,
          onTap: () => unawaited(
            confirmMobileDeletePlaylist(context, widget.collections, playlist),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final playlists = widget.collections.playlists;
    final tabFeatures = {
      for (final entry in PluginFeatures.of(
        context,
      ).compose('playlistTabs', widget.modes.map((mode) => mode.extensionId)))
        entry.id: entry,
    };
    final hasCloudTabs =
        widget.modes.length > 1 ||
        tabFeatures.values.any(
          (entry) => entry.label != null || entry.icon != null,
        );
    final isLocal = widget.activeMode == PlaylistViewMode.local;
    final isDaily = widget.activeMode == PlaylistViewMode.daily;
    final isRec = widget.activeMode == PlaylistViewMode.recommendations;
    final isPersonal = widget.activeMode == PlaylistViewMode.cloudPlaylists;
    final cloud = widget.cloudLibrary;

    final autoSources = widget.pages.keys
        .where((s) => !s.web || cloud.isAutomaticQq(s))
        .toList();
    final loading = widget.pages.values.any(
      (page) => page.loading || (!page.loaded && page.error == null),
    );

    String modeLabel(PlaylistViewMode mode) =>
        tabFeatures[mode.extensionId]?.label ??
        switch (mode) {
          PlaylistViewMode.cloudPlaylists => tr(context, '个人歌单', 'Personal'),
          PlaylistViewMode.daily => tr(context, '每日推荐', 'Daily'),
          PlaylistViewMode.recommendations => tr(context, '推荐歌单', 'Featured'),
          PlaylistViewMode.local => tr(context, '本地歌单', 'Local'),
        };

    IconData modeIcon(PlaylistViewMode mode) =>
        tabFeatures[mode.extensionId]?.icon != null
        ? pluginFeatureIcon(
            tabFeatures[mode.extensionId]!.icon,
            Icons.queue_music_rounded,
          )
        : switch (mode) {
            PlaylistViewMode.cloudPlaylists => Icons.queue_music_rounded,
            PlaylistViewMode.daily => Icons.calendar_today_rounded,
            PlaylistViewMode.recommendations => Icons.auto_awesome_rounded,
            PlaylistViewMode.local => Icons.smartphone_rounded,
          };

    String? modeSubtitle(PlaylistViewMode mode) =>
        mode == PlaylistViewMode.local && playlists.isNotEmpty
        ? tr(context, '${playlists.length} 个', '${playlists.length}')
        : null;

    void openModePicker() => unawaited(
      showMobileLibraryPickerSheet<PlaylistViewMode>(
        context,
        title: tr(context, '歌单视图', 'Playlist view'),
        options: [
          for (final mode in widget.modes)
            MobileLibraryPickerOption<PlaylistViewMode>(
              value: mode,
              label: modeLabel(mode),
              subtitle: modeSubtitle(mode),
              icon: modeIcon(mode),
              selected: mode == widget.activeMode,
            ),
        ],
        onSelected: (next) {
          if (next != widget.activeMode) widget.onSelectMode(next);
        },
      ),
    );

    final canSwitchSource = isPersonal || widget.sources.length > 1;
    final displaySource =
        widget.activeSource ??
        (!canSwitchSource && widget.sources.length == 1
            ? widget.sources.single
            : null);

    void openSourcePicker() => unawaited(
      showMobileLibraryPickerSheet<CloudSource?>(
        context,
        title: canSwitchSource
            ? tr(context, '选择平台来源', 'Choose source')
            : tr(context, '当前平台来源', 'Current source'),
        options: [
          if (canSwitchSource)
            MobileLibraryPickerOption<CloudSource?>(
              value: null,
              label: tr(context, '全部来源', 'All sources'),
              icon: Icons.apps_rounded,
              selected: widget.activeSource == null,
            ),
          for (final s in widget.sources)
            MobileLibraryPickerOption<CloudSource?>(
              value: s,
              label: mobileCloudSourceLabel(context, s),
              subtitle: mobileCloudSourceAccountHint(widget.accounts, s),
              leading: AccountPlatformIcon(platform: s.platform, size: 20),
              selected: canSwitchSource ? widget.activeSource == s : true,
            ),
        ],
        onSelected: (next) {
          if (canSwitchSource) widget.onSelectSource(next);
        },
        footerActions: [
          if (autoSources.isNotEmpty)
            MobileLibraryPickerAction(
              label: tr(context, '刷新当前内容', 'Refresh'),
              icon: Icons.refresh_rounded,
              onTap: () {
                if (!loading) {
                  unawaited(widget.onRefreshSources(autoSources));
                }
              },
            ),
          if (widget.onAccounts != null)
            MobileLibraryPickerAction(
              label: tr(context, '平台账号管理', 'Music accounts'),
              icon: Icons.cloud_outlined,
              onTap: widget.onAccounts!,
            ),
        ],
      ),
    );

    final activeModeLabel = modeLabel(widget.activeMode);
    final Widget? modeTrigger = hasCloudTabs
        ? MobileLibraryMenuTrigger(
            key: const ValueKey('mobile-playlists-mode-menu'),
            label: activeModeLabel,
            semanticsLabel: tr(
              context,
              '切换歌单视图，当前：$activeModeLabel',
              'Playlist view: $activeModeLabel',
            ),
            onTap: openModePicker,
          )
        : null;

    final Widget? sourceTrigger = !isLocal && widget.sources.isNotEmpty
        ? MobileLibraryMenuTrigger(
            key: const ValueKey('mobile-playlists-source-menu'),
            label: displaySource != null
                ? mobileCloudSourceLabel(context, displaySource)
                : tr(context, '全部来源', 'All sources'),
            semanticsLabel: displaySource != null
                ? tr(
                    context,
                    '平台来源：${mobileCloudSourceLabel(context, displaySource)}',
                    'Source: ${mobileCloudSourceLabel(context, displaySource)}',
                  )
                : tr(context, '切换平台来源，当前：全部来源', 'Source: All sources'),
            leading: displaySource != null
                ? AccountPlatformIcon(
                    platform: displaySource.platform,
                    size: 15,
                  )
                : null,
            icon: displaySource == null ? Icons.apps_rounded : null,
            active: canSwitchSource && widget.activeSource != null,
            showChevron: canSwitchSource,
            onTap: openSourcePicker,
          )
        : null;

    // Reorder mode for Local Playlists uses a clean ReorderableListView.
    if (isLocal && _reorderingLocal && playlists.length > 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MobileLibraryCompactBar(
            leading: [
              ?modeTrigger,
              Text(
                tr(context, '调整顺序', 'Reorder'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.bodySmall(t),
              ),
            ],
            trailing: [
              MobileLibraryCompactAction(
                label: tr(context, '完成', 'Done'),
                icon: Icons.check_rounded,
                onPressed: () => setState(() => _reorderingLocal = false),
              ),
            ],
          ),
          Expanded(
            child: ReorderableListView.builder(
              key: const ValueKey('mobile-local-playlists-reorder'),
              buildDefaultDragHandles: false,
              padding: EdgeInsets.fromLTRB(pad, 2, pad, bottomInset),
              itemCount: playlists.length,
              onReorderItem: (oldIndex, newIndex) {
                if (newIndex == oldIndex) return;
                NeonHaptics.trigger(NeonHapticKind.selection);
                unawaited(
                  mobileGuard(
                    context,
                    () => widget.collections.movePlaylist(oldIndex, newIndex),
                  ),
                );
              },
              itemBuilder: (context, i) {
                final pl = playlists[i];
                final dur = formatMobileLibraryDuration(context, pl.tracks);
                return Container(
                  key: ValueKey('mob_pl_reord_${pl.id}'),
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: NeonRadius.control,
                    border: Border.all(color: t.hairline, width: 0.8),
                  ),
                  child: Row(
                    spacing: 12,
                    children: [
                      NeonArtwork(
                        image: PlaylistCollageArt(
                          tracks: pl.tracks,
                          seed: pl.id.hashCode,
                          size: 46,
                        ),
                        seed: pl.id.hashCode,
                        size: 46,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              pl.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: NeonTypography.bodyLarge(t),
                            ),
                            Text(
                              [
                                tr(
                                  context,
                                  '${pl.tracks.length} 首',
                                  englishCount(pl.tracks.length, 'track'),
                                ),
                                if (dur.isNotEmpty) dur,
                              ].join(' · '),
                              style: NeonTypography.bodySmall(t),
                            ),
                          ],
                        ),
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            Icons.drag_handle_rounded,
                            color: t.muted,
                            size: 22,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      );
    }

    final slivers = <Widget>[];
    void addWebGuidanceSliver() {
      if (widget.webGuidance case final guidance?) {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 2, pad, 4),
            sliver: SliverToBoxAdapter(
              child: MobileWebGuidanceBanner(
                targetName: guidance.targetName,
                platformName: widget.accounts
                    .state(guidance.source.account)
                    .capabilities
                    .name,
                statusMessage: guidance.statusMessage,
                busy: widget.accounts.state(guidance.source.account).busy,
                onSync: () => widget.onSyncWebsite(guidance.source),
                onDismiss: widget.onDismissGuidance,
              ),
            ),
          ),
        );
      }
    }

    if (isLocal) {
      if (modeTrigger != null || playlists.isNotEmpty) {
        slivers.add(
          SliverToBoxAdapter(
            child: MobileLibraryCompactBar(
              leading: [
                if (modeTrigger != null)
                  modeTrigger
                else
                  MobileLibraryCompactAction(
                    key: const ValueKey('mobile-new-playlist'),
                    label: tr(context, '新建歌单', 'New playlist'),
                    icon: Icons.add_rounded,
                    onPressed: () => unawaited(
                      showMobileCreatePlaylistSheet(
                        context,
                        widget.collections,
                      ),
                    ),
                  ),
              ],
              trailing: [
                if (playlists.length > 1)
                  NeonIconPill(
                    key: const ValueKey('mobile-reorder-playlists'),
                    icon: Icons.swap_vert_rounded,
                    size: 36,
                    iconSize: 19,
                    color: t.muted,
                    tooltip: tr(context, '调整顺序', 'Reorder'),
                    onPressed: () => setState(() => _reorderingLocal = true),
                  ),
                if (modeTrigger != null)
                  MobileLibraryCompactAction(
                    key: const ValueKey('mobile-new-playlist'),
                    label: tr(context, '新建', 'New'),
                    semanticsLabel: tr(context, '新建歌单', 'New playlist'),
                    icon: Icons.add_rounded,
                    onPressed: () => unawaited(
                      showMobileCreatePlaylistSheet(
                        context,
                        widget.collections,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      }
      addWebGuidanceSliver();
      if (playlists.isEmpty) {
        slivers.add(
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: NeonEmptyState(
                icon: Icons.queue_music_rounded,
                title: tr(context, '还没有本地歌单', 'No local playlists'),
                description: tr(
                  context,
                  '删除歌单不会删除音乐文件。',
                  'Deleting a playlist keeps your audio files.',
                ),
                primaryLabel: tr(context, '新建歌单', 'New playlist'),
                primaryIcon: Icons.add_rounded,
                onPrimary: () => unawaited(
                  showMobileCreatePlaylistSheet(context, widget.collections),
                ),
              ),
            ),
          ),
        );
      } else {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 2, pad, bottomInset),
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
                  key: const ValueKey('mobile-local-playlists-grid'),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: spacing,
                    mainAxisExtent: tileWidth + textHeight,
                  ),
                  itemCount: playlists.length,
                  itemBuilder: (context, i) {
                    final pl = playlists[i];
                    return NeonShelfCard(
                      key: ValueKey('mob_pl_${pl.id}'),
                      width: tileWidth,
                      title: pl.name,
                      subtitle: tr(
                        context,
                        '${pl.tracks.length} 首',
                        englishCount(pl.tracks.length, 'track'),
                      ),
                      artwork: PlaylistCollageArt(
                        tracks: pl.tracks,
                        seed: pl.id.hashCode,
                        size: tileWidth,
                      ),
                      artworkSeed: pl.id.hashCode,
                      quickPlayTooltip: tr(context, '播放歌单', 'Play playlist'),
                      onQuickPlay: pl.tracks.isEmpty
                          ? null
                          : () => unawaited(
                              mobileGuard(
                                context,
                                () => widget.onPlayLocalTracks(pl.tracks, 0),
                              ),
                            ),
                      onLongPress: () => unawaited(_openLocalPlaylistMenu(pl)),
                      onTap: () => widget.onOpenLocalPlaylist(pl.id),
                    );
                  },
                );
              },
            ),
          ),
        );
      }
    } else if (isDaily) {
      final rawRows = [
        for (final (:source, :item) in interleavedCloudItems(widget.pages))
          CloudMusicRow(source, item),
      ];
      final rows = widget.order != null && widget.itemKey != null
          ? widget.order!.apply(
              rawRows,
              (r) => widget.itemKey!(r.source, r.item),
            )
          : rawRows;
      final errors = widget.pages.entries
          .where((e) => e.value.error != null)
          .toList();

      slivers.add(
        SliverToBoxAdapter(
          child: MobileLibraryCompactBar(
            leading: [?modeTrigger, ?sourceTrigger],
            trailing: [
              if (rows.isNotEmpty)
                MobileLibraryCompactAction(
                  key: const ValueKey('mobile-daily-play-all'),
                  label: tr(context, '播放', 'Play'),
                  semanticsLabel: tr(context, '播放全部', 'Play all'),
                  icon: Icons.play_arrow_rounded,
                  onPressed: () => unawaited(
                    widget.onPlayCloudRows(rows, 0, pickedTrack: false),
                  ),
                ),
              if (autoSources.isNotEmpty)
                MobileLibraryRefreshButton(
                  loading: loading,
                  tooltip: tr(context, '刷新每日推荐', 'Refresh daily picks'),
                  onPressed: () =>
                      unawaited(widget.onRefreshSources(autoSources)),
                ),
            ],
          ),
        ),
      );
      addWebGuidanceSliver();
      if (errors.isNotEmpty) {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 4),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in errors)
                    MobileCloudErrorBar(
                      message:
                          '${mobileCloudSourceLabel(context, entry.key)} · ${entry.value.error}',
                      busy: entry.value.loading,
                      onRetry: () => widget.onRetrySource(entry.key),
                    ),
                ],
              ),
            ),
          ),
        );
      }

      if (rows.isEmpty) {
        slivers.add(
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: loading
                  ? Center(
                      child: Semantics(
                        label: tr(context, '正在读取每日推荐', 'Loading daily picks'),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: t.accent,
                        ),
                      ),
                    )
                  : errors.isNotEmpty
                  ? const SizedBox.shrink()
                  : NeonEmptyState(
                      icon: Icons.calendar_today_rounded,
                      title: tr(context, '今天还没有推荐歌曲', 'No daily picks yet'),
                      description: '',
                      primaryLabel: autoSources.isNotEmpty
                          ? tr(context, '刷新', 'Refresh')
                          : null,
                      onPrimary: autoSources.isNotEmpty
                          ? () =>
                                unawaited(widget.onRefreshSources(autoSources))
                          : null,
                    ),
            ),
          ),
        );
      } else {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, bottomInset),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                final current = widget.deck.current;
                final active =
                    current is TransientTrack &&
                    widget.cloudPlayback.matchesRow(row, current) &&
                    widget.cloudPlayback.isCurrentCloudTrack(current);
                return MobileUnifiedTrackTile(
                  key: ValueKey('mob_daily_${row.key}'),
                  row: row,
                  collections: widget.collections,
                  deck: widget.deck,
                  cloudLibrary: cloud,
                  cloudPlayback: widget.cloudPlayback,
                  accounts: widget.accounts,
                  sense: widget.sense,
                  loadOriginalCovers: widget.loadOriginalCovers,
                  buffering: widget.bufferingKey == row.key,
                  favoriteBusy: widget.favoriteBusyKeys.contains(row.key),
                  onToggleCloudFavorite: widget.onToggleCloudFavorite,
                  onOpenWeb: (r) => widget.onOpenWebItem(r.source, r.item),
                  onPlayExternal: widget.onPlayExternal,
                  onRemove: widget.onRemove,
                  onSearch: widget.onSearch,
                  onTap: () {
                    if (active) {
                      unawaited(mobileGuard(context, widget.deck.toggle));
                    } else {
                      unawaited(
                        widget.onPlayCloudRows(rows, index, pickedTrack: true),
                      );
                    }
                  },
                );
              },
            ),
          ),
        );
      }
    } else {
      // Personal Cloud Playlists (optionally merged with Local Playlists when
      // All sources selected) OR Recommended Playlists.
      final includeLocal = isPersonal && widget.activeSource == null;
      final errors = widget.pages.entries
          .where((e) => e.value.error != null)
          .toList();
      final manualSingle =
          widget.pages.length == 1 &&
          !includeLocal &&
          widget.pages.keys.single.web &&
          !cloud.isAutomaticQq(widget.pages.keys.single);
      final manualWebTracks = manualSingle
          ? widget.accounts
                    .webSnapshot(widget.pages.keys.single.account)
                    ?.tracks ??
                const <AccountItem>[]
          : const <AccountItem>[];

      final rawEntries =
          <
            ({
              CloudSource? source,
              AccountItem? cloudItem,
              LocalPlaylist? localPlaylist,
              String id,
              bool? personalized,
            })
          >[];

      if (isPersonal) {
        final pageList = widget.pages.entries.toList();
        for (var i = 0; ; i++) {
          final before = rawEntries.length;
          for (final entry in pageList) {
            if (i < entry.value.items.length) {
              final item = entry.value.items[i];
              rawEntries.add((
                source: entry.key,
                cloudItem: item,
                localPlaylist: null,
                id:
                    widget.itemKey?.call(entry.key, item) ??
                    '${entry.key.platform.name}:${item.id}',
                personalized: null,
              ));
            }
          }
          if (includeLocal && i < playlists.length) {
            final pl = playlists[i];
            rawEntries.add((
              source: null,
              cloudItem: null,
              localPlaylist: pl,
              id: 'local:${pl.id}',
              personalized: null,
            ));
          }
          if (rawEntries.length == before) break;
        }
      } else {
        for (final (:source, :item) in interleavedCloudItems(widget.pages)) {
          rawEntries.add((
            source: source,
            cloudItem: item,
            localPlaylist: null,
            id:
                widget.itemKey?.call(source, item) ??
                '${source.platform.name}:${item.id}',
            personalized: widget.pages[source]?.personalized ?? false,
          ));
        }
      }

      final orderedEntries = widget.order != null
          ? widget.order!.apply(rawEntries, (e) => e.id)
          : rawEntries;

      slivers.add(
        SliverToBoxAdapter(
          child: MobileLibraryCompactBar(
            leading: [?modeTrigger, ?sourceTrigger],
            trailing: [
              if (includeLocal)
                NeonIconPill(
                  key: const ValueKey('mobile-new-playlist'),
                  icon: Icons.add_rounded,
                  size: 36,
                  iconSize: 20,
                  color: t.ink,
                  tooltip: tr(context, '新建歌单', 'New playlist'),
                  onPressed: () => unawaited(
                    showMobileCreatePlaylistSheet(context, widget.collections),
                  ),
                ),
              if (manualSingle)
                MobileLibraryCompactAction(
                  label: tr(context, '同步', 'Sync'),
                  semanticsLabel: tr(context, '手动同步当前页', 'Sync current page'),
                  icon: Icons.sync_rounded,
                  tone: NeonButtonTone.tonal,
                  onPressed: () =>
                      widget.onSyncWebsite(widget.pages.keys.single),
                )
              else if (autoSources.isNotEmpty)
                MobileLibraryRefreshButton(
                  loading: loading,
                  tooltip: tr(context, '刷新歌单', 'Refresh'),
                  onPressed: () =>
                      unawaited(widget.onRefreshSources(autoSources)),
                ),
            ],
          ),
        ),
      );
      addWebGuidanceSliver();
      if (errors.isNotEmpty) {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 4),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in errors)
                    MobileCloudErrorBar(
                      message:
                          '${mobileCloudSourceLabel(context, entry.key)} · ${entry.value.error}',
                      busy: entry.value.loading,
                      onRetry: () => widget.onRetrySource(entry.key),
                    ),
                ],
              ),
            ),
          ),
        );
      }

      if (orderedEntries.isEmpty && manualWebTracks.isEmpty) {
        slivers.add(
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: loading
                  ? Center(
                      child: Semantics(
                        label: isRec
                            ? tr(
                                context,
                                '正在读取推荐歌单',
                                'Loading featured playlists',
                              )
                            : tr(context, '正在读取歌单', 'Loading playlists'),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: t.accent,
                        ),
                      ),
                    )
                  : errors.isNotEmpty
                  ? const SizedBox.shrink()
                  : NeonEmptyState(
                      icon: isRec
                          ? Icons.auto_awesome_rounded
                          : Icons.queue_music_rounded,
                      title: isRec
                          ? tr(context, '暂无推荐歌单', 'No featured playlists')
                          : tr(context, '暂无歌单', 'No playlists yet'),
                      description: '',
                      primaryLabel: manualSingle
                          ? tr(context, '同步当前页', 'Sync current page')
                          : autoSources.isNotEmpty
                          ? tr(context, '重新加载', 'Reload')
                          : null,
                      onPrimary: manualSingle
                          ? () => widget.onSyncWebsite(widget.pages.keys.single)
                          : autoSources.isNotEmpty
                          ? () =>
                                unawaited(widget.onRefreshSources(autoSources))
                          : null,
                    ),
            ),
          ),
        );
      } else {
        if (orderedEntries.isNotEmpty) {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                pad,
                2,
                pad,
                manualWebTracks.isEmpty ? bottomInset : 16,
              ),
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
                    itemCount: orderedEntries.length,
                    itemBuilder: (context, i) {
                      final entry = orderedEntries[i];
                      final showOrigin = displaySource == null;
                      if (entry.localPlaylist case final pl?) {
                        return NeonShelfCard(
                          key: ValueKey('mob_merged_local_${pl.id}'),
                          width: tileWidth,
                          title: pl.name,
                          subtitle: [
                            if (showOrigin) tr(context, '本地', 'Local'),
                            tr(
                              context,
                              '${pl.tracks.length} 首',
                              englishCount(pl.tracks.length, 'track'),
                            ),
                          ].join(' · '),
                          artwork: PlaylistCollageArt(
                            tracks: pl.tracks,
                            seed: pl.id.hashCode,
                            size: tileWidth,
                          ),
                          artworkSeed: pl.id.hashCode,
                          onQuickPlay: pl.tracks.isEmpty
                              ? null
                              : () => unawaited(
                                  mobileGuard(
                                    context,
                                    () =>
                                        widget.onPlayLocalTracks(pl.tracks, 0),
                                  ),
                                ),
                          onLongPress: () =>
                              unawaited(_openLocalPlaylistMenu(pl)),
                          onTap: () => widget.onOpenLocalPlaylist(pl.id),
                        );
                      }

                      final source = entry.source!;
                      final item = entry.cloudItem!;
                      final isWeb = source.web && !cloud.isAutomaticQq(source);
                      final platformName = localizedPlatformName(
                        context,
                        source.platform,
                      );
                      final rawSub = item.subtitle.trim();
                      final cleanSub = rawSub == platformName ? '' : rawSub;
                      final cardSubtitle = [
                        if (showOrigin) platformName,
                        if (cleanSub.isNotEmpty)
                          cleanSub
                        else if (entry.personalized == true)
                          tr(context, '个性化', 'For you'),
                      ].join(' · ');
                      return NeonShelfCard(
                        key: ValueKey(
                          'mob_cloud_pl_${source.platform.name}_${item.id}',
                        ),
                        width: tileWidth,
                        title: item.name,
                        subtitle: cardSubtitle.isEmpty ? null : cardSubtitle,
                        artwork: CloudPlaylistArt(
                          seed: Object.hash(
                            source.platform,
                            item.id,
                            item.name,
                          ),
                          platform: source.platform,
                          coverUrl: item.coverUrl,
                          loadOriginal: widget.loadOriginalCovers,
                          size: tileWidth,
                          isRecommendation: isRec,
                          isWeb: isWeb,
                          showBadge: false,
                        ),
                        artworkSeed: Object.hash(
                          source.platform,
                          item.id,
                          item.name,
                        ),
                        onTap: () => widget.onOpenCloudPlaylist(source, item),
                      );
                    },
                  );
                },
              ),
            ),
          );
        }

        if (manualWebTracks.isNotEmpty) {
          final webSource = widget.pages.keys.single;
          slivers.add(
            SliverToBoxAdapter(
              child: NeonSectionHeader(
                title: tr(context, '当前官网页已同步曲目', 'Synced web tracks'),
                countLabel: '${manualWebTracks.length}',
              ),
            ),
          );
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 0, pad, bottomInset),
              sliver: SliverList.builder(
                itemCount: manualWebTracks.length,
                itemBuilder: (context, i) {
                  final row = CloudMusicRow(webSource, manualWebTracks[i]);
                  return MobileUnifiedTrackTile(
                    key: ValueKey('mob_web_snap_${row.key}'),
                    row: row,
                    collections: widget.collections,
                    deck: widget.deck,
                    cloudLibrary: cloud,
                    cloudPlayback: widget.cloudPlayback,
                    accounts: widget.accounts,
                    sense: widget.sense,
                    loadOriginalCovers: widget.loadOriginalCovers,
                    buffering: false,
                    favoriteBusy: false,
                    onToggleCloudFavorite: widget.onToggleCloudFavorite,
                    onOpenWeb: (r) => widget.onOpenWebItem(r.source, r.item),
                    onPlayExternal: widget.onPlayExternal,
                    onRemove: widget.onRemove,
                    onSearch: widget.onSearch,
                    onTap: () => widget.onOpenWebItem(row.source, row.item),
                  );
                },
              ),
            ),
          );
        }
      }
    }

    final scrollView = CustomScrollView(
      key: PageStorageKey('mobile-playlists-${widget.activeMode.name}'),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: slivers,
    );

    if (isLocal || autoSources.isEmpty) return scrollView;
    return RefreshIndicator(
      color: t.accent,
      backgroundColor: t.surfaceElevated,
      onRefresh: () => widget.onRefreshSources(autoSources),
      child: scrollView,
    );
  }
}

/// Mobile Local Playlist Detail view with collage header, Play All, Fewer
/// Repeats, Smart Playlist Care, Add Songs, Rename, Delete, and Drag Reorder.
class MobileLocalPlaylistDetailView extends StatefulWidget {
  const MobileLocalPlaylistDetailView({
    required this.playlist,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.sense,
    required this.onBack,
    required this.onDeleted,
    required this.onAccounts,
    required this.onRemove,
    required this.onSearch,
    required this.onPlayAll,
    required this.onPlayTracks,
    required this.onStarting,
    super.key,
  });

  final LocalPlaylist playlist;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final SenseController sense;
  final VoidCallback onBack;
  final VoidCallback onDeleted;
  final VoidCallback onAccounts;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final Future<void> Function(List<MusicRow> savedRows, List<LibraryTrack> live)
  onPlayAll;
  final Future<void> Function(List<LibraryTrack> tracks, int start)
  onPlayTracks;
  final VoidCallback onStarting;

  @override
  State<MobileLocalPlaylistDetailView> createState() =>
      _MobileLocalPlaylistDetailViewState();
}

class _MobileLocalPlaylistDetailViewState
    extends State<MobileLocalPlaylistDetailView> {
  bool _reordering = false;
  bool _rotating = false;

  Future<void> _move(int from, int to) => widget.collections.moveTrack(
    widget.playlist.id,
    from,
    to,
    includeMissing: true,
  );

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final playlist = widget.playlist;
    final tracks = playlist.tracks;
    final missing = widget.collections.missingIn(playlist);
    final savedRows = widget.collections.inspectionRows(
      playlistId: playlist.id,
    );
    final displayed = missing == 0
        ? tracks
        : [for (final r in savedRows) r.track];
    final dur = formatMobileLibraryDuration(context, tracks);
    final artSize = metrics.isCompact ? 86.0 : 104.0;

    Future<void> runRotation() async {
      if (_rotating) return;
      setState(() => _rotating = true);
      try {
        await runMobilePlaylistRotation(
          context,
          store: widget.collections,
          items: savedRows,
          label: playlist.name,
          cloud: widget.cloudLibrary,
          playback: widget.cloudPlayback,
          scope: ('mobile-local-pl', playlist.id),
          onStarting: widget.onStarting,
        );
      } finally {
        if (mounted) setState(() => _rotating = false);
      }
    }

    void openCheck() => unawaited(
      showMobilePlaylistCheckSheet(
        context,
        PlaylistSession(
          widget.collections,
          savedRows,
          cloud: widget.cloudLibrary,
          playback: widget.cloudPlayback,
          scope: ('mobile-local-pl', playlist.id),
        ),
        playlist.name,
        onAccounts: widget.onAccounts,
      ),
    );

    void openPlaylistOptions() => unawaited(
      showNeonActionSheet(
        context,
        title: playlist.name,
        actions: [
          NeonActionItem(
            label: tr(context, '添加歌曲', 'Add songs'),
            icon: Icons.add_rounded,
            onTap: () => unawaited(
              showMobileAddTracksToPlaylistSheet(
                context,
                widget.collections,
                playlist,
              ),
            ),
          ),
          NeonActionItem(
            label: tr(context, '重命名歌单', 'Rename playlist'),
            icon: Icons.edit_outlined,
            onTap: () => unawaited(
              showMobileRenamePlaylistSheet(
                context,
                widget.collections,
                playlist,
              ),
            ),
          ),
          if (displayed.length > 1)
            NeonActionItem(
              label: _reordering
                  ? tr(context, '完成排序', 'Done reordering')
                  : tr(context, '拖动排序歌曲', 'Reorder songs'),
              icon: Icons.swap_vert_rounded,
              onTap: () => setState(() => _reordering = !_reordering),
            ),
          NeonActionItem(
            label: tr(context, '删除歌单', 'Delete playlist'),
            icon: Icons.delete_outline_rounded,
            destructive: true,
            onTap: () async {
              final deleted = await confirmMobileDeletePlaylist(
                context,
                widget.collections,
                playlist,
              );
              if (deleted) widget.onDeleted();
            },
          ),
        ],
      ),
    );

    final header = NeonPageHeader(
      title: _reordering ? tr(context, '调整顺序', 'Reorder') : '',
      onBack: _reordering
          ? () => setState(() => _reordering = false)
          : widget.onBack,
      backTooltip: tr(context, '返回歌单', 'Back to playlists'),
      actions: [
        if (_reordering)
          NeonPillButton(
            label: tr(context, '完成', 'Done'),
            compact: true,
            onPressed: () => setState(() => _reordering = false),
          )
        else ...[
          if (displayed.length > 1)
            NeonIconPill(
              key: const ValueKey('mobile-pl-reorder-toggle'),
              icon: Icons.swap_vert_rounded,
              tooltip: tr(context, '拖动排序', 'Reorder'),
              onPressed: () => setState(() => _reordering = true),
            ),
          NeonIconPill(
            key: const ValueKey('mobile-pl-detail-more'),
            icon: Icons.more_horiz_rounded,
            tooltip: tr(context, '歌单管理', 'Playlist options'),
            onPressed: openPlaylistOptions,
          ),
        ],
      ],
    );

    if (_reordering && displayed.isNotEmpty) {
      return SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Expanded(
              child: ReorderableListView.builder(
                key: ValueKey('mob_pl_reord_tracks_${playlist.id}'),
                buildDefaultDragHandles: false,
                padding: EdgeInsets.fromLTRB(pad, 2, pad, bottomInset),
                itemCount: displayed.length,
                onReorderItem: (oldIndex, newIndex) {
                  if (newIndex == oldIndex) return;
                  NeonHaptics.trigger(NeonHapticKind.selection);
                  unawaited(
                    mobileGuard(context, () => _move(oldIndex, newIndex)),
                  );
                },
                itemBuilder: (context, i) {
                  final track = displayed[i];
                  if (!widget.collections.indexed(track.path)) {
                    return MobileMissingTrackTile(
                      key: ValueKey('reord_miss_${track.path}'),
                      track: track,
                      collections: widget.collections,
                      cloudLibrary: widget.cloudLibrary,
                      cloudPlayback: widget.cloudPlayback,
                      onAccounts: widget.onAccounts,
                      playlist: playlist,
                      dragIndex: i,
                    );
                  }
                  return Container(
                    key: ValueKey('reord_track_${track.path}'),
                    margin: const EdgeInsets.symmetric(vertical: 2),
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
                      trailing: ReorderableDragStartListener(
                        index: i,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.drag_handle_rounded,
                            color: t.muted,
                            size: 22,
                          ),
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

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        key: ValueKey('mob_local_pl_detail_${playlist.id}'),
        slivers: [
          SliverToBoxAdapter(child: header),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 2, pad, 14),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  Row(
                    spacing: 14,
                    children: [
                      NeonArtwork(
                        image: PlaylistCollageArt(
                          tracks: tracks,
                          seed: playlist.id.hashCode,
                          size: artSize,
                        ),
                        seed: playlist.id.hashCode,
                        size: artSize,
                        radius: 16,
                        elevated: true,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 6,
                          children: [
                            Text(
                              playlist.name,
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
                                  '${displayed.length} 首',
                                  englishCount(displayed.length, 'track'),
                                ),
                                if (dur.isNotEmpty) dur,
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
                      if (tracks.isNotEmpty || missing > 0)
                        MobileLibraryCompactAction(
                          key: const ValueKey('mobile-pl-play-all'),
                          label: tr(context, '播放全部', 'Play all'),
                          icon: Icons.play_arrow_rounded,
                          onPressed: () =>
                              unawaited(widget.onPlayAll(savedRows, tracks)),
                        ),
                      if (tracks.isNotEmpty || missing > 0)
                        MobileLibraryCompactAction(
                          key: const ValueKey('mobile-pl-fewer-repeats'),
                          label: tr(context, '少播重复', 'Fewer repeats'),
                          icon: Icons.shuffle_rounded,
                          tone: NeonButtonTone.tonal,
                          loading: _rotating,
                          onPressed: _rotating
                              ? null
                              : () => unawaited(runRotation()),
                        ),
                      if (tracks.isNotEmpty || missing > 0)
                        Badge(
                          isLabelVisible: missing > 0,
                          label: Text('$missing'),
                          backgroundColor: t.warning,
                          child: NeonIconPill(
                            key: const ValueKey('mobile-pl-check'),
                            icon: Icons.playlist_add_check_rounded,
                            filled: true,
                            size: 36,
                            iconSize: 19,
                            tooltip: tr(context, '检查歌单', 'Check playlist'),
                            onPressed: openCheck,
                          ),
                        ),
                      NeonIconPill(
                        key: const ValueKey('mobile-pl-add-songs'),
                        icon: Icons.add_rounded,
                        filled: true,
                        size: 36,
                        iconSize: 20,
                        tooltip: tr(context, '添加歌曲', 'Add songs'),
                        onPressed: () => unawaited(
                          showMobileAddTracksToPlaylistSheet(
                            context,
                            widget.collections,
                            playlist,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (displayed.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: NeonEmptyState(
                  icon: Icons.music_note_rounded,
                  title: tr(context, '还没有歌曲', 'No songs yet'),
                  description: '',
                  primaryLabel: tr(context, '添加歌曲', 'Add songs'),
                  primaryIcon: Icons.add_rounded,
                  onPrimary: () => unawaited(
                    showMobileAddTracksToPlaylistSheet(
                      context,
                      widget.collections,
                      playlist,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 0, pad, bottomInset),
              sliver: SliverList.builder(
                itemCount: displayed.length,
                itemBuilder: (context, i) {
                  final track = displayed[i];
                  if (!widget.collections.indexed(track.path)) {
                    return MobileMissingTrackTile(
                      key: ValueKey('mob_pl_miss_${playlist.id}_${track.path}'),
                      track: track,
                      collections: widget.collections,
                      cloudLibrary: widget.cloudLibrary,
                      cloudPlayback: widget.cloudPlayback,
                      onAccounts: widget.onAccounts,
                      playlist: playlist,
                    );
                  }
                  final active = widget.deck.current?.path == track.path;
                  Future<void> removeFromPl() async {
                    await widget.collections.removeFromPlaylist(
                      playlist.id,
                      track,
                    );
                    if (context.mounted) {
                      showNeonToast(
                        context,
                        tr(context, '已从歌单移除', 'Removed from playlist'),
                      );
                    }
                  }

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
                      onMoveUp: i > 0
                          ? () => unawaited(
                              mobileGuard(context, () => _move(i, i - 1)),
                            )
                          : null,
                      onMoveDown: i < displayed.length - 1
                          ? () => unawaited(
                              mobileGuard(context, () => _move(i, i + 1)),
                            )
                          : null,
                      onRemoveFromPlaylist: removeFromPl,
                    ),
                  );

                  return NeonSwipeActionTile(
                    key: ValueKey('mob_pl_row_${playlist.id}_${track.path}'),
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
                    endActionIcon: Icons.playlist_remove_rounded,
                    endActionLabel: tr(context, '移除', 'Remove'),
                    onEndAction: () =>
                        unawaited(mobileGuard(context, removeFromPl)),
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
                      isPlaying: active && widget.deck.playing,
                      position: widget.deck.position,
                      isFavorite: widget.collections.isFavorite(track),
                      onToggleFavorite: () => unawaited(
                        mobileGuard(
                          context,
                          () => widget.collections.toggleFavorite(track),
                        ),
                      ),
                      onMore: openMenu,
                      onLongPress: openMenu,
                      onTap: () {
                        if (active) {
                          unawaited(mobileGuard(context, widget.deck.toggle));
                        } else {
                          final startIndex = missing == 0
                              ? i
                              : tracks.indexOf(track);
                          if (startIndex >= 0) {
                            unawaited(widget.onPlayTracks(tracks, startIndex));
                          }
                        }
                      },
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

/// Mobile Cloud Playlist / Recommended Playlist Detail view with pull-to-refresh,
/// incremental pagination, Smart Playlist Care, and Fewer Repeats.
class MobileCloudPlaylistDetailView extends StatefulWidget {
  const MobileCloudPlaylistDetailView({
    required this.section,
    required this.source,
    required this.playlist,
    required this.page,
    required this.personalized,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.accounts,
    required this.sense,
    required this.loadOriginalCovers,
    required this.bufferingKey,
    required this.favoriteBusyKeys,
    required this.onBack,
    required this.onRefresh,
    required this.onRetry,
    required this.onLoadMore,
    required this.onPlayAll,
    required this.onPlayTrack,
    required this.onToggleCloudFavorite,
    required this.onPlayExternal,
    required this.onAccounts,
    required this.onRemove,
    required this.onSearch,
    required this.onStarting,
    super.key,
  });

  final CloudSection section;
  final CloudSource source;
  final AccountItem playlist;
  final CloudPage page;
  final bool personalized;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final AccountController accounts;
  final SenseController sense;
  final bool loadOriginalCovers;
  final String? bufferingKey;
  final Set<String> favoriteBusyKeys;
  final VoidCallback onBack;
  final Future<void> Function() onRefresh;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;
  final Future<void> Function(List<MusicRow> rows, {bool Function()? listValid})
  onPlayAll;
  final Future<void> Function(int index) onPlayTrack;
  final Future<void> Function(CloudMusicRow row, bool currentlyLiked)
  onToggleCloudFavorite;
  final Future<void> Function(CloudMusicRow row) onPlayExternal;
  final VoidCallback onAccounts;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final VoidCallback onStarting;

  @override
  State<MobileCloudPlaylistDetailView> createState() =>
      _MobileCloudPlaylistDetailViewState();
}

class _MobileCloudPlaylistDetailViewState
    extends State<MobileCloudPlaylistDetailView> {
  bool _rotating = false;

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.extentAfter < 360 &&
        widget.page.hasMore &&
        !widget.page.loading &&
        widget.page.error == null) {
      widget.onLoadMore();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final bottomInset = NeonDockInset.of(context) + 18;
    final isRec = widget.section == CloudSection.recommendations;
    final playsInApp = widget.cloudPlayback.canPlay(widget.source);
    final items = widget.page.items;
    final rows = [for (final item in items) CloudMusicRow(widget.source, item)];
    final ready =
        widget.page.loaded &&
        !widget.page.loading &&
        !widget.page.hasMore &&
        widget.page.error == null;
    final listValid = widget.cloudLibrary.watchPage(
      widget.section,
      widget.source,
      playlistId: widget.playlist.id,
    );
    final artSize = metrics.isCompact ? 86.0 : 104.0;
    final seed = Object.hash(
      widget.source.platform,
      widget.playlist.id,
      widget.playlist.name,
    );

    Future<void> runRotation() async {
      if (_rotating) return;
      setState(() => _rotating = true);
      try {
        await runMobilePlaylistRotation(
          context,
          store: widget.collections,
          items: rows,
          label: widget.playlist.name,
          cloud: widget.cloudLibrary,
          playback: widget.cloudPlayback,
          complete: ready,
          listValid: listValid,
          scope: ('mobile-cloud-pl', widget.source, widget.playlist.id),
          onStarting: widget.onStarting,
        );
      } finally {
        if (mounted) setState(() => _rotating = false);
      }
    }

    void openCheck() => unawaited(
      showMobilePlaylistCheckSheet(
        context,
        PlaylistSession(
          widget.collections,
          rows,
          cloud: widget.cloudLibrary,
          playback: widget.cloudPlayback,
          complete: ready,
          listValid: listValid,
          scope: ('mobile-cloud-pl', widget.source, widget.playlist.id),
        ),
        widget.playlist.name,
        onAccounts: widget.onAccounts,
        onLoadAll: !ready ? widget.onRetry : null,
      ),
    );

    return SafeArea(
      bottom: false,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: RefreshIndicator(
          color: t.accent,
          backgroundColor: t.surfaceElevated,
          onRefresh: () {
            CloudPlaylistArt.retryMissing(widget.source.platform);
            return widget.onRefresh();
          },
          child: CustomScrollView(
            key: ValueKey(
              'mob_cloud_detail_${widget.source.platform.name}_${widget.playlist.id}',
            ),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: NeonPageHeader(
                  title: '',
                  onBack: widget.onBack,
                  backTooltip: tr(context, '返回歌单', 'Back to playlists'),
                  actions: [
                    NeonIconPill(
                      icon: Icons.refresh_rounded,
                      tooltip: tr(context, '刷新歌单', 'Refresh'),
                      onPressed: widget.page.loading
                          ? null
                          : () {
                              CloudPlaylistArt.retryMissing(
                                widget.source.platform,
                              );
                              unawaited(widget.onRefresh());
                            },
                    ),
                  ],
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
                        spacing: 14,
                        children: [
                          NeonArtwork(
                            image: CloudPlaylistArt(
                              seed: seed,
                              platform: widget.source.platform,
                              coverUrl: widget.playlist.coverUrl,
                              loadOriginal: widget.loadOriginalCovers,
                              size: artSize,
                              isRecommendation: isRec,
                              showBadge: false,
                            ),
                            seed: seed,
                            size: artSize,
                            radius: 16,
                            elevated: true,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 6,
                              children: [
                                Text(
                                  widget.playlist.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: NeonTypography.titleLarge(
                                    t,
                                    compact: metrics.isCompact,
                                  ),
                                ),
                                Row(
                                  spacing: 6,
                                  children: [
                                    AccountPlatformIcon(
                                      platform: widget.source.platform,
                                      size: 15,
                                    ),
                                    Expanded(
                                      child: Text(
                                        [
                                          mobileCloudSourceLabel(
                                            context,
                                            widget.source,
                                          ),
                                          if (isRec && widget.personalized)
                                            tr(context, '个性化', 'For you'),
                                          if (widget.page.loaded)
                                            tr(
                                              context,
                                              '${items.length}${widget.page.hasMore ? "+" : ""} 首',
                                              '${items.length}${widget.page.hasMore ? "+" : ""} tracks',
                                            ),
                                        ].join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: NeonTypography.bodySmall(t),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (playsInApp && items.isNotEmpty)
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            MobileLibraryCompactAction(
                              key: const ValueKey('mobile-cloud-pl-play-all'),
                              label: tr(context, '播放全部', 'Play all'),
                              icon: Icons.play_arrow_rounded,
                              onPressed: () => unawaited(
                                widget.onPlayAll(rows, listValid: listValid),
                              ),
                            ),
                            MobileLibraryCompactAction(
                              key: const ValueKey(
                                'mobile-cloud-pl-fewer-repeats',
                              ),
                              label: tr(context, '少播重复', 'Fewer repeats'),
                              icon: Icons.shuffle_rounded,
                              tone: NeonButtonTone.tonal,
                              loading: _rotating,
                              onPressed: _rotating
                                  ? null
                                  : () => unawaited(runRotation()),
                            ),
                            NeonIconPill(
                              key: const ValueKey('mobile-cloud-pl-check'),
                              icon: Icons.playlist_add_check_rounded,
                              filled: true,
                              size: 36,
                              iconSize: 19,
                              tooltip: tr(context, '检查歌单', 'Check playlist'),
                              onPressed: openCheck,
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              if (widget.page.error != null && items.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  sliver: SliverToBoxAdapter(
                    child: MobileCloudErrorBar(
                      message: widget.page.error!,
                      busy: widget.page.loading,
                      onRetry: widget.onRetry,
                    ),
                  ),
                ),
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomInset),
                    child: widget.page.loading
                        ? Center(
                            child: Semantics(
                              label: tr(context, '正在读取歌单', 'Loading playlist'),
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: t.accent,
                              ),
                            ),
                          )
                        : widget.page.error != null
                        ? NeonEmptyState(
                            icon: Icons.cloud_off_rounded,
                            title: tr(
                              context,
                              '未能读取歌单',
                              'Could not load playlist',
                            ),
                            description: widget.page.error!,
                            primaryLabel: tr(context, '重试', 'Retry'),
                            primaryIcon: Icons.refresh_rounded,
                            onPrimary: widget.onRetry,
                          )
                        : NeonEmptyState(
                            icon: Icons.music_note_rounded,
                            title: tr(
                              context,
                              '暂无可展示曲目',
                              'No tracks available',
                            ),
                            description: '',
                            primaryLabel: tr(context, '重新加载', 'Reload'),
                            onPrimary: () => unawaited(widget.onRefresh()),
                          ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 0, pad, bottomInset),
                  sliver: SliverList.builder(
                    itemCount:
                        rows.length +
                        (widget.page.hasMore || widget.page.loading ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == rows.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Center(
                            child: widget.page.loading
                                ? SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: t.accent,
                                    ),
                                  )
                                : NeonPillButton(
                                    label: tr(context, '加载更多', 'Load more'),
                                    tone: NeonButtonTone.secondary,
                                    compact: true,
                                    onPressed: widget.onLoadMore,
                                  ),
                          ),
                        );
                      }
                      final row = rows[index];
                      return MobileUnifiedTrackTile(
                        key: ValueKey('mob_cloud_det_${row.key}'),
                        row: row,
                        collections: widget.collections,
                        deck: widget.deck,
                        cloudLibrary: widget.cloudLibrary,
                        cloudPlayback: widget.cloudPlayback,
                        accounts: widget.accounts,
                        sense: widget.sense,
                        loadOriginalCovers: widget.loadOriginalCovers,
                        buffering: widget.bufferingKey == row.key,
                        favoriteBusy: widget.favoriteBusyKeys.contains(row.key),
                        onToggleCloudFavorite: widget.onToggleCloudFavorite,
                        onOpenWeb: null,
                        onPlayExternal: widget.onPlayExternal,
                        onRemove: widget.onRemove,
                        onSearch: widget.onSearch,
                        onTap: () => unawaited(widget.onPlayTrack(index)),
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
}
