import 'dart:async';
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
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/desktop_lyrics.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/plugin_hub.dart';
import 'package:xl_music/src/sources.dart';

const _syntheticSodaQrUrl = 'https://example.com/xlmusic-soda-test';
const _syntheticSecurityNotice =
    '检测到当前账号需要额外安全验证，请先在已登录的抖音 App 中完成安全校验后重新扫码，XLMusic 不会自动跳过安全验证。';

String? _resolvedSodaReviewDir() {
  final dir = Platform.environment['XL_SODA_REVIEW_DIR']?.trim();
  if (dir != null && dir.isNotEmpty) return dir;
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
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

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
  GlobalKey? boundaryKey,
}) {
  Widget app = MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: musicTheme(brightness),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(disableAnimations: disableAnimations),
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

Future<void> _captureBoundary(
  WidgetTester tester,
  GlobalKey boundaryKey,
  Directory captureDir,
  String filename,
) async {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final reviewDir = _resolvedSodaReviewDir();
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
    'Soda preserves original client-only no-open-login UI when no QR provider is injected',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var openClientCount = 0;
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          if (method == 'openSodaClient') {
            openClientCount++;
          }
          return null;
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('account-quick-qr-soda')), findsNothing);

      final sodaCard = find.byKey(const ValueKey('account-card-soda'));
      await tester.scrollUntilVisible(
        sodaCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('account-qr-entry-soda')), findsNothing);
      expect(
        find.descendant(of: sodaCard, matching: find.text('安装')),
        findsOneWidget,
      );

      await _tapVisible(
        tester,
        find.descendant(of: sodaCard, matching: find.text('安装')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('安装插件'));
      await tester.pumpAndSettle();

      await _tapVisible(
        tester,
        find.descendant(of: sodaCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: sodaCard, matching: find.text('仅本机客户端')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('登录：仅在客户端')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sodaCard,
          matching: find.textContaining('当前版本不支持扫码登录'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('account-soda-open-client')),
        findsOneWidget,
      );

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-soda-open-client')),
      );
      await tester.pumpAndSettle();
      expect(openClientCount, 1);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);
    },
  );

  testWidgets(
    'Soda QR full flow: top quick entry, install-and-scan consent, official Douyin QR dialog, authorized nickname, read-only paginated playlists, independent desktop client helper, and logout',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var startCount = 0;
      var pollCount = 0;
      var openClientCount = 0;
      String? storedSecret;
      final startedMethods = <String>[];
      final pollSteps = <Completer<QrPoll>>[];
      Future<Object?> Function() onOpenSoda = () async {
        openClientCount++;
        return null;
      };

      final sodaProvider = _MockQrProvider(
        methods: const {'douyin': '抖音扫码'},
        hosts: const ['api.qishui.com'],
        onStart: (method, op) async {
          startCount++;
          startedMethods.add(method);
          return const QrChallenge(
            session: 'soda-demo-session-1',
            data: _syntheticSodaQrUrl,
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
            const AccountProfile('soda-demo-1001', '合成汽水听众'),
        onPage: (credential, playlistId, offset, limit, op) async {
          if (playlistId == null) {
            if (offset == 0) {
              return accounts.AccountPage(const [
                AccountItem('soda-pl-1', '清晨汽水', '12 首'),
              ], 20);
            }
            return accounts.AccountPage(const [
              AccountItem('soda-pl-2', '午后气泡', '7 首'),
            ], null);
          }
          if (offset == 0) {
            return accounts.AccountPage(const [
              AccountItem('soda-tr-1', '合成浪花', '演示乐队'),
            ], 20);
          }
          return accounts.AccountPage(const [
            AccountItem('soda-tr-2', '夏夜回声', '演示乐队'),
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
            case 'openSodaClient':
              return onOpenSoda();
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.soda: sodaProvider},
      );
      await controller.load();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // 1. Top quick entry is visible immediately without scrolling and performs zero network calls.
      final quickSoda = find.byKey(const ValueKey('account-quick-qr-soda'));
      expect(quickSoda, findsOneWidget);
      expect(startCount, 0);

      // 2. Scroll to Soda platform card: shows 安装并扫码, never shows stale 仅本机客户端 / 不读取歌单 copy.
      final sodaCard = find.byKey(const ValueKey('account-card-soda'));
      await tester.scrollUntilVisible(
        sodaCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('account-qr-entry-soda')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('安装并扫码')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('仅本机客户端')),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.textContaining('不读取歌单')),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.textContaining('不读取账号')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('account-soda-open-client')),
        findsNothing,
      );

      // 3. Open consent from card 安装并扫码: verify official Douyin wording & api.qishui.com host, then cancel.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qr-entry-soda')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('account-qr-consent-soda')),
        findsOneWidget,
      );
      expect(find.textContaining('官方抖音 App'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('account-qr-consent-soda')),
          matching: find.textContaining('喜欢的歌曲、个人歌单和推荐歌单'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('account-qr-consent-soda')),
          matching: find.image(AssetImage(AccountPlatform.soda.iconAsset)),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('只读'), findsWidgets);
      expect(find.text('api.qishui.com'), findsOneWidget);
      expect(find.textContaining('汽水 App'), findsNothing);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.soda).installed, isFalse);
      expect(startCount, 0);

      // 4. Confirm 1-click install & scan via consent dialog -> opens Douyin QR dialog.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qr-entry-soda')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('account-qr-consent-confirm')),
      );
      await tester.pumpAndSettle();

      expect(controller.state(AccountPlatform.soda).installed, isTrue);
      expect(controller.state(AccountPlatform.soda).enabled, isTrue);
      expect(startCount, 1);
      expect(startedMethods, ['douyin']);

      expect(
        find.byKey(const ValueKey('qr-login-dialog-soda')),
        findsOneWidget,
      );
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('汽水音乐扫码登录'), findsOneWidget);
      expect(find.textContaining('抖音扫码'), findsWidgets);
      expect(find.text('请使用已登录的抖音 App 扫一扫'), findsOneWidget);
      expect(find.textContaining('汽水音乐 App 扫一扫'), findsNothing);
      expect(find.textContaining('汽水 App'), findsNothing);

      // 5. Transition to scanned -> confirms Douyin App prompt.
      await tester.pump(const Duration(milliseconds: 30));
      expect(pollCount, 1);
      pollSteps.last.complete(const QrPoll(QrPhase.scanned));
      await tester.pumpAndSettle();
      expect(find.text('已扫码，请在抖音 App 上确认'), findsOneWidget);

      // 6. Transition to confirmed -> closes dialog, displays nickname & read-only playlists.
      await tester.pump(const Duration(milliseconds: 30));
      expect(pollCount, 2);
      pollSteps.last.complete(
        const QrPoll(QrPhase.confirmed, credential: 'soda-demo-cred-1'),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('qr-login-dialog-soda')), findsNothing);
      expect(controller.state(AccountPlatform.soda).authorized, isTrue);

      await tester.scrollUntilVisible(
        sodaCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: sodaCard, matching: find.text('已授权')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('仅本机客户端')),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.textContaining('合成汽水听众')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sodaCard,
          matching: find.textContaining('请用抖音 App 扫码'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('个人歌单、喜欢与推荐歌单')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.textContaining('相互独立')),
        findsWidgets,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('清晨汽水')),
        findsOneWidget,
      );

      // Paginate playlists & tracks read-only.
      await _tapVisible(
        tester,
        find.descendant(of: sodaCard, matching: find.text('加载更多歌单')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: sodaCard, matching: find.text('午后气泡')),
        findsOneWidget,
      );

      await _tapVisible(
        tester,
        find.descendant(of: sodaCard, matching: find.text('清晨汽水')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: sodaCard, matching: find.text('合成浪花')),
        findsOneWidget,
      );

      await _tapVisible(
        tester,
        find.descendant(of: sodaCard, matching: find.text('加载更多曲目')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: sodaCard, matching: find.text('夏夜回声')),
        findsOneWidget,
      );

      // Strictly read-only: NO playback controls and NO website button.
      expect(
        find.descendant(
          of: sodaCard,
          matching: find.byIcon(Icons.play_arrow_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('暂停')),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('打开官网')),
        findsNothing,
      );

      // 7. Official desktop client helper remains available and explicitly independent.
      final openClientBtn = find.byKey(
        const ValueKey('account-soda-open-client'),
      );
      expect(openClientBtn, findsOneWidget);
      await _tapVisible(tester, openClientBtn);
      await tester.pumpAndSettle();
      expect(openClientCount, 1);
      expect(controller.state(AccountPlatform.soda).authorized, isTrue);

      // Desktop client error still shows inline Chinese error cleanly.
      onOpenSoda = () => Future<Object?>.error(
        PlatformException(code: 'not_found', message: '未在本机找到汽水音乐官方客户端'),
      );
      await _tapVisible(tester, openClientBtn);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: sodaCard, matching: find.text('未在本机找到汽水音乐官方客户端')),
        findsOneWidget,
      );

      // 8. Logout cleans profile, playlists, and credentials while keeping independent client helper.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qr-logout-soda')),
      );
      await tester.pumpAndSettle();

      expect(controller.state(AccountPlatform.soda).authorized, isFalse);
      expect(storedSecret, isNull);
      expect(
        find.descendant(of: sodaCard, matching: find.textContaining('合成汽水听众')),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('清晨汽水')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('account-qr-login-soda')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('抖音扫码登录')),
        findsOneWidget,
      );
      expect(openClientBtn, findsOneWidget);

      // Opening official desktop client while signed out never flips XLMusic into authorized state.
      onOpenSoda = () async {
        openClientCount++;
        return null;
      };
      await _tapVisible(tester, openClientBtn);
      await tester.pumpAndSettle();
      expect(openClientCount, 2);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);
      expect(
        find.descendant(of: sodaCard, matching: find.text('已授权')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Soda security verification prompt renders verbatim without implying login, and dialog exit cancels cleanly with stale-reply isolation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var startCount = 0;
      var returnSecurityChallenge = true;
      final cancelledAttempts = <int>{};
      Completer<QrPoll>? pendingPoll;
      Completer<void>? secretWriteGate;
      String? storedSecret;

      final sodaProvider = _MockQrProvider(
        methods: const {'douyin': '抖音扫码'},
        hosts: const ['api.qishui.com'],
        onStart: (method, op) async {
          final index = startCount++;
          op.onCancel(() => cancelledAttempts.add(index));
          return QrChallenge(
            session: 'soda-sec-$index',
            data: '$_syntheticSodaQrUrl?attempt=$index',
            ttl: const Duration(minutes: 2),
            interval: const Duration(milliseconds: 20),
          );
        },
        onPoll: (challenge, op) {
          if (returnSecurityChallenge) {
            returnSecurityChallenge = false;
            return Future.value(
              const QrPoll(QrPhase.failed, message: _syntheticSecurityNotice),
            );
          }
          final c = Completer<QrPoll>();
          pendingPoll = c;
          return op.wait(c.future);
        },
        onProfile: (credential, op) async =>
            const AccountProfile('soda-race', '竞态演示用户'),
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
        qrProviders: {AccountPlatform.soda: sodaProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.soda);
      await controller.setEnabled(AccountPlatform.soda, true);
      addTearDown(controller.dispose);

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

      // 1. Trigger extra security verification -> verbatim Chinese notice, never implies login.
      bool? firstResult;
      final firstFuture = showAccountQrLoginDialog(
        secondaryContext,
        controller: controller,
        platform: AccountPlatform.soda,
      ).then((v) => firstResult = v);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      expect(firstResult, isNull);
      expect(
        find.byKey(const ValueKey('qr-login-dialog-soda')),
        findsOneWidget,
      );
      expect(find.text('需要额外安全验证（未登录）'), findsOneWidget);
      expect(find.text(_syntheticSecurityNotice), findsOneWidget);
      expect(find.text('登录成功'), findsNothing);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);
      expect(tester.takeException(), isNull);

      // 2. Retry into waiting, reach secretWrite, dismiss via Esc -> late secretWrite ignored & no double-pop.
      secretWriteGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      final attemptIndex = startCount - 1;
      await tester.pump(const Duration(milliseconds: 30));
      pendingPoll!.complete(
        const QrPoll(QrPhase.confirmed, credential: 'late-soda-cred'),
      );
      await tester.pump();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(cancelledAttempts, contains(attemptIndex));
      expect(controller.qrLogin(AccountPlatform.soda), isNull);

      secretWriteGate.complete();
      secretWriteGate = null;
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();
      await firstFuture;

      expect(firstResult, isFalse);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);
      expect(find.text('secondary-host-route'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. Closing dialog and immediately opening a second dialog before old dispose never cancels the new dialog.
      bool? oldResult;
      final oldFuture = showAccountQrLoginDialog(
        secondaryContext,
        controller: controller,
        platform: AccountPlatform.soda,
      ).then((v) => oldResult = v);
      await tester.pumpAndSettle();
      final oldAttempt = startCount - 1;

      await tester.tap(find.byKey(const ValueKey('qr-close-button')));
      await tester.pump();
      expect(cancelledAttempts, contains(oldAttempt));

      bool? newResult;
      final newFuture = showAccountQrLoginDialog(
        secondaryContext,
        controller: controller,
        platform: AccountPlatform.soda,
      ).then((v) => newResult = v);
      await tester.pump(const Duration(milliseconds: 20));
      final newAttempt = startCount - 1;
      expect(newAttempt, greaterThan(oldAttempt));

      await tester.pumpAndSettle();
      await oldFuture;
      expect(oldResult, isFalse);
      expect(cancelledAttempts, isNot(contains(newAttempt)));
      expect(controller.qrLogin(AccountPlatform.soda), isNotNull);
      expect(controller.qrLogin(AccountPlatform.soda)!.phase, QrPhase.waiting);

      await tester.tap(find.byKey(const ValueKey('qr-close-button')));
      await tester.pumpAndSettle();
      await newFuture;
      expect(newResult, isFalse);
      expect(cancelledAttempts, contains(newAttempt));
      expect(find.text('secondary-host-route'), findsOneWidget);
    },
  );

  testWidgets(
    '4 quick QR entries, Soda QR dialog, security prompt, and authorized read-only card render cleanly across 640x460 and 1100x740 in Day/Night and write offscreen review PNGs when enabled',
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

      final capturedFiles = <String>[];

      _MockQrProvider demoProvider(
        Map<String, String> methods,
        List<String> hosts, {
        Future<QrPoll> Function(QrChallenge, AccountOperation)? onPoll,
        List<AccountItem> playlists = const [],
        List<AccountItem> tracks = const [],
        String profileName = '合成汽水听众',
      }) => _MockQrProvider(
        methods: methods,
        hosts: hosts,
        onStart: (method, op) async => const QrChallenge(
          session: 'soda-review-demo',
          data: _syntheticSodaQrUrl,
          ttl: Duration(minutes: 2),
          interval: Duration(seconds: 60),
        ),
        onPoll:
            onPoll ?? (challenge, op) => op.wait(Completer<QrPoll>().future),
        onProfile: (credential, op) async =>
            AccountProfile('soda-review-1', profileName),
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(playlistId == null ? playlists : tracks, null),
      );

      // A. PluginHub -> 平台账号 with all 4 QR quick entries across 640x460 & 1100x740, Day & Night.
      final hubConfigs = [
        (
          const Size(640, 460),
          Brightness.light,
          false,
          'soda_hub_4quick_640x460_light.png',
        ),
        (
          const Size(640, 460),
          Brightness.dark,
          true,
          'soda_hub_4quick_640x460_dark.png',
        ),
        (
          const Size(1100, 740),
          Brightness.light,
          false,
          'soda_hub_4quick_1100x740_light.png',
        ),
        (
          const Size(1100, 740),
          Brightness.dark,
          true,
          'soda_hub_4quick_1100x740_dark.png',
        ),
      ];

      for (final (size, brightness, reduced, filename) in hubConfigs) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tempDir = Directory.systemTemp.createTempSync(
          'xl-soda-hub-review-',
        );
        final deck = _ReviewDeck();
        late LyricsController lyrics;
        late DesktopLyricsController desktop;
        await tester.runAsync(() async {
          lyrics = LyricsController(
            deck,
            root: tempDir,
            providers: const [
              _OfflineLyricProvider(LyricSource.netease, {'music.163.com'}),
              _OfflineLyricProvider(LyricSource.qq, {'c.y.qq.com'}),
              _OfflineLyricProvider(LyricSource.kugou, {'lyrics.kugou.com'}),
              _OfflineLyricProvider(LyricSource.soda, {'api.qishui.com'}),
            ],
            debounce: Duration.zero,
          );
          await lyrics.initialized;
          desktop = DesktopLyricsController(
            tempDir,
            deck,
            lyrics,
            helperPath: p.join(tempDir.path, 'missing-xl-lyrics-desktop'),
          );
          await desktop.load();
        });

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
              const {'douyin': '抖音扫码'},
              const ['api.qishui.com'],
            ),
          },
        );
        await hubAccounts.load();
        await hubAccounts.install(AccountPlatform.soda);
        await hubAccounts.setEnabled(AccountPlatform.soda, true);

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                size.width < 700 ? 14 : 24,
                size.width < 700 ? 12 : 20,
                size.width < 700 ? 14 : 24,
                14,
              ),
              child: PluginHub(
                store: SourceStore(tempDir),
                deck: deck,
                lyrics: lyrics,
                desktop: desktop,
                accounts: hubAccounts,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.tap(find.text('平台账号'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('account-quick-qr-netease')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('account-quick-qr-qq')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('account-quick-qr-kugou')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('account-quick-qr-soda')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        if (captureDir != null) {
          await _captureBoundary(tester, boundaryKey, captureDir, filename);
          capturedFiles.add(filename);
        }

        await tester.pumpWidget(const SizedBox.shrink());
        hubAccounts.dispose();
        desktop.dispose();
        lyrics.dispose();
        deck.dispose();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      }

      // B. Soda Douyin QR waiting dialog across 640x460 & 1100x740, Day & Night.
      final dialogConfigs = [
        (
          const Size(640, 460),
          Brightness.light,
          false,
          'soda_qr_waiting_640x460_light.png',
        ),
        (
          const Size(640, 460),
          Brightness.dark,
          true,
          'soda_qr_waiting_640x460_dark.png',
        ),
        (
          const Size(1100, 740),
          Brightness.light,
          false,
          'soda_qr_waiting_1100x740_light.png',
        ),
        (
          const Size(1100, 740),
          Brightness.dark,
          true,
          'soda_qr_waiting_1100x740_dark.png',
        ),
      ];

      for (final (size, brightness, reduced, filename) in dialogConfigs) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async => null,
          qrProviders: {
            AccountPlatform.soda: demoProvider(
              const {'douyin': '抖音扫码'},
              const ['api.qishui.com'],
            ),
          },
        );
        await controller.load();
        await controller.install(AccountPlatform.soda);
        await controller.setEnabled(AccountPlatform.soda, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('account-quick-qr-soda')));
        await tester.pumpAndSettle();

        expect(find.byType(QrImageView), findsOneWidget);
        expect(find.text('请使用已登录的抖音 App 扫一扫'), findsOneWidget);
        final qrBox = find.byKey(const ValueKey('qr-code-box-soda'));
        final rect = tester.getRect(qrBox);
        expect((rect.width - rect.height).abs(), lessThan(0.5));
        expect(tester.takeException(), isNull);

        if (captureDir != null) {
          await _captureBoundary(tester, boundaryKey, captureDir, filename);
          capturedFiles.add(filename);
        }

        await tester.tap(find.byKey(const ValueKey('qr-close-button')));
        await tester.pumpAndSettle();
        controller.dispose();
      }

      // C. Extra security verification verbatim Chinese notice at 640x460 light.
      {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(640, 460);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async => null,
          qrProviders: {
            AccountPlatform.soda: _MockQrProvider(
              methods: const {'douyin': '抖音扫码'},
              hosts: const ['api.qishui.com'],
              onStart: (method, op) async => const QrChallenge(
                session: 'soda-sec-review',
                data: _syntheticSodaQrUrl,
                ttl: Duration(minutes: 2),
                interval: Duration(milliseconds: 20),
              ),
              onPoll: (challenge, op) async => const QrPoll(
                QrPhase.failed,
                message: _syntheticSecurityNotice,
              ),
              onProfile: (credential, op) async =>
                  const AccountProfile('soda-review-1', '合成汽水听众'),
              onPage: (credential, playlistId, offset, limit, op) async =>
                  accounts.AccountPage(const [], null),
            ),
          },
        );
        await controller.load();
        await controller.install(AccountPlatform.soda);
        await controller.setEnabled(AccountPlatform.soda, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: Brightness.light,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('account-quick-qr-soda')));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pumpAndSettle();

        expect(find.text('需要额外安全验证（未登录）'), findsOneWidget);
        expect(find.text(_syntheticSecurityNotice), findsOneWidget);
        expect(tester.takeException(), isNull);

        if (captureDir != null) {
          const filename = 'soda_qr_security_640x460_light.png';
          await _captureBoundary(tester, boundaryKey, captureDir, filename);
          capturedFiles.add(filename);
        }

        await tester.tap(find.byKey(const ValueKey('qr-close-button')));
        await tester.pumpAndSettle();
        controller.dispose();
      }

      // D. Authorized Soda card with nickname, read-only playlists/tracks, and independent desktop client button (Day & Night).
      for (final (brightness, filename) in [
        (Brightness.light, 'soda_card_authorized_1100x740_light.png'),
        (Brightness.dark, 'soda_card_authorized_1100x740_dark.png'),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1100, 740);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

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
            AccountPlatform.soda: _MockQrProvider(
              methods: const {'douyin': '抖音扫码'},
              hosts: const ['api.qishui.com'],
              onStart: (method, op) async => const QrChallenge(
                session: 'soda-auth-review',
                data: _syntheticSodaQrUrl,
                ttl: Duration(minutes: 2),
                interval: Duration(milliseconds: 20),
              ),
              onPoll: (challenge, op) async => const QrPoll(
                QrPhase.confirmed,
                credential: 'soda-review-cred',
              ),
              onProfile: (credential, op) async =>
                  const AccountProfile('soda-demo-1001', '合成汽水听众'),
              onPage: (credential, playlistId, offset, limit, op) async {
                if (playlistId == null) {
                  return accounts.AccountPage(const [
                    AccountItem('soda-pl-1', '清晨汽水', '12 首'),
                    AccountItem('soda-pl-2', '晚风气泡', '8 首'),
                  ], null);
                }
                return accounts.AccountPage(const [
                  AccountItem('soda-tr-1', '合成浪花', '演示乐队'),
                  AccountItem('soda-tr-2', '夏夜回声', '演示乐队'),
                ], null);
              },
            ),
          },
        );
        await controller.load();
        await controller.install(AccountPlatform.soda);
        await controller.setEnabled(AccountPlatform.soda, true);
        final loginFuture = controller.startQrLogin(
          AccountPlatform.soda,
          method: 'douyin',
        );
        await tester.pump(const Duration(milliseconds: 30));
        await loginFuture;

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        final sodaCard = find.byKey(const ValueKey('account-card-soda'));
        await tester.scrollUntilVisible(
          sodaCard,
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        await _tapVisible(
          tester,
          find.byKey(const ValueKey('account-library-toggle-soda')),
        );
        await tester.pumpAndSettle();

        await _tapVisible(
          tester,
          find.descendant(of: sodaCard, matching: find.text('清晨汽水')),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: sodaCard,
            matching: find.textContaining('合成汽水听众'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sodaCard, matching: find.text('合成浪花')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('account-soda-open-client')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sodaCard,
            matching: find.byIcon(Icons.play_arrow_rounded),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        if (captureDir != null) {
          await _captureBoundary(tester, boundaryKey, captureDir, filename);
          capturedFiles.add(filename);
        }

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
    'Soda QR manual same-QR check flow: waiting -> checking -> poll count -> retry -> scanned -> verifying/saving -> close -> top quick entry & success banner playlist state',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var now = DateTime(2026, 12, 18, 9, 0, 0);
      var startCount = 0;
      final polledSessions = <Object>[];
      final pollCompleters = <Completer<QrPoll>>[];
      Completer<AccountProfile>? profileCompleter;
      Completer<void>? secretWriteCompleter;
      Completer<accounts.AccountPage>? playlistsCompleter;
      String? storedSecret;

      final sodaProvider = _MockQrProvider(
        methods: const {'douyin': '抖音扫码'},
        hosts: const ['api.qishui.com'],
        onStart: (method, op) async {
          startCount++;
          return QrChallenge(
            session: 'soda-same-code-$startCount',
            data: '$_syntheticSodaQrUrl?same=$startCount',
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
        qrProviders: {AccountPlatform.soda: sodaProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.soda);
      await controller.setEnabled(AccountPlatform.soda, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // Open Soda QR dialog from top quick entry.
      await tester.tap(find.byKey(const ValueKey('account-quick-qr-soda')));
      await tester.pumpAndSettle();
      expect(startCount, 1);
      expect(polledSessions, isEmpty);

      // Waiting before first check: explicit live badge, primary check button, secondary refresh, cancel.
      expect(find.text('等待扫码'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-check-button')), findsOneWidget);
      expect(find.text('我已确认，检查结果'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-refresh-button')), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-cancel-button')), findsOneWidget);

      // 1. Tap primary check button -> checks SAME QR without refreshing.
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      expect(polledSessions, ['soda-same-code-1']);
      expect(find.text('正在首次检查扫码状态…'), findsOneWidget);
      expect(find.text('正在检查结果…'), findsOneWidget);

      // First poll returns waiting -> pollCount becomes 1 and shows immediate feedback.
      pollCompleters.last.complete(const QrPoll(QrPhase.waiting));
      await tester.pumpAndSettle();
      expect(find.text('刚已检查原码（已查 1 次）· 暂未收到扫码'), findsOneWidget);
      expect(find.text('我已确认，检查结果'), findsOneWidget);

      // 2. Manual check triggers transient network failure -> enters retrying (not security prompt, same QR).
      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      expect(polledSessions.length, 2);
      pollCompleters.last.completeError(
        const AccountException(AccountErrorCode.network, '网络临时波动'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('网络临时波动'), findsWidgets);
      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(startCount, 1);

      // 3. Manual check via F5 shortcut -> returns scanned on SAME QR.
      now = now.add(const Duration(seconds: 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      expect(polledSessions.length, 3);
      expect(find.text('正在重试检查…'), findsOneWidget);
      pollCompleters.last.complete(const QrPoll(QrPhase.scanned));
      await tester.pumpAndSettle();
      expect(find.text('已扫码，请在抖音 App 上确认'), findsOneWidget);
      expect(find.text('已扫码 · 等待手机确认'), findsOneWidget);
      expect(find.text('我已确认，检查结果'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-refresh-button')), findsOneWidget);

      // 4. Manual check after phone confirmation -> confirmed -> verifying profile -> saving keychain -> auto-close.
      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('qr-check-button')));
      await tester.pump();
      await tester.pump();
      expect(startCount, 1);
      expect(polledSessions.every((s) => s == 'soda-same-code-1'), isTrue);
      pollCompleters.last.complete(
        const QrPoll(QrPhase.confirmed, credential: 'soda-demo-cred-same'),
      );
      await tester.pump();
      await tester.pump();

      // Verifying profile phase.
      expect(find.text('正在核验登录…'), findsOneWidget);
      expect(find.textContaining('核验账号'), findsWidgets);

      // Complete profile -> transitions to saving keychain progress using view.message.
      profileCompleter!.complete(const AccountProfile('soda-u-77', '合成汽水听众'));
      await tester.pump();
      await tester.pump();
      expect(find.text('正在保存登录凭据…'), findsOneWidget);
      expect(find.text('正在保存登录凭据到 macOS 钥匙串'), findsOneWidget);

      // Complete secretWrite -> dialog closes & top quick entry + top success banner immediately show loading playlists.
      secretWriteCompleter!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const ValueKey('qr-login-dialog-soda')), findsNothing);
      expect(controller.state(AccountPlatform.soda).authorized, isTrue);

      final quickSoda = find.byKey(const ValueKey('account-quick-qr-soda'));
      final banner = find.byKey(
        const ValueKey('account-qr-success-banner-soda'),
      );
      expect(quickSoda, findsOneWidget);
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: quickSoda,
          matching: find.textContaining('合成汽水听众 · 读取歌单…'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.text('已登录「汽水音乐」· 合成汽水听众')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: banner, matching: find.text('正在读取个人歌单…')),
        findsOneWidget,
      );

      // Finish loading playlists -> top quick entry & success banner update immediately without scrolling.
      playlistsCompleter!.complete(
        accounts.AccountPage(const [
          AccountItem('pl-s1', '清晨汽水', '12 首'),
          AccountItem('pl-s2', '晚风气泡', '8 首'),
        ], null),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: quickSoda,
          matching: find.textContaining('合成汽水听众 · 2 个歌单'),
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
      expect(
        find.byKey(const ValueKey('account-notice-jump-soda')),
        findsOneWidget,
      );

      // Tap "查看个人歌单" in top banner -> scrolls to Soda card and shows profile badge & playlists.
      await tester.tap(find.byKey(const ValueKey('account-notice-jump-soda')));
      await tester.pumpAndSettle();

      final sodaCard = find.byKey(const ValueKey('account-card-soda'));
      expect(
        find.descendant(of: sodaCard, matching: find.text('已读取 2 个歌单')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('清晨汽水')),
        findsOneWidget,
      );

      // Logout clears top success banner and resets top quick entry.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-qr-logout-soda')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('account-qr-success-banner-soda')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Non-security verification failures do not misreport security verification, sensitive raw errors are sanitized, timeouts show expired/timeout truthfully, and occluded-route completion auto-closes once uncovered',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var mode = 'verify_network_fail';
      Completer<void>? secretWriteGate;
      String? storedSecret;

      final sodaProvider = _MockQrProvider(
        methods: const {'douyin': '抖音扫码'},
        hosts: const ['api.qishui.com'],
        onStart: (method, op) async => QrChallenge(
          session: 'soda-err-$mode',
          data: '$_syntheticSodaQrUrl?mode=$mode',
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
                credential: 'cred-demo-ok',
              );
            case 'sensitive_fail':
              return const QrPoll(
                QrPhase.failed,
                message: 'HttpException: 502 cookie=sid_tt=TOPSECRET_COOKIE_999; token=SECRET_TOK https://api.qishui.com/check?ticket=12345',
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
              '账号资料读取失败，请重试',
            );
          }
          return const AccountProfile('soda-late-1', '路由迟到用户');
        },
        onPage: (credential, playlistId, offset, limit, op) async =>
            accounts.AccountPage(const [
              AccountItem('late-pl-1', '迟到成功歌单', '3 首'),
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
        qrProviders: {AccountPlatform.soda: sodaProvider},
      );
      await controller.load();
      await controller.install(AccountPlatform.soda);
      await controller.setEnabled(AccountPlatform.soda, true);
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

      // 1. Account verification network error containing "验证" MUST NOT show "需要额外安全验证".
      await tester.tap(find.byKey(const ValueKey('account-quick-qr-soda')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(find.text('网络异常，未完成登录'), findsOneWidget);
      expect(find.textContaining('无法验证音乐平台账号'), findsOneWidget);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);

      // 2. Non-network verification error containing "验证" MUST NOT show "需要额外安全验证".
      mode = 'verify_auth_fail';
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(find.text('扫码登录未完成'), findsOneWidget);
      expect(find.text('核验未通过 · 未登录'), findsOneWidget);
      expect(find.textContaining('无法验证音乐平台账号'), findsOneWidget);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);

      // 3. Raw exception & sensitive credentials MUST be sanitized out of UI.
      mode = 'sensitive_fail';
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pumpAndSettle();

      expect(find.textContaining('TOPSECRET_COOKIE_999'), findsNothing);
      expect(find.textContaining('SECRET_TOK'), findsNothing);
      expect(find.textContaining('ticket=12345'), findsNothing);
      expect(find.textContaining('HttpException'), findsNothing);
      expect(find.text('需要额外安全验证（未登录）'), findsNothing);
      expect(find.text('登录状态核验异常，请重试'), findsOneWidget);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);

      // 4. TTL expiration shows expired state truthfully without claiming login.
      mode = 'ttl_expire';
      await tester.tap(find.byKey(const ValueKey('qr-retry-button')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();

      expect(find.text('二维码已过期'), findsOneWidget);
      expect(find.textContaining('已超时失效'), findsOneWidget);
      expect(find.byKey(const ValueKey('qr-refresh-button')), findsOneWidget);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);

      // 5. Route-occluded completion: push an overlay route while saving, complete login,
      //    verify overlay is NOT popped, then pop overlay -> QR dialog auto-closes & top banner shows success.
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
            key: const ValueKey('temp-overlay-route'),
            title: const Text('临时覆盖路由'),
            actions: [
              TextButton(
                key: const ValueKey('close-temp-overlay'),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('关闭覆盖'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('temp-overlay-route')), findsOneWidget);

      // Finish saving while QR dialog is occluded.
      secretWriteGate.complete();
      secretWriteGate = null;
      await tester.pumpAndSettle();

      // Overlay route must remain intact (not accidentally popped by QR dialog).
      expect(find.byKey(const ValueKey('temp-overlay-route')), findsOneWidget);
      expect(controller.state(AccountPlatform.soda).authorized, isTrue);

      // Close overlay -> QR dialog automatically completes & closes, showing top success banner + playlist count!
      await tester.tap(find.byKey(const ValueKey('close-temp-overlay')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('temp-overlay-route')), findsNothing);
      expect(find.byKey(const ValueKey('qr-login-dialog-soda')), findsNothing);
      final banner = find.byKey(
        const ValueKey('account-qr-success-banner-soda'),
      );
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: banner,
          matching: find.textContaining('已登录「汽水音乐」· 路由迟到用户'),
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
    'QR status UX states and top success banner render cleanly across 640x460 and 1100x740 in Day/Night and reduced motion, writing offscreen review PNGs when enabled',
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

      final capturedFiles = <String>[];

      // 1. Waiting / Checked / Retrying / Scanned / Verifying-Saving / Non-security Verification Fail across 640x460 & 1100x740 Day/Night + Reduced Motion.
      final dialogScenarios = [
        (
          'waiting_fresh',
          const Size(640, 460),
          Brightness.light,
          false,
          'qr_ux_waiting_640x460_light.png',
        ),
        (
          'waiting_checked',
          const Size(640, 460),
          Brightness.dark,
          true,
          'qr_ux_checked_640x460_dark_reduced.png',
        ),
        (
          'retrying',
          const Size(1100, 740),
          Brightness.light,
          false,
          'qr_ux_retrying_1100x740_light.png',
        ),
        (
          'scanned',
          const Size(1100, 740),
          Brightness.dark,
          true,
          'qr_ux_scanned_1100x740_dark_reduced.png',
        ),
        (
          'verifying_saving',
          const Size(640, 460),
          Brightness.light,
          false,
          'qr_ux_saving_640x460_light.png',
        ),
        (
          'verify_fail',
          const Size(1100, 740),
          Brightness.light,
          false,
          'qr_ux_verify_fail_1100x740_light.png',
        ),
      ];

      for (final (scenario, size, brightness, reduced, filename)
          in dialogScenarios) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var pollStep = 0;
        final secretWriteGate = Completer<void>();
        final boundaryKey = GlobalKey();
        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            if (method == 'secretWrite' && scenario == 'verifying_saving') {
              await secretWriteGate.future;
            }
            return null;
          },
          qrProviders: {
            AccountPlatform.soda: _MockQrProvider(
              methods: const {'douyin': '抖音扫码'},
              hosts: const ['api.qishui.com'],
              onStart: (method, op) async => QrChallenge(
                session: 'ux-review-session',
                data: _syntheticSodaQrUrl,
                ttl: const Duration(minutes: 2),
                interval: scenario == 'waiting_fresh'
                    ? const Duration(seconds: 60)
                    : const Duration(milliseconds: 250),
              ),
              onPoll: (challenge, op) async {
                pollStep++;
                switch (scenario) {
                  case 'waiting_fresh':
                    return op.wait(Completer<QrPoll>().future);
                  case 'waiting_checked':
                    if (pollStep == 1) return const QrPoll(QrPhase.waiting);
                    return op.wait(Completer<QrPoll>().future);
                  case 'retrying':
                    if (pollStep == 1) {
                      throw const AccountException(
                        AccountErrorCode.network,
                        '网络临时波动',
                      );
                    }
                    return op.wait(Completer<QrPoll>().future);
                  case 'scanned':
                    if (pollStep == 1) return const QrPoll(QrPhase.scanned);
                    return op.wait(Completer<QrPoll>().future);
                  case 'verifying_saving':
                  case 'verify_fail':
                    return const QrPoll(
                      QrPhase.confirmed,
                      credential: 'ux-demo-cred',
                    );
                  default:
                    return op.wait(Completer<QrPoll>().future);
                }
              },
              onProfile: (credential, op) async {
                if (scenario == 'verify_fail') {
                  throw const AccountException(
                    AccountErrorCode.unauthorized,
                    '账号信息核验失败，请重新扫码',
                  );
                }
                return const AccountProfile('soda-ux-1', '合成汽水听众');
              },
              onPage: (credential, playlistId, offset, limit, op) async =>
                  accounts.AccountPage(const [], null),
            ),
          },
        );
        await controller.load();
        await controller.install(AccountPlatform.soda);
        await controller.setEnabled(AccountPlatform.soda, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('account-quick-qr-soda')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        if (scenario == 'waiting_fresh') {
          await tester.pumpAndSettle();
        } else {
          await tester.pump(const Duration(milliseconds: 280));
          await tester.pump(const Duration(milliseconds: 220));
        }

        expect(
          find.byKey(const ValueKey('qr-login-dialog-soda')),
          findsOneWidget,
        );
        if (scenario == 'verify_fail') {
          expect(find.text('需要额外安全验证（未登录）'), findsNothing);
          expect(find.text('扫码登录未完成'), findsOneWidget);
        } else if (scenario == 'verifying_saving') {
          expect(find.text('正在保存登录凭据到 macOS 钥匙串'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);

        if (captureDir != null) {
          await _captureBoundary(tester, boundaryKey, captureDir, filename);
          capturedFiles.add(filename);
        }

        await tester.tap(find.byKey(const ValueKey('qr-close-button')));
        if (!secretWriteGate.isCompleted) {
          secretWriteGate.complete();
        }
        await tester.pumpAndSettle();
        controller.dispose();
      }

      // 2. Top quick entry + top success banner with playlist count after Soda QR confirmation (640x460 light & 1100x740 dark reduced).
      for (final (size, brightness, reduced, filename) in [
        (
          const Size(640, 460),
          Brightness.light,
          false,
          'qr_ux_top_success_640x460_light.png',
        ),
        (
          const Size(1100, 740),
          Brightness.dark,
          true,
          'qr_ux_top_success_1100x740_dark_reduced.png',
        ),
      ]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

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
              methods: const {'app': '网易云音乐 App'},
              hosts: const ['music.163.com'],
              onStart: (m, op) async =>
                  const QrChallenge(session: 'ne-1', data: _syntheticSodaQrUrl),
              onPoll: (c, op) => op.wait(Completer<QrPoll>().future),
              onProfile: (c, op) async => const AccountProfile('ne', '网易用户'),
              onPage: (c, id, o, l, op) async =>
                  accounts.AccountPage(const [], null),
            ),
            AccountPlatform.qq: _MockQrProvider(
              methods: const {'qq': 'QQ 扫码', 'wechat': '微信扫码'},
              hosts: const ['y.qq.com'],
              onStart: (m, op) async =>
                  const QrChallenge(session: 'qq-1', data: _syntheticSodaQrUrl),
              onPoll: (c, op) => op.wait(Completer<QrPoll>().future),
              onProfile: (c, op) async => const AccountProfile('qq', 'QQ 用户'),
              onPage: (c, id, o, l, op) async =>
                  accounts.AccountPage(const [], null),
            ),
            AccountPlatform.kugou: _MockQrProvider(
              methods: const {'app': '酷狗 App'},
              hosts: const ['login-user.kugou.com'],
              onStart: (m, op) async =>
                  const QrChallenge(session: 'kg-1', data: _syntheticSodaQrUrl),
              onPoll: (c, op) => op.wait(Completer<QrPoll>().future),
              onProfile: (c, op) async => const AccountProfile('kg', '酷狗用户'),
              onPage: (c, id, o, l, op) async =>
                  accounts.AccountPage(const [], null),
            ),
            AccountPlatform.soda: _MockQrProvider(
              methods: const {'douyin': '抖音扫码'},
              hosts: const ['api.qishui.com'],
              onStart: (m, op) async => const QrChallenge(
                session: 'soda-ok',
                data: _syntheticSodaQrUrl,
                ttl: Duration(minutes: 2),
                interval: Duration(milliseconds: 20),
              ),
              onPoll: (c, op) async =>
                  const QrPoll(QrPhase.confirmed, credential: 'soda-ok-cred'),
              onProfile: (c, op) async =>
                  const AccountProfile('soda-ok-1', '合成汽水听众'),
              onPage: (c, id, o, l, op) async => accounts.AccountPage(const [
                AccountItem('pl-1', '清晨汽水', '12 首'),
                AccountItem('pl-2', '午后气泡', '9 首'),
              ], null),
            ),
          },
        );
        await controller.load();
        await controller.install(AccountPlatform.soda);
        await controller.setEnabled(AccountPlatform.soda, true);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('account-quick-qr-soda')));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('account-qr-success-banner-soda')),
          findsOneWidget,
        );
        expect(find.textContaining('合成汽水听众 · 2 个歌单'), findsOneWidget);
        expect(find.textContaining('已读取 2 个个人歌单'), findsOneWidget);
        expect(tester.takeException(), isNull);

        if (captureDir != null) {
          await _captureBoundary(tester, boundaryKey, captureDir, filename);
          capturedFiles.add(filename);
        }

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
