import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'app_language.dart';
import 'desktop_platform.dart';
import 'accounts/cloud_cover_url.dart';
import 'accounts/connection.dart';
import 'accounts/kugou_qr.dart';
import 'accounts/models.dart';
import 'accounts/netease_qr.dart';
import 'accounts/qq_consent.dart';
import 'accounts/qq_qr.dart';
import 'accounts/qr.dart';
import 'accounts/soda_qr.dart';
import 'accounts/spotify.dart';
import 'accounts/website.dart';
import 'diagnostic_log.dart';

export 'accounts/connection.dart'
    show
        AccountNativeCall,
        AccountOperation,
        SpotifyCallback,
        SpotifyCallbackFactory,
        SpotifyRequest,
        SpotifyResponse,
        SpotifyTransport;
export 'accounts/models.dart'
    hide accountCancelled, accountHttpsUri, invalidAccountResponse;
export 'accounts/qr.dart';

part 'accounts/desktop_player.dart';

const _nativeChannel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
const _qqConsentChannel = MethodChannel('com.xinglanzhenke.xlmusic/qq-consent');
const _defaultClientId = String.fromEnvironment('SPOTIFY_CLIENT_ID');

Future<Object?> _channelCall(String method, Map<String, Object?> arguments) =>
    _nativeChannel.invokeMethod<Object?>(
      method,
      arguments.isEmpty ? null : arguments,
    );

Future<Object?> _qqConsentChannelCall(
  String method,
  Map<String, Object?> arguments,
) async {
  try {
    return await _qqConsentChannel.invokeMethod<Object?>(method, arguments);
  } on MissingPluginException {
    throw qqConsentRequired;
  } on PlatformException catch (error) {
    throw switch (error.code) {
      'timeout' => qqConsentTimeout,
      'navigation_blocked' => const AccountException(
        AccountErrorCode.forbidden,
        'QQ 互联授权窗口阻止了不受信任的跳转。',
      ),
      'authorization_denied' => const AccountException(
        AccountErrorCode.forbidden,
        'QQ 互联未授予登录权限。',
      ),
      'reauthentication_required' => const AccountException(
        AccountErrorCode.forbidden,
        'QQ 要求进一步验证，当前授权窗口无法继续。',
      ),
      'load_failed' => const AccountException(
        AccountErrorCode.network,
        '无法加载 QQ 互联授权页面，请检查网络后重试。',
      ),
      'invalid_arguments' => const AccountException(
        AccountErrorCode.invalidResponse,
        '无法继续当前 QQ 互联授权会话。',
      ),
      'busy' => const AccountException(
        AccountErrorCode.busy,
        'QQ 互联授权窗口正在使用，请关闭当前窗口后重试。',
      ),
      'unsupported' => qqConsentRequired,
      _ => qqConsentInvalidCallback,
    };
  }
}

final _websiteEvents = _listenToWebsiteEvents();

Stream<(AccountPlatform, bool)> _listenToWebsiteEvents() {
  final events = StreamController<(AccountPlatform, bool)>.broadcast(
    sync: true,
  );
  _nativeChannel.setMethodCallHandler((call) async {
    if (call.method != 'webClosed' && call.method != 'webInvalidated') return;
    if (call.arguments case {'provider': String name}) {
      for (final platform in AccountPlatform.values) {
        if (platform.name == name) {
          events.add((platform, call.method == 'webClosed'));
          break;
        }
      }
    }
  });
  return events.stream;
}

final class AccountController extends ChangeNotifier {
  AccountController([Directory? root])
    : this.withDependencies(
        root: root,
        qrProviders: {
          AccountPlatform.netease: NeteaseQrProvider(),
          AccountPlatform.qq: QqQrProvider(
            consent:
                Platform.isMacOS || Platform.isAndroid || Platform.isWindows
                ? const QqConsent(nativeCall: _qqConsentChannelCall)
                : null,
          ),
          AccountPlatform.kugou: KugouQrProvider(),
          AccountPlatform.soda: SodaQrProvider(root: root),
        },
      );

  AccountController.withDependencies({
    this._root,
    AccountNativeCall nativeCall = _channelCall,
    SpotifyTransport spotifyTransport = sendSpotifyRequest,
    SpotifyCallbackFactory spotifyCallback = LoopbackSpotifyCallback.bind,
    DateTime Function()? clock,
    String defaultSpotifyClientId = _defaultClientId,
    Map<AccountPlatform, QrAccountProvider> qrProviders = const {},
  }) : _nativeCall = _root == null && identical(nativeCall, _channelCall)
           ? null
           : nativeCall,
       _defaultSpotifyClientId = isSpotifyClientId(defaultSpotifyClientId)
           ? defaultSpotifyClientId
           : null,
       _clock = clock ?? DateTime.now,
       _qrProviders = Map.unmodifiable({
         for (final platform in AccountPluginManifest.builtins.keys)
           if (platform.manifest.binding == AccountBinding.qr)
             platform: ?qrProviders[platform],
       }),
       _spotify = SpotifyClient(
         spotifyTransport,
         spotifyCallback,
         clock ?? DateTime.now,
       ) {
    if (identical(_nativeCall, _channelCall)) {
      _websiteEventsSubscription = _websiteEvents.listen(_onWebsiteEvent);
    }
  }

  final Directory? _root;
  final AccountNativeCall? _nativeCall;
  final String? _defaultSpotifyClientId;
  final SpotifyClient _spotify;
  final DateTime Function() _clock;
  final Map<AccountPlatform, QrAccountProvider> _qrProviders;
  final _slots = {
    for (final platform in AccountPlatform.values) platform: _Slot(),
  };
  late final Directory? _settings = switch (_root) {
    final root? => Directory(p.join(root.path, 'accounts-v1')),
    null => null,
  };
  Future<void>? _loading;
  Future<void>? _qrStartup;
  bool _qrStarted = false;
  StreamSubscription<(AccountPlatform, bool)>? _websiteEventsSubscription;
  AccountPlatform? _websitePlatform;
  AccountWebSnapshot? _websiteSnapshot;
  bool _automaticQqLibrary = false;
  final _qqWebsitePlaylistIds = <String>{};
  (AccountOperation, _WebsiteAction)? _websiteOperation;
  AccountOperation? _qqWebsiteReadOperation;
  int _websiteRevision = 0;
  int _qqWindowGeneration = 0;
  int _streamRevision = 0;
  int _qqWebsiteStreamRevision = 0;
  bool _loaded = false;
  bool _disposed = false;

  bool get loaded => _loaded;
  List<AccountState> get states =>
      List.unmodifiable(AccountPluginManifest.builtins.keys.map(state));
  String? get spotifyClientId =>
      _slots[AccountPlatform.spotify]!.config.clientId ??
      _defaultSpotifyClientId;

  AccountState state(AccountPlatform platform) {
    final slot = _slots[platform]!;
    final enabled = slot.config.enabled && slot.accessBlocked == 0;
    final qrLoggingIn = slot.qrOperation != null && slot.qrRestore == null;
    return AccountState(
      platform: platform,
      installed: slot.config.installed,
      enabled: enabled,
      busy:
          slot.operation != null ||
          qrLoggingIn ||
          slot.maintenance != 0 ||
          _websiteBusy(platform),
      authorization: enabled
          ? qrLoggingIn && slot.authorization != AccountAuthorization.authorized
                ? AccountAuthorization.authorizing
                : slot.authorization
          : AccountAuthorization.signedOut,
      capabilities: _capabilities(platform, slot),
      profile: enabled ? slot.profile : null,
      desktop: slot.config.desktop,
    );
  }

  Future<void> load() {
    if (_disposed) return Future.value();
    _qrStartup ??= Future<void>.microtask(_startQrSessions);
    return _loading ??= _qrStartup!.then((_) => _loadDesktop());
  }

  /// Join only the in-flight verifications needed by the saved queue. A
  /// failed verification leaves that source unavailable to the caller.
  Future<void> waitForPlaybackAccounts(Set<String> names) async {
    if (_disposed || !_qrProviders.keys.any((p) => names.contains(p.name))) {
      return;
    }
    await (_qrStartup ??= Future<void>.microtask(_startQrSessions));
    await _joinQrRestores(
      _qrProviders.keys.where((p) => names.contains(p.name)),
    );
  }

  /// Wait only for account verification already started by the app. Opening
  /// Sense must never start sign-in, wait for a QR scan or wake desktop players.
  Future<void>? get pendingCatalogRestore {
    final startup = _qrStartup;
    if (!_qrStarted && startup != null) {
      return startup.then((_) => _joinQrRestores(_qrProviders.keys));
    }
    if (!_qrProviders.keys.any((p) => _slots[p]!.qrRestore != null)) {
      return null;
    }
    return _joinQrRestores(_qrProviders.keys);
  }

  Future<void> _joinQrRestores(Iterable<AccountPlatform> platforms) async {
    await Future.wait([
      for (final platform in platforms)
        if (_slots[platform]!.qrRestore case final restoring?)
          restoring.catchError((Object _) {}),
    ]);
  }

  Future<void> _startQrSessions() async {
    if (_disposed) return;
    if (_settings != null) {
      final entries = await Future.wait(
        AccountPlatform.values.map(
          (platform) async => (platform, await _readConfig(platform)),
        ),
      );
      if (_disposed) return;
      for (final (platform, config) in entries) {
        _slots[platform]!.config = config;
      }
    }
    for (final platform in _qrProviders.keys) {
      _restoreQrInBackground(platform, _slots[platform]!);
    }
    _qrStarted = true;
  }

  Future<void> _loadDesktop() async {
    if (_disposed) return;
    // A sleeping desktop player must not delay verifying unrelated QR sessions.
    await Future.wait([
      for (final platform in [AccountPlatform.apple, AccountPlatform.spotify])
        if (_slots[platform]!.config.enabled &&
            _slots[platform]!.accessBlocked == 0)
          _restore(platform, _slots[platform]!),
    ]);
    if (_disposed) return;
    _loaded = true;
    _changed();
  }

  Future<void> install(AccountPlatform platform) => _mutate(platform, (
    slot,
  ) async {
    if (slot.config.installed) return;
    await _writeConfig(platform, slot, slot.config.copyWith(installed: true));
  });

  Future<void> setEnabled(AccountPlatform platform, bool enabled) => _mutate(
    platform,
    (slot) async {
      _requireInstalled(slot);
      final changed = slot.config.enabled != enabled;
      if (!enabled) {
        try {
          if (changed) {
            await _writeConfig(
              platform,
              slot,
              slot.config.copyWith(enabled: false),
            );
          }
        } finally {
          _resetSession(platform, slot);
          await _stop(platform, slot);
        }
        return;
      }
      if (changed) {
        await _writeConfig(platform, slot, slot.config.copyWith(enabled: true));
      }
      if (slot.accessBlocked == 0 &&
          slot.operation == null &&
          (changed || slot.authorization == AccountAuthorization.unavailable)) {
        if (_qrProviders.containsKey(platform)) {
          _restoreQrInBackground(platform, slot);
        } else {
          await _restore(platform, slot);
        }
      }
    },
    blockAccess: !enabled,
  );

  Future<void> logout(AccountPlatform platform) =>
      _mutate(platform, (slot) async {
        _requireInstalled(slot);
        await _disconnect(platform, slot, slot.config.copyWith(linked: false));
        _connectionIssues.remove(platform);
      }, blockAccess: true);

  Future<void> uninstall(AccountPlatform platform) =>
      _mutate(platform, (slot) async {
        if (!slot.config.installed) return;
        await _disconnect(
          platform,
          slot,
          slot.config.copyWith(enabled: false, linked: false),
        );
        await _writeConfig(platform, slot, const _Config());
      }, blockAccess: true);

  Future<void> setSpotifyClientId(String? clientId) async {
    final value = clientId?.trim();
    final override = value == '' ? null : value;
    if (override != null && !isSpotifyClientId(override)) {
      throw const AccountException(
        AccountErrorCode.invalidInput,
        '请输入 Spotify 开发者后台中公开的 32 位 Client ID',
      );
    }
    const platform = AccountPlatform.spotify;
    await _mutate(platform, (slot) async {
      if (slot.config.clientId == override) return;
      final changesClient =
          spotifyClientId != (override ?? _defaultSpotifyClientId);
      final config = slot.config.withClientId(
        override,
        clearLink: changesClient,
      );
      if (changesClient && slot.config.linked) {
        await _disconnect(platform, slot, config);
      } else {
        await _writeConfig(platform, slot, config);
      }
    }, blockAccess: true);
  }

  Future<void> login(AccountPlatform platform) =>
      _qrProviders.containsKey(platform)
      ? startQrLogin(platform)
      : _loginNative(platform);

