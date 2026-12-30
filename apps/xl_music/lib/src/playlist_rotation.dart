import 'dart:collection';
import 'dart:isolate';
import 'dart:math';

import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'cloud_library.dart';
import 'collection_store.dart';
import 'playback.dart';
import 'playlist_health.dart';
import 'playlist_match.dart';
import 'sense/evidence.dart';
import 'sense/models.dart';
import 'unified_music.dart';
import 'version_choice.dart';

/// A single pass over this list, never a search or an AI request. Indices
/// refer to the input so queue edits can retain the exact occurrence.
class Rotation {
  const Rotation(
    this.order,
    this.folded,
    this.recent,
    this.forgotten,
    this.skipped,
  );
  final List<int> order;
  final int folded, recent, forgotten, skipped;
}

class _Evidence {
  DateTime? lastPlay;
  final daysSkipped = <int>{};
  int choices = 0;
}

typedef _Pick = ({int index, String artist, int rank, double score});

Rotation rotateRecordings(
  List<MusicRow> rows, {
  required List<SenseEvent> events,
  required OwnerOf ownerOf,
  required DateTime now,
  required Random random,
  Map<String, List<MusicRow>> aliases = const {},
  Set<String> separate = const {},
  Iterable<MusicRow> protected = const [],
  Map<String, int> artistPreferences = const {},
  bool preferLocal = false,
}) {
  final week = listeningWeekStart(now);
  final old = now.subtract(const Duration(days: 30));
  final history = <String, _Evidence>{};
  for (final event in events) {
    if (!inLearningWindow(event, now)) continue;
    if (event.isPlay) {
      final e = history.putIfAbsent(event.id, _Evidence.new);
      if (e.lastPlay == null || event.time.isAfter(e.lastPlay!)) {
        e.lastPlay = event.time;
      }
      if (event.direct) e.choices++;
    } else if (event.reason == 'skip' && !event.time.isBefore(week)) {
      history
          .putIfAbsent(event.id, _Evidence.new)
          .daysSkipped
          .add(listeningDay(event.time));
    }
  }

  // Do not put the current song or a manual insert into the automatic tail
  // again. Also respect user-confirmed keep-separate decisions.
  final reserved = <String>{};
  final reservedLengths =
      <(String, String, String), SplayTreeMap<int, RecordingInfo>>{};
  String previous = '';
  for (final row in protected) {
    reserved.add(row.key);
    final info = RecordingInfo.of(row);
    previous = info.artist;
    if (!separate.contains(row.key) && info.key != null) {
      (reservedLengths[info.key!] ??= SplayTreeMap())[info.ms] = info;
    }
  }
  bool held(MusicRow row) {
    if (separate.contains(row.key)) return false;
    final info = RecordingInfo.of(row);
    if (info.key == null) return false;
    final lengths = reservedLengths[info.key];
    if (lengths == null) return false;
    if (lengths.containsKey(info.ms)) return true;
    final lower = lengths.lastKeyBefore(info.ms);
    final higher = lengths.firstKeyAfter(info.ms);
    return lower != null && info.near(lengths[lower]!) ||
        higher != null && info.near(lengths[higher]!);
  }

  // A confirmed target always wins, including when its original occurs first
  // in a mixed queue or has very different metadata. Never substitute missing
  // queue entries with a new file here.
  final omitted = {
    for (final list in aliases.values)
      for (final origin in list) origin.key,
    // Remove near matches to the current song and Play Next individually.
    // Grouping first would let one borderline copy suppress an entire group
    // even when its longest version falls outside the duration tolerance.
    if (reservedLengths.isNotEmpty)
      for (final row in rows)
        if (held(row)) row.key,
  };
  final candidates = <_Pick>[];
  final claimed = {...reserved};
  var recent = 0, forgotten = 0, skipped = 0;
  for (final group in recordingGroups(
    rows,
    separate: separate,
    omit: omitted,
  )) {
    final index =
        group.where((i) => aliases.containsKey(rows[i].key)).firstOrNull ??
        (preferLocal
            ? group.where((i) => rows[i] is LocalMusicRow).firstOrNull
            : null) ??
        group.first;
    final row = rows[index];
    final info = RecordingInfo.of(row);
    final members = [
      for (final i in group) ...[rows[i], ...?aliases[rows[i].key]],
    ];
    if (members.any((m) => claimed.contains(m.key)) ||
        group.any((i) => aliases[rows[i].key]?.any(held) ?? false)) {
      continue;
    }
    claimed.addAll(members.map((m) => m.key));
    DateTime? last;
    var choices = 0;
    final skips = <int>{};
    if (history.isNotEmpty) {
      for (final member in members) {
        final evidence = history[savedRowId(member, ownerOf)];
        if (evidence == null) continue;
        final date = evidence.lastPlay;
        if (date != null && (last == null || date.isAfter(last))) last = date;
        choices += evidence.choices;
        skips.addAll(evidence.daysSkipped);
      }
    }
    final isRecent = last != null && !last.isBefore(week);
    final isOld = last != null && last.isBefore(old);
    final cool = skips.length >= skipDaysForCooldown;
    if (isRecent) recent++;
    if (isOld) forgotten++;
    if (cool) skipped++;
    // Age always wins over affinity. A missing record is unknown, not proof
    // the listener has never heard this work. Vary ties across invocations.
    final rank = cool
        ? 3
        : isRecent
        ? 2
        : last == null || isOld
        ? 0
        : 1;
    final affinity = artistPreferences[row.artist.trim().toLowerCase()] ?? 0;
    final age = last == null ? 0 : now.difference(last).inDays;
    final score =
        random.nextDouble() +
        (rank == 1 || rank == 2 ? age * .18 : 0) +
        min(choices, 3) * .07 +
        affinity.clamp(-1, 1) * .35;
    candidates.add((
      index: index,
      artist: info.artist,
      rank: rank,
      score: score,
    ));
  }

  final order = <int>[];
  // Schedule the largest remaining artist bucket first while holding out the
  // last artist. Round-robin alone can use up all singleton artists early and
  // leave an avoidable wall of tracks by the same artist at the end.
  candidates.sort((a, b) => b.score.compareTo(a.score));
  for (var rank = 0; rank <= 3; rank++) {
    final byArtist = <String, Queue<_Pick>>{};
    for (final pick in candidates) {
      if (pick.rank != rank) continue;
      (byArtist[pick.artist] ??= Queue()).add(pick);
    }
    final artists = SplayTreeSet<String>((a, b) {
      if (a == b) return 0;
      final x = byArtist[a]!, y = byArtist[b]!;
      final size = y.length.compareTo(x.length);
      if (size != 0) return size;
      final preference = y.first.score.compareTo(x.first.score);
      return preference != 0 ? preference : a.compareTo(b);
    })..addAll(byArtist.keys);
    while (artists.isNotEmpty) {
      final top = artists.first;
      if (top == previous && artists.length > 1) {
        artists.remove(top);
        previous = artists.first;
        artists.add(top);
      } else {
        previous = top;
      }
      artists.remove(previous);
      final songs = byArtist[previous]!;
      order.add(songs.removeFirst().index);
      if (songs.isNotEmpty) artists.add(previous);
    }
  }
  return Rotation(
    order,
    rows.length - order.length,
    recent,
    forgotten,
    skipped,
  );
}

