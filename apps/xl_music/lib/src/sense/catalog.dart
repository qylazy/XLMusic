import 'dart:async';

import 'package:flutter/foundation.dart';

import '../accounts.dart';
import '../cloud_library.dart';
import '../cloud_playback.dart';
import '../collection_store.dart';
import '../playback.dart';
import '../sources.dart';
import '../unified_music.dart';
import 'models.dart';
import 'recommend.dart';
import 'tags.dart';

typedef SearchConsent = Future<bool> Function(
  List<String> terms,
  List<String> platforms,
);

// Track and account items are immutable. Reuse classification across snapshots
// without retaining removed tracks or caching mutable favorites and corrections.
final _metadataIndex = Expando<List<String>>();

/// Always bind candidate data to the authenticated account that supplied it.
class SenseCatalog {
  SenseCatalog(this.store, this.cloud, this.player, this.labels);
  final CollectionStore store;
  final CloudLibrary cloud;
  final CloudPlayback player;
  final SenseTags labels;
  final rows = <String, MusicRow>{};
  final favorites = <String>{};
  final playlists = <String>{};
  final recent = <String>{};
  final discovered = <String>{};
  int failures = 0, sampledPages = 0, sampledItems = 0;
  List<String> searchTerms = const [], searchedPlatforms = const [];
  int returned = 0;

  Set<CloudSource> get sources => {
    for (final section in CloudSection.values) ...cloud.sources(section),
    ...cloud.catalog.searchSources,
  }.where((s) => player.historyAccount(s) != null).toSet();

  Map<CloudSource, String> get owners => {
    for (final s in sources) s: player.historyAccount(s)!,
  };

  String? key(MusicRow row) {
    if (!player.canQueue(row)) return null;
    if (row is LocalMusicRow) return senseTrackId(row.track);
    final remote = row as CloudMusicRow;
    final account = player.historyAccount(remote.source);
    return account == null ? null : senseCloudId(remote, account);
  }

  void snapshot({
    bool includeHistory = true,
    bool includePlatforms = true,
    bool portrait = false,
  }) {
    final localIds = <String, String>{};
    for (final track in store.allTracks) {
      final id = senseTrackId(track);
      if (id == null) continue;
      rows[id] = LocalMusicRow(track);
      localIds[track.path] = id;
    }
    for (final track in store.favorites) {
      if (localIds[track.path] case final id?) favorites.add(id);
    }
    if (includePlatforms) {
      for (final row in store.bookmarks) {
        if (_add(row.source, row.item) case final id?) favorites.add(id);
      }
    }
    for (final playlist in store.playlists) {
      for (final track in playlist.tracks) {
        if (localIds[track.path] case final id?) playlists.add(id);
      }
    }
    for (final s in sources) {
      if (!includePlatforms) break;
      if (!portrait) {
        for (final item in cloud.matchingTracks(s, '')) {
          _add(s, item);
        }
      }
      for (final item in cloud.page(CloudSection.favorites, s).items) {
        if (_add(s, item) case final id?) favorites.add(id);
      }
      if (portrait) continue;
      for (final item in cloud.page(CloudSection.daily, s).items) {
        _add(s, item);
      }
    }
    if (includeHistory && store.historyEnabled) {
      for (final row in store.historyRows) {
        if (!includePlatforms && row is CloudMusicRow) continue;
        final id = key(row);
        if (id == null) continue;
        recent.add(id);
        rows.putIfAbsent(id, () => row);
      }
    }
    if (portrait) return;
    for (final track in player.deck.tracks.whereType<TransientTrack>()) {
      final row = track.musicRow;
      final id = senseTrackId(track);
      if (row != null && id != null && key(row) == id) {
        rows.putIfAbsent(id, () => row);
      }
    }
  }

  /// Keep confirmed search results in memory for the current mix only.
  Map<String, MusicRow> get discoveries => {
    for (final id in discovered) id: rows[id]!,
  };

  void reuse(Map<String, MusicRow> matches) {
    for (final entry in matches.entries) {
      if (key(entry.value) != entry.key) continue;
      rows.putIfAbsent(entry.key, () => entry.value);
      discovered.add(entry.key);
    }
  }

  String? _add(CloudSource source, AccountItem item) {
    if (item.name.trim().isEmpty || item.id.trim().isEmpty) return null;
    final row = CloudMusicRow(source, item);
    final id = key(row);
    if (id != null) rows[id] = row;
    return id;
  }

