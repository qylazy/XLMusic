import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';

typedef AccountNativeCall = Future<Object?> Function(
  String method,
  Map<String, Object?> arguments,
);

/// Only fixed stage names are included in diagnostic exports.
enum QrStage {
  request,
  waiting,
  scanned,
  exchange,
  session,
  profile,
  save,
  restore,
  renew,
  libraryDirectory,
  libraryGateway,
  libraryDaily,
  libraryTracks,
  passportEnvelope,
  passportBinding,
  passportStatus,
  pendingSession,
}

final class AccountOperation {
  QrStage qrStage = QrStage.request;
  // Numeric provider error codes only. Never record status text or raw IDs.
  int? _providerError;
  int? get providerError => _providerError;
  set providerError(int? code) {
    _providerError =
        code != null && code != 0 && code > -1000000 && code < 1000000
        ? code
        : null;
  }

  final _cancellations = <void Function()>{};
  AccountException? _cancellation;
  void Function()? _onQrVerifying;
  ({String id, String value})? _renewal;
  Future<String> Function()? _onNeteaseQrVerification;
  void Function(bool active)? _onQqConsent;

  void check() {
    if (_cancellation case final reason?) throw reason;
  }

  void cancel([AccountException reason = accountCancelled]) {
    if (_cancellation != null) return;
    _cancellation = reason;
    _onQrVerifying = null;
    _renewal = null;
    _onNeteaseQrVerification = null;
    _onQqConsent = null;
    final callbacks = _cancellations.toList();
    _cancellations.clear();
    for (final callback in callbacks) {
      callback();
    }
  }

  void Function() onCancel(void Function() callback) {
    if (_cancellation != null) {
      callback();
    } else {
      _cancellations.add(callback);
    }
    return () => _cancellations.remove(callback);
  }

  /// Reports a validated phone confirmation before exchanging its credential.
  void reportQrVerifying() {
    qrStage = QrStage.exchange;
    _onQrVerifying?.call();
  }

  /// Hand a rotation back to the writer for this operation only, after
  /// the provider has verified the original account ID against the server.
  void reportQrRenewal(String id, String value) {
    check();
    _renewal = (id: id, value: value);
  }

  String? takeQrRenewal(String id) {
    check();
    final next = _renewal;
    _renewal = null;
    if (next == null) return null;
    if (next.id != id || id.isEmpty || next.value.isEmpty) {
      throw invalidAccountResponse;
    }
    return next.value;
  }

  void reportQqConsent({required bool active}) {
    check();
    _onQqConsent?.call(active);
  }

  Future<String>? requestNeteaseQrVerification() {
    check();
    return _onNeteaseQrVerification?.call();
  }

