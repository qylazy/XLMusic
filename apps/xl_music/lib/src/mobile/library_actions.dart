import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../account_ui.dart';
import '../accounts.dart';
import '../app_language.dart';
import '../cloud_art_preference.dart';
import '../cloud_collection.dart';
import '../cloud_library.dart';
import '../cloud_playback.dart';
import '../collection_store.dart';
import '../design.dart';
import '../diagnostic_log.dart';
import '../playback.dart';
import '../plugin_features.dart';
import '../plugin_registry.dart';
import '../sense/controller.dart';
import '../sense/recommend.dart' show senseLabelGroups;
import '../sources.dart' show PluginQuery;
import '../track_art.dart';
import '../unified_music.dart';
import 'account_mobile_channel.dart';
import 'library_local_mix.dart';
import 'neon.dart';

/// Runs an asynchronous mobile UI action and reports failures via a floating
/// Neon toast that stays clear of the dock and mini player.
Future<void> mobileGuard(
  BuildContext context,
  Future<void> Function() action, {
  String? fallbackMessage,
}) async {
  try {
    await action();
  } catch (error, stack) {
    diagnosticLog.record(
      DiagnosticEvent.actionFailed,
      error: error,
      stack: stack,
    );
    if (context.mounted) {
      showNeonToast(
        context,
        sanitizeCloudActionError(
          error,
          fallback:
              fallbackMessage ??
              (error is StateError || error is ArgumentError
                  ? error.toString()
                  : tr(context, '操作未完成，请稍后重试', 'Action failed. Try again.')),
        ),
        tone: NeonNoticeTone.danger,
      );
    }
  }
}

/// Formats total track duration for mobile headers and playlist cards.
String formatMobileLibraryDuration(
  BuildContext context,
  Iterable<LibraryTrack> tracks,
) {
  var totalMs = 0;
  for (final track in tracks) {
    if (track.durationMs > 0) totalMs += track.durationMs;
  }
  if (totalMs <= 0) return '';
  final totalSec = totalMs ~/ 1000;
  final hours = totalSec ~/ 3600;
  final minutes = (totalSec % 3600) ~/ 60;
  final seconds = totalSec % 60;
  if (hours > 0) {
    return tr(context, '$hours 小时 $minutes 分钟', '$hours hr $minutes min');
  }
  if (minutes > 0) return tr(context, '$minutes 分钟', '$minutes min');
  return tr(context, '$seconds 秒', '$seconds sec');
}

/// Public one-handed track actions bottom sheet shared by MobileLibraryPage,
/// global Now Playing, and global Search.
Future<void> showMobileTrackActions(
  BuildContext context, {
  required LibraryTrack track,
  required CollectionStore collections,
  required Deck deck,
  required CloudLibrary cloudLibrary,
  required CloudPlayback cloudPlayback,
  required SenseController sense,
  required Future<void> Function(LibraryTrack) onRemove,
  required void Function(String query, bool artists) onSearch,
  CloudMusicRow? cloudRow,
  Future<void> Function()? onRemoveFromPlaylist,
  Future<void> Function()? onRemoveFromHistory,
  VoidCallback? onMoveUp,
  VoidCallback? onMoveDown,
  bool? loadOriginalCovers,
}) {
  final effectiveCloud =
      cloudRow ?? (track is TransientTrack ? track.musicRow : null);
  final covers = loadOriginalCovers ?? CloudArtPreference.enabledOf(context);
  final accounts = cloudLibrary.accounts;
  if (effectiveCloud != null && effectiveCloud.source.canFavorite(accounts)) {
    final favPage = cloudLibrary.page(
      CloudSection.favorites,
      effectiveCloud.source,
    );
    if (!favPage.loaded && !favPage.loading && favPage.error == null) {
      unawaited(
        cloudLibrary.load(CloudSection.favorites, effectiveCloud.source),
      );
    }
  }

  return showNeonSheet<void>(
    context,
    maxHeightFraction: 0.88,
    builder: (sheetCtx) => _MobileTrackActionsSheet(
      hostContext: context,
      track: track,
      cloudRow: effectiveCloud,
      collections: collections,
      deck: deck,
      cloudLibrary: cloudLibrary,
      cloudPlayback: cloudPlayback,
      sense: sense,
      onRemove: onRemove,
      onSearch: onSearch,
      onRemoveFromPlaylist: onRemoveFromPlaylist,
      onRemoveFromHistory: onRemoveFromHistory,
      onMoveUp: onMoveUp,
      onMoveDown: onMoveDown,
      loadOriginalCovers: covers,
    ),
  );
}

class _MobileTrackActionsSheet extends StatefulWidget {
  const _MobileTrackActionsSheet({
    required this.hostContext,
    required this.track,
    required this.cloudRow,
    required this.collections,
    required this.deck,
    required this.cloudLibrary,
    required this.cloudPlayback,
    required this.sense,
    required this.onRemove,
    required this.onSearch,
    required this.loadOriginalCovers,
    this.onRemoveFromPlaylist,
    this.onRemoveFromHistory,
    this.onMoveUp,
    this.onMoveDown,
  });

  final BuildContext hostContext;
  final LibraryTrack track;
  final CloudMusicRow? cloudRow;
  final CollectionStore collections;
  final Deck deck;
  final CloudLibrary cloudLibrary;
  final CloudPlayback cloudPlayback;
  final SenseController sense;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;
  final bool loadOriginalCovers;
  final Future<void> Function()? onRemoveFromPlaylist;
  final Future<void> Function()? onRemoveFromHistory;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  State<_MobileTrackActionsSheet> createState() =>
      _MobileTrackActionsSheetState();
}

class _MobileTrackActionsSheetState extends State<_MobileTrackActionsSheet> {
  bool _favBusy = false;

