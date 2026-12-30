import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'desktop_platform.dart';
import 'app_language.dart';

import 'account_qr_dialog.dart';
import 'account_ui.dart';
import 'account_web_ui.dart';
import 'accounts.dart' as accounts show AccountPage;
import 'accounts.dart' hide AccountPage;
import 'cloud_playback.dart';
import 'design.dart';
import 'motion.dart';
import 'qq_signin_dialog.dart';

part 'account_directory.dart';

const _pageSize = 20;

/// Desktop music-platform account management view designed to embed directly as a
/// tab inside [PluginHub].
///
/// Owns no [Scaffold], adapts cleanly to finite width/height constraints from
/// `640×460` compact Mac windows up to wide desktop layouts, and scrolls
/// independently.
class AccountPage extends StatefulWidget {
  const AccountPage({
    required this.controller,
    this.directory = false,
    this.initialPlatform,
    this.onOpenFavorites,
    this.onOpenPlaylists,
    this.cloudPlayback,
    this.onOpenPlaylistDetail,
    super.key,
  });

  final AccountController controller;

  /// Plugin Hub starts with a list of services. The playlist repair flow can
  /// still deep-link straight to a full authorization form.
  final bool directory;
  final AccountPlatform? initialPlatform;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;
  final CloudPlayback? cloudPlayback;
  final ValueChanged<AccountItem>? onOpenPlaylistDetail;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final Map<AccountPlatform, _PlatformViewState> _views = {
    for (final platform in AccountPlatform.values)
      platform: _PlatformViewState(),
  };
  final Map<AccountPlatform, GlobalKey> _cardKeys = {
    for (final platform in AccountPlatform.values) platform: GlobalKey(),
  };
  final Map<AccountPlatform, GlobalKey> _webPanelKeys = {
    for (final platform in AccountPlatform.values) platform: GlobalKey(),
  };

