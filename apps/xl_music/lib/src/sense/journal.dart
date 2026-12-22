import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'models.dart';
import 'portrait_axes.dart';
import 'recommend.dart';

String _day(DateTime d) => d.toLocal().toIso8601String().substring(0, 10);

bool validTaste(String s) =>
    s.trim().isNotEmpty &&
    s.length <= 80 &&
    !RegExp(r'[\x00-\x1f<>|/\\]|://|^~').hasMatch(s);

/// MEMORY.md owns confirmed choices and tombstones. The other documents
/// are projections of the local event log, never prompts or executable rules.
class SenseJournal extends ChangeNotifier {
  SenseJournal(Directory? root)
    : directory = root == null
          ? null
          : Directory(p.join(root.path, 'XL Sense'));
  final Directory? directory;
  String _portrait = '';
  String get portrait => _portrait;
  final _axes = <String, TasteAxis>{};
  Map<String, TasteAxis> get axes => Map.unmodifiable(_axes);
  String _previousPortrait = '';
  String get previousPortrait => _previousPortrait;
  Map<String, String> get axisGuidance => {
    for (final a in axes.values)
      if (a.trust != AxisTrust.tentative)
        portraitAxes[a.key]!.$1: switch (a.trust) {
          AxisTrust.rejected => '已否定，不采用：${a.text}',
          AxisTrust.confirmed => '用户确认：${a.text}',
          _ => '多处支持：${a.text}',
        },
  };
  Future<void> reviewAxis(TasteAxis axis) {
    if (_readOnly ||
        !portraitAxes.containsKey(axis.key) ||
        !PortraitCorpus.safe(axis.text)) {
      throw const FormatException('invalid axis');
    }
    final old = _axes[axis.key];
    _axes[axis.key] = axis.changedFrom(old?.text ?? '');
    return _publish();
  }

  void _clearProfile() {
    _portrait = '';
    _portraitDate = null;
    _axes.clear();
    _previousPortrait = '';
  }

  DateTime? _portraitDate, _savedPortraitDate;
  DateTime? get portraitUpdatedAt =>
      _portrait.isEmpty ? null : _savedPortraitDate;
  final _seen = <String>{};
  Set<String> get seen =>
      _portrait.isEmpty || !entries.any((n) => n.until != null)
      ? const {}
      : Set.unmodifiable(_seen);
  final _fromPortrait = <String>{};
  bool eligible(TasteNote n) =>
      !_hidden.contains(n.id) &&
      (_entries[n.id]?.locked != true || _fromPortrait.contains(n.id));
  // Inferred listening trends can change while a snapshot is being analyzed.
  // Only explicit edits and previous portrait evidence invalidate that snapshot.
  Object get portraitInputs => (
    Object.hashAllUnordered(_axes.values),
    Object.hashAllUnordered(_hidden),
    Object.hashAllUnordered(_fromPortrait),
    Object.hashAllUnordered(seen),
    Object.hashAllUnordered(
      entries
          .where((n) => n.locked || n.until != null)
          .map((n) => (n.id, n.less, n.locked, n.until, n.kind)),
    ),
  );
  final _hidden = <String>{};
  final _entries = <String, TasteNote>{};
  List<TasteNote> get entries =>
      List.unmodifiable(_entries.values.where((n) => !n.expired));
  Map<String, String> _documents = {};
  Map<String, String> get documents => Map.unmodifiable(_documents);
  Future<void> _writes = Future.value();
  bool _disposed = false, failed = false, _readOnly = false;
  Future<void> flush() => _writes;

