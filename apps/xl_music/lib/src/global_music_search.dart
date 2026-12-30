import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart' show LibraryTrack;

import 'account_ui.dart';
import 'accounts.dart';
import 'cloud_art_preference.dart';
import 'cloud_library.dart';
import 'cloud_collection_art.dart';
import 'representative_art.dart';
import 'cloud_playback.dart';
import 'collection_page.dart';
import 'collection_store.dart';
import 'app_language.dart';
import 'design.dart';
import 'mobile/neon.dart';
import 'mobile/search_playlist_tile.dart';
import 'mobile/library_actions.dart'
    show mobileGuard, showMobileSpotifyDeviceSheet;
import 'cloud_collection.dart' show canCloudSourceControlPlayback;
import 'track_art.dart';
import 'motion.dart';
import 'music_row_ui.dart' show MusicRowSurface, musicRowDecoration;
import 'library.dart';
import 'playlist_health.dart';
import 'playlist_search.dart';
import 'search_artist_row.dart';
import 'sources.dart' show PluginQuery;
import 'unified_music.dart';

part 'mobile/search.dart';

/// One user-initiated search. Repeating a command must also replace edits
/// made since the last request for the same query.
final class MusicSearchRequest {
  MusicSearchRequest(
    this.query, {
    required this.artists,
    this.albums = false,
    this.playlists = false,
  });

  final String query;
  final bool artists;
  final bool albums;
  final bool playlists;
}

class GlobalMusicSearch extends StatefulWidget {
  const GlobalMusicSearch({
    required this.library,
    required this.cloud,
    required this.playback,
    required this.store,
    required this.wide,
    required this.focus,
    this.request,
    super.key,
  });

  final Library library;
  final CloudLibrary cloud;
  final CloudPlayback playback;
  final CollectionStore store;
  final bool wide;
  final FocusNode focus;
  final MusicSearchRequest? request;

  @override
  State<GlobalMusicSearch> createState() => _GlobalMusicSearchState();
}

enum _Kind { songs, artists, albums, playlists }

String _albumName(MusicRow row) => switch (row) {
  LocalMusicRow(:final track) => track.album.trim(),
  CloudMusicRow(:final item) => item.album.trim(),
};

typedef _Artist = ({CloudSource? source, AccountItem item});
typedef _Session = ({int revision, AccountWebSnapshot? web});

// Keep the previous artist pages while browsing one artist's tracks.
// Requests have a separate lifetime: a restored page never accepts a late
// response from its previous operation.
final class _Search {
  _Search(this.text, this.kind, {this.artist});

  final String text;
  final _Kind kind;
  final _Artist? artist;
  int songLimit = PlatformCatalog.songBatchSize;
  int albumRows = 4;
  int rounds = 0;
  bool showAlbums = false;
  String? album;
  String get term => text.trim();

  final songs = <String, MusicRow>{};
  final artists = <(CloudSource, String), _Artist>{};
  final playlists = <(CloudSource, String), PlaylistSearchResult>{};
  final indexing = <CloudSource>{};
  final indexErrors = <CloudSource>{};
  final sparsePages = <CloudSource, int>{};
  final next = <CloudSource?, int>{};
  final errors = <CloudSource?>{};
  final loading = <CloudSource?>{};
  final cachedOnly = <CloudSource>{};
  final scroll = PageStorageBucket();
  bool get busy => loading.isNotEmpty || indexing.isNotEmpty;
  Set<CloudSource?> get issues => {...errors, ...indexErrors};
}

/// Share debounce, cancellation, connector snapshots and pagination between
/// form factors. Neither view owns a second copy of remote account data.
abstract class _SearchSession<T extends GlobalMusicSearch> extends State<T> {
  _Kind? _hoverMode;

  static const _pageSize = PlatformCatalog.searchPageSize;
  int get _localPageSize => _pageSize;
  int get _queueLimit => 200;
  final _field = TextEditingController();
  var _scope = <CloudSource, _Session>{};
  var _search = _Search('', _Kind.songs);
  _Search? _previous;
  PlaylistSearchResult? _detail;
  PlaylistSearchResult? _playingPlaylist;
  int _playRequest = 0;
  Timer? _debounce;
  AccountOperation _query = AccountOperation();
  AccountController get _accounts => widget.cloud.accounts;

