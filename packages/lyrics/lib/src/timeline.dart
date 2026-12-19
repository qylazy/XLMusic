import 'dart:convert';

import 'api.dart';
import 'words.dart';

final class LyricLine {
  const LyricLine({
    required this.timeMs,
    required this.text,
    this.translation = '',
    this.translations = const {},
    this.romanization = '',
    this.words = const [],
  });

  /// Zero for untimed text. Check [LyricTimeline.synced] before seeking.
  final int timeMs;
  final String text;
  final String translation;
  final Map<String, String> translations;
  final String romanization;
  final List<LyricWord> words;
}

/// A read-only timeline. Parsing, sorting and translation matching happen once,
/// independent of the number of playback position events.
final class LyricTimeline {
  const LyricTimeline._(this.lines, this.synced, this.instrumental);

  factory LyricTimeline.parse(LyricPayload payload, {int durationMs = 0}) {
    if (payload.instrumental) return const LyricTimeline._([], false, true);
    final main = _parse(
      payload.text,
      wordTimings: payload.wordTimings,
      durationMs: durationMs,
    );
    if (main.lines.isEmpty) {
      return LyricTimeline._(const [], false, main.instrumental);
    }
    List<LyricLine?> align(String text) =>
        _align(main, _parse(text, defaultOffset: main.offset));
    final translation = align(payload.translation);
    final romanization = align(payload.romanization);
    final translations = {
      for (final entry in payload.translations.entries.take(16))
        entry.key: align(entry.value),
    };
    final lines = [
      for (final (index, line) in main.lines.indexed)
        LyricLine(
          timeMs: line.timeMs,
          text: line.text,
          words: line.words,
          translation: translation[index]?.text ?? '',
          romanization: romanization[index]?.text ?? '',
          translations: {
            for (final entry in translations.entries)
              if (entry.value[index] case final value?) entry.key: value.text,
          },
        ),
    ];
    return LyricTimeline._(List.unmodifiable(lines), main.synced, false);
  }

  final List<LyricLine> lines;
  final bool synced;
  final bool instrumental;
  bool get wordSynced => lines.any((line) => line.words.isNotEmpty);
  double get wordCoverage {
    var characters = 0;
    var timedCharacters = 0;
    for (final line in lines) {
      final count = line.text.runes.length;
      characters += count;
      if (line.words.isNotEmpty) timedCharacters += count;
    }
    return characters == 0 ? 0 : timedCharacters / characters;
  }

  String get timingLabel => instrumental
      ? '纯音乐'
      : !synced
      ? '纯文本'
      : wordSynced
      ? '逐词'
      : '逐行';

  /// Manual selection also permits short, single-line lyrics.
  bool get usable => instrumental || lines.isNotEmpty;

  bool safeForAuto(int durationMs) {
    if (instrumental) return true;
    if (lines.length < 2) return false;
    if (!synced || durationMs <= 0) return true;
    // Some catalogs only report duration in whole seconds.
    return lines.first.timeMs < durationMs &&
        lines.last.timeMs - durationMs <= 1000;
  }

  int activeIndex(Duration position) {
    if (!synced || position.isNegative) return -1;
    final ms = position.inMilliseconds;
    var low = 0;
    var high = lines.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (lines[middle].timeMs <= ms) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low - 1;
  }
}

typedef _Text = ({
  List<LyricLine> lines,
  bool synced,
  bool instrumental,
  int offset,
});

const _empty = (
  lines: <LyricLine>[],
  synced: false,
  instrumental: false,
  offset: 0,
);
const _maxBytes = 512 * 1024;
const _maxLines = 4096;
const _maxTags = 32;

final _stamp = RegExp(r'\[(\d{1,4}):([0-5]?\d)(?:[.:,](\d{1,9}))?\][ \t]*');
final _offset = RegExp(
  r'\[offset\s*:\s*([+-]?\d{1,8})\s*\]',
  caseSensitive: false,
);
final _metadata = RegExp(
  r'^\[(?:[a-z][\w-]{0,31}\s*:|[+-]?\d+\s*[:.,])',
  caseSensitive: false,
);
final _credits = RegExp(
  r'^(?:(?:作词|作曲|作詞|编曲|編曲|词曲|词|曲|演唱|歌手|制作人|混音|翻译|译者|歌词制作|歌词编辑|lyrics?|artist|composer|producer)\s*[:：]|(?:lyrics|written|composed|produced) by\b)',
  caseSensitive: false,
);
final _html = RegExp(
  r'<(?:!doctype\s+html|/?(?:html|head|title|meta|script|style|body|iframe|div|h[1-6]|form|noscript|p|span|a|br)\b)',
  caseSensitive: false,
);
final _link = RegExp(r'(?:https?://|www\.)', caseSensitive: false);
final _punctuation = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final _control = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\u200b\ufeff]');
const _instrumental = {
  'instrumental',
  '纯音乐',
  '純音樂',
  '纯音乐请欣赏',
  '純音樂請欣賞',
  '此歌曲为没有填词的纯音乐请欣赏',
  '此歌曲为没有填词的纯音乐请您欣赏',
};
const _unavailable = {
  '',
  '暂无歌词',
  '暂无歌词信息',
  '抱歉暂无歌词',
  '暂无该歌曲歌词',
  '歌词正在制作中',
  '暂时没有歌词',
  '暂未收录歌词',
  '歌词暂缺',
  '此歌曲暂无歌词',
  '歌词加载失败',
  '暂无翻译',
  '暫無歌詞',
  '暂无歌词请欣赏',
  'nolyrics',
  'nolyricsfound',
  'lyricsnotfound',
  'lyricsunavailable',
  'nolyricsavailable',
  'noresults',
  'loginrequired',
  'null',
  'undefined',
  'notfound',
  'accessdenied',
  'forbidden',
  '403forbidden',
  '404notfound',
  '502badgateway',
  '503serviceunavailable',
};

