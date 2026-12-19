import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/cloud_art_preference.dart';
import 'package:xl_music/src/cloud_collection_art.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/queue_page.dart';
import 'package:xl_music/src/track_art.dart';
import 'package:xl_music/src/transport.dart';

class _Library extends Fake implements Library {}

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

final _cover = Uri.parse(
  'https://y.gtimg.cn/music/photo_new/T002R300x300M00000123456789abc.jpg',
);

TransientTrack _track() => TransientTrack(
  owner: Object(),
  title: '漫游',
  artist: '星澜',
  coverPlatform: AccountPlatform.qq,
  coverUrl: _cover,
  resolve: (_) => throw StateError('No audio requested by the view'),
);

void main() {
  setUp(() {
    final local = TrackArt.defaultLoader;
    final online = CloudPlaylistArt.defaultLoader;
    CloudPlaylistArt.clearCache();
    addTearDown(() {
      TrackArt.defaultLoader = local;
      CloudPlaylistArt.defaultLoader = online;
      CloudPlaylistArt.clearCache();
      TrackArt.clearCache();
    });
  });

  testWidgets(
    'queue and transport use the same cloud cover setting and keep local actions out',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final deck = _Deck();
      final store = CollectionStore(null, deck, _Library());
      addTearDown(deck.dispose);
      addTearDown(store.dispose);
      final track = _track();
      await deck.open([track], 0);
      var localReads = 0;
      TrackArt.defaultLoader = (_) async {
        localReads++;
        return null;
      };
      final requests = <Uri>[];
      CloudPlaylistArt.defaultLoader = (_, url, _) async {
        requests.add(url);
        return null;
      };

      Widget page(bool enabled) => MaterialApp(
        theme: musicTheme(),
        home: CloudArtPreference(
          enabled: enabled,
          child: Scaffold(
            body: QueuePage(
              deck: deck,
              store: store,
              wide: true,
              lowHeight: false,
            ),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Transport(deck, onQueue: () {}, onToggleFavorite: () {}),
              ],
            ),
          ),
        ),
      );
      await tester.pumpWidget(page(true));
      await tester.pumpAndSettle();
      expect(requests, isNotEmpty);
      expect(requests.toSet(), {_cover});
      expect(find.byType(CloudPlaylistArt), findsNWidgets(2));
      expect(find.byTooltip('QQ 音乐'), findsOneWidget);
      expect(find.byTooltip('收藏当前歌曲'), findsOneWidget);
      expect(find.byTooltip('收藏'), findsNothing);
      expect(find.byTooltip('下一首播放'), findsNothing);
      expect(find.byTooltip('移出队列'), findsOneWidget);
      expect(find.byTooltip('歌曲选项'), findsNothing);
      requests.clear();
      await tester.pumpWidget(page(false));
      await tester.pumpAndSettle();
      expect(find.byType(CloudPlaylistArt), findsNothing);
      expect(requests, isEmpty);
      expect(localReads, 0);
      expect(TrackArt.hasCached(track.path), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('replacing a local song invalidates its late embedded art read', (
    tester,
  ) async {
    final local = Completer<Uint8List?>();
    final reads = <String>[];
    TrackArt.defaultLoader = (item) {
      reads.add(item.path);
      return local.future;
    };
    CloudPlaylistArt.defaultLoader = (_, _, _) async => null;
    Widget tile(LibraryTrack item) => MaterialApp(
      theme: musicTheme(),
      home: Center(child: TrackArt(track: item, circular: true)),
    );
    await tester.pumpWidget(
      tile(
        LibraryTrack(
          path: 'local.flac',
          title: 'Local',
          artist: '',
          album: '',
          durationMs: 2000,
        ),
      ),
    );
    await tester.pumpWidget(tile(_track()));
    local.complete(Uint8List.fromList([1, 2, 3]));
    await tester.pumpAndSettle();
    expect(reads, ['local.flac']);
    expect(
      tester.widget<CloudPlaylistArt>(find.byType(CloudPlaylistArt)).showBadge,
      isFalse,
    );
    expect(find.byType(Image), findsNothing);
  });
}
