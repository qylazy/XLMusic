import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

final class PlaylistData {
  const PlaylistData(this.id, this.name, this.paths);

  final String id;
  final String name;
  final List<String> paths;
}

final class CollectionData {
  const CollectionData({
    this.favorites = const {},
    this.playlists = const [],
    this.history = const [],
    this.searchHistory = const [],
    this.historyEnabled = true,
    this.lookupLocalCovers = false,
    this.displayOrders = const {},
  });

  static const historyLimit = 200;
  static const searchHistoryLimit = 20;
  final Set<String> favorites;
  final List<PlaylistData> playlists;
  final List<String> history;
  final List<String> searchHistory;
  final bool historyEnabled;
  final bool lookupLocalCovers;
  final Map<String, List<String>> displayOrders;

  CollectionData copyWith({
    Set<String>? favorites,
    List<PlaylistData>? playlists,
    List<String>? history,
    List<String>? searchHistory,
    bool? historyEnabled,
    bool? lookupLocalCovers,
    Map<String, List<String>>? displayOrders,
  }) => CollectionData(
    favorites: favorites ?? this.favorites,
    playlists: playlists ?? this.playlists,
    history: history ?? this.history,
    searchHistory: searchHistory ?? this.searchHistory,
    historyEnabled: historyEnabled ?? this.historyEnabled,
    lookupLocalCovers: lookupLocalCovers ?? this.lookupLocalCovers,
    displayOrders: displayOrders ?? this.displayOrders,
  );

  static CollectionData fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return const CollectionData();
    final playlists = <PlaylistData>[];
    final ids = <String>{};
    if (json['playlists'] case final List<dynamic> records) {
      for (final record in records) {
        if (record is! Map<String, dynamic>) continue;
        final id = record['id'];
        final name = record['name'];
        if (id is! String ||
            id.isEmpty ||
            name is! String ||
            name.trim().isEmpty ||
            !ids.add(id)) {
          continue;
        }
        playlists.add(PlaylistData(id, name, _paths(record['paths']).toList()));
      }
    }
    return CollectionData(
      favorites: _paths(json['favorites']),
      playlists: playlists,
      history: _paths(json['history'], limit: historyLimit).toList(),
      searchHistory: _searches(json['searchHistory']),
      historyEnabled: json['historyEnabled'] != false,
      lookupLocalCovers: json['lookupLocalCovers'] == true,
      displayOrders: switch (json['displayOrders']) {
        final Map<String, dynamic> orders => {
          for (final entry in orders.entries.take(64))
            entry.key: _paths(entry.value).toList(),
        },
        _ => const {},
      },
    );
  }

  static List<String> _searches(Object? value) {
    if (value is! List) return const [];
    final entries = <String>[];
    final seen = <String>{};
    for (final raw in value.whereType<String>()) {
      final term = raw.trim();
      if (term.isEmpty || term.length > 120 || !seen.add(term.toLowerCase())) {
        continue;
      }
      entries.add(term);
      if (entries.length == searchHistoryLimit) break;
    }
    return entries;
  }

  static Set<String> _paths(Object? value, {int? limit}) {
    final result = <String>{};
    if (value is List<dynamic>) {
      for (final entry in value) {
        if (entry is String && entry.isNotEmpty) result.add(entry);
        if (result.length == limit) break;
      }
    }
    return result;
  }

  Map<String, Object> toJson() => {
    'version': 1,
    'favorites': favorites.toList(),
    'playlists': [
      for (final list in playlists)
        {'id': list.id, 'name': list.name, 'paths': list.paths},
    ],
    'history': history,
    if (searchHistory.isNotEmpty) 'searchHistory': searchHistory,
    'historyEnabled': historyEnabled,
    'lookupLocalCovers': lookupLocalCovers,
    if (displayOrders.isNotEmpty) 'displayOrders': displayOrders,
  };
}

final class CollectionFile {
  CollectionFile(Directory? root)
    : _path = root == null ? null : p.join(root.path, 'collections.json');

  static const _maxBytes = 32 * 1024 * 1024;
  final String? _path;

  Future<CollectionData> read() async {
    final path = _path;
    if (path == null) return const CollectionData();
    return Isolate.run(() => _read(path));
  }

  static Future<CollectionData> _read(String path) async {
    try {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return const CollectionData();
      }
      final handle = await File(path).open();
      try {
        final length = await handle.length();
        if (length > _maxBytes) return const CollectionData();
        final bytes = await handle.read(length);
        return CollectionData.fromJson(jsonDecode(utf8.decode(bytes)));
      } finally {
        await handle.close();
      }
    } on PathNotFoundException {
      return const CollectionData();
    } on FormatException {
      return const CollectionData();
    }
  }

  Future<void> write(CollectionData data) async {
    final path = _path;
    if (path == null) return;
    await Isolate.run(() => _write(path, data));
  }

  static Future<void> _write(String path, CollectionData data) async {
    final bytes = utf8.encode(jsonEncode(data.toJson()));
    if (bytes.length > _maxBytes) {
      throw FileSystemException('歌单与收藏数据过大', path);
    }

    final file = File(path);
    await file.parent.create(recursive: true);
    final temporary = await file.parent.createTemp('.collections-');
    try {
      final staged = File(p.join(temporary.path, 'data'));
      await staged.writeAsBytes(bytes, flush: true);
      await staged.rename(path);
    } finally {
      try {
        await temporary.delete(recursive: true);
      } on FileSystemException {
        // Cleanup cannot change the result of the atomic replacement.
      }
    }
  }
}
