import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'cover_store.dart';
import 'track_art.dart';

/// Tries visible group members in order, without assigning another song's
/// thumbnail to the first track's cache entry.
class RepresentativeArt extends StatefulWidget {
  const RepresentativeArt({
    required this.tracks,
    required this.size,
    required this.elevated,
    this.circular = false,
    super.key,
  }) : assert(tracks.length > 0);

  final List<LibraryTrack> tracks;
  final double size;
  final bool elevated;
  final bool circular;

  @override
  State<RepresentativeArt> createState() => _RepresentativeArtState();
}

class _RepresentativeArtState extends State<RepresentativeArt> {
  late CoverArtLoader _loader = _createLoader();
  int _revision = 0;

  @override
  void didUpdateWidget(RepresentativeArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.circular != widget.circular ||
        !listEquals(oldWidget.tracks, widget.tracks)) {
      _loader = _createLoader();
    }
  }

  CoverArtLoader _createLoader() {
    final revision = ++_revision;
    final tracks = widget.tracks;
    final artist = widget.circular;
    return (_) async {
      if (artist) {
        final folders = <String>{};
        for (final track in tracks) {
          if (!mounted || revision != _revision) return null;
          final end = track.path.lastIndexOf('/');
          if (end < 0 || !folders.add(track.path.substring(0, end))) continue;
          final bytes = await CoverStore.instance.loadArtist(track);
          if (bytes != null) return bytes;
        }
      }
      for (final track in tracks) {
        if (!mounted || revision != _revision) return null;
        final cached = TrackArt.peekCached(track.path);
        if (cached != null) return cached;
      }
      for (final track in tracks) {
        if (!mounted || revision != _revision) return null;
        final bytes = await TrackArt.loadShared(track);
        if (bytes != null) return bytes;
      }
      return null;
    };
  }

  @override
  Widget build(BuildContext context) => TrackArt(
    track: widget.tracks.first,
    loader: _loader,
    size: widget.size,
    circular: widget.circular,
    elevated: widget.elevated,
  );
}
