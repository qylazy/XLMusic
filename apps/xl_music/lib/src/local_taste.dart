import 'dart:math';

import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'sense/evidence.dart';
import 'sense/models.dart';
import 'sense/recommend.dart';

typedef AudioBias = ({
  double bonus,
  bool demoted,
  bool favoriteOnly,
  String zh,
  String en,
});

/// A measured tempo may hint at two everyday requests. It cannot prove a
/// genre, emotion or language and is never saved back as a library tag.
String? tempoHint(double? tempo, double? dynamics) {
  if (tempo == null) return null;
  if (tempo >= 110 && tempo <= 160) return '轻快';
  if (tempo <= 95 && dynamics != null && dynamics < .55) return '平静';
  return null;
}

class _Plays {
  int completed = 0, recent = 0, skips = 0, night = 0, listens = 0;
  int chosen = 0, chosenRecent = 0;
  DateTime? last;
  final skipsByScope = <String, int>{};
  double decayed = 0;
}

class _Context {
  _Context(
    List<TasteNote> source,
    List<SenseIntent> rules,
    DateTime now,
    String scene,
  ) {
    final period = sensePeriod(now);
    this.scene = scene.isEmpty ? period : scene;
    exclusions.addAll(
      rules.where(
        (r) => r.scene.isEmpty || r.scene == scene || r.scene == period,
      ),
    );
    for (final note in effectiveTasteNotes(source, now, scene)) {
      final key = note.recording.isNotEmpty
          ? ('recording', note.recording)
          : note.tag
          ? ('tag', note.value)
          : ('artist', senseArtistKeys(note.value).firstOrNull ?? '');
      if (key.$2.isEmpty) continue;
      notes[key] = note;
      if (note.tag) hasTags = true;
      if (note.recording.isNotEmpty) hasRecording = true;
    }
  }
  late final String scene;
  bool hasRecording = false, hasTags = false;
  final notes = <(String, String), TasteNote>{};
  final exclusions = <SenseIntent>[];
  final scores = <String, AudioBias?>{};
}

/// One in-memory snapshot for the local picker. Never persisted alongside audio.
class LocalTaste {
  LocalTaste({
    required List<LibraryTrack> tracks,
    required this.labels,
    required this.favorites,
    required this.votes,
    this.trackOnly = const {},
    required List<SenseEvent> events,
    required this.notes,
    required this.rules,
    required this.now,
    this.learning = true,
  }) {
    final week = listeningWeekStart(now);
    _old = now.subtract(const Duration(days: 30));
    if (!learning) return;
    for (final e in events) {
      if (!e.id.startsWith('local:') || !inLearningWindow(e, now)) continue;
      if (!const {'listen', 'completed', 'skip'}.contains(e.reason)) continue;
      final plays = _history.putIfAbsent(e.id, _Plays.new);
      if (e.reason == 'skip') {
        // Completion ratios cover the same full window as completed plays.
        plays.skips++;
        continue;
      }
      plays.listens++;

      if (e.reason == 'completed') {
        plays.completed++;
        if (sensePeriod(e.time) == '深夜') plays.night++;
      }
      if (!e.time.isBefore(week)) plays.recent++;
      if (plays.last == null || e.time.isAfter(plays.last!)) {
        plays.last = e.time;
      }
    }
    for (final e in preferenceEvents(events, now)) {
      final h = _history[e.id];
      if (h == null) continue;
      if (e.reason == 'skip' && !e.time.isBefore(week)) {
        final scene = listeningScope(e);
        h.skipsByScope.update(scene, (n) => n + 1, ifAbsent: () => 1);
      } else if (e.direct && e.isPlay) {
        if (e.reason == 'completed') h.chosen++;
        h.decayed +=
            (e.reason == 'completed' ? 1 : .5) *
            pow(.5, now.difference(e.time).inDays / 30);
        if (!e.time.isBefore(week)) h.chosenRecent++;
      }
    }
    if (_history.isNotEmpty) {
      final works = <String, Set<String>>{};
      for (final track in tracks) {
        final id = senseTrackId(track);
        if (trackOnly.contains(id) || !individualArtist(track.artist)) continue;
        final count = _history[id]?.chosenRecent ?? 0;
        if (count == 0) continue;
        final name = senseArtistKeys(track.artist).first;
        final work = senseWork(track.title);
        if (work.isEmpty) continue;
        (works[name] ??= {}).add(work);
      }
      for (final entry in works.entries) {
        if (entry.value.length >= 2) _artists[entry.key] = entry.value.length;
      }
    }
  }

