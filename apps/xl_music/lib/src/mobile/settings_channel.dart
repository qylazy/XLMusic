import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../diagnostic_log.dart';
import 'neon.dart';

/// Shared Android mobile MethodChannel for settings, overlay, permissions,
/// battery optimization, releases, and diagnostic log export.
const mobileSettingsChannel = MethodChannel('com.xinglanzhenke.xlmusic/mobile');

/// Typed bridge over [mobileSettingsChannel] for settings and overlay features.
///
/// Methods supported by the Android host:
/// - `overlayAccess` () -> `bool`
/// - `requestOverlayAccess` () -> `bool`
/// - `resetOverlay` () -> `bool`
/// - `appSettings` () -> `bool`
/// - `notifier` () -> `bool`
/// - `notifierAccess` () -> `bool`
/// - `notificationSettings` () -> `bool`
/// - `releases` () -> `bool`
/// - `batterySettings` () -> `bool`
/// - `batteryExempt` () -> `bool`
/// - `exportLog` (`{'bytes': Uint8List}`) -> `bool`
///
/// Every call catches [MissingPluginException] and [PlatformException] cleanly
/// without leaking sensitive payloads or crashing non-Android / test hosts.
final class MobileSettingsBridge {
  const MobileSettingsBridge([MethodChannel channel = mobileSettingsChannel])
    : _channel = channel;

  final MethodChannel _channel;

  Future<bool?> _queryBool(String method, [Object? arguments]) async {
    try {
      final result = await _channel.invokeMethod<Object?>(method, arguments);
      return result is bool ? result : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> _invokeBool(String method, [Object? arguments]) async {
    try {
      final result = await _channel.invokeMethod<Object?>(method, arguments);
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Checks whether Android "Display over other apps" permission is granted.
  /// Returns `null` when the mobile channel is unavailable.
  Future<bool?> overlayAccess() => _queryBool('overlayAccess');

  /// Opens the Android overlay permission screen on demand.
  Future<bool> requestOverlayAccess() => _invokeBool('requestOverlayAccess');

  /// Resets the native Android overlay window position and size to defaults.
  Future<bool> resetOverlay() => _invokeBool('resetOverlay');

  /// Opens the Android system application settings screen for XLMusic.
  Future<bool> appSettings() => _invokeBool('appSettings');

  /// Requests or checks Android notification permission (`POST_NOTIFICATIONS`)
  /// on demand. Returns `null` when the mobile channel is unavailable.
  Future<bool?> notifier() => _queryBool('notifier');

  /// Reads both app and channel permission without showing a system prompt.
  Future<bool?> notifierAccess() => _queryBool('notifierAccess');

  Future<bool> notificationSettings() => _invokeBool('notificationSettings');

  /// Opens the official GitHub Releases page for XLMusic in the system browser.
  Future<bool> releases() => _invokeBool('releases');

  /// Opens Android battery optimization settings for background playback.
  Future<bool> batterySettings() => _invokeBool('batterySettings');

  /// Checks whether XLMusic is exempted from Android battery optimization.
  /// Returns `null` when the mobile channel is unavailable.
  Future<bool?> batteryExempt() => _queryBool('batteryExempt');

  /// Exports diagnostic log [bytes] via Android share / document picker.
  /// Returns `null` when the mobile channel is unavailable.
  Future<bool?> exportLog(Uint8List bytes) {
    if (bytes.isEmpty) return Future<bool?>.value(false);
    return _queryBool('exportLog', <String, Object?>{'bytes': bytes});
  }
}

/// Runs an asynchronous settings mutation safely, logging any unexpected error
/// to [diagnosticLog] and surfacing a concise floating toast without exposing
/// raw stack traces or sensitive fields.
Future<void> mobileSettingsGuard(
  BuildContext context,
  Future<void> Function() action, {
  String? fallbackMessage,
}) async {
  try {
    await action();
  } catch (error, stack) {
    diagnosticLog.record(
      DiagnosticEvent.actionFailed,
      error: error,
      stack: stack,
    );
    if (!context.mounted) return;
    final text = _safeSettingsErrorText(context, error, fallbackMessage);
    showNeonToast(context, text, tone: NeonNoticeTone.danger);
  }
}

String _safeSettingsErrorText(
  BuildContext context,
  Object error,
  String? fallback,
) {
  if (error is StateError) {
    final msg = error.message.trim();
    if (msg.isNotEmpty &&
        msg.length <= 120 &&
        !msg.contains('\n') &&
        !msg.contains('://')) {
      return msg;
    }
  }
  return fallback ??
      tr(context, '操作未能完成，请稍后重试', 'Could not complete that action. Try again.');
}

/// Human-readable binary byte size formatted cleanly for tabular display.
String formatMobileBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}
