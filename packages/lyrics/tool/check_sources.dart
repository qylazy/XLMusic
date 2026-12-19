// Opt-in live smoke test, outside the offline test suite. Uses only the two
// public queries below. Does not access the music library or persist lyrics.
import 'dart:io';

import 'package:xl_lyrics/xl_lyrics.dart';

Future<void> main() async {
  const samples = [
    LyricQuery(title: '今年勇', artist: '许嵩', album: '今年勇', durationMs: 204024),
    LyricQuery(
      title: 'Monody (feat. Laura Brehm)',
      artist: 'TheFatRat',
      album: 'Monody',
      durationMs: 290508,
    ),
  ];
  final verified = <LyricSource>{};
  for (final track in samples) {
    final lookup = LyricLookup();
    try {
      final ranked = await lookup.searchMatches(lyricCatalog, track);
      final timings = <LyricCandidate, LyricTimeline>{};
      final winner = await resolveLyrics(
        lookup,
        {for (final p in lyricCatalog) p.source: p},
        ranked,
        track.durationMs,
        onFetched: (item) => timings[item.match.candidate] = item.timeline,
      );
      stdout.writeln(
        '${track.title} · ${winner?.match.candidate.source.label} · ${winner?.match.score} · ${winner?.timeline.timingLabel} · ${winner?.timeline.lines.length} 行',
      );
      if (winner == null || !winner.timeline.wordSynced) exitCode = 1;
      for (final p in lyricCatalog) {
        final choices = ranked.where((m) => m.candidate.source == p.source);
        final top = choices.firstOrNull;
        final status = lookup.failures[p.source];
        if (top == null || status != null) {
          stdout.writeln('  ${p.source.label} · ${status ?? "无候选"}');
          continue;
        }
        final c = top.candidate;
        // Also verify the manual path when timing metadata is missing.
        var timing = timings[c];
        if (timing == null && !verified.contains(p.source)) {
          final payload = await lookup.fetch(p, c);
          if (payload != null) {
            timing = LyricTimeline.parse(payload, durationMs: track.durationMs);
          }
        }
        if (timing?.synced == true) verified.add(p.source);
        final units =
            timing?.lines.fold<int>(
              0,
              (count, line) => count + line.words.length,
            ) ??
            0;
        stdout.writeln(
          '  ${p.source.label} · ${choices.length} 条 · ${c.title} / ${c.artist} · ${c.durationMs} ms · ${top.score} · ${timing?.timingLabel ?? '未取词'} · $units 个词段 · ${top.reason}',
        );
      }
    } finally {
      lookup.close();
    }
  }
  stdout.writeln('取得同步歌词 ${verified.length}/${lyricCatalog.length}');
  if (verified.length != lyricCatalog.length) exitCode = 1;
}
