import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'storage.dart';

import 'package:flutter/foundation.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../desktop_platform.dart';
import '../accounts.dart';
import '../ai/ai_connections.dart';
import '../app_language.dart';
import '../cloud_library.dart';
import '../diagnostic_log.dart';
import '../cloud_playback.dart';
import '../collection_store.dart';
import '../playback.dart';
import '../local_taste.dart';
import '../plugin_registry.dart';
import '../sources.dart' show PluginQuery;
import '../unified_music.dart';
import 'book.dart';
import 'profile.dart';
import 'portrait_axes.dart';
import 'budget.dart';
import 'catalog.dart';
import 'daily_sources.dart';
import 'digest.dart';
import 'evidence.dart';
import 'memory.dart';
import 'journal.dart';
import 'models.dart';
import 'question_rules.dart';
import 'recommend.dart';
import 'tags.dart';

part 'daily.dart';
part 'portrait_analysis.dart';
part 'listening.dart';
part 'interactions.dart';
part 'learning_directions.dart';
part 'learning_questions.dart';
part 'memory_mix.dart';
part 'manual_mix.dart';
part 'editor.dart';
part 'activity.dart';

typedef SenseResult = ({String id, MusicRow row, String reason});

class _Plan {
  const _Plan(
    this.songs,
    this.events,
    this.notes,
    this.intent,
    this.rules,
    this.exclude,
    this.excludedWorks,
    this.anchor,
    this.seed,
    this.english,
    this.votes,
    this.platformDays,
    this.dailyDiscovery, [
    this.editorPicks,
    this.memoryFilters,
  ]);
  final Map<String, int> votes;
  final Map<String, int> platformDays;
  final bool dailyDiscovery;
  final MemoryFilters? memoryFilters;
  final Set<String>? editorPicks;
  final List<SenseSong> songs;
  final List<SenseEvent> events;
  final List<TasteNote> notes;
  final SenseIntent intent;
  final List<SenseIntent> rules;
  final Set<String> exclude;
  final Set<String> excludedWorks;
  final String? anchor;
  final int seed;
  final bool english;
}

/// One completed run, held in memory until the next preview or privacy reset.
/// No input prompt, model response, playback handle or account is retained.
class SenseRun {
  SenseRun(this.plugin, this.intent);
  final String plugin;
  final SenseIntent intent;
  final time = DateTime.now();
  String? model;
  bool fallback = false, estimated = false;
  bool personalizedDaily = false;
  MemoryMix? memoryMix;
  int tokens = 0;
  final influenced = <String>{};
  final favorites = <String>{};
  final byListening = <String>{};
  List<String> terms = const [], platforms = const [];
  int platformResults = 0, discovered = 0, failures = 0, local = 0, events = 0;
  late SenseRankStats stats;
  List<({SensePick pick, String title, String artist, int rank})> order =
      const [];

  // The editor and the plugin each return their own ordering. Preserve that
  // order within each tier, but never let either silently undo “less often”.
  List<SenseResult> respectChoices(List<SenseResult> items) {
    final lowered = {
      for (final e in order)
        if (e.pick.demoted) e.pick.id,
    };
    if (lowered.isEmpty) return items;
    return [
      for (final item in items)
        if (!lowered.contains(item.id)) item,
      for (final item in items)
        if (lowered.contains(item.id)) item,
    ];
  }
}

({List<SensePick> picks, SenseRankStats stats}) _score(_Plan p) {
  final stats = SenseRankStats();
  final picks = recommendSense(
    dailyDiscovery: p.dailyDiscovery,
    memoryFilters: p.memoryFilters,
    platformDays: p.platformDays,
    editorPicks: p.editorPicks,
    stats: stats,
    songs: p.songs,
    events: p.events,
    notes: p.notes,
    votes: p.votes,
    intent: p.intent,
    rules: p.rules,
    excludedIds: p.exclude,
    excludedWorks: p.excludedWorks,
    anchorId: p.anchor,
    limit: 64,
    seed: p.seed,
    english: p.english,
  );

  return (picks: picks, stats: stats);
}

String describeIntent(SenseIntent i, {bool english = false}) => [
  switch (i.mode) {
    SenseMode.auto => '',
    SenseMode.resume => english ? 'Based on recent listens' : '根据最近听过的歌推荐',
    SenseMode.similar => english ? 'Similar to this song' : '和当前歌曲相似',
    SenseMode.discover => english ? 'Discover' : '多听新歌',
    SenseMode.familiar => english ? 'Familiar' : '熟悉的歌',
  },
  if (i.scene.isNotEmpty) i.scene,
  if (i.keyword.isNotEmpty) i.keyword,
  if (i.artist.isNotEmpty) i.artist,
  if (i.referenceArtist.isNotEmpty)
    english
        ? 'In the style of ${i.referenceArtist}'
        : '参考${i.referenceArtist}的风格',
  if (i.when.isNotEmpty) '昨晚${i.secondHalf ? '后半段' : ''}',
  if (i.tags.isNotEmpty) '${i.strictTags ? '只听' : '偏好'}${i.tags.join('、')}',
  if (i.excludeLive)
    '排除现场版${i.exceptArtist.isEmpty ? '' : '（${i.exceptArtist} 除外）'}',
  if (i.excludedArtist.isNotEmpty) '不听${i.excludedArtist}',
  if (i.excludedTags.isNotEmpty) '排除${i.excludedTags.join('、')}',
].where((part) => part.isNotEmpty).join(' · ');

/// Host-owned lifetime. Leaving the page does not interrupt an explicitly
/// started radio. Plugin revocation invalidates both previews and refills.
class SenseController extends ChangeNotifier {
  SenseController(
    Directory? root,
    this.store,
    this.cloud,
    this.player,
    this.plugins,
    this.ai,
  ) : daily = DailySettings(root),
      interactions = LearningLog(root),
      memory = SenseMemory(root, player.deck, store),
      journal = SenseJournal(root),
      book = SenseBook(root),
      budget = SenseBudget(root),
      tags = SenseTags(root) {
    store.audio?.readTaste = _localTaste;
    store.rotationPreferences = () => {
      for (final note in effectiveTasteNotes(_allNotes, DateTime.now(), ''))
        if (!note.tag && note.recording.isEmpty && note.value.trim().isNotEmpty)
          note.value.trim().toLowerCase(): note.less ? -1 : 1,
    };
    store.audio?.tasteChanges = Listenable.merge([
      this,
      store,
      memory,
      journal,
      tags,
      book,
    ]);
    _owners = _sourceOwners();
    memory.trackOnly = (id) => _isolatedSongs.contains(id);
    memory.setAvailable(plugins.firstRecommender != null);
    memory.addListener(_checkPrivacy);
    store.addListener(_checkPrivacy);
    plugins.addListener(_onSources);
    cloud.addListener(_onSources);
    deck.addListener(_onQueue);
    _end = deck.ends.listen((event) {
      if (!radio) return;
      if (event.reason == PlaybackEndReason.skipped) {
        _skips++;
        if (_skips == 2) {
          radioHint = '连续跳过两首，可以换个方向';
          _emit();
        }
      } else if (event.reason == PlaybackEndReason.completed) {
        _skips = 0;
      }
    });
  }

