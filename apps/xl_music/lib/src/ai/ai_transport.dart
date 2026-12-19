import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_provider.dart';

typedef AiTransport = Future<AiReply> Function(AiRequest request);

class AiRequest {
  const AiRequest(this.uri, {this.body, this.headers = const {}});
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
      final reply = await waitFor((_transport ?? _send)(request))
          .timeout(timeout);
      check();
      if (reply.status >= 300 && reply.status < 400) throw AiException.redirect;
      if (utf8.encode(reply.body).length > _maxBytes) {
        throw AiException.invalidResponse;
      }
      return reply;
    } on AiException {
      rethrow;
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

  Future<AiReply> _send(AiRequest request) async {
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    if (isLoopback(request.uri)) client.findProxy = (_) => 'DIRECT';
    final out = await client.openUrl(request.method, request.uri);
    check();
    out.followRedirects = false;
    out.persistentConnection = false;
    request.headers.forEach(out.headers.set);
    if (request.body case final body?) {
      final bytes = utf8.encode(body);
      out.contentLength = bytes.length;
      out.add(bytes);
    }
    final input = await out.close();
    if (input.statusCode >= 300 && input.statusCode < 400) {
      throw AiException.redirect;
    }
    if (input.contentLength > _maxBytes) throw AiException.invalidResponse;
    var received = 0;
    final bounded = input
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
      await for (final line in bounded.transform(const LineSplitter())) {
        buffer.writeln(line);
        if (line.startsWith('data:')) {
          terminal = RegExp(
            r'"type"\s*:\s*"(response\.(?:completed|failed|incomplete)|error)"',
          ).hasMatch(line);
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
