import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qq_consent.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _channel = 'com.xinglanzhenke.xlmusic/accounts';
const _qrKey = 'offline-confirmation-qr';
const _qqPollToken = '1163053321'; // ptqrtoken for the fixture's qrsig.
const _neteaseSession = 'NMTID=offline-qr-session';
const _neteaseVerificationResult = 'offline-verification-result';
const _oauthCode = '00112233445566778899AABBCCDDEEFF';
const _qqConsentRequiredMessage =
    '无法验证音乐平台账号。读取 QQ 互联授权结果失败。'
    'QQ 互联仍需授权（Q02），当前应用无法在本次扫码中继续授权。';
const _credentialKey = 'offline-confirmation-credential';
const _encryptedUin = 'offline-encrypted-uin';
const _name = '离线回归账号';
const _playlist = '离线回归歌单';
final _image = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a9xkAAAAASUVORK5CYII=',
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  for (final (flow, scenario) in [
    (_Flow.netease, _Scenario.normal),
    (_Flow.phoneQq, _Scenario.normal),
    (_Flow.wechat, _Scenario.normal),
    (_Flow.phoneQq, _Scenario.failSave),
    (_Flow.netease, _Scenario.neteaseVerification),
    (_Flow.phoneQq, _Scenario.qqEmptyFragment),
    (_Flow.phoneQq, _Scenario.qqWrongState),
    (_Flow.phoneQq, _Scenario.qqExtendedCallback),
    (_Flow.phoneQq, _Scenario.qqConsentRequired),
    (_Flow.phoneQq, _Scenario.qqConsentContinues),
    (_Flow.phoneQq, _Scenario.qqExtendedWrongState),
  ]) {
    final failSave = scenario == _Scenario.failSave;
    final verifyNetease = scenario == _Scenario.neteaseVerification;
    final continueQq = scenario == _Scenario.qqConsentContinues;
    final rejectCallback = scenario.rejectsQqCallback;
    final errorCode = switch (scenario) {
      _Scenario.failSave => AccountErrorCode.storage,
      _ when rejectCallback => AccountErrorCode.invalidResponse,
      _ => null,
    };
    final confirmedPollCount = verifyNetease ? 6 : 5;
    test('${flow.name}: ${scenario.description}', () async {
      final root = await Directory.systemTemp.createTemp('xl-qr-confirmation-');
      addTearDown(() => root.delete(recursive: true));
      final settings = File(
        '${root.path}/accounts-v1/${flow.platform.name}.json',
      );
      final fixture = _Script();
      final firstPoll = Completer<void>();
      final confirmation = Completer<void>();
      final exchange = Completer<void>();
      final profile = Completer<void>();
      final write = Completer<void>();
      final qqAuthorization = Completer<String?>();
      final qqConsentArguments = Completer<Map<String, Object?>>();
      late final ({String state, String ui, String page}) qqConsentRedirect;
      final verificationClosed = Completer<String?>();
      final verificationSucceeded = Completer<String>();
      final verificationAttempts = <String>{};
      final verificationCalls = [
        if (verifyNetease) ...['neteaseVerify', 'neteaseVerify'],
      ];
      final retryFirst = flow == _Flow.netease;
      fixture.steps.addAll([
        ..._challenge(flow),
        _poll(flow, QrPhase.waiting, release: firstPoll.future),
        if (retryFirst) _poll(flow, QrPhase.waiting, status: 503),
        _poll(flow, QrPhase.waiting),
        _poll(flow, QrPhase.scanned),
        _poll(flow, QrPhase.waiting, scanned: true),
        if (verifyNetease)
          _poll(flow, QrPhase.scanned, verificationRequired: true),
        _poll(
          flow,
          QrPhase.confirmed,
          scanned: true,
          release: confirmation.future,
        ),
        if (flow != _Flow.netease)
          ..._exchange(
            flow,
            exchange.future,
            scenario,
            onQqConsentRedirect: (redirect) => qqConsentRedirect = redirect,
          ),
        if (!rejectCallback) _profile(flow, release: profile.future),
        if (errorCode == null) ..._playlists(flow),
      ]);

      String? stored;
      final nativeCalls = <String>[];
      const codec = StandardMethodCodec();
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(_channel, (message) async {
        final call = codec.decodeMethodCall(message);
        nativeCalls.add(call.method);
        switch (call.method) {
          case 'neteaseVerify':
            expect(verifyNetease, isTrue);
            final args = call.arguments as Map<Object?, Object?>;
            expect(args.keys, unorderedEquals(['provider', 'attempt']));
            expect(args['provider'], 'netease');
            final attempt = args['attempt'] as String;
            expect(attempt, matches(r'^[0-9a-f]{32}$'));
            expect(verificationAttempts.add(attempt), isTrue);
            final result = verificationAttempts.length == 1
                ? await verificationClosed.future
                : await verificationSucceeded.future;
            return codec.encodeSuccessEnvelope(result);
          case 'secretWrite':
            final args = call.arguments as Map<Object?, Object?>;
            expect(args.keys, unorderedEquals(['provider', 'value']));
            expect(args['provider'], flow.platform.name);
            final value = args['value'] as String;
            expect(jsonDecode(value), flow.credential);
            await write.future;
            if (failSave) {
              return codec.encodeErrorEnvelope(code: 'keychain_error');
            }
            stored = value;
          case 'secretDelete':
            expect(call.arguments, {'provider': flow.platform.name});
            stored = null;
          default:
            fail('Unexpected account channel call ${call.method}');
        }
        return codec.encodeSuccessEnvelope(null);
      });
      addTearDown(() => messenger.setMockMessageHandler(_channel, null));

      var now = DateTime.utc(2026);
      final controller = AccountController.withDependencies(
        root: root,
        clock: () => now,
        qrProviders: {
          flow.platform: flow == _Flow.netease
              ? NeteaseQrProvider(transport: fixture.send)
              : QqQrProvider(
                  transport: fixture.send,
                  consent: continueQq
                      ? QqConsent(
                          nativeCall: (method, args) async {
                            expect(method, 'authorize');
                            qqConsentArguments.complete(args);
                            return qqAuthorization.future;
                          },
                        )
                      : null,
                ),
        },
        spotifyTransport: (_, _) async => fail('Unexpected Spotify request'),
      );
      addTearDown(controller.dispose);
      final platform = flow.platform;
      await controller.install(platform);
      await controller.setEnabled(platform, true);
      final phases = <QrPhase>[];
      final firstPage = Completer<AccountPage>();
      AccountState? publishedAccount;
      controller.addListener(() {
        final phase = controller.qrLogin(platform)?.phase;
        if (phase == null) return;
        if (phases.lastOrNull != phase) phases.add(phase);
        if (errorCode == null &&
            phase == QrPhase.confirmed &&
            !firstPage.isCompleted) {
          // A listener can request playlists as soon as success is published.
          publishedAccount = controller.state(platform);
          firstPage.complete(controller.playlists(platform));
        }
      });

      final outcome = controller
          .startQrLogin(platform, method: flow.method)
          .then<Object?>((_) => null, onError: (Object error) => error);
      await _settle();
      final challenge = controller.qrLogin(platform)!;
      expect(challenge.method, flow.method);
      if (flow == _Flow.netease) {
        expect(challenge.data, 'https://music.163.com/login?codekey=$_qrKey');
      } else {
        expect(challenge.image, _image);
      }

      void expectPolling(
        QrPhase phase,
        int count, {
        bool checking = false,
        bool retrying = false,
      }) {
        final view = controller.qrLogin(platform)!;
        expect(
          (view.phase, view.pollCount, view.checking, view.retrying),
          (phase, count, checking, retrying),
        );
        expect(view.method, flow.method);
        expect(view.data, challenge.data);
        expect(view.image, challenge.image);
      }

      void expectVerifying() {
        final view = controller.qrLogin(platform)!;
        expect(
          (view.phase, view.pollCount, view.checking, view.retrying),
          (QrPhase.verifying, confirmedPollCount, false, false),
          reason: view.message,
        );
        expect((view.data, view.image), (null, null));
        expect((view.needsVerification, view.verificationOpen), (false, false));
        final state = controller.state(platform);
        expect(state.authorization, AccountAuthorization.authorizing);
        expect(state.profile, isNull);
      }

      Future<void> tapCheck({bool cooldownElapsed = false}) async {
        // Advance the injected clock past the manual check cooldown. The
        // event turn drains ready work without sleeping for automatic polling.
        if (cooldownElapsed) now = now.add(const Duration(seconds: 2));
        for (var tap = 0; tap < 3; tap++) {
          controller.requestQrCheck(platform);
        }
        await _settle();
      }

      expectPolling(QrPhase.waiting, 0);
      await tapCheck();
      fixture.expectLast('waiting');
      expectPolling(QrPhase.waiting, 0, checking: true);
      final duringFirstPoll = fixture.calls.length;
      await tapCheck(cooldownElapsed: true);
      expect(fixture.calls.length, duringFirstPoll);
      expectPolling(QrPhase.waiting, 0, checking: true);
      firstPoll.complete();
      await _settle();
      expect(fixture.calls.length, duringFirstPoll);
      expectPolling(QrPhase.waiting, 1);

      if (retryFirst) {
        await tapCheck(cooldownElapsed: true);
        fixture.expectLast('unavailable');
        expectPolling(QrPhase.waiting, 1, retrying: true);
      }
      await tapCheck(cooldownElapsed: true);
      expectPolling(QrPhase.waiting, 2);
      await tapCheck(cooldownElapsed: true);
      expectPolling(QrPhase.scanned, 3);
      final scannedDeadline = controller.qrLogin(platform)!.expiresAt;
      await tapCheck(cooldownElapsed: true);
      expectPolling(QrPhase.scanned, 4);
      expect(controller.qrLogin(platform)!.expiresAt, scannedDeadline);

      await tapCheck(cooldownElapsed: true);
      if (verifyNetease) {
        fixture.expectLast('verification required');
        final pausedAt = fixture.calls.length;

        void expectPaused({required bool windowOpen}) {
          final view = controller.qrLogin(platform)!;
          expect(view.needsVerification, isTrue);
          expect(view.verificationOpen, windowOpen);
          expect(view.expiresAt, scannedDeadline);
          expect(view.checking, isFalse);
          expect(fixture.calls.length, pausedAt);
          expect(
            controller.state(platform).authorization,
            AccountAuthorization.authorizing,
          );
        }

        await tapCheck(cooldownElapsed: true);
        expectPaused(windowOpen: false);
        expect(nativeCalls, isEmpty);

        controller.requestQrVerification(platform);
        await tapCheck(cooldownElapsed: true);
        expectPaused(windowOpen: true);
        expect(nativeCalls, ['neteaseVerify']);
        verificationClosed.complete(null);
        await _settle();
        expectPaused(windowOpen: false);
        expect(nativeCalls, ['neteaseVerify']);

        controller.requestQrVerification(platform);
        await _settle();
        expectPaused(windowOpen: true);
        expect(nativeCalls, verificationCalls);
        verificationSucceeded.complete(_neteaseVerificationResult);
        await _settle();
        fixture.expectLast('confirmed');
        final resumed = controller.qrLogin(platform)!;
        expect(resumed.verificationOpen, isFalse);
        expect(resumed.expiresAt, scannedDeadline);
      } else {
        fixture.expectLast('confirmed');
        expectPolling(QrPhase.scanned, 4, checking: true);
      }
      final duringConfirmation = fixture.calls.length;
      await tapCheck(cooldownElapsed: true);
      expect(fixture.calls.length, duringConfirmation);
      confirmation.complete();
      await _settle();
      if (continueQq) {
        expect(qqConsentArguments.isCompleted, isTrue);
        final arguments = await qqConsentArguments.future;
        expect(arguments, {
          'attempt': allOf(
            matches(r'^[0-9a-f]{32}$'),
            isNot(qqConsentRedirect.state),
          ),
          'state': qqConsentRedirect.state,
          'ui': qqConsentRedirect.ui,
          'page': qqConsentRedirect.page,
          'cookies': [
            {
              'name': 'p_uin',
              'path': '/',
              'value': 'offline-uin',
              'httpOnly': true,
            },
            {
              'name': 'p_skey',
              'path': '/',
              'value': 'offline-skey',
              'httpOnly': false,
            },
            {
              'name': 'pt_oauth_token',
              'path': '/',
              'value': 'offline-graph',
              'httpOnly': true,
            },
          ],
        });
        expectVerifying();
        fixture.expectLast('authorize');
        expect(controller.qrLogin(platform)?.message, contains('请在 QQ 互联窗口'));
        expect(nativeCalls, isEmpty);
        now = now.add(const Duration(seconds: 90));
        qqAuthorization.complete(
          'https://y.qq.com/portal/wx_redirect.html?code=$_oauthCode'
          '&state=${arguments['state']}',
        );
        await _settle();
        expect(controller.qrLogin(platform)?.message, '正在核验 QQ 音乐账号');
      }
      if (flow != _Flow.netease && !rejectCallback) {
        expectVerifying();
        fixture.expectLast('exchange');
        final duringExchange = fixture.calls.length;
        await tapCheck(cooldownElapsed: true);
        expect(fixture.calls.length, duringExchange);
        expect(nativeCalls, isEmpty);
        exchange.complete();
        await _settle();
      }
      if (!rejectCallback) {
        fixture.expectLast('self profile');
        expectVerifying();
        final duringProfile = fixture.calls.length;
        await tapCheck(cooldownElapsed: true);
        expect(fixture.calls.length, duringProfile);
        expect(nativeCalls, verificationCalls);
        profile.complete();
        await _settle();

        expectVerifying();
        expect(nativeCalls, [...verificationCalls, 'secretWrite']);
        expect(stored, isNull);
        await tapCheck(cooldownElapsed: true);
        expect(fixture.calls.length, duringProfile);
        expect(nativeCalls, [...verificationCalls, 'secretWrite']);
        write.complete();
      }
      final error = await outcome;
      expect(error, errorCode == null ? isNull : _accountError(errorCode));

      final state = controller.state(platform);
      expect((state.installed, state.enabled), (true, true));
      expect(jsonDecode(await settings.readAsString()), {
        'version': 1,
        'installed': true,
        'enabled': true,
        'linked': errorCode == null,
      });
      final terminal = controller.qrLogin(platform)!;
      expect(terminal.pollCount, confirmedPollCount);
      expect(
        (terminal.data, terminal.image, terminal.checking, terminal.retrying),
        (null, null, false, false),
      );
      expect(phases, [
        QrPhase.preparing,
        QrPhase.waiting,
        QrPhase.scanned,
        QrPhase.verifying,
        errorCode == null ? QrPhase.confirmed : QrPhase.failed,
      ]);
      if (errorCode != null) {
        expect(state.authorization, AccountAuthorization.signedOut);
        expect(state.profile, isNull);
        expect(terminal.message, (error as AccountException).message);
        expect(terminal.message, switch (scenario) {
          _Scenario.failSave => contains(Platform.isWindows ? '加密存储' : '钥匙串'),
          _Scenario.qqConsentRequired => _qqConsentRequiredMessage,
          _ => contains('会话不匹配'),
        });
        if (scenario == _Scenario.qqConsentRequired) {
          expect(
            terminal.message,
            isNot(anyOf(contains('安全校验'), contains('重新扫码'))),
          );
          fixture.expectLast('authorize');
        }
        expect(stored, isNull);
        await expectLater(
          controller.playlists(platform),
          throwsA(_accountError(AccountErrorCode.unauthorized)),
        );
        expect(nativeCalls, [
          if (failSave) ...['secretWrite', 'secretDelete'],
        ]);
      } else {
        expect(state.authorization, AccountAuthorization.authorized);
        expect((state.profile?.id, state.profile?.name), (flow.id, _name));
        final published = publishedAccount!;
        expect(published.busy, isFalse);
        expect(published.authorization, AccountAuthorization.authorized);
        expect(
          (published.profile?.id, published.profile?.name),
          (flow.id, _name),
        );
        expect(jsonDecode(stored!), flow.credential);
        expect(nativeCalls, [...verificationCalls, 'secretWrite']);
        final page = await firstPage.future;
        expect(page.items.map((item) => (item.id, item.name)), [
          (flow.playlistId, _playlist),
        ]);
        expect(page.hasMore, isFalse);
      }
      expect(controller.state(platform).busy, isFalse);
      await tapCheck(cooldownElapsed: true);
      fixture.expectDone();
    });
  }
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

