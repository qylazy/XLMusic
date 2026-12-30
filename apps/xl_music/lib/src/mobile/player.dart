import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../app_language.dart';
import '../design.dart';
import '../desktop_lyrics.dart';
import '../lyrics_controller.dart';
import '../playback.dart';
import '../track_art.dart';
import 'lyrics_scroll.dart';
import 'neon.dart';
import 'player_controls.dart';
import 'player_lyrics.dart';
import 'player_route.dart';
import 'player_queue.dart';
import 'player_sheets.dart';

export 'player_controls.dart'
    show
        formatMobileTotalDuration,
        mobilePlayModeLabel,
        nextPlayMode,
        showMobilePlayModeSheet,
        showMobileVolumeSheet;
export 'player_queue.dart' show showMobileQueue;
export 'player_sheets.dart'
    show
        showMobileLyricCandidates,
        showMobileLyricSettings,
        showMobileLyricSources;

/// Full-screen Android now-playing experience delivered as a complete [Scaffold].
///
/// Designed specifically for one-handed mobile listening:
/// - Portrait: horizontal 2-stage pager (`封面 / Cover` ↔ `歌词 / Lyrics`) with
///   gesture coordination so scrubbing never fights paging and lyric scrolling
///   never triggers accidental pull-down dismissal.
/// - Landscape / wide viewports: balanced split stage showing artwork &
///   transport on the left and full synchronized lyrics on the right.
/// - Interactive pull-down-to-dismiss from the top handle/header (and Cover
///   stage) returning via `Navigator.pop`.
/// - External `ListenableBuilder` drives favorite state seamlessly without
///   resetting page, scroll, or gesture state.
class MobilePlayer extends StatefulWidget {
  const MobilePlayer({
    super.key,
    required this.controller,
    required this.desktopLyrics,
    required this.isFavorite,
    required this.favoriteBusy,
    required this.onToggleFavorite,
    this.favoriteSource,
    required this.onOverlaySettings,
    required this.onMore,
    required this.onAddMusic,
  });

  final LyricsController controller;
  final DesktopLyricsController desktopLyrics;
  final bool isFavorite;
  final bool favoriteBusy;
  final VoidCallback? onToggleFavorite;
  final String? favoriteSource;
  final VoidCallback onOverlaySettings;
  final VoidCallback onMore;
  final VoidCallback onAddMusic;

  @override
  State<MobilePlayer> createState() => _MobilePlayerState();
}

class _MobilePlayerState extends State<MobilePlayer> {
  final PageController _pageController = PageController();
  double _pullDistance = 0;
  bool _crossedDismissThreshold = false;
  double get _dismissThreshold =>
      math.min(112, MediaQuery.sizeOf(context).height * .18);

  int _pageIndex = 0;
  bool _scrubbing = false;
  bool _popping = false;
  bool _wasLandscape = false;
  String? _lastTrackPath;
  int _lastTrackIndex = 0;
  double _slideDirection = 1.0;

  Deck get _deck => widget.controller.deck;

  @override
  void initState() {
    super.initState();
    _syncTrackDirection();
    _deck.addListener(_onDeckDirection);
  }