  Future<void> _loginNative(AccountPlatform platform) => _run(platform, (
    slot,
    operation,
  ) async {
    if (slot.config.desktop || !_capabilities(platform, slot).canAuthorize) {
      throw const AccountException(
        AccountErrorCode.unsupported,
        '此平台当前无法进行账号授权',
      );
    }
    if (slot.authorization == AccountAuthorization.authorized) return;
    slot.authorization = AccountAuthorization.authorizing;
    slot.loggingIn = true;
    _changed();
    operation.check();
    if (platform == AccountPlatform.apple) {
      final status = await _appleStatus('appleAuthorize', operation);
      if (status == AccountAuthorization.authorized) {
        await _serialize(slot, () async {
          operation.check();
          await _writeConfig(
            platform,
            slot,
            slot.config.copyWith(linked: true),
          );
        });
      }
      operation.check();
      if (status == AccountAuthorization.authorized) _forgetWebsite(platform);
      slot.authorization = status;
      return;
    }

    final SpotifyGrant grant;
    try {
      grant = await _spotify.authorize(
        spotifyClientId!,
        operation,
        (url) => _openSpotifyExternal(url),
      );
    } on IOException {
      throw const AccountException(
        AccountErrorCode.network,
        '无法监听本机 Spotify 登录回调',
      );
    }
    final profile = spotifyProfile(await _spotify.api(grant, operation, '/me'));
    await _saveSpotifyGrant(slot, operation, grant, link: true);
    operation.check();
    slot.profile = profile;
    slot.authorization = AccountAuthorization.authorized;
  });

  void cancelLogin(AccountPlatform platform) {
    final slot = _slots[platform]!;
    slot.qrStartGeneration++;
    if (slot.qrView != null) {
      slot.qrView = null;
      if (slot.qrRestore == null) _cancelQrOperation(slot);
      _changed();
    }
    if (platform == AccountPlatform.spotify && slot.loggingIn) {
      slot.operation?.cancel();
    }
  }

  Map<String, String> qrMethods(AccountPlatform platform) {
    final provider = _qrProviders[platform];
    if (_nativeCall == null || provider == null) return const {};
    return Map.unmodifiable(provider.methods);
  }

  QrLoginView? qrLogin(AccountPlatform platform) => _slots[platform]!.qrView;

  /// Advances the next status check for the current challenge when allowed.
  void requestQrCheck(AccountPlatform platform) =>
      _slots[platform]!.qrCheck?.call();

  /// Opens the verification window only in response to an explicit request.
  void requestQrVerification(AccountPlatform platform) =>
      _slots[platform]!.qrVerification?.call();

  Future<void> startQrLogin(
    AccountPlatform platform, {
    String? method,
    Future<void>? Function()? scannerHandoff,
  }) async {
    final slot = _slots[platform]!;
    final generation = ++slot.qrStartGeneration;
    if (!_loaded) await load();
    if (generation != slot.qrStartGeneration) return;
    _checkAlive();
    if (!slot.config.enabled || slot.accessBlocked != 0) throw _inactive;
    if (slot.operation != null || slot.maintenance != 0) throw _busy;
    final methods = qrMethods(platform);
    if (methods.isEmpty) throw _qrUnsupported;
    final provider = _qrProviders[platform]!;
    final selected = method ?? methods.keys.first;

    _cancelQrOperation(slot);
    final operation = slot.qrOperation = AccountOperation();
    int? receivedPolls;
    var expired = false;
    try {
      slot.qrView = QrLoginView(phase: QrPhase.preparing, method: selected);
      if (methods.containsKey(selected)) _cancelQqWindow();
      const netease = AccountPlatform.netease;
      if (platform != netease &&
          methods.containsKey(selected) &&
          _slots[netease]!.qrView?.needsVerification == true) {
        cancelLogin(netease);
        operation.check();
      }
      _changed();
      if (!methods.containsKey(selected)) {
        throw const AccountException(
          AccountErrorCode.invalidInput,
          '此平台不支持该扫码方式',
        );
      }
      final challenge = await _qrRequest(
        operation,
        () => provider.start(selected, operation),
        timeout: _qrRequestLimit,
      );
      operation.check();
      if (challenge.data?.trim().isNotEmpty != true &&
          challenge.image?.isNotEmpty != true) {
        throw invalidAccountResponse;
      }
      operation.qrStage = QrStage.waiting;
      final (poll, pollCount) = await _pollQrLogin(
        platform,
        slot,
        provider,
        selected,
        challenge,
        operation,
        scannerHandoff,
      );
      operation.check();
      receivedPolls = pollCount;
      switch (poll.phase) {
        case QrPhase.cancelled:
          slot.qrView = QrLoginView(
            phase: QrPhase.cancelled,
            method: selected,
            message: poll.message ?? '登录已取消',
            pollCount: pollCount,
          );
          return;
        case QrPhase.expired:
          expired = true;
          throw AccountException(
            AccountErrorCode.timeout,
            poll.message ?? _qrExpired.message,
          );
        case QrPhase.failed:
          throw AccountException(
            AccountErrorCode.unauthorized,
            poll.message ?? '平台未确认扫码登录，请重试',
          );
        case QrPhase.confirmed:
          break;
        default:
          throw invalidAccountResponse;
      }
      final credential = poll.credential;
      if (credential == null || credential.trim().isEmpty) {
        throw _qrVerificationError(invalidAccountResponse);
      }
      if (slot.qrView?.phase != QrPhase.verifying) {
        slot.qrView = QrLoginView(
          phase: QrPhase.verifying,
          method: selected,
          pollCount: pollCount,
        );
        _changed();
      }
      operation.qrStage = QrStage.profile;
      final profile =
          poll.verifiedProfile ??
          await _readQrProfile(provider, credential, operation);
      if (profile.id.trim().isEmpty || profile.name.trim().isEmpty) {
        throw _qrVerificationError(invalidAccountResponse);
      }
      operation.check();
      operation.qrStage = QrStage.save;
      slot.qrView = QrLoginView(
        phase: QrPhase.verifying,
        method: selected,
        message: '正在保存登录凭据到 $credentialStoreZh',
        pollCount: pollCount,
      );
      _changed();
      try {
        await _qrRequest(
          operation,
          () => _saveQrLogin(
            platform,
            slot,
            operation,
            selected,
            credential,
            profile,
            pollCount,
          ),
          timeout: _qrSaveLimit,
        );
      } catch (cause) {
        final error = _qrError(cause);
        if (error.code == AccountErrorCode.cancelled) rethrow;
        throw AccountException(
          error.code,
          error.code == AccountErrorCode.timeout
              ? '保存登录凭据到 $credentialStoreZh超时，请重试'
              : '无法将登录凭据保存到 $credentialStoreZh，请重试',
        );
      }
    } catch (cause) {
      if (slot.qrOperation != operation) return;
      final error = _qrError(cause);
      if (error.code != AccountErrorCode.cancelled) {
        diagnosticLog.record(
          DiagnosticEvent.accountQrFailed,
          source: platform,
          stage: operation.qrStage,
          status: operation.providerError,
          result: error.code,
        );
      }
      slot.qrView = QrLoginView(
        phase: switch (error) {
          _
              when expired ||
                  identical(error, _qrExpired) ||
                  identical(error, _qrCheckExpired) ||
                  identical(error, _neteaseQrVerificationExpired) ||
                  identical(error, _qrConfirmationExpired) =>
            QrPhase.expired,
          AccountException(code: AccountErrorCode.cancelled) =>
            QrPhase.cancelled,
          _ => QrPhase.failed,
        },
        method: selected,
        message: _qrFailureDetail(platform, operation.qrStage, error),
        pollCount: receivedPolls ?? slot.qrView?.pollCount ?? 0,
      );
      throw error;
    } finally {
      if (slot.qrOperation == operation) {
        _cancelQrOperation(slot);
        _changed();
      }
    }
  }

  Future<(QrPoll, int)> _pollQrLogin(
    AccountPlatform platform,
    _Slot slot,
    QrAccountProvider provider,
    String method,
    QrChallenge challenge,
    AccountOperation operation,
    Future<void>? Function()? scannerHandoff,
  ) async {
    if (challenge.ttl <= Duration.zero) throw _qrExpired;
    final ttl = challenge.ttl < _qrMaxTtl ? challenge.ttl : _qrMaxTtl;
    final interval = challenge.interval > Duration.zero
        ? challenge.interval
        : const Duration(seconds: 2);
    late DateTime deadline;
    Timer? expiry;
    var delay = interval;
    var failures = 0;
    var pollCount = 0;
    var checking = false;
    var verifying = false;
    var qrCodeHidden = false;
    var needsVerification = false;
    var verificationOpen = false;
    var hasRetryAfter = false;
    var manualCheck = false;
    var phase = const QrPoll(QrPhase.waiting);
    DateTime? lastCheck;

    AccountException deadlineError() {
      if (verifying) return _qrTimeout;
      if (needsVerification) return _neteaseQrVerificationExpired;
      if (phase.awaitingSession) {
        return const AccountException(
          AccountErrorCode.timeout,
          '手机已确认，等待平台签发登录会话超时，请重新扫码',
        );
      }
      if (phase.phase == QrPhase.scanned) return _qrConfirmationExpired;
      return checking ? _qrCheckExpired : _qrExpired;
    }

    void setDeadline(DateTime at) {
      expiry?.cancel();
      deadline = at;
      expiry = Timer(
        at.difference(_clock()),
        () => operation.cancel(deadlineError()),
      );
    }

    void checkDeadline() {
      if (!_clock().isBefore(deadline)) operation.cancel(deadlineError());
      operation.check();
    }

    void publishStatus() {
      if (phase.phase == QrPhase.scanned) {
        operation.qrStage = phase.awaitingSession
            ? QrStage.pendingSession
            : QrStage.scanned;
      }
      final previous = slot.qrView;
      final view = slot.qrView = QrLoginView(
        phase: phase.phase,
        method: method,
        data: qrCodeHidden ? null : challenge.data,
        image: qrCodeHidden ? null : challenge.image,
        expiresAt: deadline,
        message: switch ((needsVerification, checking)) {
          (true, true) => '正在向网易云音乐提交安全验证结果',
          (true, false) => '网易云音乐要求安全验证（8821），请完成验证后继续登录',
          _ => phase.message,
        },
        pollCount: pollCount,
        checking: checking,
        retrying: failures != 0,
        needsVerification: needsVerification,
        verificationOpen: verificationOpen,
        awaitingSession: phase.awaitingSession,
        manualCheck: manualCheck,
      );
      // Ordinary status probes stay invisible. The current snapshot is still
      // available synchronously, including for a manual check joining a probe.
      if (previous?.phase != view.phase ||
          previous?.awaitingSession != view.awaitingSession ||
          previous?.retrying != view.retrying ||
          previous?.needsVerification != needsVerification ||
          needsVerification ||
          manualCheck ||
          previous?.manualCheck == true) {
        _changed();
      }
    }

    Future<String> requestVerification() async {
      checkDeadline();
      phase = const QrPoll(QrPhase.scanned);
      qrCodeHidden = true;
      needsVerification = true;
      checking = false;
      failures = 0;
      pollCount++;
      while (true) {
        final clicked = Completer<void>();
        slot.qrVerification = () {
          slot.qrVerification = null;
          clicked.complete();
        };
        publishStatus();
        await operation.wait(clicked.future);
        checkDeadline();
        verificationOpen = true;
        publishStatus();
        checkDeadline();
        final result = await _openNeteaseVerification(operation);
        checkDeadline();
        verificationOpen = false;
        if (result == null) continue;
        checking = true;
        publishStatus();
        checkDeadline();
        return result;
      }
    }

    final removeVerification =
        platform == AccountPlatform.netease && provider is NeteaseQrProvider
        ? listenForNeteaseQrVerification(operation, requestVerification)
        : null;
    final removeVerifying = listenForQrVerifying(operation, () {
      if (!checking || verifying) return;
      checkDeadline();
      verifying = true;
      slot.qrCheck = null;
      setDeadline(_clock().add(_qrExchangeLimit));
      slot.qrView = QrLoginView(
        phase: QrPhase.verifying,
        method: method,
        pollCount: ++pollCount,
      );
      _changed();
    });
    final removeQqConsent = platform == AccountPlatform.qq && method == 'qq'
        ? listenForQqConsent(operation, (active) {
            if (!verifying) return;
            checkDeadline();
            final wait = active
                ? qqConsentReplyLimit + const Duration(seconds: 5)
                : _qrExchangeLimit;
            setDeadline(_clock().add(wait));
            slot.qrView = QrLoginView(
              phase: QrPhase.verifying,
              method: method,
              message: active
                  ? '请在 QQ 互联窗口完成本次扫码授权，完成后会自动继续核验。'
                  : '正在核验 QQ 音乐账号',
              pollCount: pollCount,
            );
            _changed();
          })
        : null;
    try {
      setDeadline(_clock().add(ttl));
      while (true) {
        checking = false;
        checkDeadline();
        manualCheck = false;
        final ready = Completer<void>();
        void wake() {
          if (!ready.isCompleted) ready.complete();
        }

        final timer = Timer(delay, wake);
        Timer? manualTimer;
        if (!hasRetryAfter) {
          slot.qrCheck = () {
            slot.qrCheck = null;
            manualCheck = true;
            final cooldown = lastCheck
                ?.add(_qrManualCheckInterval)
                .difference(_clock());
            if (cooldown != null && cooldown > Duration.zero) {
              manualTimer = Timer(cooldown, wake);
            } else {
              wake();
            }
          };
        }
        try {
          publishStatus();
          await operation.wait(ready.future);
          // A scanner on the same phone may leave this app without network
          // access. Do not spend retry attempts on background polls. Preserve
          // the original deadline and the server's minimum delay. Already
          // scanned challenges still finish their confirmation exchange.
          if (phase.phase == QrPhase.waiting) {
            final handoff = scannerHandoff?.call();
            if (handoff != null) await operation.wait(handoff);
          }
        } finally {
          if (slot.qrOperation == operation) slot.qrCheck = null;
          timer.cancel();
          manualTimer?.cancel();
        }
        checkDeadline();
        lastCheck = _clock();
        checking = true;
        if (!manualCheck && !needsVerification) {
          slot.qrCheck = () {
            slot.qrCheck = null;
            if (verifying || needsVerification) return;
            manualCheck = true;
            publishStatus();
          };
        }
        publishStatus();
        final QrPoll result;
        try {
          checkDeadline();
          // WeChat can hold a status request beyond the standard request limit.
          result = await _qrRequest(
            operation,
            () => provider.poll(challenge, operation),
          );
          checkDeadline();
        } catch (cause) {
          if (verifying) throw _qrVerificationError(_qrError(cause));
          checkDeadline();
          needsVerification = false;
          final error = _qrError(cause);
          final retryable = switch (error.code) {
            AccountErrorCode.network || AccountErrorCode.timeout => true,
            AccountErrorCode.rateLimited => error.retryAfter != null,
            _ => false,
          };
          if (!retryable || ++failures > 2) throw error;
          hasRetryAfter = error.retryAfter != null;
          delay = switch (error.retryAfter) {
            final retry? when retry > interval => retry,
            _ => interval,
          };
          continue;
        } finally {
          if (slot.qrOperation == operation) slot.qrCheck = null;
        }
        needsVerification = false;
        if (verifying) {
          return switch (result.phase) {
            QrPhase.confirmed || QrPhase.cancelled => (result, pollCount),
            QrPhase.expired => throw _qrVerificationError(_qrExpired),
            QrPhase.failed => throw _qrVerificationError(
              AccountException(
                AccountErrorCode.unauthorized,
                result.message ?? '平台未确认扫码登录，请重试',
              ),
            ),
            _ => throw _qrVerificationError(invalidAccountResponse),
          };
        }
        failures = 0;
        hasRetryAfter = false;
        delay = interval;
        pollCount++;
        switch (result.phase) {
          case QrPhase.waiting:
            if (phase.phase == QrPhase.waiting) phase = result;
            break;
          case QrPhase.scanned:
            if (phase.phase == QrPhase.waiting) {
              final confirmationDeadline = _clock().add(_qrConfirmationLimit);
              if (confirmationDeadline.isBefore(deadline)) {
                setDeadline(confirmationDeadline);
              }
            }
            if (phase.phase != QrPhase.scanned || result.message != null) {
              phase = result;
            }
            break;
          case QrPhase.confirmed:
          case QrPhase.cancelled:
          case QrPhase.expired:
          case QrPhase.failed:
            return (result, pollCount);
          default:
            throw invalidAccountResponse;
        }
      }
    } finally {
      expiry?.cancel();
      removeQqConsent?.call();
      removeVerifying();
      removeVerification?.call();
    }
  }

