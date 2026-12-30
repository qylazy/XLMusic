import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../collection_store.dart';
import '../playback.dart';
import 'evidence.dart';
import 'models.dart';
import 'journal.dart' show validTaste;
import 'recommend.dart' show senseScenes, sensePeriods, sensePeriod, senseWork;
import 'storage.dart';

const _retention = senseRetention;
const _maxEvents = 8192;
const _weights = <String, double>{
  'favorite': 8,
  'unfavorite': -3,
  'playlist': 5,
  'skip': -2,
  'completed': 2,
  'listen': 1,
};

/// A bounded, session-only explanation of a decision. No original file path,
/// online URL or account identifier is retained in the inspector.
typedef SenseDecision = ({
  String id,
  DateTime time,
  String reason,
  String outcome,
  int? heardMs,
  bool seeked,
  bool recommended,
});
typedef SenseSample = ({
  String id,
  int heardMs,
  int advances,
  bool seeked,
  bool recommended,
  bool automatic,
  bool playing,
  String scene,
});

/// The two sources retain different units. Platform buckets cannot be
/// converted into tracks, total plays or listening time.
typedef ListeningWeek = ({
  int localPicks,
  int localAutomatic,
  int localRecommended,
  int localUnknown,
  int localSkipped,
  Map<String, int> platformDays,
});

/// Local, opt-in evidence. The controller owns collection callbacks for the
/// lifetime of one player. Only completed interactions leave the sampler.
final class SenseMemory extends ChangeNotifier {
  SenseMemory(
    Directory? root,
    this._deck,
    this._collections, {
    DateTime Function()? now,
    Duration Function()? elapsed,
  }) : _path = root == null ? null : p.join(root.path, 'sense-memory.json'),
       _now = now ?? DateTime.now,
       _elapsed = elapsed ?? _stopwatch() {
    _collections.onHistoryCleared = clear;
    _collections.readListens = _collectionListens;
    _history = _collections.historyGeneration;
    _collections.addListener(_historyChanged);
    _ends = _deck.ends.listen(_onEnd);
    _deck.addListener(_onState);
    _deck.position.addListener(_onPosition);
  }

  static Duration Function() _stopwatch() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final String? _path;
  final Deck _deck;
  final CollectionStore _collections;
  final DateTime Function() _now;
  final Duration Function() _elapsed;
  late final StreamSubscription<PlaybackEnd> _ends;
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  bool _disposed = false;
  bool _loaded = false;
  bool _enabled = false;
  bool _alwaysAllowSearch = false;
  bool _platformLearning = false;
  bool get platformLearning => _platformLearning;
  // Only daily artist aggregates survive logout when explicitly enabled.
  final _totals = <(String, String, String, String), int>{};
  // Store only daily breadth (one or at least two works) and the gap
  // between days when we actually observed two different works in memory.
  // Never persist a cloud song, title or fingerprint here.
  final _firstWork = <(String, String, String), String>{};
  // Only reverse points actually contributed in this consent period.
  var _platformPoints = Expando<({int points, String? work})>();
  Map<(String, String, String, String), int> get totals =>
      Map.unmodifiable(_totals);
  bool get hasPlatformSummaries => _totals.isNotEmpty;

