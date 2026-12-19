import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'connection.dart';
import 'models.dart';
import 'qr_http.dart';

// WeChat holds an unchanged status for about 15 seconds before sending 408.
// Give that endpoint a little more time than the shared QR transport allows.
Future<QrResponse> sendQqWechatPoll(
  QrRequest request,
  AccountOperation op,
) async {
  op.check();
  final uri = request.uri;
  if (request.method != 'GET' ||
      uri.scheme != 'https' ||
      uri.authority != 'lp.open.weixin.qq.com' ||
      uri.path != '/connect/l/qrconnect' ||
      uri.hasFragment) {
    throw invalidAccountResponse;
  }
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..findProxy = (_) => 'DIRECT';
  void close() => client.close(force: true);
  final remove = op.onCancel(close);
  try {
    Future<QrResponse> readStatus() async {
      final outgoing = await client.getUrl(uri);
      op.check();
      outgoing.followRedirects = false;
      outgoing.headers.set(
        HttpHeaders.refererHeader,
        'https://open.weixin.qq.com/',
      );
      final incoming = await outgoing.close();
      const maxBytes = 16 * 1024;
      if (incoming.contentLength > maxBytes) throw invalidAccountResponse;
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in incoming) {
        if (bytes.length + chunk.length > maxBytes) {
          throw invalidAccountResponse;
        }
        bytes.add(chunk);
      }
      return QrResponse(incoming.statusCode, bytes.takeBytes());
    }

    return await op.wait(readStatus().timeout(const Duration(seconds: 25)));
  } on TimeoutException {
    throw const AccountException(AccountErrorCode.timeout, '微信扫码状态查询超时');
  } on IOException {
    op.check();
    throw const AccountException(AccountErrorCode.network, '无法查询微信扫码状态');
  } finally {
    remove();
    close();
  }
}
