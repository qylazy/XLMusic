import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/account_page.dart';
import 'package:xl_music/src/account_qr_dialog.dart';
import 'package:xl_music/src/accounts.dart' as accounts show AccountPage;
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/plugin_hub.dart';
import 'package:xl_music/src/sources.dart';

const _syntheticQrUrl = 'https://example.com/xlmusic-qr-demo-2026';
const _qqConsentRequiredMessage =
    '无法验证音乐平台账号。读取 QQ 互联授权结果失败。'
    'QQ 互联仍需授权（Q02），当前应用无法在本次扫码中继续授权。';
const _qqReauth = '继续 QQ 互联授权失败。QQ 互联要求重新登录，请改用官方 QQ 扫码并在手机 QQ 完成验证。';
const _qqConsentLoadFailure = '继续 QQ 互联授权失败。无法加载 QQ 互联授权页面，请检查网络后重试。';

String? _resolvedReviewDir() {
  final qrDir = Platform.environment['XL_QR_REVIEW_DIR']?.trim();
  if (qrDir != null && qrDir.isNotEmpty) return qrDir;
  final frameDir = Platform.environment['XL_FRAME_DIR']?.trim();
  if (frameDir != null && frameDir.isNotEmpty) return frameDir;
  return null;
}

class _ReviewDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    index = start;
    playing = false;
    notifyListeners();
  }

  @override
  Future<void> jump(int index) async {
    this.index = index;
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async => position.value = value;

  @override
  Future<void> setVolume(double value) async => volume = value;
}

class _OfflineLyricProvider implements LyricProvider {
  const _OfflineLyricProvider(this.source, this.hosts);

  @override
  final LyricSource source;
  @override
  final Set<String> hosts;

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async =>
      const [];

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async =>
      null;
}

Future<void> _loadReviewFonts() async {
  Future<void> register(String family, File file) async {
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }

  final cjkOverride = Platform.environment['XL_CJK_FONT']?.trim();
  final chinese = File(
    cjkOverride != null && cjkOverride.isNotEmpty
        ? cjkOverride
        : '/System/Library/Fonts/STHeiti Light.ttc',
  );
  final latin = File('/System/Library/Fonts/SFNS.ttf');
  for (final family in [
    'Roboto',
    'Ahem',
    'FlutterTest',
    '.AppleSystemUIFont',
    'SF Pro Text',
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
  ]) {
    await register(family, chinese);
    await register(family, latin);
  }
  await register('PingFang SC', chinese);
  await register('PingFang SC', latin);
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

/// Minimal valid 1x1 white PNG bytes for testing [QrLoginView.image] rendering
/// without any real QR image.
final Uint8List _syntheticPngBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, // 1x1
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE,
  0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, // IDAT
  0x08, 0xD7, 0x63, 0xF8, 0xFF, 0xFF, 0x3F, 0x00,
  0x05, 0xFE, 0x02, 0xFE, 0xDC, 0xCC, 0x59, 0xE7,
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, // IEND
  0xAE, 0x42, 0x60, 0x82,
]);

final class _MockQrProvider implements QrAccountProvider {
  _MockQrProvider({
    required this.methods,
    required this.hosts,
    required this.onStart,
    required this.onPoll,
    required this.onProfile,
    required this.onPage,
  });

  @override
  final Map<String, String> methods;

  @override
  final List<String> hosts;

  Future<QrChallenge> Function(String method, AccountOperation op) onStart;
  Future<QrPoll> Function(QrChallenge challenge, AccountOperation op) onPoll;
  Future<AccountProfile> Function(String credential, AccountOperation op)
  onProfile;
  Future<accounts.AccountPage> Function(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  )
  onPage;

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
  ) => onPage(credential, playlistId, offset, limit, op);
}

Widget _wrapHost({
  required Widget child,
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  double textScale = 1.0,
  GlobalKey? boundaryKey,
}) {
  Widget app = MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: musicTheme(brightness),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: disableAnimations,
        textScaler: TextScaler.linear(textScale),
      ),
      child: inner!,
    ),
    home: Scaffold(body: child),
  );
  if (boundaryKey != null) {
    app = RepaintBoundary(key: boundaryKey, child: app);
  }
  return app;
}

QrResponse _jsonQrResponse(
  Object body, {
  int status = 200,
  Map<String, String> cookies = const {},
}) => QrResponse(status, utf8.encode(jsonEncode(body)), cookies: cookies);

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

