import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'local_taste.dart';
import 'sense/evidence.dart' show individualArtist;
import 'sense/recommend.dart'
    show senseArtistKeys, senseMetadataTags, senseWork;

typedef AudioMatch = ({
  LibraryTrack track,
  double distance,
  int? bpm,
  bool dynamics,
  AudioBias? bias,
});

// Comparisons only make sense for a valid spectral distribution. A bad
// cache entry must trigger a per-file rescan, not break an entire library.
bool validAudioFeatures(List<double>? v) {
  if (v == null || v.length != 13 || !v.every((x) => x.isFinite && x >= 0)) {
    return false;
  }
  final total = v.take(10).fold(0.0, (s, n) => s + n);
  return (total - 1).abs() < .001 &&
      v[10] <= 1 &&
      v[12] <= 1 &&
      (v[11] >= 55 && v[11] <= 205 || v[11] == 0 && v[12] == 0);
}

List<double>? _readFeatures(Object? value) {
  if (value is! String || value.length > 1024) return null;
  try {
    final list = jsonDecode(value);
    if (list is! List || list.length != 13 || !list.every((x) => x is num)) {
      return null;
    }
    final vector = list
        .cast<num>()
        .map((x) => x.toDouble())
        .toList(growable: false);
    return validAudioFeatures(vector) ? vector : null;
  } on FormatException {
    return null;
  }
}

double? audioTempo(List<double>? v) =>
    v != null && v.length == 13 && v[12] >= .18 && v[11] >= 55 && v[11] <= 205
    ? v[11]
    : null;

// Only compare sound within the plausible neighborhood of the seed.
// A favorite should never turn unrelated audio into a "similar" song.
const localSimilarityLimit = .44;

(double, bool, bool) audioDistance(List<double> a, List<double> b) {
  // Hellinger distance compares power distributions independently of gain.
  var sum = 0.0;
  for (var i = 0; i < 10; i++) {
    final delta = sqrt(a[i]) - sqrt(b[i]);
    sum += delta * delta;
  }
  final dynamics = (a[10] - b[10]).abs();
  final beat = audioTempo(a) != null && audioTempo(b) != null;
  // log ratio is symmetric. Swapping seed and candidate must not change
  // the measured distance. Downweight the beat term near its noise floor.
  final tempo = beat ? min(1.0, log(a[11] / b[11]).abs() * 3) : 0.0;
  final beatWeight = beat
      ? .20 * ((min(a[12], b[12]) - .12) / .28).clamp(0.0, 1.0)
      : 0.0;
  final distance =
      (.65 * sqrt(sum / 2) + .15 * dynamics + beatWeight * tempo) /
      (.8 + beatWeight);
  return (distance, beat && tempo < .2, dynamics < .1);
}

List<AudioMatch> similarAudio(
  LibraryTrack seed,
  Iterable<LibraryTrack> tracks,
  Map<String, List<double>> vectors, {
  LocalTaste? taste,
  VoidCallback? onExcluded,
}) {
  final a = vectors[seed.path];
  if (a == null || !validAudioFeatures(a)) return [];
  // Keep the best recording of at most 20 works instead of sorting the
  // whole library for every index update.
  final ranked = <({String key, AudioMatch match})>[];
  final seedWork = senseWork(seed.title);
  double score(AudioMatch m) =>
      .60 * (1 - m.distance / localSimilarityLimit) + (m.bias?.bonus ?? 0);
  int compare(AudioMatch a, AudioMatch b) {
    if ((a.bias?.demoted == true) != (b.bias?.demoted == true)) {
      return a.bias?.demoted == true ? 1 : -1;
    }
    final order = score(b).compareTo(score(a));
    return order != 0 ? order : a.track.path.compareTo(b.track.path);
  }

  final personalized = taste?.active ?? false;
  for (final track in tracks) {
    final b = vectors[track.path];
    if (track.path == seed.path || b == null || !validAudioFeatures(b)) {
      continue;
    }
    final (distance, closeTempo, similarDynamics) = audioDistance(a, b);
    if (distance > localSimilarityLimit) continue;
    final bias = personalized
        ? taste!.evaluate(track, tempo: audioTempo(b), dynamics: b[10])
        : null;
    if (personalized && bias == null) {
      onExcluded?.call();
      continue;
    }
    final candidate = (
      track: track,
      distance: distance,
      bias: bias,
      bpm: closeTempo ? b[11].round() : null,
      dynamics: similarDynamics,
    );
    if (ranked.length == 20 && compare(candidate, ranked.last.match) >= 0) {
      continue;
    }
    final key = senseWork(track.title);
    if (key.isNotEmpty) {
      if (key == seedWork) continue;
      final previous = ranked.indexWhere((r) => r.key == key);
      if (previous >= 0) {
        if (compare(candidate, ranked[previous].match) >= 0) continue;
        ranked.removeAt(previous);
      }
    }
    final at = ranked.indexWhere((r) => compare(candidate, r.match) < 0);
    ranked.insert(at < 0 ? ranked.length : at, (key: key, match: candidate));
    if (ranked.length > 20) ranked.removeLast();
  }
  return [for (final item in ranked) item.match];
}