  final List<String> Function(LibraryTrack) labels;
  final Set<String> favorites;
  final Set<String> trackOnly;
  final Map<String, int> votes;
  final List<TasteNote> notes;
  final List<SenseIntent> rules;
  final DateTime now;
  final bool learning;
  bool get hasPlays => _history.values.any((h) => h.listens > 0);
  bool get hasChosenPlays =>
      _history.values.any((h) => h.chosenRecent > 0 || h.chosen > 0);
  bool coolingDown(LibraryTrack track, String scene) {
    final context = scene.isEmpty ? sensePeriod(now) : scene;
    return (_history[senseTrackId(track)]?.skipsByScope[context] ?? 0) >=
        skipDaysForCooldown;
  }

  final _contexts = <String, _Context>{};
  final _history = <String, _Plays>{};
  final _artists = <String, int>{};
  late final DateTime _old;
  final _credits = <String, Set<String>>{};
  Set<String> artistKeys(LibraryTrack track) =>
      _credits.putIfAbsent(track.artist, () => senseArtistKeys(track.artist));
  final _tags = <String, List<String>>{};
  List<String> tagsOf(LibraryTrack track) => _tags.putIfAbsent(track.path, () {
    final custom = labels(track);
    return custom.isEmpty
        ? senseMetadataTags(track.title, track.album)
        : custom;
  });
  bool get active =>
      favorites.isNotEmpty ||
      votes.isNotEmpty ||
      _history.isNotEmpty ||
      notes.isNotEmpty ||
      rules.isNotEmpty;

  ({
    int completed,
    int chosen,
    int chosenRecent,
    int recent,
    int skips,
    int night,
    int listens,
    bool forgotten,
  })
  history(LibraryTrack track) {
    final h = _history[senseTrackId(track)];
    return (
      completed: h?.completed ?? 0,
      chosen: h?.chosen ?? 0,
      chosenRecent: h?.chosenRecent ?? 0,
      recent: h?.recent ?? 0,
      skips: h?.skips ?? 0,
      night: h?.night ?? 0,
      listens: h?.listens ?? 0,
      forgotten: h?.last?.isBefore(_old) ?? false,
    );
  }

  AudioBias? evaluate(
    LibraryTrack track, {
    String scene = '',
    double? tempo,
    double? dynamics,
  }) {
    final scope = _contexts.putIfAbsent(
      scene,
      () => _Context(notes, rules, now, scene),
    );
    final base = scope.scores.putIfAbsent(
      track.path,
      () => _score(track, scope),
    );
    if (base == null || !scope.hasTags || base.bonus < 0 || base.demoted) {
      return base;
    }
    final hint = tempoHint(tempo, dynamics);
    if (hint == null) return base;
    final n = scope.notes[('tag', hint)];
    // Only softly apply an explicit preference. Never infer a dislike.
    if (n == null ||
        n.less ||
        !n.locked ||
        tagsOf(track).any(senseLabelGroups['mood']!.contains)) {
      return base;
    }
    final calm = hint == '平静';
    return (
      bonus: min(.4, base.bonus + .055),
      demoted: false,
      favoriteOnly: false,
      zh: calm ? '节奏偏慢，起伏小' : '节奏偏快',
      en: calm ? 'Slow, even dynamics' : 'Brisk tempo',
    );
  }

