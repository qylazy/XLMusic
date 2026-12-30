import 'dart:async';

import 'package:flutter/foundation.dart';

import 'accounts.dart';
import 'accounts/models.dart' show accountCancelled;
import 'plugin_registry.dart';
import 'sources.dart' show PluginQuery;

part 'platform_catalog.dart';

enum CloudSection { favorites, playlists, recommendations, daily }

typedef CloudSource = ({MusicPlatform platform, bool web});

extension CloudSourceIdentity on CloudSource {
  /// Only use for native operations after selecting an account-backed branch.
  AccountPlatform get account => platform as AccountPlatform;
  AccountState? state(AccountController? accounts) =>
      platform is AccountPlatform ? accounts?.state(account) : null;
  bool canFavorite(AccountController accounts) =>
      platform is AccountPlatform &&
      accounts.supportsFavoriteWrite(account, web: web);
  String title(AccountController accounts) => switch (platform) {
    PluginPlatform(:final displayName) => displayName,
    AccountPlatform p => accounts.state(p).capabilities.name,
  };
}

@immutable
final class CloudPage {
  const CloudPage._({
    this.items = const [],
    this.loading = false,
    this.hasMore = false,
    this.personalized = false,
    this.error,
    this.loaded = false,
  });

  final List<AccountItem> items;
  final bool loading;
  final bool hasMore;
  final bool personalized;
  final String? error;
  final bool loaded;

  CloudPage withItems(List<AccountItem> ordered) => CloudPage._(
    items: List.unmodifiable(ordered),
    loading: loading,
    hasMore: hasMore,
    personalized: personalized,
    error: error,
    loaded: loaded,
  );
}

typedef _PageKey = ({
  CloudSection section,
  CloudSource source,
  String? playlistId,
});
typedef _ApiSource = ({
  String? id,
  String? nickname,
  QrLoginView? confirmedLogin,
  bool favorites,
  bool playlists,
  bool recommendations,
  bool daily,
});
typedef _PlatformSources = ({
  _ApiSource? api,
  AccountWebSnapshot? website,
  AccountWebSnapshot? recommendationsWebsite,
  bool automaticQq,
  bool websiteDaily,
});
typedef _Day = ({int year, int month, int day});
typedef _CachedPage = ({
  AccountPage? result,
  String? error,
  int? retryOffset,
  _Day? day,
});

const _maxPagesWithoutNewItems = 3;

final class CloudLibrary extends ChangeNotifier {
  CloudLibrary(this.accounts, {DateTime Function()? clock, this.plugins})
    : _clock = clock ?? DateTime.now {
    _updateSources();
    accounts.addListener(_accountsChanged);
    plugins?.addListener(_pluginsChanged);
  }

  final AccountController accounts;
  final PluginRegistry? plugins;
  late final catalog = PlatformCatalog(accounts, plugins);
  final DateTime Function() _clock;
  final _platforms = <AccountPlatform, _PlatformSources>{};
  final _pages = <_PageKey, _CachedPage>{};
  final _pending = <_PageKey, _PageRequest>{};
  final _dispatching = <MusicPlatform>{};
  final _favoriteWrites = <AccountPlatform>{};
  final _favoriteRevision = <CloudSource, int>{};
  final _favoriteChanges =
      <CloudSource, ({int revision, Map<String, AccountItem?> items})>{};
  bool _disposed = false;

  List<CloudSource> sources(CloudSection section) => [
    for (final platform in catalog.enabled)
      for (final web in [false, if (platform.hostManaged) true])
        if (_supports(section, (platform: platform, web: web)))
          (platform: platform, web: web),
  ];

  void _pluginsChanged() {
    bool stale(_PageKey key) =>
        key.source.platform is PluginPlatform &&
        !_supports(key.section, key.source);
    _pages.removeWhere((key, _) => stale(key));
    _pending.removeWhere((key, request) {
      if (!stale(key)) return false;
      request.done.complete();
      return true;
    });
    notifyListeners();
  }

