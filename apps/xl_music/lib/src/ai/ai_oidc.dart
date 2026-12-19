part of 'ai_oauth.dart';

// JWT segments and JWK integers omit padding by definition.
Uint8List _decodeSegment(String value) =>
    base64Url.decode(base64Url.normalize(value));

typedef _Identity = ({String subject, String? email});

/// The issuer and JWKS endpoint come from the OpenAI discovery document,
/// never from an untrusted ID token or from a custom model endpoint.
/// https://auth.openai.com/.well-known/openid-configuration
Future<List<dynamic>> _readKeySet(AiOperation operation) async {
  final reply = await operation.send(
    AiRequest(Uri.parse('$_issuer/.well-known/jwks.json')),
  );
  reply.requireSuccess();
  final keys = reply.json['keys'];
  if (keys is! List || keys.isEmpty) throw AiException.loginFailed;
  return keys;
}

Future<_Identity> _verifyIdToken(
  AiOperation operation,
  String token,
  String clientId,
  DateTime now, {
  String? nonce,
  List<dynamic>? keySet,
}) async {
  try {
    final parts = token.split('.');
    if (parts.length != 3 ||
        parts.any((value) => !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value))) {
      throw AiException.loginFailed;
    }
    final header = jsonDecode(
      utf8.decode(_decodeSegment(parts[0])),
    ) as Map<String, dynamic>;
    final kid = _value(header['kid']);
    if (header['alg'] != 'RS256' ||
        header.containsKey('crit') ||
        header.containsKey('b64')) {
      throw AiException.loginFailed;
    }
    final keys = keySet ?? await _readKeySet(operation);
    final key = keys.whereType<Map<String, dynamic>>().singleWhere(
      (k) => k['kid'] == kid,
    );
    if (key['kty'] != 'RSA' ||
        (key['alg'] ?? 'RS256') != 'RS256' ||
        (key['use'] ?? 'sig') != 'sig' ||
        (key.containsKey('key_ops') &&
            !(key['key_ops'] as List).contains('verify'))) {
      throw AiException.loginFailed;
    }
    BigInt decodeInteger(String field) {
      final bytes = _decodeSegment(_value(key[field]));
      return BigInt.parse(
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        radix: 16,
      );
    }

    final publicKey = pc.RSAPublicKey(decodeInteger('n'), decodeInteger('e'));
    final signature = _decodeSegment(parts[2]);
    if (publicKey.modulus!.bitLength < 2048 ||
        signature.length != (publicKey.modulus!.bitLength + 7) ~/ 8) {
      throw AiException.loginFailed;
    }
    final signer = pc.Signer('SHA-256/RSA')
      ..init(false, pc.PublicKeyParameter<pc.RSAPublicKey>(publicKey));
    if (!signer.verifySignature(
      Uint8List.fromList(ascii.encode('${parts[0]}.${parts[1]}')),
      pc.RSASignature(signature),
    )) {
      throw AiException.loginFailed;
    }

    final claims = jsonDecode(
      utf8.decode(_decodeSegment(parts[1])),
    ) as Map<String, dynamic>;
    final seconds = now.millisecondsSinceEpoch ~/ 1000;
    final exp = claims['exp'];
    final iat = claims['iat'];
    final nbf = claims['nbf'];
    final audience = claims['aud'];
    final multiple = audience is List && audience.length > 1;
    if (claims['iss'] != _issuer ||
        !(audience == clientId ||
            (audience is List &&
                audience.every((a) => a is String) &&
                audience.contains(clientId))) ||
        ((multiple || claims.containsKey('azp')) &&
            claims['azp'] != clientId) ||
        (nonce != null && claims['nonce'] != nonce) ||
        exp is! int ||
        exp <= seconds ||
        iat is! int ||
        iat > seconds + 60 ||
        iat >= exp ||
        (nbf != null && (nbf is! int || nbf > seconds + 60))) {
      throw AiException.loginFailed;
    }
    final sub = _value(claims['sub']);
    if (sub.length > 255) throw AiException.loginFailed;
    final email = claims['email'];
    return (
      subject: sub,
      email:
          email is String &&
              email.length <= 254 &&
              _opaque.hasMatch(email) &&
              email.contains('@')
          ? email
          : null,
    );
  } on AiException {
    rethrow;
  } catch (_) {
    throw AiException.loginFailed;
  }
}
