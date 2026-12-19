import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:xl_music/src/accounts.dart' show AccountController;
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _id = '8754321';
const _key = 'fixture-account-key';
const _owner = 'fixture-encrypted-uin';
const _songMid = '00OfflineSongA';
const _mediaMid = '00OfflineMedia';
const _standardFile = 'M500$_mediaMid.mp3';
const _legacyFile = 'M500$_mediaMid$_mediaMid.mp3';
const _cover = 'https://y.gtimg.cn/music/photo_new/T002R300x300M000';
const _cdn = 'https://dl.stream.qqmusic.qq.com';
const _vkey = 'fixture-stream-signature';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('QQ favorites resolves the verified directory and accepts code-only success', () async {
    final methods = <String>[];
    final provider = QqQrProvider(
      transport: (request, _) async {
        if (request.uri.host == 'u6.y.qq.com') {
          expect(request.uri.path, '/cgi-bin/musics.fcg');
          expect(request.uri.queryParameters['encoding'], 'ag-1');
          expect(request.uri.queryParameters['sign'], startsWith('zzc'));
          expect(request.headers['cookie'], contains('qqmusic_key=$_key'));
          final encrypted = base64Decode(ascii.decode(request.body!));
          final cipher = GCMBlockCipher(AESEngine())
            ..init(
              false,
              AEADParameters(
                KeyParameter(
                  Uint8List.fromList([
                    189,
                    48,
                    95,
                    16,
                    208,
                    255,
                    116,
                    182,
                    239,
                    84,
                    218,
                    184,
                    53,
                    181,
                    225,
                    207,
                  ]),
                ),
                128,
                encrypted.sublist(0, 12),
                Uint8List(0),
              ),
            );
          final body = jsonDecode(
            utf8.decode(cipher.process(encrypted.sublist(12))),
          );
          final rpc = body['req_0'] as Map;
          expect(rpc['module'], 'music.musicasset.PlaylistDetailWrite');
          expect(rpc['param'], {
            'dirId': 218,
            'v_songInfo': [
              {'songId': 81, 'songType': 0},
            ],
          });
          methods.add(rpc['method'] as String);
          return QrResponse(200, utf8.encode('{"code":0,"req_0":{"code":0}}'));
        }
        final body = jsonDecode(utf8.decode(request.body!));
        final rpc = body['req_0'] as Map;
        final Map data = switch (rpc['method']) {
          'GetLoginUserInfo' => {
            'info': {'str_musicid': _id, 'nick': '本人'},
          },
          'get_song_detail_yqq' => {
            'track_info': {'id': 81, 'mid': _songMid},
          },
          'GetPlaylistByUin' => {
            'v_playlist': [
              {'tid': 999, 'dirId': 202, 'dirName': '我喜欢'},
              {'tid': 1101, 'dirId': 218},
            ],
          },
          'CgiGetDiss' => {
            'dirinfo': {'id': 1101, 'dirid': 201, 'owndir': 1},
          },
          _ => fail('Unexpected RPC'),
        };
        return QrResponse(
          200,
          utf8.encode(
            jsonEncode({
              'code': 0,
              'req_0': {'code': 0, 'data': data},
            }),
          ),
        );
      },
    );
    await provider.setFavorite(
      _credential(2),
      _songMid,
      true,
      AccountOperation(),
    );
    await provider.setFavorite(
      _credential(2),
      _songMid,
      false,
      AccountOperation(),
    );
    expect(methods, ['AddSonglist', 'DelSonglist']);
  });

  group('daily tracks', () {
    for (final type in [1, 2]) {
      test('reads the account daily card for login type $type', () async {
        final calls = <String>[];
        final QrDailyProvider provider = _provider(type, (rpc) {
          calls.add(rpc.method);
          expect(rpc.comm['authst'], _key);
          if (rpc.method == 'get_recommend_feed') {
            expect(rpc.module, 'music.recommend.RecommendFeed');
            expect(rpc.params, {
              'direction': 0,
              'page': 1,
              'v_cache': [],
              'v_uniq': [],
              's_num': 0,
            });
            return _feed([
              {'subtype': 10014, 'id': '4100', 'title': '每日30首'},
              _dailyCard(),
            ]);
          }
          final offset = rpc.params['song_begin'] as int;
          _expectDetails(rpc, tid: 51001, offset: offset, limit: 1);
          return {
            'dirinfo': {'id': 51001},
            'total_song_num': '2',
            'hasmore': offset == 0 ? 1 : 0,
            'songlist': [
              if (offset == 0)
                {'track': _track(0, album: 'ModernAlbum')}
              else
                {
                  'musicData': {
                    'songid': 17,
                    'songname': '旧格式歌曲',
                    'albummid': 'LegacyAlbum',
                  },
                },
            ],
          };
        });
        final op = AccountOperation();
        final first = await provider.daily(_credential(type), 0, 1, op);
        expect(first.personalized, isTrue);
        expect(first.items.single.id, 'TestMid0');
        expect(
          first.items.single.coverUrl.toString(),
          '${_cover}ModernAlbum.jpg',
        );
        expect(first.nextOffset, 1);
        final second = await provider.daily(
          _credential(type),
          first.nextOffset!,
          1,
          op,
        );
        expect(second.personalized, isTrue);
        expect(second.items.single.id, '17');
        expect(
          second.items.single.coverUrl.toString(),
          '${_cover}LegacyAlbum.jpg',
        );
        expect(second.nextOffset, isNull);
        expect(calls, [
          'get_recommend_feed',
          'CgiGetDiss',
          'get_recommend_feed',
          'CgiGetDiss',
        ]);
      });
    }

    test(
      'ignores public lookalikes and rejects stale or ambiguous daily cards',
      () async {
        final cases = [
          (
            [
              {'subtype': 10014, 'id': '51', 'title': '每日30首'},
            ],
            AccountErrorCode.notFound,
          ),
          (
            [_dailyCard(time: _now - 2 * Duration.secondsPerDay)],
            AccountErrorCode.notFound,
          ),
          (
            [_dailyCard(id: 'https://invalid.test')],
            AccountErrorCode.invalidResponse,
          ),
          (
            [_dailyCard(), _dailyCard(id: '51002')],
            AccountErrorCode.invalidResponse,
          ),
        ];
        for (final (cards, code) in cases) {
          final QrDailyProvider provider = _provider(1, (rpc) {
            expect(rpc.method, 'get_recommend_feed');
            return _feed(cards);
          });
          await expectLater(
            provider.daily(_credential(1), 0, 1, AccountOperation()),
            _throwsCode(code),
          );
        }
      },
    );

    test(
      'rejects a different playlist and cancellation between the calls',
      () async {
        final QrDailyProvider wrongPlaylist = _provider(
          1,
          (rpc) => rpc.method == 'get_recommend_feed'
              ? _feed([_dailyCard()])
              : {
                  'dirinfo': {'id': 51002},
                  'songlist': [_track(0)],
                },
        );
        await expectLater(
          wrongPlaylist.daily(_credential(1), 0, 1, AccountOperation()),
          _throwsCode(AccountErrorCode.invalidResponse),
        );
        final op = AccountOperation();
        final QrDailyProvider cancelled = _provider(1, (rpc) {
          expect(rpc.method, 'get_recommend_feed');
          op.cancel();
          return _feed([_dailyCard()]);
        });
        await expectLater(
          cancelled.daily(_credential(1), 0, 1, op),
          _throwsCode(AccountErrorCode.cancelled),
        );
      },
    );

    test(
      'does not use guest daily recommendations when the session changed',
      () async {
        final provider = _provider(
          2,
          (_) => fail('unexpected feed RPC'),
          profile: {
            'info': {'musicid': '1231212', 'nick': '其他账号'},
          },
        );
        await expectLater(
          provider.daily(_credential(2), 0, 1, AccountOperation()),
          _throwsCode(AccountErrorCode.unauthorized),
        );
      },
    );
  });

  group('stream authorization', () {
    test(
      'accepts only the signable standard audio file for both QR account types',
      () async {
        for (final type in [1, 2]) {
          var requests = 0;
          final QrStreamProvider provider = _provider(type, (rpc) {
            requests++;
            if (rpc.method == 'get_song_detail_yqq') {
              expect(rpc.module, 'music.pf_song_detail_svr');
              expect(
                rpc.params,
                type == 1 ? {'song_mid': _songMid} : {'song_id': 123},
              );
              return _metadata();
            }
            final guid = _expectGrant(rpc);
            final purl = type == 1
                ? '$_legacyFile?guid=$guid&vkey=$_vkey&uin=$_id&fromtag=66'
                : '$_cdn/$_standardFile?vkey=$_vkey';
            return _grant(
              {'purl': purl, if (type == 1) 'filename': _legacyFile},
              sip: [
                'http://dl.stream.qqmusic.qq.com/',
                'https://attacker.test/',
                '$_cdn/',
              ],
            );
          });
          for (var attempt = 0; attempt < 2; attempt++) {
            final url = await provider.streamUri(
              _credential(type),
              type == 1 ? _songMid : '123',
              AccountOperation(),
            );
            expect(url.host, 'dl.stream.qqmusic.qq.com');
            expect(url.scheme, 'https');
            expect(url.path, type == 1 ? '/$_legacyFile' : '/$_standardFile');
            expect(url.queryParameters['vkey'], _vkey);
          }
          expect(requests, 4);
        }
      },
    );

    test(
      'rejects missing session, invalid input, and mismatched track metadata',
      () async {
        final QrStreamProvider noRequest = _provider(
          1,
          (_) => fail('unexpected RPC'),
        );
        await expectLater(
          noRequest.streamUri('bad', _songMid, AccountOperation()),
          _throwsCode(AccountErrorCode.unauthorized),
        );
        await expectLater(
          noRequest.streamUri(_credential(1), '../foo', AccountOperation()),
          _throwsCode(AccountErrorCode.invalidInput),
        );

        for (final (input, metadata) in [
          (_songMid, _metadata(mid: 'DifferentSong')),
          ('123', _metadata(id: 124)),
          (_songMid, _metadata(mediaMid: '../wrong')),
        ]) {
          final QrStreamProvider provider = _provider(1, (rpc) {
            expect(rpc.method, 'get_song_detail_yqq');
            return metadata;
          });
          await expectLater(
            provider.streamUri(_credential(1), input, AccountOperation()),
            _throwsCode(AccountErrorCode.invalidResponse),
          );
        }
      },
    );

    test(
      'uses the official dispatch for canonical and legacy relative grants',
      () async {
        for (final legacy in [false, true]) {
          final provider = _provider(
            1,
            (rpc) {
              if (rpc.method == 'get_song_detail_yqq') return _metadata();
              final guid = _expectGrant(rpc);
              return _grant(
                {
                  'filename': legacy ? _legacyFile : _standardFile,
                  'subcode': legacy ? 1 : 0,
                  'purl':
                      '$_standardFile?guid=$guid&vkey=$_vkey&uin=&fromtag=66',
                },
                sip: const [
                  'http://aqqmusic.tc.qq.com/',
                  'http://sjy6.stream.qqmusic.qq.com/',
                ],
              );
            },
            dispatch: const [
              'http://183.221.242.38/',
              'http://isure.stream.qqmusic.qq.com.attacker.test/',
              'http://isure.stream.qqmusic.qq.com/',
            ],
          );
          final uri = await provider.streamUri(
            _credential(1),
            _songMid,
            AccountOperation(),
          );
          expect(uri.scheme, 'https');
          expect(uri.host, 'isure.stream.qqmusic.qq.com');
          expect(uri.path, '/$_standardFile');
          expect(uri.queryParameters['uin'], '');
        }
      },
    );

    test('preserves the issued standard MP3 source filename', () async {
      const source = 'M500001TestMedia01.mp3';
      final provider = _withGrant(
        (rpc) => _grant({
          'purl':
              '$_standardFile?guid=${rpc.params['guid']}&vkey=$_vkey&uin=&fromtag=66&src=$source',
        }),
      );
      final uri = await provider.streamUri(
        _credential(1),
        _songMid,
        AccountOperation(),
      );
      expect(uri.path, '/$_standardFile');
      expect(uri.query, endsWith('&uin=&fromtag=66&src=$source'));
    });

    test('binds a large WeChat music ID to the grant and signed URI', () async {
      const wechatId = '9007199254740993';
      final provider = _provider(
        1,
        (rpc) {
          if (rpc.method == 'get_song_detail_yqq') return _metadata();
          final guid = _expectGrant(rpc, id: wechatId);
          return _grant({
            'purl': '$_standardFile?guid=$guid&vkey=$_vkey&uin=$wechatId',
          });
        },
        sessions: const {_key: wechatId},
        profile: const {
          'info': {
            'str_musicid': wechatId,
            'nick': '本人',
            'encrypt_uin': _owner,
          },
        },
      );
      final uri = await provider.streamUri(
        _credential(1, id: wechatId),
        _songMid,
        AccountOperation(),
      );
      expect(uri.queryParameters['uin'], wechatId);
    });

    test('distinguishes an unavailable address from an explicit purchase or preview restriction', () async {
      for (final missing in <Map<String, Object?>>[
        {'result': 104003},
        {'subcode': 1},
        {'purl': ''},
        {'purl': null},
        {'pneed': 1, 'pneedbuy': null},
      ]) {
        final QrStreamProvider provider = _withGrant((_) => _grant(missing));
        await expectLater(
          provider.streamUri(_credential(1), _songMid, AccountOperation()),
          throwsA(same(qrStreamAddressMissing)),
        );
      }
      final QrStreamProvider noSip = _withGrant((_) => _grant({}, sip: []));
      await expectLater(
        noSip.streamUri(_credential(1), _songMid, AccountOperation()),
        throwsA(same(qrStreamAddressMissing)),
      );
      for (final denial in <Map<String, Object?>>[
        {'pneed': 1, 'pneedbuy': 1},
        {'pneed': 0, 'pneedbuy': 1},
        {'opi30surl': '$_standardFile?vkey=$_vkey'},
        {'preview': 1},
      ]) {
        final QrStreamProvider provider = _withGrant((_) => _grant(denial));
        await expectLater(
          provider.streamUri(_credential(1), _songMid, AccountOperation()),
          throwsA(same(qrStreamNotAuthorized)),
        );
      }
      for (final protected in <Map<String, Object?>>[
        {'drm': true},
        {'ekey': 'fixture-drm-key'},
      ]) {
        final QrStreamProvider provider = _withGrant((_) => _grant(protected));
        await expectLater(
          provider.streamUri(_credential(1), _songMid, AccountOperation()),
          throwsA(same(qrStreamUnsafeMedia)),
        );
      }
    });

    test('rejects an untrusted base, path, query or song in signed-looking responses', () async {
      for (final purl in [
        'http://dl.stream.qqmusic.qq.com/$_standardFile?vkey=$_vkey',
        '$_cdn.attacker.test/$_standardFile?vkey=$_vkey',
        '$_cdn:444/$_standardFile?vkey=$_vkey',
        '$_cdn@attacker.test/$_standardFile?vkey=$_vkey',
        '//dl.stream.qqmusic.qq.com/$_standardFile?vkey=$_vkey',
        '$_cdn/unused/../$_standardFile?vkey=$_vkey',
        '$_cdn/%2e%2e/$_standardFile?vkey=$_vkey',
        'M500OtherMedia.mp3?vkey=$_vkey',
        '$_legacyFile?vkey=$_vkey',
        'R400$_mediaMid.m4a?vkey=$_vkey',
        'M500$_mediaMid.mflac?vkey=$_vkey',
        '$_standardFile?guid=1234567890',
        '$_standardFile?vkey=wrong-key',
        '$_standardFile?vkey=$_vkey&vkey=duplicate',
        '$_standardFile?vkey=$_vkey&uin=123',
        '$_standardFile?vkey=$_vkey&end=30',
        '$_standardFile?vkey=$_vkey&src=plain',
        '$_standardFile?vkey=$_vkey&src=M500001TestMedia01.mp3&src=M500001TestMedia01.mp3',
        '$_standardFile?vkey=$_vkey&src=M500001TestMedia01%2Emp3',
        '$_standardFile?vkey=$_vkey&src=https://unknown.test/M500001TestMedia01.mp3',
        '$_standardFile?vkey=$_vkey&src=RS02m001TestMedia01.mp3',
        '$_standardFile?vkey=$_vkey#fragment',
      ]) {
        await _expectInvalidGrant(_withGrant((_) => _grant({'purl': purl})));
      }
      for (final field in <Map<String, Object?>>[
        {'filename': 'M500WrongMedia.mp3'},
        {'songmid': 'OtherSong'},
        {'result': 'OK'},
      ]) {
        await _expectInvalidGrant(_withGrant((_) => _grant(field)));
      }
      await _expectInvalidGrant(
        _withGrant(
          (_) => _grant(
            {},
            sip: [
              'http://dl.stream.qqmusic.qq.com/',
              'https://unknown.stream.qqmusic.qq.com/',
              '$_cdn/not-a-root',
            ],
          ),
        ),
      );
    });

    test('discards a grant that arrives after cancellation', () async {
      final pending = Completer<Map<String, Object?>>();
      final requested = Completer<void>();
      final provider = _withGrant((_) {
        requested.complete();
        return pending.future;
      });
      final op = AccountOperation();
      final result = expectLater(
        provider.streamUri(_credential(1), _songMid, op),
        _throwsCode(AccountErrorCode.cancelled),
      );
      await requested.future;
      op.cancel();
      pending.complete(_grant({}));
      await result;
    });
  });

  group('library pagination', () {
    for (final (playlistId, tid, dir) in [
      (null, 0, 201),
      ('4020:8', 4020, 8),
      ('5201', 5201, 0),
    ]) {
      test('reads all 246 tracks in ${playlistId ?? 'likes'}', () async {
        const total = 246;
        final offsets = <int>[];
        final provider = _provider(1, (rpc) {
          final offset = rpc.params['song_begin'] as int;
          _expectDetails(rpc, tid: tid, dir: dir, offset: offset, limit: 100);
          expect(rpc.params['enc_host_uin'], dir == 0 ? '' : _owner);
          offsets.add(offset);
          // The service can return a short page while more results exist.
          final count = switch (offset) {
            0 => 100,
            100 => 72,
            172 => 74,
            _ => fail('unexpected offset $offset'),
          };
          return {
            'songlist': List.generate(count, (index) => _track(offset + index)),
            'total_song_num': total,
            'hasmore': offset + count < total ? 1 : 0,
          };
        });
        var offset = 0;
        final tracks = <AccountItem>[];
        do {
          final page = playlistId == null
              ? await provider.likes(
                  _credential(1),
                  offset,
                  100,
                  AccountOperation(),
                )
              : await provider.page(
                  _credential(1),
                  playlistId,
                  offset,
                  100,
                  AccountOperation(),
                );
          tracks.addAll(page.items);
          offset = page.nextOffset ?? -1;
        } while (offset >= 0);
        expect(offsets, [0, 100, 172]);
        expect(
          tracks.map((item) => item.id),
          List.generate(total, (i) => 'TestMid$i'),
        );
        expect(tracks.first.coverUrl, isNull);
      });
    }

    test(
      'reads all created and favorites across boundaries and short pages',
      () async {
        const own = 125;
        const favorites = 180;
        var createdReads = 0;
        final offsets = <int>[];
        final provider = _provider(2, (rpc) {
          if (rpc.method == 'GetPlaylistByUin') {
            expect(rpc.params, {'uin': _id});
            createdReads++;
            return _createdPlaylists(own);
          }
          expect(rpc.method, 'GetPlaylistFavInfo_v2');
          expect(rpc.params['uin'], _owner);
          final offset = rpc.params['offset'] as int;
          offsets.add(offset);
          expect(rpc.params['size'], offset == 0 ? 15 : 20);
          final count = offset == 0 || offset == 170 ? 10 : 20;
          return {
            ..._favoritePlaylists(offset, count, favorites),
            'hide': true,
          };
        });
        var offset = 0;
        final ids = <String>[];
        do {
          final page = await provider.page(
            _credential(2),
            null,
            offset,
            20,
            AccountOperation(),
          );
          ids.addAll(page.items.map((item) => item.id));
          offset = page.nextOffset ?? -1;
        } while (offset >= 0);
        expect(createdReads, 1);
        expect(offsets, [0, 10, 30, 50, 70, 90, 110, 130, 150, 170]);
        expect(ids, [
          ...List.generate(own, (i) => '${2000 + i}:${300 + i}'),
          ...List.generate(favorites, (i) => '${4000 + i}'),
        ]);
      },
    );

    test(
      'refreshes and keeps only the current authorization snapshot',
      () async {
        const renewedKey = 'fixture-renewed-key';
        const otherId = '8420066';
        var reads = 0;
        final provider = _provider(
          1,
          (rpc) {
            expect(rpc.method, 'GetPlaylistByUin');
            expect(rpc.params, {'uin': rpc.comm['uin']});
            return _createdPlaylists(5, firstId: 2000 + 10 * reads++);
          },
          sessions: {_key: _id, renewedKey: _id, 'fixture-other-key': otherId},
        );
        final first = _credential(1);
        final renewed = _credential(1, key: renewedKey);
        final other = _credential(1, id: otherId, key: 'fixture-other-key');

        Future<String> read(String credential, int offset) async {
          final page = await provider.page(
            credential,
            null,
            offset,
            1,
            AccountOperation(),
          );
          return page.items.single.id;
        }

        expect(await read(first, 3), '2003:303');
        expect(await read(first, 1), '2001:301');
        expect(await read(first, 0), '2010:300');
        expect(await read(first, 2), '2012:302');
        expect(await read(renewed, 2), '2022:302');
        expect(await read(other, 2), '2032:302');
        expect(await read(renewed, 2), '2042:302');
        provider.clearLibraryCache();
        expect(await read(renewed, 2), '2052:302');
        expect(reads, 6);
      },
    );

    test('a cleared in-flight catalog cannot replace a new one', () async {
      final pending = Completer<Map<String, Object?>>();
      final requested = Completer<void>();
      var reads = 0;
      final provider = _provider(1, (rpc) {
        expect(rpc.method, 'GetPlaylistByUin');
        if (++reads == 1) {
          requested.complete();
          return pending.future;
        }
        return _createdPlaylists(5, firstId: 3000);
      });
      final credential = _credential(1);
      final stale = expectLater(
        provider.page(credential, null, 0, 1, AccountOperation()),
        _throwsCode(AccountErrorCode.cancelled),
      );
      await requested.future;
      provider.clearLibraryCache();
      final current = await provider.page(
        credential,
        null,
        3,
        1,
        AccountOperation(),
      );
      expect(current.items.single.id, '3003:303');
      pending.complete(_createdPlaylists(5));
      await stale;
      final retry = await provider.page(
        credential,
        null,
        1,
        1,
        AccountOperation(),
      );
      expect(retry.items.single.id, '3001:301');
      expect(reads, 2);
    });

    test('controller disable and logout release the catalog', () async {
      const platform = AccountPlatform.qq;
      final credential = _credential(1);
      String? stored = credential;
      var reads = 0;
      final provider = _provider(1, (rpc) {
        expect(rpc.method, 'GetPlaylistByUin');
        return _createdPlaylists(5, firstId: 2000 + 10 * reads++);
      });

      final root = await Directory.systemTemp.createTemp('xl-qq-playlists-');
      addTearDown(() => root.delete(recursive: true));
      final settings = File('${root.path}/accounts-v1/qq.json');
      await settings.create(recursive: true);
      await settings.writeAsString(
        jsonEncode({
          'version': 1,
          'installed': true,
          'enabled': true,
          'linked': true,
        }),
      );
      final controller = AccountController.withDependencies(
        root: root,
        qrProviders: {platform: provider},
        nativeCall: (method, args) async {
          expect(args['provider'], platform.name);
          return switch (method) {
            'secretRead' => stored,
            'secretDelete' => stored = null,
            'webClear' => null,
            _ => fail('unexpected native method $method'),
          };
        },
      );
      addTearDown(controller.dispose);

      await controller.recheckQrLogin(platform);
      final first = await controller.playlists(platform, offset: 2, limit: 1);
      expect(first.items.single.id, '2002:302');
      await controller.setEnabled(platform, false);
      await controller.setEnabled(platform, true);
      await controller.recheckQrLogin(platform);
      final restored = await controller.playlists(
        platform,
        offset: 2,
        limit: 1,
      );
      expect(restored.items.single.id, '2012:302');

      await controller.logout(platform);
      expect(stored, isNull);
      final readAfterLogout = await provider.page(
        credential,
        null,
        2,
        1,
        AccountOperation(),
      );
      expect(readAfterLogout.items.single.id, '2022:302');
      expect(reads, 3);
    });

    test(
      'surfaces an incomplete playlist result and reloads on retry',
      () async {
        var reads = 0;
        final provider = _provider(1, (rpc) {
          expect(rpc.method, 'GetPlaylistByUin');
          if (++reads == 1) {
            return {..._createdPlaylists(2), 'bFinish': false, 'total': 120};
          }
          return _createdPlaylists(5);
        });
        await expectLater(
          provider.page(_credential(1), null, 1, 1, AccountOperation()),
          _throwsCode(AccountErrorCode.invalidResponse),
        );
        final retry = await provider.page(
          _credential(1),
          null,
          1,
          1,
          AccountOperation(),
        );
        expect(retry.items.single.id, '2001:301');
        expect(reads, 2);
      },
    );

    test('does not report a missing upstream detail page as the end', () async {
      final provider = _provider(1, (rpc) {
        _expectDetails(rpc, tid: 5201, offset: 100, limit: 100);
        return {'songlist': [], 'songlist_size': 0, 'total_song_num': 203};
      });
      await expectLater(
        provider.page(_credential(1), '5201', 100, 100, AccountOperation()),
        _throwsCode(AccountErrorCode.invalidResponse),
      );
    });

    test(
      'resumes favorites in order and drops the snapshot on auth failure',
      () async {
        final pending = Completer<Map<String, Object?>>();
        final requested = Completer<void>();
        final offsets = <int>[];
        var createdReads = 0;
        var ownerReads = 0;
        final provider = _provider(1, (rpc) {
          switch (rpc.method) {
            case 'GetPlaylistByUin':
              createdReads++;
              return _createdPlaylists(2);
            case 'GetLoginUserInfo':
              ownerReads++;
              return {
                'info': {'str_musicid': _id, 'encrypt_uin': _owner},
              };
            case 'GetPlaylistFavInfo_v2':
              expect(rpc.params['uin'], _owner);
              final offset = rpc.params['offset'] as int;
              offsets.add(offset);
              if (offsets.length == 2) {
                requested.complete();
                return pending.future;
              }
              return switch (offsets.length) {
                3 => {'subcode': 104604},
                5 => {'subcode': 1000},
                _ => _favoritePlaylists(offset, 1, 3),
              };
            default:
              fail('unexpected RPC ${rpc.method}');
          }
        }, profile: null);
        final credential = _credential(1, owner: '');
        Future<AccountPage> read(int offset, [AccountOperation? op]) => provider
            .page(credential, null, offset, 1, op ?? AccountOperation());

        final first = await read(2);
        expect(first.items.single.id, '4000');
        expect(first.nextOffset, 3);
        final op = AccountOperation();
        final interrupted = expectLater(
          read(3, op),
          _throwsCode(AccountErrorCode.cancelled),
        );
        await requested.future;
        op.cancel();
        await interrupted;
        await expectLater(read(3), _throwsCode(AccountErrorCode.rateLimited));
        final retry = await read(3);
        expect(retry.items.single.id, '4001');
        expect(retry.nextOffset, 4);
        pending.complete(_favoritePlaylists(1, 1, 3));
        expect(createdReads, 1);
        expect(ownerReads, 1);

        await expectLater(read(4), _throwsCode(AccountErrorCode.unauthorized));
        final relinked = await read(4);
        expect(relinked.items.single.id, '4002');
        expect(relinked.nextOffset, isNull);
        expect(createdReads, 2);
        expect(ownerReads, 2);
        expect(offsets, [0, 1, 1, 1, 2, 2]);
      },
    );
  });
}

