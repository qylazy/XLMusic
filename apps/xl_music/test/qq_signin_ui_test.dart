import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:xl_music/src/account_page.dart';
import 'package:xl_music/src/accounts.dart' as accounts show AccountPage;
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/accounts/kugou_qr.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';
import 'package:xl_music/src/design.dart';

const _qqPlaylist1 = 'https://y.qq.com/n/ryqq_v2/playlist/8801';
const _qqPlaylist2 = 'https://y.qq.com/n/ryqq_v2/playlist/8802';
const _qqPlaylist3 = 'https://y.qq.com/n/ryqq_v2/playlist/8803';
const _qqTrack1 = 'https://y.qq.com/n/ryqq_v2/songDetail/001FavTrackA';
const _qqTrack2 = 'https://y.qq.com/n/ryqq_v2/songDetail/002FavTrackB';
const _syntheticQrUrl = 'https://example.com/xlmusic-qq-demo-2026';

String? _resolvedReviewDir() {
  final dir = Platform.environment['XL_QQ_REVIEW_DIR']?.trim();
  if (dir != null && dir.isNotEmpty) return dir;
  final frameDir = Platform.environment['XL_FRAME_DIR']?.trim();
  if (frameDir != null && frameDir.isNotEmpty) return frameDir;
  return null;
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

Map<String, Object?> _qqWebPayload({
  String state = 'signedIn',
  String name = '星岚QQ听众',
  String message = '已自动读取本轮可见曲库',
  bool showsFavorites = true,
  List<Map<String, Object?>> playlists = const [],
  List<Map<String, Object?>> tracks = const [],
}) => {
  'state': state,
  'name': name,
  'message': message,
  'showsFavorites': showsFavorites,
  'playlists': playlists,
  'tracks': tracks,
};

Map<String, Object?> _webItem(String id, String name, [String subtitle = '']) =>
    {'id': id, 'name': name, 'subtitle': subtitle};

final class _MockQqQrProvider implements QrAccountProvider {
  _MockQqQrProvider({
    required this.onStart,
    required this.onPoll,
    required this.onProfile,
    required this.onPage,
  });

  @override
  // Exercise the explicit Mobile QQ default independently of provider order.
  final Map<String, String> methods = const {
    'wechat': '微信扫码',
    'qq': '手机 QQ 扫码',
  };

  @override
  final List<String> hosts = const ['y.qq.com', 'graph.qq.com'];

  final Future<QrChallenge> Function(String method, AccountOperation op)
  onStart;
  final Future<QrPoll> Function(QrChallenge challenge, AccountOperation op)
  onPoll;
  final Future<AccountProfile> Function(String credential, AccountOperation op)
  onProfile;
  final Future<accounts.AccountPage> Function(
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

// Match the app's complete platform picker while keeping all traffic offline.
Map<AccountPlatform, QrAccountProvider> _reviewProviders([
  QrAccountProvider? qq,
]) {
  Future<QrResponse> offline(QrRequest _, AccountOperation _) =>
      throw StateError('unexpected HTTP request in offscreen review');
  return {
    AccountPlatform.netease: NeteaseQrProvider(transport: offline),
    AccountPlatform.qq: qq ?? QqQrProvider(transport: offline),
    AccountPlatform.soda: SodaQrProvider(transport: offline),
    AccountPlatform.kugou: KugouQrProvider(transport: offline),
  };
}

Widget _wrapHost({
  required Widget child,
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  double textScale = 1.0,
  GlobalKey? boundaryKey,
  GlobalKey<NavigatorState>? navigatorKey,
}) {
  Widget app = MaterialApp(
    debugShowCheckedModeBanner: false,
    navigatorKey: navigatorKey,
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

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

Future<void> _capture(
  WidgetTester tester,
  Directory? captureDir,
  GlobalKey key,
  String filename,
) async {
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

  for (final (entry, size, brightness) in [
    ('account-quick-qr-qq', const Size(640, 460), Brightness.light),
    ('account-qr-entry-qq', const Size(640, 460), Brightness.dark),
    ('account-qr-enable-scan-qq', const Size(1100, 740), Brightness.light),
    ('account-qr-login-qq', const Size(1100, 740), Brightness.dark),
  ]) {
    testWidgets(
      '$entry starts in-app Mobile QQ and resumes the same QR after consent',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final boundary = GlobalKey();
        final directory = reviewDir == null ? null : Directory(reviewDir);
        if (directory != null) {
          await tester.runAsync(() => directory.create(recursive: true));
          final originalShadows = debugDisableShadows;
          debugDisableShadows = false;
          addTearDown(() => debugDisableShadows = originalShadows);
        }
        Future<void> capture(String phase) => _capture(
          tester,
          directory,
          boundary,
          'qq_direct_${phase}_${size.width.toInt()}x${size.height.toInt()}_${brightness.name}.png',
        );
        final methods = <String>[];
        final native = <String>[];
        final phone = Completer<void>();
        final consent = Completer<void>();
        final verify = Completer<void>();
        final mock = _MockQqQrProvider(
          onStart: (method, op) async {
            methods.add(method);
            return const QrChallenge(
              session: 'demo',
              data: _syntheticQrUrl,
              interval: Duration(milliseconds: 20),
            );
          },
          onPoll: (challenge, op) async {
            await op.wait(phone.future);
            op.reportQrVerifying();
            op.reportQqConsent(active: true);
            await op.wait(consent.future);
            op.reportQqConsent(active: false);
            await op.wait(verify.future);
            return const QrPoll(QrPhase.confirmed, credential: 'mock-session');
          },
          onProfile: (credential, op) async =>
              const AccountProfile('local', '林浅'),
          onPage: (credential, playlistId, offset, limit, op) async =>
              accounts.AccountPage(const [
                AccountItem('1', '晚风', '18 首'),
              ], null),
        );
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            native.add(method);
            return null;
          },
          qrProviders: _reviewProviders(mock),
        );
        addTearDown(controller.dispose);
        await controller.load();
        final firstTime =
            entry == 'account-quick-qr-qq' || entry == 'account-qr-entry-qq';
        if (!firstTime) await controller.install(AccountPlatform.qq);
        if (entry == 'account-qr-login-qq') {
          await controller.setEnabled(AccountPlatform.qq, true);
        }
        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            boundaryKey: boundary,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byKey(ValueKey(entry));
        expect(
          find.byKey(const ValueKey('account-qq-direct-qr')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('account-qq-window-signin')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('account-qq-wechat-qr')),
          findsOneWidget,
        );
        if (!firstTime || entry == 'account-qr-entry-qq') {
          await tester.ensureVisible(
            find.byKey(const ValueKey('account-card-qq')),
          );
          await tester.pumpAndSettle();
        }
        await capture('entry');
        await _tapVisible(tester, button);
        await tester.pumpAndSettle();
        if (firstTime) {
          expect(methods, isEmpty);
          expect(
            find.byKey(const ValueKey('account-qr-consent-qq')),
            findsOneWidget,
          );
          expect(find.text('imgcache.qq.com'), findsOneWidget);
          expect(find.text('qq-web.cdn-go.cn'), findsOneWidget);
          expect(find.text('xui.ptlogin2.qq.com'), findsOneWidget);
          expect(find.text('graph.qq.com'), findsOneWidget);
          expect(find.textContaining('继续授权'), findsOneWidget);
          expect(find.textContaining('匿名加载封面缩略图'), findsWidgets);
          await capture('consent');
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
          expect(controller.state(AccountPlatform.qq).installed, isFalse);
          expect(methods, isEmpty);
          await _tapVisible(tester, button);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('account-qr-consent-confirm')),
          );
          await tester.pumpAndSettle();
        }
        expect(controller.state(AccountPlatform.qq).enabled, isTrue);
        expect(methods, ['qq']);
        expect(find.text('请使用手机 QQ 扫一扫'), findsOneWidget);
        expect(find.byType(QrImageView), findsOneWidget);
        expect(find.byKey(const ValueKey('qq-signin-dialog')), findsNothing);
        await capture('scan');
        phone.complete();
        await tester.pumpAndSettle();
        expect(
          controller.qrLogin(AccountPlatform.qq)?.phase,
          QrPhase.verifying,
        );
        expect(find.text('请在官方窗口确认授权'), findsOneWidget);
        expect(find.text('等待 QQ 互联'), findsOneWidget);
        expect(find.text('无需重新扫码'), findsNothing);
        expect(
          find.text(controller.qrLogin(AccountPlatform.qq)!.message!),
          findsOneWidget,
        );
        expect(find.byType(QrImageView), findsNothing);
        expect(find.byKey(const ValueKey('qr-refresh-button')), findsNothing);
        expect(
          find.byKey(const ValueKey('qr-switch-qq-window-button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('qr-cancel-button')).hitTestable(),
          findsOneWidget,
        );
        await capture('continue');
        consent.complete();
        await tester.pumpAndSettle();
        expect(find.text('正在核验 QQ 音乐账号'), findsOneWidget);
        expect(native, isNot(contains('secretWrite')));
        verify.complete();
        await tester.pumpAndSettle();
        expect(methods, ['qq']);
        expect(controller.state(AccountPlatform.qq).authorized, isTrue);
        expect(controller.hasAutomaticQqLibrary, isFalse);
        expect(
          find.byKey(const ValueKey('account-qr-success-banner-qq')),
          findsOneWidget,
        );
        expect(native.where((m) => m == 'secretWrite'), hasLength(1));
        expect(
          native.where((m) => m == 'qqWebSignIn' || m.startsWith('web')),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Cancel pending QQ consent, recover through official auto-read without manual sync',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final consent = Completer<QrPoll>();
      final native = <String>[];
      var cancelled = 0;
      var starts = 0;
      final mock = _MockQqQrProvider(
        onStart: (method, op) async => QrChallenge(
          session: ++starts,
          data: _syntheticQrUrl,
          interval: const Duration(milliseconds: 20),
        ),
        onPoll: (challenge, op) async {
          op.reportQrVerifying();
          op.reportQqConsent(active: true);
          if (challenge.session == 1) {
            op.onCancel(() => cancelled++);
            return op.wait(consent.future);
          }
          throw const AccountException(
            AccountErrorCode.forbidden,
            'QQ 互联授权窗口阻止了不受信任的跳转。',
          );
        },
        onProfile: (_, _) => throw StateError('unexpected late login'),
        onPage: (_, _, _, _, _) => throw StateError('unexpected API call'),
      );
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          native.add(method);
          if (method == 'qqWebSignIn') return _qqWebPayload();
          return null;
        },
        qrProviders: {AccountPlatform.qq: mock},
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('account-quick-qr-qq'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('请在官方窗口确认授权'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('qr-cancel-button')));
      await tester.pumpAndSettle();
      expect(cancelled, 1);
      expect(controller.qrLogin(AccountPlatform.qq), isNull);
      consent.complete(const QrPoll(QrPhase.confirmed, credential: 'stale'));
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('阻止了不受信任的跳转'), findsOneWidget);
      expect(native, isNot(contains('qqWebSignIn')));
      await tester.tap(
        find.byKey(const ValueKey('qr-switch-qq-window-button')),
      );
      await tester.pumpAndSettle();
      expect(native.where((m) => m == 'qqWebSignIn'), hasLength(1));
      expect(
        native.where((m) => m == 'secretWrite' || m.startsWith('web')),
        isEmpty,
      );
      expect(
        find.byKey(const ValueKey('qq-signin-success-banner')),
        findsOneWidget,
      );
      expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'First-time QQ consent discloses auto-read and hosts, blocks unapproved calls, completes 1-click official sign-in with top nickname & playlists (no manual sync), distinguishes web session from API auth, and persists via hasAutomaticQqLibrary across page rebuilds',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeCalls = <(String, Map<String, Object?>)>[];
      Completer<Object?>? pendingSignIn;
      var openedFavorites = 0;
      var openedPlaylists = 0;

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          nativeCalls.add((method, Map<String, Object?>.from(args)));
          if (method == 'qqWebSignIn') {
            pendingSignIn = Completer<Object?>();
            return pendingSignIn!.future;
          }
          return null;
        },
        qrProviders: {AccountPlatform.qq: QqQrProvider()},
      );
      await controller.load();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(
          child: AccountPage(
            controller: controller,
            onOpenFavorites: () => openedFavorites++,
            onOpenPlaylists: () => openedPlaylists++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final quickQq = find.byKey(const ValueKey('account-quick-qr-qq'));
      expect(quickQq, findsOneWidget);
      expect(nativeCalls.where((c) => c.$1 == 'qqWebSignIn'), isEmpty);

      // 1. Cancel first-time consent -> zero install, zero network/native calls.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qq-window-signin')),
      );
      await tester.pumpAndSettle();
      final consent = find.byKey(const ValueKey('account-qr-consent-qq'));
      expect(consent, findsOneWidget);
      expect(find.textContaining('自动读取'), findsWidgets);
      expect(find.textContaining('喜欢歌曲'), findsWidgets);
      expect(find.textContaining('个人歌单'), findsWidgets);
      expect(find.textContaining('匿名加载封面缩略图'), findsWidgets);
      expect(find.textContaining('不采集 Cookie'), findsWidgets);
      expect(find.text('captcha.qq.com'), findsOneWidget);
      expect(find.text('ssl.ptlogin2.graph.qq.com'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.qq).installed, isFalse);
      expect(nativeCalls.where((c) => c.$1 == 'qqWebSignIn'), isEmpty);

      // 2. Confirm 1-click consent -> installs, enables, and launches official QQ window sign-in directly.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qq-window-signin')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('account-qr-consent-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(controller.state(AccountPlatform.qq).installed, isTrue);
      expect(controller.state(AccountPlatform.qq).enabled, isTrue);
      expect(nativeCalls.where((c) => c.$1 == 'qqWebSignIn').length, 1);
      final dialog = find.byKey(const ValueKey('qq-signin-dialog'));
      expect(dialog, findsOneWidget);
      expect(
        find.byKey(const ValueKey('qq-signin-window-tip')),
        findsOneWidget,
      );
      expect(find.textContaining('旧码将失效'), findsOneWidget);
      expect(find.text('重新扫码（旧码失效）'), findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('改用微信扫码')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('应用内扫码')),
        findsOneWidget,
      );

      // 3. Official window returns signedIn snapshot -> dialog auto-closes with ZERO extra sync/confirm taps!
      pendingSignIn!.complete(
        _qqWebPayload(
          name: '林浅QQ',
          showsFavorites: true,
          playlists: [
            _webItem(_qqPlaylist1, '深夜自建歌单', '24 首'),
            _webItem(_qqPlaylist2, '雨天轻音乐', '16 首'),
            _webItem(_qqPlaylist3, '通勤流行精选', '31 首'),
          ],
          tracks: [
            _webItem(_qqTrack1, '晴空漫游', '海边乐队'),
            _webItem(_qqTrack2, '暮色回声', '星岚室内乐团'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('qq-signin-dialog')), findsNothing);
      expect(controller.hasAutomaticQqLibrary, isTrue);
      // Strictly never misreports web session as API authorization.
      expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      expect(find.text('已授权 0'), findsOneWidget);
      expect(find.text('网页已同步 1（非 API）'), findsOneWidget);

      // Top quick chip & top success banner immediately expose nickname, status & playlists without scrolling.
      expect(
        find.descendant(
          of: quickQq,
          matching: find.textContaining('林浅QQ · 网页 3 个歌单'),
        ),
        findsOneWidget,
      );
      final banner = find.byKey(const ValueKey('qq-signin-success-banner'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: banner,
          matching: find.textContaining('QQ 音乐已连接（官方 QQ 扫码）· 林浅QQ'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.text('深夜自建歌单')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.text('雨天轻音乐')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.text('登录完成后同步')),
        findsNothing,
      );

      // Can open existing Favorites / Playlists directly from top banner.
      await tester.tap(find.byKey(const ValueKey('qq-banner-open-favorites')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('qq-banner-open-playlists')));
      await tester.pump();
      expect(openedFavorites, 1);
      expect(openedPlaylists, 1);

      // QQ card shows web status badge (never 已授权), auto-expanded web panel, and independent WeChat / in-app QR buttons.
      final qqCard = find.byKey(const ValueKey('account-card-qq'));
      await tester.scrollUntilVisible(
        qqCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: qqCard, matching: find.text('已授权')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('qq-card-web-status-pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('account-qq-wechat-qr')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('account-qr-login-qq')), findsOneWidget);
      expect(find.byKey(const ValueKey('account-qq-direct-qr')), findsNothing);
      expect(
        find.byKey(const ValueKey('account-web-panel-qq')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: qqCard, matching: find.text('登录完成后同步')),
        findsNothing,
      );

      // 4. Leave AccountPage and re-mount it -> recognizes hasAutomaticQqLibrary automatically with no manual sync prompt!
      await tester.pumpWidget(
        _wrapHost(child: const Text('away-from-accounts')),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        _wrapHost(
          child: AccountPage(
            controller: controller,
            onOpenFavorites: () => openedFavorites++,
            onOpenPlaylists: () => openedPlaylists++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('qq-signin-success-banner')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('account-quick-qr-qq')),
          matching: find.textContaining('林浅QQ · 网页 3 个歌单'),
        ),
        findsOneWidget,
      );
      expect(find.text('登录完成后同步'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'QQ official sign-in handles restart (old QR invalidated), webClosed, timeout, sensitive error sanitization, cancellation across Esc/barrier/close/back/dispose, and session clear',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeCalls = <(String, Map<String, Object?>)>[];
      final signInCompleters = <Completer<Object?>>[];
      var nextError = PlatformException(
        code: 'web_closed',
        message: '官网窗口已关闭，请重新打开后同步',
      );
      var failImmediately = false;

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          nativeCalls.add((method, Map<String, Object?>.from(args)));
          if (method == 'qqWebSignIn') {
            if (failImmediately) {
              failImmediately = false;
              throw nextError;
            }
            final c = Completer<Object?>();
            signInCompleters.add(c);
            return c.future;
          }
          return null;
        },
        qrProviders: {AccountPlatform.qq: QqQrProvider()},
      );
      await controller.load();
      await controller.install(AccountPlatform.qq);
      await controller.setEnabled(AccountPlatform.qq, true);
      addTearDown(controller.dispose);

      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        _wrapHost(
          navigatorKey: navKey,
          child: AccountPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Installed & enabled: tapping secondary entry launches official window immediately (zero extra consent click).
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qq-window-signin')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('qq-signin-dialog')), findsOneWidget);
      expect(signInCompleters.length, 1);

      // 2. Restart button cancels previous attempt and starts a fresh one.
      await tester.tap(find.byKey(const ValueKey('qq-signin-reopen-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(nativeCalls.any((c) => c.$1 == 'qqWebSignInCancel'), isTrue);
      expect(signInCompleters.length, 2);

      // 3. webClosed error shows closed window card and lets user retry.
      signInCompleters.last.completeError(
        PlatformException(code: 'web_closed', message: '官网窗口已关闭，请重新打开后同步'),
      );
      await tester.pumpAndSettle();
      expect(find.text('官方 QQ 扫码窗口已关闭'), findsOneWidget);
      expect(find.text('重新打开 QQ 扫码'), findsOneWidget);
      expect(controller.state(AccountPlatform.qq).authorized, isFalse);

      // 4. Timeout error shows timeout card.
      failImmediately = true;
      nextError = PlatformException(
        code: 'timeout',
        message: '等待手机 QQ 登录超时，请重新扫码',
      );
      await tester.tap(find.byKey(const ValueKey('qq-signin-retry-button')));
      await tester.pumpAndSettle();
      expect(find.text('等待手机 QQ 确认超时'), findsOneWidget);
      expect(find.text('等待手机 QQ 登录超时，请重新扫码'), findsOneWidget);

      for (final detail in [
        'QQ 音乐本人资料加载超时，请重试',
        '已返回 QQ 音乐，但官网账号核验组件尚不可用，请重试',
        '已返回 QQ 音乐，但官网会话尚未确认登录，请重试',
        '已返回 QQ 音乐，但官网未返回可核验的本人资料，请重试',
      ]) {
        failImmediately = true;
        nextError = PlatformException(code: 'timeout', message: detail);
        await tester.tap(find.byKey(const ValueKey('qq-signin-retry-button')));
        await tester.pumpAndSettle();
        expect(find.text('QQ 音乐账号核验未完成'), findsOneWidget);
        expect(find.text(detail), findsOneWidget);
        expect(find.text('等待手机 QQ 确认超时'), findsNothing);
        expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      }

      for (final (reason, headline) in [
        ('官网本人资料接口未响应', 'QQ 音乐未响应'),
        ('官网本人资料缺少核验字段', 'QQ 音乐账号资料不完整'),
        ('官网会话已失效', 'QQ 音乐登录已失效'),
        ('官网拒绝读取本人资料', 'QQ 音乐未允许读取账号资料'),
        ('官网账号核验组件尚未就绪', 'QQ 音乐个人页尚未就绪'),
        ('官网会话尚未就绪', 'QQ 音乐个人页尚未就绪'),
        ('官网本人资料尚未就绪', 'QQ 音乐个人页尚未就绪'),
      ]) {
        failImmediately = true;
        nextError = PlatformException(
          code: 'timeout',
          message: '已返回 QQ 音乐，$reason',
        );
        await tester.tap(find.byKey(const ValueKey('qq-signin-retry-button')));
        await tester.pumpAndSettle();
        expect(find.text(headline), findsOneWidget);
        expect(find.textContaining('已返回 QQ 音乐'), findsOneWidget);
        expect(find.text('重开官方窗口').hitTestable(), findsOneWidget);
        expect(find.textContaining('请重新扫码'), findsNothing);
        expect(controller.hasAutomaticQqLibrary, isFalse);
        expect(controller.state(AccountPlatform.qq).authorized, isFalse);
      }

      // 5. Sensitive raw token/cookie error is sanitized.
      failImmediately = true;
      nextError = PlatformException(
        code: 'native',
        message: 'HttpException cookie=p_skey=SECRET_COOKIE_999&code=SECRET_CODE_888',
      );
      await tester.tap(find.byKey(const ValueKey('qq-signin-retry-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('SECRET_COOKIE_999'), findsNothing);
      expect(find.textContaining('SECRET_CODE_888'), findsNothing);
      expect(find.text('手机 QQ 登录未完成，请重试。'), findsOneWidget);

      // Retry to waiting, then cancel via Esc -> cancels immediately.
      await tester.tap(find.byKey(const ValueKey('qq-signin-retry-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final cancelCountBeforeEsc = nativeCalls
          .where((c) => c.$1 == 'qqWebSignInCancel')
          .length;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qq-signin-dialog')), findsNothing);
      expect(
        nativeCalls.where((c) => c.$1 == 'qqWebSignInCancel').length,
        greaterThan(cancelCountBeforeEsc),
      );

      // Late completion after dismissal must not crash or mark signed in.
      signInCompleters.last.complete(_qqWebPayload(name: '迟到用户'));
      await tester.pumpAndSettle();
      expect(find.textContaining('迟到用户'), findsNothing);

      // Open again and dismiss via barrier tap -> cancels immediately.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qq-window-signin')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final cancelCountBeforeBarrier = nativeCalls
          .where((c) => c.$1 == 'qqWebSignInCancel')
          .length;
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qq-signin-dialog')), findsNothing);
      expect(
        nativeCalls.where((c) => c.$1 == 'qqWebSignInCancel').length,
        greaterThan(cancelCountBeforeBarrier),
      );

      // Open again and dispose page -> cancels active session (no background lingering).
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qq-window-signin')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final cancelCountBeforeDispose = nativeCalls
          .where((c) => c.$1 == 'qqWebSignInCancel')
          .length;
      await tester.pumpWidget(_wrapHost(child: const Text('disposed-host')));
      await tester.pumpAndSettle();
      expect(
        nativeCalls.where((c) => c.$1 == 'qqWebSignInCancel').length,
        greaterThan(cancelCountBeforeDispose),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Independent WeChat QR and in-app direct QQ QR entries remain functional and support bidirectional switching with official QQ window sign-in',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final startedMethods = <String>[];
      var qqWindowStarts = 0;
      String? storedSecret;
      Completer<QrPoll>? pendingPoll;

      final qqProvider = _MockQqQrProvider(
        onStart: (method, op) async {
          startedMethods.add(method);
          return QrChallenge(
            session: 'qq-legacy-$method-${startedMethods.length}',
            data: '$_syntheticQrUrl?m=$method',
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
            const AccountProfile('wx-qq-1', '微信QQ用户'),
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [
              AccountItem('wx-pl-1', '微信红心歌单', '10 首'),
            ], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'qqWebSignIn':
              qqWindowStarts++;
              return Completer<Object?>().future;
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

      // 1. Open official QQ window -> switch to WeChat QR inside dialog.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qq-window-signin')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(qqWindowStarts, 1);

      await tester.tap(find.byKey(const ValueKey('qq-signin-switch-wechat')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qq-signin-dialog')), findsNothing);
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsOneWidget);
      expect(startedMethods, ['wechat']);
      expect(find.text('请使用微信 App 扫一扫'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);

      // 2. From legacy in-app QR dialog, user can switch back to official QQ window sign-in.
      await tester.tap(
        find.byKey(const ValueKey('qr-switch-qq-window-button')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      expect(find.byKey(const ValueKey('qr-login-dialog-qq')), findsNothing);
      expect(find.byKey(const ValueKey('qq-signin-dialog')), findsOneWidget);
      expect(qqWindowStarts, 2);

      await tester.tap(find.byKey(const ValueKey('qq-signin-close-button')));
      await tester.pumpAndSettle();

      // 3. Direct WeChat button on QQ card completes real API authorization cleanly.
      final qqCard = find.byKey(const ValueKey('account-card-qq'));
      await tester.scrollUntilVisible(
        qqCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qq-wechat-qr')),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      pendingPoll!.complete(
        const QrPoll(QrPhase.confirmed, credential: 'wx-cred-1'),
      );
      await tester.pumpAndSettle();

      expect(controller.state(AccountPlatform.qq).authorized, isTrue);
      expect(
        find.byKey(const ValueKey('account-qr-success-banner-qq')),
        findsOneWidget,
      );
      expect(find.textContaining('微信QQ用户'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mac dual-theme (Light/Dark) and compact/desktop (640x460 & 1100x740) offscreen layout & visual capture matrix for QQ official sign-in flow',
    (tester) async {
      final captureDir = reviewDir == null ? null : Directory(reviewDir);
      if (captureDir != null && !captureDir.existsSync()) {
        await tester.runAsync(() => captureDir.create(recursive: true));
      }

      final originalShadows = debugDisableShadows;
      if (captureDir != null) {
        debugDisableShadows = false;
      }
      addTearDown(() => debugDisableShadows = originalShadows);

      final captured = <String>[];
      final matrix = [
        (
          'waiting',
          const Size(640, 460),
          Brightness.light,
          false,
          1.0,
          'qq_signin_waiting_640x460_light.png',
        ),
        (
          'waiting',
          const Size(640, 460),
          Brightness.dark,
          true,
          1.15,
          'qq_signin_waiting_640x460_dark_scaled.png',
        ),
        (
          'waiting',
          const Size(1100, 740),
          Brightness.light,
          false,
          1.0,
          'qq_signin_waiting_1100x740_light.png',
        ),
        (
          'phone_timeout',
          const Size(640, 460),
          Brightness.light,
          false,
          1.0,
          'qq_signin_phone_timeout_640x460_light.png',
        ),
        (
          'profile_timeout',
          const Size(640, 460),
          Brightness.dark,
          false,
          1.0,
          'qq_signin_profile_timeout_640x460_dark.png',
        ),
        (
          'profile_missing',
          const Size(1100, 740),
          Brightness.light,
          false,
          1.0,
          'qq_profile_missing_1100x740_light.png',
        ),
        (
          'profile_missing',
          const Size(640, 460),
          Brightness.dark,
          true,
          1.15,
          'qq_profile_missing_640x460_dark.png',
        ),
        (
          'closed',
          const Size(640, 460),
          Brightness.dark,
          false,
          1.0,
          'qq_signin_closed_640x460_dark.png',
        ),
        (
          'signed_in',
          const Size(640, 460),
          Brightness.light,
          false,
          1.0,
          'qq_signin_connected_640x460_light.png',
        ),
        (
          'signed_in',
          const Size(1100, 740),
          Brightness.dark,
          true,
          1.0,
          'qq_signin_connected_1100x740_dark.png',
        ),
        (
          'signed_in',
          const Size(1100, 740),
          Brightness.light,
          false,
          1.0,
          'qq_signin_connected_1100x740_light.png',
        ),
      ];

      for (final (stage, size, brightness, reduced, textScale, filename)
          in matrix) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        Completer<Object?>? pendingSignIn;

        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            if (method == 'qqWebSignIn') {
              if (stage == 'profile_missing') {
                throw PlatformException(
                  code: 'timeout',
                  message: '已返回 QQ 音乐，官网本人资料缺少核验字段',
                );
              }
              if (stage == 'phone_timeout' || stage == 'profile_timeout') {
                throw PlatformException(
                  code: 'timeout',
                  message: stage == 'phone_timeout'
                      ? '等待手机 QQ 登录超时，请重新扫码'
                      : 'QQ 音乐本人资料加载超时，请重试',
                );
              }
              if (stage == 'closed') {
                throw PlatformException(
                  code: 'web_closed',
                  message: '官网窗口已关闭，请重新打开后同步',
                );
              }
              if (stage == 'signed_in') {
                return _qqWebPayload(
                  name: '星岚QQ听众',
                  showsFavorites: true,
                  playlists: [
                    _webItem(_qqPlaylist1, '深夜自建歌单', '24 首'),
                    _webItem(_qqPlaylist2, '雨天轻音乐', '16 首'),
                  ],
                  tracks: [_webItem(_qqTrack1, '晴空漫游', '海边乐队')],
                );
              }
              pendingSignIn = Completer<Object?>();
              return pendingSignIn!.future;
            }
            return null;
          },
          qrProviders: _reviewProviders(),
        );
        await controller.load();
        await controller.install(AccountPlatform.qq);
        await controller.setEnabled(AccountPlatform.qq, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            textScale: textScale,
            boundaryKey: boundaryKey,
            child: AccountPage(
              controller: controller,
              onOpenFavorites: () {},
              onOpenPlaylists: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('account-qq-window-signin')),
        );
        await tester.pump();
        if (stage == 'waiting') {
          await tester.pump(const Duration(milliseconds: 220));
          expect(
            find.byKey(const ValueKey('qq-signin-dialog')),
            findsOneWidget,
          );
        } else {
          await tester.pumpAndSettle();
        }

        if (stage == 'signed_in') {
          expect(
            find.byKey(const ValueKey('qq-signin-success-banner')),
            findsOneWidget,
          );
        } else if (stage == 'closed') {
          expect(find.text('官方 QQ 扫码窗口已关闭'), findsOneWidget);
        } else if (stage == 'profile_missing') {
          expect(find.text('QQ 音乐账号资料不完整'), findsOneWidget);
          expect(find.text('重开官方窗口').hitTestable(), findsOneWidget);
        } else if (stage.endsWith('_timeout')) {
          expect(
            find.text(
              stage == 'phone_timeout' ? '等待手机 QQ 确认超时' : 'QQ 音乐账号核验未完成',
            ),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('qq-signin-retry-button')).hitTestable(),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('qq-signin-switch-direct')).hitTestable(),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);

        await _capture(tester, captureDir, boundaryKey, filename);
        if (captureDir != null) captured.add(filename);

        if (stage != 'signed_in') {
          await tester.tap(
            find.byKey(const ValueKey('qq-signin-close-button')),
          );
          await tester.pumpAndSettle();
        }
        controller.dispose();
      }

      if (captureDir != null) {
        for (final filename in captured) {
          final file = File(p.join(captureDir.path, filename));
          expect(file.existsSync(), isTrue);
          expect(file.lengthSync(), greaterThan(2048));
        }
      }
    },
  );
}
