import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

import 'account_ui.dart';
import 'accounts.dart' hide AccountPage;
import 'design.dart';
import 'motion.dart';

/// Outcome returned by [showQqSignInWindowDialog].
enum QqSignInDialogOutcome {
  /// Official QQ Connect sign-in succeeded and a signed-in web snapshot is ready.
  signedIn,

  /// User dismissed or cancelled without signing in.
  cancelled,

  /// User opted to switch to the in-app WeChat QR dialog.
  switchToWechatQr,

  /// User opted to switch to the in-app Mobile QQ QR dialog.
  switchToDirectQqQr,
}

/// Phase tracked by [QqSignInWindowDialog].
enum _QqSignInPhase {
  waiting,
  succeeded,
  closed,
  timeout,
  profileTimeout,
  cancelled,
  failed,
}

final RegExp _qqSignInSensitivePattern = RegExp(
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

String _sanitizeQqSignInMessage(String? raw, {required String fallback}) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return fallback;
  if (_qqSignInSensitivePattern.hasMatch(trimmed)) return fallback;
  if (trimmed.contains('\n')) {
    final firstLine = trimmed
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    if (firstLine.isEmpty || _qqSignInSensitivePattern.hasMatch(firstLine)) {
      return fallback;
    }
    return firstLine;
  }
  return trimmed;
}

/// First-time explicit consent dialog for QQ Music official window QR sign-in.
///
/// Discloses before launch that after installing/enabling QQ Music and signing
/// in with Mobile QQ inside the official isolated window, XLMusic will
/// automatically read the visible nickname and personal library for this
/// session without reading cookies or marking the session as API-authorized.
Future<AccountQrConsentChoice> showQqSignInConsentDialog(
  BuildContext context,
  AccountState state,
) async {
  final caps = state.capabilities;
  final hosts = effectiveAccountHosts(state);
  final hostScope = describeAccountHostScope(state);
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 500 || screen.height < 480;

  final choice = await showDialog<AccountQrConsentChoice>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        key: const ValueKey('account-qr-consent-qq'),
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 14 : 28,
          vertical: tight ? 12 : 24,
        ),
        title: Text(
          tr(
            context,
            '启用「${caps.name}」并打开官方 QQ 扫码？',
            'Enable ${caps.name} and open QQ sign-in?',
          ),
          style: TextStyle(
            fontFamily: 'PingFang SC',
            fontFamilyFallback: musicFontFallback,
            fontSize: tight ? 16 : 18,
          ),
        ),
        content: DefaultTextStyle.merge(
          style: const TextStyle(
            fontFamily: 'PingFang SC',
            fontFamilyFallback: musicFontFallback,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 472,
              maxHeight: (screen.height * 0.64).clamp(160.0, 440.0),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.all(tight ? 9.5 : 11),
                    decoration: BoxDecoration(
                      color: p.panelMuted,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ConsentScopeLine(
                          supported: true,
                          label: tr(
                            context,
                            '打开官方 QQ 互联扫码窗口，用手机 QQ 扫码确认（不支持 QQ 音乐 App 直接扫）',
                            'Use QQ to scan the code in the QQ Connect window. The QQ Music scanner is unsupported.',
                          ),
                        ),
                        SizedBox(height: 5),
                        _ConsentScopeLine(
                          supported: true,
                          label: tr(
                            context,
                            '确认后自动读取昵称、喜欢歌曲、个人歌单和每日推荐。可按账号权限点播。',
                            'Loads your name, favorites, playlists, and daily picks after confirmation. Playback depends on access.',
                          ),
                        ),
                        SizedBox(height: 5),
                        _ConsentScopeLine(
                          supported: true,
                          label: tr(
                            context,
                            '仅建立网页会话，不采集 Cookie 或密码。默认匿名加载封面缩略图。',
                            'Web session only. No cookie or password collection. Thumbnails load anonymously by default.',
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hosts.isNotEmpty) ...[
                    SizedBox(height: tight ? 9 : 11),
                    Text(
                      tr(
                        context,
                        '允许访问的官方域名（${hosts.length}）',
                        'Allowed service domains (${hosts.length})',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.muted,
                      ),
                    ),
                    if (hostScope != null) ...[
                      const SizedBox(height: 3.5),
                      Text(
                        hostScope,
                        style: TextStyle(
                          fontSize: 11.4,
                          color: p.muted,
                          height: 1.42,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    AccountHostChips(hosts: hosts),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(AccountQrConsentChoice.cancel),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext)
                    .pop(AccountQrConsentChoice.installOnly),
            child: Text(tr(context, '仅安装', 'Install only')),
          ),
          FilledButton.icon(
            key: const ValueKey('account-qr-consent-confirm'),
            onPressed: () =>
                Navigator.of(dialogContext)
                    .pop(AccountQrConsentChoice.installEnableAndScan),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
            label: Text(tr(context, '同意并打开 QQ 扫码', 'Agree and open QQ')),
          ),
        ],
      );
    },
  );
  return choice ?? AccountQrConsentChoice.cancel;
}

class _ConsentScopeLine extends StatelessWidget {
  const _ConsentScopeLine({required this.supported, required this.label});

  final bool supported;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1.5),
          child: Icon(
            supported
                ? Icons.check_circle_outline_rounded
                : Icons.info_outline_rounded,
            size: 14.5,
            color: supported ? p.accentInk : p.muted,
          ),
        ),
        const SizedBox(width: 6.5),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: p.ink, height: 1.44),
          ),
        ),
      ],
    );
  }
}

