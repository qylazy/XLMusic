import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';

const _soda = AccountPlatform.soda;
const _netease = AccountPlatform.netease;
const _method = 'douyin';
const _credential = 'synthetic-soda-credential';
const _otherCredential = 'synthetic-netease-credential';
const _profile = AccountProfile('soda-user', '汽水测试账号');
const _otherProfile = AccountProfile('netease-user', '网易云测试账号');
const _qrData = 'synthetic-soda-qr';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Harness h;
  setUp(() async {
    h = _Harness(await Directory.systemTemp.createTemp('xl-soda-qr-'));
    addTearDown(() async {
      h.controller.dispose();
      await h.root.delete(recursive: true);
    });
  });

  test('production Soda registers catalog and Douyin QR capabilities', () {
    final controller = AccountController(h.root);
    addTearDown(controller.dispose);

    expect(controller.qrMethods(_soda), {_method: '抖音扫码'});
    final caps = controller.state(_soda).capabilities;
    expect(caps.description, contains('抖音扫码'));
    expect(caps.hosts, [
      'qishui.douyin.com',
      'api.qishui.com',
      'api-vehicle.volcengine.com',
    ]);
    expect(caps.canAuthorize, isTrue);
    expect(caps.canReadPlaylists, isTrue);
    expect(caps.canOpenWebsite, isFalse);
    expect(caps.canControlPlayback, isFalse);
  });

  test(
    'Soda scan verifies the profile before saving a Keychain credential',
    () async {
      final controller = h.controller;
      await h.enable();
      expect(h.calls, isEmpty);
      expect(h.soda.reads, isEmpty);
      final phases = <QrPhase>[];
      controller.addListener(() {
        if (controller.qrLogin(_soda) case final view?) {
          phases.add(view.phase);
          if (view.phase == QrPhase.waiting || view.phase == QrPhase.scanned) {
            expect(view.method, _method);
            expect(view.data, _qrData);
          }
        }
      });
      h.soda.onPoll = (_) => h.soda.polls == 1
          ? const QrPoll(QrPhase.scanned)
          : const QrPoll(QrPhase.confirmed, credential: _credential);
      final verifying = Completer<void>();
      final verified = Completer<AccountProfile>();
      h.soda.onProfile = () {
        verifying.complete();
        return verified.future;
      };

      final login = controller.login(_soda);
      await verifying.future;
      expect(controller.qrLogin(_soda)?.phase, QrPhase.verifying);
      expect(
        controller.state(_soda).authorization,
        AccountAuthorization.authorizing,
      );
      expect(controller.state(_soda).profile, isNull);
      expect(h.calls, isEmpty);
      await h.expectConfig(enabled: true, linked: false);
      verified.complete(_profile);
      await login;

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
      expect(controller.qrLogin(_soda)?.data, isNull);
      expect(controller.state(_soda).authorized, isTrue);
      expect(controller.state(_soda).profile, _profile);
      expect(h.soda.starts, [_method]);
      expect(h.soda.reads, [_credential]);
      expect(h.calls, [('secretWrite', 'soda')]);
      expect(h.keychain, {'soda': _credential});
      await h.expectConfig(enabled: true, linked: true);

      final playlists = await controller.playlists(_soda, offset: 2, limit: 3);
      expect(playlists.items.single.id, 'soda-playlist');
      expect(playlists.nextOffset, 5);
      final tracks = await controller.tracks(_soda, 'soda-playlist', limit: 1);
      expect(tracks.items.single.id, 'soda-track');
      expect(tracks.nextOffset, 1);
      expect(h.soda.pages, [
        (_credential, null, 2, 3),
        (_credential, 'soda-playlist', 0, 1),
      ]);
      await expectLater(
        controller.play(_soda, 'soda-track'),
        throwsA(_unsupported),
      );
      await expectLater(controller.openWebsite(_soda), throwsA(_unsupported));
      await expectLater(controller.syncWebsite(_soda), throwsA(_unsupported));
      expect(controller.webSnapshot(_soda), isNull);
      expect(h.calls, [('secretWrite', 'soda')]);
    },
  );

  test(
    'expired, declined, and locally cancelled Soda scans leave no link',
    () async {
      final controller = h.controller;
      await h.enable();

      h.soda.onPoll = (_) => const QrPoll(QrPhase.expired);
      await expectLater(
        controller.login(_soda),
        throwsA(_error(AccountErrorCode.timeout)),
      );
      expect(controller.qrLogin(_soda)?.phase, QrPhase.expired);

      h.soda.onPoll = (_) => const QrPoll(QrPhase.cancelled);
      await controller.login(_soda);
      expect(controller.qrLogin(_soda)?.phase, QrPhase.cancelled);

      final polling = Completer<AccountOperation>();
      final reply = Completer<QrPoll>();
      h.soda.onPoll = (operation) {
        polling.complete(operation);
        return reply.future;
      };
      final login = controller.login(_soda);
      final operation = await polling.future;
      controller.cancelLogin(_soda);
      expect(operation.check, throwsA(_error(AccountErrorCode.cancelled)));
      reply.complete(const QrPoll(QrPhase.confirmed, credential: _credential));
      await login;
      expect(controller.qrLogin(_soda), isNull);
      expect(
        controller.state(_soda).authorization,
        AccountAuthorization.signedOut,
      );
      expect(h.soda.reads, isEmpty);
      expect(h.calls, isEmpty);
      await h.expectConfig(enabled: true, linked: false);
    },
  );

  test('Soda restores after a cold start and re-enable, and keeps its explicit client launch', () async {
    await h.enable();
    await h.controller.login(_soda);
    h.calls.clear();

    final reading = Completer<void>();
    final verified = Completer<AccountProfile>();
    h.soda.onProfile = () {
      reading.complete();
      return verified.future;
    };
    final controller = h.restart();
    await controller.load();
    await reading.future;
    expect(controller.state(_soda).busy, isFalse);
    expect(
      controller.state(_soda).authorization,
      AccountAuthorization.signedOut,
    );
    expect(h.calls, [('secretRead', 'soda')]);
    final restored = controller.recheckQrLogin(_soda);
    await controller.openSodaClient();
    expect(h.calls, [('secretRead', 'soda'), ('openSodaClient', '')]);
    expect(controller.state(_soda).profile, isNull);
    expect(
      controller.state(_soda).authorization,
      AccountAuthorization.signedOut,
    );
    expect(controller.webSnapshot(_soda), isNull);

    verified.complete(_profile);
    await restored;
    expect(controller.state(_soda).profile, _profile);
    expect(controller.qrLogin(_soda), isNull);
    await controller.setEnabled(_soda, false);
    expect(controller.state(_soda).profile, isNull);
    expect(h.keychain, {'soda': _credential});
    await h.expectConfig(enabled: false, linked: true);
    await expectLater(controller.playlists(_soda), throwsA(_inactive));
    await expectLater(controller.openSodaClient(), throwsA(_inactive));

    h.calls.clear();
    h.soda.onProfile = null;
    final reenabled = h.restart();
    await reenabled.load();
    expect(reenabled.state(_soda).enabled, isFalse);
    expect(h.calls, isEmpty);
    final readingAgain = Completer<void>();
    h.soda.onProfile = () {
      readingAgain.complete();
      return _profile;
    };
    final authorizedAgain = _whenAuthorized(reenabled);
    await reenabled.setEnabled(_soda, true);
    await readingAgain.future;
    await authorizedAgain;
    expect(reenabled.state(_soda).profile, _profile);
    expect(h.calls, [('secretRead', 'soda')]);
    expect(h.soda.starts, [_method]);
    expect(h.soda.reads, [_credential, _credential, _credential]);
    await h.expectConfig(enabled: true, linked: true);
  });

  test('Soda logout and uninstall only clear its own session', () async {
    final controller = h.controller;
    await h.enable(_netease);
    await controller.login(_netease);
    await h.enable();
    await controller.login(_soda);

    h.calls.clear();
    await controller.logout(_soda);
    expect(h.calls, [('secretDelete', 'soda')]);
    expect(h.keychain, {'netease': _otherCredential});
    expect(
      controller.state(_soda).authorization,
      AccountAuthorization.signedOut,
    );
    expect(controller.state(_soda).profile, isNull);
    expect(controller.state(_netease).profile, _otherProfile);
    await h.expectConfig(enabled: true, linked: false);
    await expectLater(
      controller.playlists(_soda),
      throwsA(_error(AccountErrorCode.unauthorized)),
    );

    await controller.login(_soda);
    h.calls.clear();
    await controller.uninstall(_soda);
    expect(h.calls, [('secretDelete', 'soda')]);
    expect(h.keychain, {'netease': _otherCredential});
    expect(controller.state(_soda).installed, isFalse);
    expect(controller.state(_soda).profile, isNull);
    expect(await h.config.exists(), isFalse);
    await controller.playlists(_netease);
    expect(h.netease.reads, [_otherCredential]);
    expect(h.netease.pages.single.$1, _otherCredential);
    expect(h.soda.reads, [_credential, _credential]);
  });

  test(
    'legacy installed Soda without a link never reads or restores credentials',
    () async {
      await h.config.parent.create(recursive: true);
      await h.config.writeAsString(
        '{"version":1,"installed":true,"enabled":true}',
      );
      h.keychain.addAll({
        'soda': 'synthetic-stale-entry',
        'netease': _otherCredential,
      });

      final controller = h.controller;
      await controller.load();
      await controller.recheckQrLogin(_soda);
      expect(controller.state(_soda).enabled, isTrue);
      expect(
        controller.state(_soda).authorization,
        AccountAuthorization.signedOut,
      );
      expect(h.calls, isEmpty);
      expect(h.soda.starts, isEmpty);
      expect(h.soda.reads, isEmpty);
      expect(h.soda.pages, isEmpty);
      expect(h.netease.reads, isEmpty);

      await controller.openSodaClient();
      expect(h.calls, [('openSodaClient', '')]);
      expect(
        controller.state(_soda).authorization,
        AccountAuthorization.signedOut,
      );
      expect(controller.state(_soda).profile, isNull);
      expect(controller.webSnapshot(_soda), isNull);
      expect(h.soda.starts, isEmpty);
      expect(h.soda.reads, isEmpty);
    },
  );
}

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);
final _unsupported = _error(AccountErrorCode.unsupported);
final _inactive = _error(AccountErrorCode.inactive);

