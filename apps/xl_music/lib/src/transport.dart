import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'app_language.dart';
import 'design.dart';
import 'motion.dart';
import 'playback.dart';
import 'playback_popover.dart';
import 'track_art.dart';

/// Localized Chinese label for [PlayMode].
String playModeLabel(PlayMode mode) => switch (mode) {
  PlayMode.sequential => '顺序播放',
  PlayMode.repeatAll => '列表循环',
  PlayMode.repeatOne => '单曲循环',
  PlayMode.shuffle => '随机播放',
};

/// Material icon representing [PlayMode].
IconData playModeIcon(PlayMode mode) => switch (mode) {
  PlayMode.sequential => Icons.playlist_play_rounded,
  PlayMode.repeatAll => Icons.repeat_rounded,
  PlayMode.repeatOne => Icons.repeat_one_rounded,
  PlayMode.shuffle => Icons.shuffle_rounded,
};

/// Shared by the bottom transport and the queue toolbar.
class PlayModeControl extends StatelessWidget {
  const PlayModeControl({
    required this.mode,
    required this.onSelected,
    this.above = true,
    this.size = 36,
    this.group,
    this.quietSelection = false,
    super.key,
  });

  final PlayMode mode;
  final ValueChanged<PlayMode> onSelected;
  final bool above;
  final double size;
  final PlaybackPopoverGroup? group;
  final bool quietSelection;

  @override
  Widget build(BuildContext context) => PlaybackPopover(
    label: tr(context, '选择播放模式', 'Playback mode'),
    icon: playModeIcon(mode),
    size: size,
    width: 158,
    above: above,
    group: group,
    selected: mode != PlayMode.sequential,
    quietSelection: quietSelection,
    builder: (context, dismiss) => MusicMenuList(
      items: [
        for (final item in PlayMode.values)
          (
            label: tr(context, playModeLabel(item), switch (item) {
              PlayMode.sequential => 'In order',
              PlayMode.repeatAll => 'Repeat all',
              PlayMode.repeatOne => 'Repeat one',
              PlayMode.shuffle => 'Shuffle',
            }),
            icon: playModeIcon(item),
            selected: mode == item,
            action: () {
              dismiss();
              onSelected(item);
            },
          ),
      ],
    ),
  );
}

class Transport extends StatefulWidget {
  const Transport(
    this.deck, {
    required this.onQueue,
    this.onLyrics,
    this.onSegue,
    this.queueActive = false,
    this.isFavorite,
    this.onToggleFavorite,
    super.key,
  });

  final Deck deck;
  final VoidCallback onQueue;
  final VoidCallback? onLyrics;
  final VoidCallback? onSegue;
  final bool queueActive;
  final bool? isFavorite;
  final VoidCallback? onToggleFavorite;

  @override
  State<Transport> createState() => _TransportState();
}

class _TransportState extends State<Transport> {
  String? _lastPath;
  int _lastIndex = 0;
  int _direction = 1;

