part of '../home.dart';

enum _Tab { home, library, sense, search, hub }

/// The phone consumes the same account, catalog, plugin and playback sessions
/// as the desktop. A second navigator or deck would split the queue on resume.
class _MobileShell extends StatefulWidget {
  const _MobileShell({required this.owner, super.key});
  final _HomeState owner;

  @override
  State<_MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<_MobileShell>
    with SingleTickerProviderStateMixin {
  _HomeState get host => widget.owner;
  Deck get deck => host.widget.deck;
  final _library = GlobalKey<MobileLibraryPageState>();
  final _search = GlobalKey<MobileSearchPageState>();
  final _visited = <_Tab>{};
  final _progress = ValueNotifier<double>(0);
  late _Tab _active;
  _Tab? _leaving;
  late final _start = host._preferences.startPage;
  late final _transition = AnimationController(
    vsync: this,
    duration: NeonMotion.page,
    value: 1,
  );
  // Start painting on the first frame. At exactly zero opacity Flutter
  // skips the incoming pane, deferring all of its initial raster work until
  // the tab is already moving. One alpha step keeps the first paint cheap
  // to reuse without keeping inactive tabs composited.
  late final _appearance = _transition
      .drive(CurveTween(curve: NeonMotion.emphasized))
      .drive(Tween<double>(begin: 1 / 255, end: 1));
  MusicSearchRequest? _request;
  int _direction = 0;
  late final _mediaChanges = Listenable.merge([
    deck,
    host.collections,
    host.accounts,
    host.cloudLibrary,
    host.desktopLyrics,
    host._favoriteRevision,
    appLanguage,
  ]);

  SystemMediaSession? get _session =>
      deck is NativeDeck ? (deck as NativeDeck).mediaSession : null;

  void _syncMediaActions() {
    if (!mounted || !host.mounted || _session == null) return;
    final favorite = host._currentFavorite();
    final lyrics = host.desktopLyrics;
    final locked =
        lyrics.enabled && lyrics.appearance.desktop && lyrics.appearance.locked;
    _session!.setMobileActions(
      liked: favorite.selected,
      english: appLanguage.value == AppLanguage.english,
      favorite: favorite.action,
      unlock: locked
          ? () => unawaited(
              guard(context, () => lyrics.updateAppearance(locked: false)),
            )
          : null,
    );
  }

  RankPlugin? get _ranker =>
      host.plugins.recommender('org.xlmusic.sense') ??
      host.plugins.firstRecommender;

  @override
  void initState() {
    super.initState();
    _active = switch (_start) {
      StartPage.home || StartPage.nowPlaying => _Tab.home,
      _ => _Tab.library,
    };
    _visited.add(_active);
    deck.position.addListener(_tick);
    deck.addListener(_tick);
    _tick();
    host.plugins.addListener(_featuresChanged);
    _mediaChanges.addListener(_syncMediaActions);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncMediaActions());
    if (_ranker case final plugin?) host.sense.select(plugin);
  }

  void _featuresChanged() {
    if (!mounted) return;
    if (_ranker case final plugin?) host.sense.select(plugin);
    setState(() {
      if (_ranker == null) {
        _visited.remove(_Tab.sense);
        if (_active == _Tab.sense) {
          _active = _Tab.home;
          _visited.add(_active);
        }
      }
    });
  }

  void _tick() {
    final duration = deck.duration.inMilliseconds > 0
        ? deck.duration.inMilliseconds
        : deck.current?.durationMs ?? 0;
    _progress.value = duration > 0
        ? (deck.position.value.inMilliseconds / duration).clamp(0.0, 1.0)
        : 0;
  }

  @override
  void dispose() {
    _mediaChanges.removeListener(_syncMediaActions);
    _session?.setMobileActions();
    host.plugins.removeListener(_featuresChanged);
    deck.position.removeListener(_tick);
    deck.removeListener(_tick);
    _progress.dispose();
    _transition.dispose();
    super.dispose();
  }

