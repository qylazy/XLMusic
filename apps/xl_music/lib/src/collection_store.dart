import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'collection_data.dart';
import 'accounts.dart';
import 'cloud_track_reference.dart';
import 'cloud_library.dart';
import 'desktop_platform.dart';
import 'library.dart';
import 'local_audio.dart';
import 'playback.dart';
import 'sense/models.dart';
import 'unified_music.dart';
import 'version_choice.dart';

@immutable
final class LocalPlaylist {
  const LocalPlaylist._(this.id, this.name, this.tracks);

  final String id;
  final String name;
  final List<LibraryTrack> tracks;
}

enum CollectionFeedback { favorite, unfavorite, playlist }

/// Ephemeral position in a planned run. It says nothing about how many
/// songs the listener completed. Queue edits invalidate the run by identity.
final class PlaylistPass {
  PlaylistPass(
    this.start,
    this.count,
    this.recent,
    this.folded,
    this.forgotten,
  );
  final int start, count, recent, folded, forgotten;
  bool _finished = false;
  bool get finished => _finished;
}

/// Local collections resolve saved paths against the latest library snapshot.
final class CollectionStore extends ChangeNotifier {
  CollectionStore(
    Directory? root,
    this.deck,
    this.library, {
    this.historyAccount,
    this.pluginByName,
  }) : audio = hasMusicWorkspace && library is LocalLibrary && root != null
           ? LocalAudioIndex(root)
           : null,
       _file = CollectionFile(root) {
    deck.addListener(_observeDeck);
    deck.position.addListener(_observePosition);
    _endSubscription = deck.ends.listen(_observeEnd);
    _observeDeck();
  }

  final Deck deck;
  final Library library;
  final LocalAudioIndex? audio;
  final String? Function(CloudSource)? historyAccount;
  final PluginPlatform? Function(String)? pluginByName;
  final CollectionFile _file;
  late final StreamSubscription<PlaybackEnd> _endSubscription;
  final _recentFailures = <String, DateTime>{};
  final _passes = Expando<PlaylistPass>();
  PlaylistPass? get currentPass =>
      deck.mode == PlayMode.sequential ? _passes[deck.tracks] : null;

  void markPass({
    required int count,
    required int recent,
    required int folded,
    required int forgotten,
  }) {
    if (_disposed ||
        count <= 0 ||
        count > deck.tracks.length ||
        deck.mode != PlayMode.sequential && deck.mode != PlayMode.repeatOne) {
      return;
    }
    _passes[deck.tracks] = PlaylistPass(
      deck.tracks.length - count,
      count,
      recent,
      folded,
      forgotten,
    );
    _notify();
  }

  void _observeEnd(PlaybackEnd end) {
    if (end.reason == PlaybackEndReason.completed &&
        deck.index == deck.tracks.length - 1 &&
        identical(end.track, deck.current)) {
      currentPass?._finished = true;
    }
    if (end.reason != PlaybackEndReason.failed) return;
    final id = senseTrackId(end.track);
    if (id == null) return;
    final now = DateTime.now();
    _recentFailures.removeWhere((_, until) => !until.isAfter(now));
    _recentFailures[id] = now.add(const Duration(minutes: 5));
    if (_recentFailures.length > 200) {
      _recentFailures.remove(_recentFailures.keys.first);
    }
  }

  bool recentlyFailed(MusicRow row) {
    if (_recentFailures.isEmpty) return false;
    final id = savedRowId(row, (s) => historyAccount?.call(s));
    return _recentFailures[id]?.isAfter(DateTime.now()) ?? false;
  }

