part of 'ai_connections.dart';

enum AiPurpose {
  general('AI 请求', 'AI request'),
  test('连接测试', 'Connection test'),
  classify('歌曲分类', 'Classification'),
  intent('理解选歌要求', 'Interpret request'),
  digest('曲库提炼', 'Library analysis'),
  choose('AI 选歌', 'Song selection'),
  refill('补选歌曲', 'Additional picks'),
  manual('歌单排序', 'Mix ranking'),
  daily('每日推荐', 'Daily mix'),
  portrait('音乐画像', 'Music profile'),
  batch('画像分批分析', 'Profile batch'),
  dialogue('画像对话', 'Profile conversation'),
  followUp('记忆追问', 'Learning follow-up'),
  interaction('AI 互动', 'AI chat');

  const AiPurpose(this.zh, this.en);
  final String zh, en;
}

enum AiOutcome { success, failed, cancelled }

class AiUsageRow {
  const AiUsageRow(
    this.time,
    this.provider,
    this.model,
    this.purpose,
    this.outcome,
    this.tokens,
    this.estimated,
  );
  final DateTime time;
  final AiProvider provider;
  final String model;
  final AiPurpose purpose;
  final AiOutcome outcome;
  final int? tokens;
  final bool estimated;
  List<Object?> encode() => [
    time.millisecondsSinceEpoch,
    provider.name,
    model,
    purpose.name,
    outcome.name,
    tokens,
    estimated,
  ];
  static AiUsageRow? decode(String line) {
    try {
      if (jsonDecode(line) case [
        int ms,
        String provider,
        String model,
        String purpose,
        String status,
        final count,
        bool estimated,
      ]) {
        if (count != null && (count is! int || count < 0)) return null;
        return AiUsageRow(
          DateTime.fromMillisecondsSinceEpoch(ms),
          AiProvider.values.byName(provider),
          model,
          AiPurpose.values.byName(purpose),
          AiOutcome.values.byName(status),
          count as int?,
          estimated,
        );
      }
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
    return null;
  }
}

/// Append only metering metadata. Expiry uses elapsed time, not calendar months.
/// Runs under the same writer lock as the provider operation.
class AiUsageHistory extends ChangeNotifier {
  AiUsageHistory._(this._store, this._clock);
  final _AiStorage _store;
  final DateTime Function() _clock;
  static const retention = Duration(days: 30);
  File get _file => File(p.join(_store._root.path, 'requests.jsonl'));
  final _rows = <AiUsageRow>[];
  bool failed = false, _disposed = false;
  // The store outlives individual request and view zones.
  final _owner = Zone.current;
  Timer? _expiry;
  DateTime get _cutoff => _clock().subtract(retention);
  List<AiUsageRow> get rows {
    final cutoff = _cutoff;
    return _rows.reversed
        .where((r) => r.time.isAfter(cutoff))
        .toList(growable: false);
  }

  void _arm() {
    _expiry?.cancel();
    if (_disposed || _rows.isEmpty) return;
    final delay = _rows.first.time.add(retention).difference(_clock());
    _expiry = _owner.createTimer(
      delay.isNegative ? Duration.zero : delay,
      () => unawaited(refresh()),
    );
  }

  Future<void> refresh() async {
    if (_disposed) return;
    try {
      if (await _file.exists()) await _store.exclusive(_read);
    } catch (_) {
      failed = true;
      if (!_disposed) {
        _expiry?.cancel();
        _expiry = _owner.createTimer(
          const Duration(minutes: 1),
          () => unawaited(refresh()),
        );
      }
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _read() async {
    final file = _file;
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    final cutoff = _cutoff;
    final kept = <AiUsageRow>[];
    var prune = false;
    await for (final line
        in file
            .openRead()
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      final row = AiUsageRow.decode(line);
      if (row == null || !row.time.isAfter(cutoff)) {
        prune = true;
        continue;
      }
      kept.add(row);
    }
    kept.sort((a, b) => a.time.compareTo(b.time));
    _rows
      ..clear()
      ..addAll(kept);
    if (prune) {
      final temp = File('${file.path}.tmp-${newAiHostId().substring(9)}');
      try {
        await temp.writeAsString(
          kept.map((e) => '${jsonEncode(e.encode())}\n').join(),
          flush: true,
        );
        await temp.rename(file.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    }
    failed = false;
    _arm();
  }

  Future<void> _append(AiUsageRow row) async {
    try {
      if (_rows.isNotEmpty && !_rows.first.time.isAfter(_cutoff)) await _read();
      final file = _file;
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.file &&
          type != FileSystemEntityType.notFound) {
        throw const FileSystemException();
      }
      await file.writeAsString(
        '${jsonEncode(row.encode())}\n',
        mode: FileMode.append,
        flush: true,
      );
      _rows.add(row);
      failed = false;
      _arm();
    } catch (_) {
      failed = true;
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    super.dispose();
  }
}