  final _overviewKey = GlobalKey();
  AccountPlatform? _detail;
  _Notice? _notice;
  bool _loadingInitial = false;
  AccountPlatform? _activeQrDialogPlatform;
  bool _qqWindowFlowActive = false;
  bool _qqAutoBannerDismissed = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _hydrateExistingWebState();
    if (widget.initialPlatform case final platform?) {
      if (widget.directory) _detail = platform;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_scrollToPlatformCard(platform));
      });
    }
    if (!widget.controller.loaded) {
      unawaited(_ensureLoaded());
    }
  }

  void _hydrateExistingWebState() {
    for (final state in widget.controller.states) {
      final snapshot = widget.controller.webSnapshot(state.platform);
      if (supportsWebSessionSync(state) && snapshot != null) {
        final view = _views[state.platform]!;
        view.hadWebSnapshot = true;
        if (state.platform == AccountPlatform.qq &&
            widget.controller.hasAutomaticQqLibrary) {
          view.qqAutoSignInSession = true;
          view.showWebFallback = true;
        }
      }
    }
  }

  @override
  void didUpdateWidget(AccountPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      if (_qqWindowFlowActive) {
        _qqWindowFlowActive = false;
        oldWidget.controller.cancelQqWindow();
      }
      widget.controller.addListener(_onControllerChanged);
      for (final view in _views.values) {
        view.clearAllSessionData();
      }
      _hydrateExistingWebState();
      if (!widget.controller.loaded) {
        unawaited(_ensureLoaded());
      }
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    if (_qqWindowFlowActive) {
      _qqWindowFlowActive = false;
      widget.controller.cancelQqWindow();
    }
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    for (final state in widget.controller.states) {
      final view = _views[state.platform]!;
      if (!state.installed || !state.enabled || !state.authorized) {
        view.clearApiLibraryData();
        if (_notice?.isQrSuccess == true &&
            _notice?.platform == state.platform) {
          _notice = null;
        }
      }
      final currentSnapshot = widget.controller.webSnapshot(state.platform);
      if (!supportsWebSessionSync(state)) {
        view.clearWebContext();
        if (state.platform == AccountPlatform.qq &&
            _notice?.isQqWindowSuccess == true) {
          _notice = null;
        }
      } else if (currentSnapshot != null) {
        view.hadWebSnapshot = true;
        if (currentSnapshot.state != 'loading') {
          view.webInvalidated = false;
          view.webError = null;
        }
        if (state.platform == AccountPlatform.qq &&
            widget.controller.hasAutomaticQqLibrary) {
          view.qqAutoSignInSession = true;
          view.showWebFallback = true;
        }
        if (state.platform == AccountPlatform.qq &&
            currentSnapshot.state != 'signedIn') {
          view.qqAutoSignInSession = false;
          if (_notice?.isQqWindowSuccess == true) {
            _notice = null;
          }
        }
      } else if (view.hadWebSnapshot && !view.webActionInFlight) {
        view.hadWebSnapshot = false;
        if (state.platform == AccountPlatform.qq) {
          view.qqAutoSignInSession = false;
          if (_notice?.isQqWindowSuccess == true) {
            _notice = null;
          }
        }
        if (view.webError == null) {
          view.webInvalidated = true;
          view.webAction = null;
          view.webTargetName = null;
          view.webTargetId = null;
        }
      }
    }
    setState(() {});
  }

  Future<void> _ensureLoaded() async {
    if (_loadingInitial || widget.controller.loaded) return;
    setState(() => _loadingInitial = true);
    try {
      await widget.controller.load();
    } catch (error) {
      _reportError(error);
    } finally {
      if (mounted) {
        setState(() => _loadingInitial = false);
      }
    }
  }

  void _setNotice(
    String text, {
    String? detail,
    bool isError = false,
    AccountPlatform? platform,
    bool isQrSuccess = false,
    bool isQqWindowSuccess = false,
    bool showSnackBar = true,
  }) {
    if (!mounted) return;
    setState(() {
      _notice = _Notice(
        text: text,
        detail: detail,
        isError: isError,
        platform: platform,
        isQrSuccess: isQrSuccess,
        isQqWindowSuccess: isQqWindowSuccess,
      );
    });
    if (isQqWindowSuccess || isQrSuccess) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _overviewKey.currentContext;
        if (mounted && target != null && target.mounted) {
          unawaited(
            Scrollable.ensureVisible(
              target,
              duration: Motion.duration(context, Motion.normal),
              curve: Motion.easeOut,
            ),
          );
        }
      });
    }
    if (showSnackBar &&
        !isQrSuccess &&
        !isQqWindowSuccess &&
        Scaffold.maybeOf(context) != null &&
        ScaffoldMessenger.maybeOf(context) != null) {
      message(context, detail == null ? text : '$text（$detail）');
    }
  }

  void _reportError(Object error, {bool showSnackBar = true}) {
    if (error is AccountException) {
      if (error.code == AccountErrorCode.cancelled) {
        _setNotice(
          _safeAccountErrorText(
            error,
            fallback: tr(context, '操作已取消', 'Canceled'),
          ),
          showSnackBar: showSnackBar,
        );
        return;
      }
      final detail = _errorDetail(error);
      _setNotice(
        _safeAccountErrorText(error),
        detail: detail,
        isError: true,
        showSnackBar: showSnackBar,
      );
      return;
    }
    _setNotice(
      _safeAccountErrorText(error),
      isError: true,
      showSnackBar: showSnackBar,
    );
  }

  String? _errorDetail(AccountException error) {
    if (error.code == AccountErrorCode.rateLimited &&
        error.retryAfter != null) {
      final seconds = error.retryAfter!.inSeconds.clamp(1, 3600);
      return tr(
        context,
        '平台接口触发限流，请约 $seconds 秒后重试。',
        'Rate limited. Try again in about $seconds seconds.',
      );
    }
    if (error.code == AccountErrorCode.noDevice) {
      return tr(
        context,
        '请先在电脑或移动设备上打开 Spotify 并激活播放，再点击“刷新设备”。',
        'Start playback on a Spotify device, then refresh devices.',
      );
    }
    return null;
  }

  Future<bool> _runAction(
    Future<void> Function() action, {
    String? successMessage,
  }) async {
    try {
      await action();
      if (successMessage != null && mounted) {
        _setNotice(successMessage);
      }
      return true;
    } catch (error) {
      _reportError(error);
      return false;
    }
  }

  bool _hasQr(AccountPlatform platform) =>
      widget.controller.qrMethods(platform).isNotEmpty;

  bool _supportsQqWindowSignIn(AccountState state) =>
      state.platform == AccountPlatform.qq &&
      _hasQr(AccountPlatform.qq) &&
      state.capabilities.canOpenWebsite;

  Future<void> _install(AccountState state) async {
    if (_hasQr(state.platform)) {
      await _startQrFlow(state);
      return;
    }
    final choice = await showAccountInstallDialog(context, state);
    if (choice == AccountInstallChoice.cancel || !mounted) return;
    if (choice == AccountInstallChoice.connect) {
      final platform = state.platform;
      final controller = widget.controller;
      final success = await _runAction(() async {
        await controller.install(platform);
        if (mounted) await controller.setEnabled(platform, true);
      });
      if (!success || !mounted) return;
      final current = controller.state(platform);
      if (!current.enabled || current.authorized) return;
      if (platform == AccountPlatform.spotify &&
          controller.spotifyClientId == null) {
        setState(() => _views[platform]!.showSpotifyConfig = true);
        await _scrollToPlatformCard(platform);
      } else if (current.capabilities.canAuthorize) {
        await _login(current);
      } else if (platform == AccountPlatform.apple) {
        setState(() => _views[platform]!.showWebFallback = true);
        _setNotice(
          tr(
            context,
            windowsDesktop
                ? '可连接 Windows 上的 Apple Music 或从官网同步歌单。'
                : '此版本暂时无法使用 MusicKit，可连接本机「音乐」或从官网同步歌单。',
            windowsDesktop
                ? 'Connect Apple Music on Windows or sync on the web.'
                : 'MusicKit unavailable. Connect Music on this Mac or sync on the web.',
          ),
        );
        await _scrollToPlatformCard(platform);
      }
      return;
    }
    await _runAction(
      () => widget.controller.install(state.platform),
      successMessage: tr(
        context,
        '已安装「${state.capabilities.name}」，请按需手动开启开关。',
        'Installed ${state.capabilities.name}. Turn it on when ready.',
      ),
    );
  }

  bool _isQrFlowActive(AccountPlatform platform) {
    if (platform == AccountPlatform.qq && _qqWindowFlowActive) return true;
    if (_activeQrDialogPlatform == platform) return true;
    final qr = widget.controller.qrLogin(platform);
    if (qr == null) return false;
    return qr.phase == QrPhase.preparing ||
        qr.phase == QrPhase.waiting ||
        qr.phase == QrPhase.scanned ||
        qr.phase == QrPhase.verifying;
  }

  Future<void> _openDetail(AccountPlatform platform) async {
    if (!mounted || !widget.directory || _detail == platform) return;
    setState(() => _detail = platform);
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _connectPlayer(AccountState state) async {
    final success = await _runAction(
      () => widget.controller.connectPlayer(state.platform),
    );
    if (success && mounted) {
      setState(() {
        final view = _views[state.platform]!;
        view.clearAllSessionData();
        view.showSpotifyConfig = false;
      });
    }
  }

  Future<void> _scrollToPlatformCard(AccountPlatform platform) async {
    await _openDetail(platform);
    final targetContext = _cardKeys[platform]?.currentContext;
    if (targetContext == null || !targetContext.mounted || !mounted) return;
    await Scrollable.ensureVisible(
      targetContext,
      duration: Motion.duration(context, Motion.normal),
      curve: Motion.easeOut,
      alignment: 0.08,
    );
  }

  Future<void> _scrollToPlatformWebPanel(AccountPlatform platform) async {
    await _openDetail(platform);
    if (!mounted) return;
    final cardContext = _cardKeys[platform]?.currentContext;
    if (cardContext != null && cardContext.mounted) {
      await Scrollable.ensureVisible(
        cardContext,
        duration: Motion.duration(context, Motion.normal),
        curve: Motion.easeOut,
        alignment: 0.06,
      );
    }
    if (!mounted) return;
    final panelContext = _webPanelKeys[platform]?.currentContext;
    if (panelContext != null && panelContext.mounted) {
      await Scrollable.ensureVisible(
        panelContext,
        duration: Motion.duration(context, Motion.normal),
        curve: Motion.easeOut,
        alignment: 0.25,
      );
    }
  }

  Future<void> _fallbackToWebsiteLogin(AccountPlatform platform) async {
    final latest = widget.controller.state(platform);
    if (!supportsWebSessionSync(latest)) return;
    if (Scaffold.maybeOf(context) != null) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    final view = _views[platform]!;
    setState(() {
      view.showWebFallback = true;
      view.webError = null;
      view.webInvalidated = false;
      if (_notice?.isQrSuccess == true && _notice?.platform == platform) {
        _notice = null;
      }
    });
    final opened = await _navigateWebsite(
      latest,
      'login',
      actionKind: AccountWebActionKind.login,
      showSnackBarOnError: false,
    );
    if (!mounted) return;
    if (opened) {
      final detail = platform == AccountPlatform.qq
          ? tr(
              context,
              '请在官方隔离窗口用同一 QQ 完成登录并返回 QQ 音乐个人曲库，再回到应用点击下方「登录完成后同步」（网页登录独立于扫码授权，不会标记为 API 已授权）。',
              'Sign in with the same QQ account, open your QQ Music library and sync. Web sign-in does not grant API access.',
            )
          : tr(
              context,
              '网页登录独立于扫码授权，不会标记为 API 已授权；请在隔离窗口完成登录后点击下方「登录完成后同步」，或先点「前往官网曲库页」再同步。',
              'Sign in in the isolated browser and sync the library page. Web sign-in does not grant API access.',
            );
      _setNotice(
        tr(
          context,
          '已为「${latest.capabilities.name}」打开官方隔离官网登录页',
          'Opened the ${latest.capabilities.name} login page in an isolated window',
        ),
        detail: detail,
        platform: platform,
        showSnackBar: false,
      );
    }
    await _scrollToPlatformWebPanel(platform);
  }

  Future<void> _startQqWindowFlow(AccountState state) async {
    if (!_supportsQqWindowSignIn(state)) {
      await _startQrFlow(state);
      return;
    }
    if (_qqWindowFlowActive || _activeQrDialogPlatform != null) return;

    if (!state.installed) {
      final choice = await showQqSignInConsentDialog(context, state);
      if (!mounted || choice == AccountQrConsentChoice.cancel) return;
      if (choice == AccountQrConsentChoice.installOnly) {
        await _runAction(
          () => widget.controller.install(AccountPlatform.qq),
          successMessage: tr(
            context,
            '已安装「${state.capabilities.name}」，开启开关后即可扫码登录。',
            'Installed ${state.capabilities.name}. Enable it to scan a code.',
          ),
        );
        return;
      }
      final installed = await _runAction(
        () => widget.controller.install(AccountPlatform.qq),
      );
      if (!installed || !mounted) return;
      final enabled = await _runAction(
        () => widget.controller.setEnabled(AccountPlatform.qq, true),
      );
      if (!enabled || !mounted) return;
    } else if (!state.enabled) {
      final enabled = await _runAction(
        () => widget.controller.setEnabled(AccountPlatform.qq, true),
      );
      if (!enabled || !mounted) return;
    }

    if (Scaffold.maybeOf(context) != null) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }

    final methods = widget.controller.qrMethods(AccountPlatform.qq);
    setState(() => _qqWindowFlowActive = true);
    late final QqSignInDialogOutcome outcome;
    try {
      outcome = await showQqSignInWindowDialog(
        context,
        controller: widget.controller,
        allowWechatFallback: methods.containsKey('wechat'),
        allowDirectQrFallback: methods.isNotEmpty,
      );
    } finally {
      if (mounted && _qqWindowFlowActive) {
        setState(() => _qqWindowFlowActive = false);
      }
    }
    if (!mounted) return;

    final latest = widget.controller.state(AccountPlatform.qq);
    switch (outcome) {
      case QqSignInDialogOutcome.switchToWechatQr:
        await _startQrFlow(latest, initialMethod: 'wechat');
        return;
      case QqSignInDialogOutcome.switchToDirectQqQr:
        await _startQrFlow(latest, initialMethod: 'qq');
        return;
      case QqSignInDialogOutcome.cancelled:
        return;
      case QqSignInDialogOutcome.signedIn:
        final snapshot = widget.controller.webSnapshot(AccountPlatform.qq);
        if (snapshot == null || snapshot.state != 'signedIn') return;
        final view = _views[AccountPlatform.qq]!;
        setState(() {
          _qqAutoBannerDismissed = false;
          view.qqAutoSignInSession = true;
          view.showWebFallback = true;
          view.hadWebSnapshot = true;
          view.webAction = null;
          view.webTargetName = null;
          view.webTargetId = null;
          view.webInvalidated = false;
          view.webError = null;
        });
        final nickname = snapshot.name.trim();
        _setNotice(
          nickname.isNotEmpty
              ? tr(
                  context,
                  'QQ 音乐已连接（官方 QQ 扫码）· $nickname',
                  'QQ Music connected · $nickname',
                )
              : tr(context, 'QQ 音乐已连接（官方 QQ 扫码）', 'QQ Music connected'),
          platform: AccountPlatform.qq,
          isQqWindowSuccess: true,
          showSnackBar: false,
        );
        return;
    }
  }

  Future<void> _startQrFlow(AccountState state, {String? initialMethod}) async {
    final platform = state.platform;
    if (!_hasQr(platform)) return;
    final wasAuthorized = state.installed && state.enabled && state.authorized;

    if (!state.installed) {
      final choice = await showAccountQrConsentDialog(context, state);
      if (!mounted || choice == AccountQrConsentChoice.cancel) return;
      if (choice == AccountQrConsentChoice.installOnly) {
        await _runAction(
          () => widget.controller.install(platform),
          successMessage: tr(
            context,
            '已安装「${state.capabilities.name}」，开启开关后即可扫码登录。',
            'Installed ${state.capabilities.name}. Enable it to scan a code.',
          ),
        );
        return;
      }
      final installed = await _runAction(
        () => widget.controller.install(platform),
      );
      if (!installed || !mounted) return;
      final enabled = await _runAction(
        () => widget.controller.setEnabled(platform, true),
      );
      if (!enabled || !mounted) return;
    } else if (!state.enabled) {
      final enabled = await _runAction(
        () => widget.controller.setEnabled(platform, true),
      );
      if (!enabled || !mounted) return;
    }

    var fallbackToWebsite = false;
    var switchToQqWindow = false;
    setState(() => _activeQrDialogPlatform = platform);
    late final bool succeeded;
    try {
      succeeded = await showAccountQrLoginDialog(
        context,
        controller: widget.controller,
        platform: platform,
        initialMethod: initialMethod,
        onFallbackToWebsite: () => fallbackToWebsite = true,
        onSwitchToQqWindow:
            platform == AccountPlatform.qq &&
                widget.controller.state(platform).capabilities.canOpenWebsite
            ? () => switchToQqWindow = true
            : null,
      );
    } finally {
      if (mounted && _activeQrDialogPlatform == platform) {
        setState(() => _activeQrDialogPlatform = null);
      }
    }
    if (!mounted) return;

    if (switchToQqWindow) {
      await _startQqWindowFlow(widget.controller.state(AccountPlatform.qq));
      return;
    }

    if (fallbackToWebsite) {
      await _fallbackToWebsiteLogin(platform);
      return;
    }

    final latest = widget.controller.state(platform);
    final becameAuthorized =
        !wasAuthorized &&
        latest.installed &&
        latest.enabled &&
        latest.authorized;
    if ((!succeeded && !becameAuthorized) ||
        !latest.installed ||
        !latest.enabled ||
        !latest.authorized) {
      return;
    }

    final nickname = latest.profile?.name.trim();
    _setNotice(
      nickname != null && nickname.isNotEmpty
          ? tr(
              context,
              '已登录「${latest.capabilities.name}」· $nickname',
              'Signed in to ${latest.capabilities.name} · $nickname',
            )
          : tr(
              context,
              '已登录「${latest.capabilities.name}」',
              'Signed in to ${latest.capabilities.name}',
            ),
      platform: platform,
      isQrSuccess: true,
    );
    await _openLibraryAndLoad(latest, retryIfFailed: true);
  }

  Future<void> _recheckQrLogin(AccountState state) async {
    if (!_hasQr(state.platform)) return;
    final ok = await _runAction(
      () => widget.controller.recheckQrLogin(state.platform),
    );
    if (!ok || !mounted) return;
    final latest = widget.controller.state(state.platform);
    if (latest.authorized) {
      final nickname = latest.profile?.name.trim();
      _setNotice(
        nickname != null && nickname.isNotEmpty
            ? tr(
                context,
                '已恢复「${latest.capabilities.name}」登录 · $nickname',
                'Restored ${latest.capabilities.name} session · $nickname',
              )
            : tr(
                context,
                '已恢复「${latest.capabilities.name}」登录状态',
                'Restored ${latest.capabilities.name} session',
              ),
        platform: state.platform,
        isQrSuccess: true,
      );
      await _openLibraryAndLoad(latest, retryIfFailed: true);
    }
  }

  Future<void> _quickQrAction(AccountState state) async {
    if (state.installed && state.enabled && state.authorized) {
      await _openLibraryAndLoad(state, retryIfFailed: true);
      if (mounted) {
        await _scrollToPlatformCard(state.platform);
      }
      return;
    }
    if (state.installed &&
        state.enabled &&
        state.authorization == AccountAuthorization.unavailable) {
      await _recheckQrLogin(state);
      return;
    }
    if (_supportsQqWindowSignIn(state)) {
      final qqWebSnapshot = widget.controller.webSnapshot(AccountPlatform.qq);
      if (state.installed &&
          state.enabled &&
          qqWebSnapshot?.state == 'signedIn') {
        setState(() {
          _views[AccountPlatform.qq]!.showWebFallback = true;
        });
        await _scrollToPlatformWebPanel(AccountPlatform.qq);
        return;
      }
    }
    await _startQrFlow(state);
  }

  Future<void> _openLibraryAndLoad(
    AccountState state, {
    bool retryIfFailed = false,
  }) async {
    final view = _views[state.platform]!;
    if (!view.expandedLibrary) {
      setState(() => view.expandedLibrary = true);
    }
    final shouldLoadPlaylists =
        state.capabilities.canReadPlaylists &&
        (!view.playlistsLoaded ||
            (retryIfFailed && view.playlistsError != null));
    if (shouldLoadPlaylists) {
      await _loadPlaylists(state.platform, reset: true);
    }
    if (!mounted) return;
    final refreshed = widget.controller.state(state.platform);
    if (!refreshed.installed || !refreshed.enabled || !refreshed.authorized) {
      return;
    }
    if (state.platform == AccountPlatform.spotify &&
        !refreshed.desktop &&
        refreshed.capabilities.canControlPlayback &&
        view.devices.isEmpty) {
      await _loadDevices(state.platform);
    }
  }

  Future<void> _toggleEnabled(AccountState state, bool enabled) async {
    final view = _views[state.platform]!;
    if (!enabled) {
      view.clearAllSessionData();
    }
    await _runAction(
      () => widget.controller.setEnabled(state.platform, enabled),
      successMessage: enabled
          ? tr(
              context,
              '已开启「${state.capabilities.name}」。',
              'Enabled ${state.capabilities.name}',
            )
          : tr(
              context,
              '已停用「${state.capabilities.name}」。',
              'Disabled ${state.capabilities.name}',
            ),
    );
  }

  Future<void> _uninstall(AccountState state) async {
    final confirmed = await showAccountUninstallDialog(context, state);
    if (!confirmed || !mounted) return;
    _views[state.platform]!.clearAllSessionData();
    await _runAction(
      () => widget.controller.uninstall(state.platform),
      successMessage: tr(
        context,
        '已卸载「${state.capabilities.name}」并清理本机授权与网页会话。',
        'Removed ${state.capabilities.name} and cleared local access and web sessions.',
      ),
    );
  }

  Future<void> _login(AccountState state) async {
    if (state.platform == AccountPlatform.spotify &&
        (widget.controller.spotifyClientId == null ||
            widget.controller.spotifyClientId!.isEmpty)) {
      setState(() {
        _views[AccountPlatform.spotify]!.showSpotifyConfig = true;
      });
      _setNotice(
        tr(
          context,
          '请先配置 Spotify 公开 Client ID',
          'Set a public Spotify Client ID first',
        ),
        detail: tr(
          context,
          '保存 32 位十六进制 Client ID 后即可发起 PKCE 授权。',
          'Enter a 32-digit hexadecimal Client ID to use PKCE.',
        ),
        isError: true,
      );
      return;
    }
    await _runAction(() => widget.controller.login(state.platform));
  }

  Future<void> _logout(AccountState state) async {
    _views[state.platform]!.clearAllSessionData();
    final hasQr = _hasQr(state.platform);
    final isWebsiteOnly =
        !hasQr &&
        !state.capabilities.canAuthorize &&
        state.platform != AccountPlatform.apple &&
        state.platform != AccountPlatform.spotify;
    final isAppleWebFallback =
        state.platform == AccountPlatform.apple &&
        state.enabled &&
        !state.authorized;
    await _runAction(
      () async {
        await widget.controller.logout(state.platform);
        if (mounted && isAppleWebFallback && !state.desktop) {
          setState(() => _views[state.platform]!.showWebFallback = true);
        }
      },
      successMessage: state.desktop
          ? tr(context, '已断开本机播放器连接', 'Disconnected from local player')
          : hasQr
          ? tr(
              context,
              '已退出「${state.capabilities.name}」登录并清理本机凭据。',
              'Signed out of ${state.capabilities.name} and cleared local credentials.',
            )
          : isWebsiteOnly || isAppleWebFallback
          ? tr(
              context,
              '已清除「${state.capabilities.name}」隔离官网会话数据。',
              'Cleared the ${state.capabilities.name} web session.',
            )
          : tr(
              context,
              '已注销「${state.capabilities.name}」本机授权。',
              'Revoked local access to ${state.capabilities.name}.',
            ),
    );
  }

  Future<void> _openSodaClient(AccountState state) async {
    if (!state.installed || !state.enabled) return;
    final view = _views[AccountPlatform.soda]!;
    setState(() => view.sodaError = null);
    try {
      await widget.controller.openSodaClient();
      if (!mounted) return;
      final hasQr = _hasQr(AccountPlatform.soda);
      _setNotice(
        tr(context, '已请求打开汽水音乐官方客户端', 'Requested to open Soda Music'),
        detail: hasQr
            ? tr(
                context,
                '客户端与 XLMusic 的登录状态相互独立。要在这里查看歌单，请用抖音扫码。',
                'Scan with Douyin to see playlists here. The apps have separate sessions.',
              )
            : tr(
                context,
                '登录在官方客户端内完成，XLMusic 不读取账号或同步歌单。',
                'Sign in in the official app. XLMusic does not read account details or sync playlists.',
              ),
      );
    } catch (error) {
      if (!mounted) return;
      final chineseError = _sodaErrorMessage(error);
      setState(() => view.sodaError = chineseError);
      _reportError(
        error is AccountException
            ? AccountException(
                error.code,
                chineseError,
                retryAfter: error.retryAfter,
              )
            : AccountException(AccountErrorCode.native, chineseError),
      );
    }
  }

  String _sodaErrorMessage(Object error) {
    if (error is AccountException) {
      final raw = error.message.trim();
      if (raw.isNotEmpty && RegExp(r'[\u4e00-\u9fff]').hasMatch(raw)) {
        return raw;
      }
      return switch (error.code) {
        AccountErrorCode.notFound => tr(
          context,
          '未在本机找到汽水音乐官方客户端，请先安装官方签名版后再试。',
          'Install the official Soda Music app first.',
        ),
        AccountErrorCode.forbidden => tr(
          context,
          '汽水音乐客户端签名校验未通过，出于安全限制已阻止启动。',
          'Could not verify the Soda Music signature. Launch blocked.',
        ),
        AccountErrorCode.inactive => tr(
          context,
          '请先安装并开启汽水音乐插件后再打开官方客户端。',
          'Install and enable the Soda Music plugin first.',
        ),
        AccountErrorCode.timeout => tr(
          context,
          '打开汽水音乐官方客户端超时，请稍后重试。',
          'Soda Music took too long to open. Try again.',
        ),
        AccountErrorCode.unsupported => tr(
          context,
          '当前系统环境不支持直接打开汽水音乐官方客户端。',
          'This system cannot open Soda Music directly.',
        ),
        AccountErrorCode.cancelled => tr(
          context,
          '已取消打开汽水音乐官方客户端。',
          'Launch canceled.',
        ),
        _ => tr(
          context,
          '无法打开汽水音乐官方客户端，请确认已安装官方签名版后重试。',
          'Check that the official Soda Music app is installed and try again.',
        ),
      };
    }
    return tr(
      context,
      '无法打开汽水音乐官方客户端，请确认已安装官方签名版后重试。',
      'Check that the official Soda Music app is installed and try again.',
    );
  }

  Future<void> _openWebsite(AccountState state) async {
    final view = _views[state.platform]!;
    view.webActionInFlight = true;
    view.webError = null;
    view.webInvalidated = false;
    try {
      await widget.controller.openWebsite(state.platform);
      if (!mounted) return;
      setState(() {
        view.showWebFallback = true;
        view.webActionInFlight = false;
        view.hadWebSnapshot = false;
        view.webAction = AccountWebActionKind.open;
        view.webTargetName = null;
        view.webTargetId = null;
        view.webInvalidated = false;
        view.webError = null;
      });
    } catch (error) {
      if (!mounted) return;
      _handleWebError(state.platform, error);
    }
  }

  Future<bool> _navigateWebsite(
    AccountState state,
    String destination, {
    required AccountWebActionKind actionKind,
    String? targetName,
    String? targetId,
    bool showSnackBarOnError = true,
  }) async {
    final view = _views[state.platform]!;
    view.showWebFallback = true;
    view.webActionInFlight = true;
    view.webError = null;
    view.webInvalidated = false;
    try {
      await widget.controller.navigateWebsite(state.platform, destination);
      if (!mounted) return false;
      setState(() {
        view.showWebFallback = true;
        view.webActionInFlight = false;
        view.hadWebSnapshot = false;
        view.webAction = actionKind;
        view.webTargetName = targetName;
        view.webTargetId = targetId;
        view.webInvalidated = false;
        view.webError = null;
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      _handleWebError(state.platform, error, showSnackBar: showSnackBarOnError);
      return false;
    }
  }

  Future<void> _syncWebsite(AccountState state) async {
    final view = _views[state.platform]!;
    view.webActionInFlight = true;
    view.webError = null;
    view.webInvalidated = false;
    try {
      await widget.controller.syncWebsite(state.platform);
      if (!mounted) return;
      final snapshot = widget.controller.webSnapshot(state.platform);
      setState(() {
        view.webActionInFlight = false;
        if (snapshot != null) {
          view.hadWebSnapshot = true;
          view.webAction = null;
          view.webInvalidated = false;
          view.webError = null;
          if (snapshot.state != 'signedIn') {
            view.webTargetName = null;
            view.webTargetId = null;
          }
        } else {
          view.hadWebSnapshot = false;
        }
      });
    } catch (error) {
      if (!mounted) return;
      _handleWebError(state.platform, error);
    }
  }

  void _handleWebError(
    AccountPlatform platform,
    Object error, {
    bool showSnackBar = true,
  }) {
    final view = _views[platform]!;
    final latestState = widget.controller.state(platform);
    final stillActive = supportsWebSessionSync(latestState);
    setState(() {
      view.webActionInFlight = false;
      view.hadWebSnapshot = false;
      view.webAction = null;
      view.webTargetName = null;
      view.webTargetId = null;
      if (!stillActive) {
        view.clearWebContext();
      } else if (error is AccountException &&
          error.code == AccountErrorCode.cancelled) {
        view.webInvalidated = true;
        view.webError = null;
      } else if (error is AccountException) {
        view.webError = error;
        view.webInvalidated = false;
      } else {
        view.webError = AccountException(
          AccountErrorCode.native,
          _safeAccountErrorText(
            error,
            fallback: tr(
              context,
              '官网会话同步失败，请稍后重试',
              'Web sync failed. Try again.',
            ),
          ),
        );
        view.webInvalidated = false;
      }
    });
    _reportError(error, showSnackBar: showSnackBar);
  }

  Future<void> _saveSpotifyClientId(String value) async {
    final ok = await _runAction(
      () => widget.controller.setSpotifyClientId(value),
      successMessage: tr(
        context,
        '已保存 Spotify Client ID。',
        'Spotify Client ID saved.',
      ),
    );
    if (ok && mounted) {
      setState(() {
        _views[AccountPlatform.spotify]!.showSpotifyConfig = false;
      });
    }
  }

  Future<void> _clearSpotifyClientId() async {
    await _runAction(
      () => widget.controller.setSpotifyClientId(null),
      successMessage: tr(
        context,
        '已清除自定义的 Spotify Client ID。',
        'Custom Spotify Client ID removed.',
      ),
    );
  }

  Future<void> _openSpotifyAccessSettings() async {
    await _runAction(() => widget.controller.openSpotifyAccessSettings());
  }

  Future<void> _readSpotifyProfile() async {
    await _runAction(
      () async {
        await widget.controller.readSpotifyProfile();
      },
      successMessage: tr(
        context,
        '已更新 Spotify 账号资料。',
        'Spotify profile updated.',
      ),
    );
  }

  Future<void> _toggleLibraryDrawer(AccountState state) async {
    final view = _views[state.platform]!;
    final nextExpanded = !view.expandedLibrary;
    setState(() => view.expandedLibrary = nextExpanded);
    if (!nextExpanded) return;

    // AccountController runs one active operation per platform at a time, so
    // initial drawer hydration executes sequentially.
    if (state.capabilities.canReadPlaylists && view.playlists.isEmpty) {
      await _loadPlaylists(state.platform, reset: true);
    }
    if (!mounted) return;
    final refreshed = widget.controller.state(state.platform);
    if (!refreshed.installed || !refreshed.enabled || !refreshed.authorized) {
      return;
    }
    if (state.platform == AccountPlatform.spotify &&
        !refreshed.desktop &&
        refreshed.capabilities.canControlPlayback &&
        view.devices.isEmpty) {
      await _loadDevices(state.platform);
    }
  }

  Future<void> _loadPlaylists(
    AccountPlatform platform, {
    required bool reset,
  }) async {
    final view = _views[platform]!;
    if (view.loadingPlaylists) return;
    final offset = reset ? 0 : view.playlistsNextOffset;
    if (offset == null) return;

    final requestId = ++view.playlistsRequestId;
    setState(() {
      view.loadingPlaylists = true;
      view.playlistsError = null;
    });
    try {
      final accounts.AccountPage page = await widget.controller.playlists(
        platform,
        offset: offset,
        limit: _pageSize,
      );
      if (!mounted || view.playlistsRequestId != requestId) return;
      setState(() {
        if (reset) {
          view.playlists = List<AccountItem>.of(page.items);
          view.selectedPlaylist = null;
          view.tracks = const [];
          view.tracksNextOffset = null;
          view.tracksError = null;
        } else {
          final existing = view.playlists.map((item) => item.id).toSet();
          view.playlists = [
            ...view.playlists,
            for (final item in page.items)
              if (existing.add(item.id)) item,
          ];
        }
        view.playlistsNextOffset = page.nextOffset;
        view.playlistsError = null;
        view.playlistsLoaded = true;
      });
    } catch (error) {
      final safeMessage = _safeAccountErrorText(
        error,
        fallback: tr(
          context,
          '读取个人歌单失败，请稍后重试',
          'Could not load playlists. Try again.',
        ),
      );
      if (mounted && view.playlistsRequestId == requestId) {
        setState(() {
          view.playlistsError = safeMessage;
        });
      }
      final keepQrSuccessBanner =
          _notice?.isQrSuccess == true && _notice?.platform == platform;
      if (!keepQrSuccessBanner) {
        _reportError(error);
      }
    } finally {
      if (mounted && view.playlistsRequestId == requestId) {
        setState(() => view.loadingPlaylists = false);
      }
    }
  }

  Future<void> _selectPlaylist(
    AccountPlatform platform,
    AccountItem playlist,
  ) async {
    final view = _views[platform]!;
    setState(() {
      view.selectedPlaylist = playlist;
      view.tracks = const [];
      view.tracksNextOffset = 0;
    });
    await _loadTracks(platform, playlist.id, reset: true);
  }

  Future<void> _loadTracks(
    AccountPlatform platform,
    String playlistId, {
    required bool reset,
  }) async {
    final view = _views[platform]!;
    final offset = reset ? 0 : view.tracksNextOffset;
    if (offset == null) return;

    final requestId = ++view.tracksRequestId;
    setState(() {
      view.loadingTracks = true;
      view.tracksError = null;
    });
    try {
      final accounts.AccountPage page = await widget.controller.tracks(
        platform,
        playlistId,
        offset: offset,
        limit: _pageSize,
      );
      if (!mounted ||
          view.tracksRequestId != requestId ||
          view.selectedPlaylist?.id != playlistId) {
        return;
      }
      setState(() {
        if (reset) {
          view.tracks = List<AccountItem>.of(page.items);
        } else {
          final existing = view.tracks.map((item) => item.id).toSet();
          view.tracks = [
            ...view.tracks,
            for (final item in page.items)
              if (existing.add(item.id)) item,
          ];
        }
        view.tracksNextOffset = page.nextOffset;
        view.tracksError = null;
      });
    } catch (error) {
      if (mounted &&
          view.tracksRequestId == requestId &&
          view.selectedPlaylist?.id == playlistId) {
        setState(() {
          view.tracksError = _safeAccountErrorText(
            error,
            fallback: tr(
              context,
              '读取歌单曲目失败，请稍后重试',
              'Could not load tracks. Try again.',
            ),
          );
        });
      }
      _reportError(error);
    } finally {
      if (mounted && view.tracksRequestId == requestId) {
        setState(() => view.loadingTracks = false);
      }
    }
  }

  Future<void> _loadDevices(AccountPlatform platform) async {
    final view = _views[platform]!;
    if (view.loadingDevices) return;
    final requestId = ++view.devicesRequestId;
    setState(() => view.loadingDevices = true);
    try {
      final devices = await widget.controller.playbackDevices(platform);
      if (!mounted || view.devicesRequestId != requestId) return;
      setState(() {
        view.devices = List<AccountDevice>.of(devices);
        if (view.selectedDeviceId != null &&
            !view.devices.any((d) => d.id == view.selectedDeviceId)) {
          view.selectedDeviceId = null;
        }
      });
    } catch (error) {
      _reportError(error);
    } finally {
      if (mounted && view.devicesRequestId == requestId) {
        setState(() => view.loadingDevices = false);
      }
    }
  }

  Future<void> _playTrack(AccountPlatform platform, AccountItem track) async {
    final playback = widget.cloudPlayback;
    final source = (platform: platform, web: false);
    if (playback != null && playback.canPlay(source)) {
      final tracks = _views[platform]!.tracks;
      await playback.play(source, tracks, tracks.indexOf(track));
      return;
    }
    if (!widget.controller.state(platform).capabilities.canControlPlayback) {
      return;
    }
    final deviceId = platform == AccountPlatform.spotify
        ? _views[platform]!.selectedDeviceId
        : null;
    await _runAction(
      () => widget.controller.play(platform, track.id, deviceId: deviceId),
      successMessage: tr(
        context,
        '已发送播放指令：${track.name}',
        'Play requested · ${track.name}',
      ),
    );
  }

  Future<void> _pausePlayback(AccountPlatform platform) async {
    if (!widget.controller.state(platform).capabilities.canControlPlayback) {
      return;
    }
    final deviceId = platform == AccountPlatform.spotify
        ? _views[platform]!.selectedDeviceId
        : null;
    await _runAction(
      () => widget.controller.pause(platform, deviceId: deviceId),
      successMessage: tr(context, '已发送暂停指令。', 'Pause requested.'),
    );
  }

  Future<void> _resumePlayback(AccountPlatform platform) async {
    if (!widget.controller.state(platform).capabilities.canControlPlayback) {
      return;
    }
    final deviceId = platform == AccountPlatform.spotify
        ? _views[platform]!.selectedDeviceId
        : null;
    await _runAction(
      () => widget.controller.resume(platform, deviceId: deviceId),
      successMessage: tr(context, '已发送继续播放指令。', 'Resume requested.'),
    );
  }

  void _openAutomaticQqPlaylist(AccountItem item) {
    final openDetail = widget.onOpenPlaylistDetail;
    if (openDetail != null) {
      openDetail(item);
      return;
    }
    widget.onOpenPlaylists?.call();
  }

  void _openAutomaticQqFavoriteTrack() {
    if (widget.controller.webSnapshot(AccountPlatform.qq)?.showsFavorites ==
        true) {
      widget.onOpenFavorites?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final states = widget.controller.states;
    final loaded = widget.controller.loaded;
    final installedCount = states.where((s) => s.installed).length;
    final enabledCount = states.where((s) => s.enabled).length;
    final authorizedCount = states
        .where((s) => s.installed && s.enabled && s.authorized)
        .length;
    final webSignedInCount = states
        .where(
          (s) =>
              supportsWebSessionSync(s) &&
              widget.controller.webSnapshot(s.platform)?.state == 'signedIn',
        )
        .length;
    final qrStates = [
      for (final s in states)
        if (_hasQr(s.platform)) s,
    ];
    final webSnapshots = <AccountPlatform, AccountWebSnapshot?>{
      for (final s in states)
        s.platform: widget.controller.webSnapshot(s.platform),
    };
    final qqState = widget.controller.state(AccountPlatform.qq);
    final qqSnapshot = webSnapshots[AccountPlatform.qq];
    final qqAutoSession =
        widget.controller.hasAutomaticQqLibrary ||
        (_views[AccountPlatform.qq]!.qqAutoSignInSession &&
            qqState.installed &&
            qqState.enabled &&
            qqSnapshot?.state == 'signedIn');
    final qqMethods = widget.controller.qrMethods(AccountPlatform.qq);

    final directory = widget.directory && _detail == null;
    final showAutoQqBanner =
        (!widget.directory ||
            _detail == AccountPlatform.qq ||
            _notice?.isQqWindowSuccess == true) &&
        (_notice?.isQqWindowSuccess == true ||
            (_notice == null && qqAutoSession && !_qqAutoBannerDismissed)) &&
        qqSnapshot != null &&
        qqSnapshot.state == 'signedIn';

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 580;

        final list = ListView(
          key: ValueKey(_detail),
          padding: EdgeInsets.fromLTRB(
            compact ? 2 : 4,
            compact ? 4 : 6,
            compact ? 2 : 4,
            24,
          ),
          children: [
            Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.directory)
                      SizedBox.shrink(key: _overviewKey)
                    else
                      _AccountOverviewHeader(
                        key: _overviewKey,
                        compact: compact,
                        loaded: loaded,
                        installedCount: installedCount,
                        enabledCount: enabledCount,
                        authorizedCount: authorizedCount,
                        webSignedInCount: webSignedInCount,
                        totalCount: states.length,
                        qrStates: qrStates,
                        views: _views,
                        webSnapshots: webSnapshots,
                        qqWindowSignInActive: _qqWindowFlowActive,
                        qqAutoSession: qqAutoSession,
                        onQuickQrAction: _quickQrAction,
                      ),
                    if (showAutoQqBanner) ...[
                      const SizedBox(height: 12),
                      QqWindowSignInSuccessBanner(
                        key: const ValueKey('qq-signin-success-banner'),
                        snapshot: qqSnapshot,
                        compact: compact,
                        onOpenFavorites: widget.onOpenFavorites,
                        onOpenPlaylists: widget.onOpenPlaylists,
                        onJumpToLibrary: () {
                          setState(() {
                            _views[AccountPlatform.qq]!.showWebFallback = true;
                          });
                          unawaited(
                            _scrollToPlatformWebPanel(AccountPlatform.qq),
                          );
                        },
                        onSelectPlaylist: (item) {
                          if (widget.onOpenPlaylistDetail != null ||
                              widget.onOpenPlaylists != null) {
                            _openAutomaticQqPlaylist(item);
                            return;
                          }
                          setState(() {
                            _views[AccountPlatform.qq]!.showWebFallback = true;
                          });
                          unawaited(
                            _scrollToPlatformWebPanel(AccountPlatform.qq),
                          );
                        },
                        onDismiss: () => setState(() {
                          _qqAutoBannerDismissed = true;
                          if (_notice?.isQqWindowSuccess == true) {
                            _notice = null;
                          }
                        }),
                      ),
                    ] else if (_notice case final notice?) ...[
                      const SizedBox(height: 12),
                      if (notice.isQrSuccess && notice.platform != null)
                        _AccountQrSuccessBanner(
                          key: ValueKey(
                            'account-qr-success-banner-${notice.platform!.name}',
                          ),
                          platform: notice.platform!,
                          title: notice.text,
                          view: _views[notice.platform!]!,
                          compact: compact,
                          onJumpToLibrary: () {
                            final current = widget.controller.state(
                              notice.platform!,
                            );
                            unawaited(_quickQrAction(current));
                          },
                          onDismiss: () => setState(() => _notice = null),
                        )
                      else
                        AccountNoticeBanner(
                          messageText: notice.text,
                          detailText: notice.detail,
                          isError: notice.isError,
                          onDismiss: () => setState(() => _notice = null),
                        ),
                    ],
                    if (!widget.directory ||
                        showAutoQqBanner ||
                        _notice != null)
                      const SizedBox(height: 14),
                    if (!loaded && _loadingInitial)
                      _AccountLoadingCard(palette: p)
                    else if (directory)
                      _AccountDirectory(
                        controller: widget.controller,
                        states: states,
                        compact: compact,
                        qrBusy: _isQrFlowActive,
                        onManage: _openDetail,
                        onQuick: _quickQrAction,
                        onConnectPlayer: _connectPlayer,
                        onInstall: _install,
                        onEnable: (s) => _toggleEnabled(s, true),
                      )
                    else
                      for (final state in states.where(
                        (s) => _detail == null || _detail == s.platform,
                      ))
                        KeyedSubtree(
                          key: _cardKeys[state.platform],
                          child: _AccountPlatformCard(
                            key: ValueKey(
                              'account-card-${state.platform.name}',
                            ),
                            state: state,
                            canUsePlayer: widget.controller.canConnectPlayer(
                              state.platform,
                            ),
                            canStartPlayer: widget.controller
                                .canStartPlayerConnection(state.platform),
                            playerStatus: widget.controller.playerStatus(
                              state.platform,
                            ),
                            onConnectPlayer: () => _connectPlayer(state),
                            onPlayerAction: (action) => _runAction(
                              () => widget.controller.controlPlayer(
                                state.platform,
                                action,
                              ),
                            ),
                            view: _views[state.platform]!,
                            webPanelKey: _webPanelKeys[state.platform]!,
                            webSnapshot: webSnapshots[state.platform],
                            hasQrLogin: _hasQr(state.platform),
                            supportsQqWindowSignIn: _supportsQqWindowSignIn(
                              state,
                            ),
                            qqAutoSignInSession:
                                state.platform == AccountPlatform.qq &&
                                qqAutoSession,
                            hasQqWechatMethod:
                                state.platform == AccountPlatform.qq &&
                                qqMethods.containsKey('wechat'),
                            qrActive: _isQrFlowActive(state.platform),
                            compact: compact,
                            spotifyClientId: widget.controller.spotifyClientId,
                            onInstall: () => _install(state),
                            onStartQrLogin: () => _startQrFlow(state),
                            onStartQqWindowSignIn: () =>
                                _startQqWindowFlow(state),
                            onStartQqWechatQr: () =>
                                _startQrFlow(state, initialMethod: 'wechat'),
                            onOpenFavorites: widget.onOpenFavorites,
                            onOpenPlaylists: widget.onOpenPlaylists,
                            onRecheckQrLogin: () => _recheckQrLogin(state),
                            onToggleEnabled: (value) =>
                                _toggleEnabled(state, value),
                            onUninstall: () => _uninstall(state),
                            onLogin: () => _login(state),
                            onCancelLogin: () =>
                                widget.controller.cancelLogin(state.platform),
                            onLogout: () => _logout(state),
                            onOpenWebsite: () => _openWebsite(state),
                            onToggleWebFallback: () => setState(() {
                              final view = _views[state.platform]!;
                              view.showWebFallback = !view.showWebFallback;
                            }),
                            onOpenSodaClient: () => _openSodaClient(state),
                            onNavigateWebLogin: () => _navigateWebsite(
                              state,
                              'login',
                              actionKind: AccountWebActionKind.login,
                            ),
                            onNavigateWebLibrary: () => _navigateWebsite(
                              state,
                              'library',
                              actionKind: AccountWebActionKind.library,
                            ),
                            onSyncWebsite: () => _syncWebsite(state),
                            onSelectWebPlaylist: (item) =>
                                state.platform == AccountPlatform.qq &&
                                    qqAutoSession
                                ? _openAutomaticQqPlaylist(item)
                                : _navigateWebsite(
                                    state,
                                    item.id,
                                    actionKind: AccountWebActionKind.playlist,
                                    targetName: item.name,
                                    targetId: item.id,
                                  ),
                            onSelectWebTrack: (item) =>
                                state.platform == AccountPlatform.qq &&
                                    qqAutoSession
                                ? _openAutomaticQqFavoriteTrack()
                                : _navigateWebsite(
                                    state,
                                    item.id,
                                    actionKind: AccountWebActionKind.track,
                                    targetName: item.name,
                                    targetId: item.id,
                                  ),
                            onToggleHosts: () => setState(() {
                              final view = _views[state.platform]!;
                              view.showHosts = !view.showHosts;
                            }),
                            onToggleSpotifyConfig: () => setState(() {
                              final view = _views[AccountPlatform.spotify]!;
                              view.showSpotifyConfig = !view.showSpotifyConfig;
                            }),
                            onSaveSpotifyClientId: _saveSpotifyClientId,
                            onOpenDashboard: () => _runAction(
                              widget.controller.openSpotifyDashboard,
                            ),
                            onSaveAndConnect: (value) async {
                              final c = widget.controller;
                              final ok = await _runAction(
                                () => c.setSpotifyClientId(value),
                              );
                              if (!ok || !mounted) return;
                              setState(
                                () =>
                                    _views[AccountPlatform.spotify]!
                                            .showSpotifyConfig =
                                        false,
                              );
                              await _login(c.state(AccountPlatform.spotify));
                            },
                            onClearSpotifyClientId: _clearSpotifyClientId,
                            onOpenSpotifyAccessSettings:
                                _openSpotifyAccessSettings,
                            onReadSpotifyProfile: _readSpotifyProfile,
                            onToggleLibrary: () => _toggleLibraryDrawer(state),
                            onRefreshPlaylists: () =>
                                _loadPlaylists(state.platform, reset: true),
                            onLoadMorePlaylists: () =>
                                _loadPlaylists(state.platform, reset: false),
                            onSelectPlaylist: (item) =>
                                _selectPlaylist(state.platform, item),
                            onRetryTracks: () {
                              final selected =
                                  _views[state.platform]!.selectedPlaylist;
                              if (selected != null) {
                                _loadTracks(
                                  state.platform,
                                  selected.id,
                                  reset: true,
                                );
                              }
                            },
                            onLoadMoreTracks: () {
                              final selected =
                                  _views[state.platform]!.selectedPlaylist;
                              if (selected != null) {
                                _loadTracks(
                                  state.platform,
                                  selected.id,
                                  reset: false,
                                );
                              }
                            },
                            onRefreshDevices: () =>
                                _loadDevices(state.platform),
                            onSelectDevice: (deviceId) => setState(() {
                              _views[state.platform]!.selectedDeviceId =
                                  deviceId;
                            }),
                            canStream:
                                widget.cloudPlayback?.canPlay((
                                  platform: state.platform,
                                  web: false,
                                )) ??
                                false,
                            onPlayTrack: (track) =>
                                _playTrack(state.platform, track),
                            onPause: () => _pausePlayback(state.platform),
                            onResume: () => _resumePlayback(state.platform),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ],
        );
        if (_detail == null) return list;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton.icon(
              key: const ValueKey('account-directory-back'),
              onPressed: () => setState(() {
                _detail = null;
                _notice = null;
              }),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: Text(tr(context, '所有平台', 'All services')),
            ),
            Expanded(child: list),
          ],
        );
      },
    );
  }
}

