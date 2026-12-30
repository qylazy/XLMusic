import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../accounts.dart';
import '../app_language.dart';
import '../cloud_art_preference.dart';
import '../cloud_collection.dart';
import '../cloud_library.dart';
import '../cloud_playback.dart';
import '../collection_page.dart' show connectionIssueText;
import '../collection_store.dart';
import '../library.dart';
import '../playback.dart';
import '../playlist_health.dart';
import '../playlist_order.dart';
import '../playlist_search.dart';
import '../plugin_features.dart';
import '../plugin_registry.dart';
import '../sense/controller.dart';
import '../unified_music.dart';
import 'library_actions.dart';
import 'library_collections.dart';
import 'library_local.dart';
import 'neon.dart';

export 'library_actions.dart'
    show
        confirmMobileClearHistory,
        confirmMobileDeletePlaylist,
        mobileGuard,
        showMobileAddToPlaylistSheet,
        showMobileAddTracksToPlaylistSheet,
        showMobileCreatePlaylistSheet,
        showMobileEditTagsSheet,
        showMobilePluginTracksSheet,
        showMobileRenamePlaylistSheet,
        showMobileSpotifyDeviceSheet,
        showMobileTrackActions,
        showMobileTrackInfoSheet;
export 'library_care.dart'
    show
        mobileTrackConcernLabel,
        runMobilePlaylistRotation,
        showMobilePlaylistCheckSheet;
export 'library_local_mix.dart'
    show
        NeonLocalAnalysisCard,
        showMobileLocalAudioSheet,
        showMobileLocalMixSheet;

/// Top-level mobile Library segments inside [MobileLibraryPage].
enum MobileLibrarySection {
  library,
  favorites,
  playlists,
  albums,
  artists,
  history,
}

typedef _CloudPlaylistDetail = ({
  CloudSection section,
  CloudSource source,
  AccountItem item,
  bool personalized,
  String? accountId,
  AccountWebSnapshot? webSnapshot,
});

typedef _WebGuidanceState = ({
  CloudSection section,
  CloudSource source,
  String targetName,
  String? statusMessage,
});

typedef _CoverSession = ({
  CloudSource source,
  String? accountId,
  AccountWebSnapshot? snapshot,
});

/// Full-featured Android "曲库 / Library" experience designed as the `body` of
/// [NeonAppScaffold].
///
/// Reserves bottom clearance via [NeonDockInset.of] across every scrollable
/// list and detail view, adapts seamlessly to compact phones, landscape rails,
/// large text scaling, light/dark themes, and Simplified Chinese / English.
class MobileLibraryPage extends StatefulWidget {
  const MobileLibraryPage({
    super.key,
    required this.catalog,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.accounts,
    required this.plugins,
    required this.sense,
    required this.onImport,
    required this.onAccounts,
    required this.onSettings,
    required this.onRemove,
    required this.onSearch,
    this.initialSection = 'library',
    this.initialPlaylist,
    this.onClosePlaylist,
    this.manageBack = true,
    this.loadOriginalCovers,
  });

  final Catalog catalog;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final AccountController accounts;
  final PluginRegistry plugins;
  final SenseController sense;
  final VoidCallback onImport;
  final VoidCallback onAccounts;
  final VoidCallback onSettings;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;

  /// Optional starting section (`library`, `favorites`, `playlists`, `albums`,
  /// `artists`, `history`, `daily`, `recommendations`).
  final String initialSection;
  final PlaylistSearchResult? initialPlaylist;
  final VoidCallback? onClosePlaylist;
  final bool manageBack;

  /// Optional override for loading original cloud covers. Defaults to
  /// [CloudArtPreference.enabledOf].
  final bool? loadOriginalCovers;

  @override
  State<MobileLibraryPage> createState() => MobileLibraryPageState();
}

/// Public state for [MobileLibraryPage] exposing [open] for external navigation
/// via a `GlobalKey<MobileLibraryPageState>`.
class MobileLibraryPageState extends State<MobileLibraryPage> {
  MobileLibrarySection _section = MobileLibrarySection.library;
  String? _selectedPlaylistId;
  String? _selectedAlbumKey;
  String? _selectedArtistKey;

  bool _favoritesPreferLocal = false;
  CloudSource? _selectedFavoriteSource;
  PlaylistViewMode? _playlistMode;
  final Map<CloudSection, CloudSource> _selectedSources = {};
  _CloudPlaylistDetail? _selectedCloudPlaylist;
  _WebGuidanceState? _webGuidance;

  final Set<({CloudSection section, CloudSource source, String? playlistId})>
  _scheduledCloudLoads = {};
  final Map<CloudSource, _CoverSession> _coverSessions = {};
  final Map<CloudSection, AccountWebSnapshot> _requestedSnapshots = {};

  ({Object token, String key})? _buffering;
  final Set<String> _favoriteWrites = {};

  bool get _hasDetail =>
      _selectedPlaylistId != null ||
      _selectedCloudPlaylist != null ||
      _selectedAlbumKey != null ||
      _selectedArtistKey != null;

  @override
  void initState() {
    super.initState();
    widget.cloudLibrary.addListener(_onCloudChanged);
    final target = widget.initialPlaylist;
    _applyOpen(
      target?.section.name ?? widget.initialSection,
      source: target?.source,
      playlistId: target?.local?.id,
      playlist: target?.source == null ? null : target?.item,
    );
  }

