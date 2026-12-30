import 'dart:async';
import 'dart:io';

import 'accounts.dart';
import 'cloud_library.dart';
import 'cloud_playback.dart';
import 'collection_store.dart';
import 'library.dart';
import 'playlist_match.dart';
import 'sources.dart' show PluginQuery;
import 'unified_music.dart';
import 'version_choice.dart';

enum TrackConcern {
  outsideLibrary,
  unreadable,
  external,
  disconnected,
  unavailable,
  denied,
  recentFailure,
  replacementUnavailable,
}

typedef FileCheck = Future<bool> Function(String path);

/// A view of one selection. Never writes to a provider, playlist or file.
/// Only a user-requested search can leave the loaded catalog.
class PlaylistSession {
  PlaylistSession(
    this.store,
    this.rows, {
    this.cloud,
    this.playback,
    this.complete = true,
    this.listValid,
    Object? scope,
    FileCheck? checkFile,
  }) : _library = store.allTracks,
       _revision = store.savedRevision,
       _checkFile =
           checkFile ?? (store.library is LocalLibrary ? _readable : null) {
    for (final row in rows.whereType<CloudMusicRow>()) {
      ownerOf(row.source);
    }
    if (complete && scope != null) {
      _scope = Object.hash(
        scope,
        Object.hashAllUnordered(
          _owners.entries.map((e) => Object.hash(e.key, e.value)),
        ),
      );
    }
    _rememberRows(rows);
  }

  final CollectionStore store;
  final CloudLibrary? cloud;
  final CloudPlayback? playback;
  final List<MusicRow> rows;
  final bool complete;
  final bool Function()? listValid;
  int? _scope;
  static final _observations = Expando<Map<int, Set<int>>>();
  ({int added, int gone})? changes;
  final List<Object> _library;
  final int _revision;
  final FileCheck? _checkFile;
  final _owners = <CloudSource, String?>{};
  final _loaded = <String, MusicRow>{};
  Map<String, VersionChoice>? _versionSnapshot;
  final _destinations = <String>{};
  final _unreadable = <String>{};
  final _checked = <String>{};
  final _otherRows = <String, MusicRow>{};
  AccountOperation? _search;
  int _findGeneration = 0;
  bool _closed = false;
  bool _catalogRead = false;

  String? _current(CloudSource source) => playback != null
      ? playback!.historyAccount(source)
      : store.historyAccount?.call(source);

  String? ownerOf(CloudSource source) =>
      _owners.putIfAbsent(source, () => _current(source));

  bool get active =>
      !_closed &&
      (listValid?.call() ?? true) &&
      identical(store.allTracks, _library) &&
      store.savedRevision == _revision &&
      _owners.entries.every((e) => _current(e.key) == e.value);

  void close() {
    _closed = true;
    cancelSearch();
  }

  void cancelSearch() {
    _findGeneration++;
    _search?.cancel();
    _search = null;
  }

  static Future<bool> _readable(String path) async {
    try {
      final stat = await File(path).stat();
      return stat.type == FileSystemEntityType.file && stat.size > 0;
    } on FileSystemException {
      return false;
    }
  }

  void resetChecks() {
    _checked.clear();
    _unreadable.clear();
  }

  void _rememberRows(Iterable<MusicRow> values) {
    for (final row in values) {
      _otherRows.putIfAbsent(row.key, () => row);
      if (store.versions.isEmpty || row is LocalMusicRow) continue;
      final id = savedRowId(row, ownerOf);
      if (id != null) _loaded.putIfAbsent(id, () => row);
    }
  }

  void _includeCatalog() {
    if (_catalogRead) return;
    _catalogRead = true;
    final library = cloud;
    if (library != null) {
      final sources = {
        for (final section in CloudSection.values) ...library.sources(section),
        ...library.catalog.searchSources,
      };
      for (final source in sources) {
        if (ownerOf(source) == null) continue;
        _rememberRows(
          library
              .matchingTracks(source, '')
              .map((i) => CloudMusicRow(source, i)),
        );
      }
    }
    _rememberRows(store.bookmarks);
  }

