import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'evidence.dart';
import 'journal.dart';
import 'models.dart';
import 'recommend.dart';

/// A request-scoped projection. Only allowlisted labels leave the aggregate.
class TasteDigest {
  final favorites = <SenseSong>[];
  final recent = <SenseSong>[];
  final plays = <String, int>{};
  final labels = <String>{};
  final profile = <String, List<String>>{};
  int total = 0, saved = 0, heard = 0;

  String describe(bool english) {
    final focus = profile['本次相关'] ?? const [];
    final examples = favorites.length + recent.length;
    return english
        ? 'Music memory · $total tracks · ${labels.length} tags · $saved favorites · $heard heard in 7 days · $examples examples${focus.isEmpty ? "" : " · ${focus.join(", ")}"}'
        : '音乐记忆 · 已分析 $total 首 · ${labels.length} 个标签 · 收藏 $saved 首 · 近 7 天听过 $heard 首 · 代表作品 $examples 首${focus.isEmpty ? "" : " · 侧重 ${focus.join("、")}"}';
  }
}

typedef _Input = ({
  List<SenseSong> songs,
  List<SenseEvent> events,
  SenseIntent intent,
  List<SenseIntent> rules,
  List<TasteNote> notes,
  DateTime now,
  bool expanded,
});

Future<TasteDigest> summarizeTaste(
  List<SenseSong> songs,
  List<SenseEvent> events,
  SenseIntent intent, {
  List<SenseIntent> rules = const [],
  List<TasteNote> notes = const [],
  DateTime? now,
  bool expanded = false,
}) async {
  final input = (
    songs: songs,
    events: events,
    intent: intent,
    rules: rules,
    notes: notes,
    now: now ?? DateTime.now(),
    expanded: expanded,
  );
  return songs.length + events.length > 500
      ? compute(_summarize, input)
      : _summarize(input);
}

class _History {
  int week = 0, earlier = 0, skips = 0;
}

