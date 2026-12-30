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

// Keep original row numbers until both file access and account checks finish.
// Duplicate tracks are distinct occurrences, including in the play-next list.
typedef _StoredPlayback = ({
  List<LibraryTrack?> local,
  Map<int, Object?> cloud,
  Set<String> sources,
  _PlaybackCursor cursor,
  String? generation,
});

class _PlaybackStore {
  _PlaybackStore(Directory root)
    : file = File(p.join(root.path, 'playback.json')),
      cursorFile = File(p.join(root.path, 'playback-cursor.json'));

  final File file;
  final File cursorFile;
  static final _generationPattern = RegExp(r'^[0-9a-f]{32}$');
  ({List<LibraryTrack> tracks, String generation, List<int>? originalIndices})?
  _saved;
  ({_PlaybackSnapshot snapshot, bool full})? _pending;
  Future<void>? _writing;

  Future<_StoredPlayback?> read() async {
    try {
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic> ||
          !(data['version'] == 1 || data['version'] == 2)) {
        return null;
      }
      final rows = data['tracks'] as List<dynamic>;
      final baseNext = data['next'] as List<dynamic>? ?? const [];
      final value = data['generation'];
      final generation = value is String && _generationPattern.hasMatch(value)
          ? value
          : null;
      final state = generation == null
          ? data
          : await _readCursor(generation, rows.length, baseNext) ?? data;
      final local = List<LibraryTrack?>.filled(rows.length, null);
      final cloud = <int, Object?>{};
      final sources = <String>{};
      // Limit simultaneous stat calls for a large queue.
      const batchSize = 128;
      for (var start = 0; start < rows.length; start += batchSize) {
        final end = min(start + batchSize, rows.length);
        final batch = <Future<void>>[];
        for (var i = start; i < end; i++) {
          final row = rows[i];
          if (data['version'] == 2 && row is Map && row.containsKey('cloud')) {
            cloud[i] = row['cloud'];
            if (row['cloud'] case {'platform': String name}) sources.add(name);
          } else {
            batch.add(
              _restoreTrack(row).then((track) {
                local[i] = track;
              }),
            );
          }
        }
        await Future.wait(batch);
      }
      return (
        local: local,
        cloud: cloud,
        sources: sources,
        generation: generation,
        cursor: (
          index: state['index'] as int? ?? 0,
          next: (state['next'] as List<dynamic>? ?? const [])
              .whereType<int>()
              .toList(),
          mode:
              PlayMode.values.asNameMap()[state['mode']] ?? PlayMode.sequential,
          volume: (state['volume'] as num? ?? 100).toDouble().clamp(0.0, 100.0),
          duration: Duration(
            milliseconds: max(0, state['durationMs'] as int? ?? 0),
          ),
          position: Duration(
            milliseconds: max(0, state['positionMs'] as int? ?? 0),
          ),
        ),
      );
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  ({List<LibraryTrack> tracks, _PlaybackCursor cursor, bool selectionFound})
  resolve(
    _StoredPlayback saved,
    TransientTrack? Function(Object?)? resolveCloud,
  ) {
    final tracks = <LibraryTrack>[];
    final indices = <int, int>{};
    final cursor = saved.cursor;
    int? selected;
    for (var i = 0; i < saved.local.length; i++) {
      final track =
          saved.local[i] ??
          (saved.cloud.containsKey(i)
              ? resolveCloud?.call(saved.cloud[i])
              : null);
      if (track == null) continue;
      if (i >= cursor.index) selected ??= tracks.length;
      indices[i] = tracks.length;
      tracks.add(track);
    }
    final restored = List<LibraryTrack>.unmodifiable(tracks);
    final generation = saved.generation;
    if (generation != null) {
      // A volume or progress update must not permanently remove songs on
      // an offline drive or a temporarily unavailable music service.
      _saved = (
        tracks: restored,
        generation: generation,
        originalIndices: tracks.length == saved.local.length
            ? null
            : indices.keys.toList(),
      );
    }
    final present = indices.containsKey(cursor.index);
    return (
      tracks: restored,
      cursor: (
        index: selected ?? max(0, tracks.length - 1),
        next: [for (final n in cursor.next) ?indices[n]],
        mode: cursor.mode,
        volume: cursor.volume,
        duration: present ? cursor.duration : Duration.zero,
        position: present ? cursor.position : Duration.zero,
      ),
      selectionFound: present,
    );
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
      discNumber: _tagNumber(row['discNumber']),
      trackNumber: _tagNumber(row['trackNumber']),
    );
  }

  static int? _tagNumber(Object? value) =>
      value is int && value > 0 && value <= 0xffffffff ? value : null;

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
          if (saved == null ||
              !identical(snapshot.tracks, saved.tracks) ||
              (full && saved.originalIndices == null)) {
            final random = Random.secure();
            final generation = [
              for (var i = 0; i < 16; i++)
                random.nextInt(256).toRadixString(16).padLeft(2, '0'),
            ].join();
            await _writePlaybackSnapshot(file.path, generation, snapshot);
            _saved = (
              tracks: snapshot.tracks,
              generation: generation,
              originalIndices: null,
            );
            // A leftover cursor is already invalid after the full commit.
            try {
              await cursorFile.delete();
            } on FileSystemException {
              // It may have been absent before this commit.
            }
          } else {
            await _replacePlaybackFile(
              cursorFile.path,
              jsonEncode(
                _cursorJson(
                  saved.generation,
                  snapshot.cursor,
                  saved.originalIndices,
                ),
              ),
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

Map<String, Object> _cursorJson(
  String generation,
  _PlaybackCursor data, [
  List<int>? original,
]) => {
  'version': 1,
  'generation': generation,
  'index': original?[data.index] ?? data.index,
  'next': original == null
      ? data.next
      : [for (final i in data.next) original[i]],
  'mode': data.mode.name,
  'volume': data.volume,
  'durationMs': data.duration.inMilliseconds,
  'positionMs': data.position.inMilliseconds,
};

Future<void> _writePlaybackSnapshot(
  String path,
  String generation,
  _PlaybackSnapshot snapshot,
) {
  // No transient track may cross the isolate boundary. Its resolver closes
  // over the live player, login session and private download location.
  final rows = <Object>[];
  var mixed = false;
  for (final track in snapshot.tracks) {
    if (track is TransientTrack) {
      mixed = true;
      final row = track.musicRow;
      final account = track.historyAccount;
      // A gap preserves the cursor even if an item has no stable identity.
      rows.add({
        'cloud': row == null || account == null
            ? null
            : cloudTrackReference(row, account, track.durationMs),
      });
    } else {
      rows.add(track);
    }
  }
  return _writeRows(path, generation, snapshot.cursor, rows, mixed);
}

Future<void> _writeRows(
  String path,
  String generation,
  _PlaybackCursor cursor,
  List<Object> rows,
  bool mixed,
) => Isolate.run(
  () => _replacePlaybackFile(
    path,
    jsonEncode({
      ..._cursorJson(generation, cursor),
      if (mixed) 'version': 2,
      'tracks': [
        for (final track in rows)
          if (track is LibraryTrack)
            {
              'path': track.path,
              'title': track.title,
              'artist': track.artist,
              'album': track.album,
              'durationMs': track.durationMs,
              if (track.discNumber != null) 'discNumber': track.discNumber,
              if (track.trackNumber != null) 'trackNumber': track.trackNumber,
            }
          else
            track,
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