  /// Search the tracks already read from connectors without catalog search.
  List<AccountItem> matchingTracks(
    CloudSource source,
    String query, {
    bool includeDaily = true,
  }) {
    final platform = _platforms[source.platform];
    final plugin = source.platform;
    if (plugin is PluginPlatform
        ? source.web || plugins?.contains(plugin) != true
        : platform == null ||
              (source.web ? platform.website == null : platform.api == null)) {
      return const [];
    }
    final candidates = <String, AccountItem>{};
    void collect(Iterable<AccountItem> items) {
      for (final item in items) {
        if (query.isEmpty ||
            '${item.name} ${item.subtitle}'.toLowerCase().contains(query)) {
          candidates.putIfAbsent(item.id, () => item);
        }
      }
    }

    for (final entry in _pages.entries) {
      final key = entry.key;
      if (key.source != source || entry.value.day != _day(key)) continue;
      if (!includeDaily && key.section == CloudSection.daily) continue;
      if (key.playlistId != null || key.section == CloudSection.daily) {
        collect(entry.value.result?.items ?? const []);
      } else if (key.section == CloudSection.favorites) {
        // Include pending like/unlike edits, just like the visible list.
        collect(page(CloudSection.favorites, source).items);
      }
    }
    if (source.web) {
      collect(platform!.website!.tracks);
    }
    return candidates.values.toList();
  }

  bool isAutomaticQq(CloudSource source) =>
      source.web &&
      source.platform == AccountPlatform.qq &&
      _platforms[source.platform]?.automaticQq == true;

  bool _canReadWebsitePlaylist(CloudSource source, String playlistId) {
    if (!isAutomaticQq(source)) return false;
    final list = (
      section: CloudSection.playlists,
      source: source,
      playlistId: null,
    );
    return _platforms[source.platform]!.website!.playlists.any(
          (item) => item.id == playlistId,
        ) ||
        (_pages[list]?.result?.items.any((item) => item.id == playlistId) ??
            false);
  }

  bool _supportsPage(_PageKey key) {
    if (!_supports(key.section, key.source)) return false;
    final id = key.playlistId;
    if (id == null) return true;
    return switch (key.section) {
      CloudSection.playlists =>
        !key.source.web || _canReadWebsitePlaylist(key.source, id),
      CloudSection.recommendations => !key.source.web,
      CloudSection.favorites || CloudSection.daily => false,
    };
  }

  AccountWebSnapshot? _websiteListSnapshot(_PageKey key) =>
      key.source.web &&
          key.playlistId == null &&
          key.section != CloudSection.daily
      ? _platforms[key.source.platform]?.website
      : null;

  _Day? _day(_PageKey key) {
    if (key.section != CloudSection.daily) return null;
    final now = _clock();
    return (year: now.year, month: now.month, day: now.day);
  }

  String label(CloudSource source) {
    final name = source.title(accounts);
    final sources = _platforms[source.platform];
    final title = source.web ? '$name 官网' : name;
    if (!source.web && sources?.recommendationsWebsite != null) return title;
    final nickname =
        (source.web ? sources?.website?.name : sources?.api?.nickname)?.trim();
    return nickname == null || nickname.isEmpty ? title : '$title · $nickname';
  }

  /// Compare page identity, not every row, when an asynchronous user action
  /// finishes. Unrelated page loads must not cancel the current action.
  bool Function() watchPage(
    CloudSection section,
    CloudSource source, {
    String? playlistId,
  }) {
    final key = (section: section, source: source, playlistId: playlistId);
    final saved = _pages[key];
    final snapshot = _websiteListSnapshot(key);
    final busy = _pending[key];
    final day = _day(key);
    final revision = _favoriteRevision[source];
    return () =>
        !_disposed &&
        saved == _pages[key] &&
        identical(snapshot, _websiteListSnapshot(key)) &&
        identical(busy, _pending[key]) &&
        day == _day(key) &&
        (section != CloudSection.favorites ||
            revision == _favoriteRevision[source]);
  }

