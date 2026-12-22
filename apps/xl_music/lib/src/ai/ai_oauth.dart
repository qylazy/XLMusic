import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart' as pc;

import 'ai_provider.dart';
import 'ai_transport.dart';

part 'ai_oidc.dart';

const _resource = 'https://api.openai.com/v1';
const _issuer = 'https://auth.openai.com';
const _dynamic = 'dynamic_agent_client';
const _direct = 'chatgpt.tokens.use.direct';
const _callbackPath = '/auth/callback';
const _requiredScopes = {'resource.invoke', _direct};
final _opaque = RegExp(r'^[!-~]{1,32768}$');
final _client = RegExp(r'^[a-zA-Z0-9_.-]{1,256}$');
final _random = Random.secure();

String _challenge(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');
String _randomString() =>
    _challenge(List.generate(32, (_) => _random.nextInt(256)));
String newAiHostId() {
  final bytes = List.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final id = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  return 'urn:uuid:${id.substring(0, 8)}-${id.substring(8, 12)}-${id.substring(12, 16)}-${id.substring(16, 20)}-${id.substring(20)}';
}

String _value(dynamic raw) {
  if (raw is! String || !_opaque.hasMatch(raw)) throw AiException.loginFailed;
  return raw;
}

bool _validClient(String id) => _client.hasMatch(id) && id != _dynamic;

typedef _Grant = ({String code, String? clientId});

/// Bind first. The system browser returns only to this invocation's loopback
/// port. Unrelated browser traffic cannot consume or complete the attempt.
final class _Callback {
  _Callback(this.server, this.state) {
    server.idleTimeout = const Duration(seconds: 5);
    server.listen(
      _receive,
      onError: (Object _) {
        if (!result.isCompleted) result.completeError(AiException.loginFailed);
      },
    );
    unawaited(result.future.then<void>((_) {}, onError: (Object _) {}));
  }

  final HttpServer server;
  final String state;
  final result = Completer<_Grant>();
  bool _claimed = false;
  Uri get uri => Uri.http('127.0.0.1:${server.port}', _callbackPath);

  Future<void> _receive(HttpRequest request) async {
    final response = request.response;
    response.persistentConnection = false;
    response.headers
      ..contentType = ContentType('text', 'plain', charset: 'utf-8')
      ..set('cache-control', 'no-store')
      ..set('referrer-policy', 'no-referrer')
      ..set('content-security-policy', "default-src 'none'");
    _Grant? grant;
    AiException? failure;
    try {
      final target = request.uri;
      if (_claimed ||
          request.method != 'GET' ||
          request.headers.value('host') != uri.authority ||
          target.hasAuthority ||
          target.hasScheme ||
          target.hasFragment ||
          target.path != _callbackPath ||
          target.query.length > 8192 ||
          request.contentLength > 0 ||
          request.headers.chunkedTransferEncoding) {
        response.statusCode = 400;
        return;
      }
      final params = target.queryParametersAll;
      if (params['state'] case [String received] when received == state) {
        _claimed = true;
      } else {
        response.statusCode = 400;
        return;
      }
      final q = target.queryParameters;
      if (params.values.any((values) => values.length != 1) ||
          (q.containsKey('iss') && q['iss'] != _issuer)) {
        failure = AiException.loginFailed;
      } else if (q.containsKey('error')) {
        failure = q['error'] == 'access_denied'
            ? AiException.loginDenied
            : AiException.loginFailed;
      } else if (q['code'] case final String code when _opaque.hasMatch(code)) {
        grant = (code: code, clientId: q['client_id']);
      } else {
        failure = AiException.loginFailed;
      }
      response.write(
        failure == null
            ? '请返回 XLMusic 完成登录。\nReturn to XLMusic to finish signing in.'
            : '登录未完成，请返回 XLMusic。\nReturn to XLMusic to try again.',
      );
    } catch (_) {
      response.statusCode = 400;
    } finally {
      try {
        await response.close().timeout(const Duration(seconds: 1));
      } catch (_) {
        // Closing this disposable tab must not discard an accepted callback.
      }
      if (!result.isCompleted) {
        if (grant != null) result.complete(grant);
        if (failure != null) result.completeError(failure);
      }
    }
  }
}

/// One registration per issued client ID and verified subject. Never use claims
/// from the access token to identify the user or select an account.
final class PlanSession {
  PlanSession._({
    required this.clientId,
    required this.subject,
    required this.email,
    required this._tokens,
    required this.model,
    this.effort = "",
  });
  final String clientId;
  final String subject;
  final String? email;
  _Tokens? _tokens;
  String model;
  String effort;
  final levels = <String, List<String>>{};

  factory PlanSession.restore(Map<String, dynamic> value) {
    final client = _value(value['client']);
    if (!_validClient(client)) throw AiException.storage;
    final raw = value['tokens'];
    return PlanSession._(
      clientId: client,
      subject: _value(value['subject']),
      email: value['email'] as String?,
      tokens: raw == null ? null : _Tokens.restore(raw as Map<String, dynamic>),
      model: value['model'] as String,
      effort: value['effort'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'client': clientId,
    'subject': subject,
    'email': email,
    if (_tokens != null) 'tokens': _tokens!.toJson(),
    'model': model,
    if (effort.isNotEmpty) 'effort': effort,
  };

  bool get signedIn => _tokens != null;
  bool get connected => _tokens?.allowed == true;
  String get access => _tokens?.access ?? (throw AiException.loginExpired);
  bool due(DateTime now) {
    final set = _tokens;
    if (set == null) throw AiException.loginExpired;
    final ms = now.millisecondsSinceEpoch;
    return ms >= max(set.earliestMs, set.expiresMs - 60000) ||
        ms >= set.expiresMs;
  }

  void clear() {
    _tokens = null;
  }
}

final class _Tokens {
  _Tokens(
    this.access,
    this.refresh,
    this.idToken,
    this.expiresMs,
    this.earliestMs,
    this.scope,
  );

  final String access, refresh, idToken, scope;
  final int expiresMs, earliestMs;
  bool get allowed => _permits(scope);

  static bool _permits(String scopes) =>
      _requiredScopes.every(scopes.split(' ').contains);

  factory _Tokens.restore(Map<String, dynamic> value) => _Tokens(
    _value(value['access']),
    _refresh(value['refresh'], _scope(value['scope'])),
    _value(value['id']),
    value['expires'] as int,
    value['earliest'] as int,
    _scope(value['scope']),
  );

  factory _Tokens.issue(
    Map<String, dynamic> data,
    DateTime now, [
    _Tokens? previous,
  ]) {
    final expires = data['expires_in'];
    if (expires is! int ||
        expires <= 0 ||
        expires > 86400 ||
        data['token_type'] is! String ||
        (data['token_type'] as String).toLowerCase() != 'bearer') {
      throw AiException.loginFailed;
    }
    final earliest = data['earliest_refresh_at'];
    final earliestMs = switch (earliest) {
      int value when value >= 1000000000000 => value,
      int value => value * 1000,
      String value => DateTime.tryParse(value)?.millisecondsSinceEpoch ?? 0,
      _ => 0,
    };
    final scopes = _scope(data['scope'] ?? previous?.scope);
    return _Tokens(
      _value(data['access_token']),
      _refresh(data['refresh_token'], scopes),
      _value(data['id_token'] ?? previous?.idToken),
      now.millisecondsSinceEpoch + expires * 1000,
      earliestMs,
      scopes,
    );
  }

  // The person can sign in while declining plan usage and offline access.
  // Keep their verified identity so a new consent request uses the same client.
  static String _refresh(dynamic raw, String scopes) =>
      !_permits(scopes) && (raw == null || raw == '') ? '' : _value(raw);

  static String _scope(dynamic raw) {
    if (raw is! String || raw.length > 8192) throw AiException.loginFailed;
    return raw;
  }

  Map<String, dynamic> toJson() => {
    'access': access,
    'refresh': refresh,
    'id': idToken,
    'expires': expiresMs,
    'earliest': earliestMs,
    'scope': scope,
  };
}

/// Registration, sign-in, model directory, renewal and revocation all belong
/// to the same selected ChatGPT workspace. No CLI credential discovery.
final class PlanAuth {
  PlanAuth(this._operation, this._now);
  final AiOperation _operation;
  final DateTime Function() _now;

  Future<PlanSession> signIn(
    String host,
    PlanSession? previous,
    Future<void> Function(String) open,
  ) async {
    final state = _randomString();
    final nonce = _randomString();
    final verifier = _randomString();
    final listener = _Callback(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0, backlog: 8),
      state,
    );
    final redirect = listener.uri.toString();
    final _Grant grant;
    try {
      _operation.check();
      final url = Uri.https('auth.openai.com', '/api/accounts/authorize', {
        'response_type': 'code',
        'client_id': previous?.clientId ?? _dynamic,
        if (previous == null) 'agent_name_hint': 'XLMusic',
        if (previous != null && previous.signedIn && !previous.connected)
          'prompt': 'consent',
        if (previous?._tokens case final tokens?)
          'id_token_hint': tokens.idToken,
        'ext_agent_host_id': host,
        'redirect_uri': redirect,
        'scope': 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct',
        'resource': _resource,
        'state': state,
        'nonce': nonce,
        'code_challenge_method': 'S256',
        'code_challenge': _challenge(
          sha256.convert(ascii.encode(verifier)).bytes,
        ),
      });
      await _operation
          .waitFor(open(url.toString()))
          .timeout(const Duration(seconds: 15));
      grant = await _operation
          .waitFor(listener.result.future)
          .timeout(const Duration(minutes: 3));
    } finally {
      await listener.server.close(force: true);
    }
    final clientId = grant.clientId ?? previous?.clientId;
    if (clientId == null ||
        !_validClient(clientId) ||
        (previous != null && previous.clientId != clientId)) {
      throw AiException.loginFailed;
    }
    final data = await _token({
      'grant_type': 'authorization_code',
      'code': grant.code,
      'client_id': clientId,
      'code_verifier': verifier,
      'redirect_uri': redirect,
      'resource': _resource,
    });
    final tokens = _Tokens.issue(data, _now());
    final identity = await _verifyIdToken(
      _operation,
      tokens.idToken,
      clientId,
      _now(),
      nonce: nonce,
    );
    if (previous != null && identity.subject != previous.subject) {
      throw AiException.loginFailed;
    }
    return PlanSession._(
      clientId: clientId,
      subject: identity.subject,
      email: identity.email ?? previous?.email,
      tokens: tokens,
      model: previous?.model ?? '',
      effort: previous?.effort ?? '',
    );
  }

  Future<Map<String, dynamic>> _token(Map<String, String> form) async {
    final reply = await _operation.send(_form('token', form));
    if (reply.status == 200) return reply.json;
    if (reply.status == 400 || reply.status == 401 || reply.status == 403) {
      final payload = reply.json;
      final error = payload['error'];
      final code = error is Map ? error['code'] : error ?? payload['code'];
      if (form['grant_type'] == 'refresh_token' &&
          const {
            'invalid_grant',
            'invalid_refresh_token',
            'token_expired',
            'refresh_token_expired',
            'refresh_token_invalidated',
            'refresh_token_reused',
          }.contains(code)) {
        throw AiException.loginExpired;
      }
      throw AiException.loginFailed;
    }
    reply.requireSuccess(plan: true);
    throw AiException.loginFailed;
  }

  AiRequest _form(String method, Map<String, String> form) => AiRequest(
    Uri.https('auth.openai.com', '/api/accounts/oauth/$method'),
    headers: const {
      'content-type': 'application/x-www-form-urlencoded',
      'accept': 'application/json',
    },
    body: Uri(queryParameters: form).query,
  );

  Future<void> renew(PlanSession session) async {
    final tokens = session._tokens;
    if (tokens == null) throw AiException.loginExpired;
    // Resolve the verification keys before consuming a rotating grant. A JWKS
    // outage must not strand a new token in an unverified, unpersisted state.
    final keys = await _readKeySet(_operation);
    final data = await _token({
      'grant_type': 'refresh_token',
      'client_id': session.clientId,
      'refresh_token': tokens.refresh,
      'resource': _resource,
    });
    final issued = _Tokens.issue(data, _now(), tokens);
    if (data['id_token'] != null) {
      final identity = await _verifyIdToken(
        _operation,
        issued.idToken,
        session.clientId,
        _now(),
        keySet: keys,
      );
      if (identity.subject != session.subject) throw AiException.loginExpired;
    }
    session._tokens = issued;
  }

  Future<Map<String, String>> models(PlanSession session) async {
    final reply = await _operation.send(
      AiRequest(
        Uri.parse('$_resource/models'),
        headers: {
          'accept': 'application/json',
          'authorization': 'Bearer ${session.access}',
        },
      ),
    );
    reply.requireSuccess(plan: true);
    final list = reply.json['models'];
    if (list is! List) throw AiException.invalidResponse;
    final result = <String, String>{};
    for (final item in list) {
      if (item
          case {
            'visibility': 'list',
            'slug': final String slug,
            'display_name': final String name,
          }
          when slug.length <= 128 &&
              _opaque.hasMatch(slug) &&
              name.trim().isNotEmpty &&
              name.length <= 128) {
        result[slug] = name.trim();
        if (item['supported_reasoning_levels'] case final List raw) {
          final levels = <String>{};
          for (final option in raw) {
            final level = option is Map ? option['effort'] : option;
            if (level is String &&
                const {
                  'none',
                  'minimal',
                  'low',
                  'medium',
                  'high',
                  'xhigh',
                }.contains(level)) {
              levels.add(level);
            }
          }
          session.levels[slug] = List.unmodifiable(levels);
        }
      }
    }
    if (result.isEmpty) throw AiException.noModels;
    return Map.unmodifiable(result);
  }

  Future<bool> revoke(PlanSession session) async {
    final tokens = session._tokens;
    if (tokens == null || tokens.refresh.isEmpty) return true;
    final request = _form('revoke', {
      'token': tokens.refresh,
      'token_type_hint': 'refresh_token',
      'client_id': session.clientId,
    });
    for (var i = 0; i < 2; i++) {
      try {
        final reply = await _operation.send(
          request,
          timeout: const Duration(seconds: 5),
        );
        if (reply.status == 200) return true;
        if (reply.status < 500) return false;
      } on AiException catch (error) {
        if (error != AiException.offline && error != AiException.timeout) {
          return false;
        }
      }
      if (i == 0) await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    return false;
  }
}
