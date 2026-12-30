part of 'controller.dart';

enum MemoryOrigin { artist, personalized, playlist, library }

// Some providers also put a shortcut to their daily feed in playlist
// results. Don't follow it, even when it's ranked ahead of other lists.
final _dailyPlaylist = RegExp(
  r'每日(?:歌曲|新歌|音乐|音樂)?推[荐薦]|今日(?:歌曲)?推[荐薦]|^日推(?:$|\s)|\bdaily\s+(?:mix(?:es)?|picks|recommendations|songs)\b',
  caseSensitive: false,
);

// Ephemeral. Do not reuse the AI daily cache, persist search names or copy
// platform responses into the listener's own playlists.
class MemoryMix {
  MemoryMix(this.day, this.includePlatforms, this.searchArtists);
  final int day;
  final bool includePlatforms, searchArtists;
  final origins = <String, MemoryOrigin>{};
  final exploration = <String>{};
  final dismissed = <String>{};
  int failures = 0, duplicateDaily = 0;
}

class _DiscoveryTaste {
  final artists = <String, String>{};
  final tags = <String>{};
  final excluded = <String>{};

  void consider(String artist) {
    final name = artist.trim();
    if (!validTaste(name) ||
        !validSenseCredit(name) ||
        !individualArtist(name) ||
        excluded.contains(name.toLowerCase())) {
      return;
    }
    artists.putIfAbsent(name.toLowerCase(), () => name);
  }

  // The playlist title is a hint for choosing which playlists to inspect.
  // Never add a playlist's attributes to the individual tracks.
  int affinity(AccountItem item) {
    final label = item.name.toLowerCase();
    return (artists.keys.any((a) => a.length >= 2 && label.contains(a))
            ? 2
            : 0) +
        tags.where((t) => label.contains(t.toLowerCase())).length;
  }

  bool matches(AccountItem item) =>
      senseArtistKeys(item.subtitle).any(artists.containsKey) ||
      senseMetadataTags(item.name, item.album).any(tags.contains);

  List<String> seeds(int day) {
    final names = artists.values.toList();
    if (names.length <= 3) return names;
    // Keep the strongest choice. Rotate the other two across days.
    final start = day % (names.length - 1);
    return [
      names.first,
      names[start + 1],
      names[(start + 1) % (names.length - 1) + 1],
    ];
  }
}

extension MemoryDiscovery on SenseController {
  bool get canSearchMemoryArtists => cloud.catalog.searchSources.any(
    (source) =>
        source.platform is AccountPlatform &&
        _owners.containsKey(source) &&
        cloud.catalog.supportsSearch(source, artists: false),
  );

  bool get showingMemoryMix =>
      previewRun?.memoryMix != null && savedName == null;

  bool get currentMemoryMix {
    final mix = previewRun?.memoryMix;
    return mix != null &&
        showingMemoryMix &&
        mix.day == listeningDay(DateTime.now()) &&
        mix.includePlatforms == (daily.memoryPlatforms && connected) &&
        mix.searchArtists == daily.memorySearch;
  }

  Future<void> configureMemoryMix({
    bool? platforms,
    bool? searchArtists,
  }) async {
    final old = (daily.memoryPlatforms, daily.memorySearch);
    daily.memoryPlatforms = platforms ?? daily.memoryPlatforms;
    daily.memorySearch =
        daily.memoryPlatforms && (searchArtists ?? daily.memorySearch);
    if (_autoRunning) cancel();
    _emit();
    try {
      await daily.save();
    } catch (_) {
      // Failed saves may revoke a grant, but must never enable one.
      daily.memoryPlatforms = daily.memoryPlatforms && old.$1;
      daily.memorySearch = daily.memorySearch && old.$2;
      _emit();
      rethrow;
    }
  }

