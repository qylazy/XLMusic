import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../account_ui.dart';
import '../app_language.dart';
import '../design.dart';
import '../playback.dart';
import '../track_art.dart';
import '../transport.dart';
import 'neon.dart';

/// Localized label for [PlayMode] used across the mobile player and queue.
String mobilePlayModeLabel(BuildContext context, PlayMode mode) =>
    tr(context, playModeLabel(mode), switch (mode) {
      PlayMode.sequential => 'In order',
      PlayMode.repeatAll => 'Repeat all',
      PlayMode.repeatOne => 'Repeat one',
      PlayMode.shuffle => 'Shuffle',
    });

/// Cycles through playback modes in natural thumb-tap order.
PlayMode nextPlayMode(PlayMode current) => switch (current) {
  PlayMode.sequential => PlayMode.shuffle,
  PlayMode.shuffle => PlayMode.repeatAll,
  PlayMode.repeatAll => PlayMode.repeatOne,
  PlayMode.repeatOne => PlayMode.sequential,
};

/// Human-friendly total duration summary localized via [tr].
String formatMobileTotalDuration(
  BuildContext context,
  Iterable<LibraryTrack> tracks, {
  Map<String, int> measured = const {},
}) {
  var totalMs = 0;
  for (final track in tracks) {
    final ms = measured[track.path] ?? track.durationMs;
    if (ms > 0) totalMs += ms;
  }
  if (totalMs <= 0) return '';
  final totalSec = totalMs ~/ 1000;
  final hours = totalSec ~/ 3600;
  final minutes = (totalSec % 3600) ~/ 60;
  final seconds = totalSec % 60;
  if (hours > 0) {
    return tr(context, '$hours 小时 $minutes 分钟', '$hours hr $minutes min');
  }
  if (minutes > 0) {
    return tr(context, '$minutes 分钟', '$minutes min');
  }
  return tr(context, '$seconds 秒', '$seconds sec');
}

/// Tactile favorite button synchronized with external state (local or cloud).
class MobileFavoriteButton extends StatelessWidget {
  const MobileFavoriteButton({
    required this.isFavorite,
    required this.busy,
    required this.onPressed,
    this.source,
    this.size = 44,
    this.iconSize = 23,
    this.framed = true,
    super.key,
  });

  final bool isFavorite;
  final bool busy;
  final VoidCallback? onPressed;
  final String? source;
  final double size;
  final double iconSize;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final platform = source?.trim() ?? '';
    final action = busy
        ? tr(context, '正在同步收藏', 'Syncing favorites')
        : onPressed == null
        ? tr(context, '暂不支持收藏', 'Favorites unavailable')
        : isFavorite
        ? tr(context, '取消收藏', 'Remove from favorites')
        : tr(context, '收藏', 'Add to favorites');
    final tooltip = platform.isEmpty ? action : '$action · $platform';
    final heartColor = onPressed == null
        ? t.subtle.withValues(alpha: .65)
        : isFavorite
        ? (t.isDark ? const Color(0xfff47892) : const Color(0xffde4a6b))
        : t.muted;
    final interactive = !busy && onPressed != null;

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: interactive,
        toggled: isFavorite,
        liveRegion: busy,
        label: tooltip,
        child: NeonPress(
          enabled: interactive,
          pressedScale: 0.90,
          haptic: NeonHapticKind.light,
          borderRadius: BorderRadius.circular(size / 2),
          onTap: interactive ? onPressed : null,
          child: AnimatedContainer(
            duration: NeonMotion.resolve(context, NeonMotion.control),
            curve: NeonMotion.easeOut,
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: framed && isFavorite
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    color: heartColor.withValues(alpha: t.isDark ? .16 : .11),
                  )
                : null,
            child: busy
                ? SizedBox.square(
                    dimension: iconSize * 0.78,
                    child: NeonMotion.reduced(context)
                        ? Icon(
                            Icons.sync_rounded,
                            size: iconSize * 0.82,
                            color: t.accentInk,
                          )
                        : CircularProgressIndicator(
                            strokeWidth: 2,
                            color: t.accent,
                          ),
                  )
                : FavoriteGlyph(
                    selected: isFavorite,
                    color: heartColor,
                    size: iconSize,
                  ),
          ),
        ),
      ),
    );
  }
}

