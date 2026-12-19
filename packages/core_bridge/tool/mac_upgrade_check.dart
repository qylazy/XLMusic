// Run directly with the Dart VM to use the existing workspace package config
// without running pub resolution or the native build hook:
// dart --disable-dart-dev packages/core_bridge/tool/mac_upgrade_check.dart \
//   /absolute/old/XLMusic.app /absolute/new/XLMusic.app
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:xl_core_bridge/xl_core_bridge.dart';

const _usage =
    'Usage: dart --disable-dart-dev '
    'packages/core_bridge/tool/mac_upgrade_check.dart '
    '/absolute/old/XLMusic.app /absolute/new/XLMusic.app';
const _tempPrefix = 'xlmusic-mac-upgrade-';
const _pageSize = 100;
const _numberedTracks = 305;
const _archiveAlbum = 'Archive Collection';

enum _Phase { seed, upgrade, rollback }

Future<void> main(List<String> args) async {
  if (args.length == 1 && args.single == '--help') {
    stdout.writeln(_usage);
    return;
  }
  try {
    if (!Platform.isMacOS) throw UnsupportedError('Requires macOS.');
    if (args.length == 3 && args.first == '--worker') {
      await _runWorker(_Phase.values.byName(args[1]), _Bundle(args[2]));
      return;
    }
    if (args.length != 2) throw ArgumentError(_usage);
    await _checkUpgrade(_Bundle(args[0]), _Bundle(args[1]));
  } on ArgumentError catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exitCode = 1;
  }
}

class _Bundle {
  _Bundle(String path) {
    final app = Directory(path);
    if (!app.isAbsolute || !RegExp(r'\.app/?$').hasMatch(app.uri.path)) {
      throw ArgumentError('Expected an absolute .app path: $path');
    }
    if (!app.existsSync()) throw ArgumentError('App not found: $path');
    appPath = app.resolveSymbolicLinksSync();
    executableDirectory = Directory('$appPath/Contents/MacOS');
    final binary = File(
      '$appPath/Contents/Frameworks/xl_core.framework/xl_core',
    );
    if (!executableDirectory.existsSync() || !binary.existsSync()) {
      throw ArgumentError('Missing Contents/MacOS or bundled xl_core: $path');
    }
    framework = File(binary.resolveSymbolicLinksSync());
    if (!framework.path.startsWith('$appPath/Contents/Frameworks/')) {
      throw ArgumentError('Bundled xl_core resolves outside its bundle: $path');
    }
  }

  late final String appPath;
  late final Directory executableDirectory;
  late final File framework;
}

Future<void> _checkUpgrade(_Bundle old, _Bundle next) async {
  final packageConfig = await Isolate.packageConfig;
  if (packageConfig == null) {
    throw StateError('The Dart workspace package config is required.');
  }
  final mode = old.appPath == next.appPath
      ? 'same-bundle smoke'
      : await _sameFileContents(old.framework, next.framework)
      ? 'separate bundles with identical xl_core binaries'
      : 'separate bundles with different xl_core binaries';
  stdout.writeln('Old framework: ${old.framework.path}');
  stdout.writeln('New framework: ${next.framework.path}');
  stdout.writeln('Mode: $mode');

  final temp = await Directory.systemTemp.createTemp(_tempPrefix);
  try {
    final root = await temp.resolveSymbolicLinks();
    for (final phase in _Phase.values) {
      final bundle = phase == _Phase.upgrade ? next : old;
      final process = await Process.run(
        Platform.resolvedExecutable,
        [
          '--disable-dart-dev',
          '--packages=${packageConfig.toFilePath()}',
          Platform.script.toFilePath(),
          '--worker',
          phase.name,
          bundle.appPath,
        ],
        workingDirectory: root,
        // Inherited dyld search paths could override the bundled framework.
        includeParentEnvironment: false,
        environment: {'TMPDIR': Directory.systemTemp.path},
      );
      stdout.write(process.stdout);
      stderr.write(process.stderr);
      if (process.exitCode != 0) {
        throw StateError('${phase.name} failed (exit ${process.exitCode}).');
      }
    }
  } finally {
    await temp.delete(recursive: true);
  }
  stdout.writeln(
    'PASS M19 upgrade and rollback, M01 library, M03 paging ($mode)',
  );
}

