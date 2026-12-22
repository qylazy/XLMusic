part of 'playback.dart';

/// A preview owns its private decoder load and temporary cloud file until
/// natural EOF commits this exact queue occurrence. The outgoing song remains
/// the source of the playback clock, history, and media session until then.
final class _Transition {
  _Transition(this.outgoing, this.next, int source)
    : request = PlaybackLoad._(source);

  final int outgoing;
  final _QueueEntry next;
  final PlaybackLoad request;
  int get source => request.sequence;
  TransientPlaybackFile? file;
  bool ready = false;
  Duration duration = Duration.zero;
  Duration position = Duration.zero;

  Duration? start;
  bool get mixing => start != null;
  Duration overlap = Duration.zero;
  final elapsed = Stopwatch();
  Timer? timer;
  double progress = 0;
}

extension _SmartTransition on PlaybackDeck {
  static const _minimumLength = Duration(seconds: 5);
  static const _minimumOverlap = Duration(milliseconds: 350);

  Duration _window(Duration incoming) {
    final shortest = incoming > Duration.zero && incoming < duration
        ? incoming
        : duration;
    if (shortest < _minimumLength) return Duration.zero;
    // Protect brief tracks and the start of the next handoff.
    final requested = Duration(seconds: transitionSeconds);
    return shortest ~/ 4 < requested ? shortest ~/ 4 : requested;
  }

  bool _transitionIsCurrent(_Transition mix) {
    if (_disposed ||
        _exiting ||
        !smartTransition ||
        mix.request.isCancelled ||
        !identical(_transition, mix) ||
        mix.outgoing != _loaded) {
      return false;
    }
    final track = mix.next.track;
    if (track is TransientTrack &&
        !_requestedTransientOwners.contains(track.owner)) {
      return false;
    }
    return identical(_target(natural: true, preview: true), mix.next);
  }

  void _considerTransition() {
    if (_disposed ||
        _exiting ||
        !playing ||
        _atEnd ||
        _clockHeld ||
        _sleeping ||
        _resumeRequired ||
        !smartTransition ||
        _createTransitionOutput == null ||
        _checkingTransition ||
        _loaded == null ||
        _entries.length < 2 ||
        duration < _minimumLength) {
      return;
    }
    final left = duration - position.value;
    if (_transition == null &&
        (left > Duration(seconds: transitionSeconds + 10) ||
            left < _minimumOverlap)) {
      return;
    }
    if (_transition case final mix? when !mix.ready) return;
    final source = _loaded!;
    _checkingTransition = true;
    _background(
      _enqueue(() async {
        try {
          if (_disposed ||
              _exiting ||
              !playing ||
              !smartTransition ||
              _sleeping ||
              _resumeRequired ||
              _loaded != source) {
            return;
          }
          if (_transition case final mix?) {
            if (mix.ready && _transitionIsCurrent(mix)) await _advanceMix(mix);
            return;
          }
          final next = _target(natural: true, preview: true);
          if (next == null || _failedTransition == (source, next)) return;
          final track = next.track;
          final now = current;
          if (track.path == now?.path ||
              (track is TransientTrack &&
                  now is TransientTrack &&
                  track.musicRow != null &&
                  track.musicRow?.key == now.musicRow?.key)) {
            return;
          }
          final window = _window(Duration(milliseconds: track.durationMs));
          final lead = Duration(seconds: track is TransientTrack ? 10 : 2);
          final remaining = duration - position.value;
          if (window == Duration.zero ||
              remaining > window + lead ||
              remaining > duration ~/ 2 ||
              remaining < _minimumOverlap) {
            return;
          }
          final mix = _transition = _Transition(source, next, ++_source);
          // Keep network and decoder startup off the transport command queue.
          // A newer preview waits for the previous one to relinquish the spare.
          _preparing = _preparing.then((_) => _prepareTransition(mix));
        } finally {
          _checkingTransition = false;
        }
      }),
    );
  }

