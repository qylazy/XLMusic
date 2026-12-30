import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _credential = '{"MUSIC_U":"synthetic-session"}';
const _duration = 184050;
const _hash = '0123456789abcdef0123456789abcdef';
const _media = '/20261218090102/$_hash/jdyyaac/obj/test/12/$_hash.m4a';
const _url = 'https://m701.music.126.net$_media?vuutv=fixture%2B';
const _mp3Url =
    'https://m801.music.126.net/20261218090102/$_hash/jdymusic/obj/test/12/$_hash.mp3';
const _playerPath = '/weapi/song/enhance/player/url/v1';
const _outerPath = '/song/media/outer/url';
const _alternateUrl =
    'https://m801.music.126.net/20261218090203/ffffffffffffffffffffffffffffffff'
    '/ymusic/obj/alternate/34/$_hash.mp3?token=fixture%2B%2F%3D&extra=one&extra=two';
const _playbackPaths = [
  '/weapi/nuser/account/get',
  '/weapi/v3/song/detail',
  _playerPath,
];
const _profile = {
  'code': 200,
  'account': {'id': 67},
  'profile': {'userId': 67, 'nickname': '测试账号'},
};

void main() {
  test(
    'daily pages personalized songs with only validated 300px covers',
    () async {
      final requestPaths = <String>[];
      var firstFeed = true;
      final QrDailyProvider provider = NeteaseQrProvider(
        transport: (request, _) async {
          expect(request.headers['Cookie'], 'MUSIC_U=synthetic-session');
          requestPaths.add(request.uri.path);
          if (request.uri.path == '/weapi/nuser/account/get') {
            return _json(_profile);
          }
          expect(request.uri.path, '/weapi/v3/discovery/recommend/songs');
          if (!firstFeed) {
            return _json({
              'code': 200,
              'recommend': [_song(84)],
            });
          }
          firstFeed = false;
          return _json({
            'code': 200,
            'data': {
              'dailySongs': [
                _song(84, cover: 'http://p2.music.126.net/fixture=/200123.jpg'),
                _song(
                  89,
                  cover: 'https://p1.music.126.net.attacker.test/x/1.jpg',
                ),
              ],
            },
          });
        },
      );
      final first = await provider.daily(_credential, 0, 1, AccountOperation());
      expect(first.personalized, isTrue);
      expect(first.nextOffset, 1);
      expect(first.items.single.sourceUrl?.path, '/song');
      expect(
        first.items.single.coverUrl.toString(),
        'https://p2.music.126.net/fixture=/200123.jpg?param=300y300',
      );
      final last = await provider.daily(_credential, 1, 1, AccountOperation());
      expect(last.items.single.id, '89');
      expect(last.items.single.coverUrl, isNull);
      expect(last.nextOffset, isNull);

      (provider as QrLibraryCache).clearLibraryCache();
      await expectLater(
        provider.daily(_credential, 1, 1, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      expect(requestPaths, [
        '/weapi/nuser/account/get',
        '/weapi/v3/discovery/recommend/songs',
        '/weapi/nuser/account/get',
        '/weapi/nuser/account/get',
        '/weapi/v3/discovery/recommend/songs',
      ]);
    },
  );

  test('reads ordinary playlists, likes and track details past 100', () async {
    final provider = NeteaseQrProvider.forTesting((request, _) async {
      final body = _payload(request);
      switch (request.uri.path) {
        case '/weapi/nuser/account/get':
          return _json(_profile);
        case '/weapi/user/playlist':
          expect(body['uid'], '67');
          final offset = body['offset'] as int;
          final end = min(offset + (body['limit'] as int), 103);
          return _json({
            'code': 200,
            'more': end < 103,
            'playlist': [
              for (var i = offset; i < end; i++)
                {
                  'id': i + 500,
                  'name': '歌单 $i',
                  'userId': 67,
                  if (i == 102) 'specialType': 5,
                },
            ],
          });
        case '/weapi/v6/playlist/detail':
          expect(body['id'], '602');
          return _json({
            'code': 200,
            'playlist': {
              'id': 602,
              'trackCount': 103,
              'trackIds': [
                for (var id = 1; id <= 103; id++) {'id': id},
              ],
              'tracks': [_song(1)],
            },
          });
        case '/weapi/v3/song/detail':
          expect(jsonDecode(body['c'] as String), [
            {'id': 102},
            {'id': 103},
          ]);
          return _json({
            'code': 200,
            'privileges': [
              {'id': 103, 'st': -200, 'pl': 0},
            ],
            'songs': [
              _song(103),
              _song(102, cover: 'https://p1.music.126.net/fixture=/201234.jpg'),
            ],
          });
        default:
          fail('unexpected endpoint ${request.uri.path}');
      }
    }, _FixedEntropy());
    final op = AccountOperation();
    final lists = await provider.page(_credential, null, 101, 2, op);
    expect(lists.items.map((item) => item.id), ['601', '602']);
    expect(lists.nextOffset, isNull);
    for (final page in [
      await provider.likes(_credential, 101, 2, op),
      await provider.page(_credential, '602', 101, 2, op),
    ]) {
      expect(page.items.map((item) => item.id), ['102', '103']);
      expect(page.items.first.coverUrl?.query, 'param=300y300');
      expect(page.items.first.album, '专辑样本');
      expect(page.items.first.durationMs, _duration);
      expect(page.nextOffset, isNull);
    }
  });

  test(
    'adds and removes the same track in the verified owner likes playlist',
    () async {
      final writes = <String>[];
      final QrFavoriteProvider provider = NeteaseQrProvider.forTesting((
        request,
        _,
      ) async {
        final body = _payload(request);
        switch (request.uri.path) {
          case '/weapi/nuser/account/get':
            return _json(_profile);
          case '/weapi/user/playlist':
            expect(body['uid'], '67');
            return _json({
              'code': 200,
              'more': false,
              'playlist': [
                {
                  'id': 501,
                  'name': 'Other account',
                  'userId': 2,
                  'specialType': 5,
                },
                {
                  'id': 503,
                  'name': 'Own likes',
                  'userId': 67,
                  'specialType': 5,
                },
              ],
            });
          case '/weapi/playlist/manipulate/tracks':
            expect(request.uri.queryParameters['csrf_token'], 'fixture');
            expect(body, {
              'op': writes.isEmpty ? 'add' : 'del',
              'pid': 503,
              'trackIds': '[84]',
              'csrf_token': 'fixture',
            });
            writes.add(body['op'] as String);
            return _json({'code': writes.length == 1 ? 502 : 200});
          default:
            fail('Unexpected endpoint ${request.uri.path}');
        }
      }, _FixedEntropy());
      const credential = '{"MUSIC_U":"synthetic-session","__csrf":"fixture"}';
      await provider.setFavorite(credential, '84', true, AccountOperation());
      await provider.setFavorite(credential, '84', false, AccountOperation());
      expect(writes, ['add', 'del']);
    },
  );

  test('unavailable recording stops before requesting an audio URL', () async {
    final paths = <String>[];
    final provider = _playbackProvider(
      _stream,
      privilegeChanges: {'st': -200, 'pl': 0, 'plLevel': 'none'},
      paths: paths,
    );
    await expectLater(
      provider.streamUri(_credential, '84', AccountOperation()),
      throwsA(same(qrStreamVersionUnavailable)),
    );
    expect(paths, _playbackPaths.take(2));
  });

  test(
    'Android scopes os=android to initial and renewed playback grants',
    () async {
      final provider = _playbackProvider(_stream, system: 'android');
      await provider.streamUri(_credential, '84', AccountOperation());
      final mp3 = _playbackProvider(
        _standardMp3,
        requestedEncoding: 'mp3',
        system: 'android',
      );
      await mp3.standardMp3StreamUri(_credential, '84', AccountOperation());
    },
  );

  test('uses the authorized official standard stream with HTTPS', () async {
    for (final scheme in ['https', 'http']) {
      final paths = <String>[];
      final QrStreamProvider provider = _playbackProvider({
        ..._stream,
        'url': _url.replaceFirst('https', scheme),
      }, paths: paths);
      final uri = await provider.streamUri(
        _credential,
        '84',
        AccountOperation(),
      );
      expect(uri.toString(), _url);
      expect(paths, _playbackPaths);
    }
  });

  group('requests the highest authorized lossy level', () {
    const cases = <(String, Map<String, Object?>, String, int)>[
      ('below higher', {'pl': 191999}, 'standard', 128000),
      ('higher boundary', {'pl': 192000}, 'higher', 160001),
      ('below exhigh', {'pl': 319999}, 'higher', 192000),
      ('exhigh boundary', {'pl': 320000}, 'exhigh', 256004),
      (
        'lossless entitlement still caps at exhigh',
        {'pl': 999000, 'playMaxBr': 999000, 'playMaxBrLevel': 'lossless'},
        'exhigh',
        320000,
      ),
      (
        'playMaxBr caps the bitrate',
        {'pl': 320000, 'playMaxBr': 319999},
        'higher',
        160001,
      ),
      (
        'playMaxBrLevel caps the level',
        {'pl': 320000, 'playMaxBrLevel': 'higher'},
        'higher',
        160001,
      ),
      (
        'plLevel can impose a lower limit than playMaxBrLevel',
        {'pl': 320000, 'plLevel': 'standard', 'playMaxBrLevel': 'exhigh'},
        'standard',
        128000,
      ),
      (
        'maxBrLevel limits the available recording',
        {'pl': 999000, 'maxBrLevel': 'higher'},
        'higher',
        160001,
      ),
      (
        'higher maximums cannot override pl',
        {'pl': 64000, 'playMaxBr': 999000, 'playMaxBrLevel': 'hires'},
        'standard',
        64000,
      ),
    ];
    for (final (name, privilege, level, bitrate) in cases) {
      test(name, () async {
        final paths = <String>[];
        final provider = _playbackProvider(
          {..._stream, 'level': level, 'br': bitrate},
          privilegeChanges: privilege,
          requestedLevel: level,
          paths: paths,
        );
        final uri = await provider.streamUri(
          _credential,
          '84',
          AccountOperation(),
        );
        expect(uri.toString(), _url);
        expect(paths, _playbackPaths);
      });
    }
  });

  test('accepts an authorized lower level in the same response', () async {
    for (final downgraded in [
      {..._stream, 'level': 'higher', 'br': 160001},
      _standardMp3,
    ]) {
      final paths = <String>[];
      final provider = _playbackProvider(
        downgraded,
        privilegeChanges: {'pl': 320000},
        requestedLevel: 'exhigh',
        paths: paths,
      );
      final uri = await provider.streamUri(
        _credential,
        '84',
        AccountOperation(),
      );
      expect(uri.toString(), downgraded['url']);
      expect(paths, _playbackPaths);
    }
  });

  test(
    'accepts the observed AAC and MP3 duration drift for a full grant',
    () async {
      final paths = <String>[];
      final aac = _playbackProvider(
        {..._stream, 'level': 'exhigh', 'br': 256006, 'time': 152274},
        durationMs: 152317,
        privilegeChanges: {'pl': 320000},
        requestedLevel: 'exhigh',
        paths: paths,
      );
      final mp3 = _playbackProvider(
        {..._standardMp3, 'br': 128000, 'time': 152352},
        durationMs: 152317,
        privilegeChanges: {'pl': 320000},
        requestedEncoding: 'mp3',
        paths: paths,
      );

      final aacUri = await aac.streamUri(_credential, '84', AccountOperation());
      final mp3Uri = await mp3.standardMp3StreamUri(
        _credential,
        '84',
        AccountOperation(),
      );
      expect(aacUri.toString(), _url);
      expect(mp3Uri.toString(), _mp3Url);
      expect(paths, [..._playbackPaths, ..._playbackPaths]);
    },
  );

  test(
    'scopes the macOS player cookie to AAC and MP3 and preserves CSRF',
    () async {
      const csrf = 'synthetic-csrf';
      const credential = '{"MUSIC_U":"synthetic-session","__csrf":"$csrf"}';
      final paths = <String>[];
      final aac = _playbackProvider(_stream, csrf: csrf, paths: paths);
      final mp3 = _playbackProvider(
        _standardMp3,
        requestedEncoding: 'mp3',
        csrf: csrf,
        paths: paths,
        outerMedia: (_, _) async => _redirect([_alternateUrl]),
      );

      final preferred = await aac.streamUri(
        credential,
        '84',
        AccountOperation(),
      );
      final alternate = await mp3.alternateMp3StreamUri(
        credential,
        '84',
        AccountOperation(),
      );

      expect(preferred.toString(), _url);
      expect(alternate.toString(), _alternateUrl);
      expect(paths, [..._playbackPaths, ..._playbackPaths, _outerPath]);
    },
  );

  test(
    'negotiates standard MP3 and rechecks the same account and track',
    () async {
      final paths = <String>[];
      final QrStandardMp3StreamProvider provider = _playbackProvider(
        _standardMp3,
        privilegeChanges: {'pl': 320000},
        requestedEncoding: 'mp3',
        paths: paths,
      );
      final uri = await provider.standardMp3StreamUri(
        _credential,
        '84',
        AccountOperation(),
      );
      expect(uri.toString(), _mp3Url);
      expect(paths, _playbackPaths);
    },
  );

  test(
    'MP3 recovery stops when the current account loses track access',
    () async {
      final paths = <String>[];
      final QrStandardMp3StreamProvider provider = _playbackProvider(
        _standardMp3,
        privilegeChanges: {'pl': 0},
        requestedEncoding: 'mp3',
        paths: paths,
      );
      await expectLater(
        provider.standardMp3StreamUri(_credential, '84', AccountOperation()),
        throwsA(same(qrStreamNotAuthorized)),
      );
      expect(paths, _playbackPaths.take(2));
    },
  );

  test(
    'alternate MP3 reauthorizes before returning the signed location',
    () async {
      final paths = <String>[];
      final QrAlternateMp3StreamProvider provider = _playbackProvider(
        _standardMp3,
        requestedEncoding: 'mp3',
        paths: paths,
        outerMedia: (_, _) async => QrResponse(
          302,
          const [],
          headers: {
            'location': [_alternateUrl.replaceFirst('https:', 'http:')],
          },
        ),
      );
      final result = await provider.alternateMp3StreamUri(
        _credential,
        '84',
        AccountOperation(),
      );
      expect(result.toString(), _alternateUrl);
      expect(paths, [..._playbackPaths, _outerPath]);
    },
  );

  group('alternate MP3 is unavailable without a trusted redirect', () {
    final cases = {
      'missing Location': const QrResponse(302, []),
      'empty Location': _redirect(['']),
      'missing media': const QrResponse(404, []),
      'unavailable redirect': _redirect(['https://music.163.com/404']),
      'duplicate Location': _redirect([_alternateUrl, _alternateUrl]),
      'coalesced Location': _redirect(['$_alternateUrl,$_alternateUrl']),
      'unsupported redirect': _redirect([_alternateUrl], status: 307),
      'success without a redirect': _redirect([_alternateUrl], status: 200),
      'untrusted CDN': _redirect([
        _alternateUrl.replaceFirst(
          'music.126.net',
          'music.126.net.example.test',
        ),
      ]),
      'different file': _redirect([
        _alternateUrl.replaceFirst(
          '/$_hash.mp3',
          '/ffffffffffffffffffffffffffffffff.mp3',
        ),
      ]),
      'different format': _redirect([
        _alternateUrl.replaceFirst('.mp3', '.m4a'),
      ]),
      'unsigned URL': _redirect([
        'https://m801.music.126.net/ymusic/obj/alternate/34/$_hash.mp3',
      ]),
      'fragment': _redirect(['$_alternateUrl#preview']),
    };
    for (final MapEntry(key: name, value: response) in cases.entries) {
      test(name, () async {
        final paths = <String>[];
        final provider = _playbackProvider(
          _standardMp3,
          requestedEncoding: 'mp3',
          paths: paths,
          outerMedia: (_, _) async => response,
        );
        await expectLater(
          provider.alternateMp3StreamUri(_credential, '84', AccountOperation()),
          throwsA(same(qrStreamAddressMissing)),
        );
        expect(paths, [..._playbackPaths, _outerPath]);
      });
    }
  });

  test('alternate MP3 stops when the session or privileges are lost', () async {
    for (final (credential, profile, privilege, code, requestCount) in [
      ('{}', null, const <String, Object?>{}, AccountErrorCode.unauthorized, 0),
      (
        _credential,
        const QrResponse(401, []),
        const <String, Object?>{},
        AccountErrorCode.unauthorized,
        1,
      ),
      (_credential, null, {'st': -200}, AccountErrorCode.forbidden, 2),
      (_credential, null, {'pl': 0}, AccountErrorCode.forbidden, 2),
    ]) {
      final paths = <String>[];
      final provider = _playbackProvider(
        _standardMp3,
        profileFailure: profile,
        privilegeChanges: privilege,
        requestedEncoding: 'mp3',
        paths: paths,
      );
      await expectLater(
        provider.alternateMp3StreamUri(credential, '84', AccountOperation()),
        throwsA(_error(code)),
      );
      expect(paths, _playbackPaths.take(requestCount));
    }
  });

  test(
    'alternate MP3 discards a redirect that arrives after cancellation',
    () async {
      final outerStarted = Completer<void>();
      final pending = Completer<QrResponse>();
      final paths = <String>[];
      final op = AccountOperation();
      final provider = _playbackProvider(
        _standardMp3,
        requestedEncoding: 'mp3',
        paths: paths,
        outerMedia: (_, operation) {
          expect(operation, same(op));
          outerStarted.complete();
          return pending.future;
        },
      );
      final result = provider.alternateMp3StreamUri(_credential, '84', op);
      final cancelled = expectLater(result, throwsA(same(accountCancelled)));
      await outerStarted.future;
      op.cancel();
      await cancelled;
      pending.complete(_redirect([_alternateUrl]));
      expect(paths, [..._playbackPaths, _outerPath]);
    },
  );

  test('MP3 recovery preserves a player response rate limit', () async {
    final paths = <String>[];
    final QrStandardMp3StreamProvider provider = _playbackProvider(
      _standardMp3,
      requestedEncoding: 'mp3',
      playerFailure: QrResponse(
        200,
        utf8.encode(
          jsonEncode({
            'code': 200,
            'data': [
              {'id': 84, 'code': 429},
            ],
          }),
        ),
        headers: const {
          'retry-after': ['30'],
        },
      ),
      paths: paths,
    );
    await expectLater(
      provider.standardMp3StreamUri(_credential, '84', AccountOperation()),
      throwsA(
        isA<AccountException>()
            .having((error) => error.code, 'code', AccountErrorCode.rateLimited)
            .having(
              (error) => error.retryAfter,
              'retryAfter',
              const Duration(seconds: 30),
            ),
      ),
    );
    expect(paths, _playbackPaths);
  });

  group(
    'standard MP3 rejects unsuitable responses without another request',
    () {
      const cases = <(String, Map<String, Object?>, int, AccountException)>[
        ('AAC returned', _stream, 320000, qrStreamUnsafeMedia),
        ('MP3 with AAC URL', {'url': _url}, 320000, qrStreamUnsafeMedia),
        ('higher level', {'level': 'higher'}, 320000, qrStreamInvalidResponse),
        (
          'bitrate beyond nominal rounding',
          {'br': 128500},
          320000,
          qrStreamInvalidResponse,
        ),
        (
          'bitrate beyond account limit',
          {'br': 128003},
          127999,
          qrStreamInvalidResponse,
        ),
        (
          'preview',
          {
            'freeTrialInfo': {'start': 0, 'end': 30},
            'time': _duration + 35,
          },
          320000,
          qrStreamNotAuthorized,
        ),
        ('encrypted MP3', {'encryptType': 1}, 320000, qrStreamUnsafeMedia),
        (
          'incomplete duration',
          {'time': _duration - 101},
          320000,
          qrStreamInvalidResponse,
        ),
        ('invalid size', {'size': 0}, 320000, qrStreamInvalidResponse),
        ('different track', {'id': 85}, 320000, qrStreamInvalidResponse),
        ('no address', {'url': null}, 320000, qrStreamAddressMissing),
        ('empty address', {'url': ''}, 320000, qrStreamAddressMissing),
        (
          'explicit API denial',
          {'code': 403, 'url': null},
          320000,
          qrStreamNotAuthorized,
        ),
      ];
      for (final (name, changes, entitlement, error) in cases) {
        test(name, () async {
          final paths = <String>[];
          final provider = _playbackProvider(
            {..._standardMp3, ...changes},
            privilegeChanges: {'pl': entitlement},
            requestedEncoding: 'mp3',
            paths: paths,
          );
          await expectLater(
            provider.standardMp3StreamUri(
              _credential,
              '84',
              AccountOperation(),
            ),
            throwsA(same(error)),
          );
          expect(paths, _playbackPaths);
          paths.clear();
          await expectLater(
            provider.alternateMp3StreamUri(
              _credential,
              '84',
              AccountOperation(),
            ),
            throwsA(same(error)),
          );
          expect(paths, _playbackPaths);
        });
      }
    },
  );

  group('rejects an invalid or excessive stream level or bitrate', () {
    const cases = <(String, int, String, Map<String, Object?>)>[
      (
        'higher label exceeds standard request',
        191999,
        'standard',
        {'level': 'higher'},
      ),
      (
        'exhigh label exceeds higher request',
        319999,
        'higher',
        {'level': 'exhigh', 'br': 160001},
      ),
      (
        'lossless label exceeds exhigh request',
        999000,
        'exhigh',
        {'level': 'lossless', 'br': 256004},
      ),
      ('unknown response level', 320000, 'exhigh', {'level': 'unknown'}),
      (
        'bitrate exceeds selected exhigh level',
        999000,
        'exhigh',
        {'level': 'exhigh', 'br': 320001},
      ),
      (
        'bitrate exceeds returned higher level after downgrade',
        320000,
        'exhigh',
        {'level': 'higher', 'br': 192001},
      ),
      (
        'bitrate exceeds returned standard level after downgrade',
        320000,
        'exhigh',
        {'br': 128001},
      ),
      ('standard bitrate exceeds pl', 64000, 'standard', {'br': 64001}),
      ('zero bitrate', 320000, 'exhigh', {'level': 'exhigh', 'br': 0}),
    ];
    for (final (name, bitrate, requestedLevel, changes) in cases) {
      test(name, () async {
        final paths = <String>[];
        final provider = _playbackProvider(
          {..._stream, ...changes},
          privilegeChanges: {'pl': bitrate},
          requestedLevel: requestedLevel,
          paths: paths,
        );
        await expectLater(
          provider.streamUri(_credential, '84', AccountOperation()),
          throwsA(same(qrStreamInvalidResponse)),
        );
        expect(paths, _playbackPaths);
      });
    }
  });

  test('denied privileges stop before requesting playback', () async {
    for (final (changes, code) in [
      ({'pl': 0}, AccountErrorCode.forbidden),
      ({'st': -200}, AccountErrorCode.forbidden),
      ({'playMaxBr': 0}, AccountErrorCode.forbidden),
      ({'playMaxBrLevel': 'none'}, AccountErrorCode.forbidden),
      ({'plLevel': 'none'}, AccountErrorCode.forbidden),
      ({'playMaxBr': '320000'}, AccountErrorCode.invalidResponse),
      ({'playMaxBrLevel': 'unknown'}, AccountErrorCode.invalidResponse),
      ({'id': 79}, AccountErrorCode.invalidResponse),
    ]) {
      final paths = <String>[];
      final provider = _playbackProvider(
        _stream,
        privilegeChanges: changes,
        paths: paths,
      );
      await expectLater(
        provider.streamUri(_credential, '84', AccountOperation()),
        throwsA(_error(code)),
      );
      expect(paths, _playbackPaths.take(2));
    }
  });

  test('explicit playback denials never trigger another request', () async {
    for (final failure in [
      QrResponse(403, const []),
      _json({'code': 403}),
      _json({
        'code': 200,
        'data': [
          {..._stream, 'code': 403},
        ],
      }),
    ]) {
      final paths = <String>[];
      final provider = _playbackProvider(
        _stream,
        privilegeChanges: {'pl': 320000},
        requestedLevel: 'exhigh',
        playerFailure: failure,
        paths: paths,
      );
      await expectLater(
        provider.streamUri(_credential, '84', AccountOperation()),
        throwsA(_error(AccountErrorCode.forbidden)),
      );
      expect(paths, _playbackPaths);
    }
  });

  test(
    'accepts an authorized AAC grant from the NetEase yyaac directory',
    () async {
      final path = _media.replaceFirst('/jdyyaac/', '/yyaac/');
      final url = 'http://m7.music.126.net$path?vuutv=synthetic';
      final provider = _playbackProvider({..._stream, 'url': url});

      expect(
        await provider.streamUri(_credential, '84', AccountOperation()),
        Uri.parse('https://m7.music.126.net$path?vuutv=synthetic'),
      );
      await expectLater(
        _playbackProvider({
          ..._standardMp3,
          'url': 'https://m7.music.126.net${path.replaceFirst('.m4a', '.mp3')}',
        }).streamUri(_credential, '84', AccountOperation()),
        throwsA(_error(AccountErrorCode.forbidden)),
      );
    },
  );

  test('rejects wrong IDs, trials, encrypted files and unsafe CDN URLs', () async {
    for (final changes in <Map<String, Object?>>[
      {'id': 85},
      {
        'freeTrialInfo': {'start': 0, 'end': 30},
      },
      {
        'freeTrialPrivilege': {'listenType': 5},
      },
      {
        'freeTimeTrialPrivilege': {'userConsumable': true},
      },
      {'time': _duration - 101},
      {'time': _duration + 101},
      {'time': 0},
      {'time': 30000},
      {'encryptType': 1},
      {
        'drm': {'type': 'encrypted'},
      },
      {'encodeType': 'ncm'},
      {'md5': 'disagrees'},
      {'url': 'https://m701.music.126.net.evil.test$_media'},
      {'url': 'https://user@m701.music.126.net$_media'},
      {'url': 'https://m701.music.126.net:444$_media'},
      {'url': 'https://m701.music.126.net$_media#preview'},
      {
        'url':
            'https://m701.music.126.net${_media.replaceFirst('jdyyaac', 'jd-musicrep-ts')}',
      },
      {
        'url':
            'https://m701.music.126.net${_media.replaceFirst('/obj/', '/obj/../')}',
      },
    ]) {
      await expectLater(
        _playbackProvider(
          {..._stream, 'level': 'exhigh', 'br': 256004, ...changes},
          privilegeChanges: {'pl': 320000},
          requestedLevel: 'exhigh',
        ).streamUri(_credential, '84', AccountOperation()),
        throwsA(
          _error(
            changes.containsKey('id') || changes.containsKey('time')
                ? AccountErrorCode.invalidResponse
                : AccountErrorCode.forbidden,
          ),
        ),
      );
    }
  });
}

Map<String, Object?> _song(
  int id, {
  String? cover,
  int durationMs = _duration,
}) => {
  'id': id,
  'name': '歌曲 $id',
  'dt': durationMs,
  'ar': [
    {'name': '歌手'},
  ],
  'al': {'name': '专辑样本', 'picUrl': ?cover},
};

const _stream = {
  'id': 84,
  'code': 200,
  'url': _url,
  'type': 'm4a',
  'encodeType': 'aac',
  'level': 'standard',
  'br': 96000,
  'size': 2213456,
  'time': _duration,
  'expi': 1200,
  'md5': _hash,
  'freeTrialInfo': null,
  'freeTrialPrivilege': {'resConsumable': false, 'userConsumable': false},
};

final _standardMp3 = {
  ..._stream,
  'url': _mp3Url,
  'type': 'mp3',
  'encodeType': 'mp3',
  'br': 128003,
};

NeteaseQrProvider _playbackProvider(
  Map<String, Object?> stream, {
  int durationMs = _duration,
  Map<String, Object?> privilegeChanges = const {},
  String requestedLevel = 'standard',
  String requestedEncoding = 'aac',
  String csrf = '',
  QrResponse? profileFailure,
  QrResponse? playerFailure,
  QrTransport? outerMedia,
  String? system,
  List<String>? paths,
}) => NeteaseQrProvider.forTesting(
  (request, op) async {
    expect(request.uri.origin, 'https://music.163.com');
    final cookie =
        'MUSIC_U=synthetic-session${csrf.isEmpty ? '' : '; __csrf=$csrf'}';
    expect(request.headers['Cookie'], switch ((
      request.uri.path,
      system ?? Platform.operatingSystem,
    )) {
      (_playerPath, 'macos') => '$cookie; os=osx',
      (_playerPath, 'android') => '$cookie; os=android',
      _ => cookie,
    }, reason: request.uri.path);
    paths?.add(request.uri.path);
    switch (request.uri.path) {
      case '/weapi/nuser/account/get':
        expect(_payload(request), {'csrf_token': csrf});
        return profileFailure ?? _json(_profile);
      case '/weapi/v3/song/detail':
        final payload = _payload(request);
        expect(payload['csrf_token'], csrf);
        expect(jsonDecode(payload['c'] as String), [
          {'id': 84},
        ]);
        return _json({
          'code': 200,
          'songs': [_song(84, durationMs: durationMs)],
          'privileges': [
            {'id': 84, 'pl': 128000, 'st': 0, ...privilegeChanges},
          ],
        });
      case _playerPath:
        expect(_payload(request), {
          'ids': '[84]',
          'level': requestedLevel,
          'encodeType': requestedEncoding,
          'csrf_token': csrf,
        });
        return playerFailure ??
            _json({
              'code': 200,
              'data': [stream],
            });
      case _outerPath when outerMedia != null:
        expect(request.uri.queryParameters, {'id': '84.mp3'});
        expect(request.method, 'GET');
        expect(request.headers['Referer'], 'https://music.163.com/');
        expect(request.body, isNull);
        return outerMedia(request, op);
      default:
        fail('unexpected endpoint ${request.uri.path}');
    }
  },
  _FixedEntropy(),
  system: system,
);

QrResponse _redirect(List<String> locations, {int status = 302}) =>
    QrResponse(status, const [], headers: {'location': locations});

Map<String, Object?> _payload(QrRequest request) {
  Uint8List decrypt(String input, String key) {
    final cipher = PaddedBlockCipher('AES/CBC/PKCS7')
      ..init(
        false,
        PaddedBlockCipherParameters(
          ParametersWithIV(
            KeyParameter(ascii.encode(key)),
            ascii.encode('0102030405060708'),
          ),
          null,
        ),
      );
    return cipher.process(base64Decode(input));
  }

  final form = Uri.splitQueryString(utf8.decode(request.body!));
  final inner = ascii.decode(decrypt(form['params']!, 'AAAAAAAAAAAAAAAA'));
  return (jsonDecode(utf8.decode(decrypt(inner, '0CoJUm6Qyw8W8jud'))) as Map)
      .cast<String, Object?>();
}

final class _FixedEntropy implements Random {
  @override
  int nextInt(int max) => 0;

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;
}

QrResponse _json(Object body) => QrResponse(200, utf8.encode(jsonEncode(body)));

Matcher _error(AccountErrorCode code) => isA<AccountException>()
    .having((error) => error.code, 'code', code)
    .having((error) => error.toString(), 'message', isNot(contains('fixture')));