/// Opens the focused official Mobile QQ sign-in coordinator dialog backed by
/// [AccountController.signInQqWindow] and [AccountController.cancelQqWindow].
///
/// Never polls in UI code, never reads cookies, and always cancels the active
/// native QQ window attempt on dismissal, Esc, barrier tap, back navigation, or
/// widget disposal.
Future<QqSignInDialogOutcome> showQqSignInWindowDialog(
  BuildContext context, {
  required AccountController controller,
  bool allowWechatFallback = true,
  bool allowDirectQrFallback = true,
}) async {
  final result = await showDialog<QqSignInDialogOutcome>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => QqSignInWindowDialog(
      controller: controller,
      allowWechatFallback: allowWechatFallback,
      allowDirectQrFallback: allowDirectQrFallback,
    ),
  );
  return result ?? QqSignInDialogOutcome.cancelled;
}

/// Modal companion shown while the native official QQ Connect isolated window
/// is open for Mobile QQ QR sign-in.
class QqSignInWindowDialog extends StatefulWidget {
  const QqSignInWindowDialog({
    required this.controller,
    this.allowWechatFallback = true,
    this.allowDirectQrFallback = true,
    super.key,
  });

  final AccountController controller;
  final bool allowWechatFallback;
  final bool allowDirectQrFallback;

  @override
  State<QqSignInWindowDialog> createState() => _QqSignInWindowDialogState();
}

class _QqSignInWindowDialogState extends State<QqSignInWindowDialog> {
  _QqSignInPhase _phase = _QqSignInPhase.waiting;
  int _attempt = 0;
  bool _completed = false;
  bool _pendingSuccessPop = false;
  bool _dismissed = false;
  bool _ownsSession = false;
  String? _errorDetail;
  ModalRoute<dynamic>? _dialogRoute;
  Animation<double>? _secondaryAnimation;

