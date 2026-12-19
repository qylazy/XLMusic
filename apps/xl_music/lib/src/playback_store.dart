part of 'playback.dart';

typedef _PlaybackCursor = ({
  int index,
  List<int> next,
  PlayMode mode,
  double volume,
  Duration duration,
  Duration position,
});

typedef _PlaybackSnapshot = ({
  List<LibraryTrack> tracks,
  _PlaybackCursor cursor,
});

class _PlaybackStore {
  _PlaybackStore(Directory root)
    : file = File(p.join(root.path, 'playback.json')),
      cursorFile = File(p.join(root.path, 'playback-cursor.json'));

  final File file;
  final File cursorFile;
  static final _generationPattern = RegExp(r'^[0-9a-f]{32}$');
  ({List<LibraryTrack> tracks, String generation})? _saved;
  ({_PlaybackSnapshot snapshot, bool full})? _pending;
  Future<void>? _writing;

  Future<_PlaybackSnapshot?> read() async {
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic> || data['version'] != 1) return null;
      final rows = data['tracks'] as List<dynamic>;
      final baseNext = data['next'] as List<dynamic>? ?? const [];
      final value = data['generation'];
      final generation = value is String && _generationPattern.hasMatch(value)
          ? value
          : null;
      final state = generation == null
          ? data
          : await _readCursor(generation, rows.length, baseNext) ?? data;
      final tracks = <LibraryTrack>[];
      final indexMap = <int, int>{};
      final oldIndex = (state['index'] as int? ?? 0).clamp(0, rows.length);
      int? selected;
      // Limit simultaneous stat calls for a large queue.
      const batchSize = 128;
      for (var start = 0; start < rows.length; start += batchSize) {
        final end = min(start + batchSize, rows.length);
        final batch = await Future.wait([
          for (var i = start; i < end; i++) _restoreTrack(rows[i]),
        ]);
        for (var i = 0; i < batch.length; i++) {
          final track = batch[i];
          if (track == null) continue;
          final original = start + i;
          if (original >= oldIndex) selected ??= tracks.length;
          indexMap[original] = tracks.length;
          tracks.add(track);
        }
      }
      final savedVolume = state['volume'] as num? ?? 100;
      final restoredSelection = indexMap.containsKey(oldIndex);
      final restoredTracks = List<LibraryTrack>.unmodifiable(tracks);
      final cursor = (
        index: selected ?? max(0, tracks.length - 1),
        next: [
          for (final row in (state['next'] as List<dynamic>? ?? const []))
            if (indexMap[row] case final int mapped) mapped,
        ],
        mode: PlayMode.values.asNameMap()[state['mode']] ?? PlayMode.sequential,
        volume: savedVolume.toDouble().clamp(0.0, 100.0),
        duration: Duration(
          milliseconds: restoredSelection
              ? max(0, state['durationMs'] as int? ?? 0)
              : 0,
        ),
        position: Duration(
          milliseconds: restoredSelection
              ? max(0, state['positionMs'] as int? ?? 0)
              : 0,
        ),
      );
      if (generation != null && tracks.length == rows.length) {
        _saved = (tracks: restoredTracks, generation: generation);
      }
      return (tracks: restoredTracks, cursor: cursor);
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _readCursor(
    String generation,
    int trackCount,
    List<dynamic> baseNext,
  ) async {
    try {
      final reader = await cursorFile.open();
      // Between queue edits, pending inserts can only be consumed.
      final maxBytes =
          512 + baseNext.length * (trackCount.toString().length + 1);
      final List<int> bytes;
      try {
        bytes = await reader.read(maxBytes + 1);
      } finally {
        await reader.close();
      }
      if (bytes.length > maxBytes) return null;
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map<String, dynamic> ||
          data['version'] != 1 ||
          data['generation'] != generation) {
        return null;
      }
      final index = data['index'];
      final next = data['next'];
      final volume = data['volume'];
      final duration = data['durationMs'];
      final position = data['positionMs'];
      if (index is! int ||
          index < 0 ||
          index >= max(1, trackCount) ||
          next is! List<dynamic> ||
          !PlayMode.values.asNameMap().containsKey(data['mode']) ||
          volume is! num ||
          !volume.isFinite ||
          volume < 0 ||
          volume > 100 ||
          duration is! int ||
          duration < 0 ||
          position is! int ||
          position < 0 ||
          (duration > 0 && position > duration) ||
          (trackCount == 0 && (duration != 0 || position != 0))) {
        return null;
      }
      var pending = 0;
      for (final row in next) {
        if (row is! int || row < 0 || row >= trackCount || row == index) {
          return null;
        }
        while (pending < baseNext.length && baseNext[pending] != row) {
          pending++;
        }
        if (pending == baseNext.length) return null;
        pending++;
      }
      return data;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<LibraryTrack?> _restoreTrack(Object? row) async {
    if (row is! Map<String, dynamic>) return null;
    final path = row['path'];
    if (path is! String || !await _localFileExists(path)) return null;
    return LibraryTrack(
      path: path,
      title: row['title'] as String? ?? p.basenameWithoutExtension(path),
      artist: row['artist'] as String? ?? '',
      album: row['album'] as String? ?? '',
      durationMs: max(0, row['durationMs'] as int? ?? 0),
    );
  }

  Future<void> save(_PlaybackSnapshot snapshot, {required bool full}) {
    // Coalesce with the latest state while preserving a pending full save.
    _pending = (snapshot: snapshot, full: full || (_pending?.full ?? false));
    return _writing ??= _writePending();
  }

  Future<void> _writePending() async {
    try {
      while (_pending != null) {
        final (:snapshot, :full) = _pending!;
        _pending = null;
        try {
          final saved = _saved;
          if (full ||
              saved == null ||
              !identical(snapshot.tracks, saved.tracks)) {
            final random = Random.secure();
            final generation = [
              for (var i = 0; i < 16; i++)
                random.nextInt(256).toRadixString(16).padLeft(2, '0'),
            ].join();
            await _writePlaybackSnapshot(file.path, generation, snapshot);
            _saved = (tracks: snapshot.tracks, generation: generation);
            // A leftover cursor is already invalid after the full commit.
            try {
              await cursorFile.delete();
            } on FileSystemException {
              // It may have been absent before this commit.
            }
          } else {
            await _replacePlaybackFile(
              cursorFile.path,
              jsonEncode(_cursorJson(saved.generation, snapshot.cursor)),
            );
          }
        } on FileSystemException catch (error) {
          debugPrint('未能保存播放进度 · ${error.message}');
        }
      }
    } finally {
      _writing = null;
    }
  }
}

Map<String, Object> _cursorJson(String generation, _PlaybackCursor data) => {
  'version': 1,
  'generation': generation,
  'index': data.index,
  'next': data.next,
  'mode': data.mode.name,
  'volume': data.volume,
  'durationMs': data.duration.inMilliseconds,
  'positionMs': data.position.inMilliseconds,
};

Future<void> _writePlaybackSnapshot(
  String path,
  String generation,
  _PlaybackSnapshot snapshot,
) => Isolate.run(
  () => _replacePlaybackFile(
    path,
    jsonEncode({
      ..._cursorJson(generation, snapshot.cursor),
      'tracks': [
        for (final track in snapshot.tracks)
          {
            'path': track.path,
            'title': track.title,
            'artist': track.artist,
            'album': track.album,
            'durationMs': track.durationMs,
          },
      ],
    }),
  ),
);

Future<void> _replacePlaybackFile(String path, String contents) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  final staging = await file.parent.createTemp('.playback-');
  try {
    final temporary = File(p.join(staging.path, 'state.json'));
    await temporary.writeAsString(contents, flush: true);
    await temporary.rename(path);
  } finally {
    try {
      await staging.delete(recursive: true);
    } on FileSystemException catch (error) {
      debugPrint('未能清理播放进度临时文件 · ${error.message}');
    }
  }
}

Future<bool> _localFileExists(String path) async {
  if (!p.isAbsolute(path) || path.contains('\u0000')) return false;
  // mpv must not open devices, pipes or directories as files.
  try {
    if (await FileSystemEntity.type(path) != FileSystemEntityType.file) {
      return false;
    }
    // A sandbox may allow metadata access without granting read access.
    final file = await File(path).open();
    await file.close();
    return true;
  } on FileSystemException {
    return false;
  }
}