typedef RelatedTrack = ({
  LibraryTrack track,
  bool sameArtist,
  String tag,
  AudioBias? bias,
});

/// Metadata is an explicitly labelled alternative while a scan is pending
/// or when no nearby recording exists. Never advertise it as an audio match.
List<RelatedTrack> relatedByCredit(
  LibraryTrack seed,
  Iterable<LibraryTrack> tracks, {
  LocalTaste? taste,
}) {
  final artists = senseArtistKeys(seed.artist).where(individualArtist).toSet();
  List<String> tags(LibraryTrack t) =>
      taste?.tagsOf(t) ?? senseMetadataTags(t.title, t.album);
  // A language, a format or "live" alone is too broad a connection.
  const broad = {'国语', '英语', '粤语', '韩语', '日语', '法语', '西班牙语', '现场', 'Live'};
  final styles = tags(seed).toSet()..removeAll(broad);
  if (artists.isEmpty && styles.isEmpty) return const [];
  final items = <RelatedTrack>[];
  for (final s in tracks) {
    if (s.path == seed.path) continue;
    final same =
        artists.isNotEmpty && senseArtistKeys(s.artist).any(artists.contains);
    final tag = styles.isEmpty
        ? null
        : tags(s).where(styles.contains).firstOrNull;
    if (!same && tag == null) continue;
    final bias = taste?.evaluate(s);
    if (taste != null && bias == null) continue;
    items.add((track: s, sameArtist: same, tag: tag ?? '', bias: bias));
  }
  double score(RelatedTrack item) =>
      (item.sameArtist ? .55 : 0) +
      (item.tag.isNotEmpty ? .35 : 0) +
      (item.bias?.bonus ?? 0);
  items.sort((a, b) {
    if ((a.bias?.demoted == true) != (b.bias?.demoted == true)) {
      return a.bias?.demoted == true ? 1 : -1;
    }
    final order = score(b).compareTo(score(a));
    return order == 0 ? a.track.path.compareTo(b.track.path) : order;
  });
  final seen = {senseWork(seed.title)};
  return items
      .where((r) => r.track.title.isEmpty || seen.add(senseWork(r.track.title)))
      .take(20)
      .toList();
}

/// Owned by the player. Both desktop hosts use the same SQLite format,
/// while macOS retains its accelerated decoder for formats it can read.
class LocalFeatureStore {
  LocalFeatureStore(Directory root)
    : _path = p.join(root.path, 'local_audio.sqlite');
  final String _path;
  static const _channel = MethodChannel(
    'com.xinglanzhenke.xlmusic/local-audio',
  );

  Future<List<AudioFeatureRow>> read() => readAudioCache(dbPath: _path);

  Future<void> update(List<String> remove, List<AudioFeatureRow> rows) =>
      updateAudioCache(dbPath: _path, remove: remove, rows: rows);

  Future<List<double>?> analyze(String path) async {
    if (Platform.isMacOS) {
      try {
        final result = await _channel.invokeListMethod<double>('analyze', path);
        if (validAudioFeatures(result)) return result;
      } on PlatformException {
        // The portable decoder also supports files AVFoundation cannot open.
      } on MissingPluginException {
        // A command-line test or an older host can still use the bundled core.
      }
    }
    return analyzeLocalAudio(path: path);
  }
}