  Future<_DiscoveryTaste> _discoveryTaste(SenseCatalog catalog) async {
    const intent = SenseIntent(mode: SenseMode.discover);
    final notes = _activeNotes(intent);
    final taste = _DiscoveryTaste();
    final rules = book.rules.where((r) => r.scene.isEmpty);
    taste.excluded.addAll([
      for (final rule in rules) rule.excludedArtist.trim().toLowerCase(),
      for (final n in notes)
        if (!n.tag && n.less) n.value.trim().toLowerCase(),
    ]);
    for (final note in notes) {
      if (note.less || note.recording.isNotEmpty) continue;
      if (note.tag) {
        taste.tags.add(note.value);
      } else {
        taste.consider(note.value);
      }
    }
    final songs = catalog.songs();
    final digest = await summarizeTaste(
      songs,
      learning ? memory.events : const [],
      intent,
      notes: notes,
      rules: book.rules,
      // No model or prompt budget here. Use all eligible loaded favorites
      // and active listens locally, even with a small AI budget.
      expanded: true,
    );
    for (final song in [...digest.recent, ...digest.favorites]) {
      if (song.trackOnly) continue;
      taste.consider(song.artist);
      taste.tags.addAll(song.tags);
    }
    for (final entry in _availablePlatformDays(songs, intent, notes).entries) {
      if (entry.value >= 2) taste.consider(entry.key);
    }
    taste.tags.removeAll([
      for (final rule in rules) ...rule.excludedTags,
      for (final n in notes)
        if (n.tag && n.less) n.value,
    ]);
    return taste;
  }

