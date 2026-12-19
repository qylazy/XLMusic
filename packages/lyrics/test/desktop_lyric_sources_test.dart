import 'dart:convert';

import 'package:test/test.dart';
import 'package:xl_lyrics/src/api.dart';
import 'package:xl_lyrics/src/karaoke.dart';
import 'package:xl_lyrics/src/providers/kugou_krc.dart';
import 'package:xl_lyrics/src/providers/qq.dart';
import 'package:xl_lyrics/src/providers/qq_qrc.dart';
import 'package:xl_lyrics/src/timeline.dart';

const _qq = QqProvider();

const _qrcXml =
    '<?xml version="1.0" encoding="utf-8"?><QrcInfos><LyricInfo>'
    '<Lyric_1 LyricType="1" LyricContent="[1000,2000]你(1000,200)好(1200,700) 世界(1900,1100)&#10;'
    '[5000,1000]再(5000,300)见(5300,700)" /></LyricInfo></QrcInfos>';
const _qrcHex =
    '0c8d67dd3e549974b64ed2680459f13881aa15d10db4cc8324b86311d0d741bd6af5d8724f2b7571b2b2bf976be395e454a23ccb367e464b537e1be65e411da3a0f6175e223fb404c2d4a2ed8799711292d0990e79a8df74b87a194d7336b1a0f275f2c66bec2ea5c99f3001dc0bfe2e27dcc8df3dd5518b733c11cbf7342a08e9fc4d982e5e72b2fe1557d194f0d9b7b436dcc81f2211dfab2ade544d5263f36ec3a49c26f9be10254537f3af01d6d6';
const _transHex =
    '0c8d67dd3e549974b64ed2680459f13881aa15d10db4cc8324b86311d0d741bd6af5d8724f2b7571b2b2bf976be395e454a23ccb367e464b537e1be65e411da3a0f6175e223fb404c2d4a2ed8799711292d0990e79a8df7473f8efa4b2ea056868c2d89905e7736c23f881aeb16f9745a8a50112686d3dbf89e472c85fdd28c60be6684540729105d615e15dca93eebc';
const _krcFixture =
    'a3JjMV/MaXejkFIsU8kcoIPZ7ClQwY6J1Dxpev2TsA/TxsxcEQ2RVLfSlm9/tRqAmCyVXy1pUrhlPcjiOSw4jn1hpipr/LuuzM1cg/tZlofL1Yjpc+K9RNViSneUMkMi58XxuU9jhbYOopyCqy2D0xQXVlt6Ytf/bU5RE/vt9SScPGkcONX8IgrjlUVPc5JDnBE4NMbttXoVx84DBn0W6v3y5OS7xFQP1RWiHehpZZ9kNJyYJpffvuzw9IxRNjE=';

class _Http implements LyricHttp {
  _Http(this.responses);
  final List<Object> responses;
  final calls = <Uri>[];
  final bodies = <String?>[];

  @override
  Future<String> request(
    Uri url, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    expect(url.scheme, 'https');
    calls.add(url);
    bodies.add(body);
    final response = responses.removeAt(0);
    return response is String ? response : jsonEncode(response);
  }
}

