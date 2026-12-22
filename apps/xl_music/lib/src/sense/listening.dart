part of 'controller.dart';

typedef ListeningTrend = ({
  String artist,
  int plays,
  int tracks,
  int previous,
  DateTime last,
});

/// Count settled plays only. Artist names are resolved in memory and never
/// added to the listening log.
List<ListeningTrend> listeningTrends(
  List<SenseEvent> events,
  Map<String, String> artists,
  DateTime now,
) {
  final counts = <String, int>{}, prior = <String, int>{};
  final titles = <String, Set<String>>{};
  final last = <String, DateTime>{};
  final start = DateTime(now.year, now.month, now.day - 6);
  final before = DateTime(now.year, now.month, now.day - 13);
  for (final e in events) {
    if (e.weight <= 0 ||
        (e.reason != 'completed' && e.reason != 'listen') ||
        e.time.isAfter(now) ||
        e.time.isBefore(before)) {
      continue;
    }
    final artist = artists[e.id]?.trim();
    if (artist == null || !validTaste(artist)) continue;
    if (e.time.isBefore(start)) {
      prior[artist] = (prior[artist] ?? 0) + 1;
      continue;
    }
    counts[artist] = (counts[artist] ?? 0) + 1;
    (titles[artist] ??= {}).add(e.id);
    if (last[artist] == null || last[artist]!.isBefore(e.time)) {
      last[artist] = e.time;
    }
  }
  return <ListeningTrend>[
    for (final a in counts.keys)
      (
        artist: a,
        plays: counts[a]!,
        tracks: titles[a]!.length,
        previous: prior[a] ?? 0,
        last: last[a]!,
      ),
  ]..sort(
    (a, b) => b.plays != a.plays
        ? b.plays.compareTo(a.plays)
        : b.last.compareTo(a.last),
  );
}

extension SenseLearning on SenseController {
  List<ListeningTrend> get trends {
    if (!learning || memory.events.isEmpty) return const [];
    _updateTrends();
    return _trends;
  }

  void _updateTrends() {
    final now = DateTime.now();
    final events = memory.events;
    final key = (events.last, events.length, store.allTracks, _date(now));
    if (_trendKey != key) {
      _trendKey = key;
      final artists = <String, String>{
        for (final e in events) e.id: ?memory.artistFor(e),
      };
      final missing = events
          .where((e) => e.id.startsWith('local:') && !artists.containsKey(e.id))
          .map((e) => e.id)
          .toSet();
      for (final track in store.allTracks) {
        if (missing.isEmpty) break;
        final id = senseTrackId(track);
        if (id != null && missing.remove(id)) artists[id] = track.artist;
      }
      _trends = listeningTrends(events, artists, now);
      final recent = <String>{};
      final start = DateTime(now.year, now.month, now.day - 6);
      _changes = events.reversed
          .where((e) {
            final artist = artists[e.id];
            return !e.time.isBefore(start) &&
                !e.time.isAfter(now) &&
                artist != null &&
                validTaste(artist) &&
                const {
                  'favorite',
                  'playlist',
                  'unfavorite',
                }.contains(e.reason) &&
                recent.add(artist);
          })
          .take(3)
          .map((e) => (time: e.time, artist: artists[e.id]!, reason: e.reason))
          .toList();
    }
  }

  List<({DateTime time, String artist, String reason})> get changes {
    if (!learning || memory.events.isEmpty) return const [];
    _updateTrends();
    return _changes;
  }

  ListeningTrend? get question {
    if (_answered || !learning) return null;
    final known = journal.entries
        .where((n) => !n.tag)
        .map((n) => n.value.toLowerCase())
        .toSet();
    return trends
        .where(
          (a) =>
              a.plays >= 3 &&
              a.tracks >= 2 &&
              !known.contains(a.artist.toLowerCase()) &&
              journal.eligible(TasteNote(a.artist)) &&
              !book.rules.any(
                (r) => r.excludedArtist.toLowerCase() == a.artist.toLowerCase(),
              ),
        )
        .firstOrNull;
  }

  Future<void> answerTrend(
    ListeningTrend trend, {
    required bool? remember,
  }) async {
    if (question != trend) return;
    final note = TasteNote(trend.artist, locked: true);
    if (remember == true) {
      await journal.edit(null, note);
    } else if (remember == false) {
      _sessionNote = note;
    }
    if (_disposed) return;
    _answered = true;
    _emit();
  }

  void _forgetTrends() {
    _trendKey = null;
    _trends = const [];
    _changes = const [];
    _answered = false;
    _followUp?.cancel();
    _followUp = null;
    _recentSongs.clear();
    _pendingQuestion = null;
    _snoozed = _deferred = false;
    _playsSinceQuestion = _skipCount = _turn = 0;
    interactions.answers.removeWhere((a) => a.scope == LearningScope.session);
    _sessionNote = null;
    _lastPulse = null;
    pulse.value = null;
  }
}
