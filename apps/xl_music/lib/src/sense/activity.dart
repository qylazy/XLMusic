part of 'controller.dart';

/// Ephemeral, user-visible activity. Never persist drafts or use them for
/// catalog requests. Only the completed, validated response can start a search.
class SenseActivity extends ChangeNotifier {
  SenseActivity(
    this.request,
    this.english, {
    this.similarShortcut = false,
    this.discoverShortcut = false,
  });
  final bool similarShortcut;
  final bool discoverShortcut;
  final String request;
  final bool english;
  final steps = <String>[];
  final failedSteps = <int>{};
  String pendingCredit = '';
  void markFailure() => failedSteps.add(steps.length);
  int matchedCount = 0;
  final candidates = <String, String>{};
  late final _drafts = _DraftSongs(this);
  void preview(String delta) => _drafts.add(delta);
  void resetDrafts() {
    _drafts._buffer = '';
    pendingCredit = '';
  }

  // Count public output only. Never render raw JSON or private reasoning.
  int _characters = 0;
  bool _accepted = false;
  int? _attempt;
  void connectionAttempt(int attempt) {
    if (done) return;
    _attempt = attempt;
    notifyListeners();
  }

  final _refresh = Stopwatch();
  String get responseHint {
    if (_characters > 0) {
      return english
          ? 'Received $_characters characters'
          : '已收到 $_characters 个字符';
    }
    if (_accepted) return english ? 'Request accepted' : '模型已接收请求';
    return switch (_attempt) {
      null => '',
      0 => english ? 'Waiting for a reply' : '已连接，等待回复',
      1 => english ? 'Connecting' : '正在连接 AI 服务',
      final n => english ? 'Reconnecting · attempt $n' : '正在重连 · 第 $n 次尝试',
    };
  }

  void accepted() {
    if (done || _accepted) return;
    _accepted = true;
    notifyListeners();
  }

  void receive(String delta) {
    if (done || delta.isEmpty) return;
    final first = _characters == 0;
    _characters += delta.runes.length;
    if (!first && _refresh.elapsedMilliseconds < 200) return;
    _refresh
      ..reset()
      ..start();
    notifyListeners();
  }

  void _resetResponse() {
    _refresh.stop();
    _accepted = false;
    _attempt = null;
    _characters = 0;
  }

  String status = '', detail = '';
  bool done = false, failed = false, canRetry = false;
  int tokens = 0;
  bool estimated = false;

  void step(String label, [String subtitle = '']) {
    if (done) return;
    if (status != label) {
      _resetResponse();
      if (status.isNotEmpty) steps.add(status);
    }
    status = label;
    detail = subtitle;
    notifyListeners();
  }

  void finish(int count, {bool failed = false, bool fallback = false}) {
    if (done) return;
    if (failed) markFailure();
    this.failed = failed;
    canRetry = failed || fallback;
    _resetResponse();
    done = true;
    if (status.isNotEmpty) steps.add(status);
    detail = '';
    status = failed
        ? (english ? 'Selection interrupted' : '选歌中断')
        : fallback && count == 0
        ? (english ? 'No matching songs' : '本次未选到歌曲')
        : fallback
        ? (english ? 'Local selection · $count tracks' : '已转为本地选歌 · $count 首')
        : (english ? '$count tracks selected' : '已选出 $count 首歌');
    notifyListeners();
  }
}

// Preview only recognizable song rows. Leave partial JSON escapes, metadata,
// tool events and reasoning events out of the presentation layer.
class _DraftSongs {
  _DraftSongs(this.activity);
  final SenseActivity activity;
  String _buffer = '';
  static final _row = RegExp(
    r'\[\s*"([^"\\]{1,64})"\s*,\s*"([^"\\]{1,64})"\s*,\s*"([^"\\\r\n]{0,160})',
  );
  static final _credit = RegExp(
    r'\[\s*"([^"\\\r\n]{1,64})(?:"\s*(?:,\s*(?:"([^"\\\r\n]{0,64})"?\s*,?\s*)?)?)?$',
  );

  void add(String delta) {
    if (activity.done || _buffer.length + delta.length > 16000) return;
    _buffer += delta;
    var start = 0;
    var changed = false;
    for (final match in _row.allMatches(_buffer)) {
      start = match.start;
      final title = match[1]!, artist = match[2]!, reason = match[3]!;
      if (!validSenseCredit(title) || !validSenseCredit(artist)) continue;
      final key = '$title · $artist';
      if (activity.candidates[key] == reason ||
          activity.candidates.length >= 41) {
        continue;
      }
      activity.candidates[key] = reason;
      changed = true;
    }
    _buffer = _buffer.substring(start);
    final partial = _credit.firstMatch(_buffer);
    final pending = partial == null
        ? ''
        : [
            partial[1]!,
            if (partial[2]?.isNotEmpty == true) partial[2]!,
          ].join(' · ');
    if (changed || activity.pendingCredit != pending) {
      activity.pendingCredit = pending;
      activity.step(activity.status);
    }
  }
}
