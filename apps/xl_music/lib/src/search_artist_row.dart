import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts.dart';
import 'cloud_collection_art.dart';
import 'cloud_library.dart';
import 'design.dart';
import 'music_row_ui.dart';
import 'representative_art.dart';

class SearchArtistRow extends StatelessWidget {
  const SearchArtistRow({
    required this.artist,
    required this.source,
    required this.sourceLabel,
    required this.localTracks,
    required this.onTap,
    super.key,
  });

  final AccountItem artist;
  final CloudSource? source;
  final String sourceLabel;
  final List<LibraryTrack>? localTracks;
  final VoidCallback onTap;

  Widget _portrait(BuildContext context) {
    const size = 44.0;
    final origin = source;
    if (origin != null && artist.coverUrl != null) {
      return ClipOval(
        child: CloudPlaylistArt(
          platform: origin.platform,
          isWeb: origin.web,
          coverUrl: artist.coverUrl,
          seed: artist.id.hashCode,
          showBadge: false,
          size: size,
        ),
      );
    }
    final tracks = localTracks;
    if (tracks != null && tracks.isNotEmpty) {
      return RepresentativeArt(
        tracks: tracks,
        size: size,
        elevated: false,
        circular: true,
      );
    }
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: context.palette.accentSoft,
      foregroundColor: context.palette.accentInk,
      child: const Icon(Icons.person_outline_rounded),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final subtitle = [
      musicPlatformName(source?.platform),
      if (artist.subtitle.trim().isNotEmpty) artist.subtitle.trim(),
    ].join(' · ');
    return MusicRowSurface(
      onTap: onTap,
      builder: (hovered, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: musicRowDecoration(p, hovered, focused),
        child: Row(
          children: [
            _portrait(context),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MusicTrackTitle(
                    title: artist.name,
                    color: p.ink,
                    sourceLabel: sourceLabel,
                    platform: source?.platform,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: p.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right_rounded, size: 20, color: p.muted),
          ],
        ),
      ),
    );
  }
}
