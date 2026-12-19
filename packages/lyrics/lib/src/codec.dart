import 'dart:io';
import 'dart:typed_data';

/// Inflate a bounded gzip/zlib stream. The compressed payloads come from public
/// lyric services, so never let a small response expand into an unbounded
/// amount of memory.
List<int> inflateBounded(
  List<int> input, {
  required bool gzip,
  int maxBytes = 4 * 1024 * 1024,
}) {
  final builder = BytesBuilder(copy: false);
  final output = _BoundedSink(builder, maxBytes);
  final sink = gzip
      ? GZipCodec().decoder.startChunkedConversion(output)
      : ZLibDecoder().startChunkedConversion(output);
  try {
    sink.add(input);
    sink.close();
  } finally {
    output.close();
  }
  return builder.takeBytes();
}

final class _BoundedSink implements Sink<List<int>> {
  _BoundedSink(this._builder, this._maxBytes);

  final BytesBuilder _builder;
  final int _maxBytes;
  int _written = 0;

  @override
  void add(List<int> data) {
    _written += data.length;
    if (_written > _maxBytes) throw const FormatException('压缩歌词过大');
    _builder.add(data);
  }

  @override
  void close() {}
}