Matcher _accountError(AccountErrorCode code) =>
    isA<AccountException>().having((e) => e.code, 'code', code);

enum _Scenario {
  normal('same QR through confirmation and first playlist page'),
  failSave('Keychain error stays signed out'),
  neteaseVerification(
    '8821 waits for user verification and resumes the same QR',
  ),
  qqEmptyFragment('trusted callback with a trailing # completes login'),
  qqWrongState('callback with a trailing # and wrong state stays signed out'),
  qqExtendedCallback('trusted callback with extra fields completes login'),
  qqConsentRequired('continuation page stays unopened and signed out'),
  qqConsentContinues(
    'continues QQ consent then verifies and saves the same scan',
  ),
  qqExtendedWrongState('callback with extra fields rejects the wrong state');

  const _Scenario(this.description);

  final String description;

  bool get wrongQqState => this == qqWrongState || this == qqExtendedWrongState;
  bool get rejectsQqCallback => wrongQqState || this == qqConsentRequired;
  bool get extendedQqCallback =>
      this == qqExtendedCallback || this == qqExtendedWrongState;
}

enum _Flow {
  netease(AccountPlatform.netease, 'app', '10001', '7', 0),
  phoneQq(AccountPlatform.qq, 'qq', '10002', '198:7', 2),
  wechat(AccountPlatform.qq, 'wechat', '8765432109876543210', '198:7', 1);

