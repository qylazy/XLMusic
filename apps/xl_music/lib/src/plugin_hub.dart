import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'account_page.dart';
import 'app_language.dart';
import 'accounts.dart' hide AccountPage;
import 'design.dart';
import 'desktop_lyrics.dart';
import 'lyrics_controller.dart';
import 'motion.dart';
import 'playback.dart';
import 'source_ui.dart';
import 'sources.dart';
import 'updates.dart';

enum _HubSection { sources, lyrics, desktopLyrics, accounts }

enum _PluginOrigin { localPlugin, officialService }

/// Local extensions and built-in services share the same plugin hub.
/// It does not own or dispose any injected controller.
class PluginHub extends StatefulWidget {
  const PluginHub({
    required this.store,
    required this.deck,
    required this.lyrics,
    required this.desktop,
    required this.accounts,
    this.onBack,
    this.pickPluginFile,
    this.onOpenPlatform,
    this.onOpenFavorites,
    this.onOpenPlaylists,
    this.onOpenPlaylistDetail,
    super.key,
  });

  final SourceStore store;
  final Deck deck;
  final LyricsController lyrics;
  final DesktopLyricsController desktop;
  final AccountController accounts;
  final Future<File?> Function()? pickPluginFile;
  final OpenPluginPlatform? onOpenPlatform;
  final VoidCallback? onBack;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;
  final ValueChanged<AccountItem>? onOpenPlaylistDetail;

  @override
  State<PluginHub> createState() => _PluginHubState();
}

