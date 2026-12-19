import 'dart:convert';
import 'dart:math' as math;

import 'package:xml/xml.dart';

import '../api.dart';
import '../codec.dart';
import '../karaoke.dart';

/// QQ's encrypted QRC transport. The cipher is DES EDE with QQ's non-standard
/// D-key permutation; CommonCrypto's 3DES is not compatible.
final class QqQrcDecoder {
  static final _key = utf8.encode('!@#)(*\$%123ZXC!@!@#)(NHL');
  static const _shifts = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1];
  static const _keyC = [
    56,
    48,
    40,
    32,
    24,
    16,
    8,
    0,
    57,
    49,
    41,
    33,
    25,
    17,
    9,
    1,
    58,
    50,
    42,
    34,
    26,
    18,
    10,
    2,
    59,
    51,
    43,
    35,
  ];
  static const _keyD = [
    62,
    54,
    46,
    38,
    30,
    22,
    14,
    6,
    61,
    53,
    45,
    37,
    29,
    21,
    13,
    5,
    60,
    52,
    44,
    36,
    28,
    20,
    12,
    4,
    27,
    19,
    11,
    3,
  ];
  static const _compression = [
    13,
    16,
    10,
    23,
    0,
    4,
    2,
    27,
    14,
    5,
    20,
    9,
    22,
    18,
    11,
    3,
    25,
    7,
    15,
    6,
    26,
    19,
    12,
    1,
    40,
    51,
    30,
    36,
    46,
    54,
    29,
    39,
    50,
    44,
    32,
    47,
    43,
    48,
    38,
    55,
    33,
    52,
    45,
    41,
    49,
    35,
    28,
    31,
  ];
  static const _ipLeft = [
    57,
    49,
    41,
    33,
    25,
    17,
    9,
    1,
    59,
    51,
    43,
    35,
    27,
    19,
    11,
    3,
    61,
    53,
    45,
    37,
    29,
    21,
    13,
    5,
    63,
    55,
    47,
    39,
    31,
    23,
    15,
    7,
  ];
  static const _ipRight = [
    56,
    48,
    40,
    32,
    24,
    16,
    8,
    0,
    58,
    50,
    42,
    34,
    26,
    18,
    10,
    2,
    60,
    52,
    44,
    36,
    28,
    20,
    12,
    4,
    62,
    54,
    46,
    38,
    30,
    22,
    14,
    6,
  ];
  static const _expansion = [
    32,
    1,
    2,
    3,
    4,
    5,
    4,
    5,
    6,
    7,
    8,
    9,
    8,
    9,
    10,
    11,
    12,
    13,
    12,
    13,
    14,
    15,
    16,
    17,
    16,
    17,
    18,
    19,
    20,
    21,
    20,
    21,
    22,
    23,
    24,
    25,
    24,
    25,
    26,
    27,
    28,
    29,
    28,
    29,
    30,
    31,
    32,
    1,
  ];
  static const _permutation = [
    16,
    7,
    20,
    21,
    29,
    12,
    28,
    17,
    1,
    15,
    23,
    26,
    5,
    18,
    31,
    10,
    2,
    8,
    24,
    14,
    32,
    27,
    3,
    9,
    19,
    13,
    30,
    6,
    22,
    11,
    4,
    25,
  ];
  static const _sBoxes = <List<int>>[
    [
      14,
      4,
      13,
      1,
      2,
      15,
      11,
      8,
      3,
      10,
      6,
      12,
      5,
      9,
      0,
      7,
      0,
      15,
      7,
      4,
      14,
      2,
      13,
      1,
      10,
      6,
      12,
      11,
      9,
      5,
      3,
      8,
      4,
      1,
      14,
      8,
      13,
      6,
      2,
      11,
      15,
      12,
      9,
      7,
      3,
      10,
      5,
      0,
      15,
      12,
      8,
      2,
      4,
      9,
      1,
      7,
      5,
      11,
      3,
      14,
      10,
      0,
      6,
      13,
    ],
    [
      15,
      1,
      8,
      14,
      6,
      11,
      3,
      4,
      9,
      7,
      2,
      13,
      12,
      0,
      5,
      10,
      3,
      13,
      4,
      7,
      15,
      2,
      8,
      15,
      12,
      0,
      1,
      10,
      6,
      9,
      11,
      5,
      0,
      14,
      7,
      11,
      10,
      4,
      13,
      1,
      5,
      8,
      12,
      6,
      9,
      3,
      2,
      15,
      13,
      8,
      10,
      1,
      3,
      15,
      4,
      2,
      11,
      6,
      7,
      12,
      0,
      5,
      14,
      9,
    ],
    [
      10,
      0,
      9,
      14,
      6,
      3,
      15,
      5,
      1,
      13,
      12,
      7,
      11,
      4,
      2,
      8,
      13,
      7,
      0,
      9,
      3,
      4,
      6,
      10,
      2,
      8,
      5,
      14,
      12,
      11,
      15,
      1,
      13,
      6,
      4,
      9,
      8,
      15,
      3,
      0,
      11,
      1,
      2,
      12,
      5,
      10,
      14,
      7,
      1,
      10,
      13,
      0,
      6,
      9,
      8,
      7,
      4,
      15,
      14,
      3,
      11,
      5,
      2,
      12,
    ],
    [
      7,
      13,
      14,
      3,
      0,
      6,
      9,
      10,
      1,
      2,
      8,
      5,
      11,
      12,
      4,
      15,
      13,
      8,
      11,
      5,
      6,
      15,
      0,
      3,
      4,
      7,
      2,
      12,
      1,
      10,
      14,
      9,
      10,
      6,
      9,
      0,
      12,
      11,
      7,
      13,
      15,
      1,
      3,
      14,
      5,
      2,
      8,
      4,
      3,
      15,
      0,
      6,
      10,
      10,
      13,
      8,
      9,
      4,
      5,
      11,
      12,
      7,
      2,
      14,
    ],
    [
      2,
      12,
      4,
      1,
      7,
      10,
      11,
      6,
      8,
      5,
      3,
      15,
      13,
      0,
      14,
      9,
      14,
      11,
      2,
      12,
      4,
      7,
      13,
      1,
      5,
      0,
      15,
      10,
      3,
      9,
      8,
      6,
      4,
      2,
      1,
      11,
      10,
      13,
      7,
      8,
      15,
      9,
      12,
      5,
      6,
      3,
      0,
      14,
      11,
      8,
      12,
      7,
      1,
      14,
      2,
      13,
      6,
      15,
      0,
      9,
      10,
      4,
      5,
      3,
    ],
    [
      12,
      1,
      10,
      15,
      9,
      2,
      6,
      8,
      0,
      13,
      3,
      4,
      14,
      7,
      5,
      11,
      10,
      15,
      4,
      2,
      7,
      12,
      9,
      5,
      6,
      1,
      13,
      14,
      0,
      11,
      3,
      8,
      9,
      14,
      15,
      5,
      2,
      8,
      12,
      3,
      7,
      0,
      4,
      10,
      1,
      13,
      11,
      6,
      4,
      3,
      2,
      12,
      9,
      5,
      15,
      10,
      11,
      14,
      1,
      7,
      6,
      0,
      8,
      13,
    ],
    [
      4,
      11,
      2,
      14,
      15,
      0,
      8,
      13,
      3,
      12,
      9,
      7,
      5,
      10,
      6,
      1,
      13,
      0,
      11,
      7,
      4,
      9,
      1,
      10,
      14,
      3,
      5,
      12,
      2,
      15,
      8,
      6,
      1,
      4,
      11,
      13,
      12,
      3,
      7,
      14,
      10,
      15,
      6,
      8,
      0,
      5,
      9,
      2,
      6,
      11,
      13,
      8,
      1,
      4,
      10,
      7,
      9,
      5,
      0,
      15,
      14,
      2,
      3,
      12,
    ],
    [
      13,
      2,
      8,
      4,
      6,
      15,
      11,
      1,
      10,
      9,
      3,
      14,
      5,
      0,
      12,
      7,
      1,
      15,
      13,
      8,
      10,
      3,
      7,
      4,
      12,
      5,
      6,
      11,
      0,
      14,
      9,
      2,
      7,
      11,
      4,
      1,
      9,
      12,
      14,
      2,
      0,
      6,
      10,
      13,
      15,
      3,
      5,
      8,
      2,
      1,
      14,
      7,
      4,
      10,
      8,
      13,
      15,
      12,
      9,
      0,
      3,
      5,
      6,
      11,
    ],
  ];

  /// Decode the hex transport, inflate, and verify it looks like a lyric.
  static String? decode(String hex) {
    if (hex.length < 16 || hex.length > 2 * 1024 * 1024) return null;
    if (hex.length % 16 != 0) return null;
    final input = <int>[];
    for (var i = 0; i < hex.length; i += 2) {
      final high = _nibble(hex.codeUnitAt(i));
      final low = _nibble(hex.codeUnitAt(i + 1));
      if (high == null || low == null) return null;
      input.add(high << 4 | low);
    }
    final k1 = _schedule(_key.sublist(0, 8), decrypt: true);
    final k2 = _schedule(_key.sublist(8, 16), decrypt: false);
    final k3 = _schedule(_key.sublist(16, 24), decrypt: true);
    final decrypted = <int>[];
    for (var offset = 0; offset < input.length; offset += 8) {
      final block = input.sublist(offset, offset + 8);
      final result = _crypt(_crypt(_crypt(block, k3), k2), k1);
      decrypted.addAll(result);
    }
    try {
      final data = inflateBounded(decrypted, gzip: false);
      final result = utf8.decode(data);
      return result.contains('LyricContent=') || result.contains('[')
          ? result
          : null;
    } catch (_) {
      return null;
    }
  }

  static int? _nibble(int byte) {
    if (byte >= 48 && byte <= 57) return byte - 48;
    if (byte >= 65 && byte <= 70) return byte - 55;
    if (byte >= 97 && byte <= 102) return byte - 87;
    return null;
  }

  static int _bit(List<int> bytes, int index) {
    final byte = index ~/ 32 * 4 + 3 - (index % 32) ~/ 8;
    return (bytes[byte] >> (7 - index % 8)) & 1;
  }

  static List<int> _schedule(List<int> bytes, {required bool decrypt}) {
    var c = 0;
    var d = 0;
    for (var index = 0; index < 28; index++) {
      c |= _bit(bytes, _keyC[index]) << (31 - index);
      d |= _bit(bytes, _keyD[index]) << (31 - index);
    }
    final keys = List<int>.filled(16, 0);
    for (var round = 0; round < 16; round++) {
      final shift = _shifts[round];
      c = ((c << shift) | (c >> (28 - shift))) & 0xfffffff0;
      d = ((d << shift) | (d >> (28 - shift))) & 0xfffffff0;
      var roundKey = 0;
      for (var index = 0; index < 48; index++) {
        // QQ's D-half permutation uses -27, unlike standard DES's -28.
        final position = index < 24
            ? _compression[index]
            : _compression[index] - 27;
        final value = index < 24 ? c : d;
        roundKey |= ((value >> (31 - position)) & 1) << (47 - index);
      }
      keys[decrypt ? 15 - round : round] = roundKey;
    }
    return keys;
  }

  static List<int> _crypt(List<int> bytes, List<int> keys) {
    var left = 0;
    var right = 0;
    for (var index = 0; index < 32; index++) {
      left |= _bit(bytes, _ipLeft[index]) << (31 - index);
      right |= _bit(bytes, _ipRight[index]) << (31 - index);
    }
    for (var index = 0; index < 15; index++) {
      final previousRight = right;
      right = _feistel(right, keys[index]) ^ left;
      left = previousRight;
    }
    left = _feistel(right, keys[15]) ^ left;

    final output = List<int>.filled(8, 0);
    for (final (state, table) in [(left, _ipLeft), (right, _ipRight)]) {
      for (var index = 0; index < 32; index++) {
        final originalBit = table[index];
        final byte = originalBit ~/ 32 * 4 + 3 - (originalBit % 32) ~/ 8;
        final value = (state >> (31 - index)) & 1;
        output[byte] |= value << (7 - originalBit % 8);
      }
    }
    return output;
  }

  static int _feistel(int value, int key) {
    var expanded = 0;
    for (final position in _expansion) {
      expanded = (expanded << 1) | ((value >> (32 - position)) & 1);
    }
    expanded ^= key;
    var substituted = 0;
    for (var index = 0; index < 8; index++) {
      final six = (expanded >> (42 - 6 * index)) & 0x3f;
      final boxIndex = (six & 0x20) | ((six & 0x1f) >> 1) | ((six & 1) << 4);
      substituted = (substituted << 4) | _sBoxes[index][boxIndex];
    }
    var result = 0;
    for (final position in _permutation) {
      result = (result << 1) | ((substituted >> (32 - position)) & 1);
    }
    return result;
  }
}

