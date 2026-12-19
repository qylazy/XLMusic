import 'dart:convert';
import 'dart:math' as math;

import '../api.dart';
import '../codec.dart';
import '../karaoke.dart';

/// Kugou's KRC container: "krc1" + repeating-key XOR + gzip(UTF-8).
final class KugouKrcDecoder {
  static const _key = [
    0x40,
    0x47,
    0x61,
    0x77,
    0x5e,
    0x32,
    0x74,
    0x47,
    0x51,
    0x36,
    0x31,
    0x2d,
    0xce,
    0xd2,
    0x6e,
    0x69,
  ];

  static String? decode(String encoded) {
    final List<int> bytes;
    try {
      bytes = base64Decode(encoded.replaceAll(RegExp(r'\s+'), ''));
    } catch (_) {
      return null;
    }
    if (bytes.length < 5 || bytes.length > 2 * 1024 * 1024) return null;
    if (String.fromCharCodes(bytes.sublist(0, 4)) != 'krc1') return null;
    final decrypted = List<int>.generate(
      bytes.length - 4,
      (index) => bytes[index + 4] ^ _key[index % _key.length],
    );
    try {
      final data = inflateBounded(decrypted, gzip: true);
      return utf8.decode(data);
    } catch (_) {
      return null;
    }
  }
}

/// Parses KRC timed lines. Word starts are relative to their line, while the
/// LRC key is a zero-padded absolute millisecond timestamp per karaoke line.
final class KugouKrcParser {
  static final _line = RegExp(r'^\[(\d+),(\d+)\](.*)$');
  static final _word = RegExp(r'<(\d+),(\d+),\d+>([^<]*)');
  static final _offset = RegExp(r'^\[offset:([+-]?\d+)\]$');
  static final _language = RegExp(r'^\[language:([^\]]+)\]$');

  static List<KaraokeLine> parse(String source) {
    if (source.length > 4 * 1024 * 1024) return const [];
    int? offset;
    List<List<String>>? translation;
    var haveOffset = false;
    var haveLanguage = false;
    var translationIndex = 0;
    final lines = <KaraokeLine>[];
    for (final raw in source.split(RegExp(r'\r?\n'))) {
      if (raw.isEmpty) continue;
      if (!haveOffset) {
        final match = _offset.firstMatch(raw);
        if (match != null) {
          offset = _number(match[1]!);
          haveOffset = true;
          continue;
        }
      }
      if (!haveLanguage) {
        final match = _language.firstMatch(raw);
        if (match != null) {
          translation = _languageLines(match[1]!);
          haveLanguage = true;
          continue;
        }
      }
      final match = _line.firstMatch(raw);
      if (match == null) continue;
      final markerStart = _number(match[1]!);
      if (markerStart == null) continue;
      final payload = match[3]!;
      final wordMatches = _word.allMatches(payload).toList();
      if (wordMatches.isEmpty) continue;
      final text = wordMatches.map((m) => m[3]!).join();
      if (text.isEmpty) continue;

      final lineStart = markerStart + (offset ?? 0);
      final words = <LyricWord>[];
      for (final wordMatch in wordMatches) {
        final relative = _number(wordMatch[1]!);
        final duration = _number(wordMatch[2]!);
        if (relative == null || duration == null) continue;
        final textPart = wordMatch[3]!;
        if (textPart.isEmpty) continue;
        final start = lineStart + relative < 0 ? 0 : lineStart + relative;
        final end = start + (duration < 0 ? 0 : duration);
        words.add(LyricWord(text: textPart, startMs: start, endMs: end));
      }
      final translated =
          translation != null && translationIndex < translation.length
          ? translation[translationIndex].join(' ')
          : '';
      translationIndex++;
      lines.add(
        KaraokeLine(
          startMs: math.max(0, lineStart),
          text: text,
          translation: translated,
          words: words,
        ),
      );
    }
    lines.sort((a, b) => a.startMs.compareTo(b.startMs));
    return lines;
  }

  static int? _number(String value) {
    if (value.isEmpty || value.length > 12) return null;
    return int.tryParse(value);
  }

  static List<List<String>>? _languageLines(String encoded) {
    try {
      final decoded = jsonDecode(utf8.decode(base64Decode(encoded)));
      if (decoded is! Map) return null;
      final content = decoded['content'];
      if (content is! List) return null;
      Map? selected;
      for (final item in content) {
        if (item is! Map) continue;
        selected ??= item;
        if (item['type'] == 1) {
          selected = item;
          break;
        }
      }
      final rows = selected?['lyricContent'];
      if (rows is! List) return null;
      return [
        for (final row in rows)
          [
            if (row is List)
              for (final part in row) part is String ? part : '',
          ],
      ];
    } catch (_) {
      return null;
    }
  }
}
