import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../account_ui.dart' show AccountPlatformIcon;
import '../accounts.dart';
import '../app_language.dart';
import '../cloud_collection.dart'
    show canCloudSourceControlPlayback, CloudPlaylistArt;
import '../cloud_library.dart';
import '../cloud_playback.dart';
import '../collection_store.dart';
import '../library.dart';
import '../playback.dart';
import '../plugin_registry.dart';
import '../plugin_features.dart' show pluginFeatureIcon;
import '../track_art.dart';
import '../unified_music.dart';
import 'landing_art.dart';
import 'library_actions.dart' show mobileGuard;
import 'neon.dart';

export 'landing_import.dart' show showMobileImport, MobileImportSheet;

typedef MobileLibraryLink = void Function(
  String section, {
  CloudSource? source,
  String? playlistId,
  AccountItem? playlist,
});

/// Home reflects the user's available library. No network request is made for
/// a connector just because its sign-in button exists.
List<FeatureEntry> _libraryLinks(PluginRegistry registry) => registry.features
    .compose('navigation', const [
      'library',
      'favorites',
      'playlists',
      'history',
      'search',
    ])
    .where(
      (entry) =>
          entry.command != 'open.sense' && entry.command != 'open.classifier',
    )
    .toList();

class MobileLandingPage extends StatefulWidget {
  const MobileLandingPage({
    super.key,
    required this.catalog,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.accounts,
    required this.plugins,
    required this.onImport,
    required this.onAccounts,
    required this.onSense,
    required this.onClassifier,
    required this.onExtension,
    required this.onLibrary,
    required this.onMore,
  });

  final Catalog catalog;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final AccountController accounts;
  final PluginRegistry plugins;
  final ValueChanged<FeatureEntry> onExtension;
  final VoidCallback onImport, onAccounts, onSense;
  final ValueChanged<String> onClassifier;
  final MobileLibraryLink onLibrary;
  final ValueChanged<LibraryTrack> onMore;

  @override
  State<MobileLandingPage> createState() => _MobileLandingPageState();
}

class _MobileLandingPageState extends State<MobileLandingPage> {
  final _selected = <CloudSection, CloudSource>{};
  final _scheduled = <(CloudSection, CloudSource)>{};
  String t(String zh, String en) => tr(context, zh, en);
  CollectionStore get store => widget.collections;
  CloudLibrary get cloud => widget.cloudLibrary;
  double get pad => context.neonMetrics.pagePadding;

  void _play(List<MusicRow> rows, int i, {bool choose = true}) {
    if (i < 0 || i >= rows.length) return;
    final row = rows[i];
    if (widget.cloudPlayback.canQueue(row)) {
      unawaited(
        mobileGuard(
          context,
          () => widget.cloudPlayback.playRows(rows, i, pickedTrack: choose),
        ),
      );
    } else if (row is CloudMusicRow) {
      if (canCloudSourceControlPlayback(widget.accounts, row.source)) {
        unawaited(
          mobileGuard(
            context,
            () => widget.accounts.play(row.source.account, row.item.id),
          ),
        );
      } else {
        _more(row, null);
      }
    }
  }

  void _more(MusicRow row, VoidCallback? play) {
    if (row is LocalMusicRow) return widget.onMore(row.track);
    final remote = row as CloudMusicRow;
    final source = remote.source;
    final page = cloud.page(CloudSection.favorites, source);
    final bookmark = store.canBookmark(remote);
    final favorite = bookmark
        ? store.bookmarked(remote)
        : page.items.any((item) => item.id == remote.item.id);
    final canToggle =
        bookmark || (source.canFavorite(widget.accounts) && page.loaded);
    unawaited(
      showCloudTrackActionSheet(
        context,
        row: remote,
        accounts: widget.accounts,
        collections: store,
        cloudLibrary: cloud,
        cloudPlayback: widget.cloudPlayback,
        onPlay: play ?? widget.onAccounts,
        onOpenSource: () => widget.onLibrary('playlists', source: source),
        isFavorite: favorite,
        onToggleFavorite: !canToggle
            ? null
            : () => mobileGuard(context, () async {
                if (bookmark) {
                  await store.toggleBookmark(remote);
                } else {
                  await cloud.setFavorite(
                    source,
                    remote.item,
                    !favorite,
                    canWrite: () =>
                        mounted && source.canFavorite(widget.accounts),
                  );
                }
              }),
      ),
    );
  }

