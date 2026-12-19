import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';

import 'accounts_test.dart' show Harness, failure;

const _netease = AccountPlatform.netease;
const _qq = AccountPlatform.qq;
const _expired = AccountException(AccountErrorCode.unauthorized, 'Expired');
const _offline = AccountException(AccountErrorCode.network, 'Offline');

final class _SnapshotProvider
    implements QrAccountProvider, QrRecommendationsProvider, QrLibraryCache {
  _SnapshotProvider(this.credential);

  String credential;
  List<AccountItem>? snapshot;
  int loads = 0;
  AccountException? profileError;
  Future<void> Function(AccountOperation)? beforeSnapshot;
  FutureOr<QrPoll> Function()? onPoll;

  @override
  final methods = const {'app': 'App'};

  @override
  final hosts = const ['qr.example.test'];

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'fake-qr',
        interval: const Duration(milliseconds: 1),
      );

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      onPoll?.call() ?? QrPoll(QrPhase.confirmed, credential: credential);

  @override
  Future<AccountProfile> profile(String credential, AccountOperation op) async {
    if (profileError case final error?) throw error;
    return AccountProfile(credential, 'Test account');
  }

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async => AccountPage(const [], null);

  @override
  Future<AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    var items = snapshot;
    if (offset == 0 || items == null) {
      final load = ++loads;
      if (beforeSnapshot case final prepare?) await prepare(op);
      op.check();
      items = snapshot = List.generate(
        4,
        (index) => AccountItem('$credential-$load-$index', 'Playlist', 'Test'),
      );
    }
    final end = min(offset + limit, items.length);
    return AccountPage(
      offset < end ? items.getRange(offset, end) : const [],
      end < items.length ? end : null,
      personalized: true,
    );
  }

  @override
  void clearLibraryCache() => snapshot = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Harness h;
  late AccountController app;
  late _SnapshotProvider netease;
  late _SnapshotProvider qq;
  late bool disposed;

  setUp(() async {
    h = Harness(await Directory.systemTemp.createTemp('xl-library-cache-'));
    netease = _SnapshotProvider('netease-fake');
    qq = _SnapshotProvider('qq-fake');
    disposed = false;
    app = AccountController.withDependencies(
      root: h.root,
      nativeCall: h.native,
      qrProviders: {_netease: netease, _qq: qq},
    );
    for (final platform in [_netease, _qq]) {
      await app.install(platform);
      await app.setEnabled(platform, true);
      await app.login(platform);
      await app.recommendations(platform, limit: 2);
    }
  });

  tearDown(() async {
    if (!disposed) app.dispose();
    h.app.dispose();
    await h.root.delete(recursive: true);
  });

  test(
    'reads, pagination and unchanged rechecks retain the snapshot',
    () async {
      final original = netease.snapshot;
      app.cancelLogin(_netease);
      await app.playlists(_netease);
      await app.recheckQrLogin(_netease);
      final secondPage = await app.recommendations(
        _netease,
        offset: 2,
        limit: 2,
      );
      expect(secondPage.items, original!.skip(2));
      expect(secondPage.hasMore, isFalse);
      expect(netease.snapshot, same(original));
      expect(netease.loads, 1);
    },
  );

  for (final (name, endSession, keepsSecret)
      in <(String, Future<void> Function(AccountController), bool)>[
        ('disable', (app) => app.setEnabled(_netease, false), true),
        ('logout', (app) => app.logout(_netease), false),
        ('uninstall', (app) => app.uninstall(_netease), false),
      ]) {
    test('$name releases only that platform’s snapshot', () async {
      final other = qq.snapshot;
      await endSession(app);
      expect(netease.snapshot, isNull);
      expect(app.state(_netease).authorized, isFalse);
      expect(h.secrets.containsKey(_netease.name), keepsSecret);
      expect(qq.snapshot, same(other));
      expect(app.state(_qq).authorized, isTrue);
    });
  }

  test(
    'logout releases the snapshot even if credential deletion fails',
    () async {
      h.failDelete = true;
      await expectLater(
        app.logout(_qq),
        throwsA(failure(AccountErrorCode.storage)),
      );
      expect(qq.snapshot, isNull);
      expect(app.state(_qq).authorized, isFalse);
      expect(h.secrets[_qq.name], qq.credential);
      expect(netease.snapshot, isNotNull);
    },
  );

  test('credential expiry during a read releases only that snapshot', () async {
    final other = netease.snapshot;
    qq.beforeSnapshot = (_) async => throw _expired;
    await expectLater(
      app.recommendations(_qq),
      throwsA(failure(AccountErrorCode.unauthorized)),
    );
    expect(qq.snapshot, isNull);
    expect(h.secrets, {_netease.name: netease.credential});
    expect(app.state(_qq).authorized, isFalse);
    expect(netease.snapshot, same(other));
  });

  test('a failed credential recheck drops the current snapshot', () async {
    final other = qq.snapshot;
    netease.profileError = _offline;
    await expectLater(
      app.recheckQrLogin(_netease),
      throwsA(failure(AccountErrorCode.network)),
    );
    expect(netease.snapshot, isNull);
    expect(app.state(_netease).authorization, AccountAuthorization.unavailable);
    expect(h.secrets[_netease.name], netease.credential);
    expect(qq.snapshot, same(other));
  });

  test(
    'recheck releases a snapshot when stored authorization changes',
    () async {
      h.secrets[_netease.name] = 'restored-fake';
      await app.recheckQrLogin(_netease);
      expect(netease.snapshot, isNull);
      expect(app.state(_netease).profile?.id, 'restored-fake');
    },
  );

  test('cancelled QR login preserves the active snapshot until a new login commits', () async {
    final original = netease.snapshot;
    final other = qq.snapshot;
    final polling = Completer<void>();
    final poll = Completer<QrPoll>();
    netease.onPoll = () {
      polling.complete();
      return poll.future;
    };
    final login = app.login(_netease);
    await polling.future;
    app.cancelLogin(_netease);
    await login;
    poll.complete(
      const QrPoll(QrPhase.confirmed, credential: 'discarded-fake'),
    );
    expect(netease.snapshot, same(original));
    expect(app.state(_netease).authorized, isTrue);

    netease.onPoll = null;
    await app.login(_netease);
    expect(netease.snapshot, isNull);
    expect(h.secrets[_netease.name], netease.credential);
    expect(qq.snapshot, same(other));
  });

  test('a cancelled read cannot replace the new session snapshot', () async {
    final started = Completer<AccountOperation>();
    final release = Completer<void>();
    netease.beforeSnapshot = (op) {
      started.complete(op);
      return release.future;
    };
    final cancelled = expectLater(
      app.recommendations(_netease),
      throwsA(failure(AccountErrorCode.cancelled)),
    );
    final operation = await started.future;
    await app.logout(_netease);
    await cancelled;
    expect(operation.check, throwsA(failure(AccountErrorCode.cancelled)));
    expect(netease.snapshot, isNull);

    netease.credential = 'new-fake';
    netease.beforeSnapshot = null;
    await app.login(_netease);
    await app.recommendations(_netease, limit: 2);
    final current = netease.snapshot;
    release.complete();
    await Future<void>.delayed(Duration.zero);
    final secondPage = await app.recommendations(_netease, offset: 2, limit: 2);
    expect(netease.snapshot, same(current));
    expect(secondPage.items, current!.skip(2));
  });

  test('dispose releases every platform snapshot', () {
    app.dispose();
    disposed = true;
    expect(netease.snapshot, isNull);
    expect(qq.snapshot, isNull);
  });
}
