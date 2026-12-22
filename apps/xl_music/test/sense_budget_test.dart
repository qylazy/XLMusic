import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/ai/ai_connections.dart';
import 'package:xl_music/src/ai/ai_inference.dart';
import 'package:xl_music/src/ai/ai_transport.dart' show AiOperation;
import 'package:xl_music/src/sense/budget.dart';

const _completion =
    '{"choices":[{"message":{"content":"result"}}],"usage":{"total_tokens":123}}';

void main() {
  late Directory root;
  late File ledger;
  late DateTime now;
  late AiConnections ai;
  late SenseBudget budget;
  late AiTransport respond;
  final requests = <AiRequest>[];

  SenseBudget open() {
    final value = SenseBudget(root, clock: () => now);
    addTearDown(value.dispose);
    return value;
  }

  setUp(() async {
    requests.clear();
    now = DateTime(2026, 12, 20, 23, 59);
    root = await Directory.systemTemp.createTemp('xl-sense-budget-');
    ledger = File('${root.path}/sense-budget.json');
    addTearDown(() => root.delete(recursive: true));
    budget = open();
    final secrets = <Object?, String>{};
    respond = (_) async => const AiReply(200, _completion);
    ai = AiConnections(
      root: root,
      nativeCall: (op, args) async {
        if (op == 'aiSecretRead') return secrets[args['provider']];
        if (op == 'aiSecretWrite') {
          secrets[args['provider']] = args['value'] as String;
        }
        return null;
      },
      transport: (request) {
        requests.add(request);
        return respond(request);
      },
    );
    addTearDown(ai.dispose);
    await ai.save(AiProvider.deepseek, apiKey: 'fixture-private-key');
  });

  test('local testing removes the daily cap without changing the regular allowance', () async {
    await budget.setLimit(3000);
    final local = SenseBudget(root, clock: () => now, localTest: true);
    addTearDown(local.dispose);
    await local.load();
    expect(local.limit, SenseBudget.unlimited);
    await local.generate(ai, '歌' * 40000, AccountOperation());
    expect(jsonDecode(requests.single.body!), isNot(contains('max_tokens')));
    final normal = open();
    await normal.load();
    expect(normal.limit, 3000);
    expect(normal.used, 123);
    await local.setLimit(0);
    final off = SenseBudget(root, clock: () => now, localTest: true);
    addTearDown(off.dispose);
    await off.load();
    expect(off.enabled, isFalse);
  });

  test(
    'custom budgets persist without sending a daily cap as the output size',
    () async {
      for (final value in [1000000, 5000000, 10000000, 2345678]) {
        await budget.setLimit(value);
        final restored = open();
        await restored.load();
        expect(restored.limit, value);
      }
      await budget.generate(ai, 'hello', AccountOperation());
      expect(jsonDecode(requests.single.body!)['max_tokens'], 12000);
      expect(budget.used, 123);
    },
  );

  test('recipient cannot change while loading music from a platform', () async {
    final target = senseTarget(ai);
    await ai.save(AiProvider.openai, apiKey: 'fixture-other-key');
    await ai.select(AiProvider.openai);
    expect(ai.selected, isNot(target.provider));
    await expectLater(
      budget.generate(ai, 'private', AccountOperation(), expected: target),
      throwsA(AiException.needsSetup),
    );
    expect(requests, isEmpty);
    expect(budget.calls, 0);
  });
  test('reconciles actual usage, persists counters only and rolls over without resetting the selected cap', () async {
    expect(budget.limit, 1000000);
    await budget.setLimit(3000);
    expect(
      await budget.generate(ai, 'private prompt', AccountOperation()),
      'result',
    );
    expect(budget.used, 123);
    expect(budget.calls, 1);
    expect(budget.estimated, isFalse);
    expect(
      jsonDecode(requests.single.body!)['max_tokens'],
      3000 - 32 - utf8.encode('private prompt').length,
    );
    final data = jsonDecode(await ledger.readAsString()) as Map;
    expect(
      data.keys,
      unorderedEquals(['day', 'calls', 'limit', 'used', 'estimated']),
    );
    final restored = open();
    await restored.load();
    expect(restored.used, 123);
    expect(restored.limit, 3000);
    now = now.add(const Duration(minutes: 2));
    expect(restored.calls, 0);
    expect(restored.used, 0);
    await restored.generate(ai, 'new request', AccountOperation());
    expect(restored.used, 123);
    expect(restored.calls, 1);
    expect(restored.limit, 3000);
  });

  test(
    'unlimited keeps metering above the highest cap and across restarts',
    () async {
      await budget.setLimit(SenseBudget.unlimited);
      expect(budget.enabled, isTrue);
      respond = (_) async =>
          AiReply(200, _completion.replaceFirst('123', '12001'));
      await budget.generate(ai, 'first', AccountOperation());
      expect(jsonDecode(requests.single.body!), isNot(contains('max_tokens')));
      expect(jsonDecode(await ledger.readAsString())['limit'], 'unlimited');

      final restored = open();
      await restored.load();
      expect(restored.limit, SenseBudget.unlimited);
      expect(restored.used, 12001);
      respond = (_) async => const AiReply(200, _completion);
      await restored.generate(ai, 'next', AccountOperation());
      expect(restored.used, 12124);
      expect(restored.calls, 2);

      for (final limit in [12000, 0]) {
        await restored.setLimit(limit);
        expect(restored.enabled, limit != 0);
        await expectLater(
          restored.generate(ai, 'blocked', AccountOperation()),
          throwsStateError,
        );
        expect(restored.used, 12124);
        expect(restored.calls, 2);
      }
      expect(requests, hasLength(2));

      await restored.setLimit(SenseBudget.unlimited);
      now = now.add(const Duration(minutes: 2));
      expect(restored.used, 0);
      expect(restored.calls, 0);
      await restored.generate(ai, 'new day', AccountOperation());
      expect(restored.limit, SenseBudget.unlimited);
      expect(restored.used, 123);
      expect(restored.calls, 1);
    },
  );

  test('an invalid stored limit never grants unlimited spending', () async {
    await budget.setLimit(6000);
    final data = jsonDecode(await ledger.readAsString()) as Map;
    for (final invalid in [-1, SenseBudget.unlimited, 1, null, 'unknown']) {
      data['limit'] = invalid;
      await ledger.writeAsString(jsonEncode(data));
      final restored = open();
      await restored.load();
      expect(restored.enabled, isFalse);
      await expectLater(
        restored.generate(ai, 'blocked', AccountOperation()),
        throwsStateError,
      );
    }
    expect(requests, isEmpty);
  });

  test(
    'disabled and exhausted limits reject before invoking the model',
    () async {
      await budget.setLimit(0);
      await expectLater(
        budget.generate(ai, 'private', AccountOperation()),
        throwsStateError,
      );
      await expectLater(budget.setLimit(-1), throwsArgumentError);
      await budget.setLimit(3000);
      await expectLater(
        budget.generate(ai, 'x' * 3000, AccountOperation()),
        throwsStateError,
      );
      expect(requests, isEmpty);
      respond = (_) async =>
          AiReply(200, _completion.replaceFirst('123', '2950'));
      await budget.generate(ai, 'private', AccountOperation());
      await expectLater(
        budget.generate(ai, 'next', AccountOperation()),
        throwsStateError,
      );
      expect(requests, hasLength(1));
      expect(budget.used, 2950);
    },
  );

  test('missing usage is visibly estimated, interrupted attempts retain the reservation', () async {
    respond = (_) async => const AiReply(
      200,
      '{"choices":[{"message":{"content":"中文"}}],"usage":{"total_tokens":-1}}',
    );
    await budget.generate(ai, '你好', AccountOperation());
    expect(budget.used, greaterThan(0));
    expect(budget.estimated, isTrue);
    final first = budget.used;
    respond = (_) async => throw const SocketException('offline');
    await expectLater(
      budget.generate(ai, 'hello', AccountOperation()),
      throwsA(AiException.offline),
    );
    expect(budget.used, greaterThan(first));
    final other = open();
    await other.load();
    expect(other.estimated, isTrue);
    expect(other.calls, 2);
  });

  test('reserve before dispatch, block concurrent calls and preserve limit changes while waiting', () async {
    final sent = Completer<void>();
    final pending = Completer<AiReply>();
    respond = (_) {
      sent.complete();
      return pending.future;
    };
    final first = budget.generate(ai, 'private', AccountOperation());
    await sent.future;
    final checkpoint = open();
    await checkpoint.load();
    expect(checkpoint.estimated, isTrue);
    expect(checkpoint.used, greaterThan(384));
    expect(checkpoint.calls, 1);
    await expectLater(
      budget.generate(ai, 'private', AccountOperation()),
      throwsA(AiException.busy),
    );
    await budget.setLimit(0);
    pending.complete(const AiReply(200, _completion));
    await first;
    expect(budget.used, 123);
    expect(budget.limit, 0);
    expect(requests, hasLength(1));
  });

  test('malformed ledger fails closed, pre-dispatch errors release the reservation', () async {
    await ledger.writeAsString('{broken');
    await budget.load();
    expect(budget.limit, 0);
    await budget.setLimit(6000);
    await expectLater(
      budget.generate(ai, ' ', AccountOperation()),
      throwsA(AiException.promptTooLong),
    );
    expect(budget.calls, 0);
    expect(budget.used, 0);
    expect(requests, isEmpty);
  });

  test(
    'daily mixes preserve manual allowance and count actual spend',
    () async {
      await budget.setLimit(12000);
      await budget.generate(
        ai,
        '歌' * 600,
        AccountOperation(),
        keepAvailable: 2400,
      );
      expect(jsonDecode(requests.last.body!)['max_tokens'], 7768);
      await budget.generate(ai, '歌' * 600, AccountOperation());
      expect(jsonDecode(requests.last.body!)['max_tokens'], 10045);
      expect(budget.used, 246);
    },
  );

  test(
    'unlimited metering omits optional limits and preserves effort',
    () async {
      for (final provider in [
        AiProvider.chatgpt,
        AiProvider.openai,
        AiProvider.ollama,
        AiProvider.deepseek,
        AiProvider.anthropic,
      ]) {
        final meter = AiUsageMeter(maxOutputTokens: null);
        late final Map sent;
        final payload = switch (provider) {
          AiProvider.chatgpt => 'data: {"type":"response.completed","response":{"output_text":"ok","usage":{"total_tokens":8765}}}\n\n',
          AiProvider.openai =>
            '{"output_text":"ok","usage":{"total_tokens":8765}}',
          AiProvider.ollama => '{"done":true,"message":{"content":"ok"},"prompt_eval_count":50,"eval_count":8715}',
          AiProvider.anthropic => '{"content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":50,"output_tokens":8715}}',
          _ => '{"choices":[{"message":{"content":"ok"}}],"usage":{"total_tokens":8765}}',
        };
        await requestAiText(
          provider: provider,
          baseUrl: provider.baseUrl,
          model: 'fixture',
          key: 'test',
          prompt: '歌单',
          effort: 'high',
          meter: meter,
          operation: AiOperation((req) async {
            sent = jsonDecode(req.body!) as Map;
            return AiReply(200, payload);
          }),
        );
        expect(sent, isNot(contains('max_output_tokens')));
        expect(sent, isNot(contains('options')));
        if (provider == AiProvider.anthropic) {
          expect(sent['max_tokens'], 4096);
        } else {
          expect(sent, isNot(contains('max_tokens')));
        }
        if (provider == AiProvider.chatgpt) {
          expect(sent['reasoning'], {'effort': 'high'});
        }
        expect(meter.total, 8765);
      }
    },
  );

  test('output limit retains billed usage but never accepts a partial song list', () async {
    final meter = AiUsageMeter(maxOutputTokens: 1840);
    const truncated =
        'data: {"type":"response.output_text.delta","delta":"partial"}\n\n'
        'data: {"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"usage":{"input_tokens":551,"output_tokens":1840,"total_tokens":2391}}}\n\n';
    await expectLater(
      requestAiText(
        provider: AiProvider.chatgpt,
        baseUrl: AiProvider.chatgpt.baseUrl,
        model: 'fixture',
        key: 'test',
        prompt: 'test',
        meter: meter,
        operation: AiOperation((_) async => const AiReply(200, truncated)),
      ),
      throwsA(AiException.outputLimit),
    );
    expect(meter.total, 2391);
  });

  test('an interrupted stream cannot settle with partial token counters', () async {
    final meter = AiUsageMeter(maxOutputTokens: 384);
    const partial =
        'data: {"type":"response.in_progress","response":{"usage":{"total_tokens":11}}}\n\n';
    await expectLater(
      requestAiText(
        provider: AiProvider.chatgpt,
        baseUrl: AiProvider.chatgpt.baseUrl,
        model: 'fixture-model',
        key: 'key',
        prompt: 'prompt',
        meter: meter,
        operation: AiOperation((_) async => const AiReply(200, partial)),
      ),
      throwsA(AiException.invalidResponse),
    );
    expect(meter.sent, isTrue);
    expect(meter.total, isNull);
  });

  test('protocol-specific output limits and usage counters include cached input exactly once', () async {
    for (final (provider, payload, total) in [
      (
        AiProvider.chatgpt,
        'data: {"type":"response.completed","response":{"output_text":"ok","usage":{"total_tokens":39}}}\n\n',
        39,
      ),
      (
        AiProvider.openai,
        '{"output_text":"ok","usage":{"input_tokens":30,"output_tokens":8,"input_tokens_details":{"cached_tokens":7}}}',
        38,
      ),
      (
        AiProvider.anthropic,
        '{"content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":22,"cache_creation_input_tokens":4,"cache_read_input_tokens":3,"output_tokens":8}}',
        37,
      ),
      (
        AiProvider.ollama,
        '{"done":true,"message":{"content":"ok"},"prompt_eval_count":30,"eval_count":6}',
        36,
      ),
      (
        AiProvider.qwen,
        '{"choices":[{"message":{"content":"ok"}}],"usage":{"prompt_tokens":20,"completion_tokens":15}}',
        35,
      ),
    ]) {
      final meter = AiUsageMeter(maxOutputTokens: 384);
      late final Map<String, dynamic> sent;
      final reply = await requestAiText(
        provider: provider,
        baseUrl: provider.baseUrl,
        model: 'fixture-model',
        key: 'key',
        prompt: 'prompt',
        meter: meter,
        operation: AiOperation((req) async {
          sent = jsonDecode(req.body!) as Map<String, dynamic>;
          return AiReply(200, payload);
        }),
      );
      expect(reply, 'ok');
      expect(meter.total, total);
      expect(
        sent['max_output_tokens'] ??
            sent['max_tokens'] ??
            sent['options']['num_predict'],
        384,
      );
    }
  });
}