  Widget _art(MusicRow row, double size, {BorderRadius? borderRadius}) =>
      switch (row) {
        LocalMusicRow(:final track) => TrackArt(
          track: track,
          size: size,
          borderRadius: borderRadius,
          prioritizeCover: true,
        ),
        CloudMusicRow(:final item, :final source) => CloudPlaylistArt(
          seed: row.key.hashCode,
          platform: source.platform,
          size: size,
          coverUrl: item.coverUrl,
          isWeb: source.web,
        ),
      };

  Widget _intro(double availableHeight) {
    final n = context.neon;
    final metrics = context.neonMetrics;
    final low = availableHeight < NeonLayoutMetrics.lowHeightThreshold;
    final heroScale = low
        ? (.7 * availableHeight / NeonLayoutMetrics.lowHeightThreshold).clamp(
            0.55,
            0.72,
          )
        : (metrics.isLargeText ? 0.86 : 1.0);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            pad + 12,
            low ? 8 : 16,
            pad + 12,
            low ? 10 : 22,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NeonAcousticHero(scale: heroScale),
              SizedBox(height: low ? 12 : 20),
              Text(
                t('开始听歌', 'Start listening'),
                textAlign: TextAlign.center,
                style: NeonTypography.titleLarge(n, compact: metrics.isCompact),
              ),
              SizedBox(height: low ? 16 : 24),
              NeonPillButton(
                key: const ValueKey('home-import'),
                onPressed: widget.catalog.importing ? null : widget.onImport,
                expanded: true,
                label: t('导入音乐', 'Import music'),
                icon: Icons.add_rounded,
              ),
              SizedBox(height: low ? 10 : 12),
              NeonPillButton(
                key: const ValueKey('home-accounts'),
                onPressed: widget.onAccounts,
                expanded: true,
                tone: NeonButtonTone.secondary,
                icon: Icons.link_rounded,
                label: t('连接平台', 'Connect service'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(Widget child, {double top = 0}) =>
      Padding(padding: EdgeInsets.fromLTRB(pad, top, pad, 0), child: child);

  Widget _header(String title, VoidCallback all) => NeonSectionHeader(
    title: title,
    actionLabel: t('全部', 'See all'),
    onAction: all,
  );

  List<Widget> _recent(List<MusicRow> history) {
    if (history.isEmpty) return const [];
    final width = context.neonMetrics.isCompact ? 122.0 : 140.0;
    return [
      _header(t('最近播放', 'Recently played'), () => widget.onLibrary('history')),
      NeonHorizontalShelf(
        children: [
          for (var i = 0; i < math.min(12, history.length); i++)
            NeonShelfCard(
              width: width,
              title: history[i].title,
              subtitle: history[i].artist,
              artwork: _art(
                history[i],
                width,
                borderRadius: BorderRadius.circular(16),
              ),
              onTap: () => _play(history, i),
              onLongPress: () => _more(history[i], () => _play(history, i)),
              onQuickPlay: () => _play(history, i),
              quickPlayTooltip: t('播放', 'Play'),
            ),
        ],
      ),
    ];
  }

  List<Widget> _discover(CloudSection section) {
    final sources = cloud.sources(section);
    if (sources.isEmpty) return const [];
    final daily = section == CloudSection.daily;
    final source = sources.contains(_selected[section])
        ? _selected[section]!
        : sources.first;
    final page = cloud.page(section, source);
    final key = (section, source);
    if (TickerMode.valuesOf(context).enabled &&
        !page.loaded &&
        !page.loading &&
        page.error == null &&
        _scheduled.add(key)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled.remove(key);
        if (mounted &&
            TickerMode.valuesOf(context).enabled &&
            cloud.sources(section).contains(source)) {
          unawaited(cloud.load(section, source));
        }
      });
    }
    final rows = [for (final item in page.items) CloudMusicRow(source, item)];
    final canPlayDaily =
        daily && rows.isNotEmpty && widget.cloudPlayback.canPlay(source);
    final n = context.neon;
    return [
      if (canPlayDaily)
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 20, pad, 10),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    t('今日推荐', 'Daily picks'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.titleMedium(n),
                  ),
                ),
              ),
              NeonIconPill(
                icon: Icons.play_arrow_rounded,
                size: 36,
                iconSize: 20,
                active: true,
                tooltip: t('播放全部', 'Play all'),
                onPressed: () => _play(rows, 0, choose: false),
              ),
              const SizedBox(width: 4),
              NeonPress(
                onTap: () => widget.onLibrary(section.name, source: source),
                haptic: NeonHapticKind.selection,
                semanticsLabel: t('全部', 'See all'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: Text(
                    t('全部', 'See all'),
                    style: NeonTypography.labelLarge(n)
                        .copyWith(color: n.accentInk, fontSize: 13.5),
                  ),
                ),
              ),
            ],
          ),
        )
      else
        _header(
          daily ? t('今日推荐', 'Daily picks') : t('推荐歌单', 'Featured playlists'),
          () => widget.onLibrary(section.name, source: source),
        ),
      if (sources.length > 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: NeonFilterChipBar<CloudSource>(
            items: [
              for (final option in sources)
                NeonChipItem(
                  value: option,
                  label: landingSourceShortLabel(context, option),
                  leading: AccountPlatformIcon(
                    platform: option.platform,
                    size: 18,
                  ),
                ),
            ],
            selected: source,
            onSelected: (value) => setState(() => _selected[section] = value),
          ),
        ),
      if (rows.isEmpty)
        _row(
          NeonListRow(
            leading: AccountPlatformIcon(platform: source.platform, size: 30),
            title: page.error != null
                ? t('加载失败，点按重试', 'Failed · Tap to retry')
                : page.loading || !page.loaded
                ? t('加载中…', 'Loading…')
                : t('暂无推荐', 'No picks yet'),
            trailing: page.error != null
                ? const Icon(Icons.refresh_rounded, size: 20)
                : null,
            onTap: page.loading
                ? null
                : () => cloud.load(section, source, refresh: true),
          ),
        )
      else if (daily) ...[
        for (var i = 0; i < math.min(4, rows.length); i++)
          NeonTrackTile(
            key: ValueKey(rows[i].key),
            title: rows[i].title,
            subtitle: rows[i].artist,
            artwork: _art(rows[i], 48, borderRadius: NeonRadius.artworkSm),
            isCurrent: widget.cloudPlayback.matchesRow(
              rows[i],
              widget.deck.current,
            ),
            isPlaying: widget.deck.playing,
            onTap: () => _play(rows, i),
            onMore: () => _more(rows[i], () => _play(rows, i)),
            moreTooltip: t('更多操作', 'More options'),
          ),
      ] else
        NeonHorizontalShelf(
          children: [
            for (final row in rows.take(10))
              NeonShelfCard(
                width: context.neonMetrics.isCompact ? 132.0 : 148.0,
                title: row.title,
                subtitle: row.artist,
                artwork: _art(
                  row,
                  context.neonMetrics.isCompact ? 132.0 : 148.0,
                  borderRadius: BorderRadius.circular(16),
                ),
                onTap: () => widget.onLibrary(
                  'playlists',
                  source: source,
                  playlist: row.item,
                ),
              ),
          ],
        ),
    ];
  }

  List<Widget> _localPreview(List<LibraryTrack> all) => [
    _header(t('本地音乐', 'Local'), () => widget.onLibrary('library')),
    for (final (i, track) in all.take(5).indexed)
      NeonTrackTile(
        title: track.title,
        subtitle: track.artist,
        artwork: TrackArt(
          track: track,
          size: 48,
          borderRadius: NeonRadius.artworkSm,
        ),
        isCurrent: widget.deck.current?.path == track.path,
        isPlaying: widget.deck.playing,
        onTap: () => mobileGuard(context, () => widget.deck.open(all, i)),
        onMore: () => widget.onMore(track),
        moreTooltip: t('更多操作', 'More options'),
      ),
  ];

  List<Widget> _collection() {
    final all = store.allTracks;
    final recent = store.historyRows;
    final extensions = resolveLandingExtensions(widget.plugins);
    final favorites = store.favorites;
    final playlists = store.playlists;
    final daily = _discover(CloudSection.daily);
    final recommendations = _discover(CloudSection.recommendations);
    final actions = <Widget>[
      if (favorites.isNotEmpty)
        NeonChip(
          label: t('播收藏', 'Favorites'),
          icon: Icons.favorite_rounded,
          selected: true,
          onTap: () =>
              mobileGuard(context, () => widget.deck.openQueue(favorites, 0)),
        ),
      if (all.isNotEmpty)
        NeonChip(
          label: t('随机播放', 'Shuffle'),
          icon: Icons.shuffle_rounded,
          onTap: () => mobileGuard(
            context,
            () => widget.deck.openQueue(
              all,
              math.Random().nextInt(all.length),
              mode: PlayMode.shuffle,
            ),
          ),
        ),
      if (extensions.hasSense)
        NeonChip(
          label: t('选歌', 'Sense'),
          icon: Icons.graphic_eq_rounded,
          onTap: widget.onSense,
        ),
      for (final classifier in extensions.classifiers)
        NeonChip(
          label: t('AI 分类', 'AI'),
          icon: Icons.auto_awesome_rounded,
          onTap: () => widget.onClassifier(classifier.id),
        ),
      for (final link in _libraryLinks(widget.plugins).where((e) => e.added))
        NeonChip(
          label: link.label!,
          icon: pluginFeatureIcon(link.icon, Icons.extension_outlined),
          onTap: () => widget.onExtension(link),
        ),
    ];
    final hasMusicSections =
        recent.isNotEmpty ||
        all.isNotEmpty ||
        daily.isNotEmpty ||
        recommendations.isNotEmpty ||
        playlists.isNotEmpty;
    return [
      if (actions.isNotEmpty)
        NeonHorizontalShelf(spacing: 8, children: actions),
      if (recent.isNotEmpty)
        ..._recent(recent)
      else if (all.isNotEmpty)
        ..._localPreview(all),
      ...daily,
      ...recommendations,
      if (playlists.isNotEmpty) ...[
        _header(t('歌单', 'Playlists'), () => widget.onLibrary('playlists')),
        _row(
          LayoutBuilder(
            builder: (context, box) {
              final count = math
                  .max(1, (box.maxWidth / 155).floor())
                  .clamp(1, 4);
              final width = (box.maxWidth - 14 * (count - 1)) / count;
              return Wrap(
                spacing: 14,
                runSpacing: 16,
                children: [
                  for (final list in playlists.take(count * 3))
                    NeonShelfCard(
                      width: width,
                      title: list.name,
                      subtitle: landingTrackCountLabel(
                        context,
                        list.tracks.length,
                      ),
                      artwork: PlaylistCollageArt(
                        tracks: list.tracks,
                        seed: list.id.hashCode,
                        size: width,
                      ),
                      onTap: () =>
                          widget.onLibrary('playlists', playlistId: list.id),
                      onQuickPlay: list.tracks.isEmpty
                          ? null
                          : () => mobileGuard(
                              context,
                              () => widget.deck.openQueue(list.tracks, 0),
                            ),
                    ),
                ],
              );
            },
          ),
        ),
      ] else if (recent.isNotEmpty && all.isNotEmpty)
        ..._localPreview(all),
      if (!hasMusicSections)
        _row(
          NeonGroupCard(
            children: [
              NeonListRow(
                title: t('曲库', 'Library'),
                icon: Icons.library_music_rounded,
                showChevron: true,
                onTap: () => widget.onLibrary('playlists'),
              ),
            ],
          ),
          top: 14,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.catalog,
      store,
      widget.accounts,
      widget.deck,
      widget.plugins,
      widget.cloudLibrary,
    ]),
    builder: (context, _) {
      final empty =
          store.allTracks.isEmpty &&
          store.playlists.isEmpty &&
          landingConnectedAccounts(widget.accounts).isEmpty &&
          widget.plugins.platforms.isEmpty;
      final clearance = NeonDockInset.of(context) + 18;
      return CustomScrollView(
        key: const PageStorageKey('mobile-home'),
        slivers: [
          NeonSliverHeader(
            title: t('主页', 'Home'),
            actions: [
              if (!empty)
                NeonIconPill(
                  icon: Icons.add_rounded,
                  tooltip: t('导入音乐', 'Import music'),
                  onPressed: widget.onImport,
                ),
            ],
          ),
          if (widget.catalog.importing)
            SliverToBoxAdapter(
              child: _row(NeonImportProgressCard(catalog: widget.catalog)),
            ),
          if (empty)
            SliverLayoutBuilder(
              builder: (context, bounds) {
                // Use the compact Neon layout when system bars and the
                // floating dock leave a short first-run viewport.
                final available = math.max(
                  0.0,
                  bounds.viewportMainAxisExtent -
                      bounds.precedingScrollExtent -
                      clearance,
                );
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: clearance),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: available),
                      child: _intro(available),
                    ),
                  ),
                );
              },
            )
          else
            SliverList.list(
              children: [
                ..._collection(),
                SizedBox(height: clearance),
              ],
            ),
        ],
      );
    },
  );
}