  AudioBias? _score(LibraryTrack track, _Context scope) {
    final id = senseTrackId(track);
    if (id == null) return null;
    late final tags = tagsOf(track);
    late final song = SenseSong(
      id: id,
      title: track.title,
      artist: track.artist,
      album: track.album,
      durationMs: track.durationMs,
      tags: tags,
    );
    if (scope.exclusions.isNotEmpty && senseDenied(song, scope.exclusions)) {
      return null;
    }
    final artists = _artists.isEmpty && scope.notes.isEmpty
        ? const <String>{}
        : artistKeys(track);
    final plays = _history[id];
    final complete = plays?.chosen ?? 0;
    final count = plays?.skipsByScope[scope.scene] ?? 0;
    final skips = count >= skipDaysForCooldown ? count : 0;
    final recent = plays?.chosenRecent ?? 0;
    final artistCount = artists.fold<int>(
      0,
      (n, name) => max(n, _artists[name] ?? 0),
    );
    final favorite = favorites.contains(track.path);
    final vote = votes[id] ?? 0;
    final notes = [
      for (final a in artists) ?scope.notes[('artist', a)],
      if (scope.hasTags)
        for (final tag in tags) ?scope.notes[('tag', tag)],
      if (scope.hasRecording) ?scope.notes[('recording', recordingKey(song))],
    ];
    final less = vote < 0 || vote == 0 && notes.any((n) => n.less);
    final positive = notes.where((n) => !n.less).firstOrNull;
    final longTerm = less
        ? -1.0
        : ((favorite ? 0.55 : 0) +
                  min(.45, (plays?.decayed ?? 0) * .15) +
                  (positive == null
                      ? 0
                      : positive.locked
                      ? 0.7
                      : .45) +
                  vote * .8)
              .clamp(-1.0, 1.0);
    final habits = less
        ? 0.0
        : (min(.6, artistCount * .15) +
                  min(.4, recent * .2) -
                  (skips > 0 ? .8 : 0))
              .clamp(-1.0, 1.0);
    final forgotten =
        plays?.last?.isBefore(_old) == true && (favorite || complete > 0);
    final fresh = less || skips > 0
        ? 0.0
        : forgotten
        ? 1.0
        : (plays?.recent ?? 0) > 0
        ? 0.0
        : _artists.isNotEmpty
        ? 0.5
        : 0.0;
    // The remaining 60% comes from the acoustic comparison.
    final bonus = .20 * longTerm + .15 * habits + .05 * fresh;
    final (zh, en) = switch (true) {
      _ when skips > 0 && habits < 0 => (
        '近 7 天有 $skips 天很快切歌',
        'Skipped on $skips days this week',
      ),
      _ when vote < 0 || less => ('你希望少听', 'You asked for fewer like this'),
      _ when forgotten && favorite => (
        '收藏过，近 30 天没听',
        'Favorite not played in 30 days',
      ),
      _ when favorite => ('你收藏过这首歌', 'In your favorites'),
      _ when vote > 0 => ('你曾选过这首歌', 'Previously picked by you'),
      _ when positive != null => (
        '符合偏好 · ${positive.value}',
        'Matches your preference · ${positive.value}',
      ),
      _ when complete >= 2 => (
        '有 $complete 天听完了这首',
        'Finished on $complete days',
      ),
      _ when forgotten => ('近 30 天没听过', 'Not played in 30 days'),
      _ when recent > 0 => (
        '近 7 天有 $recent 天主动听过',
        'Picked on $recent days this week',
      ),
      _ when artistCount > 0 => (
        '最近听过这位歌手的多首歌',
        'Several recent tracks by this artist',
      ),
      _ when fresh > 0 => ('最近没怎么听', 'Less played recently'),
      _ => ('', ''),
    };
    return (
      bonus: bonus,
      favoriteOnly:
          favorite && !less && !forgotten && !(skips > 0 && habits < 0),
      demoted: less && (vote < 0 || notes.any((n) => n.locked && n.less)),
      zh: zh,
      en: en,
    );
  }
}
