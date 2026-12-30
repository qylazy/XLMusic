import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../app_language.dart';
import '../design.dart';
import '../playback.dart';
import '../track_art.dart';
import '../transport.dart';
import 'neon.dart';
import 'player_controls.dart';

/// Opens the standalone mobile Playback Queue bottom sheet.
///
/// Supports O(1) track-list caching, isolated row updates, drag-to-reorder,
/// play-next insertion (`插播`), single-item removal, clear queue, locate
/// current track, and playback mode switching.
Future<void> showMobileQueue(BuildContext context, Deck deck) =>
    showNeonSheet<void>(
      context,
      maxHeightFraction: 0.88,
      builder: (_) => _MobileQueueSheet(deck: deck),
    );

class _MobileQueueSheet extends StatefulWidget {
  const _MobileQueueSheet({required this.deck});

  final Deck deck;

  @override
  State<_MobileQueueSheet> createState() => _MobileQueueSheetState();
}

class _MobileQueueSheetState extends State<_MobileQueueSheet> {
  double get _rowHeight {
    final scaler = MediaQuery.textScalerOf(context);
    // Match the virtual list extent and the locate-current calculation, even
    // on devices using non-linear text scaling.
    final textHeight = (scaler.scale(14.5) + scaler.scale(12)) * 1.42;
    return (textHeight + 24).clamp(68.0, double.infinity);
  }

  final ScrollController _scroll = ScrollController();
  List<LibraryTrack> _tracks = const [];
  int _tracksLength = 0;
  PlayMode _mode = PlayMode.sequential;
  List<String> _rowKeys = const [];
  final _measured = <String, int>{};

