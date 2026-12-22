import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/ai/ai_connections.dart';

import 'package:xl_music/src/ai/ai_transport.dart' show AiOperation;

void main() {
  late Directory directory;
  late AiConnections connections;
  late AiTransport transport;
  final secure = <String, String>{};
  final requests = <AiRequest>[];
  final calls = <String>[];

  Future<Object?> native(String method, Map<String, Object?> args) async {
    calls.add(method);
    final provider = args['provider'] as String;
    switch (method) {
      case 'aiSecretRead':
        return secure[provider];
      case 'aiSecretWrite':
        secure[provider] = args['value'] as String;
      case 'aiSecretDelete':
        secure.remove(provider);
      default:
        fail('Unexpected native call');
    }
    return null;
  }

  AiConnections make() => AiConnections(
    root: directory,
    nativeCall: native,
    transport: (request) async {
      requests.add(request);
      return transport(request);
    },
  );

  setUp(() async {
    requests.clear();
    secure.clear();
    calls.clear();
    directory = await Directory.systemTemp.createTemp('xl-ai-test.');
    transport = (_) async =>
        const AiReply(200, '{"choices":[{"message":{"content":"OK"}}]}');
    connections = make();
  });

  tearDown(() async {
    connections.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'cold start is passive and only the provider hint leaves secure storage',
    () async {
      const service = AiProvider.custom;
      await connections.load();
      expect(calls, isEmpty);
      expect(requests, isEmpty);
      await connections.save(
        service,
        apiKey: 'fixture-secret',
        model: 'my-custom-model',
        baseUrl: 'https://fixture.invalid/v1/chat/completions/',
      );
      expect(connections.selected, service);
      expect(requests, isEmpty);
      final files = directory
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.readAsStringSync())
          .join();
      expect(files, contains('"custom"'));
      for (final text in [
        'my-custom-model',
        'fixture-secret',
        'fixture.invalid',
      ]) {
        expect(files, isNot(contains(text)));
      }
      calls.clear();
      final other = make();
      addTearDown(other.dispose);
      await other.load();
      expect(calls, isEmpty);
      expect(other.selected, service);
      expect(other.state(service).model, isEmpty);
      await other.prepare(service);
      expect(other.state(service).model, 'my-custom-model');
      expect(other.state(service).baseUrl, 'https://fixture.invalid/v1');
      await other.save(service, model: 'model-2');
      expect(await other.generate('hello world'), 'OK');
      expect(requests.single.headers['authorization'], 'Bearer fixture-secret');
      expect(requests.single.body, contains('model-2'));
      expect(requests.single.body, isNot(contains('fixture-secret')));
      expect(
        requests.single.uri.toString(),
        'https://fixture.invalid/v1/chat/completions',
      );
      await other.disconnect(service);
      expect(secure, isEmpty);
      expect(other.state(service).configured, isFalse);
      await expectLater(
        other.generate('again'),
        throwsA(AiException.needsSetup),
      );
      expect(requests.length, 1);
    },
  );

  test('messages, responses and cloud chat are separate protocols with separate keys', () async {
    transport = (request) async => switch (request.uri.pathSegments.last) {
      'responses' => const AiReply(
        200,
        '{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"OK"}]}]}',
      ),
      'messages' => const AiReply(
        200,
        '{"content":[{"type":"text","text":"OK"}]}',
      ),
      'chat' => const AiReply(200, '{"done":true,"message":{"content":"OK"}}'),
      _ => const AiReply(200, '{"choices":[{"message":{"content":"OK"}}]}'),
    };
    for (final provider in AiProvider.values.where(
      (p) => p.acceptsKey && p != AiProvider.custom,
    )) {
      final key = 'test-key-${provider.name}';
      await connections.save(provider, apiKey: key);
      await connections.test(provider);
      expect(connections.state(provider).tested, isTrue);
      final request = requests.last;
      final data = jsonDecode(request.body!) as Map<String, dynamic>;
      expect(data['model'], provider.defaultModel);
      expect(request.method, 'POST');
      expect(request.uri.host, Uri.parse(provider.baseUrl).host);
      expect(request.uri.query, isEmpty);
      expect(request.body, isNot(contains(key)));
      expect(request.body, contains('Reply with OK only.'));
      expect(request.uri.path, startsWith(Uri.parse(provider.baseUrl).path));
      expect(data['stream'], isFalse);
      if (provider == AiProvider.anthropic) {
        expect(request.headers['x-api-key'], key);
        expect(request.headers.containsKey('authorization'), isFalse);
        expect(request.headers['anthropic-version'], '2023-06-01');
        expect(data['max_tokens'], isPositive);
      } else {
        expect(request.headers['authorization'], 'Bearer $key');
      }
      if (provider == AiProvider.openai || provider == AiProvider.doubao) {
        expect(request.uri.pathSegments.last, 'responses');
        expect(data['input'], isList);
        expect(data['store'], isFalse);
      } else {
        expect(data['messages'], isList);
        if (provider == AiProvider.ollama) {
          expect(request.uri.path, '/api/chat');
        }
      }
    }
    expect(secure.containsKey('chatgpt'), isFalse);
    await connections.select(AiProvider.gemini);
    expect(connections.selected, AiProvider.gemini);
    await connections.disconnect(AiProvider.gemini);
    await expectLater(
      connections.generate('test'),
      throwsA(AiException.needsSetup),
    );
    expect(secure.containsKey('openai'), isTrue);
  });

  test('endpoint is pinned to a provider and previously saved key', () async {
    const p = AiProvider.custom;
    await connections.save(
      p,
      apiKey: 'testing',
      model: 'foo',
      baseUrl: 'https://model.invalid/v1',
    );
    for (final url in [
      'http://example.com',
      'ftp://localhost',
      'https://a:b@host',
      'https://host?key=123',
      'https://host#test',
      'https://host/%2f',
      'https://host/../outside',
      'http://127.0.0.1.invalid',
      'http://localhost:99999',
      'https://host/\npath',
    ]) {
      await expectLater(
        connections.save(p, baseUrl: url),
        throwsA(AiException.invalidEndpoint),
      );
    }
    await expectLater(
      connections.save(p, baseUrl: 'https://model.invalid/other'),
      throwsA(AiException.changedEndpoint),
    );
    await expectLater(
      connections.save(
        AiProvider.openai,
        apiKey: 'unsent',
        baseUrl: 'https://model.invalid',
      ),
      throwsA(AiException.invalidEndpoint),
    );
    await expectLater(
      connections.save(AiProvider.openai, apiKey: 'bad\nkey'),
      throwsA(AiException.invalidKey),
    );
    await expectLater(
      connections.save(AiProvider.openai, apiKey: 'k', model: ''),
      throwsA(AiException.invalidModel),
    );
    await expectLater(
      connections.save(AiProvider.chatgpt, apiKey: 'unsent'),
      throwsA(AiException.invalidKey),
    );
    await expectLater(
      connections.generate('x' * 32001),
      throwsA(AiException.promptTooLong),
    );
    // A damaged or cross-provider credential must never be forwarded.
    secure['openai'] = secure[p.name]!;
    await expectLater(
      connections.test(AiProvider.openai),
      throwsA(AiException.storage),
    );
    expect(requests, isEmpty);
  });

  test('provider errors and storage failures never echo secrets', () async {
    const p = AiProvider.deepseek;
    const secret = 'private-fixture';
    final bad = AiConnections(
      root: directory,
      nativeCall: (_, _) async => throw StateError(secret),
    );
    addTearDown(bad.dispose);
    await expectLater(
      bad.save(p, apiKey: secret, model: 'stub'),
      throwsA(AiException.storage),
    );
    await connections.save(p, apiKey: secret);
    await connections.test(p);
    for (final item in <int, AiException>{
      200: AiException.invalidResponse,
      302: AiException.redirect,
      401: AiException.rejected,
      429: AiException.rateLimit,
      503: AiException.serverUnavailable,
    }.entries) {
      transport = (_) async => AiReply(item.key, secret);
      await expectLater(connections.test(p), throwsA(item.value));
      expect(item.value.toString(), isNot(contains(secret)));
      expect(connections.state(p).tested, isFalse);
    }
    transport = (_) async => AiReply(200, 'a' * (2 * 1024 * 1024 + 1));
    await expectLater(
      connections.test(p),
      throwsA(AiException.invalidResponse),
    );
    transport = (_) async => throw SocketException(secret);
    await expectLater(connections.test(p), throwsA(AiException.offline));
  });

  test('an unavailable model can be changed without exposing or resending the key to another host', () async {
    const provider = AiProvider.deepseek;
    await connections.save(provider, apiKey: 'test-key');
    transport = (_) async => const AiReply(
      400,
      '{"error":{"code":"model_not_found","message":"test-key"}}',
    );
    await expectLater(
      connections.test(provider),
      throwsA(AiException.modelUnavailable),
    );
    expect(requests, hasLength(1));
    expect(connections.state(provider).configured, isTrue);
    expect(connections.state(provider).tested, isFalse);
    await connections.save(provider, model: 'updated-model');
    transport = (_) async =>
        const AiReply(200, '{"choices":[{"message":{"content":"OK"}}]}');
    await connections.test(provider);
    expect(requests.last.headers['authorization'], 'Bearer test-key');
    expect(jsonDecode(requests.last.body!)['model'], 'updated-model');
    expect(connections.state(provider).tested, isTrue);
  });

  test(
    'busy and cancellation do not permit concurrent actions or late success',
    () async {
      const p = AiProvider.deepseek;
      await connections.save(p, apiKey: 'stub');
      final other = make();
      addTearDown(other.dispose);
      final started = Completer<void>();
      final delayed = Completer<AiReply>();
      transport = (request) {
        started.complete();
        return delayed.future;
      };
      final test = connections.test(p);
      await started.future;
      expect(connections.busy, p);
      await expectLater(
        connections.save(p, apiKey: 'conflict'),
        throwsA(AiException.busy),
      );
      await expectLater(other.disconnect(p), throwsA(AiException.busy));
      connections.cancel();
      await expectLater(test, throwsA(AiException.cancelled));
      delayed.complete(
        const AiReply(200, '{"choices":[{"message":{"content":"OK"}}]}'),
      );
      expect(connections.busy, isNull);
      expect(connections.state(p).tested, isFalse);
      expect(secure[p.name], isNot(contains('conflict')));
    },
  );

  test('transport delivers an SSE event before the server completes', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final release = Completer<void>();
    final first = Completer<String>();
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      await server.close(force: true);
    });
    server.listen((request) async {
      await request.drain<void>();
      final response = request.response;
      response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      response.bufferOutput = false;
      final data = utf8.encode(
        'data: {"type":"response.output_text.delta","delta":"旋律"}\r\n\r\n',
      );
      response.add(data.sublist(0, data.length - 8));
      await response.flush();
      response.add(data.sublist(data.length - 8));
      await response.flush();
      await release.future;
      response.write('data: {"type":"response.completed"}\n\n');
      await response.close();
    });
    final operation = AiOperation(null);
    addTearDown(operation.cancel);
    final response = operation.send(
      AiRequest(
        Uri.parse('http://127.0.0.1:${server.port}/responses'),
        onEvent: (data) {
          if (!first.isCompleted) first.complete(data);
        },
      ),
    );
    expect(
      await first.future.timeout(const Duration(seconds: 3)),
      contains('旋律'),
    );
    release.complete();
    expect((await response).body, contains('response.completed'));
  });

  test(
    'loopback compatible services can omit keys and may not redirect',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await server.close(force: true);
      });
      final urls = <Uri>[];
      final seen = <String?>[];
      server.listen((request) async {
        urls.add(request.uri);
        seen.add(request.headers.value('authorization'));
        await request.drain<void>();
        if (urls.length == 1) {
          request.response.write('{"choices":[{"message":{"content":"OK"}}]}');
        } else {
          request.response.statusCode = 307;
          request.response.headers.set('location', '/unexpected');
        }
        await request.response.close();
      });
      final real = AiConnections(root: directory, nativeCall: native);
      addTearDown(real.dispose);
      await real.save(
        AiProvider.custom,
        model: 'test',
        baseUrl: 'http://localhost:${server.port}/v1',
      );
      expect(await real.generate('test'), 'OK');
      await expectLater(real.generate('test'), throwsA(AiException.redirect));
      expect(urls.map((u) => u.path), [
        '/v1/chat/completions',
        '/v1/chat/completions',
      ]);
      expect(seen, [null, null]);
    },
  );
}
