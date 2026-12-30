part of 'playback.dart';

/// A single-file decoder. Clock and end events identify the load that emitted
/// them so a delayed event cannot mutate the newly selected song.
abstract interface class PlaybackOutput {
  Stream<({int source, Duration time})> get clock;
  Stream<({int source, bool failed})> get endings;
  Future<Duration?> load(
    String path,
    int source, {
    required bool Function() cancelled,
  });
  Future<void> resume();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration time);
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

class _QueueEntry {
  _QueueEntry(this.track, {this.recommendationScene, this.automatic = true});
  final LibraryTrack track;
  final String? recommendationScene;
  bool automatic;
  int index = -1;
  Object? appendBatch;
}

/// The queue is independent of the decoder and can be exercised without an
/// audio session. A second decoder is optional and only opened near a handoff.
class PlaybackDeck extends Deck {
  PlaybackDeck(
    this._output, {
    Directory? root,
    Random? random,
    this._createTransitionOutput,
  }) : _store = root == null ? null : _PlaybackStore(root),
       _shuffle = _ShuffleOrder(random ?? Random()) {
    _listen(_output);
  }

  void _listen(PlaybackOutput output) {
    _subscriptions.addAll([
      output.clock.listen((event) {
        if (_transition case final mix? when mix.source == event.source) {
          mix.position = event.time;
          return;
        }
        if (_disposed || _clockHeld || event.source != _loaded || !playing) {
          return;
        }
        position.value = event.time;
        if (event.time.inSeconds >= 5) _failedEntries.clear();
        _considerTransition();
        if (_store != null &&
            _checkpoint.elapsed >= const Duration(seconds: 5)) {
          unawaited(_save());
        }
      }),
      output.endings.listen((event) {
        if (_disposed) return;
        if (_transition case final mix? when mix.source == event.source) {
          // A decoder failure while fading in cannot advance the main queue.
          mix.request._cancel();
          _background(_enqueue(() => _abandonTransition(mix, failed: true)));
          return;
        }
        final selection = _selection;
        final pause = _pause;
        _background(
          _enqueue(() async {
            if (event.source != _loaded || selection != _selection) {
              return;
            }
            if (!playing || pause != _pause || _resumeRequired) {
              await _cancelTransition();
              _atEnd = !event.failed;
              if (event.failed) {
                _endListen(PlaybackEndReason.failed);
                _loaded = null;
                await _stopAndRelease();
              }
              return;
            }
            await _finish(event.failed, selection, pause);
          }),
        );
      }),
    ]);
  }

  PlaybackOutput _output;
  final Future<PlaybackOutput> Function()? _createTransitionOutput;
  PlaybackOutput? _standby;
  _Transition? _transition;
  (int, _QueueEntry)? _failedTransition;
  Future<void> _preparing = Future.value();
  bool _checkingTransition = false;
  bool _exiting = false;
  final _PlaybackStore? _store;
  final _ShuffleOrder _shuffle;
  final _entries = <_QueueEntry>[];
  final _next = <_QueueEntry>[];
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _checkpoint = Stopwatch()..start();
  final _closed = Completer<void>();
  Future<void> _tail = Future<void>.value();
  var _selection = 0;
  var _source = 0;
  int? _loaded;
  var _pause = 0;
  var _resumeRequired = false;
  var _sleeping = false;
  var _clockHeld = false;
  var _atEnd = false;
  var _outputActive = false;
  var _disposed = false;
  final _requestedTransientOwners = Set<Object>.identity();
  LibraryTrack? _requestedFirstTrack;
  _StoredPlayback? _pendingRestore;
  bool _hasSnapshot = false;
  bool _queueChanged = false;
  bool _missingSelection = false;

  Set<String> get pendingSources => _pendingRestore?.sources ?? const {};
  bool get canStartLibrary =>
      !_hasSnapshot && !_queueChanged && _selection == 0;
  bool get missingStartupTrack => !_queueChanged && _missingSelection;

  int? _openingSelection;
  PlaybackLoad? _pendingLoad;
  TransientPlaybackFile? _loadedFile;
  final _failedEntries = <_QueueEntry>{};
  static const _maxAttempts = 8;

  // The same queue occurrence may start again after repeat-one or a route
  // change. Only a successful foreground resume begins a listen.
  LibraryTrack? _listening;
  void _endListen(PlaybackEndReason reason) {
    final track = _listening;
    _listening = null;
    if (track != null) {
      reportEnd(track, reason);
      // A repeat or shuffle wrap is no longer the user's initial selection.
      _selected?.automatic = true;
    }
  }

  @override
  bool get seeking => _clockHeld;

  @protected
  Future<void> activateOutput() async {}

  @protected
  Future<void> deactivateOutput() async {}