String _credential(
  int type, {
  String owner = _owner,
  String id = _id,
  String key = _key,
}) => jsonEncode({
  'v': 1,
  'id': id,
  'key': key,
  'type': type,
  'encryptedUin': owner,
  'expiresAt': null,
});

Matcher _throwsCode(AccountErrorCode code) => throwsA(
  isA<AccountException>()
      .having((error) => error.code, 'code', code)
      .having(
        (error) => error.message,
        'message',
        allOf(isNot(contains(_key)), isNot(contains(_vkey))),
      ),
);

typedef _Rpc = ({
  String method,
  String module,
  Map<String, dynamic> params,
  Map<String, dynamic> comm,
});
typedef _Reply = FutureOr<Map<String, Object?>> Function(_Rpc rpc);

QqQrProvider _provider(
  int type,
  _Reply reply, {
  Map<String, Object?>? profile = const {
    'info': {'str_musicid': _id, 'nick': '本人', 'encrypt_uin': _owner},
  },
  Map<String, String> sessions = const {_key: _id},
  List<String>? dispatch,
}) => QqQrProvider(
  transport: (request, _) async {
    expect(request.uri, Uri.https('u.y.qq.com', '/cgi-bin/musicu.fcg'));
    expect(request.method, 'POST');
    final body = jsonDecode(utf8.decode(request.body!)) as Map<String, dynamic>;
    final call = body['req_0'] as Map<String, dynamic>;
    final comm = body['comm'] as Map<String, dynamic>;
    const keyPrefix = 'qqmusic_key=';
    final cookie = request.headers['cookie']!
        .split('; ')
        .singleWhere((part) => part.startsWith(keyPrefix));
    final id = sessions[cookie.substring(keyPrefix.length)];
    expect(id, isNotNull);
    expect(comm['uin'], id);
    expect(comm['tmeLoginType'], '$type');
    final method = call['method'] as String;
    if (method == 'CgiGetVkey') {
      final params = call['param'] as Map<String, dynamic>;
      final cookies = request.headers['cookie']!.split('; ');
      expect(cookies, contains('tmeLoginType=$type'));
      expect(
        cookies.where((cookie) => cookie.startsWith('wxuin=')),
        type == 1 ? ['wxuin=$id'] : isEmpty,
      );
      expect(request.headers['cache-control'], 'no-cache, no-store');
      expect(body['req'], {
        'module': 'CDN.SrfCdnDispatchServer',
        'method': 'GetCdnDispatch',
        'param': {'guid': params['guid'], 'calltype': 0, 'userip': ''},
      });
    }
    final data = method == 'GetLoginUserInfo' && profile != null
        ? profile
        : await reply((
            method: method,
            module: call['module'] as String,
            params: call['param'] as Map<String, dynamic>,
            comm: comm,
          ));
    return QrResponse(
      200,
      utf8.encode(
        jsonEncode({
          'code': 0,
          if (method == 'CgiGetVkey' && dispatch != null)
            'req': {
              'code': 0,
              'data': {'retcode': 0, 'sip': dispatch},
            },
          'req_0': {'code': 0, 'data': data},
        }),
      ),
    );
  },
);