Future<void> _whenAuthorized(AccountController controller) async {
  final ready = Completer<void>();
  void check() {
    if (controller.state(_soda).authorized && !ready.isCompleted) {
      ready.complete();
    }
  }

  controller.addListener(check);
  try {
    check();
    await ready.future.timeout(const Duration(seconds: 5));
  } finally {
    controller.removeListener(check);
  }
}

final class _Harness {
  _Harness(this.root) {
    controller = _create();
  }

  final Directory root;
  final keychain = <String, String>{};
  final calls = <(String, String)>[];
  final soda = _FakeQr.douyin();
  final netease = _FakeQr.netease();
  late AccountController controller;

  File get config => File('${root.path}/accounts-v1/soda.json');

  AccountController _create() => AccountController.withDependencies(
    root: root,
    qrProviders: {_soda: soda, _netease: netease},
    nativeCall: (method, args) async {
      if (method == 'openSodaClient') {
        expect(args, isEmpty);
        calls.add((method, ''));
        return null;
      }
      final provider = args['provider'] as String;
      expect(provider, anyOf('soda', 'netease'));
      calls.add((method, provider));
      switch (method) {
        case 'secretRead':
          expect(args.keys, ['provider']);
          return keychain[provider];
        case 'secretWrite':
          expect(args.keys, unorderedEquals(['provider', 'value']));
          keychain[provider] = args['value'] as String;
        case 'secretDelete':
          expect(args.keys, ['provider']);
          keychain.remove(provider);
        default:
          fail('Unexpected native method $method');
      }
      return null;
    },
    spotifyTransport: (_, _) async => fail('Unexpected Spotify request'),
  );