  // Always use a currently authorized, host-managed account. Public plugin
  // catalogs are not recipients of automatic queries based on private taste.
  Future<void> _prepareMemoryCatalog(
    SenseCatalog c,
    MemoryMix mix,
    AccountOperation op, {
    required bool refresh,
  }) async {
    final before = c.owners;
    final sources = before.keys
        .where((s) => s.platform is AccountPlatform)
        .toList();
    final favorites = cloud.sources(CloudSection.favorites);
    final suggestions = cloud.sources(CloudSection.recommendations);
    final libraries = cloud.sources(CloudSection.playlists);
    bool current(CloudSource source) =>
        !_disposed &&
        daily.memoryPlatforms &&
        player.historyAccount(source) == before[source];
    final watch = Stopwatch()..start();
    Duration remaining() => const Duration(seconds: 9) - watch.elapsed;
    Future<T?> read<T>(
      CloudSource source,
      Future<T> Function(AccountOperation) request,
    ) async {
      op.check();
      if (!current(source) || remaining() <= Duration.zero) return null;
      final action = AccountOperation();
      final detach = op.onCancel(action.cancel);
      try {
        final left = remaining();
        final value = await op
            .wait(request(action))
            .timeout(
              left < const Duration(seconds: 4)
                  ? left
                  : const Duration(seconds: 4),
            );
        op.check();
        return current(source) ? value : null;
      } catch (_) {
        op.check();
        mix.failures++;
        return null;
      } finally {
        detach();
        action.cancel();
      }
    }

    // Only the first favorites page is needed for a cold start. The normal
    // cloud library owns pagination and pending edits. Never request daily.
    await Future.wait([
      for (final source in sources)
        if (favorites.contains(source))
          read(source, (_) async {
            await cloud.load(CloudSection.favorites, source, refresh: refresh);
            final page = cloud.page(CloudSection.favorites, source);
            if (page.error != null) throw const FormatException();
            return page.loaded;
          }),
    ]);
    op.check();
    c.snapshot(includeDaily: false);
    final guard = _mixGuard;
    final taste = await _discoveryTaste(c);
    op.check();
    final approved = learning && mix.searchArtists && daily.memorySearch
        ? taste.seeds(mix.day)
        : const <String>[];
    final eligible = cloud.catalog.searchSources.toSet();
    final terms = <String>{}, platforms = <String>{};
    final found = <CloudSource, List<(AccountItem, MemoryOrigin)>>{};
    await Future.wait(
      sources.map((source) async {
        final items = found[source] = [];
        final canSearch =
            eligible.contains(source) &&
            cloud.catalog.supportsSearch(source, artists: false);
        // Searches only ever use structured artist credits, never the portrait,
        // an answer, a file name, a guessed genre or a free-form request.
        if (canSearch) {
          for (final artist in approved) {
            if (!learning ||
                !daily.memorySearch ||
                _mixGuard != guard ||
                !current(source) ||
                remaining() <= Duration.zero) {
              break;
            }
            terms.add(artist);
            platforms.add(source.title(cloud.accounts));
            final page = await read(
              source,
              (action) => cloud.catalog.query(
                source,
                PluginQuery.search,
                offset: 0,
                query: artist,
                limit: PlatformCatalog.searchPageSize,
                cancellation: action,
              ),
            );
            if (page == null) break;
            c.returned += page.items.length;
            for (final item in page.items) {
              if (senseArtistKeys(item.subtitle)
                      .contains(artist.toLowerCase()) &&
                  senseEditionAllowed(item.name, item.album, '')) {
                items.add((item, MemoryOrigin.artist));
              }
            }
          }
        }
        // A signed-in service may expose the listener's playlists but no
        // recommendation API. Use its authorized library in that case.
        // Manual website snapshots are already covered by c.snapshot().
        final own = !suggestions.contains(source);
        if (source.web && !cloud.isAutomaticQq(source) ||
            own && !libraries.contains(source)) {
          return;
        }
        final page = await read(
          source,
          (action) => cloud.catalog.query(
            source,
            own ? PluginQuery.playlists : PluginQuery.recommendations,
            offset: 0,
            limit: 12,
            cancellation: action,
          ),
        );
        if (page == null) return;
        final playlists = page.items
            .where(
              (p) => p.id.isNotEmpty && !_dailyPlaylist.hasMatch(p.name.trim()),
            )
            .indexed
            .toList();
        int weight((int, AccountItem) pair) =>
            taste.affinity(pair.$2) * 100 +
            (pair.$1 + mix.day) % playlists.length;
        playlists.sort((a, b) => weight(b).compareTo(weight(a)));
        for (final (_, playlist) in playlists.take(2)) {
          final tracks = await read(
            source,
            (action) => cloud.catalog.query(
              source,
              PluginQuery.tracks,
              offset: 0,
              playlistId: playlist.id,
              section: own
                  ? CloudSection.playlists.name
                  : CloudSection.recommendations.name,
              limit: 30,
              cancellation: action,
            ),
          );
          if (tracks == null) continue;
          for (final item in tracks.items) {
            // Editorial lists require a concrete match. A service's own
            // personalized list can also introduce a genuinely new artist.
            if (!own && !page.personalized && !taste.matches(item)) continue;
            items.add((
              item,
              own
                  ? MemoryOrigin.library
                  : page.personalized
                  ? MemoryOrigin.personalized
                  : MemoryOrigin.playlist,
            ));
          }
        }
      }),
    );
    op.check();
    if (!mapEquals(before, c.owners)) throw AiException.cancelled;
    c.searchTerms = terms.toList();
    c.searchedPlatforms = platforms.toList();
    for (final source in sources) {
      if (!current(source)) continue;
      for (final (item, origin) in found[source]!) {
        if (!validTaste(item.name) || item.subtitle.trim().isEmpty) continue;
        final match =
            origin == MemoryOrigin.artist ||
            origin == MemoryOrigin.playlist ||
            taste.matches(item);
        final key = c.addDiscovery(source, item, matched: match);
        if (key == null) continue;
        mix.origins.putIfAbsent(key, () => origin);
        if (origin == MemoryOrigin.library) c.playlists.add(key);
        if (c.discovered.contains(key)) {
          mix.exploration.remove(key);
        } else if (origin == MemoryOrigin.personalized) {
          mix.exploration.add(key);
        }
      }
    }
  }

