import 'dart:math' show pow;

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/local_audio.dart';
import 'package:xl_music/src/local_taste.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/recommend.dart';

void main() {
  final now = DateTime(2026, 12, 22, 12);
  LibraryTrack song(String path, String artist) => LibraryTrack(
    path: path,
    artist: artist,
    title: path,
    album: '',
    durationMs: 180000,
  );
  final seed = song('seed', 'Seed');
  final first = song('first', 'Alice / Bob');
  final next = song('next', 'Cathy');
  final other = song('other', 'Bob');
  final tracks = [seed, first, next, other];
  final vectors = {
    for (final s in tracks)
      s.path: <double>[1, 0, 0, 0, 0, 0, 0, 0, 0, 0, .5, 115, .8],
  };
  SenseEvent event(LibraryTrack t, String reason, [int days = 1]) => SenseEvent(
    id: senseTrackId(t)!,
    time: now.subtract(Duration(days: days)),
    scene: '',
    weight: 1,
    session: 'abc',
    reason: reason,
  );
  LocalTaste taste({
    List<TasteNote> notes = const [],
    List<SenseEvent> events = const [],
    List<SenseIntent> rules = const [],
    Set<String> favorites = const {},
    Map<String, int> votes = const {},
  }) => LocalTaste(
    tracks: tracks,
    labels: (s) => s == next ? ['摇滚'] : [],
    favorites: favorites,
    votes: votes,
    events: events,
    notes: notes,
    rules: rules,
    now: now,
  );
  List<AudioMatch> rank(LocalTaste memory) =>
      similarAudio(seed, tracks, vectors, taste: memory);
  test('explicit mood can softly sort untagged music by measured sound without inferring a tag', () {
    final memory = taste(
      notes: const [TasteNote('平静', tag: true, locked: true)],
    );
    final soft = memory.evaluate(other, tempo: 80, dynamics: .38)!;
    expect(soft.bonus, greaterThan(0));
    expect(soft.zh, contains('节奏偏慢'));
    expect(memory.tagsOf(other), isEmpty);
    expect(memory.evaluate(other, tempo: 80, dynamics: .7)!.bonus, 0);
    expect(memory.evaluate(other, dynamics: .3)!.bonus, 0);
    expect(memory.evaluate(other)!.bonus, 0);
    expect(
      taste(notes: const [TasteNote('爵士', tag: true, locked: true)])
          .evaluate(other, tempo: 80, dynamics: .38)!
          .bonus,
      0,
    );
    expect(
      taste(notes: const [TasteNote('平静', tag: true, locked: true, less: true)])
          .evaluate(other, tempo: 80, dynamics: .38)!
          .bonus,
      0,
    );
  });
  test('uses local favorites and explains resurfaced songs', () {
    final result = rank(
      taste(favorites: {'next'}, events: [event(next, 'listen', 40)]),
    );
    expect(result.first.track, next);
    expect(result.first.bias!.zh, contains('30 天'));
    expect(
      result.first.bias!.bonus,
      closeTo(.2 * (.55 + .075 * pow(.5, 40 / 30)) + .05, .00001),
    );
  });
  test(
    'applies exclusions before ranking, even to favorites and collaborators',
    () {
      final results = rank(
        taste(
          favorites: {'first', 'next'},
          rules: const [
            SenseIntent(excludedArtist: 'alice', excludedTags: ['摇滚']),
          ],
        ),
      );
      expect(results.map((m) => m.track), [other]);
    },
  );
  test('reduces rather than removes less-liked artists and ignores expired preferences', () {
    final result = rank(
      taste(
        notes: [
          const TasteNote('Bob', less: true, locked: true),
          const TasteNote('Bob'),
          TasteNote('摇滚', tag: true, less: true, until: now),
        ],
      ),
    );
    expect(result.length, 3);
    expect(result.first.track, next);
    expect(result.last.bias!.bonus, isNegative);
  });
  test('one looping duet and two same-day skips do not generalize', () {
    final memory = taste(
      events: [
        event(first, 'completed'),
        event(first, 'completed'),
        event(next, 'skip'),
        event(next, 'skip'),
        event(next, 'listen', -1),
      ],
    );
    expect(memory.history(first).completed, 2);
    expect(memory.history(first).chosen, 1);
    expect(memory.evaluate(other)!.bonus, 0);
    expect(memory.evaluate(next)!.bonus, 0);
    expect(memory.evaluate(first)!.bonus, isPositive);
  });
  test(
    'separate days of intentional replays and contextual skips affect ordering',
    () {
      final memory = taste(
        events: [
          for (var day = 1; day <= 3; day++) ...[
            event(first, 'completed', day),
            event(next, 'skip', day),
          ],
        ],
      );
      final result = rank(memory);
      expect(result.map((m) => m.track), [first, other, next]);
      expect(result.first.bias!.zh, contains('3 天听完'));
      expect(result[1].bias!.zh, isEmpty);
      expect(result.last.bias!.zh, contains('3 天很快切歌'));
      expect(memory.evaluate(next, scene: '通勤')!.bonus, 0);
    },
  );
  test(
    'related metadata respects exclusions, credits and work deduplication',
    () {
      final songs = [
        first,
        other,
        song('other (Live)', 'Bob'),
        song('new', 'Alice'),
        song('unknown', '未知歌手'),
      ];
      final selected = relatedByCredit(
        first,
        songs,
        taste: taste(rules: const [SenseIntent(excludedArtist: 'Alice')]),
      );
      expect(selected.map((e) => e.track), [other]);
      expect(selected.single.sameArtist, true);
      expect(relatedByCredit(songs.last, [song('unknown2', '未知歌手')]), isEmpty);
    },
  );
  test(
    'ignores stale records and preserves acoustic ordering without evidence',
    () {
      final memory = taste(
        events: [event(next, 'completed', 91), event(first, 'unfavorite')],
      );
      expect(memory.active, isFalse);
      expect(rank(memory), similarAudio(seed, tracks, vectors));
    },
  );
  test('audio still outweighs even a favorite with high recent engagement', () {
    final memory = taste(
      favorites: {'next'},
      notes: const [TasteNote('摇滚', tag: true)],
      events: [for (var i = 0; i < 5; i++) event(next, 'completed')],
    );
    final result = similarAudio(seed, tracks, {
      ...vectors,
      'next': <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 70, .8],
    }, taste: memory);
    expect(result.map((m) => m.track), isNot(contains(next)));
    expect(memory.evaluate(next)!.bonus, greaterThan(.2));
  });
}
