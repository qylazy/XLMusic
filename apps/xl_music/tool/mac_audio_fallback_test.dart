// Run with dart tool/mac_audio_fallback_test.dart [review-sample-directory].
import 'dart:io';
import 'dart:typed_data';

import 'package:xl_music/src/audio_fallback.dart';

Future<void> main(List<String> arguments) async {
  final portable = arguments.contains('--windows') || Platform.isWindows;
  final fallback = portable ? WindowsAudioFallback() : MacAudioFallback();
  final remote = 'https://example.invalid/music.eac3';
  _expect(await fallback.prepare(remote) == remote, 'URL passes through');
  _expect(
    await fallback.prepare('track.wav') == 'track.wav',
    'WAV passes through',
  );
  if (!portable && !Platform.isMacOS) {
    _expect(await fallback.prepare('track.caf') == 'track.caf', 'macOS only');
    await fallback.dispose();
    stdout.writeln('PASS passthrough (macOS decode skipped)');
    return;
  }

  final directory = Directory.systemTemp.createTempSync('xl-audio-test-');
  final before = _temporaryOutputs();
  try {
    final pcm = File(
      '${directory.path}/中文 # % ${Platform.isWindows ? '' : '?'} &.CAF',
    );
    const frames = 12001; // Exercise multiple decoder reads.
    final encoded = Uint8List(frames * 6);
    final expected = Uint8List(encoded.length);
    for (var i = 0; i < frames * 2; i++) {
      final sample = (i * 131071 - 0x800000) & 0xffffff;
      for (var byte = 0; byte < 3; byte++) {
        final value = (sample >> (8 * byte)) & 0xff;
        encoded[i * 3 + 2 - byte] = value;
        expected[i * 3 + byte] = value;
      }
    }
    _writeCaf(pcm, encoded, rate: 96000, channels: 2, bits: 24);

    final outputs = await Future.wait([
      fallback.prepare(pcm.path),
      fallback.prepare(pcm.path),
    ]);
    _expect(outputs[0] != outputs[1], 'parallel calls own separate WAVs');
    final first = File(outputs[0]);
    final second = File(outputs[1]);
    final wav = _Wave.open(first);
    _expect(wav.rate == 96000 && wav.channels == 2, '96 kHz stereo');
    _expect(
      wav.bits == 24 && wav.validBits == 24 && wav.format == 1,
      '24-bit PCM',
    );
    _expect(
      wav.frames == frames && wav.seconds == frames / 96000,
      'exact duration',
    );
    _expect(_equal(wav.samples, expected), 'all sample bits are preserved');
    if (!Platform.isWindows) {
      _expect(
        (first.parent.statSync().mode & 0x1ff) == 0x1c0,
        'directory mode 0700',
      );
      _expect((first.statSync().mode & 0x1ff) == 0x180, 'file mode 0600');
    }
    _expect(
      first.uri.scheme == 'file' && first.uri.pathSegments.last == 'audio.wav',
      'local WAV path',
    );
    _expect(!first.path.contains('中文'), 'output has no source name');
    await _reject(fallback.prepare(pcm.path), '上限');
    await fallback.release(pcm.path);
    await MacAudioFallback().release(second.path);
    _expect(
      pcm.existsSync() && second.existsSync(),
      'other paths are not owned',
    );
    await Future.wait([
      fallback.release(first.path),
      fallback.release(first.path),
    ]);
    _expect(
      !first.parent.existsSync() && second.existsSync(),
      'release removes only its WAV',
    );

    final surround = File('${directory.path}/surround.caf');
    const surroundFrames = 4410;
    final surroundBytes = ByteData(surroundFrames * 12);
    for (var frame = 0; frame < surroundFrames; frame++) {
      for (var channel = 0; channel < 6; channel++) {
        surroundBytes.setInt16(
          frame * 12 + channel * 2,
          frame - channel * 1000,
        );
      }
    }
    _writeCaf(
      surround,
      surroundBytes.buffer.asUint8List(),
      rate: 44100,
      bits: 16,
      channels: 6,
      layout: (124 << 16) | 6, // MPEG 5.1 D: C L R Ls Rs LFE.
    );
    final surroundOutput = await fallback.prepare(surround.path);
    final surroundWave = _Wave.open(File(surroundOutput));
    _expect(
      surroundWave.channels == 6 && surroundWave.mask == 0x3f,
      '5.1 speaker mask',
    );
    _expect(surroundWave.seconds == 0.1, '5.1 duration');
    const waveOrder = [1, 2, 0, 5, 3, 4]; // L R C LFE Ls Rs.
    final surroundSamples = ByteData.sublistView(surroundWave.samples);
    for (var frame = 0; frame < surroundFrames; frame++) {
      for (var channel = 0; channel < 6; channel++) {
        final value = surroundSamples.getInt16(
          frame * 12 + channel * 2,
          Endian.little,
        );
        _expect(
          value == frame - waveOrder[channel] * 1000,
          '5.1 speaker order',
        );
      }
    }
    await fallback.release(surroundOutput);

    final pcm20 = File('${directory.path}/20-bit.caf');
    final pcm20Bytes = Uint8List.fromList([0x80, 0, 0, 0x12, 0x34, 0x50]);
    _writeCaf(pcm20, pcm20Bytes, rate: 44100, channels: 1, bits: 20);
    final pcm20Output = await fallback.prepare(pcm20.path);
    final pcm20Wave = _Wave.open(File(pcm20Output));
    _expect(pcm20Wave.bits == 24 && pcm20Wave.validBits == 20, '20 valid bits');
    _expect(
      _equal(pcm20Wave.samples, [0, 0, 0x80, 0x50, 0x34, 0x12]),
      '20-bit PCM remains left-aligned',
    );
    await fallback.release(pcm20Output);

    final float = File('${directory.path}/float.caf');
    final floatBytes = ByteData(8 * 800);
    for (var i = 0; i < 800; i++) {
      floatBytes.setFloat64(i * 8, (i - 400) / 317.0, Endian.little);
    }
    _writeCaf(
      float,
      floatBytes.buffer.asUint8List(),
      rate: 8000,
      channels: 1,
      bits: 64,
      flags: 3, // CAF floating-point, little endian.
    );
    final floatOutput = await fallback.prepare(float.path);
    final floatWave = _Wave.open(File(floatOutput));
    _expect(floatWave.format == 3 && floatWave.bits == 64, '64-bit float PCM');
    _expect(floatWave.seconds == 0.1, 'float duration');
    _expect(
      _equal(floatWave.samples, floatBytes.buffer.asUint8List()),
      'exact float samples',
    );
    await fallback.release(floatOutput);

    final odd = File('${directory.path}/odd.caf');
    _writeCaf(
      odd,
      Uint8List.fromList([0x80, 0, 0x7f]),
      rate: 8000,
      channels: 1,
      bits: 8,
    );
    final oddOutput = await fallback.prepare(odd.path);
    final oddWave = _Wave.open(File(oddOutput));
    _expect(
      _equal(oddWave.samples, [0, 128, 255]),
      'signed CAF to unsigned 8-bit WAV',
    );
    await fallback.release(oddOutput);

    final withLease = _temporaryOutputs();
    final invalid = File('${directory.path}/invalid.caf')
      ..writeAsStringSync('not audio');
    final invalidEac3 = File('${directory.path}/invalid.eac3')
      ..writeAsStringSync('not audio');
    final truncated = pcm.copySync('${directory.path}/truncated.caf');
    final shortened = truncated.openSync(mode: FileMode.append);
    shortened.truncateSync(truncated.lengthSync() - 1);
    shortened.closeSync();
    final oversized = File('${directory.path}/oversized.caf')
        .openSync(mode: FileMode.write);
    oversized.truncateSync(512 * 1024 * 1024 + 1);
    oversized.closeSync();
    // The chunk boundaries are valid, but AudioToolbox must reject the codec.
    final unsupported = pcm.copySync('${directory.path}/unsupported.caf');
    final patch = unsupported.openSync(mode: FileMode.append);
    patch.setPositionSync(28);
    patch.writeFromSync('xxxx'.codeUnits);
    patch.closeSync();

    await _reject(fallback.prepare(invalid.path), '损坏');
    await _reject(
      fallback is WindowsAudioFallback
          ? fallback.eac3Options(invalidEac3.path)
          : fallback.prepare(invalidEac3.path),
      '损坏',
    );
    await _reject(fallback.prepare(truncated.path), '不完整');
    await _reject(
      fallback.prepare('${directory.path}/oversized.caf'),
      '512 MiB',
    );
    await _reject(fallback.prepare(unsupported.path), '音频');
    await _reject(fallback.prepare('${directory.path}/absent.caf'), '文件不存在');
    await _reject(fallback.prepare('nul\u0000.caf'), '路径无效');
    _expect(
      _sameSet(_temporaryOutputs(), withLease),
      'failed conversions leave no temp directories',
    );
    _expect(second.existsSync(), 'failed operations keep valid leases');

    await fallback.release(second.path);
    if (arguments.isNotEmpty && fallback is MacAudioFallback) {
      await _checkReviewSamples(
        fallback,
        Directory(arguments.single),
        directory,
      );
    } else {
      stdout.writeln('SKIP review samples (supply their directory to run)');
    }
    final other = File(await fallback.prepare(pcm.path));
    final inFlight = fallback.prepare(surround.path);
    final rejected = _reject(inFlight, '已关闭');
    // Allow the queued operation to start creating its directory.
    await Future<void>.value();
    await Future.wait([fallback.dispose(), fallback.dispose(), rejected]);
    _expect(!other.parent.existsSync(), 'dispose clears existing output');
    await _reject(fallback.prepare(pcm.path), '已关闭');
    _expect(
      _sameSet(_temporaryOutputs(), before),
      'dispose clears pending output',
    );
    stdout.writeln(
      'PASS CAF PCM, surround, float, file bounds, privacy and lifecycle',
    );
  } finally {
    await fallback.dispose();
    directory.deleteSync(recursive: true);
  }
}

