import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/sense/portrait_axes.dart';
import 'package:xl_music/src/sense/profile.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/journal.dart';

void main() {
  test('portrait includes playlist, interaction and listening evidence, never leaking names anonymously', () {
    final sample = portraitSample(
      [
        for (var i = 0; i < 420; i++)
          SenseSong(
            id: 'local:$i',
            title: 'private song $i',
            artist: 'performer $i',
            tags: const ['爵士'],
            favorite: i < 390,
            inPlaylist: i >= 390 && i != 419,
          ),
      ],
      [
        SenseEvent(
          id: 'local:419',
          time: DateTime.now(),
          scene: '通勤',
          session: 'private session',
          weight: 1,
          reason: 'listen',
        ),
      ],
    );
    for (final named in [true, false]) {
      final req = portraitRequest(
        File(portraitAsset).readAsStringSync(),
        sample,
        english: false,
        available: 1000000,
        named: named,
        allowLargeInput: true,
        answers: const [
          {
            'answer': 'private response',
            'tags': ['平静'],
          },
        ],
      );
      expect(req.corpus.rows, hasLength(421));
      expect(req.corpus.rows['R420']!['contexts'], {'通勤': 1});
      expect(req.corpus.rows['R419']!['playlist'], true);
      final parts = portraitBatches(req.corpus.rows, bytes: 4096);
      expect(parts.length, greaterThan(1));
      expect(parts.expand((e) => e.keys), orderedEquals(req.corpus.rows.keys));
      expect(req.prompt, isNot(contains('private session')));
      for (final secret in ['private song', 'private response', 'performer']) {
        expect(req.prompt, named ? contains(secret) : isNot(contains(secret)));
      }
    }
  });

  test(
    'profile reviews survive reopening and are not overwritten by inference',
    () async {
      final dir = await Directory.systemTemp.createTemp('axes');
      addTearDown(() => dir.delete(recursive: true));
      final journal = SenseJournal(dir);
      const first = TasteAxis('voice', '喜欢低沉人声');
      await journal.confirm([], portrait: '初次', axes: [first]);
      await journal.reviewAxis(
        const TasteAxis('voice', '喜欢低沉人声', trust: AxisTrust.rejected),
      );
      expect(journal.currentSummary, isEmpty);
      await journal.confirm(
        [],
        portrait: '第二次',
        axes: [first, const TasteAxis('mood', '偏好轻快')],
      );
      final fresh = SenseJournal(dir);
      await fresh.load();
      expect(fresh.previousPortrait, '初次');
      expect(fresh.axes['voice']!.trust, AxisTrust.rejected);
      expect(fresh.axisGuidance['人声'], contains('已否定'));
      expect(fresh.axisGuidance.containsKey('情绪'), false);
      await fresh.confirm([], portrait: '');
      expect(fresh.axes, isEmpty);
    },
  );

  test(
    'cross artist evidence, early skips, unknown identifiers and solo works',
    () {
      final rows = <String, Map<String, Object>>{
        for (var i = 0; i < 3; i++)
          'R$i': {
            'artist': 'A$i',
            'favorite': true,
            'tags': ['爵士'],
          },
      };
      final data = [
        {
          'key': 'genre',
          'text': '倾向爵士',
          'support': ['R0', 'R1', 'R2'],
          'against': [],
        },
        {
          'key': 'voice',
          'text': '不应推断',
          'support': ['R0'],
          'against': [],
        },
        {
          'key': 'melody',
          'text': '伪造依据',
          'support': ['R0', 'R1', 'R9'],
          'against': [],
        },
      ];
      final corpus = PortraitCorpus(rows);
      expect(corpus.analyze(data).single.trust, AxisTrust.supported);
      rows['R2']!['tags'] = ['摇滚'];
      expect(corpus.analyze(data).single.trust, AxisTrust.tentative);
      rows['R2']!['tags'] = ['爵士'];
      rows['R2']!['trackOnly'] = true;
      expect(corpus.analyze(data, includeLocal: false), isEmpty);
      rows['R2']!.remove('trackOnly');
      rows['R4'] = {
        'skips': 3,
        'tags': ['爵士'],
      };
      final uncertain = corpus.analyze(data).single;
      expect(uncertain.trust, AxisTrust.tentative);
      expect(uncertain.against.single, contains('早跳'));
      expect(jsonEncode(uncertain.toJson()), isNot(contains('R9')));
    },
  );
}
