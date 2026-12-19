import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';

const _account = '42';
const _likedId = '101';
const _profilePath = '/luna/pc/me';
const _directoryPath = '/luna/pc/me/playlist';
const _detailPath = '/luna/pc/playlist/detail';
const _recommendationsPath = '/luna/me/playlist/recommend';
const _session = 'sessionid=synthetic-session';
const _credential = '{"version":1,"id":"42","sessionid":"synthetic-session"}';

void main() {
  test(
    'likes resolves the verified owner and type on a later directory page',
    () async {
      final fixture = _Fixture((request, _) async {
        final query = request.uri.queryParameters;
        return switch ((request.uri.path, query['cursor'])) {
          (_profilePath, null) => _profile(),
          (_directoryPath, '') => _json({
            'playlists': [
              _playlist('102', type: 2, title: '我喜欢的音乐'),
              _playlist('103', owner: '7'),
              _playlist('104', type: 4),
            ],
            'next_cursor': 'private+/=',
            'has_more': true,
          }),
          (_directoryPath, 'private+/=') => _directory([_playlist(_likedId)]),
          (_detailPath, '') => _json({
            'playlist': _playlist(_likedId),
            'media_resources': [
              _track('201'),
              {'type': 'video'},
            ],
            'next_cursor': 'more',
            'has_more': true,
          }),
          (_detailPath, 'more') => _json({
            'media_resources': [_track('201'), _track('202')],
            'has_more': false,
          }),
          _ => throw StateError('Unexpected endpoint'),
        };
      });
      final QrLikesProvider provider = fixture.provider;
      final first = await provider.likes(_credential, 0, 1, fixture.op);
      final second = await provider.likes(
        _credential,
        first.nextOffset!,
        1,
        fixture.op,
      );

      expect(first.items.single.id, '201');
      expect(first.items.single.subtitle, '测试艺人');
      expect(first.nextOffset, 1);
      expect(first.personalized, isFalse);
      expect(second.items.single.id, '202');
      expect(second.nextOffset, isNull);
      expect(fixture.requests.map((request) => request.uri.path), [
        for (var page = 0; page < 2; page++) ...[
          _profilePath,
          _directoryPath,
          _directoryPath,
          _detailPath,
          _detailPath,
        ],
      ]);
      for (final request in fixture.requests.where(
        (request) => request.uri.path == _detailPath,
      )) {
        expect(request.uri.queryParameters['playlist_id'], _likedId);
      }
    },
  );

  test(
    'likes fails closed if the official marker is absent or ambiguous',
    () async {
      for (final (rows, code) in [
        (
          [
            {'id': '102', 'title': '我喜欢的音乐'},
            _playlist('103', type: '1'),
            _playlist('104', type: 1.0),
            _playlist('105', owner: '7'),
          ],
          AccountErrorCode.unsupported,
        ),
        (
          [_playlist(_likedId), _playlist('102')],
          AccountErrorCode.invalidResponse,
        ),
      ]) {
        final fixture = _Fixture((request, _) async {
          return request.uri.path == _profilePath
              ? _profile()
              : _directory(rows);
        });
        await expectLater(
          fixture.provider.likes(_credential, 0, 2, fixture.op),
          throwsA(_error(code)),
        );
        expect(fixture.requests.map((request) => request.uri.path), [
          _profilePath,
          _directoryPath,
        ]);
      }
    },
  );

  test(
    'likes accepts an empty identified list and rejects mismatched detail',
    () async {
      for (final (playlist, matches) in [
        (_playlist(_likedId), true),
        (_playlist(_likedId, owner: '7'), false),
        (_playlist(_likedId, type: 4), false),
        (_playlist('103'), false),
      ]) {
        final fixture = _Fixture((request, _) async {
          return switch (request.uri.path) {
            _profilePath => _profile(),
            _directoryPath => _directory([_playlist(_likedId)]),
            _detailPath => _json({'playlist': playlist, 'next_cursor': '0'}),
            _ => throw StateError('Unexpected endpoint'),
          };
        });
        final page = fixture.provider.likes(_credential, 0, 2, fixture.op);
        if (matches) {
          expect((await page).items, isEmpty);
        } else {
          await expectLater(
            page,
            throwsA(_error(AccountErrorCode.invalidResponse)),
          );
        }
      }
    },
  );

  test('recommendations use the signed-in endpoint and open through playlist detail', () async {
    final fixture = _Fixture((request, _) async {
      return switch (request.uri.path) {
        _profilePath => _profile(),
        _recommendationsPath => _directory([
          _playlist('106', owner: '7', title: '推荐甲'),
          _playlist('107', title: '推荐乙'),
        ]),
        _detailPath => _json({
          'playlist': _playlist('106', owner: '7'),
          'media_resources': [_track('206')],
          'has_more': false,
        }),
        _ => throw StateError('Unexpected endpoint'),
      };
    });
    final QrRecommendationsProvider provider = fixture.provider;
    final first = await provider.recommendations(_credential, 0, 1, fixture.op);
    final second = await provider.recommendations(
      _credential,
      first.nextOffset!,
      2,
      fixture.op,
    );
    final end = await provider.recommendations(_credential, 12, 2, fixture.op);
    expect(first.items.single.name, '推荐甲');
    expect(first.nextOffset, 1);
    expect(second.items.single.name, '推荐乙');
    expect(second.nextOffset, isNull);
    expect(end.items, isEmpty);
    expect(end.nextOffset, isNull);
    expect([
      first.personalized,
      second.personalized,
      end.personalized,
    ], everyElement(isTrue));
    final tracks = await fixture.provider.page(
      _credential,
      first.items.single.id,
      0,
      2,
      fixture.op,
    );
    expect(tracks.items.single.id, '206');
    expect(tracks.personalized, isFalse);
    final requests = fixture.requests.where(
      (request) => request.uri.path == _recommendationsPath,
    );
    expect(requests, hasLength(3));
    for (final request in requests) {
      expect(request.uri.queryParameters, {'aid': '386088'});
    }
    expect(fixture.requests.last.uri.queryParameters['playlist_id'], '106');
  });

  test(
    'discovery requires matching active account and valid paging before reads',
    () async {
      final fixture = _Fixture((_, _) async => _profile('7'));
      final operations = [
        fixture.provider.likes,
        fixture.provider.recommendations,
      ];
      for (final load in operations) {
        await expectLater(
          load(_credential, -1, 2, fixture.op),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
        await expectLater(
          load(_credential, 0, 51, fixture.op),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
        await expectLater(
          load(_credential, 0, 2, fixture.op),
          throwsA(_error(AccountErrorCode.unauthorized)),
        );
      }
      expect(fixture.requests.map((request) => request.uri.path), [
        _profilePath,
        _profilePath,
      ]);
    },
  );

  test('recommendations propagate platform verification, expiry, and malformed responses', () async {
    for (final (response, code) in [
      (_json({'status_code': 1000016}), AccountErrorCode.unauthorized),
      (
        const QrResponse(
          200,
          [],
          headers: {
            'bdturing-verify': ['verification-required'],
          },
        ),
        AccountErrorCode.forbidden,
      ),
      (
        const QrResponse(
          302,
          [],
          headers: {
            'location': ['https://example.test'],
          },
        ),
        AccountErrorCode.invalidResponse,
      ),
      (
        const QrResponse(
          429,
          [],
          headers: {
            'retry-after': ['15'],
          },
        ),
        AccountErrorCode.rateLimited,
      ),
      (_json({'status_code': 0}), AccountErrorCode.invalidResponse),
      (
        _directory([_playlist('106')], hasMore: true),
        AccountErrorCode.invalidResponse,
      ),
    ]) {
      final fixture = _Fixture(
        (request, _) async =>
            request.uri.path == _profilePath ? _profile() : response,
      );
      await expectLater(
        fixture.provider.recommendations(_credential, 0, 10, fixture.op),
        throwsA(_error(code)),
      );
      expect(fixture.requests.map((request) => request.uri.path), [
        _profilePath,
        _recommendationsPath,
      ]);
    }
  });

  test('cancelling during directory read prevents a detail request', () async {
    final started = Completer<void>();
    final directory = Completer<QrResponse>();
    final fixture = _Fixture((request, _) async {
      if (request.uri.path == _profilePath) return _profile();
      started.complete();
      return directory.future;
    });
    final result = fixture.provider.likes(_credential, 0, 10, fixture.op);
    final cancelled = expectLater(
      result,
      throwsA(_error(AccountErrorCode.cancelled)),
    );
    await started.future;
    fixture.op.cancel();
    await cancelled;
    directory.complete(_directory([_playlist(_likedId)]));
    await Future<void>.delayed(Duration.zero);
    expect(fixture.requests.map((request) => request.uri.path), [
      _profilePath,
      _directoryPath,
    ]);
  });
}

final class _Fixture {
  _Fixture(QrTransport respond) {
    provider = SodaQrProvider(
      transport: (request, operation) {
        expect(operation, same(op));
        expect(request.uri.origin, 'https://api.qishui.com');
        expect(request.uri.queryParameters['aid'], '386088');
        expect(request.uri.toString(), isNot(contains('synthetic-session')));
        expect(request.headers['cookie'], _session);
        expect(request.method, 'GET');
        expect(request.body, isNull);
        requests.add(request);
        return respond(request, operation);
      },
    );
  }

  late final SodaQrProvider provider;
  final op = AccountOperation();
  final requests = <QrRequest>[];
}

QrResponse _json(Object payload) =>
    QrResponse(200, utf8.encode(jsonEncode(payload)));

QrResponse _profile([String id = _account]) => _json({
  'status_code': 0,
  'my_info': {'id': id, 'nickname': '测试账号'},
});

QrResponse _directory(List<Object> playlists, {bool hasMore = false}) =>
    _json({'status_code': 0, 'playlists': playlists, 'has_more': hasMore});

Map<String, Object> _playlist(
  String id, {
  Object type = 1,
  String owner = _account,
  String title = '歌单',
}) => {
  'id': id,
  'type': type,
  'title': title,
  'owner': {'id': owner},
};

Map<String, Object> _track(String id) => {
  'type': 'track',
  'entity': {
    'track_wrapper': {
      'track': {
        'id': id,
        'name': '测试曲目',
        'artists': [
          {'name': '测试艺人'},
        ],
      },
    },
  },
};

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);