  // Read only what the user already opened today. Never load a service's
  // daily feed for the sake of either discovery or duplicate detection.
  Set<String> _loadedDailyWorks() => {
    for (final source in _owners.keys)
      for (final item in cloud.page(CloudSection.daily, source).items)
        if (item.name.trim().isNotEmpty) senseWork(item.name),
  };

  // The listener may open a provider's daily feed after this preview was
  // built. Prune overlaps locally without a new search or resetting playback.
  void _pruneDailyOverlap() {
    final run = previewRun;
    final mix = run?.memoryMix;
    if (mix == null || run == null || savedName != null || results.isEmpty) {
      return;
    }
    final titles = _loadedDailyWorks();
    if (titles.isEmpty) return;
    final remove = {
      for (final pick in results)
        if (titles.contains(senseWork(pick.row.title))) pick.id,
    };
    if (remove.isEmpty) return;
    mix.duplicateDaily += remove.length;
    results = results.where((p) => !remove.contains(p.id)).toList();
    run.order = run.order.where((e) => !remove.contains(e.pick.id)).toList();
    _emit();
  }

  List<SenseResult> _memorySelection(
    List<SenseResult> picks,
    SenseRun run,
    MemoryMix mix,
    int count,
    Set<String> previousWorks,
  ) {
    final preferred = <SenseResult>[], rest = <SenseResult>[];
    final repeats = <SenseResult>[];
    final loweredPicks = <SenseResult>[];
    final byArtist = <String, int>{};
    final common = <String>{};
    // A daily page may have finished loading while the worker or ranking
    // plugin ran. Recheck only the bounded shortlist before publishing.
    final dailyWorks = _loadedDailyWorks();
    final lowered = {
      for (final entry in run.order)
        if (entry.pick.demoted) entry.pick.id,
    };
    for (final pick in picks) {
      final work = senseWork(pick.row.title);
      if (!common.add(work)) continue;
      if (dailyWorks.contains(work)) {
        mix.duplicateDaily++;
        continue;
      }
      if (lowered.contains(pick.id)) {
        loweredPicks.add(pick);
        continue;
      }
      if (previousWorks.contains(work)) {
        repeats.add(pick);
        continue;
      }
      final credits = senseArtistKeys(pick.row.artist);
      if (credits.any((a) => (byArtist[a] ?? 0) >= 2)) {
        rest.add(pick);
      } else {
        preferred.add(pick);
        for (final a in credits) {
          byArtist[a] = (byArtist[a] ?? 0) + 1;
        }
      }
    }
    final preferredIds = {for (final p in preferred) p.id};
    final selection = memoryFirst<SenseResult>(
      [...preferred, ...rest, ...repeats, ...loweredPicks],
      count,
      unconfirmed: (p) =>
          mix.exploration.contains(p.id) &&
          !run.influenced.contains(p.id) &&
          !run.byListening.contains(p.id),
      demoted: (p) => lowered.contains(p.id),
      matched: (p) =>
          mix.origins.containsKey(p.id) && preferredIds.contains(p.id),
    );
    return [
      for (final p in selection)
        if (run.influenced.contains(p.id) ||
            run.byListening.contains(p.id) ||
            !mix.origins.containsKey(p.id))
          p
        else
          (
            id: p.id,
            row: p.row,
            reason: switch (mix.origins[p.id]!) {
              MemoryOrigin.artist => _l(
                '根据你偏好的歌手找到',
                'Found by artist preference',
              ),
              MemoryOrigin.personalized => _l(
                '来自平台个性歌单',
                'From a personalized playlist',
              ),
              MemoryOrigin.playlist => _l(
                '平台精选中符合你口味的歌',
                'A taste match from a featured playlist',
              ),
              MemoryOrigin.library => _l(
                '来自你在平台上的歌单',
                'From your streaming playlists',
              ),
            },
          ),
    ];
  }
}
