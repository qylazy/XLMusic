import 'dart:math' as math;

import 'api.dart';

/// This is a deterministic evidence score, not a probability.
final class LyricMatch {
  const LyricMatch({
    required this.candidate,
    required this.score,
    required this.eligible,
    required this.reason,
    this.sameSong = false,
    this.checkVersionHeader = true,
  });
  final LyricCandidate candidate;
  final int score;
  final bool eligible;

  /// The title, lead artist and version agree. Timing or album evidence can
  /// still be too weak to mark this recording as [eligible].
  final bool sameSong;
  final String reason;
  final bool checkVersionHeader;
}

String _foldWidth(String input) => String.fromCharCodes(
  input.runes.map(
    (rune) => rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune,
  ),
).trim();
String _fold(String input) => _foldWidth(input).toLowerCase();
final _spaces = RegExp(r'[\s\p{P}\u200B-\u200D\uFEFF]', unicode: true);
String _key(String s) => _fold(s).replaceAll(_spaces, '');
final _feat = RegExp(
  r'(?:[\[(【]\s*|\b)(?:featuring|feat|ft)\.?\s+(.+?)[\])】]?$',
  caseSensitive: false,
);
final _artistSplit = RegExp(
  r'[、;,]| / | & |\s+(?:feat(?:uring)?\.?|ft\.?|x)\s+',
  caseSensitive: false,
);
final _suffix = RegExp(r'(?:\s*[(\[【]([^()\[\]【】]+)[)\]】]|\s+[-–—]\s+(.+))$');
final _versions = RegExp(
  r'\b(live|acoustic|remix|mix|remaster(?:ed)?|instrumental|karaoke|demo|cover|dj|edit|version|ver|extended|sped up|slowed|unplugged|reverb|mono|stereo)\b'
  r'|现场|演唱会|翻唱|伴奏|纯音乐|重制|重录|混音|变速|加速|慢速|降调|升调|清唱|不插电|粤语|国语|日语|韩语|英文版|中文版|合唱版|独唱版|原唱版|钢琴版|吉他版|抒情版|完整版|电音版|片段',
);
final _eastAsian = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]');
final _aliasWords = RegExp(r"^[a-z][a-z0-9 .,!?'’&:+/–-]{1,63}$");
final _recordingDetail = RegExp(
  r'\b(part|pt|take|alternate|session|reprise|intro|outro|interlude)\b',
);
final _unknown = {
  'unknown',
  'unknownartist',
  'variousartists',
  '未知',
  '未知艺术家',
  '未知歌手',
  '群星',
};
const _artistAliases = {
  'gem邓紫棋': '邓紫棋',
  'gem鄧紫棋': '邓紫棋',
  '鄧紫棋': '邓紫棋',
  '山田凉介': '山田涼介',
  'ryosukeyamada': '山田涼介',
  'jeonghan': '净汉',
  '정한': '净汉',
  '윤정한': '净汉',
  '淨漢': '净汉',
  '尹净汉': '净汉',
  '尹淨漢': '净汉',
};

String _artistKey(String name) {
  final key = _key(name);
  return _artistAliases[key] ?? key;
}

String _versionKey(String detail) => switch (_key(detail)) {
  'live' || 'live版' || '现场' || '现场版' => 'live',
  'instrumental' || '伴奏' || '伴奏版' => 'instrumental',
  'remix' || '混音版' => 'remix',
  final other => other,
};

String? _untranslatedTitle(String title, RegExpMatch? suffix) {
  final alias = suffix?[1]?.trim().toLowerCase();
  if (alias == null) return null;
  final name = title.substring(0, suffix!.start).trim();
  return _eastAsian.hasMatch(name) &&
          _aliasWords.hasMatch(alias) &&
          !_recordingDetail.hasMatch(alias) &&
          !_versions.hasMatch(alias)
      ? name
      : null;
}

