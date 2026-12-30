import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'accounts/models.dart' show AccountPlatform;
import 'diagnostic_log.dart';
import 'lyric_readings.dart';
import 'playback.dart';

/// Local identifiers are only used as cache keys. Never send file paths,
/// credentials or arbitrary URLs embedded in tags to a search service.
String _publicField(String input) {
  final s = input.trim();
  if (s.length > 256 ||
      s.contains(
        RegExp(r'[\x00-\x1f\\]|://|^(?:/|~/|\.\.?/|file:)|/[^/ ]+/'),
      )) {
    return '';
  }
  return s;
}

({LyricSource source, String id})? _recording(LibraryTrack track) {
  if (track is! TransientTrack || track.musicRow == null) return null;
  final row = track.musicRow!;
  final id = row.item.id;
  switch (row.source.platform) {
    case AccountPlatform.netease:
      return RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(id)
          ? (source: LyricSource.netease, id: id)
          : null;
    case AccountPlatform.qq:
      final uri = Uri.tryParse(id);
      final detail = uri?.scheme == 'https' && uri?.host == 'y.qq.com'
          ? RegExp(r'^/n/ryqq(?:_v2)?/songDetail/([A-Za-z0-9]{14})$')
                .firstMatch(uri!.path)
                ?.group(1)
          : null;
      final mid = detail ?? id;
      return RegExp(r'^[A-Za-z0-9]{14}$').hasMatch(mid)
          ? (source: LyricSource.qq, id: mid)
          : null;
    default:
      return null;
  }
}

LyricQuery _metadata(LibraryTrack track, int duration) {
  var title = _publicField(track.title);
  var artist = _publicField(track.artist);
  if (artist.isEmpty) {
    final parts = title.split(' - ');
    if (parts.length == 2 && parts.every((s) => s.trim().isNotEmpty)) {
      artist = parts.first.trim();
      title = parts.last.trim();
    }
  }
  return LyricQuery(
    title: title,
    artist: artist,
    album: _publicField(track.album),
    durationMs: duration,
    recording: _recording(track),
  );
}

enum LyricLanguage {
  automatic('自动', ''),
  simplifiedChinese('简体中文', 'zh-hans'),
  traditionalChinese('繁體中文', 'zh-hant'),
  english('English', 'en'),
  japanese('日本語', 'ja'),
  korean('한국어', 'ko');

  const LyricLanguage(this.label, this.tag);
  final String label;
  final String tag;

  bool matches(String language) {
    final value = language.toLowerCase();
    if (value == tag || value.startsWith('$tag-')) return true;
    return switch (this) {
      simplifiedChinese => const {'zh', 'zh-cn', 'zh-sg'}.contains(value),
      traditionalChinese => const {'zh-tw', 'zh-hk', 'zh-mo'}.contains(value),
      _ => false,
    };
  }
}

String _trackKey(LibraryTrack track) {
  // Cloud paths are random playback handles, regenerated on every queue
  // restore. Use the same catalog identity for prefetch, pins and replay.
  if (track is TransientTrack) {
    final row = track.musicRow;
    if (row != null && row.item.id.isNotEmpty) {
      return jsonEncode(['cloud-v1', track.historyAccount, row.key]);
    }
  }
  return jsonEncode([
    track.path,
    track.title,
    track.artist,
    track.album,
    track.durationMs,
  ]);
}

/// A single speculative request. Only the foreground controller may publish
/// or persist the result, even when the queue changes during a fetch.
class _UpcomingLyrics {
  _UpcomingLyrics(this.track);
  final LibraryTrack track;
  final lookup = LyricLookup();
  final formats = <(LyricSource, String), String>{};
  List<LyricMatch> matches = const [];
  late final Future<StoredLyrics?> cache;
  late final Future<ResolvedLyrics?> result;
}

typedef LyricsDisplay = ({
  bool words,
  bool translation,
  bool romanization,
  LyricLanguage language,
});