  /// A later “just this song” answer can withdraw evidence already counted
  /// during this session. Rebuild only the affected day/artist/scope from
  /// known, still eligible works. Leave raw observations intact for undo.
  Map<(String, String, String, String), int> preferenceTotals(
    Set<String> isolated,
  ) {
    if (_totals.isEmpty || !isolated.any((id) => id.startsWith('cloud:'))) {
      return totals;
    }
    final removed = <(String, String, String, String), Set<String>>{};
    final retained = <(String, String, String, String), Set<String>>{};
    final withdrawn = <(String, String)>{};
    for (final event in events) {
      final work = _platformPoints[event]?.work;
      final artist = _artists[event];
      if (work == null || artist == null) continue;
      final day = event.time.toLocal().toIso8601String().substring(0, 10);
      final hide = isolated.contains(event.id);
      if (hide) withdrawn.add((day, artist));
      final target = hide ? removed : retained;
      for (final key in [
        (day, artist, listeningScope(event), 'chosen'),
        (day, artist, '', 'breadth'),
      ]) {
        if (_totals.containsKey(key)) (target[key] ??= {}).add(work);
      }
    }
    if (withdrawn.isEmpty) return totals;
    final adjusted = Map.of(_totals);
    // A summary cannot tell which song supplied a comparison. Conservatively
    // set it aside when either day's artist evidence has been withdrawn.
    adjusted.removeWhere(
      (key, gap) =>
          key.$4 == 'differentWork' &&
          (withdrawn.contains((key.$1, key.$2)) ||
              withdrawn.contains((comparedDay(key.$1, gap) ?? '', key.$2))),
    );
    for (final entry in removed.entries) {
      final other = retained[entry.key]?.difference(entry.value).length ?? 0;
      if (other == 0 || entry.key.$4 == 'breadth' && other < 2) {
        adjusted.remove(entry.key);
      } else {
        adjusted[entry.key] = math.min(other, _totals[entry.key]!);
      }
    }
    return Map.unmodifiable(adjusted);
  }

  // Artist/day evidence survives a restart without retaining song identifiers.
  // A single busy day must not satisfy a multi-day readiness criterion.
  static const dailyArtistLimit = 20;
  int? _activityDay;
  late ({Set<String> dates, int artistDays}) _activity;
  ({Set<String> dates, int artistDays}) get platformActivity {
    if (!_platformLearning || _totals.isEmpty) {
      return const (dates: <String>{}, artistDays: 0);
    }
    final now = _now().toLocal();
    final date = listeningDay(now);
    if (date == _activityDay) return _activity;
    final oldest = DateTime(
      now.year,
      now.month,
      now.day - _retention.inDays + 1,
    ).toIso8601String().substring(0, 10);
    final today = now.toIso8601String().substring(0, 10);
    final artists = <String, Set<String>>{};
    for (final (day, credit, _, kind) in _totals.keys) {
      if (kind != 'chosen' ||
          day.compareTo(oldest) < 0 ||
          day.compareTo(today) > 0) {
        continue;
      }
      final names = artists[day] ??= {};
      if (names.length < dailyArtistLimit && individualArtist(credit)) {
        names.add(credit.trim().toLowerCase());
      }
    }
    _activityDay = date;
    return _activity = (
      dates: Set<String>.unmodifiable(artists.keys),
      artistDays: artists.values.fold<int>(0, (n, names) => n + names.length),
    );
  }

  Future<void> setPlatformLearning(bool value) async {
    if (!_loaded) await load();
    if (_disposed || _platformLearning == value) return;
    _platformLearning = value;
    _activityDay = null;
    _weekKey = null;
    _platformPoints = Expando<({int points, String? work})>();
    _firstWork.clear();
    if (!value) _totals.clear();
    notifyListeners();
    await Future.wait([_save(), ?onCleared?.call()]);
  }

  void platformFavorite(
    String id,
    String artist,
    bool liked, {
    String? title,
    String? owner,
  }) {
    if (_generation == null) return;
    _touch();
    _record(
      id,
      _listen?.id == id ? _scene : '',
      _session,
      liked ? 'favorite' : 'unfavorite',
      artist: artist,
      title: title,
      owner: owner,
    );
  }

  void _trimTotals() {
    _activityDay = null;
    final now = _now().toLocal();
    final cutoff = DateTime(
      now.year,
      now.month,
      now.day - _retention.inDays,
    ).toIso8601String().substring(0, 10);
    final today = now.toIso8601String().substring(0, 10);
    _totals.removeWhere(
      (k, _) => k.$1.compareTo(cutoff) <= 0 || k.$1.compareTo(today) > 0,
    );
    _totals.removeWhere(
      (key, gap) =>
          key.$4 == 'differentWork' &&
          (comparedDay(key.$1, gap) ?? '').compareTo(cutoff) <= 0,
    );
    _firstWork.removeWhere((k, _) => k.$1 != today);
    while (_totals.length > 2048) {
      _totals.remove(_totals.keys.first);
    }
  }

