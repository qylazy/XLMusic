import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../desktop_lyrics.dart';
import '../lyrics_controller.dart';
import 'neon.dart';
import 'settings_channel.dart';

/// Seven high-contrast overlay lyric color presets aligned with
/// `DesktopAppearance.color` and desktop settings.
const _mobileOverlayColors = [
  (hex: 0xf4e8d4, zh: '暖米白', en: 'Warm ivory'),
  (hex: 0xffffff, zh: '纯白', en: 'Pure white'),
  (hex: 0xffd45a, zh: '琥珀黄', en: 'Amber'),
  (hex: 0x87edcb, zh: '薄荷绿', en: 'Mint'),
  (hex: 0x92caff, zh: '晴空蓝', en: 'Sky blue'),
  (hex: 0xffa2bb, zh: '樱花粉', en: 'Blossom pink'),
  (hex: 0x172136, zh: '深海蓝', en: 'Deep navy'),
];

enum _PendingOverlayEnable { island, desktop }

/// Full-screen Android floating lyrics & Mini Island configuration page.
///
/// Follows [DesktopLyricsController.appearance] and [LyricsController.display]
/// strictly with real persisted preferences, requests Android overlay
/// permission on demand, and automatically re-verifies permission when the app
/// returns to the foreground.
class MobileOverlaySettings extends StatefulWidget {
  const MobileOverlaySettings({
    super.key,
    required this.controller,
    required this.lyrics,
  });

  final DesktopLyricsController controller;
  final LyricsController lyrics;

  @override
  State<MobileOverlaySettings> createState() => _MobileOverlaySettingsState();
}