  const _Flow(
    this.platform,
    this.method,
    this.id,
    this.playlistId,
    this.loginType,
  );
  final AccountPlatform platform;
  final String method;
  final String id;
  final String playlistId;
  final int loginType;

  Map<String, Object?> get credential => this == netease
      ? {'MUSIC_U': _credentialKey}
      : {
          'v': 1,
          'id': id,
          'key': _credentialKey,
          'type': loginType,
          'encryptedUin': _encryptedUin,
          'expiresAt': null,
        };
}

typedef _Step = (String, Future<void>?, QrResponse Function(QrRequest));

final class _Script {
  final steps = <_Step>[];
  final calls = <String>[];
  bool _active = false;

  Future<QrResponse> send(QrRequest request, AccountOperation op) async {
    op.check();
    final index = calls.length;
    calls.add('unexpected ${request.uri.host}${request.uri.path}');
    expect(_active, isFalse, reason: 'QR transport requests must be serial');
    expect(index, lessThan(steps.length), reason: calls.last);
    expect(request.uri.scheme, 'https');
    final (label, release, reply) = steps[index];
    calls[index] = label;
    _active = true;
    try {
      final response = reply(request);
      if (release != null) await release;
      return response;
    } finally {
      _active = false;
    }
  }

  void expectLast(String label) => expect(calls.last, label);
  void expectDone() => expect(calls, steps.map((step) => step.$1).toList());
}

