import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/ai/ai_connections.dart';

void main() {
  test(
    'request log keeps only inference metadata and prunes at exactly 30 days',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-usage');
      addTearDown(() => root.delete(recursive: true));
      var time = DateTime(2026, 3, 1, 11, 30);
      String? saved;
      var reply = const AiReply(
        200,
        '{"usage":{"prompt_tokens":45,"completion_tokens":22},"choices":[{"message":{"content":"private answer"}}]}',
      );
      AiConnections make() {
        final ai = AiConnections(
          root: root,
          clock: () => time,
          nativeCall: (method, args) async {
            if (method == 'aiSecretWrite') saved = args['value'] as String;
            if (method == 'aiSecretRead') return saved;
            return null;
          },
          transport: (_) async => reply,
        );
        addTearDown(ai.dispose);
        return ai;
      }

      final ai = make();
      await ai.save(AiProvider.deepseek, apiKey: 'private-key');
      expect(ai.usage.rows, isEmpty);
      await ai.generate('private prompt', purpose: AiPurpose.daily);
      expect(ai.usage.rows.single.tokens, 67);
      expect(ai.usage.rows.single.estimated, isFalse);
      time = time.add(const Duration(hours: 3));
      reply = const AiReply(
        200,
        '{"choices":[{"message":{"content":"unspecified"}}]}',
      );
      await ai.test(AiProvider.deepseek);
      expect(ai.usage.rows.first.estimated, isTrue);
      reply = const AiReply(503, 'service unavailable');
      await expectLater(
        ai.generate('another private prompt'),
        throwsA(isA<AiException>()),
      );
      expect(ai.usage.rows.first.tokens, isNull);
      expect(ai.usage.rows.first.outcome, AiOutcome.failed);
      final file = File('${root.path}/ai-connections-v1/requests.jsonl');
      expect(await file.readAsString(), isNot(contains('private')));
      time = time.add(const Duration(days: 29, hours: 21));
      final again = make();
      await again.load();
      expect(again.usage.rows, hasLength(2));
      expect(await file.readAsString(), isNot(contains('daily')));
      time = time.add(const Duration(hours: 3));
      await again.usage.refresh();
      expect(again.usage.rows, isEmpty);
      expect(await file.readAsString(), isEmpty);
    },
  );
}