  Future<T> wait<T>(Future<T> future) {
    final result = Completer<T>();
    final remove = onCancel(() => result.completeError(_cancellation!));
    future.then(
      (value) {
        remove();
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        remove();
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    return result.future;
  }
}

void Function() listenForQrVerifying(
  AccountOperation operation,
  void Function() callback,
) {
  operation.check();
  operation._onQrVerifying = callback;
  return () {
    if (identical(operation._onQrVerifying, callback)) {
      operation._onQrVerifying = null;
    }
  };
}

void Function() listenForQqConsent(
  AccountOperation operation,
  void Function(bool active) callback,
) {
  operation.check();
  operation._onQqConsent = callback;
  return () {
    if (identical(operation._onQqConsent, callback)) {
      operation._onQqConsent = null;
    }
  };
}

void Function() listenForNeteaseQrVerification(
  AccountOperation operation,
  Future<String> Function() callback,
) {
  operation.check();
  operation._onNeteaseQrVerification = callback;
  return () {
    if (identical(operation._onNeteaseQrVerification, callback)) {
      operation._onNeteaseQrVerification = null;
    }
  };
}

final class SpotifyRequest {
  const SpotifyRequest(
    this.method,
    this.uri, {
    this.headers = const {},
    this.body,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String? body;
}

final class SpotifyResponse {
  const SpotifyResponse(this.status, {this.body = '', this.retryAfter});

  final int status;
  final String body;
  final String? retryAfter;
}

typedef SpotifyTransport = Future<SpotifyResponse> Function(
  SpotifyRequest request,
  AccountOperation operation,
);

Future<SpotifyResponse> sendSpotifyRequest(
  SpotifyRequest request,
  AccountOperation operation,
) async {
  operation.check();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  final remove = operation.onCancel(() => client.close(force: true));
  try {
    return await (() async {
      final outgoing = await client.openUrl(request.method, request.uri);
      outgoing.followRedirects = false;
      request.headers.forEach(outgoing.headers.set);
      if (request.body case final body?) outgoing.write(body);
      final incoming = await outgoing.close();
      final status = incoming.statusCode;
      // A response with a Location header is never handed back to the transport.
      if (status >= 300 && status < 400) {
        return SpotifyResponse(status);
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in incoming) {
        if (bytes.length + chunk.length > 4 * 1024 * 1024) {
          throw invalidAccountResponse;
        }
        bytes.add(chunk);
      }
      return SpotifyResponse(
        status,
        body: utf8.decode(bytes.takeBytes()),
        retryAfter: incoming.headers.value(HttpHeaders.retryAfterHeader),
      );
    })().timeout(const Duration(seconds: 15));
  } finally {
    remove();
    client.close(force: true);
  }
}

abstract interface class SpotifyCallback {
  Uri get redirectUri;
  Future<String> get code;
  Future<void> close();
}

typedef SpotifyCallbackFactory = Future<SpotifyCallback> Function(
  String state,
  Duration timeout,
);

final class LoopbackSpotifyCallback implements SpotifyCallback {
  LoopbackSpotifyCallback._(this._server, this._state, Duration timeout) {
    // The browser launch may still be in flight when the listener times out.
    unawaited(code.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    _deadline = Timer(timeout, () {
      _result.completeError(
        const AccountException(AccountErrorCode.timeout, 'Spotify 登录已超时，请重新发起'),
      );
      unawaited(close());
    });
    _server.listen(_receive, onError: (Object _) => unawaited(close()));
  }

  static Future<SpotifyCallback> bind(String state, Duration timeout) async {
    final server = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      backlog: 8,
    );
    return LoopbackSpotifyCallback._(server, state, timeout);
  }

  final ServerSocket _server;
  final String _state;
  final _result = Completer<String>();
  final _sockets = <Socket>{};
  late final Timer _deadline;
  Future<void>? _closing;
  bool _claimed = false;

  @override
  Uri get redirectUri => Uri.parse('http://127.0.0.1:${_server.port}/callback');

  @override
  Future<String> get code => _result.future;

  Future<void> _receive(Socket socket) async {
    if (_closing != null ||
        _sockets.length >= 8 ||
        socket.remoteAddress.address != '127.0.0.1') {
      socket.destroy();
      return;
    }
    _sockets.add(socket);
    ({String? code, bool denied})? callback;
    try {
      final headers = await _readHeaders(socket)
          .timeout(const Duration(seconds: 5));
      if (!_claimed && !_result.isCompleted && headers != null) {
        callback = _validate(headers);
        if (callback != null) _claimed = true;
      }
      final status = callback == null ? '400 Bad Request' : '200 OK';
      final body = callback == null
          ? 'Invalid Spotify callback.'
          : 'Return to XLMusic to continue.';
      socket.write(
        'HTTP/1.1 $status\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n'
        'Cache-Control: no-store\r\n'
        'Referrer-Policy: no-referrer\r\n'
        "Content-Security-Policy: default-src 'none'\r\n"
        'Connection: close\r\n'
        'Content-Length: ${body.length}\r\n\r\n$body',
      );
      await socket.flush().timeout(const Duration(seconds: 1));
    } on IOException {
      // The browser can close the socket before reading the response.
    } on TimeoutException {
      // A partial request must not keep a connection open.
    } finally {
      _sockets.remove(socket);
      socket.destroy();
    }
    if (callback == null || _result.isCompleted) return;
    _deadline.cancel();
    if (callback.denied) {
      _result.completeError(
        const AccountException(
          AccountErrorCode.unauthorized,
          'Spotify 未授予访问权限',
        ),
      );
    } else {
      _result.complete(callback.code!);
    }
  }

  Future<String?> _readHeaders(Socket socket) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in socket) {
      if (chunk.length + bytes.length > 16 * 1024) return null;
      bytes.add(chunk);
      final data = latin1.decode(bytes.toBytes());
      final end = data.indexOf('\r\n\r\n');
      if (end != -1) return data.substring(0, end);
    }
    return null;
  }

  ({String? code, bool denied})? _validate(String headers) {
    final lines = headers.split('\r\n');
    final request = lines.first.split(' ');
    // Read the raw request target because Dart's Uri parser normalizes paths.
    if (request.length != 3 ||
        request.first != 'GET' ||
        request.last != 'HTTP/1.1' ||
        !request[1].startsWith('/callback?') ||
        request[1].contains('#')) {
      return null;
    }
    final hosts = lines
        .skip(1)
        .where((line) => line.toLowerCase().startsWith('host:'));
    if (hosts.singleOrNull?.substring(5).trim() != redirectUri.authority) {
      return null;
    }

    final Map<String, List<String>> query;
    try {
      query = Uri(query: request[1].substring('/callback?'.length))
          .queryParametersAll;
    } on FormatException {
      return null;
    }
    if (query['state']?.singleOrNull != _state) return null;
    final code = query['code']?.singleOrNull;
    final error = query['error']?.singleOrNull;
    if (code != null &&
        code.isNotEmpty &&
        code.length <= 4096 &&
        !query.containsKey('error')) {
      return (code: code, denied: false);
    }
    if (error != null && error.isNotEmpty && !query.containsKey('code')) {
      return (code: null, denied: true);
    }
    return null;
  }

  @override
  Future<void> close() {
    _deadline.cancel();
    if (!_result.isCompleted) _result.completeError(accountCancelled);
    for (final socket in _sockets) {
      socket.destroy();
    }
    return _closing ??= _server.close().then<void>((_) {});
  }
}
