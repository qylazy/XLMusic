import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../account_ui.dart' show AccountPlatformIcon, localizedPlatformName;
import '../accounts.dart';
import '../app_language.dart';
import '../cloud_art_preference.dart';
import '../cloud_collection.dart'
    show
        CloudPlaylistArt,
        canCloudSourceControlPlayback,
        sanitizeCloudActionError;
import '../cloud_library.dart';
import '../cloud_playback.dart';
import '../collection_store.dart';
import '../library.dart';
import '../plugin_registry.dart';
import '../unified_music.dart';
import 'neon.dart';

/// Descriptor for an active AI classification plugin surfaced on Home & More.
@immutable
final class LandingClassifierInfo {
  const LandingClassifierInfo({
    required this.id,
    required this.label,
    this.icon,
  });

  final String id;
  final String label;
  final String? icon;
}

/// Snapshot of active host extensions discovered from [PluginRegistry].
@immutable
final class LandingExtensionSummary {
  const LandingExtensionSummary({
    required this.hasSense,
    required this.senseLabel,
    required this.classifiers,
    required this.platformCount,
  });

  final bool hasSense;
  final String? senseLabel;
  final List<LandingClassifierInfo> classifiers;
  final int platformCount;

  int get activeExtensionCount =>
      (hasSense ? 1 : 0) + classifiers.length + platformCount;
}

/// Inspects [plugins] without running plugin code or touching private fields.
LandingExtensionSummary resolveLandingExtensions(PluginRegistry plugins) {
  final navEntries = plugins.features.compose('navigation', const <String>[]);

  String? senseLabel;
  var hasSense = plugins.firstRecommender != null;
  final classifiers = <LandingClassifierInfo>[];
  final seenClassifiers = <String>{};

  for (final entry in navEntries) {
    final pluginId = entry.id.split(':').first;
    if (entry.command == 'open.sense') {
      if (plugins.recommender(pluginId) != null) {
        hasSense = true;
        senseLabel ??= entry.label;
      }
    } else if (entry.command == 'open.classifier') {
      final plugin = plugins.classifier(pluginId);
      if (plugin != null && seenClassifiers.add(pluginId)) {
        classifiers.add(
          LandingClassifierInfo(
            id: pluginId,
            label: (entry.label?.trim().isNotEmpty == true)
                ? entry.label!.trim()
                : plugin.info.name,
            icon: entry.icon,
          ),
        );
      }
    }
  }

  return LandingExtensionSummary(
    hasSense: hasSense,
    senseLabel: senseLabel,
    classifiers: List<LandingClassifierInfo>.unmodifiable(classifiers),
    platformCount: plugins.platforms.length,
  );
}

/// Connected built-in accounts (authorized via API/QR or active signed-in web).
List<AccountState> landingConnectedAccounts(AccountController accounts) {
  final connected = <AccountState>[];
  for (final state in accounts.states) {
    if (!state.installed || !state.enabled) continue;
    final webSignedIn =
        accounts.webSnapshot(state.platform)?.state == 'signedIn';
    if (state.authorized || webSignedIn) {
      connected.add(state);
    }
  }
  return connected;
}

/// Concise bilingual display name for a [CloudSource] chip or subtitle.
String landingSourceShortLabel(BuildContext context, CloudSource source) {
  final name = localizedPlatformName(context, source.platform);
  return source.web ? '$name ${tr(context, '官网', 'Web')}' : name;
}

/// Bilingual track count caption.
String landingTrackCountLabel(BuildContext context, int count) =>
    tr(context, '$count 首', count == 1 ? '1 track' : '$count tracks');

/// Honest live progress card for Android music imports.
///
/// Never fabricates a percentage; displays an indeterminate indicator (static
/// under Reduced Motion) alongside the real tabular [Catalog.importCount].
class NeonImportProgressCard extends StatelessWidget {
  const NeonImportProgressCard({
    required this.catalog,
    super.key,
    this.title,
    this.subtitle,
    this.onTap,
  });

