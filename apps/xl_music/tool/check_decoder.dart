// macOS after CocoaPods setup, or Windows with XL_TEST_BUNDLE_DIR set:
//   dart apps/xl_music/tool/check_decoder.dart
// FFmpeg with libmp3lame and libopus synthesizes silent inputs. This opens
// the exact libmpv distributed by media_kit, without starting a Flutter app.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

// Reuse media_kit's C string allocator and generated libmpv bindings.
import 'package:ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart';
import 'package:path/path.dart' as p;

String? get windowsMpv {
  final bundle = Platform.environment['XL_TEST_BUNDLE_DIR'];
  if (!Platform.isWindows || bundle == null || bundle.isEmpty) return null;
  final dll = p.join(bundle, 'libmpv-2.dll');
  return File(dll).existsSync() ? dll : null;
}

bool get nativeDecoderAvailable => Platform.isMacOS || windowsMpv != null;

Future<String> preparePlayer(Directory temp) async {
  final dll = windowsMpv;
  if (dll != null) return dll;
  await openMpv(temp);
  return p.join(temp.path, 'Mpv');
}

Future<MPV> openMpv(Directory temp) async {
  final dll = windowsMpv;
  if (dll != null) return MPV(DynamicLibrary.open(dll));
  if (!Platform.isMacOS) {
    throw UnsupportedError(
      'Set XL_TEST_BUNDLE_DIR to the unpacked Windows app',
    );
  }
  final workspace = File('Cargo.toml').existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  final config = workspace.uri.resolve('.dart_tool/package_config.json');
  final entries =
      jsonDecode(await File.fromUri(config).readAsString())['packages'] as List;
  final package = entries.singleWhere(
    (item) => item['name'] == 'media_kit_libs_macos_audio',
  );
  final root = config.resolve("${package['rootUri']}/macos/Frameworks/");
  // Standalone Dart lacks the app bundle's @rpath. Preload each dependency
  // from the matching framework set, in dyld dependency order.
  DynamicLibrary open(String name) {
    final binary = root.resolve(
      '$name.xcframework/macos-arm64_x86_64/$name.framework/$name',
    );
    // Apple's loader requires a signature on arm64. Sign disposable copies
    // only; leave the pub cache, Xcode build and app bundle untouched.
    final copy = File.fromUri(binary).copySync('${temp.path}/$name');
    final signed = Process.runSync('/usr/bin/codesign', [
      '-s',
      '-',
      '--force',
      copy.path,
    ]);
    if (signed.exitCode != 0) throw StateError('${signed.stderr}');
    return DynamicLibrary.open(copy.path);
  }

  for (final name in [
    'Mbedcrypto',
    'Mbedx509',
    'Mbedtls',
    'Avutil',
    'Swresample',
    'Swscale',
    'Avcodec',
    'Avformat',
    'Avfilter',
  ]) {
    open(name);
  }
  return MPV(open('Mpv'));
}

