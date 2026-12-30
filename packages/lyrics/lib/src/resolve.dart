import 'api.dart';
import 'match.dart';
import 'network.dart';
import 'timeline.dart';

typedef ResolvedLyrics = ({
  LyricMatch match,
  LyricPayload payload,
  LyricTimeline timeline,
});

// Older caches allowed title-only guesses and contradictory recordings.
const lyricMatchRevision = 10;
const _sourcePreferenceMargin = 5;

/// Compare verified recordings across sources before falling back to metadata
/// score. Within each source, bound how much work a single track can start.
Future<ResolvedLyrics?> resolveLyrics(
  LyricLookup lookup,
  Map<LyricSource, LyricProvider> enabled,
  List<LyricMatch> matches,
  int durationMs, {
  LyricSource? preferredSource,
  void Function(ResolvedLyrics)? onFetched,
}) async {
  final bySource = <LyricSource, List<LyricMatch>>{};
  for (final match in matches) {
    final source = match.candidate.source;
    // A failed identity check is useful when the listener is choosing
    // manually. Never fetch an unrelated song just to fill an empty screen.
    if (enabled.containsKey(source) && (match.eligible || match.sameSong)) {
      bySource.putIfAbsent(source, () => []).add(match);
    }
  }

  bool prefers(ResolvedLyrics a, ResolvedLyrics b) => preferLyrics(
    a,
    b,
    durationMs: durationMs,
    preferredSource: preferredSource,
  );

  final translatedVersions = <ResolvedLyrics>[];
  Future<ResolvedLyrics?> bestOf(
    Iterable<MapEntry<LyricSource, List<LyricMatch>>> groups, {
    required bool verified,
  }) async {
    final results = await Future.wait(
      groups.map((entry) async {
        final provider = enabled[entry.key]!;
        final clock = Stopwatch()..start();
        final attempts = verified
            ? 6
            : 8 - entry.value.where((m) => m.eligible).take(6).length;
        final checkMoreForWords =
            verified &&
            const {
              LyricSource.netease,
              LyricSource.qq,
              LyricSource.soda,
              LyricSource.kugou,
              LyricSource.amll,
            }.contains(entry.key);
        var loaded = 0;
        ResolvedLyrics? best;
        for (final match
            in entry.value
                .where((m) => m.eligible == verified)
                .take(attempts)) {
          if (clock.elapsed >= lookup.timeout ||
              loaded >= 3 &&
                  (!checkMoreForWords ||
                      (best?.timeline.wordCoverage ?? 0) >= .95)) {
            break;
          }
          final payload = await lookup.fetch(
            provider,
            match.candidate,
            budget: lookup.timeout - clock.elapsed,
          );
          if (payload == null) continue;
          final timeline = LyricTimeline.parse(payload, durationMs: durationMs);
          if (!timeline.usable) continue;
          final reviewed = reviewLyricHeading(
            match,
            timeline.lines.firstOrNull?.text,
          );
          final result = (
            match: reviewed,
            payload: payload,
            timeline: timeline,
          );
          onFetched?.call(result);
          // Keep the entry available to manual selection, but don't use it
          // as an automatic pick or as a donor for another recording.
          if (!identical(reviewed, match)) continue;
          if (verified &&
              timeline.synced &&
              timeline.safeForAuto(durationMs) &&
              timeline.lines.any((line) => line.translation.isNotEmpty)) {
            translatedVersions.add(result);
          }
          loaded++;
          if (best == null || prefers(result, best)) best = result;
        }
        return best;
      }),
    );
    ResolvedLyrics? best;
    for (final result in results.nonNulls) {
      if (best == null || prefers(result, best)) best = result;
    }
    return best;
  }

  final verified = await bestOf(bySource.entries, verified: true);
  if (verified != null && verified.timeline.safeForAuto(durationMs)) {
    return _supplement(verified, translatedVersions, durationMs);
  }
  final fallback = await bestOf(bySource.entries, verified: false);
  if (fallback != null && (verified == null || prefers(fallback, verified))) {
    return fallback;
  }
  return verified;
}

final _nonLetters = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