  Future<void> _releaseOutput() async {
    if (!_outputActive) return;
    _outputActive = false;
    try {
      await deactivateOutput();
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.playbackOutputFailed,
        error: error,
        stack: stack,
      );
    }
  }

  @override
  set smartTransition(bool enabled) {
    if (super.smartTransition == enabled) return;
    super.smartTransition = enabled;
    if (enabled) {
      _considerTransition();
    } else {
      _transition?.request._cancel();
      _background(_enqueue(_cancelTransition));
    }
  }

  @override
  set transitionSeconds(int value) {
    super.transitionSeconds = value.clamp(2, 6);
  }

  Future<void> restorePlaybackState() async {
    final saved = await _store?.read();
    if (saved == null || _disposed || _exiting || !canStartLibrary) return;
    _hasSnapshot = true;
    _pendingRestore = saved;
    await _output.setVolume(saved.cursor.volume);
    if (_disposed || _exiting || _queueChanged) return;
    volume = saved.cursor.volume;
    if (saved.sources.isEmpty) _applyRestore(null);
  }

  /// No resolver is constructed until the host has restored the corresponding
  /// accounts and plugins. A user action during that wait always wins.
  void restoreSources(TransientTrack? Function(Object?) resolve) =>
      _applyRestore(resolve);

  void _applyRestore(TransientTrack? Function(Object?)? resolve) {
    final saved = _pendingRestore;
    if (saved == null ||
        _disposed ||
        _exiting ||
        _selection != 0 ||
        _queueChanged) {
      return;
    }
    _pendingRestore = null;
    final state = _store!.resolve(saved, resolve);
    _missingSelection = saved.local.isNotEmpty && !state.selectionFound;
    _requestedTransientOwners.addAll(
      state.tracks.whereType<TransientTrack>().map((t) => t.owner),
    );
    for (final track in state.tracks) {
      _entries.add(_QueueEntry(track)..index = _entries.length);
    }
    tracks = state.tracks;
    final cursor = state.cursor;
    index = cursor.index;
    mode = cursor.mode;
    _next.addAll({
      for (final i in cursor.next)
        if (i != index) _entries[i],
    });
    _resetShuffle();
    duration = cursor.duration > Duration.zero
        ? cursor.duration
        : _trackDuration;
    position.value = _bounded(cursor.position);
    notifyListeners();
  }

  Future<void> savePlaybackState() async {
    await _tail;
    if (!_disposed) await _save(full: true);
  }

  /// Releases session-only audio before the application exits.
  Future<void> prepareForExit() async {
    _exiting = true;
    _endListen(PlaybackEndReason.interrupted);
    _pendingLoad?._cancel();
    _transition?.request._cancel();
    await _enqueue(_cancelTransition);
    await _preparing;
    // Save the queue while its account-bound rows still exist. Neither
    // session teardown nor the later dispose may replace it with leftovers.
    await _save(full: true, exiting: true);
    for (final owner in _requestedTransientOwners.toList()) {
      await revokeTransientPlayback(owner);
    }
  }

  Future<void> _save({bool full = false, bool exiting = false}) {
    _checkpoint.reset();
    final store = _store;
    if (store == null ||
        (_exiting && !exiting) ||
        _pendingRestore != null ||
        _missingSelection) {
      return Future<void>.value();
    }
    return store.save((
      tracks: tracks,
      cursor: (
        index: index,
        next: [for (final entry in _next) entry.index],
        mode: mode,
        volume: volume,
        duration: duration,
        position: _bounded(position.value),
      ),
    ), full: full);
  }

  Duration get _trackDuration =>
      Duration(milliseconds: max(0, current?.durationMs ?? 0));
  _QueueEntry? get _selected =>
      index >= 0 && index < _entries.length ? _entries[index] : null;

  @override
  String? get recommendationScene => _selected?.recommendationScene;
  @override
  bool get automaticSelection => _selected?.automatic ?? false;

  @override
  List<int> get pendingPositions => [for (final e in _next) e.index];

  void _refreshTracks() {
    _queueChanged = true;
    _pendingRestore = null;
    _missingSelection = false;
    for (var i = 0; i < _entries.length; i++) {
      _entries[i].index = i;
    }
    tracks = List.unmodifiable(_entries.map((entry) => entry.track));
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _tail.then((_) async {
      if (_disposed) return;
      try {
        await operation();
        final mix = _transition;
        if (!_disposed && mix != null && !_transitionIsCurrent(mix)) {
          await _abandonTransition(mix);
        }
      } finally {
        // Keep focus during a pause and across track changes. Release it only
        // after the queued operation has settled with nothing left to play.
        if (_outputActive && !playing && (_loaded == null || _atEnd)) {
          await _releaseOutput();
        }
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  void _background(Future<void> operation) {
    unawaited(
      operation.catchError((Object error, StackTrace stack) {
        if (_disposed) return;
        diagnosticLog.record(
          DiagnosticEvent.playbackOutputFailed,
          error: error,
          stack: stack,
        );
        errors.add('播放操作失败，请重试');
      }),
    );
  }

  Future<void> _changed() async {
    if (_disposed) return;
    notifyListeners();
    await _save();
  }

  void _resetShuffle() {
    if (mode == PlayMode.shuffle) {
      _shuffle.reset(_entries, _selected);
    } else {
      _shuffle.reset(const [], null);
    }
  }

  @override
  Future<void> open(List<LibraryTrack> items, int start) => _open(items, start);

  @override
  Future<void> openQueue(
    List<LibraryTrack> items,
    int start, {
    PlayMode? mode,
  }) => _open(items, start, mode: mode, pickedTrack: false);

  @override
  Future<void> openRecommendations(
    List<LibraryTrack> items,
    int start, {
    String scene = '',
    bool pickedTrack = false,
  }) =>
      _open(items, start, recommendationScene: scene, pickedTrack: pickedTrack);

  Future<void> openInMode(List<LibraryTrack> items, int start, PlayMode mode) =>
      _open(items, start, mode: mode);

  Future<void> _open(
    List<LibraryTrack> items,
    int start, {
    PlayMode? mode,
    String? recommendationScene,
    bool pickedTrack = true,
  }) {
    if (start < 0 || start >= items.length) return Future<void>.value();
    _requestedFirstTrack = items[start];
    _requestedTransientOwners
      ..clear()
      ..addAll(items.whereType<TransientTrack>().map((track) => track.owner));
    final selection = _openingSelection = _cancelSelection();
    final pause = _pause;
    final entries = [
      for (final (i, track) in items.indexed)
        _QueueEntry(
          track,
          recommendationScene: recommendationScene,
          automatic: i != start || !pickedTrack,
        ),
    ];
    return _enqueue(() async {
      if (_openingSelection == selection) _openingSelection = null;
      if (_selection != selection) return;
      final first = entries[start];
      entries.removeWhere((entry) {
        final track = entry.track;
        return track is TransientTrack &&
            !_requestedTransientOwners.contains(track.owner);
      });
      final firstIndex = entries.indexOf(first);
      if (firstIndex == -1) return;
      _endListen(PlaybackEndReason.replaced);
      _resumeRequired = _sleeping || pause != _pause;
      _entries
        ..clear()
        ..addAll(entries);
      _next.clear();
      index = firstIndex;
      if (mode != null) this.mode = mode;
      _refreshTracks();
      _resetShuffle();
      await _loadFrom(first, selection, pause, play: true);
    });
  }

  @override
  Future<void> jump(int target) {
    if (_openingTransientQueue) return Future<void>.value();
    if (target < 0 || target >= _entries.length) return Future<void>.value();
    final entry = _entries[target];
    final selection = _cancelSelection();
    final pause = _pause;
    return _enqueue(() async {
      if (_selection != selection || !_entries.contains(entry)) return;
      _endListen(
        identical(entry, _selected)
            ? PlaybackEndReason.replaced
            : PlaybackEndReason.skipped,
      );
      entry.automatic = false;
      _resumeRequired = _sleeping || pause != _pause;
      if (mode == PlayMode.shuffle) _shuffle.visit(entry);
      await _loadFrom(entry, selection, pause, play: true);
    });
  }

  @override
  Future<void> insertAndPlay(LibraryTrack track, {required int limit}) {
    if (_entries.length >= limit) {
      errors.add('播放队列已满（最多 $limit 首）');
      return Future<void>.value();
    }
    if (track is TransientTrack) _requestedTransientOwners.add(track.owner);
    _requestedFirstTrack = track;
    final selection = _openingSelection = _cancelSelection();
    final pause = _pause;
    return _enqueue(() async {
      if (_openingSelection == selection) _openingSelection = null;
      if (_selection != selection) return;
      if (_entries.length >= limit) {
        errors.add('播放队列已满（最多 $limit 首）');
        return;
      }
      if (track is TransientTrack &&
          !_requestedTransientOwners.contains(track.owner)) {
        return;
      }
      _endListen(PlaybackEndReason.skipped);
      final entry = _QueueEntry(track, automatic: false);
      _entries.insert(_entries.isEmpty ? 0 : index + 1, entry);
      for (final queued in _entries.map((entry) => entry.track)) {
        if (queued is TransientTrack) {
          _requestedTransientOwners.add(queued.owner);
        }
      }
      _refreshTracks();
      _resumeRequired = _sleeping || pause != _pause;
      if (mode == PlayMode.shuffle) _shuffle.visit(entry);
      await _loadFrom(entry, selection, pause, play: true);
    });
  }

  @override
  Future<void> step(int delta) {
    if (delta == 0 || _openingTransientQueue) return Future<void>.value();
    final selection = _pendingLoad == null ? _selection : _cancelSelection();
    final pause = _pause;
    return _enqueue(() async {
      if (_selection != selection || current == null) return;
      final next = _target(delta: delta);
      if (next == null) return;
      _endListen(PlaybackEndReason.skipped);
      _resumeRequired = _sleeping || pause != _pause;
      await _loadFrom(next, selection, pause, play: true);
    });
  }

  bool get _openingTransientQueue =>
      _openingSelection != null &&
      (_requestedTransientOwners.isNotEmpty ||
          tracks.any((t) => t is TransientTrack));

  int _cancelSelection() {
    _failedEntries.clear();
    _pendingLoad?._cancel();
    _transition?.request._cancel();
    return ++_selection;
  }

  @override
  LibraryTrack? get upcomingTrack =>
      _target(natural: true, preview: true)?.track;

  _QueueEntry? _target({
    int delta = 1,
    bool natural = false,
    bool failed = false,
    bool preview = false,
  }) {
    if (_entries.isEmpty) return null;
    // Explicit inserts take precedence over all automatic modes.
    if (delta > 0 && _next.isNotEmpty) {
      final next = _next.first;
      if (!preview && mode == PlayMode.shuffle) _shuffle.visit(next);
      return next;
    }
    if (mode == PlayMode.shuffle) {
      if (preview) return _shuffle.peek(_entries, _selected);
      return delta < 0
          ? _shuffle.previous()
          : _shuffle.advance(_entries, _selected);
    }
    if (natural && mode == PlayMode.repeatOne && !failed) return _selected;
    final target = index + delta;
    if (natural && mode != PlayMode.repeatAll && target == _entries.length) {
      return null;
    }
    return _entries[target % _entries.length];
  }

  Future<void> _finish(bool failed, int selection, int pause) async {
    _endListen(failed ? PlaybackEndReason.failed : PlaybackEndReason.completed);
    if (!failed && await _handoff(selection, pause)) return;
    if (_disposed || selection != _selection) return;
    await _cancelTransition();
    if (_disposed || selection != _selection || pause != _pause) return;
    final track = current!;
    if (failed) {
      diagnosticLog.record(
        DiagnosticEvent.playbackInterrupted,
        operation: _loaded,
        result: track is TransientTrack
            ? DiagnosticResult.cloud
            : DiagnosticResult.local,
      );
    }
    playing = false;
    if (failed) _failedEntries.add(_selected!);
    final next =
        failed && (!skipOnFailure || _failedEntries.length >= _maxAttempts)
        ? null
        : _target(natural: true, failed: failed);
    if (next == null || (failed && _failedEntries.contains(next))) {
      _atEnd = !failed;
      if (failed) {
        _loaded = null;
        errors.add(
          track is TransientTrack
              ? '云端音频播放中断，请重试'
              : '无法继续播放「${track.title}」，请检查音频文件',
        );
        await _stopAndRelease();
      } else if (duration > Duration.zero) {
        position.value = duration;
      }
      if (_loadedFile != null) {
        _loaded = null;
        await _stopAndRelease();
      }
      unawaited(_changed());
      return;
    }
    await _loadFrom(
      next,
      selection,
      pause,
      play: true,
      previousFailure: failed ? track : null,
    );
  }

  Future<void> _loadFrom(
    _QueueEntry first,
    int selection,
    int pause, {
    required bool play,
    Duration start = Duration.zero,
    LibraryTrack? previousFailure,
    bool skip = true,
    bool fadeIn = false,
  }) async {
    bool stale() => _disposed || selection != _selection;
    bool canPlay() => play && !_resumeRequired && !_sleeping && pause == _pause;
    if (stale()) return;
    await _cancelTransition();
    if (stale()) return;
    _missingSelection = false;
    _failedTransition = null;
    playing = false;
    _loaded = null;
    _atEnd = false;
    if (_loadedFile == null) {
      await _output.pause();
    } else {
      await _stopAndRelease();
    }
    var skipped = previousFailure == null ? 0 : 1;
    if (previousFailure == null) _failedEntries.clear();
    _QueueEntry? entry = first;
    var failure = previousFailure == null
        ? null
        : previousFailure is TransientTrack
        ? '云端音频播放中断，请重试'
        : '无法继续播放「${previousFailure.title}」，请检查音频文件';

    while (entry != null &&
        skipped < _maxAttempts &&
        !stale() &&
        !_failedEntries.contains(entry)) {
      entry.appendBatch = null;
      _next.remove(entry);
      index = entry.index;
      duration = _trackDuration;
      position.value = entry == first ? _bounded(start) : Duration.zero;
      notifyListeners();
      if (stale()) return;
      final track = entry.track;
      final source = ++_source;
      final kind = track is TransientTrack
          ? DiagnosticResult.cloud
          : DiagnosticResult.local;
      diagnosticLog.record(
        DiagnosticEvent.playbackLoad,
        operation: source,
        result: kind,
      );
      var accessible = false;
      Duration? length;
      if (track is TransientTrack) {
        try {
          length = await _loadTransient(track, source, stale);
          if (length == null) {
            if (!stale()) {
              diagnosticLog.record(
                DiagnosticEvent.playbackDecodeFailed,
                operation: source,
                result: kind,
              );
            }
            failure = '无法解码云端音频，请重试';
          }
        } on TransientPlaybackFailure catch (error) {
          failure = error.message;
        }
      } else {
        accessible = await _localFileExists(track.path);
        if (stale()) return;
        if (accessible) {
          try {
            length = await _output.load(track.path, source, cancelled: stale);
          } catch (error, stack) {
            diagnosticLog.record(
              DiagnosticEvent.playbackOutputFailed,
              operation: source,
              result: kind,
              error: error,
              stack: stack,
            );
          }
        }
      }
      if (stale()) {
        if (length != null) await _stopAndRelease();
        return;
      }
      if (length != null) {
        _loaded = source;
        if (length > Duration.zero) duration = length;
        final resumeAt = _bounded(entry == first ? start : Duration.zero);
        position.value = resumeAt;
        try {
          if (resumeAt > Duration.zero) await _output.seek(resumeAt);
          if (canPlay() && !stale()) {
            await _resumeLoaded(stale, canPlay, fadeIn: fadeIn);
          }
        } catch (error, stack) {
          if (!stale()) {
            reportEnd(track, PlaybackEndReason.failed);
            diagnosticLog.record(
              DiagnosticEvent.playbackOutputFailed,
              operation: source,
              result: kind,
              error: error,
              stack: stack,
            );
          }
          failure = '无法启动音频播放，请重试';
          _loaded = null;
          await _stopAndRelease();
        } finally {
          if (stale()) {
            _loaded = null;
            await _stopAndRelease();
          } else {
            if (_loaded == source) {
              diagnosticLog.record(
                DiagnosticEvent.playbackReady,
                operation: source,
                result: kind,
              );
            }
            unawaited(_changed());
          }
        }
        if (stale()) return;
        if (_loaded == source) {
          if (skipped > 0) errors.add('已跳过 $skipped 首歌曲。$failure');
          return;
        }
      } else {
        reportEnd(track, PlaybackEndReason.failed);
        if (track is! TransientTrack) {
          diagnosticLog.record(
            accessible
                ? DiagnosticEvent.playbackDecodeFailed
                : DiagnosticEvent.playbackFileMissing,
            operation: source,
            result: kind,
          );
          failure ??= accessible
              ? '无法解码「${track.title}」，请检查音频文件'
              : '无法访问「${track.title}」，请重新导入歌曲所在文件夹';
        }
      }
      if (stale()) return;
      _failedEntries.add(entry);
      skipped++;
      entry =
          skip &&
              skipOnFailure &&
              canPlay() &&
              _failedEntries.length < _maxAttempts
          ? _target(natural: true, failed: true)
          : null;
    }

    if (stale()) return;
    await _stopAndRelease();
    if (stale()) return;
    unawaited(_changed());
    if (failure != null) errors.add(failure);
  }

  Future<Duration?> _loadTransient(
    TransientTrack track,
    int source,
    bool Function() stale,
  ) async {
    final request = _pendingLoad = PlaybackLoad._(source);
    TransientPlaybackFile? file;
    try {
      file = await track._resolve(request);
      if (stale() || !await _localFileExists(file.path)) return null;
      if (stale()) return null;
      final length = await _output.load(file.path, source, cancelled: stale);
      if (length != null) {
        _loadedFile = file;
        file = null;
      }
      return length;
    } on TransientPlaybackFailure {
      rethrow;
    } catch (_) {
      throw const TransientPlaybackFailure('无法解码云端音频，请重试');
    } finally {
      _pendingLoad = null;
      await file?.release();
    }
  }

  Future<void> _stopAndRelease() async {
    final file = _loadedFile;
    _loadedFile = null;
    try {
      await _output.stop();
    } finally {
      await file?.release();
    }
  }

  Future<void> _volumeRamp(
    double start,
    double end,
    bool Function() current,
  ) async {
    for (var step = 1; step <= 9 && current(); step++) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      if (!current()) break;
      await _setMasterVolume(start + (end - start) * step / 9);
    }
  }

  Future<void> _resumeLoaded(
    bool Function() stale,
    bool Function() canPlay, {
    bool fadeIn = false,
  }) async {
    try {
      await activateOutput();
      _outputActive = true;
    } catch (error, stack) {
      // Losing focus is independent of the selected file. Skipping to the
      // next entry would lose the user's position and request focus again.
      if (!stale() && canPlay()) {
        diagnosticLog.record(
          DiagnosticEvent.playbackOutputFailed,
          error: error,
          stack: stack,
        );
        errors.add('暂时无法获取音频焦点，请稍后再播放');
      }
      return;
    }
    bool current() => !stale() && canPlay();
    if (!current()) return;
    final fade = fadeIn && fadePlayback && volume > 0;
    if (fade) await _setMasterVolume(0);
    try {
      if (!current()) return;
      await _resumeOutputs();
      if (current() && fade) await _volumeRamp(0, volume, current);
      if (!current()) {
        await _pauseOutputs();
        return;
      }
      playing = true;
      _listening = this.current;
    } finally {
      if (fade) await _setMasterVolume(volume);
    }
  }

  @override
  Future<void> toggle() => _requestPlay(toggle: true);

  Future<void> resumeOnStartup() async {
    if (_disposed ||
        _exiting ||
        _selection != 0 ||
        _queueChanged ||
        _pendingRestore != null ||
        _missingSelection ||
        playing ||
        current == null) {
      return;
    }
    await _requestPlay();
  }

  Future<void> _requestPlay({bool toggle = false}) {
    final selection = _selection;
    final pause = _pause;
    return _enqueue(() async {
      final entry = _selected;
      if (entry == null ||
          _sleeping ||
          pause != _pause ||
          selection != _selection) {
        return;
      }
      if (playing) {
        if (toggle) {
          await _pauseOutput(
            fade: fadePlayback,
            selection: selection,
            pause: pause,
          );
        }
        return;
      }
      _resumeRequired = false;
      if (_loaded == null || _atEnd) {
        var start = position.value;
        if (_atEnd || (duration > Duration.zero && start >= duration)) {
          start = Duration.zero;
        }
        await _loadFrom(
          entry,
          selection,
          pause,
          play: true,
          start: start,
          fadeIn: true,
        );
        return;
      }
      await _resumeLoaded(
        () => _disposed || selection != _selection,
        () => pause == _pause && !_resumeRequired && !_sleeping,
        fadeIn: true,
      );
      unawaited(_changed());
    });
  }

  Future<void> pause({bool fade = true}) {
    final pause = ++_pause;
    final selection = _selection;
    return _enqueue(
      () => _pauseOutput(
        fade: fade && fadePlayback,
        selection: selection,
        pause: pause,
      ),
    );
  }

  Future<void> _pauseOutput({
    bool fade = false,
    int? selection,
    int? pause,
  }) async {
    if (!playing) {
      await _save();
      return;
    }
    final ramp =
        fade && volume > 0 && selection == _selection && pause == _pause;
    try {
      if (ramp) {
        await _volumeRamp(
          volume,
          0,
          () => !_disposed && selection == _selection && pause == _pause,
        );
      }
    } finally {
      await _pauseOutputs();
      playing = false;
      if (ramp) await _setMasterVolume(volume);
      await _changed();
    }
  }

  /// Route changes and sleep preserve the selected song and position. Only an
  /// explicit play or track selection can resume on the new route.
  Future<void> suspendPlayback({bool sleeping = false}) {
    if (sleeping) _sleeping = true;
    _resumeRequired = true;
    _endListen(PlaybackEndReason.interrupted);
    return pause(fade: false);
  }

  Future<void> wakePlayback() {
    _sleeping = false;
    return suspendPlayback();
  }

  @override
  Future<void> seek(Duration value) {
    final selection = _selection;
    return _enqueue(() async {
      if (current == null || selection != _selection) return;
      final target = _bounded(value);
      _clockHeld = true;
      try {
        await _cancelTransition();
        if (_loaded != null) await _output.seek(target);
        if (_disposed) return;
        _atEnd = false;
        position.value = target;
        unawaited(_changed());
      } finally {
        _clockHeld = false;
      }
    });
  }

  Duration _bounded(Duration value) {
    if (value < Duration.zero) return Duration.zero;
    return duration > Duration.zero && value > duration ? duration : value;
  }

  @override
  Future<void> setVolume(double value) => _enqueue(() async {
    if (!value.isFinite) return;
    final next = value.clamp(0.0, 100.0);
    if (volume == next) return;
    await _setMasterVolume(next);
    volume = next;
    unawaited(_changed());
  });

  @override
  Future<void> setMode(PlayMode value) => _enqueue(() async {
    if (mode == value) return;
    mode = value;
    _resetShuffle();
    unawaited(_changed());
  });

  @override
  Future<void> queueLocalMix(
    LibraryTrack anchor,
    List<LibraryTrack> items,
  ) => _enqueue(() async {
    if (!identical(current, anchor) || _openingSelection != null || _exiting) {
      throw StateError('当前歌曲已切换');
    }
    if (items.isEmpty) return;
    final paths = items.map((t) => t.path).toSet();
    final stale = _entries
        .skip(index + 1)
        .where((e) => paths.contains(e.track.path))
        .toSet();
    final added = [
      for (final track in items) _QueueEntry(track, recommendationScene: ''),
    ];
    _entries.removeWhere(stale.contains);
    _entries.insertAll(index + 1, added);
    _next
      ..removeWhere(stale.contains)
      ..insertAll(0, added);
    _refreshTracks();
    _resetShuffle();
    unawaited(_changed());
  });

  @override
  Future<void> playNext(LibraryTrack track) {
    if (track is TransientTrack) _requestedTransientOwners.add(track.owner);
    return _enqueue(() async {
      if (track is TransientTrack &&
          !_requestedTransientOwners.contains(track.owner)) {
        return;
      }
      final entry = _QueueEntry(track, automatic: false);
      if (_entries.isEmpty) {
        _entries.add(entry);
        index = 0;
        _resetShuffle();
      } else {
        final after = _next.isEmpty ? index : _next.last.index;
        final currentEntry = _selected;
        _entries.insert(after + 1, entry);
        _next.add(entry);
        if (after < currentEntry!.index) index++;
      }
      _refreshTracks();
      if (_entries.length == 1) duration = _trackDuration;
      unawaited(_changed());
    });
  }

  @override
  Future<UpcomingEdit?> reviseUpcoming({
    required List<LibraryTrack> snapshot,
    required int anchor,
    List<int> keep = const [],
    List<LibraryTrack> add = const [],
    required bool Function() stillValid,
  }) async {
    final selection = _selection;
    final before = mode;
    UpcomingEdit? edit;
    bool busy() =>
        _disposed ||
        _exiting ||
        _openingSelection != null ||
        _pendingLoad != null ||
        _transition?.mixing == true ||
        _atEnd ||
        _selection != selection ||
        index != anchor ||
        current == null;
    await _enqueue(() async {
      if (busy() ||
          mode != before ||
          !identical(snapshot, tracks) ||
          !stillValid()) {
        return;
      }
      final pins = _next.where((entry) => entry.index > anchor).toList();
      final used = {for (final entry in pins) entry.index};
      for (final i in keep) {
        if (i <= anchor || i >= _entries.length || !used.add(i)) return;
      }
      final original = [..._entries];
      final ordered = [
        ...original.take(anchor + 1),
        ...pins,
        for (final i in keep) original[i],
        for (final track in add) _QueueEntry(track),
      ];
      _requestedTransientOwners.addAll(
        add.whereType<TransientTrack>().map((t) => t.owner),
      );
      // Do not immediately reshuffle planned entries. A deliberate single
      // track loop stays in effect until the listener changes it.
      final after = before == PlayMode.repeatOne ? before : PlayMode.sequential;
      void replace(List<_QueueEntry> entries, PlayMode value) {
        _entries
          ..clear()
          ..addAll(entries);
        mode = value;
        _refreshTracks();
        _resetShuffle();
        unawaited(_changed());
      }

      replace(ordered, after);
      final changed = tracks;
      edit = UpcomingEdit._(() async {
        var restored = false;
        await _enqueue(() async {
          if (busy() ||
              !identical(tracks, changed) ||
              mode != after ||
              snapshot.whereType<TransientTrack>().any(
                (t) => !_requestedTransientOwners.contains(t.owner),
              )) {
            return;
          }
          replace(original, before);
          restored = true;
        });
        return restored;
      });
    });
    return edit;
  }

  @override
  Future<QueueAppend?> appendTracks(
    List<LibraryTrack> items, {
    bool Function()? stillValid,
    int limit = 1000,
    String? recommendationScene,
  }) async {
    if (_disposed ||
        _exiting ||
        current == null ||
        items.isEmpty ||
        _openingSelection != null ||
        tracks.length >= limit) {
      return null;
    }
    final previous = tracks;
    final cursor = index;
    final selection = _selection;
    final playMode = mode;
    final added = List<LibraryTrack>.unmodifiable(
      items.take(limit - tracks.length),
    );
    QueueAppend? receipt;
    await _enqueue(() async {
      if (_exiting ||
          !identical(previous, tracks) ||
          selection != _selection ||
          cursor != index ||
          playMode != mode ||
          stillValid?.call() == false) {
        return;
      }
      // Appending at a wraparound would silently change a transition which
      // has already reserved the first song of the next round.
      if (_transition != null &&
          mode == PlayMode.repeatAll &&
          _next.isEmpty &&
          index == _entries.length - 1) {
        return;
      }
      final batch = Object();
      final entries = [
        for (final track in added)
          _QueueEntry(track, recommendationScene: recommendationScene)
            ..appendBatch = batch,
      ];
      for (final track in added.whereType<TransientTrack>()) {
        _requestedTransientOwners.add(track.owner);
      }
      _entries.addAll(entries);
      if (mode == PlayMode.shuffle) _shuffle.append(entries);
      _refreshTracks();
      receipt = QueueAppend._(
        added,
        () => _undoAppend(batch),
        () =>
            _entries.length > index + 1 &&
            identical(_entries.last.appendBatch, batch),
      );
      unawaited(_changed());
    });
    return receipt;
  }

  Future<int> _undoAppend(Object batch) async {
    var removed = 0;
    await _enqueue(() async {
      if (_exiting) return;
      // Exact occurrence identity protects duplicates, explicit inserts,
      // manually moved rows and already-played songs even after a jump back.
      while (_entries.length > index + 1) {
        final last = _entries.last;
        if (!identical(last.appendBatch, batch) ||
            identical(_transition?.next, last)) {
          break;
        }
        _entries.removeLast();
        if (mode == PlayMode.shuffle) _shuffle.remove(last);
        removed++;
      }
      if (removed == 0) return;
      _refreshTracks();
      unawaited(_changed());
    });
    return removed;
  }

  @override
  Future<void> moveToNext(int from, LibraryTrack expected) =>
      _enqueue(() async {
        final selected = _selected;
        if (selected == null ||
            from < 0 ||
            from >= _entries.length ||
            !identical(_entries[from].track, expected) ||
            from == index) {
          return;
        }
        final destination = from < index ? index : index + 1;
        final entry = _entries.removeAt(from);
        entry.appendBatch = null;
        entry.automatic = false;
        _entries.insert(destination, entry);
        _next
          ..remove(entry)
          ..insert(0, entry);
        _refreshTracks();
        index = selected.index;
        unawaited(_changed());
      });

  @override
  Future<void> removeAt(int target) {
    if (target == index && _pendingLoad != null) _cancelSelection();
    final pause = _pause;
    return _enqueue(() async {
      if (target < 0 || target >= _entries.length) return;
      final selected = _selected;
      final removed = _entries.removeAt(target);
      if (identical(selected, removed)) _endListen(PlaybackEndReason.removed);
      removed.index = -1;
      _next.remove(removed);
      _shuffle.remove(removed);
      _refreshTracks();
      if (_entries.isEmpty) {
        await _clearSelection();
      } else if (identical(removed, selected)) {
        final entry = _entries[min(target, _entries.length - 1)];
        index = entry.index;
        if (mode == PlayMode.shuffle) _shuffle.visit(entry);
        await _loadFrom(entry, _selection, pause, play: playing, skip: playing);
      } else {
        index = selected!.index;
        unawaited(_changed());
      }
    });
  }

  @override
  Future<void> move(int from, int to) => _enqueue(() async {
    if (from == to || min(from, to) < 0 || max(from, to) >= _entries.length) {
      return;
    }
    final selected = _selected!;
    _entries[from].appendBatch = null;
    _entries.insert(to, _entries.removeAt(from));
    _refreshTracks();
    index = selected.index;
    unawaited(_changed());
  });

  @override
  Future<void> clearQueue() {
    _requestedTransientOwners.clear();
    _cancelSelection();
    return _enqueue(() async {
      _endListen(PlaybackEndReason.removed);
      _entries.clear();
      _next.clear();
      _resetShuffle();
      _refreshTracks();
      await _clearSelection();
    });
  }

  /// Invalidates only this cloud session. A newer queue selection wins.
  Future<void> revokeTransientPlayback(Object owner) {
    if (!_requestedTransientOwners.remove(owner)) {
      return Future<void>.value();
    }
    bool owned(LibraryTrack? track) =>
        track is TransientTrack && identical(track.owner, owner);
    if (owned(_transition?.next.track)) _transition?.request._cancel();
    if (owned(current) ||
        (_openingSelection != null && owned(_requestedFirstTrack))) {
      _cancelSelection();
    }
    return _enqueue(() async {
      final selected = _selected;
      if (!_entries.any((entry) => owned(entry.track))) return;
      if (owned(selected?.track)) _endListen(PlaybackEndReason.interrupted);
      _entries.removeWhere((entry) => owned(entry.track));
      _next.removeWhere((entry) => owned(entry.track));
      _refreshTracks();
      if (selected != null && !owned(selected.track)) {
        index = _entries.indexOf(selected);
        _resetShuffle();
        await _changed();
      } else {
        // An inserted local song remains available for an explicit play.
        index = 0;
        _resetShuffle();
        await _clearSelection();
        if (_entries.isNotEmpty) {
          duration = _trackDuration;
          notifyListeners();
        }
      }
    });
  }

  Future<void> _clearSelection() async {
    await _cancelTransition();
    _loaded = null;
    _atEnd = false;
    index = 0;
    playing = false;
    duration = Duration.zero;
    position.value = Duration.zero;
    try {
      await _stopAndRelease();
    } finally {
      await _changed();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _endListen(PlaybackEndReason.interrupted);
    final saved = _save(full: true);
    _disposed = true;
    _cancelSelection();
    _transition?.timer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _closed.complete(_finishClosing(saved));
    super.dispose();
  }

  Future<void> _finishClosing(Future<void> saved) async {
    // A failed checkpoint must never strand a live decoder or its file lease.
    try {
      await Future.wait([_tail, saved]).whenComplete(() => _preparing);
    } finally {
      try {
        await Future.wait([
          _releaseOutput(),
          _output.dispose(),
          if (_standby case final other?) other.dispose(),
        ]);
      } finally {
        final loaded = _loadedFile;
        final transition = _transition?.file;
        _loadedFile = null;
        _transition = null;
        await Future.wait([
          if (loaded != null) loaded.release(),
          if (transition != null) transition.release(),
        ]);
      }
    }
  }

  /// Completes after [dispose] has saved the checkpoint and released output.
  Future<void> get closed => _closed.future;
}

class _ShuffleOrder {
  _ShuffleOrder(this.random);
  final Random random;
  final _history = <_QueueEntry>[];
  final _remaining = <_QueueEntry>{};
  final _order = <_QueueEntry>[];
  var _cursor = -1;

  void append(List<_QueueEntry> entries) {
    // Pull from the back, leaving this round's preview and history intact.
    _order.insertAll(0, entries.reversed);
    _remaining.addAll(entries);
  }

  void reset(List<_QueueEntry> entries, _QueueEntry? current) {
    _history.clear();
    _cursor = -1;
    _refill(entries, current);
    if (current != null) visit(current);
  }

  void _refill(List<_QueueEntry> entries, _QueueEntry? current) {
    _order
      ..clear()
      ..addAll(entries)
      ..shuffle(random);
    _remaining
      ..clear()
      ..addAll(entries);
    if (_order.length > 1 && identical(_order.last, current)) {
      _order.last = _order.first;
      _order.first = current!;
    }
  }

  void visit(_QueueEntry entry) {
    _remaining.remove(entry);
    if (_cursor >= 0 && identical(_history[_cursor], entry)) return;
    _history.removeRange(_cursor + 1, _history.length);
    _history.add(entry);
    _cursor++;
  }

  _QueueEntry? previous() => _cursor > 0 ? _history[--_cursor] : null;

  // Preview the next occurrence without consuming shuffled history.
  _QueueEntry? peek(List<_QueueEntry> entries, _QueueEntry? current) {
    if (_cursor + 1 < _history.length) return _history[_cursor + 1];
    if (_remaining.isEmpty) _refill(entries, current);
    for (final item in _order.reversed) {
      if (_remaining.contains(item)) return item;
    }
    return null;
  }

  _QueueEntry? advance(List<_QueueEntry> entries, _QueueEntry? current) {
    if (_cursor + 1 < _history.length) return _history[++_cursor];
    if (_remaining.isEmpty) _refill(entries, current);
    while (_order.isNotEmpty) {
      final entry = _order.removeLast();
      if (!_remaining.contains(entry)) continue;
      visit(entry);
      // Retain the current and previous round for the back button.
      if (_history.length > max(64, entries.length * 3)) {
        final remove = _history.length - entries.length * 2;
        _history.removeRange(0, remove);
        _cursor -= remove;
      }
      return entry;
    }
    return null;
  }

  void remove(_QueueEntry entry) {
    _remaining.remove(entry);
    for (var i = _history.length - 1; i >= 0; i--) {
      if (identical(_history[i], entry)) {
        _history.removeAt(i);
        if (i <= _cursor) _cursor--;
      }
    }
  }
}