  Future<void> _prepareTransition(_Transition mix) async {
    bool stale() => !_transitionIsCurrent(mix);
    final track = mix.next.track;
    PlaybackOutput? decoder;
    TransientPlaybackFile? file;
    try {
      if (stale()) return;
      if (track is TransientTrack) {
        file = await track._resolve(mix.request);
      }
      final path = file?.path ?? track.path;
      if (stale() || !await _localFileExists(path) || stale()) return;
      if (_standby == null) {
        final spare = await _createTransitionOutput!();
        _standby = spare;
        if (_disposed) return;
        _listen(spare);
      }
      if (stale()) return;
      decoder = _standby!;
      await decoder.setVolume(0);
      if (stale()) return;
      final length = await decoder.load(path, mix.source, cancelled: stale);
      if (stale() || length == null) return;
      mix.duration = length > Duration.zero
          ? length
          : Duration(milliseconds: track.durationMs);
      if (mix.duration < _minimumLength) return;
      mix.file = file;
      mix.ready = true;
      _considerTransition();
    } catch (error, stack) {
      if (!stale()) _logTransitionFailure(mix, error, stack);
    } finally {
      if (!mix.ready) {
        if (identical(_transition, mix)) {
          _transition = null;
          _failedTransition = (mix.outgoing, mix.next);
        }
        await _releaseTransition(decoder, file, mix);
      }
    }
  }

  Future<void> _advanceMix(_Transition mix) async {
    try {
      if (!mix.mixing) {
        final remaining = duration - position.value;
        if (remaining > _window(mix.duration) || remaining < _minimumOverlap) {
          return;
        }
        // A slow download shortens the fade instead of delaying the song.
        mix.start = position.value;
        mix.overlap = remaining;
        await _standby!.resume();
        if (!_transitionIsCurrent(mix)) return;
        _startTicker(mix);
      }
      final clock = max(
        (position.value - mix.start!).inMicroseconds,
        mix.position.inMicroseconds,
      );
      // Interpolate between decoder timestamps, but never fade to silence if
      // the audio clock stalls. Pausing freezes the interpolation as well.
      final elapsed = max(
        clock,
        min(mix.elapsed.elapsedMicroseconds, clock + 200000),
      );
      final next = (elapsed / mix.overlap.inMicroseconds).clamp(0.0, 1.0);
      if (next <= mix.progress) return;
      mix.progress = next;
      await _setMasterVolume(volume);
      if (next == 1) mix.timer?.cancel();
    } catch (error, stack) {
      _logTransitionFailure(mix, error, stack);
      await _abandonTransition(mix, failed: true);
    }
  }

  void _startTicker(_Transition mix) {
    mix.elapsed.start();
    mix.timer?.cancel();
    mix.timer = Timer.periodic(
      const Duration(milliseconds: 25),
      (_) => _considerTransition(),
    );
  }

  Future<void> _setMasterVolume(double master) async {
    final mix = _transition;
    if (mix == null || !mix.mixing) return _output.setVolume(master);
    final angle = mix.progress * pi / 2;
    // mpv cubes its volume property before applying it to the audio samples.
    // Convert our equal-power envelope to that scale, leaving UI volume intact.
    double gain(PlaybackOutput output, double linear) =>
        master *
        (output is _MpvOutput ? pow(linear, 1 / 3).toDouble() : linear);
    final incoming = _standby!;
    await Future.wait([
      _output.setVolume(gain(_output, mix.progress == 1 ? 0 : cos(angle))),
      incoming.setVolume(gain(incoming, sin(angle))),
    ]);
  }

  Future<void> _pauseOutputs() async {
    final mix = _transition;
    if (mix == null || !mix.mixing) {
      await _output.pause();
      await _cancelTransition();
      return;
    }
    mix.elapsed.stop();
    mix.timer?.cancel();
    await _output.pause();
    try {
      await _standby!.pause();
    } catch (error, stack) {
      _logTransitionFailure(mix, error, stack);
      await _abandonTransition(mix, failed: true);
    }
  }