class _AccountOverviewHeader extends StatelessWidget {
  const _AccountOverviewHeader({
    super.key,
    required this.compact,
    required this.loaded,
    required this.installedCount,
    required this.enabledCount,
    required this.authorizedCount,
    required this.webSignedInCount,
    required this.totalCount,
    required this.qrStates,
    required this.views,
    required this.webSnapshots,
    required this.qqWindowSignInActive,
    required this.qqAutoSession,
    required this.onQuickQrAction,
  });

  final bool compact;
  final bool loaded;
  final int installedCount;
  final int enabledCount;
  final int authorizedCount;
  final int webSignedInCount;
  final int totalCount;
  final List<AccountState> qrStates;
  final Map<AccountPlatform, _PlatformViewState> views;
  final Map<AccountPlatform, AccountWebSnapshot?> webSnapshots;
  final bool qqWindowSignInActive;
  final bool qqAutoSession;
  final ValueChanged<AccountState> onQuickQrAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final description = qrStates.isEmpty
        ? tr(
            context,
            '各平台按需单独安装与启停，默认离线不连接。',
            'Install and enable each service separately. All connections are off by default.',
          )
        : tr(
            context,
            '应用内扫码登录，按需启用各平台。曲库封面默认匿名加载缩略图。',
            'Scan to sign in. Cover thumbnails load anonymously by default.',
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 6,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Flexible(
                  child: Semantics(
                    header: true,
                    child: Text(
                      tr(context, '音乐平台账号', 'Music accounts'),
                      style: TextStyle(
                        fontSize: compact ? 16 : 17,
                        fontWeight: FontWeight.w700,
                        color: p.ink,
                      ),
                    ),
                  ),
                ),
                Tooltip(
                  message: tr(
                    context,
                    '$credentialStoreZh与会话隔离\n$description',
                    '$credentialStoreEn and isolated sessions\n$description',
                  ),
                  child: Icon(Icons.shield_outlined, size: 16, color: p.muted),
                ),
              ],
            ),
            DefaultTextStyle.merge(
              style: TextStyle(fontSize: 12, height: 1.4, color: p.muted),
              child: Wrap(
                spacing: compact ? 10 : 16,
                runSpacing: 4,
                children: [
                  if (!loaded)
                    Text(tr(context, '读取配置中…', 'Loading settings…'))
                  else ...[
                    Text(
                      tr(
                        context,
                        '已安装 $installedCount / $totalCount',
                        'Installed $installedCount / $totalCount',
                      ),
                    ),
                    Text(
                      tr(context, '已启用 $enabledCount', '$enabledCount enabled'),
                    ),
                    Text(
                      tr(
                        context,
                        '已授权 $authorizedCount',
                        '$authorizedCount authorized',
                      ),
                    ),
                    if (webSignedInCount > 0)
                      Text(
                        tr(
                          context,
                          '网页已同步 $webSignedInCount（非 API）',
                          '$webSignedInCount web sessions synced (no API access)',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (qrStates.isNotEmpty) ...[
          SizedBox(height: compact ? 8 : 12),
          LayoutBuilder(
            builder: (context, bounds) {
              final gap = compact ? 8.0 : 10.0;
              // Size from the available panel, not the full window. A long
              // nickname must never push the last platform to a row of its own.
              final minWidth =
                  110 + 6 * MediaQuery.textScalerOf(context).scale(13);
              final count = qrStates.length;
              final columns =
                  count <= 4 &&
                      bounds.maxWidth >= minWidth * count + gap * (count - 1)
                  ? count
                  : bounds.maxWidth >= 2 * minWidth + gap
                  ? 2
                  : 1;
              final tileWidth =
                  (bounds.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final s in qrStates)
                    SizedBox(
                      width: tileWidth,
                      child: _QuickQrEntryChip(
                        key: ValueKey('account-quick-qr-${s.platform.name}'),
                        state: s,
                        view: views[s.platform]!,
                        webSnapshot: webSnapshots[s.platform],
                        qqWindowSignInActive:
                            s.platform == AccountPlatform.qq &&
                            qqWindowSignInActive,
                        qqAutoSession:
                            s.platform == AccountPlatform.qq && qqAutoSession,
                        compact: compact || columns < 4,
                        onTap: s.busy ? null : () => onQuickQrAction(s),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class _QuickQrEntryChip extends StatefulWidget {
  const _QuickQrEntryChip({
    required this.state,
    required this.view,
    required this.webSnapshot,
    required this.qqWindowSignInActive,
    required this.qqAutoSession,
    required this.onTap,
    this.compact = false,
    super.key,
  });

  final AccountState state;
  final _PlatformViewState view;
  final AccountWebSnapshot? webSnapshot;
  final bool qqWindowSignInActive;
  final bool qqAutoSession;
  final VoidCallback? onTap;
  final bool compact;

  @override
  State<_QuickQrEntryChip> createState() => _QuickQrEntryChipState();
}

class _QuickQrEntryChipState extends State<_QuickQrEntryChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = widget.state;
    final v = widget.view;
    final compact = widget.compact;
    final authorized = s.installed && s.enabled && s.authorized;
    final needsRecover =
        s.installed &&
        s.enabled &&
        s.authorization == AccountAuthorization.unavailable;
    final webSnap = widget.webSnapshot;
    final qqWebConnected =
        !authorized &&
        s.platform == AccountPlatform.qq &&
        s.installed &&
        s.enabled &&
        webSnap != null &&
        webSnap.state == 'signedIn';
    final playlistFailed = authorized && v.playlistsError != null;
    final nickname = s.profile?.name.trim();
    final hasNickname = nickname != null && nickname.isNotEmpty;
    final playlistSummary = !authorized
        ? null
        : v.loadingPlaylists
        ? tr(context, '读取歌单…', 'Loading playlists…')
        : v.playlistsError != null
        ? tr(context, '歌单重试', 'Retry playlists')
        : v.playlistsLoaded
        ? (v.playlists.isNotEmpty
              ? tr(
                  context,
                  '${v.playlists.length} 个歌单',
                  '${v.playlists.length} playlists',
                )
              : tr(context, '暂无歌单', 'No playlists'))
        : null;
    final String trailingLabel;
    if (authorized) {
      trailingLabel = hasNickname
          ? (playlistSummary != null
                ? '$nickname · $playlistSummary'
                : nickname)
          : (playlistSummary != null
                ? tr(
                    context,
                    '已登录 · $playlistSummary',
                    'Signed in · $playlistSummary',
                  )
                : tr(context, '已登录', 'Signed in'));
    } else if (qqWebConnected) {
      final webName = webSnap.name.trim();
      final webCount = webSnap.playlists.isNotEmpty
          ? tr(
              context,
              '${webSnap.playlists.length} 个歌单',
              '${webSnap.playlists.length} playlists',
            )
          : webSnap.tracks.isNotEmpty
          ? (webSnap.showsFavorites
                ? tr(
                    context,
                    '${webSnap.tracks.length} 首喜欢',
                    '${webSnap.tracks.length} favorites',
                  )
                : tr(
                    context,
                    '${webSnap.tracks.length} 首曲目',
                    '${webSnap.tracks.length} tracks',
                  ))
          : null;
      final prefix = webName.isNotEmpty
          ? webName
          : (widget.qqAutoSession
                ? tr(context, '官方扫码', 'Official QR')
                : tr(context, '网页已登录', 'Signed in on the web'));
      trailingLabel = webCount != null
          ? tr(context, '$prefix · 网页 $webCount', '$prefix · Web $webCount')
          : tr(context, '$prefix · 网页', '$prefix · Web');
    } else if (widget.qqWindowSignInActive) {
      trailingLabel = tr(context, '官方扫码中…', 'Waiting for scan…');
    } else if (needsRecover) {
      trailingLabel = tr(context, '重试恢复', 'Retry restore');
    } else {
      trailingLabel = s.platform == AccountPlatform.qq
          ? tr(context, '应用内扫码', 'In-app QR')
          : tr(context, '扫码登录', 'Scan to sign in');
    }

    final enabled = widget.onTap != null;
    final hover = enabled && _hovered;
    final failed = playlistFailed || needsRecover;
    final statusColor = failed
        ? p.accentWarm
        : qqWebConnected
        ? p.accentSecondary
        : p.accentInk;
    final statusIcon = playlistFailed
        ? Icons.error_outline_rounded
        : needsRecover
        ? Icons.refresh_rounded
        : authorized
        ? Icons.check_circle_outline_rounded
        : qqWebConnected
        ? Icons.language_rounded
        : Icons.qr_code_rounded;
    const radius = BorderRadius.all(Radius.circular(14));
    final duration = Motion.duration(context, Motion.menu);
    final chip = Semantics(
      button: true,
      enabled: enabled,
      child: TactilePress(
        enabled: enabled,
        onTap: widget.onTap,
        borderRadius: radius,
        hoverScale: 1.012,
        pressedScale: .975,
        onHoverChanged: (value) => setState(() => _hovered = value),
        child: AnimatedContainer(
          duration: duration,
          curve: Motion.easeOut,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 12 : 16,
            vertical: compact ? 9 : 13,
          ),
          decoration: BoxDecoration(
            color: hover ? p.accentSoft : p.panel,
            borderRadius: radius,
            border: Border.all(
              color: hover
                  ? p.accent.withValues(alpha: .65)
                  : failed
                  ? p.accentWarm.withValues(alpha: .42)
                  : p.line,
            ),
          ),
          child: Row(
            spacing: compact ? 9 : 12,
            children: [
              AccountPlatformIcon(
                platform: s.platform,
                size: compact ? 24 : 28,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(
                      s.capabilities.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    Text(
                      trailingLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedScale(
                scale: hover ? 1.12 : 1,
                duration: duration,
                curve: Motion.easeOut,
                child: Icon(statusIcon, size: 20, color: statusColor),
              ),
            ],
          ),
        ),
      ),
    );
    if (!authorized && !qqWebConnected) return chip;
    return Tooltip(
      message: trailingLabel,
      excludeFromSemantics: true,
      child: chip,
    );
  }
}

class _AccountQrSuccessBanner extends StatelessWidget {
  const _AccountQrSuccessBanner({
    required this.platform,
    required this.title,
    required this.view,
    required this.compact,
    required this.onJumpToLibrary,
    required this.onDismiss,
    super.key,
  });

  final AccountPlatform platform;
  final String title;
  final _PlatformViewState view;
  final bool compact;
  final VoidCallback onJumpToLibrary;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasPlaylistError = view.playlistsError != null;
    final detail = view.loadingPlaylists
        ? tr(context, '正在读取个人歌单…', 'Loading your playlists…')
        : hasPlaylistError
        ? tr(
            context,
            '个人歌单读取失败（${view.playlistsError}），可前往重试',
            'Could not load playlists (${view.playlistsError}). Try again.',
          )
        : view.playlistsLoaded
        ? (view.playlists.isNotEmpty
              ? tr(
                  context,
                  '已读取 ${view.playlists.length} 个个人歌单${view.playlistsNextOffset != null ? '（可加载更多）' : ''}${platform == AccountPlatform.soda ? ' · 只读' : ''}',
                  '${view.playlists.length} playlists${view.playlistsNextOffset != null ? " · More available" : ""}${platform == AccountPlatform.soda ? " · Read only" : ""}',
                )
              : tr(
                  context,
                  '账号已连接，当前暂无可显示的个人歌单',
                  'Connected · No playlists to show',
                ))
        : tr(
            context,
            '账号已连接，可前往卡片查看个人歌单',
            'Connected · Open the card to see playlists',
          );
    final accent = hasPlaylistError ? p.accentWarm : p.accent;
    final actionLabel = hasPlaylistError
        ? tr(context, '重试读取歌单', 'Retry playlists')
        : tr(context, '查看个人歌单', 'My playlists');

    return AnimatedContainer(
      duration: Motion.duration(context, Motion.fast),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 14,
        vertical: compact ? 10 : 11,
      ),
      decoration: BoxDecoration(
        color: hasPlaylistError
            ? p.accentWarm.withValues(alpha: p.isDark ? .14 : .08)
            : p.accentSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: .34)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(
              hasPlaylistError
                  ? Icons.info_outline_rounded
                  : Icons.check_circle_rounded,
              size: 17,
              color: accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                    height: 1.38,
                  ),
                ),
                const SizedBox(height: 2.5),
                Text(
                  detail,
                  style: TextStyle(
                    fontSize: 12,
                    color: hasPlaylistError ? p.ink : p.muted,
                    height: 1.4,
                  ),
                ),
                if (compact) ...[
                  const SizedBox(height: 7),
                  OutlinedButton.icon(
                    key: ValueKey('account-notice-jump-${platform.name}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: const TextStyle(
                        fontFamily: 'PingFang SC',
                        fontFamilyFallback: musicFontFallback,
                        fontSize: 11.8,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: onJumpToLibrary,
                    icon: const Icon(Icons.library_music_outlined, size: 14),
                    label: Text(actionLabel),
                  ),
                ],
              ],
            ),
          ),
          if (!compact) ...[
            const SizedBox(width: 8),
            OutlinedButton.icon(
              key: ValueKey('account-notice-jump-${platform.name}'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 11),
                textStyle: const TextStyle(
                  fontFamily: 'PingFang SC',
                  fontFamilyFallback: musicFontFallback,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: onJumpToLibrary,
              icon: const Icon(Icons.library_music_outlined, size: 14.5),
              label: Text(actionLabel),
            ),
          ],
          const SizedBox(width: 4),
          IconButton(
            tooltip: tr(context, '关闭提示', 'Dismiss'),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 26, height: 26),
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 16, color: p.muted),
          ),
        ],
      ),
    );
  }
}

class _AccountLoadingCard extends StatelessWidget {
  const _AccountLoadingCard({required this.palette});

  final MusicPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: [
          Icon(Icons.hourglass_top_rounded, size: 18, color: palette.accentInk),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tr(context, '正在加载本机音乐平台账号配置…', 'Loading account settings…'),
              style: TextStyle(fontSize: 13.5, color: palette.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountPlatformCard extends StatefulWidget {
  const _AccountPlatformCard({
    required this.canUsePlayer,
    required this.canStartPlayer,
    required this.playerStatus,
    required this.onConnectPlayer,
    required this.onPlayerAction,
    required this.state,
    required this.view,
    required this.webPanelKey,
    required this.webSnapshot,
    required this.hasQrLogin,
    required this.supportsQqWindowSignIn,
    required this.qqAutoSignInSession,
    required this.hasQqWechatMethod,
    required this.qrActive,
    required this.compact,
    required this.spotifyClientId,
    required this.onInstall,
    required this.onStartQrLogin,
    required this.onStartQqWindowSignIn,
    required this.onStartQqWechatQr,
    required this.onOpenFavorites,
    required this.onOpenPlaylists,
    required this.onRecheckQrLogin,
    required this.onToggleEnabled,
    required this.onUninstall,
    required this.onLogin,
    required this.onCancelLogin,
    required this.onLogout,
    required this.onOpenWebsite,
    required this.onToggleWebFallback,
    required this.onOpenSodaClient,
    required this.onNavigateWebLogin,
    required this.onNavigateWebLibrary,
    required this.onSyncWebsite,
    required this.onSelectWebPlaylist,
    required this.onSelectWebTrack,
    required this.onToggleHosts,
    required this.onToggleSpotifyConfig,
    required this.onSaveSpotifyClientId,
    required this.onOpenDashboard,
    required this.onSaveAndConnect,
    required this.onClearSpotifyClientId,
    required this.onOpenSpotifyAccessSettings,
    required this.onReadSpotifyProfile,
    required this.onToggleLibrary,
    required this.onRefreshPlaylists,
    required this.onLoadMorePlaylists,
    required this.onSelectPlaylist,
    required this.onRetryTracks,
    required this.onLoadMoreTracks,
    required this.onRefreshDevices,
    required this.onSelectDevice,
    required this.canStream,
    required this.onPlayTrack,
    required this.onPause,
    required this.onResume,
    super.key,
  });

  final AccountState state;
  final _PlatformViewState view;
  final bool canUsePlayer;
  final bool canStartPlayer;
  final DesktopPlayerStatus? playerStatus;
  final VoidCallback onConnectPlayer;
  final ValueChanged<DesktopPlayerAction> onPlayerAction;
  final GlobalKey webPanelKey;
  final AccountWebSnapshot? webSnapshot;
  final bool hasQrLogin;
  final bool supportsQqWindowSignIn;
  final bool qqAutoSignInSession;
  final bool hasQqWechatMethod;
  final bool qrActive;
  final bool compact;
  final String? spotifyClientId;

  final VoidCallback onInstall;
  final VoidCallback onStartQrLogin;
  final VoidCallback onStartQqWindowSignIn;
  final VoidCallback onStartQqWechatQr;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;
  final VoidCallback onRecheckQrLogin;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback onUninstall;
  final VoidCallback onLogin;
  final VoidCallback onCancelLogin;
  final VoidCallback onLogout;
  final VoidCallback onOpenWebsite;
  final VoidCallback onToggleWebFallback;
  final VoidCallback onOpenSodaClient;
  final VoidCallback onNavigateWebLogin;
  final VoidCallback onNavigateWebLibrary;
  final VoidCallback onSyncWebsite;
  final ValueChanged<AccountItem> onSelectWebPlaylist;
  final ValueChanged<AccountItem> onSelectWebTrack;
  final VoidCallback onToggleHosts;
  final VoidCallback onToggleSpotifyConfig;
  final Future<void> Function(String value) onSaveSpotifyClientId;
  final VoidCallback onOpenDashboard;
  final Future<void> Function(String value) onSaveAndConnect;
  final Future<void> Function() onClearSpotifyClientId;
  final Future<void> Function() onOpenSpotifyAccessSettings;
  final VoidCallback onReadSpotifyProfile;
  final VoidCallback onToggleLibrary;
  final VoidCallback onRefreshPlaylists;
  final VoidCallback onLoadMorePlaylists;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final VoidCallback onRetryTracks;
  final VoidCallback onLoadMoreTracks;
  final VoidCallback onRefreshDevices;
  final ValueChanged<String?> onSelectDevice;
  final bool canStream;
  final ValueChanged<AccountItem> onPlayTrack;
  final VoidCallback onPause;
  final VoidCallback onResume;

  @override
  State<_AccountPlatformCard> createState() => _AccountPlatformCardState();
}

class _DesktopTransport extends StatelessWidget {
  const _DesktopTransport({
    required this.status,
    required this.busy,
    required this.onAction,
    required this.onPause,
    required this.onResume,
  });

  final DesktopPlayerStatus status;
  final bool busy;
  final ValueChanged<DesktopPlayerAction> onAction;
  final VoidCallback onPause;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final track = status.track;
    final subtitle = [
      if (track != null && track.subtitle.isNotEmpty) track.subtitle,
      if (track != null && track.album.isNotEmpty) track.album,
    ].join(' · ');
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          track?.name ??
              (status.playing
                  ? tr(context, '正在播放', 'Now playing')
                  : tr(context, '暂无正在播放的歌曲', 'Nothing playing')),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.ink,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
        if (subtitle.isNotEmpty)
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.muted, fontSize: 12.5),
          ),
      ],
    );
    Widget button(
      String label,
      IconData icon,
      VoidCallback onTap, {
      bool primary = false,
    }) => IconButton(
      tooltip: label,
      onPressed: busy ? null : onTap,
      style: IconButton.styleFrom(
        foregroundColor: primary ? p.accentInk : p.ink,
        backgroundColor: primary ? p.accentSoft : null,
        minimumSize: const Size.square(38),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: primary ? 22 : 19),
    );
    final controls = Wrap(
      spacing: 2,
      children: [
        button(
          tr(context, '本机上一首', 'Previous track'),
          Icons.skip_previous_rounded,
          () => onAction(DesktopPlayerAction.previous),
        ),
        button(
          status.playing
              ? tr(context, '暂停本机播放', 'Pause local playback')
              : tr(context, '继续本机播放', 'Resume local playback'),
          status.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          status.playing ? onPause : onResume,
          primary: true,
        ),
        button(
          tr(context, '本机下一首', 'Next track'),
          Icons.skip_next_rounded,
          () => onAction(DesktopPlayerAction.next),
        ),
        button(
          tr(context, '刷新本机播放状态', 'Refresh player'),
          Icons.refresh_rounded,
          () => onAction(DesktopPlayerAction.refresh),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: LayoutBuilder(
        builder: (context, size) => size.maxWidth < 355
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [details, const SizedBox(height: 8), controls],
              )
            : Row(
                children: [
                  Expanded(child: details),
                  const SizedBox(width: 10),
                  controls,
                ],
              ),
      ),
    );
  }
}

class _AccountPlatformCardState extends State<_AccountPlatformCard> {
  Widget _connectButton(AccountState state) => FilledButton.icon(
    key: ValueKey('desktop-connect-${state.platform.name}'),
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 40),
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 10 : 15),
    ),
    onPressed: state.busy ? null : widget.onConnectPlayer,
    icon: const Icon(Icons.computer_rounded, size: 17),
    label: Text(
      state.desktop
          ? tr(context, '重新连接', 'Reconnect')
          : tr(context, '连接本机', 'Connect player'),
    ),
  );

  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = widget.state;
    final caps = s.capabilities;
    final showPlayer = widget.canStartPlayer && !s.authorized;
    final (statusLabel, statusTone, statusIcon) = s.desktop && s.enabled
        ? s.authorized
              ? (
                  tr(context, '本机已连接', 'Connected locally'),
                  AccountBadgeTone.accent,
                  Icons.computer_rounded,
                )
              : (
                  tr(context, '播放器未连接', 'Player disconnected'),
                  AccountBadgeTone.neutral,
                  Icons.computer_rounded,
                )
        : showPlayer &&
              (!s.installed ||
                  (s.enabled &&
                      (s.authorization == AccountAuthorization.unavailable ||
                          (s.platform == AccountPlatform.spotify &&
                              widget.spotifyClientId == null))))
        ? (
            tr(context, '本机可连接', 'Local player available'),
            AccountBadgeTone.neutral,
            Icons.computer_rounded,
          )
        : describePrimaryStatus(
            s,
            spotifyClientId: widget.spotifyClientId,
            hasQrLogin: widget.hasQrLogin,
          );
    final isSpotify = s.platform == AccountPlatform.spotify;
    final isApple = s.platform == AccountPlatform.apple;
    final isSoda = s.platform == AccountPlatform.soda;
    final isQrPlatform = widget.hasQrLogin;
    final isWebsiteOnly = !isApple && !isSpotify && !isSoda && !isQrPlatform;
    final activeAuthorized = s.installed && s.enabled && s.authorized;
    final qrRestoreFailed =
        isQrPlatform &&
        s.installed &&
        s.enabled &&
        s.authorization == AccountAuthorization.unavailable;
    final showSpotifyConfigInline =
        isSpotify && !s.desktop && s.installed && widget.view.showSpotifyConfig;
    final canBrowseLibrary =
        activeAuthorized &&
        (caps.canReadPlaylists || (!s.desktop && caps.canControlPlayback));
    final showWebSessionPanel = !s.desktop && supportsWebSessionSync(s);
    final webSignedIn =
        showWebSessionPanel && widget.webSnapshot?.state == 'signedIn';
    final expandWebSessionPanel =
        showWebSessionPanel &&
        ((!isQrPlatform && !(widget.canUsePlayer && isApple)) ||
            widget.view.showWebFallback ||
            (widget.qqAutoSignInSession && webSignedIn));
    final qqWebSignedIn =
        widget.supportsQqWindowSignIn && webSignedIn && !activeAuthorized;
    final qqAlternatives = <Widget>[
      if (widget.supportsQqWindowSignIn && !s.authorized) ...[
        if (widget.hasQqWechatMethod)
          OutlinedButton.icon(
            key: const ValueKey('account-qq-wechat-qr'),
            onPressed: s.busy ? null : widget.onStartQqWechatQr,
            icon: const Icon(Icons.qr_code_2_rounded, size: 15),
            label: Text(tr(context, '微信扫码', 'WeChat QR')),
          ),
        OutlinedButton.icon(
          key: const ValueKey('account-qq-window-signin'),
          onPressed: s.busy ? null : widget.onStartQqWindowSignIn,
          icon: const Icon(Icons.open_in_new_rounded, size: 15),
          label: Text(
            qqWebSignedIn
                ? tr(context, '重新官方扫码', 'Scan again')
                : tr(context, '官方 QQ 扫码', 'QQ QR code'),
          ),
        ),
      ],
    ];
    final effectiveHosts = effectiveAccountHosts(s);
    final hostScopeNote = describeAccountHostScope(s);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: Motion.duration(context, Motion.fast),
        margin: const EdgeInsets.only(bottom: 12),
        padding: EdgeInsets.all(widget.compact ? 14 : 18),
        decoration: BoxDecoration(
          color: _hovered && p.isDark ? p.panelMuted : p.panel,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: activeAuthorized && _hovered
                ? p.accent.withValues(alpha: .44)
                : activeAuthorized
                ? p.accent.withValues(alpha: .28)
                : webSignedIn && _hovered
                ? p.accentSecondary.withValues(alpha: .42)
                : webSignedIn
                ? p.accentSecondary.withValues(alpha: .26)
                : _hovered
                ? p.lineStrong
                : p.line,
          ),
          boxShadow: [
            BoxShadow(
              color: p.shadow,
              blurRadius: _hovered ? 18 : 11,
              offset: Offset(0, _hovered ? 5 : 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Identity & Install / Enable Controls
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AccountPlatformIcon(
                  platform: s.platform,
                  size: widget.compact ? 38 : 44,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 5,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            caps.name,
                            style: TextStyle(
                              fontSize: widget.compact ? 14.5 : 15.5,
                              fontWeight: FontWeight.w700,
                              color: p.ink,
                            ),
                          ),
                          AccountStatusPill(
                            label: statusLabel,
                            tone: statusTone,
                            icon: statusIcon,
                            compact: true,
                          ),
                          if (qqWebSignedIn)
                            AccountStatusPill(
                              key: const ValueKey('qq-card-web-status-pill'),
                              label: widget.qqAutoSignInSession
                                  ? tr(
                                      context,
                                      '官方 QQ 扫码 · 网页会话',
                                      'QQ QR · Web session',
                                    )
                                  : tr(
                                      context,
                                      '网页已登录 · 非 API',
                                      'Web session · No API access',
                                    ),
                              tone: AccountBadgeTone.secondary,
                              icon: Icons.language_rounded,
                              compact: true,
                            ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        isQrPlatform
                            ? switch ((s.platform, activeAuthorized)) {
                                (
                                  AccountPlatform.netease || AccountPlatform.qq,
                                  true,
                                ) =>
                                  tr(
                                    context,
                                    '喜欢、歌单与每日推荐，可按账号权限点播。',
                                    'Favorites, playlists, and daily picks. Playback depends on account access.',
                                  ),
                                (AccountPlatform.netease, false) => tr(
                                  context,
                                  '用网易云音乐 App 扫码，查看喜欢、歌单和每日推荐，按账号权限点播。',
                                  'Scan with NetEase Cloud Music for favorites, playlists, daily picks, and eligible playback.',
                                ),
                                (AccountPlatform.qq, false) => tr(
                                  context,
                                  '用手机 QQ 或微信扫码，查看喜欢、歌单和每日推荐，按账号权限点播。',
                                  'Scan with QQ or WeChat for favorites, playlists, daily picks, and eligible playback.',
                                ),
                                (AccountPlatform.soda, true) => tr(
                                  context,
                                  '个人歌单、喜欢与推荐歌单',
                                  'Playlists, favorites, and recommendations',
                                ),
                                (AccountPlatform.soda, false) => tr(
                                  context,
                                  '请用抖音 App 扫码，只读查看喜欢的歌曲、个人歌单和推荐歌单。',
                                  'Scan with Douyin for read-only access to favorites and playlists.',
                                ),
                                (AccountPlatform.kugou, true) => tr(
                                  context,
                                  '支持搜索、每日推荐和云收藏，可播放平台授权的完整曲目。',
                                  'Search, daily picks, cloud favorites, and licensed playback.',
                                ),
                                (AccountPlatform.kugou, false) => tr(
                                  context,
                                  '用酷狗音乐 App 扫码，搜索歌曲、查看云收藏并按权限点播。',
                                  'Scan with KuGou to search and play available tracks.',
                                ),
                                _ => caps.description,
                              }
                            : isSoda
                            ? tr(
                                context,
                                '可打开本机汽水音乐客户端。',
                                'Open the Soda Music app.',
                              )
                            : widget.canUsePlayer
                            ? isApple
                                  ? (activeAuthorized && !s.desktop
                                        ? tr(
                                            context,
                                            'MusicKit · 个人歌单、推荐歌单和系统播放控制',
                                            'MusicKit · Playlists, recommendations, and playback',
                                          )
                                        : tr(
                                            context,
                                            windowsDesktop
                                                ? '连接 Apple Music 控制播放，或从官网同步歌单。'
                                                : '通过 Mac「音乐」查看歌单和曲目，控制播放。',
                                            windowsDesktop
                                                ? 'Control Apple Music or sync playlists on the web.'
                                                : 'Browse playlists and control Music on your Mac.',
                                          ))
                                  : (activeAuthorized && !s.desktop
                                        ? tr(
                                            context,
                                            '云端曲库 · 收藏、歌单和 Spotify Connect',
                                            'Cloud library · Favorites, playlists, and Spotify Connect',
                                          )
                                        : tr(
                                            context,
                                            '通过 Spotify 桌面端查看当前歌曲和控制播放。',
                                            'View and control Spotify on this computer.',
                                          ))
                            : caps.description,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: p.muted,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (!s.installed && showPlayer)
                  _connectButton(s)
                else if (!s.installed)
                  TactilePress(
                    enabled: !s.busy,
                    pressedScale: 0.96,
                    child: isQrPlatform
                        ? FilledButton.icon(
                            key: ValueKey(
                              'account-qr-entry-${s.platform.name}',
                            ),
                            style: FilledButton.styleFrom(
                              minimumSize: Size(0, widget.compact ? 34 : 36),
                              padding: EdgeInsets.symmetric(
                                horizontal: widget.compact ? 11 : 14,
                              ),
                              textStyle: const TextStyle(
                                fontFamily: 'PingFang SC',
                                fontFamilyFallback: musicFontFallback,
                                fontSize: 12.8,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            onPressed: s.busy ? null : widget.onStartQrLogin,
                            icon: const Icon(
                              Icons.qr_code_scanner_rounded,
                              size: 16,
                            ),
                            label: Text(
                              isSoda
                                  ? tr(context, '安装并扫码', 'Install and scan')
                                  : widget.supportsQqWindowSignIn
                                  ? tr(context, '应用内扫码', 'In-app QR')
                                  : tr(context, '扫码登录', 'Scan to sign in'),
                            ),
                          )
                        : FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: Size(0, widget.compact ? 34 : 36),
                              padding: EdgeInsets.symmetric(
                                horizontal: widget.compact ? 12 : 15,
                              ),
                              textStyle: const TextStyle(
                                fontFamily: 'PingFang SC',
                                fontFamilyFallback: musicFontFallback,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            onPressed: s.busy ? null : widget.onInstall,
                            child: Text(tr(context, '安装', 'Install')),
                          ),
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        label: tr(
                          context,
                          '${caps.name} 启用开关',
                          'Enable ${caps.name}',
                        ),
                        toggled: s.enabled,
                        child: Switch(
                          value: s.enabled,
                          onChanged: s.busy ? null : widget.onToggleEnabled,
                        ),
                      ),
                      IconButton(
                        tooltip: tr(
                          context,
                          '卸载 ${caps.name}',
                          'Uninstall ${caps.name}',
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: s.busy ? null : widget.onUninstall,
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: p.muted,
                        ),
                      ),
                    ],
                  ),
              ],
            ),

            if (showPlayer && !s.installed) ...[
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    tr(
                      context,
                      windowsDesktop
                          ? '请先在对应的播放器中播放一首歌，再连接。'
                          : '首次连接会打开播放器并请求自动化权限。',
                      windowsDesktop
                          ? 'Play a song in the desktop app before connecting.'
                          : 'The first connection opens the player and requests Automation access.',
                    ),
                    style: TextStyle(fontSize: 12, color: p.muted),
                  ),
                  TextButton.icon(
                    key: ValueKey('account-cloud-setup-${s.platform.name}'),
                    onPressed: s.busy ? null : widget.onInstall,
                    icon: const Icon(Icons.cloud_outlined, size: 16),
                    label: Text(tr(context, '云端接入', 'Cloud access')),
                  ),
                ],
              ),
            ],
            if (activeAuthorized &&
                s.desktop &&
                widget.playerStatus != null) ...[
              const SizedBox(height: 12),
              _DesktopTransport(
                status: widget.playerStatus!,
                busy: s.busy,
                onAction: widget.onPlayerAction,
                onPause: widget.onPause,
                onResume: widget.onResume,
              ),
            ],
            // Busy progress bar (only rendered while busy and not obscured by an active QR modal)
            if (s.busy && !widget.qrActive) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: const LinearProgressIndicator(minHeight: 2.5),
              ),
            ],

            // 2. Permission strip & boundary note (kept concise for QR platforms)
            if (!isQrPlatform && !widget.canUsePlayer) ...[
              const SizedBox(height: 11),
              AccountPermissionStrip(
                state: s,
                spotifyClientId: widget.spotifyClientId,
              ),
              const SizedBox(height: 9),
              Text(
                describePlatformBoundaryNote(s),
                style: TextStyle(
                  fontSize: 12,
                  color: isSoda ? p.accentWarm : p.muted,
                  height: 1.48,
                ),
              ),
            ],

            // 4. Special contextual notices (disabled state, QR profile/restore, Apple Music, Spotify)
            if (isQrPlatform && activeAuthorized) ...[
              const SizedBox(height: 10),
              _QrProfileStrip(
                platformName: caps.name,
                profile: s.profile,
                view: widget.view,
              ),
            ] else if (qqWebSignedIn && widget.webSnapshot != null) ...[
              const SizedBox(height: 10),
              _QqWebProfileStrip(
                snapshot: widget.webSnapshot!,
                autoSession: widget.qqAutoSignInSession,
                onOpenFavorites: widget.onOpenFavorites,
                onOpenPlaylists: widget.onOpenPlaylists,
              ),
            ] else if (qrRestoreFailed) ...[
              const SizedBox(height: 10),
              _InfoStrip(
                icon: Icons.sync_problem_rounded,
                text: tr(
                  context,
                  '登录状态恢复失败，可重试恢复或重新扫码。',
                  'Could not restore your session. Retry or scan again.',
                ),
                tone: AccountBadgeTone.warm,
              ),
            ] else if (s.installed && !s.enabled && (isApple || isSpotify)) ...[
              const SizedBox(height: 8),
              _InfoStrip(
                icon: Icons.pause_circle_outline_rounded,
                text: tr(
                  context,
                  '当前已停用并断开活动连接，本机授权仍保留供下次开启；如需彻底移除可在停用状态下直接清除授权。',
                  'Disabled and disconnected. Local credentials are saved until you remove them.',
                ),
                tone: AccountBadgeTone.neutral,
              ),
            ] else if (s.installed &&
                !s.enabled &&
                isWebsiteOnly &&
                caps.canOpenWebsite) ...[
              const SizedBox(height: 8),
              _InfoStrip(
                icon: Icons.pause_circle_outline_rounded,
                text: tr(
                  context,
                  '当前已停用并关闭官网隔离窗口；如需清理隔离网页会话与站内登录态，可直接点击「清除网页会话」。',
                  'Disabled. Clear the web session to remove the website login.',
                ),
                tone: AccountBadgeTone.neutral,
              ),
            ],

            if (isApple &&
                !s.desktop &&
                s.installed &&
                s.enabled &&
                (!widget.canUsePlayer ||
                    s.authorization == AccountAuthorization.denied ||
                    s.authorization == AccountAuthorization.restricted)) ...[
              if (s.authorization == AccountAuthorization.authorized) ...[
                const SizedBox(height: 8),
                _InfoStrip(
                  icon: Icons.verified_user_outlined,
                  text: tr(
                    context,
                    '已通过 macOS MusicKit 授权，可查看个人歌单与推荐歌单，并控制系统播放器。当前无法单独读取「我喜欢的」。',
                    'MusicKit connected. Browse playlists and control playback. Favorites are unavailable separately.',
                  ),
                  tone: AccountBadgeTone.accent,
                ),
              ] else if (s.authorization == AccountAuthorization.denied) ...[
                const SizedBox(height: 8),
                _InfoStrip(
                  icon: Icons.gpp_maybe_rounded,
                  text: tr(
                    context,
                    'macOS 已拒绝 Apple Music 资料库权限。请在“系统设置 › 隐私与安全性 › 媒体与 Apple Music”中允许 XLMusic 后重试。',
                    'Allow XLMusic under System Settings → Privacy & Security → Media & Apple Music.',
                  ),
                  tone: AccountBadgeTone.warm,
                ),
              ] else if (s.authorization ==
                  AccountAuthorization.restricted) ...[
                const SizedBox(height: 8),
                _InfoStrip(
                  icon: Icons.admin_panel_settings_outlined,
                  text: tr(
                    context,
                    '当前设备受家长控制或系统策略限制，无法发起 Apple Music 原生授权。',
                    'Parental controls or system policy prevent authorization.',
                  ),
                  tone: AccountBadgeTone.warm,
                ),
              ] else if (s.authorization ==
                  AccountAuthorization.unavailable) ...[
                const SizedBox(height: 8),
                _InfoStrip(
                  icon: Icons.info_outline_rounded,
                  text: tr(
                    context,
                    windowsDesktop ? '在隔离窗口登录 Apple Music 官网后，可同步页面中可见的歌单和歌曲。' : '当前构建或系统环境不支持 MusicKit 原生授权，但仍可使用隔离窗口打开 Apple Music 官网。',
                    windowsDesktop
                        ? 'Sign in to Apple Music in the isolated browser to sync visible playlists and songs.'
                        : 'MusicKit unavailable. You can still open Apple Music in the isolated browser.',
                  ),
                  tone: AccountBadgeTone.warm,
                ),
              ],
            ],

            if (isSpotify &&
                !widget.canUsePlayer &&
                s.installed &&
                s.enabled &&
                !activeAuthorized) ...[
              const SizedBox(height: 8),
              _InfoStrip(
                icon: Icons.library_music_outlined,
                text: tr(
                  context,
                  'PKCE 授权包含 user-library-read（读取已喜欢歌曲）、个人歌单读取与 Spotify Connect 播控；登录后可在「我喜欢的」「歌单」直接查看。',
                  'PKCE grants access to liked songs, private playlists, and Spotify Connect controls.',
                ),
                tone: AccountBadgeTone.neutral,
              ),
            ],

            if (isSpotify && activeAuthorized && !s.desktop) ...[
              const SizedBox(height: 8),
              _SpotifyProfileStrip(
                profile: s.profile,
                busy: s.busy,
                onRefreshProfile: widget.onReadSpotifyProfile,
              ),
            ],

            if (isSoda && !isQrPlatform && s.installed && !s.enabled) ...[
              const SizedBox(height: 8),
              _InfoStrip(
                icon: Icons.pause_circle_outline_rounded,
                text: tr(
                  context,
                  '启用后可打开本机汽水音乐客户端。',
                  'Enable to open Soda Music.',
                ),
                tone: AccountBadgeTone.neutral,
              ),
            ],

            if (isSoda && isQrPlatform && s.installed && !s.enabled) ...[
              const SizedBox(height: 8),
              _InfoStrip(
                icon: Icons.pause_circle_outline_rounded,
                text: tr(
                  context,
                  '启用后可用抖音扫码，只读查看喜欢、歌单和推荐，也可打开本机汽水音乐。',
                  'Scan with Douyin to view favorites and playlists, or open Soda Music.',
                ),
                tone: AccountBadgeTone.neutral,
              ),
            ],

            if (isSoda && isQrPlatform && s.installed && s.enabled) ...[
              const SizedBox(height: 8),
              _InfoStrip(
                icon: Icons.info_outline_rounded,
                text: tr(
                  context,
                  '可搜索歌曲和歌手，仅支持平台返回的完整直连音频。曲库只读，登录状态与汽水客户端相互独立。',
                  'Read-only library. Search songs and artists. Playback requires a full track URL. Separate sign-in from Soda Music.',
                ),
                tone: AccountBadgeTone.neutral,
              ),
            ],

            if (isSoda &&
                s.installed &&
                s.enabled &&
                widget.view.sodaError != null) ...[
              const SizedBox(height: 8),
              _InfoStrip(
                icon: Icons.error_outline_rounded,
                text: widget.view.sodaError!,
                tone: AccountBadgeTone.danger,
              ),
            ],

            // 5. Action Bar (strictly gated by installed / enabled / capabilities / authorization)
            if (!s.installed && qqAlternatives.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: qqAlternatives),
            ],
            if (s.installed) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // QR Login primary entry (NetEase / QQ / Kugou / Soda)
                  if (isQrPlatform &&
                      s.enabled &&
                      !s.authorized &&
                      !qrRestoreFailed)
                    TactilePress(
                      enabled: !s.busy,
                      pressedScale: 0.96,
                      child: FilledButton.icon(
                        key: ValueKey('account-qr-login-${s.platform.name}'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 35),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: s.busy ? null : widget.onStartQrLogin,
                        icon: const Icon(
                          Icons.qr_code_scanner_rounded,
                          size: 16,
                        ),
                        label: Text(
                          isSoda
                              ? tr(context, '抖音扫码登录', 'Douyin QR')
                              : widget.supportsQqWindowSignIn
                              ? tr(context, '应用内扫码', 'In-app QR')
                              : tr(context, '扫码登录', 'Scan to sign in'),
                        ),
                      ),
                    ),

                  // QR disabled quick enable + scan
                  if (isQrPlatform && !s.enabled)
                    TactilePress(
                      enabled: !s.busy,
                      pressedScale: 0.96,
                      child: FilledButton.tonalIcon(
                        key: ValueKey(
                          'account-qr-enable-scan-${s.platform.name}',
                        ),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 35),
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: s.busy ? null : widget.onStartQrLogin,
                        icon: const Icon(
                          Icons.qr_code_scanner_rounded,
                          size: 16,
                        ),
                        label: Text(tr(context, '启用并扫码', 'Enable and scan')),
                      ),
                    ),

                  // QR restore failed recovery buttons
                  if (qrRestoreFailed) ...[
                    TactilePress(
                      enabled: !s.busy,
                      pressedScale: 0.96,
                      child: FilledButton.icon(
                        key: ValueKey('account-qr-recheck-${s.platform.name}'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 35),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: s.busy ? null : widget.onRecheckQrLogin,
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(tr(context, '重试恢复', 'Retry restore')),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: ValueKey('account-qr-rescan-${s.platform.name}'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: s.busy ? null : widget.onStartQrLogin,
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 15),
                      label: Text(tr(context, '重新扫码', 'Scan again')),
                    ),
                  ],

                  ...qqAlternatives,
                  if (showPlayer &&
                      s.authorization != AccountAuthorization.authorizing)
                    _connectButton(s),
                  // Authorize / Login button (Apple Music / Spotify only)
                  if (!isQrPlatform &&
                      s.enabled &&
                      caps.canAuthorize &&
                      !s.authorized &&
                      s.authorization != AccountAuthorization.authorizing)
                    TactilePress(
                      enabled: !s.busy,
                      pressedScale: 0.96,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 35),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: s.busy ? null : widget.onLogin,
                        icon: const Icon(Icons.login_rounded, size: 16),
                        label: Text(
                          isApple
                              ? tr(
                                  context,
                                  '授权 Apple Music',
                                  'Allow Apple Music',
                                )
                              : tr(
                                  context,
                                  '连接 Spotify 云曲库',
                                  'Connect Spotify',
                                ),
                        ),
                      ),
                    ),

                  // Spotify authorizing cancel button
                  if (isSpotify &&
                      s.authorization == AccountAuthorization.authorizing)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: widget.onCancelLogin,
                      icon: const Icon(Icons.close_rounded, size: 16),
                      label: Text(tr(context, '取消登录', 'Cancel sign-in')),
                    ),

                  // Library drawer toggle (Apple / Spotify / QR platforms when authorized)
                  if (canBrowseLibrary)
                    TactilePress(
                      enabled: !s.busy,
                      pressedScale: 0.96,
                      child: FilledButton.icon(
                        key: ValueKey(
                          'account-library-toggle-${s.platform.name}',
                        ),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 35),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: widget.onToggleLibrary,
                        icon: Icon(
                          widget.view.expandedLibrary
                              ? Icons.expand_less_rounded
                              : Icons.library_music_outlined,
                          size: 17,
                        ),
                        label: Text(
                          caps.canControlPlayback
                              ? (widget.view.expandedLibrary
                                    ? tr(context, '收起歌单与控制', 'Hide controls')
                                    : tr(
                                        context,
                                        '浏览歌单与控制',
                                        'Playlists and controls',
                                      ))
                              : (widget.view.expandedLibrary
                                    ? tr(context, '收起歌单', 'Hide playlists')
                                    : tr(context, '查看歌单', 'Show playlists')),
                        ),
                      ),
                    ),

                  // Open Official Signed Soda Desktop Client (explicitly enabled Soda plugin only)
                  if (isSoda && s.installed && s.enabled)
                    TactilePress(
                      enabled: !s.busy,
                      pressedScale: 0.96,
                      child: isQrPlatform
                          ? OutlinedButton.icon(
                              key: const ValueKey('account-soda-open-client'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 35),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'PingFang SC',
                                  fontFamilyFallback: musicFontFallback,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: s.busy
                                  ? null
                                  : widget.onOpenSodaClient,
                              icon: const Icon(Icons.launch_rounded, size: 16),
                              label: Text(
                                tr(context, '打开汽水音乐', 'Open Soda Music'),
                              ),
                            )
                          : FilledButton.tonalIcon(
                              key: const ValueKey('account-soda-open-client'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 35),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'PingFang SC',
                                  fontFamilyFallback: musicFontFallback,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: s.busy
                                  ? null
                                  : widget.onOpenSodaClient,
                              icon: const Icon(Icons.launch_rounded, size: 16),
                              label: Text(
                                tr(context, '打开汽水音乐', 'Open Soda Music'),
                              ),
                            ),
                    ),

                  // Open Official Isolated Website (strictly labeled "打开官网")
                  if (!s.desktop &&
                      caps.canOpenWebsite &&
                      !widget.supportsQqWindowSignIn)
                    TactilePress(
                      enabled: s.enabled && !s.busy,
                      pressedScale: 0.96,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 35),
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: s.enabled && !s.busy
                            ? widget.onOpenWebsite
                            : null,
                        icon: const Icon(
                          Icons.open_in_browser_rounded,
                          size: 16,
                        ),
                        label: Text(tr(context, '打开官网', 'Open website')),
                      ),
                    ),

                  // Spotify Client ID settings toggle
                  if (isSpotify && !s.desktop)
                    OutlinedButton.icon(
                      key: const ValueKey('account-spotify-cloud-options'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: s.busy ? null : widget.onToggleSpotifyConfig,
                      icon: const Icon(Icons.tune_rounded, size: 15),
                      label: Text(
                        showSpotifyConfigInline
                            ? tr(context, '收起云端设置', 'Hide cloud settings')
                            : widget.spotifyClientId == null
                            ? tr(context, '接入云端曲库', 'Connect cloud library')
                            : tr(context, '云端设置', 'Cloud settings'),
                      ),
                    ),

                  // Backup website session toggle for QR platforms
                  if ((isQrPlatform || (isApple && widget.canUsePlayer)) &&
                      showWebSessionPanel &&
                      !widget.qqAutoSignInSession)
                    TextButton.icon(
                      key: ValueKey(
                        'account-web-fallback-toggle-${s.platform.name}',
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: p.muted,
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: widget.onToggleWebFallback,
                      icon: Icon(
                        widget.view.showWebFallback
                            ? Icons.expand_less_rounded
                            : Icons.language_rounded,
                        size: 15,
                      ),
                      label: Text(
                        widget.view.showWebFallback
                            ? tr(context, '收起备用官网', 'Hide web session')
                            : tr(context, '备用官网会话', 'Web session'),
                      ),
                    ),

                  // Logout / Clear local authorization (also allowed while disabled!)
                  if ((isApple || isSpotify) &&
                      (s.desktop ||
                          s.authorized ||
                          !s.enabled ||
                          (widget.canUsePlayer && !widget.canStartPlayer)))
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: s.busy ? null : widget.onLogout,
                      icon: const Icon(Icons.logout_rounded, size: 15),
                      label: Text(
                        s.desktop
                            ? tr(context, '断开连接', 'Disconnect')
                            : s.authorized
                            ? tr(context, '注销授权', 'Revoke access')
                            : tr(context, '清除本机授权', 'Remove local access'),
                      ),
                    ),

                  // QR Logout / Clear credentials
                  if (isQrPlatform &&
                      (s.authorized || qrRestoreFailed || !s.enabled))
                    OutlinedButton.icon(
                      key: ValueKey('account-qr-logout-${s.platform.name}'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: s.busy ? null : widget.onLogout,
                      icon: const Icon(Icons.logout_rounded, size: 15),
                      label: Text(
                        s.authorized || qrRestoreFailed
                            ? tr(context, '退出登录', 'Sign out')
                            : tr(context, '清除凭据', 'Clear credentials'),
                      ),
                    ),

                  // Website session clear button (NetEase / QQ / Kugou, QQ web sign-in, or Apple Music fallback)
                  if ((isWebsiteOnly ||
                          qqWebSignedIn ||
                          (isApple &&
                              !s.desktop &&
                              s.enabled &&
                              !s.authorized &&
                              expandWebSessionPanel)) &&
                      caps.canOpenWebsite)
                    TextButton.icon(
                      key: qqWebSignedIn
                          ? const ValueKey('account-qq-web-logout')
                          : null,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: s.busy ? null : widget.onLogout,
                      icon: const Icon(
                        Icons.cleaning_services_outlined,
                        size: 15,
                      ),
                      label: Text(tr(context, '清除网页会话', 'Clear web session')),
                    ),

                  // Domain whitelist inspection toggle
                  if (effectiveHosts.isNotEmpty)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: p.muted,
                        minimumSize: const Size(0, 35),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPressed: widget.onToggleHosts,
                      icon: Icon(
                        widget.view.showHosts
                            ? Icons.expand_less_rounded
                            : Icons.public_rounded,
                        size: 15,
                      ),
                      label: Text(
                        widget.view.showHosts
                            ? tr(context, '隐藏域名', 'Hide domains')
                            : tr(
                                context,
                                '允许域名 (${effectiveHosts.length})',
                                'Allowed domains (${effectiveHosts.length})',
                              ),
                      ),
                    ),
                ],
              ),
            ],

            // 6. Expandable Host Whitelist Chips
            _CollapsibleSection(
              expanded: s.installed && widget.view.showHosts,
              builder: (_) => Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (hostScopeNote != null) ...[
                      Text(
                        hostScopeNote,
                        style: TextStyle(
                          fontSize: 11.4,
                          color: p.muted,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 7),
                    ],
                    AccountHostChips(hosts: effectiveHosts),
                  ],
                ),
              ),
            ),

            // 7. Spotify Client ID Configuration Panel
            _CollapsibleSection(
              expanded: showSpotifyConfigInline,
              builder: (_) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: AccountSpotifyConfigPanel(
                  currentClientId: widget.spotifyClientId,
                  busy: s.busy,
                  onSave: widget.onSaveSpotifyClientId,
                  onDashboard: widget.onOpenDashboard,
                  onConnect: s.enabled && !s.authorized
                      ? widget.onSaveAndConnect
                      : null,
                  onClear: widget.onClearSpotifyClientId,
                  onOpenAccessSettings: widget.onOpenSpotifyAccessSettings,
                ),
              ),
            ),

            // 8. Apple Music / Spotify Interactive Library & Playback Workspace
            _CollapsibleSection(
              expanded: canBrowseLibrary && widget.view.expandedLibrary,
              builder: (_) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: AccountLibraryDrawer(
                  platform: s.platform,
                  capabilities: caps,
                  busy: s.busy,
                  loadingPlaylists: widget.view.loadingPlaylists,
                  loadingTracks: widget.view.loadingTracks,
                  loadingDevices: widget.view.loadingDevices,
                  playlists: widget.view.playlists,
                  playlistsHasMore: widget.view.playlistsNextOffset != null,
                  playlistsError: widget.view.playlistsError,
                  selectedPlaylist: widget.view.selectedPlaylist,
                  tracks: widget.view.tracks,
                  tracksHasMore: widget.view.tracksNextOffset != null,
                  tracksError: widget.view.tracksError,
                  devices: widget.view.devices,
                  selectedDeviceId: widget.view.selectedDeviceId,
                  onRefreshPlaylists: widget.onRefreshPlaylists,
                  onLoadMorePlaylists: widget.onLoadMorePlaylists,
                  onSelectPlaylist: widget.onSelectPlaylist,
                  onRetryTracks: widget.onRetryTracks,
                  onLoadMoreTracks: widget.onLoadMoreTracks,
                  onRefreshDevices: widget.onRefreshDevices,
                  onSelectDevice: widget.onSelectDevice,
                  canStream: widget.canStream,
                  onPlayTrack: widget.onPlayTrack,
                  onPause: widget.onPause,
                  onResume: widget.onResume,
                ),
              ),
            ),

            // 9. Isolated Website Session Workspace (NetEase / QQ / Kugou & Apple fallback)
            _CollapsibleSection(
              expanded: expandWebSessionPanel,
              builder: (_) => KeyedSubtree(
                key: widget.webPanelKey,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: AccountWebSessionPanel(
                    state: s,
                    snapshot: widget.webSnapshot,
                    webContext: widget.view.webContext,
                    compact: widget.compact,
                    qqAutoSignInSession: widget.qqAutoSignInSession,
                    onQqWindowSignIn: widget.supportsQqWindowSignIn
                        ? widget.onStartQqWindowSignIn
                        : null,
                    onOpenFavorites: widget.onOpenFavorites,
                    onOpenPlaylists: widget.onOpenPlaylists,
                    onNavigateLogin: widget.onNavigateWebLogin,
                    onNavigateLibrary: widget.onNavigateWebLibrary,
                    onSync: widget.onSyncWebsite,
                    onSelectPlaylist: widget.onSelectWebPlaylist,
                    onSelectTrack: widget.onSelectWebTrack,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollapsibleSection extends StatefulWidget {
  const _CollapsibleSection({required this.expanded, required this.builder});

  final bool expanded;
  final WidgetBuilder builder;

  @override
  State<_CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<_CollapsibleSection>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.expanded ? 1.0 : 0.0,
  );
  late final Animation<double> _factor = CurvedAnimation(
    parent: _controller,
    curve: Motion.easeOut,
    reverseCurve: Motion.easeOut.flipped,
  );

  @override
  void didUpdateWidget(_CollapsibleSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) {
      final duration = Motion.duration(context, Motion.normal);
      if (duration == Duration.zero) {
        _controller.value = widget.expanded ? 1.0 : 0.0;
      } else {
        _controller.duration = duration;
        if (widget.expanded) {
          _controller.forward();
        } else {
          _controller.reverse();
        }
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        if (_controller.isDismissed && !widget.expanded) {
          return const SizedBox.shrink();
        }
        final child = widget.builder(context);
        if (_controller.isCompleted && widget.expanded) {
          return child;
        }
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: _factor.value,
            child: child,
          ),
        );
      },
    );
  }
}