  static Future<void> _ensure(Directory dir) async {
    await dir.create(recursive: true);
    if (await FileSystemEntity.type(dir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid journal directory');
    }
  }

  Future<void> load() async {
    final dir = directory;
    if (dir == null) return;
    try {
      if (!await dir.exists()) return;
      await _ensure(dir);
      final file = File(p.join(dir.path, 'MEMORY.md'));
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return;
      if (type != FileSystemEntityType.file ||
          await file.length() > 256 * 1024) {
        throw const FormatException();
      }
      final lines = await file.readAsLines();
      if (lines.isEmpty || lines.first != '# XL Sense · 音乐记忆') {
        throw const FormatException();
      }
      for (final line in lines) {
        final marker = RegExp(r'^<!-- evidence ([a-f0-9]{64}) -->$')
            .firstMatch(line);
        if (marker != null) _seen.add(marker[1]!);
        final stamp = RegExp(r'^<!-- portrait-updated (\S+) -->$')
            .firstMatch(line);
        if (stamp != null) {
          _portraitDate = _savedPortraitDate = DateTime.tryParse(stamp[1]!)
              ?.toLocal();
        }
        if (line.startsWith('<!-- axes ') && line.endsWith(' -->')) {
          try {
            final state = jsonDecode(
              utf8.decode(
                base64Url.decode(line.substring(10, line.length - 4)),
              ),
            );
            final values = (state['items'] as List)
                .map((a) => TasteAxis.read(a))
                .toList();
            _previousPortrait = state['previous'] as String;
            for (final axis in values) {
              _axes[axis.key] = axis;
            }
          } catch (_) {
            _axes.clear();
            _previousPortrait = '';
          }
        }
        if (line.startsWith('> ')) _portrait = line.substring(2);
        final hash = RegExp(r'^<!-- omit ([a-f0-9]{64}) -->$').firstMatch(line);
        if (hash != null) _hidden.add(hash[1]!);
        if (!line.startsWith('- ')) continue;
        final parts = line.substring(2).split(' | ');
        final profile = parts[0] == '画像';
        if ((parts.length != 5 && !(profile && parts.length == 8)) ||
            !validTaste(parts[4]) ||
            !['已锁定', '画像', '自动'].contains(parts[0]) ||
            !['全部', ...senseScenes, ...sensePeriods].contains(parts[1]) ||
            !['多听', '少听'].contains(parts[2]) ||
            !['标签', '歌手'].contains(parts[3]) ||
            (parts[3] == '标签' && !senseTags.contains(parts[4]))) {
          throw const FormatException();
        }
        final note = TasteNote(
          parts[4],
          locked: parts[0] == '已锁定',
          until: parts.length == 8 ? DateTime.parse(parts[5]) : null,
          kind: parts.length == 8 ? parts[6] : '',
          recording: parts.length == 8 ? parts[7] : '',
          scene: parts[1] == '全部' ? '' : parts[1],
          less: parts[2] == '少听',
          tag: parts[3] == '标签',
        );
        if (note.expired) continue;
        if (parts[0] == '画像') _fromPortrait.add(note.id);
        _entries[note.id] = note;
      }
    } on Object {
      _entries.clear();
      _clearProfile();
      _fromPortrait.clear();
      _readOnly = failed = true;
    }
  }

  Future<void> confirm(
    Iterable<TasteNote> choices, {
    String? portrait,
    List<TasteAxis> axes = const [],
    Set<String> seen = const {},
    List<TasteNote> preserve = const [],
  }) {
    if (_readOnly) throw const FormatException('请检查 MEMORY.md 格式');
    final additions = choices.where((n) => !_entries.containsKey(n.id));
    if (_entries.length + additions.length > 192) {
      throw const FormatException('请先精简记忆');
    }
    if (portrait != null) {
      if (portrait.isEmpty) {
        _seen.clear();
      } else {
        _seen.addAll(seen);
        while (_seen.length > 36) {
          _seen.remove(_seen.first);
        }
      }
      if (portrait.isEmpty) {
        _clearProfile();
      } else {
        _previousPortrait = _portrait;
        for (final axis in axes) {
          final old = _axes[axis.key];
          if (old?.manual == true) continue;
          _axes[axis.key] = axis.changedFrom(old?.text ?? '');
        }
      }
      _portrait = portrait;
      _portraitDate = portrait.isEmpty ? null : DateTime.now();
      _entries.removeWhere((id, _) => _fromPortrait.contains(id));
      _fromPortrait.clear();
    }
    for (final n in [...preserve, ...choices]) {
      if (_entries[n.id]?.locked == true || !validTaste(n.value)) continue;
      _hidden.remove(n.id);
      _entries[n.id] = portrait == null ? n.pin(true) : n;
      if (portrait != null && !n.locked) _fromPortrait.add(n.id);
    }
    return _publish();
  }

  Future<void> edit(TasteNote? old, TasteNote? next) {
    if (_readOnly) throw const FormatException('请检查 MEMORY.md 格式');
    if (next != null &&
        (!validTaste(next.value) ||
            (next.tag && !senseTags.contains(next.value)) ||
            (next.scene.isNotEmpty &&
                !senseScenes.contains(next.scene) &&
                !sensePeriods.contains(next.scene)))) {
      throw const FormatException('偏好格式无效');
    }
    if (next != null && old == null && _entries.length >= 192) {
      throw const FormatException('请先精简记忆');
    }
    if (old != null) {
      _seen.clear();
      if (_fromPortrait.remove(old.id)) _clearProfile();
      _entries.remove(old.id);
      if (old.id != next?.id) _hidden.add(old.id);
    }
    if (next != null) {
      if (_fromPortrait.remove(next.id)) _clearProfile();
      _hidden.remove(next.id);
      _entries[next.id] = next;
    }
    return _publish();
  }

  Future<void> refresh(
    List<SenseSong> songs,
    List<SenseEvent> events,
    List<String> rules, {
    DateTime? now,
    Map<(String, String, String, String), int> totals = const {},
  }) {
    final clock = now ?? DateTime.now();
    final local = {
      for (final s in songs)
        if (s.id.startsWith('local:')) s.id: s,
    };
    final days = <String, List<SenseEvent>>{};
    final evidence = <String, Set<String>>{};
    final weights = <String, double>{};
    final candidates = <String, TasteNote>{};
    final recent = <String, int>{};
    final keys = <(String, bool, String), String>{};
    String keyFor(TasteNote n) =>
        keys.putIfAbsent((n.value, n.tag, n.scene), () => n.id);
    for (final e in events) {
      final song = local[e.id];
      if (song == null ||
          e.time.isAfter(clock) ||
          clock.difference(e.time) >= const Duration(days: 90)) {
        continue;
      }
      final day = _day(e.time);
      (days[day] ??= []).add(e);
      final artist = song.artist.trim();
      if (validTaste(artist) &&
          e.weight > 0 &&
          clock.difference(e.time).inDays < 7) {
        recent.update(artist, (v) => v + 1, ifAbsent: () => 1);
      }
      for (final scene in [
        '',
        if (senseScenes.contains(e.scene)) e.scene else sensePeriod(e.time),
      ]) {
        for (final n in [
          if (validTaste(artist)) TasteNote(artist, scene: scene),
          for (final tag in song.tags)
            if (senseTags.contains(tag))
              TasteNote(tag, tag: true, scene: scene),
        ]) {
          final key = keyFor(n);
          candidates[key] = n;
          if (e.weight > 0) (evidence[key] ??= {}).add(day);
          weights[key] = (weights[key] ?? 0) + e.weight;
        }
      }
    }
    final platformDays = <String, List<String>>{};
    for (final row in totals.entries) {
      final (day, artist, scene, reason) = row.key;
      final date = DateTime.tryParse(day);
      if (date == null ||
          date.isAfter(clock) ||
          clock.difference(date).inDays >= 90) {
        continue;
      }
      (platformDays[day] ??= []).add(
        '- $artist · ${scene.isEmpty ? "全部" : scene} · $reason · 权重 ${row.value}',
      );
      for (final scope in ['', if (scene.isNotEmpty) scene]) {
        final n = TasteNote(artist, scene: scope);
        final k = keyFor(n);
        candidates[k] = n;
        weights[k] = (weights[k] ?? 0) + row.value;
        if (row.value > 0) (evidence[k] ??= {}).add(day);
      }
      days.putIfAbsent(day, () => []);
    }
    final sorted =
        weights.keys
            .where((k) => (evidence[k]?.length ?? 0) >= 3 && weights[k]! >= 5)
            .toList()
          ..sort((a, b) => weights[b]!.compareTo(weights[a]!));
    _entries.removeWhere(
      (id, n) => n.expired || (!n.locked && !_fromPortrait.contains(id)),
    );
    final counts = <(String, bool), int>{};
    for (final key in sorted) {
      final n = candidates[key]!;
      final group = (n.scene, n.tag);
      if (_hidden.contains(key) ||
          _entries.containsKey(key) ||
          (counts[group] ?? 0) >= 5) {
        continue;
      }
      counts[group] = (counts[group] ?? 0) + 1;
      _entries[key] = n;
    }
    final top = recent.keys.toList()
      ..sort((a, b) => recent[b]!.compareTo(recent[a]!));
    _documents = {
      'PROFILE.md': [
        '# 音乐画像',
        '',
        '最近七天 · 正向行为',
        for (final a in top.take(8)) '- $a · ${recent[a]} 次',
        '',
        '跨日偏好 · 至少 3 天，累计权重至少 5',
        for (final k in sorted.where((k) => !_hidden.contains(k)).take(32))
          '- ${candidates[k]!.scene.isEmpty ? "全部" : candidates[k]!.scene} · ${candidates[k]!.value} · ${evidence[k]!.length} 天 · 权重 ${weights[k]}',
      ].join('\n'),
      'RULES.md': [
        '# 明确的排除规则',
        '',
        ...rules.map((s) => '- ${s.replaceAll(RegExp(r'[\r\n]'), ' ')}'),
      ].join('\n'),
      for (final entry in days.entries)
        'memories/${entry.key}.md': [
          '# ${entry.key} · 听歌摘要',
          '',
          for (final r in const {
            'listen': '有效收听',
            'completed': '听完',
            'favorite': '收藏',
            'unfavorite': '取消收藏',
            'playlist': '加入歌单',
            'skip': '早跳',
          }.entries)
            if (entry.value.any((e) => e.reason == r.key))
              '- ${r.value} · ${entry.value.where((e) => e.reason == r.key).length} 次',
          if (platformDays.containsKey(entry.key)) ...[
            '',
            '平台行为汇总',
            ...platformDays[entry.key]!,
          ],
          '',
          '本地正向反馈歌手',
          ...entry.value
              .where((e) => e.weight > 0)
              .map((e) => local[e.id]!.artist.trim())
              .where(validTaste)
              .toSet()
              .take(12)
              .map((a) => '- $a'),
        ].join('\n'),
    };
    return _publish();
  }

  final _saved = <String, String>{};
  Future<void> _publish() {
    final dir = directory;
    if (_readOnly) return Future.value();
    _documents['MEMORY.md'] = [
      '# XL Sense · 音乐记忆',
      '',
      if (_portrait.isNotEmpty) ...['## 已确认的音乐画像', '> $_portrait', ''],
      if (_portrait.isNotEmpty && _portraitDate != null)
        '<!-- portrait-updated ${_portraitDate!.toUtc().toIso8601String()} -->',
      if (_axes.isNotEmpty || _previousPortrait.isNotEmpty)
        '<!-- axes ${base64Url.encode(utf8.encode(jsonEncode({"previous": _previousPortrait, "items": _axes.values.map((a) => a.toJson()).toList()})))} -->',
      '## 长期偏好',
      for (final n in entries)
        if (n.scene.isEmpty) _line(n),
      '',
      '## 场景偏好',
      for (final n in entries)
        if (n.scene.isNotEmpty) _line(n),
      '',
      for (final hash in _seen) '<!-- evidence $hash -->',
      for (final key in _hidden) '<!-- omit $key -->',
    ].join('\n');
    final date = _portrait.isEmpty ? null : _portraitDate;
    if (dir == null) _savedPortraitDate = date;
    if (!_disposed) notifyListeners();
    if (dir == null) return Future.value();
    final docs = {..._documents};
    final empty = _entries.isEmpty && _hidden.isEmpty && _portrait.isEmpty;
    final task = _writes.then((_) async {
      if (!await dir.exists() &&
          empty &&
          docs.length == 3 &&
          docs['RULES.md'] == '# 明确的排除规则\n') {
        return;
      }
      await _ensure(dir);
      final daily = Directory(p.join(dir.path, 'memories'));
      await _ensure(daily);
      await for (final f in daily.list(followLinks: false)) {
        final name = p.basename(f.path);
        if (f is File &&
            RegExp(r'^\d{4}-\d\d-\d\d\.md$').hasMatch(name) &&
            !docs.containsKey('memories/$name')) {
          // Only remove our own generated daily notes.
          final header = utf8.encode('# ${name.substring(0, 10)} · 听歌摘要\n');
          final prefix = await f
              .openRead(0, header.length)
              .fold<List<int>>([], (bytes, chunk) => bytes..addAll(chunk));
          if (!listEquals(prefix, header)) continue;
          await f.delete();
          _saved.remove('memories/$name');
        }
      }
      for (final item in docs.entries) {
        if (_saved[item.key] == item.value) continue;
        final dest = File(p.join(dir.path, item.key));
        final temp = await dest.parent.createTemp('.write-');
        try {
          final f = File(p.join(temp.path, 'note'));
          await f.writeAsString('${item.value}\n', flush: true);
          await f.rename(dest.path);
          _saved[item.key] = item.value;
        } finally {
          await temp.delete(recursive: true);
        }
      }
      if (_savedPortraitDate != date && _portraitDate == date) {
        _savedPortraitDate = date;
        if (!_disposed) notifyListeners();
      }
      if (failed) {
        failed = false;
        if (!_disposed) notifyListeners();
      }
    });
    _writes = task.catchError((Object _) {
      failed = true;
      if (!_disposed) notifyListeners();
    });
    return task;
  }

  String _line(TasteNote n) =>
      '- ${_fromPortrait.contains(n.id)
          ? "画像"
          : n.locked
          ? "已锁定"
          : "自动"} | ${n.scene.isEmpty ? "全部" : n.scene} | ${n.less ? "少听" : "多听"} | ${n.tag ? "标签" : "歌手"} | ${n.value}${n.until == null ? '' : ' | ${n.until!.toUtc().toIso8601String()} | ${n.kind} | ${n.recording}'}';
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

typedef TasteSeed = ({
  TasteNote note,
  int favorites,
  int playlists,
  int recent,
  int tracks,
});

/// One vote per recording, even when present on multiple services.
List<TasteSeed> seedTaste(Iterable<SenseSong> songs) {
  final groups = <(bool, String), Map<String, int>>{};
  final labels = <(bool, String), String>{};
  for (final s in songs) {
    if (s.title.trim().isEmpty) continue;
    final local = s.id.startsWith('local:');
    if (!local && !s.favorite && !s.inPlaylist && !s.recent) continue;
    final artist = s.artist.trim();
    final key = jsonEncode([
      artist.toLowerCase(),
      s.title.trim().toLowerCase(),
    ]);
    final flags =
        (s.favorite ? 4 : 0) | (s.inPlaylist ? 2 : 0) | (s.recent ? 1 : 0);
    for (final (tag, name) in [
      if (validTaste(artist) &&
          !{
            '未知歌手',
            '未知艺术家',
            'unknown',
            'unknown artist',
          }.contains(artist.toLowerCase()))
        (false, artist),
      for (final t in s.tags)
        if (senseTags.contains(t)) (true, t),
    ]) {
      final group = (tag, name.toLowerCase());
      labels[group] = name;
      final recordings = groups[group] ??= {};
      recordings[key] = (recordings[key] ?? 0) | flags;
    }
  }
  final result = <TasteSeed>[];
  for (final e in groups.entries) {
    int count(int bit) => e.value.values.where((v) => v & bit != 0).length;
    if (e.value.length < 2 && count(4) == 0 && count(2) == 0) continue;
    result.add((
      note: TasteNote(labels[e.key]!, tag: e.key.$1),
      favorites: count(4),
      playlists: count(2),
      recent: count(1),
      tracks: e.value.length,
    ));
  }
  int score(TasteSeed s) =>
      s.favorites * 5 + s.playlists * 3 + s.recent * 2 + s.tracks.clamp(0, 5);
  result.sort((a, b) => score(b).compareTo(score(a)));
  return [
    ...result.where((s) => !s.note.tag).take(10),
    ...result.where((s) => s.note.tag).take(6),
  ];
}