  final Catalog catalog;
  final String? title;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TickerMode(
    enabled: ModalRoute.isCurrentOf(context) ?? true,
    child: RepaintBoundary(
      child: ValueListenableBuilder<ImportProgress>(
        valueListenable: catalog.importProgress,
        builder: (context, status, _) => _content(context, status),
      ),
    ),
  );

  Widget _content(BuildContext context, ImportProgress status) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final (:count, :checked) = status;
    final value = checked != null && count > 0 ? checked / count : null;
    final heading = checked != null
        ? tr(context, '建立索引', 'Indexing')
        : title ?? tr(context, '导入中', 'Importing');
    final counter = checked != null
        ? '$checked/$count'
        : count > 0
        ? tr(context, '$count 首', '$count')
        : tr(context, '准备中…', 'Preparing…');

    final card = Container(
      key: const ValueKey('mobile-import-progress'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
      decoration: BoxDecoration(
        color: t.accentSoft,
        borderRadius: NeonRadius.card,
        border: Border.all(color: t.activeBorder, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            spacing: 10,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: t.surface.withValues(alpha: t.isDark ? .65 : .88),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: reduced
                    ? Icon(
                        Icons.hourglass_top_rounded,
                        size: 16,
                        color: t.accentInk,
                      )
                    : SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(
                          value: value,
                          strokeWidth: 2,
                          color: t.accentInk,
                        ),
                      ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      heading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.labelLarge(t)
                          .copyWith(color: t.ink, fontSize: 13.5),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t)
                            .copyWith(fontSize: 12, color: t.muted),
                      ),
                    ],
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 116),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    counter,
                    style: NeonTypography.tabularCaption(t)
                        .copyWith(color: t.accentInk, fontSize: 12.5),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(NeonRadius.pill),
            child: reduced && value == null
                ? SizedBox(
                    height: 3.5,
                    child: ColoredBox(color: t.accent.withValues(alpha: .72)),
                  )
                : LinearProgressIndicator(
                    value: value,
                    minHeight: 3.5,
                    color: t.accent,
                    backgroundColor: t.trackInactive.withValues(alpha: .65),
                  ),
          ),
        ],
      ),
    );

    if (onTap == null) return card;
    return NeonPress(
      onTap: onTap,
      pressedScale: 0.985,
      haptic: NeonHapticKind.selection,
      child: card,
    );
  }
}

/// Hardware-inspired Hi-Fi acoustic sleeve and vinyl centerpiece designed for
/// XLMusic Android's empty first-impression landing experience.
///
/// Zero background tickers; softly shifts the vinyl record on press while
/// remaining completely static under Reduced Motion.
class NeonAcousticHero extends StatefulWidget {
  const NeonAcousticHero({super.key, this.scale = 1.0});

  final double scale;

  @override
  State<NeonAcousticHero> createState() => _NeonAcousticHeroState();
}

class _NeonAcousticHeroState extends State<NeonAcousticHero> {
  bool _engaged = false;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final s = widget.scale.clamp(0.55, 1.15);
    final width = 204.0 * s;
    final height = 148.0 * s;

    return ExcludeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: reduced ? null : (_) => setState(() => _engaged = true),
        onTapUp: reduced ? null : (_) => setState(() => _engaged = false),
        onTapCancel: reduced ? null : () => setState(() => _engaged = false),
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: !reduced && _engaged ? 1.0 : 0.0),
          duration: NeonMotion.resolve(context, NeonMotion.control),
          curve: NeonMotion.springSoft,
          builder: (context, engage, _) => RepaintBoundary(
            child: CustomPaint(
              size: Size(width, height),
              painter: _AcousticHeroPainter(tokens: t, engage: engage),
            ),
          ),
        ),
      ),
    );
  }
}

class _AcousticHeroPainter extends CustomPainter {
  const _AcousticHeroPainter({required this.tokens, required this.engage});

  final NeonTokens tokens;
  final double engage;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final isDark = tokens.isDark;

