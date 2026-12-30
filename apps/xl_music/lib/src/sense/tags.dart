import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../playback.dart' show TransientTrack;
import 'recommend.dart' show senseLabelGroups, senseScenes, senseTags;
import 'storage.dart';

final _allowed = {...senseTags, ...senseScenes};
const _limit = 24 * 1024 * 1024;
const _maxTracks = 50000;
final _digest = RegExp(r'^[a-f0-9]{64}$');

// Use the recording's metadata, not its filename. Fall back to the local
// path as part of the digest for anonymous files that share an empty title.
final _tagKeys = Expando<String>();
String _key(LibraryTrack track) => _tagKeys[track] ??= sha256
    .convert(
      utf8.encode(
        jsonEncode([
          track.title.trim(),
          track.artist.trim(),
          track.album.trim(),
          track.durationMs,
          if (track.title.trim().isEmpty) track.path,
        ]),
      ),
    )
    .toString();

typedef _Entry = ({
  List<String> manual,
  Map<String, String> classified,
  Set<String> corrections,
});

const _empty = (
  manual: <String>[],
  classified: <String, String>{},
  corrections: <String>{},
);

/// Accepted local labels stay separate from the classifier's session cache.
/// Nothing is saved when previewing a classification or querying a model.
final class SenseTags extends ChangeNotifier {
  SenseTags(Directory? root)
    : _path = root == null ? null : p.join(root.path, 'sense-tags.json');

  final String? _path;
  Future<void>? _loading;
  Future<void> _pending = Future.value();
  Future<void> flush() => _pending;
  bool _disposed = false;
  Map<String, _Entry> _entries = const {};

  int get count => _entries.length;
  Map<String, String> labelOrigins(LibraryTrack track) {
    if (_entries.isEmpty || track is TransientTrack) return const {};
    final data = _entries[_key(track)];
    if (data == null) return const {};
    return {
      for (final label in data.manual) label: 'manual',
      for (final entry in data.classified.entries)
        entry.value: data.corrections.contains(entry.key)
            ? 'corrected'
            : 'classified',
    };
  }

  List<String> labels(LibraryTrack track) {
    if (_entries.isEmpty || track is TransientTrack) return const [];
    final row = _entries[_key(track)];
    if (row == null) return const [];
    return List.unmodifiable({...row.manual, ...row.classified.values});
  }

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final path = _path;
    if (path == null) return;
    final data = await readSenseFile(path, limit: _limit);
    if (_disposed || data == null || data['version'] != 1) return;
    final rows = data['labels'];
    if (rows is! Map<String, dynamic>) return;
    final entries = <String, _Entry>{};
    for (final item in rows.entries.take(_maxTracks)) {
      if (!_digest.hasMatch(item.key)) continue;
      if (item.value case [List manual, Map classified, List corrected]) {
        final saved = <String, String>{};
        for (final group in senseLabelGroups.entries) {
          final label = classified[group.key];
          if (label is String && group.value.contains(label)) {
            saved[group.key] = label;
          }
        }
        final explicit = manual
            .whereType<String>()
            .where(_allowed.contains)
            .toSet();
        if (explicit.isEmpty && saved.isEmpty) continue;
        entries[item.key] = (
          manual: explicit.toList(),
          classified: saved,
          corrections: saved.keys.where(corrected.contains).toSet(),
        );
      }
    }
    _entries = entries;
    notifyListeners();
  }

  Future<void> setLabels(LibraryTrack track, List<String> labels) {
    final explicit = labels.toSet().toList();
    if (track is TransientTrack || !explicit.every(_allowed.contains)) {
      throw ArgumentError('只支持本地歌曲和已知的音乐标签');
    }
    final id = _key(track);
    return _edit((entries) {
      if (explicit.isEmpty) {
        entries.remove(id);
      } else {
        entries[id] = (
          manual: explicit,
          classified: const {},
          corrections: const {},
        );
      }
    });
  }

  /// Import only the groups selected when the user actually saved playlists.
  /// Explicit tags take priority. Reviewed corrections supersede future guesses.
  Future<void> remember(
    String mode,
    Map<String, List<LibraryTrack>> groups, {
    required Set<LibraryTrack> corrected,
  }) {
    final allowed = senseLabelGroups[mode];
    if (allowed == null) return Future.value();
    return _edit((entries) {
      for (final group in groups.entries) {
        if (!allowed.contains(group.key)) continue;
        for (final track in group.value) {
          if (track is TransientTrack) continue;
          final id = _key(track);
          final prior = entries[id] ?? _empty;
          if (prior.manual.any(allowed.contains)) continue;
          final reviewed = corrected.contains(track);
          if (prior.corrections.contains(mode) && !reviewed) continue;
          entries[id] = (
            manual: prior.manual,
            classified: {...prior.classified, mode: group.key},
            corrections: {...prior.corrections, if (reviewed) mode},
          );
        }
      }
    });
  }

  Future<void> clear() => _edit((entries) => entries.clear());

  Future<void> _edit(void Function(Map<String, _Entry>) change) {
    final pending = _pending.then((_) async {
      await load();
      if (_disposed) return;
      final next = {..._entries};
      change(next);
      if (next.length > _maxTracks) throw StateError('音乐标签数量已达上限');
      final path = _path;
      if (path != null) {
        await writeSenseFile(path, {
          'version': 1,
          'labels': {
            for (final e in next.entries)
              e.key: [
                e.value.manual,
                e.value.classified,
                e.value.corrections.toList(),
              ],
          },
        }, limit: _limit);
      }
      if (_disposed) return;
      _entries = next;
      notifyListeners();
    });
    _pending = pending.catchError((Object _) {});
    return pending;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
