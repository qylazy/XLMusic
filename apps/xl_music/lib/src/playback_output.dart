part of 'playback.dart';

class _MpvOutput implements PlaybackOutput {
  static Future<_MpvOutput> create({
    _MpvOutput? like,
    DesktopAudioFallback Function()? audioFallback,
  }) async {
    final output = _MpvOutput(
      Player(
        configuration: const PlayerConfiguration(
          title: 'XLMusic',
          protocolWhitelist: ['file'],
        ),
      ),
      audioFallback ?? like?._audioFallback ?? _platformFallback,
    );
    try {
      await output.configure();
      if (like != null) {
        // Respect a host-selected output (including headless/null playback)
        // before the second decoder is allowed to open an audio file.
        for (final key in ['ao', 'audio-device', 'mute']) {
          final value = await like.native.getProperty(key);
          if (value.isNotEmpty && value != 'auto') {
            await output.native.setProperty(key, value);
          }
        }
      }
      return output;
    } catch (_) {
      await output.dispose();
      rethrow;
    }
  }

  Future<PlaybackOutput> createTwin() => create(like: this);

  static DesktopAudioFallback? _platformFallback() {
    if (Platform.isAndroid || Platform.isWindows) return PortableAudioFallback();
    if (Platform.isMacOS) return MacAudioFallback();
    return null;
  }

  _MpvOutput(this.player, this._audioFallback)
    : native = player.platform as NativePlayer {
    _position = player.stream.position.listen((time) {
      if (_active case final int source) {
        _clock.add((source: source, time: time));
      }
    });
  }

  final Player player;
  final NativePlayer native;
  final DesktopAudioFallback? Function() _audioFallback;
  late final _fallback = _audioFallback();
  final _clock = StreamController<({int source, Duration time})>.broadcast();
  final _endings = StreamController<({int source, bool failed})>.broadcast();
  late final StreamSubscription<Duration> _position;
  String? _temporaryPath;
  int? _active;
  bool _ended = false;

  Future<void> configure() async {
    // Open one local audio file directly, without interpreting its name as a
    // line in a playlist or following external subtitle/audio references.
    await native.setProperty('load-unsafe-playlists', 'no');
    await native.setProperty('sub-auto', 'no');
    await native.setProperty('audio-file-auto', 'no');
    await native.setProperty('vid', 'no');
    await native.observeProperty('eof-reached', (value) async {
      if (value == 'yes') _end(failed: false);
    });
    await native.observeProperty('idle-active', (value) async {
      if (value == 'yes') _end(failed: true);
    });
  }

  void _end({required bool failed}) {
    final source = _active;
    if (source == null || _ended) return;
    _ended = true;
    _endings.add((source: source, failed: failed));
  }

  @override
  Stream<({int source, Duration time})> get clock => _clock.stream;

  @override
  Stream<({int source, bool failed})> get endings => _endings.stream;

  @override
  Future<Duration?> load(
    String path,
    int source, {
    required bool Function() cancelled,
  }) async {
    await stop();
    if (cancelled()) return null;
    try {
      var duration = await _loadPaused(path, cancelled);
      if (duration == null && !cancelled()) {
        duration = await _loadFallback(path, cancelled);
      }
      if (duration == null || cancelled()) return null;
      _active = source;
      _ended = false;
      return duration;
    } finally {
      if (_active == null) await stop();
    }
  }

  Future<Duration?> _loadFallback(
    String path,
    bool Function() cancelled,
  ) async {
    final fallback = _fallback;
    if (fallback == null || !await _needsFallback(path) || cancelled()) {
      return null;
    }
    await player.stop();
    if (cancelled()) return null;

    final String prepared;
    try {
      if (fallback is PortableAudioFallback &&
          p.extension(path).toLowerCase() == '.eac3') {
        final options = await fallback.eac3Options(path);
        if (cancelled()) return null;
        return await _loadPaused(path, cancelled, options: options);
      }
      prepared = await fallback.prepare(path);
    } on Exception catch (error) {
      debugPrint('音频兼容解码失败 · $error');
      return null;
    }
    if (prepared == path) return null;
    _temporaryPath = prepared;
    if (cancelled()) return null;
    return _loadPaused(prepared, cancelled);
  }

  Future<bool> _needsFallback(String path) async {
    final extension = p.extension(path).toLowerCase();
    if (extension == '.eac3') return true;
    if (extension != '.caf') return false;

    // The first CAF chunk is the Audio Description. Only route linear PCM
    // through the compatibility decoder.
    try {
      final file = await File(path).open();
      try {
        final header = await file.read(32);
        return header.length == 32 &&
            String.fromCharCodes(header, 0, 4) == 'caff' &&
            String.fromCharCodes(header, 8, 12) == 'desc' &&
            String.fromCharCodes(header, 28, 32) == 'lpcm';
      } finally {
        await file.close();
      }
    } on FileSystemException {
      return false;
    }
  }

  Future<Duration?> _loadPaused(
    String path,
    bool Function() cancelled, {
    String? options,
  }) async {
    await player.pause();
    if (cancelled()) return null;
    await native.command(['loadfile', path, 'replace', ?options]);

    final timer = Stopwatch()..start();
    while (!cancelled() && timer.elapsed < const Duration(seconds: 3)) {
      final sampleRate = int.tryParse(
        await native.getProperty('audio-params/samplerate'),
      );
      if (sampleRate != null && sampleRate > 0) {
        final seconds = double.tryParse(await native.getProperty('duration'));
        return seconds != null && seconds.isFinite && seconds > 0
            ? Duration(microseconds: (seconds * 1000000).round())
            : Duration.zero;
      }
      if (timer.elapsed >= const Duration(milliseconds: 250) &&
          await native.getProperty('idle-active') == 'yes') {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return null;
  }

  @override
  Future<void> resume() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() async {
    _active = null;
    await player.stop();
    if (_temporaryPath case final String path) {
      await _fallback!.release(path);
      _temporaryPath = null;
    }
  }

  @override
  Future<void> seek(Duration time) async {
    await player.seek(time);
    _ended = false;
  }

  @override
  Future<void> setVolume(double volume) => player.setVolume(volume);

  @override
  Future<void> dispose() async {
    _active = null;
    try {
      await _position.cancel().whenComplete(player.dispose);
    } finally {
      await Future.wait([
        if (_fallback case final DesktopAudioFallback fallback)
          fallback.dispose(),
        _clock.close(),
        _endings.close(),
      ]);
    }
  }
}