  TrackConcern? problem(MusicRow row) {
    if (row is LocalMusicRow) {
      if (!store.indexed(row.key)) return TrackConcern.outsideLibrary;
      if (_unreadable.contains(row.key)) return TrackConcern.unreadable;
      return store.recentlyFailed(row) ? TrackConcern.recentFailure : null;
    }
    final remote = row as CloudMusicRow;
    if (remote.item.versionUnavailable) return TrackConcern.unavailable;
    if (playback?.recentlyDenied(row) ?? false) return TrackConcern.denied;
    if (playback?.canQueue(remote) != true) {
      final state = remote.source.state(cloud?.accounts);
      if (state != null &&
          (state.authorized || remote.source.web) &&
          !remote.source.platform.allows('audio.resolve')) {
        return TrackConcern.external;
      }
      return TrackConcern.disconnected;
    }
    return store.recentlyFailed(row) ? TrackConcern.recentFailure : null;
  }

  VersionChoice? choiceFor(MusicRow row) {
    if (store.versions.isEmpty) return null;
    final id = savedRowId(row, ownerOf);
    final choice = store.versions[id];
    if (choice == null || !choice.appliesTo(row, ownerOf)) return null;
    return choice;
  }

  bool _confirmedTarget(MusicRow row) {
    if (store.versions.isEmpty) return false;
    if (!identical(_versionSnapshot, store.versions)) {
      _versionSnapshot = store.versions;
      _destinations
        ..clear()
        ..addAll(
          store.versions.values.where((v) => !v.separate).map((v) => v.target),
        );
    }
    return _destinations.contains(savedRowId(row, ownerOf));
  }

  MusicRow? _target(VersionChoice choice) {
    if (choice.target.startsWith('cloud:')) {
      _includeCatalog();
      if (!_loaded.containsKey(choice.target) && _loaded.isEmpty) {
        // The first choice may have been saved while the window was open.
        for (final row in _otherRows.values.whereType<CloudMusicRow>()) {
          final id = savedRowId(row, ownerOf);
          if (id != null) _loaded[id] = row;
        }
      }
    }
    return choice.resolve(ownerOf, store.trackForId, (id) => _loaded[id]);
  }

  /// A failed override never causes a guessed replacement or a recursive
  /// lookup. If the user's original is still available it remains usable.
  MusicRow? preferred(MusicRow row) {
    final choice = choiceFor(row);
    if (choice == null || choice.separate) return null;
    final target = _target(choice);
    if (target == null || problem(target) != null) return null;
    return target;
  }

  // Only probe actual indexed files in this list and selected substitutes.
  // No probes of stale paths read from a collection file or network grants.
  Future<void> check({
    void Function(int done, int total)? progress,
    bool targetsOnly = false,
  }) async {
    if (_checkFile == null || !active) return;
    final paths = <String>{};
    for (final row in rows) {
      if (!targetsOnly && row is LocalMusicRow && store.indexed(row.key)) {
        paths.add(row.key);
      }
      if (preferred(row) case final LocalMusicRow local) paths.add(local.key);
    }
    await _probe(paths, progress);
  }

  Future<void> _probe(
    Set<String> paths,
    void Function(int, int)? progress,
  ) async {
    final check = _checkFile;
    if (check == null || !active) return;
    final list = paths.difference(_checked).toList();
    var done = 0;
    progress?.call(0, list.length);
    while (done < list.length && active) {
      final part = list.getRange(done, (done + 12).clamp(0, list.length));
      await Future.wait(
        part.map((path) async {
          if (await check(path)) {
            _unreadable.remove(path);
          } else {
            _unreadable.add(path);
          }
          _checked.add(path);
        }),
      );
      done += part.length;
      if (active) progress?.call(done, list.length);
    }
  }

  /// Ordinary play-all honors confirmed choices only. Keep original ordering,
  /// never collapse two unconfirmed editions or suppress a direct retry.
  List<MusicRow> ordinary() {
    final unique = <String>{};
    final result = <MusicRow>[];
    for (final row in rows) {
      final selected = preferred(row) ?? row;
      if (selected is LocalMusicRow && !store.indexed(selected.key)) continue;
      if (unique.add(selected.key)) result.add(selected);
    }
    return result;
  }