void verify(MPV mpv, File sample, FormatCase format) {
  verifyBitDepth(sample, format.bits);
  using((arena) {
    final handle = mpv.mpv_create();
    if (handle == nullptr) throw StateError('mpv_create failed');
    arena.onReleaseAll(() => mpv.mpv_terminate_destroy(handle));

    Pointer<Int8> cstr(String text) =>
        text.toNativeUtf8(allocator: arena).cast();
    void check(int result, String action) {
      if (result < 0) {
        final error = mpv.mpv_error_string(result).cast<Utf8>().toDartString();
        throw StateError('$action failed: $error');
      }
    }

    void command(List<String> args) {
      final argv = arena<Pointer<Int8>>(args.length + 1);
      for (var i = 0; i < args.length; ++i) {
        argv[i] = cstr(args[i]);
      }
      argv[args.length] = nullptr;
      check(mpv.mpv_command(handle, argv), args.join(' '));
    }

    String? read(String key) {
      final value = mpv.mpv_get_property_string(handle, cstr(key));
      if (value == nullptr) return null;
      try {
        return value.cast<Utf8>().toDartString();
      } finally {
        mpv.mpv_free(value.cast());
      }
    }

    double number(String key) => double.tryParse(read(key) ?? '') ?? double.nan;

    int? playbackError;
    void waitFor(String action, bool Function() condition) {
      final timer = Stopwatch()..start();
      final messages = <String>[];
      while (!condition()) {
        while (true) {
          final event = mpv.mpv_wait_event(handle, 0).ref;
          if (event.event_id == mpv_event_id.MPV_EVENT_NONE) break;
          if (event.event_id == mpv_event_id.MPV_EVENT_LOG_MESSAGE) {
            final log = event.data.cast<mpv_event_log_message>().ref;
            messages.add(log.text.cast<Utf8>().toDartString().trim());
          } else if (event.event_id == mpv_event_id.MPV_EVENT_END_FILE) {
            final end = event.data.cast<mpv_event_end_file>().ref;
            if (end.reason == mpv_end_file_reason.MPV_END_FILE_REASON_ERROR) {
              playbackError = end.error;
            }
          }
        }
        if (timer.elapsed > const Duration(seconds: 4)) {
          throw StateError(
            '${sample.path} failed $action; '
            'decoder=${read("audio-codec-name")} ao=${read("current-ao")} '
            'time=${read("time-pos")} duration=${read("duration")} ${messages.join(" ")}',
          );
        }
        sleep(const Duration(milliseconds: 10));
      }
    }

    // Abort on any rejected option. Never probe or fall back to a real device.
    const options = {
      'config': 'no',
      'save-position-on-quit': 'no',
      'audio-file-auto': 'no',
      'sub-auto': 'no',
      'ao': 'null',
      'vo': 'null',
      'vid': 'no',
      'force-window': 'no',
      'mute': 'yes',
      'pause': 'yes',
    };
    options.forEach((key, value) {
      check(mpv.mpv_set_option_string(handle, cstr(key), cstr(value)), key);
    });
    check(mpv.mpv_initialize(handle), 'initialize');
    check(mpv.mpv_request_log_messages(handle, cstr('warn')), 'log messages');
    if (read('ao') != 'null' || read('vo') != 'null' || read('mute') != 'yes') {
      throw StateError('Refusing to play without null outputs and mute');
    }
    command(['loadfile', sample.path]);
    if (Platform.isMacOS && !format.bundledPlayback) {
      waitFor('expected unsupported format', () => playbackError != null);
      checkUnsupported(playbackError!, format.filename);
      return;
    }
    waitFor(
      'decode',
      () =>
          read('current-ao') == 'null' &&
          (read('audio-codec-name')?.startsWith(format.decoder) ?? false) &&
          number('audio-params/samplerate') == format.decodedRate &&
          (number('duration') - sampleSeconds).abs() < format.durationTolerance,
    );

    command(['set', 'pause', 'no']);
    waitFor('progress', () => number('time-pos') >= 0.12);
    command(['set', 'pause', 'yes']);
    final before = number('time-pos');
    sleep(const Duration(milliseconds: 100));
    if (read('pause') != 'yes' || (number('time-pos') - before).abs() > 0.04) {
      throw StateError('Paused clock drifted: ${sample.path}');
    }
    command(['seek', '2', 'absolute+exact']);
    // libmpv reports the audio clock minus queued output (about 200 ms)
    // while paused. Check the jump here and crossing 2 s after resuming.
    waitFor(
      'paused seek',
      () => read('seeking') == 'no' && (number('time-pos') - 2).abs() < 0.3,
    );
    final after = number('time-pos');
    command(['set', 'pause', 'no']);
    waitFor(
      'resume after seek',
      () => number('time-pos') > 2.12 && number('time-pos') > after + 0.12,
    );
    stdout.writeln(
      'PASS ${sample.uri.pathSegments.last} ${read("audio-codec-name")} '
      '(${read("audio-params/samplerate")} Hz) '
      '${before.toStringAsFixed(2)} → ${after.toStringAsFixed(2)} → '
      '${number("time-pos").toStringAsFixed(2)} s',
    );
  });
}

