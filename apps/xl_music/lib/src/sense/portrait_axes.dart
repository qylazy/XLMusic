import 'dart:convert';

import 'evidence.dart';
import 'question_rules.dart';
import 'recommend.dart';

const portraitAxes = {
  'melody': ('旋律', 'Melody'),
  'voice': ('人声', 'Vocals'),
  'arrangement': ('编曲', 'Arrangement'),
  'theme': ('歌词', 'Lyrics'),
  'mood': ('情绪', 'Mood'),
  'genre': ('风格', 'Styles'),
  'decade': ('年代', 'Eras'),
  'scene': ('场景与时段', 'Context'),
  'avoid': ('负面偏好', 'Dislikes'),
  'explore': ('探索方向', 'Discovery'),
};

enum AxisTrust { tentative, supported, confirmed, rejected }

/// Only local review actions can confirm or reject a conclusion.
class TasteAxis {
  const TasteAxis(
    this.key,
    this.text, {
    this.trust = AxisTrust.tentative,
    this.sources = const [],
    this.against = const [],
    this.question = '',
    this.previous = '',
  });
  final String key, text, question, previous;
  final List<String> sources, against;
  final AxisTrust trust;
  bool get manual =>
      trust == AxisTrust.confirmed || trust == AxisTrust.rejected;
  TasteAxis changedFrom(String old) => TasteAxis(
    key,
    text,
    trust: trust,
    sources: sources,
    against: against,
    question: question,
    previous: old,
  );
  Map<String, Object> toJson() => {
    'key': key,
    'text': text,
    'trust': trust.name,
    'sources': sources,
    'against': against,
    'question': question,
    'previous': previous,
  };
  static TasteAxis read(Map data) {
    final key = data['key'] as String;
    if (!portraitAxes.containsKey(key)) throw const FormatException();
    return TasteAxis(
      key,
      data['text'] as String,
      trust: AxisTrust.values.byName(data['trust']),
      sources: List<String>.from(data['sources']),
      against: List<String>.from(data['against']),
      question: data['question'],
      previous: data['previous'],
    );
  }
}

/// Rows contain sanitized music metadata, never playback handles or account IDs.
class PortraitCorpus {
  PortraitCorpus(this.rows, {this.english = false});
  final Map<String, Map<String, Object>> rows;
  final bool english;
  String _t(String zh, String en) => english ? en : zh;
  String describe(String id) {
    final row = rows[id]!;
    if (row['answer'] case final String answer) {
      return String.fromCharCodes(answer.runes.take(160));
    }
    return [
      if (row['title'] case final String title) '《$title》',
      if (row['artist'] case final String artist) artist,
      if (row['favorite'] == true) _t('收藏', 'Saved'),
      if (row['playlist'] == true) _t('歌单', 'Playlist'),
      if (row['plays'] case final int count) _t('听过 $count 次', '$count plays'),
      if (row['skips'] case final int count) _t('早跳 $count 次', '$count skips'),
      if (row['tags'] case final List tags) tags.join('、'),
      if (row['contexts'] case final Map contexts) contexts.keys.join('、'),
    ].join(' · ');
  }

