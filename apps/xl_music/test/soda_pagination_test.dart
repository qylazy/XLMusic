import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';

const _credential = '{"version":1,"id":"42","sessionid":"synthetic-a"}';
const _otherCredential = '{"version":1,"id":"42","sessionid":"synthetic-b"}';
const _profile = '/luna/pc/me';
const _directory = '/luna/pc/me/playlist';
const _detail = '/luna/pc/playlist/detail';

void main() {
  test(
    'reads 251 unique likes in order without replaying upstream cursors',
    () async {
      final service = _Service();
      final found = <String>[];
      int? offset = 0;
      while (offset != null) {
        final page = await service.likes(offset);
        found.addAll(_ids(page));
        offset = page.nextOffset;
      }
      expect(found, List.generate(251, (i) => '${100 + i}'));
      expect(service.profiles, 13);
      expect(service.directoryCursors, ['', 'liked+/=']);
      expect(service.detailCursors, [
        '',
        for (var i = 1; i < 6; i++) 'page/$i+=',
      ]);
    },
  );

  test('refresh, credential replacement and clear restart the directory and detail', () async {
    final service = _Service();
    await service.likes(0);
    service.firstId = 1000;
    service.likedId = '102';
    expect(_ids(await service.likes(0)).first, '1000');
    expect(_ids(await service.likes(20)).first, '1020');

    service.firstId = 2000;
    expect(
      _ids(await service.likes(40, credential: _otherCredential)).first,
      '2040',
    );
    service.provider.clearLibraryCache();
    service.firstId = 3000;
    expect(
      _ids(await service.likes(60, credential: _otherCredential)).first,
      '3060',
    );
    expect(service.directoryCursors, [
      for (var i = 0; i < 4; i++) ...['', 'liked+/='],
    ]);
    expect(service.detailIds, ['101', '102', '102', '102', '102', '102']);
  });

  test(
    'does not return buffered likes if account verification fails',
    () async {
      final service = _Service();
      await service.likes(0);
      service.ownerId = '43';
      await expectLater(
        service.likes(20),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      expect(service.detailCursors, ['']);

      service.ownerId = '42';
      service.firstId = 1000;
      expect(_ids(await service.likes(20)).first, '1020');
      expect(service.detailCursors, ['', '']);
    },
  );

  test('cancelled continuation leaves no cursor to reuse', () async {
    final service = _Service();
    await service.likes(0);
    await service.likes(20);
    final started = Completer<void>();
    final reply = Completer<void>();
    service.beforeDetail = () {
      started.complete();
      return reply.future;
    };
    final op = AccountOperation();
    final result = service.likes(40, op: op);
    final cancelled = expectLater(
      result,
      throwsA(_error(AccountErrorCode.cancelled)),
    );
    await started.future;
    op.cancel();
    await cancelled;
    service.beforeDetail = null;
    reply.complete();

    service.firstId = 1000;
    expect(_ids(await service.likes(40)).first, '1040');
    expect(service.detailCursors, ['', 'page/1+=', '', 'page/1+=']);
  });

  test('detects a cursor cycle that spans visible pages', () async {
    final service = _Service();
    await service.likes(0);
    await service.likes(20);
    await service.likes(40);
    await service.likes(60);
    service.cycle = true;
    await expectLater(
      service.likes(80),
      throwsA(_error(AccountErrorCode.invalidResponse)),
    );
    expect(service.detailCursors, ['', 'page/1+=', 'page/2+=']);
  });
}

Iterable<String> _ids(AccountPage page) => page.items.map((item) => item.id);

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

final class _Service {
  final directoryCursors = <String>[];
  final detailCursors = <String>[];
  final detailIds = <String>[];
  late final provider = SodaQrProvider(transport: _send);

  int profiles = 0;
  int firstId = 100;
  String likedId = '101';
  String ownerId = '42';
  bool cycle = false;
  Future<void> Function()? beforeDetail;

  Future<AccountPage> likes(
    int offset, {
    String credential = _credential,
    AccountOperation? op,
  }) => provider.likes(credential, offset, 20, op ?? AccountOperation());

  Future<QrResponse> _send(QrRequest request, AccountOperation op) async {
    expect(request.uri.host, 'api.qishui.com');
    final query = request.uri.queryParameters;
    switch (request.uri.path) {
      case _profile:
        profiles++;
        return _json({
          'my_info': {'id': ownerId, 'nickname': '合成账号'},
        });
      case _directory:
        final cursor = query['cursor']!;
        directoryCursors.add(cursor);
        return _json({
          'playlists': [
            cursor.isEmpty
                ? _playlist('99', '999')
                : _playlist(likedId, ownerId),
          ],
          'has_more': cursor.isEmpty,
          if (cursor.isEmpty) 'next_cursor': 'liked+/=',
          'total_num': 2,
        });
      case _detail:
        final cursor = query['cursor']!;
        detailCursors.add(cursor);
        detailIds.add(query['playlist_id']!);
        await beforeDetail?.call();
        final page = cursor.isEmpty ? 0 : int.parse(cursor.substring(5, 6));
        final start = page * 43;
        final end = min(start + 43, 251);
        return _json({
          if (page == 0) 'playlist': _playlist(likedId, ownerId),
          'media_resources': [
            if (start > 0) _track(firstId + start - 1),
            {'type': 'video'},
            for (var index = start; index < end; index++)
              _track(firstId + index),
          ],
          'has_more': end < 251,
          if (end < 251)
            'next_cursor': cycle ? 'page/1+=' : 'page/${page + 1}+=',
        });
      default:
        throw StateError('Unexpected request ${request.uri.path}');
    }
  }
}

Map<String, Object?> _playlist(String id, String owner) => {
  'id': id,
  'type': 1,
  'title': '合成歌单',
  'owner': {'id': owner},
};

Map<String, Object?> _track(int id) => {
  'type': 'track',
  'track': {'id': '$id', 'name': '合成曲目 $id'},
};

QrResponse _json(Map<String, Object?> data) =>
    QrResponse(200, utf8.encode(jsonEncode({'status_code': 0, ...data})));
