part of 'lyrics_page.dart';

// The same metrics size real lines and the matching placeholder. Reserve
// the hover timestamp even before the lyrics arrive so both edges line up.
double _lyricAnchor(bool immersive) => immersive ? .45 : .38;
double _lyricTrailingInset(bool ultraCompact) => ultraCompact ? 4 : 10;

typedef _LyricRowMetrics = ({
  double primary,
  double annotation,
  double height,
  double annotationGap,
  double horizontal,
  double vertical,
  double margin,
  double timestamp,
  double scale,
});

_LyricRowMetrics _lyricRowMetrics({
  required bool immersive,
  required bool compact,
  required bool ultraCompact,
  required bool active,
}) {
  final (primary, annotation) = switch ((immersive, ultraCompact, compact)) {
    (true, true, _) => (18.0, 13.0),
    (true, false, true) => (21.0, 14.5),
    (true, false, false) => (29.0, 17.0),
    (false, true, _) => active ? (16.5, 12.5) : (14.0, 11.5),
    (false, false, true) => active ? (19.5, 14.0) : (15.5, 12.5),
    (false, false, false) => active ? (23.0, 15.5) : (17.5, 13.5),
  };
  return (
    primary: primary,
    annotation: annotation,
    height: immersive ? 1.32 : 1.38,
    annotationGap: ultraCompact ? 3.0 : 5.0,
    horizontal: immersive
        ? (compact ? 6.0 : 10.0)
        : ultraCompact
        ? 10.0
        : (compact ? 12.0 : 16.0),
    vertical: ultraCompact ? 7.0 : (compact ? 9.0 : 11.0),
    margin: ultraCompact ? 2.0 : (compact ? 3.0 : 4.0),
    timestamp: compact ? 0.0 : (immersive ? 42.0 : 54.0),
    scale: immersive && !active ? .84 : 1.0,
  );
}

/// High-performance, lazily rendered synchronized lyric stream.
///
/// Only rebuilds on a line change, independently of position tick rate.
/// Long lyric files
/// stay smooth via [ListView.builder], gentle center-following via
/// [RenderAbstractViewport.getOffsetToReveal], and zero global tickers.
class _LyricsStreamView extends StatefulWidget {
  const _LyricsStreamView({
    required this.controller,
    required this.track,
    required this.trackPalette,
    required this.display,
    required this.compact,
    required this.ultraCompact,
    required this.immersive,
  });

  final LyricsController controller;
  final LibraryTrack track;
  final TrackPalette trackPalette;
  final LyricsDisplay display;
  final bool compact;
  final bool ultraCompact;
  final bool immersive;

  @override
  State<_LyricsStreamView> createState() => _LyricsStreamViewState();
}