Iterable<_Step> _challenge(_Flow flow) sync* {
  switch (flow) {
    case _Flow.netease:
      yield (
        'issue QR',
        null,
        (request) {
          _endpoint(
            request,
            'music.163.com/weapi/login/qrcode/unikey',
            method: 'POST',
          );
          return _json(
            {'code': 200, 'unikey': _qrKey},
            cookies: {'NMTID': 'offline-qr-session'},
          );
        },
      );
    case _Flow.phoneQq:
      yield (
        'issue QR',
        null,
        (request) {
          _endpoint(request, 'xui.ptlogin2.qq.com/ssl/ptqrshow');
          expect(request.uri.queryParameters['pt_3rd_aid'], '100497308');
          return QrResponse(200, _image, cookies: {'qrsig': _qrKey});
        },
      );
    case _Flow.wechat:
      yield (
        'QR page',
        null,
        (request) {
          _endpoint(request, 'open.weixin.qq.com/connect/qrconnect');
          expect(request.uri.queryParameters['scope'], 'snsapi_login');
          return _text('<img class="qrcode" src="/connect/qrcode/$_qrKey">');
        },
      );
      yield (
        'issue QR',
        null,
        (request) {
          _endpoint(request, 'open.weixin.qq.com/connect/qrcode/$_qrKey');
          return QrResponse(200, _image);
        },
      );
  }
}

