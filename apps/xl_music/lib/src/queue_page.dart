import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show RenderRepaintBoundary, ScrollDirection;

import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'collection_page.dart';
import 'collection_store.dart';
import 'design.dart';
import 'motion.dart';
import 'lyrics_controller.dart';
import 'lyrics_page.dart' show AlbumSleeve, QueueLyrics, sleeveTransition;
import 'playback.dart';
import 'playlist_actions.dart';
import 'playlist_rotation.dart';
import 'transport.dart';

/// A full-window queue with room for the current album on larger displays.
class QueueStage extends StatelessWidget {
  const QueueStage({
    required this.deck,
    required this.store,
    required this.lyrics,
    required this.onClose,
    required this.onOpenLyrics,
    this.radioBar,

    super.key,
  });

  final Deck deck;
  final CollectionStore store;
  final LyricsController lyrics;
  final VoidCallback onClose;
  final VoidCallback onOpenLyrics;
  final Widget? radioBar;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.canvas,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (AmbientAura.showPageBackground(context))
            ListenableBuilder(
              listenable: deck,
              builder: (ctx, _) {
                final palette = ctx.palette;
                final track = deck.current;
                final trackPalette = track == null
                    ? null
                    : TrackPalette.of(
                        (track.album.isEmpty ? track.title : track.album)
                            .hashCode,
                        brightness: palette.brightness,
                      );
                return AmbientAura(
                  color: trackPalette?.glow ?? palette.accent,
                  secondaryColor:
                      trackPalette?.primary ?? palette.accentSecondary,
                  alignment: const Alignment(-0.78, -0.65),
                  secondaryAlignment: const Alignment(0.85, 0.72),
                  radius: 1.32,
                  intensity: palette.isDark ? 0.16 : 0.085,
                );
              },
            ),
          LayoutBuilder(
            builder: (context, bounds) {
              final split = bounds.maxWidth >= 960 && bounds.maxHeight >= 395;
              final padding = switch (bounds.maxWidth) {
                >= 760 => 26.0,
                >= 360 => 12.0,
                _ => 8.0,
              };
              return Padding(
                padding: EdgeInsets.fromLTRB(padding, 14, padding, 0),
                child: Row(
                  children: [
                    if (split) ...[
                      SizedBox(
                        key: const ValueKey('queue-now-playing-pane'),
                        width: (bounds.maxWidth * .32).clamp(300.0, 490.0),
                        child: _QueueNowPlaying(
                          deck: deck,
                          lyrics: lyrics,
                          onOpenLyrics: onOpenLyrics,
                        ),
                      ),
                      VerticalDivider(width: 32, color: p.line),
                    ],
                    Expanded(
                      child: Column(
                        children: [
                          ?radioBar,
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, list) => QueuePage(
                                deck: deck,
                                store: store,
                                wide: list.maxWidth >= 620,
                                lowHeight: list.maxHeight < 480,
                                onClose: onClose,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _QueueNowPlaying extends StatelessWidget {
  const _QueueNowPlaying({
    required this.deck,
    required this.lyrics,
    required this.onOpenLyrics,
  });

  final Deck deck;
  final LyricsController lyrics;
  final VoidCallback onOpenLyrics;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: deck,
      builder: (context, _) {
        final track = deck.current;
        if (track == null) {
          return Center(
            child: Icon(Icons.album_outlined, size: 74, color: p.lineStrong),
          );
        }
        final palette = TrackPalette.of(
          (track.album.isEmpty ? track.title : track.album).hashCode,
          brightness: p.brightness,
        );
        return LayoutBuilder(
          builder: (context, box) {
            final side = math.min(
              132.0,
              math.min(box.maxWidth * .37, box.maxHeight * .23),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight * .62),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(6, 10, 6, 13),
                    child: AnimatedSwitcher(
                      duration: Motion.duration(context, Motion.smooth),
                      reverseDuration: Motion.duration(context, Motion.press),
                      switchInCurve: Motion.emphasized,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: sleeveTransition,
                      child: Column(
                        key: ValueKey(track.path),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AlbumSleeve(
                            key: const ValueKey('queue-current-cover'),
                            track: track,
                            palette: palette,
                            side: side,
                            position: deck.position,
                            playing: deck.playing,
                            onOpen: onOpenLyrics,
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 7,
                            children: [
                              Flexible(
                                child: Text(
                                  track.title,
                                  key: const ValueKey('queue-current-title'),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.titleLarge
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: p.ink,
                                      ),
                                ),
                              ),
                              Tooltip(
                                message: deck.playing
                                    ? tr(context, '正在播放', 'Now playing')
                                    : tr(context, '已暂停', 'Paused'),
                                child: LiveEqGlyph(
                                  playing: deck.playing,
                                  position: deck.position,
                                  size: 13,
                                ),
                              ),
                            ],
                          ),
                          if (track.album.isNotEmpty)
                            Text(
                              track.album,
                              key: const ValueKey('queue-current-album'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.muted, fontSize: 13),
                            ),
                          if (track.artist.isNotEmpty)
                            Text(
                              track.artist,
                              key: const ValueKey('queue-current-artist'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.muted, fontSize: 13),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, color: p.line),
                Expanded(
                  child: QueueLyrics(
                    controller: lyrics,
                    track: track,
                    palette: palette,
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Play Queue view (M04): supports four playback modes, drag-to-reorder,
/// move up/down, play-next insertion, single-item removal, clear queue,
/// favorite toggling, add-to-playlist, and real cover art.
///
/// Aggregates derived from [Deck.tracks] (such as total duration and duplicate
/// row keys) are cached by immutable list identity so rapid track switching
/// across 12,000+ track queues stays O(1) with zero per-switch O(n) scans.
class QueuePage extends StatefulWidget {
  const QueuePage({
    required this.deck,
    required this.store,
    required this.wide,
    required this.lowHeight,
    this.onClose,
    super.key,
  });

  final Deck deck;
  final CollectionStore store;
  final bool wide;
  final bool lowHeight;
  final VoidCallback? onClose;

  @override
  State<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends State<QueuePage>
    with SingleTickerProviderStateMixin {
  List<LibraryTrack> _tracks = const [];
  int _tracksLength = 0;
  PlayMode _mode = PlayMode.sequential;
  String _cachedTotalDuration = '';
  List<String> _cachedRowKeys = const [];
  final _rowElements = <String, GlobalKey>{};
  final _scroll = ScrollController();
  final _prototype = GlobalKey();
  late final _reorder = AnimationController(vsync: this);
  bool _movingNext = false;
  ({
    int from,
    int to,
    double height,
    double startY,
    double endY,
    ui.Image? image,
  })?
  _flight;
  int _lastIndex = -1;
  Future<void>? _followScroll;

  @override
  void initState() {
    super.initState();
    _syncFromDeck(force: true);
    widget.deck.addListener(_onDeckChanged);
    _trackCurrent();
  }

  @override
  void didUpdateWidget(QueuePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deck != widget.deck) {
      oldWidget.deck.removeListener(_onDeckChanged);
      _syncFromDeck(force: true);
      widget.deck.addListener(_onDeckChanged);
      _lastIndex = -1;
      _trackCurrent();
    }
  }

  @override
  void dispose() {
    widget.deck.removeListener(_onDeckChanged);
    _reorder.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onDeckChanged() {
    if (_syncFromDeck()) {
      setState(() {});
    }
    _trackCurrent();
  }

  void _trackCurrent() {
    final index = widget.deck.index;
    if (index == _lastIndex) return;
    _lastIndex = index;
    if (_movingNext) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _lastIndex != index ||
          _movingNext ||
          !_scroll.hasClients) {
        return;
      }
      if (_scroll.position.isScrollingNotifier.value) {
        // Leave manual browsing alone, but interrupt an obsolete auto-follow.
        if (_followScroll == null ||
            _scroll.position.userScrollDirection != ScrollDirection.idle) {
          return;
        }
        _scroll.jumpTo(_scroll.offset);
      }
      _locateCurrent(afterSwitch: true);
    });
  }

  void _locateCurrent({bool afterSwitch = false}) {
    final height = _prototype.currentContext?.size?.height;
    if (!_scroll.hasClients || height == null || height <= 0) return;
    final index = widget.deck.index;
    if (index < 0 || index >= _tracks.length) return;
    final scroll = _scroll.position;
    final top = index * height;
    final visible =
        top >= scroll.pixels &&
        top + height <= scroll.pixels + scroll.viewportDimension;
    if (visible) return;
    final target = (top - (scroll.viewportDimension - height) / 2).clamp(
      0.0,
      scroll.maxScrollExtent,
    );
    final duration = Motion.duration(context, Motion.normal);
    if ((target - scroll.pixels).abs() > scroll.viewportDimension) {
      if (!afterSwitch) {
        _scroll.jumpTo(target);
        return;
      }
      // Wait one frame for rapid skips to settle. Materialize the destination
      // viewport only, not every intervening screen of covers and controls.
      final origin = scroll.pixels;
      WidgetsBinding.instance.scheduleFrameCallback((_) {
        if (mounted &&
            _lastIndex == index &&
            !_movingNext &&
            _scroll.hasClients &&
            !_scroll.position.isScrollingNotifier.value &&
            _scroll.offset == origin) {
          _locateCurrent();
        }
      });
    } else if (duration == Duration.zero) {
      _scroll.jumpTo(target);
    } else {
      final follow = _scroll.animateTo(
        target,
        duration: duration,
        curve: Motion.easeOut,
      );
      _followScroll = follow;
      unawaited(
        follow.whenComplete(() {
          if (identical(_followScroll, follow)) _followScroll = null;
        }),
      );
    }
  }

  Future<void> _moveToNext(
    int from,
    LibraryTrack track,
    RenderRepaintBoundary? artwork,
  ) async {
    final deck = widget.deck;
    final current = deck.index;
    if (_movingNext || current == from || deck.current == null) return;
    final to = from < current ? current : current + 1;
    final height = _prototype.currentContext?.size?.height;
    final initialScroll = _scroll.hasClients ? _scroll.offset : 0.0;
    final duration = Motion.duration(context, Motion.smooth);
    ui.Image? snapshot;
    if (from != to &&
        duration != Duration.zero &&
        artwork != null &&
        artwork.attached &&
        !artwork.debugNeedsPaint) {
      try {
        snapshot = artwork.toImageSync(
          pixelRatio: MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0),
        );
      } catch (_) {
        // A row without a painted layer can still move in the list.
      }
    }
    _movingNext = true;
    try {
      await deck.moveToNext(from, track);
      if (!mounted ||
          !identical(deck, widget.deck) ||
          to >= deck.tracks.length ||
          !identical(deck.tracks[to], track)) {
        return;
      }
      if (from == to || height == null || height <= 0 || !_scroll.hasClients) {
        _locateCurrent();
        return;
      }
      final position = _scroll.position;
      final viewport = position.viewportDimension;
      final currentTop = deck.index * height;
      final endTop = to * height;
      final bothVisible =
          currentTop >= initialScroll &&
          endTop + height <= initialScroll + viewport;
      final endScroll = bothVisible
          ? initialScroll
          : (currentTop - (viewport - height * 2) / 2).clamp(
              0.0,
              position.maxScrollExtent,
            );
      if (duration == Duration.zero) {
        if (endScroll != initialScroll) _scroll.jumpTo(endScroll);
        return;
      }
      final limit = math.max(0.0, viewport - height);
      setState(
        () => _flight = (
          from: from,
          to: to,
          height: height,
          startY: (from * height - initialScroll).clamp(0.0, limit),
          endY: (endTop - endScroll).clamp(0.0, limit),
          image: snapshot,
        ),
      );
      _reorder.duration = duration;
      await Future.wait([
        _reorder.forward(from: 0).orCancel,
        if (endScroll != initialScroll)
          _scroll.animateTo(
            endScroll,
            duration: duration,
            curve: Motion.easeOut,
          ),
      ]);
    } on TickerCanceled {
      // The queue can close with a move in progress.
    } finally {
      _movingNext = false;
      if (mounted && _flight != null) setState(() => _flight = null);
      snapshot?.dispose();
    }
  }

  /// Syncs cached queue-level aggregates in O(1) when [Deck.tracks] is
  /// unchanged, returning true only if queue contents or [PlayMode] changed so
  /// rapid track switches never rebuild [QueuePage] or [ReorderableListView].
  bool _syncFromDeck({bool force = false}) {
    final nextTracks = widget.deck.tracks;
    final nextMode = widget.deck.mode;
    final tracksChanged =
        force ||
        !identical(_tracks, nextTracks) ||
        _tracksLength != nextTracks.length;
    final modeChanged = force || _mode != nextMode;
    if (!tracksChanged && !modeChanged) return false;

    _mode = nextMode;
    if (tracksChanged) {
      _tracks = nextTracks;
      _tracksLength = nextTracks.length;
      _cachedTotalDuration = formatTotalDuration(nextTracks);
      final seen = <String, int>{};
      _cachedRowKeys = [
        for (final track in nextTracks)
          'q_${track.path}_${seen.update(track.path, (value) => value + 1, ifAbsent: () => 0)}',
      ];
    }
    return true;
  }

  GlobalKey _rowElement(String key) {
    // ReorderableListView rebuilds wrappers when their index changes. Reparent
    // the same row and artwork across those wrappers. The overlay uses a snapshot.
    if (_rowElements.length > 512) {
      _rowElements.removeWhere((_, element) => element.currentContext == null);
    }
    return _rowElements.putIfAbsent(key, GlobalKey.new);
  }

  @override
  Widget build(BuildContext context) {
    final deck = widget.deck;
    final wide = widget.wide;
    final lowHeight = widget.lowHeight;
    final p = context.palette;
    final width = MediaQuery.sizeOf(context).width;
    final veryNarrow = !wide && width < 620;
    final tracks = _tracks;
    final totalDur = _cachedTotalDuration;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      tr(context, '播放队列', 'Queue'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: wide
                            ? (lowHeight ? 23 : 26)
                            : (veryNarrow ? 19 : 21),
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.65,
                        color: p.ink,
                      ),
                    ),
                  ),
                  if (tracks.isNotEmpty)
                    Container(
                      margin: EdgeInsets.only(left: veryNarrow ? 6 : 10),
                      padding: EdgeInsets.symmetric(
                        horizontal: veryNarrow ? 7 : 10,
                        vertical: veryNarrow ? 3 : 4,
                      ),
                      decoration: BoxDecoration(
                        color: p.panelMuted,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: p.line),
                      ),
                      child: Text(
                        tr(
                          context,
                          '${tracks.length} 首',
                          '${tracks.length} tracks',
                        ),
                        style: TextStyle(
                          fontSize: veryNarrow ? 11 : 12,
                          fontWeight: FontWeight.w600,
                          color: p.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  if (wide && totalDur.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        tr(context, '总时长 $totalDur', 'Total time · $totalDur'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: p.subtle),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(width: veryNarrow ? 6 : 8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlayModeControl(
                  key: const ValueKey('queue-play-mode'),
                  mode: _mode,
                  above: false,
                  onSelected: (mode) =>
                      guard(context, () => deck.setMode(mode)),
                ),
                if (tracks.length > 1)
                  _QueueTool(
                    label: tr(
                      context,
                      '少播重复，重排待播歌曲',
                      'Fewer repeats · reorder upcoming tracks',
                    ),
                    icon: Icons.low_priority_rounded,
                    onPressed: () => guard(
                      context,
                      () => tidyUpcoming(context, widget.store),
                    ),
                  ),
                if (tracks.isNotEmpty)
                  _QueueTool(
                    label: tr(context, '清空队列', 'Clear queue'),
                    icon: Icons.delete_sweep_outlined,
                    onPressed: () => guard(context, () async {
                      await deck.clearQueue();
                      if (context.mounted) {
                        message(
                          context,
                          tr(context, '已清空播放队列', 'Queue cleared'),
                        );
                      }
                    }),
                  ),
                if (tracks.isNotEmpty && widget.onClose != null)
                  _QueueTool(
                    label: tr(context, '定位当前歌曲', 'Jump to current track'),
                    icon: Icons.my_location_rounded,
                    onPressed: _locateCurrent,
                  ),
                if (widget.onClose case final close?)
                  _QueueTool(
                    label: tr(context, '关闭播放队列', 'Close queue'),
                    icon: Icons.close_rounded,
                    onPressed: close,
                  ),
              ],
            ),
          ],
        ),
        SizedBox(height: wide ? (lowHeight ? 8 : 14) : (lowHeight ? 6 : 10)),
        _PassProgress(store: widget.store),
        if (wide && tracks.isNotEmpty) ...[
          const TrackTableColumns(reorderable: true, removable: true),
          Divider(height: 1, thickness: 1, color: p.line),
          const SizedBox(height: 4),
        ],
        Expanded(
          child: tracks.isEmpty
              ? _QueueEmptyCard()
              : _queueList(context, tracks, wide),
        ),
      ],
    );
  }

  Widget _queueList(
    BuildContext context,
    List<LibraryTrack> tracks,
    bool wide,
  ) {
    final flight = _flight;
    Widget row(int i) => _QueueTrackRowSlot(
      key: _rowElement(_cachedRowKeys[i]),
      index: i,
      track: tracks[i],
      trackCount: tracks.length,
      deck: widget.deck,
      store: widget.store,
      wide: wide,
      onPlayNext: (artwork) =>
          guard(context, () => _moveToNext(i, tracks[i], artwork)),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        ReorderableListView.builder(
          key: const ValueKey('play_queue_reorder_list'),
          padding: const EdgeInsets.only(bottom: 12),
          buildDefaultDragHandles: false,
          scrollController: _scroll,
          prototypeItem: TrackRowPrototype(key: _prototype, wide: wide),
          proxyDecorator: (child, index, animation) =>
              _queueDragProxy(context, child, animation),
          itemCount: tracks.length,
          onReorderItem: (oldIndex, newIndex) {
            if (_movingNext || oldIndex == newIndex) return;
            unawaited(
              guard(context, () => widget.deck.move(oldIndex, newIndex)),
            );
          },
          itemBuilder: (context, i) {
            final key = ValueKey(_cachedRowKeys[i]);
            // Only moving rows subscribe to the controller. The snapshot
            // has no semantics, so keep the real row in the accessibility
            // tree even when it is temporarily transparent.
            final lifted = flight?.to == i && flight?.image != null;
            var shift = 0.0;
            if (flight != null) {
              if (flight.from <= i && i < flight.to) {
                shift = 1;
              } else if (flight.to < i && i <= flight.from) {
                shift = -1;
              } else if (i == flight.to && !lifted) {
                shift = (flight.from - flight.to).toDouble();
              }
            }
            return SlideTransition(
              key: key,
              position: shift == 0
                  ? const AlwaysStoppedAnimation(Offset.zero)
                  : Tween<Offset>(begin: Offset(0, shift), end: Offset.zero)
                        .chain(CurveTween(curve: Motion.easeOut))
                        .animate(_reorder),
              child: IgnorePointer(
                ignoring: lifted,
                child: Opacity(
                  alwaysIncludeSemantics: true,
                  opacity: lifted ? 0 : 1,
                  child: row(i),
                ),
              ),
            );
          },
        ),
        if (flight != null && flight.to < tracks.length)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: flight.height,
            child: AnimatedBuilder(
              animation: _reorder,
              child: flight.image == null
                  ? null
                  : ExcludeSemantics(
                      child: IgnorePointer(
                        child: Material(
                          color: context.palette.panel,
                          borderRadius: BorderRadius.circular(13),
                          elevation: 4,
                          child: RawImage(
                            image: flight.image,
                            fit: BoxFit.fill,
                          ),
                        ),
                      ),
                    ),
              builder: (context, child) {
                final t = Motion.easeOut.transform(_reorder.value);
                return Transform.translate(
                  offset: Offset(
                    0,
                    flight.startY + (flight.endY - flight.startY) * t,
                  ),
                  child: Transform.scale(
                    key: const ValueKey('queue-next-flight'),
                    scale: 1 + .025 * math.sin(math.pi * _reorder.value),
                    child: child,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// Per-row state listener that isolates active/playing/favorite updates to the
/// 0–2 visible rows that actually changed on each track switch or toggle.
class _QueueTrackRowSlot extends StatefulWidget {
  const _QueueTrackRowSlot({
    required this.index,
    required this.track,
    required this.trackCount,
    required this.deck,
    required this.store,
    required this.wide,
    required this.onPlayNext,
    super.key,
  });

  final int index;
  final LibraryTrack track;
  final int trackCount;
  final Deck deck;
  final CollectionStore store;
  final bool wide;
  final ValueChanged<RenderRepaintBoundary?> onPlayNext;

  @override
  State<_QueueTrackRowSlot> createState() => _QueueTrackRowSlotState();
}

class _QueueTrackRowSlotState extends State<_QueueTrackRowSlot> {
  final _rowBoundary = GlobalKey();
  bool _active = false;
  bool _playing = false;
  bool _favorite = false;
  int _durationMs = 0;

  @override
  void initState() {
    super.initState();
    _syncState();
    widget.deck.addListener(_onChanged);
    widget.store.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(_QueueTrackRowSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deck != widget.deck) {
      oldWidget.deck.removeListener(_onChanged);
      widget.deck.addListener(_onChanged);
    }
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_onChanged);
      widget.store.addListener(_onChanged);
    }
    _syncState();
  }

  @override
  void dispose() {
    widget.deck.removeListener(_onChanged);
    widget.store.removeListener(_onChanged);
    super.dispose();
  }

  bool _syncState() {
    final nextActive = widget.index == widget.deck.index;
    final nextPlaying = nextActive && widget.deck.playing;
    final nextFavorite = widget.store.isFavorite(widget.track);
    final duration = nextActive ? widget.deck.duration.inMilliseconds : 0;
    final nextDuration = duration > 0 ? duration : widget.track.durationMs;
    if (nextActive == _active &&
        nextPlaying == _playing &&
        nextFavorite == _favorite &&
        nextDuration == _durationMs) {
      return false;
    }
    _active = nextActive;
    _playing = nextPlaying;
    _favorite = nextFavorite;
    _durationMs = nextDuration;
    return true;
  }

  void _onChanged() {
    if (_syncState()) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final deck = widget.deck;
    final store = widget.store;
    final i = widget.index;
    final item = widget.track;

    return RepaintBoundary(
      key: _rowBoundary,
      child: CollectionTrackRow(
        index: i,
        dragIndex: i,
        track: item,
        wide: widget.wide,
        active: _active,
        playing: _playing,
        position: deck.position,
        onTogglePlayback: () => guard(context, deck.toggle),
        favorite: _favorite,
        queueDurationMs: _durationMs,
        emphasizeCurrent: true,
        onTap: () => guard(context, () => deck.jump(i)),
        onToggleFavorite:
            item is TransientTrack && !store.canBookmarkTrack(item)
            ? null
            : () => guard(context, () => store.toggleFavorite(item)),
        onPlayNext: _active
            ? null
            : () {
                final box = _rowBoundary.currentContext?.findRenderObject();
                widget.onPlayNext(box is RenderRepaintBoundary ? box : null);
              },
        onAddToPlaylist: item is TransientTrack
            ? null
            : () => showAddToPlaylistDialog(context, store, item),
        onMoveUp: i > 0
            ? () => guard(context, () => deck.move(i, i - 1))
            : null,
        onMoveDown: i < widget.trackCount - 1
            ? () => guard(context, () => deck.move(i, i + 1))
            : null,
        removeLabel: tr(context, '移出队列', 'Remove from queue'),
        removeTooltip: tr(context, '移出队列', 'Remove from queue'),
        onRemove: () => guard(context, () => deck.removeAt(i)),
      ),
    );
  }
}

Widget _queueDragProxy(
  BuildContext context,
  Widget child,
  Animation<double> animation,
) {
  final p = context.palette;
  final reduced = Motion.reduced(context);
  return AnimatedBuilder(
    animation: animation,
    builder: (context, _) {
      final t = reduced ? 1.0 : Curves.easeOutCubic.transform(animation.value);
      return Transform.scale(
        scale: reduced ? 1.0 : 1.0 + 0.012 * t,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.accent.withValues(alpha: .42)),
              boxShadow: [
                BoxShadow(
                  color: p.shadow.withValues(alpha: p.isDark ? .55 : .22),
                  blurRadius: 18 * t,
                  offset: Offset(0, 8 * t),
                ),
              ],
            ),
            child: child,
          ),
        ),
      );
    },
  );
}

class _PassProgress extends StatelessWidget {
  const _PassProgress({required this.store});
  final CollectionStore store;

  @override
  Widget build(BuildContext context) {
    final deck = store.deck;
    return ListenableBuilder(
      listenable: Listenable.merge([deck, store]),
      builder: (context, _) {
        final run = store.currentPass;
        if (run == null) return const SizedBox.shrink();
        final p = context.palette;
        final at = (deck.index - run.start + 1).clamp(0, run.count);
        final n = run.count;
        String t(String zh, String en) => tr(context, zh, en);
        final title = run.finished
            ? t('这轮已结束', 'Round finished')
            : at == 0
            ? t('接下来 $n 首', '$n tracks up next')
            : t('本轮第 $at / $n 首', 'Track $at of $n');
        final changes = [
          if (run.folded > 0)
            t('已避开 ${run.folded} 首重复歌曲', '${run.folded} repeats avoided'),
          if (run.recent > 0 && run.recent < n)
            t(
              '近 7 天听过的 ${run.recent} 首排在后面',
              '${run.recent} recent tracks moved back',
            ),
          if (run.forgotten > 0)
            t('${run.forgotten} 首久未收听', '${run.forgotten} older listens'),
        ].join(' · ');
        final note = t(
          '仅参考 XL Sense 记录的有效收听。平台歌曲只看本次运行期间的记录。',
          'Uses qualifying XL Sense listens. Streaming track history is limited to this session.',
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Tooltip(
            message: [if (changes.isNotEmpty) changes, note].join('\n'),
            child: Column(
              key: const ValueKey('playlist-pass'),
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Icon(
                      run.finished
                          ? Icons.check_circle_outline_rounded
                          : Icons.shuffle_rounded,
                      size: 16,
                      color: p.accentInk,
                    ),
                    Flexible(
                      flex: 2,
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: p.accentInk,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (run.finished)
                      TextButton(
                        onPressed: () => guard(context, () async {
                          final ok = await RotationRequest(store)
                              .shuffleAgain(run);
                          if (!ok && context.mounted) {
                            message(
                              context,
                              t(
                                '队列已变化，请重新选歌',
                                'Queue changed. Select your tracks again.',
                              ),
                            );
                          }
                        }),
                        child: Text(t('重新洗牌', 'Shuffle again')),
                      )
                    else if (changes.isNotEmpty)
                      Flexible(
                        flex: 3,
                        child: Text(
                          changes,
                          style: TextStyle(fontSize: 12, color: p.muted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                TweenAnimationBuilder<double>(
                  duration: Motion.duration(context, Motion.normal),
                  curve: Motion.easeOut,
                  tween: Tween(end: at / n),
                  builder: (_, value, _) => LinearProgressIndicator(
                    value: value,
                    semanticsLabel: title,
                    minHeight: 3,
                    color: p.accent,
                    backgroundColor: p.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _QueueTool extends StatelessWidget {
  const _QueueTool({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(36),
      maximumSize: const Size.square(36),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Icon(icon, size: 19),
  );
}

class _QueueEmptyCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: SingleChildScrollView(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 26),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: p.line),
            boxShadow: [
              BoxShadow(
                color: p.shadow,
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: p.accentSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(playbackQueueIcon, size: 22, color: p.accentInk),
              ),
              const SizedBox(height: 16),
              Text(
                tr(context, '播放歌曲后，队列会显示在这里', 'Your queue is empty'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: p.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                tr(context, '点击任意本地歌曲即可建立播放队列', 'Play a song to start a queue'),
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