/// A snapshot expires if the user changes playback, clears history or changes
/// accounts while a file check or platform operation is in flight.
class RotationRequest {
  RotationRequest(this.store, {Random? random, DateTime? now})
    : snapshot = store.deck.tracks,
      anchor = store.deck.index,
      _mode = store.deck.mode,
      _playing = store.deck.playing,
      _generation = store.historyGeneration,
      _choices = store.versions,
      now = now ?? DateTime.now(),
      random = random ?? Random();
  final CollectionStore store;
  final List<LibraryTrack> snapshot;
  final int anchor;
  final PlayMode _mode;
  final bool _playing;
  final int? _generation;
  final Map<String, VersionChoice> _choices;
  final Random random;
  final DateTime now;
  Deck get deck => store.deck;
  bool get active =>
      identical(deck.tracks, snapshot) &&
      deck.index == anchor &&
      deck.mode == _mode &&
      _playing == deck.playing &&
      store.historyGeneration == _generation &&
      identical(store.versions, _choices);
  late final bool continuing =
      deck.current != null &&
      (_playing ||
          deck.pendingPositions.isNotEmpty ||
          deck.position.value > Duration.zero &&
              (deck.duration == Duration.zero ||
                  deck.position.value < deck.duration));
  List<SenseEvent> get _plays =>
      _generation == null ? const [] : store.readListens?.call() ?? const [];

