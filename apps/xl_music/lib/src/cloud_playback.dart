import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts.dart';
import 'accounts/catalog_media.dart';
import 'cloud_library.dart';
import 'cloud_track_reference.dart';
import 'diagnostic_log.dart';
import 'playback.dart';
import 'plugin_registry.dart';
import 'unified_music.dart';

typedef _Session = ({Object owner, CloudSource source, int revision});

/// Resolves the selected row on demand and supplies a local file to the deck.
final class CloudPlayback {
  CloudPlayback(this.deck, this.accounts, {this.plugins})
    : _createClient = HttpClient.new,
      _android = Platform.isAndroid,
      _temporaryRoot = null {
    accounts.addListener(_accountChanged);
    plugins?.addListener(_accountChanged);
  }

  @visibleForTesting
  CloudPlayback.withDependencies(
    this.deck,
    this.accounts, {
    this.plugins,
    required this._createClient,
    required this._temporaryRoot,
    this._android = false,
  }) {
    accounts.addListener(_accountChanged);
    plugins?.addListener(_accountChanged);
  }

  final Deck deck;
  final AccountController accounts;
  final PluginRegistry? plugins;
  final HttpClient Function() _createClient;
  final Directory? _temporaryRoot;
  final bool _android;
  final _sessions = <CloudSource, _Session>{};
  bool _disposed = false;

  // Automatic selections and playlist checks. A direct play always retries.
  final _deniedUntil = <(CloudSource, int, String), DateTime>{};

  bool recentlyDenied(MusicRow row) {
    if (row is! CloudMusicRow || _deniedUntil.isEmpty) return false;
    final key = (row.source, _revision(row.source), row.item.id);
    return _deniedUntil[key]?.isAfter(DateTime.now()) ?? false;
  }

  /// Rebuild lazy handles only after the matching account or plugin is ready.
  /// Restoring a queue never looks up audio, starts playback or changes grants.
  Future<void> restoreQueue({Future<void>? pluginsReady}) async {
    final player = deck;
    if (_disposed || player is! PlaybackDeck) return;
    final names = player.pendingSources;
    if (names.isEmpty) return;
    await Future.wait([
      accounts.waitForPlaybackAccounts(names),
      if (pluginsReady != null &&
          names.any((name) => name.startsWith('plugin.')))
        pluginsReady,
    ]);
    if (_disposed) return;
    final identities = <CloudSource, String?>{};
    player.restoreSources((data) {
      final ref = readCloudTrackReference(data, plugins?.byName);
      if (ref == null) return null;
      final source = ref.row.source;
      final account = identities.putIfAbsent(
        source,
        () => historyAccount(source),
      );
      if (account != ref.account) return null;
      return _asTrack(ref.row, account: account);
    });
  }

  bool canPlay(CloudSource source) {
    if (_disposed || deck is! PlaybackDeck) return false;
    final (platform: platform, web: web) = source;
    if (platform is PluginPlatform) {
      return !web &&
          plugins?.contains(platform) == true &&
          platform.allows('audio.resolve');
    }
    if (platform is! AccountPlatform || !platform.allows('audio.resolve')) {
      return false;
    }
    final state = accounts.state(platform);
    return state.installed &&
        state.enabled &&
        (state.authorized ||
            (platform == AccountPlatform.qq &&
                accounts.hasAutomaticQqLibrary)) &&
        accounts.supportsStream(platform, web: web);
  }

  Future<void> play(
    CloudSource source,
    List<AccountItem> items,
    int index, {
    bool pickedTrack = true,
  }) async {
    if (_disposed || index < 0 || index >= items.length) return;
    if (!canPlay(source)) {
      deck.errors.add('此来源当前无法直接播放，请确认音乐平台已连接');
      return;
    }
    await playRows(
      [for (final item in items) CloudMusicRow(source, item)],
      index,
      pickedTrack: pickedTrack,
    );
  }

  // Profiles and website snapshots are immutable. Cache only the computed
  // fingerprint for their lifetime, never authorization or a playback grant.
  final _fingerprints = Expando<(CloudSource, String)>();

  String? historyAccount(CloudSource source) {
    if (!canPlay(source)) return null;
    if (source.platform case final PluginPlatform plugin) {
      return plugins?.revision(plugin);
    }
    final identity = source.web
        ? accounts.webSnapshot(source.account)
        : accounts.state(source.account).profile;
    if (identity == null) return null;
    final cached = _fingerprints[identity];
    if (cached != null && cached.$1 == source) return cached.$2;
    final id = switch (identity) {
      AccountProfile() => identity.id,
      AccountWebSnapshot() => identity.historyAccountKey,
      _ => null,
    };
    if (id == null || id.isEmpty) return null;
    final digest = sha256
        .convert(utf8.encode('${source.platform.name}:${source.web}:$id'))
        .toString();
    _fingerprints[identity] = (source, digest);
    return digest;
  }

