import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'design.dart';

enum StartPage {
  home('主页', 'Home'),
  nowPlaying('播放页', 'Now playing'),
  library('本地音乐', 'Local music'),
  favorites('我喜欢的', 'Favorites'),
  playlists('歌单', 'Playlists');

  const StartPage(this.zh, this.en);
  final String zh, en;
}

enum PlayerCommand {
  toggle('播放 / 暂停', 'Play / pause'),
  previous('上一曲', 'Previous track'),
  next('下一曲', 'Next track'),
  volumeUp('增大音量', 'Volume up'),
  volumeDown('减小音量', 'Volume down'),
  favorite('收藏 / 取消收藏', 'Toggle favorite'),
  search('快捷搜索', 'Quick search');

  const PlayerCommand(this.zh, this.en);
  final String zh, en;
}

@immutable
class ShortcutBinding {
  const ShortcutBinding(this.key, this.physical, this.modifiers, this.label);

  factory ShortcutBinding.capture(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    return ShortcutBinding(
      event.logicalKey.keyId,
      event.physicalKey.usbHidUsage,
      (keyboard.isShiftPressed ? 1 : 0) |
          (keyboard.isControlPressed ? 2 : 0) |
          (keyboard.isAltPressed ? 4 : 0) |
          (keyboard.isMetaPressed ? 8 : 0),
      event.logicalKey.keyLabel,
    );
  }

  final int key, physical, modifiers;
  final String label;
  bool get shift => modifiers & 1 != 0;
  bool get control => modifiers & 2 != 0;
  bool get alt => modifiers & 4 != 0;
  bool get meta => modifiers & 8 != 0;

  SingleActivator get activator => SingleActivator(
    LogicalKeyboardKey(key),
    shift: shift,
    control: control,
    alt: alt,
    meta: meta,
    includeRepeats: false,
  );

  bool conflicts(ShortcutBinding other) =>
      modifiers == other.modifiers &&
      (key == other.key || (physical != 0 && physical == other.physical));

  List<String> get keys => [
    if (control) 'Ctrl',
    if (alt) Platform.isMacOS ? '⌥' : 'Alt',
    if (shift) Platform.isWindows ? 'Shift' : '⇧',
    if (meta)
      Platform.isMacOS
          ? '⌘'
          : Platform.isWindows
          ? 'Win'
          : 'Meta',
    if (key == LogicalKeyboardKey.space.keyId) 'Space' else label,
  ];

  String get display => keys.join(' + ');

  Map<String, Object> toJson() => {
    'key': key,
    'physical': physical,
    'modifiers': modifiers,
    'label': label,
  };

  static ShortcutBinding? fromJson(Object? json) {
    if (json
        case {
          'key': final int key,
          'physical': final int physical,
          'modifiers': final int modifiers,
          'label': final String label,
        }
        when key > 0 &&
            physical >= 0 &&
            modifiers >= 0 &&
            modifiers <= 15 &&
            label.isNotEmpty &&
            label.length <= 32) {
      return ShortcutBinding(key, physical, modifiers, label);
    }
    return null;
  }
}

ShortcutBinding _defaultKey(LogicalKeyboardKey key, int modifiers) =>
    ShortcutBinding(key.keyId, 0, modifiers, key.keyLabel);

final defaultPlayerShortcuts = Map<PlayerCommand, ShortcutBinding>.unmodifiable(
  {
    PlayerCommand.toggle: _defaultKey(LogicalKeyboardKey.space, 0),
    PlayerCommand.previous: _defaultKey(LogicalKeyboardKey.arrowLeft, 4),
    PlayerCommand.next: _defaultKey(LogicalKeyboardKey.arrowRight, 4),
    PlayerCommand.volumeUp: _defaultKey(LogicalKeyboardKey.arrowUp, 4),
    PlayerCommand.volumeDown: _defaultKey(LogicalKeyboardKey.arrowDown, 4),
    PlayerCommand.favorite: _defaultKey(
      LogicalKeyboardKey.keyD,
      Platform.isMacOS ? 8 : 2,
    ),
    PlayerCommand.search: _defaultKey(
      LogicalKeyboardKey.keyK,
      Platform.isMacOS ? 8 : 2,
    ),
  },
);

final alternateSearchShortcut = _defaultKey(
  LogicalKeyboardKey.keyK,
  Platform.isMacOS ? 2 : 8,
);

class PlayerPreferences extends ChangeNotifier {
  PlayerPreferences({StartPage? startPage})
    : _startPage = startPage ?? StartPage.playlists;

  ThemeAccent _accent = ThemeAccent.sky;
  StartPage _startPage;
  bool _background = false,
      _autoPlay = false,
      _skipOnFailure = false,
      _fade = false,
      _smartTransition = false,
      _notification = false;
  static const transitionDurations = [2, 4, 6];
  int _transitionSeconds = 4;
  final _local = <PlayerCommand, ShortcutBinding?>{};
  final _global = <PlayerCommand, ShortcutBinding>{};
  File? _file;
  Future<void> _pending = Future.value();
  Future<void> get saved => _pending;

  ThemeAccent get accent => _accent;
  StartPage get startPage => _startPage;
  bool get background => _background;
  bool get autoPlay => _autoPlay;
  bool get skipOnFailure => _skipOnFailure;
  bool get fade => _fade;
  bool get smartTransition => _smartTransition;
  int get transitionSeconds => _transitionSeconds;
  bool get notification => _notification;
  ShortcutBinding? localShortcut(PlayerCommand command) =>
      _local.containsKey(command)
      ? _local[command]
      : defaultPlayerShortcuts[command];
  bool get usesAlternateSearch =>
      !_local.containsKey(PlayerCommand.search) &&
      !_local.values.nonNulls.any(alternateSearchShortcut.conflicts) &&
      !_global.values.any(alternateSearchShortcut.conflicts);
  ShortcutBinding? globalShortcut(PlayerCommand command) => _global[command];