  Future<Rotation> collection(PlaylistSession session, PlaylistReport report) {
    return _arrange(
      report.playable,
      ownerOf: session.ownerOf,
      aliases: report.aliases,
      separate: report.separate,
      preferLocal: true,
      protected: [
        if (continuing) ...[
          ?musicRowOf(snapshot[anchor]),
          for (final i in deck.pendingPositions) ?musicRowOf(snapshot[i]),
        ],
      ],
    );
  }

  Future<Rotation> _arrange(
    List<MusicRow> rows, {
    required OwnerOf ownerOf,
    required Map<String, List<MusicRow>> aliases,
    required List<MusicRow> protected,
    required Set<String> separate,
    bool preferLocal = false,
    bool preserveMembership = false,
  }) async {
    final events = _plays;
    if (_choices.isNotEmpty && !preserveMembership) {
      separate = {...separate};
      aliases = {
        for (final e in aliases.entries) e.key: [...e.value],
      };
      _linkPresentChoices(
        rows.followedBy(protected),
        ownerOf,
        aliases,
        separate,
        events,
      );
    }
    final preferences =
        store.rotationPreferences?.call() ?? const <String, int>{};
    if (rows.length + protected.length < playlistWorkerThreshold &&
        events.length < 2000) {
      return rotateRecordings(
        rows,
        events: events,
        ownerOf: ownerOf,
        now: now,
        random: random,
        protected: protected,
        separate: separate,
        aliases: aliases,
        preferLocal: preferLocal,
        artistPreferences: preferences,
      );
    }
    final worker = PlaylistWorkerRows();
    final items = rows.map(worker.copy).toList();
    final held = protected.map(worker.copy).toList();
    final links = aliases.map(
      (k, v) => MapEntry(k, v.map(worker.copy).toList()),
    );
    return _background(
      items,
      events.toList(),
      worker.owners(ownerOf),
      now,
      random.nextInt(1 << 31),
      held,
      separate,
      links,
      preferLocal,
      preferences,
    );
  }

  // A song playing from list A can be an explicitly linked copy of a track
  // in list B even when their tags differ. Only add evidence to existing
  // candidates. Never introduce a new item or infer a missing cloud identity.
  void _linkPresentChoices(
    Iterable<MusicRow> rows,
    OwnerOf owner,
    Map<String, List<MusicRow>> aliases,
    Set<String> separate,
    List<SenseEvent> events,
  ) {
    final byId = <String, MusicRow>{};
    for (final row in rows) {
      final id = savedRowId(row, owner);
      if (id != null) byId[id] = row;
    }
    final linked = {
      for (final group in aliases.values)
        for (final original in group) original.key,
    };
    final heard = {
      for (final event in events)
        if (_choices.containsKey(event.id)) event.id,
    };
    for (final choice in _choices.values) {
      final target = byId[choice.target];
      if (target == null) continue;
      if (choice.separate) {
        if (choice.appliesTo(target, owner)) separate.add(target.key);
        continue;
      }
      var original = byId[choice.origin];
      if (original == null &&
          choice.origin.startsWith('local:') &&
          heard.contains(choice.origin)) {
        final track = store.trackForId(choice.origin);
        if (track != null) original = LocalMusicRow(track);
      }
      if (original == null ||
          linked.contains(original.key) ||
          !choice.appliesTo(original, owner) ||
          choice.resolve(owner, store.trackForId, (id) => byId[id]) == null) {
        continue;
      }
      (aliases[target.key] ??= []).add(original);
    }
  }

  static Future<Rotation> _background(
    List<MusicRow> rows,
    List<SenseEvent> events,
    Map<CloudSource, String?> owners,
    DateTime now,
    int seed,
    List<MusicRow> protected,
    Set<String> separate,
    Map<String, List<MusicRow>> aliases,
    bool preferLocal,
    Map<String, int> artistPreferences,
  ) => Isolate.run(
    () => rotateRecordings(
      rows,
      events: events,
      ownerOf: (s) => owners[s],
      now: now,
      random: Random(seed),
      protected: protected,
      separate: separate,
      aliases: aliases,
      preferLocal: preferLocal,
      artistPreferences: artistPreferences,
    ),
    debugName: 'playlist-rotation',
  );