final class LyricsController extends ChangeNotifier {
  LyricsController(
    this.deck, {
    Directory? root,
    Iterable<LyricProvider> providers = lyricCatalog,
    this.debounce = const Duration(milliseconds: 240),
    this.progressive = false,
  }) : _store = LyricStore(root),
       _catalog = {for (final p in providers) p.source: p} {
    deck.addListener(_trackChanged);
    initialized = _initialize();
  }

  final Deck deck;
  final Duration debounce;
  final bool progressive;
  final Map<LyricSource, LyricProvider> _catalog;
  final LyricStore _store;
  late final Future<void> initialized;
  bool ready = false;
  bool busy = false;
  bool cached = false;
  bool manual = false;
  String message = '';
  Map<LyricSource, String> failures = const {};
  LyricMatch? selected;
  List<LyricMatch> candidates = const [];
  LyricTimeline? _currentTimeline;
  LyricTimeline? get _timeline => _currentTimeline;
  set _timeline(LyricTimeline? timeline) {
    _currentTimeline = timeline;
    _refreshReadings();
  }

  ReadingMode _readingMode = ReadingMode.automatic;
  ReadingMode get readingMode => _readingMode;
  Map<LyricLine, String> _readings = const {};
  int _readingRevision = 0;
  // Subtitle content can change asynchronously without changing the timeline.
  int get readingRevision => _readingRevision;

  void _refreshReadings() {
    final request = ++_readingRevision;
    _readings = const {};
    if (!_display.romanization || lines.isEmpty) return;
    final metadata = '${_query?.title} ${_query?.album}';
    unawaited(
      missingReadings(lines, metadata, _readingMode)
          .then((result) {
            if (_disposed || request != _readingRevision || result.isEmpty) {
              return;
            }
            _readings = result;
            _readingRevision++;
            notifyListeners();
          })
          .catchError((Object error) {
            debugPrint(
              'Offline lyric readings unavailable: ${error.runtimeType}',
            );
          }),
    );
  }

  bool get instrumental => _timeline?.instrumental ?? false;
  bool get synced => _timeline?.synced ?? false;
  bool get wordSynced => _timeline?.wordSynced ?? false;
  LyricsDisplay _display = (
    words: true,
    translation: true,
    romanization: false,
    language: LyricLanguage.automatic,
  );
  LyricsDisplay get display => _display;
  bool get showWords => _display.words && wordSynced;

  static const maxOffsetMs = 10000;
  int _offset = 0;
  LyricSource? _preferred;
  int get offsetMs => _offset;
  LyricSource? get preferredSource => _preferred;
  LyricSource? get _activePreference =>
      _preferred != null && _active.containsKey(_preferred) ? _preferred : null;
  Iterable<LyricSource> get installedSources => _catalog.keys.where(installed);

  Duration playbackTimeFor(LyricLine line) =>
      Duration(milliseconds: (line.timeMs + _offset).clamp(0, 0x7fffffff));

  Future<void> setOffset(int milliseconds) async {
    await initialized;
    if (_disposed) return;
    final next = milliseconds.clamp(-maxOffsetMs, maxOffsetMs);
    if (next == _offset) return;
    _offset = next;
    notifyListeners();
    await _savePreferences();
  }

  Future<void> setPreferredSource(LyricSource? source) async {
    await initialized;
    if (_disposed || _preferred == source) return;
    if (source != null &&
        (!installed(source) || !_catalog.containsKey(source))) {
      throw StateError('请先安装该歌词插件');
    }
    _dropWarm();
    _preferred = source;
    _refresh();
    await _savePreferences();
  }

  Future<void> _savePreferences() => _store.writeDisplayPreferences({
    'words': _display.words,
    'translation': _display.translation,
    'romanization': _display.romanization,
    'readingMode': _readingMode.name,
    'language': _display.language.name,
    'offset': _offset,
    if (_preferred != null) 'preferredSource': _preferred!.name,
  });

