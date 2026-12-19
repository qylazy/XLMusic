import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:xl_lyrics/src/api.dart';
import 'package:xl_lyrics/src/providers/kugou.dart';
import 'package:xl_lyrics/src/providers/soda.dart';
import 'package:xl_lyrics/src/store.dart';
import 'package:xl_lyrics/src/timeline.dart';

const soda = SodaProvider();
const kugou = KugouProvider();
const catalog = [soda, kugou];
const key = '/private/user/recordings/song.mp3\u0000original title';

StoredLyrics sample(
  LyricSource source, {
  bool manual = false,
  String text = '[00:01.00]A',
}) => StoredLyrics(
  candidate: LyricCandidate(
    source: source,
    id: '123',
    title: 'Example',
    artist: 'Artist',
    album: 'Album',
    durationMs: 240000,
    extra: const {'url': 'https://example.invalid/', 'key': 'sensitive'},
    payload: const LyricPayload(text: 'discard me'),
  ),
  payload: LyricPayload(text: text, translation: '[00:01.00]甲'),
  manual: manual,
);

void main() {
  late Directory root;
  late LyricStore store;
  late File manifest;
  late File cached;
  final pin = sample(soda.source, manual: true);
  final automatic = sample(kugou.source);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-lyrics-test-');
    store = LyricStore(root);
    await store.load(catalog);
    manifest = File(p.join(root.path, 'lyrics', 'plugins', 'soda.json'));
    cached = File(
      p.join(
        root.path,
        'lyrics',
        'cache',
        '${sha256.convert(utf8.encode(key))}.json',
      ),
    );
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'requires explicit install and an exact local permission snapshot',
    () async {
      expect(store.installed(soda.source), isFalse);
      expect(store.enabled(kugou.source), isFalse);
      await expectLater(store.setEnabled(soda.source, true), throwsStateError);
      await store.save(key, pin);
      expect(root.listSync(), isEmpty);
      await store.install(soda);
      expect(store.enabled(soda.source), isTrue);
      final original = jsonDecode(await manifest.readAsString()) as Map;
      expect(original['permissions'], ['lyrics.search', 'lyrics.read']);
      expect(original['hosts'], unorderedEquals(soda.hosts));
      for (final patch in [
        {'schema': 2},
        {'source': 'qq'},
        {'enabled': 'true'},
        {
          'hosts': ['unexpected.example'],
        },
        {
          'hosts': [...soda.hosts, 'extra.example'],
        },
        {
          'permissions': ['lyrics.search'],
        },
        {
          'permissions': ['lyrics.search', 'lyrics.read', 'files.read'],
        },
        {'unexpected': true},
      ]) {
        await manifest.writeAsString(jsonEncode({...original, ...patch}));
        await store.load(catalog);
        expect(store.installed(soda.source), isFalse);
        await expectLater(
          store.setEnabled(soda.source, true),
          throwsStateError,
        );
      }
      await store.install(soda);
      await store.load(catalog);
      expect(store.enabled(soda.source), isTrue);
    },
  );

  test(
    'disk reload retains only lyric metadata and the chosen content',
    () async {
      await store.install(soda);
      await store.save(key, pin);
      final raw = await cached.readAsString();
      for (final forbidden in [
        'private/user',
        'sensitive',
        'example.invalid',
        'discard me',
        '"extra"',
        '"url"',
        '"key"',
      ]) {
        expect(raw, isNot(contains(forbidden)));
      }
      final restored = LyricStore(root);
      await restored.load(catalog);
      final value = (await restored.read(key))!;
      expect(value.candidate.extra, isEmpty);
      expect(value.candidate.payload, isNull);
      expect(value.candidate.album, pin.candidate.album);
      expect(value.candidate.durationMs, pin.candidate.durationMs);
      expect(value.payload.text, pin.payload.text);
      expect(value.payload.translation, pin.payload.translation);
      expect(value.manual, isTrue);
      expect(await restored.read('$key-other'), isNull);
    },
  );

  test(
    'word timings survive disk reload and v1 manual pins remain readable',
    () async {
      await store.install(soda);
      final upgraded = StoredLyrics(
        candidate: pin.candidate,
        manual: true,
        checkedSources: {soda.source},
        payload: const LyricPayload(
          text: '[00:01]AB',
          translations: {'zh-hans': '[00:01]译文'},
          romanization: '[00:01]ABC',
          wordTimings: {
            1000: [
              LyricWord(text: 'A', startMs: 1000, endMs: 1230),
              LyricWord(text: 'B', startMs: 1350, endMs: 1980),
            ],
          },
        ),
      );
      await store.save(key, upgraded);
      await store.writeDisplayPreferences({
        'words': false,
        'romanization': true,
      });
      final restored = LyricStore(root);
      await restored.load(catalog);
      final loaded = (await restored.read(key))!;
      expect(loaded.payload.wordTimings[1000]!.last.startMs, 1350);
      final line = LyricTimeline.parse(loaded.payload).lines.single;
      expect(line.translations, {'zh-hans': '译文'});
      expect(line.romanization, 'ABC');
      expect(await restored.readDisplayPreferences(), {
        'words': false,
        'romanization': true,
      });
      expect(loaded.checkedSources, {soda.source});
      expect(loaded.candidate.extra, isEmpty);
      final json = jsonDecode(await cached.readAsString()) as Map;
      json['schema'] = 1;
      json.remove('words');
      json.remove('checked');
      await cached.writeAsString(jsonEncode(json));
      final legacy = (await restored.read(key))!;
      expect(legacy.manual, isTrue);
      expect(legacy.checkedSources, isEmpty);
      expect(legacy.payload.wordTimings, isEmpty);
      expect(legacy.payload.text, upgraded.payload.text);
    },
  );

  test('clearing annotations preserves the manually matched source and word timings', () async {
    await store.install(soda);
    final entry = StoredLyrics(
      candidate: pin.candidate,
      manual: true,
      payload: const LyricPayload(
        text: '[00:01]AB',
        translation: '[00:01]译文',
        translations: {'en': '[00:01]Translation'},
        romanization: '[00:01]Reading',
        wordTimings: {
          1000: [LyricWord(text: 'AB', startMs: 1000, endMs: 1500)],
        },
      ),
    );
    await store.save(key, entry);
    final before = await store.cacheUsage();
    expect(before[LyricCachePart.translation]!.entries, 1);
    expect(before[LyricCachePart.romanization]!.entries, 1);
    await store.clearCache({LyricCachePart.romanization});
    expect(
      (await store.read(key))!.payload.translation,
      entry.payload.translation,
    );
    await store.clearCache({LyricCachePart.translation});
    final after = (await store.read(key))!;
    expect(after.manual, isTrue);
    expect(after.candidate.id, entry.candidate.id);
    expect(after.payload.wordTimings[1000]!.single.endMs, 1500);
    expect(after.payload.translation, isEmpty);
    expect(after.payload.translations, isEmpty);
    expect(after.payload.romanization, isEmpty);
    await store.clearCache({LyricCachePart.matches});
    expect(await store.read(key), isNull);
    expect(store.enabled(soda.source), isTrue);
  });

  for (final memory in [true, false]) {
    test(
      'disabled manual selections survive automatic saves (memory=$memory)',
      () async {
        if (memory) store = LyricStore(null);
        await store.load(catalog);
        await store.install(soda);
        await store.install(kugou);
        await store.save(key, pin);
        await store.setEnabled(soda.source, false);
        await store.load(catalog);
        expect(store.installed(soda.source), isTrue);
        expect(store.enabled(soda.source), isFalse);
        expect(await store.read(key), isNull);
        await store.save(key, automatic);
        await store.save('new', pin);
        expect(await store.read(key), isNull);
        await store.setEnabled(soda.source, true);
        expect((await store.read(key))?.candidate.source, soda.source);
        expect(await store.read('new'), isNull);
        await store.forget(key);
        await store.save(key, automatic);
        expect((await store.read(key))?.candidate.source, kugou.source);
        if (memory) expect(root.listSync(), isEmpty);
      },
    );
  }

  test(
    'serializes saves and uninstall, retaining other sources after restart',
    () async {
      await store.install(soda);
      await store.install(kugou);
      await Future.wait([
        store.save(key, automatic),
        store.save(key, pin),
        store.save(key, automatic),
        store.save('other', automatic),
      ]);
      expect((await store.read(key))?.manual, isTrue);
      expect(cached.parent.listSync(), hasLength(2));
      store = LyricStore(root);
      await store.load(catalog);
      await Future.wait([
        store.save('last', pin),
        store.uninstall(soda.source),
        store.save('late', pin),
      ]);
      expect(await manifest.exists(), isFalse);
      expect(await cached.exists(), isFalse);
      expect(cached.parent.listSync(), hasLength(1));
      await store.install(soda);
      expect(await store.read(key), isNull);
      expect(await store.read('last'), isNull);
      expect(await store.read('late'), isNull);
      expect((await store.read('other'))?.candidate.source, kugou.source);
    },
  );

  test('corrupt data fails closed, errors do not break later writes', () async {
    await store.install(soda);
    await store.save(key, pin);
    await cached.writeAsBytes([0xff]);
    expect(await store.read(key), isNull);
    await cached.writeAsString('{"schema":1}');
    expect(await store.read(key), isNull);
    await cached.writeAsString('x' * (LyricStore.maxEntryBytes + 1));
    expect(await store.read(key), isNull);
    await expectLater(
      store.save(
        key,
        sample(soda.source, text: 'x' * LyricStore.maxEntryBytes),
      ),
      throwsFormatException,
    );
    await store.save(key, pin);
    expect((await store.read(key))?.manual, isTrue);
    await manifest.writeAsString('{');
    await store.load(catalog);
    expect(store.installed(soda.source), isFalse);
    expect(await store.read(key), isNull);
  });

  test(
    'eviction skips pinned entries and removes the oldest automatic match',
    () async {
      store = LyricStore(null);
      await store.install(soda);
      await store.install(kugou);
      await store.save(key, pin);
      for (var i = 0; i < LyricStore.maxEntries; i++) {
        await store.save('auto-$i', automatic);
      }
      expect((await store.read(key))?.manual, isTrue);
      expect(await store.read('auto-0'), isNull);
      expect(await store.read('auto-1'), isNotNull);
    },
  );

  test('the byte budget also limits a few large songs', () async {
    store = LyricStore(null);
    await store.install(soda);
    final large = sample(
      soda.source,
      text: 'A' * (LyricStore.maxEntryBytes - 512),
    );
    final count = LyricStore.maxCacheBytes ~/ LyricStore.maxEntryBytes;
    for (var i = 0; i <= count; i++) {
      await store.save('large-$i', large);
    }
    expect(await store.read('large-0'), isNull);
    expect(await store.read('large-1'), isNotNull);
    expect(await store.read('large-$count'), isNotNull);
  });

  test('never follows a substituted cache directory', () async {
    await store.install(soda);
    final external = await Directory(p.join(root.path, 'other')).create();
    await Link(cached.parent.path).create(external.path);
    await expectLater(
      store.save(key, pin),
      throwsA(isA<FileSystemException>()),
    );
    expect(external.listSync(), isEmpty);
  }, skip: Platform.isWindows);
}