  CollectionData _data = const CollectionData();
  Future<void> _pending = Future<void>.value();
  Future<void> flush() => _pending;
  bool _restored = false;
  bool _disposed = false;
  Map<String, LibraryTrack> _tracks = const {};
  List<LibraryTrack> _allTracks = const [];
  Map<String, List<LibraryTrack>> _albums = const {};
  Map<String, List<LibraryTrack>> _artists = const {};
  // These immutable views depend only on local paths and the current catalog.
  // Position, search and history writes must not remap every playlist.
  List<LibraryTrack>? _resolvedFavorites;
  int? _missingFavorites;
  Map<String, LibraryTrack>? _localById;
  List<LocalPlaylist>? _resolvedPlaylists;
  int _savedRevision = 0;
  int get savedRevision => _savedRevision;
  Set<String>? _playlistPaths;

  // A song can belong to multiple playlists. Rebuild on the first membership
  // check following an edit, never once per event or playback tick.
  bool inAnyPlaylist(LibraryTrack track) =>
      track is! TransientTrack &&
      (_playlistPaths ??= {
        for (final list in _data.playlists) ...list.paths,
      }).contains(track.path);

  List<LibraryTrack> get allTracks => _allTracks;
  List<LibraryTrack> get favorites =>
      _resolvedFavorites ??= _resolve(_data.favorites);
  List<LibraryTrack> get history => _resolve(_data.history);
  // The ordinary recent list includes short starts. Only the listening
  // classifier can say which tracks were genuinely heard.
  List<SenseEvent> Function()? readListens;
  Map<String, int> Function()? rotationPreferences;

  LibraryTrack? trackForId(String id) => (_localById ??= {
    for (final track in _allTracks) ?senseTrackId(track): track,
  })[id];
  bool indexed(String path) => _tracks.containsKey(path);
  int get missingFavorites => _missingFavorites ??= _data.favorites
      .where(
        (path) =>
            !path.startsWith(_cloudHistoryPrefix) && !_tracks.containsKey(path),
      )
      .length;

  int missingIn(LocalPlaylist playlist) {
    final list = _data.playlists.where((p) => p.id == playlist.id).firstOrNull;
    return list == null ? 0 : list.paths.length - playlist.tracks.length;
  }

  Map<String, VersionChoice> get versions => _data.versions;

  /// Resolve the original list in its saved order, including lost files.
  /// A placeholder is for inspection only and must never reach the decoder.
  List<LocalMusicRow> inspectionRows({String? playlistId}) {
    final paths = playlistId == null
        ? _data.favorites
        : _data.playlists.where((p) => p.id == playlistId).firstOrNull?.paths ??
              const <String>[];
    return [
      for (final path in paths)
        if (!path.startsWith(_cloudHistoryPrefix))
          LocalMusicRow(
            _tracks[path] ??
                _data.savedTags[path] ??
                LibraryTrack(
                  path: path,
                  title: p.basenameWithoutExtension(path),
                  artist: '',
                  album: '',
                  durationMs: 0,
                ),
          ),
    ];
  }

  /// A compare-and-swap also protects undo from overwriting a newer edit.
  Future<bool> updateVersions(
    Map<String, VersionChoice> expected,
    Map<String, VersionChoice?> edits, {
    required bool Function() active,
  }) async {
    var accepted = false;
    await _edit((data) {
      if (_disposed ||
          !identical(expected, data.versions) ||
          edits.isEmpty ||
          !active()) {
        return data;
      }
      final next = {...data.versions};
      for (final entry in edits.entries) {
        final choice = entry.value;
        if (choice == null) {
          next.remove(entry.key);
        } else {
          if (choice.origin != entry.key) return data;
          next[entry.key] = choice;
        }
      }
      if (!VersionChoice.direct(next)) return data;
      accepted = true;
      return data.copyWith(versions: Map.unmodifiable(next));
    });
    return accepted;
  }

  List<String> get searchHistory => List.unmodifiable(_data.searchHistory);

  Future<void> rememberSearch(String query) {
    final term = query.trim();
    if (term.isEmpty || term.length > 120) return Future.value();
    final key = term.toLowerCase();
    return _edit((data) {
      if (data.searchHistory.firstOrNull == term) return data;
      final updated = [
        term,
        ...data.searchHistory.where((item) => item.toLowerCase() != key),
      ].take(CollectionData.searchHistoryLimit).toList();
      return data.copyWith(searchHistory: updated);
    });
  }