  Future<void> setDisplay({
    bool? words,
    bool? translation,
    bool? romanization,
    ReadingMode? readingMode,
    LyricLanguage? language,
  }) async {
    await initialized;
    if (_disposed) return;
    final next = (
      words: words ?? _display.words,
      translation: translation ?? _display.translation,
      romanization: romanization ?? _display.romanization,
      language: language ?? _display.language,
    );
    final mode = readingMode ?? _readingMode;
    if (next == _display && mode == _readingMode) return;
    final changed =
        next.romanization != _display.romanization || mode != _readingMode;
    _display = next;
    _readingMode = mode;
    if (changed) _refreshReadings();
    notifyListeners();
    await _savePreferences();
  }

  String translationFor(LyricLine line) {
    if (!_display.translation) return '';
    final language = _display.language;
    if (language == LyricLanguage.automatic) {
      return line.translation.isEmpty
          ? line.translations.values.firstOrNull ?? ''
          : line.translation;
    }
    for (final entry in line.translations.entries) {
      if (language.matches(entry.key)) return entry.value;
    }
    if (line.translations.isEmpty &&
        language == LyricLanguage.simplifiedChinese &&
        const {
          LyricSource.netease,
          LyricSource.qq,
          LyricSource.soda,
          LyricSource.kugou,
        }.contains(selected?.candidate.source)) {
      return line.translation;
    }
    return '';
  }

  String romanizationFor(LyricLine line) =>
      _display.romanization ? _readings[line] ?? line.romanization : '';

  final _formats = <(LyricSource, String), String>{};
  final _previews = <(LyricSource, String), ResolvedLyrics>{};
  String? timingLabel(LyricMatch match) {
    final item = match.candidate;
    return _formats[(item.source, item.id)];
  }

  static List<LyricMatch> _withReview(
    List<LyricMatch> matches,
    LyricMatch reviewed,
  ) {
    final index = matches.indexWhere(
      (m) => identical(m.candidate, reviewed.candidate),
    );
    if (index == -1 || identical(matches[index], reviewed)) return matches;
    return List<LyricMatch>.of(matches)..[index] = reviewed;
  }

  void _recordFormat(LyricMatch match, LyricTimeline timeline) {
    candidates = _withReview(candidates, match);
    _formats[(match.candidate.source, match.candidate.id)] =
        timeline.timingLabel;
  }

  /// A candidate preview checks the format without changing the selected lyrics.
  Future<void> inspectTiming(LyricMatch match, LyricLookup preview) async {
    final candidate = match.candidate;
    final track = _query;
    final provider = _active[candidate.source];
    if (_disposed ||
        track == null ||
        provider == null ||
        !candidates.contains(match) ||
        timingLabel(match) != null) {
      return;
    }
    final payload = await preview.fetch(provider, candidate);
    if (payload == null ||
        _disposed ||
        !identical(_query, track) ||
        !enabled(candidate.source) ||
        !candidates.contains(match)) {
      return;
    }
    final timeline = LyricTimeline.parse(payload, durationMs: track.durationMs);
    if (!timeline.usable) return;
    _previews[(candidate.source, candidate.id)] = (
      match: match,
      payload: payload,
      timeline: timeline,
    );
    if (_previews.length > 6) _previews.remove(_previews.keys.first);
    _recordFormat(
      reviewLyricHeading(match, timeline.lines.firstOrNull?.text),
      timeline,
    );
    notifyListeners();
  }

  List<LyricLine> get lines => _timeline?.lines ?? const [];
  int activeIndex(Duration position) =>
      _timeline?.activeIndex(position - Duration(milliseconds: _offset)) ?? -1;

  bool installed(LyricSource source) => _store.installed(source);
  bool enabled(LyricSource source) => _store.enabled(source);
  Set<String> domains(LyricSource source) =>
      _catalog[source]?.hosts ?? const {};
  Map<LyricSource, LyricProvider> get _active => {
    for (final p in _catalog.values)
      if (enabled(p.source)) p.source: p,
  };

