import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import '../app_language.dart';
import '../artwork_disk_cache.dart';
import '../cloud_collection_art.dart';
import '../cloud_library.dart';
import '../collection_store.dart';
import '../cover_store.dart';
import '../local_cover_lookup.dart';
import '../lyrics_controller.dart';
import '../sources.dart';
import '../track_art.dart';
import 'neon.dart';
import 'settings_channel.dart';

enum _MobileCacheKind {
  lyrics,
  translation,
  romanization,
  covers,
  cloud,
  sources,
  history,
}

typedef _CacheUsage = ({int entries, int? bytes});

/// Full-screen Android cache management subpage pushed from Settings.
///
/// Inspects and clears all 7 real storage categories (matched lyrics, lyric
/// translations, lyric romanization, artwork thumbnails, in-memory cloud
/// library pages, source audio download cache, and playback history) while
/// explicitly preserving music files, favorites, and playlists.
class MobileCachePage extends StatefulWidget {
  const MobileCachePage({
    super.key,
    required this.lyrics,
    required this.localCovers,
    required this.sources,
    required this.collections,
    required this.cloudLibrary,
  });

  final LyricsController lyrics;
  final LocalCoverLookup localCovers;
  final SourceStore sources;
  final CollectionStore collections;
  final CloudLibrary cloudLibrary;

  @override
  State<MobileCachePage> createState() => _MobileCachePageState();
}

