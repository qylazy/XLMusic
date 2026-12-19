import 'api.dart';
import 'match.dart';
import 'network.dart';
import 'timeline.dart';

typedef ResolvedLyrics = ({
  LyricMatch match,
  LyricPayload payload,
  LyricTimeline timeline,
});

// 6: QQ QRC and Kugou KRC now produce word timings, so cached line-only
// picks from earlier revisions must be checked again.
const lyricMatchRevision = 6;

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
    if (enabled.containsKey(source)) {
      bySource.putIfAbsent(source, () => []).add(match);
    }
  }

  bool prefers(ResolvedLyrics a, ResolvedLyrics b) => preferLyrics(
    a,
    b,
    durationMs: durationMs,
    preferredSource: preferredSource,
  );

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
          final result = (match: match, payload: payload, timeline: timeline);
          loaded++;
          onFetched?.call(result);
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
    return verified;
  }
  final fallback = await bestOf(bySource.entries, verified: false);
  if (fallback != null && (verified == null || prefers(fallback, verified))) {
    return fallback;
  }
  return verified;
}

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
    final coverage = a.timeline.wordCoverage.compareTo(b.timeline.wordCoverage);
    if (coverage != 0) return coverage > 0;
    if (a.timeline.synced != b.timeline.synced) return a.timeline.synced;
    final translatedA = translated(a.timeline);
    if (translatedA != translated(b.timeline)) return translatedA;
    final preferredA = a.match.candidate.source == preferredSource;
    final preferredB = b.match.candidate.source == preferredSource;
    if (preferredA != preferredB) return preferredA;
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