    // 1. Soft radial studio aura kept strictly inside bounds (no box edge)
    final auraCenter = Offset(w * 0.52, h * 0.52);
    final auraRadius = math.min(w, h) * 0.49;
    final auraPaint = Paint()
      ..isAntiAlias = true
      ..shader = RadialGradient(
        colors: [
          tokens.accent.withValues(alpha: isDark ? .22 : .16),
          tokens.accentSecondary.withValues(alpha: isDark ? .08 : .06),
          Colors.transparent,
        ],
        stops: const [0.0, 0.54, 1.0],
      ).createShader(Rect.fromCircle(center: auraCenter, radius: auraRadius));
    canvas.drawCircle(auraCenter, auraRadius, auraPaint);

    // 2. Brushed satin vinyl disc emerging from the right side of the sleeve
    final discR = h * 0.415;
    final discCenter = Offset(w * 0.642 + engage * (w * 0.044), h * 0.52);

    // Grounded two-stage elevation shadow beneath disc
    final shadowPaint = Paint()..isAntiAlias = true;
    shadowPaint.color = isDark
        ? Colors.black.withValues(alpha: .42)
        : tokens.ink.withValues(alpha: .07);
    canvas.drawCircle(
      discCenter.translate(1.5, h * 0.042),
      discR * 1.01,
      shadowPaint,
    );
    shadowPaint.color = isDark
        ? Colors.black.withValues(alpha: .60)
        : tokens.ink.withValues(alpha: .10);
    canvas.drawCircle(
      discCenter.translate(1.0, h * 0.028),
      discR * 0.96,
      shadowPaint,
    );

    canvas.save();
    canvas.translate(discCenter.dx, discCenter.dy);
    canvas.rotate(engage * 0.14);

    // Full-opacity anisotropic brushed vinyl disc
    final discBounds = Rect.fromCircle(center: Offset.zero, radius: discR);
    final discPaint = Paint()
      ..isAntiAlias = true
      ..shader = SweepGradient(
        transform: const GradientRotation(-math.pi * 0.28),
        colors: isDark
            ? const [
                Color(0xff111620),
                Color(0xff2c384c),
                Color(0xff161c28),
                Color(0xff0d1118),
                Color(0xff263245),
                Color(0xff141a25),
                Color(0xff111620),
              ]
            : const [
                Color(0xff1c2432),
                Color(0xff3f4f68),
                Color(0xff222c3c),
                Color(0xff161d29),
                Color(0xff36455c),
                Color(0xff202938),
                Color(0xff1c2432),
              ],
      ).createShader(discBounds);
    canvas.drawCircle(Offset.zero, discR, discPaint);

    // Concentric acoustic micro-grooves
    final groovePaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = Colors.white.withValues(alpha: isDark ? .10 : .12);
    for (var i = 0; i < 7; i++) {
      canvas.drawCircle(Offset.zero, discR * (0.47 + i * 0.068), groovePaint);
    }

    // Crisp outer specular bevel
    final discRimPaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = isDark
          ? Colors.white.withValues(alpha: .16)
          : tokens.accent.withValues(alpha: .32);
    canvas.drawCircle(Offset.zero, discR - 0.5, discRimPaint);