  @override
  void initState() {
    super.initState();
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
    if (!identical(route, _dialogRoute)) {
      _detachRouteListener();
      _dialogRoute = route;
      final secondary = route?.secondaryAnimation;
      if (secondary != null) {
        _secondaryAnimation = secondary;
        secondary.addStatusListener(_onSecondaryAnimationStatus);
      }
    }
    if (_pendingSuccessPop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pendingSuccessPop) {
          _tryCompletePop();
        }
      });
    }
  }

  @override
  void dispose() {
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
        if (mounted && _pendingSuccessPop) {
          _tryCompletePop();
        }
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
    final route = _dialogRoute ?? ModalRoute.of(context);
    if (route != null && !route.isActive) {
      _dismissed = true;
      _pendingSuccessPop = false;
      _detachRouteListener();
      return;
    }
    if (route != null && !route.isCurrent) {
      if (!_pendingSuccessPop) {
        setState(() => _pendingSuccessPop = true);
      }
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
      _phase = _QqSignInPhase.waiting;
      _completed = false;
      _pendingSuccessPop = false;
      _errorDetail = null;
    });

    try {
      await widget.controller.signInQqWindow();
      if (!mounted || _dismissed || _attempt != attempt) return;
      final snapshot = widget.controller.webSnapshot(AccountPlatform.qq);
      if (snapshot != null && snapshot.state == 'signedIn') {
        _completed = true;
        _ownsSession = false;
        setState(() => _phase = _QqSignInPhase.succeeded);
        _tryCompletePop();
        return;
      }
      _ownsSession = false;
      setState(() {
        _phase = _QqSignInPhase.failed;
        _errorDetail = tr(
          context,
          '官方窗口未返回已确认的 QQ 音乐本人曲库状态，请重试。',
          'Could not confirm your QQ Music library. Try again.',
        );
      });
    } on AccountException catch (error) {
      if (!mounted || _dismissed || _attempt != attempt) return;
      _ownsSession = false;
      setState(() {
        switch (error.code) {
          case AccountErrorCode.webClosed:
            _phase = _QqSignInPhase.closed;
            final closedMsg = _sanitizeQqSignInMessage(
              error.message,
              fallback: tr(
                context,
                '官方 QQ 扫码窗口已关闭，本次等待已停止。',
                'QQ window closed. Stopped waiting.',
              ),
            );
            _errorDetail = closedMsg.contains('同步')
                ? tr(
                    context,
                    '官方 QQ 扫码窗口已关闭，本次等待已停止。',
                    'QQ window closed. Stopped waiting.',
                  )
                : closedMsg;
          case AccountErrorCode.timeout:
            final detail = _sanitizeQqSignInMessage(
              error.message,
              fallback: tr(
                context,
                '等待官方窗口响应超时，请重试。',
                'Window timed out. Try again.',
              ),
            );
            _phase = detail.contains('已返回 QQ 音乐') || detail.contains('本人资料')
                ? _QqSignInPhase.profileTimeout
                : _QqSignInPhase.timeout;
            _errorDetail = detail;
          case AccountErrorCode.cancelled:
            _phase = _QqSignInPhase.cancelled;
            _errorDetail = _sanitizeQqSignInMessage(
              error.message,
              fallback: tr(context, '本次手机 QQ 扫码登录已取消。', 'QQ sign-in canceled.'),
            );
          default:
            _phase = _QqSignInPhase.failed;
            _errorDetail = _sanitizeQqSignInMessage(
              error.message,
              fallback: tr(
                context,
                '手机 QQ 登录未完成，请重试。',
                'QQ sign-in incomplete. Try again.',
              ),
            );
        }
      });
    } catch (_) {
      if (!mounted || _dismissed || _attempt != attempt) return;
      _ownsSession = false;
      setState(() {
        _phase = _QqSignInPhase.failed;
        _errorDetail = tr(
          context,
          '手机 QQ 登录出现异常，请重试。',
          'QQ sign-in failed. Try again.',
        );
      });
    }
  }

  void _exitWith(QqSignInDialogOutcome outcome) {
    if (_completed && outcome == QqSignInDialogOutcome.cancelled) {
      _tryCompletePop();
      return;
    }
    if (_dismissed) return;
    _invalidateOnExit();
    if (!mounted) return;
    final route = _dialogRoute ?? ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.width < 700 || screen.height < 520;
    final meta = AccountPlatformMeta.of(AccountPlatform.qq);
    final tint = meta.tint(p);
    final methods = widget.controller.qrMethods(AccountPlatform.qq);
    final showWechatOption =
        widget.allowWechatFallback && methods.containsKey('wechat');
    final showDirectOption = widget.allowDirectQrFallback && methods.isNotEmpty;

    final copy = _describePhase(_phase, _errorDetail);

    final statusVisual = _QqWindowVisualCard(
      key: ValueKey('qq-signin-visual-${_phase.name}'),
      phase: _phase,
      compact: compact,
      brandTint: tint,
    );

    final statusBlock = _QqSignInStatusBlock(
      copy: copy,
      phase: _phase,
      compact: compact,
    );

    final actionsBlock = _QqSignInActionRow(
      phase: _phase,
      compact: compact,
      showWechatOption: showWechatOption,
      showDirectOption: showDirectOption,
      onReopen: () => unawaited(_startSignIn(cancelExisting: true)),
      onRetry: () => unawaited(_startSignIn()),
      onSwitchWechat: () => _exitWith(QqSignInDialogOutcome.switchToWechatQr),
      onSwitchDirect: () => _exitWith(QqSignInDialogOutcome.switchToDirectQqQr),
      onCancel: () => _exitWith(QqSignInDialogOutcome.cancelled),
      onDone: _tryCompletePop,
    );

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _invalidateOnExit();
        }
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _exitWith(QqSignInDialogOutcome.cancelled),
        },
        child: Focus(
          autofocus: true,
          child: Dialog(
            key: const ValueKey('qq-signin-dialog'),
            insetPadding: EdgeInsets.symmetric(
              horizontal: compact ? 14 : 28,
              vertical: compact ? 12 : 24,
            ),
            backgroundColor: p.panel,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(color: p.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: compact ? 592 : 500,
                maxHeight: (screen.height - (compact ? 24 : 48)).clamp(
                  240.0,
                  660.0,
                ),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AmbientAura(
                      color: tint,
                      secondaryColor: p.accentSecondary,
                      alignment: const Alignment(-0.35, -1.2),
                      radius: 1.3,
                      intensity: p.isDark ? 0.14 : 0.08,
                    ),
                  ),
                  SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      compact ? 16 : 24,
                      compact ? 14 : 18,
                      compact ? 16 : 24,
                      compact ? 14 : 22,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const AccountPlatformIcon(
                              platform: AccountPlatform.qq,
                              size: 34,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr(context, '手机 QQ 官方扫码登录', 'QQ sign-in'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: compact ? 15 : 16,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.25,
                                      color: p.ink,
                                    ),
                                  ),
                                  Text(
                                    tr(
                                      context,
                                      '官方 QQ 互联窗口 · 独立网页会话',
                                      'QQ Connect · Separate web session',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.6,
                                      fontWeight: FontWeight.w500,
                                      color: p.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('qq-signin-close-button'),
                              tooltip: _completed
                                  ? tr(context, '完成并关闭', 'Done')
                                  : tr(
                                      context,
                                      '关闭并取消扫码（Esc）',
                                      'Cancel scan (Esc)',
                                    ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _completed
                                  ? _tryCompletePop()
                                  : _exitWith(QqSignInDialogOutcome.cancelled),
                              icon: Icon(
                                Icons.close_rounded,
                                size: 19,
                                color: p.muted,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: compact ? 12 : 16),
                        if (_phase == _QqSignInPhase.profileTimeout) ...[
                          statusBlock,
                          const SizedBox(height: 16),
                          actionsBlock,
                        ] else if (compact)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              statusVisual,
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    statusBlock,
                                    const SizedBox(height: 10),
                                    actionsBlock,
                                  ],
                                ),
                              ),
                            ],
                          )
                        else
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              statusVisual,
                              const SizedBox(height: 14),
                              statusBlock,
                              const SizedBox(height: 14),
                              actionsBlock,
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _QqSignInCopy {
  const _QqSignInCopy({
    required this.badgeLabel,
    required this.badgeIcon,
    required this.badgeTone,
    required this.headline,
    required this.subtitle,
    required this.tone,
    this.windowTip,
    this.privacyNote,
  });

  final String badgeLabel;
  final IconData badgeIcon;
  final AccountBadgeTone badgeTone;
  final String headline;
  final String subtitle;
  final AccountBadgeTone tone;
  final String? windowTip;
  final String? privacyNote;
}