class _InfoStrip extends StatelessWidget {
  const _InfoStrip({
    required this.icon,
    required this.text,
    required this.tone,
  });

  final IconData icon;
  final String text;
  final AccountBadgeTone tone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, fg, border) = switch (tone) {
      AccountBadgeTone.accent => (
        p.accentSoft,
        p.accentInk,
        p.accent.withValues(alpha: .24),
      ),
      AccountBadgeTone.warm => (
        p.accentWarm.withValues(alpha: p.isDark ? .14 : .08),
        p.accentWarm,
        p.accentWarm.withValues(alpha: .28),
      ),
      AccountBadgeTone.danger => (
        p.danger.withValues(alpha: p.isDark ? .15 : .08),
        p.danger,
        p.danger.withValues(alpha: .32),
      ),
      _ => (p.panelMuted, p.muted, p.line),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(icon, size: 15, color: fg),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, color: p.ink, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class _QrProfileStrip extends StatelessWidget {
  const _QrProfileStrip({
    required this.platformName,
    required this.profile,
    required this.view,
  });

  final String platformName;
  final AccountProfile? profile;
  final _PlatformViewState view;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = profile?.name.trim() ?? '';
    final id = profile?.id.trim() ?? '';
    final (
      String? badgeLabel,
      AccountBadgeTone badgeTone,
    ) = view.loadingPlaylists
        ? (
            tr(context, '正在读取歌单…', 'Loading playlists…'),
            AccountBadgeTone.accent,
          )
        : view.playlistsError != null
        ? (
            tr(context, '歌单读取失败', 'Could not load playlists'),
            AccountBadgeTone.warm,
          )
        : view.playlistsLoaded
        ? (
            view.playlists.isNotEmpty
                ? tr(
                    context,
                    '已读取 ${view.playlists.length} 个歌单',
                    'Loaded ${view.playlists.length} playlists',
                  )
                : tr(context, '暂无个人歌单', 'No playlists'),
            AccountBadgeTone.accent,
          )
        : (null, AccountBadgeTone.neutral);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
      decoration: BoxDecoration(
        color: p.accentSoft,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.accent.withValues(alpha: .26)),
      ),
      child: Row(
        children: [
          Icon(Icons.account_circle_outlined, size: 17, color: p.accentInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name.isNotEmpty
                  ? (id.isNotEmpty ? '$name  ·  ID: $id' : name)
                  : tr(
                      context,
                      '已登录 $platformName',
                      'Signed in to $platformName',
                    ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: p.ink,
              ),
            ),
          ),
          if (badgeLabel != null) ...[
            const SizedBox(width: 8),
            AccountStatusPill(
              label: badgeLabel,
              tone: badgeTone,
              compact: true,
            ),
          ],
        ],
      ),
    );
  }
}