class LocalAudioIndex extends ChangeNotifier {
  LocalAudioIndex(this.root) : _store = LocalFeatureStore(root);
  @visibleForTesting
  LocalAudioIndex.withDatabase(this.root, this._store);
  final Directory root;
  final LocalFeatureStore _store;
  final _vectors = <String, List<double>>{};
  List<double>? vector(LibraryTrack track) => _vectors[track.path];
  final _failed = <String>{};
  List<LibraryTrack> tracks = const [];
  int _revision = 0;
  bool _running = false, _closed = false, _dirty = false;
  bool paused = false, error = false;
  String? _priority;
  int get generation => _revision;
  int get ready => _vectors.length;
  int get failed => _failed.length;
  bool get busy => !paused && (_running || _dirty);
  bool get incomplete => ready + failed < tracks.length;
  int get processed => ready + failed;
  bool skipped(String path) => _failed.contains(path);
  LocalTaste Function()? readTaste;
  Listenable? tasteChanges;
  ({List<AudioMatch> songs, int excluded}) matches(
    LibraryTrack seed,
    LocalTaste? taste,
  ) {
    var excluded = 0;
    final songs = similarAudio(
      seed,
      tracks,
      _vectors,
      taste: taste,
      onExcluded: () => excluded++,
    );
    return (songs: songs, excluded: excluded);
  }

  void prioritize(String path) {
    _priority = path;
  }

  void retry() {
    if (_closed || _running || paused) return;
    error = false;
    _dirty = true;
    unawaited(_run());
    notifyListeners();
  }

  void toggle() {
    paused = !paused;
    if (paused) {
      notifyListeners();
    } else {
      // Show already verified results while the rest of the scan resumes.
      _dirty = true;
      if (!_running && !_closed) unawaited(_run());
      notifyListeners();
    }
  }

  void sync(List<LibraryTrack> items) {
    if (_closed) return;
    tracks = items;
    _revision++;
    _dirty = true;
    error = false;
    _vectors.clear();
    _failed.clear();
    if (!_running && !paused) unawaited(_run());
    notifyListeners();
  }

  Future<void> _run() async {
    _running = true;
    try {
      while (_dirty && !_closed && !paused) {
        _dirty = false;
        final revision = _revision;
        final paths = {for (final t in tracks) t.path};
        final rows = {for (final r in await _store.read()) r.path: r};
        if (_closed || revision != _revision) continue;
        final removed = rows.keys.where((p) => !paths.contains(p)).toList();
        if (removed.isNotEmpty) await _store.update(removed, const []);
        final uncached = <String, String>{};
        final timer = Stopwatch()..start();
        // Bound filesystem concurrency and return control between batches.
        // Never publish an older directory snapshot after a rescan or pause.
        final pending = paths.toList(growable: false);
        const batchSize = 16;
        bool current() => !_closed && revision == _revision && !paused;
        for (var i = 0; i < pending.length && current(); i += batchSize) {
          final slice = pending.getRange(i, min(i + batchSize, pending.length));
          final stats = await Future.wait(slice.map(FileStat.stat));
          if (!current()) break;
          for (final (offset, stat) in stats.indexed) {
            final path = pending[i + offset];
            if (stat.type != FileSystemEntityType.file) {
              _vectors.remove(path);
              _failed.add(path);
              continue;
            }
            final stamp =
                '2:${stat.modified.microsecondsSinceEpoch}:${stat.size}';
            final row = rows.remove(path);
            final cached = row != null && row.stamp == stamp
                ? _readFeatures(row.data)
                : null;
            if (cached != null) {
              _vectors[path] = cached;
              _failed.remove(path);
            } else {
              _vectors.remove(path);
              _failed.remove(path);
              uncached[path] = stamp;
            }
          }
          if (timer.elapsedMilliseconds > 250) {
            notifyListeners();
            timer.reset();
          }
        }
        if (!current()) continue;
        notifyListeners();
        // Still decode one track at a time on the native utility queue.
        final order = uncached.keys.toList(growable: false);
        var next = 0;
        while (uncached.isNotEmpty && current()) {
          final path = uncached.containsKey(_priority)
              ? _priority!
              : order[next++];
          final stamp = uncached.remove(path);
          if (stamp == null) continue; // Already processed out of order.
          List<double>? vector;
          try {
            vector = await _store.analyze(path);
          } on PlatformException {
            vector = null;
          }
          if (_closed || revision != _revision) break;
          if (vector == null || !validAudioFeatures(vector)) {
            _failed.add(path);
          } else {
            await _store.update(const [], [
              AudioFeatureRow(
                path: path,
                stamp: stamp,
                data: jsonEncode(vector),
              ),
            ]);
            if (_closed || revision != _revision) break;
            _vectors[path] = vector;
            _failed.remove(path);
          }
          if (timer.elapsedMilliseconds > 250 || path == _priority) {
            notifyListeners();
            timer.reset();
          }
        }
      }
    } catch (e) {
      error = true;
      _dirty = false;
      debugPrint('Local audio index failed: ${e.runtimeType}');
    } finally {
      _running = false;
      if (!_closed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