  Future<CloudPage> _page(
    AccountOperation op,
    CloudSection section,
    CloudSource source, {
    String? playlistId,
    bool all = false,
  }) async {
    final cached = cloud.page(section, source, playlistId: playlistId);
    await op
        .wait(
          all
              ? cloud.loadAll(section, source, playlistId: playlistId)
              : cloud.load(
                  section,
                  source,
                  playlistId: playlistId,
                  refresh: cached.error != null,
                ),
        )
        .timeout(Duration(seconds: all ? 120 : 5));
    op.check();
    final page = cloud.page(section, source, playlistId: playlistId);
    if (page.error != null || (all && (page.hasMore || !page.loaded))) {
      failures++;
    } else {
      sampledPages++;
      sampledItems += page.items.length;
    }
    return page;
  }

  // Use a platform's own daily feed, never submit listening history as search terms.
  Future<void> loadDailySources(AccountOperation op) async {
    await Future.wait(
      sources.map((source) async {
        final account = owners[source];
        for (final section in [CloudSection.favorites, CloudSection.daily]) {
          op.check();
          if (account == null || account != player.historyAccount(source)) {
            return;
          }
          if (!cloud.sources(section).contains(source)) continue;
          try {
            await _page(
              op,
              section,
              source,
              all: section == CloudSection.favorites,
            );
          } catch (_) {
            op.check();
            failures++;
          }
        }
      }),
    );
  }

  /// Only explicitly requested platform imports enumerate all playlists.
  /// Existing full pages and opened playlist details remain available.
  Future<void> refresh(
    AccountOperation op, {
    bool includeDaily = true,
    bool allFavorites = false,
    bool fullLibrary = false,
  }) async {
    await Future.wait(
      sources.map((s) async {
        final owner = player.historyAccount(s);
        for (final section in [
          CloudSection.favorites,
          if (includeDaily) CloudSection.daily,
          CloudSection.playlists,
        ]) {
          op.check();
          if (player.historyAccount(s) != owner ||
              !cloud.sources(section).contains(s)) {
            continue;
          }
          try {
            final page = await _page(
              op,
              section,
              s,
              all:
                  (allFavorites && section == CloudSection.favorites) ||
                  (fullLibrary && section != CloudSection.daily),
            );
            if (section == CloudSection.playlists) {
              for (final playlist
                  in fullLibrary ? page.items : page.items.take(2)) {
                op.check();
                if (player.historyAccount(s) != owner) break;
                final tracks = await _page(
                  op,
                  section,
                  s,
                  playlistId: playlist.id,
                  all: fullLibrary,
                );
                if (player.historyAccount(s) != owner) break;
                for (final item in tracks.items) {
                  if (_add(s, item) case final id?) playlists.add(id);
                }
              }
            }
          } catch (_) {
            op.check();
            failures++;
            break;
          }
        }
      }),
    );
  }

  /// Search only approved credits. Keep one operation per provider in flight.
  Future<void> resolveCredits(
    List<String> terms,
    AccountOperation op,
    SearchConsent approve,
    bool Function(String term, AccountItem item) matches,
    bool Function() valid,
    void Function(String platform, String term, int matched, int total)
    progress,
  ) async {
    final before = owners;
    final platforms = cloud.catalog.searchSources
        .where(
          (s) =>
              before.containsKey(s) &&
              cloud.catalog.supportsSearch(s, artists: false),
        )
        .toList();
    if (terms.isEmpty || platforms.isEmpty) return;
    final names = platforms.map((s) => s.title(cloud.accounts)).toList();
    if (!await approve(List.unmodifiable(terms), names)) return;
    void check() {
      op.check();
      if (!valid() || !mapEquals(before, owners)) throw StateError('来源已变更');
    }

    check();
    searchTerms = [...searchTerms, ...terms];
    searchedPlatforms = names;

    var remaining = terms.toList();
    var matched = 0;
    for (
      var pass = 0;
      pass < platforms.length && remaining.isNotEmpty;
      pass++
    ) {
      final found = <String>{};
      await Future.wait([
        for (final (index, source) in platforms.indexed)
          () async {
            for (final term in remaining) {
              if ((terms.indexOf(term) + pass) % platforms.length != index) {
                continue;
              }
              check();

              progress(names[index], term, matched, terms.length);
              final task = AccountOperation();
              final detach = op.onCancel(task.cancel);
              try {
                final page = await cloud.catalog
                    .query(
                      source,
                      PluginQuery.search,
                      offset: 0,
                      limit: PlatformCatalog.searchPageSize,
                      query: term,
                      cancellation: task,
                    )
                    .timeout(const Duration(seconds: 5));
                check();
                returned += page.items.length;
                for (final item in page.items) {
                  if (!matches(term, item)) continue;
                  final id = _add(source, item);
                  if (id == null) continue;
                  discovered.add(id);
                  found.add(term);
                  matched++;
                  progress(names[index], term, matched, terms.length);
                  break;
                }
              } catch (_) {
                check();
                failures++;
                break;
              } finally {
                detach();
                task.cancel();
              }
            }
          }(),
      ]);
      check();
      remaining.removeWhere(found.contains);
    }
  }

