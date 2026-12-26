import 'dart:math';

import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'local_audio.dart';
import 'local_taste.dart';
import 'sense/evidence.dart';
import 'sense/models.dart';
import 'sense/recommend.dart';

enum LocalList {
  request,
  treasures,
  repeats,
  nights,
  unplayed,
  finishes,
  familiarSound,
  segue,
}

enum LocalFlow { steady, rise, relax }

typedef LocalPick = ({LibraryTrack track, String reason, double score});
typedef VectorLookup = List<double>? Function(LibraryTrack);

final _beatRequest = RegExp(r'(\d{2,3})\s*(?:bpm|拍)', caseSensitive: false);
final _fast = RegExp(
  r'快节奏|节奏(?:比较|稍微|稍)?快|快(?:一)?点|快歌|动感|\bfast\b',
  caseSensitive: false,
);
final _slow = RegExp(
  r'慢节奏|节奏(?:比较|稍微|稍)?慢|慢(?:一)?点|慢歌|\bslow\b',
  caseSensitive: false,
);
final _gentle = RegExp(r'平稳|起伏小|平缓|\bsteady\b', caseSensitive: false);
final _wide = RegExp(r'起伏大|起伏明显|爆发|\bdynamic\b', caseSensitive: false);
final _avoid = RegExp(
  r'(?:不想|不喜欢|不要|别|不|跳过|排除|去掉|少)(?:听|放|播|推荐)?(?:太|那么)?\s*$|\b(?:no|avoid|without|skip)\s+$',
);
final _favorites = RegExp(r'收藏|我喜欢|喜欢的歌|红心|favou?rite', caseSensitive: false);
final _old = RegExp(r'很久没听|很久没播|被遗忘|久未播放|forgotten', caseSensitive: false);
final _unheard = RegExp(r'没听过|没放过|未播放|没播过|unplayed', caseSensitive: false);
final _recent = RegExp(r'最近常听|最近爱听|最近经常听|反复听|on repeat', caseSensitive: false);

/// Match negative filters before positive ones, including “不要快歌”.
int _preference(String input, RegExp pattern) {
  final m = pattern.firstMatch(input);
  return m == null
      ? 0
      : _avoid.hasMatch(input.substring(0, m.start))
      ? -1
      : 1;
}

bool needsLocalHistory(String request) =>
    [_old, _unheard, _recent].any((r) => r.hasMatch(request));
bool usesLocalSound(String request) {
  if (request.isEmpty || unsupportedLocalRequest(request)) return false;
  final intent = parseSenseIntent(request);
  return [
        _beatRequest,
        _fast,
        _slow,
        _gentle,
        _wide,
      ].any((r) => r.hasMatch(request)) ||
      intent.mode == SenseMode.similar ||
      intent.referenceArtist.isNotEmpty ||
      intent.scene.isNotEmpty ||
      intent.tags.any(const {'轻快', '平静'}.contains) ||
      request.contains(RegExp(r'深夜|凌晨|late night', caseSensitive: false));
}

bool unsupportedLocalRequest(String text) => RegExp(
  r'歌词里|歌词中|去年|半年|前奏|尾奏|开头是|男声|女声|last year|lyrics containing',
  caseSensitive: false,
).hasMatch(text);