  CloudPage page(
    CloudSection section,
    CloudSource source, {
    String? playlistId,
  }) {
    final key = (section: section, source: source, playlistId: playlistId);
    if (!_supportsPage(key)) return const CloudPage._();
    final day = _day(key);
    final saved = _pages[key];
    final cached = saved?.day == day ? saved : null;
    final result = cached?.result;
    final request = _pending[key];
    final loading = request != null && request.day == day;
    final snapshot = _websiteListSnapshot(key);
    final snapshotItems = switch (section) {
      CloudSection.favorites when snapshot?.showsFavorites == true =>
        snapshot!.tracks,
      CloudSection.playlists => snapshot?.playlists,
      _ => null,
    };
    var items = result?.items ?? snapshotItems ?? const <AccountItem>[];
    if (section == CloudSection.favorites) {
      final edits = _favoriteChanges[source];
      if (edits != null &&
          edits.revision ==
              accounts.streamSessionRevision(source.account, web: source.web)) {
        final byId = {for (final item in items) item.id: item};
        for (final MapEntry(key: id, value: item) in edits.items.entries) {
          if (item == null) {
            byId.remove(id);
          } else {
            byId[id] = item;
          }
        }
        items = byId.values.toList(growable: false);
      }
    }
    return CloudPage._(
      items: items,
      loading: loading,
      hasMore: result?.hasMore ?? false,
      personalized: result?.personalized ?? false,
      error: loading ? null : cached?.error,
      loaded: result != null || snapshotItems != null,
    );
  }

  void Function(CloudSource, AccountItem, bool)? onFavoriteChanged;

  /// Reserves the next idle turn before queued library reads resume.
  Future<void> setFavorite(
    CloudSource source,
    AccountItem item,
    bool favorite, {
    required bool Function() canWrite,
  }) async {
    if (source.platform is! AccountPlatform) {
      throw const AccountException(AccountErrorCode.unsupported, '此平台的喜欢列表为只读');
    }
    final platform = source.account;
    int revision() => accounts.streamSessionRevision(platform, web: source.web);
    final expected = revision();
    final feedback = onFavoriteChanged;
    if (!_favoriteWrites.add(platform)) {
      throw const AccountException(AccountErrorCode.busy, '此平台正在修改收藏');
    }
    try {
      if (accounts.state(platform).busy) {
        final ready = Completer<void>();
        void onAccountChanged() {
          if (!ready.isCompleted &&
              (_disposed ||
                  revision() != expected ||
                  !accounts.state(platform).busy)) {
            ready.complete();
          }
        }

        accounts.addListener(onAccountChanged);
        try {
          await ready.future.timeout(
            const Duration(seconds: 12),
            onTimeout: () => throw const AccountException(
              AccountErrorCode.busy,
              '此平台正在加载，请稍后再试',
            ),
          );
        } finally {
          accounts.removeListener(onAccountChanged);
        }
      }
      if (_disposed || revision() != expected || !canWrite()) {
        throw accountCancelled;
      }
      await accounts.setFavorite(
        platform,
        item.id,
        favorite,
        expectedRevision: expected,
        web: source.web,
      );
      if (_disposed || revision() != expected) return;
      var edits = _favoriteChanges[source];
      if (edits == null || edits.revision != expected) {
        edits = (revision: expected, items: <String, AccountItem?>{});
        _favoriteChanges[source] = edits;
      }
      edits.items[item.id] = favorite ? item : null;
      _favoriteRevision.update(source, (v) => v + 1, ifAbsent: () => 1);
      final key = (
        section: CloudSection.favorites,
        source: source,
        playlistId: null as String?,
      );
      // A write may shift the provider's next offset. Restart interrupted scans.
      final pending = _pending[key];
      if (pending != null) {
        pending.offset = 0;
        pending.pagesWithoutNewItems = 0;
        pending.yieldedToAccount = false;
      }
      if (identical(feedback, onFavoriteChanged)) {
        feedback?.call(source, item, favorite);
      }
      notifyListeners();
    } finally {
      _favoriteWrites.remove(platform);
      _schedule(platform);
    }
  }

  /// Refresh retries from the start. More retries from the last successful page.
  Future<void> load(
    CloudSection section,
    CloudSource source, {
    String? playlistId,
    bool refresh = false,
    bool more = false,
  }) => _load(
    (section: section, source: source, playlistId: playlistId),
    refresh: refresh,
    more: more,
  );

  /// Publishes each page as it arrives. Call again after an error to resume.
  Future<void> loadAll(
    CloudSection section,
    CloudSource source, {
    String? playlistId,
    bool refresh = false,
  }) => _load(
    (section: section, source: source, playlistId: playlistId),
    refresh: refresh,
    all: true,
  );

