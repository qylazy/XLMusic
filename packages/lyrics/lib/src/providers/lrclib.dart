import 'dart:convert';

import '../api.dart';

/// LRCLIB's stable v1 search already includes the lyrics for each record.
/// https://lrclib.net/docs
final class LrclibProvider implements LyricProvider {
  const LrclibProvider();

  static const _host = 'lrclib.net';
  static final _timed = RegExp(
    r'^[ \t]*\[\d{1,4}:[0-5]\d(?:[.:]\d{1,3})?\][ \t]*\S',
    multiLine: true,
  );

  @override
  LyricSource get source => LyricSource.lrclib;

  @override
  Set<String> get hosts => const {_host};

  static Future<Object?> _get(LyricHttp http, Uri url) async {
    final body = await http.request(
      url,
      headers: const {
        'User-Agent': 'XLMusic/0.1',
        'Accept': 'application/json',
      },
    );
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const FormatException('LRCLIB 响应不是有效的 JSON');
    }
  }

  static LyricPayload? _payload(Map row) {
    if (row['instrumental'] == true) {
      return const LyricPayload(instrumental: true);
    }
    final lrc = row['syncedLyrics'];
    if (lrc is String && _timed.hasMatch(lrc.trim())) {
      return LyricPayload(text: lrc.trim());
    }
    final plain = row['plainLyrics'];
    if (plain is String && plain.trim().isNotEmpty) {
      return LyricPayload(text: plain.trim());
    }
    return null;
  }

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    final title = query.title.trim();
    final artist = query.artist.trim();
    if (title.isEmpty || utf8.encode(query.keyword).length > 1024) {
      return const [];
    }
    final rows = await _get(
      http,
      Uri.https(_host, '/api/search', {
        if (query.freeform)
          'q': query.keyword
        else ...{
          'track_name': title,
          if (artist.isNotEmpty) 'artist_name': artist,
        },
      }),
    );
    if (rows is! List) throw const FormatException('LRCLIB 搜索结果无效');
    final seen = <int>{};
    final candidates = <LyricCandidate>[];
    for (final row in rows.take(20)) {
      if (row
          case {
            'id': int id,
            'trackName': String name,
            'artistName': String artistName,
          }
          when id > 0 && name.trim().isNotEmpty) {
        final payload = _payload(row);
        if (payload == null || !seen.add(id)) continue;
        final seconds = row['duration'];
        final album = row['albumName'];
        candidates.add(
          LyricCandidate(
            source: source,
            id: id.toString(),
            title: name.trim(),
            artist: artistName.trim(),
            album: album is String ? album.trim() : '',
            durationMs: seconds is num && seconds > 0 && seconds < 86400
                ? (seconds * 1000).round()
                : 0,
            payload: payload,
          ),
        );
      }
    }
    return candidates;
  }

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async {
    final id = int.tryParse(candidate.id);
    if (candidate.source != source ||
        id == null ||
        id <= 0 ||
        '$id' != candidate.id) {
      return null;
    }
    if (candidate.payload != null) return candidate.payload;
    final row = await _get(http, Uri.https(_host, '/api/get/$id'));
    if (row is! Map || row['id'] is! int || row['id'] != id) return null;
    return _payload(row);
  }
}
