import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts/cloud_cover_url.dart';
import 'cloud_art_preference.dart';
import 'cloud_collection_art.dart';
import 'cover_store.dart';
import 'design.dart';
import 'mobile/neon_tokens.dart' show NeonTokens;
import 'mobile/track_art_android.dart';
import 'motion.dart';
import 'local_cover_lookup.dart';
import 'playback.dart' show TransientTrack;

typedef CoverArtLoader = Future<Uint8List?> Function(LibraryTrack track);

Future<Uint8List?> _storeCoverLoader(LibraryTrack track) =>
    CoverStore.instance.load(track);

/// The reflected highlights and the printed centre belong to the same disc.
class SpinningVinyl extends StatefulWidget {
  const SpinningVinyl({
    required this.size,
    required this.position,
    required this.playing,
    this.label,
    this.rotationKey,
    super.key,
  });

  final double size;
  final ValueListenable<Duration> position;
  final bool playing;
  final Widget? label;
  final Key? rotationKey;

  @override
  State<SpinningVinyl> createState() => _SpinningVinylState();
}

class _SpinningVinylState extends State<SpinningVinyl> {
  late Duration _pausedPosition;

  @override
  void initState() {
    super.initState();
    _pausedPosition = widget.position.value;
  }

  @override
  void didUpdateWidget(SpinningVinyl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing ||
        oldWidget.position != widget.position) {
      _pausedPosition = widget.position.value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    final isDark = context.palette.isDark;
    return ValueListenableBuilder<Duration>(
      valueListenable: widget.position,
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (isDark)
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xff0b0d12),
                    ),
                  ),
                ),
              const Positioned.fill(
                child: Image(
                  image: AssetImage('assets/branding/vinyl-lp.png'),
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                ),
              ),
              if (widget.label case final label?) ClipOval(child: label),
              DecoratedBox(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xff08090b),
                ),
                child: SizedBox.square(dimension: widget.size * .022),
              ),
              // Subtle optical rim sheen keeps the black LP sculpted against
              // pure-black dark canvases without altering the label artwork.
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(
                          alpha: isDark ? .20 : .08,
                        ),
                        width: isDark ? 1.0 : .6,
                      ),
                      gradient: isDark
                          ? SweepGradient(
                              transform: const GradientRotation(-math.pi * .25),
                              colors: [
                                Colors.white.withValues(alpha: .0),
                                Colors.white.withValues(alpha: .10),
                                Colors.white.withValues(alpha: .0),
                                Colors.white.withValues(alpha: .06),
                                Colors.white.withValues(alpha: .0),
                              ],
                              stops: const [0.0, 0.22, 0.45, 0.72, 1.0],
                            )
                          : null,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      builder: (context, time, art) => TweenAnimationBuilder<double>(
        tween: Tween(
          end: reduced
              ? 0
              : (widget.playing ? time : _pausedPosition).inMilliseconds *
                    math.pi /
                    12000,
        ),
        duration: widget.playing
            ? Motion.duration(context, Motion.fast)
            : Duration.zero,
        child: art,
        builder: (context, angle, art) =>
            Transform.rotate(key: widget.rotationKey, angle: angle, child: art),
      ),
    );
  }
}

/// Track artwork widget that prefers real embedded cover bytes (loaded
/// asynchronously and cached in a bounded LRU map) and gracefully falls back
/// to the procedural [RecordArt] sleeve when no cover is present or decoding
/// fails.
class TrackArt extends StatefulWidget {
  const TrackArt({
    required this.track,
    super.key,
    this.size = 44,
    this.elevated = false,
    this.circular = false,
    this.showBadge = false,
    this.prioritizeCover = false,
    this.borderRadius,
    this.loader,
  });

  final LibraryTrack track;
  final double size;
  final bool elevated;
  final bool circular;
  final bool showBadge;
  final bool prioritizeCover;
  final BorderRadius? borderRadius;
  final CoverArtLoader? loader;

  /// Default cover loader used across the app (`CoverStore.instance.load`).
  /// Overridable in tests.
  static CoverArtLoader defaultLoader = _storeCoverLoader;

  static const int _maxCacheEntries = 180;
  static final _cache = <(String, bool), _CoverEntry>{};
  static final _inFlight = <(String, bool), Future<Uint8List?>>{};