  Future<void> _toggleCloudFavorite(
    CloudMusicRow row,
    bool currentlyLiked,
  ) async {
    if (_favBusy) return;
    final host = widget.hostContext;
    final accounts = widget.cloudLibrary.accounts;
    if (widget.collections.canBookmark(row)) {
      await mobileGuard(host, () async {
        await widget.collections.toggleBookmark(row);
        if (host.mounted) {
          showNeonToast(
            host,
            widget.collections.bookmarked(row)
                ? tr(host, '已收藏到本机', 'Saved to local favorites')
                : tr(host, '已取消收藏', 'Removed from favorites'),
            tone: NeonNoticeTone.success,
          );
        }
      });
      return;
    }
    if (!row.source.canFavorite(accounts)) return;
    setState(() => _favBusy = true);
    try {
      await widget.cloudLibrary.setFavorite(
        row.source,
        row.item,
        !currentlyLiked,
        canWrite: () => row.source.canFavorite(accounts),
      );
      if (host.mounted) {
        showNeonToast(
          host,
          !currentlyLiked
              ? tr(host, '已加入喜欢', 'Added to favorites')
              : tr(host, '已取消喜欢', 'Removed from favorites'),
          tone: NeonNoticeTone.success,
        );
      }
    } catch (error) {
      if (host.mounted) {
        showNeonToast(
          host,
          sanitizeCloudActionError(
            error,
            fallback: tr(host, '收藏操作失败，请重试', 'Could not update favorite'),
          ),
          tone: NeonNoticeTone.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _favBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      widget.collections,
      widget.deck,
      widget.cloudLibrary,
      widget.cloudLibrary.accounts,
      widget.sense.tags,
      widget.sense.plugins,
    ];

    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final t = context.neon;
        final row = widget.cloudRow;
        final isLocal = row == null && widget.track is! TransientTrack;
        final accounts = widget.cloudLibrary.accounts;
        final title = row?.title ?? widget.track.title;
        final artist = (row?.artist ?? widget.track.artist).trim();
        final album = (row?.item.album ?? widget.track.album).trim();
        final durationMs = row?.item.durationMs ?? widget.track.durationMs;
        final platform = row?.source.platform;

        final bool isFavorite;
        final bool canFavorite;
        final String? favoriteSubtitle;
        if (row != null) {
          if (widget.collections.canBookmark(row)) {
            isFavorite = widget.collections.bookmarked(row);
            canFavorite = true;
            favoriteSubtitle = null;
          } else if (row.source.canFavorite(accounts)) {
            final favPage = widget.cloudLibrary.page(
              CloudSection.favorites,
              row.source,
            );
            isFavorite = favPage.items.any((item) => item.id == row.item.id);
            canFavorite = !_favBusy;
            favoriteSubtitle = null;
          } else {
            isFavorite = false;
            canFavorite = false;
            favoriteSubtitle = tr(context, '只读', 'Read-only');
          }
        } else {
          isFavorite = widget.collections.isFavorite(widget.track);
          canFavorite = true;
          favoriteSubtitle = null;
        }

        final canStreamCloud =
            row != null && widget.cloudPlayback.canPlay(row.source);
        final canControlExternal =
            row != null &&
            !canStreamCloud &&
            canCloudSourceControlPlayback(accounts, row.source);
        final isManualWeb =
            row != null &&
            row.source.web &&
            !widget.cloudLibrary.isAutomaticQq(row.source);
        final catalogSong = isManualWeb
            ? MobileCatalogSong.parse(row.source.account, row.item.id)
            : null;
        final isMissingLocal =
            isLocal &&
            widget.collections.allTracks.isNotEmpty &&
            !widget.collections.indexed(widget.track.path);
        final canPlayLocal = isLocal && !isMissingLocal;

        final currentLabels = isLocal
            ? widget.sense.tags.labels(widget.track)
            : const <String>[];
        final showEditTags =
            isLocal &&
            (widget.sense.plugins.firstRecommender != null ||
                currentLabels.isNotEmpty);

        final host = widget.hostContext;
        // The modal has its own route. Resolve contributed actions against
        // the workspace that opened it, including edits to built-in commands.
        if (!host.mounted) return const SizedBox.shrink();
        final features = PluginFeatures.maybeOf(host);
        final contributed = {
          for (final entry in PluginFeatures.of(
            host,
          ).compose('trackMenu', const []))
            if (entry.added) entry.command,
        };
        final commands = trackCommands(
          host,
          title: title,
          artist: artist,
          album: album,
          builtins: {
            // Play next
            if (canPlayLocal || canStreamCloud)
              'playNext': (
                label: tr(context, '下一首播放', 'Play next'),
                icon: Icons.queue_play_next_rounded,
                action: () => unawaited(
                  mobileGuard(host, () async {
                    if (row != null) {
                      await widget.cloudPlayback.playNextRow(row);
                    } else {
                      await widget.deck.playNext(widget.track);
                    }
                    if (host.mounted) {
                      showNeonToast(
                        host,
                        tr(host, '已加入下一首播放 · $title', 'Playing next · $title'),
                        tone: NeonNoticeTone.success,
                      );
                    }
                  }),
                ),
              ),

            // Add to local playlist (local tracks only)
            if (isLocal)
              'addToPlaylist': (
                label: tr(context, '添加到本地歌单', 'Add to playlist'),
                icon: Icons.playlist_add_rounded,
                action: () => unawaited(
                  showMobileAddToPlaylistSheet(
                    host,
                    widget.collections,
                    widget.track,
                  ),
                ),
              ),

            if (widget.onMoveUp != null)
              'moveUp': (
                label: tr(context, '上移一位', 'Move up'),
                icon: Icons.arrow_upward_rounded,
                action: widget.onMoveUp!,
              ),
            if (widget.onMoveDown != null)
              'moveDown': (
                label: tr(context, '下移一位', 'Move down'),
                icon: Icons.arrow_downward_rounded,
                action: widget.onMoveDown!,
              ),
          },
        );
        final actions = <NeonActionItem>[
          for (final cmd in commands)
            NeonActionItem(label: cmd.label, icon: cmd.icon, onTap: cmd.action),
          // Append to queue
          if (canPlayLocal || canStreamCloud)
            NeonActionItem(
              label: tr(context, '加入播放队列', 'Add to queue'),
              icon: Icons.add_to_queue_rounded,
              onTap: () => unawaited(
                mobileGuard(host, () async {
                  if (row != null) {
                    if (widget.deck.current != null) {
                      await widget.cloudPlayback.appendRows([row]);
                    } else {
                      await widget.cloudPlayback.playRows(
                        [row],
                        0,
                        pickedTrack: false,
                      );
                    }
                  } else if (widget.deck.current != null) {
                    await widget.deck.appendTracks([widget.track]);
                  } else {
                    await widget.deck.openQueue([widget.track], 0);
                  }
                  if (host.mounted) {
                    showNeonToast(
                      host,
                      tr(host, '已加入播放队列', 'Added to queue'),
                      tone: NeonNoticeTone.success,
                    );
                  }
                }),
              ),
            ),

          // External playback (Spotify Connect / Apple Music) or Website
          if (canControlExternal) ...[
            NeonActionItem(
              label: tr(
                context,
                '在 ${localizedPlatformName(context, row.source.platform)} 播放',
                'Play on ${localizedPlatformName(context, row.source.platform)}',
              ),
              icon: Icons.devices_rounded,
              onTap: () => unawaited(
                mobileGuard(host, () async {
                  try {
                    await accounts.play(row.source.account, row.item.id);
                  } on AccountException catch (error) {
                    if (error.code == AccountErrorCode.noDevice &&
                        row.source.account == AccountPlatform.spotify &&
                        host.mounted) {
                      await showMobileSpotifyDeviceSheet(
                        host,
                        accounts,
                        trackId: row.item.id,
                      );
                      return;
                    }
                    rethrow;
                  }
                }),
              ),
            ),
            if (row.source.account == AccountPlatform.spotify)
              NeonActionItem(
                label: tr(
                  context,
                  '选择 Spotify Connect 设备',
                  'Choose Spotify Connect device',
                ),
                icon: Icons.speaker_group_rounded,
                onTap: () => unawaited(
                  showMobileSpotifyDeviceSheet(
                    host,
                    accounts,
                    trackId: row.item.id,
                  ),
                ),
              ),
          ],
          if (catalogSong != null)
            NeonActionItem(
              label: tr(
                context,
                '在 ${localizedPlatformName(context, catalogSong.platform)} App 中打开',
                'Open in the ${localizedPlatformName(context, catalogSong.platform)} app',
              ),
              icon: Icons.open_in_new_rounded,
              onTap: () => unawaited(
                mobileGuard(host, () async {
                  final opened = await const MobileAccountBridge()
                      .openCatalogSong(catalogSong);
                  if (host.mounted && !opened) {
                    showNeonToast(
                      host,
                      tr(
                        host,
                        '未找到能打开此歌曲的官方 App，可在官网隔离窗口查看。',
                        'The official app could not open this song. Try the isolated website.',
                      ),
                    );
                  }
                }),
              ),
            ),
          if (isManualWeb)
            NeonActionItem(
              label: tr(context, '在官网隔离窗口打开', 'Open on website'),
              icon: Icons.open_in_new_rounded,
              onTap: () => unawaited(
                mobileGuard(
                  host,
                  () =>
                      accounts.navigateWebsite(row.source.account, row.item.id),
                ),
              ),
            ),

          // Favorite / Unfavorite
          NeonActionItem(
            label: isFavorite
                ? tr(context, '取消收藏', 'Remove from favorites')
                : tr(context, '加入我喜欢的', 'Add to favorites'),
            subtitle: favoriteSubtitle,
            icon: isFavorite
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            selected: isFavorite,
            onTap: !canFavorite
                ? null
                : () {
                    if (row != null) {
                      unawaited(_toggleCloudFavorite(row, isFavorite));
                    } else {
                      unawaited(
                        mobileGuard(host, () async {
                          await widget.collections.toggleFavorite(widget.track);
                          if (host.mounted) {
                            showNeonToast(
                              host,
                              widget.collections.isFavorite(widget.track)
                                  ? tr(host, '已加入我喜欢的', 'Added to favorites')
                                  : tr(host, '已取消收藏', 'Removed from favorites'),
                              tone: NeonNoticeTone.success,
                            );
                          }
                        }),
                      );
                    }
                  },
          ),

          // Contextual playlist reorder / remove / history remove
          if (widget.onRemoveFromPlaylist != null)
            NeonActionItem(
              label: tr(context, '从当前歌单移除', 'Remove from playlist'),
              icon: Icons.playlist_remove_rounded,
              destructive: true,
              onTap: () =>
                  unawaited(mobileGuard(host, widget.onRemoveFromPlaylist!)),
            ),
          if (widget.onRemoveFromHistory != null)
            NeonActionItem(
              label: tr(context, '删除此条播放记录', 'Remove from history'),
              icon: Icons.history_toggle_off_rounded,
              destructive: true,
              onTap: () =>
                  unawaited(mobileGuard(host, widget.onRemoveFromHistory!)),
            ),

          // Find similar & Continue local mix (local tracks with audio index)
          if (canPlayLocal && widget.collections.audio != null) ...[
            NeonActionItem(
              label: tr(context, '找相似的歌', 'Find similar songs'),
              icon: Icons.graphic_eq_rounded,
              onTap: () => unawaited(
                showMobileLocalAudioSheet(
                  host,
                  widget.collections,
                  seed: widget.track,
                ),
              ),
            ),
            if (widget.deck.current?.path == widget.track.path)
              NeonActionItem(
                label: tr(context, '接着这首歌播', 'Continue from this song'),
                icon: Icons.auto_awesome_motion_rounded,
                onTap: () => unawaited(
                  showMobileLocalMixSheet(
                    host,
                    widget.collections,
                    segue: true,
                  ),
                ),
              ),
          ],

          // Edit Sense tags (local tracks when Sense installed or tagged)
          if (showEditTags)
            NeonActionItem(
              label: tr(context, '编辑音乐标签', 'Edit music tags'),
              subtitle: currentLabels.isEmpty
                  ? null
                  : currentLabels.join(' · '),
              icon: Icons.sell_outlined,
              onTap: () => unawaited(
                showMobileEditTagsSheet(host, widget.sense, widget.track),
              ),
            ),

          // Omit duplicates when a plugin places the same command above.
          if (artist.isNotEmpty && !contributed.contains('search.artist'))
            NeonActionItem(
              label: tr(context, '搜索歌手「$artist」', 'Search artist “$artist”'),
              icon: Icons.person_search_rounded,
              onTap: () => widget.onSearch(artist, true),
            ),
          if (album.isNotEmpty && !contributed.contains('search.album'))
            NeonActionItem(
              label: tr(context, '搜索专辑「$album」', 'Search album “$album”'),
              icon: Icons.album_outlined,
              onTap: () {
                final search = features?.onSearchAlbum;
                if (search != null) {
                  search(album);
                } else {
                  widget.onSearch(album, false);
                }
              },
            ),
          if (title.trim().isNotEmpty && !contributed.contains('search.title'))
            NeonActionItem(
              label: tr(context, '搜索同名歌曲', 'Search this title'),
              icon: Icons.search_rounded,
              onTap: () => widget.onSearch(title.trim(), false),
            ),

          // Copy title & artist
          if (!contributed.contains('copy.track'))
            NeonActionItem(
              label: tr(context, '复制歌名与歌手', 'Copy title & artist'),
              icon: Icons.copy_rounded,
              onTap: () {
                final text = [title, if (artist.isNotEmpty) artist].join(' - ');
                unawaited(
                  mobileGuard(host, () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (host.mounted) {
                      showNeonToast(
                        host,
                        tr(host, '已复制到剪贴板', 'Copied to clipboard'),
                      );
                    }
                  }),
                );
              },
            ),

          // Plugin platform track actions
          if (row != null &&
              platform is PluginPlatform &&
              widget.cloudLibrary.plugins?.contains(platform) == true)
            for (final action in platform.actions)
              NeonActionItem(
                label: action.title,
                subtitle: platform.displayName,
                icon: Icons.extension_outlined,
                onTap: () => unawaited(
                  showMobilePluginTracksSheet(
                    host,
                    platform: platform,
                    track: row.item,
                    action: action,
                    deck: widget.deck,
                    collections: widget.collections,
                    cloudPlayback: widget.cloudPlayback,
                    cloudLibrary: widget.cloudLibrary,
                    sense: widget.sense,
                    onRemove: widget.onRemove,
                    onSearch: widget.onSearch,
                  ),
                ),
              ),

          // Track / file info
          NeonActionItem(
            label: tr(context, '查看歌曲信息', 'Track details'),
            icon: Icons.info_outline_rounded,
            onTap: () => unawaited(
              showMobileTrackInfoSheet(
                host,
                track: widget.track,
                cloudRow: row,
                collections: widget.collections,
                cloudLibrary: widget.cloudLibrary,
                cloudPlayback: widget.cloudPlayback,
                sense: widget.sense,
              ),
            ),
          ),

          // Remove from local library (destructive with confirmation)
          if (canPlayLocal)
            NeonActionItem(
              label: tr(context, '移出本地曲库', 'Remove from library'),
              icon: Icons.delete_outline_rounded,
              destructive: true,
              onTap: () => unawaited(
                _confirmRemoveFromLibrary(host, widget.track, widget.onRemove),
              ),
            ),
        ];

        final artwork = row != null
            ? CloudPlaylistArt(
                seed: row.key.hashCode,
                platform: row.source.platform,
                coverUrl: row.item.coverUrl,
                loadOriginal: widget.loadOriginalCovers,
                size: 50,
                showBadge: false,
              )
            : TrackArt(track: widget.track, size: 50, showBadge: false);

        final subtitle = [
          artist.isEmpty ? tr(context, '未知艺术家', 'Unknown artist') : artist,
          if (album.isNotEmpty) album,
          if (durationMs > 0) clockText(Duration(milliseconds: durationMs)),
        ].join(' · ');

        final header = Row(
          spacing: 12,
          children: [
            NeonArtwork(
              image: artwork,
              seed: (row?.key ?? widget.track.path).hashCode,
              size: 50,
              radius: 12,
              cornerBadge: platform == null
                  ? null
                  : AccountPlatformIcon(platform: platform, size: 15),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.titleMedium(t).copyWith(fontSize: 16),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.bodySmall(t),
                  ),
                ],
              ),
            ),
          ],
        );

        return NeonActionSheet(header: header, actions: actions);
      },
    );
  }
}