List<LocalPick> localMix({
  required List<LibraryTrack> tracks,
  required LocalTaste taste,
  required VectorLookup vector,
  required LocalList mode,
  String request = '',
  LibraryTrack? current,
  LocalFlow flow = LocalFlow.steady,
  bool english = false,
  int variation = 0,
  Set<String> previousWorks = const {},
}) {
  String t(String zh, String en) => english ? en : zh;
  final text = request.trim().toLowerCase();
  final query = mode == LocalList.request;
  final chain = mode == LocalList.segue;
  final input =
      query &&
          !RegExp(
            r'^(?:(?:帮我|给我)?(?:随便|随意)(?:听听|听|放点歌|放几首歌)?|为我推荐|来点音乐|帮我选歌|按我的口味|换一批|听点歌|play something)[吧。！!]?$',
          ).hasMatch(text)
      ? text
      : '';
  if (unsupportedLocalRequest(input)) return [];
  final intent = parseSenseIntent(
    input,
    artists: input.isEmpty ? const [] : tracks.expand(taste.artistKeys).toSet(),
  );
  // Terms inside a quoted title are song names, never tempo/history filters.
  final words = input.replaceAll(RegExp(r'《[^》]+》'), '');
  final bpm = double.tryParse(_beatRequest.firstMatch(words)?[1] ?? '');
  final fast = _preference(words, _fast), slow = _preference(words, _slow);
  final gentle = _preference(words, _gentle),
      wideDynamics = _preference(words, _wide);
  final fav = _preference(words, _favorites);
  final old = _old.hasMatch(words);
  final unheard = _unheard.hasMatch(words);
  final recent = _recent.hasMatch(words);
  if (!taste.learning && (old || unheard || recent || !query && !chain)) {
    return [];
  }
  final night = RegExp(r'深夜|凌晨|late night').hasMatch(words);
  final scene = intent.scene;
  final styles = senseSceneStyles[scene] ?? const [];
  final target = switch (scene) {
    '运动' || '派对' => 132,
    '睡眠' || '冥想' => 78,
    '阅读' || '专注' => 90,
    '驾驶' || '通勤' => 108,
    _ => night ? 85 : null,
  };
  final similar = intent.mode == SenseMode.similar || chain;
  final ref = intent.referenceArtist.toLowerCase();
  final titleReference = similar && input.contains('《')
      ? intent.keyword.toLowerCase()
      : '';
  final byName = ref.isNotEmpty || titleReference.isNotEmpty;
  // Do not make album/file ordering the definition of an artist's sound.
  // Prefer the user's own familiar works. Match the closest of up to three.
  final anchors = <LibraryTrack>[];
  int weight(LibraryTrack s) {
    final h = taste.history(s);
    return (taste.favorites.contains(s.path) ? 4 : 0) +
        h.chosenRecent * 3 +
        h.chosen;
  }

  if (byName) {
    final options =
        tracks
            .where(
              (s) =>
                  vector(s) != null &&
                  (titleReference.isNotEmpty
                      ? senseWork(s.title) == senseWork(titleReference)
                      : senseArtistKeys(s.artist).contains(ref)),
            )
            .toList()
          ..sort((a, b) => weight(b).compareTo(weight(a)));
    final titles = <String>{};
    anchors.addAll(
      options.where((t) => titles.add(senseWork(t.title))).take(3),
    );
  } else if (similar && current != null && vector(current) != null) {
    anchors.add(current);
  }
  if ((similar || byName) && anchors.isEmpty) return [];
  final anchor = anchors.firstOrNull;
  final recognized =
      bpm != null ||
      slow != 0 ||
      fast != 0 ||
      gentle != 0 ||
      wideDynamics != 0 ||
      fav != 0 ||
      old ||
      unheard ||
      recent ||
      night ||
      scene.isNotEmpty ||
      intent.artist.isNotEmpty ||
      intent.excludedArtist.isNotEmpty ||
      intent.excludeLive ||
      intent.excludedTags.isNotEmpty ||
      intent.tags.isNotEmpty ||
      similar ||
      ref.isNotEmpty;
  final keyword = titleReference.isNotEmpty
      ? ''
      : input.contains('《') || !recognized && intent.keyword.isNotEmpty
      ? intent.keyword.toLowerCase()
      : !recognized
      ? senseDirectRequest(input) ?? input
      : '';
  final forYou = query && (input.isEmpty || (!recognized && keyword.isEmpty));
  final random = Random(listeningDay(taste.now) + variation * 104729);
  final references = <LibraryTrack>[];
  if (mode == LocalList.familiarSound || forYou) {
    for (final song in tracks) {
      final h = taste.history(song);
      if (!taste.trackOnly.contains(senseTrackId(song)) &&
          (h.chosenRecent >= 2 || h.chosen >= 2) &&
          !taste.coolingDown(song, scene) &&
          vector(song) != null &&
          (taste.evaluate(song, scene: scene)?.bonus ?? -1) >= 0) {
        references.add(song);
      }
    }
    references.sort((a, b) => weight(b).compareTo(weight(a)));
    if (references.length > 5) references.length = 5;
  }
  final refSounds = [
    for (final s in references) (s, senseWork(s.title), vector(s)!),
  ];
  final pool = <LocalPick>[];
  final lower = <String>{};
  final repeated = <String>{};
  final seenReferences = {for (final a in anchors) senseWork(a.title)};
  final namedArtist = intent.artist.toLowerCase();
  final requiresTags = intent.tags.toSet();
  final ballad = words.contains('情歌') && requiresTags.containsAll({'浪漫', '伤感'});
  if (ballad) requiresTags.removeAll({'浪漫', '伤感'});
  for (final track in tracks) {
    final v = vector(track);
    final tempo = audioTempo(v);
    final bias = taste.evaluate(
      track,
      scene: scene,
      tempo: tempo,
      dynamics: v?[10],
    );
    if (bias == null) continue;
    final h = taste.history(track);
    final liked = taste.favorites.contains(track.path);
    final reasons = <String>[];
    var score = bias.bonus;
    if (bias.demoted) lower.add(track.path);
    if (forYou) {
      score += random.nextDouble() * (variation == 0 ? .045 : .12);
      if (previousWorks.isNotEmpty &&
          previousWorks.contains(senseWork(track.title))) {
        repeated.add(track.path);
      }
    }
    if (mode == LocalList.familiarSound &&
        (h.recent > 0 || h.completed >= 2 || taste.coolingDown(track, scene))) {
      continue;
    }
    if (references.isNotEmpty && v != null) {
      var distance = 1.0;
      LibraryTrack? closest;
      late final titleKey = senseWork(track.title);
      for (final (ref, work, sound) in refSounds) {
        final d = audioDistance(sound, v).$1;
        if (d >= distance ||
            d > localSimilarityLimit ||
            ref.path == track.path) {
          continue;
        }
        if (work == titleKey) continue;
        distance = d;
        closest = ref;
      }
      if (closest != null && distance <= localSimilarityLimit) {
        score += .18 * (1 - distance / localSimilarityLimit);
        reasons.add(
          t(
            '听感接近常听的《${closest.title}》',
            'Similar to a repeat play · ${closest.title}',
          ),
        );
      }
    }
    switch (mode) {
      case LocalList.familiarSound:
        if (reasons.isEmpty) continue;
      case LocalList.treasures:
        if (!h.forgotten || (!liked && h.chosen < 2)) {
          continue;
        }
        reasons.add(
          liked
              ? t('收藏过，30 天没听了', 'Favorite not played in 30 days')
              : t('以前常听，30 天没听了', 'A repeat play, unheard in 30 days'),
        );
      case LocalList.repeats:
        if (h.recent < 2) continue;
        reasons.add(t('近 7 天听过 ${h.recent} 次', '${h.recent} plays in 7 days'));
        score += h.recent;
      case LocalList.nights:
        if (h.night == 0) continue;
        reasons.add(
          t('深夜听完 ${h.night} 次', 'Finished at night ${h.night} times'),
        );
        score += h.night;
      case LocalList.unplayed:
        if (!liked || h.listens > 0) continue;
        reasons.add(t('已收藏，还没有收听记录', 'Favorite · No recorded listens'));
      case LocalList.finishes:
        if (h.completed < 2 || h.completed / (h.listens + h.skips) < .8) {
          continue;
        }
        reasons.add(
          t('完整听过 ${h.completed} 次', 'Finished ${h.completed} times'),
        );
        score += h.completed;
      case LocalList.segue:
        if (v == null || track.path == anchor?.path) continue;
        score += .60 * (1 - audioDistance(vector(anchor!)!, v).$1);
      case LocalList.request:
        if (fav != 0 && (fav > 0) != liked ||
            old && !h.forgotten ||
            unheard && h.listens > 0 ||
            recent && h.recent < 2) {
          continue;
        }
        if (keyword.isNotEmpty &&
            !'${track.title} ${track.artist} ${track.album}'
                .toLowerCase()
                .contains(keyword)) {
          continue;
        }
        if (namedArtist.isNotEmpty &&
            !taste.artistKeys(track).contains(namedArtist)) {
          continue;
        }
        late final tags = taste.tagsOf(track);
        if ((intent.excludeLive ||
                intent.excludedArtist.isNotEmpty ||
                intent.excludedTags.isNotEmpty) &&
            senseDenied(
              SenseSong(
                id: senseTrackId(track)!,
                title: track.title,
                artist: track.artist,
                album: track.album,
                tags: intent.excludedTags.isNotEmpty ? tags : const [],
              ),
              [intent],
            )) {
          continue;
        }
        // A reliable tempo is a useful proxy for an everyday "slower" or
        // "upbeat" request, not for language or genre. Say what matched.
        if (ballad) {
          final match = tags.where(const {'浪漫', '伤感'}.contains).firstOrNull;
          if (match == null) continue;
          reasons.add(match);
        }
        var mismatch = false;
        for (final tag in requiresTags) {
          if (tags.contains(tag)) {
            score += .1;
            reasons.add(tag);
          } else if (!intent.strictTags &&
              tag == tempoHint(tempo, v?[10]) &&
              !tags.any(senseLabelGroups['mood']!.contains)) {
            reasons.add(
              tag == '轻快'
                  ? t('节奏偏快', 'Brisk tempo')
                  : t('节奏偏慢，起伏小', 'Slow, even dynamics'),
            );
          } else {
            mismatch = true;
            break;
          }
        }
        if (mismatch) continue;
        if (bpm != null || fast != 0 || slow != 0) {
          if (tempo == null ||
              bpm != null && (tempo - bpm).abs() > 6 ||
              fast != 0 && (tempo >= 115) != (fast > 0) ||
              slow != 0 && (tempo <= 95) != (slow > 0)) {
            continue;
          }
          if (bpm != null) {
            score += .4 * (1 - (tempo - bpm).abs() / 7);
            reasons.add('≈ ${tempo.round()} BPM');
          } else {
            reasons.add(
              tempo >= 115
                  ? t('节奏较快', 'Faster tempo')
                  : tempo <= 95
                  ? t('节奏较慢', 'Slower tempo')
                  : t('节奏适中', 'Moderate tempo'),
            );
          }
        }
        if (gentle != 0 || wideDynamics != 0) {
          if (v == null ||
              gentle != 0 && (v[10] <= .4) != (gentle > 0) ||
              wideDynamics != 0 && (v[10] >= .55) != (wideDynamics > 0)) {
            continue;
          }
          if (gentle > 0 || wideDynamics > 0) {
            reasons.add(
              gentle > 0
                  ? t('强弱平稳', 'Steady dynamics')
                  : t('强弱起伏大', 'Wide dynamics'),
            );
          }
        }
        if (target != null) {
          final matched = tags.where(styles.contains);
          if (matched.isEmpty &&
              (tempo == null || (tempo - target).abs() > 25)) {
            continue;
          }
          if (matched.isNotEmpty) {
            score += .25;
            reasons.add(matched.first);
          }
          if (tempo != null) {
            score += .3 * (1 - min(1, (tempo - target).abs() / 25));
          }
        }
        if (anchors.isNotEmpty) {
          if (v == null || seenReferences.contains(senseWork(track.title))) {
            continue;
          }
          var closest = anchor!;
          var distance = audioDistance(vector(closest)!, v).$1;
          for (final other in anchors.skip(1)) {
            final d = audioDistance(vector(other)!, v).$1;
            if (d < distance) {
              distance = d;
              closest = other;
            }
          }
          if (distance > localSimilarityLimit) continue;
          score += .6 * (1 - distance / localSimilarityLimit);
          reasons.add(
            t('听感接近《${closest.title}》', 'Similar to ${closest.title}'),
          );
        }
        if (reasons.isEmpty && target != null && tempo != null) {
          reasons.add(
            tempo < 95
                ? t('节奏较慢', 'Slower tempo')
                : tempo > 115
                ? t('节奏较快', 'Faster tempo')
                : t('节奏适中', 'Moderate tempo'),
          );
        }
        if (bias.zh.isNotEmpty && !(fav > 0 && bias.favoriteOnly)) {
          reasons.add(t(bias.zh, bias.en));
        }
    }
    pool.add((
      track: track,
      reason: reasons.length <= 1
          ? reasons.firstOrNull ?? ''
          : reasons.toSet().join(' · '),
      score: score,
    ));
  }
  int group(LibraryTrack t) =>
      (lower.contains(t.path) ? 2 : 0) + (repeated.contains(t.path) ? 1 : 0);
  pool.sort((a, b) {
    final order = group(a.track).compareTo(group(b.track));
    if (order != 0) return order;
    final score = b.score.compareTo(a.score);
    return score != 0 ? score : a.track.path.compareTo(b.track.path);
  });
  final seen = <String>{if (chain) senseWork(anchor!.title)};
  final unique = pool
      .where((m) => m.track.title.isEmpty || seen.add(senseWork(m.track.title)))
      .take(chain || forYou ? 150 : 100)
      .toList();
  if (forYou) {
    // Keep nearby songs varied, while respecting explicit "less" choices.
    final picks = <LocalPick>[];
    final counts = <String, int>{};
    Set<String> last = const {};
    while (unique.isNotEmpty && picks.length < 20) {
      var best = 0;
      var high = double.negativeInfinity;
      for (var i = 0; i < unique.length; i++) {
        final item = unique[i];
        if (group(item.track) != group(unique.first.track)) break;
        final names = taste.artistKeys(item.track);
        final count = names.fold<int>(0, (a, k) => max(a, counts[k] ?? 0));
        final score =
            item.score - (names.any(last.contains) ? .4 : 0) - count * .07;
        if (score > high) {
          high = score;
          best = i;
        }
        if (item.score < high) break;
      }
      // Shuffle must also do something in a small library where every work
      // was already in the last mix. Keep explicit "less" choices at the end.
      if (picks.isEmpty &&
          variation > 0 &&
          previousWorks.isNotEmpty &&
          unique.length > 1 &&
          group(unique.first.track) == group(unique[1].track) &&
          senseWork(unique[best].track.title) == previousWorks.first) {
        best = best == 0 ? 1 : 0;
      }
      final next = unique.removeAt(best);
      picks.add(next);
      last = taste.artistKeys(next.track);
      for (final name in last) {
        counts[name] = (counts[name] ?? 0) + 1;
      }
    }
    return picks;
  }
  if (!chain) return unique;

  final result = <LocalPick>[];
  var last = anchor!;
  while (unique.isNotEmpty && result.length < 20) {
    final before = vector(last)!;
    final credits = taste.artistKeys(last);
    final prev = audioTempo(before);
    double transition(LocalPick pick) {
      final audio = vector(pick.track)!;
      final next = audioTempo(audio);
      var cost = audioDistance(before, audio).$1 - .2 * pick.score;
      if (credits.any(taste.artistKeys(pick.track).contains)) cost += 2;
      if (flow != LocalFlow.steady) {
        if (prev == null || next == null) return cost + 1;
        final desired = flow == LocalFlow.rise ? 6 : -6;
        cost += (next - prev - desired).abs() / 30;
      }
      return cost;
    }

    var best = unique.first;
    var cost = transition(best);
    for (final candidate in unique.skip(1)) {
      if (group(candidate.track) != group(unique.first.track)) break;
      final value = transition(candidate);
      if (value < cost) {
        best = candidate;
        cost = value;
      }
    }
    unique.remove(best);
    last = best.track;
    final next = audioTempo(vector(last));
    final reason = prev == null || next == null
        ? t('按声音衔接', 'Matched by sound')
        : (prev - next).abs() < 4
        ? t('节奏接近上一首', 'Similar tempo')
        : next > prev
        ? t('比上一首更快', 'Faster than the last track')
        : t('比上一首更慢', 'Slower than the last track');
    result.add((track: last, reason: reason, score: best.score));
  }
  return result;
}

