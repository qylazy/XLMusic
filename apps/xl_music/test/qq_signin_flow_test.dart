import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/cloud_library.dart';

const _channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
const _qq = AccountPlatform.qq;
const _netease = AccountPlatform.netease;
const _web = (platform: _qq, web: true);
const _playlists = CloudSection.playlists;
const _signIn = 'qqWebSignIn';
const _cancel = 'qqWebSignInCancel';
const _playlist = 'https://y.qq.com/n/ryqq_v2/playlist/123';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'explicit window login feeds the cloud library without a manual sync',
    () async {
      final native = _Native();
      final accounts = await _withChannel(native);
      final cloud = CloudLibrary(accounts);
      addTearDown(cloud.dispose);

      await expectLater(
        accounts.signInQqWindow(),
        throwsA(_failure(AccountErrorCode.inactive)),
      );
      await accounts.install(_qq);
      await expectLater(
        accounts.signInQqWindow(),
        throwsA(_failure(AccountErrorCode.inactive)),
      );
      await accounts.setEnabled(_qq, true);
      expect(native.calls, isEmpty);

      final started = Completer<void>();
      final reply = Completer<Object?>();
      native.respond = (call) {
        if (call.method == _signIn) {
          started.complete();
          return reply.future;
        }
        if (call.method == 'webSnapshot') return _snapshot(name: '手动同步用户');
        return null;
      };
      final signIn = accounts.signInQqWindow();
      await started.future;
      final arguments = native.arguments(_signIn).single;
      expect(arguments, {
        'provider': 'qq',
        'attempt': matches(r'^[a-f0-9]{32}$'),
      });
      expect(accounts.state(_qq).busy, isTrue);
      _expectNoWebsite(accounts, cloud);
      await _event('webInvalidated');
      expect(accounts.state(_qq).busy, isTrue);
      expect(native.arguments(_cancel), isEmpty);

      reply.complete(_snapshot());
      await signIn;
      expect(native.calls.map((call) => call.method), [_signIn]);
      _expectCloudPlaylist(accounts, cloud);

      await _event('webInvalidated');
      _expectNoWebsite(accounts, cloud);
      await accounts.syncWebsite(_qq);
      expect(accounts.webSnapshot(_qq)?.name, '手动同步用户');
      expect(cloud.sources(_playlists), [_web]);
      await _event('webClosed');
      _expectNoWebsite(accounts, cloud);
      await expectLater(
        accounts.syncWebsite(_qq),
        throwsA(_failure(AccountErrorCode.webClosed)),
      );
    },
  );

  test('only a valid signed-in snapshot can complete native login', () async {
    final native = _Native();
    final accounts = AccountController.withDependencies(
      nativeCall: native.call,
    );
    addTearDown(accounts.dispose);
    final cloud = CloudLibrary(accounts);
    addTearDown(cloud.dispose);
    await _enable(accounts);
    for (final response in [
      null,
      _snapshot(state: 'loading'),
      _snapshot(state: 'unknown'),
      _snapshot(state: 'signedOut'),
      {
        ..._snapshot(),
        'playlists': [
          {'id': 'https://example.com/playlist/123'},
        ],
      },
      {'accessToken': 'fixture-marker'},
    ]) {
      native.respond = (call) => call.method == _signIn ? response : null;
      await expectLater(
        accounts.signInQqWindow(),
        throwsA(_failure(AccountErrorCode.invalidResponse)),
      );
      _expectNoWebsite(accounts, cloud);
      expect(accounts.state(_qq).busy, isFalse);
    }
    native.respond = (call) {
      if (call.method == _signIn) throw PlatformException(code: 'unsupported');
      return null;
    };
    await expectLater(
      accounts.signInQqWindow(),
      throwsA(_failure(AccountErrorCode.unsupported)),
    );
    expect(native.calls.map((call) => call.method), everyElement(_signIn));
  });

  for (final action in [
    'cancel',
    'close',
    'switch',
    'replace',
    'disable',
    'uninstall',
    'dispose',
  ]) {
    test(
      '$action releases the QQ attempt and discards a late snapshot',
      () async {
        final native = _Native();
        final accounts = await _withChannel(
          native,
          dispose: action != 'dispose',
        );
        final cloud = CloudLibrary(accounts);
        addTearDown(cloud.dispose);
        await _enable(accounts);
        await _enable(accounts, _netease);

        final started = Completer<void>();
        final reply = Completer<Object?>();
        native.respond = (call) {
          if (call.method != _signIn) return null;
          if (started.isCompleted) return _snapshot(name: '最新用户');
          started.complete();
          return reply.future;
        };
        final signIn = accounts.signInQqWindow();
        final cancelled = expectLater(
          signIn,
          throwsA(
            _failure(
              action == 'close'
                  ? AccountErrorCode.webClosed
                  : AccountErrorCode.cancelled,
            ),
          ),
        );
        await started.future;
        final arguments = native.arguments(_signIn).single;

        switch (action) {
          case 'cancel':
            accounts.cancelQqWindow();
            accounts.cancelQqWindow();
          case 'close':
            await _event('webClosed');
          case 'switch':
            await accounts.openWebsite(_netease);
          case 'replace':
            await accounts.signInQqWindow();
            expect(
              native.arguments(_signIn).last['attempt'],
              isNot(arguments['attempt']),
            );
          case 'disable':
            await accounts.setEnabled(_qq, false);
          case 'uninstall':
            await accounts.uninstall(_qq);
          case 'dispose':
            accounts.dispose();
        }
        await cancelled;
        expect(native.arguments(_cancel), [arguments]);
        reply.complete(_snapshot(name: '迟到用户'));
        await Future<void>.delayed(Duration.zero);

        if (action == 'replace') {
          expect(accounts.webSnapshot(_qq)?.name, '最新用户');
          expect(cloud.sources(_playlists), [_web]);
        } else {
          _expectNoWebsite(accounts, cloud);
        }
        expect(accounts.state(_qq).busy, isFalse);
      },
    );
  }

  test('cancelling before dispatch does not open a window', () async {
    final native = _Native();
    final accounts = AccountController.withDependencies(
      nativeCall: native.call,
    );
    addTearDown(accounts.dispose);
    await _enable(accounts);
    final signIn = accounts.signInQqWindow();
    accounts.cancelQqWindow();
    await expectLater(signIn, throwsA(_failure(AccountErrorCode.cancelled)));
    expect(native.calls, isEmpty);
  });

  test(
    'an explicit QQ WeChat QR login replaces the pending website login',
    () async {
      final native = _Native();
      final qr = _PendingQr();
      final accounts = AccountController.withDependencies(
        nativeCall: native.call,
        qrProviders: {_qq: qr},
      );
      addTearDown(accounts.dispose);
      await _enable(accounts);
      final started = Completer<void>();
      final reply = Completer<Object?>();
      native.respond = (call) {
        if (call.method != _signIn) return null;
        if (started.isCompleted) return _snapshot();
        started.complete();
        return reply.future;
      };

      final cancelled = expectLater(
        accounts.signInQqWindow(),
        throwsA(_failure(AccountErrorCode.cancelled)),
      );
      await started.future;
      final apiLogin = accounts.startQrLogin(_qq, method: 'wechat');
      expect(await qr.started.future, 'wechat');
      await cancelled;
      expect(native.arguments(_cancel), native.arguments(_signIn));
      reply.complete(_snapshot());
      await Future<void>.delayed(Duration.zero);
      expect(accounts.webSnapshot(_qq), isNull);

      await accounts.signInQqWindow();
      await apiLogin;
      expect(accounts.qrLogin(_qq), isNull);
      expect(accounts.state(_qq).authorized, isFalse);
      expect(accounts.webSnapshot(_qq)?.state, 'signedIn');
      expect(
        native.calls.any((call) => call.method.startsWith('secret')),
        isFalse,
      );
    },
  );

  for (final legacy in [false, true]) {
    testWidgets(
      '${legacy ? 'legacy' : 'native'} login expires after 180 seconds',
      (tester) async {
        final native = _Native();
        final reply = Completer<Object?>();
        native.respond = (call) {
          switch (call.method) {
            case _signIn:
              if (legacy) throw PlatformException(code: 'unimplemented');
              return reply.future;
            case 'webSnapshot':
              return _snapshot(state: 'signedOut');
            default:
              return null;
          }
        };
        final accounts = AccountController.withDependencies(
          nativeCall: native.call,
        );
        addTearDown(accounts.dispose);
        final cloud = CloudLibrary(accounts);
        addTearDown(cloud.dispose);
        await _enable(accounts);
        final timeout = expectLater(
          accounts.signInQqWindow(),
          throwsA(_failure(AccountErrorCode.timeout)),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 179));
        expect(accounts.state(_qq).busy, isTrue);
        expect(native.arguments(_cancel), isEmpty);
        await tester.pump(const Duration(seconds: 1));
        await timeout;
        expect(native.arguments(_cancel), native.arguments(_signIn));
        final requests = native.calls.length;
        reply.complete(_snapshot());
        await tester.pump(const Duration(seconds: 5));
        expect(native.calls.length, requests);
        _expectNoWebsite(accounts, cloud);
        expect(accounts.state(_qq).busy, isFalse);
      },
    );
  }

  testWidgets('a missing native method waits for the official login once', (
    tester,
  ) async {
    final native = _Native();
    var reads = 0;
    native.respond = (call) {
      switch (call.method) {
        case _signIn:
          throw MissingPluginException();
        case 'webSnapshot':
          return switch (++reads) {
            1 => _snapshot(state: 'signedOut'),
            2 => throw PlatformException(code: 'web_changed'),
            3 => _snapshot(state: 'unknown'),
            _ => _snapshot(),
          };
        default:
          return null;
      }
    };
    final accounts = AccountController.withDependencies(
      nativeCall: native.call,
    );
    addTearDown(accounts.dispose);
    final cloud = CloudLibrary(accounts);
    addTearDown(cloud.dispose);
    await _enable(accounts);
    await accounts.navigateWebsite(_qq, 'login');
    await tester.pump(const Duration(seconds: 3));
    expect(reads, 0);
    native.calls.clear();

    final signIn = accounts.signInQqWindow();
    await tester.pump();
    expect(native.arguments('webNavigate'), [
      {'provider': 'qq', 'destination': 'login'},
    ]);
    for (var check = 0; check < 3; check++) {
      _expectNoWebsite(accounts, cloud);
      await tester.pump(const Duration(seconds: 1));
    }
    await signIn;
    _expectCloudPlaylist(accounts, cloud);
    expect(native.calls.map((call) => call.method), [
      _signIn,
      'webNavigate',
      ...List.filled(4, 'webSnapshot'),
    ]);
    await tester.pump(const Duration(seconds: 3));
    expect(reads, 4);
  });
}

