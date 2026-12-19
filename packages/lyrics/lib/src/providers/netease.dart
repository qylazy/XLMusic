import 'dart:convert';

import '../api.dart';
import '../timeline.dart';

/// Anonymous catalog and lyrics. No playback URLs or user session.
final class NeteaseProvider implements LyricProvider {
  const NeteaseProvider();

  static const _host = 'music.163.com';
  static final _decimalId = RegExp(r'^[1-9][0-9]{0,18}$');

  @override
  LyricSource get source => LyricSource.netease;
  @override
  Set<String> get hosts => const {_host};

  static bool _validId(String id) =>
      _decimalId.hasMatch(id) && int.tryParse(id) != null;

  static Future<Map<String, dynamic>> _get(
    LyricHttp http,
    String path,
    Map<String, String> params,
  ) async {
    final raw = await http.request(
      Uri.https(_host, path, params),
      headers: const {
        'Referer': 'https://music.163.com/',
        'User-Agent': 'XLMusic/0.1',
        'Accept': 'application/json',
      },
    );
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      // Never forward a parse error containing fragments of the response body.
      throw const FormatException('网易云音乐响应不是有效的 JSON');
    }
    if (json is! Map<String, dynamic> || json['code'] != 200) {
      throw const FormatException('网易云音乐请求未成功');
    }
    return json;
  }

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    if (query.title.trim().isEmpty ||
        utf8.encode(query.keyword).length > 1024) {
      return const [];
    }
    if (query.recording case (source: LyricSource.netease, id: final id)
        when _validId(id)) {
      return [
        LyricCandidate(
          source: source,
          id: id,
          title: query.title,
          artist: query.artist,
          album: query.album,
          durationMs: query.durationMs,
        ),
      ];
    }
    final response = await _get(http, '/api/cloudsearch/pc', {
      's': query.keyword,
      'type': '1',
      'limit': '12',
    });
    final result = response['result'];
    if (result is! Map) throw const FormatException('网易云音乐缺少搜索结果');
    final songs = result['songs'];
    if (songs == null && result['songCount'] == 0) return const [];
    if (songs is! List) throw const FormatException('网易云音乐歌曲列表格式异常');

    final seen = <String>{};
    final candidates = <LyricCandidate>[];
    for (final song in songs.whereType<Map>()) {
      final id = song['id'].toString();
      final title = song['name'];
      if (!_validId(id) ||
          title is! String ||
          title.trim().isEmpty ||
          !seen.add(id)) {
        continue;
      }
      final artists = song['ar'] ?? song['artists'];
      final album = song['al'] ?? song['album'];
      final ms = song['dt'] ?? song['duration'];
      candidates.add(
        LyricCandidate(
          source: source,
          id: id,
          title: title.trim(),
          artist: [
            if (artists is List)
              for (final artist in artists)
                if (artist case {'name': String name}
                    when name.trim().isNotEmpty)
                  name.trim(),
          ].join(' / '),
          album: switch (album) {
            {'name': String name} => name.trim(),
            _ => '',
          },
          durationMs: ms is int && ms > 0 && ms < Duration.millisecondsPerDay
              ? ms
              : 0,
        ),
      );
      if (candidates.length == 12) break;
    }
    return candidates;
  }

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async {
    if (candidate.source != source || !_validId(candidate.id)) return null;
    // A single public response supplies both the plain LRC and optional YRC.
    final response = await _get(http, '/api/song/lyric/v1', {
      'id': candidate.id,
      'lv': '-1',
      'tv': '-1',
      'rv': '-1',
      'yv': '-1',
    });
    if (response['uncollected'] == true) return null;
    final original = _lyrics(response['lrc']);
    final compact = original.replaceAll(
      RegExp(r'\[[^\[\]\r\n]{0,128}\]|[\s，,。！!]'),
      '',
    );
    if (const {
      '纯音乐请欣赏',
      '此歌曲为没有填词的纯音乐请欣赏',
      '此歌曲为没有填词的纯音乐请您欣赏',
      'instrumental',
    }.contains(compact.toLowerCase())) {
      return const LyricPayload(instrumental: true);
    }
    if (response['nolyric'] == true) return null;
    final translation = _lyrics(response['tlyric']);
    final roman = _lyrics(response['romalrc']);
    final timedRoman = _lyrics(response['yromalrc']);
    final timed = _wordLyrics(
      _lyrics(response['yrc']),
      _lyrics(response['ytlrc']),
      original,
      translation,
      timedRoman.isEmpty ? roman : timedRoman,
      candidate.durationMs,
    );
    if (timed != null) return timed;
    if (compact.isEmpty || compact == '暂无歌词') return null;
    return LyricPayload(
      text: original,
      translation: translation,
      romanization: roman,
    );
  }

  static String _lyrics(Object? value) => switch (value) {
    {'lyric': String text} => text.trim(),
    _ => '',
  };
}

final _row = RegExp(r'^\[(\d{1,8}),(\d{1,8})\](.*)$');
final _tag = RegExp(r'\((\d{1,8}),(\d{1,8}),\d{1,4}\)');
final _punctuation = RegExp(r'[\s\p{P}]', unicode: true);
final _brokenTag = RegExp(r'\([+-]?\d+,');

