import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'evidence.dart';
import 'journal.dart';
import 'portrait_axes.dart';
import 'models.dart';
import 'question_rules.dart';
import 'recommend.dart';

const portraitAsset = 'assets/skills/xl-music-portrait/SKILL.md';
const portraitVersion = '3.0';

class _Recording {
  _Recording(this.song);
  final SenseSong song;
  bool favorite = false, saved = false, playlist = false, recent = false;
  bool trackOnly = false;
  final tags = <String>{};
  final plays = <String, SenseEvent>{};
}

int _day(DateTime t) {
  final d = t.toLocal();
  return DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}

class _Window {
  _Window(Iterable<SenseEvent> events)
    : plays = events.where((e) => e.reason != 'skip').toList();
  final List<SenseEvent> plays;
  int get count => plays.length;
  late final days = plays.map((e) => _day(e.time)).toSet();
  int get span => days.isEmpty ? 0 : days.reduce(max) - days.reduce(min);
  double share(int n) => count == 0 ? 0 : n / count;
}

class PortraitCard {
  PortraitCard(
    this.note,
    this.dimension,
    this.kind,
    this.metrics,
    this.window,
    this.scope,
    this.skips, [
    this.works = const [],
  ]);
  final TasteNote note;
  final String dimension, kind, window, scope;
  final Map<String, Object?> metrics;
  final int skips;
  final List<Map<String, Object>> works;
  String get action => note.less
      ? 'space'
      : kind == 'recent' || kind == 'explore'
      ? 'try'
      : 'favor';
  String describe(bool english) {
    if (note.locked) return english ? 'Your correction' : '你指定的偏好';
    final label = switch (kind) {
      'stable' => english ? 'Consistent' : '持续偏好',
      'context' => scope,
      'recent' =>
        note.less
            ? (english ? 'Space out' : '暂时降频')
            : (english ? 'Recent' : '近期兴趣'),
      _ => english ? 'Saved' : '收藏倾向',
    };
    return [
      label,
      if (english)
        '${metrics["saved"]} saved of ${metrics["recordings"]} recordings'
      else
        '共 ${metrics["recordings"]} 首，主动保留 ${metrics["saved"]} 首',
      if (metrics['activeDays'] case final int days)
        english ? '$days listening days' : '有效收听 $days 天',
      if (skips > 0) english ? '$skips early skips' : '近 7 天早跳 $skips 次',
      if (metrics['comparison'] case [final a, final b, final x, final y])
        '$a/$b vs $x/$y',
    ].join(' · ');
  }

  int get priority =>
      (note.less
          ? 1000
          : kind == 'stable'
          ? 500
          : kind == 'recent' || kind == 'context'
          ? 300
          : kind == 'saved'
          ? 100
          : 0) +
      (metrics['saved'] as int).clamp(0, 80) +
      min(10, skips);
}

class PortraitSample {
  PortraitSample(
    this.cards,
    this.coverage,
    this.control,
    this.origin,
    this.favorites,
    this.favoriteCount,
    this.rows,
  );
  final Map<String, List<String>> favorites;
  final int favoriteCount;
  final List<Map<String, Object>> rows;
  int get includedCount => favorites.values.fold(0, (n, v) => n + v.length);
  final List<PortraitCard> cards;
  final Map<String, Object?> coverage;
  final (String, String)? control;
  final String origin;
}

/// Resolve corrections locally. Never pass through an unmatched suffix.
(String, String)? _control(String text, Set<String> names) {
  if (text.trim().isEmpty) return null;
  for (final e in {
    'ignore': ['忽略', 'ignore '],
    'prefer': ['多听', '再多一些', 'prefer '],
    'less': ['少听', 'less '],
    'exclude': ['排除', '不听', 'exclude '],
  }.entries) {
    for (final verb in e.value) {
      if (!text.trim().startsWith(verb)) continue;
      final value = text.trim().substring(verb.length).trim();
      if (names.contains(value)) return (e.key, value);
    }
  }
  throw const FormatException('correction');
}