void checkUnsupported(int error, String filename) {
  if (error != mpv_error.MPV_ERROR_UNKNOWN_FORMAT) {
    throw StateError(
      '$filename returned error $error instead of unknown format',
    );
  }
  stdout.writeln('UNSUPPORTED $filename (bundled libmpv)');
}

void verifyBitDepth(File file, int bits) {
  if (bits == 0) return;
  final result = Process.runSync('ffprobe', [
    '-v',
    'error',
    '-select_streams',
    'a:0',
    '-show_entries',
    'stream=bits_per_sample,bits_per_raw_sample',
    '-of',
    'default=noprint_wrappers=1:nokey=1',
    file.path,
  ]);
  final values = result.stdout.toString().split(RegExp(r'\s+'));
  if (result.exitCode != 0 || !values.contains('$bits')) {
    throw StateError(
      '${file.path} expected $bits-bit input: ${result.stdout} ${result.stderr}',
    );
  }
}

const sampleSeconds = 4;
const sampleArtist = 'XL Audio';
const sampleAlbum = 'Synthetic format checks';

class FormatCase {
  const FormatCase(
    this.filename,
    this.encoder,
    this.decoder, {
    this.rate = 48000,
    this.bits = 0,
    this.options = const [],
    this.indexedTags = true,
    this.indexedDuration = true,
    this.bundledPlayback = true,
    this.durationTolerance = 0.15,
  });

  final String filename;
  final String encoder;
  final String decoder;
  final int rate;
  final int bits;
  final List<String> options;
  final bool indexedTags;
  final bool indexedDuration;
  final bool bundledPlayback;
  final double durationTolerance;

  String get stem => filename.substring(0, filename.lastIndexOf('.'));
  String get title => '静音样本 $stem';
  int get decodedRate => encoder == 'dsd' ? rate ~/ 8 : rate;
}

const formats = [
  FormatCase('pcm.wav', 'pcm_s16le', 'pcm_s16le', bits: 16),
  FormatCase('pcm24.wav', 'pcm_s24le', 'pcm_s24le', rate: 192000, bits: 24),
  FormatCase(
    'lossless24.flac',
    'flac',
    'flac',
    rate: 96000,
    bits: 24,
    options: ['-sample_fmt', 's32'],
  ),
  FormatCase(
    'lossless24.m4a',
    'alac',
    'alac',
    rate: 96000,
    bits: 24,
    options: ['-sample_fmt', 's32p'],
  ),
  FormatCase('mpeg-layer3.mp3', 'libmp3lame', 'mp3'),
  FormatCase('mpeg-layer2.mp2', 'mp2', 'mp2', indexedTags: false),
  FormatCase('aac.m4a', 'aac', 'aac'),
  FormatCase(
    'aac.adts',
    'aac',
    'aac',
    options: ['-f', 'adts'],
    indexedTags: false,
    durationTolerance: 0.25,
  ),
  FormatCase('opus.opus', 'libopus', 'opus'),
  FormatCase('vorbis.ogg', 'vorbis', 'vorbis', options: ['-strict', '-2']),
  FormatCase('lossless.wv', 'wavpack', 'wavpack'),
  FormatCase(
    'pcm.aiff',
    'pcm_s16be',
    'pcm_s16be',
    bits: 16,
    options: ['-write_id3v2', '1'],
  ),
  FormatCase('wmav2.wma', 'wmav2', 'wmav2', indexedTags: false),
  FormatCase('lossless.tta', 'tta', 'tta', indexedTags: false),
  FormatCase(
    'pcm.caf',
    'pcm_s16le',
    'pcm_s16le',
    indexedTags: false,
    bundledPlayback: false,
  ),
  FormatCase('pcm.au', 'pcm_s16be', 'pcm_s16be', indexedTags: false),
  FormatCase(
    'lossless.mka',
    'flac',
    'flac',
    indexedTags: false,
    indexedDuration: false,
  ),
  FormatCase(
    'opus.webm',
    'libopus',
    'opus',
    indexedTags: false,
    indexedDuration: false,
  ),
  FormatCase(
    'dolby.ac3',
    'ac3',
    'ac3',
    indexedTags: false,
    indexedDuration: false,
  ),
  FormatCase(
    'dolby.eac3',
    'eac3',
    'eac3',
    indexedTags: false,
    indexedDuration: false,
    bundledPlayback: false,
  ),
  FormatCase(
    'core.dts',
    'dca',
    'dts',
    options: ['-strict', '-2'],
    indexedTags: false,
    indexedDuration: false,
  ),
  FormatCase(
    'dsd64.dsf',
    'dsd',
    'dsd_lsbf_planar',
    rate: 2822400,
    indexedTags: false,
  ),
];