  bool _disposed = false;
  bool _changing = false;
  Timer? _timer;
  Completer<void>? _delay;
  Timer? _warmTimer;
  _UpcomingLyrics? _warm;
  LyricLookup? _lookup;
  LibraryTrack? _track;
  LyricQuery? _query;
  String _key = '';
  String get searchHint => _query?.keyword ?? '';

  Future<void> _initialize() async {
    try {
      final saved = await _store.readDisplayPreferences();
      if (saved case final Map values) {
        if (values['offset'] case final int offset) {
          _offset = offset.clamp(-maxOffsetMs, maxOffsetMs);
        }
        _readingMode =
            ReadingMode.values.asNameMap()[values['readingMode']] ??
            ReadingMode.automatic;
        _preferred = LyricSource.values.asNameMap()[values['preferredSource']];
        _display = (
          words: values['words'] != false,
          translation: values['translation'] != false,
          romanization: values['romanization'] == true,
          language:
              LyricLanguage.values.asNameMap()[values['language']] ??
              LyricLanguage.automatic,
        );
      }
      await _store.load(_catalog.values);
    } catch (_) {
      if (_disposed) return;
      ready = true;
      message = '无法读取本地歌词源设置';
      notifyListeners();
      return;
    }
    if (_disposed) return;
    ready = true;
    _refresh();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _delay?.complete();
    _delay = null;
    _lookup?.close();
    _lookup = null;
    busy = false;
  }

  void _clearSelection() {
    _formats.clear();
    _previews.clear();
    _timeline = null;
    cached = manual = false;
    selected = null;
  }

  void _trackChanged() {
    if (!ready || _disposed || _changing) return;
    final track = deck.current;
    if (track == _track &&
        !(_query?.durationMs == 0 && deck.duration.inMilliseconds > 0)) {
      _scheduleWarm();
      return;
    }
    _refresh();
  }

  bool _fresh(StoredLyrics entry) =>
      entry.manual ||
      (entry.scoreRanked &&
          entry.matchRevision == lyricMatchRevision &&
          entry.preferredSource == _activePreference &&
          _active.keys.every(entry.checkedSources.contains));

  void _dropWarm() {
    _warmTimer?.cancel();
    _warmTimer = null;
    _warm?.lookup.close();
    _warm = null;
  }

  void _scheduleWarm() {
    if (_disposed || _changing) return;
    // A decoder may briefly pause before announcing the next track.
    if (!deck.playing && _warm == null) return;
    final next = _active.isNotEmpty ? deck.upcomingTrack : null;
    if (_warm != null && next == _warm!.track) return;
    _dropWarm();
    if (!deck.playing || busy || next == null || next == _track) return;
    final job = _warm = _UpcomingLyrics(next);
    // Let the current song settle before sending metadata to enabled sources.
    _warmTimer = Timer(const Duration(milliseconds: 650), () {
      _warmTimer = null;
      if (!deck.playing) {
        _dropWarm();
        return;
      }
      job.cache = _store.read(_trackKey(next));
      job.result = _preload(job);
    });
  }

  Future<ResolvedLyrics?> _preload(_UpcomingLyrics job) async {
    try {
      final track = job.track;
      final query = _metadata(track, track.durationMs);
      final entry = await job.cache;
      if (query.title.isEmpty ||
          (entry != null &&
              _fresh(entry) &&
              LyricTimeline.parse(
                entry.payload,
                durationMs: query.durationMs,
              ).usable)) {
        return null;
      }
      if (_warm != job && _lookup != job.lookup) return null;
      final providers = _active;
      final preferred = _activePreference;
      job.matches = await job.lookup.searchMatches(providers.values, query);
      if (_warm != job && _lookup != job.lookup) return null;
      return await resolveLyrics(
        job.lookup,
        providers,
        job.matches,
        query.durationMs,
        preferredSource: preferred,
        onFetched: (item) {
          final c = item.match.candidate;
          job.formats[(c.source, c.id)] = item.timeline.timingLabel;
          job.matches = _withReview(job.matches, item.match);
        },
      );
    } catch (_) {
      // A failed speculation must not prevent a normal foreground lookup.
      return null;
    }
  }

