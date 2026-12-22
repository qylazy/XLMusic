import 'accounts.dart';
import 'accounts/cloud_cover_url.dart';
import 'unified_music.dart';

// Web library items may use a canonical public song page as their ID.
// Never accept a signed media URL or a query string in its place.
final _qqSongPage = RegExp(
  r'^https://y\.qq\.com/n/ryqq_v2/songDetail/[A-Za-z0-9]{1,32}$',
);
final _unsafeId = RegExp(r'://|[?#\x00-\x1f]');
final _accountDigest = RegExp(r'^[a-f0-9]{64}$');

bool _validId(String id, MusicPlatform platform, bool web) =>
    id.isNotEmpty &&
    id.length <= (platform is PluginPlatform ? 256 : 160) &&
    (!_unsafeId.hasMatch(id) ||
        (web && platform == AccountPlatform.qq && _qqSongPage.hasMatch(id)));

/// Only display metadata and account-scoped catalog IDs survive a restart.
/// An audio grant, resolver and session file are never part of this record.
Map<String, Object?>? cloudTrackReference(
  CloudMusicRow row,
  String account,
  int durationMs,
) {
  if (!_accountDigest.hasMatch(account) ||
      !_validId(row.item.id, row.source.platform, row.source.web)) {
    return null;
  }
  final (platform: platform, web: web) = row.source;
  return {
    'platform': platform.name,
    'web': web,
    'account': account,
    'id': row.item.id,
    'title': row.title,
    'artist': row.artist,
    if (platform == AccountPlatform.kugou && row.item.kugouAlbumId != null)
      'kugouAlbumId': row.item.kugouAlbumId,
    if (row.item.album.isNotEmpty) 'album': row.item.album,
    'durationMs': durationMs > 0 ? durationMs : row.item.durationMs,
    // Plugin URLs can be ephemeral. Never persist them with playback history.
    'cover': platform is AccountPlatform
        ? cloudCoverUrl(platform, row.item.coverUrl?.toString())?.toString()
        : null,
  };
}

({CloudMusicRow row, String account})? readCloudTrackReference(
  Object? data,
  PluginPlatform? Function(String)? pluginByName,
) {
  if (data
      case {
        'platform': String name,
        'web': bool web,
        'account': String account,
        'id': String id,
        'title': String title,
        'artist': String artist,
        'cover': final cover,
      }
      when _accountDigest.hasMatch(account)) {
    final platform = switch (name) {
      'netease' when !web => AccountPlatform.netease,
      'qq' => AccountPlatform.qq,
      'kugou' when !web && RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(id) =>
        AccountPlatform.kugou,
      'soda' when !web && RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(id) =>
        AccountPlatform.soda,
      _ when !web && name.startsWith('plugin.') => pluginByName?.call(name),
      _ => null,
    };
    if (platform == null || title.isEmpty || !_validId(id, platform, web)) {
      return null;
    }
    return (
      row: CloudMusicRow(
        (platform: platform, web: web),
        AccountItem(
          id,
          title,
          artist,
          kugouAlbumId: platform == AccountPlatform.kugou
              ? kugouAlbumIdOf(data['kugouAlbumId'])
              : null,
          album: switch (data['album']) {
            String album when album.length <= 512 => album,
            _ => '',
          },
          durationMs: accountTrackDuration(data['durationMs']),
          coverUrl: platform is AccountPlatform
              ? cloudCoverUrl(platform, cover)
              : null,
        ),
      ),
      account: account,
    );
  }
  return null;
}
