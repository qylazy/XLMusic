import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts/models.dart' show MusicPlatform;
import 'cloud_track_reference.dart';
import 'diagnostic_log.dart';
import 'mac_audio_fallback.dart';
import 'unified_music.dart';

part 'playback_engine.dart';
part 'playback_output.dart';
part 'playback_store.dart';
part 'playback_transition.dart';

enum PlayMode { sequential, shuffle, repeatAll, repeatOne }

/// What ended the foreground listen. A normal pause is not an end.
enum PlaybackEndReason {
  skipped,
  replaced,
  completed,
  failed,
  interrupted,
  removed,
}

typedef PlaybackEnd = ({LibraryTrack track, PlaybackEndReason reason});

/// Owns only the untouched tail of one append. Undo never starts playback.
final class QueueAppend {
  QueueAppend._(this.tracks, this._undo, this._ownsTail);

  final List<LibraryTrack> tracks;
  Future<int> Function()? _undo;
  final bool Function() _ownsTail;
  bool get canUndo => _undo != null && _ownsTail();

  Future<int> undo() async {
    final action = _undo;
    _undo = null;
    return action == null ? 0 : await action();
  }
}

/// A cloud queue row exposes display metadata and a session-only handle.
/// The resolver transfers ownership of its temporary file to the deck.
final class TransientTrack extends LibraryTrack {
  TransientTrack({
    required this.owner,
    required super.title,
    required super.artist,
    required this._resolve,
    super.album = '',
    super.durationMs = 0,
    this.coverPlatform,
    this.coverUrl,
    this.musicRow,
    this.historyAccount,
  }) : super(path: _newHandle());

  static final _random = Random.secure();
  static String _newHandle() {
    final nonce = List<int>.generate(16, (_) => _random.nextInt(256));
    return 'cloud-track:${base64Url.encode(nonce)}';
  }

  final Object owner;
  final MusicPlatform? coverPlatform;
  final Uri? coverUrl;
  final CloudMusicRow? musicRow;
  final String? historyAccount;
  final Future<TransientPlaybackFile> Function(PlaybackLoad) _resolve;
}

typedef TransientPlaybackFile = ({
  String path,
  Future<void> Function() release,
});

final class PlaybackLoad {
  PlaybackLoad._(this.sequence);

  final int sequence;

  final _cancellation = Completer<void>();
  bool get isCancelled => _cancellation.isCompleted;
  Future<void> get cancelled => _cancellation.future;

  void _cancel() {
    if (!isCancelled) _cancellation.complete();
  }
}

/// A safe, user-facing error from a transient track resolver.
final class TransientPlaybackFailure implements Exception {
  const TransientPlaybackFailure(this.message);

  final String message;
}

/// A replaceable output port. Only local files (including approved cached
/// downloads) are passed to the decoder. UI widgets never own a native player.
abstract class Deck extends ChangeNotifier {
  List<LibraryTrack> tracks = const [];
  int index = 0;
  bool playing = false;
  bool fadePlayback = false;
  bool skipOnFailure = false;
  bool smartTransition = false;
  int transitionSeconds = 4;
  double volume = 100;
  PlayMode mode = PlayMode.sequential;
  Duration duration = Duration.zero;
  final position = ValueNotifier(Duration.zero);
  final errors = StreamController<String>.broadcast();
  final _ends = StreamController<PlaybackEnd>.broadcast(sync: true);

  /// Before listeners see a new selection, give them the old listen's outcome.
  Stream<PlaybackEnd> get ends => _ends.stream;
  bool get seeking => false;

  @protected
  void reportEnd(LibraryTrack track, PlaybackEndReason reason) {
    if (!_ends.isClosed) _ends.add((track: track, reason: reason));
  }

  LibraryTrack? get current =>
      index >= 0 && index < tracks.length ? tracks[index] : null;

