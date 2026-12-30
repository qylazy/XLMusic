import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'release_feed.dart';
import 'windows_update.dart';

enum UpdatePhase { idle, checking, current, available, installing, error }

typedef UpdateCall = Future<Object?> Function(
  String method,
  Map<String, Object>? args,
);

/// One scheduler for the life of the player. Only consent and dates are
/// persisted here. An access token is read on demand and never retained.
final class UpdateController extends ChangeNotifier {
  UpdateController(
    Directory root, {
    UpdateFeed? feed,
    UpdateCall? call,
    DateTime Function()? clock,
    this.onNewVersion,
  }) : _file = File(p.join(root.path, 'update-check-v1.json')),
       _feed = feed ?? GitHubReleaseFeed(),
       _clock = clock ?? DateTime.now,
       _invoke =
           call ??
           (Platform.isWindows
               ? windowsUpdateCall
               : _channel.invokeMethod<Object?>),
       _native = call == null;

  static const _channel = MethodChannel('com.xinglanzhenke.xlmusic/updates');
  static const interval = Duration(hours: 24);
  static const startupDelay = Duration(seconds: 15);
  final File _file;
  final UpdateFeed _feed;
  final UpdateCall _invoke;
  final bool _native;
  final DateTime Function() _clock;
  final void Function(String version)? onNewVersion;

  Timer? _timer;
  bool _disposed = false;
  Future<void>? _initializing;
  Future<void> _writes = Future.value();
  bool _automatic = true;
  bool _installer = false;
  bool _connected = false;
  DateTime? _checked;
  String? _notified;
  UpdatePhase _phase = UpdatePhase.idle;
  UpdateIssue? _issue;
  AvailableUpdate? _release;
  bool get automatic => _automatic;
  bool get canInstall => _installer;
  bool get connected => !private || _connected;
  bool get private => _feed.private;
  String get repository => _feed.repository;
  DateTime? get checked => _checked;
  UpdatePhase get phase => _phase;
  bool get ready => !_disposed && _loaded;
  bool _loaded = false;
  bool get busy =>
      !ready ||
      phase == UpdatePhase.checking ||
      phase == UpdatePhase.installing;
  UpdateIssue? get issue => _issue;
  AvailableUpdate? get release => _release;

  Future<void> load() => _initializing ??= _load();

  Future<void> _load() async {
    try {
      if (await _file.length() < 4096) {
        final saved = jsonDecode(await _file.readAsString());
        // Retain an opt-out when migrating the official private channel.
        if (saved is Map &&
            !private &&
            repository == 'qylazy/XLMusic' &&
            saved['private'] == true &&
            const {
              'QingyChen/XLMusic',
              'qylazy/XLMusic',
            }.contains(saved['repo'])) {
          _automatic = saved['automatic'] != false;
        }
        if (saved is Map &&
            saved['repo'] == repository &&
            saved['private'] == private) {
          _automatic = saved['automatic'] != false;
          _connected = saved['connected'] == true;
          _notified = saved['notified'] is String
              ? saved['notified'] as String
              : null;
          if (saved['checked'] case final String iso) {
            final time = DateTime.tryParse(iso);
            if (time != null && !time.isAfter(_clock())) _checked = time;
          }
        }
      }
    } on FileSystemException {
      // No schedule yet on first launch.
    } on FormatException {
      // Recover from truncated preferences without attempting a private read.
    }
    if (_disposed) return;
    if (_native && Platform.isMacOS) _channel.setMethodCallHandler(_event);
    try {
      _installer = await _invoke('available', null) == true;
    } catch (_) {
      _installer = false;
    }
    if (_disposed) return;
    _loaded = true;
    _schedule();
    notifyListeners();
  }

  Future<void> _event(MethodCall call) async {
    if (_disposed || _phase != UpdatePhase.installing) return;
    if (call.method == 'failed' ||
        (call.method == 'finished' &&
            call.arguments is Map &&
            call.arguments['failed'] == true)) {
      _fail(UpdateIssue.installation);
    } else if (call.method == 'finished') {
      _set(UpdatePhase.available);
    }
  }

  void _set(UpdatePhase phase, [UpdateIssue? issue]) {
    if (_disposed) return;
    _phase = phase;
    _issue = issue;
    notifyListeners();
  }

  void _fail(UpdateIssue issue) {
    _set(UpdatePhase.error, issue);
  }

  void _schedule() {
    _timer?.cancel();
    if (!_automatic || _disposed || !connected || !_loaded) return;
    final retry =
        _issue == UpdateIssue.network || _issue == UpdateIssue.rateLimit;
    final cadence = retry ? const Duration(hours: 1) : interval;
    final delay = _checked?.add(cadence).difference(_clock()) ?? Duration.zero;
    _timer = Timer(delay < startupDelay ? startupDelay : delay, () {
      if (!busy) {
        unawaited(check(background: true));
      } else {
        _schedule();
      }
    });
  }

