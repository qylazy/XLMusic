import 'dart:convert';

import 'package:test/test.dart';
import 'package:xl_lyrics/src/api.dart';
import 'package:xl_lyrics/src/providers/netease.dart';
import 'package:xl_lyrics/src/providers/qq.dart';
import 'package:xl_lyrics/src/timeline.dart';

const _net = NeteaseProvider();
const _qq = QqProvider();
const _query = LyricQuery(
  title: ' 歌曲 & #1 ',
  artist: ' A+B ',
  album: 'private',
  durationMs: 240000,
);
const _netSong = LyricCandidate(
  source: LyricSource.netease,
  id: '448144319',
  title: 'Test',
);
const _qqSong = LyricCandidate(
  source: LyricSource.qq,
  id: '000RjRYH3ottY3',
  title: 'Test',
);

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
    expect(url.hasPort, isFalse);
    expect(url.userInfo, isEmpty);
    final qq = url.host == 'c.y.qq.com' || url.host == 'u.y.qq.com';
    if (url.host == 'u.y.qq.com') {
      expect(body, isNotNull);
    } else {
      expect(body, isNull);
    }
    expect(
      headers.keys.toSet().difference({
        'User-Agent',
        'Referer',
        'Accept',
        if (url.host == 'u.y.qq.com') 'Content-Type',
      }),
      isEmpty,
    );
    expect(
      headers['Referer'],
      qq ? 'https://y.qq.com/' : 'https://music.163.com/',
    );
    expect(url.queryParameters.values, isNot(contains(_query.album)));
    calls.add(url);
    bodies.add(body);
    final data = responses.removeAt(0);
    return data is String ? data : jsonEncode(data);
  }
}