  /// Do the identity comparison on a worker for large lists. Never send the
  /// session, store, file checks, account clients or view to the worker.
  Future<PlaylistReport?> scanReport() async {
    if (!active) return null;
    final versions = store.versions;
    List<List<int>>? groups;
    if (rows.length >= playlistWorkerThreshold) {
      final worker = PlaylistWorkerRows();
      final items = [
        for (final row in rows)
          if (choiceFor(row) == null) worker.copy(row),
      ];
      groups = await groupLargePlaylist(items);
    }
    if (!active || !identical(store.versions, versions)) return null;
    final result = _resolve(groups: groups);
    if (result.attention.isNotEmpty) await _suggestRepairs(result);
    if (!active || !identical(versions, store.versions)) return null;
    _compare(result);
    return result;
  }

  /// Only compare complete checks of the same list, filter and account in this
  /// running app. No titles, paths, queries or failure logs are persisted.
  void _compare(PlaylistReport report) {
    final scope = _scope;
    if (scope == null) return;
    final recent = (_observations[store] ??= {});
    final previous = recent.remove(scope);
    final seen = <int>{};
    for (final items in [report.attention, report.duplicates]) {
      for (final issue in items) {
        final digest = Object.hash(
          issue.concern,
          Object.hashAllUnordered(issue.members.map((r) => r.key)),
          issue.suggested?.key,
        );
        seen.add(digest);
        if (previous != null && !previous.contains(digest)) {
          issue.newIssue = true;
        }
      }
      if (previous != null && items.any((i) => i.newIssue)) {
        final newer = items.where((i) => i.newIssue).toList();
        items.removeWhere((i) => i.newIssue);
        items.insertAll(0, newer);
      }
    }
    changes = previous == null
        ? null
        : (
            added: seen.difference(previous).length,
            gone: previous.difference(seen).length,
          );
    if (recent.length >= 12) recent.remove(recent.keys.first);
    recent[scope] = seen;
  }

  Iterable<MusicRow> _candidates() sync* {
    final seen = <String>{};
    // A manual online search can add entries during an asynchronous scan.
    for (final other in _otherRows.values.toList(growable: false)) {
      if (seen.add(other.key)) yield other;
    }
    for (final track in store.allTracks) {
      if (seen.add(track.path)) yield LocalMusicRow(track);
    }
  }

  /// Find close copies for missing tracks in one catalog pass, not one full
  /// library search per issue. Probe only the top few plausible local files.
  Future<void> _suggestRepairs(PlaylistReport result) async {
    final wanted = <(String, String, String), List<int>>{};
    final options = <int, List<MusicRow>>{};
    for (final (index, issue) in result.attention.indexed) {
      if (issue.choice != null ||
          issue.suggested != null ||
          issue.concern == TrackConcern.disconnected ||
          issue.concern == TrackConcern.external) {
        continue;
      }
      final key = RecordingInfo.of(issue.original).key;
      if (key != null) (wanted[key] ??= []).add(index);
    }
    if (wanted.isEmpty) return;
    _includeCatalog();
    final watch = Stopwatch()..start();
    var count = 0;
    for (final candidate in _candidates()) {
      if (++count % 192 == 0 && watch.elapsedMilliseconds >= 5) {
        await Future<void>.delayed(Duration.zero);
        if (!active) return;
        watch.reset();
      }
      final matches = wanted[RecordingInfo.of(candidate).key];
      if (matches == null ||
          problem(candidate) != null ||
          choiceFor(candidate)?.separate == true) {
        continue;
      }
      for (final index in matches) {
        final row = result.attention[index].original;
        final best = options[index] ??= [];
        if (best.length >= 4 ||
            versionMatchScore(row, candidate) != 100 ||
            !canChoose(row, candidate)) {
          continue;
        }
        best.add(candidate);
      }
    }
    await _probe({
      for (final list in options.values)
        for (final local in list.whereType<LocalMusicRow>()) local.key,
    }, null);
    if (!active) return;
    for (final entry in options.entries) {
      final issue = result.attention[entry.key];
      final best = _preferredMember(entry.value);
      if (best == null) continue;
      result.attention[entry.key] = VersionIssue(
        issue.members,
        best,
        concern: issue.concern,
      );
    }
  }

  PlaylistReport report() => _resolve();

