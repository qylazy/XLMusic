import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/recommend.dart';

final _now = DateTime(2026, 4, 1, 10);

SenseEvent _heard(
  String id,
  DateTime time, {
  double weight = 2,
  String scene = '',
  String reason = 'completed',
  String session = 'A',
}) => SenseEvent(
  id: id,
  time: time,
  scene: scene,
  weight: weight,
  session: session,
  reason: reason,
);

List<String> _ids(
  List<SenseSong> songs, {
  SenseIntent intent = const SenseIntent(),
  List<SenseEvent> history = const [],
  String? anchor,
  List<SenseIntent> rules = const [],
  Set<String> excluded = const {},
  int seed = 0,
}) => recommendSense(
  songs: songs,
  events: history,
  intent: intent,
  anchorId: anchor,
  rules: rules,
  excludedIds: excluded,
  seed: seed,
  now: _now,
).map((p) => p.id).toList();

void main() {
  test(
    'unfamiliar songs invite discovery without inventing personal evidence',
    () {
      for (final english in [true, false]) {
        final result = recommendSense(
          songs: const [SenseSong(id: 'a', title: 'Evening', artist: 'Band')],
          events: const [],
          english: english,
          now: _now,
        ).single;
        expect(
          result.reason,
          english ? 'Try something different' : '换换口味，试试这首',
        );
        expect(
          compactSenseReason(result.reason),
          english ? 'For variety' : '换换口味',
        );
      }
      expect(compactSenseReason('AI 参考了你的收藏《雨天》'), isNull);
      expect(
        compactSenseReason('You recently played Early Summer by this artist'),
        isNull,
      );
    },
  );

  test('memory filters remove daily and heard works before the shortlist', () {
    final stats = SenseRankStats();
    final picks = recommendSense(
      songs: const [
        SenseSong(id: 'cloud:a', title: 'Night Drive (Live)', artist: 'A'),
        SenseSong(id: 'local:b', title: 'NightDrive', artist: 'B'),
        SenseSong(id: 'local:c', title: '夜 空', artist: 'C'),
        SenseSong(id: 'cloud:d', title: '夜空 (翻唱)', artist: 'D'),
        SenseSong(id: 'cloud:e', title: 'Night Drive (Part II)', artist: 'E'),
      ],
      events: const [],
      excludedIds: const {'local:c'},
      memoryFilters: (
        unconfirmed: const {},
        dailyWorks: {senseWork('night drive')},
      ),
      stats: stats,
      limit: 1,
    );
    expect(picks.single.id, 'cloud:e');
    expect(stats.duplicateDaily, 1);
    expect(stats.eligible, 1);
  });

  test(
    'a recently heard platform work also excludes another service’s edition',
    () {
      final picks = recommendSense(
        songs: const [
          SenseSong(
            id: 'cloud:a',
            title: 'Night Drive (Live)',
            artist: 'First',
          ),
          SenseSong(id: 'local:b', title: 'Night Drive', artist: 'Cover'),
          SenseSong(
            id: 'cloud:c',
            title: 'Night Drive (Part II)',
            artist: 'First',
          ),
        ],
        events: const [],
        intent: const SenseIntent(mode: SenseMode.discover),
        excludedWorks: const {'Night Drive'},
      );
      expect(picks.single.id, 'cloud:c');
    },
  );
  test(
    'a single stated preference has one subject and an explicit direction',
    () {
      for (final (input, tag, less) in [
        ('最近少听摇滚', '摇滚', true),
        ('我不太喜欢说唱', '嘻哈', true),
        ('以后想多听粤语歌', '粤语', false),
        ('我喜欢轻快的音乐', '轻快', false),
        ('prefer jazz', '爵士', false),
        ('less rock', '摇滚', true),
        ('喜欢不插电', '不插电', false),
      ]) {
        final result = sensePreference(input, allowArtist: true)!;
        expect(result.tag, isTrue, reason: input);
        expect(result.value, tag, reason: input);
        expect(result.less, less, reason: input);
      }
      final artist = sensePreference('我不喜欢南岸乐队的歌', allowArtist: true)!;
      expect(artist.tag, isFalse);
      expect(artist.value, '南岸乐队');
      expect(artist.less, isTrue);
      for (final text in [
        '不要现场版',
        '不喜欢摇滚但喜欢电子',
        '不是不喜欢流行',
        '少听爵士，多听民谣',
        '粤语或英语',
      ]) {
        expect(sensePreference(text, allowArtist: true), isNull, reason: text);
      }
      expect(sensePreference('爵士', requireVerb: true), isNull);
    },
  );
  test('reasons cite an actual related favorite, never a skipped song', () {
    const songs = [
      SenseSong(id: '1', title: '雨天', artist: '甲', favorite: true),
      SenseSong(id: '2', title: '雪天', artist: '甲'),
      SenseSong(id: '3', title: '晴天', artist: '甲'),
    ];
    final picks = recommendSense(
      songs: songs,
      events: [
        _heard('1', _now, reason: 'favorite', weight: 8),
        _heard('3', _now, reason: 'skip', weight: -2),
      ],
      now: _now,
    );
    expect(picks.singleWhere((p) => p.id == '2').reason, '你收藏过 TA 的《雨天》');
    final recent = recommendSense(
      songs: songs,
      events: [_heard('3', _now)],
      now: _now,
    );
    expect(recent.singleWhere((p) => p.id == '2').reason, '你最近听过 TA 的《晴天》');
  });

  test('the visible profile uses the ranker evidence and excludes unavailable events', () {
    const songs = [
      SenseSong(id: 'A', title: 'Title', artist: 'Singer', tags: ['爵士']),
    ];
    final events = [_heard('A', _now), _heard('B', _now)];
    final snapshot = senseProfile(songs, events, now: _now);
    expect(snapshot.matched, 1);
    final stats = SenseRankStats();
    final pick = recommendSense(
      songs: songs,
      events: events,
      now: _now,
      stats: stats,
    ).single;
    expect(pick.songWeight, 4 * snapshot.tracks['A']!);
    expect(pick.artistWeight, 3 * snapshot.artists.values.single);
    expect(snapshot.tags, isEmpty, reason: 'one work cannot establish a style');
    expect(pick.tagWeight, 0);
    expect(stats.history, snapshot.matched);
    expect(stats.eligible, 1);
  });

  test(
    'local parsing preserves time, scene, exception, and reversible filters',
    () {
      final intent = parseSenseIntent('接着昨晚写代码后半段的感觉，今天想听中文。以后写代码时别放现场版');
      expect(intent.mode, SenseMode.resume);
      expect(intent.scene, '专注');
      expect(intent.tags, ['国语']);
      expect(intent.when, 'yesterday_evening');
      expect(intent.secondHalf, isTrue);
      expect(intent.excludeLive, isTrue);
      expect(intent.remember, isTrue);
      final parsed = parseSenseIntent(
        '以后不要给我推荐 Live 版本，周杰伦的除外',
        artists: ['周杰伦'],
      );
      expect(parsed.exceptArtist, '周杰伦');
      expect(parsed.artist, isEmpty);
      expect(parsed.excludeLive, isTrue);
      expect(parseSenseIntent('只听熟悉的歌').mode, SenseMode.familiar);
      expect(parseSenseIntent('放点没听过的歌').mode, SenseMode.discover);
      expect(parseSenseIntent('今天别放摇滚').excludedTags, ['摇滚']);
      expect(parseSenseIntent('只听爵士').strictTags, isTrue);
      expect(
        parseSenseIntent('不想听歌手甲', artists: ['歌手甲']).excludedArtist,
        '歌手甲',
      );
      expect(parseSenseIntent('来点周杰伦的歌', artists: ['周杰伦']).artist, '周杰伦');
      expect(
        SenseIntent.fromJson(jsonDecode(jsonEncode(intent.toJson()))).toJson(),
        intent.toJson(),
      );
    },
  );

  test(
    'explicit titles and unfamiliar artists work without remote extraction',
    () {
      expect(parseSenseIntent('想听薛之谦的歌').keyword, '薛之谦');
      expect(parseSenseIntent('想听伤感的歌').keyword, isEmpty);
      expect(parseSenseIntent('搜索薛之谦的歌，把前50首放进播放队列').keyword, '薛之谦');
      expect(parseSenseIntent('搜索 https://example.invalid').keyword, isEmpty);
      final named = parseSenseIntent('放一首《今天》');
      expect(SenseIntent.fromJson(named.toJson()).keyword, '今天');
      const songs = [
        SenseSong(id: 'a', title: '晴天', artist: '甲', album: '雨'),
        SenseSong(id: 'b', title: '雨天', artist: '乙', favorite: true),
      ];
      expect(_ids(songs, intent: parseSenseIntent('播放《晴天》')), ['a']);
      expect(_ids(songs, intent: parseSenseIntent('搜 甲 雨')), ['a']);
      expect(_ids(songs, intent: parseSenseIntent('搜《海岸》')), isEmpty);
    },
  );

  test('a named style reference is independent of the current song and survives AI parsing and saved recipes', () {
    const request = '想听类似薛之谦类型的情歌';
    for (final text in [
      request,
      '搜索类似薛之谦的情歌',
      '想听像薛之谦那样的情歌',
      '跟薛之谦风格相近的情歌',
      '找和薛之谦类似的歌手',
    ]) {
      final local = parseSenseIntent(text, artists: ['薛之谦']);
      expect(local.referenceArtist, '薛之谦', reason: text);
      expect(local.artist, isEmpty);
      expect(local.keyword, isEmpty);
      expect(local.mode, SenseMode.auto);
    }
    final intent = parseSenseReply(
      '{"mode":"similar","keyword":"薛之谦","tags":["流行","国语"],"queries":["林宥嘉","李荣浩"]}',
      local: parseSenseIntent(request, artists: ['薛之谦']),
      text: request,
      discovery: true,
    );
    expect(intent.mode, SenseMode.auto);
    expect(intent.keyword, isEmpty);
    expect(intent.artist, isEmpty);
    final saved = SenseIntent.fromJson(intent.toJson());
    expect(saved.referenceArtist, '薛之谦');
    expect(saved.queries, ['林宥嘉', '李荣浩']);
    const songs = [
      SenseSong(id: 'requested', title: '演员', artist: '薛之谦'),
      SenseSong(id: 'suggested', title: '说谎', artist: '林宥嘉', discovery: true),
      SenseSong(id: 'other', title: '路过', artist: '乙', tags: ['伤感', '流行']),
      SenseSong(
        id: 'unrelated',
        title: '说谎者',
        artist: '丙',
        tags: ['国语', '流行', '热血'],
      ),
      SenseSong(id: 'wrong', title: '致薛之谦', artist: '丁', discovery: true),
      SenseSong(id: 'playing', title: '另一首', artist: '回音哥'),
    ];
    for (final anchor in [null, 'playing']) {
      expect(
        _ids(songs, intent: saved, anchor: anchor),
        unorderedEquals(['requested', 'suggested', 'other']),
      );
    }
    expect(
      _ids(songs, intent: saved.copyWith(excludedArtist: '林宥嘉')),
      unorderedEquals(['requested', 'other']),
    );
    expect(
      _ids(songs, intent: saved.copyWith(strictTags: true, tags: ['粤语'])),
      isEmpty,
    );
  });

  test('current-song similarity and direct artist filters still work independently', () {
    const songs = [
      SenseSong(id: 'current', title: '在听', artist: '甲', tags: ['爵士']),
      SenseSong(id: 'next', title: '其他', artist: '甲'),
      SenseSong(id: 'related', title: '即兴', artist: '乙', tags: ['爵士']),
    ];
    for (final text in [
      '来点像这首的歌',
      '与当前这首相似的歌',
      '类似正在播放的歌曲',
      'similar to this song',
    ]) {
      final intent = parseSenseIntent(text);
      expect(intent.mode, SenseMode.similar, reason: text);
      expect(intent.referenceArtist, isEmpty);
      expect(_ids(songs, intent: intent, anchor: 'current'), ['related']);
      expect(_ids(songs, intent: intent), isEmpty);
    }
    final named = parseSenseIntent('想听甲的情歌', artists: ['甲']);
    expect(_ids(songs, intent: named), unorderedEquals(['current', 'next']));
    final interpreted = parseSenseReply(
      '{"mode":"similar","keyword":"甲"}',
      local: named,
      text: '想听甲的情歌',
    );
    expect(interpreted.mode, SenseMode.auto);
    expect(interpreted.artist, '甲');
    expect(
      _ids(songs, intent: interpreted),
      unorderedEquals(['current', 'next']),
    );
    expect(parseSenseIntent('想听薛之谦的情歌').keyword, '薛之谦');
    expect(
      parseSenseIntent('类似 https://example.invalid 的情歌').referenceArtist,
      isEmpty,
    );
    expect(
      () => SenseIntent.fromJson({'referenceArtist': '/tmp/private'}),
      throwsFormatException,
    );
  });

  test(
    'model accepts allowed fields only and cannot bypass local constraints',
    () {
      expect(sensePrompt('来点新歌'), isNot(contains('queries')));
      expect(sensePrompt('来点新歌', discovery: true), contains('queries'));
      expect(() => sensePrompt('x' * 257), throwsFormatException);
      const local = SenseIntent(
        scene: '专注',
        tags: ['粤语'],
        strictTags: true,
        excludeLive: true,
      );
      final intent = parseSenseReply(
        '{"mode":"discover","scene":"运动","tags":["摇滚"],"keyword":"编造"}',
        local: local,
        text: '更多粤语',
      );
      expect(intent.mode, SenseMode.discover);
      expect(intent.scene, '专注');
      expect(intent.tags, ['粤语']);
      expect(intent.keyword, '');
      expect(intent.excludeLive, isTrue);
      for (final data in [
        '[]',
        '{"mode":"delete"}',
        '{"scene":false}',
        '{"when":"all"}',
        '{"tags":["untrusted"]}',
        '{"tags":1}',
        '{"remember":true}',
        '{"excludeLive":false}',
        '{"command":"remove"}',
        '{"queries":["甲"]}',
      ]) {
        expect(
          () => parseSenseReply(data),
          throwsFormatException,
          reason: data,
        );
      }
    },
  );

  test(
    'discovery terms are bounded, validated entities, never an echoed request',
    () {
      final result = parseSenseReply(
        '{"queries":["周杰伦","晴天","轻一点的旋律"]}',
        discovery: true,
        text: '轻一点的旋律',
      );
      expect(result.queries, ['周杰伦', '晴天']);
      expect(result.keyword, isEmpty);
      for (final term in [
        'file:///tmp/song',
        'https://example.org',
        '/tmp/path',
        'test.org',
        '给我播放这首歌',
        'x' * 100,
      ]) {
        expect(
          () => parseSenseReply(
            jsonEncode({
              'queries': [term],
            }),
            discovery: true,
            text: '新歌',
          ),
          throwsFormatException,
        );
      }
      expect(
        () => parseSenseReply(
          '{"queries":["甲","乙","丙","丁"]}',
          discovery: true,
          text: '听歌',
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'explicit metadata tags only, no vocal language inferred from script',
    () {
      expect(senseMetadataTags('晴天', 'Afterglow'), isEmpty);
      expect(senseMetadataTags('Happy', ''), isEmpty);
      expect(senseMetadataTags('Happy', 'Happy'), isEmpty);
      expect(senseMetadataTags('Flower', 'English Rose'), isEmpty);
      expect(senseMetadataTags('Flower (English)', ''), contains('英语'));
      expect(
        senseMetadataTags('吟唱（粤语版）', 'Jazz Piano'),
        containsAll(['粤语', '钢琴', '爵士']),
      );
      expect(
        senseMetadataTags('Day (Instrumental)', 'Deep Work'),
        containsAll(['纯音乐', '专注']),
      );
      expect(senseMetadataTags('Pure (English Version)', ''), contains('英语'));
    },
  );

  test(
    'scoped live ban and explicit exclusions take precedence over favorites',
    () {
      const songs = [
        SenseSong(id: '1', title: '星光 (Live)', artist: '周杰伦'),
        SenseSong(
          id: '2',
          title: '落日',
          artist: '乙',
          album: '演唱会',
          favorite: true,
        ),
        SenseSong(id: '3', title: 'Live Forever', artist: '丙', tags: ['摇滚']),
        SenseSong(id: '4', title: '明天', artist: '周杰伦 / 乙'),
      ];
      const rules = [
        SenseIntent(scene: '专注', excludeLive: true, exceptArtist: '周杰伦'),
      ];
      expect(_ids(songs, rules: rules), hasLength(4));
      expect(
        _ids(
          songs,
          rules: rules,
          intent: const SenseIntent(scene: '专注', artist: '乙'),
        ),
        ['4'],
      );
      expect(
        _ids(
          songs,
          intent: const SenseIntent(
            excludedArtist: '乙',
            excludeLive: true,
            exceptArtist: '周杰伦',
          ),
        ),
        unorderedEquals(['1', '3']),
      );
      expect(
        _ids(
          songs,
          intent: const SenseIntent(excludeLive: true, excludedTags: ['摇滚']),
        ),
        ['4'],
      );
    },
  );

  test(
    'recommend one version per title across artists, editions and platforms',
    () {
      const songs = [
        SenseSong(id: '1', title: '晴天', artist: '甲', durationMs: 198000),
        SenseSong(
          id: '2',
          title: ' 晴天 ',
          artist: '甲',
          durationMs: 201000,
          favorite: true,
        ),
        SenseSong(id: '3', title: '晴天', artist: '甲', durationMs: 250000),
        SenseSong(
          id: '4',
          title: '晴天',
          artist: '甲',
          durationMs: 200000,
          album: 'Live at Dome',
        ),
        SenseSong(
          id: '5',
          title: '晴天',
          artist: '甲',
          durationMs: 200000,
          album: 'Remix',
        ),
      ];
      final versions = [
        ...songs,
        const SenseSong(id: '6', title: '晴天', artist: '乙'),
        const SenseSong(id: '7', title: '晴天（翻唱版）', artist: '丙'),
        const SenseSong(id: '8', title: '晴天 (Live)', artist: '丁'),
        const SenseSong(id: '9', title: '晴天 (Part II)', artist: '甲'),
      ];
      expect(_ids(versions), unorderedEquals(['2', '9']));
      expect(_ids(versions, excluded: {'1'}), ['9']);
    },
  );

  test(
    'yesterday evening resolves the right session half across a month boundary',
    () {
      const songs = [
        SenseSong(id: 'a', title: 'A', artist: 'A'),
        SenseSong(id: 'b', title: 'B', artist: 'B'),
        SenseSong(id: 'c', title: 'C', artist: 'C'),
        SenseSong(id: 'd', title: 'D', artist: 'B'),
      ];
      final history = [
        _heard('a', DateTime(2026, 3, 31, 18, 30), scene: '专注'),
        _heard('b', DateTime(2026, 3, 31, 19), scene: '专注'),
        _heard('c', DateTime(2026, 3, 31, 22), scene: '运动', session: 'B'),
        _heard('a', DateTime(2026, 4, 1, 8), scene: '专注', session: 'C'),
      ];
      final intent = parseSenseIntent('昨晚写代码后半段');
      expect(
        _ids(songs, intent: intent, history: history),
        unorderedEquals(['b', 'd']),
      );
      expect(_ids(songs, intent: intent), isEmpty);
      const similar = SenseIntent(mode: SenseMode.similar);
      expect(_ids(songs, intent: similar, anchor: 'b'), isEmpty);
      expect(_ids(songs, intent: similar, anchor: 'missing'), isEmpty);
    },
  );

  test('similar uses musical evidence and counts collaborations against the artist cap', () {
    final credits = [
      '甲',
      '乙、丙',
      '甲、丁',
      '歌手',
      '歌手',
      '歌手',
      for (var i = 0; i < 7; i++) '其他$i',
    ];
    final result = diverseSimilar(credits, '甲、乙', 20, (a) => a);
    expect(result, hasLength(10));
    expect(result.last, '甲');
    expect(result.where((a) => a == '歌手'), hasLength(2));
    expect(result, isNot(contains('乙、丙')));
  });

  test('specific requests allow relevant discovered songs only for soft preferences', () {
    const songs = [
      SenseSong(id: '1', title: 'A', artist: '甲', favorite: true),
      SenseSong(id: '2', title: 'B', artist: '乙', tags: ['爵士']),
      SenseSong(id: '3', title: 'C', artist: '乙', discovery: true),
    ];
    expect(_ids(songs, intent: parseSenseIntent('想听爵士')), ['2']);
    final suggested = parseSenseIntent('想听爵士').copyWith(queries: ['乙']);
    expect(_ids(songs, intent: suggested), unorderedEquals(['2', '3']));
    expect(_ids(songs, intent: parseSenseIntent('只听爵士')), ['2']);
    expect(_ids(songs, intent: parseSenseIntent('只听粤语')), isEmpty);
    expect(_ids(songs, intent: parseSenseIntent('只听熟歌')), ['1']);
    expect(_ids(songs, intent: parseSenseIntent('来点新歌')).first, isNot('1'));
  });

  test(
    'newer evidence wins, an isolated skip does not penalize the artist',
    () {
      const songs = [
        SenseSong(id: 'a', title: 'A', artist: '甲'),
        SenseSong(id: 'b', title: 'B', artist: '乙'),
        SenseSong(id: 'c', title: 'C', artist: '甲'),
      ];
      final history = [
        _heard(
          'b',
          _now.subtract(const Duration(days: 80)),
          reason: 'favorite',
          weight: 8,
        ),
        _heard(
          'a',
          _now.subtract(const Duration(hours: 1)),
          reason: 'favorite',
          weight: 8,
        ),
        _heard('a', _now, reason: 'skip', weight: -2),
      ];
      expect(_ids(songs, history: history.take(2).toList()).first, 'a');
      double score(List<SenseEvent> events) => recommendSense(
        songs: songs,
        events: events,
        now: _now,
      ).singleWhere((x) => x.id == 'c').score;
      expect(score(history), score(history.take(2).toList()));
      expect(_ids(songs, history: history).first, isNot('a'));
    },
  );

  test(
    'a skip is not a completed listen and cross-day penalties stay in context',
    () {
      const song = SenseSong(
        id: 'a',
        title: 'A',
        artist: '甲',
        tags: ['专注', '驾驶'],
      );
      final history = [
        for (final days in [4, 3, 2])
          _heard(
            'a',
            _now.subtract(Duration(days: days)),
            scene: '专注',
            reason: 'skip',
            weight: -2,
          ),
      ];
      double score(String scene) => recommendSense(
        songs: [song],
        events: history,
        now: _now,
        intent: SenseIntent(scene: scene),
      ).single.score;
      expect(score('专注'), lessThan(score('驾驶')));
      expect(
        _ids(
          [song],
          history: history,
          intent: const SenseIntent(mode: SenseMode.familiar),
        ),
        isEmpty,
      );
    },
  );

  test(
    'reroll is reproducible, honors queued IDs and interleaves new tracks',
    () {
      final songs = List.generate(
        60,
        (i) => SenseSong(id: '$i', title: '$i', artist: '$i', favorite: i < 30),
      );
      final first = _ids(songs, seed: 1, excluded: {'3'});
      expect(_ids(songs, seed: 1, excluded: {'3'}), first);
      expect(first, isNot(contains('3')));
      expect(first, hasLength(20));
      expect(_ids(songs, seed: 2, excluded: {'3'}), isNot(first));
      expect(
        first.take(10).where((id) => int.parse(id) >= 30).length,
        greaterThanOrEqualTo(2),
      );
    },
  );
}
