import 'dart:io' show Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'ai/ai_connections.dart';
import 'ai/ai_settings.dart';
import 'app_language.dart';
import 'artwork_disk_cache.dart';
import 'cloud_collection_art.dart';
import 'cloud_library.dart';
import 'collection_store.dart';
import 'cover_store.dart';
import 'design.dart';
import 'desktop_lyrics.dart';
import 'desktop_lyrics_settings.dart';
import 'desktop_controls.dart';
import 'diagnostic_log.dart';
import 'local_cover_lookup.dart';
import 'lyric_readings.dart';
import 'lyric_source_names.dart';
import 'lyrics_controller.dart';
import 'motion.dart';
import 'player_preferences.dart';
import 'settings_group.dart';
import 'sense/controller.dart';
import 'sense/page.dart';
import 'sources.dart';
import 'theme_switcher.dart';
import 'track_art.dart';
import 'updates.dart';
import 'update_card.dart';
import 'update_controller.dart';

part 'settings_controls.dart';

AnimationStyle _dialogMotion(BuildContext context) => AnimationStyle(
  duration: Motion.duration(context, Motion.smooth),
  reverseDuration: Motion.duration(context, Motion.menu),
  curve: Motion.easeOut,
  reverseCurve: Curves.easeInCubic,
);

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    required this.lyrics,
    required this.collections,
    required this.localCovers,
    required this.library,
    required this.sources,
    required this.preferences,
    required this.desktop,
    this.desktopLyrics,
    required this.unavailableShortcuts,
    required this.setGlobalShortcut,
    this.aiConnections,
    this.sense,
    this.updates,
    super.key,
  });

  final LyricsController lyrics;
  final CollectionStore collections;
  final LocalCoverLookup localCovers;
  final CloudLibrary library;
  final SourceStore sources;
  final PlayerPreferences preferences;
  final AiConnections? aiConnections;
  final SenseController? sense;
  final UpdateController? updates;
  final DesktopControls? desktop;
  final DesktopLyricsController? desktopLyrics;
  final ValueNotifier<Set<PlayerCommand>> unavailableShortcuts;
  final Future<void> Function(PlayerCommand, ShortcutBinding?)
  setGlobalShortcut;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _storage = false;
  bool _exportingLog = false;

  String _text(String zh, String en) => tr(context, zh, en);

  Future<void> _exportLog() async {
    if (_exportingLog) return;
    setState(() => _exportingLog = true);
    try {
      final bytes = await diagnosticLog.snapshot();
      if (!mounted) return;
      if (bytes.isEmpty) {
        message(context, _text('暂无诊断日志', 'No diagnostic log yet'));
        return;
      }
      final date = DateTime.now()
          .toIso8601String()
          .substring(0, 19)
          .replaceAll(':', '-');
      final saved = await FilePicker.saveFile(
        fileName: 'XLMusic-$date.log',
        bytes: bytes,
        mimeType: 'text/plain',
        dialogTitle: _text('导出诊断日志', 'Export diagnostic log'),
      );
      if (mounted && saved != null) {
        message(context, _text('诊断日志已导出', 'Diagnostic log exported'));
      }
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.actionFailed,
        error: error,
        stack: stack,
      );
      if (mounted) {
        message(
          context,
          _text('无法导出诊断日志，请重试', 'Could not export the diagnostic log'),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingLog = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.duration(context, Motion.smooth),
    reverseDuration: Motion.duration(context, Motion.menu),
    switchInCurve: Motion.easeOut,
    switchOutCurve: Curves.easeInCubic,
    transitionBuilder: _pageTransition,
    layoutBuilder: (current, previous) => Stack(
      fit: StackFit.expand,
      children: [
        for (final item in previous)
          IgnorePointer(
            child: ExcludeFocus(child: ExcludeSemantics(child: item)),
          ),
        ?current,
      ],
    ),
    child: _storage
        ? _CachePage(
            key: const ValueKey('settings-storage'),
            settings: widget,
            onBack: () => setState(() => _storage = false),
          )
        : ListenableBuilder(
            key: const ValueKey('settings-overview'),
            listenable: widget.preferences,
            builder: (context, _) => _overview(),
          ),
  );

  static Widget _pageTransition(Widget page, Animation<double> animation) =>
      FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: Offset(
              page.key == const ValueKey('settings-storage') ? .022 : -.022,
              0,
            ),
            end: Offset.zero,
          ).animate(animation),
          child: page,
        ),
      );

  Widget _overview() {
    final preferences = widget.preferences;
    final desktop = widget.desktop;
    final appearance = SettingsGroup(
      title: _text('外观', 'Appearance'),
      icon: Icons.palette_outlined,
      rows: [
        SettingRow(
          icon: Icons.contrast_rounded,
          title: _text('外观主题', 'Appearance mode'),
          stacked: const AppearanceSegmentedControl(),
        ),
        SettingRow(
          icon: Icons.color_lens_outlined,
          title: _text('主题色', 'Accent color'),
          stacked: _AccentPalette(preferences: preferences),
        ),
        ListenableBuilder(
          listenable: appLanguage,
          builder: (context, _) => SettingRow(
            icon: Icons.language_rounded,
            title: _text('界面语言', 'Interface language'),
            trailing: SettingChoice<AppLanguage?>(
              key: const ValueKey('settings-interface-language'),
              selection: appLanguage.selection,
              values: const [null, ...AppLanguage.values],
              label: (value) => value?.label ?? _text('跟随系统', 'Follow system'),
              onSelect: (value) =>
                  guard(context, () => appLanguage.select(value)),
            ),
          ),
        ),
      ],
    );

    final startup = SettingsGroup(
      title: _text('启动与后台', 'Startup and background'),
      icon: Icons.rocket_launch_outlined,
      rows: [
        SettingRow(
          icon: Icons.space_dashboard_outlined,
          title: _text('启动页面', 'Start page'),
          trailing: SettingChoice<StartPage>(
            key: const ValueKey('settings-start-page'),
            selection: preferences.startPage,
            values: StartPage.values.where((v) => v != StartPage.home).toList(),
            label: (value) => _text(value.zh, value.en),
            onSelect: (value) =>
                guard(context, () => preferences.update(startPage: value)),
          ),
        ),
        SettingRow(
          icon: Icons.layers_outlined,
          title: _text('后台运行', 'Keep running in background'),
          description: desktop == null
              ? _text('适用于 macOS 和 Windows', 'Available on macOS and Windows')
              : _text(
                  Platform.isWindows
                      ? '关闭窗口后继续播放，可从系统托盘返回'
                      : '关闭窗口后继续播放，可从 Dock 返回',
                  Platform.isWindows
                      ? 'Keep playing when closed. Reopen from the system tray.'
                      : 'Keep playing when the window closes',
                ),
          trailing: Switch(
            key: const ValueKey('settings-background'),
            value: preferences.background,
            onChanged: desktop == null
                ? null
                : (value) => guard(context, () async {
                    await desktop.setBackground(value);
                    await preferences.update(background: value);
                  }),
          ),
        ),
      ],
    );

    final playback = SettingsGroup(
      title: _text('播放', 'Playback'),
      icon: Icons.headphones_rounded,
      rows: [
        SettingRow(
          icon: Icons.play_circle_outline_rounded,
          title: _text('启动后自动播放', 'Play automatically on launch'),
          description: _text(
            '继续上次队列，或从本地音乐开始',
            'Resume the last queue or start with local music',
          ),
          trailing: Switch(
            key: const ValueKey('settings-autoplay'),
            value: preferences.autoPlay,
            onChanged: (value) =>
                guard(context, () => preferences.update(autoPlay: value)),
          ),
        ),
        SettingRow(
          icon: Icons.skip_next_rounded,
          title: _text('播放失败时自动下一曲', 'Skip unplayable tracks'),
          description: _text(
            '连续失败 8 首后停止',
            'Stop after 8 consecutive failures',
          ),
          trailing: Switch(
            key: const ValueKey('settings-skip-on-failure'),
            value: preferences.skipOnFailure,
            onChanged: (value) =>
                guard(context, () => preferences.update(skipOnFailure: value)),
          ),
        ),
        SettingRow(
          icon: Icons.waves_rounded,
          title: _text('播放 / 暂停淡入淡出', 'Fade on play and pause'),
          trailing: Switch(
            key: const ValueKey('settings-fade'),
            value: preferences.fade,
            onChanged: (value) =>
                guard(context, () => preferences.update(fade: value)),
          ),
        ),
        SettingRow(
          icon: Icons.multitrack_audio_rounded,
          title: _text('智能过渡', 'Smart transition'),
          description: _text(
            '连续播放时淡入下一首，短歌自动缩短过渡',
            'Blend into the next track with a shorter fade for short tracks.',
          ),
          trailing: Switch(
            key: const ValueKey('settings-smart-transition'),
            value: preferences.smartTransition,
            onChanged: (value) => guard(
              context,
              () => preferences.update(smartTransition: value),
            ),
          ),
          expansion: _TransitionLength(preferences: preferences),
        ),
        SettingRow(
          icon: Icons.notifications_none_rounded,
          title: _text('切歌时通知', 'Notify on track change'),
          description: desktop == null
              ? _text('适用于 macOS 和 Windows', 'Available on macOS and Windows')
              : _text(
                  '在系统通知中显示歌名和歌手',
                  'Show the title and artist in system notifications',
                ),
          trailing: Switch(
            key: const ValueKey('settings-track-notification'),
            value: preferences.notification,
            onChanged: desktop == null
                ? null
                : (value) => guard(context, () async {
                    if (value && !await desktop.requestNotifications()) {
                      throw StateError(
                        _text(
                          '请在系统设置中允许 XLMusic 发送通知',
                          'Allow XLMusic notifications in system settings',
                        ),
                      );
                    }
                    await preferences.update(notification: value);
                  }),
          ),
        ),
      ],
    );

    final shortcuts = SettingsGroup(
      title: _text('快捷键', 'Shortcuts'),
      icon: Icons.keyboard_outlined,
      rows: [_ShortcutSettings(settings: widget)],
    );

    final library = ListenableBuilder(
      listenable: widget.collections,
      builder: (context, _) => SettingsGroup(
        title: _text('音乐资料库', 'Music library'),
        icon: Icons.library_music_outlined,
        rows: [
          SettingRow(
            icon: Icons.history_rounded,
            title: _text('记录播放历史', 'Record playback history'),
            trailing: Switch(
              key: const ValueKey('settings-record-history'),
              value: widget.collections.historyEnabled,
              onChanged: (value) => guard(
                context,
                () => widget.collections.setHistoryEnabled(value),
              ),
            ),
          ),
          SettingRow(
            icon: Icons.image_search_rounded,
            title: _text('为本地歌曲查找封面', 'Find covers for local tracks'),
            description: _text(
              '用已连接的音乐服务查询曲名和歌手',
              'Search connected services by song and artist',
            ),
            trailing: Switch(
              value: widget.collections.lookupLocalCovers,
              onChanged: (value) => guard(
                context,
                () => widget.collections.setLookupLocalCovers(value),
              ),
            ),
          ),
        ],
      ),
    );

    final lyrics = ListenableBuilder(
      listenable: widget.lyrics,
      builder: (context, _) {
        final display = widget.lyrics.display;
        return SettingsGroup(
          title: _text('歌词', 'Lyrics'),
          icon: Icons.lyrics_outlined,
          rows: [
            if (widget.desktopLyrics case final controller?)
              SettingRow(
                icon: Icons.desktop_mac_outlined,
                title: _text('桌面歌词与灵动岛', 'Desktop Lyrics & Island'),
                trailing: TextButton(
                  onPressed: () =>
                      showDesktopLyricsSettings(context, controller),
                  child: Text(_text('设置', 'Settings')),
                ),
              ),
            SettingRow(
              icon: Icons.sort_rounded,
              title: _text('优先歌词源', 'Preferred lyric source'),
              singleLine: true,
              trailing: SettingChoice<LyricSource?>(
                key: const ValueKey('settings-lyric-priority'),
                selection: widget.lyrics.preferredSource,
                values: [null, ...widget.lyrics.installedSources],
                menuWidth: languageOf(context) == AppLanguage.english
                    ? 230
                    : 174,
                label: (source) =>
                    source?.labelFor(context) ?? _text('自动匹配', 'Automatic'),
                onSelect: (source) => guard(
                  context,
                  () => widget.lyrics.setPreferredSource(source),
                ),
              ),
            ),
            SettingRow(
              icon: Icons.timer_outlined,
              title: _text('全局歌词时间偏移', 'Global lyric timing offset'),
              stacked: _OffsetControl(controller: widget.lyrics),
            ),
            for (final (key, icon, title, value, update) in [
              (
                'settings-word-lyrics',
                Icons.lyrics_outlined,
                _text('逐词高亮', 'Word-by-word highlight'),
                display.words,
                (bool v) => widget.lyrics.setDisplay(words: v),
              ),
              (
                'settings-lyric-translation',
                Icons.translate_rounded,
                _text('显示歌词翻译', 'Show translations'),
                display.translation,
                (bool v) => widget.lyrics.setDisplay(translation: v),
              ),
              (
                'settings-lyric-romanization',
                Icons.text_fields_rounded,
                _text('显示罗马音', 'Show romanization'),
                display.romanization,
                (bool v) => widget.lyrics.setDisplay(romanization: v),
              ),
            ])
              SettingRow(
                icon: icon,
                title: title,
                trailing: Switch(
                  key: ValueKey(key),
                  value: value,
                  onChanged: (next) => guard(context, () => update(next)),
                ),
              ),
            if (display.romanization)
              SettingRow(
                icon: Icons.record_voice_over_outlined,
                title: _text('缺少中文注音时', 'Missing Chinese romanization'),
                trailing: SettingChoice<ReadingMode>(
                  selection: widget.lyrics.readingMode,
                  values: ReadingMode.values,
                  label: (mode) => switch (mode) {
                    ReadingMode.automatic => _text('自动识别', 'Automatic'),
                    ReadingMode.jyutping => _text('粤拼', 'Jyutping'),
                    ReadingMode.pinyin => _text('普通话拼音', 'Pinyin'),
                    ReadingMode.sourceOnly => _text('不补全', 'Leave blank'),
                  },
                  onSelect: (mode) => guard(
                    context,
                    () => widget.lyrics.setDisplay(readingMode: mode),
                  ),
                ),
              ),
            SettingRow(
              icon: Icons.language_rounded,
              title: _text('译文语言', 'Translation language'),
              trailing: SettingChoice<LyricLanguage>(
                key: const ValueKey('settings-lyric-language'),
                selection: display.language,
                values: LyricLanguage.values,
                label: (value) => value == LyricLanguage.automatic
                    ? _text('自动', 'Automatic')
                    : value.label,
                onSelect: display.translation
                    ? (value) => guard(
                        context,
                        () => widget.lyrics.setDisplay(language: value),
                      )
                    : null,
              ),
            ),
          ],
        );
      },
    );

    final tools = SettingsGroup(
      title: _text('应用管理', 'App management'),
      icon: Icons.tune_rounded,
      rows: [
        SettingRow(
          icon: Icons.storage_rounded,
          title: _text('缓存管理', 'Cache management'),
          onTap: () => setState(() => _storage = true),
        ),
        SettingRow(
          icon: Icons.description_outlined,
          title: _text('诊断日志', 'Diagnostic log'),
          description: _text(
            '最多保留 1 MiB，自动覆盖最旧记录',
            'Keeps up to 1 MiB, rotating the oldest records',
          ),
          trailing: OutlinedButton(
            key: const ValueKey('settings-export-log'),
            style: actionButtonStyle,
            onPressed: _exportingLog ? null : _exportLog,
            child: Text(_text('导出', 'Export')),
          ),
        ),
        SettingRow(
          icon: Icons.policy_outlined,
          title: _text('开源许可', 'Open-source licenses'),
          description: _text(
            'GPL-3.0 及第三方许可',
            'GPL-3.0 and third-party licenses',
          ),
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'XLMusic',
            applicationVersion: Updates.version,
            applicationLegalese: 'XLMusic · GPL-3.0-only',
          ),
        ),
      ],
    );
    final ai = widget.aiConnections;
    final memoryCard = widget.sense == null
        ? null
        : SenseSettingsCard(controller: widget.sense!);
    return _SettingsLayout(
      title: _text('设置', 'Settings'),
      wide: true,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, bounds) {
                if (bounds.maxWidth < 680) {
                  return Column(
                    children: [
                      appearance,
                      startup,
                      playback,
                      lyrics,
                      if (ai != null) AiSettingsCard(connections: ai),
                      ?memoryCard,
                      shortcuts,
                      library,
                      tools,
                    ],
                  );
                }
                return Row(
                  key: const ValueKey('settings-card-columns'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          appearance,
                          lyrics,
                          if (ai != null && memoryCard != null)
                            AiSettingsCard(connections: ai),
                          shortcuts,
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          startup,
                          playback,
                          if (ai != null && memoryCard == null)
                            AiSettingsCard(connections: ai),
                          ?memoryCard,
                          library,
                          tools,
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            UpdateCard(widget.updates),
          ],
        ),
      ],
    );
  }
}

