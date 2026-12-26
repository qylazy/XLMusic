import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/account_page.dart';
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/design.dart';

const _validSpotifyClientId = '0123456789abcdef0123456789abcdef';

const _neteasePlaylist = 'https://music.163.com/#/playlist?id=1001';
const _neteaseTrack1 = 'https://music.163.com/#/song?id=2001';
const _neteaseTrack2 = 'https://music.163.com/#/song?id=2002';
const _qqPlaylist = 'https://y.qq.com/n/ryqq_v2/playlist/8888';
const _qqTrack = 'https://y.qq.com/n/ryqq_v2/songDetail/001abcXYZ';
const _kugouPlaylist = 'https://www.kugou.com/songlist/gcid_abc123/';
const _applePlaylist = 'https://music.apple.com/cn/playlist/pl.demo001';
const _appleTrack = 'https://music.apple.com/cn/song/123456789';

Map<String, Object?> _webPayload({
  String state = 'signedIn',
  String name = '',
  String message = '',
  List<Map<String, Object?>> playlists = const [],
  List<Map<String, Object?>> tracks = const [],
}) => {
  'state': state,
  'name': name,
  'message': message,
  'playlists': playlists,
  'tracks': tracks,
};

Map<String, Object?> _webItem(String id, String name, [String subtitle = '']) =>
    {'id': id, 'name': name, 'subtitle': subtitle};

Widget _wrapHost({
  required Widget child,
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  Size? embeddedConstraint,
  bool includeScaffold = true,
}) {
  Widget body = child;
  if (embeddedConstraint != null) {
    body = Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: embeddedConstraint.width,
        height: embeddedConstraint.height,
        child: body,
      ),
    );
  }
  final home = includeScaffold ? Scaffold(body: body) : Material(child: body);
  return MaterialApp(
    theme: musicTheme(brightness),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(disableAnimations: disableAnimations),
      child: inner!,
    ),
    home: home,
  );
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