  Future<void> restore(Directory root) async {
    final file = _file = File(p.join(root.path, 'player-settings.json'));
    try {
      if (await file.length() > 16384) return;
      if (jsonDecode(await file.readAsString()) case final Map data) {
        _accent =
            ThemeAccent.values.asNameMap()[data['accent']] ?? ThemeAccent.sky;
        _startPage =
            StartPage.values.asNameMap()[data['startPage']] ?? _startPage;
        _background = data['background'] == true;
        _autoPlay = data['autoPlay'] == true;
        _skipOnFailure = data['skipOnFailure'] == true;
        _fade = data['fade'] == true;
        _smartTransition = data['smartTransition'] == true;
        _transitionSeconds = switch (data['transitionSeconds']) {
          final int seconds when transitionDurations.contains(seconds) =>
            seconds,
          _ => 4,
        };
        _notification = data['notification'] == true;
        for (final command in PlayerCommand.values) {
          if (data['local'] case final Map values
              when values.containsKey(command.name)) {
            final raw = values[command.name];
            final binding = ShortcutBinding.fromJson(raw);
            if (binding != null || raw == null) _local[command] = binding;
          }
          if (data['global'] case final Map values) {
            final binding = ShortcutBinding.fromJson(values[command.name]);
            if (binding != null && binding.modifiers & 14 != 0) {
              _global[command] = binding;
            }
          }
        }
      }
    } on FileSystemException {
      // Keep usable defaults on a fresh install.
    } on FormatException {
      // An invalid preference file does not block playback.
    }
    notifyListeners();
  }

  Future<void> update({
    ThemeAccent? accent,
    StartPage? startPage,
    bool? background,
    bool? autoPlay,
    bool? skipOnFailure,
    bool? fade,
    bool? smartTransition,
    int? transitionSeconds,
    bool? notification,
  }) {
    _accent = accent ?? _accent;
    _startPage = startPage ?? _startPage;
    _background = background ?? _background;
    _autoPlay = autoPlay ?? _autoPlay;
    _skipOnFailure = skipOnFailure ?? _skipOnFailure;
    _fade = fade ?? _fade;
    _smartTransition = smartTransition ?? _smartTransition;
    if (transitionSeconds != null &&
        transitionDurations.contains(transitionSeconds)) {
      _transitionSeconds = transitionSeconds;
    }
    _notification = notification ?? _notification;
    return _save();
  }

  String? shortcutConflict(
    PlayerCommand command,
    ShortcutBinding binding, {
    required bool global,
    String Function(String zh, String en)? translate,
  }) {
    String text(String zh, String en) => translate?.call(zh, en) ?? zh;
    if (global && binding.modifiers & 14 == 0) {
      return text(
        Platform.isWindows
            ? '全局快捷键需要 Ctrl、Alt 或 Win'
            : '全局快捷键需要 Command、Control 或 Option',
        Platform.isWindows
            ? 'Global shortcuts need Ctrl, Alt or Win'
            : 'Global shortcuts need Command, Control or Option',
      );
    }
    if (binding.key == LogicalKeyboardKey.escape.keyId) {
      return text('Esc 用于关闭窗口或取消', 'Esc closes a window or cancels');
    }
    if (Platform.isWindows &&
        binding.modifiers == 4 &&
        binding.key == LogicalKeyboardKey.f4.keyId) {
      return text('Alt + F4 用于关闭窗口', 'Alt + F4 closes a window');
    }
    if (Platform.isMacOS &&
        binding.modifiers == 8 &&
        (binding.key == LogicalKeyboardKey.keyQ.keyId ||
            binding.key == LogicalKeyboardKey.keyW.keyId)) {
      return text('该组合键用于关闭窗口或退出应用', 'Reserved for closing or quitting');
    }
    for (final other in PlayerCommand.values) {
      if (global || other != command) {
        if (localShortcut(other)?.conflicts(binding) == true) {
          return text(other.zh, other.en);
        }
      }
      if (!global || other != command) {
        if (globalShortcut(other)?.conflicts(binding) == true) {
          return text(other.zh, other.en);
        }
      }
    }
    return null;
  }

  Future<void> setShortcut(
    PlayerCommand command,
    ShortcutBinding? binding, {
    required bool global,
  }) {
    if (global) {
      if (binding == null) {
        _global.remove(command);
      } else {
        _global[command] = binding;
      }
    } else {
      _local[command] = binding;
    }
    return _save();
  }

  Future<void> _save() {
    notifyListeners();
    final file = _file;
    if (file == null) return Future.value();
    final encoded = jsonEncode({
      'accent': _accent.name,
      'startPage': _startPage.name,
      'background': _background,
      'autoPlay': _autoPlay,
      'skipOnFailure': _skipOnFailure,
      'fade': _fade,
      'smartTransition': _smartTransition,
      'transitionSeconds': _transitionSeconds,
      'notification': _notification,
      'local': _local.map(
        (command, binding) => MapEntry(command.name, binding?.toJson()),
      ),
      'global': _global.map(
        (command, binding) => MapEntry(command.name, binding.toJson()),
      ),
    });
    final write = _pending.then((_) async {
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(encoded, flush: true);
      await temp.rename(file.path);
    });
    _pending = write.catchError((Object _) {});
    return write;
  }
}
