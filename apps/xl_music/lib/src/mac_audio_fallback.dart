part of 'audio_fallback.dart';

final class MacAudioFallback extends DesktopAudioFallback {
  MacAudioFallback() : super('xl-mac-audio-');

  @override
  bool _supports(bool caf, String lower) =>
      Platform.isMacOS && (caf || lower.endsWith('.eac3'));

  @override
  Future<void> _prepareWave(String source, String target, bool caf) =>
      Isolate.run(() => _decodeWave(source, target, caf));
}

const _alac = 0x616c6163; // alac
const _eac3 = 0x65632d33; // ec-3
const _fileFormat = 0x66666d74; // ffmt
const _fileLayout = 0x66636c6f; // fclo
const _clientFormat = 0x63666d74; // cfmt
const _fileFrames = 0x2366726d; // #frm
const _signedFlag = 4;
const _packedFlag = 8;

void _decodeWave(String source, String target, bool caf) {
  final timer = Stopwatch()..start();
  final input = _openLocalAudio(source);
  final int? cafDataBytes;
  try {
    cafDataBytes = _validateInput(input, caf, input.lengthSync(), timer);
  } finally {
    input.closeSync();
  }

  final api = _AudioToolbox();
  final memory = _NativeMemory();
  try {
    final audio = api.open(source, memory);
    try {
      final size = memory.allocate<Uint32>(sizeOf<Uint32>());
      final format = memory.allocate<_StreamDescription>(
        sizeOf<_StreamDescription>(),
      );
      api.property(audio, _fileFormat, size, format);
      final sourceFormat = format.ref;
      if (!caf && sourceFormat.format != _eac3) throw _damaged;
      final wave = _macFormat(sourceFormat);
      final isPcm = sourceFormat.format == _pcm;
      final packetBytes = sourceFormat.packetBytes;
      if (isPcm &&
          (cafDataBytes == null ||
              packetBytes == 0 ||
              cafDataBytes % packetBytes != 0)) {
        throw _damaged;
      }
      final length = memory.allocate<Int64>(sizeOf<Int64>());
      final framesKnown =
          api.get(
            audio,
            _fileFrames,
            size..value = sizeOf<Int64>(),
            length.cast(),
          ) ==
          0;
      final expectedFrames = framesKnown ? length.value : -1;
      final layout = _readLayout(api, audio, memory, size, wave.channels);
      wave.configureClient(format.ref);
      _check(
        api.set(
          audio,
          _clientFormat,
          sizeOf<_StreamDescription>(),
          format.cast(),
        ),
        '无法配置系统音频解码',
      );

      final output = _openWave(target);
      try {
        _writeWave(
          api,
          audio,
          memory,
          wave,
          layout,
          output,
          timer,
          expectedFrames: expectedFrames,
          exactLength: isPcm,
        );
      } finally {
        output.closeSync();
      }
    } finally {
      api.dispose(audio);
    }
  } finally {
    memory.close();
  }
}

