import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import '../app_language.dart';
import '../appearance.dart';
import '../cloud_library.dart';
import '../collection_store.dart';
import '../desktop_lyrics.dart';
import '../diagnostic_log.dart';
import '../local_cover_lookup.dart';
import '../lyric_readings.dart';
import '../lyric_source_names.dart';
import '../lyrics_controller.dart';
import '../player_preferences.dart';
import '../sense/controller.dart';
import '../sources.dart';
import '../update_controller.dart';
import '../updates.dart';
import 'neon.dart';
import 'player.dart' show showMobileLyricSources;
import 'settings_cache.dart';
import 'settings_channel.dart';
import 'settings_updates.dart';

export 'settings_cache.dart' show MobileCachePage;
export 'settings_channel.dart' show MobileSettingsBridge, mobileSettingsChannel;
export 'settings_overlay.dart' show MobileOverlaySettings;
export 'settings_updates.dart' show MobileUpdateCard;

/// Full-screen Android Settings page delivered as a complete pushable [Scaffold].
///
/// Reimagined specifically for touch ergonomics and OLED acoustic aesthetics
/// using [NeonGroupCard], [NeonListRow], [NeonSegmentedControl],
/// [NeonAccentPicker], and bottom-sheet pickers—preserving every preference,
/// lyric control, cache breakdown, diagnostic export, and update workflow
/// without carrying over desktop-only window/shortcut items.
class MobileSettingsPage extends StatefulWidget {
  const MobileSettingsPage({
    super.key,
    required this.preferences,
    required this.lyrics,
    required this.desktopLyrics,
    required this.localCovers,
    required this.sources,
    required this.collections,
    required this.cloudLibrary,
    required this.sense,
    required this.updates,
    required this.onAiSettings,
    required this.onAccounts,
    required this.onPlugins,
    required this.onSense,
    required this.onOverlaySettings,
  });

  final PlayerPreferences preferences;
  final LyricsController lyrics;
  final DesktopLyricsController desktopLyrics;
  final LocalCoverLookup localCovers;
  final SourceStore sources;
  final CollectionStore collections;
  final CloudLibrary cloudLibrary;
  final SenseController sense;
  final UpdateController? updates;
  final VoidCallback onAiSettings;
  final VoidCallback onAccounts;
  final VoidCallback onPlugins;
  final VoidCallback onSense;
  final VoidCallback onOverlaySettings;

  @override
  State<MobileSettingsPage> createState() => _MobileSettingsPageState();
}

