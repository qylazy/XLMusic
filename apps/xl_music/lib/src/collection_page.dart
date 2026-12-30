import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts.dart' hide AccountPage;
import 'cloud_collection.dart';
import 'cloud_library.dart';
import 'cloud_playback.dart';
import 'collection_store.dart';
import 'app_language.dart';
import 'design.dart';
import 'motion.dart';
import 'music_row_ui.dart';
import 'playback.dart';
import 'playback_popover.dart';
import 'playlist_actions.dart';
import 'playlist_check_ui.dart';
import 'playlist_health.dart';
import 'version_choice.dart';
import 'playlist_order.dart';
import 'plugin_features.dart';
import 'representative_art.dart';
import 'track_art.dart';
import 'unified_music.dart';

String connectionIssueText(
  BuildContext context,
  MapEntry<AccountPlatform, AccountErrorCode> issue,
) {
  final name = issue.key.displayName;
  return issue.value == AccountErrorCode.unauthorized
      ? tr(
          context,
          '$name 登录已失效，请到插件中心 → 平台账号重新登录',
          'Sign in to $name again in Plugins → Accounts',
        )
      : tr(
          context,
          '$name 暂时无法连接，请到插件中心 → 平台账号重新验证',
          'Could not connect to $name. Retry in Plugins → Accounts',
        );
}

/// Collection sections managed by [CollectionPage].
enum CollectionSection { favorites, playlists, albums, artists, history }

/// Human-friendly total duration summary for headers and playlist subtitles.
String formatTotalDuration(Iterable<LibraryTrack> tracks) {
  var totalMs = 0;
  for (final t in tracks) {
    if (t.durationMs > 0) totalMs += t.durationMs;
  }
  if (totalMs <= 0) return '';
  final totalSec = totalMs ~/ 1000;
  final hours = totalSec ~/ 3600;
  final minutes = (totalSec % 3600) ~/ 60;
  final seconds = totalSec % 60;
  if (hours > 0) {
    return appLanguage.value.text(
      '$hours 小时 $minutes 分钟',
      '$hours hr $minutes min',
    );
  }
  if (minutes > 0) return appLanguage.value.text('$minutes 分钟', '$minutes min');
  return appLanguage.value.text('$seconds 秒', '$seconds sec');
}

String albumDisplayName(List<LibraryTrack> tracks) {
  if (tracks.isEmpty) return appLanguage.value.text('未知专辑', 'Unknown album');
  final name = tracks.first.album.trim();
  return name.isEmpty ? appLanguage.value.text('未知专辑', 'Unknown album') : name;
}

String albumArtistName(List<LibraryTrack> tracks) {
  if (tracks.isEmpty) return appLanguage.value.text('未知艺术家', 'Unknown artist');
  final artist = tracks.first.artist.trim();
  return artist.isEmpty
      ? appLanguage.value.text('未知艺术家', 'Unknown artist')
      : artist;
}

String artistDisplayName(String key) => key.trim().isEmpty
    ? appLanguage.value.text('未知艺术家', 'Unknown artist')
    : key;

/// Opens a dialog to create a new local playlist (optionally adding [initialTrack]).
Future<String?> showCreatePlaylistDialog(
  BuildContext context,
  CollectionStore store, {
  LibraryTrack? initialTrack,
}) async {
  final createdName = await showDialog<String>(
    context: context,
    builder: (context) => _PlaylistNameDialog(
      title: tr(context, '新建歌单', 'New playlist'),
      description: initialTrack == null
          ? tr(context, '为本地音乐创建一个新的收藏清单。', 'Create a playlist for your music.')
          : tr(
              context,
              '创建歌单并立即加入「${initialTrack.title}」。',
              'Create a playlist and add “${initialTrack.title}”.',
            ),
      labelText: tr(context, '歌单名称', 'Playlist name'),
      hintText: tr(context, '例如：深夜书房、通勤精选', 'Late nights, Morning commute…'),
      emptyError: tr(context, '请输入歌单名称', 'Enter a playlist name'),
      confirmLabel: tr(context, '创建', 'Create'),
    ),
  );
  if (createdName == null || !context.mounted) return null;

  await guard(context, () async {
    final beforeIds = store.playlists.map((e) => e.id).toSet();
    await store.createPlaylist(createdName);
    if (initialTrack != null) {
      LocalPlaylist? created;
      for (final pl in store.playlists) {
        if (!beforeIds.contains(pl.id)) {
          created = pl;
          break;
        }
      }
      created ??= store.playlists.isNotEmpty ? store.playlists.last : null;
      if (created != null) {
        await store.addToPlaylist(created.id, initialTrack);
      }
    }
    if (context.mounted) {
      message(
        context,
        initialTrack == null
            ? tr(context, '已创建歌单「$createdName」', 'Created “$createdName”')
            : tr(
                context,
                '已创建「$createdName」并加入歌曲',
                'Created “$createdName” and added the song',
              ),
      );
    }
  });
  return createdName;
}

/// Opens a dialog to rename [playlist].
Future<void> showRenamePlaylistDialog(
  BuildContext context,
  CollectionStore store,
  LocalPlaylist playlist,
) async {
  final nextName = await showDialog<String>(
    context: context,
    builder: (context) => _PlaylistNameDialog(
      title: tr(context, '重命名歌单', 'Rename playlist'),
      initialValue: playlist.name,
      labelText: tr(context, '新的歌单名称', 'New playlist name'),
      emptyError: tr(context, '歌单名称不能为空', 'Enter a playlist name'),
      confirmLabel: tr(context, '保存', 'Save'),
    ),
  );
  if (nextName == null || nextName == playlist.name || !context.mounted) return;
  await guard(context, () async {
    await store.renamePlaylist(playlist.id, nextName);
    if (context.mounted) {
      message(
        context,
        tr(context, '已重命名为「$nextName」', 'Renamed to “$nextName”'),
      );
    }
  });
}

class _PlaylistNameDialog extends StatefulWidget {
  const _PlaylistNameDialog({
    required this.title,
    required this.labelText,
    required this.emptyError,
    required this.confirmLabel,
    this.description,
    this.hintText,
    this.initialValue = '',
  });

  final String title;
  final String? description;
  final String labelText;
  final String? hintText;
  final String emptyError;
  final String confirmLabel;
  final String initialValue;

  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _errorText = widget.emptyError);
      return;
    }
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.description != null) ...[
              Text(
                widget.description!,
                style: TextStyle(fontSize: 13, color: p.muted),
              ),
              const SizedBox(height: 14),
            ],
            TextField(
              controller: _controller,
              autofocus: true,
              maxLength: 60,
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (_errorText != null) setState(() => _errorText = null);
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: widget.labelText,
                hintText: widget.hintText,
                errorText: _errorText,
                counterText: '',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr(context, '取消', 'Cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

/// Confirms and deletes [playlist] without affecting local library or source files.
Future<bool> confirmDeletePlaylist(
  BuildContext context,
  CollectionStore store,
  LocalPlaylist playlist,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final p = context.palette;
      return AlertDialog(
        title: Text(
          tr(context, '删除歌单「${playlist.name}」？', 'Delete “${playlist.name}”?'),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Text(
            tr(
              context,
              '仅删除歌单清单，不会移除本地曲库中的歌曲或原文件。',
              'The songs will stay in your library and on disk.',
            ),
            style: TextStyle(color: p.muted, fontSize: 13.5, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: p.onDanger,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr(context, '删除歌单', 'Delete playlist')),
          ),
        ],
      );
    },
  );
  if (confirmed != true || !context.mounted) return false;
  await guard(context, () async {
    await store.deletePlaylist(playlist.id);
    if (context.mounted) {
      message(
        context,
        tr(context, '已删除歌单「${playlist.name}」', 'Deleted “${playlist.name}”'),
      );
    }
  });
  return true;
}