Future<void> _checkReviewSamples(
  MacAudioFallback fallback,
  Directory review,
  Directory temp,
) async {
  final cafPath = await fallback.prepare('${review.path}/compat.caf');
  try {
    final wav = _Wave.open(File(cafPath));
    _expect(
      wav.rate == 48000 && wav.channels == 2 && wav.bits == 16,
      'review CAF format',
    );
    _expect(wav.frames == 48000 && wav.seconds == 1, 'review CAF duration');
  } finally {
    await fallback.release(cafPath);
  }

  final source = File('${review.path}/compat.eac3');
  final output = await fallback.prepare(source.path);
  try {
    final wav = _Wave.open(File(output));
    _expect(wav.rate == 48000 && wav.channels == 2, 'review E-AC-3 format');
    _expect(
      wav.format == 3 && wav.bits == 32,
      'review E-AC-3 decodes to float PCM',
    );
    _expect(
      (wav.frames - 49152).abs() <= 288, // Allow 6 ms of decoder priming.
      'review E-AC-3 duration: ${wav.frames} frames / ${wav.seconds} s',
    );
    final samples = ByteData.sublistView(wav.samples);
    var peak = 0.0;
    for (var i = 0; i < wav.samples.length; i += 4) {
      final sample = samples.getFloat32(i, Endian.little);
      _expect(sample.isFinite, 'review E-AC-3 PCM is finite');
      if (sample.abs() > peak) peak = sample.abs();
    }
    _expect(
      peak > 0 && peak <= 1,
      'review E-AC-3 contains an unclipped signal',
    );
    final invalid = source.copySync('${temp.path}/truncated.eac3');
    final file = invalid.openSync(mode: FileMode.append);
    file.truncateSync(invalid.lengthSync() - 1);
    file.closeSync();
    await _reject(fallback.prepare(invalid.path), '不完整');
    stdout.writeln(
      'PASS review CAF (1.000 s) and E-AC-3 (${wav.seconds} s, peak $peak)',
    );
  } finally {
    await fallback.release(output);
  }
}

