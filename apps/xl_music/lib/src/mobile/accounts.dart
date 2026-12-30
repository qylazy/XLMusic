import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../account_ui.dart';
import '../account_web_ui.dart';
import '../accounts.dart' as accounts show AccountPage;
import '../accounts.dart' hide AccountPage;
import '../app_language.dart';
import '../cloud_art_preference.dart';
import '../qq_signin_dialog.dart' show QqSignInDialogOutcome;
import 'account_detail_view.dart';
import 'account_mobile_channel.dart';
import 'account_qq_sheet.dart';
import 'account_qr_sheet.dart';
import 'neon_motion.dart';
import 'neon_sheets.dart';
import 'neon_tokens.dart';

export 'account_mobile_channel.dart'
    show MobileAccountBridge, mobileAccountsChannel;
export 'account_qr_export.dart' show exportQrToPng, isJpegBytes, isPngBytes;

const _pageSize = 20;

/// Full-screen Android mobile music-platform accounts page.
///
/// Owns a complete [Scaffold] that returns via `Navigator.pop` and delegates
/// library navigation to [onLibrary] (the caller pops this route and opens the
/// requested platform library).
class MobileAccountsPage extends StatefulWidget {
  const MobileAccountsPage({
    required this.controller,
    required this.onLibrary,
    this.initialPlatform,
    super.key,
  });

  final AccountController controller;
  final AccountPlatform? initialPlatform;
  final void Function(AccountPlatform platform, bool web) onLibrary;

  @override
  State<MobileAccountsPage> createState() => _MobileAccountsPageState();
}

