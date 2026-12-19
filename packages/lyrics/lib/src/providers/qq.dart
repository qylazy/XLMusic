import 'dart:convert';

import '../api.dart';
import '../karaoke.dart';
import 'qq_qrc.dart';

/// QQ's anonymous catalog. Search prefers the desktop search API and falls
/// back to the public search endpoint; fetch upgrades to encrypted QRC word
/// lyrics when a numeric song ID is available and otherwise uses line LRC.
final class QqProvider implements LyricProvider {
  const QqProvider();

  static const _legacyHost = 'c.y.qq.com';
  static const _musicHost = 'u.y.qq.com';
  static final _mid = RegExp(r'^[A-Za-z0-9]{14}$');
  static final _songId = RegExp(r'^[1-9][0-9]{0,19}$');
  static const _desktopTimeout = Duration(milliseconds: 1200);
  static const _qrcTimeout = Duration(milliseconds: 2500);
  static const _legacyHeaders = {
    'Referer': 'https://y.qq.com/',
    'User-Agent': 'XLMusic/0.1',
    'Accept': 'application/json',
  };
  static const _musicHeaders = {
    'Referer': 'https://y.qq.com/',
    'User-Agent': 'XLMusic/0.1',
    'Accept': 'application/json',
    'Content-Type': 'application/json',
  };

  @override
  LyricSource get source => LyricSource.qq;
  @override
  Set<String> get hosts => const {_legacyHost, _musicHost};

  static Object? _decode(String raw) {
    try {
      return jsonDecode(raw);
    } on FormatException {
      throw const FormatException('QQ 音乐响应不是有效的 JSON');
    }
  }

  static Future<Map<String, dynamic>> _legacyGet(
    LyricHttp http,
    String path,
    Map<String, String> params,
  ) async {
    final raw = await http.request(
      Uri.https(_legacyHost, path, {...params, 'format': 'json'}),
      headers: _legacyHeaders,
    );
    // This endpoint can label JSON as text/html. Never evaluate JSONP.
    final json = _decode(raw);
    if (json is! Map<String, dynamic> ||
        json['code'] != 0 ||
        (json.containsKey('retcode') && json['retcode'] != 0) ||
        (json.containsKey('subcode') && json['subcode'] != 0)) {
      throw const FormatException('QQ 音乐请求未成功');
    }
    return json;
  }

