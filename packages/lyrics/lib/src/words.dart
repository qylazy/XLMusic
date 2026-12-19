import 'api.dart';

/// Enhanced LRC contains absolute boundary tags. Never divide a line's duration
/// evenly or guess the length of an unbounded final word.
final inlineWord = RegExp(r'<(\d{1,4}):([0-5]?\d)(?:[.:,](\d{1,9}))?>');

List<LyricWord> inlineTimings(String value, int startMs, int? nextMs) {
  var cursor = 0;
  var start = startMs;
  final words = <LyricWord>[];
  for (final tag in inlineWord.allMatches(value)) {
    if (words.length >= 512) return const [];
    final boundary =
        int.parse(tag[1]!) * 60000 +
        int.parse(tag[2]!) * 1000 +
        int.parse((tag[3] ?? '').padRight(3, '0').substring(0, 3));
    final part = value.substring(cursor, tag.start);
    if (part.isNotEmpty) {
      words.add(LyricWord(text: part, startMs: start, endMs: boundary));
    }
    cursor = tag.end;
    start = boundary;
  }
  if (cursor < value.length) {
    if (nextMs == null || nextMs - start > 5000) return const [];
    words.add(
      LyricWord(text: value.substring(cursor), startMs: start, endMs: nextMs),
    );
  }
  return words;
}

/// Reject the timing only, preserving line-synced text and translations.
/// Require two separately timed units. A single span wrapping an entire line
/// does not demonstrate word-level synchronization.
List<LyricWord> validatedTimings(
  List<LyricWord> raw, {
  required String text,
  required int timeMs,
  required int? nextMs,
  required int durationMs,
  required int offset,
}) {
  if (raw.length < 2 || raw.length > 512) return const [];
  final result = <LyricWord>[];
  var cursor = 0;
  for (final (i, word) in raw.indexed) {
    var part = word.text;
    if (i == 0) part = part.trimLeft();
    if (i == raw.length - 1) part = part.trimRight();
    final start = word.startMs - offset;
    final end = word.endMs - offset;
    if (part.trim().isEmpty ||
        !text.startsWith(part, cursor) ||
        word.startMs < 0 ||
        start < timeMs ||
        end <= start ||
        end >= Duration.millisecondsPerDay ||
        (nextMs != null && (start >= nextMs || end > nextMs + 500)) ||
        (durationMs > 0 && (start >= durationMs || end > durationMs + 1000)) ||
        (result.isNotEmpty && start < result.last.endMs)) {
      return const [];
    }
    cursor += part.length;
    result.add(LyricWord(text: part, startMs: start, endMs: end));
  }
  return cursor == text.length ? List.unmodifiable(result) : const [];
}
