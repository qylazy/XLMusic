import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../source_system_proxy.dart';
import 'ai_provider.dart';

typedef AiTransport = Future<AiReply> Function(AiRequest request);

class AiRequest {
  const AiRequest(
    this.uri, {
    this.body,
    this.headers = const {},
    this.onEvent,
    this.onConnectionAttempt,
  });

  /// Positive values are connection attempts. Zero means the socket opened.
  final void Function(int)? onConnectionAttempt;
  final void Function(String data)? onEvent;
  final Uri uri;
  final String? body;
  final Map<String, String> headers;
  String get method => body == null ? 'GET' : 'POST';
}

class AiReply {
  const AiReply(this.status, [this.body = '']);
  final int status;
  final String body;

  Map<String, dynamic> get json {
    try {
      if (jsonDecode(body) case final Map<String, dynamic> value) return value;
    } on FormatException {
      // Never pass a parsing exception containing the body to the UI.
    }
    throw AiException.invalidResponse;
  }

  void requireSuccess({bool plan = false}) {
    switch (status) {
      case >= 200 && < 300:
        return;
      case >= 300 && < 400:
        throw AiException.redirect;
      case 401 || 403:
        throw plan ? AiException.loginExpired : AiException.rejected;
      case 429:
        throw plan ? AiException.planLimit : AiException.rateLimit;
      case >= 500:
        throw AiException.offline;
      default:
        throw AiException.invalidResponse;
    }
  }
}

/// Each button press or generation owns a cancellation scope. No shared cookie
/// jar, redirect handling, raw error reporting or automatic POST retries.
final class AiOperation {
  AiOperation(this._transport);
  final AiTransport? _transport;
  final _cancelled = Completer<void>();
  HttpClient? _client;
  static const _maxBytes = 2 * 1024 * 1024;

  void check() {
    if (_cancelled.isCompleted) throw AiException.cancelled;
  }

  void cancel() {
    if (_cancelled.isCompleted) return;
    _cancelled.complete();
    _client?.close(force: true);
  }

  Future<T> waitFor<T>(Future<T> future) => Future.any([
    future,
    _cancelled.future.then<T>((_) => throw AiException.cancelled),
  ]);

  Future<AiReply> send(
    AiRequest request, {
    Duration timeout = const Duration(seconds: 30),
    Duration? idleTimeout,
  }) async {
    check();
    final uri = request.uri;
    if (uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        uri.host.isEmpty ||
        (uri.scheme != 'https' && !isLoopback(uri))) {
      throw AiException.invalidEndpoint;
    }
    try {
      final response = _transport?.call(request) ?? _send(request, idleTimeout);
      final reply = await waitFor(response).timeout(
        timeout,
        onTimeout: () => throw idleTimeout == null
            ? AiException.timeout
            : AiException.generationTimeout,
      );
      check();
      if (reply.status >= 300 && reply.status < 400) throw AiException.redirect;
      if (utf8.encode(reply.body).length > _maxBytes) {
        throw AiException.invalidResponse;
      }
      return reply;
    } on AiException {
      rethrow;
    } on HandshakeException {
      check();
      throw AiException.handshake;
    } on TimeoutException {
      throw AiException.timeout;
    } on FormatException {
      throw AiException.invalidResponse;
    } catch (_) {
      check();
      throw AiException.offline;
    } finally {
      _client?.close(force: true);
      _client = null;
    }
  }