PortraitSample portraitSample(
  Iterable<SenseSong> songs,
  List<SenseEvent>? events, {
  DateTime? now,
  String correction = '',
  bool platform = false,
  int failures = 0,
  int pages = 0,
  int items = 0,
  List<SenseIntent> rules = const [],
  bool Function(TasteNote)? eligible,
}) {
  final clock = now ?? DateTime.now(), today = _day(clock);
  final records = <String, _Recording>{}, byId = <String, _Recording>{};
  final names = <String>{...senseTags};
  for (final s in songs) {
    if (s.title.trim().isEmpty || (!platform && !s.id.startsWith('local:'))) {
      continue;
    }
    final artist = s.artist.trim();
    if (validTaste(artist)) names.add(artist);
    final r = records.putIfAbsent(recordingKey(s), () => _Recording(s));
    byId[s.id] = r;
    r.trackOnly |= s.trackOnly;
    r.favorite |= s.favorite;
    r.saved |= s.favorite || (s.inPlaylist && s.id.startsWith('local:'));
    r.playlist |= s.inPlaylist;
    r.recent |= events != null && s.recent;
    r.tags.addAll(s.tags.where(senseTags.contains));
  }
  final control = _control(correction, names);
  bool matches(_Recording r, String v) =>
      r.song.artist.trim().toLowerCase() == v.toLowerCase() ||
      r.tags.contains(v);
  final favoriteCount = records.values.where((r) => r.favorite).length;
  records.removeWhere(
    (_, r) =>
        (control != null &&
            ['ignore', 'exclude'].contains(control.$1) &&
            matches(r, control.$2)) ||
        rules.any(
          (i) =>
              (i.excludedArtist.isNotEmpty && matches(r, i.excludedArtist)) ||
              i.excludedTags.any(r.tags.contains) ||
              (i.excludeLive &&
                  RegExp(
                    r'现场|\blive\b',
                    caseSensitive: false,
                  ).hasMatch(r.song.title)),
        ),
  );
  for (final e in events ?? const <SenseEvent>[]) {
    // Sense suggestions must not validate their own selection.
    if (!e.direct && e.reason != 'skip') continue;
    final r = byId[e.id];
    if (r == null ||
        e.time.isAfter(clock) ||
        today - _day(e.time) >= 90 ||
        !['skip', 'completed', 'listen'].contains(e.reason)) {
      continue;
    }
    r.plays.putIfAbsent(e.session, () => e);
  }
  bool week(SenseEvent e) => today - _day(e.time) < 7;
  bool base(SenseEvent e) => !week(e) && today - _day(e.time) < 35;
  final all = records.values.expand((r) => r.plays.values).toList();
  final recent = _Window(all.where(week)), prior = _Window(all.where(base));
  final groups = <(String, String), List<_Recording>>{};
  for (final r in records.values) {
    final a = r.song.artist.trim();
    if (!r.trackOnly && validTaste(a) && individualArtist(a)) {
      (groups[('artist', a.toLowerCase())] ??= []).add(r);
    }
    for (final t in r.tags) {
      if (r.trackOnly) break;
      (groups[('tag', t)] ??= []).add(r);
    }
    if (r.saved || r.plays.isNotEmpty) {
      (groups[('track', recordingKey(r.song))] ??= []).add(r);
    }
  }
  final savedByArtist = <String, int>{
    for (final g in groups.entries)
      if (g.key.$1 == 'artist') g.key.$2: g.value.where((r) => r.saved).length,
  };
  final cards = <PortraitCard>[];
  final periods = {
    for (final p in sensePeriods)
      p: _Window(all.where((e) => sensePeriod(e.time) == p)),
  };
  final others = {
    for (final p in sensePeriods)
      p: _Window(all.where((e) => sensePeriod(e.time) != p)),
  };
  for (final entry in groups.entries) {
    final (dim, key) = entry.key;
    final rs = entry.value;
    final value = dim == 'artist'
        ? rs.first.song.artist.trim()
        : dim == 'track'
        ? rs.first.song.title.trim()
        : key;
    if (!validTaste(value)) continue;
    final saved = rs.where((r) => r.saved).length;
    final plays = rs.expand((r) => r.plays.values).toList();
    final w = _Window(plays);
    final skips = plays.where((e) => week(e) && e.reason == 'skip').toList();
    final n = w.plays.where(week).length, b = w.plays.where(base).length;
    final spaced =
        dim == 'track' &&
        skips.map((e) => _day(e.time)).toSet().length >= 3 &&
        skips.length + n >= 5 &&
        skips.length / (skips.length + n) >= .6;
    if (dim == 'track' && saved == 0 && !spaced) continue;
    if (spaced &&
        eligible != null &&
        !eligible(TasteNote(rs.first.song.artist.trim()))) {
      continue;
    }
    final metrics = <String, Object?>{
      'recordings': rs.length,
      'saved': saved,
      'playlist': rs.where((r) => r.playlist).length,
      'recentDistinct': events == null
          ? null
          : rs.where((r) => r.recent).length,
      'activeDays': events == null ? null : w.days.length,
      if (events != null) 'listens': w.count,
      if (events != null)
        'completed': w.plays
            .where(
              (e) =>
                  e.reason == 'completed' &&
                  (byId[e.id]?.song.durationMs ?? 0) > 0,
            )
            .length,
    };
    String kind = 'saved', scope = 'all', window = 'snapshot';
    if (spaced) {
      kind = 'recent';
      window = '7d';
      metrics['opportunities'] = n + skips.length;
    } else if (dim == 'track') {
      if (skips.isNotEmpty) continue;
      if ((savedByArtist[rs.first.song.artist.trim().toLowerCase()] ?? 0) >=
          2) {
        continue;
      }
    } else {
      final chosen = rs.where((r) => r.plays.values.any((e) => e.direct));
      int works(Iterable<_Recording> rows) =>
          rows.map((r) => senseWork(r.song.title)).toSet().length;
      int artists(Iterable<_Recording> rows) => rows
          .map((r) => r.song.artist.trim().toLowerCase())
          .where((a) => validTaste(a) && individualArtist(a))
          .toSet()
          .length;
      final savedWorks = rs.where((r) => r.saved);
      final savedBroadly =
          works(savedWorks) >= 2 &&
          (dim != 'tag' || artists(savedWorks) >= 3 && works(savedWorks) >= 3);
      final chosenBroadly =
          works(chosen) >= 3 && (dim != 'tag' || artists(chosen) >= 3);
      if (!savedBroadly && !chosenBroadly) continue;
      // Preserve isolated contradictory evidence for the model to cite,
      // but do not call a subject stable when recent skips dominate.
      if (skips.isNotEmpty && skips.length >= n) continue;
      if (w.days.length >= 5 && w.span >= 14 && chosenBroadly) {
        kind = 'stable';
        window = '90d';
        metrics['span'] = w.span;
      } else if (recent.days.length >= 3 &&
          prior.days.length >= 5 &&
          recent.count >= 20 &&
          prior.count >= 20 &&
          n >= 4 &&
          recent.share(n) - prior.share(b) >= .10 - 1e-9) {
        kind = 'recent';
        window = '7d/28d';
        metrics['comparison'] = [n, recent.count, b, prior.count];
      } else {
        for (final p in sensePeriods) {
          final x = periods[p]!, y = others[p]!;
          if (x.days.length < 5 ||
              y.days.length < 5 ||
              x.count < 20 ||
              y.count < 20) {
            continue;
          }
          final hits = w.plays.where((e) => sensePeriod(e.time) == p).length;
          if (hits >= 5 &&
              x.share(hits) - y.share(w.count - hits) >= .15 - 1e-9) {
            kind = 'context';
            scope = p;
            window = '90d';
            metrics['comparison'] = [hits, x.count, w.count - hits, y.count];
            break;
          }
        }
      }
      if (kind == 'saved' && !savedBroadly) continue;
    }
    final note = TasteNote(
      value,
      tag: dim == 'tag',
      recording: dim == 'track' ? key : '',
      less: spaced,
      scene: scope == 'all' ? '' : scope,
    );
    if (eligible != null &&
        (!eligible(note) || !eligible(TasteNote(value, tag: note.tag)))) {
      continue;
    }
    final examples = rs.where((r) => r.saved || r.plays.isNotEmpty).toList()
      ..sort((a, b) {
        if (a.saved != b.saved) return a.saved ? -1 : 1;
        return b.plays.length.compareTo(a.plays.length);
      });
    final works = [
      for (final r in examples.where((r) => validTaste(r.song.title)).take(3))
        <String, Object>{
          'title': r.song.title,
          if (dim != 'artist' && validTaste(r.song.artist))
            'artist': r.song.artist,
          if (validTaste(r.song.album)) 'album': r.song.album,
          if (r.saved) 'saved': true,
          if (r.playlist) 'playlist': true,
          if (r.recent) 'recent': true,
          if (r.tags.isNotEmpty) 'tags': r.tags.toList(),
          if (events != null) 'plays': _Window(r.plays.values).count,
        },
    ];
    cards.add(
      PortraitCard(
        note,
        dim,
        kind,
        metrics,
        window,
        scope,
        skips.length,
        works,
      ),
    );
  }
  cards.sort((a, b) => b.priority.compareTo(a.priority));
  // Favorites are independent of ranking cards, playlist membership and the
  // evidence budget. Group by artist to avoid repeating names in large lists.
  final favorites = <String, List<String>>{};
  for (final r in records.values) {
    if (!r.favorite) continue;
    final title = r.song.title.trim(), artist = r.song.artist.trim();
    if (!validTaste(title)) continue;
    (favorites[validTaste(artist) ? artist : ''] ??= []).add(title);
  }
  return PortraitSample(
    cards,
    {
      'library': platform ? 'partial' : 'local',
      'failures': failures,
      if (platform) 'pages': pages,
      if (platform) 'items': items,
      'recordings': records.length,
      'plays': events == null ? null : _Window(all).count,
      'days': events == null ? null : _Window(all).days.length,
      'omitted': groups.length - cards.length,
      'tagged': records.values.where((r) => r.tags.isNotEmpty).length,
    },
    control,
    platform ? 'mixed' : 'local',
    favorites,
    favoriteCount,
    [
      for (final r in records.values)
        if (r.saved || r.playlist || r.plays.isNotEmpty || r.recent)
          _portraitRow(r),
    ],
  );
}