  Future<void> removeSearch(String term) => _edit((data) {
    if (!data.searchHistory.contains(term)) return data;
    return data.copyWith(
      searchHistory: data.searchHistory.where((item) => item != term).toList(),
    );
  });

  Future<void> clearSearchHistory() => _edit(
    (data) => data.searchHistory.isEmpty
        ? data
        : data.copyWith(searchHistory: const []),
  );

  ({int entries, int bytes}) get historyCacheUsage => (
    entries: _data.history.length,
    bytes: _data.history.isEmpty
        ? 0
        : utf8.encode(jsonEncode(_data.history)).length,
  );
  // Decode immutable references once, but always re-check ownership. A plugin
  // can be removed or reinstalled without a write to the collection file.
  final _historyIndex = <String, ({CloudMusicRow row, String account})>{};

  ({CloudMusicRow row, String account})? _historyRecord(String key) {
    if (!key.startsWith(_cloudHistoryPrefix)) return null;
    final cached = _historyIndex[key];
    if (cached != null) return cached;
    final record = _decodeCloudHistory(key, pluginByName);
    if (record != null && record.row.source.platform is AccountPlatform) {
      _historyIndex[key] = record;
    }
    return record;
  }

  List<MusicRow> get historyRows {
    final owners = <CloudSource, String?>{};
    final rows = <MusicRow>[];
    for (final key in _data.history) {
      if (_tracks[key] case final track?) {
        rows.add(LocalMusicRow(track));
      } else if (_historyRecord(key) case final record?) {
        final source = record.row.source;
        final owner = owners.putIfAbsent(
          source,
          () => historyAccount?.call(source),
        );
        if (owner == record.account) rows.add(record.row);
      }
    }
    return rows;
  }

  CloudMusicRow? _visibleCloudHistory(String key) {
    final record = _decodeCloudHistory(key, pluginByName);
    if (record == null ||
        historyAccount?.call(record.row.source) != record.account) {
      return null;
    }
    return record.row;
  }

  Map<String, List<LibraryTrack>> get albums => _albums;
  Map<String, List<LibraryTrack>> get artists => _artists;
  List<LocalPlaylist> get playlists =>
      _resolvedPlaylists ??= List<LocalPlaylist>.unmodifiable(
        _data.playlists.map(
          (list) => LocalPlaylist._(list.id, list.name, _resolve(list.paths)),
        ),
      );

  // A local bookmark contains display metadata and the account fingerprint,
  // never an audio URL or a credential. Do not write to the remote library.
  bool canBookmark(CloudMusicRow? row) =>
      row != null &&
      !row.source.web &&
      (row.source.platform == AccountPlatform.kugou ||
          row.source.platform == AccountPlatform.soda) &&
      historyAccount?.call(row.source) != null;
  Set<String>? _indexedFavorites;
  final _bookmarkIndex = <(String, String), CloudMusicRow>{};
  void _indexBookmarks() {
    if (identical(_indexedFavorites, _data.favorites)) return;
    _indexedFavorites = _data.favorites;
    _bookmarkIndex.clear();
    for (final ref in _data.favorites) {
      final record = _decodeCloudHistory(ref, pluginByName);
      if (record != null) {
        _bookmarkIndex[(record.account, record.row.key)] = record.row;
      }
    }
  }

  List<CloudMusicRow> get bookmarks {
    _indexBookmarks();
    return [
      for (final e in _bookmarkIndex.entries)
        if (canBookmark(e.value) &&
            historyAccount?.call(e.value.source) == e.key.$1)
          e.value,
    ];
  }

  bool bookmarked(CloudMusicRow row) {
    _indexBookmarks();
    return _bookmarkIndex.containsKey((
      historyAccount?.call(row.source),
      row.key,
    ));
  }

