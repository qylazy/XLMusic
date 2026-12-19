import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'collection_data.dart';
import 'accounts.dart';
import 'accounts/cloud_cover_url.dart';
import 'cloud_library.dart';
import 'library.dart';
import 'playback.dart';
import 'unified_music.dart';

import 'dart:convert';

@immutable
final class LocalPlaylist {
  const LocalPlaylist._(this.id, this.name, this.tracks);

  final String id;
  final String name;
  final List<LibraryTrack> tracks;
}

/// Local collections resolve saved paths against the latest library snapshot.
final class CollectionStore extends ChangeNotifier {
  CollectionStore(
    Directory? root,
    this.deck,
    this.library, {
    this.historyAccount,
    this.pluginByName,
  }) : _file = CollectionFile(root) {
    deck.addListener(_observeDeck);
    deck.position.addListener(_observePosition);
    _observeDeck();
  }

  final Deck deck;
  final Library library;
  final String? Function(CloudSource)? historyAccount;
  final PluginPlatform? Function(String)? pluginByName;
  final CollectionFile _file;

  CollectionData _data = const CollectionData();
  Future<void> _pending = Future<void>.value();
  bool _restored = false;
  bool _disposed = false;
  Map<String, LibraryTrack> _tracks = const {};
  List<LibraryTrack> _allTracks = const [];
  Map<String, List<LibraryTrack>> _albums = const {};
  Map<String, List<LibraryTrack>> _artists = const {};

  List<LibraryTrack> get allTracks => _allTracks;
  List<LibraryTrack> get favorites => _resolve(_data.favorites);
  List<LibraryTrack> get history => _resolve(_data.history);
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
  List<MusicRow> get historyRows => [
    for (final key in _data.history)
      if (_tracks[key] case final track?)
        LocalMusicRow(track)
      else
        ?_visibleCloudHistory(key),
  ];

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
  List<LocalPlaylist> get playlists => List<LocalPlaylist>.unmodifiable(
    _data.playlists.map(
      (list) => LocalPlaylist._(list.id, list.name, _resolve(list.paths)),
    ),
  );

  bool isFavorite(LibraryTrack track) => _data.favorites.contains(track.path);
  bool get historyEnabled => _data.historyEnabled;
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

    _tracks = tracks;
    _allTracks = List<LibraryTrack>.unmodifiable(tracks.values);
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

  Future<void> toggleFavorite(LibraryTrack track) {
    if (track is TransientTrack) return Future<void>.value();
    return _edit((data) {
      final paths = {...data.favorites};
      if (!paths.remove(track.path)) paths.add(track.path);
      return data.copyWith(favorites: paths);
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
    return _editPlaylist(id, (list) {
      if (list.paths.contains(track.path)) return list;
      return PlaylistData(id, list.name, [...list.paths, track.path]);
    });
  }

  Future<void> removeFromPlaylist(String id, LibraryTrack track) =>
      _editPlaylist(id, (list) {
        final paths = [...list.paths];
        return paths.remove(track.path)
            ? PlaylistData(id, list.name, paths)
            : list;
      });

  Future<void> moveTrack(String id, int from, int to) =>
      _editPlaylist(id, (list) {
        // Positions in the public playlist omit tracks outside the index.
        final indexes = [
          for (var i = 0; i < list.paths.length; i++)
            if (_tracks.containsKey(list.paths[i])) i,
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

  Future<void> clearHistory() => _edit(
    (data) => data.history.isEmpty ? data : data.copyWith(history: const []),
  );

  int _historyEpoch = 0;
  int _preferenceEdits = 0;
  bool _suspendHistory = false;

  Future<void> setHistoryEnabled(bool enabled) {
    final edit = ++_preferenceEdits;
    if (!enabled) {
      _historyEpoch++;
      _suspendHistory = true;
    }
    return _edit((data) {
      return enabled == data.historyEnabled
          ? data
          : data.copyWith(historyEnabled: enabled);
    }).whenComplete(() {
      if (edit == _preferenceEdits) _suspendHistory = false;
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

  void _observeDeck() => _observePlayback(positionChanged: false);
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
            final previous = _decodeCloudHistory(entry, pluginByName);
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

  Future<void> _edit(CollectionData Function(CollectionData) edit) =>
      _enqueue(() async {
        final updated = edit(_data);
        if (identical(updated, _data)) return;
        await _file.write(updated);
        _data = updated;
        _notify();
      });

  Future<void> _enqueue(Future<void> Function() operation) {
    if (_disposed) return Future<void>.value();
    final next = _pending.then((_) async {
      if (!_restored) {
        _data = await _file.read();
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
  final (platform: platform, web: web) = row.source;
  final data = jsonEncode({
    'platform': platform.name,
    'web': web,
    'account': account,
    'id': row.item.id,
    'title': row.title,
    'artist': row.artist,
    if (track.album.isNotEmpty) 'album': track.album,
    'durationMs': durationMs > 0 ? durationMs : track.durationMs,
    // Plugin URLs can be ephemeral. Never persist them with playback history.
    'cover': platform is AccountPlatform
        ? cloudCoverUrl(platform, row.item.coverUrl?.toString())?.toString()
        : null,
  });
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
    if (data
        case {
          'platform': String name,
          'web': bool web,
          'account': String account,
          'id': String id,
          'title': String title,
          'artist': String artist,
          'cover': final cover,
        }
        when RegExp(r'^[a-f0-9]{64}$').stringMatch(account) == account) {
      final platform = switch (name) {
        'netease' when !web => AccountPlatform.netease,
        'qq' => AccountPlatform.qq,
        _ when !web && name.startsWith('plugin.') => pluginByName?.call(name),
        _ => null,
      };
      if (platform == null ||
          title.isEmpty ||
          id.isEmpty ||
          id.length > (platform is PluginPlatform ? 256 : 160)) {
        return null;
      }
      return (
        row: CloudMusicRow(
          (platform: platform, web: web),
          AccountItem(
            id,
            title,
            artist,
            album: switch (data['album']) {
              String album when album.length <= 512 => album,
              _ => '',
            },
            durationMs: accountTrackDuration(data['durationMs']),
            coverUrl: platform is AccountPlatform
                ? cloudCoverUrl(platform, cover)
                : null,
          ),
        ),
        account: account,
      );
    }
  } on FormatException {
    return null;
  }
  return null;
}
