import 'dart:isolate';

import 'accounts.dart';
import 'cloud_library.dart';
import 'unified_music.dart';
import 'version_choice.dart';

final _space = RegExp(r'\s+');
final _beforeEdition = RegExp(r' +(?=[(\[])');
final _credits = RegExp(r'\s*(?:[、，,&＆;；]|\s+/\s+|\s+feat\.?\s+)\s*');
final _unspecific = RegExp(
  r'^(?:unknown(?: artist| title)?|various artists|untitled|track ?\d*|未知(?:歌手|艺人|藝術家|艺术家|歌曲)?|佚名|群星|无标题|音轨\s*\d*|[-?]+)$',
);
final _edition = RegExp(
  r'现场|現場|演唱会|演唱會|演唱会版|巡演|歌会|音樂會|音乐会|不插电|不插電|'
  r'伴奏|纯音|純音|乐器版|原声版|钢琴|翻唱|翻弹|重制|重製|重录|重新录制|混音|串烧|加速|慢速|降调|升调|'
  r'国[语語]|國語|粤[语語]|粵語|英语版|英文版|日语版|日文版|韩语版|中文版|闽南语|'
  r'\b(?:live|concert|tour|session|unplugged|acoustic|instrumental|karaoke|cover|remaster(?:ed)?|remix|'
  r'edit|demo|sped up|slowed|dj|mix|mandarin|cantonese|english version|japanese version|mono|stereo)\b',
);

String _clean(String value) => value
    .trim()
    .toLowerCase()
    .replaceAll('（', '(')
    .replaceAll('）', ')')
    .replaceAll('【', '[')
    .replaceAll('】', ']')
    .replaceAll('’', "'")
    .replaceAll(_space, ' ')
    .replaceAll(_beforeEdition, '');

String _artist(String value) => _clean(value).split(_credits).join('、');

final _metadata = Expando<RecordingInfo>();

// Keep plugin callbacks and playback handles on their owning isolate. A
// worker only receives metadata and returns indices into the original list.
const playlistWorkerThreshold = 600;

final class PlaylistWorkerRows {
  final _sources = <CloudSource, CloudSource>{};
  Map<CloudSource, String?> owners(OwnerOf current) => {
    for (final entry in _sources.entries) entry.value: current(entry.key),
  };

  MusicRow copy(MusicRow row) {
    if (row is LocalMusicRow) return row;
    final remote = row as CloudMusicRow;
    final source = _sources.putIfAbsent(remote.source, () {
      final platform = remote.source.platform;
      return platform is PluginPlatform
          ? (platform: platform.activate(null), web: remote.source.web)
          : remote.source;
    });
    final item = remote.item;
    return CloudMusicRow(
      source,
      AccountItem(
        item.id,
        item.name,
        item.subtitle,
        album: item.album,
        durationMs: item.durationMs,
      ),
    );
  }
}

Future<List<List<int>>> groupLargePlaylist(List<MusicRow> rows) => Isolate.run(
  () => recordingGroups(rows, manualReview: true),
  debugName: 'playlist-groups',
);

/// This key is deliberately stricter than the work-level key for recommendations.
/// Keep the full title and all credits, including language and edition suffixes.
/// A concert album must not merge into a studio album with a bare track title.
final class RecordingInfo {
  RecordingInfo._(MusicRow row)
    : title = _clean(row.title),
      artist = _artist(row.artist),
      album = _clean(row.albumName),
      ms = row.lengthMs;

  static RecordingInfo of(MusicRow row) {
    final Object key = switch (row) {
      LocalMusicRow(:final track) => track,
      CloudMusicRow(:final item) => item,
    };
    return _metadata[key] ??= RecordingInfo._(row);
  }

  final String title, artist, album;
  final int ms;
  bool get hasCredit => artist.isNotEmpty && !_unspecific.hasMatch(artist);
  bool get hasTitle => title.isNotEmpty && !_unspecific.hasMatch(title);
  late final String edition =
      _edition.hasMatch(album) || _edition.hasMatch(title) ? album : '';
  late final (String, String, String)? key =
      hasTitle && hasCredit && ms >= 20000 ? (title, artist, edition) : null;

  bool near(RecordingInfo other) =>
      key != null &&
      key == other.key &&
      (other.ms - ms).abs() <= (ms < other.ms ? tolerance : other.tolerance);
  int get tolerance => (ms ~/ 100).clamp(0, 1500);
}

/// Results are candidates, never permission to rewrite an item. Compare every
/// member to the shortest one so A~B and B~C cannot silently merge A and C.
List<List<int>> recordingGroups(
  List<MusicRow> rows, {
  Set<String> separate = const {},
  Set<String> omit = const {},
  bool manualReview = false,
}) {
  final buckets = <(String, String, String), List<int>>{};
  final groups = <List<int>>[];
  for (final (i, row) in rows.indexed) {
    if (omit.contains(row.key)) continue;
    final info = RecordingInfo.of(row);
    final key = manualReview && info.ms == 0 && info.hasTitle && info.hasCredit
        ? (info.title, info.artist, info.edition)
        : info.key;
    if (key == null || separate.contains(row.key)) {
      groups.add([i]);
    } else {
      (buckets[key] ??= []).add(i);
    }
  }
  for (final members in buckets.values) {
    if (members.length == 1) {
      groups.add(members);
      continue;
    }
    members.sort((i, j) => rows[i].lengthMs.compareTo(rows[j].lengthMs));
    // Unknown duration is evidence only for a question. It never participates
    // in automatic grouping, mass confirmation or a playback decision.
    if (manualReview && rows[members.first].lengthMs == 0) {
      final known = members.where((i) => rows[i].lengthMs > 0).toList();
      if (known.length <= 1) {
        groups.add(members);
        continue;
      }
    }
    var until = -1;
    for (final i in members) {
      final info = RecordingInfo.of(rows[i]);
      if (info.ms > until) {
        until = info.ms + info.tolerance;
        groups.add([]);
      }
      groups.last.add(i);
    }
  }
  for (final group in groups) {
    if (group.length > 1) group.sort();
  }
  groups.sort((a, b) => a.first.compareTo(b.first));
  return groups;
}

/// A weaker candidate is presented for manual selection only. Missing tags
/// never imply a match. A filename is a useful local search term, not a grant.
int versionMatchScore(MusicRow original, MusicRow other) {
  if (other.key == original.key) return 0;
  final a = RecordingInfo.of(original);
  final b = RecordingInfo.of(other);
  if (!a.hasTitle || !b.hasTitle) return 0;
  if (a.near(b)) return 100;
  if (a.title == b.title) {
    if (a.hasCredit && b.hasCredit && a.artist != b.artist) return 0;
    return a.artist == b.artist && a.hasCredit ? 80 : 45;
  }
  if (!a.hasCredit &&
      b.hasCredit &&
      a.title.contains(b.title) &&
      a.title.contains(b.artist)) {
    return 35;
  }
  return 0;
}