  Future<void> toggleBookmark(CloudMusicRow row) async {
    final owner = historyAccount?.call(row.source);
    if (owner == null || !canBookmark(row)) return;
    final reference = cloudTrackReference(row, owner, row.item.durationMs);
    if (reference == null) return;
    final ref = '$_cloudHistoryPrefix${jsonEncode(reference)}';
    if (ref.length > 8192) throw StateError('曲目信息过长，无法收藏');
    final feedback = onBookmarkChanged;
    final generation = historyGeneration;
    bool? liked;
    await _edit((data) {
      if (historyAccount?.call(row.source) != owner) return data;
      final paths = {...data.favorites};
      paths.removeWhere((e) => _visibleCloudHistory(e)?.key == row.key);
      liked = paths.length == data.favorites.length;
      if (liked!) paths.add(ref);
      return data.copyWith(favorites: paths);
    });
    if (!_disposed &&
        liked != null &&
        generation != null &&
        generation == historyGeneration &&
        identical(feedback, onBookmarkChanged) &&
        historyAccount?.call(row.source) == owner) {
      feedback?.call(row.source, row.item, liked!);
    }
  }

  bool canBookmarkTrack(TransientTrack track) {
    final row = track.musicRow;
    return row != null &&
        canBookmark(row) &&
        track.historyAccount == historyAccount?.call(row.source);
  }

  bool isFavorite(LibraryTrack track) => track is TransientTrack
      ? canBookmarkTrack(track) && bookmarked(track.musicRow!)
      : _data.favorites.contains(track.path);
  bool get historyEnabled => _data.historyEnabled;
  // Learning is suspended immediately, even while a settings write is pending.
  int? get historyGeneration =>
      _restored && !_suspendHistory && historyEnabled ? _historyEpoch : null;
  Future<void> Function()? onHistoryCleared;
  void Function(LibraryTrack, CollectionFeedback)? onFeedback;
  void Function(CloudSource, AccountItem, bool)? onBookmarkChanged;
  bool get lookupLocalCovers => _data.lookupLocalCovers;

  Future<void> setLookupLocalCovers(bool value) => _edit(
    (data) => data.lookupLocalCovers == value
        ? data
        : data.copyWith(lookupLocalCovers: value),
  );

  List<String> displayOrder(String group) =>
      _data.displayOrders[group] ?? const [];

  Future<void> moveDisplayItem(
    String group,
    List<String> visibleIds,
    String moved,
    String target,
  ) => _edit((data) {
    final visible = visibleIds.toSet();
    if (moved == target ||
        !visible.contains(moved) ||
        !visible.contains(target)) {
      return data;
    }
    final previous = data.displayOrders[group] ?? const [];
    final ordered = <String>{
      ...previous.where(visible.contains),
      ...visibleIds,
    }.toList();
    final destination = ordered.indexOf(target);
    ordered.remove(moved);
    ordered.insert(destination, moved);
    final updated = {...data.displayOrders}..remove(group);
    final movedIds = ordered.iterator;
    final saved = <String>[];
    var hidden = 0;
    for (final id in {...previous, ...visibleIds}) {
      if (visible.contains(id)) {
        movedIds.moveNext();
        saved.add(movedIds.current);
      } else if (hidden++ < 4096) {
        saved.add(id);
      }
    }
    updated[group] = saved;
    if (updated.length > 64) updated.remove(updated.keys.first);
    return data.copyWith(displayOrders: updated);
  });

  Future<void> moveLocalPlaylist(String moved, String target) => _edit((data) {
    final from = data.playlists.indexWhere((item) => item.id == moved);
    final to = data.playlists.indexWhere((item) => item.id == target);
    if (from < 0 || to < 0 || from == to) return data;
    final playlists = [...data.playlists];
    playlists.insert(to, playlists.removeAt(from));
    return data.copyWith(playlists: playlists);
  });

  /// Use the group's first track for its display name.
  static String albumKey(LibraryTrack track) {
    final artist = track.artist.trim();
    return '${artist.length}:$artist${track.album.trim()}';
  }

