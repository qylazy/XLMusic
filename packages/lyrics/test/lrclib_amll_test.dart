import 'dart:convert';

import 'package:test/test.dart';
import 'package:xl_lyrics/src/api.dart';
import 'package:xl_lyrics/src/match.dart';
import 'package:xl_lyrics/src/providers/amll.dart';
import 'package:xl_lyrics/src/providers/lrclib.dart';
import 'package:xl_lyrics/src/timeline.dart';

final class _Http implements LyricHttp {
  _Http(this.responses);
  final List<Object> responses;
  final urls = <Uri>[];

  @override
  Future<String> request(
    Uri url, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    expect(url.scheme, 'https');
    expect(url.userInfo, isEmpty);
    expect(body, isNull);
    expect(headers.keys, unorderedEquals(['User-Agent', 'Accept']));
    urls.add(url);
    final response = responses.removeAt(0);
    return response is String ? response : jsonEncode(response);
  }
}

Map _amll(Map data) => {'status': 200, 'data': data};

void main() {
  const lrclib = LrclibProvider();
  const amll = AmllProvider();
  const query = LyricQuery(title: ' 例 & #1 ', artist: '合唱+组', album: '第二辑');
  const record = {
    'id': 47,
    'trackName': '例 & #1',
    'artistName': '合唱+组',
    'albumName': '第二辑',
    'duration': 95.125,
    'instrumental': false,
    'plainLyrics': 'sample',
    'syncedLyrics': '[00:00.35]sample',
  };
  const amllId = 4296326195703242;
  const amllTrack = LyricCandidate(
    source: LyricSource.amll,
    id: '$amllId',
    title: '例',
  );

  test(
    'AMLL resolves a linked cloud recording even without a second source',
    () async {
      const playing = LyricQuery(
        title: '例',
        artist: '合唱组',
        durationMs: 95000,
        recording: (source: LyricSource.netease, id: '3150'),
      );
      final item = {
        'id': amllId,
        'musicNames': ['例'],
        'artistNames': ['合唱组'],
        'ncmMusicIds': ['3150'],
        'lyrics':
            '<tt><body><div>'
            '<p begin="1s" end="3s"><span begin="1s" end="2s">首</span>'
            '<span begin="2s" end="3s">句</span></p>'
            '<p begin="4s" end="6s">第二句</p></div></body></tt>',
      };
      final http = _Http([_amll(item)]);
      final row = (await amll.search(http, playing)).single;
      expect(http.urls.single.path, '/v1/lyrics/get');
      expect(http.urls.single.queryParameters, {'ncmMusicId': '3150'});
      final match = rankLyrics(playing, [row]).single;
      expect(match.eligible, isTrue);
      expect(match.candidate.durationMs, 95000);
      expect(
        LyricTimeline.parse((await amll.fetch(http, row))!).wordSynced,
        isTrue,
      );
      expect(http.urls, hasLength(1));

      final mismatch = _Http([
        _amll({
          ...item,
          'ncmMusicIds': ['777'],
        }),
        _amll({'items': []}),
      ]);
      expect(await amll.search(mismatch, playing), isEmpty);
      expect(mismatch.urls.last.path, '/v1/lyrics/search');
    },
  );

  Future<LyricPayload> ttml(String lines) async {
    final xml = '<tt xmlns:ttm="urn:test"><body><div>$lines</div></body></tt>';
    final http = _Http([
      _amll({'id': amllId, 'lyrics': xml}),
    ]);
    return (await amll.fetch(http, amllTrack))!;
  }

  test(
    'LRCLIB uses the stable search payload and validates timed lines',
    () async {
      final http = _Http([
        [
          null,
          {...record, 'id': 0},
          {...record, 'id': '77'},
          {...record, 'trackName': ' '},
          record,
          record,
          {...record, 'id': 48, 'syncedLyrics': '[00:79.30]wrong'},
          {...record, 'id': 49, 'instrumental': true},
          {
            ...record,
            'id': 50,
            'syncedLyrics': '[00:00.01]',
            'plainLyrics': null,
          },
        ],
      ]);
      final rows = await lrclib.search(http, query);
      expect(rows.map((r) => r.id), ['47', '48', '49']);
      expect(rows.first.durationMs, 95125);
      expect(rows.first.album, query.album);
      expect((await lrclib.fetch(http, rows.first))!.text, '[00:00.35]sample');
      expect((await lrclib.fetch(http, rows[1]))!.text, 'sample');
      expect((await lrclib.fetch(http, rows[2]))!.instrumental, isTrue);
      final url = http.urls.single;
      expect(lrclib.hosts, {'lrclib.net'});
      expect(url.host, lrclib.hosts.single);
      expect(url.path, '/api/search');
      expect(url.queryParameters, {
        'track_name': query.title.trim(),
        'artist_name': query.artist,
      });
    },
  );

  test('LRCLIB by-ID retrieval rejects mismatched and mistyped IDs', () async {
    final http = _Http([
      {...record, 'id': 48},
      {...record, 'id': 47.0},
      record,
    ]);
    const candidate = LyricCandidate(
      source: LyricSource.lrclib,
      id: '47',
      title: '例',
    );
    expect(await lrclib.fetch(http, candidate), isNull);
    expect(await lrclib.fetch(http, candidate), isNull);
    expect((await lrclib.fetch(http, candidate))!.text, record['syncedLyrics']);
    expect(http.urls.last.toString(), 'https://lrclib.net/api/get/47');
  });

  test(
    'manual phrases use the documented freeform search parameters',
    () async {
      const phrase = LyricQuery(title: 'Example artist', freeform: true);
      final lrcHttp = _Http([<Object>[]]);
      final amllHttp = _Http([
        _amll({'items': []}),
      ]);
      expect(await lrclib.search(lrcHttp, phrase), isEmpty);
      expect(await amll.search(amllHttp, phrase), isEmpty);
      expect(lrcHttp.urls.single.queryParameters, {'q': phrase.keyword});
      expect(amllHttp.urls.single.queryParameters, {
        'q': phrase.keyword,
        'pageSize': '20',
      });
    },
  );

  test(
    'AMLL DB retains matching aliases and aligns both translation layouts',
    () async {
      const item = {
        'id': amllId,
        'musicNames': ['变体', '例 & #1'],
        'artistNames': ['Lead', '合唱+组'],
        'ncmMusicIds': ['42', '42', null],
        'qqMusicIds': ['Q123'],
        'albumNames': ['第一辑', '第二辑'],
        'duration': 42.8,
      };
      const xml = '''
    <tt xmlns="urn:test" xmlns:ttm="urn:ttm" xmlns:itunes="urn:itunes">
      <head><metadata>
        <translation xml:lang="zh-Hans-CN"><text for="K1">备用</text><text for="K2">乙</text></translation>
        <translation xml:lang="en"><text for="K1">Alternative</text></translation>
        <transliteration xml:lang="ja-Latn"><text for="K2">Reading</text></transliteration>
      </metadata></head>
      <body><div>
        <p begin="1:02.105" itunes:key="K1">
          <span>A</span> &amp; <span>B</span>
          <span ttm:role="x-translation" xml:lang="zh-Hans-CN"><span>甲</span></span>
          <span ttm:role="x-roman">Inline reading</span>
          <span ttm:role="x-bg"><span>ignored</span></span>
        </p>
        <p itunes:key="K2"><span begin="63500ms">C</span></p>
        <p begin="64.5s"><![CDATA[D]]></p>
        <p begin="00:01:05.25">E</p>
        <p begin="00:61.25">ignored</p><p>ignored</p>
      </div></body>
    </tt>
    ''';
      final http = _Http([
        _amll({
          'items': [
            item,
            item,
            {...item, 'id': '08'},
            {...item, 'id': -2},
          ],
        }),
        _amll({'id': amllId, 'format': 'ttml', 'lyrics': xml}),
      ]);
      final candidate = (await amll.search(http, query)).single;
      expect(candidate.id, amllTrack.id);
      expect(candidate.title, query.title.trim());
      expect(candidate.artist, query.artist);
      expect(candidate.album, query.album);
      expect(candidate.durationMs, 0);
      expect(candidate.recordingIds[LyricSource.netease], {'42'});
      expect(candidate.recordingIds[LyricSource.qq], {'Q123'});
      final payload = await amll.fetch(http, candidate);
      expect(
        payload!.text,
        '[01:02.105]A & B\n[01:03.500]C\n[01:04.500]D\n[01:05.250]E',
      );
      expect(payload.translation, '[01:02.105]甲\n[01:03.500]乙');
      final timeline = LyricTimeline.parse(payload);
      expect(timeline.lines[0].translations, {
        'zh-hans-cn': '甲',
        'en': 'Alternative',
      });
      expect(timeline.lines[0].romanization, 'Inline reading');
      expect(timeline.lines[1].romanization, 'Reading');
      expect(payload.wordTimings, isEmpty);
      expect(amll.hosts, {'api.amll.dev'});
      expect(http.urls.map((u) => u.host).toSet(), amll.hosts);
      expect(http.urls.first.path, '/v1/lyrics/search');
      expect(http.urls.first.queryParameters, {
        'musicName': query.title.trim(),
        'artistName': query.artist,
        'pageSize': '20',
      });
      expect(http.urls.last.path, '/v1/lyrics/get');
      expect(http.urls.last.queryParameters, {'id': amllTrack.id});
    },
  );

  test(
    'AMLL keeps absolute word times, syllables, spaces and punctuation',
    () async {
      final lyrics = await ttml('''
      <p begin="1:02.105" end="1:05.125"><span begin="1:02.105" end="62.45s">Star</span><span begin="62450ms" end="63.2s">light</span>,    <span begin="63.70" end="65.125">softly</span>!
        <span ttm:role="x-translation">星光轻柔</span>
      </p>
      <p><span begin="66.3s" end="67s">晴</span><span begin="67s" end="67.8s">空</span></p>
    ''');
      expect(lyrics.text, '[01:02.105]Starlight, softly!\n[01:06.300]晴空');
      expect(lyrics.translation, '[01:02.105]星光轻柔');
      final first = lyrics.wordTimings[62105]!;
      expect(first.map((w) => (w.text, w.startMs, w.endMs)), [
        ('Star', 62105, 62450),
        ('light, ', 62450, 63200),
        ('softly!', 63700, 65125),
      ]);
      expect(lyrics.wordTimings[66300]!.map((w) => w.text), ['晴', '空']);
      final timeline = LyricTimeline.parse(lyrics, durationMs: 70000);
      expect(timeline.wordSynced, isTrue);
      expect(timeline.lines.first.translation, '星光轻柔');
      expect(timeline.lines.first.words.last.endMs, 65125);
      expect(timeline.lines.last.words.map((w) => w.text).join(), '晴空');
    },
  );

  test('AMLL keeps nested sung text and skips ruby, backing vocals and translation timing', () async {
    final lyrics = await ttml('''
      <p begin="3.2s">
        <span begin="3.2s" end="3.95s"><span>海</span><span ruby="text">hǎi</span>浪</span><br/>
        <span><span begin="4s" end="4.5s"><![CDATA[回]]>声</span></span>
        <span ttm:role="x-bg"><span begin="4s" end="4.8s">背景</span></span>
        <span ttm:role="x-roman" begin="3s" end="5s">roman</span>
        <span ttm:role="x-translation"><span begin="3s" end="5s">echo</span></span>
      </p>
      <p ttm:role="x-bg" begin="3.2s">背景</p>
    ''');
    expect(lyrics.text, '[00:03.200]海浪 回声');
    expect(lyrics.translation, '[00:03.200]echo');
    final words = lyrics.wordTimings[3200]!;
    expect(words.map((w) => w.text), ['海浪 ', '回声']);
    expect(words.map((w) => w.startMs), [3200, 4000]);
    expect(words.map((w) => w.endMs), [3950, 4500]);
  });

  test('AMLL does not fabricate timings on incomplete, overlapping or ambiguous lines', () async {
    final lyrics = await ttml('''
      <p begin="0s">A B</p>
      <p begin="1s"><span begin="1s" end="2s">A B</span></p>
      <p begin="2s"><span begin="2s" end="2.2s">A</span> B <span begin="2.6s" end="3s">C</span></p>
      <p begin="3s"><span begin="3s" end="3.8s">A</span> <span begin="3.6s" end="4s">B</span></p>
      <p begin="4s"><span begin="4s">A</span> <span begin="4.3s" end="5s">B</span></p>
      <p begin="5s" end="6s"><span begin="5s" end="5.5s">A</span> <span begin="5.6s" end="6.2s">B</span></p>
      <p begin="6s"><span begin="6s" end="6.4s">A</span> <span begin="6.5s" end="7s">B</span></p>
      <p begin="6s">C</p>
      <p begin="7s"><span begin="7.5s" end="7.9s">A</span> <span begin="7s" end="7.5s">B</span></p>
      <p begin="8s"><span begin="8s" end="8s">A</span> <span begin="8.5s" end="9s">B</span></p>
    ''');
    expect(lyrics.wordTimings, isEmpty);
    expect(lyrics.text.split('\n'), hasLength(10));
    expect(lyrics.text, contains('[00:02.000]A B C'));
    final timeline = LyricTimeline.parse(lyrics);
    expect(timeline.synced, isTrue);
    expect(timeline.wordSynced, isFalse);
  });

  test(
    'AMLL DB rejects malformed TTML, wrong IDs, DTDs and missing timestamps',
    () async {
      const valid = '<tt><body><p begin="0s">A</p></body></tt>';
      final http = _Http([
        _amll({'id': 9, 'lyrics': valid}),
        _amll({'id': amllId, 'format': 'html', 'lyrics': valid}),
        _amll({'id': amllId, 'lyrics': '<tt><p>'}),
        _amll({'id': amllId, 'lyrics': '<!DOCTYPE tt>$valid'}),
        _amll({'id': amllId, 'lyrics': '<tt><body><p>A</p></body></tt>'}),
      ]);
      for (var i = 0; i < 5; i++) {
        expect(await amll.fetch(http, amllTrack), isNull);
      }
    },
  );

  for (final provider in [lrclib, amll]) {
    test(
      '${provider.source} rejects invalid input before network access',
      () async {
        final http = _Http([]);
        expect(
          await provider.search(http, const LyricQuery(title: ' ')),
          isEmpty,
        );
        for (final id in ['-1', '0', '01', '1?other', '../1', '1.0', '1\n']) {
          final candidate = LyricCandidate(
            source: provider.source,
            id: id,
            title: '例',
          );
          expect(await provider.fetch(http, candidate), isNull);
        }
        const foreign = LyricCandidate(
          source: LyricSource.qq,
          id: '1',
          title: '例',
        );
        expect(await provider.fetch(http, foreign), isNull);
        expect(http.urls, isEmpty);
      },
    );

    test(
      '${provider.source} rejects error envelopes and corrupt JSON',
      () async {
        final http = _Http([
          {
            'status': 429,
            'data': {'items': []},
          },
          '{',
        ]);
        await expectLater(provider.search(http, query), throwsFormatException);
        await expectLater(provider.search(http, query), throwsFormatException);
      },
    );
  }
}
