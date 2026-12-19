import 'dart:convert';

import 'api.dart';

/// A parsed karaoke line on the original recording clock, in milliseconds.
/// Word timings are absolute (not relative to the line).
final class KaraokeLine {
  const KaraokeLine({
    required this.startMs,
    required this.text,
    this.translation = '',
    this.words = const [],
  });

  final int startMs;
  final String text;
  final String translation;
  final List<LyricWord> words;
}

/// Format milliseconds as an LRC timestamp with millisecond precision.
String lrcTimestamp(int ms) {
  final value = ms < 0 ? 0 : ms;
  final minutes = value ~/ 60000;
  final seconds = (value ~/ 1000) % 60;
  final millis = value % 1000;
  return '[${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}.'
      '${millis.toString().padLeft(3, '0')}]';
}

/// Convert decoded QRC/KRC lines into XLMusic's standard payload. The emitted
/// LRC has no offset header: the source offset has already been folded into
/// both line and word clocks, so [LyricPayload.wordTimings] keys are the
/// original absolute timestamps the timeline expects.
LyricPayload? karaokePayload(
  List<KaraokeLine> lines, {
  int maxBytes = 512 * 1024,
}) {
  if (lines.isEmpty) return null;
  final text = StringBuffer();
  final translation = StringBuffer();
  final wordTimings = <int, List<LyricWord>>{};
  for (final line in lines) {
    if (line.startMs < 0 ||
        line.startMs >= Duration.millisecondsPerDay ||
        line.text.isEmpty ||
        line.text.contains('\n') ||
        line.text.contains('\r')) {
      return null;
    }
    text.writeln('${lrcTimestamp(line.startMs)}${line.text}');
    if (line.translation.isNotEmpty) {
      if (line.translation.contains('\n') || line.translation.contains('\r')) {
        return null;
      }
      translation.writeln('${lrcTimestamp(line.startMs)}${line.translation}');
    }
    if (line.words.isNotEmpty) {
      // Duplicate timestamps are joined into one timeline row; a single word
      // list cannot describe both voices. Keep the line text, drop ambiguity.
      if (wordTimings.containsKey(line.startMs)) {
        wordTimings.remove(line.startMs);
      } else {
        wordTimings[line.startMs] = line.words;
      }
    }
  }
  final main = text.toString();
  if (utf8.encode(main).length > maxBytes) return null;
  final translated = translation.toString();
  if (utf8.encode(translated).length > maxBytes) return null;
  return LyricPayload(
    text: main,
    translation: translated,
    wordTimings: wordTimings,
  );
}
