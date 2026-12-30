import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/collection_page.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/home.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/plugin_features.dart';
import 'package:xl_music/src/sources.dart';

class _Library implements Library {
  final songs = [
    for (final title in ['North', 'South'])
      LibraryTrack(
        path: '/offline/$title.flac',
        title: title,
        album: 'Atlas',
        artist: 'Piano',
        durationMs: 240000,
      ),
  ];

  @override
  Future<int?> pick({required bool folder}) async => 0;

  @override
  Future<void> remove(LibraryTrack track) async {}

  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => songs
      .where((track) => track.title.contains(query))
      .skip(offset)
      .take(limit)
      .toList();
}

class _Deck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    index = start;
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> jump(int target) async => index = target;
  @override
  Future<void> toggle() async => playing = !playing;
  @override
  Future<void> seek(Duration value) async => position.value = value;
  @override
  Future<void> setVolume(double value) async => volume = value;
}

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _nav(String id) => _key('nav-$id');
Finder _icon(Finder nav) =>
    find.descendant(of: nav, matching: find.byType(Icon));

bool _selected(WidgetTester tester, Finder nav) =>
    tester
        .widget<Semantics>(
          find.descendant(of: nav, matching: find.byType(Semantics)).first,
        )
        .properties
        .selected ==
    true;

Map<String, Object> _shortcut(
  String id,
  String label,
  String icon,
  String command,
) => {
  'slot': 'navigation',
  'op': 'add',
  'id': id,
  'label': label,
  'icon': icon,
  'command': command,
};

