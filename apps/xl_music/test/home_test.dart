import 'dart:ui' show PointerDeviceKind;
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/main.dart';
import 'package:xl_music/src/settings_page.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/appearance.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/desktop_controls.dart';
import 'package:xl_music/src/diagnostic_log.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/motion.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/player_preferences.dart';
import 'package:xl_music/src/sources.dart';
import 'package:xl_music/src/theme_switcher.dart';
import 'package:xl_music/src/track_art.dart';
import 'package:xl_music/src/transport.dart';

LibraryTrack song(String title) => LibraryTrack(
  path: '/music/$title.flac',
  title: title,
  artist: '艺术家',
  album: '专辑',
  durationMs: 210000,
);

class _Library implements Library {
  final files = <LibraryTrack>[];
  @override
  Future<int?> pick({required bool folder}) async {
    files.addAll([song('春天'), song('夜曲')]);
    return 2;
  }

  @override
  Future<void> remove(LibraryTrack track) async => files.remove(track);
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => files
      .where((track) => track.title.contains(query))
      .skip(offset)
      .take(limit)
      .toList();
}

class _Deck extends Deck {
  int queueStarts = 0;

  @override
  Future<void> openQueue(
    List<LibraryTrack> items,
    int start, {
    PlayMode? mode,
  }) {
    queueStarts++;
    return super.openQueue(items, start, mode: mode);
  }

  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    await jump(start);
  }

  @override
  Future<void> jump(int index) async {
    this.index = index;
    duration = Duration(milliseconds: current!.durationMs);
    playing = true;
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

class _LogSavePicker extends FilePickerPlatform {
  Uint8List? exported;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(fileName, endsWith('.log'));
    expect(mimeType, 'text/plain');
    exported = bytes;
    return Uri.file('/mock/XLMusic.log');
  }
}

