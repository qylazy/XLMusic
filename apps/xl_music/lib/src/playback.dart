import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts/models.dart' show MusicPlatform;
import 'audio_fallback.dart';
import 'cloud_track_reference.dart';
import 'desktop_platform.dart';
import 'diagnostic_log.dart';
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

/// Undo belongs to one immutable snapshot and expires on a different selection,
/// account revocation, intervening queue edit or playback-mode change.
final class UpcomingEdit {
  UpcomingEdit._(this._undo);
  Future<bool> Function()? _undo;
  Future<bool> undo() async {
    final restore = _undo;
    _undo = null;
    return restore == null ? false : restore();
  }
}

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

  // A mix belongs to queue occurrences, not to file paths. A later manual
  // insert of the same track must not inherit the recommendation.
  final _mixScenes = Expando<Map<int, String>>();
  final _chosen = Expando<int>();
  final _pinned = Expando<List<int>>();
  List<int> get pendingPositions => _pinned[tracks] ?? const [];
  String? get recommendationScene => _mixScenes[tracks]?[index];
  bool get automaticSelection =>
      _chosen[tracks] == -1 ||
      recommendationScene != null && _chosen[tracks] != index;

  /// The user chose a collection or the app resumed a queue. The first
  /// track is no more an explicit song choice than the ones that follow it.
  Future<void> openQueue(
    List<LibraryTrack> items,
    int start, {
    PlayMode? mode,
  }) async {
    if (start < 0 || start >= items.length) return;
    if (mode != null) await setMode(mode);
    final queue = List<LibraryTrack>.unmodifiable(items);
    _chosen[queue] = -1;
    await open(queue, start);
  }

  Future<void> openRecommendations(
    List<LibraryTrack> items,
    int start, {
    String scene = '',
    bool pickedTrack = false,
  }) {
    final mix = List<LibraryTrack>.unmodifiable(items);
    _mixScenes[mix] = {for (var i = 0; i < mix.length; i++) i: scene};
    if (pickedTrack) _chosen[mix] = start;
    return open(mix, start);
  }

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

  Future<void> queueLocalMix(
    LibraryTrack anchor,
    List<LibraryTrack> items,
  ) async {
    if (!identical(current, anchor)) throw StateError('当前歌曲已切换');
    final paths = items.map((t) => t.path).toSet();
    final old = _mixScenes[tracks];
    final keep = [
      for (int i = index + 1; i < tracks.length; i++)
        if (!paths.contains(tracks[i].path)) i,
    ];
    tracks = List.unmodifiable([
      ...tracks.take(index + 1),
      ...items,
      for (final i in keep) tracks[i],
    ]);
    _mixScenes[tracks] = {
      for (var i = 0; i <= index; i++) i: ?old?[i],
      for (var i = 0; i < items.length; i++) index + 1 + i: '',
      for (final (i, from) in keep.indexed)
        index + 1 + items.length + i: ?old?[from],
    };
    notifyListeners();
  }

  Future<void> playNext(LibraryTrack track) async {
    final old = _mixScenes[tracks];
    final pending = pendingPositions;
    final queue = tracks.toList();
    final at = queue.isEmpty ? 0 : (pending.lastOrNull ?? index) + 1;
    queue.insert(at, track);
    tracks = List.unmodifiable(queue);
    if (at > 0) _pinned[tracks] = [...pending, at];
    if (old != null) {
      _mixScenes[tracks] = {
        for (final entry in old.entries)
          (entry.key >= at ? entry.key + 1 : entry.key): entry.value,
      };
    }
    notifyListeners();
  }

  /// Keep specific, already queued occurrences or supply a fresh collection.
  /// The current decoder and all explicit play-next requests are untouched.
  Future<UpcomingEdit?> reviseUpcoming({
    required List<LibraryTrack> snapshot,
    required int anchor,
    List<int> keep = const [],
    List<LibraryTrack> add = const [],
    required bool Function() stillValid,
  }) async {
    if (_ends.isClosed ||
        current == null ||
        !identical(snapshot, tracks) ||
        index != anchor ||
        !stillValid()) {
      return null;
    }
    final before = mode;
    final automatic = automaticSelection;
    final pinned = pendingPositions.where((i) => i > anchor).toList();
    final order = [for (var i = 0; i <= anchor; i++) i, ...pinned, ...keep];
    if (order.toSet().length != order.length ||
        order.any((i) => i < 0 || i >= snapshot.length)) {
      return null;
    }
    final changed = tracks = List.unmodifiable([
      for (final i in order) snapshot[i],
      ...add,
    ]);
    _pinned[changed] = [for (var i = 1; i <= pinned.length; i++) anchor + i];
    _mixScenes[changed] = {
      for (final (i, old) in order.indexed) i: ?_mixScenes[snapshot]?[old],
    };
    _chosen[changed] = automatic ? -1 : anchor;
    mode = before == PlayMode.repeatOne ? before : PlayMode.sequential;
    final after = mode;
    notifyListeners();
    return UpcomingEdit._(() async {
      if (_ends.isClosed ||
          !identical(tracks, changed) ||
          index != anchor ||
          mode != after) {
        return false;
      }
      tracks = snapshot;
      mode = before;
      notifyListeners();
      return true;
    });
  }

  /// Extend a running queue without replacing it or consuming "play next".
  /// A caller doing asynchronous retrieval can also guard its own generation.
  Future<QueueAppend?> appendTracks(
    List<LibraryTrack> items, {
    bool Function()? stillValid,
    int limit = 1000,
    String? recommendationScene,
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
    final existing = _mixScenes[tracks];
    final pending = pendingPositions;
    final updated = tracks = List<LibraryTrack>.unmodifiable([
      ...tracks,
      ...added,
    ]);
    _mixScenes[updated] = {
      ...?existing,
      if (recommendationScene != null)
        for (var i = start; i < tracks.length; i++) i: recommendationScene,
    };
    _pinned[updated] = pending;
    notifyListeners();
    return QueueAppend._(added, () async {
      if (_ends.isClosed || !identical(tracks, updated)) return 0;
      final keep = max(start, index + 1);
      if (keep >= tracks.length) return 0;
      tracks = List.unmodifiable(updated.take(keep));
      _mixScenes[tracks] = {
        for (var i = 0; i < keep; i++) i: ?_mixScenes[updated]?[i],
      };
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
  SystemMediaSession? _mediaSession;
  SystemMediaSession? get mediaSession => _mediaSession;

  static Future<NativeDeck> create({
    bool systemSession = true,
    Directory? root,
    DesktopAudioFallback Function()? audioFallback,
  }) async {
    MediaKit.ensureInitialized();
    final output = await _MpvOutput.create(audioFallback: audioFallback);
    final deck = NativeDeck._(output, root: hasMusicWorkspace ? root : null);
    try {
      await deck.restorePlaybackState();
      if (systemSession && Platform.isWindows) {
        deck._mediaSession = SystemMediaSession(deck).._attachWindows();
      }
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
      builder: () => _mediaSession = SystemMediaSession(this),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.xinglanzhenke.xlmusic.playback',
        androidNotificationChannelName: '音乐播放',
        androidNotificationIcon: 'drawable/ic_music',
      ),
    );
    _mediaSession?._publish();
  }

  @override
  Future<void> activateOutput() async {
    if (await _session?.setActive(true) == false) {
      // audio_session caches the Android request object even on rejection.
      // Discard it so retrying actually asks the OS for focus.
      await deactivateOutput();
      throw StateError('暂时无法获取音频焦点');
    }
  }

  @override
  Future<void> deactivateOutput() async {
    if (Platform.isAndroid) await _session?.setActive(false);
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
class SystemMediaSession extends BaseAudioHandler {
  SystemMediaSession(this.deck) {
    deck.addListener(_publish);
  }

  final PlaybackDeck deck;
  bool? _liked;
  bool _english = false;
  VoidCallback? _favorite;
  VoidCallback? _unlock;

  /// Keep session actions synchronized even when the app is in the background.
  /// System clients provide an action name only, never a track ID or path.
  void setMobileActions({
    bool? liked,
    bool english = false,
    VoidCallback? favorite,
    VoidCallback? unlock,
  }) {
    final refresh = _liked != liked ||
        _english != english ||
        (_favorite == null) != (favorite == null) ||
        (_unlock == null) != (unlock == null);
    _liked = liked;
    _english = english;
    _favorite = favorite;
    _unlock = unlock;
    if (refresh) _publish();
  }

  @override
  Future<Object?> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (deck.current == null) return null;
    switch (name) {
      case 'xl.favorite':
        _favorite?.call();
      case 'xl.unlock':
        _unlock?.call();
      default:
        return super.customAction(name, extras);
    }
    return null;
  }
  static const _windows = MethodChannel(
    'com.xinglanzhenke.xlmusic/windows-media',
  );
  bool _windowsActive = false;

  void _attachWindows() {
    _windowsActive = true;
    _windows.setMethodCallHandler((call) async {
      if (!_windowsActive || call.method != 'event') return;
      switch (call.arguments) {
        case 'sleep':
          await deck.suspendPlayback(sleeping: true);
        case 'wake':
          await deck.wakePlayback();
        case 'play':
          await play();
        case 'pause':
        case 'stop':
          await pause();
        case 'next':
          await skipToNext();
        case 'previous':
          await skipToPrevious();
        case int milliseconds
            when milliseconds >= 0 &&
                milliseconds <= deck.duration.inMilliseconds:
          await seek(Duration(milliseconds: milliseconds));
      }
    });
    _publish();
  }

  void _publishWindows(LibraryTrack? track) {
    if (!_windowsActive) return;
    unawaited(
      _windows
          .invokeMethod<void>('update', <String, Object?>{
            'playing': deck.playing,
            'position': deck.position.value.inMilliseconds,
            'duration': deck.duration.inMilliseconds,
            if (track != null) ...{
              'title': track.title,
              'artist': track.artist,
              'album': track.album,
              'artUri': _cover?.uri.toString(),
            },
          })
          .onError<Object>((error, _) {
            debugPrint(
              'Windows media controls unavailable: ${error.runtimeType}',
            );
          }),
    );
  }

  Future<Uint8List?> Function(LibraryTrack)? _loader;
  LibraryTrack? _coverTrack;
  String? _publishedPath;
  int _itemNumber = 0;
  File? _cover;
  Uint8List? _thumbnail;
  int _revision = 0;

  Uint8List? get thumbnail =>
      identical(deck.current, _coverTrack) ? _thumbnail : null;

  void setCoverLoader(Future<Uint8List?> Function(LibraryTrack)? loader) {
    _loader = loader;
    _resetCover();
    _publish();
  }

  void _resetCover() {
    _revision++;
    _coverTrack = null;
    _thumbnail = null;
    final previous = _cover;
    _cover = null;
    if (previous != null) unawaited(_removeCover(previous.parent));
  }

  static Future<void> _removeCover(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // The system may have purged this temporary directory.
    }
  }

  Future<void> _loadCover(LibraryTrack track, int revision) async {
    Directory? staging;
    try {
      final bytes = await _loader!(track);
      if (bytes == null || revision != _revision) return;
      // Only publish a bounded first frame, never a remote URL or an audio path.
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 320,
        targetHeight: 320,
        allowUpscaling: false,
      );
      final ByteData? data;
      try {
        final frame = await codec.getNextFrame();
        try {
          data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
      if (data == null || revision != _revision) return;
      final png = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      staging = await Directory.systemTemp.createTemp('xl-now-playing-');
      final file = await File(p.join(staging.path, 'cover.png'))
          .writeAsBytes(png);
      if (revision != _revision || !identical(deck.current, track)) return;
      _cover = file;
      staging = null;
      _thumbnail = png;
      _publish();
    } catch (error) {
      debugPrint('Now Playing artwork unavailable: ${error.runtimeType}');
    } finally {
      if (staging != null) await _removeCover(staging);
    }
  }

  void detach() {
    _loader = null;
    _favorite = null;
    _unlock = null;
    _resetCover();
    if (_windowsActive) {
      _publishWindows(null);
      _windowsActive = false;
      _windows.setMethodCallHandler(null);
    }
    deck.removeListener(_publish);
    mediaItem.add(null);
    playbackState.add(PlaybackState());
  }

  void _publish() {
    final track = deck.current;
    if (_publishedPath != track?.path) {
      _publishedPath = track?.path;
      _itemNumber++;
    }
    if (!identical(track, _coverTrack)) {
      _resetCover();
      _coverTrack = track;
      if (track != null && _loader != null) {
        unawaited(_loadCover(track, _revision));
      }
    }
    _publishWindows(track);
    if (track == null) {
      mediaItem.add(null);
      playbackState.add(PlaybackState());
      return;
    }
    final item = MediaItem(
      // Connected media clients receive metadata, never private file paths.
      id: 'xl-now-playing-$_itemNumber',
      artUri: _cover?.uri,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: deck.duration,
    );
    final previous = mediaItem.value;
    if (previous?.artUri != item.artUri ||
        previous?.id != item.id ||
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
          if (_favorite != null)
            MediaControl.custom(
              androidIcon: _liked == true ? 'drawable/ic_liked' : 'drawable/ic_like',
              label: _liked == true
                  ? (_english ? 'Remove from favorites' : '取消喜欢')
                  : (_english ? 'Add to favorites' : '喜欢'),
              name: 'xl.favorite',
            ),
          if (_unlock != null)
            MediaControl.custom(
              androidIcon: 'drawable/ic_unlock',
              label: _english ? 'Unlock floating lyrics' : '解锁悬浮歌词',
              name: 'xl.unlock',
            ),
        ],
        androidCompactActionIndices: const [0, 1, 2],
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
    await deck._enqueue(() async {
      if (deck.playing) return;
      await deck._releaseOutput();
      await super.stop();
    });
  }

  @override
  Future<void> seek(Duration position) => deck.seek(position);
  @override
  Future<void> skipToNext() => deck.step(1);
  @override
  Future<void> skipToPrevious() => deck.step(-1);
}
