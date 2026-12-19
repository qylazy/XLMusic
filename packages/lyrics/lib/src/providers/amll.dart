import 'dart:convert';

import 'package:xml/xml.dart';

import '../api.dart';
import '../match.dart' show searchMetadata;

/// The native API includes all aliases and avoids downloading unselected TTML.
/// https://amll.dev/reference/http-api/native
final class AmllProvider implements LyricProvider {
  const AmllProvider();

  static const _host = 'api.amll.dev';

  @override
  LyricSource get source => LyricSource.amll;

  @override
  Set<String> get hosts => const {_host};

  static Future<Map> _get(
    LyricHttp http,
    String endpoint,
    Map<String, String> params,
  ) async {
    final body = await http.request(
      Uri.https(_host, '/v1/lyrics/$endpoint', params),
      headers: const {
        'User-Agent': 'XLMusic/0.1',
        'Accept': 'application/json',
      },
    );
    try {
      if (jsonDecode(body) case {'status': 200, 'data': Map data}) return data;
    } on FormatException {
      throw const FormatException('AMLL DB 响应不是有效的 JSON');
    }
    throw const FormatException('AMLL DB 请求未成功');
  }

  static String _name(Object? names, String requested) {
    if (names is! List) return '';
    final key = requested.trim().toLowerCase();
    String? first;
    for (final value in names.whereType<String>()) {
      final name = value.trim();
      if (name.isEmpty) continue;
      if (name.toLowerCase() == key) return name;
      first ??= name;
    }
    return first ?? '';
  }

  static Set<String> _ids(Object? raw) {
    if (raw is! List) return const {};
    return raw
        .take(32)
        .whereType<String>()
        .where((id) => id.isNotEmpty && id.length <= 128)
        .toSet();
  }

  LyricCandidate? _candidate(
    Map item,
    LyricQuery query, {
    LyricPayload? payload,
  }) {
    final id = item['id'];
    final name = _name(item['musicNames'], query.title);
    if (id is! int || id <= 0 || name.isEmpty) return null;
    return LyricCandidate(
      source: source,
      id: id.toString(),
      title: name,
      artist: _name(item['artistNames'], searchMetadata(query).artist),
      album: _name(item['albumNames'], query.album),
      recordingIds: {
        LyricSource.netease: _ids(item['ncmMusicIds']),
        LyricSource.qq: _ids(item['qqMusicIds']),
      },
      payload: payload,
    );
  }