void main() {
  test('QRC decrypts and preserves absolute word timings', () {
    final decoded = QqQrcDecoder.decode(_qrcHex);
    expect(decoded, isNotNull);
    final lines = QqQrcParser.parse(decoded!);
    expect(lines.map((line) => (line.startMs, line.text)), [
      (1000, '你好 世界'),
      (5000, '再见'),
    ]);
    expect(
      lines.first.words.map((word) => (word.text, word.startMs, word.endMs)),
      [('你', 1000, 1200), ('好', 1200, 1900), (' 世界', 1900, 3000)],
    );
    expect(
      QqQrcParser.parse(_qrcXml).map((line) => (line.startMs, line.text)),
      [(1000, '你好 世界'), (5000, '再见')],
    );
    expect(QqQrcDecoder.decode('not hex'), isNull);
    expect(QqQrcDecoder.decode('00'), isNull);
    expect(QqQrcDecoder.decode('00' * 8), isNull);
  });

  test('QRC supports XML entities and zero line duration envelopes', () {
    const source =
        '<QrcInfos><LyricInfo><Lyric_1 LyricType="1" '
        'LyricContent="[1000,0]A(1000,300)B(1300,250)&#10;'
        '[4000,1000]C(4000,500)D(4500,500)" /></LyricInfo></QrcInfos>';
    final lines = QqQrcParser.parse(source);
    expect(lines, hasLength(2));
    expect(lines.first.text, 'AB');
    expect(lines.first.words.last.endMs, 1550);
    expect(lines.last.startMs, 4000);
  });

  test('QRC rejects a document with an invalid line', () {
    for (final source in [
      '[1000,1000]only text',
      '[1000,1000]A',
      '[1000,1000]A(0,300)B(400,300)',
      '[1000,1000]A(1000,300)B(2300,100)',
      '[1000,1000]A(1000,300)trailing',
      '[1000,0]A(1000,0)',
      '<Lyric_1 LyricContent="[1000,1000]A" />',
    ]) {
      expect(QqQrcParser.parse(source), isEmpty, reason: source);
    }
    expect(
      QqQrcParser.textLrc('[1000,1000]A(1000,300)B(1300,300)'),
      '[00:01.000]AB\n',
    );
  });

  test('KRC decodes, folds the offset and aligns language lines', () {
    final decoded = KugouKrcDecoder.decode(_krcFixture);
    expect(decoded, contains('[language:'));
    final lines = KugouKrcParser.parse(decoded!);
    expect(lines.map((line) => (line.startMs, line.text, line.translation)), [
      (1250, 'Hello world', '你好 世界'),
      (3250, 'Bye', '再见'),
    ]);
    expect(
      lines.first.words.map((word) => (word.text, word.startMs, word.endMs)),
      [('Hello ', 1250, 1750), ('world', 1750, 2250)],
    );
    expect(KugouKrcDecoder.decode('not base64'), isNull);
    expect(
      KugouKrcDecoder.decode(base64.encode(utf8.encode('not krc'))),
      isNull,
    );
  });

  test('KRC parser keeps relative words, ignores metadata and notes gaps', () {
    const source =
        '[ti:title]\n[offset:-250]\n[language:eyJjb250ZW50IjpbeyJ0eXBlIjoxLCJseXJpY0NvbnRlbnQiOltbIuS9oOWlvSIsIuS4lueVjCJdXX1dfQ==]\n'
        '[1000,2000]<0,500,0>Hello <500,1000,0>world\n'
        '[3500,500]line only\n'
        '[4500,1000]<100,200,0>  gap <400,300,0>!\n'
        '[6000,1000]line only\n';
    final lines = KugouKrcParser.parse(source);
    expect(lines.map((line) => (line.startMs, line.text, line.translation)), [
      (750, 'Hello world', '你好 世界'),
      (4250, '  gap !', ''),
    ]);
    expect(lines.first.words.last.endMs, 2250);
    expect(lines.last.words.first.startMs, 4350);
    expect(karaokePayload(lines), isNotNull);
    expect(KugouKrcParser.parse('[00:01.00]A'), isEmpty);
  });

  test('QQ search keeps the song ID and QRC adds word lyrics', () async {
    final http = _Http([
      {
        'code': 0,
        'req_1': {
          'code': 0,
          'data': {
            'body': {
              'song': {
                'list': [
                  {
                    'mid': '000RjRYH3ottY3',
                    'id': 123,
                    'title': 'Test',
                    'singer': [
                      {'name': 'A'},
                    ],
                    'album': {'name': 'Album'},
                    'interval': 204,
                  },
                ],
              },
            },
          },
        },
      },
      {
        'code': 0,
        'req_1': {
          'code': 0,
          'data': {'lyric': _qrcHex, 'trans': _transHex},
        },
      },
    ]);
    const query = LyricQuery(title: 'Test', artist: 'A', durationMs: 204000);
    final chosen = (await _qq.search(http, query)).single;
    expect(chosen.extra['songid'], '123');
    expect(chosen.durationMs, 204000);
    final payload = (await _qq.fetch(http, chosen))!;
    expect(payload.text, '[00:01.000]你好 世界\n[00:05.000]再见\n');
    expect(payload.translation, '[00:01.000]你好世界\n[00:05.000]再见\n');
    expect(payload.wordTimings.keys, [1000, 5000]);
    expect(
      LyricTimeline.parse(payload).lines.first.words.map((word) => word.text),
      ['你', '好', ' 世界'],
    );
    expect(http.calls.map((url) => url.path), [
      '/cgi-bin/musicu.fcg',
      '/cgi-bin/musicu.fcg',
    ]);
    final request = jsonDecode(http.bodies.last!) as Map<String, dynamic>;
    expect(request['req_1']['module'], 'music.musichallSong.PlayLyricInfo');
    expect(request['req_1']['method'], 'GetPlayLyricInfo');
    final param = request['req_1']['param'] as Map<String, dynamic>;
    expect(param['songID'], 123);
    expect(param['songName'], base64Encode(utf8.encode('Test')));
    expect(param['singerName'], base64Encode(utf8.encode('A')));
    expect(param['albumName'], base64Encode(utf8.encode('Album')));
    expect(param['interval'], 204);
    expect(param['crypt'], 1);
    expect(param['qrc'], 1);
    expect(param['trans'], 1);
  });

  test(
    'QQ falls back to legacy LRC when QRC is unavailable or invalid',
    () async {
      const candidate = LyricCandidate(
        source: LyricSource.qq,
        id: '000RjRYH3ottY3',
        title: 'Test',
        artist: 'A',
        album: 'Album',
        durationMs: 204000,
        extra: {'songid': '123', 'singers': 'A'},
      );
      for (final qrcReply in [
        {'code': 0},
        {
          'code': 0,
          'req_1': {
            'code': 0,
            'data': {'lyric': '00' * 8},
          },
        },
      ]) {
        final http = _Http([
          qrcReply,
          {'code': 0, 'lyric': '[00:01.00]Line LRC'},
        ]);
        final payload = (await _qq.fetch(http, candidate))!;
        expect(payload.text, '[00:01.00]Line LRC');
        expect(payload.wordTimings, isEmpty);
        expect(http.calls, hasLength(2));
        expect(http.calls.last.path, '/lyric/fcgi-bin/fcg_query_lyric_new.fcg');
      }
    },
  );
}
