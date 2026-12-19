import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';

const _platform = AccountPlatform.netease;
const _channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
const _key = 'synthetic-qr-key';
const _captcha = 'synthetic-sdk-result';
const _device = 'NMTID=synthetic-device';
const _start = '/weapi/login/qrcode/unikey';
const _poll = '/weapi/login/qrcode/client/login';
const _profile = '/weapi/nuser/account/get';
const _webProfile = '/weapi/w/nuser/account/get';
const _pollData = {'type': 1, 'key': _key, 'csrf_token': ''};

void main() {
  testWidgets(
    'uses web type 1 and continues the original QR after user verification',
    (tester) async {
      final submitted = Completer<QrResponse>();
      final readProfile = Completer<QrResponse>();
      final fixture = await _Fixture.create(tester, [
        _ticket(),
        _reply(802),
        _reply(8821, cookies: {'NMTID': 'irrelevant-device'}),
        submitted.future,
        _reply(200, fields: {'account': null, 'profile': null}),
        readProfile.future,
      ]);
      final controller = fixture.controller;
      final login = controller.startQrLogin(_platform);
      await tester.pump();
      expect(fixture.view?.data, 'https://music.163.com/login?codekey=$_key');
      expect(fixture.requests.single.data, {'type': 1, 'csrf_token': ''});
      expect(fixture.view?.needsVerification, isFalse);
      controller.requestQrVerification(_platform);
      controller.requestQrCheck(_platform);
      await tester.pump();
      final deadline = fixture.view!.expiresAt;
      await tester.pump(const Duration(seconds: 2));
      expect(fixture.view?.phase, QrPhase.scanned);
      expect(fixture.view?.needsVerification, isTrue);
      expect(fixture.view?.verificationOpen, isFalse);
      expect(fixture.view?.checking, isFalse);
      expect(fixture.view?.expiresAt, deadline);
      expect((fixture.view?.data, fixture.view?.image), (null, null));
      controller.requestQrCheck(_platform);
      await tester.pump(const Duration(seconds: 3));
      expect(fixture.requests.map((request) => request.path), [
        _start,
        _poll,
        _poll,
      ]);
      expect(fixture.nativeCalls, isEmpty);

      await fixture.clickVerification(tester);
      expect(fixture.view?.verificationOpen, isTrue);
      controller.requestQrCheck(_platform);
      await fixture.clickVerification(tester);
      expect(fixture.windows, hasLength(1));
      expect(fixture.requests, hasLength(3));
      fixture.windows.first.complete(null);
      await tester.pump();
      expect(fixture.view?.needsVerification, isTrue);
      expect(fixture.view?.verificationOpen, isFalse);
      expect(fixture.view?.expiresAt, deadline);
      expect(controller.state(_platform).authorized, isFalse);

      await fixture.clickVerification(tester);
      expect(fixture.windows, hasLength(2));
      expect(
        fixture.nativeCalls[0].arguments,
        isNot(fixture.nativeCalls[1].arguments),
      );
      fixture.windows.last.complete(_captcha);
      await tester.pump();
      expect(fixture.view?.verificationOpen, isFalse);
      expect(fixture.view?.checking, isTrue);
      expect(fixture.view?.expiresAt, deadline);
      expect(fixture.requests.skip(1).map((request) => request.cookie), [
        _device,
        _device,
        _device,
      ]);
      expect(fixture.requests.skip(1).map((request) => request.data), [
        _pollData,
        _pollData,
        {..._pollData, 'secureCaptcha': _captcha},
      ]);
      await fixture.clickVerification(tester);
      controller.requestQrCheck(_platform);
      expect(fixture.nativeCalls, hasLength(2));
      expect(fixture.requests, hasLength(4));
      expect(controller.state(_platform).authorized, isFalse);

      submitted.complete(
        _reply(803, cookies: {'MUSIC_U': 'synthetic-account'}),
      );
      await tester.pump();
      expect(fixture.view?.phase, QrPhase.verifying);
      expect(fixture.view?.needsVerification, isFalse);
      expect(fixture.requests.skip(4).map((request) => request.path), [
        _profile,
        _webProfile,
      ]);
      expect(fixture.requests.skip(4).map((request) => request.data), [
        {'csrf_token': ''},
        {'csrf_token': ''},
      ]);
      expect(fixture.nativeCalls, hasLength(2));
      readProfile.complete(
        _reply(
          200,
          fields: {
            'account': {'id': 123},
            'profile': {'userId': 123, 'nickname': '测试账号'},
          },
        ),
      );
      await tester.pump();
      await login;
      expect(fixture.view?.phase, QrPhase.confirmed);
      expect(fixture.nativeCalls.map((call) => call.method), [
        'neteaseVerify',
        'neteaseVerify',
        'secretWrite',
      ]);
      expect(fixture.nativeCalls.last.arguments, {
        'provider': 'netease',
        'value': '{"MUSIC_U":"synthetic-account"}',
      });
    },
  );

  for (final continuePolling in [false, true]) {
    testWidgets(
      '${continuePolling ? 'later' : 'immediate'} repeated 8821 directs the user to the official site',
      (tester) async {
        final fixture = await _Fixture.create(tester, [
          _ticket(),
          _reply(8821),
          if (continuePolling) _reply(802),
          _reply(8821),
        ]);
        final outcome = expectLater(
          fixture.controller.startQrLogin(_platform),
          throwsA(_forbidden('查询扫码状态', 8821)),
        );
        await fixture.check(tester);
        await fixture.clickVerification(tester);
        fixture.windows.single.complete(_captcha);
        await tester.pump();
        if (continuePolling) {
          expect(fixture.view?.phase, QrPhase.scanned);
          expect(fixture.view?.needsVerification, isFalse);
          await tester.pump(const Duration(seconds: 2));
        }
        await outcome;
        expect(fixture.view?.phase, QrPhase.failed);
        expect(fixture.controller.state(_platform).authorized, isFalse);
        expect(fixture.requests.skip(1).map((request) => request.data), [
          _pollData,
          {..._pollData, 'secureCaptcha': _captcha},
          if (continuePolling) _pollData,
        ]);
        expect(fixture.nativeCalls.single.method, 'neteaseVerify');
      },
    );
  }

  for (final (stage, code, replies) in [
    ('获取二维码', 8821, [_reply(8821)]),
    ('查询扫码状态', -462, [_ticket(), _reply(-462)]),
    (
      '核验本人资料',
      8821,
      [
        _ticket(),
        _reply(803, cookies: {'MUSIC_U': 'synthetic-account'}),
        _reply(8821),
      ],
    ),
  ]) {
    testWidgets('$stage $code directs the user to the official site', (
      tester,
    ) async {
      final fixture = await _Fixture.create(tester, replies);
      final outcome = expectLater(
        fixture.controller.startQrLogin(_platform),
        throwsA(_forbidden(stage, code)),
      );
      await fixture.check(tester);
      await outcome;
      await fixture.clickVerification(tester);
      expect(fixture.view?.phase, QrPhase.failed);
      expect(fixture.view?.needsVerification, isFalse);
      expect(fixture.nativeCalls, isEmpty);
      expect(fixture.controller.state(_platform).authorized, isFalse);
    });
  }

  for (final (name, value) in <(String, Object)>[
    ('empty', ''),
    ('whitespace', '  '),
    ('control characters', 'test\nresult'),
    ('oversized', 'a' * 4097),
    ('wrong type', 1),
    (
      'unavailable',
      PlatformException(code: 'verification_unavailable', message: _captcha),
    ),
  ]) {
    testWidgets(
      '$name native result stays forbidden without an additional poll',
      (tester) async {
        final fixture = await _Fixture.create(tester, [
          _ticket(),
          _reply(8821),
        ]);
        final outcome = expectLater(
          fixture.controller.startQrLogin(_platform),
          throwsA(_forbidden('扫码安全验证', 8821)),
        );
        await fixture.check(tester);
        await fixture.clickVerification(tester);
        if (value is PlatformException) {
          fixture.windows.single.completeError(value);
        } else {
          fixture.windows.single.complete(value);
        }
        await tester.pump();
        await outcome;
        expect(fixture.view?.phase, QrPhase.failed);
        expect(fixture.view?.message, isNot(contains(_captcha)));
        expect(fixture.requests, hasLength(2));
        expect(fixture.nativeCalls.single.method, 'neteaseVerify');
      },
    );
  }

  for (final event in [
    'expiry',
    'cancel',
    'disable',
    'replace',
    'switch',
    'dispose',
  ]) {
    testWidgets(
      '$event cancels only the matching window and ignores a late result',
      (tester) async {
        final fixture = await _Fixture.create(tester, [
          _ticket(),
          _reply(8821),
          if (event == 'replace') _ticket(),
        ]);
        final controller = fixture.controller;
        const other = AccountPlatform.soda;
        await controller.install(other);
        await controller.setEnabled(other, true);
        final login = controller.startQrLogin(_platform);
        final outcome = event == 'expiry'
            ? expectLater(
                login,
                throwsA(
                  isA<AccountException>().having(
                    (error) => error.code,
                    'code',
                    AccountErrorCode.timeout,
                  ),
                ),
              )
            : login;
        await tester.pump();
        final deadline = fixture.view!.expiresAt!;
        await fixture.check(tester);
        expect(fixture.view?.expiresAt, deadline);
        await fixture.clickVerification(tester);
        Future<void>? replacement;
        switch (event) {
          case 'expiry':
            await tester.pump(deadline.difference(tester.binding.clock.now()));
            expect(fixture.view?.phase, QrPhase.expired);
          case 'cancel':
            controller.cancelLogin(_platform);
          case 'disable':
            await controller.setEnabled(_platform, false);
          case 'replace':
            replacement = controller.startQrLogin(_platform);
          case 'switch':
            replacement = controller.startQrLogin(other);
          case 'dispose':
            fixture.dispose();
        }
        await tester.pump();
        await outcome;
        if (replacement != null) {
          final active = event == 'switch' ? other : _platform;
          expect(controller.qrLogin(active)?.phase, QrPhase.waiting);
        }
        final [open, cancel] = fixture.nativeCalls;
        expect(open.method, 'neteaseVerify');
        expect(cancel.method, 'neteaseVerifyCancel');
        expect(cancel.arguments, open.arguments);
        final requestsBeforeLateResult = fixture.requests.length;
        fixture.windows.single.complete(_captcha);
        await tester.pump();
        expect(fixture.requests, hasLength(requestsBeforeLateResult));
        expect(fixture.nativeCalls, hasLength(2));
        expect(controller.state(_platform).authorized, isFalse);
        if (replacement != null) {
          controller.cancelLogin(event == 'switch' ? other : _platform);
          await replacement;
        }
      },
    );
  }

  test(
    'a bare provider throws on 8821 without a verification handler',
    () async {
      final replies = Queue.of([_ticket(), _reply(8821)]);
      final provider = NeteaseQrProvider(
        transport: (_, _) async => replies.removeFirst(),
      );
      final op = AccountOperation();
      final challenge = await provider.start('app', op);
      await expectLater(
        provider.poll(challenge, op),
        throwsA(_forbidden('查询扫码状态', 8821)),
      );
      expect(replies, isEmpty);
    },
  );
}

