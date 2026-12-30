import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import '../app_language.dart';
import '../design.dart';
import '../lyrics_controller.dart';
import '../word_lyric_text.dart';
import 'lyrics_scroll.dart';
import 'neon.dart';

/// Compact 2-line synchronized lyric preview displayed on the Cover stage.
///
/// Subscribes to playback position only to detect active line transitions —
/// zero per-frame rebuilds during steady playback.
class MobileMiniLyricPreview extends StatefulWidget {
  const MobileMiniLyricPreview({
    required this.controller,
    required this.onTapLyrics,
    required this.onOpenSources,
    this.compact = false,
    super.key,
  });

  final LyricsController controller;
  final VoidCallback onTapLyrics;
  final VoidCallback onOpenSources;
  final bool compact;

  @override
  State<MobileMiniLyricPreview> createState() => _MobileMiniLyricPreviewState();
}

class _MobileMiniLyricPreviewState extends State<MobileMiniLyricPreview> {
  int _activeIndex = -1;

  int get _currentLine =>
      widget.controller.activeIndex(widget.controller.deck.position.value);

  void _onClock() {
    final next = _currentLine;
    if (next != _activeIndex && mounted) {
      setState(() => _activeIndex = next);
    }
  }

  void _onController() {
    final next = _currentLine;
    if (mounted) {
      setState(() => _activeIndex = next);
    }
  }

  @override
  void initState() {
    super.initState();
    _activeIndex = _currentLine;
    widget.controller.addListener(_onController);
    widget.controller.deck.position.addListener(_onClock);
  }

  @override
  void didUpdateWidget(MobileMiniLyricPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      oldWidget.controller.deck.position.removeListener(_onClock);
      widget.controller.addListener(_onController);
      widget.controller.deck.position.addListener(_onClock);
    }
    _activeIndex = _currentLine;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    widget.controller.deck.position.removeListener(_onClock);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final c = widget.controller;
    final lines = c.lines;
    final sources = c.installedSources;
    final needsSources =
        lines.isEmpty &&
        !c.instrumental &&
        c.ready &&
        !c.busy &&
        !sources.any(c.enabled);

    String primary = '';
    String secondary = '';
    if (lines.isNotEmpty) {
      if (c.synced) {
        final idx = _activeIndex >= 0 && _activeIndex < lines.length
            ? _activeIndex
            : 0;
        final current = lines[idx];
        primary = current.text.trim();
        final trans = c.translationFor(current).trim();
        final reading = c.romanizationFor(current).trim();
        if (trans.isNotEmpty) {
          secondary = trans;
        } else if (reading.isNotEmpty) {
          secondary = reading;
        } else if (idx + 1 < lines.length) {
          secondary = lines[idx + 1].text.trim();
        }
        if (primary.isEmpty && secondary.isEmpty) {
          primary = tr(context, '· · ·', '· · ·');
        }
      } else {
        primary = lines.first.text.trim();
        if (lines.length > 1) {
          secondary = lines[1].text.trim();
        }
      }
    } else if (!c.ready || (c.busy && !c.instrumental)) {
      primary = tr(context, '匹配歌词…', 'Lyrics…');
    } else if (c.instrumental) {
      primary = tr(context, '纯音乐', 'Instrumental');
    } else if (needsSources) {
      primary = tr(context, '设置歌词源', 'Set up lyrics');
    } else {
      primary = tr(context, '暂无歌词', 'No lyrics');
    }

    final reduced = NeonMotion.reduced(context);
    final showSecondary = !widget.compact && secondary.isNotEmpty;

    return NeonPress(
      key: const ValueKey('mobile-mini-lyric-preview'),
      pressedScale: 0.985,
      haptic: NeonHapticKind.selection,
      borderRadius: BorderRadius.circular(NeonRadius.sm),
      semanticsLabel: tr(
        context,
        '打开全屏歌词：$primary',
        'Open full lyrics: $primary',
      ),
      onTap: needsSources ? widget.onOpenSources : widget.onTapLyrics,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 2,
          vertical: widget.compact ? 4 : 6,
        ),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: NeonMotion.resolve(context, NeonMotion.control),
                reverseDuration: NeonMotion.resolve(context, NeonMotion.tap),
                switchInCurve: NeonMotion.easeOut,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [...previous, ?current],
                ),
                transitionBuilder: (child, anim) {
                  if (reduced) return child;
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.16),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  );
                },
                child: Column(
                  key: ValueKey('$primary|$secondary'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      primary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodyMedium(t).copyWith(
                        fontSize: widget.compact ? 13 : 13.5,
                        fontWeight: lines.isNotEmpty
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: lines.isNotEmpty ? t.ink : t.subtle,
                        height: 1.32,
                      ),
                    ),
                    if (showSecondary) ...[
                      const SizedBox(height: 2),
                      Text(
                        secondary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(
                          t,
                        ).copyWith(fontSize: 12, color: t.subtle, height: 1.28),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (needsSources)
              Icon(Icons.tune_rounded, size: 16, color: t.subtle),
          ],
        ),
      ),
    );
  }
}

