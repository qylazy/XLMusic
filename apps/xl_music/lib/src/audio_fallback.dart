import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

part 'mac_audio_fallback.dart';
part 'windows_audio_fallback.dart';

/// A player owns at most two temporary WAVs. Release each after it closes
/// the file, or dispose the fallback with the player.
sealed class DesktopAudioFallback {
  DesktopAudioFallback(this._tempPrefix);
  final String _tempPrefix;
  bool _supports(bool caf, String lower);
  Future<void> _prepareWave(String source, String target, bool caf);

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
    if (!_supports(caf, lower) ||
        (!p.isAbsolute(path) && _uriScheme.hasMatch(path))) {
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
        final directory = await Directory.systemTemp.createTemp(_tempPrefix);
        final output = p.join(directory.path, 'audio.wav');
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
    for (var retry = 0; ; retry++) {
      try {
        await directory.delete(recursive: true);
        break;
      } on PathNotFoundException {
        // The OS may have removed the temporary directory already.
        break;
      } on FileSystemException catch (error) {
        // Windows can retain the previous file handle briefly after mpv stops.
        if (!Platform.isWindows ||
            retry >= 4 ||
            !const {5, 32, 33, 145}.contains(error.osError?.errorCode)) {
          throw const _FallbackError('无法清理临时音频');
        }
        await Future<void>.delayed(Duration(milliseconds: 25 * (retry + 1)));
      }
    }
    _outputs.remove(path);
  }
}

const _maxFileBytes = 512 * 1024 * 1024;
const _maxChannels = 32;
const _framesPerRead = 4096;
const _timeout = Duration(seconds: 60);
const _pcm = 0x6c70636d; // lpcm
const _floatFlag = 1;
const _tooLarge = _FallbackError('音频文件或解码结果超过 512 MiB 上限');
const _damaged = _FallbackError('音频文件已损坏、不完整或没有音频数据');

class _FallbackError implements Exception {
  const _FallbackError(this.message);
  final String message;

  @override
  String toString() => message;
}

RandomAccessFile _openLocalAudio(String path) {
  final stat = FileStat.statSync(path);
  if (stat.type != FileSystemEntityType.file ||
      (!Platform.isWindows && stat.mode & 0xf000 != 0x8000)) {
    throw const _FallbackError('本地音频文件不存在或不是普通文件');
  }
  if (stat.size > _maxFileBytes) throw _tooLarge;
  return File(path).openSync();
}

RandomAccessFile _openWave(String target) {
  final file = File(target)..createSync(exclusive: true);
  // Windows inherits the per-user temp directory's access controls.
  if (Platform.isMacOS) {
    final memory = _NativeMemory();
    try {
      if (_chmod(memory.pathBytes(target), 0x180) != 0) {
        throw const _FallbackError('无法设置临时音频的访问权限');
      }
    } finally {
      memory.close();
    }
  }
  return file.openSync(mode: FileMode.writeOnly);
}

/// Check packet/chunk boundaries before decoding. Readers can treat a
/// truncated tail as normal EOF and otherwise play a shorter track.
int? _validateInput(
  RandomAccessFile file,
  bool caf,
  int length,
  Stopwatch timer, {
  void Function(int type, int start, int bytes)? onChunk,
}) {
  if (length > _maxFileBytes) throw _tooLarge;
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
        onChunk?.call(fields.getUint32(0), offset + 12, remaining);
        return remaining - 4;
      }
      if (size < 0 || size > remaining) throw _damaged;
      if (isAudio) {
        if (size <= 4 || dataBytes != null) throw _damaged;
        dataBytes = size - 4; // First 4 bytes are edit count.
      }
      onChunk?.call(fields.getUint32(0), offset + 12, size);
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

typedef _WaveLayout = ({int mask, List<int>? order});

_WaveLayout _layoutForLabels(List<int> labels) {
  const unspecified = (mask: 0, order: null);
  final channels = labels.length;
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

  factory _WaveFormat.checked(
    double rate,
    int channels,
    int bits,
    bool floating,
  ) {
    if (!rate.isFinite ||
        rate < 1 ||
        rate > 768000 ||
        rate != rate.truncateToDouble() ||
        channels < 1 ||
        channels > _maxChannels) {
      throw const _FallbackError('音频的采样率或通道数超出 WAV 支持范围');
    }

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