Map<String, Object> _portraitRow(_Recording r) {
  final contexts = <String, int>{};
  var plays = 0, skips = 0;
  for (final event in r.plays.values) {
    if (event.reason == 'skip') {
      skips++;
      continue;
    }
    plays++;
    final scene = senseScenes.contains(event.scene)
        ? event.scene
        : sensePeriod(event.time);
    contexts[scene] = (contexts[scene] ?? 0) + 1;
  }
  return {
    if (validTaste(r.song.title)) 'title': r.song.title,
    if (validTaste(r.song.artist)) 'artist': r.song.artist,
    if (r.favorite) 'favorite': true,
    if (r.trackOnly) 'trackOnly': true,
    if (r.playlist) 'playlist': true,
    if (r.recent) 'history': true,
    if (plays > 0) 'plays': plays,
    if (skips > 0) 'skips': skips,
    if (contexts.isNotEmpty) 'contexts': contexts,
    if (r.tags.isNotEmpty) 'tags': r.tags.toList(),
  };
}

class PortraitRequest {
  PortraitRequest(
    this.prompt,
    this.refs,
    this.key,
    this.signatures,
    this.named,
    this.followUpSkill,
    this.corpus, {
    this.draft,
    this.asked = const {},
  });
  // Session-only keys. Never attach older turns to the wire payload.
  final Set<String> asked;
  final MusicPortrait? draft;
  final PortraitCorpus corpus;
  final bool named;
  final String followUpSkill;
  int get minimumOutput => named ? 768 : 384;
  PortraitRequest followUp(MusicPortrait current, Map<String, String> turn) {
    if (!named || (turn['answer'] ?? '').trim().isEmpty) {
      throw const FormatException('dialogue');
    }
    // Build a fresh wire payload. Never copy the original corpus or chat history.
    final data = {
      'lang': corpus.english ? 'en' : 'zh',
      'summary': current.summary,
      'next': current.next,
      'dimensions': {for (final a in current.axes) a.key: a.text},
      'dialogue': {
        if (current.question != null) 'question': current.question,
        'answer': turn['answer'],
      },
      'allowed': senseTags,
    };
    final wire = '$followUpSkill\n${jsonEncode(data)}';
    return PortraitRequest(
      wire,
      refs,
      sha256.convert(utf8.encode(jsonEncode([key, wire]))).toString(),
      signatures,
      true,
      followUpSkill,
      corpus,
      draft: current,
      asked: {...asked, if (current.question case final q?) questionKey(q)},
    );
  }