_Step _poll(
  _Flow flow,
  QrPhase phase, {
  bool scanned = false,
  bool verificationRequired = false,
  int status = 200,
  Future<void>? release,
}) => (
  switch (status) {
    200 when verificationRequired => 'verification required',
    200 => phase.name,
    _ => 'unavailable',
  },
  release,
  (request) {
    final query = request.uri.queryParameters;
    switch (flow) {
      case _Flow.netease:
        _endpoint(
          request,
          'music.163.com/weapi/login/qrcode/client/login',
          method: 'POST',
        );
        // The QR key is encrypted in WEAPI. NMTID follows the issued QR session.
        expect(request.headers['Cookie'], _neteaseSession);
        if (status != 200) return QrResponse(status, []);
        return _json(
          {
            'code': switch (phase) {
              _ when verificationRequired => 8821,
              QrPhase.waiting => 801,
              QrPhase.scanned => 802,
              _ => 803,
            },
          },
          cookies: phase == QrPhase.confirmed
              ? {'MUSIC_U': _credentialKey}
              : const {},
        );
      case _Flow.phoneQq:
        _endpoint(request, 'xui.ptlogin2.qq.com/ssl/ptqrlogin');
        expect(request.headers['cookie'], 'qrsig=$_qrKey');
        expect(query['ptqrtoken'], _qqPollToken);
        final code = switch (phase) {
          QrPhase.waiting => '66',
          QrPhase.scanned => '67',
          _ => '0',
        };
        final signature = phase == QrPhase.confirmed
            ? 'https://ssl.ptlogin2.graph.qq.com/check_sig'
            : '';
        return _text(
          "ptuiCB('$code','0','$signature','0','status','offline');",
        );
      case _Flow.wechat:
        _endpoint(request, 'lp.open.weixin.qq.com/connect/l/qrconnect');
        expect(query['uuid'], _qrKey);
        expect(query['last'], scanned ? '404' : isNull);
        final code = switch (phase) {
          QrPhase.waiting => 408,
          QrPhase.scanned => 404,
          _ => 405,
        };
        return _text(
          "window.wx_errcode=$code;window.wx_code='${phase == QrPhase.confirmed ? _oauthCode : ''}';",
        );
    }
  },
);

