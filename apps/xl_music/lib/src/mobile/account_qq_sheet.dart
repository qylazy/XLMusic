import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../account_ui.dart';
import '../accounts.dart' hide AccountPage;
import '../app_language.dart';
import '../design.dart';
import '../qq_signin_dialog.dart' show QqSignInDialogOutcome;
import 'account_mobile_channel.dart';
import 'neon_motion.dart';
import 'neon_sheets.dart';
import 'neon_tokens.dart';

enum _MobileQqPhase {
  waiting,
  succeeded,
  closed,
  timeout,
  profileTimeout,
  cancelled,
  failed,
}

/// First-time mobile consent bottom sheet for QQ Music official sign-in.
Future<AccountQrConsentChoice> showMobileQqConsentSheet(
  BuildContext context,
  AccountState state,
) async {
  final hosts = effectiveAccountHosts(state);
  final platformName = localizedPlatformName(context, state.platform);

  final choice = await showNeonSheet<AccountQrConsentChoice>(
    context,
    maxHeightFraction: 0.90,
    builder: (sheetContext) {
      final t = sheetContext.neon;
      final pad = sheetContext.neonMetrics.pagePadding;
      final stackButtons =
          sheetContext.neonMetrics.isCompact ||
          sheetContext.neonMetrics.isLargeText;

      return CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(sheetContext).pop(AccountQrConsentChoice.cancel),
        },
        child: Focus(
          autofocus: true,
          child: Column(
            key: const ValueKey('mobile-qq-consent-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NeonSheetHeader(
                leading: const AccountPlatformIcon(
                  platform: AccountPlatform.qq,
                  size: 36,
                ),
                title: tr(
                  sheetContext,
                  '启用「$platformName」并打开官方 QQ 登录？',
                  'Enable $platformName & open official QQ sign-in?',
                ),
                subtitle: tr(
                  sheetContext,
                  '官方隔离网页会话',
                  'Isolated web session',
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(pad, 12, pad, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MobileGroupCard(
                        backgroundColor: t.surfaceMuted,
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [
                            _QqConsentLine(
                              text: tr(
                                sheetContext,
                                '同机可点「临时允许截屏」，截屏后点「打开 QQ」，用扫一扫从相册识别。确认登录后切回，若仍显示二维码，点右上角「已确认」。',
                                'Scan with QQ on another device, or tap “Allow capture”, take a screenshot, then tap “Open QQ” and scan from your gallery. Approve in QQ and return. If the code remains, tap “Check”.',
                              ),
                            ),
                            _QqConsentLine(
                              text: tr(
                                sheetContext,
                                '核验本人资料后自动读取喜欢、歌单与日推，按账号权限点播。',
                                'After profile check, automatically loads favorites, playlists, daily picks, and eligible playback.',
                              ),
                            ),
                            _QqConsentLine(
                              text: tr(
                                sheetContext,
                                '仅建立独立网页会话，不采集 Cookie 或密码；封面默认匿名加载。',
                                'Isolated web session only — no cookie or password collection. Artwork loads anonymously.',
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hosts.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        MobileSectionHeader(
                          title: tr(
                            sheetContext,
                            '允许访问的官方域名（${hosts.length}）',
                            'Allowed official domains (${hosts.length})',
                          ),
                        ),
                        const SizedBox(height: 8),
                        MobileHostDisclosureList(state: state),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 12, pad, 16),
                child: stackButtons
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: [
                          FilledButton.icon(
                            key: const ValueKey('mobile-qq-consent-confirm'),
                            onPressed: () {
                              NeonHaptics.trigger(NeonHapticKind.light);
                              Navigator.of(sheetContext).pop(
                                AccountQrConsentChoice.installEnableAndScan,
                              );
                            },
                            icon: const Icon(
                              Icons.open_in_browser_rounded,
                              size: 18,
                            ),
                            label: Text(
                              tr(
                                sheetContext,
                                '同意并打开官方 QQ 登录',
                                'Agree & open QQ sign-in',
                              ),
                            ),
                          ),
                          Row(
                            spacing: 8,
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => Navigator.of(sheetContext)
                                      .pop(AccountQrConsentChoice.installOnly),
                                  child: Text(
                                    tr(sheetContext, '仅安装', 'Install only'),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: TextButton(
                                  onPressed: () =>
                                      Navigator.of(sheetContext)
                                          .pop(AccountQrConsentChoice.cancel),
                                  child: Text(tr(sheetContext, '取消', 'Cancel')),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Row(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: () =>
                                Navigator.of(sheetContext)
                                    .pop(AccountQrConsentChoice.cancel),
                            child: Text(tr(sheetContext, '取消', 'Cancel')),
                          ),
                          OutlinedButton(
                            onPressed: () =>
                                Navigator.of(sheetContext)
                                    .pop(AccountQrConsentChoice.installOnly),
                            child: Text(
                              tr(sheetContext, '仅安装', 'Install only'),
                            ),
                          ),
                          Expanded(
                            child: FilledButton.icon(
                              key: const ValueKey('mobile-qq-consent-confirm'),
                              onPressed: () {
                                NeonHaptics.trigger(NeonHapticKind.light);
                                Navigator.of(sheetContext).pop(
                                  AccountQrConsentChoice.installEnableAndScan,
                                );
                              },
                              icon: const Icon(
                                Icons.open_in_browser_rounded,
                                size: 17,
                              ),
                              label: Text(
                                tr(
                                  sheetContext,
                                  '同意并打开 QQ 登录',
                                  'Agree & open QQ',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
  return choice ?? AccountQrConsentChoice.cancel;
}

class _QqConsentLine extends StatelessWidget {
  const _QqConsentLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1.5),
          child: Icon(
            Icons.check_circle_outline_rounded,
            size: 15.5,
            color: t.accentInk,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: NeonTypography.bodySmall(t)
                .copyWith(color: t.ink, height: 1.44),
          ),
        ),
      ],
    );
  }
}

/// Opens the mobile official QQ sign-in coordinator bottom sheet backed by
/// [AccountController.signInQqWindow] and [AccountController.cancelQqWindow].
///
/// Guarantees cancellation on dismiss, back navigation, Esc, or dispose.
Future<QqSignInDialogOutcome> showMobileQqSignInSheet(
  BuildContext context, {
  required AccountController controller,
  MobileAccountBridge bridge = const MobileAccountBridge(),
  bool allowWechatFallback = true,
  bool allowDirectQrFallback = true,
}) async {
  final result = await showNeonSheet<QqSignInDialogOutcome>(
    context,
    maxHeightFraction: 0.90,
    builder: (sheetContext) => MobileQqSignInSheet(
      controller: controller,
      bridge: bridge,
      allowWechatFallback: allowWechatFallback,
      allowDirectQrFallback: allowDirectQrFallback,
    ),
  );
  return result ?? QqSignInDialogOutcome.cancelled;
}

class MobileQqSignInSheet extends StatefulWidget {
  const MobileQqSignInSheet({
    required this.controller,
    this.bridge = const MobileAccountBridge(),
    this.allowWechatFallback = true,
    this.allowDirectQrFallback = true,
    super.key,
  });

  final AccountController controller;
  final MobileAccountBridge bridge;
  final bool allowWechatFallback;
  final bool allowDirectQrFallback;

  @override
  State<MobileQqSignInSheet> createState() => _MobileQqSignInSheetState();
}

class _MobileQqSignInSheetState extends State<MobileQqSignInSheet> {
  _MobileQqPhase _phase = _MobileQqPhase.waiting;
  int _attempt = 0;
  bool _completed = false;
  bool _pendingSuccessPop = false;
  bool _dismissed = false;
  bool _ownsSession = false;
  bool _openingQqApp = false;
  bool _showTips = false;
  String? _openQqFeedback;
  String? _errorDetail;
  ModalRoute<dynamic>? _sheetRoute;
  Animation<double>? _secondaryAnimation;

  @override
  void initState() {
    super.initState();
    unawaited(widget.bridge.setQrScreen(true));
    Future<void>.microtask(() {
      if (mounted && !_dismissed) {
        unawaited(_startSignIn());
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(route, _sheetRoute)) {
      _detachRouteListener();
      _sheetRoute = route;
      final secondary = route?.secondaryAnimation;
      if (secondary != null) {
        _secondaryAnimation = secondary;
        secondary.addStatusListener(_onSecondaryAnimationStatus);
      }
    }
    if (_pendingSuccessPop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pendingSuccessPop) _tryCompletePop();
      });
    }
  }

  @override
  void dispose() {
    unawaited(widget.bridge.setQrScreen(false));
    _detachRouteListener();
    if (!_dismissed && !_completed && _ownsSession) {
      _ownsSession = false;
      widget.controller.cancelQqWindow();
    }
    super.dispose();
  }

  void _detachRouteListener() {
    _secondaryAnimation?.removeStatusListener(_onSecondaryAnimationStatus);
    _secondaryAnimation = null;
  }

  void _onSecondaryAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted && _pendingSuccessPop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pendingSuccessPop) _tryCompletePop();
      });
    }
  }

  void _invalidateOnExit() {
    if (_dismissed) return;
    _dismissed = true;
    _pendingSuccessPop = false;
    _attempt++;
    _detachRouteListener();
    if (!_completed && _ownsSession) {
      _ownsSession = false;
      widget.controller.cancelQqWindow();
    }
  }

  void _tryCompletePop() {
    if (!mounted || _dismissed) return;
    final route = _sheetRoute ?? ModalRoute.of(context);
    if (route != null && !route.isActive) {
      _dismissed = true;
      _pendingSuccessPop = false;
      _detachRouteListener();
      return;
    }
    if (route != null && !route.isCurrent) {
      if (!_pendingSuccessPop) setState(() => _pendingSuccessPop = true);
      return;
    }
    _dismissed = true;
    _pendingSuccessPop = false;
    _detachRouteListener();
    Navigator.of(context).pop(QqSignInDialogOutcome.signedIn);
  }

  Future<void> _startSignIn({bool cancelExisting = false}) async {
    if (_dismissed) return;
    final attempt = ++_attempt;
    if (cancelExisting && _ownsSession) {
      widget.controller.cancelQqWindow();
    }
    _ownsSession = true;
    setState(() {
      _phase = _MobileQqPhase.waiting;
      _completed = false;
      _pendingSuccessPop = false;
      _errorDetail = null;
      _openQqFeedback = null;
    });

    try {
      await widget.controller.signInQqWindow();
      if (!mounted || _dismissed || _attempt != attempt) return;
      final snapshot = widget.controller.webSnapshot(AccountPlatform.qq);
      if (snapshot != null && snapshot.state == 'signedIn') {
        _completed = true;
        _ownsSession = false;
        setState(() => _phase = _MobileQqPhase.succeeded);
        NeonHaptics.trigger(NeonHapticKind.light);
        _tryCompletePop();
        return;
      }
      _ownsSession = false;
      setState(() {
        _phase = _MobileQqPhase.failed;
        _errorDetail = tr(
          context,
          '官方页面未返回已确认的 QQ 音乐本人曲库状态，请重试。',
          'Could not confirm your QQ Music library. Try again.',
        );
      });
    } on AccountException catch (error) {
      if (!mounted || _dismissed || _attempt != attempt) return;
      _ownsSession = false;
      setState(() {
        switch (error.code) {
          case AccountErrorCode.webClosed:
            _phase = _MobileQqPhase.closed;
            final cleaned = sanitizeMobileAccountMessage(
              error.message,
              fallback: tr(
                context,
                '官方 QQ 登录页已关闭，本次等待已停止。',
                'QQ sign-in page closed. Stopped waiting.',
              ),
            );
            _errorDetail = cleaned != null && !cleaned.contains('同步')
                ? cleaned
                : tr(
                    context,
                    '官方 QQ 登录页已关闭，本次等待已停止。',
                    'QQ sign-in page closed. Stopped waiting.',
                  );
          case AccountErrorCode.timeout:
            final detail =
                sanitizeMobileAccountMessage(
                  error.message,
                  fallback: tr(
                    context,
                    '等待官方页面响应超时，请重试。',
                    'Official QQ sign-in timed out. Try again.',
                  ),
                ) ??
                tr(context, '等待官方页面响应超时，请重试。', 'Timed out. Try again.');
            _phase = detail.contains('已返回 QQ 音乐') || detail.contains('本人资料')
                ? _MobileQqPhase.profileTimeout
                : _MobileQqPhase.timeout;
            _errorDetail = detail;
          case AccountErrorCode.cancelled:
            _phase = _MobileQqPhase.cancelled;
            _errorDetail =
                sanitizeMobileAccountMessage(
                  error.message,
                  fallback: tr(
                    context,
                    '本次官方 QQ 登录已取消。',
                    'QQ sign-in canceled.',
                  ),
                ) ??
                tr(context, '本次官方 QQ 登录已取消。', 'QQ sign-in canceled.');
          default:
            _phase = _MobileQqPhase.failed;
            _errorDetail =
                sanitizeMobileAccountMessage(
                  error.message,
                  fallback: tr(
                    context,
                    '官方 QQ 登录未完成，请重试。',
                    'QQ sign-in incomplete. Try again.',
                  ),
                ) ??
                tr(
                  context,
                  '官方 QQ 登录未完成，请重试。',
                  'QQ sign-in incomplete. Try again.',
                );
        }
      });
    } catch (_) {
      if (!mounted || _dismissed || _attempt != attempt) return;
      _ownsSession = false;
      setState(() {
        _phase = _MobileQqPhase.failed;
        _errorDetail = tr(
          context,
          '官方 QQ 登录出现异常，请重试。',
          'QQ sign-in failed. Try again.',
        );
      });
    }
  }

  Future<void> _openQqApp() async {
    if (_openingQqApp || _dismissed || _completed) return;
    final attempt = _attempt;
    setState(() {
      _openingQqApp = true;
      _openQqFeedback = null;
    });
    final ok = await widget.bridge.openAuthApp(AccountPlatform.qq, 'qq');
    if (!mounted || _dismissed || _attempt != attempt) return;
    setState(() {
      _openingQqApp = false;
      _openQqFeedback = ok
          ? tr(
              context,
              '已尝试切到手机 QQ；确认授权后请切回 XLMusic 等待自动核验。',
              'Opened QQ. Return to XLMusic after approving.',
            )
          : tr(
              context,
              '未能自动打开手机 QQ，请确认已安装手机 QQ，或在官方登录页内继续。',
              'Could not open QQ. Continue in the official page or open QQ manually.',
            );
    });
  }

  void _exitWith(QqSignInDialogOutcome outcome) {
    if (_completed && outcome == QqSignInDialogOutcome.cancelled) {
      _tryCompletePop();
      return;
    }
    if (_dismissed) return;
    _invalidateOnExit();
    if (!mounted) return;
    final route = _sheetRoute ?? ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final tint = AccountPlatformMeta.of(AccountPlatform.qq)
        .tint(context.palette);
    final methods = widget.controller.qrMethods(AccountPlatform.qq);
    final showWechat =
        widget.allowWechatFallback && methods.containsKey('wechat');
    final showDirect = widget.allowDirectQrFallback && methods.isNotEmpty;
    final copy = _describeMobileQqPhase(context, _phase, _errorDetail);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _invalidateOnExit();
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _exitWith(QqSignInDialogOutcome.cancelled),
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            key: const ValueKey('mobile-qq-signin-sheet'),
            children: [
              Positioned.fill(
                child: NeonAmbientBackdrop(
                  primary: tint,
                  secondary: t.accentSecondary,
                  intensity: t.isDark ? 0.14 : 0.08,
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NeonSheetHeader(
                    leading: const AccountPlatformIcon(
                      platform: AccountPlatform.qq,
                      size: 36,
                    ),
                    title: tr(context, '手机 QQ 官方登录', 'Official QQ sign-in'),
                    trailing: IconButton(
                      key: const ValueKey('mobile-qq-signin-close'),
                      tooltip: _completed
                          ? tr(context, '完成', 'Done')
                          : tr(context, '取消并关闭', 'Cancel & close'),
                      onPressed: () => _completed
                          ? _tryCompletePop()
                          : _exitWith(QqSignInDialogOutcome.cancelled),
                      icon: Icon(Icons.close_rounded, color: t.muted),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(pad, 12, pad, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          MobileGroupCard(
                            backgroundColor: resolveMobileTone(t, copy.tone).$1,
                            borderColor: resolveMobileTone(t, copy.tone).$3,
                            padding: const EdgeInsets.all(13),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                MobileTonePill(
                                  key: const ValueKey(
                                    'mobile-qq-signin-status-pill',
                                  ),
                                  label: copy.badgeLabel,
                                  tone: copy.tone,
                                  icon: copy.icon,
                                  compact: true,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  copy.headline,
                                  style: NeonTypography.titleMedium(t)
                                      .copyWith(fontSize: 15.5),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  copy.subtitle,
                                  style: NeonTypography.bodySmall(
                                    t,
                                  ).copyWith(color: t.ink, height: 1.42),
                                ),
                              ],
                            ),
                          ),
                          if (_openQqFeedback case final note?) ...[
                            const SizedBox(height: 10),
                            MobileInfoCallout(
                              icon: Icons.open_in_new_rounded,
                              tone: MobileTone.accent,
                              text: note,
                            ),
                          ],
                          const SizedBox(height: 12),
                          if (_phase == _MobileQqPhase.waiting) ...[
                            FilledButton.tonalIcon(
                              key: const ValueKey('mobile-qq-open-app'),
                              onPressed: _openingQqApp ? null : _openQqApp,
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 17,
                              ),
                              label: Text(
                                _openingQqApp
                                    ? tr(context, '正在打开手机 QQ…', 'Opening QQ…')
                                    : tr(
                                        context,
                                        '打开手机 QQ',
                                        'Open QQ',
                                      ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              key: const ValueKey('mobile-qq-signin-reopen'),
                              onPressed: () =>
                                  unawaited(_startSignIn(cancelExisting: true)),
                              icon: const Icon(Icons.refresh_rounded, size: 17),
                              label: Text(
                                tr(context, '重新发起登录', 'Restart sign-in'),
                              ),
                            ),
                          ] else if (_phase == _MobileQqPhase.succeeded) ...[
                            FilledButton.icon(
                              key: const ValueKey('mobile-qq-signin-done'),
                              onPressed: _tryCompletePop,
                              icon: const Icon(Icons.check_rounded, size: 18),
                              label: Text(tr(context, '完成', 'Done')),
                            ),
                          ] else ...[
                            FilledButton.icon(
                              key: const ValueKey('mobile-qq-signin-retry'),
                              onPressed: () => unawaited(_startSignIn()),
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: Text(switch (_phase) {
                                _MobileQqPhase.closed ||
                                _MobileQqPhase.cancelled => tr(
                                  context,
                                  '重新打开官方 QQ 登录',
                                  'Reopen QQ sign-in',
                                ),
                                _MobileQqPhase.timeout => tr(
                                  context,
                                  '重新登录',
                                  'Sign in again',
                                ),
                                _MobileQqPhase.profileTimeout => tr(
                                  context,
                                  '重新打开官方页面',
                                  'Reopen official page',
                                ),
                                _ => tr(context, '重试', 'Retry'),
                              }),
                            ),
                          ],
                          if (_phase != _MobileQqPhase.succeeded) ...[
                            if (showWechat || showDirect) ...[
                              const SizedBox(height: 8),
                              Builder(
                                builder: (context) {
                                  final stackFallbacks =
                                      context.neonMetrics.isCompact &&
                                      context.neonMetrics.isLargeText;
                                  final buttons = [
                                    if (showWechat)
                                      OutlinedButton.icon(
                                        key: const ValueKey(
                                          'mobile-qq-signin-switch-wechat',
                                        ),
                                        onPressed: () => _exitWith(
                                          QqSignInDialogOutcome
                                              .switchToWechatQr,
                                        ),
                                        icon: const Icon(
                                          Icons.qr_code_2_rounded,
                                          size: 16.5,
                                        ),
                                        label: Text(
                                          tr(context, '微信扫码', 'WeChat QR'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    if (showDirect)
                                      OutlinedButton.icon(
                                        key: const ValueKey(
                                          'mobile-qq-signin-switch-direct',
                                        ),
                                        onPressed: () => _exitWith(
                                          QqSignInDialogOutcome
                                              .switchToDirectQqQr,
                                        ),
                                        icon: const Icon(
                                          Icons.qr_code_scanner_rounded,
                                          size: 16.5,
                                        ),
                                        label: Text(
                                          tr(context, '应用内扫码', 'In-app QR'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ];
                                  if (stackFallbacks || buttons.length == 1) {
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      spacing: 8,
                                      children: buttons,
                                    );
                                  }
                                  return Row(
                                    spacing: 8,
                                    children: [
                                      for (final btn in buttons)
                                        Expanded(child: btn),
                                    ],
                                  );
                                },
                              ),
                            ],
                            if (copy.tip != null) ...[
                              const SizedBox(height: 10),
                              MobileGroupCard(
                                backgroundColor: t.surfaceMuted,
                                radius: NeonRadius.md,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    MobileFocusablePress(
                                      key: const ValueKey(
                                        'mobile-qq-signin-tips-toggle',
                                      ),
                                      onTap: () => setState(
                                        () => _showTips = !_showTips,
                                      ),
                                      semanticsLabel:
                                          _phase == _MobileQqPhase.waiting
                                          ? tr(
                                              context,
                                              '同机截屏与「已确认」说明',
                                              'Same-phone capture & Check guide',
                                            )
                                          : tr(context, '查看帮助', 'Help'),
                                      borderRadius: BorderRadius.zero,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 10,
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.help_outline_rounded,
                                              size: 16,
                                              color: t.muted,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                _phase == _MobileQqPhase.waiting
                                                    ? tr(
                                                        context,
                                                        '同机截屏与「已确认」说明',
                                                        'Same-phone capture & Check guide',
                                                      )
                                                    : tr(
                                                        context,
                                                        '查看帮助',
                                                        'Help',
                                                      ),
                                                style: NeonTypography.bodySmall(
                                                  t,
                                                ).copyWith(color: t.ink),
                                              ),
                                            ),
                                            Icon(
                                              _showTips
                                                  ? Icons.expand_less_rounded
                                                  : Icons.expand_more_rounded,
                                              size: 18,
                                              color: t.subtle,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    NeonAnimatedSize(
                                      child: !_showTips
                                          ? const SizedBox.shrink()
                                          : Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    12,
                                                    0,
                                                    12,
                                                    11,
                                                  ),
                                              child: Text(
                                                copy.tip!,
                                                style: NeonTypography.bodySmall(
                                                  t,
                                                ).copyWith(height: 1.44),
                                              ),
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 6),
                            TextButton(
                              key: const ValueKey('mobile-qq-signin-cancel'),
                              onPressed: () =>
                                  _exitWith(QqSignInDialogOutcome.cancelled),
                              child: Text(
                                _phase == _MobileQqPhase.waiting
                                    ? tr(context, '取消登录', 'Cancel sign-in')
                                    : tr(context, '关闭', 'Close'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _QqPhaseCopy {
  const _QqPhaseCopy({
    required this.badgeLabel,
    required this.icon,
    required this.tone,
    required this.headline,
    required this.subtitle,
    this.tip,
  });

  final String badgeLabel;
  final IconData icon;
  final MobileTone tone;
  final String headline;
  final String subtitle;
  final String? tip;
}

_QqPhaseCopy _describeMobileQqPhase(
  BuildContext context,
  _MobileQqPhase phase,
  String? detail,
) => switch (phase) {
  _MobileQqPhase.waiting => _QqPhaseCopy(
    badgeLabel: tr(context, '等待确认', 'Waiting'),
    icon: Icons.open_in_browser_rounded,
    tone: MobileTone.secondary,
    headline: tr(
      context,
      '请在官方 QQ 互联页面完成登录',
      'Approve in official QQ Connect',
    ),
    subtitle: tr(
      context,
      '确认并核验资料后将自动加载曲库。',
      'Your library syncs automatically after approval.',
    ),
    tip: tr(
      context,
      '同机可点「临时允许截屏」，截屏后点「打开 QQ」从相册扫码；确认切回后若仍显示二维码，点右上角「已确认」。独立网页会话，不采集 Cookie 或密码。',
      'On this phone, tap “Allow capture”, take a screenshot, then tap “Open QQ” to scan from gallery. After approving, if the code remains, tap “Check” at the top right. No cookie or password collection.',
    ),
  ),
  _MobileQqPhase.succeeded => _QqPhaseCopy(
    badgeLabel: tr(context, 'QQ 音乐已连接 · 网页会话', 'QQ Music connected · Web'),
    icon: Icons.check_circle_rounded,
    tone: MobileTone.success,
    headline: tr(context, '登录成功，已自动读取曲库', 'Signed in and library synced'),
    subtitle: tr(context, '正在返回平台账号页…', 'Returning to accounts…'),
  ),
  _MobileQqPhase.closed => _QqPhaseCopy(
    badgeLabel: tr(context, '官方页面已关闭 · 未登录', 'Closed · Signed out'),
    icon: Icons.tab_unselected_rounded,
    tone: MobileTone.warning,
    headline: tr(context, '官方 QQ 登录页已关闭', 'QQ sign-in page closed'),
    subtitle:
        detail ??
        tr(
          context,
          '官方页面已关闭，本次等待已停止。',
          'Official sign-in closed. Waiting stopped.',
        ),
    tip: tr(
      context,
      '可重新打开官方登录页，或改用应用内保存二维码 / 微信扫码。',
      'Reopen official sign-in, or use in-app QR / WeChat QR.',
    ),
  ),
  _MobileQqPhase.timeout => _QqPhaseCopy(
    badgeLabel: tr(context, '等待超时 · 未登录', 'Timed out · Signed out'),
    icon: Icons.timer_off_rounded,
    tone: MobileTone.warning,
    headline: detail?.contains('手机 QQ') == true
        ? tr(context, '等待手机 QQ 确认超时', 'QQ confirmation timed out')
        : tr(context, '官方页面响应超时', 'Official page timed out'),
    subtitle:
        detail ??
        tr(
          context,
          '未在时限内完成登录，请重新发起。',
          'Sign-in did not finish in time. Try again.',
        ),
  ),
  _MobileQqPhase.profileTimeout => _qqProfileTimeoutCopy(context, detail),
  _MobileQqPhase.cancelled => _QqPhaseCopy(
    badgeLabel: tr(context, '已取消 · 未登录', 'Canceled · Signed out'),
    icon: Icons.cancel_outlined,
    tone: MobileTone.neutral,
    headline: tr(context, '官方 QQ 登录已取消', 'QQ sign-in canceled'),
    subtitle:
        detail ?? tr(context, '已停止等待，未建立会话。', 'Waiting stopped. No session.'),
  ),
  _MobileQqPhase.failed => _QqPhaseCopy(
    badgeLabel: tr(context, '登录未完成 · 未登录', 'Incomplete · Signed out'),
    icon: Icons.error_outline_rounded,
    tone: MobileTone.danger,
    headline: tr(context, '官方 QQ 登录未完成', 'QQ sign-in incomplete'),
    subtitle:
        detail ?? tr(context, '官方登录未能完成，请重试。', 'Could not complete sign-in.'),
  ),
};

_QqPhaseCopy _qqProfileTimeoutCopy(BuildContext context, String? detail) {
  final (headline, explanation) = switch (detail) {
    '已返回 QQ 音乐，官网会话已失效' => (
      tr(context, 'QQ 音乐登录已失效', 'QQ Music session expired'),
      tr(
        context,
        '请重新登录，并确认使用同一个 QQ 账号完成确认。',
        'Sign in again using the same QQ account.',
      ),
    ),
    '已返回 QQ 音乐，官网拒绝读取本人资料' => (
      tr(context, 'QQ 音乐未允许读取账号资料', 'Profile access denied'),
      tr(
        context,
        '请检查 QQ 音乐账号状态与授权设置，当前无法读取个人曲库。',
        'Check your QQ Music account permissions to access your library.',
      ),
    ),
    '已返回 QQ 音乐，官网本人资料缺少核验字段' => (
      tr(context, 'QQ 音乐账号资料不完整', 'Incomplete profile'),
      tr(
        context,
        '返回资料不足以确认本人归属；为避免混淆他人曲库，已停止读取。',
        'Could not verify ownership. Stopped loading to protect your library.',
      ),
    ),
    '已返回 QQ 音乐，官网本人资料接口未响应' => (
      tr(context, 'QQ 音乐未响应', 'QQ Music did not respond'),
      tr(
        context,
        '已自动重试但未收到资料响应，请检查网络后再试。',
        'Profile unavailable after retry. Check your connection.',
      ),
    ),
    '已返回 QQ 音乐，官网账号核验组件尚未就绪' ||
    '已返回 QQ 音乐，官网会话尚未就绪' ||
    '已返回 QQ 音乐，官网本人资料尚未就绪' => (
      tr(context, 'QQ 音乐个人页尚未就绪', 'QQ Music profile not ready'),
      tr(
        context,
        '已自动重试，仍无法核验账号，请稍后重新打开官方页面。',
        'Could not verify your account yet. Reopen official sign-in later.',
      ),
    ),
    _ => (
      tr(context, 'QQ 音乐账号核验未完成', 'Profile verification incomplete'),
      detail ??
          tr(context, '本人资料加载超时，请重试。', 'Profile load timed out. Try again.'),
    ),
  };
  return _QqPhaseCopy(
    badgeLabel: tr(
      context,
      '已返回 QQ 音乐 · 曲库未连接',
      'Returned to QQ Music · Not synced',
    ),
    icon: Icons.account_circle_outlined,
    tone: MobileTone.warning,
    headline: headline,
    subtitle: explanation,
  );
}