void main() {
  test(
    'NetEase requests YRC, LRC and translation together and falls back to LRC',
    () async {
      final http = _Http([
        {
          'code': 200,
          'result': {
            'songs': [
              {
                'id': 448144319,
                'name': 'Title',
                'ar': [
                  {'name': 'A'},
                  null,
                  {'name': 'B'},
                ],
                'al': {'name': 'Album'},
                'dt': 204199,
              },
              {'id': '448144319', 'name': 'Duplicate'},
              {'id': -2, 'name': 'Invalid'},
              {'id': '12&x=1', 'name': 'Invalid'},
              {
                'id': '23456',
                'name': 'Other',
                'artists': [
                  {'name': 'C'},
                ],
                'album': {'name': 'Old Album'},
                'duration': 91234,
              },
            ],
          },
        },
        {
          'code': 200,
          'lrc': {'lyric': '[00:01.02]A\n[00:02.03]B'},
          'tlyric': {'lyric': '[00:01.02]甲'},
        },
      ]);
      expect(_net.hosts, {'music.163.com'});
      final matches = await _net.search(http, _query);
      expect(matches.map((song) => song.id), ['448144319', '23456']);
      expect(matches.map((song) => song.album), ['Album', 'Old Album']);
      expect(matches.map((song) => song.artist), ['A / B', 'C']);
      expect(matches.map((song) => song.durationMs), [204199, 91234]);
      expect(http.calls.single.path, '/api/cloudsearch/pc');
      expect(http.calls.single.queryParameters['s'], '歌曲 & #1 A+B');
      final payload = await _net.fetch(http, matches.first);
      expect(payload?.text, '[00:01.02]A\n[00:02.03]B');
      expect(payload?.translation, '[00:01.02]甲');
      expect(payload?.wordTimings, isEmpty);
      expect(http.calls, hasLength(2));
      expect(http.calls.every((u) => _net.hosts.contains(u.host)), isTrue);
      expect(http.calls.last.path, '/api/song/lyric/v1');
      expect(http.calls.last.queryParameters, {
        'id': '448144319',
        'lv': '-1',
        'tv': '-1',
        'yv': '-1',
        'rv': '-1',
      });
    },
  );

  test(
    'YRC uses the absolute word clock and preserves spaces and punctuation',
    () async {
      final http = _Http([
        {
          'code': 200,
          'lrc': {'lyric': '[00:01.50]Find me!\n[00:04.28]海 风\n[00:06.30]尾声'},
          'tlyric': {
            'lyric': '[00:01.50]旧译\n[00:04.28]Sea breeze\n[00:06.30]Coda',
          },
          'yrc': {
            'lyric':
                '{"t":0,"c":[{"tx":"Metadata"}]}\n'
                '[1000,1150](1000,400,0)Find (1500,650,0)me(2150,0,0)!\n'
                '[4000,1000](4000,250,0)海(4250,50,0) (4300,700,0)风',
          },
          'ytlrc': {'lyric': '[00:01.00]新译'},
          'romalrc': {'lyric': '[00:04.28]hai feng'},
        },
      ]);
      final payload = (await _net.fetch(http, _netSong))!;
      expect(http.calls, hasLength(1));
      expect(payload.wordTimings.keys, [1000, 4000]);
      final timeline = LyricTimeline.parse(payload);
      expect(timeline.wordSynced, isTrue);
      expect(timeline.lines.map((line) => line.timeMs), [1000, 4000, 6300]);
      expect(timeline.lines[1].romanization, 'hai feng');
      expect(timeline.lines.map((line) => line.translation), [
        '新译',
        'Sea breeze',
        'Coda',
      ]);
      expect(timeline.lines.map((line) => line.text), [
        'Find me!',
        '海 风',
        '尾声',
      ]);
      expect(
        timeline.lines.first.words.map((w) => (w.text, w.startMs, w.endMs)),
        [('Find ', 1000, 1400), ('me!', 1500, 2150)],
      );
      expect(timeline.lines[1].words.map((w) => w.text).join(), '海 风');
      expect(timeline.lines.last.words, isEmpty);
    },
  );

  test(
    'partial YRC keeps both voices of a line-only duet and its translation',
    () async {
      final http = _Http([
        {
          'code': 200,
          'lrc': {'lyric': '[00:01.00]星辰\n[00:03]山\n[00:03]海'},
          'tlyric': {'lyric': '[00:01.00]Stars\n[00:03]Mountain\n[00:03]Sea'},
          'yrc': {'lyric': '[1600,800](1600,300,0)星(1900,500,0)辰'},
        },
      ]);
      final lines = LyricTimeline.parse((await _net.fetch(http, _netSong))!)
          .lines;
      expect(lines.first.timeMs, 1600);
      expect(lines.first.translation, 'Stars');
      expect(lines.last.text, '山\n海');
      expect(lines.last.translation, 'Mountain\nSea');
    },
  );

  test('corrupt or misaligned YRC never overwrites an intact LRC', () async {
    const lineText = '[00:01.00]蓝天\n[00:04.00]白云';
    const song = LyricCandidate(
      source: LyricSource.netease,
      id: '123',
      title: 'Test',
      durationMs: 6000,
    );
    for (final raw in [
      '[1000,1000](1000,500,0)蓝(1300,700,0)天', // overlap
      '[1000,1000](0,500,0)蓝(500,500,0)天', // relative clock
      '[1000,1000](1000,500,0)蓝(1500,0,0)天', // untimed text
      '[1000,1000](1000,500,0)蓝(1500,600,0)天', // past line end
      '[1000,1000](1000,500,0)蓝(1500,x,0)天', // invalid tag
      '[1000,1000](1000,500,0)蓝(1500,500,0)海', // wrong text
      '[4000,1000](4000,500,0)蓝(4500,500,0)天', // wrong time
      '[4000,8000](4000,500,0)白(4500,7500,0)云', // past song end
      '[1000,1000](1000,1000,0)蓝天', // line only
      '[1000,1000](1000,500,0)蓝(1500,500,0)天\n'
          '[1000,1000](1000,500,0)蓝(1500,500,0)海', // duplicate timestamp
      'bad',
      'x' * (512 * 1024 + 1),
    ]) {
      final http = _Http([
        {
          'code': 200,
          'lrc': {'lyric': lineText},
          'tlyric': {'lyric': '[00:04.00]Clouds'},
          'yrc': {'lyric': raw},
        },
      ]);
      final payload = (await _net.fetch(http, song))!;
      expect(payload.text, lineText);
      expect(payload.wordTimings, isEmpty);
      expect(payload.translation, '[00:04.00]Clouds');
    }
  });

  test(
    'YRC without LRC is usable, but uncollected tracks stay unavailable',
    () async {
      final data = {
        'code': 200,
        'yrc': {
          'lyric':
              '[1020,900](1020,400,0)山(1420,500,0)川\n'
              '[3130,700](3130,200,0)河(3330,500,0)流',
        },
        'ytlrc': {'lyric': '[00:03.130]Rivers'},
      };
      final http = _Http([
        data,
        {...data, 'uncollected': true},
      ]);
      final payload = (await _net.fetch(http, _netSong))!;
      expect(payload.text, '[00:01.020]山川\n[00:03.130]河流');
      final timeline = LyricTimeline.parse(payload);
      expect(timeline.wordSynced, isTrue);
      expect(timeline.lines.last.translation, 'Rivers');
      expect(await _net.fetch(http, _netSong), isNull);
    },
  );

  test(
    'QQ falls back from desktop search to legacy search and line LRC',
    () async {
      final http = _Http([
        {'code': 401},
        {
          'code': 0,
          'data': {
            'song': {
              'list': [
                {
                  'songmid': _qqSong.id,
                  'songname': 'Test &#40;Live&#41;',
                  'albumname': 'A&amp;B',
                  'singer': [
                    {'name': 'A'},
                    {'name': 'B'},
                  ],
                  'interval': 204,
                },
                {'songmid': _qqSong.id, 'songname': 'Duplicate'},
                {'songmid': 'bad!mid', 'songname': 'Invalid'},
                {'songid': 123, 'songname': 'Numeric ID only'},
              ],
            },
          },
        },
        {
          'code': 0,
          'retcode': 0,
          'subcode': 0,
          'lyric': '[00:01.02]A&amp;B &#x27;1&#39;',
          'trans': base64Encode(utf8.encode('[00:01.02]甲')),
        },
      ]);
      expect(_qq.hosts, {'c.y.qq.com', 'u.y.qq.com'});
      final chosen = (await _qq.search(http, _query)).single;
      expect(chosen.id, _qqSong.id);
      expect(chosen.artist, 'A / B');
      expect(chosen.album, 'A&B');
      expect(chosen.title, 'Test (Live)');
      expect(chosen.durationMs, 204000);
      expect(chosen.extra['songid'], isNull);
      expect(http.calls, hasLength(2));
      expect(http.calls.first.host, 'u.y.qq.com');
      expect(http.calls.first.path, '/cgi-bin/musicu.fcg');
      final request = jsonDecode(http.bodies.first!) as Map<String, dynamic>;
      expect(request['comm'], {'ct': 19, 'cv': 2111});
      expect(request['req_1']['module'], 'music.search.SearchCgiService');
      expect(request['req_1']['method'], 'DoSearchForQQMusicDesktop');
      expect(request['req_1']['param'], {
        'num_per_page': 30,
        'page_num': 1,
        'query': '歌曲 & #1 A+B',
        'search_type': 0,
      });
      expect(http.calls.last.host, 'c.y.qq.com');
      expect(http.calls.last.path, '/soso/fcgi-bin/client_search_cp');
      expect(http.calls.last.queryParameters['w'], '歌曲 & #1 A+B');
      final payload = await _qq.fetch(http, chosen);
      expect(payload?.text, "[00:01.02]A&B '1'");
      expect(payload?.translation, '[00:01.02]甲');
      expect(http.calls, hasLength(3));
      expect(http.calls.every((u) => _qq.hosts.contains(u.host)), isTrue);
      expect(http.calls.last.path, '/lyric/fcgi-bin/fcg_query_lyric_new.fcg');
      expect(http.calls.last.queryParameters, {
        'songmid': _qqSong.id,
        'nobase64': '1',
        'format': 'json',
      });
    },
  );

  test('blank or excessive queries, foreign candidates and malformed IDs never reach the network', () async {
    final http = _Http([]);
    for (final provider in <LyricProvider>[_net, _qq]) {
      expect(
        await provider.search(http, const LyricQuery(title: ' ', artist: 'A')),
        isEmpty,
      );
      expect(
        await provider.search(http, LyricQuery(title: '人' * 350)),
        isEmpty,
      );
      expect(
        await provider.fetch(http, provider == _net ? _qqSong : _netSong),
        isNull,
      );
      for (final id in [
        '',
        '0',
        '-1',
        'too/long',
        '123&tv=-1',
        '9' * 20,
        '000RjRYH3ottY!',
      ]) {
        expect(
          await provider.fetch(
            http,
            LyricCandidate(source: provider.source, id: id, title: 'Test'),
          ),
          isNull,
        );
      }
    }
    expect(http.calls, isEmpty);
  });

  test(
    'no matches are distinct from failed requests and invalid JSON',
    () async {
      expect(
        await _net.search(
          _Http([
            {
              'code': 200,
              'result': {'songCount': 0},
            },
          ]),
          _query,
        ),
        isEmpty,
      );
      expect(
        await _qq.search(
          _Http([
            {
              'code': 0,
              'req_1': {
                'code': 0,
                'data': {
                  'body': {
                    'song': {'list': []},
                  },
                },
              },
            },
            {
              'code': 0,
              'data': {
                'song': {'list': []},
              },
            },
          ]),
          _query,
        ),
        isEmpty,
      );
      for (final provider in <LyricProvider>[_net, _qq]) {
        for (final bad in [
          'callback({})',
          '{}',
          {'code': 401},
          {'code': provider == _net ? 200 : 0},
        ]) {
          await expectLater(
            provider.search(
              _Http(provider == _net ? [bad] : [bad, bad]),
              _query,
            ),
            throwsFormatException,
          );
        }
      }
      await expectLater(
        _net.fetch(
          _Http([
            {'code': 403},
          ]),
          _netSong,
        ),
        throwsFormatException,
      );
      await expectLater(
        _qq.fetch(
          _Http([
            {'code': 0, 'retcode': -1},
          ]),
          _qqSong,
        ),
        throwsFormatException,
      );
    },
  );

  test('placeholders are filtered, instrumentals recognized and plain text kept for manual selection', () async {
    for (final provider in <LyricProvider>[_net, _qq]) {
      Future<LyricPayload?> fetch(String text) => provider.fetch(
        _Http([
          provider == _net
              ? {
                  'code': 200,
                  'lrc': {'lyric': text},
                }
              : {'code': 0, 'lyric': text},
        ]),
        provider == _net ? _netSong : _qqSong,
      );
      expect(await fetch('[ar:A]\n[00:00]暂无歌词'), isNull);
      expect(await fetch('[00:01.00] '), isNull);
      expect((await fetch('[00:00.00]纯音乐，请欣赏'))?.instrumental, isTrue);
      expect((await fetch('纯文本测试'))?.text, '纯文本测试');
    }
  });
}