/// Compact origin badge showing either the cloud platform or local audio format.
class MobileTrackSourcePill extends StatelessWidget {
  const MobileTrackSourcePill({required this.track, super.key});

  final LibraryTrack track;

  static String? _localFormatLabel(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot == path.length - 1) return null;
    final ext = path.substring(dot + 1).toUpperCase();
    if (ext.length > 5 || !RegExp(r'^[A-Z0-9]+$').hasMatch(ext)) return null;
    return switch (ext) {
      'FLAC' ||
      'ALAC' ||
      'WAV' ||
      'AIFF' ||
      'DSF' ||
      'DFF' ||
      'MP3' ||
      'AAC' ||
      'M4A' ||
      'OGG' ||
      'OPUS' ||
      'WMA' ||
      'APE' => ext,
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final platform = switch (track) {
      TransientTrack(:final musicRow?) => musicRow.source.platform,
      TransientTrack(:final coverPlatform) => coverPlatform,
      _ => null,
    };

    final String label;
    if (platform != null) {
      label = localizedPlatformName(context, platform);
    } else {
      final fmt = _localFormatLabel(track.path);
      final local = tr(context, '本机', 'Local');
      label = fmt == null
          ? tr(context, '本机音乐', 'Local music')
          : '$local · $fmt';
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        if (platform != null)
          AccountPlatformIcon(platform: platform, size: 12.5)
        else
          Icon(Icons.album_outlined, size: 12, color: t.subtle),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: NeonTypography.labelSmall(t).copyWith(
              color: t.subtle,
              fontSize: 11,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.15,
            ),
          ),
        ),
      ],
    );
  }
}

/// Exquisite Android cover stage with breathing playback scale, luminous dual
/// artwork shadow, directional track transitions, optional horizontal swipe to
/// skip tracks (used in landscape split view), and crisp hairline framing.
class MobileArtworkStage extends StatefulWidget {
  const MobileArtworkStage({
    required this.track,
    required this.palette,
    required this.playing,
    required this.size,
    this.slideDirection = 1,
    this.onTap,
    this.onPrevious,
    this.onNext,
    super.key,
  });

  final LibraryTrack track;
  final TrackPalette palette;
  final bool playing;
  final double size;
  final double slideDirection;
  final VoidCallback? onTap;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<MobileArtworkStage> createState() => _MobileArtworkStageState();
}

class _MobileArtworkStageState extends State<MobileArtworkStage> {
  static const double _skipThreshold = 64.0;
  double _dragX = 0;
  bool _crossed = false;

  bool get _canSwipe => widget.onPrevious != null || widget.onNext != null;