  @override
  void initState() {
    super.initState();
    _accounts.addListener(_accountChanged);
    widget.cloud.plugins?.addListener(_accountChanged);
    _applyRequest();
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request) _applyRequest();
  }

  void _applyRequest() {
    final request = widget.request;
    if (request == null) return;
    _change(
      request.query.characters.take(120).toString(),
      kind: request.playlists
          ? _Kind.playlists
          : request.artists
          ? _Kind.artists
          : request.albums && widget is MobileSearchPage
          ? _Kind.albums
          : _Kind.songs,
    );
  }

  @override
  void dispose() {
    _accounts.removeListener(_accountChanged);
    widget.cloud.plugins?.removeListener(_accountChanged);
    _debounce?.cancel();
    _query.cancel();
    _field.dispose();
    super.dispose();
  }

  Map<CloudSource, _Session> _activeSources() {
    final sources = <CloudSource, _Session>{};
    final available = _search.kind == _Kind.playlists
        ? {
            ...widget.cloud.sources(CloudSection.playlists),
            ...widget.cloud.sources(CloudSection.recommendations),
          }
        : widget.cloud.catalog.searchSources;
    for (final source in available) {
      sources[source] = (
        revision: source.platform.hostManaged
            ? _accounts.streamSessionRevision(source.account, web: source.web)
            : 0,
        web: source.web ? _accounts.webSnapshot(source.account) : null,
      );
    }
    return sources;
  }

  void _accountChanged() {
    if (_search.term.isEmpty || _debounce?.isActive == true) return;
    if (!mapEquals(_activeSources(), _scope)) {
      final original = _previous ?? _search;
      _change(original.text, kind: original.kind);
    }
  }

  void _switchTo(_Search search) {
    _debounce?.cancel();
    _query.cancel();
    _query = AccountOperation();
    if (_field.text != search.text) {
      _field.value = TextEditingValue(
        text: search.text,
        selection: TextSelection.collapsed(offset: search.text.length),
      );
    }
    setState(() {
      _hoverMode = null;
      _detail = null;
      _cancelPlaylistPlay();
      _search = search;
      // Render the source filters and already loaded directories alongside
      // instant local hits. Only the network work needs a debounce.
      if (search.kind == _Kind.playlists) _scope = _activeSources();
    });
  }

  void _change(String raw, {_Kind? kind}) {
    _previous = null;
    _switchTo(_Search(raw, kind ?? _search.kind));
    if (_search.term.isEmpty) return;
    if (kind == null) {
      _debounce = Timer(const Duration(milliseconds: 320), _start);
    } else {
      _start();
    }
  }

  void _record(String term) {
    unawaited(guard(context, () => widget.store.rememberSearch(term)));
  }

  void _openArtist(_Artist artist) {
    _record(_search.term);
    _previous = _search;
    _switchTo(_Search(artist.item.name, _Kind.songs, artist: artist));
    _start();
  }

  void _back() {
    final previous = _previous!;
    _previous = null;
    _switchTo(previous);
    // A user can enter a local result while another source is still loading.
    final interrupted = previous.loading.toList();
    previous.loading.clear();
    _loadPages(interrupted);
  }

  void _start() {
    _debounce?.cancel();
    final search = _search;
    final artist = search.artist;
    _scope = _activeSources();
    setState(() {
      if (artist == null && search.kind == _Kind.songs) search.next[null] = 0;
      for (final source in _scope.keys) {
        if (artist != null && artist.source != source) continue;
        final supported = _supportsSearch(source);
        if (supported) {
          search.next[source] = 0;
        } else {
          search.cachedOnly.add(source);
        }
      }
    });
    _loadPages(search.next.keys);
    if (search.kind == _Kind.playlists) {
      for (final source in _scope.keys) {
        unawaited(_indexPlaylists(source));
      }
    }
  }

  bool _supportsSearch(CloudSource source) => _search.kind == _Kind.playlists
      ? widget.cloud.catalog.supportsPlaylistSearch(source)
      : widget.cloud.catalog.supportsSearch(
          source,
          artists: _search.kind == _Kind.artists,
        );

  void _loadPages(Iterable<CloudSource?> sources) {
    for (final source in sources.toList()) {
      if (!_search.loading.contains(source)) unawaited(_load(source));
    }
  }

  Future<void> _load(CloudSource? source) async {
    final search = _search;
    final offset = search.next[source];
    if (offset == null) return;
    final operation = _query;
    final session = _scope[source];
    bool current() =>
        mounted &&
        operation == _query &&
        (source == null || _activeSources()[source] == session);
    setState(() {
      search.loading.add(source);
      search.errors.remove(source);
    });
    try {
      final int? next;
      final bool added;
      if (source == null) {
        final tracks = await operation.wait(
          widget.library.search(search.term, offset, _localPageSize),
        );
        if (!current()) return;
        final count = search.songs.length;
        for (final track in tracks) {
          search.songs[track.path] = LocalMusicRow(track);
        }
        added = search.songs.length > count;
        next = tracks.length == _localPageSize ? offset + tracks.length : null;
      } else {
        if (source.platform.hostManaged) {
          await _waitUntilReady(source.account, operation);
          if (!current()) return;
        }
        final page = search.kind == _Kind.playlists
            ? await widget.cloud.catalog.searchPlaylists(
                source,
                search.term,
                offset: offset,
                limit: _pageSize,
                cancellation: operation,
              )
            : await widget.cloud.catalog.query(
                source,
                search.kind == _Kind.artists
                    ? PluginQuery.artists
                    : PluginQuery.search,
                query: search.term,
                offset: offset,
                limit: _pageSize,
                cancellation: operation,
              );
        if (!current()) return;
        int count() =>
            search.artists.length +
            search.songs.length +
            search.playlists.length;
        final before = count();
        for (final item in page.items) {
          if (search.kind == _Kind.playlists) {
            search.playlists[(source, item.id)] = PlaylistSearchResult.cloud(
              source,
              item,
            );
          } else if (search.kind == _Kind.artists) {
            search.artists[(source, item.id)] = (source: source, item: item);
          } else {
            final row = CloudMusicRow(source, item);
            search.songs[row.key] = row;
          }
        }
        added = count() > before;
        next = page.nextOffset;
      }
      // A service may filter unavailable playlists or repeat hits across
      // pages. Preserve an advancing cursor, but bound pages without growth.
      final sparse = source != null && search.kind == _Kind.playlists
          ? (search.sparsePages[source] = added
                ? 0
                : (search.sparsePages[source] ?? 0) + 1)
          : null;
      if (next == null ||
          next <= offset ||
          (!added && (sparse == null || sparse >= 3))) {
        search.next.remove(source);
      } else {
        search.next[source] = next;
      }
    } catch (_) {
      if (current()) search.errors.add(source);
    } finally {
      if (mounted && operation == _query) {
        setState(() => search.loading.remove(source));
      }
    }
  }

  // Index library metadata independently of full-catalog matches. Loading
  // a directory never opens every playlist or passes the term to a plugin.
  Future<void> _indexPlaylists(CloudSource source) async {
    final search = _search;
    if (!search.indexing.add(source)) return;
    final op = _query;
    search.indexErrors.remove(source);
    // The initial request can be supplied during initState. Yield before
    // CloudLibrary notifies listeners, including ancestors of this page.
    await Future<void>.delayed(Duration.zero);
    if (!mounted || op != _query) return;
    try {
      for (final section in _playlistSections(source)) {
        if (source.web && !widget.cloud.isAutomaticQq(source)) continue;
        await op.wait(widget.cloud.loadAll(section, source));
        if (!mounted || op != _query) return;
        if (widget.cloud.page(section, source).error != null) {
          search.indexErrors.add(source);
        }
      }
    } catch (_) {
      if (mounted && op == _query) search.indexErrors.add(source);
    } finally {
      if (mounted && op == _query) {
        setState(() => search.indexing.remove(source));
      }
    }
  }

  Iterable<CloudSection> _playlistSections(CloudSource source) sync* {
    for (final section in const [
      CloudSection.playlists,
      CloudSection.recommendations,
    ]) {
      if (widget.cloud.sources(section).contains(source)) yield section;
    }
  }

  void _retry(CloudSource? source) {
    if (_search.errors.contains(source)) _loadPages([source]);
    if (source != null && _search.indexErrors.contains(source)) {
      unawaited(_indexPlaylists(source));
      setState(() {});
    }
  }

  List<PlaylistSearchResult> _playlistResults() => matchPlaylists(
    _search.term,
    local: widget.store.playlists,
    library: [
      for (final source in _scope.keys)
        for (final section in _playlistSections(source))
          for (final item in widget.cloud.page(section, source).items)
            PlaylistSearchResult.cloud(source, item, section: section),
    ],
    online: _search.playlists.values,
  );

  void _cancelPlaylistPlay() {
    _playRequest++;
    _playingPlaylist = null;
  }

  void _openPlaylist(PlaylistSearchResult hit) {
    widget.focus.unfocus();
    _record(_search.term);
    final source = hit.source;
    setState(_cancelPlaylistPlay);
    if (source != null && source.web && !widget.cloud.isAutomaticQq(source)) {
      Future<void> open() =>
          _accounts.navigateWebsite(source.account, hit.item.id);
      unawaited(
        widget is MobileSearchPage
            ? mobileGuard(context, open)
            : guard(context, open),
      );
      return;
    }
    setState(() => _detail = hit);
    if (source != null) {
      unawaited(
        widget.cloud.loadAll(hit.section, source, playlistId: hit.item.id),
      );
    }
  }

  void _closePlaylist() {
    setState(() {
      _cancelPlaylistPlay();
      _detail = null;
    });
  }

  bool _canPlayPlaylist(PlaylistSearchResult hit) {
    final source = hit.source;
    if (source == null) return hit.local!.tracks.isNotEmpty;
    if (source.web && !widget.cloud.isAutomaticQq(source)) return false;
    final page = widget.cloud.page(
      hit.section,
      source,
      playlistId: hit.item.id,
    );
    return widget.playback.canPlay(source) &&
        (!page.loaded || page.items.isNotEmpty || page.hasMore);
  }

  void _playPlaylist(PlaylistSearchResult hit) {
    if (_playingPlaylist?.key == hit.key) return;
    widget.focus.unfocus();
    _record(_search.term);
    final token = ++_playRequest;
    final deck = widget.playback.deck;
    final activeQueue = deck.tracks;
    final index = deck.index;
    final source = hit.source;
    final revision = _scope[source];
    final versions = widget.store.versions;
    setState(() => _playingPlaylist = hit);
    bool current() =>
        mounted &&
        token == _playRequest &&
        identical(activeQueue, deck.tracks) &&
        index == deck.index &&
        identical(versions, widget.store.versions) &&
        TickerMode.valuesOf(context).enabled &&
        (source == null
            ? widget.store.playlists.contains(hit.local)
            : _activeSources()[source] == revision);
    Future<void> play() async {
      try {
        List<MusicRow> rows;
        bool Function()? listValid;
        if (source == null) {
          rows = hit.local!.tracks.map(LocalMusicRow.new).toList();
        } else {
          await widget.cloud.loadAll(
            hit.section,
            source,
            playlistId: hit.item.id,
          );
          if (!mounted || !current()) return;
          final page = widget.cloud.page(
            hit.section,
            source,
            playlistId: hit.item.id,
          );
          if (page.error != null || !page.loaded || page.hasMore) {
            throw StateError(
              tr(
                context,
                '歌单未完整加载，请重试',
                'Could not load the full playlist. Try again.',
              ),
            );
          }
          listValid = widget.cloud.watchPage(
            hit.section,
            source,
            playlistId: hit.item.id,
          );
          rows = [for (final item in page.items) CloudMusicRow(source, item)];
        }
        if (!current()) return;
        if (versions.isNotEmpty) {
          final session = PlaylistSession(
            widget.store,
            rows,
            cloud: widget.cloud,
            playback: widget.playback,
            listValid: listValid,
          );
          try {
            await session.check(targetsOnly: true);
            if (!current() || !session.active) return;
            rows = session.ordinary();
          } finally {
            session.close();
          }
        }
        if (!mounted) return;
        final first = rows.indexWhere(widget.playback.canQueue);
        if (first < 0) {
          throw StateError(
            tr(context, '歌单中没有可播放的歌曲', 'No playable tracks in this playlist.'),
          );
        }
        if (widget case MobileSearchPage(:final onStarting)) onStarting();
        await widget.playback.playRows(rows, first, pickedTrack: false);
      } finally {
        if (mounted && token == _playRequest) {
          setState(() => _playingPlaylist = null);
        }
      }
    }

    unawaited(
      widget is MobileSearchPage
          ? mobileGuard(context, play)
          : guard(context, play),
    );
  }

  Widget _playlistArt(PlaylistSearchResult hit, {double size = 56}) =>
      hit.local != null
      ? PlaylistCollageArt(
          tracks: hit.local!.tracks,
          seed: hit.item.id.hashCode,
          size: size,
        )
      : CloudPlaylistArt(
          platform: hit.source!.platform,
          isWeb: hit.source!.web,
          coverUrl: hit.item.coverUrl,
          loadOriginal: CloudArtPreference.enabledOf(context),
          seed: hit.item.id.hashCode,
          size: size,
          showBadge: true,
        );

  String _playlistSubtitle(PlaylistSearchResult hit) {
    if (hit.local case final playlist?) {
      final count = playlist.tracks.length;
      return tr(
        context,
        '本地歌单 · $count 首',
        'Local playlist · ${englishCount(count, 'track')}',
      );
    }
    return [
      if (hit.item.subtitle.trim().isNotEmpty) hit.item.subtitle.trim(),
      _label(hit.source),
      if (hit.section == CloudSection.recommendations)
        tr(context, '推荐', 'Recommended'),
    ].join(' · ');
  }

  Future<void> _waitUntilReady(
    AccountPlatform platform,
    AccountOperation op,
  ) async {
    if (!_accounts.state(platform).busy) return;
    final ready = Completer<void>();
    void check() {
      if (!_accounts.state(platform).busy && !ready.isCompleted) {
        ready.complete();
      }
    }

    _accounts.addListener(check);
    try {
      check();
      await op.wait(ready.future).timeout(const Duration(seconds: 12));
    } finally {
      _accounts.removeListener(check);
    }
  }

  String _label(CloudSource? source) => source == null
      ? _search.kind == _Kind.playlists
            ? tr(context, '本地歌单', 'Local playlists')
            : tr(context, '本地音乐', 'Local music')
      : source.web && _search.kind == _Kind.playlists
      ? tr(
          context,
          '${source.title(_accounts)} 官网',
          '${source.title(_accounts)} web',
        )
      : source.title(_accounts);

  Iterable<AccountItem> _cachedTracks(CloudSource source) =>
      widget.cloud.matchingTracks(source, _search.term.toLowerCase());

  // Keep the slash in names such as AC/DC. QQ uses " / " between credits.
  static final _separator = RegExp(r'、|\s+/\s+');

  Iterable<_Artist> _artists() sync* {
    final term = _search.term.toLowerCase();
    for (final entry in widget.store.artists.entries) {
      final name = entry.key;
      if (name.toLowerCase().contains(term)) {
        yield (
          source: null,
          item: AccountItem(
            name,
            name,
            tr(
              context,
              '${entry.value.length} 首歌曲',
              '${entry.value.length} tracks',
            ),
          ),
        );
      }
    }
    for (final source in _search.cachedOnly) {
      final seen = <String>{};
      for (final track in _cachedTracks(source)) {
        for (final credit in track.subtitle.split(_separator)) {
          final name = credit.trim();
          final key = name.toLowerCase();
          if (key.contains(term) && seen.add(key)) {
            yield (source: source, item: AccountItem(key, name, ''));
          }
        }
      }
    }
    yield* _search.artists.values.where(
      (artist) => artist.item.name.trim().isNotEmpty,
    );
  }

  List<MusicRow> _songs() {
    final artist = _search.artist;
    if (artist != null && artist.source == null) {
      return [
        for (final track in widget.store.artists[artist.item.name] ?? const [])
          LocalMusicRow(track),
      ];
    }
    final name = artist?.item.name.trim().toLowerCase();
    return [
      for (final source in _search.cachedOnly)
        for (final item in _cachedTracks(source)) CloudMusicRow(source, item),
      ..._search.songs.values,
    ].where((row) {
      return name == null ||
          row.artist
              .toLowerCase()
              .split(_separator)
              .any((credit) => credit.trim() == name);
    }).toList();
  }
}

