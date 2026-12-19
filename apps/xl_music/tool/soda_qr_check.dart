import 'dart:convert';
import 'dart:io';

import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && (args.length != 1 || args.single != '--online')) {
    stderr.writeln('用法：dart tool/soda_qr_check.dart [--online]');
    exitCode = 64;
    return;
  }

  const host = 'api.qishui.com';
  const steps = [
    ('GET', '/passport/web/get_qrcode/'),
    ('POST', '/passport/web/check_qrconnect/'),
  ];
  final online = args.isNotEmpty;
  final QrTransport send = online ? qrTransportFor(const [host]) : _offline;
  final op = AccountOperation();
  var step = 0;
  final provider = SodaQrProvider(
    transport: (request, operation) {
      final uri = request.uri;
      if (step >= steps.length ||
          uri.scheme != 'https' ||
          uri.authority != host ||
          uri.hasFragment ||
          (request.method, uri.path) != steps[step]) {
        throw invalidAccountResponse;
      }
      step++;
      return send(request, operation);
    },
  );
  try {
    final challenge = await provider.start('douyin', op);
    if (online) await Future<void>.delayed(challenge.interval);
    final status = await provider.poll(challenge, op);
    if (step != steps.length ||
        status.phase != QrPhase.waiting ||
        status.credential != null) {
      throw invalidAccountResponse;
    }
    stdout.writeln(online ? '汽水在线检查通过，平台正在等待扫码。' : '汽水离线检查通过。');
  } on AccountException catch (error) {
    stderr.writeln('汽水检查在第 $step 步停止（${error.code.name}）。');
    exitCode = 1;
  } catch (_) {
    stderr.writeln('汽水检查在第 $step 步停止。');
    exitCode = 1;
  } finally {
    op.cancel();
  }
}

Future<QrResponse> _offline(QrRequest request, AccountOperation op) async {
  op.check();
  final data = request.method == 'GET'
      ? {
          'token': 'soda-fixture',
          'qrcode_index_url': 'https://bff-pc.qishui.com/ucenter_web/app/sdk-next?token=soda-fixture',
          'copywriting': '请使用抖音 App 扫码',
        }
      : {'status': 'new'};
  return QrResponse(
    200,
    utf8.encode(jsonEncode({'message': 'success', 'data': data})),
  );
}
