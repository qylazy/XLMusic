import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/motion.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/plugin_hub.dart';
import 'package:xl_music/src/sources.dart';

class _HubDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    index = start;
    playing = true;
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

List<LyricProvider> _offlineLyricCatalog() => const [
  _OfflineLyricProvider(LyricSource.netease, {'music.163.com'}),
  _OfflineLyricProvider(LyricSource.qq, {'c.y.qq.com'}),
  _OfflineLyricProvider(LyricSource.lrclib, {'lrclib.net'}),
  _OfflineLyricProvider(LyricSource.soda, {'api.qishui.com'}),
  _OfflineLyricProvider(LyricSource.kugou, {'lyrics.kugou.com'}),
  _OfflineLyricProvider(LyricSource.amll, {'amll.example.org'}),
];

/// Lets real filesystem/process futures settle while advancing widget frames.
Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() predicate, {
  String reason = 'Timed out waiting for async UI state',
  Duration timeout = const Duration(seconds: 10),
}) async {
  final watch = Stopwatch()..start();
  while (!predicate()) {
    if (watch.elapsed > timeout) {
      fail(reason);
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump();
  }
  await tester.pump();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
}

void main() {
  final root = File('Cargo.toml').existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  final workerName = Platform.isWindows
      ? 'xl-source-worker.exe'
      : 'xl-source-worker';
  final target =
      Platform.environment['CARGO_TARGET_DIR'] ?? p.join(root.path, 'target');
  final bundle = Platform.environment['XL_TEST_BUNDLE_DIR'];
  final worker = p.join(bundle ?? p.join(target, 'debug'), workerName);

  late Directory temp;
  late SourceStore store;
  late _HubDeck deck;
  late LyricsController lyrics;
  late AccountController accounts;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('xl-plugin-hub-test-');
    store = SourceStore(temp, workerPath: worker);
    deck = _HubDeck();
    lyrics = LyricsController(
      deck,
      root: temp,
      providers: _offlineLyricCatalog(),
      debounce: Duration.zero,
    );
    await lyrics.initialized;
    accounts = AccountController.withDependencies(
      root: temp,
      nativeCall: (method, args) async => null,
    );
    await accounts.load();
  });

  tearDown(() async {
    accounts.dispose();
    lyrics.dispose();
    deck.dispose();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<void> pumpHub(
    WidgetTester tester, {
    Size size = const Size(640, 460),
    Brightness brightness = Brightness.light,
    bool reducedMotion = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: reducedMotion),
          child: child!,
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: PluginHub(
              store: store,
              deck: deck,
              lyrics: lyrics,
              accounts: accounts,
            ),
          ),
        ),
      ),
    );
    await _waitUntil(
      tester,
      () => find.textContaining('还没有安装音源').evaluate().isNotEmpty,
      reason:
          'SourcesSection initial inventory failed to load inside PluginHub',
    );
    await tester.pumpAndSettle();
  }

  testWidgets('compact plugin tabs keep all three destinations visible', (
    tester,
  ) async {
    await pumpHub(tester, size: const Size(320, 640));
    for (final label in ['本地插件', '歌词源', '平台账号']) {
      final tab = find.text(label);
      expect(tab.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(tab).dx, greaterThanOrEqualTo(16));
      expect(tester.getTopRight(tab).dx, lessThanOrEqualTo(304));
    }
    final install = find.ancestor(
      of: find.text('安装插件'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    expect(tester.getSize(install).height, actionButtonHeight);
    expect(tester.takeException(), isNull);
  });

  for (final (size, brightness, reduced) in [
    (const Size(640, 460), Brightness.light, true),
    (const Size(640, 460), Brightness.dark, false),
    (const Size(1100, 740), Brightness.light, false),
    (const Size(1100, 740), Brightness.dark, true),
  ]) {
    testWidgets(
      'PluginHub switches all 3 sections cleanly at $size ($brightness, reduced=$reduced)',
      (tester) async {
        await pumpHub(
          tester,
          size: size,
          brightness: brightness,
          reducedMotion: reduced,
        );

        final ctx = tester.element(find.byType(PluginHub));
        expect(Motion.reduced(ctx), reduced);

        // Default section lists local plugins.
        expect(find.text('插件中心'), findsOneWidget);
        expect(find.text('安装插件'), findsOneWidget);
        expect(find.text('本地插件 · 隔离沙箱'), findsOneWidget);
        expect(find.textContaining('还没有安装音源'), findsOneWidget);

        // Switch to 歌词源 (official service).
        await _tapVisible(tester, find.text('歌词源'));
        await tester.pumpAndSettle();
        expect(find.textContaining('官方插件 · 公开歌词接口'), findsOneWidget);
        expect(find.text('网易云音乐'), findsOneWidget);
        expect(find.text('一键安装全部'), findsOneWidget);

        expect(find.text('歌词桌面'), findsNothing);
        // Switch to 平台账号 (official service embedding AccountPage).
        await _tapVisible(tester, find.text('平台账号'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('account-directory')), findsOneWidget);
        expect(find.textContaining('官方插件 · 平台授权与原生隔离窗口'), findsNothing);
        expect(find.text('Apple Music'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Spotify'),
          180,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.text('Spotify'), findsOneWidget);

        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in [const Size(640, 460), const Size(1100, 740)]) {
    testWidgets(
      'lyrics tab enforces consent, toggle, permission details & uninstall at $size',
      (tester) async {
        await pumpHub(tester, size: size);
        await _tapVisible(tester, find.text('歌词源'));
        await tester.pumpAndSettle();

        // Inspect permission details before installing.
        await _tapVisible(tester, find.text('权限详情').first);
        await tester.pumpAndSettle();
        expect(find.text('网易云音乐 · 权限详情'), findsOneWidget);
        expect(find.text('music.163.com'), findsWidgets);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();

        // Consent dialog -> cancel does not install.
        await _tapVisible(tester, find.text('安装').first);
        await tester.pumpAndSettle();
        expect(find.text('安装「网易云音乐」歌词源？'), findsOneWidget);
        expect(find.textContaining('音频文件和本地路径留在设备上'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(lyrics.installed(LyricSource.netease), isFalse);

        // Consent dialog -> approve installs and enables (real disk write).
        await _tapVisible(tester, find.text('安装').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('同意并安装'));
        await _waitUntil(
          tester,
          () =>
              lyrics.installed(LyricSource.netease) &&
              find.text('已安装 1 / 6 · 已启用 1').evaluate().isNotEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty,
          reason: 'Lyric source install did not settle',
        );
        await tester.pumpAndSettle();
        expect(lyrics.installed(LyricSource.netease), isTrue);
        expect(lyrics.enabled(LyricSource.netease), isTrue);
        expect(find.text('已安装 1 / 6 · 已启用 1'), findsOneWidget);

        // Toggle off & uninstall with confirmation.
        await _tapVisible(tester, find.byType(Switch).first);
        await _waitUntil(
          tester,
          () =>
              !lyrics.enabled(LyricSource.netease) &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty,
          reason: 'Lyric source toggle off did not settle',
        );
        await tester.pumpAndSettle();
        expect(lyrics.enabled(LyricSource.netease), isFalse);

        await _tapVisible(tester, find.byTooltip('卸载「网易云音乐」'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('卸载'));
        await _waitUntil(
          tester,
          () =>
              !lyrics.installed(LyricSource.netease) &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty,
          reason: 'Lyric source uninstall did not settle',
        );
        await tester.pumpAndSettle();
        expect(lyrics.installed(LyricSource.netease), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'platform accounts tab integrates AccountPage lifecycle and updates hub badge at $size',
      (tester) async {
        await pumpHub(tester, size: size, brightness: Brightness.dark);
        await _tapVisible(tester, find.text('平台账号'));
        await tester.pumpAndSettle();

        expect(find.text('Apple Music'), findsOneWidget);
        expect(find.text('已安装 0 / 6'), findsNothing);
        expect(find.byType(Switch), findsNothing);
        for (final platform in AccountPlatform.values) {
          expect(
            find.byKey(ValueKey('account-row-${platform.name}')),
            findsOneWidget,
          );
        }
        expect(find.text('云端接入'), findsNothing);
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('account-manage-apple')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Spotify'), findsNothing);

        // The injected host supplies desktop-player support on both systems.
        if (accounts.canConnectPlayer(AccountPlatform.apple)) {
          expect(find.text('云端接入'), findsOneWidget);
          await _tapVisible(
            tester,
            find.byKey(const ValueKey('account-cloud-setup-apple')),
          );
        } else {
          await _tapVisible(tester, find.text('安装').first);
        }
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('安装插件'));
        await _waitUntil(
          tester,
          () =>
              accounts.state(AccountPlatform.apple).installed &&
              !accounts.state(AccountPlatform.apple).busy,
          reason: 'Account install inside PluginHub did not complete',
        );
        await tester.pumpAndSettle();

        // Tab bar badge reflects installed platform account count.
        expect(find.text('1'), findsOneWidget);
        expect(accounts.state(AccountPlatform.apple).installed, isTrue);
        expect(accounts.state(AccountPlatform.apple).enabled, isFalse);

        // Toggle enable then disable on the installed account card.
        await _tapVisible(tester, find.byType(Switch).first);
        await _waitUntil(
          tester,
          () =>
              accounts.state(AccountPlatform.apple).enabled &&
              !accounts.state(AccountPlatform.apple).busy,
          reason: 'Account enable inside PluginHub did not complete',
        );
        await tester.pumpAndSettle();

        await _tapVisible(tester, find.byType(Switch).first);
        await _waitUntil(
          tester,
          () =>
              !accounts.state(AccountPlatform.apple).enabled &&
              !accounts.state(AccountPlatform.apple).busy,
          reason: 'Account disable inside PluginHub did not complete',
        );
        await tester.pumpAndSettle();

        // Uninstall back to clean state.
        await _tapVisible(tester, find.byTooltip('卸载 Apple Music'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('确认卸载'),
          ),
        );
        await _waitUntil(
          tester,
          () =>
              !accounts.state(AccountPlatform.apple).installed &&
              !accounts.state(AccountPlatform.apple).busy,
          reason: 'Account uninstall inside PluginHub did not complete',
        );
        await tester.pumpAndSettle();
        await _tapVisible(
          tester,
          find.byKey(const ValueKey('account-directory-back')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('account-row-apple')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('account-row-spotify')),
          findsOneWidget,
        );
        expect(find.byType(Switch), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('unmounting PluginHub never disposes injected controllers', (
    tester,
  ) async {
    await pumpHub(tester, size: const Size(640, 460));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // Controllers remain alive and usable after PluginHub unmounts.
    await tester.runAsync(() async {
      await lyrics.install([LyricSource.lrclib]);
      await accounts.install(AccountPlatform.spotify);
    });
    expect(lyrics.installed(LyricSource.lrclib), isTrue);
    expect(accounts.loaded, isTrue);
    expect(accounts.state(AccountPlatform.spotify).installed, isTrue);
  });
}