  Future<UpcomingEdit?> schedule(
    PlaylistSession session,
    List<MusicRow> picks,
  ) async {
    bool valid() => active && session.active;
    if (!valid() || picks.isEmpty) return null;
    final player = session.playback;
    if (continuing) {
      if (player != null) {
        return player.scheduleRows(
          picks,
          snapshot: snapshot,
          anchor: anchor,
          stillValid: valid,
        );
      }
      return deck.reviseUpcoming(
        snapshot: snapshot,
        anchor: anchor,
        add: picks.whereType<LocalMusicRow>().map((r) => r.track).toList(),
        stillValid: valid,
      );
    }
    if (player != null) {
      await player.playRows(picks, 0, pickedTrack: false, sequential: true);
    } else {
      await deck.openQueue(
        picks.whereType<LocalMusicRow>().map((r) => r.track).toList(),
        0,
        mode: PlayMode.sequential,
      );
    }
    return null;
  }

  /// Only the last pass, never its queue prefix or manual Play Next entries.
  /// Reordering uses the same handles, not new grants or a platform search.
  Future<bool> shuffleAgain(PlaylistPass pass) async {
    if (!active ||
        store.currentPass != pass ||
        !pass.finished ||
        deck.playing) {
      return false;
    }
    final rows = <MusicRow>[];
    final held = snapshot.sublist(pass.start);
    String? owner(CloudSource s) => store.historyAccount?.call(s);
    bool currentOwners() => held.whereType<TransientTrack>().every(
      (t) =>
          t.musicRow != null && owner(t.musicRow!.source) == t.historyAccount,
    );
    if (!currentOwners()) return false;
    for (final track in held) {
      final row = musicRowOf(track);
      if (row == null) return false;
      rows.add(row);
    }
    final result = await _arrange(
      rows,
      ownerOf: owner,
      protected: const [],
      aliases: const {},
      separate: {for (final row in rows) row.key},
      preserveMembership: true,
    );
    if (!active ||
        store.currentPass != pass ||
        !pass.finished ||
        !currentOwners() ||
        result.order.isEmpty) {
      return false;
    }
    final ordered = [for (final i in result.order) held[i]];
    if (ordered.length > 1 && ordered.first == deck.current) {
      ordered.add(ordered.removeAt(0));
    }
    await deck.openQueue(ordered, 0, mode: PlayMode.sequential);
    if (deck.tracks.length != ordered.length ||
        !identical(deck.tracks.first, ordered.first)) {
      return false;
    }
    store.markPass(
      count: ordered.length,
      recent: result.recent,
      folded: result.folded,
      forgotten: result.forgotten,
    );
    return true;
  }

  Future<({UpcomingEdit? edit, Rotation result})> tidyQueue() async {
    final pinned = deck.pendingPositions.toSet();
    final indices = <int>[];
    final rows = <MusicRow>[], protected = <MusicRow>[];
    String? owner(CloudSource s) => store.historyAccount?.call(s);
    for (final (i, track) in snapshot.indexed) {
      final row = musicRowOf(track);
      if (row == null) continue;
      if (track is TransientTrack &&
          owner((row as CloudMusicRow).source) != track.historyAccount) {
        // Wait for the playback owner to revoke its handles rather than
        // silently dropping a foreign entry from a mixed queue.
        return (edit: null, result: const Rotation([], 0, 0, 0, 0));
      }
      if (i <= anchor || pinned.contains(i)) {
        protected.add(row);
      } else {
        indices.add(i);
        rows.add(row);
      }
    }
    final result = await _arrange(
      rows,
      ownerOf: owner,
      separate: const {},
      protected: protected,
      aliases: const {},
    );
    // Preserve opaque entries rather than guessing which recording they are.
    final keep = [
      for (final i in result.order) indices[i],
      for (var i = anchor + 1; i < snapshot.length; i++)
        if (!pinned.contains(i) && musicRowOf(snapshot[i]) == null) i,
    ];
    if (!active || keep.isEmpty && pinned.isEmpty && indices.isEmpty) {
      return (edit: null, result: result);
    }
    final edit = await deck.reviseUpcoming(
      snapshot: snapshot,
      anchor: anchor,
      keep: keep,
      stillValid: () => active,
    );
    if (edit != null && keep.length == result.order.length) {
      store.markPass(
        count: keep.length,
        recent: result.recent,
        folded: result.folded,
        forgotten: result.forgotten,
      );
    }
    return (edit: edit, result: result);
  }
}