Future<void> _confirmRemoveFromLibrary(
  BuildContext context,
  LibraryTrack track,
  Future<void> Function(LibraryTrack) onRemove,
) async {
  final confirmed = await showNeonConfirmSheet(
    context,
    title: tr(context, '移出本地曲库？', 'Remove from local library?'),
    message: tr(
      context,
      '将从本地曲库移出「${track.title}」。这不会删除设备上的原始音乐文件（已导入应用目录的副本会保留在设备存储中，随时可重新导入）。',
      '“${track.title}” will be removed from your library list. Original files on your device are not deleted.',
    ),
    confirmLabel: tr(context, '移出曲库', 'Remove'),
    cancelLabel: tr(context, '取消', 'Cancel'),
    destructive: true,
    icon: Icons.delete_outline_rounded,
  );
  if (!confirmed || !context.mounted) return;
  await mobileGuard(context, () async {
    await onRemove(track);
    if (context.mounted) {
      showNeonToast(
        context,
        tr(context, '已移出「${track.title}」', 'Removed “${track.title}”'),
      );
    }
  });
}

/// Confirms clearing playback history with transparent notice about XL Sense
/// learning data.
Future<bool> confirmMobileClearHistory(
  BuildContext context,
  CollectionStore collections,
  SenseController sense,
) async {
  final learning = sense.learning;
  final confirmed = await showNeonConfirmSheet(
    context,
    title: tr(context, '清空最近播放？', 'Clear recently played?'),
    message: learning
        ? tr(
            context,
            '将清空全部最近播放记录，并同步清理 XL Sense 的本机收听学习记录。收藏、歌单和音频文件不受影响。',
            'Clears all playback history and synced XL Sense listening records. Favorites, playlists, and audio files stay intact.',
          )
        : tr(
            context,
            '将清空全部最近播放记录。收藏、歌单和音频文件不受影响。',
            'Clears all playback history. Favorites, playlists, and audio files stay intact.',
          ),
    confirmLabel: tr(context, '清空历史', 'Clear history'),
    cancelLabel: tr(context, '取消', 'Cancel'),
    destructive: true,
    icon: Icons.delete_sweep_outlined,
  );
  if (!confirmed || !context.mounted) return false;
  await mobileGuard(context, () async {
    await collections.clearHistory();
    if (context.mounted) {
      showNeonToast(
        context,
        tr(context, '已清空最近播放记录', 'Listening history cleared'),
      );
    }
  });
  return true;
}