  void _select(_Tab tab, {bool popRoutes = false, bool returning = false}) {
    if (!mounted) return;
    if (popRoutes) Navigator.of(context).popUntil((route) => route.isFirst);
    if (_active == tab) return;
    if (_active == _Tab.search) _search.currentState?.cancelPendingPlayback();
    FocusManager.instance.primaryFocus?.unfocus();
    _direction++;
    final animate = !NeonMotion.reduced(context);
    setState(() {
      _leaving = returning && animate ? _active : null;
      _active = tab;
      _visited.add(tab);
    });
    if (!animate) {
      _transition.value = 1;
    } else {
      final ticket = _direction;
      _transition.forward(from: 0).then((_) {
        if (mounted && ticket == _direction && _leaving != null) {
          setState(() => _leaving = null);
        }
      });
    }
  }

  void _reselect(_Tab tab) {
    if (tab == _Tab.search) {
      _search.currentState?.focusSearch();
      return;
    }
    if (tab == _Tab.library && _library.currentState?.popToRoot() == true) {
      return;
    }
    final state = _panes[tab]?.currentState;
    state?.scrollToTop();
  }

  void _back() {
    if (_active == _Tab.library && _library.currentState?.popToRoot() == true) {
      return;
    }
    if (_active == _Tab.search && _search.currentState?.back() == true) return;
    _select(_Tab.home, returning: true);
  }

