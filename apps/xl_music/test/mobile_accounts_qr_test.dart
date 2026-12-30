import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/accounts.dart' as accounts show AccountPage;
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/mobile/accounts.dart';
import 'package:xl_music/src/mobile/neon_tokens.dart';

const _syntheticQrPayload = 'https://example.com/xlmusic-mobile-qr-test';

final Uint8List _syntheticPng = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0x90,
  0x77,
  0x53,
  0xDE,
  0x00,
  0x00,
  0x00,
  0x0C,
  0x49,
  0x44,
  0x41,
  0x54,
  0x08,
  0xD7,
  0x63,
  0xF8,
  0xFF,
  0xFF,
  0x3F,
  0x00,
  0x05,
  0xFE,
  0x02,
  0xFE,
  0xDC,
  0xCC,
  0x59,
  0xE7,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

final Uint8List _syntheticJpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAA'
  'A6ABAAMAAAABAAEAAKACAAQAAAABAAAABKADAAQAAAABAAAABAAAAAD/7QA4UGhvdG9zaG9wIDMu'
  'MAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgABAAEAwEiAAIR'
  'AQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAAB'
  'fQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5'
  'OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeo'
  'qaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMB'
  'AQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYS'
  'QVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNU'
  'VVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5'
  'usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAgICAgICAwICAwQDAwME'
  'BQQEBAQFBwUFBQUFBwgHBwcHBwcICAgICAgICAoKCgoKCgsLCwsLDQ0NDQ0NDQ0NDf/bAEMBAgIC'
  'AwMDBgMDBg0JBwkNDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0N'
  'Df/dAAQAAf/aAAwDAQACEQMRAD8A8booor9wP5rP/9k=',
);

final class _FakeQrProvider implements QrAccountProvider {
  _FakeQrProvider({
    required this.methods,
    required this.hosts,
    required this.onStart,
    required this.onPoll,
    required this.onProfile,
  });

  @override
  final Map<String, String> methods;

  @override
  final List<String> hosts;

  Future<QrChallenge> Function(String method, AccountOperation op) onStart;
  Future<QrPoll> Function(QrChallenge challenge, AccountOperation op) onPoll;
  Future<AccountProfile> Function(String credential, AccountOperation op)
  onProfile;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) =>
      onStart(method, op);

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) =>
      onPoll(challenge, op);

  @override
  Future<AccountProfile> profile(String credential, AccountOperation op) =>
      onProfile(credential, op);

  @override
  Future<accounts.AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async => accounts.AccountPage(const [], null);
}

Widget _wrapMobile(Widget child, {Brightness brightness = Brightness.light}) =>
    AppLanguageScope(
      language: AppLanguage.chinese,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: neonMobileTheme(brightness),
        home: child,
      ),
    );