_QqSignInCopy _describePhase(
  _QqSignInPhase phase,
  String? errorDetail,
) => switch (phase) {
  _QqSignInPhase.waiting => _QqSignInCopy(
    badgeLabel: appLanguage.value.text(
      '官方窗口已打开 · 等待手机 QQ 扫码',
      'Waiting for QQ scan',
    ),
    badgeIcon: Icons.qr_code_scanner_rounded,
    badgeTone: AccountBadgeTone.secondary,
    headline: appLanguage.value.text(
      '请在官方窗口用手机 QQ 扫码并确认',
      'Scan and confirm with QQ in the browser',
    ),
    subtitle: appLanguage.value.text(
      '手机确认后等待 QQ 音乐返回本人资料，曲库会自动加载。',
      'Your library loads after QQ Music returns your profile.',
    ),
    tone: AccountBadgeTone.neutral,
    windowTip: appLanguage.value.text(
      '可从程序坞切回窗口。重新扫码后旧码将失效，关闭窗口即可停止等待。',
      'Return via the Dock. Scanning again invalidates the previous code. Close the window to cancel.',
    ),
    privacyNote: appLanguage.value.text(
      '网页会话与应用内授权独立，不采集 Cookie 或密码。',
      'Separate web session. No cookie or password collection.',
    ),
  ),
  _QqSignInPhase.succeeded => _QqSignInCopy(
    badgeLabel: appLanguage.value.text(
      'QQ 音乐已连接 · 网页会话',
      'QQ Music connected · Web',
    ),
    badgeIcon: Icons.check_circle_rounded,
    badgeTone: AccountBadgeTone.secondary,
    headline: appLanguage.value.text('登录成功，已自动读取曲库', 'Signed in and synced'),
    subtitle: appLanguage.value.text('正在返回账号页…', 'Returning to accounts…'),
    tone: AccountBadgeTone.secondary,
  ),
  _QqSignInPhase.closed => _QqSignInCopy(
    badgeLabel: appLanguage.value.text('官方窗口已关闭 · 未登录', 'Closed · Signed out'),
    badgeIcon: Icons.tab_unselected_rounded,
    badgeTone: AccountBadgeTone.warm,
    headline: appLanguage.value.text(
      '官方 QQ 扫码窗口已关闭',
      'QQ sign-in window closed',
    ),
    subtitle:
        errorDetail ??
        appLanguage.value.text(
          '官方窗口已关闭，本次等待已停止。',
          'Window closed. Stopped waiting.',
        ),
    tone: AccountBadgeTone.warm,
    windowTip: appLanguage.value.text(
      '关闭窗口后不会在后台等待；点「重新打开 QQ 扫码」可重新开始。',
      'Reopen QQ sign-in to try again.',
    ),
  ),
  _QqSignInPhase.timeout => _QqSignInCopy(
    badgeLabel: appLanguage.value.text('等待超时 · 未登录', 'Timeout · Signed out'),
    badgeIcon: Icons.timer_off_rounded,
    badgeTone: AccountBadgeTone.warm,
    headline: errorDetail?.contains('手机 QQ') == true
        ? appLanguage.value.text('等待手机 QQ 确认超时', 'QQ confirmation timed out')
        : appLanguage.value.text('官方窗口响应超时', 'Browser timed out'),
    subtitle:
        errorDetail ??
        appLanguage.value.text(
          '未在时限内完成登录，请重新扫码。',
          'Sign-in timed out. Scan again.',
        ),
    tone: AccountBadgeTone.warm,
    windowTip: appLanguage.value.text(
      '如窗口曾被最小化或二维码已过期，点「重新扫码」将打开新码。',
      'Scan again if the code expired.',
    ),
  ),
  _QqSignInPhase.profileTimeout => _profileFailure(errorDetail),
  _QqSignInPhase.cancelled => _QqSignInCopy(
    badgeLabel: appLanguage.value.text('已取消 · 未登录', 'Canceled · Signed out'),
    badgeIcon: Icons.cancel_outlined,
    badgeTone: AccountBadgeTone.neutral,
    headline: appLanguage.value.text('手机 QQ 扫码已取消', 'Scan canceled'),
    subtitle:
        errorDetail ??
        appLanguage.value.text('本次扫码已停止，未建立登录状态。', 'No session created.'),
    tone: AccountBadgeTone.neutral,
    windowTip: appLanguage.value.text(
      '不在后台继续等待；可重新扫码，或改用微信扫码 / 应用内扫码。',
      'Scan again or use WeChat or in-app sign-in.',
    ),
  ),
  _QqSignInPhase.failed => _QqSignInCopy(
    badgeLabel: appLanguage.value.text(
      '登录未完成 · 未登录',
      'Incomplete · Signed out',
    ),
    badgeIcon: Icons.error_outline_rounded,
    badgeTone: AccountBadgeTone.danger,
    headline: appLanguage.value.text('手机 QQ 登录未完成', 'QQ sign-in incomplete'),
    subtitle:
        errorDetail ??
        appLanguage.value.text(
          '官方扫码未能完成，请重试。',
          'Could not sign in. Try again.',
        ),
    tone: AccountBadgeTone.danger,
    windowTip: appLanguage.value.text(
      '可点「重试」重新打开官方扫码窗口，或改用微信扫码 / 应用内扫码。',
      'Retry or use WeChat or in-app sign-in.',
    ),
  ),
};

