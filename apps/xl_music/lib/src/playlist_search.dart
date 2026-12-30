import 'accounts.dart';
import 'cloud_library.dart';
import 'collection_store.dart';

/// Keeps the identity needed to open a real playlist. Names are not keys:
/// different people and platforms often use the same title.
final class PlaylistSearchResult {
  PlaylistSearchResult.local(LocalPlaylist playlist)
    : local = playlist,
      source = null,
      section = CloudSection.playlists,
      item = AccountItem(playlist.id, playlist.name, '');

  const PlaylistSearchResult.cloud(
    CloudSource this.source,
    this.item, {
    this.section = CloudSection.playlists,
  }) : local = null;

  final LocalPlaylist? local;
  final CloudSource? source;
  final CloudSection section;
  final AccountItem item;

  // QQ's owned, editorial and public search entries can refer to the same
  // playlist with different internal IDs. Keep the actionable ID on the hit.
  (CloudSource?, String) get key {
    if (source?.platform == AccountPlatform.qq && item.sourceUrl != null) {
      return (source, item.sourceUrl.toString());
    }
    return (source, item.id);
  }
}

final _spaces = RegExp(r'\s+');
String _fold(String value) => value.toLowerCase().replaceAll(_spaces, '');

/// Match local titles and loaded catalog metadata without opening any
/// playlist or sending terms to a library-only connector. Online matches may
/// use aliases or transliteration, so retain the service's ranking for them.
List<PlaylistSearchResult> matchPlaylists(
  String term, {
  required Iterable<LocalPlaylist> local,
  required Iterable<PlaylistSearchResult> library,
  required Iterable<PlaylistSearchResult> online,
}) {
  final query = _fold(term);
  if (query.isEmpty) return const [];
  final exact = <PlaylistSearchResult>[];
  final starts = <PlaylistSearchResult>[];
  final matches = <PlaylistSearchResult>[];
  final owners = <PlaylistSearchResult>[];
  final seen = <(CloudSource?, String)>{};
  void include(PlaylistSearchResult hit) {
    final title = _fold(hit.item.name);
    final target = title == query
        ? exact
        : title.startsWith(query)
        ? starts
        : title.contains(query)
        ? matches
        : _fold(hit.item.subtitle).contains(query)
        ? owners
        : null;
    if (target != null && seen.add(hit.key)) target.add(hit);
  }

  for (final playlist in local) {
    include(PlaylistSearchResult.local(playlist));
  }
  for (final hit in library) {
    include(hit);
  }
  return [
    ...exact,
    ...starts,
    ...matches,
    ...owners,
    for (final hit in online)
      if (hit.item.name.trim().isNotEmpty && seen.add(hit.key)) hit,
  ];
}