/// YRC word starts are absolute milliseconds, not offsets within the line.
/// Reject a damaged row as a unit rather than making up missing time ranges.
List<LyricWord>? _words(String body, int start, int end) {
  final tags = _tag.allMatches(body).take(257).toList();
  if (tags.isEmpty || tags.length > 256 || tags.first.start != 0) return null;
  final words = <LyricWord>[];
  for (final (index, tag) in tags.indexed) {
    final next = index + 1 < tags.length ? tags[index + 1].start : body.length;
    var text = body.substring(tag.end, next);
    if (index == 0) text = text.trimLeft();
    if (_brokenTag.hasMatch(text)) return null;
    final from = int.parse(tag[1]!);
    final to = from + int.parse(tag[2]!);
    if (from < (words.lastOrNull?.endMs ?? start) || to > end) return null;
    if (to == from || text.trim().isEmpty) {
      // Some records have zero-duration punctuation after a sung word.
      if (words.isEmpty || text.replaceAll(_punctuation, '').isNotEmpty) {
        return null;
      }
      final last = words.removeLast();
      words.add(
        LyricWord(
          text: last.text + text,
          startMs: last.startMs,
          endMs: last.endMs,
        ),
      );
    } else {
      words.add(LyricWord(text: text, startMs: from, endMs: to));
    }
  }
  return words;
}

String _stamp(int ms) {
  final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
  final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  final fraction = (ms % 1000).toString().padLeft(3, '0');
  return '[$minutes:$seconds.$fraction]';
}

LyricPayload? _wordLyrics(
  String source,
  String translated,
  String original,
  String translation,
  String romanization,
  int durationMs,
) {
  const limit = 512 * 1024;
  if (source.isEmpty ||
      source.length > limit ||
      utf8.encode(source).length > limit) {
    return null;
  }
  final timed = <int, List<LyricWord>>{};
  final text = StringBuffer();
  var count = 0;
  for (final line in LineSplitter.split(source)) {
    if (++count > 4096 || line.length > 16384) return null;
    // JSON rows in the YRC header are credits, not sung text.
    final match = _row.firstMatch(line.trim());
    if (match == null) continue;
    final start = int.parse(match[1]!);
    final end = start + int.parse(match[2]!);
    if (end <= start ||
        end >= Duration.millisecondsPerDay ||
        (durationMs > 0 && end > durationMs + 1000)) {
      continue;
    }
    final words = _words(match[3]!.trim(), start, end);
    if (words == null || words.isEmpty) continue;
    if (timed.containsKey(start)) return null;
    timed[start] = words;
    text.writeln(_stamp(start) + words.map((w) => w.text).join());
  }
  if (timed.isEmpty) return null;
  final rich = LyricPayload(
    text: text.toString().trimRight(),
    translation: translated.isEmpty ? translation : translated,
    romanization: romanization,
    wordTimings: timed,
  );
  final base = LyricTimeline.parse(
    LyricPayload(text: original, translation: translation),
  );
  if (!base.synced) return rich;

  // The service edits YRC and LRC independently. Only substitute a matching
  // phrase at a nearby time. Preserve missing rows, translations, and repeats.
  final precise = LyricTimeline.parse(rich, durationMs: durationMs);
  final rows = <String>[];
  final translations = <String>[];
  final verified = <int, List<LyricWord>>{};
  String key(String s) => s.toLowerCase().replaceAll(_punctuation, '');
  final keys = [for (final line in precise.lines) key(line.text)];
  var previous = -1;
  for (final (i, line) in base.lines.indexed) {
    final index = precise.activeIndex(Duration(milliseconds: line.timeMs));
    final next = i + 1 < base.lines.length
        ? base.lines[i + 1].timeMs
        : Duration.millisecondsPerDay;
    var chosen = line;
    var nearest = 1501;
    final target = key(line.text);
    for (final j in [index, index + 1]) {
      if (j < 0 || j >= precise.lines.length) continue;
      final row = precise.lines[j];
      final gap = (row.timeMs - line.timeMs).abs();
      if (row.words.isNotEmpty &&
          gap < nearest &&
          row.timeMs > previous &&
          row.timeMs < next &&
          target.isNotEmpty &&
          keys[j] == target) {
        chosen = row;
        nearest = gap;
      }
    }
    if (!identical(chosen, line)) {
      verified[chosen.timeMs] = chosen.words;
    }
    previous = chosen.timeMs;
    final stamp = _stamp(chosen.timeMs);
    // Simultaneous voices are grouped with newlines by LyricTimeline.
    // Re-stamp each one so a later parse will preserve the whole group.
    for (final voice in chosen.text.split('\n')) {
      rows.add(stamp + voice);
    }
    final alt = translated.isEmpty || chosen.translation.isEmpty
        ? line.translation
        : chosen.translation;
    if (alt.isNotEmpty) {
      for (final voice in alt.split('\n')) {
        translations.add(stamp + voice);
      }
    }
  }
  return verified.isEmpty
      ? null
      : LyricPayload(
          text: rows.join('\n'),
          translation: translations.join('\n'),
          romanization: romanization,
          wordTimings: verified,
        );
}