  Future<LyricCandidate?> _byRecording(LyricHttp http, LyricQuery query) async {
    final recording = query.recording;
    final parameter = switch (recording) {
      (source: LyricSource.netease, id: final id)
          when RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(id) =>
        'ncmMusicId',
      (source: LyricSource.qq, id: final id)
          when RegExp(r'^[A-Za-z0-9]{14}$').hasMatch(id) =>
        'qqMusicId',
      _ => null,
    };
    if (recording == null || parameter == null) return null;
    try {
      final item = await _get(http, 'get', {parameter: recording.id});
      final ids = _ids(
        item[parameter == 'ncmMusicId' ? 'ncmMusicIds' : 'qqMusicIds'],
      );
      if (!ids.contains(recording.id)) return null;
      final payload = _payload(item);
      return payload == null ? null : _candidate(item, query, payload: payload);
    } on Exception {
      // Some recordings are absent from the exact index. Continue with search.
      return null;
    }
  }

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    final title = query.title.trim();
    final artist = query.artist.trim();
    if (title.isEmpty || utf8.encode(query.keyword).length > 1024) {
      return const [];
    }
    if (await _byRecording(http, query) case final candidate?) {
      return [candidate];
    }
    final data = await _get(http, 'search', {
      if (query.freeform)
        'q': query.keyword
      else ...{
        'musicName': title,
        if (artist.isNotEmpty) 'artistName': artist,
      },
      'pageSize': '20',
    });
    final items = data['items'];
    if (items is! List) throw const FormatException('AMLL DB 搜索结果无效');
    final seen = <String>{};
    final candidates = <LyricCandidate>[];
    for (final item in items.take(20).whereType<Map>()) {
      // AMLL's LRC projection reports the end of the lyrics. The recording's
      // duration is unknown, so leave durationMs unset for the matching policy.
      final candidate = _candidate(item, query);
      if (candidate != null && seen.add(candidate.id)) {
        candidates.add(candidate);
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
    if (candidate.payload case final payload?) return payload;
    final data = await _get(http, 'get', {'id': candidate.id});
    if (data['id'] is! int || data['id'] != id) return null;
    return _payload(data);
  }

  static LyricPayload? _payload(Map data) {
    if (data['format'] != null && data['format'] != 'ttml') return null;
    final xml = data['lyrics'];
    if (xml is! String ||
        xml.isEmpty ||
        xml.length > 1024 * 1024 ||
        xml.contains('<!DOCTYPE')) {
      return null;
    }
    try {
      return _parseTtml(
        XmlDocument.parse(xml, validateAttributes: true).rootElement,
      );
    } on XmlException {
      return null;
    }
  }
}

String? _attribute(XmlElement element, String key) {
  for (final attr in element.attributes) {
    if (attr.name.local == key) return attr.value;
  }
  return null;
}

final _timePattern = RegExp(
  r'^\d{1,8}(?::\d{1,2}){0,2}(?:\.\d{1,9})?(?:ms|s)?$',
);

int? _milliseconds(String? input) {
  if (input == null || !_timePattern.hasMatch(input)) return null;
  if (input.endsWith('ms')) {
    if (input.contains(':')) return null;
    final ms = double.parse(input.substring(0, input.length - 2)).round();
    return ms < Duration.millisecondsPerDay ? ms : null;
  }
  final parts = input.replaceFirst('s', '').split(':');
  var seconds = double.parse(parts.first);
  for (final part in parts.skip(1)) {
    final value = double.parse(part);
    if (value >= 60) return null;
    seconds = 60 * seconds + value;
  }
  final ms = (seconds * 1000).round();
  return ms < Duration.millisecondsPerDay ? ms : null;
}

String _stamp(int ms) {
  final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
  final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  final fraction = (ms % 1000).toString().padLeft(3, '0');
  return '[$minutes:$seconds.$fraction]';
}

final _whitespace = RegExp(r'\s+');
final _indent = RegExp(r'[\r\n\t]');

String _clean(String text) => text.replaceAll(_whitespace, ' ').trim();

typedef _Range = ({int begin, int end});

/// Collect offsets in the normalized line, including spaces and punctuation
/// between spans. No elapsed time is assigned to untimed sung text.
final class _LineText {
  static final _sung = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);
  final _text = StringBuffer();
  final _starts = <({int offset, _Range range})>[];
  bool _space = false;
  bool _complete = true;

  void write(String raw, _Range? range) {
    if (raw.isEmpty) return;
    final piece = raw.replaceAll(_whitespace, ' ');
    final content = piece.trim();
    if (content.isEmpty) {
      if (!raw.contains(_indent)) _space = true;
      return;
    }
    if (_text.isNotEmpty && (_space || piece.startsWith(' '))) {
      _text.write(' ');
    }
    _space = piece.endsWith(' ');
    if (range == null) {
      if (_sung.hasMatch(content)) _complete = false;
    } else if (_starts.lastOrNull?.range != range) {
      _starts.add((offset: _starts.isEmpty ? 0 : _text.length, range: range));
    }
    _text.write(content);
  }

  String get text => _text.toString();

  List<LyricWord> words(String text, int begin, int? end) {
    if (!_complete || _starts.length < 2) return const [];
    final words = <LyricWord>[];
    var previousEnd = begin;
    for (final (i, part) in _starts.indexed) {
      final range = part.range;
      if (range.begin < previousEnd || (end != null && range.end > end)) {
        return const [];
      }
      final next = i + 1 < _starts.length ? _starts[i + 1].offset : text.length;
      words.add(
        LyricWord(
          text: text.substring(part.offset, next),
          startMs: range.begin,
          endMs: range.end,
        ),
      );
      previousEnd = range.end;
    }
    return words;
  }
}

final _languagePattern = RegExp(r'^[a-z]{2,8}(?:-[a-z0-9]{1,8}){0,3}$');

String? _languageTag(XmlElement element) {
  final tag = _attribute(element, 'lang')?.trim().toLowerCase();
  return tag != null && _languagePattern.hasMatch(tag) ? tag : null;
}

