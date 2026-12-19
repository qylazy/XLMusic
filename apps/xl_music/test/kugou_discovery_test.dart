import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/kugou_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _mid = '0123456789abcdef0123456789abcdef';
const _hash = 'ABCDEF9876543210ABCDEF9876543210';
const _cookie = 'KugooID=42&t=synthetic-token&NickName=Fixture&a_id=1014';

void main() {
  test('Web cloud lists remain browsable without claiming likes or recommendations', () async {
    final credential = jsonEncode({
      'version': 1,
      'mid': _mid,
      'cookie': _cookie,
      'expires': DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch,
    });
    final op = AccountOperation();
    final requests = <QrRequest>[];
    final QrAccountProvider provider = KugouQrProvider(
      transport: (request, operation) async {
        requests.add(request);
        expect(operation, same(op));
        expect(request.uri.scheme, 'https');
        expect(request.method, 'POST');
        expect(request.headers['cookie'], 'KuGoo=$_cookie');
        switch (request.uri.path) {
          case '/v1/login_by_token_get':
            expect(request.uri.host, 'loginservice.kugou.com');
            expect(request.uri.queryParameters['userid'], '42');
            return QrResponse(
              200,
              utf8.encode('{"status":1,"error_code":0}'),
              headers: const {
                'set-cookie': [
                  'KuGoo=$_cookie; Domain=.kugou.com; Path=/; Max-Age=3600',
                ],
              },
            );
          case '/uc/getdata.php':
            expect(request.uri.host, 'www.kugou.com');
            if (request.uri.queryParameters['type'] == '16') {
              return _json({
                'totalSize': 123,
                'list': [
                  {'listID': '2', 'listName': '我喜欢'},
                  {'listID': 'ordinary', 'listName': '默认收藏'},
                ],
              });
            }
            expect(request.uri.queryParameters, {'type': '17', 'listid': '2'});
            return _json([
              {'fileHash': _hash, 'fileName': '测试艺人 - 测试曲目'},
            ]);
          default:
            throw StateError('Unexpected endpoint');
        }
      },
    );

    expect(provider, isNot(isA<QrLikesProvider>()));
    expect(provider, isNot(isA<QrRecommendationsProvider>()));
    expect(provider, isNot(isA<QrDailyProvider>()));
    expect(provider, isNot(isA<QrStreamProvider>()));
    final library = await provider.page(credential, null, 0, 2, op);
    expect(library.items.map((item) => item.name), ['我喜欢', '默认收藏']);
    expect(library.personalized, isFalse);
    final tracks = await provider.page(
      credential,
      library.items.first.id,
      0,
      2,
      op,
    );
    expect(tracks.items.single.id, _hash.toLowerCase());
    expect(tracks.nextOffset, isNull);
    expect(requests, hasLength(5));
  });
}

QrResponse _json(Object payload) =>
    QrResponse(200, utf8.encode(jsonEncode(payload)));
