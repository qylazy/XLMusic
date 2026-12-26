import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

import 'account_ui.dart';
import 'accounts.dart';
import 'cloud_library.dart';
import 'cloud_playback.dart';
import 'collection_page.dart';
import 'collection_store.dart';
import 'design.dart';
import 'playback.dart';
import 'plugin_features.dart';
import 'plugin_registry.dart';
import 'sources.dart' show PluginQuery;
import 'unified_music.dart';

/// The host owns the modal and the queue. The worker gets only its own action
/// id and song id. A response can supply songs, never a UI tree or command.
Future<void> showPluginTracks(
  BuildContext context, {
  required PluginPlatform platform,
  required AccountItem track,
  required PluginTrackAction action,
  required Deck deck,
  required CollectionStore store,
  required CloudPlayback cloudPlayback,
  required CloudLibrary cloudLibrary,
}) async {
  final scope = PluginFeatures.maybeOf(context);
  final registry = cloudLibrary.plugins;
  if (registry == null ||
      !registry.contains(platform) ||
      !platform.actions.contains(action)) {
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (context) {
      final panel = _ActionTracks(
        registry: registry,
        platform: platform,
        track: track,
        action: action,
        deck: deck,
        store: store,
        playback: cloudPlayback,
        library: cloudLibrary,
      );
      if (scope == null) return panel;
      return PluginFeatures(
        registry: registry,
        onSearch: (query, {required artists}) {
          Navigator.of(context).pop();
          scope.onSearch(query, artists: artists);
        },
        onAction: scope.onAction,
        child: panel,
      );
    },
  );
}

class _ActionTracks extends StatefulWidget {
  const _ActionTracks({
    required this.registry,
    required this.platform,
    required this.track,
    required this.action,
    required this.deck,
    required this.store,
    required this.playback,
    required this.library,
  });

  final PluginRegistry registry;
  final PluginPlatform platform;
  final AccountItem track;
  final PluginTrackAction action;
  final Deck deck;
  final CollectionStore store;
  final CloudPlayback playback;
  final CloudLibrary library;

  @override
  State<_ActionTracks> createState() => _ActionTracksState();
}

class _ActionTracksState extends State<_ActionTracks> {
  final _tracks = <String, CloudMusicRow>{};
  final _operation = AccountOperation();
  int? _offset = 0;
  bool _busy = false;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    widget.registry.addListener(_changed);
    unawaited(_load());
  }

  void _changed() {
    if (widget.registry.contains(widget.platform)) return;
    _operation.cancel();
    final route = ModalRoute.of(context);
    // Never pop another dialog if an extension is disabled while covered.
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  void dispose() {
    widget.registry.removeListener(_changed);
    _operation.cancel();
    super.dispose();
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
      for (final track in page.items) {
        _tracks.putIfAbsent(track.id, () => CloudMusicRow(source, track));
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
    final p = context.palette;
    return Dialog(
      key: const ValueKey('plugin-action-results'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      backgroundColor: p.canvas,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 580),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  AccountPlatformIcon(platform: widget.platform, size: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.action.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.ink,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${widget.platform.displayName} · ${widget.track.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: tr(context, '关闭', 'Close'),
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _tracks.isEmpty
                    ? Center(
                        child: _busy
                            ? const CircularProgressIndicator()
                            : Text(
                                _error
                                    ? tr(
                                        context,
                                        '未能读取平台歌曲',
                                        'Could not load tracks',
                                      )
                                    : tr(
                                        context,
                                        '没有相关歌曲',
                                        'No related tracks',
                                      ),
                              ),
                      )
                    : LayoutBuilder(
                        builder: (context, size) => UnifiedTrackList(
                          rows: _tracks.values.toList(growable: false),
                          deck: widget.deck,
                          store: widget.store,
                          wide: size.maxWidth > 560,
                          cloudPlayback: widget.playback,
                          cloudLibrary: widget.library,
                          onPlayRow: (row) =>
                              widget.playback.insertAndPlay(row, limit: 200),
                        ),
                      ),
              ),
              if (_offset != null && (_tracks.isNotEmpty || !_busy))
                TextButton(
                  onPressed: _busy ? null : _load,
                  child: Text(
                    _busy
                        ? tr(context, '载入中', 'Loading')
                        : _error
                        ? tr(context, '重试', 'Retry')
                        : tr(context, '加载更多', 'Load more'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
