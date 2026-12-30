import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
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
      utf8.encode(jsonEncode(fields)).length <= desktopLyricsFrameLimit - 512;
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

abstract interface class DesktopLyricsTransport {
  set onControl(void Function(String action, int? position)? value);
  Future<void> send(Map<String, Object?> fields);
  Future<void> close();
}

/// Android overlays and Windows layered windows receive the same timeline,
/// with at most one outstanding frame.
typedef WindowsLyricsTransport = ChannelLyricsTransport;

final class ChannelLyricsTransport implements DesktopLyricsTransport {
  ChannelLyricsTransport() {
    _channel.setMethodCallHandler((call) async {
      if (_closed || call.method != 'control') return;
      if (call.arguments case {'action': String action}) {
        final position = (call.arguments as Map)['positionMs'];
        if (action == 'seek' &&
            position is int &&
            position >= 0 &&
            position <= desktopLyricsMaxTime) {
          onControl?.call(action, position);
        } else if (const {'toggle', 'next', 'previous'}.contains(action)) {
          onControl?.call(action, null);
        }
      }
    });
  }

  static const _channel = MethodChannel(
    'com.xinglanzhenke.xlmusic/desktop-lyrics',
  );
  bool _closed = false;
  @override
  void Function(String, int?)? onControl;

  @override
  Future<void> send(Map<String, Object?> fields) async {
    if (_closed) throw const FormatException('Lyrics host closed');
    await _channel
        .invokeMethod<void>(fields['type'] as String, fields)
        .timeout(desktopLyricsDeadline);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    onControl = null;
    _channel.setMethodCallHandler(null);
    await _channel.invokeMethod<void>('close').timeout(desktopLyricsDeadline);
  }
}

/// One request may be outstanding. The helper must acknowledge each complete
/// frame before it can receive another, so neither pipe can queue old lyrics.
final class DesktopLyricsPipe implements DesktopLyricsTransport {
  DesktopLyricsPipe(this.process) {
    unawaited(_readOutput());
    process.stdin.done.ignore();
    process.stderr.drain<void>().ignore();
  }

  final Process process;
  Completer<void>? _pending;
  bool _closed = false;
  Future<void>? _flushing;
  @override
  void Function(String action, int? position)? onControl;
  int _sequence = 0;

  @override
  Future<void> send(Map<String, Object?> fields) async {
    final seq = _sequence;
    final bytes = utf8.encode(jsonEncode({'v': 1, 'seq': seq, ...fields}));
    if (bytes.length > desktopLyricsFrameLimit) {
      throw const FormatException('Frame too large');
    }
    if (_closed || _pending != null) {
      throw const FormatException('Pipe unavailable');
    }
    final ack = _pending = Completer<void>();
    process.stdin
      ..add(bytes)
      ..add(const [10]);
    await Future.wait<void>([
      _flushing = process.stdin.flush(),
      ack.future,
    ], eagerError: true).timeout(desktopLyricsDeadline);
    _sequence++;
  }

  // Controls arrive even when paused, between two clock acknowledgements.
  Future<void> _readOutput() async {
    try {
      await for (final bytes in desktopLyricsReplies(process.stdout)) {
        if (_closed) return;
        final reply = jsonDecode(utf8.decode(bytes));
        if (reply is! Map<String, dynamic> ||
            reply['v'] is! int ||
            reply['v'] != 1) {
          break;
        }
        if (reply['type'] == 'control') {
          final action = reply['action'];
          final position = reply['positionMs'];
          if (action == 'seek' &&
              position is int &&
              position >= 0 &&
              position <= desktopLyricsMaxTime &&
              reply.length == 4) {
            onControl?.call('seek', position);
          } else if (action is String &&
              const {'previous', 'toggle', 'next'}.contains(action) &&
              reply.length == 3) {
            onControl?.call(action, null);
          } else {
            break;
          }
          continue;
        }
        final pending = _pending;
        if (pending == null ||
            reply.length != 3 ||
            reply['seq'] is! int ||
            reply['seq'] != _sequence ||
            reply['type'] != (_sequence == 0 ? 'ready' : 'ack')) {
          break;
        }
        _pending = null;
        pending.complete();
      }
    } on Exception {
      // Treat unreadable output as a closed pipe; the owner reconnects.
    } finally {
      _closed = true;
      _pending?.completeError(const FormatException('Pipe closed'));
      _pending = null;
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    onControl = null;
    // IOSink rejects close while flush owns the stream. Stop the process
    // immediately, then release stdin once any in-flight write settles.
    (_flushing ?? Future<void>.value())
        .whenComplete(process.stdin.close)
        .ignore();
    process.kill();
    try {
      await process.exitCode.timeout(const Duration(milliseconds: 450));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode.timeout(desktopLyricsDeadline);
    }
  }
}
