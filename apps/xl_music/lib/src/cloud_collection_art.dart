import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

import 'account_ui.dart';
import 'accounts.dart' hide AccountPage;
import 'accounts/cloud_cover_url.dart';
import 'cloud_cover.dart';
import 'design.dart';
import 'mobile/neon_tokens.dart' show NeonTokens;
import 'mobile/track_art_android.dart';
import 'motion.dart';

/// Loader signature matching `loadCloudCover` in `cloud_cover.dart`.
/// Overridable in widget tests via [CloudPlaylistArt.defaultLoader] or per
/// widget via [CloudPlaylistArt.loader].
typedef CloudCoverLoader = Future<Uint8List?> Function(
  AccountPlatform platform,
  Uri url,
  AccountOperation operation,
);

const _coverDisclosure = '直连 QQ 音乐、网易云音乐、Spotify 或 Apple Music 的图片服务器，不发送账号凭据';
const cloudOriginalCoverTooltip = '显示原始封面。$_coverDisclosure';
const cloudOriginalCoverActiveTooltip = '关闭原始封面。$_coverDisclosure';
const cloudOriginalCoverActiveNote = '直连平台图片服务器获取封面，不发送账号凭据';

/// Icon toggle placed beside the refresh control whenever the current cloud
/// list or playlist detail exposes at least one `coverUrl`.
class CloudCoverToggleButton extends StatefulWidget {
  const CloudCoverToggleButton({
    required this.enabled,
    required this.compact,
    required this.onToggle,
    super.key,
  });

  final bool enabled;
  final bool compact;
  final VoidCallback onToggle;

  @override
  State<CloudCoverToggleButton> createState() => _CloudCoverToggleButtonState();
}