class _LyricsStreamViewState extends State<_LyricsStreamView> {
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};

  Object? _contentSignature;
  int _lastFollowedIndex = -2;
  Size? _viewportSize;
  double get _alignment => _lyricAnchor(widget.immersive);
  bool _userBrowsing = false;
  Timer? _resumeTimer;
  int _programmaticScrollDepth = 0;

  int _active = -1;
  int get _currentLine =>
      widget.controller.activeIndex(widget.controller.deck.position.value);

  void _onClock() {
    final index = _currentLine;
    if (index != _active) setState(() => _active = index);
  }

  @override
  void initState() {
    super.initState();
    _active = _currentLine;
    widget.controller.deck.position.addListener(_onClock);
  }

  @override
  void didUpdateWidget(_LyricsStreamView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller.deck != widget.controller.deck) {
      oldWidget.controller.deck.position.removeListener(_onClock);
      widget.controller.deck.position.addListener(_onClock);
    }
    if (oldWidget.display != widget.display) {
      _lastFollowedIndex = -2;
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

  Object _computeSignature() {
    final lines = widget.controller.lines;
    final selected = widget.controller.selected;
    return (
      widget.track.path,
      widget.controller.synced,
      widget.controller.readingRevision,
      lines.length,
      lines.isEmpty ? 0 : lines.first.timeMs,
      lines.isEmpty ? '' : lines.first.text,
      lines.isEmpty ? '' : lines.last.text,
      selected?.candidate.source,
      selected?.candidate.id,
    );
  }

  void _ensureSignatureSync() {
    final sig = _computeSignature();
    if (sig != _contentSignature) {
      _contentSignature = sig;
      _resumeTimer?.cancel();
      _userBrowsing = false;
      _lastFollowedIndex = -2;
      _lineKeys.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        if (_lastFollowedIndex < 0) {
          _performScroll(0.0, animate: false);
        }
      });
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
      final offset = viewport.getOffsetToReveal(target, _alignment).offset;
      final clamped = offset.clamp(0.0, position.maxScrollExtent);
      if ((clamped - position.pixels).abs() > 1.5) {
        _performScroll(clamped, animate: animate);
      }
      return;
    }

    // After a distant seek the lazy list hasn't built the requested row.
    // Re-estimate from the nearest mounted row and measured line heights.
    // A fixed per-line estimate drifts by pages on long, translated songs.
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
    final anchor = viewport.getOffsetToReveal(nearest, _alignment).offset;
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
        .animateTo(clamped, duration: Motion.surface, curve: Motion.emphasized)
        .whenComplete(() {
          if (_programmaticScrollDepth > 0) {
            _programmaticScrollDepth--;
          }
        });
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || !widget.controller.synced) return false;
    if (_programmaticScrollDepth > 0 &&
        notification is! UserScrollNotification) {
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
      } else if (notification is ScrollEndNotification ||
          (notification is UserScrollNotification &&
              notification.direction == ScrollDirection.idle)) {
        _resumeTimer?.cancel();
        _resumeTimer = Timer(const Duration(seconds: 5), _resumeFollow);
      }
    }
    return false;
  }

  void _resumeFollow() {
    _resumeTimer?.cancel();
    if (!mounted || !_userBrowsing) return;
    setState(() => _userBrowsing = false);
    final animate = !Motion.reduced(context);
    if (_active >= 0) {
      _centerOnIndex(_active, animate: animate);
    } else {
      _performScroll(0, animate: animate);
    }
  }

  double _topSpacerHeight(double viewportHeight) {
    if (!widget.controller.synced) {
      return widget.ultraCompact ? 26.0 : 32.0;
    }
    if (widget.immersive) return viewportHeight * _alignment;
    return (viewportHeight * 0.28).clamp(28.0, 150.0);
  }

  double _bottomSpacerHeight(double viewportHeight) {
    if (!widget.controller.synced) {
      return widget.ultraCompact ? 20.0 : 32.0;
    }
    if (widget.immersive) return viewportHeight * (1 - _alignment);
    return (viewportHeight * 0.42).clamp(36.0, 220.0);
  }

  void _seekToLine(LyricLine line) {
    if (!widget.controller.synced || line.timeMs < 0) return;
    _resumeTimer?.cancel();
    if (_userBrowsing) {
      setState(() => _userBrowsing = false);
    }
    _lastFollowedIndex = -2;
    unawaited(
      widget.controller.deck.seek(widget.controller.playbackTimeFor(line)),
    );
  }

  @override
  Widget build(BuildContext context) {
    _ensureSignatureSync();
    final p = context.palette;
    final controller = widget.controller;
    final lines = controller.lines;
    final synced = controller.synced;
    final reduced = Motion.reduced(context);

    return LayoutBuilder(
      builder: (context, box) {
        if (_viewportSize != box.biggest) {
          _viewportSize = box.biggest;
          _lastFollowedIndex = -2;
        }
        final viewportHeight = box.maxHeight;
        final tightFade = viewportHeight < 240;
        final topPad = _topSpacerHeight(viewportHeight);
        final bottomPad = _bottomSpacerHeight(viewportHeight);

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

        final showIntroBadge =
            synced &&
            activeIndex < 0 &&
            lines.isNotEmpty &&
            lines.first.timeMs > 0;

        return Stack(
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
                    ? const [0.0, 0.05, 0.93, 1.0]
                    : widget.immersive
                    ? const [0.0, .17, .81, 1.0]
                    : const [0.0, 0.09, 0.89, 1.0],
              ).createShader(rect),
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScrollNotification,
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context)
                      .copyWith(scrollbars: false),
                  child: ListView.builder(
                    controller: _scroll,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.only(
                      right: _lyricTrailingInset(widget.ultraCompact),
                    ),
                    itemCount: lines.length + 2,
                    itemBuilder: (context, itemIndex) {
                      if (itemIndex == 0) {
                        if (!synced) {
                          return Padding(
                            padding: EdgeInsets.fromLTRB(
                              widget.ultraCompact ? 10 : 14,
                              widget.ultraCompact ? 4 : 8,
                              widget.ultraCompact ? 10 : 14,
                              widget.ultraCompact ? 6 : 10,
                            ),
                            child: Text(
                              tr(
                                context,
                                '纯文本歌词 · 当前来源未提供时间轴',
                                'Plain text · No timestamps available',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: p.subtle,
                              ),
                            ),
                          );
                        }
                        return SizedBox(
                          height: topPad,
                          child: showIntroBadge
                              ? Align(
                                  alignment: Alignment.bottomLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      left: 14,
                                      bottom: 8,
                                    ),
                                    child: _IntroMarker(
                                      color: widget.immersive
                                          ? p.accent
                                          : widget.trackPalette.primary,
                                    ),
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
                      final int distance = activeIndex < 0
                          ? 1
                          : (lineIndex - activeIndex).abs();

                      return _LyricLineRow(
                        key: _keyForLine(lineIndex),
                        controller: controller,
                        line: line,
                        synced: synced,
                        isActive: isActive,
                        distance: distance,
                        trackPalette: widget.trackPalette,
                        compact: widget.compact,
                        ultraCompact: widget.ultraCompact,
                        immersive: widget.immersive,
                        onTap: synced && line.timeMs >= 0
                            ? () => _seekToLine(line)
                            : null,
                      );
                    },
                  ),
                ),
              ),
            ),
            Positioned(
              right: widget.ultraCompact ? 8 : 14,
              bottom: widget.ultraCompact ? 8 : 14,
              child: AnimatedSwitcher(
                duration: Motion.duration(context, Motion.normal),
                reverseDuration: Motion.duration(context, Motion.fast),
                switchInCurve: Motion.springSoft,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween(begin: .82, end: 1.0).animate(animation),
                    child: child,
                  ),
                ),
                child: synced && activeIndex >= 0 && _userBrowsing
                    ? DecoratedBox(
                        key: const ValueKey('lyric-recenter-pill'),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: p.shadow.withValues(
                                alpha: p.isDark ? .55 : .18,
                              ),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: IconButton(
                          tooltip: tr(context, '回到当前行', 'Jump to current line'),
                          icon: const Icon(Icons.my_location_rounded, size: 18),
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(40),
                            fixedSize: const Size.square(40),
                            shape: const CircleBorder(),
                            backgroundColor: p.panel,
                            foregroundColor: widget.immersive
                                ? p.accentInk
                                : widget.trackPalette.text,
                            side: BorderSide(color: p.lineStrong),
                          ),
                          onPressed: _resumeFollow,
                        ),
                      )
                    : const SizedBox.shrink(
                        key: ValueKey('lyric-recenter-off'),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _IntroMarker extends StatelessWidget {
  const _IntroMarker({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < 3; i++) ...[
          Container(
            width: 5.5,
            height: 5.5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.45 + i * 0.2),
            ),
          ),
          if (i < 2) const SizedBox(width: 5),
        ],
        const SizedBox(width: 8),
        Text(
          tr(context, '前奏', 'Intro'),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: p.subtle,
          ),
        ),
      ],
    );
  }
}