List<String> _artistNames(String input) {
  // Some catalogues concatenate duet credits with a bare slash. Preserve
  // short names such as AC/DC instead of treating "AC" as the lead.
  final value = _foldWidth(input);
  final parts = value.split('/');
  if (parts.length == 2 &&
      parts.every(
        (name) => name.trim().length >= 3 || _eastAsian.hasMatch(name),
      )) {
    return parts;
  }
  return value.split(_artistSplit);
}

/// Keep named mixes, venues and years in the version fingerprint. Retain
/// both forms of a bilingual title so two differing subtitles stay distinct.
final class _Identity {
  _Identity(LyricQuery q) {
    var base = _fold(q.title);
    final credits = <String>[];
    final tags = <String>[];
    while (base.isNotEmpty) {
      final part = _suffix.firstMatch(base);
      if (part != null) {
        final detail = (part[1] ?? part[2]!).trim();
        if (_versions.hasMatch(detail) && !_feat.hasMatch(detail)) {
          tags.add(_versionKey(detail));
          base = base.substring(0, part.start).trim();
          continue;
        }
      }
      final guest = _feat.firstMatch(base);
      if (guest == null) break;
      credits.add(guest[1]!);
      base = base.substring(0, guest.start).trim();
    }
    title = _key(base);
    if (_untranslatedTitle(base, _suffix.firstMatch(base)) case final name?) {
      untranslatedTitle = _key(name);
    }
    version = (tags..sort()).join('|');
    album = _key(q.album);
    final artists = _artistNames(q.artist).map(_artistKey).toList();
    lead = _unknown.contains(artists.first) ? '' : artists.first;
    guests = {
      ...artists.skip(1),
      ...credits.expand((c) => c.split(_artistSplit)).map(_artistKey),
    }..removeAll(['', lead]);
  }
  late final String title, version, album, lead;
  String? untranslatedTitle;
  late final Set<String> guests;
}

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// Some search results omit the recording version even though the first
/// synchronized line identifies a concert or a mix. Treat that as conflicting
/// evidence only for a complete title/artist header, never a lyric fragment.
LyricMatch reviewLyricHeading(LyricMatch match, String? firstLine) {
  if (!match.checkVersionHeader ||
      firstLine == null ||
      firstLine.length > 256) {
    return match;
  }
  final heading = _fold(firstLine);
  if (!_versions.hasMatch(heading)) return match;
  final candidate = match.candidate;
  final identity = _Identity(candidate);
  if (identity.version.isNotEmpty ||
      identity.lead.isEmpty ||
      _versions.hasMatch(_fold(candidate.album))) {
    return match;
  }
  final parts = heading.split(RegExp(r'\s+[-–—]\s+'));
  if (parts.length != 2) return match;
  for (final (title, artist) in [
    (parts.first, parts.last),
    (parts.last, parts.first),
  ]) {
    final name =
        _untranslatedTitle(artist, _suffix.firstMatch(artist)) ?? artist;
    final credit = _Identity(LyricQuery(title: title, artist: name));
    if (credit.title == identity.title &&
        credit.lead == identity.lead &&
        credit.version.isNotEmpty) {
      return LyricMatch(
        candidate: candidate,
        score: math.max(0, match.score - 28),
        eligible: false,
        checkVersionHeader: false,
        reason: '歌词内标注了其他录音版本，请手动核对',
      );
    }
  }
  return match;
}

/// Bounded edit distance is used only for ordering manual results.
double _similarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  if (a.length > 96 || b.length > 96) return 0;
  final x = a.runes.toList();
  final y = b.runes.toList();
  var row = List.generate(y.length + 1, (i) => i);
  for (var i = 0; i < x.length; i++) {
    final next = [i + 1];
    for (var j = 0; j < y.length; j++) {
      next.add(
        math.min(
          row[j] + (x[i] == y[j] ? 0 : 1),
          1 + math.min(row[j + 1], next.last),
        ),
      );
    }
    row = next;
  }
  return 1 - row.last / math.max(x.length, y.length);
}