_QqSignInCopy _profileFailure(String? detail) {
  final (headline, explanation) = switch (detail) {
    '已返回 QQ 音乐，官网会话已失效' => (
      appLanguage.value.text('QQ 音乐登录已失效', 'QQ Music session expired'),
      appLanguage.value.text(
        '请重新登录 QQ 音乐，确认手机和授权窗口使用同一个 QQ 账号。',
        'Sign in again with the same QQ account on both devices.',
      ),
    ),
    '已返回 QQ 音乐，官网拒绝读取本人资料' => (
      appLanguage.value.text('QQ 音乐未允许读取账号资料', 'Profile access denied'),
      appLanguage.value.text(
        '请先在 QQ 音乐确认账号状态和授权设置。当前无法读取个人曲库。',
        'Check your QQ Music account and permissions to access your library.',
      ),
    ),
    '已返回 QQ 音乐，官网本人资料缺少核验字段' => (
      appLanguage.value.text('QQ 音乐账号资料不完整', 'Incomplete profile'),
      appLanguage.value.text(
        '官网返回的资料不足以确认账号归属。为避免显示其他人的收藏，已停止读取。',
        'Could not verify account ownership. Stopped loading to protect your data.',
      ),
    ),
    '已返回 QQ 音乐，官网本人资料接口未响应' => (
      appLanguage.value.text('QQ 音乐未响应', 'QQ Music did not respond'),
      appLanguage.value.text(
        '已自动重试，仍未收到账号资料。请检查网络连接，稍后再试。',
        'Profile unavailable after retry. Check your connection.',
      ),
    ),
    '已返回 QQ 音乐，官网账号核验组件尚未就绪' ||
    '已返回 QQ 音乐，官网会话尚未就绪' ||
    '已返回 QQ 音乐，官网本人资料尚未就绪' => (
      appLanguage.value.text('QQ 音乐个人页尚未就绪', 'QQ Music profile not ready'),
      appLanguage.value.text(
        '已自动重试，仍无法核验账号。请稍后重新打开官方窗口。',
        'Could not verify your account. Reopen the browser later.',
      ),
    ),
    _ => (
      appLanguage.value.text('QQ 音乐账号核验未完成', 'Account verification incomplete'),
      detail ??
          appLanguage.value.text(
            '本人资料加载超时，请重试。',
            'Profile timed out. Try again.',
          ),
    ),
  };
  return _QqSignInCopy(
    badgeLabel: appLanguage.value.text(
      '已返回 QQ 音乐 · 曲库未连接',
      'QQ Music · Library disconnected',
    ),
    badgeIcon: Icons.account_circle_outlined,
    badgeTone: AccountBadgeTone.warm,
    headline: headline,
    subtitle: explanation,
    tone: AccountBadgeTone.warm,
  );
}

class _QqWindowVisualCard extends StatelessWidget {
  const _QqWindowVisualCard({
    required this.phase,
    required this.compact,
    required this.brandTint,
    super.key,
  });