  final Set<String> signatures;
  final String prompt, key;
  final Map<String, PortraitCard> refs;
  int get reservation => utf8.encode(prompt).length + 32 + minimumOutput;
}

PortraitRequest portraitRequest(
  String skill,
  PortraitSample sample, {
  required bool english,
  required int available,
  bool allowLargeInput = false,
  List<TasteNote> old = const [],
  Set<String> seen = const {},
  bool named = false,
  List<Map<String, Object>> answers = const [],
  List<TasteAxis> previous = const [],
  String? focus,
}) {
  final ctl = sample.control;
  String signature(PortraitCard c) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            portraitVersion,
            named,
            if (named) c.works,
            english,
            sample.origin,
            c.note.id,
            c.kind,
            c.metrics,
            c.action,
            c.skips,
          ]),
        ),
      )
      .toString();
  final top = sample.cards;
  final candidates = top
      .where((c) => ctl != null || !seen.contains(signature(c)))
      .toList();
  if (candidates.isEmpty && top.isNotEmpty && ctl == null) {
    throw const FormatException('unchanged');
  }
  if (ctl != null && ['less', 'prefer'].contains(ctl.$1)) {
    final tag = senseTags.contains(ctl.$2);
    candidates.removeWhere((c) => c.note.value == ctl.$2);
    candidates.insert(
      0,
      PortraitCard(
        TasteNote(ctl.$2, tag: tag, less: ctl.$1 == 'less', locked: true),
        tag ? 'tag' : 'artist',
        'explore',
        {'explicit': true},
        'user',
        'all',
        0,
      ),
    );
  }
  final refs = <String, PortraitCard>{};
  final evidence = <Map<String, Object?>>[], prior = <Map<String, Object>>[];
  final controls = {
    for (final k in ['prefer', 'less', 'ignore', 'exclude', 'locked'])
      k: <String>[],
  };
  if (ctl != null && ['ignore', 'exclude'].contains(ctl.$1)) {
    controls[ctl.$1]!.add('filtered');
  }
  final numbers = List.generate(max(99, candidates.length), (i) => i + 1)
    ..shuffle(Random.secure());
  final groups = <String, String>{};
  final corpus = PortraitCorpus({
    for (final (i, row) in sample.rows.indexed)
      'R${i + 1}': named
          ? row
          : {
              for (final e in row.entries)
                if (!['artist', 'title'].contains(e.key)) e.key: e.value,
              if (row['artist'] case final String artist
                  when individualArtist(artist))
                'group': groups.putIfAbsent(
                  artist.toLowerCase(),
                  () => 'G${groups.length + 1}',
                ),
            },
    for (final (i, row) in answers.indexed)
      if (named || row.containsKey('tags'))
        'I${i + 1}': named
            ? row
            : {'tags': row['tags']!, 'less': row['less'] ?? false},
  }, english: english);
  final deep = (available > 12000 && allowLargeInput) || focus != null;
  final data = {
    if (deep) 'rows': corpus.rows,
    if (deep && named && previous.isNotEmpty)
      'historyAxes': {
        for (final a in previous) a.key: [a.trust.name, a.text],
      },
    'focus': ?focus,
    'mode': ctl != null
        ? 'correction'
        : old.isEmpty
        ? 'initial'
        : 'update',
    if (named) 'favorites': sample.favorites,
    if (named) 'allowed': senseTags,
    'lang': english ? 'en' : 'zh',
    'coverage': sample.coverage,
    'controls': controls,
    'prior': prior,
    'evidence': evidence,
  };
  final sections = skill.split('<!-- followup -->');
  final instructions =
      (named
              ? sections.first.replaceAll('<!-- works -->', '')
              : skill.split('<!-- works -->').first)
          .replaceFirst(RegExp(r'^---\r?\n.*?\r?\n---\r?\n', dotAll: true), '')
          .trim();
  String prompt() => [
    instructions,
    if (deep) axisRules,
    if (focus != null) '只复核 focus 指定的维度，axes 只返回该项。',
    jsonEncode(data),
  ].join('\n');
  for (final (i, c) in candidates.indexed) {
    final id = 'E${i + 1}',
        ref =
            '@${switch (c.dimension) {
              'artist' => 'A',
              'track' => 'T',
              _ => 'G',
            }}${numbers[i]}';
    if (c.note.locked) controls[ctl!.$1]!.add(ref);
    if (old.any((n) => n.id == c.note.id && n.until != null)) {
      final previous = old.firstWhere((n) => n.id == c.note.id);
      prior.add({
        'subject': ref,
        'confirmed': true,
        'kind': previous.kind,
        'less': previous.less,
      });
    }
    evidence.add({
      'id': id,
      'subject': ref,
      'dimension': c.dimension,
      if (named) 'name': c.note.value,
      if (named && c.works.isNotEmpty) 'works': c.works,
      if (c.note.tag) 'tag': c.note.value,
      'window': c.window,
      'metrics': c.metrics,
      'ceiling': c.kind,
      'scope': c.scope,
      'origin': c.note.locked ? 'user' : sample.origin,
      'action': c.action,
      'against': [if (c.skips > 0) 'X${i + 1}'],
      if (c.skips > 0) 'earlySkips': c.skips,
    });
    if (allowLargeInput) {
      refs[ref] = c;
      continue;
    }
    final encoded = prompt();
    final requiredBytes = utf8.encode(encoded).length + (named ? 800 : 416);
    if (requiredBytes > available || encoded.length > 32000) {
      evidence.removeLast();
      prior.removeWhere((p) => p['subject'] == ref);
      if (refs.isEmpty) throw StateError('budget:$requiredBytes');
      break;
    }
    refs[ref] = c;
  }
  if (refs.isEmpty && (!deep || corpus.rows.isEmpty)) {
    throw const FormatException('insufficient');
  }
  return PortraitRequest(
    prompt(),
    refs,
    jsonEncode([
      skill,
      named,
      if (named) sample.favorites,
      corpus.rows,
      if (named) previous.map((a) => a.toJson()).toList(),
      focus,
      deep,
      if (named) refs.values.map((c) => c.works).toList(),
      english,
      sample.coverage,
      ctl?.$1,
      ctl?.$2,
      old.map((n) => n.id).toList(),
      for (final c in refs.values)
        [c.note.id, c.kind, c.metrics, c.action, c.skips],
    ]),
    refs.values.where((c) => !c.note.locked).map(signature).toSet(),
    named,
    named ? sections.last.trim() : '',
    corpus,
  );
}