class _GlobalMusicSearchState extends _SearchSession<GlobalMusicSearch> {
  Widget _header(BuildContext context) {
    final p = context.palette;
    final artists = _search.kind == _Kind.artists;
    final playlists = _search.kind == _Kind.playlists;
    final artist = _search.artist;
    const controlHeight = 48.0;
    const segmentWidth = 88.0;
    final field = ListenableBuilder(
      listenable: widget.focus,
      builder: (context, child) {
        final focused = widget.focus.hasFocus;
        return AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          curve: Motion.easeOut,
          height: controlHeight,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            boxShadow: focused
                ? [
                    BoxShadow(
                      color: p.accent.withValues(alpha: p.isDark ? .18 : .14),
                      blurRadius: 18,
                      spreadRadius: -2,
                    ),
                  ]
                : p.isDark
                ? const []
                : [
                    BoxShadow(
                      color: p.shadow.withValues(alpha: .07),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
          ),
          child: child,
        );
      },
      child: TextField(
        key: const ValueKey('global-music-search-field'),
        controller: _field,
        focusNode: widget.focus,
        autofocus: true,
        maxLength: 120,
        onChanged: _change,
        onSubmitted: (_) {
          if (_search.artist == null) _record(_search.term);
          if (_debounce?.isActive == true) _start();
        },
        textInputAction: TextInputAction.search,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          hintText: playlists
              ? tr(context, '搜索歌单名或创建者', 'Playlist name or creator')
              : artists
              ? tr(context, '搜索歌手', 'Search artists')
              : tr(
                  context,
                  '搜索歌曲、歌手、专辑或歌单',
                  'Search songs, artists, albums or playlists',
                ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          prefixIcon: artist == null
              ? Icon(Icons.search_rounded, color: p.accentInk)
              : IconButton(
                  tooltip: _search.album == null
                      ? tr(context, '返回歌手搜索', 'Back to artist search')
                      : tr(context, '返回专辑', 'Back to albums'),
                  onPressed: _search.album == null
                      ? _back
                      : () => setState(() => _search.album = null),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
          counterText: '',
          suffixIcon: _field.text.isEmpty
              ? null
              : IconButton(
                  tooltip: tr(context, '清除搜索', 'Clear search'),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    _change('');
                    widget.focus.requestFocus();
                  },
                ),
        ),
      ),
    );
    const inset = 3.0;
    final choices = [
      _Kind.songs,
      artist == null ? _Kind.artists : _Kind.albums,
      if (artist == null) _Kind.playlists,
    ];
    final selected = _search.showAlbums ? _Kind.albums : _search.kind;
    final active = _hoverMode ?? selected;
    final modes = Container(
      key: const ValueKey('global-search-modes'),
      height: controlHeight,
      padding: const EdgeInsets.all(inset),
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: p.line),
      ),
      child: Stack(
        children: [
          IgnorePointer(
            child: SlidingIndicator(
              markerKey: const ValueKey('search-sliding-highlight'),
              width: segmentWidth,
              height: controlHeight - 8,
              count: choices.length,
              index: choices.indexOf(active),
              color: p.panel,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final kind in choices)
                MouseRegion(
                  onEnter: (event) {
                    if (event.kind == PointerDeviceKind.mouse) {
                      setState(() => _hoverMode = kind);
                    }
                  },
                  onExit: (_) {
                    if (_hoverMode == kind) setState(() => _hoverMode = null);
                  },
                  child: Semantics(
                    selected: kind == selected,
                    child: SizedBox(
                      width: segmentWidth,
                      height: controlHeight - 8,
                      child: TextButton.icon(
                        key: ValueKey('global-search-${kind.name}'),
                        style:
                            TextButton.styleFrom(
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.standard,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              foregroundColor: active == kind
                                  ? p.accentInk
                                  : p.muted,
                            ).copyWith(
                              overlayColor: WidgetStateProperty.resolveWith(
                                (states) =>
                                    states.contains(WidgetState.focused) ||
                                        states.contains(WidgetState.pressed)
                                    ? p.accent.withValues(alpha: .12)
                                    : Colors.transparent,
                              ),
                            ),
                        icon: Icon(switch (kind) {
                          _Kind.songs => Icons.music_note_rounded,
                          _Kind.artists => Icons.person_rounded,
                          _Kind.albums => Icons.album_rounded,
                          _Kind.playlists => Icons.queue_music_rounded,
                        }, size: 17),
                        label: Text(
                          switch (kind) {
                            _Kind.songs => tr(context, '歌曲', 'Songs'),
                            _Kind.artists => tr(context, '歌手', 'Artists'),
                            _Kind.albums => tr(context, '专辑', 'Albums'),
                            _Kind.playlists => tr(context, '歌单', 'Playlists'),
                          },
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: () {
                          if (artist != null) {
                            setState(() {
                              _search.rounds = 0;
                              _search.showAlbums = kind == _Kind.albums;
                              _search.album = null;
                            });
                            return;
                          }
                          if (kind != _search.kind) {
                            _change(_field.text, kind: kind);
                          }
                          widget.focus.requestFocus();
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (_, constraints) {
        final trailing = artist == null
            ? modes
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Tooltip(
                    message: _label(artist.source),
                    child: AccountPlatformIcon(
                      platform: artist.source?.platform,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  modes,
                ],
              );
        if (constraints.maxWidth < (artist == null ? 520 : 420)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              field,
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: trailing,
              ),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: field),
            const SizedBox(width: 10),
            trailing,
          ],
        );
      },
    );
  }

  Widget _albums(
    BuildContext context,
    List<MusicRow> songs,
    bool busy,
    int columns,
  ) {
    final groups = <String, List<MusicRow>>{};
    for (final song in songs) {
      final name = _albumName(song);
      if (name.isNotEmpty) (groups[name] ??= []).add(song);
    }
    final p = context.palette;
    if (groups.isEmpty) {
      return Center(
        child: Text(
          busy
              ? tr(context, '正在搜索', 'Searching')
              : tr(
                  context,
                  '已加载的歌曲暂无专辑信息',
                  'No album information in loaded songs',
                ),
          style: TextStyle(color: p.muted),
        ),
      );
    }
    final albums = groups.entries.take(columns * _search.albumRows).toList();
    return PageStorage(
      bucket: _search.scroll,
      child: GridView.builder(
        key: const PageStorageKey('artist-albums'),
        padding: const EdgeInsets.symmetric(vertical: 6),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: 16,
          crossAxisSpacing: 14,
          mainAxisExtent: 220,
        ),
        itemCount: albums.length,
        itemBuilder: (context, index) {
          final MapEntry(key: name, value: tracks) = albums[index];
          final cover = tracks.firstWhere(
            (r) => r is CloudMusicRow && r.item.coverUrl != null,
            orElse: () => tracks.first,
          );
          final count = tracks.length;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: TactilePress(
                hoverScale: 1.035,
                onTap: () => setState(() => _search.album = name),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (_, box) {
                        final size = box.maxWidth.clamp(0.0, 150.0);
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(size * .2),
                          child: switch (cover) {
                            CloudMusicRow(:final source, :final item) =>
                              CloudPlaylistArt(
                                platform: source.platform,
                                isWeb: source.web,
                                coverUrl: item.coverUrl,
                                loadOriginal: CloudArtPreference.enabledOf(
                                  context,
                                ),
                                seed: name.hashCode,
                                size: size,
                              ),
                            LocalMusicRow() => RepresentativeArt(
                              tracks: [
                                for (final r
                                    in tracks.whereType<LocalMusicRow>())
                                  r.track,
                              ],
                              size: size,
                              elevated: false,
                            ),
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      tr(context, '已载入 $count 首', '$count loaded'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _playlistList(bool busy) {
    if (_detail case final hit?) return _playlistDetail(hit);
    final matches = _playlistResults();
    if (matches.isEmpty) {
      return Center(
        child: Text(
          busy
              ? tr(context, '正在搜索', 'Searching…')
              : tr(context, '未找到歌单', 'No playlists found'),
          style: TextStyle(color: context.palette.muted),
        ),
      );
    }
    return PageStorage(
      bucket: _search.scroll,
      child: ListView.builder(
        key: const PageStorageKey('search-playlists'),
        itemCount: matches.length,
        itemBuilder: (context, index) {
          final hit = matches[index];
          final p = context.palette;
          return MusicRowSurface(
            key: ValueKey(('search-playlist', hit.key)),
            onTap: () => _openPlaylist(hit),
            builder: (hovered, focused) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: musicRowDecoration(p, hovered, focused),
              child: Row(
                children: [
                  _playlistArt(hit, size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hit.item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _playlistSubtitle(hit),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (_canPlayPlaylist(hit)) _playlistPlayButton(hit),
                  Icon(Icons.chevron_right_rounded, color: p.muted, size: 20),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _playlistPlayButton(PlaylistSearchResult hit) {
    final busy = _playingPlaylist?.key == hit.key;
    return IconButton(
      tooltip: tr(
        context,
        '播放歌单「${hit.item.name}」',
        'Play playlist “${hit.item.name}”',
      ),
      onPressed: busy ? null : () => _playPlaylist(hit),
      icon: busy
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.play_circle_outline_rounded),
    );
  }

  Widget _playlistDetail(PlaylistSearchResult hit) {
    final source = hit.source;
    final page = source == null
        ? null
        : widget.cloud.page(hit.section, source, playlistId: hit.item.id);
    final local = source == null
        ? widget.store.playlists.where((e) => e.id == hit.item.id).firstOrNull
        : null;
    final current = local == null ? hit : PlaylistSearchResult.local(local);
    final rows = <MusicRow>[
      if (local != null)
        for (final track in local.tracks) LocalMusicRow(track),
      if (source != null && page != null)
        for (final item in page.items) CloudMusicRow(source, item),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: tr(context, '返回搜索结果', 'Back to results'),
              onPressed: _closePlaylist,
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            _playlistArt(current, size: 40),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                current.item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (rows.isNotEmpty && _canPlayPlaylist(current))
              _playlistPlayButton(current),
          ],
        ),
        if (page?.loading == true)
          InlineBusyIndicator(label: tr(context, '正在载入歌单', 'Loading playlist')),
        if (source != null && page?.error != null)
          TextButton.icon(
            onPressed: () => widget.cloud.loadAll(
              hit.section,
              source,
              playlistId: hit.item.id,
            ),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(
              tr(context, '歌单读取失败，重试', 'Could not load playlist. Retry'),
            ),
          ),
        if (rows.isEmpty && page?.loading != true && page?.error == null)
          Expanded(
            child: Center(
              child: Text(tr(context, '歌单里还没有歌曲', 'No songs in this playlist')),
            ),
          )
        else
          Expanded(
            child: UnifiedTrackList(
              key: ValueKey(('search-playlist-tracks', hit.key)),
              rows: rows,
              deck: widget.playback.deck,
              store: widget.store,
              wide: widget.wide,
              cloudPlayback: widget.playback,
              cloudLibrary: widget.cloud,
            ),
          ),
      ],
    );
  }

  Widget _results(
    BuildContext context,
    bool busy,
    List<MusicRow> songs,
    int columns,
  ) {
    final waiting = _debounce?.isActive == true;
    final artists = _search.kind == _Kind.artists;
    final playlists = _search.kind == _Kind.playlists;
    if (_search.term.isEmpty) {
      final p = context.palette;
      final sources = <CloudSource?>[null, ..._activeSources().keys];
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StaggeredEntrance(
                  index: 0,
                  child: Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          p.accentSoft,
                          p.accent.withValues(alpha: p.isDark ? .20 : .16),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: p.accent.withValues(alpha: p.isDark ? .34 : .26),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: p.accent.withValues(
                            alpha: p.isDark ? .18 : .14,
                          ),
                          blurRadius: 18,
                          spreadRadius: -4,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Icon(
                      playlists
                          ? Icons.queue_music_rounded
                          : artists
                          ? Icons.person_search_rounded
                          : Icons.search_rounded,
                      size: 28,
                      color: p.accentInk,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                StaggeredEntrance(
                  index: 1,
                  child: Text(
                    playlists
                        ? tr(
                            context,
                            '输入歌单名或创建者查找歌单',
                            'Search by playlist name or creator',
                          )
                        : artists
                        ? tr(
                            context,
                            '输入歌手名，查看歌手和作品',
                            'Search for an artist to see their music',
                          )
                        : tr(
                            context,
                            '输入歌名、歌手或专辑名查找歌曲',
                            'Search by song, artist, or album',
                          ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.25,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                StaggeredEntrance(
                  index: 2,
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final source in sources)
                        Tooltip(
                          message: source == null
                              ? _label(null)
                              : widget.cloud.label(source),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: p.panelMuted,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: p.line),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AccountPlatformIcon(
                                  platform: source?.platform,
                                  size: 15,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _label(source),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: p.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (playlists) return _playlistList(busy);
    if (!waiting) {
      if (artists) {
        final matches = _artists().toList();
        if (matches.isNotEmpty) {
          return PageStorage(
            bucket: _search.scroll,
            child: ListView.builder(
              key: const PageStorageKey('search-artists'),
              itemCount: matches.length,
              itemBuilder: (context, index) {
                final artist = matches[index];
                final source = artist.source;
                return SearchArtistRow(
                  key: ValueKey((source, artist.item.id)),
                  artist: artist.item,
                  source: source,
                  sourceLabel: source == null
                      ? _label(null)
                      : widget.cloud.label(source),
                  localTracks: widget.store.artists[artist.item.name],
                  onTap: () => _openArtist(artist),
                );
              },
            ),
          );
        }
      } else {
        final album = _search.album;
        if (_search.showAlbums && album == null) {
          return _albums(context, songs, busy, columns);
        }
        final rows = album == null
            ? songs.take(_search.songLimit).toList()
            : songs.where((row) => _albumName(row) == album).toList();
        if (rows.isNotEmpty) {
          final queue = rows
              .where(widget.playback.canQueue)
              .take(_queueLimit)
              .toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      album ?? '',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: context.palette.ink,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: queue.isEmpty
                        ? null
                        : () {
                            if (_search.artist == null) _record(_search.term);
                            unawaited(
                              guard(
                                context,
                                () => widget.playback.playRows(
                                  queue,
                                  0,
                                  pickedTrack: false,
                                ),
                              ),
                            );
                          },
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(tr(context, '播放全部', 'Play all')),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Expanded(
                child: UnifiedTrackList(
                  key: ValueKey((_search, album)),
                  rows: rows,
                  deck: widget.playback.deck,
                  store: widget.store,
                  wide: widget.wide,
                  cloudPlayback: widget.playback,
                  cloudLibrary: widget.cloud,
                  onPlayRow: (row) {
                    if (_search.artist == null) _record(_search.term);
                    return widget.playback.insertAndPlay(
                      row,
                      limit: _queueLimit,
                    );
                  },
                ),
              ),
            ],
          );
        }
      }
    }
    return Center(
      child: Text(
        busy
            ? tr(context, '正在搜索', 'Searching…')
            : artists
            ? tr(context, '未找到歌手', 'No artists found')
            : tr(context, '未找到歌曲', 'No songs found'),
        style: TextStyle(color: context.palette.muted),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _history(List<String> terms) => Row(
    children: [
      Text(tr(context, '搜索历史', 'Search history')),
      const SizedBox(width: 10),
      Expanded(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 6,
            children: [
              for (final term in terms)
                InputChip(
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      term,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  onPressed: () {
                    _change(term);
                    _record(term);
                  },
                  deleteButtonTooltipMessage: tr(
                    context,
                    '删除搜索记录「$term」',
                    'Remove search “$term”',
                  ),
                  onDeleted: () {
                    unawaited(
                      guard(context, () => widget.store.removeSearch(term)),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
      TextButton(
        onPressed: () {
          unawaited(guard(context, widget.store.clearSearchHistory));
        },
        child: Text(tr(context, '清空', 'Clear all')),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.cloud, widget.store]),
    builder: (context, _) {
      final p = context.palette;
      final search = _search;
      final busy = _debounce?.isActive == true || search.busy;
      final more = search.next.keys.where((s) => !search.errors.contains(s));
      return LayoutBuilder(
        builder: (context, box) {
          final columns = ((box.maxWidth + 14) / 196).ceil().clamp(1, 100);
          final songs = search.kind == _Kind.songs ? _songs() : <MusicRow>[];
          final albums = search.showAlbums && search.album == null;
          final available = albums
              ? songs
                    .map(_albumName)
                    .where((name) => name.isNotEmpty)
                    .toSet()
                    .length
              : songs.length;
          final target = albums ? columns * search.albumRows : search.songLimit;
          final paging = search.kind == _Kind.songs && search.album == null;
          // Providers accept up to ten results. Fill a visible batch in rounds,
          // retaining offsets and bounding requests for sparse artist matches.
          if (paging &&
              !busy &&
              more.isNotEmpty &&
              available < target &&
              search.rounds <
                  (albums ? 40 : PlatformCatalog.maxSongContinuations)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted ||
                  search != _search ||
                  search.loading.isNotEmpty ||
                  search.album != null) {
                return;
              }
              search.rounds++;
              _loadPages(more);
            });
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context),
              if (search.artist == null &&
                  widget.store.searchHistory.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _history(widget.store.searchHistory),
                ),
              const SizedBox(height: 8),
              if (busy)
                InlineBusyIndicator(label: tr(context, '正在搜索', 'Searching'))
              else
                const SizedBox(height: 2),
              const SizedBox(height: 8),
              if (search.issues.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr(
                          context,
                          '${search.issues.map(_label).join('、')}暂未返回结果',
                          'No results yet from ${search.issues.map(_label).join(", ")}',
                        ),
                        style: TextStyle(color: p.muted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: tr(context, '重试搜索', 'Retry search'),
                      onPressed: busy
                          ? null
                          : () => search.issues.forEach(_retry),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              Expanded(child: _results(context, busy, songs, columns)),
              if (_detail == null &&
                  search.album == null &&
                  (more.isNotEmpty || (paging && available > target)))
                Align(
                  alignment: Alignment.center,
                  child: TextButton(
                    onPressed: busy
                        ? null
                        : () {
                            if (!paging) {
                              _loadPages(more);
                              return;
                            }
                            setState(() {
                              search.rounds = 0;
                              if (available >= target) {
                                if (albums) {
                                  search.albumRows += 4;
                                } else {
                                  search.songLimit +=
                                      PlatformCatalog.songBatchSize;
                                }
                              }
                            });
                          },
                    child: Text(tr(context, '加载更多', 'Load more')),
                  ),
                ),
              if (_detail == null && search.cachedOnly.isNotEmpty)
                Text(
                  tr(
                    context,
                    '${search.cachedOnly.map(_label).join('、')}仅匹配已加载曲库',
                    'Searching loaded items only for ${search.cachedOnly.map(_label).join(", ")}',
                  ),
                  style: TextStyle(color: p.muted, fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          );
        },
      );
    },
  );
}
