import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import 'neon.dart';

/// Reusable Android search result row for local and platform playlists.
///
/// Primary taps open playlist details via [onTap], while an optional separate
/// play button triggers direct playback via [onPlay] with localized [busy]
/// feedback. Adapts cleanly to Chinese and English copy, long titles, narrow
/// screens, large accessibility text scales, and Reduced Motion without
/// horizontal overflow.
class MobileSearchPlaylistTile extends StatelessWidget {
  const MobileSearchPlaylistTile({
    super.key,
    required this.artwork,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onPlay,
    this.playLabel,
    this.busy = false,
    this.busyLabel,
    this.badge,
    this.onLongPress,
    this.showChevron = true,
    this.enabled = true,
    this.artworkSize = defaultArtworkSize,
  });

  /// Matches the default dimension of `CloudPlaylistArt` and
  /// `PlaylistCollageArt` so callers can supply either artwork widget directly
  /// without clipping or empty gutters.
  static const double defaultArtworkSize = 56;

  /// Leading real playlist artwork widget (no mock placeholder data).
  final Widget artwork;

  /// Primary playlist title.
  final String title;

  /// Secondary metadata such as creator, track count, and platform name.
  final String subtitle;

  /// Primary row action that opens playlist details.
  final VoidCallback onTap;

  /// Optional separate action that plays the playlist directly.
  final VoidCallback? onPlay;

  /// Optional localized accessibility and tooltip label for [onPlay].
  /// Stacked narrow-width buttons show a concise localized action label rather
  /// than repeating the playlist title.
  final String? playLabel;

  /// Local waiting state for this row (typically while loading tracks to play).
  final bool busy;

  /// Optional localized accessibility and tooltip label announced when [busy]
  /// is true.
  final String? busyLabel;

  /// Optional metadata badge (for example a `NeonStatusPill`) rendered under
  /// the subtitle.
  final Widget? badge;

  /// Optional long-press callback for a context action sheet.
  final VoidCallback? onLongPress;

  /// Whether to show a subtle disclosure chevron when horizontal room allows.
  final bool showChevron;

  /// Whether primary and play interactions are enabled.
  final bool enabled;

  /// Target square slot width and maximum edge length for [artwork].
  final double artworkSize;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final largeText = textScale >= 1.25;
    final hasPlayButton = onPlay != null;
    final defaultPlayLabel = tr(context, '播放歌单', 'Play playlist');
    final defaultBusyLabel = tr(context, '正在准备播放', 'Preparing playback');
    final resolvedPlayLabel = _nonEmptyOr(playLabel, defaultPlayLabel);
    final resolvedBusyLabel = _nonEmptyOr(busyLabel, defaultBusyLabel);
    final effectiveActionLabel = busy ? resolvedBusyLabel : resolvedPlayLabel;
    final stackedButtonLabel = busy
        ? tr(context, '正在准备…', 'Preparing…')
        : defaultPlayLabel;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final compact = maxWidth < 332;
        final hPad = compact ? 10.0 : 12.0;
        final vPad = compact ? 9.0 : 10.0;
        final innerWidth = math.max(0.0, maxWidth - hPad * 2);
        final stackPlayAction =
            hasPlayButton &&
            (innerWidth < 256 ||
                (textScale >= 1.35 && innerWidth < 360) ||
                textScale >= 1.65);

        final showInlineTrailingChevron =
            showChevron &&
            !stackPlayAction &&
            (!hasPlayButton
                ? (!busy && innerWidth >= 210)
                : (innerWidth >= 312 && !largeText));
        final showStackedChevron =
            showChevron && stackPlayAction && innerWidth >= 210;

        final leadingArtwork = _buildArtwork();
        final textColumn = _buildTextColumn(t, largeText: largeText);