  AccountController restart() {
    controller.dispose();
    return controller = _create();
  }

  Future<void> enable([AccountPlatform platform = _soda]) async {
    await controller.install(platform);
    await controller.setEnabled(platform, true);
  }

  Future<void> expectConfig({
    required bool enabled,
    required bool linked,
  }) async {
    expect(jsonDecode(await config.readAsString()), {
      'version': 1,
      'installed': true,
      'enabled': enabled,
      'linked': linked,
    });
  }
}

final class _FakeQr implements QrAccountProvider {
  _FakeQr.douyin()
    : methods = const {_method: '抖音扫码'},
      hosts = const ['api.qishui.com'],
      credential = _credential,
      account = _profile;

  _FakeQr.netease()
    : methods = const {'app': '网易云音乐 App 扫码'},
      hosts = const ['netease.example.test'],
      credential = _otherCredential,
      account = _otherProfile;

  @override
  final Map<String, String> methods;
  @override
  final List<String> hosts;
  final String credential;
  final AccountProfile account;
  final starts = <String>[];
  final reads = <String>[];
  final pages = <(String, String?, int, int)>[];
  FutureOr<QrPoll> Function(AccountOperation)? onPoll;
  FutureOr<AccountProfile> Function()? onProfile;
  int polls = 0;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async {
    op.check();
    expect(methods, contains(method));
    starts.add(method);
    return QrChallenge(
      session: Object(),
      data: _qrData,
      interval: const Duration(milliseconds: 1),
    );
  }

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async {
    op.check();
    polls++;
    return onPoll?.call(op) ??
        QrPoll(QrPhase.confirmed, credential: credential);
  }

  @override
  Future<AccountProfile> profile(String credential, AccountOperation op) async {
    op.check();
    expect(credential, this.credential);
    reads.add(credential);
    return onProfile?.call() ?? account;
  }

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    op.check();
    expect(credential, this.credential);
    pages.add((credential, playlistId, offset, limit));
    final item = playlistId == null
        ? const AccountItem('soda-playlist', '收藏', '')
        : const AccountItem('soda-track', '曲目', '音乐人');
    return AccountPage([item], offset + limit);
  }
}