  bool _available = true;
  bool _dirty = false;
  // Session-only display metadata follows the lifetime of each event.
  final _artists = Expando<String>();
  final _owners = Expando<String>();
  bool Function(String id)? trackOnly;
  final _songs = Expando<SenseSong>();
  SenseSong? songFor(SenseEvent e) => _songs[e];
  String? artistFor(SenseEvent event) => _artists[event];
  List<SenseEvent> _events = const [];

  int _resetCount = 0;
  int get resetCount => _resetCount;
  bool get enabled => _enabled;
  bool get alwaysAllowSearch => _alwaysAllowSearch;
  int get count => events.length;
  List<SenseEvent> get events {
    final cutoff = _now().subtract(_retention);
    if (_events.isEmpty || _events.first.time.isAfter(cutoff)) return _events;
    return List.unmodifiable(_events.skipWhile((e) => !e.time.isAfter(cutoff)));
  }

  (List<SenseEvent>, int, bool)? _weekKey;
  late ListeningWeek _week;
  ListeningWeek get week {
    final now = _now().toLocal();
    final key = (_events, listeningDay(now), platformLearning);
    if (_weekKey == key) return _week;
    final start = listeningWeekStart(now);
    var selected = 0, automatic = 0, recommended = 0, unknown = 0, skipped = 0;
    final sessionDays = <(String, String, String, String), int>{};
    for (final e in _events.reversed) {
      if (e.time.isBefore(start)) break;
      if (e.time.isAfter(now)) continue;
      if (e.id.startsWith('cloud:')) {
        if (!platformLearning && e.direct && e.isPlay && _artists[e] != null) {
          final day = e.time.toLocal().toIso8601String().substring(0, 10);
          sessionDays[(day, _artists[e]!, '', 'chosen')] = 1;
        }
        continue;
      }
      if (e.reason == 'skip') skipped++;
      if (!e.isPlay) continue;
      if (e.direct) {
        selected++;
      } else if (e.recommended) {
        recommended++;
      } else if (e.unknownOrigin) {
        unknown++;
      } else {
        automatic++;
      }
    }
    _weekKey = key;
    return _week = (
      localPicks: selected,
      localAutomatic: automatic,
      localRecommended: recommended,
      localUnknown: unknown,
      localSkipped: skipped,
      platformDays: Map.unmodifiable(
        recentPlatformArtists(platformLearning ? _totals : sessionDays, now),
      ),
    );
  }

  final _decisions = <SenseDecision>[];
  List<SenseDecision> get decisions => List.unmodifiable(_decisions);
  bool get sampling => _generation != null;
  List<SenseEvent> _collectionListens() =>
      _loaded && sampling ? events : const [];

  // A player can remain open and idle past the retention boundary.
  void expire() {
    if (!_loaded || _disposed) return;
    final now = _now();
    final kept = _events.where((e) => inLearningWindow(e, now)).toList();
    final before = _totals.length;
    _trimTotals();
    if (kept.length == _events.length && before == _totals.length) return;
    _events = List.unmodifiable(kept);
    _saveInBackground();
    notifyListeners();
  }

  SenseSample? get sample {
    final listen = _listen;
    if (listen == null || listen.generation != _generation) return null;
    return (
      id: listen.id,
      heardMs: listen.heardMs,
      advances: listen._advances,
      seeked: listen._seeked,
      recommended: listen.recommended,
      automatic: listen.automatic,
      playing: listen._running,
      scene: listen.scene,
    );
  }

  void _decision(String id, String reason, String outcome, _Listen? sample) {
    if (_generation == null) return;
    if (_decisions.length >= 100) _decisions.removeAt(0);
    _decisions.add((
      id: id,
      time: _now(),
      reason: reason,
      outcome: outcome,
      heardMs: sample?.heardMs,
      seeked: sample?._seeked ?? false,
      recommended: sample?.recommended ?? false,
    ));
    notifyListeners();
  }

  _Listen? _listen;
  String _session = '';
  int? _sessionGeneration;
  DateTime? _lastActive;
  String get _scene {
    final scene = _deck.recommendationScene;
    return scene != null && senseScenes.contains(scene) ? scene : '';
  }