Future<void> _enable(
  AccountController accounts, [
  AccountPlatform platform = _qq,
]) async {
  await accounts.install(platform);
  await accounts.setEnabled(platform, true);
}

Future<AccountController> _withChannel(
  _Native native, {
  bool dispose = true,
}) async {
  final root = await Directory.systemTemp.createTemp('xl-qq-window-');
  final accounts = AccountController(root);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    _channel,
    (call) => native.call(
      call.method,
      Map<String, Object?>.from(call.arguments as Map),
    ),
  );
  addTearDown(() async {
    if (dispose) accounts.dispose();
    messenger.setMockMethodCallHandler(_channel, null);
    await root.delete(recursive: true);
  });
  return accounts;
}

Future<void> _event(String method) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  await messenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall(method, {'provider': 'qq'})),
    null,
  );
}

Matcher _failure(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

void _expectNoWebsite(AccountController accounts, CloudLibrary cloud) {
  expect(accounts.webSnapshot(_qq), isNull);
  expect(cloud.sources(_playlists), isEmpty);
  expect(cloud.page(_playlists, _web).items, isEmpty);
}

void _expectCloudPlaylist(AccountController accounts, CloudLibrary cloud) {
  expect(accounts.webSnapshot(_qq)?.state, 'signedIn');
  expect(accounts.state(_qq).authorized, isFalse);
  expect(accounts.state(_qq).profile, isNull);
  expect(cloud.sources(_playlists), [_web]);
  final page = cloud.page(_playlists, _web);
  expect(page.loaded, isTrue);
  expect(page.items.single.id, _playlist);
}

Map<String, Object?> _snapshot({
  String state = 'signedIn',
  String name = '试听用户',
}) => {
  'state': state,
  'name': state == 'signedIn' ? name : '',
  'message': '',
  'playlists': [
    if (state == 'signedIn') {'id': _playlist, 'name': '本人歌单', 'subtitle': ''},
  ],
  'tracks': [],
};

final class _Native {
  final calls = <MethodCall>[];
  FutureOr<Object?> Function(MethodCall)? respond;

  Future<Object?> call(String method, Map<String, Object?> arguments) async {
    final call = MethodCall(method, arguments);
    calls.add(call);
    return respond?.call(call);
  }

  List<Map<String, Object?>> arguments(String method) => [
    for (final call in calls)
      if (call.method == method) call.arguments as Map<String, Object?>,
  ];
}

final class _PendingQr implements QrAccountProvider {
  final started = Completer<String>();

  @override
  final methods = const {'wechat': '微信'};

  @override
  final hosts = const <String>[];

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async {
    started.complete(method);
    return Completer<QrChallenge>().future;
  }

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      fail('Unexpected QR poll');

  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => fail('Unexpected QR profile');

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async => fail('Unexpected API library read');
}
