import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/local_mix.dart';
import 'package:xl_music/src/local_taste.dart';
import 'package:xl_music/src/sense/models.dart';

void main() {
  final now = DateTime(2026, 12, 22, 1);
  LibraryTrack track(String name, String artist) => LibraryTrack(
    path: name,
    title: name,
    artist: artist,
    album: '',
    durationMs: 170000,
  );
  final a = track('A', '甲甲'),
      b = track('B', '乙乙'),
      c = track('C', '丙丙'),
      d = track('D (Live)', '丁丁'),
      e = track('E', '甲甲');
  final tracks = [a, b, c, d, e];
  final tempos = {a: 120.0, b: 126.0, c: 114.0, d: 121.0, e: 120.0};
  List<double> vector(LibraryTrack song) => [
    1,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    .5,
    tempos[song]!,
    .8,
  ];
  SenseEvent play(LibraryTrack s, int days) => SenseEvent(
    id: senseTrackId(s)!,
    time: now.subtract(Duration(days: days)),
    scene: '',
    weight: 2,
    session: 'abc',
    reason: 'completed',
  );
  final events = [
    play(a, 31),
    play(b, 1),
    play(b, 2),
    play(b, 3),
    play(c, 8),
    play(c, 9),
    play(c, 10),
  ];
  final taste = LocalTaste(
    tracks: tracks,
    labels: (s) => s == a || s == b ? ['电子'] : [],
    favorites: {a.path, d.path},
    votes: {},
    events: events,
    notes: [],
    rules: [],
    now: now,
  );
  List<LibraryTrack> mix(
    String query, {
    LocalList mode = LocalList.request,
    LocalFlow flow = LocalFlow.steady,
  }) => localMix(
    tracks: tracks,
    taste: taste,
    vector: vector,
    mode: mode,
    current: a,
    flow: flow,
    request: query,
  ).map((s) => s.track).toList();
  test('combines BPM, artist, tags, favorites and excluded versions', () {
    expect(mix('收藏里 120 BPM 左右的歌，不要现场版'), [a]);
    expect(mix('想听一些 126 BPM 左右的电子音乐，不听甲甲'), [b]);
    expect(mix('乙乙的歌'), [b]);
    expect(mix('《C》'), [c]);
    expect(mix('900 BPM'), isEmpty);
  });
  test('plain language, negations and strict labels do not silently widen the search', () {
    expect(mix('收藏里轻快的歌，不要现场版'), [a]);
    expect(mix('只听轻快的歌'), isEmpty);
    expect(mix('不要快歌'), [c]);
    expect(mix('不听收藏'), unorderedEquals([b, c, e]));
    expect(mix('我的收藏，不要甲甲'), [d]);
    expect(mix('放松一下'), isEmpty);
    expect(mix('随便听听').length, 5);
    expect(mix('《A》'), [a]);
    expect(mix('歌词里有海的歌'), isEmpty);
    expect(mix('相似的歌'), isNot(contains(a)));
  });
  test('a new batch rotates works, yet explicit demotions remain last', () {
    final library = [for (var i = 0; i < 50; i++) track('track$i', 'artist$i')];
    final local = LocalTaste(
      tracks: library,
      labels: (_) => [],
      favorites: {'track0', 'track1'},
      votes: {},
      events: [],
      notes: const [TasteNote('artist0', less: true, locked: true)],
      rules: [],
      now: now,
    );
    List<String> generate(int n, Set<String> prev) => localMix(
      tracks: library,
      taste: local,
      vector: (_) => null,
      mode: LocalList.request,
      variation: n,
      previousWorks: prev,
    ).map((p) => p.track.title).toList();
    final first = generate(0, {});
    expect(first.length, 20);
    expect(first.first, 'track1');
    expect(first, generate(0, {}));
    expect(first, isNot(contains('track0')));
    final second = generate(1, first.toSet());
    expect(second.toSet().intersection(first.toSet()), isEmpty);
    expect(second, isNot(contains('track0')));
  });
  test('one skip does not hide a recent repeat or its similar works', () {
    final plays = LocalTaste(
      tracks: tracks,
      labels: (_) => [],
      favorites: {},
      votes: {},
      events: [
        play(b, 1),
        play(b, 2),
        SenseEvent(
          id: senseTrackId(b)!,
          time: now,
          scene: '',
          weight: -2,
          session: 'def',
          reason: 'skip',
        ),
      ],
      notes: [],
      rules: [],
      now: now,
    );
    List<LibraryTrack> select(LocalList mode) => localMix(
      tracks: tracks,
      taste: plays,
      vector: vector,
      mode: mode,
    ).map((r) => r.track).toList();
    expect(select(LocalList.repeats), [b]);
    expect(select(LocalList.familiarSound), contains(a));
    expect(select(LocalList.finishes), isEmpty);
  });
  test(
    'shuffle changes the opener of a short list and respects lower priority',
    () {
      final small = [a, b, c];
      final user = LocalTaste(
        tracks: small,
        labels: (_) => [],
        favorites: {a.path},
        votes: {senseTrackId(c)!: -1},
        events: [],
        notes: [],
        rules: [],
        now: now,
      );
      var previous = <String>{};
      for (var i = 0; i < 6; i++) {
        final songs = localMix(
          tracks: small,
          taste: user,
          vector: vector,
          mode: LocalList.request,
          variation: i,
          previousWorks: previous,
        );
        expect(songs.last.track, c);
        final keys = songs.map((s) => s.track.title.toLowerCase()).toSet();
        expect(keys.first, isNot(previous.firstOrNull));
        previous = keys;
      }
    },
  );
  test('recomputes listening lists from evidence', () {
    expect(mix('', mode: LocalList.treasures), [a]);
    expect(mix('', mode: LocalList.repeats), [b]);
    expect(mix('', mode: LocalList.unplayed), [d]);
    expect(mix('', mode: LocalList.finishes), unorderedEquals([b, c]));
    expect(mix('', mode: LocalList.nights), unorderedEquals([a, b, c]));
    final trend = localTempoTrend(
      tracks: tracks,
      events: events,
      vector: vector,
      now: now,
    );
    expect(trend, isNull, reason: 'One repeat cannot establish a trend');
    final acrossWorks = localTempoTrend(
      tracks: tracks,
      events: [
        play(a, 0),
        play(b, 1),
        play(d, 3),
        play(a, 8),
        play(c, 9),
        play(e, 10),
      ],
      vector: vector,
      now: now,
    );
    expect(acrossWorks, (plays: 3, median: 121, previous: 120));
  });
  test('segue moves tempo in the requested direction, avoids same artist', () {
    final rise = mix('', mode: LocalList.segue, flow: LocalFlow.rise);
    expect(rise.first, b);
    expect(rise.toSet().length, rise.length);
    expect(rise, isNot(contains(a)));
    expect(mix('', mode: LocalList.segue, flow: LocalFlow.relax).first, c);
  });
}
