import 'dart:async';
import 'dart:math' show Random;
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

import 'desktop_platform.dart';
import 'accounts.dart';
import 'ai/ai_connections.dart';
import 'app_language.dart';
import 'appearance.dart';
import 'diagnostic_log.dart';
import 'ai/ai_settings.dart';
import 'classifier.dart' show MusicClassifier;
import 'classifier_page.dart';
import 'cloud_collection_art.dart';
import 'cloud_library.dart';
import 'cloud_playback.dart';
import 'collection_page.dart';
import 'collection_store.dart';
import 'local_audio_ui.dart';
import 'local_mix_ui.dart';
import 'design.dart';
import 'desktop_lyrics.dart';
import 'desktop_controls.dart';
import 'player_preferences.dart';
import 'global_music_search.dart';
import 'playlist_search.dart';
import 'library.dart';
import 'lyrics_controller.dart';
import 'lyrics_page.dart';
import 'local_cover_lookup.dart';
import 'mobile/accounts.dart';
import 'mobile/ai.dart';
import 'mobile/landing.dart';
import 'mobile/library.dart';
import 'mobile/neon.dart';
import 'mobile/player.dart';
import 'mobile/player_route.dart';
import 'mobile/plugins.dart';
import 'mobile/sense.dart';
import 'mobile/settings.dart';
import 'motion.dart';
import 'playback.dart';
import 'playback_popover.dart';
import 'plugin_features.dart';
import 'sense/controller.dart';
import 'sense/page.dart';
import 'sense/tags.dart';
import 'plugin_hub.dart';
import 'plugin_registry.dart';
import 'plugin_tracks.dart';
import 'queue_page.dart';
import 'sources.dart';
import 'settings_page.dart';
import 'track_art.dart';
import 'transport.dart';
import 'unified_music.dart';
import 'update_controller.dart';
import 'updates.dart';

part 'mobile/shell.dart';

enum _HomeSection {
  library('本地音乐', Icons.library_music_outlined, Icons.library_music_rounded),
  favorites('我喜欢的', Icons.favorite_border_rounded, Icons.favorite_rounded),
  playlists('歌单', Icons.playlist_play_rounded, Icons.playlist_play_rounded),
  albums('专辑', Icons.album_outlined, Icons.album_rounded),
  artists('歌手', Icons.person_outline_rounded, Icons.person_rounded),
  history('最近播放', Icons.history_rounded, Icons.history_rounded),
  search('搜索', Icons.search_rounded, Icons.search_rounded),
  settings('设置', Icons.settings_outlined, Icons.settings_rounded),
  plugins('插件中心', Icons.extension_outlined, Icons.extension_rounded),
  sense('XL Sense', Icons.radio_outlined, Icons.radio_rounded),
  classifier('AI 分类', Icons.auto_awesome_outlined, Icons.auto_awesome_rounded);

  const _HomeSection(this.label, this.icon, this.activeIcon);

  final String label;
  final IconData icon;
  final IconData activeIcon;

  String localized(BuildContext context) => tr(context, label, switch (this) {
    _HomeSection.library => 'Local music',
    _HomeSection.favorites => 'Favorites',
    _HomeSection.playlists => 'Playlists',
    _HomeSection.albums => 'Albums',
    _HomeSection.artists => 'Artists',
    _HomeSection.history => 'Recently played',
    _HomeSection.search => 'Search',
    _HomeSection.settings => 'Settings',
    _HomeSection.plugins => 'Plugins',
    _HomeSection.sense => label,
    _HomeSection.classifier => 'AI classification',
  });

  ValueKey<String> get navKey => ValueKey(
    this == _HomeSection.search ? 'global-search-entry' : 'nav-$name',
  );

  bool get isLocalView =>
      this == _HomeSection.library ||
      this == _HomeSection.albums ||
      this == _HomeSection.artists;

  bool get isLibraryFamily => switch (this) {
    _HomeSection.library ||
    _HomeSection.favorites ||
    _HomeSection.playlists ||
    _HomeSection.albums ||
    _HomeSection.artists ||
    _HomeSection.history => true,
    _ => false,
  };

  CollectionSection? get collectionSection => switch (this) {
    _HomeSection.favorites => CollectionSection.favorites,
    _HomeSection.playlists => CollectionSection.playlists,
    _HomeSection.albums => CollectionSection.albums,
    _HomeSection.artists => CollectionSection.artists,
    _HomeSection.history => CollectionSection.history,
    _ => null,
  };
}

const _navigationIds = [
  'search',
  'library',
  'favorites',
  'playlists',
  'history',
  'plugins',
];
const _settingsEntry = FeatureEntry('settings');

extension _NavigationEntry on FeatureEntry {
  _HomeSection? get section => added ? null : _HomeSection.values.byName(id);

  ValueKey<String> get navKey => section?.navKey ?? ValueKey('nav-$id');

  String title(BuildContext context, {bool tooltip = false}) =>
      label ??
      (tooltip && section == _HomeSection.search
          ? tr(
              context,
              '搜索歌曲、歌手、专辑或歌单',
              'Search songs, artists, albums or playlists',
            )
          : section!.localized(context));

  IconData glyph(bool selected) => pluginFeatureIcon(
    icon,
    (selected ? section?.activeIcon : section?.icon) ??
        Icons.extension_outlined,
  );
}

class Home extends StatefulWidget {
  const Home({
    required this.library,
    required this.deck,
    required this.sources,
    required this.lyricProviders,
    this.accounts,
    this.preferences,
    this.desktop,
    this.mobile = false,
    super.key,
  });