  void _refresh() {
    _cancel();
    _clearSelection();
    candidates = const [];
    failures = const {};
    message = '';
    final track = _track = deck.current;
    _query = null;
    if (track != null) {
      final ms = track.durationMs > 0
          ? track.durationMs
          : deck.duration.inMilliseconds;
      _query = _metadata(track, ms);
      _key = _trackKey(track);
      if (_active.isNotEmpty) {
        final warm = _warm;
        if (warm != null &&
            _warmTimer == null &&
            warm.track == track &&
            warm.track.durationMs == ms) {
          _warm = null;
          unawaited(_automatic(warm: warm));
        } else {
          _dropWarm();
          unawaited(_automatic());
        }
        return;
      }
    } else {
      _dropWarm();
    }
    notifyListeners();
  }

  Future<void> install(Iterable<LyricSource> sources) => _configure(() async {
    for (final source in sources.toSet()) {
      final provider = _catalog[source];
      if (provider != null && !installed(source)) {
        await _store.install(provider);
      }
    }
  });

  Future<void> setEnabled(LyricSource source, bool value) =>
      _configure(() => _store.setEnabled(source, value));

  Future<void> uninstall(LyricSource source) => _configure(() async {
    await _store.uninstall(source);
    if (_preferred == source) {
      _preferred = null;
      await _savePreferences();
    }
  });

  Future<void> _configure(Future<void> Function() action) async {
    await initialized;
    if (_disposed || _changing) return;
    _dropWarm();
    _changing = true;
    _cancel();
    busy = true;
    notifyListeners();
    var failed = false;
    try {
      await action();
    } catch (_) {
      failed = true;
    } finally {
      _changing = false;
      if (!_disposed) {
        _refresh();
        if (failed) {
          message = '无法保存歌词源设置，请检查本机存储空间';
          notifyListeners();
        }
      }
    }
  }

  /// The owning lookup is also the generation token for every asynchronous
  /// write to visible state. A late response never replaces the next track.
  Future<void> _run(
    Future<void> Function(LyricLookup) action, {
    LyricLookup? pending,
  }) async {
    if (_disposed || _changing || _query == null || _active.isEmpty) return;
    _cancel();
    final lookup = _lookup = pending ?? LyricLookup();
    busy = true;
    message = '';
    failures = const {};
    notifyListeners();
    try {
      await action(lookup);
    } catch (error, stack) {
      if (_lookup == lookup) {
        diagnosticLog.record(
          DiagnosticEvent.lyricsSourceFailed,
          error: error,
          stack: stack,
        );
        message = '未能加载歌词，请稍后重试';
      }
    } finally {
      lookup.close();
      if (_lookup == lookup) {
        for (final source in lookup.failures.keys) {
          diagnosticLog.record(
            DiagnosticEvent.lyricsSourceFailed,
            source: source,
          );
        }
        failures = Map.unmodifiable(lookup.failures);
        busy = false;
        _lookup = null;
        _scheduleWarm();
        notifyListeners();
      }
    }
  }

  Future<Map<LyricCachePart, LyricCacheUsage>> cacheUsage() =>
      _store.cacheUsage();

  Future<void> clearCache(Set<LyricCachePart> parts) async {
    await initialized;
    if (_disposed) return;
    if (_changing) throw StateError('歌词设置正在更新，请稍后再试');
    _dropWarm();
    _changing = true;
    _cancel();
    _previews.clear();
    _formats.clear();
    final track = _track;
    final key = _key;
    try {
      await _store.clearCache(parts);
      if (_disposed || deck.current != track) return;
      if (parts.contains(LyricCachePart.matches)) {
        _clearSelection();
      } else if (track != null && selected != null) {
        final remaining = await _store.read(key);
        if (!_disposed && deck.current == track && remaining != null) {
          _timeline = LyricTimeline.parse(
            remaining.payload,
            durationMs: _query?.durationMs ?? 0,
          );
        }
      }
    } finally {
      _changing = false;
      if (!_disposed) {
        if (deck.current != track) _refresh();
        notifyListeners();
      }
    }
  }

