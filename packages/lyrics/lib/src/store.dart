import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'api.dart';

final class StoredLyrics {
  const StoredLyrics({
    required this.candidate,
    required this.payload,
    required this.manual,
    this.checkedSources = const {},
    this.scoreRanked = false,
    this.matchRevision = 0,
    this.preferredSource,
  });

  final LyricCandidate candidate;
  final LyricPayload payload;
  final bool manual;

  /// Sources checked when this automatic match was selected.
  final Set<LyricSource> checkedSources;
  final bool scoreRanked;
  final int matchRevision;
  final LyricSource? preferredSource;

  // Only persist an allowlist of public metadata. In particular, a provider's
  // temporary lookup key and embedded search payload must not survive a save.
  Map<String, Object> _encode() => {
    'schema': 2,
    'source': candidate.source.name,
    'id': candidate.id,
    'title': candidate.title,
    'artist': candidate.artist,
    'album': candidate.album,
    'durationMs': candidate.durationMs,
    'text': payload.text,
    'translation': payload.translation,
    if (payload.translations.isNotEmpty) 'translations': payload.translations,
    if (payload.romanization.isNotEmpty) 'romanization': payload.romanization,
    'instrumental': payload.instrumental,
    'manual': manual,
    if (scoreRanked) 'scoreRanked': true,
    if (matchRevision > 0) 'matchRevision': matchRevision,
    if (preferredSource != null) 'preferredSource': preferredSource!.name,
    'checked': [for (final source in checkedSources) source.name],
    if (payload.wordTimings.isNotEmpty)
      'words': [
        for (final row in payload.wordTimings.entries)
          [
            row.key,
            for (final w in row.value) [w.startMs, w.endMs, w.text],
          ],
      ],
  };

  static final _id = RegExp(r'^[A-Za-z0-9_.-]{1,128}$');
  static final _sources = LyricSource.values.asNameMap();

  static Map<int, List<LyricWord>> _readWords(Object? value) {
    if (value is! List || value.length > 4096) return const {};
    final result = <int, List<LyricWord>>{};
    var remaining = 32768;
    for (final row in value) {
      if (row is! List ||
          row.isEmpty ||
          row.first is! int ||
          row.length > 513) {
        continue;
      }
      final words = <LyricWord>[];
      for (final w in row.skip(1)) {
        if (--remaining < 0) return const {};
        if (w case [int start, int end, String text]) {
          words.add(LyricWord(text: text, startMs: start, endMs: end));
        } else {
          words.clear();
          break;
        }
      }
      if (words.isNotEmpty) result[row.first as int] = words;
    }
    return result;
  }

  static StoredLyrics? _decode(Object? record) {
    if (record case {
      'schema': 1 || 2,
      'source': String name,
      'id': String id,
      'title': String title,
      'artist': String artist,
      'album': String album,
      'durationMs': int duration,
      'text': String text,
      'translation': String translation,
      'instrumental': bool instrumental,
      'manual': bool manual,
    }) {
      final source = _sources[name];
      if (source == null ||
          !_id.hasMatch(id) ||
          title.trim().isEmpty ||
          duration < 0 ||
          duration >= Duration.millisecondsPerDay ||
          (!instrumental && text.trim().isEmpty)) {
        return null;
      }
      return StoredLyrics(
        candidate: LyricCandidate(
          source: source,
          id: id,
          title: title,
          artist: artist,
          album: album,
          durationMs: duration,
        ),
        payload: LyricPayload(
          text: text,
          translation: translation,
          translations: {
            if (record['translations'] case final Map values)
              for (final entry in values.entries.take(16))
                if (entry case MapEntry(
                  key: final String tag,
                  value: final String lrc,
                ))
                  if (tag.length <= 32) tag: lrc,
          },
          romanization: switch (record['romanization']) {
            String lrc => lrc,
            _ => '',
          },
          instrumental: instrumental,
          wordTimings: _readWords(record['words']),
        ),
        manual: manual,
        scoreRanked: record['scoreRanked'] == true,
        matchRevision: switch (record['matchRevision']) {
          int n => n,
          _ => 0,
        },
        preferredSource: _sources[record['preferredSource']],
        checkedSources: {
          if (record['schema'] == 2 && record['checked'] is List)
            for (final name in (record['checked'] as List).whereType<String>())
              ?_sources[name],
        },
      );
    }
    return null;
  }
}

enum LyricCachePart { matches, translation, romanization }

typedef LyricCacheUsage = ({int entries, int bytes});

typedef _Grant = ({List<String> hosts, bool enabled});

/// One store is shared by the player and settings. A null root keeps the same
/// validation, permissions and eviction semantics without touching disk.
final class LyricStore {
  LyricStore(Directory? root)
    : _root = root == null ? null : Directory(p.join(root.path, 'lyrics'));

  static const maxEntries = 1024;
  static const maxEntryBytes = 1024 * 1024;
  static const maxCacheBytes = 32 * 1024 * 1024;
  static const _permissions = ['lyrics.search', 'lyrics.read'];
  static const _manifestLimit = 16 * 1024;
  static final _cacheName = RegExp(r'^[0-9a-f]{64}\.json$');