class _MobileSettingsPageState extends State<MobileSettingsPage>
    with WidgetsBindingObserver {
  final MobileSettingsBridge _bridge = const MobileSettingsBridge();

  bool? _batteryExempt;
  bool? _overlayAccess;
  bool _awaitingBatteryReturn = false;
  bool _notifierDenied = false;
  int _systemCheck = 0;
  bool _exportingLog = false;
  bool _showAccentPicker = false;
  bool _showMoreSystem = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshSystemStates());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final wasWaitingBattery = _awaitingBatteryReturn;
      _awaitingBatteryReturn = false;
      unawaited(_refreshSystemStates(fromBatteryReturn: wasWaitingBattery));
    }
  }

  Future<void> _refreshSystemStates({bool fromBatteryReturn = false}) async {
    final check = ++_systemCheck;
    final (exempt, overlay, alerts) = await (
      _bridge.batteryExempt(),
      _bridge.overlayAccess(),
      _bridge.notifierAccess(),
    ).wait;
    if (!mounted || check != _systemCheck) return;
    final previousExempt = _batteryExempt;
    setState(() {
      _batteryExempt = exempt;
      _overlayAccess = overlay;
      if (alerts != null) {
        _notifierDenied =
            !alerts && (widget.preferences.notification || _notifierDenied);
      }
    });
    if (fromBatteryReturn && exempt == true && previousExempt == false) {
      showNeonToast(
        context,
        tr(
          context,
          '已豁免电池优化，后台播放将更稳定',
          'Battery optimization exempted for steady background playback',
        ),
        tone: NeonNoticeTone.success,
      );
    }
  }

  Future<void> _openBatterySettings() async {
    _awaitingBatteryReturn = true;
    final ok = await _bridge.batterySettings();
    if (!mounted) return;
    if (!ok) {
      _awaitingBatteryReturn = false;
      showNeonToast(
        context,
        tr(
          context,
          '无法直接打开电池优化设置，可前往系统应用设置手动配置',
          'Could not open battery settings directly. Open system app settings instead.',
        ),
        tone: NeonNoticeTone.warning,
        actionLabel: tr(context, '应用设置', 'App settings'),
        onAction: () => unawaited(_openAppSettings()),
      );
    }
  }

  Future<void> _openAppSettings() async {
    final ok = await _bridge.appSettings();
    if (!mounted) return;
    if (!ok) {
      showNeonToast(
        context,
        tr(context, '无法打开系统应用设置', 'Could not open system app settings'),
        tone: NeonNoticeTone.warning,
      );
    }
  }

  Future<void> _openNotificationSettings() async {
    final opened = await _bridge.notificationSettings();
    if (!opened && mounted) await _openAppSettings();
  }

  Future<void> _toggleTrackNotification(bool value) async {
    if (!value) {
      if (_notifierDenied) setState(() => _notifierDenied = false);
      await mobileSettingsGuard(
        context,
        () => widget.preferences.update(notification: false),
      );
      return;
    }

    final allowed = await _bridge.notifier();
    if (!mounted) return;
    if (allowed == true) {
      setState(() => _notifierDenied = false);
      await mobileSettingsGuard(
        context,
        () => widget.preferences.update(notification: true),
      );
      return;
    }
    if (allowed == false) {
      setState(() => _notifierDenied = true);
      showNeonToast(
        context,
        tr(
          context,
          '请在系统设置中允许 XLMusic 发送通知',
          'Allow XLMusic notifications in system settings',
        ),
        tone: NeonNoticeTone.warning,
        actionLabel: tr(context, '去设置', 'Settings'),
        onAction: () => unawaited(_openNotificationSettings()),
      );
      return;
    }
    showNeonToast(
      context,
      tr(
        context,
        '当前环境未接入系统通知权限通道',
        'System notification permission channel is unavailable here',
      ),
      tone: NeonNoticeTone.info,
    );
  }

  Future<void> _exportDiagnosticLog() async {
    if (_exportingLog) return;
    setState(() => _exportingLog = true);
    try {
      final bytes = await diagnosticLog.snapshot();
      if (!mounted) return;
      if (bytes.isEmpty) {
        showNeonToast(
          context,
          tr(context, '暂无诊断日志', 'No diagnostic log yet'),
          tone: NeonNoticeTone.info,
        );
        return;
      }
      final exported = await _bridge.exportLog(bytes);
      if (!mounted) return;
      if (exported == true) {
        showNeonToast(
          context,
          tr(context, '诊断日志已导出', 'Diagnostic log exported'),
          tone: NeonNoticeTone.success,
        );
      } else if (exported == false) {
        showNeonToast(
          context,
          tr(context, '未导出诊断日志', 'Diagnostic log was not exported'),
          tone: NeonNoticeTone.info,
        );
      } else {
        showNeonToast(
          context,
          tr(
            context,
            '当前环境暂不支持导出诊断日志',
            'Diagnostic log export is unavailable in this environment',
          ),
          tone: NeonNoticeTone.warning,
        );
      }
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.actionFailed,
        error: error,
        stack: stack,
      );
      if (mounted) {
        showNeonToast(
          context,
          tr(context, '无法导出诊断日志，请重试', 'Could not export the diagnostic log'),
          tone: NeonNoticeTone.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _exportingLog = false);
    }
  }

  void _openCachePage() {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => MobileCachePage(
            lyrics: widget.lyrics,
            localCovers: widget.localCovers,
            sources: widget.sources,
            collections: widget.collections,
            cloudLibrary: widget.cloudLibrary,
          ),
        ),
      ),
    );
  }

  void _openLanguagePicker() {
    final current = appLanguage.selection;
    unawaited(
      showNeonActionSheet(
        context,
        title: tr(context, '界面语言', 'Interface language'),
        actions: [
          NeonActionItem(
            label: tr(context, '跟随系统', 'Follow system'),
            icon: Icons.phone_android_rounded,
            selected: current == null,
            onTap: () => unawaited(
              mobileSettingsGuard(context, () => appLanguage.select(null)),
            ),
          ),
          for (final lang in AppLanguage.values)
            NeonActionItem(
              label: lang.label,
              icon: Icons.language_rounded,
              selected: current == lang,
              onTap: () => unawaited(
                mobileSettingsGuard(context, () => appLanguage.select(lang)),
              ),
            ),
        ],
      ),
    );
  }

  void _openStartPagePicker() {
    final current = widget.preferences.startPage;
    unawaited(
      showNeonActionSheet(
        context,
        title: tr(context, '启动页面', 'Start page'),
        actions: [
          for (final page in StartPage.values)
            NeonActionItem(
              label: tr(context, page.zh, page.en),
              icon: _startPageIcon(page),
              selected: current == page,
              onTap: () => unawaited(
                mobileSettingsGuard(
                  context,
                  () => widget.preferences.update(startPage: page),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _openPreferredLyricSourcePicker() {
    final installed = widget.lyrics.installedSources.toList();
    final current = widget.lyrics.preferredSource;
    unawaited(
      showNeonActionSheet(
        context,
        title: tr(context, '优先歌词源', 'Preferred lyric source'),
        subtitle: installed.isEmpty
            ? tr(context, '尚未安装歌词源', 'No lyric sources installed')
            : null,
        actions: [
          NeonActionItem(
            label: tr(context, '自动匹配', 'Automatic'),
            icon: Icons.auto_awesome_rounded,
            selected: current == null,
            onTap: () => unawaited(
              mobileSettingsGuard(
                context,
                () => widget.lyrics.setPreferredSource(null),
              ),
            ),
          ),
          for (final source in installed)
            NeonActionItem(
              label: source.labelFor(context),
              icon: Icons.lyrics_outlined,
              selected: current == source,
              onTap: () => unawaited(
                mobileSettingsGuard(
                  context,
                  () => widget.lyrics.setPreferredSource(source),
                ),
              ),
            ),
          NeonActionItem(
            label: tr(context, '管理歌词源…', 'Manage lyric sources…'),
            icon: Icons.tune_rounded,
            onTap: () =>
                unawaited(showMobileLyricSources(context, widget.lyrics)),
          ),
        ],
      ),
    );
  }

  void _openTranslationLanguagePicker() {
    final current = widget.lyrics.display.language;
    unawaited(
      showNeonActionSheet(
        context,
        title: tr(context, '译文语言', 'Translation language'),
        actions: [
          for (final lang in LyricLanguage.values)
            NeonActionItem(
              label: lang == LyricLanguage.automatic
                  ? tr(context, '自动', 'Automatic')
                  : lang.label,
              icon: Icons.translate_rounded,
              selected: current == lang,
              onTap: () => unawaited(
                mobileSettingsGuard(
                  context,
                  () => widget.lyrics.setDisplay(language: lang),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _openReadingModePicker() {
    final current = widget.lyrics.readingMode;
    unawaited(
      showNeonActionSheet(
        context,
        title: tr(context, '缺少中文注音时', 'Missing Chinese romanization'),
        subtitle: tr(
          context,
          '使用离线词表补全读音',
          'Uses bundled offline tables',
        ),
        actions: [
          for (final mode in ReadingMode.values)
            NeonActionItem(
              label: _readingModeLabel(context, mode),
              icon: Icons.record_voice_over_outlined,
              selected: current == mode,
              onTap: () => unawaited(
                mobileSettingsGuard(
                  context,
                  () => widget.lyrics.setDisplay(readingMode: mode),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static IconData _startPageIcon(StartPage page) => switch (page.name) {
    'home' => Icons.home_rounded,
    'nowPlaying' => Icons.album_rounded,
    'library' => Icons.library_music_rounded,
    'favorites' => Icons.favorite_rounded,
    'playlists' => Icons.queue_music_rounded,
    _ => Icons.space_dashboard_rounded,
  };

  static String _readingModeLabel(BuildContext context, ReadingMode mode) =>
      switch (mode) {
        ReadingMode.automatic => tr(context, '自动识别', 'Automatic'),
        ReadingMode.jyutping => tr(context, '粤拼', 'Jyutping'),
        ReadingMode.pinyin => tr(context, '普通话拼音', 'Pinyin'),
        ReadingMode.sourceOnly => tr(context, '不补全', 'Leave blank'),
      };

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final canPop = Navigator.of(context).canPop();
    final bottomPad =
        math.max(24.0, metrics.padding.bottom + 16.0) +
        NeonDockInset.of(context);

    return Scaffold(
      key: const ValueKey('mobile-settings-scaffold'),
      backgroundColor: t.canvas,
      body: Stack(
        fit: StackFit.expand,
        children: [
          NeonAmbientBackdrop(
            primary: t.accent,
            secondary: t.accentSecondary,
            intensity: t.isDark ? 0.10 : 0.05,
          ),
          CustomScrollView(
            key: const PageStorageKey('mobile-settings-scroll'),
            slivers: [
              NeonSliverHeader(
                title: tr(context, '设置', 'Settings'),
                leading: canPop
                    ? NeonIconPill(
                        key: const ValueKey('mobile-settings-back'),
                        icon: Icons.arrow_back_ios_new_rounded,
                        iconSize: 18,
                        tooltip: tr(context, '返回', 'Back'),
                        onPressed: () => Navigator.of(context).maybePop(),
                      )
                    : null,
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, bottomPad),
                sliver: SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: metrics.maxContentWidth,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: NeonSpacing.md,
                        children: [
                          NeonStagger(
                            index: 0,
                            child: _buildPlaybackSection(context),
                          ),
                          NeonStagger(
                            index: 1,
                            child: _buildLyricsAndOverlaySection(context),
                          ),
                          NeonStagger(
                            index: 2,
                            child: _buildAppearanceSection(context),
                          ),
                          NeonStagger(
                            index: 3,
                            child: _buildServicesAndLibrarySection(context),
                          ),
                          NeonStagger(
                            index: 4,
                            child: _buildSystemAndStorageSection(context),
                          ),
                          MobileUpdateCard(
                            updates: widget.updates,
                            bridge: _bridge,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAppearanceSection(BuildContext context) {
    final t = context.neon;
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.preferences,
        appearance,
        appLanguage,
      ]),
      builder: (context, _) {
        final accent = widget.preferences.accent;
        final langLabel =
            appLanguage.selection?.label ??
            tr(context, '跟随系统', 'Follow system');

        return NeonGroupCard(
          title: tr(context, '外观', 'Appearance'),
          children: [
            NeonListRow(
              icon: Icons.contrast_rounded,
              title: tr(context, '外观主题', 'Theme'),
              stackedBottom: NeonSegmentedControl<ThemeMode>(
                key: const ValueKey('mobile-settings-theme-mode'),
                selected: appearance.value,
                onChanged: (mode) => appearance.value = mode,
                segments: [
                  NeonSegment<ThemeMode>(
                    value: ThemeMode.light,
                    label: tr(context, '浅色', 'Light'),
                    icon: Icons.wb_sunny_rounded,
                  ),
                  NeonSegment<ThemeMode>(
                    value: ThemeMode.dark,
                    label: tr(context, '深色', 'Dark'),
                    icon: Icons.dark_mode_rounded,
                  ),
                  NeonSegment<ThemeMode>(
                    value: ThemeMode.system,
                    label: tr(context, '跟随系统', 'System'),
                    icon: Icons.brightness_auto_rounded,
                  ),
                ],
              ),
            ),
            NeonListRow(
              key: const ValueKey('mobile-settings-accent-toggle'),
              icon: Icons.color_lens_outlined,
              title: tr(context, '主题色', 'Accent color'),
              valueText: tr(context, accent.zh, accent.en),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: t.accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: t.hairlineStrong, width: 0.7),
                    ),
                  ),
                  Icon(
                    _showAccentPicker
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: t.subtle,
                  ),
                ],
              ),
              onTap: () =>
                  setState(() => _showAccentPicker = !_showAccentPicker),
              stackedBottom: NeonAnimatedSize(
                child: !_showAccentPicker
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: NeonAccentPicker(
                          key: const ValueKey('mobile-settings-accent-picker'),
                          selected: accent,
                          labelOf: (item) => tr(context, item.zh, item.en),
                          onSelect: (next) => unawaited(
                            mobileSettingsGuard(
                              context,
                              () => widget.preferences.update(accent: next),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
            NeonListRow(
              key: const ValueKey('mobile-settings-language'),
              icon: Icons.language_rounded,
              title: tr(context, '界面语言', 'Language'),
              valueText: langLabel,
              showChevron: true,
              onTap: _openLanguagePicker,
            ),
          ],
        );
      },
    );
  }

  Widget _buildPlaybackSection(BuildContext context) {
    final t = context.neon;
    return ListenableBuilder(
      listenable: widget.preferences,
      builder: (context, _) {
        final prefs = widget.preferences;
        final startPage = prefs.startPage;
        return NeonGroupCard(
          title: tr(context, '播放', 'Playback'),
          children: [
            NeonListRow(
              key: const ValueKey('mobile-settings-start-page'),
              icon: Icons.space_dashboard_outlined,
              title: tr(context, '启动页面', 'Start page'),
              valueText: tr(context, startPage.zh, startPage.en),
              showChevron: true,
              onTap: _openStartPagePicker,
            ),
            NeonListRow(
              icon: Icons.play_circle_outline_rounded,
              title: tr(context, '启动后自动播放', 'Autoplay on launch'),
              trailing: Switch(
                key: const ValueKey('mobile-settings-autoplay'),
                value: prefs.autoPlay,
                onChanged: (v) => unawaited(
                  mobileSettingsGuard(context, () => prefs.update(autoPlay: v)),
                ),
              ),
            ),
            NeonListRow(
              icon: Icons.skip_next_rounded,
              title: tr(context, '播放失败时自动下一曲', 'Skip unplayable tracks'),
              trailing: Switch(
                key: const ValueKey('mobile-settings-skip-on-failure'),
                value: prefs.skipOnFailure,
                onChanged: (v) => unawaited(
                  mobileSettingsGuard(
                    context,
                    () => prefs.update(skipOnFailure: v),
                  ),
                ),
              ),
            ),
            NeonListRow(
              icon: Icons.waves_rounded,
              title: tr(context, '淡入淡出', 'Fade on play & pause'),
              trailing: Switch(
                key: const ValueKey('mobile-settings-fade'),
                value: prefs.fade,
                onChanged: (v) => unawaited(
                  mobileSettingsGuard(context, () => prefs.update(fade: v)),
                ),
              ),
            ),
            NeonListRow(
              icon: Icons.multitrack_audio_rounded,
              title: tr(context, '智能过渡', 'Smart transition'),
              trailing: Switch(
                key: const ValueKey('mobile-settings-smart-transition'),
                value: prefs.smartTransition,
                onChanged: (v) => unawaited(
                  mobileSettingsGuard(
                    context,
                    () => prefs.update(smartTransition: v),
                  ),
                ),
              ),
              stackedBottom: NeonAnimatedSize(
                child: !prefs.smartTransition
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: NeonSegmentedControl<int>(
                          key: const ValueKey(
                            'mobile-settings-transition-length',
                          ),
                          selected: prefs.transitionSeconds,
                          onChanged: (seconds) => unawaited(
                            mobileSettingsGuard(
                              context,
                              () => prefs.update(transitionSeconds: seconds),
                            ),
                          ),
                          segments: [
                            for (final seconds
                                in PlayerPreferences.transitionDurations)
                              NeonSegment<int>(
                                value: seconds,
                                label: tr(context, '$seconds 秒', '$seconds s'),
                              ),
                          ],
                        ),
                      ),
              ),
            ),
            NeonListRow(
              icon: Icons.notifications_none_rounded,
              title: tr(context, '切歌时通知', 'Notify on track change'),
              trailing: Switch(
                key: const ValueKey('mobile-settings-track-notification'),
                value: prefs.notification,
                onChanged: (v) => unawaited(_toggleTrackNotification(v)),
              ),
              stackedBottom: NeonAnimatedSize(
                child: !_notifierDenied
                    ? const SizedBox.shrink()
                    : Container(
                        key: const ValueKey('mobile-settings-notifier-guide'),
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: t.warningSoft,
                          borderRadius: BorderRadius.circular(NeonRadius.sm),
                          border: Border.all(
                            color: t.warning.withValues(alpha: .32),
                          ),
                        ),
                        child: Row(
                          spacing: 10,
                          children: [
                            Icon(
                              Icons.notifications_off_outlined,
                              size: 18,
                              color: t.warning,
                            ),
                            Expanded(
                              child: Text(
                                tr(
                                  context,
                                  '通知权限未开启。',
                                  'Notifications are blocked.',
                                ),
                                style: NeonTypography.bodySmall(t)
                                    .copyWith(color: t.ink),
                              ),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 32),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () =>
                                  unawaited(_openNotificationSettings()),
                              child: Text(tr(context, '去设置', 'Settings')),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildLyricsAndOverlaySection(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.lyrics, widget.desktopLyrics]),
      builder: (context, _) {
        final lyrics = widget.lyrics;
        final display = lyrics.display;
        final overlay = widget.desktopLyrics.appearance;
        final overlayActive = overlay.desktop || overlay.island;
        final enabledSourceCount = LyricSource.values
            .where(lyrics.enabled)
            .length;

        final (overlayPillLabel, overlayPillTone) = switch ((
          overlayActive,
          _overlayAccess,
        )) {
          (true, false) => (
            tr(context, '需权限', 'Needs access'),
            NeonStatusTone.warning,
          ),
          (true, _) => (
            overlay.desktop && overlay.island
                ? tr(context, '悬浮 · 迷你岛', 'Lyrics & Island')
                : overlay.island
                ? tr(context, '迷你岛', 'Island')
                : tr(context, '悬浮歌词', 'Floating'),
            NeonStatusTone.accent,
          ),
          (false, _) => (tr(context, '未开启', 'Off'), NeonStatusTone.neutral),
        };

        return NeonGroupCard(
          title: tr(context, '歌词', 'Lyrics'),
          children: [
            NeonListRow(
              key: const ValueKey('mobile-settings-overlay'),
              icon: Icons.subtitles_outlined,
              title: tr(context, '悬浮歌词与迷你岛', 'Floating Lyrics & Island'),
              trailing: NeonStatusPill(
                label: overlayPillLabel,
                tone: overlayPillTone,
                compact: true,
              ),
              showChevron: true,
              onTap: widget.onOverlaySettings,
            ),
            NeonListRow(
              key: const ValueKey('mobile-settings-lyric-sources'),
              icon: Icons.tune_rounded,
              title: tr(context, '歌词源', 'Lyric sources'),
              valueText: '$enabledSourceCount / ${LyricSource.values.length}',
              showChevron: true,
              onTap: () =>
                  unawaited(showMobileLyricSources(context, widget.lyrics)),
            ),
            NeonListRow(
              key: const ValueKey('mobile-settings-lyric-priority'),
              icon: Icons.sort_rounded,
              title: tr(context, '优先歌词源', 'Preferred source'),
              valueText:
                  lyrics.preferredSource?.labelFor(context) ??
                  tr(context, '自动匹配', 'Automatic'),
              showChevron: true,
              onTap: _openPreferredLyricSourcePicker,
            ),
            _MobileLyricOffsetRow(controller: lyrics),
            NeonListRow(
              icon: Icons.auto_awesome_rounded,
              title: tr(context, '逐词高亮', 'Word-by-word'),
              trailing: Switch(
                key: const ValueKey('mobile-settings-word-lyrics'),
                value: display.words,
                onChanged: (v) => unawaited(
                  mobileSettingsGuard(
                    context,
                    () => lyrics.setDisplay(words: v),
                  ),
                ),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NeonListRow(
                  icon: Icons.translate_rounded,
                  title: tr(context, '歌词翻译', 'Translations'),
                  trailing: Switch(
                    key: const ValueKey('mobile-settings-lyric-translation'),
                    value: display.translation,
                    onChanged: (v) => unawaited(
                      mobileSettingsGuard(
                        context,
                        () => lyrics.setDisplay(translation: v),
                      ),
                    ),
                  ),
                ),
                NeonAnimatedSize(
                  child: !display.translation
                      ? const SizedBox.shrink()
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Divider(
                              height: 0.7,
                              thickness: 0.7,
                              indent: 56,
                              color: context.neon.hairline,
                            ),
                            NeonListRow(
                              key: const ValueKey(
                                'mobile-settings-lyric-language',
                              ),
                              icon: Icons.language_rounded,
                              title: tr(context, '译文语言', 'Translation language'),
                              valueText:
                                  display.language == LyricLanguage.automatic
                                  ? tr(context, '自动', 'Automatic')
                                  : display.language.label,
                              showChevron: true,
                              onTap: _openTranslationLanguagePicker,
                            ),
                          ],
                        ),
                ),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NeonListRow(
                  icon: Icons.text_fields_rounded,
                  title: tr(context, '罗马音', 'Romanization'),
                  trailing: Switch(
                    key: const ValueKey('mobile-settings-lyric-romanization'),
                    value: display.romanization,
                    onChanged: (v) => unawaited(
                      mobileSettingsGuard(
                        context,
                        () => lyrics.setDisplay(romanization: v),
                      ),
                    ),
                  ),
                ),
                NeonAnimatedSize(
                  child: !display.romanization
                      ? const SizedBox.shrink()
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Divider(
                              height: 0.7,
                              thickness: 0.7,
                              indent: 56,
                              color: context.neon.hairline,
                            ),
                            NeonListRow(
                              key: const ValueKey(
                                'mobile-settings-reading-mode',
                              ),
                              icon: Icons.record_voice_over_outlined,
                              title: tr(
                                context,
                                '缺少中文注音时',
                                'Missing Chinese romanization',
                              ),
                              valueText: _readingModeLabel(
                                context,
                                lyrics.readingMode,
                              ),
                              showChevron: true,
                              onTap: _openReadingModePicker,
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildServicesAndLibrarySection(BuildContext context) {
    final accounts = widget.cloudLibrary.accounts;
    final sense = widget.sense;
    final ai = sense.ai;

    return ListenableBuilder(
      listenable: Listenable.merge([
        accounts,
        sense,
        sense.plugins,
        widget.collections,
        ?ai,
      ]),
      builder: (context, _) {
        final connectedAccounts = accounts.states
            .where(
              (s) => s.authorized || accounts.webSnapshot(s.platform) != null,
            )
            .length;
        final accountValue = connectedAccounts > 0
            ? tr(
                context,
                '已连 $connectedAccounts 个',
                '$connectedAccounts active',
              )
            : tr(context, '未连接', 'Not connected');

        final aiConnected = ai != null && ai.state(ai.selected).configured;
        final aiValue = aiConnected
            ? tr(context, ai.selected.label, ai.selected.englishLabel)
            : tr(context, '未连接', 'Not connected');

        final hasRecommender = sense.plugins.firstRecommender != null;
        final senseLearning = sense.learning && hasRecommender;

        return NeonGroupCard(
          title: tr(context, '曲库与服务', 'Library & services'),
          children: [
            NeonListRow(
              key: const ValueKey('mobile-settings-accounts'),
              icon: Icons.switch_account_outlined,
              title: tr(context, '音乐平台账号', 'Music accounts'),
              valueText: accountValue,
              showChevron: true,
              onTap: widget.onAccounts,
            ),
            NeonListRow(
              key: const ValueKey('mobile-settings-plugins'),
              icon: Icons.extension_outlined,
              title: tr(context, '插件中心', 'Plugins'),
              showChevron: true,
              onTap: widget.onPlugins,
            ),
            NeonListRow(
              key: const ValueKey('mobile-settings-ai'),
              icon: Icons.auto_awesome_outlined,
              title: tr(context, 'AI 服务', 'AI services'),
              valueText: aiValue,
              showChevron: true,
              onTap: widget.onAiSettings,
            ),
            NeonListRow(
              key: const ValueKey('mobile-settings-sense'),
              icon: Icons.graphic_eq_rounded,
              title: 'XL Sense',
              trailing: NeonStatusPill(
                label: senseLearning
                    ? tr(context, '学习中', 'Active')
                    : tr(context, '已暂停', 'Paused'),
                tone: senseLearning
                    ? NeonStatusTone.success
                    : NeonStatusTone.neutral,
                showDot: senseLearning,
                compact: true,
              ),
              showChevron: true,
              onTap: widget.onSense,
            ),
            NeonListRow(
              icon: Icons.history_rounded,
              title: tr(context, '记录播放历史', 'Playback history'),
              trailing: Switch(
                key: const ValueKey('mobile-settings-record-history'),
                value: widget.collections.historyEnabled,
                onChanged: (v) => unawaited(
                  mobileSettingsGuard(
                    context,
                    () => widget.collections.setHistoryEnabled(v),
                  ),
                ),
              ),
            ),
            NeonListRow(
              icon: Icons.image_search_rounded,
              title: tr(context, '查找本地歌曲封面', 'Local track covers'),
              subtitle: tr(
                context,
                '仅按曲名和歌手查询，不上传文件路径',
                'Matches by title & artist only; file paths stay local',
              ),
              trailing: Switch(
                key: const ValueKey('mobile-settings-local-covers'),
                value: widget.collections.lookupLocalCovers,
                onChanged: (v) => unawaited(
                  mobileSettingsGuard(
                    context,
                    () => widget.collections.setLookupLocalCovers(v),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSystemAndStorageSection(BuildContext context) {
    final t = context.neon;
    final (batteryLabel, batteryTone, showDot) = switch (_batteryExempt) {
      true => (tr(context, '已豁免', 'Exempt'), NeonStatusTone.success, true),
      false => (tr(context, '未豁免', 'Restricted'), NeonStatusTone.warning, false),
      null => (tr(context, '系统管理', 'System'), NeonStatusTone.neutral, false),
    };

    return NeonGroupCard(
      title: tr(context, '系统与存储', 'System & storage'),
      children: [
        NeonListRow(
          key: const ValueKey('mobile-settings-battery'),
          icon: Icons.battery_saver_rounded,
          title: tr(context, '后台播放保活', 'Background playback'),
          subtitle: _batteryExempt == false
              ? tr(
                  context,
                  '设为不受电池优化限制可减少切后台中断',
                  'Exempt from battery limits for steady playback',
                )
              : null,
          trailing: NeonStatusPill(
            label: batteryLabel,
            tone: batteryTone,
            showDot: showDot,
            compact: true,
          ),
          showChevron: true,
          onTap: () => unawaited(_openBatterySettings()),
        ),
        NeonListRow(
          key: const ValueKey('mobile-settings-cache'),
          icon: Icons.storage_rounded,
          title: tr(context, '缓存管理', 'Cache management'),
          showChevron: true,
          onTap: _openCachePage,
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonListRow(
              key: const ValueKey('mobile-settings-more-system'),
              icon: Icons.more_horiz_rounded,
              title: tr(context, '系统、诊断与许可', 'System, diagnostics & legal'),
              trailing: Icon(
                _showMoreSystem
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 20,
                color: t.subtle,
              ),
              onTap: () => setState(() => _showMoreSystem = !_showMoreSystem),
            ),
            NeonAnimatedSize(
              child: !_showMoreSystem
                  ? const SizedBox.shrink()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Divider(
                          height: 0.7,
                          thickness: 0.7,
                          indent: 56,
                          color: t.hairline,
                        ),
                        NeonListRow(
                          key: const ValueKey('mobile-settings-app-settings'),
                          icon: Icons.settings_applications_outlined,
                          title: tr(context, '应用系统设置', 'System app settings'),
                          showChevron: true,
                          onTap: () => unawaited(_openAppSettings()),
                        ),
                        Divider(
                          height: 0.7,
                          thickness: 0.7,
                          indent: 56,
                          color: t.hairline,
                        ),
                        NeonListRow(
                          icon: Icons.description_outlined,
                          title: tr(context, '诊断日志', 'Diagnostic log'),
                          subtitle: tr(
                            context,
                            '最多 1 MiB，不含凭据与曲目信息',
                            'Up to 1 MiB; no credentials or track info',
                          ),
                          trailing: NeonPillButton(
                            key: const ValueKey('mobile-settings-export-log'),
                            label: tr(context, '导出', 'Export'),
                            tone: NeonButtonTone.tonal,
                            compact: true,
                            loading: _exportingLog,
                            onPressed: _exportingLog
                                ? null
                                : () => unawaited(_exportDiagnosticLog()),
                          ),
                        ),
                        Divider(
                          height: 0.7,
                          thickness: 0.7,
                          indent: 56,
                          color: t.hairline,
                        ),
                        NeonListRow(
                          key: const ValueKey('mobile-settings-licenses'),
                          icon: Icons.policy_outlined,
                          title: tr(context, '开源许可', 'Open-source licenses'),
                          valueText: 'GPL-3.0',
                          showChevron: true,
                          onTap: () => showLicensePage(
                            context: context,
                            applicationName: 'XLMusic',
                            applicationVersion: Updates.version,
                            applicationLegalese: 'XLMusic · GPL-3.0-only',
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MobileLyricOffsetRow extends StatefulWidget {
  const _MobileLyricOffsetRow({required this.controller});

  final LyricsController controller;

  @override
  State<_MobileLyricOffsetRow> createState() => _MobileLyricOffsetRowState();
}

class _MobileLyricOffsetRowState extends State<_MobileLyricOffsetRow> {
  double? _draft;
  bool _expanded = false;

  void _commit(int ms) {
    final clamped = ms.clamp(
      -LyricsController.maxOffsetMs,
      LyricsController.maxOffsetMs,
    );
    setState(() => _draft = null);
    NeonHaptics.trigger(NeonHapticKind.selection);
    unawaited(
      mobileSettingsGuard(context, () => widget.controller.setOffset(clamped)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    const limit = LyricsController.maxOffsetMs;
    final offset = (_draft ?? widget.controller.offsetMs.toDouble()).clamp(
      -limit.toDouble(),
      limit.toDouble(),
    );
    final label = offset == 0
        ? tr(context, '无偏移', '0.0 s')
        : offset > 0
        ? '+${(offset / 1000).toStringAsFixed(1)} s'
        : '-${(offset.abs() / 1000).toStringAsFixed(1)} s';

    return NeonListRow(
      key: const ValueKey('mobile-settings-offset-toggle'),
      icon: Icons.timer_outlined,
      title: tr(context, '全局歌词偏移', 'Lyric timing offset'),
      onTap: () => setState(() => _expanded = !_expanded),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Text(
            label,
            key: const ValueKey('mobile-settings-offset-readout'),
            style: NeonTypography.tabularCaption(t)
                .copyWith(color: offset == 0 ? t.muted : t.accentInk),
          ),
          Icon(
            _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            size: 20,
            color: t.subtle,
          ),
        ],
      ),
      stackedBottom: NeonAnimatedSize(
        child: !_expanded
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                      ),
                      child: Slider(
                        key: const ValueKey('mobile-settings-lyric-offset'),
                        min: -limit.toDouble(),
                        max: limit.toDouble(),
                        divisions: limit ~/ 50,
                        value: offset,
                        label: label,
                        semanticFormatterCallback: (_) => label,
                        onChanged: (v) => setState(() => _draft = v),
                        onChangeEnd: (v) => _commit(v.round()),
                      ),
                    ),
                    Row(
                      spacing: 6,
                      children: [
                        for (final delta in const [-500, -100, 100, 500])
                          Expanded(
                            child: OutlinedButton(
                              key: ValueKey(
                                'mobile-settings-offset-step-$delta',
                              ),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 34),
                                padding: EdgeInsets.zero,
                                textStyle: NeonTypography.labelSmall(t)
                                    .copyWith(
                                      fontFeatures: NeonTypography.tabular,
                                    ),
                              ),
                              onPressed:
                                  (delta < 0 && offset <= -limit) ||
                                      (delta > 0 && offset >= limit)
                                  ? null
                                  : () => _commit(offset.round() + delta),
                              child: Text(
                                '${delta > 0 ? '+' : ''}${(delta / 1000).toStringAsFixed(1)}s',
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (offset != 0)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton(
                          key: const ValueKey('mobile-settings-offset-reset'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _commit(0),
                          child: Text(tr(context, '归零', 'Reset')),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
