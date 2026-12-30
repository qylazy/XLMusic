part of 'cloud_library.dart';

/// V2 catalog dispatch. Only a compiled account binding can call native
/// methods. External packages never receive the host's account or session.
final class PlatformCatalog {
  const PlatformCatalog(this.accounts, this.plugins);
  static const searchPageSize = 10;
  static const songBatchSize = 50;
  static const maxSongContinuations = 15;
  final AccountController accounts;
  final PluginRegistry? plugins;

  Iterable<MusicPlatform> get enabled sync* {
    for (final state in accounts.states) {
      if (state.installed && state.enabled) yield state.platform;
    }
    if (plugins case final external?) yield* external.platforms;
  }

  Iterable<CloudSource> get searchSources sync* {
    for (final platform in enabled) {
      if (platform is AccountPlatform) {
        final web = !accounts.state(platform).authorized;
        if (web && accounts.webSnapshot(platform)?.state != 'signedIn') {
          continue;
        }
        yield (platform: platform, web: web);
      } else {
        yield (platform: platform, web: false);
      }
    }
  }

  bool supportsSearch(CloudSource source, {required bool artists}) {
    final platform = source.platform;
    if (!platform.allows(artists ? 'search.artists' : 'search.tracks')) {
      return false;
    }
    return switch (platform) {
      PluginPlatform plugin => !source.web && plugins?.contains(plugin) == true,
      AccountPlatform account =>
        artists
            ? accounts.supportsArtistSearch(account, web: source.web)
            : accounts.supportsTrackSearch(account, web: source.web),
    };
  }

  // External packages may enumerate their existing playlist collections.
  // This does not grant them access to playlist search terms.
  bool supportsPlaylistSearch(CloudSource source) =>
      source.platform is AccountPlatform &&
      source.platform.allows('library.playlists') &&
      accounts.supportsPlaylistSearch(source.account, web: source.web);

  Future<AccountPage> searchPlaylists(
    CloudSource source,
    String query, {
    required int offset,
    required int limit,
    required AccountOperation cancellation,
  }) async {
    cancellation.check();
    if (!supportsPlaylistSearch(source)) throw accountCancelled;
    return accounts.searchPlaylists(
      source.account,
      query,
      web: source.web,
      offset: offset,
      limit: limit,
      search: cancellation,
    );
  }

  Future<AccountPage> query(
    CloudSource source,
    PluginQuery operation, {
    required int offset,
    int? limit,
    String? playlistId,
    String? section,
    String? query,
    AccountOperation? cancellation,
  }) async {
    cancellation?.check();
    final platform = source.platform;
    final permission = switch (operation) {
      PluginQuery.tracks
          when playlistId != null &&
              (section == 'playlists' || section == 'recommendations') =>
        'library.$section',
      PluginQuery.search => 'search.tracks',
      PluginQuery.artists => 'search.artists',
      PluginQuery.tracks ||
      PluginQuery.action => throw const FormatException('无效的曲目操作'),
      _ => 'library.${operation.name}',
    };
    if (!platform.allows(permission)) throw accountCancelled;
    if (platform is PluginPlatform) {
      final registry = plugins;
      if (source.web || registry == null || !registry.contains(platform)) {
        throw accountCancelled;
      }
      return registry.catalog(
        platform,
        operation,
        offset: offset,
        limit: limit ?? 50,
        playlistId: playlistId,
        section: section,
        query: query,
        cancellation: cancellation,
      );
    }
    final account = source.account;
    final state = accounts.state(account);
    if (!state.installed || !state.enabled) throw accountCancelled;
    final pageSize = limit ?? 20;
    if (operation == PluginQuery.search || operation == PluginQuery.artists) {
      final artists = operation == PluginQuery.artists;
      if (query == null || !supportsSearch(source, artists: artists)) {
        throw accountCancelled;
      }
      final search = artists ? accounts.searchArtists : accounts.searchTracks;
      return search(
        account,
        query,
        web: source.web,
        offset: offset,
        limit: pageSize,
        search: cancellation ?? AccountOperation(),
      );
    }
    if (source.web) {
      // Other websites are manual snapshots and cannot schedule API calls.
      if (account != AccountPlatform.qq || !accounts.hasAutomaticQqLibrary) {
        throw accountCancelled;
      }
      return switch (operation) {
        PluginQuery.tracks => accounts.qqWebsitePlaylistTracks(
          playlistId!,
          offset: offset,
          limit: pageSize,
        ),
        PluginQuery.daily => accounts.daily(
          account,
          offset: offset,
          limit: pageSize,
          web: true,
        ),
        PluginQuery.playlists ||
        PluginQuery.favorites => accounts.qqLibraryPage(
          operation.name,
          offset: offset,
          limit: pageSize,
        ),
        _ => throw accountCancelled,
      };
    }
    return switch (operation) {
      PluginQuery.tracks => accounts.tracks(
        account,
        playlistId!,
        offset: offset,
        limit: pageSize,
        fromRecommendations: section == CloudSection.recommendations.name,
      ),
      PluginQuery.playlists => accounts.playlists(
        account,
        offset: offset,
        limit: pageSize,
      ),
      PluginQuery.favorites => accounts.likes(
        account,
        offset: offset,
        limit: pageSize,
      ),
      PluginQuery.recommendations => accounts.recommendations(
        account,
        offset: offset,
        limit: pageSize,
      ),
      PluginQuery.daily => accounts.daily(
        account,
        offset: offset,
        limit: pageSize,
      ),
      _ => throw accountCancelled,
    };
  }
}