/// Full-screen / landscape synchronized lyric stage with:
/// - Word-by-word highlight ([WordLyricText]) + reading/pronunciation + translation
/// - Word-level & line-level tap-to-seek (`点词跳转`)
/// - Manual scroll browsing with center seek hairline & 4.5s auto-follow resume
/// - Bottom thumb-zone quick lyric toolbar (translation, reading, word-sync,
///   timing offset, candidates match, sources)
class MobileLyricsStage extends StatelessWidget {
  const MobileLyricsStage({
    required this.controller,
    required this.track,
    required this.trackPalette,
    required this.onOpenCandidates,
    required this.onOpenSources,
    required this.onOpenSettings,
    this.pull,
    this.onQueue,
    this.compact = false,
    this.showQueueAction = false,
    super.key,
  });

  final LyricsController controller;
  final LibraryTrack track;
  final TrackPalette trackPalette;
  final VoidCallback onOpenCandidates;
  final VoidCallback onOpenSources;
  final VoidCallback onOpenSettings;
  final PlayerPull? pull;
  final VoidCallback? onQueue;
  final bool compact;
  final bool showQueueAction;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final Widget body;
        if (controller.lines.isNotEmpty) {
          body = _MobileLyricsStreamView(
            pull: pull,
            controller: controller,
            track: track,
            trackPalette: trackPalette,
            compact: compact,
          );
        } else if (!controller.ready ||
            (controller.busy && !controller.instrumental)) {
          body = _MobileLyricPlaceholder(
            display: controller.display,
            compact: compact,
          );
        } else {
          body = _MobileLyricOutcome(
            controller: controller,
            onOpenCandidates: onOpenCandidates,
            onOpenSources: onOpenSources,
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: TweenAnimationBuilder<double>(
                key: ValueKey(body.runtimeType),
                tween: Tween(begin: 0, end: 1),
                duration: NeonMotion.resolve(context, NeonMotion.quick),
                curve: NeonMotion.easeOut,
                builder: (_, opacity, child) =>
                    Opacity(opacity: opacity, child: child),
                child: body,
              ),
            ),
            MobileLyricToolbar(
              controller: controller,
              compact: compact,
              onOpenCandidates: onOpenCandidates,
              onOpenSources: onOpenSources,
              onOpenSettings: onOpenSettings,
              onQueue: showQueueAction ? onQueue : null,
            ),
          ],
        );
      },
    );
  }
}

/// Thumb-zone horizontal lyric toolbar at the bottom of the lyrics stage.
class MobileLyricToolbar extends StatelessWidget {
  const MobileLyricToolbar({
    required this.controller,
    required this.onOpenCandidates,
    required this.onOpenSources,
    required this.onOpenSettings,
    this.onQueue,
    this.compact = false,
    super.key,
  });

  final LyricsController controller;
  final VoidCallback onOpenCandidates;
  final VoidCallback onOpenSources;
  final VoidCallback onOpenSettings;
  final VoidCallback? onQueue;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final display = controller.display;
    final offsetMs = controller.offsetMs;
    final offsetBadge = offsetMs == 0
        ? null
        : '${offsetMs > 0 ? '+' : ''}${(offsetMs / 1000).toStringAsFixed(1)}s';

