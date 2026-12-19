import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xl_lyrics/xl_lyrics.dart';

const desktopLyricsFrameLimit = 4 * 1024 * 1024;
const desktopLyricsMaxTime = 0x7fffffff;
const desktopLyricsDeadline = Duration(seconds: 2);
const _replyLimit = 256;
const _wordLimit = 32768;

final _privateMetadata = RegExp(
  r'[\x00-\x1f\\]|://|(?:^|\s)(?:[~/]|\.\.?/|file:)|/[^/ ]+/|'
  r'\b(?:bearer\s+|(?:password|token|secret|api[_-]?key)\s*[=:])',
  caseSensitive: false,
);

String desktopLyricsMetadata(String value) {
  final text = value.trim();
  return text.length <= 256 && !_privateMetadata.hasMatch(text) ? text : '';
}

typedef DesktopLyricsFrame = ({Map<String, Object?> fields, bool limited});

DesktopLyricsFrame desktopLyricsSnapshot({
  required String title,
  required String artist,
  required int duration,
  required int position,
  required bool playing,
  required bool synced,
  required List<LyricLine> lines,
  bool showWords = true,
  int offsetMs = 0,
  String Function(LyricLine)? subtitle,
}) {
  var words = 0;
  if (showWords) {
    for (final line in lines) {
      words += line.words.length;
    }
  }
  final includeWords = words <= _wordLimit;

  int shifted(int ms) =>
      (ms + (synced ? offsetMs : 0)).clamp(0, desktopLyricsMaxTime);

  Map<String, Object?> snapshot({required bool withWords}) => {
    'type': 'snapshot',
    'title': desktopLyricsMetadata(title),
    'artist': desktopLyricsMetadata(artist),
    'durationMs': duration,
    'positionMs': position,
    'playing': playing,
    'lines': [
      for (final (index, line) in lines.indexed)
        {
          'startMs': shifted(line.timeMs),
          'endMs': math.max(
            index + 1 < lines.length
                ? shifted(lines[index + 1].timeMs)
                : !synced
                ? 0
                : math.max(shifted(line.timeMs), duration),
            shifted(line.words.lastOrNull?.endMs ?? line.timeMs),
          ),
          'text': line.text,
          'translation': switch (subtitle?.call(line) ?? line.translation) {
            '' => null,
            final value => value,
          },
          'words': [
            if (withWords)
              for (final word in line.words)
                if (shifted(word.endMs) > shifted(word.startMs))
                  {
                    'startMs': shifted(word.startMs),
                    'endMs': shifted(word.endMs),
                    'text': word.text,
                  },
          ],
        },
    ],
  };

  // Leave room for the envelope added by the pipe. Very large timelines
  // degrade to line timing first, retaining the playback state in either case.
  var fields = snapshot(withWords: showWords && includeWords);
  bool fits() =>
      utf8.encode(jsonEncode(fields)).length <= desktopLyricsFrameLimit - 96;
  if (fits()) return (fields: fields, limited: !includeWords);
  if (includeWords && words > 0) {
    fields = snapshot(withWords: false);
    if (fits()) return (fields: fields, limited: true);
  }
  fields['lines'] = const [];
  return (fields: fields, limited: true);
}

Stream<Uint8List> desktopLyricsReplies(Stream<List<int>> input) async* {
  final line = BytesBuilder(copy: false);
  await for (final chunk in input) {
    for (final byte in chunk) {
      if (byte == 10) {
        if (line.isEmpty) throw const FormatException('Empty reply');
        yield line.takeBytes();
      } else {
        if (line.length == _replyLimit) {
          throw const FormatException('Reply too large');
        }
        line.addByte(byte);
      }
    }
  }
  if (line.isNotEmpty) throw const FormatException('Truncated reply');
}

/// One request may be outstanding. The helper must acknowledge each complete
/// frame before it can receive another, so neither pipe can queue old lyrics.
final class DesktopLyricsPipe {
  DesktopLyricsPipe(this.process)
    : _replies = StreamIterator(desktopLyricsReplies(process.stdout)) {
    process.stdin.done.ignore();
    process.stderr.drain<void>().ignore();
  }

  final Process process;
  final StreamIterator<Uint8List> _replies;
  int _sequence = 0;

  Future<void> send(Map<String, Object?> fields) async {
    final seq = _sequence;
    final bytes = utf8.encode(jsonEncode({'v': 1, 'seq': seq, ...fields}));
    if (bytes.length > desktopLyricsFrameLimit) {
      throw const FormatException('Frame too large');
    }
    process.stdin
      ..add(bytes)
      ..add(const [10]);
    await Future.wait<void>([
      process.stdin.flush(),
      _acknowledge(seq),
    ], eagerError: true).timeout(desktopLyricsDeadline);
    _sequence++;
  }

  Future<void> _acknowledge(int seq) async {
    if (!await _replies.moveNext()) throw const FormatException('Pipe closed');
    final reply = jsonDecode(utf8.decode(_replies.current));
    if (reply is! Map<String, dynamic> ||
        reply.length != 3 ||
        reply['v'] is! int ||
        reply['v'] != 1 ||
        reply['seq'] is! int ||
        reply['seq'] != seq ||
        reply['type'] != (seq == 0 ? 'ready' : 'ack')) {
      throw const FormatException('Invalid reply');
    }
  }

  Future<void> close() async {
    _replies.cancel().ignore();
    process.stdin.close().ignore();
    process.kill();
    try {
      await process.exitCode.timeout(const Duration(milliseconds: 450));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode.timeout(desktopLyricsDeadline);
    }
  }
}