  final _QqSignInPhase phase;
  final bool compact;
  final Color brandTint;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (
      Color accent,
      IconData icon,
      String title,
      String caption,
    ) = switch (phase) {
      _QqSignInPhase.waiting => (
        p.accentSecondary,
        Icons.open_in_new_rounded,
        tr(context, '官方 QQ 互联窗口', 'QQ Connect'),
        tr(context, '手机 QQ 扫一扫 · 确认后自动返回', 'Scan with QQ to return'),
      ),
      _QqSignInPhase.succeeded => (
        brandTint,
        Icons.check_circle_rounded,
        tr(context, '已确认本人登录', 'Account verified'),
        tr(context, '正在展示昵称与曲库', 'Loading profile and library'),
      ),
      _QqSignInPhase.closed => (
        p.accentWarm,
        Icons.tab_unselected_rounded,
        tr(context, '窗口已关闭', 'Window closed'),
        tr(context, '已停止等待，未登录', 'Stopped · Signed out'),
      ),
      _QqSignInPhase.timeout => (
        p.accentWarm,
        Icons.timer_off_rounded,
        tr(context, '等待已超时', 'Timed out'),
        tr(context, '请重新打开官方窗口', 'Reopen browser'),
      ),
      _QqSignInPhase.profileTimeout => (
        p.accentWarm,
        Icons.person_search_outlined,
        '已返回 QQ 音乐',
        tr(context, '未能核验本人资料', 'Could not verify profile'),
      ),
      _QqSignInPhase.cancelled => (
        p.muted,
        Icons.cancel_outlined,
        tr(context, '已取消等待', 'Canceled'),
        tr(context, '未建立登录会话', 'No session'),
      ),
      _QqSignInPhase.failed => (
        p.danger,
        Icons.error_outline_rounded,
        tr(context, '未能完成登录', 'Sign-in failed'),
        tr(context, '可重试或切换其他方式', 'Retry or choose another method'),
      ),
    };

    final bg = switch (phase) {
      _QqSignInPhase.waiting => p.accentSecondary.withValues(
        alpha: p.isDark ? .14 : .08,
      ),
      _QqSignInPhase.succeeded => brandTint.withValues(
        alpha: p.isDark ? .18 : .10,
      ),
      _QqSignInPhase.closed ||
      _QqSignInPhase.timeout ||
      _QqSignInPhase.profileTimeout => p.accentWarm.withValues(
        alpha: p.isDark ? .14 : .08,
      ),
      _QqSignInPhase.failed => p.danger.withValues(alpha: p.isDark ? .14 : .08),
      _QqSignInPhase.cancelled => p.panelMuted,
    };

    final card = AnimatedContainer(
      duration: Motion.duration(context, Motion.fast),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 16,
        vertical: compact ? 14 : 16,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: phase == _QqSignInPhase.cancelled
              ? p.line
              : accent.withValues(alpha: p.isDark ? .38 : .30),
        ),
      ),
      child: compact
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _VisualOrb(accent: accent, icon: icon, size: 42),
                const SizedBox(height: 8),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.6,
                    fontWeight: FontWeight.w700,
                    color: p.ink,
                  ),
                ),
                const SizedBox(height: 3.5),
                Text(
                  caption,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: p.muted, height: 1.38),
                ),
                if (phase == _QqSignInPhase.waiting) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: const LinearProgressIndicator(minHeight: 2.5),
                  ),
                ],
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    _VisualOrb(accent: accent, icon: icon, size: 44),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 13.8,
                              fontWeight: FontWeight.w700,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 2.5),
                          Text(
                            caption,
                            style: TextStyle(
                              fontSize: 12,
                              color: p.muted,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (phase == _QqSignInPhase.waiting) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: const LinearProgressIndicator(minHeight: 2.5),
                  ),
                ],
              ],
            ),
    );

    if (compact) {
      return SizedBox(width: 152, child: card);
    }
    return card;
  }
}

class _VisualOrb extends StatelessWidget {
  const _VisualOrb({
    required this.accent,
    required this.icon,
    required this.size,
  });

  final Color accent;
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: p.isDark ? .22 : .14),
        shape: BoxShape.circle,
        border: Border.all(color: accent.withValues(alpha: .32)),
      ),
      child: Icon(icon, size: size * 0.48, color: accent),
    );
  }
}

class _QqSignInStatusBlock extends StatelessWidget {
  const _QqSignInStatusBlock({
    required this.copy,
    required this.phase,
    required this.compact,
  });

