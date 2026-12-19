import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/account_ui.dart' show AccountPlatformIcon;
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/extensions.dart';
import 'package:xl_music/src/motion.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/source_ui.dart';
import 'package:xl_music/src/sources.dart';

class _TestDeck extends Deck {
  LibraryTrack? openedTrack;

  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    index = start;
    openedTrack = current;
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

List<int> _oggPayload() => [
  ...'OggS'.codeUnits,
  0,
  2,
  ...Uint8List(20),
  1,
  30,
  1,
  ...'vorbis'.codeUnits,
  ...Uint8List(23),
];

class _StubHttpClient extends Fake implements HttpClient {
  _StubHttpClient(this.response);
  final _StubHttpReply response;

  @override
  Duration? connectionTimeout;
  @override
  bool autoUncompress = true;
  @override
  String Function(Uri)? findProxy;
  @override
  Future<ConnectionTask<Socket>> Function(Uri, String?, int?)?
  connectionFactory;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _StubHttpRequest(response);

  @override
  void close({bool force = false}) {}
}

class _StubHttpRequest extends Fake implements HttpClientRequest {
  _StubHttpRequest(this.response);
  final _StubHttpReply response;

  @override
  bool followRedirects = true;
  @override
  HttpHeaders get headers => _StubHttpHeaders('application/ogg');