void _writeCaf(
  File file,
  Uint8List samples, {
  required int rate,
  required int channels,
  required int bits,
  int layout = 0,
  int flags = 0,
}) {
  final header = ByteData(layout == 0 ? 68 : 92);
  final frameBytes = channels * ((bits + 7) ~/ 8);
  header
    ..setUint32(0, 0x63616666) // caff
    ..setUint16(4, 1)
    ..setUint32(8, 0x64657363) // desc
    ..setInt64(12, 32)
    ..setFloat64(20, rate.toDouble())
    ..setUint32(28, 0x6c70636d) // lpcm
    ..setUint32(32, flags)
    ..setUint32(36, frameBytes)
    ..setUint32(40, 1)
    ..setUint32(44, channels)
    ..setUint32(48, bits);
  if (layout != 0) {
    header
      ..setUint32(52, 0x6368616e) // chan
      ..setInt64(56, 12)
      ..setUint32(64, layout);
  }
  final data = header.lengthInBytes - 16;
  header
    ..setUint32(data, 0x64617461) // data
    ..setInt64(data + 4, samples.length + 4);
  final output = file.openSync(mode: FileMode.writeOnly);
  try {
    output.writeFromSync(header.buffer.asUint8List());
    output.writeFromSync(samples);
  } finally {
    output.closeSync();
  }
}

