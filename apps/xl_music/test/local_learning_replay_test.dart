import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/local_mix.dart';
import 'package:xl_music/src/local_taste.dart';
import 'package:xl_music/src/sense/models.dart';

enum _History { none, passive, single, chosen, limited, corrected }

void main() {
  test('only transfer multi-work listening to unheard local songs when appropriate', () {
    // Every artist has two unheard candidates and four disjoint history tracks.
    // Rotate both the target and the day to avoid measuring path sort order.
    final library = [
      for (var artist = 0; artist < 12; artist++)
        for (var work = 0; work < 6; work++)
          LibraryTrack(
            path: 'music/$artist/$work.mp3',
            title: 'Work $artist-$work',
            artist: 'Artist $artist',
            album: '',
            durationMs: 180000,
          ),
    ];
    final candidates = [
      for (var i = 0; i < library.length; i++)
        if (i % 6 >= 4) library[i],
    ];
    final hits = {for (final kind in _History.values) kind: 0};
    for (var day = 0; day < 7; day++) {
      final now = DateTime(2026, 12, 20 - day, 15);
      for (var artist = 0; artist < 12; artist++) {
        final name = library[artist * 6].artist;
        for (final kind in _History.values) {
          final days = switch (kind) {
            _History.none => 0,
            _History.single || _History.passive => 6,
            _ => 3,
          };
          final events = [
            for (int age = days; age > 0; age--)
              SenseEvent(
                id: senseTrackId(
                  library[artist * 6 + (kind == _History.single ? 0 : age % 4)],
                )!,
                time: now.subtract(Duration(days: age)),
                scene: '',
                reason: 'completed',
                session: 'day-$age',
                recommended: kind == _History.passive,
                heardMs: 180000,
                weight: kind == _History.passive ? 1 : 2,
              ),
          ];
          final memory = LocalTaste(
            tracks: library,
            labels: (_) => const [],
            favorites: const {},
            votes: const {},
            events: events,
            trackOnly: {
              if (kind == _History.limited)
                for (final e in events) e.id,
            },
            notes: [
              if (kind == _History.corrected)
                TasteNote(name, less: true, locked: true),
            ],
            rules: const [],
            now: now,
          );
          final result = localMix(
            tracks: candidates,
            taste: memory,
            vector: (_) => null,
            mode: LocalList.request,
          );
          expect(result.length, greaterThanOrEqualTo(5));
          if (result.take(5).any((p) => p.track.artist == name)) {
            hits[kind] = hits[kind]! + 1;
          }
        }
      }
    }
    // ignore: avoid_print
    print('Local transfer into top 5 / 84: $hits');
    final baseline = hits[_History.none]!;
    expect(hits[_History.passive], baseline);
    expect(hits[_History.single], baseline);
    expect(hits[_History.limited], baseline);
    expect(hits[_History.chosen], greaterThan(baseline));
    expect(hits[_History.corrected], 0);
  });
}