  void _syncDirection() {
    final path = widget.deck.current?.path;
    if (path != _lastPath) {
      if (_lastPath != null && widget.deck.tracks.isNotEmpty) {
        final next = widget.deck.index;
        final len = widget.deck.tracks.length;
        if (next == (_lastIndex - 1 + len) % len &&
            next != (_lastIndex + 1) % len) {
          _direction = -1;
        } else {
          _direction =
              next < _lastIndex && !(_lastIndex == len - 1 && next == 0)
              ? -1
              : 1;
        }
      }
      _lastPath = path;
      _lastIndex = widget.deck.index;
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncDirection();
    final p = context.palette;
    final deck = widget.deck;
    final item = deck.current;
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 760;
    final ready = item != null;
    final accentTone = p.accent;
    final slideSign = _direction.toDouble();

    final metadata = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _TransportArtwork(
          track: item,
          playing: deck.playing,
          size: narrow ? 44 : 54,
          slideDirection: slideSign,
        ),
        SizedBox(width: narrow ? 10 : 16),
        Flexible(
          child: AnimatedSwitcher(
            duration: Motion.duration(context, Motion.page),
            reverseDuration: Motion.duration(context, Motion.fast),
            switchInCurve: Motion.emphasized,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.centerLeft,
              children: [...previousChildren, ?currentChild],
            ),
            transitionBuilder: (child, animation) {
              if (Motion.reduced(context)) return child;
              final isIncoming =
                  child.key == ValueKey(item?.path ?? '__idle__');
              final slide = Tween<Offset>(
                begin: Offset(
                  0,
                  isIncoming ? 0.34 * slideSign : -0.22 * slideSign,
                ),
                end: Offset.zero,
              ).animate(animation);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(position: slide, child: child),
              );
            },
            child: Column(
              key: ValueKey(item?.path ?? '__idle__'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item?.title ?? tr(context, '未在播放', 'Not playing'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: narrow ? 14.5 : 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: ready ? p.ink : p.muted,
                  ),
                ),
                if (ready)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      item.artist.isEmpty
                          ? tr(context, '未知艺术家', 'Unknown artist')
                          : item.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: narrow ? 12 : 13,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );

    final tappedMeta = ready && widget.onLyrics != null
        ? Tooltip(
            message: tr(context, '查看歌词', 'Show lyrics'),
            child: TactilePress(onTap: widget.onLyrics, child: metadata),
          )
        : metadata;

    final info = ready && widget.onToggleFavorite != null && width >= 380
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: tappedMeta),
              const SizedBox(width: 4),
              _FavoriteTransportButton(
                favorite: widget.isFavorite == true,
                onPressed: widget.onToggleFavorite!,
              ),
              if (width >= 800 && widget.onSegue != null)
                IconButton(
                  tooltip: tr(context, '接着当前歌曲选歌', 'Continue from now playing'),
                  icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                  onPressed: widget.onSegue,
                ),
            ],
          )
        : tappedMeta;

    final queue = _RightControls(
      count: deck.tracks.length,
      accentColor: accentTone,
      accentInk: p.accentInk,
      queueActive: widget.queueActive,
      onQueue: widget.onQueue,
      compact: narrow,
    );
    return _PlaybackFooter(deck: deck, info: info, queue: queue);
  }
}

/// Playback controls for the full-screen lyrics sheet.
class NowPlayingControls extends StatelessWidget {
  const NowPlayingControls(this.deck, {this.onQueue, super.key});

  final Deck deck;
  final VoidCallback? onQueue;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: deck,
    builder: (context, _) => _PlaybackFooter(
      deck: deck,
      queue: onQueue == null
          ? null
          : _RightControls(
              key: const ValueKey('now-playing-queue-button'),
              count: deck.tracks.length,
              accentColor: context.palette.accent,
              accentInk: context.palette.accentInk,
              queueActive: false,
              onQueue: onQueue!,
              compact: MediaQuery.sizeOf(context).width < 760,
            ),
    ),
  );
}

class _TransportArtwork extends StatelessWidget {
  const _TransportArtwork({
    required this.track,
    required this.playing,
    required this.size,
    required this.slideDirection,
  });

  final LibraryTrack? track;
  final bool playing;
  final double size;
  final double slideDirection;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final item = track;
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: AnimatedSwitcher(
          duration: Motion.duration(context, Motion.page),
          reverseDuration: Motion.duration(context, Motion.fast),
          switchInCurve: Motion.emphasized,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) {
            if (Motion.reduced(context)) return child;
            final incoming = child.key == ValueKey(item?.path);
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(incoming ? .18 * slideDirection : 0, 0),
                  end: Offset.zero,
                ).animate(animation),
                child: ScaleTransition(
                  scale: Tween<double>(
                    begin: incoming ? .90 : .96,
                    end: 1.0,
                  ).animate(animation),
                  child: child,
                ),
              ),
            );
          },
          child: item == null
              ? DecoratedBox(
                  key: const ValueKey('__empty_art__'),
                  decoration: BoxDecoration(
                    color: p.panelMuted,
                    borderRadius: BorderRadius.circular(size * .16),
                  ),
                  child: SizedBox.square(
                    dimension: size,
                    child: Icon(
                      Icons.music_note_rounded,
                      color: p.subtle,
                      size: size * .46,
                    ),
                  ),
                )
              : TrackArt(
                  key: ValueKey(item.path),
                  track: item,
                  size: size,
                  prioritizeCover: true,
                  elevated: playing,
                  showBadge: false,
                ),
        ),
      ),
    );
  }
}