  bool matchesRow(MusicRow row, LibraryTrack? track) => switch (row) {
    LocalMusicRow(track: final local) => local.path == track?.path,
    CloudMusicRow() =>
      track is TransientTrack &&
          track.musicRow?.key == row.key &&
          (row.item.kugouAlbumId == null ||
              row.item.kugouAlbumId == track.musicRow?.item.kugouAlbumId),
  };

  bool canQueue(MusicRow row) => switch (row) {
    LocalMusicRow() => true,
    CloudMusicRow(:final source) => canPlay(source),
  };

  Future<void> insertAndPlay(MusicRow row, {required int limit}) async {
    if (_disposed || !canQueue(row)) return;
    await deck.insertAndPlay(_queueTrack(row), limit: limit);
  }

  Future<void> playNextRow(CloudMusicRow row) async {
    if (_disposed || !canQueue(row)) return;
    await deck.playNext(_queueTrack(row));
  }

  /// Make handles in the current playback sessions. No URL request until
  /// playback actually reaches that occurrence. Never clear the current owner.
  Future<UpcomingEdit?> scheduleRows(
    List<MusicRow> rows, {
    required List<LibraryTrack> snapshot,
    required int anchor,
    required bool Function() stillValid,
  }) {
    if (_disposed || !stillValid() || !rows.every(canQueue)) {
      return Future.value();
    }
    final handles = rows.map(_queueTrack).toList();
    return deck.reviseUpcoming(
      snapshot: snapshot,
      anchor: anchor,
      add: handles,
      stillValid: () =>
          !_disposed &&
          stillValid() &&
          handles.whereType<TransientTrack>().every((t) {
            final session = _sessions[t.musicRow?.source];
            return session != null &&
                identical(session.owner, t.owner) &&
                _valid(session) &&
                historyAccount(session.source) == t.historyAccount;
          }),
    );
  }

  /// Reuse authorized sessions. Build only lazy handles, without downloading
  /// audio or replacing the queue's current playback grants.
  Future<QueueAppend?> appendRows(
    List<MusicRow> rows, {
    bool Function()? stillValid,
    int limit = 1000,
    String? recommendationScene,
  }) async {
    final room = limit - deck.tracks.length;
    if (_disposed ||
        deck.current == null ||
        room <= 0 ||
        stillValid?.call() == false) {
      return null;
    }
    final added = rows.where(canQueue).take(room).map(_queueTrack).toList();
    bool currentOwner(TransientTrack track) {
      final session = _sessions[track.musicRow?.source];
      return session != null &&
          identical(session.owner, track.owner) &&
          _valid(session) &&
          historyAccount(session.source) == track.historyAccount;
    }

    return deck.appendTracks(
      added,
      limit: limit,
      recommendationScene: recommendationScene,
      stillValid: () =>
          !_disposed &&
          stillValid?.call() != false &&
          added.whereType<TransientTrack>().every(currentOwner),
    );
  }

  bool isCurrentCloudTrack(TransientTrack track) {
    final session = _sessions[track.musicRow?.source];
    return identical(deck.current, track) &&
        session != null &&
        identical(session.owner, track.owner) &&
        _valid(session);
  }

  Future<void> playRows(
    List<MusicRow> rows,
    int index, {
    bool repeatAll = false,
    bool sequential = false,
    String? recommendationScene,
    bool? pickedTrack,
  }) async {
    if (_disposed || index < 0 || index >= rows.length) return;
    final playable = <(int, MusicRow)>[
      for (var i = 0; i < rows.length; i++)
        if (canQueue(rows[i])) (i, rows[i]),
    ];
    final start = playable.indexWhere((entry) => entry.$1 == index);
    if (start < 0) return;
    _sessions.clear();
    final tracks = [for (final (_, row) in playable) _queueTrack(row)];
    final player = deck;
    if (recommendationScene != null) {
      if (repeatAll) await player.setMode(PlayMode.repeatAll);
      await player.openRecommendations(
        tracks,
        start,
        scene: recommendationScene,
        pickedTrack: pickedTrack ?? false,
      );
    } else if (pickedTrack == false) {
      await player.openQueue(
        tracks,
        start,
        mode: sequential
            ? PlayMode.sequential
            : repeatAll
            ? PlayMode.repeatAll
            : null,
      );
    } else if (repeatAll && player is PlaybackDeck) {
      await player.openInMode(tracks, start, PlayMode.repeatAll);
    } else {
      if (repeatAll) await player.setMode(PlayMode.repeatAll);
      await player.open(tracks, start);
    }
  }

  LibraryTrack _queueTrack(MusicRow row) => switch (row) {
    LocalMusicRow(:final track) => track,
    final CloudMusicRow row => _asTrack(row),
  };

  TransientTrack _asTrack(CloudMusicRow row, {String? account}) {
    final session = _sessions.putIfAbsent(
      row.source,
      () => (
        owner: Object(),
        source: row.source,
        revision: _revision(row.source),
      ),
    );
    return TransientTrack(
      owner: session.owner,
      title: row.title,
      artist: row.artist,
      album: row.item.album,
      durationMs: row.item.durationMs,
      resolve: switch (row.source.platform) {
        PluginPlatform platform => _pluginResolver(session, platform, row.item),
        AccountPlatform() => _resolver(session, row.item),
      },
      coverPlatform: row.source.platform,
      coverUrl: row.item.coverUrl,
      musicRow: row,
      historyAccount: account ?? historyAccount(row.source),
    );
  }

