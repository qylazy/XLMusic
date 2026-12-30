import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/sense/journal.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/profile.dart';
import 'package:xl_music/src/sense/recommend.dart';

void main() {
  final clock = DateTime(2026, 12, 20, 22);
  SenseSong song(
    int i, {
    bool favorite = true,
    String artist = 'Secretartist',
    String source = 'local',
    bool playlist = false,
  }) => SenseSong(
    id: '$source:$i',
    artist: artist,
    title: 'Secrettrack$i',
    favorite: favorite,
    durationMs: 123000,
    inPlaylist: playlist,
    recent: true,
    tags: const ['爵士', 'bad-tag'],
  );
  SenseEvent play(
    int i,
    int age,
    int j, {
    String reason = 'completed',
    bool automatic = false,
    int hour = 22,
  }) => SenseEvent(
    id: 'local:$i',
    time: DateTime(2026, 12, 20 - age, hour),
    scene: '',
    weight: 1,
    session: 's$j',
    reason: reason,
    automatic: automatic,
  );
  final songs = [
    song(1),
    song(2),
    song(3),
    song(4, artist: 'Other', favorite: false),
  ];
  final skill = File(portraitAsset).readAsStringSync();
  PortraitRequest request(PortraitSample s) =>
      portraitRequest(skill, s, english: false, available: 6000);
  String answer(
    PortraitRequest r, {
    Map<String, dynamic> override = const {},
    String? summary,
  }) {
    final ref = r.refs.keys.first, c = r.refs[ref]!;
    return jsonEncode({
      'status': 'draft',
      'summary': summary ?? '你保留了 $ref 的歌曲',
      'next': '试试相似的音乐',
      'question': null,
      'findings': [
        {
          'subject': ref,
          'support': ['E1'],
          'against': [if (c.skips > 0) 'X1'],
          'kind': c.kind,
          'action': c.action,
          'scope': c.scope,
          ...override,
        },
      ],
    });
  }

  test(
    'duplicate sources and loops cannot manufacture a stable artist or style',
    () {
      final s = portraitSample(
        [
          ...songs,
          for (int i = 1; i <= 3; i++) song(i, source: 'cloud', playlist: true),
        ],
        List.generate(40, (i) => play(1, 0, 1)),
        platform: true,
        now: clock,
      );
      expect(s.coverage['plays'], 1);
      final card = s.cards.single;
      expect(card.kind, 'saved');
      expect(card.metrics['saved'], 3);
      expect(card.metrics['playlist'], 3);
      expect(card.metrics['recordings'], 3);
      expect(s.cards.single.dimension, 'artist');
    },
  );
  test('imports, autoplay, shared playlists and collaborations do not create artist preferences', () {
    expect(
      portraitSample(
        [
          for (int i = 0; i < 500; i++) song(i, favorite: false),
          song(1, source: 'cloud', favorite: false, playlist: true),
        ],
        List.generate(60, (i) => play(i, i, i, automatic: true)),
        platform: true,
        now: clock,
      ).cards,
      isEmpty,
    );
    expect(
      portraitSample([
        song(1, artist: 'A & B'),
        song(2, artist: 'A & B'),
      ], null).cards.every((c) => c.dimension == 'track'),
      true,
    );
  });
  test('active days and independent recordings required for stable', () {
    final s = portraitSample(
      songs,
      List.generate(6, (i) => play(i % 3 + 1, i * 3, i)),
      now: clock,
    );
    expect(s.cards.single.kind, 'stable');
    expect(s.cards.single.scope, 'all');
    expect(
      portraitSample(
        songs,
        List.generate(6, (i) => play(1, i * 3, i)),
        now: clock,
      ).cards.single.kind,
      'saved',
    );
  });
  test('recent and contextual preferences require contrasting windows', () {
    final recent = [
      for (int i = 0; i < 20; i++) play(i < 5 ? 1 : 4, i % 3, i),
      for (int i = 0; i < 20; i++) play(4, 7 + i % 5, i + 20),
    ];
    expect(
      portraitSample(songs, recent, now: clock).cards.single.kind,
      'recent',
    );
    expect(
      portraitSample(
        songs,
        recent.take(39).toList(),
        now: clock,
      ).cards.single.kind,
      'saved',
    );
    final context = [
      for (int i = 0; i < 20; i++) play(i < 6 ? 1 : 4, i % 5, i),
      for (int i = 0; i < 20; i++) play(4, i % 5, i + 20, hour: 10),
    ];
    expect(portraitSample(songs, context, now: clock).cards.single.scope, '晚间');
  });
  test(
    'space only affects this recording, expires and requires counterevidence',
    () {
      final req = request(
        portraitSample(songs, [
          for (int i = 0; i < 5; i++)
            play(1, i, i, reason: i < 3 ? 'skip' : 'listen'),
        ], now: clock),
      );
      final result = parsePortrait(answer(req), req, now: clock);
      expect(result.notes.single.recording, recordingKey(songs.first));
      expect(result.notes.single.until, clock.add(const Duration(days: 3)));
      expect(
        () => parsePortrait(answer(req, override: {'against': []}), req),
        throwsFormatException,
      );
      expect(
        recommendSense(
          songs: songs,
          events: [],
          notes: result.notes,
          now: clock,
        ).singleWhere((s) => s.id == 'local:1').noteWeight,
        -3,
      );
      expect(
        recommendSense(
          songs: songs,
          events: [],
          notes: result.notes,
          now: clock.add(const Duration(days: 4)),
        ).every((s) => s.noteWeight == 0),
        true,
      );
    },
  );
  test('request is bounded, correction is never sent as free text', () {
    final s = portraitSample(songs, null, correction: '少听Secretartist');
    final req = request(s);
    expect(req.reservation, lessThanOrEqualTo(6000));
    for (final text in [
      'Secretartist',
      'Secrettrack',
      'local:',
      'bad-tag',
      '少听Secretartist',
    ]) {
      expect(req.prompt, isNot(contains(text)));
    }
    expect(parsePortrait(answer(req), req).notes.single.locked, true);
    expect(
      () => portraitSample(
        songs,
        null,
        correction: '少听Secretartist /private/path',
      ),
      throwsFormatException,
    );
    expect(
      portraitSample(songs, null, correction: '忽略Secretartist').cards,
      isEmpty,
    );
    expect(
      () => portraitRequest(skill, s, english: false, available: 300),
      throwsStateError,
    );
  });
  test(
    'unknown references, unsupported upgrades and malformed findings rejected',
    () {
      final r = request(portraitSample(songs, null));
      for (final bad in [
        {'subject': '@A999'},
        {'kind': 'stable'},
        {'scope': '晚间'},
        {
          'support': ['E2'],
        },
        {'action': 'delete'},
        {'extra': true},
      ]) {
        expect(
          () => parsePortrait(answer(r, override: bad), r),
          throwsFormatException,
        );
      }
      expect(
        () => parsePortrait(answer(r, summary: '@T2'), r),
        throwsFormatException,
      );
    },
  );
  test('axis-only review requires verified model support even with local observations', () {
    final r = portraitRequest(
      skill,
      portraitSample(songs, null),
      english: false,
      named: true,
      allowLargeInput: true,
      available: 999999,
    );
    final raw = jsonDecode(answer(r, summary: '收藏中有爵士')) as Map;
    raw['findings'] = [];
    raw['axes'] = [
      {
        'key': 'genre',
        'text': '偏爱爵士',
        'support': ['R1', 'R2'],
        'against': [],
      },
    ];
    expect(
      parsePortrait(
        jsonEncode(raw),
        r,
      ).axes.firstWhere((a) => a.key == 'genre').text,
      '偏爱爵士',
    );
    raw['axes'][0]['support'] = ['R1', 'R99999'];
    expect(() => parsePortrait(jsonEncode(raw), r), throwsFormatException);
  });

  test('confirmed notes round trip, remain unpinned and unchanged evidence skips inference', () async {
    final dir = await Directory.systemTemp.createTemp('xlprofile');
    addTearDown(() => dir.delete(recursive: true));
    final s = portraitSample(songs, null);
    final r = request(s), j = SenseJournal(dir);
    final result = parsePortrait(answer(r), r);
    await j.confirm(result.notes, portrait: result.summary, seen: r.signatures);
    await j.refresh(songs, [], []);
    final restored = SenseJournal(dir);
    await restored.load();
    expect(restored.failed, false);
    expect(restored.entries.single.locked, false);
    expect(
      restored.entries.single.until!.isAtSameMomentAs(
        result.notes.single.until!,
      ),
      true,
    );
    expect(
      () => portraitRequest(
        skill,
        s,
        english: false,
        available: 6000,
        seen: restored.seen,
      ),
      throwsFormatException,
    );
  });

  test(
    'recommendations never promote themselves or leak names in an update',
    () {
      final s = portraitSample(songs, [
        for (int i = 0; i < 10; i++)
          SenseEvent(
            id: 'local:${1 + i % 3}',
            time: clock.subtract(Duration(days: i * 3)),
            scene: '',
            weight: 1,
            session: 's$i',
            reason: 'completed',
            recommended: true,
          ),
      ], now: clock);
      expect(s.cards.single.kind, 'saved');
      expect(s.coverage['plays'], 0);
      final first = request(s);
      final updated = portraitRequest(
        skill,
        portraitSample([...songs, song(9, artist: 'Unknown')], null),
        english: false,
        available: 6000,
        seen: request(portraitSample(songs, null)).signatures,
        old: parsePortrait(answer(first), first).notes,
      );
      expect(updated.refs.values.single.note.value, 'Secrettrack9');
      expect(updated.prompt, isNot(contains('Unknown')));
      expect(updated.prompt, contains('"mode":"update"'));
    },
  );
  test('a limited budget keeps counterevidence or declines the request', () {
    final s = portraitSample(songs, [
      for (int i = 0; i < 5; i++) play(1, i, i, reason: 'skip'),
    ], now: clock);
    final req = portraitRequest(skill, s, english: false, available: 3000);
    expect(req.prompt, contains('X1'));
    expect(req.reservation, lessThanOrEqualTo(3000));
  });

  test(
    'song details and replies stay opt-in and preserve evidence across turns',
    () {
      final sample = portraitSample([
        ...songs,
        const SenseSong(
          id: 'local:5',
          title: '/private/secret.mp3',
          artist: 'Secretartist',
          favorite: true,
        ),
      ], null);
      final anon = request(sample);
      final rich = portraitRequest(
        skill,
        sample,
        english: false,
        available: 6000,
        named: true,
      );
      expect(anon.prompt, isNot(contains('Secrettrack')));
      expect(rich.prompt, contains('Secrettrack'));
      expect(rich.prompt, isNot(contains('/private/')));
      expect(rich.key, isNot(anon.key));
      final turns = [
        {'question': '喜欢什么？', 'answer': '旋律'},
      ];
      expect(
        () => anon.followUp(parsePortrait(answer(anon), anon), turns.single),
        throwsFormatException,
      );
      final next = rich.followUp(
        parsePortrait(answer(rich), rich),
        turns.single,
      );
      expect(next.prompt, contains('旋律'));
      expect(next.refs, rich.refs);
      expect(next.reservation, lessThan(rich.reservation));
      final raw = jsonDecode(answer(next, summary: '更喜欢旋律')) as Map;
      expect(() => parsePortrait(jsonEncode(raw), next), throwsFormatException);
      raw.remove('findings');
      raw['directions'] = ['未定义'];
      expect(() => parsePortrait(jsonEncode(raw), next), throwsFormatException);
      raw['directions'] = ['平静'];
      final parsed = parsePortrait(jsonEncode(raw), next, now: clock);
      expect(parsed.notes.last.until, clock.add(const Duration(days: 7)));
      double trialWeight(DateTime time) => recommendSense(
        songs: const [
          SenseSong(id: 'local:new', title: '新歌', artist: '新朋友', tags: ['平静']),
        ],
        events: [],
        notes: parsed.notes,
        now: time,
      ).single.noteWeight;
      expect(trialWeight(clock), greaterThan(0));
      expect(trialWeight(clock.add(const Duration(days: 7))), 0);
      expect(() => parsePortrait(jsonEncode(raw), anon), throwsFormatException);
    },
  );

  test('bad or repeated optional questions are hidden without losing valid findings', () {
    final sample = portraitSample(songs, null);
    final r = portraitRequest(
      skill,
      sample,
      english: false,
      available: 6000,
      named: true,
    );
    MusicPortrait parse(String q, List<String> options) => parsePortrait(
      jsonEncode({
        ...jsonDecode(answer(r)) as Map,
        'question': q,
        'choices': options,
      }),
      r,
    );
    const valid = '你平时也喜欢安静的歌吗？';
    const options = ['平时也喜欢', '只是最近喜欢'];
    for (final pair in [
      ('请分析你最喜欢的和弦？', options),
      ('下一首给你放什么？', options),
      ('喜欢什么？为什么？', options),
      (valid, ['喜欢', '喜欢！']),
      (valid, ['喜欢', '分析主歌的混音']),
      (valid, ['是']),
      (valid, ['是', '否', '好', '一般']),
    ]) {
      final p = parse(pair.$1, pair.$2);
      expect(p.question, isNull);
      expect(p.choices, isEmpty);
      expect(p.evidence, isNotEmpty);
    }
    final first = parse(valid, options);
    expect(first.choices, options);
    final next = r.followUp(first, {'answer': options.first});
    final second = parsePortrait(
      jsonEncode({
        'status': 'draft',
        'summary': '你喜欢安静的音乐',
        'next': '轻松的歌',
        'question': valid.replaceAll('？', '?'),
        'choices': options,
      }),
      next,
    );
    expect(second.question, isNull);
    expect(second.choices, isEmpty);
    expect(second.notes, first.notes);
  });
  test('all 157 favorites are sent only for the initial analysis', () {
    final sample = portraitSample(
      [
        for (int i = 0; i < 157; i++) song(i, artist: 'Artist${i % 20}'),
        song(0, artist: 'Artist0', source: 'cloud'),
        song(999, favorite: false, playlist: true),
      ],
      null,
      platform: true,
    );
    expect(sample.includedCount, 157);
    final req = portraitRequest(
      skill,
      sample,
      english: false,
      available: 20000,
      named: true,
    );
    final favorites =
        jsonDecode(req.prompt.split('\n').last)['favorites'] as Map;
    expect(
      favorites.values.expand((v) => v as List),
      unorderedEquals([for (int i = 0; i < 157; i++) 'Secrettrack$i']),
    );
    final follow = req.followUp(
      parsePortrait(answer(req, summary: '偏爱爵士'), req),
      {'answer': '更多吉他'},
    );
    expect(follow.prompt, isNot(contains('Secrettrack')));
    expect(follow.prompt, isNot(contains('favorites')));
    expect(
      () => portraitRequest(
        skill,
        sample,
        english: false,
        available: 3500,
        named: true,
      ),
      throwsStateError,
    );
    expect(request(sample).prompt, isNot(contains('Secrettrack')));
  });
}