  @override
  void initState() {
    super.initState();
    _syncFromDeck(force: true);
    widget.deck.addListener(_onDeckChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _locateCurrent(animate: false);
    });
  }

  @override
  void didUpdateWidget(_MobileQueueSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deck != widget.deck) {
      oldWidget.deck.removeListener(_onDeckChanged);
      _measured.clear();
      _syncFromDeck(force: true);
      widget.deck.addListener(_onDeckChanged);
    }
  }

  @override
  void dispose() {
    widget.deck.removeListener(_onDeckChanged);
    _scroll.dispose();
    super.dispose();
  }

  bool _syncFromDeck({bool force = false}) {
    final nextTracks = widget.deck.tracks;
    final nextMode = widget.deck.mode;
    final tracksChanged =
        force ||
        !identical(_tracks, nextTracks) ||
        _tracksLength != nextTracks.length;
    final modeChanged = force || _mode != nextMode;
    // A plugin request may not have a duration until the decoder opens it.
    // Preserve the measured time across jumps and reorders in this sheet.
    final current = widget.deck.current;
    final length = widget.deck.duration.inMilliseconds;
    final learned =
        current != null &&
        current.durationMs <= 0 &&
        length > 0 &&
        _measured[current.path] != length;
    if (learned) _measured[current.path] = length;
    if (!tracksChanged && !modeChanged && !learned) return false;

    _mode = nextMode;
    if (tracksChanged) {
      _tracks = nextTracks;
      _tracksLength = nextTracks.length;
      final seen = <String, int>{};
      _rowKeys = [
        for (final track in nextTracks)
          'mq_${track.path}_${seen.update(track.path, (v) => v + 1, ifAbsent: () => 0)}',
      ];
      _measured.removeWhere((path, _) => !seen.containsKey(path));
    }
    return true;
  }

  void _onDeckChanged() {
    if (_syncFromDeck() && mounted) {
      setState(() {});
    }
  }

  void _locateCurrent({bool animate = true}) {
    if (!_scroll.hasClients || _tracks.isEmpty) return;
    final index = widget.deck.index;
    if (index < 0 || index >= _tracks.length) return;
    final position = _scroll.position;
    final targetTop = index * _rowHeight;
    final target = (targetTop - (position.viewportDimension - _rowHeight) / 2)
        .clamp(0.0, position.maxScrollExtent);
    if (!animate || NeonMotion.reduced(context)) {
      _scroll.jumpTo(target);
    } else {
      unawaited(
        _scroll.animateTo(
          target,
          duration: NeonMotion.page,
          curve: NeonMotion.easeOut,
        ),
      );
    }
  }

  Future<void> _confirmClearQueue() async {
    final deck = widget.deck;
    if (deck.tracks.isEmpty) return;
    if (deck.tracks.length > 1) {
      final ok = await showNeonConfirmSheet(
        context,
        title: tr(context, '清空播放队列？', 'Clear playback queue?'),
        message: tr(
          context,
          '移除全部 ${deck.tracks.length} 首并停止播放，不影响本地曲库。',
          'Remove all ${deck.tracks.length} tracks and stop playback.',
        ),
        icon: Icons.delete_sweep_outlined,
        destructive: true,
        cancelLabel: tr(context, '取消', 'Cancel'),
        confirmLabel: tr(context, '清空', 'Clear'),
      );
      if (!ok || !mounted) return;
    }
    await guard(context, deck.clearQueue);
    if (mounted) {
      showNeonToast(context, tr(context, '已清空播放队列', 'Queue cleared'));
    }
  }

  Future<void> _moveToNext(int index, LibraryTrack track) async {
    NeonHaptics.trigger(NeonHapticKind.light);
    await guard(context, () => widget.deck.moveToNext(index, track));
    if (mounted) {
      showNeonToast(
        context,
        tr(context, '已排到下一首播放', 'Moved to play next'),
        duration: const Duration(milliseconds: 1600),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final deck = widget.deck;
    final tracks = _tracks;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final totalDur = formatMobileTotalDuration(
      context,
      tracks,
      measured: _measured,
    );
    final subtitleParts = [
      if (tracks.isNotEmpty)
        tr(
          context,
          '${tracks.length} 首歌曲',
          englishCount(tracks.length, 'track'),
        ),
      if (totalDur.isNotEmpty) totalDur,
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonSheetHeader(
          title: tr(context, '播放队列', 'Playback queue'),
          subtitle: subtitleParts.isEmpty ? null : subtitleParts.join(' · '),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (tracks.isNotEmpty)
                IconButton(
                  key: const ValueKey('mobile-queue-locate'),
                  tooltip: tr(context, '定位当前歌曲', 'Jump to current track'),
                  onPressed: () {
                    NeonHaptics.trigger(NeonHapticKind.selection);
                    _locateCurrent();
                  },
                  icon: Icon(
                    Icons.my_location_rounded,
                    size: 20,
                    color: t.muted,
                  ),
                ),
              if (tracks.isNotEmpty)
                IconButton(
                  key: const ValueKey('mobile-queue-clear'),
                  tooltip: tr(context, '清空队列', 'Clear queue'),
                  onPressed: () => unawaited(_confirmClearQueue()),
                  icon: Icon(
                    Icons.delete_sweep_outlined,
                    size: 21,
                    color: t.muted,
                  ),
                ),
              IconButton(
                tooltip: tr(context, '关闭', 'Close'),
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: t.muted),
              ),
            ],
          ),
        ),
        // Compact play mode selector
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 6),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: NeonPress(
              key: const ValueKey('mobile-queue-mode-chip'),
              pressedScale: 0.94,
              haptic: NeonHapticKind.selection,
              borderRadius: BorderRadius.circular(NeonRadius.pill),
              semanticsLabel: mobilePlayModeLabel(context, _mode),
              onTap: () => unawaited(showMobilePlayModeSheet(context, deck)),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _mode != PlayMode.sequential
                      ? t.accentSoft
                      : t.surfaceMuted,
                  borderRadius: BorderRadius.circular(NeonRadius.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    Icon(
                      playModeIcon(_mode),
                      size: 16,
                      color: _mode != PlayMode.sequential
                          ? t.accentInk
                          : t.muted,
                    ),
                    Text(
                      mobilePlayModeLabel(context, _mode),
                      style: NeonTypography.labelSmall(t).copyWith(
                        color: _mode != PlayMode.sequential
                            ? t.accentInk
                            : t.ink,
                      ),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: t.subtle,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Flexible(
          child: tracks.isEmpty
              ? Padding(
                  padding: EdgeInsets.fromLTRB(pad, 24, pad, 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 10,
                    children: [
                      Icon(playbackQueueIcon, size: 28, color: t.subtle),
                      Text(
                        tr(context, '播放队列为空', 'Queue is empty'),
                        style: NeonTypography.bodyLarge(t)
                            .copyWith(color: t.muted),
                      ),
                    ],
                  ),
                )
              : ReorderableListView.builder(
                  key: const ValueKey('mobile-queue-list'),
                  scrollController: _scroll,
                  buildDefaultDragHandles: false,
                  padding: EdgeInsets.fromLTRB(pad - 4, 2, pad - 4, 16),
                  itemExtent: _rowHeight,
                  proxyDecorator: (child, index, animation) =>
                      _mobileQueueDragProxy(context, child, animation),
                  itemCount: tracks.length,
                  onReorderStart: (_) =>
                      NeonHaptics.trigger(NeonHapticKind.medium),
                  onReorderItem: (oldIndex, newIndex) {
                    if (oldIndex == newIndex) return;
                    unawaited(
                      guard(context, () => deck.move(oldIndex, newIndex)),
                    );
                  },
                  itemBuilder: (context, i) => _MobileQueueRowSlot(
                    key: ValueKey(_rowKeys[i]),
                    index: i,
                    track: tracks[i],
                    measuredDuration: _measured[tracks[i].path],
                    deck: deck,
                    onPlayNext: () => unawaited(_moveToNext(i, tracks[i])),
                    onRemove: () {
                      if (i >= deck.tracks.length ||
                          deck.tracks[i] != tracks[i]) {
                        return;
                      }
                      NeonHaptics.trigger(NeonHapticKind.selection);
                      unawaited(guard(context, () => deck.removeAt(i)));
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

/// Isolated row listener so rapid track switching only rebuilds the 0–2
/// visible rows whose active/playing/pending status actually changed.
class _MobileQueueRowSlot extends StatefulWidget {
  const _MobileQueueRowSlot({
    required this.index,
    required this.track,
    required this.measuredDuration,
    required this.deck,
    required this.onPlayNext,
    required this.onRemove,
    super.key,
  });

  final int index;
  final LibraryTrack track;
  final int? measuredDuration;
  final Deck deck;
  final VoidCallback onPlayNext;
  final VoidCallback onRemove;

  @override
  State<_MobileQueueRowSlot> createState() => _MobileQueueRowSlotState();
}

class _MobileQueueRowSlotState extends State<_MobileQueueRowSlot> {
  bool _active = false;
  bool _playing = false;
  bool _isPinnedNext = false;
  int _durationMs = 0;

  @override
  void initState() {
    super.initState();
    _syncState();
    widget.deck.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(_MobileQueueRowSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deck != widget.deck) {
      oldWidget.deck.removeListener(_onChanged);
      widget.deck.addListener(_onChanged);
    }
    _syncState();
  }

  @override
  void dispose() {
    widget.deck.removeListener(_onChanged);
    super.dispose();
  }

  bool _syncState() {
    final deck = widget.deck;
    final nextActive = widget.index == deck.index;
    final nextPlaying = nextActive && deck.playing;
    final nextPinned =
        !nextActive && deck.pendingPositions.contains(widget.index);
    final deckDur = nextActive ? deck.duration.inMilliseconds : 0;
    final nextDuration = deckDur > 0
        ? deckDur
        : widget.measuredDuration ?? widget.track.durationMs;
    if (nextActive == _active &&
        nextPlaying == _playing &&
        nextPinned == _isPinnedNext &&
        nextDuration == _durationMs) {
      return false;
    }
    _active = nextActive;
    _playing = nextPlaying;
    _isPinnedNext = nextPinned;
    _durationMs = nextDuration;
    return true;
  }

  void _onChanged() {
    if (_syncState() && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final track = widget.track;
    final artist = track.artist.trim().isEmpty
        ? tr(context, '未知艺术家', 'Unknown artist')
        : track.artist.trim();
    final durText = _durationMs > 0
        ? clockText(Duration(milliseconds: _durationMs))
        : '';
    final metrics = context.neonMetrics;
    final compact = metrics.isCompact || metrics.isLargeText;
    final coverSize = compact ? 36.0 : 46.0;
    final subtitle = [
      if (compact && _isPinnedNext) tr(context, '插播', 'Next'),
      artist,
      if (durText.isNotEmpty) durText,
    ].join(' · ');

    final row = RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Material(
          color: _active ? t.activeRowFill : Colors.transparent,
          borderRadius: NeonRadius.control,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              NeonHaptics.trigger(NeonHapticKind.selection);
              unawaited(
                guard(
                  context,
                  _active
                      ? widget.deck.toggle
                      : () => widget.deck.jump(widget.index),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
              child: Row(
                spacing: compact ? 4 : 10,
                children: [
                  // Cover art + live EQ bars when active
                  SizedBox.square(
                    dimension: coverSize,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        TrackArt(
                          track: track,
                          size: coverSize,
                          borderRadius: NeonRadius.artworkSm,
                          showBadge: false,
                        ),
                        if (_active)
                          ClipRRect(
                            borderRadius: NeonRadius.artworkSm,
                            child: ColoredBox(
                              color: Colors.black.withValues(alpha: .42),
                              child: Center(
                                child: NeonEqBars(
                                  playing: _playing,
                                  position: widget.deck.position,
                                  color: Colors.white,
                                  size: 16,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Title & Artist
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          spacing: 6,
                          children: [
                            Expanded(
                              child: Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NeonTypography.bodyLarge(t).copyWith(
                                  fontSize: 14.5,
                                  color: _active ? t.accentInk : t.ink,
                                ),
                              ),
                            ),
                            if (_isPinnedNext && !compact)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: t.accentSoft,
                                  borderRadius: BorderRadius.circular(
                                    NeonRadius.xs,
                                  ),
                                ),
                                child: Text(
                                  tr(context, '插播', 'Next'),
                                  style: NeonTypography.labelSmall(
                                    t,
                                  ).copyWith(color: t.accentInk, fontSize: 10),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NeonTypography.bodySmall(t).copyWith(
                            fontSize: 12,
                            fontFeatures: NeonTypography.tabular,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Play next (插播)
                  if (!_active)
                    IconButton(
                      key: ValueKey('mobile-queue-next-${widget.index}'),
                      tooltip: tr(context, '下一首播放', 'Play next'),
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onPlayNext,
                      icon: Icon(
                        Icons.playlist_play_rounded,
                        size: 20,
                        color: t.muted,
                      ),
                    ),
                  // Remove from queue
                  IconButton(
                    key: ValueKey('mobile-queue-remove-${widget.index}'),
                    tooltip: tr(context, '移出队列', 'Remove from queue'),
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onRemove,
                    icon: Icon(Icons.close_rounded, size: 18, color: t.subtle),
                  ),
                  // Dedicated drag handle to prevent gesture conflicts
                  ReorderableDragStartListener(
                    index: widget.index,
                    child: Semantics(
                      label: tr(context, '拖动调整顺序', 'Drag to reorder'),
                      child: SizedBox(
                        width: 34,
                        height: 44,
                        child: Center(
                          child: Icon(
                            Icons.drag_handle_rounded,
                            size: 20,
                            color: t.subtle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return NeonSwipeActionTile(
      startActionLabel: tr(context, '插播', 'Next'),
      onStartAction: _active ? null : widget.onPlayNext,
      endActionIcon: Icons.playlist_remove_rounded,
      endActionLabel: tr(context, '移出', 'Remove'),
      onEndAction: widget.onRemove,
      child: row,
    );
  }
}

Widget _mobileQueueDragProxy(
  BuildContext context,
  Widget child,
  Animation<double> animation,
) {
  final t = context.neon;
  final reduced = NeonMotion.reduced(context);
  return AnimatedBuilder(
    animation: animation,
    builder: (context, _) {
      final v = reduced ? 1.0 : Curves.easeOutCubic.transform(animation.value);
      return Transform.scale(
        scale: reduced ? 1.0 : 1.0 + 0.016 * v,
        child: Material(
          color: Colors.transparent,
          borderRadius: NeonRadius.control,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.surfaceElevated,
              borderRadius: NeonRadius.control,
              border: Border.all(color: t.accent.withValues(alpha: .46)),
              boxShadow: [
                BoxShadow(
                  color: t.shadow.withValues(alpha: t.isDark ? .60 : .22),
                  blurRadius: 18 * v,
                  offset: Offset(0, 8 * v),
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