    Widget action({
      required Key key,
      required String tooltip,
      required Widget child,
      required bool active,
      required VoidCallback? onTap,
      bool tabular = false,
    }) {
      return Tooltip(
        message: tooltip,
        child: NeonPress(
          key: key,
          enabled: onTap != null,
          pressedScale: 0.90,
          haptic: NeonHapticKind.selection,
          borderRadius: BorderRadius.circular(NeonRadius.pill),
          semanticsLabel: tooltip,
          selected: active,
          onTap: onTap,
          child: AnimatedContainer(
            duration: NeonMotion.resolve(context, NeonMotion.quick),
            curve: NeonMotion.easeOut,
            constraints: BoxConstraints(minWidth: compact ? 36 : 40),
            height: compact ? 34 : 38,
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? t.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(NeonRadius.pill),
            ),
            child: DefaultTextStyle(
              style: NeonTypography.labelSmall(t).copyWith(
                color: onTap == null
                    ? t.subtle.withValues(alpha: .5)
                    : active
                    ? t.accentInk
                    : t.muted,
                fontSize: compact ? 12 : 12.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                fontFeatures: tabular ? NeonTypography.tabular : null,
              ),
              child: IconTheme(
                data: IconThemeData(
                  size: compact ? 18 : 20,
                  color: onTap == null
                      ? t.subtle.withValues(alpha: .5)
                      : active
                      ? t.accentInk
                      : t.muted,
                ),
                child: child,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 8 : 14,
        compact ? 4 : 6,
        compact ? 8 : 14,
        compact ? 6 : 10,
      ),
      child: Center(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            spacing: compact ? 4 : 6,
            children: [
              action(
                key: const ValueKey('mobile-lyric-toggle-translation'),
                tooltip: display.translation
                    ? tr(context, '隐藏译文', 'Hide translation')
                    : tr(context, '显示译文', 'Show translation'),
                active: display.translation,
                onTap: controller.ready
                    ? () => guard(
                        context,
                        () => controller.setDisplay(
                          translation: !display.translation,
                        ),
                      )
                    : null,
                child: Text(tr(context, '译', 'Tr')),
              ),
              action(
                key: const ValueKey('mobile-lyric-toggle-reading'),
                tooltip: display.romanization
                    ? tr(context, '隐藏读音', 'Hide reading')
                    : tr(context, '显示读音', 'Show reading'),
                active: display.romanization,
                onTap: controller.ready
                    ? () => guard(
                        context,
                        () => controller.setDisplay(
                          romanization: !display.romanization,
                        ),
                      )
                    : null,
                child: Text(tr(context, '音', 'Rom')),
              ),
              if (controller.wordSynced)
                action(
                  key: const ValueKey('mobile-lyric-toggle-words'),
                  tooltip: display.words
                      ? tr(context, '切换为逐行歌词', 'Switch to line-by-line')
                      : tr(context, '开启逐词扫亮', 'Enable word-by-word sync'),
                  active: display.words,
                  onTap: controller.ready
                      ? () => guard(
                          context,
                          () => controller.setDisplay(words: !display.words),
                        )
                      : null,
                  child: Text(tr(context, '词', 'W')),
                ),
              action(
                key: const ValueKey('mobile-lyric-offset-button'),
                tooltip: tr(context, '歌词偏移与显示设置', 'Lyric timing & display'),
                active: offsetMs != 0,
                tabular: true,
                onTap: controller.ready ? onOpenSettings : null,
                child: offsetBadge == null
                    ? const Icon(Icons.timer_outlined)
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          const Icon(Icons.timer_outlined),
                          Text(offsetBadge),
                        ],
                      ),
              ),
              action(
                key: const ValueKey('mobile-lyric-match-button'),
                tooltip: tr(context, '歌词匹配', 'Match lyrics'),
                active: controller.manual,
                onTap: controller.ready ? onOpenCandidates : null,
                child: const Icon(Icons.search_rounded),
              ),
              action(
                key: const ValueKey('mobile-lyric-sources-button'),
                tooltip: tr(context, '歌词源', 'Lyrics sources'),
                active: false,
                onTap: onOpenSources,
                child: const Icon(Icons.tune_rounded),
              ),
              if (onQueue != null)
                action(
                  key: const ValueKey('mobile-lyric-queue-button'),
                  tooltip: tr(context, '播放队列', 'Playback queue'),
                  active: false,
                  onTap: onQueue,
                  child: const Icon(playbackQueueIcon),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileLyricsStreamView extends StatefulWidget {
  const _MobileLyricsStreamView({
    required this.controller,
    required this.track,
    required this.trackPalette,
    required this.compact,
    required this.pull,
  });

  final LyricsController controller;
  final LibraryTrack track;
  final TrackPalette trackPalette;
  final bool compact;
  final PlayerPull? pull;

  @override
  State<_MobileLyricsStreamView> createState() =>
      _MobileLyricsStreamViewState();
}

class _MobileLyricsStreamViewState extends State<_MobileLyricsStreamView> {
  static const double _anchor = 0.40;
  static const Duration _resumeDelay = Duration(milliseconds: 4500);

  late final _scroll = LyricsScrollController(() => widget.pull);
  final GlobalKey _viewportKey = GlobalKey();
  final Map<int, GlobalKey> _lineKeys = {};

  Object? _timelineSignature;
  Object? _layoutSignature;
  Size? _viewportSize;
  int _lastFollowedIndex = -2;
  int _active = -1;
  bool _userBrowsing = false;
  int? _browsingIndex;
  Timer? _resumeTimer;
  int _programmaticScrollDepth = 0;

  int get _currentLine =>
      widget.controller.activeIndex(widget.controller.deck.position.value);

  void _onClock() {
    final index = _currentLine;
    if (index != _active && mounted) {
      setState(() => _active = index);
    }
  }

  @override
  void initState() {
    super.initState();
    _active = _currentLine;
    widget.controller.deck.position.addListener(_onClock);
  }

  @override
  void didUpdateWidget(_MobileLyricsStreamView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller.deck != widget.controller.deck) {
      oldWidget.controller.deck.position.removeListener(_onClock);
      widget.controller.deck.position.addListener(_onClock);
    }
    _active = _currentLine;
  }

  @override
  void dispose() {
    widget.controller.deck.position.removeListener(_onClock);
    _resumeTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  GlobalKey _keyForLine(int lineIndex) {
    if (_lineKeys.length > 120) {
      _lineKeys.removeWhere(
        (idx, key) => idx != lineIndex && key.currentContext == null,
      );
    }
    return _lineKeys.putIfAbsent(lineIndex, GlobalKey.new);
  }

  Object _computeTimelineSignature() {
    final lines = widget.controller.lines;
    final selected = widget.controller.selected;
    return (
      widget.track.path,
      widget.controller.synced,
      lines.length,
      lines.isEmpty ? 0 : lines.first.timeMs,
      lines.isEmpty ? '' : lines.first.text,
      lines.isEmpty ? '' : lines.last.text,
      selected?.candidate.source,
      selected?.candidate.id,
    );
  }

  Object _computeLayoutSignature() => (
    widget.controller.display,
    widget.controller.readingRevision,
    widget.controller.offsetMs,
  );

  void _ensureSignatureSync() {
    final timelineSig = _computeTimelineSignature();
    if (timelineSig != _timelineSignature) {
      _timelineSignature = timelineSig;
      _layoutSignature = _computeLayoutSignature();
      _resumeTimer?.cancel();
      _userBrowsing = false;
      _browsingIndex = null;
      _lastFollowedIndex = -2;
      _lineKeys.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        if (_lastFollowedIndex < 0) {
          _performScroll(0.0, animate: false);
        }
      });
      return;
    }
    final layoutSig = _computeLayoutSignature();
    if (layoutSig != _layoutSignature) {
      _layoutSignature = layoutSig;
      _lastFollowedIndex = -2;
    }
  }

  void _scheduleCenterFollow({
    required int targetIndex,
    required bool animate,
    int remaining = 6,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          _userBrowsing ||
          _active != targetIndex) {
        return;
      }
      _centerOnIndex(targetIndex, animate: animate, remaining: remaining);
    });
  }

  void _centerOnIndex(
    int targetIndex, {
    required bool animate,
    int remaining = 6,
  }) {
    if (!_scroll.hasClients || targetIndex < 0) return;
    final target = _lineKeys[targetIndex]?.currentContext?.findRenderObject();
    final position = _scroll.position;
    if (target != null) {
      final viewport = RenderAbstractViewport.of(target);
      final offset = viewport.getOffsetToReveal(target, _anchor).offset;
      final clamped = offset.clamp(0.0, position.maxScrollExtent);
      if ((clamped - position.pixels).abs() > 1.5) {
        _performScroll(clamped, animate: animate);
      }
      return;
    }

    if (remaining == 0) return;
    RenderBox? nearest;
    var delta = 0;
    var count = 0;
    var height = 0.0;
    for (final entry in _lineKeys.entries) {
      final box = entry.value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final distance = targetIndex - entry.key;
      if (nearest == null || distance.abs() < delta.abs()) {
        nearest = box;
        delta = distance;
      }
      count++;
      height += box.size.height;
    }
    if (nearest == null) return;
    final viewport = RenderAbstractViewport.of(nearest);
    final anchor = viewport.getOffsetToReveal(nearest, _anchor).offset;
    final estimate = anchor + delta * (height / count);
    _performScroll(estimate, animate: false);
    _scheduleCenterFollow(
      targetIndex: targetIndex,
      animate: false,
      remaining: remaining - 1,
    );
  }

  void _performScroll(double offset, {required bool animate}) {
    if (!_scroll.hasClients) return;
    final clamped = offset.clamp(0.0, _scroll.position.maxScrollExtent);
    if (!animate) {
      _programmaticScrollDepth++;
      try {
        _scroll.jumpTo(clamped);
      } finally {
        _programmaticScrollDepth--;
      }
      return;
    }

    _programmaticScrollDepth++;
    _scroll
        .animateTo(
          clamped,
          duration: NeonMotion.sheet,
          curve: NeonMotion.emphasized,
        )
        .whenComplete(() {
          if (_programmaticScrollDepth > 0) _programmaticScrollDepth--;
        });
  }

  void _updateBrowsingCenter() {
    final vpBox = _viewportKey.currentContext?.findRenderObject();
    if (vpBox is! RenderBox || !vpBox.attached || !vpBox.hasSize) return;
    final vpTop = vpBox.localToGlobal(Offset.zero).dy;
    final anchorY = vpTop + vpBox.size.height * _anchor;

    int? bestIndex;
    var bestDistance = double.infinity;
    final lines = widget.controller.lines;
    for (final entry in _lineKeys.entries) {
      final idx = entry.key;
      if (idx < 0 || idx >= lines.length) continue;
      final box = entry.value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final centerY = box.localToGlobal(Offset(0, box.size.height / 2)).dy;
      final dist = (centerY - anchorY).abs();
      if (dist < bestDistance) {
        bestDistance = dist;
        bestIndex = idx;
      }
    }
    if (bestIndex != null && bestIndex != _browsingIndex) {
      setState(() => _browsingIndex = bestIndex);
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || !widget.controller.synced) return false;
    if (_programmaticScrollDepth > 0 &&
        notification is! UserScrollNotification) {
      return false;
    }
    // At the top, the first actual movement determines whether the user is
    // browsing lyrics or dragging the entire player down.
    if (notification is ScrollStartNotification &&
        widget.pull != null &&
        notification.metrics.pixels <= notification.metrics.minScrollExtent) {
      return false;
    }
    final isUserScroll =
        (notification is ScrollStartNotification &&
            notification.dragDetails != null) ||
        (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle) ||
        (notification is ScrollUpdateNotification &&
            (notification.scrollDelta ?? 0).abs() > 0.5 &&
            notification.dragDetails != null);
    if (isUserScroll && !_userBrowsing) {
      setState(() => _userBrowsing = true);
    }
    if (_userBrowsing) {
      if (notification is ScrollStartNotification ||
          notification is ScrollUpdateNotification) {
        _resumeTimer?.cancel();
        _updateBrowsingCenter();
      } else if (notification is ScrollEndNotification ||
          (notification is UserScrollNotification &&
              notification.direction == ScrollDirection.idle)) {
        _updateBrowsingCenter();
        _resumeTimer?.cancel();
        _resumeTimer = Timer(_resumeDelay, _resumeFollow);
      }
    }
    return false;
  }

  void _resumeFollow() {
    _resumeTimer?.cancel();
    if (!mounted || !_userBrowsing) return;
    setState(() {
      _userBrowsing = false;
      _browsingIndex = null;
    });
    final animate = !NeonMotion.reduced(context);
    if (_active >= 0) {
      _centerOnIndex(_active, animate: animate);
    } else {
      _performScroll(0, animate: animate);
    }
  }

  void _seekToTime(Duration target) {
    if (!widget.controller.synced) return;
    NeonHaptics.trigger(NeonHapticKind.selection);
    _resumeTimer?.cancel();
    if (_userBrowsing) {
      setState(() {
        _userBrowsing = false;
        _browsingIndex = null;
      });
    }
    _lastFollowedIndex = -2;
    unawaited(guard(context, () => widget.controller.deck.seek(target)));
  }

  @override
  Widget build(BuildContext context) {
    _ensureSignatureSync();
    final t = context.neon;
    final c = widget.controller;
    final lines = c.lines;
    final synced = c.synced;
    final reduced = NeonMotion.reduced(context);
    final pad = context.neonMetrics.pagePadding;

    return LayoutBuilder(
      builder: (context, box) {
        if (_viewportSize != box.biggest) {
          _viewportSize = box.biggest;
          _lastFollowedIndex = -2;
        }
        final vh = box.maxHeight;
        final tightFade = vh < 220;
        final topPad = synced ? vh * _anchor : 16.0;
        final bottomPad = synced ? vh * (1 - _anchor) : 24.0;
        final activeIndex = _active;

        if (synced && activeIndex != _lastFollowedIndex) {
          final hadPrevious = _lastFollowedIndex >= 0;
          _lastFollowedIndex = activeIndex;
          if (!_userBrowsing && activeIndex < 0 && hadPrevious) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _scroll.hasClients && _active < 0) {
                _performScroll(0, animate: false);
              }
            });
          }
          if (!_userBrowsing && activeIndex >= 0) {
            _scheduleCenterFollow(
              targetIndex: activeIndex,
              animate: hadPrevious && !reduced,
            );
          }
        }

        final showIntro =
            synced &&
            activeIndex < 0 &&
            lines.isNotEmpty &&
            lines.first.timeMs > 0;

        final browseIdx = _browsingIndex;
        final previewLine =
            synced &&
                _userBrowsing &&
                browseIdx != null &&
                browseIdx >= 0 &&
                browseIdx < lines.length
            ? lines[browseIdx]
            : null;

        return Stack(
          key: _viewportKey,
          children: [
            ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [
                  Colors.transparent,
                  Colors.black,
                  Colors.black,
                  Colors.transparent,
                ],
                stops: tightFade
                    ? const [0.0, 0.06, 0.92, 1.0]
                    : const [0.0, 0.14, 0.84, 1.0],
              ).createShader(rect),
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScrollNotification,
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context)
                      .copyWith(scrollbars: false),
                  child: ListView.builder(
                    key: const ValueKey('mobile-lyrics-list'),
                    controller: _scroll,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    itemCount: lines.length + 2,
                    itemBuilder: (context, itemIndex) {
                      if (itemIndex == 0) {
                        if (!synced) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 6, bottom: 12),
                            child: Text(
                              tr(context, '纯文本歌词', 'Plain text'),
                              style: NeonTypography.labelSmall(t)
                                  .copyWith(color: t.subtle),
                            ),
                          );
                        }
                        return SizedBox(
                          height: topPad,
                          child: showIntro
                              ? Align(
                                  alignment: Alignment.bottomLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: _MobileIntroDots(color: t.accent),
                                  ),
                                )
                              : null,
                        );
                      }
                      if (itemIndex == lines.length + 1) {
                        return SizedBox(height: bottomPad);
                      }
                      final lineIndex = itemIndex - 1;
                      final line = lines[lineIndex];
                      final isActive = synced && lineIndex == activeIndex;
                      final distance = activeIndex < 0
                          ? 1
                          : (lineIndex - activeIndex).abs();
                      final isBrowseTarget =
                          _userBrowsing && browseIdx == lineIndex;

                      return _MobileLyricLineTile(
                        key: _keyForLine(lineIndex),
                        controller: c,
                        line: line,
                        synced: synced,
                        isActive: isActive,
                        isBrowseTarget: isBrowseTarget,
                        distance: distance,
                        compact: widget.compact,
                        onSeekTime: synced && line.timeMs >= 0
                            ? _seekToTime
                            : null,
                      );
                    },
                  ),
                ),
              ),
            ),
            // Center seek hairline shown while user manually browses lyrics
            if (previewLine != null && previewLine.timeMs >= 0)
              Positioned(
                top: (vh * _anchor - 18).clamp(8.0, math.max(8.0, vh - 44)),
                left: 10,
                right: 10,
                child: _BrowseSeekGuide(
                  timeText: clockText(c.playbackTimeFor(previewLine)),
                  onSeek: () => _seekToTime(c.playbackTimeFor(previewLine)),
                ),
              ),
            // Floating "Back to current" pill while user is manually browsing
            Positioned(
              right: pad,
              bottom: 10,
              child: AnimatedSwitcher(
                duration: NeonMotion.resolve(context, NeonMotion.control),
                reverseDuration: NeonMotion.resolve(context, NeonMotion.quick),
                switchInCurve: NeonMotion.springSoft,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(
                    scale: Tween(begin: 0.85, end: 1.0).animate(anim),
                    child: child,
                  ),
                ),
                child: synced && activeIndex >= 0 && _userBrowsing
                    ? Tooltip(
                        key: const ValueKey('mobile-lyric-recenter-wrap'),
                        message: tr(context, '回到当前行', 'Back to current line'),
                        child: NeonPress(
                          key: const ValueKey('mobile-lyric-recenter'),
                          pressedScale: 0.92,
                          haptic: NeonHapticKind.selection,
                          borderRadius: BorderRadius.circular(NeonRadius.pill),
                          semanticsLabel: tr(
                            context,
                            '回到当前行',
                            'Back to current line',
                          ),
                          onTap: _resumeFollow,
                          child: NeonFrostedSurface(
                            borderRadius: BorderRadius.circular(
                              NeonRadius.pill,
                            ),
                            blurSigma: 16,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 5,
                              children: [
                                Icon(
                                  Icons.my_location_rounded,
                                  size: 15,
                                  color: t.accentInk,
                                ),
                                Text(
                                  tr(context, '当前句', 'Current'),
                                  style: NeonTypography.labelSmall(t).copyWith(
                                    color: t.accentInk,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(
                        key: ValueKey('mobile-lyric-recenter-off'),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BrowseSeekGuide extends StatelessWidget {
  const _BrowseSeekGuide({required this.timeText, required this.onSeek});

  final String timeText;
  final VoidCallback onSeek;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Row(
      children: [
        IgnorePointer(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: t.surfaceElevated.withValues(alpha: .92),
              borderRadius: BorderRadius.circular(NeonRadius.pill),
              border: Border.all(color: t.hairline),
            ),
            child: Text(
              timeText,
              style: NeonTypography.tabularCaption(t)
                  .copyWith(fontSize: 11, color: t.accentInk),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: IgnorePointer(
            child: Container(
              height: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    t.accent.withValues(alpha: .35),
                    t.accent.withValues(alpha: .10),
                    t.accent.withValues(alpha: .35),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: tr(context, '跳转到此处播放', 'Play from this line'),
          child: NeonPress(
            key: const ValueKey('mobile-lyric-guide-seek'),
            pressedScale: 0.90,
            haptic: NeonHapticKind.light,
            borderRadius: BorderRadius.circular(18),
            semanticsLabel: tr(
              context,
              '跳转到 $timeText 播放',
              'Seek to $timeText',
            ),
            onTap: onSeek,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: t.accent,
                boxShadow: [
                  BoxShadow(
                    color: t.accent.withValues(alpha: .35),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.play_arrow_rounded,
                size: 19,
                color: t.onAccent,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MobileIntroDots extends StatelessWidget {
  const _MobileIntroDots({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: tr(context, '前奏', 'Intro'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.45 + i * 0.22),
              ),
            ),
            if (i < 2) const SizedBox(width: 5),
          ],
        ],
      ),
    );
  }
}

/// Single synchronized lyric line supporting:
/// - Reading / pronunciation above primary text
/// - Word-by-word sweep via [WordLyricText] when active
/// - Translation below primary text
/// - Word-level tap-to-seek (`点词跳转`) via [RenderParagraph.getPositionForOffset]
class _MobileLyricLineTile extends StatefulWidget {
  const _MobileLyricLineTile({
    required this.controller,
    required this.line,
    required this.synced,
    required this.isActive,
    required this.isBrowseTarget,
    required this.distance,
    required this.compact,
    required this.onSeekTime,
    super.key,
  });

  final LyricsController controller;
  final LyricLine line;
  final bool synced;
  final bool isActive;
  final bool isBrowseTarget;
  final int distance;
  final bool compact;
  final ValueChanged<Duration>? onSeekTime;

  @override
  State<_MobileLyricLineTile> createState() => _MobileLyricLineTileState();
}

class _MobileLyricLineTileState extends State<_MobileLyricLineTile> {
  final GlobalKey _primaryKey = GlobalKey();
  bool _pressed = false;

  RenderParagraph? _findParagraph(RenderObject? root) {
    if (root == null) return null;
    if (root is RenderParagraph && root.attached && root.hasSize) {
      return root;
    }
    RenderParagraph? found;
    root.visitChildren((child) {
      found ??= _findParagraph(child);
    });
    return found;
  }

  Duration _resolveSeekTime(Offset? globalTapPosition) {
    final line = widget.line;
    final c = widget.controller;
    if (globalTapPosition == null || !c.showWords || line.words.isEmpty) {
      return c.playbackTimeFor(line);
    }
    final paragraph = _findParagraph(
      _primaryKey.currentContext?.findRenderObject(),
    );
    if (paragraph == null) return c.playbackTimeFor(line);
    final local = paragraph.globalToLocal(globalTapPosition);
    final bounds = (Offset.zero & paragraph.size).inflate(8);
    if (!bounds.contains(local)) {
      return c.playbackTimeFor(line);
    }
    final textPos = paragraph.getPositionForOffset(local);
    final offset = textPos.offset;
    var cursor = 0;
    for (final word in line.words) {
      final end = cursor + word.text.length;
      if (offset < end || identical(word, line.words.last)) {
        final ms = (word.startMs + c.offsetMs).clamp(0, 0x7fffffff);
        return Duration(milliseconds: ms);
      }
      cursor = end;
    }
    return c.playbackTimeFor(line);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final line = widget.line;
    final text = line.text.trim();
    final reading = widget.controller.romanizationFor(line).trim();
    final translation = widget.controller.translationFor(line).trim();
    final isInterlude = text.isEmpty && translation.isEmpty && reading.isEmpty;
    final active = widget.isActive;
    final clickable = widget.onSeekTime != null;
    final reduced = NeonMotion.reduced(context);
    final duration = NeonMotion.resolve(context, NeonMotion.control);

    final useWordLyric =
        active && widget.controller.showWords && line.words.isNotEmpty;
    final wordHighlight = t.accentInk;
    final wordBase = t.ink.withValues(alpha: t.isDark ? .48 : .38);

    final double opacity;
    if (!widget.synced) {
      opacity = 0.90;
    } else if (active || widget.isBrowseTarget) {
      opacity = 1.0;
    } else if (widget.distance == 1) {
      opacity = t.isDark ? 0.62 : 0.68;
    } else if (widget.distance == 2) {
      opacity = t.isDark ? 0.42 : 0.50;
    } else {
      opacity = t.isDark ? 0.28 : 0.36;
    }

    final scale = reduced || !widget.synced
        ? 1.0
        : active
        ? 1.0
        : widget.isBrowseTarget
        ? 0.97
        : widget.distance == 1
        ? 0.93
        : 0.90;

    final primaryStyle = NeonTypography.lyricPrimary(
      t,
      active: active || widget.isBrowseTarget,
      compact: widget.compact,
    ).copyWith(color: t.ink);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (reading.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(
              reading,
              style: NeonTypography.lyricReading(
                t,
                active: active,
                compact: widget.compact,
              ),
            ),
          ),
        if (text.isNotEmpty)
          KeyedSubtree(
            key: _primaryKey,
            child: AnimatedDefaultTextStyle(
              duration: duration,
              curve: NeonMotion.emphasized,
              style: primaryStyle,
              child: useWordLyric
                  ? WordLyricText(
                      line: line,
                      deck: widget.controller.deck,
                      offsetMs: widget.controller.offsetMs,
                      highlight: wordHighlight,
                      baseColor: wordBase,
                    )
                  : Text(text),
            ),
          ),
        if (translation.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: text.isEmpty ? 0 : 5),
            child: AnimatedDefaultTextStyle(
              duration: duration,
              curve: NeonMotion.emphasized,
              style: NeonTypography.lyricTranslation(
                t,
                active: active,
                compact: widget.compact,
              ),
              child: Text(translation),
            ),
          ),
      ],
    );

    final scaledContent = isInterlude
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++) ...[
                Container(
                  width: 6.5,
                  height: 6.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active ? t.accent : t.subtle,
                  ),
                ),
                if (i < 2) const SizedBox(width: 6),
              ],
            ],
          )
        : AnimatedScale(
            duration: NeonMotion.resolve(
              context,
              active ? NeonMotion.sheet : NeonMotion.control,
            ),
            curve: NeonMotion.emphasized,
            alignment: Alignment.centerLeft,
            scale: _pressed && !reduced ? scale * 0.98 : scale,
            child: content,
          );

    return Padding(
      padding: EdgeInsets.symmetric(vertical: widget.compact ? 4 : 6),
      child: Semantics(
        button: clickable,
        selected: active,
        label: isInterlude
            ? tr(context, '间奏', 'Interlude')
            : [
                if (text.isNotEmpty) text,
                if (translation.isNotEmpty) translation,
                if (reading.isNotEmpty) reading,
              ].join('，'),
        child: FocusableActionDetector(
          enabled: clickable,
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onSeekTime?.call(
                  widget.controller.playbackTimeFor(line),
                );
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: clickable
                ? (_) => setState(() => _pressed = true)
                : null,
            onTapCancel: clickable
                ? () => setState(() => _pressed = false)
                : null,
            onTapUp: clickable
                ? (details) {
                    setState(() => _pressed = false);
                    widget.onSeekTime!(
                      _resolveSeekTime(details.globalPosition),
                    );
                  }
                : null,
            child: AnimatedContainer(
              duration: NeonMotion.resolve(context, NeonMotion.tap),
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: isInterlude ? 8 : (widget.compact ? 8 : 10),
              ),
              decoration: BoxDecoration(
                color: _pressed
                    ? t.accent.withValues(alpha: t.isDark ? .14 : .10)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(NeonRadius.md),
              ),
              child: AnimatedOpacity(
                duration: duration,
                curve: NeonMotion.easeOut,
                opacity: isInterlude ? (active ? 0.92 : 0.35) : opacity,
                child: scaledContent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileLyricPlaceholder extends StatefulWidget {
  const _MobileLyricPlaceholder({required this.display, required this.compact});

  final LyricsDisplay display;
  final bool compact;

  @override
  State<_MobileLyricPlaceholder> createState() =>
      _MobileLyricPlaceholderState();
}

class _MobileLyricPlaceholderState extends State<_MobileLyricPlaceholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (NeonMotion.reduced(context)) {
      _sweep.stop();
      _sweep.value = 0.45;
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    return Semantics(
      liveRegion: true,
      label: tr(context, '正在匹配歌词', 'Matching lyrics'),
      child: RepaintBoundary(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: pad),
          child: CustomPaint(
            key: const ValueKey('mobile-lyric-placeholder'),
            size: Size.infinite,
            painter: _MobileLyricSkeletonPainter(
              phase: _sweep,
              tokens: t,
              compact: widget.compact,
              annotations:
                  (widget.display.translation ? 1 : 0) +
                  (widget.display.romanization ? 1 : 0),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileLyricSkeletonPainter extends CustomPainter {
  _MobileLyricSkeletonPainter({
    required this.phase,
    required this.tokens,
    required this.compact,
    required this.annotations,
  }) : super(repaint: phase);

  final Animation<double> phase;
  final NeonTokens tokens;
  final bool compact;
  final int annotations;

  static const _widths = [0.74, 0.56, 0.84, 0.62, 0.78, 0.48, 0.70];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final rowH = (compact ? 42.0 : 52.0) + annotations * 18.0;
    final focusY = size.height * 0.40;
    final rows = (size.height / rowH).ceil() + 1;
    final progress = Curves.easeInOut.transform(phase.value);
    final paint = Paint();

    for (var i = -rows; i <= rows; i++) {
      final y = focusY + i * rowH;
      if (y < -rowH || y > size.height + rowH) continue;
      final active = i == 0;
      final falloff = (1.0 - (i.abs() * 0.16)).clamp(0.15, 1.0);
      final w = size.width * _widths[i.abs() % _widths.length];
      final h = active ? (compact ? 16.0 : 20.0) : (compact ? 13.0 : 15.5);

      if (active) {
        final base = Color.lerp(
          tokens.ink,
          tokens.accent,
          0.55,
        )!.withValues(alpha: tokens.isDark ? 0.24 : 0.18);
        final shine = tokens.accent.withValues(
          alpha: tokens.isDark ? 0.64 : 0.52,
        );
        final band = w * 0.75;
        paint
          ..color = Colors.white
          ..shader =
              LinearGradient(
                colors: [base, shine, base],
                stops: const [0, 0.5, 1],
              ).createShader(
                Rect.fromLTWH((w + band) * progress - band, y, band, h),
              );
      } else {
        paint
          ..shader = null
          ..color = tokens.ink.withValues(
            alpha: (tokens.isDark ? 0.14 : 0.10) * falloff,
          );
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(8, y, w, h),
          Radius.circular(h * 0.45),
        ),
        paint,
      );
      if (annotations > 0) {
        paint
          ..shader = null
          ..color = tokens.ink.withValues(
            alpha: (tokens.isDark ? 0.09 : 0.07) * falloff,
          );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(8, y + h + 7, w * 0.62, 10),
            const Radius.circular(5),
          ),
          paint,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MobileLyricSkeletonPainter old) =>
      phase != old.phase ||
      tokens != old.tokens ||
      compact != old.compact ||
      annotations != old.annotations;
}

class _MobileLyricOutcome extends StatelessWidget {
  const _MobileLyricOutcome({
    required this.controller,
    required this.onOpenCandidates,
    required this.onOpenSources,
  });

  final LyricsController controller;
  final VoidCallback onOpenCandidates;
  final VoidCallback onOpenSources;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final sources = controller.installedSources;
    final count = controller.candidates.length;
    final needsSources =
        !controller.instrumental && !sources.any(controller.enabled);

    final (icon, title, cta) = switch (controller) {
      LyricsController(instrumental: true) => (
        Icons.piano_rounded,
        tr(context, '纯音乐', 'Instrumental'),
        tr(context, '搜歌词', 'Search'),
      ),
      _ when needsSources => (
        Icons.library_music_outlined,
        sources.isEmpty
            ? tr(context, '未安装歌词源', 'No lyrics sources')
            : tr(context, '未启用歌词源', 'Lyrics sources off'),
        tr(context, '管理歌词源', 'Sources'),
      ),
      _ when count > 0 => (
        Icons.lyrics_outlined,
        tr(
          context,
          '$count 个候选歌词',
          count == 1 ? '1 lyric match' : '$count lyric matches',
        ),
        tr(context, '选择歌词', 'Choose'),
      ),
      _ when controller.failures.isNotEmpty => (
        Icons.cloud_off_rounded,
        tr(context, '获取歌词失败', 'Lyrics unavailable'),
        tr(context, '手动搜索', 'Search'),
      ),
      _ => (
        Icons.music_note_rounded,
        tr(context, '暂无歌词', 'No lyrics'),
        tr(context, '手动搜索', 'Search'),
      ),
    };

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: t.subtle),
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: NeonTypography.titleMedium(t).copyWith(color: t.muted),
              ),
            ),
            const SizedBox(height: 16),
            NeonPillButton(
              key: const ValueKey('mobile-lyric-outcome-action'),
              tone: NeonButtonTone.tonal,
              compact: true,
              onPressed: needsSources ? onOpenSources : onOpenCandidates,
              icon: needsSources ? Icons.tune_rounded : Icons.search_rounded,
              label: cta,
            ),
          ],
        ),
      ),
    );
  }
}