  Future<TransientPlaybackFile> Function(PlaybackLoad) _pluginResolver(
    _Session session,
    PluginPlatform platform,
    AccountItem item,
  ) => (load) async {
    _checkSession(session, load);
    try {
      final file = await plugins!.audio(platform, item, load.cancelled);
      _checkSession(session, load);
      // The source cache owns the file, not the transient playback session.
      return (path: file.path, release: () async {});
    } on TransientPlaybackFailure {
      rethrow;
    } catch (_) {
      _checkSession(session, load);
      throw TransientPlaybackFailure(
        '${platform.displayName} 暂时无法获取音频，请检查插件和网络',
      );
    }
  };

  Future<TransientPlaybackFile> Function(PlaybackLoad) _resolver(
    _Session session,
    AccountItem item,
  ) => (load) async {
    void log(
      DiagnosticEvent event, {
      Enum? result,
      int? status,
      Object? error,
      StackTrace? stack,
    }) {
      diagnosticLog.record(
        event,
        source: session.source.account,
        operation: load.sequence,
        result: result,
        status: status,
        error: error,
        stack: stack,
      );
    }

    var downloading = false;
    DiagnosticEvent failureEvent() => downloading
        ? DiagnosticEvent.streamMediaFailed
        : DiagnosticEvent.streamGrantFailed;

    try {
      final isNetease = session.source.account == AccountPlatform.netease;
      var renewed = false;
      late final Uri uri;
      try {
        uri = await _streamUri(session, item, load);
      } on AccountException catch (error) {
        if (error != qrStreamInvalidResponse) rethrow;
        log(
          DiagnosticEvent.streamGrantRetry,
          result: DiagnosticResult.invalidGrant,
        );
        renewed = true;
        uri = await _streamUri(
          session,
          item,
          load,
          preferStandardMp3: isNetease,
        );
      }
      _deniedUntil.remove((session.source, session.revision, item.id));
      downloading = true;
      try {
        return await _download(session, uri, load);
      } on _CdnDenied catch (denial) {
        if (renewed) rethrow;
        log(
          DiagnosticEvent.streamGrantRetry,
          result: DiagnosticResult.cdnDenied,
          status: denial.status,
        );
        final preferStandardMp3 =
            isNetease &&
            (uri.path.toLowerCase().endsWith('.m4a') ||
                (denial.status == 403 &&
                    _neteaseOfficialMp3Roots.contains(uri.host) &&
                    accounts.supportsNeteaseAlternateMp3));
        downloading = false;
        final refreshed = await _streamUri(
          session,
          item,
          load,
          preferStandardMp3: preferStandardMp3,
        );
        downloading = true;
        if (isNetease) {
          return await _retryNetease(
            session,
            refreshed,
            load,
            denial,
            officialTrackId: preferStandardMp3 && denial.status == 403
                ? item.id
                : null,
          );
        }
        return await _download(
          session,
          refreshed,
          load,
          previousDenial: denial,
        );
      }
    } on _CdnDenied catch (denial) {
      log(
        DiagnosticEvent.streamMediaFailed,
        result: DiagnosticResult.cdnDenied,
        status: denial.status,
      );
      if (session.source.account == AccountPlatform.netease &&
          denial.status == 403 &&
          _neteaseOfficialMp3Roots.contains(denial.grant.host)) {
        throw const TransientPlaybackFailure(
          '网易云音乐已授权，音频服务器拒绝了请求（HTTP 403），请重试',
        );
      }
      final platform = accounts.state(session.source.account).capabilities.name;
      throw TransientPlaybackFailure(
        '$platform的音频服务器拒绝请求（HTTP ${denial.status}），请重试',
      );
    } on TransientPlaybackFailure catch (error) {
      if (!load.isCancelled && !identical(error, _cancelled)) {
        log(
          failureEvent(),
          result: identical(error, _invalidAudio)
              ? DiagnosticResult.invalidMedia
              : null,
          error: error,
        );
      }
      rethrow;
    } on AccountException catch (error) {
      if ((error == qrStreamNotAuthorized ||
              error == qrStreamVersionUnavailable) &&
          !load.isCancelled &&
          _valid(session)) {
        final now = DateTime.now();
        _deniedUntil.removeWhere((_, until) => !until.isAfter(now));
        _deniedUntil[(session.source, session.revision, item.id)] = now.add(
          const Duration(minutes: 30),
        );
      }
      if (error.code != AccountErrorCode.cancelled) {
        log(
          DiagnosticEvent.streamGrantFailed,
          result: switch (error) {
            qrStreamInvalidResponse => DiagnosticResult.invalidGrant,
            qrStreamNotAuthorized ||
            qrStreamVersionUnavailable => DiagnosticResult.deniedGrant,
            qrStreamAddressMissing => DiagnosticResult.missingGrant,
            qrStreamUnsafeMedia => DiagnosticResult.invalidMedia,
            _ => error.code,
          },
        );
      }
      final platform = accounts.state(session.source.account).capabilities.name;
      throw TransientPlaybackFailure(
        error == qrStreamInvalidResponse
            ? '$platform返回的播放地址信息无法识别，请重试'
            : _accountError(error, platform),
      );
    } on TimeoutException {
      if (!load.isCancelled) {
        log(failureEvent(), result: DiagnosticResult.timeout);
      }
      throw const TransientPlaybackFailure('读取云端音频超时，请重试');
    } on SocketException {
      if (!load.isCancelled) {
        log(failureEvent(), result: DiagnosticResult.network);
      }
      throw const TransientPlaybackFailure('无法连接音乐平台，请重试');
    } on FileSystemException {
      log(failureEvent(), result: DiagnosticResult.storage);
      throw const TransientPlaybackFailure('无法准备临时音频，请重试');
    } catch (error, stack) {
      log(failureEvent(), error: error, stack: stack);
      throw const TransientPlaybackFailure('读取云端音频失败，请重试');
    }
  };

