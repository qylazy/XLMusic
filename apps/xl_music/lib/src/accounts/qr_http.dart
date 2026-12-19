import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'connection.dart';
import 'models.dart';

typedef QrTransport = Future<QrResponse> Function(
  QrRequest request,
  AccountOperation op,
);

final class QrRequest {
  const QrRequest(
    this.uri, {
    this.method = 'GET',
    this.headers = const {},
    this.body,
  });

  final Uri uri;
  final String method;
  final Map<String, String> headers;
  final List<int>? body;
}

final class QrResponse {
  const QrResponse(
    this.status,
    this.bytes, {
    this.headers = const {},
    this.cookies = const {},
  });

  final int status;
  final List<int> bytes;
  final Map<String, List<String>> headers;
  final Map<String, String> cookies;

  String get text {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw invalidAccountResponse;
    }
  }
}

const _maxQrBytes = 6 * 1024 * 1024;
const _qrTimeout = Duration(seconds: 15);
const _qrTooLarge = AccountException(
  AccountErrorCode.invalidResponse,
  '音乐平台响应超过 6 MiB',
);
const _invalidQrRequest = AccountException(
  AccountErrorCode.invalidInput,
  '扫码登录请求格式无效',
);

QrTransport qrTransportFor(List<String> hosts) {
  final allowedHosts = {for (final host in hosts) host.toLowerCase()};
  return (request, op) async {
    op.check();
    final uri = request.uri;
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.port != HttpClient.defaultHttpsPort ||
        uri.authority.contains('@') ||
        !allowedHosts.contains(uri.host)) {
      throw const AccountException(AccountErrorCode.forbidden, '扫码登录地址不受信任');
    }
    final requestHeaders = Map<String, String>.of(request.headers);
    if (requestHeaders.keys.any(
      (name) => name.toLowerCase() == HttpHeaders.hostHeader,
    )) {
      throw _invalidQrRequest;
    }

    HttpClient? client;
    void Function()? removeCancel;
    var closed = false;
    void close() {
      closed = true;
      client?.close(force: true);
    }

    try {
      final activeClient = client = HttpClient();
      activeClient
        ..connectionTimeout = _qrTimeout
        ..autoUncompress = false
        ..findProxy = (_) => 'DIRECT';
      removeCancel = op.onCancel(close);
      op.check();

      Future<QrResponse> send() async {
        final outgoing = await activeClient.openUrl(request.method, uri);
        // A connection can finish opening after the operation has ended.
        if (closed) {
          close();
          throw accountCancelled;
        }
        outgoing.followRedirects = false;
        outgoing.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        requestHeaders.forEach(outgoing.headers.set);
        if (request.body case final body?) {
          outgoing.contentLength = body.length;
          outgoing.add(body);
        }
        return _readQrResponse(await outgoing.close());
      }

      return await op.wait(send().timeout(_qrTimeout));
    } on AccountException {
      rethrow;
    } on TimeoutException {
      throw const AccountException(AccountErrorCode.timeout, '扫码登录请求超时，请稍后重试');
    } on TlsException {
      throw const AccountException(AccountErrorCode.network, '无法验证音乐平台的安全连接');
    } on FormatException {
      throw _invalidQrRequest;
    } on ArgumentError {
      throw _invalidQrRequest;
    } catch (_) {
      throw const AccountException(AccountErrorCode.network, '无法连接音乐平台，请稍后重试');
    } finally {
      removeCancel?.call();
      if (!closed) close();
    }
  };
}

Future<QrResponse> _readQrResponse(HttpClientResponse response) async {
  if (response.contentLength > _maxQrBytes) throw _qrTooLarge;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > _maxQrBytes) throw _qrTooLarge;
    bytes.add(chunk);
  }

  final headers = <String, List<String>>{};
  response.headers.forEach((name, values) {
    headers[name.toLowerCase()] = List.unmodifiable(values);
  });
  final cookies = <String, String>{};
  for (final entry
      in headers[HttpHeaders.setCookieHeader] ?? const <String>[]) {
    final attributes = entry.indexOf(';');
    final pair = attributes < 0 ? entry : entry.substring(0, attributes);
    final separator = pair.indexOf('=');
    if (separator <= 0) continue;
    final name = pair.substring(0, separator).trim();
    if (name.isEmpty) continue;
    try {
      final cookie = Cookie(name, pair.substring(separator + 1).trim());
      cookies[cookie.name] = cookie.value;
    } on FormatException {
      continue;
    }
  }

  return QrResponse(
    response.statusCode,
    bytes.takeBytes(),
    headers: Map.unmodifiable(headers),
    cookies: Map.unmodifiable(cookies),
  );
}