    // Full-opacity theme-accented record center label
    final labelR = discR * 0.345;
    final labelPaint = Paint()
      ..isAntiAlias = true
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [tokens.accentBright, tokens.accent, tokens.accentSecondary],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: labelR));
    canvas.drawCircle(Offset.zero, labelR, labelPaint);

    final labelRingPaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = Colors.white.withValues(alpha: isDark ? .26 : .40);
    canvas.drawCircle(Offset.zero, labelR * 0.72, labelRingPaint);

    // Center spindle cutout
    final spindlePaint = Paint()
      ..isAntiAlias = true
      ..color = isDark ? tokens.canvas : const Color(0xfff6f8fb);
    canvas.drawCircle(Offset.zero, discR * 0.095, spindlePaint);
    canvas.restore();

    // 3. Tactile architectural XL sleeve in foreground on the left
    final sleeveSide = h * 0.79;
    final sleeveOrigin = Offset(w * 0.112 - engage * (w * 0.015), h * 0.11);
    canvas.save();
    canvas.translate(
      sleeveOrigin.dx + sleeveSide * 0.5,
      sleeveOrigin.dy + sleeveSide * 0.5,
    );
    canvas.rotate(-0.042 - engage * 0.018);

    final sleeveRect = Rect.fromCenter(
      center: Offset.zero,
      width: sleeveSide,
      height: sleeveSide,
    );
    final sleeveRRect = RRect.fromRectAndRadius(
      sleeveRect,
      Radius.circular(sleeveSide * 0.18),
    );

    // Grounded sleeve cast shadow (also sculpts overlap onto vinyl disc)
    shadowPaint.color = isDark
        ? Colors.black.withValues(alpha: .54)
        : tokens.ink.withValues(alpha: .12);
    canvas.drawRRect(sleeveRRect.shift(Offset(3.5, h * 0.045)), shadowPaint);
    shadowPaint.color = isDark
        ? Colors.black.withValues(alpha: .30)
        : tokens.ink.withValues(alpha: .06);
    canvas.drawRRect(sleeveRRect.shift(Offset(5.5, h * 0.072)), shadowPaint);

    canvas.save();
    canvas.clipRRect(sleeveRRect);

    // Full-opacity porcelain / obsidian sleeve substrate
    final sleeveFillPaint = Paint()
      ..isAntiAlias = true
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? const [Color(0xff222b3b), Color(0xff161c28), Color(0xff10151f)]
            : [
                const Color(0xffffffff),
                const Color(0xfff1f7fc),
                Color.lerp(const Color(0xffeaf4fa), tokens.accentSoft, 0.48)!,
              ],
      ).createShader(sleeveRect);
    canvas.drawRRect(sleeveRRect, sleeveFillPaint);

    // Delicate studio acoustic arcs sweeping across the sleeve
    final arcPaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = tokens.accent.withValues(alpha: isDark ? .20 : .22);
    for (var i = 1; i <= 3; i++) {
      canvas.drawCircle(
        Offset(-sleeveSide * 0.30, sleeveSide * 0.36),
        sleeveSide * (0.24 + i * 0.21),
        arcPaint,
      );
    }

    // Iconic XLMusic rounded-cap monogram (preserving exact brand geometry)
    final xlScale = (sleeveSide * 0.46) / 502.0;
    final xlPaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = (88.0 * xlScale).clamp(2.8, 12.0)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = isDark ? const Color(0xffeaf4fa) : const Color(0xff15293d);

    Offset xlPoint(double x, double y) => Offset(
      (x - 515.0) * xlScale,
      (y - 512.0) * xlScale - sleeveSide * 0.035,
    );

    final xlPath = Path()
      ..moveTo(xlPoint(264, 361).dx, xlPoint(264, 361).dy)
      ..lineTo(xlPoint(485, 663).dx, xlPoint(485, 663).dy)
      ..moveTo(xlPoint(485, 361).dx, xlPoint(485, 361).dy)
      ..lineTo(xlPoint(264, 663).dx, xlPoint(264, 663).dy)
      ..moveTo(xlPoint(630, 361).dx, xlPoint(630, 361).dy)
      ..lineTo(xlPoint(630, 663).dx, xlPoint(630, 663).dy)
      ..lineTo(xlPoint(766, 663).dx, xlPoint(766, 663).dy);
    canvas.drawPath(xlPath, xlPaint);

    // Subtle Hi-Fi acoustic cadence rule along lower sleeve margin
    final footerY = sleeveSide * 0.285;
    final rulePaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..strokeCap = StrokeCap.round
      ..color = tokens.ink.withValues(alpha: isDark ? .20 : .12);
    canvas.drawLine(
      Offset(-sleeveSide * 0.26, footerY),
      Offset(sleeveSide * 0.08, footerY),
      rulePaint,
    );

    final dotPaint = Paint()
      ..isAntiAlias = true
      ..color = tokens.accent;
    canvas.drawCircle(
      Offset(sleeveSide * 0.22, footerY),
      sleeveSide * 0.026,
      dotPaint,
    );
    dotPaint.color = tokens.ink.withValues(alpha: isDark ? .34 : .18);
    canvas.drawCircle(
      Offset(sleeveSide * 0.145, footerY),
      sleeveSide * 0.017,
      dotPaint,
    );

    canvas.restore();

    // Full-opacity specular glass rim
    final rimPaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: .24),
                Colors.white.withValues(alpha: .06),
                tokens.accent.withValues(alpha: .24),
              ]
            : [
                Colors.white.withValues(alpha: .95),
                tokens.hairlineStrong.withValues(alpha: .72),
                tokens.accent.withValues(alpha: .28),
              ],
      ).createShader(sleeveRect);
    canvas.drawRRect(sleeveRRect.deflate(0.5), rimPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AcousticHeroPainter oldDelegate) =>
      oldDelegate.tokens != tokens ||
      (oldDelegate.engage - engage).abs() > 0.001;
}