  static Future<Map<String, dynamic>> _musicu(
    LyricHttp http,
    Map<String, Object?> request,
    Duration timeout,
  ) async {
    final raw = await http
        .request(
          Uri.https(_musicHost, '/cgi-bin/musicu.fcg'),
          body: jsonEncode({
            'comm': {'ct': 19, 'cv': 2111},
            'req_1': request,
          }),
          headers: _musicHeaders,
        )
        .timeout(timeout);
    final json = _decode(raw);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('QQ 音乐响应格式异常');
    }
    return json;
  }

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    if (query.title.trim().isEmpty ||
        utf8.encode(query.keyword).length > 1024) {
      return const [];
    }
    final first = <LyricCandidate>[];
    var modernWorked = false;
    var usedLegacy = false;
    try {
      first.addAll(await _modernSearch(http, query, 1));
      modernWorked = true;
    } catch (_) {
      // The legacy endpoint remains available when the desktop API is
      // throttled, geoblocked, or unexpectedly shaped.
    }
    if (!modernWorked || first.isEmpty) {
      try {
        final legacy = await _legacySearch(http, query, 1);
        if (first.isEmpty) {
          first.addAll(legacy);
        }
        usedLegacy = true;
      } catch (_) {
        if (!modernWorked) rethrow;
        if (first.isEmpty) rethrow;
      }
    }
    if (first.length >= 30 && !first.any((row) => _compatible(query, row))) {
      try {
        final second = usedLegacy
            ? await _legacySearch(http, query, 2)
            : await _modernSearch(http, query, 2);
        final seen = {for (final row in first) row.id};
        for (final row in second) {
          if (seen.add(row.id)) first.add(row);
        }
      } catch (_) {
        // The first page remains usable if page two is unavailable.
      }
    }
    return first;
  }

  static Future<List<LyricCandidate>> _modernSearch(
    LyricHttp http,
    LyricQuery query,
    int page,
  ) async {
    final json = await _musicu(http, {
      'module': 'music.search.SearchCgiService',
      'method': 'DoSearchForQQMusicDesktop',
      'param': {
        'num_per_page': 30,
        'page_num': page,
        'query': query.keyword,
        'search_type': 0,
      },
    }, _desktopTimeout);
    if (json['code'] != 0) throw const FormatException('QQ 音乐请求未成功');
    final req = json['req_1'];
    if (req is! Map || req['code'] != 0) {
      throw const FormatException('QQ 音乐搜索响应无效');
    }
    final data = req['data'];
    final body = data is Map ? data['body'] : null;
    final song = body is Map ? body['song'] : null;
    final rows = song is Map ? song['list'] : null;
    if (rows is! List) throw const FormatException('QQ 音乐歌曲列表格式异常');
    return _parseSongs(rows, requireSongId: true);
  }

  static Future<List<LyricCandidate>> _legacySearch(
    LyricHttp http,
    LyricQuery query,
    int page,
  ) async {
    final response = await _legacyGet(http, '/soso/fcgi-bin/client_search_cp', {
      'w': query.keyword,
      'p': '$page',
      'n': '30',
    });
    final data = response['data'];
    final song = data is Map ? data['song'] : null;
    final rows = song is Map ? song['list'] : null;
    if (rows is! List) throw const FormatException('QQ 音乐歌曲列表格式异常');
    return _parseSongs(rows, requireSongId: false);
  }

  static bool _compatible(LyricQuery query, LyricCandidate candidate) {
    final wanted = query.title.trim().toLowerCase();
    return wanted.isNotEmpty && candidate.title.trim().toLowerCase() == wanted;
  }

  static String? _id(Object? value) {
    if (value is int && value > 0) return '$value';
    if (value is String) {
      final text = value.trim();
      if (_songId.hasMatch(text)) return text;
    }
    return null;
  }

  static List<LyricCandidate> _parseSongs(
    List rows, {
    required bool requireSongId,
  }) {
    final seen = <String>{};
    final candidates = <LyricCandidate>[];
    for (final song in rows.whereType<Map>()) {
      final id = song['songmid'] ?? song['mid'];
      final title = song['songname'] ?? song['title'] ?? song['name'];
      if (id is! String ||
          !_mid.hasMatch(id) ||
          title is! String ||
          title.trim().isEmpty ||
          !seen.add(id)) {
        continue;
      }
      final songId = _id(song['songid'] ?? song['songID'] ?? song['id']);
      if (requireSongId && songId == null) continue;
      final singers = song['singer'];
      final names = <String>[];
      if (singers is List) {
        for (final singer in singers) {
          if (singer case {'name': String name} when name.trim().isNotEmpty) {
            names.add(_entities(name.trim()));
          }
        }
      }
      final seconds = song['interval'];
      final duration = seconds is num && seconds > 0 && seconds < 86400
          ? (seconds * 1000).round()
          : 0;
      final album = switch (song) {
        {'albumname': String album} ||
        {'album': {'name': String album}} => _entities(album.trim()),
        _ => '',
      };
      final extra = <String, String>{
        'songid': ?songId,
        if (names.isNotEmpty) 'singers': names.join('/'),
      };
      candidates.add(
        LyricCandidate(
          source: LyricSource.qq,
          id: id,
          title: _entities(title.trim()),
          artist: names.join(' / '),
          album: album,
          durationMs: duration,
          extra: extra,
        ),
      );
      if (candidates.length == 30) break;
    }
    return candidates;
  }

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async {
    if (candidate.source != source || !_mid.hasMatch(candidate.id)) return null;
    final songId = int.tryParse(candidate.extra['songid'] ?? '');
    if (songId != null && songId > 0) {
      try {
        final payload = await _fetchQrc(http, candidate, songId);
        if (payload != null) return payload;
      } catch (_) {
        // A missing or changed QRC response must never hide the line route.
      }
    }
    return _fetchLegacy(http, candidate);
  }

  Future<LyricPayload?> _fetchQrc(
    LyricHttp http,
    LyricCandidate candidate,
    int songId,
  ) async {
    final singers =
        candidate.extra['singers'] ?? candidate.artist.replaceAll(' / ', '/');
    final json = await _musicu(http, {
      'module': 'music.musichallSong.PlayLyricInfo',
      'method': 'GetPlayLyricInfo',
      'param': {
        'songID': songId,
        'songName': base64Encode(utf8.encode(candidate.title)),
        'singerName': base64Encode(utf8.encode(singers)),
        'albumName': base64Encode(utf8.encode(candidate.album)),
        'interval': candidate.durationMs <= 0
            ? 0
            : candidate.durationMs ~/ 1000,
        'crypt': 1,
        'qrc': 1,
        'trans': 1,
        'roma': 0,
        'type': 0,
        'lrc_t': 0,
        'qrc_t': 0,
        'trans_t': 0,
      },
    }, _qrcTimeout);
    if (json['code'] != 0) return null;
    final req = json['req_1'];
    if (req is! Map || req['code'] != 0) return null;
    final data = req['data'];
    if (data is! Map) return null;
    final encrypted = data['lyric'];
    if (encrypted is! String) return null;
    final decoded = QqQrcDecoder.decode(encrypted.trim());
    if (decoded == null) return null;
    final lines = QqQrcParser.parse(decoded);
    if (lines.isEmpty) return null;
    final payload = karaokePayload(lines);
    if (payload == null ||
        payload.wordTimings.isEmpty ||
        !payload.wordTimings.values.any((words) => words.length >= 2)) {
      return null;
    }
    var translation = '';
    final encryptedTranslation = data['trans'];
    if (encryptedTranslation is String &&
        encryptedTranslation.trim().isNotEmpty) {
      final decodedTranslation = QqQrcDecoder.decode(
        encryptedTranslation.trim(),
      );
      if (decodedTranslation != null) {
        translation = _translationLrc(decodedTranslation);
      }
    }
    return LyricPayload(
      text: payload.text,
      translation: translation,
      wordTimings: payload.wordTimings,
    );
  }

  static final _lrcTimestamp = RegExp(r'\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]');

  static String _translationLrc(String decoded) {
    final value = decoded.trim();
    if (value.isEmpty) return '';
    if (_lrcTimestamp.hasMatch(value) &&
        !RegExp(r'\[\d+,\d+\]').hasMatch(value)) {
      return _entities(value);
    }
    return QqQrcParser.textLrc(value) ?? '';
  }

  Future<LyricPayload?> _fetchLegacy(
    LyricHttp http,
    LyricCandidate candidate,
  ) async {
    final response = await _legacyGet(
      http,
      '/lyric/fcgi-bin/fcg_query_lyric_new.fcg',
      {'songmid': candidate.id, 'nobase64': '1'},
    );
    final original = _lyrics(response['lyric']);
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
    if (compact.isEmpty || compact == '暂无歌词' || compact == '//') return null;
    return LyricPayload(
      text: original,
      translation: _lyrics(response['trans']),
    );
  }

  static String _lyrics(Object? value) {
    if (value is! String || value.trim().isEmpty) return '';
    var text = value.trim();
    // Some responses still wrap LRC in Base64 despite nobase64=1.
    if (!text.contains('[') &&
        RegExp(r'^[A-Za-z0-9+/]{8,}={0,2}$').hasMatch(text)) {
      try {
        final decoded = utf8.decode(base64Decode(text));
        if (decoded.contains('[') || decoded.contains('\n')) {
          text = decoded.trim();
        }
      } on FormatException {
        // An ordinary untagged word can also look like Base64.
      }
    }
    return _entities(text);
  }

  static final _entity = RegExp(
    r'&(?:#\d{1,7}|#x[0-9A-Fa-f]{1,6}|amp|lt|gt|quot|apos);',
  );

  static String _entities(String value) => value.replaceAllMapped(_entity, (
    match,
  ) {
    final entity = match[0]!;
    final named = const {
      '&amp;': '&',
      '&lt;': '<',
      '&gt;': '>',
      '&apos;': "'",
      '&quot;': '"',
    }[entity];
    if (named != null) return named;
    final hex = entity.startsWith('&#x');
    final point = int.parse(
      entity.substring(hex ? 3 : 2, entity.length - 1),
      radix: hex ? 16 : 10,
    );
    if (point < 32 || point > 0x10ffff || point >= 0xd800 && point <= 0xdfff) {
      return entity;
    }
    return String.fromCharCode(point);
  });
}
