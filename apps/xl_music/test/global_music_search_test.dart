import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/cloud_art_preference.dart';
import 'package:xl_music/src/cloud_collection_art.dart';
import 'package:xl_music/src/cloud_library.dart';
import 'package:xl_music/src/cloud_playback.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/collection_page.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/global_music_search.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/music_row_ui.dart' show MusicRowSurface;
import 'package:xl_music/src/playlist_search.dart';
import 'package:xl_music/src/representative_art.dart';
import 'package:xl_music/src/search_artist_row.dart';
import 'package:xl_music/src/track_art.dart';
import 'package:xl_music/src/unified_music.dart';

const _platform = AccountPlatform.netease;
final _field = find.byKey(const ValueKey('global-music-search-field'));
final _photo = Uri.parse('https://p1.music.126.net/test/123.jpg');

class _Library extends Fake implements Library {
  final tracks = [
    for (final title in ['星河', '穿过夜空'])
      LibraryTrack(
        path: '/music/$title.flac',
        title: title,
        artist: '星光',
        album: '夜空',
        durationMs: 150000,
      ),
  ];

  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => tracks
      .where((track) => track.title.contains(query))
      .skip(offset)
      .take(limit)
      .toList();
}

class _Deck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = items;
    index = start;
    notifyListeners();
  }

  @override
  Future<void> jump(int index) => throw UnimplementedError();
  @override
  Future<void> seek(Duration value) => throw UnimplementedError();
  @override
  Future<void> setVolume(double value) => throw UnimplementedError();
  @override
  Future<void> toggle() => throw UnimplementedError();
}

class _CachedProvider implements QrAccountProvider {
  @override
  final methods = const {'app': '测试'};
  @override
  final hosts = const ['search.example.test'];
  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      const QrChallenge(
        session: 'test',
        data: 'test',
        interval: Duration(milliseconds: 1),
      );

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: 'mock');

  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => const AccountProfile('1', '小蓝');

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async => AccountPage(const [
    AccountItem('1', '夜游', '蓝鲸、肖洋'),
    AccountItem('2', '游弋', '蓝鲸'),
    AccountItem('3', '蓝鲸之歌', '肖洋'),
  ], null);
}

class _Provider extends _CachedProvider
    implements QrArtistSearchProvider, QrSearchProvider {
  final artistCalls = <(String, int)>[];
  final trackCalls = <String>[];
  final pending = Completer<AccountPage>();
  var cancelled = false;

  @override
  Future<AccountPage> searchArtists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    artistCalls.add((query, offset));
    if (query == '过期') {
      op.onCancel(() => cancelled = true);
      return pending.future;
    }
    if (offset > 0) {
      return AccountPage(const [AccountItem('2', '星云', '')], null);
    }
    return AccountPage([AccountItem('1', '星光', '', coverUrl: _photo)], 10);
  }

  @override
  Future<AccountPage> searchTracks(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    trackCalls.add(query);
    return AccountPage(const [
      AccountItem('1', '山海相逢', '星光 / 晨风', album: '山海集'),
      AccountItem('2', '满天星光', '晨风'),
    ], null);
  }
}

class _PlaylistProvider extends _Provider implements QrPlaylistSearchProvider {
  final calls = <(String, int)>[];
  final details = <String>[];
  bool failIndex = false;

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    if (playlistId != null) {
      details.add(playlistId);
      return AccountPage(const [AccountItem('song', '月光曲', '李')], null);
    }
    if (failIndex) {
      failIndex = false;
      throw const AccountException(AccountErrorCode.network, 'offline');
    }
    return AccountPage(const [
      AccountItem('one', '晚风', '小蓝'),
      AccountItem('two', '归途', '晚风'),
    ], null);
  }

  @override
  Future<AccountPage> searchPlaylists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    calls.add((query, offset));
    if (query == '过期') {
      op.onCancel(() => cancelled = true);
      return pending.future;
    }
    if (query == '断线' && calls.length == 1) {
      throw const AccountException(AccountErrorCode.network, 'offline');
    }
    if (offset == 0) {
      return AccountPage([
        const AccountItem('one', '晚风', '小蓝'),
        AccountItem('public', 'Wind Mix', '小林', coverUrl: _photo),
      ], 10);
    }
    if (offset == 10) return AccountPage(const [], 20);
    return AccountPage(const [AccountItem('third', '后来', 'A')], null);
  }
}