  final Directory? _root;
  final _memory = <String, List<int>>{};
  final _grants = <LyricSource, _Grant>{};
  // Oldest writes first. Only read the index on a write or uninstall, never
  // scan the library during startup or a single-song lookup.
  Map<String, int>? _sizes;
  Future<void> _tail = Future.value();

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  bool installed(LyricSource source) => _grants.containsKey(source);
  bool enabled(LyricSource source) => _grants[source]?.enabled ?? false;

  static String _manifest(LyricSource source) =>
      p.join('plugins', '${source.name}.json');

  static String _cache(String key) {
    if (key.isEmpty) throw ArgumentError('歌词缓存键不能为空');
    return p.join('cache', '${sha256.convert(utf8.encode(key))}.json');
  }

  static bool _sameList(Object? actual, List<String> expected) =>
      actual is List &&
      actual.length == expected.length &&
      expected.every(actual.contains);

  Future<void> load(Iterable<LyricProvider> catalog) => _serial(() async {
    _grants.clear();
    _sizes = null;
    for (final provider in catalog) {
      final source = provider.source;
      final hosts = provider.hosts.toList()..sort();
      final manifest = await _read(_manifest(source), _manifestLimit);
      if (manifest is Map &&
          manifest.length == 5 &&
          manifest['schema'] is int &&
          manifest['schema'] == 1 &&
          manifest['source'] == source.name &&
          manifest['enabled'] is bool &&
          _sameList(manifest['permissions'], _permissions) &&
          _sameList(manifest['hosts'], hosts)) {
        _grants[source] = (hosts: hosts, enabled: manifest['enabled'] as bool);
      }
    }
  });

  Future<void> _approve(LyricSource source, _Grant grant) async {
    final bytes = utf8.encode(
      jsonEncode({
        'schema': 1,
        'source': source.name,
        'permissions': _permissions,
        'hosts': grant.hosts,
        'enabled': grant.enabled,
      }),
    );
    if (bytes.length > _manifestLimit) throw const FormatException('歌词源清单过大');
    await _write(_manifest(source), bytes);
    _grants[source] = grant;
  }

  Future<Object?> readDisplayPreferences() =>
      _serial(() => _read('display.json', 4096));

  Future<void> writeDisplayPreferences(Map<String, Object> preferences) =>
      _serial(
        () => _write('display.json', utf8.encode(jsonEncode(preferences))),
      );

  Future<void> install(LyricProvider provider) {
    final source = provider.source;
    final hosts = provider.hosts.toList()..sort();
    return _serial(() => _approve(source, (hosts: hosts, enabled: true)));
  }

  Future<void> setEnabled(LyricSource source, bool enabled) =>
      _serial(() async {
        final grant = _grants[source];
        if (grant == null) throw StateError('请先安装歌词源');
        await _approve(source, (hosts: grant.hosts, enabled: enabled));
      });

  Future<void> uninstall(LyricSource source) => _serial(() async {
    await _delete(_manifest(source));
    _grants.remove(source);
    final sizes = await _index();
    for (final path in sizes.keys.toList()) {
      final entry = await _entry(path);
      if (entry?.candidate.source == source) {
        await _delete(path);
      }
    }
  });

  Future<StoredLyrics?> _entry(String path) async =>
      StoredLyrics._decode(await _read(path, maxEntryBytes));

  Future<StoredLyrics?> read(String key) => _serial(() async {
    final value = await _entry(_cache(key));
    return value != null && enabled(value.candidate.source) ? value : null;
  });

  Future<void> save(String key, StoredLyrics value) => _serial(() async {
    final path = _cache(key);
    if (!enabled(value.candidate.source)) return;
    // Read the unfiltered entry. Disabling a plugin hides its pinned lyrics
    // without implicitly releasing the user's selection to automatic matches.
    if (!value.manual && (await _entry(path))?.manual == true) return;
    final record = value._encode();
    final bytes = utf8.encode(jsonEncode(record));
    if (bytes.length > maxEntryBytes || StoredLyrics._decode(record) == null) {
      throw const FormatException('歌词缓存无效或超过 1 MiB');
    }
    final sizes = await _index();
    var projected =
        sizes.values.fold(bytes.length, (sum, n) => sum + n) -
        (sizes[path] ?? 0);
    var count = sizes.length + (sizes.containsKey(path) ? 0 : 1);
    final victims = <String>[];
    for (final old in sizes.keys) {
      if (count <= maxEntries && projected <= maxCacheBytes) break;
      if (old == path || (await _entry(old))?.manual == true) continue;
      victims.add(old);
      projected -= sizes[old]!;
      count--;
    }
    if (count > maxEntries || projected > maxCacheBytes) {
      if (value.manual) throw StateError('手动匹配已占满歌词缓存');
      return;
    }
    for (final old in victims) {
      await _delete(old);
    }
    await _write(path, bytes);
    sizes.remove(path);
    sizes[path] = bytes.length;
  });

