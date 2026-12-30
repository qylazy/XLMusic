import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../accounts/connection.dart';
import '../ai/ai_connections.dart';
import 'storage.dart';

typedef SenseTarget = ({
  AiProvider provider,
  String model,
  String baseUrl,
  String effort,
});

SenseTarget senseTarget(AiConnections ai) {
  final state = ai.state(ai.selected);
  return (
    provider: ai.selected,
    model: state.model,
    baseUrl: state.baseUrl,
    effort: state.effort,
  );
}

/// The local-day allowance applies to Sense requests only. No prompts,
/// responses, track details or provider credentials are stored here.
final class SenseBudget extends ChangeNotifier {
  SenseBudget(
    Directory? root, {
    DateTime Function()? clock,
    this.localTest = const bool.fromEnvironment('XL_SENSE_LOCAL_TEST'),
  }) : _path = root == null ? null : p.join(root.path, 'sense-budget.json'),
       _clock = clock ?? DateTime.now;

  // Use an explicit label on disk so corrupt negative limits fail closed.
  static const unlimited = -2;
  static const defaultLimit = 1000000;
  static const limits = [defaultLimit, 5000000, 10000000, unlimited];
  static bool validLimit(int value) =>
      value == 0 || value >= _minimumOutput + _overhead;
  static const _minimumOutput = 384;
  static const _overhead = 32;
  int? get availablePromptBytes =>
      _limit == unlimited ? null : _limit - used - _overhead - _minimumOutput;

  final String? _path;
  final DateTime Function() _clock;
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  Future<void> flush() => _writes;
  bool _disposed = false;
  bool _running = false;
  int _day = 0, _used = 0, _calls = 0, _reserved = 0;
  final bool localTest;
  int _standardLimit = defaultLimit;
  late int _limit = localTest ? unlimited : _standardLimit;
  bool _estimated = false;

  int get _today {
    final now = _clock().toLocal();
    return now.year * 10000 + now.month * 100 + now.day;
  }

  int get used => _today == _day ? _used + _reserved : 0;
  int get calls => _today == _day ? _calls + (_reserved > 0 ? 1 : 0) : 0;
  int get limit => _limit;
  bool get enabled => _limit != 0;
  bool get estimated => _today == _day && (_estimated || _reserved > 0);

  bool _canReserve(int reservation) =>
      _limit == unlimited || reservation <= _limit - _used;