/// Opens a picker dialog to add [track] into an existing or newly created playlist.
Future<void> showAddToPlaylistDialog(
  BuildContext context,
  CollectionStore store,
  LibraryTrack track,
) async {
  final action = await showDialog<String>(
    context: context,
    builder: (context) {
      final p = context.palette;
      final playlists = store.playlists;
      return AlertDialog(
        title: Text(tr(context, '添加到歌单', 'Add to playlist')),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.panelMuted,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.line),
                ),
                child: Row(
                  children: [
                    TrackArt(track: track, size: 36),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: p.ink,
                            ),
                          ),
                          Text(
                            track.artist.isEmpty
                                ? tr(context, '未知艺术家', 'Unknown artist')
                                : track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (playlists.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    tr(
                      context,
                      '还没有本地歌单，点击下方按钮立即创建一个。',
                      'Create a playlist to add this song.',
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: p.muted),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: playlists.length,
                    itemBuilder: (context, i) {
                      final pl = playlists[i];
                      final exists = pl.tracks.any((t) => t.path == track.path);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: TactilePress(
                          onTap: () => Navigator.of(context).pop(pl.id),
                          pressedScale: 0.985,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: exists ? p.accentSoft : p.panel,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: exists
                                    ? p.accent.withValues(alpha: .32)
                                    : p.line,
                              ),
                            ),
                            child: Row(
                              children: [
                                PlaylistCollageArt(
                                  tracks: pl.tracks,
                                  seed: pl.id.hashCode,
                                  size: 36,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        pl.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: p.ink,
                                        ),
                                      ),
                                      Text(
                                        tr(
                                          context,
                                          '${pl.tracks.length} 首歌曲',
                                          '${pl.tracks.length} tracks',
                                        ),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: p.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (exists)
                                  Icon(
                                    Icons.check_circle_rounded,
                                    size: 18,
                                    color: p.accent,
                                  )
                                else
                                  Icon(
                                    Icons.add_circle_outline_rounded,
                                    size: 18,
                                    color: p.muted,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.of(context).pop('__create_new__'),
            icon: const Icon(Icons.add_rounded, size: 17),
            label: Text(tr(context, '新建歌单并添加', 'Create and add')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr(context, '关闭', 'Close')),
          ),
        ],
      );
    },
  );
  if (action == null || !context.mounted) return;
  if (action == '__create_new__') {
    await showCreatePlaylistDialog(context, store, initialTrack: track);
    return;
  }
  final target = store.playlists.where((pl) => pl.id == action).firstOrNull;
  if (target == null) return;
  if (target.tracks.any((t) => t.path == track.path)) {
    message(
      context,
      tr(
        context,
        '「${track.title}」已在歌单「${target.name}」中',
        '“${track.title}” is already in “${target.name}”',
      ),
    );
    return;
  }
  await guard(context, () async {
    await store.addToPlaylist(target.id, track);
    if (context.mounted) {
      message(
        context,
        tr(context, '已添加到歌单「${target.name}」', 'Added to “${target.name}”'),
      );
    }
  });
}

/// Opens a searchable track picker dialog to add tracks from [store.allTracks]
/// into [playlist].
Future<void> showAddTracksToPlaylistDialog(
  BuildContext context,
  CollectionStore store,
  LocalPlaylist playlist,
) async {
  var keyword = '';
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) {
        return ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final p = context.palette;
            final latest = store.playlists
                .where((pl) => pl.id == playlist.id)
                .firstOrNull;
            final existingPaths = {
              if (latest != null)
                for (final t in latest.tracks) t.path,
            };
            final q = keyword.trim().toLowerCase();
            final candidates = store.allTracks.where((t) {
              if (q.isEmpty) return true;
              return t.title.toLowerCase().contains(q) ||
                  t.artist.toLowerCase().contains(q) ||
                  t.album.toLowerCase().contains(q);
            }).toList();

            return AlertDialog(
              title: Text(
                tr(
                  context,
                  '添加歌曲到「${latest?.name ?? playlist.name}」',
                  'Add songs to “${latest?.name ?? playlist.name}”',
                ),
              ),
              content: SizedBox(
                width: 440,
                height: 360,
                child: Column(
                  children: [
                    TextField(
                      onChanged: (v) => setDialogState(() => keyword = v),
                      decoration: InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded, size: 19),
                        hintText: tr(
                          context,
                          '搜索曲库中的歌曲、歌手或专辑',
                          'Search songs, artists, or albums',
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: candidates.isEmpty
                          ? Center(
                              child: Text(
                                store.allTracks.isEmpty
                                    ? tr(
                                        context,
                                        '本地曲库暂无歌曲，请先导入音乐',
                                        'Import some music first',
                                      )
                                    : tr(
                                        context,
                                        '没有匹配的歌曲',
                                        'No matching songs',
                                      ),
                                style: TextStyle(fontSize: 13, color: p.muted),
                              ),
                            )
                          : ListView.builder(
                              itemCount: candidates.length,
                              itemBuilder: (context, i) {
                                final track = candidates[i];
                                final added = existingPaths.contains(
                                  track.path,
                                );
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: TactilePress(
                                    onTap: () => guard(
                                      context,
                                      () => added
                                          ? store.removeFromPlaylist(
                                              playlist.id,
                                              track,
                                            )
                                          : store.addToPlaylist(
                                              playlist.id,
                                              track,
                                            ),
                                    ),
                                    pressedScale: 0.99,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        color: added
                                            ? p.accentSoft
                                            : p.panelMuted.withValues(
                                                alpha: .55,
                                              ),
                                        borderRadius: BorderRadius.circular(11),
                                        border: Border.all(
                                          color: added
                                              ? p.accent.withValues(alpha: .32)
                                              : p.line,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          TrackArt(track: track, size: 34),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  track.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: p.ink,
                                                  ),
                                                ),
                                                Text(
                                                  track.artist.isEmpty
                                                      ? tr(
                                                          context,
                                                          '未知艺术家',
                                                          'Unknown artist',
                                                        )
                                                      : track.artist,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: p.muted,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Icon(
                                            added
                                                ? Icons.check_circle_rounded
                                                : Icons
                                                      .add_circle_outline_rounded,
                                            size: 20,
                                            color: added ? p.accent : p.muted,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(tr(context, '完成', 'Done')),
                ),
              ],
            );
          },
        );
      },
    ),
  );
}

/// Hosts M15 (Favorites & Local Playlists), M16 (Albums & Artists browsing),
/// and M17 (Recently Played history) inside XLMusic's main content pane.
class CollectionPage extends StatefulWidget {
  const CollectionPage({
    required this.section,
    required this.store,
    required this.deck,
    required this.wide,
    required this.lowHeight,
    required this.onPlayTracks,
    this.onPlayAll,
    this.onStarting,
    this.onPlayNext,
    this.topBar,
    this.headerBuilder,
    this.senseButton,
    this.cloudLibrary,
    this.cloudPlayback,
    this.loadOriginalCovers = true,
    this.openLocalPlaylists = false,
    this.initialCloudSource,
    this.initialCloudPlaylist,
    super.key,
  });

  final CollectionSection section;
  final CollectionStore store;
  final Deck deck;
  final bool wide;
  final bool lowHeight;
  final Future<void> Function(List<LibraryTrack> tracks, int start)
  onPlayTracks;
  final Future<void> Function(List<LibraryTrack> tracks, int start)? onPlayAll;
  final VoidCallback? onStarting;
  final Future<void> Function(LibraryTrack track)? onPlayNext;
  final Widget? topBar;
  final Widget Function(Widget)? headerBuilder;
  final Widget? senseButton;
  final CloudLibrary? cloudLibrary;
  final CloudPlayback? cloudPlayback;
  final bool loadOriginalCovers;
  final bool openLocalPlaylists;
  final CloudSource? initialCloudSource;
  final AccountItem? initialCloudPlaylist;

  @override
  State<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<CollectionPage> {
  Future<void> _playEntireList(List<LibraryTrack> tracks, int start) =>
      (widget.onPlayAll ?? widget.deck.openQueue)(tracks, start);

  String? _selectedPlaylistId;
  String? _selectedAlbumKey;
  String? _selectedArtistKey;
  String _filter = '';
  final _filterController = TextEditingController();

  bool _favoritesPreferLocal = false;
  CloudSource? _selectedFavoriteSource;
  PlaylistViewMode? _playlistMode;
  final _selectedSources = <CloudSection, CloudSource>{};
  ({
    CloudSection section,
    CloudSource source,
    AccountItem item,
    bool personalized,
    String? accountId,
    AccountWebSnapshot? webSnapshot,
  })?
  _selectedCloudPlaylist;
  ({
    CloudSection section,
    CloudSource source,
    String targetName,
    String? statusMessage,
  })?
  _webGuidance;
  final _scheduledCloudLoads =
      <({CloudSection section, CloudSource source, String? playlistId})>{};
  final _coverSessions =
      <
        CloudSource,
        ({CloudSource source, String? accountId, AccountWebSnapshot? snapshot})
      >{};
  final _requestedSnapshots = <CloudSection, AccountWebSnapshot>{};

  @override
  void initState() {
    super.initState();
    widget.cloudLibrary?.addListener(_onCloudChanged);
    _applyInitialCloudSelection();
  }

  @override
  void didUpdateWidget(CollectionPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    var shouldApplyInitial = false;
    if (oldWidget.cloudLibrary != widget.cloudLibrary) {
      oldWidget.cloudLibrary?.removeListener(_onCloudChanged);
      widget.cloudLibrary?.addListener(_onCloudChanged);
      _resetCloudTransientState();
      _favoritesPreferLocal = false;
      _selectedFavoriteSource = null;
      shouldApplyInitial = true;
    }
    if (oldWidget.section != widget.section) {
      _selectedPlaylistId = null;
      _selectedAlbumKey = null;
      _selectedArtistKey = null;
      _selectedFavoriteSource = null;
      _favoritesPreferLocal = false;
      _filter = '';
      _filterController.clear();
      _resetCloudTransientState();
      shouldApplyInitial = true;
    }
    if (oldWidget.openLocalPlaylists != widget.openLocalPlaylists ||
        oldWidget.initialCloudSource != widget.initialCloudSource ||
        oldWidget.initialCloudPlaylist != widget.initialCloudPlaylist) {
      _selectedFavoriteSource = null;
      _favoritesPreferLocal = false;
      shouldApplyInitial = true;
    }
    if (shouldApplyInitial) {
      // Sidebar navigation clears an explicit account link, even if the
      // section itself has not changed.
      _playlistMode = null;
      _selectedSources.clear();
      _selectedCloudPlaylist = null;
      _selectedPlaylistId = null;
      _webGuidance = null;
      _applyInitialCloudSelection();
    }
  }

  void _applyInitialCloudSelection() {
    if (widget.openLocalPlaylists &&
        widget.section == CollectionSection.playlists) {
      _playlistMode = PlaylistViewMode.local;
      return;
    }
    final cloud = widget.cloudLibrary;
    final source = widget.initialCloudSource;
    if (cloud == null || source == null) return;
    if (widget.section == CollectionSection.favorites) {
      if (cloud.sources(CloudSection.favorites).contains(source)) {
        _favoritesPreferLocal = false;
        _selectedFavoriteSource = source;
      }
      return;
    }
    if (widget.section == CollectionSection.playlists) {
      if (!cloud.sources(CloudSection.playlists).contains(source)) {
        if (source.platform is PluginPlatform) {
          for (final mode in [
            PlaylistViewMode.recommendations,
            PlaylistViewMode.daily,
          ]) {
            if (cloud.sources(mode.section!).contains(source)) {
              _playlistMode = mode;
              _selectedSources[mode.section!] = source;
              break;
            }
          }
        }
        return;
      }
      _playlistMode = PlaylistViewMode.cloudPlaylists;
      _selectedSources[CloudSection.playlists] = source;
      _selectedPlaylistId = null;
      final playlist = widget.initialCloudPlaylist;
      if (playlist != null && (!source.web || cloud.isAutomaticQq(source))) {
        final page = cloud.page(CloudSection.playlists, source);
        final matched = page.items
            .where((item) => item.id == playlist.id)
            .firstOrNull;
        final target =
            matched ??
            (source.web
                ? cloud.accounts
                      .webSnapshot(source.account)
                      ?.playlists
                      .where((item) => item.id == playlist.id)
                      .firstOrNull
                : playlist);
        if (target != null) {
          _selectedCloudPlaylist = (
            section: CloudSection.playlists,
            source: source,
            item: target,
            personalized: page.personalized,
            accountId: source.state(cloud.accounts)?.profile?.id,
            webSnapshot: source.web
                ? cloud.accounts.webSnapshot(source.account)
                : null,
          );
        }
      }
    }
  }

  @override
  void dispose() {
    widget.cloudLibrary?.removeListener(_onCloudChanged);
    _resetCoverSession();
    _filterController.dispose();
    super.dispose();
  }

  void _resetCoverSession() {
    if (_coverSessions.isEmpty) return;
    _coverSessions.clear();
    CloudPlaylistArt.clearCache();
  }

  ({CloudSource source, String? accountId, AccountWebSnapshot? snapshot})
  _sessionFor(CloudLibrary cloud, CloudSource source) => (
    source: source,
    accountId: source.state(cloud.accounts)?.profile?.id,
    snapshot: source.web
        ? cloud.accounts.webSnapshot(source.account)
        : source.platform == AccountPlatform.qq
        ? cloud.accounts.qqRecommendationsWebsite
        : null,
  );

  void _resetCloudTransientState() {
    _selectedCloudPlaylist = null;
    _webGuidance = null;
    _scheduledCloudLoads.clear();
    _requestedSnapshots.clear();
    _resetCoverSession();
  }

  void _onCloudChanged() {
    final cloud = widget.cloudLibrary;
    if (!mounted || cloud == null) return;
    var dirty = false;

    final favSources = cloud.sources(CloudSection.favorites);
    if (favSources.isEmpty) {
      if (_selectedFavoriteSource != null || _favoritesPreferLocal) {
        _selectedFavoriteSource = null;
        _favoritesPreferLocal = false;
        dirty = true;
      }
    } else if (_selectedFavoriteSource != null &&
        !favSources.contains(_selectedFavoriteSource)) {
      _selectedFavoriteSource = null;
      if (_webGuidance?.section == CloudSection.favorites) {
        _webGuidance = null;
      }
      dirty = true;
    }

    _selectedSources.removeWhere(
      (section, source) => !cloud.sources(section).contains(source),
    );
    if (_playlistMode != null &&
        _playlistMode != PlaylistViewMode.local &&
        cloud.sources(_playlistMode!.section!).isEmpty) {
      _playlistMode = null;
      dirty = true;
    }

    if (_selectedCloudPlaylist case final detail?) {
      if (!_isCloudDetailValid(cloud, detail)) {
        _selectedCloudPlaylist = null;
        dirty = true;
      }
    }

    if (_webGuidance case final guidance?) {
      // Keep pending website sync guidance alive even when navigateWebsite()
      // temporarily invalidates the previous signedIn snapshot; clear it only
      // when the platform is uninstalled/disabled, can no longer open web, or
      // transitioned into an automatic QQ session.
      final st = cloud.accounts.state(guidance.source.account);
      if (!st.installed ||
          !st.enabled ||
          !st.capabilities.canOpenWebsite ||
          cloud.isAutomaticQq(guidance.source)) {
        _webGuidance = null;
        dirty = true;
      }
    }

    if (_coverSessions.entries.any(
      (entry) =>
          _sessionFor(cloud, entry.key) != entry.value ||
          !CloudSection.values.any(
            (section) => cloud.sources(section).contains(entry.key),
          ),
    )) {
      _resetCoverSession();
    }
    _requestedSnapshots.removeWhere(
      (_, snapshot) =>
          snapshot != cloud.accounts.webSnapshot(AccountPlatform.qq),
    );

    if (dirty) {
      setState(() {});
    }
  }

  bool _isCloudDetailValid(
    CloudLibrary cloud,
    ({
      CloudSection section,
      CloudSource source,
      AccountItem item,
      bool personalized,
      String? accountId,
      AccountWebSnapshot? webSnapshot,
    })
    detail,
  ) {
    final validSources = cloud.sources(detail.section);
    if (!validSources.contains(detail.source)) return false;
    if (detail.source.web) {
      return cloud.isAutomaticQq(detail.source) &&
          cloud.accounts.webSnapshot(detail.source.account) ==
              detail.webSnapshot;
    }
    final currentAccountId = detail.source.state(cloud.accounts)?.profile?.id;
    if (currentAccountId != detail.accountId) return false;
    if (detail.section == CloudSection.recommendations &&
        detail.source.platform == AccountPlatform.qq &&
        cloud.accounts.qqRecommendationsWebsite != detail.webSnapshot) {
      return false;
    }
    return true;
  }

  void _ensureCloudLoaded(
    CloudLibrary cloud,
    CloudSection section,
    CloudSource source, {
    String? playlistId,
  }) {
    final session = _sessionFor(cloud, source);
    // Several sources may be mounted together. Opening a second source
    // must not evict the first source's covers on every rebuild.
    _coverSessions[source] = session;
    if (source.web && !cloud.isAutomaticQq(source)) return;
    // A QQ sign-in snapshot is immediately useful but is only a preview.
    final preview =
        source.web &&
            playlistId == null &&
            (section == CloudSection.playlists ||
                section == CloudSection.favorites)
        ? session.snapshot
        : null;
    bool needsLoad() {
      final page = cloud.page(section, source, playlistId: playlistId);
      if (page.loading || page.error != null) return false;
      return !page.loaded ||
          page.hasMore ||
          (preview != null && _requestedSnapshots[section] != preview);
    }

    final key = (section: section, source: source, playlistId: playlistId);
    if (!needsLoad() || !_scheduledCloudLoads.add(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.cloudLibrary != cloud ||
          !_scheduledCloudLoads.remove(key)) {
        return;
      }
      if (!cloud.sources(section).contains(source) ||
          _sessionFor(cloud, source) != session ||
          !needsLoad()) {
        return;
      }
      if (preview != null) _requestedSnapshots[section] = preview;
      unawaited(cloud.loadAll(section, source, playlistId: playlistId));
    });
  }

  ({Object token, CloudSource source, String id})? _buffering;

  String? _bufferingId(CloudSource source) =>
      _buffering?.source == source ? _buffering?.id : null;

  String? _playingTrackId(CloudSource source) {
    final current = widget.deck.current;
    if (!widget.deck.playing || current is! TransientTrack) return null;
    final row = current.musicRow;
    return row?.source == source ? row?.item.id : null;
  }

  Widget? _cloudPlayAll(CloudPage page, ValueChanged<int>? onPlay) {
    if (onPlay == null ||
        page.items.isEmpty ||
        page.loading ||
        page.hasMore ||
        page.error != null) {
      return null;
    }
    return _PlayAllButton(compact: !widget.wide, onPressed: () => onPlay(0));
  }

  ValueChanged<int>? _playAction(
    CloudLibrary cloud,
    CloudSource source,
    CloudPage page, {
    bool pickedTrack = true,
  }) {
    final playback = widget.cloudPlayback;
    final stream = playback != null && playback.canPlay(source);
    if (!stream && !canCloudSourceControlPlayback(cloud.accounts, source)) {
      return null;
    }
    return (index) async {
      try {
        if (stream) {
          // The deck owns playback errors and publishes them through Home.
          final item = page.items[index];
          final id = item.id;
          if (_bufferingId(source) == id) return;
          final current = widget.deck.current;
          if (pickedTrack &&
              current is TransientTrack &&
              playback.matchesRow(CloudMusicRow(source, item), current) &&
              playback.isCurrentCloudTrack(current)) {
            await widget.deck.toggle();
            return;
          }
          final token = Object();
          setState(() => _buffering = (token: token, source: source, id: id));
          try {
            await playback.play(
              source,
              page.items,
              index,
              pickedTrack: pickedTrack,
            );
          } finally {
            if (mounted && _buffering?.token == token) {
              setState(() => _buffering = null);
            }
          }
          return;
        }
        final item = page.items[index];
        await cloud.accounts.play(source.account, item.id);
      } catch (error) {
        if (mounted) message(context, sanitizeCloudActionError(error));
      }
    };
  }

  ({
    CloudSection section,
    CloudSource source,
    String targetName,
    String? statusMessage,
  })?
  _activeWebGuidanceFor(CloudLibrary? cloud, CloudSection section) {
    final guidance = _webGuidance;
    if (cloud == null || guidance == null || guidance.section != section) {
      return null;
    }
    final st = cloud.accounts.state(guidance.source.account);
    if (!st.installed ||
        !st.enabled ||
        !st.capabilities.canOpenWebsite ||
        cloud.isAutomaticQq(guidance.source)) {
      return null;
    }
    return guidance;
  }

  Future<void> _openCloudWebItem(
    CloudLibrary cloud,
    CloudSection section,
    CloudSource source,
    AccountItem item,
  ) async {
    if (!source.web || cloud.isAutomaticQq(source)) return;
    try {
      await cloud.accounts.navigateWebsite(source.account, item.id);
      if (!mounted) return;
      setState(() {
        _webGuidance = (
          section: section,
          source: source,
          targetName: item.name,
          statusMessage: null,
        );
      });
    } catch (error) {
      if (mounted) {
        message(context, sanitizeCloudActionError(error));
      }
    }
  }

  Future<void> _syncCloudWebsite(
    CloudLibrary cloud,
    CloudSection section,
    CloudSource source,
  ) async {
    if (!source.web || cloud.isAutomaticQq(source)) return;
    final mergedPlaylists =
        section == CloudSection.playlists &&
        !_selectedSources.containsKey(section);
    try {
      await cloud.accounts.syncWebsite(source.account);
      if (!mounted) return;
      final snapshot = cloud.accounts.webSnapshot(source.account);
      final platformName = cloud.accounts
          .state(source.account)
          .capabilities
          .name;
      if (snapshot != null && snapshot.state == 'signedIn') {
        if (section == CloudSection.favorites && !snapshot.showsFavorites) {
          final hint = tr(
            context,
            '「$platformName」官网页已登录，但当前页不是「我喜欢的」曲目列表；请在官网切换到喜欢列表后再点击「手动同步当前页」。',
            'Open Favorites on the $platformName website, then sync the current page.',
          );
          setState(() {
            _webGuidance = (
              section: section,
              source: source,
              targetName: _webGuidance?.targetName ?? platformName,
              statusMessage: hint,
            );
          });
          message(
            context,
            tr(
              context,
              '官网页已登录，请切换到喜欢列表后再同步',
              'Open Favorites on the website and sync again.',
            ),
          );
          return;
        }
        setState(() {
          if (_webGuidance?.source == source) {
            _webGuidance = null;
          }
          if (section == CloudSection.favorites) {
            _favoritesPreferLocal = false;
            _selectedFavoriteSource = source;
          } else {
            _playlistMode = PlaylistViewMode.cloudPlaylists;
            if (!mergedPlaylists) {
              _selectedSources[CloudSection.playlists] = source;
            }
          }
        });
        return;
      }

      final String nonSignedInDetail;
      if (snapshot?.state == 'signedOut') {
        nonSignedInDetail = tr(
          context,
          '「$platformName」官方隔离窗口尚未登录，请在官网完成登录后再点击「手动同步当前页」。',
          'Sign in to $platformName in the isolated window, then sync the current page.',
        );
      } else if (snapshot?.state == 'loading') {
        nonSignedInDetail = tr(
          context,
          '「$platformName」官网页仍在加载中，请待页面完整显示后再点击「手动同步当前页」。',
          'Wait for $platformName to finish loading, then sync the current page.',
        );
      } else {
        final rawMsg = snapshot?.message.trim();
        nonSignedInDetail = (rawMsg != null && rawMsg.isNotEmpty)
            ? tr(
                context,
                '「$platformName」暂未同步到登录曲库（$rawMsg），请在官网确认页面后重试手动同步。',
                'Could not sync $platformName ($rawMsg). Check the website and try again.',
              )
            : tr(
                context,
                '「$platformName」当前官网页未检测到可同步的登录内容，请在官网确认页面后点击「手动同步当前页」。',
                'No library found on this $platformName page. Check the website and sync again.',
              );
      }
      setState(() {
        _webGuidance = (
          section: section,
          source: source,
          targetName: _webGuidance?.targetName ?? platformName,
          statusMessage: nonSignedInDetail,
        );
      });
      message(
        context,
        snapshot?.state == 'signedOut'
            ? tr(
                context,
                '官网页尚未登录，请先在隔离窗口完成登录',
                'Sign in in the isolated window first',
              )
            : tr(context, '当前官网页暂未同步到登录曲库', 'Could not sync this page'),
      );
    } catch (error) {
      if (mounted) {
        message(context, sanitizeCloudActionError(error));
      }
    }
  }

  Future<void> _handlePlayNext(LibraryTrack track) async {
    final handler = widget.onPlayNext;
    if (handler == null) return;
    await guard(context, () async {
      await handler(track);
      if (mounted) {
        message(
          context,
          tr(
            context,
            '已加入下一首播放 · ${track.title}',
            'Playing next · ${track.title}',
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      widget.store,
      widget.deck,
      if (widget.cloudLibrary != null) widget.cloudLibrary!,
      if (widget.cloudLibrary != null) widget.cloudLibrary!.accounts,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final content = switch (widget.section) {
          CollectionSection.favorites => _buildFavorites(context),
          CollectionSection.playlists => _buildPlaylists(context),
          CollectionSection.albums => _buildAlbums(context),
          CollectionSection.artists => _buildArtists(context),
          CollectionSection.history => _buildHistory(context),
        };
        final issues = widget.cloudLibrary?.accounts.connectionIssues;
        final warn =
            issues != null &&
            issues.isNotEmpty &&
            (widget.section == CollectionSection.playlists ||
                widget.section == CollectionSection.favorites);
        if (widget.topBar == null && !warn) return content;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?widget.topBar,
            if (warn)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  issues.entries
                      .map((e) => connectionIssueText(context, e))
                      .join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.palette.accentInk,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            SizedBox(height: widget.lowHeight ? 6 : 10),
            Expanded(child: content),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Favorites
  // ---------------------------------------------------------------------------
  Future<void> _playChosen(
    List<MusicRow> rows, {
    bool repeatAll = false,
    bool Function()? listValid,
  }) async {
    final selected = PlaylistSession(
      widget.store,
      rows,
      cloud: widget.cloudLibrary,
      playback: widget.cloudPlayback,
      listValid: listValid,
    );
    final versions = widget.store.versions;
    final snapshot = widget.deck.tracks;
    final cursor = widget.deck.index;
    widget.onStarting?.call();
    try {
      await selected.check(targetsOnly: true);
      if (!mounted ||
          !selected.active ||
          !identical(versions, widget.store.versions) ||
          !identical(widget.deck.tracks, snapshot) ||
          widget.deck.index != cursor) {
        return;
      }
      final chosen = selected.ordinary();
      final first = chosen.indexWhere(
        (r) => _canQueue(r, widget.cloudPlayback),
      );
      if (first < 0) {
        message(
          context,
          tr(
            context,
            '没有可播放的版本，请先检查歌单',
            'No playable versions. Check this list first.',
          ),
        );
        return;
      }
      if (chosen.every((r) => r is LocalMusicRow) && !repeatAll) {
        await _playEntireList(
          chosen.whereType<LocalMusicRow>().map((r) => r.track).toList(),
          first,
        );
        return;
      }
      await _playRows(
        context,
        chosen,
        first,
        deck: widget.deck,
        playback: widget.cloudPlayback,
        onPlayTracks: _playEntireList,
        repeatAll: repeatAll,
        pickedTrack: false,
      );
    } finally {
      selected.close();
    }
  }

  Widget? _playAllRows(
    List<MusicRow> rows, {
    bool repeatAll = false,
    List<MusicRow> Function()? savedRows,
    bool Function()? listValid,
  }) {
    final playable = widget.store.missingFavorites == 0 || savedRows == null
        ? rows
        : rows
              .where((r) => r is! LocalMusicRow || widget.store.indexed(r.key))
              .toList();
    final first = playable.indexWhere(
      (row) => _canQueue(row, widget.cloudPlayback),
    );
    if (savedRows != null &&
        widget.store.versions.isNotEmpty &&
        (first >= 0 ||
            rows.whereType<LocalMusicRow>().any(
              (r) =>
                  widget.store.versions[savedRowId(r, (_) => null)]?.separate ==
                  false,
            ))) {
      return _PlayAllButton(
        compact: !widget.wide,
        onPressed: () => guard(
          context,
          () => _playChosen(
            savedRows(),
            repeatAll: repeatAll,
            listValid: listValid,
          ),
        ),
      );
    }
    if (first < 0) return null;
    return _PlayAllButton(
      compact: !widget.wide,
      onPressed: () => guard(
        context,
        () => _playRows(
          context,
          playable,
          first,
          deck: widget.deck,
          playback: widget.cloudPlayback,
          onPlayTracks: _playEntireList,
          repeatAll: repeatAll,
          pickedTrack: false,
        ),
      ),
    );
  }

  Widget _buildFavorites(BuildContext context) {
    const section = CloudSection.favorites;
    final cloud = widget.cloudLibrary;
    final sources = cloud?.sources(section) ?? const <CloudSource>[];
    final selected = _selectedFavoriteSource;
    final all = !_favoritesPreferLocal && selected == null;
    final favorites = widget.store.favorites;
    final bookmarks = widget.store.bookmarks;
    final pending = _activeWebGuidanceFor(cloud, section);
    final compact = !widget.wide || widget.lowHeight;
    final pages = <CloudSource, CloudPage>{};
    if (cloud != null && !_favoritesPreferLocal) {
      for (final source in sources) {
        if (selected != null && source != selected) continue;
        _ensureCloudLoaded(cloud, section, source);
        pages[source] = cloud.page(section, source);
      }
    }
    final manual = pages.keys
        .where((s) => s.web && !cloud!.isAutomaticQq(s))
        .toList();
    final automatic = pages.keys.where((s) => !manual.contains(s)).toList();
    final loading = pages.values.any(
      (page) => page.loading || (!page.loaded && page.error == null),
    );
    final more = pages.values.any((page) => page.hasMore);
    final errors = pages.keys.where((s) => pages[s]!.error != null).toList();
    final query = _filter.trim().toLowerCase();
    final rows = <MusicRow>[
      for (final entry in pages.entries)
        for (final item in entry.value.items) CloudMusicRow(entry.key, item),
      if (selected == null && widget.store.missingFavorites > 0)
        ...widget.store.inspectionRows()
      else if (selected == null)
        for (final track in favorites) LocalMusicRow(track),
    ];
    if (selected == null) {
      final seen = rows.map((r) => r.key).toSet();
      rows.addAll(bookmarks.where((r) => seen.add(r.key)));
    }
    final hasTracks = rows.isNotEmpty;
    if (query.isNotEmpty) {
      rows.removeWhere(
        (row) =>
            !row.title.toLowerCase().contains(query) &&
            !row.artist.toLowerCase().contains(query) &&
            !(row is LocalMusicRow &&
                row.track.album.toLowerCase().contains(query)),
      );
    }
    final missing = selected != null
        ? 0
        : query.isEmpty
        ? widget.store.missingFavorites
        : rows
              .whereType<LocalMusicRow>()
              .where((r) => !widget.store.indexed(r.key))
              .length;
    List<MusicRow> savedRows() => rows;
    final watched = [
      for (final source in pages.keys) cloud!.watchPage(section, source),
    ];
    bool listValid() => watched.every((valid) => valid());
    void select(CloudSource? source, {bool local = false}) => setState(() {
      _favoritesPreferLocal = local;
      _selectedFavoriteSource = source;
      _webGuidance = null;
    });

    final singleEmpty = !hasTracks && pages.length == 1 && manual.isEmpty;
    Widget body;
    if (rows.isNotEmpty) {
      body = UnifiedTrackList(
        rows: rows,
        deck: widget.deck,
        store: widget.store,
        wide: widget.wide,
        cloudPlayback: widget.cloudPlayback,
        cloudLibrary: cloud,
        repeatAll: true,
        favoritesList: true,
        loadOriginalCovers: widget.loadOriginalCovers,
        listKey: ValueKey(
          selected == null
              ? 'favorites_list'
              : 'cloud-fav-${selected.platform.name}-${selected.web ? "web" : "api"}',
        ),
        onPlayTracks: widget.onPlayTracks,
        onPlayNext: widget.onPlayNext,
        onOpenWeb: cloud == null
            ? null
            : (row) => unawaited(
                _openCloudWebItem(cloud, section, row.source, row.item),
              ),
      );
    } else if (singleEmpty && cloud != null) {
      final source = pages.keys.single;
      body = CloudTracksView(
        section: section,
        source: source,
        page: pages[source]!,
        wide: widget.wide,
        busy: source.state(cloud.accounts)?.busy ?? false,
        isAutomaticQq: cloud.isAutomaticQq(source),
        emptyTitle: tr(context, '该账号暂无已喜欢歌曲', 'No favorites on this account'),
        emptyCaption: tr(
          context,
          '在音乐平台喜欢歌曲后，刷新这里就能看到。',
          'Like a song on the service, then refresh here.',
        ),
        onRefresh: () =>
            unawaited(cloud.loadAll(section, source, refresh: true)),
        onRetry: () => unawaited(cloud.loadAll(section, source)),
      );
    } else if (loading || errors.isNotEmpty) {
      body = loading
          ? Center(child: Text(tr(context, '正在读取账号曲目…', 'Loading tracks…')))
          : const SizedBox.shrink();
    } else if (query.isNotEmpty) {
      body = Center(child: Text(tr(context, '没有匹配的歌曲', 'No matching songs')));
    } else if (manual.length == 1 && pages.length == 1) {
      body = _CollectionEmptyCard(
        icon: Icons.language_rounded,
        title: tr(context, '当前官网页暂未同步到喜欢歌曲', 'Favorites have not synced yet'),
        caption: tr(
          context,
          '在官网打开喜欢列表后，点击同步图标。',
          'Open Favorites on the website and click Sync.',
        ),
      );
    } else {
      body = _CollectionEmptyCard(
        icon: Icons.favorite_border_rounded,
        title: tr(context, '还没有收藏的歌曲', 'No favorites yet'),
        caption: tr(
          context,
          '点击歌曲旁的红心即可收藏',
          'Click the heart next to a song to save it',
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          headerBuilder: widget.headerBuilder,
          title: tr(context, '我喜欢的', 'Favorites'),
          countLabel: rows.isEmpty
              ? null
              : tr(
                  context,
                  '${rows.length}${more ? "+" : ""} 首',
                  '${rows.length}${more ? "+" : ""} tracks',
                ),
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          actions: [
            if (automatic.isNotEmpty)
              CollectionRefreshButton(
                key: ValueKey(
                  'cloud-refresh-favorites-${automatic.length == 1 ? automatic.single.platform.name : "all"}',
                ),
                loading: loading,
                onRefresh: () {
                  for (final source in automatic) {
                    CloudPlaylistArt.retryMissing(source.platform);
                    unawaited(cloud!.loadAll(section, source, refresh: true));
                  }
                },
              ),
            if (rows.isNotEmpty)
              PlaylistActions(
                key: ValueKey((
                  'favorite-tools',
                  selected,
                  _favoritesPreferLocal,
                  query,
                )),
                store: widget.store,
                cloud: cloud,
                playback: widget.cloudPlayback,
                onStarting: widget.onStarting,
                label: query.isNotEmpty
                    ? tr(context, '筛选结果', 'Filtered favorites')
                    : selected != null
                    ? cloud!.label(selected)
                    : _favoritesPreferLocal
                    ? tr(context, '本机收藏', 'Local favorites')
                    : tr(context, '我喜欢的', 'Favorites'),
                favorites: true,
                missing: missing,
                compact: compact,
                complete: !loading && !more && errors.isEmpty,
                items: savedRows,
                listValid: listValid,
              ),
            if (!loading &&
                ((!more && errors.isEmpty) ||
                    pages.length > 1 ||
                    (selected == null &&
                        (favorites.isNotEmpty || bookmarks.isNotEmpty))))
              ?_playAllRows(
                rows,
                repeatAll: true,
                savedRows: savedRows,
                listValid: listValid,
              ),
          ],
        ),
        SizedBox(height: widget.lowHeight ? 6 : 10),
        if (sources.isNotEmpty || hasTracks || _filter.isNotEmpty) ...[
          Row(
            children: [
              if (cloud != null && sources.isNotEmpty) ...[
                Expanded(
                  child: CloudSourceBar(
                    cloudLibrary: cloud,
                    section: section,
                    sources: sources,
                    selectedSource: selected,
                    allSelected: all,
                    showLocalPill: true,
                    localCount: favorites.length + bookmarks.length,
                    compact: compact,
                    onSelectAll: () => select(null),
                    onSelectCloud: select,
                    onSelectLocal: () => select(null, local: true),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (hasTracks || _filter.isNotEmpty)
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _InlineFilterField(
                      controller: _filterController,
                      hint: tr(context, '筛选喜欢的歌曲', 'Filter favorites'),
                      onChanged: (value) => setState(() => _filter = value),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: widget.lowHeight ? 6 : 10),
        ],
        if (manual.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final source in manual)
                  CloudContextStrip(
                    cloudLibrary: cloud!,
                    section: section,
                    source: source,
                    page: pages[source]!,
                    busy: source.state(cloud.accounts)?.busy ?? false,
                    onSyncWebsite: () =>
                        unawaited(_syncCloudWebsite(cloud, section, source)),
                  ),
              ],
            ),
          ),
        if (pending != null && cloud != null)
          CloudWebGuidanceBanner(
            targetName: pending.targetName,
            platformName: cloud.accounts
                .state(pending.source.account)
                .capabilities
                .name,
            statusMessage: pending.statusMessage,
            busy: cloud.accounts.state(pending.source.account).busy,
            compact: compact,
            onSync: () =>
                unawaited(_syncCloudWebsite(cloud, section, pending.source)),
            onDismiss: () => setState(() => _webGuidance = null),
          ),
        if (!singleEmpty && errors.isNotEmpty && cloud != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 96),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final source in errors)
                    CloudInlineErrorBar(
                      message:
                          '${source.title(cloud.accounts)} · ${pages[source]!.error}',
                      busy: false,
                      onRetry: () => unawaited(cloud.loadAll(section, source)),
                    ),
                ],
              ),
            ),
          ),
        Expanded(child: body),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Playlists (Overview + Detail, Cloud + Recommendations + Local)
  // ---------------------------------------------------------------------------
  PlaylistOrder _displayOrder(String group, List<String> ids) => PlaylistOrder(
    group,
    widget.store.displayOrder(group),
    (from, to) => guard(
      context,
      () => widget.store.moveDisplayItem(group, ids, from, to),
    ),
  );

  Widget _buildPlaylists(BuildContext context) {
    final playlists = widget.store.playlists;
    final cloud = widget.cloudLibrary;
    final plSources =
        cloud?.sources(CloudSection.playlists) ?? const <CloudSource>[];
    final recSources =
        cloud?.sources(CloudSection.recommendations) ?? const <CloudSource>[];
    final dailySources =
        cloud?.sources(CloudSection.daily) ?? const <CloudSource>[];
    final pendingGuidance = _activeWebGuidanceFor(
      cloud,
      CloudSection.playlists,
    );

    final selected = playlists
        .where((pl) => pl.id == _selectedPlaylistId)
        .firstOrNull;
    if (selected != null) return _buildPlaylistDetail(context, selected);

    final compact = !widget.wide || widget.lowHeight;
    final guidanceBanner = pendingGuidance == null || cloud == null
        ? null
        : CloudWebGuidanceBanner(
            targetName: pendingGuidance.targetName,
            platformName: cloud.accounts
                .state(pendingGuidance.source.account)
                .capabilities
                .name,
            statusMessage: pendingGuidance.statusMessage,
            busy: cloud.accounts.state(pendingGuidance.source.account).busy,
            compact: compact,
            onSync: () => unawaited(
              _syncCloudWebsite(
                cloud,
                CloudSection.playlists,
                pendingGuidance.source,
              ),
            ),
            onDismiss: () => setState(() => _webGuidance = null),
          );

    if (cloud == null ||
        (plSources.isEmpty && recSources.isEmpty && dailySources.isEmpty)) {
      return _buildPlaylistsOverview(
        context,
        playlists,
        webGuidanceBanner: guidanceBanner,
      );
    }

    // Active cloud playlist / recommendation detail view
    if (_selectedCloudPlaylist case final detail?) {
      if (_isCloudDetailValid(cloud, detail)) {
        _ensureCloudLoaded(
          cloud,
          detail.section,
          detail.source,
          playlistId: detail.item.id,
        );
        final detailPage = cloud.page(
          detail.section,
          detail.source,
          playlistId: detail.item.id,
        );
        final busy = detail.source.state(cloud.accounts)?.busy ?? false;
        final playsInApp =
            widget.cloudPlayback?.canPlay(detail.source) ?? false;
        final onPlay = _playAction(cloud, detail.source, detailPage);
        List<MusicRow> cloudRows() => [
          for (final item in detailPage.items)
            CloudMusicRow(detail.source, item),
        ];
        final ready =
            detailPage.loaded &&
            !detailPage.loading &&
            !detailPage.hasMore &&
            detailPage.error == null;
        final listValid = cloud.watchPage(
          detail.section,
          detail.source,
          playlistId: detail.item.id,
        );
        return CloudPlaylistDetailView(
          headerBuilder: widget.headerBuilder,
          cloudLibrary: cloud,
          section: detail.section,
          source: detail.source,
          playlist: detail.item,
          page: detailPage,
          personalized: detail.personalized,
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          busy: busy && !playsInApp,
          loadOriginalCovers: widget.loadOriginalCovers,
          onBack: () => setState(() => _selectedCloudPlaylist = null),
          onRefresh: () => unawaited(
            cloud.loadAll(
              detail.section,
              detail.source,
              playlistId: detail.item.id,
              refresh: true,
            ),
          ),
          onRetry: () => unawaited(
            cloud.loadAll(
              detail.section,
              detail.source,
              playlistId: detail.item.id,
            ),
          ),
          bufferingId: _bufferingId(detail.source),
          playingId: _playingTrackId(detail.source),
          onPlayTrack: onPlay,
          listTools: playsInApp && detailPage.items.isNotEmpty
              ? PlaylistActions(
                  key: ValueKey(('cloud-tools', detail.source, detail.item.id)),
                  store: widget.store,
                  cloud: cloud,
                  playback: widget.cloudPlayback,
                  label: detail.item.name,
                  complete: ready,
                  compact: compact,
                  items: cloudRows,
                  onStarting: widget.onStarting,
                  detail: true,
                  listValid: listValid,
                )
              : null,
          playAllButton: playsInApp
              ? widget.store.versions.isNotEmpty &&
                        ready &&
                        detailPage.items.isNotEmpty
                    ? _PlayAllButton(
                        compact: !widget.wide,
                        onPressed: () => guard(
                          context,
                          () => _playChosen(cloudRows(), listValid: listValid),
                        ),
                      )
                    : _cloudPlayAll(
                        detailPage,
                        _playAction(
                          cloud,
                          detail.source,
                          detailPage,
                          pickedTrack: false,
                        ),
                      )
              : null,
        );
      }
    }

    final available = {
      if (plSources.isNotEmpty) PlaylistViewMode.cloudPlaylists: plSources,
      if (dailySources.isNotEmpty) PlaylistViewMode.daily: dailySources,
      if (recSources.isNotEmpty) PlaylistViewMode.recommendations: recSources,
      PlaylistViewMode.local: const <CloudSource>[],
    };
    final tabOrder = _displayOrder('playlist-tabs', [
      for (final mode in available.keys) mode.name,
    ]);
    // Overlay changes on the user's saved order. Never persist visibility.
    final byId = {
      for (final mode in tabOrder.apply(available.keys, (mode) => mode.name))
        mode.extensionId: mode,
    };
    final visible = PluginFeatures.of(context)
        .compose('playlistTabs', byId.keys);
    final modes = [
      if (visible.isEmpty) PlaylistViewMode.local,
      for (final entry in visible) byId[entry.id]!,
    ];
    final effectiveMode = modes.contains(_playlistMode)
        ? _playlistMode!
        : modes.first;
    final modeBar = PlaylistViewModeBar(
      mode: effectiveMode,
      modes: modes,
      order: tabOrder,
      localCount: playlists.length,
      compact: compact,
      onSelect: (nextMode) => setState(() {
        _playlistMode = nextMode;
        _selectedPlaylistId = null;
        _selectedCloudPlaylist = null;
        _webGuidance = null;
        final nextSection = nextMode.section;
        if (nextSection == null) {
          _resetCoverSession();
        } else if (nextSection == CloudSection.playlists) {
          _selectedSources.remove(nextSection);
        }
      }),
    );

    if (effectiveMode == PlaylistViewMode.local) {
      return _buildPlaylistsOverview(
        context,
        playlists,
        modeBar: modeBar,
        webGuidanceBanner: guidanceBanner,
      );
    }

    final section = effectiveMode.section!;
    final isDaily = section == CloudSection.daily;
    final personal = section == CloudSection.playlists;
    final sources = available[effectiveMode]!;
    final stored = _selectedSources[section];
    final active = sources.contains(stored) ? stored : null;
    final all = active == null;
    final pages = <CloudSource, CloudPage>{};
    for (final source in sources) {
      if (active != null && active != source) continue;
      _ensureCloudLoaded(cloud, section, source);
      pages[source] = cloud.page(section, source);
    }
    final localCount = personal && all ? playlists.length : 0;
    final localIds = [
      for (final list in playlists.take(localCount)) 'local:${list.id}',
    ];
    final identities = {
      for (final source in pages.keys)
        source: source.web
            ? (cloud.accounts.webSnapshot(source.account)?.historyAccountKey ??
                  cloud.accounts.webSnapshot(source.account)?.name)
            : source.state(cloud.accounts)?.profile?.id,
    };
    final hashedItems = <(CloudSource, String), String>{};
    String itemKey(CloudSource source, AccountItem item) =>
        hashedItems.putIfAbsent(
          (source, item.id),
          () => sha256
              .convert(
                utf8.encode(
                  jsonEncode([
                    source.platform.name,
                    source.web,
                    identities[source],
                    item.id,
                  ]),
                ),
              )
              .toString(),
        );
    final visibleIds = <String>[];
    for (var i = 0; ; i++) {
      final before = visibleIds.length;
      for (final entry in pages.entries) {
        if (i < entry.value.items.length) {
          visibleIds.add(itemKey(entry.key, entry.value.items[i]));
        }
      }
      if (i < localIds.length) visibleIds.add(localIds[i]);
      if (visibleIds.length == before) break;
    }
    final order = _displayOrder(
      'playlist-view:${section.name}:${active?.platform.name ?? "all"}:${active?.web ?? false}',
      visibleIds,
    );
    final partial = pages.values.any(
      (page) => page.hasMore || page.loading || !page.loaded,
    );

    void select(CloudSource? source) => setState(() {
      if (source == null) {
        _selectedSources.remove(section);
      } else {
        _selectedSources[section] = source;
      }
      _webGuidance = null;
    });

    void open(CloudSource source, AccountItem item) {
      if (source.web && !cloud.isAutomaticQq(source)) {
        unawaited(_openCloudWebItem(cloud, section, source, item));
        return;
      }
      final session = _sessionFor(cloud, source);
      setState(() {
        _selectedCloudPlaylist = (
          section: section,
          source: source,
          item: item,
          personalized: pages[source]!.personalized,
          accountId: session.accountId,
          webSnapshot: session.snapshot,
        );
      });
    }

    bool manual(CloudSource s) => s.web && !cloud.isAutomaticQq(s);
    void refresh(CloudSource s) =>
        unawaited(cloud.loadAll(section, s, refresh: true));
    void retry(CloudSource s) => unawaited(cloud.loadAll(section, s));
    void sync(CloudSource s) => unawaited(_syncCloudWebsite(cloud, section, s));

    final Widget body;
    final Widget contextStrip;
    Widget? playAll;
    if (pages.length == 1 && localCount == 0) {
      // Keep the single account empty/error states and website track preview.
      final source = pages.keys.single;
      final sourcePage = pages[source]!;
      final page = sourcePage.withItems(
        order.apply(sourcePage.items, (item) => itemKey(source, item)),
      );
      final busy = source.state(cloud.accounts)?.busy ?? false;
      final isManual = manual(source);
      contextStrip = CloudContextStrip(
        cloudLibrary: cloud,
        section: section,
        source: source,
        page: page,
        busy: busy,
        onRefresh: isManual ? null : () => refresh(source),
        onSyncWebsite: isManual ? () => sync(source) : null,
      );
      if (isDaily) {
        final playsInApp = widget.cloudPlayback?.canPlay(source) ?? false;
        final onPlay = _playAction(cloud, source, page);
        if (playsInApp) {
          playAll = _cloudPlayAll(
            page,
            _playAction(cloud, source, page, pickedTrack: false),
          );
        }
        body = CloudTracksView(
          listKey: ValueKey(
            'cloud-daily-${source.platform.name}-${source.web ? 'web' : 'api'}',
          ),
          section: section,
          source: source,
          page: page,
          wide: widget.wide,
          busy: busy && !playsInApp,
          isAutomaticQq: cloud.isAutomaticQq(source),
          loadOriginalCovers: widget.loadOriginalCovers,
          emptyTitle: tr(context, '今天还没有推荐歌曲', 'No recommendations yet today'),
          emptyCaption: tr(
            context,
            '稍后刷新，查看平台为你推荐的歌曲。',
            'Refresh later to see new recommendations.',
          ),
          onRefresh: () => refresh(source),
          onRetry: () => retry(source),
          bufferingId: _bufferingId(source),
          playingId: _playingTrackId(source),
          onPlayTrack: onPlay,
          order: order,
          orderId: (item) => itemKey(source, item),
        );
      } else {
        body = CloudPlaylistsView(
          section: section,
          source: source,
          page: page,
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          busy: isManual && busy,
          isAutomaticQq: cloud.isAutomaticQq(source),
          loadOriginalCovers: widget.loadOriginalCovers,
          webSnapshotTracks: isManual
              ? cloud.accounts.webSnapshot(source.account)?.tracks ?? const []
              : const [],
          onRefresh: () => refresh(source),
          onRetry: () => retry(source),
          onOpenPlaylist: (item) => open(source, item),
          order: order,
          itemKey: itemKey,
          onSyncWebsite: isManual ? () => sync(source) : null,
          onOpenWebTrack: isManual ? (track) => open(source, track) : null,
        );
      }
    } else {
      final automatic = pages.keys.where((s) => !manual(s));
      contextStrip = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (automatic.isNotEmpty)
            CollectionRefreshButton(
              key: ValueKey('cloud-refresh-${section.name}-all'),
              loading: automatic.any((source) => pages[source]!.loading),
              onRefresh: () {
                for (final source in automatic) {
                  CloudPlaylistArt.retryMissing(source.platform);
                  refresh(source);
                }
              },
            ),
        ],
      );
      if (isDaily) {
        final rows = order.apply<CloudMusicRow>([
          for (final (:source, :item) in interleavedCloudItems(pages))
            CloudMusicRow(source, item),
        ], (row) => itemKey(row.source, row.item));
        final loading = pages.values.any(
          (page) => page.loading || (!page.loaded && page.error == null),
        );
        final failed = pages.values.any((page) => page.error != null);
        if (!loading) playAll = _playAllRows(rows);
        body = Column(
          children: [
            CloudSourceErrors(pages: pages, label: cloud.label, onRetry: retry),
            if (loading && rows.isNotEmpty)
              InlineBusyIndicator(
                label: tr(context, '正在载入每日推荐', 'Loading daily picks'),
              ),
            if (rows.isNotEmpty)
              Expanded(
                child: UnifiedTrackList(
                  rows: rows,
                  deck: widget.deck,
                  store: widget.store,
                  wide: widget.wide,
                  cloudPlayback: widget.cloudPlayback,
                  cloudLibrary: cloud,
                  loadOriginalCovers: widget.loadOriginalCovers,
                  listKey: const PageStorageKey('cloud-daily-all'),
                  playLast: true,
                  order: order,
                  orderId: (row) => switch (row) {
                    CloudMusicRow(:final source, :final item) => itemKey(
                      source,
                      item,
                    ),
                    LocalMusicRow() => row.key,
                  },
                ),
              )
            else if (loading)
              Expanded(
                child: Center(
                  child: Text(tr(context, '正在读取每日推荐…', 'Loading daily picks…')),
                ),
              )
            else if (!failed)
              Expanded(
                child: Center(
                  child: Text(
                    tr(context, '今天还没有推荐歌曲', 'No recommendations yet today'),
                  ),
                ),
              ),
          ],
        );
      } else if (personal) {
        body = MergedPlaylistsView(
          pages: pages,
          cloudLibrary: cloud,
          wide: widget.wide,
          loadOriginalCovers: widget.loadOriginalCovers,
          lowHeight: widget.lowHeight,
          localIds: localIds,
          localBuilder: (context, index) => order.tile(
            localIds[index],
            playlists[index].name,
            _localPlaylistTile(context, playlists, index, reorderable: false),
          ),
          order: order,
          itemKey: itemKey,
          onOpen: open,
          onRetry: retry,
        );
      } else {
        body = CloudRecommendationGrid(
          pages: pages,
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          loadOriginalCovers: widget.loadOriginalCovers,
          label: cloud.label,
          onRetry: retry,
          onOpen: open,
          order: order,
          itemKey: itemKey,
        );
      }
    }
    final sourceBar = CloudSourceBar(
      cloudLibrary: cloud,
      section: section,
      sources: sources,
      selectedSource: active,
      allSelected: all,
      compact: compact,
      onSelectAll: personal || sources.length > 1 ? () => select(null) : null,
      onSelectCloud: select,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          headerBuilder: widget.headerBuilder,
          title: isDaily
              ? tr(context, '每日推荐', 'Daily picks')
              : tr(context, '歌单', 'Playlists'),
          countLabel: visibleIds.isEmpty
              ? null
              : tr(
                  context,
                  '${partial ? "已载入 " : ""}${visibleIds.length} ${isDaily ? "首" : "个"}',
                  '${partial ? "Loaded " : ""}${visibleIds.length} ${isDaily ? "tracks" : "playlists"}',
                ),
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          actions: [
            if (personal && all) _createPlaylistButton(context),
            ?widget.senseButton,
            ?playAll,
          ],
        ),
        SizedBox(height: widget.lowHeight ? 6 : 10),
        LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth < (compact ? 680 : 760)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  modeBar,
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(child: sourceBar),
                      contextStrip,
                    ],
                  ),
                ],
              );
            }
            return Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(flex: 3, child: modeBar),
                      const SizedBox(width: 10),
                      Flexible(flex: 2, child: sourceBar),
                    ],
                  ),
                ),
                contextStrip,
              ],
            );
          },
        ),
        if (guidanceBanner != null) ...[
          SizedBox(height: widget.lowHeight ? 5 : 8),
          guidanceBanner,
        ],
        SizedBox(height: widget.lowHeight ? 6 : 10),
        Expanded(child: body),
      ],
    );
  }

  Widget _createPlaylistButton(BuildContext context) => TactilePress(
    pressedScale: 0.96,
    child: FilledButton.icon(
      style: actionButtonStyle,
      onPressed: () => showCreatePlaylistDialog(context, widget.store),
      icon: const Icon(Icons.add_rounded, size: 18),
      label: Text(
        widget.wide
            ? tr(context, '新建歌单', 'New playlist')
            : tr(context, '新建', 'New'),
      ),
    ),
  );

  Widget _buildPlaylistsOverview(
    BuildContext context,
    List<LocalPlaylist> playlists, {
    Widget? webGuidanceBanner,
    Widget? modeBar,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          headerBuilder: widget.headerBuilder,
          title: tr(context, '歌单', 'Playlists'),
          countLabel: playlists.isEmpty
              ? null
              : tr(context, '${playlists.length} 个', '${playlists.length}'),
          subtitle: widget.wide && playlists.length > 1
              ? tr(context, '长按歌单可拖动排序', 'Hold and drag to reorder playlists')
              : null,
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          actions: [_createPlaylistButton(context), ?widget.senseButton],
        ),
        if (modeBar != null) ...[
          SizedBox(height: widget.lowHeight ? 6 : 10),
          modeBar,
        ],
        if (webGuidanceBanner != null) ...[
          SizedBox(height: widget.lowHeight ? 6 : 10),
          webGuidanceBanner,
        ],
        SizedBox(height: widget.lowHeight ? 8 : 14),
        Expanded(child: _buildLocalPlaylistsBody(context, playlists)),
      ],
    );
  }

  Widget _buildLocalPlaylistsBody(
    BuildContext context,
    List<LocalPlaylist> playlists,
  ) {
    if (playlists.isEmpty) {
      return _CollectionEmptyCard(
        icon: Icons.queue_music_rounded,
        title: tr(context, '还没有本地歌单', 'No local playlists yet'),
        caption: tr(
          context,
          '新建歌单来整理收藏，删除歌单不会影响原文件',
          'Create a playlist to organize your music. Deleting it keeps your files.',
        ),
      );
    }
    final order = PlaylistOrder('local-playlists', const [], (from, to) {
      guard(context, () => widget.store.moveLocalPlaylist(from, to));
    });
    return LayoutBuilder(
      builder: (context, box) => GridView.builder(
        key: const ValueKey('playlists_reorder_list'),
        padding: const EdgeInsets.only(bottom: 14),
        scrollCacheExtent: const ScrollCacheExtent.pixels(64),
        gridDelegate: playlistGrid(box, wide: widget.wide),
        itemCount: playlists.length,
        itemBuilder: (context, index) {
          final list = playlists[index];
          return order.tile(
            list.id,
            list.name,
            _localPlaylistTile(context, playlists, index),
          );
        },
      ),
    );
  }

  Widget _localPlaylistTile(
    BuildContext context,
    List<LocalPlaylist> playlists,
    int i, {
    bool reorderable = true,
  }) {
    final list = playlists[i];
    final duration = formatTotalDuration(list.tracks);
    void select(String choice) {
      switch (choice) {
        case 'play':
          guard(context, () => _playEntireList(list.tracks, 0));
        case 'rename':
          showRenamePlaylistDialog(context, widget.store, list);
        case 'up':
          guard(
            context,
            () => widget.store.moveLocalPlaylist(list.id, playlists[i - 1].id),
          );
        case 'down':
          guard(
            context,
            () => widget.store.moveLocalPlaylist(list.id, playlists[i + 1].id),
          );
        case 'delete':
          confirmDeletePlaylist(context, widget.store, list);
      }
    }

    final options = [
      if (list.tracks.isNotEmpty)
        ('play', tr(context, '播放全部', 'Play all'), Icons.play_arrow_rounded),
      ('rename', tr(context, '重命名', 'Rename'), Icons.edit_outlined),
      if (reorderable && i > 0)
        ('up', tr(context, '上移', 'Move up'), Icons.arrow_upward_rounded),
      if (reorderable && i < playlists.length - 1)
        ('down', tr(context, '下移', 'Move down'), Icons.arrow_downward_rounded),
      (
        'delete',
        tr(context, '删除歌单', 'Delete playlist'),
        Icons.delete_outline_rounded,
      ),
    ];
    return PlaylistCoverTile(
      key: ValueKey('pl_${list.id}'),
      title: list.name,
      subtitle: [
        tr(
          context,
          '${list.tracks.length} 首歌曲',
          '${list.tracks.length} tracks',
        ),
        if (duration.isNotEmpty) duration,
      ].join(' · '),
      onOpen: () => setState(() => _selectedPlaylistId = list.id),
      cover: (size, hovered) => PlaylistCollageArt(
        tracks: list.tracks,
        seed: list.id.hashCode,
        size: size,
        elevated: hovered,
      ),
      action: PlaybackPopover(
        label: tr(context, '歌单选项', 'Playlist options'),
        tooltip: true,
        icon: Icons.more_horiz_rounded,
        size: 32,
        width: 154,
        preferredHeight: 36.0 * options.length + 12,
        builder: (_, dismiss) => MusicMenuList(
          items: [
            for (final (choice, label, icon) in options)
              (
                label: label,
                icon: icon,
                selected: false,
                action: () {
                  dismiss();
                  select(choice);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _placeDetailHeader(Widget child) =>
      widget.headerBuilder?.call(child) ?? child;

  Widget _buildPlaylistDetail(BuildContext context, LocalPlaylist playlist) {
    final p = context.palette;
    final tracks = playlist.tracks;
    final dur = formatTotalDuration(tracks);
    final compactHeader = !widget.wide || widget.lowHeight;
    final missing = widget.store.missingIn(playlist);
    List<LocalMusicRow> savedRows() =>
        widget.store.inspectionRows(playlistId: playlist.id);
    final displayed = missing == 0
        ? tracks
        : savedRows().map((r) => r.track).toList();
    Future<void> move(int from, int to) =>
        widget.store.moveTrack(playlist.id, from, to, includeMissing: true);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _placeDetailHeader(
          _DetailBreadcrumbBar(
            backLabel: tr(context, '返回歌单', 'Back to playlists'),
            onBack: () => setState(() => _selectedPlaylistId = null),
            trailing: [
              Tooltip(
                message: tr(context, '重命名歌单', 'Rename playlist'),
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      showRenamePlaylistDialog(context, widget.store, playlist),
                  icon: Icon(Icons.edit_outlined, size: 19, color: p.muted),
                ),
              ),
              Tooltip(
                message: tr(context, '删除歌单', 'Delete playlist'),
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final deleted = await confirmDeletePlaylist(
                      context,
                      widget.store,
                      playlist,
                    );
                    if (deleted && mounted) {
                      setState(() => _selectedPlaylistId = null);
                    }
                  },
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 19,
                    color: p.danger,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: widget.lowHeight ? 6 : 10),
        _DetailHeroBanner(
          art: PlaylistCollageArt(
            tracks: tracks,
            seed: playlist.id.hashCode,
            size: compactHeader ? 62 : 104,
            elevated: true,
          ),
          eyebrow: tr(context, '本地歌单', 'Local playlist'),
          title: playlist.name,
          meta: [
            tr(
              context,
              '${displayed.length} 首歌曲',
              '${displayed.length} tracks',
            ),
            if (dur.isNotEmpty) dur,
          ].join('  ·  '),
          compact: compactHeader,
          actions: [
            if (tracks.isNotEmpty ||
                missing > 0 &&
                    widget.store.versions.isNotEmpty &&
                    savedRows().any(
                      (r) =>
                          widget
                              .store
                              .versions[savedRowId(r, (_) => null)]
                              ?.separate ==
                          false,
                    ))
              _PlayAllButton(
                compact: compactHeader,
                onPressed: () => guard(
                  context,
                  () => widget.store.versions.isEmpty
                      ? _playEntireList(tracks, 0)
                      : _playChosen(savedRows()),
                ),
              ),
            if (tracks.isNotEmpty || missing > 0)
              PlaylistActions(
                key: ValueKey(('local-tools', playlist.id)),
                store: widget.store,
                cloud: widget.cloudLibrary,
                playback: widget.cloudPlayback,
                label: playlist.name,
                items: savedRows,
                compact: compactHeader,
                onStarting: widget.onStarting,
                missing: missing,
              ),
            TactilePress(
              pressedScale: 0.96,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                onPressed: () => showAddTracksToPlaylistDialog(
                  context,
                  widget.store,
                  playlist,
                ),
                icon: Icon(Icons.add_rounded, size: 17, color: p.accent),
                label: Text(
                  tr(context, '添加歌曲', 'Add songs'),
                  style: TextStyle(fontSize: 13),
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: widget.lowHeight ? 8 : 12),
        if (widget.wide && displayed.isNotEmpty) ...[
          const TrackTableColumns(reorderable: true, removable: true),
          Divider(height: 1, thickness: 1, color: p.line),
          const SizedBox(height: 4),
        ],
        Expanded(
          child: displayed.isEmpty
              ? _CollectionEmptyCard(
                  icon: Icons.music_note_rounded,
                  title: tr(context, '歌单里还没有歌曲', 'This playlist is empty'),
                  caption: tr(
                    context,
                    '从本地曲库挑选歌曲加入「${playlist.name}」，支持拖动调整播放顺序',
                    'Add songs from your library to “${playlist.name}”. Drag to reorder.',
                  ),
                  action: TactilePress(
                    pressedScale: 0.96,
                    child: FilledButton.icon(
                      onPressed: () => showAddTracksToPlaylistDialog(
                        context,
                        widget.store,
                        playlist,
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(tr(context, '添加歌曲', 'Add songs')),
                    ),
                  ),
                )
              : ReorderableListView.builder(
                  key: ValueKey('pl_tracks_${playlist.id}'),
                  padding: const EdgeInsets.only(bottom: 12),
                  buildDefaultDragHandles: false,
                  prototypeItem: TrackRowPrototype(
                    key: const ValueKey('__pl_track_proto__'),
                    wide: widget.wide,
                  ),
                  proxyDecorator: (child, index, animation) =>
                      _dragProxyDecorator(context, child, animation),
                  itemCount: displayed.length,
                  onReorderItem: (oldIndex, newIndex) {
                    if (oldIndex == newIndex) return;
                    unawaited(guard(context, () => move(oldIndex, newIndex)));
                  },
                  itemBuilder: (context, i) {
                    final track = displayed[i];
                    if (!widget.store.indexed(track.path)) {
                      return _MissingTrack(
                        key: ValueKey(
                          'missing-pl-${playlist.id}-${track.path}',
                        ),
                        index: i,
                        track: track,
                        store: widget.store,
                        playlist: playlist,
                        wide: widget.wide,
                        cloud: widget.cloudLibrary,
                        playback: widget.cloudPlayback,
                      );
                    }
                    final active = track.path == widget.deck.current?.path;
                    return CollectionTrackRow(
                      key: ValueKey('pl_${playlist.id}_${track.path}'),
                      index: i,
                      dragIndex: i,
                      track: track,
                      wide: widget.wide,
                      active: active,
                      playing: active && widget.deck.playing,
                      position: widget.deck.position,
                      onTogglePlayback: () =>
                          guard(context, widget.deck.toggle),
                      favorite: widget.store.isFavorite(track),
                      onTap: () => guard(
                        context,
                        () => widget.onPlayTracks(
                          tracks,
                          missing == 0 ? i : tracks.indexOf(track),
                        ),
                      ),
                      onToggleFavorite: () => guard(
                        context,
                        () => widget.store.toggleFavorite(track),
                      ),
                      onPlayNext: widget.onPlayNext == null
                          ? null
                          : () => _handlePlayNext(track),
                      onAddToPlaylist: () =>
                          showAddToPlaylistDialog(context, widget.store, track),
                      onMoveUp: i > 0
                          ? () => guard(context, () => move(i, i - 1))
                          : null,
                      onMoveDown: i < displayed.length - 1
                          ? () => guard(context, () => move(i, i + 1))
                          : null,
                      removeLabel: tr(context, '从歌单移除', 'Remove from playlist'),
                      removeTooltip: tr(
                        context,
                        '从歌单移除',
                        'Remove from playlist',
                      ),
                      onRemove: () => guard(
                        context,
                        () =>
                            widget.store.removeFromPlaylist(playlist.id, track),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Albums (Grid Overview + Detail)
  // ---------------------------------------------------------------------------
  Widget _buildAlbums(BuildContext context) {
    final albums = widget.store.albums;
    if (_selectedAlbumKey != null && albums.containsKey(_selectedAlbumKey)) {
      return _buildAlbumDetail(
        context,
        _selectedAlbumKey!,
        albums[_selectedAlbumKey!]!,
      );
    }

    final q = _filter.trim().toLowerCase();
    final entries = albums.entries.where((entry) {
      if (q.isEmpty) return true;
      final title = albumDisplayName(entry.value).toLowerCase();
      final artist = albumArtistName(entry.value).toLowerCase();
      return title.contains(q) || artist.contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          headerBuilder: widget.headerBuilder,
          title: tr(context, '专辑', 'Albums'),
          countLabel: albums.isEmpty
              ? null
              : tr(context, '${albums.length} 张', '${albums.length}'),
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          actions: [
            if (widget.wide && albums.length > 6)
              _InlineFilterField(
                controller: _filterController,
                hint: tr(context, '筛选专辑或歌手', 'Filter by album or artist'),
                onChanged: (v) => setState(() => _filter = v),
              ),
          ],
        ),
        SizedBox(height: widget.lowHeight ? 8 : 14),
        Expanded(
          child: albums.isEmpty
              ? _CollectionEmptyCard(
                  icon: Icons.album_outlined,
                  title: tr(context, '曲库中还没有专辑', 'No albums in your library'),
                  caption: tr(
                    context,
                    '导入本地音乐后，将按专辑自动整理并优先展示真实内嵌封面',
                    'Import music to see albums and embedded artwork.',
                  ),
                )
              : entries.isEmpty
              ? _CollectionEmptyCard(
                  icon: Icons.search_off_rounded,
                  title: tr(context, '没有匹配的专辑', 'No matching albums'),
                  caption: tr(
                    context,
                    '试试更换专辑名或歌手关键词',
                    'Try a different album or artist',
                  ),
                )
              : GridView.builder(
                  key: const ValueKey('albums_grid'),
                  padding: const EdgeInsets.only(bottom: 16),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 196,
                    mainAxisSpacing: widget.lowHeight ? 12 : 16,
                    crossAxisSpacing: widget.lowHeight ? 12 : 16,
                    childAspectRatio: 0.77,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) {
                    final entry = entries[i];
                    return _LibraryGridTile(
                      title: albumDisplayName(entry.value),
                      subtitle: tr(
                        context,
                        '${albumArtistName(entry.value)} · ${entry.value.length} 首',
                        '${albumArtistName(entry.value)} · ${entry.value.length} tracks',
                      ),
                      key: ValueKey('alb_${entry.key}'),
                      tracks: entry.value,
                      onOpen: () =>
                          setState(() => _selectedAlbumKey = entry.key),
                      onPlay: () =>
                          guard(context, () => _playEntireList(entry.value, 0)),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildAlbumDetail(
    BuildContext context,
    String key,
    List<LibraryTrack> tracks,
  ) {
    final p = context.palette;
    final title = albumDisplayName(tracks);
    final artist = albumArtistName(tracks);
    final dur = formatTotalDuration(tracks);
    final compactHeader = !widget.wide || widget.lowHeight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _placeDetailHeader(
          _DetailBreadcrumbBar(
            backLabel: tr(context, '返回专辑', 'Back to albums'),
            onBack: () => setState(() => _selectedAlbumKey = null),
          ),
        ),
        SizedBox(height: widget.lowHeight ? 6 : 10),
        _DetailHeroBanner(
          art: RepresentativeArt(
            tracks: tracks,
            size: compactHeader ? 64 : 112,
            elevated: true,
          ),
          eyebrow: tr(context, '专辑', 'Albums'),
          title: title,
          meta: [
            artist,
            tr(context, '${tracks.length} 首歌曲', '${tracks.length} tracks'),
            if (dur.isNotEmpty) dur,
          ].join('  ·  '),
          compact: compactHeader,
          actions: [
            _PlayAllButton(
              compact: compactHeader,
              onPressed: () => guard(context, () => _playEntireList(tracks, 0)),
            ),
          ],
        ),
        SizedBox(height: widget.lowHeight ? 8 : 12),
        if (widget.wide) ...[
          const TrackTableColumns(),
          Divider(height: 1, thickness: 1, color: p.line),
          const SizedBox(height: 4),
        ],
        Expanded(
          child: ListView.builder(
            key: ValueKey('alb_tracks_$key'),
            padding: const EdgeInsets.only(bottom: 12),
            prototypeItem: TrackRowPrototype(wide: widget.wide),
            itemCount: tracks.length,
            itemBuilder: (context, i) {
              final track = tracks[i];
              final active = track.path == widget.deck.current?.path;
              return CollectionTrackRow(
                key: ValueKey('alb_row_${track.path}'),
                index: i,
                track: track,
                wide: widget.wide,
                active: active,
                playing: active && widget.deck.playing,
                position: widget.deck.position,
                onTogglePlayback: () => guard(context, widget.deck.toggle),
                favorite: widget.store.isFavorite(track),
                onTap: () =>
                    guard(context, () => widget.onPlayTracks(tracks, i)),
                onToggleFavorite: () =>
                    guard(context, () => widget.store.toggleFavorite(track)),
                onPlayNext: widget.onPlayNext == null
                    ? null
                    : () => _handlePlayNext(track),
                onAddToPlaylist: () =>
                    showAddToPlaylistDialog(context, widget.store, track),
              );
            },
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Artists (Grid Overview + Detail)
  // ---------------------------------------------------------------------------
  Widget _buildArtists(BuildContext context) {
    final artists = widget.store.artists;
    if (_selectedArtistKey != null && artists.containsKey(_selectedArtistKey)) {
      return _buildArtistDetail(
        context,
        _selectedArtistKey!,
        artists[_selectedArtistKey!]!,
      );
    }

    final q = _filter.trim().toLowerCase();
    final entries = artists.entries.where((entry) {
      if (q.isEmpty) return true;
      return artistDisplayName(entry.key).toLowerCase().contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          headerBuilder: widget.headerBuilder,
          title: tr(context, '歌手', 'Artists'),
          countLabel: artists.isEmpty
              ? null
              : tr(context, '${artists.length} 位', '${artists.length}'),
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          actions: [
            if (widget.wide && artists.length > 6)
              _InlineFilterField(
                controller: _filterController,
                hint: tr(context, '筛选歌手名称', 'Filter artists'),
                onChanged: (v) => setState(() => _filter = v),
              ),
          ],
        ),
        SizedBox(height: widget.lowHeight ? 8 : 14),
        Expanded(
          child: artists.isEmpty
              ? _CollectionEmptyCard(
                  icon: Icons.person_outline_rounded,
                  title: tr(context, '曲库中还没有歌手', 'No artists in your library'),
                  caption: tr(
                    context,
                    '导入本地歌曲后，可按歌手快速浏览TA的全部作品与专辑',
                    'Import music to browse songs and albums by artist.',
                  ),
                )
              : entries.isEmpty
              ? _CollectionEmptyCard(
                  icon: Icons.search_off_rounded,
                  title: tr(context, '没有匹配的歌手', 'No matching artists'),
                  caption: tr(
                    context,
                    '试试更换歌手名称关键词',
                    'Try another artist name',
                  ),
                )
              : GridView.builder(
                  key: const ValueKey('artists_grid'),
                  padding: const EdgeInsets.only(bottom: 16),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 186,
                    mainAxisSpacing: widget.lowHeight ? 12 : 16,
                    crossAxisSpacing: widget.lowHeight ? 12 : 16,
                    childAspectRatio: 0.80,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) {
                    final entry = entries[i];
                    final albumCount = {
                      for (final t in entry.value) CollectionStore.albumKey(t),
                    }.length;
                    return _LibraryGridTile(
                      artist: true,
                      key: ValueKey('art_${entry.key}'),
                      title: artistDisplayName(entry.key),
                      tracks: entry.value,
                      subtitle: tr(
                        context,
                        '${entry.value.length} 首 · $albumCount 张专辑',
                        '${entry.value.length} tracks · $albumCount albums',
                      ),
                      onOpen: () =>
                          setState(() => _selectedArtistKey = entry.key),
                      onPlay: () =>
                          guard(context, () => _playEntireList(entry.value, 0)),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildArtistDetail(
    BuildContext context,
    String key,
    List<LibraryTrack> tracks,
  ) {
    final p = context.palette;
    final name = artistDisplayName(key);
    final albumCount = {for (final t in tracks) CollectionStore.albumKey(t)}
        .length;
    final dur = formatTotalDuration(tracks);
    final compactHeader = !widget.wide || widget.lowHeight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _placeDetailHeader(
          _DetailBreadcrumbBar(
            backLabel: tr(context, '返回歌手', 'Back to artists'),
            onBack: () => setState(() => _selectedArtistKey = null),
          ),
        ),
        SizedBox(height: widget.lowHeight ? 6 : 10),
        _DetailHeroBanner(
          art: RepresentativeArt(
            tracks: tracks,
            size: compactHeader ? 64 : 108,
            circular: true,
            elevated: true,
          ),
          eyebrow: tr(context, '歌手', 'Artists'),
          title: name,
          meta: [
            tr(context, '${tracks.length} 首歌曲', '${tracks.length} tracks'),
            tr(context, '$albumCount 张专辑', '$albumCount albums'),
            if (dur.isNotEmpty) dur,
          ].join('  ·  '),
          compact: compactHeader,
          actions: [
            _PlayAllButton(
              compact: compactHeader,
              onPressed: () => guard(context, () => _playEntireList(tracks, 0)),
            ),
          ],
        ),
        SizedBox(height: widget.lowHeight ? 8 : 12),
        if (widget.wide) ...[
          const TrackTableColumns(),
          Divider(height: 1, thickness: 1, color: p.line),
          const SizedBox(height: 4),
        ],
        Expanded(
          child: ListView.builder(
            key: ValueKey('art_tracks_$key'),
            padding: const EdgeInsets.only(bottom: 12),
            prototypeItem: TrackRowPrototype(wide: widget.wide),
            itemCount: tracks.length,
            itemBuilder: (context, i) {
              final track = tracks[i];
              final active = track.path == widget.deck.current?.path;
              return CollectionTrackRow(
                key: ValueKey('art_row_${track.path}'),
                index: i,
                track: track,
                wide: widget.wide,
                active: active,
                playing: active && widget.deck.playing,
                position: widget.deck.position,
                onTogglePlayback: () => guard(context, widget.deck.toggle),
                favorite: widget.store.isFavorite(track),
                onTap: () =>
                    guard(context, () => widget.onPlayTracks(tracks, i)),
                onToggleFavorite: () =>
                    guard(context, () => widget.store.toggleFavorite(track)),
                onPlayNext: widget.onPlayNext == null
                    ? null
                    : () => _handlePlayNext(track),
                onAddToPlaylist: () =>
                    showAddToPlaylistDialog(context, widget.store, track),
              );
            },
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // History (Recently Played)
  // ---------------------------------------------------------------------------
  Widget _buildHistory(BuildContext context) {
    final p = context.palette;
    final history = widget.store.historyRows;
    final enabled = widget.store.historyEnabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          headerBuilder: widget.headerBuilder,
          title: tr(context, '最近播放', 'Recently played'),
          countLabel: history.isEmpty
              ? null
              : tr(context, '${history.length} 首', '${history.length} tracks'),
          wide: widget.wide,
          lowHeight: widget.lowHeight,
          actions: [
            if (history.isNotEmpty) ...[
              if (widget.wide) ?_playAllRows(history),
              TactilePress(
                pressedScale: 0.96,
                child: OutlinedButton.icon(
                  style: actionButtonStyle,
                  onPressed: () => guard(context, () async {
                    await widget.store.clearHistory();
                    if (context.mounted) {
                      message(
                        context,
                        tr(context, '已清空最近播放记录', 'Listening history cleared'),
                      );
                    }
                  }),
                  icon: Icon(
                    Icons.delete_sweep_outlined,
                    size: 17,
                    color: p.muted,
                  ),
                  label: Text(
                    widget.wide
                        ? tr(context, '清空记录', 'Clear history')
                        : tr(context, '清空', 'Clear'),
                    style: TextStyle(fontSize: 13, color: p.ink),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (!enabled) ...[
          SizedBox(height: widget.lowHeight ? 6 : 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: p.accentWarm.withValues(alpha: p.isDark ? .14 : .09),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.accentWarm.withValues(alpha: .28)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.history_toggle_off_rounded,
                  size: 16,
                  color: p.accentWarm,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      context,
                      '已暂停记录播放历史，新播放的歌曲不会写入此处，原有记录仍可管理。',
                      'History is paused. You can still manage earlier entries.',
                    ),
                    style: TextStyle(fontSize: 12.5, color: p.ink),
                  ),
                ),
              ],
            ),
          ),
        ],
        SizedBox(height: widget.lowHeight ? 8 : 14),
        Expanded(
          child: history.isEmpty
              ? _CollectionEmptyCard(
                  icon: Icons.history_rounded,
                  title: enabled
                      ? tr(context, '暂无最近播放记录', 'No recent plays')
                      : tr(context, '已关闭播放历史记录', 'Listening history is off'),
                  caption: enabled
                      ? tr(
                          context,
                          '听过的歌曲会保存在本机，随时回溯或删除单条记录',
                          'Songs you play appear here. You can remove individual entries.',
                        )
                      : tr(
                          context,
                          '在设置中打开「记录播放历史」即可继续记录',
                          'Turn on listening history in Settings to resume recording.',
                        ),
                )
              : UnifiedTrackList(
                  listKey: const ValueKey('history_list'),
                  animateHistory: true,
                  rows: history,
                  wide: widget.wide,
                  deck: widget.deck,
                  store: widget.store,
                  cloudLibrary: widget.cloudLibrary,
                  cloudPlayback: widget.cloudPlayback,
                  onPlayTracks: widget.onPlayTracks,
                  onPlayNext: widget.onPlayNext,
                  loadOriginalCovers: widget.loadOriginalCovers,
                  onRemove: (row) =>
                      guard(context, () => widget.store.removeHistoryRow(row)),
                ),
        ),
      ],
    );
  }
}

bool _canQueue(MusicRow row, CloudPlayback? playback) => switch (row) {
  LocalMusicRow() => true,
  CloudMusicRow(:final source) => playback?.canPlay(source) ?? false,
};

Future<void> _playRows(
  BuildContext context,
  List<MusicRow> rows,
  int index, {
  required Deck deck,
  required CloudPlayback? playback,
  required Future<void> Function(List<LibraryTrack>, int)? onPlayTracks,
  required bool repeatAll,
  bool pickedTrack = true,
}) async {
  final skipped = rows.where((row) => !_canQueue(row, playback)).length;
  if (skipped > 0) {
    message(
      context,
      tr(
        context,
        '已跳过 $skipped 首无法在应用内播放的歌曲',
        'Skipped $skipped unavailable tracks',
      ),
    );
  }
  if (playback != null) {
    await playback.playRows(
      rows,
      index,
      repeatAll: repeatAll,
      pickedTrack: pickedTrack,
    );
    return;
  }
  final local = rows.whereType<LocalMusicRow>().toList();
  final start = local.indexWhere((row) => identical(row, rows[index]));
  if (start < 0) return;
  if (repeatAll) await deck.setMode(PlayMode.repeatAll);
  await (onPlayTracks ?? deck.open)([
    for (final row in local) row.track,
  ], start);
}

/// Shared by favorites, history and global search. Queue indices always refer
/// to the same filtered snapshot that produced the visible rows.
class UnifiedTrackList extends StatefulWidget {
  const UnifiedTrackList({
    required this.rows,
    required this.deck,
    required this.store,
    required this.wide,
    required this.cloudPlayback,
    this.onPlayRow,
    this.onPlayTracks,
    this.onPlayNext,
    this.repeatAll = false,
    this.favoritesList = false,
    this.listKey,
    this.cloudLibrary,
    this.onOpenWeb,
    this.onRemove,
    this.order,
    this.orderId,
    this.loadOriginalCovers = true,
    this.animateHistory = false,
    this.playLast = false,
    super.key,
  });

  final List<MusicRow> rows;
  final Deck deck;
  final CollectionStore store;
  final bool wide;
  final CloudPlayback? cloudPlayback;
  final Future<void> Function(MusicRow)? onPlayRow;
  final Future<void> Function(List<LibraryTrack>, int)? onPlayTracks;
  final Future<void> Function(LibraryTrack)? onPlayNext;
  final bool repeatAll;
  final bool favoritesList;
  final Key? listKey;
  final CloudLibrary? cloudLibrary;
  final ValueChanged<CloudMusicRow>? onOpenWeb;
  final ValueChanged<MusicRow>? onRemove;
  final PlaylistOrder? order;
  final String Function(MusicRow)? orderId;
  final bool loadOriginalCovers;
  final bool animateHistory;
  final bool playLast;

  @override
  State<UnifiedTrackList> createState() => _UnifiedTrackListState();
}

class _UnifiedTrackListState extends State<UnifiedTrackList>
    with SingleTickerProviderStateMixin {
  ({Object token, String key})? _pending;

  final _historyScroll = ScrollController();
  final _historyViewport = GlobalKey();
  final _historyTiles = <String, GlobalKey>{};
  late final _historyMotion = AnimationController(vsync: this);
  ({String key, Offset origin, Size size})? _historyRow;
  bool _promoting = false;

  void _captureHistoryRow(MusicRow row, int index) {
    if (!widget.animateHistory) return;
    _resetHistoryMotion();
    if (index == 0 || !widget.store.historyEnabled || Motion.reduced(context)) {
      return;
    }
    final tile = _historyTiles[row.key]?.currentContext?.findRenderObject();
    final viewport = _historyViewport.currentContext?.findRenderObject();
    if (tile is! RenderBox ||
        !tile.attached ||
        !tile.hasSize ||
        viewport is! RenderBox) {
      return;
    }
    _historyRow = (
      key: row.key,
      origin: viewport.globalToLocal(tile.localToGlobal(Offset.zero)),
      size: tile.size,
    );
  }

  void _resetHistoryMotion() {
    _historyMotion.stop();
    _historyRow = null;
    _promoting = false;
  }

  @override
  void didUpdateWidget(UnifiedTrackList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animateHistory) return;
    if (widget.rows.length != oldWidget.rows.length ||
        widget.rows.firstOrNull?.key != oldWidget.rows.firstOrNull?.key) {
      final retained = widget.rows.map((row) => row.key).toSet();
      _historyTiles.removeWhere((key, _) => !retained.contains(key));
    }
    final row = _historyRow;
    if (_promoting || row == null || widget.rows.firstOrNull?.key != row.key) {
      return;
    }
    _promoting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_historyRow, row)) return;
      _playHistoryMotion();
    });
  }

  Future<void> _playHistoryMotion() async {
    final duration = Motion.duration(context, Motion.surface);
    if (_historyScroll.hasClients) {
      if (duration == Duration.zero) {
        _historyScroll.jumpTo(0);
      } else {
        unawaited(
          _historyScroll.animateTo(
            0,
            duration: duration,
            curve: Motion.surfaceCurve,
          ),
        );
      }
    }
    _historyMotion.duration = duration;
    try {
      await _historyMotion.forward(from: 0).orCancel;
      if (mounted) setState(_resetHistoryMotion);
    } on TickerCanceled {
      // A subsequent selection replaced this motion.
    }
  }

  @override
  void dispose() {
    _resetHistoryMotion();
    _historyMotion.dispose();
    _historyScroll.dispose();
    super.dispose();
  }

  Future<void> _play(int index) async {
    final row = widget.rows[index];
    if (_pending?.key == row.key) return;
    final current = widget.deck.current;
    final playback = widget.cloudPlayback;
    final toggleCurrent = switch (row) {
      LocalMusicRow(:final track) => track.path == current?.path,
      CloudMusicRow() =>
        current is TransientTrack &&
            playback != null &&
            playback.matchesRow(row, current) &&
            playback.isCurrentCloudTrack(current),
    };
    if (toggleCurrent) {
      await guard(context, widget.deck.toggle);
      return;
    }
    _captureHistoryRow(row, index);
    final token = Object();
    setState(() => _pending = (token: token, key: row.key));
    try {
      if (widget.onPlayRow case final play?) {
        await play(row);
      } else {
        final filterMissing =
            widget.favoritesList && widget.store.missingFavorites > 0;
        final playable = filterMissing
            ? widget.rows
                  .where(
                    (r) => r is! LocalMusicRow || widget.store.indexed(r.key),
                  )
                  .toList()
            : widget.rows;
        await _playRows(
          context,
          playable,
          filterMissing ? playable.indexOf(row) : index,
          deck: widget.deck,
          playback: widget.cloudPlayback,
          onPlayTracks: widget.onPlayTracks,
          repeatAll: widget.repeatAll,
        );
      }
    } catch (error) {
      if (mounted) {
        if (_pending?.token == token) setState(_resetHistoryMotion);
        message(
          context,
          sanitizeCloudActionError(
            error,
            fallback: tr(context, '播放失败，请重试', 'Playback failed. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted && _pending?.token == token) setState(() => _pending = null);
    }
  }

  Future<void> _playExternal(
    AccountController accounts,
    CloudMusicRow row,
  ) async {
    try {
      await accounts.play(row.source.account, row.item.id);
    } catch (error) {
      if (mounted) message(context, sanitizeCloudActionError(error));
    }
  }

  Widget _row(BuildContext context, int index) {
    final row = widget.rows[index];
    final playback = widget.cloudPlayback;
    final deck = widget.deck;
    final active =
        playback?.matchesRow(row, deck.current) ??
        (row is LocalMusicRow && row.track.path == deck.current?.path);
    final remove = widget.onRemove == null ? null : () => widget.onRemove!(row);
    if (row is LocalMusicRow) {
      final track = row.track;
      if (widget.favoritesList && !widget.store.indexed(row.key)) {
        return _MissingTrack(
          key: ValueKey('missing-fav-${track.path}'),
          store: widget.store,
          track: track,
          index: index,
          cloud: widget.cloudLibrary,
          wide: widget.wide,
          playback: widget.cloudPlayback,
        );
      }
      final next = widget.onPlayNext;
      return CollectionTrackRow(
        key: ValueKey(
          '${remove != null
              ? "hist"
              : widget.repeatAll
              ? "fav"
              : "search"}_${row.key}',
        ),
        index: index,
        track: track,
        wide: widget.wide,
        active: active,
        playing: active && deck.playing,
        position: deck.position,
        onTogglePlayback: () => guard(context, deck.toggle),
        showPlayButton: widget.repeatAll || remove != null,
        alignActions: widget.animateHistory,
        favorite: widget.store.isFavorite(track),
        onTap: () => _play(index),
        onToggleFavorite: () =>
            guard(context, () => widget.store.toggleFavorite(track)),
        onPlayNext: next == null
            ? null
            : () => guard(context, () => next(track)),
        onAddToPlaylist: () =>
            showAddToPlaylistDialog(context, widget.store, track),
        onRemove: remove,
        removeTooltip: tr(context, '删除此条记录', 'Remove from history'),
        removeLabel: tr(context, '删除此条记录', 'Remove from history'),
      );
    }

    row as CloudMusicRow;
    final source = row.source;
    final cloud = widget.cloudLibrary;
    final accounts = cloud?.accounts ?? playback?.accounts;
    final stream = _canQueue(row, playback);
    final external =
        !stream &&
        accounts != null &&
        canCloudSourceControlPlayback(accounts, source);
    final web =
        source.web &&
        cloud?.isAutomaticQq(source) == false &&
        widget.onOpenWeb != null;
    final bookmark = widget.store.canBookmark(row);
    if (widget.animateHistory || bookmark) {
      final item = row.item;
      final favorites = cloud?.page(CloudSection.favorites, source);
      final favorite = bookmark
          ? widget.store.bookmarked(row)
          : favorites?.items.any((entry) => entry.id == item.id) ?? false;
      final canFavorite =
          cloud != null &&
          accounts != null &&
          favorites?.loaded == true &&
          source.canFavorite(accounts);
      return CollectionTrackRow(
        key: ValueKey('hist_${row.key}'),
        index: index,
        track: LibraryTrack(
          path: row.key,
          title: item.name,
          artist: item.subtitle,
          album: item.album,
          durationMs: item.durationMs,
        ),
        source: source.platform,
        sourceItem: item,
        sourceLabel: cloud?.label(source),
        artwork: (size) => CloudPlaylistArt(
          seed: row.key.hashCode,
          platform: source.platform,
          coverUrl: item.coverUrl,
          loadOriginal: widget.loadOriginalCovers,
          showBadge: false,
          size: size,
          elevated: active,
        ),
        wide: widget.wide,
        active: active,
        playing: active && stream && deck.playing,
        position: deck.position,
        favorite: favorite,
        onTap: stream
            ? () => _play(index)
            : external
            ? () => _playExternal(accounts, row)
            : null,
        onTogglePlayback: active && stream
            ? () => guard(context, deck.toggle)
            : null,
        onToggleFavorite: bookmark
            ? () => guard(context, () => widget.store.toggleBookmark(row))
            : canFavorite
            ? () => guard(
                context,
                () => cloud.setFavorite(
                  source,
                  item,
                  !favorite,
                  canWrite: () => mounted && source.canFavorite(accounts),
                ),
              )
            : null,
        onPlayNext: stream && playback != null
            ? () => guard(context, () => playback.playNextRow(row))
            : null,
        onRemove: remove,
        removeTooltip: tr(context, '删除此条记录', 'Remove from history'),
        showPlayButton: true,
        alignActions: true,
        playLast: widget.playLast,
        buffering: _pending?.key == row.key,
      );
    }
    return CloudTrackRow(
      key: ValueKey(
        'cloud-track-${source.platform.name}-${source.web ? "web" : "api"}-${row.item.id}',
      ),
      index: index,
      item: row.item,
      platform: source.platform,
      sourceLabel:
          cloud?.label(source) ?? source.state(accounts)?.capabilities.name,
      wide: widget.wide,
      unified: true,
      playLast: widget.playLast,
      loadOriginalCover: widget.loadOriginalCovers,
      canPlay: stream || external,
      externalLabel: external ? musicPlatformName(source.platform) : null,
      busy: !stream && (source.state(accounts)?.busy ?? false),
      isWeb: web,
      buffering: _pending?.key == row.key,
      playing: active && deck.playing && stream,
      activeIndicator: active
          ? LiveEqGlyph(
              playing: deck.playing,
              position: deck.position,
              color: context.palette.accent,
              size: 14,
            )
          : null,
      onPlay: stream
          ? () => _play(index)
          : external
          ? () => _playExternal(accounts, row)
          : null,
      onUnfavorite:
          widget.favoritesList &&
              cloud != null &&
              accounts != null &&
              source.canFavorite(accounts)
          ? () => guard(
              context,
              () => cloud.setFavorite(
                source,
                row.item,
                false,
                canWrite: () => mounted && source.canFavorite(accounts),
              ),
            )
          : null,
      onOpenWeb: web ? () => widget.onOpenWeb!(row) : null,
      onRemove: remove,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      color: p.subtle,
    );
    return Column(
      children: [
        if (widget.wide) ...[
          if (widget.animateHistory)
            const TrackTableColumns(removable: true)
          else
            Padding(
              padding: EdgeInsets.fromLTRB(13, 0, widget.playLast ? 13 : 15, 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Text('#', textAlign: TextAlign.center, style: style),
                  ),
                  const SizedBox(width: 62),
                  Expanded(
                    child: Text(tr(context, '歌曲', 'Songs'), style: style),
                  ),
                  SizedBox(
                    width: widget.playLast ? 36 : null,
                    child: Text(
                      tr(context, '操作', 'Actions'),
                      textAlign: TextAlign.center,
                      style: style,
                    ),
                  ),
                ],
              ),
            ),
          Divider(height: 1, thickness: 1, color: p.line),
          const SizedBox(height: 4),
        ],
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([
              widget.deck,
              widget.store,
              ?widget.cloudPlayback?.accounts,
            ]),
            builder: (context, _) {
              final rowIndices = widget.animateHistory
                  ? {
                      for (var i = 0; i < widget.rows.length; i++)
                        ValueKey(widget.rows[i].key): i,
                    }
                  : null;
              final list = ListView.builder(
                key: widget.listKey,
                controller: widget.animateHistory ? _historyScroll : null,
                padding: const EdgeInsets.only(bottom: 12),
                prototypeItem: TrackRowPrototype(wide: widget.wide),
                itemCount: widget.rows.length,
                findChildIndexCallback: rowIndices == null
                    ? null
                    : (key) => rowIndices[key],
                itemBuilder: (context, index) {
                  final child = _row(context, index);
                  final row = widget.rows[index];
                  if (widget.animateHistory) {
                    return KeyedSubtree(
                      key: ValueKey(row.key),
                      child: Opacity(
                        opacity: _promoting && _historyRow?.key == row.key
                            ? 0
                            : 1,
                        child: RepaintBoundary(
                          key: _historyTiles.putIfAbsent(
                            row.key,
                            GlobalKey.new,
                          ),
                          child: child,
                        ),
                      ),
                    );
                  }
                  return widget.order?.tile(
                        widget.orderId!(row),
                        row.title,
                        child,
                      ) ??
                      child;
                },
              );
              if (!widget.animateHistory) return list;
              final flight = _promoting ? _historyRow : null;
              return Stack(
                key: _historyViewport,
                fit: StackFit.expand,
                clipBehavior: Clip.hardEdge,
                children: [
                  list,
                  if (flight != null)
                    Positioned(
                      left: flight.origin.dx,
                      top: 0,
                      width: flight.size.width,
                      height: flight.size.height,
                      child: AnimatedBuilder(
                        animation: _historyMotion,
                        child: IgnorePointer(
                          child: ExcludeSemantics(child: _row(context, 0)),
                        ),
                        builder: (context, child) {
                          final t = Motion.surfaceCurve.transform(
                            _historyMotion.value,
                          );
                          return Transform.translate(
                            offset: Offset(0, flight.origin.dy * (1 - t)),
                            child: Transform.scale(
                              key: const ValueKey('history-row-flight'),
                              scale:
                                  1 +
                                  math.sin(math.pi * _historyMotion.value) *
                                      .024,
                              child: child,
                            ),
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// Reusable Editorial Track Row & Subcomponents
// =============================================================================

Widget _dragProxyDecorator(
  BuildContext context,
  Widget child,
  Animation<double> animation,
) {
  final p = context.palette;
  final reduced = Motion.reduced(context);
  return AnimatedBuilder(
    animation: animation,
    builder: (context, _) {
      final t = reduced ? 1.0 : Curves.easeOutCubic.transform(animation.value);
      return Transform.scale(
        scale: reduced ? 1.0 : 1.0 + 0.012 * t,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          elevation: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.accent.withValues(alpha: .42)),
              boxShadow: [
                BoxShadow(
                  color: p.shadow.withValues(alpha: p.isDark ? .55 : .22),
                  blurRadius: 18 * t,
                  offset: Offset(0, 8 * t),
                ),
              ],
            ),
            child: child,
          ),
        ),
      );
    },
  );
}

/// A saved slot is still addressable after a file leaves the index. Keep the
/// original metadata visible without requesting artwork or decoding its path.
class _MissingTrack extends StatelessWidget {
  const _MissingTrack({
    required super.key,
    required this.index,
    required this.track,
    required this.store,
    required this.cloud,
    required this.playback,
    required this.wide,
    this.playlist,
  });
  final bool wide;
  final int index;
  final LibraryTrack track;
  final CollectionStore store;
  final CloudLibrary? cloud;
  final CloudPlayback? playback;
  final LocalPlaylist? playlist;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final row = LocalMusicRow(track);
    final choice = store.versions[savedRowId(row, (_) => null)];
    final linked =
        choice != null &&
        !choice.separate &&
        choice.appliesTo(row, (_) => null);
    final list = playlist;
    void open() => showPlaylistCheck(
      context,
      PlaylistSession(store, [row], cloud: cloud, playback: playback),
      list?.name ?? t('我喜欢的', 'Favorites'),
      single: true,
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: wide ? TrackTableColumns._edge : 10,
      ),
      child: Row(
        children: [
          if (list != null)
            ReorderableDragStartListener(
              index: index,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.drag_indicator_rounded,
                  color: p.subtle,
                  size: 18,
                ),
              ),
            ),
          if (wide) ...[
            SizedBox(
              width: 28,
              child: Center(
                child: Text(
                  '${index + 1}'.padLeft(2, '0'),
                  style: TextStyle(
                    color: p.subtle,
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Tooltip(
            message: track.path,
            child: Container(
              width: wide ? 40 : 42,
              height: wide ? 40 : 42,
              decoration: BoxDecoration(
                color: p.panelMuted,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                linked ? Icons.link_rounded : Icons.folder_off_outlined,
                color: p.muted,
                size: 21,
              ),
            ),
          ),
          const SizedBox(width: TrackTableColumns._trackGap),
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: p.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  [
                    if (track.artist.isNotEmpty) track.artist,
                    linked
                        ? t('已选替代版本', 'Alternate copy selected')
                        : t('文件不在曲库中', 'File outside the library'),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: p.muted, height: 1.3),
                ),
              ],
            ),
          ),
          if (wide) ...[
            const SizedBox(width: TrackTableColumns._albumGap),
            Expanded(
              flex: 3,
              child: Text(
                track.album,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: p.muted),
              ),
            ),
          ],
          TextButton(
            key: ValueKey('locate-${row.key}'),
            onPressed: open,
            child: Text(linked ? t('查看版本', 'View copy') : t('找回', 'Find copy')),
          ),
          IconButton(
            tooltip: list == null
                ? t('取消收藏', 'Remove from favorites')
                : t('从歌单移除', 'Remove from playlist'),
            icon: Icon(
              list == null
                  ? Icons.favorite_rounded
                  : Icons.remove_circle_outline_rounded,
              color: list == null
                  ? (p.isDark
                        ? const Color(0xfff47892)
                        : const Color(0xffde4a6b))
                  : p.muted,
              size: 18,
            ),
            onPressed: () => guard(
              context,
              () => list == null
                  ? store.toggleFavorite(track)
                  : store.removeFromPlaylist(list.id, track),
            ),
          ),
          if (wide) ...[
            const SizedBox(width: TrackTableColumns._clockGap),
            SizedBox(
              width: TrackTableColumns._clock,
              child: Text(
                track.durationMs > 0
                    ? clockText(Duration(milliseconds: track.durationMs))
                    : '–:––',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: p.subtle),
              ),
            ),
            const SizedBox(width: TrackTableColumns._action),
          ],
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.wide,
    required this.lowHeight,
    required this.actions,
    this.headerBuilder,
    this.countLabel,
    this.subtitle,
  });

  final Widget Function(Widget)? headerBuilder;
  final String title;
  final String? countLabel;
  final String? subtitle;
  final bool wide;
  final bool lowHeight;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final layout = headerBuilder;
    final titleText = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.headlineMedium
          ?.copyWith(fontSize: wide ? (lowHeight ? 28 : 32) : 24),
    );
    if (layout != null) {
      final detail = [countLabel, subtitle].nonNulls.join(' · ');
      return layout(
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            titleText,
            if (detail.isNotEmpty)
              Text(
                detail,
                style: TextStyle(color: p.muted, fontSize: 12),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            if (actions.isNotEmpty) ...[
              SizedBox(height: lowHeight ? 4 : 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ],
          ],
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: wide ? (lowHeight ? 22 : 26) : 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.65,
                    color: p.ink,
                  ),
                ),
              ),
              if (countLabel != null)
                Container(
                  margin: const EdgeInsets.only(left: 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.panelMuted,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: p.line),
                  ),
                  child: Text(
                    countLabel!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              if (subtitle != null) ...[
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: p.subtle),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (actions.isNotEmpty) ...[
          const SizedBox(width: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          ),
        ],
      ],
    );
  }
}

class _PlayAllButton extends StatelessWidget {
  const _PlayAllButton({required this.onPressed, this.compact = false});

  final VoidCallback onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactilePress(
      pressedScale: 0.96,
      child: FilledButton.icon(
        style: actionButtonStyle,
        onPressed: onPressed,
        icon: Icon(Icons.play_arrow_rounded, size: 18, color: p.onAccent),
        label: Text(
          compact ? tr(context, '播放', 'Play') : tr(context, '播放全部', 'Play all'),
          style: const TextStyle(fontSize: 13),
        ),
      ),
    );
  }
}

class _InlineFilterField extends StatelessWidget {
  const _InlineFilterField({
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      width: 210,
      height: 36,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        style: TextStyle(fontSize: 13, color: p.ink),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
          prefixIcon: Icon(Icons.search_rounded, size: 17, color: p.muted),
          prefixIconConstraints: const BoxConstraints(minWidth: 34),
          hintText: hint,
          hintStyle: TextStyle(fontSize: 12.5, color: p.subtle),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: tr(context, '清空筛选', 'Clear filter'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30),
                  icon: Icon(Icons.close_rounded, size: 15, color: p.muted),
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                ),
        ),
      ),
    );
  }
}

class _DetailBreadcrumbBar extends StatelessWidget {
  const _DetailBreadcrumbBar({
    required this.backLabel,
    required this.onBack,
    this.trailing = const [],
  });

  final String backLabel;
  final VoidCallback onBack;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        TactilePress(
          onTap: onBack,
          pressedScale: 0.96,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.arrow_back_rounded, size: 17, color: p.ink),
                const SizedBox(width: 5),
                Text(
                  backLabel,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        ...trailing,
      ],
    );
  }
}

class _DetailHeroBanner extends StatelessWidget {
  const _DetailHeroBanner({
    required this.art,
    required this.eyebrow,
    required this.title,
    required this.meta,
    required this.compact,
    required this.actions,
  });

  final Widget art;
  final String eyebrow;
  final String title;
  final String meta;
  final bool compact;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ClipRRect(
      borderRadius: BorderRadius.circular(compact ? 16 : 22),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(p.panel, p.accentSoft, p.isDark ? .26 : .34)!,
              p.panel.withValues(alpha: p.isDark ? .92 : .98),
            ],
          ),
          borderRadius: BorderRadius.circular(compact ? 16 : 22),
          border: Border.all(
            color: p.isDark
                ? p.lineStrong.withValues(alpha: .85)
                : p.line.withValues(alpha: .95),
          ),
          boxShadow: [
            BoxShadow(
              color: p.shadow.withValues(alpha: p.isDark ? .42 : .10),
              blurRadius: 20,
              spreadRadius: -4,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: StudioWaveBackdrop(
                color: p.accent,
                opacity: p.isDark ? .09 : .07,
              ),
            ),
            Padding(
              padding: EdgeInsets.all(compact ? 12 : 18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  art,
                  SizedBox(width: compact ? 12 : 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!compact)
                          Text(
                            eyebrow,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.4,
                              color: p.accentInk,
                            ),
                          ),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 17 : 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                            color: p.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 12 : 13,
                            color: p.muted,
                          ),
                        ),
                        if (actions.isNotEmpty) ...[
                          SizedBox(height: compact ? 8 : 12),
                          Wrap(spacing: 8, runSpacing: 6, children: actions),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keep the table header and all wide rows on the same grid. Missing actions
/// retain their slots so neither the album nor the time moves on track change.
class TrackTableColumns extends StatelessWidget {
  const TrackTableColumns({
    this.reorderable = false,
    this.removable = false,
    super.key,
  });

  final bool reorderable;
  final bool removable;

  static const _action = 36.0;
  static const _clock = 48.0;
  static const _edge = 12.0;
  static const _trackGap = 12.0;
  static const _albumGap = 16.0;
  static const _firstActionGap = 10.0;
  static const _clockGap = 4.0;
  static const _drag = 24.0;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: context.palette.subtle,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(_edge + 1, 0, _edge + 1, 8),
      child: DefaultTextStyle.merge(
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        child: Row(
          children: [
            if (reorderable) const SizedBox(width: _drag),
            const SizedBox(
              width: 28,
              child: Text('#', textAlign: TextAlign.center),
            ),
            const SizedBox(width: 10 + 40 + _trackGap),
            Expanded(flex: 5, child: Text(tr(context, '标题', 'Title'))),
            const SizedBox(width: _albumGap),
            Expanded(flex: 3, child: Text(tr(context, '专辑', 'Albums'))),
            const SizedBox(
              width: _trackGap + _action * 3 + _firstActionGap + _clockGap,
            ),
            SizedBox(
              width: _clock,
              child: Text(
                tr(context, '时长', 'Duration'),
                textAlign: TextAlign.right,
              ),
            ),
            SizedBox(width: _action * (removable ? 2 : 1)),
          ],
        ),
      ),
    );
  }
}

/// Zero-IO height-matched prototype row used by [ListView.builder] and
/// [ReorderableListView.builder] so large lists compute O(1) scroll extents
/// while still scaling faithfully with accessibility font sizes and viewport width.
class TrackRowPrototype extends StatelessWidget {
  const TrackRowPrototype({required this.wide, super.key});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: wide ? 12 : 10,
          vertical: wide ? 8 : 7,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: Colors.transparent),
        ),
        child: Row(
          children: [
            SizedBox.square(dimension: wide ? 40 : 42),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'A',
                    maxLines: 1,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 2),
                  Text('B', maxLines: 1, style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Editorial track list row supporting real cover art, favorite toggle,
/// play-next, add-to-playlist, drag-reorder handle, and remove action.
class CollectionTrackRow extends StatelessWidget {
  const CollectionTrackRow({
    required this.index,
    required this.track,
    required this.wide,
    required this.active,
    required this.playing,
    required this.position,
    required this.favorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.onTogglePlayback,
    this.onPlayNext,
    this.onAddToPlaylist,
    this.onSimilar,
    this.onRemove,
    this.removeLabel,
    this.removeTooltip,
    this.dragIndex,
    this.onMoveUp,
    this.onMoveDown,
    this.queueDurationMs,
    this.emphasizeCurrent = false,
    this.showPlayButton = false,
    this.source,
    this.sourceItem,
    this.sourceLabel,
    this.artwork,
    this.alignActions = false,
    this.playLast = false,
    this.buffering = false,
    super.key,
  });

  final int index;
  final LibraryTrack track;
  final bool wide;
  final bool active;
  final bool playing;
  final ValueNotifier<Duration> position;
  final bool favorite;
  final VoidCallback? onTap;
  final VoidCallback? onToggleFavorite;
  final VoidCallback? onTogglePlayback;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToPlaylist;
  final VoidCallback? onSimilar;
  final VoidCallback? onRemove;
  final String? removeLabel;
  final String? removeTooltip;
  final int? dragIndex;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final int? queueDurationMs;
  final bool emphasizeCurrent;
  final bool showPlayButton;
  final MusicPlatform? source;
  final AccountItem? sourceItem;
  final String? sourceLabel;
  final Widget Function(double size)? artwork;
  final bool alignActions;
  final bool playLast;
  final bool buffering;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Semantics(
      selected: active,
      child: MusicRowSurface(
        onTap: onTap,
        builder: (hovered, focused) => _buildRow(context, hovered, focused),
      ),
    ),
  );

  Widget _buildRow(BuildContext context, bool hovered, bool focused) {
    final p = context.palette;
    final item = track;
    final platform =
        source ?? (item is TransientTrack ? item.coverPlatform : null);
    final activeTone = p.accent;
    final title = MusicTrackTitle(
      title: item.title,
      color: active ? p.accentInk : p.ink,
      platform: platform,
      sourceLabel: sourceLabel ?? musicPlatformName(platform),
    );
    final next = onPlayNext;
    final nextEntry = wide && next != null
        ? PluginFeatures.of(context)
              .compose('trackMenu', const ['playNext'])
              .where((option) => option.id == 'playNext')
              .firstOrNull
        : null;
    final menu = <TrackCommand>[
      ...trackCommands(
        context,
        title: item.title,
        artist: item.artist,
        album: item.album,
        platform: platform,
        item:
            sourceItem ?? (item is TransientTrack ? item.musicRow?.item : null),
        builtins: {
          if (next != null && !wide)
            'playNext': (
              label: tr(context, '下一首播放', 'Play next'),
              icon: Icons.queue_play_next_rounded,
              action: next,
            ),
          if (onAddToPlaylist case final action?)
            'addToPlaylist': (
              label: tr(context, '添加到歌单', 'Add to playlist'),
              icon: Icons.playlist_add_rounded,
              action: action,
            ),
          if (onMoveUp case final action?)
            'moveUp': (
              label: tr(context, '上移一位', 'Move up'),
              icon: Icons.arrow_upward_rounded,
              action: action,
            ),
          if (onMoveDown case final action?)
            'moveDown': (
              label: tr(context, '下移一位', 'Move down'),
              icon: Icons.arrow_downward_rounded,
              action: action,
            ),
        },
      ),
      if (onSimilar case final action?)
        (
          label: tr(context, '找相似的歌', 'Find similar'),
          icon: Icons.graphic_eq_rounded,
          action: action,
        ),
      if (onRemove case final action? when removeTooltip == null)
        (
          label: removeLabel ?? tr(context, '移除', 'Remove'),
          icon: Icons.remove_circle_outline_rounded,
          action: action,
        ),
    ];
    final tiny = !wide && MediaQuery.sizeOf(context).width < 440;
    final actionSize = wide ? TrackTableColumns._action : 30.0;
    final durationMs = queueDurationMs ?? item.durationMs;
    final durationLabel = durationMs > 0
        ? clockText(Duration(milliseconds: durationMs))
        : '–:––';
    final artistText = item.artist.isEmpty
        ? tr(context, '未知艺术家', 'Unknown artist')
        : item.artist;
    // The artwork and both text lines share a fixed-height virtualized row.
    // Font fallback must not change the available space for the second line.
    final detailStyle = TextStyle(fontSize: 12, height: 1.3, color: p.muted);
    final heartColor = favorite
        ? (p.isDark ? const Color(0xfff47892) : const Color(0xffde4a6b))
        : (hovered || active ? p.muted : p.subtle);

    final playbackButton = SizedBox.square(
      dimension: actionSize,
      child: buffering
          ? Center(
              child: Motion.reduced(context)
                  ? Icon(
                      Icons.hourglass_top_rounded,
                      color: p.accentInk,
                      size: 18,
                      semanticLabel: tr(context, '正在缓冲', 'Buffering'),
                    )
                  : const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
            )
          : active || showPlayButton
          ? IconButton(
              tooltip: tr(
                context,
                '${playing ? '暂停' : '播放'}「${item.title}」',
                '${playing ? "Pause" : "Play"} “${item.title}”',
              ),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              onPressed: active ? onTogglePlayback : onTap,
              icon: TrackPlayGlyph(
                playing: playing,
                color: activeTone,
                size: playLast ? 30 : 28,
              ),
            )
          : null,
    );
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: wide ? TrackTableColumns._edge : 10,
        vertical: wide ? 8 : 7,
      ),
      decoration: musicRowDecoration(
        p,
        hovered,
        focused,
        active: active,
        emphasizeCurrent: emphasizeCurrent,
      ),
      child: Row(
        children: [
          if (dragIndex != null) ...[
            Tooltip(
              message: tr(context, '拖动排序', 'Drag to reorder'),
              child: ReorderableDragStartListener(
                index: dragIndex!,
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Icon(
                      Icons.drag_indicator_rounded,
                      size: 18,
                      color: hovered ? p.muted : p.subtle,
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (wide) ...[
            SizedBox(
              width: 28,
              child: Center(
                child: active
                    ? LiveEqGlyph(
                        playing: playing,
                        position: position,
                        color: activeTone,
                        size: 14,
                      )
                    : hovered
                    ? Icon(Icons.play_arrow_rounded, size: 18, color: p.ink)
                    : Text(
                        '${index + 1}'.padLeft(2, '0'),
                        style: TextStyle(
                          fontSize: 12,
                          color: p.subtle,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          AnimatedScale(
            scale: hovered && !Motion.reduced(context) ? 1.045 : 1.0,
            duration: Motion.duration(
              context,
              hovered ? Motion.fast : Motion.release,
            ),
            curve: hovered ? Motion.springSoft : Motion.easeOut,
            child:
                artwork?.call(wide ? 40 : 42) ??
                TrackArt(track: item, size: wide ? 40 : 42, elevated: active),
          ),
          const SizedBox(width: TrackTableColumns._trackGap),
          if (wide) ...[
            Expanded(
              flex: 5,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  const SizedBox(height: 2),
                  Text(
                    artistText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: detailStyle,
                  ),
                ],
              ),
            ),
            const SizedBox(width: TrackTableColumns._albumGap),
            Expanded(
              flex: 3,
              child: Text(
                item.album.isEmpty ? '—' : item.album,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: p.muted),
              ),
            ),
            const SizedBox(width: TrackTableColumns._trackGap),
          ] else
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            artistText,
                            if (!tiny && item.album.isNotEmpty) item.album,
                          ].join('  ·  '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: detailStyle,
                        ),
                      ),
                      if ((queueDurationMs != null || alignActions) &&
                          durationMs > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          durationLabel,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.3,
                            color: p.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          if (!wide && active && !tiny) ...[
            const SizedBox(width: 6),
            LiveEqGlyph(
              playing: playing,
              position: position,
              color: activeTone,
              size: 13,
            ),
            const SizedBox(width: 4),
          ],
          if (!playLast &&
              (wide || showPlayButton || (onTogglePlayback != null && active)))
            playbackButton,
          if (onToggleFavorite != null) ...[
            const SizedBox(width: TrackTableColumns._firstActionGap),
            SizedBox(
              width: actionSize,
              height: actionSize,
              child: MusicRowAction(
                favorite: true,
                tooltip: favorite
                    ? tr(context, '取消收藏', 'Remove from favorites')
                    : tr(context, '收藏', 'Add to favorites'),
                onPressed: onToggleFavorite,
                icon: FavoriteGlyph(
                  selected: favorite,
                  size: 20,
                  color: heartColor,
                ),
              ),
            ),
          ],
          if ((wide || alignActions) && onToggleFavorite == null)
            SizedBox(width: actionSize + TrackTableColumns._firstActionGap),
          if (wide && nextEntry == null) SizedBox(width: actionSize),
          if (nextEntry != null)
            SizedBox(
              width: actionSize,
              height: actionSize,
              child: MusicRowAction(
                tooltip: nextEntry.label ?? tr(context, '下一首播放', 'Play next'),
                onPressed: onPlayNext,
                icon: Icon(
                  pluginFeatureIcon(
                    nextEntry.icon,
                    Icons.queue_play_next_rounded,
                  ),
                  size: 20,
                  color: hovered ? p.ink : p.subtle,
                ),
              ),
            ),
          if (wide) ...[
            const SizedBox(width: TrackTableColumns._clockGap),
            SizedBox(
              width: TrackTableColumns._clock,
              child: Text(
                playLast && durationMs <= 0 ? '' : durationLabel,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12,
                  color: p.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
          if (onRemove != null && removeTooltip != null)
            SizedBox(
              width: actionSize,
              height: actionSize,
              child: MusicRowAction(
                tooltip: removeTooltip!,
                onPressed: onRemove,
                icon: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: hovered ? p.danger : p.subtle,
                ),
              ),
            ),
          if (menu.isNotEmpty)
            TrackOptions(menu: menu, size: actionSize)
          else if (!playLast && (wide || alignActions))
            SizedBox(width: actionSize),
          if (playLast) ...[const SizedBox(width: 8), playbackButton],
        ],
      ),
    );
  }
}

/// Borderless artwork keeps playlists, albums and artists on a common grid.
class _LibraryGridTile extends StatefulWidget {
  const _LibraryGridTile({
    required this.title,
    required this.subtitle,
    required this.tracks,
    required this.onOpen,
    required this.onPlay,
    this.artist = false,
    super.key,
  });

  final String title, subtitle;
  final List<LibraryTrack> tracks;
  final VoidCallback onOpen, onPlay;
  final bool artist;

  @override
  State<_LibraryGridTile> createState() => _LibraryGridTileState();
}

class _LibraryGridTileState extends State<_LibraryGridTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final active = _hovered || _focused;
    final artist = widget.artist;
    final desktop = switch (Theme.of(context).platform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => true,
      _ => false,
    };
    final showPlay = active || !desktop;
    final move = !Motion.reduced(context);
    final label = artist
        ? tr(context, '播放歌手全部歌曲', 'Play all songs by artist')
        : tr(context, '播放专辑', 'Play album');
    final button = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: p.accent.withValues(alpha: p.isDark ? .42 : .34),
            blurRadius: 14,
            spreadRadius: -2,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: IconButton(
        tooltip: label,
        onPressed: widget.onPlay,
        icon: const Icon(Icons.play_arrow_rounded, size: 22),
        style: IconButton.styleFrom(
          shape: const CircleBorder(),
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          minimumSize: const Size.square(38),
          fixedSize: const Size.square(38),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.zero,
        ),
      ),
    );
    return Focus(
      canRequestFocus: false,
      onFocusChange: (value) => setState(() => _focused = value),
      child: TactilePress(
        onTap: widget.onOpen,
        hoverScale: 1,
        onHoverChanged: (value) => setState(() => _hovered = value),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: artist
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final side = box.biggest.shortestSide * (artist ? .92 : 1);
                    return Align(
                      alignment: artist
                          ? Alignment.center
                          : Alignment.centerLeft,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          AnimatedScale(
                            duration: Motion.duration(
                              context,
                              active ? Motion.normal : Motion.release,
                            ),
                            scale: active && move ? 1.045 : 1,
                            curve: active ? Motion.springSoft : Motion.easeOut,
                            child: RepresentativeArt(
                              tracks: widget.tracks,
                              size: side,
                              circular: artist,
                              elevated: active,
                            ),
                          ),
                          Positioned(
                            bottom: 10,
                            right: 10,
                            child: IgnorePointer(
                              ignoring: !showPlay,
                              child: AnimatedOpacity(
                                duration: Motion.duration(
                                  context,
                                  showPlay ? Motion.fast : Motion.release,
                                ),
                                curve: Motion.easeOut,
                                opacity: showPlay ? 1 : 0,
                                child: AnimatedScale(
                                  duration: Motion.duration(
                                    context,
                                    showPlay ? Motion.normal : Motion.release,
                                  ),
                                  curve: showPlay
                                      ? Motion.spring
                                      : Motion.easeOut,
                                  scale: showPlay || !move ? 1.0 : .78,
                                  child: AnimatedSlide(
                                    duration: Motion.duration(
                                      context,
                                      showPlay ? Motion.normal : Motion.release,
                                    ),
                                    curve: showPlay
                                        ? Motion.springSoft
                                        : Motion.easeOut,
                                    offset: showPlay || !move
                                        ? Offset.zero
                                        : const Offset(0, .28),
                                    child: button,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: active ? p.accentInk : p.ink,
                ),
              ),
              Text(
                widget.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollectionEmptyCard extends StatelessWidget {
  const _CollectionEmptyCard({
    required this.icon,
    required this.title,
    required this.caption,
    this.action,
  });

  final IconData icon;
  final String title;
  final String caption;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: SingleChildScrollView(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 440),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: p.accentSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, size: 22, color: p.accentInk),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: p.ink,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                caption,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.5),
              ),
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      ),
    );
  }
}
