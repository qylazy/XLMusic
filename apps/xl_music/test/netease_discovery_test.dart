import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _credential = '{"MUSIC_U":"fixture-account","__csrf":"fixture-csrf"}';
const _cookie = 'MUSIC_U=fixture-account; __csrf=fixture-csrf';
const _profile = '/nuser/account/get';
const _playlists = '/user/playlist';
const _tracks = '/v6/playlist/detail';
const _songs = '/v3/song/detail';
const _personal = '/v1/discovery/recommend/resource';
const _public = '/personalized/playlist';

void main() {
  test(
    'playlist search requests type 1000, maps creators and respects pages',
    () async {
      const path = '/cloudsearch/pc';
      final fixture = _Fixture([
        (
          path,
          _reply(200, {
            'result': {
              'playlists': [
                {
                  'id': 101,
                  'name': '晚风',
                  'creator': {'nickname': '小蓝'},
                  'coverImgUrl': 'https://p1.music.126.net/test/123.jpg',
                },
              ],
              'playlistCount': 2,
            },
          }),
        ),
        (_profile, _account()),
        (_tracks, _detail(101, [20])),
        (_songs, _songDetails([20])),
        (
          path,
          _reply(200, {
            'result': {
              'playlists': [
                {'id': '102', 'name': '晚风 2'},
              ],
              'playlistCount': 2,
            },
          }),
        ),
        (
          path,
          _reply(200, {
            'result': {'playlistCount': 0},
          }),
        ),
        (
          path,
          _reply(200, {
            'result': {
              'playlists': [
                {'name': '无效'},
              ],
              'playlistCount': 1,
            },
          }),
        ),
      ]);
      Future<AccountPage> page(int offset) => fixture.provider.searchPlaylists(
        _credential,
        '晚风',
        offset,
        1,
        AccountOperation(),
      );
      final first = await page(0);
      expect(fixture.payloads.single['type'], 1000);
      expect(fixture.payloads.single['s'], '晚风');
      expect(fixture.payloads.single['limit'], 1);
      expect(first.nextOffset, 1);
      final item = first.items.single;
      expect(item.subtitle, '小蓝');
      expect(item.coverUrl?.host, 'p1.music.126.net');
      expect(
        item.sourceUrl.toString(),
        'https://music.163.com/playlist?id=101',
      );
      final songs = await fixture.provider.page(
        _credential,
        item.id,
        0,
        2,
        AccountOperation(),
      );
      expect(fixture.payloads[2]['id'], item.id);
      expect(songs.items.single.id, '20');
      final last = await page(first.nextOffset!);
      expect(fixture.payloads.last['offset'], 1);
      expect(last.nextOffset, isNull);
      expect(last.items.single.id, '102');
      expect((await page(0)).items, isEmpty);
      await expectLater(
        page(0),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
    },
  );

  test(
    'pages tracks from the verified owner’s explicitly marked playlist',
    () async {
      final otherPlaylists = _lists([
        {'id': 6, 'name': '我喜欢的音乐', 'specialType': 0, 'userId': 123},
        {
          'id': 7,
          'specialType': 5,
          'creator': {'userId': 456},
        },
        {
          'id': 8,
          'specialType': 5,
          'userId': 123,
          'creator': {'userId': 456},
        },
        {'id': 9, 'specialType': 5},
      ], more: true);
      final likedPlaylist = _lists([
        {
          'id': 10,
          'name': '重命名后的歌单',
          'specialType': 5,
          'creator': {'userId': '123'},
        },
      ]);
      final tracks = _detail(10, [30, 20, 40]);
      final fixture = _Fixture([
        (_profile, _account()),
        (_playlists, otherPlaylists),
        (_playlists, likedPlaylist),
        (_tracks, tracks),
        (_songs, _songDetails([20, 30])),
        (_profile, _account()),
        (_playlists, otherPlaylists),
        (_playlists, likedPlaylist),
        (_tracks, tracks),
        (_songs, _songDetails([40])),
      ]);
      final QrLikesProvider provider = fixture.provider;

      final first = await provider.likes(_credential, 0, 2, AccountOperation());
      expect(first.items.map((item) => item.id), ['30', '20']);
      expect(first.items.first.subtitle, '歌手');
      expect(
        first.items.first.sourceUrl.toString(),
        'https://music.163.com/song?id=30',
      );
      expect(first.nextOffset, 2);
      final last = await provider.likes(
        _credential,
        first.nextOffset!,
        2,
        AccountOperation(),
      );
      expect(last.items.single.id, '40');
      expect(last.nextOffset, isNull);

      expect(fixture.payloads[1], {
        'uid': '123',
        'offset': 0,
        'limit': 50,
        'includeVideo': true,
        'csrf_token': 'fixture-csrf',
      });
      expect(fixture.payloads[2]['offset'], 4);
      expect(fixture.payloads[3]['id'], '10');
      expect(jsonDecode(fixture.payloads[4]['c'] as String), [
        {'id': 30},
        {'id': 20},
      ]);
      expect(jsonDecode(fixture.payloads[9]['c'] as String), [
        {'id': 40},
      ]);
      expect(
        fixture.requests.map((request) => request.headers['Cookie']),
        everyElement(_cookie),
      );
    },
  );

  test(
    'distinguishes unavailable liked playlist from an empty owned playlist',
    () async {
      final fixture = _Fixture([
        (_profile, _account()),
        (
          _playlists,
          _lists([
            {'id': 6, 'name': '我喜欢的音乐', 'specialType': 0, 'userId': 123},
            {'id': 7, 'specialType': 5, 'userId': 456},
          ]),
        ),
        (_profile, _account()),
        (
          _playlists,
          _lists([
            {'id': 8, 'specialType': 5, 'userId': '123'},
          ]),
        ),
        (_tracks, _detail(8, [])),
      ]);
      await expectLater(
        fixture.provider.likes(_credential, 0, 20, AccountOperation()),
        throwsA(_error(AccountErrorCode.notFound)),
      );
      final page = await fixture.provider.likes(
        _credential,
        0,
        20,
        AccountOperation(),
      );
      expect(page.items, isEmpty);
      expect(page.nextOffset, isNull);
    },
  );

  test('reads trusted cover URLs for account playlists', () async {
    final fixture = _Fixture([
      (_profile, _account()),
      (
        _playlists,
        _lists([
          {
            'id': 1,
            'name': '自建歌单',
            'coverImgUrl': 'https://p1.music.126.net/fixture/1.jpg',
          },
          {
            'id': 2,
            'name': '收藏歌单',
            'picUrl': 'https://example.invalid/2.jpg',
            'coverImgUrl': 'https://p1.music.126.net/fixture/2.jpg',
          },
          {'id': 3, 'name': '无可信封面', 'picUrl': 'https://example.invalid/3.jpg'},
        ]),
      ),
    ]);
    final page = await fixture.provider.page(
      _credential,
      null,
      0,
      20,
      AccountOperation(),
    );
    expect(page.items.map((item) => item.coverUrl), [
      Uri.https('p1.music.126.net', '/fixture/1.jpg'),
      Uri.https('p1.music.126.net', '/fixture/2.jpg'),
      null,
    ]);
  });

  test(
    'keeps recommendation order across pages and opens a recommended playlist',
    () async {
      final fixture = _Fixture([
        (_profile, _account()),
        (_personal, _feed('recommend', [9, 3, 9, 6, 4, 6])),
        (_profile, _account()),
        (_profile, _account()),
        (_tracks, _detail(6, [20])),
        (_songs, _songDetails([20])),
      ]);
      final QrRecommendationsProvider provider = fixture.provider;
      final first = await provider.recommendations(
        _credential,
        0,
        2,
        AccountOperation(),
      );
      expect(first.personalized, isTrue);
      expect(first.items.map((item) => item.id), ['9', '3']);
      expect(first.nextOffset, 2);
      final second = await provider.recommendations(
        _credential,
        first.nextOffset!,
        3,
        AccountOperation(),
      );
      expect(second.personalized, isTrue);
      expect(second.items.map((item) => item.id), ['6', '4']);
      expect(second.nextOffset, isNull);
      final item = second.items.first;
      expect(item.sourceUrl.toString(), 'https://music.163.com/playlist?id=6');
      expect(item.coverUrl, Uri.https('p1.music.126.net', '/fixture/6.jpg'));
      final tracks = await fixture.provider.page(
        _credential,
        item.id,
        0,
        20,
        AccountOperation(),
      );
      expect(fixture.payloads[4]['id'], item.id);
      expect(tracks.items.single.id, '20');
      expect(fixture.requests[1].headers['Cookie'], _cookie);
    },
  );

  for (final (reason, response) in [
    ('an empty feed', _feed('recommend', [])),
    ('unavailable content', _reply(404)),
  ]) {
    test('uses anonymous public picks after $reason', () async {
      final fixture = _Fixture([
        (_profile, _account()),
        (_personal, response),
        (_public, _feed('result', [91, 92, 91])),
        (_profile, _account()),
      ]);
      final first = await fixture.provider.recommendations(
        _credential,
        0,
        1,
        AccountOperation(),
      );
      expect(first.personalized, isFalse);
      expect(first.items.single.id, '91');
      expect(
        first.items.single.coverUrl,
        Uri.https('p1.music.126.net', '/fixture/91.jpg'),
      );
      expect(first.nextOffset, 1);
      final last = await fixture.provider.recommendations(
        _credential,
        first.nextOffset!,
        1,
        AccountOperation(),
      );
      expect(last.personalized, isFalse);
      expect(last.items.single.id, '92');
      expect(last.nextOffset, isNull);

      final request = fixture.requests[2];
      expect(request.headers, isNot(contains('Cookie')));
      expect(request.uri.query, isEmpty);
      expect(fixture.payloads[2], {
        'limit': 30,
        'total': true,
        'n': 1000,
        'csrf_token': '',
      });
    });
  }

  for (final (response, error) in [
    (_reply(401), AccountErrorCode.unauthorized),
    (_reply(-462), AccountErrorCode.forbidden),
    (_reply(8821), AccountErrorCode.forbidden),
    (_reply(429), AccountErrorCode.rateLimited),
    (_reply(503), AccountErrorCode.network),
    (_reply(200), AccountErrorCode.invalidResponse),
    (
      const QrResponse(
        302,
        [],
        headers: {
          'location': ['https://example.invalid/'],
        },
      ),
      AccountErrorCode.forbidden,
    ),
  ]) {
    test(
      'propagates recommendation error ${error.name} without another request',
      () async {
        final fixture = _Fixture([
          (_profile, _account()),
          (_personal, response),
        ]);
        await expectLater(
          fixture.provider.recommendations(
            _credential,
            0,
            1,
            AccountOperation(),
          ),
          throwsA(_error(error)),
        );
      },
    );
  }

  test('verifies continuation pages and discards the feed on session change or cache clear', () async {
    final fixture = _Fixture([
      (_profile, _account()),
      (_personal, _feed('recommend', [9, 3])),
      (_profile, _reply(401)),
      (_profile, _account()),
      (_personal, _feed('recommend', [4, 6])),
      (_profile, _account()),
      (_personal, _feed('recommend', [7, 8])),
    ]);
    final provider = fixture.provider;
    final first = await provider.recommendations(
      _credential,
      0,
      1,
      AccountOperation(),
    );
    await expectLater(
      provider.recommendations(
        _credential,
        first.nextOffset!,
        1,
        AccountOperation(),
      ),
      throwsA(_error(AccountErrorCode.unauthorized)),
    );
    const newCredential = '{"MUSIC_U":"different-fixture-account"}';
    final other = await provider.recommendations(
      newCredential,
      1,
      1,
      AccountOperation(),
    );
    expect(other.items.single.id, '6');
    (provider as QrLibraryCache).clearLibraryCache();
    final afterClear = await provider.recommendations(
      newCredential,
      1,
      1,
      AccountOperation(),
    );
    expect(afterClear.items.single.id, '8');
  });

  test(
    'validates arguments and login before reading liked or recommended content',
    () async {
      final fixture = _Fixture([
        (_profile, _reply(401)),
        (_profile, _reply(8821)),
      ]);
      final provider = fixture.provider;
      for (final fetch in [provider.likes, provider.recommendations]) {
        await expectLater(
          fetch(_credential, -1, 20, AccountOperation()),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
        await expectLater(
          fetch(_credential, 0, 51, AccountOperation()),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
        await expectLater(
          fetch('invalid credential', 0, 20, AccountOperation()),
          throwsA(_error(AccountErrorCode.unauthorized)),
        );
      }
      await expectLater(
        provider.likes(_credential, 0, 20, AccountOperation()),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      await expectLater(
        provider.recommendations(_credential, 0, 20, AccountOperation()),
        throwsA(_error(AccountErrorCode.forbidden)),
      );
    },
  );
}

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

QrResponse _reply(int code, [Map<String, Object?> fields = const {}]) =>
    QrResponse(200, utf8.encode(jsonEncode({'code': code, ...fields})));

QrResponse _account() => _reply(200, {
  'account': {'id': 123},
  'profile': {'userId': '123', 'nickname': '测试账号'},
});

QrResponse _lists(List<Object?> playlists, {bool more = false}) =>
    _reply(200, {'playlist': playlists, 'more': more});

QrResponse _detail(int id, List<int> tracks) => _reply(200, {
  'playlist': {
    'id': id,
    'trackCount': tracks.length,
    'trackIds': [
      for (final track in tracks) {'id': track},
    ],
  },
});

QrResponse _songDetails(List<int> ids) => _reply(200, {
  'songs': [
    for (final id in ids)
      {
        'id': id,
        'name': '歌曲 $id',
        'ar': [
          {'name': '歌手'},
        ],
      },
  ],
});

QrResponse _feed(String field, List<int> ids) => _reply(200, {
  field: [
    for (final id in ids)
      {
        'id': id,
        'name': '歌单 $id',
        'picUrl': 'https://p1.music.126.net/fixture/$id.jpg',
      },
  ],
});

final class _Fixture {
  _Fixture(this.replies) {
    addTearDown(() => expect(requests, hasLength(replies.length)));
  }

  final List<(String, QrResponse)> replies;
  final requests = <QrRequest>[];
  final payloads = <Map<String, Object?>>[];
  final _random = Random(19);
  late final provider = NeteaseQrProvider.forTesting(_send, Random(19));

  Future<QrResponse> _send(QrRequest request, AccountOperation op) async {
    expect(requests.length, lessThan(replies.length));
    final (path, response) = replies[requests.length];
    expect(request.uri, Uri.https('music.163.com', '/weapi$path'));
    expect(request.method, 'POST');
    requests.add(request);
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final key = List.generate(
      16,
      (_) => alphabet.codeUnitAt(_random.nextInt(alphabet.length)),
    );
    final params = Uri.splitQueryString(utf8.decode(request.body!))['params']!;
    payloads.add(
      jsonDecode(
        _decrypt(_decrypt(params, key), ascii.encode('0CoJUm6Qyw8W8jud')),
      ) as Map<String, Object?>,
    );
    return response;
  }
}

String _decrypt(String encoded, List<int> key) {
  final cipher = PaddedBlockCipher('AES/CBC/PKCS7')
    ..init(
      false,
      PaddedBlockCipherParameters(
        ParametersWithIV(
          KeyParameter(Uint8List.fromList(key)),
          ascii.encode('0102030405060708'),
        ),
        null,
      ),
    );
  return utf8.decode(cipher.process(base64Decode(encoded)));
}
