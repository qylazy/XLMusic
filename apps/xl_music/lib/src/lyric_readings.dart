import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

enum ReadingMode { automatic, jyutping, pinyin, sourceOnly }

final _han = RegExp(r'[一-鿿]');
final _otherScript = RegExp(r'[ぁ-ヿ가-힣]');
final _cantonese = RegExp(
  r'粵語|粤语|廣東話|广东话|cantonese|[佢哋嘅咗唔冇喺畀啲嚟嗰咁嘢乜]',
  caseSensitive: false,
);
final _hints = RegExp(
  r'返工|收工|[丟丢]低|[曾講讲][話话]過|曾话过|[點点]解|[邊边]個|[邊边]个|[鍾钟]意|[損损]友|[應应]承|[掛挂]住|[識识]得|[尋寻]日|[聽听]日|一[齊齐]|[係系]咪',
);

ReadingMode readingModeFor(List<LyricLine> lines, String metadata) {
  final text = lines.map((l) => l.text).join('\n');
  if (_cantonese.hasMatch(metadata)) return ReadingMode.jyutping;
  if (_otherScript.hasMatch(text)) return ReadingMode.sourceOnly;
  if (_cantonese.hasMatch(text) ||
      _hints.allMatches(text).map((m) => m[0]).toSet().length >= 2) {
    return ReadingMode.jyutping;
  }
  return ReadingMode.pinyin;
}

final _tables = <ReadingMode, Map<String, String>>{};
final _pending = <ReadingMode, Future<Map<String, String>>>{};

Map<String, String> _decode(ByteData bytes) {
  final text = utf8.decode(
    gzip.decode(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    ),
  );
  final table = <String, String>{};
  for (final row in const LineSplitter().convert(text)) {
    final tab = row.indexOf('\t');
    table[row.substring(0, tab)] = row.substring(tab + 1);
  }
  return table;
}

Future<Map<String, String>> _load(ReadingMode mode) async {
  final bytes = await rootBundle.load('assets/${mode.name}.tsv.gz');
  return compute(_decode, bytes);
}

Future<Map<LyricLine, String>> missingReadings(
  List<LyricLine> lines,
  String metadata,
  ReadingMode preference,
) async {
  final missing = lines.where(
    (l) =>
        l.romanization.trim().isEmpty &&
        _han.hasMatch(l.text) &&
        !_otherScript.hasMatch(l.text),
  );
  if (preference == ReadingMode.sourceOnly || missing.isEmpty) return const {};
  final mode = preference == ReadingMode.automatic
      ? readingModeFor(lines, metadata)
      : preference;
  if (mode == ReadingMode.sourceOnly) return const {};
  final table = _tables[mode] ??= await _pending.putIfAbsent(
    mode,
    () => _load(mode).whenComplete(() {
      _pending.remove(mode);
    }),
  );
  return {for (final line in missing) line: _read(line.text, table)};
}

// The bundled tables contain single characters and phrase exceptions up to
// four characters. Preserve Latin words and punctuation between Han runs.
String _read(String text, Map<String, String> table) {
  var found = false;
  final result = text.replaceAllMapped(RegExp(r'[一-鿿]+'), (match) {
    final run = match[0]!;
    final parts = <String>[];
    for (var i = 0; i < run.length;) {
      var end = (i + 4).clamp(0, run.length);
      while (end > i + 1 && !table.containsKey(run.substring(i, end))) {
        end--;
      }
      final sound = table[run.substring(i, end)];
      if (sound != null) found = true;
      parts.add(sound ?? run[i]);
      i = end;
    }
    return parts.join(' ');
  });
  return found ? result : '';
}