/// Mobile bottom sheet to create a local playlist (optionally adding [initialTrack]).
Future<String?> showMobileCreatePlaylistSheet(
  BuildContext context,
  CollectionStore store, {
  LibraryTrack? initialTrack,
}) async {
  final name = await showNeonSheet<String>(
    context,
    builder: (_) => _PlaylistNameSheet(
      title: tr(context, '新建歌单', 'New playlist'),
      subtitle: initialTrack?.title,
      hintText: tr(context, '输入歌单名称', 'Playlist name'),
      emptyError: tr(context, '请输入歌单名称', 'Enter a playlist name'),
      confirmLabel: tr(context, '创建', 'Create'),
    ),
  );
  if (name == null || !context.mounted) return null;
  await mobileGuard(context, () async {
    final beforeIds = store.playlists.map((pl) => pl.id).toSet();
    await store.createPlaylist(name);
    if (initialTrack != null) {
      final created =
          store.playlists
              .where((pl) => !beforeIds.contains(pl.id))
              .firstOrNull ??
          store.playlists.lastOrNull;
      if (created != null) {
        await store.addToPlaylist(created.id, initialTrack);
      }
    }
    if (context.mounted) {
      showNeonToast(
        context,
        initialTrack == null
            ? tr(context, '已创建歌单「$name」', 'Created “$name”')
            : tr(context, '已创建「$name」并加入歌曲', 'Created “$name” and added song'),
        tone: NeonNoticeTone.success,
      );
    }
  });
  return name;
}

/// Mobile bottom sheet to rename an existing local playlist.
Future<void> showMobileRenamePlaylistSheet(
  BuildContext context,
  CollectionStore store,
  LocalPlaylist playlist,
) async {
  final nextName = await showNeonSheet<String>(
    context,
    builder: (_) => _PlaylistNameSheet(
      title: tr(context, '重命名歌单', 'Rename playlist'),
      initialValue: playlist.name,
      hintText: tr(context, '输入新的歌单名称', 'Enter a new playlist name'),
      emptyError: tr(context, '歌单名称不能为空', 'Enter a playlist name'),
      confirmLabel: tr(context, '保存', 'Save'),
    ),
  );
  if (nextName == null || nextName == playlist.name || !context.mounted) return;
  await mobileGuard(context, () async {
    await store.renamePlaylist(playlist.id, nextName);
    if (context.mounted) {
      showNeonToast(
        context,
        tr(context, '已重命名为「$nextName」', 'Renamed to “$nextName”'),
        tone: NeonNoticeTone.success,
      );
    }
  });
}