  @override
  void didUpdateWidget(MobilePlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller.deck != widget.controller.deck) {
      oldWidget.controller.deck.removeListener(_onDeckDirection);
      _deck.addListener(_onDeckDirection);
      _syncTrackDirection();
    }
  }

  @override
  void dispose() {
    _deck.removeListener(_onDeckDirection);
    _pageController.dispose();
    super.dispose();
  }

  void _onDeckDirection() {
    _syncTrackDirection();
  }

  void _syncTrackDirection() {
    final path = _deck.current?.path;
    if (path != _lastTrackPath) {
      if (_lastTrackPath != null && _deck.tracks.isNotEmpty) {
        final next = _deck.index;
        final len = _deck.tracks.length;
        if (next == (_lastTrackIndex - 1 + len) % len &&
            next != (_lastTrackIndex + 1) % len) {
          _slideDirection = -1.0;
        } else {
          _slideDirection =
              next < _lastTrackIndex &&
                  !(_lastTrackIndex == len - 1 && next == 0)
              ? -1.0
              : 1.0;
        }
      }
      _lastTrackPath = path;
      _lastTrackIndex = _deck.index;
    }
  }

  void _switchPage(int index) {
    if (index == _pageIndex) return;
    NeonHaptics.trigger(NeonHapticKind.selection);
    setState(() => _pageIndex = index);
    if (!_pageController.hasClients) return;
    if (NeonMotion.reduced(context)) {
      _pageController.jumpToPage(index);
    } else {
      unawaited(
        _pageController.animateToPage(
          index,
          duration: NeonMotion.page,
          curve: NeonMotion.emphasized,
        ),
      );
    }
  }

  void _snapDismissBack([double velocity = 0]) {
    _pullDistance = 0;
    _crossedDismissThreshold = false;
    final route = ModalRoute.of(context);
    if (route is MobilePlayerRoute) {
      route.cancelPull(
        velocity: velocity / math.max(1, MediaQuery.sizeOf(context).height),
      );
    }
  }

  void _closePlayer() {
    if (_popping) return;
    _popping = true;
    final current = ModalRoute.of(context);
    Navigator.of(context).maybePop().then((didPop) {
      if (!mounted) return;
      _popping = false;
      if (!didPop || current?.isCurrent == true) _snapDismissBack();
    });
  }

  void _onDismissDragUpdate(DragUpdateDetails details) {
    if (_popping || _scrubbing) return;
    final route = ModalRoute.of(context);
    if (route is MobilePlayerRoute &&
        !route.reduced &&
        !NeonMotion.reduced(context)) {
      _pullDistance = route.pullBy(
        details.delta.dy,
        MediaQuery.sizeOf(context).height,
      );
    } else {
      // With motion reduced, keep the gesture without moving the stage.
      _pullDistance = math.max(0, _pullDistance + details.delta.dy);
    }
    if (_pullDistance >= _dismissThreshold && !_crossedDismissThreshold) {
      _crossedDismissThreshold = true;
      NeonHaptics.trigger(NeonHapticKind.selection);
    }
  }

  void _onDismissDragEnd(DragEndDetails details) {
    if (_popping || _pullDistance == 0) return;
    final velocity = details.primaryVelocity ?? 0.0;
    if (!_scrubbing &&
        (_pullDistance >= _dismissThreshold || velocity >= 680)) {
      if (!_crossedDismissThreshold) {
        NeonHaptics.trigger(NeonHapticKind.selection);
      }
      final route = ModalRoute.of(context);
      if (route is MobilePlayerRoute) {
        route.release(
          velocity / math.max(1, MediaQuery.sizeOf(context).height),
        );
      }
      _closePlayer();
      return;
    }
    _snapDismissBack(velocity);
  }

  void _onDismissDragCancel() {
    _snapDismissBack();
  }

  late final PlayerPull _lyricsPull = (
    update: _onDismissDragUpdate,
    end: _onDismissDragEnd,
    cancel: _onDismissDragCancel,
  );

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Scaffold(
      key: const ValueKey('mobile-player-scaffold'),
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false,
      body: Listener(
        // A vertical recognizer that already won the gesture arena may
        // deliver an end event for a cancelled pointer. A system interruption
        // must snap back even if the drag had crossed the dismissal threshold.
        onPointerCancel: (_) {
          if (_pullDistance > 0 && !_popping) _snapDismissBack();
        },
        child: ListenableBuilder(
          listenable: _deck,
          builder: (context, _) {
            final track = _deck.current;
            final trackPalette = track == null
                ? null
                : TrackPalette.of(
                    (track.album.isEmpty ? track.title : track.album).hashCode,
                    brightness: t.brightness,
                  );

            return Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: t.canvas),
                NeonAmbientBackdrop(
                  primary: trackPalette?.glow ?? t.accent,
                  secondary: trackPalette?.primary ?? t.accentSecondary,
                  intensity: t.isDark ? 0.24 : 0.11,
                ),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      final w = bounds.maxWidth;
                      final h = bounds.maxHeight;
                      final landscape =
                          (w > h && w >= 540) || (w >= 680 && h >= 320);
                      if (_wasLandscape && !landscape && _pageIndex > 0) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && _pageController.hasClients) {
                            _pageController.jumpToPage(_pageIndex);
                          }
                        });
                      }
                      _wasLandscape = landscape;
                      final compact = w < 360 || h < 600;

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildTopBar(
                            context,
                            track: track,
                            landscape: landscape,
                            compact: compact,
                          ),
                          Expanded(
                            child: track == null
                                ? _MobileEmptyPlayerStage(
                                    onAddMusic: widget.onAddMusic,
                                    onOpenSources: () => showMobileLyricSources(
                                      context,
                                      widget.controller,
                                    ),
                                    onOpenQueue: () =>
                                        showMobileQueue(context, _deck),
                                  )
                                : landscape
                                ? _buildLandscapeStage(
                                    context,
                                    track: track,
                                    trackPalette: trackPalette!,
                                    maxWidth: w,
                                    maxHeight: h - 56,
                                  )
                                : _buildPortraitPager(
                                    context,
                                    track: track,
                                    trackPalette: trackPalette!,
                                    compact: compact,
                                  ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context, {
    required LibraryTrack? track,
    required bool landscape,
    required bool compact,
  }) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;

    return GestureDetector(
      key: const ValueKey('mobile-player-drag-header'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: _onDismissDragUpdate,
      onVerticalDragEnd: _onDismissDragEnd,
      onVerticalDragCancel: _onDismissDragCancel,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          math.max(8, pad - 6),
          compact ? 4 : 6,
          math.max(8, pad - 6),
          compact ? 4 : 6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Subtle pull-down grabber pill
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(
                  color: t.subtle.withValues(alpha: .36),
                  borderRadius: BorderRadius.circular(NeonRadius.pill),
                ),
              ),
            ),
            Row(
              children: [
                // Collapse button
                Tooltip(
                  message: tr(context, '收起播放页', 'Collapse player'),
                  child: NeonPress(
                    key: const ValueKey('mobile-player-collapse'),
                    pressedScale: 0.90,
                    haptic: NeonHapticKind.selection,
                    borderRadius: BorderRadius.circular(22),
                    semanticsLabel: tr(context, '收起播放页', 'Collapse player'),
                    onTap: _closePlayer,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 28,
                        color: t.ink,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                // Center: Cover/Lyrics segmented pill (portrait) or Source badge (landscape)
                Expanded(
                  child: Center(
                    child: track == null
                        ? Text(
                            tr(context, '正在播放', 'Now playing'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: NeonTypography.labelLarge(t)
                                .copyWith(color: t.muted),
                          )
                        : landscape
                        ? MobileTrackSourcePill(track: track)
                        : _CoverLyricsPill(
                            pageController: _pageController,
                            selectedIndex: _pageIndex,
                            onSelect: _switchPage,
                          ),
                  ),
                ),
                const SizedBox(width: 4),
                // Overlay lyrics / Mini Island shortcut reflecting live DesktopLyricsController
                ListenableBuilder(
                  listenable: widget.desktopLyrics,
                  builder: (context, _) {
                    final a = widget.desktopLyrics.appearance;
                    final active =
                        widget.desktopLyrics.enabled && (a.desktop || a.island);
                    final tip = active
                        ? tr(
                            context,
                            '悬浮歌词与迷你岛（已开启）',
                            'Overlay lyrics & Mini Island (On)',
                          )
                        : tr(
                            context,
                            '悬浮歌词与迷你岛',
                            'Overlay lyrics & Mini Island',
                          );
                    return Tooltip(
                      message: tip,
                      child: NeonPress(
                        key: const ValueKey('mobile-player-overlay-button'),
                        pressedScale: 0.90,
                        haptic: NeonHapticKind.selection,
                        borderRadius: BorderRadius.circular(22),
                        semanticsLabel: tip,
                        selected: active,
                        onTap: widget.onOverlaySettings,
                        child: SizedBox.square(
                          dimension: 44,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Icon(
                                active
                                    ? Icons.subtitles_rounded
                                    : Icons.subtitles_outlined,
                                size: 22,
                                color: active ? t.accentInk : t.muted,
                              ),
                              if (active)
                                Positioned(
                                  top: 9,
                                  right: 9,
                                  child: Container(
                                    width: 6,
                                    height: 6,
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
                    );
                  },
                ),
                // More menu
                Tooltip(
                  message: tr(context, '更多操作', 'More options'),
                  child: NeonPress(
                    key: const ValueKey('mobile-player-more-button'),
                    pressedScale: 0.90,
                    haptic: NeonHapticKind.selection,
                    borderRadius: BorderRadius.circular(22),
                    semanticsLabel: tr(context, '更多操作', 'More options'),
                    onTap: widget.onMore,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Icon(
                        Icons.more_horiz_rounded,
                        size: 24,
                        color: t.ink,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPortraitPager(
    BuildContext context, {
    required LibraryTrack track,
    required TrackPalette trackPalette,
    required bool compact,
  }) {
    return PageView(
      key: const ValueKey('mobile-player-pager'),
      controller: _pageController,
      physics: _scrubbing
          ? const NeverScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      onPageChanged: (index) {
        if (index != _pageIndex) {
          setState(() => _pageIndex = index);
        }
      },
      children: [
        // Page 0: Cover & Transport Stage (supports pull-down to dismiss)
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragUpdate: _onDismissDragUpdate,
          onVerticalDragEnd: _onDismissDragEnd,
          onVerticalDragCancel: _onDismissDragCancel,
          child: _buildPortraitCoverPage(
            context,
            track: track,
            trackPalette: trackPalette,
            compact: compact,
          ),
        ),
        // Page 1: Immersive Full-Screen Synchronized Lyrics Stage
        _buildPortraitLyricsPage(
          context,
          track: track,
          trackPalette: trackPalette,
          compact: compact,
        ),
      ],
    );
  }

  Widget _buildPortraitCoverPage(
    BuildContext context, {
    required LibraryTrack track,
    required TrackPalette trackPalette,
    required bool compact,
  }) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final artist = track.artist.trim();
    final album = track.album.trim();
    final subtitle = [
      if (artist.isNotEmpty) artist,
      if (album.isNotEmpty && album != artist) album,
    ].join(' · ');

    return LayoutBuilder(
      builder: (context, box) {
        final availH = box.maxHeight;
        final ultraTight = availH < 490;
        final showSource = availH >= 430;
        final showMiniLyric = availH >= 460;
        final showBottomTools = availH >= 520;

        return Padding(
          padding: EdgeInsets.fromLTRB(pad, 4, pad, compact ? 10 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Responsive Artwork Stage taking priority on the cover screen
              Expanded(
                child: LayoutBuilder(
                  builder: (context, artBox) {
                    final avail = math.min(
                      artBox.maxWidth * 0.94,
                      artBox.maxHeight * 0.97,
                    );
                    if (avail < 44) return const SizedBox.shrink();
                    final side = avail.clamp(44.0, 368.0);
                    return Center(
                      child: MobileArtworkStage(
                        key: const ValueKey('mobile-artwork-stage'),
                        track: track,
                        palette: trackPalette,
                        playing: _deck.playing,
                        size: side,
                        slideDirection: _slideDirection,
                        onTap: () => _switchPage(1),
                      ),
                    );
                  },
                ),
              ),
              SizedBox(height: ultraTight ? 10 : 16),
              // Track title, subtitle & favorite heart
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                spacing: 12,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          track.title,
                          key: const ValueKey('mobile-player-title'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NeonTypography.titleLarge(
                            t,
                            compact: compact || ultraTight,
                          ),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
                            key: const ValueKey('mobile-player-subtitle'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: NeonTypography.bodySmall(t)
                                .copyWith(fontSize: compact ? 12.5 : 13.5),
                          ),
                        ],
                        if (showSource) ...[
                          const SizedBox(height: 4),
                          MobileTrackSourcePill(track: track),
                        ],
                      ],
                    ),
                  ),
                  MobileFavoriteButton(
                    key: const ValueKey('mobile-player-favorite'),
                    isFavorite: widget.isFavorite,
                    busy: widget.favoriteBusy,
                    source: widget.favoriteSource,
                    onPressed: widget.onToggleFavorite,
                    size: compact ? 42 : 46,
                    iconSize: compact ? 22 : 24,
                    framed: false,
                  ),
                ],
              ),
              if (showMiniLyric) ...[
                SizedBox(height: ultraTight ? 6 : 10),
                MobileMiniLyricPreview(
                  controller: widget.controller,
                  compact: ultraTight || compact,
                  onTapLyrics: () => _switchPage(1),
                  onOpenSources: () =>
                      showMobileLyricSources(context, widget.controller),
                ),
              ],
              SizedBox(height: ultraTight ? 6 : 10),
              // Progress scrubber
              MobilePlayerScrubber(
                deck: _deck,
                activeColor: t.accent,
                onScrubbingChanged: (active) {
                  if (_scrubbing != active && mounted) {
                    setState(() => _scrubbing = active);
                  }
                },
              ),
              SizedBox(height: ultraTight ? 4 : 8),
              // Main transport controls
              MobileTransportRow(
                deck: _deck,
                compact: compact || ultraTight,
                onQueue: () => showMobileQueue(context, _deck),
              ),
              if (showBottomTools) ...[
                const SizedBox(height: 6),
                _buildCoverUtilityRow(context),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildCoverUtilityRow(BuildContext context) {
    final t = context.neon;

    Widget utilIcon({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
      String? badge,
      bool active = false,
    }) {
      return Tooltip(
        message: tooltip,
        child: NeonPress(
          key: key,
          pressedScale: 0.90,
          haptic: NeonHapticKind.selection,
          borderRadius: BorderRadius.circular(NeonRadius.pill),
          semanticsLabel: tooltip,
          selected: active,
          onTap: onTap,
          child: Container(
            height: 36,
            padding: EdgeInsets.symmetric(horizontal: badge == null ? 10 : 12),
            decoration: active
                ? BoxDecoration(
                    color: t.accentSoft,
                    borderRadius: BorderRadius.circular(NeonRadius.pill),
                  )
                : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Icon(icon, size: 19, color: active ? t.accentInk : t.muted),
                if (badge != null)
                  Text(
                    badge,
                    style: NeonTypography.tabularCaption(t)
                        .copyWith(color: t.accentInk, fontSize: 11.5),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final offsetMs = widget.controller.offsetMs;
        final offsetBadge = offsetMs == 0
            ? null
            : '${offsetMs > 0 ? '+' : ''}${(offsetMs / 1000).toStringAsFixed(1)}s';
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 24,
          children: [
            utilIcon(
              key: const ValueKey('mobile-cover-lyric-settings'),
              icon: Icons.tune_rounded,
              tooltip: tr(context, '歌词设置与偏移', 'Lyrics & timing'),
              badge: offsetBadge,
              active: offsetMs != 0,
              onTap: () => showMobileLyricSettings(context, widget.controller),
            ),
            utilIcon(
              key: const ValueKey('mobile-cover-volume'),
              icon: _deck.volume <= 0
                  ? Icons.volume_off_outlined
                  : Icons.volume_up_outlined,
              tooltip: tr(context, '音量', 'Volume'),
              onTap: () => showMobileVolumeSheet(context, _deck),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPortraitLyricsPage(
    BuildContext context, {
    required LibraryTrack track,
    required TrackPalette trackPalette,
    required bool compact,
  }) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Compact mini track header preserving 72%+ screen height for lyrics
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 2, pad, 6),
          child: Row(
            spacing: 11,
            children: [
              NeonPress(
                key: const ValueKey('mobile-lyrics-mini-cover'),
                pressedScale: 0.94,
                haptic: NeonHapticKind.selection,
                borderRadius: NeonRadius.artworkSm,
                semanticsLabel: tr(context, '返回封面视图', 'Back to cover view'),
                onTap: () => _switchPage(0),
                child: TrackArt(
                  track: track,
                  size: 42,
                  prioritizeCover: true,
                  borderRadius: NeonRadius.artworkSm,
                  showBadge: false,
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _switchPage(0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodyLarge(t)
                            .copyWith(fontSize: 14.5),
                      ),
                      if (track.artist.trim().isNotEmpty)
                        Text(
                          track.artist.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NeonTypography.bodySmall(t)
                              .copyWith(fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ),
              MobileFavoriteButton(
                key: const ValueKey('mobile-lyrics-favorite'),
                isFavorite: widget.isFavorite,
                busy: widget.favoriteBusy,
                source: widget.favoriteSource,
                onPressed: widget.onToggleFavorite,
                size: 38,
                iconSize: 19,
                framed: false,
              ),
              NeonPlayPauseButton(
                playing: _deck.playing,
                size: 38,
                prominent: false,
                tooltip: _deck.playing
                    ? tr(context, '暂停', 'Pause')
                    : tr(context, '播放', 'Play'),
                onPressed: () => guard(context, _deck.toggle),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: t.hairline.withValues(alpha: .35)),
        Expanded(
          child: MobileLyricsStage(
            pull: _lyricsPull,
            controller: widget.controller,
            track: track,
            trackPalette: trackPalette,
            compact: compact,
            showQueueAction: true,
            onQueue: () => showMobileQueue(context, _deck),
            onOpenCandidates: () =>
                showMobileLyricCandidates(context, widget.controller),
            onOpenSources: () =>
                showMobileLyricSources(context, widget.controller),
            onOpenSettings: () =>
                showMobileLyricSettings(context, widget.controller),
          ),
        ),
      ],
    );
  }

  Widget _buildLandscapeStage(
    BuildContext context, {
    required LibraryTrack track,
    required TrackPalette trackPalette,
    required double maxWidth,
    required double maxHeight,
  }) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final low = maxHeight < 360;
    final tall = maxHeight >= 520;
    final leftWidth = (maxWidth * 0.44).clamp(240.0, 420.0);
    final maxArt = tall ? (leftWidth - pad * 1.7).clamp(220.0, 340.0) : 240.0;

    final leftColumn = Column(
      mainAxisSize: tall ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          fit: tall ? FlexFit.loose : FlexFit.tight,
          child: LayoutBuilder(
            builder: (context, artBox) {
              final avail = math.min(
                artBox.maxWidth * 0.90,
                artBox.maxHeight * 0.95,
              );
              if (avail < 44) return const SizedBox.shrink();
              final artSide = avail.clamp(44.0, maxArt);
              final stage = MobileArtworkStage(
                track: track,
                palette: trackPalette,
                playing: _deck.playing,
                size: artSide,
                slideDirection: _slideDirection,
                onPrevious: () => guard(context, () => _deck.step(-1)),
                onNext: () => guard(context, () => _deck.step(1)),
              );
              return tall
                  ? Align(heightFactor: 1.0, child: stage)
                  : Center(child: stage);
            },
          ),
        ),
        SizedBox(height: tall ? 22 : (low ? 6 : 10)),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    track.title,
                    key: const ValueKey('mobile-player-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.titleLarge(t, compact: !tall),
                  ),
                  if (track.artist.trim().isNotEmpty)
                    Text(
                      track.artist.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodySmall(t),
                    ),
                ],
              ),
            ),
            MobileFavoriteButton(
              isFavorite: widget.isFavorite,
              busy: widget.favoriteBusy,
              source: widget.favoriteSource,
              onPressed: widget.onToggleFavorite,
              size: tall ? 44 : 40,
              iconSize: tall ? 22 : 20,
            ),
          ],
        ),
        SizedBox(height: tall ? 10 : (low ? 2 : 6)),
        MobilePlayerScrubber(deck: _deck, activeColor: t.accent),
        SizedBox(height: tall ? 10 : (low ? 2 : 6)),
        MobileTransportRow(
          deck: _deck,
          compact: !tall,
          onQueue: () => showMobileQueue(context, _deck),
        ),
      ],
    );

    return Row(
      key: const ValueKey('mobile-player-landscape'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: leftWidth,
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, 4, pad * 0.7, low ? 8 : 14),
            child: tall ? Center(child: leftColumn) : leftColumn,
          ),
        ),
        VerticalDivider(width: 1, thickness: 0.8, color: t.hairline),
        Expanded(
          child: MobileLyricsStage(
            pull: _lyricsPull,
            controller: widget.controller,
            track: track,
            trackPalette: trackPalette,
            compact: low,
            onOpenCandidates: () =>
                showMobileLyricCandidates(context, widget.controller),
            onOpenSources: () =>
                showMobileLyricSources(context, widget.controller),
            onOpenSettings: () =>
                showMobileLyricSettings(context, widget.controller),
          ),
        ),
      ],
    );
  }
}

/// Continuously animated segmented switcher (`封面 / Cover` | `歌词 / Lyrics`)
/// driven directly by [PageController] so swipe progress tracks 1:1.
class _CoverLyricsPill extends StatelessWidget {
  const _CoverLyricsPill({
    required this.pageController,
    required this.selectedIndex,
    required this.onSelect,
  });

  final PageController pageController;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    const width = 132.0;
    const height = 32.0;
    const pad = 3.0;
    const thumbW = (width - pad * 2) / 2;

    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: t.surfaceMuted.withValues(alpha: t.isDark ? .62 : .78),
        borderRadius: BorderRadius.circular(NeonRadius.pill),
      ),
      child: AnimatedBuilder(
        animation: pageController,
        builder: (context, _) {
          final page =
              pageController.hasClients &&
                  pageController.position.hasContentDimensions
              ? (pageController.page ?? selectedIndex.toDouble()).clamp(
                  0.0,
                  1.0,
                )
              : selectedIndex.toDouble();
          final labels = [
            tr(context, '封面', 'Cover'),
            tr(context, '歌词', 'Lyrics'),
          ];

          return Stack(
            children: [
              Transform.translate(
                offset: Offset(page * thumbW, 0),
                child: Container(
                  width: thumbW,
                  height: height - pad * 2,
                  decoration: BoxDecoration(
                    color: t.surfaceElevated,
                    borderRadius: BorderRadius.circular(NeonRadius.pill),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < 2; i++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: selectedIndex == i,
                        label: labels[i],
                        child: GestureDetector(
                          key: ValueKey(
                            i == 0 ? 'mobile-tab-cover' : 'mobile-tab-lyrics',
                          ),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onSelect(i),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  labels[i],
                                  maxLines: 1,
                                  style: NeonTypography.labelSmall(t).copyWith(
                                    fontSize: 12,
                                    fontWeight:
                                        (i == 0 ? page < 0.5 : page >= 0.5)
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: Color.lerp(
                                      t.muted,
                                      t.ink,
                                      (1.0 - (page - i).abs()).clamp(0.0, 1.0),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MobileEmptyPlayerStage extends StatelessWidget {
  const _MobileEmptyPlayerStage({
    required this.onAddMusic,
    required this.onOpenSources,
    required this.onOpenQueue,
  });

  final VoidCallback onAddMusic;
  final VoidCallback onOpenSources;
  final VoidCallback onOpenQueue;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: pad + 10, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: t.surface,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: t.hairline),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.music_note_rounded,
                  size: 32,
                  color: t.accentInk,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                tr(context, '等待歌曲开始播放', 'Nothing playing yet'),
                textAlign: TextAlign.center,
                style: NeonTypography.titleLarge(t),
              ),
              const SizedBox(height: 20),
              NeonPillButton(
                key: const ValueKey('mobile-empty-add-music'),
                onPressed: onAddMusic,
                expanded: true,
                icon: Icons.add_rounded,
                label: tr(context, '添加音乐', 'Add music'),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 12,
                children: [
                  TextButton.icon(
                    key: const ValueKey('mobile-empty-sources'),
                    onPressed: onOpenSources,
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    label: Text(tr(context, '歌词源', 'Sources')),
                  ),
                  TextButton.icon(
                    key: const ValueKey('mobile-empty-queue'),
                    onPressed: onOpenQueue,
                    icon: const Icon(playbackQueueIcon, size: 17),
                    label: Text(tr(context, '队列', 'Queue')),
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