  void _rollOver() {
    final today = _today;
    if (_day == today) return;
    _day = today;
    _used = _calls = _reserved = 0;
    _estimated = false;
  }

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    _rollOver();
    final path = _path;
    if (path == null) return;
    try {
      final kind = await FileSystemEntity.type(path, followLinks: false);
      if (kind == FileSystemEntityType.notFound) return;
      final raw = await readSenseFile(path, limit: 1024);
      if (raw
          case {
            'day': final int day,
            'limit': final limit,
            'used': final int used,
            'calls': final int calls,
            'estimated': final bool estimated,
          }
          when used >= 0 && calls >= 0) {
        int decodeLimit(Object? value) => switch (value) {
          'unlimited' => unlimited,
          int value when validLimit(value) => value,
          _ => throw const FormatException(),
        };
        _standardLimit = decodeLimit(limit);
        _limit = localTest && _standardLimit != 0
            ? decodeLimit(raw['testLimit'] ?? 'unlimited')
            : _standardLimit;
        if (day == _day) {
          _used = used;
          _calls = calls;
          _estimated = estimated;
        }
      } else {
        throw const FormatException();
      }
    } catch (_) {
      // Do not silently restore a paid allowance from unreadable metadata.
      _limit = 0;
    } finally {
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setLimit(int value) async {
    if (value != unlimited && !validLimit(value)) {
      throw ArgumentError.value(value, 'limit');
    }
    await load();
    if (_disposed) return;
    _rollOver();
    if (!localTest || value == 0 || _standardLimit == 0) {
      _standardLimit = localTest && value != 0 ? defaultLimit : value;
    }
    _limit = value;
    await _persist();
  }

  Future<void> _persist() async {
    final path = _path;
    if (path != null) {
      final data = <String, dynamic>{
        'day': _day,
        'limit': _standardLimit == unlimited ? 'unlimited' : _standardLimit,
        if (localTest) 'testLimit': _limit == unlimited ? 'unlimited' : _limit,
        'used': _used + _reserved,
        'calls': _calls + (_reserved > 0 ? 1 : 0),
        'estimated': _estimated || _reserved > 0,
      };
      final saved = _writes.then(
        (_) => writeSenseFile(path, data, limit: 1024),
      );
      _writes = saved.catchError((Object _) {});
      try {
        await saved;
      } on FileSystemException {
        _limit = 0;
        if (!_disposed) notifyListeners();
        throw AiException.storage;
      }
    }
    if (!_disposed) notifyListeners();
  }

  Future<String> generate(
    AiConnections ai,
    String prompt,
    AccountOperation op, {
    SenseTarget? expected,
    AiPurpose purpose = AiPurpose.general,
    int minimumOutput = _minimumOutput,
    int keepAvailable = 0,
    void Function(String delta)? onText,
    void Function()? onAccepted,
    void Function(int)? onConnectionAttempt,
    bool Function()? valid,
    void Function(int tokens, bool estimated)? onUsage,
  }) async {
    await load();
    op.check();
    if (_disposed) throw AiException.cancelled;
    if (_running) throw AiException.busy;
    _rollOver();
    // Keep the transport limit separate from the in-flight accounting estimate.
    final bytes = utf8.encode(prompt).length;
    final input = _overhead + bytes;
    final configuredLimit = _limit;
    final output = configuredLimit == unlimited
        ? null
        : configuredLimit - _used - keepAvailable - input;
    if (output != null && output < minimumOutput) {
      throw StateError('今日 AI 额度不足');
    }
    // Never send a multi-million daily allowance as a single model output limit.
    final responseLimit = output?.clamp(
      0,
      minimumOutput > 12000 ? minimumOutput : 12000,
    );
    final reservation = input + (responseLimit ?? 0);
    _running = true;
    final meter = AiUsageMeter(
      maxOutputTokens: responseLimit,
      allowLargeInput: localTest && configuredLimit == unlimited,
      onText: onText,
      onAccepted: onAccepted,
      onConnectionAttempt: onConnectionAttempt,
    );
    final day = _day;
    String? result;
    try {
      await ai.load();
      op.check();
      if (_disposed) throw AiException.cancelled;
      if (day != _day ||
          configuredLimit != _limit ||
          !_canReserve(reservation)) {
        throw StateError('今日 AI 额度不足');
      }
      if (expected != null && senseTarget(ai) != expected) {
        throw AiException.needsSetup;
      }
      final provider = ai.selected;
      final state = ai.state(provider);
      if (!state.configured) throw AiException.needsSetup;
      _reserved = reservation;
      await _persist();
      op.check();
      if (_disposed) throw AiException.cancelled;
      if (day != _day ||
          configuredLimit != _limit ||
          !_canReserve(reservation) ||
          _today != day) {
        throw StateError('今日 AI 额度不足');
      }
      if (ai.selected != provider ||
          (expected != null && senseTarget(ai) != expected)) {
        throw AiException.needsSetup;
      }
      if (valid?.call() == false) throw AiException.cancelled;
      result = await ai.generate(
        prompt,
        provider: provider,
        purpose: purpose,
        cancellation: op,
        expected: state.model.isEmpty
            ? null
            : (model: state.model, baseUrl: state.baseUrl),
        meter: meter,
      );
      return result;
    } finally {
      try {
        if (_day == day && _reserved > 0) {
          _reserved = 0;
          if (meter.sent) {
            _calls++;
            final total = meter.total;
            _estimated |= total == null;
            // Keep the reservation for an interrupted request of unknown size.
            final tokens =
                total ??
                (result == null
                    ? reservation
                    : _overhead +
                          ((bytes + utf8.encode(result).length + 1) ~/ 2));
            _used += tokens;
            onUsage?.call(tokens, total == null);
          }
          await _persist();
        }
      } finally {
        _running = false;
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
