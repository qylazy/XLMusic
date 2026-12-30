import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'app_language.dart';
import 'design.dart';
import 'desktop_lyrics.dart';
import 'desktop_lyrics_settings.dart';
import 'lyric_source_names.dart';
import 'lyrics_controller.dart';
import 'motion.dart';
import 'track_art.dart';
import 'word_lyric_text.dart';

part 'lyrics_sleeve.dart';
part 'lyrics_sheets.dart';
part 'lyrics_stream.dart';
part 'lyrics_status.dart';

/// The queue reuses the player's lyric timeline and follow behavior.
class QueueLyrics extends StatelessWidget {
  const QueueLyrics({
    required this.controller,
    required this.track,
    required this.palette,
    super.key,
  });

  final LyricsController controller;
  final LibraryTrack track;
  final TrackPalette palette;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => LayoutBuilder(
      builder: (context, available) => _LyricStageBody(
        controller: controller,
        track: track,
        trackPalette: palette,
        compact: true,
        ultraCompact: available.maxWidth < 410 || available.maxHeight < 300,
        immersive: true,
      ),
    ),
  );
}

/// Now playing. The owner resolves favorites against the same provider and
/// account as the transport, including pending and unsupported states.
class LyricsPage extends StatelessWidget {
  const LyricsPage(
    this.controller, {
    super.key,
    this.immersive = false,
    this.desktopLyrics,
    this.isFavorite = false,
    this.onToggleFavorite,
    this.favoriteBusy = false,
    this.favoriteSource,
  });