class _SpotifyProfileStrip extends StatelessWidget {
  const _SpotifyProfileStrip({
    required this.profile,
    required this.busy,
    required this.onRefreshProfile,
  });

  final AccountProfile? profile;
  final bool busy;
  final VoidCallback onRefreshProfile;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: p.accentSoft,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.accent.withValues(alpha: .24)),
      ),
      child: Row(
        children: [
          Icon(Icons.person_outline_rounded, size: 16, color: p.accentInk),
          const SizedBox(width: 8),
          Expanded(
            child: profile != null
                ? Text(
                    tr(
                      context,
                      'Spotify 账号：${profile!.name}  (${profile!.id})',
                      'Spotify · ${profile!.name} (${profile!.id})',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  )
                : Text(
                    tr(
                      context,
                      '已恢复本机 Spotify 授权（尚未读取个人资料）',
                      'Spotify access restored. Profile not loaded yet.',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.2, color: p.ink),
                  ),
          ),
          const SizedBox(width: 6),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontFamily: 'PingFang SC',
                fontFamilyFallback: musicFontFallback,
                fontSize: 11.8,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: busy ? null : onRefreshProfile,
            child: Text(
              profile == null
                  ? tr(context, '读取资料', 'Load profile')
                  : tr(context, '刷新资料', 'Refresh profile'),
            ),
          ),
        ],
      ),
    );
  }
}