class _PlaylistNameSheet extends StatefulWidget {
  const _PlaylistNameSheet({
    required this.title,
    required this.hintText,
    required this.emptyError,
    required this.confirmLabel,
    this.subtitle,
    this.initialValue = '',
  });

  final String title;
  final String? subtitle;
  final String hintText;
  final String emptyError;
  final String confirmLabel;
  final String initialValue;

  @override
  State<_PlaylistNameSheet> createState() => _PlaylistNameSheetState();
}

class _PlaylistNameSheetState extends State<_PlaylistNameSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = widget.emptyError);
      return;
    }
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final pad = context.neonMetrics.pagePadding;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonSheetHeader(title: widget.title, subtitle: widget.subtitle),
        Flexible(
          child: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad, 14, pad, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  TextField(
                    key: const ValueKey('mobile-playlist-name-field'),
                    controller: _controller,
                    autofocus: true,
                    maxLength: 60,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      hintText: widget.hintText,
                      errorText: _error,
                      counterText: '',
                    ),
                  ),
                  Row(
                    spacing: 10,
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(tr(context, '取消', 'Cancel')),
                        ),
                      ),
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('mobile-playlist-name-submit'),
                          onPressed: _submit,
                          child: Text(widget.confirmLabel),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Mobile confirmation sheet to delete a local playlist without touching audio files.
Future<bool> confirmMobileDeletePlaylist(
  BuildContext context,
  CollectionStore store,
  LocalPlaylist playlist,
) async {
  final confirmed = await showNeonConfirmSheet(
    context,
    title: tr(context, '删除歌单「${playlist.name}」？', 'Delete “${playlist.name}”?'),
    message: tr(
      context,
      '仅删除歌单清单，不会移出本地曲库中的歌曲或删除设备上的音频文件。',
      'Only removes the playlist list. Your library songs and files remain safe.',
    ),
    confirmLabel: tr(context, '删除歌单', 'Delete'),
    cancelLabel: tr(context, '取消', 'Cancel'),
    destructive: true,
    icon: Icons.delete_outline_rounded,
  );
  if (!confirmed || !context.mounted) return false;
  await mobileGuard(context, () async {
    await store.deletePlaylist(playlist.id);
    if (context.mounted) {
      showNeonToast(
        context,
        tr(context, '已删除歌单「${playlist.name}」', 'Deleted “${playlist.name}”'),
      );
    }
  });
  return true;
}

