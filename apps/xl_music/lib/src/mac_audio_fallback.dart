import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Owns temporary WAVs for macOS playback. Release each returned WAV after
/// the player closes it, or dispose this instance when the player shuts down.
class MacAudioFallback {
  MacAudioFallback();

  static final _uriScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');

  // Allow the current track and one replacement, including in-flight work.
  static const _maxLeases = 2;
  final _outputs = <String, Directory>{};
  Future<void> _tail = Future<void>.value();
  var _pending = 0;
  var _closed = false;
  Future<void>? _disposal;

  Future<String> prepare(String path) async {
    final lower = path.toLowerCase();
    final caf = lower.endsWith('.caf');
    if (!Platform.isMacOS ||
        (!caf && !lower.endsWith('.eac3')) ||
        _uriScheme.hasMatch(path)) {
      return path;
    }
    if (_closed) throw const _FallbackError('音频兼容解码已关闭');
    if (path.contains('\u0000')) {
      throw const _FallbackError('本地音频路径无效');
    }
    if (_pending + _outputs.length >= _maxLeases) {
      throw const _FallbackError('临时音频数量已达上限，请先释放一项');
    }

    final source = File(path).absolute.path;
    _pending++;
    return _enqueue(() async {
      try {
        if (_closed) throw const _FallbackError('音频兼容解码已关闭');
        final directory = await Directory.systemTemp.createTemp(
          'xl-mac-audio-',
        );
        final output = '${directory.path}/audio.wav';
        try {
          await _prepareWave(source, output, caf);
          if (_closed) throw const _FallbackError('音频兼容解码已关闭');
          _outputs[output] = directory;
          return output;
        } catch (_) {
          // Track even a failed output until its private directory is removed.
          _outputs[output] = directory;
          await _remove(output);
          rethrow;
        }
      } on FileSystemException {
        throw const _FallbackError('无法读取本地音频或写入临时 WAV');
      } finally {
        _pending--;
      }
    });
  }

  /// Safe to call with a passthrough path or an already released WAV.
  Future<void> release(String path) async {
    if (_outputs.containsKey(path)) await _enqueue(() => _remove(path));
  }

  /// Waits for the current decode to exit and removes all owned WAVs.
  Future<void> dispose() {
    _closed = true;
    return _disposal ??= _enqueue(() async {
      try {
        await Future.wait(_outputs.keys.toList().map(_remove));
      } catch (_) {
        _disposal = null; // Allow another attempt if removal failed.
        rethrow;
      }
    });
  }

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _remove(String path) async {
    final directory = _outputs[path];
    if (directory == null) return;
    try {
      await directory.delete(recursive: true);
    } on PathNotFoundException {
      // The OS may have removed the temporary directory already.
    } on FileSystemException {
      throw const _FallbackError('无法清理临时音频');
    }
    _outputs.remove(path);
  }
}

const _maxFileBytes = 512 * 1024 * 1024;
const _maxChannels = 32;
const _framesPerRead = 4096;
const _timeout = Duration(seconds: 60);
const _pcm = 0x6c70636d; // lpcm
const _alac = 0x616c6163; // alac
const _eac3 = 0x65632d33; // ec-3
const _fileFormat = 0x66666d74; // ffmt
const _fileLayout = 0x66636c6f; // fclo
const _clientFormat = 0x63666d74; // cfmt
const _fileFrames = 0x2366726d; // #frm
const _floatFlag = 1;
const _signedFlag = 4;
const _packedFlag = 8;
const _tooLarge = _FallbackError('音频文件或解码结果超过 512 MiB 上限');
const _damaged = _FallbackError('音频文件已损坏、不完整或没有音频数据');

class _FallbackError implements Exception {
  const _FallbackError(this.message);
  final String message;

  @override
  String toString() => message;
}

Future<void> _prepareWave(String source, String target, bool caf) =>
    Isolate.run(() => _decodeWave(source, target, caf));