class _QqWebProfileStrip extends StatelessWidget {
  const _QqWebProfileStrip({
    required this.snapshot,
    required this.autoSession,
    this.onOpenFavorites,
    this.onOpenPlaylists,
  });

  final AccountWebSnapshot snapshot;
  final bool autoSession;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final nickname = snapshot.name.trim();
    final hasName = nickname.isNotEmpty;
    final summary = [
      if (snapshot.playlists.isNotEmpty)
        tr(
          context,
          '${snapshot.playlists.length} 个歌单',
          '${snapshot.playlists.length} playlists',
        ),
      if (snapshot.tracks.isNotEmpty)
        snapshot.showsFavorites
            ? tr(
                context,
                '${snapshot.tracks.length} 首喜欢歌曲',
                '${snapshot.tracks.length} favorites',
              )
            : tr(
                context,
                '${snapshot.tracks.length} 首曲目',
                '${snapshot.tracks.length} tracks',
              ),
    ].join(' · ');

    return Container(
      key: const ValueKey('qq-web-profile-strip'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: p.accentSecondary.withValues(alpha: p.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.accentSecondary.withValues(alpha: .28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.account_circle_outlined,
                    size: 16.5,
                    color: p.accentSecondary,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    hasName
                        ? nickname
                        : tr(context, '已确认本人网页登录', 'Web sign-in verified'),
                    style: TextStyle(
                      fontSize: 12.6,
                      fontWeight: FontWeight.w700,
                      color: p.ink,
                    ),
                  ),
                ],
              ),
              AccountStatusPill(
                label: autoSession
                    ? tr(
                        context,
                        '官方 QQ 扫码 · 网页会话（非 API）',
                        'QQ QR · Web session only',
                      )
                    : tr(
                        context,
                        '网页会话 · 非 API 授权',
                        'Web session · No API access',
                      ),
                tone: AccountBadgeTone.secondary,
                compact: true,
              ),
              if (summary.isNotEmpty)
                AccountStatusPill(
                  label: summary,
                  tone: AccountBadgeTone.neutral,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            autoSession
                ? tr(
                    context,
                    '已自动连接个人曲库，可查看喜欢、歌单和每日推荐，按账号权限点播。',
                    'Library connected. Browse favorites, playlists, and daily picks. Playback depends on access.',
                  )
                : tr(
                    context,
                    '当前为 QQ 音乐网页会话，仅展示官网当前页可见条目，非 API 授权。',
                    'QQ Music web session. Only visible items are available. No API access.',
                  ),
            style: TextStyle(fontSize: 11.4, color: p.muted, height: 1.42),
          ),
          if ((snapshot.showsFavorites && onOpenFavorites != null) ||
              onOpenPlaylists != null) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (snapshot.showsFavorites && onOpenFavorites != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(
                        fontFamily: 'PingFang SC',
                        fontFamilyFallback: musicFontFallback,
                        fontSize: 11.6,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: onOpenFavorites,
                    icon: const Icon(Icons.favorite_outline_rounded, size: 14),
                    label: Text(tr(context, '打开我喜欢的', 'Open favorites')),
                  ),
                if (onOpenPlaylists != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(
                        fontFamily: 'PingFang SC',
                        fontFamilyFallback: musicFontFallback,
                        fontSize: 11.6,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: onOpenPlaylists,
                    icon: const Icon(Icons.playlist_play_rounded, size: 14.5),
                    label: Text(tr(context, '打开歌单', 'Open playlists')),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

final RegExp _sensitiveAccountErrorPattern = RegExp(
  r'(set-cookie|cookie\s*(?:=|%3d)|authorization\s*:|bearer\s+\S+|'
  r'session[_-]?id\s*(?:=|%3d)|session[_-]?key\s*(?:=|%3d)|'
  r'sid_tt\s*(?:=|%3d)|passport_csrf|music_u\s*(?:=|%3d)|'
  r'p_skey\s*(?:=|%3d)|p_uin\s*(?:=|%3d)|pt_oauth_token|ptsigx\s*(?:=|%3d)|'
  r'ptqrtoken\s*(?:=|%3d)|g_tk\s*(?:=|%3d)|qrsig\s*(?:=|%3d)|'
  r'securecaptcha\s*(?:=|%3d)|validate\s*(?:=|%3d)|nec_token|'
  r'\b(?:code|state|wx_code|auth_?code|oauth_?token|id_?token|skey|token|'
  r'access_?token|refresh_?token|client_secret|secret|ticket|password|'
  r'unikey|csrf_?token|redirect_?uri|redirect_?url|surl)\s*(?:=|%3d)|'
  r'access_token|refresh_token|client_secret|'
  r'https?://[^\s]*[?#]|(?:^|[\s(:：（「『\[])/[A-Za-z0-9._~/-]+[?#]\S*|'
  r'SocketException|HttpException|HandshakeException|FormatException|'
  r'ClientException|PlatformException|StackTrace|\bException:|#0\s+)',
  caseSensitive: false,
);

String _safeAccountErrorText(Object error, {String fallback = '操作未完成，请稍后重试'}) {
  if (error is AccountException) {
    final trimmed = error.message.trim();
    if (trimmed.isNotEmpty &&
        !_sensitiveAccountErrorPattern.hasMatch(trimmed)) {
      return trimmed;
    }
    return fallback;
  }
  return fallback;
}

final class _Notice {
  const _Notice({
    required this.text,
    this.detail,
    this.isError = false,
    this.platform,
    this.isQrSuccess = false,
    this.isQqWindowSuccess = false,
  });

  final String text;
  final String? detail;
  final bool isError;
  final AccountPlatform? platform;
  final bool isQrSuccess;
  final bool isQqWindowSuccess;
}

final class _PlatformViewState {
  bool showHosts = false;
  bool showSpotifyConfig = false;
  bool showWebFallback = false;
  bool expandedLibrary = false;
  bool qqAutoSignInSession = false;

  bool loadingPlaylists = false;
  bool playlistsLoaded = false;
  bool loadingTracks = false;
  bool loadingDevices = false;

  int playlistsRequestId = 0;
  int tracksRequestId = 0;
  int devicesRequestId = 0;

  List<AccountItem> playlists = const [];
  int? playlistsNextOffset;
  String? playlistsError;
  AccountItem? selectedPlaylist;

  List<AccountItem> tracks = const [];
  int? tracksNextOffset;
  String? tracksError;

  List<AccountDevice> devices = const [];
  String? selectedDeviceId;

  AccountWebActionKind? webAction;
  String? webTargetName;
  String? webTargetId;
  bool webInvalidated = false;
  AccountException? webError;
  bool hadWebSnapshot = false;
  bool webActionInFlight = false;
  String? sodaError;

  AccountWebContext get webContext => AccountWebContext(
    lastAction: webAction,
    lastTargetName: webTargetName,
    lastTargetId: webTargetId,
    snapshotInvalidated: webInvalidated,
    lastError: webError,
  );

  void clearApiLibraryData() {
    expandedLibrary = false;
    loadingPlaylists = false;
    playlistsLoaded = false;
    loadingTracks = false;
    loadingDevices = false;
    playlistsRequestId++;
    tracksRequestId++;
    devicesRequestId++;
    playlists = const [];
    playlistsNextOffset = null;
    playlistsError = null;
    selectedPlaylist = null;
    tracks = const [];
    tracksNextOffset = null;
    tracksError = null;
    devices = const [];
    selectedDeviceId = null;
  }

  void clearWebContext() {
    showWebFallback = false;
    qqAutoSignInSession = false;
    webAction = null;
    webTargetName = null;
    webTargetId = null;
    webInvalidated = false;
    webError = null;
    hadWebSnapshot = false;
    webActionInFlight = false;
  }

  void clearAllSessionData() {
    clearApiLibraryData();
    clearWebContext();
    sodaError = null;
  }
}