  static int _cacheGeneration = 0;

  /// Clears all cached cover entries and pending lookups.
  static void clearCache() {
    _cacheGeneration++;
    _cache.clear();
    _inFlight.clear();
  }

  /// Removes a single track path from the cover cache.
  static void evict(String path) {
    _cache.remove((path, false));
    _cache.remove((path, true));
  }

  /// Synchronously returns cached cover bytes if [path] was already resolved.
  static Uint8List? peekCached(String path, {bool highResolution = false}) {
    final key = (path, highResolution);
    final entry = _cache.remove(key);
    if (entry == null) return null;
    _cache[key] = entry;
    return entry.bytes;
  }

  /// Whether [path] already has a cached result (hit or known miss).
  static bool hasCached(String path, {bool highResolution = false}) =>
      _cache.containsKey((path, highResolution));

  static Future<Uint8List?> loadShared(LibraryTrack track) =>
      _loadShared(track);

  static Future<Uint8List?> _loadShared(
    LibraryTrack track, {
    bool highResolution = false,
  }) {
    final key = (track.path, highResolution);
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return Future<Uint8List?>.value(cached.bytes);
    }
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final generation = _cacheGeneration;
    final future = () async {
      try {
        final raw = highResolution
            ? await CoverStore.instance.load(track, highResolution: true) ??
                  await _loadShared(track)
            : await defaultLoader(track);
        final bytes = (raw == null || raw.isEmpty) ? null : raw;
        if (generation == _cacheGeneration) _putCache(key, _CoverEntry(bytes));
        return bytes;
      } catch (_) {
        if (generation == _cacheGeneration) {
          _putCache(key, const _CoverEntry(null));
        }
        return null;
      } finally {
        if (generation == _cacheGeneration) _inFlight.remove(key);
      }
    }();
    _inFlight[key] = future;
    return future;
  }

  static void _putCache((String, bool) key, _CoverEntry entry) {
    _cache.remove(key);
    _cache[key] = entry;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  @override
  State<TrackArt> createState() => _TrackArtState();
}

class _CoverEntry {
  const _CoverEntry(this.bytes);
  final Uint8List? bytes;
}

class _TrackArtState extends State<TrackArt> {
  Uint8List? _bytes;
  bool _resolved = false;
  bool _decodeFailed = false;
  int _requestId = 0;

  bool? _highResolution;

