import 'dart:convert';

import 'package:test/test.dart';
import 'package:xl_lyrics/src/api.dart';
import 'package:xl_lyrics/src/providers/kugou.dart';
import 'package:xl_lyrics/src/providers/soda.dart';
import 'package:xl_lyrics/src/timeline.dart';

const soda = SodaProvider();
const kugou = KugouProvider();
const query = LyricQuery(title: '样本 & 1', artist: '甲', durationMs: 91234);
const sodaItem = LyricCandidate(
  source: LyricSource.soda,
  id: '7000000000000000001',
  title: '样本 & 1',
  artist: '甲',
  durationMs: 91000,
);
const kugouItem = LyricCandidate(
  source: LyricSource.kugou,
  id: '123',
  title: '样本 & 1',
  artist: '甲',
  durationMs: 91234,
  extra: {'accesskey': 'example77'},
);

class _Http implements LyricHttp {
  _Http([this.replies = const []]);
  final List<Object> replies;
  final urls = <Uri>[];

  @override
  Future<String> request(
    Uri url, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    expect(url.scheme, 'https');
    expect(url.authority, url.host);
    expect(body, isNull);
    final kugou = url.host == 'lyrics.kugou.com';
    expect(headers.keys.toSet(), {
      'Accept',
      'User-Agent',
      if (kugou) 'Referer',
    });
    if (kugou) expect(headers['Referer'], 'https://www.kugou.com/');
    urls.add(url);
    expect(urls.length, lessThanOrEqualTo(replies.length));
    return jsonEncode(replies[urls.length - 1]);
  }
}

Map<String, Object> _detail({
  Object content = '[1000,500]A',
  String type = 'krc',
  Map<String, Object> changes = const {},
}) => {
  'status_info': <String, Object>{},
  'seo_track': {
    'track': {
      'id': sodaItem.id,
      'duration': 91234,
      'name': sodaItem.title,
      'artists': [
        {'name': sodaItem.artist},
      ],
      ...changes,
    },
    'lyric': {
      'content': content,
      'type': type,
      'translations': {'cn': '[00:01.00]甲'},
    },
  },
};

Map<String, Object> _download(
  String text, {
  String fmt = 'lrc',
  String charset = 'utf8',
  Object? content,
}) => {
  'status': 200,
  'id': kugouItem.id,
  'fmt': fmt,
  'charset': charset,
  'content': content ?? base64.encode(utf8.encode(text)),
};

const _krcFixture =
    'a3JjMV/MaXejkFIsU8kcoIPZ7ClQwY6J1Dxpev2TsA/TxsxcEQ2RVLfSlm9/tRqAmCyVXy1pUrhlPcjiOSw4jn1hpipr/LuuzM1cg/tZlofL1Yjpc+K9RNViSneUMkMi58XxuU9jhbYOopyCqy2D0xQXVlt6Ytf/bU5RE/vt9SScPGkcONX8IgrjlUVPc5JDnBE4NMbttXoVx84DBn0W6v3y5OS7xFQP1RWiHehpZZ9kNJyYJpffvuzw9IxRNjE=';