  Future<void> _load(
    _PageKey key, {
    required bool refresh,
    bool more = false,
    bool all = false,
  }) async {
    if (_disposed ||
        !_supportsPage(key) ||
        (key.source.web && !isAutomaticQq(key.source))) {
      return;
    }
    final day = _day(key);
    final current = _pending[key];
    if (current != null &&
        current.day == day &&
        (!refresh || current.refresh || current.offset == 0)) {
      current.all |= all;
      current.refresh |= refresh;
      return current.done.future;
    }
    final saved = _pages[key];
    final cached = saved?.day == day ? saved : null;
    final int? offset;
    if (refresh) {
      offset = 0;
    } else if (all) {
      final result = cached?.result;
      offset = cached?.retryOffset ?? (result == null ? 0 : result.nextOffset);
    } else if (more) {
      offset = cached?.result?.nextOffset;
    } else {
      if (cached != null || _websiteListSnapshot(key) != null) return;
      offset = 0;
    }
    if (offset == null) return;

    // A superseded read still owns the platform until its account call ends.
    current?.done.complete();
    final request = _pending[key] = _PageRequest(
      offset,
      day: day,
      all: all,
      refresh: refresh,
    );
    _schedule(key.source.platform);
    notifyListeners();
    return request.done.future;
  }

  bool _supports(CloudSection section, CloudSource source) {
    if (source.platform case final PluginPlatform plugin) {
      return !source.web &&
          plugins?.contains(plugin) == true &&
          plugin.allows('library.${section.name}');
    }
    final platform = _platforms[source.platform];
    if (platform == null) return false;
    if (source.web) {
      final snapshot = platform.website;
      return snapshot != null &&
          switch (section) {
            CloudSection.favorites =>
              source.account.manifest.webFavorites &&
                  (snapshot.showsFavorites || platform.automaticQq),
            CloudSection.playlists => true,
            CloudSection.recommendations => false,
            CloudSection.daily => platform.websiteDaily,
          };
    }
    if (!source.platform.allows('library.${section.name}')) return false;
    if (section == CloudSection.recommendations &&
        platform.recommendationsWebsite != null) {
      return true;
    }
    final api = platform.api;
    return api != null &&
        switch (section) {
          CloudSection.favorites => api.favorites,
          CloudSection.playlists => api.playlists,
          CloudSection.recommendations => api.recommendations,
          CloudSection.daily => api.daily,
        };
  }

  void _accountsChanged() {
    final editsBefore = _favoriteChanges.length;
    _favoriteChanges.removeWhere(
      (source, edits) =>
          edits.revision !=
          accounts.streamSessionRevision(source.account, web: source.web),
    );
    final changed = _updateSources() || editsBefore != _favoriteChanges.length;
    for (final platform in AccountPlatform.values) {
      _schedule(platform);
    }
    if (changed) notifyListeners();
  }

  bool _updateSources() {
    var changed = false;
    for (final state in accounts.states) {
      final platform = state.platform;
      final previous = _platforms[platform];
      final active = state.installed && state.enabled;
      final snapshot = active ? accounts.webSnapshot(platform) : null;
      final login = accounts.qrLogin(platform);
      final automaticQq =
          platform == AccountPlatform.qq && accounts.hasAutomaticQqLibrary;
      final next = (
        api: active && state.authorized
            ? (
                id: state.profile?.id,
                nickname: state.profile?.name,
                confirmedLogin: login?.phase == QrPhase.confirmed
                    ? login
                    : previous?.api?.confirmedLogin,
                favorites: accounts.supportsLikes(platform),
                playlists: state.capabilities.canReadPlaylists,
                recommendations: accounts.supportsRecommendations(platform),
                daily: accounts.supportsDaily(platform),
              )
            : null,
        website: snapshot?.state == 'signedIn' ? snapshot : null,
        recommendationsWebsite: platform == AccountPlatform.qq
            ? accounts.qqRecommendationsWebsite
            : null,
        automaticQq: automaticQq,
        websiteDaily:
            automaticQq && accounts.supportsDaily(platform, web: true),
      );
      if (previous == next) continue;
      _platforms[platform] = next;
      changed = true;

      final sessionChanged =
          previous?.api?.id != next.api?.id ||
          previous?.api?.confirmedLogin != next.api?.confirmedLogin;
      bool stale(_PageKey key) =>
          key.source.platform == platform &&
          (!_supports(key.section, key.source) ||
              (key.source.web
                  ? previous?.website != next.website || !next.automaticQq
                  : sessionChanged ||
                        (key.section == CloudSection.recommendations &&
                            previous?.recommendationsWebsite !=
                                next.recommendationsWebsite)));

      _pages.removeWhere((key, _) => stale(key));
      _pending.removeWhere((key, request) {
        if (!stale(key)) return false;
        request.done.complete();
        return true;
      });
    }
    return changed;
  }