        Widget content;
        if (stackPlayAction) {
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildPrimarySurface(
                padding: EdgeInsets.fromLTRB(hPad, vPad, hPad, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: compact ? 10 : 12,
                  children: [
                    leadingArtwork,
                    Expanded(child: textColumn),
                    if (showStackedChevron)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: _buildChevronIcon(t),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, vPad),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _buildStackedPlayButton(
                    t,
                    reduced: reduced,
                    semanticLabel: effectiveActionLabel,
                    buttonLabel: stackedButtonLabel,
                  ),
                ),
              ),
            ],
          );
        } else {
          final alignTop = largeText || badge != null;
          content = Row(
            crossAxisAlignment: alignTop
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              Expanded(
                child: _buildPrimarySurface(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    hPad,
                    vPad,
                    hasPlayButton ? 6 : hPad,
                    vPad,
                  ),
                  child: Row(
                    crossAxisAlignment: alignTop
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    spacing: compact ? 10 : 12,
                    children: [
                      leadingArtwork,
                      Expanded(child: textColumn),
                      if (!hasPlayButton && busy)
                        _buildStandaloneBusyIndicator(
                          t,
                          reduced: reduced,
                          label: resolvedBusyLabel,
                        )
                      else if (!hasPlayButton && showInlineTrailingChevron)
                        _buildChevronIcon(t),
                    ],
                  ),
                ),
              ),
              if (hasPlayButton)
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    2,
                    vPad,
                    showInlineTrailingChevron ? 2 : hPad,
                    vPad,
                  ),
                  child: _buildInlinePlayButton(
                    t,
                    reduced: reduced,
                    label: effectiveActionLabel,
                  ),
                ),
              if (hasPlayButton && showInlineTrailingChevron)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: enabled ? onTap : null,
                  onLongPress: enabled ? onLongPress : null,
                  child: Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      2,
                      vPad,
                      hPad,
                      vPad,
                    ),
                    child: _buildChevronIcon(t, size: 18),
                  ),
                ),
            ],
          );
        }

        return AnimatedContainer(
          duration: NeonMotion.resolve(context, NeonMotion.quick),
          curve: NeonMotion.easeOut,
          margin: const EdgeInsets.symmetric(vertical: 2),
          constraints: const BoxConstraints(minHeight: 66),
          decoration: BoxDecoration(
            color: busy ? t.activeRowFill : Colors.transparent,
            borderRadius: NeonRadius.control,
            border: busy ? Border.all(color: t.activeBorder, width: 0.8) : null,
          ),
          child: ClipRRect(borderRadius: NeonRadius.control, child: content),
        );
      },
    );
  }

  Widget _buildArtwork() {
    final radius = (artworkSize * 0.2).clamp(NeonRadius.sm, NeonRadius.md);
    final minSide = math.min(44.0, artworkSize);
    return ExcludeSemantics(
      child: SizedBox(
        width: artworkSize,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: minSide,
              minHeight: minSide,
              maxWidth: artworkSize,
              maxHeight: artworkSize,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: artwork,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextColumn(NeonTokens t, {required bool largeText}) {
    final trimmedSubtitle = subtitle.trim();
    final maxLines = largeText ? 3 : 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          softWrap: true,
          style: NeonTypography.bodyLarge(t).copyWith(
            color: !enabled
                ? t.subtle
                : busy
                ? t.accentInk
                : t.ink,
          ),
        ),
        if (trimmedSubtitle.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            trimmedSubtitle,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            softWrap: true,
            style: NeonTypography.bodySmall(t).copyWith(
              color: !enabled ? t.subtle : t.muted,
              fontFeatures: NeonTypography.tabular,
            ),
          ),
        ],
        if (badge != null) ...[
          const SizedBox(height: 5),
          Align(alignment: AlignmentDirectional.centerStart, child: badge!),
        ],
      ],
    );
  }

  Widget _buildPrimarySurface({
    required EdgeInsetsGeometry padding,
    required Widget child,
  }) => Semantics(
    container: true,
    button: true,
    enabled: enabled,
    child: MergeSemantics(
      child: NeonPress(
        enabled: enabled,
        onTap: onTap,
        onLongPress: onLongPress,
        pressedScale: 0.985,
        haptic: NeonHapticKind.selection,
        borderRadius: NeonRadius.card,
        child: Padding(padding: padding, child: child),
      ),
    ),
  );

  Widget _buildInlinePlayButton(
    NeonTokens t, {
    required bool reduced,
    required String label,
  }) {
    final interactive = enabled && !busy;
    final glyph = _buildPlayGlyph(t, reduced: reduced, spinnerSize: 18);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        button: true,
        enabled: interactive,
        liveRegion: busy,
        excludeSemantics: true,
        label: label,
        onTap: interactive ? onPlay : null,
        child: NeonPress(
          enabled: interactive,
          onTap: onPlay,
          pressedScale: 0.90,
          haptic: NeonHapticKind.light,
          borderRadius: BorderRadius.circular(NeonRadius.pill),
          child: AnimatedContainer(
            duration: reduced ? Duration.zero : NeonMotion.quick,
            curve: NeonMotion.easeOut,
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: enabled || busy ? t.accentSoft : t.surfaceMuted,
              shape: BoxShape.circle,
              border: Border.all(
                color: enabled || busy ? t.activeBorder : t.hairline,
                width: 0.85,
              ),
            ),
            child: reduced
                ? glyph
                : AnimatedSwitcher(
                    duration: NeonMotion.quick,
                    switchInCurve: NeonMotion.easeOut,
                    switchOutCurve: Curves.easeInCubic,
                    child: glyph,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildStackedPlayButton(
    NeonTokens t, {
    required bool reduced,
    required String semanticLabel,
    required String buttonLabel,
  }) {
    final interactive = enabled && !busy;
    final fg = enabled || busy ? t.accentInk : t.subtle;
    final glyph = _buildPlayGlyph(t, reduced: reduced, spinnerSize: 16);
    return Tooltip(
      message: semanticLabel,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        button: true,
        enabled: interactive,
        liveRegion: busy,
        excludeSemantics: true,
        label: semanticLabel,
        onTap: interactive ? onPlay : null,
        child: NeonPress(
          enabled: interactive,
          onTap: onPlay,
          pressedScale: 0.95,
          haptic: NeonHapticKind.light,
          borderRadius: BorderRadius.circular(NeonRadius.pill),
          child: AnimatedContainer(
            duration: reduced ? Duration.zero : NeonMotion.quick,
            curve: NeonMotion.easeOut,
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: enabled || busy ? t.accentSoft : t.surfaceMuted,
              borderRadius: BorderRadius.circular(NeonRadius.pill),
              border: Border.all(
                color: enabled || busy ? t.activeBorder : t.hairline,
                width: 0.85,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 7,
              children: [
                SizedBox.square(
                  dimension: 20,
                  child: Center(
                    child: reduced
                        ? glyph
                        : AnimatedSwitcher(
                            duration: NeonMotion.quick,
                            switchInCurve: NeonMotion.easeOut,
                            switchOutCurve: Curves.easeInCubic,
                            child: glyph,
                          ),
                  ),
                ),
                Flexible(
                  child: Text(
                    buttonLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.labelLarge(t)
                        .copyWith(color: fg, fontSize: 13.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlayGlyph(
    NeonTokens t, {
    required bool reduced,
    required double spinnerSize,
  }) {
    if (busy) {
      return SizedBox.square(
        key: const ValueKey('busy'),
        dimension: spinnerSize,
        child: reduced
            ? Icon(
                Icons.hourglass_top_rounded,
                size: spinnerSize,
                color: t.accentInk,
              )
            : CircularProgressIndicator(strokeWidth: 2.1, color: t.accentInk),
      );
    }
    return Icon(
      Icons.play_arrow_rounded,
      key: const ValueKey('play'),
      size: spinnerSize + 4,
      color: enabled ? t.accentInk : t.subtle,
    );
  }

  Widget _buildStandaloneBusyIndicator(
    NeonTokens t, {
    required bool reduced,
    required String label,
  }) => Semantics(
    liveRegion: true,
    label: label,
    child: SizedBox.square(
      dimension: 22,
      child: Center(
        child: SizedBox.square(
          dimension: 18,
          child: reduced
              ? Icon(Icons.hourglass_top_rounded, size: 17, color: t.accentInk)
              : CircularProgressIndicator(strokeWidth: 2.0, color: t.accentInk),
        ),
      ),
    ),
  );

  Widget _buildChevronIcon(NeonTokens t, {double size = 20}) =>
      ExcludeSemantics(
        child: Icon(
          Icons.chevron_right_rounded,
          size: size,
          color: enabled ? t.subtle : t.subtle.withValues(alpha: .5),
        ),
      );

  static String _nonEmptyOr(String? candidate, String fallback) {
    final trimmed = candidate?.trim();
    return trimmed != null && trimmed.isNotEmpty ? trimmed : fallback;
  }
}