void main() {
  test(
    'Soda accepts only matching catalog rows and ignores audio URLs',
    () async {
      expect(soda.hosts, {
        'api-vehicle.volcengine.com',
        'beta-luna.douyin.com',
      });
      final row = {
        'source': 'qishui',
        'item_id': sodaItem.id,
        'title': sodaItem.title,
        'author_info': {'name': sodaItem.artist},
        'duration': 91,
        'collection_name': 'playlist',
        'play_url': 'https://invalid.example/audio',
      };
      final http = _Http([
        {
          'errno': 0,
          'data': {
            'list': [
              {...row, 'source': 'other'},
              {...row, 'item_id': '../wrong'},
              {...row, 'duration': -1},
              row,
              row,
            ],
          },
        },
        _detail(
          content:
              '[1000,800]<0,300,0>A <300,500,0>B\r\n'
              '[62501,200]C\n[99999,500]D\n[63000,500]<bad',
        ),
      ]);
      final item = (await soda.search(http, query)).single;
      expect(item.source, LyricSource.soda);
      expect(item.durationMs, 91000);
      expect(item.album, isEmpty);
      expect(item.extra, isEmpty);
      final result = await soda.fetch(http, item);
      expect(result?.text, '[00:01.000]A B\n[01:02.501]C');
      expect(result?.translation, '[00:01.00]甲');
      expect(result!.wordTimings.keys, [1000]);
      expect(
        result.wordTimings[1000]!.map((w) => (w.text, w.startMs, w.endMs)),
        [('A ', 1000, 1300), ('B', 1300, 1800)],
      );
      expect(http.urls.map((uri) => uri.host), [
        'api-vehicle.volcengine.com',
        'beta-luna.douyin.com',
      ]);
      expect(http.urls.first.queryParameters['keyword'], query.keyword);
      expect(http.urls.last.queryParameters['track_id'], sodaItem.id);
    },
  );

  test(
    'Soda uses true absolute intervals and keeps the gaps and spaces',
    () async {
      final data = _detail(
        content:
            '[24229,1361]<0,341,0>天<360,341,0>空<720,641,0>！\n'
            '[62501,1200]<100,175,0>  In <300,380,1>the <850,350,0>sky.  ',
        changes: {
          'artists': [
            {'name': '甲'},
            {'name': '乙'},
          ],
        },
      );
      Future<LyricPayload?> fetch(String artist) => soda.fetch(
        _Http([data]),
        LyricCandidate(
          source: sodaItem.source,
          id: sodaItem.id,
          title: sodaItem.title,
          artist: artist,
          durationMs: sodaItem.durationMs,
        ),
      );
      final result = (await fetch('甲/乙'))!;
      expect(result.text, '[00:24.229]天空！\n[01:02.501]In the sky.');
      expect(
        result.wordTimings[24229]!.map((w) => (w.text, w.startMs, w.endMs)),
        [('天', 24229, 24570), ('空', 24589, 24930), ('！', 24949, 25590)],
      );
      expect(
        result.wordTimings[62501]!.map((w) => (w.text, w.startMs, w.endMs)),
        [('In ', 62601, 62776), ('the ', 62801, 63181), ('sky.', 63351, 63701)],
      );
      expect((await fetch('甲 / 乙'))?.text, result.text);
      expect(await fetch('甲 / 丙'), isNull);
      expect(await fetch('乙 / 甲'), isNull);
    },
  );

  test('Soda retains line text for incomplete or unsafe word timing', () async {
    final result = (await soda.fetch(
      _Http([
        _detail(
          content:
              '[1000,900]Only one line\n'
              '[2000,900]<0,900,0>Only one tag\n'
              '[3000,900]<0,0,0>A<0,200,0>B\n'
              '[4000,900]<0,400,0>A<350,100,0>B\n'
              '[5000,900]<0,400,0>A<450,500,0>B\n'
              '[6000,900]<-2,300,0>A<300,600,0>B\n'
              '[7000,900]A<0,400,0>B<400,400,0>C\n'
              '[8000,900]<0,400,0><400,400,0>B\n'
              '[9000,900]<0,400,0>A<400,400,0>B\n'
              '[9000,500]Simultaneous\n'
              '[10000,900]<0,400,0>A<400,400,0>B\n'
              '[91000,900]<0,400,0>A<400,400,0>B',
        ),
      ]),
      sodaItem,
    ))!;
    expect(result.wordTimings.keys, [10000]);
    expect(LineSplitter.split(result.text), hasLength(12));
    expect(result.text, contains('[00:07.000]ABC'));
    expect(result.text, endsWith('[01:31.000]AB'));
    expect(result.text, isNot(contains('<')));
  });

  test('Soda preserves top-level LRC and rejects stale metadata', () async {
    final http = _Http([
      {
        ..._detail(),
        'lyric': {'type': 'LRC', 'content': '[01:03.50]B'},
      },
    ]);
    final payload = (await soda.fetch(http, sodaItem))!;
    expect(payload.text, '[01:03.50]B');
    expect(payload.wordTimings, isEmpty);
    for (final change in <Map<String, Object>>[
      {'id': '42'},
      {'duration': 95000},
      {'name': '样本 & 1 (Live)'},
      {
        'artists': [
          {'name': '乙'},
        ],
      },
    ]) {
      expect(
        await soda.fetch(_Http([_detail(changes: change)]), sodaItem),
        isNull,
      );
    }
  });

  test(
    'Soda accepts a long final-line header only for in-bounds words',
    () async {
      final http = _Http([
        _detail(content: '[90000,92000]<0,300,0>A<400,834,0>B'),
        _detail(content: '[90000,92000]<0,300,0>A<400,835,0>B'),
      ]);
      final inBounds = (await soda.fetch(http, sodaItem))!;
      expect(inBounds.wordTimings[90000]!.last.endMs, 91234);
      final beyondEnd = (await soda.fetch(http, sodaItem))!;
      expect(beyondEnd.wordTimings, isEmpty);
      expect(beyondEnd.text, inBounds.text);
    },
  );

  test(
    'Soda rejects unsupported, untimed, malformed or unbounded content',
    () async {
      for (final detail in [
        _detail(type: 'encrypted'),
        _detail(type: 'lrc', content: '[00:01.00]\n[ar:test]'),
        _detail(content: '[101,600]<broken'),
        _detail(content: '[9,1]x\n' * 2001),
        _detail(content: '[0,1]${'x' * (512 * 1024)}'),
      ]) {
        expect(await soda.fetch(_Http([detail]), sodaItem), isNull);
      }
      await expectLater(
        soda.fetch(
          _Http([
            {
              ..._detail(),
              'status_info': {'status_code': 1},
            },
          ]),
          sodaItem,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'Kugou uses the singer first, milliseconds and KRC word lyrics',
    () async {
      expect(kugou.hosts, {'lyrics.kugou.com'});
      final row = {
        'id': kugouItem.id,
        'accesskey': 'example77',
        'song': query.title,
        'singer': query.artist,
        'duration': query.durationMs,
      };
      final http = _Http([
        {
          'status': 200,
          'candidates': [
            {...row, 'accesskey': '../'},
            {...row, 'duration': 'bad'},
            row,
            row,
          ],
        },
        _download('', fmt: 'krc', charset: '', content: _krcFixture),
      ]);
      final result = (await kugou.search(http, query)).single;
      expect(result.durationMs, query.durationMs);
      expect(result.extra['accesskey'], 'example77');
      final payload = (await kugou.fetch(http, result))!;
      expect(payload.text, '[00:01.250]Hello world\n[00:03.250]Bye\n');
      expect(payload.translation, '[00:01.250]你好 世界\n[00:03.250]再见\n');
      expect(
        payload.wordTimings[1250]!.map(
          (word) => (word.text, word.startMs, word.endMs),
        ),
        [('Hello ', 1250, 1750), ('world', 1750, 2250)],
      );
      final timeline = LyricTimeline.parse(payload);
      expect(timeline.wordSynced, isTrue);
      expect(
        timeline.lines.first.words.map((word) => word.text).join(),
        'Hello world',
      );
      expect(http.urls.map((url) => url.path), ['/search', '/download']);
      expect(http.urls.first.queryParameters['keyword'], '甲 - 样本 & 1');
      expect(http.urls.first.queryParameters['duration'], '91234');
      expect(http.urls.last.queryParameters['fmt'], 'krc');
      expect(http.urls.last.queryParameters['accesskey'], 'example77');
      expect(http.urls.last.queryParameters['id'], '123');
    },
  );

  test('Kugou falls back to line LRC when KRC is not usable', () async {
    const text = '[ar:test]\n[00:00.12]样本';
    final http = _Http([
      _download('not a krc payload', fmt: 'krc'),
      _download(text),
    ]);
    final payload = (await kugou.fetch(http, kugouItem))!;
    expect(payload.text, text);
    expect(payload.wordTimings, isEmpty);
    expect(http.urls.map((url) => url.queryParameters['fmt']), ['krc', 'lrc']);
  });

  test(
    'Kugou rejects mismatched ID, wrong format and fake timestamps',
    () async {
      final data = _download('[00:01.00]A');
      for (final reply in [
        {...data, 'id': '99'},
        {...data, 'fmt': 'krc'},
        {...data, 'charset': 'gbk'},
        _download('[00:99.44]A'),
        _download('untimed'),
      ]) {
        expect(await kugou.fetch(_Http([reply, reply]), kugouItem), isNull);
      }
      await expectLater(
        kugou.fetch(
          _Http([
            {...data, 'content': '!!!'},
            {...data, 'content': '!!!'},
          ]),
          kugouItem,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'invalid queries, cross-provider candidates and IDs never go online',
    () async {
      final http = _Http();
      for (final provider in [soda, kugou]) {
        expect(
          await provider.search(http, const LyricQuery(title: ' ')),
          isEmpty,
        );
        expect(
          await provider.search(http, LyricQuery(title: 'a' * 1025)),
          isEmpty,
        );
        final invalid = LyricCandidate(
          source: provider.source,
          title: 'A',
          id: '../bad',
          extra: kugouItem.extra,
        );
        expect(await provider.fetch(http, invalid), isNull);
      }
      expect(await soda.fetch(http, kugouItem), isNull);
      expect(await kugou.fetch(http, sodaItem), isNull);
      expect(http.urls, isEmpty);
    },
  );

  test(
    'failed catalog lookups are not retried or reported as a clean miss',
    () async {
      for (final provider in [soda, kugou]) {
        final http = _Http([
          {'status': 429, 'errno': 1},
        ]);
        await expectLater(provider.search(http, query), throwsFormatException);
        expect(http.urls, hasLength(1));
      }
    },
  );
}