typedef MusicPortrait = ({
  String summary,
  String next,
  String? question,
  List<String> choices,
  List<TasteNote> notes,
  List<PortraitCard> evidence,
  List<TasteAxis> axes,
});

MusicPortrait parsePortrait(
  String reply,
  PortraitRequest request, {
  DateTime? now,
}) {
  Never reject() => throw const FormatException('evidence');
  final raw = jsonDecode(reply);
  final draft = request.draft;
  if (draft != null) {
    if (raw is! Map ||
        raw['status'] != 'draft' ||
        raw.containsKey('axes') ||
        (raw.containsKey('findings') &&
            (raw['findings'] is! List ||
                (raw['findings'] as List).isNotEmpty))) {
      reject();
    }
    raw['findings'] = <Object>[];
    raw.putIfAbsent('question', () => null);
  }
  if (raw is! Map ||
      raw.keys.any(
        (k) => !{
          'status',
          'summary',
          'next',
          'question',
          'findings',
          'axes',
          if (request.named) ...['choices', 'directions'],
        }.contains(k),
      ) ||
      !raw.containsKey('question') ||
      raw['findings'] is! List) {
    reject();
  }
  final findings = raw['findings'] as List;
  final insufficient = raw['status'] == 'insufficient';
  if ((!insufficient && raw['status'] != 'draft') ||
      findings.length > request.refs.length ||
      (insufficient && findings.isNotEmpty) ||
      (!insufficient &&
          draft == null &&
          findings.isEmpty &&
          request.corpus.analyze(raw['axes'], includeLocal: false).isEmpty)) {
    reject();
  }
  final used = <String>{};
  final notes = <TasteNote>[], evidence = <PortraitCard>[];
  if (draft != null) {
    evidence.addAll(draft.evidence);
    notes.addAll(
      draft.notes.where(
        (n) =>
            !raw.containsKey('directions') || n.kind != 'explore' || n.locked,
      ),
    );
  }
  for (final f in findings) {
    if (f is! Map || f.length != 6 || f['subject'] is! String) reject();
    final ref = f['subject'] as String, c = request.refs[ref];
    if (c == null || !used.add(ref)) reject();
    final i = request.refs.keys.toList().indexOf(ref) + 1;
    if (f['scope'] != c.scope ||
        f['kind'] != c.kind ||
        f['action'] != c.action ||
        jsonEncode(f['support']) != jsonEncode(['E$i']) ||
        jsonEncode(f['against']) != jsonEncode([if (c.skips > 0) 'X$i'])) {
      reject();
    }
    final n = c.note;
    final days = n.less
        ? 3
        : c.kind == 'recent'
        ? 7
        : 30;
    notes.add(
      n.locked
          ? n
          : TasteNote(
              n.value,
              tag: n.tag,
              recording: n.recording,
              scene: n.scene,
              less: n.less,
              kind: c.kind,
              until: (now ?? DateTime.now()).add(Duration(days: days)),
            ),
    );
    evidence.add(c);
  }
  if (draft == null &&
      !insufficient &&
      request.refs.entries.any(
        (e) => e.value.note.locked && !used.contains(e.key),
      )) {
    reject();
  }
  String render(Object? v) {
    if (v is! String ||
        v.trim().isEmpty ||
        v.length > 600 ||
        RegExp(r'[\x00-\x1f<>|]|://|\b[EX]\d+\b').hasMatch(v)) {
      reject();
    }
    final result = v.trim().replaceAllMapped(RegExp(r'@[A-Z]\d+'), (m) {
      if (!used.contains(m[0])) reject();
      return request.refs[m[0]]!.note.value;
    });
    if (result.contains('@')) reject();
    return result;
  }

  final rawChoices = raw['choices'];
  final directions = raw['directions'] ?? [];
  if (directions is! List || directions.length > 2) {
    reject();
  }
  for (final tag in directions) {
    if (tag is! String || !senseTags.contains(tag) || insufficient) reject();
    if (notes.any((n) => n.tag && n.value == tag) ||
        !notes.any((n) => !n.less)) {
      continue;
    }
    notes.add(
      TasteNote(
        tag,
        tag: true,
        kind: 'explore',
        until: (now ?? DateTime.now()).add(const Duration(days: 7)),
      ),
    );
  }
  // An optional conversational aside can fail without losing a verified
  // profile. Invalid evidence or directions above still fail the whole draft.
  String? question;
  var choices = <String>[];
  if (raw['question'] != null) {
    try {
      final q = render(raw['question']);
      final en = request.corpus.english;
      if (validTaste(q) &&
          simpleQuestionText(q, english: en) &&
          !request.asked.contains(questionKey(q))) {
        if (!request.named) {
          question = q;
        } else if (rawChoices is List &&
            rawChoices.length >= 2 &&
            rawChoices.length <= 3) {
          final proposed = rawChoices.map(render).toList();
          if (proposed.every(
                (v) => validTaste(v) && simpleChoiceText(v, english: en),
              ) &&
              proposed.map(questionKey).toSet().length == proposed.length) {
            question = q;
            choices = proposed;
          }
        }
      }
    } on FormatException {
      // No unverified text is shown or copied into the next turn.
    }
  }
  return (
    choices: choices,
    summary: render(raw['summary']),
    next: render(raw['next']),
    question: question,
    notes: notes,
    evidence: evidence,
    axes:
        draft?.axes ??
        (insufficient ? const [] : request.corpus.analyze(raw['axes'])),
  );
}
