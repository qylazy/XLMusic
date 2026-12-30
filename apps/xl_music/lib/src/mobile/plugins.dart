import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import '../account_ui.dart' show AccountPlatformIcon, localizedPlatformName;
import '../accounts.dart';
import '../app_language.dart';
import '../lyric_source_names.dart';
import '../lyrics_controller.dart';
import '../playback.dart';
import '../plugin_registry.dart';
import '../source_ui.dart'
    show
        defaultSourceQualities,
        formatSourceBytes,
        sourcePermissionDetail,
        sourceQualityLabel;
import '../sources.dart';
import 'library_actions.dart' show mobileGuard;
import 'neon.dart';
import 'player.dart' show showMobileLyricSources;

const _bridge = MethodChannel('com.xinglanzhenke.xlmusic/mobile');

enum _Section { local, lyrics, accounts }

class MobilePluginsPage extends StatefulWidget {
  const MobilePluginsPage({
    super.key,
    required this.sources,
    required this.plugins,
    required this.lyrics,
    required this.accounts,
    required this.deck,
    required this.onSense,
    required this.onAccounts,
    required this.onClassifier,
    required this.onPlatform,
    this.pickPlugin,
  });
  final SourceStore sources;
  final PluginRegistry plugins;
  final LyricsController lyrics;
  final AccountController accounts;
  final Deck deck;
  final VoidCallback onSense;
  final void Function(AccountPlatform? platform) onAccounts;
  final ValueChanged<String> onClassifier;
  final ValueChanged<PluginPlatform> onPlatform;
  final Future<Uint8List?> Function()? pickPlugin;

  @override
  State<MobilePluginsPage> createState() => _MobilePluginsPageState();
}

class _MobilePluginsPageState extends State<MobilePluginsPage> {
  _Section section = _Section.local;
  SourceInventory? inventory;
  Map<String, SourceCacheStats> cache = {};
  bool busy = false;
  int _generation = 0;
  String? error;
  String t(String zh, String en) => tr(context, zh, en);
  SourceStore get store => widget.sources;
  List<SourceInfo> get sources => inventory?.sources ?? const [];

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final ticket = ++_generation;
    try {
      final entries = await store.inventory();
      final usage = await store.cacheStats();
      if (mounted && ticket == _generation) {
        setState(() {
          inventory = entries;
          cache = {for (final item in usage) item.sourceId: item};
          error = null;
        });
      }
    } catch (_) {
      if (mounted && ticket == _generation) {
        setState(
          () =>
              error = t('读取插件失败，点按重试', 'Could not read plugins. Tap to retry.'),
        );
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy || !mounted) return;
    setState(() => busy = true);
    try {
      await mobileGuard(context, action);
    } finally {
      if (mounted) await _reload();
      if (mounted) setState(() => busy = false);
    }
  }

  String _signature(SourceInfo info) => switch (info.signatureStatus) {
    SourceSignatureStatus.official => t('官方插件', 'Official plugin'),
    SourceSignatureStatus.trusted => t('可信发布者', 'Trusted publisher'),
    SourceSignatureStatus.verified => t(
      '已签名，发布者未知',
      'Signed, unknown publisher',
    ),
    SourceSignatureStatus.unsigned => t('未签名', 'Unsigned'),
  };

  String _kind(SourceInfo info) {
    if (info.isLegacy) return t('音源', 'Audio source');
    if (info.permissions.contains('recommend.rank')) {
      return t('智能推荐', 'Recommender');
    }
    if (info.permissions.contains('ai.classify')) {
      return t('歌曲分类', 'Classification');
    }
    if (info.platform != null) return t('音乐平台', 'Music platform');
    return t('界面扩展', 'Interface');
  }

