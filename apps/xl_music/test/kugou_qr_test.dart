import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/kugou_qr.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

void main() {
  test(
    'KuGou exchanges the current session and resolves only the selected hash',
    () async {
      final hash = 'a' * 32;
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        _response({
          'hash': hash,
          'url': 'https://sharefs.kugou.com/test.mp3',
          'status': 1,
          'errcode': 0,
          'timeLength': 200,
        }),
      ]);
      final credential = await api.authorize();
      final url = await api.provider.streamUri(credential, hash, api.op);
      expect(
        api.requests.last.uri.queryParameters.containsKey('album_id'),
        isFalse,
      );
      expect(url.host, 'sharefs.kugou.com');
      expect(api.requests.last.uri.host, 'm.kugou.com');
      expect(api.requests.last.uri.queryParameters['hash'], hash.toUpperCase());
    },
  );

  test('KuGou preserves the selected album for a shared recording', () async {
    final hash = 'a' * 32;
    final api = _Fixture([
      _created,
      _confirmed,
      _web(),
      _web(),
      _response({
        'hash': hash,
        'url': 'https://sharefs.kugou.com/test.mp3',
        'status': 1,
        'errcode': 0,
        'timeLength': 134,
      }),
    ]);
    final credential = await api.authorize();
    await api.provider.streamUri(credential, hash, api.op, albumId: 1008840);
    expect(api.requests.last.uri.queryParameters['album_id'], '1008840');
  });

  group('KuGou release metadata recovery', () {
    const hash = '31e4a261e53edc9f21a20a21ec8a1c9a';
    const song = AccountItem(hash, '水星记', '郭顶');
    final denied = _response({'status': 0, 'errcode': 0, 'error': '需要付费'});
    final full = _response({
      'status': 1,
      'errcode': 0,
      'hash': hash.toUpperCase(),
      'timeLength': 325,
      'url': 'https://sharefs.kugou.com/full.mp3',
    });
    QrResponse catalog(String id) => _response({
      'status': 1,
      'error_code': 0,
      'data': {
        'lists': [
          {
            'FileHash': id,
            'SongName': '水星记',
            'SingerName': '郭顶',
            'AlbumID': '201626532',
          },
        ],
      },
    });
    _Fixture fixture(List<QrResponse> rows) =>
        _Fixture([_created, _confirmed, _web(), _web(), ...rows]);

    test(
      'old queue uses current catalog release only for an exact recording',
      () async {
        final api = fixture([denied, catalog(hash.toUpperCase()), full]);
        final uri = await api.provider.streamUri(
          await api.authorize(),
          hash,
          api.op,
          track: song,
        );
        expect(uri.path, '/full.mp3');
        final search = api.requests[api.requests.length - 2];
        expect(search.uri.queryParameters['keyword'], '水星记 郭顶');
        expect(search.headers.containsKey('cookie'), isFalse);
        expect(api.requests.last.uri.queryParameters['album_id'], '201626532');
        expect(
          api.requests.last.uri.queryParameters['hash'],
          hash.toUpperCase(),
        );
      },
    );
    test('a stale album does not break an already playable hash', () async {
      final api = fixture([denied, full]);
      await api.provider.streamUri(
        await api.authorize(),
        hash,
        api.op,
        albumId: 1823892,
        track: song,
      );
      expect(
        api.requests.last.uri.queryParameters.containsKey('album_id'),
        isFalse,
      );
    });
    test(
      'a different recording with identical credits is never substituted',
      () async {
        final api = fixture([denied, catalog('a' * 32)]);
        await expectLater(
          api.provider.streamUri(
            await api.authorize(),
            hash,
            api.op,
            track: song,
          ),
          throwsA(qrStreamNotAuthorized),
        );
      },
    );
    test(
      'a refreshed release must still authorize complete playback',
      () async {
        final api = fixture([denied, catalog(hash), denied]);
        await expectLater(
          api.provider.streamUri(
            await api.authorize(),
            hash,
            api.op,
            track: song,
          ),
          throwsA(qrStreamNotAuthorized),
        );
      },
    );
  });

  test(
    'verified gateway directory, scoped detail and actual daily feed',
    () async {
      final directory = _envelope({
        'userid': 42,
        'info': [
          {'global_collection_id': 'abc', 'name': 'Cloud'},
        ],
      });
      final songs = _envelope({
        'songs': [
          {'hash': 'a' * 32, 'filename': 'Artist - Title'},
        ],
      });
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        QrResponse(302, const []),
        directory,
        _web(),
        directory,
        songs,
        _web(),
        songs,
        _web(),
        _envelope({'userid': 99, 'songs': []}),
      ]);
      final credential = await api.authorize();
      final page = await api.provider.page(credential, null, 0, 10, api.op);
      expect(page.items.single.name, 'Cloud');
      final tracks = await api.provider.page(
        credential,
        page.items.single.id,
        0,
        10,
        api.op,
      );
      expect(tracks.items.single.name, 'Title');
      expect(
        api.requests.last.uri.queryParameters['global_collection_id'],
        'abc',
      );
      final daily = await api.provider.daily(credential, 0, 10, api.op);
      expect(daily.personalized, isTrue);
      expect(daily.items.single.subtitle, 'Artist');
      expect(api.requests.last.uri.path, '/everyday_song_recommend');
      await expectLater(
        api.provider.daily(credential, 0, 10, api.op),
        throwsA(isA<AccountException>()),
      );
    },
  );
  test(
    'uses the official Web QR and maps waiting, scanned, and expired',
    () async {
      final api = _Fixture([
        _created,
        _poll(1),
        _poll('2'),
        _poll(3),
        _poll(0),
      ]);
      final challenge = await api.start();
      final portal = Uri.parse(challenge.data!);
      expect(portal.scheme, 'https');
      expect(portal.host, 'h5.kugou.com');
      expect(portal.path, '/apps/loginQRCode/html/index.html');
      expect(portal.queryParameters, {'appid': '1014', 'qrcode': _key});

      for (final phase in [
        QrPhase.waiting,
        QrPhase.scanned,
        QrPhase.scanned,
        QrPhase.expired,
        QrPhase.expired,
      ]) {
        final poll = await api.provider.poll(challenge, api.op);
        expect(poll.phase, phase);
        expect(poll.credential, isNull);
      }
      expect(api.requests, hasLength(5));
      final first = api.requests.first.uri.queryParameters;
      expect(
        first['qrcode_txt'],
        'https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=1014&',
      );
      final poll = api.requests[1].uri.queryParameters;
      expect(first['mid'], matches(r'^[a-f0-9]{32}$'));
      expect(poll['mid'], first['mid']);
      expect(poll['qrcode'], _key);
      expect(poll['appid'], '1014');
      expect(poll['dfid'], '-');
    },
  );

  test(
    'accepts KuGoo UTF-16 web nicknames without rewriting credentials',
    () async {
      for (final (field, display) in [
        ('%u5468%u672B%ud83c%udfb5', '周末🎵'),
        ('%u542C%20Live%E9%9F%B3', '听 Live音'),
        ('%u542C%20Caf%E9+FM', '听 Café+FM'),
        ('&UserName=listener', 'listener'),
        ('', '酷狗用户'),
      ]) {
        final api = _Fixture([_created, _confirmed, _web(encodedName: field)]);
        final challenge = await api.start();
        final result = await api.provider.poll(challenge, api.op);
        expect(result.verifiedProfile?.name, display);
        expect(result.credential, contains('NickName=$field'));
        expect(api.requests, hasLength(3));
      }
      for (final field in ['%uD800', '%u000a', '%uxxxx', '%0A']) {
        final api = _Fixture([_created, _confirmed, _web(encodedName: field)]);
        final challenge = await api.start();
        await expectLater(
          api.provider.poll(challenge, api.op),
          throwsA(_error(AccountErrorCode.invalidResponse)),
        );
      }
    },
  );

  test('exchanges provider confirmation and verifies same user from a fresh response', () async {
    final api = _Fixture([_created, _confirmed, _web(), _web(name: '新昵称')]);
    final credential = await api.authorize();
    final result = await api.provider.profile(credential, api.op);
    expect(result.id, '42');
    expect(result.name, '新昵称');
    expect(credential, isNot(contains('fixture-qr-token')));
    final exchange = api.requests[2];
    expect(exchange.uri.host, 'loginservice.kugou.com');
    expect(exchange.uri.path, '/v1/login_by_token_get');
    expect(exchange.method, 'POST');
    expect(exchange.headers['cookie'], isNull);
    expect(exchange.uri.queryParameters['userid'], '42');
    expect(exchange.uri.queryParameters['expire_day'], '30');
    expect(exchange.uri.queryParameters['pk'], matches(r'^[a-f0-9]{4,256}$'));
    expect(exchange.uri.queryParameters['params'], matches(r'^[a-f0-9]{32,}$'));
    expect(exchange.uri.toString(), isNot(contains('fixture-qr-token')));
    expect(api.requests[3].headers['cookie'], 'KuGoo=$_cookie');
  });

  test(
    'honors the server lifetime when renewing the same web session',
    () async {
      const scope = 'Domain=.kugou.com; Path=/; Secure';
      final api = _Fixture([
        _created,
        _confirmed,
        _web(scope: scope),
        _web(scope: '$scope; Max-Age=172800'),
        _web(scope: '$scope; Max-Age=60'),
      ]);
      final before = DateTime.now().millisecondsSinceEpoch;
      var current = await api.authorize();
      for (final seconds in [86400, 172800, 60]) {
        if (seconds != 86400) {
          await api.provider.profile(current, api.op);
          current = api.op.takeQrRenewal('42')!;
        }
        final expires = jsonDecode(current)['expires'] as int;
        expect(
          expires - seconds * 1000,
          inInclusiveRange(before, DateTime.now().millisecondsSinceEpoch),
        );
      }
    },
  );

  test(
    'web success can omit error_code but still has to bind the new account',
    () async {
      for (final (envelope, ok) in [
        ({'status': 1}, true),
        ({'status': 1, 'error_code': 'invalid'}, false),
        ({'status': 1, 'error_code': null}, false),
        ({'status': 1, 'error_code': 42}, false),
        ({'status': 0}, false),
      ]) {
        final api = _Fixture([
          _created,
          _response({
            'status': '1',
            'data': {
              'status': '4',
              'user_id': '42',
              'token': 'fixture-qr-token',
            },
          }),
          QrResponse(200, _response(envelope).bytes, headers: _web().headers),
        ]);
        final request = api.provider.poll(await api.start(), api.op);
        if (ok) {
          final result = await request;
          expect(result.verifiedProfile?.id, '42');
          expect(result.credential, isNotNull);
        } else {
          await expectLater(
            request,
            throwsA(_error(AccountErrorCode.invalidResponse)),
          );
        }
        expect(api.requests, hasLength(3));
      }
    },
  );

  test(
    'checks an already consumed QR and never exchanges its token twice',
    () async {
      final api = _Fixture([_created, _confirmed, _web()]);
      final challenge = await api.start();
      expect(
        (await api.provider.poll(challenge, api.op)).phase,
        QrPhase.confirmed,
      );
      final repeated = await api.provider.poll(challenge, api.op);
      expect(repeated.credential, isNull);
      expect(repeated.phase, QrPhase.failed);
      expect(api.requests, hasLength(3));
    },
  );

  test(
    'requires both the authorized uid and the newly issued web uid to match',
    () async {
      final api = _Fixture([_created, _confirmed, _web(uid: 7)]);
      final challenge = await api.start();
      await expectLater(
        api.provider.poll(challenge, api.op),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );

      final restore = _Fixture([_created, _confirmed, _web(), _web(uid: 7)]);
      final credential = await restore.authorize();
      await expectLater(
        restore.provider.profile(credential, restore.op),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
    },
  );

  test(
    'cloud directory refreshes only the same account before a track request',
    () async {
      final rotated = _web(name: '新昵称');
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        QrResponse(200, _directory.bytes, headers: rotated.headers),
        _response([
          {
            'fileHash': _hash2,
            'songName': '歌名',
            'singerName': '演唱者',
            'albumName': '专辑',
            'durationMs': '123456',
          },
        ]),
      ]);
      final credential = await api.authorize();
      final song = (await api.provider.page(
        credential,
        _playlistId,
        0,
        10,
        api.op,
      )).items.single;
      expect(song.name, '歌名');
      expect(song.subtitle, '演唱者');
      expect(song.album, '专辑');
      expect(song.durationMs, 123456);
      final cookie = rotated.cookies['KuGoo']!;
      expect(api.requests.last.headers['cookie'], 'KuGoo=$cookie');
      expect(api.op.takeQrRenewal('42'), contains(cookie));

      final mismatch = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        QrResponse(200, _directory.bytes, headers: _web(uid: 99).headers),
      ]);
      final original = await mismatch.authorize();
      await expectLater(
        mismatch.provider.page(original, _playlistId, 0, 10, mismatch.op),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      expect(mismatch.requests, hasLength(5));
    },
  );

  test(
    'pages own playlists and track occurrences at arbitrary offsets',
    () async {
      final tracks = _response([
        {'fileHash': _hash1, 'fileName': '歌手甲 - 歌曲甲'},
        {'fileHash': _hash1, 'fileName': '歌手甲 - 歌曲甲'},
        {'fileHash': _hash2, 'fileName': '歌曲乙'},
      ]);
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        _directory,
        _web(),
        _directory,
        _web(),
        _directory,
        tracks,
        _web(),
        _directory,
        tracks,
        _web(),
        _directory,
        tracks,
      ]);
      final credential = await api.authorize();

      final lists = await api.provider.page(credential, null, 1, 1, api.op);
      expect(lists.items.single.id, _playlistId);
      expect(lists.items.single.name, '收藏');
      expect(lists.nextOffset, 2);
      final lastList = await api.provider.page(credential, null, 2, 5, api.op);
      expect(lastList.items.single.name, '歌单三');
      expect(lastList.nextOffset, isNull);

      final first = await api.provider.page(
        credential,
        _playlistId,
        0,
        2,
        api.op,
      );
      expect(first.items.map((item) => item.id), [_hash1, _hash1]);
      expect(first.items.first.name, '歌曲甲');
      expect(first.items.first.subtitle, '歌手甲');
      expect(first.nextOffset, 2);
      final second = await api.provider.page(
        credential,
        _playlistId,
        2,
        2,
        api.op,
      );
      expect(second.items.single.id, _hash2);
      expect(second.items.single.name, '歌曲乙');
      expect(second.nextOffset, isNull);
      final end = await api.provider.page(
        credential,
        _playlistId,
        100,
        2,
        api.op,
      );
      expect(end.items, isEmpty);
      expect(end.nextOffset, isNull);

      final library = api.requests.where((r) => r.uri.host == 'www.kugou.com');
      expect(library, hasLength(8));
      for (final r in library) {
        expect(r.uri.path, '/uc/getdata.php');
        expect(r.headers['cookie'], 'KuGoo=$_cookie');
        if (r.uri.queryParameters['type'] == '17') {
          expect(r.uri.queryParameters['listid'], _playlistId);
        }
      }
    },
  );

  test(
    'does not read tracks for a playlist outside the verified account',
    () async {
      final api = _Fixture([_created, _confirmed, _web(), _web(), _directory]);
      final credential = await api.authorize();
      await expectLater(
        api.provider.page(credential, 'another-account', 0, 10, api.op),
        throwsA(_error(AccountErrorCode.notFound)),
      );
      expect(api.requests.last.uri.queryParameters['type'], '16');
    },
  );

  test(
    'pages beyond the former caps on full Web collection responses',
    () async {
      final directory = _response({
        'totalSize': '819200',
        'list': [
          for (var i = 1; i <= 4097; i++) {'listID': i, 'listName': '歌单 $i'},
        ],
      });
      final tracks = _response([
        for (var i = 1; i <= 16385; i++)
          {'fileHash': _hash1, 'fileName': '歌曲 $i'},
      ]);
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        directory,
        _web(),
        directory,
        tracks,
      ]);
      final credential = await api.authorize();
      final playlists = await api.provider.page(
        credential,
        null,
        4096,
        1,
        api.op,
      );
      expect(playlists.items.single.id, '4097');
      expect(playlists.hasMore, isFalse);
      final songs = await api.provider.page(
        credential,
        '4097',
        16384,
        1,
        api.op,
      );
      expect(songs.items.single.name, '歌曲 16385');
      expect(songs.hasMore, isFalse);
    },
  );

  test(
    'accepts an explicitly empty directory but rejects error envelopes',
    () async {
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        _response({'totalSize': 0, 'list': []}),
        _web(),
        _response({'totalSize': 0, 'list': [], 'status': 0}),
      ]);
      final credential = await api.authorize();
      final empty = await api.provider.page(credential, null, 0, 7, api.op);
      expect(empty.items, isEmpty);
      expect(empty.nextOffset, isNull);
      await expectLater(
        api.provider.page(credential, null, 0, 7, api.op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
    },
  );

  test(
    'cloud quota is optional and web fileTimeLen is in milliseconds',
    () async {
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        _response({
          'list': [
            {'listID': 0, 'listName': '默认收藏'},
          ],
        }),
        _web(),
        _response({
          'status': 1,
          'error_code': 0,
          'totalSize': 513.0,
          'list': [
            {'listId': '0', 'listName': '默认收藏'},
          ],
        }),
        _response([
          {
            'fileHash': _hash1,
            'fileName': '歌手 - 歌名 (Live).FLAC',
            'fileTimeLen': '226541',
          },
        ]),
      ]);
      final credential = await api.authorize();
      final library = await api.provider.page(credential, null, 0, 10, api.op);
      expect(library.items.single.id, '0');
      expect(api.op.qrStage, QrStage.libraryDirectory);
      final tracks = await api.provider.page(credential, '0', 0, 10, api.op);
      expect(api.op.qrStage, QrStage.libraryTracks);
      final song = tracks.items.single;
      expect(song.name, '歌名 (Live)');
      expect(song.subtitle, '歌手');
      expect(song.durationMs, 226541);
      for (final request in api.requests.where(
        (r) => r.uri.host == 'www.kugou.com',
      )) {
        expect(request.method, 'POST');
        expect(request.headers['origin'], 'https://www.kugou.com');
        expect(
          request.headers['referer'],
          'https://www.kugou.com/uc/view/ikugou.html',
        );
        expect(
          request.headers['content-type'],
          'application/x-www-form-urlencoded',
        );
        final fields = Uri.splitQueryString(ascii.decode(request.body!));
        expect(fields.keys, ['n']);
        expect(double.parse(fields['n']!), inInclusiveRange(0, 1));
      }
      expect(api.requests.last.uri.queryParameters, {
        'type': '17',
        'listid': '0',
      });
    },
  );

  test(
    'explicitly successful wrappers retain owner and list bindings',
    () async {
      final wrapped = _envelope({
        'userid': '42',
        'list': [
          {'list_id': '56', 'list_name': '中文歌单'},
        ],
      });
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        wrapped,
        _envelope({
          'list_id': 56,
          'list': [
            {
              'file_hash': _hash2,
              'song_name': '歌名',
              'singer_name': '演唱者',
              'album_name': '专辑',
              'file_time_len': 123456,
            },
          ],
        }),
        _web(),
        wrapped,
        _envelope([]),
        _web(),
        _response({'list': []}),
      ]);
      final credential = await api.authorize();
      final page = await api.provider.page(credential, '56', 0, 10, api.op);
      final song = page.items.single;
      expect(song.id, _hash2);
      expect(song.name, '歌名');
      expect(song.subtitle, '演唱者');
      expect(song.album, '专辑');
      expect(song.durationMs, 123456);
      final empty = await api.provider.page(credential, '56', 0, 10, api.op);
      expect(empty.items, isEmpty);
      expect(empty.nextOffset, isNull);
      final directory = await api.provider.page(
        credential,
        null,
        0,
        10,
        api.op,
      );
      expect(directory.items, isEmpty);
    },
  );

  test(
    'directory failures are never empty successes or detail authorization',
    () async {
      final failures = [
        _response(null),
        _response('fail'),
        _response([]),
        _response({'status': 1, 'data': null}),
        _response({
          'data': {'list': []},
        }),
        _response({'list': [], 'error': 'failed'}),
        _response({'list': [], 'message': 'not logged in'}),
        _response({'list': [], 'error_code': 32}),
        _response({'list': [], 'errno': -9}),
        _response({'list': [], 'userid': 99}),
        _response({'list': [], 'totalSize': -1}),
        _response({'list': [], 'status': 1, 'data': []}),
        _envelope({'status': 0, 'list': []}),
        _response({
          'list': [
            {'listID': 1, 'list_id': 2, 'listName': '冲突'},
          ],
        }),
        _response({
          'list': [
            {'listID': 1, 'listName': '歌单一'},
            {'listID': '1', 'listName': '歌单二'},
          ],
        }),
        const QrResponse(200, [0xff]),
      ];
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        for (final failure in failures) ...[_web(), failure],
      ]);
      final credential = await api.authorize();
      for (final _ in failures) {
        await expectLater(
          api.provider.page(credential, '1', 0, 10, api.op),
          throwsA(_error(AccountErrorCode.invalidResponse)),
        );
        expect(api.op.qrStage, QrStage.libraryDirectory);
      }
      expect(
        api.requests.where((r) => r.uri.queryParameters['type'] == '17'),
        isEmpty,
      );
    },
  );

  test('directory diagnostics use only bounded provider errors', () async {
    final api = _Fixture([
      _created,
      _confirmed,
      _web(),
      _web(),
      _response({'status': 0, 'errno': '-9', 'userid': '42', 'list': []}),
      _web(),
      _response({'status': 0, 'error_code': 123456789, 'list': []}),
      _web(),
      _response({'status': 1, 'userid': 43, 'list': []}),
      _web(),
      const QrResponse(403, []),
    ]);
    final credential = await api.authorize();
    for (final status in [-9, null, null, 403]) {
      await expectLater(
        api.provider.page(credential, null, 0, 10, api.op),
        throwsA(
          _error(
            status == 403
                ? AccountErrorCode.forbidden
                : AccountErrorCode.invalidResponse,
          ),
        ),
      );
      expect(api.op.qrStage, QrStage.libraryDirectory);
      expect(api.op.providerError, status);
    }
  });

  test(
    'HTML and redirects never forward cookies or revoke a good session',
    () async {
      final api = _Fixture([
        _created,
        _confirmed,
        _web(),
        _web(),
        QrResponse(
          302,
          const [],
          headers: {
            'location': ['http://www.kugou.com'],
            ..._web(uid: 99).headers,
          },
        ),
        QrResponse(302, const []),
        _web(),
        QrResponse(
          200,
          utf8.encode('  <!DOCTYPE html><p>untrusted content</p>'),
        ),
        _web(),
        _directory,
      ]);
      final credential = await api.authorize();
      for (var i = 0; i < 2; i++) {
        await expectLater(
          api.provider.page(credential, null, 0, 10, api.op),
          throwsA(
            isA<AccountException>()
                .having((e) => e.code, 'code', AccountErrorCode.invalidResponse)
                .having(
                  (e) => e.message,
                  'safe message',
                  isNot(contains('untrusted')),
                ),
          ),
        );
        expect(
          api.op.qrStage,
          i == 0 ? QrStage.libraryGateway : QrStage.libraryDirectory,
        );
        expect(api.op.providerError, i == 0 ? 302 : null);
        expect(api.op.takeQrRenewal('42'), isNull);
      }
      final recovered = await api.provider.page(
        credential,
        null,
        0,
        10,
        api.op,
      );
      expect(recovered.items, hasLength(3));
      expect(api.requests, hasLength(10));
      expect(api.requests[5].uri.host, 'gateway.kugou.com');
      expect(api.requests[5].headers.containsKey('cookie'), isFalse);
    },
  );

  test('track errors keep their phase and cannot renew the session', () async {
    final malformed = _response({'status': 0, 'list': []});
    final failures = [
      QrResponse(200, malformed.bytes, headers: _web(name: '不可使用').headers),
      _response(null),
      _response('fail'),
      _envelope({'listID': 'unexpected', 'list': []}),
      _response([
        {'fileHash': 'bad', 'fileName': 'invalid'},
      ]),
      _response([
        {'fileHash': _hash1},
      ]),
      _response({'status': 1, 'error_code': 100, 'data': []}),
    ];
    final api = _Fixture([
      _created,
      _confirmed,
      _web(),
      for (final failure in failures) ...[_web(), _directory, failure],
    ]);
    final credential = await api.authorize();
    for (final _ in failures) {
      await expectLater(
        api.provider.page(credential, _playlistId, 0, 10, api.op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      expect(api.op.qrStage, QrStage.libraryTracks);
      expect(api.op.takeQrRenewal('42'), isNull);
    }
    expect(api.op.providerError, 100);
  });

  test(
    'malformed QR, redirect and device challenges stop at the platform',
    () async {
      final api = _Fixture([
        _response({
          'status': 1,
          'error_code': 0,
          'data': {'qrcode': 'https://invalid.example'},
        }),
        QrResponse(
          302,
          [],
          headers: {
            'location': ['https://invalid.example'],
          },
        ),
        QrResponse(
          200,
          [],
          headers: {
            'ssa-code': ['fixture-challenge'],
          },
        ),
        QrResponse(200, [0xff]),
        _created,
        _poll(9),
        _poll(4, fields: {'userid': 42}),
      ]);
      for (final code in [
        AccountErrorCode.invalidResponse,
        AccountErrorCode.invalidResponse,
        AccountErrorCode.forbidden,
        AccountErrorCode.invalidResponse,
      ]) {
        await expectLater(api.start(), throwsA(_error(code)));
      }
      final challenge = await api.start();
      for (var i = 0; i < 2; i++) {
        await expectLater(
          api.provider.poll(challenge, api.op),
          throwsA(_error(AccountErrorCode.invalidResponse)),
        );
      }
      expect(api.requests, hasLength(7));
    },
  );

  test(
    'rejects missing, expired, host-only, and ambiguous session cookies',
    () async {
      for (final reply in [
        _envelope(null),
        _web(scope: 'Domain=.kugou.com; Path=/; Max-Age=0'),
        _web(scope: 'Path=/'),
        _web(scope: 'Domain=.kugou.com; Path=/; Path=/'),
        _web(scope: 'Domain=.kugou.com; Path=/; Max-Age=broken'),
      ]) {
        final api = _Fixture([_created, _confirmed, reply]);
        final challenge = await api.start();
        await expectLater(
          api.provider.poll(challenge, api.op),
          throwsA(isA<AccountException>()),
        );
        expect(api.requests, hasLength(3));
      }
    },
  );

  test(
    'cancels a pending request and rejects a challenge from another provider',
    () async {
      final original = _Fixture([_created]);
      final challenge = await original.start();
      final other = _Fixture([]);
      await expectLater(
        other.provider.poll(challenge, other.op),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );

      final response = Completer<QrResponse>();
      final provider = KugouQrProvider(transport: (_, _) => response.future);
      final op = AccountOperation();
      final started = provider.start('kugou', op);
      final checked = expectLater(
        started,
        throwsA(_error(AccountErrorCode.cancelled)),
      );
      op.cancel();
      await checked;
      response.complete(_created);
    },
  );
}

const _key = 'fixture-key';
const _playlistId = 'user+collection&2';
const _hash1 = '11111111111111111111111111111111';
const _hash2 = '22222222222222222222222222222222';
const _cookie = 'KugooID=42&t=fixture-web-token&a_id=1014&NickName=Listener';

QrResponse _response(Object? data) =>
    QrResponse(200, utf8.encode(jsonEncode(data)));
QrResponse _envelope(Object? data) =>
    _response({'status': 1, 'error_code': 0, 'data': data});
final _created = _envelope({'qrcode': _key});
QrResponse _poll(Object status, {Map<String, Object> fields = const {}}) =>
    _envelope({'status': status, ...fields});
final _confirmed = _poll(
  4,
  fields: {'userid': 42, 'token': 'fixture-qr-token'},
);
final _directory = _response({
  'totalSize': '1024',
  'list': [
    {'listID': 1, 'listName': '歌单一'},
    {'listID': _playlistId, 'listName': '收藏'},
    {'listID': 3, 'listName': '歌单三'},
  ],
});

QrResponse _web({
  int uid = 42,
  String name = 'Listener',
  String? encodedName,
  String scope = 'Domain=.kugou.com; Path=/; Max-Age=86400; Secure; HttpOnly',
}) {
  final cookie =
      'KugooID=$uid&t=fixture-web-token&a_id=1014&NickName=${encodedName ?? Uri.encodeComponent(name)}';
  return QrResponse(
    200,
    _envelope(null).bytes,
    headers: {
      'set-cookie': ['KuGoo=$cookie; $scope'],
    },
    cookies: {'KuGoo': cookie},
  );
}

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((e) => e.code, 'code', code);

final class _Fixture {
  _Fixture(List<QrResponse> replies) {
    final queue = replies.iterator;
    provider = KugouQrProvider(
      transport: (request, operation) async {
        operation.check();
        expect(request.uri.scheme, 'https');
        expect(provider.hosts, contains(request.uri.host));
        requests.add(request);
        if (!queue.moveNext()) fail('Unexpected KuGou fixture request.');
        return queue.current;
      },
    );
  }

  final op = AccountOperation();
  final requests = <QrRequest>[];
  late final KugouQrProvider provider;

  Future<QrChallenge> start() => provider.start('kugou', op);

  Future<String> authorize() async {
    final challenge = await start();
    final result = await provider.poll(challenge, op);
    expect(result.phase, QrPhase.confirmed);
    return result.credential!;
  }
}