  Future<void> rematch() => _automatic(reset: true);

  // Show a reliable timeline while slower sources are still looking. The
  // full comparison still picks and caches the best result, and owns writes.
  void _showEarly(
    LyricLookup lookup,
    LyricMatch match,
    LyricPayload payload, [
    LyricTimeline? parsed,
  ]) {
    if (_lookup != lookup || _disposed || selected != null || !match.eligible) {
      return;
    }
    final duration = _query!.durationMs;
    final timeline =
        parsed ?? LyricTimeline.parse(payload, durationMs: duration);
    if (!timeline.synced ||
        !timeline.safeForAuto(duration) ||
        !identical(
          reviewLyricHeading(match, timeline.lines.firstOrNull?.text),
          match,
        )) {
      return;
    }
    selected = match;
    _timeline = timeline;
    _recordFormat(match, timeline);
    notifyListeners();
  }

  Future<void> _automatic({bool reset = false, _UpcomingLyrics? warm}) => _run((
    lookup,
  ) async {
    final track = _query!;
    final key = _key;
    final preferred = _activePreference;
    ResolvedLyrics? fallback;
    if (reset) {
      await _store.forget(key);
      if (_lookup != lookup) return;
      _clearSelection();
      candidates = const [];
    } else {
      final entry = await (warm?.cache ?? _store.read(key));
      if (_lookup != lookup) return;
      if (entry != null && enabled(entry.candidate.source)) {
        final match = rankLyrics(track, [entry.candidate]).single;
        final timeline = LyricTimeline.parse(
          entry.payload,
          durationMs: track.durationMs,
        );
        final reviewed = reviewLyricHeading(
          match,
          timeline.lines.firstOrNull?.text,
        );
        if (timeline.usable &&
            (entry.manual || (match.sameSong && identical(reviewed, match)))) {
          selected = match;
          _timeline = timeline;
          cached = true;
          manual = entry.manual;
          _recordFormat(match, timeline);
          if (_fresh(entry)) {
            return;
          }
          // Show cached lyrics immediately while checking newly enabled sources.
          fallback = (match: match, payload: entry.payload, timeline: timeline);
          notifyListeners();
        }
      }
    }
    if (track.title.isEmpty) {
      message = '缺少可搜索的歌名，请手动搜索';
      return;
    }
    ResolvedLyrics? result;
    if (warm != null) {
      result = await warm.result;
      if (_lookup != lookup) return;
      if (result != null) {
        candidates = warm.matches;
        _formats.addAll(warm.formats);
      } else {
        lookup.failures.clear();
      }
    }
    if (result == null) {
      if (!reset && warm == null && debounce > Duration.zero) {
        final delay = _delay = Completer<void>();
        _timer = Timer(debounce, () {
          _delay = null;
          delay.complete();
        });
        await delay.future;
        if (_lookup != lookup) return;
      }
      final providers = _active;
      final preview = progressive && selected == null && providers.length > 1;
      final matches = await lookup.searchMatches(
        providers.values,
        track,
        onPreview: preview
            ? (match, payload) => _showEarly(lookup, match, payload)
            : null,
      );
      if (_lookup != lookup) return;
      candidates = matches;
      notifyListeners();
      result = await resolveLyrics(
        lookup,
        providers,
        matches,
        track.durationMs,
        preferredSource: preferred,
        onFetched: (item) {
          if (_lookup != lookup) return;
          _recordFormat(item.match, item.timeline);
          if (progressive) {
            _showEarly(lookup, item.match, item.payload, item.timeline);
          }
        },
      );
      if (_lookup != lookup) return;
    }
    if (fallback != null &&
        (result == null ||
            !preferLyrics(
              result,
              fallback,
              durationMs: track.durationMs,
              preferredSource: preferred,
            ))) {
      _recordFormat(fallback.match, fallback.timeline);
      if (lookup.failures.isEmpty) await _save(fallback, pinned: false);
      return;
    }
    if (result == null) {
      if (progressive && !manual && !cached) _clearSelection();
      message = candidates.isEmpty
          ? (lookup.failures.isEmpty ? '暂未找到歌词，可尝试其他关键词' : '部分歌词源不可用，可重试或手动搜索')
          : candidates.every((candidate) => !candidate.sameSong)
          ? '未能核对歌名、歌手或版本，请手动选择歌词'
          : '候选歌词暂不可用，可重试或手动搜索';
      return;
    }
    await _select(result, pinned: false);
  }, pending: warm?.lookup);