/// QQ's QRC uses `text(startMilliseconds,durationMilliseconds)` rather than
/// NetEase's `(start,duration,text)text` notation. Any invalid line rejects the
/// whole document, matching the desktop parser so a partial file never
/// masquerades as complete karaoke timing.
final class QqQrcParser {
  static final _line = RegExp(r'\[(\d+),(\d+)\]');
  static final _word = RegExp(r'(.*?)\((\d+),(\d+)\)');

  static List<KaraokeLine> parse(String source) {
    if (source.length > 4 * 1024 * 1024) return const [];
    final content = source.contains('<Lyric_1') ? _xmlContent(source) : source;
    if (content == null) return const [];
    final markers = _line.allMatches(content).toList();
    if (markers.isEmpty || markers.length > 4096) return const [];
    final lines = <KaraokeLine>[];
    for (var i = 0; i < markers.length; i++) {
      final marker = markers[i];
      final end = i + 1 < markers.length
          ? markers[i + 1].start
          : content.length;
      final payload = content.substring(marker.end, end).trim();
      final line = _parseLine(marker[1]!, marker[2]!, payload);
      if (line == null) return const [];
      lines.add(line);
    }
    lines.sort((a, b) => a.startMs.compareTo(b.startMs));
    return lines;
  }

  /// Extract line-synchronized text from a QRC payload. Translation payloads
  /// are sometimes plain timed lines rather than full karaoke lines, so this
  /// does not require word tags.
  static String? textLrc(String source) {
    if (source.length > 4 * 1024 * 1024) return null;
    final content = source.contains('<Lyric_1') ? _xmlContent(source) : source;
    if (content == null) return null;
    final markers = _line.allMatches(content).toList();
    if (markers.isEmpty || markers.length > 4096) return null;
    final output = StringBuffer();
    for (var i = 0; i < markers.length; i++) {
      final marker = markers[i];
      final start = _number(marker[1]!);
      if (start == null) continue;
      final end = i + 1 < markers.length
          ? markers[i + 1].start
          : content.length;
      final payload = content.substring(marker.end, end).trim();
      final words = _word.allMatches(payload).toList();
      final text = words.isEmpty
          ? payload
          : words.map((match) => match[1]!).join();
      final value = text.trim();
      if (value.isEmpty || value.contains('\n') || value.contains('\r')) {
        continue;
      }
      output.writeln('${lrcTimestamp(start)}$value');
    }
    final result = output.toString();
    return result.isEmpty ? null : result;
  }