  /// Rotation groups the playable versions itself. Skip a second full pass
  /// over the originals and avoid allocating review cards behind the player.
  PlaylistReport plan() => _resolve(forPlayback: true);

  PlaylistReport _resolve({bool forPlayback = false, List<List<int>>? groups}) {
    final saved = <VersionIssue>[],
        attention = <VersionIssue>[],
        duplicates = <VersionIssue>[];
    final unmatched = <MusicRow>[];
    final planned = <String, MusicRow>{};
    final independent = <String>{};
    final redirects = <String, List<MusicRow>>{};
    var unavailable = 0;
    for (final row in rows) {
      final choice = choiceFor(row);
      final selected = choice == null || choice.separate
          ? null
          : preferred(row);
      final issue = problem(row);
      final broken = choice != null && !choice.separate && selected == null;
      if (choice != null) {
        if (choice.separate) independent.add(row.key);
        if (!forPlayback) {
          final entry = VersionIssue(
            [row],
            selected,
            choice: choice,
            concern: broken
                ? TrackConcern.replacementUnavailable
                : selected == null
                ? issue
                : null,
          );
          (entry.concern != null ? attention : saved).add(entry);
        }
      } else if (!forPlayback) {
        unmatched.add(row);
      }
      if (selected != null || issue == null) {
        final picked = selected ?? row;
        planned.putIfAbsent(picked.key, () => picked);
        if (selected != null) {
          (redirects[picked.key] ??= []).add(row);
        }
      } else {
        unavailable++;
      }
    }

    for (final indices
        in groups ?? recordingGroups(unmatched, manualReview: true)) {
      final members = [for (final i in indices) unmatched[i]];
      final broken = members.where((row) => problem(row) != null).toList();
      if (members.length == 1 && broken.isEmpty) continue;
      final best = members.any((r) => r.lengthMs == 0)
          ? null
          : _preferredMember(members);
      if (broken.isNotEmpty) {
        // Problems are individually recoverable even if all versions failed.
        for (final row in broken) {
          attention.add(VersionIssue([row], best, concern: problem(row)));
        }
        members.removeWhere((r) => problem(r) != null);
      }
      if (members.length > 1) {
        duplicates.add(
          VersionIssue(
            members,
            members.any((r) => r.lengthMs == 0) ? null : best,
          ),
        );
      }
    }
    return PlaylistReport(
      attention: attention,
      duplicates: duplicates,
      saved: saved,
      playable: planned.values.toList(),
      separate: independent,
      aliases: redirects,
      unavailable: unavailable,
    );
  }

  MusicRow? _preferredMember(List<MusicRow> members) {
    final ready = members.where((r) => problem(r) == null);
    return ready.where(_confirmedTarget).firstOrNull ??
        ready.whereType<LocalMusicRow>().firstOrNull ??
        ready.firstOrNull;
  }

