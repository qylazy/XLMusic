import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/ai/ai_connections.dart';
import 'package:xl_music/src/ai/ai_settings.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/design.dart';

Finder _key(String key) => find.byKey(ValueKey('ai-$key'));

void main() {
  final secrets = <String, String>{};
  final native = <String>[];
  final requests = <AiRequest>[];
  late Directory root;
  late AiConnections ai;

  setUp(() async {
    native.clear();
    requests.clear();
    secrets.clear();
    root = await Directory.systemTemp.createTemp('xl-ai-view.');
    ai = AiConnections(
      root: root,
      nativeCall: (method, args) async {
        native.add(method);
        final provider = args['provider'] as String;
        switch (method) {
          case 'aiSecretRead':
            return secrets[provider];
          case 'aiSecretWrite':
            secrets[provider] = args['value'] as String;
          case 'aiSecretDelete':
            secrets.remove(provider);
          default:
            throw StateError('unexpected call');
        }
        return null;
      },
      transport: (req) async {
        requests.add(req);
        return const AiReply(200, '{"status":"completed","output_text":"OK"}');
      },
    );
    await ai.load();
  });

  tearDown(() async {
    ai.dispose();
    await root.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester,
    Size size, {
    bool english = false,
    bool reduced = false,
    bool dark = false,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppLanguageScope(
        language: english ? AppLanguage.english : AppLanguage.chinese,
        child: MaterialApp(
          theme: musicTheme(dark ? Brightness.dark : Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 390,
                child: AiSettingsCard(connections: ai),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_key('open'));
    await tester.pumpAndSettle();
  }

  Future<void> runIO(
    WidgetTester tester,
    Future<void> Function() action,
  ) async {
    await action();
    await tester.pumpAndSettle();
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
      if (i >= 2 && ai.busy == null) break;
    }
    expect(ai.busy, isNull);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'usage dialog displays totals and per-request time, model and purpose',
    (tester) async {
      await open(tester, const Size(390, 600));
      await tester.runAsync(() async {
        await ai.save(
          AiProvider.openai,
          apiKey: 'test-key',
          model: 'usage-test',
        );
        await ai.test(AiProvider.openai);
      });
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('AI 请求明细'));
      await tester.pumpAndSettle();
      expect(find.text('连接测试'), findsOneWidget);
      expect(find.textContaining('usage-test'), findsOneWidget);
      expect(find.textContaining('tokens · 1 次'), findsNWidgets(2));
      expect(
        find.textContaining(RegExp(r'\d{4}-\d\d-\d\d \d\d:\d\d:\d\d')),
        findsOneWidget,
      );
      await tester.tap(find.text('今天'));
      await tester.pumpAndSettle();
      expect(find.text('成功'), findsOneWidget);
      await tester.binding.setSurfaceSize(const Size(320, 275));
      await tester.pumpAndSettle();
      await tester.drag(find.text('今天'), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(find.text("成功").hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'desktop plan and API forms have independent settings and no automatic requests',
    (tester) async {
      await open(tester, const Size(1030, 720));
      expect(_key('authorize'), findsOneWidget);
      expect(native, isEmpty);
      expect(requests, isEmpty);
      await tester.tap(_key('nav-openai'));
      await tester.pumpAndSettle();
      expect(_key('authorize'), findsNothing);
      expect(tester.widget<TextField>(_key('key')).obscureText, isTrue);
      expect(
        tester.widget<TextField>(_key('model')).controller!.text,
        AiProvider.openai.defaultModel,
      );
      await tester.enterText(_key('key'), 'private-test-key');
      await tester.enterText(_key('model'), 'test-model');
      await runIO(tester, () => tester.tap(_key('save')));
      expect(ai.selected, AiProvider.openai);
      expect(ai.state(AiProvider.openai).model, 'test-model');
      expect(requests, isEmpty);
      expect(tester.widget<TextField>(_key('key')).controller!.text, isEmpty);
      await runIO(tester, () => tester.tap(_key('test')));
      expect(ai.state(AiProvider.openai).tested, isTrue);
      expect(jsonDecode(requests.single.body!)['model'], 'test-model');
      await tester.tap(_key('disconnect'));
      await tester.pumpAndSettle();
      await runIO(tester, () => tester.tap(find.text('断开')));
      expect(secrets, isEmpty);
      expect(ai.state(AiProvider.openai).configured, isFalse);
      await tester.tap(_key('close'));
      await tester.pumpAndSettle();
      expect(_key('key'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wide dark dialog can reach every provider and never copies draft keys',
    (tester) async {
      await open(tester, const Size(850, 550), dark: true, english: true);
      expect(find.text('Continue with ChatGPT'), findsOneWidget);
      await tester.tap(_key('nav-ollama'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('key'), 'unsaved');
      for (final provider in AiProvider.values.where(
        (p) => p.acceptsKey && p != AiProvider.ollama,
      )) {
        final item = _key('nav-${provider.name}');
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(_key('key')).controller!.text, isEmpty);
        expect(
          tester.widget<TextField>(_key('model')).controller!.text,
          provider.defaultModel,
        );
        expect(tester.takeException(), isNull);
      }
      expect(_key('endpoint'), findsOneWidget);
      expect(find.text('Base URL'), findsOneWidget);
      expect(native, isEmpty);
      expect(requests, isEmpty);
    },
  );

  for (final size in [
    const Size(320, 275),
    const Size(390, 600),
    const Size(600, 410),
  ]) {
    testWidgets('compact $size adapts with reduced motion', (tester) async {
      await open(tester, size, english: true, reduced: true, dark: true);
      expect(_key('provider'), findsOneWidget);
      await tester.tap(_key('provider'));
      await tester.pumpAndSettle();
      final api = find.text('OpenAI');
      await tester.ensureVisible(api);
      await tester.pumpAndSettle();
      await tester.tap(api);
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('model'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_key('model')).controller!.text,
        AiProvider.openai.defaultModel,
      );
      expect(native, isEmpty);
      expect(requests, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
