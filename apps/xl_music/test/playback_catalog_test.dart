import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/library.dart';

LibraryTrack _track(int id) => LibraryTrack(
  path: '/music/$id.wav',
  title: '$id',
  artist: '',
  album: '',
  durationMs: 1000,
);

class _Library implements Library {
  _Library(this.find);
  final Future<List<LibraryTrack>> Function(String, int, int) find;

  @override
  Future<List<LibraryTrack>> search(String query, int offset, int limit) =>
      find(query, offset, limit);

  @override
  Future<int?> pick({required bool folder}) async => 0;

  @override
  Future<void> remove(LibraryTrack track) async {}
}

class _Ordered extends _Library implements SortableLibrary {
  _Ordered(this.items)
    : super(
        (_, offset, limit) async => items.skip(offset).take(limit).toList(),
      );
  final List<LibraryTrack> items;

  @override
  Library ordered(LibraryOrder order) =>
      order == LibraryOrder.duration ? _Ordered(items.reversed.toList()) : this;
}

void main() {
  test(
    'one sort order drives each list page and play-all across pages',
    () async {
      final items = List.generate(252, _track);
      final catalog = Catalog(_Ordered(items));
      addTearDown(catalog.dispose);
      await catalog.reload();
      expect(catalog.tracks, items.take(100));
      await catalog.orderBy(LibraryOrder.duration);
      expect(catalog.tracks, items.reversed.take(100));
      await catalog.reload(append: true);
      expect(catalog.tracks, items.reversed.take(200));
      expect(await catalog.allTracks(), items.reversed);
      await catalog.orderBy(LibraryOrder.defaultOrder);
      expect(await catalog.allTracks(), items);
    },
  );

  test(
    'full search follows raw offsets, de-duplicates, and respects order',
    () async {
      final rows = [for (var i = 0; i < 253; i++) _track(i)];
      rows.insert(100, rows[99]);
      final calls = <(String, int)>[];
      final catalog = Catalog(
        _Library((query, offset, limit) async {
          calls.add((query, offset));
          return rows.skip(offset).take(limit).toList();
        }),
      )..filter(' ambient ');
      addTearDown(catalog.dispose);

      final full = await catalog.allTracks();
      expect(full.map((track) => track.title), [
        for (var i = 0; i < 253; i++) '$i',
      ]);
      expect(calls, [('ambient', 0), ('ambient', 100), ('ambient', 200)]);
      expect(catalog.tracks, isEmpty);
    },
  );

  test('query changes cancel a request suspended on a later page', () async {
    final page = Completer<List<LibraryTrack>>();
    final laterPage = Completer<void>();
    final catalog = Catalog(
      _Library((query, offset, limit) async {
        if (offset == 0) return List.generate(limit, _track);
        laterPage.complete();
        return page.future;
      }),
    );
    addTearDown(catalog.dispose);
    final result = expectLater(
      catalog.allTracks(),
      throwsA(isA<CatalogRequestCancelled>()),
    );
    await laterPage.future;
    catalog.filter('new');
    page.complete([_track(200)]);
    await result;
  });

  test(
    'a shifted page boundary cancels instead of returning a mixed queue',
    () async {
      final catalog = Catalog(
        _Library((query, offset, limit) async {
          if (offset == 0) return List.generate(limit, _track);
          return [_track(offset + 1)];
        }),
      );
      addTearDown(catalog.dispose);
      await expectLater(
        catalog.allTracks(),
        throwsA(isA<CatalogRequestCancelled>()),
      );
    },
  );

  test('new play-all and disposal supersede unfinished requests', () async {
    final pages = <Completer<List<LibraryTrack>>>[];
    final catalog = Catalog(
      _Library((query, offset, limit) {
        final page = Completer<List<LibraryTrack>>();
        pages.add(page);
        return page.future;
      }),
    );
    final first = expectLater(
      catalog.allTracks(),
      throwsA(isA<CatalogRequestCancelled>()),
    );
    final second = expectLater(
      catalog.allTracks(),
      throwsA(isA<CatalogRequestCancelled>()),
    );
    pages[0].complete([_track(1)]);
    await first;
    catalog.dispose();
    pages[1].completeError(StateError('late database error'));
    await second;
  });

  test('library edits and direct playback invalidate play-all', () async {
    Completer<List<LibraryTrack>> page = Completer();
    final catalog = Catalog(_Library((query, offset, limit) => page.future));
    addTearDown(catalog.dispose);

    final first = expectLater(
      catalog.allTracks(),
      throwsA(isA<CatalogRequestCancelled>()),
    );
    catalog.cancelAllTracks();
    page.complete([_track(1)]);
    await first;

    page = Completer();
    final second = expectLater(
      catalog.allTracks(),
      throwsA(isA<CatalogRequestCancelled>()),
    );
    final remove = catalog.remove(_track(1));
    page.complete([_track(1)]);
    await second;
    await remove;
  });
}
