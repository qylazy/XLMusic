import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/sense/journal.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/recommend.dart';
import 'package:xl_music/src/sense/profile.dart';
import 'package:xl_music/src/sense/portrait_axes.dart';

void main() {
  const a = SenseSong(
    id: 'local:a',
    title: 'A',
    artist: '南岸',
    favorite: true,
    tags: ['爵士'],
  );
  const b = SenseSong(id: 'local:b', title: 'B', artist: '北岸');
  const catalog = [
    a,
    b,
    SenseSong(id: 'local:c', title: 'C', artist: '南岸', tags: ['爵士']),
    SenseSong(id: 'local:d', title: 'D', artist: '东岸', tags: ['爵士']),
    SenseSong(id: 'local:e', title: 'E', artist: '西岸', tags: ['爵士']),
  ];
  final now = DateTime(2026, 12, 20, 20);
  test('pinned profile origin survives restart, reversal retires the old prose only', () async {
    final root = await Directory.systemTemp.createTemp('xl-lock-preserve-');
    addTearDown(() => root.delete(recursive: true));
    final j = SenseJournal(root);
    const artist = TasteNote('南岸');
    const manual = TasteAxis('voice', '喜欢低沉人声', trust: AxisTrust.confirmed);
    await j.confirm([artist], portrait: '喜欢南岸', axes: [manual]);
    await j.edit(artist, artist.pin(true));
    expect(j.currentSummary, '喜欢南岸');
    expect(j.fromPortrait(artist), isFalse);
    final next = SenseJournal(root);
    await next.load();
    expect(next.entries.single.locked, isTrue);
    await next.edit(
      next.entries.single,
      const TasteNote('南岸', less: true, locked: true),
    );
    expect(next.portrait, '喜欢南岸');
    expect(next.currentSummary, isEmpty);
    final reopened = SenseJournal(root);
    await reopened.load();
    expect(reopened.corrected, isTrue);
    expect(reopened.axisGuidance['人声'], contains('喜欢低沉人声'));
    expect(reopened.entries.single.less, isTrue);
    await reopened.confirm([], portrait: '新的偏好');
    expect(reopened.currentSummary, '新的偏好');
    expect(reopened.entries.single.less, isTrue);
  });
  test('learning requires different works, not different recordings or just the calendar', () async {
    final j = SenseJournal(null);
    final ev = [
      for (var i = 0; i < 6; i++)
        SenseEvent(
          id: 'local:$i',
          time: now.subtract(Duration(days: i)),
          scene: '通勤',
          weight: 2,
          session: 's$i',
          reason: 'completed',
        ),
    ];
    List<SenseSong> rows({bool different = false, bool isolate = false}) => [
      for (var i = 0; i < 6; i++)
        SenseSong(
          id: 'local:$i',
          title: different
              ? '作品 $i'
              : i.isOdd
              ? '同一首 (Live)'
              : '同一首',
          artist: '甲',
          tags: const ['爵士'],
          trackOnly: isolate && i > 0,
        ),
    ];
    await j.refresh(rows(), ev, [], now: now);
    expect(j.entries, isEmpty);
    expect(j.observing!.support.works, 1);
    await j.refresh(rows(different: true, isolate: true), ev, [], now: now);
    expect(j.entries, isEmpty);
    await j.refresh(rows(different: true), ev, [], now: now);
    expect(j.entries.single.value, '甲');
    expect(j.entries.single.scene, isEmpty);
    expect(j.supportFor(j.entries.single)!.days, 6);
    expect(j.supportFor(j.entries.single)!.picks, isTrue);
    expect(j.supportFor(j.entries.single)!.favorites, isFalse);
    await j.refresh(
      rows(different: true),
      ev,
      [],
      now: now.add(const Duration(days: 50)),
    );
    expect(j.entries, isEmpty);
  });
  test(
    'legacy platform points cannot stand in for deliberate plays or breadth',
    () async {
      final j = SenseJournal(null);
      Future<void> learn(String signal, int breadth) => j.refresh(
        [],
        [],
        [],
        now: now,
        totals: {
          for (var day = 10; day < 20; day++)
            ('2026-12-$day', '甲', '通勤', signal): breadth,
        },
      );
      await learn('completed', 10);
      expect(j.entries, isEmpty);
      await learn('chosen', 1);
      expect(j.entries, isEmpty);
      await learn('chosen', 2);
      expect(j.entries.single.value, '甲');
      expect(j.supportFor(j.entries.single)!.platform, isTrue);
      await j.refresh([], [], [], now: now);
      expect(j.entries, isEmpty);
    },
  );
  final events = [
    for (int i = 0; i < 3; i++)
      SenseEvent(
        id: i == 1 ? 'local:c' : a.id,
        time: now.subtract(Duration(days: i)),
        scene: '',
        weight: 2,
        session: 'ab',
        reason: 'completed',
      ),
    for (final id in ['local:d', 'local:e'])
      SenseEvent(
        id: id,
        time: now,
        scene: '',
        weight: 2,
        session: 'mix',
        reason: 'completed',
      ),
    // Other listening hours are the baseline for an evening habit.
    for (var day = 0; day < 3; day++)
      SenseEvent(
        id: b.id,
        time: now.subtract(Duration(days: day, hours: 10)),
        scene: '',
        weight: 1,
        session: 'am',
        reason: 'listen',
      ),
  ];
  test(
    'portrait snapshot survives passive learning but not a manual hide',
    () async {
      final journal = SenseJournal(null);
      addTearDown(journal.dispose);
      final before = journal.portraitInputs;
      await journal.refresh(catalog, events, [], now: now);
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
    await j.refresh(catalog, events.take(2).toList(), [], now: now);
    expect(j.entries, isEmpty);
    await j.refresh(catalog, events, ['不听现场'], now: now);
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
    await next.refresh(catalog, events, [], now: now);
    expect(next.entries.any((n) => n.id == artist.id), false);
    expect(next.entries.any((n) => n.value == artist.value), false);
    await next.refresh([], [], [], now: now);
    expect(next.entries.single.value, '北岸');
    expect(next.entries.single.less, true);
    expect(await Directory('$root/memories').list().isEmpty, true);
    expect(await File('$root/MEMORY.md').readAsString(), isNot(contains('南岸')));
  });
  test(
    'a comparison requires two valid chosen days for the same artist',
    () async {
      final journal = SenseJournal(null);
      final active = {
        for (int i = 18; i <= 20; i++) ('2026-12-$i', '甲', '通勤', 'chosen'): 1,
        ('2026-12-17', '乙', '通勤', 'chosen'): 1,
      };
      for (final gap in [-1, 0, 3, 90]) {
        await journal.refresh(
          [],
          [],
          [],
          now: now,
          totals: {...active, ('2026-12-20', '甲', '', 'differentWork'): gap},
        );
        expect(journal.entries, isEmpty);
        expect(journal.observing!.support.days, 3);
      }
      await journal.refresh(
        [],
        [],
        [],
        now: now,
        totals: {...active, ('2026-12-20', '甲', '', 'differentWork'): 1},
      );
      expect(journal.entries.single.value, '甲');
      expect(journal.supportFor(journal.entries.single)!.days, 3);
      expect(journal.supportFor(journal.entries.single)!.picks, isTrue);
      expect(journal.supportFor(journal.entries.single)!.playlists, isFalse);
      journal.dispose();
    },
  );

  test(
    'two different works across scenes help only the overall artist',
    () async {
      final journal = SenseJournal(null);
      final rows = {
        for (int i = 18; i <= 20; i++) ...{
          ('2026-12-$i', '北岸', '通勤', 'chosen'): 1,
          ('2026-12-$i', '北岸', '晚间', 'chosen'): 1,
        },
      };
      await journal.refresh([], [], [], now: now, totals: rows);
      expect(journal.entries, isEmpty);
      rows[('2026-12-19', '北岸', '', 'breadth')] = 2;
      await journal.refresh([], [], [], now: now, totals: rows);
      expect(journal.entries.single.value, '北岸');
      expect(journal.entries.single.scene, isEmpty);
      await journal.refresh(
        [],
        [],
        [],
        now: now,
        totals: {
          for (int i = 18; i <= 20; i++) ('2026-12-$i', '北岸', '', 'breadth'): 2,
        },
      );
      expect(journal.entries, isEmpty);
    },
  );

  test(
    'platform totals transfer only artist preferences to local ranking by time',
    () async {
      final j = SenseJournal(null);
      final legacy = {
        for (int i = 18; i <= 20; i++)
          ('2026-12-$i', '北岸', '晚间', 'completed'): 2,
      };
      await j.refresh([], [], [], now: now, totals: legacy);
      expect(j.entries, isEmpty);
      await j.refresh(
        [],
        [],
        [],
        now: now,
        totals: {
          ...legacy,
          for (int i = 18; i <= 20; i++) ...{
            ('2026-12-$i', '北岸', '晚间', 'chosen'): i == 19 ? 2 : 1,
            ('2026-12-$i', '南岸', '上午', 'chosen'): 1,
          },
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