  Future<void> _resumeOutputs() async {
    final mix = _transition;
    if (mix == null || !mix.mixing) return _output.resume();
    await _output.resume();
    try {
      await _standby!.resume();
      _startTicker(mix);
    } catch (error, stack) {
      _logTransitionFailure(mix, error, stack);
      await _abandonTransition(mix, failed: true);
    }
  }

  Future<bool> _handoff(int selection, int pause) async {
    final mix = _transition;
    if (mix == null || !_transitionIsCurrent(mix)) return false;
    if (!mix.ready) {
      // A slow, authorized download may outlast the song. Let it finish once,
      // without blocking the transport queue or restarting the download.
      if (!_atEnd) {
        _atEnd = true;
        _background(
          Future.any([_preparing, mix.request.cancelled]).then(
            (_) => _enqueue(() async {
              if (_atEnd &&
                  _loaded == mix.outgoing &&
                  playing &&
                  !_exiting &&
                  !_resumeRequired &&
                  selection == _selection &&
                  pause == _pause) {
                await _finish(false, selection, pause);
              }
            }),
          ),
        );
      }
      return true;
    }
    mix.timer?.cancel();
    final incoming = _standby!;
    try {
      await incoming.setVolume(volume);
      if (!mix.mixing) await incoming.resume();
    } catch (error, stack) {
      _logTransitionFailure(mix, error, stack);
      await _abandonTransition(mix, failed: true);
      return false;
    }
    if (!_transitionIsCurrent(mix) ||
        selection != _selection ||
        pause != _pause ||
        _resumeRequired ||
        _sleeping) {
      await _abandonTransition(mix);
      return false;
    }
    final next = _target(natural: true)!;
    assert(identical(next, mix.next));
    final previous = _output;
    final file = _loadedFile;
    _transition = null;
    _failedTransition = null;
    _standby = previous;
    _output = incoming;
    _loaded = mix.source;
    _loadedFile = mix.file;
    next.appendBatch = null;
    _listening = next.track;
    _next.remove(next);
    index = next.index;
    duration = mix.duration;
    position.value = _bounded(mix.position);
    _atEnd = false;
    diagnosticLog.record(
      DiagnosticEvent.playbackReady,
      operation: mix.source,
      result: next.track is TransientTrack
          ? DiagnosticResult.cloud
          : DiagnosticResult.local,
    );
    unawaited(_changed());
    await _releaseTransition(previous, file, mix);
    return true;
  }

  Future<void> _cancelTransition() async {
    if (_transition case final mix?) await _abandonTransition(mix);
  }

  Future<void> _abandonTransition(
    _Transition mix, {
    bool failed = false,
  }) async {
    if (!identical(_transition, mix)) return;
    _transition = null;
    mix.request._cancel();
    mix.timer?.cancel();
    if (failed) _failedTransition = (mix.outgoing, mix.next);
    // Before readiness, _prepareTransition still owns the decoder and file.
    if (!mix.ready) return;
    await _releaseTransition(_standby, mix.file, mix);
    if (mix.mixing && !_disposed) await _output.setVolume(volume);
  }

  Future<void> _releaseTransition(
    PlaybackOutput? output,
    TransientPlaybackFile? file,
    _Transition mix,
  ) async {
    try {
      try {
        await output?.stop();
      } catch (error, stack) {
        _logTransitionFailure(mix, error, stack);
        await output?.setVolume(0);
      } finally {
        await file?.release();
      }
    } catch (error, stack) {
      _logTransitionFailure(mix, error, stack);
    }
  }

  void _logTransitionFailure(_Transition mix, Object error, StackTrace stack) {
    diagnosticLog.record(
      DiagnosticEvent.playbackOutputFailed,
      operation: mix.source,
      error: error,
      stack: stack,
    );
  }
}