  // Only the current approved request can continue with the same sources and terms.
  Future<void> Function()? _nextSearch;
  bool get hasMoreSearch => _nextSearch != null;
  Future<void> searchMore() async {
    final next = _nextSearch;
    _nextSearch = null;
    if (next != null) await next();
  }

  Future<void> search(
    List<String> terms,
    AccountOperation op,
    SearchConsent approve,
  ) async {
    _nextSearch = null;
    final eligible = cloud.catalog.searchSources
        .where(
          (s) =>
              player.historyAccount(s) != null &&
              cloud.catalog.supportsSearch(s, artists: false),
        )
        .toList();
    op.check();
    final approvedTerms = List<String>.unmodifiable(
      terms.map((t) => t.trim()).where((t) => t.isNotEmpty).toSet().take(3),
    );
    if (approvedTerms.isEmpty || eligible.isEmpty) return;
    final before = owners;
    if (!await approve(
      approvedTerms,
      eligible.map((s) => s.title(cloud.accounts)).toList(),
    )) {
      return;
    }
    op.check();
    if (!mapEquals(before, owners)) throw StateError('账号已切换');
    searchTerms = approvedTerms;
    searchedPlatforms = eligible.map((s) => s.title(cloud.accounts)).toList();
    final offsets = {
      for (final source in eligible)
        for (final term in approvedTerms) (source, term): 0,
    };
    // A preview waits for ranking, unlike the progressively rendered search page.
    // Bound the extra wait even if a provider keeps returning sparse pages.
    final paging = Stopwatch();
    Future<void> loadPage() async {
      op.check();
      if (!mapEquals(before, owners)) throw StateError('账号已切换');
      await Future.wait(
        eligible.map((source) async {
          for (final term in approvedTerms) {
            final offset = offsets.remove((source, term));
            if (offset == null) continue;
            op.check();
            if (player.historyAccount(source) != before[source]) break;
            final remaining = const Duration(seconds: 8) - paging.elapsed;
            if (remaining <= Duration.zero) break;
            final search = AccountOperation();
            final detach = op.onCancel(search.cancel);
            try {
              final page = await cloud.catalog
                  .query(
                    source,
                    PluginQuery.search,
                    offset: offset,
                    limit: PlatformCatalog.searchPageSize,
                    query: term,
                    cancellation: search,
                  )
                  .timeout(
                    remaining < const Duration(seconds: 6)
                        ? remaining
                        : const Duration(seconds: 6),
                  );
              op.check();
              if (player.historyAccount(source) != before[source]) break;
              final next = page.nextOffset;
              if (next != null && next > offset) {
                offsets[(source, term)] = next;
              }
              returned += page.items.length;
              for (final item in page.items) {
                final haystack = '${item.name} ${item.subtitle}'.toLowerCase();
                if (!term
                    .toLowerCase()
                    .split(RegExp(r'\s+'))
                    .every(haystack.contains)) {
                  continue;
                }
                if (_add(source, item) case final id?) discovered.add(id);
              }
            } catch (_) {
              op.check();
              failures++;
              break;
            } finally {
              detach();
              search.cancel();
            }
          }
        }),
      );
      op.check();
      if (!mapEquals(before, owners)) return;
      paging.start();
      if (offsets.isNotEmpty && paging.elapsed < const Duration(seconds: 8)) {
        _nextSearch = loadPage;
      }
    }

    await loadPage();
  }

  bool canRecommend(MusicRow row) =>
      row is! CloudMusicRow ||
      (!row.item.versionUnavailable && !player.recentlyDenied(row));

  List<SenseSong> songs({
    bool verifiedOnly = false,
    bool forRecommendation = false,
  }) => [
    for (final entry in rows.entries)
      if ((entry.value is LocalMusicRow || key(entry.value) == entry.key) &&
          (!forRecommendation || canRecommend(entry.value)))
        _song(entry.key, entry.value, verifiedOnly),
  ];
  SenseSong _song(String id, MusicRow row, bool verifiedOnly) {
    final (album, duration, custom) = switch (row) {
      LocalMusicRow(:final track) => (
        track.album,
        track.durationMs,
        labels.labels(track),
      ),
      CloudMusicRow(:final item) => (
        item.album,
        item.durationMs,
        const <String>[],
      ),
    };
    return SenseSong(
      id: id,
      title: row.title,
      artist: row.artist,
      album: album,
      durationMs: duration,
      tags: verifiedOnly || custom.isNotEmpty
          ? custom
          : _metadataIndex[switch (row) {
              LocalMusicRow(:final track) => track,
              CloudMusicRow(:final item) => item,
            }] ??= senseMetadataTags(
              row.title,
              album,
            ),
      favorite: favorites.contains(id),
      recent: recent.contains(id),
      inPlaylist: playlists.contains(id),
      discovery: discovered.contains(id),
    );
  }
}
