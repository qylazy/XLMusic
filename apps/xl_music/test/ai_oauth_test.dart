import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:xl_music/src/ai/ai_connections.dart';

const _plan = AiProvider.chatgpt;
const _resource = 'https://api.openai.com/v1';
const _issuer = 'https://auth.openai.com';
const _scopes =
    'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
String _part(Object value) => _b64(utf8.encode(jsonEncode(value)));

String _encodeInt(BigInt number) {
  final hex = number
      .toRadixString(16)
      .padLeft(2 * ((number.bitLength + 7) ~/ 8), '0');
  return _b64([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

// Sign synthetic OIDC fixtures with an ephemeral, test-only key pair. No
// service, browser, user profile or actual Keychain is accessed by these tests.
class _Issuer {
  _Issuer() {
    final random = Random.secure();
    final rng = pc.FortunaRandom()
      ..seed(
        pc.KeyParameter(
          Uint8List.fromList(List.generate(32, (_) => random.nextInt(256))),
        ),
      );
    final generator = pc.RSAKeyGenerator()
      ..init(
        pc.ParametersWithRandom(
          pc.RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
          rng,
        ),
      );
    final pair = generator.generateKeyPair();
    signer = pc.Signer('SHA-256/RSA')
      ..init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(pair.privateKey));
    keys = jsonEncode({
      'keys': [
        {
          'kid': 'fixture',
          'alg': 'RS256',
          'kty': 'RSA',
          'use': 'sig',
          'n': _encodeInt(pair.publicKey.modulus!),
          'e': _encodeInt(pair.publicKey.exponent!),
        },
      ],
    });
  }
  late final pc.Signer signer;
  late final String keys;
  String issue(Map<String, dynamic> claims, {bool tamper = false}) {
    final encoded =
        '${_part({'kid': 'fixture', 'alg': 'RS256'})}.${_part(claims)}';
    final bytes = (signer.generateSignature(
      Uint8List.fromList(ascii.encode(encoded)),
    ) as pc.RSASignature).bytes;
    if (tamper) bytes[0] ^= 1;
    return '$encoded.${_b64(bytes)}';
  }
}

class _Flow {
  _Flow(this.dir, this.issuer) {
    ai = create();
  }
  final Directory dir;
  final _Issuer issuer;
  late final AiConnections ai;
  DateTime now = DateTime.utc(2026, 12, 19);
  String? stored;
  String client = 'oaiapp_example';
  final calls = <AiRequest>[];
  final urls = <Uri>[];
  final status = <int>[];
  final promptOpened = Completer<void>();
  final claims = <String, dynamic>{};
  bool callbackDenied = false;
  bool noClient = false;
  bool wait = false;
  bool tampered = false;
  bool restricted = false;
  bool noModels = false;
  int revokeStatus = 200;
  AiReply? renewal;
  AiReply? completion;
  AiReply? jwks;
  final holding = Completer<void>();
  final release = Completer<void>();
  bool pauseRenew = false;
  bool pauseRevoke = false;

  Future<void> pause() {
    holding.complete();
    return release.future;
  }

  int exchangeCount = 0;
  Map<String, String> get query => urls.last.queryParameters;

  AiConnections create() => AiConnections(
    root: dir,
    nativeCall: native,
    transport: request,
    clock: () => now,
  );
  Future<Object?> native(String method, Map<String, Object?> args) async {
    switch (method) {
      case 'aiSecretRead':
        return stored;
      case 'aiSecretWrite':
        stored = args['value'] as String;
      case 'aiOpenExternal':
        urls.add(Uri.parse(args['url'] as String));
        if (urls.last.host != 'auth.openai.com') return null;
        if (!promptOpened.isCompleted) promptOpened.complete();
        if (wait) return null;
        final callback = Uri.parse(query['redirect_uri']!);
        final http = HttpClient()..findProxy = (_) => 'DIRECT';
        try {
          for (final params in [
            {'code': 'irrelevant', 'state': 'invalid'},
            {
              'state': query['state']!,
              if (callbackDenied)
                'error': 'access_denied'
              else
                'code': 'test-code',
              if (!noClient) 'client_id': client,
            },
          ]) {
            final call = await http.getUrl(
              callback.replace(queryParameters: params),
            );
            final incoming = await call.close();
            status.add(incoming.statusCode);
            await incoming.drain<void>();
          }
        } finally {
          http.close(force: true);
        }
      default:
        throw StateError('unexpected native call');
    }
    return null;
  }

  Future<AiReply> request(AiRequest req) async {
    calls.add(req);
    switch (req.uri.toString()) {
      case '$_issuer/api/accounts/oauth/token':
        final form = Uri.splitQueryString(req.body!);
        if (form['grant_type'] == 'refresh_token' && pauseRenew) {
          await pause();
        }
        if (form['grant_type'] == 'refresh_token' && renewal != null) {
          return renewal!;
        }
        final seconds = now.millisecondsSinceEpoch ~/ 1000;
        exchangeCount++;
        return AiReply(
          200,
          jsonEncode({
            'access_token': 'access-$exchangeCount',
            if (!restricted) 'refresh_token': 'refresh-$exchangeCount',
            'expires_in': 3600,
            'token_type': 'Bearer',
            'scope': restricted ? 'openid email profile' : _scopes,
            'earliest_refresh_at': seconds + 3580,
            'id_token': issuer.issue({
              'iss': _issuer,
              'aud': client,
              'sub': 'subject-$client',
              'email': 'fixture@example.invalid',
              'iat': seconds,
              'exp': seconds + 3600,
              'nonce': query['nonce'],
              ...claims,
            }, tamper: tampered),
          }),
        );
      case '$_issuer/.well-known/jwks.json':
        return jwks ?? AiReply(200, issuer.keys);
      case '$_resource/models':
        return AiReply(
          200,
          jsonEncode({
            'models': [
              {
                'visibility': 'hidden',
                'slug': 'hidden',
                'display_name': 'Hidden',
              },
              if (!noModels) ...[
                {
                  'visibility': 'list',
                  'slug': 'first',
                  'display_name': 'Model 1',
                },
                {
                  'visibility': 'list',
                  'slug': 'second',
                  'display_name': 'Model 2',
                  'supported_reasoning_levels': [
                    {'effort': 'high'},
                    'low',
                  ],
                },
              ],
            ],
          }),
        );
      case '$_resource/responses':
        req.onEvent?.call('{"type":"response.created"}');
        req.onEvent?.call(
          '{"type":"response.reasoning.delta","delta":"hidden"}',
        );
        req.onEvent?.call('{"type":"response.output_text.delta","delta":"OK"}');
        return completion ??
            const AiReply(
              200,
              'data: {"type":"response.output_text.delta","delta":"OK"}\n\ndata: {"type":"response.completed","response":{"status":"completed"}}\n\n',
            );
      case '$_issuer/api/accounts/oauth/revoke':
        if (pauseRevoke) await pause();
        return AiReply(revokeStatus);
      default:
        throw StateError('unexpected route');
    }
  }
}

void main() {
  late _Issuer issuer;
  late _Flow f;
  setUpAll(() {
    issuer = _Issuer();
  });
  setUp(() async {
    f = _Flow(await Directory.systemTemp.createTemp('xl-ai-oidc.'), issuer);
  });
  tearDown(() async {
    f.ai.dispose();
    await f.dir.delete(recursive: true);
  });

  test(
    'dynamic PKCE, loopback state, signed ID, model catalog, SSE and revoke',
    () async {
      await f.ai.connectChatGpt();
      final q = f.query;
      expect(f.status, [400, 200]);
      expect(f.urls.single.origin, _issuer);
      expect(f.urls.single.path, '/api/accounts/authorize');
      expect(q['resource'], _resource);
      expect(q['scope'], _scopes);
      expect(q['client_id'], 'dynamic_agent_client');
      expect(q['agent_name_hint'], 'XLMusic');
      expect(q['ext_agent_host_id'], startsWith('urn:uuid:'));
      expect(
        q['redirect_uri'],
        matches(RegExp(r'^http://127\.0\.0\.1:[0-9]+/auth/callback$')),
      );
      expect(q['code_challenge_method'], 'S256');
      final grant = Uri.splitQueryString(f.calls.first.body!);
      expect(grant['client_id'], f.client);
      expect(grant['resource'], _resource);
      expect(grant['redirect_uri'], q['redirect_uri']);
      expect(grant['code'], 'test-code');
      expect(
        _b64(sha256.convert(ascii.encode(grant['code_verifier']!)).bytes),
        q['code_challenge'],
      );
      expect(f.calls[1].uri.path, '/.well-known/jwks.json');
      expect(f.calls[1].headers, isEmpty);
      expect(f.calls[2].headers['authorization'], 'Bearer access-1');
      expect(f.ai.accounts.single.label, contains('fixture@example.invalid'));
      expect(f.ai.showPlanWelcome, isTrue);
      await f.ai.acknowledgePlan();
      expect(f.ai.state(_plan).models, ['first', 'second']);
      expect(f.ai.state(_plan).modelLabel, 'Model 1');
      await expectLater(
        f.ai.save(_plan, model: 'hidden'),
        throwsA(AiException.invalidModel),
      );
      await f.ai.save(_plan, model: 'second');
      expect(await f.ai.generate('ping'), 'OK');
      expect(f.calls.last.uri.path, '/v1/responses');
      expect(f.calls.last.headers['accept'], 'text/event-stream');
      expect(jsonDecode(f.calls.last.body!), containsPair('stream', true));
      expect(jsonDecode(f.calls.last.body!), containsPair('store', false));
      expect(jsonDecode(f.calls.last.body!), containsPair('model', 'second'));
      expect(jsonDecode(f.calls.last.body!), isNot(contains('reasoning')));
      expect(f.ai.state(_plan).effortsFor('second'), ['high', 'low']);
      await expectLater(
        f.ai.save(_plan, effort: 'xhigh'),
        throwsA(AiException.invalidModel),
      );
      await f.ai.save(_plan, effort: 'high');
      await f.ai.generate('ping');
      expect(jsonDecode(f.calls.last.body!)['reasoning'], {'effort': 'high'});

      await f.ai.disconnect(_plan);
      expect(f.calls.last.uri.path, '/api/accounts/oauth/revoke');
      expect(Uri.splitQueryString(f.calls.last.body!), {
        'client_id': f.client,
        'token': 'refresh-1',
        'token_type_hint': 'refresh_token',
      });
      expect(f.ai.state(_plan).configured, isFalse);
      expect(f.stored, isNot(contains('tokens')));
      final index = f.dir
          .listSync(recursive: true)
          .whereType<File>()
          .map((v) => v.readAsStringSync())
          .join();
      for (final secret in [
        'fixture@example.invalid',
        'access-1',
        'refresh-1',
        f.client,
        q['nonce']!,
      ]) {
        expect(index, isNot(contains(secret)));
      }
      final other = f.create();
      addTearDown(other.dispose);
      f.noClient = true;
      await other.connectChatGpt();
      expect(f.query['client_id'], f.client);
      expect(f.query.containsKey('agent_name_hint'), isFalse);
      expect(f.query['ext_agent_host_id'], q['ext_agent_host_id']);
      expect(f.query['nonce'], isNot(q['nonce']));
      expect(f.query['state'], isNot(q['state']));
      expect(other.showPlanWelcome, isFalse);
      expect(other.state(_plan).model, 'second');
      expect(other.state(_plan).effort, 'high');
      await other.save(_plan, model: 'first');
      expect(other.state(_plan).effort, isEmpty);
      await other.manageUsage();
      expect(f.urls.last.toString(), 'https://chatgpt.com/settings/usage');
    },
  );

  test(
    'same email does not merge registrations or replace an existing identity',
    () async {
      final first = f.client;
      await f.ai.connectChatGpt();
      final a = f.stored;
      f.client = 'oaiapp_other';
      await expectLater(
        f.ai.connectChatGpt(),
        throwsA(AiException.loginFailed),
      );
      expect(f.stored, a);
      await f.ai.connectChatGpt(newAccount: true);
      expect(f.ai.accounts.length, 2);
      expect(f.ai.accounts.first.label, isNot(f.ai.accounts.last.label));
      expect(f.ai.activeAccount, 1);
      await f.ai.switchAccount(0);
      expect(f.ai.activeAccount, 0);
      expect(f.calls.last.headers['authorization'], 'Bearer access-1');
      f.client = first;
      f.claims['sub'] = 'someone-else';
      final saved = f.stored;
      await expectLater(
        f.ai.connectChatGpt(),
        throwsA(AiException.loginFailed),
      );
      expect(f.query['id_token_hint'], isNotEmpty);
      expect(f.stored, saved);
    },
  );

  test('nonce, issuer, audience, expiry, signature and explicit denial reject the grant', () async {
    for (final overrides in [
      {'nonce': 'wrong'},
      {'aud': 'wrong'},
      {'iss': 'https://wrong.invalid'},
      {'exp': 1},
      {'azp': 'wrong'},
      {'nbf': 9999999999},
    ]) {
      f.claims
        ..clear()
        ..addAll(overrides);
      await expectLater(
        f.ai.connectChatGpt(),
        throwsA(AiException.loginFailed),
      );
      expect(f.stored, isNull);
    }
    f.claims.clear();
    f.tampered = true;
    await expectLater(f.ai.connectChatGpt(), throwsA(AiException.loginFailed));
    expect(f.stored, isNull);
    final count = f.calls.length;
    f.noClient = true;
    await expectLater(f.ai.connectChatGpt(), throwsA(AiException.loginFailed));
    f.callbackDenied = true;
    await expectLater(f.ai.connectChatGpt(), throwsA(AiException.loginDenied));
    expect(f.calls.length, count);
    expect(f.stored, isNull);
  });

  test('identity-only sign-in retains the registered client but cannot run inference', () async {
    f.restricted = true;
    await expectLater(f.ai.connectChatGpt(), throwsA(AiException.noPlan));
    expect(f.ai.planSignedIn, isTrue);
    expect(f.ai.state(_plan).configured, isFalse);
    await expectLater(f.ai.generate('test'), throwsA(AiException.noPlan));
    expect(f.calls.length, 2);
    f.restricted = false;
    await f.ai.connectChatGpt();
    expect(f.query['prompt'], 'consent');
    expect(f.query['client_id'], f.client);
    expect(f.ai.state(_plan).configured, isTrue);
  });

  test(
    'near-expiry refresh respects earliest time and rotates once before access',
    () async {
      await f.ai.connectChatGpt();
      f.now = f.now.add(const Duration(seconds: 3550));
      expect(await f.ai.generate('test'), 'OK');
      expect(f.exchangeCount, 1);
      f.now = f.now.add(const Duration(seconds: 40));
      expect(await f.ai.generate('test'), 'OK');
      expect(f.exchangeCount, 2);
      expect(f.calls.last.headers['authorization'], 'Bearer access-2');
      final renew = f.calls.lastWhere(
        (request) => request.uri.path.endsWith('token'),
      );
      expect(Uri.splitQueryString(renew.body!), {
        'grant_type': 'refresh_token',
        'refresh_token': 'refresh-1',
        'client_id': f.client,
        'resource': _resource,
      });
      expect(f.stored, contains('refresh-2'));
      expect(f.stored, isNot(contains('refresh-1')));
      f.now = f.now.add(const Duration(hours: 1));
      f.renewal = const AiReply(503);
      await expectLater(f.ai.generate('test'), throwsA(AiException.offline));
      expect(f.stored, contains('refresh-2'));
      f.renewal = const AiReply(400, '{"error":"invalid_grant"}');
      await expectLater(
        f.ai.generate('test'),
        throwsA(AiException.loginExpired),
      );
      expect(f.stored, isNot(contains('tokens')));
      expect(f.ai.state(_plan).configured, isFalse);
    },
  );

  test(
    'ChatGPT previews only public text and rejects incomplete answers',
    () async {
      await f.ai.connectChatGpt();
      final chunks = <String>[];
      var accepted = false;
      final meter = AiUsageMeter(
        maxOutputTokens: 100,
        onAccepted: () => accepted = true,
        onText: chunks.add,
      );
      expect(await f.ai.generate('test', meter: meter), 'OK');
      expect(accepted, isTrue);
      expect(chunks, ['OK']);
      f.completion = const AiReply(
        200,
        'data: {"type":"response.output_text.delta","delta":"OK"}\n\n',
      );
      await expectLater(
        f.ai.generate('again', meter: meter),
        throwsA(AiException.invalidResponse),
      );
    },
  );

  test(
    'missing models, interrupted streams, plan limits and failed revocation',
    () async {
      f.noModels = true;
      await expectLater(f.ai.connectChatGpt(), throwsA(AiException.noModels));
      expect(f.ai.state(_plan).configured, isTrue);
      expect(f.ai.state(_plan).models, isEmpty);
      f.noModels = false;
      await f.ai.refreshModels();
      f.completion = const AiReply(
        200,
        'data: {"type":"response.output_text.delta","delta":"partial"}\n\n',
      );
      await expectLater(f.ai.test(_plan), throwsA(AiException.invalidResponse));
      expect(f.ai.state(_plan).tested, isFalse);
      f.completion = const AiReply(
        200,
        'data: {"type":"response.failed","response":{"error":{"code":"model_not_found"}}}\n\n',
      );
      await expectLater(
        f.ai.generate('test'),
        throwsA(AiException.planModelUnavailable),
      );
      f.completion = const AiReply(429);
      await expectLater(f.ai.generate('test'), throwsA(AiException.planLimit));
      f.revokeStatus = 503;
      await expectLater(
        f.ai.disconnect(_plan),
        throwsA(AiException.revocationUnconfirmed),
      );
      expect(f.ai.planSignedIn, isFalse);
      expect(f.stored, isNot(contains('tokens')));
      expect(f.calls.where((r) => r.uri.path.endsWith('revoke')).length, 2);
    },
  );

  test(
    'cancel during refresh commits the new token but never sends the prompt',
    () async {
      await f.ai.connectChatGpt();
      f.now = f.now.add(const Duration(hours: 1));
      f.pauseRenew = true;
      final pending = f.ai.generate('test');
      await f.holding.future;
      f.ai.cancel();
      f.release.complete();
      await expectLater(pending, throwsA(AiException.cancelled));
      expect(f.stored, contains('refresh-2'));
      expect(f.stored, isNot(contains('refresh-1')));
      expect(f.calls.where((r) => r.uri.path.endsWith('responses')), isEmpty);
      expect(await f.ai.generate('test'), 'OK');
      expect(f.calls.last.headers['authorization'], 'Bearer access-2');
    },
  );

  test('cancel a pending revoke still removes local tokens and reports a pending remote grant', () async {
    await f.ai.connectChatGpt();
    f.pauseRevoke = true;
    final pending = f.ai.disconnect(_plan);
    await f.holding.future;
    f.ai.cancel();
    await expectLater(pending, throwsA(AiException.revocationUnconfirmed));
    expect(f.ai.planSignedIn, isFalse);
    expect(f.stored, isNot(contains('tokens')));
    f.release.complete();
    await expectLater(f.ai.generate('test'), throwsA(AiException.loginExpired));
  });

  test('verification outage preserves a rotating grant, nested revocation clears it without revealing details', () async {
    await f.ai.connectChatGpt();
    f.now = f.now.add(const Duration(hours: 1));
    f.jwks = const AiReply(503);
    await expectLater(f.ai.generate('test'), throwsA(AiException.offline));
    expect(f.calls.where((r) => r.uri.path.endsWith('token')), hasLength(1));
    expect(f.stored, contains('refresh-1'));
    f.jwks = null;
    f.renewal = const AiReply(
      401,
      '{"error":{"code":"refresh_token_reused","message":"secret-value"}}',
    );
    await expectLater(f.ai.generate('test'), throwsA(AiException.loginExpired));
    expect(
      AiException.loginExpired.toString(),
      isNot(contains('secret-value')),
    );
    expect(f.stored, isNot(contains('tokens')));
  });

  test('cancel stops the loopback listener without a late exchange', () async {
    f.wait = true;
    final operation = f.ai.connectChatGpt();
    await f.promptOpened.future;
    f.ai.cancel();
    await expectLater(operation, throwsA(AiException.cancelled));
    expect(f.stored, isNull);
    expect(f.calls, isEmpty);
    final http = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => http.close(force: true));
    await expectLater(
      http.getUrl(Uri.parse(f.query['redirect_uri']!)),
      throwsA(isA<SocketException>()),
    );
  });
}