  void _openLibrary(
    String section, {
    CloudSource? source,
    String? playlistId,
    AccountItem? playlist,
  }) {
    _select(_Tab.library, popRoutes: true);
    final ticket = ++_direction;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ticket != _direction || _active != _Tab.library) return;
      _library.currentState?.open(
        section,
        source: source,
        playlistId: playlistId,
        playlist: playlist,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _platform(CloudSource source) {
    for (final section in [
      CloudSection.playlists,
      CloudSection.favorites,
      CloudSection.daily,
      CloudSection.recommendations,
    ]) {
      if (host.cloudLibrary.sources(section).contains(source)) {
        _openLibrary(section.name, source: source);
        return;
      }
    }
    openSearch(null);
  }

  void openSearch(MusicSearchRequest? request) {
    _select(_Tab.search, popRoutes: true);
    if (request != null) setState(() => _request = request);
    final ticket = ++_direction;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ticket != _direction || _active != _Tab.search) return;
      if (request == null) _search.currentState?.focusSearch();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _query(String query, bool artists) =>
      openSearch(MusicSearchRequest(query, artists: artists));

  Future<void> _push(Widget page) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ScaffoldMessenger(child: host._workspaceScope(page)),
    ),
  );

  void _import() => unawaited(
    showMobileImport(
      context,
      catalog: host.catalog,
      addMusic: host._importTracks,
      hasPlayer: deck.current != null,
    ),
  );

  void _accounts([AccountPlatform? platform]) => unawaited(
    _push(
      MobileAccountsPage(
        controller: host.accounts,
        initialPlatform: platform,
        onLibrary: (platform, web) => _platform((platform: platform, web: web)),
      ),
    ),
  );

  void _overlays() => unawaited(
    _push(
      MobileOverlaySettings(
        controller: host.desktopLyrics,
        lyrics: host.lyrics,
      ),
    ),
  );

  void _plugins() => unawaited(
    _push(
      MobilePluginsPage(
        sources: host.widget.sources,
        accounts: host.accounts,
        plugins: host.plugins,
        lyrics: host.lyrics,
        deck: deck,
        onAccounts: _accounts,
        onSense: _sense,
        onClassifier: _classify,
        onPlatform: (platform) => _platform((platform: platform, web: false)),
      ),
    ),
  );

  void _openExtension(FeatureEntry entry) {
    if (!mounted) return;
    if (!entry.added) {
      if (entry.id == 'search') {
        openSearch(null);
      } else {
        _openLibrary(entry.id);
      }
      return;
    }
    final live = host.plugins.features.compose('navigation', _navigationIds);
    if (!live.any(
      (it) =>
          it.id == entry.id &&
          it.command == entry.command &&
          it.platform == entry.platform,
    )) {
      return;
    }
    switch (entry.command) {
      case 'open.albums':
        _openLibrary('albums');
      case 'open.artists':
        _openLibrary('artists');
      case 'open.queue':
        unawaited(showMobileQueue(context, deck));
      case 'open.player':
        unawaited(host._showNowPlaying(allowEmpty: true));
      case 'open.platformPlaylists' || 'open.platformFavorites':
        final platform = entry.platform;
        if (platform == null || !host.plugins.contains(platform)) return;
        final source = (platform: platform, web: false);
        final section = entry.command == 'open.platformPlaylists'
            ? CloudSection.playlists
            : CloudSection.favorites;
        if (host.cloudLibrary.sources(section).contains(source)) {
          _openLibrary(section.name, source: source);
        }
      case 'play.shuffle':
        final songs = host.collections.allTracks;
        if (songs.isEmpty) {
          _import();
        } else {
          host.catalog.cancelAllTracks();
          unawaited(
            guard(
              context,
              () => deck.openQueue(
                songs,
                Random().nextInt(songs.length),
                mode: PlayMode.shuffle,
              ),
            ),
          );
        }
    }
  }

  void _sense() {
    if (_ranker case final plugin?) {
      host.sense.select(plugin);
      _select(_Tab.sense, popRoutes: true);
    } else {
      _plugins();
    }
  }

  void _classify(String id) {
    if (host.plugins.classifier(id) == null) return;
    final existing = {for (final list in host.collections.playlists) list.id};
    unawaited(
      _push(
        _ClassifierWorkspace(
          registry: host.plugins,
          pluginId: id,
          store: host.collections,
          ai: host._ai,
          senseTags: host.sense.tags,
          onPlaylists: () {
            // A remote feed may be the default playlist section. Return to
            // the actual local result, even with a platform plugin enabled.
            final added = host.collections.playlists.where(
              (list) => !existing.contains(list.id),
            );
            _openLibrary('localPlaylists', playlistId: added.singleOrNull?.id);
          },
          mobileAiSettings: _ai,
        ),
      ),
    );
  }

  void _ai() {
    if (host._ai case final ai?) {
      unawaited(_push(MobileAiPage(connections: ai)));
    } else {
      showNeonToast(
        context,
        tr(context, '本机存储不可用', 'Device storage unavailable'),
      );
    }
  }

  void _settings() => unawaited(
    _push(
      MobileSettingsPage(
        preferences: host._preferences,
        lyrics: host.lyrics,
        desktopLyrics: host.desktopLyrics,
        localCovers: host.localCovers,
        sources: host.widget.sources,
        collections: host.collections,
        cloudLibrary: host.cloudLibrary,
        sense: host.sense,
        updates: host._updates,
        onAiSettings: _ai,
        onAccounts: _accounts,
        onPlugins: _plugins,
        onSense: () => openMobileSensePrivacy(
          context,
          controller: host.sense,
          onAiSettings: _ai,
        ),
        onOverlaySettings: _overlays,
      ),
    ),
  );

  void _more(LibraryTrack track, {CloudMusicRow? cloudRow}) => unawaited(
    showMobileTrackActions(
      context,
      track: track,
      cloudRow: cloudRow,
      collections: host.collections,
      deck: deck,
      cloudLibrary: host.cloudLibrary,
      cloudPlayback: host.cloudPlayback,
      sense: host.sense,
      onRemove: host._removeTrack,
      onSearch: _query,
    ),
  );

  Future<void> openPlayer() async {
    final reduced = NeonMotion.reduced(context);
    final route = MobilePlayerRoute(
      reduced: reduced,
      pageBuilder: (context, _, _) => host._shortcuts(
        host._workspaceScope(
          ListenableBuilder(
            listenable: Listenable.merge([
              deck,
              host.accounts,
              host.cloudLibrary,
              host.collections,
              host._favoriteRevision,
            ]),
            builder: (context, _) {
              final favorite = host._currentFavorite();
              return MobilePlayer(
                controller: host.lyrics,
                desktopLyrics: host.desktopLyrics,
                isFavorite: favorite.selected,
                favoriteBusy: favorite.busy,
                onToggleFavorite: favorite.action,
                favoriteSource: favorite.source,
                onOverlaySettings: _overlays,
                onMore: () {
                  if (deck.current case final track?) _more(track);
                },
                onAddMusic: _import,
              );
            },
          ),
        ),
      ),
    );
    await Navigator.of(context).push<void>(route);
  }

  final _panes = <_Tab, GlobalKey<_MobilePaneState>>{};

  // These panes own their listeners and inherit locale, layout and theme.
  // Keep their configurations stable when only the selected tab changes.
  // Sense and search also receive selection/request state from this shell.
  final _retained = <_Tab, Widget>{};

  Widget _page(_Tab tab) => switch (tab) {
    _Tab.sense || _Tab.search => _buildPage(tab),
    _ => _retained.putIfAbsent(tab, () => _buildPage(tab)),
  };

  Widget _buildLibrary([PlaylistSearchResult? hit, VoidCallback? close]) =>
      MobileLibraryPage(
        key: hit == null ? _library : ValueKey(hit.key),
        initialPlaylist: hit,
        onClosePlaylist: close,
        manageBack: false,
        initialSection: _start.name,
        catalog: host.catalog,
        collections: host.collections,
        deck: deck,
        cloudLibrary: host.cloudLibrary,
        cloudPlayback: host.cloudPlayback,
        accounts: host.accounts,
        plugins: host.plugins,
        sense: host.sense,
        onImport: _import,
        onAccounts: _accounts,
        onSettings: _settings,
        onRemove: host._removeTrack,
        onSearch: _query,
      );

  Widget _buildPage(_Tab tab) => switch (tab) {
    _Tab.home => MobileLandingPage(
      catalog: host.catalog,
      collections: host.collections,
      deck: deck,
      cloudLibrary: host.cloudLibrary,
      cloudPlayback: host.cloudPlayback,
      accounts: host.accounts,
      plugins: host.plugins,
      onImport: _import,
      onAccounts: _accounts,
      onSense: _sense,
      onClassifier: _classify,
      onExtension: _openExtension,
      onLibrary: _openLibrary,
      onMore: _more,
    ),
    _Tab.library => _buildLibrary(),
    _Tab.sense => MobileSensePage(
      active: _active == _Tab.sense,
      entrance: _transition,
      controller: host.sense,
      addMusic: host.add,
      onAiSettings: _ai,
      onAccounts: _accounts,
    ),
    _Tab.search => MobileSearchPage(
      key: _search,
      onStarting: host.catalog.cancelAllTracks,
      playlistDetail: _buildLibrary,
      library: host.widget.library,
      cloud: host.cloudLibrary,
      playback: host.cloudPlayback,
      store: host.collections,
      focus: host._globalSearchFocus,
      request: _request,
      onAccounts: _accounts,
      onImport: _import,
      onMore: _more,
    ),
    _Tab.hub => MobileProfilePage(
      catalog: host.catalog,
      collections: host.collections,
      accounts: host.accounts,
      plugins: host.plugins,
      onImport: _import,
      onAccounts: _accounts,
      onSettings: _settings,
      onPlugins: _plugins,
      onAiSettings: _ai,
      onOverlaySettings: _overlays,
      onLyricSources: () => showMobileLyricSources(context, host.lyrics),
      onSense: _sense,
      onClassifier: _classify,
      onExtension: _openExtension,
    ),
  };

  Widget _mini(BuildContext context, LibraryTrack track) => NeonMiniPlayer(
    key: const ValueKey('mobile-mini-player'),
    data: NeonMiniPlayerData(
      title: track.title,
      subtitle: track.artist,
      artwork: TrackArt(track: track, prioritizeCover: true),
      artworkSeed: track.path.hashCode,
      trackKey: track.path,
      playing: deck.playing,
      progress: _progress,
      hasNext: deck.tracks.length > 1,
      hasPrevious: deck.tracks.length > 1,
    ),
    onExpand: () => host._showNowPlaying(),
    onTogglePlay: () => guard(context, deck.toggle),
    onPrevious: () => guard(context, () => deck.step(-1)),
    onNext: () => guard(context, () => deck.step(1)),
    onOpenQueue: () => showMobileQueue(context, deck),
    playTooltip: tr(context, '播放', 'Play'),
    pauseTooltip: tr(context, '暂停', 'Pause'),
    queueTooltip: tr(context, '播放队列', 'Queue'),
  );

  @override
  Widget build(BuildContext context) {
    final tabs = [
      for (final tab in _Tab.values)
        if (tab != _Tab.sense || _ranker != null) tab,
    ];
    final items = [
      for (final tab in tabs)
        switch (tab) {
          _Tab.home => NeonNavItem(
            id: tab.name,
            label: tr(context, '主页', 'Home'),
            icon: Icons.home_outlined,
            activeIcon: Icons.home_rounded,
          ),
          _Tab.library => NeonNavItem(
            id: tab.name,
            label: tr(context, '曲库', 'Library'),
            icon: Icons.library_music_outlined,
            activeIcon: Icons.library_music_rounded,
          ),
          _Tab.sense => const NeonNavItem(
            id: 'sense',
            label: 'Sense',
            icon: Icons.graphic_eq_rounded,
            activeIcon: Icons.auto_awesome_rounded,
          ),
          _Tab.search => NeonNavItem(
            id: tab.name,
            label: tr(context, '搜索', 'Search'),
            icon: Icons.search_rounded,
            activeIcon: Icons.search_rounded,
          ),
          _Tab.hub => NeonNavItem(
            id: tab.name,
            label: tr(context, '我的', 'More'),
            icon: Icons.grid_view_outlined,
            activeIcon: Icons.grid_view_rounded,
          ),
        },
    ];
    return PopScope(
      canPop: _active == _Tab.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _active != _Tab.home) _back();
      },
      child: ListenableBuilder(
        listenable: deck,
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final tab in [
              ..._visited.where((tab) => tab != _leaving),
              ?_leaving,
            ])
              _MobilePane(
                key: _panes.putIfAbsent(tab, GlobalKey<_MobilePaneState>.new),
                active: _active == tab,
                leaving: tab == _leaving,
                progress: _leaving == null || tab == _leaving
                    ? _appearance
                    : kAlwaysCompleteAnimation,
                child: _page(tab),
              ),
          ],
        ),
        builder: (context, child) => NeonAppScaffold(
          body: child!,
          navItems: items,
          selectedIndex: tabs.indexOf(_active),
          onSelectNav: (i) => _select(tabs[i]),
          onReselectNav: (i) => _reselect(tabs[i]),
          miniPlayer: deck.current == null
              ? null
              : _mini(context, deck.current!),
        ),
      ),
    );
  }
}