  int _revision(CloudSource source) => source.platform is PluginPlatform
      ? 0 // Each activation of a platform has its own, nonreusable identity.
      : accounts.streamSessionRevision(source.account, web: source.web);

  bool _valid(_Session session) =>
      canPlay(session.source) && _revision(session.source) == session.revision;

  void _checkSession(_Session session, PlaybackLoad load) {
    if (load.isCancelled ||
        _sessions[session.source]?.owner != session.owner ||
        !_valid(session)) {
      throw _cancelled;
    }
  }

  Future<Uri> _streamUri(
    _Session session,
    AccountItem item,
    PlaybackLoad load, {
    bool preferStandardMp3 = false,
  }) async {
    final platform = session.source.account;
    final web = session.source.web;
    final timer = Stopwatch()..start();
    while (true) {
      _checkSession(session, load);
      final remaining = const Duration(seconds: 20) - timer.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException('Playback authorization');
      }
      if (accounts.state(platform).busy) {
        await _waitForAccount(platform, load, remaining);
        continue;
      }
      try {
        final website =
            web ||
            (platform == AccountPlatform.qq &&
                !accounts.state(platform).authorized &&
                accounts.hasAutomaticQqLibrary);
        diagnosticLog.record(
          DiagnosticEvent.streamGrantRequested,
          source: platform,
          operation: load.sequence,
          result: preferStandardMp3
              ? DiagnosticResult.standardMp3
              : website
              ? DiagnosticResult.website
              : DiagnosticResult.direct,
        );
        final grant = await Future.any([
          accounts.streamUri(
            platform,
            item.id,
            kugouTrack: platform == AccountPlatform.kugou ? item : null,
            web: web,
            preferStandardMp3: preferStandardMp3,
          ),
          load.cancelled.then<Uri>((_) => throw _cancelled),
        ]).timeout(remaining);
        if (!load.isCancelled) {
          diagnosticLog.record(
            DiagnosticEvent.streamGrantAccepted,
            source: platform,
            operation: load.sequence,
          );
        }
        return grant;
      } on AccountException catch (error) {
        if (error.code != AccountErrorCode.busy ||
            !accounts.state(platform).busy) {
          rethrow;
        }
      }
    }
  }

  Future<void> _waitForAccount(
    AccountPlatform platform,
    PlaybackLoad load,
    Duration remaining,
  ) async {
    final ready = Completer<void>();
    void check() {
      if (!accounts.state(platform).busy && !ready.isCompleted) {
        ready.complete();
      }
    }

    accounts.addListener(check);
    try {
      check();
      await Future.any([ready.future, load.cancelled]).timeout(
        remaining,
        onTimeout: () => throw const TransientPlaybackFailure('音乐平台正忙，请稍后重试'),
      );
    } finally {
      accounts.removeListener(check);
    }
  }

  void _accountChanged() {
    for (final session
        in _sessions.values.where((session) => !_valid(session)).toList()) {
      _invalidate(session);
    }
  }

  void _invalidate(_Session session) {
    _sessions.remove(session.source);
    if (deck case final PlaybackDeck player) {
      unawaited(
        player
            .revokeTransientPlayback(session.owner)
            .catchError((Object _) => debugPrint('无法结束云端播放')),
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    accounts.removeListener(_accountChanged);
    plugins?.removeListener(_accountChanged);
    for (final session in _sessions.values.toList()) {
      _invalidate(session);
    }
  }

  Future<TransientPlaybackFile> _retryNetease(
    _Session session,
    Uri refreshed,
    PlaybackLoad load,
    _CdnDenied previousDenial, {
    String? officialTrackId,
  }) async {
    try {
      return await _download(
        session,
        refreshed,
        load,
        previousDenial: previousDenial,
        mode: _DownloadMode.neteaseRefresh,
      );
    } on _CdnDenied catch (denial) {
      // Switching hosts requires a 403 from the refreshed grant itself.
      if (identical(denial, previousDenial) ||
          denial.status != 403 ||
          denial.targets.length != 1) {
        rethrow;
      }
      final tried = {...previousDenial.targets, ...denial.targets};
      final official =
          officialTrackId != null &&
          _neteaseOfficialMp3Roots.contains(refreshed.host) &&
          accounts.supportsNeteaseAlternateMp3;
      final expectedMd5 = official
          ? (_mp3Basename.firstMatch(refreshed.pathSegments.last)?[1])
          : null;
      if (official && expectedMd5 != null) {
        return _retryNeteaseOfficialMp3(
          session,
          officialTrackId,
          load,
          expectedMd5,
          tried,
          denial,
        );
      }
      return _retryVerifiedMirror(session, load, denial, tried);
    }
  }

  Future<TransientPlaybackFile> _retryVerifiedMirror(
    _Session session,
    PlaybackLoad load,
    _CdnDenied denial,
    Set<Uri> tried, {
    String? expectedMd5,
  }) async {
    // Only the grant that actually returned 403 may supply the signed path.
    final grant = denial.grant;
    final alternate = _neteaseAlternateCdn(grant);
    if (alternate == null || tried.contains(alternate)) throw denial;
    _checkSession(session, load);
    final sameGroup = await _sameNeteaseCdnGroup(
      grant.host,
      alternate.host,
      load,
    );
    _checkSession(session, load);
    if (!sameGroup) throw denial;
    return _download(
      session,
      alternate,
      load,
      mode: _DownloadMode.neteaseAlternate,
      expectedMp3Md5: expectedMd5,
    );
  }

  Future<TransientPlaybackFile> _retryNeteaseOfficialMp3(
    _Session session,
    String trackId,
    PlaybackLoad load,
    String expectedMd5,
    Set<Uri> tried,
    _CdnDenied refreshedDenial,
  ) async {
    _checkSession(session, load);
    final operation = AccountOperation();
    unawaited(load.cancelled.then((_) => operation.cancel()));
    try {
      final uri = await accounts.alternateNeteaseMp3StreamUri(
        trackId,
        sessionRevision: session.revision,
        playbackOperation: operation,
      );
      _checkSession(session, load);
      if (uri == null ||
          tried.contains(uri) ||
          _mp3Basename.firstMatch(uri.pathSegments.lastOrNull ?? '')?[1] !=
              expectedMd5) {
        throw refreshedDenial;
      }
      tried.add(uri);
      try {
        return await _download(
          session,
          uri,
          load,
          mode: _DownloadMode.neteaseAlternate,
          expectedMp3Md5: expectedMd5,
        );
      } on _CdnDenied catch (denial) {
        if (!_android || denial.status != 403 || denial.targets.length != 1) {
          rethrow;
        }
        return await _retryVerifiedMirror(
          session,
          load,
          denial,
          tried,
          expectedMd5: expectedMd5,
        );
      }
    } on AccountException catch (error) {
      if (error.code == AccountErrorCode.notFound) throw refreshedDenial;
      if (error.code == AccountErrorCode.cancelled) throw _cancelled;
      rethrow;
    } on TransientPlaybackFailure catch (error) {
      if (error == _invalidAudio || error == _unavailableAudio) {
        throw refreshedDenial;
      }
      rethrow;
    } on _CdnDenied catch (error) {
      if (error.status == 403) throw refreshedDenial;
      rethrow;
    }
  }

  Future<bool> _sameNeteaseCdnGroup(
    String host,
    String alternate,
    PlaybackLoad load,
  ) async {
    final client = _createClient()
      ..autoUncompress = false
      ..connectionTimeout = _cdnGroupsTimeout
      ..findProxy = (_) => 'DIRECT';

    Future<bool> verify() async {
      final request = await client.getUrl(_neteaseCdnGroups)
        ..followRedirects = false;
      if (load.isCancelled) return false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      final encoding = response.headers.value(
        HttpHeaders.contentEncodingHeader,
      );
      if (response.statusCode != 200 ||
          response.contentLength > _maxCdnGroupBytes ||
          (encoding != null && encoding.toLowerCase() != 'identity')) {
        return false;
      }
      final body = BytesBuilder();
      await for (final chunk in response) {
        if (body.length + chunk.length > _maxCdnGroupBytes) return false;
        body.add(chunk);
      }
      final payload = jsonDecode(utf8.decode(body.takeBytes()));
      if (payload case {'code': int code, 'data': List<Object?> groups}
          when code == 200) {
        final group = groups
            .whereType<List<Object?>>()
            .where((group) => group.contains(host) || group.contains(alternate))
            .singleOrNull;
        return group != null &&
            group.every((member) => member is String) &&
            group.contains(host) &&
            group.contains(alternate);
      }
      return false;
    }

    try {
      return await Future.any([verify(), load.cancelled.then((_) => false)])
          .timeout(_cdnGroupsTimeout);
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<TransientPlaybackFile> _download(
    _Session session,
    Uri uri,
    PlaybackLoad load, {
    _CdnDenied? previousDenial,
    _DownloadMode mode = _DownloadMode.standard,
    String? expectedMp3Md5,
  }) async {
    _checkSession(session, load);
    final platform = session.source.account;
    _checkAudioUri(platform, uri);
    final range = mode != _DownloadMode.standard;
    final client = _createClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = (_) => 'DIRECT';
    const readTimeout = Duration(seconds: 12);
    var active = true;
    final timer = Timer(
      const Duration(seconds: 75),
      () => client.close(force: true),
    );
    unawaited(
      load.cancelled.then((_) {
        if (active) client.close(force: true);
      }),
    );
    Directory? staging;
    try {
      var target = uri;
      final requested = <Uri>{};
      HttpClientResponse? audio;
      for (var redirects = 0; redirects <= 3; redirects++) {
        _checkSession(session, load);
        final sameGrant =
            mode == _DownloadMode.neteaseRefresh &&
            redirects == 0 &&
            target == previousDenial?.grant;
        if (!sameGrant &&
            previousDenial != null &&
            previousDenial.targets.contains(target)) {
          throw previousDenial;
        }
        if (!requested.add(target) && range) throw _invalidAudio;
        final request = await client.getUrl(target).timeout(readTimeout)
          ..followRedirects = false;
        _checkSession(session, load);
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (range) request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
        final response = await request.close().timeout(readTimeout);
        _checkSession(session, load);
        diagnosticLog.record(
          DiagnosticEvent.streamHttpResponse,
          source: platform,
          operation: load.sequence,
          status: response.statusCode,
        );
        switch (response.statusCode) {
          case 200:
          case 206 when range:
            if (range) _checkCompleteRangeResponse(response);
            audio = response;
          case 301 || 302 || 303 || 307 || 308:
            if (mode == _DownloadMode.neteaseAlternate) throw _invalidAudio;
            final location =
                response.headers[HttpHeaders.locationHeader]?.singleOrNull;
            if (location == null || location.length > 4096 || redirects == 3) {
              throw _invalidAudio;
            }
            final next = target.resolve(location);
            _checkAudioUri(platform, next);
            if (next.host != uri.host) throw _invalidAudio;
            await response.listen(null).cancel().timeout(readTimeout);
            target = next;
            continue;
          case 401 || 403:
            throw _CdnDenied(response.statusCode, requested, uri);
          case 404 || 410:
            throw _unavailableAudio;
          case 429:
            throw const TransientPlaybackFailure('平台请求过于频繁，请稍后重试');
          default:
            throw const TransientPlaybackFailure('音乐平台暂时无法提供音频，请重试');
        }
        break;
      }

      final response = audio!;
      final mime = response.headers.contentType?.mimeType.toLowerCase();
      final formats = expectedMp3Md5 == null
          ? _audioTypes[mime]
          : _audioTypes[mime]?.intersection(const {_Audio.mp3});
      final encoding = response.headers.value(
        HttpHeaders.contentEncodingHeader,
      );
      if (formats == null ||
          (encoding != null && encoding.toLowerCase() != 'identity') ||
          response.contentLength > _maxAudioBytes) {
        throw _invalidAudio;
      }

      // On macOS the system temporary directory is per user. createTemp
      // creates a private mkdtemp directory on POSIX.
      final folder = staging = await (_temporaryRoot ?? Directory.systemTemp)
          .createTemp('xlmusic-audio-');
      final file = File.fromUri(folder.uri.resolve('audio'));
      final writer = await file.open(mode: FileMode.write);
      var bytes = 0;
      try {
        await for (final chunk in response.timeout(readTimeout)) {
          _checkSession(session, load);
          bytes += chunk.length;
          if (bytes > _maxAudioBytes) throw _invalidAudio;
          await writer.writeFrom(chunk);
        }
      } finally {
        await writer.close();
      }

      _checkSession(session, load);
      if (bytes < 12 ||
          (response.contentLength >= 0 && response.contentLength != bytes) ||
          !await _checkAudioFile(file, bytes, formats)) {
        throw _invalidAudio;
      }
      if (expectedMp3Md5 != null) {
        final chunks = file.openRead().map((chunk) {
          _checkSession(session, load);
          return chunk;
        });
        final actualMd5 = await md5.bind(chunks).single;
        if (actualMd5.toString() != expectedMp3Md5) throw _invalidAudio;
      }
      _checkSession(session, load);
      staging = null;
      diagnosticLog.record(
        DiagnosticEvent.streamMediaReady,
        source: platform,
        operation: load.sequence,
      );
      return (path: file.path, release: () => _delete(folder));
    } finally {
      active = false;
      timer.cancel();
      client.close(force: true);
      if (staging != null) await _delete(staging);
    }
  }
}

enum _DownloadMode { standard, neteaseRefresh, neteaseAlternate }

final class _CdnDenied implements Exception {
  const _CdnDenied(this.status, this.targets, this.grant);

  final int status;
  final Set<Uri> targets;
  final Uri grant;
}

Future<void> _delete(Directory folder) async {
  try {
    await folder.delete(recursive: true);
  } on FileSystemException {
    debugPrint('无法清理临时音频');
  }
}

String _accountError(AccountException error, String platform) =>
    switch (error) {
      qrStreamNotAuthorized when platform.contains('网易云') =>
        '网易云音乐暂未提供完整版，可能仅限试听或当前账号无播放权限',
      qrStreamNotAuthorized when platform.contains('酷狗') =>
        '酷狗未提供这首歌的完整音频，请检查曲目版本或播放权限',
      qrStreamNotAuthorized => '$platform未授予当前账号这首歌曲的完整播放权限',
      qrStreamVersionUnavailable => qrStreamVersionUnavailable.message,
      qrStreamAddressMissing => qrStreamAddressMissing.message,
      qrStreamUnsafeMedia => qrStreamUnsafeMedia.message,
      _ => switch (error.code) {
        AccountErrorCode.forbidden => '音乐平台拒绝了播放授权请求',
        AccountErrorCode.unauthorized ||
        AccountErrorCode.inactive ||
        AccountErrorCode.webClosed => '音乐平台账号已断开，请重新连接',
        AccountErrorCode.notFound => '这首歌的云端音频当前不可用',
        AccountErrorCode.unsupported => '此来源当前无法直接播放',
        AccountErrorCode.busy => '音乐平台正忙，请稍后重试',
        AccountErrorCode.timeout => '音乐平台响应超时，请重试',
        AccountErrorCode.network => '无法连接音乐平台，请重试',
        AccountErrorCode.rateLimited => '平台请求过于频繁，请稍后重试',
        _ => '音乐平台暂时无法提供音频，请重试',
      },
    };

const _invalidAudio = TransientPlaybackFailure('音乐平台返回的音频无法安全播放');
const _unavailableAudio = TransientPlaybackFailure('这首歌的云端音频当前不可用');
const _cancelled = TransientPlaybackFailure('云端播放已取消，请重新选择歌曲');
const _maxAudioBytes = 96 * 1024 * 1024;
const _maxCdnGroupBytes = 32 * 1024;
const _cdnGroupsTimeout = Duration(seconds: 4);
final _neteaseCdnGroups = Uri.https('music.163.com', '/api/cdns');
const _qqAudioHosts = {
  'dl.stream.qqmusic.qq.com',
  'isure.stream.qqmusic.qq.com',
  'isure6.stream.qqmusic.qq.com',
  'ws.stream.qqmusic.qq.com',
};
final _neteaseAudioHost = RegExp(r'^m[0-9]+\.music\.126\.net$');
const _neteaseOfficialMp3Roots = {'m704.music.126.net', 'm804.music.126.net'};
final _mp3Basename = RegExp(r'^([0-9a-f]{32})\.mp3$');

// Match the production media path accepted by the NetEase grant provider.
final _neteaseCdnSignedPath = RegExp(
  r'^/[0-9]{14}/[0-9a-f]{32}/(?:ymusic|jdymusic|yaac|yyaac|jdyyaac)'
  r'(?:/[A-Za-z0-9_-]+)+/[0-9a-f]{32}\.(?:mp3|m4a)$',
);

Uri? _neteaseAlternateCdn(Uri grant) {
  final host = switch (grant.host) {
    'm701.music.126.net' => 'm801.music.126.net',
    'm801.music.126.net' => 'm701.music.126.net',
    _ => null,
  };
  if (host == null ||
      _neteaseCdnSignedPath.stringMatch(grant.path) != grant.path) {
    return null;
  }
  return grant.replace(host: host);
}

void _checkCompleteRangeResponse(HttpClientResponse response) {
  final headers = response.headers;
  final contentRange = headers[HttpHeaders.contentRangeHeader];
  final lengths = headers[HttpHeaders.contentLengthHeader];
  final transferEncoding = headers[HttpHeaders.transferEncodingHeader];
  if (headers[HttpHeaders.contentTypeHeader]?.singleOrNull == null) {
    throw _invalidAudio;
  }
  if (response.statusCode == 200) {
    if (contentRange != null ||
        (lengths != null &&
            (lengths.length != 1 || transferEncoding != null))) {
      throw _invalidAudio;
    }
    return;
  }

  final length = response.contentLength;
  if (length < 12 ||
      length > _maxAudioBytes ||
      lengths?.singleOrNull != '$length' ||
      transferEncoding != null ||
      contentRange?.singleOrNull != 'bytes 0-${length - 1}/$length') {
    throw _invalidAudio;
  }
}

void _checkAudioUri(AccountPlatform platform, Uri uri) {
  final approved = switch (platform) {
    AccountPlatform.kugou ||
    AccountPlatform.soda => platformAudioHost(platform, uri.host),
    AccountPlatform.qq => _qqAudioHosts.contains(uri.host),
    AccountPlatform.netease => _neteaseAudioHost.hasMatch(uri.host),
    _ => false,
  };
  if (!approved ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.authority.contains('@') ||
      uri.hasFragment ||
      !uri.hasAbsolutePath ||
      uri.path == '/' ||
      uri.toString().length > 4096) {
    throw _invalidAudio;
  }
}

enum _Audio { mp3, aac, mp4, flac }

const _audioTypes = {
  // NetEase sometimes serves M4A with the MPEG audio MIME type.
  'audio/mpeg': {_Audio.mp3, _Audio.mp4, _Audio.aac},
  'audio/mp3': {_Audio.mp3},
  'audio/aac': {_Audio.aac},
  'audio/aacp': {_Audio.aac},
  'audio/mp4': {_Audio.mp4},
  'audio/x-m4a': {_Audio.mp4},
  'audio/m4a': {_Audio.mp4},
  'audio/flac': {_Audio.flac},
  'audio/x-flac': {_Audio.flac},
  'application/octet-stream': {_Audio.mp3, _Audio.aac, _Audio.mp4, _Audio.flac},
};

Future<bool> _checkAudioFile(File file, int bytes, Set<_Audio> formats) async {
  final reader = await file.open();
  try {
    var head = await reader.read(12);
    if (_tag(head, 4, 'ftyp')) {
      return formats.contains(_Audio.mp4) && await _checkMp4(reader, bytes);
    }
    if (_tag(head, 0, 'ID3')) {
      var size = 0;
      for (final byte in head.getRange(6, 10)) {
        if (byte > 127) return false;
        size = (size << 7) | byte;
      }
      final footer = head[3] == 4 && (head[5] & 0x10) != 0 ? 10 : 0;
      final offset = 10 + size + footer;
      if (offset + 4 > bytes) return false;
      await reader.setPosition(offset);
      head = await reader.read(4);
    }
    if (_tag(head, 0, 'fLaC')) return formats.contains(_Audio.flac);
    if (head[0] != 0xff) return false;
    final layer = (head[1] >> 1) & 3;
    if (layer == 0) {
      return formats.contains(_Audio.aac) &&
          (head[1] & 0xf0) == 0xf0 &&
          ((head[2] >> 2) & 15) < 13;
    }
    final bitrate = head[2] >> 4;
    return formats.contains(_Audio.mp3) &&
        (head[1] & 0xe0) == 0xe0 &&
        (head[1] & 0x18) != 0x08 &&
        bitrate > 0 &&
        bitrate < 15 &&
        (head[2] & 0x0c) != 0x0c;
  } finally {
    await reader.close();
  }
}

bool _tag(Uint8List bytes, int offset, String value) =>
    offset + value.length <= bytes.length &&
    String.fromCharCodes(bytes, offset, offset + value.length) == value;

typedef _Box = ({String type, int content, int end});

Future<bool> _checkMp4(RandomAccessFile file, int bytes) async {
  final movie = await _findBox(file, (
    type: '',
    content: 0,
    end: bytes,
  ), 'moov');
  if (movie == null) return false;
  var audio = false;
  await for (final track in _boxes(file, movie)) {
    if (track.type != 'trak') continue;
    final media = await _findBox(file, track, 'mdia');
    final handler = await _findBox(file, media, 'hdlr');
    if (handler == null || handler.end - handler.content < 12) return false;
    await file.setPosition(handler.content + 8);
    final kind = String.fromCharCodes(await file.read(4));
    if (kind == 'vide') return false;
    if (kind != 'soun') continue;
    final info = await _findBox(file, media, 'minf');
    final table = await _findBox(file, info, 'stbl');
    final samples = await _findBox(file, table, 'stsd');
    if (samples == null || samples.end - samples.content < 16) return false;
    final descriptions = (
      type: '',
      content: samples.content + 8,
      end: samples.end,
    );
    var entries = 0;
    await for (final sample in _boxes(file, descriptions)) {
      if (!const {'mp4a', 'alac', 'fLaC', 'Opus'}.contains(sample.type)) {
        return false;
      }
      entries++;
    }
    await file.setPosition(samples.content + 4);
    final count = ByteData.sublistView(await file.read(4)).getUint32(0);
    if (entries == 0 || entries != count) return false;
    audio = true;
  }
  return audio;
}

Future<_Box?> _findBox(RandomAccessFile file, _Box? parent, String type) async {
  if (parent == null) return null;
  await for (final box in _boxes(file, parent)) {
    if (box.type == type) return box;
  }
  return null;
}

Stream<_Box> _boxes(RandomAccessFile file, _Box parent) async* {
  var offset = parent.content;
  for (var count = 0; offset < parent.end; count++) {
    final remaining = parent.end - offset;
    if (count >= 1024 || remaining < 8) throw _invalidAudio;
    await file.setPosition(offset);
    final header = await file.read(8);
    var length = ByteData.sublistView(header).getUint32(0);
    var headerSize = 8;
    if (length == 1) {
      if (remaining < 16) throw _invalidAudio;
      length = ByteData.sublistView(await file.read(8)).getUint64(0);
      headerSize = 16;
    } else if (length == 0) {
      length = remaining;
    }
    if (length < headerSize || length > remaining) throw _invalidAudio;
    final type = String.fromCharCodes(header, 4, 8);
    yield (type: type, content: offset + headerSize, end: offset + length);
    offset += length;
  }
}
