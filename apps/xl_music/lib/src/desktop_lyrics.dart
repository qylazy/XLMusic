import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'desktop_lyrics_protocol.dart';
import 'lyrics_controller.dart';
import 'playback.dart';

/// The executable lives beside the macOS runner. Installing records local
/// consent only; the signed software continues to belong to the app bundle.
final class DesktopLyricsController extends ChangeNotifier {
  DesktopLyricsController(
    Directory? root,
    Deck deck,
    LyricsController lyrics, {
    @visibleForTesting String? helperPath,
  }) : _settings = root == null
           ? null
           : File(p.join(root.path, 'desktop-lyrics-v1.json')),
       _deck = deck,
       _lyrics = lyrics,
       _helperPath =
           helperPath ??
           p.join(p.dirname(Platform.resolvedExecutable), 'xl-lyrics-desktop') {
    _deck.addListener(_schedulePublish);
    _lyrics.addListener(_schedulePublish);
  }

  final File? _settings;
  final Deck _deck;
  final LyricsController _lyrics;
  final String _helperPath;
  final _clock = Stopwatch()..start();

  bool _installed = false;
  bool _enabled = false;
  bool _connected = false;
  String? _error;

  bool get installed => _installed;
  bool get enabled => _enabled;
  bool get connected => _connected;
  String? get error => _error;

  bool _loaded = false;
  bool _disposed = false;
  int _queued = 0;
  Future<void> _operations = Future.value();
  Future<void> _closing = Future.value();
  Future<void> _launching = Future.value();
  bool _starting = false;
  int _generation = 0;
  int _retryMs = 250;
  Timer? _retry;
  Timer? _heartbeat;
  Timer? _scheduled;
  _Session? _session;

  bool get _shouldRun => !_disposed && _queued == 0 && _installed && _enabled;

  Future<void> load() => _configure(() async {});

  Future<void> install() => _configure(() async {
    if (_installed) return;
    await _save(enabled: false);
    _installed = true;
  });

  Future<void> setEnabled(bool value) => _configure(() async {
    if (!_installed) return;
    await _save(enabled: value);
    _enabled = value;
    _retryMs = 250;
  }, revoke: !value);

  Future<void> uninstall() => _configure(
    () async {
      final settings = _settings;
      if (settings != null && await settings.exists()) await settings.delete();
      _installed = false;
      _loaded = true;
    },
    revoke: true,
    restore: false,
  );

  Future<void> _configure(
    Future<void> Function() action, {
    bool revoke = false,
    bool restore = true,
  }) {
    if (_disposed) return Future.value();
    _queued++;
    // Stop sending as soon as consent is withdrawn, including when an older
    // operation is awaiting filesystem I/O or the process is still launching.
    if (revoke) {
      _enabled = false;
      _stop();
    }
    final interruptedLaunch = _launching;
    final result = _operations.then((_) async {
      if (_disposed) return;
      try {
        if (restore) await _restore();
        if (revoke) _enabled = false;
        _error = null;
        await action();
      } on Exception {
        _error = '无法更新本机歌词桌面设置';
      } finally {
        if (revoke) {
          await interruptedLaunch;
          await _closing;
        }
        if (!_disposed) {
          _queued--;
          _notify();
          _connect();
        }
      }
    });
    _operations = result;
    if (revoke) _notify();
    return result;
  }

  Future<void> _restore() async {
    if (_loaded) return;
    final settings = _settings;
    if (settings != null && await settings.exists()) {
      final file = await settings.open();
      try {
        final data = await file.read(129);
        if (data.length > 128) {
          throw const FormatException('Settings too large');
        }
        final value = jsonDecode(utf8.decode(data));
        if (value is! Map<String, dynamic> ||
            value['v'] != 1 ||
            value['enabled'] is! bool) {
          throw const FormatException('Invalid settings');
        }
        _installed = true;
        _enabled = value['enabled'] as bool;
      } finally {
        await file.close();
      }
    }
    _loaded = true;
  }