  // Notify the controller only on newly recorded actions. Purges and changes
  // to a switch must never replay the last surviving event as fresh feedback.
  void Function(SenseEvent)? onRecorded;
  bool writeFailed = false;
  static final _random = math.Random.secure();

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final path = _path;
    if (path != null) {
      final now = _now();
      final raw = await readSenseFile(path, limit: 4 * 1024 * 1024);
      final data = _read(raw, now);
      _platformLearning =
          raw?['version'] == 1 && raw?['platformLearning'] == true;
      if (_platformLearning && raw?['totals'] is List) {
        for (final row in (raw!['totals'] as List).take(2048)) {
          if (row case [
            String day,
            String artist,
            String scene,
            String reason,
            int points,
          ]) {
            final validValue = switch (reason) {
              'differentWork' =>
                scene.isEmpty && comparedDay(day, points) != null,
              'chosen' => points == 1 || points == 2,
              'breadth' => scene.isEmpty && points == 2,
              _ =>
                _weights.containsKey(reason) && points >= -12 && points <= 12,
            };
            if (validValue &&
                validTaste(artist) &&
                listeningDate(day) != null &&
                (scene.isEmpty ||
                    senseScenes.contains(scene) ||
                    sensePeriods.contains(scene))) {
              _totals[(day, artist, scene, reason)] = points;
            }
          }
        }
        _trimTotals();
      }
      if (_disposed) return;
      _enabled = data.enabled;
      _alwaysAllowSearch = data.alwaysAllowSearch;
      _events = List.unmodifiable(data.rows);
      if (data.expired ||
          (raw?['totals'] is List &&
              (raw!['totals'] as List).length != _totals.length)) {
        _saveInBackground();
      }
    }
    _loaded = true;
    _updateFeedback();
    _onState();
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    if (!_loaded) await load();
    if (_disposed) return;
    if (_enabled == value) return flush();
    _enabled = value;
    if (!value) {
      _resetCount++;
      _decisions.clear();
    }
    _resetSession();
    _updateFeedback();
    _onState();
    final saving = _save();
    notifyListeners();
    await saving;
  }

  /// Permission to skip the catalog prompt is independent of listening history.
  /// Only an explicit online search can ever use it.
  Future<void> setAlwaysAllowSearch(bool value) async {
    if (!_loaded) await load();
    if (_disposed) return;
    if (_alwaysAllowSearch == value) return flush();
    _alwaysAllowSearch = value;
    final saving = _save();
    notifyListeners();
    await saving;
  }

  void setAvailable(bool value) {
    if (_disposed || value == _available) return;
    _available = value;
    if (!value) _decisions.clear();
    _resetSession();
    _updateFeedback();
    _onState();
    notifyListeners();
  }

  Future<void> Function()? onCleared;

  Future<void> clear() async {
    if (!_loaded) await load();
    if (_disposed) return;
    _resetCount++;
    _resetSession();
    _updateFeedback();
    _events = const [];
    _weekKey = null;
    _activityDay = null;
    _onState();
    _totals.clear();
    _firstWork.clear();
    _decisions.clear();
    final saving = _save();
    notifyListeners();
    await Future.wait([saving, ?onCleared?.call()]);
  }

  void purgeCloud({Set<String> keepAccounts = const {}}) {
    if (_disposed) return;
    _firstWork.clear();
    if (_listen?.track case final TransientTrack track) {
      if (!keepAccounts.contains(track.historyAccount) || !_owned(track)) {
        _listen = null;
      }
    }
    _decisions.removeWhere((d) => d.id.startsWith('cloud:'));
    final kept = _events
        .where(
          (e) =>
              !e.id.startsWith('cloud:') || keepAccounts.contains(_owners[e]),
        )
        .toList();
    if (kept.length == _events.length) return;
    _events = List.unmodifiable(kept);
    notifyListeners();
  }

  void _resetSession() {
    _listen = null;
    _sessionGeneration = null;
    _session = '';
    _lastActive = null;
  }

  void _touch() {
    final now = _now();
    if (_sessionGeneration != _generation ||
        _lastActive == null ||
        now.difference(_lastActive!) >= const Duration(minutes: 30)) {
      _sessionGeneration = _generation;
      _session =
          _random.nextInt(1 << 32).toRadixString(16) +
          _random.nextInt(1 << 32).toRadixString(16);
    }
    _lastActive = now;
  }

  int? get _generation => _enabled && _available && !_disposed
      ? _collections.historyGeneration
      : null;

  int? _history;
  void _historyChanged() {
    final next = _collections.historyGeneration;
    if (_history == next || _disposed) return;
    _history = next;
    _resetSession();
    _decisions.clear();
    _updateFeedback();
    _onState();
    notifyListeners();
  }

  void _updateFeedback() {
    // A fresh callback invalidates pending edits from the previous scope.
    _collections.onFeedback = _enabled && _available
        ? (track, feedback) => _onFeedback(track, feedback)
        : null;
  }

  void _onFeedback(LibraryTrack track, CollectionFeedback feedback) {
    if (_generation == null) return;
    final id = senseTrackId(track);
    if (id == null) return;
    _touch();
    _record(
      id,
      _listen?.id == id ? _scene : '',
      _session,
      feedback.name,
      title: track.title,
      artist: track.artist,
    );
  }

  bool _owned(LibraryTrack track) {
    if (track is! TransientTrack) return true;
    final row = track.musicRow;
    return row != null &&
        track.historyAccount != null &&
        _collections.historyAccount?.call(row.source) == track.historyAccount;
  }

  void _onState() {
    final track = _deck.current;
    final generation = _generation;
    if (generation == null || track == null) {
      _listen = null;
      return;
    }
    final previous = _listen;
    if (previous != null &&
        identical(previous.track, track) &&
        previous.generation == generation) {
      previous.setPlaying(_deck, _elapsed());
      return;
    }
    _listen = null;
    if (!_deck.playing || !_owned(track)) return;
    final id = senseTrackId(track);
    if (id == null) return;
    _touch();
    _listen = _Listen(
      track,
      generation,
      id,
      _scene,
      _session,
      _deck.recommendationScene != null && _deck.automaticSelection,
      _deck.automaticSelection,
      _deck.position.value,
      _elapsed(),
      _deck.duration.inMilliseconds,
    );
  }

  void _onPosition() {
    final sample = _listen;
    if (sample == null) return;
    if (!identical(_deck.current, sample.track) ||
        sample.generation != _generation) {
      _listen = null;
      return;
    }
    sample.tick(_deck, _elapsed());
  }

  void _onEnd(PlaybackEnd end) {
    final sample = _listen;
    if (sample == null || !identical(sample.track, end.track)) return;
    _listen = null;
    if (sample.generation != _generation || !_owned(sample.track)) return;
    // Queue metadata is still attached to the departing occurrence here.
    if (end.reason == PlaybackEndReason.replaced &&
        sample.session == _session) {
      _resetSession();
    }
    final reason = sample.classify(end.reason);
    if (reason == null) {
      _decision(
        sample.id,
        end.reason.name,
        sample.ignoredReason(end.reason),
        sample,
      );
      return;
    }
    if (_session == sample.session) _lastActive = _now();
    _record(sample.id, sample.scene, sample.session, reason, sample: sample);
  }

  void _record(
    String id,
    String scene,
    String session,
    String reason, {
    _Listen? sample,
    String? artist,
    String? title,
    String? owner,
  }) {
    final now = _now();
    final recent = events;
    final today = DateTime(now.year, now.month, now.day);
    final favorite = reason == 'favorite' || reason == 'unfavorite';
    // Limit replay evidence per track per day. Repeated toggles of a favorite
    // should represent the latest choice, never an accumulating vote.
    var matching = 0;
    int? replace;
    int? passive;
    final chosen =
        sample != null &&
        !sample.automatic &&
        (reason == 'completed' || reason == 'listen');
    for (var i = recent.length - 1; i >= 0; i--) {
      final other = recent[i];
      if (other.time.isBefore(today)) break;
      if (other.id != id) continue;
      if (favorite &&
          (other.reason == 'favorite' || other.reason == 'unfavorite')) {
        replace = i;
        break;
      }
      if (other.reason != reason) continue;
      if (chosen && !other.direct) passive = i;
      if (++matching >= 3 ||
          reason == 'playlist' ||
          (other.session == session && _deck.mode == PlayMode.repeatOne)) {
        // A saturated queue or a loop should never hide an explicit choice.
        if (passive != null) {
          replace = passive;
          break;
        }
        _decision(
          id,
          reason,
          matching >= 3
              ? 'daily'
              : reason == 'playlist'
              ? 'inPlaylist'
              : 'repeat',
          sample,
        );
        return;
      }
    }

    final next = [...recent];
    if (replace != null) next.removeAt(replace);
    if (next.length >= _maxEvents) next.removeAt(0);
    next.add(
      SenseEvent(
        id: id,
        time: now,
        scene: scene,
        session: session,
        reason: reason,
        heardMs: sample?.heardMs ?? 0,
        recommended: sample?.recommended == true,
        automatic: sample?.automatic == true,
        weight: sample?.recommended == true && reason == 'completed'
            ? 1
            : _weights[reason]!,
      ),
    );
    _events = List.unmodifiable(next);
    if (sample?.track case final TransientTrack track) {
      _owners[next.last] = track.historyAccount;
    } else if (owner != null) {
      _owners[next.last] = owner;
    }
    final singer = (artist ?? sample?.track.artist ?? '').trim();
    final name = (title ?? sample?.track.title ?? '').trim();
    if (validTaste(name)) {
      _songs[next.last] = SenseSong(
        id: id,
        title: name,
        artist: validTaste(singer) ? singer : '',
      );
    }
    if (validTaste(singer)) _artists[next.last] = singer;
    if (_platformLearning &&
        id.startsWith('cloud:') &&
        validTaste(singer) &&
        (next.last.direct || !next.last.isPlay)) {
      final day = now.toLocal().toIso8601String().substring(0, 10);
      int add(String scope, String kind, int amount) {
        final key = (day, singer, scope, kind);
        final previous = _totals[key] ?? 0;
        final next = (previous + amount).clamp(-12, 12);
        if (next == 0) {
          _totals.remove(key);
        } else {
          _totals[key] = next;
        }
        return next - previous;
      }

      if (replace != null) {
        final old = recent[replace];
        final points = _platformPoints[old]?.points;
        if (points != null && points != 0) {
          add(
            old.scene.isEmpty ? sensePeriod(old.time) : old.scene,
            old.reason,
            -points,
          );
        }
      }
      final points = add(
        scene.isEmpty ? sensePeriod(now) : scene,
        reason,
        next.last.weight.round(),
      );
      final work =
          next.last.isPlay && validTaste(name) && trackOnly?.call(id) != true
          ? senseWork(name)
          : null;
      _platformPoints[next.last] = (points: points, work: work);
      if (work != null && work.isNotEmpty) {
        final scope = scene.isEmpty ? sensePeriod(now) : scene;
        final first = _firstWork.putIfAbsent((day, singer, scope), () => work);
        final key = (day, singer, scope, 'chosen');
        _totals[key] = math.max(_totals[key] ?? 0, first == work ? 1 : 2);
        // Two deliberate plays can be in different periods. Only retain
        // that they were different, never the work names or identifiers.
        // A second scene alone is not proof of a second work.
        final firstToday = _firstWork.putIfAbsent((
          day,
          singer,
          '',
        ), () => work);
        if (firstToday != work && first == work) {
          _totals[(day, singer, '', 'breadth')] = 2;
        }
        if (firstToday == work && first == work) {
          _compareEarlierChoice(recent, now, day, singer, work, id);
        }
      }
      _trimTotals();
      _saveInBackground();
    } else if (id.startsWith('local:')) {
      _saveInBackground();
    }
    onRecorded?.call(next.last);
    _decision(id, reason, replace == null ? 'recorded' : 'updated', sample);
  }

  void _compareEarlierChoice(
    List<SenseEvent> earlier,
    DateTime now,
    String day,
    String artist,
    String work,
    String id,
  ) {
    final key = (day, artist, '', 'differentWork');
    if (_totals.containsKey(key) ||
        _totals.containsKey((day, artist, '', 'breadth'))) {
      return;
    }
    final local = now.toLocal();
    final today = DateTime.utc(local.year, local.month, local.day);
    for (final event in earlier.reversed) {
      if (event.id == id || _artists[event] != artist) continue;
      final previous = _platformPoints[event]?.work;
      if (previous == null ||
          previous.isEmpty ||
          previous == work ||
          trackOnly?.call(event.id) == true) {
        continue;
      }
      final at = event.time.toLocal();
      final gap = today
          .difference(DateTime.utc(at.year, at.month, at.day))
          .inDays;
      if (gap <= 0) continue;
      if (gap >= _retention.inDays) break;
      _totals[key] = gap;
      return;
    }
  }

  void _saveInBackground() {
    unawaited(
      _save().catchError((Object error) {
        debugPrint('未能保存音乐记忆 · ${error.runtimeType}');
      }),
    );
  }

  Future<void> _save() {
    final path = _path;
    if (path == null) return Future.value();
    _dirty = true;
    final next = _writes.then((_) async {
      if (!_dirty) return;
      _dirty = false;
      final enabled = _enabled;
      final rows = events.where((e) => e.id.startsWith('local:')).toList();
      try {
        await writeSenseFile(path, {
          'version': 1,
          'enabled': enabled,
          'alwaysAllowSearch': _alwaysAllowSearch,
          'platformLearning': _platformLearning,
          'totals': [
            for (final e in _totals.entries)
              [e.key.$1, e.key.$2, e.key.$3, e.key.$4, e.value],
          ],
          'events': [
            for (final e in rows)
              [
                e.id,
                e.time.millisecondsSinceEpoch,
                e.scene,
                e.weight,
                e.session,
                e.reason,
                if (e.heardMs > 0) ...[
                  e.recommended,
                  e.heardMs,
                  if (!e.unknownOrigin) e.automatic,
                ] else if (e.recommended)
                  true,
              ],
          ],
        }, limit: 4 * 1024 * 1024);
        if (writeFailed) {
          writeFailed = false;
          if (!_disposed) notifyListeners();
        }
      } catch (_) {
        writeFailed = true;
        _dirty = true;
        if (!_disposed) notifyListeners();
        rethrow;
      }
    });
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> flush() async {
    await _writes;
    if (_dirty) await _save();
  }

  @override
  void dispose() {
    _disposed = true;
    _collections.removeListener(_historyChanged);
    _deck.removeListener(_onState);
    _deck.position.removeListener(_onPosition);
    unawaited(_ends.cancel());
    if (_collections.onHistoryCleared == clear) {
      _collections.readListens = null;
      _collections.onHistoryCleared = null;
      _collections.onFeedback = null;
    }
    super.dispose();
  }
}