/// Lazily retain navigation stacks, text edits and scroll positions. Inactive
/// tabs cannot take focus or tick animations under the currently active tab.
class _MobilePane extends StatefulWidget {
  const _MobilePane({
    super.key,
    required this.active,
    required this.leaving,
    required this.progress,
    required this.child,
  });
  final bool active;
  final bool leaving;
  final Animation<double> progress;
  final Widget child;
  @override
  State<_MobilePane> createState() => _MobilePaneState();
}

class _MobilePaneState extends State<_MobilePane> {
  ScrollableState? _main;

  void scrollToTop() {
    final scroll = _main;
    if (scroll == null || !scroll.mounted || !scroll.position.hasPixels) return;
    final position = scroll.position;
    if (NeonMotion.reduced(context)) {
      position.jumpTo(position.minScrollExtent);
    } else {
      unawaited(
        position.animateTo(
          position.minScrollExtent,
          duration: NeonMotion.page,
          curve: NeonMotion.emphasized,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: !widget.active && !widget.leaving,
    child: IgnorePointer(
      ignoring: widget.leaving,
      child: ExcludeSemantics(
        excluding: widget.leaving,
        child: TickerMode(
          enabled: widget.active,
          child: ExcludeFocus(
            excluding: !widget.active,
            child: NotificationListener<ScrollNotification>(
              onNotification: (event) {
                if (event.depth == 0 &&
                    event.metrics.axis == Axis.vertical &&
                    event.context != null) {
                  _main = Scrollable.maybeOf(event.context!);
                }
                return false;
              },
              child: FadeTransition(
                opacity: widget.active
                    ? widget.progress
                    : kAlwaysCompleteAnimation,
                child: AnimatedBuilder(
                  animation: widget.active || widget.leaving
                      ? widget.progress
                      : kAlwaysCompleteAnimation,
                  builder: (context, child) => FractionalTranslation(
                    translation: Offset(
                      widget.leaving ? widget.progress.value : 0,
                      0,
                    ),
                    child: ColoredBox(
                      color: widget.leaving
                          ? context.neon.canvas
                          : Colors.transparent,
                      child: Transform.translate(
                        offset: Offset(
                          0,
                          widget.active ? (1 - widget.progress.value) * 8 : 0,
                        ),
                        child: child,
                      ),
                    ),
                  ),
                  child: RepaintBoundary(child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