  Future<void> _persist() {
    final content = jsonEncode({
      'repo': repository,
      'private': private,
      'automatic': _automatic,
      'connected': _connected,
      'checked': _checked?.toUtc().toIso8601String(),
      'notified': _notified,
    });
    return _writes = _writes.then((_) async {
      final temp = File('${_file.path}.tmp');
      try {
        await temp.writeAsString(content, flush: true);
        await temp.rename(_file.path);
      } on FileSystemException {
        _fail(UpdateIssue.storage);
      }
    });
  }

  Future<void> setAutomatic(bool enabled) async {
    if (busy || _automatic == enabled) return;
    _automatic = enabled;
    _schedule();
    notifyListeners();
    await _persist();
  }

  Future<void> openCredentialPage() async {
    if (busy || !private) return;
    try {
      await _invoke('openCredentialPage', null);
    } catch (_) {
      _fail(UpdateIssue.repository);
    }
  }

  Future<void> disconnect() async {
    if (busy || !private) return;
    _timer?.cancel();
    _set(UpdatePhase.checking);
    try {
      await _invoke('deleteCredential', null);
      _connected = false;
      _checked = null;
      _release = null;
      _notified = null;
      _set(UpdatePhase.idle);
      await _persist();
    } catch (_) {
      _fail(UpdateIssue.storage);
      _schedule();
    }
  }

  Future<String?> _credential() async {
    if (!private) return null;
    try {
      final value = await _invoke('readCredential', null);
      if (value is String && GitHubReleaseFeed.validToken(value)) return value;
      throw const UpdateException(UpdateIssue.credential);
    } on UpdateException {
      rethrow;
    } catch (_) {
      throw const UpdateException(UpdateIssue.storage);
    }
  }

  Future<void> check({bool background = false, String? connect}) async {
    if (busy || background && (!_automatic || !connected)) return;
    if (connect != null &&
        (!private || !GitHubReleaseFeed.validToken(connect))) {
      _fail(UpdateIssue.credential);
      return;
    }
    _timer?.cancel();
    _set(UpdatePhase.checking);
    try {
      final token = connect ?? await _credential();
      if (_disposed) return;
      AvailableUpdate? latest;
      var unpublished = false;
      try {
        latest = await _feed.latest(token);
      } on UpdateException catch (e) {
        if (e.issue != UpdateIssue.noRelease) rethrow;
        unpublished = true;
      }
      if (_disposed) return;
      if (connect != null) {
        // Replace a working credential only after GitHub proves repository access.
        try {
          await _invoke('writeCredential', {'token': connect});
        } catch (_) {
          throw const UpdateException(UpdateIssue.storage);
        }
      }
      if (_disposed) return;
      _connected = private;
      _checked = _clock();
      _release = latest;
      _set(
        latest == null ? UpdatePhase.current : UpdatePhase.available,
        unpublished ? UpdateIssue.noRelease : null,
      );
      if (latest != null && _notified != latest.version) {
        _notified = latest.version;
        if (background) onNewVersion?.call(latest.version);
      }
    } on UpdateException catch (e) {
      if (connect == null) {
        _checked = _clock();
        _release = null;
      }
      _fail(e.issue);
    } catch (_) {
      if (connect == null) {
        _checked = _clock();
        _release = null;
      }
      _fail(UpdateIssue.network);
    } finally {
      if (!_disposed) {
        await _persist();
        _schedule();
      }
    }
  }

  /// Invoked only by the install button. Even after a successful automatic
  /// check, fetch the signed metadata again before starting the installer.
  Future<void> install() async {
    final target = _release;
    if (busy ||
        target == null ||
        phase != UpdatePhase.available ||
        !_installer) {
      return;
    }
    _set(UpdatePhase.installing);
    try {
      final credential = await _credential();
      if (_disposed) return;
      final arguments = await _feed.installer(target, credential);
      if (_disposed) return;
      await _invoke('install', arguments);
      // Android opens a system confirmation screen. If the user cancels,
      // leave the button ready. Sparkle reports completion asynchronously.
      if (arguments['format'] == 'apk') _set(UpdatePhase.available);
    } on UpdateException catch (e) {
      _fail(e.issue);
    } on PlatformException catch (e) {
      _fail(switch (e.code) {
        'credential' => UpdateIssue.credential,
        'busy' => UpdateIssue.busy,
        'asset' => UpdateIssue.asset,
        'network' => UpdateIssue.network,
        'unavailable' => UpdateIssue.unsupported,
        _ => UpdateIssue.installation,
      });
    } catch (_) {
      _fail(UpdateIssue.installation);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_native && Platform.isMacOS) _channel.setMethodCallHandler(null);
    super.dispose();
  }
}
