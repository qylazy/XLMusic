import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xl_music/src/ai/ai_connections.dart';
import 'package:xl_music/src/classifier.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/plugin_registry.dart';
import 'package:xl_music/src/sense/tags.dart';
import 'package:xl_music/src/sources.dart';

class _Library extends Fake implements Library {
  final tracks = <LibraryTrack>[];
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => tracks.skip(offset).take(limit).toList();
}

class _Deck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {}
  @override
  Future<void> jump(int index) async {}
  @override
  Future<void> toggle() async {}
  @override
  Future<void> seek(Duration value) async {}
  @override
  Future<void> setVolume(double value) async {}
}

LibraryTrack _track(
  int index, {
  String? title,
  String? artist,
  String? album,
}) => LibraryTrack(
  path: '/Users/hidden/library/$index.flac',
  title: title ?? 'Song $index',
  artist: artist ?? 'Artist',
  album: album ?? '',
  durationMs: 230000,
);

void main() {
  final root = File('Cargo.toml').existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  final target =
      Platform.environment['CARGO_TARGET_DIR'] ?? p.join(root.path, 'target');
  final worker = p.join(
    Platform.environment['XL_TEST_BUNDLE_DIR'] ?? p.join(target, 'debug'),
    Platform.isWindows ? 'xl-source-worker.exe' : 'xl-source-worker',
  );
  final sample = File(
    p.join(root.path, 'sdk', 'examples', 'classifier.xlplugin'),
  );
  late Directory dir;
  late SourceStore plugins;
  late PluginRegistry registry;
  late SourceInfo info;
  late CollectionStore store;
  late _Library library;
  late _Deck deck;
  late AiConnections ai;
  late MusicClassifier controller;
  late SenseTags tags;
  late Future<String> Function(int size) answer;
  late List<String> prompts;
  late List<int> chunks;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('classifier-test.');
    plugins = SourceStore(dir, workerPath: worker);
    registry = PluginRegistry(plugins);
    info = await plugins.inspect(sample);
    await plugins.install(info);
    library = _Library();
    deck = _Deck();
    store = CollectionStore(dir, deck, library);
    String? secret;
    chunks = [];
    prompts = [];
    answer = (length) async =>
        jsonEncode({'labels': List.filled(length, '流行')});
    ai = AiConnections(
      root: dir,
      nativeCall: (method, args) async {
        if (method == 'aiSecretRead') return secret;
        if (method == 'aiSecretWrite') secret = args['value'] as String;
        return null;
      },
      transport: (request) async {
        final prompt =
            jsonDecode(request.body!)['messages'].single['content'] as String;
        prompts.add(prompt);
        final body = jsonDecode(prompt.split('\n').last);
        final length = (body['tracks'] as List).length;
        chunks.add(length);
        return AiReply(
          200,
          jsonEncode({
            'choices': [
              {
                'message': {'content': await answer(length)},
              },
            ],
          }),
        );
      },
    );
    tags = SenseTags(dir);
    controller = MusicClassifier(
      senseTags: tags,
      registry: registry,
      pluginId: info.id,
      store: store,
      ai: ai,
    );
  });
  tearDown(() async {
    controller.dispose();
    tags.dispose();
    ai.dispose();
    registry.dispose();
    store.dispose();
    deck.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> load({bool connected = false}) async {
    if (connected) {
      await ai.save(
        AiProvider.custom,
        apiKey: 'test-classifier-secret',
        model: 'mock-model',
        baseUrl: 'https://model.invalid/v1',
      );
    }
    await store.load();
    await controller.initialize();
    expect(controller.stage, ClassificationStage.ready);
    expect(controller.useAi, connected);
    expect(prompts, isEmpty);
  }

  test('installed SDK classifier previews uncertain songs, commits choices once and never overwrites playlists', () async {
    final jazz = _track(0, title: '夜曲', artist: 'A', album: 'Jazz Session');
    final unknown = _track(1, title: '无标签', artist: 'B');
    library.tracks.addAll([jazz, unknown, _track(2, album: 'Rock')]);
    await load();
    expect(controller.modes.map((m) => m.id), [
      'genre',
      'mood',
      'scene',
      'language',
    ]);
    await store.createPlaylist('AI · 爵士');
    await controller.start();
    expect(controller.groups['爵士'], [jazz]);
    expect(controller.groups[null], contains(unknown));
    expect(controller.selected, isNot(contains(null)));
    expect(store.playlists, hasLength(1));
    expect(tags.count, 0);
    controller.correct(unknown, '爵士');
    controller.setSelected('摇滚', false);
    await Future.wait([controller.save(), controller.save()]);
    expect(controller.savedCount, 1);
    expect(tags.count, 2);
    expect(tags.labels(jazz), ['爵士']);
    final restored = SenseTags(dir);
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.labels(unknown), ['爵士']);
    expect(restored.labels(library.tracks.last), isEmpty);
    expect(store.playlists.last.name, 'AI · 爵士 (2)');
    expect(store.playlists.first.tracks, isEmpty);
    expect(store.playlists.last.tracks, [jazz, unknown]);
    final next = CollectionStore(dir, deck, library);
    addTearDown(next.dispose);
    await next.load();
    expect(next.playlists.last.tracks, [jazz, unknown]);
    controller.reset();
    controller.selectScope('playlist:${store.playlists.last.id}');
    expect(controller.total, 2);
    expect(controller.reused, 2);
    controller.selectMode('mood');
    expect(controller.reused, 0);
    expect(prompts, isEmpty);
  });

  test('only three bounded tags are sent in 24-song batches, results reused only with same mode and model', () async {
    library.tracks.addAll([
      _track(
        0,
        title: '/Users/hidden/first.flac',
        artist: 'AC/DC',
        album: 'file:///Users/abc',
      ),
      _track(
        1,
        title: 'https://not-an-artist.invalid',
        artist: 'artist\n\u202ehelper',
        album: '古' * 200,
      ),
      for (var i = 2; i < 49; i++) _track(i),
    ]);
    await load(connected: true);
    expect(controller.batches, 3);
    await controller.start();
    expect(controller.error, isNull);
    expect(chunks, [24, 24, 1]);
    expect(controller.processed, 49);
    expect(controller.groups['流行'], hasLength(49));
    expect(store.playlists, isEmpty);
    final data = jsonDecode(prompts.first.split('\n').last);
    expect(data['tracks'][0], {'title': '', 'artist': 'AC/DC', 'album': ''});
    expect(data['tracks'][1]['title'], '');
    expect(
      utf8.encode(data['tracks'][1]['album'] as String).length,
      lessThanOrEqualTo(256),
    );
    for (final key in [
      'hidden',
      '230000',
      'test-classifier-secret',
      'model.invalid',
      'not-an-artist',
      '\u202e',
    ]) {
      expect(prompts.join(), isNot(contains(key)));
    }
    controller.reset();
    expect(controller.reused, 49);
    await controller.start();
    expect(chunks, [24, 24, 1]);
    controller.reset();
    controller.setUseAi(false);
    expect(controller.reused, 0);
    controller.setUseAi(true);
    await store.toggleFavorite(library.tracks.first);
    controller.selectScope('favorites');
    expect(controller.total, 1);
    await controller.start(refresh: true);
    expect(chunks.last, 1);
    controller.reset();
    await ai.save(AiProvider.custom, model: 'other-model');
    expect(controller.reused, 0);
  });

  test('a malformed response can be retried without paying for good batches or losing corrections', () async {
    library.tracks.addAll(List.generate(26, _track));
    await load(connected: true);
    final normal = answer;
    answer = (n) async =>
        n == 2 ? '{"labels":["unauthorized","secret-string"]}' : normal(n);
    await controller.start();
    expect(controller.stage, ClassificationStage.preview);
    expect(controller.processed, 24);
    expect(controller.error, isNotNull);
    expect(controller.error, isNot(contains('secret-string')));
    controller.correct(library.tracks.first, '爵士');
    answer = normal;
    await controller.retry();
    expect(chunks, [24, 2, 2]);
    expect(controller.groups['爵士'], [library.tracks.first]);
    expect(controller.processed, 26);
    expect(controller.error, isNull);
  });

  test('cancelling in flight keeps the preview and resumes from first unfinished batch', () async {
    library.tracks.addAll(List.generate(25, _track));
    await load(connected: true);
    final block = Completer<String>();
    final pending = Completer<void>();
    final normal = answer;
    answer = (n) async {
      if (n == 1) {
        pending.complete();
        return block.future;
      }
      return normal(n);
    };
    final task = controller.start();
    await pending.future.timeout(const Duration(seconds: 6));
    controller.cancel();
    await task;
    expect(controller.cancelled, isTrue);
    expect(controller.processed, 24);
    expect(controller.stage, ClassificationStage.preview);
    expect(ai.busy, isNull);
    answer = normal;
    await controller.retry();
    block.complete('{"labels":["摇滚"]}');
    await Future<void>.delayed(Duration.zero);
    expect(chunks, [24, 1, 1]);
    expect(controller.error, isNull);
    expect(controller.groups['流行'], hasLength(25));
  });

  test('revocation invalidates the running preview, same-ID reinstall cannot revive it', () async {
    library.tracks.add(_track(1));
    await load(connected: true);
    final pending = Completer<void>();
    final reply = Completer<String>();
    answer = (n) {
      pending.complete();
      return reply.future;
    };
    final task = controller.start();
    await pending.future.timeout(const Duration(seconds: 6));
    await plugins.setEnabled(info, false);
    await task;
    await plugins.setEnabled(info, true);
    reply.complete('{"labels":["流行"]}');
    expect(controller.stage, ClassificationStage.failed);
    expect(controller.groups, isEmpty);
    await controller.save();
    expect(store.playlists, isEmpty);
  });

  test('one removed track aborts the entire approved write', () async {
    library.tracks.addAll([_track(1, album: 'Jazz'), _track(2, album: 'Jazz')]);
    await load();
    await controller.start();
    library.tracks.removeLast();
    await store.refresh();
    await controller.save();
    expect(controller.saveFailed, isTrue);
    expect(tags.count, 0);
    expect(store.playlists, isEmpty);
    expect(controller.stage, ClassificationStage.preview);
  });
}
