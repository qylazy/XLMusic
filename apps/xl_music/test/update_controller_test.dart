import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/update_card.dart';
import 'package:xl_music/src/release_feed.dart';
import 'package:xl_music/src/update_controller.dart';

import 'review_frame.dart';

final _credential = 'github_pat_${List.filled(43, 'Q').join()}';
const _release = AvailableUpdate(
  version: '0.6.0',
  notes: '优化了歌单加载与播放队列。',
  name: 'XLMusic.zip',
  build: 21,
  length: 58720256,
  signature: 'demo',
  assetId: 11,
  digest: 'digest',
);

class _Feed implements UpdateFeed {
  @override
  final repository = 'qylazy/XLMusic';
  @override
  bool private = true;
  String? saved;
  UpdateIssue? issue;
  AvailableUpdate? update;
  int calls = 0;
  Completer<void>? wait;
  bool failWrite = false;
  PlatformException? installFailure;
  final nativeCalls = <String>[];
  Map<String, Object>? installed;
  @override
  Future<AvailableUpdate?> latest(String? token) async {
    calls++;
    if (wait != null) await wait!.future;
    if (issue != null) throw UpdateException(issue!);
    expect(token, private ? _credential : null);
    return update;
  }

  @override
  Future<Map<String, Object>> installer(
    AvailableUpdate release,
    String? token,
  ) async {
    expect(token, private ? _credential : null);
    expect(release, same(_release));
    return release.installArguments();
  }

