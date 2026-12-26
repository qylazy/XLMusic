import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'account_ui.dart';
import 'accounts.dart';
import 'cloud_library.dart';
import 'cloud_collection_art.dart';
import 'representative_art.dart';
import 'cloud_playback.dart';
import 'collection_page.dart';
import 'collection_store.dart';
import 'app_language.dart';
import 'design.dart';
import 'motion.dart';
import 'library.dart';
import 'search_artist_row.dart';
import 'sources.dart' show PluginQuery;
import 'unified_music.dart';

/// One user-initiated search. Repeating a command must also replace edits
/// made since the last request for the same query.
final class MusicSearchRequest {
  MusicSearchRequest(this.query, {required this.artists});

  final String query;
  final bool artists;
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

enum _Kind { songs, artists, albums }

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
  final next = <CloudSource?, int>{};
  final errors = <CloudSource?>{};
  final loading = <CloudSource?>{};
  final cachedOnly = <CloudSource>{};
  final scroll = PageStorageBucket();
}

class _GlobalMusicSearchState extends State<GlobalMusicSearch> {
  _Kind? _hoverMode;

  static const _pageSize = PlatformCatalog.searchPageSize;
  static const _queueLimit = 200;
  final _field = TextEditingController();
  var _scope = <CloudSource, _Session>{};
  var _search = _Search('', _Kind.songs);
  _Search? _previous;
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
  void didUpdateWidget(GlobalMusicSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request) _applyRequest();
  }

  void _applyRequest() {
    final request = widget.request;
    if (request == null) return;
    _change(
      request.query.characters.take(120).toString(),
      kind: request.artists ? _Kind.artists : _Kind.songs,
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
    for (final source in widget.cloud.catalog.searchSources) {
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
      _search = search;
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
        final artists = search.kind == _Kind.artists;
        final supported = widget.cloud.catalog.supportsSearch(
          source,
          artists: artists,
        );
        if (supported) {
          search.next[source] = 0;
        } else {
          search.cachedOnly.add(source);
        }
      }
    });
    _loadPages(search.next.keys);
  }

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
          widget.library.search(search.term, offset, _pageSize),
        );
        if (!current()) return;
        final count = search.songs.length;
        for (final track in tracks) {
          search.songs[track.path] = LocalMusicRow(track);
        }
        added = search.songs.length > count;
        next = tracks.length == _pageSize ? offset + tracks.length : null;
      } else {
        if (source.platform.hostManaged) {
          await _waitUntilReady(source.account, operation);
          if (!current()) return;
        }
        final page = await widget.cloud.catalog.query(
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
        final count = search.artists.length + search.songs.length;
        for (final item in page.items) {
          if (search.kind == _Kind.artists) {
            search.artists[(source, item.id)] = (source: source, item: item);
          } else {
            final row = CloudMusicRow(source, item);
            search.songs[row.key] = row;
          }
        }
        added = search.artists.length + search.songs.length > count;
        next = page.nextOffset;
      }
      if (next == null || next <= offset || !added) {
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
      ? tr(context, '本地音乐', 'Local music')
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

  Widget _header(BuildContext context) {
    final p = context.palette;
    final artists = _search.kind == _Kind.artists;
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
          hintText: artists
              ? tr(context, '搜索歌手', 'Search artists')
              : tr(context, '搜索歌曲、歌手或专辑', 'Search songs, artists or albums'),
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
                        icon: Icon(
                          kind == _Kind.songs
                              ? Icons.music_note_rounded
                              : kind == _Kind.albums
                              ? Icons.album_rounded
                              : Icons.person_rounded,
                          size: 17,
                        ),
                        label: Text(
                          kind == _Kind.songs
                              ? tr(context, '歌曲', 'Songs')
                              : kind == _Kind.albums
                              ? tr(context, '专辑', 'Albums')
                              : tr(context, '歌手', 'Artists'),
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
        if (constraints.maxWidth < 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [field, const SizedBox(height: 6), trailing],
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

  Widget _results(
    BuildContext context,
    bool busy,
    List<MusicRow> songs,
    int columns,
  ) {
    final waiting = _debounce?.isActive == true;
    final artists = _search.kind == _Kind.artists;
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
                      artists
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
                    artists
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
      final busy = _debounce?.isActive == true || search.loading.isNotEmpty;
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
              if (search.errors.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr(
                          context,
                          '${search.errors.map(_label).join('、')}暂未返回结果',
                          'No results yet from ${search.errors.map(_label).join(", ")}',
                        ),
                        style: TextStyle(color: p.muted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: tr(context, '重试搜索', 'Retry search'),
                      onPressed: busy ? null : () => _loadPages(search.errors),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              Expanded(child: _results(context, busy, songs, columns)),
              if (search.album == null &&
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
              if (search.cachedOnly.isNotEmpty)
                Text(
                  tr(
                    context,
                    '${search.cachedOnly.map(_label).join('、')}仅匹配已加载曲库',
                    'Searching loaded tracks only for ${search.cachedOnly.map(_label).join(", ")}',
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
