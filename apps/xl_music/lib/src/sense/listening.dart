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
  final start = listeningWeekStart(now);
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
  Map<String, int> _availablePlatformDays(
    List<SenseSong> songs,
    SenseIntent intent,
    List<TasteNote> notes,
  ) {
    if (!learning || !memory.platformLearning) return const {};
    final days = Map.of(memory.week.platformDays);
    if (days.isEmpty) return days;
    // A song correction must not leak back as an artist recommendation
    // through an aggregate that no longer has song identifiers.
    final isolated = _isolatedSongs;
    final blocked = {
      for (final n in notes)
        if (!n.tag) n.value.trim().toLowerCase(),
      for (final rule in [intent, ...book.rules])
        if (rule.scene.isEmpty || rule.scene == intent.scene)
          rule.excludedArtist.trim().toLowerCase(),
      if (isolated.isNotEmpty) ...[
        for (final s in songs)
          if (s.trackOnly) s.artist.trim().toLowerCase(),
        for (final e in memory.events)
          if (isolated.contains(e.id))
            ?memory.artistFor(e)?.trim().toLowerCase(),
      ],
    };
    days.removeWhere(
      (name, _) =>
          blocked.contains(name.toLowerCase()) ||
          !journal.eligible(TasteNote(name)),
    );
    return days;
  }

  List<ListeningTrend> get trends {
    if (!learning || memory.events.isEmpty) return const [];
    _updateTrends();
    return _trends;
  }

  List<ListeningTrend> get _intentional {
    if (!learning || memory.events.isEmpty) return const [];
    _updateTrends();
    return _deliberateTrends;
  }

  void _updateTrends() {
    final now = DateTime.now();
    final events = memory.events;
    final key = (
      events,
      store.allTracks,
      _date(now),
      Object.hashAll(interactions.current),
    );
    if (_trendKey != key) {
      _trendKey = key;
      final artists = <String, String>{
        for (final e in events) e.id: ?memory.artistFor(e),
      };
      final missing = events
          .where((e) => e.id.startsWith('local:') && !artists.containsKey(e.id))
          .map((e) => e.id)
          .toSet();
      for (final id in missing) {
        final track = _localTracks[id];
        if (track != null) artists[id] = track.artist;
      }
      _trends = listeningTrends(events, artists, now);
      final isolated = _isolatedSongs;
      _deliberateTrends = listeningTrends(
        [
          for (final e in events)
            if (e.direct && e.isPlay && !isolated.contains(e.id)) e,
        ],
        artists,
        now,
      );
      final recent = <String>{};
      final start = listeningWeekStart(now);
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
    return _intentional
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
    _deliberateTrends = const [];
    _changes = const [];
    _answered = false;
    _followUp?.cancel();
    _followUp = null;
    _pendingQuestion = null;
    _snoozed = _deferred = false;
    _playsSinceQuestion = 0;
    _questionProgress = null;
    interactions.answers.removeWhere((a) => a.scope == LearningScope.session);
    _sessionNote = null;
    _lastPulse = null;
    pulse.value = null;
  }
}
