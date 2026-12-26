import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/sense/evidence.dart';
import 'package:xl_music/src/sense/journal.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/profile.dart';
import 'package:xl_music/src/sense/recommend.dart';

// Replay identical catalogs at a fixed cutoff, using only earlier observations.
// Hidden tracks have no listens; an artist can only transfer from other works.
final _now = DateTime(2026, 12, 20, 19);
final _songs = [
  for (var i = 0; i < 12; i++)
    for (var j = 0; j < 6; j++)
      SenseSong(
        id: 'local:$i-$j',
        title: 'Work $i-$j',
        artist: 'Artist $i',
        durationMs: 180000,
        tags: [i < 6 ? '爵士' : '摇滚'],
      ),
];

SenseEvent _event(
  int artist,
  int work,
  int age, {
  bool recommended = false,
  String action = 'completed',
  int index = 0,
}) => SenseEvent(
  id: 'local:$artist-$work',
  time: _now.subtract(Duration(days: age, minutes: index + 1)),
  weight: switch (action) {
    'favorite' => 8,
    'unfavorite' => -3,
    'skip' => -2,
    _ => recommended ? 1 : 2,
  },
  reason: action,
  recommended: recommended,
  session: '$age-$index',
  scene: '',
  heardMs: action == 'completed' ? 180000 : 0,
);

Future<int> _inferred(List<SenseEvent> history) async {
  final journal = SenseJournal(null);
  try {
    await journal.refresh(_songs, history, [], now: _now);
    return journal.entries.where((n) => n.scene.isEmpty).length;
  } finally {
    journal.dispose();
  }
}