  Future<Object?> invoke(String method, Map<String, Object>? args) async {
    nativeCalls.add(method);
    switch (method) {
      case 'available':
        return true;
      case 'writeCredential':
        if (failWrite) throw PlatformException(code: 'credential');
        saved = args!['token'] as String;
      case 'readCredential':
        return saved;
      case 'deleteCredential':
        saved = null;
      case 'install':
        if (installFailure != null) throw installFailure!;
        installed = args;
      case 'openCredentialPage':
        return null;
      default:
        fail('unexpected $method');
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReviewFonts);
  late Directory dir;
  late _Feed feed;
  late DateTime now;
  late File prefs;
  final prompts = <String>[];
  UpdateController create() => UpdateController(
    dir,
    feed: feed,
    call: feed.invoke,
    clock: () => now,
    onNewVersion: prompts.add,
  );

  setUp(() {
    prompts.clear();
    dir = Directory.systemTemp.createTempSync('xl-updates-');
    prefs = File('${dir.path}/update-check-v1.json');
    feed = _Feed();
    now = DateTime.utc(2026, 5, 12, 15, 20);
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test(
    'public upgrade retains opt-out and never reads a private credential',
    () async {
      feed.private = false;
      feed.update = _release;
      prefs.writeAsStringSync(
        jsonEncode({
          'repo': 'QingyChen/XLMusic',
          'private': true,
          'automatic': false,
          'connected': true,
        }),
      );
      final c = create();
      addTearDown(c.dispose);
      await c.load();
      expect(c.automatic, isFalse);
      expect(c.connected, isTrue);
      await c.check(background: true);
      expect(feed.calls, 0);
      await c.check();
      expect(c.phase, UpdatePhase.available);
      expect(feed.installed, isNull);
      await c.install();
      expect(feed.nativeCalls, ['available', 'install']);
    },
  );

  test(
    'public checks retry network failure in an hour then resume daily checks',
    () async {
      feed.private = false;
      final scheduled = <Duration>[];
      await runZoned(
        () async {
          final c = create();
          addTearDown(c.dispose);
          await c.load();
          expect(scheduled.last, UpdateController.startupDelay);
          feed.issue = UpdateIssue.network;
          await c.check(background: true);
          expect(scheduled.last, const Duration(hours: 1));
          feed.issue = null;
          feed.update = _release;
          await c.check(background: true);
          expect(scheduled.last, UpdateController.interval);
          expect(prompts, ['0.6.0']);
          expect(feed.nativeCalls, ['available']);
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, fn) {
            if (duration >= const Duration(seconds: 1)) scheduled.add(duration);
            return parent.createTimer(zone, duration, fn);
          },
        ),
      );
    },
  );

  test('first launch, broken preferences and missing access never contact a private repository', () async {
    for (final corrupt in [
      null,
      '{',
      '{"private":false, "connected":true,"repo":"qylazy/XLMusic"}',
    ]) {
      if (corrupt != null) prefs.writeAsStringSync(corrupt);
      final c = create();
      await Future.wait([c.load(), c.load()]);
      expect(c.ready, isTrue);
      expect(c.connected, isFalse);
      expect(c.canInstall, isTrue);
      await c.check(background: true);
      await c.check(connect: 'not-a-token');
      expect(c.issue, UpdateIssue.credential);
      expect(feed.calls, 0);
      expect(feed.nativeCalls, everyElement('available'));
      c.dispose();
    }
  });

  test('verified private access is stored even for a brand-new repo and disconnected on request', () async {
    final c = create();
    addTearDown(c.dispose);
    await c.load();
    feed.issue = UpdateIssue.permission;
    await c.check(connect: _credential);
    expect(feed.saved, isNull);
    expect(c.checked, isNull);
    expect(c.connected, isFalse);
    feed.issue = UpdateIssue.noRelease;
    await c.check(connect: _credential);
    expect(c.phase, UpdatePhase.current);
    expect(c.issue, UpdateIssue.noRelease);
    expect(c.connected, isTrue);
    expect(c.checked, now);
    expect(dir.listSync(), hasLength(1));
    expect(prefs.readAsStringSync(), isNot(contains(_credential)));
    expect(feed.saved, _credential);
    feed.issue = UpdateIssue.permission;
    await c.check(connect: _credential.replaceAll('Q', 'W'));
    expect(feed.saved, _credential);
    expect(c.issue, UpdateIssue.permission);
    await c.disconnect();
    expect(feed.saved, isNull);
    expect(c.connected, isFalse);
    expect(c.release, isNull);
    expect(c.checked, isNull);
    expect(jsonDecode(prefs.readAsStringSync())['connected'], false);
  });

  test('a storage error never reports a successful connection', () async {
    final c = create();
    addTearDown(c.dispose);
    feed.failWrite = true;
    await c.load();
    await c.check(connect: _credential);
    expect(c.connected, isFalse);
    expect(c.issue, UpdateIssue.storage);
    expect(c.release, isNull);
    expect(feed.saved, isNull);
  });

  test('checks survive restart, use a 24h cadence and notify once without downloading', () async {
    var c = create();
    await c.load();
    await c.check(connect: _credential);
    c.dispose();
    feed.update = _release;
    now = now.add(const Duration(hours: 20));
    final scheduled = <Duration>[];
    await runZoned(
      () async {
        c = create();
        await c.load();
        expect(scheduled.last, const Duration(hours: 4));
        expect(c.connected, isTrue);
        now = now.add(const Duration(hours: 4));
        await c.check(background: true);
        expect(scheduled.last, const Duration(hours: 24));
        expect(c.phase, UpdatePhase.available);
        expect(prompts, ['0.6.0']);
        expect(feed.installed, isNull);
        c.dispose();
        now = now.add(const Duration(hours: 25));
        c = create();
        await c.load();
        expect(scheduled.last, const Duration(seconds: 15));
        await c.check(background: true);
        expect(prompts, ['0.6.0']);
        await c.setAutomatic(false);
        c.dispose();
        c = create();
        await c.load();
        expect(c.automatic, isFalse);
        final before = feed.calls;
        await c.check(background: true);
        expect(feed.calls, before);
        await c.check();
        expect(feed.calls, before + 1);
        expect(feed.installed, isNull);
        expect(prefs.readAsStringSync(), isNot(contains(_credential)));
        c.dispose();
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, fn) {
          if (duration >= const Duration(seconds: 1)) scheduled.add(duration);
          return parent.createTimer(zone, duration, fn);
        },
      ),
    );
  });

  test('single flight, native install and failure recovery never hand a token to Sparkle', () async {
    final c = create();
    addTearDown(c.dispose);
    await c.load();
    feed.update = _release;
    feed.wait = Completer<void>();
    final checking = c.check(connect: _credential);
    await c.check(connect: _credential);
    await c.install();
    expect(feed.calls, 1);
    expect(feed.installed, isNull);
    feed.wait!.complete();
    await checking;
    expect(c.phase, UpdatePhase.available);
    feed.installFailure = PlatformException(code: 'busy');
    await c.install();
    expect(c.issue, UpdateIssue.busy);
    feed.installFailure = null;
    await c.check();
    await c.install();
    expect(c.phase, UpdatePhase.installing);
    expect(feed.installed, _release.installArguments());
    expect(feed.installed.toString(), isNot(contains(_credential)));
    await c.install();
    expect(feed.nativeCalls.where((m) => m == 'install'), hasLength(2));
  });

  test(
    'a deleted credential stops future checks and native installs',
    () async {
      final c = create();
      addTearDown(c.dispose);
      await c.load();
      feed.update = _release;
      await c.check(connect: _credential);
      feed.saved = null;
      await c.install();
      expect(c.issue, UpdateIssue.credential);
      expect(feed.installed, isNull);
      await c.check();
      expect(c.release, isNull);
      expect(feed.calls, 1);
    },
  );

  test(
    'no credential write or scheduler restart after disposal mid-check',
    () async {
      final c = create();
      await c.load();
      feed.wait = Completer<void>();
      final check = c.check(connect: _credential);
      c.dispose();
      feed.wait!.complete();
      await check;
      expect(feed.saved, isNull);
      expect(prefs.existsSync(), isFalse);
    },
  );

  for (final (width, language, brightness) in [
    (320, AppLanguage.english, Brightness.dark),
    (640, AppLanguage.chinese, Brightness.light),
    (1100, AppLanguage.chinese, Brightness.dark),
  ]) {
    testWidgets('about and access dialog remain usable at $width', (
      tester,
    ) async {
      final c = (await tester.runAsync(() async {
        final model = create();
        await model.load();
        return model;
      }))!;
      addTearDown(c.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: musicTheme(brightness),
          builder: (context, child) => AppLanguageScope(
            language: language,
            child: RepaintBoundary(key: key, child: child!),
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(child: UpdateCard(c)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder button(String action) => find.byKey(ValueKey('updates-$action'));
      await tester.ensureVisible(button('connect'));
      await tester.pumpAndSettle();
      await captureReviewFrame(tester, key, 'update-ready-$width');
      await tester.tap(button('connect'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(button('token')).obscureText, isTrue);
      await captureReviewFrame(tester, key, 'update-prompt-$width');
      await tester.enterText(button('token'), 'wrong');
      await tester.ensureVisible(button('validate'));
      await tester.pumpAndSettle();
      await tester.tap(button('validate'));
      await tester.pumpAndSettle();
      expect(c.issue, UpdateIssue.credential);
      expect(feed.calls, 0);
      await tester.tap(
        find.text(language == AppLanguage.chinese ? '取消' : 'Cancel'),
      );
      await tester.pumpAndSettle();
      feed.update = _release;
      await tester.runAsync(() => c.check(connect: _credential));
      await tester.pumpAndSettle();
      await tester.ensureVisible(button('install'));
      await tester.pumpAndSettle();
      expect(button('manage'), findsOneWidget);
      await captureReviewFrame(tester, key, 'update-available-$width');
      expect(tester.takeException(), isNull);
      await tester.tap(button('install'));
      await tester.pump();
      expect(feed.installed, _release.installArguments());
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
