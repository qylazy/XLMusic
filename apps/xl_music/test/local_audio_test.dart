import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/local_audio_ui.dart';
import 'package:xl_music/src/local_mix_ui.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/desktop_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/local_audio.dart';
import 'package:xl_music/src/local_taste.dart';

LibraryTrack song(String path, [String? name]) => LibraryTrack(
  path: path,
  title: name ?? path,
  artist: path,
  album: '',
  durationMs: 180000,
);
List<double> audio(int band, double bpm, [double confidence = .9]) => [
  for (var i = 0; i < 10; i++) i == band ? 1.0 : 0.0,
  .5,
  bpm,
  confidence,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'local library picker filters and selects without a platform login',
    (tester) async {
      final deck = _Deck();
      final root = Directory.systemTemp;
      final store = CollectionStore(root, deck, LocalLibrary(root));
      addTearDown(() {
        store.dispose();
        deck.dispose();
      });
      store.audio!.readTaste = () => LocalTaste(
        tracks: store.allTracks,
        labels: (_) => [],
        favorites: {'Beta'},
        votes: {},
        events: [],
        notes: [],
        rules: [],
        now: DateTime.now(),
      );
      store.audio!
        ..toggle()
        ..sync([song('Alpha'), song('Beta')]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LocalAudioButton(store: store)),
        ),
      );
      await tester.tap(find.byType(LocalAudioButton));
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsNWidgets(2));
      await tester.enterText(find.byType(TextField), 'bet');
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
      await tester.tap(find.text('Beta').first);
      await tester.pumpAndSettle();
      expect(find.text('Beta · Beta'), findsOneWidget);
      expect(find.textContaining('已结合音乐记忆'), findsNothing);
      expect(find.textContaining('Sound + music memory'), findsNothing);
      expect(deck.tracks, isEmpty);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    },
    skip: !hasDesktopWorkspace,
  );
  testWidgets(
    'local mixes update favorites in place, support narrow panels and preview without playback',
    (tester) async {
      final deck = _Deck();
      final root = await tester.runAsync(
        () => Directory.systemTemp.createTemp(),
      ) as Directory;
      final store = CollectionStore(root, deck, LocalLibrary(root));
      final favorites = ValueNotifier({'Alpha'});
      addTearDown(() async {
        store.dispose();
        deck.dispose();
        favorites.dispose();
        await root.delete(recursive: true);
      });
      final index = store.audio!;
      index.toggle();
      index.sync([song('Alpha'), song('Beta')]);
      index.tasteChanges = favorites;
      index.readTaste = () => LocalTaste(
        tracks: index.tracks,
        labels: (_) => [],
        favorites: favorites.value,
        votes: {},
        events: [],
        notes: [],
        rules: [],
        now: DateTime.now(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: LocalMixPanel(store: store, onExit: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '收藏的歌');
      await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('Alpha')), findsOneWidget);
      expect(find.text('Beta'), findsNothing);
      Future<void> settleFileOperation(bool Function() done) async {
        for (var i = 0; i < 100 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(done(), isTrue);
      }

      final add = find.byIcon(Icons.playlist_add_rounded);
      await settleFileOperation(
        () =>
            tester
                .widget<IconButton>(
                  find.ancestor(of: add, matching: find.byType(IconButton)),
                )
                .onPressed !=
            null,
      );
      await tester.tap(add);
      await settleFileOperation(
        () => find.byType(InputChip).evaluate().isNotEmpty,
      );
      expect(
        await tester.runAsync(
          () => File('${root.path}/local_mix_rules.json').readAsString(),
        ),
        contains('收藏的歌'),
      );
      favorites.value = {'Beta'};
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
      expect(find.byKey(const ValueKey('Beta')), findsOneWidget);
      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('很久没听'));
      await tester.pumpAndSettle();
      expect(find.text('Beta'), findsNothing);
      expect(deck.tracks, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !hasDesktopWorkspace,
  );
  test('rescan while decoding drops stale work and prioritizes exactly once across stat batches', () async {
    final dir = await Directory.systemTemp.createTemp();
    final db = _DB();
    final index = LocalAudioIndex.withDatabase(dir, db);
    final entered = Completer<void>(), finish = Completer<void>();
    final paths = <String>[];
    db.reader = (path) async {
      paths.add(path);
      if (paths.length == 1) {
        entered.complete();
        await finish.future;
      }
      return audio(2, 120);
    };
    addTearDown(() async {
      index.dispose();
      if (!finish.isCompleted) finish.complete();
      await dir.delete(recursive: true);
    });
    final tracks = [
      for (var i = 0; i < 38; i++)
        song((await File('${dir.path}/$i').writeAsString('x')).path),
    ];
    index.sync(tracks);
    await entered.future;
    index.prioritize(tracks[22].path);
    index.sync(tracks.sublist(1));
    finish.complete();
    while (index.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(paths[1], tracks[22].path);
    expect(paths, unorderedEquals(tracks.map((t) => t.path)));
    expect(index.ready, tracks.length - 1);
    expect(index.vector(tracks.first), isNull);
    expect(db.rows.containsKey(tracks.first.path), isFalse);
    expect(index.error, isFalse);
  });

  test('reuses cached vectors and reindexes only changed files', () async {
    final root = await Directory.systemTemp.createTemp();
    final db = _DB();
    final calls = <String>[];
    db.reader = (path) async {
      calls.add(path);
      return audio(2, 120);
    };
    addTearDown(() async {
      await root.delete(recursive: true);
    });
    final a = await File('${root.path}/one').writeAsString('1');
    final b = await File('${root.path}/two').writeAsString('2');
    Future<void> scan(List<File> files) async {
      final index = LocalAudioIndex.withDatabase(root, db);
      index.sync(files.map((f) => song(f.path)).toList());
      while (index.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(index.error, false);
      expect(index.ready, files.length);
      index.dispose();
    }

    await scan([a, b]);
    await scan([a, b]);
    expect(calls, [a.path, b.path]);
    db.rows[b.path] = AudioFeatureRow(
      path: b.path,
      stamp: db.rows[b.path]!.stamp,
      data: 'corrupt',
    );
    await scan([a, b]);
    expect(calls, [a.path, b.path, b.path]);
    calls.clear();
    await a.writeAsString('changed');
    await scan([a]);
    expect(calls, [a.path]);
    expect(db.rows.keys, [a.path]);
  });
  test('acoustic distance is symmetric and invalid or uncertain evidence is not a tempo', () {
    final left = audio(3, 112), right = audio(3, 123);
    expect(
      audioDistance(left, right).$1,
      closeTo(audioDistance(right, left).$1, 1e-12),
    );
    expect(audioTempo(audio(3, 112, .12)), isNull);
    expect(validAudioFeatures([1]), isFalse);
    expect(validAudioFeatures(audio(4, double.nan)), isFalse);
    expect(validAudioFeatures(audio(10, 120)), isFalse);
    expect(validAudioFeatures(audio(3, 0, 0)), isTrue);
    expect(
      similarAudio(
        song('x'),
        [song('a')],
        {
          'x': left,
          'a': [0],
        },
      ),
      isEmpty,
    );
  });

  test('prefers similar spectra and reliable rhythm, skips missing and duplicate works', () {
    final songs = [
      song('seed'),
      song('cover', 'Seed'),
      song('missing'),
      song('other'),
      song('slow', 'Same'),
      song('near', 'Same'),
      song('slower'),
    ];
    final matches = similarAudio(songs.first, songs, {
      'seed': audio(2, 120),
      'cover': audio(2, 120),
      'other': audio(6, 120),
      'near': audio(2, 118),
      'slow': audio(2, 88),
      'slower': audio(2, 80),
    });
    expect(matches.map((m) => m.track.path), ['near', 'slower']);
    expect(matches.first.bpm, 118);
    expect(matches[1].bpm, isNull);
  });
  test(
    'never claims an unreliable tempo, caps results and waits for the seed',
    () {
      final songs = List.generate(30, (i) => song('track$i'));
      expect(similarAudio(songs.first, songs, {}), isEmpty);
      final matches = similarAudio(songs.first, songs, {
        for (final t in songs) t.path: audio(0, 100, .01),
      });
      expect(matches.length, 20);
      expect(
        matches.every((m) => m.bpm == null && m.track != songs.first),
        isTrue,
      );
    },
  );
}

class _DB extends Fake implements LocalFeatureStore {
  final rows = <String, AudioFeatureRow>{};
  late Future<List<double>?> Function(String) reader;

  @override
  Future<List<double>?> analyze(String path) => reader(path);

  @override
  Future<List<AudioFeatureRow>> read() async => rows.values.toList();

  @override
  Future<void> update(List<String> remove, List<AudioFeatureRow> upsert) async {
    for (final path in remove) {
      rows.remove(path);
    }
    for (final entry in upsert) {
      rows[entry.path] = entry;
    }
  }
}

class _Deck extends Deck {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