class _LyricLineRow extends StatefulWidget {
  const _LyricLineRow({
    required this.controller,
    required this.line,
    required this.synced,
    required this.isActive,
    required this.distance,
    required this.trackPalette,
    required this.compact,
    required this.ultraCompact,
    required this.immersive,
    required this.onTap,
    super.key,
  });

  final LyricsController controller;
  final LyricLine line;
  final bool synced;
  final bool isActive;
  final int distance;
  final TrackPalette trackPalette;
  final bool compact;
  final bool ultraCompact;
  final bool immersive;
  final VoidCallback? onTap;

  @override
  State<_LyricLineRow> createState() => _LyricLineRowState();
}

class _LyricLineRowState extends State<_LyricLineRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final line = widget.line;
    final text = line.text.trim();
    final translation = widget.controller.translationFor(line).trim();
    final romanization = widget.controller.romanizationFor(line).trim();
    final annotations = [
      if (translation.isNotEmpty) translation,
      if (romanization.isNotEmpty) romanization,
    ];
    final isInterlude = text.isEmpty && annotations.isEmpty;
    final active = widget.isActive;
    final clickable = widget.onTap != null;
    final immersive = widget.immersive;
    final duration = Motion.duration(context, Motion.normal);
    final activeColor = p.accent;
    final useWordLyric =
        active && widget.controller.showWords && line.words.isNotEmpty;
    final wordHighlight = p.accentInk;
    final wordBaseColor = p.ink.withValues(alpha: immersive ? .58 : .44);

    final double textOpacity;
    if (!widget.synced) {
      textOpacity = .88;
    } else if (active) {
      textOpacity = 1.0;
    } else if (widget.distance == 1) {
      textOpacity = p.isDark ? .64 : .70;
    } else if (widget.distance == 2) {
      textOpacity = p.isDark ? .44 : .52;
    } else {
      textOpacity = p.isDark ? .30 : .38;
    }

    final metrics = _lyricRowMetrics(
      immersive: immersive,
      compact: widget.compact,
      ultraCompact: widget.ultraCompact,
      active: active,
    );
    final rowScale = !immersive
        ? 1.0
        : active
        ? 1.0
        : !widget.synced
        ? .90
        : widget.distance == 1
        ? .87
        : .83;

    Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (text.isNotEmpty)
          AnimatedDefaultTextStyle(
            duration: duration,
            curve: Motion.emphasized,
            style: TextStyle(
              fontFamily: 'PingFang SC',
              fontFamilyFallback: musicFontFallback,
              fontSize: metrics.primary,
              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
              height: metrics.height,
              letterSpacing: immersive || active ? -.4 : -.15,
              color: p.ink,
            ),
            child: useWordLyric
                ? WordLyricText(
                    line: line,
                    deck: widget.controller.deck,
                    offsetMs: widget.controller.offsetMs,
                    highlight: wordHighlight,
                    baseColor: wordBaseColor,
                  )
                : Text(text),
          ),
        for (final annotation in annotations)
          Padding(
            padding: EdgeInsets.only(
              top: text.isEmpty ? 0 : metrics.annotationGap,
            ),
            child: AnimatedDefaultTextStyle(
              duration: duration,
              curve: Motion.emphasized,
              style: TextStyle(
                fontFamily: 'PingFang SC',
                fontFamilyFallback: musicFontFallback,
                fontSize: metrics.annotation,
                fontWeight: immersive || active
                    ? FontWeight.w500
                    : FontWeight.w400,
                height: 1.42,
                color: active ? p.muted : p.ink,
              ),
              child: Text(annotation),
            ),
          ),
      ],
    );
    if (immersive && !isInterlude) {
      content = AnimatedScale(
        duration: Motion.duration(
          context,
          active ? Motion.smooth : Motion.normal,
        ),
        curve: Motion.emphasized,
        alignment: Alignment.centerLeft,
        scale: rowScale,
        child: content,
      );
    }

    // Keep keyboard focus, playback and hover visually independent. The
    // pointer fill must disappear in the very frame a different row is hit.
    final hovering = clickable && _hovered;
    final focused = clickable && _focused;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: metrics.margin),
      child: Semantics(
        button: clickable,
        selected: active,
        label: isInterlude
            ? tr(context, '间奏', 'Interlude')
            : [text, ...annotations].join('，'),
        child: FocusableActionDetector(
          enabled: clickable,
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap?.call();
                return null;
              },
            ),
          },
          child: TactilePress(
            enabled: clickable,
            onTap: widget.onTap,
            hoverScale: 1,
            pressedScale: .99,
            onHoverChanged: (v) => setState(() => _hovered = v),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: metrics.horizontal,
                vertical: isInterlude
                    ? (widget.ultraCompact ? 6 : 9)
                    : metrics.vertical,
              ),
              decoration: BoxDecoration(
                color: hovering ? p.rowHover : Colors.transparent,
                borderRadius: BorderRadius.circular(
                  widget.ultraCompact ? 11 : 14,
                ),
                border: Border.all(
                  color: focused ? p.accent : Colors.transparent,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: AnimatedOpacity(
                      duration: duration,
                      curve: Motion.easeOut,
                      opacity: isInterlude ? (active ? .9 : .35) : textOpacity,
                      child: isInterlude
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (int i = 0; i < 3; i++) ...[
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: active ? activeColor : p.subtle,
                                    ),
                                  ),
                                  if (i < 2) const SizedBox(width: 6),
                                ],
                              ],
                            )
                          : content,
                    ),
                  ),
                  // Reserve the time slot so pointer movement cannot wrap
                  // a long line and push the next target away.
                  if (clickable && !widget.compact)
                    SizedBox(
                      width: metrics.timestamp,
                      child: hovering || focused
                          ? Align(
                              alignment: Alignment.centerRight,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  clockText(
                                    widget.controller.playbackTimeFor(line),
                                  ),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: p.muted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          : null,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
