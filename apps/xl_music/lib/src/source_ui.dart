import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'account_ui.dart' show AccountPlatformIcon;
import 'app_language.dart';
import 'design.dart';
import 'library.dart';
import 'motion.dart';
import 'playback.dart';
import 'sources.dart';

part 'source_ui_dialogs.dart';

const defaultSourceQualities = ['standard', 'high', 'lossless'];

String formatSourceBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
}

String sourceQualityLabel(String raw, {bool showRaw = true}) => switch (raw) {
  'standard' => appLanguage.value.text(
    showRaw ? '标准 (standard)' : '标准',
    'Standard',
  ),
  'high' => appLanguage.value.text(
    showRaw ? '高品质 (high)' : '高品质',
    'High quality',
  ),
  'lossless' => appLanguage.value.text(
    showRaw ? '无损 (lossless)' : '无损',
    'Lossless',
  ),
  _ => raw,
};

String sourceSignatureLabel(SourceSignatureStatus status) => switch (status) {
  SourceSignatureStatus.official => '官方插件',
  SourceSignatureStatus.trusted => '可信发布者',
  SourceSignatureStatus.verified => '已签名 · 未知发布者',
  SourceSignatureStatus.unsigned => '未签名',
};

String sourceKeyPreview(String key) => key.length <= 20
    ? key
    : '${key.substring(0, 10)}…${key.substring(key.length - 6)}';

(String title, String detail) sourcePermissionDetail(
  String permission, {
  bool legacy = true,
  bool english = false,
}) {
  final language = english ? AppLanguage.english : AppLanguage.chinese;
  return switch (permission) {
    'recommend.rank' when english => (
      'Local ranking',
      'Sorts anonymous scores and artist groups. No access to listening records, song names, accounts or playback controls.',
    ),
    'recommend.rank' => (
      '本地推荐排序',
      '按临时编号、歌手分组、熟悉度和评分排序。无法读取歌名、播放历史、账号或直接控制播放。',
    ),
    'library.metadata' when english => (
      'Selected song information',
      'Reads titles, artists and albums for songs in the selected scope. Audio and file paths stay private.',
    ),
    'library.metadata' => ('所选歌曲信息', '读取所选范围内的歌名、歌手和专辑，不读取音频和文件路径。'),
    'ai.classify' when english => (
      'Optional AI classification',
      'Starting an AI run sends these fields to your selected AI service. Requests may incur charges. Offline mode uses local rules.',
    ),
    'ai.classify' => (
      '可选 AI 分类',
      '点击开始 AI 分类后，由播放器将这些字段交给所选 AI 服务，可能产生费用。也可使用离线规则。',
    ),
    'playlists.create' when english => (
      'Create local playlists',
      'After you review and confirm, XLMusic creates a new playlist for each checked group. Existing playlists remain unchanged.',
    ),
    'playlists.create' => ('创建本地歌单', '预览并确认后，由播放器为勾选的分组新建本地歌单，已有歌单保持不变。'),
    'library.playlists' => (
      language.text('个人歌单', 'My playlists'),
      language.text('在「歌单」展示本平台的个人歌单及曲目。', 'Show playlists and their tracks.'),
    ),
    'library.recommendations' => (
      language.text('推荐歌单', 'Featured playlists'),
      language.text(
        '在「推荐歌单」展示本平台的推荐内容及曲目。',
        'Show featured playlists and tracks.',
      ),
    ),
    'library.daily' => (
      language.text('每日推荐', 'Daily picks'),
      language.text('在「每日推荐」展示本平台的每日歌曲。', 'Show daily recommendations.'),
    ),
    'library.favorites' => (
      language.text('我喜欢的', 'Favorites'),
      language.text(
        '合并展示本平台提供的喜欢列表，不改动原有收藏。',
        'Include favorites from this service without changing saved songs.',
      ),
    ),
    'search.tracks' => (
      language.text('歌曲搜索', 'Song search'),
      language.text(
        '接收全局歌曲搜索词并返回本平台的歌曲。',
        'Receive search terms and return matching songs.',
      ),
    ),
    'search.artists' => (
      language.text('歌手搜索', 'Artist search'),
      language.text(
        '接收全局歌手搜索词并返回本平台的歌手。',
        'Receive artist searches and return matching artists.',
      ),
    ),
    'track.actions' => (
      language.text('歌曲菜单', 'Track menu'),
      language.text(
        '使用本平台的曲目 ID 和所选操作获取相关歌曲。',
        'Find related songs using the track ID and chosen action.',
      ),
    ),
    'catalog.fetch' => (
      language.text('在线曲库', 'Online catalog'),
      language.text(
        '可请求获准域名的公开曲库数据。',
        'Read public catalog data from approved domains.',
      ),
    ),
    'artwork.fetch' => (
      language.text('封面', 'Artwork'),
      language.text(
        '允许播放器从已批准的域名加载本平台的图片。',
        'Load images from approved domains.',
      ),
    ),
    'audio.resolve' when legacy => (
      language.text('单曲音频地址解析', 'Audio URL'),
      language.text(
        '仅接收你输入的歌名、歌手与请求音质，返回单曲音频地址。',
        'Resolve a song using only the title, artist, and requested quality.',
      ),
    ),
    'audio.resolve' => (
      language.text('平台播放', 'Streaming'),
      language.text(
        '接收本平台的曲目 ID、歌名、歌手和音质，返回音频地址。',
        'Resolve audio using the track ID, title, artist, and quality.',
      ),
    ),
    'ui.extend' => (
      language.text('界面扩展', 'Interface'),
      language.text(
        '只影响指定入口，停用或卸载即可恢复。',
        'Change specific controls. Disable or uninstall to restore them.',
      ),
    ),
    _ => (
      permission,
      language.text('插件声明的权限标识。', 'Permission requested by this plugin.'),
    ),
  };
}

