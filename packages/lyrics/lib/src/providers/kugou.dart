import 'dart:convert';

import '../api.dart';
import '../karaoke.dart';
import 'kugou_krc.dart';

/// Anonymous KRC/LRC catalog. The per-result lookup key stays with the
/// candidate and is never persisted.
final class KugouProvider implements LyricProvider {
  const KugouProvider();

  static const _host = 'lyrics.kugou.com';
  static final _id = RegExp(r'^[1-9][0-9]{0,19}$');
  static final _key = RegExp(r'^[a-zA-Z0-9]{1,128}$');
  static final _timed = RegExp(
    r'^[ \t]*\[\d{1,4}:[0-5]\d(?:[.:]\d{1,3})?\][ \t]*\S',
    multiLine: true,
  );
  static const _headers = {
    'Accept': 'application/json',
    'User-Agent': 'Mozilla/5.0 ZhuoMianGeCi/1.0',
    'Referer': 'https://www.kugou.com/',
  };

  @override
  LyricSource get source => LyricSource.kugou;

  @override
  Set<String> get hosts => const {_host};

  static Future<Map<String, dynamic>> _get(LyricHttp http, Uri url) async {
    final body = await http.request(url, headers: _headers);
    try {
      final data = jsonDecode(body);
      if (data is Map<String, dynamic> && data['status'] == 200) return data;
    } on FormatException {
      // Decoder diagnostics can contain the access key or raw lyric fragments.
      throw const FormatException('酷狗音乐响应不是有效的 JSON');
    }
    throw const FormatException('酷狗音乐请求未成功');
  }

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    final title = query.title.trim();
    final artist = query.artist.trim();
    if (title.isEmpty) return const [];
    final validDuration =
        query.durationMs > 0 && query.durationMs < Duration.millisecondsPerDay;
    // Automatic recording selection needs duration; a user-edited freeform
    // search deliberately has no duration and the API supports it.
    if (!query.freeform && !validDuration) return const [];
    // This API parses the left side of the dash as the singer.
    final keyword = query.freeform
        ? title
        : artist.isEmpty
        ? title
        : '$artist - $title';
    if (utf8.encode(keyword).length > 1024) return const [];
    final url = Uri.https(_host, '/search', {
      'keyword': keyword,
      'client': 'pc',
      'ver': '1',
      'man': 'yes',
      if (validDuration) 'duration': query.durationMs.toString(),
    });
    final data = await _get(http, url);
    final rows = data['candidates'];
    if (rows is! List) {
      throw const FormatException('酷狗歌词搜索响应无效');
    }
    final seen = <String>{};
    final results = <LyricCandidate>[];
    for (final row in rows.take(20)) {
      if (row
          case {
            'id': String id,
            'accesskey': String key,
            'song': String song,
            'singer': String singer,
            'duration': int duration,
          }
          when _id.hasMatch(id) &&
              _key.hasMatch(key) &&
              song.trim().isNotEmpty &&
              singer.trim().isNotEmpty &&
              duration > 0 &&
              duration < Duration.millisecondsPerDay &&
              seen.add(id)) {
        results.add(
          LyricCandidate(
            source: source,
            id: id,
            title: song.trim(),
            artist: singer.trim(),
            durationMs: duration,
            extra: {'accesskey': key},
          ),
        );
      }
    }
    return results;
  }

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async {
    final key = candidate.extra['accesskey'] ?? '';
    if (candidate.source != source ||
        !_id.hasMatch(candidate.id) ||
        !_key.hasMatch(key)) {
      return null;
    }
    try {
      final data = await _download(http, candidate, key, 'krc');
      if (data != null) {
        final payload = _krcPayload(data);
        if (payload != null) return payload;
      }
    } catch (_) {
      // Some catalog records expose only line-synchronized LRC. Keep those
      // usable through the explicit fallback below.
    }
    final data = await _download(http, candidate, key, 'lrc');
    if (data == null) return null;
    return _lrcPayload(data);
  }

  static Future<Map<String, dynamic>?> _download(
    LyricHttp http,
    LyricCandidate candidate,
    String key,
    String format,
  ) async {
    final url = Uri.https(_host, '/download', {
      'id': candidate.id,
      'accesskey': key,
      'fmt': format,
      'charset': 'utf8',
      'client': 'pc',
      'ver': '1',
    });
    final data = await _get(http, url);
    if (data.containsKey('id') && data['id'] != candidate.id) return null;
    if (data.containsKey('fmt') && data['fmt'] != format) return null;
    final charset = data['charset'];
    if (charset is String && charset.isNotEmpty && charset != 'utf8') {
      return null;
    }
    return data;
  }

  static LyricPayload? _krcPayload(Map<String, dynamic> data) {
    final content = data['content'];
    const limit = 2 * 1024 * 1024;
    if (content is! String ||
        content.isEmpty ||
        content.length > (limit + 2) ~/ 3 * 4) {
      return null;
    }
    final text = KugouKrcDecoder.decode(content);
    if (text == null) return null;
    final lines = KugouKrcParser.parse(text);
    if (lines.isEmpty) return null;
    return karaokePayload(lines);
  }

  static LyricPayload? _lrcPayload(Map<String, dynamic> data) {
    final content = data['content'];
    const limit = 512 * 1024;
    if (content is! String ||
        content.isEmpty ||
        content.length > (limit + 2) ~/ 3 * 4) {
      return null;
    }
    try {
      final bytes = base64.decode(content);
      if (bytes.length > limit) return null;
      final text = utf8.decode(bytes);
      return _timed.hasMatch(text) ? LyricPayload(text: text) : null;
    } on FormatException {
      throw const FormatException('酷狗歌词编码无效');
    }
  }
}