  Future<AiReply> _send(AiRequest request, Duration? idleTimeout) async {
    // Only retry opening the connection. Never replay a submitted POST.
    final uri = request.uri;
    final local = isLoopback(uri);
    final port = !local && HttpClient.findProxyFromEnvironment(uri) == 'DIRECT'
        ? macSystemConnectPort(uri)
        : null;
    late HttpClientRequest out;
    for (var attempt = 0; ; attempt++) {
      request.onConnectionAttempt?.call(attempt + 1);
      check();
      final client = _client = HttpClient()
        ..connectionTimeout = Duration(seconds: idleTimeout == null ? 10 : 25);
      if (local) {
        client.findProxy = (_) => 'DIRECT';
      } else if (port != null) {
        client.findProxy = (_) => 'PROXY 127.0.0.1:$port';
      }
      try {
        out = await client.openUrl(request.method, uri);
        if (_client != client) throw AiException.cancelled;
        break;
      } on IOException catch (e) {
        check();
        if (local ||
            attempt >= 2 ||
            _client != client ||
            (e is! SocketException && e is! HandshakeException)) {
          rethrow;
        }
        client.close(force: true);
        await waitFor(
          Future<void>.delayed(Duration(milliseconds: 500 << attempt)),
        );
        check();
        if (_client != client) throw AiException.cancelled;
      }
    }
    check();
    request.onConnectionAttempt?.call(0);
    check();
    out.followRedirects = false;
    out.persistentConnection = false;
    request.headers.forEach(out.headers.set);
    if (request.body case final body?) {
      final bytes = utf8.encode(body);
      out.contentLength = bytes.length;
      out.add(bytes);
    }
    final headers = out.close();
    final input = idleTimeout == null
        ? await headers
        : await headers.timeout(
            idleTimeout,
            onTimeout: () => throw AiException.firstResponseTimeout,
          );
    if (input.statusCode >= 300 && input.statusCode < 400) {
      throw AiException.redirect;
    }
    if (input.contentLength > _maxBytes) throw AiException.invalidResponse;
    var received = 0;
    // A slow but active stream must not hit the old one-minute request timer.
    final body = idleTimeout == null
        ? input
        : input.timeout(
            idleTimeout,
            onTimeout: (sink) => sink.addError(
              received == 0
                  ? AiException.firstResponseTimeout
                  : AiException.streamIdle,
            ),
          );
    final bounded = body
        .map((chunk) {
          check();
          received += chunk.length;
          if (received > _maxBytes) throw AiException.invalidResponse;
          return chunk;
        })
        .transform(utf8.decoder);
    if (input.headers.contentType?.mimeType == 'text/event-stream') {
      final buffer = StringBuffer();
      var terminal = false;
      final fields = <String>[];
      await for (final line in bounded.transform(const LineSplitter())) {
        buffer.writeln(line);
        if (line.startsWith('data:')) {
          if (request.onEvent != null && input.statusCode == 200) {
            fields.add(line.substring(5).trimLeft());
          }
          terminal = RegExp(
            r'"type"\s*:\s*"(response\.(?:completed|failed|incomplete)|error)"',
          ).hasMatch(line);
        }
        if (line.isEmpty && fields.isNotEmpty) {
          request.onEvent!(fields.join('\n'));
          fields.clear();
        }
        if (terminal && line.isEmpty) break;
      }
      return AiReply(input.statusCode, buffer.toString());
    }
    return AiReply(input.statusCode, await bounded.join());
  }
}

bool isLoopback(Uri uri) =>
    (uri.scheme == 'http' || uri.scheme == 'https') &&
    const {'127.0.0.1', '::1', 'localhost'}.contains(uri.host);

/// Pin every key to its exact origin and path. A copied full completions URL
/// is normalized once, before it can become part of a protected credential.
String normalizeAiBase(AiProvider provider, String input) {
  final value = input.trim().replaceFirst(RegExp(r'/+$'), '');
  if (provider != AiProvider.custom) {
    if (value != provider.baseUrl) throw AiException.invalidEndpoint;
    return value;
  }
  if (value.length > 1024 ||
      !RegExp(r'^https?://[A-Za-z0-9.\-\[\]:]+(?:/[A-Za-z0-9._~/-]*)?$')
          .hasMatch(value) ||
      value.split('/').any((s) => s == '.' || s == '..')) {
    throw AiException.invalidEndpoint;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.port <= 0 ||
      uri.port > 65535 ||
      (uri.scheme == 'http' && !isLoopback(uri)) ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.hasQuery) {
    throw AiException.invalidEndpoint;
  }
  final base = uri.host == 'localhost' && uri.scheme == 'http'
      ? uri.replace(host: '127.0.0.1')
      : uri;
  return base
      .toString()
      .replaceFirst(RegExp(r'/chat/completions$'), '')
      .replaceFirst(RegExp(r'/+$'), '');
}