  bool _needsLargeEmbeddedCover() =>
      widget.track is! TransientTrack &&
      widget.loader == null &&
      TrackArt.defaultLoader == _storeCoverLoader &&
      widget.size * MediaQuery.devicePixelRatioOf(context) > 512;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _needsLargeEmbeddedCover();
    if (_highResolution != next) {
      _highResolution = next;
      _primeOrLoad(keepPreview: true);
    }
  }

  @override
  void didUpdateWidget(TrackArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        oldWidget.track.path != widget.track.path ||
        oldWidget.loader != widget.loader;
    final next = _needsLargeEmbeddedCover();
    if (changed || _highResolution != next) {
      _highResolution = next;
      _decodeFailed = false;
      _primeOrLoad(keepPreview: !changed);
    }
  }

  void _primeOrLoad({bool keepPreview = false}) {
    final ticket = ++_requestId;
    // A session handle is never a filename. The cloud image widget owns
    // thumbnail requests and their cancellation independently of CoverStore.
    if (widget.track is TransientTrack) {
      _bytes = null;
      _resolved = false;
      return;
    }
    final custom = widget.loader;
    final path = widget.track.path;
    final highResolution = _highResolution == true;
    if (custom == null &&
        TrackArt.hasCached(path, highResolution: highResolution)) {
      _bytes = TrackArt.peekCached(path, highResolution: highResolution);
      _resolved = true;
      return;
    }
    if (!keepPreview) _bytes = null;
    _resolved = false;
    final Future<Uint8List?> future = custom != null
        ? _loadCustom(custom, widget.track)
        : TrackArt._loadShared(widget.track, highResolution: highResolution);
    unawaited(
      future.then((data) {
        if (!mounted || ticket != _requestId) return;
        final next = (data == null || data.isEmpty) ? null : data;
        if (_bytes != next || !_resolved) {
          setState(() {
            _bytes = next;
            _resolved = true;
          });
        }
      }),
    );
  }

  Future<Uint8List?> _loadCustom(
    CoverArtLoader loader,
    LibraryTrack track,
  ) async {
    try {
      return await loader(track);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final track = widget.track;
    final size = widget.size;
    final seed = (track.album.isEmpty ? track.title : track.album).hashCode;
    final trackPalette = TrackPalette.of(seed, brightness: p.brightness);
    final radius = widget.circular
        ? BorderRadius.circular(size * 0.5)
        : (widget.borderRadius ?? albumCoverRadius(size));

    // Follow the actual phone shell. A desktop window using Android input
    // conventions (or a platform override in a test) keeps desktop sleeves.
    final useAndroidFallback =
        Theme.of(context).extension<NeonTokens>() != null;

    Widget buildFallback() {
      if (widget.circular) {
        final artist = track.artist.trim();
        return Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: p.accentSoft,
            shape: BoxShape.circle,
          ),
          child: artist.isEmpty
              ? Icon(
                  Icons.person_outline_rounded,
                  size: size * .46,
                  color: p.accentInk,
                )
              : Text(
                  artist.characters.first.toUpperCase(),
                  style: TextStyle(
                    color: p.accentInk,
                    fontWeight: FontWeight.w600,
                    fontSize: size * .39,
                  ),
                ),
        );
      }
      if (useAndroidFallback) {
        return AndroidTrackPlaceholderArt(
          track: track,
          size: size,
          borderRadius: radius,
          elevated: widget.elevated,
        );
      }
      return RecordArt(
        size: size,
        seed: seed,
        elevated: widget.elevated && !widget.circular,
      );
    }

    if (track is TransientTrack) {
      final platform = track.coverPlatform;
      if (platform == null ||
          track.coverUrl == null ||
          !CloudArtPreference.enabledOf(context)) {
        return buildFallback();
      }
      final cover = CloudPlaylistArt(
        seed: seed,
        platform: platform,
        placeholder: useAndroidFallback ? buildFallback() : null,
        coverUrl: track.coverUrl,
        loadOriginal: true,
        size: size,
        elevated: widget.elevated,
        showBadge: widget.showBadge && !widget.circular,
      );
      return widget.circular ? ClipOval(child: cover) : cover;
    }
    final embedded = _decodeFailed ? null : _bytes;
    final online =
        CloudArtPreference.enabledOf(context) && _resolved && embedded == null
        ? LocalCoverScope.of(context)?.find(
            track,
            playing: widget.prioritizeCover,
            highResolution:
                size * MediaQuery.devicePixelRatioOf(context) >
                cloudCoverThumbnailSize,
          )
        : null;
    return FutureBuilder<Uint8List?>(
      future: online,
      builder: (context, snapshot) {
        // FutureBuilder retains the last result during a source change.
        final bytes =
            embedded ??
            (online != null && snapshot.connectionState == ConnectionState.done
                ? snapshot.data
                : null);
        if (bytes == null) return buildFallback();
        return _coverImage(
          context,
          bytes,
          radius,
          trackPalette,
          buildFallback,
          embedded: embedded != null,
        );
      },
    );
  }

  Widget _coverImage(
    BuildContext context,
    Uint8List bytes,
    BorderRadius radius,
    TrackPalette trackPalette,
    Widget Function() buildFallback, {
    required bool embedded,
  }) {
    final p = context.palette;
    final track = widget.track;
    final size = widget.size;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodePx = (size * dpr).round().clamp(
      48,
      embedded ? 1024 : cloudCoverHighResolutionSize,
    );

    final coverImage = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: widget.circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: widget.circular ? null : radius,
        boxShadow: widget.elevated
            ? [
                BoxShadow(
                  color: p.isDark
                      ? Colors.black.withValues(alpha: .42)
                      : trackPalette.primary.withValues(alpha: .22),
                  blurRadius: size * .30,
                  offset: Offset(0, size * .09),
                ),
                BoxShadow(
                  color: p.shadow,
                  blurRadius: size * .16,
                  offset: Offset(0, size * .04),
                ),
              ]
            : [
                BoxShadow(
                  color: p.shadow,
                  blurRadius: size * .14,
                  offset: Offset(0, size * .04),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              bytes,
              key: ValueKey('cover_${track.path}'),
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: decodePx,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) {
                if (embedded && !_decodeFailed) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && !_decodeFailed) {
                      setState(() => _decodeFailed = true);
                    }
                  });
                }
                return buildFallback();
              },
            ),
            // Crisp hairline glass border for cover polish on Day & Night surfaces
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: widget.circular ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius: widget.circular ? null : radius,
                  border: Border.all(
                    color: p.isDark
                        ? Colors.white.withValues(alpha: .14)
                        : Colors.black.withValues(alpha: .07),
                    width: 0.75,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (Motion.reduced(context)) return coverImage;

    return AnimatedSwitcher(
      duration: Motion.duration(context, Motion.fast),
      switchInCurve: Motion.easeOut,
      switchOutCurve: Curves.easeIn,
      child: KeyedSubtree(
        key: ValueKey('art_img_${track.path}'),
        child: coverImage,
      ),
    );
  }
}