/// Compare measured tempos only for listens with a reliable beat.
({int plays, int median, int? previous})? localTempoTrend({
  required Iterable<LibraryTrack> tracks,
  required Iterable<SenseEvent> events,
  required VectorLookup vector,
  required DateTime now,
}) {
  final byId = {for (final s in tracks) senseTrackId(s): s};
  final week = <double>[], prior = <double>[];
  final works = [<String>{}, <String>{}];
  final days = [<int>{}, <int>{}];
  final start = listeningWeekStart(now);
  final previous = DateTime(start.year, start.month, start.day - 7);
  for (final event in preferenceEvents(events, now)) {
    if (!event.direct || !event.isPlay) continue;
    if (event.time.isBefore(previous)) continue;
    final song = byId[event.id];
    if (song == null) continue;
    final tempo = audioTempo(vector(song));
    if (tempo == null) continue;
    final i = !event.time.isBefore(start) ? 0 : 1;
    works[i].add(senseWork(song.title));
    days[i].add(listeningDay(event.time));
    (i == 0 ? week : prior).add(tempo);
  }
  int median(List<double> values) {
    values.sort();
    return ((values[(values.length - 1) ~/ 2] + values[values.length ~/ 2]) / 2)
        .round();
  }

  // Looping one favorite for several days says little about a trend.
  bool enough(int i) => days[i].length >= 2 && works[i].length >= 3;
  if (!enough(0)) return null;
  return (
    plays: week.length,
    median: median(week),
    previous: enough(1) ? median(prior) : null,
  );
}
