import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/connection.dart'
    show LoopbackSpotifyCallback, sendSpotifyRequest;

Future<String> request(
  Uri redirect,
  String target, {
  String method = 'GET',
  String? host,
  String extraHeaders = '',
}) async {
  final socket = await Socket.connect(
    InternetAddress.loopbackIPv4,
    redirect.port,
  );
  socket.write(
    '$method $target HTTP/1.1\r\nHost: ${host ?? redirect.authority}\r\n$extraHeaders\r\n',
  );
  try {
    return await socket.cast<List<int>>().transform(utf8.decoder).join();
  } finally {
    socket.destroy();
  }
}

void main() {
  test(
    'production transport never sends authorization to a redirect destination',
    () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final destination = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => origin.close(force: true));
      addTearDown(() => destination.close(force: true));
      final auth = Completer<String?>();
      var followed = false;
      destination.listen((request) {
        followed = true;
        unawaited(request.response.close());
      });
      origin.listen((request) {
        auth.complete(request.headers.value(HttpHeaders.authorizationHeader));
        unawaited(
          request.response.redirect(
            Uri.parse('http://127.0.0.1:${destination.port}/target'),
            status: HttpStatus.temporaryRedirect,
          ),
        );
      });
      final reply = await sendSpotifyRequest(
        SpotifyRequest(
          'GET',
          Uri.parse('http://127.0.0.1:${origin.port}/redirect'),
          headers: const {'Authorization': 'Bearer test-only'},
        ),
        AccountOperation(),
      );
      expect(await auth.future, 'Bearer test-only');
      expect(reply.status, HttpStatus.temporaryRedirect);
      expect(followed, isFalse);
    },
  );

  test(
    'requires the exact raw path, loopback Host, GET and unique state and code',
    () async {
      final callback = await LoopbackSpotifyCallback.bind(
        'strict-state',
        const Duration(seconds: 15),
      );
      addTearDown(callback.close);
      final uri = callback.redirectUri;
      expect(uri.host, '127.0.0.1');
      expect(uri.port, greaterThan(0));
      expect(uri.path, '/callback');
      for (final target in [
        '/wrong?state=strict-state&code=x',
        '/bad/../callback?state=strict-state&code=x',
        '/%63allback?state=strict-state&code=x',
        '/callback/?state=strict-state&code=x',
        '/callback?state=bad&code=x',
        '/callback?state=strict-state&state=strict-state&code=x',
        '/callback?state=strict-state&code=x&code=x',
        '/callback?state=strict-state&code=x&error=access_denied',
        '/callback?state=strict-state&code=%FF',
        '/callback?state=strict-state',
      ]) {
        expect(
          await request(uri, target),
          contains('400 Bad Request'),
          reason: target,
        );
      }
      const target = '/callback?state=strict-state&code=yes';
      expect(
        await request(uri, target, method: 'POST'),
        contains('400 Bad Request'),
      );
      expect(
        await request(uri, target, host: 'localhost:${uri.port}'),
        contains('400 Bad Request'),
      );
      expect(
        await request(uri, target, extraHeaders: 'Host: ${uri.authority}\r\n'),
        contains('400 Bad Request'),
      );
      final accepted = await request(uri, target);
      expect(accepted, contains('200 OK'));
      expect(accepted, contains('Cache-Control: no-store'));
      expect(await callback.code, 'yes');
      expect(await request(uri, target), contains('400 Bad Request'));
    },
  );

  test(
    'a valid denial consumes the callback and keeps parameters private',
    () async {
      final callback = await LoopbackSpotifyCallback.bind(
        'state',
        const Duration(seconds: 10),
      );
      addTearDown(callback.close);
      final denial = expectLater(
        callback.code,
        throwsA(
          isA<AccountException>().having(
            (error) => error.code,
            'code',
            AccountErrorCode.unauthorized,
          ),
        ),
      );
      final response = await request(
        callback.redirectUri,
        '/callback?state=state&error=access_denied',
      );
      expect(response, contains('200 OK'));
      expect(response, isNot(contains('access_denied')));
      await denial;
    },
  );

  test('deadline completes and closes the temporary listener', () async {
    final callback = await LoopbackSpotifyCallback.bind(
      'state',
      const Duration(milliseconds: 75),
    );
    final uri = callback.redirectUri;
    addTearDown(callback.close);
    await expectLater(
      callback.code,
      throwsA(
        isA<AccountException>().having(
          (error) => error.code,
          'code',
          AccountErrorCode.timeout,
        ),
      ),
    );
    await callback.close();
    await expectLater(
      request(uri, '/callback?state=state&code=late'),
      throwsA(isA<SocketException>()),
    );
  });
}