/// Derive a short search phrase. All scoring still uses the original metadata.
LyricQuery searchMetadata(LyricQuery track) {
  final artist = _artistNames(track.artist).first.trim();
  return LyricQuery(
    title: _foldWidth(track.title).replaceFirst(_feat, '').trim(),
    artist: _unknown.contains(_key(artist)) ? '' : artist,
    album: track.album,
    durationMs: track.durationMs,
    recording: track.recording,
  );
}

/// Bounded discovery variants for catalogues that did not return a verified
/// result. The full recording metadata still participates in scoring.
List<LyricQuery> fallbackSearchMetadata(LyricQuery track) {
  final primary = searchMetadata(track);
  final name = primary.title;
  var base = name;
  for (
    var suffix = _suffix.firstMatch(base);
    suffix != null;
    suffix = _suffix.firstMatch(base)
  ) {
    final detail = (suffix[1] ?? suffix[2]!).trim();
    if (!_versions.hasMatch(detail.toLowerCase()) &&
        _untranslatedTitle(base, suffix) == null) {
      break;
    }
    base = base.substring(0, suffix.start).trim();
  }
  final canonicalArtist =
      _artistAliases[_key(primary.artist)] ?? primary.artist;
  final creditedArtists = _artistNames(track.artist)
      .map((artist) => artist.trim())
      .where((artist) => artist.isNotEmpty && !_unknown.contains(_key(artist)))
      .join(' / ');
  final seen = {primary.keyword};
  return [
    for (final (title, artist) in [
      if (creditedArtists.contains(' / ')) (name, creditedArtists),
      (base, canonicalArtist),
      (base.toLowerCase(), canonicalArtist.toLowerCase()),
      (base, ''),
    ])
      if (title.isNotEmpty &&
          seen.add(artist.isEmpty ? title : '$title $artist'))
        LyricQuery(
          title: title,
          artist: artist,
          album: track.album,
          durationMs: track.durationMs,
        ),
  ];
}

class _Evidence {
  _Evidence(
    this.row,
    this.identity,
    this.score,
    this.issue,
    this.gap,
    this.sameSong,
  );
  final LyricCandidate row;
  final _Identity identity;
  final int score;
  final String? issue;
  final int? gap;
  final bool sameSong;

  bool conflicts(_Evidence other) {
    final a = identity, b = other.identity;
    return (a.album.isNotEmpty && b.album.isNotEmpty && a.album != b.album) ||
        (a.guests.isNotEmpty &&
            b.guests.isNotEmpty &&
            !_sameSet(a.guests, b.guests)) ||
        (gap != null &&
            other.gap != null &&
            (row.durationMs - other.row.durationMs).abs() > 3000);
  }
}

_Evidence _evaluate(LyricQuery track, _Identity expected, LyricCandidate row) {
  final got = _Identity(row);
  final artist = _similarity(expected.lead, got.lead);
  final versionOk = expected.version == got.version;
  final sameGuests = _sameSet(expected.guests, got.guests);
  final missingGuest = expected.guests.isEmpty || got.guests.isEmpty;
  final sameAlbum = expected.album.isNotEmpty && expected.album == got.album;
  final gap = track.durationMs > 0 && row.durationMs > 0
      ? (track.durationMs - row.durationMs).abs()
      : null;
  final translatedTitle =
      artist == 1 &&
      gap != null &&
      gap <= math.min(2500, track.durationMs * .03) &&
      (expected.title == got.untranslatedTitle ||
          got.title == expected.untranslatedTitle);
  final title = translatedTitle ? 1.0 : _similarity(expected.title, got.title);
  final timing = switch (gap) {
    null => 0,
    <= 1500 => 20,
    <= 2500 => 18,
    <= 3500 => 15,
    <= 4500 => 12,
    <= 8000 => 6,
    _ => 0,
  };
  final credits = sameGuests ? 0 : (missingGuest ? 4 : 15);
  final points =
      (45 * title).round() +
      (30 * artist).round() +
      timing +
      (sameAlbum ? 5 : 0) -
      credits -
      (versionOk ? 0 : 28);
  String? issue;
  if (title != 1) {
    issue = '歌名不一致';
  } else if (!versionOk) {
    issue = '录音版本不同';
  } else if (expected.lead.isEmpty || got.lead.isEmpty) {
    issue = '缺少主唱信息';
  } else if (artist != 1) {
    issue = '主唱不一致';
  } else if (!sameGuests && !missingGuest) {
    issue = '合作歌手不同';
  }
  final sameSong = issue == null;
  if (sameSong) {
    if (gap == null) {
      issue = '缺少录音时长';
    } else if (gap > math.min(4500, track.durationMs * .03)) {
      issue = '时长差异过大';
    } else if (points < 88) {
      issue = '匹配证据不足';
    }
  }
  return _Evidence(
    row,
    got,
    points.clamp(0, issue == null ? 100 : 87),
    issue,
    gap,
    sameSong,
  );
}

