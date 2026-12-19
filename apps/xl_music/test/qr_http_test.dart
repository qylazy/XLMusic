import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

final _uri = Uri.parse('https://login.example.test/qr?token=private-token');
const _limit = 6 * 1024 * 1024;

TypeMatcher<AccountException> _accountError(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

Future<QrResponse> _send(
  _Client client, {
  QrRequest? request,
  AccountOperation? op,
}) => HttpOverrides.runZoned(
  () => qrTransportFor(['login.example.test'])(
    request ?? QrRequest(_uri),
    op ?? AccountOperation(),
  ),
  createHttpClient: (context) {
    expect(context, isNull);
    return client;
  },
);

void main() {
  test(
    'rejects invalid origins, user info and a manual Host before IO',
    () async {
      final hosts = ['login.example.test'];
      final send = qrTransportFor(hosts);
      hosts.add('other.example.test');
      await HttpOverrides.runZoned(
        () async {
          for (final uri in [
            'http://login.example.test/qr',
            'https://login.example.test:8443/qr',
            'https://user:pass@login.example.test/qr',
            'https://sub.login.example.test/qr',
            'https://login.example.test.other.example.test/qr',
            'https://other.example.test/qr',
            '//login.example.test/qr',
          ]) {
            await expectLater(
              send(QrRequest(Uri.parse(uri)), AccountOperation()),
              throwsA(_accountError(AccountErrorCode.forbidden)),
            );
          }
          await expectLater(
            send(
              QrRequest(_uri, headers: {'hOsT': 'other.example.test'}),
              AccountOperation(),
            ),
            throwsA(_accountError(AccountErrorCode.invalidInput)),
          );
          await expectLater(
            send(QrRequest(_uri), AccountOperation()..cancel()),
            throwsA(same(accountCancelled)),
          );
        },
        createHttpClient: (_) =>
            fail('request should have been rejected before IO'),
      );
    },
  );

  test(
    'preserves a redirect response, repeated headers and valid cookies',
    () async {
      final client = _Client(
        _Response(
          Stream.value(utf8.encode('扫码登录')),
          statusCode: HttpStatus.seeOther,
          headers: {
            'Location': ['https://other.example.test/redirect'],
            'X-Value': ['first', 'second'],
            'Set-Cookie': [
              'sid=first; Path=/; HttpOnly',
              'invalid-cookie',
              'bad=has spaces; Secure',
              'blank=',
              'sid=last==; Secure',
              'opaque="quoted"; Secure',
            ],
          },
        ),
      );
      final uri = Uri.parse(
        'https://LOGIN.example.test:443/qr?token=private-token',
      );
      final request = QrRequest(
        uri,
        method: 'POST',
        headers: {'Cookie': 'session=private-cookie'},
        body: [0, 128, 255],
      );

      final response = await _send(client, request: request);

      expect(client.opened, [(method: 'POST', uri: uri)]);
      expect(client.findProxy!(uri), 'DIRECT');
      expect(client.connectionTimeout, isNotNull);
      expect(client.autoUncompress, isFalse);
      expect(client.request.followRedirects, isFalse);
      expect(client.request.contentLength, 3);
      expect(client.request.body, [0, 128, 255]);
      expect(client.request.headers.values, {
        'accept-encoding': ['identity'],
        'cookie': ['session=private-cookie'],
      });
      expect(response.status, 303);
      expect(response.text, '扫码登录');
      expect(response.headers['location'], [
        'https://other.example.test/redirect',
      ]);
      expect(response.headers['x-value'], ['first', 'second']);
      expect(response.headers['set-cookie'], hasLength(6));
      expect(response.cookies, {
        'sid': 'last==',
        'blank': '',
        'opaque': '"quoted"',
      });
      expect(request.toString(), isNot(contains('private')));
      expect(
        response.toString(),
        isNot(anyOf(contains('last=='), contains('扫码登录'))),
      );
      expect(client.closed, isTrue);
    },
  );

  test('snapshots headers before the connection opens', () async {
    final client = _Client(_Response(const Stream.empty()));
    final pending = client.pendingOpen = Completer<void>();
    final headers = {'Accept': 'application/json'};
    final result = _send(client, request: QrRequest(_uri, headers: headers));
    await client.openStarted.future;
    headers['Host'] = 'other.example.test';
    pending.complete();
    await result;
    expect(client.request.headers.values['host'], isNull);
    expect(client.request.headers.values['accept'], ['application/json']);
  });

  test('enforces the declared and streamed response body limit', () async {
    final declared = _Response(const Stream.empty(), contentLength: _limit + 1);
    final limit = Uint8List(_limit);
    final overflow = _Response(
      Stream.fromIterable([
        limit,
        [1],
      ]),
    );
    for (final response in [declared, overflow]) {
      final client = _Client(response);
      await expectLater(
        _send(client),
        throwsA(_accountError(AccountErrorCode.invalidResponse)),
      );
      expect(client.closed, isTrue);
    }
    expect(declared.readStarted.isCompleted, isFalse);
    expect(overflow.readStarted.isCompleted, isTrue);
    final accepted = await _send(_Client(_Response(Stream.value(limit))));
    expect(accepted.bytes, hasLength(_limit));
  });

  test('cancel closes an in-progress connection immediately', () async {
    final client = _Client(_Response(const Stream.empty()));
    final pending = client.pendingOpen = Completer<void>();
    final op = AccountOperation();
    final result = _send(client, op: op);
    final expectation = expectLater(result, throwsA(same(accountCancelled)));
    await client.openStarted.future;
    op.cancel();
    expect(client.closed, isTrue);
    await expectation;
    pending.complete();
    await client.lateClosed.future;
    expect(client.request.sent, isFalse);
  });

  test(
    'cancel closes an in-progress response and preserves the reason',
    () async {
      final chunks = StreamController<List<int>>();
      final response = _Response(chunks.stream);
      final client = _Client(response)
        ..onClose = () => unawaited(chunks.close());
      final op = AccountOperation();
      const reason = AccountException(AccountErrorCode.inactive, '功能已停用');
      final result = _send(client, op: op);
      final expectation = expectLater(result, throwsA(same(reason)));
      await response.readStarted.future;
      op.cancel(reason);
      expect(client.closed, isTrue);
      await expectation;
    },
  );

  test('the overall deadline includes reading the response body', () async {
    final chunks = StreamController<List<int>>();
    final response = _Response(chunks.stream);
    final client = _Client(response)..onClose = () => unawaited(chunks.close());
    final result = runZoned(
      () => _send(client),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) =>
            parent.createTimer(zone, Duration.zero, callback),
      ),
    );
    await expectLater(result, throwsA(_accountError(AccountErrorCode.timeout)));
    expect(response.readStarted.isCompleted, isTrue);
    expect(client.closed, isTrue);
  });

  test('redacts TLS failures and malformed UTF-8', () async {
    final client = _Client(_Response(const Stream.empty()))
      ..openError = HandshakeException(
        'private-token',
        const OSError('private-cookie'),
      );
    await expectLater(
      _send(client),
      throwsA(
        _accountError(AccountErrorCode.network)
            .having((error) => error.toString(), 'message', '无法验证音乐平台的安全连接'),
      ),
    );
    expect(client.closed, isTrue);
    expect(
      () => const QrResponse(200, [0xff]).text,
      throwsA(same(invalidAccountResponse)),
    );
  });
}