Iterable<_Step> _exchange(
  _Flow flow,
  Future<void> release,
  _Scenario scenario, {
  required void Function(({String state, String ui, String page}) redirect)
  onQqConsentRedirect,
}) sync* {
  if (flow == _Flow.phoneQq) {
    yield (
      'check signature',
      null,
      (request) {
        _endpoint(request, 'ssl.ptlogin2.graph.qq.com/check_sig');
        return const QrResponse(
          302,
          [],
          headers: {
            'location': ['https://graph.qq.com/oauth2.0/login_jump'],
            'set-cookie': [
              'p_uin=offline-uin; Domain=.graph.qq.com; Secure',
              'p_skey=offline-skey; Domain=.graph.qq.com; Secure',
              'pt_oauth_token=offline-graph; Domain=.graph.qq.com; Secure',
            ],
          },
        );
      },
    );
    yield (
      'authorization page',
      null,
      (request) {
        _endpoint(request, 'graph.qq.com/oauth2.0/login_jump');
        return _text('');
      },
    );
    yield (
      'authorize',
      null,
      (request) {
        _endpoint(request, 'graph.qq.com/oauth2.0/authorize', method: 'POST');
        final form = Uri(query: utf8.decode(request.body!)).queryParameters;
        final ui = form['ui']!;
        expect(
          ui,
          matches(
            r'^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$',
          ),
        );
        expect(
          request.headers['cookie'],
          'p_uin=offline-uin; p_skey=offline-skey; pt_oauth_token=offline-graph; ui=$ui',
        );
        expect(form['scope'], 'get_user_info');
        final state = form['state']!;
        expect(state, matches(r'^[a-f0-9]{32}$'));
        final callback = Uri.parse(form['redirect_uri']!);
        expect(callback.origin, 'https://y.qq.com');
        expect(callback.path, '/portal/wx_redirect.html');
        expect(callback.queryParameters['login_type'], '1');
        expect(callback.queryParameters['surl'], 'https://y.qq.com/');
        if (scenario == _Scenario.qqConsentRequired ||
            scenario == _Scenario.qqConsentContinues) {
          final continuation = Uri.https('graph.qq.com', '/oauth2.0/show', {
            'which': 'Login',
            'display': 'pc',
            'response_type': 'code',
            'client_id': form['client_id']!,
            'redirect_uri': '$callback',
            'scope': form['scope']!,
            'state': state,
          }).toString();
          onQqConsentRedirect((state: state, ui: ui, page: continuation));
          return QrResponse(
            302,
            [],
            headers: {
              'location': [continuation],
            },
          );
        }
        final returnedState = scenario.wrongQqState
            ? state.replaceRange(0, 1, state.startsWith('0') ? '1' : '0')
            : state;
        final location = callback.replace(
          queryParameters: {
            ...callback.queryParameters,
            'code': _oauthCode,
            'state': returnedState,
            if (scenario.extendedQqCallback) ...{
              'use_customer_cb': '1',
              'auth_time': '1767225600000',
            },
          },
        );
        final suffix = switch (scenario) {
          _Scenario.qqEmptyFragment || _Scenario.qqWrongState => '#',
          _ when scenario.extendedQqCallback => '&',
          _ => '',
        };
        return QrResponse(
          302,
          [],
          headers: {
            'location': ['$location$suffix'],
          },
        );
      },
    );
  }
  if (scenario.rejectsQqCallback) return;
  yield (
    'exchange',
    release,
    (request) {
      expect(request.headers['cookie'], isNull);
      final wechat = flow == _Flow.wechat;
      return _musicu(
        flow,
        request,
        wechat ? 'music.login.LoginServer' : 'QQConnectLogin.LoginServer',
        wechat ? 'Login' : 'QQLogin',
        {'code': _oauthCode, if (wechat) 'strAppid': 'wx48db31d50e334801'},
        {
          'loginType': flow.loginType,
          'str_musicid': flow.id,
          'musickey': _credentialKey,
          'encryptUin': _encryptedUin,
        },
        authenticated: false,
      );
    },
  );
}

