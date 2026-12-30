import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/main.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/appearance.dart';
import 'package:xl_music/src/global_music_search.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/mobile/accounts.dart';
import 'package:xl_music/src/mobile/landing.dart';
import 'package:xl_music/src/mobile/library.dart';
import 'package:xl_music/src/mobile/neon.dart';
import 'package:xl_music/src/mobile/player.dart';
import 'package:xl_music/src/mobile/search_playlist_tile.dart';
import 'package:xl_music/src/mobile/settings.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/player_preferences.dart';
import 'package:xl_music/src/sources.dart';

const _songs = [
  LibraryTrack(
    path: '/files/hero.mp3',
    title: '夏日试音',
    artist: '星河',
    album: '我们',
    durationMs: 185000,
  ),
  LibraryTrack(
    path: '/files/second.flac',
    title: 'November Light',
    artist: 'Ben & Claire',
    album: 'North',
    durationMs: 174000,
  ),
  LibraryTrack(
    path: '/files/long.m4a',
    title: '很长的歌名会在小屏幕上优雅省略而不影响右侧按钮',
    artist: '不会被挤掉的歌手名称',
    album: '测试',
    durationMs: 241000,
  ),
];

class _PhoneLibrary implements Library {
  _PhoneLibrary({bool empty = false}) : files = empty ? [] : [..._songs];
  final List<LibraryTrack> files;
  int attempts = 0;

  @override
  Future<int?> pick({required bool folder}) async {
    switch (++attempts) {
      case 1:
        throw StateError('请授予音乐权限或改用文件夹');
      case 2:
        return null;
      case 3:
        return 0;
      default:
        files.addAll(_songs);
        return files.length;
    }
  }

  @override
  Future<void> remove(LibraryTrack track) async => files.remove(track);

  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => files
      .where(
        (t) => [
          t.title,
          t.artist,
          t.album,
        ].any((field) => field.toLowerCase().contains(query.toLowerCase())),
      )
      .skip(offset)
      .take(limit)
      .toList();
}

class _PagedLibrary extends _PhoneLibrary {
  _PagedLibrary() : super(empty: true) {
    for (var index = 0; index < 225; index++) {
      files.add(
        LibraryTrack(
          path: '/music/$index.flac',
          title: 'Index $index',
          artist: 'Soundcheck',
          album: index.isEven ? 'Even' : 'Odd',
          durationMs: 10000,
        ),
      );
    }
  }

  Completer<void>? delayNextPage;
  @override
  Future<List<LibraryTrack>> search(String query, int offset, int limit) async {
    if (query == 'Index' && offset > 0 && delayNextPage != null) {
      await delayNextPage!.future;
    }
    return super.search(query, offset, limit);
  }
}

class _PhoneDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    await jump(start);
  }

  @override
  Future<void> jump(int index) async {
    this.index = index;
    duration = Duration(milliseconds: current!.durationMs);
    position.value = Duration.zero;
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

Finder _key(String id) => find.byKey(ValueKey(id));
Finder _nav(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is NeonBottomDock || w is NeonSideRail),
  matching: find.byWidgetPredicate(
    (w) => w is NeonPress && w.semanticsLabel == label,
  ),
);

Future<void> _transition(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 450));
  await t.pump(const Duration(milliseconds: 250));
  await t.pump();
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pump();
  await t.tap(target);
  await _transition(t);
}

Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await _transition(t);
}

