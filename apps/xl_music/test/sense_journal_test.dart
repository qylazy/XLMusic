import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/sense/journal.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/recommend.dart';
import 'package:xl_music/src/sense/profile.dart';

void main() {
  const a = SenseSong(
    id: 'local:a',
    title: 'A',
    artist: '南岸',
    favorite: true,
    tags: ['爵士'],
  );
  const b = SenseSong(id: 'local:b', title: 'B', artist: '北岸');
  final now = DateTime(2026, 12, 20, 20);
  final events = [
    for (int i = 0; i < 3; i++)
      SenseEvent(
        id: a.id,
        time: now.subtract(Duration(days: i)),
        scene: '',
        weight: 2,
        session: 'ab',
        reason: 'completed',
      ),
  ];
  test(
    'portrait snapshot survives passive learning but not a manual hide',
    () async {
      final journal = SenseJournal(null);
      addTearDown(journal.dispose);
      final before = journal.portraitInputs;
      await journal.refresh([a], events, [], now: now);
      expect(journal.entries, isNotEmpty);
      expect(journal.portraitInputs, before);
      await journal.edit(journal.entries.first, null);
      expect(journal.portraitInputs, isNot(before));
    },
  );
  test(
    'seed deduplicates recordings and ignores unsolicited catalog results',
    () {
      final seeds = seedTaste([
        a,
        b,
        const SenseSong(
          id: 'cloud:1',
          title: 'A',
          artist: '南岸',
          inPlaylist: true,
        ),
        const SenseSong(id: 'cloud:2', title: 'C', artist: '推荐', tags: ['流行']),
        const SenseSong(id: 'cloud:3', title: 'D', artist: '推荐'),
      ]);
      final n = seeds.first;
      expect(n.note.value, '南岸');
      expect(n.tracks, 1);
      expect(n.playlists, 1);
      expect(n.favorites, 1);
      expect(seeds.length, 2);
    },
  );
  test('journals rebuild, pins and deletions persist, clearing removes derived files', () async {
    final dir = await Directory.systemTemp.createTemp('xl-journal');
    addTearDown(() => dir.delete(recursive: true));
    final j = SenseJournal(dir);
    await j.refresh([a], events.take(2).toList(), [], now: now);
    expect(j.entries, isEmpty);
    await j.refresh([a], events, ['不听现场'], now: now);
    expect(j.entries.length, 4);
    final artist = j.entries.firstWhere((n) => !n.tag && n.scene.isEmpty);
    await j.edit(artist, null);
    await j.confirm([const TasteNote('北岸', less: true)]);
    final root = j.directory!.path;
    expect(await File('$root/RULES.md').readAsString(), contains('不听现场'));
    expect(await File('$root/PROFILE.md').readAsString(), contains('晚间'));
    final next = SenseJournal(dir);
    await next.load();
    expect(next.failed, false);
    await next.refresh([a], events, [], now: now);
    expect(next.entries.any((n) => n.id == artist.id), false);
    await next.refresh([], [], [], now: now);
    expect(next.entries.single.value, '北岸');
    expect(next.entries.single.less, true);
    expect(await Directory('$root/memories').list().isEmpty, true);
    expect(await File('$root/MEMORY.md').readAsString(), isNot(contains('南岸')));
  });
  test(
    'platform totals transfer only artist preferences to local ranking by time',
    () async {
      final j = SenseJournal(null);
      await j.refresh(
        [],
        [],
        [],
        now: now,
        totals: {
          for (int i = 18; i <= 20; i++)
            ('2026-12-$i', '北岸', '晚间', 'completed'): 2,
        },
      );
      expect(j.entries.length, 2);
      SensePick best(DateTime time) => recommendSense(
        songs: [a, b],
        events: [],
        notes: j.entries,
        now: time,
      ).firstWhere((s) => s.id == b.id);
      expect(
        best(now).noteWeight,
        greaterThan(best(DateTime(2026, 12, 20, 9)).noteWeight),
      );
      expect(best(now).noteWeight, greaterThan(0));
      await j.refresh([], [], [], now: now);
      expect(j.entries, isEmpty);
    },
  );
  test(
    'explicit choices override inferred evening tastes without banning a track',
    () {
      final picks = recommendSense(
        songs: [a, b],
        events: [],
        notes: const [
          TasteNote('南岸', less: true, locked: true),
          TasteNote('南岸', scene: '晚间'),
        ],
        now: now,
      );
      expect(picks.first.id, b.id);
      expect(picks.last.noteWeight, -4);
    },
  );

  test('portrait only accepts grounded references and allowed tags', () {
    final rows = portraitRequest(
      'skill',
      portraitSample([a], null),
      english: false,
      available: 6000,
    );
    for (final raw in [
      '{}',
      '{"summary":"Unknown artist number","refs":[99],"tags":[]}',
      '{"summary":"Unknown genre tag","refs":[0],"tags":["invalid"]}',
    ]) {
      expect(() => parsePortrait(raw, rows), throwsFormatException);
    }
    final prompt = rows.prompt;
    expect(prompt, isNot(contains('南岸')));
    expect(prompt, isNot(contains('local:a')));
  });
  test(
    'confirmed profile persists and replacing it protects manual preferences',
    () async {
      final dir = await Directory.systemTemp.createTemp('portrait');
      addTearDown(() => dir.delete(recursive: true));
      final j = SenseJournal(dir);
      await j.confirm([const TasteNote('manual', less: true)]);
      await j.confirm([
        const TasteNote('north'),
      ], portrait: 'You prefer north.');
      final next = SenseJournal(dir);
      await next.load();
      expect(next.portrait, contains('north'));
      expect(j.portraitUpdatedAt, isNotNull);
      expect(next.portraitUpdatedAt, j.portraitUpdatedAt);
      await next.confirm([const TasteNote('manual', less: true)]);
      expect(next.portraitUpdatedAt, j.portraitUpdatedAt);
      expect(next.entries.length, 2);
      await next.confirm([
        const TasteNote('south'),
      ], portrait: 'You prefer south.');
      expect(next.entries.map((e) => e.value), ['manual', 'south']);
      await next.confirm([], portrait: '');
      expect(next.entries.single.less, true);
      final fresh = SenseJournal(dir);
      await fresh.load();
      expect(fresh.portrait, isEmpty);
      expect(fresh.portraitUpdatedAt, isNull);
      expect(fresh.entries.single.value, 'manual');
    },
  );
}
