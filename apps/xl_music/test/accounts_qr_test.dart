import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';

const netease = AccountPlatform.netease;
const qq = AccountPlatform.qq;
const credential = 'fake-private-cookie';
const profile = AccountProfile('private-profile-id', '测试账号');
const confirmation = QrPoll(QrPhase.confirmed, credential: credential);
const offline = AccountException(AccountErrorCode.network, '网络不可用');
const rejected = AccountException(AccountErrorCode.unauthorized, '登录凭据已失效');

Matcher accountError(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

final class FakeQrProvider implements QrAccountProvider {
  @override
  final methods = const {'app': '音乐 App', 'wechat': '微信'};
  @override
  final hosts = const ['qr.example.test'];

  final starts = <String>[];
  final reads = <String>[];
  final pages = <(String, String?, int, int)>[];
  final image = Uint8List.fromList([1, 2, 3]);
  Duration ttl = const Duration(seconds: 2);
  Duration interval = const Duration(milliseconds: 1);
  int polls = 0;
  FutureOr<QrChallenge> Function(String, AccountOperation)? onStart;
  FutureOr<QrPoll> Function(AccountOperation)? onPoll;
  FutureOr<AccountProfile> Function()? onProfile;
  AccountException? pageError;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async {
    starts.add(method);
    return onStart?.call(method, op) ??
        QrChallenge(
          session: Object(),
          data: 'fake-qr-data',
          image: image,
          ttl: ttl,
          interval: interval,
        );
  }

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async {
    polls++;
    return onPoll?.call(op) ?? confirmation;
  }

  @override
  Future<AccountProfile> profile(String credential, AccountOperation op) async {
    reads.add(credential);
    return onProfile?.call() ??
        const AccountProfile('private-profile-id', '测试账号');
  }

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    pages.add((credential, playlistId, offset, limit));
    if (pageError case final error?) throw error;
    return AccountPage([const AccountItem('1', '项目', '作者')], offset + limit);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late FakeQrProvider adapter;
  late FakeQrProvider qqAdapter;
  late AccountController controller;
  late Map<String, String> secrets;
  late List<(String, String)> calls;
  Future<void> Function()? beforeWrite;
  bool failDelete = false;

  AccountController create({
    bool inMemory = false,
    DateTime Function()? clock,
  }) => AccountController.withDependencies(
    root: inMemory ? null : root,
    qrProviders: {netease: adapter, qq: qqAdapter},
    nativeCall: (method, args) async {
      final platform = args['provider'] as String;
      calls.add((method, platform));
      switch (method) {
        case 'secretRead':
          return secrets[platform];
        case 'secretWrite':
          if (beforeWrite case final hook?) await hook();
          secrets[platform] = args['value'] as String;
        case 'secretDelete':
          if (failDelete) throw PlatformException(code: 'keychain_error');
          secrets.remove(platform);
        case 'webOpen':
        case 'webClose':
        case 'webClear':
          break;
        default:
          fail('Unexpected native method $method');
      }
      return null;
    },
    spotifyTransport: (_, _) async => fail('Unexpected Spotify request'),
    clock: clock ?? () => DateTime.utc(2026, 12, 18),
  );

  Future<void> enable(AccountPlatform platform) async {
    await controller.install(platform);
    await controller.setEnabled(platform, true);
  }

  Future<void> restart() async {
    controller.dispose();
    controller = create();
    await controller.load();
  }

  void useWidgetClock(WidgetTester tester) {
    controller.dispose();
    controller = create(inMemory: true, clock: tester.binding.clock.now);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-qr-test-');
    adapter = FakeQrProvider();
    qqAdapter = FakeQrProvider();
    secrets = {};
    calls = [];
    beforeWrite = null;
    failDelete = false;
    controller = create();
  });

  tearDown(() async {
    controller.dispose();
    await root.delete(recursive: true);
  });

  testWidgets('leaving for a phone scanner cannot extend or revive a QR', (
    tester,
  ) async {
    useWidgetClock(tester);
    await enable(netease);
    final returned = Completer<void>();
    final result = expectLater(
      controller.startQrLogin(netease, scannerHandoff: () => returned.future),
      throwsA(accountError(AccountErrorCode.timeout)),
    );
    await tester.pump();
    final expires = controller.qrLogin(netease)!.expiresAt!;
    await tester.pump(adapter.interval);
    expect(adapter.polls, 0);
    await tester.pump(expires.difference(tester.binding.clock.now()));
    await result;
    expect(controller.qrLogin(netease)?.phase, QrPhase.expired);
    returned.complete();
    await tester.pump();
    expect(adapter.starts, ['app']);
    expect(adapter.polls, 0);
    expect(secrets, isEmpty);
  });

  testWidgets('replacing a suspended scan cannot leak a poll into a new one', (
    tester,
  ) async {
    useWidgetClock(tester);
    await enable(qq);
    final returned = Completer<void>();
    final first = controller.startQrLogin(
      qq,
      scannerHandoff: () => returned.future,
    );
    await tester.pump();
    await tester.pump(qqAdapter.interval);
    final second = controller.startQrLogin(qq, method: 'wechat');
    await tester.pump();
    await first;
    expect(qqAdapter.polls, 0);
    expect(controller.qrLogin(qq)?.method, 'wechat');
    returned.complete();
    await tester.pump(qqAdapter.interval);
    await second;
    expect(qqAdapter.starts, ['app', 'wechat']);
    expect(qqAdapter.polls, 1);
    expect(controller.qrLogin(qq)?.phase, QrPhase.confirmed);
  });

  testWidgets(
    'automatic QR polling is silent until the displayed state changes',
    (tester) async {
      useWidgetClock(tester);
      await enable(netease);
      adapter.interval = const Duration(milliseconds: 200);
      adapter.onPoll = (_) =>
          QrPoll(adapter.polls <= 3 ? QrPhase.waiting : QrPhase.scanned);
      final updates = <QrPhase>[];
      controller.addListener(() {
        final view = controller.qrLogin(netease);
        if (view != null) updates.add(view.phase);
      });
      final pending = controller.startQrLogin(netease);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(adapter.interval);
      }
      expect(adapter.polls, 6);
      expect(updates, [QrPhase.preparing, QrPhase.waiting, QrPhase.scanned]);
      controller.cancelLogin(netease);
      await tester.pump();
      await pending;
    },
  );

  test('authorizes only after confirming, reading the profile and storing the credential', () async {
    expect(controller.qrMethods(netease).keys, ['app', 'wechat']);
    await controller.install(netease);
    await expectLater(
      controller.login(netease),
      throwsA(accountError(AccountErrorCode.inactive)),
    );
    expect(adapter.starts, isEmpty);

    await controller.setEnabled(netease, true);
    await controller.openWebsite(netease);
    expect(adapter.starts, isEmpty);
    final profileRequest = Completer<void>();
    final readProfile = Completer<AccountProfile>();
    final writing = Completer<void>();
    final write = Completer<void>();
    final phases = <QrPhase>{};
    controller.addListener(() {
      if (controller.qrLogin(netease) case final view?) {
        phases.add(view.phase);
        if (view.phase == QrPhase.waiting) {
          expect(view.data, 'fake-qr-data');
          expect(view.image, adapter.image);
          expect(view.expiresAt, DateTime.utc(2026, 12, 18).add(adapter.ttl));
        }
      }
    });
    adapter.onPoll = (_) =>
        adapter.polls == 1 ? const QrPoll(QrPhase.scanned) : confirmation;
    adapter.onProfile = () {
      profileRequest.complete();
      return readProfile.future;
    };
    beforeWrite = () {
      writing.complete();
      return write.future;
    };

    final login = controller.login(netease);
    await profileRequest.future;
    expect(controller.qrLogin(netease)?.phase, QrPhase.verifying);
    expect(controller.qrLogin(netease)?.data, isNull);
    expect(controller.qrLogin(netease)?.pollCount, 2);
    expect(controller.state(netease).authorized, isFalse);
    expect(secrets, isEmpty);
    readProfile.complete(profile);
    await writing.future;
    expect(controller.qrLogin(netease)?.phase, QrPhase.verifying);
    expect(controller.qrLogin(netease)?.message, contains('保存'));
    expect(controller.state(netease).profile, isNull);
    write.complete();
    await login;
    expect(controller.qrLogin(netease)?.pollCount, 2);
    expect(
      phases,
      containsAllInOrder([
        QrPhase.preparing,
        QrPhase.waiting,
        QrPhase.scanned,
        QrPhase.verifying,
        QrPhase.confirmed,
      ]),
    );
    expect(adapter.starts, ['app']);
    expect(adapter.reads, [credential]);
    expect(secrets, {'netease': credential});
    expect(controller.state(netease).profile, profile);
    expect(controller.state(netease).capabilities.canOpenWebsite, isTrue);
    expect(controller.state(netease).capabilities.canControlPlayback, isFalse);
    expect(calls, isNot(contains(('webClose', 'netease'))));

    expect(
      (await controller.playlists(netease, offset: 2, limit: 3)).nextOffset,
      5,
    );
    await controller.tracks(netease, 'list/opaque', limit: 4);
    expect(adapter.pages, [
      (credential, null, 2, 3),
      (credential, 'list/opaque', 0, 4),
    ]);
    await expectLater(
      controller.play(netease, 'track'),
      throwsA(accountError(AccountErrorCode.unsupported)),
    );

    final settings = await File('${root.path}/accounts-v1/netease.json')
        .readAsString();
    for (final value in [credential, profile.id, 'fake-qr-data']) {
      expect(settings, isNot(contains(value)));
    }
    await controller.logout(netease);
    expect(controller.qrLogin(netease), isNull);
    expect(controller.state(netease).authorized, isFalse);
    expect(secrets, isEmpty);
    expect(
      calls,
      containsAll([('webClear', 'netease'), ('secretDelete', 'netease')]),
    );
  });

  test('retries two transient polls, resets the count after a response and then expires', () async {
    await enable(netease);
    adapter.onPoll = (_) => switch (adapter.polls) {
      3 => const QrPoll(QrPhase.waiting),
      6 => const QrPoll(QrPhase.expired),
      _ => throw offline,
    };
    await expectLater(
      controller.login(netease),
      throwsA(accountError(AccountErrorCode.timeout)),
    );
    expect(adapter.polls, 6);
    expect(controller.qrLogin(netease)?.phase, QrPhase.expired);
    expect(controller.qrLogin(netease)?.data, isNull);

    adapter.onPoll = (_) => throw offline;
    await expectLater(
      controller.login(netease),
      throwsA(accountError(AccountErrorCode.network)),
    );
    expect(adapter.polls, 9);
    expect(controller.qrLogin(netease)?.phase, QrPhase.failed);
    expect(secrets, isEmpty);
  });

  test('expires a pending poll without starting another or accepting a late confirmation', () async {
    await enable(netease);
    adapter.ttl = const Duration(milliseconds: 80);
    final late = Completer<QrPoll>();
    final started = Completer<AccountOperation>();
    adapter.onPoll = (op) {
      started.complete(op);
      return late.future;
    };
    final done = expectLater(
      controller.login(netease),
      throwsA(accountError(AccountErrorCode.timeout)),
    );
    final operation = await started.future;
    await done;
    expect(controller.qrLogin(netease)?.phase, QrPhase.expired);
    expect(controller.qrLogin(netease)?.message, contains('未能查到最新扫码状态'));
    expect(controller.qrLogin(netease)?.checking, isFalse);
    expect(operation.check, throwsA(accountError(AccountErrorCode.timeout)));
    expect(adapter.polls, 1);
    late.complete(confirmation);
    await Future<void>.delayed(Duration.zero);
    expect(adapter.reads, isEmpty);
    expect(secrets, isEmpty);
  });

  test('changing methods and closing discard earlier responses', () async {
    await enable(qq);
    final first = Completer<QrChallenge>();
    final second = Completer<QrChallenge>();
    final firstStarted = Completer<AccountOperation>();
    final secondStarted = Completer<AccountOperation>();
    qqAdapter.onStart = (method, op) {
      if (method == 'app') {
        firstStarted.complete(op);
        return first.future;
      }
      secondStarted.complete(op);
      return second.future;
    };
    final old = controller.startQrLogin(qq, method: 'app');
    final oldOperation = await firstStarted.future;
    final current = controller.startQrLogin(qq, method: 'wechat');
    final currentOperation = await secondStarted.future;
    await old;
    expect(
      oldOperation.check,
      throwsA(accountError(AccountErrorCode.cancelled)),
    );
    expect(controller.qrLogin(qq)?.method, 'wechat');
    controller.cancelLogin(qq);
    await current;
    expect(
      currentOperation.check,
      throwsA(accountError(AccountErrorCode.cancelled)),
    );
    first.complete(const QrChallenge(session: 1, data: 'old'));
    second.complete(const QrChallenge(session: 2, data: 'closed'));
    await Future<void>.delayed(Duration.zero);
    expect(controller.qrLogin(qq), isNull);
    expect(qqAdapter.polls, 0);
    expect(secrets, isEmpty);
  });

  test('closing while settings load prevents the start request', () async {
    await enable(netease);
    controller.dispose();
    controller = create();
    final login = controller.login(netease);
    controller.cancelLogin(netease);
    await login;
    expect(controller.qrLogin(netease), isNull);
    expect(adapter.starts, isEmpty);
  });

  testWidgets('limits confirmation to one minute after the scan', (
    tester,
  ) async {
    final local = AccountController.withDependencies(
      nativeCall: (_, _) async => null,
      qrProviders: {netease: adapter},
      clock: tester.binding.clock.now,
    );
    addTearDown(local.dispose);
    adapter.ttl = const Duration(minutes: 2);
    adapter.interval = const Duration(seconds: 2);
    adapter.onPoll = (_) => const QrPoll(QrPhase.scanned);
    await local.install(netease);
    await local.setEnabled(netease, true);
    final result = expectLater(
      local.login(netease),
      throwsA(accountError(AccountErrorCode.timeout)),
    );
    await tester.pump();
    await tester.pump(adapter.interval);
    expect(local.qrLogin(netease)?.phase, QrPhase.scanned);
    expect(
      local.qrLogin(netease)?.expiresAt,
      tester.binding.clock.now().add(const Duration(minutes: 1)),
    );
    await tester.pump(const Duration(seconds: 59));
    expect(local.qrLogin(netease)?.phase, QrPhase.scanned);
    await tester.pump(const Duration(seconds: 1));
    await result;
    expect(local.qrLogin(netease)?.phase, QrPhase.expired);
  });

  testWidgets(
    'coalesces manual checks and preserves the scanned phase and server retry delay',
    (tester) async {
      useWidgetClock(tester);
      await enable(netease);
      adapter.ttl = const Duration(minutes: 2);
      adapter.interval = const Duration(seconds: 5);
      final scanned = Completer<QrPoll>();
      final followUp = Completer<QrPoll>();
      const scanMessage = '已扫码，请确认';
      const backoff = Duration(seconds: 12);
      adapter.onPoll = (_) => switch (adapter.polls) {
        1 => scanned.future,
        2 => throw const AccountException(
          AccountErrorCode.rateLimited,
          '请稍后重试',
          retryAfter: backoff,
        ),
        3 => const QrPoll(QrPhase.waiting, message: '请扫码'),
        _ => followUp.future,
      };
      final result = expectLater(
        controller.login(netease),
        throwsA(accountError(AccountErrorCode.timeout)),
      );
      await tester.pump();
      expect(controller.qrLogin(netease)?.pollCount, 0);
      expect(controller.qrLogin(netease)?.checking, isFalse);
      for (var tap = 0; tap < 3; tap++) {
        controller.requestQrCheck(netease);
      }
      await tester.pump();
      expect(adapter.polls, 1);
      expect(controller.qrLogin(netease)?.checking, isTrue);
      controller.requestQrCheck(netease);
      await tester.pump();
      expect(adapter.polls, 1);

      scanned.complete(const QrPoll(QrPhase.scanned, message: scanMessage));
      await tester.pump();
      final deadline = controller.qrLogin(netease)?.expiresAt;
      expect(controller.qrLogin(netease)?.pollCount, 1);
      expect(controller.qrLogin(netease)?.checking, isFalse);
      controller.requestQrCheck(netease);
      controller.requestQrCheck(netease);
      await tester.pump(const Duration(milliseconds: 999));
      expect(adapter.polls, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(adapter.polls, 2);
      expect(controller.qrLogin(netease)?.phase, QrPhase.scanned);
      expect(controller.qrLogin(netease)?.message, scanMessage);
      expect(controller.qrLogin(netease)?.retrying, isTrue);
      expect(controller.qrLogin(netease)?.pollCount, 1);

      controller.requestQrCheck(netease);
      await tester.pump(backoff - const Duration(milliseconds: 1));
      controller.requestQrCheck(netease);
      expect(adapter.polls, 2);
      await tester.pump(const Duration(milliseconds: 1));
      expect(adapter.polls, 3);
      expect(controller.qrLogin(netease)?.phase, QrPhase.scanned);
      expect(controller.qrLogin(netease)?.message, scanMessage);
      expect(controller.qrLogin(netease)?.retrying, isFalse);
      expect(controller.qrLogin(netease)?.pollCount, 2);
      expect(controller.qrLogin(netease)?.expiresAt, deadline);
      expect(adapter.starts, ['app']);
      await tester.pump(deadline!.difference(tester.binding.clock.now()));
      await result;
      expect(controller.qrLogin(netease)?.phase, QrPhase.expired);
      expect(controller.qrLogin(netease)?.message, contains('未在时限内收到手机确认'));
      expect(controller.qrLogin(netease)?.pollCount, 2);
      followUp.complete(confirmation);
      await tester.pump();
      expect(adapter.reads, isEmpty);
      expect(secrets, isEmpty);
    },
  );

  testWidgets(
    'a WeChat long poll stays active beyond the regular request timeout',
    (tester) async {
      useWidgetClock(tester);
      await enable(qq);
      qqAdapter.ttl = const Duration(minutes: 2);
      qqAdapter.interval = const Duration(seconds: 2);
      final reply = Completer<QrPoll>();
      qqAdapter.onPoll = (_) => reply.future;
      final login = controller.startQrLogin(qq, method: 'wechat');
      await tester.pump();
      controller.requestQrCheck(qq);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(qqAdapter.polls, 1);
      expect(controller.qrLogin(qq)?.checking, isTrue);
      reply.complete(confirmation);
      await tester.pump();
      await login;
      expect(controller.qrLogin(qq)?.phase, QrPhase.confirmed);
      expect(controller.qrLogin(qq)?.pollCount, 1);
    },
  );

  testWidgets(
    'a provider confirmation hides the code immediately and a failed exchange stays terminal',
    (tester) async {
      useWidgetClock(tester);
      await enable(netease);
      adapter.interval = const Duration(seconds: 1);
      final exchange = Completer<QrPoll>();
      final observed = <QrPhase>[];
      controller.addListener(() {
        if (controller.qrLogin(netease) case final view?) {
          observed.add(view.phase);
        }
      });
      late AccountOperation operation;
      QrLoginView? reportedView;
      adapter.onPoll = (op) {
        operation = op;
        op.reportQrVerifying();
        reportedView = controller.qrLogin(netease);
        op.reportQrVerifying();
        return exchange.future;
      };
      final result = expectLater(
        controller.login(netease),
        throwsA(accountError(AccountErrorCode.network)),
      );
      await tester.pump();
      await tester.pump(adapter.interval);
      expect(reportedView?.phase, QrPhase.verifying);
      expect(controller.qrLogin(netease)?.pollCount, 1);
      expect(controller.qrLogin(netease)?.data, isNull);
      expect(controller.qrLogin(netease)?.image, isNull);
      expect(controller.qrLogin(netease)?.expiresAt, isNull);
      expect(controller.state(netease).authorized, isFalse);
      controller.requestQrCheck(netease);
      await tester.pump(const Duration(seconds: 2));
      expect(controller.qrLogin(netease)?.phase, QrPhase.verifying);
      expect(adapter.polls, 1);

      exchange.completeError(offline);
      await tester.pump();
      await result;
      operation.reportQrVerifying();
      expect(observed.skipWhile((phase) => phase != QrPhase.verifying), [
        QrPhase.verifying,
        QrPhase.failed,
      ]);
      expect(controller.qrLogin(netease)?.message, contains('验证'));
      expect(adapter.reads, isEmpty);
      expect(secrets, isEmpty);
    },
  );

  testWidgets(
    'times out provider verification and ignores a late confirmed credential',
    (tester) async {
      useWidgetClock(tester);
      await enable(netease);
      adapter.interval = const Duration(seconds: 1);
      final exchange = Completer<QrPoll>();
      late AccountOperation operation;
      adapter.onPoll = (op) {
        operation = op;
        op.reportQrVerifying();
        return exchange.future;
      };
      final result = expectLater(
        controller.login(netease),
        throwsA(accountError(AccountErrorCode.timeout)),
      );
      await tester.pump();
      await tester.pump(adapter.interval);
      await tester.pump(const Duration(minutes: 1));
      await result;
      expect(operation.check, throwsA(accountError(AccountErrorCode.timeout)));
      expect(controller.qrLogin(netease)?.phase, QrPhase.failed);
      expect(controller.qrLogin(netease)?.message, contains('验证'));
      exchange.complete(confirmation);
      await tester.pump();
      expect(adapter.reads, isEmpty);
      expect(secrets, isEmpty);
    },
  );

  testWidgets(
    'a late Keychain write is rolled back before a queued retry can authorize',
    (tester) async {
      useWidgetClock(tester);
      await enable(netease);
      final write = Completer<void>();
      beforeWrite = () => write.future;
      final result = expectLater(
        controller.login(netease),
        throwsA(accountError(AccountErrorCode.timeout)),
      );
      await tester.pump();
      await tester.pump(adapter.interval);
      expect(controller.qrLogin(netease)?.message, contains('正在保存'));
      await tester.pump(const Duration(seconds: 30));
      await result;
      expect(controller.qrLogin(netease)?.phase, QrPhase.failed);
      expect(
        controller.qrLogin(netease)?.message,
        contains(
          Platform.isWindows
              ? '保存登录凭据到 Windows 本机加密存储超时'
              : '保存登录凭据到 macOS 钥匙串超时',
        ),
      );
      expect(controller.state(netease).profile, isNull);
      expect(secrets, isEmpty);

      beforeWrite = null;
      final retry = controller.login(netease);
      await tester.pump();
      await tester.pump(adapter.interval);
      expect(calls, [('secretWrite', 'netease')]);
      expect(controller.state(netease).authorized, isFalse);
      write.complete();
      await tester.pump();
      await retry;
      expect(calls, [
        ('secretWrite', 'netease'),
        ('secretDelete', 'netease'),
        ('secretWrite', 'netease'),
      ]);
      expect(controller.state(netease).authorized, isTrue);
      expect(secrets, {'netease': credential});
    },
  );

  test(
    'disable and dispose cancel provider requests and discard late replies',
    () async {
      await enable(netease);
      final firstPoll = Completer<void>();
      final firstReply = Completer<QrPoll>();
      adapter.onPoll = (_) {
        firstPoll.complete();
        return firstReply.future;
      };
      final disabledLogin = controller.login(netease);
      await firstPoll.future;
      await controller.setEnabled(netease, false);
      await disabledLogin;
      firstReply.complete(confirmation);
      await Future<void>.delayed(Duration.zero);
      expect(controller.qrLogin(netease), isNull);
      expect(adapter.reads, isEmpty);

      await controller.setEnabled(netease, true);
      final nextPoll = Completer<void>();
      final nextReply = Completer<QrPoll>();
      adapter.onPoll = (_) {
        nextPoll.complete();
        return nextReply.future;
      };
      final disposedLogin = controller.login(netease);
      await nextPoll.future;
      await restart();
      await disposedLogin;
      nextReply.complete(confirmation);
      await Future<void>.delayed(Duration.zero);
      expect(controller.qrLogin(netease), isNull);
      expect(adapter.reads, isEmpty);
      expect(secrets, isEmpty);
    },
  );

  test(
    'profile and Keychain failures surface separately and allow a retry',
    () async {
      await enable(netease);
      adapter.onProfile = () => throw rejected;
      await expectLater(
        controller.login(netease),
        throwsA(accountError(AccountErrorCode.unauthorized)),
      );
      expect(controller.qrLogin(netease)?.message, contains('验证'));
      expect(calls, isNot(contains(('secretWrite', 'netease'))));

      adapter.onProfile = null;
      beforeWrite = () async => throw PlatformException(code: 'keychain_error');
      await expectLater(
        controller.login(netease),
        throwsA(accountError(AccountErrorCode.storage)),
      );
      expect(controller.qrLogin(netease)?.message, contains('保存'));
      expect(controller.state(netease).authorized, isFalse);
      expect(secrets, isEmpty);

      beforeWrite = null;
      await controller.login(netease);
      adapter.pageError = rejected;
      await expectLater(
        controller.playlists(netease),
        throwsA(accountError(AccountErrorCode.unauthorized)),
      );
      expect(secrets, isEmpty);
      expect(controller.state(netease).authorized, isFalse);
    },
  );

  test('restores independently, keeps offline credentials, and clears rejected credentials', () async {
    await enable(netease);
    await controller.startQrLogin(netease);
    final pending = Completer<AccountProfile>();
    adapter.onProfile = () => pending.future;
    await restart();
    expect(controller.loaded, isTrue);
    expect(controller.state(netease).authorized, isFalse);
    await enable(qq);
    await controller.login(qq);
    expect(controller.state(qq).authorized, isTrue);

    final offlineCheck = expectLater(
      controller.recheckQrLogin(netease),
      throwsA(accountError(AccountErrorCode.network)),
    );
    pending.completeError(offline);
    await offlineCheck;
    expect(
      controller.state(netease).authorization,
      AccountAuthorization.unavailable,
    );
    expect(secrets['netease'], credential);

    adapter.onProfile = null;
    await controller.recheckQrLogin(netease);
    expect(controller.state(netease).authorized, isTrue);
    expect(adapter.starts, ['app']);
    await controller.setEnabled(netease, false);
    expect(controller.state(netease).profile, isNull);
    expect(secrets['netease'], credential);

    adapter.onProfile = () => throw rejected;
    await controller.setEnabled(netease, true);
    try {
      await controller.recheckQrLogin(netease);
    } on AccountException catch (error) {
      expect(error.code, AccountErrorCode.unauthorized);
    }
    expect(secrets, {'qq': credential});
    expect(controller.state(netease).authorized, isFalse);
    await controller.uninstall(qq);
    expect(controller.state(qq).installed, isFalse);
    expect(secrets, isEmpty);
  });

  test(
    'logout wins over an in-flight Keychain write and blocks stale restoration',
    () async {
      await enable(netease);
      final writing = Completer<void>();
      final release = Completer<void>();
      beforeWrite = () {
        writing.complete();
        return release.future;
      };
      final login = controller.login(netease);
      await writing.future;
      final logout = controller.logout(netease);
      await login;
      release.complete();
      await logout;
      expect(controller.qrLogin(netease), isNull);
      expect(controller.state(netease).authorized, isFalse);
      expect(secrets, isEmpty);

      beforeWrite = null;
      await controller.login(netease);
      failDelete = true;
      await expectLater(
        controller.logout(netease),
        throwsA(accountError(AccountErrorCode.storage)),
      );
      expect(secrets['netease'], credential);
      await restart();
      expect(controller.state(netease).authorized, isFalse);
      await controller.recheckQrLogin(netease);
      expect(adapter.reads, [credential, credential]);
    },
  );
}
