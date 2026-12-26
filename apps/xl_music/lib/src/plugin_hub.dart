import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'account_page.dart';
import 'app_language.dart';
import 'accounts.dart' hide AccountPage;
import 'cloud_playback.dart';
import 'design.dart';
import 'lyric_source_names.dart';
import 'lyrics_controller.dart';
import 'motion.dart';
import 'playback.dart';
import 'source_ui.dart';
import 'sources.dart';
import 'updates.dart';

enum _HubSection { sources, lyrics, accounts }

/// Local extensions and built-in services share the same plugin hub.
/// It does not own or dispose any injected controller.
class PluginHub extends StatefulWidget {
  const PluginHub({
    required this.store,
    required this.deck,
    required this.lyrics,
    required this.accounts,
    this.onBack,
    this.pickPluginFile,
    this.onOpenPlatform,
    this.onOpenFavorites,
    this.onOpenPlaylists,
    this.cloudPlayback,
    this.onOpenPlaylistDetail,
    super.key,
  });

  final SourceStore store;
  final Deck deck;
  final LyricsController lyrics;
  final AccountController accounts;
  final Future<File?> Function()? pickPluginFile;
  final OpenPluginPlatform? onOpenPlatform;
  final VoidCallback? onBack;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;
  final CloudPlayback? cloudPlayback;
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
          accounts: widget.accounts,
          onSelect: (next) {
            if (_section != next) setState(() => _section = next);
          },
        ),
        SizedBox(height: compact ? 12 : 20),
        Expanded(
          child: PageFadeSlide(
            duration: Motion.page,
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
                _HubSection.accounts => _AccountsPluginSection(
                  controller: widget.accounts,
                  compact: compact,
                  onOpenFavorites: widget.onOpenFavorites,
                  onOpenPlaylists: widget.onOpenPlaylists,
                  cloudPlayback: widget.cloudPlayback,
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
    required this.accounts,
    required this.onSelect,
  });

  final _HubSection selected;
  final bool compact;
  final LyricsController lyrics;
  final AccountController accounts;
  final ValueChanged<_HubSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: Listenable.merge([lyrics, accounts]),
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
                  border: Border.all(color: p.line),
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
  const _OriginBadge({required this.detail, this.compact = false});

  final String detail;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = p.isDark
        ? p.accentSecondary
        : Color.lerp(p.accentSecondary, p.ink, .16)!;
    final bg = p.accentSecondary.withValues(alpha: p.isDark ? .16 : .10);
    final border = p.accentSecondary.withValues(alpha: p.isDark ? .34 : .26);
    final label = tr(context, '官方插件', 'Official plugin');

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
          Icon(Icons.public_rounded, size: compact ? 12.5 : 13, color: fg),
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
                constraints: const BoxConstraints(maxWidth: 860),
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
                                detail: tr(
                                  context,
                                  '公开歌词接口',
                                  'Public lyrics API',
                                ),
                                compact: compact,
                              ),
                              Text(
                                tr(
                                  context,
                                  '已安装 $installedCount / ${allSources.length} · 已启用 $enabledCount',
                                  'Installed $installedCount / ${allSources.length} · $enabledCount enabled',
                                ),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: p.muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              _VersionChip(
                                label: tr(
                                  context,
                                  '内置 ${Updates.version}',
                                  'Built in · ${Updates.version}',
                                ),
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
                                    ? tr(context, '一键安装全部', 'Install all')
                                    : tr(
                                        context,
                                        '安装其余 ${missing.length} 个',
                                        'Install ${missing.length} more',
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr(
                        context,
                        '所有歌词源初始均未安装，可按需独立授权、启停或卸载。安装后会直连对应允许域名并仅发送歌曲公开元数据，音频文件与本地路径留在设备上。',
                        'Choose which sources to enable. They receive public song metadata at the listed domains. Audio and local paths stay on this device.',
                      ),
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
        ? tr(context, '未安装', 'Not installed')
        : enabled
        ? tr(context, '已启用', 'Enabled')
        : tr(context, '已停用', 'Disabled');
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
                      source.labelFor(context),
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
                      label: tr(
                        context,
                        '官方插件 · ${Updates.version}',
                        'Official plugin · ${Updates.version}',
                      ),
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
                    child: Text(tr(context, '安装', 'Install')),
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(value: enabled, onChanged: busy ? null : onToggle),
                    Tooltip(
                      message: tr(
                        context,
                        '卸载「${source.labelFor(context)}」',
                        'Uninstall “${source.labelFor(context)}”',
                      ),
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
                        tr(context, '无额外域名', 'No additional domains'),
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
                child: Text(tr(context, '权限详情', 'Permissions')),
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
              ? tr(
                  context,
                  '安装「${targets.single.labelFor(context)}」歌词源？',
                  'Install “${targets.single.labelFor(context)}” as a lyrics source?',
                )
              : isAll
              ? tr(
                  context,
                  '一键安装全部 ${targets.length} 个歌词源？',
                  'Install all ${targets.length} lyrics sources?',
                )
              : tr(
                  context,
                  '安装 ${targets.length} 个歌词源？',
                  'Install ${targets.length} lyrics sources?',
                ),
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
                          tr(
                            context,
                            '安装后，播放歌曲时会直连已启用的歌词源，按需发送歌名、歌手、录音时长或搜索词。音频文件和本地路径留在设备上。',
                            'Enabled sources receive song titles, artists, durations, or search terms when needed. Audio and file paths stay on this device.',
                          ),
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
                  targets.length == 1
                      ? tr(context, '允许访问的域名', 'Allowed domains')
                      : tr(
                          context,
                          '即将安装的歌词源及允许访问的域名',
                          'Lyrics sources and allowed domains',
                        ),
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
                            source.labelFor(context),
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
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              targets.length == 1
                  ? tr(context, '同意并安装', 'Agree and install')
                  : tr(context, '同意并安装全部', 'Agree and install all'),
            ),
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
        title: Text(
          tr(
            context,
            '卸载「${source.labelFor(context)}」？',
            'Uninstall “${source.labelFor(context)}”?',
          ),
        ),
        content: Text(
          tr(
            context,
            '卸载后将不再连接「${source.labelFor(context)}」查询歌词，之后随时可以重新安装。',
            'XLMusic will stop requesting lyrics from “${source.labelFor(context)}”. You can reinstall it later.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: p.onDanger,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr(context, '卸载', 'Uninstall')),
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
          tr(
            context,
            '${source.labelFor(context)} · 权限详情',
            '${source.labelFor(context)} · Permissions',
          ),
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
                    _OriginBadge(
                      detail: tr(context, '内置歌词源', 'Built-in lyrics source'),
                      compact: true,
                    ),
                    _VersionChip(
                      label: tr(
                        context,
                        '随应用版本 ${Updates.version}',
                        'Included with ${Updates.version}',
                      ),
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  tr(
                    context,
                    '启用后，仅按需向下方白名单域名发送歌名、歌手、专辑、录音时长或你输入的搜索词。音频文件和本地路径始终留在设备上，不发送任何平台账号凭据。',
                    'Only titles, artists, albums, durations, or search terms go to the domains below. Audio, local paths, and account credentials stay on this device.',
                  ),
                  style: TextStyle(fontSize: 13, color: p.muted, height: 1.5),
                ),
                const SizedBox(height: 12),
                Text(
                  tr(context, '允许访问的域名', 'Allowed domains'),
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
                        tr(context, '无额外域名', 'No additional domains'),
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
            child: Text(tr(context, '关闭', 'Close')),
          ),
        ],
      );
    },
  );
}

// =============================================================================
// Tab 3: Official Platform Accounts (embeds AccountPage)
// =============================================================================

class _AccountsPluginSection extends StatelessWidget {
  const _AccountsPluginSection({
    required this.controller,
    required this.compact,
    this.onOpenFavorites,
    this.onOpenPlaylists,
    this.cloudPlayback,
    this.onOpenPlaylistDetail,
  });

  final AccountController controller;
  final bool compact;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;
  final CloudPlayback? cloudPlayback;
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
              detail: tr(
                context,
                '平台授权与原生隔离窗口',
                'Sign-in and isolated browser',
              ),
              compact: compact,
            ),
            Text(
              tr(
                context,
                '支持应用内扫码登录，点播权限由各平台提供。',
                'Scan a QR code to sign in. Playback depends on your account.',
              ),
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
            cloudPlayback: cloudPlayback,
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