/// Count real progress, never the gap crossed by seek, buffering or pause.
/// A clock budget also rejects bursts of small artificial position advances.
final class _Listen {
  _Listen(
    this.track,
    this.generation,
    this.id,
    this.scene,
    this.session,
    this.recommended,
    this.automatic,
    this._position,
    this._at,
    this._lengthMs,
  );

  final LibraryTrack track;
  final int generation;
  final String id, scene, session;
  final bool recommended, automatic;
  int _lengthMs;
  Duration _position, _at;
  bool _running = true;
  int _progress = 0, _budget = 0, _advances = 0;
  bool _seeked = false;

  void setPlaying(Deck deck, Duration now) {
    if (_running == deck.playing) return;
    _running = deck.playing;
    _at = now;
    _position = deck.position.value;
  }

  void tick(Deck deck, Duration now) {
    final delta = deck.position.value - _position;
    final elapsed = now - _at;
    _position = deck.position.value;
    _at = now;
    if (deck.duration > Duration.zero) _lengthMs = deck.duration.inMilliseconds;
    if (deck.seeking) {
      _seeked = true;
      return;
    }
    if (!_running || !deck.playing || delta <= Duration.zero) return;
    if (delta > elapsed + const Duration(milliseconds: 750)) {
      _seeked = true;
      return;
    }
    _progress += delta.inMicroseconds;
    _budget += elapsed.inMicroseconds;
    _advances++;
  }