  List<LibraryTrack> _resolve(Iterable<String> paths) =>
      List<LibraryTrack>.unmodifiable([
        for (final path in paths) ?_tracks[path],
      ]);

  Future<void> load() => refresh();

  Future<void> refresh() => _enqueue(() async {
    final tracks = <String, LibraryTrack>{};
    for (var offset = 0; !_disposed; offset += Catalog.pageSize) {
      final page = await library.search('', offset, Catalog.pageSize);
      for (final track in page) {
        tracks[track.path] = track;
      }
      if (page.length < Catalog.pageSize) break;
    }

    if (_disposed) return;
    final albums = <String, List<LibraryTrack>>{};
    final artists = <String, List<LibraryTrack>>{};
    for (final track in tracks.values) {
      (albums[albumKey(track)] ??= []).add(track);
      (artists[track.artist.trim()] ??= []).add(track);
    }
    // Preserve the stable library order for equal or missing track numbers.
    // This changes album playback only, never a user's playlist or queue.
    for (final album in albums.values) {
      if (!album.any((t) => t.trackNumber != null || t.discNumber != null)) {
        continue;
      }
      mergeSort<LibraryTrack>(
        album,
        compare: (a, b) {
          final disc = (a.discNumber ?? 1).compareTo(b.discNumber ?? 1);
          if (disc != 0) return disc;
          return (a.trackNumber ?? 0x100000000).compareTo(
            b.trackNumber ?? 0x100000000,
          );
        },
      );
    }

    _tracks = tracks;
    // Backfill old collections in memory and save with the next actual edit.
    // The original file is not rewritten just because the app launched.
    _data = _withSavedTags(_data);
    _localById = null;
    _missingFavorites = null;
    _resolvedFavorites = null;
    _resolvedPlaylists = null;
    _allTracks = List<LibraryTrack>.unmodifiable(tracks.values);
    audio?.sync(_allTracks);
    _albums = _freezeGroups(albums);
    _artists = _freezeGroups(artists);
    _notify();
  });

  Map<String, List<LibraryTrack>> _freezeGroups(
    Map<String, List<LibraryTrack>> groups,
  ) => Map<String, List<LibraryTrack>>.unmodifiable(
    groups.map(
      (key, tracks) => MapEntry(key, List<LibraryTrack>.unmodifiable(tracks)),
    ),
  );

  // Capture consent when the user acts. An edit still waiting for disk must
  // not reappear after memory is cleared or learning is switched on again.
  void Function(CollectionFeedback)? _feedbackFor(LibraryTrack track) {
    final generation = historyGeneration;
    final callback = onFeedback;
    if (generation == null || callback == null) return null;
    return (action) {
      if (!_disposed &&
          generation == historyGeneration &&
          identical(callback, onFeedback)) {
        callback(track, action);
      }
    };
  }

  Future<void> toggleFavorite(LibraryTrack track) {
    if (track is TransientTrack) {
      return canBookmarkTrack(track)
          ? toggleBookmark(track.musicRow!)
          : Future<void>.value();
    }
    final feedback = _feedbackFor(track);
    return _edit((data) {
      final paths = {...data.favorites};
      if (!paths.remove(track.path)) paths.add(track.path);
      return data.copyWith(favorites: paths);
    }).then((_) {
      feedback?.call(
        isFavorite(track)
            ? CollectionFeedback.favorite
            : CollectionFeedback.unfavorite,
      );
    });
  }

  static final _random = Random.secure();

  static String _newPlaylistId() => List.generate(
    4,
    (_) => _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
  ).join();

  Future<void> createPlaylist(String name) => _edit((data) {
    final label = _playlistName(name);
    return data.copyWith(
      playlists: [
        ...data.playlists,
        PlaylistData(_newPlaylistId(), label, const []),
      ],
    );
  });