Map<String, Object?> _createdPlaylists(int count, {int firstId = 2000}) => {
  'total': count,
  'bFinish': true,
  'v_playlist': List.generate(
    count,
    (i) => {'tid': firstId + i, 'dirId': 300 + i, 'dirName': '自建 $i'},
  ),
};

Map<String, Object?> _favoritePlaylists(int offset, int count, int total) => {
  'v_list': List.generate(
    count,
    (i) => {'dissid': 4000 + offset + i, 'title': '收藏 ${offset + i}'},
  ),
  'total': total,
  'hasmore': offset + count < total ? '1' : '0',
};

int get _now => DateTime.now().millisecondsSinceEpoch ~/ 1000;

Map<String, Object?> _dailyCard({String id = '51001', int? time}) => {
  'subtype': '510',
  'id': id,
  'time': time ?? _now,
};

Map<String, Object?> _feed(List<Map<String, Object?>> cards) => {
  'v_shelf': [
    {
      'v_niche': [
        {'v_card': cards},
      ],
    },
  ],
};

Map<String, Object?> _track(int index, {String? album}) => {
  'mid': 'TestMid$index',
  'name': '曲目 $index',
  'album': {'mid': album ?? 'not/a/mid'},
};

void _expectDetails(
  _Rpc rpc, {
  required int tid,
  int dir = 0,
  required int offset,
  required int limit,
}) {
  expect(rpc.method, 'CgiGetDiss');
  expect(rpc.module, 'music.srfDissInfo.DissInfo');
  expect(rpc.params['disstid'], tid);
  expect(rpc.params['dirid'], dir);
  expect(rpc.params['song_begin'], offset);
  expect(rpc.params['song_num'], limit);
}