  Future<Map<LyricCachePart, LyricCacheUsage>> cacheUsage() => _serial(
    () async {
      final sizes = await _index();
      var translated = 0,
          romanized = 0,
          translationBytes = 0,
          romanizationBytes = 0;
      for (final path in sizes.keys) {
        final payload = (await _entry(path))?.payload;
        if (payload == null) continue;
        if (payload.translation.isNotEmpty || payload.translations.isNotEmpty) {
          translated++;
          translationBytes += utf8.encode(payload.translation).length;
          if (payload.translations.isNotEmpty) {
            translationBytes += utf8
                .encode(jsonEncode(payload.translations))
                .length;
          }
        }
        if (payload.romanization.isNotEmpty) {
          romanized++;
          romanizationBytes += utf8.encode(payload.romanization).length;
        }
      }
      return {
        LyricCachePart.matches: (
          entries: sizes.length,
          bytes: sizes.values.fold(0, (sum, bytes) => sum + bytes),
        ),
        LyricCachePart.translation: (
          entries: translated,
          bytes: translationBytes,
        ),
        LyricCachePart.romanization: (
          entries: romanized,
          bytes: romanizationBytes,
        ),
      };
    },
  );

  Future<void> clearCache(Set<LyricCachePart> parts) => _serial(() async {
    final sizes = await _index();
    for (final path in sizes.keys.toList()) {
      if (parts.contains(LyricCachePart.matches)) {
        await _delete(path);
        continue;
      }
      final entry = await _entry(path);
      if (entry == null) continue;
      final payload = entry.payload;
      final clearTranslation =
          parts.contains(LyricCachePart.translation) &&
          (payload.translation.isNotEmpty || payload.translations.isNotEmpty);
      final clearRomanization =
          parts.contains(LyricCachePart.romanization) &&
          payload.romanization.isNotEmpty;
      if (!clearTranslation && !clearRomanization) continue;
      final record = entry._encode();
      if (clearTranslation) {
        record['translation'] = '';
        record.remove('translations');
      }
      if (clearRomanization) {
        record.remove('romanization');
      }
      final bytes = utf8.encode(jsonEncode(record));
      await _write(path, bytes);
      sizes[path] = bytes.length;
    }
  });

  Future<void> forget(String key) => _serial(() => _delete(_cache(key)));

  Future<Map<String, int>> _index() async {
    if (_sizes != null) return _sizes!;
    final root = _root;
    if (root == null) {
      return _sizes = {
        for (final file in _memory.entries)
          if (p.dirname(file.key) == 'cache') file.key: file.value.length,
      };
    }
    final dir = Directory(p.join(root.path, 'cache'));
    await _checkDirectory(dir);
    final files = <({String path, FileStat stat})>[];
    if (await dir.exists()) {
      await for (final file in dir.list(followLinks: false)) {
        final name = p.basename(file.path);
        if (file is! File || !_cacheName.hasMatch(name)) continue;
        files.add((path: p.join('cache', name), stat: await file.stat()));
      }
    }
    files.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
    return _sizes = {for (final file in files) file.path: file.stat.size};
  }

  // Neither a plugin manifest nor cache cleanup may follow a substituted
  // directory outside the application's lyrics directory.
  Future<void> _checkDirectory(Directory dir) async {
    for (final entry in [_root!, dir]) {
      final type = await FileSystemEntity.type(entry.path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.directory) {
        throw const FileSystemException('歌词数据目录无效');
      }
    }
  }

  Future<Object?> _read(String path, int limit) async {
    final root = _root;
    try {
      if (root == null) {
        final bytes = _memory[path];
        return bytes == null ? null : jsonDecode(utf8.decode(bytes));
      }
      final file = File(p.join(root.path, path));
      await _checkDirectory(file.parent);
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in file.openRead(0, limit + 1)) {
        data.add(chunk);
      }
      if (data.length > limit) return null;
      return jsonDecode(utf8.decode(data.takeBytes()));
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _write(String path, List<int> bytes) async {
    final root = _root;
    if (root == null) {
      _memory.remove(path);
      _memory[path] = bytes;
      return;
    }
    final file = File(p.join(root.path, path));
    await _checkDirectory(file.parent);
    await file.parent.create(recursive: true);
    final temporary = await file.parent.createTemp('.write-');
    try {
      final staged = File(p.join(temporary.path, 'data'));
      await staged.writeAsBytes(bytes, flush: true);
      await staged.rename(file.path);
    } finally {
      await temporary.delete(recursive: true);
    }
  }

  Future<void> _delete(String path) async {
    if (_root == null) {
      _memory.remove(path);
    } else {
      final file = File(p.join(_root.path, path));
      await _checkDirectory(file.parent);
      try {
        await file.delete();
      } on PathNotFoundException {
        // A missing file is already forgotten.
      }
    }
    _sizes?.remove(path);
  }
}