  /// Manual search changes only the candidates. Keep the current lyrics and
  /// always rank against the playing track, never against a search phrase.
  Future<void> search(String query, {LyricSource? source}) =>
      _run((lookup) async {
        // Drop stale choices immediately, without disturbing the active
        // timeline or pinned match. _run cancels the previous provider lookup.
        candidates = const [];
        final keyword = _publicField(query);
        if (query.trim().isNotEmpty && keyword.isEmpty) {
          message = '请输入歌名或歌手，避免使用文件路径和网址';
          return;
        }
        final track = _query!;
        final providers = _active.values.where(
          (p) => source == null || p.source == source,
        );
        final matches = keyword.isEmpty || keyword == track.keyword
            ? await lookup.searchMatches(providers, track)
            : rankLyrics(
                track,
                await lookup.search(
                  providers,
                  LyricQuery(title: keyword, freeform: true),
                ),
              );
        if (_lookup != lookup) return;
        candidates = matches;
        if (candidates.isEmpty) message = '没有找到匹配的歌词';
      });

  Future<void> choose(LyricMatch match) async {
    if (!candidates.contains(match) || !enabled(match.candidate.source)) return;
    await _run((lookup) async {
      final candidate = match.candidate;
      if (_previews[(candidate.source, candidate.id)] case final preview?) {
        await _select((
          match: match,
          payload: preview.payload,
          timeline: preview.timeline,
        ), pinned: true);
        return;
      }
      final payload = await lookup.fetch(
        _active[match.candidate.source]!,
        match.candidate,
      );
      if (_lookup != lookup) return;
      final timeline = payload == null
          ? null
          : LyricTimeline.parse(payload, durationMs: _query!.durationMs);
      if (payload == null || timeline == null || !timeline.usable) {
        message = '该候选暂无可用歌词，请选择其他版本';
        return;
      }
      await _select((
        match: match,
        payload: payload,
        timeline: timeline,
      ), pinned: true);
    });
  }

  Future<void> _select(ResolvedLyrics result, {required bool pinned}) async {
    selected = result.match;
    _timeline = result.timeline;
    cached = false;
    manual = pinned;
    _recordFormat(result.match, result.timeline);
    if (!pinned && !result.timeline.safeForAuto(_query!.durationMs)) {
      message = '已选用歌词，时间轴可能与当前录音不一致';
    }
    final saving = _save(result, pinned: pinned);
    notifyListeners();
    await saving;
  }

  Future<void> _save(ResolvedLyrics result, {required bool pinned}) async {
    final lookup = _lookup;
    try {
      await _store.save(
        _key,
        StoredLyrics(
          candidate: result.match.candidate,
          payload: result.payload,
          manual: pinned,
          scoreRanked: !pinned,
          // A provisional lookup ranked without the recording length must run
          // again once the decoder reports it.
          matchRevision: !pinned && (_query?.durationMs ?? 0) > 0
              ? lyricMatchRevision
              : 0,
          preferredSource: pinned ? null : _activePreference,
          checkedSources: _active.keys
              .where((s) => !(lookup?.failures.containsKey(s) ?? false))
              .toSet(),
        ),
      );
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.lyricsCacheWriteFailed,
        error: error,
        stack: stack,
      );
      if (_lookup == lookup) message = '已载入歌词，本机缓存写入失败';
    }
  }

  @override
  void dispose() {
    _dropWarm();
    _disposed = true;
    deck.removeListener(_trackChanged);
    _cancel();
    super.dispose();
  }
}