_Text _parse(
  String raw, {
  int defaultOffset = 0,
  Map<int, List<LyricWord>> wordTimings = const {},
  int durationMs = 0,
}) {
  if (raw.isEmpty ||
      raw.length > _maxBytes ||
      utf8.encode(raw).length > _maxBytes ||
      _html.hasMatch(raw)) {
    return _empty;
  }
  // Positive LRC offset advances display. It applies to the whole file, even
  // when placed after the first verse. A translation can override it.
  final tag = _offset.firstMatch(raw);
  final offset = tag == null ? defaultOffset : int.parse(tag[1]!);
  final timed = <int, Set<String>>{};
  final inline = <int, String>{};
  final plain = <LyricLine>[];
  var instrumental = false;
  var rows = 0;
  var expanded = 0;
  var expandedLength = 0;
  for (final row in LineSplitter.split(raw)) {
    if (++rows > _maxLines || row.length > 16384) return _empty;
    final line = row.trim();
    final times = <int>[];
    var cursor = 0;
    while (true) {
      final match = _stamp.matchAsPrefix(line, cursor);
      if (match == null) break;
      if (times.length >= _maxTags || ++expanded > _maxLines) return _empty;
      final ms =
          int.parse(match[1]!) * 60000 +
          int.parse(match[2]!) * 1000 +
          int.parse((match[3] ?? '').padRight(3, '0').substring(0, 3)) -
          offset;
      if (ms >= Duration.millisecondsPerDay) return _empty;
      times.add(ms < 0 ? 0 : ms);
      cursor = match.end;
    }

    final body = line.substring(cursor).replaceAll(_control, '').trim();
    final text = body.replaceAll(inlineWord, '').trim();
    if (text.isEmpty ||
        _metadata.hasMatch(text) ||
        _credits.hasMatch(text) ||
        _link.hasMatch(text)) {
      continue;
    }
    final key = text.toLowerCase().replaceAll(_punctuation, '');
    if (_instrumental.contains(key)) {
      instrumental = true;
      continue;
    }
    if (_unavailable.contains(key) ||
        (text.startsWith('[') && text.endsWith(']'))) {
      continue;
    }
    if (times.isEmpty) {
      if (plain.lastOrNull?.text != text) {
        plain.add(LyricLine(timeMs: 0, text: text));
      }
    } else {
      expandedLength += times.length * text.length;
      if (expandedLength > _maxBytes) return _empty;
      if (times.length == 1 && inlineWord.hasMatch(body)) {
        inline[times.single] = body;
      }
      for (final ms in times) {
        (timed[ms] ??= <String>{}).add(text);
      }
    }
  }
  if (timed.isEmpty) {
    return (
      lines: plain,
      synced: false,
      instrumental: instrumental && plain.isEmpty,
      offset: offset,
    );
  }
  // Group simultaneous voices in their input order. Repeated verses at
  // different times remain independent, even when the words are identical.
  final times = timed.keys.toList()..sort();
  final lines = <LyricLine>[];
  for (final (index, time) in times.indexed) {
    final text = timed[time]!.join('\n');
    final next = index + 1 < times.length ? times[index + 1] : null;
    final original = time + offset;
    final enhanced = inline[time];
    final words =
        wordTimings[original] ??
        (enhanced == null
            ? const <LyricWord>[]
            : inlineTimings(
                enhanced,
                original,
                next == null ? null : next + offset,
              ));
    lines.add(
      LyricLine(
        timeMs: time,
        text: text,
        words: validatedTimings(
          words,
          text: text,
          timeMs: time,
          nextMs: next,
          durationMs: durationMs,
          offset: offset,
        ),
      ),
    );
  }
  return (lines: lines, synced: true, instrumental: false, offset: offset);
}

List<LyricLine?> _align(_Text main, _Text sidecar) {
  final lines = main.lines;
  final paired = List<LyricLine?>.filled(lines.length, null);
  if (sidecar.lines.isEmpty) return paired;
  if (main.synced && sidecar.synced) {
    // Both timelines are sorted. Each translation gets one nearest anchor.
    // A later, closer match can replace a rough one but never an exact one.
    var index = 0;
    for (final translated in sidecar.lines) {
      int distance(int i) => (lines[i].timeMs - translated.timeMs).abs();
      while (index + 1 < lines.length &&
          distance(index + 1) < distance(index)) {
        index++;
      }
      final current = paired[index];
      final delta = distance(index);
      if (delta <= 500 &&
          (current == null ||
              delta < (current.timeMs - lines[index].timeMs).abs())) {
        paired[index] = translated;
      }
    }
  } else if (lines.length == sidecar.lines.length) {
    paired.setAll(0, sidecar.lines);
  }
  for (var i = 0; i < lines.length; i++) {
    if (paired[i]?.text == lines[i].text) paired[i] = null;
  }
  return paired;
}
