part of 'lyrics_page.dart';

/// Keep the title aligned with the sleeve, leaving space for the record even
/// when paused. Only the disc moves when playback changes.
class _AlbumStage extends StatelessWidget {
  const _AlbumStage({
    required this.track,
    required this.playing,
    required this.palette,
    required this.position,
    required this.compact,
    required this.metadata,
  });

  final LibraryTrack track;
  final bool playing;
  final TrackPalette palette;
  final ValueNotifier<Duration> position;
  final bool compact;
  final Widget metadata;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        // Reserve the record's full travel before measuring the artwork. The
        // flexible slot lets large system text take space from the artwork.
        final side = math.min(
          box.maxWidth / AlbumSleeve.widthFactor,
          box.maxHeight * .68,
        );
        return Center(
          child: SizedBox(
            width: side * AlbumSleeve.widthFactor,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: AnimatedSwitcher(
                      duration: Motion.duration(context, Motion.normal),
                      reverseDuration: Motion.duration(context, Motion.fast),
                      switchInCurve: Motion.easeOut,
                      switchOutCurve: Motion.easeOut.flipped,
                      transitionBuilder: sleeveTransition,
                      child: AlbumSleeve(
                        key: ValueKey(track.path),
                        track: track,
                        palette: palette,
                        position: position,
                        side: side,
                        playing: playing,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: compact ? 16 : 24),
                SizedBox(width: compact ? side * 1.18 : side, child: metadata),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Keep the physical sleeve and its record together when a new track arrives.
Widget sleeveTransition(Widget child, Animation<double> animation) =>
    FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: Tween(begin: .97, end: 1.0).animate(animation),
        alignment: const Alignment(-.3, 0),
        child: child,
      ),
    );

/// Cover and disc used on the library and full-screen playback surfaces.
class AlbumSleeve extends StatefulWidget {
  const AlbumSleeve({
    super.key,
    required this.track,
    required this.palette,
    required this.position,
    required this.side,
    required this.playing,
    this.onOpen,
  });

  static const widthFactor = 1.5;

  final LibraryTrack track;
  final TrackPalette palette;
  final ValueNotifier<Duration> position;
  final double side;
  final bool playing;
  final VoidCallback? onOpen;

  @override
  State<AlbumSleeve> createState() => _AlbumSleeveState();
}

class _AlbumSleeveState extends State<AlbumSleeve> {
  bool _expanded = false;

  @override
  void didUpdateWidget(AlbumSleeve oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final side = widget.side;
    final radius = BorderRadius.circular(side * .052);
    final discSize = side * .96;
    final travel = _expanded
        ? .54
        : widget.playing
        ? .45
        : .16;
    final opensPlayer = widget.onOpen != null;
    final action = opensPlayer
        ? '查看当前播放 · ${widget.track.title}'
        : _expanded
        ? '收回唱片'
        : '展开唱片';
    final interactive =
        widget.onOpen ?? () => setState(() => _expanded = !_expanded);

    final cover = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: p.isDark ? .48 : .15),
            blurRadius: side * .12,
            spreadRadius: -side * .028,
            offset: Offset(side * .01, side * .035),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: TrackArt(
          key: const ValueKey('sleeve-cover-art'),
          prioritizeCover: true,
          track: widget.track,
          size: side,
          borderRadius: radius,
          showBadge: false,
        ),
      ),
    );

    return Tooltip(
      message: action,
      excludeFromSemantics: true,
      child: Semantics(
        label: action,
        button: true,
        expanded: opensPlayer ? null : _expanded,
        child: TactilePress(
          hoverScale: 1.035,
          pressedScale: .98,
          child: InkWell(
            onTap: interactive,
            borderRadius: radius,
            splashFactory: NoSplash.splashFactory,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            child: SizedBox(
              width: side * AlbumSleeve.widthFactor,
              height: side,
              child: Stack(
                alignment: Alignment.centerLeft,
                clipBehavior: Clip.none,
                children: [
                  // Only translate the disc. Its texture, label and sleeve
                  // stay laid out while a pause retargets the slide.
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: travel),
                    duration: Motion.duration(
                      context,
                      widget.playing || _expanded
                          ? Motion.smooth
                          : Motion.normal,
                    ),
                    curve: Motion.surfaceCurve,
                    builder: (_, fraction, child) => Transform.translate(
                      offset: Offset(side * fraction, 0),
                      child: child,
                    ),
                    child: RepaintBoundary(
                      key: const ValueKey('sleeve-disc'),
                      child: SpinningVinyl(
                        size: discSize,
                        position: widget.position,
                        playing: widget.playing,
                        rotationKey: const ValueKey('sleeve-disc-rotation'),
                        label: TrackArt(
                          key: const ValueKey('disc-center-art'),
                          track: widget.track,
                          size: discSize * .35,
                          showBadge: false,
                          prioritizeCover: true,
                        ),
                      ),
                    ),
                  ),
                  cover,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