TasteDigest _summarize(_Input input) {
  final result = TasteDigest();
  final history = <String, _History>{};
  final scope = input.intent.scene.isEmpty
      ? sensePeriod(input.now)
      : input.intent.scene;
  final start = listeningWeekStart(input.now);
  for (final event in preferenceEvents(input.events, input.now)) {
    if ((!event.isPlay || !event.direct) && event.reason != 'skip') continue;
    final recent = !event.time.isBefore(start);
    final h = history.putIfAbsent(event.id, _History.new);
    if (event.reason == 'skip' && recent && listeningScope(event) == scope) {
      h.skips++;
    }
    if (!event.isPlay || event.weight <= 0) {
      continue;
    }
    if (recent) {
      h.week++;
    } else {
      h.earlier += event.reason == 'completed' ? 2 : 1;
    }
  }
  final intent = input.intent;
  final rules = [
    intent,
    ...input.rules.where((r) => r.scene.isEmpty || r.scene == intent.scene),
  ];
  final focus = {...intent.tags, if (intent.scene.isNotEmpty) intent.scene};
  final good = <String>{}, less = <String>{};
  for (final n in effectiveTasteNotes(input.notes, input.now, intent.scene)) {
    if (n.recording.isEmpty &&
        (n.until == null || n.until!.isAfter(input.now))) {
      (n.less ? less : good).add(n.value);
    }
  }
  final associated = <String, int>{};
  final stable = <String, int>{},
      week = <String, int>{},
      skipped = <String, int>{};
  final examples = <({SenseSong song, int score})>[];
  final allowed = {...senseTags, ...senseScenes};
  for (final song in input.songs) {
    if (song.discovery &&
        !song.favorite &&
        !song.inPlaylist &&
        !history.containsKey(song.id)) {
      continue;
    }
    result.total++;
    final h = history[song.id];
    final plays = h?.week ?? 0;
    if (song.favorite) result.saved++;
    if (plays > 0) result.heard++;
    final tags = song.tags.where(allowed.contains).toSet();
    result.labels.addAll(tags);
    if (song.trackOnly || senseDenied(song, rules)) continue;
    final weight =
        (song.favorite ? 4 : 0) +
        (song.inPlaylist ? 1 : 0) +
        (h?.earlier ?? 0).clamp(0, 6);
    final skips = (h?.skips ?? 0) >= skipDaysForCooldown ? h!.skips : 0;
    final relevant =
        tags.any(focus.contains) ||
        song.artist == intent.referenceArtist &&
            intent.referenceArtist.isNotEmpty;
    for (final tag in tags) {
      if (relevant &&
          !focus.contains(tag) &&
          !less.contains(tag) &&
          weight + plays > 0) {
        associated[tag] = (associated[tag] ?? 0) + weight + plays;
      }
      if (less.contains(tag)) continue;
      if (weight > 0) stable[tag] = (stable[tag] ?? 0) + weight;
      if (plays > 0) week[tag] = (week[tag] ?? 0) + plays.clamp(1, 5);
      if (skips > 0 && plays == 0) skipped[tag] = (skipped[tag] ?? 0) + 1;
    }
    if ((!song.favorite && plays == 0) ||
        skips > 0 && plays == 0 ||
        !validTaste(song.title) ||
        !validTaste(song.artist)) {
      continue;
    }
    final affinity = [song.artist, ...tags];
    final score =
        40 * tags.where(focus.contains).length +
        (song.artist == intent.artist || song.artist == intent.referenceArtist
            ? 40
            : 0) +
        6 * affinity.where(good.contains).length -
        15 * affinity.where(less.contains).length +
        weight +
        plays.clamp(0, 8) * 2 -
        skips.clamp(0, 4) * 3;
    examples.add((song: song, score: score));
    if (plays > 0) result.plays[song.id] = plays;
  }
  void top(String name, Map<String, int> values, int limit) {
    final keys = values.keys.toList()
      ..sort((a, b) {
        final order = values[b]!.compareTo(values[a]!);
        return order == 0 ? a.compareTo(b) : order;
      });
    if (keys.isNotEmpty) result.profile[name] = keys.take(limit).toList();
  }

  final related = focus
      .where(
        (t) =>
            allowed.contains(t) &&
            result.labels.contains(t) &&
            !intent.excludedTags.contains(t),
      )
      .take(5)
      .toList();
  if (related.isNotEmpty) result.profile['本次相关'] = related;
  top('相关作品常见特征', associated, 8);
  top('收藏、歌单和较早点播的标签', stable, input.expanded ? 16 : 6);
  top('近7天常听', week, input.expanded ? 10 : 4);
  skipped.removeWhere(
    (t, n) => n < 3 || stable.containsKey(t) || week.containsKey(t),
  );
  top('最近跳过的歌曲标签（仅描述）', skipped, 2);
  examples.sort((a, b) {
    final order = b.score.compareTo(a.score);
    return order == 0 ? a.song.id.compareTo(b.song.id) : order;
  });
  final limit = input.expanded ? examples.length : 8;
  final used = <String>{}, artists = <String>{};
  // Prefer distinct artists, then fill remaining slots from the same artist.
  for (final diverse in [true, false]) {
    for (final e in examples) {
      final song = e.song;
      final artist = song.artist.trim().toLowerCase();
      if (diverse && artists.contains(artist)) continue;
      final list =
          result.plays.containsKey(song.id) && result.recent.length < limit
          ? result.recent
          : song.favorite
          ? result.favorites
          : null;
      if (list == null ||
          list.length >= limit ||
          !used.add(senseWork(song.title))) {
        continue;
      }
      list.add(song);
      artists.add(artist);
      if (result.recent.length == limit && result.favorites.length == limit) {
        break;
      }
    }
  }
  return result;
}

/// Keep short inputs intact. For oversized lists, every row enters a batch.
/// Only indices into the supplied rows are accepted from the model.
Future<List<List<Object>>> condenseCredits(
  List<List<Object>> rows,
  int capacity,
  Future<String> Function(String batch, int round, int index, int total) select,
) async {
  var current = rows;
  var round = 0;
  while (true) {
    final batches = <List<List<Object>>>[];
    var size = 2;
    for (final row in current) {
      final length = jsonEncode(row).length + 1;
      if (length + 2 > capacity) throw const FormatException('credit');
      if (batches.isEmpty || size + length > capacity) {
        batches.add([]);
        size = 2;
      }
      batches.last.add(row);
      size += length;
    }
    if (batches.length <= 1) return current;
    final next = <List<Object>>[];
    round++;
    for (final (index, batch) in batches.indexed) {
      final reply = await select(
        jsonEncode(batch),
        round,
        index + 1,
        batches.length,
      );
      final parsed = jsonDecode(reply);
      if (parsed is! Map || parsed['order'] is! List) {
        throw const FormatException();
      }
      final indices = (parsed['order'] as List)
          .whereType<int>()
          .where((i) => i >= 0 && i < batch.length)
          .toSet();
      if (indices.isEmpty) throw const FormatException();
      next.addAll(indices.take((batch.length + 1) ~/ 2).map((i) => batch[i]));
    }
    if (next.length >= current.length) {
      throw const FormatException('batch capacity');
    }
    current = next;
  }
}