void _decodeWave(String source, String target, bool caf) {
  final timer = Stopwatch()..start();
  final stat = FileStat.statSync(source);
  // Darwin masks for S_IFMT and S_IFREG. Avoid opening devices and pipes.
  if (stat.type != FileSystemEntityType.file ||
      (stat.mode & 0xf000) != 0x8000) {
    throw const _FallbackError('本地音频文件不存在或不是普通文件');
  }
  if (stat.size > _maxFileBytes) throw _tooLarge;
  final input = File(source).openSync();
  final int? cafDataBytes;
  try {
    cafDataBytes = _validateInput(input, caf, stat.size, timer);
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
      final wave = _WaveFormat.fromSource(sourceFormat);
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

      final file = File(target)..createSync(exclusive: true);
      final targetBytes = memory.pathBytes(target);
      // The mkdtemp directory is private even before the file is set to 0600.
      if (_chmod(targetBytes, 0x180) != 0) {
        throw const _FallbackError('无法设置临时音频的访问权限');
      }
      final output = file.openSync(mode: FileMode.writeOnly);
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

/// Check packet/chunk boundaries before Core Audio opens the file. Its readers
/// can treat a truncated tail as normal EOF and otherwise return a shorter WAV.
int? _validateInput(
  RandomAccessFile file,
  bool caf,
  int length,
  Stopwatch timer,
) {
  if (caf) {
    final header = file.readSync(8);
    if (header.length != 8 ||
        ByteData.sublistView(header).getUint32(0) != 0x63616666 ||
        ByteData.sublistView(header).getUint16(4) != 1) {
      throw _damaged;
    }
    var offset = 8;
    int? dataBytes;
    while (offset < length) {
      _checkTime(timer);
      file.setPositionSync(offset);
      final chunk = file.readSync(12);
      if (chunk.length != 12) throw _damaged;
      final fields = ByteData.sublistView(chunk);
      final isAudio = fields.getUint32(0) == 0x64617461; // data
      final size = fields.getInt64(4);
      final remaining = length - offset - 12;
      if (size == -1 && isAudio && dataBytes == null && remaining > 4) {
        return remaining - 4;
      }
      if (size < 0 || size > remaining) throw _damaged;
      if (isAudio) {
        if (size <= 4 || dataBytes != null) throw _damaged;
        dataBytes = size - 4; // First 4 bytes are edit count.
      }
      offset += 12 + size;
    }
    if (dataBytes == null) throw _damaged;
    return dataBytes;
  }

  if (length < 6) throw _damaged;
  // A bare E-AC-3 syncframe carries its size (in 16-bit words) near the start.
  var offset = 0;
  var blockStart = 0;
  var block = Uint8List(0);
  while (offset < length) {
    if (offset + 6 > blockStart + block.length) {
      _checkTime(timer);
      file.setPositionSync(offset);
      blockStart = offset;
      block = file.readSync(64 * 1024);
    }
    final index = offset - blockStart;
    if (index + 6 > block.length ||
        block[index] != 0x0b ||
        block[index + 1] != 0x77) {
      throw _damaged;
    }
    final words = ((block[index + 2] & 7) << 8) | block[index + 3];
    final bytes = (words + 1) * 2;
    if (bytes < 6 || bytes > length - offset) throw _damaged;
    offset += bytes;
  }
  return null;
}

void _checkTime(Stopwatch timer) {
  if (timer.elapsed > _timeout) {
    throw const _FallbackError('系统音频解码超时');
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

typedef _WaveLayout = ({int mask, List<int>? order});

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
  // Core Audio labels 1–18 map directly onto WAVE speaker bits. When the
  // layout includes both sides and rears, the rear pair takes bits 5/6.
  final rearLeft = labels.contains(33) || labels.contains(63);
  final rearRight = labels.contains(34) || labels.contains(64);
  for (var i = 0; i < labels.length; i++) {
    labels[i] = switch (labels[i]) {
      5 when rearLeft => 10,
      6 when rearRight => 11,
      33 || 63 => 5,
      34 || 64 => 6,
      55 => 10,
      56 => 11,
      _ => labels[i],
    };
  }
  var mask = 0;
  for (final label in labels) {
    if (label < 1 || label > 18) return unspecified;
    final bit = 1 << (label - 1);
    if ((mask & bit) != 0) return unspecified;
    mask |= bit;
  }
  final order = List.generate(channels, (i) => i)
    ..sort((a, b) => labels[a].compareTo(labels[b]));
  final sorted = List.generate(channels, (i) => i).every((i) => order[i] == i);
  return (mask: mask, order: sorted ? null : order);
}

class _WaveFormat {
  _WaveFormat(this.rate, this.channels, this.bits, this.floating);

  factory _WaveFormat.fromSource(_StreamDescription source) {
    final rate = source.rate;
    final channels = source.channels;
    if (!rate.isFinite ||
        rate < 1 ||
        rate > 768000 ||
        rate != rate.truncateToDouble() ||
        channels < 1 ||
        channels > _maxChannels) {
      throw const _FallbackError('音频的采样率或通道数超出 WAV 支持范围');
    }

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
    if (floating ? bits != 32 && bits != 64 : bits < 1 || bits > 32) {
      throw const _FallbackError('系统兼容解码不支持此音频位深');
    }
    return _WaveFormat(rate.toInt(), channels, bits, floating);
  }

  final int rate;
  final int channels;
  final int bits;
  final bool floating;
  int get sampleBytes => (bits + 7) ~/ 8;
  int get frameBytes => sampleBytes * channels;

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

  Uint8List header(int dataBytes, int mask) {
    final containerBits = sampleBytes * 8;
    final conventionalMask = mask == 0 || mask == (channels == 1 ? 4 : 3);
    final extended = channels > 2 || bits != containerBits || !conventionalMask;
    final formatSize = extended ? 40 : (floating ? 18 : 16);
    final length = 28 + formatSize + (floating ? 12 : 0);
    final data = ByteData(length);
    const le = Endian.little;
    final subtype = floating ? 3 : 1; // IEEE float / PCM
    data
      ..setUint32(0, 0x52494646) // RIFF
      ..setUint32(4, length - 8 + dataBytes + (dataBytes & 1), le)
      ..setUint32(8, 0x57415645) // WAVE
      ..setUint32(12, 0x666d7420) // fmt
      ..setUint32(16, formatSize, le)
      ..setUint16(20, extended ? 0xfffe : subtype, le)
      ..setUint16(22, channels, le)
      ..setUint32(24, rate, le)
      ..setUint32(28, rate * frameBytes, le)
      ..setUint16(32, frameBytes, le)
      ..setUint16(34, containerBits, le);
    if (extended) {
      data
        ..setUint16(36, 22, le)
        ..setUint16(38, bits, le)
        ..setUint32(40, mask, le)
        ..setUint32(44, subtype, le)
        ..setUint16(50, 0x0010, le)
        ..setUint32(52, 0x800000aa)
        ..setUint32(56, 0x00389b71);
    }
    if (floating) {
      final fact = 20 + formatSize;
      data
        ..setUint32(fact, 0x66616374) // fact
        ..setUint32(fact + 4, 4, le)
        ..setUint32(fact + 8, dataBytes ~/ frameBytes, le);
    }
    data
      ..setUint32(length - 8, 0x64617461) // data
      ..setUint32(length - 4, dataBytes, le);
    return data.buffer.asUint8List();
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