  /// Preview natural playback without advancing the queue.
  LibraryTrack? get upcomingTrack {
    if (current == null ||
        mode == PlayMode.shuffle ||
        mode == PlayMode.repeatOne) {
      return null;
    }
    if (index + 1 < tracks.length) return tracks[index + 1];
    return mode == PlayMode.repeatAll ? tracks.first : null;
  }

  Future<void> open(List<LibraryTrack> items, int start);
  Future<void> toggle();
  Future<void> jump(int index);
  Future<void> seek(Duration value);
  Future<void> setVolume(double value);

  Future<void> step(int delta) async {
    if (tracks.isNotEmpty) await jump((index + delta) % tracks.length);
  }

  // In-memory defaults keep lightweight Deck implementations usable.
  Future<void> setMode(PlayMode value) async {
    mode = value;
    notifyListeners();
  }

  Future<void> playNext(LibraryTrack track) async {
    final queue = tracks.toList();
    queue.insert(queue.isEmpty ? 0 : index + 1, track);
    tracks = List.unmodifiable(queue);
    notifyListeners();
  }

  /// Extend a running queue without replacing it or consuming "play next".
  /// A caller doing asynchronous retrieval can also guard its own generation.
  Future<QueueAppend?> appendTracks(
    List<LibraryTrack> items, {
    bool Function()? stillValid,
    int limit = 1000,
  }) async {
    if (_ends.isClosed ||
        current == null ||
        tracks.length >= limit ||
        items.isEmpty ||
        stillValid?.call() == false) {
      return null;
    }
    final added = List<LibraryTrack>.unmodifiable(
      items.take(limit - tracks.length),
    );
    final start = tracks.length;
    final updated = tracks = List<LibraryTrack>.unmodifiable([
      ...tracks,
      ...added,
    ]);
    notifyListeners();
    return QueueAppend._(added, () async {
      if (_ends.isClosed || !identical(tracks, updated)) return 0;
      final keep = max(start, index + 1);
      if (keep >= tracks.length) return 0;
      tracks = List.unmodifiable(updated.take(keep));
      notifyListeners();
      return updated.length - keep;
    }, () => identical(tracks, updated) && index + 1 < tracks.length);
  }

  /// Moves this queue occurrence directly after the current entry.
  Future<void> moveToNext(int from, LibraryTrack expected) async {
    if (current == null ||
        from < 0 ||
        from >= tracks.length ||
        !identical(tracks[from], expected) ||
        from == index) {
      return;
    }
    await move(from, from < index ? index : index + 1);
  }

  Future<void> insertAndPlay(LibraryTrack track, {required int limit}) async {
    if (tracks.length >= limit) {
      errors.add('播放队列已满（最多 $limit 首）');
      return;
    }
    final next = current == null ? 0 : index + 1;
    await open(tracks.toList()..insert(next, track), next);
  }

  Future<void> removeAt(int target) async {
    if (target < 0 || target >= tracks.length) return;
    if (tracks.length == 1) return clearQueue();
    final queue = tracks.toList()..removeAt(target);
    tracks = List.unmodifiable(queue);
    if (target == index) {
      await jump(min(index, tracks.length - 1));
    } else {
      if (target < index) index--;
      notifyListeners();
    }
  }

  Future<void> move(int from, int to) async {
    if (from == to || min(from, to) < 0 || max(from, to) >= tracks.length) {
      return;
    }
    final queue = tracks.toList();
    queue.insert(to, queue.removeAt(from));
    tracks = List.unmodifiable(queue);
    if (index == from) {
      index = to;
    } else if (from < index && index <= to) {
      index--;
    } else if (to <= index && index < from) {
      index++;
    }
    notifyListeners();
  }

  Future<void> clearQueue() async {
    if (playing) await toggle();
    tracks = const [];
    index = 0;
    duration = Duration.zero;
    position.value = Duration.zero;
    notifyListeners();
  }

  @override
  void dispose() {
    _ends.close();
    position.dispose();
    errors.close();
    super.dispose();
  }
}