  Future<String?> _openNeteaseVerification(AccountOperation operation) async {
    final arguments = {'provider': 'netease', 'attempt': _newNativeAttempt()};
    final removeCancel = operation.onCancel(() {
      unawaited(
        _invokeNative(
          'neteaseVerifyCancel',
          arguments,
        ).then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
    });
    final Object? result;
    try {
      result = await operation.wait(
        _invokeNative('neteaseVerify', arguments, waitForCompletion: true),
      );
    } catch (error) {
      operation.check();
      if (error is AccountException &&
          error.code == AccountErrorCode.webRuntime) {
        rethrow;
      }
      throw const AccountException(
        AccountErrorCode.forbidden,
        '网易云音乐扫码安全验证（8821）当前不可用，请前往网易云音乐官网登录',
      );
    } finally {
      removeCancel();
    }
    if (result == null) return null;
    if (result is String &&
        result.length <= 4096 &&
        result.trim().isNotEmpty &&
        !_neteaseVerificationControls.hasMatch(result)) {
      return result;
    }
    throw const AccountException(
      AccountErrorCode.forbidden,
      '网易云音乐扫码安全验证（8821）未返回有效结果，请前往网易云音乐官网登录',
    );
  }

  Future<AccountProfile> _readQrProfile(
    QrAccountProvider provider,
    String credential,
    AccountOperation operation,
  ) async {
    try {
      final profile = await _qrRequest(
        operation,
        () => provider.profile(credential, operation),
        timeout: _qrRequestLimit,
      );
      if (profile.id.trim().isEmpty || profile.name.trim().isEmpty) {
        throw invalidAccountResponse;
      }
      return profile;
    } catch (cause) {
      throw _qrVerificationError(_qrError(cause));
    }
  }

  Future<void> _saveQrLogin(
    AccountPlatform platform,
    _Slot slot,
    AccountOperation operation,
    String method,
    String credential,
    AccountProfile profile,
    int pollCount,
  ) => _serialize(slot, () async {
    operation.check();
    final originalConfig = slot.config;
    final previous = originalConfig.linked
        ? await operation.wait(_invoke(platform, 'secretRead'))
        : null;
    if (previous != null && previous is! String) throw invalidAccountResponse;
    operation.check();

    // Keep native changes ordered beyond the UI deadline so a late write can
    // be rolled back before the next login or logout changes the stored value.
    Future<void> changeSecret(String method, [String? value]) async {
      await _invokeNative(method, {
        'provider': platform.name,
        'value': ?value,
      }, waitForCompletion: true);
    }

    var linking = false;
    try {
      await changeSecret('secretWrite', credential);
      operation.check();
      if (!originalConfig.linked) {
        linking = true;
        await _writeConfig(
          platform,
          slot,
          originalConfig.copyWith(linked: true),
        );
      }
      operation.check();
    } catch (_) {
      // The native write cannot be cancelled. Roll back before queued writes run.
      try {
        if (linking) await _writeConfig(platform, slot, originalConfig);
      } finally {
        if (previous case final String value) {
          await changeSecret('secretWrite', value);
        } else {
          await changeSecret('secretDelete');
        }
      }
      rethrow;
    }
    _authorizeQr(platform, slot, credential, profile, replaceSession: true);
    slot.qrView = QrLoginView(
      phase: QrPhase.confirmed,
      method: method,
      pollCount: pollCount,
    );
    slot.qrOperation = null;
    _changed();
  });

  Future<void> recheckQrLogin(AccountPlatform platform) async {
    await load();
    _checkAlive();
    final slot = _slots[platform]!;
    if (!slot.config.enabled || slot.accessBlocked != 0) throw _inactive;
    final provider = _qrProviders[platform];
    if (provider == null || _nativeCall == null) throw _qrUnsupported;
    if (slot.qrRestore case final restore?) return restore;
    if (slot.qrOperation != null ||
        slot.operation != null ||
        slot.maintenance != 0) {
      throw _busy;
    }
    if (slot.config.linked) await _restoreQr(platform, slot, provider);
  }

  void _restoreQrInBackground(AccountPlatform platform, _Slot slot) {
    final provider = _qrProviders[platform];
    if (provider == null ||
        _nativeCall == null ||
        !slot.config.enabled ||
        !slot.config.linked ||
        slot.accessBlocked != 0 ||
        slot.qrOperation != null ||
        slot.operation != null) {
      return;
    }
    unawaited(
      _restoreQr(
        platform,
        slot,
        provider,
      ).then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  Future<void> _restoreQr(
    AccountPlatform platform,
    _Slot slot,
    QrAccountProvider provider,
  ) {
    final operation = slot.qrOperation = AccountOperation();
    operation.qrStage = QrStage.restore;
    return slot.qrRestore = Future<void>.microtask(() async {
      try {
        final value = await _qrRequest(
          operation,
          () => _invoke(platform, 'secretRead'),
        );
        operation.check();
        if (value == null || value is String && value.trim().isEmpty) {
          await _invalidateQr(platform, slot, operation);
          return;
        }
        if (value is! String) throw invalidAccountResponse;
        operation.qrStage = QrStage.profile;
        final profile = await _readQrProfile(provider, value, operation);
        operation.check();
        operation.qrStage = QrStage.renew;
        final latest = await _storeQrRenewal(
          platform,
          slot,
          operation,
          value,
          profile.id,
          restoring: true,
        );
        operation.check();
        _authorizeQr(platform, slot, latest, profile);
      } catch (cause) {
        if (slot.qrOperation != operation) throw accountCancelled;
        final error = _qrError(cause);
        if (error.code != AccountErrorCode.cancelled) {
          diagnosticLog.record(
            DiagnosticEvent.accountQrFailed,
            source: platform,
            stage: operation.qrStage,
            result: error.code,
          );
        }
        if (error.code == AccountErrorCode.unauthorized) {
          await _invalidateQr(platform, slot, operation);
        } else {
          if (error.code != AccountErrorCode.cancelled) {
            _connectionIssues[platform] = error.code;
          }
          _resetSession(platform, slot);
          slot.authorization = AccountAuthorization.unavailable;
        }
        throw error;
      } finally {
        if (slot.qrOperation == operation) {
          _cancelQrOperation(slot);
          _changed();
        }
      }
    });
  }

  void _authorizeQr(
    AccountPlatform platform,
    _Slot slot,
    String credential,
    AccountProfile profile, {
    bool replaceSession = false,
  }) {
    if (replaceSession ||
        slot.qrCredential != credential ||
        slot.profile?.id != profile.id) {
      _clearQrLibraryCache(platform);
      slot.streamRevision = ++_streamRevision;
    }
    _connectionIssues.remove(platform);
    slot.qrCredential = credential;
    slot.profile = profile;
    slot.authorization = AccountAuthorization.authorized;
  }

  final _connectionIssues = <AccountPlatform, AccountErrorCode>{};
  Map<AccountPlatform, AccountErrorCode> get connectionIssues =>
      Map.unmodifiable(_connectionIssues);

  Future<void> _invalidateQr(
    AccountPlatform platform,
    _Slot slot,
    AccountOperation operation,
  ) => _serialize(slot, () async {
    operation.check();
    _connectionIssues[platform] = AccountErrorCode.unauthorized;
    _resetSession(platform, slot);
    await _writeConfig(platform, slot, slot.config.copyWith(linked: false));
    await _invoke(platform, 'secretDelete');
  });

  void _cancelQrOperation(_Slot slot) {
    final operation = slot.qrOperation;
    slot.qrOperation = null;
    slot.qrRestore = null;
    slot.qrCheck = null;
    slot.qrVerification = null;
    operation?.cancel();
  }

  Future<void> openWebsite(AccountPlatform platform) =>
      _runWebsite(platform, _WebsiteAction.open);

  Future<void> openSodaClient() =>
      _run(AccountPlatform.soda, (slot, operation) async {
        _requireInstalled(slot);
        await operation.wait(_invokeNative('openSodaClient', const {}));
      }, allowQrRestore: true);

  AccountWebSnapshot? webSnapshot(AccountPlatform platform) =>
      platform == _websitePlatform ? _websiteSnapshot : null;

  bool get hasAutomaticQqLibrary =>
      _automaticQqLibrary && _signedInQqWebsite != null;

  AccountWebSnapshot? get _signedInQqWebsite {
    const platform = AccountPlatform.qq;
    final slot = _slots[platform]!;
    final snapshot = webSnapshot(platform);
    return !_disposed &&
            _nativeCall != null &&
            _qrProviders[platform] is QqQrProvider &&
            slot.config.installed &&
            slot.config.enabled &&
            slot.accessBlocked == 0 &&
            snapshot?.state == 'signedIn'
        ? snapshot
        : null;
  }

  AccountWebSnapshot? get qqRecommendationsWebsite {
    final slot = _slots[AccountPlatform.qq]!;
    return slot.authorization == AccountAuthorization.signedOut &&
            slot.qrCredential == null
        ? _signedInQqWebsite
        : null;
  }

  Future<void> syncWebsite(AccountPlatform platform) =>
      _runWebsite(platform, _WebsiteAction.sync);

  Future<void> navigateWebsite(AccountPlatform platform, String destination) =>
      _runWebsite(platform, _WebsiteAction.navigate, destination: destination);

  Future<void> signInQqWindow() => _runWebsite(
    AccountPlatform.qq,
    _WebsiteAction.qqSignIn,
    qqWindowGeneration: ++_qqWindowGeneration,
  );

  void cancelQqWindow() {
    if (_cancelQqWindow()) _changed();
  }

  bool _cancelQqWindow() {
    _qqWindowGeneration++;
    if (_websiteOperation?.$2 != _WebsiteAction.qqSignIn) return false;
    _forgetWebsite(AccountPlatform.qq);
    return true;
  }

  Future<void> _runWebsite(
    AccountPlatform platform,
    _WebsiteAction action, {
    String? destination,
    int? qqWindowGeneration,
  }) async {
    await load();
    _checkAlive();
    if (qqWindowGeneration != null &&
        qqWindowGeneration != _qqWindowGeneration) {
      throw accountCancelled;
    }
    final slot = _slots[platform]!;
    if (!slot.config.installed ||
        !slot.config.enabled ||
        slot.accessBlocked != 0) {
      throw _inactive;
    }
    if (!_capabilities(platform, slot).canOpenWebsite) {
      throw const AccountException(
        AccountErrorCode.unsupported,
        '此平台没有可打开的站内官网窗口',
      );
    }
    if ((slot.operation != null && slot.operation != _qqWebsiteReadOperation) ||
        slot.maintenance != 0 ||
        (_websiteBusy(platform) &&
            _websiteOperation?.$2 != _WebsiteAction.sync &&
            !(action == _WebsiteAction.qqSignIn &&
                _websiteOperation?.$2 == _WebsiteAction.qqSignIn))) {
      throw _busy;
    }
    if (action != _WebsiteAction.open) {
      if (platform == AccountPlatform.apple &&
          slot.authorization == AccountAuthorization.authorized) {
        throw const AccountException(
          AccountErrorCode.unsupported,
          'Apple Music 已连接，请使用 MusicKit 曲库',
        );
      }
      if (action == _WebsiteAction.sync && !slot.webOpened) throw websiteClosed;
    }
    if (action == _WebsiteAction.navigate &&
        destination != 'login' &&
        destination != 'library') {
      final current = webSnapshot(platform);
      if (current == null ||
          (!current.playlists.any((item) => item.id == destination) &&
              !current.tracks.any((item) => item.id == destination))) {
        throw invalidWebsiteDestination;
      }
    }

    if (_websitePlatform case final previous?) _forgetWebsite(previous);
    final operation = AccountOperation();
    _websitePlatform = platform;
    _websiteOperation = (operation, action);
    if (action == _WebsiteAction.qqSignIn) {
      slot.qrStartGeneration++;
      if (slot.qrOperation != null && slot.qrRestore == null) {
        slot.qrView = null;
        _cancelQrOperation(slot);
      }
    }
    if (action == _WebsiteAction.sync) {
      _websiteSnapshot = AccountWebSnapshot(
        state: 'loading',
        name: '',
        message: '正在同步官网会话',
        playlists: const [],
        tracks: const [],
      );
    }
    try {
      _changed();
      operation.check();
      if (action != _WebsiteAction.sync) slot.webOpened = true;
      if (action == _WebsiteAction.qqSignIn) {
        final snapshot = await _waitForQqWindow(operation);
        operation.check();
        _websiteSnapshot = snapshot;
        _automaticQqLibrary = true;
        _qqWebsitePlaylistIds.addAll(snapshot.playlists.map((item) => item.id));
        _qqWebsiteStreamRevision = ++_streamRevision;
      } else {
        final response = await _requestWebsite(
          platform,
          operation,
          action,
          destination: destination,
        );
        operation.check();
        if (action == _WebsiteAction.sync) {
          _websiteSnapshot = readWebsiteSnapshot(platform, response);
        }
      }
    } catch (error) {
      operation.check();
      _websiteSnapshot = null;
      if (error is AccountException &&
          error.code == AccountErrorCode.webClosed) {
        slot.webOpened = false;
      }
      rethrow;
    } finally {
      if (_websiteOperation?.$1 == operation) {
        _websiteOperation = null;
        _changed();
      }
    }
  }

  Future<Object?> _requestWebsite(
    AccountPlatform platform,
    AccountOperation operation,
    _WebsiteAction action, {
    String? destination,
  }) => operation.wait(
    _invoke(platform, action.method, {'destination': ?destination}),
  );

  Future<AccountWebSnapshot> _waitForQqWindow(
    AccountOperation operation,
  ) async {
    const platform = AccountPlatform.qq;
    final arguments = {
      'provider': platform.name,
      'attempt': _newNativeAttempt(),
    };
    final removeCancel = operation.onCancel(() {
      unawaited(
        _invokeNative(
          'qqWebSignInCancel',
          arguments,
        ).then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
    });
    final deadline = Timer(
      _qqWindowLimit,
      () => operation.cancel(_qqWindowExpired),
    );
    try {
      final Object? response;
      try {
        response = await operation.wait(
          _invokeNative(
            _WebsiteAction.qqSignIn.method,
            arguments,
            waitForCompletion: true,
            allowMissingMethod: true,
          ),
        );
      } on MissingPluginException {
        operation.check();
        return await _waitForLegacyQqWindow(operation);
      }
      operation.check();
      final snapshot = readWebsiteSnapshot(platform, response);
      if (snapshot.state != 'signedIn') throw invalidWebsiteResponse;
      return snapshot;
    } on AccountException catch (error) {
      if (error.code == AccountErrorCode.timeout) operation.cancel(error);
      rethrow;
    } finally {
      deadline.cancel();
      removeCancel();
    }
  }

  Future<AccountWebSnapshot> _waitForLegacyQqWindow(
    AccountOperation operation,
  ) async {
    const platform = AccountPlatform.qq;
    await _requestWebsite(
      platform,
      operation,
      _WebsiteAction.navigate,
      destination: 'login',
    );
    while (true) {
      operation.check();
      final revision = _websiteRevision;
      try {
        final response = await _requestWebsite(
          platform,
          operation,
          _WebsiteAction.sync,
        );
        operation.check();
        if (revision == _websiteRevision) {
          final snapshot = readWebsiteSnapshot(platform, response);
          if (snapshot.state == 'signedIn') return snapshot;
        }
      } on AccountException catch (error) {
        operation.check();
        // The legacy reader can lose its page while the official login redirects.
        if (error.code != AccountErrorCode.cancelled &&
            error.code != AccountErrorCode.timeout) {
          rethrow;
        }
      }
      final nextRead = Completer<void>();
      final delay = Timer(_qqWindowPollInterval, nextRead.complete);
      try {
        await operation.wait(nextRead.future);
      } finally {
        delay.cancel();
      }
    }
  }

  bool _websiteBusy(AccountPlatform platform) =>
      _websitePlatform == platform && _websiteOperation != null;

  void _forgetWebsite(
    AccountPlatform platform, {
    bool pageOnly = false,
    AccountException reason = accountCancelled,
  }) {
    if (_websitePlatform != platform) return;
    if (platform == AccountPlatform.qq) {
      if (_automaticQqLibrary) _qqWebsiteStreamRevision = ++_streamRevision;
      _automaticQqLibrary = false;
      _qqWebsitePlaylistIds.clear();
      _qqWebsiteReadOperation?.cancel(reason);
      final provider = _qrProviders[platform];
      if (provider is QqQrProvider &&
          _websiteSnapshot?.state == 'signedIn' &&
          _slots[platform]!.authorization != AccountAuthorization.authorized) {
        provider.clearLibraryCache();
      }
    }
    _websiteRevision++;
    _websiteSnapshot = null;
    if (!pageOnly || _websiteOperation?.$2 == _WebsiteAction.sync) {
      _websiteOperation?.$1.cancel(reason);
      _websiteOperation = null;
    }
  }

  void _onWebsiteEvent((AccountPlatform, bool) event) {
    final (platform, closed) = event;
    if (closed) {
      _slots[platform]!.webOpened = false;
      if (platform == AccountPlatform.qq) _qqWindowGeneration++;
    }
    if (_websitePlatform != platform) return;
    _forgetWebsite(
      platform,
      pageOnly: !closed,
      reason: closed ? websiteClosed : accountCancelled,
    );
    _changed();
  }

  Future<void> openSpotifyDashboard() async {
    _checkAlive();
    await _openSpotifyExternal(
      Uri.https('developer.spotify.com', '/dashboard'),
    );
  }

  Future<void> openSpotifyAccessSettings() async {
    _checkAlive();
    await _openSpotifyExternal(Uri.https('www.spotify.com', '/account/apps/'));
  }

  Future<AccountProfile> readSpotifyProfile() => _run(AccountPlatform.spotify, (
    slot,
    operation,
  ) async {
    const platform = AccountPlatform.spotify;
    _requireAuthorized(platform, slot);
    if (slot.config.desktop) throw _desktopCloudUnavailable;
    final profile = spotifyProfile(await _spotifyApi(slot, operation, '/me'));
    operation.check();
    slot.profile = profile;
    return profile;
  });

  Future<AccountPage> playlists(
    AccountPlatform platform, {
    int offset = 0,
    int limit = 20,
  }) => _page(platform, _PageKind.playlists, offset, limit);

  Future<AccountPage> tracks(
    AccountPlatform platform,
    String playlistId, {
    int offset = 0,
    int limit = 20,
    bool fromRecommendations = false,
  }) => _page(
    platform,
    _PageKind.tracks,
    offset,
    limit,
    id: playlistId,
    fromRecommendations: fromRecommendations,
  );

  Future<AccountPage> qqWebsitePlaylistTracks(
    String url, {
    int offset = 0,
    int limit = 20,
  }) => qqLibraryPage('tracks', offset: offset, limit: limit, playlistId: url);

  Future<AccountPage> qqLibraryPage(
    String section, {
    int offset = 0,
    int limit = 20,
    String? playlistId,
  }) => _run(AccountPlatform.qq, (_, operation) async {
    if (!hasAutomaticQqLibrary) throw websiteClosed;
    _checkPage(offset, limit, 100);
    if (!const {
          'favorites',
          'playlists',
          'tracks',
          'daily',
        }.contains(section) ||
        (section == 'tracks') != (playlistId != null)) {
      throw const AccountException(AccountErrorCode.invalidInput, 'QQ 曲库分类无效');
    }
    if (playlistId != null && !_qqWebsitePlaylistIds.contains(playlistId)) {
      throw invalidWebsiteDestination;
    }
    return _readQqWebsite(operation, () async {
      final AccountPage page;
      try {
        final response = await operation.wait(
          _invoke(AccountPlatform.qq, 'qqLibraryPage', {
            'section': section,
            'offset': offset,
            'limit': limit,
            'playlistId': ?playlistId,
          }),
        );
        page = readQqLibraryPage(response, section, offset, limit);
      } on AccountException catch (error) {
        operation.check();
        if (error.code == AccountErrorCode.unsupported && playlistId != null) {
          if (qqWebsitePlaylistId(playlistId) case final id?) {
            final provider = _qrProviders[AccountPlatform.qq]! as QqQrProvider;
            return provider.publicPlaylistTracks(id, offset, limit, operation);
          }
        }
        rethrow;
      }
      operation.check();
      if (section == 'playlists') {
        _qqWebsitePlaylistIds.addAll(page.items.map((item) => item.id));
      }
      return page;
    }, timeout: _qqWebsiteRequestLimit);
  });

  Future<T> _readQqWebsite<T>(
    AccountOperation operation,
    Future<T> Function() read, {
    Duration timeout = _qrRequestLimit,
  }) async {
    final snapshot = _websiteSnapshot;
    _qqWebsiteReadOperation = operation;
    try {
      return await _qrRequest(operation, read, timeout: timeout);
    } catch (cause) {
      final error = _qrError(cause);
      final closed = error.code == AccountErrorCode.webClosed;
      if ((closed || identical(error, _qqWebsiteChanged)) &&
          identical(snapshot, _websiteSnapshot)) {
        if (closed) _slots[AccountPlatform.qq]!.webOpened = false;
        _forgetWebsite(AccountPlatform.qq, reason: error);
      }
      throw error;
    }
  }

  bool supportsTrackSearch(AccountPlatform platform, {bool web = false}) {
    if (!platform.allows('search.tracks')) return false;
    if (web) {
      return platform == AccountPlatform.qq &&
          hasAutomaticQqLibrary &&
          _qrProviders[platform] is QrSearchProvider;
    }
    return !state(platform).desktop &&
        state(platform).authorized &&
        switch (platform) {
          AccountPlatform.spotify || AccountPlatform.apple => true,
          _ => _qrProviders[platform] is QrSearchProvider,
        };
  }

  bool supportsArtistSearch(AccountPlatform platform, {bool web = false}) {
    if (!platform.allows('search.artists')) return false;
    if (web) {
      return platform == AccountPlatform.qq &&
          hasAutomaticQqLibrary &&
          _qrProviders[platform] is QrArtistSearchProvider;
    }
    return !state(platform).desktop &&
        state(platform).authorized &&
        switch (platform) {
          AccountPlatform.spotify || AccountPlatform.apple => true,
          _ => _qrProviders[platform] is QrArtistSearchProvider,
        };
  }

  bool supportsPlaylistSearch(AccountPlatform platform, {bool web = false}) {
    // Website snapshots are local-only. Even an automatic website library
    // does not grant a catalog search session.
    if (web || !platform.allows('search.playlists')) return false;
    final current = state(platform);
    return current.installed &&
        current.enabled &&
        current.authorized &&
        !current.desktop &&
        (platform == AccountPlatform.spotify ||
            _qrProviders[platform] is QrPlaylistSearchProvider);
  }

  Future<AccountPage> searchTracks(
    AccountPlatform platform,
    String query, {
    bool web = false,
    int offset = 0,
    int limit = 10,
    required AccountOperation search,
  }) => _searchCatalog(
    platform,
    query,
    web: web,
    offset: offset,
    limit: limit,
    search: search,
    kind: _SearchKind.tracks,
  );

  Future<AccountPage> searchArtists(
    AccountPlatform platform,
    String query, {
    bool web = false,
    int offset = 0,
    int limit = 10,
    required AccountOperation search,
  }) => _searchCatalog(
    platform,
    query,
    web: web,
    offset: offset,
    limit: limit,
    search: search,
    kind: _SearchKind.artists,
  );

  Future<AccountPage> searchPlaylists(
    AccountPlatform platform,
    String query, {
    bool web = false,
    int offset = 0,
    int limit = 10,
    required AccountOperation search,
  }) => _searchCatalog(
    platform,
    query,
    web: web,
    offset: offset,
    limit: limit,
    search: search,
    kind: _SearchKind.playlists,
  );

  Future<AccountPage> _searchCatalog(
    AccountPlatform platform,
    String query, {
    bool web = false,
    int offset = 0,
    int limit = 10,
    required AccountOperation search,
    required _SearchKind kind,
  }) => _run(platform, (slot, operation) async {
    final release = search.onCancel(operation.cancel);
    try {
      search.check();
      final term = query.trim();
      final artists = kind == _SearchKind.artists;
      final playlists = kind == _SearchKind.playlists;
      final supported = switch (kind) {
        _SearchKind.tracks => supportsTrackSearch(platform, web: web),
        _SearchKind.artists => supportsArtistSearch(platform, web: web),
        _SearchKind.playlists => supportsPlaylistSearch(platform, web: web),
      };
      if (term.isEmpty || term.length > 120 || !supported) {
        throw const AccountException(AccountErrorCode.unsupported, '此来源暂不可搜索');
      }
      _checkPage(offset, limit, 10);
      if (platform == AccountPlatform.spotify) {
        final response = await _spotifyApi(
          slot,
          operation,
          '/search',
          query: {
            'q': term,
            'type': playlists
                ? 'playlist'
                : artists
                ? 'artist'
                : 'track',
            'offset': '$offset',
            'limit': '$limit',
          },
        );
        return spotifySearchPage(
          response,
          offset,
          limit,
          artists: artists,
          playlists: playlists,
        );
      }
      if (platform == AccountPlatform.apple) {
        final data = await _apple('appleSearch', slot, operation, {
          'artists': artists,
          'query': term,
          'offset': offset,
          'limit': limit,
        });
        if (data case {'items': List items, 'hasMore': bool more}
            when items.length <= limit) {
          return AccountPage(
            items.map((row) {
              if (row case {
                'id': String id,
                'name': String name,
                'subtitle': String artist,
              }) {
                return AccountItem(
                  id,
                  name,
                  artist,
                  coverUrl: cloudCoverUrl(platform, row['coverUrl']),
                  album: row['album'] is String ? row['album'] as String : '',
                  durationMs: accountTrackDuration(row['durationMs']),
                );
              }
              throw invalidAccountResponse;
            }),
            more && items.isNotEmpty ? offset + items.length : null,
          );
        }
        throw invalidAccountResponse;
      }
      final provider = _qrProviders[platform]!;
      final read = switch (kind) {
        _SearchKind.tracks => (provider as QrSearchProvider).searchTracks,
        _SearchKind.artists =>
          (provider as QrArtistSearchProvider).searchArtists,
        _SearchKind.playlists =>
          (provider as QrPlaylistSearchProvider).searchPlaylists,
      };
      if (web) {
        final snapshot = webSnapshot(platform);
        final result = await _qrRequest(
          operation,
          () => read(null, term, offset, limit, operation),
          timeout: _qrRequestLimit,
        );
        if (!hasAutomaticQqLibrary ||
            !identical(webSnapshot(platform), snapshot)) {
          throw accountCancelled;
        }
        if (artists) return result;
        // Use the same identifiers as the native QQ website library.
        return AccountPage(
          result.items.map((item) {
            final url =
                item.sourceUrl ??
                Uri.https('y.qq.com', '/n/ryqq_v2/songDetail/${item.id}');
            return AccountItem(
              url.toString(),
              item.name,
              item.subtitle,
              sourceUrl: url,
              album: item.album,
              durationMs: item.durationMs,
              coverUrl: item.coverUrl,
            );
          }),
          result.nextOffset,
          personalized: result.personalized,
        );
      }
      _requireAuthorized(platform, slot);
      return await _readQrAccount(
        platform,
        slot,
        operation,
        (credential) => read(credential, term, offset, limit, operation),
      );
    } finally {
      release();
    }
  });

  bool supportsFavoriteWrite(AccountPlatform platform, {bool web = false}) =>
      web
      ? platform == AccountPlatform.qq && hasAutomaticQqLibrary
      : state(platform).authorized &&
            _qrProviders[platform] is QrFavoriteProvider;

  Future<void> setFavorite(
    AccountPlatform platform,
    String id,
    bool favorite, {
    required int expectedRevision,
    bool web = false,
  }) => _run(platform, (slot, operation) async {
    if (web && platform == AccountPlatform.qq) {
      if (!hasAutomaticQqLibrary ||
          _qqWebsiteStreamRevision != expectedRevision) {
        throw accountCancelled;
      }
      _checkId(platform, id);
      await _readQqWebsite(
        operation,
        () => operation.wait(
          _invoke(platform, 'qqSetFavorite', {
            'trackId': id,
            'favorite': favorite,
          }),
        ),
        timeout: _qqWebsiteRequestLimit,
      );
      return;
    }
    if (slot.streamRevision != expectedRevision) throw accountCancelled;
    _requireAuthorized(platform, slot);
    _checkId(platform, id);
    final provider = _qrProviders[platform];
    if (provider is! QrFavoriteProvider) {
      throw const AccountException(AccountErrorCode.unsupported, '此来源未开放收藏操作');
    }
    final writer = provider as QrFavoriteProvider;
    await _readQrAccount(
      platform,
      slot,
      operation,
      (credential) => writer.setFavorite(credential, id, favorite, operation),
    );
  });

  bool supportsLikes(AccountPlatform platform) =>
      platform.allows('library.favorites') &&
      switch (platform) {
        AccountPlatform.apple => false,
        AccountPlatform.spotify => state(
          platform,
        ).capabilities.canReadPlaylists,
        _ => _nativeCall != null && _qrProviders[platform] is QrLikesProvider,
      };

  bool supportsRecommendations(AccountPlatform platform) =>
      platform.allows('library.recommendations') &&
      switch (platform) {
        AccountPlatform.apple =>
          !state(platform).desktop &&
              state(platform).capabilities.canReadPlaylists,
        AccountPlatform.spotify => false,
        _ =>
          _nativeCall != null &&
              _qrProviders[platform] is QrRecommendationsProvider,
      };

  bool supportsDaily(AccountPlatform platform, {bool web = false}) =>
      platform.allows('library.daily') &&
      (web
          ? platform == AccountPlatform.qq && hasAutomaticQqLibrary
          : _nativeCall != null && _qrProviders[platform] is QrDailyProvider);

  Future<AccountPage> daily(
    AccountPlatform platform, {
    int offset = 0,
    int limit = 20,
    bool web = false,
  }) {
    if (web && platform == AccountPlatform.qq) {
      return qqLibraryPage('daily', offset: offset, limit: limit);
    }
    return _run(platform, (slot, operation) async {
      if (!supportsDaily(platform, web: web)) {
        throw const AccountException(
          AccountErrorCode.unsupported,
          '此平台暂不支持读取每日推荐',
        );
      }
      _requireAuthorized(platform, slot);
      _checkPage(offset, limit, 50);
      final provider = _qrProviders[platform]! as QrDailyProvider;
      return _readQrAccount(
        platform,
        slot,
        operation,
        (credential) => provider.daily(credential, offset, limit, operation),
      );
    });
  }

  bool supportsStream(AccountPlatform platform, {bool web = false}) {
    if (!platform.allows('audio.resolve')) return false;
    if (_usesQqWebsiteStream(platform, web)) return hasAutomaticQqLibrary;
    return !web &&
        _nativeCall != null &&
        _qrProviders[platform] is QrStreamProvider;
  }

  bool get supportsNeteaseAlternateMp3 {
    final provider = _qrProviders[AccountPlatform.netease];
    return supportsStream(AccountPlatform.netease) &&
        provider is QrStandardMp3StreamProvider &&
        provider is QrAlternateMp3StreamProvider;
  }

  /// Identifies the authorization used by [streamUri] for this source.
  int streamSessionRevision(AccountPlatform platform, {bool web = false}) =>
      platform == AccountPlatform.qq && (web || !_hasAuthorizedQqApi)
      ? _qqWebsiteStreamRevision
      : web
      ? 0
      : _slots[platform]!.streamRevision;

  bool get _hasAuthorizedQqApi =>
      _slots[AccountPlatform.qq]!.authorization ==
      AccountAuthorization.authorized;

  bool _usesQqWebsiteStream(AccountPlatform platform, bool web) =>
      platform == AccountPlatform.qq &&
      (web || (!_hasAuthorizedQqApi && hasAutomaticQqLibrary));

  /// Resolves a full-track grant. [preferStandardMp3] selects the optional
  /// NetEase grant used after a malformed authorization or CDN denial.
  Future<Uri> streamUri(
    AccountPlatform platform,
    String trackId, {
    bool web = false,
    AccountItem? kugouTrack,
    bool preferStandardMp3 = false,
  }) => _run(platform, (slot, operation) async {
    if (_usesQqWebsiteStream(platform, web)) {
      if (!hasAutomaticQqLibrary) throw websiteClosed;
      _checkId(platform, trackId);
      return _readQqWebsite(operation, () async {
        final response = await operation.wait(
          _invoke(platform, 'qqStreamUri', {'trackId': trackId}),
        );
        if (response case {'xlQqPlayback': String raw}) {
          if (raw.isEmpty) throw qrStreamAddressMissing;
          return verifiedQqWebsiteUri(raw) ?? (throw qrStreamUnsafeMedia);
        }
        if (response is! String) throw qrStreamInvalidResponse;
        if (response.isEmpty) throw qrStreamAddressMissing;
        return accountHttpsUri(response) ?? (throw qrStreamUnsafeMedia);
      }, timeout: _qqWebsiteRequestLimit);
    }
    if (!supportsStream(platform, web: web)) {
      throw const AccountException(
        AccountErrorCode.unsupported,
        '此平台暂不支持直接播放曲目',
      );
    }
    _requireAuthorized(platform, slot);
    _checkId(platform, trackId);
    final provider = _qrProviders[platform]! as QrStreamProvider;
    final lookup = switch ((platform, preferStandardMp3, provider)) {
      (AccountPlatform.netease, true, final QrStandardMp3StreamProvider mp3) =>
        mp3.standardMp3StreamUri,
      _ => provider.streamUri,
    };
    return _readQrAccount(platform, slot, operation, (credential) async {
      final Uri uri;
      try {
        uri = provider is KugouQrProvider && platform == AccountPlatform.kugou
            ? await provider.streamUri(
                credential,
                trackId,
                operation,
                albumId: kugouTrack?.kugouAlbumId,
                track: kugouTrack,
              )
            : await lookup(credential, trackId, operation);
      } on AccountException catch (error) {
        if (platform != AccountPlatform.qq ||
            error.code != AccountErrorCode.unauthorized) {
          rethrow;
        }
        // A stream denial alone does not establish account revocation.
        final profile = await _readQrProfile(
          _qrProviders[platform]!,
          credential,
          operation,
        );
        if (profile.id != slot.profile?.id) rethrow;
        throw const AccountException(
          AccountErrorCode.forbidden,
          'QQ 音乐未授权播放这首歌，账号仍在线',
        );
      }
      return accountHttpsUri(uri.toString()) ?? (throw qrStreamUnsafeMedia);
    });
  });

  /// Resolves an official alternate after two CDN denials for a full track.
  Future<Uri?> alternateNeteaseMp3StreamUri(
    String trackId, {
    required int sessionRevision,
    required AccountOperation playbackOperation,
  }) async {
    const platform = AccountPlatform.netease;
    if (!supportsNeteaseAlternateMp3) return null;
    final provider = _qrProviders[platform]! as QrAlternateMp3StreamProvider;
    return _run(platform, (slot, operation) async {
      final remove = playbackOperation.onCancel(operation.cancel);
      try {
        operation.check();
        if (slot.streamRevision != sessionRevision) throw accountCancelled;
        _requireAuthorized(platform, slot);
        _checkId(platform, trackId);
        return await _readQrAccount(platform, slot, operation, (
          credential,
        ) async {
          final uri = await provider.alternateMp3StreamUri(
            credential,
            trackId,
            operation,
          );
          if (accountHttpsUri(uri.toString()) == null) {
            throw qrStreamAddressMissing;
          }
          return uri;
        });
      } finally {
        remove();
      }
    });
  }

  Future<AccountPage> likes(
    AccountPlatform platform, {
    int offset = 0,
    int limit = 20,
  }) => _page(platform, _PageKind.likes, offset, limit);

  Future<AccountPage> recommendations(
    AccountPlatform platform, {
    int offset = 0,
    int limit = 20,
  }) => _page(platform, _PageKind.recommendations, offset, limit);

  Future<AccountPage> _page(
    AccountPlatform platform,
    _PageKind kind,
    int offset,
    int limit, {
    String? id,
    bool fromRecommendations = false,
  }) => _run(platform, (slot, operation) async {
    switch (kind) {
      case _PageKind.likes when !supportsLikes(platform):
        throw const AccountException(
          AccountErrorCode.unsupported,
          '此平台暂不支持读取喜欢的音乐',
        );
      case _PageKind.recommendations when !supportsRecommendations(platform):
        throw const AccountException(
          AccountErrorCode.unsupported,
          '此平台暂不支持读取个性化推荐',
        );
      default:
        break;
    }
    final provider = _qrProviders[platform];
    final qqProvider =
        platform == AccountPlatform.qq && provider is QqQrProvider
        ? provider
        : null;
    final qqFeaturedTracks =
        qqProvider != null &&
        id != null &&
        (fromRecommendations || QqQrProvider.isPublicPlaylist(id));
    final qqWebsiteRead =
        (kind == _PageKind.recommendations || qqFeaturedTracks) &&
        qqRecommendationsWebsite != null &&
        qqProvider != null;
    if (!qqWebsiteRead) _requireAuthorized(platform, slot);
    _checkPage(offset, limit, platform == AccountPlatform.apple ? 100 : 50);
    if (id != null) _checkId(platform, id);
    if (slot.config.desktop) {
      return _playerPage(platform, slot, operation, id, offset, limit);
    }
    if (qqWebsiteRead) {
      return _readQqWebsite(
        operation,
        () => qqFeaturedTracks
            ? qqProvider.recommendedPlaylistTracks(id, offset, limit, operation)
            : qqProvider.publicRecommendations(offset, limit, operation),
      );
    }
    if (provider != null) {
      return _readQrAccount(
        platform,
        slot,
        operation,
        (credential) => switch (kind) {
          _PageKind.likes => (provider as QrLikesProvider).likes(
            credential,
            offset,
            limit,
            operation,
          ),
          _PageKind.recommendations =>
            (provider as QrRecommendationsProvider).recommendations(
              credential,
              offset,
              limit,
              operation,
            ),
          _PageKind.tracks when qqFeaturedTracks =>
            qqProvider.recommendedPlaylistTracks(
              id,
              offset,
              limit,
              operation,
              credential: credential,
            ),
          _ => provider.page(credential, id, offset, limit, operation),
        },
      );
    }
    if (platform == AccountPlatform.apple) {
      final response = await _apple(
        switch (kind) {
          _PageKind.playlists => 'applePlaylists',
          _PageKind.tracks => 'appleTracks',
          _PageKind.likes => 'appleLikes',
          _PageKind.recommendations => 'appleRecommendations',
        },
        slot,
        operation,
        {'offset': offset, 'limit': limit, 'id': ?id},
        optionalCollection:
            kind == _PageKind.likes || kind == _PageKind.recommendations,
      );
      if (response case {'items': List values, 'hasMore': bool more}) {
        final items = values.map((value) {
          if (value
              case {
                'id': String id,
                'name': String name,
                'subtitle': String subtitle,
              }
              when id.isNotEmpty) {
            return AccountItem(
              id,
              name,
              subtitle,
              coverUrl: cloudCoverUrl(platform, value['coverUrl']),
              album: value['album'] is String ? value['album'] as String : '',
              durationMs: accountTrackDuration(value['durationMs']),
            );
          }
          throw invalidAccountResponse;
        });
        return AccountPage(
          items,
          more ? offset + limit : null,
          personalized: kind == _PageKind.recommendations,
        );
      }
      throw invalidAccountResponse;
    }
    final response = await _spotifyApi(
      slot,
      operation,
      switch (kind) {
        _PageKind.playlists => '/me/playlists',
        _PageKind.tracks => '/playlists/$id/items',
        _PageKind.likes => '/me/tracks',
        _PageKind.recommendations => throw StateError(
          'Spotify recommendations are unsupported',
        ),
      },
      query: {'offset': '$offset', 'limit': '$limit'},
    );
    return spotifyPage(
      response,
      offset,
      limit,
      tracks: kind != _PageKind.playlists,
    );
  });

  Future<String> _storeQrRenewal(
    AccountPlatform platform,
    _Slot slot,
    AccountOperation operation,
    String original,
    String owner, {
    bool restoring = false,
  }) async {
    final value = operation.takeQrRenewal(owner);
    if (value == null || value == original) return original;
    return _serialize(slot, () async {
      operation.check();
      if (!slot.config.enabled ||
          !slot.config.linked ||
          slot.accessBlocked != 0 ||
          (restoring
              ? slot.qrOperation != operation
              : slot.qrCredential != original || slot.profile?.id != owner)) {
        throw accountCancelled;
      }
      // A concurrent logout is serialized after this native call, even if
      // it cancels the read that caused the rotation.
      await _invokeNative('secretWrite', {
        'provider': platform.name,
        'value': value,
      }, waitForCompletion: true);
      operation.check();
      if (!restoring) slot.qrCredential = value;
      return value;
    });
  }

  Future<T> _readQrAccount<T>(
    AccountPlatform platform,
    _Slot slot,
    AccountOperation operation,
    Future<T> Function(String credential) read,
  ) async {
    final credential = slot.qrCredential;
    if (credential == null) {
      throw const AccountException(AccountErrorCode.unauthorized, '请先连接该音乐平台');
    }
    final owner = slot.profile?.id;
    var revoked = false;
    try {
      return await _qrRequest(
        operation,
        () => read(credential),
        timeout: _qrRequestLimit,
      );
    } catch (cause) {
      final error = _qrError(cause);
      if (error.code == AccountErrorCode.unauthorized) {
        revoked = true;
        await _invalidateQr(platform, slot, operation);
      }
      throw error;
    } finally {
      if (!revoked &&
          owner != null &&
          (platform == AccountPlatform.soda ||
              platform == AccountPlatform.kugou)) {
        await _storeQrRenewal(platform, slot, operation, credential, owner);
      }
    }
  }

  Future<List<AccountDevice>> playbackDevices(AccountPlatform platform) =>
      _run(platform, (slot, operation) async {
        if (platform != AccountPlatform.spotify) {
          throw const AccountException(
            AccountErrorCode.unsupported,
            '此平台无需选择播放设备',
          );
        }
        _requireAuthorized(platform, slot);
        if (slot.config.desktop) throw _desktopUnsupported;
        return _spotifyDevices(slot, operation);
      });

  Future<void> play(
    AccountPlatform platform,
    String trackId, {
    String? deviceId,
  }) => _control(
    platform,
    'applePlay',
    '/me/player/play',
    deviceId,
    trackId: trackId,
  );

  Future<void> pause(AccountPlatform platform, {String? deviceId}) =>
      _control(platform, 'applePause', '/me/player/pause', deviceId);

  Future<void> resume(AccountPlatform platform, {String? deviceId}) =>
      _control(platform, 'appleResume', '/me/player/play', deviceId);

  Future<void> _control(
    AccountPlatform platform,
    String appleMethod,
    String spotifyPath,
    String? deviceId, {
    String? trackId,
  }) => _run(platform, (slot, operation) async {
    if (_qrProviders.containsKey(platform)) {
      throw const AccountException(
        AccountErrorCode.unsupported,
        '此平台不支持账号播放控制',
      );
    }
    _requireAuthorized(platform, slot);
    if (trackId != null) _checkId(platform, trackId);
    if (slot.config.desktop) {
      return _playerTransport(platform, slot, operation, appleMethod, trackId);
    }
    if (platform == AccountPlatform.apple) {
      if (appleMethod != 'applePause') slot.applePlayback = true;
      await _apple(appleMethod, slot, operation, {'id': ?trackId});
      if (appleMethod == 'applePause') slot.applePlayback = false;
      return;
    }
    final devices = await _spotifyDevices(slot, operation);
    final device = devices
        .where(
          (value) => deviceId == null ? value.active : value.id == deviceId,
        )
        .firstOrNull;
    if (device == null) {
      throw const AccountException(
        AccountErrorCode.noDevice,
        '请在 Spotify 打开播放器并选择可控制的设备',
      );
    }
    await _spotifyApi(
      slot,
      operation,
      spotifyPath,
      method: 'PUT',
      query: {'device_id': device.id},
      body: trackId == null
          ? null
          : {
              'uris': ['spotify:track:$trackId'],
            },
    );
  });

  Future<List<AccountDevice>> _spotifyDevices(
    _Slot slot,
    AccountOperation operation,
  ) async =>
      spotifyDevices(await _spotifyApi(slot, operation, '/me/player/devices'));

  Future<Object?> _apple(
    String method,
    _Slot slot,
    AccountOperation operation,
    Map<String, Object?> arguments, {
    bool optionalCollection = false,
  }) async {
    try {
      return await operation.wait(
        _invoke(AccountPlatform.apple, method, arguments),
      );
    } on AccountException catch (error) {
      operation.check();
      if (error.code == AccountErrorCode.unauthorized) {
        await _serialize(slot, () async {
          operation.check();
          _resetSession(AccountPlatform.apple, slot);
          await _writeConfig(
            AccountPlatform.apple,
            slot,
            slot.config.copyWith(linked: false),
          );
        });
      } else if (error.code == AccountErrorCode.unsupported &&
          !optionalCollection) {
        _resetSession(AccountPlatform.apple, slot);
        slot.authorization = AccountAuthorization.unavailable;
      }
      rethrow;
    }
  }

  Future<SpotifyResponse> _spotifyApi(
    _Slot slot,
    AccountOperation operation,
    String path, {
    Map<String, String>? query,
    String method = 'GET',
    Map<String, Object?>? body,
  }) async {
    var grant = slot.grant;
    if (grant == null) throw spotifyReauthorize;

    Future<SpotifyGrant> refresh(SpotifyGrant previous) async {
      final next = await _spotify.refresh(previous, operation);
      await _saveSpotifyGrant(slot, operation, next);
      return next;
    }

    try {
      if (grant.refreshExpiredAt(_spotify.now)) throw spotifyReauthorize;
      final needsRefresh = !grant.expiresAt.isAfter(
        _spotify.now.add(const Duration(seconds: 30)),
      );
      if (needsRefresh) grant = await refresh(grant);
      var response = await _spotify.api(
        grant,
        operation,
        path,
        query: query,
        method: method,
        body: body,
      );
      if (response.status == HttpStatus.unauthorized && !needsRefresh) {
        grant = await refresh(grant);
        response = await _spotify.api(
          grant,
          operation,
          path,
          query: query,
          method: method,
          body: body,
        );
      }
      if (path == '/me/tracks' &&
          response.status == HttpStatus.forbidden &&
          grant.canReadLibrary != true) {
        throw const AccountException(
          AccountErrorCode.forbidden,
          '请退出登录并重新连接 Spotify，授权读取喜欢的音乐',
        );
      }
      checkSpotifyStatus(response);
      return response;
    } on AccountException catch (error) {
      if (error.code == AccountErrorCode.unauthorized) {
        await _serialize(slot, () async {
          operation.check();
          await _disconnect(
            AccountPlatform.spotify,
            slot,
            slot.config.copyWith(linked: false),
          );
        });
      }
      rethrow;
    }
  }

  Future<void> _saveSpotifyGrant(
    _Slot slot,
    AccountOperation operation,
    SpotifyGrant grant, {
    bool link = false,
  }) => _serialize(slot, () async {
    operation.check();
    try {
      await _invoke(AccountPlatform.spotify, 'secretWrite', {
        'value': grant.encode(),
      });
      operation.check();
      if (link) {
        await _writeConfig(
          AccountPlatform.spotify,
          slot,
          slot.config.copyWith(linked: true),
        );
        operation.check();
      }
    } catch (_) {
      if (link) {
        await _disconnect(
          AccountPlatform.spotify,
          slot,
          slot.config.copyWith(linked: false),
        );
      }
      rethrow;
    }
    slot.grant = grant;
  });

  Future<void> _openSpotifyExternal(Uri uri) async {
    await _invoke(AccountPlatform.spotify, 'openExternal', {
      'url': uri.toString(),
    });
  }

  Future<void> _restore(AccountPlatform platform, _Slot slot) async {
    if (_nativeCall == null) return;
    if (slot.config.desktop) return _restorePlayer(platform, slot);
    if (platform == AccountPlatform.apple) {
      final status = await _appleStatus('appleStatus');
      if (_disposed || slot.accessBlocked != 0) return;
      slot.authorization =
          status == AccountAuthorization.authorized && !slot.config.linked
          ? AccountAuthorization.signedOut
          : status;
      return;
    }
    if (platform != AccountPlatform.spotify || !slot.config.linked) return;
    try {
      final stored = await _invoke(platform, 'secretRead');
      if (_disposed || slot.accessBlocked != 0) return;
      final grant = stored is String ? SpotifyGrant.decode(stored) : null;
      if (grant != null &&
          grant.clientId == spotifyClientId &&
          !grant.refreshExpiredAt(_spotify.now)) {
        slot.grant = grant;
        slot.authorization = AccountAuthorization.authorized;
        return;
      }
    } on FormatException {
      // Older or damaged records need a fresh grant.
    } on ArgumentError {
      // Damaged timestamps also need a fresh grant.
    } on AccountException {
      if (_disposed || slot.accessBlocked != 0) return;
      _resetSession(platform, slot);
      slot.authorization = AccountAuthorization.unavailable;
      return;
    }
    try {
      await _disconnect(platform, slot, slot.config.copyWith(linked: false));
    } on AccountException {
      // Keep this adapter signed out. Other adapters can still load.
    }
  }

  Future<AccountAuthorization> _appleStatus(
    String method, [
    AccountOperation? operation,
  ]) async {
    try {
      final future = _invoke(AccountPlatform.apple, method);
      final status = await (operation?.wait(future) ?? future);
      return switch (status) {
        'authorized' => AccountAuthorization.authorized,
        'notDetermined' => AccountAuthorization.signedOut,
        'denied' => AccountAuthorization.denied,
        'restricted' => AccountAuthorization.restricted,
        _ => AccountAuthorization.unavailable,
      };
    } on AccountException catch (error) {
      if (method == 'appleStatus' ||
          error.code == AccountErrorCode.unsupported) {
        return AccountAuthorization.unavailable;
      }
      rethrow;
    }
  }

  Future<void> _disconnect(
    AccountPlatform platform,
    _Slot slot,
    _Config config,
  ) async {
    final localPlayer = slot.config.desktop;
    _resetSession(platform, slot);
    // Close the local gate even if clearing the OS session fails.
    try {
      await _writeConfig(platform, slot, config);
    } finally {
      try {
        await _stop(platform, slot);
      } finally {
        if (platform == AccountPlatform.spotify &&
            _nativeCall != null &&
            !localPlayer) {
          await _invoke(platform, 'secretDelete');
        } else {
          try {
            if ((!localPlayer || !config.enabled) &&
                _capabilities(platform, slot).canOpenWebsite) {
              await _invoke(platform, 'webClear');
            }
          } finally {
            if (_qrProviders.containsKey(platform) && _nativeCall != null) {
              await _invoke(platform, 'secretDelete');
            }
          }
        }
      }
    }
  }

  Future<void> _stop(AccountPlatform platform, _Slot slot) async {
    try {
      if (slot.webOpened) {
        await _invoke(platform, 'webClose');
        slot.webOpened = false;
      }
    } finally {
      if (slot.applePlayback) {
        await _invoke(platform, 'applePause');
        slot.applePlayback = false;
      }
    }
  }

  void _clearQrLibraryCache(AccountPlatform platform) {
    if (_qrProviders[platform] case final QrLibraryCache cache) {
      cache.clearLibraryCache();
    }
  }

  void _resetSession(AccountPlatform platform, _Slot slot) {
    if (slot.qrCredential != null && slot.accessBlocked == 0) {
      slot.streamRevision = ++_streamRevision;
    }
    slot.grant = null;
    slot.desktopStatus = null;
    slot.qrCredential = null;
    slot.profile = null;
    slot.authorization = AccountAuthorization.signedOut;
    _clearQrLibraryCache(platform);
  }

  Future<T> _run<T>(
    AccountPlatform platform,
    Future<T> Function(_Slot, AccountOperation) action, {
    bool allowQrRestore = false,
    bool connectingDesktop = false,
  }) async {
    await load();
    _checkAlive();
    final slot = _slots[platform]!;
    if ((!slot.config.enabled && !connectingDesktop) ||
        slot.accessBlocked != 0) {
      throw _inactive;
    }
    if (slot.operation != null ||
        (slot.qrOperation != null &&
            (!allowQrRestore || slot.qrRestore == null)) ||
        slot.maintenance != 0 ||
        (_websiteBusy(platform) && !_qrProviders.containsKey(platform))) {
      throw _busy;
    }
    final operation = slot.operation = AccountOperation();
    try {
      _changed();
      operation.check();
      final result = await action(slot, operation);
      operation.check();
      return result;
    } on AccountException catch (error) {
      if (error.code != AccountErrorCode.cancelled &&
          error.code != AccountErrorCode.busy) {
        diagnosticLog.record(
          DiagnosticEvent.accountOperationFailed,
          source: platform,
          result: error.code,
          status: operation.providerError,
          stage: operation.qrStage == QrStage.request
              ? null
              : operation.qrStage,
        );
      }
      rethrow;
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.accountOperationFailed,
        source: platform,
        stage: operation.qrStage == QrStage.request ? null : operation.qrStage,
        error: error,
        stack: stack,
      );
      rethrow;
    } finally {
      if (_qqWebsiteReadOperation == operation) {
        _qqWebsiteReadOperation = null;
      }
      slot.operation = null;
      slot.loggingIn = false;
      if (slot.authorization == AccountAuthorization.authorizing) {
        _resetSession(platform, slot);
      }
      _changed();
    }
  }

  Future<void> _mutate(
    AccountPlatform platform,
    Future<void> Function(_Slot) action, {
    bool blockAccess = false,
  }) async {
    _checkAlive();
    final slot = _slots[platform]!;
    if (blockAccess) {
      slot.accessBlocked++;
      if (slot.accessBlocked == 1 && slot.qrCredential != null) {
        slot.streamRevision = ++_streamRevision;
      }
      if (platform == AccountPlatform.qq) _qqWindowGeneration++;
      slot.operation?.cancel();
      slot.qrStartGeneration++;
      slot.qrView = null;
      _cancelQrOperation(slot);
      _forgetWebsite(platform);
    }
    slot.maintenance++;
    try {
      _changed();
      await load();
      await _serialize(slot, () => action(slot));
    } finally {
      if (blockAccess) slot.accessBlocked--;
      slot.maintenance--;
      _changed();
    }
  }

  Future<T> _serialize<T>(_Slot slot, Future<T> Function() action) {
    final result = slot.writes.then((_) {
      _checkAlive();
      return action();
    });
    slot.writes = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  void _requireInstalled(_Slot slot) {
    if (!slot.config.installed) throw _inactive;
  }

  void _requireAuthorized(AccountPlatform platform, _Slot slot) {
    if (platform != AccountPlatform.apple &&
        platform != AccountPlatform.spotify &&
        !_qrProviders.containsKey(platform)) {
      throw const AccountException(
        AccountErrorCode.unsupported,
        '此平台仅提供隔离官网浏览',
      );
    }
    if (slot.authorization != AccountAuthorization.authorized) {
      throw const AccountException(AccountErrorCode.unauthorized, '请先连接该音乐平台');
    }
  }

  void _checkId(AccountPlatform platform, String id) {
    if (id.trim().isEmpty ||
        id.length > 512 ||
        (platform == AccountPlatform.spotify && !isSpotifyId(id))) {
      throw const AccountException(
        AccountErrorCode.invalidInput,
        '音乐平台的项目标识无效',
      );
    }
  }

  void _checkPage(int offset, int limit, int maxLimit) {
    if (offset < 0 ||
        limit < 1 ||
        limit > maxLimit ||
        offset > 2147483647 - limit) {
      throw const AccountException(AccountErrorCode.invalidInput, '分页参数无效');
    }
  }

  Future<Object?> _invoke(
    AccountPlatform platform,
    String method, [
    Map<String, Object?> arguments = const {},
  ]) => _invokeNative(method, {'provider': platform.name, ...arguments});

  Future<Object?> _invokeNative(
    String method,
    Map<String, Object?> arguments, {
    bool waitForCompletion = false,
    bool allowMissingMethod = false,
  }) async {
    final nativeCall = _nativeCall;
    if (nativeCall == null) {
      throw const AccountException(
        AccountErrorCode.unsupported,
        '此宿主没有可用的本机账号服务',
      );
    }
    final timeout = switch (method) {
      'webSnapshot' || 'webNavigate' => const Duration(seconds: 5),
      'qqLibraryPage' || 'qqStreamUri' => _qqWebsiteRequestLimit,
      'appleAuthorize' || 'desktopConnect' => const Duration(minutes: 3),
      _ => const Duration(seconds: 15),
    };
    try {
      final result = nativeCall(method, arguments);
      return await (waitForCompletion ? result : result.timeout(timeout));
    } on TimeoutException {
      throw AccountException(
        AccountErrorCode.timeout,
        method.startsWith('web') ? '官网操作超时，请重试' : '本机账号操作超时，请重试',
      );
    } on MissingPluginException {
      if (allowMissingMethod) rethrow;
      throw const AccountException(
        AccountErrorCode.unsupported,
        '此版本没有可用的本机账号服务',
      );
    } on PlatformException catch (error) {
      if (allowMissingMethod &&
          const {
            'unimplemented',
            'not_implemented',
            'method_not_found',
          }.contains(error.code)) {
        throw MissingPluginException();
      }
      if (error.code == 'web_closed') throw websiteClosed;
      if (method == 'neteaseVerify' &&
          Platform.isWindows &&
          const {
            'load_failed',
            'navigation_blocked',
            'timeout',
            'verification_unavailable',
          }.contains(error.code)) {
        throw AccountException(AccountErrorCode.webRuntime, switch (error
            .code) {
          'navigation_blocked' => appLanguage.value.text(
            '已拦截验证页的异常跳转，请在网易云音乐官网验证。',
            'Unexpected verification redirect blocked. Verify on the NetEase website.',
          ),
          'timeout' => appLanguage.value.text(
            '网易云安全验证超时，请检查网络后重试。',
            'NetEase verification timed out. Check your connection and retry.',
          ),
          _ => appLanguage.value.text(
            '网易云验证页加载失败，请检查网络和 WebView2，或使用官网登录。',
            'Could not load NetEase verification. Check your connection and WebView2, or sign in on the official website.',
          ),
        });
      }
      if (error.code == 'web_runtime_missing' ||
          error.code == 'web_runtime_failed') {
        throw AccountException(
          AccountErrorCode.webRuntime,
          Platform.isAndroid
              ? appLanguage.value.text(
                  '无法打开独立官网会话，请更新 Android 系统 WebView 后重试。',
                  'Update Android System WebView to open an isolated website session.',
                )
              : error.code == 'web_runtime_missing'
              ? appLanguage.value.text(
                  '找不到 Microsoft Edge WebView2 运行时。请安装后重新打开登录窗口。',
                  'Microsoft Edge WebView2 Runtime was not found. Install it and reopen the sign-in window.',
                )
              : appLanguage.value.text(
                  '无法启动 Microsoft Edge WebView2。请检查运行时安装和本机目录写入权限后重试。',
                  'Microsoft Edge WebView2 could not start. Check the runtime installation and folder permissions.',
                ),
        );
      }
      if (Platform.isAndroid &&
          method.startsWith('desktop') &&
          error.code == 'forbidden') {
        throw AccountException(
          AccountErrorCode.forbidden,
          appLanguage.value.text(
            '请在本机媒体联动中开启通知使用权后重试。',
            'Enable notification access in the local media section and retry.',
          ),
        );
      }
      if (method.startsWith('desktop') && error.code == 'no_device') {
        // Spotify Connect's device picker cannot start a Windows media session.
        throw AccountException(
          AccountErrorCode.inactive,
          Platform.isAndroid
              ? appLanguage.value.text(
                  '请先在对应的音乐应用中播放一首歌，再连接。',
                  'Start playback in the matching music app and reconnect.',
                )
              : appLanguage.value.text(
                  '请先在对应的 Windows 播放器中播放一首歌，再连接。',
                  'Start playback in the Windows player you want to control, then reconnect.',
                ),
        );
      }
      if (error.code == 'web_changed' &&
          (method == 'qqLibraryPage' || method == 'qqStreamUri')) {
        throw _qqWebsiteChanged;
      }
      if (method == 'qqStreamUri') {
        switch (error.code) {
          case 'stream_not_authorized':
            throw qrStreamNotAuthorized;
          case 'stream_missing':
            throw qrStreamAddressMissing;
          case 'stream_invalid':
            throw qrStreamInvalidResponse;
          case 'stream_unsafe':
            throw qrStreamUnsafeMedia;
        }
      }
      final code = switch (error.code) {
        'unsupported' || 'unavailable' => AccountErrorCode.unsupported,
        'unauthorized' => AccountErrorCode.unauthorized,
        'not_found' => AccountErrorCode.notFound,
        'no_device' => AccountErrorCode.noDevice,
        'busy' => AccountErrorCode.busy,
        'cancelled' || 'web_changed' => AccountErrorCode.cancelled,
        'timeout' => AccountErrorCode.timeout,
        'invalid_arguments' ||
        'web_unsafe_destination' => AccountErrorCode.invalidInput,
        'forbidden' ||
        'web_unsafe_page' ||
        'soda_signature_invalid' => AccountErrorCode.forbidden,
        _ =>
          method.startsWith('secret')
              ? AccountErrorCode.storage
              : AccountErrorCode.native,
      };
      final message = switch (method) {
        'qqStreamUri' => 'QQ 音乐官网播放请求失败',
        _ when method.startsWith('secret') => '无法访问 $credentialStoreZh',
        _ => error.message ?? '本机账号操作失败',
      };
      throw AccountException(code, message);
    }
  }

  File _configFile(AccountPlatform platform) =>
      File(p.join(_settings!.path, '${platform.name}.json'));

  Future<_Config> _readConfig(AccountPlatform platform) async {
    final file = _configFile(platform);
    try {
      if (!await file.exists() || await file.length() > 4096) {
        return const _Config();
      }
      final data = jsonDecode(await file.readAsString());
      if (data case {
        'version': 1,
        'installed': bool installed,
        'enabled': bool enabled,
      }) {
        final clientId = data['clientId'];
        return _Config(
          installed: installed,
          enabled: installed && enabled,
          linked: installed && data['linked'] == true,
          desktop:
              installed &&
              data['linked'] != true &&
              data['desktop'] == true &&
              (platform == AccountPlatform.apple ||
                  platform == AccountPlatform.spotify),
          clientId:
              platform == AccountPlatform.spotify &&
                  clientId is String &&
                  isSpotifyClientId(clientId)
              ? clientId
              : null,
        );
      }
    } on FormatException {
      // Invalid or unsupported settings leave only this adapter off.
    } on FileSystemException {
      // The host can continue loading even if one adapter's settings are inaccessible.
    }
    return const _Config();
  }

  Future<void> _writeConfig(
    AccountPlatform platform,
    _Slot slot,
    _Config config,
  ) async {
    final settings = _settings;
    if (settings == null) {
      slot.config = config;
      return;
    }
    final target = _configFile(platform);
    try {
      if (!config.installed && config.clientId == null) {
        if (await target.exists()) await target.delete();
      } else {
        await settings.create(recursive: true);
        final staging = await settings.createTemp('.write-');
        try {
          final file = File(p.join(staging.path, 'settings.json'));
          await file.writeAsString(jsonEncode(config.toJson()), flush: true);
          await file.rename(target.path);
        } finally {
          await staging.delete(recursive: true);
        }
      }
      slot.config = config;
    } on FileSystemException {
      throw const AccountException(AccountErrorCode.storage, '无法保存本机账号设置');
    }
  }

  AccountCapabilities _capabilities(AccountPlatform platform, _Slot slot) {
    final qrProvider = _nativeCall == null ? null : _qrProviders[platform];
    final qrAvailable = qrProvider != null && qrProvider.methods.isNotEmpty;
    final manifest = platform.manifest;
    final name = platform.displayName;
    final hosts = manifest.hosts;
    final hasWebsite = manifest.website;
    final description = platform == AccountPlatform.soda && !qrAvailable
        ? '官方网页提供客户端下载，账号功能在官方客户端中使用'
        : manifest.description;
    final nativeAvailable =
        _nativeCall != null &&
        switch (platform) {
          AccountPlatform.apple =>
            slot.config.enabled &&
                slot.authorization != AccountAuthorization.unavailable,
          AccountPlatform.spotify => spotifyClientId != null,
          _ => false,
        };
    return AccountCapabilities(
      name: name,
      description: description,
      hosts: qrProvider == null
          ? hosts
          : List.unmodifiable({...hosts, ...qrProvider.hosts}),
      website: hasWebsite && _nativeCall != null
          ? Uri.https(hosts.first, '/')
          : null,
      canAuthorize:
          qrAvailable ||
          (nativeAvailable &&
              !slot.config.desktop &&
              slot.authorization != AccountAuthorization.restricted),
      canReadPlaylists: slot.config.desktop
          ? platform == AccountPlatform.apple &&
                slot.desktopStatus?.hasLibrary == true
          : nativeAvailable || qrAvailable,
      canControlPlayback: slot.config.desktop
          ? slot.desktopStatus != null
          : nativeAvailable,
    );
  }

  void _checkAlive() {
    if (_disposed) throw accountCancelled;
  }

  void _changed() {
    _connectionIssues.removeWhere((p, _) => !_slots[p]!.config.enabled);
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_websiteEventsSubscription?.cancel());
    for (final entry in _slots.entries) {
      entry.value.operation?.cancel();
      entry.value.qrStartGeneration++;
      entry.value.qrView = null;
      _cancelQrOperation(entry.value);
      _forgetWebsite(entry.key);
      unawaited(
        _stop(
          entry.key,
          entry.value,
        ).then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      _resetSession(entry.key, entry.value);
    }
    super.dispose();
  }
}

enum _SearchKind { tracks, artists, playlists }

enum _PageKind { playlists, tracks, likes, recommendations }

enum _WebsiteAction {
  open('webOpen'),
  sync('webSnapshot'),
  navigate('webNavigate'),
  qqSignIn('qqWebSignIn');

  const _WebsiteAction(this.method);
  final String method;
}

const _inactive = AccountException(AccountErrorCode.inactive, '请先安装并开启该平台账号');
const _busy = AccountException(AccountErrorCode.busy, '此平台正在处理另一项操作');
const _qqWindowLimit = Duration(seconds: 180);
const _qqWindowPollInterval = Duration(seconds: 1);
const _qqWebsiteRequestLimit = Duration(seconds: 25);
const _qqWebsiteChanged = AccountException(
  AccountErrorCode.cancelled,
  'QQ 音乐官网会话已切换，请重新扫码',
);
const _qqWindowExpired = AccountException(
  AccountErrorCode.timeout,
  'QQ 官网扫码登录超时，请重试',
);

String _newNativeAttempt() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

const _qrUnsupported = AccountException(
  AccountErrorCode.unsupported,
  '此平台当前没有可用的扫码登录方式',
);
const _qrExpired = AccountException(AccountErrorCode.timeout, '二维码已过期，请重新获取');
const _qrCheckExpired = AccountException(
  AccountErrorCode.timeout,
  '二维码已过期，未能查到最新扫码状态，请重新获取',
);
const _qrConfirmationExpired = AccountException(
  AccountErrorCode.timeout,
  '未在时限内收到手机确认，请重新扫码',
);
const _neteaseQrVerificationExpired = AccountException(
  AccountErrorCode.timeout,
  '二维码已过期，未能在时限内完成网易云音乐安全验证，请重新获取',
);
final _neteaseVerificationControls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
const _qrTimeout = AccountException(AccountErrorCode.timeout, '音乐平台请求超时，请重试');
const _qrRequestLimit = Duration(seconds: 15);
// Some providers exchange a phone confirmation through multiple requests.
const _qrExchangeLimit = Duration(minutes: 1);
const _qrSaveLimit = Duration(seconds: 30);
const _qrMaxTtl = Duration(minutes: 5);
const _qrConfirmationLimit = Duration(seconds: 60);
const _qrManualCheckInterval = Duration(seconds: 1);

AccountException _qrError(Object error) => switch (error) {
  AccountException() => error,
  TimeoutException() => _qrTimeout,
  IOException() => const AccountException(
    AccountErrorCode.network,
    '无法连接音乐平台，请重试',
  ),
  _ => invalidAccountResponse,
};

// Keep provider-specific errors. For an unrecognized response name the step
// that failed, without echoing the platform body, credentials or a scan URL.
String _qrFailureDetail(
  AccountPlatform platform,
  QrStage stage,
  AccountException error,
) {
  if (error.code != AccountErrorCode.invalidResponse ||
      !error.message.endsWith(invalidAccountResponse.message)) {
    return error.message;
  }
  final name = switch (platform) {
    AccountPlatform.kugou => '酷狗音乐',
    AccountPlatform.soda => '汽水音乐',
    _ => null,
  };
  if (name == null) return error.message;
  return switch (stage) {
    QrStage.request => '$name 未能生成有效二维码，请重试',
    QrStage.waiting || QrStage.scanned => '$name 未返回有效的扫码确认，请重新扫码',
    QrStage.passportEnvelope => '汽水扫码服务暂时没有返回有效结果，请稍后再试',
    QrStage.passportBinding => '扫码结果与当前二维码不一致，请扫描最新的二维码',
    QrStage.passportStatus => '汽水未能确认本次登录，请在抖音中检查授权结果',
    QrStage.pendingSession ||
    QrStage.exchange ||
    QrStage.session => '手机已确认，$name 未返回完整登录会话，请重新扫码',
    QrStage.profile => '手机已确认，暂时未能核对 $name 曲库账号',
    _ => error.message,
  };
}

AccountException _qrVerificationError(AccountException error) =>
    error.code == AccountErrorCode.cancelled
    ? error
    : AccountException(error.code, '无法验证音乐平台账号。${error.message}');

Future<T> _qrRequest<T>(
  AccountOperation operation,
  Future<T> Function() request, {
  Duration? timeout,
}) async {
  operation.check();
  final timer = timeout == null
      ? null
      : Timer(timeout, () => operation.cancel(_qrTimeout));
  try {
    final result = await operation.wait(Future.sync(request));
    operation.check();
    return result;
  } finally {
    timer?.cancel();
  }
}

final class _Slot {
  _Config config = const _Config();
  AccountAuthorization authorization = AccountAuthorization.signedOut;
  AccountProfile? profile;
  SpotifyGrant? grant;
  DesktopPlayerStatus? desktopStatus;
  AccountOperation? operation;
  AccountOperation? qrOperation;
  int qrStartGeneration = 0;
  Future<void>? qrRestore;
  QrLoginView? qrView;
  VoidCallback? qrCheck;
  VoidCallback? qrVerification;
  String? qrCredential;
  int streamRevision = 0;
  Future<void> writes = Future.value();
  int maintenance = 0;
  int accessBlocked = 0;
  bool loggingIn = false;
  bool webOpened = false;
  bool applePlayback = false;
}

final class _Config {
  const _Config({
    this.installed = false,
    this.enabled = false,
    this.linked = false,
    this.desktop = false,
    this.clientId,
  });

  final bool installed;
  final bool enabled;
  final bool linked;
  final bool desktop;
  final String? clientId;

  _Config copyWith({
    bool? installed,
    bool? enabled,
    bool? linked,
    bool? desktop,
  }) => _Config(
    installed: installed ?? this.installed,
    enabled: enabled ?? this.enabled,
    linked: linked ?? this.linked,
    desktop: desktop ?? (linked == null && this.desktop),
    clientId: clientId,
  );

  _Config withClientId(String? value, {required bool clearLink}) => _Config(
    installed: installed,
    enabled: enabled,
    linked: linked && !clearLink,
    desktop: desktop,
    clientId: value,
  );

  Map<String, Object> toJson() => {
    'version': 1,
    'installed': installed,
    'enabled': enabled,
    'linked': linked,
    if (desktop) 'desktop': true,
    'clientId': ?clientId,
  };
}
