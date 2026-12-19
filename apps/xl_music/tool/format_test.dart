// macOS, after building xl_core. See docs/formats.md for the isolated command.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'check_decoder.dart' as decoder;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('indexes generated formats by content and rejects damaged or non-audio files', () async {
    final temp = await Directory.systemTemp.createTemp('xl-formats-');
    addTearDown(() => temp.delete(recursive: true));
    final dir = Directory('${temp.path}/media')..createSync();
    final files = decoder.generateFormats(dir);
    await RustLib.init();
    final db = '${temp.path}/tracks.db';

    final renamed = files.entries.first.value.copySync(
      '${dir.path}/renamed.mp3',
    );
    final truncated = files.entries.first.value.copySync(
      '${dir.path}/truncated.wav',
    );
    final wav = truncated.openSync(mode: FileMode.append);
    wav.truncateSync(128);
    wav.closeSync();
    final badDsf = files.entries.last.value.copySync(
      '${dir.path}/truncated.dsf',
    );
    final dsf = badDsf.openSync(mode: FileMode.append);
    dsf.truncateSync(92);
    dsf.closeSync();
    final bogus = File('${dir.path}/text.wma')..writeAsStringSync('not audio');
    final junk = File('${dir.path}/empty.m4a')..createSync();
    final video = File('${dir.path}/video-only.mp4');
    decoder.ffmpeg([
      '-f',
      'lavfi',
      '-i',
      'color=black:s=64x64:r=10:d=1',
      '-an',
      '-c:v',
      'mpeg4',
      video.path,
    ]);
    final matroska = File('${dir.path}/video-only.mka');
    decoder.ffmpeg([
      '-f',
      'lavfi',
      '-i',
      'color=black:s=64x64:r=10:d=1',
      '-an',
      '-c:v',
      'mpeg4',
      '-f',
      'matroska',
      matroska.path,
    ]);
    final realAudio = File('${dir.path}/real.ra');
    decoder.ffmpeg([
      '-f',
      'lavfi',
      '-i',
      'anullsrc=r=8000:cl=mono',
      '-t',
      '4',
      '-c:a',
      'real_144',
      '-f',
      'rm',
      realAudio.path,
    ]);
    for (final invalid in [truncated, badDsf, bogus, junk, video, matroska]) {
      await expectLater(
        importTracks(dbPath: db, paths: [invalid.path]),
        throwsA(
          predicate(
            (Object error) =>
                error.toString().contains('Cannot read audio file'),
          ),
        ),
        reason: invalid.path,
      );
    }

    expect(await importTracks(dbPath: db, paths: [dir.path]), files.length + 2);
    expect(await importTracks(dbPath: db, paths: [dir.path]), 0);
    final tracks = await findTracks(
      dbPath: db,
      query: '',
      limit: 100,
      offset: 0,
    );
    expect(tracks, hasLength(files.length + 2));
    LibraryTrack track(File file) => tracks.singleWhere(
      (item) => item.path == file.resolveSymbolicLinksSync(),
    );
    for (final MapEntry(key: format, value: file) in files.entries) {
      final song = track(file);
      expect(
        song.title,
        format.indexedTags ? format.title : format.stem,
        reason: format.filename,
      );
      expect(
        song.artist,
        format.indexedTags ? decoder.sampleArtist : '',
        reason: format.filename,
      );
      expect(
        song.album,
        format.indexedTags ? decoder.sampleAlbum : '',
        reason: format.filename,
      );
      expect(
        song.durationMs,
        format.indexedDuration
            ? closeTo(
                decoder.sampleSeconds * 1000,
                format.durationTolerance * 1000,
              )
            : 0,
        reason: format.filename,
      );
    }
    expect(track(renamed).title, track(files.entries.first.value).title);
    expect(track(realAudio).title, 'real');
  }, skip: !Platform.isMacOS);
}
