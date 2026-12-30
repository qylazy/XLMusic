import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _id = '87654321';
const _key = 'offline-discovery-key';
const _owner = 'offline-encrypted-owner';

String _credential({String owner = _owner, int? expiresAt}) => jsonEncode({
  'v': 1,
  'id': _id,
  'key': _key,
  'type': 2,
  'encryptedUin': owner,
  'expiresAt': expiresAt,
});

void main() {
  test(
    'playlist search keeps playable IDs and cleans highlighted QQ titles',
    () async {
      _Step step(int page, Map<String, Object> row, {int? reported}) =>
          (request) => _rpc(
            request,
            'music.search.SearchCgiService',
            'DoSearchForQQMusicDesktop',
            {
              'query': '晚风',
              'search_type': 3,
              'remoteplace': 'sizer.newclient.playlist',
              'page_num': page,
              'num_per_page': 1,
              'grp': 1,
            },
            {
              'meta': {'curpage': reported ?? page, 'sum': 2},
              'body': {
                if (page == 2)
                  'item_songlist': [row]
                else
                  'songlist': {
                    'list': [row],
                  },
              },
            },
            signedIn: true,
          );
      final fixture = _Fixture([
        step(1, {
          'dissid': 1001,
          'dissname': '<em>晚风</em> &amp; 归途',
          'creator': {'name': '<em>小蓝</em>'},
          'imgurl': 'https://y.gtimg.cn/test.jpg',
        }),
        (request) => _diss(
          request,
          tid: 1001,
          signedIn: true,
          data: {
            'total_song_num': 1,
            'hasmore': 0,
            'songlist': [
              {
                'mid': 'TrackOne',
                'title': '第一首',
                'singer': [
                  {'name': '听众'},
                ],
              },
            ],
          },
        ),
        step(2, {'dissid': '1002', 'dissname': '晚风 2', 'nickname': '青禾'}),
        step(1, {'dissid': 'bad/path', 'dissname': '无效'}),
        step(1, {'dissid': 1002, 'dissname': '重复分页'}, reported: 2),
      ]);
      Future<AccountPage> page(int offset) => fixture.provider.searchPlaylists(
        _credential(),
        '晚风',
        offset,
        1,
        AccountOperation(),
      );
      final first = await page(0);
      expect(first.nextOffset, 1);
      final item = first.items.single;
      expect(item.id, '1001');
      expect(item.name, '晚风 & 归途');
      expect(item.subtitle, '小蓝');
      expect(item.sourceUrl?.path, '/n/ryqq_v2/playlist/1001');
      final songs = await fixture.provider.page(
        _credential(),
        item.id,
        0,
        1,
        AccountOperation(),
      );
      expect(songs.items.single.id, 'TrackOne');
      final last = await page(first.nextOffset!);
      expect(last.items.single.subtitle, '青禾');
      expect(last.nextOffset, isNull);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          page(0),
          throwsA(_error(AccountErrorCode.invalidResponse)),
        );
      }
      fixture.done();
    },
  );

  test(
    'likes request the signed-in reserved directory and page by count',
    () async {
      final fixture = _Fixture([
        (request) => _diss(
          request,
          dir: 201,
          size: 2,
          data: {
            'dirinfo': {'dirid': 201, 'encrypt_uin': _owner, 'title': '任意标题'},
            'total_song_num': 3,
            'hasmore': 1,
            'songlist': [
              {
                'mid': 'FirstMid',
                'title': '第一页',
                'singer': [
                  {'name': '演唱者'},
                ],
              },
            ],
          },
        ),
        (request) => _diss(
          request,
          dir: 201,
          size: 2,
          offset: 1,
          data: {
            'total_song_num': 3,
            'hasmore': 0,
            'songlist': [
              {'mid': 'SecondMid', 'title': '第二首'},
              {
                'musicData': {'songid': 17, 'songname': '第三首'},
              },
            ],
          },
        ),
      ]);
      final QrLikesProvider likes = fixture.provider;
      final first = await likes.likes(_credential(), 0, 2, AccountOperation());
      expect(first.items.single.subtitle, '演唱者');
      expect(first.nextOffset, 1);
      final last = await likes.likes(
        _credential(),
        first.nextOffset!,
        2,
        AccountOperation(),
      );
      expect([...first.items, ...last.items].map((item) => item.id), [
        'FirstMid',
        'SecondMid',
        '17',
      ]);
      expect(last.nextOffset, isNull);
      fixture.done();
    },
  );

  test(
    'likes reject an unrelated directory even with the expected name',
    () async {
      final fixture = _Fixture([
        for (final info in [
          {'dirid': 7, 'title': '我喜欢'},
          {'dirid': 201, 'encrypt_uin': 'different-owner'},
          {'dirid': 201, 'owndir': 0},
        ])
          (request) => _diss(
            request,
            dir: 201,
            data: {
              'dirinfo': info,
              'songlist': [
                {'mid': 'ForeignMid', 'title': '属于其他歌单'},
              ],
            },
          ),
      ]);
      for (var attempt = 0; attempt < 3; attempt++) {
        await expectLater(
          fixture.provider.likes(_credential(), 0, 1, AccountOperation()),
          throwsA(_error(AccountErrorCode.invalidResponse)),
        );
      }
      fixture.done();
    },
  );

  test(
    'likes require ownership metadata for older sessions without encrypted UIN',
    () async {
      final fixture = _Fixture([
        for (final info in [
          {},
          {'dirid': 201, 'owndir': 1},
        ])
          (request) => _diss(
            request,
            dir: 201,
            owner: '',
            data: {'dirinfo': info, 'songlist': [], 'total_song_num': 0},
          ),
      ]);
      final raw = _credential(owner: '');
      await expectLater(
        fixture.provider.likes(raw, 0, 1, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      final empty = await fixture.provider.likes(raw, 0, 1, AccountOperation());
      expect(empty.items, isEmpty);
      expect(empty.hasMore, isFalse);
      fixture.done();
    },
  );

  test(
    'likes propagate expired credentials and upstream auth failures',
    () async {
      final fixture = _Fixture([
        (request) => _diss(request, dir: 201, data: {}, code: 1000),
      ]);
      for (final raw in [_credential(expiresAt: 1), _credential()]) {
        await expectLater(
          fixture.provider.likes(raw, 0, 1, AccountOperation()),
          throwsA(_error(AccountErrorCode.unauthorized)),
        );
      }
      fixture.done();
    },
  );

  test(
    'editorial pages keep upstream order and open anonymous track details',
    () async {
      final fixture = _Fixture([
        (request) => _featured(request, [
          _card(31),
          _card(32, type: 6),
          _card(31),
          _card(33),
          _card(34),
        ]),
        (request) => _diss(
          request,
          tid: 33,
          data: {
            'total_song_num': 2,
            'songlist': [
              {'mid': 'PublicFirst', 'title': '公开曲目甲'},
            ],
          },
        ),
        (request) => _diss(
          request,
          tid: 33,
          offset: 1,
          data: {
            'total_song_num': 2,
            'songlist': [
              {'mid': 'PublicSecond', 'title': '公开曲目乙'},
            ],
          },
        ),
        (request) => _featured(request, [_card(35)]),
      ]);
      final raw = _credential();
      final QrRecommendationsProvider recommendations = fixture.provider;
      final first = await recommendations.recommendations(
        raw,
        0,
        2,
        AccountOperation(),
      );
      final last = await recommendations.recommendations(
        raw,
        first.nextOffset!,
        1,
        AccountOperation(),
      );
      expect(first.personalized, isFalse);
      expect(last.personalized, isFalse);
      expect([...first.items, ...last.items].map((item) => item.name), [
        '精选 31',
        '精选 33',
        '精选 34',
      ]);
      expect(last.nextOffset, isNull);
      expect(
        (await recommendations.recommendations(
          raw,
          3,
          2,
          AccountOperation(),
        )).items,
        isEmpty,
      );
      final selected = first.items.last;
      expect(selected.sourceUrl?.pathSegments.last, '33');
      expect(selected.coverUrl?.scheme, 'https');
      expect(selected.coverUrl?.host, 'qpic.y.qq.com');
      expect(selected.subtitle, '123 次收听');
      final tracks = await fixture.provider.page(
        raw,
        selected.id,
        0,
        1,
        AccountOperation(),
      );
      final end = await fixture.provider.page(
        raw,
        selected.id,
        tracks.nextOffset!,
        1,
        AccountOperation(),
      );
      expect([...tracks.items, ...end.items].map((item) => item.id), [
        'PublicFirst',
        'PublicSecond',
      ]);
      expect(end.nextOffset, isNull);

      final refreshed = await recommendations.recommendations(
        raw,
        0,
        2,
        AccountOperation(),
      );
      expect(refreshed.items.single.name, '精选 35');
      fixture.done();
    },
  );

  test('personal playlists use the first valid QQ cover field', () async {
    const bigCover = 'https://qpic.y.qq.com/music_cover/OwnCover/300?n=1';
    const savedCover = 'http://qpic.y.qq.com/music_cover/SavedCover/150?n=1';
    final fixture = _Fixture([
      (request) => _rpc(
        request,
        'music.musicasset.PlaylistBaseRead',
        'GetPlaylistByUin',
        {'uin': _id},
        {
          'v_playlist': [
            {
              'tid': 91,
              'dirId': 7,
              'dirName': '自建歌单',
              'picUrl': 'https://example.test/foreign.jpg',
              'bigpicUrl': bigCover,
            },
          ],
        },
        signedIn: true,
      ),
      (request) => _rpc(
        request,
        'music.musicasset.PlaylistFavRead',
        'GetPlaylistFavInfo_v2',
        {'uin': _owner, 'offset': 0, 'size': 2},
        {
          'v_list': [
            {'tid': 92, 'name': '收藏歌单', 'cover': '', 'logo': savedCover},
            {
              'tid': 93,
              'name': '仅有其他封面来源',
              'logo': 'https://y.gtimg.cn/music/photo_new/NotAllowed.jpg',
            },
          ],
          'total': 2,
        },
        signedIn: true,
      ),
    ]);
    final page = await fixture.provider.page(
      _credential(),
      null,
      0,
      3,
      AccountOperation(),
    );
    expect(page.items.map((item) => item.coverUrl), [
      Uri.https('qpic.y.qq.com', '/music_cover/OwnCover/300'),
      Uri.https('qpic.y.qq.com', '/music_cover/SavedCover/300'),
      null,
    ]);
    fixture.done();
  });

  test('anonymous errors do not invalidate a stored QR session', () async {
    final fixture = _Fixture([
      (request) {
        _featured(request, []);
        return const QrResponse(401, []);
      },
      (request) => _featured(request, [], code: 1000),
      (request) => _diss(request, tid: 31, data: {}, code: 1000),
    ]);
    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        fixture.provider.recommendations(
          _credential(),
          0,
          1,
          AccountOperation(),
        ),
        throwsA(_error(AccountErrorCode.forbidden)),
      );
    }
    await expectLater(
      fixture.provider.page(
        _credential(),
        'public:31',
        0,
        1,
        AccountOperation(),
      ),
      throwsA(_error(AccountErrorCode.forbidden)),
    );
    fixture.done();
  });

  test('invalid pagination and public directory IDs never reach QQ', () async {
    final fixture = _Fixture([]);
    final raw = _credential();
    for (final (offset, limit) in [
      (-1, 2),
      (0, 0),
      (0, 101),
      (2147483647, 1),
    ]) {
      await expectLater(
        fixture.provider.likes(raw, offset, limit, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
      await expectLater(
        fixture.provider.recommendations(
          raw,
          offset,
          limit,
          AccountOperation(),
        ),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
    }
    await expectLater(
      fixture.provider.recommendations(
        'bad credential',
        0,
        1,
        AccountOperation(),
      ),
      throwsA(_error(AccountErrorCode.unauthorized)),
    );
    for (final id in [
      'public:0',
      'public:33:201',
      'public:https://example.org',
    ]) {
      await expectLater(
        fixture.provider.page(raw, id, 0, 1, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
    }
    fixture.done();
  });

  test('cancellation cannot publish a stale editorial list', () async {
    final release = Completer<void>();
    final fixture = _Fixture([
      (request) {
        final stale = _featured(request, [_card(31), _card(32)]);
        return release.future.then((_) => stale);
      },
      (request) => _featured(request, [_card(33), _card(34)]),
    ]);
    final op = AccountOperation();
    final pending = fixture.provider.recommendations(_credential(), 0, 1, op);
    op.cancel();
    await expectLater(pending, throwsA(_error(AccountErrorCode.cancelled)));
    release.complete();
    final next = await fixture.provider.recommendations(
      _credential(),
      1,
      1,
      AccountOperation(),
    );
    expect(next.items.single.name, '精选 34');
    fixture.done();
  });

  test(
    'clearing the library cache invalidates in-flight and completed loads',
    () async {
      final release = Completer<void>();
      final fixture = _Fixture([
        (request) {
          final stale = _featured(request, [_card(31), _card(32)]);
          return release.future.then((_) => stale);
        },
        (request) => _featured(request, [_card(33), _card(34)]),
        (request) => _featured(request, [_card(35), _card(36)]),
      ]);
      final raw = _credential();
      final provider = fixture.provider;
      final QrLibraryCache cache = provider;
      final pending = provider.recommendations(raw, 0, 1, AccountOperation());
      cache.clearLibraryCache();
      release.complete();
      await pending;
      final next = await provider.recommendations(
        raw,
        1,
        1,
        AccountOperation(),
      );
      expect(next.items.single.name, '精选 34');
      cache.clearLibraryCache();
      final refreshed = await provider.recommendations(
        raw,
        1,
        1,
        AccountOperation(),
      );
      expect(refreshed.items.single.name, '精选 36');
      fixture.done();
    },
  );
}

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

typedef _Step = FutureOr<QrResponse> Function(QrRequest);

final class _Fixture {
  _Fixture(this._steps) {
    provider = QqQrProvider(
      transport: (request, op) async {
        op.check();
        expect(request.uri, Uri.https('u.y.qq.com', '/cgi-bin/musicu.fcg'));
        expect(request.method, 'POST');
        expect(_index, lessThan(_steps.length));
        return _steps[_index++](request);
      },
    );
  }

  final List<_Step> _steps;
  int _index = 0;
  late final QqQrProvider provider;

  void done() => expect(_index, _steps.length);
}

Map<String, Object> _card(int id, {int type = 10014}) => {
  'content_id': id,
  'type': type,
  'title': '精选 $id',
  'rcmdtemplate': '编辑推荐',
  'cover': 'http://qpic.y.qq.com/music_cover/SyntheticCover/300?n=1',
  'listen_num': 123,
};

QrResponse _featured(QrRequest request, List<Object> rows, {int code = 0}) =>
    _rpc(
      request,
      'playlist.HotRecommendServer',
      'get_hot_recommend',
      {'async': 1, 'cmd': 2},
      {'page': 0, 'v_hot': rows},
      code: code,
    );

QrResponse _diss(
  QrRequest request, {
  int dir = 0,
  bool signedIn = false,
  int tid = 0,
  int size = 1,
  int offset = 0,
  String owner = _owner,
  required Map<String, Object> data,
  int code = 0,
}) => _rpc(
  request,
  'music.srfDissInfo.DissInfo',
  'CgiGetDiss',
  {
    'disstid': tid,
    'dirid': dir,
    'tag': true,
    'song_begin': offset,
    'song_num': size,
    'userinfo': true,
    'orderlist': true,
    'enc_host_uin': dir > 0 ? owner : '',
  },
  data,
  signedIn: signedIn || dir > 0,
  withAuthToken: signedIn || dir == 201,
  code: code,
);

QrResponse _rpc(
  QrRequest request,
  String module,
  String method,
  Map<String, Object> param,
  Map<String, Object> data, {
  bool signedIn = false,
  bool withAuthToken = false,
  int code = 0,
}) {
  final raw = utf8.decode(request.body!);
  final body = jsonDecode(raw) as Map<String, Object?>;
  final slot = signedIn ? 'req_0' : 'req';
  expect(body[slot], {'module': module, 'method': method, 'param': param});
  final comm = body['comm'] as Map<String, Object?>;
  if (signedIn) {
    expect(request.headers['cookie'], contains('qqmusic_key=$_key'));
    expect(comm['uin'], _id);
    expect(comm['authst'], withAuthToken ? _key : isNull);
  } else {
    expect(request.headers.keys, isNot(contains('cookie')));
    expect(request.headers.keys, isNot(contains('authorization')));
    expect(comm, {'ct': 24, 'cv': 0, 'g_tk': 5381, 'platform': 'yqq'});
    for (final private in [_id, _key, _owner]) {
      expect(raw, isNot(contains(private)));
    }
  }
  return QrResponse(
    200,
    utf8.encode(
      jsonEncode({
        'code': 0,
        slot: {'code': code, 'data': data},
      }),
    ),
  );
}