class _Wave {
  _Wave.open(File file) {
    final bytes = file.readAsBytesSync();
    final fields = ByteData.sublistView(bytes);
    const le = Endian.little;
    _expect(
      fields.getUint32(0) == 0x52494646 && fields.getUint32(8) == 0x57415645,
      'RIFF/WAVE magic',
    );
    _expect(fields.getUint32(4, le) == bytes.length - 8, 'RIFF size');
    final endOfFormat = 20 + fields.getUint32(16, le);
    final rawFormat = fields.getUint16(20, le);
    channels = fields.getUint16(22, le);
    rate = fields.getUint32(24, le);
    final frameBytes = fields.getUint16(32, le);
    bits = fields.getUint16(34, le);
    if (rawFormat == 0xfffe) {
      validBits = fields.getUint16(38, le);
      mask = fields.getUint32(40, le);
      format = fields.getUint32(44, le);
    } else {
      validBits = bits;
      format = rawFormat;
    }
    var chunk = endOfFormat;
    if (format == 3) {
      _expect(fields.getUint32(chunk) == 0x66616374, 'float fact chunk');
      _expect(fields.getUint32(chunk + 4, le) == 4, 'fact chunk size');
      chunk += 12;
    }
    _expect(fields.getUint32(chunk) == 0x64617461, 'data chunk');
    final dataLength = fields.getUint32(chunk + 4, le);
    _expect(dataLength % frameBytes == 0, 'whole sample frames');
    _expect(
      bytes.length == chunk + 8 + dataLength + (dataLength & 1),
      'data size with RIFF padding',
    );
    frames = dataLength ~/ frameBytes;
    samples = Uint8List.sublistView(bytes, chunk + 8, chunk + 8 + dataLength);
    if (format == 3) {
      _expect(
        fields.getUint32(endOfFormat + 8, le) == frames,
        'fact frame count',
      );
    }
  }

  late final int rate;
  late final int channels;
  late final int bits;
  late final int validBits;
  late final int frames;
  late final int format;
  late final Uint8List samples;
  int mask = 0;
  double get seconds => frames / rate;
}

Set<String> _temporaryOutputs() => Directory.systemTemp
    .listSync(followLinks: false)
    .where(
      (item) => item.uri.pathSegments.any(
        (part) =>
            part.startsWith('xl-mac-audio-') ||
            part.startsWith('xl-win-audio-'),
      ),
    )
    .map((item) => item.path)
    .toSet();

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

bool _equal(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Future<void> _reject(Future<String> job, String message) async {
  try {
    await job;
  } catch (error) {
    _expect(
      error.toString().contains(message),
      'expected $message, got $error',
    );
    return;
  }
  throw StateError('expected failure containing $message');
}

void _expect(bool condition, String message) {
  if (!condition) throw StateError(message);
}
