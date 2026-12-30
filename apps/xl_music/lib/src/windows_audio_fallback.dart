part of 'audio_fallback.dart';

typedef WindowsAudioFallback = PortableAudioFallback;

/// The audio-only Windows and Android builds have the E-AC-3 decoder and AC-3 parser,
/// but no E-AC-3 or CAF demuxer. Never change the player's global options.
final class PortableAudioFallback extends DesktopAudioFallback {
  PortableAudioFallback()
    : super(Platform.isAndroid ? 'xl-android-audio-' : 'xl-win-audio-');

  @override
  bool _supports(bool caf, String lower) => caf;

  @override
  Future<void> _prepareWave(String source, String target, bool caf) =>
      Isolate.run(() => _rewrapCaf(source, target));

  Future<String> eac3Options(String path) async {
    if (_closed) throw const _FallbackError('音频兼容解码已关闭');
    if (!p.isAbsolute(path) ||
        !path.toLowerCase().endsWith('.eac3') ||
        path.contains('\u0000')) {
      throw _damaged;
    }
    await Isolate.run(() => _validateEac3(path));
    return 'demuxer=lavf,demuxer-lavf-format=ac3';
  }
}

void _validateEac3(String source) {
  final file = _openLocalAudio(source);
  try {
    _validateInput(file, false, file.lengthSync(), Stopwatch()..start());
  } finally {
    file.closeSync();
  }
}

// CAF linear PCM is interleaved. Preserve the original sample rate, valid
// bits and channels. WAVE uses little endian and unsigned 8-bit samples.
// https://developer.apple.com/library/archive/documentation/MusicAudio/Reference/CAFSpec/CAF_spec/CAF_spec.html
void _rewrapCaf(String source, String target) {
  final timer = Stopwatch()..start();
  final input = _openLocalAudio(source);
  try {
    var start = 0;
    ByteData? channelLayout;
    final count = _validateInput(
      input,
      true,
      input.lengthSync(),
      timer,
      onChunk: (type, offset, bytes) {
        if (type == 0x64617461) start = offset + 4; // Skip edit count.
        if (type == 0x6368616e) {
          // chan
          if (channelLayout != null ||
              bytes < 12 ||
              bytes > 12 + 20 * _maxChannels) {
            throw _damaged;
          }
          input.setPositionSync(offset);
          final data = input.readSync(bytes);
          if (data.length != bytes) throw _damaged;
          channelLayout = ByteData.sublistView(data);
        }
      },
    )!;
    input.setPositionSync(8);
    final desc = ByteData.sublistView(input.readSync(44));
    if (desc.lengthInBytes != 44 ||
        desc.getUint32(0) != 0x64657363 ||
        desc.getInt64(4) != 32 ||
        desc.getUint32(20) != _pcm ||
        desc.getUint32(32) != 1) {
      throw _damaged;
    }
    final flags = desc.getUint32(24);
    final frameBytes = desc.getUint32(28);
    final wave = _WaveFormat.checked(
      desc.getFloat64(12),
      desc.getUint32(36),
      desc.getUint32(40),
      flags & _floatFlag != 0,
    );
    final storage = frameBytes ~/ wave.channels;
    if (flags & ~3 != 0 ||
        frameBytes % wave.channels != 0 ||
        storage < wave.sampleBytes ||
        (wave.floating ? storage != wave.sampleBytes : storage > 4) ||
        count % frameBytes != 0) {
      throw _damaged;
    }
    final layout = _cafLayout(channelLayout, wave.channels);
    final frames = count ~/ frameBytes;
    final size = frames * wave.frameBytes;
    final header = wave.header(size, layout.mask);
    if (size + header.length + (size & 1) > _maxFileBytes) throw _tooLarge;
    input.setPositionSync(start);
    final output = _openWave(target);
    try {
      output.writeFromSync(header);
      final little = flags & 2 != 0;
      final width = wave.sampleBytes;
      final direct =
          little && width == storage && width > 1 && layout.order == null;
      final sourceBytes = Uint8List(_framesPerRead * frameBytes);
      // Compute the permutation once for every byte in a frame. CAF and
      // extensible WAVE both align valid bits at the most significant end.
      final order = List.generate(wave.frameBytes, (i) {
        final channel = i ~/ width;
        final base = (layout.order?[channel] ?? channel) * storage;
        final byte = i % width;
        return base + (little ? storage - width + byte : width - 1 - byte);
      });
      final packed = direct
          ? sourceBytes
          : Uint8List(_framesPerRead * wave.frameBytes);
      for (var left = frames; left > 0; left -= _framesPerRead) {
        _checkTime(timer);
        final block = left < _framesPerRead ? left : _framesPerRead;
        final bytes = block * frameBytes;
        if (input.readIntoSync(sourceBytes, 0, bytes) != bytes) throw _damaged;
        if (!direct) {
          var dest = 0;
          final sign = width == 1 ? 128 : 0;
          for (var offset = 0; offset < bytes; offset += frameBytes) {
            for (final index in order) {
              packed[dest++] = sourceBytes[offset + index] ^ sign;
            }
          }
        }
        output.writeFromSync(packed, 0, block * wave.frameBytes);
      }
      if (size.isOdd) output.writeByteSync(0);
    } finally {
      output.closeSync();
    }
  } finally {
    input.closeSync();
  }
}

_WaveLayout _cafLayout(ByteData? data, int channels) {
  const unspecified = (mask: 0, order: null);
  if (data == null) return unspecified;
  final tag = data.getUint32(0);
  if (tag == 0) {
    if (data.getUint32(8) != channels ||
        data.lengthInBytes != 12 + 20 * channels) {
      throw _damaged;
    }
    return _layoutForLabels(
      List.generate(channels, (i) => data.getUint32(12 + 20 * i)),
    );
  }
  if (tag == 1 << 16) {
    final mask = data.getUint32(4);
    final labels = [
      for (var i = 0; i < 32; i++)
        if (mask & (1 << i) != 0) i + 1,
    ];
    if (labels.length != channels) throw _damaged;
    return _layoutForLabels(labels);
  }
  // Core Audio channel layout tags, in source (file) order.
  const layouts = {
    100: [3],
    101: [1, 2],
    108: [1, 2, 5, 6],
    113: [1, 2, 3],
    114: [3, 1, 2],
    115: [1, 2, 3, 9],
    116: [3, 1, 2, 9],
    117: [1, 2, 3, 5, 6],
    118: [1, 2, 5, 6, 3],
    119: [1, 3, 2, 5, 6],
    120: [3, 1, 2, 5, 6],
    121: [1, 2, 3, 4, 5, 6],
    122: [1, 2, 5, 6, 3, 4],
    123: [1, 3, 2, 5, 6, 4],
    124: [3, 1, 2, 5, 6, 4],
    125: [1, 2, 3, 4, 5, 6, 9],
    126: [1, 2, 3, 4, 5, 6, 7, 8],
    127: [3, 7, 8, 1, 2, 5, 6, 4],
    128: [1, 2, 3, 4, 5, 6, 33, 34],
    218: [1, 2, 5, 6, 3, 9, 4],
    219: [1, 2, 33, 34, 5, 6, 3, 4],
  };
  final labels = layouts[tag >> 16];
  if (labels == null) return unspecified;
  if (labels.length != channels || tag & 0xffff != channels) throw _damaged;
  return _layoutForLabels(labels.toList());
}