class _Client extends Fake implements HttpClient {
  _Client(_Response response) : request = _Request(response);

  final _Request request;
  final opened = <({String method, Uri uri})>[];
  final openStarted = Completer<void>();
  final lateClosed = Completer<void>();
  Completer<void>? pendingOpen;
  Object? openError;
  void Function()? onClose;
  bool closed = false;

  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  String Function(Uri)? findProxy;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    opened.add((method: method, uri: url));
    openStarted.complete();
    if (openError case final error?) throw error;
    await pendingOpen?.future;
    return request;
  }

  @override
  void close({bool force = false}) {
    expect(force, isTrue);
    if (closed) lateClosed.complete();
    closed = true;
    onClose?.call();
  }
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.response);

  final _Response response;
  final body = <int>[];
  bool sent = false;

  @override
  final _Headers headers = _Headers({});
  @override
  bool followRedirects = true;
  @override
  int contentLength = -1;

  @override
  void add(List<int> data) => body.addAll(data);

  @override
  Future<HttpClientResponse> close() async {
    sent = true;
    return response;
  }
}

class _Headers extends Fake implements HttpHeaders {
  _Headers(this.values);

  final Map<String, List<String>> values;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = [value.toString()];
  }

  @override
  void forEach(void Function(String name, List<String> values) action) =>
      values.forEach(action);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(
    this.chunks, {
    this.statusCode = 200,
    this.contentLength = -1,
    Map<String, List<String>> headers = const {},
  }) : headers = _Headers(headers);

  final Stream<List<int>> chunks;
  final readStarted = Completer<void>();

  @override
  final _Headers headers;
  @override
  final int contentLength;
  @override
  final int statusCode;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    readStarted.complete();
    return chunks.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