  int get heardMs => math.min(_progress, _budget + 750000) ~/ 1000;

  String ignoredReason(PlaybackEndReason reason) => switch (reason) {
    PlaybackEndReason.failed ||
    PlaybackEndReason.interrupted ||
    PlaybackEndReason.removed => 'interrupted',
    _ when !_running => 'paused',
    _ when _advances < 2 => 'samples',
    PlaybackEndReason.skipped when _seeked => 'seek',
    _ => 'threshold',
  };

  String? classify(PlaybackEndReason reason) {
    if (_advances < 2 || !_running) return null;
    final heard = heardMs;
    final length = _lengthMs > 0 ? _lengthMs : track.durationMs;
    return switch (reason) {
      PlaybackEndReason.failed ||
      PlaybackEndReason.interrupted ||
      PlaybackEndReason.removed => null,
      PlaybackEndReason.completed
          when (length > 0 ? heard >= length * .8 : heard >= 30000) =>
        'completed',
      PlaybackEndReason.skipped
          when !_seeked &&
              heard >= 2000 &&
              heard < 15000 &&
              (length <= 0 || heard < length * .25) =>
        'skip',
      _ => heard >= 30000 ? 'listen' : null,
    };
  }
}

final _localId = RegExp(r'^local:[0-9a-f]{64}$');
final _sessionId = RegExp(r'^[0-9a-f]{2,16}$');

