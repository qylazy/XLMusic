import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _key = 'fixture-key+/=';
const _credential = '{"MUSIC_U":"fixture-account","__csrf":"fixture-csrf"}';
const _account = {
  'code': 200,
  'account': {'id': 123},
  'profile': {'userId': '123', 'nickname': '我的账号'},
};

void main() {
  test(
    'creates an official challenge and maps every documented QR status',
    () async {
      final transport = _Fixture([
        _json(
          {'code': 200, 'unikey': _key},
          cookies: {'NMTID': 'ticket-device', 'MUSIC_A': 'guest'},
        ),
        _json(
          {'code': 801, 'message': '等待扫码'},
          cookies: {'NMTID': 'updated-device', 'MUSIC_U': 'unconfirmed'},
        ),
        _json(
          {'code': 802, 'message': '授权中'},
          cookies: {'__csrf': 'ticket-csrf', 'MUSIC_U': 'unconfirmed'},
        ),
        _json({'code': 800}),
      ]);
      final provider = NeteaseQrProvider(transport: transport.send);
      final op = AccountOperation();
      final challenge = await provider.start(provider.methods.keys.single, op);
      final data = Uri.parse(challenge.data!);
      expect(data.scheme, 'https');
      expect(data.host, 'music.163.com');
      expect(data.path, '/login');
      expect(data.queryParameters, {'codekey': _key});
      expect(challenge.image, isNull);
      expect(challenge.interval, const Duration(seconds: 2));
      expect(challenge.ttl, const Duration(seconds: 120));
      for (final phase in [QrPhase.waiting, QrPhase.scanned, QrPhase.expired]) {
        final result = await provider.poll(challenge, op);
        expect(result.phase, phase);
        expect(result.credential, isNull);
      }
      expect(transport.paths, [
        '/weapi/login/qrcode/unikey',
        ...List.filled(3, '/weapi/login/qrcode/client/login'),
      ]);
      expect(transport.requests.map((request) => request.headers['Cookie']), [
        null,
        'NMTID=ticket-device',
        'NMTID=updated-device',
        'NMTID=updated-device; __csrf=ticket-csrf',
      ]);
    },
  );

  test('reuses the ticket session after a transient error and isolates new QR codes', () async {
    final transport = _Fixture([
      _json({'code': 200, 'unikey': _key}, cookies: {'NMTID': 'first-device'}),
      _json(
        {'code': 200, 'unikey': 'other-key'},
        cookies: {'NMTID': 'other-device'},
      ),
      const QrResponse(503, []),
      _json({'code': 801}, cookies: {'NMTID': ''}),
      _json({'code': 802}),
      _json({'code': 801}),
    ]);
    final provider = NeteaseQrProvider(transport: transport.send);
    final method = provider.methods.keys.single;
    final firstOp = AccountOperation();
    final otherOp = AccountOperation();
    final first = await provider.start(method, firstOp);
    final other = await provider.start(method, otherOp);
    expect(Uri.parse(first.data!).queryParameters['codekey'], _key);
    expect(Uri.parse(other.data!).queryParameters['codekey'], 'other-key');
    await expectLater(
      provider.poll(first, firstOp),
      throwsA(_error(AccountErrorCode.network)),
    );
    expect((await provider.poll(other, otherOp)).phase, QrPhase.waiting);
    expect((await provider.poll(first, firstOp)).phase, QrPhase.scanned);
    expect((await provider.poll(other, otherOp)).phase, QrPhase.waiting);
    expect(transport.requests.map((request) => request.headers['Cookie']), [
      null,
      null,
      'NMTID=first-device',
      'NMTID=other-device',
      'NMTID=first-device',
      null,
    ]);
  });

  test(
    'returns a credential from confirmed response cookies and verifies self',
    () async {
      final transport = _Fixture([
        _json(
          {'code': 200, 'unikey': _key},
          cookies: {'NMTID': 'ticket-device'},
        ),
        _json(
          {'code': 802},
          cookies: {'MUSIC_U': 'early-account', '__csrf': 'anonymous-csrf'},
        ),
        _json(
          {'code': 803, 'message': '授权登陆成功', 'cookie': 'MUSIC_U=wrong-source'},
          cookies: const {
            'MUSIC_U': 'fixture-account',
            '__csrf': 'fixture-csrf',
            'NMTID': 'new-device',
            'unused': 'unused',
          },
        ),
        _json(_account),
      ]);
      final provider = NeteaseQrProvider(transport: transport.send);
      final op = AccountOperation();
      final challenge = await provider.start(provider.methods.keys.single, op);
      final scanned = await provider.poll(challenge, op);
      expect(scanned.phase, QrPhase.scanned);
      expect(scanned.credential, isNull);
      final poll = await provider.poll(challenge, op);
      expect(poll.phase, QrPhase.confirmed);
      expect(jsonDecode(poll.credential!), jsonDecode(_credential));
      final profile = await provider.profile(poll.credential!, op);
      expect(profile.id, '123');
      expect(profile.name, '我的账号');
      expect(transport.paths.last, '/weapi/nuser/account/get');
      expect(
        transport.requests.last.headers['Cookie'],
        'MUSIC_U=fixture-account; __csrf=fixture-csrf',
      );
      expect(transport.requests.last.uri.query, isEmpty);
    },
  );

  test(
    'rejects a claimed confirmation without a safe account cookie',
    () async {
      for (final cookies in <Map<String, String>>[
        {'MUSIC_A': 'anonymous'},
        {'MUSIC_U': ''},
        {'MUSIC_U': 'ignored\r\nHeader: other'},
        {'MUSIC_U': 'one; MUSIC_A=two'},
        {'MUSIC_U': 'fixture-account', '__csrf': 'first\nnext'},
      ]) {
        final transport = _Fixture([
          _json({'code': 200, 'unikey': _key}),
          _json({'code': 802}, cookies: {'MUSIC_U': 'earlier-poll'}),
          _json({'code': 803, 'cookie': 'MUSIC_U=malicious'}, cookies: cookies),
        ]);
        final provider = NeteaseQrProvider(transport: transport.send);
        final op = AccountOperation();
        final challenge = await provider.start(
          provider.methods.keys.single,
          op,
        );
        expect((await provider.poll(challenge, op)).credential, isNull);
        await expectLater(
          provider.poll(challenge, op),
          throwsA(
            _error(AccountErrorCode.invalidResponse).having(
              (error) => error.message,
              'message',
              contains('已确认扫码，但未返回有效登录凭据'),
            ),
          ),
        );
      }
    },
  );

  test(
    'rejects unsupported methods and sessions without making a request',
    () async {
      final transport = _Fixture([]);
      final provider = NeteaseQrProvider(transport: transport.send);
      await expectLater(
        provider.start('unsupported', AccountOperation()),
        throwsA(_error(AccountErrorCode.unsupported)),
      );
      await expectLater(
        provider.poll(QrChallenge(session: Object()), AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
      expect(transport.requests, isEmpty);
    },
  );

  test('rejects anonymous and mismatched profiles', () async {
    final transport = _Fixture([
      _json({'code': 200, 'account': null, 'profile': null}),
      _json({'code': 200, 'account': null, 'profile': null}),
      _json({
        'code': 200,
        'account': {'id': 123, 'anonimousUser': true},
        'profile': {'userId': 123, 'nickname': 'Guest'},
      }),
      _json({
        'code': 200,
        'account': {'id': 123},
        'profile': {'userId': 456, 'nickname': 'Other'},
      }),
      _json({'code': 200, 'profile': _account['profile']}),
      _json({'code': 302}),
      _json({'code': 8821, 'message': 'sensitive payload'}),
    ]);
    final provider = NeteaseQrProvider(transport: transport.send);
    for (final code in [
      AccountErrorCode.unauthorized,
      AccountErrorCode.unauthorized,
      AccountErrorCode.invalidResponse,
      AccountErrorCode.invalidResponse,
      AccountErrorCode.unauthorized,
      AccountErrorCode.forbidden,
    ]) {
      await expectLater(
        provider.profile(_credential, AccountOperation()),
        throwsA(_error(code)),
      );
    }
    expect(transport.paths, [
      '/weapi/nuser/account/get',
      '/weapi/w/nuser/account/get',
      ...List.filled(5, '/weapi/nuser/account/get'),
    ]);
  });

  test(
    'verifies the same credential through the compatible login status route',
    () async {
      final transport = _Fixture([
        _json({'code': 200, 'account': null, 'profile': null}),
        _json(_account),
        const QrResponse(404, []),
        _json({
          'code': 200,
          'account': {'id': 123},
          'profile': {'userId': 456, 'nickname': 'Other'},
        }),
      ]);
      final provider = NeteaseQrProvider(transport: transport.send);
      final profile = await provider.profile(_credential, AccountOperation());
      expect((profile.id, profile.name), ('123', '我的账号'));
      await expectLater(
        provider.profile(_credential, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      expect(transport.paths, [
        '/weapi/nuser/account/get',
        '/weapi/w/nuser/account/get',
        '/weapi/nuser/account/get',
        '/weapi/w/nuser/account/get',
      ]);
      for (final request in transport.requests) {
        expect(
          request.headers['Cookie'],
          'MUSIC_U=fixture-account; __csrf=fixture-csrf',
        );
      }
    },
  );

  test(
    'rejects corrupt or injected credentials and invalid pagination locally',
    () async {
      final transport = _Fixture([]);
      final provider = NeteaseQrProvider(transport: transport.send);
      for (final credential in [
        'MUSIC_U=legacy',
        '{"MUSIC_U":""}',
        '{"MUSIC_U":"token","MUSIC_A":"anonymous"}',
        jsonEncode({'MUSIC_U': 'token\n'}),
        jsonEncode({'MUSIC_U': 'token', 'NMTID': 'anonymous-device'}),
      ]) {
        await expectLater(
          provider.profile(credential, AccountOperation()),
          throwsA(_error(AccountErrorCode.unauthorized)),
        );
      }
      for (final (id, offset, limit) in [
        ('7?bad=1', 0, 20),
        ('7', -1, 20),
        ('7', 2147483647, 2),
        (null, 0, 0),
        (null, 0, 51),
      ]) {
        await expectLater(
          provider.page(_credential, id, offset, limit, AccountOperation()),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
      }
      expect(transport.requests, isEmpty);
    },
  );

  test(
    'partial playlists retain valid entries and advance by raw row count',
    () async {
      final transport = _Fixture([
        _json(_account),
        _json({
          'code': 200,
          'playlist': [
            null,
            {'id': 7, 'name': 'test'},
            {'id': 8, 'name': ' '},
          ],
          'more': true,
        }),
        _json(_account),
        _json({
          'code': 200,
          'playlist': [
            {'name': 'missing id'},
          ],
          'more': false,
        }),
      ]);
      final provider = NeteaseQrProvider(transport: transport.send);
      final op = AccountOperation();
      final page = await provider.page(_credential, null, 0, 3, op);
      expect(page.items.single.id, '7');
      expect(page.nextOffset, 3);
      await expectLater(
        provider.page(_credential, null, 3, 3, op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
    },
  );

  test('pages the verified account playlist collection', () async {
    final transport = _Fixture([
      _json(_account),
      _json({
        'code': 200,
        'playlist': [
          {
            'id': 7,
            'name': '自建歌单',
            'creator': {'nickname': '我的账号'},
          },
        ],
        'more': true,
      }),
      _json(_account),
      _json({
        'code': 200,
        'playlist': [
          {
            'id': '8',
            'name': '收藏歌单',
            'creator': {'nickname': '其他用户'},
          },
        ],
        'more': false,
      }),
    ]);
    final provider = NeteaseQrProvider(transport: transport.send);
    final op = AccountOperation();
    final first = await provider.page(_credential, null, 10, 2, op);
    expect(first.items.single.id, '7');
    expect(first.items.single.name, '自建歌单');
    expect(first.items.single.subtitle, '我的账号');
    expect(
      first.items.single.sourceUrl,
      Uri.https('music.163.com', '/playlist', {'id': '7'}),
    );
    expect(first.nextOffset, 11);
    final last = await provider.page(
      _credential,
      null,
      first.nextOffset!,
      2,
      op,
    );
    expect(last.items.single.id, '8');
    expect(last.nextOffset, isNull);
    expect(transport.paths, [
      '/weapi/nuser/account/get',
      '/weapi/user/playlist',
      '/weapi/nuser/account/get',
      '/weapi/user/playlist',
    ]);
  });

  test(
    'pages ordered track IDs, keeping repeated positions and final boundaries',
    () async {
      final detail = _playlistDetails([10, 20, 30, 20, 40]);
      final transport = _Fixture([
        _json(_account),
        detail,
        _json({
          'code': 200,
          'songs': [_song(30), _song(20)],
        }),
        _json(_account),
        detail,
        _json({
          'code': 200,
          'songs': [_song(40)],
        }),
        _json(_account),
        detail,
      ]);
      final provider = NeteaseQrProvider(transport: transport.send);
      final op = AccountOperation();
      final first = await provider.page(_credential, '7', 1, 3, op);
      expect(first.items.map((item) => item.id), ['20', '30', '20']);
      expect(first.items.first.name, '曲目 20');
      expect(first.items.first.subtitle, '第一位、第二位');
      expect(
        first.items.first.sourceUrl,
        Uri.https('music.163.com', '/song', {'id': '20'}),
      );
      expect(first.nextOffset, 4);
      final last = await provider.page(
        _credential,
        '7',
        first.nextOffset!,
        3,
        op,
      );
      expect(last.items.single.id, '40');
      expect(last.nextOffset, isNull);
      final empty = await provider.page(_credential, '7', 5, 3, op);
      expect(empty.items, isEmpty);
      expect(empty.nextOffset, isNull);
      expect(transport.paths, [
        '/weapi/nuser/account/get',
        '/weapi/v6/playlist/detail',
        '/weapi/v3/song/detail',
        '/weapi/nuser/account/get',
        '/weapi/v6/playlist/detail',
        '/weapi/v3/song/detail',
        '/weapi/nuser/account/get',
        '/weapi/v6/playlist/detail',
      ]);
    },
  );

  test('validates the account before reading any collection', () async {
    final transport = _Fixture([
      const QrResponse(401, []),
      const QrResponse(401, []),
    ]);
    final provider = NeteaseQrProvider(transport: transport.send);
    for (final id in [null, '7']) {
      await expectLater(
        provider.page(_credential, id, 0, 20, AccountOperation()),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
    }
    expect(transport.paths, List.filled(2, '/weapi/nuser/account/get'));
  });

  test('rejects inconsistent page shapes and missing song metadata', () async {
    for (final (id, responses) in [
      (
        null,
        [
          _json({'code': 200, 'playlist': [], 'more': true}),
        ],
      ),
      (
        '7',
        [
          _playlistDetails([10], count: 2),
        ],
      ),
      (
        '7',
        [
          _playlistDetails([10], id: 8),
        ],
      ),
      (
        '7',
        [
          _playlistDetails([10, 20]),
          _json({
            'code': 200,
            'songs': [_song(10)],
          }),
        ],
      ),
      (
        '7',
        [
          _playlistDetails([10]),
          _json({
            'code': 200,
            'songs': [_song(99)],
          }),
        ],
      ),
    ]) {
      final transport = _Fixture([_json(_account), ...responses]);
      final provider = NeteaseQrProvider(transport: transport.send);
      await expectLater(
        provider.page(_credential, id, 0, 20, AccountOperation()),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
    }
  });

  test(
    'reports unknown QR states and malformed or blocked responses safely',
    () async {
      final transport = _Fixture([
        _json({'code': 200, 'unikey': _key}),
        _json({'code': 804, 'message': 'sensitive payload'}),
        _json({'code': 412, 'message': 'sensitive payload'}),
        const QrResponse(
          302,
          [],
          headers: {
            'location': ['https://example.invalid/'],
          },
        ),
        const QrResponse(
          429,
          [],
          headers: {
            'retry-after': ['3'],
          },
        ),
        const QrResponse(200, [255]),
        _json({'code': 200, 'unikey': 'bad\n'}),
      ]);
      final provider = NeteaseQrProvider(transport: transport.send);
      final op = AccountOperation();
      final method = provider.methods.keys.single;
      final challenge = await provider.start(method, op);
      await expectLater(
        provider.poll(challenge, op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      await expectLater(
        provider.poll(challenge, op),
        throwsA(_error(AccountErrorCode.forbidden)),
      );
      await expectLater(
        provider.start(method, op),
        throwsA(_error(AccountErrorCode.forbidden)),
      );
      await expectLater(
        provider.start(method, op),
        throwsA(
          _error(AccountErrorCode.rateLimited).having(
            (e) => e.retryAfter,
            'retryAfter',
            const Duration(seconds: 3),
          ),
        ),
      );
      await expectLater(
        provider.start(method, op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      await expectLater(
        provider.start(method, op),
        throwsA(_error(AccountErrorCode.invalidResponse)),
      );
      expect(transport.requests.length, 7);
    },
  );

  test(
    'distinguishes a platform security check from a throttled poll',
    () async {
      final transport = _Fixture([
        _json({'code': 200, 'unikey': _key}),
        _json({'code': -462, 'message': 'sensitive payload'}),
        QrResponse(
          200,
          utf8.encode('{"code":429}'),
          headers: const {
            'retry-after': ['4'],
          },
        ),
      ]);
      final provider = NeteaseQrProvider(transport: transport.send);
      final op = AccountOperation();
      final challenge = await provider.start('app', op);
      await expectLater(
        provider.poll(challenge, op),
        throwsA(
          _error(AccountErrorCode.forbidden)
              .having((error) => error.message, 'message', contains('要求安全验证')),
        ),
      );
      await expectLater(
        provider.poll(challenge, op),
        throwsA(
          _error(AccountErrorCode.rateLimited).having(
            (error) => error.retryAfter,
            'retryAfter',
            const Duration(seconds: 4),
          ),
        ),
      );
    },
  );

  test(
    'redacts transport failures and propagates cancellation during a request',
    () async {
      final network = NeteaseQrProvider(
        transport: (_, _) async {
          throw const SocketException('sensitive payload');
        },
      );
      await expectLater(
        network.start(network.methods.keys.single, AccountOperation()),
        throwsA(_error(AccountErrorCode.network)),
      );
      final pending = Completer<QrResponse>();
      final provider = NeteaseQrProvider(transport: (_, _) => pending.future);
      final op = AccountOperation();
      final result = provider.start(provider.methods.keys.single, op);
      final failure = expectLater(result, throwsA(same(accountCancelled)));
      op.cancel();
      await failure;
      pending.complete(_json({'code': 200, 'unikey': _key}));
    },
  );
}

final class _Fixture {
  _Fixture(this.responses);

  final List<QrResponse> responses;
  final requests = <QrRequest>[];
  List<String> get paths =>
      requests.map((request) => request.uri.path).toList();

  Future<QrResponse> send(QrRequest request, AccountOperation op) async {
    op.check();
    expect(request.uri.scheme, 'https');
    expect(request.uri.host, 'music.163.com');
    expect(request.uri.port, 443);
    expect(request.uri.query, isEmpty);
    expect(request.method, 'POST');
    expect(request.headers['Cache-Control'], 'no-cache, no-store');
    final form = Uri.splitQueryString(utf8.decode(request.body!));
    expect(form.keys, unorderedEquals(['params', 'encSecKey']));
    expect(base64Decode(form['params']!).length % 16, 0);
    expect(form['encSecKey'], matches(r'^[a-f0-9]{256}$'));
    requests.add(request);
    return responses[requests.length - 1];
  }
}

QrResponse _json(
  Map<String, Object?> value, {
  Map<String, String> cookies = const {},
}) => QrResponse(200, utf8.encode(jsonEncode(value)), cookies: cookies);

QrResponse _playlistDetails(List<int> ids, {int id = 7, int? count}) => _json({
  'code': 200,
  'playlist': {
    'id': id,
    'trackCount': count ?? ids.length,
    'trackIds': [
      for (final id in ids) {'id': id},
    ],
    'tracks': [_song(10)],
  },
});

Map<String, Object?> _song(int id) => {
  'id': id,
  'name': '曲目 $id',
  'ar': [
    {'name': '第一位'},
    {'name': '第二位'},
  ],
};

TypeMatcher<AccountException> _error(AccountErrorCode code) =>
    isA<AccountException>()
        .having((error) => error.code, 'code', code)
        .having(
          (error) => error.toString(),
          'message',
          isNot(contains('sensitive payload')),
        );