  @override
  Future<HttpClientResponse> close() async => response;
}

class _StubHttpHeaders extends Fake implements HttpHeaders {
  _StubHttpHeaders(String type) : contentType = ContentType.parse(type);
  @override
  ContentType? contentType;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _StubHttpReply extends Stream<List<int>> implements HttpClientResponse {
  _StubHttpReply(this.body, String mime)
    : headers = _StubHttpHeaders(mime),
      contentLength = body.length;

  final List<int> body;
  @override
  final int statusCode = 200;
  @override
  final HttpHeaders headers;
  @override
  final int contentLength;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(body).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Yields to the real async event loop so `dart:io` and `xl-source-worker`
/// subprocesses complete cleanly inside `testWidgets` (FakeAsync).
Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() predicate, {
  String reason = 'Timed out waiting for SourceStore / UI state',
  Duration timeout = const Duration(seconds: 15),
}) async {
  final watch = Stopwatch()..start();
  while (!predicate()) {
    if (watch.elapsed > timeout) {
      fail(reason);
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 5));
  }
  await tester.pump();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

bool _sourcesIdle(WidgetTester tester) {
  if (find
      .byType(LinearProgressIndicator, skipOffstage: false)
      .evaluate()
      .isNotEmpty) {
    return false;
  }
  final installButtons = tester.widgetList<ButtonStyleButton>(
    find.ancestor(
      of: find.text('安装插件', skipOffstage: false),
      matching: find.byType(ButtonStyleButton, skipOffstage: false),
    ),
  );
  if (installButtons.isNotEmpty && installButtons.first.onPressed == null) {
    return false;
  }
  final resolveButtons = tester.widgetList<ButtonStyleButton>(
    find.ancestor(
      of: find.text('点歌', skipOffstage: false),
      matching: find.byType(ButtonStyleButton, skipOffstage: false),
    ),
  );
  if (resolveButtons.isNotEmpty &&
      resolveButtons.every((b) => b.onPressed == null)) {
    return false;
  }
  return true;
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
  final unsignedSample = File(
    p.join(root.path, 'sdk', 'examples', 'bach.xlplugin'),
  );
  final signedSample = File(
    p.join(root.path, 'sdk', 'examples', 'bach-signed.xlplugin'),
  );

  final platformSample = File(
    p.join(root.path, 'sdk', 'examples', 'strings.xlplugin'),
  );
  final classifierSample = File(
    p.join(root.path, 'sdk', 'examples', 'classifier.xlplugin'),
  );
  final workspaceSample = File(
    p.join(root.path, 'sdk', 'examples', 'studio.xlplugin'),
  );

  late Directory temp;
  late _TestDeck deck;

  setUpAll(() {
    expect(
      File(worker).existsSync(),
      isTrue,
      reason: 'Run cargo build -p xl-source-worker before source UI tests.',
    );
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('xl-source-ui-test-');
    deck = _TestDeck();
  });

  tearDown(() async {
    deck.dispose();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<void> pumpSourceUi(
    WidgetTester tester, {
    required Widget child,
    required bool Function() ready,
    Size size = const Size(640, 460),
    Brightness brightness = Brightness.light,
    bool reducedMotion = false,
    AppLanguage language = AppLanguage.chinese,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(brightness),
        builder: (context, inner) => AppLanguageScope(
          language: language,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reducedMotion),
            child: inner!,
          ),
        ),
        home: Scaffold(
          body: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      ),
    );
    await _waitUntil(
      tester,
      ready,
      reason: 'Source UI initial snapshot did not become ready',
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'SourcePage renders cleanly at 640x460 and 1100x740 in light/dark & reduced motion',
    (tester) async {
      final store = SourceStore(temp, workerPath: worker);
      for (final (size, brightness, reduced) in [
        (const Size(640, 460), Brightness.light, true),
        (const Size(640, 460), Brightness.dark, false),
        (const Size(1100, 740), Brightness.light, false),
        (const Size(1100, 740), Brightness.dark, true),
      ]) {
        await pumpSourceUi(
          tester,
          size: size,
          brightness: brightness,
          reducedMotion: reduced,
          child: SourcePage(store, deck),
          ready: () => find.textContaining('还没有安装音源').evaluate().isNotEmpty,
        );
        expect(find.text('本地插件'), findsOneWidget);
        expect(find.text('安装插件'), findsOneWidget);
        expect(find.textContaining('还没有安装音源'), findsOneWidget);
        final ctx = tester.element(find.byType(SourcePage));
        expect(Motion.reduced(ctx), reduced);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'platform consent, shortcuts, toggle and isolated fallback at desktop width',
    (tester) async {
      final store = SourceStore(temp, workerPath: worker);
      final opened = <(String, bool)>[];
      await tester.runAsync(() async {
        await store.install(await store.inspect(unsignedSample));
      });
      await pumpSourceUi(
        tester,
        size: const Size(1100, 740),
        child: SourcesSection(
          store: store,
          deck: deck,
          embedded: true,
          pickPluginFile: () async => platformSample,
          onOpenPlatform: (plugin, {required favorites}) =>
              opened.add((plugin.id, favorites)),
        ),
        ready: () => find.text('点歌').evaluate().isNotEmpty,
      );

      await _tapVisible(tester, find.text('安装插件'));
      await _waitUntil(tester, () => find.text('安装并启用').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      Finder inDialog(Finder child) =>
          find.descendant(of: dialog, matching: child);
      expect(inDialog(find.byType(AccountPlatformIcon)), findsOneWidget);
      expect(inDialog(find.text('org.xlmusic.strings')), findsOneWidget);
      expect(inDialog(find.text('未签名')), findsOneWidget);
      expect(
        inDialog(find.textContaining('歌曲和歌手搜索词会交给「弦音示例」处理')),
        findsOneWidget,
      );
      expect(inDialog(find.text('upload.wikimedia.org')), findsOneWidget);
      expect(inDialog(find.text('同一演奏者')), findsOneWidget);
      for (final permission in const [
        'library.playlists',
        'library.recommendations',
        'library.daily',
        'library.favorites',
        'search.tracks',
        'search.artists',
        'track.actions',
        'audio.resolve',
      ]) {
        expect(
          inDialog(find.textContaining(permission)),
          findsOneWidget,
          reason: permission,
        );
      }
      await tester.tap(find.text('安装并启用'));
      await tester.pump();
      final toggle = find.byKey(
        const ValueKey('plugin-toggle-org.xlmusic.strings'),
      );
      await _waitUntil(
        tester,
        () => toggle.evaluate().isNotEmpty && _sourcesIdle(tester),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(
        find.text('点歌'),
        findsOneWidget,
        reason: 'Only the v1 source can take manual queries',
      );
      await _tapVisible(tester, find.text('点歌'));
      await tester.pumpAndSettle();
      expect(inDialog(find.byType(Switch)), findsNothing);
      expect(inDialog(find.textContaining('当前仅启用 1 个音源')), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await _tapVisible(tester, find.text('查看歌单'));
      await _tapVisible(tester, find.text('我喜欢的'));
      expect(opened, [
        ('org.xlmusic.strings', false),
        ('org.xlmusic.strings', true),
      ]);
      await _tapVisible(tester, toggle);
      await _waitUntil(
        tester,
        () => !tester.widget<Switch>(toggle).value && _sourcesIdle(tester),
      );
      await tester.pumpAndSettle();
      await _tapVisible(tester, find.text('查看歌单'));
      expect(opened, hasLength(2));
      expect(
        (await tester.runAsync(store.list))!
            .firstWhere((source) => source.id == 'org.xlmusic.strings')
            .enabled,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'classifier consent in English explains the signer, disclosure and local permissions',
    (tester) async {
      final store = SourceStore(temp, workerPath: worker);
      await pumpSourceUi(
        tester,
        language: AppLanguage.english,
        brightness: Brightness.dark,
        reducedMotion: true,
        child: SourcesSection(
          store: store,
          deck: deck,
          embedded: true,
          pickPluginFile: () async => classifierSample,
        ),
        ready: () =>
            find.text('No local plugins installed').evaluate().isNotEmpty,
      );
      await _tapVisible(tester, find.text('Install'));
      await _waitUntil(
        tester,
        () => find.text('Install and enable').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.text('Unsigned plugin'), findsOneWidget);
      expect(find.textContaining('Charges may apply.'), findsOneWidget);
      expect(
        find.textContaining('Audio and file paths stay private.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Existing playlists remain unchanged.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await tester.runAsync(store.list))!, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'classifier consent explains metadata, AI charges and playlist creation',
    (tester) async {
      final store = SourceStore(temp, workerPath: worker);
      await pumpSourceUi(
        tester,
        size: const Size(640, 460),
        child: SourcesSection(
          store: store,
          deck: deck,
          embedded: true,
          pickPluginFile: () async => classifierSample,
        ),
        ready: () => find.textContaining('还没有安装音源').evaluate().isNotEmpty,
      );
      await _tapVisible(tester, find.text('安装插件'));
      await _waitUntil(tester, () => find.text('安装并启用').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.textContaining('歌曲分类 · v'), findsOneWidget);
      expect(find.textContaining('安装不会发送歌曲信息'), findsOneWidget);
      expect(find.textContaining('插件不能自行联网'), findsOneWidget);
      expect(find.textContaining('侧栏新增「AI 分类」'), findsOneWidget);
      expect(find.textContaining('允许访问的域名'), findsNothing);
      expect(find.textContaining('音质档位'), findsNothing);
      for (final key in [
        'library.metadata',
        'ai.classify',
        'playlists.create',
      ]) {
        final (title, body) = sourcePermissionDetail(key);
        final (englishTitle, englishBody) = sourcePermissionDetail(
          key,
          english: true,
        );
        expect(find.text('$title · $key'), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        expect(englishTitle, isNot(title));
        expect(englishBody, isNot(body));
      }
      await tester.tap(find.text('安装并启用'));
      await tester.pump();
      final toggle = find.byKey(
        const ValueKey('plugin-toggle-org.xlmusic.classifier'),
      );
      await _waitUntil(
        tester,
        () => toggle.evaluate().isNotEmpty && _sourcesIdle(tester),
      );
      await tester.pumpAndSettle();
      expect(find.text('点歌'), findsNothing);
      expect(find.textContaining('从侧栏「AI 分类」'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('interface-only plugin previews reversible changes at 320 px', (
    tester,
  ) async {
    final store = SourceStore(temp, workerPath: worker);
    await pumpSourceUi(
      tester,
      size: const Size(320, 640),
      brightness: Brightness.dark,
      reducedMotion: true,
      child: SourcesSection(
        store: store,
        deck: deck,
        embedded: true,
        pickPluginFile: () async => workspaceSample,
      ),
      ready: () => find.textContaining('还没有安装音源').evaluate().isNotEmpty,
    );
    await _tapVisible(tester, find.text('安装插件'));
    await _waitUntil(tester, () => find.text('安装并启用').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.text('org.xlmusic.studio'), findsOneWidget);
    expect(find.textContaining('ui.extend'), findsOneWidget);
    expect(find.textContaining('侧栏新增「专辑」'), findsOneWidget);
    expect(find.textContaining('侧栏移除「最近播放」'), findsOneWidget);
    expect(find.textContaining('改名为「我的歌单」'), findsOneWidget);
    expect(find.textContaining('歌曲菜单新增「搜索歌手」'), findsOneWidget);
    expect(find.textContaining('停用或卸载即可恢复'), findsOneWidget);
    expect(find.textContaining('没有联网权限'), findsOneWidget);
    expect(find.textContaining('音质档位'), findsNothing);
    expect(find.textContaining('audio.resolve'), findsNothing);
    expect(find.textContaining('允许访问的域名'), findsNothing);
    await tester.tap(find.text('安装并启用'));
    await tester.pump();
    await _waitUntil(
      tester,
      () => find.text('精简工作区').evaluate().isNotEmpty && _sourcesIdle(tester),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('点歌'), findsNothing);
    expect(find.textContaining('音频缓存'), findsNothing);
    await _tapVisible(tester, find.text('改动与权限'));
    await tester.pumpAndSettle();
    expect(find.textContaining('侧栏移除「最近播放」'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.byTooltip('卸载「精简工作区」'));
    await tester.pumpAndSettle();
    expect(find.textContaining('界面的改动会一并撤销'), findsOneWidget);
    await tester.tap(find.text('卸载'));
    await tester.pump();
    await _waitUntil(
      tester,
      () =>
          find.textContaining('还没有安装音源').evaluate().isNotEmpty &&
          _sourcesIdle(tester),
    );
    await tester.pumpAndSettle();
    expect(await tester.runAsync(store.list), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a browse-only search plugin declares domains without audio or fallback controls',
    (tester) async {
      final store = SourceStore(temp, workerPath: worker);
      final file = (await tester.runAsync(
        () => File(p.join(temp.path, 'search.xlplugin')).writeAsString(
          jsonEncode({
            'manifest': {
              'id': 'org.xlmusic.index',
              'name': '音乐索引',
              'version': '1.0.0',
              'apiVersion': 2,
              'permissions': [
                'search.tracks',
                'catalog.fetch',
                'artwork.fetch',
              ],
              'hosts': ['music.example.org'],
              'platform': {'badge': 'IX', 'color': '#397DFF'},
            },
            'code': '() => ({items: []})',
          }),
        ),
      ))!;
      var searches = 0;
      await pumpSourceUi(
        tester,
        child: SourcesSection(
          store: store,
          deck: deck,
          embedded: true,
          pickPluginFile: () async => file,
          onOpenPlatform: (plugin, {required favorites}) {
            expect(favorites, isFalse);
            expect(plugin.id, 'org.xlmusic.index');
            searches++;
          },
        ),
        ready: () => find.textContaining('还没有安装音源').evaluate().isNotEmpty,
      );
      await _tapVisible(tester, find.text('安装插件'));
      await _waitUntil(tester, () => find.text('安装并启用').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.textContaining('搜索词可能随请求发往下列域名'), findsOneWidget);
      expect(find.text('music.example.org'), findsOneWidget);
      expect(find.textContaining('catalog.fetch'), findsOneWidget);
      expect(find.textContaining('artwork.fetch'), findsOneWidget);
      expect(find.textContaining('仅浏览'), findsOneWidget);
      expect(find.textContaining('audio.resolve'), findsNothing);
      await tester.tap(find.text('安装并启用'));
      await tester.pump();
      await _waitUntil(
        tester,
        () => find.text('前往搜索').evaluate().isNotEmpty && _sourcesIdle(tester),
      );
      await tester.pumpAndSettle();
      expect(find.text('点歌'), findsNothing);
      expect(find.text('查看歌单'), findsNothing);
      expect(find.text('我喜欢的'), findsNothing);
      await _tapVisible(tester, find.text('前往搜索'));
      expect(searches, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unsigned install consent, verified vs trusted signatures, and permission details',
    (tester) async {
      final unsignedCopy = (await tester.runAsync(
        () => unsignedSample.copy(p.join(temp.path, 'unsigned.xlplugin')),
      ))!;
      final store = SourceStore(temp, workerPath: worker);

      // 1. Inspect & cancel, then install unsigned plugin via UI at compact 640x460.
      await pumpSourceUi(
        tester,
        size: const Size(640, 460),
        child: SourcesSection(
          store: store,
          deck: deck,
          embedded: true,
          pickPluginFile: () async => unsignedCopy,
        ),
        ready: () => find.textContaining('还没有安装音源').evaluate().isNotEmpty,
      );

      await _tapVisible(tester, find.text('安装插件'));
      await _waitUntil(
        tester,
        () => find.text('安装「巴赫前奏曲 · CC0」？').evaluate().isNotEmpty,
        reason: 'Unsigned install consent dialog did not appear after worker inspect',
      );
      await tester.pumpAndSettle();
      expect(find.text('安装「巴赫前奏曲 · CC0」？'), findsOneWidget);
      expect(find.text('未签名'), findsOneWidget);
      expect(find.textContaining('此文件未经发布者签名验证'), findsOneWidget);
      expect(find.text('upload.wikimedia.org'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(store.list), isEmpty);

      await _tapVisible(tester, find.text('安装插件'));
      await _waitUntil(
        tester,
        () => find.text('安装并启用').evaluate().isNotEmpty,
        reason: 'Install dialog did not reopen',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('安装并启用'));
      await tester.pump();
      await _waitUntil(
        tester,
        () =>
            find.text('巴赫前奏曲 · CC0').evaluate().isNotEmpty &&
            _sourcesIdle(tester),
        reason: 'Unsigned plugin install did not complete',
      );
      await tester.pumpAndSettle();
      expect(find.text('巴赫前奏曲 · CC0'), findsOneWidget);
      expect(find.text('未签名'), findsOneWidget);
      expect(find.text('点歌'), findsOneWidget);

      // Uninstall unsigned before testing signed package with same id.
      await _tapVisible(tester, find.byTooltip('卸载「巴赫前奏曲 · CC0」'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卸载'));
      await tester.pump();
      await _waitUntil(
        tester,
        () =>
            find.textContaining('还没有安装音源').evaluate().isNotEmpty &&
            _sourcesIdle(tester),
        reason: 'Unsigned plugin uninstall did not complete',
      );
      await tester.pumpAndSettle();
      expect(await tester.runAsync(store.list), isEmpty);

      // 2. Signed package with unknown publisher -> verified badge + Ed25519 key.
      final signedInfo = (await tester.runAsync(() async {
        final info = await store.inspect(signedSample);
        await store.install(info);
        return info;
      }))!;
      expect(signedInfo.signatureStatus, SourceSignatureStatus.verified);

      await pumpSourceUi(
        tester,
        size: const Size(1100, 740),
        brightness: Brightness.dark,
        child: SourcesSection(
          key: const ValueKey('signed-unknown'),
          store: store,
          deck: deck,
          embedded: true,
        ),
        ready: () => find.text('已签名 · 未知发布者').evaluate().isNotEmpty,
      );
      expect(find.text('已签名 · 未知发布者'), findsOneWidget);
      await _tapVisible(tester, find.text('权限与签名'));
      await tester.pumpAndSettle();
      expect(find.text('签名有效 · 未知发布者'), findsOneWidget);
      expect(find.textContaining('Ed25519 公钥：'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      // 3. Same signed package with trustedPublishers configured -> trusted badge.
      final trustedStore = SourceStore(
        temp,
        workerPath: worker,
        trustedPublishers: {signedInfo.id: signedInfo.publisherKey!},
      );
      await pumpSourceUi(
        tester,
        size: const Size(1100, 740),
        child: SourcesSection(store: trustedStore, deck: deck, embedded: true),
        ready: () => find.text('可信发布者').evaluate().isNotEmpty,
      );
      expect(find.text('可信发布者'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(640, 460), const Size(1100, 740)]) {
    testWidgets(
      'quality selection, explicit fallback authorization, provenance & cache clearing at $size',
      (tester) async {
        final store = SourceStore(temp, workerPath: worker);

        // Install primary source (always fails) and secondary source (returns valid ogg).
        await tester.runAsync(() async {
          final primaryFile = File(p.join(temp.path, 'primary.xlplugin'));
          await primaryFile.writeAsString(
            jsonEncode({
              'manifest': {
                'id': 'org.xlmusic.alpha',
                'name': '主音源 Alpha',
                'version': '1.0.0',
                'hosts': ['upload.wikimedia.org'],
                'apiVersion': 1,
                'permissions': ['audio.resolve'],
                'qualities': ['high', 'standard'],
              },
              'code': "() => { throw new Error('主源暂无版权') }",
            }),
          );
          final backupFile = File(p.join(temp.path, 'backup.xlplugin'));
          await backupFile.writeAsString(
            jsonEncode({
              'manifest': {
                'id': 'org.xlmusic.beta',
                'name': '备用音源 Beta',
                'version': '2.1.0',
                'hosts': ['upload.wikimedia.org'],
                'apiVersion': 1,
                'permissions': ['audio.resolve'],
                'qualities': ['standard'],
              },
              'code': "({ title, quality }) => quality === 'standard' ? 'https://upload.wikimedia.org/track.ogg' : (() => { throw new Error('unsupported') })()",
            }),
          );

          await store.install(await store.inspect(primaryFile));
          await store.install(await store.inspect(backupFile));
        });

        await pumpSourceUi(
          tester,
          size: size,
          child: SourcesSection(store: store, deck: deck, embedded: true),
          ready: () => find.text('主音源 Alpha').evaluate().isNotEmpty,
        );

        expect(find.text('主音源 Alpha'), findsOneWidget);
        expect(find.text('音源音频缓存 · 0 首（0 B）'), findsOneWidget);

        // A) Default fallback OFF -> only tries Primary, shows failure attempts dialog & banner.
        await _tapVisible(tester, find.text('点歌').first);
        await tester.pumpAndSettle();
        expect(find.text('高品质 (high)'), findsOneWidget);
        expect(find.text('标准 (standard)'), findsOneWidget);
        await tester.ensureVisible(find.text('失败换源授权'));
        expect(find.text('失败换源授权'), findsOneWidget);

        await tester.enterText(find.byType(TextField).first, 'BWV 1007');
        await tester.tap(find.text('获取并播放'));
        await _waitUntil(
          tester,
          () => find.text('知道了').evaluate().isNotEmpty,
          reason: 'Failure attempts dialog did not appear after primary failed',
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('「BWV 1007」获取失败'),
          ),
          findsOneWidget,
        );
        expect(find.text('失败'), findsOneWidget);
        expect(deck.openedTrack, isNull);
        await tester.tap(find.text('知道了'));
        await tester.pumpAndSettle();
        // Persistent failure banner sits at top of the list; scroll up on compact viewports.
        await tester.scrollUntilVisible(
          find.text('「BWV 1007」获取失败'),
          -180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('「BWV 1007」获取失败'), findsOneWidget);

        // B) Explicit fallback ON + select 'standard' -> Primary fails, Beta succeeds & caches.
        await HttpOverrides.runZoned(
          () async {
            await _tapVisible(tester, find.text('点歌').first);
            await tester.pumpAndSettle();
            await tester.enterText(find.byType(TextField).first, 'BWV 1007');

            // Enable fallback switch inside dialog.
            final dialogSwitch = find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Switch),
            );
            await _tapVisible(tester, dialogSwitch);
            await tester.pumpAndSettle();

            // While 'high' is selected, Beta warns that quality is unsupported.
            await tester.ensureVisible(find.text('不支持当前音质（将跳过）'));
            expect(find.text('不支持当前音质（将跳过）'), findsOneWidget);

            // Select 'standard' -> Beta becomes compatible.
            await _tapVisible(tester, find.text('标准 (standard)'));
            await tester.pumpAndSettle();
            expect(find.text('不支持当前音质（将跳过）'), findsNothing);
            expect(find.text('获取并播放（含 1 备用源）'), findsOneWidget);

            await tester.tap(find.text('获取并播放（含 1 备用源）'));
            await tester.pump();
            await _waitUntil(
              tester,
              () => deck.openedTrack != null && _sourcesIdle(tester),
              reason: 'Fallback resolution via Beta source did not succeed',
            );
            await tester.pumpAndSettle();
          },
          createHttpClient: (_) =>
              _StubHttpClient(_StubHttpReply(_oggPayload(), 'audio/ogg')),
        );

        expect(deck.openedTrack?.title, 'BWV 1007');
        expect(deck.openedTrack?.album, '备用音源 Beta');
        await tester.scrollUntilVisible(
          find.textContaining('已由「备用音源 Beta」解析'),
          -180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('已由「备用音源 Beta」解析'), findsOneWidget);
        expect(find.textContaining('音源音频缓存 · 1 首'), findsOneWidget);

        // C) Clear single-source cache via UI and confirm cache returns to 0.
        await tester.scrollUntilVisible(
          find.text('清缓存'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await _tapVisible(tester, find.text('清缓存'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('清理'));
        await tester.pump();
        await _waitUntil(
          tester,
          () => find.text('清缓存').evaluate().isEmpty && _sourcesIdle(tester),
          reason: 'Single-source cache clear did not finish',
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('音源音频缓存 · 0 首（0 B）'),
          -180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('音源音频缓存 · 0 首（0 B）'), findsOneWidget);
        expect(await tester.runAsync(store.cacheStats), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in [const Size(640, 460), const Size(1100, 740)]) {
    testWidgets(
      'system proxy opt-in defaults off, forwards useSystemProxy without changing fallback, and resets on reopen at $size',
      (tester) async {
        final store = SourceStore(temp, workerPath: worker);
        final recordedCalls =
            <
              ({
                List<SourceInfo> sources,
                String title,
                String quality,
                bool allowFallback,
                bool useSystemProxy,
              })
            >[];

        await tester.runAsync(() async {
          final primaryFile = File(p.join(temp.path, 'proxy-primary.xlplugin'));
          await primaryFile.writeAsString(
            jsonEncode({
              'manifest': {
                'id': 'org.xlmusic.proxy-a',
                'name': '主音源 ProxyA',
                'version': '1.0.0',
                'hosts': ['upload.wikimedia.org'],
                'apiVersion': 1,
                'permissions': ['audio.resolve'],
                'qualities': ['standard'],
              },
              'code': "() => { throw new Error('测试失败') }",
            }),
          );
          final backupFile = File(p.join(temp.path, 'proxy-backup.xlplugin'));
          await backupFile.writeAsString(
            jsonEncode({
              'manifest': {
                'id': 'org.xlmusic.proxy-b',
                'name': '备用音源 ProxyB',
                'version': '1.0.0',
                'hosts': ['upload.wikimedia.org'],
                'apiVersion': 1,
                'permissions': ['audio.resolve'],
                'qualities': ['standard'],
              },
              'code': "() => 'https://upload.wikimedia.org/track.ogg'",
            }),
          );
          await store.install(await store.inspect(primaryFile));
          await store.install(await store.inspect(backupFile));
        });

        await pumpSourceUi(
          tester,
          size: size,
          brightness: size.width < 800 ? Brightness.light : Brightness.dark,
          child: SourcesSection(
            store: store,
            deck: deck,
            embedded: true,
            fetchTrack:
                ({
                  required sources,
                  required title,
                  artist = '',
                  required quality,
                  allowFallback = false,
                  useSystemProxy = false,
                  trackId,
                }) {
                  recordedCalls.add((
                    sources: sources,
                    title: title,
                    quality: quality,
                    allowFallback: allowFallback,
                    useSystemProxy: useSystemProxy,
                  ));
                  return store.fetchTrack(
                    sources: sources,
                    title: title,
                    artist: artist,
                    quality: quality,
                    allowFallback: allowFallback,
                    useSystemProxy: useSystemProxy,
                    trackId: trackId,
                  );
                },
          ),
          ready: () => find.text('主音源 ProxyA').evaluate().isNotEmpty,
        );

        final proxyCheckboxFinder = find.byKey(
          const ValueKey('resolve-system-proxy-checkbox'),
        );

        // 1. Default open: system proxy option is OFF with Fake-IP & domain-disclosure notice.
        await _tapVisible(tester, find.text('点歌').first);
        await tester.pumpAndSettle();
        await tester.ensureVisible(proxyCheckboxFinder);
        await tester.pumpAndSettle();
        expect(find.text('本次允许使用系统代理'), findsOneWidget);
        expect(find.textContaining('Fake-IP'), findsOneWidget);
        expect(find.textContaining('代理可获知访问域名'), findsOneWidget);
        expect(tester.widget<Checkbox>(proxyCheckboxFinder).value, isFalse);

        await tester.ensureVisible(find.byType(TextField).first);
        await tester.enterText(find.byType(TextField).first, 'BWV 1007');
        await tester.tap(find.text('获取并播放'));
        await _waitUntil(
          tester,
          () => find.text('知道了').evaluate().isNotEmpty,
          reason: 'Default request failure dialog did not appear',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('知道了'));
        await tester.pumpAndSettle();

        expect(recordedCalls, hasLength(1));
        expect(recordedCalls.last.useSystemProxy, isFalse);
        expect(recordedCalls.last.allowFallback, isFalse);
        expect(recordedCalls.last.sources.map((s) => s.id), [
          'org.xlmusic.proxy-a',
        ]);

        // 2. Reopen, opt in to system proxy for this request only, keep fallback OFF.
        await _tapVisible(tester, find.text('点歌').first);
        await tester.pumpAndSettle();
        await _tapVisible(tester, proxyCheckboxFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(proxyCheckboxFinder).value, isTrue);

        await tester.ensureVisible(find.byType(TextField).first);
        await tester.enterText(find.byType(TextField).first, 'BWV 1007');
        await tester.tap(find.text('获取并播放'));
        await _waitUntil(
          tester,
          () => find.text('知道了').evaluate().isNotEmpty,
          reason: 'System proxy opt-in request failure dialog did not appear',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('知道了'));
        await tester.pumpAndSettle();

        expect(recordedCalls, hasLength(2));
        expect(recordedCalls.last.useSystemProxy, isTrue);
        // Fallback policy must remain untouched (still OFF, primary source only).
        expect(recordedCalls.last.allowFallback, isFalse);
        expect(recordedCalls.last.sources.map((s) => s.id), [
          'org.xlmusic.proxy-a',
        ]);

        // 3. Reopening the dialog resets the per-request system proxy option back to OFF.
        await _tapVisible(tester, find.text('点歌').first);
        await tester.pumpAndSettle();
        await tester.ensureVisible(proxyCheckboxFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(proxyCheckboxFinder).value, isFalse);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'surfaces broken installation issue and removes it via uninstallBroken',
    (tester) async {
      final store = SourceStore(temp, workerPath: worker);
      final info = (await tester.runAsync(() async {
        final inspected = await store.inspect(unsignedSample);
        await store.install(inspected);

        // Tamper with installed file to trigger a real SourceIssue.
        final installedFile = File(
          p.join(temp.path, 'sources', '${inspected.id}.xlplugin'),
        );
        await installedFile.writeAsString('{broken');
        return inspected;
      }))!;

      await pumpSourceUi(
        tester,
        size: const Size(640, 460),
        child: SourcesSection(store: store, deck: deck, embedded: true),
        ready: () => find.text('检测到 1 个异常安装项').evaluate().isNotEmpty,
      );

      expect(find.text('检测到 1 个异常安装项'), findsOneWidget);
      expect(find.text(info.id), findsOneWidget);
      expect(find.text('卸载异常项'), findsOneWidget);

      await _tapVisible(tester, find.text('卸载异常项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认移除'));
      await tester.pump();
      await _waitUntil(
        tester,
        () =>
            find.text('检测到 1 个异常安装项').evaluate().isEmpty &&
            find.textContaining('还没有安装音源').evaluate().isNotEmpty &&
            _sourcesIdle(tester),
        reason: 'Removing broken installation did not settle',
      );
      await tester.pumpAndSettle();

      expect(find.text('检测到 1 个异常安装项'), findsNothing);
      final inventory = (await tester.runAsync(store.inventory))!;
      expect(inventory.issues, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