  static String? _xmlContent(String source) {
    if (source.contains('<!DOCTYPE')) return null;
    try {
      final document = XmlDocument.parse(source, validateAttributes: true);
      String? content;
      for (final element in document.descendants.whereType<XmlElement>()) {
        if (element.name.local != 'Lyric_1' ||
            _attribute(element, 'LyricType') != '1') {
          continue;
        }
        content = _attribute(element, 'LyricContent');
      }
      return content;
    } on XmlException {
      return null;
    }
  }

  static String? _attribute(XmlElement element, String name) {
    for (final attribute in element.attributes) {
      if (attribute.name.local == name) return attribute.value;
    }
    return null;
  }

  static int? _number(String value) {
    if (value.isEmpty || value.length > 12) return null;
    return int.tryParse(value);
  }

  static KaraokeLine? _parseLine(
    String startText,
    String durationText,
    String payload,
  ) {
    final start = _number(startText);
    final duration = _number(durationText);
    if (start == null || duration == null || duration < 0) return null;
    final matches = _word.allMatches(payload).toList();
    if (matches.isEmpty) return null;
    var wordEnd = start;
    for (final match in matches) {
      final wordStart = _number(match[2]!);
      final wordDuration = _number(match[3]!);
      if (wordStart == null || wordDuration == null) return null;
      wordEnd = math.max(wordEnd, wordStart + wordDuration);
    }
    // Some real QRC files publish a zero line duration while all word
    // timestamps are present. Derive only the validation envelope.
    final envelope = duration > 0 ? duration : wordEnd - start;
    if (envelope <= 0 || envelope > 120000) return null;

    final text = StringBuffer();
    final words = <LyricWord>[];
    var lastStart = 0;
    for (final match in matches) {
      final segment = match[1]!;
      final wordStart = _number(match[2]!);
      final wordDuration = _number(match[3]!);
      if (wordStart == null ||
          wordDuration == null ||
          wordDuration < 0 ||
          wordStart < start - 250 ||
          wordStart > start + envelope + 250 ||
          wordStart + wordDuration > start + envelope + 500 ||
          wordStart < lastStart) {
        return null;
      }
      if (segment.isNotEmpty) {
        text.write(segment);
        words.add(
          LyricWord(
            text: segment,
            startMs: wordStart,
            endMs: wordStart + wordDuration,
          ),
        );
        lastStart = wordStart;
      }
    }
    final value = text.toString();
    if (value.trim().isEmpty ||
        words.isEmpty ||
        matches.last.end != payload.length) {
      return null;
    }
    return KaraokeLine(startMs: start, text: value, words: words);
  }
}