Future<_PhoneDeck> _start(
  WidgetTester t, {
  Size size = const Size(390, 844),
  bool empty = false,
  bool reduced = false,
  bool english = false,
  double textScale = 1,
  StartPage page = StartPage.home,
  _PhoneLibrary? source,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.platformDispatcher.textScaleFactorTestValue = textScale;
  t.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduced);
  final previous = appLanguage.selection;
  appLanguage.value = english ? AppLanguage.english : AppLanguage.chinese;
  final mode = appearance.value;
  appearance.value = english ? ThemeMode.dark : ThemeMode.light;
  final deck = _PhoneDeck();
  final folder = Directory.systemTemp.createTempSync('xl-phone-test-');
  final library = source ?? _PhoneLibrary(empty: empty);
  final preferences = PlayerPreferences(startPage: page);
  addTearDown(() async {
    deck.dispose();
    preferences.dispose();
    folder.deleteSync(recursive: true);
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
    t.platformDispatcher.clearTextScaleFactorTestValue();
    t.platformDispatcher.clearAccessibilityFeaturesTestValue();
    appearance.value = mode;
    await appLanguage.select(previous);
  });
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        servicesProvider.overrideWith(
          (_) async =>
              (deck: deck, library: library, sources: SourceStore(folder)),
        ),
      ],
      child: MusicApp(
        mobile: true,
        preferences: preferences,
        lyricProviders: const [],
      ),
    ),
  );
  await _transition(t);
  return deck;
}