Matcher _forbidden(String stage, int code) => isA<AccountException>()
    .having((error) => error.code, 'code', AccountErrorCode.forbidden)
    .having(
      (error) => error.message,
      'message',
      allOf(contains(stage), contains('$code'), contains('官网')),
    );

QrResponse _ticket() => _reply(
  200,
  fields: {'unikey': _key},
  cookies: {'NMTID': 'synthetic-device'},
);

QrResponse _reply(
  int code, {
  Map<String, Object?> fields = const {},
  Map<String, String> cookies = const {},
}) => QrResponse(
  200,
  utf8.encode(jsonEncode({'code': code, ...fields})),
  cookies: cookies,
);

final class _Fixture {
  _Fixture(this.replies);

  final Queue<FutureOr<QrResponse>> replies;
  final requests =
      <({String path, String? cookie, Map<String, Object?> data})>[];
  final windows = <Completer<Object?>>[];
  final nativeCalls = <MethodCall>[];
  final receiveRandom = Random(31);
  late final AccountController controller;
  var _disposed = false;

  QrLoginView? get view => controller.qrLogin(_platform);

  static Future<_Fixture> create(
    WidgetTester tester,
    List<FutureOr<QrResponse>> replies,
  ) async {
    final fixture = _Fixture(Queue.of(replies));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, fixture.nativeCall);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    fixture.controller = AccountController.withDependencies(
      clock: tester.binding.clock.now,
      nativeCall: (method, args) =>
          _channel.invokeMethod<Object?>(method, args),
      qrProviders: {
        _platform: NeteaseQrProvider.forTesting(fixture.transport, Random(31)),
        AccountPlatform.soda: SodaQrProvider(
          transport: (_, _) async => _reply(
            200,
            fields: {
              'message': 'success',
              'data': {
                'token': 'other-ticket',
                'qrcode_index_url': 'https://bff-pc.qishui.com/ucenter_web/app/sdk-next?token=other-ticket',
                'copywriting': '请使用抖音 App 扫码登录',
              },
            },
          ),
        ),
      },
    );
    addTearDown(fixture.dispose);
    await fixture.controller.install(_platform);
    await fixture.controller.setEnabled(_platform, true);
    return fixture;
  }

  Future<QrResponse> transport(QrRequest request, AccountOperation op) async {
    requests.add((
      path: request.uri.path,
      cookie: request.headers['Cookie'],
      data: _decrypt(request, receiveRandom),
    ));
    return replies.removeFirst();
  }

  Future<Object?> nativeCall(MethodCall call) async {
    nativeCalls.add(call);
    switch (call.method) {
      case 'neteaseVerify':
        final arguments = call.arguments as Map<Object?, Object?>;
        expectSync(arguments.keys, unorderedEquals(['provider', 'attempt']));
        expectSync(arguments['provider'], 'netease');
        expectSync(arguments['attempt'], matches(r'^[0-9a-f]{32}$'));
        final window = Completer<Object?>();
        windows.add(window);
        return window.future;
      case 'neteaseVerifyCancel':
      case 'secretWrite':
        return null;
      default:
        fail('Unexpected native method ${call.method}');
    }
  }

  Future<void> check(WidgetTester tester) async {
    await tester.pump();
    controller.requestQrCheck(_platform);
    await tester.pump();
  }

  Future<void> clickVerification(WidgetTester tester) async {
    controller.requestQrVerification(_platform);
    await tester.pump();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    controller.dispose();
  }
}

Map<String, Object?> _decrypt(QrRequest request, Random random) {
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final requestKey = List.generate(
    16,
    (_) => alphabet.codeUnitAt(random.nextInt(alphabet.length)),
  );
  final fields = Uri.splitQueryString(utf8.decode(request.body!));

  String decrypt(String encoded, List<int> key) {
    final cipher = PaddedBlockCipher('AES/CBC/PKCS7')
      ..init(
        false,
        PaddedBlockCipherParameters(
          ParametersWithIV(
            KeyParameter(Uint8List.fromList(key)),
            ascii.encode('0102030405060708'),
          ),
          null,
        ),
      );
    return utf8.decode(cipher.process(base64Decode(encoded)));
  }

  final inner = decrypt(fields['params']!, requestKey);
  return jsonDecode(decrypt(inner, ascii.encode('0CoJUm6Qyw8W8jud')))
      as Map<String, Object?>;
}