LyricPayload? _parseTtml(XmlElement root) {
  if (root.name.local != 'tt') return null;
  final body = root.childElements
      .where((e) => e.name.local == 'body')
      .firstOrNull;
  if (body == null) return null;
  final sidecars = <String, Map<String, String>>{};
  final romanizedSidecars = <String, String>{};
  for (final element in root.descendantElements) {
    if (element.name.local != 'text') continue;
    final key = _attribute(element, 'for');
    if (key == null) continue;
    final container = element.ancestors
        .whereType<XmlElement>()
        .where(
          (element) => const [
            'translation',
            'transliteration',
          ].contains(element.name.local),
        )
        .firstOrNull;
    final value = _clean(element.innerText);
    if (container == null || value.isEmpty) continue;
    if (container.name.local == 'transliteration') {
      romanizedSidecars[key] ??= value;
    } else {
      final language = _languageTag(element) ?? _languageTag(container) ?? '';
      (sidecars[key] ??= {})[language] ??= value;
    }
  }

  final original = <String>[];
  final translated = <String>[];
  final translations = <String, List<String>>{};
  final romanized = <String>[];
  final wordTimings = <int, List<LyricWord>>{};
  final seen = <int>{};
  for (final line in body.descendantElements.where(
    (e) => e.name.local == 'p',
  )) {
    if (_attribute(line, 'role') == 'x-bg') continue;
    var time = _milliseconds(_attribute(line, 'begin'));
    final text = _LineText();
    final inline = <String, String>{};
    String? romanization;

    void collect(XmlElement element, int depth, _Range? inherited) {
      if (depth > 24) return;
      for (final child in element.children) {
        if (child is XmlText || child is XmlCDATA) {
          text.write(child.value!, inherited);
        } else if (child is XmlElement) {
          final role = _attribute(child, 'role');
          final ruby = _attribute(child, 'ruby');
          if (role == 'x-roman') {
            final value = _clean(child.innerText);
            if (value.isNotEmpty) romanization ??= value;
            continue;
          }
          if (role == 'x-bg' || ruby == 'text' || ruby == 'textContainer') {
            continue;
          }
          if (role == 'x-translation') {
            final value = _clean(child.innerText);
            if (value.isNotEmpty) inline[_languageTag(child) ?? ''] ??= value;
            continue;
          }
          if (child.name.local == 'br') text.write(' ', null);
          final beginTag = _attribute(child, 'begin');
          final endTag = _attribute(child, 'end');
          var timing = inherited;
          if (beginTag != null || endTag != null) {
            final start = _milliseconds(beginTag);
            final end = _milliseconds(endTag);
            time ??= start;
            timing = start != null && end != null && end > start
                ? (begin: start, end: end)
                : null;
          }
          collect(child, depth + 1, timing);
        }
      }
    }

    collect(line, 0, null);
    final value = text.text;
    final start = time;
    if (start == null || value.isEmpty) continue;
    final stamp = _stamp(start);
    original.add('$stamp$value');
    // Simultaneous voices are merged by the LRC parser. A single voice's
    // word offsets cannot safely be used on that merged line.
    if (seen.add(start)) {
      final words = text.words(
        value,
        start,
        _milliseconds(_attribute(line, 'end')),
      );
      if (words.isNotEmpty) wordTimings[start] = words;
    } else {
      wordTimings.remove(start);
    }
    final key = _attribute(line, 'key');
    final alternatives = {...inline, ...?sidecars[key]};
    // Inline annotations take precedence for a language present in both forms.
    alternatives.addAll(inline);
    if (alternatives.values.firstOrNull case final alternative?) {
      translated.add('$stamp$alternative');
    }
    for (final entry in alternatives.entries) {
      if (entry.key.isNotEmpty &&
          (translations.containsKey(entry.key) || translations.length < 16)) {
        (translations[entry.key] ??= []).add('$stamp${entry.value}');
      }
    }
    if (romanization ?? romanizedSidecars[key] case final reading?) {
      romanized.add('$stamp$reading');
    }
  }
  return original.isEmpty
      ? null
      : LyricPayload(
          text: original.join('\n'),
          translation: translated.join('\n'),
          translations: {
            for (final entry in translations.entries)
              entry.key: entry.value.join('\n'),
          },
          romanization: romanized.join('\n'),
          wordTimings: wordTimings,
        );
}
