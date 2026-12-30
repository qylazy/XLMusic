import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/unified_music.dart';
import 'package:xl_music/src/playback.dart';

void main() {
  late _Library library;
  late _Deck deck;
  late CollectionStore store;

  setUp(() {
    library = _Library();
    deck = _Deck();
    addTearDown(deck.dispose);
  });

  CollectionStore open([Directory? directory]) {
    final next = CollectionStore(directory, deck, library);
    addTearDown(next.dispose);
    return next;
  }

  Future<Directory> temp() async {
    final directory = await Directory.systemTemp.createTemp('xl-collections-');
    addTearDown(() => directory.delete(recursive: true));
    return directory;
  }

  test(
    'platform bookmarks survive restart and remain scoped to the owner',
    () async {
      final dir = await temp();
      var owner = 'a' * 64;
      CollectionStore create() {
        final result = CollectionStore(
          dir,
          deck,
          library,
          historyAccount: (_) => owner,
        );
        addTearDown(result.dispose);
        return result;
      }

      const row = CloudMusicRow((
        platform: AccountPlatform.soda,
        web: false,
      ), AccountItem('123', 'Title', 'Artist'));
      final first = create();
      await first.load();
      final feedback = <bool>[];
      first.onBookmarkChanged = (_, _, liked) => feedback.add(liked);
      await first.toggleBookmark(row);
      expect(feedback, [true]);
      final restored = create();
      await restored.load();
      expect(restored.bookmarks.single.key, row.key);
      owner = 'b' * 64;
      expect(restored.bookmarks, isEmpty);
      owner = 'a' * 64;
      restored.onBookmarkChanged = (_, _, liked) => feedback.add(liked);
      await restored.toggleBookmark(row);
      expect(restored.bookmarks, isEmpty);
      expect(feedback, [true, false]);
      final pending = restored.toggleBookmark(row);
      await restored.clearHistory();
      await pending;
      expect(feedback, [
        true,
        false,
      ], reason: 'an edit started before clear cannot recreate evidence');
      final revoked = restored.toggleBookmark(row);
      owner = 'b' * 64;
      await revoked;
      expect(feedback, [true, false]);
    },
  );
  test(
    'search history is bounded, case-insensitive and survives reload',
    () async {
      final root = await temp();
      store = open(root);
      await store.load();
      await Future.wait([
        for (int i = 0; i < 22; i++) store.rememberSearch('Song $i'),
        store.rememberSearch(' song 20 '),
      ]);
      expect(store.searchHistory, hasLength(20));
      expect(store.searchHistory.take(2), ['song 20', 'Song 21']);
      final restored = open(root);
      await restored.load();
      expect(restored.searchHistory, store.searchHistory);
      await restored.removeSearch('song 20');
      expect(restored.searchHistory.first, 'Song 21');
      await restored.clearSearchHistory();
      final cleared = open(root);
      await cleared.load();
      expect(cleared.searchHistory, isEmpty);
    },
  );

  test(
    'album playback uses disc and track tags without reshuffling playlists',
    () async {
      LibraryTrack song(String name, {int? disc, int? track}) => LibraryTrack(
        title: name,
        path: '/music/$name.flac',
        artist: 'Duo',
        album: 'Complete',
        durationMs: 25000,
        discNumber: disc,
        trackNumber: track,
      );
      library.tracks.addAll([
        song('A', disc: 2, track: 1),
        song('B'),
        song('C', track: 3),
        song('D', disc: 1, track: 1),
        song('E', track: 2),
        song('F'),
      ]);
      store = open();
      await store.load();
      expect(store.allTracks, library.tracks);
      expect(store.artists['Duo'], library.tracks);
      expect(store.albums.values.single.map((e) => e.title), [
        'D',
        'E',
        'C',
        'B',
        'F',
        'A',
      ]);
    },
  );

  test('indexes 235 tracks and keeps same-title albums apart', () async {
    library.tracks.addAll(
      List.generate(235, (i) => _song(i, artist: i < 120 ? '甲' : '乙')),
    );
    store = open();
    await store.load();

    expect(library.offsets, [0, 100, 200]);
    expect(store.allTracks, library.tracks);
    expect(store.artists.keys, ['甲', '乙']);
    expect(store.albums.values.map((tracks) => tracks.length), [120, 115]);
    final key = CollectionStore.albumKey(library.tracks.last);
    expect(store.albums[key]!.first.artist, '乙');
    expect(() => store.albums[key]!.clear(), throwsUnsupportedError);

    await store.toggleFavorite(library.tracks.last);
    expect(store.favorites.single, library.tracks.last);
    final newStore = open();
    await newStore.load();
    expect(newStore.favorites, isEmpty);
  });

  test(
    'serializes playlist edits and restores order and stable paths',
    () async {
      final root = await temp();
      final first = _song(1);
      final middle = _song(2);
      final last = _song(3);
      library.tracks.addAll([first, middle, last]);
      store = open(root);
      await store.load();

      await Future.wait([
        store.createPlaylist(' 夜间 '),
        store.createPlaylist('通勤'),
        store.toggleFavorite(first),
        store.toggleFavorite(last),
      ]);
      final id = store.playlists.first.id;
      await Future.wait([
        store.addToPlaylist(id, first),
        store.addToPlaylist(id, middle),
        store.addToPlaylist(id, last),
        store.addToPlaylist(id, first),
        store.moveTrack(id, 0, 2),
        store.renamePlaylist(id, '晚间'),
        store.movePlaylist(0, 1),
      ]);
      expect(store.playlists.map((list) => list.name), ['通勤', '晚间']);
      expect(store.playlists.last.tracks, [middle, last, first]);

      final changed = _song(1, title: '已修正的标签');
      library.tracks[0] = changed;
      final restarted = open(root);
      await restarted.load();
      expect(restarted.isFavorite(changed), isTrue);
      expect(restarted.favorites, [changed, last]);
      expect(restarted.playlists.last.id, id);
      expect(restarted.playlists.last.name, '晚间');
      expect(restarted.playlists.last.tracks, [middle, last, changed]);
      await restarted.removeFromPlaylist(id, changed);
      expect(restarted.playlists.last.tracks, [middle, last]);
      await restarted.deletePlaylist(id);
      expect(restarted.playlists.single.name, '通勤');
      expect(restarted.allTracks, [changed, middle, last]);
      expect(restarted.favorites, [changed, last]);
    },
  );

  test(
    'restores display order and preserves entries outside the loaded page',
    () async {
      final root = await temp();
      store = open(root);
      await store.load();
      await store.moveDisplayItem('daily', ['a', 'b', 'c'], 'a', 'b');
      await store.moveDisplayItem('daily', ['a', 'c'], 'c', 'a');
      await store.moveDisplayItem('recommendations', ['x', 'y'], 'y', 'x');
      final restarted = open(root);
      await restarted.load();
      expect(restarted.displayOrder('daily'), ['b', 'c', 'a']);
      expect(restarted.displayOrder('recommendations'), ['y', 'x']);
      expect(restarted.displayOrder('playlist-tabs'), isEmpty);
    },
  );

  test(
    'local collection views survive history edits but follow new metadata',
    () async {
      final track = _song(1);
      library.tracks.add(track);
      store = open(await temp());
      expect(store.favorites, isEmpty);
      expect(store.playlists, isEmpty);
      await store.load();
      await store.createPlaylist('Demo');
      await store.addToPlaylist(store.playlists.single.id, track);
      await store.toggleFavorite(track);
      final likes = store.favorites;
      final lists = store.playlists;
      expect(likes.single, same(track));
      expect(lists.single.tracks.single, same(track));
      expect(likes.clear, throwsUnsupportedError);
      expect(lists.single.tracks.clear, throwsUnsupportedError);
      await store.rememberSearch('test');
      expect(store.playlists, same(lists));
      expect(store.favorites, same(likes));
      final updated = _song(2, path: track.path);
      library.tracks[0] = updated;
      await store.refresh();
      expect(store.playlists.single.tracks.single, same(updated));
      expect(store.favorites.single, same(updated));
      await store.toggleFavorite(updated);
      expect(store.favorites, isEmpty);
      expect(likes.single, same(track));
      expect(lists.single.tracks.single, same(track));
    },
  );

  test(
    'removing an index entry leaves its file and supports visible moves',
    () async {
      final directory = await temp();
      final first = _song(1);
      final missingFile = await File('${directory.path}/2.flac')
          .writeAsString('original');
      final middle = _song(2, path: missingFile.path);
      final last = _song(3);
      library.tracks.addAll([first, middle, last]);
      store = open(directory);
      await store.load();
      await store.createPlaylist('顺序');
      final id = store.playlists.single.id;
      for (final track in library.tracks) {
        await store.addToPlaylist(id, track);
      }
      await store.toggleFavorite(middle);

      await library.remove(middle);
      await store.refresh();
      expect(store.allTracks, [first, last]);
      expect(store.playlists.single.tracks, [first, last]);
      expect(store.favorites, isEmpty);
      await store.moveTrack(id, 0, 1);
      expect(store.playlists.single.tracks, [last, first]);
      expect(await missingFile.readAsString(), 'original');

      library.tracks.add(middle);
      await store.refresh();
      expect(store.playlists.single.tracks, [last, middle, first]);
      expect(store.favorites, [middle]);
    },
  );

  test(
    'ignores queue selection and seeks, respects privacy across restarts',
    () async {
      final root = await temp();
      final first = _song(1);
      final second = _song(2);
      final third = _song(3);
      library.tracks.addAll([first, second, third]);
      store = open(root);
      await store.load();

      await deck.open(library.tracks, 0);
      await deck.seek(const Duration(seconds: 12));
      await deck.toggle();
      await deck.seek(const Duration(seconds: 25));
      await deck.seek(const Duration(seconds: 30));
      await store.refresh();
      expect(store.history, isEmpty);
      expect(await File('${root.path}/collections.json').exists(), isFalse);

      deck.tick();
      deck.tick();
      await store.refresh();
      expect(store.history, [first]);
      deck.play(1);
      deck.play(0);
      await store.refresh();
      expect(store.history, [first, second]);

      await store.removeHistory(second);
      final disable = store.setHistoryEnabled(false);
      deck.play(2);
      await disable;
      final file = File('${root.path}/collections.json');
      final disabledState = await file.readAsString();
      deck.play(1);
      await store.refresh();
      expect(store.history, [first]);
      expect(await file.readAsString(), disabledState);

      final reopened = open(root);
      await reopened.load();
      expect(reopened.historyEnabled, isFalse);
      expect(reopened.history, [first]);
      deck.play(2);
      await reopened.refresh();
      expect(await file.readAsString(), disabledState);
      await reopened.clearHistory();
      await reopened.setHistoryEnabled(true);
      await reopened.refresh();
      expect(reopened.history, isEmpty);
      deck.play(1);
      await reopened.refresh();
      expect(reopened.history, [second]);
    },
  );

  test('keeps the newest 200 unique paths and detaches on dispose', () async {
    final tracks = List.generate(205, (i) => _song(i));
    library.tracks.addAll(tracks);
    store = CollectionStore(null, deck, library);
    var disposed = false;
    addTearDown(() {
      if (!disposed) store.dispose();
    });
    await store.load();
    await deck.open(tracks, 0);
    for (var i = 0; i < tracks.length; i++) {
      deck.play(i);
    }
    deck.play(10);
    await store.refresh();

    final expected = [
      tracks[10],
      ...tracks.reversed.where((t) => t != tracks[10]),
    ];
    expect(store.history, expected.take(200));
    store.dispose();
    disposed = true;
    deck.play(1);
    await store.refresh();
    expect(store.history, expected.take(200));
  });

  test(
    'recovers from damaged state and retries a failed atomic write',
    () async {
      final directory = await temp();
      final file = File(p.join(directory.path, 'collections.json'));
      final track = _song(1);
      library.tracks.add(track);
      await file.writeAsString('{"favorites":[');
      store = open(directory);
      await store.load();
      expect(store.favorites, isEmpty);
      await store.createPlaylist('可恢复');
      expect((jsonDecode(await file.readAsString()) as Map)['version'], 1);

      await file.writeAsString(
        jsonEncode({
          'favorites': [track.path, track.path, 27],
          'historyEnabled': false,
          'history': [null, track.path],
          'playlists': [
            {
              'id': 'id',
              'name': '旧歌单',
              'paths': [track.path, track.path],
            },
            {'id': 'id', 'name': '重复'},
            {'id': 1, 'name': '损坏'},
          ],
        }),
      );
      final reopened = open(directory);
      await reopened.load();
      expect(reopened.favorites, [track]);
      expect(reopened.historyEnabled, isFalse);
      expect(reopened.history, [track]);
      expect(reopened.playlists.single.tracks, [track]);

      await file.delete();
      final blocked = await Directory(file.path).create();
      await expectLater(
        reopened.toggleFavorite(track),
        throwsA(isA<FileSystemException>()),
      );
      expect(reopened.favorites, [track]);
      await blocked.delete();
      await reopened.toggleFavorite(track);
      expect(reopened.favorites, isEmpty);
      expect(await directory.list().map((entity) => entity.path).toList(), [
        file.path,
      ]);
    },
  );
}

LibraryTrack _song(
  int n, {
  String? path,
  String? title,
  String artist = '歌手',
}) => LibraryTrack(
  path: path ?? '/music/$n.flac',
  title: title ?? '歌曲 $n',
  artist: artist,
  album: '现场',
  durationMs: 180000,
);

class _Library implements Library {
  final tracks = <LibraryTrack>[];
  final offsets = <int>[];

  @override
  Future<List<LibraryTrack>> search(String query, int offset, int limit) async {
    offsets.add(offset);
    return tracks.skip(offset).take(limit).toList();
  }

  @override
  Future<int?> pick({required bool folder}) async => null;

  @override
  Future<void> remove(LibraryTrack track) async {
    tracks.remove(track);
  }
}

class _Deck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    await jump(start);
  }

  @override
  Future<void> jump(int target) async {
    index = target;
    playing = false;
    position.value = Duration.zero;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async {
    position.value = value;
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> setVolume(double value) async => volume = value;

  void tick() => position.value += const Duration(milliseconds: 125);

  void play(int target) {
    index = target;
    playing = false;
    position.value = Duration.zero;
    notifyListeners();
    playing = true;
    notifyListeners();
    tick();
    tick();
  }
}
