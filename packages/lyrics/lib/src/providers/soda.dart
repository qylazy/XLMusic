import 'dart:convert';

import '../api.dart';

/// Reads only the public search metadata and lyrics in Soda's track JSON.
final class SodaProvider implements LyricProvider {
  const SodaProvider();

  static const _catalog = 'api-vehicle.volcengine.com';
  static const _detail = 'beta-luna.douyin.com';
  static final _id = RegExp(r'^[1-9][0-9]{0,19}$');

  @override
  LyricSource get source => LyricSource.soda;

  @override
  Set<String> get hosts => const {_catalog, _detail};

  static Future<Object?> _get(LyricHttp http, Uri url) async {
    final body = await http.request(
      url,
      headers: const {
        'Accept': 'application/json',
        'User-Agent': 'XLMusic/0.1',
      },
    );
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const FormatException('汽水音乐响应不是有效的 JSON');
    }
  }

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    final keyword = query.keyword;
    if (query.title.trim().isEmpty || utf8.encode(keyword).length > 1024) {
      return const [];
    }
    final url = Uri.https(_catalog, '/v2/search/type', {
      'keyword': keyword,
      'search_type': 'music',
      'limit': '20',
      'real_offset': '0',
      'search_source': 'qishui',
      'aid': '386088',
    });
    final data = await _get(http, url);
    if (data case {'errno': 0, 'data': {'list': List rows}}) {
      final seen = <String>{};
      final results = <LyricCandidate>[];
      for (final row in rows.take(20)) {
        if (row
            case {
              'source': 'qishui',
              'item_id': String id,
              'title': String title,
              'author_info': {'name': String artist},
              'duration': num seconds,
            }
            when _id.hasMatch(id) &&
                title.trim().isNotEmpty &&
                artist.trim().isNotEmpty &&
                seconds >= 0.001 &&
                seconds < Duration.secondsPerDay &&
                seen.add(id)) {
          // collection_name can refer to a playlist, so do not infer an album.
          results.add(
            LyricCandidate(
              source: source,
              id: id,
              title: title.trim(),
              artist: artist.trim(),
              durationMs: (seconds * 1000).round(),
            ),
          );
        }
      }
      return results;
    }
    throw const FormatException('汽水音乐搜索响应无效');
  }

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async {
    if (candidate.source != source || !_id.hasMatch(candidate.id)) return null;
    final url = Uri.https(_detail, '/luna/h5/seo_track', {
      'track_id': candidate.id,
      'device_platform': 'web',
    });
    final data = await _get(http, url);
    if (data is! Map ||
        (data['status_code'] ?? 0) != 0 ||
        (data['status_info'] != null && data['status_info'] is! Map) ||
        (data['status_info']?['status_code'] ?? 0) != 0 ||
        data['seo_track'] is! Map) {
      throw const FormatException('汽水音乐详情响应无效');
    }
    final detail = data['seo_track'] as Map;
    final track = detail['track'];
    if (track is! Map ||
        track['id'] != candidate.id ||
        track['name'] is! String ||
        track['artists'] is! List ||
        track['duration'] is! int) {
      return null;
    }
    // Search reports seconds, while track details report milliseconds. Confirm
    // the recording again before using text from a different service host.
    final durationMs = track['duration'] as int;
    final artists = [
      for (final entry in track['artists'] as List)
        if (entry case {'name': String name} when name.trim().isNotEmpty)
          name.trim().toLowerCase(),
    ];
    final artist = candidate.artist.trim().toLowerCase();
    // The catalog can join multiple artists without spaces around the slash.
    final credit = artist.replaceAll(RegExp(r'\s*/\s*'), '/');
    if (durationMs <= 0 ||
        durationMs >= Duration.millisecondsPerDay ||
        (candidate.durationMs > 0 &&
            (candidate.durationMs - durationMs).abs() > 3000) ||
        candidate.title.trim().isEmpty ||
        (track['name'] as String).trim().toLowerCase() !=
            candidate.title.trim().toLowerCase() ||
        artist.isEmpty ||
        (!artists.contains(artist) && artists.join('/') != credit)) {
      return null;
    }
    final lyric = data['lyric'] ?? detail['lyric'];
    if (lyric is! Map) return null;
    final timings = <int, List<LyricWord>>{};
    final text = _asLrc(
      lyric['content'],
      durationMs,
      type: lyric['type'],
      timings: timings,
    );
    if (text.isEmpty) return null;
    final translations = lyric['translations'];
    return LyricPayload(
      text: text,
      wordTimings: Map.unmodifiable(timings),
      translation: translations is Map
          ? _asLrc(translations['cn'], durationMs)
          : '',
    );
  }

  static final _lrc = RegExp(
    r'^[ \t]*\[\d{1,4}:[0-5]\d(?:[.:]\d{1,3})?\][ \t]*\S',
    multiLine: true,
  );
  static final _line = RegExp(r'^\[(\d{1,8}),(\d{1,8})\](.+)$');
  static final _word = RegExp(r'<(-?\d{1,8}),(-?\d{1,8}),\d{1,3}>');

  static String _asLrc(
    Object? content,
    int durationMs, {
    Object? type,
    Map<int, List<LyricWord>>? timings,
  }) {
    const limit = 512 * 1024;
    if (content is! String ||
        content.length > limit ||
        utf8.encode(content).length > limit) {
      return '';
    }
    final format = type is String ? type.toLowerCase() : type;
    if (format != null && format != 'lrc' && format != 'krc') return '';
    final rows = LineSplitter.split(content).take(2001).toList();
    if (rows.length > 2000) return '';
    if (format != 'krc' && _lrc.hasMatch(content)) return content;
    if (format == 'lrc') return '';

    // Public, uncompressed KRC supplies absolute line times and optional
    // relative word tags. Keep the original millisecond line precision.
    final output = <String>[];
    final seen = <int>{};
    for (final row in rows) {
      if (row.length > 16384) continue;
      final match = _line.firstMatch(row.trim());
      if (match == null) continue;
      final ms = int.parse(match[1]!);
      if (ms > durationMs) continue;
      final body = match[3]!.trim();
      final text = body.replaceAll(_word, '').trim();
      if (text.isEmpty || text.contains('<') || text.contains('>')) continue;
      if (timings != null) {
        final length = int.parse(match[2]!);
        if (!seen.add(ms)) {
          // Simultaneous lines merge in the timeline. A single word sequence
          // would leave part of the rendered text without matching timings.
          timings.remove(ms);
        } else if (length > 0) {
          // Some final-line headers exceed the track length even though the
          // supplied words end in bounds. Validate the words against both.
          final limitMs = length.clamp(0, durationMs - ms);
          final words = _words(body, ms, limitMs);
          if (words.isNotEmpty) timings[ms] = words;
        }
      }
      final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
      final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
      final fraction = (ms % 1000).toString().padLeft(3, '0');
      output.add('[$minutes:$seconds.$fraction]$text');
    }
    return output.join('\n');
  }

  static List<LyricWord> _words(String body, int lineMs, int length) {
    const maxWords = 512;
    final tags = _word.allMatches(body).take(maxWords + 1).toList();
    if (tags.length < 2 || tags.length > maxWords || tags.first.start != 0) {
      return const [];
    }
    final words = <LyricWord>[];
    var previousEnd = 0;
    for (final (i, tag) in tags.indexed) {
      // KRC stores an offset from the start of the line and a duration.
      // Preserve rests between words rather than stretching to the next tag.
      final start = int.parse(tag[1]!);
      final end = start + int.parse(tag[2]!);
      if (start < previousEnd || end <= start || end > length) return const [];
      final next = i + 1 < tags.length ? tags[i + 1].start : body.length;
      final part = body.substring(tag.end, next);
      if (part.trim().isEmpty) return const [];
      words.add(
        LyricWord(
          text: i == 0 ? part.trimLeft() : part,
          startMs: lineMs + start,
          endMs: lineMs + end,
        ),
      );
      previousEnd = end;
    }
    return List.unmodifiable(words);
  }
}