Future<void> _setPhone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mobileAccountsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets(
    'exportQrToPng supports data, PNG, and JPEG with white quiet zone and blocks hidden verification',
    (tester) async {
      final dataPng = await tester.runAsync(
        () => exportQrToPng(
          const QrLoginView(
            phase: QrPhase.waiting,
            method: 'netease',
            data: _syntheticQrPayload,
          ),
          size: 320,
          quietZone: 40,
        ),
      );
      expect(dataPng, isNotNull);
      expect(isPngBytes(dataPng!), isTrue);

      // Verify top-left quiet zone pixel is pure white (0xFFFFFFFF)
      final cornerRgba = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(dataPng);
        final frame = await codec.getNextFrame();
        final bytes = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        frame.image.dispose();
        codec.dispose();
        return bytes!.buffer.asUint8List().sublist(0, 4);
      });
      expect(cornerRgba, [255, 255, 255, 255]);

      final pngExport = await tester.runAsync(
        () => exportQrToPng(
          QrLoginView(
            phase: QrPhase.waiting,
            method: 'qq',
            image: _syntheticPng,
          ),
          size: 320,
          quietZone: 40,
        ),
      );
      expect(pngExport, isNotNull);
      expect(isPngBytes(pngExport!), isTrue);

      final jpegExport = await tester.runAsync(
        () => exportQrToPng(
          QrLoginView(
            phase: QrPhase.waiting,
            method: 'wechat',
            image: _syntheticJpeg,
          ),
          size: 320,
          quietZone: 40,
        ),
      );
      expect(jpegExport, isNotNull);
      expect(isPngBytes(jpegExport!), isTrue);

      final hiddenExport = await tester.runAsync(
        () => exportQrToPng(
          const QrLoginView(
            phase: QrPhase.scanned,
            method: 'netease',
            data: _syntheticQrPayload,
            needsVerification: true,
          ),
        ),
      );
      expect(hiddenExport, isNull);
    },
  );

  testWidgets(
    'single-phone QR: save + openAuthApp + resume auto-checks SAME round without refresh or clipboard',
    (tester) async {
      await _setPhone(tester);
      var clipboardWrites = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') clipboardWrites++;
            return null;
          });

      final savedPngs = <Uint8List>[];
      final cleaned = <String>[];
      final brightness = <bool>[];
      final qrScreens = <bool>[];
      final openedApps = <Map<Object?, Object?>>[];
      final openAppCompleter = Completer<void>();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mobileAccountsChannel, (call) async {
            switch (call.method) {
              case 'mediaAccess':
                return true;
              case 'saveQr':
                final map = call.arguments as Map<Object?, Object?>;
                expect(map['provider'], 'qq');
                savedPngs.add(map['png'] as Uint8List);
                return true;
              case 'loginImageCounts':
                return {'qq': savedPngs.length - cleaned.length};
              case 'qrLight':
                brightness.add((call.arguments as Map)['enabled'] as bool);
                return true;
              case 'qrScreen':
                qrScreens.add((call.arguments as Map)['enabled'] as bool);
                return true;
              case 'cleanLoginImages':
                final data = call.arguments as Map<Object?, Object?>;
                cleaned.add(data['provider'] as String);
                return 1;
              case 'openAuthApp':
                openedApps.add(call.arguments as Map<Object?, Object?>);
                if (!openAppCompleter.isCompleted) openAppCompleter.complete();
                return true;
              default:
                return null;
            }
          });

      var startCount = 0;
      var pollCount = 0;
      var confirmOnNextPoll = false;
      final secrets = <String, String>{};

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            default:
              return null;
          }
        },
        qrProviders: {
          AccountPlatform.qq: _FakeQrProvider(
            methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
            hosts: const ['y.qq.com'],
            onStart: (method, op) async {
              startCount++;
              return QrChallenge(
                session: 'round-$startCount-$method',
                image: method == 'wechat' ? _syntheticJpeg : _syntheticPng,
                ttl: const Duration(minutes: 2),
                interval: const Duration(seconds: 30),
              );
            },
            onPoll: (challenge, op) async {
              pollCount++;
              if (confirmOnNextPoll) {
                return const QrPoll(
                  QrPhase.confirmed,
                  credential: 'qq-session-token',
                );
              }
              return const QrPoll(QrPhase.waiting);
            },
            onProfile: (credential, op) async =>
                const AccountProfile('qq-99', '星澜听众'),
          ),
        },
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);

      final libraryCalls = <(AccountPlatform, bool)>[];
      await tester.pumpWidget(
        _wrapMobile(
          MobileAccountsPage(
            controller: controller,
            initialPlatform: AccountPlatform.qq,
            onLibrary: (platform, web) => libraryCalls.add((platform, web)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Launch QR login sheet
      await tester.tap(find.byKey(const ValueKey('mobile-qr-start-qq')));
      await tester.pumpAndSettle();
      expect(startCount, 1);
      expect(find.byKey(const ValueKey('mobile-qr-sheet-qq')), findsOneWidget);
      expect(qrScreens, [true]);

      // Switching to Cross-device mode and back NEVER restarts QR
      await tester.tap(
        find.byKey(const ValueKey('mobile-qr-mode-cross-device')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('用另一台设备上的'), findsOneWidget);
      expect(find.textContaining('保存二维码后在'), findsNothing);
      final light = find.byKey(const ValueKey('mobile-qr-screen-light'));
      await tester.ensureVisible(light);
      await tester.pumpAndSettle();
      await tester.tap(light);
      await tester.pumpAndSettle();
      expect(brightness, [true]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(brightness, [true, false]);
      await tester.tap(light);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('mobile-qr-mode-same-phone')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mobile-qr-mode-same-phone')));
      await tester.pumpAndSettle();
      expect(startCount, 1);
      expect(brightness, [true, false, true, false]);

      // Tap primary single-phone CTA: Save QR & Open QQ
      final sheetScroll = find.descendant(
        of: find.byKey(const ValueKey('mobile-qr-sheet-qq')),
        matching: find.byType(Scrollable),
      );
      final saveAndOpen = find.byKey(const ValueKey('mobile-qr-save-and-open'));
      await tester.scrollUntilVisible(
        saveAndOpen,
        160,
        scrollable: sheetScroll.first,
      );
      await tester.ensureVisible(saveAndOpen);
      await tester.pumpAndSettle();
      // Codec callbacks run on the engine thread. Flush widget microtasks
      // between their completions without advancing the simulated QR clock.
      await tester.tap(saveAndOpen);
      for (var i = 0; i < 200 && !openAppCompleter.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(openAppCompleter.isCompleted, isTrue);
      await tester.pumpAndSettle();

      expect(savedPngs, hasLength(1));
      expect(isPngBytes(savedPngs.single), isTrue);
      expect(openedApps, [
        {'provider': 'qq', 'method': 'qq'},
      ]);
      expect(clipboardWrites, 0);

      // Simulate returning from QQ app -> auto-checks SAME QR without refresh!
      final pollsBeforeResume = pollCount;
      confirmOnNextPoll = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      // The provider's 30-second interval elapsed while QQ was in front.
      // The pending check must wait for resume on the same challenge.
      await tester.pump(const Duration(seconds: 35));
      expect(pollCount, pollsBeforeResume);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle(const Duration(seconds: 2));

      expect(startCount, 1); // MUST NOT refresh QR on resume!
      expect(pollCount, greaterThan(pollsBeforeResume));
      expect(controller.state(AccountPlatform.qq).authorized, isTrue);
      expect(find.byKey(const ValueKey('mobile-qr-sheet-qq')), findsNothing);
      expect(qrScreens, [true, false]);
      expect(
        find.byKey(const ValueKey('mobile-success-banner-qq')),
        findsOneWidget,
      );

      // Tap Open Library on success banner -> invokes onLibrary(qq, false)
      await tester.tap(
        find.byKey(const ValueKey('mobile-notice-open-library-qq')),
      );
      await tester.pumpAndSettle();
      expect(libraryCalls, [(AccountPlatform.qq, false)]);

      final cleanup = find.byKey(
        const ValueKey('mobile-account-clean-images-qq'),
      );
      expect(cleaned, isEmpty);
      await tester.ensureVisible(cleanup);
      await tester.pumpAndSettle();
      await tester.tap(cleanup);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保留'));
      await tester.pumpAndSettle();
      expect(cleaned, isEmpty);
      await tester.tap(cleanup);
      await tester.pumpAndSettle();
      await tester.tap(find.text('清理'));
      await tester.pumpAndSettle();
      expect(cleaned, ['qq']);
      expect(cleanup, findsNothing);
      expect(controller.state(AccountPlatform.qq).authorized, isTrue);
    },
  );

  testWidgets(
    'method switching isolates rounds and passes exact method (wechat) to openAuthApp',
    (tester) async {
      await _setPhone(tester);
      final openedApps = <Map<Object?, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mobileAccountsChannel, (call) async {
            if (call.method == 'openAuthApp') {
              openedApps.add(call.arguments as Map<Object?, Object?>);
              return true;
            }
            if (call.method == 'saveQr') return true;
            return null;
          });

      final startedMethods = <String>[];
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async => null,
        qrProviders: {
          AccountPlatform.qq: _FakeQrProvider(
            methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
            hosts: const ['y.qq.com'],
            onStart: (method, op) async {
              startedMethods.add(method);
              return QrChallenge(
                session: 'session-${startedMethods.length}-$method',
                image: method == 'wechat' ? _syntheticJpeg : _syntheticPng,
                ttl: const Duration(minutes: 2),
                interval: const Duration(seconds: 30),
              );
            },
            onPoll: (challenge, op) async => const QrPoll(QrPhase.waiting),
            onProfile: (_, _) async => const AccountProfile('1', 'User'),
          ),
        },
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);

      await tester.pumpWidget(
        _wrapMobile(
          MobileAccountsPage(
            controller: controller,
            initialPlatform: AccountPlatform.qq,
            onLibrary: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('mobile-qr-start-qq')));
      await tester.pumpAndSettle();
      expect(startedMethods, ['qq']);

      // Switch to WeChat method -> starts clean round
      await tester.tap(find.byKey(const ValueKey('mobile-qr-method-wechat')));
      await tester.pumpAndSettle();
      expect(startedMethods, ['qq', 'wechat']);

      // Standalone open app passes method: 'wechat'
      final sheetScroll = find.descendant(
        of: find.byKey(const ValueKey('mobile-qr-sheet-qq')),
        matching: find.byType(Scrollable),
      );
      final openAppBtn = find.byKey(const ValueKey('mobile-qr-open-app'));
      await tester.scrollUntilVisible(
        openAppBtn,
        160,
        scrollable: sheetScroll.first,
      );
      await tester.tap(openAppBtn);
      await tester.pumpAndSettle();
      expect(openedApps, [
        {'provider': 'qq', 'method': 'wechat'},
      ]);

      // Close cancels login cleanly
      await tester.tap(find.byKey(const ValueKey('mobile-qr-close')));
      await tester.pumpAndSettle();
      expect(controller.qrLogin(AccountPlatform.qq), isNull);
    },
  );

  testWidgets(
    'NetEase 8821 security verification hides QR and triggers requestQrVerification',
    (tester) async {
      await _setPhone(tester);
      var verifyNativeCalled = false;
      final verifyCompleter = Completer<String?>();
      final secrets = <String, String>{};
      var pollStep = 0;

      final neteaseProvider = NeteaseQrProvider(
        transport: (request, op) async {
          final path = request.uri.path;
          if (path.endsWith('/login/qrcode/unikey')) {
            return QrResponse(
              200,
              utf8.encode(
                jsonEncode({'code': 200, 'unikey': 'abc12345678901234567'}),
              ),
            );
          }
          if (path.endsWith('/login/qrcode/client/login')) {
            pollStep++;
            if (pollStep == 1) {
              return QrResponse(200, utf8.encode(jsonEncode({'code': 8821})));
            }
            return QrResponse(
              200,
              utf8.encode(jsonEncode({'code': 803})),
              cookies: const {'MUSIC_U': 'verified-session-cookie'},
            );
          }
          if (path.endsWith('/nuser/account/get')) {
            return QrResponse(
              200,
              utf8.encode(
                jsonEncode({
                  'code': 200,
                  'account': {'id': 42},
                  'profile': {'userId': 42, 'nickname': '云村听客'},
                }),
              ),
            );
          }
          return QrResponse(404, const []);
        },
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'neteaseVerify':
              verifyNativeCalled = true;
              return verifyCompleter.future;
            case 'neteaseVerifyCancel':
              if (!verifyCompleter.isCompleted) verifyCompleter.complete(null);
              return null;
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.netease: neteaseProvider},
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);

      await tester.pumpWidget(
        _wrapMobile(
          MobileAccountsPage(
            controller: controller,
            initialPlatform: AccountPlatform.netease,
            onLibrary: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('mobile-qr-start-netease')));
      await tester.pumpAndSettle();
      // Advance past initial 2s poll interval to receive 8821
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mobile-qr-verification-card-netease')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mobile-qr-code-box-netease')),
        findsNothing,
      );

      final verifyBtn = find.byKey(const ValueKey('mobile-qr-verify'));
      await tester.ensureVisible(verifyBtn);
      await tester.tap(verifyBtn);
      await tester.pump();
      expect(verifyNativeCalled, isTrue);

      verifyCompleter.complete('valid-yidun-token');
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.netease).authorized, isTrue);
      expect(find.text('云村听客'), findsWidgets);
    },
  );

  testWidgets(
    'QQ official sign-in sheet completes and cancels cleanly on dismiss',
    (tester) async {
      await _setPhone(tester);
      var cancelCalls = 0;
      final signInCompleter = Completer<Object?>();

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'qqWebSignIn':
              return signInCompleter.future;
            case 'qqWebSignInCancel':
              cancelCalls++;
              if (!signInCompleter.isCompleted) {
                signInCompleter.completeError(
                  PlatformException(code: 'cancelled'),
                );
              }
              return null;
            default:
              return null;
          }
        },
        qrProviders: {
          AccountPlatform.qq: _FakeQrProvider(
            methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
            hosts: const ['y.qq.com'],
            onStart: (_, _) async =>
                QrChallenge(session: Object(), image: _syntheticPng),
            onPoll: (_, _) async => const QrPoll(QrPhase.waiting),
            onProfile: (_, _) async => const AccountProfile('1', 'QQ'),
          ),
        },
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);

      await tester.pumpWidget(
        _wrapMobile(
          MobileAccountsPage(
            controller: controller,
            initialPlatform: AccountPlatform.qq,
            onLibrary: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('mobile-qq-official-signin')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-qq-signin-sheet')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('mobile-qq-signin-close')));
      await tester.pumpAndSettle();
      expect(cancelCalls, greaterThanOrEqualTo(1));
    },
  );
}