class _PluginHubState extends State<PluginHub> {
  _HubSection _section = _HubSection.sources;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final lowHeight = size.height < 520;
    final compact = size.width < 700 || lowHeight;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsDetailHeading(
          title: tr(context, '插件中心', 'Plugins'),
          onBack: widget.onBack,
        ),
        SizedBox(height: compact ? 8 : 16),
        _HubTabBar(
          selected: _section,
          compact: compact,
          lyrics: widget.lyrics,
          desktop: widget.desktop,
          accounts: widget.accounts,
          onSelect: (next) {
            if (_section != next) setState(() => _section = next);
          },
        ),
        SizedBox(height: compact ? 12 : 20),
        Expanded(
          child: PageFadeSlide(
            duration: Motion.menu,
            child: KeyedSubtree(
              key: ValueKey(_section),
              child: switch (_section) {
                _HubSection.sources => SourcesSection(
                  store: widget.store,
                  deck: widget.deck,
                  embedded: true,
                  pickPluginFile: widget.pickPluginFile,
                  onOpenPlatform: widget.onOpenPlatform,
                ),
                _HubSection.lyrics => _LyricsPluginsSection(
                  controller: widget.lyrics,
                ),
                _HubSection.desktopLyrics => _DesktopLyricsPluginSection(
                  controller: widget.desktop,
                ),
                _HubSection.accounts => _AccountsPluginSection(
                  controller: widget.accounts,
                  compact: compact,
                  onOpenFavorites: widget.onOpenFavorites,
                  onOpenPlaylists: widget.onOpenPlaylists,
                  onOpenPlaylistDetail: widget.onOpenPlaylistDetail,
                ),
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _HubTabBar extends StatelessWidget {
  const _HubTabBar({
    required this.selected,
    required this.compact,
    required this.lyrics,
    required this.desktop,
    required this.accounts,
    required this.onSelect,
  });

  final _HubSection selected;
  final bool compact;
  final LyricsController lyrics;
  final DesktopLyricsController desktop;
  final AccountController accounts;
  final ValueChanged<_HubSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: Listenable.merge([lyrics, desktop, accounts]),
      builder: (context, _) {
        final lyricsEnabled = LyricSource.values.where(lyrics.enabled).length;
        final accountsInstalled = accounts.loaded
            ? accounts.states.where((s) => s.installed).length
            : 0;
        final accountsAuthorized = accounts.loaded
            ? accounts.states
                  .where((s) => s.installed && s.enabled && s.authorized)
                  .length
            : 0;
        final desktopDotColor = !desktop.installed
            ? null
            : desktop.connected
            ? p.accent
            : desktop.enabled
            ? p.accentWarm
            : p.subtle;

        final tabs = [
          (
            label: tr(context, '本地插件', 'Plugins'),
            icon: Icons.extension_outlined,
            badge: null,
            dot: null,
          ),
          (
            label: tr(context, '歌词源', 'Lyrics'),
            icon: Icons.lyrics_outlined,
            badge: lyricsEnabled > 0
                ? '$lyricsEnabled/${LyricSource.values.length}'
                : null,
            dot: null,
          ),
          (
            label: tr(context, '歌词桌面', 'Desktop'),
            icon: Icons.subtitles_outlined,
            badge: null,
            dot: desktopDotColor,
          ),
          (
            label: tr(context, '平台账号', 'Accounts'),
            icon: Icons.account_circle_outlined,
            badge: accountsInstalled > 0 ? '$accountsInstalled' : null,
            dot: accountsAuthorized > 0 ? p.accent : null,
          ),
        ];
        return LayoutBuilder(
          builder: (context, constraints) {
            final available = constraints.maxWidth - 8;
            final textSize = MediaQuery.textScalerOf(context).scale(13);
            final longest = tabs
                .map((tab) {
                  final painter = TextPainter(
                    text: TextSpan(
                      text: tab.label,
                      style: TextStyle(
                        fontSize: textSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    textDirection: Directionality.of(context),
                    maxLines: 1,
                  )..layout();
                  final width = painter.width.ceilToDouble();
                  painter.dispose();
                  return width;
                })
                .reduce(math.max);
            final showBadges = available >= (longest + 88) * tabs.length;
            final showIcons = available >= (longest + 38) * tabs.length;
            final segment = (available / tabs.length).clamp(
              longest + 12,
              longest +
                  (showBadges
                      ? 92
                      : showIcons
                      ? 52
                      : 20),
            );
            final height = math.max(compact ? 32.0 : 36.0, textSize * 1.45 + 8);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Container(
                decoration: BoxDecoration(
                  color: p.panelMuted,
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.all(4),
                child: Stack(
                  children: [
                    IgnorePointer(
                      child: SlidingIndicator(
                        index: selected.index,
                        count: tabs.length,
                        width: segment,
                        height: height,
                        color: p.panel,
                        markerKey: const ValueKey('hub-section-highlight'),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (index, tab) in tabs.indexed)
                          Semantics(
                            selected: selected.index == index,
                            child: SizedBox(
                              width: segment,
                              height: height,
                              child: TextButton(
                                style: actionButtonStyle.copyWith(
                                  padding: const WidgetStatePropertyAll(
                                    EdgeInsets.zero,
                                  ),
                                  overlayColor: WidgetStateProperty.resolveWith(
                                    (states) =>
                                        states.contains(WidgetState.focused) ||
                                            states.contains(WidgetState.pressed)
                                        ? p.accent.withValues(alpha: .14)
                                        : p.accent.withValues(alpha: 0),
                                  ),
                                  foregroundColor:
                                      WidgetStateProperty.resolveWith(
                                        (states) =>
                                            selected.index == index ||
                                                states.contains(
                                                  WidgetState.hovered,
                                                )
                                            ? p.accentInk
                                            : p.muted,
                                      ),
                                ),
                                onPressed: () =>
                                    onSelect(_HubSection.values[index]),
                                child: Row(
                                  spacing: 6,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (showIcons) Icon(tab.icon, size: 16),
                                    Text(
                                      tab.label,
                                      maxLines: 1,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (showBadges && tab.badge != null)
                                      Text(
                                        tab.badge!,
                                        style: TextStyle(
                                          color: p.subtle,
                                          fontSize: 11,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    if (showBadges && tab.dot != null)
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: tab.dot,
                                        ),
                                        child: const SizedBox.square(
                                          dimension: 6,
                                        ),
                                      ),
                                  ],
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
          },
        );
      },
    );
  }
}

class _OriginBadge extends StatelessWidget {
  const _OriginBadge({
    required this.origin,
    required this.detail,
    this.compact = false,
  });

  final _PluginOrigin origin;
  final String detail;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isOfficial = origin == _PluginOrigin.officialService;
    final fg = isOfficial
        ? (p.isDark
              ? p.accentSecondary
              : Color.lerp(p.accentSecondary, p.ink, .16)!)
        : p.accentInk;
    final bg = isOfficial
        ? p.accentSecondary.withValues(alpha: p.isDark ? .16 : .10)
        : p.accentSoft;
    final border = isOfficial
        ? p.accentSecondary.withValues(alpha: p.isDark ? .34 : .26)
        : p.accent.withValues(alpha: p.isDark ? .34 : .24);
    final label = isOfficial ? '官方服务' : '本地插件';

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 9.5,
        vertical: compact ? 3 : 3.5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isOfficial ? Icons.public_rounded : Icons.memory_rounded,
            size: compact ? 12.5 : 13,
            color: fg,
          ),
          const SizedBox(width: 4.5),
          Text(
            detail.isEmpty ? label : '$label · $detail',
            style: TextStyle(
              fontSize: compact ? 11 : 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Tab 2: 6 Official Lyric Sources
// =============================================================================

class _LyricsPluginsSection extends StatefulWidget {
  const _LyricsPluginsSection({required this.controller});

  final LyricsController controller;

  @override
  State<_LyricsPluginsSection> createState() => _LyricsPluginsSectionState();
}

class _LyricsPluginsSectionState extends State<_LyricsPluginsSection> {
  bool _configuring = false;
  bool _dialogOpen = false;

  Future<void> _runConfig(Future<void> Function() action) async {
    if (_configuring) return;
    setState(() => _configuring = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _configuring = false);
    }
  }

  Future<void> _installSources(List<LyricSource> targets) async {
    if (_configuring || _dialogOpen || targets.isEmpty) return;
    _dialogOpen = true;
    bool? approved;
    try {
      approved = await _showInstallLyricSourcesDialog(
        context,
        widget.controller,
        targets,
      );
    } finally {
      _dialogOpen = false;
    }
    if (approved == true && mounted) {
      await _runConfig(() => widget.controller.install(targets));
    }
  }

  Future<void> _uninstallSource(LyricSource source) async {
    if (_configuring || _dialogOpen) return;
    _dialogOpen = true;
    bool? confirmed;
    try {
      confirmed = await _showUninstallLyricSourceDialog(context, source);
    } finally {
      _dialogOpen = false;
    }
    if (confirmed == true && mounted) {
      await _runConfig(() => widget.controller.uninstall(source));
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 700 || size.height < 500;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final p = context.palette;
        final allSources = LyricSource.values;
        final installedCount = allSources.where(controller.installed).length;
        final enabledCount = allSources.where(controller.enabled).length;
        final missing = [
          for (final s in allSources)
            if (!controller.installed(s)) s,
        ];

        return ListView(
          padding: EdgeInsets.only(bottom: compact ? 16 : 24),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 740),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _OriginBadge(
                                origin: _PluginOrigin.officialService,
                                detail: '公开歌词接口',
                                compact: compact,
                              ),
                              Text(
                                '已安装 $installedCount / ${allSources.length} · 已启用 $enabledCount',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: p.muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              _VersionChip(
                                label: '内置 ${Updates.version}',
                                compact: compact,
                              ),
                            ],
                          ),
                        ),
                        if (missing.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          TactilePress(
                            enabled: !_configuring,
                            pressedScale: 0.96,
                            child: FilledButton.icon(
                              style: actionButtonStyle,
                              onPressed: _configuring
                                  ? null
                                  : () => unawaited(_installSources(missing)),
                              icon: const Icon(
                                Icons.download_rounded,
                                size: 16,
                              ),
                              label: Text(
                                missing.length == allSources.length
                                    ? '一键安装全部'
                                    : '安装其余 ${missing.length} 个',
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '所有歌词源初始均未安装，可按需独立授权、启停或卸载。安装后会直连对应允许域名并仅发送歌曲公开元数据，音频文件与本地路径留在设备上。',
                      style: TextStyle(
                        fontSize: 12,
                        color: p.muted,
                        height: 1.48,
                      ),
                    ),
                    SizedBox(
                      height: 8,
                      child: _configuring || controller.busy
                          ? Align(
                              alignment: Alignment.bottomCenter,
                              child: InlineBusyIndicator(
                                label: tr(
                                  context,
                                  '正在更新歌词源',
                                  'Updating lyrics sources',
                                ),
                              ),
                            )
                          : null,
                    ),
                    if (controller.message.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _HubNoticeBanner(
                        text: controller.message,
                        isDanger: controller.failures.isNotEmpty,
                      ),
                    ],
                    SizedBox(height: compact ? 10 : 14),
                    for (final source in allSources) ...[
                      _HubLyricSourceCard(
                        source: source,
                        installed: controller.installed(source),
                        enabled: controller.enabled(source),
                        domains: controller.domains(source).toList()..sort(),
                        failure: controller.failures[source],
                        busy: _configuring,
                        compact: compact,
                        onInspect: () => unawaited(
                          _showLyricPermissionDetails(
                            context,
                            source,
                            controller.domains(source).toList()..sort(),
                          ),
                        ),
                        onInstall: () => unawaited(_installSources([source])),
                        onToggle: (value) => unawaited(
                          _runConfig(
                            () => controller.setEnabled(source, value),
                          ),
                        ),
                        onUninstall: () => unawaited(_uninstallSource(source)),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HubLyricSourceCard extends StatelessWidget {
  const _HubLyricSourceCard({
    required this.source,
    required this.installed,
    required this.enabled,
    required this.domains,
    required this.failure,
    required this.busy,
    required this.compact,
    required this.onInspect,
    required this.onInstall,
    required this.onToggle,
    required this.onUninstall,
  });

  final LyricSource source;
  final bool installed;
  final bool enabled;
  final List<String> domains;
  final String? failure;
  final bool busy;
  final bool compact;
  final VoidCallback onInspect;
  final VoidCallback onInstall;
  final ValueChanged<bool> onToggle;
  final VoidCallback onUninstall;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final active = installed && enabled;
    final statusLabel = !installed
        ? '未安装'
        : enabled
        ? '已启用'
        : '已停用';
    final statusColor = active
        ? p.accentInk
        : installed
        ? p.muted
        : p.subtle;
    final statusBg = active ? p.accentSoft : p.panelMuted;

    return AnimatedContainer(
      duration: Motion.duration(context, Motion.fast),
      padding: EdgeInsets.all(compact ? 12 : 16),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: active
              ? p.accent.withValues(alpha: p.isDark ? .34 : .26)
              : p.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AnimatedContainer(
                duration: Motion.duration(context, Motion.normal),
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? p.accent
                      : installed
                      ? p.subtle
                      : Colors.transparent,
                  border: installed
                      ? null
                      : Border.all(color: p.subtle, width: 1.4),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Wrap(
                  spacing: 7,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      source.label,
                      style: TextStyle(
                        fontSize: compact ? 14 : 15,
                        fontWeight: FontWeight.w700,
                        color: p.ink,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: active
                              ? p.accent.withValues(alpha: .24)
                              : p.line,
                        ),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: statusColor,
                        ),
                      ),
                    ),
                    _VersionChip(
                      label: '官方内置 · ${Updates.version}',
                      compact: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (!installed)
                TactilePress(
                  enabled: !busy,
                  pressedScale: 0.95,
                  child: OutlinedButton(
                    style: actionButtonStyle,
                    onPressed: busy ? null : onInstall,
                    child: const Text('安装'),
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(value: enabled, onChanged: busy ? null : onToggle),
                    Tooltip(
                      message: '卸载「${source.label}」',
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: busy ? null : onUninstall,
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: busy ? p.subtle : p.muted,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    if (domains.isEmpty)
                      Text(
                        '无额外域名',
                        style: TextStyle(fontSize: 11.5, color: p.subtle),
                      )
                    else
                      for (final domain in domains)
                        _HubDomainChip(domain: domain, compact: compact),
                  ],
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  foregroundColor: p.muted,
                  textStyle: const TextStyle(
                    fontFamily: 'PingFang SC',
                    fontFamilyFallback: musicFontFallback,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: onInspect,
                child: const Text('权限详情'),
              ),
            ],
          ),
          if (failure != null && failure!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            _HubNoticeBanner(text: failure!, isDanger: true),
          ],
        ],
      ),
    );
  }
}

Future<bool?> _showInstallLyricSourcesDialog(
  BuildContext context,
  LyricsController controller,
  List<LyricSource> targets,
) {
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 520 || screen.height < 500;
  final isAll = targets.length == LyricSource.values.length;

  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 14 : 28,
          vertical: tight ? 12 : 24,
        ),
        title: Text(
          targets.length == 1
              ? '安装「${targets.single.label}」歌词源？'
              : isAll
              ? '一键安装全部 ${targets.length} 个歌词源？'
              : '安装 ${targets.length} 个歌词源？',
          style: TextStyle(fontSize: tight ? 16 : 18),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 460,
            maxHeight: (screen.height * (tight ? 0.42 : 0.54)).clamp(
              120.0,
              420.0,
            ),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(tight ? 10 : 12),
                  decoration: BoxDecoration(
                    color: p.accentWarm.withValues(alpha: p.isDark ? .13 : .08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: p.accentWarm.withValues(alpha: .30),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.public_rounded, size: 17, color: p.accentWarm),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '安装后，播放歌曲时会直连已启用的歌词源，按需发送歌名、歌手、录音时长或搜索词。音频文件和本地路径留在设备上。',
                          style: TextStyle(
                            fontSize: tight ? 12 : 13,
                            color: p.ink,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: tight ? 10 : 14),
                Text(
                  targets.length == 1 ? '允许访问的域名' : '即将安装的歌词源及允许访问的域名',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.muted,
                  ),
                ),
                const SizedBox(height: 8),
                for (final source in targets) ...[
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.all(tight ? 8 : 10),
                    decoration: BoxDecoration(
                      color: p.panelMuted.withValues(
                        alpha: p.isDark ? .65 : .80,
                      ),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: p.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (targets.length > 1) ...[
                          Text(
                            source.label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        Wrap(
                          spacing: 5,
                          runSpacing: 5,
                          children: [
                            for (final d
                                in controller.domains(source).toList()..sort())
                              _HubDomainChip(domain: d, compact: tight),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (source != targets.last) const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(targets.length == 1 ? '同意并安装' : '同意并安装全部'),
          ),
        ],
      );
    },
  );
}

Future<bool?> _showUninstallLyricSourceDialog(
  BuildContext context,
  LyricSource source,
) {
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 520 || screen.height < 500;
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 14 : 28,
          vertical: tight ? 12 : 24,
        ),
        title: Text('卸载「${source.label}」？'),
        content: Text('卸载后将不再连接「${source.label}」查询歌词，之后随时可以重新安装。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: p.onDanger,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('卸载'),
          ),
        ],
      );
    },
  );
}

Future<void> _showLyricPermissionDetails(
  BuildContext context,
  LyricSource source,
  List<String> domains,
) {
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 520 || screen.height < 500;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 14 : 28,
          vertical: tight ? 12 : 24,
        ),
        title: Text(
          '${source.label} · 权限详情',
          style: TextStyle(fontSize: tight ? 16 : 18),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 440,
            maxHeight: (screen.height * (tight ? 0.44 : 0.56)).clamp(
              120.0,
              420.0,
            ),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    const _OriginBadge(
                      origin: _PluginOrigin.officialService,
                      detail: '内置歌词源',
                      compact: true,
                    ),
                    _VersionChip(
                      label: '随应用版本 ${Updates.version}',
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '启用后，仅按需向下方白名单域名发送歌名、歌手、专辑、录音时长或你输入的搜索词。音频文件和本地路径始终留在设备上，不发送任何平台账号凭据。',
                  style: TextStyle(fontSize: 13, color: p.muted, height: 1.5),
                ),
                const SizedBox(height: 12),
                Text(
                  '允许访问的域名',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.muted,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (domains.isEmpty)
                      Text(
                        '无额外域名',
                        style: TextStyle(fontSize: 12, color: p.subtle),
                      )
                    else
                      for (final d in domains) _HubDomainChip(domain: d),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      );
    },
  );
}

// =============================================================================
// Tab 3: Desktop Lyrics Local Companion Plugin
// =============================================================================

class _DesktopLyricsPluginSection extends StatefulWidget {
  const _DesktopLyricsPluginSection({required this.controller});

  final DesktopLyricsController controller;

  @override
  State<_DesktopLyricsPluginSection> createState() =>
      _DesktopLyricsPluginSectionState();
}

class _DesktopLyricsPluginSectionState
    extends State<_DesktopLyricsPluginSection> {
  bool _busy = false;
  bool _dialogOpen = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installWithConsent() async {
    if (_busy || _dialogOpen) return;
    _dialogOpen = true;
    bool? approved;
    try {
      approved = await _showDesktopLyricsConsentDialog(context);
    } finally {
      _dialogOpen = false;
    }
    if (approved == true && mounted) {
      await _run(() => widget.controller.install());
    }
  }

  Future<void> _confirmUninstall() async {
    if (_busy || _dialogOpen) return;
    final screen = MediaQuery.sizeOf(context);
    final tight = screen.width < 520 || screen.height < 500;
    _dialogOpen = true;
    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final p = dialogContext.palette;
          return AlertDialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: tight ? 14 : 28,
              vertical: tight ? 12 : 24,
            ),
            title: const Text('卸载「歌词桌面」？'),
            content: const Text('卸载后将立即停止向本地配套进程发送歌曲与歌词数据，并移除本机授权配置。随时可以重新安装。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: p.danger,
                  foregroundColor: p.onDanger,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('卸载'),
              ),
            ],
          );
        },
      );
    } finally {
      _dialogOpen = false;
    }
    if (confirmed == true && mounted) {
      await _run(() => widget.controller.uninstall());
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 700 || size.height < 500;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final p = context.palette;
        final installed = controller.installed;
        final enabled = controller.enabled;
        final connected = controller.connected;
        final error = controller.error;

        final (
          String statusLabel,
          Color dotColor,
          Color chipFg,
          Color chipBg,
        ) = !installed
            ? ('未安装', Colors.transparent, p.subtle, p.panelMuted)
            : !enabled
            ? ('已安装 · 已停用', p.subtle, p.muted, p.panelMuted)
            : connected
            ? ('已连接', p.accent, p.accentInk, p.accentSoft)
            : (
                '已启用 · 等待连接',
                p.accentWarm,
                p.isDark ? p.accentWarm : Color.lerp(p.accentWarm, p.ink, .18)!,
                p.accentWarm.withValues(alpha: p.isDark ? .16 : .10),
              );

        return ListView(
          padding: EdgeInsets.only(bottom: compact ? 16 : 24),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 740),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _OriginBadge(
                          origin: _PluginOrigin.localPlugin,
                          detail: '应用内置签名配套进程',
                          compact: compact,
                        ),
                        _VersionChip(
                          label: '内置 ${Updates.version}',
                          compact: compact,
                        ),
                      ],
                    ),
                    SizedBox(height: compact ? 10 : 14),
                    SizedBox(
                      height: 8,
                      child: _busy
                          ? Align(
                              alignment: Alignment.topCenter,
                              child: InlineBusyIndicator(
                                label: tr(
                                  context,
                                  '正在更新歌词桌面',
                                  'Updating desktop lyrics',
                                ),
                              ),
                            )
                          : null,
                    ),
                    // Primary Status & Action Card
                    Container(
                      padding: EdgeInsets.all(compact ? 14 : 18),
                      decoration: BoxDecoration(
                        color: p.panel,
                        borderRadius: BorderRadius.circular(17),
                        border: Border.all(
                          color: connected
                              ? p.accent.withValues(alpha: p.isDark ? .38 : .28)
                              : p.line,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: dotColor,
                                  border: installed
                                      ? null
                                      : Border.all(color: p.subtle, width: 1.5),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 5,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      '歌词桌面',
                                      style: TextStyle(
                                        fontSize: compact ? 15 : 16,
                                        fontWeight: FontWeight.w700,
                                        color: p.ink,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: chipBg,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: connected
                                              ? p.accent.withValues(alpha: .28)
                                              : p.line,
                                        ),
                                      ),
                                      child: Text(
                                        statusLabel,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: chipFg,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (installed)
                                Switch(
                                  value: enabled,
                                  onChanged: _busy
                                      ? null
                                      : (v) => unawaited(
                                          _run(() => controller.setEnabled(v)),
                                        ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '通过应用包内签名的本地配套进程（xl-lyrics-desktop）实时同步歌曲信息、播放时钟、行词时间轴与译文。',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: p.muted,
                              height: 1.5,
                            ),
                          ),
                          if (installed && !enabled) ...[
                            const SizedBox(height: 8),
                            Text(
                              '已记录本机安装授权，打开右上角开关即可启动歌词桌面进程。',
                              style: TextStyle(
                                fontSize: 12,
                                color: p.accentInk,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                          if (error != null && error.trim().isNotEmpty) ...[
                            const SizedBox(height: 10),
                            _HubNoticeBanner(text: error, isDanger: !connected),
                          ],
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (!installed)
                                TactilePress(
                                  enabled: !_busy,
                                  pressedScale: 0.96,
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      minimumSize: Size(0, compact ? 36 : 40),
                                      padding: EdgeInsets.symmetric(
                                        horizontal: compact ? 14 : 16,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(11),
                                      ),
                                    ),
                                    onPressed: _busy
                                        ? null
                                        : () =>
                                              unawaited(_installWithConsent()),
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 17,
                                    ),
                                    label: const Text('安装歌词桌面'),
                                  ),
                                )
                              else
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: p.danger,
                                    side: BorderSide(
                                      color: p.danger.withValues(alpha: .38),
                                    ),
                                    minimumSize: Size(0, compact ? 34 : 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  onPressed: _busy
                                      ? null
                                      : () => unawaited(_confirmUninstall()),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('卸载'),
                                ),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  minimumSize: Size(0, compact ? 34 : 36),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  foregroundColor: p.muted,
                                ),
                                onPressed: () => unawaited(
                                  _showDesktopLyricsConsentDialog(
                                    context,
                                    readOnly: true,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.verified_user_outlined,
                                  size: 15,
                                ),
                                label: const Text('查看权限说明'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Always-visible Privacy & IPC Boundary Card
                    Container(
                      padding: EdgeInsets.all(compact ? 13 : 16),
                      decoration: BoxDecoration(
                        color: p.panelMuted.withValues(
                          alpha: p.isDark ? .60 : .78,
                        ),
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(color: p.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '权限与数据边界',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 10),
                          const _DesktopBoundaryItem(
                            icon: Icons.terminal_rounded,
                            title: '仅发往本地配套进程',
                            detail: '通过本机标准输入输出管道（stdio）将数据发送给应用包内签名的 xl-lyrics-desktop 配套进程，仅含歌名、歌手、播放时钟、播放状态与歌词时间轴/译文。',
                          ),
                          const SizedBox(height: 8),
                          const _DesktopBoundaryItem(
                            icon: Icons.lock_outline_rounded,
                            title: '不发送本地路径与凭据',
                            detail: '不传递任何本地文件路径、音频文件或音乐平台账号与钥匙串凭据。',
                          ),
                          const SizedBox(height: 8),
                          const _DesktopBoundaryItem(
                            icon: Icons.wifi_off_rounded,
                            title: '无网络访问',
                            detail: '仅限本机进程通信，不发起任何联网请求；停用或卸载后会立即终止发送。',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DesktopBoundaryItem extends StatelessWidget {
  const _DesktopBoundaryItem({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 15, color: p.accentInk),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: TextStyle(fontSize: 11.5, color: p.muted, height: 1.45),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<bool?> _showDesktopLyricsConsentDialog(
  BuildContext context, {
  bool readOnly = false,
}) {
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 520 || screen.height < 500;

  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 14 : 28,
          vertical: tight ? 12 : 24,
        ),
        title: Text(
          readOnly ? '歌词桌面 · 权限说明' : '安装「歌词桌面」？',
          style: TextStyle(fontSize: tight ? 16 : 18),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 460,
            maxHeight: (screen.height * (tight ? 0.42 : 0.54)).clamp(
              120.0,
              420.0,
            ),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    const _OriginBadge(
                      origin: _PluginOrigin.localPlugin,
                      detail: '本地配套进程',
                      compact: true,
                    ),
                    _VersionChip(
                      label: '随应用版本 ${Updates.version}',
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(tight ? 10 : 12),
                  decoration: BoxDecoration(
                    color: p.accentSoft.withValues(alpha: p.isDark ? .42 : .65),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.accent.withValues(alpha: .28)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _DesktopBoundaryItem(
                        icon: Icons.terminal_rounded,
                        title: '仅发往本地配套进程',
                        detail: '授权后，播放歌曲时仅向本机签名的 xl-lyrics-desktop 配套进程发送歌曲标题、歌手、播放时钟、播放状态、歌词行词时间与译文。',
                      ),
                      const SizedBox(height: 8),
                      const _DesktopBoundaryItem(
                        icon: Icons.lock_outline_rounded,
                        title: '无路径、无凭据',
                        detail: '不发送本地文件路径、音频文件、平台账号令牌或任何钥匙串凭据。',
                      ),
                      const SizedBox(height: 8),
                      const _DesktopBoundaryItem(
                        icon: Icons.wifi_off_rounded,
                        title: '无网络访问',
                        detail: '不发起任何网络连接；停用或卸载后立即中断数据发送。',
                      ),
                    ],
                  ),
                ),
                if (!readOnly) ...[
                  const SizedBox(height: 10),
                  Text(
                    '安装仅记录本地授权配置，不会立即启动进程；安装完成后可在页面中手动开启或停用。',
                    style: TextStyle(
                      fontSize: 12,
                      color: p.muted,
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: readOnly
            ? [
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('关闭'),
                ),
              ]
            : [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('同意并安装'),
                ),
              ],
      );
    },
  );
}

// =============================================================================
// Tab 4: Official Platform Accounts (embeds AccountPage)
// =============================================================================

class _AccountsPluginSection extends StatelessWidget {
  const _AccountsPluginSection({
    required this.controller,
    required this.compact,
    this.onOpenFavorites,
    this.onOpenPlaylists,
    this.onOpenPlaylistDetail,
  });

  final AccountController controller;
  final bool compact;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;
  final ValueChanged<AccountItem>? onOpenPlaylistDetail;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _OriginBadge(
              origin: _PluginOrigin.officialService,
              detail: '平台授权与原生隔离窗口',
              compact: compact,
            ),
            Text(
              '支持应用内扫码登录，点播权限由各平台提供。',
              style: TextStyle(fontSize: 11.5, color: p.muted),
            ),
          ],
        ),
        SizedBox(height: compact ? 8 : 10),
        Expanded(
          child: AccountPage(
            controller: controller,
            onOpenFavorites: onOpenFavorites,
            onOpenPlaylists: onOpenPlaylists,
            onOpenPlaylistDetail: onOpenPlaylistDetail,
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// Shared Small Visual Primitives
// =============================================================================

class _VersionChip extends StatelessWidget {
  const _VersionChip({required this.label, this.compact = false});

  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6.5 : 7.5,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: p.line),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: compact ? 10.5 : 11,
          color: p.muted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _HubDomainChip extends StatelessWidget {
  const _HubDomainChip({required this.domain, this.compact = false});

  final String domain;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 8.5,
        vertical: compact ? 2.5 : 3.5,
      ),
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: p.line),
      ),
      child: Text(
        domain,
        style: TextStyle(
          fontSize: compact ? 10.5 : 11.5,
          color: p.muted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _HubNoticeBanner extends StatelessWidget {
  const _HubNoticeBanner({required this.text, required this.isDanger});

  final String text;
  final bool isDanger;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final tone = isDanger ? p.danger : p.accentWarm;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: p.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tone.withValues(alpha: .30)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isDanger ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: 15,
            color: tone,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, color: p.ink, height: 1.42),
            ),
          ),
        ],
      ),
    );
  }
}