/// Editorial artwork tile for playlists: renders an empty playlist emblem when
/// empty, single [TrackArt] for 1–3 tracks, and a 2×2 mosaic collage for 4+.
class PlaylistCollageArt extends StatelessWidget {
  const PlaylistCollageArt({
    required this.tracks,
    required this.seed,
    super.key,
    this.size = 56,
    this.elevated = false,
    this.loader,
  });

  final List<LibraryTrack> tracks;
  final int seed;
  final double size;
  final bool elevated;
  final CoverArtLoader? loader;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = albumCoverRadius(size);

    if (tracks.isEmpty) {
      final tp = TrackPalette.of(seed, brightness: p.brightness);
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: p.isDark
                ? [tp.soft, Color.lerp(p.panelMuted, tp.secondary, .45)!]
                : [Color.lerp(Colors.white, tp.soft, .7)!, tp.soft],
          ),
          border: Border.all(
            color: tp.primary.withValues(alpha: p.isDark ? .26 : .22),
          ),
          boxShadow: [
            BoxShadow(
              color: p.shadow,
              blurRadius: elevated ? 16 : 8,
              offset: Offset(0, elevated ? 5 : 2),
            ),
          ],
        ),
        child: Icon(
          Icons.queue_music_rounded,
          size: size * 0.44,
          color: tp.primary.withValues(alpha: .85),
        ),
      );
    }

    if (tracks.length < 4) {
      return TrackArt(
        track: tracks.first,
        size: size,
        elevated: elevated,
        borderRadius: radius,
        loader: loader,
      );
    }

    // Prefer distinct albums for the 2x2 collage where possible.
    final picks = <LibraryTrack>[];
    final seenAlbums = <String>{};
    for (final t in tracks) {
      if (picks.length == 4) break;
      final key = t.album.isNotEmpty ? t.album : t.path;
      if (seenAlbums.add(key)) picks.add(t);
    }
    for (final t in tracks) {
      if (picks.length == 4) break;
      if (!picks.contains(t)) picks.add(t);
    }

    final cell = (size - 1.5) / 2;
    final seamColor = p.isDark
        ? Colors.black.withValues(alpha: .45)
        : Colors.white.withValues(alpha: .85);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: p.shadow,
            blurRadius: elevated ? 18 : 10,
            offset: Offset(0, elevated ? 6 : 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: seamColor,
          child: Column(
            children: [
              Row(
                children: [
                  TrackArt(
                    track: picks[0],
                    size: cell,
                    borderRadius: BorderRadius.zero,
                    loader: loader,
                  ),
                  const SizedBox(width: 1.5),
                  TrackArt(
                    track: picks[1],
                    size: cell,
                    borderRadius: BorderRadius.zero,
                    loader: loader,
                  ),
                ],
              ),
              const SizedBox(height: 1.5),
              Row(
                children: [
                  TrackArt(
                    track: picks[2],
                    size: cell,
                    borderRadius: BorderRadius.zero,
                    loader: loader,
                  ),
                  const SizedBox(width: 1.5),
                  TrackArt(
                    track: picks[3],
                    size: cell,
                    borderRadius: BorderRadius.zero,
                    loader: loader,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