typedef OpenPluginPlatform = void Function(
  PluginPlatform platform, {
  required bool favorites,
});

extension _PluginPresentation on SourceInfo {
  String kind(BuildContext context) {
    if (isLegacy) return tr(context, '音源', 'Audio source');
    if (permissions.contains('recommend.rank')) {
      return tr(context, '智能推荐', 'Music recommender');
    }
    if (classifier) return tr(context, '歌曲分类', 'Song classifier');
    if (platform == null) return tr(context, '功能扩展', 'Interface');
    if (contributes.isNotEmpty) {
      return tr(context, '音乐平台与功能扩展', 'Platform & interface');
    }
    return tr(context, '音乐平台', 'Music platform');
  }

  bool get classifier => permissions.contains('ai.classify');
  bool get hasCatalog =>
      permissions.contains('library.playlists') ||
      permissions.contains('library.daily') ||
      permissions.contains('library.recommendations');
  bool get searchable => permissions.contains('search.tracks');
  bool get hasAudio => permissions.contains('audio.resolve');
  int get hiddenCount => contributes.where((c) => c.op == 'remove').length;

  String features(BuildContext context) => [
    if (permissions.contains('recommend.rank'))
      tr(
        context,
        '本地推荐 · 跨平台选歌 · 智能续播',
        'Local ranking · Cross-platform mixes · Auto-fill',
      ),
    if (classifier)
      tr(
        context,
        '离线或 AI 分类 · 预览分组 · 创建本地歌单',
        'Offline or AI classification · Review groups · Create local playlists',
      ),
    if (permissions.contains('library.playlists'))
      tr(context, '个人歌单', 'Playlists'),
    if (permissions.contains('library.daily'))
      tr(context, '每日推荐', 'Daily picks'),
    if (permissions.contains('library.recommendations'))
      tr(context, '推荐歌单', 'Recommendations'),
    if (permissions.contains('library.favorites'))
      tr(context, '我喜欢的', 'Favorites'),
    if (searchable)
      permissions.contains('search.artists')
          ? tr(context, '歌曲与歌手搜索', 'Song & artist search')
          : tr(context, '歌曲搜索', 'Song search'),
    if (platform != null)
      hasAudio
          ? tr(context, '可播放', 'Playback')
          : tr(context, '仅浏览', 'Browse only'),
    if (contributes.isNotEmpty &&
        !classifier &&
        !permissions.contains('recommend.rank'))
      tr(
        context,
        '${contributes.length} 项界面改动',
        '${contributes.length} UI changes',
      ),
  ].join(' · ');
}

typedef _SourceSnapshot = ({
  SourceInventory inventory,
  List<SourceCacheStats> cache,
});

typedef _ResolveRequest = ({
  String title,
  String artist,
  String quality,
  bool allowFallback,
  List<SourceInfo> fallbacks,
  bool useSystemProxy,
});

typedef SourceFetchTrack = Future<SourceFetchResult> Function({
  required List<SourceInfo> sources,
  required String title,
  String artist,
  required String quality,
  bool allowFallback,
  bool useSystemProxy,
  SourceTrackId? trackId,
});

typedef _LastFetchFeedback = ({
  String title,
  SourceFetchResult? result,
  SourceFetchException? failure,
});

/// Installs and manages local audio, platform and interface plugins.
/// Only legacy sources participate in the manual playback/fallback dialog.
class SourcesSection extends StatefulWidget {
  const SourcesSection({
    required this.store,
    required this.deck,
    this.embedded = false,
    this.pickPluginFile,
    this.onOpenPlatform,
    this.fetchTrack,
    super.key,
  });

  final SourceStore store;
  final Deck deck;

  /// When true, omits the standalone page title/theme button so it nests cleanly
  /// inside [PluginHub].
  final bool embedded;

  /// Optional test hook overriding the native file picker for `.xlplugin` import.
  final Future<File?> Function()? pickPluginFile;

  /// Opens a contributed library or search independently of account deep links.
  final OpenPluginPlatform? onOpenPlatform;

  /// Optional test hook intercepting [SourceStore.fetchTrack] calls with the
  /// exact same parameter signature.
  final SourceFetchTrack? fetchTrack;

  @override
  State<SourcesSection> createState() => _SourcesSectionState();
}

class _SourcesSectionState extends State<SourcesSection> {
  _SourceSnapshot? _data;
  Object? _loadError;
  bool _loading = true;
  bool _busy = false;
  bool _dialogOpen = false;
  int _loadGeneration = 0;
  _LastFetchFeedback? _lastFeedback;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<_SourceSnapshot> _loadSnapshot() async {
    final inventory = await widget.store.inventory();
    final cache = await widget.store.cacheStats();
    return (inventory: inventory, cache: cache);
  }