  @override
  void didUpdateWidget(MobileLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cloudLibrary != widget.cloudLibrary) {
      oldWidget.cloudLibrary.removeListener(_onCloudChanged);
      widget.cloudLibrary.addListener(_onCloudChanged);
      _resetCloudTransientState();
      _favoritesPreferLocal = false;
      _selectedFavoriteSource = null;
      _selectedSources.clear();
      _playlistMode = null;
    }
  }

  @override
  void dispose() {
    widget.cloudLibrary.removeListener(_onCloudChanged);
    _resetCoverSession();
    super.dispose();
  }

  /// Navigates directly to a library section, cloud source, local playlist
  /// detail (`playlistId`), or platform playlist detail (`playlist`).
  ///
  /// Supported [section] values:
  /// `library`, `favorites`, `playlists`, `albums`, `artists`, `history`,
  /// `daily`, `recommendations`.
  void open(
    String section, {
    CloudSource? source,
    String? playlistId,
    AccountItem? playlist,
  }) {
    if (!mounted) return;
    setState(() {
      _applyOpen(
        section,
        source: source,
        playlistId: playlistId,
        playlist: playlist,
      );
    });
  }

  /// Closes any open detail subpage and returns to the current section root.
  bool popToRoot() {
    if (!mounted || !_hasDetail) return false;
    setState(_clearDetails);
    return true;
  }

  void _clearDetails() {
    _selectedPlaylistId = null;
    _selectedCloudPlaylist = null;
    _selectedAlbumKey = null;
    _selectedArtistKey = null;
  }

  void _applyOpen(
    String rawSection, {
    CloudSource? source,
    String? playlistId,
    AccountItem? playlist,
  }) {
    final normalized = rawSection.trim().toLowerCase();
    final cloud = widget.cloudLibrary;
    _clearDetails();
    _webGuidance = null;

    switch (normalized) {
      case 'favorites':
        _section = MobileLibrarySection.favorites;
        if (source != null &&
            cloud.sources(CloudSection.favorites).contains(source)) {
          _favoritesPreferLocal = false;
          _selectedFavoriteSource = source;
        } else {
          _favoritesPreferLocal = false;
          _selectedFavoriteSource = null;
        }
      case 'localplaylists':
        _section = MobileLibrarySection.playlists;
        _playlistMode = PlaylistViewMode.local;
        _selectedPlaylistId = playlistId;
      case 'playlists':
        _section = MobileLibrarySection.playlists;
        if (playlistId != null && playlistId.isNotEmpty) {
          _playlistMode = PlaylistViewMode.local;
          _selectedPlaylistId = playlistId;
        } else if (source != null) {
          _openCloudPlaylistTarget(
            cloud,
            CloudSection.playlists,
            source,
            playlist,
          );
        } else {
          _playlistMode = null;
          _selectedSources.remove(CloudSection.playlists);
        }
      case 'daily':
        _section = MobileLibrarySection.playlists;
        _playlistMode = PlaylistViewMode.daily;
        if (source != null &&
            cloud.sources(CloudSection.daily).contains(source)) {
          _selectedSources[CloudSection.daily] = source;
        } else {
          _selectedSources.remove(CloudSection.daily);
        }
      case 'recommendations':
        _section = MobileLibrarySection.playlists;
        _playlistMode = PlaylistViewMode.recommendations;
        if (source != null &&
            cloud.sources(CloudSection.recommendations).contains(source)) {
          _selectedSources[CloudSection.recommendations] = source;
          if (playlist != null && !source.web) {
            final page = cloud.page(CloudSection.recommendations, source);
            final matched = page.items
                .where((item) => item.id == playlist.id)
                .firstOrNull;
            final session = _sessionFor(cloud, source);
            _selectedCloudPlaylist = (
              section: CloudSection.recommendations,
              source: source,
              item: matched ?? playlist,
              personalized: page.personalized,
              accountId: session.accountId,
              webSnapshot: session.snapshot,
            );
          }
        } else {
          _selectedSources.remove(CloudSection.recommendations);
        }
      case 'albums':
        _section = MobileLibrarySection.albums;
      case 'artists':
        _section = MobileLibrarySection.artists;
      case 'history':
        _section = MobileLibrarySection.history;
      case 'library':
      default:
        _section = MobileLibrarySection.library;
    }
  }

  void _openCloudPlaylistTarget(
    CloudLibrary cloud,
    CloudSection section,
    CloudSource source,
    AccountItem? playlist,
  ) {
    if (!cloud.sources(section).contains(source)) {
      if (source.platform is PluginPlatform) {
        for (final mode in const [
          PlaylistViewMode.recommendations,
          PlaylistViewMode.daily,
        ]) {
          if (cloud.sources(mode.section!).contains(source)) {
            _playlistMode = mode;
            _selectedSources[mode.section!] = source;
            return;
          }
        }
      }
      return;
    }
    _playlistMode = PlaylistViewMode.cloudPlaylists;
    _selectedSources[section] = source;
    if (playlist != null && (!source.web || cloud.isAutomaticQq(source))) {
      final page = cloud.page(section, source);
      final matched = page.items
          .where((item) => item.id == playlist.id)
          .firstOrNull;
      final target =
          matched ??
          (source.web
              ? cloud.accounts
                        .webSnapshot(source.account)
                        ?.playlists
                        .where((item) => item.id == playlist.id)
                        .firstOrNull ??
                    playlist
              : playlist);
      final session = _sessionFor(cloud, source);
      _selectedCloudPlaylist = (
        section: section,
        source: source,
        item: target,
        personalized: page.personalized,
        accountId: session.accountId,
        webSnapshot: session.snapshot,
      );
    }
  }

  _CoverSession _sessionFor(CloudLibrary cloud, CloudSource source) => (
    source: source,
    accountId: source.state(cloud.accounts)?.profile?.id,
    snapshot: source.web
        ? cloud.accounts.webSnapshot(source.account)
        : source.platform == AccountPlatform.qq
        ? cloud.accounts.qqRecommendationsWebsite
        : null,
  );

  void _resetCoverSession() {
    if (_coverSessions.isEmpty) return;
    _coverSessions.clear();
    CloudPlaylistArt.clearCache();
  }

  void _resetCloudTransientState() {
    _selectedCloudPlaylist = null;
    _webGuidance = null;
    _scheduledCloudLoads.clear();
    _requestedSnapshots.clear();
    _resetCoverSession();
  }

  void _onCloudChanged() {
    if (!mounted) return;
    final cloud = widget.cloudLibrary;
    var dirty = false;

    final favSources = cloud.sources(CloudSection.favorites);
    if (favSources.isEmpty) {
      if (_selectedFavoriteSource != null || _favoritesPreferLocal) {
        _selectedFavoriteSource = null;
        _favoritesPreferLocal = false;
        dirty = true;
      }
    } else if (_selectedFavoriteSource != null &&
        !favSources.contains(_selectedFavoriteSource)) {
      _selectedFavoriteSource = null;
      if (_webGuidance?.section == CloudSection.favorites) {
        _webGuidance = null;
      }
      dirty = true;
    }

    _selectedSources.removeWhere(
      (section, source) => !cloud.sources(section).contains(source),
    );
    if (_playlistMode != null &&
        _playlistMode != PlaylistViewMode.local &&
        cloud.sources(_playlistMode!.section!).isEmpty) {
      _playlistMode = null;
      dirty = true;
    }

    if (_selectedCloudPlaylist case final detail?) {
      if (!_isCloudDetailValid(cloud, detail)) {
        _selectedCloudPlaylist = null;
        dirty = true;
      }
    }

    if (_webGuidance case final guidance?) {
      final st = cloud.accounts.state(guidance.source.account);
      if (!st.installed ||
          !st.enabled ||
          !st.capabilities.canOpenWebsite ||
          cloud.isAutomaticQq(guidance.source)) {
        _webGuidance = null;
        dirty = true;
      }
    }

    if (_coverSessions.entries.any(
      (entry) =>
          _sessionFor(cloud, entry.key) != entry.value ||
          !CloudSection.values.any(
            (section) => cloud.sources(section).contains(entry.key),
          ),
    )) {
      _resetCoverSession();
    }
    _requestedSnapshots.removeWhere(
      (_, snapshot) =>
          snapshot != cloud.accounts.webSnapshot(AccountPlatform.qq),
    );

    if (dirty) setState(() {});
  }

  bool _isCloudDetailValid(CloudLibrary cloud, _CloudPlaylistDetail detail) {
    final validSources = cloud.sources(detail.section);
    if (!validSources.contains(detail.source)) return false;
    if (detail.source.web) {
      return cloud.isAutomaticQq(detail.source) &&
          cloud.accounts.webSnapshot(detail.source.account) ==
              detail.webSnapshot;
    }
    final currentAccountId = detail.source.state(cloud.accounts)?.profile?.id;
    if (currentAccountId != detail.accountId) return false;
    if (detail.section == CloudSection.recommendations &&
        detail.source.platform == AccountPlatform.qq &&
        cloud.accounts.qqRecommendationsWebsite != detail.webSnapshot) {
      return false;
    }
    return true;
  }

  void _ensureCloudLoaded(
    CloudLibrary cloud,
    CloudSection section,
    CloudSource source, {
    String? playlistId,
  }) {
    final session = _sessionFor(cloud, source);
    _coverSessions[source] = session;
    if (source.web && !cloud.isAutomaticQq(source)) return;
    final preview =
        source.web &&
            playlistId == null &&
            (section == CloudSection.playlists ||
                section == CloudSection.favorites)
        ? session.snapshot
        : null;

    bool needsLoad() {
      final page = cloud.page(section, source, playlistId: playlistId);
      if (page.loading || page.error != null) return false;
      return !page.loaded ||
          page.hasMore ||
          (preview != null && _requestedSnapshots[section] != preview);
    }

    final key = (section: section, source: source, playlistId: playlistId);
    if (!needsLoad() || !_scheduledCloudLoads.add(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.cloudLibrary != cloud ||
          !_scheduledCloudLoads.remove(key)) {
        return;
      }
      if (!cloud.sources(section).contains(source) ||
          _sessionFor(cloud, source) != session ||
          !needsLoad()) {
        return;
      }
      if (preview != null) _requestedSnapshots[section] = preview;
      unawaited(cloud.loadAll(section, source, playlistId: playlistId));
    });
  }

  void _selectSection(MobileLibrarySection next) {
    if (_section == next && !_hasDetail) return;
    setState(() {
      _section = next;
      _clearDetails();
      _webGuidance = null;
    });
  }

  Future<void> _playCatalog({
    LibraryTrack? anchor,
    bool shuffle = false,
  }) async {
    await mobileGuard(context, () async {
      final List<LibraryTrack> all;
      try {
        all = await widget.catalog.allTracks();
      } on CatalogRequestCancelled {
        return;
      }
      if (!mounted || all.isEmpty) return;
      if (shuffle) {
        final start = Random().nextInt(all.length);
        await widget.deck.openQueue(all, start, mode: PlayMode.shuffle);
        return;
      }
      var start = 0;
      if (anchor != null) {
        final found = all.indexWhere((t) => t.path == anchor.path);
        if (found < 0) return;
        start = found;
      }
      if (anchor == null) {
        await widget.deck.openQueue(all, start);
      } else {
        await widget.deck.open(all, start);
      }
    });
  }

  Future<void> _playLocalTracks(List<LibraryTrack> tracks, int start) async {
    if (tracks.isEmpty) return;
    widget.catalog.cancelAllTracks();
    await widget.deck.open(tracks, start.clamp(0, tracks.length - 1));
  }

  Future<void> _playLocalQueue(List<LibraryTrack> tracks, int start) async {
    if (tracks.isEmpty) return;
    widget.catalog.cancelAllTracks();
    await widget.deck.openQueue(tracks, start.clamp(0, tracks.length - 1));
  }

  Future<void> _shuffleLocalTracks(List<LibraryTrack> tracks) async {
    if (tracks.isEmpty) return;
    widget.catalog.cancelAllTracks();
    final start = Random().nextInt(tracks.length);
    await widget.deck.openQueue(tracks, start, mode: PlayMode.shuffle);
  }

  bool _canQueueRow(MusicRow row) => switch (row) {
    LocalMusicRow() => true,
    CloudMusicRow(:final source) => widget.cloudPlayback.canPlay(source),
  };

  Future<void> _playRows(
    List<MusicRow> rows,
    int index, {
    bool repeatAll = false,
    bool pickedTrack = true,
  }) async {
    if (index < 0 || index >= rows.length) return;
    final row = rows[index];
    if (_buffering?.key == row.key) return;
    widget.catalog.cancelAllTracks();
    final token = Object();
    if (row is CloudMusicRow) {
      setState(() => _buffering = (token: token, key: row.key));
    }
    try {
      final skipped = rows.where((r) => !_canQueueRow(r)).length;
      if (skipped > 0 && mounted) {
        showNeonToast(
          context,
          tr(
            context,
            '已跳过 $skipped 首暂无法在应用内播放的歌曲',
            'Skipped $skipped unavailable tracks',
          ),
        );
      }
      await widget.cloudPlayback.playRows(
        rows,
        index,
        repeatAll: repeatAll,
        pickedTrack: pickedTrack,
      );
    } catch (error) {
      if (mounted) {
        showNeonToast(
          context,
          sanitizeCloudActionError(
            error,
            fallback: tr(context, '播放失败，请重试', 'Playback failed. Try again.'),
          ),
          tone: NeonNoticeTone.danger,
        );
      }
    } finally {
      if (mounted && _buffering?.token == token) {
        setState(() => _buffering = null);
      }
    }
  }

  Future<void> _playChosen(
    List<MusicRow> rows, {
    bool repeatAll = false,
    bool Function()? listValid,
  }) async {
    final session = PlaylistSession(
      widget.collections,
      rows,
      cloud: widget.cloudLibrary,
      playback: widget.cloudPlayback,
      listValid: listValid,
    );
    final versions = widget.collections.versions;
    final snapshot = widget.deck.tracks;
    final cursor = widget.deck.index;
    widget.catalog.cancelAllTracks();
    try {
      await session.check(targetsOnly: true);
      if (!mounted ||
          !session.active ||
          !identical(versions, widget.collections.versions) ||
          !identical(widget.deck.tracks, snapshot) ||
          widget.deck.index != cursor) {
        return;
      }
      final chosen = session.ordinary();
      final first = chosen.indexWhere(_canQueueRow);
      if (first < 0) {
        showNeonToast(
          context,
          tr(
            context,
            '没有可播放的版本，请先检查歌单',
            'No playable versions. Check this list first.',
          ),
          tone: NeonNoticeTone.warning,
        );
        return;
      }
      if (chosen.every((r) => r is LocalMusicRow) && !repeatAll) {
        await _playLocalQueue(
          chosen.whereType<LocalMusicRow>().map((r) => r.track).toList(),
          first,
        );
        return;
      }
      await _playRows(chosen, first, repeatAll: repeatAll, pickedTrack: false);
    } finally {
      session.close();
    }
  }

  Future<void> _toggleCloudFavorite(
    CloudMusicRow row,
    bool currentlyLiked,
  ) async {
    if (_favoriteWrites.contains(row.key)) return;
    if (widget.collections.canBookmark(row)) {
      await mobileGuard(context, () async {
        await widget.collections.toggleBookmark(row);
        if (mounted) {
          showNeonToast(
            context,
            widget.collections.bookmarked(row)
                ? tr(context, '已收藏到本机', 'Saved to local favorites')
                : tr(context, '已取消收藏', 'Removed from favorites'),
            tone: NeonNoticeTone.success,
          );
        }
      });
      return;
    }
    if (!row.source.canFavorite(widget.accounts)) return;
    setState(() => _favoriteWrites.add(row.key));
    try {
      await widget.cloudLibrary.setFavorite(
        row.source,
        row.item,
        !currentlyLiked,
        canWrite: () => mounted && row.source.canFavorite(widget.accounts),
      );
      if (mounted) {
        showNeonToast(
          context,
          !currentlyLiked
              ? tr(context, '已加入喜欢', 'Added to favorites')
              : tr(context, '已取消喜欢', 'Removed from favorites'),
          tone: NeonNoticeTone.success,
        );
      }
    } catch (error) {
      if (mounted) {
        showNeonToast(
          context,
          sanitizeCloudActionError(
            error,
            fallback: tr(context, '收藏操作失败，请重试', 'Could not update favorite'),
          ),
          tone: NeonNoticeTone.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _favoriteWrites.remove(row.key));
    }
  }

  Future<void> _playExternal(CloudMusicRow row) async {
    await mobileGuard(context, () async {
      try {
        await widget.accounts.play(row.source.account, row.item.id);
      } on AccountException catch (error) {
        if (error.code == AccountErrorCode.noDevice &&
            row.source.account == AccountPlatform.spotify &&
            mounted) {
          await showMobileSpotifyDeviceSheet(
            context,
            widget.accounts,
            trackId: row.item.id,
          );
          return;
        }
        rethrow;
      }
    });
  }

  Future<void> _openCloudWebItem(
    CloudSection section,
    CloudSource source,
    AccountItem item,
  ) async {
    if (!source.web || widget.cloudLibrary.isAutomaticQq(source)) return;
    await mobileGuard(context, () async {
      await widget.accounts.navigateWebsite(source.account, item.id);
      if (!mounted) return;
      setState(() {
        _webGuidance = (
          section: section,
          source: source,
          targetName: item.name,
          statusMessage: null,
        );
      });
    });
  }

  Future<void> _syncCloudWebsite(
    CloudSection section,
    CloudSource source,
  ) async {
    if (!source.web || widget.cloudLibrary.isAutomaticQq(source)) return;
    final mergedPlaylists =
        section == CloudSection.playlists &&
        !_selectedSources.containsKey(section);
    await mobileGuard(context, () async {
      await widget.accounts.syncWebsite(source.account);
      if (!mounted) return;
      final snapshot = widget.accounts.webSnapshot(source.account);
      final platformName = widget.accounts
          .state(source.account)
          .capabilities
          .name;
      if (snapshot != null && snapshot.state == 'signedIn') {
        if (section == CloudSection.favorites && !snapshot.showsFavorites) {
          final hint = tr(
            context,
            '「$platformName」官网页已登录，但当前页不是「我喜欢的」曲目列表；请在官网切换后再同步。',
            'Open Favorites on $platformName website, then sync again.',
          );
          setState(() {
            _webGuidance = (
              section: section,
              source: source,
              targetName: _webGuidance?.targetName ?? platformName,
              statusMessage: hint,
            );
          });
          showNeonToast(context, hint, tone: NeonNoticeTone.warning);
          return;
        }
        setState(() {
          if (_webGuidance?.source == source) _webGuidance = null;
          if (section == CloudSection.favorites) {
            _favoritesPreferLocal = false;
            _selectedFavoriteSource = source;
          } else {
            _playlistMode = PlaylistViewMode.cloudPlaylists;
            if (!mergedPlaylists) {
              _selectedSources[CloudSection.playlists] = source;
            }
          }
        });
        return;
      }

      final detail = snapshot?.state == 'signedOut'
          ? tr(
              context,
              '「$platformName」官方隔离窗口尚未登录，请在官网完成后再同步当前页。',
              'Sign in to $platformName first, then sync the current page.',
            )
          : snapshot?.state == 'loading'
          ? tr(
              context,
              '「$platformName」官网页仍在加载中，请稍候再同步。',
              'Wait for $platformName to finish loading, then sync.',
            )
          : tr(
              context,
              '「$platformName」当前官网页未检测到可同步的曲库内容。',
              'No library content detected on this $platformName page.',
            );
      setState(() {
        _webGuidance = (
          section: section,
          source: source,
          targetName: _webGuidance?.targetName ?? platformName,
          statusMessage: detail,
        );
      });
      showNeonToast(context, detail, tone: NeonNoticeTone.warning);
    });
  }

  ({CloudSource source, String targetName, String? statusMessage})?
  _activeGuidanceFor(CloudSection section) {
    final g = _webGuidance;
    if (g == null || g.section != section) return null;
    final st = widget.accounts.state(g.source.account);
    if (!st.installed ||
        !st.enabled ||
        !st.capabilities.canOpenWebsite ||
        widget.cloudLibrary.isAutomaticQq(g.source)) {
      return null;
    }
    return (
      source: g.source,
      targetName: g.targetName,
      statusMessage: g.statusMessage,
    );
  }

  PlaylistOrder _displayOrder(String group, List<String> ids) => PlaylistOrder(
    group,
    widget.collections.displayOrder(group),
    (from, to) => unawaited(
      mobileGuard(
        context,
        () => widget.collections.moveDisplayItem(group, ids, from, to),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final body = ListenableBuilder(
      listenable: Listenable.merge([
        widget.catalog,
        widget.collections,
        widget.deck,
        widget.cloudLibrary,
        widget.accounts,
        widget.plugins,
      ]),
      builder: (context, _) => _buildContent(context),
    );

    final withPop = !widget.manageBack
        ? body
        : PopScope(
            canPop: !_hasDetail,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && _hasDetail) popToRoot();
            },
            child: body,
          );

    if (PluginFeatures.maybeOf(context) != null) return withPop;
    return PluginFeatures(
      registry: widget.plugins,
      onSearch: (query, {required artists}) => widget.onSearch(query, artists),
      onAction: (ctx, platform, track, action) => unawaited(
        showMobilePluginTracksSheet(
          ctx,
          platform: platform,
          track: track,
          action: action,
          deck: widget.deck,
          collections: widget.collections,
          cloudPlayback: widget.cloudPlayback,
          cloudLibrary: widget.cloudLibrary,
          sense: widget.sense,
          onRemove: widget.onRemove,
          onSearch: widget.onSearch,
        ),
      ),
      child: withPop,
    );
  }

  Widget _buildContent(BuildContext context) {
    final covers =
        widget.loadOriginalCovers ?? CloudArtPreference.enabledOf(context);

    // 1. Sub-page details take full body with clean back navigation.
    final detailWidget = _buildActiveDetail(context, covers);
    return NeonDetailSwitch(
      detail: detailWidget != null,
      child: detailWidget == null
          ? _buildRoot(context, covers)
          : KeyedSubtree(
              key: ValueKey(_detailTransitionKey),
              child: detailWidget,
            ),
    );
  }

  Widget _buildRoot(BuildContext context, bool covers) {
    // 2. Root Library shell with compact/editorial header + 6-tab switcher.
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final issues = widget.accounts.connectionIssues;
    final showIssueWarn =
        issues.isNotEmpty &&
        (_section == MobileLibrarySection.favorites ||
            _section == MobileLibrarySection.playlists);

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              pad,
              metrics.isLowHeight ? 2 : 6,
              pad,
              metrics.isLowHeight ? 4 : 6,
            ),
            child: Row(
              spacing: 4,
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      tr(context, '曲库', 'Library'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metrics.isLowHeight
                          ? NeonTypography.titleLarge(
                              t,
                              compact: metrics.isCompact,
                            )
                          : NeonTypography.displayLarge(
                              t,
                              compact: metrics.isCompact,
                            ),
                    ),
                  ),
                ),
                NeonIconPill(
                  key: const ValueKey('mobile-library-import'),
                  icon: Icons.add_rounded,
                  size: 40,
                  filled: true,
                  tooltip: tr(context, '导入本地音乐', 'Import music'),
                  onPressed: widget.onImport,
                ),
                Badge(
                  isLabelVisible: issues.isNotEmpty,
                  backgroundColor: t.warning,
                  smallSize: 8,
                  child: NeonIconPill(
                    key: const ValueKey('mobile-library-accounts'),
                    icon: Icons.cloud_outlined,
                    size: 40,
                    tooltip: tr(context, '平台账号', 'Music accounts'),
                    onPressed: widget.onAccounts,
                  ),
                ),
                NeonIconPill(
                  key: const ValueKey('mobile-library-settings'),
                  icon: Icons.settings_outlined,
                  size: 40,
                  tooltip: tr(context, '设置', 'Settings'),
                  onPressed: widget.onSettings,
                ),
              ],
            ),
          ),
          MobileLibrarySectionBar<MobileLibrarySection>(
            key: const ValueKey('mobile-library-segments'),
            selected: _section,
            onChanged: _selectSection,
            moreTooltip: tr(context, '更多分类', 'More sections'),
            sheetTitle: tr(context, '曲库分类', 'Library sections'),
            items: [
              MobileLibraryTabItem(
                value: MobileLibrarySection.library,
                label: tr(context, '本地', 'Local'),
                fullLabel: tr(context, '本地音乐', 'Local music'),
                icon: Icons.library_music_outlined,
              ),
              MobileLibraryTabItem(
                value: MobileLibrarySection.favorites,
                label: tr(context, '喜欢', 'Likes'),
                fullLabel: tr(context, '我喜欢的', 'Favorites'),
                icon: Icons.favorite_border_rounded,
              ),
              MobileLibraryTabItem(
                value: MobileLibrarySection.playlists,
                label: tr(context, '歌单', 'Playlists'),
                fullLabel: tr(context, '歌单', 'Playlists'),
                icon: Icons.queue_music_rounded,
              ),
              MobileLibraryTabItem(
                value: MobileLibrarySection.albums,
                label: tr(context, '专辑', 'Albums'),
                fullLabel: tr(context, '专辑', 'Albums'),
                icon: Icons.album_outlined,
              ),
              MobileLibraryTabItem(
                value: MobileLibrarySection.artists,
                label: tr(context, '歌手', 'Artists'),
                fullLabel: tr(context, '歌手', 'Artists'),
                icon: Icons.person_outline_rounded,
              ),
              MobileLibraryTabItem(
                value: MobileLibrarySection.history,
                label: tr(context, '最近', 'Recent'),
                fullLabel: tr(context, '最近播放', 'Recently played'),
                icon: Icons.history_rounded,
              ),
            ],
          ),
          if (showIssueWarn)
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 8, pad, 0),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: t.warningSoft,
                  borderRadius: NeonRadius.control,
                  border: Border.all(
                    color: t.warning.withValues(alpha: .32),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  spacing: 8,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 17,
                      color: t.warning,
                    ),
                    Expanded(
                      child: Text(
                        issues.entries
                            .map((e) => connectionIssueText(context, e))
                            .join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t)
                            .copyWith(color: t.ink),
                      ),
                    ),
                    NeonPillButton(
                      label: tr(context, '去处理', 'Fix'),
                      tone: NeonButtonTone.secondary,
                      compact: true,
                      onPressed: widget.onAccounts,
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: NeonFadeSlide(
              child: KeyedSubtree(
                key: ValueKey('mobile-lib-tab-${_section.name}'),
                child: _buildSectionBody(context, covers),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String get _detailTransitionKey {
    if (_selectedPlaylistId != null) return 'detail-pl-$_selectedPlaylistId';
    if (_selectedCloudPlaylist case final d?) {
      return 'detail-cloud-${d.source.platform.name}-${d.item.id}';
    }
    if (_selectedAlbumKey != null) return 'detail-alb-$_selectedAlbumKey';
    if (_selectedArtistKey != null) return 'detail-art-$_selectedArtistKey';
    return 'root';
  }

  Widget? _buildActiveDetail(BuildContext context, bool covers) {
    final cloud = widget.cloudLibrary;

    // Local playlist detail
    if (_section == MobileLibrarySection.playlists &&
        _selectedPlaylistId != null) {
      final pl = widget.collections.playlists
          .where((item) => item.id == _selectedPlaylistId)
          .firstOrNull;
      if (pl != null) {
        return MobileLocalPlaylistDetailView(
          playlist: pl,
          collections: widget.collections,
          deck: widget.deck,
          cloudLibrary: cloud,
          cloudPlayback: widget.cloudPlayback,
          sense: widget.sense,
          onBack:
              widget.onClosePlaylist ??
              () => setState(() => _selectedPlaylistId = null),
          onDeleted:
              widget.onClosePlaylist ??
              () => setState(() => _selectedPlaylistId = null),
          onAccounts: widget.onAccounts,
          onRemove: widget.onRemove,
          onSearch: widget.onSearch,
          onStarting: widget.catalog.cancelAllTracks,
          onPlayAll: (savedRows, live) => widget.collections.versions.isEmpty
              ? _playLocalQueue(live, 0)
              : _playChosen(savedRows),
          onPlayTracks: _playLocalTracks,
        );
      }
    }

    // Cloud playlist / recommendation detail
    if (_section == MobileLibrarySection.playlists &&
        _selectedCloudPlaylist != null) {
      final detail = _selectedCloudPlaylist!;
      if (_isCloudDetailValid(cloud, detail)) {
        _ensureCloudLoaded(
          cloud,
          detail.section,
          detail.source,
          playlistId: detail.item.id,
        );
        final page = cloud.page(
          detail.section,
          detail.source,
          playlistId: detail.item.id,
        );
        final playsInApp = widget.cloudPlayback.canPlay(detail.source);
        return MobileCloudPlaylistDetailView(
          section: detail.section,
          source: detail.source,
          playlist: detail.item,
          page: page,
          personalized: detail.personalized,
          collections: widget.collections,
          deck: widget.deck,
          cloudLibrary: cloud,
          cloudPlayback: widget.cloudPlayback,
          accounts: widget.accounts,
          sense: widget.sense,
          loadOriginalCovers: covers,
          bufferingKey: _buffering?.key,
          favoriteBusyKeys: _favoriteWrites,
          onBack:
              widget.onClosePlaylist ??
              () => setState(() => _selectedCloudPlaylist = null),
          onRefresh: () => cloud.loadAll(
            detail.section,
            detail.source,
            playlistId: detail.item.id,
            refresh: true,
          ),
          onRetry: () => unawaited(
            cloud.loadAll(
              detail.section,
              detail.source,
              playlistId: detail.item.id,
            ),
          ),
          onLoadMore: () => unawaited(
            cloud.load(
              detail.section,
              detail.source,
              playlistId: detail.item.id,
              more: true,
            ),
          ),
          onPlayAll: (rows, {listValid}) => widget.collections.versions.isEmpty
              ? _playRows(rows, 0, pickedTrack: false)
              : _playChosen(rows, listValid: listValid),
          onPlayTrack: (index) async {
            if (!playsInApp) {
              if (canCloudSourceControlPlayback(
                widget.accounts,
                detail.source,
              )) {
                await _playExternal(
                  CloudMusicRow(detail.source, page.items[index]),
                );
              }
              return;
            }
            final rows = [
              for (final item in page.items) CloudMusicRow(detail.source, item),
            ];
            final current = widget.deck.current;
            final active =
                current is TransientTrack &&
                widget.cloudPlayback.matchesRow(rows[index], current) &&
                widget.cloudPlayback.isCurrentCloudTrack(current);
            if (active) {
              await mobileGuard(context, widget.deck.toggle);
            } else {
              await _playRows(rows, index, pickedTrack: true);
            }
          },
          onToggleCloudFavorite: _toggleCloudFavorite,
          onPlayExternal: _playExternal,
          onAccounts: widget.onAccounts,
          onRemove: widget.onRemove,
          onSearch: widget.onSearch,
          onStarting: widget.catalog.cancelAllTracks,
        );
      }
    }

    // Album detail
    if (_section == MobileLibrarySection.albums &&
        _selectedAlbumKey != null &&
        widget.collections.albums.containsKey(_selectedAlbumKey)) {
      return MobileAlbumDetailView(
        albumKey: _selectedAlbumKey!,
        tracks: widget.collections.albums[_selectedAlbumKey!]!,
        collections: widget.collections,
        deck: widget.deck,
        cloudLibrary: cloud,
        cloudPlayback: widget.cloudPlayback,
        sense: widget.sense,
        onBack: () => setState(() => _selectedAlbumKey = null),
        onOpenArtist: (artistKey) => setState(() {
          _section = MobileLibrarySection.artists;
          _selectedAlbumKey = null;
          _selectedArtistKey = artistKey;
        }),
        onRemove: widget.onRemove,
        onSearch: widget.onSearch,
        onPlayTracks: _playLocalTracks,
        onShuffleTracks: _shuffleLocalTracks,
      );
    }

    // Artist detail
    if (_section == MobileLibrarySection.artists &&
        _selectedArtistKey != null &&
        widget.collections.artists.containsKey(_selectedArtistKey)) {
      return MobileArtistDetailView(
        artistKey: _selectedArtistKey!,
        tracks: widget.collections.artists[_selectedArtistKey!]!,
        collections: widget.collections,
        deck: widget.deck,
        cloudLibrary: cloud,
        cloudPlayback: widget.cloudPlayback,
        sense: widget.sense,
        onBack: () => setState(() => _selectedArtistKey = null),
        onOpenAlbum: (albumKey) => setState(() {
          _section = MobileLibrarySection.albums;
          _selectedArtistKey = null;
          _selectedAlbumKey = albumKey;
        }),
        onRemove: widget.onRemove,
        onSearch: widget.onSearch,
        onPlayTracks: _playLocalTracks,
        onShuffleTracks: _shuffleLocalTracks,
      );
    }

    return null;
  }

  Widget _buildSectionBody(BuildContext context, bool covers) {
    final cloud = widget.cloudLibrary;
    switch (_section) {
      case MobileLibrarySection.library:
        return MobileLocalMusicView(
          catalog: widget.catalog,
          collections: widget.collections,
          deck: widget.deck,
          cloudLibrary: cloud,
          cloudPlayback: widget.cloudPlayback,
          sense: widget.sense,
          onImport: widget.onImport,
          onAccounts: widget.onAccounts,
          onRemove: widget.onRemove,
          onSearch: widget.onSearch,
          onPlayAll: () => unawaited(_playCatalog()),
          onShuffleAll: () => unawaited(_playCatalog(shuffle: true)),
          onPlayAnchor: (track) => unawaited(_playCatalog(anchor: track)),
        );

      case MobileLibrarySection.favorites:
        const section = CloudSection.favorites;
        final sources = cloud.sources(section);
        final selected = _selectedFavoriteSource;
        final pages = <CloudSource, CloudPage>{};
        if (!_favoritesPreferLocal) {
          for (final source in sources) {
            if (selected != null && source != selected) continue;
            _ensureCloudLoaded(cloud, section, source);
            pages[source] = cloud.page(section, source);
          }
        }
        return MobileFavoritesView(
          collections: widget.collections,
          deck: widget.deck,
          cloudLibrary: cloud,
          cloudPlayback: widget.cloudPlayback,
          accounts: widget.accounts,
          sense: widget.sense,
          sources: sources,
          selectedSource: selected,
          preferLocal: _favoritesPreferLocal,
          pages: pages,
          webGuidance: _activeGuidanceFor(section),
          loadOriginalCovers: covers,
          bufferingKey: _buffering?.key,
          favoriteBusyKeys: _favoriteWrites,
          onSelectSource: (source, {bool local = false}) => setState(() {
            _favoritesPreferLocal = local;
            _selectedFavoriteSource = source;
            _webGuidance = null;
          }),
          onRefreshSources: (targets) async {
            for (final s in targets) {
              CloudPlaylistArt.retryMissing(s.platform);
            }
            await Future.wait([
              for (final s in targets) cloud.loadAll(section, s, refresh: true),
            ]);
          },
          onRetrySource: (s) => unawaited(cloud.loadAll(section, s)),
          onSyncWebsite: (s) => unawaited(_syncCloudWebsite(section, s)),
          onOpenWebItem: (s, item) =>
              unawaited(_openCloudWebItem(section, s, item)),
          onDismissGuidance: () => setState(() => _webGuidance = null),
          onPlayAll:
              (rows, {bool repeatAll = true, bool Function()? listValid}) {
                if (widget.collections.versions.isEmpty) {
                  final playable = widget.collections.missingFavorites > 0
                      ? rows
                            .where(
                              (r) =>
                                  r is! LocalMusicRow ||
                                  widget.collections.indexed(r.key),
                            )
                            .toList()
                      : rows;
                  final first = playable.indexWhere(_canQueueRow);
                  if (first < 0) return Future<void>.value();
                  return _playRows(
                    playable,
                    first,
                    repeatAll: repeatAll,
                    pickedTrack: false,
                  );
                }
                return _playChosen(
                  rows,
                  repeatAll: repeatAll,
                  listValid: listValid,
                );
              },
          onPlayRows: _playRows,
          onToggleCloudFavorite: _toggleCloudFavorite,
          onPlayExternal: _playExternal,
          onAccounts: widget.onAccounts,
          onRemove: widget.onRemove,
          onSearch: widget.onSearch,
          onStarting: widget.catalog.cancelAllTracks,
        );

      case MobileLibrarySection.playlists:
        return _buildPlaylistsTab(context, covers);

      case MobileLibrarySection.albums:
        return MobileAlbumsView(
          collections: widget.collections,
          onImport: widget.onImport,
          onOpenAlbum: (key) => setState(() => _selectedAlbumKey = key),
          onPlayTracks: _playLocalQueue,
        );

      case MobileLibrarySection.artists:
        return MobileArtistsView(
          collections: widget.collections,
          onImport: widget.onImport,
          onOpenArtist: (key) => setState(() => _selectedArtistKey = key),
          onPlayTracks: _playLocalQueue,
        );

      case MobileLibrarySection.history:
        return MobileHistoryView(
          collections: widget.collections,
          deck: widget.deck,
          cloudLibrary: cloud,
          cloudPlayback: widget.cloudPlayback,
          accounts: widget.accounts,
          sense: widget.sense,
          loadOriginalCovers: covers,
          bufferingKey: _buffering?.key,
          favoriteBusyKeys: _favoriteWrites,
          onSettings: widget.onSettings,
          onRemove: widget.onRemove,
          onSearch: widget.onSearch,
          onPlayRows: (rows, start, {bool pickedTrack = true}) =>
              _playRows(rows, start, pickedTrack: pickedTrack),
          onToggleCloudFavorite: _toggleCloudFavorite,
          onPlayExternal: _playExternal,
        );
    }
  }

  Widget _buildPlaylistsTab(BuildContext context, bool covers) {
    final cloud = widget.cloudLibrary;
    final plSources = cloud.sources(CloudSection.playlists);
    final dailySources = cloud.sources(CloudSection.daily);
    final recSources = cloud.sources(CloudSection.recommendations);

    final available = <PlaylistViewMode, List<CloudSource>>{
      if (plSources.isNotEmpty) PlaylistViewMode.cloudPlaylists: plSources,
      if (dailySources.isNotEmpty) PlaylistViewMode.daily: dailySources,
      if (recSources.isNotEmpty) PlaylistViewMode.recommendations: recSources,
      PlaylistViewMode.local: const <CloudSource>[],
    };

    final tabOrder = _displayOrder('playlist-tabs', [
      for (final mode in available.keys) mode.name,
    ]);
    final byId = {
      for (final mode in tabOrder.apply(available.keys, (m) => m.name))
        mode.extensionId: mode,
    };
    final visible = PluginFeatures.of(context)
        .compose('playlistTabs', byId.keys);
    final modes = <PlaylistViewMode>[
      if (visible.isEmpty) PlaylistViewMode.local,
      for (final entry in visible)
        if (byId.containsKey(entry.id)) byId[entry.id]!,
    ];
    final activeMode = modes.contains(_playlistMode)
        ? _playlistMode!
        : modes.first;

    final section = activeMode.section;
    final sources = available[activeMode] ?? const <CloudSource>[];
    final stored = section == null ? null : _selectedSources[section];
    final activeSource = stored != null && sources.contains(stored)
        ? stored
        : null;
    final pages = <CloudSource, CloudPage>{};
    if (section != null) {
      for (final source in sources) {
        if (activeSource != null && source != activeSource) continue;
        _ensureCloudLoaded(cloud, section, source);
        pages[source] = cloud.page(section, source);
      }
    }

    final identities = {
      for (final source in pages.keys)
        source: source.web
            ? (widget.accounts.webSnapshot(source.account)?.historyAccountKey ??
                  widget.accounts.webSnapshot(source.account)?.name)
            : source.state(widget.accounts)?.profile?.id,
    };
    final hashedItems = <(CloudSource, String), String>{};
    String itemKey(CloudSource source, AccountItem item) =>
        hashedItems.putIfAbsent(
          (source, item.id),
          () => sha256
              .convert(
                utf8.encode(
                  jsonEncode([
                    source.platform.name,
                    source.web,
                    identities[source],
                    item.id,
                  ]),
                ),
              )
              .toString(),
        );

    final visibleIds = <String>[];
    if (section != null) {
      final localIds = section == CloudSection.playlists && activeSource == null
          ? [for (final pl in widget.collections.playlists) 'local:${pl.id}']
          : const <String>[];
      for (var i = 0; ; i++) {
        final before = visibleIds.length;
        for (final entry in pages.entries) {
          if (i < entry.value.items.length) {
            visibleIds.add(itemKey(entry.key, entry.value.items[i]));
          }
        }
        if (i < localIds.length) visibleIds.add(localIds[i]);
        if (visibleIds.length == before) break;
      }
    }
    final order = section == null
        ? null
        : _displayOrder(
            'playlist-view:${section.name}:${activeSource?.platform.name ?? "all"}:${activeSource?.web ?? false}',
            visibleIds,
          );

    return MobilePlaylistsView(
      collections: widget.collections,
      deck: widget.deck,
      cloudLibrary: cloud,
      cloudPlayback: widget.cloudPlayback,
      accounts: widget.accounts,
      sense: widget.sense,
      modes: modes,
      activeMode: activeMode,
      sources: sources,
      activeSource: activeSource,
      pages: pages,
      webGuidance: _activeGuidanceFor(CloudSection.playlists),
      loadOriginalCovers: covers,
      bufferingKey: _buffering?.key,
      favoriteBusyKeys: _favoriteWrites,
      order: order,
      itemKey: itemKey,
      onSelectMode: (nextMode) => setState(() {
        _playlistMode = nextMode;
        _selectedPlaylistId = null;
        _selectedCloudPlaylist = null;
        _webGuidance = null;
        final nextSection = nextMode.section;
        if (nextSection == null) {
          _resetCoverSession();
        } else if (nextSection == CloudSection.playlists) {
          _selectedSources.remove(nextSection);
        }
      }),
      onSelectSource: (source) {
        if (section == null) return;
        setState(() {
          if (source == null) {
            _selectedSources.remove(section);
          } else {
            _selectedSources[section] = source;
          }
          _webGuidance = null;
        });
      },
      onOpenLocalPlaylist: (id) => setState(() => _selectedPlaylistId = id),
      onOpenCloudPlaylist: (source, item) {
        if (section == null) return;
        if (source.web && !cloud.isAutomaticQq(source)) {
          unawaited(_openCloudWebItem(section, source, item));
          return;
        }
        final session = _sessionFor(cloud, source);
        setState(() {
          _selectedCloudPlaylist = (
            section: section,
            source: source,
            item: item,
            personalized: pages[source]?.personalized ?? false,
            accountId: session.accountId,
            webSnapshot: session.snapshot,
          );
        });
      },
      onRefreshSources: (targets) async {
        if (section == null) return;
        for (final s in targets) {
          CloudPlaylistArt.retryMissing(s.platform);
        }
        await Future.wait([
          for (final s in targets) cloud.loadAll(section, s, refresh: true),
        ]);
      },
      onRetrySource: (s) {
        if (section == null) return;
        unawaited(cloud.loadAll(section, s));
      },
      onSyncWebsite: (s) {
        if (section == null) return;
        unawaited(_syncCloudWebsite(section, s));
      },
      onOpenWebItem: (s, item) {
        if (section == null) return;
        unawaited(_openCloudWebItem(section, s, item));
      },
      onDismissGuidance: () => setState(() => _webGuidance = null),
      onPlayLocalTracks: _playLocalQueue,
      onPlayCloudRows: (rows, index, {bool pickedTrack = true}) =>
          _playRows(rows, index, pickedTrack: pickedTrack),
      onToggleCloudFavorite: _toggleCloudFavorite,
      onPlayExternal: _playExternal,
      onAccounts: widget.onAccounts,
      onRemove: widget.onRemove,
      onSearch: widget.onSearch,
    );
  }
}