  bool _busy(MusicPlatform platform) =>
      platform is AccountPlatform && accounts.state(platform).busy;

  void _schedule(MusicPlatform platform) {
    if (_disposed ||
        _dispatching.contains(platform) ||
        _favoriteWrites.contains(platform) ||
        !_pending.keys.any((key) => key.source.platform == platform) ||
        _busy(platform)) {
      return;
    }
    _dispatching.add(platform);
    unawaited(_dispatch(platform));
  }

  Future<void> _dispatch(MusicPlatform platform) async {
    // Give the account page's login continuation a turn to start its own load.
    // If it claims the platform, the account listener wakes the queue on idle.
    await Future<void>.delayed(Duration.zero);
    try {
      if (_disposed || _favoriteWrites.contains(platform) || _busy(platform)) {
        return;
      }
      for (final entry in _pending.entries) {
        if (entry.key.source.platform == platform) {
          await _fetch(entry.key, entry.value);
          return;
        }
      }
    } finally {
      _dispatching.remove(platform);
      _schedule(platform);
    }
  }

  Future<void> _fetch(_PageKey key, _PageRequest request) async {
    final platform = key.source.platform;
    final day = _day(key);
    if (request.day != day) request.restartDay(day);
    final offset = request.offset;
    try {
      if (platform is PluginPlatform && ++request.pluginPages > 200) {
        throw const FormatException('插件分页超出上限');
      }
      final result = await catalog.query(
        key.source,
        key.playlistId == null
            ? PluginQuery.values.byName(key.section.name)
            : PluginQuery.tracks,
        offset: offset,
        playlistId: key.playlistId,
        section: key.playlistId == null ? null : key.section.name,
      );
      if (_pending[key] != request || day != _day(key)) return;
      if (platform == AccountPlatform.qq &&
          key.section == CloudSection.recommendations &&
          key.playlistId == null &&
          offset == 0) {
        _pages.removeWhere(
          (detail, _) =>
              detail.section == key.section &&
              detail.source == key.source &&
              detail.playlistId != null,
        );
      }
      final previous = offset == 0 ? null : _pages[key]?.result;
      final items = <AccountItem>[...?previous?.items];
      final ids = items.map((item) => item.id).toSet();
      final previousLength = items.length;
      items.addAll(result.items.where((item) => ids.add(item.id)));
      request.pagesWithoutNewItems = items.length == previousLength
          ? request.pagesWithoutNewItems + 1
          : 0;
      final cursor = result.nextOffset;
      // Providers can advance their cursor through a filtered or duplicate page.
      // Bound consecutive pages without progress so a repeating response stops.
      final next =
          cursor != null &&
              cursor > offset &&
              request.pagesWithoutNewItems < _maxPagesWithoutNewItems
          ? cursor
          : null;
      _pages[key] = (
        result: AccountPage(
          items,
          next,
          personalized: result.personalized && (previous?.personalized ?? true),
        ),
        error: null,
        retryOffset: null,
        day: day,
      );
      if (key.section == CloudSection.favorites && next == null) {
        final edits = _favoriteChanges[key.source];
        edits?.items.removeWhere(
          (id, changed) => (changed != null) == ids.contains(id),
        );
        if (edits?.items.isEmpty ?? false) _favoriteChanges.remove(key.source);
      }
      if (request.all && next != null) {
        request.offset = next;
        request.yieldedToAccount = false;
        // Give queued reads for this platform a turn ahead of the next page.
        _pending.remove(key);
        _pending[key] = request;
        notifyListeners();
        return;
      }
    } catch (error) {
      if (_pending[key] != request || day != _day(key)) return;
      // Another account action can claim the slot between our check and _run.
      if (error is AccountException &&
          error.code == AccountErrorCode.busy &&
          !request.yieldedToAccount &&
          _busy(platform)) {
        request.yieldedToAccount = true;
        return;
      }
      final cached = _pages[key];
      _pages[key] = (
        result: cached?.day == day ? cached?.result : null,
        error: _errorText(key, error),
        retryOffset: offset,
        day: day,
      );
    }
    _pending.remove(key);
    request.done.complete();
    notifyListeners();
  }