  Widget _mark(SourceInfo info) {
    if (info.platform != null) {
      return AccountPlatformIcon(platform: info.platform, size: 36);
    }
    final t = context.neon;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: t.accentSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: Icon(
        info.permissions.contains('recommend.rank')
            ? Icons.graphic_eq_rounded
            : info.permissions.contains('ai.classify')
            ? Icons.auto_awesome_rounded
            : info.isLegacy
            ? Icons.headphones_rounded
            : Icons.extension_outlined,
        size: 19,
        color: t.accentInk,
      ),
    );
  }

  Future<void> _install([String? builtIn]) => _run(() async {
    final Uint8List? data;
    if (builtIn != null) {
      data = Uint8List.sublistView(
        await rootBundle.load('assets/plugins/$builtIn.xlplugin'),
      );
    } else {
      data =
          await (widget.pickPlugin?.call() ??
              _bridge.invokeMethod<Uint8List>('pickPlugin'));
    }
    if (data == null || !mounted) return;
    final info = await store.inspectBytes(data);
    if (!mounted) return;
    if (sources.any((s) => s.id == info.id)) {
      showNeonToast(
        context,
        t('该插件已安装，请先卸载旧版本。', 'Uninstall the existing version first.'),
      );
      return;
    }
    final approved = await _review(info, install: true);
    if (approved != true || !mounted) return;
    await store.install(info);
    if (mounted) {
      showNeonToast(
        context,
        t('已安装并启用 ${info.name}', '${info.name} installed and enabled'),
      );
    }
  });

  VoidCallback? _openActionFor(SourceInfo info) {
    if (!info.enabled) return null;
    if (info.isLegacy && info.permissions.contains('audio.resolve')) {
      return () => _resolve(info);
    }
    if (widget.plugins.recommender(info.id) != null) return widget.onSense;
    if (widget.plugins.classifier(info.id) != null) {
      return () => widget.onClassifier(info.id);
    }
    final platform = widget.plugins.byId(info.id);
    if (platform != null) return () => widget.onPlatform(platform);
    return null;
  }

  Future<bool?> _review(
    SourceInfo info, {
    bool install = false,
  }) => showNeonSheet<bool>(
    context,
    builder: (ctx) {
      final english = appLanguage.value == AppLanguage.english;
      final unsigned = info.signatureStatus == SourceSignatureStatus.unsigned;
      final pad = ctx.neonMetrics.pagePadding;
      final item = cache[info.id];
      final open = install ? null : _openActionFor(info);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          NeonSheetHeader(
            title: info.name,
            subtitle: '${_kind(info)}  ·  v${info.version}',
            leading: _mark(info),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(pad, 12, pad, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  NeonGroupCard(
                    children: [
                      NeonListRow(
                        title: _signature(info),
                        subtitle: unsigned
                            ? t(
                                '仅安装来自可信来源的文件。',
                                'Only install files from sources you trust.',
                              )
                            : info.id,
                        icon: unsigned
                            ? Icons.gpp_maybe_outlined
                            : Icons.verified_user_outlined,
                        iconColor: unsigned
                            ? ctx.neon.warning
                            : ctx.neon.accentInk,
                      ),
                      if (info.publisherKey != null)
                        NeonListRow(
                          title: t('发布者公钥', 'Publisher key'),
                          stackedBottom: SelectableText(
                            info.publisherKey!,
                            style: NeonTypography.bodySmall(ctx.neon),
                          ),
                        ),
                    ],
                  ),
                  NeonGroupCard(
                    title: t('请求的权限', 'Requested permissions'),
                    children: [
                      for (final permission in info.permissions)
                        Builder(
                          builder: (_) {
                            final (label, description) = sourcePermissionDetail(
                              permission,
                              legacy: info.isLegacy,
                              english: english,
                            );
                            return NeonListRow(
                              title: label,
                              subtitle: description,
                            );
                          },
                        ),
                      if (info.permissions.isEmpty)
                        NeonListRow(
                          title: t('未请求额外权限', 'No extra permissions'),
                        ),
                    ],
                  ),
                  NeonGroupCard(
                    title: t('允许访问的域名', 'Allowed domains'),
                    children: [
                      if (info.hosts.isEmpty)
                        NeonListRow(
                          title: t('无网络域名', 'No network hosts'),
                          icon: Icons.wifi_off_rounded,
                        )
                      else
                        for (final host in info.hosts)
                          NeonListRow(title: host, icon: Icons.public_rounded),
                    ],
                  ),
                  if (info.contributes.isNotEmpty)
                    NeonGroupCard(
                      title: t('界面改动', 'Interface changes'),
                      children: [
                        for (final change in info.contributes)
                          NeonListRow(
                            title: english
                                ? '${change.slot} · ${change.op} · ${change.label ?? change.id}'
                                : change.description.replaceAll('侧栏', '导航'),
                            subtitle: change.command,
                          ),
                      ],
                    ),
                  if (!install)
                    NeonGroupCard(
                      children: [
                        if (open != null)
                          NeonListRow(
                            title: info.isLegacy
                                ? t('点歌', 'Play a request')
                                : t('打开 ${info.name}', 'Open ${info.name}'),
                            icon: info.isLegacy
                                ? Icons.play_arrow_rounded
                                : Icons.arrow_forward_rounded,
                            showChevron: true,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              open();
                            },
                          ),
                        if (item != null && item.files > 0)
                          NeonListRow(
                            title: t('清空音频缓存', 'Clear audio cache'),
                            valueText: formatSourceBytes(item.bytes),
                            icon: Icons.cleaning_services_outlined,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _clear(info);
                            },
                          ),
                        NeonListRow(
                          title: t('卸载插件', 'Uninstall plugin'),
                          destructive: true,
                          icon: Icons.delete_outline_rounded,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _uninstall(
                              info.id,
                              info.name,
                              () => store.uninstall(info),
                            );
                          },
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 4, pad, 14),
            child: NeonPillButton(
              key: const ValueKey('plugin-confirm'),
              label: install
                  ? t('同意并安装', 'Agree and install')
                  : t('完成', 'Done'),
              expanded: true,
              onPressed: () => Navigator.of(ctx).pop(install),
            ),
          ),
        ],
      );
    },
  );

  Future<void> _clear([SourceInfo? info]) async {
    final consent = await showNeonConfirmSheet(
      context,
      title: t('清空音频缓存？', 'Clear audio cache?'),
      message:
          info?.name ??
          t('所有音源的缓存将被移除，本地导入的音乐会保留。', 'Imported music will be kept.'),
      cancelLabel: t('取消', 'Cancel'),
      confirmLabel: t('清空', 'Clear'),
      destructive: true,
    );
    if (mounted && consent) {
      await _run(() => store.clearCache(sourceId: info?.id));
    }
  }

  Future<void> _uninstall(
    String id,
    String name,
    Future<void> Function() action,
  ) async {
    final consent = await showNeonConfirmSheet(
      context,
      title: t('卸载「$name」？', 'Uninstall $name?'),
      message: t(
        '将移除插件、界面扩展和该音源的缓存。已创建的本地歌单会保留。',
        'This removes the plugin, its controls and its audio cache. Local playlists are kept.',
      ),
      cancelLabel: t('取消', 'Cancel'),
      confirmLabel: t('卸载', 'Uninstall'),
      destructive: true,
    );
    if (mounted && consent) await _run(action);
  }

  void _resolve(SourceInfo info) {
    unawaited(
      showNeonSheet<String>(
        context,
        builder: (_) => _ResolveTrack(
          primary: info,
          sources: sources,
          store: store,
          deck: widget.deck,
        ),
      ).then((message) {
        if (!mounted) return;
        if (message != null) showNeonToast(context, message);
        unawaited(_reload());
      }),
    );
  }

  Widget _installedRow(SourceInfo info) {
    final bytes = cache[info.id]?.bytes ?? 0;
    final open = _openActionFor(info);
    final unsigned = info.signatureStatus == SourceSignatureStatus.unsigned;
    final meta = [
      _kind(info),
      if (unsigned) _signature(info),
      if (bytes > 0) formatSourceBytes(bytes),
    ].join(' · ');

    return NeonListRow(
      key: ValueKey('plugin-${info.id}'),
      leading: _mark(info),
      title: info.name,
      subtitle: meta,
      onTap: () => _review(info),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (open != null)
            NeonIconPill(
              icon: info.isLegacy
                  ? Icons.play_arrow_rounded
                  : Icons.open_in_new_rounded,
              size: 34,
              iconSize: 17,
              tooltip: info.isLegacy
                  ? t('点歌', 'Play a request')
                  : t('打开 ${info.name}', 'Open ${info.name}'),
              onPressed: open,
            ),
          Switch.adaptive(
            value: info.enabled,
            onChanged: busy
                ? null
                : (v) => _run(() => store.setEnabled(info, v)),
          ),
        ],
      ),
    );
  }

  List<Widget> _local() {
    final total = cache.values.fold<int>(0, (sum, entry) => sum + entry.bytes);
    final hasSense = sources.any((s) => s.id == 'org.xlmusic.sense');
    final hasClassifier = sources.any((s) => s.id == 'org.xlmusic.classifier');
    return [
      if (error != null)
        NeonListRow(title: error!, icon: Icons.refresh_rounded, onTap: _reload),
      if (inventory == null && error == null)
        Center(
          child: NeonMotion.reduced(context)
              ? Icon(
                  Icons.hourglass_top_rounded,
                  size: 26,
                  color: context.neon.accentInk,
                )
              : CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: context.neon.accent,
                ),
        ),
      if (sources.isNotEmpty)
        NeonGroupCard(
          title: t('已安装', 'Installed'),
          footer: t(
            '点按插件可查看权限、域名与管理选项。',
            'Tap a plugin to review permissions, domains, or uninstall.',
          ),
          children: [for (final plugin in sources) _installedRow(plugin)],
        ),
      if (inventory != null && (!hasSense || !hasClassifier))
        NeonGroupCard(
          title: t('随附插件', 'Included'),
          children: [
            if (!hasSense)
              NeonListRow(
                key: const ValueKey('install-sense'),
                title: 'XL Sense',
                icon: Icons.graphic_eq_rounded,
                showChevron: true,
                subtitle: t('本地选歌与智能推荐', 'Local picks & recommendations'),
                onTap: busy ? null : () => _install('sense'),
              ),
            if (!hasClassifier)
              NeonListRow(
                key: const ValueKey('install-classifier'),
                icon: Icons.auto_awesome_rounded,
                showChevron: true,
                title: t('本地歌曲 AI 分类', 'Music classification'),
                subtitle: t('按曲风分组建歌单', 'Group tracks into playlists'),
                onTap: busy ? null : () => _install('classifier'),
              ),
          ],
        ),
      for (final issue in inventory?.issues ?? const <SourceIssue>[])
        NeonGroupCard(
          children: [
            NeonListRow(
              title: issue.id,
              subtitle: issue.message,
              icon: Icons.warning_amber_rounded,
            ),
            NeonListRow(
              title: t('移除损坏的插件', 'Remove invalid plugin'),
              destructive: true,
              onTap: () => _uninstall(
                issue.id,
                issue.id,
                () => store.uninstallBroken(issue),
              ),
            ),
          ],
        ),
      NeonGroupCard(
        children: [
          NeonListRow(
            title: t('从文件安装 (.xlplugin)', 'Install from .xlplugin file'),
            icon: Icons.add_rounded,
            showChevron: true,
            enabled: !busy,
            onTap: busy ? null : _install,
          ),
          if (total > 0)
            NeonListRow(
              title: t('清空音源缓存', 'Clear source cache'),
              valueText: formatSourceBytes(total),
              icon: Icons.cleaning_services_rounded,
              onTap: () => _clear(),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.lyrics,
      widget.accounts,
      widget.plugins,
    ]),
    builder: (context, _) {
      final enabled = lyricCatalog
          .where((p) => widget.lyrics.enabled(p.source))
          .length;
      final accounts = widget.accounts.states;
      final installed = accounts.where((s) => s.installed).length;
      final neon = context.neon;
      final metrics = context.neonMetrics;
      final pad = metrics.pagePadding;
      final reduced = NeonMotion.reduced(context);
      final localItems = section == _Section.local
          ? _local()
          : const <Widget>[];
      return Scaffold(
        backgroundColor: neon.canvas,
        appBar: AppBar(
          backgroundColor: neon.canvas,
          foregroundColor: neon.ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            t('插件中心', 'Plugins'),
            style: NeonTypography.titleMedium(neon).copyWith(fontSize: 18),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: metrics.maxContentWidth),
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad, 8, pad, 12),
                    child: NeonSegmentedControl<_Section>(
                      selected: section,
                      onChanged: (v) => setState(() => section = v),
                      segments: [
                        NeonSegment(
                          value: _Section.local,
                          label: t('本地插件', 'Plugins'),
                        ),
                        NeonSegment(
                          value: _Section.lyrics,
                          label: t('歌词源', 'Lyrics'),
                          badge: '$enabled',
                        ),
                        NeonSegment(
                          value: _Section.accounts,
                          label: t('平台账号', 'Accounts'),
                          badge: '$installed',
                        ),
                      ],
                    ),
                  ),
                  if (busy)
                    reduced
                        ? Divider(height: 2, thickness: 2, color: neon.accent)
                        : const LinearProgressIndicator(minHeight: 2),
                  Expanded(
                    child: NeonFadeSlide(
                      child: RefreshIndicator(
                        key: ValueKey(section),
                        color: neon.accent,
                        backgroundColor: neon.surfaceElevated,
                        onRefresh: _reload,
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(pad, 8, pad, 28),
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            if (section == _Section.local)
                              for (var i = 0; i < localItems.length; i++)
                                Padding(
                                  padding: EdgeInsets.only(
                                    bottom: localItems[i] is Padding ? 8 : 16,
                                  ),
                                  child: localItems[i],
                                ),
                            if (section == _Section.lyrics)
                              NeonGroupCard(
                                children: [
                                  for (final provider in lyricCatalog)
                                    NeonListRow(
                                      title: provider.source.labelFor(context),
                                      icon: Icons.lyrics_outlined,
                                      showChevron: true,
                                      valueText:
                                          !widget.lyrics.installed(
                                            provider.source,
                                          )
                                          ? t('未安装', 'Not installed')
                                          : widget.lyrics.enabled(
                                              provider.source,
                                            )
                                          ? t('已启用', 'Enabled')
                                          : t('已停用', 'Disabled'),
                                      onTap: () => showMobileLyricSources(
                                        context,
                                        widget.lyrics,
                                      ),
                                    ),
                                ],
                              ),
                            if (section == _Section.accounts)
                              NeonGroupCard(
                                children: [
                                  for (final state in accounts)
                                    NeonListRow(
                                      title: localizedPlatformName(
                                        context,
                                        state.platform,
                                      ),
                                      leading: AccountPlatformIcon(
                                        platform: state.platform,
                                        size: 32,
                                      ),
                                      valueText: state.authorized
                                          ? t('已连接', 'Connected')
                                          : state.enabled
                                          ? t('未连接', 'Disconnected')
                                          : state.installed
                                          ? t('已停用', 'Disabled')
                                          : t('未安装', 'Not installed'),
                                      showChevron: true,
                                      onTap: () =>
                                          widget.onAccounts(state.platform),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Choices apply to exactly one request. Neither backup sources nor the
/// system proxy receive a search term without an explicit selection.
class _ResolveTrack extends StatefulWidget {
  const _ResolveTrack({
    required this.primary,
    required this.sources,
    required this.store,
    required this.deck,
  });
  final SourceInfo primary;
  final List<SourceInfo> sources;
  final SourceStore store;
  final Deck deck;
  @override
  State<_ResolveTrack> createState() => _ResolveTrackState();
}

class _ResolveTrackState extends State<_ResolveTrack> {
  final title = TextEditingController();
  final artist = TextEditingController();
  late final qualities = widget.primary.qualities ?? defaultSourceQualities;
  late String quality = qualities.first;
  final _backups = <String>{};
  bool _proxy = false;
  bool _showAdvanced = false;
  AccountOperation? _pending;
  String? _error;
  String t(String zh, String en) => tr(context, zh, en);
  bool get busy => _pending != null;
  List<SourceInfo> get options => widget.sources
      .where(
        (s) =>
            s.enabled &&
            s.isLegacy &&
            s.id != widget.primary.id &&
            (s.qualities?.contains(quality) ?? true),
      )
      .toList();

  @override
  void dispose() {
    _pending?.cancel();
    title.dispose();
    artist.dispose();
    super.dispose();
  }

  Future<void> _play() async {
    if (busy || title.text.trim().isEmpty) return;
    final query = title.text.trim();
    final by = artist.text.trim();
    final op = AccountOperation();
    setState(() {
      _pending = op;
      _error = null;
    });
    try {
      final result = await widget.store.fetchTrack(
        sources: [
          widget.primary,
          ...options.where((s) => _backups.contains(s.id)),
        ],
        title: query,
        artist: by,
        quality: quality,
        allowFallback: _backups.isNotEmpty,
        useSystemProxy: _proxy,
        cancellation: op,
      );
      if (!mounted || _pending != op) return;
      op.check();
      await widget.deck.open([
        LibraryTrack(
          path: result.file.path,
          title: query,
          artist: by,
          album: result.source.name,
          durationMs: 0,
        ),
      ], 0);
      if (!mounted) return;
      if (!widget.deck.playing) {
        setState(
          () =>
              _error = t('音频未能播放，请重试', 'Unable to play this file. Try again.'),
        );
        return;
      }
      final cached = result.fromCache ? t(' · 来自缓存', ' · Cached') : '';
      Navigator.of(context).pop(
        '${result.source.name} · ${sourceQualityLabel(result.quality)}$cached',
      );
    } on SourceFetchException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = t(
            '请求未完成，请检查网络和音源',
            'Check the connection and the source.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      context.neonMetrics.pagePadding,
      0,
      context.neonMetrics.pagePadding,
      18,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        NeonSheetHeader(
          title: t('点歌', 'Play a request'),
          subtitle: widget.primary.name,
        ),
        TextField(
          controller: title,
          enabled: !busy,
          maxLength: 200,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: t('歌名', 'Song title'),
            counterText: '',
          ),
        ),
        TextField(
          controller: artist,
          enabled: !busy,
          maxLength: 200,
          onSubmitted: (_) => _play(),
          decoration: InputDecoration(
            labelText: t('歌手（可选）', 'Artist (optional)'),
            counterText: '',
          ),
        ),
        NeonSegmentedControl<String>(
          segments: [
            for (final value in qualities)
              NeonSegment(
                value: value,
                label: sourceQualityLabel(value, showRaw: false),
              ),
          ],
          selected: quality,
          onChanged: (value) {
            if (!busy) {
              setState(() {
                quality = value;
                _backups.clear();
              });
            }
          },
        ),
        NeonGroupCard(
          children: [
            NeonListRow(
              icon: Icons.tune_rounded,
              title: t('高级选项', 'Advanced options'),
              valueText: (_backups.isNotEmpty || _proxy)
                  ? t('已启用', 'Active')
                  : null,
              trailing: Icon(
                _showAdvanced
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                color: context.neon.subtle,
              ),
              onTap: () => setState(() => _showAdvanced = !_showAdvanced),
            ),
            if (_showAdvanced) ...[
              for (final source in options)
                NeonListRow(
                  title: t('备用 · ${source.name}', 'Fallback · ${source.name}'),
                  subtitle: source.hosts.join(' · '),
                  trailing: Switch.adaptive(
                    value: _backups.contains(source.id),
                    onChanged: busy
                        ? null
                        : (enable) => setState(() {
                            if (enable) {
                              _backups.add(source.id);
                            } else {
                              _backups.remove(source.id);
                            }
                          }),
                  ),
                ),
              NeonListRow(
                title: t('本次允许使用系统代理', 'Allow system proxy once'),
                subtitle: t(
                  '仅在域名解析为 Fake-IP 时使用本机 HTTPS 代理。',
                  'Only for Fake-IP results with Android local HTTPS proxy.',
                ),
                trailing: Switch.adaptive(
                  value: _proxy,
                  onChanged: busy ? null : (v) => setState(() => _proxy = v),
                ),
              ),
            ],
          ],
        ),
        if (_error != null)
          Text(
            _error!,
            style: NeonTypography.bodyMedium(context.neon)
                .copyWith(color: context.neon.danger),
          ),
        NeonPillButton(
          label: t('播放', 'Play'),
          icon: Icons.play_arrow_rounded,
          loading: busy,
          expanded: true,
          onPressed: title.text.trim().isEmpty || busy ? null : _play,
        ),
      ],
    ),
  );
}