class _AlbumProvider extends _Provider {
  @override
  Future<AccountPage> searchTracks(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    trackCalls.add(query);
    return AccountPage([
      for (var i = offset; i < offset + limit; i++)
        AccountItem('$i', '曲目$i', '星光', album: '作品$i'),
    ], offset + limit < 80 ? offset + limit : null);
  }
}

Future<_Deck> _mount(
  WidgetTester tester, {
  _CachedProvider? provider,
  double width = 640,
  bool loadCovers = true,
  MusicSearchRequest? request,
  _Library? testLibrary,
}) async {
  final originalLocal = TrackArt.defaultLoader;
  final originalCloud = CloudPlaylistArt.defaultLoader;
  TrackArt.defaultLoader = (_) async => null;
  CloudPlaylistArt.defaultLoader = (_, _, _) async => null;
  addTearDown(() {
    TrackArt.defaultLoader = originalLocal;
    CloudPlaylistArt.defaultLoader = originalCloud;
    TrackArt.clearCache();
    CloudPlaylistArt.clearCache();
  });
  final accounts = AccountController.withDependencies(
    qrProviders: {_platform: ?provider},
    clock: tester.binding.clock.now,
    nativeCall: (_, _) async => null,
  );
  final cloud = CloudLibrary(accounts);
  final deck = _Deck();
  final library = testLibrary ?? _Library();
  final store = CollectionStore(null, deck, library);
  final playback = CloudPlayback(deck, accounts);
  final focus = FocusNode();
  addTearDown(accounts.dispose);
  addTearDown(cloud.dispose);
  addTearDown(deck.dispose);
  addTearDown(store.dispose);
  addTearDown(playback.dispose);
  addTearDown(focus.dispose);
  await store.load();
  if (provider != null) {
    await accounts.install(_platform);
    await accounts.setEnabled(_platform, true);
    final login = accounts.login(_platform);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5));
    await login;
    if (provider is! _Provider) {
      final loading = cloud.load(CloudSection.playlists, (
        platform: _platform,
        web: false,
      ), playlistId: '123');
      await tester.pump(Duration.zero);
      await loading;
    }
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: musicTheme(),
      home: Scaffold(
        body: SizedBox(
          width: width,
          height: 400,
          child: CloudArtPreference(
            enabled: loadCovers,
            child: GlobalMusicSearch(
              request: request,
              library: library,
              cloud: cloud,
              playback: playback,
              store: store,
              wide: false,
              focus: focus,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return deck;
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _submit(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}

void main() {
  final playlists = find.byKey(const ValueKey('global-search-playlists'));

  testWidgets('a direct playlist request respects the cloud cover preference', (
    tester,
  ) async {
    final provider = _PlaylistProvider();
    await _mount(
      tester,
      provider: provider,
      loadCovers: false,
      request: MusicSearchRequest('晚风', artists: false, playlists: true),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(provider.calls, [('晚风', 0)]);
    expect(provider.trackCalls, isEmpty);
    final artwork = tester.widgetList<CloudPlaylistArt>(
      find.byType(CloudPlaylistArt),
    );
    expect(artwork.any((a) => a.coverUrl == _photo), isTrue);
    expect(artwork.every((a) => !a.loadOriginal), isTrue);
    await tester.tap(find.text('Wind Mix'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CloudPlaylistArt>(find.byType(CloudPlaylistArt).first)
          .loadOriginal,
      isFalse,
    );
  });

  test(
    'playlist matching ranks titles above creators and separates sources',
    () {
      const qq = (platform: AccountPlatform.qq, web: false);
      const net = (platform: _platform, web: false);
      final address = Uri.https('y.qq.com', '/n/ryqq_v2/playlist/2');
      final hits = matchPlaylists(
        'NighT drive',
        local: const [],
        library: [
          const PlaylistSearchResult.cloud(
            net,
            AccountItem('4', 'Quiet', 'Night Drive'),
          ),
          const PlaylistSearchResult.cloud(
            net,
            AccountItem('3', 'My Night Drive', ''),
          ),
          PlaylistSearchResult.cloud(
            qq,
            AccountItem('public:2', 'Night Drive 2', '', sourceUrl: address),
            section: CloudSection.recommendations,
          ),
          const PlaylistSearchResult.cloud(
            net,
            AccountItem('2', 'night   drive', ''),
          ),
        ],
        online: [
          PlaylistSearchResult.cloud(
            qq,
            AccountItem('2', 'Night Drive 2', '', sourceUrl: address),
          ),
          const PlaylistSearchResult.cloud(net, AccountItem('5', '夜行', '')),
        ],
      );
      expect(hits.map((hit) => hit.item.id), ['2', 'public:2', '3', '4', '5']);
      expect(hits[1].section, CloudSection.recommendations);
      expect(
        matchPlaylists('   ', local: const [], library: hits, online: hits),
        isEmpty,
      );
    },
  );

  testWidgets(
    'playlist mode merges the library, pages and reopens the same result',
    (tester) async {
      final provider = _PlaylistProvider();
      await _mount(tester, provider: provider);
      await tester.tap(playlists);
      await _type(tester, '晚风');
      await tester.pumpAndSettle();
      expect(provider.calls, [('晚风', 0)]);
      expect(provider.trackCalls, isEmpty);
      expect(provider.artistCalls, isEmpty);
      expect(provider.details, isEmpty);
      expect(
        find.descendant(
          of: find.byType(MusicRowSurface),
          matching: find.text('晚风'),
        ),
        findsOneWidget,
      );
      expect(find.text('归途'), findsOneWidget);
      expect(find.text('Wind Mix'), findsOneWidget);
      for (int i = 0; i < 2; i++) {
        await tester.tap(find.text('加载更多'));
        await tester.pumpAndSettle();
      }
      expect(provider.calls, [('晚风', 0), ('晚风', 10), ('晚风', 20)]);
      expect(find.text('加载更多'), findsNothing);
      await tester.ensureVisible(find.text('后来'));
      await tester.tap(find.text('后来'));
      await tester.pumpAndSettle();
      expect(provider.details, ['third']);
      expect(find.text('月光曲'), findsOneWidget);
      await tester.tap(find.byTooltip('返回搜索结果'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_field).controller!.text, '晚风');
      expect(find.text('后来'), findsOneWidget);
      expect(provider.calls, hasLength(3));
    },
  );

  testWidgets(
    'playlist mode finds cached creators without a search capability',
    (tester) async {
      await _mount(tester, provider: _CachedProvider());
      await tester.tap(playlists);
      await _type(tester, '肖洋');
      await tester.pumpAndSettle();
      expect(find.text('夜游'), findsOneWidget);
      expect(find.text('蓝鲸之歌'), findsOneWidget);
      expect(find.text('游弋'), findsNothing);
      expect(find.byTooltip('重试搜索'), findsNothing);
    },
  );

  testWidgets('playlist mode shows cached matches before sending a query', (
    t,
  ) async {
    final provider = _PlaylistProvider();
    await _mount(t, provider: provider);
    final cloud = t
        .widget<GlobalMusicSearch>(find.byType(GlobalMusicSearch))
        .cloud;
    final load = cloud.loadAll(CloudSection.playlists, (
      platform: _platform,
      web: false,
    ));
    await t.pump(Duration.zero);
    await load;
    await t.tap(playlists);
    await t.enterText(_field, '晚风');
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('归途'), findsOneWidget);
    expect(provider.calls, isEmpty);
    await t.enterText(_field, '');
    await t.pump(const Duration(milliseconds: 400));
    expect(provider.calls, isEmpty);
    expect(find.text('归途'), findsNothing);
  });

  testWidgets('playlist mode cancels stale calls and drops a disabled source', (
    tester,
  ) async {
    final provider = _PlaylistProvider();
    await _mount(tester, provider: provider);
    await tester.tap(playlists);
    await _type(tester, '过期');
    await _type(tester, '晚风');
    expect(provider.cancelled, isTrue);
    provider.pending.complete(
      AccountPage(const [AccountItem('old', '旧歌单', '')], null),
    );
    await tester.pumpAndSettle();
    expect(find.text('旧歌单'), findsNothing);
    expect(find.text('Wind Mix'), findsOneWidget);
    await tester.tap(find.text('Wind Mix'));
    await tester.pumpAndSettle();
    expect(find.text('月光曲'), findsOneWidget);
    final accounts = tester
        .widget<GlobalMusicSearch>(find.byType(GlobalMusicSearch))
        .cloud
        .accounts;
    await accounts.setEnabled(_platform, false);
    await tester.pumpAndSettle();
    expect(find.text('Wind Mix'), findsNothing);
    expect(find.text('月光曲'), findsNothing);
    expect(find.byTooltip('返回搜索结果'), findsNothing);
  });

  for (final indexFailed in [true, false]) {
    testWidgets(
      'playlist mode retries only the failed request (index $indexFailed)',
      (tester) async {
        final provider = _PlaylistProvider()..failIndex = indexFailed;
        await _mount(tester, provider: provider);
        await tester.tap(playlists);
        await _type(tester, indexFailed ? '晚风' : '断线');
        await tester.pumpAndSettle();
        final retry = find.byTooltip('重试搜索');
        expect(retry, findsOneWidget);
        if (indexFailed) expect(find.text('Wind Mix'), findsOneWidget);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(retry, findsNothing);
        expect(find.text('Wind Mix'), findsOneWidget);
        if (indexFailed) expect(find.text('归途'), findsOneWidget);
        expect(provider.calls, hasLength(indexFailed ? 1 : 2));
      },
    );
  }

  testWidgets('pausing during live search only saves the submitted query', (
    tester,
  ) async {
    await _mount(tester);
    for (final text in ['di', 'die fo', 'die for', 'die for you']) {
      await _type(tester, text);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(InputChip), findsNothing);
    }
    await _submit(tester);
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'die for you'), findsOneWidget);
  });

  testWidgets('recalls and deletes individual or all search terms', (
    tester,
  ) async {
    await _mount(tester);
    await _type(tester, '星河');
    await _submit(tester);
    await _type(tester, '夜空');
    await _submit(tester);
    final oldTerm = find.widgetWithText(InputChip, '星河');
    expect(
      tester.getTopLeft(oldTerm).dy,
      greaterThan(tester.getBottomLeft(_field).dy),
    );
    await tester.tap(oldTerm);
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.widget<TextField>(_field).controller!.text, '星河');
    await tester.tap(find.byTooltip('删除搜索记录「星河」'));
    await tester.pumpAndSettle();
    expect(oldTerm, findsNothing);
    expect(find.widgetWithText(InputChip, '夜空'), findsOneWidget);
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsNothing);
  });

  testWidgets('single result inserts after the current song and starts it', (
    tester,
  ) async {
    final deck = await _mount(tester);
    const previous = LibraryTrack(
      path: '/music/older.flac',
      title: '旧队列',
      artist: '',
      album: '',
      durationMs: 10000,
    );
    await deck.open([previous, previous], 0);
    await _type(tester, '星');
    await tester.tap(find.text('星河'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, '星'), findsOneWidget);
    expect(deck.tracks.map((track) => track.title), ['旧队列', '星河', '旧队列']);
    expect(deck.index, 1);
  });

  testWidgets(
    'pagination appends mixed results, preserves scroll and caps play all',
    (tester) async {
      final library = _Library();
      final items = [
        for (int i = 0; i < 212; i++)
          LibraryTrack(
            path: '/music/match$i.flac',
            title: '结果$i',
            artist: '',
            album: '',
            durationMs: 1000,
          ),
      ];
      library.tracks
        ..clear()
        ..addAll(items);
      final deck = await _mount(
        tester,
        testLibrary: library,
        provider: _Provider(),
      );
      await deck.open([items.last], 0);
      await _type(tester, '结果');
      await tester.pumpAndSettle();
      final resultList = find.byType(UnifiedTrackList);
      final viewport = find.descendant(
        of: resultList,
        matching: find.byType(Scrollable),
      );
      await tester.drag(viewport, const Offset(0, -190));
      await tester.pumpAndSettle();
      final offset = tester.state<ScrollableState>(viewport).position.pixels;
      expect(offset, greaterThan(0));
      final before = tester
          .widget<UnifiedTrackList>(resultList)
          .rows
          .map((row) => row.key)
          .toList();
      await tester.tap(find.text('加载更多'));
      await tester.pumpAndSettle();
      final after = tester.widget<UnifiedTrackList>(resultList).rows;
      expect(after.take(before.length).map((row) => row.key), before);
      expect(before, hasLength(50));
      expect(after, hasLength(100));
      expect(tester.state<ScrollableState>(viewport).position.pixels, offset);
      // The two catalog results remain displayed but the fake deck cannot play them.
      while (find.text('加载更多').evaluate().isNotEmpty) {
        await tester.tap(find.text('加载更多'));
        await tester.pumpAndSettle();
      }
      final expected = tester
          .widget<UnifiedTrackList>(resultList)
          .rows
          .whereType<LocalMusicRow>()
          .take(200)
          .map((row) => row.track)
          .toList();
      await tester.tap(find.text('播放全部'));
      await tester.pumpAndSettle();
      expect(deck.tracks, expected);
      expect(deck.current, items.first);
      expect(deck.automaticSelection, isTrue);
      expect(deck.tracks.contains(items.last), isFalse);
    },
  );

  testWidgets('play all stops at song 200 even with more results visible', (
    tester,
  ) async {
    final library = _Library();
    library.tracks
      ..clear()
      ..addAll([
        for (var i = 0; i < 201; i++)
          LibraryTrack(
            path: '/music/item$i.flac',
            title: '测试$i',
            artist: '',
            album: '',
            durationMs: 0,
          ),
      ]);
    final deck = await _mount(tester, testLibrary: library);
    await _type(tester, '测试');
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('加载更多'));
      await tester.pumpAndSettle();
    }
    expect(
      tester
          .widget<UnifiedTrackList>(find.byType(UnifiedTrackList))
          .rows
          .length,
      201,
    );
    await tester.tap(find.text('播放全部'));
    await tester.pumpAndSettle();
    expect(deck.tracks, library.tracks.take(200).toList());
  });

  testWidgets('artist albums append four rows without discarding song pages', (
    tester,
  ) async {
    final provider = _AlbumProvider();
    await _mount(tester, provider: provider, width: 360);
    await tester.tap(find.text('歌手'));
    await _type(tester, '星');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloudPlaylistArt));
    await tester.pumpAndSettle();
    expect(
      tester.widget<UnifiedTrackList>(find.byType(UnifiedTrackList)).rows,
      hasLength(50),
    );
    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    int? albums() => tester
        .widget<GridView>(find.byType(GridView))
        .childrenDelegate
        .estimatedChildCount;
    expect(albums(), 8);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(albums(), 16);
    expect(provider.trackCalls, hasLength(5));
  });

  testWidgets('compact search opens local artist tracks and plays selection', (
    tester,
  ) async {
    final deck = await _mount(tester, width: 360);
    await _type(tester, '星');
    expect(find.text('星河'), findsOneWidget);
    await tester.tap(find.text('歌手'));
    await tester.pumpAndSettle();
    expect(find.byType(RepresentativeArt), findsOneWidget);
    expect(find.byTooltip('本地音乐'), findsOneWidget);
    await tester.tap(find.text('星光'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    expect(find.text('已载入 2 首'), findsOneWidget);
    await tester.tap(find.text('夜空'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('穿过夜空'));
    await tester.pumpAndSettle();
    expect(deck.current?.title, '穿过夜空');
    await tester.tap(find.byTooltip('返回专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回歌手搜索'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field).controller!.text, '星');
    expect(find.byType(SearchArtistRow), findsOneWidget);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchArtistRow), findsNothing);
  });

  testWidgets(
    'same-name artists keep source, portrait, pages and account label',
    (tester) async {
      final provider = _Provider();
      await _mount(tester, provider: provider);
      await tester.tap(find.text('歌手'));
      await _type(tester, '星');
      await tester.pumpAndSettle();
      expect(find.text('星光'), findsNWidgets(2));
      expect(find.byTooltip('网易云音乐 · 小蓝'), findsOneWidget);
      expect(
        tester.widget<CloudPlaylistArt>(find.byType(CloudPlaylistArt)).coverUrl,
        _photo,
      );
      await tester.tap(find.text('加载更多'));
      await tester.pumpAndSettle();
      expect(find.text('星云'), findsOneWidget);
      await tester.tap(find.byType(CloudPlaylistArt));
      await tester.pumpAndSettle();
      expect(provider.trackCalls, ['星光']);
      expect(find.text('山海相逢'), findsOneWidget);
      expect(find.text('满天星光'), findsNothing);
      await tester.tap(find.text('专辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('山海集'));
      await tester.pumpAndSettle();
      expect(find.text('山海相逢'), findsOneWidget);
      expect(provider.trackCalls, ['星光']);
      await tester.tap(find.text('歌曲'));
      await tester.pumpAndSettle();
      expect(find.text('星河'), findsNothing);
      await tester.tap(find.byTooltip('返回歌手搜索'));
      await tester.pumpAndSettle();
      expect(find.text('星云'), findsOneWidget);
      expect(provider.artistCalls, [('星', 0), ('星', 10)]);
    },
  );

  testWidgets(
    'switching modes cancels outstanding artists and isolates late pages',
    (tester) async {
      final provider = _Provider();
      await _mount(tester, provider: provider);
      await tester.tap(find.text('歌手'));
      await _type(tester, '过期');
      expect(provider.artistCalls, [('过期', 0)]);
      await tester.tap(find.text('歌曲'));
      await tester.pump();
      expect(provider.cancelled, isTrue);
      provider.pending.complete(
        AccountPage(const [AccountItem('1', '旧歌手', '')], null),
      );
      await tester.pumpAndSettle();
      expect(find.text('旧歌手'), findsNothing);
      expect(find.text('山海相逢'), findsOneWidget);
      expect(find.byTooltip('重试搜索'), findsNothing);
    },
  );

  testWidgets('disabling a source drops its detail and saved artist pages', (
    tester,
  ) async {
    await _mount(tester, provider: _Provider());
    await _type(tester, '星');
    await tester.pumpAndSettle();
    expect(find.text('星河'), findsOneWidget);
    expect(find.text('山海相逢'), findsOneWidget);
    final accounts = tester
        .widget<GlobalMusicSearch>(find.byType(GlobalMusicSearch))
        .cloud
        .accounts;
    await tester.tap(find.text('歌手'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloudPlaylistArt));
    await tester.pumpAndSettle();
    await accounts.setEnabled(_platform, false);
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回歌手搜索'), findsNothing);
    expect(tester.widget<TextField>(_field).controller!.text, '星');
    expect(find.text('山海相逢'), findsNothing);
    expect(find.byType(SearchArtistRow), findsOneWidget);
    expect(find.byTooltip('网易云音乐 · 小蓝'), findsNothing);
  });

  testWidgets(
    'loaded credits deduplicate singers and exclude title-only matches',
    (tester) async {
      await _mount(tester, provider: _CachedProvider());
      await tester.tap(find.text('歌手'));
      await _type(tester, '蓝鲸');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SearchArtistRow, '蓝鲸'), findsOneWidget);
      expect(find.byType(SearchArtistRow), findsOneWidget);
      expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
      await tester.tap(find.byType(SearchArtistRow));
      await tester.pumpAndSettle();
      expect(find.text('夜游'), findsOneWidget);
      expect(find.text('游弋'), findsOneWidget);
      expect(find.text('蓝鲸之歌'), findsNothing);
    },
  );
}