void main() {
  test('platform breadth counts distinct days, not plays or scene changes', () {
    final now = DateTime(2026, 12, 20, 0, 5);
    final days = recentPlatformArtists({
      ('2026-12-20', 'Artist 1', '通勤', 'chosen'): 1,
      ('2026-12-20', 'artist 1', '晚间', 'chosen'): 2,
      ('2026-12-14', 'Artist 1', '', 'chosen'): 1,
      ('2026-12-13', 'Artist 2', '', 'chosen'): 1,
      ('2026-12-21', 'Artist 3', '', 'chosen'): 1,
      ('2026-12-19', 'Artist 4', '', 'completed'): 12,
      ('2026-12-19', 'Artist 5', '', 'skip'): -2,
      ('2026-12-19', 'A & B', '', 'chosen'): 1,
      ('2026-12-19', 'Artist 6', '', 'chosen'): 3,
    }, now);
    expect(days, {'Artist 1': 2});
    SensePick rank(
      List<SenseEvent> events, {
      bool summarize = true,
      bool less = false,
    }) => recommendSense(
      now: _now,
      events: events,
      songs: _songs,
      limit: _songs.length,
      platformDays: summarize ? days : const {},
      notes: [if (less) const TasteNote('Artist 1', locked: true, less: true)],
    ).firstWhere((e) => e.id == 'local:1-3');
    expect(rank([]).artistWeight, closeTo(.6, 1e-6));
    expect(rank([]).reason, contains('点播'));
    final direct = [_event(1, 1, 0)];
    expect(
      rank(direct).artistWeight,
      rank(direct, summarize: false).artistWeight,
    );
    expect(rank([], less: true).artistWeight, 0);
    expect(rank([], less: true).demoted, isTrue);
  });

  test('daily candidate pool keeps remote works ahead of the 64-row cutoff but respects corrections', () {
    final picks = recommendSense(
      songs: [
        ..._songs,
        for (var i = 0; i < 30; i++)
          SenseSong(id: 'cloud:$i', title: 'New $i', artist: 'Other $i'),
      ],
      events: [],
      votes: {for (final song in _songs) song.id: 1, 'cloud:1': -1},
      rules: [const SenseIntent(excludedArtist: 'Other 2')],
      intent: const SenseIntent(mode: SenseMode.discover),
      dailyDiscovery: true,
      limit: 64,
    );
    expect(picks.where((p) => p.id.startsWith('cloud:')), hasLength(21));
    expect(picks.map((p) => p.id), isNot(contains('cloud:1')));
    expect(picks.map((p) => p.id), isNot(contains('cloud:2')));
    expect(picks.last.demoted, isFalse);
  });

  test('source, work diversity, cancellation and changes in taste', () async {
    final replay = [for (int day = 6; day > 0; day--) _event(0, 0, day)];
    final background = [
      for (int day = 6; day > 0; day--)
        _event(0, day % 4, day, recommended: true),
    ];
    final active = [
      for (int day = 18; day > 0; day -= 3) _event(6, day ~/ 3 % 4, day),
    ];
    final reversal = [
      _event(0, 0, 3, action: 'favorite'),
      _event(0, 0, 1, action: 'unfavorite'),
    ];
    final reversed = senseProfile(_songs, reversal, now: _now);
    final portrait = portraitSample(_songs, active, now: _now);
    final stable = portrait.cards.where((c) => c.kind == 'stable').length;
    final metrics = {
      'oneSong': await _inferred(replay),
      'recommendedOnly': await _inferred(background),
      'organicMultiWork': await _inferred(active),
      'stableWithoutFavorite': stable,
      'cancelledFavorite': reversed.tracks['local:0-0'] ?? 0,
      'autoArtist':
          senseProfile(_songs, background, now: _now).artists['artist 0'] ?? 0,
    };
    // After 14 days of suggestions, the listener actively chooses four other
    // works by a different artist. Hold out each artist's two unseen tracks.
    final hits = <int>[];
    for (final days in [0, 1, 3, 7]) {
      var hit = 0;
      for (var seed = 1; seed <= 64; seed++) {
        final history = [
          for (var i = 14; i >= 1; i--)
            for (var n = 0; n < 3; n++)
              _event(0, (i + n) % 4, i + days, recommended: true, index: 2 - n),
          for (var i = 0; i < days; i++) _event(6, i % 4, days - i),
        ];
        final journal = SenseJournal(null);
        await journal.refresh(_songs, history, [], now: _now);
        final picks = recommendSense(
          songs: _songs,
          events: history,
          now: _now,
          seed: seed,
          notes: journal.entries,
          excludedIds: {
            for (final i in [0, 6])
              for (var w = 0; w < 4; w++) 'local:$i-$w',
          },
          limit: 5,
        );
        journal.dispose();
        if (picks.any((p) => p.id.startsWith('local:6-'))) hit++;
      }
      hits.add(hit);
    }
    // ignore: avoid_print
    print('XL Sense replay $metrics top5/64 at 0, 1, 3, 7 days $hits');
    expect(metrics, {
      'oneSong': 0,
      'recommendedOnly': 0,
      'organicMultiWork': 1,
      'stableWithoutFavorite': 1,
      'cancelledFavorite': 0.0,
      'autoArtist': 0.0,
    });
    expect(hits[1], greaterThan(hits[0]));
    expect(hits[2], greaterThanOrEqualTo(58));
    expect(hits[3], greaterThanOrEqualTo(hits[2]));
  });

  test('rotate held-out artists and replay a change of taste without future leakage', () async {
    final reach = <int>[], switches = <int>[];
    for (final days in [0, 1, 3, 7, 14]) {
      var topFive = 0, ahead = 0;
      for (var artist = 0; artist < 12; artist++) {
        final prior = (artist + 6) % 12;
        final history = [
          for (var d = 14; d > 0; d--) _event(prior, d % 4, days + d),
          for (var d = days; d > 0; d--) _event(artist, d % 4, d),
        ];
        final journal = SenseJournal(null);
        await journal.refresh(_songs, history, [], now: _now);
        for (var seed = 1; seed <= 16; seed++) {
          final ids = recommendSense(
            songs: _songs,
            events: history,
            now: _now,
            seed: seed,
            notes: journal.entries,
            excludedIds: {
              for (final i in [artist, prior])
                for (var w = 0; w < 4; w++) 'local:$i-$w',
            },
            limit: 64,
          ).map((p) => p.id).toList();
          int first(int i) =>
              ids.indexWhere((id) => id.startsWith('local:$i-'));
          expect(first(artist), greaterThanOrEqualTo(0));
          if (first(artist) < 5) topFive++;
          if (first(artist) < first(prior)) ahead++;
        }
        journal.dispose();
      }
      reach.add(topFive);
      switches.add(ahead);
    }
    // ignore: avoid_print
    print(
      'Rotating artists, n=192, days [0,1,3,7,14] top5 $reach ahead $switches',
    );
    expect(reach[3], greaterThan(reach[1]));
    expect(switches.last, greaterThan(switches.first));
  });
}