  /// Save exactly the preview the listener approved in one atomic file edit.
  /// A stale preview never creates a partial playlist or replaces an old one.
  Future<int> createClassifiedPlaylists(
    Map<String, List<LibraryTrack>> groups, {
    required bool Function() active,
  }) async {
    var count = 0;
    await _edit((data) {
      if (!active() || _disposed) throw StateError('分类已停止');
      final names = data.playlists.map((p) => p.name).toSet();
      final added = <PlaylistData>[];
      for (final group in groups.entries) {
        if (group.value.isEmpty) continue;
        final paths = <String>{};
        for (final track in group.value) {
          if (_tracks[track.path] != track) throw StateError('本地音乐已更新');
          paths.add(track.path);
        }
        final base = 'AI · ${_playlistName(group.key)}';
        var label = base;
        for (var n = 2; !names.add(label); n++) {
          label = '$base ($n)';
        }
        added.add(
          PlaylistData(_newPlaylistId(), label, paths.toList(growable: false)),
        );
      }
      count = added.length;
      return count == 0
          ? data
          : data.copyWith(playlists: [...data.playlists, ...added]);
    });
    return count;
  }

  Future<void> renamePlaylist(String id, String name) =>
      _editPlaylist(id, (list) {
        final label = _playlistName(name);
        return label == list.name ? list : PlaylistData(id, label, list.paths);
      });

  Future<void> deletePlaylist(String id) => _edit((data) {
    final lists = data.playlists.where((list) => list.id != id).toList();
    return lists.length == data.playlists.length
        ? data
        : data.copyWith(playlists: lists);
  });

  Future<void> movePlaylist(int from, int to) => _edit((data) {
    RangeError.checkValidIndex(from, data.playlists, 'from');
    RangeError.checkValidIndex(to, data.playlists, 'to');
    if (from == to) return data;
    final lists = [...data.playlists];
    lists.insert(to, lists.removeAt(from));
    return data.copyWith(playlists: lists);
  });

  Future<void> addToPlaylist(String id, LibraryTrack track) {
    if (track is TransientTrack) return Future<void>.value();
    final feedback = _feedbackFor(track);
    var added = false;
    return _editPlaylist(id, (list) {
      if (list.paths.contains(track.path)) return list;
      added = true;
      return PlaylistData(id, list.name, [...list.paths, track.path]);
    }).then((_) {
      if (added) feedback?.call(CollectionFeedback.playlist);
    });
  }

  Future<void> removeFromPlaylist(String id, LibraryTrack track) =>
      _editPlaylist(id, (list) {
        final paths = [...list.paths];
        return paths.remove(track.path)
            ? PlaylistData(id, list.name, paths)
            : list;
      });

  Future<void> moveTrack(
    String id,
    int from,
    int to, {
    bool includeMissing = false,
  }) => _editPlaylist(id, (list) {
    // Positions in the public playlist omit tracks outside the index.
    final indexes = [
      for (var i = 0; i < list.paths.length; i++)
        if (includeMissing || _tracks.containsKey(list.paths[i])) i,
    ];
    RangeError.checkValidIndex(from, indexes, 'from');
    RangeError.checkValidIndex(to, indexes, 'to');
    if (from == to) return list;
    final paths = [...list.paths];
    final ordered = [for (final index in indexes) paths[index]];
    ordered.insert(to, ordered.removeAt(from));
    for (var i = 0; i < indexes.length; i++) {
      paths[indexes[i]] = ordered[i];
    }
    return PlaylistData(id, list.name, paths);
  });