void main() {
  testWidgets(
    'playlist navigation restores a scrolled list and the active field',
    (t) async {
      await _start(t);
      await _tap(t, _nav('搜索'));
      final store = t
          .widget<MobileSearchPage>(find.byType(MobileSearchPage))
          .store;
      for (var n = 0; n < 25; n++) {
        await store.createPlaylist('风景 ${n.toString().padLeft(2, "0")}');
      }
      await _transition(t);
      await _tap(t, find.text('歌单').first);
      final field = find.descendant(
        of: _key('mobile-search-field'),
        matching: find.byType(EditableText),
      );
      await t.enterText(field, '风景');
      await _transition(t);
      final rows = find.byType(MobileSearchPlaylistTile);
      await t.drag(rows.first, const Offset(0, -408));
      await _transition(t);
      final visible = rows.hitTestable().at(2);
      final name = t.widget<MobileSearchPlaylistTile>(visible).title;
      final target = find.text(name);
      final before = t.getTopLeft(target).dy;
      await t.tap(target);
      await _transition(t);
      expect(rows, findsNothing);
      await _back(t);
      expect(t.getTopLeft(target).dy, closeTo(before, 1));
      await t.tap(target);
      await _transition(t);
      await _tap(t, _nav('搜索'));
      expect(t.widget<EditableText>(field).controller.text, '风景');
      expect(t.widget<EditableText>(field).focusNode.hasFocus, isTrue);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'search playback cannot resume after leaving and returning to the tab',
    (t) async {
      final source = _PagedLibrary();
      final deck = await _start(t, source: source);
      await _tap(t, _nav('搜索'));
      final field = find.descendant(
        of: _key('mobile-search-field'),
        matching: find.byType(EditableText),
      );
      await t.enterText(field, 'Index');
      await _transition(t);
      source.delayNextPage = Completer<void>();
      await _tap(t, _key('mobile-search-play-all'));
      await _tap(t, _nav('主页'));
      await _tap(t, _nav('搜索'));
      source.delayNextPage!.complete();
      await _transition(t);
      expect(deck.playing, isFalse);
      expect(deck.tracks, isEmpty);
    },
  );

  testWidgets('playlist results preserve the query, track order and edits', (
    t,
  ) async {
    final deck = await _start(t);
    await _tap(t, _nav('搜索'));
    final store = t
        .widget<MobileSearchPage>(find.byType(MobileSearchPage))
        .store;
    await store.createPlaylist('晚风 Night Drive');
    final id = store.playlists.single.id;
    await store.addToPlaylist(id, _songs[1]);
    await store.addToPlaylist(id, _songs.first);
    await store.createPlaylist('晚风 Night Walk');
    await _transition(t);
    await _tap(t, find.text('歌单').first);
    final field = find.descendant(
      of: _key('mobile-search-field'),
      matching: find.byType(EditableText),
    );
    await t.enterText(field, 'NiGHT');
    await _transition(t);
    final tiles = find.byType(MobileSearchPlaylistTile);
    expect(tiles, findsNWidgets(2));
    expect(_key('mobile-search-play-all'), findsNothing);
    expect(t.widget<MobileSearchPlaylistTile>(tiles.last).onPlay, isNull);
    await _tap(t, find.text('晚风 Night Drive'));
    expect(find.text('November Light'), findsOneWidget);
    expect(find.text('夏日试音'), findsOneWidget);
    await _back(t);
    expect(t.widget<EditableText>(field).controller.text, 'NiGHT');
    expect(tiles, findsNWidgets(2));
    final play = find.descendant(
      of: tiles.first,
      matching: find.byIcon(Icons.play_arrow_rounded),
    );
    await _tap(t, play);
    expect(deck.tracks.map((e) => e.title), ['November Light', '夏日试音']);
    expect(deck.index, 0);
    expect(tiles, findsNWidgets(2));
    await store.renamePlaylist(id, '日落');
    await _transition(t);
    expect(tiles, findsOneWidget);
    await t.enterText(field, '日 落');
    await _transition(t);
    expect(find.text('日落'), findsOneWidget);
    await _tap(t, find.text('歌曲').first);
    expect(tiles, findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('English playlist search on a narrow screen with large type', (
    t,
  ) async {
    await _start(
      t,
      size: const Size(320, 640),
      english: true,
      reduced: true,
      textScale: 1.8,
    );
    await _tap(t, _nav('Search'));
    final store = t
        .widget<MobileSearchPage>(find.byType(MobileSearchPage))
        .store;
    await store.createPlaylist(
      'After midnight with very long names and visiting friends',
    );
    await store.addToPlaylist(store.playlists.single.id, _songs.first);
    await _transition(t);
    await _tap(t, find.text('Playlists').first);
    final field = find.descendant(
      of: _key('mobile-search-field'),
      matching: find.byType(EditableText),
    );
    await t.enterText(field, 'midnight');
    await _transition(t);
    final tile = find.byType(MobileSearchPlaylistTile);
    expect(tile, findsOneWidget);
    expect(t.widget<MobileSearchPlaylistTile>(tile).onPlay, isNotNull);
    final name = store.playlists.single.name;
    expect(
      t.widget<MobileSearchPlaylistTile>(tile).playLabel,
      'Play playlist “$name”',
    );
    final tooltip = find.descendant(of: tile, matching: find.byType(Tooltip));
    expect(t.widget<Tooltip>(tooltip).message, 'Play playlist “$name”');
    expect(find.text('Play playlist “$name”'), findsNothing);
    await _tap(t, find.descendant(of: tile, matching: find.text(name)));
    await _back(t);
    expect(find.text('Playlists').hitTestable(), findsOneWidget);
    expect(t.getRect(find.text('Playlists')).right, lessThanOrEqualTo(320));
    expect(t.takeException(), isNull);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'first library frame paints immediately and resumes the same page ($reduced)',
      (t) async {
        await _start(t, reduced: reduced);
        final page = find.byType(MobileLibraryPage);
        expect(
          find.byType(MobileLibraryPage, skipOffstage: false),
          findsNothing,
        );
        await t.tap(_nav('曲库'));
        await t.pump();
        final appearance = t
            .widgetList<FadeTransition>(
              find.ancestor(of: page, matching: find.byType(FadeTransition)),
            )
            .first
            .opacity;
        expect(appearance.value, greaterThanOrEqualTo(1 / 255));
        if (reduced) {
          expect(appearance.value, 1);
        } else {
          expect(appearance.value, lessThan(.02));
        }
        final first = t.widget(page);
        await _transition(t);
        expect(appearance.value, 1);
        await _tap(t, _nav('主页'));
        expect(page, findsNothing);
        await _tap(t, _nav('曲库'));
        expect(t.widget(page), same(first));
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'play all includes unscrolled local search pages and respects albums',
    (t) async {
      final deck = await _start(t, source: _PagedLibrary());
      await _tap(t, _nav('搜索'));
      final field = find.descendant(
        of: _key('mobile-search-field'),
        matching: find.byType(EditableText),
      );
      await t.enterText(field, 'Index');
      await _transition(t);
      await _tap(t, _key('mobile-search-play-all'));
      expect(deck.tracks, hasLength(225));
      expect(deck.tracks.last.title, 'Index 224');
      await _tap(t, find.text('专辑'));
      await _tap(t, find.text('Even'));
      await _tap(t, _key('mobile-search-play-all'));
      expect(deck.tracks, hasLength(113));
      expect(deck.tracks.every((track) => track.album == 'Even'), isTrue);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('late search play-all never replaces the next query', (t) async {
    final source = _PagedLibrary();
    final deck = await _start(t, source: source);
    await _tap(t, _nav('搜索'));
    final field = find.descendant(
      of: _key('mobile-search-field'),
      matching: find.byType(EditableText),
    );
    await t.enterText(field, 'Index');
    await _transition(t);
    source.delayNextPage = Completer<void>();
    await _tap(t, _key('mobile-search-play-all'));
    expect(deck.playing, isFalse);
    await t.enterText(field, 'Index 201');
    await _transition(t);
    source.delayNextPage!.complete();
    await _transition(t);
    expect(deck.playing, isFalse);
    await _tap(t, _key('mobile-search-play-all'));
    expect(deck.tracks.single.title, 'Index 201');
    expect(t.takeException(), isNull);
  });

  for (final english in [true, false]) {
    testWidgets(
      'first run shows both actions above three-button navigation ($english)',
      (t) async {
        const insets = FakeViewPadding(top: 24, bottom: 48);
        t.view.padding = insets;
        t.view.viewPadding = insets;
        addTearDown(t.view.resetPadding);
        addTearDown(t.view.resetViewPadding);
        await _start(
          t,
          size: const Size(360, 640),
          empty: true,
          english: english,
        );
        final dock = t.getRect(find.byType(NeonBottomDock));
        for (final key in ['home-import', 'home-accounts']) {
          final button = _key(key);
          expect(
            t.getRect(button).bottom,
            lessThanOrEqualTo(dock.top),
            reason: key,
          );
          expect(button.hitTestable(), findsOneWidget);
        }
      },
    );
  }

  for (final reduced in [true, false]) {
    testWidgets(
      'saved folder rescan reveals its result on short screens ($reduced)',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(360, 480);
        addTearDown(t.view.reset);
        final library = Catalog(_PhoneLibrary(empty: true));
        addTearDown(library.dispose);
        final complete = Completer<int?>();
        await t.pumpWidget(
          MaterialApp(
            theme: neonMobileTheme(Brightness.light),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(360, 480),
                disableAnimations: reduced,
              ),
              child: Scaffold(
                body: MobileImportSheet(
                  catalog: library,
                  addMusic: (folder, {action = MusicImport.pick}) {
                    expect(action, MusicImport.rescan);
                    return complete.future;
                  },
                  loadFolders: () async => [
                    (name: 'Test', uri: 'content://one', unavailable: false),
                  ],
                ),
              ),
            ),
          ),
        );
        await _transition(t);
        final rescan = _key('import-option-rescan');
        await _tap(t, rescan);
        final controller = t
            .widget<SingleChildScrollView>(
              find.byType(SingleChildScrollView).first,
            )
            .controller!;
        expect(controller.offset, 0);
        controller.jumpTo(controller.position.maxScrollExtent);
        await t.pump();
        complete.complete(1);
        await _transition(t);
        expect(controller.offset, 0);
        expect(_key('import-result-banner').hitTestable(), findsOneWidget);
      },
    );
  }

  testWidgets(
    'partial folder scan reports both additions and unreachable folders, then recovers',
    (t) async {
      final library = Catalog(_PhoneLibrary(empty: true));
      addTearDown(library.dispose);
      var attempt = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: neonMobileTheme(Brightness.light),
          home: Scaffold(
            body: MobileImportSheet(
              catalog: library,
              loadFolders: () async => [
                (name: 'Music', uri: 'content://ok', unavailable: false),
                (name: 'SD', uri: 'content://sd', unavailable: attempt == 1),
              ],
              addMusic: (folder, {action = MusicImport.pick}) async {
                expect(action, MusicImport.rescan);
                return ++attempt == 1 ? 8 : 1;
              },
            ),
          ),
        ),
      );
      await _transition(t);
      await _tap(t, _key('import-option-rescan'));
      expect(_key('import-error-banner'), findsOneWidget);
      expect(find.textContaining('8 首歌曲'), findsOneWidget);
      expect(find.textContaining('1 个文件夹未能完整读取'), findsOneWidget);
      expect(find.textContaining('上次读取不完整'), findsOneWidget);
      await _tap(t, _key('import-option-rescan'));
      expect(_key('import-error-banner'), findsNothing);
      expect(_key('import-result-banner'), findsOneWidget);
      expect(find.textContaining('上次读取不完整'), findsNothing);
      expect(attempt, 2);
    },
  );

  testWidgets(
    'phone import handles denial, cancellation and an empty scan before a successful retry',
    (t) async {
      await _start(t, empty: true);
      await _tap(t, _key('home-import'));
      await _tap(t, _key('import-option-scan'));
      expect(find.text('请授予音乐权限或改用文件夹'), findsOneWidget);
      await _tap(t, _key('import-option-folder'));
      expect(_key('import-error-banner'), findsNothing);
      expect(find.byType(MobileImportSheet), findsOneWidget);
      await _tap(t, _key('import-option-scan'));
      expect(_key('import-result-banner'), findsOneWidget);
      await _tap(t, _key('import-option-folder'));
      expect(find.byType(MobileImportSheet), findsNothing);
      expect(find.text('夏日试音'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'player drag can cancel and dismiss without interrupting playback ($reduced)',
      (t) async {
        final deck = await _start(t, reduced: reduced);
        await _tap(t, _nav('曲库'));
        await _tap(t, _key('mobile-local-play-all'));
        await _tap(t, find.byType(NeonMiniPlayer));
        final handle = _key('mobile-player-drag-header');
        final player = _key('mobile-player-scaffold');
        final finger = await t.startGesture(t.getCenter(handle));
        await finger.moveBy(const Offset(0, 28));
        await t.pump();
        // Simulate Android taking over after the close threshold.
        await finger.moveBy(const Offset(0, 165));
        await t.pump();
        if (reduced) {
          expect(t.getTopLeft(player).dy, 0);
        } else {
          expect(t.getTopLeft(player).dy, greaterThan(112));
          expect(find.byType(MobileLibraryPage), findsOneWidget);
          expect(t.getTopLeft(find.byType(MobileLibraryPage)).dx, 0);
        }
        await finger.cancel();
        await _transition(t);
        expect(t.getTopLeft(player).dy, closeTo(0, .01));
        await t.drag(handle, const Offset(0, 230));
        await _transition(t);
        expect(find.byType(MobilePlayer), findsNothing);
        expect(find.byType(MobileLibraryPage), findsOneWidget);
        expect(deck.playing, isTrue);
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final (size, scale) in const [
    (Size(360, 800), 1.0),
    (Size(320, 640), 1.35),
  ]) {
    testWidgets('music controls stay directly reachable on $size at $scale', (
      t,
    ) async {
      final deck = await _start(t, size: size, textScale: scale);
      await _tap(t, _nav('曲库'));
      expect(find.text('夏日试音').hitTestable(), findsOneWidget);
      await _tap(t, _key('mobile-local-play-all'));
      await _tap(t, _nav('主页'));
      expect(_key('mobile-mini-player').hitTestable(), findsOneWidget);
      await _tap(t, _key('mobile-mini-player'));
      for (final control in [
        'mobile-prev-button',
        'mobile-play-pause-button',
        'mobile-next-button',
        'mobile-queue-button',
      ]) {
        expect(_key(control).hitTestable(), findsOneWidget, reason: control);
      }
      await t.tap(_key('mobile-play-pause-button'));
      await _transition(t);
      expect(deck.playing, isFalse);
      await t.tap(_key('mobile-next-button'));
      await _transition(t);
      expect(deck.current?.title, _songs[1].title);
      expect(t.takeException(), isNull);
      expect(find.byType(MobilePlayer), findsOneWidget);
      expect(_key('mobile-queue-button').hitTestable(), findsOneWidget);
      await t.tap(_key('mobile-queue-button'));
      await _transition(t);
      expect(_key('mobile-queue-list'), findsOneWidget);
      await _back(t);
      await _back(t);
      await _tap(t, _nav('搜索'));
      expect(_key('mobile-search-field').hitTestable(), findsOneWidget);
      expect(find.text('歌单').hitTestable(), findsOneWidget);
      expect(deck.current?.title, _songs[1].title);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
    'library, mini player, full player and search share one deck across back gestures',
    (t) async {
      final deck = await _start(t);
      await _tap(t, _nav('曲库'));
      expect(find.byType(MobileLibraryPage), findsOneWidget);
      await _tap(t, _key('mobile-local-play-all'));
      expect(deck.tracks, hasLength(_songs.length));
      expect(deck.playing, isTrue);
      await _tap(t, find.byType(NeonMiniPlayer));
      expect(find.byType(MobilePlayer), findsOneWidget);
      await _back(t);
      expect(find.byType(MobilePlayer), findsNothing);
      await _tap(t, _nav('搜索'));
      final field = find.descendant(
        of: _key('mobile-search-field'),
        matching: find.byType(EditableText),
      );
      await t.enterText(field, 'November');
      await _transition(t);
      expect(find.text('November Light'), findsWidgets);
      await _tap(t, _nav('我的'));
      await _tap(t, _key('profile-settings'));
      expect(find.byType(MobileSettingsPage), findsOneWidget);
      await _back(t);
      await _tap(t, _nav('搜索'));
      expect(t.widget<EditableText>(field).controller.text, 'November');
      expect(deck.playing, isTrue);
      await _back(t);
      expect(find.byType(MobileLandingPage), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('track alerts recheck permission on resume without prompting', (
    t,
  ) async {
    final messenger = t.binding.defaultBinaryMessenger;
    var allowed = true;
    var requests = 0;
    messenger.setMockMethodCallHandler(mobileSettingsChannel, (call) async {
      if (call.method == 'notifierAccess') return allowed;
      if (call.method == 'notifier') {
        requests++;
        return allowed;
      }
      return false;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(mobileSettingsChannel, null);
    });
    await _start(t, size: const Size(390, 1100));
    await _tap(t, _nav('我的'));
    await _tap(t, _key('profile-settings'));
    final toggle = _key('mobile-settings-track-notification');
    final guide = _key('mobile-settings-notifier-guide');
    await _tap(t, toggle);
    expect(requests, 1);
    expect(guide, findsNothing);
    for (final access in [false, true]) {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      allowed = access;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _transition(t);
      expect(guide, access ? findsNothing : findsOneWidget);
      expect(requests, 1);
    }
    await _back(t);
    expect(t.takeException(), isNull);
  });

  for (final (size, scale) in const [
    (Size(320, 640), 1.35),
    (Size(320, 640), 1.8),
    (Size(640, 320), 1.8),
    (Size(844, 390), 1.35),
    (Size(960, 720), 1.35),
  ]) {
    testWidgets('English dark UI with reduced motion at $size × $scale', (
      t,
    ) async {
      await _start(
        t,
        size: size,
        english: true,
        reduced: true,
        textScale: scale,
      );
      await _tap(t, _nav('Library'));
      expect(find.byType(MobileLibraryPage), findsOneWidget);
      await _tap(t, _key('mobile-library-accounts'));
      expect(find.byType(MobileAccountsPage), findsOneWidget);
      await _back(t);
      await _tap(t, _nav('More'));
      await _tap(t, _key('profile-settings'));
      expect(_key('mobile-settings-scaffold'), findsOneWidget);
      await _back(t);
      await _back(t);
      expect(find.byType(MobileLandingPage), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