class NativeDeck extends PlaybackDeck {
  NativeDeck._(_MpvOutput super.output, {super.root})
    : super(createTransitionOutput: output.createTwin);

  Player get player => (_output as _MpvOutput).player;
  AudioSession? _session;
  _MediaSession? _mediaSession;

  static Future<NativeDeck> create({
    bool systemSession = true,
    Directory? root,
  }) async {
    MediaKit.ensureInitialized();
    final output = await _MpvOutput.create();
    final deck = NativeDeck._(output, root: Platform.isMacOS ? root : null);
    try {
      await deck.restorePlaybackState();
      if (systemSession &&
          (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
        await deck._configureSystemSession();
      }
      return deck;
    } catch (_) {
      deck.dispose();
      rethrow;
    }
  }

  Future<void> _configureSystemSession() async {
    final session = _session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    _subscriptions.addAll([
      session.becomingNoisyEventStream.listen((_) {
        _background(suspendPlayback());
      }),
      session.interruptionEventStream.listen((event) {
        if (event.begin) _background(suspendPlayback());
      }),
    ]);
    if (Platform.isMacOS) {
      const channel = EventChannel('com.xinglanzhenke.xlmusic/playback-events');
      _subscriptions.add(
        channel.receiveBroadcastStream().listen(
          (event) {
            switch (event) {
              case 'sleep':
                _background(suspendPlayback(sleeping: true));
              case 'wake':
                _background(wakePlayback());
              case 'outputChanged':
                _background(suspendPlayback());
            }
          },
          onError: (Object error) {
            debugPrint('无法订阅 macOS 播放事件 · $error');
          },
        ),
      );
    }
    await AudioService.init(
      builder: () => _mediaSession = _MediaSession(this),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.xinglanzhenke.xlmusic.playback',
        androidNotificationChannelName: '音乐播放',
      ),
    );
    _mediaSession?._publish();
  }

  @override
  Future<void> activateOutput() async {
    if (await _session?.setActive(true) == false) {
      throw StateError('暂时无法获取音频焦点');
    }
  }

  @override
  void dispose() {
    _mediaSession?.detach();
    _mediaSession = null;
    super.dispose();
  }
}

/// Publishes transport controls and position anchors on state changes. The
/// system advances the position between anchors while the deck is playing.
class _MediaSession extends BaseAudioHandler {
  _MediaSession(this.deck) {
    deck.addListener(_publish);
  }

  final PlaybackDeck deck;

  void detach() {
    deck.removeListener(_publish);
    mediaItem.add(null);
    playbackState.add(PlaybackState());
  }

  void _publish() {
    final track = deck.current;
    if (track == null) {
      mediaItem.add(null);
      playbackState.add(PlaybackState());
      return;
    }
    final item = MediaItem(
      id: track.path,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: deck.duration,
    );
    final previous = mediaItem.value;
    if (previous?.id != item.id ||
        previous?.duration != item.duration ||
        previous?.title != item.title ||
        previous?.artist != item.artist ||
        previous?.album != item.album) {
      mediaItem.add(item);
    }
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          deck.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        processingState: AudioProcessingState.ready,
        playing: deck.playing,
        updatePosition: deck.position.value,
        repeatMode: switch (deck.mode) {
          PlayMode.repeatAll => AudioServiceRepeatMode.all,
          PlayMode.repeatOne => AudioServiceRepeatMode.one,
          _ => AudioServiceRepeatMode.none,
        },
        shuffleMode: deck.mode == PlayMode.shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        queueIndex: deck.index,
      ),
    );
  }

  @override
  Future<void> play() => deck._requestPlay();

  @override
  Future<void> pause() => deck.pause();

  @override
  Future<void> stop() async {
    await pause();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => deck.seek(position);
  @override
  Future<void> skipToNext() => deck.step(1);
  @override
  Future<void> skipToPrevious() => deck.step(-1);
}