void _writeWave(
  _AudioToolbox api,
  Pointer<Void> audio,
  _NativeMemory memory,
  _WaveFormat wave,
  _WaveLayout layout,
  RandomAccessFile output,
  Stopwatch timer, {
  required int expectedFrames,
  required bool exactLength,
}) {
  final headerLength = wave.header(0, layout.mask).length;
  if (expectedFrames > (_maxFileBytes - headerLength) ~/ wave.frameBytes) {
    throw _tooLarge;
  }
  final capacity = _framesPerRead * wave.frameBytes;
  final samples = memory.allocate<Uint8>(capacity);
  final frameCount = memory.allocate<Uint32>(sizeOf<Uint32>());
  final buffer = memory.allocate<_BufferList>(sizeOf<_BufferList>());
  buffer.ref.count = 1;
  buffer.ref.buffer
    ..channels = wave.channels
    ..data = samples.cast();
  final bytes = samples.asTypedList(capacity);
  final order = layout.order;
  final frame = Uint8List(wave.frameBytes);
  output.setPositionSync(headerLength);
  var total = 0;
  while (true) {
    _checkTime(timer);
    frameCount.value = _framesPerRead;
    buffer.ref.buffer.byteCount = capacity;
    _check(api.read(audio, frameCount, buffer), '无法读取音频，文件可能已损坏');
    final frames = frameCount.value;
    if (frames == 0) break;
    final count = frames * wave.frameBytes;
    if (frames > _framesPerRead || buffer.ref.buffer.byteCount != count) {
      throw _damaged;
    }
    if (headerLength + total + count + ((total + count) & 1) > _maxFileBytes) {
      throw _tooLarge;
    }
    if (order != null) {
      for (var offset = 0; offset < count; offset += wave.frameBytes) {
        frame.setRange(0, wave.frameBytes, bytes, offset);
        for (var channel = 0; channel < order.length; channel++) {
          final start = offset + channel * wave.sampleBytes;
          bytes.setRange(
            start,
            start + wave.sampleBytes,
            frame,
            order[channel] * wave.sampleBytes,
          );
        }
      }
    }
    output.writeFromSync(bytes, 0, count);
    total += count;
  }
  if (total == 0 ||
      (exactLength &&
          expectedFrames >= 0 &&
          total ~/ wave.frameBytes != expectedFrames)) {
    throw _damaged;
  }
  if (total.isOdd) output.writeByteSync(0);
  output.setPositionSync(0);
  output.writeFromSync(wave.header(total, layout.mask));
}

_WaveLayout _readLayout(
  _AudioToolbox api,
  Pointer<Void> audio,
  _NativeMemory memory,
  Pointer<Uint32> size,
  int channels,
) {
  const unspecified = (mask: 0, order: null);
  // AudioChannelLayout has three UInt32s and up to one 20-byte description
  // per channel. Bound the buffer even if the file advertises a larger layout.
  final capacity = 12 + 20 * channels;
  final layout = memory.allocate<Uint32>(capacity);
  size.value = capacity;
  if (api.get(audio, _fileLayout, size, layout.cast()) != 0 ||
      size.value < 12) {
    return unspecified;
  }
  final tag = layout[0];
  var descriptions = layout;
  if (tag != 0) {
    const useBitmap = 1 << 16;
    descriptions = memory.allocate<Uint32>(capacity);
    size.value = capacity;
    final status = api.layout(
      tag == useBitmap ? 0x636d7062 : 0x636d706c, // cmpb / cmpl
      sizeOf<Uint32>(),
      (tag == useBitmap ? layout + 1 : layout).cast(),
      size,
      descriptions.cast(),
    );
    if (status != 0) return unspecified;
  }
  if (size.value != capacity || descriptions[2] != channels) return unspecified;

  final labels = List.generate(channels, (i) => descriptions[3 + i * 5]);
  return _layoutForLabels(labels);
}

_WaveFormat _macFormat(_StreamDescription source) {
  final pcm = source.format == _pcm;
  final alac = source.format == _alac;
  final floating = pcm ? (source.flags & _floatFlag) != 0 : !alac;
  final bits = pcm
      ? source.bits
      : alac
      ? switch (source.flags) {
          1 => 16,
          2 => 20,
          3 => 24,
          4 => 32,
          _ => 0,
        }
      : 32;

  return _WaveFormat.checked(source.rate, source.channels, bits, floating);
}

extension on _WaveFormat {
  void configureClient(_StreamDescription format) {
    format
      ..rate = rate.toDouble()
      ..format = _pcm
      ..flags =
          _packedFlag |
          (floating ? _floatFlag : (sampleBytes == 1 ? 0 : _signedFlag))
      ..packetBytes = frameBytes
      ..packetFrames = 1
      ..frameBytes = frameBytes
      ..channels = channels
      ..bits = sampleBytes * 8
      ..reserved = 0;
  }
}

void _check(int status, String action) {
  if (status != 0) throw _FallbackError('$action（系统错误 $status）');
}

final class _StreamDescription extends Struct {
  @Double()
  external double rate;
  @Uint32()
  external int format;
  @Uint32()
  external int flags;
  @Uint32()
  external int packetBytes;
  @Uint32()
  external int packetFrames;
  @Uint32()
  external int frameBytes;
  @Uint32()
  external int channels;
  @Uint32()
  external int bits;
  @Uint32()
  external int reserved;
}