Map<String, Object?> _metadata({
  String mid = _songMid,
  int id = 123,
  String mediaMid = _mediaMid,
}) => {
  'track_info': {
    'mid': mid,
    'id': id,
    'type': 0,
    'file': {'media_mid': mediaMid},
  },
};

String _expectGrant(_Rpc rpc, {String id = _id}) {
  expect(rpc.method, 'CgiGetVkey');
  expect(rpc.module, 'vkey.GetVkeyServer');
  expect(rpc.comm['authst'], _key);
  expect(rpc.params['songmid'], [_songMid]);
  expect(rpc.params['songtype'], [0]);
  expect(rpc.params['filename'], [_standardFile]);
  expect(rpc.params['uin'], id);
  expect(rpc.params['loginflag'], 1);
  expect(rpc.params['platform'], '20');
  expect(rpc.params['guid'], matches(r'^\d{10}$'));
  return rpc.params['guid'] as String;
}

Map<String, Object?> _grant(
  Map<String, Object?> fields, {
  List<String> sip = const ['$_cdn/'],
}) => {
  'sip': sip,
  'midurlinfo': [
    {
      'songmid': _songMid,
      'filename': _standardFile,
      'result': 0,
      'subcode': 0,
      'pneed': 0,
      'pneedbuy': 0,
      'purl': '$_standardFile?vkey=$_vkey',
      'vkey': _vkey,
      ...fields,
    },
  ],
};

QrStreamProvider _withGrant(_Reply grant) => _provider(1, (rpc) {
  if (rpc.method == 'get_song_detail_yqq') return _metadata();
  _expectGrant(rpc);
  return grant(rpc);
});

Future<void> _expectInvalidGrant(QrStreamProvider provider) => expectLater(
  provider.streamUri(_credential(1), _songMid, AccountOperation()),
  _throwsCode(AccountErrorCode.invalidResponse),
);