class _VolumeControl extends StatefulWidget {
  const _VolumeControl({
    required this.deck,
    required this.size,
    required this.group,
  });

  final Deck deck;
  final double size;
  final PlaybackPopoverGroup group;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  double _beforeMute = 70;
  double? _draft;
  Offset? _pressOrigin;
  bool _dragging = false;

  void _finishPointer() {
    _pressOrigin = null;
    if (_dragging) setState(() => _dragging = false);
  }

  void _change(double volume) {
    setState(() => _draft = volume);
    guard(context, () => widget.deck.setVolume(volume));
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.deck.volume.clamp(0.0, 100.0);
    return PlaybackPopover(
      key: const ValueKey('playback-volume-control'),
      label: tr(context, '调节音量', 'Volume'),
      icon: current == 0
          ? Icons.volume_off_outlined
          : current < 45
          ? Icons.volume_down_outlined
          : Icons.volume_up_outlined,
      size: widget.size,
      group: widget.group,
      width: 62,
      panelRadius: 21,
      panelColor: context.palette.isDark
          ? const Color(0xff292d34)
          : const Color(0xff65748a),
      preferredHeight: 172,
      builder: (context, _) {
        final p = context.palette;
        final volume = _draft ?? current;
        final level = volume / 100;
        return SizedBox(
          height: 160,
          child: Stack(
            fit: StackFit.expand,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: level),
                duration: Motion.duration(
                  context,
                  _dragging ? Duration.zero : Motion.normal,
                ),
                curve: Motion.easeOut,
                child: ColoredBox(
                  key: const ValueKey('volume-fill'),
                  color: Color.lerp(p.accent, Colors.white, .87)!,
                ),
                builder: (context, fill, child) => Transform.scale(
                  scaleY: fill,
                  alignment: Alignment.bottomCenter,
                  transformHitTests: false,
                  child: child,
                ),
              ),
              Listener(
                onPointerDown: (event) => _pressOrigin = event.position,
                onPointerMove: (event) {
                  final from = _pressOrigin;
                  if (!_dragging &&
                      from != null &&
                      (event.position.dy - from.dy).abs() > 5) {
                    setState(() => _dragging = true);
                  }
                },
                onPointerUp: (_) => _finishPointer(),
                onPointerCancel: (_) => _finishPointer(),
                child: RotatedBox(
                  quarterTurns: 3,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      padding: EdgeInsets.zero,
                      trackHeight: 0,
                      activeTrackColor: Colors.transparent,
                      inactiveTrackColor: Colors.transparent,
                      overlayShape: SliderComponentShape.noOverlay,
                      thumbShape: SliderComponentShape.noThumb,
                    ),
                    child: Slider(
                      key: const ValueKey('vertical-volume-slider'),
                      max: 100,
                      value: volume,
                      semanticFormatterCallback: (v) => tr(
                        context,
                        '音量 ${v.round()}%',
                        'Volume ${v.round()}%',
                      ),
                      onChanged: _change,
                      onChangeEnd: (value) async {
                        await guard(
                          context,
                          () => widget.deck.setVolume(value),
                        );
                        if (mounted && _draft == value) {
                          setState(() => _draft = null);
                        }
                      },
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.topCenter,
                child: IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 11),
                    child: Text(
                      '${volume.round()}%',
                      style: TextStyle(
                        color: level > .91
                            ? const Color(0xff263548)
                            : Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: IconButton(
                    tooltip: tr(context, '静音 / 恢复音量', 'Mute / unmute'),
                    style: IconButton.styleFrom(
                      overlayColor: p.accent.withValues(alpha: .15),
                    ),
                    onPressed: () async {
                      if (volume > 0) _beforeMute = volume;
                      await guard(
                        context,
                        () => widget.deck.setVolume(
                          volume > 0 ? 0.0 : _beforeMute,
                        ),
                      );
                      if (mounted) setState(() => _draft = null);
                    },
                    icon: Icon(
                      volume == 0
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      color: level > .21
                          ? const Color(0xff42536a)
                          : Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FavoriteTransportButton extends StatefulWidget {
  const _FavoriteTransportButton({
    required this.favorite,
    required this.onPressed,
  });

  final bool favorite;
  final VoidCallback onPressed;

  @override
  State<_FavoriteTransportButton> createState() =>
      _FavoriteTransportButtonState();
}

class _FavoriteTransportButtonState extends State<_FavoriteTransportButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final activeColor = p.isDark
        ? const Color(0xfff47892)
        : const Color(0xffde4a6b);
    return Tooltip(
      message: widget.favorite
          ? tr(context, '取消收藏当前歌曲', 'Remove current song from favorites')
          : tr(context, '收藏当前歌曲', 'Add current song to favorites'),
      child: Semantics(
        button: true,
        toggled: widget.favorite,
        label: widget.favorite
            ? tr(context, '取消收藏当前歌曲', 'Remove current song from favorites')
            : tr(context, '收藏当前歌曲', 'Add current song to favorites'),
        child: TactilePress(
          onTap: widget.onPressed,
          pressedScale: .95,
          onHoverChanged: (v) => setState(() => _hovered = v),
          child: AnimatedContainer(
            duration: Motion.duration(context, Motion.fast),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: _hovered ? .16 : 0),
              borderRadius: BorderRadius.circular(9),
            ),
            child: FavoriteGlyph(
              selected: widget.favorite,
              size: 18,
              color: widget.favorite
                  ? activeColor
                  : (_hovered ? p.accentInk : p.muted),
            ),
          ),
        ),
      ),
    );
  }
}

class _TransportButton extends StatefulWidget {
  const _TransportButton({
    required this.tooltip,
    required this.size,
    required this.child,
    required this.onPressed,
    this.nudgeX = 0,
  });

  final String tooltip;
  final double size;
  final Widget child;
  final VoidCallback? onPressed;
  final double nudgeX;

  @override
  State<_TransportButton> createState() => _TransportButtonState();
}

class _TransportButtonState extends State<_TransportButton> {
  bool _hovered = false;
  int _pulse = 0;

  void _handleTap() {
    if (widget.nudgeX != 0) setState(() => _pulse++);
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = widget.onPressed != null;
    final reduced = Motion.reduced(context);
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        child: TactilePress(
          enabled: enabled,
          onTap: enabled ? _handleTap : null,
          pressedScale: .92,
          hoverScale: 1.06,
          onHoverChanged: (v) => setState(() => _hovered = v),
          child: AnimatedContainer(
            duration: Motion.duration(context, Motion.fast),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: _hovered && enabled ? .16 : 0),
              borderRadius: BorderRadius.circular(11),
            ),
            child: widget.nudgeX == 0 || reduced
                ? Center(child: widget.child)
                : TweenAnimationBuilder<double>(
                    key: ValueKey(_pulse),
                    tween: Tween(begin: _pulse == 0 ? 0.0 : 1.0, end: 0.0),
                    duration: Motion.duration(context, Motion.normal),
                    curve: Motion.spring,
                    builder: (_, t, child) => Transform.translate(
                      offset: Offset(widget.nudgeX * t, 0),
                      child: child,
                    ),
                    child: Center(child: widget.child),
                  ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryPlayButton extends StatefulWidget {
  const _PrimaryPlayButton({
    required this.playing,
    required this.ready,
    required this.size,
    required this.onPressed,
  });

  final bool playing;
  final bool ready;
  final double size;
  final VoidCallback? onPressed;

  @override
  State<_PrimaryPlayButton> createState() => _PrimaryPlayButtonState();
}

class _PrimaryPlayButtonState extends State<_PrimaryPlayButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ready = widget.ready;
    final playing = widget.playing && ready;
    final size = widget.size;
    final bg = !ready
        ? p.panelMuted
        : playing
        ? p.accent
        : p.ink;
    final fg = !ready
        ? p.subtle
        : playing
        ? p.onAccent
        : p.canvas;
    final radius = playing ? size * .31 : size / 2;
    final tip = widget.playing
        ? tr(context, '暂停', 'Pause')
        : tr(context, '播放', 'Play');

    return Tooltip(
      message: tip,
      child: Semantics(
        button: true,
        enabled: ready,
        label: tip,
        child: TactilePress(
          enabled: ready,
          onTap: widget.onPressed,
          pressedScale: .90,
          hoverScale: 1.07,
          borderRadius: BorderRadius.circular(radius),
          onHoverChanged: (v) => setState(() => _hovered = v),
          child: AnimatedContainer(
            duration: Motion.duration(context, Motion.page),
            curve: Motion.emphasized,
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(radius),
              boxShadow: !ready
                  ? null
                  : [
                      BoxShadow(
                        color: playing
                            ? p.accent.withValues(alpha: _hovered ? .48 : .34)
                            : p.shadow.withValues(
                                alpha: p.isDark ? .45 : (_hovered ? .22 : .14),
                              ),
                        blurRadius: playing ? (_hovered ? 18 : 14) : 10,
                        spreadRadius: playing ? -2 : -3,
                        offset: Offset(0, playing ? 3 : 2),
                      ),
                    ],
            ),
            child: Center(
              child: PlayPauseGlyph(
                playing: widget.playing,
                color: fg,
                size: size * .58,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaybackFooter extends StatefulWidget {
  const _PlaybackFooter({required this.deck, this.info, this.queue});

  final Deck deck;
  final Widget? info;
  final Widget? queue;

  @override
  State<_PlaybackFooter> createState() => _PlaybackFooterState();
}

class _PlaybackFooterState extends State<_PlaybackFooter> {
  final _group = PlaybackPopoverGroup();
  _EdgeSeekDrag? _drag;
  LibraryTrack? _seekTrack;
  double? _preview;
  int _seekRevision = 0;
  bool _hovered = false;

  void _cancelDrag(_EdgeSeekDrag drag) {
    if (!identical(_drag, drag)) return;
    _drag = null;
    if (_preview == null) return;
    _seekTrack = null;
    setState(() => _preview = null);
  }

  void _begin(double value, double end) {
    _seekRevision++;
    _seekTrack = widget.deck.current;
    setState(() => _preview = _drag?.valueFor(end) ?? value);
  }

  Future<void> _commit(double value, double end) async {
    final revision = _seekRevision;
    final target = _drag?.valueFor(end) ?? value;
    _drag = null;
    if (_seekTrack != null && identical(_seekTrack, widget.deck.current)) {
      setState(() => _preview = target);
      await guard(
        context,
        () => widget.deck.seek(Duration(milliseconds: target.round())),
      );
    }
    if (mounted && _seekRevision == revision) {
      setState(() {
        _preview = null;
        _seekTrack = null;
      });
    }
  }

  Widget _timeline(BuildContext context, double width) {
    final p = context.palette;
    final deck = widget.deck;
    final end = deck.duration;
    final canSeek = deck.current != null && end > Duration.zero;
    final max = canSeek ? end.inMilliseconds.toDouble() : 1.0;
    final preview = identical(_seekTrack, deck.current) ? _preview : null;
    return RepaintBoundary(
      child: SizedBox(
        height: 20,
        child: MouseRegion(
          cursor: canSeek ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: canSeek ? (_) => setState(() => _hovered = true) : null,
          onExit: (_) => setState(() => _hovered = false),
          child: Listener(
            onPointerDown: (event) {
              if (!canSeek || event.buttons != kPrimaryButton) return;
              _drag ??= _EdgeSeekDrag(event, width, Directionality.of(context));
            },
            onPointerMove: (event) {
              final drag = _drag;
              if (drag == null || drag.pointer != event.pointer) return;
              drag.move(event.localPosition);
              if (identical(_seekTrack, deck.current) && _preview != null) {
                setState(() => _preview = drag.valueFor(max));
              }
            },
            onPointerUp: (event) {
              final drag = _drag;
              if (drag == null || drag.pointer != event.pointer) return;
              // Give the slider's gesture recognizer this pointer-up first.
              scheduleMicrotask(() {
                if (mounted) _cancelDrag(drag);
              });
            },
            onPointerCancel: (event) {
              final drag = _drag;
              if (drag != null && drag.pointer == event.pointer) {
                _cancelDrag(drag);
              }
            },
            child: ValueListenableBuilder<Duration>(
              valueListenable: deck.position,
              builder: (context, elapsed, _) {
                final value = canSeek
                    ? (preview ?? elapsed.inMilliseconds.toDouble()).clamp(
                        0.0,
                        max,
                      )
                    : 0.0;
                final engaged = canSeek && (_hovered || preview != null);
                return TweenAnimationBuilder<double>(
                  tween: Tween(end: engaged ? 1.0 : 0.0),
                  duration: Motion.duration(
                    context,
                    engaged ? Motion.fast : Motion.normal,
                  ),
                  curve: Motion.easeOut,
                  builder: (context, active, _) => SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      padding: EdgeInsets.zero,
                      trackShape: _EdgeSeekTrack(
                        highlight: p.accentBright,
                        glowAlpha: active * (p.isDark ? .42 : .26),
                      ),
                      trackHeight: 3.0 + active * 2.0,
                      activeTrackColor: p.accent,
                      inactiveTrackColor: p.sliderInactive,
                      disabledInactiveTrackColor: p.line,
                      thumbShape: PillSliderThumbShape(
                        width: 4.5 + active * 2.5,
                        height: 11.0 + active * 3.0,
                      ),
                      thumbColor: p.accentInk,
                      disabledThumbColor: Colors.transparent,
                      overlayColor: p.accent.withValues(alpha: .16),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 11,
                      ),
                    ),
                    child: Semantics(
                      label: tr(context, '播放进度', 'Playback position'),
                      child: Slider(
                        key: const ValueKey('seek-slider'),
                        max: max,
                        value: value,
                        label: clockText(Duration(milliseconds: value.round())),
                        showValueIndicator:
                            ShowValueIndicator.onlyForContinuous,
                        semanticFormatterCallback: (v) =>
                            clockText(Duration(milliseconds: v.round())),
                        onChangeStart: canSeek ? (v) => _begin(v, max) : null,
                        onChanged: canSeek
                            ? (v) {
                                if (_drag == null) setState(() => _preview = v);
                              }
                            : null,
                        onChangeEnd: canSeek ? (v) => _commit(v, max) : null,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final deck = widget.deck;
    final ready = deck.current != null;
    final end = deck.duration;
    final preview = identical(_seekTrack, deck.current) ? _preview : null;
    final clockStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: p.muted,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.isDark
            ? Color.lerp(p.canvas, p.panel, .65)
            : Color.lerp(p.canvas, p.rail, .42),
        boxShadow: p.isDark
            ? null
            : [
                BoxShadow(
                  color: p.shadow.withValues(alpha: .06),
                  blurRadius: 14,
                  offset: const Offset(0, -4),
                ),
              ],
      ),
      child: LayoutBuilder(
        builder: (context, limits) {
          final width = limits.maxWidth;
          final narrow = width < 760;
          final stacked = width < 640;
          final size = narrow ? 30.0 : 36.0;
          final controls = Row(
            mainAxisSize: MainAxisSize.min,
            spacing: narrow ? 4 : 10,
            children: [
              PlayModeControl(
                key: const ValueKey('transport-play-mode'),
                mode: deck.mode,
                size: size,
                group: _group,
                quietSelection: true,
                onSelected: (mode) => guard(context, () => deck.setMode(mode)),
              ),
              _TransportButton(
                tooltip: tr(context, '上一首', 'Previous track'),
                size: size,
                nudgeX: -3.5,
                onPressed: ready
                    ? () => guard(context, () => deck.step(-1))
                    : null,
                child: Icon(
                  Icons.skip_previous_rounded,
                  size: narrow ? 22 : 25,
                  color: ready ? p.ink : p.subtle,
                ),
              ),
              _PrimaryPlayButton(
                playing: deck.playing,
                ready: ready,
                size: narrow ? 36 : 42,
                onPressed: ready ? () => guard(context, deck.toggle) : null,
              ),
              _TransportButton(
                tooltip: tr(context, '下一首', 'Next track'),
                size: size,
                nudgeX: 3.5,
                onPressed: ready
                    ? () => guard(context, () => deck.step(1))
                    : null,
                child: Icon(
                  Icons.skip_next_rounded,
                  size: narrow ? 22 : 25,
                  color: ready ? p.ink : p.subtle,
                ),
              ),
              _VolumeControl(deck: deck, size: size, group: _group),
            ],
          );
          final controlsWithTime = Row(
            children: [
              Expanded(
                child: ValueListenableBuilder<Duration>(
                  valueListenable: deck.position,
                  builder: (context, elapsed, _) => Text(
                    clockText(
                      preview == null
                          ? elapsed
                          : Duration(milliseconds: preview.round()),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: clockStyle.copyWith(color: p.ink),
                  ),
                ),
              ),
              controls,
              Expanded(
                child: Text(
                  clockText(end),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: clockStyle,
                ),
              ),
            ],
          );
          final sidePadding = narrow ? 14.0 : 20.0;
          // Reserve matching space on both sides so the play button stays centered.
          final queueSlotWidth = ((width - 200) / 2).clamp(36.0, 104.0);
          final queue = widget.queue;
          final body = widget.info == null
              ? Row(
                  children: [
                    if (queue != null) SizedBox(width: queueSlotWidth),
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 470),
                          child: controlsWithTime,
                        ),
                      ),
                    ),
                    if (queue != null)
                      SizedBox(
                        width: queueSlotWidth,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(fit: BoxFit.scaleDown, child: queue),
                        ),
                      ),
                  ],
                )
              : stacked
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(child: widget.info!),
                        const SizedBox(width: 8),
                        widget.queue!,
                      ],
                    ),
                    const SizedBox(height: 5),
                    controlsWithTime,
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: widget.info!),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: (width * .42).clamp(292, 500),
                      child: controlsWithTime,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: widget.queue!),
                  ],
                );
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Align the painted rail with the content edge. Keep the full
              // hit target below it so seeking never intercepts list clicks.
              Transform.translate(
                offset: const Offset(0, -8),
                transformHitTests: false,
                child: _timeline(context, width),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  sidePadding,
                  0,
                  sidePadding,
                  narrow ? 8 : 12,
                ),
                child: body,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _EdgeSeekTrack extends SliderTrackShape with BaseSliderTrackShape {
  const _EdgeSeekTrack({this.highlight, this.glowAlpha = 0});

  final Color? highlight;
  final double glowAlpha;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
    );
    final played = sliderTheme.activeTrackColor!;
    final remaining = Color.lerp(
      sliderTheme.disabledInactiveTrackColor,
      sliderTheme.inactiveTrackColor,
      enableAnimation.value,
    )!;
    final forward = textDirection == TextDirection.ltr;
    final gap = 3 * enableAnimation.value;
    final left = (thumbCenter.dx - gap).clamp(track.left, track.right);
    final right = (thumbCenter.dx + gap).clamp(track.left, track.right);
    final activeRect = forward
        ? Rect.fromLTRB(track.left, track.top, left, track.bottom)
        : Rect.fromLTRB(right, track.top, track.right, track.bottom);
    final restRect = forward
        ? Rect.fromLTRB(right, track.top, track.right, track.bottom)
        : Rect.fromLTRB(track.left, track.top, left, track.bottom);

    if (glowAlpha > 0.01 && activeRect.width > 1) {
      context.canvas.drawRect(
        activeRect.inflate(2.0),
        Paint()..color = (highlight ?? played).withValues(alpha: glowAlpha),
      );
    }
    final activePaint = Paint();
    if (highlight != null && activeRect.width > 4) {
      activePaint.shader = LinearGradient(
        colors: forward ? [played, highlight!] : [highlight!, played],
      ).createShader(activeRect);
    } else {
      activePaint.color = played;
    }
    context.canvas.drawRect(activeRect, activePaint);
    context.canvas.drawRect(restRect, Paint()..color = remaining);
  }
}

/// Lift during a horizontal drag to fine-tune without moving the playhead
/// when switching between normal and reduced sensitivity.
class _EdgeSeekDrag {
  _EdgeSeekDrag(PointerDownEvent event, this.width, this.direction)
    : pointer = event.pointer,
      originY = event.localPosition.dy,
      _lastX = event.localPosition.dx,
      _fraction =
          (direction == TextDirection.ltr
                  ? event.localPosition.dx / width
                  : 1 - event.localPosition.dx / width)
              .clamp(0.0, 1.0);

  final int pointer;
  final double originY;
  final double width;
  final TextDirection direction;
  double _lastX;
  double _fraction;

  void move(Offset position) {
    final sensitivity = originY - position.dy >= 32 ? .2 : 1.0;
    final delta = (position.dx - _lastX) * sensitivity / width;
    _fraction = (_fraction + (direction == TextDirection.ltr ? delta : -delta))
        .clamp(0.0, 1.0);
    _lastX = position.dx;
  }

  double valueFor(double duration) => _fraction * duration;
}

class _RightControls extends StatefulWidget {
  const _RightControls({
    super.key,
    required this.count,
    required this.accentColor,
    required this.accentInk,
    required this.queueActive,
    required this.onQueue,
    required this.compact,
  });

  final int count;
  final Color accentColor;
  final Color accentInk;
  final bool queueActive;
  final VoidCallback onQueue;
  final bool compact;

  @override
  State<_RightControls> createState() => _RightControlsState();
}

class _RightControlsState extends State<_RightControls> {
  bool _queueHovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final count = widget.count;
    return Align(
      alignment: Alignment.centerRight,
      child: Tooltip(
        message: tr(context, '打开播放队列', 'Open playback queue'),
        child: Semantics(
          button: true,
          label: tr(context, '打开播放队列', 'Open playback queue'),
          child: TactilePress(
            onTap: widget.onQueue,
            pressedScale: 0.92,
            onHoverChanged: (v) => setState(() => _queueHovered = v),
            child: AnimatedContainer(
              duration: Motion.duration(context, Motion.fast),
              height: widget.compact ? 38 : 42,
              padding: EdgeInsets.symmetric(horizontal: count > 0 ? 12 : 10),
              decoration: BoxDecoration(
                color: widget.queueActive
                    ? widget.accentColor.withValues(alpha: p.isDark ? .16 : .11)
                    : widget.accentColor.withValues(
                        alpha: _queueHovered ? .16 : 0,
                      ),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: widget.queueActive
                      ? widget.accentColor.withValues(alpha: .32)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    playbackQueueIcon,
                    size: widget.compact ? 21 : 24,
                    color: widget.queueActive
                        ? widget.accentInk
                        : _queueHovered
                        ? p.ink
                        : p.muted,
                  ),
                  if (count > 0) ...[
                    const SizedBox(width: 5),
                    // Reserve two digits so that a count change or a system
                    // font fallback cannot move the queue icon mid-playback.
                    SizedBox(
                      width:
                          (widget.compact ? 8.5 : 9) *
                          count.toString().length.clamp(2, 6).toDouble(),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: widget.compact ? 12 : 13,
                            fontWeight: FontWeight.w600,
                            color: widget.queueActive
                                ? widget.accentInk
                                : p.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
