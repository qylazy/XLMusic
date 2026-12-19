import 'package:flutter/services.dart';

import 'player_preferences.dart';

/// The macOS host registers only the configured chords, and posts notifications
/// only for events emitted by the active player.
class DesktopControls {
  static const _channel = MethodChannel('com.xinglanzhenke.xlmusic/controls');

  void listen(void Function(PlayerCommand) handler) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'shortcut') return;
      final command = PlayerCommand.values.asNameMap()[call.arguments];
      if (command != null) handler(command);
    });
  }

  void stopListening() => _channel.setMethodCallHandler(null);

  Future<void> setBackground(bool enabled) =>
      _channel.invokeMethod<void>('background', enabled);

  Future<bool> requestNotifications() async =>
      await _channel.invokeMethod<bool>('authorizeNotifications') == true;

  Future<void> notifyTrack(String title, String artist) => _channel
      .invokeMethod<void>('nowPlaying', {'title': title, 'artist': artist});

  Future<void> reveal() => _channel.invokeMethod<void>('reveal');

  Future<void> pauseShortcuts(bool paused) =>
      _channel.invokeMethod<void>('pauseShortcuts', paused);

  Future<void> setShortcut(
    PlayerCommand command,
    ShortcutBinding? binding,
  ) async {
    try {
      await _channel.invokeMethod<void>('setShortcut', {
        'command': command.index,
        'name': command.name,
        'binding': binding?.toJson(),
      });
    } on PlatformException catch (error) {
      throw StateError(switch (error.code) {
        'occupied' => '此全局快捷键已被系统或其他应用占用',
        'unsupported' => 'macOS 无法注册这个键，请使用字母、数字、方向键或功能键',
        _ => '无法设置全局快捷键',
      });
    }
  }
}