// Retain the winning word clock. Only borrow Chinese lines from verified
// recordings when both the original text and the timestamp agree.
ResolvedLyrics _supplement(
  ResolvedLyrics best,
  List<ResolvedLyrics> versions,
  int durationMs,
) {
  if (!best.timeline.synced || versions.isEmpty) return best;
  final source = best.match.candidate.source;
  versions.sort((a, b) {
    final sameA = a.match.candidate.source == source;
    final sameB = b.match.candidate.source == source;
    if (sameA != sameB) return sameA ? -1 : 1;
    final score = b.match.score.compareTo(a.match.score);
    if (score != 0) return score;
    return a.match.candidate.id.compareTo(b.match.candidate.id);
  });
  String key(String text) => text.toLowerCase().replaceAll(_nonLetters, '');
  final chinese = RegExp(r'[\u3400-\u9fff]');
  final lines = best.timeline.lines;
  final translated = [for (final line in lines) line.translation];
  final originals = [for (final line in lines) key(line.text)];
  var changed = false;
  for (final version in versions) {
    if (version.payload == best.payload) continue;
    for (final donor in version.timeline.lines) {
      if (!chinese.hasMatch(donor.translation) ||
          donor.translations.isNotEmpty) {
        continue;
      }
      final i = best.timeline.activeIndex(Duration(milliseconds: donor.timeMs));
      final original = key(donor.text);
      if (original.isEmpty || original == key(donor.translation)) continue;
      int? nearest;
      var distance = 501;
      for (var j = i < 0 ? 0 : i; j <= i + 1 && j < lines.length; j++) {
        final delta = (lines[j].timeMs - donor.timeMs).abs();
        if (delta < distance && originals[j] == original) {
          nearest = j;
          distance = delta;
        }
      }
      if (nearest == null ||
          translated[nearest].isNotEmpty ||
          lines[nearest].translations.isNotEmpty) {
        continue;
      }
      translated[nearest] = donor.translation;
      changed = true;
    }
  }
  if (!changed) return best;
  // Parsed times already include the main LRC offset.
  final sidecar = StringBuffer('[offset:0]');
  for (final (i, line) in lines.indexed) {
    if (translated[i].isEmpty) continue;
    final ms = line.timeMs;
    sidecar.write(
      '\n[${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}.${(ms % 1000).toString().padLeft(3, '0')}]${translated[i]}',
    );
  }
  final p = best.payload;
  final payload = LyricPayload(
    text: p.text,
    translation: sidecar.toString(),
    translations: p.translations,
    romanization: p.romanization,
    wordTimings: p.wordTimings,
  );
  final timeline = LyricTimeline.parse(payload, durationMs: durationMs);
  if (_translatedCount(timeline) <= _translatedCount(best.timeline)) {
    return best;
  }
  return (match: best.match, payload: payload, timeline: timeline);
}

int _translatedCount(LyricTimeline t) => t.lines
    .where((l) => l.translation.isNotEmpty || l.translations.isNotEmpty)
    .length;

bool preferLyrics(
  ResolvedLyrics a,
  ResolvedLyrics b, {
  int durationMs = 0,
  LyricSource? preferredSource,
}) {
  final safeA = a.timeline.safeForAuto(durationMs);
  final safeB = b.timeline.safeForAuto(durationMs);
  final trustedA = a.match.eligible && safeA;
  final trustedB = b.match.eligible && safeB;
  if (trustedA != trustedB) return trustedA;
  bool translated(LyricTimeline timeline) => timeline.lines.any(
    (line) => line.translation.isNotEmpty || line.translations.isNotEmpty,
  );
  if (trustedA) {
    if (a.timeline.wordSynced != b.timeline.wordSynced) {
      return a.timeline.wordSynced;
    }
    final preferredA = a.match.candidate.source == preferredSource;
    final preferredB = b.match.candidate.source == preferredSource;
    // Only use the source preference to break close matches. Keep the
    // original evidence score for display and eligibility.
    bool betterMatch() {
      final gap = a.match.score - b.match.score;
      if (preferredA != preferredB && gap.abs() <= _sourcePreferenceMargin) {
        return preferredA;
      }
      return gap > 0;
    }

    if (a.timeline.wordSynced) {
      if (preferredA != preferredB || a.match.score != b.match.score) {
        return betterMatch();
      }
      final coverage = a.timeline.wordCoverage.compareTo(
        b.timeline.wordCoverage,
      );
      if (coverage != 0) return coverage > 0;
    }
    if (a.timeline.synced != b.timeline.synced) return a.timeline.synced;
    final translatedA = _translatedCount(a.timeline);
    final translatedB = _translatedCount(b.timeline);
    if (translatedA != translatedB) return translatedA > translatedB;
    if (preferredA != preferredB) return betterMatch();
  }
  if (a.match.score != b.match.score) return a.match.score > b.match.score;
  if (a.match.eligible != b.match.eligible) return a.match.eligible;
  if (safeA != safeB) return safeA;

  int timing(LyricTimeline t) => t.wordSynced
      ? 3
      : t.synced
      ? 2
      : t.instrumental
      ? 0
      : 1;
  final tier = timing(a.timeline).compareTo(timing(b.timeline));
  if (tier != 0) return tier > 0;
  return translated(a.timeline) && !translated(b.timeline);
}