Future<bool> _sameFileContents(File a, File b) async {
  if (await a.length() != await b.length()) return false;
  return _sameBytes(await a.readAsBytes(), await b.readAsBytes());
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Future<void> _runWorker(_Phase phase, _Bundle bundle) async {
  final root = Directory.current.resolveSymbolicLinksSync();
  final temp = Directory(Directory.systemTemp.resolveSymbolicLinksSync());
  if (Directory(root).parent.path != temp.path ||
      !Directory(root).uri.toString().startsWith('${temp.uri}$_tempPrefix')) {
    throw StateError(
      'Workers require an isolated temporary working directory.',
    );
  }
  final music = '$root/music';
  final db = '$root/library.sqlite';
  if (phase != _Phase.seed && !await File(db).exists()) {
    throw StateError('Missing database from the previous phase: $db');
  }
  stdout.writeln(
    '[${phase.name}] Dart PID $pid, loading ${bundle.framework.path}',
  );
  await initializeBundledCore(executableDirectory: bundle.executableDirectory);

  final baseline = _makeBaseline(music);
  final edited = baseline[17];
  final removed = baseline[99];
  final updated = LibraryTrack(
    path: edited.path,
    title: 'track 017 Retagged',
    artist: 'Updated Quartet',
    album: 'Reissue Sessions',
    durationMs: 750,
  );
  final added = LibraryTrack(
    path: '$music/中文/新歌 [邂逅] & #!.wav',
    title: '新曲·邂逅',
    artist: 'New Quartet',
    album: 'First Pressing',
    durationMs: 500,
  );
  final afterEdits = [...baseline]..[17] = updated;
  afterEdits.remove(removed);
  afterEdits.add(added);

  switch (phase) {
    case _Phase.seed:
      for (final track in baseline.reversed) {
        await _writeWav(track);
      }
      await _checkImport(db, music, baseline.length, 'old recursive import');
      await _checkPages(db, '', baseline, report: true);
    case _Phase.upgrade:
      await _checkPages(db, '', baseline, report: true);
      await _checkPages(
        db,
        'TRACK',
        baseline.take(_numberedTracks),
        report: true,
      );
      await _checkArchive(db, baseline);
      await _checkFilters(db, baseline);
      await _checkImport(db, music, 0, 'new rescan of old database');
      await _writeWav(added);
      await _checkImport(db, music, 1, 'new incremental folder import');
      await _checkImport(db, music, 0, 'unchanged folder rescan');
      await _writeWav(updated);
      await _checkImport(db, updated.path, 1, 'update existing file in place');
      await _checkImport(db, updated.path, 0, 'unchanged file rescan');
      await removeTrack(dbPath: db, path: removed.path);
      await _checkEdits(db, afterEdits, updated, added, removed);
    case _Phase.rollback:
      await _checkEdits(db, afterEdits, updated, added, removed);
      await _checkArchive(db, afterEdits);
      stdout.writeln(
        '[rollback] Old core read the database written by the new core.',
      );
  }
}

List<LibraryTrack> _makeBaseline(String music) => [
  for (var i = 0; i < _numberedTracks; i++)
    LibraryTrack(
      path: switch (i) {
        99 || 199 || 299 => '$music/disc A/same-$i.wav',
        100 || 200 || 300 => '$music/disc B/same-${i - 1}.wav',
        73 => '$music/disc A/Live [100%_!] & #.wav',
        _ => '$music/disc B/file-$i.wav',
      },
      title: switch (i) {
        73 => 'track 073 100%_! "Live"',
        74 => 'Track 074 100Xa! Live',
        100 || 200 || 300 => 'track ${_number(i - 1)}',
        _ => 'track ${_number(i)}',
      },
      artist: i == 73 || i == 74 ? 'Alpine Duo' : 'Studio Ensemble',
      album: i < 300 ? _archiveAlbum : 'Archive Extras',
      durationMs: 500,
    ),
  for (final (name, title, artist, album) in const [
    ('春天 [一] & #!.wav', '雨后的晚霞', 'Alpine Night', 'Night Sessions'),
    ('春天 [二].wav', '雨后的晚霞（重制）', 'Canopy Orchestra', 'Night Sessions'),
    ('春天 [三].wav', '雨后的晚风', 'Alpine Duo', 'Day Sessions'),
  ])
    LibraryTrack(
      path: '$music/中文/$name',
      title: title,
      artist: artist,
      album: album,
      durationMs: 500,
    ),
];

String _number(int i) => i.toString().padLeft(3, '0');

Future<void> _checkFilters(String db, List<LibraryTrack> tracks) async {
  final special = tracks[73];
  final decoy = tracks[74];
  final [sunset, remaster, breeze] = tracks.sublist(_numberedTracks);
  await _checkPages(db, '后', [sunset, remaster, breeze]);
  await _checkPages(db, '晚霞', [sunset, remaster]);
  await _checkPages(db, '后的晚', [sunset, remaster, breeze]);
  await _checkPages(db, 'aLPine', [special, decoy, sunset, breeze]);
  await _checkPages(db, 'night sessions', [sunset, remaster]);
  await _checkPages(db, 'Alpine 晚霞 Sessions', [sunset]);
  await _checkPages(db, '100%_!', [special]);
  await _checkPages(db, '_', [special]);
  await _checkPages(db, '"Live"', [special]);
  await _checkPages(db, '春天', []); // Tags replace the filename as the title.
  await _checkPages(db, 'Alpine Canopy', []);
  await _checkPages(db, '*', []);
  stdout.writeln(
    'Search filters passed for title, artist, album and literal punctuation.',
  );
}

Future<void> _checkArchive(String db, List<LibraryTrack> tracks) => _checkPages(
  db,
  _archiveAlbum,
  tracks.where((track) => track.album == _archiveAlbum),
  report: true,
);

Future<void> _checkEdits(
  String db,
  List<LibraryTrack> expected,
  LibraryTrack updated,
  LibraryTrack added,
  LibraryTrack removed,
) async {
  await _checkPages(db, '', expected, report: true);
  await _checkPages(db, 'track 017', [updated]);
  await _checkPages(db, 'Updated Reissue', [updated]);
  await _checkPages(db, '017 Archive', []);
  await _checkPages(db, '邂逅 Quartet Pressing', [added]);
  await _checkPages(
    db,
    removed.title,
    expected.where((t) => t.title == removed.title),
  );
  for (final track in [updated, removed]) {
    final bytes = await File(track.path).readAsBytes();
    _require(
      _sameBytes(bytes, _wav(track)),
      'Source audio changed: ${track.path}',
    );
  }
  stdout.writeln('Edits survived reopening, with source audio intact.');
}

Future<void> _checkImport(
  String db,
  String path,
  int expected,
  String label,
) async {
  final watch = Stopwatch()..start();
  final count = await importTracks(dbPath: db, paths: [path]);
  watch.stop();
  _require(count == expected, '$label returned $count, expected $expected');
  stdout.writeln('$label: $count rows in ${_ms(watch.elapsedMicroseconds)} ms');
}

Future<void> _checkPages(
  String db,
  String query,
  Iterable<LibraryTrack> tracks, {
  bool report = false,
}) async {
  // The fixture titles use only ASCII letters with case, matching SQLite NOCASE.
  final expected = tracks.toList()
    ..sort((a, b) {
      final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return byTitle == 0 ? a.path.compareTo(b.path) : byTitle;
    });
  final label = 'query ${jsonEncode(query)}';
  final sizes = <int>[];
  final elapsed = <int>[];
  final seen = <String>{};
  var offset = 0;
  while (true) {
    final watch = Stopwatch()..start();
    final page = await findTracks(
      dbPath: db,
      query: query,
      limit: _pageSize,
      offset: offset,
    );
    watch.stop();
    sizes.add(page.length);
    elapsed.add(watch.elapsedMicroseconds);
    final size = (expected.length - offset).clamp(0, _pageSize);
    _require(
      page.length == size,
      '$label at offset $offset returned ${page.length} rows, expected $size',
    );
    for (var i = 0; i < page.length; i++) {
      final actual = page[i];
      final want = expected[offset + i];
      _require(
        seen.add(actual.path),
        '$label returned duplicate ${actual.path}',
      );
      _require(
        actual == want,
        '$label row ${offset + i}\n  expected ${_describe(want)}\n  got      ${_describe(actual)}',
      );
    }
    if (page.length < _pageSize) break;
    offset += page.length;
  }
  if (report) {
    final total = elapsed.reduce((a, b) => a + b);
    final slowest = elapsed.reduce((a, b) => a > b ? a : b);
    stdout.writeln(
      '$label: ${seen.length} rows, pages $sizes, '
      '${_ms(total)} ms total, ${_ms(elapsed.first)} ms first page, '
      '${_ms(slowest)} ms slowest page',
    );
  }
}

String _describe(LibraryTrack t) =>
    jsonEncode([t.path, t.title, t.artist, t.album, t.durationMs]);

String _ms(int micros) => (micros / 1000).toStringAsFixed(2);

void _require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> _writeWav(LibraryTrack track) async {
  final file = File(track.path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(_wav(track));
}

Uint8List _wav(LibraryTrack track) {
  // RIFF LIST/INFO tags and silent 8 kHz, 16-bit, mono PCM.
  final format = [1, 0, 1, 0, 64, 31, 0, 0, 128, 62, 0, 0, 2, 0, 16, 0];
  List<int> tag(String id, String value) =>
      _chunk(id, [...utf8.encode(value), 0]);
  final info = [
    ...'INFO'.codeUnits,
    ...tag('INAM', track.title),
    ...tag('IART', track.artist),
    ...tag('IPRD', track.album),
  ];
  return Uint8List.fromList(
    _chunk('RIFF', [
      ...'WAVE'.codeUnits,
      ..._chunk('fmt ', format),
      ..._chunk('LIST', info),
      ..._chunk('data', Uint8List(track.durationMs * 16)),
    ]),
  );
}

List<int> _chunk(String id, List<int> payload) {
  final size = ByteData(4)..setUint32(0, payload.length, Endian.little);
  return [
    ...id.codeUnits,
    ...size.buffer.asUint8List(),
    ...payload,
    if (payload.length.isOdd) 0,
  ];
}