_Step _profile(_Flow flow, {Future<void>? release}) => (
  'self profile',
  release,
  (request) {
    if (flow == _Flow.netease) {
      _neteaseLibrary(request, '/nuser/account/get');
      return _json({
        'code': 200,
        'account': {'id': flow.id},
        'profile': {'userId': flow.id, 'nickname': _name},
      });
    }
    return _musicu(
      flow,
      request,
      'music.UserInfo.userInfoServer',
      'GetLoginUserInfo',
      {},
      {
        'errMsg': 'OK',
        'info': {'str_musicid': flow.id, 'nick': _name},
      },
    );
  },
);

Iterable<_Step> _playlists(_Flow flow) sync* {
  if (flow == _Flow.netease) {
    yield _profile(flow);
    yield (
      'playlists',
      null,
      (request) {
        _neteaseLibrary(request, '/user/playlist');
        return _json({
          'code': 200,
          'playlist': [
            {'id': 7, 'name': _playlist},
          ],
          'more': false,
        });
      },
    );
  } else {
    yield (
      'created playlists',
      null,
      (request) => _musicu(
        flow,
        request,
        'music.musicasset.PlaylistBaseRead',
        'GetPlaylistByUin',
        {'uin': flow.id},
        {
          'v_playlist': [
            {'tid': 198, 'dirId': 7, 'dirName': _playlist},
          ],
        },
      ),
    );
    yield (
      'favorite playlists',
      null,
      (request) => _musicu(
        flow,
        request,
        'music.musicasset.PlaylistFavRead',
        'GetPlaylistFavInfo_v2',
        {'uin': _encryptedUin, 'offset': 0, 'size': 19},
        {'v_list': [], 'total': 0, 'hasmore': false},
      ),
    );
  }
}