/// Mobile picker sheet to add [track] to an existing or newly created playlist.
Future<void> showMobileAddToPlaylistSheet(
  BuildContext context,
  CollectionStore store,
  LibraryTrack track,
) async {
  final choice = await showNeonSheet<String>(
    context,
    maxHeightFraction: 0.78,
    builder: (sheetCtx) {
      final t = sheetCtx.neon;
      final pad = sheetCtx.neonMetrics.pagePadding;
      return ListenableBuilder(
        listenable: store,
        builder: (ctx, _) {
          final playlists = store.playlists;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NeonSheetHeader(
                title: tr(ctx, '添加到本地歌单', 'Add to playlist'),
                subtitle: track.title,
                trailing: NeonPillButton(
                  label: tr(ctx, '新建', 'New'),
                  icon: Icons.add_rounded,
                  tone: NeonButtonTone.tonal,
                  compact: true,
                  onPressed: () => Navigator.of(ctx).pop('__create_new__'),
                ),
              ),
              if (playlists.isEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 24, pad, 24),
                  child: NeonEmptyState(
                    icon: Icons.queue_music_rounded,
                    title: tr(ctx, '还没有本地歌单', 'No local playlists'),
                    description: '',
                    primaryLabel: tr(ctx, '新建歌单并添加', 'Create & add'),
                    primaryIcon: Icons.add_rounded,
                    onPrimary: () => Navigator.of(ctx).pop('__create_new__'),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: EdgeInsets.fromLTRB(pad, 10, pad, 16),
                    itemCount: playlists.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final pl = playlists[i];
                      final exists = pl.tracks.any((s) => s.path == track.path);
                      return NeonPress(
                        onTap: () => Navigator.of(ctx).pop(pl.id),
                        pressedScale: 0.985,
                        haptic: NeonHapticKind.selection,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: exists ? t.accentSoft : t.surface,
                            borderRadius: NeonRadius.control,
                            border: Border.all(
                              color: exists ? t.activeBorder : t.hairline,
                              width: 0.85,
                            ),
                          ),
                          child: Row(
                            spacing: 12,
                            children: [
                              NeonArtwork(
                                image: PlaylistCollageArt(
                                  tracks: pl.tracks,
                                  seed: pl.id.hashCode,
                                  size: 42,
                                ),
                                seed: pl.id.hashCode,
                                size: 42,
                                radius: 10,
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      pl.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: NeonTypography.bodyLarge(t),
                                    ),
                                    Text(
                                      tr(
                                        ctx,
                                        '${pl.tracks.length} 首歌曲',
                                        englishCount(pl.tracks.length, 'track'),
                                      ),
                                      style: NeonTypography.bodySmall(t),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                exists
                                    ? Icons.check_circle_rounded
                                    : Icons.add_circle_outline_rounded,
                                size: 22,
                                color: exists ? t.accentInk : t.muted,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          );
        },
      );
    },
  );
  if (choice == null || !context.mounted) return;
  if (choice == '__create_new__') {
    await showMobileCreatePlaylistSheet(context, store, initialTrack: track);
    return;
  }
  final target = store.playlists.where((pl) => pl.id == choice).firstOrNull;
  if (target == null) return;
  if (target.tracks.any((t) => t.path == track.path)) {
    showNeonToast(
      context,
      tr(
        context,
        '「${track.title}」已在歌单「${target.name}」中',
        '“${track.title}” is already in “${target.name}”',
      ),
    );
    return;
  }
  await mobileGuard(context, () async {
    await store.addToPlaylist(target.id, track);
    if (context.mounted) {
      showNeonToast(
        context,
        tr(context, '已添加到歌单「${target.name}」', 'Added to “${target.name}”'),
        tone: NeonNoticeTone.success,
      );
    }
  });
}

/// Mobile searchable multi-toggle sheet to add/remove tracks in [playlist].
Future<void> showMobileAddTracksToPlaylistSheet(
  BuildContext context,
  CollectionStore store,
  LocalPlaylist playlist,
) => showNeonSheet<void>(
  context,
  maxHeightFraction: 0.90,
  builder: (_) => _AddTracksSheet(store: store, playlist: playlist),
);

class _AddTracksSheet extends StatefulWidget {
  const _AddTracksSheet({required this.store, required this.playlist});

  final CollectionStore store;
  final LocalPlaylist playlist;

  @override
  State<_AddTracksSheet> createState() => _AddTracksSheetState();
}

class _AddTracksSheetState extends State<_AddTracksSheet> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;

    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final latest = widget.store.playlists
            .where((pl) => pl.id == widget.playlist.id)
            .firstOrNull;
        final existing = {
          if (latest != null)
            for (final track in latest.tracks) track.path,
        };
        final q = _query.trim().toLowerCase();
        final candidates = widget.store.allTracks.where((track) {
          if (q.isEmpty) return true;
          return track.title.toLowerCase().contains(q) ||
              track.artist.toLowerCase().contains(q) ||
              track.album.toLowerCase().contains(q);
        }).toList();

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: tr(context, '添加歌曲', 'Add songs'),
              subtitle: latest?.name ?? widget.playlist.name,
              trailing: NeonPillButton(
                label: tr(context, '完成', 'Done'),
                compact: true,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 10, pad, 8),
              child: NeonSearchField(
                controller: _search,
                hintText: tr(
                  context,
                  '搜索曲库中的歌曲、歌手或专辑',
                  'Search songs, artists, or albums',
                ),
                onChanged: (v) => setState(() => _query = v),
                onClear: () => setState(() => _query = ''),
              ),
            ),
            Expanded(
              child: candidates.isEmpty
                  ? NeonEmptyState(
                      icon: Icons.music_off_rounded,
                      title: widget.store.allTracks.isEmpty
                          ? tr(context, '本地曲库暂无歌曲', 'No local songs yet')
                          : tr(context, '没有匹配的歌曲', 'No matching songs'),
                      description: widget.store.allTracks.isEmpty
                          ? tr(context, '请先导入本地音乐', 'Import local music first')
                          : tr(context, '换一个关键词试试', 'Try another search term'),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.fromLTRB(pad, 2, pad, 16),
                      itemCount: candidates.length,
                      itemBuilder: (context, i) {
                        final track = candidates[i];
                        final added = existing.contains(track.path);
                        final artist = track.artist.trim().isEmpty
                            ? tr(context, '未知艺术家', 'Unknown artist')
                            : track.artist.trim();
                        return NeonTrackTile(
                          key: ValueKey('add_track_${track.path}'),
                          title: track.title,
                          subtitle: artist,
                          artwork: TrackArt(
                            track: track,
                            size: 48,
                            showBadge: false,
                          ),
                          artworkSeed: track.path.hashCode,
                          trailing: Icon(
                            added
                                ? Icons.check_circle_rounded
                                : Icons.add_circle_outline_rounded,
                            size: 22,
                            color: added ? t.accentInk : t.muted,
                          ),
                          onTap: () => unawaited(
                            mobileGuard(
                              context,
                              () => added
                                  ? widget.store.removeFromPlaylist(
                                      widget.playlist.id,
                                      track,
                                    )
                                  : widget.store.addToPlaylist(
                                      widget.playlist.id,
                                      track,
                                    ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// Mobile sheet to edit on-device XL Sense music tags for a local track.
Future<void> showMobileEditTagsSheet(
  BuildContext context,
  SenseController sense,
  LibraryTrack track,
) async {
  final selected = sense.tags.labels(track).toSet();
  final groupTitles = <String, (String, String)>{
    'genre': ('曲风', 'Genre'),
    'language': ('语种', 'Language'),
    'mood': ('情绪', 'Mood'),
    'scene': ('场景', 'Scene'),
    'melody': ('旋律', 'Melody'),
    'voice': ('人声', 'Vocals'),
    'arrangement': ('编曲', 'Arrangement'),
    'theme': ('主题', 'Theme'),
    'decade': ('年代', 'Decade'),
  };

  final saved = await showNeonSheet<bool>(
    context,
    maxHeightFraction: 0.88,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (ctx, update) {
        final t = ctx.neon;
        final pad = ctx.neonMetrics.pagePadding;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: tr(ctx, '编辑音乐标签', 'Edit music tags'),
              subtitle: track.title,
              trailing: NeonPillButton(
                label: tr(ctx, '保存', 'Save'),
                compact: true,
                onPressed: () => Navigator.of(ctx).pop(true),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, 10, pad, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 14,
                  children: [
                    for (final entry in senseLabelGroups.entries)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          Text(
                            groupTitles[entry.key] == null
                                ? entry.key
                                : tr(
                                    ctx,
                                    groupTitles[entry.key]!.$1,
                                    groupTitles[entry.key]!.$2,
                                  ),
                            style: NeonTypography.labelSmall(t)
                                .copyWith(color: t.muted),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final tag in entry.value)
                                if (tag != '纯音乐' || entry.key == 'genre')
                                  NeonChip(
                                    label: tag,
                                    selected: selected.contains(tag),
                                    onTap: () => update(() {
                                      if (!selected.remove(tag)) {
                                        selected.add(tag);
                                      }
                                    }),
                                  ),
                            ],
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  if (saved == true && context.mounted) {
    await mobileGuard(context, () async {
      await sense.tags.setLabels(track, selected.toList());
      if (context.mounted) {
        showNeonToast(
          context,
          tr(context, '已保存音乐标签', 'Music tags saved'),
          tone: NeonNoticeTone.success,
        );
      }
    });
  }
}

/// Mobile sheet showing detailed track & file metadata.
Future<void> showMobileTrackInfoSheet(
  BuildContext context, {
  required LibraryTrack track,
  CloudMusicRow? cloudRow,
  required CollectionStore collections,
  required CloudLibrary cloudLibrary,
  required CloudPlayback cloudPlayback,
  required SenseController sense,
}) async {
  int? fileSizeBytes;
  if (cloudRow == null && track is! TransientTrack) {
    try {
      final stat = await File(track.path).stat();
      if (stat.type == FileSystemEntityType.file) fileSizeBytes = stat.size;
    } on FileSystemException {
      fileSizeBytes = null;
    }
  }
  if (!context.mounted) return;

  final title = cloudRow?.title ?? track.title;
  final artist = (cloudRow?.artist ?? track.artist).trim();
  final album = (cloudRow?.item.album ?? track.album).trim();
  final durationMs = cloudRow?.item.durationMs ?? track.durationMs;
  final isLocal = cloudRow == null && track is! TransientTrack;
  final ext = isLocal
      ? p.extension(track.path).replaceFirst('.', '').toUpperCase()
      : '';
  final tags = isLocal ? sense.tags.labels(track) : const <String>[];
  final inPlaylists = isLocal
      ? collections.playlists
            .where((pl) => pl.tracks.any((s) => s.path == track.path))
            .map((pl) => pl.name)
            .toList()
      : const <String>[];

  String formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  await showNeonSheet<void>(
    context,
    maxHeightFraction: 0.85,
    builder: (ctx) {
      final pad = ctx.neonMetrics.pagePadding;
      final sourceName = cloudRow != null
          ? cloudLibrary.label(cloudRow.source)
          : tr(ctx, '本机曲库', 'Local library');
      final playbackCapability = cloudRow == null
          ? tr(ctx, '本地离线解码播放', 'Offline local playback')
          : cloudPlayback.canPlay(cloudRow.source)
          ? tr(ctx, '应用内直连音频播放', 'In-app streaming playback')
          : canCloudSourceControlPlayback(
              cloudLibrary.accounts,
              cloudRow.source,
            )
          ? tr(ctx, '外部设备遥控播放', 'External device playback control')
          : tr(ctx, '仅浏览，不支持应用内播放', 'Browse only');

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NeonSheetHeader(
            title: tr(ctx, '歌曲信息', 'Track details'),
            subtitle: title,
            trailing: NeonIconPill(
              icon: Icons.close_rounded,
              tooltip: tr(ctx, '关闭', 'Close'),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(pad, 12, pad, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  NeonGroupCard(
                    dividerIndent: 16,
                    children: [
                      NeonListRow(
                        title: tr(ctx, '歌名', 'Title'),
                        subtitle: title,
                        onTap: () => unawaited(
                          Clipboard.setData(ClipboardData(text: title)),
                        ),
                      ),
                      NeonListRow(
                        title: tr(ctx, '歌手', 'Artist'),
                        subtitle: artist.isEmpty
                            ? tr(ctx, '未知艺术家', 'Unknown artist')
                            : artist,
                      ),
                      NeonListRow(
                        title: tr(ctx, '专辑', 'Album'),
                        subtitle: album.isEmpty
                            ? tr(ctx, '未知专辑', 'Unknown album')
                            : album,
                      ),
                      if (durationMs > 0)
                        NeonListRow(
                          title: tr(ctx, '时长', 'Duration'),
                          valueText: clockText(
                            Duration(milliseconds: durationMs),
                          ),
                        ),
                      NeonListRow(
                        title: tr(ctx, '来源', 'Source'),
                        subtitle: '$sourceName · $playbackCapability',
                      ),
                      if (cloudRow != null && cloudRow.item.versionUnavailable)
                        NeonListRow(
                          title: tr(ctx, '可用性', 'Availability'),
                          subtitle: tr(
                            ctx,
                            '平台标记该版本暂不可播放',
                            'Marked unavailable by service',
                          ),
                          destructive: true,
                        ),
                    ],
                  ),
                  if (isLocal)
                    NeonGroupCard(
                      title: tr(ctx, '本地文件与整理', 'Local file & metadata'),
                      dividerIndent: 16,
                      children: [
                        if (ext.isNotEmpty)
                          NeonListRow(
                            title: tr(ctx, '音频格式', 'Format'),
                            valueText: fileSizeBytes != null
                                ? '$ext · ${formatBytes(fileSizeBytes)}'
                                : ext,
                          ),
                        NeonListRow(
                          title: tr(ctx, '文件路径', 'File path'),
                          subtitle: track.path,
                          trailing: Icon(
                            Icons.copy_rounded,
                            size: 16,
                            color: ctx.neon.subtle,
                          ),
                          onTap: () {
                            unawaited(
                              Clipboard.setData(
                                ClipboardData(text: track.path),
                              ),
                            );
                            showNeonToast(
                              ctx,
                              tr(ctx, '已复制路径', 'File path copied'),
                            );
                          },
                        ),
                        if (inPlaylists.isNotEmpty)
                          NeonListRow(
                            title: tr(ctx, '所属歌单', 'In playlists'),
                            subtitle: inPlaylists.join(' · '),
                          ),
                        if (tags.isNotEmpty)
                          NeonListRow(
                            title: tr(ctx, '音乐标签', 'Music tags'),
                            subtitle: tags.join(' · '),
                          ),
                      ],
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

/// Mobile Spotify Connect device picker sheet.
Future<void> showMobileSpotifyDeviceSheet(
  BuildContext context,
  AccountController accounts, {
  String? trackId,
}) => showNeonSheet<void>(
  context,
  maxHeightFraction: 0.72,
  builder: (_) =>
      _MobileSpotifyDeviceSheet(accounts: accounts, trackId: trackId),
);

class _MobileSpotifyDeviceSheet extends StatefulWidget {
  const _MobileSpotifyDeviceSheet({required this.accounts, this.trackId});

  final AccountController accounts;
  final String? trackId;

  @override
  State<_MobileSpotifyDeviceSheet> createState() =>
      _MobileSpotifyDeviceSheetState();
}

class _MobileSpotifyDeviceSheetState extends State<_MobileSpotifyDeviceSheet> {
  List<AccountDevice> _devices = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDevices());
  }

  Future<void> _loadDevices() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final devices = await widget.accounts.playbackDevices(
        AccountPlatform.spotify,
      );
      if (mounted) {
        setState(() {
          _devices = devices;
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = sanitizeCloudActionError(
            error,
            fallback: tr(
              context,
              '无法获取 Spotify 设备，请先打开 Spotify 应用后刷新',
              'Could not fetch Spotify devices. Open Spotify and refresh.',
            ),
          );
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonSheetHeader(
          title: tr(context, 'Spotify Connect 设备', 'Spotify Connect devices'),
          trailing: NeonIconPill(
            icon: Icons.refresh_rounded,
            tooltip: tr(context, '刷新设备', 'Refresh devices'),
            onPressed: _loading ? null : () => unawaited(_loadDevices()),
          ),
        ),
        if (_loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: t.accent,
              ),
            ),
          )
        else if (_error != null)
          Padding(
            padding: EdgeInsets.all(pad),
            child: NeonEmptyState(
              icon: Icons.devices_other_rounded,
              title: tr(context, '未获取到设备', 'Could not load devices'),
              description: _error!,
              primaryLabel: tr(context, '刷新设备', 'Refresh'),
              onPrimary: () => unawaited(_loadDevices()),
            ),
          )
        else if (_devices.isEmpty)
          Padding(
            padding: EdgeInsets.all(pad),
            child: NeonEmptyState(
              icon: Icons.speaker_group_outlined,
              title: tr(context, '没有检测到活动设备', 'No active devices'),
              description: tr(
                context,
                '请先在本机或其他设备上打开 Spotify 客户端，然后点击刷新。',
                'Open Spotify on this phone or another device, then tap Refresh.',
              ),
              primaryLabel: tr(context, '刷新设备', 'Refresh'),
              onPrimary: () => unawaited(_loadDevices()),
            ),
          )
        else
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              padding: EdgeInsets.fromLTRB(pad, 10, pad, 16),
              itemCount: _devices.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final device = _devices[i];
                return NeonListRow(
                  title: device.name,
                  subtitle: device.type,
                  icon: device.active
                      ? Icons.speaker_rounded
                      : Icons.devices_rounded,
                  trailing: device.active
                      ? NeonStatusPill(
                          label: tr(context, '当前活动', 'Active'),
                          tone: NeonStatusTone.success,
                          compact: true,
                        )
                      : null,
                  onTap: widget.trackId == null
                      ? null
                      : () async {
                          final nav = Navigator.of(context);
                          await mobileGuard(context, () async {
                            await widget.accounts.play(
                              AccountPlatform.spotify,
                              widget.trackId!,
                              deviceId: device.id,
                            );
                            if (context.mounted) {
                              nav.pop();
                              showNeonToast(
                                context,
                                tr(
                                  context,
                                  '已在「${device.name}」开始播放',
                                  'Playing on “${device.name}”',
                                ),
                                tone: NeonNoticeTone.success,
                              );
                            }
                          });
                        },
                );
              },
            ),
          ),
      ],
    );
  }
}

/// Mobile bottom sheet for plugin platform track actions (e.g. related tracks).
Future<void> showMobilePluginTracksSheet(
  BuildContext context, {
  required PluginPlatform platform,
  required AccountItem track,
  required PluginTrackAction action,
  required Deck deck,
  required CollectionStore collections,
  required CloudPlayback cloudPlayback,
  required CloudLibrary cloudLibrary,
  required SenseController sense,
  required Future<void> Function(LibraryTrack) onRemove,
  required void Function(String query, bool artists) onSearch,
}) {
  final registry = cloudLibrary.plugins;
  if (registry == null ||
      !registry.contains(platform) ||
      !platform.actions.contains(action)) {
    return Future<void>.value();
  }
  return showNeonSheet<void>(
    context,
    maxHeightFraction: 0.90,
    builder: (_) => _MobilePluginTracksSheet(
      registry: registry,
      platform: platform,
      track: track,
      action: action,
      deck: deck,
      collections: collections,
      cloudPlayback: cloudPlayback,
      cloudLibrary: cloudLibrary,
      sense: sense,
      onRemove: onRemove,
      onSearch: onSearch,
    ),
  );
}

class _MobilePluginTracksSheet extends StatefulWidget {
  const _MobilePluginTracksSheet({
    required this.registry,
    required this.platform,
    required this.track,
    required this.action,
    required this.deck,
    required this.collections,
    required this.cloudPlayback,
    required this.cloudLibrary,
    required this.sense,
    required this.onRemove,
    required this.onSearch,
  });

  final PluginRegistry registry;
  final PluginPlatform platform;
  final AccountItem track;
  final PluginTrackAction action;
  final Deck deck;
  final CollectionStore collections;
  final CloudPlayback cloudPlayback;
  final CloudLibrary cloudLibrary;
  final SenseController sense;
  final Future<void> Function(LibraryTrack) onRemove;
  final void Function(String query, bool artists) onSearch;

  @override
  State<_MobilePluginTracksSheet> createState() =>
      _MobilePluginTracksSheetState();
}

class _MobilePluginTracksSheetState extends State<_MobilePluginTracksSheet> {
  final _tracks = <String, CloudMusicRow>{};
  final _operation = AccountOperation();
  int? _offset = 0;
  bool _busy = false;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    widget.registry.addListener(_onRegistryChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.registry.removeListener(_onRegistryChanged);
    _operation.cancel();
    super.dispose();
  }

  void _onRegistryChanged() {
    if (widget.registry.contains(widget.platform)) return;
    _operation.cancel();
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _load() async {
    final offset = _offset;
    if (offset == null || _busy) return;
    setState(() {
      _busy = true;
      _error = false;
    });
    try {
      final page = await widget.registry.catalog(
        widget.platform,
        PluginQuery.action,
        trackId: widget.track.id,
        actionId: widget.action.id,
        offset: offset,
        cancellation: _operation,
      );
      if (!mounted || !widget.registry.contains(widget.platform)) return;
      final source = (platform: widget.platform, web: false);
      for (final item in page.items) {
        _tracks.putIfAbsent(item.id, () => CloudMusicRow(source, item));
      }
      _offset = page.nextOffset;
    } catch (_) {
      _error = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = context.neonMetrics.pagePadding;
    final rows = _tracks.values.toList(growable: false);
    final covers = CloudArtPreference.enabledOf(context);

    return Column(
      key: const ValueKey('mobile-plugin-action-results'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonSheetHeader(
          leading: AccountPlatformIcon(platform: widget.platform, size: 28),
          title: widget.action.title,
          subtitle: '${widget.platform.displayName} · ${widget.track.name}',
          trailing: NeonIconPill(
            icon: Icons.close_rounded,
            tooltip: tr(context, '关闭', 'Close'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        Expanded(
          child: rows.isEmpty
              ? _busy
                    ? const Center(child: CircularProgressIndicator())
                    : NeonEmptyState(
                        icon: _error
                            ? Icons.cloud_off_rounded
                            : Icons.music_note_rounded,
                        title: _error
                            ? tr(context, '未能读取平台歌曲', 'Could not load tracks')
                            : tr(context, '没有相关歌曲', 'No related tracks'),
                        description: '',
                        primaryLabel: _error
                            ? tr(context, '重试', 'Retry')
                            : null,
                        onPrimary: _error ? () => unawaited(_load()) : null,
                      )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(pad, 6, pad, 14),
                  itemCount: rows.length + (_offset != null ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == rows.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Center(
                          child: NeonPillButton(
                            label: _busy
                                ? tr(context, '载入中', 'Loading')
                                : _error
                                ? tr(context, '重试', 'Retry')
                                : tr(context, '加载更多', 'Load more'),
                            tone: NeonButtonTone.secondary,
                            compact: true,
                            loading: _busy,
                            onPressed: _busy ? null : () => unawaited(_load()),
                          ),
                        ),
                      );
                    }
                    final row = rows[i];
                    final item = row.item;
                    final current = widget.cloudPlayback.matchesRow(
                      row,
                      widget.deck.current,
                    );
                    return NeonTrackTile(
                      title: item.name,
                      subtitle: item.subtitle,
                      artwork: CloudPlaylistArt(
                        seed: row.key.hashCode,
                        platform: widget.platform,
                        coverUrl: item.coverUrl,
                        loadOriginal: covers,
                        size: 48,
                        showBadge: false,
                      ),
                      artworkSeed: row.key.hashCode,
                      durationText: item.durationMs > 0
                          ? clockText(Duration(milliseconds: item.durationMs))
                          : null,
                      isCurrent: current,
                      isPlaying: current && widget.deck.playing,
                      position: widget.deck.position,
                      onTap: () => unawaited(
                        mobileGuard(
                          context,
                          () => widget.cloudPlayback.insertAndPlay(
                            row,
                            limit: 200,
                          ),
                        ),
                      ),
                      onMore: () => unawaited(
                        showMobileTrackActions(
                          context,
                          track: LibraryTrack(
                            path: row.key,
                            title: item.name,
                            artist: item.subtitle,
                            album: item.album,
                            durationMs: item.durationMs,
                          ),
                          cloudRow: row,
                          collections: widget.collections,
                          deck: widget.deck,
                          cloudLibrary: widget.cloudLibrary,
                          cloudPlayback: widget.cloudPlayback,
                          sense: widget.sense,
                          onRemove: widget.onRemove,
                          onSearch: widget.onSearch,
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