class _CloudCoverToggleButtonState extends State<CloudCoverToggleButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final active = widget.enabled;
    final tip = active
        ? cloudOriginalCoverActiveTooltip
        : cloudOriginalCoverTooltip;

    return Tooltip(
      message: tip,
      excludeFromSemantics: true,
      child: Semantics(
        excludeSemantics: true,
        button: true,
        toggled: active,
        label: tr(context, '原始封面', 'Original artwork'),
        hint: tip,
        onTap: widget.onToggle,
        child: TactilePress(
          onTap: widget.onToggle,
          pressedScale: 0.95,
          onHoverChanged: (v) => setState(() => _hovered = v),
          child: AnimatedContainer(
            duration: Motion.duration(context, Motion.fast),
            height: widget.compact ? 28 : 30,
            padding: EdgeInsets.symmetric(horizontal: widget.compact ? 7.5 : 9),
            decoration: BoxDecoration(
              color: active
                  ? p.accentSoft
                  : _hovered
                  ? p.panelHover
                  : p.panelMuted,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: active
                    ? p.accent.withValues(alpha: .40)
                    : _hovered
                    ? p.lineStrong
                    : p.line,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  active
                      ? Icons.photo_library_rounded
                      : Icons.photo_library_outlined,
                  size: 14.5,
                  color: active ? p.accentInk : p.muted,
                ),
                if (!widget.compact) ...[
                  const SizedBox(width: 5),
                  Text(
                    active
                        ? tr(context, '关闭原始封面', 'Close original artwork')
                        : tr(context, '显示原始封面', 'Show original artwork'),
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: active ? p.accentInk : p.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// On-demand artwork for cloud tracks, playlists and recommendations.
///
/// Mounted tiles share anonymous thumbnail requests via [loadCloudCover].
/// The generated sleeve remains visible until a frame is ready, and whenever loading
/// is disabled, the cover is missing, or the request or decode fails.
class CloudPlaylistArt extends StatefulWidget {
  const CloudPlaylistArt({
    required this.seed,
    required this.platform,
    super.key,
    this.coverUrl,
    this.loadOriginal = true,
    this.size = 56,
    this.elevated = false,
    this.showBadge = false,
    this.placeholder,
    this.isRecommendation = false,
    this.isWeb = false,
    this.loader,
  });

  final int seed;
  final MusicPlatform platform;
  final Uri? coverUrl;
  final bool loadOriginal;
  final double size;
  final bool elevated;
  final bool showBadge;
  final Widget? placeholder;
  final bool isRecommendation;
  final bool isWeb;
  final CloudCoverLoader? loader;

  /// Default cover loader (`loadCloudCover`). Overridable in tests.
  static CloudCoverLoader defaultLoader = loadCloudCover;

  static const int _maxCacheEntries = 48;
  static const int _maxCacheBytes = 12 * 1024 * 1024;
  static const int _maxSingleEntryBytes = 4 * 1024 * 1024;
  static const int _maxConcurrentLoads = 4;

  static final LinkedHashMap<_CoverCacheKey, Uint8List> _cache =
      LinkedHashMap<_CoverCacheKey, Uint8List>();
  static final _pending = <_CoverCacheKey, _CoverLoad>{};
  static final _refreshTokens = <MusicPlatform, Object>{};

  /// The next list rebuild should retry missing thumbnails, even when the
  /// refreshed rows keep the same URLs. Don't invalidate successful loads.
  static void retryMissing(MusicPlatform platform) {
    _refreshTokens[platform] = Object();
  }

  static int _cacheVersion = 0;
  static int _cachedBytes = 0;
  static int _inFlightLoads = 0;
  static final Queue<_QueuedCoverSlot> _waitQueue = Queue<_QueuedCoverSlot>();

  static Future<bool> _acquireSlot(AccountOperation operation) {
    try {
      operation.check();
    } catch (_) {
      return Future<bool>.value(false);
    }
    if (_inFlightLoads < _maxConcurrentLoads) {
      _inFlightLoads++;
      return Future<bool>.value(true);
    }
    final slot = _QueuedCoverSlot();
    _waitQueue.addLast(slot);
    final removeCancel = operation.onCancel(() {
      if (slot.done.isCompleted) return;
      _waitQueue.remove(slot);
      slot.done.complete(false);
    });
    return slot.done.future.whenComplete(removeCancel);
  }

  static void _releaseSlot() {
    while (_waitQueue.isNotEmpty) {
      final next = _waitQueue.removeFirst();
      if (!next.done.isCompleted) {
        next.done.complete(true);
        return;
      }
    }
    if (_inFlightLoads > 0) {
      _inFlightLoads--;
    }
  }

  /// Reused tiles reload on update after an account or source change.
  static void clearCache() {
    _cacheVersion++;
    // Other mounted surfaces (e.g. the player) may still need these bytes.
    // Old requests can finish but cannot populate the new cache.
    _pending.clear();
    _cache.clear();
    _cachedBytes = 0;
  }

  static Uint8List? cachedArtwork(MusicPlatform platform, Uri url) =>
      _peekCache((platform: platform, url: url, highResolution: false)) ??
      _peekCache((platform: platform, url: url, highResolution: true));

  static Uint8List? _peekCache(_CoverCacheKey key) {
    final hit = _cache.remove(key);
    if (hit == null) return null;
    _cache[key] = hit;
    return hit;
  }

  static Future<Uint8List?> coverBytes(MusicPlatform platform, Uri url) async {
    final key = (platform: platform, url: url, highResolution: false);
    final bytes = _peekCache(key);
    if (bytes != null) return bytes;
    final load = _pending.putIfAbsent(
      key,
      () => _CoverLoad(key, defaultLoader),
    );
    load.listeners++;
    try {
      return await load.result;
    } finally {
      load.detach();
    }
  }

  static void _putCache(_CoverCacheKey key, Uint8List bytes) {
    if (bytes.isEmpty || bytes.lengthInBytes > _maxSingleEntryBytes) return;
    final previous = _cache.remove(key);
    if (previous != null) {
      _cachedBytes -= previous.lengthInBytes;
    }
    _cache[key] = bytes;
    _cachedBytes += bytes.lengthInBytes;
    while (_cache.length > _maxCacheEntries || _cachedBytes > _maxCacheBytes) {
      final oldestKey = _cache.keys.first;
      final removed = _cache.remove(oldestKey);
      if (removed != null) {
        _cachedBytes -= removed.lengthInBytes;
      }
    }
  }

  static void _evictCache(_CoverCacheKey key, Uint8List bytes) {
    if (!identical(_cache[key], bytes)) return;
    final removed = _cache.remove(key);
    if (removed != null) {
      _cachedBytes -= removed.lengthInBytes;
    }
  }

  @override
  State<CloudPlaylistArt> createState() => _CloudPlaylistArtState();
}

typedef _CoverCacheKey = ({
  MusicPlatform platform,
  Uri url,
  bool highResolution,
});

final class _QueuedCoverSlot {
  final done = Completer<bool>();
}

/// Songs from the same album often share a thumbnail. Hold one queue slot
/// for the group and cancel it only when the last tile goes away.
final class _CoverLoad {
  _CoverLoad(this.key, this.loader);

  final _CoverCacheKey key;
  final CloudCoverLoader loader;
  final operation = AccountOperation();
  late final Future<Uint8List?> result = _fetch();
  int listeners = 0;

  void detach() {
    if (--listeners != 0) return;
    if (identical(CloudPlaylistArt._pending[key], this)) {
      CloudPlaylistArt._pending.remove(key);
    }
    operation.cancel();
  }

  Future<Uint8List?> _fetch() async {
    if (!await CloudPlaylistArt._acquireSlot(operation)) return null;
    Uint8List? bytes;
    try {
      operation.check();
      bytes = await switch (key.platform) {
        PluginPlatform plugin => loadPluginArtwork(
          plugin,
          key.url,
          operation,
          highResolution: key.highResolution,
        ),
        AccountPlatform platform when loader == loadCloudCover =>
          loadCloudCover(
            platform,
            key.url,
            operation,
            highResolution: key.highResolution,
          ),
        AccountPlatform platform => loader(platform, key.url, operation),
      };
      operation.check();
    } catch (_) {
      bytes = null;
    } finally {
      CloudPlaylistArt._releaseSlot();
    }
    if (identical(CloudPlaylistArt._pending[key], this)) {
      CloudPlaylistArt._pending.remove(key);
      if (bytes != null) CloudPlaylistArt._putCache(key, bytes);
    }
    return bytes;
  }
}

class _CloudPlaylistArtState extends State<CloudPlaylistArt> {
  Uint8List? _bytes;
  int _cacheVersion = 0;
  Object? _refreshToken;
  _CoverLoad? _activeLoad;
  ImageProvider? _decodedProvider;
  _CoverCacheKey? _displayedKey;
  bool? _highResolution;

  bool _needsHighResolution() {
    final url = widget.coverUrl;
    final loader = widget.loader ?? CloudPlaylistArt.defaultLoader;
    return loader == loadCloudCover &&
        widget.size * MediaQuery.devicePixelRatioOf(context) >
            cloudCoverThumbnailSize &&
        url != null &&
        (widget.platform is PluginPlatform ||
            cloudCoverRequestUrl(
                  widget.platform as AccountPlatform,
                  url,
                  highResolution: true,
                ) !=
                null);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _needsHighResolution();
    if (_highResolution != next) {
      _highResolution = next;
      _syncCoverLoad();
    }
  }

  @override
  void didUpdateWidget(CloudPlaylistArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _needsHighResolution();
    final sourceChanged =
        _highResolution != next ||
        oldWidget.loadOriginal != widget.loadOriginal ||
        oldWidget.coverUrl != widget.coverUrl ||
        oldWidget.platform != widget.platform ||
        oldWidget.loader != widget.loader ||
        (widget.loader == null &&
            _cacheVersion != CloudPlaylistArt._cacheVersion);
    final refresh = CloudPlaylistArt._refreshTokens[widget.platform];
    final retry =
        _refreshToken != refresh &&
        _activeLoad == null &&
        _bytes == null &&
        widget.loadOriginal &&
        widget.coverUrl != null;
    _refreshToken = refresh;
    if (sourceChanged || retry) {
      _highResolution = next;
      _evictDecodedProvider();
      _syncCoverLoad();
    }
  }

  @override
  void dispose() {
    _activeLoad?.detach();
    _activeLoad = null;
    _evictDecodedProvider();
    _bytes = null;
    super.dispose();
  }

  void _evictDecodedProvider() {
    final provider = _decodedProvider;
    _decodedProvider = null;
    if (provider != null) {
      unawaited(provider.evict());
    }
  }

  void _syncCoverLoad() {
    _activeLoad?.detach();
    _activeLoad = null;
    _bytes = null;
    _displayedKey = null;
    _cacheVersion = CloudPlaylistArt._cacheVersion;
    _refreshToken = CloudPlaylistArt._refreshTokens[widget.platform];

    final url = widget.coverUrl;
    if (!widget.loadOriginal || url == null) return;

    final thumbnail = (
      platform: widget.platform,
      url: url,
      highResolution: false,
    );
    if (_highResolution == true) {
      // Render an already cached thumbnail while the larger request runs.
      _bytes = CloudPlaylistArt._peekCache(thumbnail);
      if (_bytes != null) _displayedKey = thumbnail;
    }
    _loadCover((
      platform: widget.platform,
      url: url,
      highResolution: _highResolution == true,
    ));
  }

  void _loadCover(_CoverCacheKey key) {
    final custom = widget.loader;
    if (custom == null ? CloudPlaylistArt._peekCache(key) : null
        case final bytes?) {
      _bytes = bytes;
      _displayedKey = key;
      return;
    }
    final load = custom != null
        ? _CoverLoad(key, custom)
        : CloudPlaylistArt._pending.putIfAbsent(
            key,
            () => _CoverLoad(key, CloudPlaylistArt.defaultLoader),
          );
    _activeLoad = load;
    load.listeners++;
    unawaited(_receive(load));
  }

  Future<void> _receive(_CoverLoad load) async {
    final result = await load.result;
    if (!mounted || !identical(_activeLoad, load)) return;
    _activeLoad = null;
    if (result == null || result.isEmpty) {
      if (load.key.highResolution && _bytes == null) {
        setState(
          () => _loadCover((
            platform: load.key.platform,
            url: load.key.url,
            highResolution: false,
          )),
        );
      }
      return;
    }
    setState(() {
      _bytes = result;
      _displayedKey = load.key;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final size = widget.size;
    late final meta = AccountPlatformMeta.of(widget.platform);
    late final tint = meta.tint(p);
    final badgeSize = (size * 0.34).clamp(16.0, 26.0);
    final radius = albumCoverRadius(size);
    final mobile = Theme.of(context).extension<NeonTokens>() != null;
    late final trackPalette = TrackPalette.of(
      widget.seed,
      brightness: p.brightness,
    );

    Widget buildSleeve() {
      if (widget.placeholder case final image?) return image;
      if (mobile) {
        return AndroidTrackPlaceholderArt.fromSeed(
          seed: widget.seed,
          size: size,
          borderRadius: radius,
          elevated: widget.elevated,
        );
      }
      return RecordArt(
        size: size,
        seed: widget.seed,
        elevated: widget.elevated,
      );
    }

    Widget wrapCoverCard(Widget imageChild) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: radius,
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
            imageChild,
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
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

    final bytes = _bytes;
    Widget artwork;
    if (bytes == null) {
      artwork = buildSleeve();
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final key = _displayedKey!;
      final decodePx = (size * dpr).round().clamp(
        48,
        key.highResolution ? cloudCoverHighResolutionSize : 384,
      );
      final activePlatform = widget.platform;
      final activeUrl = widget.coverUrl!;
      final imageWidget = Image.memory(
        bytes,
        key: ValueKey('cloud_cover_${activePlatform.name}_$activeUrl'),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodePx,
        excludeFromSemantics: true,
        gaplessPlayback: _highResolution == true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          final ready = wasSynchronouslyLoaded || frame != null;
          if (!ready) {
            return _highResolution == true
                ? Stack(fit: StackFit.expand, children: [buildSleeve(), child])
                : buildSleeve();
          }
          final coverCard = wrapCoverCard(child);
          if (wasSynchronouslyLoaded || Motion.reduced(context)) {
            return coverCard;
          }
          return TweenAnimationBuilder<double>(
            key: ObjectKey(bytes),
            tween: Tween<double>(begin: 0, end: 1),
            duration: Motion.duration(context, Motion.fast),
            curve: Motion.easeOut,
            builder: (context, opacity, content) {
              if (opacity >= 1) return content!;
              return SizedBox.square(
                dimension: size,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    buildSleeve(),
                    Opacity(opacity: opacity, child: content),
                  ],
                ),
              );
            },
            child: coverCard,
          );
        },
        errorBuilder: (_, _, _) {
          if (widget.loader == null) {
            CloudPlaylistArt._evictCache(key, bytes);
          }
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !identical(_bytes, bytes)) return;
            _evictDecodedProvider();
            setState(() {
              _bytes = null;
              _displayedKey = null;
              if (key.highResolution) {
                _loadCover((
                  platform: key.platform,
                  url: key.url,
                  highResolution: false,
                ));
              }
            });
          });
          return buildSleeve();
        },
      );
      if (_decodedProvider != imageWidget.image) {
        _evictDecodedProvider();
        _decodedProvider = imageWidget.image;
      }
      artwork = imageWidget;
    }

    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          artwork,
          if (widget.showBadge && size >= 44)
            Positioned(
              right: 3,
              bottom: 3,
              child: Container(
                width: badgeSize,
                height: badgeSize,
                decoration: BoxDecoration(
                  color: p.panel.withValues(alpha: p.isDark ? .92 : .95),
                  borderRadius: BorderRadius.circular(badgeSize * 0.36),
                  border: Border.all(
                    color: (widget.isWeb ? p.accentSecondary : tint).withValues(
                      alpha: p.isDark ? .45 : .32,
                    ),
                    width: 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: p.shadow,
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: widget.platform is PluginPlatform
                    ? Center(
                        child: AccountPlatformIcon(
                          platform: widget.platform,
                          size: badgeSize * .78,
                        ),
                      )
                    : Icon(
                        widget.isWeb
                            ? Icons.language_rounded
                            : widget.isRecommendation
                            ? Icons.auto_awesome_rounded
                            : meta.icon,
                        size: badgeSize * 0.58,
                        color: widget.isWeb ? p.accentSecondary : tint,
                      ),
              ),
            ),
        ],
      ),
    );
  }
}