  /// Limit the work and the file probes to the best matching candidates.
  /// For a missing file an explicit text search may intentionally change
  /// title or credits. Those results are never linked automatically.
  Future<List<MusicRow>> alternatives(MusicRow row, {String? query}) async {
    _includeCatalog();
    final generation = ++_findGeneration;
    final q = query?.trim().toLowerCase() ?? '';
    final terms = q.split(RegExp(r'\s+'));
    final scored = <(MusicRow, int)>[];
    final wanted = RecordingInfo.of(row);
    final stopwatch = Stopwatch()..start();
    var count = 0;
    for (final other in _candidates()) {
      if (++count % 200 == 0 && stopwatch.elapsedMilliseconds >= 6) {
        await Future<void>.delayed(Duration.zero);
        if (!active || generation != _findGeneration) return const [];
        stopwatch.reset();
      }
      if (other.key == row.key || problem(other) != null) continue;
      if (q.isNotEmpty) {
        final label = '${other.title} ${other.artist} ${other.albumName}'
            .toLowerCase();
        if (!terms.every(label.contains)) continue;
      } else if (wanted.hasCredit &&
          wanted.title != RecordingInfo.of(other).title) {
        continue;
      }
      final score = versionMatchScore(row, other);
      if (q.isEmpty && score <= 0) continue;
      if (q.isEmpty && choiceFor(other)?.separate == true) continue;
      if (savedRowId(row, ownerOf) != null && !canChoose(row, other)) continue;
      scored.add((other, score + (other is LocalMusicRow ? 1 : 0)));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final best = scored.take(40).map((s) => s.$1).toList();
    await _probe(
      best.whereType<LocalMusicRow>().map((r) => r.key).toSet(),
      null,
    );
    if (!active) return const [];
    return best.where((other) => problem(other) == null).take(20).toList();
  }

  List<CloudSource> get searchable => [
    for (final s in cloud?.catalog.searchSources ?? const <CloudSource>[])
      if (s.platform is AccountPlatform &&
          ownerOf(s) != null &&
          cloud!.catalog.supportsSearch(s, artists: false))
        s,
  ];

  /// Explicit and per track. No user query, audio or catalog is sent to AI.
  Future<({int failed, int returned})> search(String query) async {
    cancelSearch();
    final catalog = cloud?.catalog;
    final term = query.trim();
    final sources = searchable;
    if (catalog == null ||
        sources.isEmpty ||
        term.isEmpty ||
        term.length > 100 ||
        !active) {
      return (failed: 0, returned: 0);
    }
    final cancel = _search = AccountOperation();
    var failed = 0, returned = 0;
    await Future.wait(
      sources.map((source) async {
        try {
          final page = await catalog
              .query(
                source,
                PluginQuery.search,
                offset: 0,
                query: term,
                limit: 20,
                cancellation: cancel,
              )
              .timeout(const Duration(seconds: 15));
          if (!active || _search != cancel) return;
          _rememberRows(page.items.map((item) => CloudMusicRow(source, item)));
          returned += page.items.length;
        } catch (_) {
          failed++;
        }
      }),
    );
    if (_search == cancel) cancelSearch();
    return (failed: failed, returned: returned);
  }

  bool canChoose(MusicRow from, MusicRow to) {
    if (problem(to) != null) return false;
    final next = choiceFor(to);
    if (from.key != to.key &&
        (_confirmedTarget(from) || next != null && !next.separate)) {
      return false;
    }
    return VersionChoice.choose(from, to, ownerOf) != null;
  }

  /// null means forget. All edits in one user confirmation form one write.
  Future<bool> commit(
    Map<MusicRow, MusicRow?> edits,
    Map<String, VersionChoice> expected,
  ) async {
    if (!active || !identical(expected, store.versions)) return false;
    // A removable drive may have disappeared while the user was comparing
    // versions. Recheck only selected, indexed destinations before writing.
    if (_checkFile != null) {
      final paths = <String>{};
      for (final local in edits.values.whereType<LocalMusicRow>()) {
        if (!store.indexed(local.key)) return false;
        paths.add(local.key);
      }
      if (paths.isNotEmpty) {
        _checked.removeAll(paths);
        await _probe(paths, null);
        if (!active || !identical(expected, store.versions)) return false;
      }
    }
    final changes = <String, VersionChoice?>{};
    for (final entry in edits.entries) {
      final to = entry.value;
      final from = entry.key;
      final id = savedRowId(from, ownerOf);
      if (id == null) return false;
      if (to == null) {
        changes[id] = null;
      } else {
        if (!canChoose(from, to)) return false;
        changes[id] = VersionChoice.choose(from, to, ownerOf)!;
      }
    }
    return store.updateVersions(expected, changes, active: () => active);
  }
}

class VersionIssue {
  VersionIssue(this.members, this.suggested, {this.concern, this.choice});
  bool newIssue = false;
  bool get needsReview =>
      members.length > 1 && members.any((member) => member.lengthMs == 0);
  final List<MusicRow> members;
  final MusicRow? suggested;
  final TrackConcern? concern;
  final VersionChoice? choice;
  MusicRow get original => members.first;
}

class PlaylistReport {
  const PlaylistReport({
    required this.attention,
    required this.duplicates,
    required this.saved,
    required this.playable,
    required this.separate,
    required this.aliases,
    required this.unavailable,
  });
  final List<VersionIssue> attention, duplicates, saved;
  final List<MusicRow> playable;
  final Set<String> separate;
  final Map<String, List<MusicRow>> aliases;
  final int unavailable;
}