class _MobileOverlaySettingsState extends State<MobileOverlaySettings>
    with WidgetsBindingObserver {
  final MobileSettingsBridge _bridge = const MobileSettingsBridge();

  bool? _overlayAccess;
  bool _checkingAccess = false;
  bool _resetting = false;
  _PendingOverlayEnable? _pendingEnable;
  bool _awaitingSettingsReturn = false;

  // Live drag drafts keep the WYSIWYG preview running at 120Hz while committing
  // preference writes cleanly on drag release.
  int? _draftSize;
  int? _draftOpacity;
  int? _draftIslandTop;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshOverlayAccess());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final wasWaiting = _awaitingSettingsReturn || _pendingEnable != null;
      _awaitingSettingsReturn = false;
      unawaited(_refreshOverlayAccess(fromSettingsReturn: wasWaiting));
    }
  }

  Future<void> _refreshOverlayAccess({bool fromSettingsReturn = false}) async {
    if (_checkingAccess) return;
    _checkingAccess = true;
    try {
      final granted = await _bridge.overlayAccess();
      if (!mounted) return;
      final previous = _overlayAccess;
      final pending = _pendingEnable;
      setState(() {
        _overlayAccess = granted;
        if (granted == true || fromSettingsReturn) {
          _pendingEnable = null;
        }
      });

      if (granted == true && pending != null) {
        await _applyOverlayToggle(pending, true);
        if (mounted) {
          showNeonToast(
            context,
            pending == _PendingOverlayEnable.island
                ? tr(
                    context,
                    '悬浮窗权限已就绪，已自动开启迷你岛',
                    'Overlay permission granted. Mini Island enabled.',
                  )
                : tr(
                    context,
                    '悬浮窗权限已就绪，已自动开启悬浮歌词',
                    'Overlay permission granted. Floating lyrics enabled.',
                  ),
            tone: NeonNoticeTone.success,
          );
        }
      } else if (granted == true && fromSettingsReturn && previous == false) {
        showNeonToast(
          context,
          tr(context, '已获得系统悬浮窗权限', 'Overlay permission granted'),
          tone: NeonNoticeTone.success,
        );
      } else if (granted == false && fromSettingsReturn && pending != null) {
        showNeonToast(
          context,
          tr(
            context,
            '尚未授予悬浮窗权限，请开启「显示在其他应用上层」',
            'Overlay permission is still off. Allow "Display over other apps".',
          ),
          tone: NeonNoticeTone.warning,
        );
      }
    } finally {
      _checkingAccess = false;
    }
  }

  Future<void> _applyOverlayToggle(
    _PendingOverlayEnable target,
    bool value,
  ) async {
    await mobileSettingsGuard(context, () async {
      switch (target) {
        case _PendingOverlayEnable.island:
          await widget.controller.updateAppearance(island: value);
        case _PendingOverlayEnable.desktop:
          await widget.controller.updateAppearance(desktop: value);
      }
    });
  }

  Future<void> _toggleOverlayFeature(
    _PendingOverlayEnable target,
    bool nextValue,
  ) async {
    if (!nextValue) {
      if (_pendingEnable == target) {
        setState(() => _pendingEnable = null);
      }
      await _applyOverlayToggle(target, false);
      return;
    }

    // Re-check live permission on demand before enabling an overlay feature.
    final access = await _bridge.overlayAccess();
    if (!mounted) return;
    setState(() => _overlayAccess = access);

    if (access == false) {
      setState(() {
        _pendingEnable = target;
        _awaitingSettingsReturn = true;
      });
      final opened = await _bridge.requestOverlayAccess();
      if (!mounted) return;
      if (opened) {
        showNeonToast(
          context,
          tr(
            context,
            '请开启悬浮窗权限，返回 XLMusic 后将自动启用',
            'Enable overlay permission; it will activate automatically on return.',
          ),
          tone: NeonNoticeTone.info,
        );
      } else {
        setState(() {
          _pendingEnable = null;
          _awaitingSettingsReturn = false;
        });
        showNeonToast(
          context,
          tr(
            context,
            '无法直接打开悬浮窗权限页，请前往应用设置手动开启',
            'Could not open overlay permission directly. Open app settings instead.',
          ),
          tone: NeonNoticeTone.warning,
          actionLabel: tr(context, '应用设置', 'App settings'),
          onAction: () => unawaited(_openAppSettings()),
        );
      }
      return;
    }

    await _applyOverlayToggle(target, true);
  }

  Future<void> _requestPermissionManually() async {
    setState(() => _awaitingSettingsReturn = true);
    final opened = await _bridge.requestOverlayAccess();
    if (!mounted) return;
    if (!opened) {
      setState(() => _awaitingSettingsReturn = false);
      showNeonToast(
        context,
        tr(
          context,
          '未能打开系统悬浮窗设置，可尝试打开应用详情页',
          'Could not open overlay settings. Try system app settings.',
        ),
        tone: NeonNoticeTone.warning,
        actionLabel: tr(context, '应用设置', 'App settings'),
        onAction: () => unawaited(_openAppSettings()),
      );
    }
  }

  Future<void> _openAppSettings() async {
    setState(() => _awaitingSettingsReturn = true);
    final opened = await _bridge.appSettings();
    if (!mounted) return;
    if (!opened) {
      setState(() => _awaitingSettingsReturn = false);
      showNeonToast(
        context,
        tr(context, '无法打开系统应用设置', 'Could not open system app settings'),
        tone: NeonNoticeTone.warning,
      );
    }
  }

  Future<void> _resetOverlayPosition() async {
    if (_resetting) return;
    setState(() => _resetting = true);
    NeonHaptics.trigger(NeonHapticKind.light);
    try {
      final ok = await _bridge.resetOverlay();
      if (!mounted) return;
      if (ok && widget.controller.appearance.islandTop != 5) {
        await mobileSettingsGuard(
          context,
          () => widget.controller.updateAppearance(islandTop: 5),
        );
        if (!mounted || widget.controller.appearance.islandTop != 5) return;
      }
      showNeonToast(
        context,
        ok
            ? tr(context, '已重置悬浮窗默认位置', 'Overlay position reset to default')
            : tr(
                context,
                '当前未能重置悬浮窗位置',
                'Could not reset overlay position right now',
              ),
        tone: ok ? NeonNoticeTone.success : NeonNoticeTone.warning,
      );
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  ({String lyric, String? subtitle, String? trackMeta, String? islandTitle})
  _previewCopy(BuildContext context) {
    final lyrics = widget.lyrics;
    final deck = lyrics.deck;
    final track = deck.current;
    final lines = lyrics.lines;

    String? trackMeta;
    if (track != null) {
      final title = track.title.trim();
      final artist = track.artist.trim();
      if (title.isNotEmpty && artist.isNotEmpty) {
        trackMeta = '$title · $artist';
      } else if (title.isNotEmpty) {
        trackMeta = title;
      }
    }

    if (lines.isNotEmpty) {
      final idx = lyrics.activeIndex(deck.position.value);
      final line = idx >= 0 && idx < lines.length
          ? lines[idx]
          : lines.firstWhere(
              (item) => item.text.trim().isNotEmpty,
              orElse: () => lines.first,
            );
      final text = line.text.trim();
      if (text.isNotEmpty) {
        final extras = [
          lyrics.translationFor(line).trim(),
          lyrics.romanizationFor(line).trim(),
        ].where((s) => s.isNotEmpty).toList();
        return (
          lyric: text,
          subtitle: extras.isEmpty ? null : extras.join('\n'),
          trackMeta: trackMeta,
          islandTitle: text,
        );
      }
    }

    final sampleLyric = tr(
      context,
      '晚风掠过海岸线，旋律此刻正在播放',
      'Evening breeze drifts along the coast',
    );
    final extras = <String>[
      if (lyrics.display.translation)
        tr(context, '译文将与主歌词同步显示', 'Translations appear synced below'),
      if (lyrics.display.romanization)
        tr(context, 'wǎn fēng lüè guò hǎi àn xiàn', 'Romanization preview'),
    ];
    return (
      lyric: sampleLyric,
      subtitle: extras.isEmpty ? null : extras.join('\n'),
      trackMeta:
          trackMeta ?? tr(context, '示例曲目 · XLMusic', 'Preview · XLMusic'),
      islandTitle: track?.title.trim().isNotEmpty == true
          ? track!.title.trim()
          : tr(context, '迷你岛实时歌词', 'Mini Island live lyrics'),
    );
  }

  TextAlign _textAlignFor(String alignment) => switch (alignment) {
    'left' => TextAlign.left,
    'right' => TextAlign.right,
    _ => TextAlign.center,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final canPop = Navigator.of(context).canPop();
    final splitLandscape = metrics.isLandscape && metrics.width >= 640;
    final bottomPad =
        math.max(24.0, metrics.padding.bottom + 16.0) +
        NeonDockInset.of(context);

    return Scaffold(
      key: const ValueKey('mobile-overlay-scaffold'),
      backgroundColor: t.canvas,
      body: Stack(
        fit: StackFit.expand,
        children: [
          NeonAmbientBackdrop(
            primary: t.accent,
            secondary: t.accentSecondary,
            intensity: t.isDark ? 0.11 : 0.055,
          ),
          ListenableBuilder(
            listenable: Listenable.merge([
              widget.controller,
              widget.lyrics,
              widget.lyrics.deck,
            ]),
            builder: (context, _) {
              final appearance = widget.controller.appearance;
              final displaySize = (_draftSize ?? appearance.size).clamp(14, 64);
              final displayOpacity = (_draftOpacity ?? appearance.opacity)
                  .clamp(0, 100);
              final preview = _previewCopy(context);

              final previewCard = _buildPreviewBlock(
                context,
                appearance: appearance,
                size: displaySize,
                opacity: displayOpacity,
                preview: preview,
              );
              final permissionCard = _buildPermissionCard(context, appearance);
              final controls = _buildControlSections(
                context,
                appearance: appearance,
                displaySize: displaySize,
                displayOpacity: displayOpacity,
              );

              if (splitLandscape) {
                return SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      NeonPageHeader(
                        title: tr(
                          context,
                          '悬浮歌词与迷你岛',
                          'Floating Lyrics & Island',
                        ),
                        onBack: canPop
                            ? () => Navigator.of(context).maybePop()
                            : null,
                        backTooltip: tr(context, '返回', 'Back'),
                        actions: [
                          NeonIconPill(
                            key: const ValueKey('mobile-overlay-refresh-btn'),
                            icon: Icons.refresh_rounded,
                            tooltip: tr(
                              context,
                              '检测权限状态',
                              'Recheck permissions',
                            ),
                            onPressed: () => unawaited(_refreshOverlayAccess()),
                          ),
                        ],
                      ),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 4,
                              child: SingleChildScrollView(
                                padding: EdgeInsets.fromLTRB(
                                  pad,
                                  4,
                                  pad / 2,
                                  bottomPad,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: NeonSpacing.sm,
                                  children: [?permissionCard, previewCard],
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 6,
                              child: ListView(
                                padding: EdgeInsets.fromLTRB(
                                  pad / 2,
                                  4,
                                  pad,
                                  bottomPad,
                                ),
                                children: controls,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }

              return CustomScrollView(
                slivers: [
                  NeonSliverHeader(
                    title: tr(context, '悬浮歌词与迷你岛', 'Floating Lyrics & Island'),
                    leading: canPop
                        ? NeonIconPill(
                            key: const ValueKey('mobile-overlay-back'),
                            icon: Icons.arrow_back_ios_new_rounded,
                            iconSize: 18,
                            tooltip: tr(context, '返回', 'Back'),
                            onPressed: () => Navigator.of(context).maybePop(),
                          )
                        : null,
                    actions: [
                      NeonIconPill(
                        key: const ValueKey('mobile-overlay-refresh-btn'),
                        icon: Icons.refresh_rounded,
                        tooltip: tr(context, '检测权限状态', 'Recheck permissions'),
                        onPressed: () => unawaited(_refreshOverlayAccess()),
                      ),
                    ],
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 6, pad, bottomPad),
                    sliver: SliverToBoxAdapter(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: metrics.maxContentWidth,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (permissionCard != null) ...[
                                permissionCard,
                                const SizedBox(height: NeonSpacing.sm),
                              ],
                              previewCard,
                              const SizedBox(height: NeonSpacing.md),
                              ...controls,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget? _buildPermissionCard(
    BuildContext context,
    DesktopAppearance appearance,
  ) {
    final t = context.neon;
    final access = _overlayAccess;

    if (access == false) {
      return Container(
        key: const ValueKey('mobile-overlay-permission-banner'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: t.warningSoft,
          borderRadius: NeonRadius.card,
          border: Border.all(
            color: t.warning.withValues(alpha: t.isDark ? .38 : .32),
            width: 0.9,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: t.warning.withValues(alpha: t.isDark ? .20 : .15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.layers_outlined,
                    size: 20,
                    color: t.warning,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        tr(
                          context,
                          '需要悬浮窗权限',
                          'Overlay permission required',
                        ),
                        style: NeonTypography.bodyLarge(t),
                      ),
                      Text(
                        tr(
                          context,
                          '请授予「显示在其他应用上层」，返回后自动生效。',
                          'Allow "Display over other apps"; activates automatically on return.',
                        ),
                        style: NeonTypography.bodySmall(t)
                            .copyWith(color: t.ink.withValues(alpha: .82)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                NeonPillButton(
                  key: const ValueKey('mobile-overlay-request-permission'),
                  label: tr(context, '前往开启悬浮窗权限', 'Enable overlay permission'),
                  icon: Icons.open_in_new_rounded,
                  compact: true,
                  onPressed: () => unawaited(_requestPermissionManually()),
                ),
                NeonPillButton(
                  key: const ValueKey('mobile-overlay-permission-app-settings'),
                  label: tr(context, '应用设置', 'App settings'),
                  tone: NeonButtonTone.secondary,
                  compact: true,
                  onPressed: () => unawaited(_openAppSettings()),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (access == true) {
      final active = appearance.island || appearance.desktop;
      final statusText = widget.controller.connected
          ? tr(context, '已连接', 'Active')
          : active
          ? tr(context, '播放时显示', 'Shows on playback')
          : tr(context, '未开启', 'Off');

      return Padding(
        key: const ValueKey('mobile-overlay-permission-granted'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Row(
          spacing: 7,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: t.success,
                shape: BoxShape.circle,
              ),
            ),
            Expanded(
              child: Text(
                '${tr(context, '悬浮窗权限已就绪', 'Overlay permission granted')} · $statusText',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.bodySmall(t),
              ),
            ),
          ],
        ),
      );
    }

    return null;
  }

  Widget _buildPreviewBlock(
    BuildContext context, {
    required DesktopAppearance appearance,
    required int size,
    required int opacity,
    required ({
      String lyric,
      String? subtitle,
      String? trackMeta,
      String? islandTitle,
    })
    preview,
  }) {
    final t = context.neon;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr(context, '实时样式预览', 'Live preview'),
                  style: NeonTypography.labelSmall(t)
                      .copyWith(fontSize: 12.5, color: t.muted),
                ),
              ),
              Text(
                '$size sp · $opacity%',
                key: const ValueKey('mobile-overlay-preview-metrics'),
                style: NeonTypography.tabularCaption(t),
              ),
            ],
          ),
        ),
        NeonOverlayPreview(
          key: const ValueKey('mobile-overlay-preview'),
          lyricLine: preview.lyric,
          translationLine: preview.subtitle,
          trackMeta: preview.trackMeta,
          islandTitle: preview.islandTitle,
          showIsland: appearance.island,
          showFloatingLyrics: appearance.desktop,
          showTrackInfo: appearance.info,
          locked: appearance.locked,
          textColor: Color(0xff000000 | appearance.color),
          fontSize: size.toDouble(),
          backgroundOpacity: opacity / 100.0,
          textAlign: _textAlignFor(appearance.alignment),
          lockedLabel: tr(context, '已锁定 · 点击穿透', 'Locked · Touch-through'),
        ),
      ],
    );
  }

  List<Widget> _buildControlSections(
    BuildContext context, {
    required DesktopAppearance appearance,
    required int displaySize,
    required int displayOpacity,
  }) {
    final t = context.neon;
    final lyrics = widget.lyrics;
    final display = lyrics.display;
    final islandTop = _draftIslandTop ?? appearance.islandTop;

    return [
      if (widget.controller.error case final error?) ...[
        Container(
          key: const ValueKey('mobile-overlay-error-banner'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: t.dangerSoft,
            borderRadius: NeonRadius.card,
            border: Border.all(
              color: t.danger.withValues(alpha: t.isDark ? .38 : .30),
              width: 0.85,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Icon(Icons.error_outline_rounded, size: 18, color: t.danger),
              Expanded(
                child: Text(
                  error,
                  style: NeonTypography.bodySmall(t)
                      .copyWith(color: t.danger, height: 1.45),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: NeonSpacing.md),
      ],

      // 1. Mini Island section
      NeonGroupCard(
        title: tr(context, '迷你岛', 'Mini Island'),
        footer: appearance.island && appearance.attachToNotch
            ? tr(
                context,
                '若摄像头遮挡文字，请调大顶部距离或改用悬浮胶囊。',
                'Increase top inset or use floating pill if covered by the camera.',
              )
            : null,
        children: [
          NeonListRow(
            icon: Icons.crop_7_5_rounded,
            title: tr(context, '启用迷你岛', 'Enable Mini Island'),
            trailing: Switch(
              key: const ValueKey('mobile-overlay-island-toggle'),
              value: appearance.island,
              onChanged: (v) => unawaited(
                _toggleOverlayFeature(_PendingOverlayEnable.island, v),
              ),
            ),
            stackedBottom: NeonAnimatedSize(
              child: !appearance.island
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: NeonSegmentedControl<bool>(
                        key: const ValueKey('mobile-overlay-island-style'),
                        selected: appearance.attachToNotch,
                        onChanged: (attached) => unawaited(
                          mobileSettingsGuard(
                            context,
                            () => widget.controller.updateAppearance(
                              attachToNotch: attached,
                            ),
                          ),
                        ),
                        segments: [
                          NeonSegment<bool>(
                            value: false,
                            label: tr(context, '悬浮胶囊', 'Floating pill'),
                            icon: Icons.rounded_corner_rounded,
                          ),
                          NeonSegment<bool>(
                            value: true,
                            label: tr(context, '贴合挖孔', 'Attach to cutout'),
                            icon: Icons.smartphone_rounded,
                          ),
                        ],
                      ),
                    ),
            ),
          ),
          if (appearance.island && appearance.attachToNotch)
            NeonListRow(
              icon: Icons.vertical_align_top_rounded,
              title: tr(context, '顶部距离', 'Top inset'),
              trailing: _TabularReadoutPill(text: '$islandTop dp'),
              stackedBottom: _OverlaySliderBar(
                sliderKey: const ValueKey('mobile-overlay-island-top'),
                value: islandTop.toDouble(),
                min: 0,
                max: 96,
                step: 1,
                semanticValue: '$islandTop dp',
                decreaseTooltip: tr(context, '上移', 'Move up'),
                increaseTooltip: tr(context, '下移', 'Move down'),
                onChanged: (v) => setState(() => _draftIslandTop = v.round()),
                onChangeEnd: (v) async {
                  await mobileSettingsGuard(
                    context,
                    () => widget.controller.updateAppearance(
                      islandTop: v.round(),
                    ),
                  );
                  if (mounted) setState(() => _draftIslandTop = null);
                },
              ),
            ),
          if (appearance.island)
            NeonListRow(
              icon: Icons.screen_rotation_rounded,
              title: tr(context, '横屏时隐藏迷你岛', 'Hide island in landscape'),
              trailing: Switch(
                key: const ValueKey('mobile-overlay-island-landscape'),
                value: appearance.hideIslandLandscape,
                onChanged: (value) => unawaited(
                  mobileSettingsGuard(
                    context,
                    () => widget.controller.updateAppearance(
                      hideIslandLandscape: value,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),

      const SizedBox(height: NeonSpacing.md),

      // 2. System Floating Lyrics section
      NeonGroupCard(
        title: tr(context, '悬浮歌词', 'Floating lyrics'),
        children: [
          NeonListRow(
            icon: Icons.subtitles_outlined,
            title: tr(context, '启用悬浮歌词', 'Enable floating lyrics'),
            trailing: Switch(
              key: const ValueKey('mobile-overlay-desktop-toggle'),
              value: appearance.desktop,
              onChanged: (v) => unawaited(
                _toggleOverlayFeature(_PendingOverlayEnable.desktop, v),
              ),
            ),
          ),
          NeonAnimatedSize(
            child: !appearance.desktop
                ? const SizedBox.shrink()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(
                        height: 0.7,
                        thickness: 0.7,
                        indent: 56,
                        color: t.hairline,
                      ),
                      NeonListRow(
                        icon: Icons.music_note_rounded,
                        title: tr(context, '显示歌名和歌手', 'Show title and artist'),
                        trailing: Switch(
                          key: const ValueKey('mobile-overlay-info-toggle'),
                          value: appearance.info,
                          onChanged: (v) => unawaited(
                            mobileSettingsGuard(
                              context,
                              () => widget.controller.updateAppearance(info: v),
                            ),
                          ),
                        ),
                      ),
                      Divider(
                        height: 0.7,
                        thickness: 0.7,
                        indent: 56,
                        color: t.hairline,
                      ),
                      NeonListRow(
                        icon: appearance.locked
                            ? Icons.lock_outline_rounded
                            : Icons.lock_open_rounded,
                        iconColor: appearance.locked ? t.warning : null,
                        title: tr(context, '锁定穿透', 'Lock touch-through'),
                        subtitle: appearance.locked
                            ? tr(
                                context,
                                '点击穿透，可在此或通知栏解锁',
                                'Touches pass through. Unlock here or via notification.',
                              )
                            : null,
                        trailing: Switch(
                          key: const ValueKey('mobile-overlay-lock-toggle'),
                          value: appearance.locked,
                          onChanged: (v) => unawaited(
                            mobileSettingsGuard(
                              context,
                              () =>
                                  widget.controller.updateAppearance(locked: v),
                            ),
                          ),
                        ),
                      ),
                      Divider(
                        height: 0.7,
                        thickness: 0.7,
                        indent: 56,
                        color: t.hairline,
                      ),
                      NeonListRow(
                        icon: Icons.format_align_center_rounded,
                        title: tr(context, '对齐方式', 'Text alignment'),
                        stackedBottom: NeonSegmentedControl<String>(
                          key: const ValueKey('mobile-overlay-alignment'),
                          selected: appearance.alignment,
                          onChanged: (align) => unawaited(
                            mobileSettingsGuard(
                              context,
                              () => widget.controller.updateAppearance(
                                alignment: align,
                              ),
                            ),
                          ),
                          segments: [
                            NeonSegment<String>(
                              value: 'left',
                              label: tr(context, '左对齐', 'Left'),
                              icon: Icons.format_align_left_rounded,
                            ),
                            NeonSegment<String>(
                              value: 'center',
                              label: tr(context, '居中', 'Center'),
                              icon: Icons.format_align_center_rounded,
                            ),
                            NeonSegment<String>(
                              value: 'right',
                              label: tr(context, '右对齐', 'Right'),
                              icon: Icons.format_align_right_rounded,
                            ),
                          ],
                        ),
                      ),
                      Divider(
                        height: 0.7,
                        thickness: 0.7,
                        indent: 56,
                        color: t.hairline,
                      ),
                      NeonListRow(
                        icon: Icons.palette_outlined,
                        title: tr(context, '歌词颜色', 'Lyric color'),
                        valueText: _colorName(context, appearance.color),
                        stackedBottom: _OverlayColorPicker(
                          selectedHex: appearance.color,
                          onSelect: (hex) => unawaited(
                            mobileSettingsGuard(
                              context,
                              () => widget.controller.updateAppearance(
                                color: hex,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Divider(
                        height: 0.7,
                        thickness: 0.7,
                        indent: 56,
                        color: t.hairline,
                      ),
                      NeonListRow(
                        icon: Icons.text_fields_rounded,
                        title: tr(context, '字号', 'Font size'),
                        trailing: _TabularReadoutPill(text: '$displaySize sp'),
                        stackedBottom: _OverlaySliderBar(
                          sliderKey: const ValueKey(
                            'mobile-overlay-size-slider',
                          ),
                          value: displaySize.toDouble(),
                          min: 14,
                          max: 64,
                          step: 2,
                          semanticValue: '$displaySize sp',
                          decreaseTooltip: tr(context, '减小字号', 'Smaller text'),
                          increaseTooltip: tr(context, '增大字号', 'Larger text'),
                          onChanged: (v) =>
                              setState(() => _draftSize = v.round()),
                          onChangeEnd: (v) {
                            final next = v.round().clamp(14, 64);
                            setState(() => _draftSize = null);
                            unawaited(
                              mobileSettingsGuard(
                                context,
                                () => widget.controller.updateAppearance(
                                  size: next,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      Divider(
                        height: 0.7,
                        thickness: 0.7,
                        indent: 56,
                        color: t.hairline,
                      ),
                      NeonListRow(
                        icon: Icons.opacity_rounded,
                        title: tr(context, '背景不透明度', 'Background opacity'),
                        trailing: _TabularReadoutPill(text: '$displayOpacity%'),
                        stackedBottom: _OverlaySliderBar(
                          sliderKey: const ValueKey(
                            'mobile-overlay-opacity-slider',
                          ),
                          value: displayOpacity.toDouble(),
                          min: 0,
                          max: 100,
                          step: 5,
                          semanticValue: '$displayOpacity%',
                          decreaseTooltip: tr(
                            context,
                            '降低不透明度',
                            'Decrease opacity',
                          ),
                          increaseTooltip: tr(
                            context,
                            '提高不透明度',
                            'Increase opacity',
                          ),
                          onChanged: (v) =>
                              setState(() => _draftOpacity = v.round()),
                          onChangeEnd: (v) {
                            final next = v.round().clamp(0, 100);
                            setState(() => _draftOpacity = null);
                            unawaited(
                              mobileSettingsGuard(
                                context,
                                () => widget.controller.updateAppearance(
                                  opacity: next,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),

      const SizedBox(height: NeonSpacing.md),

      // 3. Real Lyrics Display Sync section
      NeonGroupCard(
        title: tr(context, '歌词内容', 'Lyric content'),
        children: [
          NeonListRow(
            icon: Icons.auto_awesome_rounded,
            title: tr(context, '逐词高亮', 'Word-by-word'),
            trailing: Switch(
              key: const ValueKey('mobile-overlay-words-toggle'),
              value: display.words,
              onChanged: (v) => unawaited(
                mobileSettingsGuard(context, () => lyrics.setDisplay(words: v)),
              ),
            ),
          ),
          NeonListRow(
            icon: Icons.translate_rounded,
            title: tr(context, '歌词译文', 'Translations'),
            trailing: Switch(
              key: const ValueKey('mobile-overlay-translation-toggle'),
              value: display.translation,
              onChanged: (v) => unawaited(
                mobileSettingsGuard(
                  context,
                  () => lyrics.setDisplay(translation: v),
                ),
              ),
            ),
          ),
          NeonListRow(
            icon: Icons.record_voice_over_outlined,
            title: tr(context, '罗马音 / 注音', 'Romanization'),
            trailing: Switch(
              key: const ValueKey('mobile-overlay-romanization-toggle'),
              value: display.romanization,
              onChanged: (v) => unawaited(
                mobileSettingsGuard(
                  context,
                  () => lyrics.setDisplay(romanization: v),
                ),
              ),
            ),
          ),
        ],
      ),

      const SizedBox(height: NeonSpacing.md),

      // 4. Position & System section
      NeonGroupCard(
        title: tr(context, '更多', 'More'),
        footer: tr(
          context,
          '仅同步当前曲目元数据与歌词。',
          'Shares only current track metadata and verified lyrics.',
        ),
        children: [
          NeonListRow(
            key: const ValueKey('mobile-overlay-reset-row'),
            icon: Icons.restart_alt_rounded,
            title: tr(context, '重置悬浮窗位置', 'Reset overlay position'),
            trailing: _resetting
                ? SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: t.accent,
                    ),
                  )
                : null,
            showChevron: !_resetting,
            onTap: _resetting ? null : () => unawaited(_resetOverlayPosition()),
          ),
          NeonListRow(
            key: const ValueKey('mobile-overlay-system-settings-row'),
            icon: Icons.settings_applications_outlined,
            title: tr(context, '系统应用设置', 'System app settings'),
            showChevron: true,
            onTap: () => unawaited(_openAppSettings()),
          ),
        ],
      ),
    ];
  }

  String _colorName(BuildContext context, int hex) {
    for (final preset in _mobileOverlayColors) {
      if (preset.hex == hex) return tr(context, preset.zh, preset.en);
    }
    return '#${hex.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }
}

class _OverlayColorPicker extends StatelessWidget {
  const _OverlayColorPicker({
    required this.selectedHex,
    required this.onSelect,
  });

  final int selectedHex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: 10,
        children: [
          for (final preset in _mobileOverlayColors)
            _OverlayColorOrb(
              key: ValueKey(
                'mobile-overlay-color-${preset.hex.toRadixString(16)}',
              ),
              hex: preset.hex,
              label: tr(context, preset.zh, preset.en),
              selected: selectedHex == preset.hex,
              ringColor: t.accentInk,
              onTap: () => onSelect(preset.hex),
            ),
        ],
      ),
    );
  }
}

class _OverlayColorOrb extends StatelessWidget {
  const _OverlayColorOrb({
    required this.hex,
    required this.label,
    required this.selected,
    required this.ringColor,
    required this.onTap,
    super.key,
  });

  final int hex;
  final String label;
  final bool selected;
  final Color ringColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final fill = Color(0xff000000 | hex);
    final darkFill = fill.computeLuminance() < 0.3;
    final checkColor = darkFill ? Colors.white : const Color(0xff101c28);

    return NeonPress(
      onTap: onTap,
      pressedScale: 0.90,
      haptic: NeonHapticKind.selection,
      selected: selected,
      semanticsLabel: label,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          AnimatedContainer(
            duration: NeonMotion.resolve(context, NeonMotion.quick),
            curve: NeonMotion.easeOut,
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? ringColor : Colors.transparent,
                width: 2,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fill,
                shape: BoxShape.circle,
                border: Border.all(
                  color: darkFill
                      ? Colors.white.withValues(alpha: t.isDark ? .26 : .14)
                      : t.hairlineStrong,
                  width: 0.8,
                ),
              ),
              child: selected
                  ? Icon(Icons.check_rounded, size: 17, color: checkColor)
                  : null,
            ),
          ),
          Text(
            label,
            style: NeonTypography.labelSmall(t)
                .copyWith(fontSize: 10.5, color: selected ? t.ink : t.muted),
          ),
        ],
      ),
    );
  }
}

class _TabularReadoutPill extends StatelessWidget {
  const _TabularReadoutPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Container(
      constraints: const BoxConstraints(minWidth: 56),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.surfaceMuted,
        borderRadius: BorderRadius.circular(NeonRadius.xs),
        border: Border.all(color: t.hairline, width: 0.7),
      ),
      child: Text(
        text,
        style: NeonTypography.tabularCaption(t).copyWith(color: t.accentInk),
      ),
    );
  }
}

class _OverlaySliderBar extends StatelessWidget {
  const _OverlaySliderBar({
    required this.sliderKey,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.semanticValue,
    required this.decreaseTooltip,
    required this.increaseTooltip,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final Key sliderKey;
  final double value;
  final double min;
  final double max;
  final double step;
  final String semanticValue;
  final String decreaseTooltip;
  final String increaseTooltip;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(min, max);
    return Row(
      spacing: 4,
      children: [
        NeonIconPill(
          icon: Icons.remove_rounded,
          size: 36,
          iconSize: 18,
          filled: true,
          tooltip: decreaseTooltip,
          onPressed: clamped <= min
              ? null
              : () => onChangeEnd((clamped - step).clamp(min, max)),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              key: sliderKey,
              min: min,
              max: max,
              value: clamped,
              semanticFormatterCallback: (_) => semanticValue,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
        ),
        NeonIconPill(
          icon: Icons.add_rounded,
          size: 36,
          iconSize: 18,
          filled: true,
          tooltip: increaseTooltip,
          onPressed: clamped >= max
              ? null
              : () => onChangeEnd((clamped + step).clamp(min, max)),
        ),
      ],
    );
  }
}