class _MobileAccountsPageState extends State<MobileAccountsPage>
    with WidgetsBindingObserver {
  final MobileAccountBridge _bridge = const MobileAccountBridge();
  final _scroll = ScrollController();
  final _playerSections = {
    AccountPlatform.apple: GlobalKey(),
    AccountPlatform.spotify: GlobalKey(),
  };
  int _accountGeneration = 0;
  final Map<AccountPlatform, MobilePlatformSessionState> _sessions = {
    for (final platform in AccountPlatform.values)
      platform: MobilePlatformSessionState(),
  };

  AccountPlatform? _detail;
  bool _openedDirectlyToDetail = false;
  bool _loadingInitial = false;
  bool _autoCheckQrOnResume = true;
  bool? _mediaAccess;
  bool _awaitingMediaSettingsReturn = false;
  AccountPlatform? _activeQrSheetPlatform;
  Map<String, int> _imageCounts = const {};
  int _imageRevision = 0;
  bool _qqWindowFlowActive = false;
  bool _openingPlayerApp = false;
  int _playerLaunch = 0;
  bool _showAccountPrefs = false;
  _MobileAccountNotice? _notice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onControllerChanged);
    _hydrateExistingWebState();
    if (widget.initialPlatform case final platform?) {
      _detail = platform;
      _openedDirectlyToDetail = true;
    }
    if (!widget.controller.loaded) {
      unawaited(_ensureLoaded());
    }
    unawaited(_refreshMediaAccess());
    unawaited(_refreshLoginImages());
  }

  Future<void> _refreshLoginImages() async {
    final revision = ++_imageRevision;
    final counts = await _bridge.loginImageCounts();
    if (!mounted || revision != _imageRevision) return;
    setState(() => _imageCounts = counts);
  }

  Future<void> _cleanLoginImages(AccountPlatform platform) async {
    final name = localizedPlatformName(context, platform);
    final confirmed = await showNeonConfirmSheet(
      context,
      icon: Icons.qr_code_rounded,
      title: tr(context, '清理「$name」登录码？', 'Remove $name login codes?'),
      message: tr(
        context,
        '仅删除 XLMusic 保存到相册的该平台登录二维码。已修改、重命名或移动的图片会保留。账号登录状态不受影响。',
        'Remove only the original QR images XLMusic saved for this service. Edited, renamed and moved images will be kept. You will stay signed in.',
      ),
      cancelLabel: tr(context, '保留', 'Keep'),
      confirmLabel: tr(context, '清理', 'Remove'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final removed = await _bridge.cleanLoginImages(platform);
    await _refreshLoginImages();
    if (!mounted) return;
    final incomplete =
        removed == null || (_imageCounts[platform.name] ?? 0) > 0;
    showNeonToast(
      context,
      incomplete
          ? tr(
              context,
              '部分登录码无法清理，请重试',
              'Some codes could not be removed. Try again.',
            )
          : removed == 0
          ? tr(context, '未找到未修改的登录码', 'No original codes found.')
          : tr(
              context,
              '已清理 $removed 张登录码',
              'Removed ${englishCount(removed, 'login code')}.',
            ),
      tone: incomplete ? NeonNoticeTone.warning : NeonNoticeTone.success,
    );
  }

  @override
  void didUpdateWidget(MobileAccountsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      // A new account can have an entirely different set of controls. Its
      // first action must not inherit the previous login form's scroll offset.
      _accountGeneration++;
      _playerLaunch++;
      _openingPlayerApp = false;
      _notice = null;
      if (_qqWindowFlowActive) {
        _qqWindowFlowActive = false;
        oldWidget.controller.cancelQqWindow();
      }
      widget.controller.addListener(_onControllerChanged);
      for (final session in _sessions.values) {
        session.clearAll();
      }
      _hydrateExistingWebState();
      if (!widget.controller.loaded) {
        unawaited(_ensureLoaded());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    widget.controller.removeListener(_onControllerChanged);
    if (_qqWindowFlowActive) {
      _qqWindowFlowActive = false;
      widget.controller.cancelQqWindow();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      // Refresh Android notification/media permission automatically on return.
      final wasWaiting = _awaitingMediaSettingsReturn;
      _awaitingMediaSettingsReturn = false;
      unawaited(_refreshMediaAccess(announceIfGranted: wasWaiting));
    }
  }

  void _hydrateExistingWebState() {
    for (final state in widget.controller.states) {
      final snapshot = widget.controller.webSnapshot(state.platform);
      if (supportsWebSessionSync(state) && snapshot != null) {
        final session = _sessions[state.platform]!;
        session.hadWebSnapshot = true;
        if (state.platform == AccountPlatform.qq &&
            widget.controller.hasAutomaticQqLibrary) {
          session.qqAutoSignInSession = true;
          session.showWebFallback = true;
        }
      }
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    for (final state in widget.controller.states) {
      final session = _sessions[state.platform]!;
      if (!state.installed || !state.enabled || !state.authorized) {
        session.clearApiLibraryData();
        if (_notice?.isSuccess == true &&
            !_notice!.web &&
            _notice?.platform == state.platform) {
          _notice = null;
        }
      }
      final currentSnapshot = widget.controller.webSnapshot(state.platform);
      if (!supportsWebSessionSync(state)) {
        session.clearWebContext();
        if (state.platform == AccountPlatform.qq &&
            _notice?.isSuccess == true &&
            _notice!.web) {
          _notice = null;
        }
      } else if (currentSnapshot != null) {
        session.hadWebSnapshot = true;
        if (currentSnapshot.state != 'loading') {
          session.webInvalidated = false;
          session.webError = null;
        }
        if (state.platform == AccountPlatform.qq &&
            widget.controller.hasAutomaticQqLibrary) {
          session.qqAutoSignInSession = true;
          session.showWebFallback = true;
        }
        if (state.platform == AccountPlatform.qq &&
            currentSnapshot.state != 'signedIn') {
          session.qqAutoSignInSession = false;
          if (_notice?.isSuccess == true &&
              _notice!.web &&
              _notice?.platform == AccountPlatform.qq) {
            _notice = null;
          }
        }
      } else if (session.hadWebSnapshot && !session.webActionInFlight) {
        session.hadWebSnapshot = false;
        if (state.platform == AccountPlatform.qq) {
          session.qqAutoSignInSession = false;
          if (_notice?.isSuccess == true &&
              _notice!.web &&
              _notice?.platform == AccountPlatform.qq) {
            _notice = null;
          }
        }
        if (session.webError == null) {
          session.webInvalidated = true;
          session.webAction = null;
          session.webTargetName = null;
          session.webTargetId = null;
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
      if (mounted) setState(() => _loadingInitial = false);
    }
  }

  Future<void> _refreshMediaAccess({bool announceIfGranted = false}) async {
    final previous = _mediaAccess;
    final current = await _bridge.mediaAccess();
    if (!mounted) return;
    setState(() => _mediaAccess = current);
    if (current == false) {
      for (final platform in [AccountPlatform.apple, AccountPlatform.spotify]) {
        widget.controller.updateLinkedPlayer(platform, null);
      }
    }
    if (announceIfGranted && current == true && previous != true) {
      _setNotice(
        tr(
          context,
          '已获取通知读取权限，现在可连接本机 Apple Music 或 Spotify 媒体联动。',
          'Notification access granted. You can now link local Apple Music or Spotify playback.',
        ),
        tone: MobileTone.success,
      );
    }
  }

  Future<void> _requestMediaAccess() async {
    _awaitingMediaSettingsReturn = true;
    final opened = await _bridge.requestMediaAccess();
    if (!mounted) return;
    if (!opened) {
      _awaitingMediaSettingsReturn = false;
      _setNotice(
        tr(
          context,
          '未能打开系统通知使用权设置页，请手动在系统设置中为 XLMusic 开启通知读取权限。',
          'Could not open system settings. Enable notification access for XLMusic manually.',
        ),
        tone: MobileTone.warning,
      );
      return;
    }
    _setNotice(
      tr(
        context,
        '请在系统设置中允许 XLMusic 的通知读取权限，返回应用后将自动刷新状态。',
        'Enable notification access for XLMusic in system settings, then return here.',
      ),
      tone: MobileTone.accent,
    );
  }

  void _setNotice(
    String text, {
    String? detail,
    MobileTone tone = MobileTone.accent,
    AccountPlatform? platform,
    bool isSuccess = false,
    bool web = false,
  }) {
    if (!mounted) return;
    final belowBanner = _scroll.hasClients && _scroll.offset > 32;
    setState(() {
      _notice = _MobileAccountNotice(
        text: text,
        detail: detail,
        tone: tone,
        platform: platform,
        isSuccess: isSuccess,
        web: web,
      );
    });
    if (!belowBanner) return;
    if (isSuccess) {
      // Reveal the signed-in banner and its Open Library action.
      if (NeonMotion.reduced(context)) {
        _scroll.jumpTo(0);
      } else {
        unawaited(
          _scroll.animateTo(
            0,
            duration: NeonMotion.sheet,
            curve: NeonMotion.emphasized,
          ),
        );
      }
    } else {
      // Keep the user's position in a long account settings page. A failure
      // several screens above the action must still be visible immediately.
      showNeonToast(
        context,
        text,
        tone: switch (tone) {
          MobileTone.danger => NeonNoticeTone.danger,
          MobileTone.warning => NeonNoticeTone.warning,
          MobileTone.success => NeonNoticeTone.success,
          _ => NeonNoticeTone.info,
        },
      );
    }
  }

  void _reportError(Object error) {
    if (!mounted) return;
    if (error is AccountException) {
      if (error.code == AccountErrorCode.cancelled) {
        _setNotice(
          mobileSafeErrorText(
            context,
            error,
            fallback: tr(context, '操作已取消', 'Canceled'),
          ),
          tone: MobileTone.neutral,
        );
        return;
      }
      String? detail;
      if (error.code == AccountErrorCode.rateLimited &&
          error.retryAfter != null) {
        final seconds = error.retryAfter!.inSeconds.clamp(1, 3600);
        detail = tr(
          context,
          '平台触发限流，请约 $seconds 秒后重试。',
          'Rate limited. Try again in about $seconds seconds.',
        );
      } else if (error.code == AccountErrorCode.noDevice) {
        detail = tr(
          context,
          '请先在手机或电脑上打开 Spotify 播放，再点击「刷新设备」。',
          'Start playback on a Spotify device, then tap Refresh.',
        );
      }
      _setNotice(
        mobileSafeErrorText(context, error),
        detail: detail,
        tone: MobileTone.danger,
      );
      return;
    }
    _setNotice(mobileSafeErrorText(context, error), tone: MobileTone.danger);
  }

  Future<bool> _runAction(
    Future<void> Function() action, {
    String? successMessage,
  }) async {
    try {
      await action();
      if (successMessage != null && mounted) {
        _setNotice(successMessage, tone: MobileTone.success);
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

  bool _isQrFlowActive(AccountPlatform platform) {
    if (platform == AccountPlatform.qq && _qqWindowFlowActive) return true;
    if (_activeQrSheetPlatform == platform) return true;
    final qr = widget.controller.qrLogin(platform);
    if (qr == null) return false;
    return qr.phase == QrPhase.preparing ||
        qr.phase == QrPhase.waiting ||
        qr.phase == QrPhase.scanned ||
        qr.phase == QrPhase.verifying;
  }

  AccountWebSnapshot? _signedInWebSnapshot(AccountState state) {
    if (!state.installed ||
        !state.enabled ||
        state.desktop ||
        !supportsWebSessionSync(state)) {
      return null;
    }
    final snap = widget.controller.webSnapshot(state.platform);
    return snap?.state == 'signedIn' ? snap : null;
  }

  void _openDetail(AccountPlatform platform) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    setState(() {
      if (_notice?.platform != platform) _notice = null;
      _detail = platform;
      _openedDirectlyToDetail = false;
    });
  }

  void _showAllPlatforms() {
    ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    setState(() {
      _playerLaunch++;
      _openingPlayerApp = false;
      _detail = null;
      _openedDirectlyToDetail = false;
      _notice = null;
    });
  }

  void _handleBack() {
    if (_detail != null && !_openedDirectlyToDetail) {
      _showAllPlatforms();
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _install(AccountState state) async {
    if (_hasQr(state.platform)) {
      await _startQrFlow(state);
      return;
    }
    final choice = await showMobileInstallConsentSheet(context, state);
    if (choice == AccountInstallChoice.cancel || !mounted) return;
    final platform = state.platform;
    final name = localizedPlatformName(context, platform);
    if (choice == AccountInstallChoice.connect) {
      final ok = await _runAction(() async {
        await widget.controller.install(platform);
        if (mounted) await widget.controller.setEnabled(platform, true);
      });
      if (!ok || !mounted) return;
      final current = widget.controller.state(platform);
      if (!current.enabled || current.authorized) return;
      if (platform == AccountPlatform.spotify) {
        if (widget.controller.spotifyClientId == null) {
          setState(() {
            _detail = platform;
            _sessions[platform]!.showSpotifyConfig = true;
          });
        } else if (current.capabilities.canAuthorize) {
          await _login(current);
        }
      } else if (platform == AccountPlatform.apple) {
        setState(() {
          _detail = platform;
          _sessions[platform]!.showWebFallback = true;
        });
        _setNotice(
          tr(
            context,
            '已启用 Apple Music：可直接使用官网隔离同步或连接本机媒体联动。',
            'Apple Music enabled. Sync playlists on the website or link local playback.',
          ),
          tone: MobileTone.accent,
        );
      }
      return;
    }
    await _runAction(
      () => widget.controller.install(platform),
      successMessage: tr(
        context,
        '已安装「$name」，按需手动开启开关即可使用。',
        'Installed $name. Enable it whenever you are ready.',
      ),
    );
  }

  Future<void> _toggleEnabled(AccountState state, bool enabled) async {
    if (!enabled) _sessions[state.platform]!.clearAll();
    final name = localizedPlatformName(context, state.platform);
    await _runAction(
      () => widget.controller.setEnabled(state.platform, enabled),
      successMessage: enabled
          ? tr(context, '已开启「$name」。', 'Enabled $name.')
          : tr(context, '已停用「$name」。', 'Disabled $name.'),
    );
  }

  Future<void> _uninstall(AccountState state) async {
    final confirmed = await showMobileUninstallSheet(context, state);
    if (!confirmed || !mounted) return;
    final name = localizedPlatformName(context, state.platform);
    _sessions[state.platform]!.clearAll();
    await _runAction(
      () => widget.controller.uninstall(state.platform),
      successMessage: tr(
        context,
        '已卸载「$name」并清理本机凭据与隔离网页会话。',
        'Uninstalled $name and cleared credentials and web sessions.',
      ),
    );
  }

  Future<void> _login(AccountState state) async {
    if (state.platform == AccountPlatform.spotify &&
        (widget.controller.spotifyClientId == null ||
            widget.controller.spotifyClientId!.isEmpty)) {
      setState(
        () => _sessions[AccountPlatform.spotify]!.showSpotifyConfig = true,
      );
      _setNotice(
        tr(
          context,
          '请先配置 Spotify 公开 Client ID',
          'Set a public Spotify Client ID first',
        ),
        tone: MobileTone.warning,
      );
      return;
    }
    await _runAction(() => widget.controller.login(state.platform));
  }

  Future<void> _logout(AccountState state) async {
    _sessions[state.platform]!.clearAll();
    final name = localizedPlatformName(context, state.platform);
    final hasQr = _hasQr(state.platform);
    final isAppleWebFallback =
        state.platform == AccountPlatform.apple &&
        state.enabled &&
        !state.authorized;
    await _runAction(
      () async {
        await widget.controller.logout(state.platform);
        if (mounted && isAppleWebFallback && !state.desktop) {
          setState(() => _sessions[state.platform]!.showWebFallback = true);
        }
      },
      successMessage: state.desktop
          ? tr(context, '已断开本机媒体联动。', 'Disconnected local media player.')
          : hasQr
          ? tr(
              context,
              '已退出「$name」并清理本机凭据。',
              'Signed out of $name and cleared local credentials.',
            )
          : isAppleWebFallback
          ? tr(
              context,
              '已清除「$name」隔离网页会话。',
              'Cleared $name isolated web session.',
            )
          : tr(context, '已注销「$name」本机授权。', 'Revoked local access for $name.'),
    );
  }

  Future<void> _connectPlayer(AccountState state) async {
    if (state.busy) return;
    final source = widget.controller;
    // The hero can be several screens above the local controls. Show the
    // explanation first. Only the explicit permission button opens settings.
    if (_mediaAccess == null) await _refreshMediaAccess();
    if (!mounted || _detail != state.platform || source != widget.controller) {
      return;
    }
    if (_mediaAccess == false) {
      final target = _playerSections[state.platform]?.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(
          target,
          duration: NeonMotion.resolve(context, NeonMotion.page),
          curve: NeonMotion.emphasized,
          alignment: .05,
        );
      } else {
        _setNotice(
          tr(
            context,
            '请先在本机媒体联动中开启通知使用权。',
            'Enable notification access in the local media section first.',
          ),
          tone: MobileTone.warning,
        );
      }
      return;
    }
    final ok = await _runAction(
      () => widget.controller.connectPlayer(state.platform),
      successMessage: tr(
        context,
        '已连接本机 ${localizedPlatformName(context, state.platform)} 媒体联动。',
        'Linked local ${localizedPlatformName(context, state.platform)} playback.',
      ),
    );
    if (ok && mounted) {
      setState(() {
        final session = _sessions[state.platform]!;
        session.clearAll();
        session.showSpotifyConfig = false;
      });
    }
  }

  Future<void> _openPlayerApp(AccountPlatform platform) async {
    if (_openingPlayerApp) return;
    final launch = ++_playerLaunch;
    NeonHaptics.trigger(NeonHapticKind.selection);
    setState(() => _openingPlayerApp = true);
    try {
      final opened = await _bridge.openPlayerApp(platform);
      if (!mounted ||
          launch != _playerLaunch ||
          _detail != platform ||
          opened) {
        return;
      }
      final name = localizedPlatformName(context, platform);
      showNeonToast(
        context,
        tr(
          context,
          '未找到 $name，请先在本机安装官方应用。',
          '$name was not found on this device. Install the official app first.',
        ),
        tone: NeonNoticeTone.warning,
      );
    } finally {
      if (mounted && launch == _playerLaunch) {
        setState(() => _openingPlayerApp = false);
      }
    }
  }

  Future<void> _startQrFlow(AccountState state, {String? initialMethod}) async {
    final platform = state.platform;
    if (!_hasQr(platform)) return;
    final wasAuthorized = state.installed && state.enabled && state.authorized;

    if (!state.installed) {
      final choice = await showMobileQrConsentSheet(context, state);
      if (!mounted || choice == AccountQrConsentChoice.cancel) return;
      if (choice == AccountQrConsentChoice.installOnly) {
        final name = localizedPlatformName(context, platform);
        await _runAction(
          () => widget.controller.install(platform),
          successMessage: tr(
            context,
            '已安装「$name」，开启开关后即可扫码登录。',
            'Installed $name. Enable it to sign in.',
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
    setState(() => _activeQrSheetPlatform = platform);
    late final bool succeeded;
    try {
      succeeded = await showMobileQrLoginSheet(
        context,
        controller: widget.controller,
        platform: platform,
        initialMethod: initialMethod,
        bridge: _bridge,
        initialAutoCheckOnResume: _autoCheckQrOnResume,
        onAutoCheckOnResumeChanged: (value) {
          if (mounted) setState(() => _autoCheckQrOnResume = value);
        },
        onFallbackToWebsite: () => fallbackToWebsite = true,
        onSwitchToQqWindow:
            platform == AccountPlatform.qq &&
                widget.controller.state(platform).capabilities.canOpenWebsite
            ? () => switchToQqWindow = true
            : null,
      );
    } finally {
      if (mounted && _activeQrSheetPlatform == platform) {
        setState(() => _activeQrSheetPlatform = null);
        unawaited(_refreshLoginImages());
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

    final name = localizedPlatformName(context, platform);
    final nickname = latest.profile?.name.trim();
    _setNotice(
      nickname != null && nickname.isNotEmpty
          ? tr(
              context,
              '已登录「$name」· $nickname',
              'Signed in to $name · $nickname',
            )
          : tr(context, '已登录「$name」', 'Signed in to $name'),
      detail: tr(
        context,
        '凭据已安全保存，点击下方按钮立即浏览该平台曲库。',
        'Credentials saved securely. Open the library anytime.',
      ),
      tone: MobileTone.success,
      platform: platform,
      isSuccess: true,
      web: false,
    );
  }

  Future<void> _startQqWindowFlow(AccountState state) async {
    if (!_supportsQqWindowSignIn(state)) {
      await _startQrFlow(state);
      return;
    }
    if (_qqWindowFlowActive || _activeQrSheetPlatform != null) return;

    if (!state.installed) {
      final choice = await showMobileQqConsentSheet(context, state);
      if (!mounted || choice == AccountQrConsentChoice.cancel) return;
      if (choice == AccountQrConsentChoice.installOnly) {
        await _runAction(
          () => widget.controller.install(AccountPlatform.qq),
          successMessage: tr(
            context,
            '已安装「QQ 音乐」，开启开关后即可登录。',
            'Installed QQ Music. Enable it to sign in.',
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

    final methods = widget.controller.qrMethods(AccountPlatform.qq);
    setState(() => _qqWindowFlowActive = true);
    late final QqSignInDialogOutcome outcome;
    try {
      outcome = await showMobileQqSignInSheet(
        context,
        controller: widget.controller,
        bridge: _bridge,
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
        final session = _sessions[AccountPlatform.qq]!;
        setState(() {
          session.qqAutoSignInSession = true;
          session.showWebFallback = true;
          session.hadWebSnapshot = true;
          session.webAction = null;
          session.webTargetName = null;
          session.webTargetId = null;
          session.webInvalidated = false;
          session.webError = null;
        });
        final nickname = snapshot.name.trim();
        _setNotice(
          nickname.isNotEmpty
              ? tr(
                  context,
                  'QQ 音乐官方网页已连接 · $nickname',
                  'QQ Music web connected · $nickname',
                )
              : tr(context, 'QQ 音乐官方网页已连接', 'QQ Music web connected'),
          detail: tr(
            context,
            '可自动分页读取喜欢、歌单与每日推荐（网页会话，非 API）。',
            'Auto-syncs favorites, playlists, and daily picks (web session).',
          ),
          tone: MobileTone.secondary,
          platform: AccountPlatform.qq,
          isSuccess: true,
          web: true,
        );
    }
  }

  Future<void> _fallbackToWebsiteLogin(AccountPlatform platform) async {
    final latest = widget.controller.state(platform);
    if (!supportsWebSessionSync(latest)) return;
    final session = _sessions[platform]!;
    setState(() {
      _detail = platform;
      session.showWebFallback = true;
      session.webError = null;
      session.webInvalidated = false;
    });
    final opened = await _navigateWebsite(
      latest,
      'login',
      actionKind: AccountWebActionKind.login,
    );
    if (opened && mounted) {
      final name = localizedPlatformName(context, platform);
      _setNotice(
        tr(context, '已打开「$name」官方隔离登录页', 'Opened $name isolated sign-in'),
        detail: tr(
          context,
          '在官方隔离页完成后返回点击「登录完成后同步」（网页会话独立于扫码授权）。',
          'Complete sign-in on the website, then tap Sync after sign-in.',
        ),
        tone: MobileTone.secondary,
      );
    }
  }

  Future<void> _recheckQrLogin(AccountState state) async {
    if (!_hasQr(state.platform)) return;
    final ok = await _runAction(
      () => widget.controller.recheckQrLogin(state.platform),
    );
    if (!ok || !mounted) return;
    final latest = widget.controller.state(state.platform);
    if (latest.authorized) {
      final name = localizedPlatformName(context, state.platform);
      final nickname = latest.profile?.name.trim();
      _setNotice(
        nickname != null && nickname.isNotEmpty
            ? tr(
                context,
                '已恢复「$name」登录 · $nickname',
                'Restored $name · $nickname',
              )
            : tr(context, '已恢复「$name」登录状态', 'Restored $name session'),
        tone: MobileTone.success,
        platform: state.platform,
        isSuccess: true,
        web: false,
      );
    }
  }

  Future<void> _openSodaClient(AccountState state) async {
    if (!state.installed || !state.enabled) return;
    final session = _sessions[AccountPlatform.soda]!;
    setState(() => session.sodaError = null);
    try {
      await widget.controller.openSodaClient();
      if (!mounted) return;
      _setNotice(
        tr(context, '已请求打开汽水音乐官方客户端', 'Requested to open Soda Music'),
        detail: tr(
          context,
          '客户端与 XLMusic 登录状态相互独立；在 XLMusic 看歌单请用抖音扫码。',
          'Separate session from XLMusic. Use Douyin QR to browse here.',
        ),
        tone: MobileTone.accent,
      );
    } catch (error) {
      if (!mounted) return;
      final text = mobileSafeErrorText(
        context,
        error,
        fallback: tr(
          context,
          '未能打开汽水音乐客户端，请确认已安装官方版本。',
          'Could not open Soda Music. Check that the official app is installed.',
        ),
      );
      setState(() => session.sodaError = text);
      _setNotice(text, tone: MobileTone.danger);
    }
  }

  Future<void> _openWebsite(AccountState state) async {
    final session = _sessions[state.platform]!;
    session.webActionInFlight = true;
    session.webError = null;
    session.webInvalidated = false;
    try {
      await widget.controller.openWebsite(state.platform);
      if (!mounted) return;
      setState(() {
        session.showWebFallback = true;
        session.webActionInFlight = false;
        session.hadWebSnapshot = false;
        session.webAction = AccountWebActionKind.open;
        session.webTargetName = null;
        session.webTargetId = null;
        session.webInvalidated = false;
        session.webError = null;
      });
    } catch (error) {
      if (mounted) _handleWebError(state.platform, error);
    }
  }

  Future<bool> _navigateWebsite(
    AccountState state,
    String destination, {
    required AccountWebActionKind actionKind,
    String? targetName,
    String? targetId,
  }) async {
    final session = _sessions[state.platform]!;
    session.showWebFallback = true;
    session.webActionInFlight = true;
    session.webError = null;
    session.webInvalidated = false;
    try {
      await widget.controller.navigateWebsite(state.platform, destination);
      if (!mounted) return false;
      setState(() {
        session.showWebFallback = true;
        session.webActionInFlight = false;
        session.hadWebSnapshot = false;
        session.webAction = actionKind;
        session.webTargetName = targetName;
        session.webTargetId = targetId;
        session.webInvalidated = false;
        session.webError = null;
      });
      return true;
    } catch (error) {
      if (mounted) _handleWebError(state.platform, error);
      return false;
    }
  }

  Future<void> _syncWebsite(AccountState state) async {
    final session = _sessions[state.platform]!;
    session.webActionInFlight = true;
    session.webError = null;
    session.webInvalidated = false;
    try {
      await widget.controller.syncWebsite(state.platform);
      if (!mounted) return;
      final snapshot = widget.controller.webSnapshot(state.platform);
      setState(() {
        session.webActionInFlight = false;
        if (snapshot != null) {
          session.hadWebSnapshot = true;
          session.webAction = null;
          session.webInvalidated = false;
          session.webError = null;
          if (snapshot.state != 'signedIn') {
            session.webTargetName = null;
            session.webTargetId = null;
          }
        } else {
          session.hadWebSnapshot = false;
        }
      });
    } catch (error) {
      if (mounted) _handleWebError(state.platform, error);
    }
  }

  void _handleWebError(AccountPlatform platform, Object error) {
    final session = _sessions[platform]!;
    final stillActive = supportsWebSessionSync(
      widget.controller.state(platform),
    );
    setState(() {
      session.webActionInFlight = false;
      session.hadWebSnapshot = false;
      session.webAction = null;
      session.webTargetName = null;
      session.webTargetId = null;
      if (!stillActive) {
        session.clearWebContext();
      } else if (error is AccountException &&
          error.code == AccountErrorCode.cancelled) {
        session.webInvalidated = true;
        session.webError = null;
      } else if (error is AccountException) {
        session.webError = error;
        session.webInvalidated = false;
      } else {
        session.webError = AccountException(
          AccountErrorCode.native,
          mobileSafeErrorText(
            context,
            error,
            fallback: tr(
              context,
              '官网会话同步失败，请稍后重试',
              'Website sync failed. Try again.',
            ),
          ),
        );
        session.webInvalidated = false;
      }
    });
    _reportError(error);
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
      setState(
        () => _sessions[AccountPlatform.spotify]!.showSpotifyConfig = false,
      );
    }
  }

  Future<void> _saveAndConnectSpotify(String value) async {
    final ok = await _runAction(
      () => widget.controller.setSpotifyClientId(value),
    );
    if (!ok || !mounted) return;
    setState(
      () => _sessions[AccountPlatform.spotify]!.showSpotifyConfig = false,
    );
    await _login(widget.controller.state(AccountPlatform.spotify));
  }

  Future<void> _clearSpotifyClientId() async {
    await _runAction(
      () => widget.controller.setSpotifyClientId(null),
      successMessage: tr(
        context,
        '已清除自定义的 Spotify Client ID。',
        'Custom Spotify Client ID cleared.',
      ),
    );
  }

  Future<void> _loadDevices(AccountPlatform platform) async {
    final session = _sessions[platform]!;
    if (session.loadingDevices) return;
    final requestId = ++session.devicesRequestId;
    setState(() => session.loadingDevices = true);
    try {
      final devices = await widget.controller.playbackDevices(platform);
      if (!mounted || session.devicesRequestId != requestId) return;
      setState(() {
        session.devices = List<AccountDevice>.of(devices);
        if (session.selectedDeviceId != null &&
            !session.devices.any((d) => d.id == session.selectedDeviceId)) {
          session.selectedDeviceId = null;
        }
      });
    } catch (error) {
      _reportError(error);
    } finally {
      if (mounted && session.devicesRequestId == requestId) {
        setState(() => session.loadingDevices = false);
      }
    }
  }

  Future<void> _toggleConnectLibrary(AccountState state) async {
    final session = _sessions[state.platform]!;
    final next = !session.showConnectLibrary;
    setState(() => session.showConnectLibrary = next);
    if (!next) return;
    if (state.capabilities.canReadPlaylists && session.playlists.isEmpty) {
      await _loadPlaylists(state.platform, reset: true);
    }
    if (!mounted) return;
    if (state.platform == AccountPlatform.spotify &&
        session.devices.isEmpty &&
        widget.controller.state(state.platform).authorized) {
      await _loadDevices(state.platform);
    }
  }

  Future<void> _loadPlaylists(
    AccountPlatform platform, {
    required bool reset,
  }) async {
    final session = _sessions[platform]!;
    if (session.loadingPlaylists) return;
    final offset = reset ? 0 : session.playlistsNextOffset;
    if (offset == null) return;
    final requestId = ++session.playlistsRequestId;
    setState(() {
      session.loadingPlaylists = true;
      session.playlistsError = null;
    });
    try {
      final accounts.AccountPage page = await widget.controller.playlists(
        platform,
        offset: offset,
        limit: _pageSize,
      );
      if (!mounted || session.playlistsRequestId != requestId) return;
      setState(() {
        if (reset) {
          session.playlists = List<AccountItem>.of(page.items);
          session.selectedPlaylist = null;
          session.tracks = const [];
          session.tracksNextOffset = null;
          session.tracksError = null;
        } else {
          final seen = session.playlists.map((item) => item.id).toSet();
          session.playlists = [
            ...session.playlists,
            for (final item in page.items)
              if (seen.add(item.id)) item,
          ];
        }
        session.playlistsNextOffset = page.nextOffset;
        session.playlistsLoaded = true;
      });
    } catch (error) {
      if (mounted && session.playlistsRequestId == requestId) {
        setState(() {
          session.playlistsError = mobileSafeErrorText(
            context,
            error,
            fallback: tr(context, '读取歌单失败，请重试', 'Could not load playlists'),
          );
        });
      }
      _reportError(error);
    } finally {
      if (mounted && session.playlistsRequestId == requestId) {
        setState(() => session.loadingPlaylists = false);
      }
    }
  }

  Future<void> _selectPlaylist(
    AccountPlatform platform,
    AccountItem playlist,
  ) async {
    final session = _sessions[platform]!;
    setState(() {
      session.selectedPlaylist = playlist;
      session.tracks = const [];
      session.tracksNextOffset = 0;
    });
    await _loadTracks(platform, playlist.id, reset: true);
  }

  Future<void> _loadTracks(
    AccountPlatform platform,
    String playlistId, {
    required bool reset,
  }) async {
    final session = _sessions[platform]!;
    final offset = reset ? 0 : session.tracksNextOffset;
    if (offset == null) return;
    final requestId = ++session.tracksRequestId;
    setState(() {
      session.loadingTracks = true;
      session.tracksError = null;
    });
    try {
      final accounts.AccountPage page = await widget.controller.tracks(
        platform,
        playlistId,
        offset: offset,
        limit: _pageSize,
      );
      if (!mounted ||
          session.tracksRequestId != requestId ||
          session.selectedPlaylist?.id != playlistId) {
        return;
      }
      setState(() {
        if (reset) {
          session.tracks = List<AccountItem>.of(page.items);
        } else {
          final seen = session.tracks.map((item) => item.id).toSet();
          session.tracks = [
            ...session.tracks,
            for (final item in page.items)
              if (seen.add(item.id)) item,
          ];
        }
        session.tracksNextOffset = page.nextOffset;
      });
    } catch (error) {
      if (mounted &&
          session.tracksRequestId == requestId &&
          session.selectedPlaylist?.id == playlistId) {
        setState(() {
          session.tracksError = mobileSafeErrorText(
            context,
            error,
            fallback: tr(context, '读取曲目失败，请重试', 'Could not load tracks'),
          );
        });
      }
      _reportError(error);
    } finally {
      if (mounted && session.tracksRequestId == requestId) {
        setState(() => session.loadingTracks = false);
      }
    }
  }

  Future<void> _playConnectTrack(
    AccountPlatform platform,
    AccountItem track,
  ) async {
    final deviceId = platform == AccountPlatform.spotify
        ? _sessions[platform]!.selectedDeviceId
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

  Future<void> _pausePlatform(AccountPlatform platform) async {
    final deviceId = platform == AccountPlatform.spotify
        ? _sessions[platform]!.selectedDeviceId
        : null;
    await _runAction(
      () => widget.controller.pause(platform, deviceId: deviceId),
      successMessage: tr(context, '已发送暂停指令。', 'Paused.'),
    );
  }

  Future<void> _resumePlatform(AccountPlatform platform) async {
    final deviceId = platform == AccountPlatform.spotify
        ? _sessions[platform]!.selectedDeviceId
        : null;
    await _runAction(
      () => widget.controller.resume(platform, deviceId: deviceId),
      successMessage: tr(context, '已发送继续播放指令。', 'Resumed.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final states = widget.controller.states;
    final detailPlatform = _detail;
    final canPopDirectly = detailPlatform == null || _openedDirectlyToDetail;
    final appBarTitle = detailPlatform == null
        ? tr(context, '音乐平台账号', 'Music accounts')
        : localizedPlatformName(context, detailPlatform);

    return PopScope(
      canPop: canPopDirectly,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && detailPlatform != null && !_openedDirectlyToDetail) {
          _showAllPlatforms();
        }
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): _handleBack,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: const ValueKey('mobile-accounts-scaffold'),
            backgroundColor: t.canvas,
            appBar: AppBar(
              backgroundColor: t.canvas,
              foregroundColor: t.ink,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              leading: IconButton(
                key: const ValueKey('mobile-accounts-back'),
                tooltip: detailPlatform != null && !_openedDirectlyToDetail
                    ? tr(context, '返回所有平台', 'All platforms')
                    : tr(context, '返回', 'Back'),
                onPressed: _handleBack,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              title: Text(
                appBarTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.titleMedium(t).copyWith(fontSize: 18),
              ),
              actions: [
                if (detailPlatform != null && _openedDirectlyToDetail)
                  TextButton(
                    key: const ValueKey('mobile-accounts-all-platforms'),
                    onPressed: _showAllPlatforms,
                    child: Text(tr(context, '所有平台', 'All')),
                  ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: NeonFadeSlide(
                child: Align(
                  key: ValueKey(detailPlatform?.name ?? 'overview'),
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: metrics.maxContentWidth,
                    ),
                    child: ListView(
                      key: PageStorageKey(
                        'account-list-$_accountGeneration-${detailPlatform?.name ?? 'all'}',
                      ),
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(pad, 6, pad, 28),
                      children: [
                        if (_notice case final notice?) ...[
                          _NoticeBannerCard(
                            notice: notice,
                            onOpenLibrary:
                                notice.isSuccess && notice.platform != null
                                ? () => widget.onLibrary(
                                    notice.platform!,
                                    notice.web,
                                  )
                                : null,
                            onDismiss: () => setState(() => _notice = null),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (!widget.controller.loaded && _loadingInitial)
                          MobileGroupCard(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.hourglass_top_rounded,
                                  size: 19,
                                  color: t.accentInk,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    tr(
                                      context,
                                      '正在读取平台账号配置…',
                                      'Loading account settings…',
                                    ),
                                    style: NeonTypography.bodyMedium(t)
                                        .copyWith(color: t.muted),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (detailPlatform != null)
                          _buildDetail(detailPlatform)
                        else
                          _buildOverview(context, states),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetail(AccountPlatform platform) {
    final state = widget.controller.state(platform);
    final session = _sessions[platform]!;
    final webSnap = widget.controller.webSnapshot(platform);
    final qqAuto =
        platform == AccountPlatform.qq &&
        (widget.controller.hasAutomaticQqLibrary ||
            (session.qqAutoSignInSession &&
                state.installed &&
                state.enabled &&
                webSnap?.state == 'signedIn'));
    final qqMethods = widget.controller.qrMethods(AccountPlatform.qq);

    return MobileAccountDetailView(
      controller: widget.controller,
      localSectionKey: _playerSections[platform],
      state: state,
      session: session,
      webSnapshot: webSnap,
      hasQrLogin: _hasQr(platform),
      onCleanLoginImages: (_imageCounts[platform.name] ?? 0) > 0
          ? () => unawaited(_cleanLoginImages(platform))
          : null,
      supportsQqWindowSignIn: _supportsQqWindowSignIn(state),
      qqAutoSignInSession: qqAuto,
      hasQqWechatMethod:
          platform == AccountPlatform.qq && qqMethods.containsKey('wechat'),
      qrActive: _isQrFlowActive(platform),
      canUsePlayer: widget.controller.canConnectPlayer(platform),
      canStartPlayer: widget.controller.canStartPlayerConnection(platform),
      playerStatus: widget.controller.playerStatus(platform),
      mediaAccess: _mediaAccess,
      spotifyClientId: widget.controller.spotifyClientId,
      onOpenLibrary: (web) => widget.onLibrary(platform, web),
      onInstall: () => unawaited(_install(state)),
      onToggleEnabled: (value) => unawaited(_toggleEnabled(state, value)),
      onUninstall: () => unawaited(_uninstall(state)),
      onStartQrLogin: () => unawaited(_startQrFlow(state)),
      onStartQqWindowSignIn: () => unawaited(_startQqWindowFlow(state)),
      onStartQqWechatQr: () =>
          unawaited(_startQrFlow(state, initialMethod: 'wechat')),
      onRecheckQrLogin: () => unawaited(_recheckQrLogin(state)),
      onLogin: () => unawaited(_login(state)),
      onCancelLogin: () => widget.controller.cancelLogin(platform),
      onLogout: () => unawaited(_logout(state)),
      onConnectPlayer: () => unawaited(_connectPlayer(state)),
      onOpenPlayerApp: _openingPlayerApp
          ? null
          : () => unawaited(_openPlayerApp(platform)),
      onPlayerAction: (action) => unawaited(
        _runAction(() => widget.controller.controlPlayer(platform, action)),
      ),
      onRequestMediaAccess: () => unawaited(_requestMediaAccess()),
      onRefreshMediaAccess: () =>
          unawaited(_refreshMediaAccess(announceIfGranted: true)),
      onOpenWebsite: () => unawaited(_openWebsite(state)),
      onToggleWebFallback: () =>
          setState(() => session.showWebFallback = !session.showWebFallback),
      onNavigateWebLogin: () => unawaited(
        _navigateWebsite(
          state,
          'login',
          actionKind: AccountWebActionKind.login,
        ),
      ),
      onNavigateWebLibrary: () => unawaited(
        _navigateWebsite(
          state,
          'library',
          actionKind: AccountWebActionKind.library,
        ),
      ),
      onSyncWebsite: () => unawaited(_syncWebsite(state)),
      onSelectWebPlaylist: (item) => platform == AccountPlatform.qq && qqAuto
          ? widget.onLibrary(AccountPlatform.qq, true)
          : unawaited(
              _navigateWebsite(
                state,
                item.id,
                actionKind: AccountWebActionKind.playlist,
                targetName: item.name,
                targetId: item.id,
              ),
            ),
      onSelectWebTrack: (item) => platform == AccountPlatform.qq && qqAuto
          ? widget.onLibrary(AccountPlatform.qq, true)
          : unawaited(
              _navigateWebsite(
                state,
                item.id,
                actionKind: AccountWebActionKind.track,
                targetName: item.name,
                targetId: item.id,
              ),
            ),
      onOpenSodaClient: () => unawaited(_openSodaClient(state)),
      onToggleHosts: () =>
          setState(() => session.showHosts = !session.showHosts),
      onToggleSpotifyConfig: () => setState(
        () => session.showSpotifyConfig = !session.showSpotifyConfig,
      ),
      onSaveSpotifyClientId: _saveSpotifyClientId,
      onSaveAndConnectSpotify: _saveAndConnectSpotify,
      onClearSpotifyClientId: _clearSpotifyClientId,
      onOpenSpotifyDashboard: () =>
          unawaited(_runAction(widget.controller.openSpotifyDashboard)),
      onOpenSpotifyAccessSettings: () =>
          _runAction(widget.controller.openSpotifyAccessSettings),
      onReadSpotifyProfile: () => unawaited(
        _runAction(
          () async => await widget.controller.readSpotifyProfile(),
          successMessage: tr(
            context,
            '已更新 Spotify 账号资料。',
            'Spotify profile updated.',
          ),
        ),
      ),
      onRefreshDevices: () => unawaited(_loadDevices(platform)),
      onSelectDevice: (id) => setState(() => session.selectedDeviceId = id),
      onToggleConnectLibrary: () => unawaited(_toggleConnectLibrary(state)),
      onRefreshPlaylists: () =>
          unawaited(_loadPlaylists(platform, reset: true)),
      onLoadMorePlaylists: () =>
          unawaited(_loadPlaylists(platform, reset: false)),
      onSelectPlaylist: (item) => unawaited(_selectPlaylist(platform, item)),
      onRetryTracks: () {
        final selected = session.selectedPlaylist;
        if (selected != null) {
          unawaited(_loadTracks(platform, selected.id, reset: true));
        }
      },
      onLoadMoreTracks: () {
        final selected = session.selectedPlaylist;
        if (selected != null) {
          unawaited(_loadTracks(platform, selected.id, reset: false));
        }
      },
      onPlayTrack: (track) => unawaited(_playConnectTrack(platform, track)),
      onPause: () => unawaited(_pausePlatform(platform)),
      onResume: () => unawaited(_resumePlatform(platform)),
    );
  }

  Widget _buildOverview(BuildContext context, List<AccountState> states) {
    final t = context.neon;
    final connectedStates = [
      for (final s in states)
        if ((s.installed && s.enabled && s.authorized) ||
            _signedInWebSnapshot(s) != null)
          s,
    ];
    final otherStates = [
      for (final s in states)
        if (!connectedStates.contains(s) && _hasQr(s.platform)) s,
      for (final s in states)
        if (!connectedStates.contains(s) && !_hasQr(s.platform)) s,
    ];
    final issues = widget.controller.connectionIssues;
    final cloudArtEnabled = CloudArtPreference.enabledOf(context);

    Widget buildPlatformList(
      List<AccountState> list, {
      required Key cardKey,
      int staggerOffset = 0,
    }) => MobileGroupCard(
      key: cardKey,
      child: Column(
        children: [
          for (final (index, state) in list.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                thickness: 0.8,
                color: t.hairline,
                indent: 64,
                endIndent: 14,
              ),
            NeonStagger(
              index: staggerOffset + index,
              child: _buildDirectoryRow(context, state),
            ),
          ],
        ],
      ),
    );

    return Column(
      key: const ValueKey('mobile-accounts-overview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Connection issues recovery strip
        if (issues.isNotEmpty) ...[
          for (final entry in issues.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: MobileInfoCallout(
                key: ValueKey('mobile-issue-${entry.key.name}'),
                icon: Icons.sync_problem_rounded,
                tone: MobileTone.warning,
                title: localizedPlatformName(context, entry.key),
                text: entry.value == AccountErrorCode.unauthorized
                    ? tr(context, '登录已失效，请重新扫码。', 'Session expired. Sign in again.')
                    : tr(context, '未能恢复会话，可重试。', 'Could not restore session.'),
                trailing: TextButton(
                  onPressed: () {
                    final s = widget.controller.state(entry.key);
                    if (entry.value == AccountErrorCode.unauthorized) {
                      unawaited(_startQrFlow(s));
                    } else {
                      unawaited(_recheckQrLogin(s));
                    }
                  },
                  child: Text(
                    entry.value == AccountErrorCode.unauthorized
                        ? tr(context, '重新登录', 'Sign in')
                        : tr(context, '重试', 'Retry'),
                  ),
                ),
              ),
            ),
        ],

        // Unified platform directory (no duplicate active + all lists)
        if (connectedStates.isNotEmpty) ...[
          MobileSectionHeader(title: tr(context, '已连接', 'Connected')),
          const SizedBox(height: 8),
          buildPlatformList(
            connectedStates,
            cardKey: const ValueKey('mobile-active-sessions-card'),
          ),
          if (otherStates.isNotEmpty) ...[
            const SizedBox(height: 16),
            MobileSectionHeader(title: tr(context, '更多平台', 'More services')),
            const SizedBox(height: 8),
            buildPlatformList(
              otherStates,
              cardKey: const ValueKey('mobile-platform-directory'),
              staggerOffset: connectedStates.length,
            ),
          ],
        ] else
          buildPlatformList(
            otherStates,
            cardKey: const ValueKey('mobile-platform-directory'),
          ),

        // On-demand preferences & permissions disclosure
        const SizedBox(height: 16),
        MobileGroupCard(
          key: const ValueKey('mobile-account-preferences'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MobileFocusablePress(
                key: const ValueKey('mobile-account-preferences-toggle'),
                onTap: () =>
                    setState(() => _showAccountPrefs = !_showAccountPrefs),
                semanticsLabel: tr(
                  context,
                  '偏好与权限',
                  'Preferences & permissions',
                ),
                borderRadius: BorderRadius.zero,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.tune_rounded, size: 19, color: t.muted),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            tr(context, '偏好与权限', 'Preferences & permissions'),
                            style: NeonTypography.bodyLarge(t),
                          ),
                        ),
                        Icon(
                          _showAccountPrefs
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                          color: t.subtle,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              NeonAnimatedSize(
                child: !_showAccountPrefs
                    ? const SizedBox.shrink()
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Divider(height: 1, thickness: 0.8, color: t.hairline),
                          MobileFocusablePress(
                            key: const ValueKey('mobile-pref-media-access'),
                            onTap: () => unawaited(_requestMediaAccess()),
                            semanticsLabel: tr(
                              context,
                              '本机媒体读取权限',
                              'Local media access permission',
                            ),
                            borderRadius: BorderRadius.zero,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.notifications_active_outlined,
                                    size: 19,
                                    color: _mediaAccess == true
                                        ? t.success
                                        : _mediaAccess == false
                                        ? t.warning
                                        : t.muted,
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Text(
                                      tr(
                                        context,
                                        '本机媒体读取权限',
                                        'Local media access',
                                      ),
                                      style: NeonTypography.bodyLarge(t)
                                          .copyWith(fontSize: 14.2),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  MobileTonePill(
                                    key: const ValueKey(
                                      'mobile-pref-media-access-pill',
                                    ),
                                    label: switch (_mediaAccess) {
                                      true => tr(context, '已授予', 'Granted'),
                                      false => tr(context, '去授权', 'Grant'),
                                      null => tr(context, '系统设置', 'Settings'),
                                    },
                                    tone: switch (_mediaAccess) {
                                      true => MobileTone.success,
                                      false => MobileTone.warning,
                                      null => MobileTone.neutral,
                                    },
                                    compact: true,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Divider(
                            height: 1,
                            thickness: 0.8,
                            indent: 44,
                            color: t.hairline,
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.autorenew_rounded,
                                  size: 19,
                                  color: t.accentInk,
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Text(
                                    tr(
                                      context,
                                      '返回时自动检查二维码',
                                      'Auto-check QR on return',
                                    ),
                                    style: NeonTypography.bodyLarge(t)
                                        .copyWith(fontSize: 14.2),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Semantics(
                                  label: tr(
                                    context,
                                    '返回应用自动检查当前二维码',
                                    'Auto-check current QR on return',
                                  ),
                                  toggled: _autoCheckQrOnResume,
                                  child: Switch(
                                    key: const ValueKey(
                                      'mobile-pref-auto-resume-switch',
                                    ),
                                    value: _autoCheckQrOnResume,
                                    onChanged: (value) => setState(
                                      () => _autoCheckQrOnResume = value,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Divider(
                            height: 1,
                            thickness: 0.8,
                            indent: 44,
                            color: t.hairline,
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.image_outlined,
                                  size: 19,
                                  color: t.muted,
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Text(
                                    tr(
                                      context,
                                      '平台封面缩略图',
                                      'Cloud cover artwork',
                                    ),
                                    style: NeonTypography.bodyLarge(t)
                                        .copyWith(fontSize: 14.2),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                MobileTonePill(
                                  label: cloudArtEnabled
                                      ? tr(context, '匿名开启', 'Anonymous')
                                      : tr(context, '已关闭', 'Off'),
                                  tone: cloudArtEnabled
                                      ? MobileTone.accent
                                      : MobileTone.neutral,
                                  compact: true,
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
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            tr(
              context,
              '按需启用，凭据仅存于${mobileCredentialStoreLabel(context)}。',
              'Opt-in only. Credentials stay in ${mobileCredentialStoreLabel(context)}.',
            ),
            style: NeonTypography.bodySmall(t)
                .copyWith(fontSize: 12, color: t.subtle),
          ),
        ),
      ],
    );
  }

  Widget _buildDirectoryRow(BuildContext context, AccountState s) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final platform = s.platform;
    final title = localizedPlatformName(context, platform);
    final web = _signedInWebSnapshot(s);
    final qr = _hasQr(platform);
    final scanning = _isQrFlowActive(platform);
    final signedIn = (s.installed && s.enabled && s.authorized) || web != null;
    final qrRetry =
        qr &&
        s.installed &&
        s.enabled &&
        s.authorization == AccountAuthorization.unavailable;
    final busy = s.busy || scanning;
    final name = (s.authorized ? s.profile?.name : web?.name)?.trim() ?? '';
    final isApple = platform == AccountPlatform.apple;
    final isSpotify = platform == AccountPlatform.spotify;
    final canOpenLib =
        web != null ||
        (s.installed &&
            s.enabled &&
            s.authorized &&
            (!s.desktop ||
                (isApple &&
                    widget.controller.playerStatus(platform)?.hasLibrary ==
                        true)) &&
            s.capabilities.canReadPlaylists);

    final String status;
    String? actionLabel;
    VoidCallback? actionTap;

    if (busy) {
      status = scanning
          ? tr(context, '等待扫码…', 'Waiting…')
          : tr(context, '处理中…', 'Working…');
    } else if (s.installed && !s.enabled) {
      status = tr(context, '已停用', 'Disabled');
      actionLabel = tr(context, '启用', 'Enable');
      actionTap = () => unawaited(_toggleEnabled(s, true));
    } else if (signedIn) {
      if (s.desktop) {
        status = tr(context, '本机联动', 'Local player');
      } else if (name.isNotEmpty) {
        status = s.authorized
            ? name
            : tr(context, '$name · 网页', '$name · Web');
      } else {
        status = s.authorized
            ? tr(context, '已登录', 'Signed in')
            : tr(context, '网页会话', 'Web session');
      }
      if (canOpenLib) {
        actionLabel = tr(context, '曲库', 'Library');
        actionTap = () => widget.onLibrary(platform, !s.authorized);
      }
    } else if (qrRetry) {
      status = tr(context, '需重新验证', 'Restore needed');
      actionLabel = tr(context, '恢复', 'Retry');
      actionTap = () => unawaited(_recheckQrLogin(s));
    } else if (qr) {
      status = platform == AccountPlatform.soda
          ? tr(context, '抖音扫码', 'Douyin QR')
          : tr(context, '未连接', 'Not connected');
      actionLabel = tr(context, '扫码', 'Scan');
      actionTap = () => unawaited(_startQrFlow(s));
    } else if (isApple) {
      status = tr(context, '未连接', 'Not connected');
      actionLabel = tr(context, '设置', 'Set up');
      actionTap = () => _openDetail(platform);
    } else if (isSpotify) {
      status = tr(context, '未连接', 'Not connected');
      actionLabel = tr(context, '连接', 'Connect');
      actionTap = () => _openDetail(platform);
    } else {
      status = tr(context, '未连接', 'Not connected');
      actionLabel = tr(context, '设置', 'Set up');
      actionTap = () => _openDetail(platform);
    }

    final compactAction = metrics.isCompact || metrics.isLargeText;

    return MobileFocusablePress(
      key: ValueKey('mobile-platform-row-${platform.name}'),
      onTap: () => _openDetail(platform),
      semanticsLabel: '$title · $status',
      borderRadius: BorderRadius.zero,
      pressedScale: 0.99,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 62),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(
            children: [
              AccountPlatformIcon(platform: platform, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodyLarge(t),
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodySmall(t).copyWith(
                        color: signedIn
                            ? (web != null && !s.authorized
                                  ? t.accentSecondary
                                  : t.accentInk)
                            : t.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (actionLabel != null && !compactAction) ...[
                const SizedBox(width: 8),
                if (signedIn && canOpenLib)
                  FilledButton.tonal(
                    key: ValueKey('mobile-row-action-${platform.name}'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(56, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: busy ? null : actionTap,
                    child: Text(actionLabel),
                  )
                else
                  OutlinedButton(
                    key: ValueKey('mobile-row-action-${platform.name}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(56, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: busy ? null : actionTap,
                    child: Text(actionLabel),
                  ),
              ],
              IconButton(
                key: ValueKey('mobile-row-manage-${platform.name}'),
                tooltip: tr(context, '管理 $title', 'Manage $title'),
                onPressed: () => _openDetail(platform),
                icon: Icon(
                  Icons.chevron_right_rounded,
                  color: t.subtle,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _MobileAccountNotice {
  const _MobileAccountNotice({
    required this.text,
    required this.tone,
    this.detail,
    this.platform,
    this.isSuccess = false,
    this.web = false,
  });

  final String text;
  final String? detail;
  final MobileTone tone;
  final AccountPlatform? platform;
  final bool isSuccess;
  final bool web;
}

class _NoticeBannerCard extends StatelessWidget {
  const _NoticeBannerCard({
    required this.notice,
    required this.onDismiss,
    this.onOpenLibrary,
  });

  final _MobileAccountNotice notice;
  final VoidCallback onDismiss;
  final VoidCallback? onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final (bg, fg, border) = resolveMobileTone(t, notice.tone);
    final icon = switch (notice.tone) {
      MobileTone.success => Icons.check_circle_rounded,
      MobileTone.warning => Icons.warning_amber_rounded,
      MobileTone.danger => Icons.error_outline_rounded,
      MobileTone.secondary => Icons.language_rounded,
      _ => Icons.info_outline_rounded,
    };

    return Container(
      key: ValueKey(
        notice.isSuccess && notice.platform != null
            ? 'mobile-success-banner-${notice.platform!.name}'
            : 'mobile-notice-banner',
      ),
      padding: const EdgeInsets.fromLTRB(13, 11, 8, 11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: NeonRadius.card,
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(icon, size: 18, color: fg),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      notice.text,
                      style: NeonTypography.labelLarge(t)
                          .copyWith(fontSize: 13.8, color: t.ink),
                    ),
                    if (notice.detail != null && notice.detail!.isNotEmpty) ...[
                      const SizedBox(height: 2.5),
                      Text(
                        notice.detail!,
                        style: NeonTypography.bodySmall(t)
                            .copyWith(color: t.muted, height: 1.42),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('mobile-notice-dismiss'),
                tooltip: tr(context, '关闭提示', 'Dismiss'),
                visualDensity: VisualDensity.compact,
                onPressed: onDismiss,
                icon: Icon(Icons.close_rounded, size: 18, color: t.muted),
              ),
            ],
          ),
          if (onOpenLibrary != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: ValueKey(
                  'mobile-notice-open-library-${notice.platform!.name}',
                ),
                onPressed: onOpenLibrary,
                icon: const Icon(Icons.library_music_rounded, size: 16.5),
                label: Text(tr(context, '前往曲库查看', 'Open library')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
