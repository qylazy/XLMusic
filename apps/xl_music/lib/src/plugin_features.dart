import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

import 'accounts/models.dart';
import 'design.dart';
import 'playback_popover.dart';
import 'plugin_registry.dart';

/// Only the host dispatches commands. An extension cannot receive a local
/// path, account data, global playback events or another source's tracks.
class PluginFeatures extends InheritedNotifier<PluginRegistry> {
  const PluginFeatures({
    required PluginRegistry registry,
    required this.onSearch,
    this.onSearchAlbum,
    required this.onAction,
    required super.child,
    super.key,
  }) : super(notifier: registry);

  final void Function(String query, {required bool artists}) onSearch;
  final ValueChanged<String>? onSearchAlbum;
  final void Function(
    BuildContext context,
    PluginPlatform platform,
    AccountItem track,
    PluginTrackAction action,
  )
  onAction;

  static PluginFeatures? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PluginFeatures>();

  static FeatureSet of(BuildContext context) =>
      maybeOf(context)?.notifier?.features ?? FeatureSet.empty;
}

IconData pluginFeatureIcon(String? name, IconData fallback) => switch (name) {
  'album' => Icons.album_rounded,
  'artist' => Icons.person_rounded,
  'music' => Icons.music_note_rounded,
  'heart' => Icons.favorite_rounded,
  'playlist' => Icons.queue_music_rounded,
  'history' => Icons.history_rounded,
  'search' => Icons.search_rounded,
  'queue' => Icons.format_list_numbered_rounded,
  'play' => Icons.play_arrow_rounded,
  'shuffle' => Icons.shuffle_rounded,
  'star' => Icons.star_rounded,
  'clock' => Icons.schedule_rounded,
  'copy' => Icons.copy_rounded,
  'sparkles' => Icons.auto_awesome_rounded,
  'radio' => Icons.radio_rounded,
  'next' => Icons.queue_play_next_rounded,
  'folder' => Icons.folder_outlined,
  _ => fallback,
};

typedef TrackCommand = ({String label, IconData icon, VoidCallback action});

/// A single model for narrow popovers and dedicated wide actions. Built-in
/// destructive commands stay outside the configurable set.
List<TrackCommand> trackCommands(
  BuildContext context, {
  required String title,
  required String artist,
  required String album,
  Map<String, TrackCommand> builtins = const {},
  MusicPlatform? platform,
  AccountItem? item,
}) {
  final host = PluginFeatures.maybeOf(context);
  final registry = host?.notifier;
  if (host == null || registry == null) return builtins.values.toList();
  final features = registry.features;
  final commands = <TrackCommand>[];
  for (final entry in features.compose('trackMenu', builtins.keys)) {
    if (!entry.added) {
      final original = builtins[entry.id]!;
      commands.add((
        label: entry.label ?? original.label,
        icon: pluginFeatureIcon(entry.icon, original.icon),
        action: original.action,
      ));
      continue;
    }
    final text = switch (entry.command) {
      'copy.artist' || 'search.artist' => artist,
      'copy.title' || 'search.title' => title,
      'search.album' => album,
      'copy.track' => [
        title,
        artist,
      ].where((s) => s.trim().isNotEmpty).join(' · '),
      _ => '',
    }.trim();
    if (text.isEmpty) continue;
    commands.add((
      label: entry.label!,
      icon: pluginFeatureIcon(entry.icon, Icons.music_note_rounded),
      action: () {
        if (!context.mounted || !identical(registry.features, features)) return;
        if (entry.command!.startsWith('copy.')) {
          unawaited(
            guard(context, () => Clipboard.setData(ClipboardData(text: text))),
          );
        } else {
          if (entry.command == 'search.album' && host.onSearchAlbum != null) {
            host.onSearchAlbum!(text);
          } else {
            host.onSearch(text, artists: entry.command == 'search.artist');
          }
        }
      },
    ));
  }
  if (platform is PluginPlatform &&
      item != null &&
      registry.contains(platform)) {
    for (final action in platform.actions) {
      commands.add((
        label: action.title,
        icon: Icons.library_music_outlined,
        action: () {
          if (context.mounted && registry.contains(platform)) {
            host.onAction(context, platform, item, action);
          }
        },
      ));
    }
  }
  return commands;
}

class TrackOptions extends StatelessWidget {
  const TrackOptions({required this.menu, required this.size, super.key});

  final List<TrackCommand> menu;
  final double size;

  @override
  Widget build(BuildContext context) => PlaybackPopover(
    key: const ValueKey('song-options'),
    label: tr(context, '歌曲选项', 'Track options'),
    icon: Icons.more_horiz_rounded,
    size: size,
    width: menu.any((option) => option.label.length > 8) ? 284 : 174,
    above: false,
    tooltip: true,
    preferredHeight: menu.length * actionButtonHeight + 22,
    builder: (context, dismiss) => MusicMenuList(
      items: [
        for (final option in menu)
          (
            label: option.label,
            icon: option.icon,
            selected: false,
            action: () {
              dismiss();
              option.action();
            },
          ),
      ],
    ),
  );
}