void ffmpeg(List<String> args) {
  final result = Process.runSync('ffmpeg', [
    '-nostdin',
    '-v',
    'error',
    ...args,
  ]);
  if (result.exitCode != 0) {
    throw StateError('FFmpeg ${args.last}: ${result.stderr}');
  }
}

Map<FormatCase, File> generateFormats(
  Directory dir, {
  Iterable<FormatCase> cases = formats,
}) {
  final files = <FormatCase, File>{};
  for (final format in cases) {
    final file = File(p.join(dir.path, format.filename));
    if (format.encoder == 'dsd') {
      writeDsf(file, format.rate);
    } else {
      ffmpeg([
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=${format.rate}',
        '-t',
        '$sampleSeconds',
        '-c:a',
        format.encoder,
        ...format.options,
        if (format.bits == 24) ...['-bits_per_raw_sample', '24'],
        '-metadata',
        'title=${format.title}',
        '-metadata',
        'artist=$sampleArtist',
        '-metadata',
        'album=$sampleAlbum',
        file.path,
      ]);
    }
    files[format] = file;
  }
  return files;
}

// DSF stores one 4 KiB block per channel. 0x69 is a repeating DSD idle
// pattern. FFmpeg can read it but has no DSF encoder.
void writeDsf(File file, int rate) {
  const channels = 2;
  const blockSize = 4096;
  final samples = rate * sampleSeconds;
  final blocks = (samples + 8 * blockSize - 1) ~/ (8 * blockSize);
  final audioSize = blocks * blockSize * channels;
  final header = ByteData(92);
  void id(int offset, String value) => header.buffer.asUint8List().setRange(
    offset,
    offset + 4,
    ascii.encode(value),
  );
  void uint32(int offset, int value) =>
      header.setUint32(offset, value, Endian.little);
  void uint64(int offset, int value) =>
      header.setUint64(offset, value, Endian.little);
  id(0, 'DSD ');
  uint64(4, 28);
  uint64(12, header.lengthInBytes + audioSize);
  id(28, 'fmt ');
  uint64(32, 52);
  uint32(40, 1); // format version
  uint32(48, 2); // stereo channel type
  uint32(52, channels);
  uint32(56, rate);
  uint32(60, 1); // LSB first
  uint64(64, samples);
  uint32(72, blockSize);
  id(80, 'data');
  uint64(84, 12 + audioSize);
  final output = file.openSync(mode: FileMode.write);
  try {
    output.writeFromSync(header.buffer.asUint8List());
    final block = Uint8List(blockSize)..fillRange(0, blockSize, 0x69);
    for (var i = 0; i < blocks * channels; i++) {
      output.writeFromSync(block);
    }
  } finally {
    output.closeSync();
  }
}

Future<void> main() async {
  final temp = Directory.systemTemp.createTempSync('xlmusic-decode-');
  try {
    final mpv = await openMpv(temp);
    final media = Directory('${temp.path}/media')..createSync();
    var failures = 0;
    for (final MapEntry(key: format, value: file) in generateFormats(
      media,
    ).entries) {
      try {
        verify(mpv, file, format);
      } on StateError catch (error) {
        failures++;
        stderr.writeln(error.message);
      }
    }
    if (failures > 0) throw StateError('$failures failed format checks');
  } finally {
    temp.deleteSync(recursive: true);
  }
}