  List<TasteAxis> analyze(Object? output, {bool includeLocal = true}) {
    final result = <String, TasteAxis>{};
    if (output is List) {
      for (final item in output) {
        if (item is! Map) continue;
        final key = item['key'],
            text = item['text'],
            question = item['question'];
        if (key is! String ||
            !portraitAxes.containsKey(key) ||
            !safe(text) ||
            result.containsKey(key)) {
          continue;
        }
        List<String> ids(dynamic list) => list is List
            ? list.whereType<String>().where(rows.containsKey).toSet().toList()
            : [];
        if (item['support'] is! List ||
            item['against'] is! List ||
            [
              ...item['support'],
              ...item['against'],
            ].any((id) => !rows.containsKey(id))) {
          continue;
        }
        final support = ids(item['support']), counter = ids(item['against']);
        if (support.isEmpty || support.any(counter.contains)) continue;
        if (support.any((id) => rows[id]!['trackOnly'] == true)) continue;
        final direct = support.any((id) => rows[id]!.containsKey('answer'));
        if (!direct &&
            key != 'avoid' &&
            key != 'explore' &&
            support.length < 2) {
          continue;
        }
        if (key == 'avoid' &&
            !direct &&
            !support.any((id) => rows[id]!.containsKey('skips'))) {
          continue;
        }
        // A model cannot promote an inference when its own examples conflict.
        if (key != 'avoid') {
          final matchingTags = {
            for (final id in support)
              for (final tag in rows[id]!['tags'] as List? ?? [])
                if (senseLabelGroups[key]?.contains(tag) ?? false) tag,
          };
          for (final e in rows.entries) {
            if (!e.value.containsKey('skips') && e.value['less'] != true) {
              continue;
            }
            if (support.contains(e.key) ||
                (e.value['tags'] as List? ?? []).any(matchingTags.contains)) {
              if (!counter.contains(e.key)) counter.add(e.key);
            }
          }
        }
        // Count positive credits for the *same* attribute. Three unrelated
        // artists, or a playlist plus one tagged song, cannot prove a style.
        final credits = <String, Set<String>>{};
        for (final id in support) {
          final row = rows[id]!;
          if (row['favorite'] != true && !row.containsKey('plays')) continue;
          final artist = row['artist'] ?? row['group'];
          if (artist is! String || !individualArtist(artist)) continue;
          final labels = key == 'scene'
              ? (row['contexts'] as Map? ?? {}).keys
              : (row['tags'] as List? ?? []).where(
                  (t) => senseLabelGroups[key]?.contains(t) ?? false,
                );
          for (final label in labels.whereType<String>()) {
            (credits[label] ??= {}).add(artist.toLowerCase());
          }
        }
        final strong =
            counter.isEmpty && credits.values.any((a) => a.length >= 3);
        result[key] = TasteAxis(
          key,
          text,
          trust: strong ? AxisTrust.supported : AxisTrust.tentative,
          sources: support.map(describe).take(6).toList(),
          against: counter.map(describe).take(6).toList(),
          question:
              safe(question) && simpleQuestionText(question, english: english)
              ? question
              : '',
        );
      }
    }
    if (!includeLocal) return result.values.toList();
    // If the model omits a dimension, show reproducible observations, never
    // invent musical characteristics from an artist name or a song title.
    for (final key in portraitAxes.keys) {
      if (result.containsKey(key)) continue;
      final groups = <String, List<String>>{};
      for (final e in rows.entries) {
        final row = e.value;
        if (row['less'] == true || row['trackOnly'] == true) continue;
        if (row['favorite'] != true &&
            !row.containsKey('plays') &&
            !row.containsKey('answer')) {
          continue;
        }
        final labels = key == 'scene'
            ? (row['contexts'] as Map? ?? {}).keys
            : (row['tags'] as List? ?? []).where(
                (v) => senseLabelGroups[key]?.contains(v) ?? false,
              );
        for (final label in labels) {
          (groups[label] ??= []).add(e.key);
        }
      }
      if (groups.isEmpty) continue;
      final top = groups.entries.reduce(
        (a, b) => a.value.length >= b.value.length ? a : b,
      );
      if (top.value.length < 2) continue;
      final contrary = rows.entries.where(
        (e) =>
            e.value.containsKey('skips') &&
            ((e.value['tags'] as List?)?.contains(top.key) ?? false),
      );
      result[key] = TasteAxis(
        key,
        _t(
          '${top.value.length} 条线索涉及「${top.key}」，还需要你确认。',
          '${top.value.length} signals mention ${top.key}. Is this important to you?',
        ),
        sources: top.value.take(6).map(describe).toList(),
        against: contrary.take(6).map((e) => describe(e.key)).toList(),
        question: _t(
          '你平时也喜欢「${top.key}」，还是只有最近常听？',
          'Is ${top.key} a lasting interest or a recent one?',
        ),
      );
    }
    return [for (final key in portraitAxes.keys) ?result[key]];
  }

  static bool safe(dynamic v) =>
      v is String &&
      v.trim().isNotEmpty &&
      v.length <= 280 &&
      !RegExp(r'[\x00-\x1f<>|]|://|@[A-Z]\d+').hasMatch(v);
}

const axisInstructions =
    '''按 lang 分析 melody旋律、voice人声、arrangement编曲、theme歌词、mood情绪、genre风格、decade年代、scene场景、avoid负面、explore探索。输出 axes 数组，每项 {"key":"genre","text":"跨作品的具体倾向","support":["R1","R2"],"against":[],"question":"能区分两种解释的问题"}。编号只取 rows 或分批分析中真实的 R/I 编号。逐项交叉验证不同歌手和反例，不能从歌名猜测、从单曲外推或虚构音频分析；缺证据省略。回答优先，历史仅供比较，跳过不等于讨厌，歌单不等于主动喜欢。正文不点名歌曲或歌手。''';
const axisRules =
    '''$axisInstructions axes 的 R/I 编号不能用在 findings。evidence 非空时，draft 的 findings 至少一项，每项只用对应的 E 编号作 support、完整 X 列表作 against，没有反例填 []，其余字段严格按原值复制。若 evidence 为空但 rows 有充分依据，status 为 draft，findings 留空，输出有依据的 axes。''';

/// Partition by encoded bytes. No tail truncation, even for multilingual titles.
List<Map<String, Map<String, Object>>> portraitBatches(
  Map<String, Map<String, Object>> rows, {
  int bytes = 26000,
}) {
  final parts = <Map<String, Map<String, Object>>>[];
  var used = 0;
  for (final e in rows.entries) {
    final size = utf8.encode(jsonEncode({e.key: e.value})).length;
    if (parts.isEmpty || used + size > bytes) {
      parts.add({});
      used = 0;
    }
    parts.last[e.key] = e.value;
    used += size;
  }
  return parts;
}