// AudioBufferList with one AudioBuffer for interleaved PCM. FFI aligns the
// pointer and the nested buffer naturally on both arm64 and x86_64 macOS.
final class _BufferList extends Struct {
  @Uint32()
  external int count;
  external _AudioBuffer buffer;
}

final class _AudioBuffer extends Struct {
  @Uint32()
  external int channels;
  @Uint32()
  external int byteCount;
  external Pointer<Void> data;
}

final _libc = DynamicLibrary.process();
final _calloc = _libc
    .lookupFunction<
      Pointer<Void> Function(Size, Size),
      Pointer<Void> Function(int, int)
    >('calloc');
final _free = _libc
    .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
      'free',
    );
final _chmod = _libc
    .lookupFunction<
      Int32 Function(Pointer<Uint8>, Uint16),
      int Function(Pointer<Uint8>, int)
    >('chmod');

class _NativeMemory {
  final _pointers = <Pointer<Void>>[];

  Pointer<T> allocate<T extends NativeType>(int bytes) {
    final pointer = _calloc(1, bytes);
    if (pointer == nullptr) throw const _FallbackError('无法分配音频解码缓冲区');
    _pointers.add(pointer);
    return pointer.cast<T>();
  }

  Pointer<Uint8> pathBytes(String path) {
    final bytes = utf8.encode(path);
    return allocate<Uint8>(bytes.length + 1)
      ..asTypedList(bytes.length).setAll(0, bytes);
  }

  void close() {
    for (final pointer in _pointers) {
      _free(pointer);
    }
  }
}

class _AudioToolbox {
  static final _audio = DynamicLibrary.open(
    '/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox',
  );
  static final _cf = DynamicLibrary.open(
    '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
  );

  static final _url = _cf
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, IntPtr, Uint8),
        Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, int, int)
      >('CFURLCreateFromFileSystemRepresentation');
  static final _release = _cf
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CFRelease');
  static final _open = _audio
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Pointer<Void>>),
        int Function(Pointer<Void>, Pointer<Pointer<Void>>)
      >('ExtAudioFileOpenURL');
  final dispose = _audio
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('ExtAudioFileDispose');
  final get = _audio
      .lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Void>),
        int Function(Pointer<Void>, int, Pointer<Uint32>, Pointer<Void>)
      >('ExtAudioFileGetProperty');
  final set = _audio
      .lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, Uint32, Pointer<Void>),
        int Function(Pointer<Void>, int, int, Pointer<Void>)
      >('ExtAudioFileSetProperty');
  final read = _audio
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint32>, Pointer<_BufferList>),
        int Function(Pointer<Void>, Pointer<Uint32>, Pointer<_BufferList>)
      >('ExtAudioFileRead');
  final layout = _audio
      .lookupFunction<
        Int32 Function(
          Uint32,
          Uint32,
          Pointer<Void>,
          Pointer<Uint32>,
          Pointer<Void>,
        ),
        int Function(int, int, Pointer<Void>, Pointer<Uint32>, Pointer<Void>)
      >('AudioFormatGetProperty');

  Pointer<Void> open(String path, _NativeMemory memory) {
    final bytes = utf8.encode(path);
    final pathData = memory.allocate<Uint8>(bytes.length)
      ..asTypedList(bytes.length).setAll(0, bytes);
    final audio = memory.allocate<Pointer<Void>>(sizeOf<Pointer<Void>>());
    final url = _url(nullptr, pathData, bytes.length, 0);
    if (url == nullptr) throw const _FallbackError('无法读取本地音频路径');
    try {
      _check(_open(url, audio), '无法打开音频，格式可能不受支持或文件已损坏');
      return audio.value;
    } finally {
      _release(url);
    }
  }

  void property(
    Pointer<Void> audio,
    int property,
    Pointer<Uint32> size,
    Pointer<_StreamDescription> value,
  ) {
    size.value = sizeOf<_StreamDescription>();
    _check(get(audio, property, size, value.cast()), '无法读取音频格式');
  }
}