class _MobileCachePageState extends State<MobileCachePage> {
  late Future<Map<_MobileCacheKind, _CacheUsage>> _usageFuture;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _usageFuture = _loadUsage();
  }

  Future<Map<_MobileCacheKind, _CacheUsage>> _loadUsage() async {
    final (artwork, plugins, lyrics) = await (
      artworkDiskCache.usage(),
      widget.sources.cacheStats(),
      widget.lyrics.cacheUsage(),
    ).wait;

    return {
      for (final (kind, part) in const [
        (_MobileCacheKind.lyrics, LyricCachePart.matches),
        (_MobileCacheKind.translation, LyricCachePart.translation),
        (_MobileCacheKind.romanization, LyricCachePart.romanization),
      ])
        kind: lyrics[part]!,
      _MobileCacheKind.covers: artwork,
      _MobileCacheKind.cloud: (
        entries: widget.cloudLibrary.cachedPageCount,
        bytes: null,
      ),
      _MobileCacheKind.sources: (
        entries: plugins.fold(0, (sum, item) => sum + item.files),
        bytes: plugins.fold<int>(0, (sum, item) => sum + item.bytes),
      ),
      _MobileCacheKind.history: widget.collections.historyCacheUsage,
    };
  }

  void _refresh() {
    if (_clearing) return;
    NeonHaptics.trigger(NeonHapticKind.selection);
    setState(() => _usageFuture = _loadUsage());
  }

  String _kindTitle(BuildContext context, _MobileCacheKind kind) =>
      switch (kind) {
        _MobileCacheKind.lyrics => tr(context, '歌词匹配', 'Matched lyrics'),
        _MobileCacheKind.translation => tr(
          context,
          '歌词译文',
          'Lyric translations',
        ),
        _MobileCacheKind.romanization => tr(context, '歌词罗马音', 'Romanization'),
        _MobileCacheKind.covers => tr(context, '封面缩略图', 'Artwork thumbnails'),
        _MobileCacheKind.cloud => tr(context, '云端曲库页面', 'Cloud library pages'),
        _MobileCacheKind.sources => tr(context, '音源下载缓存', 'Source downloads'),
        _MobileCacheKind.history => tr(context, '播放历史', 'Playback history'),
      };

  IconData _kindIcon(_MobileCacheKind kind) => switch (kind) {
    _MobileCacheKind.lyrics => Icons.lyrics_outlined,
    _MobileCacheKind.translation => Icons.translate_rounded,
    _MobileCacheKind.romanization => Icons.record_voice_over_outlined,
    _MobileCacheKind.covers => Icons.image_outlined,
    _MobileCacheKind.cloud => Icons.cloud_outlined,
    _MobileCacheKind.sources => Icons.download_outlined,
    _MobileCacheKind.history => Icons.history_rounded,
  };

  Future<void> _clear(Set<_MobileCacheKind> kinds) async {
    if (_clearing || kinds.isEmpty) return;
    final includesHistory = kinds.contains(_MobileCacheKind.history);
    final includesLyrics = kinds.contains(_MobileCacheKind.lyrics);

    final title = kinds.length == 1
        ? '${tr(context, '清空', 'Clear')} · ${_kindTitle(context, kinds.single)}'
        : tr(context, '清空全部缓存与播放历史', 'Clear all caches and playback history');

    final detail = includesHistory
        ? tr(
            context,
            '播放历史会永久删除（若开启 XL Sense 学习，相关记录也会同步清理）。本地音乐文件、收藏和歌单会完整保留。',
            'Playback history will be permanently deleted (along with XL Sense listening records if enabled). Local audio files, favorites, and playlists are kept.',
          )
        : includesLyrics
        ? tr(
            context,
            '歌词原文、手动匹配以及随歌词保存的译文和罗马音都会清除。音乐文件、收藏和歌单会完整保留。',
            'Matched lyrics, manual selections, and their saved translations and romanization will be removed. Music files, favorites, and playlists are kept.',
          )
        : tr(
            context,
            '本项已缓存的数据会被清除，音乐文件、收藏和歌单会完整保留。',
            'Saved data for this item will be cleared. Music files, favorites, and playlists are kept.',
          );

    final confirmed = await showNeonConfirmSheet(
      context,
      title: title,
      message: detail,
      confirmLabel: tr(context, '确认清空', 'Clear'),
      cancelLabel: tr(context, '取消', 'Cancel'),
      destructive: true,
      icon: Icons.cleaning_services_outlined,
    );
    if (!confirmed || !mounted || _clearing) return;

    setState(() => _clearing = true);
    try {
      final lyricParts = <LyricCachePart>{
        if (includesLyrics) LyricCachePart.matches,
        if (kinds.contains(_MobileCacheKind.translation))
          LyricCachePart.translation,
        if (kinds.contains(_MobileCacheKind.romanization))
          LyricCachePart.romanization,
      };
      if (lyricParts.isNotEmpty) {
        await widget.lyrics.clearCache(lyricParts);
      }
      if (kinds.contains(_MobileCacheKind.covers)) {
        await artworkDiskCache.clear();
        CoverStore.instance.clearCache();
        TrackArt.clearCache();
        CloudPlaylistArt.clearCache();
        widget.localCovers.clearCache();
      }
      if (kinds.contains(_MobileCacheKind.cloud)) {
        widget.cloudLibrary.clearPageCache();
      }
      if (kinds.contains(_MobileCacheKind.sources)) {
        await widget.sources.clearCache();
      }
      if (includesHistory) {
        await widget.collections.clearHistory();
      }
      if (mounted) {
        showNeonToast(
          context,
          tr(context, '已清空所选缓存', 'Selected cache cleared'),
          tone: NeonNoticeTone.success,
        );
      }
    } catch (_) {
      if (mounted) {
        showNeonToast(
          context,
          tr(
            context,
            '部分内容未能清空，请刷新后重试',
            'Some data could not be cleared. Refresh and try again.',
          ),
          tone: NeonNoticeTone.warning,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _clearing = false;
          _usageFuture = _loadUsage();
        });
      }
    }
  }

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
      key: const ValueKey('mobile-cache-scaffold'),
      backgroundColor: t.canvas,
      body: FutureBuilder<Map<_MobileCacheKind, _CacheUsage>>(
        future: _usageFuture,
        builder: (context, snapshot) {
          final usage = snapshot.data;
          return CustomScrollView(
            slivers: [
              NeonSliverHeader(
                title: tr(context, '缓存管理', 'Cache management'),
                leading: canPop
                    ? NeonIconPill(
                        key: const ValueKey('mobile-cache-back'),
                        icon: Icons.arrow_back_ios_new_rounded,
                        iconSize: 18,
                        tooltip: tr(context, '返回', 'Back'),
                        onPressed: () => Navigator.of(context).maybePop(),
                      )
                    : null,
                actions: [
                  NeonIconPill(
                    key: const ValueKey('mobile-cache-refresh'),
                    icon: Icons.refresh_rounded,
                    tooltip: tr(context, '刷新用量', 'Refresh usage'),
                    onPressed: _clearing ? null : _refresh,
                  ),
                ],
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, bottomPad),
                sliver: SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: metrics.maxContentWidth,
                      ),
                      child: _buildBody(context, snapshot, usage),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AsyncSnapshot<Map<_MobileCacheKind, _CacheUsage>> snapshot,
    Map<_MobileCacheKind, _CacheUsage>? usage,
  ) {
    final t = context.neon;

    if (snapshot.hasError) {
      return NeonEmptyState(
        icon: Icons.storage_rounded,
        title: tr(context, '暂时无法读取缓存统计', 'Cache usage unavailable'),
        description: tr(
          context,
          '请检查应用本机存储空间后重试。',
          'Check device storage access and try refreshing.',
        ),
        primaryLabel: tr(context, '重试', 'Retry'),
        primaryIcon: Icons.refresh_rounded,
        onPrimary: _refresh,
      );
    }

    if (usage == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              NeonMotion.reduced(context)
                  ? Icon(Icons.storage_rounded, size: 28, color: t.accentInk)
                  : CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: t.accent,
                    ),
              Text(
                tr(context, '正在统计本机缓存…', 'Calculating cache usage…'),
                style: NeonTypography.bodySmall(t),
              ),
            ],
          ),
        ),
      );
    }

    final totalBytes = usage.values.fold<int>(
      0,
      (sum, item) => sum + (item.bytes ?? 0),
    );
    final totalEntries = usage.values.fold<int>(
      0,
      (sum, item) => sum + item.entries,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: NeonSpacing.md,
      children: [
        // Compact disk usage summary with one-tap clear all
        Container(
          key: const ValueKey('mobile-cache-summary'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: NeonRadius.card,
            border: Border.all(color: t.hairline, width: 0.85),
          ),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      formatMobileBytes(totalBytes),
                      style: NeonTypography.titleLarge(t).copyWith(
                        fontFeatures: NeonTypography.tabular,
                        color: t.ink,
                      ),
                    ),
                    Text(
                      tr(
                        context,
                        '共 $totalEntries 项缓存',
                        '$totalEntries cached items',
                      ),
                      style: NeonTypography.bodySmall(t),
                    ),
                  ],
                ),
              ),
              NeonPillButton(
                key: const ValueKey('mobile-cache-clear-all'),
                label: tr(context, '清空全部', 'Clear all'),
                tone: NeonButtonTone.danger,
                compact: true,
                loading: _clearing,
                onPressed: _clearing
                    ? null
                    : () => unawaited(_clear(_MobileCacheKind.values.toSet())),
              ),
            ],
          ),
        ),

        // Detailed 7-item cache group
        NeonGroupCard(
          footer: tr(
            context,
            '本地音频文件、收藏与歌单不受清理影响。',
            'Audio files, favorites, and playlists are never removed.',
          ),
          children: [
            for (final kind in _MobileCacheKind.values)
              _buildCacheRow(context, kind, usage[kind]!),
          ],
        ),
      ],
    );
  }

  Widget _buildCacheRow(
    BuildContext context,
    _MobileCacheKind kind,
    _CacheUsage item,
  ) {
    final t = context.neon;
    final parts = <String>[
      tr(context, '${item.entries} 项', '${item.entries} items'),
      if (item.bytes case final bytes?)
        formatMobileBytes(bytes)
      else
        tr(context, '仅内存', 'Memory only'),
    ];

    final canClear =
        !_clearing && (item.entries > 0 || kind == _MobileCacheKind.covers);

    return NeonListRow(
      icon: _kindIcon(kind),
      title: _kindTitle(context, kind),
      subtitle: parts.join(' · '),
      trailing: TextButton(
        key: ValueKey('mobile-clear-cache-${kind.name}'),
        style: TextButton.styleFrom(
          minimumSize: const Size(52, 36),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          foregroundColor: canClear ? t.accentInk : t.subtle,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: canClear ? () => unawaited(_clear({kind})) : null,
        child: Text(tr(context, '清空', 'Clear')),
      ),
    );
  }
}
