import 'dart:io';

import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qq_qr_wechat.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

Future<void> main(List<String> args) async {
  final method = args.isEmpty ? 'qq' : args.singleOrNull;
  if (method != 'qq' && method != 'wechat') {
    stderr.writeln('Usage: dart run tool/qq_qr_check.dart [qq|wechat]');
    exitCode = 64;
    return;
  }

  // Allow only the endpoints for an anonymous QR request and one status check.
  final send = qrTransportFor(QqQrProvider().hosts);
  final provider = QqQrProvider(
    transport: (request, op) {
      final uri = request.uri;
      final allowed = switch ((method, uri.host, uri.path)) {
        ('qq', 'xui.ptlogin2.qq.com', '/ssl/ptqrshow' || '/ssl/ptqrlogin') =>
          true,
        ('wechat', 'open.weixin.qq.com', '/connect/qrconnect') => true,
        ('wechat', 'open.weixin.qq.com', final path) => path.startsWith(
          '/connect/qrcode/',
        ),
        ('wechat', 'lp.open.weixin.qq.com', '/connect/l/qrconnect') => true,
        _ => false,
      };
      if (!allowed || request.method != 'GET') throw invalidAccountResponse;
      return uri.host == 'lp.open.weixin.qq.com'
          ? sendQqWechatPoll(request, op)
          : send(request, op);
    },
  );
  final op = AccountOperation();
  var stage = 'start';
  try {
    final challenge = await provider.start(method!, op);
    if (challenge.image?.isNotEmpty != true) throw invalidAccountResponse;
    stdout.writeln('$method: QR received');
    stage = 'poll';
    final result = await provider.poll(challenge, op);
    if (result.phase != QrPhase.waiting || result.credential != null) {
      throw invalidAccountResponse;
    }
    stdout.writeln('$method: waiting for scan');
  } on AccountException catch (error) {
    stderr.writeln('$method: $stage failed (${error.code.name})');
    exitCode = 1;
  } catch (_) {
    stderr.writeln('$method: $stage failed');
    exitCode = 1;
  } finally {
    op.cancel();
  }
}