// Keep scrolling content out of the header and player while allowing the
// card shadows to fade into the horizontal margins.
class _SettingsScrollClip extends CustomClipper<Rect> {
  const _SettingsScrollClip();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-40, 0, size.width + 40, size.height);

  @override
  bool shouldReclip(_SettingsScrollClip oldClipper) => false;
}

class _SettingsLayout extends StatelessWidget {
  const _SettingsLayout({
    required this.title,
    required this.children,
    this.onBack,
    this.wide = false,
  });
  final String title;
  final List<Widget> children;
  final VoidCallback? onBack;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final heading = Semantics(
      header: true,
      child: Text(title, style: Theme.of(context).textTheme.headlineMedium),
    );
    // Keep the viewport full width so wheel and trackpad input in either
    // gutter reaches the same scroll position as input above the cards.
    return LayoutBuilder(
      builder: (context, bounds) {
        final margin = pageSidePadding(MediaQuery.sizeOf(context).width);
        final inset =
            ((bounds.maxWidth - (wide ? 1160 : 760)) / 2).clamp(
              margin,
              double.infinity,
            ) +
            4;
        return Column(
          children: [
            if (onBack != null)
              Padding(
                padding: EdgeInsets.fromLTRB(inset, 8, inset, 12),
                child: Row(
                  spacing: 8,
                  children: [
                    IconButton(
                      tooltip: tr(context, '返回设置', 'Back to settings'),
                      onPressed: onBack,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    Flexible(child: heading),
                  ],
                ),
              ),
            Expanded(
              child: ClipRect(
                clipper: const _SettingsScrollClip(),
                child: ListView(
                  clipBehavior: Clip.none,
                  key: PageStorageKey(
                    wide ? 'settings-main-scroll' : 'settings-storage-scroll',
                  ),
                  primary: false,
                  padding: EdgeInsets.fromLTRB(inset, 8, inset, 8),
                  children: [
                    if (onBack == null) ...[
                      heading,
                      const SizedBox(height: 20),
                    ],
                    ...children,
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

class _ShortcutSettings extends StatefulWidget {
  const _ShortcutSettings({required this.settings});
  final SettingsPage settings;

  @override
  State<_ShortcutSettings> createState() => _ShortcutSettingsState();
}

class _ShortcutSettingsState extends State<_ShortcutSettings> {
  Future<void> _record(PlayerCommand command, bool global) async {
    final settings = widget.settings;
    final desktop = settings.desktop;
    ShortcutBinding? binding;
    try {
      await desktop?.pauseShortcuts(true);
      if (!mounted) return;
      binding = await showDialog<ShortcutBinding>(
        context: context,
        animationStyle: _dialogMotion(context),
        builder: (_) => _ShortcutRecorder(
          command: command,
          conflict: (binding) => settings.preferences.shortcutConflict(
            command,
            binding,
            global: global,
            translate: (zh, en) => tr(context, zh, en),
          ),
        ),
      );
      if (binding == null || !mounted) return;
      if (global) {
        await settings.setGlobalShortcut(command, binding);
      } else {
        await settings.preferences.setShortcut(command, binding, global: false);
      }
    } finally {
      await desktop?.pauseShortcuts(false);
    }
  }

  Widget _binding(PlayerCommand command, bool global) {
    final settings = widget.settings;
    final prefs = settings.preferences;
    final binding = global
        ? prefs.globalShortcut(command)
        : prefs.localShortcut(command);
    final unavailable =
        global && settings.unavailableShortcuts.value.contains(command);
    final scope = global
        ? tr(context, '全局', 'Global')
        : tr(context, '应用内', 'In app');
    final label = '$scope · ${tr(context, command.zh, command.en)}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: TextButton(
                key: ValueKey(
                  global
                      ? 'shortcut-global-${command.name}'
                      : 'shortcut-${command.name}',
                ),
                style: TextButton.styleFrom(
                  minimumSize: const Size(56, 40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                ),
                onPressed: () => guard(context, () => _record(command, global)),
                child: Semantics(
                  label: label,
                  child: AnimatedSwitcher(
                    duration: Motion.duration(context, Motion.menu),
                    child: binding == null
                        ? Text(tr(context, '未设置', 'Unset'))
                        : _ShortcutKeys(
                            binding: binding,
                            key: ValueKey(binding.display),
                          ),
                  ),
                ),
              ),
            ),
            if (binding != null)
              IconButton(
                tooltip: "${tr(context, '清除', 'Clear')} $label",
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => guard(
                  context,
                  () => global
                      ? settings.setGlobalShortcut(command, null)
                      : prefs.setShortcut(command, null, global: false),
                ),
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: context.palette.muted,
                ),
              ),
          ],
        ),
        if (unavailable)
          Text(
            tr(context, '组合键不可用，请重新设置', 'Shortcut unavailable'),
            style: TextStyle(color: context.palette.danger, fontSize: 12),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final hasGlobal = settings.desktop != null;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ListenableBuilder(
        listenable: Listenable.merge([
          settings.preferences,
          settings.unavailableShortcuts,
        ]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, bounds) {
            final compact = hasGlobal && bounds.maxWidth < 420;
            Widget heading(String text) => Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.muted,
              ),
            );
            Widget row(PlayerCommand? command) {
              final name = command == null
                  ? heading(tr(context, '操作', 'Action'))
                  : Text(
                      tr(context, command.zh, command.en),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (compact && command != null) name,
                  Row(
                    spacing: 6,
                    children: [
                      if (!compact)
                        Expanded(
                          flex: 4,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: name,
                          ),
                        ),
                      Expanded(
                        flex: 5,
                        child: command == null
                            ? heading(tr(context, '应用内', 'In app'))
                            : _binding(command, false),
                      ),
                      if (hasGlobal)
                        Expanded(
                          flex: 5,
                          child: command == null
                              ? heading(tr(context, '全局', 'Global'))
                              : _binding(command, true),
                        ),
                    ],
                  ),
                ],
              );
            }

            return Column(
              children: [
                const SizedBox(height: 8),
                row(null),
                for (final command in PlayerCommand.values) ...[
                  Divider(height: 14, thickness: 1, color: p.line),
                  row(command),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ShortcutKeys extends StatelessWidget {
  const _ShortcutKeys({required this.binding, super.key});
  final ShortcutBinding binding;

  Widget _keycap(String key, Color ink) {
    final icon = switch (key) {
      '⌥' => Icons.keyboard_option_key_rounded,
      '⌘' => Icons.keyboard_command_key_rounded,
      'Arrow Left' => Icons.arrow_back_rounded,
      'Arrow Right' => Icons.arrow_forward_rounded,
      'Arrow Up' => Icons.arrow_upward_rounded,
      'Arrow Down' => Icons.arrow_downward_rounded,
      _ => null,
    };
    if (icon != null) return Icon(icon, size: 15, color: ink);
    return Text(
      key == '⇧' ? 'Shift' : key,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: ink),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: binding.display,
      child: ExcludeSemantics(
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final key in binding.keys)
              Container(
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      p.isDark
                          ? Color.lerp(p.panelMuted, Colors.white, .05)!
                          : p.panel,
                      p.panelMuted,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: p.lineStrong),
                  boxShadow: [
                    BoxShadow(
                      color: p.isDark
                          ? Colors.black.withValues(alpha: .55)
                          : p.lineStrong.withValues(alpha: .85),
                      offset: const Offset(0, 1.8),
                    ),
                  ],
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: _keycap(key, p.ink),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ShortcutRecorder extends StatefulWidget {
  const _ShortcutRecorder({required this.command, required this.conflict});
  final PlayerCommand command;
  final String? Function(ShortcutBinding) conflict;

  @override
  State<_ShortcutRecorder> createState() => _ShortcutRecorderState();
}

class _ShortcutRecorderState extends State<_ShortcutRecorder> {
  ShortcutBinding? _binding;

  @override
  Widget build(BuildContext context) {
    final binding = _binding;
    final conflict = binding == null ? null : widget.conflict(binding);
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.handled;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.escape) {
          Navigator.pop(context);
        } else if (!{
              LogicalKeyboardKey.shiftLeft,
              LogicalKeyboardKey.shiftRight,
              LogicalKeyboardKey.controlLeft,
              LogicalKeyboardKey.controlRight,
              LogicalKeyboardKey.altLeft,
              LogicalKeyboardKey.altRight,
              LogicalKeyboardKey.metaLeft,
              LogicalKeyboardKey.metaRight,
            }.contains(key) &&
            key.keyLabel.isNotEmpty) {
          setState(() => _binding = ShortcutBinding.capture(event));
        }
        return KeyEventResult.handled;
      },
      child: AlertDialog(
        insetPadding: const EdgeInsets.all(16),
        scrollable: true,
        title: Text(tr(context, widget.command.zh, widget.command.en)),
        content: SizedBox(
          width: 320,
          child: AnimatedSize(
            duration: Motion.duration(context, Motion.normal),
            curve: Motion.easeOut,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                Container(
                  alignment: Alignment.center,
                  constraints: const BoxConstraints(minHeight: 76),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.palette.panelMuted,
                    border: Border.all(
                      color: conflict == null
                          ? context.palette.line
                          : context.palette.danger,
                    ),
                    borderRadius: actionButtonRadius,
                  ),
                  child: AnimatedSwitcher(
                    duration: Motion.duration(context, Motion.menu),
                    reverseDuration: Motion.duration(context, Motion.release),
                    switchInCurve: Motion.easeOut,
                    child: binding == null
                        ? Text(
                            tr(context, '按下要使用的组合键', 'Press a key combination'),
                          )
                        : _ShortcutKeys(
                            binding: binding,
                            key: ValueKey(binding.display),
                          ),
                  ),
                ),
                if (conflict != null)
                  Text(
                    '${tr(context, '无法使用', 'Unavailable')} · $conflict',
                    style: TextStyle(color: context.palette.danger),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            style: actionButtonStyle,
            onPressed: () => Navigator.pop(context),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          FilledButton(
            style: actionButtonStyle,
            onPressed: binding == null || conflict != null
                ? null
                : () => Navigator.pop(context, binding),
            child: Text(tr(context, '保存', 'Save')),
          ),
        ],
      ),
    );
  }
}

enum _CacheKind {
  lyrics,
  translation,
  romanization,
  covers,
  cloud,
  sources,
  history,
}

typedef _Usage = ({int entries, int? bytes});

class _CachePage extends StatefulWidget {
  const _CachePage({required this.settings, required this.onBack, super.key});
  final SettingsPage settings;
  final VoidCallback onBack;

  @override
  State<_CachePage> createState() => _CachePageState();
}

class _CachePageState extends State<_CachePage> {
  late Future<Map<_CacheKind, _Usage>> _usage;
  bool _clearing = false;

  SettingsPage get settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _usage = _read();
  }

  Future<Map<_CacheKind, _Usage>> _read() async {
    final (artwork, plugins, lyrics) = await (
      artworkDiskCache.usage(),
      settings.sources.cacheStats(),
      settings.lyrics.cacheUsage(),
    ).wait;
    return {
      for (final (kind, part) in const [
        (_CacheKind.lyrics, LyricCachePart.matches),
        (_CacheKind.translation, LyricCachePart.translation),
        (_CacheKind.romanization, LyricCachePart.romanization),
      ])
        kind: lyrics[part]!,
      _CacheKind.covers: artwork,
      _CacheKind.cloud: (
        entries: settings.library.cachedPageCount,
        bytes: null,
      ),
      _CacheKind.sources: (
        entries: plugins.fold(0, (sum, item) => sum + item.files),
        bytes: plugins.fold<int>(0, (sum, item) => sum + item.bytes),
      ),
      _CacheKind.history: settings.collections.historyCacheUsage,
    };
  }

  String _title(_CacheKind kind) => switch (kind) {
    _CacheKind.lyrics => tr(context, '歌词匹配', 'Matched lyrics'),
    _CacheKind.translation => tr(context, '歌词译文', 'Lyric translations'),
    _CacheKind.romanization => tr(context, '歌词罗马音', 'Romanization'),
    _CacheKind.covers => tr(context, '封面缩略图', 'Artwork thumbnails'),
    _CacheKind.cloud => tr(context, '云端曲库页面', 'Cloud library pages'),
    _CacheKind.sources => tr(context, '音源下载缓存', 'Source downloads'),
    _CacheKind.history => tr(context, '播放历史', 'Playback history'),
  };

  String _size(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  Future<void> _clear(Set<_CacheKind> kinds) async {
    final includesHistory = kinds.contains(_CacheKind.history);
    final includesLyrics = kinds.contains(_CacheKind.lyrics);
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: _dialogMotion(context),
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.all(16),
        scrollable: true,
        title: Text(
          kinds.length == 1
              ? '${tr(context, '清空', 'Clear')} · ${_title(kinds.single)}'
              : tr(
                  context,
                  '清空全部缓存和播放历史',
                  'Clear all caches and playback history',
                ),
        ),
        content: Text(
          includesHistory
              ? tr(
                  context,
                  '播放历史会永久删除。音乐文件、收藏和歌单会保留。',
                  'Playback history will be permanently deleted. Music files, favorites and playlists are kept.',
                )
              : includesLyrics
              ? tr(
                  context,
                  '歌词原文、手动匹配和随歌词保存的译文、罗马音都会清除。',
                  'Lyrics, manual matches and their translations and romanization will be removed.',
                )
              : tr(
                  context,
                  '本项已保存的内容会被清除。',
                  'The saved data for this item will be removed.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          FilledButton(
            style: actionButtonStyle.copyWith(
              backgroundColor: WidgetStatePropertyAll(context.palette.danger),
              foregroundColor: WidgetStatePropertyAll(
                context.palette.isDark ? Colors.black : Colors.white,
              ),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr(context, '清空', 'Clear')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _clearing) return;
    final services = settings;
    setState(() => _clearing = true);
    try {
      final parts = {
        if (includesLyrics) LyricCachePart.matches,
        if (kinds.contains(_CacheKind.translation)) LyricCachePart.translation,
        if (kinds.contains(_CacheKind.romanization))
          LyricCachePart.romanization,
      };
      if (parts.isNotEmpty) await services.lyrics.clearCache(parts);
      if (kinds.contains(_CacheKind.covers)) {
        await artworkDiskCache.clear();
        CoverStore.instance.clearCache();
        TrackArt.clearCache();
        CloudPlaylistArt.clearCache();
        services.localCovers.clearCache();
      }
      if (kinds.contains(_CacheKind.cloud)) services.library.clearPageCache();
      if (kinds.contains(_CacheKind.sources)) {
        await services.sources.clearCache();
      }
      if (includesHistory) await services.collections.clearHistory();
      if (mounted) {
        message(context, tr(context, '已清空所选内容', 'Selected data cleared'));
      }
    } catch (_) {
      if (mounted) {
        message(
          context,
          tr(
            context,
            '部分内容未能清空，请刷新后重试',
            'Some data could not be cleared. Refresh and try again.',
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _clearing = false;
          _usage = _read();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _usage,
    builder: (context, snapshot) {
      final usage = snapshot.data;
      final p = context.palette;
      return _SettingsLayout(
        title: tr(context, '缓存管理', 'Cache management'),
        onBack: widget.onBack,
        children: [
          if (snapshot.hasError)
            Text(
              tr(context, '暂时无法读取缓存统计', 'Cache usage is unavailable'),
              style: TextStyle(color: p.muted),
            )
          else if (usage == null)
            const Align(
              alignment: Alignment.centerLeft,
              child: CircularProgressIndicator.adaptive(),
            )
          else ...[
            SettingsGroup(
              title: tr(context, '已保存的数据', 'Saved data'),
              icon: Icons.storage_rounded,
              rows: [
                for (final kind in _CacheKind.values)
                  SettingRow(
                    title: _title(kind),
                    icon: switch (kind) {
                      _CacheKind.lyrics => Icons.lyrics_outlined,
                      _CacheKind.translation => Icons.translate_rounded,
                      _CacheKind.romanization => Icons.text_fields_rounded,
                      _CacheKind.covers => Icons.image_outlined,
                      _CacheKind.cloud => Icons.cloud_outlined,
                      _CacheKind.sources => Icons.download_outlined,
                      _CacheKind.history => Icons.history_rounded,
                    },
                    description: [
                      '${usage[kind]!.entries} ${tr(context, '项', 'items')}',
                      if (usage[kind]!.bytes case final bytes?)
                        _size(bytes)
                      else
                        tr(context, '仅内存', 'Memory only'),
                      if (kind == _CacheKind.lyrics)
                        tr(
                          context,
                          '含译文和罗马音',
                          'Includes translations and romanization',
                        ),
                    ].join(' · '),
                    trailing: TextButton(
                      key: ValueKey('clear-cache-${kind.name}'),
                      onPressed:
                          _clearing ||
                              (usage[kind]!.entries == 0 &&
                                  kind != _CacheKind.covers)
                          ? null
                          : () => _clear({kind}),
                      child: Text(tr(context, '清空', 'Clear')),
                    ),
                  ),
              ],
            ),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 5,
              children: [
                OutlinedButton.icon(
                  style: actionButtonStyle,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(tr(context, '刷新用量', 'Refresh usage')),
                  onPressed: _clearing
                      ? null
                      : () => setState(() => _usage = _read()),
                ),
                TextButton(
                  style: actionButtonStyle,
                  onPressed: _clearing || usage == null
                      ? null
                      : () => _clear(_CacheKind.values.toSet()),
                  child: Text(
                    tr(context, '清空全部', 'Clear all'),
                    style: TextStyle(
                      color: _clearing || usage == null ? p.subtle : p.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