  Future<void> _reload({bool clearError = true}) async {
    final gen = ++_loadGeneration;
    if (clearError && _loadError != null && mounted) {
      setState(() => _loadError = null);
    }
    try {
      final snapshot = await _loadSnapshot();
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _data = snapshot;
        _loadError = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _loadError = error;
        _loading = false;
      });
    }
  }

  @override
  void didUpdateWidget(SourcesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      _data = null;
      _loadError = null;
      _loading = true;
      _lastFeedback = null;
      unawaited(_reload());
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await guard(context, action);
      if (!mounted) return;
      await _reload();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _refresh() {
    if (_busy) return;
    unawaited(_reload());
  }

  Future<File?> _pickFile() async {
    final custom = widget.pickPluginFile;
    if (custom != null) return custom();
    final files = await FilePicker.pickFiles(
      dialogTitle: tr(
        context,
        '选择 XLMusic 插件 (.xlplugin)',
        'Choose an XLMusic plugin (.xlplugin)',
      ),
    );
    if (files.isEmpty) return null;
    final path = files.single.path;
    return path == null ? null : File(path);
  }

  Future<void> _install({bool sense = false}) async {
    if (_busy || _dialogOpen) return;
    _dialogOpen = true;
    File? file;
    try {
      if (!sense) file = await _pickFile();
    } catch (error) {
      if (mounted) message(context, error);
      return;
    } finally {
      _dialogOpen = false;
    }
    if ((!sense && file == null) || !mounted) return;

    SourceInfo? info;
    setState(() => _busy = true);
    try {
      info = sense
          ? await widget.store.inspectBytes(
              (await rootBundle.load('assets/plugins/sense.xlplugin')).buffer
                  .asUint8List(),
            )
          : await widget.store.inspect(file!);
    } catch (error) {
      if (mounted) message(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (info == null || !mounted) return;

    _dialogOpen = true;
    bool? approved;
    try {
      approved = await _showSourceInstallDialog(context, info);
    } finally {
      _dialogOpen = false;
    }
    if (approved == true && mounted) {
      final target = info;
      await _run(() async {
        await widget.store.install(target);
        if (mounted) {
          message(
            context,
            tr(
              context,
              '已安装并启用「${target.name}」',
              'Installed and enabled ${target.name}',
            ),
          );
        }
      });
    }
  }

  Future<void> _resolve(SourceInfo primary, List<SourceInfo> allSources) async {
    if (_busy || _dialogOpen || !primary.isLegacy) return;
    final enabledSources = [
      for (final s in allSources)
        if (s.enabled && s.isLegacy) s,
    ];
    _dialogOpen = true;
    _ResolveRequest? request;
    try {
      request = await _showResolveTrackDialog(
        context,
        primary: primary,
        allEnabled: enabledSources,
      );
    } finally {
      _dialogOpen = false;
    }
    if (request == null || !mounted) return;
    final title = request.title.trim();
    final artist = request.artist.trim();
    if (title.isEmpty) {
      message(
        context,
        FormatException(tr(context, '请输入歌名', 'Enter a song title')),
      );
      return;
    }

    final candidates = [
      primary,
      if (request.allowFallback)
        for (final fb in request.fallbacks)
          if (fb.id != primary.id) fb,
    ];

    SourceFetchException? fetchFailure;
    final selectedQuality = request.quality;
    final useFallback = request.allowFallback && candidates.length > 1;
    final useSystemProxy = request.useSystemProxy;
    final fetch = widget.fetchTrack ?? widget.store.fetchTrack;
    await _run(() async {
      try {
        final result = await fetch(
          sources: candidates,
          title: title,
          artist: artist,
          quality: selectedQuality,
          allowFallback: useFallback,
          useSystemProxy: useSystemProxy,
        );
        if (!mounted) return;
        setState(() {
          _lastFeedback = (title: title, result: result, failure: null);
        });
        await widget.deck.open([
          LibraryTrack(
            path: result.file.path,
            title: title,
            artist: artist,
            album: result.source.name,
            durationMs: 0,
          ),
        ], 0);
        if (mounted) {
          final cacheHint = result.fromCache
              ? tr(context, ' · 命中本地缓存', ' · Cached')
              : '';
          final switched = result.source.id != primary.id
              ? tr(
                  context,
                  '（已从「${primary.name}」切换）',
                  ' (switched from ${primary.name})',
                )
              : '';
          message(
            context,
            tr(
              context,
              '正在播放「$title」· 来源：${result.source.name}$switched · ${sourceQualityLabel(result.quality, showRaw: false)}$cacheHint',
              'Playing “$title” · ${result.source.name}$switched${sourceQualityLabel(result.quality, showRaw: false)}$cacheHint',
            ),
          );
        }
      } on SourceFetchException catch (error) {
        fetchFailure = error;
        if (mounted) {
          setState(() {
            _lastFeedback = (title: title, result: null, failure: error);
          });
        }
      }
    });

    if (fetchFailure != null && mounted) {
      _dialogOpen = true;
      try {
        await _showFetchAttemptsDialog(
          context,
          title: title,
          attempts: fetchFailure!.attempts,
          errorMessage: fetchFailure!.message,
        );
      } finally {
        _dialogOpen = false;
      }
    }
  }

  Future<void> _deleteSource(SourceInfo source) async {
    if (_busy || _dialogOpen) return;
    _dialogOpen = true;
    bool? confirmed;
    try {
      confirmed = await _showUninstallSourceDialog(context, source);
    } finally {
      _dialogOpen = false;
    }
    if (confirmed == true && mounted) {
      await _run(() async {
        await widget.store.uninstall(source);
        if (mounted) {
          message(
            context,
            tr(context, '已卸载「${source.name}」', 'Uninstalled ${source.name}'),
          );
        }
      });
    }
  }

  Future<void> _deleteBroken(SourceIssue issue) async {
    if (_busy || _dialogOpen) return;
    _dialogOpen = true;
    bool? confirmed;
    try {
      confirmed = await _showUninstallBrokenDialog(context, issue);
    } finally {
      _dialogOpen = false;
    }
    if (confirmed == true && mounted) {
      await _run(() async {
        await widget.store.uninstallBroken(issue);
        if (mounted) {
          message(
            context,
            tr(
              context,
              '已移除异常插件「${issue.id}」',
              'Removed broken plugin “${issue.id}”',
            ),
          );
        }
      });
    }
  }

  Future<void> _clearCache({String? sourceId, String? label}) async {
    if (_busy || _dialogOpen) return;
    _dialogOpen = true;
    bool? confirmed;
    try {
      confirmed = await _showClearCacheDialog(
        context,
        sourceLabel: label,
        sourceId: sourceId,
      );
    } finally {
      _dialogOpen = false;
    }
    if (confirmed == true && mounted) {
      await _run(() async {
        await widget.store.clearCache(sourceId: sourceId);
        if (mounted) {
          message(
            context,
            label != null
                ? tr(
                    context,
                    '已清理「$label」的音频缓存',
                    'Cleared audio cache for “$label”',
                  )
                : tr(context, '已清理全部音源音频缓存', 'Cleared all audio caches'),
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 800;
    final compact = size.width < 700 || size.height < 500;

    final data = _data;
    final sources = data?.inventory.sources ?? const <SourceInfo>[];
    final issues = data?.inventory.issues ?? const <SourceIssue>[];
    final cacheList = data?.cache ?? const <SourceCacheStats>[];
    final cacheById = {for (final c in cacheList) c.sourceId: c};
    final totalCacheFiles = cacheList.fold<int>(0, (s, c) => s + c.files);
    final totalCacheBytes = cacheList.fold<int>(0, (s, c) => s + c.bytes);
    final knownIds = {
      for (final s in sources) s.id,
      for (final i in issues) i.id,
    };
    final orphanCaches = [
      for (final c in cacheList)
        if (!knownIds.contains(c.sourceId)) c,
    ];
    final enabledCount = sources.where((s) => s.enabled).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (desktop)
          SizedBox(
            height: 8,
            child: Align(
              alignment: Alignment.topCenter,
              child: _busy
                  ? InlineBusyIndicator(
                      label: tr(context, '正在更新插件', 'Updating plugins'),
                    )
                  : null,
            ),
          ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(bottom: compact ? 16 : 24),
            children: [
              if (!widget.embedded) ...[
                _StandaloneHeader(
                  wide: wide,
                  width: size.width,
                  busy: _busy,
                  onInstall: () => unawaited(_install()),
                ),
                const SizedBox(height: 8),
                Text(
                  desktop
                      ? tr(
                          context,
                          '可安装 .xlplugin 文件，扩展音乐平台、界面功能和音源。',
                          'Install .xlplugin files to add music platforms, interface features or audio sources.',
                        )
                      : tr(
                          context,
                          '本地插件仅在桌面端开放。',
                          'Local plugins are available on desktop only.',
                        ),
                  style: TextStyle(color: p.muted, fontSize: 13, height: 1.5),
                ),
              ] else ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: _EmbeddedSourceToolbar(
                    compact: compact,
                    installedCount: sources.length,
                    enabledCount: enabledCount,
                    issueCount: issues.length,
                    busy: _busy,
                    onRefresh: _refresh,
                    onInstall: () => unawaited(_install()),
                  ),
                ),
              ],
              if (desktop) ...[
                SizedBox(height: compact ? 12 : 16),
                if (_loadError != null)
                  _SourceErrorBanner(
                    message: _loadError.toString(),
                    onRetry: _refresh,
                  )
                else if (_loading && data == null)
                  const SizedBox.shrink()
                else ...[
                  if (!sources.any((s) => s.id == 'org.xlmusic.sense'))
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 860),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color.lerp(
                                      p.panel,
                                      p.accentSoft,
                                      p.isDark ? .65 : .82,
                                    )!,
                                    Color.lerp(
                                      p.panel,
                                      p.accentSoft,
                                      p.isDark ? .28 : .42,
                                    )!,
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: p.accent.withValues(
                                    alpha: p.isDark ? .34 : .26,
                                  ),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: p.accent.withValues(
                                      alpha: p.isDark ? .14 : .12,
                                    ),
                                    blurRadius: 18,
                                    spreadRadius: -4,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: StudioWaveBackdrop(
                                      color: p.accent,
                                      opacity: p.isDark ? .13 : .10,
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 16,
                                    ),
                                    child: Row(
                                      spacing: 14,
                                      children: [
                                        Container(
                                          width: 42,
                                          height: 42,
                                          decoration: BoxDecoration(
                                            color: p.accent.withValues(
                                              alpha: p.isDark ? .20 : .18,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            border: Border.all(
                                              color: p.accent.withValues(
                                                alpha: .32,
                                              ),
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.graphic_eq_rounded,
                                            color: p.accentInk,
                                            size: 22,
                                          ),
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Wrap(
                                                spacing: 8,
                                                runSpacing: 4,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  Text(
                                                    'XL Sense',
                                                    style: TextStyle(
                                                      fontSize: 16,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      letterSpacing: -0.25,
                                                      color: p.ink,
                                                    ),
                                                  ),
                                                  const _SignatureTrustBadge(
                                                    status:
                                                        SourceSignatureStatus
                                                            .official,
                                                    compact: true,
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                tr(
                                                  context,
                                                  '从本地和已连接的平台选歌。听歌学习与 AI 解析可单独开启。',
                                                  'Mix local and connected music. Learning and AI are optional.',
                                                ),
                                                style: TextStyle(
                                                  color: p.muted,
                                                  fontSize: 13,
                                                  height: 1.4,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        FilledButton(
                                          key: const ValueKey('install-sense'),
                                          onPressed: _busy
                                              ? null
                                              : () => _install(sense: true),
                                          child: Text(
                                            tr(context, '安装', 'Install Sense'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_lastFeedback != null) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 860),
                        child: _LastFetchBanner(
                          feedback: _lastFeedback!,
                          compact: compact,
                          onDismiss: () => setState(() => _lastFeedback = null),
                          onInspect: () {
                            final fb = _lastFeedback!;
                            final attempts =
                                fb.result?.attempts ??
                                fb.failure?.attempts ??
                                const <SourceAttempt>[];
                            unawaited(
                              _showFetchAttemptsDialog(
                                context,
                                title: fb.title,
                                attempts: attempts,
                                result: fb.result,
                                errorMessage: fb.failure?.message,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 10 : 12),
                  ],
                  if (sources.any((s) => s.isLegacy) ||
                      totalCacheFiles > 0) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 860),
                        child: _SourceCacheSummaryBar(
                          files: totalCacheFiles,
                          bytes: totalCacheBytes,
                          orphanCaches: orphanCaches,
                          busy: _busy,
                          compact: compact,
                          onClearAll: () => unawaited(_clearCache()),
                          onClearSingle: (id) =>
                              unawaited(_clearCache(sourceId: id, label: id)),
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 10 : 14),
                  ],
                  if (issues.isNotEmpty) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 860),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 2,
                                bottom: 8,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.warning_amber_rounded,
                                    size: 15,
                                    color: p.danger,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    tr(
                                      context,
                                      '检测到 ${issues.length} 个异常安装项',
                                      '${issues.length} installation issues',
                                    ),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: p.danger,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            for (final issue in issues)
                              _SourceIssueCard(
                                issue: issue,
                                busy: _busy,
                                compact: compact,
                                onRemove: () => unawaited(_deleteBroken(issue)),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 8 : 12),
                  ],
                  if (sources.isEmpty && issues.isEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _EmptySourcesCard(compact: compact),
                    )
                  else if (sources.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 860),
                        child: Column(
                          children: [
                            for (final s in sources)
                              _SourceModuleCard(
                                key: ValueKey('plugin-card-${s.id}'),
                                source: s,
                                onOpenPlatform: widget.onOpenPlatform,
                                cache: cacheById[s.id],
                                busy: _busy,
                                compact: compact,
                                onToggle: (v) => unawaited(
                                  _run(() => widget.store.setEnabled(s, v)),
                                ),
                                onResolve: () =>
                                    unawaited(_resolve(s, sources)),
                                onInspectPermissions: () => unawaited(
                                  _showSourceDetailsDialog(
                                    context,
                                    s,
                                    cacheById[s.id],
                                    cacheById[s.id] == null
                                        ? null
                                        : () => unawaited(
                                            _clearCache(
                                              sourceId: s.id,
                                              label: s.name,
                                            ),
                                          ),
                                  ),
                                ),
                                onClearCache: cacheById[s.id] == null
                                    ? null
                                    : () => unawaited(
                                        _clearCache(
                                          sourceId: s.id,
                                          label: s.name,
                                        ),
                                      ),
                                onDelete: () => unawaited(_deleteSource(s)),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _StandaloneHeader extends StatelessWidget {
  const _StandaloneHeader({
    required this.wide,
    required this.width,
    required this.busy,
    required this.onInstall,
  });

  final bool wide;
  final double width;
  final bool busy;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  tr(context, '本地插件', 'Local plugins'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: wide ? 26 : 21,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.65,
                    color: p.ink,
                  ),
                ),
              ),
              if (width >= 400) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: desktop ? p.accentSoft : p.panelMuted,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: desktop ? p.accent.withValues(alpha: .22) : p.line,
                    ),
                  ),
                  child: Text(
                    desktop
                        ? tr(
                            context,
                            '本地插件 · 隔离沙箱',
                            'Local plugins · Sandboxed',
                          )
                        : tr(context, '仅桌面端', 'Desktop only'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: desktop ? p.accentInk : p.muted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (desktop)
          TactilePress(
            enabled: !busy,
            pressedScale: 0.96,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: Size(0, wide ? 40 : 36),
                padding: EdgeInsets.symmetric(horizontal: wide ? 16 : 12),
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(tr(context, '安装插件', 'Install')),
              onPressed: busy ? null : onInstall,
            ),
          ),
      ],
    );
  }
}

class _EmbeddedSourceToolbar extends StatelessWidget {
  const _EmbeddedSourceToolbar({
    required this.compact,
    required this.installedCount,
    required this.enabledCount,
    required this.issueCount,
    required this.busy,
    required this.onRefresh,
    required this.onInstall,
  });

  final bool compact;
  final int installedCount;
  final int enabledCount;
  final int issueCount;
  final bool busy;
  final VoidCallback onRefresh;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 860),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: desktop ? p.accentSoft : p.panelMuted,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: desktop ? p.accent.withValues(alpha: .24) : p.line,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!compact) ...[
                        Icon(
                          Icons.shield_outlined,
                          size: 16,
                          color: desktop ? p.accentInk : p.muted,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          desktop
                              ? tr(context, '本地插件 · 隔离沙箱', 'Sandboxed')
                              : tr(context, '仅桌面端可用', 'Desktop only'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: desktop ? p.accentInk : p.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  tr(
                    context,
                    '已安装 $installedCount · 已启用 $enabledCount',
                    '$installedCount installed · $enabledCount on',
                  ),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: p.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (issueCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7.5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: p.danger.withValues(alpha: p.isDark ? .16 : .10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: p.danger.withValues(alpha: .32),
                      ),
                    ),
                    child: Text(
                      tr(context, '$issueCount 项异常', '$issueCount issues'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: p.danger,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (desktop) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: tr(context, '刷新插件与缓存状态', 'Refresh plugins and cache'),
              child: IconButton(
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(actionButtonHeight),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: busy ? null : onRefresh,
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 20,
                  color: busy ? p.subtle : p.muted,
                ),
              ),
            ),
            const SizedBox(width: 4),
            TactilePress(
              enabled: !busy,
              pressedScale: 0.96,
              child: FilledButton.icon(
                style: actionButtonStyle,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(tr(context, '安装插件', 'Install')),
                onPressed: busy ? null : onInstall,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SourceErrorBanner extends StatelessWidget {
  const _SourceErrorBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.danger.withValues(alpha: .35)),
          ),
          child: Row(
            children: [
              Icon(Icons.error_outline_rounded, size: 19, color: p.danger),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(color: p.danger, fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: onRetry,
                child: Text(tr(context, '重试', 'Retry')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LastFetchBanner extends StatelessWidget {
  const _LastFetchBanner({
    required this.feedback,
    required this.compact,
    required this.onDismiss,
    required this.onInspect,
  });

  final _LastFetchFeedback feedback;
  final bool compact;
  final VoidCallback onDismiss;
  final VoidCallback onInspect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ok = feedback.result != null;
    final tone = ok ? p.accent : p.danger;
    final result = feedback.result;
    final attempts = result?.attempts ?? feedback.failure?.attempts ?? const [];

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 14,
        vertical: compact ? 9 : 11,
      ),
      decoration: BoxDecoration(
        color: ok
            ? p.accentSoft.withValues(alpha: p.isDark ? .45 : .65)
            : p.danger.withValues(alpha: p.isDark ? .13 : .07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tone.withValues(alpha: .32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            ok
                ? Icons.check_circle_outline_rounded
                : Icons.error_outline_rounded,
            size: 17,
            color: ok ? p.accentInk : p.danger,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  ok
                      ? tr(
                          context,
                          '「${feedback.title}」已由「${result!.source.name}」解析',
                          'Resolved “${feedback.title}” via “${result.source.name}”',
                        )
                      : tr(
                          context,
                          '「${feedback.title}」获取失败',
                          'Could not fetch “${feedback.title}”',
                        ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: p.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  ok
                      ? tr(
                          context,
                          '音质：${sourceQualityLabel(result!.quality, showRaw: false)} · ${result.fromCache ? '命中音频缓存' : '已下载并缓存'} · 尝试 ${attempts.length} 次',
                          'Quality: ${sourceQualityLabel(result.quality, showRaw: false)} · ${result.fromCache ? "Cached" : "Downloaded"} · ${attempts.length} attempts',
                        )
                      : feedback.failure!.message.replaceAll('\n', '；'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: p.muted, height: 1.4),
                ),
              ],
            ),
          ),
          if (attempts.isNotEmpty) ...[
            const SizedBox(width: 6),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 9),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: onInspect,
              child: Text(tr(context, '尝试明细', 'Details')),
            ),
          ],
          IconButton(
            tooltip: tr(context, '关闭提示', 'Dismiss'),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            padding: EdgeInsets.zero,
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 16, color: p.muted),
          ),
        ],
      ),
    );
  }
}

class _SourceCacheSummaryBar extends StatelessWidget {
  const _SourceCacheSummaryBar({
    required this.files,
    required this.bytes,
    required this.orphanCaches,
    required this.busy,
    required this.compact,
    required this.onClearAll,
    required this.onClearSingle,
  });

  final int files;
  final int bytes;
  final List<SourceCacheStats> orphanCaches;
  final bool busy;
  final bool compact;
  final VoidCallback onClearAll;
  final ValueChanged<String> onClearSingle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 13 : 16,
        vertical: compact ? 10 : 12,
      ),
      decoration: BoxDecoration(
        color: p.panelMuted.withValues(alpha: p.isDark ? .65 : .80),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.storage_rounded, size: 16, color: p.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      files == 0
                          ? tr(
                              context,
                              '音源音频缓存 · 0 首（0 B）',
                              'Audio cache · 0 tracks (0 B)',
                            )
                          : tr(
                              context,
                              '音源音频缓存 · $files 首（${formatSourceBytes(bytes)}）',
                              'Audio cache · $files tracks (${formatSourceBytes(bytes)})',
                            ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      tr(
                        context,
                        '按插件独立存储（单源上限 64 首 / 256 MiB），与本地曲库隔离。',
                        'Each source stores up to 64 tracks or 256 MiB separately from your library.',
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: p.muted),
                    ),
                  ],
                ),
              ),
              if (files > 0) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  onPressed: busy ? null : onClearAll,
                  child: Text(tr(context, '清理全部缓存', 'Clear all caches')),
                ),
              ],
            ],
          ),
          if (orphanCaches.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in orphanCaches)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: p.panel,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.line),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tr(
                            context,
                            '残留缓存 ${c.sourceId} · ${c.files} 首 (${formatSourceBytes(c.bytes)})',
                            'Leftover cache · ${c.sourceId} · ${c.files} tracks (${formatSourceBytes(c.bytes)})',
                          ),
                          style: TextStyle(
                            fontSize: 11,
                            color: p.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: busy ? null : () => onClearSingle(c.sourceId),
                          child: Text(
                            tr(context, '清理', 'Clear'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: busy ? p.subtle : p.accentInk,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SourceIssueCard extends StatelessWidget {
  const _SourceIssueCard({
    required this.issue,
    required this.busy,
    required this.compact,
    required this.onRemove,
  });

  final SourceIssue issue;
  final bool busy;
  final bool compact;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: EdgeInsets.all(compact ? 12 : 15),
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: p.isDark ? .11 : .06),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: p.danger.withValues(alpha: .32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.broken_image_outlined, size: 18, color: p.danger),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      issue.id,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: p.ink,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6.5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: p.panel,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: p.line),
                      ),
                      child: Text(
                        issue.enabled
                            ? tr(context, '原状态：已启用', 'Previously enabled')
                            : tr(context, '原状态：已停用', 'Previously disabled'),
                        style: TextStyle(fontSize: 10.5, color: p.muted),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  issue.message,
                  style: TextStyle(fontSize: 12.5, color: p.ink, height: 1.45),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: p.danger,
              side: BorderSide(color: p.danger.withValues(alpha: .42)),
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: const TextStyle(
                fontFamily: 'PingFang SC',
                fontFamilyFallback: musicFontFallback,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            onPressed: busy ? null : onRemove,
            child: Text(tr(context, '卸载异常项', 'Remove broken plugin')),
          ),
        ],
      ),
    );
  }
}

class _EmptySourcesCard extends StatelessWidget {
  const _EmptySourcesCard({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      constraints: const BoxConstraints(maxWidth: 860),
      padding: EdgeInsets.all(compact ? 16 : 20),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.line),
        boxShadow: [
          BoxShadow(
            color: p.shadow.withValues(alpha: p.isDark ? .30 : .06),
            blurRadius: 16,
            spreadRadius: -4,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!compact) ...[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: p.panelMuted,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.line),
              ),
              child: Icon(
                Icons.extension_outlined,
                color: p.accentInk,
                size: 20,
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(context, '还没有安装音源、平台或功能插件', 'No local plugins installed'),
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tr(
                    context,
                    '选择 .xlplugin 文件，可以接入音乐平台、调整侧栏和曲目菜单，或添加点歌音源。安装前可查看具体改动与权限。',
                    'Choose an .xlplugin file to add a platform, customize the sidebar and track menu, or install an audio source. Review changes and permissions before installation.',
                  ),
                  style: TextStyle(
                    color: p.muted,
                    fontSize: 12.5,
                    height: 1.55,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceModuleCard extends StatefulWidget {
  const _SourceModuleCard({
    super.key,
    required this.source,
    required this.onOpenPlatform,
    required this.cache,
    required this.busy,
    required this.compact,
    required this.onToggle,
    required this.onResolve,
    required this.onInspectPermissions,
    required this.onClearCache,
    required this.onDelete,
  });

  final SourceInfo source;
  final OpenPluginPlatform? onOpenPlatform;
  final SourceCacheStats? cache;
  final bool busy;
  final bool compact;
  final ValueChanged<bool> onToggle;
  final VoidCallback onResolve;
  final VoidCallback onInspectPermissions;
  final VoidCallback? onClearCache;
  final VoidCallback onDelete;

  @override
  State<_SourceModuleCard> createState() => _SourceModuleCardState();
}

class _PluginMark extends StatelessWidget {
  const _PluginMark({required this.source, required this.size});

  final SourceInfo source;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (source.platform case final platform?) {
      return AccountPlatformIcon(platform: platform, size: size);
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: p.accentSoft,
        borderRadius: BorderRadius.circular(size * .28),
      ),
      child: Icon(
        source.isLegacy
            ? Icons.graphic_eq_rounded
            : source.classifier
            ? Icons.auto_awesome_rounded
            : Icons.dashboard_customize_outlined,
        size: size * .58,
        color: p.accentInk,
      ),
    );
  }
}

class _SourceModuleCardState extends State<_SourceModuleCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = widget.source;
    final platform = s.platform;
    final open = widget.onOpenPlatform;
    final cache = widget.cache;
    final compact = widget.compact;
    final active = !widget.busy && s.enabled;
    final summary = s.isLegacy
        ? (s.qualities ?? defaultSourceQualities)
              .map((q) => sourceQualityLabel(q, showRaw: false))
              .join(' / ')
        : s.features(context);

    Widget shortcut(IconData icon, String label, VoidCallback callback) =>
        TactilePress(
          enabled: active,
          pressedScale: .96,
          child: OutlinedButton.icon(
            style: actionButtonStyle,
            onPressed: active ? callback : null,
            icon: Icon(icon, size: 17),
            label: Text(label),
          ),
        );

    return MouseRegion(
      onEnter: (event) {
        if (event.kind == PointerDeviceKind.mouse) {
          setState(() => _hovered = true);
        }
      },
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: Motion.duration(
          context,
          _hovered ? Motion.fast : Motion.release,
        ),
        curve: Motion.easeOut,
        padding: EdgeInsets.all(compact ? 12 : 16),
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: _hovered ? p.rowHover : p.panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: s.enabled && _hovered
                ? p.accent.withValues(alpha: .40)
                : _hovered
                ? p.lineStrong
                : p.line,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AnimatedOpacity(
                  duration: Motion.duration(context, Motion.normal),
                  opacity: s.enabled ? 1 : .56,
                  child: _PluginMark(source: s, size: compact ? 32 : 38),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(
                        message: '${s.name} · ${s.id}',
                        child: Text(
                          s.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 14.5 : 15.5,
                            fontWeight: FontWeight.w700,
                            color: p.ink,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${s.kind(context)} · v${s.version}',
                            style: TextStyle(fontSize: 11.5, color: p.muted),
                          ),
                          Text(
                            s.id,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.subtle, fontSize: 11.5),
                          ),
                          _SignatureTrustBadge(
                            status: s.signatureStatus,
                            compact: compact,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Semantics(
                  label: tr(context, '启用「${s.name}」', 'Enable ${s.name}'),
                  child: Switch(
                    key: ValueKey('plugin-toggle-${s.id}'),
                    value: s.enabled,
                    onChanged: widget.busy ? null : widget.onToggle,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              summary,
              style: TextStyle(fontSize: 12.5, color: p.muted, height: 1.45),
            ),
            if (s.permissions.contains('recommend.rank') &&
                s.enabled &&
                s.contributes.isNotEmpty)
              Text(
                tr(
                  context,
                  '从侧栏「${s.contributes.first.label}」或歌单页开始选歌。',
                  'Open “${s.contributes.first.label}” from the sidebar or Playlists.',
                ),
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            if (s.classifier && s.enabled && s.contributes.isNotEmpty)
              Text(
                tr(
                  context,
                  '从侧栏「${s.contributes.first.label}」开始分类。',
                  'Open “${s.contributes.first.label}” in the sidebar.',
                ),
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            if (s.hiddenCount > 0)
              Text(
                tr(
                  context,
                  '启用时隐藏 ${s.hiddenCount} 个入口，停用即可恢复。',
                  'Hides ${s.hiddenCount} shortcut(s) while enabled.',
                ),
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            if (s.isLegacy || cache != null) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (s.isLegacy)
                    for (final host in s.hosts)
                      _SourceHostChip(host: host, compact: compact),
                  if (cache != null)
                    Text(
                      tr(
                        context,
                        '缓存：${cache.files} 首 · ${formatSourceBytes(cache.bytes)}',
                        'Cache · ${cache.files} tracks · ${formatSourceBytes(cache.bytes)}',
                      ),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.accentInk,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ],
            SizedBox(height: compact ? 8 : 12),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (s.isLegacy)
                        shortcut(
                          Icons.play_arrow_rounded,
                          tr(context, '点歌', 'Play'),
                          widget.onResolve,
                        ),
                      if (platform != null && open != null) ...[
                        if (s.hasCatalog || s.searchable)
                          shortcut(
                            s.hasCatalog
                                ? Icons.queue_music_rounded
                                : Icons.search_rounded,
                            s.permissions.contains('library.playlists')
                                ? tr(context, '查看歌单', 'Playlists')
                                : s.permissions.contains(
                                    'library.recommendations',
                                  )
                                ? tr(context, '推荐歌单', 'Recommendations')
                                : s.hasCatalog
                                ? tr(context, '每日推荐', 'Daily picks')
                                : tr(context, '前往搜索', 'Search'),
                            () => open(platform, favorites: false),
                          ),
                        if (s.permissions.contains('library.favorites'))
                          shortcut(
                            Icons.favorite_border_rounded,
                            tr(context, '我喜欢的', 'Favorites'),
                            () => open(platform, favorites: true),
                          ),
                      ],
                      TextButton.icon(
                        style: actionButtonStyle,
                        onPressed: widget.onInspectPermissions,
                        icon: const Icon(
                          Icons.verified_user_outlined,
                          size: 16,
                        ),
                        label: Text(
                          s.contributes.isEmpty
                              ? tr(context, '权限与签名', 'Permissions')
                              : tr(context, '改动与权限', 'Review changes'),
                        ),
                      ),
                      if (widget.onClearCache != null)
                        TextButton.icon(
                          style: actionButtonStyle,
                          onPressed: widget.busy ? null : widget.onClearCache,
                          icon: const Icon(
                            Icons.cleaning_services_outlined,
                            size: 16,
                          ),
                          label: Text(tr(context, '清缓存', 'Clear cache')),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: tr(context, '卸载「${s.name}」', 'Uninstall ${s.name}'),
                  onPressed: widget.busy ? null : widget.onDelete,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 19,
                    color: widget.busy ? p.subtle : p.muted,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SignatureTrustBadge extends StatelessWidget {
  const _SignatureTrustBadge({required this.status, this.compact = false});

  final SourceSignatureStatus status;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (IconData icon, Color fg, Color bg, Color border) = switch (status) {
      SourceSignatureStatus.official || SourceSignatureStatus.trusted => (
        Icons.verified_rounded,
        p.accentInk,
        p.accentSoft,
        p.accent.withValues(alpha: p.isDark ? .40 : .28),
      ),
      SourceSignatureStatus.verified => (
        Icons.vpn_key_outlined,
        p.isDark
            ? p.accentSecondary
            : Color.lerp(p.accentSecondary, p.ink, .16)!,
        p.accentSecondary.withValues(alpha: p.isDark ? .16 : .10),
        p.accentSecondary.withValues(alpha: p.isDark ? .38 : .28),
      ),
      SourceSignatureStatus.unsigned => (
        Icons.gpp_maybe_outlined,
        p.isDark ? p.accentWarm : Color.lerp(p.accentWarm, p.ink, .18)!,
        p.accentWarm.withValues(alpha: p.isDark ? .15 : .09),
        p.accentWarm.withValues(alpha: p.isDark ? .36 : .28),
      ),
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6.5 : 8,
        vertical: 2.5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: compact ? 11.5 : 12.5, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              tr(context, sourceSignatureLabel(status), switch (status) {
                SourceSignatureStatus.official => 'Official plugin',
                SourceSignatureStatus.trusted => 'Trusted publisher',
                SourceSignatureStatus.verified => 'Signed · Unknown publisher',
                SourceSignatureStatus.unsigned => 'Unsigned',
              }),
              style: TextStyle(
                fontSize: compact ? 10.5 : 11,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceHostChip extends StatelessWidget {
  const _SourceHostChip({required this.host, this.compact = false});

  final String host;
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
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.line),
      ),
      child: Text(
        host,
        style: TextStyle(
          fontSize: compact ? 10.5 : 11.5,
          color: p.muted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