  Future<void> _save({required bool enabled}) async {
    final file = _settings;
    if (file == null) return;
    await file.parent.create(recursive: true);
    final temporary = await file.parent.createTemp('.desktop-lyrics-');
    try {
      final staged = File(p.join(temporary.path, 'settings'));
      await staged.writeAsString(
        jsonEncode({'v': 1, 'enabled': enabled}),
        flush: true,
      );
      await staged.rename(file.path);
    } finally {
      await temporary
          .delete(recursive: true)
          .onError<FileSystemException>((_, _) => temporary);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _connect() {
    if (!_shouldRun || _starting || _session != null || _retry != null) return;
    _starting = true;
    _launching = _launch(_generation);
  }

  Future<void> _launch(int generation) async {
    try {
      await _closing;
      if (!_live(generation)) return;
      if (!Platform.isMacOS || !await File(_helperPath).exists()) {
        if (_live(generation)) {
          _reconnect('此版本未提供 macOS 歌词桌面配套进程');
        }
        return;
      }
      if (!_live(generation)) return;
      final pipe = DesktopLyricsPipe(
        await Process.start(_helperPath, const [
          '--stdio-v1',
        ], includeParentEnvironment: false),
      );
      if (!_live(generation)) {
        await pipe.close();
        return;
      }
      final session = _session = _Session(pipe, _clock.elapsedMilliseconds);
      unawaited(pipe.process.exitCode.then((_) => _failed(session)));
      await pipe.send(const {'type': 'hello'});
      if (!_live(generation) || _session != session) return;
      session.ready = true;
      _heartbeat = Timer.periodic(
        const Duration(milliseconds: 125),
        (_) => _schedulePublish(),
      );
      _schedulePublish();
    } on Exception {
      if (_live(generation)) {
        final session = _session;
        if (session == null) {
          _reconnect('无法启动歌词桌面配套进程');
        } else {
          _failed(session);
        }
      }
    } finally {
      _starting = false;
      _connect();
    }
  }

  bool _live(int generation) =>
      !_disposed && _installed && _enabled && generation == _generation;

  void _schedulePublish() {
    final session = _session;
    if (!_shouldRun ||
        session == null ||
        !session.ready ||
        session.sending ||
        _scheduled != null) {
      return;
    }
    // Deck position and lyric selection can change in the same event turn.
    _scheduled = Timer(Duration.zero, () {
      _scheduled = null;
      unawaited(_publish(session));
    });
  }

  Future<void> _publish(_Session session) async {
    if (!_shouldRun || _session != session || session.sending) return;
    final track = _deck.current;
    final lines = _lyrics.lines;
    final display = _lyrics.display;
    final offset = _lyrics.offsetMs;
    final duration =
        (_deck.duration.inMilliseconds > 0
                ? _deck.duration.inMilliseconds
                : track?.durationMs ?? 0)
            .clamp(0, desktopLyricsMaxTime);
    final position = _deck.position.value.inMilliseconds.clamp(
      0,
      duration == 0 ? desktopLyricsMaxTime : duration,
    );
    final playing = _deck.playing;
    final now = _clock.elapsedMilliseconds;
    final elapsed = now - session.sentAt;
    final changed =
        !session.published ||
        track != session.track ||
        (track != null &&
            (!identical(lines, session.lines) ||
                duration != session.duration ||
                display != session.display ||
                offset != session.offset));

    Map<String, Object?> fields;
    var limited = session.limited;
    if (changed && track != null) {
      final snapshot = desktopLyricsSnapshot(
        title: track.title,
        artist: track.artist,
        duration: duration,
        position: position,
        playing: playing,
        synced: _lyrics.synced,
        lines: lines,
        showWords: display.words,
        offsetMs: offset,
        subtitle: (line) => [
          _lyrics.translationFor(line),
          _lyrics.romanizationFor(line),
        ].where((text) => text.isNotEmpty).join('\n'),
      );
      fields = snapshot.fields;
      limited = snapshot.limited;
    } else if (track != null &&
        (playing != session.playing ||
            (position != session.position && elapsed >= 125) ||
            elapsed >= 1000)) {
      fields = {'type': 'clock', 'positionMs': position, 'playing': playing};
    } else if (track == null && (changed || elapsed >= 1000)) {
      fields = const {'type': 'clear'};
      limited = false;
    } else {
      return;
    }

    session.sending = true;
    try {
      await session.pipe.send(fields);
      if (_session != session) return;
      session
        ..published = true
        ..track = track
        ..lines = lines
        ..display = display
        ..duration = duration
        ..offset = offset
        ..position = position
        ..playing = playing
        ..sentAt = now
        ..limited = limited;
      if (now - session.firstFrameAt >= 5000) _retryMs = 250;
      final error = limited ? '歌词较长，桌面显示已简化' : null;
      if (!_connected || error != _error) {
        _connected = true;
        _error = error;
        _notify();
      }
    } on Exception {
      _failed(session);
    } finally {
      session.sending = false;
      _schedulePublish();
    }
  }

  void _failed(_Session session) {
    if (_session != session) return;
    _stop();
    _reconnect('歌词桌面已断开，正在重新连接');
  }

  void _reconnect(String message) {
    _error = message;
    if (_shouldRun) {
      _retry = Timer(Duration(milliseconds: _retryMs), () {
        _retry = null;
        _connect();
      });
      _retryMs = (_retryMs * 2).clamp(250, 8000);
    }
    _notify();
  }

  void _stop() {
    _generation++;
    _retry?.cancel();
    _retry = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    _scheduled?.cancel();
    _scheduled = null;
    final session = _session;
    _session = null;
    _connected = false;
    if (session != null) {
      _closing = session.pipe.close().onError<Exception>((_, _) {});
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stop();
    _deck.removeListener(_schedulePublish);
    _lyrics.removeListener(_schedulePublish);
    super.dispose();
  }
}

final class _Session {
  _Session(this.pipe, this.firstFrameAt);
  final DesktopLyricsPipe pipe;
  final int firstFrameAt;
  bool ready = false;
  bool sending = false;
  bool published = false;
  LibraryTrack? track;
  List<LyricLine>? lines;
  LyricsDisplay? display;
  int duration = 0;
  int position = 0;
  int offset = 0;
  int sentAt = 0;
  bool playing = false;
  bool limited = false;
}
