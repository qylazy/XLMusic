import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/accounts/soda_library.dart';

const _credentials = {
  'sessionid': 'offline-session',
  'sid_guard': 'offline%7Cguard',
};
const _mixId = '7990000000000000001';

void main() {
  test('reads the PC account playlist shape across opaque cursors', () async {
    const next = 'opaque+/=';
    final fixture = _Fixture({
      '': _json({
        'status_code': 0,
        'status_info': {'status_msg': ''},
        'playlists': [
          _playlist(_mixId, '我喜欢的音乐', count: 28),
          _playlist('7990000000000000002', '流行'),
        ],
        'cursor': next,
        'has_more': true,
        'total_num': 3,
      }),
      next: _json({
        'status_info': {'code': 0},
        'playlists': [_playlist('7990000000000000003', '爵士')],
        'cursor': next,
        'has_more': false,
      }),
    });

    final first = await fixture.read(limit: 2);
    final last = await fixture.read(offset: first.nextOffset!, limit: 2);
    expect(first.items.map((item) => item.name), ['我喜欢的音乐', '流行']);
    expect(first.items.first.subtitle, '28 首');
    expect(first.nextOffset, 2);
    expect(last.items.single.id, '7990000000000000003');
    expect(last.nextOffset, isNull);
    expect(fixture.cursors, ['', next, '', next]);
    for (final request in fixture.requests) {
      expect(request.method, 'GET');
      expect(request.uri.origin, 'https://api.qishui.com');
      expect(request.uri.path, '/luna/pc/me/playlist');
      expect(
        request.uri.queryParameters.keys,
        unorderedEquals(['aid', 'count', 'cursor']),
      );
      expect(request.uri.queryParameters['aid'], '386088');
      expect(request.uri.queryParameters['count'], '50');
      expect(request.uri.toString(), isNot(contains('offline')));
      expect(request.headers, {
        'accept': 'application/json',
        'cookie': 'sessionid=offline-session; sid_guard=offline%7Cguard',
      });
      expect(request.body, isNull);
    }
  });

  test('paginates detail resources using service cursors and visible track offsets', () async {
    final fixture = _Fixture({
      '': _json(
        {
          'status_code': '0',
          'playlist': _playlist(_mixId, '混合歌单', count: 1),
          'media_resources': [_track('7990000000000000010', '第一首'), _video],
          'next_cursor': 2,
          'has_more': true,
        },
        cookies: {'sessionid': 'untrusted-replacement'},
      ),
      '2': _json({
        'status_info': {'code': '0'},
        'playlist': _playlist(_mixId, '混合歌单', count: 1),
        'media_resources': [],
        'next_cursor': '50',
        'has_more': true,
      }),
      '50': _json({
        'playlist': _playlist(_mixId, '混合歌单', count: 1),
        'media_resources': [_track(7990000000000000012, '第二首', wrapped: false)],
        'next_cursor': '80',
      }),
      '80': _json({
        'playlist': _playlist(_mixId, '混合歌单', count: 1),
        'next_cursor': '80',
      }),
    });

    final first = await fixture.read(playlistId: _mixId, limit: 1);
    final second = await fixture.read(
      playlistId: _mixId,
      offset: first.nextOffset!,
      limit: 1,
    );
    expect(first.items.single.name, '第一首');
    expect(first.items.single.subtitle, '艺人甲、艺人乙');
    expect(first.items.single.sourceUrl, isNull);
    expect(first.nextOffset, 1);
    expect(second.items.single.id, '7990000000000000012');
    expect(second.nextOffset, isNull);
    expect(fixture.cursors, ['', '2', '50', '', '2', '50', '80']);
    for (final request in fixture.requests) {
      expect(request.uri.path, '/luna/pc/playlist/detail');
      expect(request.uri.queryParameters['playlist_id'], _mixId);
      expect(
        request.headers['cookie'],
        'sessionid=offline-session; sid_guard=offline%7Cguard',
      );
    }
  });

  test('follows an advancing PC cursor past 100 upstream pages', () async {
    final fixture = _Fixture({
      for (var page = 0; page <= 101; page++)
        (page == 0 ? '' : '$page'): _json({
          'playlists': [_playlist('${1000 + page}', '歌单 $page')],
          if (page == 0) 'total_num': 102,
          'has_more': page < 101,
          if (page < 101) 'cursor': '${page + 1}',
        }),
    });
    final last = await fixture.read(offset: 101, limit: 1);
    expect(last.items.single.id, '1101');
    expect(last.hasMore, isFalse);
    expect(fixture.cursors, [
      '',
      for (var page = 1; page <= 101; page++) '$page',
    ]);
  });

  test(
    'rejects an early terminal cursor when the directory is incomplete',
    () async {
      final fixture = _Fixture({
        '': _json({
          'playlists': [_playlist('1000', '第一份歌单')],
          'has_more': true,
          'cursor': 'next',
          'total_num': 3,
        }),
        'next': _json({
          'playlists': [_playlist('1001', '第二份歌单')],
          'has_more': false,
        }),
      });
      await expectLater(
        fixture.read(offset: 1, limit: 1),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
    },
  );

  test('accepts explicit empty collections and the identified zero-cursor empty detail', () async {
    final emptyList = _Fixture({
      '': _json({'status_code': 0, 'playlists': [], 'total_num': 0}),
    });
    final emptyDetail = _Fixture({
      '': _json({
        'status_info': {'status_msg': ''},
        'playlist': _playlist(_mixId, '抖音收藏的音乐'),
        'next_cursor': '0',
      }),
    });
    for (final page in [
      await emptyList.read(),
      await emptyDetail.read(playlistId: _mixId),
    ]) {
      expect(page.items, isEmpty);
      expect(page.hasMore, isFalse);
    }
  });

  test(
    'does not return an empty or partial success for malformed data',
    () async {
      final cases = <(String?, QrResponse)>[
        (null, const QrResponse(200, [])),
        (null, const QrResponse(200, [0xff])),
        (null, QrResponse(200, utf8.encode('<!doctype html>'))),
        (null, _json({'status_code': 0})),
        (null, _json({'status_code': 'n/a', 'playlists': []})),
        (null, _json({'status_code': 98765, 'playlists': []})),
        (null, _json({'playlists': [], 'total_num': 3})),
        (
          null,
          _json({
            'playlists': [_playlist(_mixId, '歌单'), {}],
          }),
        ),
        (null, _json({'playlists': [], 'has_more': 'false'})),
        (
          _mixId,
          _json({
            'playlist': _playlist(_mixId, '歌单', count: 2),
            'next_cursor': '0',
          }),
        ),
        (
          _mixId,
          _json({
            'playlist': _playlist(_mixId, '歌单', count: 2),
            'media_resources': [],
            'has_more': false,
          }),
        ),
        (
          _mixId,
          _json({'playlist': _playlist('2', '其他歌单'), 'media_resources': []}),
        ),
        (
          _mixId,
          _json({
            'playlist': _playlist(_mixId, '歌单'),
            'media_resources': [
              {'type': 'track', 'entity': {}},
            ],
          }),
        ),
      ];
      for (final (id, response) in cases) {
        final fixture = _Fixture({'': response});
        await expectLater(
          fixture.read(playlistId: id),
          throwsA(_error(AccountErrorCode.invalidResponse)),
        );
      }
    },
  );

  test('rejects missing, unsafe, repeated and cycling continuations', () async {
    for (final cursor in [null, '', '0', 'bad\ncursor', 'a' * 8193]) {
      final fixture = _Fixture({
        '': _json({'playlists': [], 'has_more': true, 'next_cursor': cursor}),
      });
      await expectLater(
        fixture.read(),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      expect(fixture.requests, hasLength(1));
    }
    for (final last in ['a', 'b']) {
      final fixture = _Fixture({
        '': _json({'playlists': [], 'has_more': true, 'next_cursor': 'a'}),
        'a': _json({'playlists': [], 'has_more': true, 'next_cursor': 'b'}),
        'b': _json({'playlists': [], 'has_more': true, 'next_cursor': last}),
      });
      await expectLater(
        fixture.read(),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      expect(fixture.cursors, ['', 'a', 'b']);
    }
  });

  test('surfaces a temporary failure while following a continuation', () async {
    final fixture = _Fixture({
      '': _json({
        'playlists': [_playlist(_mixId, '歌单')],
        'has_more': true,
        'next_cursor': 'next',
      }),
      'next': const QrResponse(503, []),
    });
    await expectLater(
      fixture.read(limit: 1),
      throwsA(_error(AccountErrorCode.network)),
    );
    expect(fixture.cursors, ['', 'next']);
  });

  test('classifies reauthorization, additional verification, temporary and item-only failures', () async {
    final cases = [
      (const QrResponse(401, []), AccountErrorCode.unauthorized, '重新授权'),
      (_json({'status_code': 1000016}), AccountErrorCode.unauthorized, '重新授权'),
      (_json({'status_code': 1000006}), AccountErrorCode.forbidden, '额外安全验证'),
      (
        _json({
          'status_info': {'code': '2046'},
        }, status: 401),
        AccountErrorCode.forbidden,
        '额外安全验证',
      ),
      (
        const QrResponse(
          403,
          [],
          headers: {
            'BdTuring-Verify': ['private-challenge'],
          },
        ),
        AccountErrorCode.forbidden,
        '额外安全验证',
      ),
      (
        const QrResponse(
          429,
          [],
          headers: {
            'Retry-After': ['15'],
          },
        ),
        AccountErrorCode.rateLimited,
        '过于频繁',
      ),
      (_json({'error_code': 7}), AccountErrorCode.rateLimited, '过于频繁'),
      (const QrResponse(408, []), AccountErrorCode.timeout, '超时'),
      (
        _json({'status_code': 1000016}, status: 503),
        AccountErrorCode.network,
        '暂时无法',
      ),
      (const QrResponse(404, []), AccountErrorCode.notFound, '该汽水音乐歌单'),
      (
        _json({
          'status_info': {'code': 404},
        }),
        AccountErrorCode.notFound,
        '该汽水音乐歌单',
      ),
      (const QrResponse(403, []), AccountErrorCode.forbidden, '拒绝读取此歌单'),
    ];
    for (final (response, code, message) in cases) {
      final fixture = _Fixture({'': response});
      var error = _error(code)
          .having((error) => error.message, 'message', contains(message));
      if (response.status == 429) {
        error = error.having(
          (error) => error.retryAfter,
          'retryAfter',
          const Duration(seconds: 15),
        );
      }
      await expectLater(fixture.read(playlistId: _mixId), throwsA(error));
    }
  });

  test(
    'rejects redirects without following Location or forwarding credentials',
    () async {
      for (final destination in [
        'https://api.qishui.com/other',
        'https://external.invalid/receive',
      ]) {
        final fixture = _Fixture({
          '': QrResponse(
            302,
            [],
            headers: {
              'location': [destination],
            },
          ),
        });
        await expectLater(
          fixture.read(),
          throwsA(
            _error(AccountErrorCode.invalidResponse)
                .having((error) => error.message, 'message', contains('重定向')),
          ),
        );
        expect(fixture.requests.single.uri.origin, 'https://api.qishui.com');
      }
    },
  );

  test(
    'rejects missing or illegal credentials and pagination before transport',
    () async {
      final fixture = _Fixture({});
      for (final cookies in <Map<String, String>>[
        {},
        {'sessionid_ss': ''},
        {'sid_guard': 'offline-session'},
        {'sessionid': ''},
        {'sessionid': 'a; sid_tt=other'},
        {'sessionid': 'a\r\nX-Header: injected'},
        {'sessionid': 'a\n'},
        {'sessionid': 'a b'},
        {'sessionid': 'a\\b'},
        {'sessionid': 'a' * 4097},
        {'sessionid': 'offline-session', 'sid_guard': 'a,b'},
        {'sessionid': 'offline-session', 'unrelated': 'offline-other'},
      ]) {
        await expectLater(
          fixture.read(cookies: cookies),
          throwsA(_error(AccountErrorCode.unauthorized)),
        );
      }
      for (final (offset, limit) in [
        (-1, 20),
        (0, 0),
        (0, 51),
        (2147483647, 1),
      ]) {
        await expectLater(
          fixture.read(offset: offset, limit: limit),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
      }
      for (final id in [
        '',
        '123\n',
        '12&cursor=1',
        'https://external.invalid/',
        '7' * 33,
      ]) {
        await expectLater(
          fixture.read(playlistId: id),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
      }
      expect(fixture.requests, isEmpty);
    },
  );

  test('redacts upstream error bodies and transport exceptions', () async {
    final fixture = _Fixture({
      '': _json({
        'status_code': 905,
        'status_info': {'status_msg': 'offline-session'},
      }),
    });
    await expectLater(
      fixture.read(),
      throwsA(
        _error(AccountErrorCode.invalidResponse).having(
          (error) => error.message,
          'message',
          isNot(contains('offline-session')),
        ),
      ),
    );
    await expectLater(
      readSodaLibrary(
        transport: (_, _) async =>
            throw const SocketException('offline-session'),
        cookies: _credentials,
        playlistId: null,
        offset: 0,
        limit: 10,
        op: AccountOperation(),
      ),
      throwsA(
        _error(AccountErrorCode.network).having(
          (error) => error.message,
          'message',
          isNot(contains('offline-session')),
        ),
      ),
    );
  });

  test('waits on the caller operation and stops transport pagination on cancellation', () async {
    final delayed = Completer<QrResponse>();
    final op = AccountOperation();
    var calls = 0;
    final pending = readSodaLibrary(
      transport: (_, operation) {
        expect(operation, same(op));
        calls++;
        return delayed.future;
      },
      cookies: _credentials,
      playlistId: null,
      offset: 0,
      limit: 20,
      op: op,
    );
    final cancelled = expectLater(pending, throwsA(same(accountCancelled)));
    op.cancel();
    await cancelled;
    delayed.complete(
      _json({'playlists': [], 'has_more': true, 'next_cursor': 'anything'}),
    );
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
  });
}

TypeMatcher<AccountException> _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

Map<String, Object?> _playlist(String id, String name, {int? count}) => {
  'id': id,
  'title': name,
  'type': 1,
  'count_tracks': ?count,
};

Map<String, Object?> _track(Object id, String name, {bool wrapped = true}) {
  final track = {
    'id': id,
    'name': name,
    'artists': [
      {'id': '10', 'name': '艺人甲'},
      {'id': '11', 'name': '艺人乙'},
    ],
  };
  return {
    'id': '29',
    'type': 'track',
    'entity': wrapped
        ? {
            'track_wrapper': {'track': track},
          }
        : {'track': track},
  };
}

const _video = {
  'id': '39',
  'type': 'ugc_video',
  'entity': {
    'video': {'id': '40'},
  },
};

QrResponse _json(
  Map<String, Object?> body, {
  int status = 200,
  Map<String, String> cookies = const {},
}) => QrResponse(status, utf8.encode(jsonEncode(body)), cookies: cookies);

final class _Fixture {
  _Fixture(this.responses);

  final Map<String, QrResponse> responses;
  final requests = <QrRequest>[];
  List<String> get cursors => requests
      .map((request) => request.uri.queryParameters['cursor']!)
      .toList();

  Future<AccountPage> read({
    String? playlistId,
    int offset = 0,
    int limit = 20,
    Map<String, String> cookies = _credentials,
  }) => readSodaLibrary(
    transport: (request, _) async {
      requests.add(request);
      final cursor = request.uri.queryParameters['cursor'];
      expect(responses, contains(cursor));
      return responses[cursor]!;
    },
    cookies: cookies,
    playlistId: playlistId,
    offset: offset,
    limit: limit,
    op: AccountOperation(),
  );
}