  static String _playlistName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError.value(name, 'name');
    return trimmed;
  }

  Future<void> _editPlaylist(
    String id,
    PlaylistData Function(PlaylistData) edit,
  ) => _edit((data) {
    final index = data.playlists.indexWhere((list) => list.id == id);
    if (index < 0) return data;
    final old = data.playlists[index];
    final updated = edit(old);
    if (identical(old, updated)) return data;
    return data.copyWith(playlists: [...data.playlists]..[index] = updated);
  });

  Future<void> removeHistory(LibraryTrack track) => _edit((data) {
    final paths = [...data.history];
    return paths.remove(track.path) ? data.copyWith(history: paths) : data;
  });

  Future<void> removeHistoryRow(MusicRow row) => switch (row) {
    LocalMusicRow(:final track) => removeHistory(track),
    CloudMusicRow() => _edit(
      (data) => data.copyWith(
        history: data.history
            .where((key) => _visibleCloudHistory(key)?.key != row.key)
            .toList(),
      ),
    ),
  };

  Future<void> clearHistory() async {
    _historyEpoch++;
    _recentFailures.clear();
    // Even an empty recent list can have learning evidence, e.g. a favorite.
    await Future.wait([
      _edit(
        (data) =>
            data.history.isEmpty ? data : data.copyWith(history: const []),
      ),
      ?onHistoryCleared?.call(),
    ]);
  }

  int _historyEpoch = 0;
  int _preferenceEdits = 0;
  bool _suspendHistory = false;

  Future<void> setHistoryEnabled(bool enabled) {
    final edit = ++_preferenceEdits;
    if (!enabled) {
      _historyEpoch++;
      _recentFailures.clear();
      _suspendHistory = true;
      if (!_disposed) notifyListeners();
    }
    return _edit((data) {
      return enabled == data.historyEnabled
          ? data
          : data.copyWith(historyEnabled: enabled);
    }).whenComplete(() {
      if (edit == _preferenceEdits && _suspendHistory) {
        _suspendHistory = false;
        if (!_disposed) notifyListeners();
      }
    });
  }

  String? _playingPath;
  int? _playingIndex;
  List<LibraryTrack>? _playingQueue;
  bool _playing = false;
  bool _played = false;
  Duration _position = Duration.zero;
  final Stopwatch _clock = Stopwatch()..start();
  Duration _sampledAt = Duration.zero;
  int _advances = 0;

  void _observeDeck() {
    if (deck.playing || deck.index != deck.tracks.length - 1) {
      currentPass?._finished = false;
    }
    _observePlayback(positionChanged: false);
  }

  void _observePosition() => _observePlayback(positionChanged: true);

  void _observePlayback({required bool positionChanged}) {
    final current = deck.current;
    final path = current?.path;
    final position = deck.position.value;
    final now = _clock.elapsed;
    final previous = _position;
    final queueChanged =
        deck.index != _playingIndex || !identical(deck.tracks, _playingQueue);
    final newTrack =
        path != _playingPath ||
        (queueChanged && position == Duration.zero && previous > position);
    final elapsed = now - _sampledAt;
    _position = position;
    _playingIndex = deck.index;
    _playingQueue = deck.tracks;
    if (newTrack || positionChanged || !_playing) _sampledAt = now;

    if (newTrack) {
      _playingPath = path;
      _played = false;
      _advances = 0;
    }
    final jumped =
        position < previous ||
        position - previous > elapsed + const Duration(milliseconds: 750);
    if (!deck.playing || !_playing || jumped) _advances = 0;
    final wasPlaying = _playing;
    _playing = deck.playing;
    if (_playing &&
        _recentFailures.isNotEmpty &&
        current != null &&
        (newTrack || !wasPlaying)) {
      _recentFailures.remove(senseTrackId(current));
    }
    if (path == null ||
        !positionChanged ||
        !wasPlaying ||
        !_playing ||
        newTrack ||
        jumped ||
        _played ||
        position <= previous) {
      return;
    }
    // A queue selection, play flag or isolated seek can all precede audio.
    if (++_advances < 2) return;
    _played = true;
    if (_suspendHistory || (_restored && !historyEnabled)) return;
    bool ownsPlayingTrack() {
      if (current is! TransientTrack) return true;
      final source = current.musicRow?.source;
      return source != null &&
          current.historyAccount != null &&
          current.historyAccount == historyAccount?.call(source);
    }

    if (!ownsPlayingTrack()) return;
    final dataKey = current is TransientTrack
        ? _encodeCloudHistory(current, deck.duration.inMilliseconds)
        : path;
    if (dataKey == null) return;
    final epoch = _historyEpoch;
    unawaited(
      _edit((data) {
        if (!data.historyEnabled ||
            epoch != _historyEpoch ||
            !ownsPlayingTrack() ||
            (data.history.isNotEmpty && data.history.first == dataKey)) {
          return data;
        }
        final recent = [
          dataKey,
          ...data.history.where((entry) {
            if (entry == dataKey) return false;
            if (current is! TransientTrack) return true;
            final previous = _historyRecord(entry);
            return previous?.row.key != current.musicRow?.key ||
                previous?.account != current.historyAccount;
          }),
        ];
        return data.copyWith(
          history: recent.take(CollectionData.historyLimit).toList(),
        );
      }).catchError((Object error) {
        debugPrint('未能保存播放历史 · ${error.runtimeType}');
      }),
    );
  }

  CollectionData _withSavedTags(CollectionData data) {
    final tags = <String, LibraryTrack>{};
    var budget = 2000000;
    for (final path in {
      ...data.favorites,
      for (final p in data.playlists) ...p.paths,
    }) {
      final track = _tracks[path] ?? data.savedTags[path];
      if (track == null ||
          track is TransientTrack ||
          track.title.length > 512 ||
          track.artist.length > 512 ||
          track.album.length > 512 ||
          path.startsWith(_cloudHistoryPrefix)) {
        continue;
      }
      budget -=
          path.length +
          track.title.length +
          track.artist.length +
          track.album.length +
          32;
      if (budget < 0) break;
      tags[path] = track;
    }
    return data.copyWith(savedTags: tags);
  }

  Future<void> _edit(CollectionData Function(CollectionData) edit) =>
      _enqueue(() async {
        var updated = edit(_data);
        if (identical(updated, _data)) return;
        if (!identical(updated.favorites, _data.favorites) ||
            !identical(updated.playlists, _data.playlists)) {
          updated = _withSavedTags(updated);
        }
        await _file.write(updated);
        _replaceData(updated);
        _notify();
      });

  void _replaceData(CollectionData updated) {
    final favoritesChanged = !identical(updated.favorites, _data.favorites);
    final playlistsChanged = !identical(updated.playlists, _data.playlists);
    if (favoritesChanged || playlistsChanged) _savedRevision++;
    if (favoritesChanged) {
      _resolvedFavorites = null;
      _missingFavorites = null;
      _indexedFavorites = null;
      _bookmarkIndex.clear();
    }
    if (playlistsChanged) {
      _resolvedPlaylists = null;
      _playlistPaths = null;
    }
    if (!identical(updated.history, _data.history) &&
        _historyIndex.isNotEmpty) {
      final kept = updated.history.toSet();
      _historyIndex.removeWhere((key, _) => !kept.contains(key));
    }
    _data = updated;
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    if (_disposed) return Future<void>.value();
    final next = _pending.then((_) async {
      if (!_restored) {
        _replaceData(await _file.read());
        _restored = true;
      }
      await operation();
    });
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_endSubscription.cancel());
    _historyIndex.clear();
    audio?.dispose();
    deck.removeListener(_observeDeck);
    deck.position.removeListener(_observePosition);
    super.dispose();
  }
}

const _cloudHistoryPrefix = 'xlmusic-cloud-history:';

String? _encodeCloudHistory(TransientTrack track, int durationMs) {
  final row = track.musicRow;
  final account = track.historyAccount;
  if (row == null || account == null) return null;
  final reference = cloudTrackReference(row, account, durationMs);
  if (reference == null) return null;
  final data = jsonEncode(reference);
  return '$_cloudHistoryPrefix$data';
}

({CloudMusicRow row, String account})? _decodeCloudHistory(
  String value,
  PluginPlatform? Function(String)? pluginByName,
) {
  if (!value.startsWith(_cloudHistoryPrefix) || value.length > 8192) {
    return null;
  }
  try {
    final data = jsonDecode(value.substring(_cloudHistoryPrefix.length));
    return readCloudTrackReference(data, pluginByName);
  } on FormatException {
    return null;
  }
}