({bool enabled, bool alwaysAllowSearch, List<SenseEvent> rows, bool expired})
_read(Map<String, dynamic>? data, DateTime now) {
  if (data == null || data['version'] != 1 || data['events'] is! List) {
    return (
      enabled: false,
      alwaysAllowSearch: false,
      rows: const [],
      expired: false,
    );
  }
  final cutoff = now.subtract(_retention).millisecondsSinceEpoch;
  final raw = data['events'] as List;
  final rows = <SenseEvent>[];
  for (final item in raw.skip(math.max(0, raw.length - _maxEvents))) {
    if (item case [
      String id,
      int at,
      String scene,
      num weight,
      String session,
      String reason,
      ...final provenance,
    ]) {
      final heard = switch (provenance) {
        [] || [true] => 0,
        [bool _, int ms] ||
        [bool _, int ms, bool _] when ms >= 0 && ms <= 86400000 => ms,
        _ => -1,
      };
      if (heard < 0) continue;
      if (!_localId.hasMatch(id) ||
          at <= cutoff ||
          at > now.millisecondsSinceEpoch ||
          (scene.isNotEmpty && !senseScenes.contains(scene)) ||
          !_sessionId.hasMatch(session) ||
          !(_weights[reason] == weight ||
              (reason == 'completed' && weight == 1))) {
        continue;
      }
      rows.add(
        SenseEvent(
          id: id,
          time: DateTime.fromMillisecondsSinceEpoch(at),
          scene: scene,
          heardMs: heard,
          unknownOrigin:
              (reason == 'completed' || reason == 'listen') &&
              provenance.length < 3 &&
              provenance.firstOrNull != true &&
              !(reason == 'completed' && weight == 1),
          // Older rows did not distinguish a queue advance from a click.
          // Keep their playback history without inventing deliberate choices.
          automatic:
              (reason == 'completed' || reason == 'listen') &&
              (provenance.length < 3 || provenance[2] == true),
          recommended:
              provenance.firstOrNull == true ||
              (reason == "completed" && weight == 1),
          weight: weight.toDouble(),
          session: session,
          reason: reason,
        ),
      );
    }
  }
  rows.sort((a, b) => a.time.compareTo(b.time));
  return (
    enabled: data['enabled'] == true,
    alwaysAllowSearch: data['alwaysAllowSearch'] == true,
    rows: rows,
    expired: rows.length != raw.length,
  );
}