  int get cachedPageCount =>
      _pages.values.where((page) => page.result != null).length;

  void clearPageCache() {
    for (final request in _pending.values) {
      if (!request.done.isCompleted) request.done.complete();
    }
    _pending.clear();
    _pages.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    accounts.removeListener(_accountsChanged);
    plugins?.removeListener(_pluginsChanged);
    for (final request in _pending.values) {
      request.done.complete();
    }
    _pending.clear();
    _pages.clear();
    _platforms.clear();
    _favoriteChanges.clear();
    _favoriteWrites.clear();
    super.dispose();
  }
}

final class _PageRequest {
  _PageRequest(
    this.offset, {
    required this.day,
    required this.all,
    required this.refresh,
  });

  int offset;
  _Day? day;
  bool all;
  bool refresh;
  final done = Completer<void>();
  int pagesWithoutNewItems = 0;
  int pluginPages = 0;
  bool yieldedToAccount = false;

  void restartDay(_Day? day) {
    this.day = day;
    offset = 0;
    pagesWithoutNewItems = 0;
    yieldedToAccount = false;
  }
}

const _spotifyLikesReauthorize = '请退出登录并重新连接 Spotify，授权读取喜欢的音乐';

bool _qqWebsitePlaylistUnavailable(_PageKey key, Object error) =>
    key.source.platform == AccountPlatform.qq &&
    key.source.web &&
    key.playlistId != null &&
    error is AccountException &&
    switch (error.code) {
      AccountErrorCode.forbidden ||
      AccountErrorCode.notFound ||
      AccountErrorCode.invalidResponse => true,
      _ => false,
    };

String _errorText(_PageKey key, Object error) => switch (error) {
  _ when key.source.platform is PluginPlatform => '读取平台插件失败，请重试或在插件中心检查权限',
  AccountException(code: AccountErrorCode.invalidResponse)
      when key.source.platform == AccountPlatform.kugou =>
    key.section == CloudSection.daily
        ? '酷狗暂未返回每日推荐，请稍后重试'
        : '未能读取酷狗云收藏，请刷新或在插件中心使用官网同步',
  _ when _qqWebsitePlaylistUnavailable(key, error) => '此 QQ 音乐歌单的公开曲目不可用',
  AccountException(code: AccountErrorCode.unsupported)
      when key.source.web &&
          key.playlistId == null &&
          key.section != CloudSection.daily =>
    '此版本暂不支持自动读取完整 QQ 音乐曲库',
  AccountException(
    code: AccountErrorCode.forbidden,
    message: _spotifyLikesReauthorize,
  )
      when key.source.platform == AccountPlatform.spotify &&
          key.section == CloudSection.favorites =>
    _spotifyLikesReauthorize,
  AccountException(:final message)
      when key.source.platform == AccountPlatform.netease &&
          message.startsWith('网易云音乐') =>
    message,
  AccountException(code: AccountErrorCode.invalidResponse)
      when key.source.platform == AccountPlatform.netease =>
    '未能识别网易云音乐返回的曲库数据，请稍后刷新',
  AccountException(:final code) => switch (code) {
    AccountErrorCode.inactive || AccountErrorCode.unauthorized => '请先连接该音乐平台',
    AccountErrorCode.busy => '此平台正在处理另一项操作，请稍后重试',
    AccountErrorCode.unsupported => '此平台暂不支持读取此曲库',
    AccountErrorCode.cancelled => '曲库读取已取消，请重试',
    AccountErrorCode.timeout => '曲库读取超时，请重试',
    AccountErrorCode.network => '无法连接音乐平台，请重试',
    AccountErrorCode.rateLimited => '平台请求过于频繁，请稍后重试',
    AccountErrorCode.forbidden => '当前账号没有访问此曲库的权限',
    AccountErrorCode.notFound => '找不到此歌单或曲目',
    _ => '读取曲库失败，请重试',
  },
  _ => '读取曲库失败，请重试',
};