/// Rank evidence from the available sources and annotate uncertain recordings.
List<LyricMatch> rankLyrics(LyricQuery track, Iterable<LyricCandidate> rows) {
  final expected = _Identity(track);
  final scored = rows.map((c) => _evaluate(track, expected, c)).toList();
  final anchors = {
    for (final item in scored)
      if (item.issue == null) (item.row.source, item.row.id): item,
  };
  final evidence =
      scored.map((item) {
        // AMLL timestamps are lyric bounds. Borrow the recording length only
        // from an independently trusted result with an explicitly linked ID.
        final c = item.row;
        if (c.source != LyricSource.amll ||
            c.durationMs > 0 ||
            track.durationMs <= 0) {
          return item;
        }
        final links = [
          for (final entry in c.recordingIds.entries)
            for (final id in entry.value)
              if (anchors[(entry.key, id)] case final anchor?
                  when !item.conflicts(anchor))
                anchor,
        ];
        final recording = track.recording;
        final bound =
            recording != null &&
            (c.recordingIds[recording.source]?.contains(recording.id) ?? false);
        if ((!bound && links.isEmpty) ||
            links.any((a) => links.any(a.conflicts))) {
          return item;
        }
        links.sort((a, b) => b.score.compareTo(a.score));
        final verified = LyricCandidate(
          source: c.source,
          id: c.id,
          title: c.title,
          artist: c.artist,
          album: c.album,
          durationMs: bound ? track.durationMs : links.first.row.durationMs,
          extra: c.extra,
          payload: c.payload,
          recordingIds: c.recordingIds,
        );
        final result = _evaluate(track, expected, verified);
        return result.issue == null ? result : item;
      }).toList()..sort((a, b) {
        final score = b.score.compareTo(a.score);
        if (score != 0) return score;
        final gap = (a.gap ?? 1 << 30).compareTo(b.gap ?? 1 << 30);
        return gap != 0
            ? gap
            : a.row.source.index.compareTo(b.row.source.index);
      });
  final trusted = evidence.where((item) => item.issue == null).toList();
  final near = trusted.isEmpty
      ? <_Evidence>[]
      : trusted.where((item) => trusted.first.score - item.score <= 3).toList();
  // A source with unknown album can sit between two incompatible albums.
  final ambiguous = near.any((item) => near.any(item.conflicts));
  final checkHeader =
      expected.version.isEmpty && !_versions.hasMatch(_fold(track.album));
  return [
    for (final item in evidence) _asMatch(item, near, ambiguous, checkHeader),
  ];
}

LyricMatch _asMatch(
  _Evidence item,
  List<_Evidence> near,
  bool ambiguous,
  bool checkHeader,
) {
  var reason = item.issue;
  if (reason == null) {
    if (ambiguous) {
      reason = '多个录音得分接近，可核对版本';
    } else if (near.any(item.conflicts)) {
      reason = '与首选录音信息不同';
    }
  }
  return LyricMatch(
    candidate: item.row,
    score: item.score,
    checkVersionHeader: checkHeader,
    sameSong: item.sameSong,
    eligible: reason == null,
    reason:
        reason ??
        '${item.row.source == LyricSource.amll ? "曲目 ID 已交叉核验" : "歌名、主唱与版本一致"}，时长差 ${(item.gap! / 1000).toStringAsFixed(1)} 秒',
  );
}