  /// Full-width content between the sheet handle and playback controls.
  /// Embedded callers retain their own margins and lyric toolbar.
  final DesktopLyricsController? desktopLyrics;
  final bool immersive;
  final LyricsController controller;
  final bool isFavorite;
  final VoidCallback? onToggleFavorite;
  final bool favoriteBusy;
  final String? favoriteSource;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.deck]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final h = box.maxHeight;

          final split = immersive ? w >= 560 && h >= 244 : w >= 740 && h >= 420;
          final tiny = w < 360 || h < (immersive && split ? 280 : 320);
          final compact = w < (immersive ? 850 : 560) || h < 420;
          final track = controller.deck.current;

          void sources() => _showSourcesDialog(context, controller);
          void candidates() => _showCandidatesDialog(context, controller);
          if (track == null) {
            if (!controller.ready) {
              return _LyricPlaceholder(
                display: controller.display,
                compact: compact,
                ultraCompact: tiny,
                immersive: immersive,
              );
            }
            return _IdleNoTrackStage(
              controller: controller,
              maxWidth: w,
              maxHeight: h,
              onOpenSources: sources,
            );
          }

          final seed =
              (track.album.isEmpty ? track.title : track.album).hashCode;
          final colors = TrackPalette.of(
            seed,
            brightness: context.palette.brightness,
          );
          final info = _NowPlaying(
            track: track,
            split: split,
            compact: compact,
            immersive: immersive,
            playing: controller.deck.playing,
            position: controller.deck.position,
            palette: colors,

            favorite: _FavoriteButton(
              isFavorite: isFavorite,
              busy: favoriteBusy,
              source: favoriteSource,
              onPressed: onToggleFavorite,
            ),
          );
          final tools = _LyricTools(
            desktopLyrics: desktopLyrics,
            controller: controller,
            immersive: immersive,
            onOpenSources: sources,
            onOpenCandidates: candidates,
          );
          final lyrics = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tools,
              Expanded(
                child: _LyricStageBody(
                  controller: controller,
                  track: track,
                  trackPalette: colors,
                  compact: compact,
                  ultraCompact: tiny,
                  immersive: immersive,
                ),
              ),
            ],
          );

          if (split) {
            final gutter = (w * .05).clamp(24.0, 70.0);
            if (immersive) {
              // Keep the sleeve at its desktop scale. Let the lyric column
              // absorb the extra room on wide windows.
              final coverLayoutWidth = math.min(w, 1400.0);
              final coverInset = (w * .065).clamp(22.0, 100.0);
              final coverWidth =
                  (coverLayoutWidth - 2 * coverInset - gutter) * .46;
              final leading = coverInset + (w - coverLayoutWidth) * .24;
              final trailing = (w * .027).clamp(16.0, 44.0);
              return Padding(
                padding: EdgeInsetsDirectional.only(
                  start: leading,
                  end: trailing,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: coverWidth, child: info),
                    SizedBox(width: gutter),
                    Expanded(child: lyrics),
                  ],
                ),
              );
            }
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1260),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 40, child: info),
                    SizedBox(width: gutter),
                    Expanded(flex: 60, child: lyrics),
                  ],
                ),
              ),
            );
          }
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: immersive ? 16 : 0),
            child: Column(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: h * .42),
                  child: SingleChildScrollView(primary: false, child: info),
                ),
                SizedBox(height: tiny ? 4 : 12),
                Expanded(child: lyrics),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({
    required this.track,
    required this.split,
    required this.compact,
    required this.immersive,
    required this.playing,
    required this.position,
    required this.palette,
    required this.favorite,
  });

  final LibraryTrack track;
  final bool split;
  final bool immersive;
  final bool playing;
  final ValueNotifier<Duration> position;
  final TrackPalette palette;
  final bool compact;
  final Widget favorite;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final artist = track.artist.trim();
    final album = track.album.trim();
    final subtitle = [
      if (artist.isNotEmpty) artist,
      if (album.isNotEmpty && album != artist) album,
    ].join('  ·  ');
    final largeCover = immersive && split;
    final titleSize = largeCover
        ? (compact ? 19.0 : 26.0)
        : split
        ? 23.0
        : (compact ? 16.0 : 19.0);
    final metadata = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: track.title,
                excludeFromSemantics: true,
                child: Text(
                  track.title,
                  maxLines: split && !compact ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: titleSize,
                    fontWeight: FontWeight.w700,
                    letterSpacing: largeCover ? -.5 : -.2,
                    height: 1.22,
                  ),
                ),
              ),
              if (subtitle.isNotEmpty) ...[
                SizedBox(height: split ? 7 : 4),
                Tooltip(
                  message: subtitle,
                  excludeFromSemantics: true,
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.muted,
                      fontWeight: FontWeight.w500,
                      fontSize: compact ? 12.5 : (largeCover ? 15 : 14),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        favorite,
      ],
    );

    // Preserve the artwork's upright orientation and keep the whole sleeve
    // visible. TrackArt also handles missing or corrupt embedded images.
    if (!split) {
      final cover = TrackArt(
        prioritizeCover: true,
        track: track,
        size: compact ? 48 : 68,
        borderRadius: BorderRadius.circular(10),
        showBadge: false,
      );
      return Row(
        children: [
          if (immersive)
            AlbumSleeve(
              track: track,
              palette: palette,
              position: position,
              side: compact ? 48 : 68,
              playing: playing,
            )
          else
            cover,
          SizedBox(width: compact ? 12 : 16),
          Expanded(child: metadata),
        ],
      );
    }
    if (immersive) {
      return _AlbumStage(
        track: track,
        playing: playing,
        position: position,
        palette: palette,
        compact: compact,
        metadata: metadata,
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final size = math.min(
          box.maxWidth * .9,
          (box.maxHeight * .60).clamp(200.0, 384.0),
        );
        return SingleChildScrollView(
          primary: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Center(
              child: SizedBox(
                width: size,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TrackArt(
                      prioritizeCover: true,
                      track: track,
                      size: size,
                      elevated: true,
                      borderRadius: BorderRadius.circular(18),
                      showBadge: false,
                    ),
                    const SizedBox(height: 22),
                    metadata,
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FavoriteButton extends StatelessWidget {
  const _FavoriteButton({
    required this.isFavorite,
    required this.busy,
    required this.source,
    required this.onPressed,
  });

  final bool isFavorite;
  final bool busy;
  final String? source;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final platform = source?.trim() ?? '';
    final action = busy
        ? tr(context, '正在同步收藏', 'Syncing favorites')
        : onPressed == null
        ? tr(context, '暂不支持收藏', 'Favorites unavailable')
        : isFavorite
        ? tr(context, '取消收藏', 'Remove from favorites')
        : tr(context, '收藏', 'Add to favorites');
    final tip = platform.isEmpty ? action : '$action · $platform';
    final heartColor = onPressed == null
        ? p.subtle
        : isFavorite
        ? (p.isDark ? const Color(0xfff47892) : const Color(0xffde4a6b))
        : p.muted;
    return Semantics(
      toggled: isFavorite,
      liveRegion: busy,
      child: IconButton(
        tooltip: tip,
        onPressed: busy ? null : onPressed,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(44),
          fixedSize: const Size.square(44),
          shape: const CircleBorder(),
          foregroundColor: heartColor,
          backgroundColor: isFavorite
              ? heartColor.withValues(alpha: p.isDark ? .16 : .11)
              : p.panel.withValues(alpha: p.isDark ? .45 : .70),
          side: BorderSide(
            color: isFavorite
                ? heartColor.withValues(alpha: .36)
                : p.line.withValues(alpha: p.isDark ? .8 : .9),
          ),
        ),
        icon: busy
            ? SizedBox.square(
                dimension: 18,
                child: Motion.reduced(context)
                    ? Icon(Icons.sync_rounded, size: 18, color: p.accentInk)
                    : CircularProgressIndicator(
                        strokeWidth: 2,
                        color: p.accent,
                      ),
              )
            : FavoriteGlyph(selected: isFavorite, color: heartColor, size: 22),
      ),
    );
  }
}

class _LyricTools extends StatelessWidget {
  final DesktopLyricsController? desktopLyrics;
  const _LyricTools({
    required this.desktopLyrics,
    required this.controller,
    required this.immersive,
    required this.onOpenSources,
    required this.onOpenCandidates,
  });

  final LyricsController controller;
  final bool immersive;
  final VoidCallback onOpenSources;
  final VoidCallback onOpenCandidates;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget tool(
      String tip,
      Widget icon,
      VoidCallback? onPress, {
      bool? active,
    }) {
      return Semantics(
        toggled: active,
        child: IconButton(
          tooltip: tip,
          onPressed: onPress,
          style: IconButton.styleFrom(
            fixedSize: const Size.square(40),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: EdgeInsets.zero,
            foregroundColor: active == true ? p.accentInk : p.muted,
            backgroundColor: active == true
                ? p.accentSoft
                : (immersive
                      ? p.panel.withValues(alpha: p.isDark ? .42 : .65)
                      : null),
            side: active == true
                ? BorderSide(color: p.accent.withValues(alpha: .34))
                : (immersive
                      ? BorderSide(color: p.line.withValues(alpha: .65))
                      : null),
            overlayColor: p.accent.withValues(alpha: .17),
            shape: const RoundedRectangleBorder(
              borderRadius: actionButtonRadius,
            ),
          ),
          icon: icon,
        ),
      );
    }

    final display = controller.display;
    final sourceTools = [
      if (immersive && desktopLyrics != null)
        tool(
          tr(context, '桌面歌词与灵动岛', 'Desktop Lyrics & Island'),
          const Icon(Icons.desktop_mac_outlined, size: 20),
          () => showDesktopLyricsSettings(context, desktopLyrics!),
        ),
      if (immersive) ...[
        tool(
          tr(context, '显示歌词译文', 'Show translated lyrics'),
          const Icon(Icons.translate_rounded, size: 20),
          controller.ready
              ? () => guard(
                  context,
                  () =>
                      controller.setDisplay(translation: !display.translation),
                )
              : null,
          active: display.translation,
        ),
        tool(
          display.romanization
              ? tr(context, '隐藏罗马音', 'Hide romanization')
              : tr(context, '显示罗马音', 'Show romanization'),
          const Icon(Icons.abc_rounded, size: 22),
          controller.ready
              ? () => guard(
                  context,
                  () => controller.setDisplay(
                    romanization: !display.romanization,
                  ),
                )
              : null,
          active: display.romanization,
        ),
      ],
      if (controller.ready)
        tool(
          tr(context, '歌词匹配', 'Match lyrics'),
          const Icon(Icons.find_in_page_outlined, size: 21),
          onOpenCandidates,
        ),
      tool(
        tr(context, '管理歌词源插件', 'Manage lyrics plugins'),
        const Icon(Icons.tune_rounded, size: 19),
        onOpenSources,
      ),
    ];
    if (immersive) {
      return Align(
        alignment: Alignment.centerRight,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: sourceTools,
          ),
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Text(
              tr(context, '歌词', 'Lyrics'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: p.ink,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        ...sourceTools,
      ],
    );
  }
}

class _IdleNoTrackStage extends StatelessWidget {
  const _IdleNoTrackStage({
    required this.controller,
    required this.maxWidth,
    required this.maxHeight,
    required this.onOpenSources,
  });

  final LyricsController controller;
  final double maxWidth;
  final double maxHeight;
  final VoidCallback onOpenSources;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ultraCompact = maxWidth < 360 || maxHeight < 290;
    final showVisual = maxHeight >= 330;

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: ultraCompact ? 8 : 16,
          vertical: ultraCompact ? 6 : 14,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showVisual) ...[
                _LyricsIdleGlyph(scale: (maxHeight / 460).clamp(0.72, 1.0)),
                SizedBox(height: ultraCompact ? 12 : 20),
              ],
              Text(
                tr(context, '等待歌曲开始播放', 'Waiting for playback'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: ultraCompact ? 17 : 21,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: p.ink,
                ),
              ),
              SizedBox(height: ultraCompact ? 12 : 20),
              Tooltip(
                message: tr(context, '管理歌词源插件', 'Manage lyrics plugins'),
                child: OutlinedButton.icon(
                  onPressed: onOpenSources,
                  icon: const Icon(Icons.tune_rounded, size: 17),
                  label: Text(tr(context, '管理歌词源', 'Manage lyrics sources')),
                ),
              ),
              if (controller.message.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                _InlineStatusNotice(
                  text: controller.message,
                  isWarning: controller.failures.isNotEmpty,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Editorial lyric-lines centerpiece glyph for the idle state (zero ticker).
class _LyricsIdleGlyph extends StatelessWidget {
  const _LyricsIdleGlyph({this.scale = 1.0});

  final double scale;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final w = 168.0 * scale;
    final h = 104.0 * scale;

    return Container(
      width: w,
      height: h,
      padding: EdgeInsets.symmetric(
        horizontal: 20 * scale,
        vertical: 16 * scale,
      ),
      decoration: BoxDecoration(
        color: p.panel.withValues(alpha: p.isDark ? .82 : .94),
        borderRadius: BorderRadius.circular(22 * scale),
        border: Border.all(color: p.line),
        boxShadow: [
          BoxShadow(
            color: p.shadow,
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: w * 0.44,
            height: 6 * scale,
            decoration: BoxDecoration(
              color: p.subtle.withValues(alpha: .28),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          SizedBox(height: 11 * scale),
          Row(
            children: [
              Container(
                width: 3.5 * scale,
                height: 18 * scale,
                decoration: BoxDecoration(
                  color: p.accent,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              SizedBox(width: 9 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: w * 0.64,
                      height: 8.5 * scale,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [p.accent, p.accentSecondary],
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    SizedBox(height: 5 * scale),
                    Container(
                      width: w * 0.36,
                      height: 5 * scale,
                      decoration: BoxDecoration(
                        color: p.muted.withValues(alpha: .42),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: 11 * scale),
          Container(
            width: w * 0.54,
            height: 6 * scale,
            decoration: BoxDecoration(
              color: p.subtle.withValues(alpha: .22),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineStatusNotice extends StatelessWidget {
  const _InlineStatusNotice({required this.text, this.isWarning = false});

  final String text;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tone = isWarning ? p.accentWarm : p.accent;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: p.isDark ? .13 : .08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tone.withValues(alpha: .26)),
      ),
      child: Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: p.ink, height: 1.4),
      ),
    );
  }
}