/// Contextual one-handed bottom action sheet for cloud tracks surfaced on Home
/// (Recently Played and Daily Picks), matching real [CloudPlayback] &
/// [CloudLibrary] capabilities without fabricating unsupported controls.
Future<void> showCloudTrackActionSheet(
  BuildContext context, {
  required CloudMusicRow row,
  required AccountController accounts,
  required CollectionStore collections,
  required CloudLibrary cloudLibrary,
  required CloudPlayback cloudPlayback,
  required VoidCallback onPlay,
  required VoidCallback onOpenSource,
  required bool isFavorite,
  required VoidCallback? onToggleFavorite,
}) {
  final t = context.neon;
  final canStream = cloudPlayback.canPlay(row.source);
  final canRemote =
      !canStream && canCloudSourceControlPlayback(accounts, row.source);
  final platformLabel = landingSourceShortLabel(context, row.source);
  final artist = row.artist.trim().isEmpty
      ? tr(context, '未知艺术家', 'Unknown artist')
      : row.artist.trim();

  final actions = <NeonActionItem>[
    if (canStream || canRemote)
      NeonActionItem(
        label: tr(context, '播放', 'Play'),
        icon: Icons.play_arrow_rounded,
        onTap: onPlay,
      ),
    if (canStream)
      NeonActionItem(
        label: tr(context, '下一首', 'Play next'),
        icon: Icons.queue_play_next_rounded,
        onTap: () {
          unawaited(
            cloudPlayback
                .playNextRow(row)
                .then(
                  (_) {
                    if (!context.mounted) return;
                    showNeonToast(
                      context,
                      tr(context, '已排到下一首', 'Playing next'),
                    );
                  },
                  onError: (Object error) {
                    if (!context.mounted) return;
                    showNeonToast(
                      context,
                      sanitizeCloudActionError(error),
                      tone: NeonNoticeTone.danger,
                    );
                  },
                ),
          );
        },
      ),
    if (onToggleFavorite != null)
      NeonActionItem(
        label: isFavorite
            ? tr(context, '取消喜欢', 'Unfavorite')
            : tr(context, '喜欢', 'Favorite'),
        icon: isFavorite
            ? Icons.favorite_rounded
            : Icons.favorite_border_rounded,
        selected: isFavorite,
        onTap: onToggleFavorite,
      ),
    NeonActionItem(
      label: tr(context, '在曲库查看', 'Open in library'),
      icon: Icons.library_music_outlined,
      onTap: onOpenSource,
    ),
  ];

  return showNeonActionSheet(
    context,
    header: Row(
      spacing: 12,
      children: [
        NeonArtwork(
          image: CloudPlaylistArt(
            seed: row.item.id.hashCode,
            platform: row.source.platform,
            coverUrl: row.item.coverUrl,
            loadOriginal: CloudArtPreference.enabledOf(context),
            size: 48,
          ),
          seed: row.item.id.hashCode,
          size: 48,
          radius: 10,
          cornerBadge: AccountPlatformIcon(
            platform: row.source.platform,
            size: 13,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                row.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.bodyLarge(t),
              ),
              const SizedBox(height: 2),
              Text(
                '$artist · $platformLabel',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.bodySmall(t),
              ),
            ],
          ),
        ),
      ],
    ),
    actions: actions,
  );
}