  final CollectionStore store;
  final CloudLibrary cloud;
  final CloudPlayback player;
  final PluginRegistry plugins;
  final AiConnections? ai;
  final SenseMemory memory;
  final DailySettings daily;
  bool _autoRunning = false;
  bool showingDaily = false;
  bool dailyFailed = false;
  final SenseBook book;
  final SenseJournal journal;
  final SenseBudget budget;
  final SenseTags tags;
  Deck get deck => player.deck;
  late final StreamSubscription<PlaybackEnd> _end;
  late Map<CloudSource, String> _owners;
  int sourceRevision = 0;
  bool ready = false, _disposed = false;
  String? notice, radioHint;
  String? savedName;
  List<String> missing = const [];

  String get missingSummary {
    final names = missing
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    final count = missing.length;
    final message = showingDaily
        ? (english
              ? 'Restored ${results.length} of ${results.length + count} daily tracks'
              : '今日推荐已恢复 ${results.length} 首，另有 $count 首未能恢复')
        : (english ? '$count tracks unavailable' : '有 $count 首歌曲暂时无法载入');
    if (names.isEmpty) return message;
    final titles = names.take(5).join(english ? ', ' : '、');
    return '$message\n$titles${names.length > 5 ? '…' : ''}';
  }

  List<SenseResult> results = const [];
  SenseIntent intent = const SenseIntent();
  bool generated = false;
  SenseRun? previewRun, refillRun;

  SenseCatalog portraitCatalog() => _catalog();

  // Read only already loaded rows when the inspector is open.
  SenseCatalog inspectionCatalog() => _catalog()
    ..snapshot()
    ..reuse(_matches)
    ..reuse(_radioMatches);
  int _seed = 0, _skips = 0;
  int _epoch = 0;
  (int, int?, bool, bool) get _privacy => (
    memory.resetCount,
    store.historyGeneration,
    learning,
    memory.platformLearning,
  );
  late (int, int?, bool, bool) _lastPrivacy;
  late int _savedRevision;
  List<LibraryTrack>? _indexedTracks;
  Map<String, LibraryTrack>? _trackIndex;
  Map<String, LibraryTrack> get _localTracks => _trackIndex ??= {
    for (final track in store.allTracks) ?senseTrackId(track): track,
  };
  Timer? _rollover;
  void _scheduleRollover() {
    _rollover?.cancel();
    if (journal.directory == null) return;
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    _rollover = Timer(next.difference(now), () {
      if (_disposed) return;
      memory.expire();
      _scheduleJournal();
      _scheduleRollover();
      _emit();
    });
  }

  Map<String, MusicRow> _matches = const {}, _radioMatches = const {};
  Set<String> _removed = const {}, _radioRemoved = const {};
  RankPlugin? _active;
  SenseActivity? activity;
  SenseActivity? selectionProgress;
  SenseActivity? _questionProgress;
  SenseActivity? get followUpProgress => askingAI ? _questionProgress : null;
  AccountOperation? _flight, _refill;
  QueueAppend? _receipt;
  bool get canUndo => _receipt != null;
  bool get busy => _flight != null;
  (Object, MusicPortrait)? portraitCache;
  String? portraitUsage;
  (Object, PortraitRequest, MusicPortrait)? portraitTrace;
  // Background profile refresh must not replace a draft under review.
  int _profileDialogs = 0;
  void beginProfileDialog() => _profileDialogs++;
  void endProfileDialog() => _profileDialogs--;
  int _portraitEpoch = 0;
  void _clearPortraitSession() {
    _portraitEpoch++;
    portraitTrace = null;
    portraitCache = null;
    portraitUsage = null;
  }