void main() {
  testWidgets(
    'NetEase website sync flow: login/library entry, loading state, signedIn items, playlist->resync tracks, track navigation, and API distinction',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final calls = <(String, String, Object?)>[];
      Completer<Object?>? pendingSnapshot;
      var syncRound = 0;

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          calls.add((args['provider'] as String, method, args['destination']));
          if (method == 'webSnapshot') {
            syncRound++;
            if (syncRound == 1) {
              pendingSnapshot = Completer<Object?>();
              return pendingSnapshot!.future;
            }
            return _webPayload(
              state: 'signedIn',
              name: '',
              message: '已读取歌单当前可见曲目',
              tracks: [_webItem(_neteaseTrack2, '星河巡航', '夜航乐队')],
            );
          }
          return null;
        },
      );
      await controller.load();
      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      final neteaseCard = find.byKey(const ValueKey('account-card-netease'));
      await tester.scrollUntilVisible(
        neteaseCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final fallbackToggle = find.byKey(
        const ValueKey('account-web-fallback-toggle-netease'),
      );
      if (fallbackToggle.evaluate().isNotEmpty) {
        await _tapVisible(tester, fallbackToggle);
        await tester.pumpAndSettle();
      }
      final webPanel = find.byKey(const ValueKey('account-web-panel-netease'));
      await tester.scrollUntilVisible(
        webPanel,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Initial unsynced state + clear privacy disclosure & API distinction.
      expect(
        find.descendant(of: webPanel, matching: find.text('未同步')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('网页会话 · 非 API 授权')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: neteaseCard, matching: find.text('读取歌单：官网手动只读')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('尚未同步官网会话')),
        findsOneWidget,
      );

      // 1. Navigate to official login page.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-login-netease')),
      );
      await tester.pumpAndSettle();
      expect(calls.last, ('netease', 'webNavigate', 'login'));
      expect(
        find.descendant(of: webPanel, matching: find.text('已打开官网登录页')),
        findsOneWidget,
      );

      // 2. Navigate to official personal library page.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-library-netease')),
      );
      await tester.pumpAndSettle();
      expect(calls.last, ('netease', 'webNavigate', 'library'));
      expect(
        find.descendant(of: webPanel, matching: find.text('已打开官网曲库页')),
        findsOneWidget,
      );

      // 3. Trigger manual sync: loading state shown while in flight.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pump();
      expect(
        find.descendant(of: webPanel, matching: find.text('同步读取中…')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('正在同步官网会话…')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('同步中…')),
        findsOneWidget,
      );

      // Complete sync with signedIn nickname + playlists + tracks.
      pendingSnapshot!.complete(
        _webPayload(
          state: 'signedIn',
          name: '云村晚风',
          message: '已读取当前页面可见歌单与曲目',
          playlists: [_webItem(_neteasePlaylist, '清晨器乐', '12 首')],
          tracks: [_webItem(_neteaseTrack1, '雨后微光', '林间乐团')],
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: webPanel, matching: find.text('网页已登录')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('官网可见昵称：云村晚风')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('清晨器乐')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('雨后微光')),
        findsOneWidget,
      );
      // Must never confuse website login with native API authorization!
      expect(controller.state(AccountPlatform.netease).authorized, isFalse);
      expect(
        find.descendant(of: neteaseCard, matching: find.text('已授权')),
        findsNothing,
      );

      // Overview header strictly keeps 已授权 0 while distinguishing web sync.
      await tester.scrollUntilVisible(
        find.text('音乐平台账号'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('已授权 0'), findsOneWidget);
      expect(find.text('网页已同步 1（非 API）'), findsOneWidget);

      // 4. Tap playlist -> navigates in web window, clears snapshot, prompts resync.
      await tester.scrollUntilVisible(
        find.descendant(of: webPanel, matching: find.text('清晨器乐')),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('清晨器乐')),
      );
      await tester.pumpAndSettle();
      expect(calls.last, ('netease', 'webNavigate', _neteasePlaylist));
      expect(controller.webSnapshot(AccountPlatform.netease), isNull);
      expect(
        find.descendant(of: webPanel, matching: find.text('已在官网窗口打开歌单')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('官网可见昵称：云村晚风')),
        findsNothing,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('同步当前页曲目')),
        findsOneWidget,
      );

      // 5. Resync after playlist page loads -> shows playlist tracks & truthful no-nickname copy.
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('同步当前页曲目')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: webPanel,
          matching: find.text('已确认 网易云音乐 官网网页登录（页面未显示公开昵称）'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('星河巡航')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('返回官网曲库页查看歌单')),
        findsOneWidget,
      );

      // 6. Tap track -> navigates in web window for in-page playback.
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('星河巡航')),
      );
      await tester.pumpAndSettle();
      expect(calls.last, ('netease', 'webNavigate', _neteaseTrack2));
      expect(
        find.descendant(of: webPanel, matching: find.text('已在官网窗口打开单曲')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.textContaining('星河巡航')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Website session handles signedOut, unknown, still-loading, empty signedIn, unsafe page error, malformed payload, timeout, and webClosed recovery',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<Object?> Function() nextSnapshot = () async =>
          _webPayload(state: 'signedOut', message: '页面未检测到登录态');

      var runtimeInstalled = false;
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          if (!runtimeInstalled && method == 'webNavigate') {
            throw PlatformException(code: 'web_runtime_missing');
          }
          if (method == 'webSnapshot') {
            return nextSnapshot();
          }
          return null;
        },
      );
      await controller.load();
      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      final neteaseCard = find.byKey(const ValueKey('account-card-netease'));
      await tester.scrollUntilVisible(
        neteaseCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final fallbackToggle = find.byKey(
        const ValueKey('account-web-fallback-toggle-netease'),
      );
      if (fallbackToggle.evaluate().isNotEmpty) {
        await _tapVisible(tester, fallbackToggle);
        await tester.pumpAndSettle();
      }
      final webPanel = find.byKey(const ValueKey('account-web-panel-netease'));
      await tester.scrollUntilVisible(
        webPanel,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // 1. Syncing before opening window -> webClosed recovery card (no resync button).
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: webPanel, matching: find.text('会话需恢复')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('官网隔离窗口已关闭或未打开')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('重新打开登录页')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('重新打开曲库页')),
        findsOneWidget,
      );

      // A missing web runtime needs a reopen action, not a sync retry.
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('重新打开曲库页')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: webPanel,
          matching: find.textContaining('WebView2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('重新同步')),
        findsNothing,
      );
      runtimeInstalled = true;
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('重新打开登录页')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: webPanel,
          matching: find.textContaining('WebView2'),
        ),
        findsNothing,
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: webPanel, matching: find.text('网页未登录')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('官网会话当前未登录')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('去官网登录页')),
        findsOneWidget,
      );

      // 2. Unknown state.
      nextSnapshot = () async =>
          _webPayload(state: 'unknown', message: '页面处于跳转验证阶段');
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: webPanel, matching: find.text('状态待确认')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('暂无法确认官网状态')),
        findsOneWidget,
      );

      // 3. Native returns loading while request finishes (page still rendering).
      nextSnapshot = () async =>
          _webPayload(state: 'loading', message: '页面内容仍在渲染');
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: webPanel, matching: find.text('官网页面仍在加载或已切换')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('重新同步')),
        findsOneWidget,
      );

      // 4. SignedIn with zero readable playlists/tracks.
      nextSnapshot = () async =>
          _webPayload(state: 'signedIn', name: '空歌单用户', message: '当前页面未渲染收藏列表');
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: webPanel, matching: find.text('官网可见昵称：空歌单用户')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('当前官网页面暂无可读歌单或曲目')),
        findsOneWidget,
      );

      // 5. Unsafe page error clears previous signed-in snapshot and shows recovery.
      nextSnapshot = () => Future<Object?>.error(
        PlatformException(code: 'web_unsafe_page', message: '页面已离开官方受信任域名'),
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pumpAndSettle();
      expect(controller.webSnapshot(AccountPlatform.netease), isNull);
      expect(
        find.descendant(of: webPanel, matching: find.text('官网可见昵称：空歌单用户')),
        findsNothing,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('官网同步未完成')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('页面已离开官方受信任域名')),
        findsOneWidget,
      );

      // 6. Malformed snapshot payload fails truthfully.
      nextSnapshot = () async => {'state': 'signedIn', 'playlists': 'bad'};
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: webPanel, matching: find.text('官网同步未完成')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: webPanel,
          matching: find.textContaining('无法识别的会话数据'),
        ),
        findsOneWidget,
      );

      // 7. Timeout (5s controller limit) in FakeAsync -> timeout recovery card, then manual retry succeeds.
      final neverCompletes = Completer<Object?>();
      nextSnapshot = () => neverCompletes.future;
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(controller.webSnapshot(AccountPlatform.netease), isNull);
      expect(
        find.descendant(of: webPanel, matching: find.text('官网操作超时')),
        findsOneWidget,
      );

      // Manual retry recovers cleanly.
      nextSnapshot = () async => _webPayload(
        state: 'signedIn',
        name: '重试成功用户',
        playlists: [_webItem(_neteasePlaylist, '重连后歌单')],
      );
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('重新同步')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: webPanel, matching: find.text('官网可见昵称：重试成功用户')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('重连后歌单')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Native MethodChannel webInvalidated and webClosed events immediately clear stale UI state and recover cleanly',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('xl_acct_chan_evt_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');

      final heldReads = <Completer<Object?>>[];
      var holdNextRead = false;

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'webSnapshot') {
          if (holdNextRead) {
            final completer = Completer<Object?>();
            heldReads.add(completer);
            return completer.future;
          }
          return _webPayload(
            state: 'signedIn',
            name: '通道监听用户',
            playlists: [_webItem(_neteasePlaylist, '实时同步歌单')],
          );
        }
        return null;
      });
      addTearDown(() {
        for (final completer in heldReads) {
          if (!completer.isCompleted) completer.complete(null);
        }
        messenger.setMockMethodCallHandler(channel, null);
      });

      Future<void> emitNativeEvent(String method, AccountPlatform platform) {
        return messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall(method, {'provider': platform.name}),
          ),
          null,
        );
      }

      late final AccountController controller;
      await tester.runAsync(() async {
        controller = AccountController(dir);
        await controller.load();
        await controller.install(AccountPlatform.netease);
        await controller.setEnabled(AccountPlatform.netease, true);
      });
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      final neteaseCard = find.byKey(const ValueKey('account-card-netease'));
      await tester.scrollUntilVisible(
        neteaseCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final fallbackToggle = find.byKey(
        const ValueKey('account-web-fallback-toggle-netease'),
      );
      if (fallbackToggle.evaluate().isNotEmpty) {
        await _tapVisible(tester, fallbackToggle);
        await tester.pumpAndSettle();
      }
      final webPanel = find.byKey(const ValueKey('account-web-panel-netease'));
      await tester.scrollUntilVisible(
        webPanel,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      Future<void> flushChannel({bool settle = true}) async {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        if (settle) {
          await tester.pumpAndSettle();
        } else {
          await tester.pump();
        }
      }

      // Open and sync cleanly.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-library-netease')),
      );
      await flushChannel();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await flushChannel();
      expect(
        find.descendant(of: webPanel, matching: find.text('实时同步歌单')),
        findsOneWidget,
      );

      // 1. Native webInvalidated while idle clears snapshot & renders invalidated card.
      await emitNativeEvent('webInvalidated', AccountPlatform.netease);
      await flushChannel();
      expect(controller.webSnapshot(AccountPlatform.netease), isNull);
      expect(
        find.descendant(of: webPanel, matching: find.text('实时同步歌单')),
        findsNothing,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('待重新同步')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('官网会话快照已失效')),
        findsOneWidget,
      );

      // 2. Native webInvalidated during in-flight sync cancels gracefully into invalidated card.
      holdNextRead = true;
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('重新同步')),
      );
      await flushChannel(settle: false);
      expect(
        find.descendant(of: webPanel, matching: find.text('正在同步官网会话…')),
        findsOneWidget,
      );
      await emitNativeEvent('webInvalidated', AccountPlatform.netease);
      heldReads.last.complete(
        _webPayload(
          state: 'signedIn',
          name: '失效前的过期响应',
          playlists: [_webItem(_neteasePlaylist, '过期歌单')],
        ),
      );
      await flushChannel();
      expect(
        find.descendant(of: webPanel, matching: find.text('官网会话快照已失效')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('过期歌单')),
        findsNothing,
      );

      // 3. Native webClosed during in-flight sync surfaces explicit closed recovery.
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('重新同步')),
      );
      await flushChannel(settle: false);
      await emitNativeEvent('webClosed', AccountPlatform.netease);
      heldReads.last.complete(
        _webPayload(
          state: 'signedIn',
          name: '关闭前的过期响应',
          playlists: [_webItem(_neteasePlaylist, '关闭前歌单')],
        ),
      );
      await flushChannel();
      expect(
        find.descendant(of: webPanel, matching: find.text('官网隔离窗口已关闭或未打开')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('关闭前歌单')),
        findsNothing,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('重新打开曲库页')),
        findsOneWidget,
      );

      // 4. Re-open & re-sync works cleanly after webClosed.
      holdNextRead = false;
      await _tapVisible(
        tester,
        find.descendant(of: webPanel, matching: find.text('重新打开曲库页')),
      );
      await flushChannel();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await flushChannel();
      expect(
        find.descendant(of: webPanel, matching: find.text('官网可见昵称：通道监听用户')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: webPanel, matching: find.text('实时同步歌单')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Cross-account isolation (NetEase -> QQ -> Kugou), clear/disable/uninstall cleanup, and Apple Music fallback -> MusicKit transition',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final calls = <(String, String)>[];
      var appleStatus = 'unavailable';

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          final provider = args['provider'] as String;
          calls.add((provider, method));
          if (method == 'appleStatus') return appleStatus;
          if (method == 'appleAuthorize') {
            appleStatus = 'authorized';
            return appleStatus;
          }
          if (method == 'webSnapshot') {
            return switch (provider) {
              'netease' => _webPayload(
                state: 'signedIn',
                name: '云村账号',
                playlists: [_webItem(_neteasePlaylist, '网易私有歌单')],
              ),
              'qq' => _webPayload(
                state: 'signedIn',
                name: '绿钻账号',
                playlists: [_webItem(_qqPlaylist, 'QQ 自建歌单')],
                tracks: [_webItem(_qqTrack, '晴空漫游', '海边乐队')],
              ),
              'kugou' => _webPayload(
                state: 'signedIn',
                name: '酷狗账号',
                playlists: [_webItem(_kugouPlaylist, '酷狗收藏夹')],
              ),
              'apple' => _webPayload(
                state: 'signedIn',
                name: 'Apple 网页用户',
                playlists: [_webItem(_applePlaylist, 'Apple 网页歌单')],
                tracks: [_webItem(_appleTrack, 'Morning Light', 'Studio')],
              ),
              _ => null,
            };
          }
          return null;
        },
      );
      await controller.load();
      for (final platform in [
        AccountPlatform.apple,
        AccountPlatform.netease,
        AccountPlatform.qq,
        AccountPlatform.kugou,
      ]) {
        await controller.install(platform);
        await controller.setEnabled(platform, true);
      }
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapHost(child: AccountPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      // 1. Apple Music MusicKit unavailable -> exposes 官网降级会话 & cleanup.
      final appleCard = find.byKey(const ValueKey('account-card-apple'));
      final appleWebPanel = find.byKey(
        const ValueKey('account-web-panel-apple'),
      );
      expect(
        find.descendant(of: appleCard, matching: find.text('本机可连接')),
        findsOneWidget,
      );
      expect(find.text('官网降级会话'), findsNothing);
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-fallback-toggle-apple')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: appleWebPanel, matching: find.text('官网降级会话')),
        findsOneWidget,
      );

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-library-apple')),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-apple')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: appleWebPanel, matching: find.text('Apple 网页歌单')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: appleCard, matching: find.text('清除网页会话')),
        findsOneWidget,
      );
      await _tapVisible(
        tester,
        find.descendant(of: appleCard, matching: find.text('清除网页会话')),
      );
      await tester.pumpAndSettle();
      expect(calls, contains(('apple', 'webClear')));
      expect(
        find.descendant(of: appleWebPanel, matching: find.text('未同步')),
        findsOneWidget,
      );

      // 2. Sync NetEase, then switch to QQ -> NetEase snapshot must clear immediately.
      final neteasePanel = find.byKey(
        const ValueKey('account-web-panel-netease'),
      );
      await tester.scrollUntilVisible(
        neteasePanel,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-library-netease')),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-netease')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: neteasePanel, matching: find.text('网易私有歌单')),
        findsOneWidget,
      );

      final qqPanel = find.byKey(const ValueKey('account-web-panel-qq'));
      await tester.scrollUntilVisible(
        qqPanel,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-library-qq')),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-qq')),
      );
      await tester.pumpAndSettle();
      expect(controller.webSnapshot(AccountPlatform.netease), isNull);
      expect(
        find.descendant(of: qqPanel, matching: find.text('QQ 自建歌单')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: qqPanel, matching: find.text('晴空漫游')),
        findsOneWidget,
      );

      // Scroll back to NetEase: old data is gone and marked invalidated.
      await tester.scrollUntilVisible(
        neteasePanel,
        -240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: neteasePanel, matching: find.text('网易私有歌单')),
        findsNothing,
      );
      expect(
        find.descendant(of: neteasePanel, matching: find.text('官网会话快照已失效')),
        findsOneWidget,
      );

      // 3. Switch to Kugou, sync, then disable & uninstall with confirmation.
      final kugouCard = find.byKey(const ValueKey('account-card-kugou'));
      final kugouPanel = find.byKey(const ValueKey('account-web-panel-kugou'));
      await tester.scrollUntilVisible(
        kugouPanel,
        260,
        scrollable: find.byType(Scrollable).first,
      );
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-library-kugou')),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-kugou')),
      );
      await tester.pumpAndSettle();
      expect(controller.webSnapshot(AccountPlatform.qq), isNull);
      expect(
        find.descendant(of: kugouPanel, matching: find.text('酷狗收藏夹')),
        findsOneWidget,
      );

      // Disable Kugou -> hides panel, clears snapshot, still permits clearing web session.
      await _tapVisible(
        tester,
        find.descendant(of: kugouCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(controller.webSnapshot(AccountPlatform.kugou), isNull);
      expect(kugouPanel, findsNothing);
      expect(
        find.descendant(of: kugouCard, matching: find.text('清除网页会话')),
        findsOneWidget,
      );

      // Uninstall Kugou with confirmation dialog.
      await _tapVisible(
        tester,
        find.descendant(of: kugouCard, matching: find.byTooltip('卸载 酷狗音乐')),
      );
      await tester.pumpAndSettle();
      expect(find.text('卸载「酷狗音乐」账号插件？'), findsOneWidget);
      await tester.tap(find.text('确认卸载'));
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.kugou).installed, isFalse);
      expect(calls, contains(('kugou', 'webClear')));

      // 4. Apple Music transitions from fallback web session to native MusicKit authorized.
      await tester.scrollUntilVisible(
        appleCard,
        -320,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      appleStatus = 'notDetermined';
      // Disable and re-enable Apple Music to pick up notDetermined MusicKit status.
      await _tapVisible(
        tester,
        find.descendant(of: appleCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.descendant(of: appleCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();

      // Re-enabling keeps secondary website controls collapsed.
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-fallback-toggle-apple')),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-library-apple')),
      );
      await tester.pumpAndSettle();
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('account-web-sync-apple')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: appleWebPanel, matching: find.text('Apple 网页歌单')),
        findsOneWidget,
      );

      // Authorize MusicKit -> fallback panel disappears and native drawer button takes over.
      await _tapVisible(
        tester,
        find.descendant(of: appleCard, matching: find.text('授权 Apple Music')),
      );
      await tester.pumpAndSettle();
      expect(controller.state(AccountPlatform.apple).authorized, isTrue);
      expect(controller.webSnapshot(AccountPlatform.apple), isNull);
      expect(appleWebPanel, findsNothing);
      expect(
        find.descendant(of: appleCard, matching: find.text('浏览歌单与控制')),
        findsOneWidget,
      );
      expect(find.text('已授权 1'), findsOneWidget);
    },
  );

  testWidgets(
    'Expanded website session (playlists + tracks) and Spotify library render cleanly across Day/Night, compact (640x460), and desktop (1280x860)',
    (tester) async {
      final controller = AccountController.withDependencies(
        clock: () => DateTime.utc(2026, 6, 1, 12, 0),
        defaultSpotifyClientId: _validSpotifyClientId,
        nativeCall: (method, args) async {
          if (method == 'webSnapshot' && args['provider'] == 'netease') {
            return _webPayload(
              state: 'signedIn',
              name: '跨端测试听众',
              message: '已读取当前页面歌单与曲目',
              playlists: [
                _webItem(_neteasePlaylist, '超长名称歌单：清晨与夜晚的器乐合集精选', '24 首'),
              ],
              tracks: [_webItem(_neteaseTrack1, '海风与灯塔之间的序曲 (Live)', '星岚室内乐团')],
            );
          }
          return null;
        },
        spotifyTransport: (request, operation) async {
          if (request.uri.path == '/v1/me/playlists') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'items': [
                  {
                    'id': 'spPl1',
                    'name': 'Desktop Focus',
                    'owner': {'display_name': 'Tester'},
                  },
                ],
                'next': null,
              }),
            );
          }
          if (request.uri.path == '/v1/me/player/devices') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'devices': [
                  {
                    'id': 'dev-1',
                    'name': 'Mac Studio',
                    'type': 'Computer',
                    'is_active': true,
                    'is_restricted': false,
                    'is_private_session': false,
                  },
                ],
              }),
            );
          }
          return const SpotifyResponse(200, body: '{}');
        },
      );
      await controller.load();
      for (final platform in [AccountPlatform.netease, AccountPlatform.soda]) {
        await controller.install(platform);
        await controller.setEnabled(platform, true);
      }
      await controller.navigateWebsite(AccountPlatform.netease, 'library');
      await controller.syncWebsite(AccountPlatform.netease);
      addTearDown(controller.dispose);

      final configs = [
        (const Size(640, 460), const Size(440, 320), Brightness.light, false),
        (const Size(640, 460), const Size(440, 320), Brightness.dark, true),
        (const Size(1280, 860), const Size(1020, 720), Brightness.light, false),
        (const Size(1280, 860), const Size(1020, 720), Brightness.dark, false),
      ];

      for (final (viewport, tabBox, brightness, reduced) in configs) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = viewport;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapHost(
            brightness: brightness,
            disableAnimations: reduced,
            embeddedConstraint: tabBox,
            includeScaffold: false,
            child: AccountPage(controller: controller),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Scroll to NetEase synced web session and verify playlists & tracks render cleanly.
        final neteasePanel = find.byKey(
          const ValueKey('account-web-panel-netease'),
        );
        await tester.scrollUntilVisible(
          find.descendant(of: neteasePanel, matching: find.text('官网可见歌单（1）')),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: neteasePanel, matching: find.text('官网可见曲目（1）')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // On desktop wide layout (>= 520 inside panel), playlists & tracks sit side-by-side.
        final playlistRect = tester.getRect(
          find.descendant(of: neteasePanel, matching: find.text('官网可见歌单（1）')),
        );
        final trackRect = tester.getRect(
          find.descendant(of: neteasePanel, matching: find.text('官网可见曲目（1）')),
        );
        if (tabBox.width >= 900) {
          expect(trackRect.left, greaterThan(playlistRect.left));
        } else {
          expect(trackRect.top, greaterThan(playlistRect.top));
        }

        // Scroll to Soda at bottom and verify honest notice renders cleanly with zero overflow.
        await tester.scrollUntilVisible(
          find.text('汽水音乐'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('当前版本不支持扫码登录'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('account-soda-open-client')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Soda Music M26 entry: shows 打开汽水音乐 only when installed & enabled, invokes openSodaClient stub, never claims authorized, and displays Chinese errors on failure',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeCalls = <(String, Map<String, Object?>)>[];
      Future<Object?> Function() onOpenSoda = () async => null;

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          nativeCalls.add((method, Map<String, Object?>.from(args)));
          if (method == 'openSodaClient') {
            return onOpenSoda();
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

      final sodaCard = find.byKey(const ValueKey('account-card-soda'));
      final openSodaButton = find.byKey(
        const ValueKey('account-soda-open-client'),
      );
      await tester.scrollUntilVisible(
        sodaCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // 1. Uninstalled: no 打开汽水音乐 button.
      expect(openSodaButton, findsNothing);

      // 2. Install via consent dialog (stays disabled): still no 打开汽水音乐 button.
      await _tapVisible(
        tester,
        find.descendant(of: sodaCard, matching: find.text('安装')),
      );
      await tester.pumpAndSettle();
      expect(find.text('安装「汽水音乐」账号插件？'), findsOneWidget);
      expect(find.textContaining('登录在官方客户端内完成'), findsWidgets);
      await tester.tap(find.text('安装插件'));
      await tester.pumpAndSettle();

      expect(controller.state(AccountPlatform.soda).installed, isTrue);
      expect(controller.state(AccountPlatform.soda).enabled, isFalse);
      expect(openSodaButton, findsNothing);
      expect(nativeCalls.where((c) => c.$1 == 'openSodaClient'), isEmpty);

      // 3. Explicitly enable Soda -> 打开汽水音乐 button appears with truthful copy & zero auth state.
      await _tapVisible(
        tester,
        find.descendant(of: sodaCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();

      expect(controller.state(AccountPlatform.soda).enabled, isTrue);
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);
      expect(openSodaButton, findsOneWidget);
      expect(
        find.descendant(of: sodaCard, matching: find.text('打开汽水音乐')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('仅本机客户端')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('已授权')),
        findsNothing,
      );
      expect(
        find.descendant(of: sodaCard, matching: find.text('打开官网')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: sodaCard,
          matching: find.textContaining('登录在官方客户端内完成'),
        ),
        findsWidgets,
      );

      // 4. Tap 打开汽水音乐 -> calls openSodaClient stub (no real app launch), stays unauthorized.
      await _tapVisible(tester, openSodaButton);
      await tester.pumpAndSettle();
      expect(nativeCalls.where((c) => c.$1 == 'openSodaClient'), hasLength(1));
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);

      // 5. Failure cases must display clear Chinese errors inline.
      onOpenSoda = () => Future<Object?>.error(
        PlatformException(code: 'not_found', message: '未找到已安装的汽水音乐客户端'),
      );
      await _tapVisible(tester, openSodaButton);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: sodaCard, matching: find.text('未找到已安装的汽水音乐客户端')),
        findsOneWidget,
      );

      // Non-Chinese native error falls back to clear Chinese error by error code.
      onOpenSoda = () => Future<Object?>.error(
        PlatformException(
          code: 'soda_signature_invalid',
          message: 'code signature invalid',
        ),
      );
      await _tapVisible(tester, openSodaButton);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: sodaCard,
          matching: find.textContaining('汽水音乐客户端签名校验未通过'),
        ),
        findsOneWidget,
      );
      expect(controller.state(AccountPlatform.soda).authorized, isFalse);

      // 6. Disable Soda -> hides button and clears inline error.
      await _tapVisible(
        tester,
        find.descendant(of: sodaCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(openSodaButton, findsNothing);
      expect(
        find.descendant(
          of: sodaCard,
          matching: find.textContaining('汽水音乐客户端签名校验未通过'),
        ),
        findsNothing,
      );
    },
  );
}
