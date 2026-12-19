import 'dart:io';

import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1 || args.single != '--online') {
    stdout.writeln('Usage: dart tool/netease_qr_check.dart --online');
    if (args.isNotEmpty) exitCode = 64;
    return;
  }

  const host = 'music.163.com';
  const polls = 3;
  final transport = qrTransportFor(const [host]);
  String? deviceCookie;
  var sessionPolls = 0;
  final provider = NeteaseQrProvider(
    transport: (request, operation) async {
      if (deviceCookie case final expected?) {
        final cookie = request.headers['Cookie'];
        if (cookie?.split('; ').contains('NMTID=$expected') != true) {
          throw StateError('The poll lost its QR session cookie.');
        }
        sessionPolls++;
      }
      final response = await transport(request, operation);
      if (response.cookies['NMTID'] case final value?) {
        deviceCookie = value.isEmpty ? null : value;
      }
      return response;
    },
  );
  final op = AccountOperation();
  var step = 'request challenge';
  try {
    final challenge = await provider.start(provider.methods.keys.single, op);
    step = 'validate the official QR destination';
    final destination = Uri.tryParse(challenge.data ?? '');
    if (destination == null ||
        destination.scheme != 'https' ||
        destination.host != host ||
        destination.path != '/login' ||
        destination.queryParameters['codekey']?.isNotEmpty != true) {
      throw StateError('Unexpected QR destination.');
    }
    for (var index = 1; index <= polls; index++) {
      step = 'check waiting status ($index/$polls)';
      await Future<void>.delayed(challenge.interval);
      final result = await provider.poll(challenge, op);
      if (result.phase != QrPhase.waiting || result.credential != null) {
        throw StateError('Unexpected QR phase.');
      }
    }
    stdout.writeln(
      'NetEase QR challenge issued. Waiting status verified $polls times.',
    );
    stdout.writeln(
      'Server-issued QR session cookie forwarded on $sessionPolls polls.',
    );
  } on AccountException catch (error) {
    stderr.writeln('NetEase QR check failed to $step (${error.code.name}).');
    exitCode = 1;
  } catch (_) {
    stderr.writeln('NetEase QR check failed to $step.');
    exitCode = 1;
  } finally {
    op.cancel();
  }
}