  final Library library;
  final Deck deck;
  final SourceStore sources;
  final List<LyricProvider> lyricProviders;
  final AccountController? accounts;
  final PlayerPreferences? preferences;
  final DesktopControls? desktop;
  final bool mobile;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with SingleTickerProviderStateMixin {
  static const CloudSource _qqWebSource = (
    platform: AccountPlatform.qq,
    web: true,
  );
  late _HomeSection section;
  late final PlayerPreferences _preferences;
  late final AiConnections? _ai;
  late final UpdateController? _updates;
  final _unavailableShortcuts = ValueNotifier<Set<PlayerCommand>>(const {});
  String? _lastPlayingPath;
  bool _queueOpen = false;
  late final _queueMotion = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        setState(() {});
      }
    });
  bool _localFilterOpen = false;
  CloudSource? _pendingCloudSource;
  String? _selectedShortcut;
  AccountItem? _pendingCloudPlaylist;
  late final Catalog catalog;
  late final LyricsController lyrics;
  late final DesktopLyricsController desktopLyrics;
  late final AccountController accounts;
  late final bool _ownsAccounts;
  late final PluginRegistry plugins;
  late final CloudLibrary cloudLibrary;
  late final CloudPlayback cloudPlayback;
  late final SenseController sense;
  AppLifecycleListener? _stateLifecycle;
  late final CollectionStore collections;
  late final LocalCoverLookup localCovers;
  late final StreamSubscription<String> errors;
  final search = TextEditingController();
  final _homeFocus = FocusScopeNode(debugLabel: 'Music workspace');
  final _globalSearchFocus = FocusNode();
  MusicSearchRequest? _searchRequest;
  final _phone = GlobalKey<_MobileShellState>();
  final _favoriteRevision = ValueNotifier(0);
  bool _nowPlayingOpen = false;
  final _favoriteWrites = <String>{};
  String? _requestedFavoriteSource;

  @override
  void initState() {
    super.initState();
    _preferences =
        widget.preferences ??
        PlayerPreferences(
          startPage: widget.mobile ? StartPage.home : StartPage.library,
        );
    section = switch (_preferences.startPage) {
      StartPage.home ||
      StartPage.nowPlaying ||
      StartPage.library => _HomeSection.library,
      StartPage.favorites => _HomeSection.favorites,
      StartPage.playlists => _HomeSection.playlists,
    };
    catalog = Catalog(widget.library)..reload();
    final library = widget.library;
    final root = library is LocalLibrary ? library.root : null;
    _updates = root == null || !Updates.configured
        ? null
        : (UpdateController(
            root,
            onNewVersion: (version) {
              if (mounted) {
                message(
                  context,
                  tr(
                    context,
                    'XLMusic $version 已发布，可在「设置 → 关于与更新」安装',
                    'XLMusic $version is available in Settings → About and updates.',
                  ),
                );
              }
            },
          )..load());
    _ai = root == null || !hasMusicWorkspace
        ? null
        : (AiConnections(
            root: root,
            nativeCall: (method, args) =>
                const MethodChannel('com.xinglanzhenke.xlmusic/accounts')
                    .invokeMethod<Object?>(method, args),
          )..load());
    lyrics = LyricsController(
      widget.deck,
      providers: widget.lyricProviders,
      root: root,
      progressive: widget.mobile,
    );
    desktopLyrics = DesktopLyricsController(root, widget.deck, lyrics)..load();
    final injectedAccounts = widget.accounts;
    _ownsAccounts = injectedAccounts == null;
    accounts = injectedAccounts ?? (AccountController(root)..load());
    plugins = PluginRegistry(widget.sources)..addListener(_checkShortcut);
    final pluginsReady = plugins.load();
    accounts.addListener(_checkConnections);
    _checkConnections();
    cloudLibrary = CloudLibrary(accounts, plugins: plugins);
    cloudPlayback = CloudPlayback(widget.deck, accounts, plugins: plugins);
    collections = CollectionStore(
      root,
      widget.deck,
      widget.library,
      historyAccount: cloudPlayback.historyAccount,
      pluginByName: plugins.byName,
    );
    sense = SenseController(
      root,
      collections,
      cloudLibrary,
      cloudPlayback,
      plugins,
      _ai,
    )..load(collections.load());
    if (hasDesktopWorkspace) {
      _stateLifecycle = AppLifecycleListener(onExitRequested: _flushBeforeExit);
    } else if (hasMusicWorkspace) {
      _stateLifecycle = AppLifecycleListener(
        onPause: () {
          final deck = widget.deck;
          if (deck is PlaybackDeck) unawaited(deck.savePlaybackState());
          unawaited(_flushBeforeExit());
          unawaited(diagnosticLog.flush());
        },
      );
    }
    localCovers = LocalCoverLookup(accounts, collections);
    if (hasMusicWorkspace && widget.deck is NativeDeck) {
      localCovers.addListener(_syncSystemCover);
      _syncSystemCover();
    }
    widget.deck.addListener(_loadCurrentFavorite);
    errors = widget.deck.errors.stream.listen(_showPlaybackError);
    widget.deck.addListener(_notifyTrackChange);
    _preferences.addListener(_applyPlaybackPreferences);
    _applyPlaybackPreferences();
    widget.desktop?.listen(
      (command) => unawaited(_shortcut(command, global: true)),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_initializeDesktopControls());
      if (_preferences.startPage == StartPage.nowPlaying) {
        unawaited(_showNowPlaying(allowEmpty: true));
      }
      unawaited(_startPlayback(pluginsReady));
    });
  }

  void _applyPlaybackPreferences() {
    widget.deck.fadePlayback = _preferences.fade;
    widget.deck.transitionSeconds = _preferences.transitionSeconds;
    widget.deck.skipOnFailure = _preferences.skipOnFailure;
    widget.deck.smartTransition = _preferences.smartTransition;
    if (_preferences.notification && widget.deck.playing) {
      _lastPlayingPath ??= widget.deck.current?.path;
    } else if (!_preferences.notification) {
      _lastPlayingPath = null;
    }
  }

  Future<void> _initializeDesktopControls() async {
    final desktop = widget.desktop;
    if (desktop == null) return;
    try {
      await desktop.setBackground(_preferences.background);
    } on PlatformException catch (error) {
      debugPrint('无法设置后台运行 · ${error.code}');
    } on MissingPluginException {
      return;
    }
    for (final command in PlayerCommand.values) {
      final binding = _preferences.globalShortcut(command);
      if (!mounted || binding == null) continue;
      try {
        await desktop.setShortcut(command, binding);
      } on StateError {
        if (mounted) {
          _unavailableShortcuts.value = {
            ..._unavailableShortcuts.value,
            command,
          };
        }
      }
    }
  }

  Future<void> _setGlobalShortcut(
    PlayerCommand command,
    ShortcutBinding? binding,
  ) async {
    await widget.desktop?.setShortcut(command, binding);
    if (mounted) {
      _unavailableShortcuts.value = {..._unavailableShortcuts.value}
        ..remove(command);
    }
    await _preferences.setShortcut(command, binding, global: true);
  }

  void _notifyTrackChange() {
    final desktop = widget.desktop;
    final deck = widget.deck;
    final track = deck.current;
    if ((desktop == null && !widget.mobile) ||
        !_preferences.notification ||
        !deck.playing ||
        track == null) {
      return;
    }
    final previous = _lastPlayingPath;
    _lastPlayingPath = track.path;
    if (previous == null || previous == track.path) return;
    unawaited(_postTrackNotification(desktop, track));
  }

  Future<void> _postTrackNotification(
    DesktopControls? desktop,
    LibraryTrack track,
  ) async {
    try {
      if (desktop != null) {
        await desktop.notifyTrack(track.title, track.artist);
      } else {
        await const MethodChannel('com.xinglanzhenke.xlmusic/mobile')
            .invokeMethod<void>('notifyTrack', {
              'title': track.title,
              'artist': track.artist,
            });
      }
    } on PlatformException {
      // The system may deny notification delivery.
    }
  }

  Future<void> _startPlayback(Future<void> pluginsReady) async {
    final deck = widget.deck;
    await guard(context, () async {
      if (deck is PlaybackDeck) {
        await cloudPlayback.restoreQueue(pluginsReady: pluginsReady);
        if (!mounted) return;
        if (deck.missingStartupTrack) {
          message(
            context,
            tr(
              context,
              '上次播放的歌曲暂不可用，已暂停。请检查平台登录或本地文件',
              'Last track unavailable. Check your music account or local file.',
            ),
          );
          return;
        }
        if (!_preferences.autoPlay) return;
        if (!deck.canStartLibrary) {
          await deck.resumeOnStartup();
          return;
        }
      }
      if (!_preferences.autoPlay) return;
      if (deck.current != null) {
        if (!deck.playing) await deck.toggle();
        return;
      }
      final tracks = await catalog.allTracks();
      if (mounted &&
          deck.current == null &&
          (deck is! PlaybackDeck || deck.canStartLibrary) &&
          _preferences.autoPlay &&
          tracks.isNotEmpty) {
        await deck.openQueue(tracks, 0);
      }
    });
  }

  Future<void> _shortcut(PlayerCommand command, {bool global = false}) async {
    if (!mounted) return;
    final deck = widget.deck;
    await guard(context, () async {
      switch (command) {
        case PlayerCommand.toggle:
          await deck.toggle();
        case PlayerCommand.previous:
          await deck.step(-1);
        case PlayerCommand.next:
          await deck.step(1);
        case PlayerCommand.volumeUp:
          await deck.setVolume((deck.volume + 5).clamp(0.0, 100.0));
        case PlayerCommand.volumeDown:
          await deck.setVolume((deck.volume - 5).clamp(0.0, 100.0));
        case PlayerCommand.favorite:
          _currentFavorite().action?.call();
        case PlayerCommand.search:
          if (global) await widget.desktop?.reveal();
          if (!mounted) return;
          _openSearch();
      }
    });
  }

  KeyEventResult _handleShortcut(KeyEvent event, {required bool home}) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    final editing =
        _globalSearchFocus.hasFocus ||
        focusContext?.widget is EditableText ||
        focusContext?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (editing &&
        event.logicalKey == LogicalKeyboardKey.space &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed) {
      // Forward the keystroke to text input without activating another widget.
      return KeyEventResult.skipRemainingHandlers;
    }
    if (home &&
        _queueOpen &&
        const SingleActivator(LogicalKeyboardKey.escape)
            .accepts(event, keyboard)) {
      _closeQueue();
      return KeyEventResult.handled;
    }
    for (final command in PlayerCommand.values) {
      final binding = _preferences.localShortcut(command);
      if (binding == null || !binding.activator.accepts(event, keyboard)) {
        continue;
      }
      if (editing && !binding.control && !binding.alt && !binding.meta) {
        return KeyEventResult.skipRemainingHandlers;
      }
      unawaited(_shortcut(command));
      return KeyEventResult.handled;
    }
    if (_preferences.usesAlternateSearch &&
        alternateSearchShortcut.activator.accepts(event, keyboard)) {
      unawaited(_shortcut(PlayerCommand.search));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _shortcuts(Widget child, {bool home = false}) => FocusScope(
    node: home ? _homeFocus : null,
    autofocus: true,
    skipTraversal: true,
    onKeyEvent: (_, event) => _handleShortcut(event, home: home),
    child: child,
  );

  final _reported = <AccountPlatform, AccountErrorCode>{};
  bool _noticePending = false;
  void _checkConnections() {
    final issues = accounts.connectionIssues;
    _reported.removeWhere((p, _) => !issues.containsKey(p));
    if (_noticePending ||
        !issues.entries.any((e) => _reported[e.key] != e.value)) {
      return;
    }
    _noticePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _noticePending = false;
      if (!mounted) return;
      final lines = <String>[];
      for (final e in accounts.connectionIssues.entries) {
        if (_reported[e.key] == e.value) continue;
        _reported[e.key] = e.value;
        lines.add(connectionIssueText(context, e));
      }
      if (lines.isNotEmpty) message(context, lines.join('\n'));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showPlaybackError(String reason) {
    if (!mounted) return;
    final deck = widget.deck;
    final failed = deck.current;
    // The deck already distinguishes an actionable retry from a denied grant.
    const retry = '，请重试';
    if (failed is! TransientTrack || deck.playing || !reason.endsWith(retry)) {
      message(
        context,
        tr(context, '播放失败 · $reason', 'Playback failed · $reason'),
      );
      return;
    }
    message(
      context,
      tr(
        context,
        '播放失败 · ${reason.substring(0, reason.length - retry.length)}',
        'Playback failed · ${reason.substring(0, reason.length - retry.length)}',
      ),
      onRetry: () {
        // An older notification must never restart a new song or session.
        if (!mounted ||
            !identical(widget.deck, deck) ||
            !identical(deck.current, failed) ||
            deck.playing) {
          return;
        }
        unawaited(guard(context, () => deck.jump(deck.index)));
      },
    );
  }

  void _syncSystemCover() {
    (widget.deck as NativeDeck).mediaSession?.setCoverLoader((track) async {
      if (track is TransientTrack) {
        final platform = track.coverPlatform;
        final url = track.coverUrl;
        if (platform == null || url == null) return null;
        return CloudPlaylistArt.cachedArtwork(platform, url) ??
            await CloudPlaylistArt.coverBytes(platform, url);
      }
      final embedded = await TrackArt.loadShared(track);
      if (embedded != null ||
          !mounted ||
          !identical(widget.deck.current, track)) {
        return embedded;
      }
      return localCovers.find(track, playing: true);
    });
  }

  Future<AppExitResponse> _flushBeforeExit() async {
    try {
      await Future.wait([
        sense.flush(),
        _preferences.saved,
        appLanguage.saved,
        appearance.saved,
      ]).timeout(const Duration(seconds: 3));
    } catch (error, trace) {
      diagnosticLog.record(
        DiagnosticEvent.stateFlushFailed,
        error: error,
        stack: trace,
      );
    }
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _stateLifecycle?.dispose();
    _queueMotion.dispose();
    errors.cancel();
    _preferences.removeListener(_applyPlaybackPreferences);
    sense.dispose();
    _ai?.dispose();
    _updates?.dispose();
    widget.deck.removeListener(_notifyTrackChange);
    widget.desktop?.stopListening();
    _unavailableShortcuts.dispose();
    _favoriteRevision.dispose();
    if (widget.preferences == null) _preferences.dispose();
    search.dispose();
    _globalSearchFocus.dispose();
    _homeFocus.dispose();
    widget.deck.removeListener(_loadCurrentFavorite);
    catalog.dispose();
    cloudPlayback.dispose();
    accounts.removeListener(_checkConnections);
    cloudLibrary.dispose();
    plugins
      ..removeListener(_checkShortcut)
      ..dispose();
    CloudPlaylistArt.clearCache();
    localCovers.removeListener(_syncSystemCover);
    if (hasMusicWorkspace && widget.deck is NativeDeck) {
      (widget.deck as NativeDeck).mediaSession?.setCoverLoader(null);
    }
    localCovers.dispose();
    collections.dispose();
    if (_ownsAccounts) {
      accounts.dispose();
    }
    desktopLyrics.dispose();
    lyrics.dispose();
    super.dispose();
  }

  void _searchFromPlugin(String query, {required bool artists}) {
    final term = query.trim();
    if (!mounted || term.isEmpty) return;
    _openSearch(request: MusicSearchRequest(term, artists: artists));
  }

  void _openSearch({MusicSearchRequest? request}) {
    if (widget.mobile) {
      _phone.currentState?.openSearch(request);
      return;
    }
    // A track menu can be over the main queue, or over the player and its
    // independent queue route. Restore the workspace before focusing search.
    final homeRoute = ModalRoute.of(context);
    if (homeRoute != null) {
      Navigator.of(context)
          .popUntil((route) => route == homeRoute || route.isFirst);
    }
    if (request != null || section != _HomeSection.search) {
      setState(() => _searchRequest = request);
    }
    select(_HomeSection.search);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && section == _HomeSection.search) {
        _globalSearchFocus.requestFocus();
      }
    });
  }

  Future<void> _showNowPlaying({bool allowEmpty = false}) async {
    final track = widget.deck.current;
    if ((!allowEmpty && track == null) || _nowPlayingOpen) return;
    if (widget.mobile) {
      _nowPlayingOpen = true;
      try {
        await _phone.currentState?.openPlayer();
      } finally {
        _nowPlayingOpen = false;
      }
      return;
    }
    final navigator = Navigator.of(context);
    final duration = Motion.duration(context, Motion.surface);
    _nowPlayingOpen = true;
    final route = ModalBottomSheetRoute<void>(
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      isScrollControlled: true,
      isDismissible: false,
      showDragHandle: false,
      useSafeArea: true,
      modalBarrierColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      shape: const RoundedRectangleBorder(),
      elevation: 0,
      sheetAnimationStyle: AnimationStyle(
        duration: duration,
        reverseDuration: duration,
        // Flutter reapplies this curve at the point where a drag ends. Start
        // moving immediately from that position and slow down near the end.
        curve: Motion.easeOut,
        reverseCurve: Motion.easeOut.flipped,
      ),
      builder: (sheetContext) {
        return _shortcuts(
          LocalCoverScope(
            lookup: localCovers,
            child: Material(
              key: const ValueKey('now-playing-sheet'),
              color: sheetContext.palette.canvas,
              child: SafeArea(
                child: SizedBox.expand(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (AmbientAura.showPageBackground(sheetContext))
                        ListenableBuilder(
                          listenable: widget.deck,
                          builder: (ctx, _) {
                            final p = ctx.palette;
                            final current = widget.deck.current;
                            final trackPalette = current == null
                                ? null
                                : TrackPalette.of(
                                    (current.album.isEmpty
                                            ? current.title
                                            : current.album)
                                        .hashCode,
                                    brightness: p.brightness,
                                  );
                            return AmbientAura(
                              color: trackPalette?.glow ?? p.accent,
                              secondaryColor:
                                  trackPalette?.primary ?? p.accentSecondary,
                              alignment: const Alignment(-0.52, -0.35),
                              secondaryAlignment: const Alignment(0.75, 0.55),
                              radius: 1.38,
                              intensity: p.isDark ? 0.22 : 0.13,
                            );
                          },
                        ),
                      Column(
                        children: [
                          SizedBox(
                            key: const ValueKey('now-playing-drag-handle'),
                            height: actionButtonHeight + 4,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Center(
                                  child: Tooltip(
                                    message: tr(
                                      sheetContext,
                                      '拖动收起 · 触控板可双指下滑',
                                      'Drag to close · Swipe down with two fingers',
                                    ),
                                    child: SizedBox(
                                      width: 96,
                                      height: actionButtonHeight,
                                      child: Center(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            color: sheetContext.palette.subtle
                                                .withValues(alpha: .42),
                                          ),
                                          child: const SizedBox(
                                            width: 40,
                                            height: 4,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 14),
                                    child: IconButton(
                                      tooltip: tr(
                                        context,
                                        '收起播放页',
                                        'Collapse player',
                                      ),
                                      style: IconButton.styleFrom(
                                        backgroundColor: sheetContext
                                            .palette
                                            .panel
                                            .withValues(
                                              alpha: sheetContext.palette.isDark
                                                  ? .48
                                                  : .65,
                                            ),
                                        side: BorderSide(
                                          color: sheetContext.palette.line
                                              .withValues(alpha: .8),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                      ),
                                      onPressed: () =>
                                          Navigator.of(sheetContext).pop(),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: ListenableBuilder(
                              listenable: Listenable.merge([
                                widget.deck,
                                collections,
                                cloudLibrary,
                              ]),
                              builder: (context, _) {
                                final favorite = _currentFavorite();
                                return LyricsPage(
                                  lyrics,
                                  immersive: true,
                                  desktopLyrics: hasDesktopWorkspace
                                      ? desktopLyrics
                                      : null,
                                  isFavorite: favorite.selected,
                                  favoriteBusy: favorite.busy,
                                  favoriteSource: favorite.source,
                                  onToggleFavorite: favorite.action,
                                );
                              },
                            ),
                          ),
                          NowPlayingControls(
                            widget.deck,
                            onQueue: () => _showNowPlayingQueue(sheetContext),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    try {
      await navigator.push(route);
      await route.completed;
    } finally {
      _nowPlayingOpen = false;
    }
  }

  void _showNowPlayingQueue(BuildContext sheetContext) {
    if (ModalRoute.isCurrentOf(sheetContext) != true) return;
    final navigator = Navigator.of(sheetContext);
    final duration = Motion.duration(sheetContext, Motion.normal);
    unawaited(
      navigator.push<void>(
        PageRouteBuilder<void>(
          transitionDuration: duration,
          reverseTransitionDuration: Motion.duration(
            sheetContext,
            Motion.press,
          ),
          transitionsBuilder: (_, animation, _, child) => FadeTransition(
            opacity: animation.drive(CurveTween(curve: Curves.easeInOut)),
            child: child,
          ),
          pageBuilder: (queueContext, _, _) {
            void close() {
              if (ModalRoute.isCurrentOf(queueContext) == true) navigator.pop();
            }

            return _shortcuts(
              _workspaceScope(
                Scaffold(
                  body: SafeArea(
                    child: QueueStage(
                      radioBar: SenseQueueBar(controller: sense),
                      key: const ValueKey('now-playing-queue-stage'),
                      deck: widget.deck,
                      store: collections,
                      lyrics: lyrics,
                      onClose: close,
                      onOpenLyrics: close,
                    ),
                  ),
                  bottomNavigationBar: SafeArea(
                    top: false,
                    child: NowPlayingControls(widget.deck),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _loadCurrentFavorite() {
    final track = widget.deck.current;
    final row = track is TransientTrack ? track.musicRow : null;
    if (row == null || !_canChangeFavorite(row)) {
      _requestedFavoriteSource = null;
      return;
    }
    if (_requestedFavoriteSource == row.key) return;
    _requestedFavoriteSource = row.key;
    final page = cloudLibrary.page(CloudSection.favorites, row.source);
    if (!(page.loading || page.error != null) && !page.loaded) {
      unawaited(cloudLibrary.load(CloudSection.favorites, row.source));
    }
  }

  bool _canChangeFavorite(CloudMusicRow row) =>
      row.source.canFavorite(accounts);

  ({bool selected, bool busy, String? source, VoidCallback? action})
  _currentFavorite() {
    final track = widget.deck.current;
    if (track is! TransientTrack) {
      return (
        selected: track != null && collections.isFavorite(track),
        busy: false,
        source: null,
        action: track == null
            ? null
            : () => guard(context, () => collections.toggleFavorite(track)),
      );
    }
    final row = track.musicRow;
    if (row == null) {
      return (selected: false, busy: false, source: null, action: null);
    }
    if (collections.canBookmarkTrack(track)) {
      return (
        selected: collections.isFavorite(track),
        busy: false,
        source: tr(context, '本机收藏', 'Local favorites'),
        action: () => guard(context, () => collections.toggleFavorite(track)),
      );
    }
    final page = cloudLibrary.page(CloudSection.favorites, row.source);
    final source = row.source.title(accounts);
    final selected = page.items.any((item) => item.id == row.item.id);
    final busy = _favoriteWrites.contains(row.key);
    return (
      selected: selected,
      busy: busy,
      source: source,
      action: !_canChangeFavorite(row) || busy
          ? null
          : () => _toggleCloudFavorite(track, row),
    );
  }

  Future<void> _toggleCloudFavorite(
    TransientTrack track,
    CloudMusicRow row,
  ) async {
    if (!identical(widget.deck.current, track) ||
        !_favoriteWrites.add(row.key)) {
      return;
    }
    _favoriteRevision.value++;
    if (!widget.mobile) setState(() {});
    try {
      final selected = cloudLibrary
          .page(CloudSection.favorites, row.source)
          .items
          .any((item) => item.id == row.item.id);
      await cloudLibrary.setFavorite(
        row.source,
        row.item,
        !selected,
        canWrite: () =>
            mounted &&
            identical(widget.deck.current, track) &&
            cloudPlayback.isCurrentCloudTrack(track),
      );
    } on AccountException catch (error) {
      if (mounted && error.code != AccountErrorCode.cancelled) {
        message(context, error.message);
      }
    } catch (_) {
      if (mounted) {
        message(
          context,
          tr(context, '收藏操作失败，请重试', 'Could not update favorites. Try again.'),
        );
      }
    } finally {
      _favoriteWrites.remove(row.key);
      if (mounted) {
        _favoriteRevision.value++;
        if (!widget.mobile) setState(() {});
      }
    }
  }

  void _toggleQueue() => _setQueueOpen(!_queueOpen);

  void _closeQueue() => _setQueueOpen(false);

  void _setQueueOpen(bool open) {
    if (_queueOpen == open) return;
    setState(() => _queueOpen = open);
    _queueMotion
      ..duration = Motion.duration(context, Motion.normal)
      ..reverseDuration = Motion.duration(context, Motion.press);
    if (open) {
      _queueMotion.forward();
    } else {
      _queueMotion.reverse();
    }
  }

  void _checkShortcut() {
    if (!mounted) return;
    if (section == _HomeSection.sense) {
      final id = _selectedShortcut?.split(':').first;
      final ranker = id == null ? null : plugins.recommender(id);
      if (ranker == null) {
        select(_HomeSection.library);
      } else {
        sense.select(ranker);
      }
      return;
    }
    if (section != _HomeSection.classifier) return;
    final active = plugins.classifier(_selectedShortcut!.split(':').first);
    if (active == null) select(_HomeSection.library);
  }

  void select(_HomeSection next, {String? shortcut}) {
    if (section != next ||
        _selectedShortcut != shortcut ||
        _queueOpen ||
        _pendingCloudSource != null ||
        _pendingCloudPlaylist != null) {
      setState(() {
        section = next;
        _selectedShortcut = shortcut;
        _pendingCloudSource = null;
        _pendingCloudPlaylist = null;
      });
      _closeQueue();
      if (next != _HomeSection.search) {
        if (_globalSearchFocus.hasFocus) _globalSearchFocus.unfocus();
        _homeFocus.requestFocus();
      }
    }
  }

  String _selectedEntry(List<FeatureEntry> entries) {
    // Multiple packages may point at the same destination. Prefer the one
    // the user chose, falling back to the first remaining shortcut.
    String? fallback;
    for (final entry in entries) {
      final selected = switch (entry.command) {
        'open.sense' =>
          section == _HomeSection.sense && _selectedShortcut == entry.id,
        'open.classifier' =>
          section == _HomeSection.classifier && _selectedShortcut == entry.id,
        'open.albums' => section == _HomeSection.albums,
        'open.artists' => section == _HomeSection.artists,
        'open.platformPlaylists' =>
          section == _HomeSection.playlists &&
              entry.platform == _pendingCloudSource?.platform,
        'open.platformFavorites' =>
          section == _HomeSection.favorites &&
              entry.platform == _pendingCloudSource?.platform,
        _ => false,
      };
      if (selected) {
        if (entry.id == _selectedShortcut) return entry.id;
        fallback ??= entry.id;
      }
    }
    return fallback ??
        (section.isLocalView ? _HomeSection.library.name : section.name);
  }

  void _navigate(FeatureEntry entry) {
    if (entry.section case final destination?) {
      if (destination == _HomeSection.search) {
        _openSearch();
      } else {
        select(destination);
      }
      return;
    }
    switch (entry.command) {
      case 'open.sense':
        final plugin = plugins.recommender(entry.id.split(':').first);
        if (plugin != null) {
          sense.select(plugin);
          select(_HomeSection.sense, shortcut: entry.id);
        }
      case 'open.classifier':
        if (plugins.classifier(entry.id.split(':').first) != null) {
          select(_HomeSection.classifier, shortcut: entry.id);
        }
      case 'open.albums':
        select(_HomeSection.albums, shortcut: entry.id);
      case 'open.artists':
        select(_HomeSection.artists, shortcut: entry.id);
      case 'open.queue':
        _setQueueOpen(true);
      case 'open.player':
        unawaited(_showNowPlaying(allowEmpty: true));
      case 'open.platformPlaylists' || 'open.platformFavorites':
        final platform = entry.platform;
        if (platform != null && plugins.contains(platform)) {
          _openPlatform(
            platform,
            favorites: entry.command == 'open.platformFavorites',
            shortcut: entry.id,
          );
        }
      case 'play.shuffle':
        final tracks = collections.allTracks;
        if (tracks.isEmpty) {
          message(
            context,
            tr(context, '本地曲库还没有歌曲', 'Your local library is empty'),
          );
          return;
        }
        catalog.cancelAllTracks();
        final start = Random().nextInt(tracks.length);
        final deck = widget.deck;
        unawaited(
          guard(context, () async {
            await deck.openQueue(tracks, start, mode: PlayMode.shuffle);
          }),
        );
    }
  }

  void _openPlatform(
    PluginPlatform platform, {
    required bool favorites,
    String? shortcut,
  }) {
    final active = plugins.byId(platform.id);
    if (active == null) return;
    final CloudSource source = (platform: active, web: false);
    final supported = favorites
        ? cloudLibrary.sources(CloudSection.favorites).contains(source)
        : [
            CloudSection.playlists,
            CloudSection.recommendations,
            CloudSection.daily,
          ].any((section) => cloudLibrary.sources(section).contains(source));
    if (!supported) {
      _openSearch();
      return;
    }
    setState(() {
      _pendingCloudSource = source;
      _selectedShortcut = shortcut;
      _pendingCloudPlaylist = null;
      section = favorites ? _HomeSection.favorites : _HomeSection.playlists;
    });
    _closeQueue();
  }

  void _openQqFavorites() {
    setState(() {
      _pendingCloudSource = _qqWebSource;
      _pendingCloudPlaylist = null;
      section = _HomeSection.favorites;
    });
    _closeQueue();
  }

  void _openQqPlaylists([AccountItem? playlist]) {
    setState(() {
      _pendingCloudSource = _qqWebSource;
      _pendingCloudPlaylist =
          playlist != null && cloudLibrary.isAutomaticQq(_qqWebSource)
          ? playlist
          : null;
      section = _HomeSection.playlists;
    });
    _closeQueue();
  }

  Future<void> _playCatalog({LibraryTrack? anchor}) async {
    await guard(context, () async {
      final List<LibraryTrack> all;
      try {
        all = await catalog.allTracks();
      } on CatalogRequestCancelled {
        return;
      }
      if (!mounted || all.isEmpty) return;
      var start = 0;
      if (anchor != null) {
        final found = all.indexWhere((t) => t.path == anchor.path);
        if (found < 0) return;
        start = found;
      }
      if (anchor == null) {
        await widget.deck.openQueue(all, start);
      } else {
        await widget.deck.open(all, start);
      }
    });
  }

  Future<void> _playCollectionTracks(List<LibraryTrack> tracks, int start) {
    catalog.cancelAllTracks();
    return widget.deck.open(tracks, start);
  }

  Future<void> _playCollectionQueue(List<LibraryTrack> tracks, int start) {
    catalog.cancelAllTracks();
    return widget.deck.openQueue(tracks, start);
  }

  Future<void> _playNextTrack(LibraryTrack track) =>
      widget.deck.playNext(track);

  Future<int?> _importTracks(
    bool folder, {
    MusicImport action = MusicImport.pick,
  }) async {
    final n = await catalog.add(folder, action: action);
    if (!mounted || n == null) return n;
    if (n > 0 && search.text.isNotEmpty) {
      search.clear();
      catalog.filter('');
    }
    if (n > 0) TrackArt.clearCache();
    await collections.refresh();
    return n;
  }

  Future<void> add(bool folder, {MusicImport action = MusicImport.pick}) =>
      guard(context, () async {
        final n = await _importTracks(folder, action: action);
        if (!mounted || n == null) return;
        message(
          context,
          n > 0
              ? tr(context, '已新增或更新 $n 首歌曲', 'Tracks added or updated: $n')
              : tr(context, '没有可新增的歌曲', 'No new tracks to add'),
        );
      });

  Future<void> _removeTrack(LibraryTrack track) => guard(context, () async {
    await catalog.remove(track);
    TrackArt.evict(track.path);
    await collections.refresh();
  });

  Widget _workspaceScope(Widget child) => PluginFeatures(
    registry: plugins,
    onSearch: _searchFromPlugin,
    onSearchAlbum: widget.mobile
        ? (query) => _openSearch(
            request: MusicSearchRequest(query, artists: false, albums: true),
          )
        : null,
    onAction: (context, platform, track, action) => widget.mobile
        ? showMobilePluginTracksSheet(
            context,
            platform: platform,
            track: track,
            action: action,
            deck: widget.deck,
            collections: collections,
            cloudPlayback: cloudPlayback,
            cloudLibrary: cloudLibrary,
            sense: sense,
            onRemove: _removeTrack,
            onSearch: (query, artists) =>
                _searchFromPlugin(query, artists: artists),
          )
        : showPluginTracks(
            context,
            platform: platform,
            track: track,
            action: action,
            deck: widget.deck,
            store: collections,
            cloudPlayback: cloudPlayback,
            cloudLibrary: cloudLibrary,
          ),
    child: LocalCoverScope(lookup: localCovers, child: child),
  );

  @override
  Widget build(BuildContext context) => _shortcuts(
    _workspaceScope(
      widget.mobile
          ? _MobileShell(key: _phone, owner: this)
          : Builder(builder: _buildHome),
    ),
    home: true,
  );

  Widget _buildHome(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 800;
    final sideRail = size.width >= 640;
    final lowHeight = size.height < 520;
    final keyboardHidden = MediaQuery.viewInsetsOf(context).bottom == 0;
    final horizontalPad = section == _HomeSection.settings
        ? 0.0
        : pageSidePadding(size.width);

    final features = PluginFeatures.of(context);
    final customNavigation = features.has('navigation');
    final entries = features.compose('navigation', _navigationIds);
    final selectedId = _selectedEntry(entries);
    final senseEntry = entries
        .where((e) => e.command == 'open.sense')
        .firstOrNull;
    void activate(FeatureEntry entry) {
      if (mounted && identical(plugins.features, features)) _navigate(entry);
    }

    final showShelf = section.isLibraryFamily;
    final compactStrip =
        !sideRail &&
            !customNavigation &&
            (showShelf || section == _HomeSection.search)
        ? _CompactLibraryStrip(
            current: section,
            collections: collections,
            cloudLibrary: cloudLibrary,
            onSelect: select,
          )
        : null;
    final shelfSide = wide
        ? (lowHeight ? 95.0 : (size.width * .137).clamp(116.0, 176.0))
        : (size.width * .174).clamp(55.0, lowHeight ? 78.0 : 96.0);
    final shelfHeight = shelfSide + (lowHeight ? 8 : 16);
    final shelfRight = wide ? 8.0 : 0.0;
    Widget header(Widget child) => Container(
      alignment: Alignment.centerLeft,
      constraints: BoxConstraints(minHeight: shelfHeight),
      padding: EdgeInsets.only(
        right: shelfSide * AlbumSleeve.widthFactor + shelfRight + 8,
      ),
      child: child,
    );
    final tabs = section.isLocalView ? _libraryViews() : null;
    Widget collectionHeader(Widget content) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [header(content), ?tabs],
    );

    return Scaffold(
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: _queueOpen,
              child: Offstage(
                offstage: _queueOpen && _queueMotion.isCompleted,
                child: TickerMode(
                  enabled: !_queueOpen || !_queueMotion.isCompleted,
                  child: Row(
                    children: [
                      if (sideRail)
                        RepaintBoundary(
                          child: _DesktopSidebar(
                            entries: entries,
                            selectedId: selectedId,
                            collections: collections,
                            cloudLibrary: cloudLibrary,
                            onSelect: activate,
                          ),
                        ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (AmbientAura.showPageBackground(context))
                              ListenableBuilder(
                                listenable: widget.deck,
                                builder: (ctx, _) {
                                  final p = ctx.palette;
                                  final current = widget.deck.current;
                                  final trackPalette = current == null
                                      ? null
                                      : TrackPalette.of(
                                          (current.album.isEmpty
                                                  ? current.title
                                                  : current.album)
                                              .hashCode,
                                          brightness: p.brightness,
                                        );
                                  return AmbientAura(
                                    color: trackPalette?.glow ?? p.accent,
                                    secondaryColor:
                                        trackPalette?.primary ??
                                        p.accentSecondary,
                                    alignment: const Alignment(0.76, -1.05),
                                    secondaryAlignment: const Alignment(
                                      -0.65,
                                      -0.95,
                                    ),
                                    radius: 1.25,
                                    intensity: p.isDark ? 0.12 : 0.068,
                                  );
                                },
                              ),
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalPad,
                                wide
                                    ? (lowHeight ? 12 : 22)
                                    : (lowHeight ? 8 : 12),
                                horizontalPad,
                                0,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (compactStrip != null) ...[
                                    compactStrip,
                                    SizedBox(height: lowHeight ? 3 : 6),
                                  ],
                                  Expanded(
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        PageFadeSlide(
                                          duration:
                                              section == _HomeSection.search
                                              ? Duration.zero
                                              : Motion.page,
                                          child: KeyedSubtree(
                                            key: ValueKey(section),
                                            child: switch (section) {
                                              _HomeSection.library =>
                                                ListenableBuilder(
                                                  listenable: Listenable.merge([
                                                    catalog,
                                                    collections,
                                                  ]),
                                                  builder: (context, _) =>
                                                      _localLibrary(
                                                        context,
                                                        wide,
                                                        lowHeight,
                                                        header,
                                                        tabs!,
                                                      ),
                                                ),
                                              _HomeSection.favorites ||
                                              _HomeSection.playlists ||
                                              _HomeSection.albums ||
                                              _HomeSection.artists ||
                                              _HomeSection
                                                  .history => CollectionPage(
                                                section:
                                                    section.collectionSection!,
                                                store: collections,
                                                deck: widget.deck,
                                                wide: wide,
                                                lowHeight: lowHeight,
                                                headerBuilder: collectionHeader,
                                                senseButton: senseEntry == null
                                                    ? null
                                                    : OutlinedButton.icon(
                                                        style:
                                                            actionButtonStyle,
                                                        icon: const Icon(
                                                          Icons
                                                              .graphic_eq_rounded,
                                                          size: 18,
                                                        ),
                                                        onPressed: () =>
                                                            activate(
                                                              senseEntry,
                                                            ),
                                                        label: Text(
                                                          senseEntry.title(
                                                            context,
                                                          ),
                                                        ),
                                                      ),
                                                cloudLibrary: cloudLibrary,
                                                cloudPlayback: cloudPlayback,
                                                openLocalPlaylists:
                                                    _selectedShortcut ==
                                                    'saved-classification',
                                                initialCloudSource:
                                                    _pendingCloudSource,
                                                initialCloudPlaylist:
                                                    _pendingCloudPlaylist,
                                                onPlayTracks:
                                                    _playCollectionTracks,
                                                onPlayAll: _playCollectionQueue,
                                                onStarting:
                                                    catalog.cancelAllTracks,
                                                onPlayNext: _playNextTrack,
                                              ),
                                              _HomeSection.search =>
                                                GlobalMusicSearch(
                                                  library: widget.library,
                                                  cloud: cloudLibrary,
                                                  playback: cloudPlayback,
                                                  store: collections,
                                                  wide: wide,
                                                  focus: _globalSearchFocus,
                                                  request: _searchRequest,
                                                ),
                                              _HomeSection.sense => SensePage(
                                                key: ValueKey(
                                                  _selectedShortcut,
                                                ),
                                                controller: sense,
                                                addMusic: add,
                                              ),
                                              _HomeSection.classifier =>
                                                _ClassifierWorkspace(
                                                  key: ObjectKey(
                                                    plugins.classifier(
                                                      _selectedShortcut!
                                                          .split(':')
                                                          .first,
                                                    ),
                                                  ),
                                                  registry: plugins,
                                                  pluginId: _selectedShortcut!
                                                      .split(':')
                                                      .first,
                                                  store: collections,
                                                  ai: _ai,
                                                  senseTags: sense.tags,
                                                  onPlaylists: () => select(
                                                    _HomeSection.playlists,
                                                    shortcut:
                                                        'saved-classification',
                                                  ),
                                                ),
                                              _HomeSection.settings =>
                                                _settings(),
                                              _HomeSection.plugins => PluginHub(
                                                store: widget.sources,
                                                deck: widget.deck,
                                                lyrics: lyrics,

                                                accounts: accounts,
                                                cloudPlayback: cloudPlayback,
                                                onOpenPlatform: _openPlatform,
                                                onOpenFavorites:
                                                    _openQqFavorites,
                                                onOpenPlaylists:
                                                    _openQqPlaylists,
                                                onOpenPlaylistDetail:
                                                    _openQqPlaylists,
                                              ),
                                            },
                                          ),
                                        ),
                                        if (showShelf)
                                          Positioned(
                                            right: shelfRight,
                                            top: (shelfHeight - shelfSide) / 2,
                                            child: ListenableBuilder(
                                              listenable: Listenable.merge([
                                                catalog,
                                                widget.deck,
                                              ]),
                                              builder: (context, _) {
                                                // Avoid duplicating the giant empty-state
                                                // hero artwork when nothing is loaded or playing.
                                                final emptyIdleLibrary =
                                                    section ==
                                                        _HomeSection.library &&
                                                    catalog.tracks.isEmpty &&
                                                    catalog.query.isEmpty &&
                                                    !catalog.loading &&
                                                    catalog.error == null &&
                                                    widget.deck.current == null;
                                                return AnimatedSwitcher(
                                                  duration: Motion.duration(
                                                    context,
                                                    Motion.smooth,
                                                  ),
                                                  switchInCurve:
                                                      Motion.emphasized,
                                                  switchOutCurve:
                                                      Curves.easeInCubic,
                                                  transitionBuilder:
                                                      (
                                                        child,
                                                        anim,
                                                      ) => FadeTransition(
                                                        opacity: anim,
                                                        child: ScaleTransition(
                                                          scale: Tween(
                                                            begin: .92,
                                                            end: 1.0,
                                                          ).animate(anim),
                                                          child: child,
                                                        ),
                                                      ),
                                                  child: emptyIdleLibrary
                                                      ? const SizedBox.shrink(
                                                          key: ValueKey(
                                                            'shelf-hidden',
                                                          ),
                                                        )
                                                      : _PlayingShelf(
                                                          key: const ValueKey(
                                                            'shelf-visible',
                                                          ),
                                                          deck: widget.deck,
                                                          side: shelfSide,
                                                          onOpen: () =>
                                                              _showNowPlaying(),
                                                        ),
                                                );
                                              },
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_queueOpen || !_queueMotion.isDismissed)
              IgnorePointer(
                ignoring: !_queueOpen,
                child: ExcludeFocus(
                  excluding: !_queueOpen,
                  child: ExcludeSemantics(
                    excluding: !_queueOpen,
                    child: FadeTransition(
                      key: const ValueKey('queue-surface-fade'),
                      opacity: _queueMotion.drive(
                        CurveTween(curve: Curves.easeInOut),
                      ),
                      child: QueueStage(
                        radioBar: SenseQueueBar(controller: sense),
                        key: const ValueKey('play-queue-stage'),
                        deck: widget.deck,
                        store: collections,
                        lyrics: lyrics,
                        onClose: _closeQueue,
                        onOpenLyrics: () => _showNowPlaying(),
                      ),
                    ),
                  ),
                ),
              ),
            if (wide || keyboardHidden)
              Positioned.fill(
                left: sideRail ? 84 : 16,
                right: 16,
                bottom: 18,
                child: SenseLearningPulse(sense),
              ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (wide || keyboardHidden)
              RepaintBoundary(
                child: ListenableBuilder(
                  listenable: Listenable.merge([
                    widget.deck,
                    collections,
                    cloudLibrary,
                  ]),
                  builder: (_, _) {
                    final favorite = _currentFavorite();
                    return Transport(
                      widget.deck,
                      queueActive: _queueOpen,
                      onQueue: _toggleQueue,
                      onSegue:
                          collections.audio != null &&
                              widget.deck.current != null &&
                              widget.deck.current is! TransientTrack
                          ? () =>
                                showLocalMix(context, collections, segue: true)
                          : null,
                      onLyrics: () => _showNowPlaying(),
                      isFavorite: favorite.selected,
                      onToggleFavorite: favorite.action,
                    );
                  },
                ),
              ),
            if (!_queueOpen &&
                _queueMotion.isDismissed &&
                !sideRail &&
                keyboardHidden)
              _MobileDockNav(
                section: section,
                entries: customNavigation ? entries : null,
                selectedId: selectedId,
                onSelect: activate,
              ),
          ],
        ),
      ),
    );
  }

  Widget _settings() => SettingsPage(
    desktopLyrics: hasDesktopWorkspace ? desktopLyrics : null,
    lyrics: lyrics,
    collections: collections,
    localCovers: localCovers,
    library: cloudLibrary,
    sources: widget.sources,
    preferences: _preferences,
    aiConnections: _ai,
    sense: sense,
    updates: _updates,
    desktop: widget.desktop,
    unavailableShortcuts: _unavailableShortcuts,
    setGlobalShortcut: _setGlobalShortcut,
  );

  Widget _libraryViews() {
    final views = [
      (
        _HomeSection.library,
        tr(context, '歌曲', 'Songs'),
        Icons.music_note_rounded,
      ),
      (_HomeSection.albums, tr(context, '专辑', 'Albums'), Icons.album_outlined),
      (
        _HomeSection.artists,
        tr(context, '歌手', 'Artists'),
        Icons.person_outline_rounded,
      ),
    ];
    final currentIndex = views
        .indexWhere((item) => item.$1 == section)
        .clamp(0, views.length - 1);
    final segmentWidth = languageOf(context) == AppLanguage.english
        ? 116.0
        : 82.0;
    const height = 34.0;
    return Builder(
      builder: (context) {
        final p = context.palette;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            key: const ValueKey('local-library-view'),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: p.panelMuted,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: p.line),
            ),
            child: Stack(
              children: [
                IgnorePointer(
                  child: SlidingIndicator(
                    index: currentIndex,
                    count: views.length,
                    width: segmentWidth,
                    height: height,
                    color: p.panel,
                    markerKey: const ValueKey('local-library-view-highlight'),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (view, label, icon) in views)
                      Semantics(
                        selected: section == view,
                        child: SizedBox(
                          width: segmentWidth,
                          height: height,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: section == view
                                  ? p.accentInk
                                  : p.muted,
                              minimumSize: Size.zero,
                              fixedSize: Size(segmentWidth, height),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: () => select(view),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              spacing: 5,
                              children: [
                                Icon(icon, size: 15),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: section == view
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _localLibrary(
    BuildContext context,
    bool wide,
    bool lowHeight,
    Widget Function(Widget) header,
    Widget views,
  ) {
    final p = context.palette;
    final deck = widget.deck;
    final tracks = catalog.tracks;
    final searching = catalog.query.isNotEmpty;
    final compactTools = !wide && tracks.isNotEmpty;
    final total = searching
        ? catalog.matchCount
        : collections.allTracks.isNotEmpty
        ? collections.allTracks.length
        : catalog.matchCount;
    final emptyLibrary = tracks.isEmpty && !searching && !catalog.loading;

    final headerContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                _HomeSection.library.localized(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: wide ? (lowHeight ? 28 : 32) : 24,
                  letterSpacing: -0.8,
                ),
              ),
            ),
            if (total != null && total > 0) ...[
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: p.panelMuted,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: p.line),
                ),
                child: Text(
                  tr(context, '$total 首', '$total tracks'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ],
        ),
        SizedBox(height: lowHeight ? 8 : 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (tracks.isNotEmpty)
              FilledButton.icon(
                onPressed: () => _playCatalog(),
                style: actionButtonStyle,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(tr(context, '播放全部', 'Play all')),
              ),
            if (tracks.isNotEmpty && collections.audio != null)
              LocalAudioButton(store: collections),
            if (tracks.isNotEmpty && collections.audio != null)
              OutlinedButton.icon(
                onPressed: () => showLocalMix(context, collections),
                icon: const Icon(Icons.queue_music_rounded, size: 18),
                label: Text(tr(context, '从曲库选歌', 'Local picks')),
              ),
            if (tracks.isNotEmpty)
              _AddMusicMenuButton(
                importing: catalog.importing,
                wide: wide,
                onSelected: add,
              ),
            Tooltip(
              message: tr(context, '重新载入本地音乐', 'Reload local music'),
              child: OutlinedButton(
                style: compactTools
                    ? actionButtonStyle.copyWith(
                        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                        fixedSize: const WidgetStatePropertyAll(
                          Size.square(actionButtonHeight),
                        ),
                      )
                    : actionButtonStyle,
                onPressed: catalog.loading || catalog.importing
                    ? null
                    : () => guard(context, () async {
                        await Future.wait([
                          catalog.reload(),
                          collections.refresh(),
                        ]);
                      }),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 7,
                  children: [
                    const Icon(Icons.refresh_rounded, size: 17),
                    if (!compactTools)
                      Text(tr(context, wide ? '重新载入' : '重载', 'Reload')),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (emptyLibrary)
          ListenableBuilder(
            listenable: deck,
            child: headerContent,
            builder: (context, child) => deck.current == null
                ? Padding(
                    padding: EdgeInsets.only(bottom: lowHeight ? 8 : 14),
                    child: child,
                  )
                : header(child!),
          )
        else
          header(headerContent),
        Row(
          children: [
            Expanded(child: views),
            if (tracks.isNotEmpty || searching)
              IconButton(
                tooltip: _localFilterOpen
                    ? tr(context, '收起曲库筛选', 'Hide filters')
                    : tr(context, '筛选本地音乐', 'Filter library'),
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _localFilterOpen
                      ? Icons.close_rounded
                      : Icons.filter_list_rounded,
                ),
                onPressed: () => setState(() {
                  _localFilterOpen = !_localFilterOpen;
                  if (!_localFilterOpen) {
                    search.clear();
                    catalog.filter('');
                  }
                }),
              ),
          ],
        ),
        AnimatedSize(
          duration: Motion.duration(context, Motion.normal),
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: _localFilterOpen
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _StudioSearchField(
                    controller: search,
                    dense: lowHeight,
                    onChanged: catalog.filter,
                    onClear: () {
                      search.clear();
                      catalog.filter('');
                    },
                  ),
                )
              : const SizedBox.shrink(),
        ),
        if (catalog.importing)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: InlineBusyIndicator(
                label: tr(context, '正在导入音乐', 'Importing music'),
              ),
            ),
          ),
        SizedBox(height: wide ? (lowHeight ? 8 : 14) : (lowHeight ? 6 : 10)),
        if (wide && tracks.isNotEmpty) ...[
          const TrackTableColumns(),
          Divider(height: 1, thickness: 1, color: p.line),
          const SizedBox(height: 4),
        ],
        Expanded(
          child: Builder(
            builder: (context) {
              if (catalog.error != null) {
                return Center(
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 380),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: p.panel,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: p.line),
                      boxShadow: [
                        BoxShadow(
                          color: p.shadow,
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: p.danger,
                          size: 28,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          tr(
                            context,
                            '无法读取曲库\n${catalog.error}',
                            'Could not load the library\n${catalog.error}',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.muted, fontSize: 13.5),
                        ),
                        const SizedBox(height: 14),
                        TactilePress(
                          pressedScale: 0.96,
                          child: FilledButton(
                            onPressed: catalog.reload,
                            child: Text(tr(context, '重试', 'Retry')),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }
              if (tracks.isEmpty) {
                if (catalog.loading) {
                  return Center(
                    child: SizedBox.square(
                      dimension: 26,
                      child: Motion.reduced(context)
                          ? Icon(
                              Icons.hourglass_top_rounded,
                              semanticLabel: tr(
                                context,
                                '正在载入曲库',
                                'Loading library',
                              ),
                              color: p.accentInk,
                            )
                          : const CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  );
                }
                if (searching) {
                  return _EmptyHintCard(
                    icon: Icons.search_off_rounded,
                    message: tr(context, '没有匹配的歌曲', 'No matching songs'),
                    caption: tr(
                      context,
                      '试试更换歌名、歌手或专辑关键词',
                      'Try a different title, artist, or album',
                    ),
                  );
                }
                return _empty();
              }
              return ListView.builder(
                key: ValueKey(('library', catalog.query)),
                padding: const EdgeInsets.only(bottom: 12),
                prototypeItem: TrackRowPrototype(wide: wide),
                itemCount: tracks.length + (catalog.hasMore ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i == tracks.length) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: TactilePress(
                          enabled: !catalog.loading,
                          pressedScale: 0.96,
                          child: OutlinedButton(
                            onPressed: catalog.loading
                                ? null
                                : () => catalog.reload(append: true),
                            child: Text(tr(context, '加载更多', 'Load more')),
                          ),
                        ),
                      ),
                    );
                  }
                  final item = tracks[i];
                  return _LibraryTrackRowSlot(
                    key: ValueKey(item.path),
                    index: i,
                    track: item,
                    wide: wide,
                    deck: deck,
                    collections: collections,
                    onTap: () => _playCatalog(anchor: item),
                    onPlayNext: () => guard(context, () async {
                      await _playNextTrack(item);
                      if (context.mounted) {
                        message(
                          context,
                          tr(
                            context,
                            '已加入下一首播放 · ${item.title}',
                            'Playing next · ${item.title}',
                          ),
                        );
                      }
                    }),
                    onRemove: () => _removeTrack(item),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _empty() => LayoutBuilder(
    builder: (context, box) {
      final p = context.palette;
      // Keep the import controls visible and clickable across compact phones
      // and low-height desktop windows (320x640, 393x852, 640x460, 810x480).
      final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
      final room = box.maxHeight - 80 * (textScale - 1).clamp(0.0, 2.0);
      final compact = room < 370;
      final stageHeight = room - (compact ? 164 : 244);
      final veryCompact = stageHeight < 78;
      final stageScale = (stageHeight / 170).clamp(0.46, 1.04);

      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(vertical: compact ? 4 : 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!veryCompact) ...[
                  StaggeredEntrance(
                    index: 0,
                    offsetY: 18,
                    child: AcousticHeroStage(scale: stageScale),
                  ),
                  SizedBox(height: compact ? 12 : 24),
                ],
                StaggeredEntrance(
                  index: 1,
                  child: Text(
                    tr(context, '把喜欢的音乐放进来', 'Add your music'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: compact ? 18.5 : 23,
                      letterSpacing: -0.6,
                      color: p.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                StaggeredEntrance(
                  index: 2,
                  child: Text(
                    desktop
                        ? tr(
                            context,
                            '选择歌曲或文件夹，在本机建立音乐库',
                            'Choose songs or a folder to start your library',
                          )
                        : tr(
                            context,
                            '选择歌曲，保存到本机离线收听',
                            'Choose songs to keep on this device for offline listening',
                          ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: compact ? 12.5 : 14,
                      color: p.muted,
                      height: 1.45,
                    ),
                  ),
                ),
                SizedBox(height: compact ? 14 : 24),
                StaggeredEntrance(
                  index: 3,
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      TactilePress(
                        enabled: !catalog.importing,
                        pressedScale: 0.96,
                        child: FilledButton.icon(
                          onPressed: catalog.importing
                              ? null
                              : () => add(false),
                          icon: const Icon(Icons.add_rounded, size: 20),
                          label: Text(
                            catalog.importing
                                ? tr(context, '正在导入…', 'Importing…')
                                : tr(context, '添加音乐', 'Add music'),
                          ),
                        ),
                      ),
                      if (desktop)
                        TactilePress(
                          enabled: !catalog.importing,
                          pressedScale: 0.96,
                          child: OutlinedButton.icon(
                            onPressed: catalog.importing
                                ? null
                                : () => add(true),
                            icon: const Icon(
                              Icons.create_new_folder_outlined,
                              size: 18,
                            ),
                            label: Text(tr(context, '添加文件夹', 'Add folder')),
                          ),
                        ),
                    ],
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(height: 24),
                  StaggeredEntrance(
                    index: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: p.panel.withValues(alpha: p.isDark ? .82 : .90),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: p.line),
                      ),
                      child: Text(
                        box.maxWidth < 400 || textScale > 1.1
                            ? 'FLAC · WAV · MP3 · M4A · OGG · OPUS'
                            : tr(
                                context,
                                'FLAC · WAV · MP3 · M4A · OGG · OPUS · DSF  ·  本地离线解码',
                                'FLAC · WAV · MP3 · M4A · OGG · OPUS · DSF  ·  Offline playback',
                              ),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.3,
                          color: p.subtle,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _PlayingShelf extends StatelessWidget {
  const _PlayingShelf({
    required this.deck,
    required this.side,
    required this.onOpen,
    super.key,
  });

  final Deck deck;
  final double side;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: TickerMode.valuesOf(context).enabled
        ? deck
        : const AlwaysStoppedAnimation(0),
    builder: (context, _) {
      final p = context.palette;
      final track = deck.current;
      return SizedBox(
        key: const ValueKey('fixed-playing-art'),
        width: side * AlbumSleeve.widthFactor,
        height: side,
        child: track == null
            ? Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  label: tr(context, '未在播放', 'Not playing'),
                  child: RecordArt(size: side),
                ),
              )
            : AlbumSleeve(
                key: ValueKey(track.path),
                track: track,
                palette: TrackPalette.of(
                  (track.album.isEmpty ? track.title : track.album).hashCode,
                  brightness: p.brightness,
                ),
                side: side,
                position: deck.position,
                playing: deck.playing,
                onOpen: onOpen,
              ),
      );
    },
  );
}

class _CompactLibraryStrip extends StatelessWidget {
  const _CompactLibraryStrip({
    required this.current,
    required this.collections,
    required this.cloudLibrary,
    required this.onSelect,
  });

  final _HomeSection current;
  final CollectionStore collections;
  final CloudLibrary cloudLibrary;
  final ValueChanged<_HomeSection> onSelect;

  static const _items = [
    (_HomeSection.library, '本地音乐'),
    (_HomeSection.favorites, '我喜欢的'),
    (_HomeSection.playlists, '歌单'),
    (_HomeSection.history, '最近播放'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: Listenable.merge([collections, cloudLibrary]),
      builder: (context, _) {
        final hasCloudFavorites = cloudLibrary
            .sources(CloudSection.favorites)
            .isNotEmpty;
        final hasCloudPlaylists =
            cloudLibrary.sources(CloudSection.daily).isNotEmpty ||
            cloudLibrary.sources(CloudSection.playlists).isNotEmpty ||
            cloudLibrary.sources(CloudSection.recommendations).isNotEmpty;
        return SizedBox(
          height: 32,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, i) {
              final (item, _) = _items[i];
              final label = item.localized(context);
              final selected = item == _HomeSection.library
                  ? current.isLocalView
                  : current == item;
              final hasCloud = switch (item) {
                _HomeSection.favorites => hasCloudFavorites,
                _HomeSection.playlists => hasCloudPlaylists,
                _ => false,
              };
              final badge = switch (item) {
                _HomeSection.favorites when collections.favorites.isNotEmpty =>
                  '${collections.favorites.length}',
                _HomeSection.playlists when collections.playlists.isNotEmpty =>
                  '${collections.playlists.length}',
                _ => null,
              };
              return TactilePress(
                key: item.isLocalView ? null : item.navKey,
                onTap: () => onSelect(item),
                pressedScale: 0.95,
                child: AnimatedContainer(
                  duration: Motion.duration(context, Motion.fast),
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? p.accentSoft : p.panel,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected
                          ? p.accent.withValues(alpha: p.isDark ? .36 : .26)
                          : p.line,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: selected ? p.accentInk : p.muted,
                        ),
                      ),
                      if (hasCloud) ...[
                        const SizedBox(width: 5),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: p.accent,
                          ),
                        ),
                      ],
                      if (badge != null) ...[
                        const SizedBox(width: 4),
                        Text(
                          badge,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: selected ? p.accentInk : p.subtle,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _DesktopSidebar extends StatefulWidget {
  const _DesktopSidebar({
    required this.entries,
    required this.selectedId,
    required this.collections,
    required this.cloudLibrary,
    required this.onSelect,
  });

  final List<FeatureEntry> entries;
  final String selectedId;
  final CollectionStore collections;
  final CloudLibrary cloudLibrary;
  final ValueChanged<FeatureEntry> onSelect;

  @override
  State<_DesktopSidebar> createState() => _DesktopSidebarState();
}

class _DesktopSidebarState extends State<_DesktopSidebar> {
  final _scroll = ScrollController();
  String? _hovered;
  String? _lastHover;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_scrolled);
  }

  void _scrolled() => setState(() {});

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_DesktopSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_lastHover != _settingsEntry.id &&
        !widget.entries.any((item) => item.id == _lastHover)) {
      _hovered = _lastHover = null;
    }
  }

  String? _collectionStatus(int localCount, bool hasCloud, String unit) {
    final details = [
      if (hasCloud) tr(context, '已连接云端', 'Cloud connected'),
      if (localCount > 0)
        tr(context, '本地 $localCount $unit', 'Local · $localCount'),
    ];
    return details.isEmpty ? null : details.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final collections = widget.collections;
    final cloud = widget.cloudLibrary;
    return Container(
      key: const ValueKey('desktop-navigation-rail'),
      width: 76,
      decoration: BoxDecoration(
        color: p.rail,
        border: Border(right: BorderSide(color: p.line)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tight = constraints.maxHeight < 480;
          final vertical = tight ? 7.0 : 12.0;
          final logo = tight ? 40.0 : 48.0;
          final logoGap = tight ? 4.0 : 12.0;
          final itemHeight = tight ? 38.0 : 48.0;
          final itemGap = tight ? 1.0 : 4.0;
          final itemExtent = itemHeight + itemGap;
          final dividerHeight = tight ? 8.0 : 16.0;
          final columnHeight = constraints.maxHeight - vertical * 2;
          final listTop = logo + logoGap;
          final settingsTop = columnHeight - itemExtent;
          final target = _hovered ?? _lastHover;
          final entries = widget.entries;
          final splitSearch =
              entries.length > 1 &&
              entries.first.section == _HomeSection.search;
          final index = entries.indexWhere((item) => item.id == target);
          final scrollOffset = _scroll.hasClients ? _scroll.offset : 0.0;
          final targetTop = target == _settingsEntry.id
              ? settingsTop
              : listTop +
                    index * itemExtent +
                    (splitSearch && index >= 1 ? dividerHeight : 0) -
                    scrollOffset;
          final showIndicator =
              _hovered != null &&
              (target == _settingsEntry.id ||
                  (index >= 0 &&
                      targetTop >= listTop - itemHeight / 2 &&
                      targetTop + itemHeight / 2 <=
                          settingsTop - dividerHeight));
          final selectedId = widget.selectedId;
          final selectedIndex = entries.indexWhere(
            (item) => item.id == selectedId,
          );
          final selectedTop = selectedId == _settingsEntry.id
              ? settingsTop
              : listTop +
                    selectedIndex * itemExtent +
                    (splitSearch && selectedIndex >= 1 ? dividerHeight : 0) -
                    scrollOffset;
          final showSelectedPill =
              selectedId == _settingsEntry.id ||
              (selectedIndex >= 0 &&
                  selectedTop >= listTop - itemHeight / 2 &&
                  selectedTop + itemHeight / 2 <= settingsTop - dividerHeight);
          Widget item(FeatureEntry destination) => _SidebarNavItem(
            key: destination.navKey,
            destination: destination,
            status: switch (destination.section) {
              _HomeSection.favorites => _collectionStatus(
                collections.favorites.length,
                cloud.sources(CloudSection.favorites).isNotEmpty,
                '首',
              ),
              _HomeSection.playlists => _collectionStatus(
                collections.playlists.length,
                [
                  CloudSection.daily,
                  CloudSection.playlists,
                  CloudSection.recommendations,
                ].any((section) => cloud.sources(section).isNotEmpty),
                '个',
              ),
              _ => null,
            },
            selected: selectedId == destination.id,
            height: itemHeight,
            spacing: itemGap,
            iconSize: tight ? 23 : 24,
            onHover: (hovering) {
              if (hovering) {
                setState(() {
                  _hovered = destination.id;
                  _lastHover = destination.id;
                });
              } else if (_hovered == destination.id) {
                setState(() => _hovered = null);
              }
            },
            onTap: () => widget.onSelect(destination),
          );
          Widget divider() => Divider(
            height: dividerHeight,
            indent: 13,
            endIndent: 13,
            color: p.line,
          );
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: vertical),
            child: Stack(
              children: [
                if (showSelectedPill)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: IgnorePointer(
                      child: TweenAnimationBuilder<Rect>(
                        tween: SlidingHighlightTween(
                          Rect.fromLTWH(
                            0,
                            selectedTop.clamp(
                              listTop,
                              settingsTop.clamp(listTop, double.infinity),
                            ),
                            constraints.maxWidth - 16,
                            itemHeight,
                          ),
                        ),
                        duration: Motion.duration(context, Motion.page),
                        builder: (context, area, child) => Transform.translate(
                          offset: Offset(0, area.top),
                          child: Transform.scale(
                            scaleY: area.height / itemHeight,
                            scaleX: 1,
                            alignment: Alignment.topCenter,
                            child: child,
                          ),
                        ),
                        child: Container(
                          key: const ValueKey('sidebar-active-pill'),
                          height: itemHeight,
                          decoration: BoxDecoration(
                            color: p.accentSoft,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: p.accent.withValues(
                                alpha: p.isDark ? .34 : .26,
                              ),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: p.accent.withValues(
                                  alpha: p.isDark ? .16 : .14,
                                ),
                                blurRadius: 12,
                                spreadRadius: -3,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(left: 3),
                              width: 3.5,
                              height: itemHeight * .44,
                              decoration: BoxDecoration(
                                color: p.accent,
                                borderRadius: BorderRadius.circular(4),
                                boxShadow: [
                                  BoxShadow(
                                    color: p.accent.withValues(alpha: .55),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: showIndicator ? 1 : 0,
                      duration: Motion.duration(
                        context,
                        showIndicator ? Motion.fast : Motion.release,
                      ),
                      curve: Motion.easeOut,
                      onEnd: () {
                        if (_hovered == null && _lastHover != null) {
                          setState(() => _lastHover = null);
                        }
                      },
                      child: TweenAnimationBuilder<Rect>(
                        key: ValueKey((
                          target != null,
                          target == _settingsEntry.id,
                        )),
                        tween: SlidingHighlightTween(
                          Rect.fromLTWH(
                            0,
                            targetTop.clamp(
                              listTop,
                              settingsTop.clamp(listTop, double.infinity),
                            ),
                            constraints.maxWidth - 16,
                            itemHeight,
                          ),
                        ),
                        duration: Motion.duration(context, Motion.normal),
                        builder: (context, area, child) => Transform.translate(
                          offset: Offset(0, area.top),
                          child: Transform.scale(
                            scaleY: area.height / itemHeight,
                            scaleX: 1,
                            alignment: Alignment.topCenter,
                            child: child,
                          ),
                        ),
                        child: Container(
                          key: const ValueKey('sidebar-sliding-highlight'),
                          height: itemHeight,
                          decoration: BoxDecoration(
                            color: p.accent.withValues(
                              alpha: p.isDark ? .12 : .09,
                            ),
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: TactilePress(
                        hoverScale: 1.05,
                        pressedScale: 0.96,
                        child: SizedBox.square(
                          dimension: logo,
                          child: Image.asset(
                            appBrandAsset(context),
                            semanticLabel: 'XLMusic',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: logoGap),
                    Expanded(
                      child: ScrollConfiguration(
                        behavior: ScrollConfiguration.of(context)
                            .copyWith(scrollbars: false),
                        child: ListenableBuilder(
                          listenable: Listenable.merge([collections, cloud]),
                          builder: (context, _) => ListView(
                            controller: _scroll,
                            padding: EdgeInsets.zero,
                            children: [
                              for (final entry in entries) ...[
                                item(entry),
                                if (splitSearch && entry == entries.first)
                                  divider(),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    divider(),
                    item(_settingsEntry),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  const _SidebarNavItem({
    required this.destination,
    required this.selected,
    required this.onTap,
    required this.height,
    required this.spacing,
    required this.iconSize,
    required this.onHover,
    this.status,
    super.key,
  });

  final FeatureEntry destination;
  final bool selected;
  final VoidCallback onTap;
  final double height;
  final double spacing;
  final double iconSize;
  final ValueChanged<bool> onHover;
  final String? status;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;

  static Offset _tooltipOnRight(TooltipPositionContext position) => Offset(
    position.target.dx + position.targetSize.width / 2 + 12,
    (position.target.dy - position.tooltipSize.height / 2).clamp(
      4.0,
      (position.overlaySize.height - position.tooltipSize.height - 4).clamp(
        4.0,
        double.infinity,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final active = widget.selected;
    final destination = widget.destination;
    final name = destination.title(context, tooltip: true);
    final status = widget.status;
    return Padding(
      padding: EdgeInsets.only(bottom: widget.spacing),
      child: Semantics(
        label: name,
        value: status,
        selected: active,
        button: true,
        child: Tooltip(
          message: status == null ? name : '$name · $status',
          excludeFromSemantics: true,
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
          textStyle: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          decoration: BoxDecoration(
            color: p.isDark ? p.panelHover : p.ink,
            borderRadius: BorderRadius.circular(11),
          ),
          positionDelegate: _tooltipOnRight,
          child: TactilePress(
            onTap: widget.onTap,
            pressedScale: .97,
            onHoverChanged: (hovered) {
              setState(() => _hovered = hovered);
              widget.onHover(hovered);
            },
            child: SizedBox(
              width: double.infinity,
              height: widget.height,
              child: Center(
                child: AnimatedScale(
                  scale: active && !Motion.reduced(context) ? 1.09 : 1,
                  duration: Motion.duration(
                    context,
                    active ? Motion.normal : Motion.release,
                  ),
                  curve: active ? Motion.spring : Motion.easeOut,
                  child: Icon(
                    destination.glyph(active),
                    size: widget.iconSize,
                    color: active || _hovered ? p.accentInk : p.muted,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileDockNav extends StatelessWidget {
  const _MobileDockNav({
    required this.section,
    required this.entries,
    required this.selectedId,
    required this.onSelect,
  });

  final _HomeSection section;
  final List<FeatureEntry>? entries;
  final String selectedId;
  final ValueChanged<FeatureEntry> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items =
        entries ??
        const [
          FeatureEntry('library'),
          FeatureEntry('search'),
          FeatureEntry('plugins'),
        ];

    Widget button(FeatureEntry item) {
      final selected = entries == null && item.section == _HomeSection.library
          ? section.isLibraryFamily
          : item.id == selectedId;
      final label = item.title(context);
      return TactilePress(
        key: item.navKey,
        onTap: () => onSelect(item),
        pressedScale: 0.94,
        child: AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          curve: Motion.easeOut,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: selected ? p.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                item.glyph(selected),
                size: 20,
                color: selected ? p.accentInk : p.muted,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? p.ink : p.muted,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      height: 58,
      decoration: BoxDecoration(
        color: p.rail,
        border: Border(top: BorderSide(color: p.line)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const itemWidth = 76.0;
          final scrollable =
              entries != null &&
              constraints.maxWidth < itemWidth * (items.length + 1);
          return Row(
            children: [
              if (scrollable) ...[
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final item in items)
                        SizedBox(width: itemWidth, child: button(item)),
                    ],
                  ),
                ),
                SizedBox(width: itemWidth, child: button(_settingsEntry)),
              ] else ...[
                for (final item in items) Expanded(child: button(item)),
                Expanded(child: button(_settingsEntry)),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _AddMusicMenuButton extends StatefulWidget {
  const _AddMusicMenuButton({
    required this.importing,
    required this.wide,
    required this.onSelected,
  });

  final bool importing;
  final bool wide;
  final ValueChanged<bool> onSelected;

  @override
  State<_AddMusicMenuButton> createState() => _AddMusicMenuButtonState();
}

class _AddMusicMenuButtonState extends State<_AddMusicMenuButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactilePress(
      enabled: !widget.importing,
      hoverScale: 1,
      pressedScale: 1,
      onHoverChanged: (v) => setState(() => _hovered = v),
      child: PlaybackPopover(
        label: tr(context, '添加音乐', 'Add music'),
        icon: Icons.add_rounded,
        tooltip: true,
        enabled: !widget.importing,
        openOnHover: false,
        above: false,
        width: 176,
        builder: (context, dismiss) => MusicMenuList(
          items: [
            (
              label: tr(context, '选择音乐文件', 'Choose music files'),
              icon: Icons.audio_file_outlined,
              selected: false,
              action: () {
                dismiss();
                widget.onSelected(false);
              },
            ),
            if (desktop)
              (
                label: tr(context, '添加文件夹', 'Add folder'),
                icon: Icons.create_new_folder_outlined,
                selected: false,
                action: () {
                  dismiss();
                  widget.onSelected(true);
                },
              ),
          ],
        ),
        trigger: AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          height: actionButtonHeight,
          padding: EdgeInsets.symmetric(horizontal: widget.wide ? 12 : 10),
          decoration: BoxDecoration(
            color: _hovered
                ? p.accent.withValues(alpha: p.isDark ? .20 : .15)
                : p.accentSoft,
            borderRadius: actionButtonRadius,
            border: Border.all(
              color: _hovered
                  ? p.accent.withValues(alpha: .42)
                  : p.accent.withValues(alpha: .22),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_rounded, size: 18, color: p.accentInk),
              if (widget.wide) ...[
                const SizedBox(width: 5),
                Text(
                  tr(context, '导入', 'Import'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.accentInk,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StudioSearchField extends StatefulWidget {
  const _StudioSearchField({
    required this.controller,
    required this.onChanged,
    required this.onClear,
    this.dense = false,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final bool dense;

  @override
  State<_StudioSearchField> createState() => _StudioSearchFieldState();
}

class _StudioSearchFieldState extends State<_StudioSearchField> {
  final FocusNode _focus = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (_focused != _focus.hasFocus) {
      setState(() => _focused = _focus.hasFocus);
    }
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_onFocus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AnimatedContainer(
      duration: Motion.duration(context, Motion.fast),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: _focused
            ? [
                BoxShadow(
                  color: p.accent.withValues(alpha: p.isDark ? .14 : .12),
                  blurRadius: 16,
                  spreadRadius: -2,
                ),
              ]
            : p.isDark
            ? const []
            : [
                BoxShadow(
                  color: p.shadow,
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: TextField(
        focusNode: _focus,
        controller: widget.controller,
        onChanged: widget.onChanged,
        style: TextStyle(fontSize: 14, color: p.ink),
        decoration: InputDecoration(
          contentPadding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: widget.dense ? 9 : 12,
          ),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 20,
            color: _focused ? p.accent : p.muted,
          ),
          hintText: tr(
            context,
            '搜索歌曲、歌手或专辑',
            'Search songs, artists, or albums',
          ),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: widget.controller,
            builder: (_, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: tr(context, '清空搜索', 'Clear search'),
                    icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
                    onPressed: widget.onClear,
                  ),
          ),
        ),
      ),
    );
  }
}

class _EmptyHintCard extends StatelessWidget {
  const _EmptyHintCard({
    required this.icon,
    required this.message,
    required this.caption,
  });

  final IconData icon;
  final String message;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: SingleChildScrollView(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 26),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: p.line),
            boxShadow: [
              BoxShadow(
                color: p.shadow,
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: p.accentSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, size: 22, color: p.accentInk),
              ),
              const SizedBox(height: 16),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: p.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                caption,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Per-row state listener for Local Library rows so track switches or favorite
/// toggles update only the 0–2 affected rows instead of rebuilding the entire
/// library page and search header.
class _LibraryTrackRowSlot extends StatefulWidget {
  const _LibraryTrackRowSlot({
    required this.index,
    required this.track,
    required this.wide,
    required this.deck,
    required this.collections,
    required this.onTap,
    required this.onPlayNext,
    required this.onRemove,
    super.key,
  });

  final int index;
  final LibraryTrack track;
  final bool wide;
  final Deck deck;
  final CollectionStore collections;
  final VoidCallback onTap;
  final VoidCallback onPlayNext;
  final VoidCallback onRemove;

  @override
  State<_LibraryTrackRowSlot> createState() => _LibraryTrackRowSlotState();
}

class _LibraryTrackRowSlotState extends State<_LibraryTrackRowSlot> {
  bool _active = false;
  bool _playing = false;
  bool _favorite = false;
  bool _listening = false;

  void _subscribe() {
    widget.deck.addListener(_onChanged);
    widget.collections.addListener(_onChanged);
  }

  void _unsubscribe(_LibraryTrackRowSlot target) {
    target.deck.removeListener(_onChanged);
    target.collections.removeListener(_onChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The full-screen queue keeps the library mounted for its scroll position.
    // Resume with the latest track and favorites before the first visible frame.
    final visible = TickerMode.valuesOf(context).enabled;
    if (_listening == visible) return;
    _listening = visible;
    if (visible) {
      _syncState();
      _subscribe();
    } else {
      _unsubscribe(widget);
    }
  }

  @override
  void didUpdateWidget(_LibraryTrackRowSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_listening &&
        (oldWidget.deck != widget.deck ||
            oldWidget.collections != widget.collections)) {
      _unsubscribe(oldWidget);
      _subscribe();
    }
    _syncState();
  }

  @override
  void dispose() {
    if (_listening) _unsubscribe(widget);
    super.dispose();
  }

  bool _syncState() {
    final nextActive = widget.track.path == widget.deck.current?.path;
    final nextPlaying = nextActive && widget.deck.playing;
    final nextFavorite = widget.collections.isFavorite(widget.track);
    if (nextActive == _active &&
        nextPlaying == _playing &&
        nextFavorite == _favorite) {
      return false;
    }
    _active = nextActive;
    _playing = nextPlaying;
    _favorite = nextFavorite;
    return true;
  }

  void _onChanged() {
    if (_syncState()) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return CollectionTrackRow(
      index: widget.index,
      track: widget.track,
      wide: widget.wide,
      active: _active,
      playing: _playing,
      position: widget.deck.position,
      onTogglePlayback: () => guard(context, widget.deck.toggle),
      favorite: _favorite,
      onTap: widget.onTap,
      onToggleFavorite: () =>
          guard(context, () => widget.collections.toggleFavorite(widget.track)),
      onSimilar: widget.collections.audio == null
          ? null
          : () => showLocalAudio(context, widget.collections, widget.track),
      onPlayNext: widget.onPlayNext,
      onAddToPlaylist: () =>
          showAddToPlaylistDialog(context, widget.collections, widget.track),
      removeLabel: tr(context, '从曲库移除', 'Remove from library'),
      onRemove: widget.onRemove,
    );
  }
}

class _ClassifierWorkspace extends StatefulWidget {
  const _ClassifierWorkspace({
    super.key,
    required this.registry,
    required this.pluginId,
    required this.store,
    required this.ai,
    required this.senseTags,
    required this.onPlaylists,
    this.mobileAiSettings,
  });
  final PluginRegistry registry;
  final String pluginId;
  final CollectionStore store;
  final AiConnections? ai;
  final SenseTags senseTags;
  final VoidCallback onPlaylists;
  final VoidCallback? mobileAiSettings;

  @override
  State<_ClassifierWorkspace> createState() => _ClassifierWorkspaceState();
}

class _ClassifierWorkspaceState extends State<_ClassifierWorkspace> {
  late final MusicClassifier _controller;
  @override
  void initState() {
    super.initState();
    _controller = MusicClassifier(
      registry: widget.registry,
      pluginId: widget.pluginId,
      store: widget.store,
      ai: widget.ai,
      senseTags: widget.senseTags,
      english: appLanguage.value == AppLanguage.english,
    );
    unawaited(_controller.initialize());
  }

  @override
  Widget build(BuildContext context) => widget.mobileAiSettings != null
      ? MobileClassifierPage(
          controller: _controller,
          onAiSettings: widget.mobileAiSettings!,
          onPlaylists: widget.onPlaylists,
        )
      : ClassifierPage(
          controller: _controller,
          onAiSettings: () {
            if (widget.ai case final ai?) {
              unawaited(showAiConnections(context, ai));
            }
          },
          onPlaylists: widget.onPlaylists,
        );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