  final _QqSignInCopy copy;
  final _QqSignInPhase phase;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final headlineColor = switch (copy.tone) {
      AccountBadgeTone.secondary => p.accentSecondary,
      AccountBadgeTone.warm => p.accentWarm,
      AccountBadgeTone.danger => p.danger,
      _ => p.ink,
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AccountStatusPill(
          key: const ValueKey('qq-signin-status-pill'),
          label: copy.badgeLabel,
          tone: copy.badgeTone,
          icon: copy.badgeIcon,
          compact: true,
        ),
        const SizedBox(height: 8),
        Text(
          copy.headline,
          style: TextStyle(
            fontSize: compact ? 13.8 : 14.5,
            fontWeight: FontWeight.w700,
            color: headlineColor,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          copy.subtitle,
          style: TextStyle(
            fontSize: compact ? 11.8 : 12.2,
            color:
                phase == _QqSignInPhase.failed ||
                    phase == _QqSignInPhase.timeout ||
                    phase == _QqSignInPhase.closed
                ? p.ink
                : p.muted,
            height: 1.45,
          ),
        ),
        if (copy.windowTip != null) ...[
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('qq-signin-window-tip'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
            decoration: BoxDecoration(
              color: p.panelMuted,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.line),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1.5),
                  child: Icon(
                    Icons.desktop_mac_outlined,
                    size: 13.5,
                    color: p.muted,
                  ),
                ),
                const SizedBox(width: 6.5),
                Expanded(
                  child: Text(
                    copy.windowTip!,
                    style: TextStyle(
                      fontSize: 11.3,
                      color: p.muted,
                      height: 1.44,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (copy.privacyNote != null) ...[
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(Icons.shield_outlined, size: 13, color: p.subtle),
              ),
              const SizedBox(width: 5.5),
              Expanded(
                child: Text(
                  copy.privacyNote!,
                  style: TextStyle(
                    fontSize: 11.1,
                    color: p.subtle,
                    height: 1.42,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _QqSignInActionRow extends StatelessWidget {
  const _QqSignInActionRow({
    required this.phase,
    required this.compact,
    required this.showWechatOption,
    required this.showDirectOption,
    required this.onReopen,
    required this.onRetry,
    required this.onSwitchWechat,
    required this.onSwitchDirect,
    required this.onCancel,
    required this.onDone,
  });

  final _QqSignInPhase phase;
  final bool compact;
  final bool showWechatOption;
  final bool showDirectOption;
  final VoidCallback onReopen;
  final VoidCallback onRetry;
  final VoidCallback onSwitchWechat;
  final VoidCallback onSwitchDirect;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final primaryText = TextStyle(
      fontFamily: 'PingFang SC',
      fontFamilyFallback: musicFontFallback,
      fontSize: compact ? 12 : 12.4,
      fontWeight: FontWeight.w600,
    );
    final secondaryText = TextStyle(
      fontFamily: 'PingFang SC',
      fontFamilyFallback: musicFontFallback,
      fontSize: compact ? 11.6 : 12,
      fontWeight: FontWeight.w600,
    );

    final isWaiting = phase == _QqSignInPhase.waiting;
    final isSucceeded = phase == _QqSignInPhase.succeeded;
    final retryLabel = switch (phase) {
      _QqSignInPhase.closed ||
      _QqSignInPhase.cancelled => tr(context, '重新打开 QQ 扫码', 'Reopen QQ'),
      _QqSignInPhase.timeout => tr(context, '重新扫码', 'Scan again'),
      _QqSignInPhase.profileTimeout => tr(context, '重开官方窗口', 'Reopen window'),
      _ => tr(context, '重试', 'Retry'),
    };

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (isWaiting) ...[
          Tooltip(
            message: tr(
              context,
              '中止当前等待并重新打开官方扫码窗口，旧二维码将失效',
              'Restart QQ sign-in and invalidate the previous code',
            ),
            child: TactilePress(
              pressedScale: 0.96,
              child: OutlinedButton.icon(
                key: const ValueKey('qq-signin-reopen-button'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 35),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: primaryText,
                ),
                onPressed: onReopen,
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: Text(tr(context, '重新扫码（旧码失效）', 'Get a new code')),
              ),
            ),
          ),
        ] else if (isSucceeded) ...[
          TactilePress(
            pressedScale: 0.96,
            child: FilledButton.icon(
              key: const ValueKey('qq-signin-done-button'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 35),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: primaryText,
              ),
              onPressed: onDone,
              icon: const Icon(Icons.check_rounded, size: 16),
              label: Text(tr(context, '完成', 'Done')),
            ),
          ),
        ] else ...[
          TactilePress(
            pressedScale: 0.96,
            child: FilledButton.icon(
              key: const ValueKey('qq-signin-retry-button'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 35),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: primaryText,
              ),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 15.5),
              label: Text(retryLabel),
            ),
          ),
        ],
        if (!isSucceeded && showWechatOption)
          OutlinedButton.icon(
            key: const ValueKey('qq-signin-switch-wechat'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 35),
              padding: const EdgeInsets.symmetric(horizontal: 11),
              textStyle: secondaryText,
            ),
            onPressed: onSwitchWechat,
            icon: const Icon(Icons.qr_code_2_rounded, size: 15),
            label: Text(tr(context, '改用微信扫码', 'Use WeChat')),
          ),
        if (!isSucceeded && showDirectOption)
          TextButton.icon(
            key: const ValueKey('qq-signin-switch-direct'),
            style: TextButton.styleFrom(
              foregroundColor: p.muted,
              minimumSize: const Size(0, 35),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: secondaryText,
            ),
            onPressed: onSwitchDirect,
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 14.5),
            label: Text(tr(context, '应用内扫码', 'In-app QR')),
          ),
        if (!isSucceeded)
          TextButton(
            key: const ValueKey('qq-signin-cancel-button'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 35),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: primaryText,
            ),
            onPressed: onCancel,
            child: Text(
              isWaiting
                  ? tr(context, '取消登录', 'Cancel sign-in')
                  : tr(context, '关闭', 'Close'),
            ),
          ),
      ],
    );
  }
}

/// Top-level success banner displayed directly below the AccountPage overview
/// header once Mobile QQ official window sign-in returns a confirmed web
/// session. Keeps nickname, session origin, visible playlists, and quick
/// library navigation visible without scrolling.
class QqWindowSignInSuccessBanner extends StatelessWidget {
  const QqWindowSignInSuccessBanner({
    required this.snapshot,
    required this.compact,
    required this.onJumpToLibrary,
    required this.onSelectPlaylist,
    required this.onDismiss,
    this.onOpenFavorites,
    this.onOpenPlaylists,
    super.key,
  });

