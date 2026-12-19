import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/cloud_library.dart';

const _credential = '{"MUSIC_U":"synthetic-a","__csrf":"one"}';
const _otherCredential = '{"MUSIC_U":"synthetic-a","__csrf":"two"}';
const _profile = '/weapi/nuser/account/get';
const _directory = '/weapi/user/playlist';
const _detail = '/weapi/v6/playlist/detail';
const _songs = '/weapi/v3/song/detail';

void main() {
  test(
    'reads 251 likes in order with one identity, directory and ID lookup',
    () async {
      final service = _Service();
      const platform = AccountPlatform.netease;
      const source = (platform: platform, web: false);
      const section = CloudSection.favorites;
      String? secret;
      final accounts = AccountController.withDependencies(
        qrProviders: {platform: service.provider},
        nativeCall: (method, args) async {
          if (method == 'secretRead') return secret;
          if (method == 'secretWrite') return secret = args['value'] as String;
          fail('Unexpected native call $method');
        },
      );
      addTearDown(accounts.dispose);
      accounts.addListener(() {
        if (accounts.qrLogin(platform)?.phase == QrPhase.waiting) {
          accounts.requestQrCheck(platform);
        }
      });
      await accounts.install(platform);
      await accounts.setEnabled(platform, true);
      await accounts.login(platform);
      expect(accounts.state(platform).profile?.id, '123');
      service.paths.clear();

      final library = CloudLibrary(accounts);
      addTearDown(library.dispose);
      await library.loadAll(section, source);
      final page = library.page(section, source);
      expect(page.error, isNull);
      expect(page.hasMore, isFalse);
      expect(
        page.items.map((item) => item.id),
        List.generate(251, (i) => '${i + 100}'),
      );
      expect(service.paths, [
        _profile,
        _directory,
        _directory,
        _detail,
        ...List.filled(13, _songs),
      ]);
      expect(service.directoryOffsets, [0, 1]);
      expect(service.requestedSongs.map((batch) => batch.length), [
        ...List.filled(12, 20),
        11,
      ]);
    },
  );

  test(
    'refresh reloads the liked ID and order while continuation preserves it',
    () async {
      final service = _Service();
      final first = await service.likes(0);
      service.firstId = 1000;
      service.likedId = '9';
      expect(_ids(await service.likes(first.nextOffset!)).first, '120');

      final refreshed = await service.likes(0);
      expect(_ids(refreshed).first, '1000');
      expect(_ids(await service.likes(refreshed.nextOffset!)).first, '1020');
      expect(service.detailIds, ['7', '9']);
    },
  );

  test(
    'keeps oversized playlists readable with bounded snapshot storage',
    () async {
      final service = _Service()..trackCount = 20001;
      final first = await service.likes(0);
      expect(_ids(first).first, '100');
      expect(_ids(await service.likes(first.nextOffset!)).first, '120');
      expect(service.detailIds, ['7', '7']);
    },
  );

  test(
    'a credential change, playlist change or offset gap starts a new read',
    () async {
      final service = _Service();
      final first = await service.likes(0);
      service.ownerId = 124;
      service.firstId = 1000;
      final changed = await service.likes(
        first.nextOffset!,
        credential: _otherCredential,
      );
      expect(_ids(changed).first, '1020');
      expect(service.directoryOwners, ['123', '123', '124', '124']);

      service.firstId = 2000;
      final tracks = await service.provider.page(
        _otherCredential,
        '8',
        changed.nextOffset!,
        20,
        AccountOperation(),
      );
      expect(_ids(tracks).first, '2040');
      final jumped = await service.provider.page(
        _otherCredential,
        '8',
        75,
        20,
        AccountOperation(),
      );
      expect(_ids(jumped).first, '2075');
      final continued = await service.provider.page(
        _otherCredential,
        '8',
        jumped.nextOffset!,
        20,
        AccountOperation(),
      );
      expect(_ids(continued).first, '2095');
      expect(service.detailIds, ['7', '7', '8', '8']);
    },
  );

  test(
    'a verified identity change invalidates even an unchanged credential',
    () async {
      final service = _Service();
      await service.likes(0);
      service.ownerId = 124;
      service.firstId = 1000;

      final owner = await service.provider.profile(
        _credential,
        AccountOperation(),
      );
      expect(owner.id, '124');
      expect(_ids(await service.likes(20)).first, '1020');
      expect(service.directoryOwners, ['123', '123', '124', '124']);
    },
  );

  test(
    'clear, cancellation and an unauthorized detail discard the traversal',
    () async {
      final service = _Service();
      final op = AccountOperation();
      await service.likes(0, op: op);
      op.cancel();

      service.firstId = 1000;
      expect(_ids(await service.likes(20)).first, '1020');
      service.provider.clearLibraryCache();

      service.firstId = 2000;
      expect(_ids(await service.likes(40)).first, '2040');
      service.songsStatus = 401;
      await expectLater(
        service.likes(60),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      expect(service.detailIds, ['7', '7', '7']);

      service.songsStatus = 200;
      service.firstId = 3000;
      expect(_ids(await service.likes(60)).first, '3060');
      expect(service.detailIds, ['7', '7', '7', '7']);
    },
  );

  test('a clear during song details prevents the response from restoring the snapshot', () async {
    final service = _Service();
    final reply = Completer<void>();
    final started = Completer<void>();
    service.beforeSongs = () {
      started.complete();
      return reply.future;
    };
    final stale = service.likes(0);
    await started.future;
    service.provider.clearLibraryCache();
    service.beforeSongs = null;
    reply.complete();
    expect(_ids(await stale).first, '100');

    service.firstId = 1000;
    expect(_ids(await service.likes(20)).first, '1020');
    expect(service.detailIds, ['7', '7']);
  });
}

Iterable<String> _ids(AccountPage page) => page.items.map((item) => item.id);

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

final class _Service {
  final paths = <String>[];
  final directoryOffsets = <int>[];
  final directoryOwners = <String>[];
  final detailIds = <String>[];
  final requestedSongs = <List<int>>[];
  final _random = Random(19);
  late final provider = NeteaseQrProvider.forTesting(_send, Random(19));

  int ownerId = 123;
  int firstId = 100;
  int trackCount = 251;
  String likedId = '7';
  int songsStatus = 200;
  Future<void> Function()? beforeSongs;

  Future<AccountPage> likes(
    int offset, {
    String credential = _credential,
    AccountOperation? op,
  }) => provider.likes(credential, offset, 20, op ?? AccountOperation());

  Future<QrResponse> _send(QrRequest request, AccountOperation op) async {
    expect(request.uri.host, 'music.163.com');
    final path = request.uri.path;
    paths.add(path);
    final payload = _decode(request, _random);
    switch (path) {
      case '/weapi/login/qrcode/unikey':
        return _json({'unikey': 'synthetic-key'});
      case '/weapi/login/qrcode/client/login':
        return QrResponse(
          200,
          utf8.encode('{"code":803}'),
          cookies: const {'MUSIC_U': 'synthetic-a', '__csrf': 'one'},
        );
      case _profile:
        return _json({
          'account': {'id': ownerId},
          'profile': {'userId': ownerId, 'nickname': '合成账号'},
        });
      case _directory:
        final offset = payload['offset'] as int;
        directoryOffsets.add(offset);
        directoryOwners.add(payload['uid'] as String);
        return _json({
          'playlist': [
            if (offset == 0)
              {'id': 6, 'specialType': 5, 'userId': 999}
            else
              {'id': likedId, 'specialType': 5, 'userId': ownerId},
          ],
          'more': offset == 0,
        });
      case _detail:
        detailIds.add(payload['id'] as String);
        return _json({
          'playlist': {
            'id': payload['id'],
            'trackCount': trackCount,
            'trackIds': [
              for (var i = 0; i < trackCount; i++) {'id': firstId + i},
            ],
          },
        });
      case _songs:
        final rows = jsonDecode(payload['c'] as String) as List;
        final ids = [for (final row in rows) row['id'] as int];
        requestedSongs.add(ids);
        await beforeSongs?.call();
        if (songsStatus != 200) return QrResponse(songsStatus, const []);
        return _json({
          'songs': [
            for (final id in ids.reversed)
              {'id': id, 'name': '合成曲目 $id', 'ar': []},
          ],
        });
      default:
        throw StateError('Unexpected request $path');
    }
  }
}

QrResponse _json(Map<String, Object?> data) =>
    QrResponse(200, utf8.encode(jsonEncode({'code': 200, ...data})));

Map<String, Object?> _decode(QrRequest request, Random random) {
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final key = List.generate(
    16,
    (_) => alphabet.codeUnitAt(random.nextInt(alphabet.length)),
  );
  final params = Uri.splitQueryString(utf8.decode(request.body!))['params']!;
  return jsonDecode(
    _decrypt(_decrypt(params, key), ascii.encode('0CoJUm6Qyw8W8jud')),
  ) as Map<String, Object?>;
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