Future<void> _openQqDirectQrDialog(
  WidgetTester tester, {
  bool settle = true,
}) async {
  final qqCard = find.byKey(const ValueKey('account-card-qq'));
  await tester.scrollUntilVisible(
    qqCard,
    240,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  final directBtn = find.byKey(const ValueKey('account-qr-login-qq'));
  await tester.ensureVisible(directBtn);
  await tester.pumpAndSettle();
  await tester.tap(directBtn);
  if (settle) {
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final reviewDir = _resolvedReviewDir();
  final explicitCjkFont = Platform.environment['XL_CJK_FONT']?.trim();

  setUpAll(() async {
    if (!Platform.isMacOS) return;
    if (reviewDir == null &&
        (explicitCjkFont == null || explicitCjkFont.isEmpty)) {
      return;
    }
    await _loadReviewFonts();
  });
  testWidgets(
    'First-time QR consent blocks unapproved network calls, supports 1-click confirm -> scan -> phases -> profile & paginated playlists without playback controls -> logout cleanup',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var startCount = 0;
      var pollCount = 0;
      var spotifyTouched = false;
      String? storedSecret;
      final pollSteps = <Completer<QrPoll>>[];
      var failFirstTrackLoad = true;

      final neteaseProvider = _MockQrProvider(
        methods: const {'app': '网易云音乐 App'},
        hosts: const ['music.163.com', 'interface.music.163.com'],
        onStart: (method, op) async {
          startCount++;
          return const QrChallenge(
            session: 'demo-session-1',
            data: _syntheticQrUrl,
            ttl: Duration(minutes: 2),
            interval: Duration(milliseconds: 20),
          );
        },
        onPoll: (challenge, op) {
          pollCount++;
          final completer = Completer<QrPoll>();
          pollSteps.add(completer);
          return op.wait(completer.future);
        },
        onProfile: (credential, op) async =>
            const AccountProfile('u-demo-1001', '合成演示听众'),
        onPage: (credential, playlistId, offset, limit, op) async {
          if (playlistId == null) {
            if (offset == 0) {
              return accounts.AccountPage(const [
                AccountItem('pl-1', '清晨民谣', '18 首'),
              ], 20);
            }
            return accounts.AccountPage(const [
              AccountItem('pl-2', '晚风电音', '9 首'),
            ], null);
          }
          if (failFirstTrackLoad) {
            failFirstTrackLoad = false;
            throw const AccountException(
              AccountErrorCode.network,
              '网络波动，读取曲目失败',
            );
          }
          if (offset == 0) {
            return accounts.AccountPage(const [
              AccountItem('tr-1', '合成序曲', '演示乐队'),
            ], 20);
          }
          return accounts.AccountPage(const [
            AccountItem('tr-2', '月色微光', '演示乐队'),
          ], null);
        },
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        spotifyTransport: (request, op) async {
          spotifyTouched = true;
          return const SpotifyResponse(500);
        },
        qrProviders: {AccountPlatform.netease: neteaseProvider},
      );
      await controller.load();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // Quick QR entry is visible immediately at the top without scrolling.
      final quickNetease = find.byKey(
        const ValueKey('account-quick-qr-netease'),
      );
      expect(quickNetease, findsOneWidget);
      expect(startCount, 0);

      // 1. Cancel first-time consent -> no install, no enable, zero network calls.
      await tester.tap(quickNetease);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('account-qr-consent-netease')),
        findsOneWidget,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.netease).installed, isFalse);
      expect(startCount, 0);

      // 2. Confirm 1-click consent -> installs, enables, opens QR dialog and renders QrImageView.
      await tester.tap(quickNetease);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('account-qr-consent-confirm')),
      );
      await tester.pumpAndSettle();

      expect(controller.state(AccountPlatform.netease).installed, isTrue);
      expect(controller.state(AccountPlatform.netease).enabled, isTrue);
      expect(startCount, 1);
      expect(
        find.byKey(const ValueKey('qr-login-dialog-netease')),
        findsOneWidget,
      );
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.textContaining('网易云音乐扫码登录'), findsOneWidget);
      expect(find.textContaining('扫一扫'), findsOneWidget);

      // Advance poll timer -> first poll arrives -> transition to scanned.
      await tester.pump(const Duration(milliseconds: 30));
      expect(pollCount, 1);
      pollSteps.last.complete(const QrPoll(QrPhase.scanned));
      await tester.pumpAndSettle();
      expect(find.text('已扫码，请在手机上确认'), findsOneWidget);

      // Next poll -> confirmed -> dialog closes and profile + playlists auto-load.
      await tester.pump(const Duration(milliseconds: 30));
      expect(pollCount, 2);
      pollSteps.last.complete(
        const QrPoll(QrPhase.confirmed, credential: 'demo-cred-netease'),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('qr-login-dialog-netease')),
        findsNothing,
      );
      expect(controller.state(AccountPlatform.netease).authorized, isTrue);

      final neteaseCard = find.byKey(const ValueKey('account-card-netease'));
      await tester.scrollUntilVisible(
        neteaseCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: neteaseCard,
          matching: find.textContaining('合成演示听众'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: neteaseCard, matching: find.text('清晨民谣')),
        findsOneWidget,
      );

      // Paginate playlists.
      await _tapVisible(
        tester,
        find.descendant(of: neteaseCard, matching: find.text('加载更多歌单')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: neteaseCard, matching: find.text('晚风电音')),
        findsOneWidget,
      );

      // Select playlist -> first attempt fails -> inline retry succeeds -> paginate tracks.
      await _tapVisible(
        tester,
        find.descendant(of: neteaseCard, matching: find.text('清晨民谣')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: neteaseCard, matching: find.text('网络波动，读取曲目失败')),
        findsOneWidget,
      );
      await _tapVisible(
        tester,
        find.descendant(of: neteaseCard, matching: find.text('重试')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: neteaseCard, matching: find.text('合成序曲')),
        findsOneWidget,
      );
      await _tapVisible(
        tester,
        find.descendant(of: neteaseCard, matching: find.text('加载更多曲目')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: neteaseCard, matching: find.text('月色微光')),
        findsOneWidget,
      );

      // Strictly NO playback controls for QR platform (canControlPlayback == false),
      // and ZERO Spotify API invocations.
      expect(
        find.descendant(
          of: neteaseCard,
          matching: find.byIcon(Icons.play_arrow_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: neteaseCard, matching: find.text('暂停')),
        findsNothing,
      );
      expect(
        find.descendant(of: neteaseCard, matching: find.text('刷新设备')),
        findsNothing,
      );
      expect(spotifyTouched, isFalse);

      // Logout immediately cleans up profile, playlists, and tracks.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qr-logout-netease')),
      );
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.netease).authorized, isFalse);
      expect(
        find.descendant(
          of: neteaseCard,
          matching: find.textContaining('合成演示听众'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: neteaseCard, matching: find.text('清晨民谣')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('account-qr-login-netease')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Multi-method switching, Image.memory rendering, expired refresh, network failure retry, stale attempt isolation, and cancel on close',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final startedMethods = <String>[];
      final cancelledAttempts = <int>{};
      var shouldFailNextStart = false;
      var expireOnNextPoll = false;
      var useMemoryImage = false;
      Completer<QrPoll>? pendingPoll;

      final qqProvider = _MockQrProvider(
        methods: const {'qq': 'QQ 扫码', 'wechat': '微信扫码'},
        hosts: const ['y.qq.com', 'ssl.ptlogin2.qq.com'],
        onStart: (method, op) async {
          final attemptIndex = startedMethods.length;
          startedMethods.add(method);
          op.onCancel(() => cancelledAttempts.add(attemptIndex));
          if (shouldFailNextStart) {
            shouldFailNextStart = false;
            throw const AccountException(
              AccountErrorCode.network,
              '无法连接 QQ 登录服务',
            );
          }
          if (useMemoryImage) {
            return QrChallenge(
              session: 'img-$method-${startedMethods.length}',
              image: _syntheticPngBytes,
              ttl: const Duration(minutes: 2),
              interval: const Duration(milliseconds: 20),
            );
          }
          return QrChallenge(
            session: 'qr-$method-${startedMethods.length}',
            data: '$_syntheticQrUrl?m=$method&n=${startedMethods.length}',
            ttl: const Duration(minutes: 2),
            interval: const Duration(milliseconds: 20),
          );
        },
        onPoll: (challenge, op) {
          if (expireOnNextPoll) {
            expireOnNextPoll = false;
            return Future.value(const QrPoll(QrPhase.expired));
          }
          final c = Completer<QrPoll>();
          pendingPoll = c;
          return op.wait(c.future);
        },
        onProfile: (credential, op) async =>
            const AccountProfile('qq-demo-1', 'QQ 演示用户'),
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async => null,
        qrProviders: {AccountPlatform.qq: qqProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // 1. Open QQ in-app direct QR dialog via independent entry (already installed & enabled).
      await _openQqDirectQrDialog(tester);
      expect(startedMethods, ['qq']);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-method-qq')), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-method-wechat')), findsOneWidget);

      // 2. Switch to WeChat method (renders Image.memory) -> previous op cancelled, no cross-code bleed.
      useMemoryImage = true;
      await tester.tap(find.byKey(const ValueKey('qr-method-wechat')));
      await tester.pumpAndSettle();
      expect(cancelledAttempts, contains(0));
      expect(startedMethods, ['qq', 'wechat']);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('qr-code-box-qq')),
          matching: find.byWidgetPredicate(
            (widget) => widget is Image && widget.image is MemoryImage,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(QrImageView), findsNothing);

      // 3. Trigger expired poll -> shows expired overlay & refresh button -> refresh gets fresh QrImageView.
      useMemoryImage = false;
      expireOnNextPoll = true;
      await tester.tap(find.byKey(const ValueKey('qr-refresh-button')));
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('二维码已过期'), findsOneWidget);

      // 4. Refresh when network fails -> shows error & retry button -> retry succeeds.
      shouldFailNextStart = true;
      await tester.tap(find.byKey(const ValueKey('qr-refresh-button')));
      await tester.pumpAndSettle();
      expect(find.text('无法连接 QQ 登录服务'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-retry-button')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('无法连接 QQ 登录服务'), findsNothing);

      // 5. Closing dialog via close button immediately cancels active operation.
      final latestIndex = startedMethods.length - 1;
      await tester.tap(find.byKey(const ValueKey('qr-close-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsNothing);
      expect(cancelledAttempts, contains(latestIndex));
      expect(controller.qrLogin(AccountPlatform.qq), isNull);
      if (pendingPoll != null && !pendingPoll!.isCompleted) {
        pendingPoll!.complete(const QrPoll(QrPhase.cancelled));
      }
    },
  );

  testWidgets(
    'Failed background restore exposes unavailable state and recovers via recheckQrLogin',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var failProfile = false;
      String? storedSecret;

      final kugouProvider = _MockQrProvider(
        methods: const {'app': '酷狗 App'},
        hosts: const ['login-user.kugou.com'],
        onStart: (method, op) async => const QrChallenge(
          session: 'kg-1',
          data: _syntheticQrUrl,
          interval: Duration(milliseconds: 20),
        ),
        onPoll: (challenge, op) async =>
            const QrPoll(QrPhase.confirmed, credential: 'kg-cred-1'),
        onProfile: (credential, op) async {
          if (failProfile) {
            throw const AccountException(AccountErrorCode.network, '暂时无法核验登录态');
          }
          return const AccountProfile('kg-u-9', '酷狗演示听众');
        },
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [
              AccountItem('kg-pl-1', '酷狗红心', '5 首'),
            ], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.kugou: kugouProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.kugou);
      await controller.setEnabled(AccountPlatform.kugou, true);
      final loginFuture = controller.startQrLogin(AccountPlatform.kugou);
      await tester.pump(const Duration(milliseconds: 30));
      await loginFuture;
      expect(controller.state(AccountPlatform.kugou).authorized, isTrue);

      // Disable & re-enable while profile verification fails -> triggers background restore failure.
      await controller.setEnabled(AccountPlatform.kugou, false);
      failProfile = true;
      await controller.setEnabled(AccountPlatform.kugou, true);
      await tester.pump();
      addTearDown(controller.dispose);

      expect(
        controller.state(AccountPlatform.kugou).authorization,
        AccountAuthorization.unavailable,
      );

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      final kugouCard = find.byKey(const ValueKey('account-card-kugou'));
      await tester.scrollUntilVisible(
        kugouCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: kugouCard, matching: find.text('会话待恢复')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('account-qr-recheck-kugou')),
        findsOneWidget,
      );

      // Retry restore succeeds and auto-loads profile & playlist.
      failProfile = false;
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qr-recheck-kugou')),
      );
      await tester.pumpAndSettle();

      expect(controller.state(AccountPlatform.kugou).authorized, isTrue);
      expect(
        find.descendant(of: kugouCard, matching: find.textContaining('酷狗演示听众')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: kugouCard, matching: find.text('酷狗红心')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Already-authorized account does not report success or pop true when a new QR attempt is cancelled',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? storedSecret;
      var pollReturnCancelled = false;
      Completer<QrPoll>? pendingPoll;

      final qqProvider = _MockQrProvider(
        methods: const {'qq': 'QQ 扫码', 'wechat': '微信扫码'},
        hosts: const ['y.qq.com'],
        onStart: (method, op) async => const QrChallenge(
          session: 'qq-preauth',
          data: _syntheticQrUrl,
          ttl: Duration(minutes: 2),
          interval: Duration(milliseconds: 20),
        ),
        onPoll: (challenge, op) {
          if (pollReturnCancelled) {
            return Future.value(const QrPoll(QrPhase.cancelled));
          }
          final c = Completer<QrPoll>();
          pendingPoll = c;
          return op.wait(c.future);
        },
        onProfile: (credential, op) async =>
            const AccountProfile('qq-existing', '既有账号'),
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.qq: qqProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      final initialLogin = controller.startQrLogin(
        AccountPlatform.qq,
        method: 'qq',
      );
      await tester.pump(const Duration(milliseconds: 30));
      pendingPoll!.complete(
        const QrPoll(QrPhase.confirmed, credential: 'existing-cred'),
      );
      await initialLogin;
      expect(controller.state(AccountPlatform.qq).authorized, isTrue);
      addTearDown(controller.dispose);

      // Re-open QR dialog while already authorized; poll returns cancelled.
      pollReturnCancelled = true;
      bool? dialogResult;
      late BuildContext hostContext;
      await tester.pumpWidget(
        _wrapHost(
          child: Builder(
            builder: (ctx) {
              hostContext = ctx;
              return const Text('host-ready');
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final dialogFuture = showAccountQrLoginDialog(
        hostContext,
        controller: controller,
        platform: AccountPlatform.qq,
      ).then((value) => dialogResult = value);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pumpAndSettle();

      // Dialog must remain open in cancelled state (NOT auto-pop true).
      expect(dialogResult, isNull);
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsOneWidget);
      expect(find.text('登录已取消'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-retry-button')), findsOneWidget);

      // Switch to pending poll, then trigger external cancelLogin while open.
      pollReturnCancelled = false;
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);

      controller.cancelLogin(AccountPlatform.qq);
      await tester.pumpAndSettle();

      // Still must NOT treat existing authorized state as success or hang in preparing.
      expect(dialogResult, isNull);
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsOneWidget);
      expect(find.text('登录已取消'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-retry-button')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('qr-close-button')));
      await tester.pumpAndSettle();
      await dialogFuture;
      expect(dialogResult, isFalse);
    },
  );

  testWidgets(
    'Barrier, Esc, Back, and Close cancel immediately at exit start; late replies during exit never double-pop; exiting dialog dispose never cancels a newly opened dialog',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var startCount = 0;
      final cancelledAttempts = <int>{};
      Completer<QrPoll>? pendingPoll;
      Completer<void>? secretWriteGate;
      String? storedSecret;

      final qqProvider = _MockQrProvider(
        methods: const {'qq': 'QQ 扫码', 'wechat': '微信扫码'},
        hosts: const ['y.qq.com'],
        onStart: (method, op) async {
          final index = startCount++;
          op.onCancel(() => cancelledAttempts.add(index));
          return QrChallenge(
            session: 'race-$index',
            data: '$_syntheticQrUrl?race=$index',
            ttl: const Duration(minutes: 2),
            interval: const Duration(milliseconds: 20),
          );
        },
        onPoll: (challenge, op) {
          final c = Completer<QrPoll>();
          pendingPoll = c;
          return op.wait(c.future);
        },
        onProfile: (credential, op) async =>
            const AccountProfile('qq-race', '竞态用户'),
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              if (secretWriteGate != null) {
                await secretWriteGate.future;
              }
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.qq: qqProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      addTearDown(controller.dispose);

      // Push a secondary host route so any accidental double Navigator.pop pops it.
      final navKey = GlobalKey<NavigatorState>();
      late BuildContext secondaryContext;
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: musicTheme(Brightness.light),
          navigatorKey: navKey,
          home: const Scaffold(body: Text('root-route')),
        ),
      );
      unawaited(
        navKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (ctx) {
              secondaryContext = ctx;
              return const Scaffold(body: Text('secondary-host-route'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('secondary-host-route'), findsOneWidget);

      // 1. Barrier dismissal cancels immediately at navigation exit start (before dispose).
      bool? barrierResult;
      final barrierFuture = showAccountQrLoginDialog(
        secondaryContext,
        controller: controller,
        platform: AccountPlatform.qq,
      ).then((v) => barrierResult = v);
      await tester.pumpAndSettle();
      expect(startCount, 1);
      expect(controller.qrLogin(AccountPlatform.qq), isNotNull);

      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      // Dialog is still mounted in exit animation, yet request is already cancelled.
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsOneWidget);
      expect(cancelledAttempts, contains(0));
      expect(controller.qrLogin(AccountPlatform.qq), isNull);
      await tester.pumpAndSettle();
      await barrierFuture;
      expect(barrierResult, isFalse);
      expect(find.text('secondary-host-route'), findsOneWidget);

      // 2. Esc dismissal cancels immediately at navigation exit start + ignores late secretWrite reply during exit.
      secretWriteGate = Completer<void>();
      bool? escResult;
      final escFuture = showAccountQrLoginDialog(
        secondaryContext,
        controller: controller,
        platform: AccountPlatform.qq,
      ).then((v) => escResult = v);
      await tester.pumpAndSettle();
      expect(startCount, 2);

      // Reach verifying/saving stage where secretWrite is in flight.
      await tester.pump(const Duration(milliseconds: 30));
      pendingPoll!.complete(
        const QrPoll(QrPhase.confirmed, credential: 'late-cred'),
      );
      await tester.pump();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsOneWidget);
      expect(cancelledAttempts, contains(1));
      expect(controller.qrLogin(AccountPlatform.qq), isNull);

      // Complete secretWrite mid-exit animation while dialog widget is still mounted.
      secretWriteGate.complete();
      secretWriteGate = null;
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      await escFuture;
      expect(escResult, isFalse);
      expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      expect(find.text('secondary-host-route'), findsOneWidget);

      // 3. Back / Navigator.pop cancels immediately at exit start; late poll completion while already authorized never double-pops.
      // First authorize the account cleanly.
      final authFuture = controller.startQrLogin(
        AccountPlatform.qq,
        method: 'qq',
      );
      await tester.pump(const Duration(milliseconds: 30));
      pendingPoll!.complete(
        const QrPoll(QrPhase.confirmed, credential: 'valid-cred'),
      );
      await authFuture;
      expect(controller.state(AccountPlatform.qq).authorized, isTrue);

      bool? backResult;
      final backFuture = showAccountQrLoginDialog(
        secondaryContext,
        controller: controller,
        platform: AccountPlatform.qq,
      ).then((v) => backResult = v);
      await tester.pumpAndSettle();
      final backAttempt = startCount - 1;

      // Pop dialog via Navigator (simulating system back).
      navKey.currentState!.pop();
      await tester.pump();
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsOneWidget);
      expect(cancelledAttempts, contains(backAttempt));
      await tester.pumpAndSettle();
      await backFuture;
      expect(backResult, isFalse);
      expect(find.text('secondary-host-route'), findsOneWidget);

      // 4. Opening a new QR dialog while the old dialog is still animating out:
      //    old dialog's subsequent dispose() MUST NOT cancel the new dialog's request.
      bool? firstResult;
      final firstFuture = showAccountQrLoginDialog(
        secondaryContext,
        controller: controller,
        platform: AccountPlatform.qq,
      ).then((v) => firstResult = v);
      await tester.pumpAndSettle();
      final firstAttempt = startCount - 1;

      await tester.tap(find.byKey(const ValueKey('qr-close-button')));
      await tester.pump();
      // Old dialog is still mounted in its exit transition, yet its own attempt is already cancelled.
      expect(cancelledAttempts, contains(firstAttempt));
      expect(controller.qrLogin(AccountPlatform.qq), isNull);

      // Immediately open a second QR dialog before the old dialog disposes.
      bool? secondResult;
      final secondFuture = showAccountQrLoginDialog(
        secondaryContext,
        controller: controller,
        platform: AccountPlatform.qq,
      ).then((v) => secondResult = v);
      await tester.pump(const Duration(milliseconds: 20));
      final secondAttempt = startCount - 1;
      expect(secondAttempt, greaterThan(firstAttempt));

      // Let old dialog finish its exit animation and call dispose().
      await tester.pumpAndSettle();
      await firstFuture;
      expect(firstResult, isFalse);

      // New dialog's request must still be alive and untouched!
      expect(cancelledAttempts, isNot(contains(secondAttempt)));
      expect(controller.qrLogin(AccountPlatform.qq), isNotNull);
      expect(controller.qrLogin(AccountPlatform.qq)!.phase, QrPhase.waiting);
      expect(find.byType(QrImageView), findsOneWidget);

      // Cleanly close second dialog.
      await tester.tap(find.byKey(const ValueKey('qr-close-button')));
      await tester.pumpAndSettle();
      await secondFuture;
      expect(secondResult, isFalse);
      expect(cancelledAttempts, contains(secondAttempt));
      expect(find.text('secondary-host-route'), findsOneWidget);
    },
  );

  testWidgets(
    'QR waiting dialog and PluginHub accounts home render cleanly across sizes and themes, and write offscreen review PNGs when explicitly enabled',
    (tester) async {
      final captureDir = reviewDir == null ? null : Directory(reviewDir);
      if (captureDir != null) {
        await tester.runAsync(() => captureDir.create(recursive: true));
      }

      final originalShadows = debugDisableShadows;
      if (captureDir != null) {
        debugDisableShadows = false;
      }
      addTearDown(() => debugDisableShadows = originalShadows);

      final configs = [
        (
          const Size(640, 460),
          Brightness.light,
          false,
          'qr_waiting_640x460_light.png',
        ),
        (
          const Size(640, 460),
          Brightness.dark,
          true,
          'qr_waiting_640x460_dark.png',
        ),
        (
          const Size(1100, 740),
          Brightness.light,
          false,
          'qr_waiting_1100x740_light.png',
        ),
        (
          const Size(1100, 740),
          Brightness.dark,
          true,
          'qr_waiting_1100x740_dark.png',
        ),
      ];

      for (final (size, brightness, reduced, filename) in configs) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        final provider = _MockQrProvider(
          methods: const {'qq': 'QQ 扫码', 'wechat': '微信扫码'},
          hosts: const ['y.qq.com'],
          onStart: (method, op) async => const QrChallenge(
            session: 'review-demo',
            data: _syntheticQrUrl,
            ttl: Duration(minutes: 2),
            interval: Duration(seconds: 60),
          ),
          onPoll: (challenge, op) => op.wait(Completer<QrPoll>().future),
          onProfile: (credential, op) async =>
              const AccountProfile('demo', '合成用户'),
          onPage: (credential, playlistId, offset, limit, op) async =>
              accounts.AccountPage(const [], null),
        );

        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async => null,
          qrProviders: {AccountPlatform.qq: provider},
        );
        await controller.load();
        await controller.install(AccountPlatform.qq);
        await controller.setEnabled(AccountPlatform.qq, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await _openQqDirectQrDialog(tester);

        expect(find.byType(QrImageView), findsOneWidget);
        final qrBox = find.byKey(const ValueKey('qr-code-box-qq'));
        expect(qrBox, findsOneWidget);
        final rect = tester.getRect(qrBox);
        expect((rect.width - rect.height).abs(), lessThan(0.5));
        expect(tester.takeException(), isNull);

        if (captureDir != null) {
          // Capture full offscreen dialog image (synthetic QR URL only) for
          // offline QR readability and typography verification.
          await tester.runAsync(() async {
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2.0);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final file = File(p.join(captureDir.path, filename));
            await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);
          });
        }

        // Cleanly cancel & close before next configuration.
        await tester.tap(find.byKey(const ValueKey('qr-close-button')));
        await tester.pumpAndSettle();
        controller.dispose();
      }

      // Render real Chinese PluginHub -> 平台账号 home view (1100x740 light) with
      // synthetic QR providers to verify hierarchy, legibility, and button clarity.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('xl-qr-hub-review-');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final deck = _ReviewDeck();
      late LyricsController lyrics;
      await tester.runAsync(() async {
        lyrics = LyricsController(
          deck,
          root: tempDir,
          providers: const [
            _OfflineLyricProvider(LyricSource.netease, {'music.163.com'}),
            _OfflineLyricProvider(LyricSource.qq, {'c.y.qq.com'}),
            _OfflineLyricProvider(LyricSource.kugou, {'lyrics.kugou.com'}),
          ],
          debounce: Duration.zero,
        );
        await lyrics.initialized;
      });
      addTearDown(lyrics.dispose);
      addTearDown(deck.dispose);

      _MockQrProvider demoProvider(
        Map<String, String> methods,
        List<String> hosts,
      ) => _MockQrProvider(
        methods: methods,
        hosts: hosts,
        onStart: (method, op) async => const QrChallenge(
          session: 'hub-demo',
          data: _syntheticQrUrl,
          ttl: Duration(minutes: 2),
          interval: Duration(milliseconds: 20),
        ),
        onPoll: (challenge, op) async =>
            const QrPoll(QrPhase.confirmed, credential: 'hub-test'),
        onProfile: (credential, op) async =>
            const AccountProfile('demo', '合成用户'),
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [], null),
      );

      final hubAccounts = AccountController.withDependencies(
        nativeCall: (method, args) async => null,
        qrProviders: {
          AccountPlatform.netease: demoProvider(
            const {'app': '网易云音乐 App'},
            const ['music.163.com'],
          ),
          AccountPlatform.qq: demoProvider(
            const {'qq': 'QQ 扫码', 'wechat': '微信扫码'},
            const ['y.qq.com'],
          ),
          AccountPlatform.kugou: demoProvider(
            const {'app': '酷狗 App'},
            const ['login-user.kugou.com'],
          ),
          AccountPlatform.soda: demoProvider(
            const {'app': '汽水音乐'},
            const ['music.example.invalid'],
          ),
        },
      );
      await hubAccounts.load();
      await hubAccounts.install(AccountPlatform.qq);
      await hubAccounts.setEnabled(AccountPlatform.qq, true);
      addTearDown(hubAccounts.dispose);
      final login = hubAccounts.startQrLogin(AccountPlatform.qq);
      await tester.pump(const Duration(milliseconds: 50));
      await login;
      expect(hubAccounts.state(AccountPlatform.qq).authorized, isTrue);

      final hubKey = GlobalKey();
      await tester.pumpWidget(
        _wrapHost(
          brightness: Brightness.light,
          boundaryKey: hubKey,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
            child: PluginHub(
              store: SourceStore(tempDir),
              deck: deck,
              lyrics: lyrics,
              accounts: hubAccounts,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('平台账号'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('account-directory')), findsOneWidget);
      expect(find.text('音乐平台账号'), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('合成用户'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-quick-qr-soda')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('account-quick-qr-netease')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('account-quick-qr-qq')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-quick-qr-kugou')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      const hubFilename = 'plugin_hub_accounts_1100x740_light.png';
      if (captureDir != null) {
        await tester.runAsync(() async {
          final boundary =
              hubKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2.0);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File(p.join(captureDir.path, hubFilename));
          await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);
        });

        for (final filename in [
          for (final (_, _, _, name) in configs) name,
          hubFilename,
        ]) {
          final file = File(p.join(captureDir.path, filename));
          expect(file.existsSync(), isTrue);
          expect(file.lengthSync(), greaterThan(2048));
        }
      }

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-quick-qr-qq')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-card-qq')), findsOneWidget);
      expect(find.byKey(const ValueKey('account-card-netease')), findsNothing);
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-directory-back')),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-quick-qr-netease')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('account-qr-consent-netease')),
        findsOneWidget,
      );
      expect(hubAccounts.state(AccountPlatform.netease).installed, isFalse);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(hubAccounts.state(AccountPlatform.netease).installed, isFalse);

      tester.view.physicalSize = const Size(640, 460);
      await tester.pumpWidget(
        _wrapHost(
          brightness: Brightness.dark,
          disableAnimations: true,
          textScale: 1.1,
          boundaryKey: hubKey,
          child: AppLanguageScope(
            language: AppLanguage.english,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: PluginHub(
                store: SourceStore(tempDir),
                deck: deck,
                lyrics: lyrics,
                accounts: hubAccounts,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tapVisible(tester, find.text('Accounts'));
      await tester.pumpAndSettle();
      expect(find.text('QQ Music'), findsOneWidget);
      expect(find.text('Soda Music'), findsOneWidget);
      expect(find.text('NetEase Cloud Music'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (captureDir != null) {
        await tester.runAsync(() async {
          final boundary =
              hubKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await File(
            p.join(captureDir.path, 'plugin_hub_accounts_640x460_dark.png'),
          ).writeAsBytes(data!.buffer.asUint8List(), flush: true);
        });
      }
    },
  );

  testWidgets(
    'NetEase full manual same-QR check flow: waiting -> immediate checked feedback -> transient retry -> scanned -> verifying/saving -> auto-close -> top quick entry & success banner playlist state',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var now = DateTime(2026, 12, 18, 9, 10, 0);
      var startCount = 0;
      final polledSessions = <Object>[];
      final pollCompleters = <Completer<QrPoll>>[];
      Completer<AccountProfile>? profileCompleter;
      Completer<void>? secretWriteCompleter;
      Completer<accounts.AccountPage>? playlistsCompleter;
      String? storedSecret;

      final neteaseProvider = _MockQrProvider(
        methods: const {'netease': '网易云音乐 App 扫码'},
        hosts: const ['music.163.com'],
        onStart: (method, op) async {
          startCount++;
          return QrChallenge(
            session: 'netease-same-$startCount',
            data: '$_syntheticQrUrl?p=netease&n=$startCount',
            ttl: const Duration(minutes: 3),
            interval: const Duration(seconds: 60),
          );
        },
        onPoll: (challenge, op) {
          polledSessions.add(challenge.session);
          final completer = Completer<QrPoll>();
          pollCompleters.add(completer);
          return op.wait(completer.future);
        },
        onProfile: (credential, op) {
          profileCompleter = Completer<AccountProfile>();
          return op.wait(profileCompleter!.future);
        },
        onPage: (credential, playlistId, offset, limit, op) {
          if (playlistId == null) {
            playlistsCompleter = Completer<accounts.AccountPage>();
            return op.wait(playlistsCompleter!.future);
          }
          return Future.value(accounts.AccountPage(const [], null));
        },
      );

      final controller = AccountController.withDependencies(
        clock: () => now,
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              secretWriteCompleter = Completer<void>();
              await secretWriteCompleter!.future;
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.netease: neteaseProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('account-quick-qr-netease')));
      await tester.pumpAndSettle();
      expect(startCount, 1);
      expect(polledSessions, isEmpty);
      expect(find.text('请使用网易云音乐 App 扫一扫'), findsOneWidget);
      expect(find.text('等待扫码'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-check-button')), findsOneWidget);
      expect(find.text('我已确认，检查结果'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-refresh-button')), findsOneWidget);

      // 1. Tap primary check button -> checks SAME QR without refreshing.
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      expect(polledSessions, ['netease-same-1']);
      expect(find.text('正在首次检查扫码状态…'), findsOneWidget);
      expect(find.text('正在检查结果…'), findsOneWidget);

      // Returns waiting -> explicit "just checked" feedback so user never faces silent waiting.
      pollCompleters.last.complete(const QrPoll(QrPhase.waiting));
      await tester.pumpAndSettle();
      expect(find.text('刚已检查原码（已查 1 次）· 暂未收到扫码'), findsOneWidget);
      expect(find.textContaining('请用网易云音乐 App 扫码确认后再点检查'), findsOneWidget);

      // 2. Transient network failure -> retrying pill, NOT security prompt, same QR.
      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      pollCompleters.last.completeError(
        const AccountException(AccountErrorCode.network, '网络临时波动'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('网络临时波动'), findsWidgets);
      expect(find.text('需要额外安全验证（未登录）'), findsNothing);

      // 3. F5 shortcut checks same QR -> scanned.
      now = now.add(const Duration(seconds: 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      expect(find.text('正在重试检查…'), findsOneWidget);
      pollCompleters.last.complete(const QrPoll(QrPhase.scanned));
      await tester.pumpAndSettle();
      expect(find.text('已扫码，请在手机上确认'), findsOneWidget);
      expect(find.textContaining('请在网易云音乐 App 上点击确认'), findsOneWidget);
      expect(find.text('已扫码 · 等待手机确认'), findsOneWidget);

      // 4. Manual check -> confirmed -> verifying profile -> saving keychain -> auto-close.
      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      expect(polledSessions.every((s) => s == 'netease-same-1'), isTrue);
      pollCompleters.last.complete(
        const QrPoll(QrPhase.confirmed, credential: 'netease-cred-same'),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('正在核验登录…'), findsOneWidget);

      profileCompleter!.complete(const AccountProfile('ne-u-101', '合成云村听众'));
      await tester.pump();
      await tester.pump();
      expect(find.text('正在保存登录凭据…'), findsOneWidget);
      expect(
        find.text(
          Platform.isWindows
              ? '正在保存登录凭据到 Windows 本机加密存储'
              : '正在保存登录凭据到 macOS 钥匙串',
        ),
        findsOneWidget,
      );

      secretWriteCompleter!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Dialog closed -> top quick entry & success banner show loading -> loaded playlist state without scrolling.
      expect(
        find.byKey(const ValueKey('qr-login-dialog-netease')),
        findsNothing,
      );
      final quickNetease = find.byKey(
        const ValueKey('account-quick-qr-netease'),
      );
      final banner = find.byKey(
        const ValueKey('account-qr-success-banner-netease'),
      );
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: quickNetease,
          matching: find.textContaining('合成云村听众 · 读取歌单…'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.text('正在读取个人歌单…')),
        findsOneWidget,
      );

      playlistsCompleter!.complete(
        accounts.AccountPage(const [
          AccountItem('ne-pl-1', '晨间民谣', '18 首'),
          AccountItem('ne-pl-2', '雨夜钢琴', '11 首'),
        ], null),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: quickNetease,
          matching: find.textContaining('合成云村听众 · 2 个歌单'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: banner,
          matching: find.textContaining('已读取 2 个个人歌单'),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('account-notice-jump-netease')),
      );
      await tester.pumpAndSettle();
      expect(find.text('晨间民谣'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'QQ Music clearly distinguishes Mobile QQ and WeChat apps (explicitly excluding QQ Music app scan), supports same-QR checks, preserves login banner on initial playlist failure and recovers from top quick entry',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var now = DateTime(2026, 12, 18, 9, 30, 0);
      var startCount = 0;
      var failFirstPlaylistLoad = true;
      final polledSessions = <Object>[];
      final pollCompleters = <Completer<QrPoll>>[];
      String? storedSecret;

      final qqProvider = _MockQrProvider(
        methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
        hosts: const ['y.qq.com'],
        onStart: (method, op) async {
          startCount++;
          return QrChallenge(
            session: 'qq-same-$method-$startCount',
            data: '$_syntheticQrUrl?m=$method&n=$startCount',
            ttl: const Duration(minutes: 2),
            interval: const Duration(seconds: 60),
          );
        },
        onPoll: (challenge, op) {
          polledSessions.add(challenge.session);
          final completer = Completer<QrPoll>();
          pollCompleters.add(completer);
          return op.wait(completer.future);
        },
        onProfile: (credential, op) async =>
            const AccountProfile('qq-u-88', '合成 QQ 听众'),
        onPage: (credential, playlistId, offset, limit, op) async {
          if (failFirstPlaylistLoad) {
            failFirstPlaylistLoad = false;
            throw const AccountException(AccountErrorCode.network, '歌单服务暂时不可用');
          }
          return accounts.AccountPage(const [
            AccountItem('qq-pl-1', '夜间爵士', '15 首'),
          ], null);
        },
      );

      final controller = AccountController.withDependencies(
        clock: () => now,
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.qq: qqProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // 1. Open QQ Music in-app QR dialog -> defaults to Mobile QQ with explicit app guidance & exclusion of QQ Music app scan.
      await _openQqDirectQrDialog(tester);
      expect(startCount, 1);
      final qqDialog = find.byKey(const ValueKey('qr-login-dialog-qq'));
      expect(
        find.descendant(of: qqDialog, matching: find.text('手机 QQ 扫码')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: qqDialog, matching: find.text('微信扫码')),
        findsOneWidget,
      );
      expect(find.text('请使用手机 QQ 扫一扫'), findsOneWidget);
      expect(find.textContaining('不支持 QQ 音乐 App 直接扫'), findsWidgets);

      // Manual check on Mobile QQ same QR returning waiting gives explicit Mobile QQ guidance (no silent waiting).
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      expect(polledSessions, ['qq-same-qq-1']);
      pollCompleters.last.complete(const QrPoll(QrPhase.waiting));
      await tester.pumpAndSettle();
      expect(find.text('刚已检查原码（已查 1 次）· 暂未收到扫码'), findsOneWidget);
      expect(find.textContaining('暂未收到手机 QQ 扫码记录'), findsOneWidget);

      // Second check on Mobile QQ -> scanned shows Mobile QQ confirmation copy.
      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      pollCompleters.last.complete(const QrPoll(QrPhase.scanned));
      await tester.pumpAndSettle();
      expect(find.text('已扫码，请在手机 QQ 上确认'), findsOneWidget);

      // 2. Switch to WeChat QR -> explicitly instructs WeChat App and excludes QQ Music app scan.
      await tester.tap(find.byKey(const ValueKey('qr-method-wechat')));
      await tester.pumpAndSettle();
      expect(startCount, 2);
      expect(find.text('请使用微信 App 扫一扫'), findsOneWidget);
      expect(find.textContaining('仅限微信扫此码'), findsOneWidget);
      expect(find.textContaining('不支持 QQ 音乐 App 直接扫'), findsWidgets);

      // Manual check on WeChat same QR -> waiting feedback -> scanned -> confirmed.
      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 2);
      expect(polledSessions.last, 'qq-same-wechat-2');
      pollCompleters.last.complete(const QrPoll(QrPhase.waiting));
      await tester.pumpAndSettle();
      expect(find.textContaining('暂未收到微信扫码记录'), findsOneWidget);

      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 2);
      pollCompleters.last.complete(const QrPoll(QrPhase.scanned));
      await tester.pumpAndSettle();
      expect(find.text('已扫码，请在微信上确认'), findsOneWidget);

      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 2);
      pollCompleters.last.complete(
        const QrPoll(QrPhase.confirmed, credential: 'qq-wechat-cred-88'),
      );
      await tester.pumpAndSettle();

      // Dialog closed; initial playlist fetch failed -> login banner stays visible & exposes retry state.
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsNothing);
      final quickQq = find.byKey(const ValueKey('account-quick-qr-qq'));
      await tester.scrollUntilVisible(
        quickQq,
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final banner = find.byKey(const ValueKey('account-qr-success-banner-qq'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: quickQq,
          matching: find.textContaining('合成 QQ 听众 · 歌单重试'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.textContaining('个人歌单读取失败')),
        findsOneWidget,
      );

      // Tap retry action in top banner -> retries playlists and updates top quick entry & banner.
      await tester.tap(find.byKey(const ValueKey('account-notice-jump-qq')));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: quickQq,
          matching: find.textContaining('合成 QQ 听众 · 1 个歌单'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: banner,
          matching: find.textContaining('已读取 1 个个人歌单'),
        ),
        findsOneWidget,
      );
      expect(find.text('夜间爵士'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NetEase and QQ verification/network failures with "验证" never misreport security verification, sensitive raw errors are sanitized, timeouts and occluded-route completion behave safely',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var mode = 'verify_network_fail';
      Completer<void>? secretWriteGate;
      String? storedSecret;

      final neteaseProvider = _MockQrProvider(
        methods: const {'netease': '网易云音乐 App 扫码'},
        hosts: const ['music.163.com'],
        onStart: (method, op) async => QrChallenge(
          session: 'ne-err-$mode',
          data: '$_syntheticQrUrl?mode=$mode',
          ttl: mode == 'ttl_expire'
              ? const Duration(milliseconds: 50)
              : const Duration(minutes: 2),
          interval: const Duration(milliseconds: 20),
        ),
        onPoll: (challenge, op) async {
          switch (mode) {
            case 'verify_network_fail':
            case 'verify_auth_fail':
            case 'occluded_success':
              return const QrPoll(
                QrPhase.confirmed,
                credential: 'ne-cred-demo',
              );
            case 'sensitive_fail':
              return const QrPoll(
                QrPhase.failed,
                message: 'HttpException: 502 cookie=MUSIC_U=TOPSECRET_NETEASE_999; token=SECRET_TOK https://music.163.com/login?ticket=8888',
              );
            case 'ttl_expire':
              return op.wait(Completer<QrPoll>().future);
            default:
              return const QrPoll(QrPhase.waiting);
          }
        },
        onProfile: (credential, op) async {
          if (mode == 'verify_network_fail') {
            throw const AccountException(
              AccountErrorCode.network,
              '无法连接音乐平台，请重试',
            );
          }
          if (mode == 'verify_auth_fail') {
            throw const AccountException(
              AccountErrorCode.unauthorized,
              '账号资料核验失败，请重新扫码',
            );
          }
          return const AccountProfile('ne-late-1', '路由迟到听众');
        },
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [
              AccountItem('ne-late-pl-1', '迟到恢复歌单', '6 首'),
            ], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              if (secretWriteGate != null) {
                await secretWriteGate.future;
              }
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.netease: neteaseProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);
      addTearDown(controller.dispose);

      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: musicTheme(Brightness.light),
          navigatorKey: navKey,
          home: Scaffold(body: AccountPage(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Network error during account verification ("无法验证音乐平台账号。无法连接音乐平台，请重试") MUST NOT misreport security verification.
      await tester.tap(find.byKey(const ValueKey('account-quick-qr-netease')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(find.text('网络异常，未完成登录'), findsOneWidget);
      expect(find.textContaining('无法验证音乐平台账号'), findsOneWidget);
      expect(controller.state(AccountPlatform.netease).authorized, isFalse);

      // 2. Non-network verification failure containing "验证" MUST NOT misreport security verification.
      mode = 'verify_auth_fail';
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(find.text('扫码登录未完成'), findsOneWidget);
      expect(find.text('核验未通过 · 未登录'), findsOneWidget);

      // 3. Raw exception & sensitive tokens/cookies MUST be sanitized.
      mode = 'sensitive_fail';
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      expect(find.textContaining('TOPSECRET_NETEASE_999'), findsNothing);
      expect(find.textContaining('SECRET_TOK'), findsNothing);
      expect(find.textContaining('ticket=8888'), findsNothing);
      expect(find.textContaining('HttpException'), findsNothing);
      expect(find.text('登录状态核验异常，请重试'), findsOneWidget);

      // 4. TTL expiration shows expired state cleanly without claiming login.
      mode = 'ttl_expire';
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();

      expect(find.text('二维码已过期'), findsOneWidget);
      expect(find.textContaining('已超时失效'), findsOneWidget);
      expect(controller.state(AccountPlatform.netease).authorized, isFalse);

      // 5. Route-occluded completion does not pop overlay and auto-closes once uncovered.
      mode = 'occluded_success';
      secretWriteGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('qr-refresh-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pump();

      unawaited(
        showDialog<void>(
          context: navKey.currentContext!,
          builder: (ctx) => AlertDialog(
            key: const ValueKey('ne-temp-overlay'),
            title: const Text('临时弹窗'),
            actions: [
              TextButton(
                key: const ValueKey('ne-close-overlay'),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ne-temp-overlay')), findsOneWidget);

      secretWriteGate.complete();
      secretWriteGate = null;
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('ne-temp-overlay')), findsOneWidget);
      expect(controller.state(AccountPlatform.netease).authorized, isTrue);

      await tester.tap(find.byKey(const ValueKey('ne-close-overlay')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('ne-temp-overlay')), findsNothing);
      expect(
        find.byKey(const ValueKey('qr-login-dialog-netease')),
        findsNothing,
      );
      final banner = find.byKey(
        const ValueKey('account-qr-success-banner-netease'),
      );
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: banner,
          matching: find.textContaining('已登录「网易云音乐」· 路由迟到听众'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: banner,
          matching: find.textContaining('已读取 1 个个人歌单'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NetEase, Mobile QQ, and WeChat QR UX states & top success banner render cleanly across 640x460 and 1100x740 in Day/Night and reduced motion, writing offscreen review PNGs when enabled',
    (tester) async {
      final captureDir = reviewDir == null ? null : Directory(reviewDir);
      if (captureDir != null) {
        await tester.runAsync(() => captureDir.create(recursive: true));
      }

      final originalShadows = debugDisableShadows;
      if (captureDir != null) {
        debugDisableShadows = false;
      }
      addTearDown(() => debugDisableShadows = originalShadows);

      Future<void> capture(GlobalKey key, String filename) async {
        if (captureDir == null) return;
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2.0);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File(p.join(captureDir.path, filename));
          await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);
        });
      }

      final capturedFiles = <String>[];

      final scenarios = [
        (
          'netease_waiting',
          AccountPlatform.netease,
          'netease',
          const Size(640, 460),
          Brightness.light,
          false,
          'netease_waiting_640x460_light.png',
        ),
        (
          'netease_checked',
          AccountPlatform.netease,
          'netease',
          const Size(640, 460),
          Brightness.dark,
          true,
          'netease_checked_640x460_dark_reduced.png',
        ),
        (
          'qq_mobile_waiting',
          AccountPlatform.qq,
          'qq',
          const Size(1100, 740),
          Brightness.light,
          false,
          'qq_mobile_waiting_1100x740_light.png',
        ),
        (
          'qq_wechat_scanned',
          AccountPlatform.qq,
          'wechat',
          const Size(1100, 740),
          Brightness.dark,
          true,
          'qq_wechat_scanned_1100x740_dark_reduced.png',
        ),
        (
          'qq_retrying',
          AccountPlatform.qq,
          'qq',
          const Size(640, 460),
          Brightness.light,
          false,
          'qq_retrying_640x460_light.png',
        ),
        (
          'netease_saving',
          AccountPlatform.netease,
          'netease',
          const Size(640, 460),
          Brightness.light,
          false,
          'netease_saving_640x460_light.png',
        ),
        (
          'netease_verify_fail',
          AccountPlatform.netease,
          'netease',
          const Size(1100, 740),
          Brightness.light,
          false,
          'netease_verify_fail_1100x740_light.png',
        ),
      ];

      for (final (
            scenario,
            platform,
            methodId,
            size,
            brightness,
            reduced,
            filename,
          )
          in scenarios) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var pollStep = 0;
        final secretWriteGate = Completer<void>();
        final boundaryKey = GlobalKey();
        final provider = _MockQrProvider(
          methods: platform == AccountPlatform.qq
              ? const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'}
              : const {'netease': '网易云音乐 App 扫码'},
          hosts: platform == AccountPlatform.qq
              ? const ['y.qq.com']
              : const ['music.163.com'],
          onStart: (m, op) async => QrChallenge(
            session: 'rev-$scenario-$m',
            data: '$_syntheticQrUrl?s=$scenario&m=$m',
            ttl: const Duration(minutes: 2),
            interval:
                scenario == 'netease_checked' ||
                    scenario == 'netease_waiting' ||
                    scenario == 'qq_mobile_waiting'
                ? const Duration(seconds: 60)
                : const Duration(milliseconds: 250),
          ),
          onPoll: (c, op) async {
            pollStep++;
            switch (scenario) {
              case 'netease_waiting':
              case 'qq_mobile_waiting':
                return op.wait(Completer<QrPoll>().future);
              case 'netease_checked':
                if (pollStep == 1) return const QrPoll(QrPhase.waiting);
                return op.wait(Completer<QrPoll>().future);
              case 'qq_retrying':
                if (pollStep == 1) {
                  throw const AccountException(
                    AccountErrorCode.network,
                    '网络临时波动',
                  );
                }
                return op.wait(Completer<QrPoll>().future);
              case 'qq_wechat_scanned':
                if (pollStep == 1) return const QrPoll(QrPhase.scanned);
                return op.wait(Completer<QrPoll>().future);
              case 'netease_saving':
              case 'netease_verify_fail':
                return const QrPoll(
                  QrPhase.confirmed,
                  credential: 'rev-demo-cred',
                );
              default:
                return op.wait(Completer<QrPoll>().future);
            }
          },
          onProfile: (cred, op) async {
            if (scenario == 'netease_verify_fail') {
              throw const AccountException(
                AccountErrorCode.unauthorized,
                '账号信息核验失败，请重新扫码',
              );
            }
            return const AccountProfile('rev-u-1', '合成演示听众');
          },
          onPage: (cred, id, o, l, op) async =>
              accounts.AccountPage(const [], null),
        );

        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            if (method == 'secretWrite' && scenario == 'netease_saving') {
              await secretWriteGate.future;
            }
            return null;
          },
          qrProviders: {platform: provider},
        );
        await controller.load();
        await controller.install(platform);
        await controller.setEnabled(platform, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        if (platform == AccountPlatform.qq) {
          await _openQqDirectQrDialog(tester, settle: false);
        } else {
          await tester.tap(
            find.byKey(ValueKey('account-quick-qr-${platform.name}')),
          );
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        if (platform == AccountPlatform.qq && methodId == 'wechat') {
          await tester.tap(find.byKey(const ValueKey('qr-method-wechat')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 220));
        }

        if (scenario == 'netease_checked') {
          await tester.tap(find.byKey(const ValueKey('qr-check-button')));
          await tester.pumpAndSettle();
          expect(find.text('刚已检查原码（已查 1 次）· 暂未收到扫码'), findsOneWidget);
        } else if (scenario != 'netease_waiting' &&
            scenario != 'qq_mobile_waiting') {
          await tester.pump(const Duration(milliseconds: 280));
          await tester.pump(const Duration(milliseconds: 220));
        } else {
          await tester.pumpAndSettle();
        }

        expect(
          find.byKey(ValueKey('qr-login-dialog-${platform.name}')),
          findsOneWidget,
        );
        if (scenario == 'qq_mobile_waiting') {
          expect(find.text('请使用手机 QQ 扫一扫'), findsOneWidget);
          expect(find.textContaining('不支持 QQ 音乐 App 直接扫'), findsWidgets);
        } else if (scenario == 'qq_wechat_scanned') {
          expect(find.text('已扫码，请在微信上确认'), findsOneWidget);
        } else if (scenario == 'netease_verify_fail') {
          expect(find.text('需要额外安全验证（未登录）'), findsNothing);
          expect(find.text('扫码登录未完成'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);

        await capture(boundaryKey, filename);
        if (captureDir != null) capturedFiles.add(filename);

        await tester.tap(find.byKey(const ValueKey('qr-close-button')));
        if (!secretWriteGate.isCompleted) secretWriteGate.complete();
        await tester.pumpAndSettle();
        controller.dispose();
      }

      // Top quick entry + top success banner for NetEase/QQ across 640x460 light & 1100x740 dark reduced.
      for (final (size, brightness, reduced, filename) in [
        (
          const Size(640, 460),
          Brightness.light,
          false,
          'top_success_netease_640x460_light.png',
        ),
        (
          const Size(1100, 740),
          Brightness.dark,
          true,
          'top_success_qq_1100x740_dark_reduced.png',
        ),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final targetPlatform = brightness == Brightness.light
            ? AccountPlatform.netease
            : AccountPlatform.qq;
        String? storedSecret;
        final boundaryKey = GlobalKey();
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            switch (method) {
              case 'secretWrite':
                storedSecret = args['value'] as String;
                return null;
              case 'secretRead':
                return storedSecret;
              case 'secretDelete':
                storedSecret = null;
                return null;
              default:
                return null;
            }
          },
          qrProviders: {
            AccountPlatform.netease: _MockQrProvider(
              methods: const {'netease': '网易云音乐 App 扫码'},
              hosts: const ['music.163.com'],
              onStart: (m, op) async => const QrChallenge(
                session: 'ne-top',
                data: _syntheticQrUrl,
                ttl: Duration(minutes: 2),
                interval: Duration(milliseconds: 20),
              ),
              onPoll: (c, op) async =>
                  const QrPoll(QrPhase.confirmed, credential: 'ne-top-cred'),
              onProfile: (c, op) async =>
                  const AccountProfile('ne-1', '合成云村听众'),
              onPage: (c, id, o, l, op) async => accounts.AccountPage(const [
                AccountItem('ne-p1', '晨间民谣', '18 首'),
                AccountItem('ne-p2', '雨夜钢琴', '11 首'),
              ], null),
            ),
            AccountPlatform.qq: _MockQrProvider(
              methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
              hosts: const ['y.qq.com'],
              onStart: (m, op) async => const QrChallenge(
                session: 'qq-top',
                data: _syntheticQrUrl,
                ttl: Duration(minutes: 2),
                interval: Duration(milliseconds: 20),
              ),
              onPoll: (c, op) async =>
                  const QrPoll(QrPhase.confirmed, credential: 'qq-top-cred'),
              onProfile: (c, op) async =>
                  const AccountProfile('qq-1', '合成 QQ 听众'),
              onPage: (c, id, o, l, op) async => accounts.AccountPage(const [
                AccountItem('qq-p1', '深夜爵士', '14 首'),
                AccountItem('qq-p2', '海边轻音乐', '9 首'),
              ], null),
            ),
            AccountPlatform.kugou: _MockQrProvider(
              methods: const {'kugou': '酷狗音乐扫码'},
              hosts: const ['login-user.kugou.com'],
              onStart: (m, op) async =>
                  const QrChallenge(session: 'kg-top', data: _syntheticQrUrl),
              onPoll: (c, op) => op.wait(Completer<QrPoll>().future),
              onProfile: (c, op) async => const AccountProfile('kg-1', '酷狗听众'),
              onPage: (c, id, o, l, op) async =>
                  accounts.AccountPage(const [], null),
            ),
          },
        );
        await controller.load();
        await controller.install(targetPlatform);
        await controller.setEnabled(targetPlatform, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        if (targetPlatform == AccountPlatform.qq) {
          await _openQqDirectQrDialog(tester, settle: false);
        } else {
          await tester.tap(
            find.byKey(ValueKey('account-quick-qr-${targetPlatform.name}')),
          );
        }
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pumpAndSettle();
        if (targetPlatform == AccountPlatform.qq) {
          await tester.scrollUntilVisible(
            find.byKey(
              ValueKey('account-qr-success-banner-${targetPlatform.name}'),
            ),
            -300,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
        }

        expect(
          find.byKey(
            ValueKey('account-qr-success-banner-${targetPlatform.name}'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('2 个歌单'), findsWidgets);
        expect(tester.takeException(), isNull);

        await capture(boundaryKey, filename);
        if (captureDir != null) capturedFiles.add(filename);

        controller.dispose();
      }

      if (captureDir != null) {
        for (final filename in capturedFiles) {
          final file = File(p.join(captureDir.path, filename));
          expect(file.existsSync(), isTrue);
          expect(file.lengthSync(), greaterThan(2048));
        }
      }
    },
  );

  testWidgets(
    'NetEase 8821 interactive security verification: hides QR/check/refresh, disables duplicate launches while verificationOpen & checking, allows retry if closed, requires platform confirmation after captcha, and completes login',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var pollRequests = 0;
      var verifyLaunchCount = 0;
      Completer<Object?>? nativeVerifyCompleter;
      Completer<QrResponse>? submitReplyCompleter;
      String? storedSecret;

      final neteaseProvider = NeteaseQrProvider(
        transport: (request, op) async {
          final path = request.uri.path;
          if (path == '/weapi/login/qrcode/unikey') {
            return _jsonQrResponse({
              'code': 200,
              'unikey': 'netease-8821-demo-key',
            });
          }
          if (path == '/weapi/login/qrcode/client/login') {
            pollRequests++;
            if (pollRequests == 1) {
              return _jsonQrResponse({'code': 8821});
            }
            if (pollRequests == 2) {
              submitReplyCompleter = Completer<QrResponse>();
              return op.wait(submitReplyCompleter!.future);
            }
            return _jsonQrResponse(
              {'code': 803},
              cookies: const {'MUSIC_U': 'demo-netease-cookie-val'},
            );
          }
          if (path == '/weapi/nuser/account/get') {
            return _jsonQrResponse({
              'code': 200,
              'account': {'id': 10086},
              'profile': {'userId': 10086, 'nickname': '易盾通过听众'},
            });
          }
          if (path == '/weapi/user/playlist') {
            return _jsonQrResponse({
              'code': 200,
              'playlist': [
                {
                  'id': 9001,
                  'name': '安全验证后歌单',
                  'creator': {'nickname': '易盾通过听众'},
                },
              ],
              'more': false,
            });
          }
          return _jsonQrResponse({'code': 404}, status: 404);
        },
      );

      final controller = AccountController.withDependencies(
        clock: tester.binding.clock.now,
        nativeCall: (method, args) async {
          switch (method) {
            case 'neteaseVerify':
              verifyLaunchCount++;
              nativeVerifyCompleter = Completer<Object?>();
              return nativeVerifyCompleter!.future;
            case 'neteaseVerifyCancel':
              return null;
            case 'secretWrite':
              storedSecret = args['value'] as String;
              return null;
            case 'secretRead':
              return storedSecret;
            case 'secretDelete':
              storedSecret = null;
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.netease: neteaseProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('account-quick-qr-netease')));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);

      // Advance poll timer -> receives 8821 -> enters NetEase security verification waiting state.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      final qrView = controller.qrLogin(AccountPlatform.netease)!;
      expect(qrView.phase, QrPhase.scanned);
      expect(qrView.needsVerification, isTrue);
      expect(qrView.verificationOpen, isFalse);
      expect(qrView.data, isNull);
      expect(qrView.image, isNull);
      expect(verifyLaunchCount, 0);

      // Original QR, normal check button, and normal refresh button are hidden.
      expect(find.byType(QrImageView), findsNothing);
      expect(find.byKey(const ValueKey('qr-code-box-netease')), findsNothing);
      expect(
        find.byKey(const ValueKey('qr-verification-card-netease')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('qr-check-button')), findsNothing);
      expect(find.byKey(const ValueKey('qr-refresh-button')), findsNothing);
      expect(find.byKey(const ValueKey('qr-verify-button')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('qr-fallback-website-button')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('qr-cancel-button')), findsOneWidget);
      expect(find.text('网易云安全验证'), findsOneWidget);
      expect(find.textContaining('8821'), findsWidgets);
      expect(find.textContaining('网易易盾'), findsWidgets);
      expect(find.text('开始安全验证'), findsOneWidget);

      // F5 shortcut must not trigger normal check or refresh during verification mode.
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      expect(pollRequests, 1);

      // 1. User clicks "开始安全验证" -> launches native verification window -> disables repeat clicks.
      await tester.tap(find.byKey(const ValueKey('qr-verify-button')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(verifyLaunchCount, 1);
      expect(
        controller.qrLogin(AccountPlatform.netease)!.verificationOpen,
        isTrue,
      );
      expect(find.text('等待安全验证…'), findsOneWidget);
      expect(find.text('请在验证窗口中完成安全验证'), findsOneWidget);
      final openBtn = tester.widget<FilledButton>(
        find.byKey(const ValueKey('qr-verify-button')),
      );
      expect(openBtn.onPressed, isNull);

      // Tapping again while verificationOpen=true does nothing.
      await tester.tap(
        find.byKey(const ValueKey('qr-verify-button')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(verifyLaunchCount, 1);

      // 2. Native window closed without finishing (returns null) -> returns to waiting, re-enables button.
      nativeVerifyCompleter!.complete(null);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(
        controller.qrLogin(AccountPlatform.netease)!.needsVerification,
        isTrue,
      );
      expect(
        controller.qrLogin(AccountPlatform.netease)!.verificationOpen,
        isFalse,
      );
      expect(find.text('开始安全验证'), findsOneWidget);

      // 3. User clicks again -> returns captcha token -> enters checking=true submitting state (disabled!).
      await tester.tap(find.byKey(const ValueKey('qr-verify-button')));
      await tester.pump();
      expect(verifyLaunchCount, 2);
      nativeVerifyCompleter!.complete('demo-nec-validate-token');
      await tester.pump();
      await tester.pumpAndSettle();

      final submittingView = controller.qrLogin(AccountPlatform.netease)!;
      expect(submittingView.needsVerification, isTrue);
      expect(submittingView.verificationOpen, isFalse);
      expect(submittingView.checking, isTrue);
      expect(find.text('正在提交验证…'), findsOneWidget);
      expect(find.text('正在向网易云音乐提交安全验证结果'), findsOneWidget);
      expect(find.textContaining('仍须平台确认'), findsWidgets);
      final submitBtn = tester.widget<FilledButton>(
        find.byKey(const ValueKey('qr-verify-button')),
      );
      expect(submitBtn.onPressed, isNull);

      // 4. Platform replies 802 (scanned, still needs phone confirmation) -> must NOT claim logged in.
      submitReplyCompleter!.complete(_jsonQrResponse({'code': 802}));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.netease).authorized, isFalse);
      expect(
        controller.qrLogin(AccountPlatform.netease)!.needsVerification,
        isFalse,
      );
      expect(find.text('已扫码，请在手机上确认'), findsOneWidget);
      expect(find.textContaining('安全验证已提交，仍须平台确认'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-check-button')), findsOneWidget);

      // 5. Platform confirms (803) -> profile verified -> keychain written -> auto closes & loads playlists.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('qr-login-dialog-netease')),
        findsNothing,
      );
      expect(controller.state(AccountPlatform.netease).authorized, isTrue);
      expect(find.textContaining('易盾通过听众'), findsWidgets);
      expect(find.textContaining('已读取 1 个个人歌单'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NetEase 8821 preserves hard QR timeout, supports website fallback from open verification or failure without SnackBar occlusion, and keeps web login distinct from API auth',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeCalls = <(String, Map<String, Object?>)>[];
      var verifyShouldFail = false;
      Completer<Object?>? pendingVerify;

      final neteaseProvider = NeteaseQrProvider(
        transport: (request, op) async {
          if (request.uri.path == '/weapi/login/qrcode/unikey') {
            return _jsonQrResponse({'code': 200, 'unikey': 'ne-fallback-key'});
          }
          if (request.uri.path == '/weapi/login/qrcode/client/login') {
            return _jsonQrResponse({'code': 8821});
          }
          return _jsonQrResponse({'code': 404}, status: 404);
        },
      );

      final controller = AccountController.withDependencies(
        clock: tester.binding.clock.now,
        nativeCall: (method, args) async {
          nativeCalls.add((method, Map<String, Object?>.from(args)));
          if (method == 'neteaseVerify') {
            if (verifyShouldFail) {
              throw PlatformException(code: 'unavailable', message: '验证窗口不可用');
            }
            pendingVerify = Completer<Object?>();
            return pendingVerify!.future;
          }
          if (method == 'webSnapshot') {
            return {
              'state': 'signedIn',
              'name': '官网同步听众',
              'message': '已读取官网登录状态',
              'playlists': [
                {
                  'id': 'https://music.163.com/#/playlist?id=7788',
                  'name': '官网兜底歌单',
                  'subtitle': '12 首',
                },
              ],
              'tracks': <Map<String, Object?>>[],
            };
          }
          return null;
        },
        qrProviders: {AccountPlatform.netease: neteaseProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // 1. Open dialog -> reach 8821 -> let QR hard timeout (120s) fire.
      await tester.tap(find.byKey(const ValueKey('account-quick-qr-netease')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('网易云安全验证'), findsOneWidget);

      await tester.pump(const Duration(seconds: 120));
      await tester.pumpAndSettle();
      expect(find.text('二维码已过期'), findsOneWidget);
      expect(find.textContaining('未能在时限内完成网易云音乐安全验证'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-refresh-button')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('qr-fallback-website-button')),
        findsOneWidget,
      );

      // 2. Refresh -> reach 8821 -> open verification window -> click "改用官网登录".
      await tester.tap(find.byKey(const ValueKey('qr-refresh-button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('qr-verify-button')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(
        controller.qrLogin(AccountPlatform.netease)!.verificationOpen,
        isTrue,
      );

      await tester.tap(
        find.byKey(const ValueKey('qr-fallback-website-button')),
      );
      await tester.pumpAndSettle();

      // Dialog exited, verification cancelled, navigateWebsite('login') called, web panel expanded with NO SnackBar blocking it.
      expect(
        find.byKey(const ValueKey('qr-login-dialog-netease')),
        findsNothing,
      );
      expect(controller.qrLogin(AccountPlatform.netease), isNull);
      expect(nativeCalls.any((c) => c.$1 == 'neteaseVerifyCancel'), isTrue);
      expect(
        nativeCalls.any(
          (c) =>
              c.$1 == 'webNavigate' &&
              c.$2['provider'] == 'netease' &&
              c.$2['destination'] == 'login',
        ),
        isTrue,
      );
      expect(find.byType(SnackBar), findsNothing);
      final webPanel = find.byKey(const ValueKey('account-web-panel-netease'));
      expect(webPanel, findsOneWidget);
      expect(
        find.descendant(of: webPanel, matching: find.text('已打开官网登录页')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('登录完成后同步')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('网页会话 · 非 API 授权')),
        findsOneWidget,
      );
      expect(controller.state(AccountPlatform.netease).authorized, isFalse);

      // 3. Re-open QR -> verification fails (8821 unavailable) -> shows 8821 failure + primary "改用官网登录" -> sync works truthfully.
      verifyShouldFail = true;
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qr-login-netease')),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('qr-verify-button')));
      await tester.pumpAndSettle();

      expect(find.text('需要额外安全验证（未登录）'), findsOneWidget);
      expect(find.textContaining('8821'), findsWidgets);
      expect(
        find.byKey(const ValueKey('qr-fallback-website-button')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('qr-fallback-website-button')),
      );
      await tester.pumpAndSettle();

      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('登录完成后同步')),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: webPanel, matching: find.text('官网可见昵称：官网同步听众')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('官网兜底歌单')),
        findsOneWidget,
      );
      // Website login must NEVER be mistaken for QR/API authorization.
      expect(controller.state(AccountPlatform.netease).authorized, isFalse);
      expect(
        find.byKey(const ValueKey('account-qr-success-banner-netease')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mobile QQ callback parse failure exposes full stage reason, direct WeChat switch, and website login fallback that expands & scrolls to QQ web panel without overlay occlusion',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const qqCallbackFailure = '读取 QQ 互联授权结果失败。音乐平台返回了无法识别的响应';
      const qqSecurityCheckReject =
          'QQ 互联跳转地址未通过安全校验，请重新扫码。若仍失败，请使用官方客户端确认登录状态。';
      final startedMethods = <String>[];
      final webCalls = <(String, String, Object?)>[];
      var qqFailureCount = 0;

      final qqProvider = _MockQrProvider(
        methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
        hosts: const ['y.qq.com', 'graph.qq.com', 'ssl.ptlogin2.graph.qq.com'],
        onStart: (method, op) async {
          startedMethods.add(method);
          return QrChallenge(
            session: 'qq-fail-$method-${startedMethods.length}',
            data: '$_syntheticQrUrl?m=$method',
            ttl: const Duration(minutes: 2),
            interval: const Duration(milliseconds: 20),
          );
        },
        onPoll: (challenge, op) async {
          if (startedMethods.last == 'qq') {
            qqFailureCount++;
            throw AccountException(
              AccountErrorCode.invalidResponse,
              qqFailureCount == 2 ? qqSecurityCheckReject : qqCallbackFailure,
            );
          }
          return op.wait(Completer<QrPoll>().future);
        },
        onProfile: (credential, op) async =>
            const AccountProfile('qq-u-1', 'QQ 演示用户'),
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          if (method.startsWith('web')) {
            webCalls.add((
              args['provider'] as String,
              method,
              args['destination'],
            ));
          }
          return null;
        },
        qrProviders: {AccountPlatform.qq: qqProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // 1. Open QQ in-app QR dialog -> triggers real-world Mobile QQ callback failure.
      await _openQqDirectQrDialog(tester);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      // Full stage reason is preserved verbatim and never misclassified as security verification.
      expect(find.text(qqCallbackFailure), findsOneWidget);
      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(
        find.byKey(const ValueKey('qr-switch-wechat-button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('qr-fallback-website-button')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('qr-retry-button')), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-cancel-button')), findsOneWidget);

      // 2. Tap "改用微信扫码" -> switches directly to WeChat QR cleanly.
      await tester.tap(find.byKey(const ValueKey('qr-switch-wechat-button')));
      await tester.pumpAndSettle();
      expect(startedMethods, ['qq', 'wechat']);
      expect(find.text('请使用微信 App 扫一扫'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);

      // 3. Switch back to Mobile QQ -> triggers redirect "安全校验" rejection -> must classify as callback failure (NOT manual security verification) and preserve exact error text -> tap "改用官网登录".
      await tester.tap(find.byKey(const ValueKey('qr-method-qq')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(find.text(qqSecurityCheckReject), findsOneWidget);
      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(find.text('扫码登录未完成'), findsOneWidget);
      expect(find.text('核验未通过 · 未登录'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('qr-fallback-website-button')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsNothing);
      expect(controller.qrLogin(AccountPlatform.qq), isNull);
      expect(webCalls, contains(('qq', 'webNavigate', 'login')));
      expect(find.byType(SnackBar), findsNothing);
      final qqWebPanel = find.byKey(const ValueKey('account-web-panel-qq'));
      expect(qqWebPanel, findsOneWidget);
      expect(
        find.descendant(of: qqWebPanel, matching: find.text('已打开官网登录页')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: qqWebPanel, matching: find.text('登录完成后同步')),
        findsOneWidget,
      );
      expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Confirmed mobile QQ can retry an unloaded consent page or use automatic official sign-in when reauthentication is required',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final native = <String>[];
      var starts = 0;
      final provider = _MockQrProvider(
        methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
        hosts: const ['y.qq.com', 'graph.qq.com'],
        onStart: (method, op) async => QrChallenge(
          session: ++starts,
          data: _syntheticQrUrl,
          interval: const Duration(milliseconds: 20),
        ),
        onPoll: (challenge, op) async {
          op.reportQrVerifying();
          op.reportQqConsent(active: true);
          if (challenge.session == 1) {
            throw const AccountException(
              AccountErrorCode.network,
              _qqConsentLoadFailure,
            );
          }
          throw const AccountException(AccountErrorCode.forbidden, _qqReauth);
        },
        onProfile: (_, _) => throw StateError('unexpected API login'),
        onPage: (_, _, _, _, _) => throw StateError('unexpected API call'),
      );
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          native.add(method);
          if (method == 'qqWebSignIn') {
            return {
              'state': 'signedIn',
              'name': 'QQ 听众',
              'message': '已自动读取本轮可见曲库',
              'playlists': const [],
              'tracks': const [],
              'showsFavorites': true,
            };
          }
          return null;
        },
        qrProviders: {AccountPlatform.qq: provider},
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      await _openQqDirectQrDialog(tester);

      final retry = find.byKey(const ValueKey('qr-retry-button'));
      final official = find.byKey(const ValueKey('qr-switch-qq-window-button'));
      for (final reauth in [false, true]) {
        expect(find.text('应用内扫码 · 手机已确认'), findsOneWidget);
        expect(find.text('授权未完成 · 未登录'), findsOneWidget);
        expect(
          find.text(reauth ? 'QQ 互联要求重新登录' : 'QQ 授权页未能加载'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('qr-code-box-qq')), findsNothing);
        expect(
          find.byKey(const ValueKey('qr-fallback-website-button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('qr-switch-wechat-button')),
          findsOneWidget,
        );
        expect(find.text('需要额外安全验证（未登录）'), findsNothing);
        expect(find.text('扫码登录未完成'), findsNothing);
        expect(tester.widget(reauth ? official : retry), isA<FilledButton>());
        expect(tester.widget(reauth ? retry : official), isA<OutlinedButton>());
        expect(native, isNot(contains('qqWebSignIn')));
        await tester.tap(reauth ? official : retry);
        await tester.pumpAndSettle();
      }
      expect(starts, 2);
      expect(native.where((m) => m == 'qqWebSignIn'), hasLength(1));
      expect(
        native.where((m) => m == 'secretWrite' || m.startsWith('web')),
        isEmpty,
      );
      expect(controller.webSnapshot(AccountPlatform.qq)?.state, 'signedIn');
      expect(controller.webSnapshot(AccountPlatform.qq)?.name, 'QQ 听众');
      expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      expect(
        find.byKey(const ValueKey('qq-signin-success-banner')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mobile QQ Connect callback failure (Q01-Q09) prioritizes automatic official sign-in for same QQ, demotes WeChat switch as secondary with different-account note, and sanitizes URL query/fragment & bare code=/state= while preserving Chinese diagnostic codes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const qqQ01Failure =
          '无法验证音乐平台账号。读取 QQ 互联授权结果失败。QQ 互联跳转地址未通过安全校验（Q01 · 收到多个跳转地址），请重新扫码。';
      const qqQ02Failure = _qqConsentRequiredMessage;
      const qqQ09Failure =
          '读取 QQ 互联授权结果失败。QQ 互联跳转地址未通过安全校验（Q09 · 回调含异常控制参数），请重新扫码。';

      final failures = <AccountException>[
        const AccountException(AccountErrorCode.invalidResponse, qqQ01Failure),
        const AccountException(AccountErrorCode.invalidResponse, qqQ02Failure),
        const AccountException(AccountErrorCode.invalidResponse, qqQ09Failure),
        const AccountException(
          AccountErrorCode.invalidResponse,
          '读取 QQ 互联授权结果失败 https://y.qq.com/portal/wx_redirect.html?code=SECRET_Q_CODE_1&state=SECRET_Q_STATE_1',
        ),
        const AccountException(
          AccountErrorCode.invalidResponse,
          '读取 QQ 互联授权结果失败 https://y.qq.com/portal/wx_redirect.html#code=SECRET_F_CODE_2&state=SECRET_F_STATE_2',
        ),
        const AccountException(
          AccountErrorCode.invalidResponse,
          'QQ 互联回调异常（/portal/wx_redirect.html#OPAQUE_FRAG_SECRET_3）',
        ),
        const AccountException(
          AccountErrorCode.invalidResponse,
          'QQ 互联回调异常 code=BARE_CODE_9988 state=BARE_STATE_7766',
        ),
        const AccountException(
          AccountErrorCode.invalidResponse,
          '回调编码异常 code%3DENC_CODE_55 wx_code=WX_SECRET_44 p_skey=PSKEY_33',
        ),
      ];
      var failureIndex = 0;
      var failStartWithNetwork = false;
      final webCalls = <(String, String, Object?)>[];

      final qqProvider = _MockQrProvider(
        methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
        hosts: const ['y.qq.com', 'graph.qq.com', 'ssl.ptlogin2.graph.qq.com'],
        onStart: (method, op) async {
          if (failStartWithNetwork) {
            failStartWithNetwork = false;
            throw const AccountException(
              AccountErrorCode.network,
              '无法连接 QQ 登录服务',
            );
          }
          return QrChallenge(
            session: 'qq-qdiag-$method-$failureIndex',
            data: '$_syntheticQrUrl?m=$method&i=$failureIndex',
            ttl: const Duration(minutes: 2),
            interval: const Duration(milliseconds: 20),
          );
        },
        onPoll: (challenge, op) async {
          if (failureIndex < failures.length) {
            throw failures[failureIndex++];
          }
          return op.wait(Completer<QrPoll>().future);
        },
        onProfile: (credential, op) async =>
            const AccountProfile('qq-diag-1', 'QQ 诊断用户'),
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          if (method.startsWith('web')) {
            webCalls.add((
              args['provider'] as String,
              method,
              args['destination'],
            ));
          }
          return null;
        },
        qrProviders: {AccountPlatform.qq: qqProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // 1. Q01 full Chinese diagnostic message -> website login is primary FilledButton, WeChat is secondary OutlinedButton.
      await _openQqDirectQrDialog(tester);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      expect(find.text(qqQ01Failure), findsOneWidget);
      expect(find.text('扫码登录未完成'), findsOneWidget);
      expect(find.text('核验未通过 · 未登录'), findsOneWidget);
      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(find.text('安全校验提示 · 未登录'), findsNothing);

      final officialBtnFinder = find.byKey(
        const ValueKey('qr-switch-qq-window-button'),
      );
      final wechatBtnFinder = find.byKey(
        const ValueKey('qr-switch-wechat-button'),
      );
      final retryBtnFinder = find.byKey(const ValueKey('qr-retry-button'));
      final cancelBtnFinder = find.byKey(const ValueKey('qr-cancel-button'));

      expect(officialBtnFinder, findsOneWidget);
      expect(wechatBtnFinder, findsOneWidget);
      expect(retryBtnFinder, findsOneWidget);
      expect(cancelBtnFinder, findsOneWidget);
      expect(tester.widget(officialBtnFinder), isA<FilledButton>());
      expect(tester.widget(wechatBtnFinder), isA<OutlinedButton>());
      expect(
        find.descendant(of: officialBtnFinder, matching: find.text('官方 QQ 扫码')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: wechatBtnFinder, matching: find.text('改用微信扫码')),
        findsOneWidget,
      );
      // Primary action appears first (leftmost on the first action row).
      expect(
        tester.getTopLeft(officialBtnFinder).dx,
        lessThan(tester.getTopLeft(wechatBtnFinder).dx),
      );

      final guidanceFinder = find.byKey(const ValueKey('qr-guidance-note'));
      expect(guidanceFinder, findsOneWidget);
      expect(
        find.descendant(
          of: guidanceFinder,
          matching: find.textContaining('同一 QQ'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: guidanceFinder,
          matching: find.textContaining('官方窗口'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: guidanceFinder,
          matching: find.textContaining('自动读取曲库'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: guidanceFinder,
          matching: find.textContaining('不同账号'),
        ),
        findsOneWidget,
      );

      // 2. Real Q02 consent-required flow prioritizes automatic official sign-in, exposes Q02 & automatic session guidance, never shows redirect security-check failure or rescan guidance, and is never classified as captcha/security verification.
      await tester.tap(retryBtnFinder);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      final qqDialogFinder = find.byKey(const ValueKey('qr-login-dialog-qq'));
      expect(qqDialogFinder, findsOneWidget);
      expect(find.text(qqQ02Failure), findsOneWidget);
      expect(
        find.descendant(
          of: qqDialogFinder,
          matching: find.textContaining('Q02'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: qqDialogFinder,
          matching: find.textContaining('QQ 互联仍需授权（Q02）'),
        ),
        findsOneWidget,
      );
      expect(find.text('扫码登录未完成'), findsOneWidget);
      expect(find.text('核验未通过 · 未登录'), findsOneWidget);
      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(find.text('安全校验提示 · 未登录'), findsNothing);
      expect(
        find.byKey(const ValueKey('overlay-failed-verification')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('overlay-failed-security')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('qr-verification-card-qq')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('qr-verify-button')), findsNothing);
      expect(
        find.descendant(
          of: qqDialogFinder,
          matching: find.textContaining('安全校验'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: qqDialogFinder,
          matching: find.textContaining('跳转地址未通过安全校验'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: qqDialogFinder,
          matching: find.textContaining('重新扫码'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: qqDialogFinder,
          matching: find.textContaining('验证码'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: qqDialogFinder,
          matching: find.textContaining('安全验证'),
        ),
        findsNothing,
      );
      expect(tester.widget(officialBtnFinder), isA<FilledButton>());
      expect(tester.widget(wechatBtnFinder), isA<OutlinedButton>());
      expect(
        tester.getTopLeft(officialBtnFinder).dx,
        lessThan(tester.getTopLeft(wechatBtnFinder).dx),
      );
      expect(
        find.descendant(of: officialBtnFinder, matching: find.text('官方 QQ 扫码')),
        findsOneWidget,
      );
      expect(guidanceFinder, findsOneWidget);
      expect(
        find.descendant(
          of: guidanceFinder,
          matching: find.textContaining('同一 QQ'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: guidanceFinder,
          matching: find.textContaining('官方窗口'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: guidanceFinder,
          matching: find.textContaining('自动读取曲库'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: guidanceFinder,
          matching: find.textContaining('不同账号'),
        ),
        findsOneWidget,
      );

      // Q09 Chinese diagnostic category stays visible and never misclassifies as manual security verification.
      await tester.tap(retryBtnFinder);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(find.text(qqQ09Failure), findsOneWidget);
      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(tester.widget(officialBtnFinder), isA<FilledButton>());

      // 3. URL query, URL fragment, relative fragment, and bare/encoded code=/state= secrets are all stripped while keeping automatic official sign-in primary for QQ Connect failures.
      final forbiddenSecrets = [
        'SECRET_Q_CODE_1',
        'SECRET_Q_STATE_1',
        'SECRET_F_CODE_2',
        'SECRET_F_STATE_2',
        'OPAQUE_FRAG_SECRET_3',
        'BARE_CODE_9988',
        'BARE_STATE_7766',
        'ENC_CODE_55',
        'WX_SECRET_44',
        'PSKEY_33',
        'wx_redirect.html',
      ];
      for (var i = 0; i < 5; i++) {
        await tester.tap(retryBtnFinder);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pumpAndSettle();
        for (final secret in forbiddenSecrets) {
          expect(find.textContaining(secret), findsNothing);
        }
        expect(find.text('登录状态核验异常，请重试'), findsOneWidget);
        if (i < 4) {
          // Raw QQ Connect failure retains automatic official fallback even after sanitization.
          expect(tester.widget(officialBtnFinder), isA<FilledButton>());
        }
      }

      // 4. Network failure prioritizes a retry within the same app.
      failStartWithNetwork = true;
      await tester.tap(retryBtnFinder);
      await tester.pumpAndSettle();
      expect(find.text('无法连接 QQ 登录服务'), findsOneWidget);
      expect(tester.widget(retryBtnFinder), isA<FilledButton>());
      expect(tester.widget(wechatBtnFinder), isA<OutlinedButton>());
      expect(tester.widget(officialBtnFinder), isA<OutlinedButton>());

      // 5. Manual website sync remains available as a tertiary action.
      final websiteBtnFinder = find.byKey(
        const ValueKey('qr-fallback-website-button'),
      );
      failureIndex = 0;
      await tester.tap(retryBtnFinder);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(find.text(qqQ01Failure), findsOneWidget);
      expect(tester.widget(websiteBtnFinder), isA<TextButton>());

      await tester.tap(websiteBtnFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsNothing);
      expect(webCalls, contains(('qq', 'webNavigate', 'login')));
      expect(find.textContaining('同一 QQ'), findsWidgets);
      expect(find.textContaining('登录完成后同步'), findsWidgets);
      expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Authorization consent and platform cards disclose new native verification/website hosts, sanitize verification secrets, preserve error codes, and keep Soda free of website fallback',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var nextFailMessage = '网易云音乐查询扫码状态（-462）要求安全验证，请前往网易云音乐官网完成验证并登录';
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async => null,
        qrProviders: {
          AccountPlatform.netease: _MockQrProvider(
            methods: const {'app': '网易云音乐 App 扫码'},
            hosts: const ['music.163.com'],
            onStart: (m, op) async => const QrChallenge(
              session: 'ne-sec-check',
              data: _syntheticQrUrl,
              ttl: Duration(minutes: 2),
              interval: Duration(milliseconds: 20),
            ),
            onPoll: (c, op) async =>
                QrPoll(QrPhase.failed, message: nextFailMessage),
            onProfile: (c, op) async => const AccountProfile('1', 'u'),
            onPage: (c, id, o, l, op) async =>
                accounts.AccountPage(const [], null),
          ),
          AccountPlatform.qq: _MockQrProvider(
            methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
            hosts: const ['y.qq.com'],
            onStart: (m, op) async => const QrChallenge(
              session: 'qq-host-check',
              data: _syntheticQrUrl,
              ttl: Duration(minutes: 2),
              interval: Duration(seconds: 60),
            ),
            onPoll: (c, op) => op.wait(Completer<QrPoll>().future),
            onProfile: (c, op) async => const AccountProfile('2', 'u2'),
            onPage: (c, id, o, l, op) async =>
                accounts.AccountPage(const [], null),
          ),
          AccountPlatform.soda: _MockQrProvider(
            methods: const {'douyin': '抖音扫码'},
            hosts: const ['api.qishui.com'],
            onStart: (m, op) async => const QrChallenge(
              session: 'soda-no-web',
              data: _syntheticQrUrl,
              ttl: Duration(minutes: 2),
              interval: Duration(milliseconds: 20),
            ),
            onPoll: (c, op) async => const QrPoll(
              QrPhase.failed,
              message: '检测到当前账号需要额外安全验证，请先在抖音 App 完成校验',
            ),
            onProfile: (c, op) async => const AccountProfile('3', 'u3'),
            onPage: (c, id, o, l, op) async =>
                accounts.AccountPage(const [], null),
          ),
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(
          textScale: 1.2,
          disableAnimations: true,
          child: AccountPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // 1. NetEase first-time consent discloses new native NECaptcha & website hosts.
      await tester.tap(find.byKey(const ValueKey('account-quick-qr-netease')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('account-qr-consent-netease')),
        findsOneWidget,
      );
      expect(find.text('cstaticdun.126.net'), findsOneWidget);
      expect(find.text('c.dun.163.com'), findsOneWidget);
      expect(find.text('ac.dun.163.com'), findsOneWidget);
      expect(find.text('necaptcha.nosdn.127.net'), findsOneWidget);
      expect(find.text('da.dun.163.com'), findsNothing);
      expect(find.textContaining('网易易盾'), findsWidgets);

      // Confirm consent -> triggers -462 failure -> preserves real error code -462.
      await tester.tap(
        find.byKey(const ValueKey('account-qr-consent-confirm')),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(find.textContaining('-462'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('qr-fallback-website-button')),
        findsOneWidget,
      );

      // 2. Sensitive verification tokens must be stripped without leaking secrets.
      nextFailMessage = '验证失败 secureCaptcha=TOPSECRET_CAP_123 validate=SECRET_VAL_999 pt_oauth_token=SECRET_PT';
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(find.textContaining('TOPSECRET_CAP_123'), findsNothing);
      expect(find.textContaining('SECRET_VAL_999'), findsNothing);
      expect(find.textContaining('SECRET_PT'), findsNothing);
      expect(find.text('登录状态核验异常，请重试'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('qr-close-button')));
      await tester.pumpAndSettle();

      // 3. QQ first-time consent discloses new native captcha & graph hosts.
      await tester.tap(find.byKey(const ValueKey('account-quick-qr-qq')));
      await tester.pumpAndSettle();
      expect(find.text('captcha.qq.com'), findsOneWidget);
      expect(find.text('t.captcha.qq.com'), findsOneWidget);
      expect(find.text('ssl.ptlogin2.graph.qq.com'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 4. Soda (no website) failure NEVER shows "改用官网登录".
      await controller.install(AccountPlatform.soda);
      await controller.setEnabled(AccountPlatform.soda, true);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('account-quick-qr-soda')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('需要额外安全验证（未登录）'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('qr-fallback-website-button')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('qr-close-button')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NetEase 8821 verification states, QQ callback failure recovery, website fallback panel, and consent hosts render cleanly across 640x460 and 1100x740 (Day/Night, scaled text, reduced motion) and write offscreen review PNGs when enabled',
    (tester) async {
      final captureDir = reviewDir == null ? null : Directory(reviewDir);
      if (captureDir != null) {
        await tester.runAsync(() => captureDir.create(recursive: true));
      }

      final originalShadows = debugDisableShadows;
      if (captureDir != null) {
        debugDisableShadows = false;
      }
      addTearDown(() => debugDisableShadows = originalShadows);

      Future<void> capture(GlobalKey key, String filename) async {
        if (captureDir == null) return;
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2.0);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File(p.join(captureDir.path, filename));
          await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);
        });
      }

      final capturedFiles = <String>[];

      // 1. NetEase 8821 states: wait (640x460 light & 1100x740 dark reduced), open (640x460 light scaled 1.2x), submitting (1100x740 light), fail (1100x740 light), and website fallback panel (1100x740 light).
      for (final (stage, size, brightness, reduced, textScale, filename) in [
        (
          'wait',
          const Size(640, 460),
          Brightness.light,
          false,
          1.0,
          'netease_verify_wait_640x460_light.png',
        ),
        (
          'wait',
          const Size(1100, 740),
          Brightness.dark,
          true,
          1.0,
          'netease_verify_wait_1100x740_dark_reduced.png',
        ),
        (
          'open',
          const Size(640, 460),
          Brightness.light,
          false,
          1.2,
          'netease_verify_open_640x460_light_scaled.png',
        ),
        (
          'submitting',
          const Size(1100, 740),
          Brightness.light,
          false,
          1.0,
          'netease_verify_submitting_1100x740_light.png',
        ),
        (
          'fail',
          const Size(1100, 740),
          Brightness.light,
          false,
          1.0,
          'netease_verify_fail_8821_1100x740_light.png',
        ),
        (
          'fallback_panel',
          const Size(1100, 740),
          Brightness.light,
          false,
          1.0,
          'fallback_website_netease_1100x740_light.png',
        ),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var pollStep = 0;
        Completer<Object?>? verifyGate;
        Completer<QrResponse>? submitGate;
        final boundaryKey = GlobalKey();

        final neteaseProvider = NeteaseQrProvider(
          transport: (request, op) async {
            if (request.uri.path == '/weapi/login/qrcode/unikey') {
              return _jsonQrResponse({'code': 200, 'unikey': 'rev-8821-key'});
            }
            if (request.uri.path == '/weapi/login/qrcode/client/login') {
              pollStep++;
              if (pollStep == 1) {
                return _jsonQrResponse({'code': 8821});
              }
              submitGate = Completer<QrResponse>();
              return op.wait(submitGate!.future);
            }
            return _jsonQrResponse({'code': 404}, status: 404);
          },
        );

        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            if (method == 'neteaseVerify') {
              if (stage == 'fail') {
                throw PlatformException(
                  code: 'unavailable',
                  message: '验证窗口不可用',
                );
              }
              verifyGate = Completer<Object?>();
              return verifyGate!.future;
            }
            return null;
          },
          qrProviders: {AccountPlatform.netease: neteaseProvider},
        );
        await controller.load();
        await controller.install(AccountPlatform.netease);
        await controller.setEnabled(AccountPlatform.netease, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            textScale: textScale,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('account-quick-qr-netease')),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        if (stage == 'open' || stage == 'submitting' || stage == 'fail') {
          await tester.tap(find.byKey(const ValueKey('qr-verify-button')));
          await tester.pump();
          await tester.pumpAndSettle();
        }
        if (stage == 'submitting') {
          verifyGate!.complete('demo-validate-ok');
          await tester.pump();
          await tester.pumpAndSettle();
        }
        if (stage == 'fallback_panel') {
          await tester.tap(
            find.byKey(const ValueKey('qr-fallback-website-button')),
          );
          await tester.pumpAndSettle();
        }

        expect(tester.takeException(), isNull);
        await capture(boundaryKey, filename);
        if (captureDir != null) capturedFiles.add(filename);

        if (stage != 'fallback_panel') {
          await tester.tap(find.byKey(const ValueKey('qr-close-button')));
          await tester.pumpAndSettle();
        }
        if (verifyGate != null && !verifyGate!.isCompleted) {
          verifyGate!.complete(null);
        }
        if (submitGate != null && !submitGate!.isCompleted) {
          submitGate!.complete(_jsonQrResponse({'code': 800}));
        }
        controller.dispose();
      }

      // 2. Mobile QQ callback failure (Q01 & Q02 across 640x460 & 1100x740, Day/Night) and fallback website panel (640x460 light & 1100x740 dark).
      const qqQ01ReviewMessage =
          '无法验证音乐平台账号。读取 QQ 互联授权结果失败。QQ 互联跳转地址未通过安全校验（Q01 · 收到多个跳转地址），请重新扫码。';
      for (final (stage, failureMessage, size, brightness, filename) in [
        for (final (label, message) in [
          ('reauth', _qqReauth),
          ('load_failed', _qqConsentLoadFailure),
        ]) ...[
          (
            'dialog',
            message,
            const Size(640, 460),
            Brightness.light,
            'qq_${label}_640x460_light.png',
          ),
          (
            'dialog',
            message,
            const Size(1100, 740),
            Brightness.dark,
            'qq_${label}_1100x740_dark.png',
          ),
        ],
        (
          'dialog',
          qqQ01ReviewMessage,
          const Size(640, 460),
          Brightness.light,
          'qq_callback_fail_640x460_light.png',
        ),
        (
          'dialog',
          qqQ01ReviewMessage,
          const Size(640, 460),
          Brightness.dark,
          'qq_callback_fail_640x460_dark.png',
        ),
        (
          'dialog',
          qqQ01ReviewMessage,
          const Size(1100, 740),
          Brightness.light,
          'qq_callback_fail_1100x740_light.png',
        ),
        (
          'dialog',
          qqQ01ReviewMessage,
          const Size(1100, 740),
          Brightness.dark,
          'qq_callback_fail_1100x740_dark.png',
        ),
        (
          'dialog_q02',
          _qqConsentRequiredMessage,
          const Size(640, 460),
          Brightness.light,
          'qq_q02_consent_640x460_light.png',
        ),
        (
          'dialog_q02',
          _qqConsentRequiredMessage,
          const Size(640, 460),
          Brightness.dark,
          'qq_q02_consent_640x460_dark.png',
        ),
        (
          'dialog_q02',
          _qqConsentRequiredMessage,
          const Size(1100, 740),
          Brightness.light,
          'qq_q02_consent_1100x740_light.png',
        ),
        (
          'dialog_q02',
          _qqConsentRequiredMessage,
          const Size(1100, 740),
          Brightness.dark,
          'qq_q02_consent_1100x740_dark.png',
        ),
        (
          'fallback_panel',
          qqQ01ReviewMessage,
          const Size(640, 460),
          Brightness.light,
          'fallback_website_qq_640x460_light.png',
        ),
        (
          'fallback_panel',
          qqQ01ReviewMessage,
          const Size(1100, 740),
          Brightness.dark,
          'fallback_website_qq_1100x740_dark.png',
        ),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        final qqProvider = _MockQrProvider(
          methods: const {'qq': '手机 QQ 扫码', 'wechat': '微信扫码'},
          hosts: const ['y.qq.com', 'graph.qq.com'],
          onStart: (m, op) async => const QrChallenge(
            session: 'qq-rev-fail',
            data: _syntheticQrUrl,
            ttl: Duration(minutes: 2),
            interval: Duration(milliseconds: 20),
          ),
          onPoll: (c, op) async => throw AccountException(
            AccountErrorCode.invalidResponse,
            failureMessage,
          ),
          onProfile: (c, op) async => const AccountProfile('q1', 'QQ 听众'),
          onPage: (c, id, o, l, op) async =>
              accounts.AccountPage(const [], null),
        );

        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async => null,
          qrProviders: {AccountPlatform.qq: qqProvider},
        );
        await controller.load();
        await controller.install(AccountPlatform.qq);
        await controller.setEnabled(AccountPlatform.qq, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await _openQqDirectQrDialog(tester);
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pumpAndSettle();

        if (stage == 'dialog_q02') {
          final qqDialog = find.byKey(const ValueKey('qr-login-dialog-qq'));
          final officialBtn = find.byKey(
            const ValueKey('qr-switch-qq-window-button'),
          );
          final wechatBtn = find.byKey(
            const ValueKey('qr-switch-wechat-button'),
          );
          final guidance = find.byKey(const ValueKey('qr-guidance-note'));
          expect(qqDialog, findsOneWidget);
          expect(find.text(_qqConsentRequiredMessage), findsOneWidget);
          expect(
            find.descendant(of: qqDialog, matching: find.textContaining('Q02')),
            findsOneWidget,
          );
          expect(tester.widget(officialBtn), isA<FilledButton>());
          expect(tester.widget(wechatBtn), isA<OutlinedButton>());
          expect(
            find.descendant(
              of: guidance,
              matching: find.textContaining('同一 QQ'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: guidance,
              matching: find.textContaining('自动读取曲库'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: qqDialog,
              matching: find.textContaining('安全校验'),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: qqDialog,
              matching: find.textContaining('重新扫码'),
            ),
            findsNothing,
          );
          expect(
            find.descendant(of: qqDialog, matching: find.textContaining('验证码')),
            findsNothing,
          );
          expect(find.text('需要额外安全验证（未登录）'), findsNothing);
        }

        if (stage == 'fallback_panel') {
          await tester.tap(
            find.byKey(const ValueKey('qr-fallback-website-button')),
          );
          await tester.pumpAndSettle();
        }

        expect(tester.takeException(), isNull);
        await capture(boundaryKey, filename);
        if (captureDir != null) capturedFiles.add(filename);

        if (stage != 'fallback_panel') {
          await tester.tap(find.byKey(const ValueKey('qr-close-button')));
          await tester.pumpAndSettle();
        }
        controller.dispose();
      }

      // 3. NetEase first-time consent dialog with new native verification hosts (640x460 light).
      {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(640, 460);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async => null,
          qrProviders: {
            AccountPlatform.netease: _MockQrProvider(
              methods: const {'app': '网易云音乐 App 扫码'},
              hosts: const ['music.163.com'],
              onStart: (m, op) async =>
                  const QrChallenge(session: 'c', data: _syntheticQrUrl),
              onPoll: (c, op) => op.wait(Completer<QrPoll>().future),
              onProfile: (c, op) async => const AccountProfile('1', 'u'),
              onPage: (c, id, o, l, op) async =>
                  accounts.AccountPage(const [], null),
            ),
          },
        );
        await controller.load();

        await tester.pumpWidget(
          _wrapHost(
            brightness: Brightness.light,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('account-quick-qr-netease')),
        );
        await tester.pumpAndSettle();
        expect(find.text('cstaticdun.126.net'), findsOneWidget);
        expect(tester.takeException(), isNull);

        const consentFilename = 'netease_consent_hosts_640x460_light.png';
        await capture(boundaryKey, consentFilename);
        if (captureDir != null) capturedFiles.add(consentFilename);

        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        controller.dispose();
      }

      if (captureDir != null) {
        for (final filename in capturedFiles) {
          final file = File(p.join(captureDir.path, filename));
          expect(file.existsSync(), isTrue);
          expect(file.lengthSync(), greaterThan(2048));
        }
      }
    },
  );
}