  Object get portraitGuard => (
    _portraitEpoch,
    _privacy,
    learning,
    _active?.active,
    _disposed,
    Object.hashAllUnordered(
      _sourceOwners().entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAll(book.rules.map(describeIntent)),
    journal.portrait,
    journal.portraitInputs,
  );
  // Auto-picking may finish after the user has edited or withdrawn an
  // answer. Unlike a portrait draft it has no confirmation step.
  Object get _mixGuard => (portraitGuard, Object.hashAll(interactions.current));
  bool get learning => memory.sampling;
  bool? localOnly;
  bool get connected => _owners.isNotEmpty;
  bool get canSearchPlatforms => cloud.catalog.searchSources.any(
    (source) =>
        _owners.containsKey(source) &&
        cloud.catalog.supportsSearch(source, artists: false),
  );
  bool get hasModel => ai != null && ai!.state(ai!.selected).configured;
  bool get canRemember =>
      intent.excludeLive ||
      intent.excludedArtist.isNotEmpty ||
      intent.excludedTags.isNotEmpty;
  bool get english => appLanguage.value == AppLanguage.english;
  bool get radio => _radio != null;
  SenseIntent? _radio;
  RankPlugin? _radioPlugin;
  List<LibraryTrack>? _queue;
  bool _appending = false;
  bool get canExtend =>
      deck.current != null && deck.mode == PlayMode.sequential;
  SenseCatalog _catalog() =>
      SenseCatalog(store, cloud, player, tags, trackOnly: _isolatedSongs);
  Map<CloudSource, String> _sourceOwners() =>
      SenseCatalog(store, cloud, player, tags).owners;
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load(Future<void> libraryReady) async {
    try {
      await libraryReady;
      if (_disposed) return;
      await Future.wait([
        memory.load(),
        daily.load(),
        interactions.load(),
        journal.load(),
        book.load(),
        budget.load(),
        tags.load(),
      ]);
      if (_disposed) return;
      _lastPrivacy = _privacy;
      _savedRevision = store.savedRevision;
      _indexedTracks = store.allTracks;
      ready = true;
      memory.onCleared = _writeJournal;
      memory.onRecorded = _checkEvents;
      journal.onEdit = _scheduleJournal;
      book.addListener(_scheduleJournal);
      tags.addListener(_scheduleJournal);
      _bindFavorites();
      _scheduleRollover();
      await _writeJournal();
    } catch (_) {
      notice = '读取音乐记忆失败，请检查本机存储。';
    }
    _emit();
  }

  Object? _trendKey;
  List<ListeningTrend> _trends = const [];
  List<ListeningTrend> _deliberateTrends = const [];
  List<({DateTime time, String artist, String reason})> _changes = const [];
  TasteNote? _sessionNote;
  bool _answered = false;
  final LearningLog interactions;
  LearningPrompt? _pendingQuestion;
  AccountOperation? _followUp;
  int _playsSinceQuestion = 0;
  bool _deferred = false, _snoozed = false;
  final pulse = ValueNotifier<ListeningTrend?>(null);
  DateTime? _lastPulse;
  bool _scheduled = false;
  // A fresh callback on each privacy change invalidates outstanding writes
  // captured by CloudLibrary and the local platform bookmark store.
  void _bindFavorites() {
    final before = _privacy;
    cloud.onFavoriteChanged = store.onBookmarkChanged = !learning
        ? null
        : (source, item, liked) {
            if (!learning || before != _privacy) return;
            final account = player.historyAccount(source);
            if (account != null) {
              memory.platformFavorite(
                senseCloudId(CloudMusicRow(source, item), account),
                item.subtitle,
                liked,
                title: item.name,
                owner: account,
              );
            }
          };
  }

  void _checkEvents(SenseEvent last) {
    _observeLearning(last);
    if (learning &&
        last.isPlay &&
        last.direct &&
        (_lastPulse == null ||
            last.time.difference(_lastPulse!).inMinutes >= 30)) {
      final trend = _intentional
          .where(
            (a) =>
                a.last == last.time &&
                a.tracks >= 2 &&
                (a.plays == 3 || a.plays == 10),
          )
          .firstOrNull;
      if (!interactions.paused &&
          interactions.frequency != LearningFrequency.quiet &&
          !askingAI &&
          pendingQuestion == null &&
          trend != null &&
          journal.eligible(TasteNote(trend.artist))) {
        _lastPulse = last.time;
        pulse.value = trend;
      }
    }
    if (last.id.startsWith('local:') ||
        (memory.platformLearning && (last.direct || !last.isPlay))) {
      _scheduleJournal();
    }
  }

  /// Drain local writes only. A queued favorite can emit feedback after its
  /// own file is committed, which in turn schedules both memory and journal.
  /// Never wait for a provider, call the model, or start a new analysis here.
  Future<void> flush() async {
    await Future.wait([store.flush(), tags.flush(), book.flush()]);
    if (_disposed) return;
    await Future.wait([
      memory.flush(),
      if (_scheduled) _writeJournal(),
      journal.flush(),
      interactions.flush(),
      budget.flush(),
      daily._writes,
    ]);
  }

  void _scheduleJournal() {
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      if (_disposed || !_scheduled) return;
      unawaited(
        _writeJournal().catchError((Object _) {
          if (!_disposed) {
            notice = '无法更新长期记忆';
            _emit();
          }
        }),
      );
    });
  }

  // A save remains in the activity log even if removed with learning paused.
  // Only local membership is authoritative here. A loaded platform page may
  // be incomplete, so never infer an unlike from a missing platform entry.
  bool _currentEvidence(SenseEvent event) {
    if (!event.isSave || !event.id.startsWith('local:')) return true;
    final track = _localTracks[event.id];
    if (track == null) return false;
    return event.reason == 'favorite'
        ? store.isFavorite(track)
        : store.inAnyPlaylist(track);
  }

  /// Keep the inspector and the ranking worker on the same live evidence.
  List<SenseEvent> get preferenceHistory =>
      memory.events.where(_currentEvidence).toList(growable: false);

  Future<void> _writeJournal() {
    _scheduled = false;
    final events = memory.events
        .where((e) => e.id.startsWith('local:'))
        .toList();
    final ids = events.map((e) => e.id).toSet();
    final songs = <SenseSong>[];
    final isolated = _isolatedSongs;
    for (final id in ids) {
      final track = _localTracks[id];
      if (track == null) continue;
      songs.add(
        SenseSong(
          id: id,
          title: track.title,
          artist: track.artist,
          durationMs: track.durationMs,
          // Title and album guesses may help search but cannot validate a habit.
          tags: tags.labels(track),
          trackOnly: isolated.contains(id),
        ),
      );
    }
    return journal.refresh(
      songs,
      events,
      book.rules.map((i) => describeIntent(i)).toList(),
      isCurrent: _currentEvidence,
      totals: memory.preferenceTotals(isolated),
    );
  }

  void _checkPrivacy() {
    if (!ready) return;
    if (_savedRevision != store.savedRevision) {
      _savedRevision = store.savedRevision;
      if (memory.events.any((e) => e.isSave && e.id.startsWith('local:'))) {
        _scheduleJournal();
      }
    }
    if (!identical(_indexedTracks, store.allTracks)) {
      _indexedTracks = store.allTracks;
      _trackIndex = null;
      _clearPortraitSession();
      _scheduleJournal();
    }
    if (_lastPrivacy == _privacy) return;
    _bindFavorites();
    _forgetTrends();
    _clearPortraitSession();
    final old = _lastPrivacy;
    _lastPrivacy = _privacy;
    if (old.$1 != _lastPrivacy.$1 ||
        old.$2 != null && old.$2 != _lastPrivacy.$2 ||
        old.$3 && !learning ||
        old.$4 && !memory.platformLearning) {
      interactions.clearPrompts();
      daily.invalidate();
      _resetPreview();
    }
  }

  void _resetPreview() {
    selectionProgress = null;
    activity = null;
    previewRun = refillRun = null;
    _flight?.cancel();
    _autoRunning = false;
    _flight = null;
    results = const [];
    intent = const SenseIntent();
    showingDaily = false;
    generated = false;
    missing = const [];
    savedName = null;
    _matches = const {};
    _removed = const {};
    _receipt = null;
    dailyFailed = false;
    notice = null;
    stopRadio();
  }

  void _onSources() {
    if (_disposed) return;
    memory.setAvailable(plugins.firstRecommender != null);
    final next = _sourceOwners();
    final switched = !mapEquals(next, _owners);
    if (switched) {
      if (_owners.keys.any((s) => _owners[s] != next[s])) {
        memory.purgeCloud(keepAccounts: next.values.toSet());
      }
      _owners = next;
      sourceRevision++;
    }
    if (switched || _active?.active == false) {
      _forgetTrends();
      _clearPortraitSession();
      if (_active?.active == false) _active = null;
      _resetPreview();
    } else if (showingMemoryMix) {
      _pruneDailyOverlap();
    }
  }

  void select(RankPlugin plugin) {
    if (!plugin.active || identical(_active, plugin)) return;
    _active = plugin;
    _resetPreview();
  }

  void cancel() {
    selectionProgress = null;
    activity = null;
    _flight?.cancel();
    _autoRunning = false;
    _flight = null;
    _emit();
  }

  LocalTaste _localTaste() => LocalTaste(
    tracks: store.allTracks,
    labels: tags.labels,
    favorites: {for (final song in store.favorites) song.path},
    votes: _songVotes,
    trackOnly: _isolatedSongs,
    learning: learning,
    events: learning ? memory.events : const [],
    notes: _allNotes,
    rules: book.rules,
    now: DateTime.now(),
  );

  List<TasteNote> get _allNotes {
    final saved = journal.entries;
    return [
      if (_sessionNote case final note? when learning) note,
      ..._answerNotes,
      // Manual locks are authoritative even if a previous conversation
      // contains a contradictory signal for the same subject.
      for (final n in saved)
        if (learning || n.locked || n.until != null) n,
    ];
  }

  List<TasteNote> _activeNotes(SenseIntent target) =>
      effectiveTasteNotes(_allNotes, DateTime.now(), target.scene);

  Future<TasteDigest> _digest(List<SenseSong> songs, SenseIntent intent) async {
    final notes = _activeNotes(intent);
    final days = _availablePlatformDays(songs, intent, notes);
    final digest = await summarizeTaste(
      songs,
      learning ? memory.events : const [],
      intent,
      rules: book.rules,
      expanded: budget.limit == SenseBudget.unlimited,
      notes: notes,
    );
    // Exact credits already present in the recent examples are stronger.
    // Never add aggregate days to play counts or to long-term preferences.
    final covered = digest.recent
        .map((e) => e.artist.trim().toLowerCase())
        .toSet();
    final hints = [
      for (final e in days.entries)
        if (!covered.contains(e.key.toLowerCase())) '${e.key} · ${e.value}天',
    ];
    if (hints.isNotEmpty) {
      digest.profile['近7天平台主动点播歌手（天数，仅作短期参考）'] = hints
          .take(budget.limit == SenseBudget.unlimited ? 16 : 5)
          .toList();
    }
    return digest;
  }

  Future<List<SenseResult>> _rank(
    SenseCatalog c,
    RankPlugin plugin,
    AccountOperation op,
    SenseIntent target, {
    Set<String> exclude = const {},
    SenseRun? run,
    int? searchGoal,
    Set<String>? editorPicks,
    bool dailyDiscovery = false,
    int? dailySeed,
    Set<String> omitTitles = const {},
    int limit = 20,
  }) async {
    op.check();
    final anchor = deck.current;
    final seed = dailySeed ?? ++_seed;
    // A just-played platform song may no longer be in the loaded catalog.
    // Preserve the work-level exclusion for other providers and covers.
    final excludedWorks = {
      ...omitTitles,
      if (learning && exclude.isNotEmpty)
        for (final e in memory.events)
          if (exclude.contains(e.id) && !c.rows.containsKey(e.id))
            if (memory.songFor(e) case final song?) song.title,
    };
    Future<({List<SensePick> picks, SenseRankStats stats})> scorePage() async {
      final songs = c.songs(forRecommendation: true);
      final notes = _activeNotes(target);
      final plan = _Plan(
        songs,
        learning ? preferenceHistory : const [],
        notes,
        target,
        book.rules,
        exclude,
        excludedWorks,
        anchor == null ? null : senseTrackId(anchor),
        seed,
        english,
        _songVotes,
        _availablePlatformDays(songs, target, notes),
        dailyDiscovery,
        editorPicks,
        switch (run?.memoryMix) {
          final mix? => (
            unconfirmed: mix.exploration,
            dailyWorks: _loadedDailyWorks(),
          ),
          null => null,
        },
      );
      final result = plan.songs.length > 500 || plan.events.length > 500
          ? await compute(_score, plan)
          : _score(plan);
      op.check();
      return result;
    }

    var scored = await scorePage();
    for (
      var page = 0;
      page < PlatformCatalog.maxSongContinuations &&
          c.hasMoreSearch &&
          scored.picks.length < (searchGoal ?? 0);
      page++
    ) {
      await c.searchMore();
      scored = await scorePage();
    }
    final (:picks, :stats) = scored;
    if (run != null) {
      run.stats = stats;
      run.memoryMix?.duplicateDaily = stats.duplicateDaily;
      run.events = learning ? memory.events.length : 0;
      run.local = c.rows.keys.where((id) => id.startsWith('local:')).length;
      run.terms = c.searchTerms;
      run.platforms = c.searchedPlatforms;
      run.platformResults = c.returned;
      run.discovered = c.discovered.length;
      run.failures = c.failures;
    }
    if (picks.isEmpty) return const [];
    final artists = <String, int>{};
    final proposed = await plugin.rank(op, [
      for (final p in picks)
        {
          'artist': artists.putIfAbsent(
            c.rows[p.id]!.artist.toLowerCase(),
            () => artists.length,
          ),
          'score': (p.score * 100).round().clamp(-1000000, 1000000),
          'familiar':
              c.recent.contains(p.id) ||
              c.favorites.contains(p.id) ||
              c.playlists.contains(p.id),
          'recent': c.recent.contains(p.id),
        },
    ]);
    op.check();
    final order = [
      for (final i in proposed)
        if (!picks[i].demoted) i,
      for (final i in proposed)
        if (picks[i].demoted) i,
    ];
    if (run != null) {
      for (final i in order.take(limit)) {
        final pick = picks[i];
        if (pick.songWeight + pick.artistWeight + pick.tagWeight > 0) {
          run.byListening.add(pick.id);
        }
        if (pick.noteWeight > 0) run.influenced.add(pick.id);
        if (c.favorites.contains(pick.id)) run.favorites.add(pick.id);
      }
    }
    run?.order = [
      for (final i in order.take(limit))
        (
          pick: picks[i],
          title: c.rows[picks[i].id]!.title,
          artist: c.rows[picks[i].id]!.artist,
          rank: i + 1,
        ),
    ];
    return [
      for (final i in order.take(limit))
        (id: picks[i].id, row: c.rows[picks[i].id]!, reason: picks[i].reason),
    ];
  }

  /// Text interpretation and consented music-memory ranking are separate requests.
  Future<void> generate({
    String text = '',
    SenseIntent? template,
    bool useAi = false,
    SenseTarget? mixTarget,
    bool remix = false,
    bool automatic = false,
    bool retryDaily = false,
    bool refresh = false,
    SearchConsent? search,
    int limit = 20,
  }) async {
    final plugin = _active;
    if (!ready || plugin == null || !plugin.active || _disposed) return;
    cancel();
    final op = _flight = AccountOperation();
    _autoRunning = automatic;
    // Decide once. A local request must never escalate to an AI request if
    // the model, learning readiness or consent changes while awaiting I/O.
    final useDailyAI = automatic && canDaily;
    final memoryDaily = automatic && !useDailyAI && hasMusicWorkspace;
    final previousMix = memoryDaily && retryDaily && showingMemoryMix
        ? previewRun?.memoryMix
        : null;
    final reshuffle =
        previousMix != null && previousMix.day == listeningDay(DateTime.now());
    final previousWorks = <String>{
      if (reshuffle)
        for (final pick in results) senseWork(pick.row.title),
    };
    previewRun = null;
    final anchor = deck.current;
    final shortcut = template?.mode == SenseMode.similar;
    final discover =
        template?.mode == SenseMode.discover &&
        search != null &&
        canSearchPlatforms;
    final expected = (useAi || shortcut || discover) && hasModel
        ? senseTarget(ai!)
        : null;
    var tokens = 0, estimated = false;
    final wantsModel = useAi && template == null && text.trim().isNotEmpty;
    final editor =
        (wantsModel || shortcut || discover) &&
        mixTarget != null &&
        hasMusicWorkspace;
    if (editor) {
      activity = SenseActivity(
        shortcut
            ? (english ? 'Similar to the current song' : '和当前歌曲相似')
            : discover
            ? (english
                  ? 'Discover new songs based on my music memory'
                  : '根据我的音乐记忆，发现没听过的歌')
            : text.trim(),
        english,
        similarShortcut: shortcut,
        discoverShortcut: discover,
      );
      activity!.step(
        refresh
            ? (english ? 'Loading playlists' : '正在载入平台歌单')
            : (english ? 'Checking music memory' : '正在整理音乐记忆'),
      );
    }
    final flow = selectionProgress = activity ?? SenseActivity(text, english);
    if (!editor) {
      flow.step(
        automatic
            ? (english ? 'Preparing daily mix' : '准备每日推荐')
            : (english ? 'Preparing your library' : '整理曲库'),
      );
    }
    var fallback = false;
    dailyFailed = false;
    notice = null;
    final notes = <String>[];
    _emit();
    try {
      // Restoring a signed-in service can finish after the library is ready.
      // Do not replace a saved mix or spend tokens on a temporary local-only
      // snapshot. A source change cancels this run and _startOnce picks up
      // the new account revision.
      if (useDailyAI && daily.platformDiscovery ||
          memoryDaily && daily.memoryPlatforms) {
        final restoring = cloud.accounts.pendingCatalogRestore;
        if (restoring != null) {
          flow.step(english ? 'Restoring music accounts' : '正在恢复音乐平台连接');
          await op.wait(restoring);
          op.check();
        }
      }
      final c = _catalog();
      final memoryMix = memoryDaily
          ? MemoryMix(
              listeningDay(DateTime.now()),
              daily.memoryPlatforms && connected,
              daily.memorySearch,
            )
          : null;
      if (reshuffle) memoryMix?.dismissed.addAll(previousMix.dismissed);
      if (useDailyAI && canDaily && !retryDaily && _hasToday) {
        c.snapshot();
        // Older versions only persisted IDs. Try the platform once for missing rows.
        if (connected &&
            daily.platformDiscovery &&
            daily.ids.any(
              (id) =>
                  id.startsWith('cloud:') &&
                  daily.refs[id]?.remote == null &&
                  !c.rows.containsKey(id),
            )) {
          await c.loadDailySources(op);
          op.check();
          c.snapshot();
        }
        if (canDaily && _hasToday) {
          _restoreToday(c);
          return;
        }
      }
      if (useDailyAI && canDaily && daily.platformDiscovery && connected) {
        flow.step(english ? 'Loading platform recommendations' : '读取平台推荐');
        await c.loadDailySources(op, force: retryDaily);
      }
      if (refresh && !memoryDaily) {
        if (!editor) flow.step(english ? 'Loading playlists' : '读取平台歌单');
        await c.refresh(
          op,
          fullLibrary:
              hasMusicWorkspace && budget.limit == SenseBudget.unlimited,
        );
      }
      op.check();
      if (memoryMix != null && memoryMix.includePlatforms) {
        flow.step(english ? 'Finding music on connected services' : '从已登录平台找歌');
        await _prepareMemoryCatalog(c, memoryMix, op, refresh: retryDaily);
        op.check();
      } else {
        c.snapshot(
          includePlatforms: memoryMix?.includePlatforms ?? true,
          includeDaily: !memoryDaily,
        );
      }
      if (!editor) {
        flow.step(
          english ? 'Checking preferences' : '核对偏好与排除项',
          english
              ? '${c.rows.length} tracks loaded'
              : '已载入 ${c.rows.length} 首歌',
        );
      }
      if (remix) c.reuse(_matches);
      var next =
          template ??
          parseSenseIntent(
            text,
            artists: c.rows.values.map((row) => row.artist),
          );
      if (automatic && next.mode == SenseMode.auto) {
        next = next.copyWith(mode: SenseMode.discover);
      }
      final similar = next.mode == SenseMode.similar;
      if (similar &&
          (anchor == null ||
              anchor != deck.current ||
              !c.rows.containsKey(senseTrackId(anchor)))) {
        notice = anchor == null
            ? (english ? 'Play a song first' : '请先播放一首歌')
            : (english
                  ? 'Current track changed or is unavailable. Please retry.'
                  : '当前歌曲已切换或不在可用曲库中，请重新选歌');
        flow.finish(0, failed: true);
        results = const [];
        generated = false;
        return;
      }
      final runEditor = editor ? SenseRun(plugin.id, next) : null;
      List<SenseResult>? curated;
      if (editor) {
        final result = await _editorMix(
          shortcut || discover ? activity!.request : text,
          next,
          c,
          plugin,
          op,
          runEditor!,
          mixTarget,
          search,
          limit.clamp(1, 20),
          notes,
          anchor: similar ? anchor : null,
          avoid: remix
              ? {
                  ...results.map((s) => senseWork(s.row.title)),
                  ..._removed
                      .map((id) => c.rows[id])
                      .nonNulls
                      .map((s) => senseWork(s.title)),
                }
              : const {},
        );
        op.check();
        curated = result.isEmpty ? null : result;
        fallback = curated == null;
        tokens = runEditor.tokens;
        estimated = runEditor.estimated;
      } else if (wantsModel) {
        try {
          if (expected == null || !hasModel) throw StateError('AI unavailable');
          flow.step(english ? 'Understanding your request' : '理解选歌要求');
          final reply = await budget.generate(
            ai!,
            sensePrompt(text, discovery: search != null),
            op,
            purpose: AiPurpose.intent,
            onText: flow.receive,
            onConnectionAttempt: flow.connectionAttempt,
            onAccepted: flow.accepted,
            expected: expected,
            onUsage: (used, approximate) {
              tokens = used;
              estimated = approximate;
            },
          );
          op.check();
          next = parseSenseReply(
            reply,
            local: next,
            discovery: search != null,
            text: text,
          );
        } catch (e) {
          op.check();
          flow.markFailure();
          fallback = true;
          notes.add(
            e is StateError ? 'AI 不可用或预算不足，已改用本地解析' : 'AI 解析失败，已改用本地解析',
          );
        }
      }
      if (!editor &&
          template == null &&
          describeIntent(next).isEmpty &&
          next.queries.isEmpty) {
        final named = senseDirectRequest(text);
        if (named == null) {
          notice = english
              ? 'Try an artist, a song title or a style.'
              : '暂时没理解，试试歌手名、《歌名》或曲风。';
          results = const [];
          showingDaily = false;
          generated = false;
          savedName = null;
          missing = const [];
          _matches = const {};
          _removed = const {};
          intent = const SenseIntent();
          return;
        }
        if (named.isNotEmpty) next = next.copyWith(keyword: named);
      }
      if (!editor && !similar && search != null) {
        final terms = <String>{
          if (next.keyword.isNotEmpty) next.keyword,
          if (next.artist.isNotEmpty) next.artist,
          if (next.referenceArtist.isNotEmpty &&
              next.referenceArtist != next.excludedArtist)
            next.referenceArtist,
          ...next.queries,
          if (next.referenceArtist.isEmpty &&
              (template == null || next.queries.isEmpty) &&
              next.tags.isNotEmpty)
            next.tags.join(' '),
        };
        if (terms.isEmpty) {
          final top = await _rank(c, plugin, op, next, limit: 3);
          terms.addAll(top.map((p) => p.row.artist));
        }
        final valid = terms
            .where(
              (t) =>
                  t.trim().isNotEmpty &&
                  t.length <= 64 &&
                  !t.contains(RegExp(r'[\\/:?@\x00-\x1f]')),
            )
            .take(3)
            .toList();
        if (valid.isEmpty) {
          notes.add('没有合适的检索词，请指定歌手或《歌名》');
        } else if (!c.sources.any(
          (s) => cloud.catalog.supportsSearch(s, artists: false),
        )) {
          notes.add('没有已连接且可搜索播放的平台');
        } else {
          flow.step(english ? 'Checking catalog matches' : '查找平台匹配歌曲');
          await c.search(valid, op, (terms, platforms) async {
            if (memory.alwaysAllowSearch) return true;
            if (!await search(terms, platforms)) return false;
            // A dismissed request or account change invalidates the prompt.
            op.check();
            try {
              await memory.setAlwaysAllowSearch(true);
            } on FileSystemException {
              notes.add(
                english
                    ? 'Could not save search permission on this device.'
                    : '未能在本机保存联网找歌授权',
              );
            }
            return memory.alwaysAllowSearch;
          });
        }
      }
      op.check();
      final run = curated == null ? SenseRun(plugin.id, next) : runEditor!;
      if (wantsModel || editor) {
        run.model = expected?.model;
        run.fallback = fallback;
        run.tokens = tokens;
        run.estimated = estimated;
      }
      final auto = useDailyAI && canDaily;
      run.memoryMix = memoryMix;
      if (auto &&
          !retryDaily &&
          daily.attempt != _date(DateTime.now()) &&
          daily.day != _date(DateTime.now())) {
        try {
          await _updateProfile(c, op, senseTarget(ai!));
        } on FormatException {
          // Unchanged or insufficient evidence leaves the existing profile intact.
        } catch (_) {
          op.check();
          flow.markFailure();
          notes.add(english ? 'Profile update deferred' : '画像更新暂缓，保留已有记忆');
        }
      }
      op.check();
      final manual = !automatic && !editor && !wantsModel && mixTarget != null;
      final guard = manual ? _mixGuard : null;
      final excluded = <String>{
        if (remix || reshuffle) ..._removed,
        if (remix && editor) ...results.map((s) => s.id),
        if (automatic || next.mode == SenseMode.discover) ...c.favorites,
        if (automatic || next.mode == SenseMode.discover) ...c.recent,
        if ((automatic || next.mode == SenseMode.discover) && learning)
          ...memory.events
              .where(
                (e) =>
                    e.reason == 'listen' ||
                    e.reason == 'completed' ||
                    e.reason == 'skip',
              )
              .map((e) => e.id),
      };
      if (!editor) flow.step(english ? 'Filtering and ranking' : '筛选、去重并排序');
      var picks =
          curated ??
          await _rank(
            c,
            plugin,
            op,
            next,
            run: run,
            dailyDiscovery:
                (auto && daily.platformDiscovery && connected) ||
                memoryMix?.includePlatforms == true,
            dailySeed: retryDaily ? null : memoryMix?.day,
            omitTitles: memoryMix?.dismissed ?? const {},
            exclude: excluded,
            searchGoal: hasMusicWorkspace && search != null
                ? (limit < 20 ? limit : PlatformCatalog.songBatchSize)
                : null,
            limit: auto || manual || memoryDaily ? 64 : limit.clamp(1, 64),
          );
      op.check();
      if (!plugin.active || _disposed) return;
      showingDaily = false;
      if (memoryMix != null) {
        picks = _memorySelection(
          picks,
          run,
          memoryMix,
          daily.count,
          previousWorks,
        );
        if (memoryMix.failures > 0) {
          notes.add(
            english
                ? 'Some services did not respond. Showing available tracks.'
                : '部分平台未能返回结果，已从可用曲库选歌',
          );
        }
      }
      if (manual && picks.isNotEmpty) {
        final count = limit.clamp(1, picks.length);
        run.model = mixTarget.model;
        try {
          picks = await _selectMix(
            c,
            picks,
            op,
            run,
            mixTarget,
            count,
            guard!,
            anchor,
          );
        } catch (error) {
          op.check();
          flow.markFailure();
          run.fallback = true;
          picks = picks.take(count).toList();
          notes.add(
            english
                ? 'AI unavailable. Showing local picks.'
                : error is StateError
                ? '今日 AI 额度不足，已使用本地推荐'
                : 'AI 选歌未完成，已使用本地推荐',
          );
        }
        final order = {for (final entry in run.order) entry.pick.id: entry};
        run.order = [for (final pick in picks) order[pick.id]!];
      }
      if (auto && canDaily) {
        try {
          picks = await _mixToday(
            c,
            picks,
            op,
            run,
            plugin,
            excluded,
            retry: retryDaily,
          );
          op.check();
          run.personalizedDaily = daily.personalized;
          showingDaily = true;
        } catch (error, stack) {
          op.check();
          if (error is! _DailyIssue) {
            diagnosticLog.record(
              DiagnosticEvent.senseSelectionFailed,
              stage: _SelectionStage.daily,
              source: ai?.selected,
              result: error is AiException ? error : null,
              error: error,
              stack: stack,
            );
          }
          flow.markFailure();
          dailyFailed = true;
          run.fallback = true;
          final reason = _dailyFailure(error);
          if (retryDaily && canDaily && _hasToday) {
            _restoreToday(c);
            notice = english
                ? 'Refresh failed · $reason · Kept today’s mix'
                : '刷新失败 · $reason · 已保留今日歌单';
            return;
          }
          picks = picks.take(daily.count).toList();
          if (daily.attempt == _date(DateTime.now()) && error is! _DailyIssue) {
            daily.failure = reason;
            await daily.save().catchError((_) {});
            op.check();
          }
          notes.add(
            english
                ? 'Daily AI mix · $reason${picks.isEmpty ? "" : " · Local picks shown"}'
                : '每日 AI 推荐 · $reason${picks.isEmpty ? "" : " · 已改用本地推荐"}',
          );
        }
      }
      op.check();
      if (similar && deck.current != anchor) throw AiException.cancelled;
      if (similar) {
        picks = diverseSimilar(
          picks,
          anchor!.artist,
          limit,
          (p) => p.row.artist,
        );
      }
      if (automatic || similar) {
        final order = {for (final entry in run.order) entry.pick.id: entry};
        run.order = [for (final pick in picks) ?order[pick.id]];
      }
      previewRun = run;
      _matches = c.discoveries;
      if (!remix && !reshuffle) _removed = const {};
      intent = next;
      results = picks;
      generated = true;
      savedName = null;
      missing = const [];
      if (!automatic &&
          !editor &&
          hasMusicWorkspace &&
          c.searchTerms.isNotEmpty &&
          picks.isNotEmpty &&
          picks.length < limit.clamp(1, 64)) {
        notes.add(
          english
              ? 'Catalogs returned ${c.returned} results. After filtering and deduplication, ${picks.length} tracks match across all sources.'
              : '平台返回 ${c.returned} 条结果，合并已有曲库并筛选去重后，找到 ${picks.length} 首符合条件的歌',
        );
      }
      if (c.failures > 0 &&
          (!showingDaily ||
              picks.any((r) => r.row is CloudMusicRow) ||
              c.failures > c.dailyFailures)) {
        notes.add(english ? 'Some platform requests failed.' : '部分平台未能返回结果');
      }
      if (editor && fallback && picks.isNotEmpty) {
        notes.add(english ? 'Showing local picks' : '已改用本地选歌');
      }
      if (similar && picks.isEmpty && editor) {
        notes.add(
          english
              ? 'No verified matches by other artists. Try connecting a catalog.'
              : '没有找到可核实的其他歌手的相似作品，可尝试连接更多曲库。',
        );
      } else if (automatic && picks.isEmpty && !dailyFailed) {
        notes.add(
          english
              ? 'No unheard tracks outside your favorites are available.'
              : '已排除收藏和收听记录，当前没有可推荐的新作品。',
        );
      } else if (picks.isEmpty && !editor && !dailyFailed) {
        notes.add(switch (next.mode) {
          SenseMode.resume => '找不到对应的听歌记录，请开启学习后积累收听记录',
          SenseMode.similar when deck.current == null => '请先播放一首歌',
          SenseMode.similar => '当前曲库缺少有共同风格标签的其他歌手作品，可开启 AI 和联网找歌',
          _ when next.referenceArtist.isNotEmpty =>
            '没找到${next.referenceArtist}或风格相近的歌曲，试试联网找歌或换个歌手',
          _ when search != null =>
            english
                ? 'No matching tracks. Try another search.'
                : '没有匹配的歌曲，试试其他关键词',
          _ => c.rows.isEmpty ? '暂无可播放歌曲，请导入音乐或连接平台' : '没有匹配的歌曲，试试联网找歌或减少限制',
        });
      }
      notice = notes.isEmpty ? null : notes.join(' · ');
      flow.finish(picks.length, fallback: fallback || run.fallback);
    } catch (error, stack) {
      if (identical(_flight, op)) {
        diagnosticLog.record(
          DiagnosticEvent.senseSelectionFailed,
          stage: _SelectionStage.preview,
          error: error,
          stack: stack,
          result: error is AiException ? error : null,
        );
        final stage = activity?.status ?? (english ? 'Selection' : '选歌');
        notice = switch (error) {
          AiException.cancelled when anchor != deck.current =>
            english ? "Current track changed. Please retry." : "当前歌曲已切换，请重新选歌",
          AiException.cancelled =>
            english
                ? 'AI settings or music memory changed. Please retry.'
                : 'AI 设置或音乐记忆已变化，请重新选歌',
          AiException e => english ? e.english : e.message,
          FileSystemException() =>
            english ? 'Cannot access local music data' : '无法读写本地音乐数据',
          TimeoutException() => english ? '$stage timed out' : '$stage 超时，请重试',
          _ => english ? '$stage failed. Please retry.' : '$stage 未完成，请重试',
        };
        flow.finish(0, failed: true);
        if (activity != null) {
          results = const [];
          showingDaily = false;
          generated = false;
          _matches = const {};
          missing = const [];
          savedName = null;
        }
      }
    } finally {
      if (identical(_flight, op)) {
        _autoRunning = false;
        _flight = null;
        _emit();
      }
    }
  }

  void remove(String id) {
    if (showingMemoryMix) {
      for (final pick in results) {
        if (pick.id == id) previewRun!.memoryMix!.dismissed.add(pick.row.title);
      }
    }
    _removed = {..._removed, id};
    results = results.where((p) => p.id != id).toList();
    _emit();
  }

  Future<void> save(String name) => book.saveMix(name, [
    for (final p in results) MixRef.fromRow(p.id, p.row),
  ]);
  void openMix(String name) {
    previewRun = null;
    cancel();
    _matches = const {};
    _removed = const {};
    final c = _catalog()..snapshot();
    final sources = c.sources;
    final absent = <String>[], items = <SenseResult>[];
    for (final ref in book.mixes[name] ?? const <MixRef>[]) {
      final row = ref.resolve(c.rows, sources, player);
      if (row == null) {
        absent.add(ref.title);
        continue;
      }
      items.add((id: ref.id, row: row, reason: name));
    }
    missing = absent;
    results = items;
    showingDaily = false;
    savedName = name;
    intent = const SenseIntent();
    generated = true;
    dailyFailed = false;
    notice = null;
    _emit();
  }

  bool _valid(List<SenseResult> list) {
    if (_disposed || _active?.active != true) return false;
    final c = _catalog();
    final paths = store.allTracks.map((t) => t.path).toSet();
    return list.every(
      (p) =>
          c.key(p.row) == p.id &&
          switch (p.row) {
            LocalMusicRow(:final track) => paths.contains(track.path),
            CloudMusicRow() => player.canQueue(p.row),
          },
    );
  }

  Future<void> play({int? index, bool continuous = false}) async {
    final list = results;
    final start = index ?? 0;
    if (start < 0 || start >= list.length || busy) return;
    if (!_valid(list)) throw StateError('曲库或平台已变更，请重新生成');
    stopRadio();
    _receipt = null;
    final epoch = _epoch;
    final plan = intent;
    final matches = _matches, removed = _removed;
    if (continuous && deck.mode != PlayMode.sequential) {
      await deck.setMode(PlayMode.sequential);
    }
    if (epoch != _epoch || !_valid(list)) return;
    await player.playRows(
      list.map((p) => p.row).toList(),
      start,
      pickedTrack: index != null,
      recommendationScene: savedName == null ? plan.scene : null,
    );
    if (continuous &&
        epoch == _epoch &&
        _valid(list) &&
        deck.current != null &&
        player.matchesRow(list[start].row, deck.current)) {
      _radio = plan;
      _radioMatches = matches;
      _radioRemoved = removed;
      _radioPlugin = _active;
      _queue = deck.tracks;
      _skips = 0;
      _onQueue();
    }
    _emit();
  }

  Future<void> append() async {
    final list = results;
    if (list.isEmpty || busy) return;
    if (deck.current == null) {
      return play();
    }
    if (!_valid(list)) throw StateError('曲库或平台已变更，请重新生成');
    stopRadio();
    final epoch = _epoch;
    final receipt = await player.appendRows(
      list.map((p) => p.row).toList(),
      recommendationScene: savedName == null ? intent.scene : null,
      stillValid: () => epoch == _epoch && _valid(list),
    );
    if (epoch != _epoch) return;
    if (receipt == null) throw StateError('队列已变化或已满，请重试');
    _receipt = receipt;
    _emit();
  }

  Future<void> undo() async {
    final last = _receipt;
    _receipt = null;
    stopRadio();
    final count = await last?.undo() ?? 0;
    notice = count == 0 ? '队列已变动，无法撤销' : '已撤回 $count 首';
    _emit();
  }

  void stopRadio() {
    _epoch++;
    _radioMatches = const {};
    _radioRemoved = const {};
    _radio = null;
    _queue = null;
    _radioPlugin = null;
    _refill?.cancel();
    _refill = null;
    radioHint = null;
    _emit();
  }

  void _onQueue() {
    if (_disposed || _appending) return;
    if (_receipt?.canUndo == false) {
      _receipt = null;
      _emit();
    }
    if (!radio) return;
    if (!canExtend || !identical(deck.tracks, _queue)) {
      stopRadio();
      return;
    }
    if (deck.playing &&
        deck.tracks.length - deck.index <= 3 &&
        _refill == null) {
      unawaited(_extend());
    }
  }

  /// Refills never invoke a model or submit a new search. A changed queue
  /// stops the session instead of fighting manual insertions or edits.
  Future<void> _extend() async {
    final plugin = _radioPlugin;
    if (plugin == null || !plugin.active) return;
    final op = _refill = AccountOperation();
    final snapshot = deck.tracks;
    bool valid() =>
        identical(op, _refill) &&
        plugin.active &&
        identical(snapshot, deck.tracks) &&
        !_disposed;
    try {
      final c = _catalog()
        ..snapshot()
        ..reuse(_radioMatches);
      final run = SenseRun(plugin.id, _radio!);
      final more = await _rank(
        c,
        plugin,
        op,
        _radio!,
        run: run,
        exclude: {
          ...snapshot.map(senseTrackId).nonNulls,
          ..._radioRemoved,
          if (_radio!.mode == SenseMode.discover) ...c.favorites,
          if (_radio!.mode == SenseMode.discover) ...c.recent,
        },
        limit: 10,
      );
      if (!valid()) return;
      refillRun = run;
      if (more.isEmpty) {
        stopRadio();
        notice = '已播至本次推荐末尾，暂时没有更多匹配的歌';
        return;
      }
      _appending = true;
      final receipt = await player.appendRows(
        more.map((p) => p.row).toList(),
        recommendationScene: _radio!.scene,
        stillValid: () => valid() && _valid(more),
      );
      if (!identical(op, _refill)) return;
      if (receipt == null) {
        stopRadio();
        return;
      }
      _receipt = receipt;
      _queue = deck.tracks;
    } catch (_) {
      if (valid()) {
        stopRadio();
        notice = '智能续播已停止，现有队列不变';
      }
    } finally {
      _appending = false;
      if (_refill == op) _refill = null;
      _emit();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _rollover?.cancel();
    store.audio?.readTaste = null;
    store.rotationPreferences = null;
    store.audio?.tasteChanges = null;
    memory.removeListener(_checkPrivacy);
    store.removeListener(_checkPrivacy);
    plugins.removeListener(_onSources);
    cloud.removeListener(_onSources);
    deck.removeListener(_onQueue);
    _end.cancel();
    cancel();
    stopRadio();
    _scheduled = false;
    memory.onCleared = null;
    memory.onRecorded = null;
    journal.onEdit = null;
    store.onBookmarkChanged = null;
    cloud.onFavoriteChanged = null;
    _followUp?.cancel();
    pulse.dispose();
    journal.dispose();
    memory.dispose();
    budget.dispose();
    tags.dispose();
    book.dispose();
    super.dispose();
  }
}