void main() {
  final root = File('Cargo.toml').existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  File sample(String name) =>
      File(p.join(root.path, 'sdk', 'examples', '$name.xlplugin'));
  final target =
      Platform.environment['CARGO_TARGET_DIR'] ?? p.join(root.path, 'target');
  final worker = p.join(
    Platform.environment['XL_TEST_BUNDLE_DIR'] ?? p.join(target, 'debug'),
    Platform.isWindows ? 'xl-source-worker.exe' : 'xl-source-worker',
  );
  late Directory temp;
  late SourceStore store;
  late _Deck deck;
  late _Library library;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('xl-plugin-navigation-');
    store = SourceStore(temp, workerPath: worker);
    // Finish first-run migration with real file I/O before the widget test
    // enters its fake clock and starts installing and removing plugins.
    expect((await store.inventory()).sources, isEmpty);
    deck = _Deck();
    library = _Library();
  });

  tearDown(() async {
    deck.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> pumpHome(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1180, 830);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: musicTheme(),
        home: Home(
          library: library,
          deck: deck,
          sources: store,
          lyricProviders: const [],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Use the real manifest validator and normal install notifications. No
  // account or device is required, and the only catalog data is in the SDK.
  Future<SourceInfo> install(
    WidgetTester tester, {
    String example = 'studio',
    List<Map<String, Object>>? changes,
  }) async {
    final info = await tester.runAsync(() async {
      var file = sample(example);
      if (changes != null) {
        final package =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final manifest = package['manifest'] as Map<String, dynamic>;
        manifest['contributes'] = changes;
        final permissions = manifest['permissions'] as List;
        if (!permissions.contains('ui.extend')) permissions.add('ui.extend');
        file = await File(p.join(temp.path, 'test.xlplugin'))
            .writeAsString(jsonEncode(package));
      }
      final info = await store.inspect(file);
      await store.install(info);
      return info;
    });
    await tester.pumpAndSettle();
    return info!;
  }

  testWidgets(
    'bundled Sense can be reviewed, installed, opened from playlists and disabled',
    (tester) async {
      library.songs.add(
        const LibraryTrack(
          path: '/demo/quiet.flac',
          title: '安静',
          artist: 'A',
          album: 'Steel',
          durationMs: 123000,
        ),
      );
      await pumpHome(tester);
      final nav = _nav('org.xlmusic.sense:sense');
      expect(nav, findsNothing);
      Future<void> waitFor(Finder finder) async {
        final clock = Stopwatch()..start();
        while (finder.evaluate().isEmpty ||
            find.byType(LinearProgressIndicator).evaluate().isNotEmpty) {
          if (clock.elapsed > const Duration(seconds: 10)) {
            fail('Not visible: $finder');
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
      }

      await tester.tap(_nav('plugins'));
      await waitFor(_key('install-sense'));
      await tester.tap(_key('install-sense'));
      await waitFor(find.text('安装并启用'));
      expect(find.textContaining('recommend.rank'), findsOneWidget);
      expect(nav, findsNothing);
      await tester.tap(find.text('安装并启用'));
      await waitFor(nav);
      await tester.tap(_nav('playlists'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('XL Sense').hitTestable().last);
      await waitFor(_key('sense-more'));
      await tester.tap(_key('sense-more'));
      await tester.pumpAndSettle();
      expect(find.text('保存歌单'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(_selected(tester, nav), isTrue);
      expect(_key('sense-generate'), findsOneWidget);
      expect(find.text('安静'), findsWidgets);
      expect(deck.current, isNull);
      final info = await tester.runAsync(
        () async => (await store.list()).single,
      );
      await tester.runAsync(() => store.setEnabled(info!, false));
      await tester.pumpAndSettle();
      expect(nav, findsNothing);
      expect(_key('sense-generate'), findsNothing);
      expect(_selected(tester, _nav('library')), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'installed classifier opens, previews and saves a local playlist; disabling removes the entry',
    (tester) async {
      library.songs.add(
        const LibraryTrack(
          path: '/sample/jazz.flac',
          title: '夜曲',
          artist: 'A',
          album: 'Jazz Session',
          durationMs: 120000,
        ),
      );
      await pumpHome(tester);
      final info = await install(tester, example: 'classifier');
      final nav = _nav('org.xlmusic.classifier:classify');
      Future<void> waitFor(String key) async {
        final timer = Stopwatch()..start();
        while (_key(key).evaluate().isEmpty) {
          if (timer.elapsed > const Duration(seconds: 6)) fail('Missing $key');
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.pumpAndSettle();
      }

      await tester.tap(nav);
      await waitFor('classifier-start');
      expect(_selected(tester, nav), isTrue);
      await tester.tap(_key('classifier-start'));
      await waitFor('classifier-save');
      expect(_key('classifier-include-爵士'), findsOneWidget);
      await tester.tap(_key('classifier-save'));
      await waitFor('classifier-playlists');
      await tester.tap(_key('classifier-playlists'));
      await tester.pumpAndSettle();
      expect(find.text('AI · 爵士'), findsOneWidget);
      await tester.tap(nav);
      await waitFor('classifier-start');
      await tester.runAsync(() => store.setEnabled(info, false));
      await tester.pumpAndSettle();
      expect(nav, findsNothing);
      expect(_key('classifier-start'), findsNothing);
      expect(_selected(tester, _nav('library')), isTrue);
    },
  );

  testWidgets(
    'studio adds a selectable album shortcut and restores hidden entries live',
    (tester) async {
      await pumpHome(tester);
      final history = _nav('history');
      final albums = _nav('org.xlmusic.studio:albums');
      final local = _nav('library');
      expect(history, findsOneWidget);
      expect(albums, findsNothing);
      final info = await install(tester);
      expect(history, findsNothing);
      expect(albums, findsOneWidget);
      expect(
        tester.getCenter(albums).dy,
        greaterThan(tester.getCenter(_key('global-search-entry')).dy),
      );
      expect(tester.getCenter(albums).dy, lessThan(tester.getCenter(local).dy));
      expect(tester.widget<Icon>(_icon(albums)).icon, Icons.album_rounded);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(albums));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(_key('sidebar-sliding-highlight')).dy,
        closeTo(tester.getCenter(_icon(albums)).dy, 1),
      );
      expect(_selected(tester, local), isTrue);
      await mouse.removePointer();
      await tester.pumpAndSettle();

      await tester.tap(albums);
      await tester.pumpAndSettle();
      expect(
        tester.widget<CollectionPage>(find.byType(CollectionPage)).section,
        CollectionSection.albums,
      );
      expect(_selected(tester, albums), isTrue);
      expect(_selected(tester, local), isFalse);
      await tester.runAsync(() => store.setEnabled(info, false));
      await tester.pumpAndSettle();
      expect(history, findsOneWidget);
      expect(albums, findsNothing);
      expect(_selected(tester, local), isTrue);
      await tester.runAsync(() => store.setEnabled(info, true));
      await tester.pumpAndSettle();
      expect(history, findsNothing);
      expect(_selected(tester, albums), isTrue);
      await tester.runAsync(() => store.uninstall(info));
      await tester.pumpAndSettle();
      expect(albums, findsNothing);
      expect(history, findsOneWidget);
      expect(_nav('settings'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'reordered icon and renamed entry keep their behavior and settings stays reachable',
    (tester) async {
      await pumpHome(tester);
      await install(
        tester,
        changes: [
          {
            'slot': 'navigation',
            'op': 'modify',
            'id': 'history',
            'label': '足迹',
            'icon': 'clock',
            'position': 0,
          },
          {'slot': 'navigation', 'op': 'remove', 'id': 'search'},
          _shortcut('artists', '表演者', 'artist', 'open.artists'),
          _shortcut('other', '另一入口', 'star', 'open.artists'),
          _shortcut('random', '随机播放', 'shuffle', 'play.shuffle'),
          _shortcut('queue', '队列', 'queue', 'open.queue'),
        ],
      );
      final history = _nav('history');
      expect(_key('global-search-entry'), findsNothing);
      // material_ui's Tooltip is separate from Flutter's Material Tooltip.
      // The rail supplies its own Semantics and opts out of RawTooltip's.
      expect(
        tester
            .widget<Tooltip>(
              find.descendant(of: history, matching: find.byType(Tooltip)),
            )
            .message,
        '足迹',
      );
      expect(tester.widget<Icon>(_icon(history)).icon, Icons.schedule_rounded);
      expect(
        tester.getCenter(history).dy,
        lessThan(tester.getCenter(_nav('library')).dy),
      );
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(
        tester.widget<CollectionPage>(find.byType(CollectionPage)).section,
        CollectionSection.history,
      );
      await tester.tap(_nav('org.xlmusic.studio:artists'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CollectionPage>(find.byType(CollectionPage)).section,
        CollectionSection.artists,
      );
      final alternate = _nav('org.xlmusic.studio:other');
      expect(_selected(tester, alternate), isFalse);
      await tester.tap(alternate);
      await tester.pumpAndSettle();
      expect(_selected(tester, alternate), isTrue);
      expect(_selected(tester, _nav('org.xlmusic.studio:artists')), isFalse);
      await tester.tap(_nav('org.xlmusic.studio:queue'));
      await tester.pumpAndSettle();
      expect(_key('play-queue-stage'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭播放队列'));
      await tester.pumpAndSettle();
      expect(deck.current, isNull);

      tester.view.physicalSize = const Size(360, 740);
      await tester.pumpAndSettle();
      expect(_key('global-search-entry'), findsNothing);
      expect(find.text('足迹'), findsOneWidget);
      expect(_nav('settings').hitTestable(), findsOneWidget);
      await tester.tap(_nav('settings'));
      await tester.pumpAndSettle();
      expect(find.text('足迹'), findsOneWidget);
      tester.view.physicalSize = const Size(1180, 830);
      await tester.pumpAndSettle();
      await tester.tap(_nav('org.xlmusic.studio:random'));
      await tester.pump();
      expect(deck.mode, PlayMode.shuffle);
      expect(deck.tracks, orderedEquals(library.songs));
      expect(deck.playing, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'queue route opens artist search, replaces edited queries and rejects removed commands',
    (tester) async {
      await pumpHome(tester);
      final info = await install(
        tester,
        changes: [
          _shortcut('player', '播放页', 'play', 'open.player'),
          {
            'slot': 'trackMenu',
            'op': 'add',
            'id': 'artist',
            'label': '搜索歌手',
            'icon': 'artist',
            'command': 'search.artist',
          },
          {
            'slot': 'trackMenu',
            'op': 'add',
            'id': 'song',
            'label': '搜索歌曲',
            'icon': 'search',
            'command': 'search.title',
          },
        ],
      );
      deck.tracks = library.songs;
      await tester.tap(_nav('org.xlmusic.studio:player'));
      await tester.pumpAndSettle();
      await tester.tap(_key('now-playing-queue-button'));
      await tester.pumpAndSettle();
      final stage = _key('now-playing-queue-stage');
      final field = _key('global-music-search-field');
      List<TrackCommand> commands(Finder target) => trackCommands(
        tester.element(target),
        title: 'North',
        artist: 'Piano',
        album: 'Atlas',
      );
      commands(stage).first.action();
      await tester.pumpAndSettle();
      expect(stage, findsNothing);
      expect(_key('now-playing-sheet'), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, 'Piano');
      expect(tester.widget<TextField>(field).decoration!.hintText, '搜索歌手');
      await tester.enterText(field, 'edit');
      commands(field).last.action();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'North');
      expect(
        tester.widget<TextField>(field).decoration!.hintText,
        '搜索歌曲、歌手、专辑或歌单',
      );
      await tester.enterText(field, 'second');
      commands(field).last.action();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'North');
      final stale = commands(field).first.action;
      await tester.runAsync(() => store.setEnabled(info, false));
      await tester.pumpAndSettle();
      stale();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'North');
      expect(commands(field), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the studio command is usable on a local row and disappears when disabled',
    (tester) async {
      await pumpHome(tester);
      final info = await install(tester);
      final options = _key('song-options').first;
      await tester.tap(options);
      await tester.pumpAndSettle();
      expect(find.text('搜索歌手'), findsOneWidget);
      await tester.tap(find.text('搜索歌手'));
      await tester.pumpAndSettle();
      final search = tester.widget<TextField>(
        _key('global-music-search-field'),
      );
      expect(search.controller!.text, 'Piano');
      expect(search.decoration!.hintText, '搜索歌手');
      await tester.tap(_nav('library'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => store.setEnabled(info, false));
      await tester.pumpAndSettle();
      await tester.tap(options);
      await tester.pumpAndSettle();
      expect(find.text('搜索歌手'), findsNothing);
      expect(find.text('添加到歌单'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'disable removes action results under another dialog and clears search rows',
    (tester) async {
      await pumpHome(tester);
      final info = await install(tester, example: 'strings');
      final field = _key('global-music-search-field');
      final row = _key(
        'cloud-track-plugin.${info.id}-api-bwv1007-prelude-chris',
      );
      final panel = _key('plugin-action-results');

      Future<void> waitFor(Finder finder) async {
        // The plugin worker executes outside Flutter's fake scheduler.
        final timer = Stopwatch()..start();
        while (finder.evaluate().isEmpty) {
          if (timer.elapsed > const Duration(seconds: 10)) {
            fail('Timed out waiting for $finder');
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 15));
        }
        await tester.pumpAndSettle();
      }

      await tester.tap(_key('global-search-entry'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'Chris');
      await tester.pump(const Duration(milliseconds: 350));
      await waitFor(row);
      await tester.tap(
        find.descendant(of: row, matching: _key('song-options')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('同一演奏者'));
      await tester.pump();
      await waitFor(find.descendant(of: panel, matching: row));
      expect(deck.current, isNull);
      final cover = showDialog<void>(
        context: tester.element(panel),
        builder: (context) => AlertDialog(
          title: const Text('独立对话框'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('返回搜索'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => store.setEnabled(info, false));
      await tester.pumpAndSettle();
      expect(find.text('独立对话框'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('plugin-action-results'),
          skipOffstage: false,
        ),
        findsNothing,
      );
      await tester.tap(find.text('返回搜索'));
      await tester.pumpAndSettle();
      await cover;
      expect(tester.widget<TextField>(field).controller!.text, 'Chris');
      expect(row, findsNothing);
      expect(panel, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'platform shortcuts select their own catalog and do not hijack native navigation',
    (tester) async {
      await pumpHome(tester);
      final studio = await install(tester);
      final info = await install(
        tester,
        example: 'strings',
        changes: [
          _shortcut('mine', '弦音歌单', 'playlist', 'open.platformPlaylists'),
          _shortcut('liked', '弦音喜欢', 'heart', 'open.platformFavorites'),
        ],
      );
      for (final (nav, section) in [
        ('mine', CollectionSection.playlists),
        ('liked', CollectionSection.favorites),
      ]) {
        final button = _nav('${info.id}:$nav');
        await tester.tap(button);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));
        final page = tester.widget<CollectionPage>(find.byType(CollectionPage));
        expect(page.section, section);
        expect(
          (page.initialCloudSource!.platform as PluginPlatform).id,
          info.id,
        );
        expect(_selected(tester, button), isTrue);
        if (section == CollectionSection.playlists) {
          final tab = _key('playlist-mode-cloud');
          expect(
            find.descendant(of: tab, matching: find.text('我的歌单')),
            findsOneWidget,
          );
          expect(tester.widget<Icon>(_icon(tab)).icon, Icons.favorite_rounded);
          await tester.runAsync(() => store.setEnabled(studio, false));
          await tester.pump();
          expect(
            find.descendant(of: tab, matching: find.text('个人歌单')),
            findsOneWidget,
          );
          expect(
            tester.widget<Icon>(_icon(tab)).icon,
            Icons.queue_music_rounded,
          );
        }
        await tester.tap(_nav(section.name));
        await tester.pump();
        expect(
          tester
              .widget<CollectionPage>(find.byType(CollectionPage))
              .initialCloudSource,
          isNull,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