void main() {
  testWidgets('now playing follows a queue restored after startup', (
    tester,
  ) async {
    final deck = _Deck();
    addTearDown(deck.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(),
        home: Scaffold(
          body: Center(child: NowPlayingControls(deck, onQueue: () {})),
        ),
      ),
    );
    final button = find.byKey(const ValueKey('now-playing-queue-button'));
    for (final count in [157, 2]) {
      await deck.open(List.filled(count, song('春天')), 0);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: button, matching: find.text('$count')),
        findsOneWidget,
      );
    }
  });

  testWidgets('the edge timeline seeks continuously and slows an upward drag', (
    tester,
  ) async {
    final deck = _Deck();
    addTearDown(deck.dispose);
    await deck.open([song('春天')], 0);
    deck.duration = const Duration(seconds: 213);
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(),
        home: Scaffold(body: Center(child: NowPlayingControls(deck))),
      ),
    );
    final slider = find.byKey(const ValueKey('seek-slider'));
    final rect = tester.getRect(slider);
    Offset at(double seconds) =>
        Offset(rect.left + rect.width * seconds / 213, rect.center.dy);

    await tester.tapAt(at(31.4));
    await tester.pump();
    expect(deck.position.value, const Duration(milliseconds: 31400));

    final pointer = await tester.startGesture(at(40));
    await pointer.moveTo(at(62));
    const lift = Offset(0, 40);
    await pointer.moveTo(at(62) - lift);
    await pointer.moveTo(at(112) - lift);
    await tester.pump();
    expect(deck.position.value, const Duration(milliseconds: 31400));
    await pointer.up();
    await tester.pump();
    expect(deck.position.value, const Duration(seconds: 72));

    final cancelled = await tester.startGesture(at(40));
    await cancelled.moveTo(at(60));
    await cancelled.cancel();
    await tester.pump();
    expect(deck.position.value, const Duration(seconds: 72));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'settings exports a diagnostic snapshot through the save picker',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1300, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final previousPicker = FilePickerPlatform.instance;
      final picker = _LogSavePicker();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previousPicker);
      final deck = _Deck();
      addTearDown(deck.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (_) async => (
                library: _Library(),
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      diagnosticLog.record(
        DiagnosticEvent.streamHttpResponse,
        operation: 123,
        status: 403,
      );
      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await tester.pumpAndSettle();
      final export = find.byKey(const ValueKey('settings-export-log'));
      await tester.ensureVisible(export);
      await tester.pumpAndSettle();
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(
        utf8.decode(picker.exported!),
        contains('streamHttpResponse operation=123 status=403'),
      );
      expect(find.text('诊断日志已导出'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'settings default to playlists, use two columns, and apply customization',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1300, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _Deck();
      final library = _Library()..files.add(song('夜曲'));
      const controls = MethodChannel('com.xinglanzhenke.xlmusic/controls');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(controls, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(controls, null));
      final preferences = PlayerPreferences();
      addTearDown(preferences.dispose);
      addTearDown(deck.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (_) async => (
                library: library,
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: MusicApp(preferences: preferences, desktop: DesktopControls()),
        ),
      );
      await tester.pumpAndSettle();
      final playlists = find.byKey(const ValueKey('nav-playlists'));
      expect(
        tester
            .widget<Semantics>(
              find
                  .descendant(of: playlists, matching: find.byType(Semantics))
                  .first,
            )
            .properties
            .selected,
        true,
      );

      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-card-columns')),
        findsOneWidget,
      );
      final swatch = find.byKey(const ValueKey('accent-lavender'));
      for (final accent in [
        'sky',
        'sage',
        'lavender',
        'rose',
        'sand',
        'slate',
        'cobalt',
        'iris',
        'coral',
        'citrus',
      ]) {
        expect(find.byKey(ValueKey('accent-$accent')), findsOneWidget);
      }
      expect(
        find.byKey(const ValueKey('settings-notification-artwork')),
        findsNothing,
      );
      await tester.tap(swatch);
      await tester.pumpAndSettle();
      expect(tester.element(swatch).palette.accent, ThemeAccent.lavender.color);
      await tester.tap(find.byKey(const ValueKey('settings-start-page')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('播放页').last);
      await tester.pumpAndSettle();
      expect(preferences.startPage, StartPage.nowPlaying);
      await tester.tap(find.byKey(const ValueKey('settings-fade')));
      await tester.pumpAndSettle();
      expect(deck.fadePlayback, true);

      await tester.ensureVisible(find.byKey(const ValueKey('shortcut-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('shortcut-toggle')));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      expect(find.textContaining('P'), findsWidgets);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        preferences.localShortcut(PlayerCommand.toggle)?.key,
        LogicalKeyboardKey.keyP.keyId,
      );
      final global = find.byKey(const ValueKey('shortcut-global-toggle'));
      final local = find.byKey(const ValueKey('shortcut-toggle'));
      expect(
        tester.getCenter(global).dx,
        greaterThan(tester.getCenter(local).dx),
      );
      expect(
        tester.getCenter(global).dy,
        closeTo(tester.getCenter(local).dy, 1),
      );
      await tester.tap(global);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(
        preferences.globalShortcut(PlayerCommand.toggle)?.key,
        LogicalKeyboardKey.keyG.keyId,
      );
      expect(
        preferences.localShortcut(PlayerCommand.toggle)?.key,
        LogicalKeyboardKey.keyP.keyId,
      );
      await deck.open(library.files, 0);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(deck.playing, false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'launches the now playing page and starts a local queue with autoplay',
    (tester) async {
      final deck = _Deck();
      final library = _Library()..files.add(song('夜曲'));
      final preferences = PlayerPreferences(startPage: StartPage.nowPlaying);
      await preferences.update(autoPlay: true);
      addTearDown(preferences.dispose);
      addTearDown(deck.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (_) async => (
                library: library,
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: MusicApp(preferences: preferences, lyricProviders: const []),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('now-playing-sheet')), findsOneWidget);
      expect(deck.current?.title, '夜曲');
      expect(deck.playing, true);
      expect(deck.queueStarts, 1);
      final searchModifier = Platform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(searchModifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(searchModifier);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('now-playing-sheet')), findsNothing);
      expect(
        find.byKey(const ValueKey('global-music-search-field')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('global search finds local songs and opens the matching result', (
    tester,
  ) async {
    final deck = _Deck();
    addTearDown(deck.dispose);
    final library = _Library()..files.add(song('初夏独奏'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          servicesProvider.overrideWith(
            (_) async => (
              library: library,
              deck: deck,
              sources: SourceStore(Directory.systemTemp),
            ),
          ),
        ],
        child: const MusicApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('global-search-entry')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('global-music-search-field'));
    await tester.enterText(field, '独奏');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('初夏独奏'), findsOneWidget);
    await tester.tap(find.text('初夏独奏'));
    await tester.pumpAndSettle();
    expect(deck.current?.title, '初夏独奏');
    expect(find.byKey(const ValueKey('fixed-playing-art')), findsNothing);
    expect(tester.getTopLeft(field).dy, lessThan(80));
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final size in [const Size(640, 460), const Size(1100, 740)]) {
    testWidgets('cloud error retry follows only the failed row at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _Deck();
      addTearDown(deck.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (_) async => (
                library: _Library(),
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      final tracks = [
        for (final title in ['第一首', '第二首'])
          TransientTrack(
            owner: Object(),
            title: title,
            artist: '测试',
            resolve: (_) => throw StateError('offline'),
          ),
      ];
      await deck.open(tracks, 1);
      await deck.toggle();
      const refusal = '网易云音乐的音频服务器拒绝请求（HTTP 403），请重试';
      final retry = find.widgetWithText(SnackBarAction, '重试');
      deck.errors.add(refusal);
      await tester.pumpAndSettle();
      expect(find.textContaining('HTTP 403'), findsOneWidget);
      expect(retry, findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(deck.current, same(tracks.last));
      expect(deck.playing, isTrue);

      await deck.toggle();
      deck.errors.add(refusal);
      await tester.pumpAndSettle();
      await deck.jump(0);
      await deck.toggle();
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(deck.current, same(tracks.first));
      expect(deck.playing, isFalse);
      deck.errors.add('当前账号没有播放此歌曲的权限');
      await tester.pumpAndSettle();
      expect(find.textContaining('没有播放此歌曲的权限'), findsOneWidget);
      expect(retry, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final size in [
    const Size(1080, 720),
    const Size(360, 740),
    const Size(640, 460),
  ]) {
    testWidgets('import, queue, transport and search at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _Deck();
      final library = _Library();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (ref) async => (
                library: library,
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      if (size.width >= 640) {
        final rail = find.byKey(const ValueKey('desktop-navigation-rail'));
        expect(tester.getSize(rail).width, 76);
        expect(find.bySemanticsLabel('XLMusic'), findsOneWidget);
        expect(
          find.descendant(of: rail, matching: find.byType(Text)),
          findsNothing,
        );
        final favorite = find.byKey(const ValueKey('nav-favorites'));
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: tester.getCenter(favorite));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        final hint = find.text('我喜欢的');
        expect(hint, findsOneWidget);
        expect(
          tester.getTopLeft(hint).dx,
          greaterThan(tester.getTopRight(rail).dx),
        );
        await pointer.removePointer();
        await tester.pumpAndSettle();
        expect(hint, findsNothing);
      }
      expect(find.text('添加音乐'), findsOneWidget);
      await tester.tap(find.text('添加音乐'));
      await tester.pumpAndSettle();
      expect(find.text('春天'), findsOneWidget);
      await tester.tap(find.text('春天'));
      await tester.pumpAndSettle();
      expect(deck.current?.title, '春天');
      void expectEdgeControls(Finder surface) {
        Finder inSurface(Finder child) =>
            find.descendant(of: surface, matching: child);
        final play = tester.getRect(
          inSurface(find.byTooltip(RegExp(r'^(播放|暂停)$'))),
        );
        final seek = tester.getRect(
          inSurface(find.byKey(const ValueKey('seek-slider'))),
        );
        final center = size.width / 2;
        expect(play.center.dx, closeTo(center, .01));
        expect(seek.center.dx, closeTo(center, .01));
        expect(seek.center.dy - tester.getTopLeft(surface).dy, closeTo(2, .01));
        expect(seek.width, closeTo(size.width, .01));
        expect(seek.bottom, lessThanOrEqualTo(play.top));
        final clock = tester.getRect(inSurface(find.text('3:30')));
        expect(clock.center.dy, closeTo(play.center.dy, 1));
        final volume = tester.getRect(
          inSurface(find.byKey(const ValueKey('playback-volume-control'))),
        );
        final mode = tester.getRect(
          inSurface(find.byKey(const ValueKey('transport-play-mode'))),
        );
        expect(mode.right, lessThan(play.left));
        expect(volume.left, greaterThan(play.right));
      }

      expectEdgeControls(find.byType(Transport));
      final shelf = find.byKey(const ValueKey('fixed-playing-art'));
      final shelfDisc = find.descendant(
        of: shelf,
        matching: find.byKey(const ValueKey('sleeve-disc')),
      );
      double discOffset() => tester.getTopLeft(shelfDisc).dx;
      final playingOffset = discOffset();
      await tester.tap(find.byTooltip('下一首'));
      await tester.pumpAndSettle();
      expect(deck.current?.title, '夜曲');
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      expect(deck.playing, false);
      expect(discOffset(), lessThan(playingOffset));
      await tester.tap(find.byTooltip('筛选本地音乐'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '春');
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pumpAndSettle();
      expect(find.text('夜曲'), findsOneWidget);
      await tester.tap(find.byTooltip('打开播放队列'));
      await tester.pumpAndSettle();
      expect(find.text('夜曲'), findsWidgets);
      final stage = find.byKey(const ValueKey('play-queue-stage'));
      expect(tester.getSize(stage).width, size.width);
      expect(shelf, findsNothing);
      expect(find.byTooltip('关闭播放队列'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(stage, findsNothing);
      expect(shelf, findsOneWidget);
      final shelfRect = tester.getRect(shelf);
      expect(find.text('夜曲'), findsOneWidget);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: tester.getCenter(shelf));
      await tester.pumpAndSettle();
      final shelfScale = find.descendant(
        of: shelf,
        matching: find.byType(AnimatedScale),
      );
      expect(tester.widget<AnimatedScale>(shelfScale).scale, greaterThan(1.0));
      await pointer.removePointer();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedScale>(shelfScale).scale, 1.0);
      await tester.tap(
        find.descendant(
          of: shelf,
          matching: find.byKey(const ValueKey('sleeve-cover-art')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      final sheet = find.byKey(const ValueKey('now-playing-sheet'));
      final opening = tester.getRect(sheet);
      expect(opening.left, 0);
      expect(opening.top, greaterThan(0));
      expect(opening.width, closeTo(size.width, .01));
      await tester.pumpAndSettle();
      final opened = tester.getRect(sheet);
      expectEdgeControls(find.byType(NowPlayingControls));
      expect(find.text('管理歌词源'), findsWidgets);
      expect(deck.current?.title, '夜曲');
      final handle = find.byKey(const ValueKey('now-playing-drag-handle'));
      expect(handle, findsOneWidget);

      final kind = size.width >= 640
          ? PointerDeviceKind.mouse
          : PointerDeviceKind.touch;
      final drag = await tester.startGesture(
        tester.getCenter(handle),
        kind: kind,
      );
      await drag.moveBy(
        const Offset(0, 30),
        timeStamp: const Duration(milliseconds: 100),
      );
      await drag.moveBy(
        Offset(0, size.height * .36),
        timeStamp: const Duration(milliseconds: 240),
      );
      await tester.pump();
      final moving = tester.getRect(sheet);
      expect(moving.left, opened.left);
      expect(moving.top, greaterThan(opened.top + 40));
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.getRect(sheet), moving);
      await drag.up(timeStamp: const Duration(milliseconds: 460));
      await tester.pump();
      expect(tester.getRect(sheet).top, closeTo(moving.top, .01));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(sheet).top, lessThan(moving.top - 8));
      await tester.pumpAndSettle();
      expect(tester.getRect(sheet), opened);

      final body = size.width >= 640
          ? find.descendant(
              of: sheet,
              matching: find.byKey(const ValueKey('sleeve-cover-art')),
            )
          : find.descendant(of: sheet, matching: find.byTooltip('播放'));
      await tester.fling(body, const Offset(0, 240), 1600, deviceKind: kind);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.text('夜曲'), findsOneWidget);

      await tester.tap(find.byTooltip('查看歌词'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      final transportOpening = tester.getRect(sheet);
      expect(transportOpening.top, closeTo(opening.top, .01));
      expect(transportOpening.left, opening.left);
      await tester.pumpAndSettle();
      await deck.step(1);
      await tester.pumpAndSettle();
      expect(deck.current?.title, '春天');
      final closeDrag = await tester.startGesture(
        tester.getCenter(handle),
        kind: kind,
      );
      await closeDrag.moveBy(
        const Offset(0, 30),
        timeStamp: const Duration(milliseconds: 100),
      );
      await closeDrag.moveBy(
        Offset(0, size.height * .58),
        timeStamp: const Duration(milliseconds: 560),
      );
      await tester.pump();
      final pulled = tester.getRect(sheet);
      expect(pulled.top - opened.top, greaterThan(opened.height / 2));
      await closeDrag.up(timeStamp: const Duration(milliseconds: 780));
      await tester.pump();
      expect(tester.getRect(sheet).top, closeTo(pulled.top, .01));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(sheet).top, greaterThan(pulled.top + 8));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);

      await tester.tap(find.byTooltip('查看歌词'));
      await tester.pumpAndSettle();
      final originalTracks = deck.tracks;
      final queueButton = find.byKey(
        const ValueKey('now-playing-queue-button'),
      );
      final playingControls = find.byType(NowPlayingControls);
      final playButton = find.descendant(
        of: playingControls,
        matching: find.byTooltip(RegExp(r'^(播放|暂停)$')),
      );
      final queueButtonRect = tester.getRect(queueButton);
      final playCenter = tester.getCenter(playButton);
      expect(queueButtonRect.center.dy, closeTo(playCenter.dy, 1));
      expect(playCenter.dx, closeTo(size.width / 2, .01));
      expect(size.width - queueButtonRect.right, inInclusiveRange(12, 24));
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      final playingQueue = find.byKey(
        const ValueKey('now-playing-queue-stage'),
      );
      expect(playingQueue, findsOneWidget);
      expect(sheet, findsNothing);
      await tester.tap(
        find.descendant(of: playingQueue, matching: find.text('夜曲')),
      );
      await tester.pumpAndSettle();
      expect(deck.current?.title, '夜曲');
      expect(deck.tracks, same(originalTracks));
      await tester.tap(find.byTooltip('关闭播放队列'));
      await tester.pumpAndSettle();
      expect(playingQueue, findsNothing);
      expect(sheet, findsOneWidget);
      expect(deck.current?.title, '夜曲');

      if (size.width >= 640) {
        final trackpad = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        final grip = tester.getCenter(handle);
        await trackpad.panZoomStart(grip);
        await trackpad.panZoomUpdate(
          grip,
          pan: const Offset(0, 32),
          timeStamp: const Duration(milliseconds: 100),
        );
        await trackpad.panZoomUpdate(
          grip,
          pan: Offset(0, size.height * .62),
          timeStamp: const Duration(milliseconds: 560),
        );
        await tester.pump();
        final beforeRelease = tester.getRect(sheet);
        expect(beforeRelease.top, greaterThan(opened.height / 2));
        await trackpad.panZoomEnd(timeStamp: const Duration(milliseconds: 600));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getRect(sheet).top, greaterThan(beforeRelease.top + 8));
        await tester.pumpAndSettle();
        expect(sheet, findsNothing);
        await tester.tap(find.byTooltip('查看歌词'));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('收起播放页'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final closing = tester.getRect(sheet);
      expect(closing.left, 0);
      expect(closing.top, greaterThan(opened.top));
      await tester.pumpAndSettle();
      expect(handle, findsNothing);
      expect(deck.current?.title, '夜曲');
      await deck.step(1);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await tester.pumpAndSettle();
      expect(tester.getRect(shelf), shelfRect);
      await tester.tap(find.byKey(const ValueKey('nav-history')));
      await tester.pumpAndSettle();
      expect(tester.getRect(shelf), shelfRect);
      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await tester.pumpAndSettle();
      expect(shelf, findsNothing);
      await tester.ensureVisible(find.text('关于与更新').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('当前版本'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      deck.dispose();
    });
  }

  testWidgets(
    'Space reaches text input and toggles playback after leaving search',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _Deck();
      final library = _Library()..files.add(song('Night Song'));
      addTearDown(deck.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (ref) async => (
                library: library,
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      await deck.open(library.files, 0);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('global-search-entry')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('global-music-search-field'));
      await tester.enterText(field, 'Night');
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.space), isFalse);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Night ',
          selection: TextSelection.collapsed(offset: 6),
        ),
      );
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, 'Night ');
      expect(deck.playing, isTrue);

      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await tester.pumpAndSettle();
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.space), isTrue);
      await tester.pump();
      expect(deck.playing, isFalse);
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.space), isTrue);
      await tester.pumpAndSettle();
      expect(deck.playing, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('an old response cannot replace a newer search', () async {
    final slow = Completer<List<LibraryTrack>>();
    final catalog = Catalog(_LateLibrary(slow));
    final first = catalog.reload();
    catalog.query = '春天';
    await catalog.reload();
    slow.complete([song('夜曲')]);
    await first;
    expect(catalog.tracks.single.title, '春天');
    catalog.dispose();
  });

  testWidgets(
    'empty hero, sources, updates, play-all, volume and position motion',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _Deck();
      final library = _Library();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (ref) async => (
                library: library,
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Empty state displays sculptural turntable hero stage.
      expect(find.byType(AcousticHeroStage), findsOneWidget);
      expect(find.text('把喜欢的音乐放进来'), findsOneWidget);

      final highlight = find.byKey(const ValueKey('sidebar-sliding-highlight'));
      final libraryNav = find.byKey(const ValueKey('nav-library'));
      final historyNav = find.byKey(const ValueKey('nav-history'));
      final railMouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await railMouse.addPointer(location: tester.getCenter(historyNav));
      await tester.pumpAndSettle();
      expect(highlight, findsOneWidget);
      expect(
        tester.getCenter(highlight).dy,
        closeTo(
          tester
              .getCenter(
                find.descendant(of: historyNav, matching: find.byType(Icon)),
              )
              .dy,
          1,
        ),
      );
      await railMouse.removePointer();
      await tester.pumpAndSettle();
      final hoverFade = find.ancestor(
        of: highlight,
        matching: find.byType(AnimatedOpacity),
      );
      expect(tester.widget<AnimatedOpacity>(hoverFade).opacity, 0);
      expect(
        tester
            .widget<Semantics>(
              find
                  .descendant(of: libraryNav, matching: find.byType(Semantics))
                  .first,
            )
            .properties
            .selected,
        true,
      );

      expect(find.byKey(const ValueKey('nav-queue')), findsNothing);
      // The empty queue floats above the library and can be dismissed.
      await tester.tap(find.byTooltip('打开播放队列'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final fade = find.byKey(const ValueKey('queue-surface-fade'));
      final stage = find.byKey(const ValueKey('play-queue-stage'));
      expect(
        tester.widget<FadeTransition>(fade).opacity.value,
        inExclusiveRange(0, 1),
      );
      final area = tester.getRect(stage);
      await tester.pumpAndSettle();
      expect(find.text('播放歌曲后，队列会显示在这里'), findsOneWidget);
      expect(tester.getRect(stage), area);

      await tester.tap(find.byTooltip('关闭播放队列'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.widget<FadeTransition>(fade).opacity.value,
        inExclusiveRange(0, 1),
      );
      expect(tester.getRect(stage), area);
      await tester.pumpAndSettle();
      expect(find.text('把喜欢的音乐放进来'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await tester.pumpAndSettle();
      final words = find.byKey(const ValueKey('settings-word-lyrics'));
      final romanization = find.byKey(
        const ValueKey('settings-lyric-romanization'),
      );
      expect(tester.widget<Switch>(words).value, isTrue);
      await tester.ensureVisible(words);
      await tester.pumpAndSettle();
      await tester.tap(words);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(words).value, isFalse);
      await tester.ensureVisible(romanization);
      await tester.pumpAndSettle();
      await tester.tap(romanization);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(romanization).value, isTrue);
      await tester.ensureVisible(find.byKey(const ValueKey('nav-plugins')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-plugins')));
      await tester.pumpAndSettle();
      expect(find.text('插件中心'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('nav-library')));
      await tester.pumpAndSettle();

      // Import tracks and use desktop play-all action.
      await tester.tap(find.text('添加音乐'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(deck.queueStarts, 1);
      expect(deck.current?.title, '春天');
      expect(deck.playing, true);
      expect(find.byType(LiveEqGlyph), findsWidgets);

      // Advance playback position — spins vinyl & updates clock cleanly.
      deck.position.value = const Duration(seconds: 65);
      await tester.pumpAndSettle();
      expect(find.text('1:05'), findsOneWidget);
      final discs = find.descendant(
        of: find.byType(SpinningVinyl),
        matching: find.byType(Transform),
      );
      expect(discs, findsWidgets);
      expect(
        tester
            .widgetList<Transform>(discs)
            .any((transform) => transform.transform.entry(1, 0).abs() > .01),
        isTrue,
      );

      // Step forward & backward to exercise directional track transitions.
      await tester.tap(find.byTooltip('下一首'));
      await tester.pumpAndSettle();
      expect(deck.current?.title, '夜曲');
      await tester.tap(find.byTooltip('上一首'));
      await tester.pumpAndSettle();
      expect(deck.current?.title, '春天');

      // The slider appears on hover, stays open during a drag, and supports mute.
      final volume = find.byKey(const ValueKey('playback-volume-control'));
      final volumeSlider = find.byKey(const ValueKey('vertical-volume-slider'));
      expect(volumeSlider, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(volume));
      await tester.pump(const Duration(milliseconds: 160));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomRight(volumeSlider).dy,
        lessThan(tester.getTopLeft(volume).dy),
      );
      final fill = find.byKey(const ValueKey('volume-fill'));
      double fillLevel() =>
          (tester.getBottomRight(fill).dy - tester.getTopLeft(fill).dy) /
          tester.getSize(fill).height;
      final initialFill = fillLevel();
      await tester.tapAt(tester.getCenter(volumeSlider) - const Offset(0, 15));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(fillLevel(), lessThan(initialFill));
      expect(fillLevel(), greaterThan(deck.volume / 100));
      await tester.pumpAndSettle();
      expect(fillLevel(), closeTo(deck.volume / 100, .001));

      final sliderCenter = tester.getCenter(volumeSlider);
      await mouse.moveTo(sliderCenter);
      await mouse.down(sliderCenter);
      await mouse.moveTo(sliderCenter + const Offset(80, 23));
      await tester.pump(const Duration(milliseconds: 250));
      expect(volumeSlider, findsOneWidget);
      expect(deck.volume, lessThan(99));
      await mouse.moveTo(sliderCenter);
      await mouse.up();
      await tester.pumpAndSettle();
      final restore = deck.volume;
      await tester.tap(find.byTooltip('静音 / 恢复音量'));
      await tester.pumpAndSettle();
      expect(deck.volume, 0);
      await tester.tap(find.byTooltip('静音 / 恢复音量'));
      await tester.pumpAndSettle();
      expect(deck.volume, restore);
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('transport-play-mode'))),
      );
      await tester.pump(const Duration(milliseconds: 115));
      await tester.pumpAndSettle();
      expect(volumeSlider, findsNothing);
      expect(find.text('列表循环'), findsOneWidget);
      await mouse.moveTo(tester.getCenter(volume));
      await tester.pump(const Duration(milliseconds: 115));
      await tester.pumpAndSettle();
      expect(volumeSlider, findsOneWidget);
      expect(find.text('列表循环'), findsNothing);
      await mouse.removePointer();
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      expect(volumeSlider, findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      deck.dispose();
    },
  );

  testWidgets('respects reduced motion (disableAnimations) across flows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final deck = _Deck();
    final library = _Library();
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 740),
          disableAnimations: true,
        ),
        child: ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (ref) async => (
                library: library,
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: const MusicApp(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final ctx = tester.element(find.byType(AcousticHeroStage));
    expect(Motion.reduced(ctx), isTrue);
    expect(Motion.duration(ctx, Motion.smooth), Duration.zero);

    await tester.tap(find.text('添加音乐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('春天'));
    await tester.pumpAndSettle();
    expect(deck.playing, isTrue);

    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    expect(deck.playing, isFalse);

    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('关于与更新').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('当前版本'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    deck.dispose();
  });

  testWidgets('preferred lyric source follows the interface language', (
    tester,
  ) async {
    appLanguage.value = AppLanguage.english;
    addTearDown(() => appLanguage.value = AppLanguage.chinese);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final deck = _Deck();
    final library = _Library();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          servicesProvider.overrideWith(
            (ref) async => (
              library: library,
              deck: deck,
              sources: SourceStore(Directory.systemTemp),
            ),
          ),
        ],
        child: const MusicApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await tester.pumpAndSettle();
    final lyrics = tester
        .widget<SettingsPage>(find.byType(SettingsPage))
        .lyrics;
    await lyrics.initialized;
    await lyrics.install(LyricSource.values);
    await lyrics.setPreferredSource(LyricSource.soda);
    await tester.pumpAndSettle();
    final picker = find.byKey(const ValueKey('settings-lyric-priority'));
    await tester.ensureVisible(picker);
    await tester.pumpAndSettle();
    expect(find.text('Soda Music'), findsWidgets);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    for (final label in [
      'NetEase Cloud Music',
      'QQ Music',
      'KuGou Music',
      'LRCLIB',
      'AMLL DB',
    ]) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text('NetEase Cloud Music').last);
    await tester.pumpAndSettle();
    expect(lyrics.preferredSource, LyricSource.netease);
    appLanguage.value = AppLanguage.chinese;
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: picker, matching: find.text('网易云音乐')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    deck.dispose();
  });

  testWidgets('defaults to light mode and switches appearance on desktop', (
    tester,
  ) async {
    appearance.value = ThemeMode.light;
    addTearDown(() => appearance.value = ThemeMode.light);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final deck = _Deck();
    final library = _Library();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          servicesProvider.overrideWith(
            (ref) async => (
              library: library,
              deck: deck,
              sources: SourceStore(Directory.systemTemp),
            ),
          ),
        ],
        child: const MusicApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(appearance.value, ThemeMode.light);
    expect(
      Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
      Brightness.light,
    );

    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('夜间').first);
    await tester.pumpAndSettle();
    expect(appearance.value, ThemeMode.dark);
    expect(
      Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
      Brightness.dark,
    );

    await tester.tap(find.text('跟随系统').first);
    await tester.pumpAndSettle();
    expect(appearance.value, ThemeMode.system);

    await tester.tap(find.text('白天').first);
    await tester.pumpAndSettle();
    expect(appearance.value, ThemeMode.light);
    expect(
      Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
      Brightness.light,
    );

    addTearDown(() => appLanguage.select(AppLanguage.chinese));
    await tester.tap(find.byKey(const ValueKey('settings-interface-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.header == true,
        ),
        matching: find.text('Settings'),
      ),
      findsOneWidget,
    );
    expect(find.text('Cache management'), findsOneWidget);
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    appLanguage.observeSystem(tester.binding);
    final languageMenu = find.byKey(
      const ValueKey('settings-interface-language'),
    );
    await tester.tap(languageMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Follow system').last);
    await tester.pumpAndSettle();
    expect(appLanguage.selection, isNull);
    expect(
      find.descendant(of: languageMenu, matching: find.text('Follow system')),
      findsOneWidget,
    );
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'TW')];
    await tester.pumpAndSettle();
    expect(find.text('界面语言'), findsOneWidget);
    expect(
      find.descendant(of: languageMenu, matching: find.text('跟随系统')),
      findsOneWidget,
    );
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'GB')];
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('global-search-entry')));
    await tester.pumpAndSettle();
    expect(
      find.text('Search songs, artists, albums or playlists'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('global-search-playlists')),
      findsOneWidget,
    );
    final field = find.byKey(const ValueKey('global-music-search-field'));
    final modes = find.byKey(const ValueKey('global-search-modes'));
    expect(tester.getSize(field).height, tester.getSize(modes).height);
    await appLanguage.select(AppLanguage.chinese);
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    deck.dispose();
  });

  testWidgets('switches appearance from settings on mobile', (tester) async {
    appearance.value = ThemeMode.light;
    addTearDown(() => appearance.value = ThemeMode.light);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final deck = _Deck();
    final library = _Library();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          servicesProvider.overrideWith(
            (ref) async => (
              library: library,
              deck: deck,
              sources: SourceStore(Directory.systemTemp),
            ),
          ),
        ],
        child: const MusicApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('夜间').last);
    await tester.pumpAndSettle();
    expect(appearance.value, ThemeMode.dark);
    expect(
      Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
      Brightness.dark,
    );

    expect(find.text('外观主题'), findsOneWidget);
    final historySetting = find.byKey(
      const ValueKey('settings-record-history'),
    );
    expect(tester.widget<Switch>(historySetting).value, isTrue);
    await tester.ensureVisible(historySetting);
    await tester.pumpAndSettle();
    await tester.tap(historySetting);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(historySetting).value, isFalse);
    expect(find.text('为本地歌曲查找封面'), findsOneWidget);
    final followTheme = find.descendant(
      of: find.byType(AppearanceSegmentedControl),
      matching: find.text('跟随系统'),
    );
    await tester.ensureVisible(followTheme);
    await tester.pumpAndSettle();
    await tester.tap(followTheme);
    await tester.pumpAndSettle();
    expect(appearance.value, ThemeMode.system);
    await tester.tap(find.text('白天').last);
    await tester.pumpAndSettle();
    expect(appearance.value, ThemeMode.light);

    await tester.pumpWidget(const SizedBox.shrink());
    deck.dispose();
  });

  for (final size in [
    const Size(320, 640),
    const Size(393, 852),
    const Size(640, 460),
    const Size(810, 480),
    const Size(1100, 740),
    const Size(1440, 900),
  ]) {
    testWidgets('empty import CTA visible in light & dark at $size', (
      tester,
    ) async {
      appearance.value = ThemeMode.light;
      addTearDown(() => appearance.value = ThemeMode.light);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final deck = _Deck();
      final library = _Library();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (ref) async => (
                library: library,
                deck: deck,
                sources: SourceStore(Directory.systemTemp),
              ),
            ),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('添加音乐').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      appearance.value = ThemeMode.dark;
      await tester.pumpAndSettle();
      expect(find.text('添加音乐').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      deck.dispose();
    });
  }

  testWidgets('TactilePress animates press when wrapping FilledButton', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(Brightness.light),
        home: Scaffold(
          body: Center(
            child: TactilePress(
              pressedScale: 0.92,
              child: FilledButton(
                onPressed: () => tapped = true,
                child: const Text('测试按压'),
              ),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('测试按压')),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final pressedScale = tester
        .widget<AnimatedScale>(find.byType(AnimatedScale).first)
        .scale;
    expect(pressedScale, 0.92);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(tapped, isTrue);
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale).first).scale,
      1.0,
    );
  });
}

class _LateLibrary extends _Library {
  _LateLibrary(this.slow);
  final Completer<List<LibraryTrack>> slow;
  @override
  Future<List<LibraryTrack>> search(String query, int offset, int limit) =>
      query.isEmpty ? slow.future : Future.value([song(query)]);
}
