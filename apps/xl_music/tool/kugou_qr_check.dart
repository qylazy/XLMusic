// Run from apps/xl_music with the workspace Dart SDK:
// dart tool/kugou_qr_check.dart
import 'dart:io';

import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/kugou_qr.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

Future<void> main() async {
  const host = 'login-user.kugou.com';
  const paths = ['/v2/qrcode', '/v2/get_userinfo_qrcode'];
  final transport = qrTransportFor(const [host]);
  final op = AccountOperation();
  var step = 0;
  final provider = KugouQrProvider(
    transport: (request, operation) async {
      if (step >= paths.length ||
          request.uri.host != host ||
          request.uri.path != paths[step] ||
          request.method != 'GET') {
        throw invalidAccountResponse;
      }
      step++;
      return transport(request, operation);
    },
  );
  try {
    final challenge = await provider.start(provider.methods.keys.single, op);
    await Future<void>.delayed(challenge.interval);
    final status = await provider.poll(challenge, op);
    if (status.phase != QrPhase.waiting || status.credential != null) {
      throw invalidAccountResponse;
    }
    stdout.writeln(
      'Kugou QR smoke passed: challenge issued, waiting for scan.',
    );
  } on AccountException catch (error) {
    stderr.writeln(
      'Kugou QR smoke failed at request $step (${error.code.name}).',
    );
    exitCode = 1;
  } catch (_) {
    stderr.writeln('Kugou QR smoke failed at request $step.');
    exitCode = 1;
  } finally {
    op.cancel();
  }
}