  final AccountWebSnapshot snapshot;
  final bool compact;
  final VoidCallback onJumpToLibrary;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final VoidCallback onDismiss;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final nickname = snapshot.name.trim();
    final hasNickname = nickname.isNotEmpty;
    final playlistCount = snapshot.playlists.length;
    final trackCount = snapshot.tracks.length;
    final previewPlaylists = snapshot.playlists.take(compact ? 2 : 3).toList();
    final extraPlaylists = playlistCount - previewPlaylists.length;

    final title = hasNickname
        ? tr(
            context,
            'QQ 音乐已连接（官方 QQ 扫码）· $nickname',
            'QQ Music connected · $nickname',
          )
        : tr(context, 'QQ 音乐已连接（官方 QQ 扫码）', 'QQ Music connected');
    final scopeSummary = [
      if (playlistCount > 0)
        tr(context, '$playlistCount 个歌单', '$playlistCount playlists'),
      if (trackCount > 0)
        snapshot.showsFavorites
            ? tr(context, '$trackCount 首喜欢歌曲', '$trackCount liked songs')
            : tr(context, '$trackCount 首可见曲目', '$trackCount visible tracks'),
    ].join(' · ');
    final detail = scopeSummary.isNotEmpty
        ? tr(
            context,
            '已自动读取 $scopeSummary。前往「我喜欢的」或「歌单」查看完整曲库。',
            'Synced $scopeSummary. See Favorites or Playlists for more.',
          )
        : tr(
            context,
            '曲库已连接，前往「我喜欢的」或「歌单」查看。',
            'Library connected. See Favorites or Playlists.',
          );

    return AnimatedContainer(
      duration: Motion.duration(context, Motion.fast),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 14,
        vertical: compact ? 10 : 12,
      ),
      decoration: BoxDecoration(
        color: p.accentSecondary.withValues(alpha: p.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.accentSecondary.withValues(alpha: .34)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(
                  Icons.language_rounded,
                  size: 17,
                  color: p.accentSecondary,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 7,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.ink,
                            height: 1.35,
                          ),
                        ),
                        AccountStatusPill(
                          label: tr(
                            context,
                            '官方 QQ 扫码 · 网页会话（非 API）',
                            'QQ QR · Web session only',
                          ),
                          tone: AccountBadgeTone.secondary,
                          icon: Icons.layers_outlined,
                          compact: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3.5),
                    Text(
                      detail,
                      style: TextStyle(
                        fontSize: 11.8,
                        color: p.muted,
                        height: 1.42,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: tr(context, '关闭提示', 'Dismiss'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 26,
                  height: 26,
                ),
                onPressed: onDismiss,
                icon: Icon(Icons.close_rounded, size: 16, color: p.muted),
              ),
            ],
          ),
          if (previewPlaylists.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final playlist in previewPlaylists)
                  TactilePress(
                    pressedScale: 0.96,
                    onTap: () => onSelectPlaylist(playlist),
                    child: Container(
                      key: ValueKey('qq-top-playlist-${playlist.id}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8.5,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: p.panel,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: p.accentSecondary.withValues(alpha: .28),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.queue_music_rounded,
                            size: 12.5,
                            color: p.accentSecondary,
                          ),
                          const SizedBox(width: 4.5),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: compact ? 150 : 210,
                            ),
                            child: Text(
                              playlist.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.4,
                                fontWeight: FontWeight.w600,
                                color: p.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (extraPlaylists > 0)
                  Text(
                    tr(
                      context,
                      '等 $playlistCount 个歌单',
                      '$playlistCount playlists',
                    ),
                    style: TextStyle(fontSize: 11.4, color: p.muted),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 7,
            children: [
              if (snapshot.showsFavorites && onOpenFavorites != null)
                FilledButton.tonalIcon(
                  key: const ValueKey('qq-banner-open-favorites'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 31),
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 11.8,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: onOpenFavorites,
                  icon: const Icon(Icons.favorite_outline_rounded, size: 14.5),
                  label: Text(tr(context, '打开我喜欢的', 'Open favorites')),
                ),
              if (onOpenPlaylists != null)
                OutlinedButton.icon(
                  key: const ValueKey('qq-banner-open-playlists'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 31),
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 11.8,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: onOpenPlaylists,
                  icon: const Icon(Icons.playlist_play_rounded, size: 15),
                  label: Text(tr(context, '打开歌单', 'Open playlists')),
                ),
              OutlinedButton.icon(
                key: const ValueKey('qq-banner-jump-library'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 31),
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  textStyle: const TextStyle(
                    fontFamily: 'PingFang SC',
                    fontFamilyFallback: musicFontFallback,
                    fontSize: 11.8,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: onJumpToLibrary,
                icon: const Icon(Icons.library_music_outlined, size: 14.5),
                label: Text(
                  onOpenFavorites == null && onOpenPlaylists == null
                      ? tr(context, '查看我喜欢的与歌单', 'View favorites and playlists')
                      : tr(context, '查看本轮网页曲库', 'View web library'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