  void _onDragUpdate(DragUpdateDetails details) {
    final next = (_dragX + details.delta.dx * 0.78).clamp(-96.0, 96.0);
    final allowed = next < 0
        ? widget.onNext != null
        : widget.onPrevious != null;
    final damped = allowed ? next : next * 0.22;
    final crossed = allowed && damped.abs() >= _skipThreshold;
    if (crossed && !_crossed) NeonHaptics.trigger(NeonHapticKind.light);
    _crossed = crossed;
    setState(() => _dragX = damped);
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (widget.onNext != null &&
        (_dragX <= -_skipThreshold || velocity < -520)) {
      if (!_crossed) NeonHaptics.trigger(NeonHapticKind.light);
      widget.onNext!.call();
    } else if (widget.onPrevious != null &&
        (_dragX >= _skipThreshold || velocity > 520)) {
      if (!_crossed) NeonHaptics.trigger(NeonHapticKind.light);
      widget.onPrevious!.call();
    }
    setState(() {
      _dragX = 0;
      _crossed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final playing = widget.playing;
    final size = widget.size;
    final track = widget.track;
    final targetScale = reduced ? 0.96 : (playing ? 1.0 : 0.89);
    final radius = BorderRadius.circular((size * 0.085).clamp(14.0, 24.0));
    final glow = widget.palette.glow;

    final frame = AnimatedScale(
      scale: targetScale,
      duration: NeonMotion.resolve(context, NeonMotion.artwork),
      curve: playing ? NeonMotion.springSoft : NeonMotion.easeOut,
      child: AnimatedContainer(
        duration: _dragX == 0
            ? NeonMotion.resolve(context, NeonMotion.artwork)
            : Duration.zero,
        curve: NeonMotion.easeOut,
        transform: Matrix4.translationValues(reduced ? 0 : _dragX * 0.52, 0, 0),
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: glow.withValues(
                alpha: t.isDark ? (playing ? .34 : .16) : (playing ? .26 : .12),
              ),
              blurRadius: size * (playing ? .26 : .14),
              spreadRadius: -size * .05,
              offset: Offset(0, size * (playing ? .09 : .04)),
            ),
            BoxShadow(
              color: Colors.black.withValues(
                alpha: t.isDark ? (playing ? .62 : .44) : (playing ? .18 : .10),
              ),
              blurRadius: size * (playing ? .16 : .09),
              spreadRadius: -size * .03,
              offset: Offset(0, size * (playing ? .05 : .025)),
            ),
          ],
        ),
        child: RepaintBoundary(
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedSwitcher(
                  duration: NeonMotion.resolve(context, NeonMotion.page),
                  reverseDuration: NeonMotion.resolve(
                    context,
                    NeonMotion.quick,
                  ),
                  switchInCurve: NeonMotion.emphasized,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    if (reduced) return child;
                    final incoming = child.key == ValueKey(track.path);
                    final dx = incoming
                        ? 0.08 * widget.slideDirection
                        : -0.05 * widget.slideDirection;
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: Offset(dx, 0),
                          end: Offset.zero,
                        ).animate(animation),
                        child: ScaleTransition(
                          scale: Tween<double>(
                            begin: incoming ? 0.94 : 0.97,
                            end: 1.0,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: TrackArt(
                    key: ValueKey(track.path),
                    track: track,
                    size: size,
                    prioritizeCover: true,
                    borderRadius: radius,
                    showBadge: false,
                  ),
                ),
                // Crisp subtle specular rim for OLED dark & Gallery Paper light
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(
                        color: t.isDark
                            ? Colors.white.withValues(alpha: .14)
                            : Colors.black.withValues(alpha: .06),
                        width: 0.8,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (widget.onTap == null && !_canSwipe) return frame;
    return Semantics(
      button: widget.onTap != null,
      label: widget.onTap != null
          ? tr(context, '查看歌词 · ${track.title}', 'View lyrics · ${track.title}')
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onHorizontalDragUpdate: _canSwipe && !reduced ? _onDragUpdate : null,
        onHorizontalDragEnd: _canSwipe && !reduced ? _onDragEnd : null,
        onHorizontalDragCancel: _canSwipe
            ? () => setState(() {
                _dragX = 0;
                _crossed = false;
              })
            : null,
        child: frame,
      ),
    );
  }
}

/// Touch-isolated progress scrubber wrapping [NeonScrubber].
///
/// Signals [onScrubbingChanged] on pointer down/up so horizontal paging never
/// competes with scrubbing, and provides tap-to-toggle remaining/total time.
class MobilePlayerScrubber extends StatefulWidget {
  const MobilePlayerScrubber({
    required this.deck,
    this.activeColor,
    this.onScrubbingChanged,
    super.key,
  });

  final Deck deck;
  final Color? activeColor;
  final ValueChanged<bool>? onScrubbingChanged;

  @override
  State<MobilePlayerScrubber> createState() => _MobilePlayerScrubberState();
}

class _MobilePlayerScrubberState extends State<MobilePlayerScrubber> {
  bool _pointerDown = false;
  bool _showRemaining = false;
  Duration? _preview;

  void _setPointerDown(bool value) {
    if (_pointerDown == value) return;
    _pointerDown = value;
    widget.onScrubbingChanged?.call(value);
    if (!value && _preview != null && mounted) {
      setState(() => _preview = null);
    }
  }

  @override
  void dispose() {
    if (_pointerDown) {
      widget.onScrubbingChanged?.call(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final deck = widget.deck;
    final track = deck.current;
    final duration = deck.duration > Duration.zero
        ? deck.duration
        : Duration(milliseconds: math.max(0, track?.durationMs ?? 0));
    final enabled = track != null && duration > Duration.zero;
    final totalMs = duration.inMilliseconds;

    return Listener(
      onPointerDown: enabled ? (_) => _setPointerDown(true) : null,
      onPointerUp: (_) => _setPointerDown(false),
      onPointerCancel: (_) => _setPointerDown(false),
      child: RepaintBoundary(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            NeonScrubber(
              key: ValueKey('mobile-scrubber-${track?.path ?? 'none'}'),
              position: deck.position,
              duration: duration,
              enabled: enabled,
              showTimestamps: false,
              activeColor: widget.activeColor ?? t.accent,
              semanticLabel: tr(context, '播放进度', 'Playback position'),
              onScrubPreview: (value) {
                if (mounted) setState(() => _preview = value);
              },
              onSeek: (target) {
                setState(() => _preview = null);
                unawaited(guard(context, () => deck.seek(target)));
              },
            ),
            ValueListenableBuilder<Duration>(
              valueListenable: deck.position,
              builder: (context, pos, _) {
                final shown = _preview ?? pos;
                final clamped = shown.isNegative
                    ? Duration.zero
                    : (totalMs > 0 && shown > duration ? duration : shown);
                final remaining = totalMs > 0
                    ? Duration(
                        milliseconds: math.max(
                          0,
                          totalMs - clamped.inMilliseconds,
                        ),
                      )
                    : Duration.zero;
                final dragging = _preview != null;

                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      clockText(clamped),
                      style: NeonTypography.tabularCaption(t).copyWith(
                        color: dragging ? t.ink : t.muted,
                        fontSize: 11.5,
                      ),
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: totalMs > 0
                          ? () {
                              NeonHaptics.trigger(NeonHapticKind.selection);
                              setState(() => _showRemaining = !_showRemaining);
                            }
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          totalMs <= 0
                              ? '--:--'
                              : _showRemaining
                              ? '-${clockText(remaining)}'
                              : clockText(duration),
                          style: NeonTypography.tabularCaption(t).copyWith(
                            color: dragging ? t.ink : t.subtle,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Primary 5-control mobile transport bar: PlayMode · Prev · Play/Pause · Next · Queue.
class MobileTransportRow extends StatelessWidget {
  const MobileTransportRow({
    required this.deck,
    required this.onQueue,
    this.compact = false,
    super.key,
  });

  final Deck deck;
  final VoidCallback onQueue;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final ready = deck.current != null;
    final playSize = compact ? 56.0 : 66.0;
    final skipSize = compact ? 46.0 : 52.0;
    final sideSize = compact ? 42.0 : 46.0;
    final modeActive = deck.mode != PlayMode.sequential;
    final queueCount = deck.tracks.length;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // 1. Play mode (tap to cycle, long-press for full sheet)
        Tooltip(
          message: tr(
            context,
            '播放模式：${mobilePlayModeLabel(context, deck.mode)}',
            'Playback mode: ${mobilePlayModeLabel(context, deck.mode)}',
          ),
          child: NeonPress(
            key: const ValueKey('mobile-play-mode-button'),
            pressedScale: 0.90,
            haptic: NeonHapticKind.selection,
            borderRadius: BorderRadius.circular(sideSize / 2),
            semanticsLabel: mobilePlayModeLabel(context, deck.mode),
            onTap: () {
              final next = nextPlayMode(deck.mode);
              unawaited(guard(context, () => deck.setMode(next)));
              showNeonToast(
                context,
                mobilePlayModeLabel(context, next),
                duration: const Duration(milliseconds: 1400),
              );
            },
            onLongPress: () =>
                unawaited(showMobilePlayModeSheet(context, deck)),
            child: SizedBox.square(
              dimension: sideSize,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(
                    playModeIcon(deck.mode),
                    size: compact ? 22 : 24,
                    color: modeActive ? t.accentInk : t.muted,
                  ),
                  if (modeActive)
                    Positioned(
                      bottom: 6,
                      child: Container(
                        width: 4.5,
                        height: 4.5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: t.accent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        // 2. Previous track
        _NudgeTransportButton(
          key: const ValueKey('mobile-prev-button'),
          tooltip: tr(context, '上一首', 'Previous track'),
          icon: Icons.skip_previous_rounded,
          iconSize: compact ? 32 : 36,
          size: skipSize,
          nudgeX: -4.0,
          enabled: ready,
          onPressed: ready ? () => guard(context, () => deck.step(-1)) : null,
        ),
        // 3. Primary morphing Play/Pause
        NeonPlayPauseButton(
          key: const ValueKey('mobile-play-pause-button'),
          playing: deck.playing && ready,
          size: playSize,
          prominent: true,
          tooltip: deck.playing
              ? tr(context, '暂停', 'Pause')
              : tr(context, '播放', 'Play'),
          onPressed: ready ? () => guard(context, deck.toggle) : null,
        ),
        // 4. Next track
        _NudgeTransportButton(
          key: const ValueKey('mobile-next-button'),
          tooltip: tr(context, '下一首', 'Next track'),
          icon: Icons.skip_next_rounded,
          iconSize: compact ? 32 : 36,
          size: skipSize,
          nudgeX: 4.0,
          enabled: ready,
          onPressed: ready ? () => guard(context, () => deck.step(1)) : null,
        ),
        // 5. Queue drawer with live count badge
        Tooltip(
          message: tr(context, '播放队列', 'Playback queue'),
          child: NeonPress(
            key: const ValueKey('mobile-queue-button'),
            pressedScale: 0.90,
            haptic: NeonHapticKind.selection,
            borderRadius: BorderRadius.circular(sideSize / 2),
            semanticsLabel: tr(
              context,
              '播放队列（$queueCount 首）',
              'Playback queue ($queueCount tracks)',
            ),
            onTap: onQueue,
            child: SizedBox.square(
              dimension: sideSize,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Icon(
                    playbackQueueIcon,
                    size: compact ? 22 : 24,
                    color: queueCount > 0 ? t.ink : t.muted,
                  ),
                  if (queueCount > 0)
                    Positioned(
                      top: 4,
                      right: 2,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4.5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: t.accentSoft,
                          borderRadius: BorderRadius.circular(NeonRadius.pill),
                        ),
                        child: Text(
                          queueCount > 99 ? '99+' : '$queueCount',
                          style: TextStyle(
                            color: t.accentInk,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                            fontFeatures: NeonTypography.tabular,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NudgeTransportButton extends StatefulWidget {
  const _NudgeTransportButton({
    required this.tooltip,
    required this.icon,
    required this.iconSize,
    required this.size,
    required this.nudgeX,
    required this.enabled,
    required this.onPressed,
    super.key,
  });

  final String tooltip;
  final IconData icon;
  final double iconSize;
  final double size;
  final double nudgeX;
  final bool enabled;
  final VoidCallback? onPressed;

  @override
  State<_NudgeTransportButton> createState() => _NudgeTransportButtonState();
}

class _NudgeTransportButtonState extends State<_NudgeTransportButton> {
  int _pulse = 0;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);

    final glyph = Icon(
      widget.icon,
      size: widget.iconSize,
      color: widget.enabled ? t.ink : t.subtle.withValues(alpha: .55),
    );

    return Tooltip(
      message: widget.tooltip,
      child: NeonPress(
        enabled: widget.enabled,
        pressedScale: 0.88,
        haptic: NeonHapticKind.light,
        borderRadius: BorderRadius.circular(widget.size / 2),
        semanticsLabel: widget.tooltip,
        onTap: widget.onPressed == null
            ? null
            : () {
                if (!reduced) setState(() => _pulse++);
                widget.onPressed!();
              },
        child: SizedBox.square(
          dimension: widget.size,
          child: reduced
              ? Center(child: glyph)
              : TweenAnimationBuilder<double>(
                  key: ValueKey(_pulse),
                  tween: Tween(begin: _pulse == 0 ? 0.0 : 1.0, end: 0.0),
                  duration: NeonMotion.resolve(context, NeonMotion.control),
                  curve: NeonMotion.springOut,
                  builder: (_, value, child) => Transform.translate(
                    offset: Offset(widget.nudgeX * value, 0),
                    child: child,
                  ),
                  child: Center(child: glyph),
                ),
        ),
      ),
    );
  }
}

/// Bottom sheet selector for all 4 [PlayMode] modes.
Future<void> showMobilePlayModeSheet(BuildContext context, Deck deck) =>
    showNeonActionSheet(
      context,
      title: tr(context, '播放模式', 'Playback mode'),
      actions: [
        for (final mode in PlayMode.values)
          NeonActionItem(
            label: mobilePlayModeLabel(context, mode),
            icon: playModeIcon(mode),
            selected: deck.mode == mode,
            onTap: () => unawaited(guard(context, () => deck.setMode(mode))),
          ),
      ],
    );

/// Compact bottom sheet controlling [Deck.volume] with mute toggle.
Future<void> showMobileVolumeSheet(BuildContext context, Deck deck) =>
    showNeonSheet<void>(
      context,
      maxHeightFraction: 0.42,
      builder: (_) => _MobileVolumeSheetBody(deck: deck),
    );

class _MobileVolumeSheetBody extends StatefulWidget {
  const _MobileVolumeSheetBody({required this.deck});

  final Deck deck;

  @override
  State<_MobileVolumeSheetBody> createState() => _MobileVolumeSheetBodyState();
}

class _MobileVolumeSheetBodyState extends State<_MobileVolumeSheetBody> {
  double? _draft;
  double _beforeMute = 75;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;

    return ListenableBuilder(
      listenable: widget.deck,
      builder: (context, _) {
        final current = widget.deck.volume.clamp(0.0, 100.0);
        final volume = _draft ?? current;
        final icon = volume <= 0
            ? Icons.volume_off_rounded
            : volume < 45
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: tr(context, '音量', 'Volume'),
              trailing: Text(
                '${volume.round()}%',
                style: NeonTypography.titleMedium(t).copyWith(
                  color: t.accentInk,
                  fontFeatures: NeonTypography.tabular,
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 16, pad, 20),
              child: Row(
                spacing: 10,
                children: [
                  NeonPress(
                    pressedScale: 0.90,
                    haptic: NeonHapticKind.selection,
                    borderRadius: BorderRadius.circular(22),
                    semanticsLabel: tr(context, '静音 / 恢复音量', 'Mute / unmute'),
                    onTap: () async {
                      if (volume > 0) _beforeMute = volume;
                      final target = volume > 0 ? 0.0 : _beforeMute;
                      setState(() => _draft = null);
                      await guard(context, () => widget.deck.setVolume(target));
                    },
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: t.surfaceMuted,
                        shape: BoxShape.circle,
                        border: Border.all(color: t.hairline),
                      ),
                      alignment: Alignment.center,
                      child: Icon(icon, size: 22, color: t.ink),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      key: const ValueKey('mobile-volume-slider'),
                      min: 0,
                      max: 100,
                      value: volume,
                      semanticFormatterCallback: (v) => tr(
                        context,
                        '音量 ${v.round()}%',
                        'Volume ${v.round()}%',
                      ),
                      onChanged: (v) {
                        setState(() => _draft = v);
                        unawaited(
                          guard(context, () => widget.deck.setVolume(v)),
                        );
                      },
                      onChangeEnd: (v) async {
                        await guard(context, () => widget.deck.setVolume(v));
                        if (mounted && _draft == v) {
                          setState(() => _draft = null);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