class MobileProfilePage extends StatelessWidget {
  const MobileProfilePage({
    super.key,
    required this.catalog,
    required this.collections,
    required this.accounts,
    required this.plugins,
    required this.onImport,
    required this.onAccounts,
    required this.onSettings,
    required this.onPlugins,
    required this.onAiSettings,
    required this.onOverlaySettings,
    required this.onLyricSources,
    required this.onSense,
    required this.onClassifier,
    required this.onExtension,
  });
  final Catalog catalog;
  final CollectionStore collections;
  final AccountController accounts;
  final PluginRegistry plugins;
  final ValueChanged<FeatureEntry> onExtension;
  final VoidCallback onImport,
      onAccounts,
      onSettings,
      onPlugins,
      onAiSettings,
      onOverlaySettings,
      onLyricSources,
      onSense;
  final ValueChanged<String> onClassifier;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([accounts, plugins, collections, catalog]),
    builder: (context, _) {
      String t(String zh, String en) => tr(context, zh, en);
      final extensions = resolveLandingExtensions(plugins);
      final linked = landingConnectedAccounts(accounts);
      final local = collections.allTracks.length;
      final pluginLinks = _libraryLinks(plugins)
          .where((e) => e.added || e.label != null || e.icon != null)
          .toList();
      final features = plugins.features;
      final shortcuts = {
        'library': (t('本地音乐', 'Local music'), Icons.library_music_outlined),
        'favorites': (t('我喜欢的', 'Favorites'), Icons.favorite_border_rounded),
        'playlists': (t('我的歌单', 'Playlists'), Icons.queue_music_rounded),
        'history': (t('最近播放', 'Recently played'), Icons.history_rounded),
        'search': (t('搜索', 'Search'), Icons.search_rounded),
      };
      final pad = context.neonMetrics.pagePadding;
      final accountSummary = linked.isEmpty
          ? t('未连接', 'None')
          : linked.length <= 2
          ? linked.map((a) => a.capabilities.name).join(' · ')
          : t('${linked.length} 个', '${linked.length}');
      Widget link(
        String label,
        IconData icon,
        VoidCallback tap, {
        String? value,
      }) => NeonListRow(
        title: label,
        icon: icon,
        onTap: tap,
        showChevron: true,
        valueText: value,
      );
      return CustomScrollView(
        key: const PageStorageKey('mobile-profile'),
        slivers: [
          NeonSliverHeader(
            title: t('我的', 'More'),
            actions: [
              NeonIconPill(
                key: const ValueKey('profile-settings'),
                icon: Icons.settings_outlined,
                onPressed: onSettings,
                tooltip: t('设置', 'Settings'),
              ),
            ],
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              pad,
              0,
              pad,
              NeonDockInset.of(context) + 18,
            ),
            sliver: SliverList.list(
              children: [
                if (catalog.importing) ...[
                  NeonImportProgressCard(catalog: catalog),
                  const SizedBox(height: 14),
                ],
                NeonGroupCard(
                  children: [
                    link(
                      t('平台账号', 'Accounts'),
                      Icons.account_circle_outlined,
                      onAccounts,
                      value: accountSummary,
                    ),
                    link(
                      t('导入音乐', 'Import'),
                      Icons.create_new_folder_outlined,
                      onImport,
                      value: landingTrackCountLabel(context, local),
                    ),
                    link(
                      t('插件', 'Plugins'),
                      Icons.extension_outlined,
                      onPlugins,
                      value: extensions.activeExtensionCount > 0
                          ? '${extensions.activeExtensionCount}'
                          : null,
                    ),
                    if (extensions.hasSense)
                      link('XL Sense', Icons.graphic_eq_rounded, onSense),
                    for (final item in extensions.classifiers)
                      link(
                        t(item.label, 'AI'),
                        Icons.auto_awesome_rounded,
                        () => onClassifier(item.id),
                      ),
                    for (final entry in pluginLinks)
                      link(
                        entry.label ?? shortcuts[entry.id]!.$1,
                        pluginFeatureIcon(
                          entry.icon,
                          shortcuts[entry.id]?.$2 ?? Icons.extension_outlined,
                        ),
                        () {
                          if (identical(plugins.features, features)) {
                            onExtension(entry);
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                NeonGroupCard(
                  children: [
                    link(
                      t('悬浮歌词', 'Floating lyrics'),
                      Icons.picture_in_picture_alt_outlined,
                      onOverlaySettings,
                    ),
                    link(
                      t('歌词源', 'Lyrics sources'),
                      Icons.lyrics_outlined,
                      onLyricSources,
                    ),
                    link(t('AI 服务', 'AI'), Icons.hub_outlined, onAiSettings),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