void _neteaseLibrary(QrRequest request, String path) {
  _endpoint(request, 'music.163.com/weapi$path', method: 'POST');
  expect(request.headers['Cookie'], 'MUSIC_U=$_credentialKey');
}

QrResponse _musicu(
  _Flow flow,
  QrRequest request,
  String module,
  String method,
  Map<String, Object?> params,
  Map<String, Object?> data, {
  bool authenticated = true,
}) {
  _endpoint(request, 'u.y.qq.com/cgi-bin/musicu.fcg', method: 'POST');
  final body = jsonDecode(utf8.decode(request.body!)) as Map<String, dynamic>;
  final slot = authenticated ? 'req_0' : 'req';
  expect(body[slot], {'module': module, 'method': method, 'param': params});
  final comm = body['comm'] as Map<String, dynamic>;
  if (authenticated) {
    expect(comm['uin'], flow.id);
    expect(comm['tmeLoginType'], '${flow.loginType}');
    expect(
      request.headers['cookie'],
      allOf(
        contains('qqmusic_uin=${flow.id}'),
        contains('qqmusic_key=$_credentialKey'),
      ),
    );
  } else if (flow == _Flow.wechat) {
    expect(comm['tmeLoginType'], '1');
  } else {
    expect(request.uri, Uri.https('u.y.qq.com', '/cgi-bin/musicu.fcg'));
    expect(request.headers['referer'], 'https://y.qq.com/');
    expect(body.keys, unorderedEquals(['comm', 'req']));
    expect(comm, {
      'g_tk': 5381,
      'ct': 24,
      'platform': 'yqq',
      'cv': 0,
      'tmeLoginType': '2',
    });
  }
  return _json({
    'code': 0,
    slot: {'code': 0, 'data': data},
  });
}

void _endpoint(QrRequest request, String endpoint, {String method = 'GET'}) {
  expect('${request.uri.host}${request.uri.path}', endpoint);
  expect(request.method, method);
}

QrResponse _json(Object data, {Map<String, String> cookies = const {}}) =>
    QrResponse(200, utf8.encode(jsonEncode(data)), cookies: cookies);

QrResponse _text(String data) => QrResponse(200, utf8.encode(data));
