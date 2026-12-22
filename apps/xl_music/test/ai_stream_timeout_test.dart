import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/ai/ai_provider.dart';
import 'package:xl_music/src/ai/ai_transport.dart';

class _InterruptedClient extends Fake implements HttpClient {
  _InterruptedClient(this.onOpen);
  final void Function() onOpen;
  @override
  set connectionTimeout(Duration? value) {}
  @override
  set findProxy(String Function(Uri)? value) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) async {
    onOpen();
    throw const HandshakeException('interrupted');
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('TLS interruption retries only connection setup with a bounded attempt count', () async {
    var attempts = 0;
    final reported = <int>[];
    await HttpOverrides.runZoned(() async {
      await expectLater(
        AiOperation(null).send(
          AiRequest(
            Uri.parse('https://example.invalid/v1'),
            body: 'test',
            onConnectionAttempt: reported.add,
          ),
        ),
        throwsA(AiException.handshake),
      );
    }, createHttpClient: (_) => _InterruptedClient(() => attempts++));
    expect(attempts, 3);
    expect(reported, [1, 2, 3]);
  });

  Future<AiReply> serve(
    Future<void> Function(HttpResponse) write, {
    Duration idle = const Duration(milliseconds: 450),
    Duration total = const Duration(seconds: 5),
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final op = AiOperation(null);
    server.listen((req) async {
      await req.drain<void>();
      final res = req.response;
      res.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      res.bufferOutput = false;
      try {
        await write(res);
        await res.close();
      } on IOException {
        /* Client timeout. */
      }
    });
    try {
      return await op.send(
        AiRequest(Uri.parse('http://127.0.0.1:${server.port}/responses')),
        timeout: total,
        idleTimeout: idle,
      );
    } finally {
      op.cancel();
      await server.close(force: true);
    }
  }

  test('a live event stream outlasts the idle limit', () async {
    final long = Platform.environment['XL_LONG_STREAM'] == '1';
    final reply = await serve(
      (res) async {
        for (var i = 0; i < (long ? 65 : 7); i++) {
          res.write(
            'data: {"type":"response.output_text.delta","delta":"x"}\n\n',
          );
          await res.flush();
          await Future<void>.delayed(Duration(milliseconds: long ? 1000 : 100));
        }
        res.write('data: {"type":"response.completed"}\n\n');
      },
      idle: long
          ? const Duration(seconds: 120)
          : const Duration(milliseconds: 450),
      total: const Duration(minutes: 5),
    );
    expect(reply.body, contains('response.completed'));
  }, timeout: const Timeout(Duration(minutes: 2)));

  for (final send in [false, true]) {
    test('idle timeout after first data = $send', () async {
      await expectLater(
        serve((res) async {
          if (send) {
            res.write(': connected\n\n');
            await res.flush();
          }
          await Future<void>.delayed(const Duration(milliseconds: 850));
        }),
        throwsA(
          send ? AiException.streamIdle : AiException.firstResponseTimeout,
        ),
      );
    });
  }
  test('absolute limit still stops a stream', () async {
    await expectLater(
      serve((res) async {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }, total: const Duration(milliseconds: 200)),
      throwsA(AiException.generationTimeout),
    );
  });
}
