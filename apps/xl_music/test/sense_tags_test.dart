import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/sense/storage.dart';
import 'package:xl_music/src/sense/tags.dart';

LibraryTrack _track({String album = 'A', String path = 'private/music'}) =>
    LibraryTrack(
      path: path,
      title: 'The song',
      artist: 'Artist name',
      album: album,
      durationMs: 55000,
    );

void main() {
  late Directory root;
  late SenseTags tags;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-tags-');
    tags = SenseTags(root);
  });
  tearDown(() async {
    tags.dispose();
    await root.delete(recursive: true);
  });

  Future<void> reload() async {
    tags.dispose();
    tags = SenseTags(root);
    await tags.load();
  }

  test(
    'stored labels follow recording metadata and skip unknown plugin outputs',
    () async {
      final track = _track();
      await tags.remember('bogus', {
        '流行': [track],
      }, corrected: {});
      await tags.remember('genre', {
        '未知标签': [track],
      }, corrected: {});
      expect(tags.count, 0);
      await tags.remember('genre', {
        '摇滚': [track],
      }, corrected: {});
      await tags.remember('mood', {
        '治愈': [track],
      }, corrected: {});
      await reload();
      expect(tags.labels(track), ['摇滚', '治愈']);
      expect(tags.labels(_track(path: 'moved/song')), ['摇滚', '治愈']);
      expect(tags.labels(_track(album: 'Live')), isEmpty);
      final data = await File('${root.path}/sense-tags.json').readAsString();
      expect(data, isNot(contains('private')));
      expect(data, isNot(contains('Artist name')));
      expect(data, isNot(contains('The song')));
    },
  );

  test('explicit edits take precedence over reviewed corrections, which take precedence over guesses', () async {
    final track = _track();
    await tags.remember(
      'genre',
      {
        '流行': [track],
      },
      corrected: {track},
    );
    await reload();
    await tags.remember('genre', {
      '摇滚': [track],
    }, corrected: {});
    expect(tags.labels(track), ['流行']);
    await tags.remember(
      'genre',
      {
        '金属': [track],
      },
      corrected: {track},
    );
    expect(tags.labels(track), ['金属']);
    await tags.setLabels(track, ['民谣', '专注', '民谣']);
    await reload();
    await tags.remember(
      'genre',
      {
        '流行': [track],
      },
      corrected: {track},
    );
    await tags.remember('language', {
      '日语': [track],
    }, corrected: {});
    expect(tags.labels(track), ['民谣', '专注', '日语']);
    await tags.setLabels(track, []);
    await reload();
    expect(tags.labels(track), isEmpty);
    expect(tags.count, 0);
  });

  test(
    'edits serialize, failed writes do not replace the last accepted entry',
    () async {
      final track = _track();
      final other = _track(album: 'B');
      await Future.wait([
        tags.setLabels(track, ['民谣']),
        tags.setLabels(other, ['古典']),
      ]);
      await reload();
      expect(tags.count, 2);
      final blocked = Directory('${root.path}/sense-tags.json');
      await File(blocked.path).delete();
      await blocked.create();
      await expectLater(
        tags.setLabels(track, ['爵士']),
        throwsA(isA<FileSystemException>()),
      );
      expect(tags.labels(track), ['民谣']);
      await blocked.delete();
      await tags.clear();
      await reload();
      expect(tags.count, 0);
    },
  );

  test(
    'shared file helper rejects damaged data, symlinks and excessive size',
    () async {
      final file = File('${root.path}/store');
      await file.writeAsString('{');
      expect(await readSenseFile(file.path), isNull);
      await writeSenseFile(file.path, {'version': 1});
      final link = await Link('${root.path}/alias').create(file.path);
      expect(await readSenseFile(link.path), isNull);
      expect(await readSenseFile(file.path, limit: 2), isNull);
      await expectLater(
        writeSenseFile(file.path, {'version': 2}, limit: 2),
        throwsA(isA<FileSystemException>()),
      );
      expect(await readSenseFile(file.path), {'version': 1});
    },
  );
}
