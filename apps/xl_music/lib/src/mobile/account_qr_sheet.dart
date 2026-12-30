import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../account_ui.dart';
import '../accounts.dart' hide AccountPage;
import '../app_language.dart';
import '../design.dart';
import 'account_mobile_channel.dart';
import 'account_qr_export.dart';
import 'neon_motion.dart';
import 'neon_sheets.dart';
import 'neon_tokens.dart';

/// First-time explicit consent bottom sheet before installing and enabling a
/// QR-capable music platform on mobile. Guarantees zero network requests until
/// the user explicitly confirms.
Future<AccountQrConsentChoice> showMobileQrConsentSheet(
  BuildContext context,
  AccountState state,
) async {
  final hosts = effectiveAccountHosts(state);
  final platform = state.platform;
  final isSoda = platform == AccountPlatform.soda;
  final isNetease = platform == AccountPlatform.netease;
  final isQq = platform == AccountPlatform.qq;
  final storeLabel = mobileCredentialStoreLabel(context);
  final platformName = localizedPlatformName(context, platform);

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
            key: ValueKey('mobile-qr-consent-${platform.name}'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NeonSheetHeader(
                leading: AccountPlatformIcon(platform: platform, size: 36),
                title: isSoda
                    ? tr(
                        sheetContext,
                        '启用「$platformName」并抖音扫码？',
                        'Enable $platformName and scan with Douyin?',
                      )
                    : tr(
                        sheetContext,
                        '启用「$platformName」并扫码登录？',
                        'Enable $platformName and sign in by QR?',
                      ),
                subtitle: tr(
                  sheetContext,
                  '确认后才会联网 · 可随时卸载',
                  'No network calls until confirmed · Removable anytime',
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
                            _ConsentBullet(
                              icon: Icons.qr_code_scanner_rounded,
                              supported: true,
                              label: isSoda
                                  ? tr(
                                      sheetContext,
                                      '用已登录的抖音 App 扫码，只读查看喜欢、歌单与推荐。',
                                      'Scan with a signed-in Douyin app for read-only favorites, playlists, and picks.',
                                    )
                                  : isQq
                                  ? tr(
                                      sheetContext,
                                      '支持保存二维码后在手机 QQ 或微信相册扫码，返回自动检查。',
                                      'Save QR to gallery and scan in QQ or WeChat with auto-check on return.',
                                    )
                                  : tr(
                                      sheetContext,
                                      '支持保存二维码后在官方 App 相册扫码，或用另一台设备扫码。',
                                      'Save QR to scan in the official app, or scan from another device.',
                                    ),
                            ),
                            _ConsentBullet(
                              icon: Icons.lock_outline_rounded,
                              supported: true,
                              label: isNetease
                                  ? tr(
                                      sheetContext,
                                      '凭据仅存于$storeLabel，不记录或复制二维码；易盾验证在隔离窗口完成。',
                                      'Credentials stay in $storeLabel. QR is never logged or copied; Yidun runs in an isolated window.',
                                    )
                                  : isSoda
                                  ? tr(
                                      sheetContext,
                                      '凭据仅存于$storeLabel，与汽水音乐 App 登录态独立。',
                                      'Credentials stay in $storeLabel, separate from the Soda Music app.',
                                    )
                                  : tr(
                                      sheetContext,
                                      '凭据仅存于$storeLabel，二维码不记录、不写入剪贴板。',
                                      'Credentials stay in $storeLabel. QR codes are never logged or copied.',
                                    ),
                            ),
                            _ConsentBullet(
                              icon: Icons.library_music_outlined,
                              supported: platform.allows('audio.resolve'),
                              label: isQq || isNetease
                                  ? tr(
                                      sheetContext,
                                      '读取喜欢、歌单与日推并按权限点播；封面匿名加载。',
                                      'Access favorites, playlists, daily picks, and playback; artwork loads anonymously.',
                                    )
                                  : tr(
                                      sheetContext,
                                      '支持搜索与播放完整直连音频，收藏保留在本机。',
                                      'Search and play direct streams; favorites stay on this device.',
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
                            key: const ValueKey('mobile-qr-consent-confirm'),
                            onPressed: () {
                              NeonHaptics.trigger(NeonHapticKind.light);
                              Navigator.of(sheetContext).pop(
                                AccountQrConsentChoice.installEnableAndScan,
                              );
                            },
                            icon: const Icon(
                              Icons.qr_code_scanner_rounded,
                              size: 18,
                            ),
                            label: Text(
                              tr(sheetContext, '确认并扫码', 'Confirm & scan'),
                            ),
                          ),
                          Row(
                            spacing: 8,
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  key: const ValueKey(
                                    'mobile-qr-consent-install-only',
                                  ),
                                  onPressed: () => Navigator.of(sheetContext)
                                      .pop(AccountQrConsentChoice.installOnly),
                                  child: Text(
                                    tr(sheetContext, '仅安装', 'Install only'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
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
                            key: const ValueKey(
                              'mobile-qr-consent-install-only',
                            ),
                            onPressed: () =>
                                Navigator.of(sheetContext)
                                    .pop(AccountQrConsentChoice.installOnly),
                            child: Text(
                              tr(sheetContext, '仅安装', 'Install only'),
                            ),
                          ),
                          Expanded(
                            child: FilledButton.icon(
                              key: const ValueKey('mobile-qr-consent-confirm'),
                              onPressed: () {
                                NeonHaptics.trigger(NeonHapticKind.light);
                                Navigator.of(sheetContext).pop(
                                  AccountQrConsentChoice.installEnableAndScan,
                                );
                              },
                              icon: const Icon(
                                Icons.qr_code_scanner_rounded,
                                size: 17,
                              ),
                              label: Text(
                                tr(sheetContext, '确认并扫码', 'Confirm & scan'),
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

class _ConsentBullet extends StatelessWidget {
  const _ConsentBullet({
    required this.icon,
    required this.supported,
    required this.label,
  });

  final IconData icon;
  final bool supported;
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1.5),
          child: Icon(
            icon,
            size: 15.5,
            color: supported ? t.accentInk : t.muted,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: NeonTypography.bodySmall(t)
                .copyWith(color: t.ink, height: 1.44),
          ),
        ),
      ],
    );
  }
}

/// Opens the mobile QR login bottom sheet for [platform].
///
/// Supports single-phone login (save QR PNG with generous white quiet zone +
/// open official app + automatic same-round check on app resume), cross-device
/// display, method switching, NetEase 8821 security verification, QQ Connect
/// fallback recovery, stale-attempt isolation, and guaranteed cancellation on
/// every dismissal path.
Future<bool> showMobileQrLoginSheet(
  BuildContext context, {
  required AccountController controller,
  required AccountPlatform platform,
  String? initialMethod,
  MobileAccountBridge bridge = const MobileAccountBridge(),
  VoidCallback? onFallbackToWebsite,
  VoidCallback? onSwitchToQqWindow,
  bool initialAutoCheckOnResume = true,
  ValueChanged<bool>? onAutoCheckOnResumeChanged,
}) async {
  final result = await showNeonSheet<bool>(
    context,
    maxHeightFraction: 0.94,
    builder: (sheetContext) => MobileQrLoginSheet(
      controller: controller,
      platform: platform,
      initialMethod: initialMethod,
      bridge: bridge,
      onFallbackToWebsite: onFallbackToWebsite,
      onSwitchToQqWindow: onSwitchToQqWindow,
      initialAutoCheckOnResume: initialAutoCheckOnResume,
      onAutoCheckOnResumeChanged: onAutoCheckOnResumeChanged,
    ),
  );
  return result == true;
}

enum _QrPresentationMode { samePhone, crossDevice }

enum _QrFailureKind {
  none,
  security,
  timeout,
  network,
  verification,
  qqConsent,
}

final class _SamePhoneFeedback {
  const _SamePhoneFeedback({required this.text, required this.tone});

  final String text;
  final MobileTone tone;
}

/// Mobile-first QR authorization sheet built around the Android single-phone
/// save-to-gallery -> launch-official-app -> resume-auto-check workflow while
/// keeping full cross-device and recovery parity.
class MobileQrLoginSheet extends StatefulWidget {
  const MobileQrLoginSheet({
    required this.controller,
    required this.platform,
    this.initialMethod,
    this.bridge = const MobileAccountBridge(),
    this.onFallbackToWebsite,
    this.onSwitchToQqWindow,
    this.initialAutoCheckOnResume = true,
    this.onAutoCheckOnResumeChanged,
    super.key,
  });

  final AccountController controller;
  final AccountPlatform platform;
  final String? initialMethod;
  final MobileAccountBridge bridge;
  final VoidCallback? onFallbackToWebsite;
  final VoidCallback? onSwitchToQqWindow;
  final bool initialAutoCheckOnResume;
  final ValueChanged<bool>? onAutoCheckOnResumeChanged;

  @override
  State<MobileQrLoginSheet> createState() => _MobileQrLoginSheetState();
}

class _MobileQrLoginSheetState extends State<MobileQrLoginSheet>
    with WidgetsBindingObserver {
  String? _selectedMethod;
  _QrPresentationMode _mode = _QrPresentationMode.samePhone;
  late bool _autoCheckOnResume = widget.initialAutoCheckOnResume;

  int _attempt = 0;
  bool _completed = false;
  bool _pendingSuccessPop = false;
  bool _dismissed = false;
  bool _ownsLogin = false;
  bool _localCancelled = false;

  bool _manualCheckRequested = false;
  bool _manualCheckPending = false;
  bool _autoResumeChecking = false;
  bool _verificationTapLocked = false;
  int _manualCheckBaselinePolls = 0;
  int? _manualCheckFinishedPolls;
  String? _localError;

  // Same-phone operation & lifecycle state isolated strictly by `_attempt`.
  bool _savingQr = false;
  bool _openingApp = false;
  bool _showOptions = false;
  int? _savedAttempt;
  int? _backgroundArmedAttempt;
  bool _wentBackground = false;
  Completer<void>? _scannerHandoff;
  DateTime? _lastResumeAutoCheckAt;
  _SamePhoneFeedback? _samePhoneFeedback;

  QrLoginView? _supersededView;
  QrLoginView? _displayedView;
  ModalRoute<dynamic>? _sheetRoute;
  Animation<double>? _secondaryAnimation;

  @override
  void initState() {
    super.initState();
    unawaited(widget.bridge.setQrScreen(true));
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_onControllerChanged);
    final methods = widget.controller.qrMethods(widget.platform);
    if (methods.isNotEmpty) {
      final preferred =
          widget.initialMethod ??
          (widget.platform == AccountPlatform.qq ? 'qq' : null);
      _selectedMethod = methods.containsKey(preferred)
          ? preferred
          : methods.keys.first;
      Future<void>.microtask(() {
        if (mounted && !_dismissed && _selectedMethod != null) {
          unawaited(_startAttempt(_selectedMethod!));
        }
      });
    } else {
      _localError = appLanguage.value.text(
        '当前平台暂不支持扫码登录',
        'QR sign-in is unavailable for this platform',
      );
    }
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
        if (mounted && _pendingSuccessPop) {
          _tryCompletePop();
        }
      });
    }
  }

  @override
  void dispose() {
    unawaited(widget.bridge.setQrScreen(false));
    _endScannerHandoff();
    WidgetsBinding.instance.removeObserver(this);
    _detachRouteListener();
    widget.controller.removeListener(_onControllerChanged);
    if (!_dismissed && !_completed && _ownsLogin) {
      _ownsLogin = false;
      widget.controller.cancelLogin(widget.platform);
    }
    super.dispose();
  }

  void _endScannerHandoff() {
    _scannerHandoff?.complete();
    _scannerHandoff = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || _dismissed || _completed) return;
    final view = _activeView();
    final phase = _effectivePhase();
    final isCheckable =
        view != null &&
        !view.needsVerification &&
        (phase == QrPhase.waiting || phase == QrPhase.scanned);

    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.inactive:
        if (isCheckable) {
          _wentBackground = true;
          _backgroundArmedAttempt = _attempt;
          if (_mode == _QrPresentationMode.samePhone &&
              phase == QrPhase.waiting &&
              state != AppLifecycleState.inactive) {
            _scannerHandoff ??= Completer<void>();
          }
        }
      case AppLifecycleState.resumed:
        _endScannerHandoff();
        final shouldCheck =
            _autoCheckOnResume &&
            _wentBackground &&
            _backgroundArmedAttempt == _attempt &&
            isCheckable;
        _wentBackground = false;
        if (!shouldCheck) return;
        final now = DateTime.now();
        final last = _lastResumeAutoCheckAt;
        if (last != null &&
            now.difference(last) < const Duration(milliseconds: 800)) {
          return;
        }
        _lastResumeAutoCheckAt = now;
        // Automatically check the SAME QR challenge without ever refreshing it!
        _requestCheck(autoTriggered: true);
      case AppLifecycleState.detached:
        break;
    }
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

  void _onControllerChanged() {
    if (!mounted || _dismissed) return;
    final current = widget.controller.qrLogin(widget.platform);
    final shown = _displayedView;
    if (current != null &&
        shown != null &&
        (current.phase == QrPhase.waiting ||
            current.phase == QrPhase.scanned) &&
        !current.needsVerification &&
        !shown.needsVerification &&
        !_manualCheckRequested &&
        !current.manualCheck &&
        !shown.manualCheck &&
        _supersededView == null &&
        current.phase == shown.phase &&
        current.method == shown.method &&
        current.data == shown.data &&
        identical(current.image, shown.image) &&
        current.expiresAt == shown.expiresAt &&
        current.retrying == shown.retrying) {
      return;
    }
    if (_supersededView != null && !identical(current, _supersededView)) {
      _supersededView = null;
    }
    if (_verificationTapLocked &&
        (current == null ||
            current.phase != QrPhase.scanned ||
            !current.needsVerification ||
            current.verificationOpen ||
            current.checking)) {
      _verificationTapLocked = false;
    }
    if (_manualCheckRequested) {
      if (current == null ||
          current.needsVerification ||
          (current.phase != QrPhase.waiting &&
              current.phase != QrPhase.scanned)) {
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _autoResumeChecking = false;
        _manualCheckFinishedPolls = null;
      } else if (current.checking) {
        _manualCheckPending = false;
      } else if (current.pollCount > _manualCheckBaselinePolls) {
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _autoResumeChecking = false;
        _manualCheckFinishedPolls = current.pollCount;
      } else if (current.retrying) {
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _autoResumeChecking = false;
      }
    } else if (_manualCheckFinishedPolls != null) {
      if (current == null ||
          current.needsVerification ||
          current.checking ||
          (current.phase != QrPhase.waiting &&
              current.phase != QrPhase.scanned)) {
        _manualCheckFinishedPolls = null;
      }
    }
    setState(() {});
  }

  void _invalidateOnExit() {
    if (_dismissed) return;
    _dismissed = true;
    _pendingSuccessPop = false;
    _attempt++;
    _detachRouteListener();
    widget.controller.removeListener(_onControllerChanged);
    if (!_completed && _ownsLogin) {
      _ownsLogin = false;
      widget.controller.cancelLogin(widget.platform);
    }
  }

  void _tryCompletePop() {
    if (!mounted || _dismissed) return;
    final route = _sheetRoute ?? ModalRoute.of(context);
    if (route != null && !route.isActive) {
      _dismissed = true;
      _pendingSuccessPop = false;
      _detachRouteListener();
      widget.controller.removeListener(_onControllerChanged);
      return;
    }
    if (route != null && !route.isCurrent) {
      if (!_pendingSuccessPop) {
        setState(() {
          _pendingSuccessPop = true;
          _supersededView = null;
          _manualCheckPending = false;
          _autoResumeChecking = false;
        });
      }
      return;
    }
    _dismissed = true;
    _pendingSuccessPop = false;
    _detachRouteListener();
    widget.controller.removeListener(_onControllerChanged);
    Navigator.of(context).pop(true);
  }

  Future<void> _startAttempt(String method) async {
    if (_dismissed) return;
    final attempt = ++_attempt;
    final previous = widget.controller.qrLogin(widget.platform);
    _ownsLogin = true;
    setState(() {
      _selectedMethod = method;
      _completed = false;
      _pendingSuccessPop = false;
      _localError = null;
      _localCancelled = false;
      _manualCheckRequested = false;
      _manualCheckPending = false;
      _autoResumeChecking = false;
      _verificationTapLocked = false;
      _manualCheckBaselinePolls = 0;
      _manualCheckFinishedPolls = null;
      _savingQr = false;
      _openingApp = false;
      _savedAttempt = null;
      _backgroundArmedAttempt = null;
      _wentBackground = false;
      _lastResumeAutoCheckAt = null;
      _samePhoneFeedback = null;
      _supersededView = previous;
    });

    try {
      _endScannerHandoff();
      await widget.controller.startQrLogin(
        widget.platform,
        method: method,
        scannerHandoff: () =>
            mounted && attempt == _attempt ? _scannerHandoff?.future : null,
      );
      if (!mounted || _dismissed || _attempt != attempt) return;
      final state = widget.controller.state(widget.platform);
      final qr = widget.controller.qrLogin(widget.platform);
      final isConfirmed =
          _selectedMethod == method &&
          state.installed &&
          state.enabled &&
          state.authorized &&
          qr != null &&
          !identical(qr, previous) &&
          qr.method == method &&
          qr.phase == QrPhase.confirmed;
      if (isConfirmed) {
        _completed = true;
        _ownsLogin = false;
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _autoResumeChecking = false;
        NeonHaptics.trigger(NeonHapticKind.light);
        _tryCompletePop();
        return;
      }
      setState(() {
        _supersededView = null;
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _autoResumeChecking = false;
        if (_activeView() == null) {
          _localCancelled = true;
        }
      });
    } on AccountException catch (error) {
      if (!mounted || _dismissed || _attempt != attempt) return;
      if (error.code == AccountErrorCode.cancelled) {
        setState(() {
          _supersededView = null;
          _manualCheckRequested = false;
          _manualCheckPending = false;
          _autoResumeChecking = false;
          _localCancelled = true;
        });
        return;
      }
      setState(() {
        _supersededView = null;
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _autoResumeChecking = false;
        _localError = sanitizeMobileAccountMessage(
          error.message,
          fallback: tr(
            context,
            '扫码登录未完成，请重试',
            'QR sign-in incomplete. Try again.',
          ),
        );
      });
    } catch (_) {
      if (!mounted || _dismissed || _attempt != attempt) return;
      setState(() {
        _supersededView = null;
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _autoResumeChecking = false;
        _localError = tr(
          context,
          '扫码登录出现异常，请重试',
          'QR sign-in failed. Try again.',
        );
      });
    }
  }

  bool _isSameValidQrAttempt(int attempt, String method) {
    if (!mounted || _dismissed || _completed || _attempt != attempt) {
      return false;
    }
    if (_selectedMethod != method) return false;
    final current = _activeView();
    final phase = _effectivePhase();
    return current != null &&
        !current.needsVerification &&
        phase == QrPhase.waiting &&
        _hasQrPayload(current);
  }

  bool _hasQrPayload(QrLoginView? view) =>
      view != null &&
      ((view.data?.trim().isNotEmpty == true) ||
          (view.image != null && view.image!.isNotEmpty));

  /// Primary same-phone flow: render crisp white-bordered PNG -> save to
  /// gallery -> launch the official scanning app, strictly isolated to the
  /// current QR attempt.
  Future<void> _saveAndOpenOfficialApp() async {
    if (_savingQr || _openingApp || _dismissed || _completed) return;
    final method = _selectedMethod;
    final view = _activeView();
    if (method == null ||
        view == null ||
        !_isSameValidQrAttempt(_attempt, method)) {
      return;
    }
    final attempt = _attempt;
    final appName = mobileAuthAppName(context, widget.platform, method);
    NeonHaptics.trigger(NeonHapticKind.light);

    setState(() {
      _savingQr = true;
      _samePhoneFeedback = _SamePhoneFeedback(
        text: tr(
          context,
          '正在导出高清二维码并保存到相册…',
          'Preparing high-contrast QR image…',
        ),
        tone: MobileTone.accent,
      );
    });

    final png = await exportQrToPng(view);
    if (!_isSameValidQrAttempt(attempt, method)) {
      if (mounted && _attempt == attempt) setState(() => _savingQr = false);
      return;
    }
    if (png == null || png.isEmpty) {
      setState(() {
        _savingQr = false;
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '未能导出当前二维码，请刷新二维码或改用「另一台设备扫」。',
            'Could not prepare the QR image. Refresh or switch to "Another device".',
          ),
          tone: MobileTone.warning,
        );
      });
      return;
    }

    final saved = await widget.bridge.saveQr(widget.platform, png);
    if (!_isSameValidQrAttempt(attempt, method)) {
      if (mounted && _attempt == attempt) setState(() => _savingQr = false);
      return;
    }
    if (!saved) {
      setState(() {
        _savingQr = false;
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '未保存二维码。请检查可用空间和保存位置，或切换到「另一台设备扫」。',
            'QR not saved. Check the save location and storage space, or use another device.',
          ),
          tone: MobileTone.warning,
        );
      });
      return;
    }

    setState(() {
      _savingQr = false;
      _openingApp = true;
      _savedAttempt = attempt;
      _backgroundArmedAttempt = attempt;
      _samePhoneFeedback = _SamePhoneFeedback(
        text: tr(
          context,
          '二维码已保存到相册，正在打开 $appName…',
          'QR saved to gallery. Opening $appName…',
        ),
        tone: MobileTone.accent,
      );
    });

    // A deliberate handoff is separate from a recent lifecycle bounce
    // (for example, returning from the system file picker).
    _lastResumeAutoCheckAt = null;
    final opened = await widget.bridge.openAuthApp(widget.platform, method);
    if (!mounted || _dismissed || _completed || _attempt != attempt) {
      if (mounted && _attempt == attempt) setState(() => _openingApp = false);
      return;
    }
    setState(() {
      _openingApp = false;
      _backgroundArmedAttempt = attempt;
      if (opened) {
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '已保存并打开 $appName，请从相册扫码确认后返回。',
            'Saved and opened $appName. Scan from gallery, confirm, then return.',
          ),
          tone: MobileTone.success,
        );
      } else {
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '二维码已保存，请手动打开 $appName 从相册扫码。',
            'QR saved. Open $appName manually and scan from gallery.',
          ),
          tone: MobileTone.warning,
        );
      }
    });
  }

  /// Standalone save-to-gallery action (never writes clipboard or auto-shares).
  Future<void> _saveQrOnly() async {
    if (_savingQr || _openingApp || _dismissed || _completed) return;
    final method = _selectedMethod;
    final view = _activeView();
    if (method == null ||
        view == null ||
        !_isSameValidQrAttempt(_attempt, method)) {
      return;
    }
    final attempt = _attempt;
    final appName = mobileAuthAppName(context, widget.platform, method);
    NeonHaptics.trigger(NeonHapticKind.selection);

    setState(() {
      _savingQr = true;
      _samePhoneFeedback = _SamePhoneFeedback(
        text: tr(context, '正在保存二维码到相册…', 'Saving QR to gallery…'),
        tone: MobileTone.accent,
      );
    });

    final png = await exportQrToPng(view);
    if (!_isSameValidQrAttempt(attempt, method)) {
      if (mounted && _attempt == attempt) setState(() => _savingQr = false);
      return;
    }
    if (png == null || png.isEmpty) {
      setState(() {
        _savingQr = false;
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '当前二维码暂无法导出，请重试或改用「另一台设备扫」。',
            'Could not export this QR image. Try again or use another device.',
          ),
          tone: MobileTone.warning,
        );
      });
      return;
    }

    final saved = await widget.bridge.saveQr(widget.platform, png);
    if (!mounted || _dismissed || _completed || _attempt != attempt) {
      if (mounted && _attempt == attempt) setState(() => _savingQr = false);
      return;
    }
    setState(() {
      _savingQr = false;
      if (saved) {
        _lastResumeAutoCheckAt = null;
        _savedAttempt = attempt;
        _backgroundArmedAttempt = attempt;
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '二维码已保存到相册（白底留白）。打开 $appName 扫一扫选择相册识别，切回本应用将自动检查当前码。',
            'QR saved to gallery with white border. Scan from gallery in $appName, then return to auto-check.',
          ),
          tone: MobileTone.success,
        );
      } else {
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '未保存二维码，请检查可用空间和保存位置后重试。',
            'QR not saved. Check storage space and the save location.',
          ),
          tone: MobileTone.warning,
        );
      }
    });
  }

  /// Standalone official app launcher (same-device entry without re-saving).
  Future<void> _openOfficialAppOnly() async {
    if (_savingQr || _openingApp || _dismissed || _completed) return;
    final method = _selectedMethod;
    if (method == null) return;
    final phase = _effectivePhase();
    if (phase != QrPhase.waiting && phase != QrPhase.scanned) return;
    final attempt = _attempt;
    final appName = mobileAuthAppName(context, widget.platform, method);
    NeonHaptics.trigger(NeonHapticKind.selection);

    setState(() => _openingApp = true);
    // A deliberate handoff is separate from a recent lifecycle bounce
    // (for example, returning from the system file picker).
    _lastResumeAutoCheckAt = null;
    final opened = await widget.bridge.openAuthApp(widget.platform, method);
    if (!mounted || _dismissed || _completed || _attempt != attempt) {
      if (mounted && _attempt == attempt) setState(() => _openingApp = false);
      return;
    }
    setState(() {
      _openingApp = false;
      _backgroundArmedAttempt = attempt;
      if (opened) {
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '已打开 $appName，确认后切回将自动检查。',
            'Opened $appName. Return after confirming to auto-check.',
          ),
          tone: MobileTone.accent,
        );
      } else {
        _samePhoneFeedback = _SamePhoneFeedback(
          text: tr(
            context,
            '未能打开 $appName，请确认已在当前手机安装官方应用。',
            'Could not open $appName. Check that the official app is installed.',
          ),
          tone: MobileTone.warning,
        );
      }
    });
  }

  void _cancelOrClose() {
    if (_completed) {
      _tryCompletePop();
      return;
    }
    if (_dismissed) return;
    _invalidateOnExit();
    if (!mounted) return;
    final route = _sheetRoute ?? ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    Navigator.of(context).pop(false);
  }

  void _selectMethod(String methodId) {
    if (_dismissed || _completed || _selectedMethod == methodId) return;
    final view = _activeView();
    final phase = _effectivePhase();
    if (phase == QrPhase.verifying ||
        phase == QrPhase.confirmed ||
        (phase == QrPhase.scanned && view?.needsVerification == true)) {
      return;
    }
    unawaited(_startAttempt(methodId));
  }

  void _requestCheck({bool autoTriggered = false}) {
    if (_dismissed || _completed) return;
    final view = _activeView();
    final phase = _effectivePhase();
    if (view == null) return;
    if (phase != QrPhase.waiting && phase != QrPhase.scanned) return;
    if (phase == QrPhase.scanned && view.needsVerification) return;
    if (view.checking && view.manualCheck) return;
    final wasRetrying = view.retrying;
    setState(() {
      _manualCheckRequested = true;
      _manualCheckPending = true;
      _autoResumeChecking = autoTriggered;
      _manualCheckBaselinePolls = view.pollCount;
      _manualCheckFinishedPolls = null;
      // The live status already describes the current poll. Keeping another
      // static "checking" banner here would contradict the completed result.
      if (autoTriggered) _samePhoneFeedback = null;
    });
    widget.controller.requestQrCheck(widget.platform);
    if (wasRetrying) {
      Future<void>.microtask(() {
        if (!mounted || _dismissed || !_manualCheckPending) return;
        final latest = _activeView();
        if (latest != null && !latest.checking && latest.retrying) {
          setState(() {
            _manualCheckRequested = false;
            _manualCheckPending = false;
            _autoResumeChecking = false;
          });
        }
      });
    }
  }

  void _requestVerification() {
    if (_dismissed || _completed || _verificationTapLocked) return;
    final view = _activeView();
    final phase = _effectivePhase();
    if (view == null ||
        phase != QrPhase.scanned ||
        !view.needsVerification ||
        view.verificationOpen ||
        view.checking) {
      return;
    }
    setState(() => _verificationTapLocked = true);
    widget.controller.requestQrVerification(widget.platform);
    Future<void>.microtask(() {
      if (!mounted || _dismissed || !_verificationTapLocked) return;
      final latest = _activeView();
      if (latest == null ||
          latest.phase != QrPhase.scanned ||
          !latest.needsVerification ||
          (!latest.verificationOpen && !latest.checking)) {
        setState(() => _verificationTapLocked = false);
      }
    });
  }

  void _fallbackToWebsite() {
    if (_dismissed || _completed) return;
    final state = widget.controller.state(widget.platform);
    if (!state.capabilities.canOpenWebsite) return;
    final route = _sheetRoute ?? ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    final callback = widget.onFallbackToWebsite;
    _invalidateOnExit();
    if (callback != null) {
      callback();
    } else {
      unawaited(
        widget.controller
            .navigateWebsite(widget.platform, 'login')
            .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop(false);
  }

  void _switchToQqWindow() {
    if (_dismissed || _completed) return;
    final callback = widget.onSwitchToQqWindow;
    if (callback == null) return;
    final route = _sheetRoute ?? ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    _invalidateOnExit();
    callback();
    if (!mounted) return;
    Navigator.of(context).pop(false);
  }

  void _refresh() {
    if (_dismissed || _completed) return;
    final method = _selectedMethod;
    if (method == null) return;
    final view = _activeView();
    final phase = _effectivePhase();
    if (phase == QrPhase.verifying ||
        phase == QrPhase.confirmed ||
        (phase == QrPhase.scanned && view?.needsVerification == true)) {
      return;
    }
    NeonHaptics.trigger(NeonHapticKind.selection);
    unawaited(_startAttempt(method));
  }

  void _handleRefreshShortcut() {
    if (_dismissed || _completed) return;
    final view = _activeView();
    final phase = _effectivePhase();
    if (phase == QrPhase.scanned && view?.needsVerification == true) return;
    if (phase == QrPhase.waiting || phase == QrPhase.scanned) {
      _requestCheck();
    } else if (phase == QrPhase.expired ||
        phase == QrPhase.failed ||
        phase == QrPhase.cancelled) {
      _refresh();
    }
  }

  QrLoginView? _activeView() {
    final raw = widget.controller.qrLogin(widget.platform);
    if (raw == null) return null;
    if (_supersededView != null && identical(raw, _supersededView)) return null;
    if (_selectedMethod != null && raw.method != _selectedMethod) return null;
    return raw;
  }

  QrPhase _effectivePhase() {
    if (_completed) return QrPhase.confirmed;
    final view = _activeView();
    if (view != null) return view.phase;
    if (_localError != null) return QrPhase.failed;
    if (_localCancelled) return QrPhase.cancelled;
    return QrPhase.preparing;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final state = widget.controller.state(widget.platform);
    final caps = state.capabilities;
    final platformName = localizedPlatformName(context, widget.platform);
    final meta = AccountPlatformMeta.of(widget.platform);
    final tint = meta.tint(context.palette);
    final methods = widget.controller.qrMethods(widget.platform);
    final selectedMethod =
        _selectedMethod ?? (methods.isNotEmpty ? methods.keys.first : null);
    final methodLabel = selectedMethod != null ? methods[selectedMethod] : null;
    final appName = mobileAuthAppName(context, widget.platform, selectedMethod);

    final view = _activeView();
    _displayedView = view;
    final phase = _effectivePhase();
    final isNeedsVerification =
        phase == QrPhase.scanned && view?.needsVerification == true;
    final isVerificationOpen =
        isNeedsVerification && view?.verificationOpen == true;
    final isVerificationSubmitting =
        isNeedsVerification && !isVerificationOpen && view?.checking == true;
    final isVerificationBusy =
        isVerificationOpen ||
        isVerificationSubmitting ||
        _verificationTapLocked;
    final isChecking =
        (view?.manualCheck == true && view?.checking == true) ||
        _manualCheckPending;
    final isRetrying = view?.retrying == true;
    final pollCount = view?.pollCount ?? 0;
    final hasCode = _hasQrPayload(view);

    final canSwitchMethod =
        methods.length > 1 &&
        !isNeedsVerification &&
        phase != QrPhase.verifying &&
        phase != QrPhase.confirmed;
    final canCheck =
        view != null &&
        !isNeedsVerification &&
        (phase == QrPhase.waiting || phase == QrPhase.scanned) &&
        !isChecking;
    final canRefresh =
        selectedMethod != null &&
        !isNeedsVerification &&
        phase != QrPhase.preparing &&
        phase != QrPhase.verifying &&
        phase != QrPhase.confirmed;
    final canRequestVerification = isNeedsVerification && !isVerificationBusy;
    final canSwitchToWechat =
        widget.platform == AccountPlatform.qq &&
        phase == QrPhase.failed &&
        selectedMethod != null &&
        selectedMethod != 'wechat' &&
        methods.containsKey('wechat');
    final canFallbackWebsite =
        caps.canOpenWebsite &&
        (isNeedsVerification ||
            phase == QrPhase.failed ||
            (phase == QrPhase.expired &&
                _isSecurityVerificationText(view?.message)));
    final canUseQqWindow =
        widget.platform == AccountPlatform.qq &&
        widget.onSwitchToQqWindow != null;

    final statusCopy = _describeMobileQrStatus(
      context: context,
      platform: widget.platform,
      phase: phase,
      platformName: platformName,
      methodId: selectedMethod,
      methodLabel: methodLabel,
      appName: appName,
      view: view,
      profileName: state.profile?.name,
      fallbackError: _localError,
      manualCheckPending: _manualCheckPending,
      autoResumeChecking: _autoResumeChecking,
      crossDevice: _mode == _QrPresentationMode.crossDevice,
      autoCheck: _autoCheckOnResume,
      manualCheckJustFinished:
          _manualCheckFinishedPolls != null &&
          view != null &&
          view.pollCount == _manualCheckFinishedPolls &&
          !isChecking &&
          !isRetrying,
      canFallbackWebsite: canFallbackWebsite,
      canSwitchToWechat: canSwitchToWechat,
      canUseQqWindow: canUseQqWindow,
    );

    final qqConsentRecovery =
        statusCopy.failureKind == _QrFailureKind.qqConsent;
    final isPollingPhase =
        !isNeedsVerification &&
        (phase == QrPhase.waiting || phase == QrPhase.scanned);
    final showSamePhoneTools =
        isPollingPhase &&
        phase == QrPhase.waiting &&
        hasCode &&
        selectedMethod != null &&
        _mode == _QrPresentationMode.samePhone;
    final showOpenAppInScanned =
        isPollingPhase &&
        phase == QrPhase.scanned &&
        selectedMethod != null &&
        _mode == _QrPresentationMode.samePhone;

    final maxQrSide = math.min(
      metrics.width - pad * 2 - 48,
      _mode == _QrPresentationMode.crossDevice ? 248.0 : 188.0,
    );
    final qrSize = maxQrSide.clamp(140.0, 248.0);
    final savedForThisAttempt = _savedAttempt == _attempt;
    final isQqMobileMethod =
        widget.platform == AccountPlatform.qq && selectedMethod != 'wechat';

    final displayMethods = <MobileSegmentOption<String>>[
      for (final entry in methods.entries)
        MobileSegmentOption<String>(
          key: ValueKey('mobile-qr-method-${entry.key}'),
          value: entry.key,
          label: mobileQrMethodLabel(
            context,
            widget.platform,
            entry.key,
            entry.value,
          ),
        ),
    ];

    final showQqWindowSwitch =
        canUseQqWindow &&
        phase != QrPhase.failed &&
        phase != QrPhase.confirmed &&
        phase != QrPhase.verifying &&
        !isNeedsVerification;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _invalidateOnExit();
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): _cancelOrClose,
          SingleActivator(
            LogicalKeyboardKey.keyR,
            meta: Platform.isMacOS,
            control: !Platform.isMacOS,
          ): _handleRefreshShortcut,
          const SingleActivator(LogicalKeyboardKey.f5): _handleRefreshShortcut,
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            key: ValueKey('mobile-qr-sheet-${widget.platform.name}'),
            children: [
              Positioned.fill(
                child: NeonAmbientBackdrop(
                  primary: tint,
                  secondary: t.accent,
                  intensity: t.isDark ? 0.14 : 0.08,
                  primaryAlignment: const Alignment(-0.35, -1.1),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NeonSheetHeader(
                    leading: AccountPlatformIcon(
                      platform: widget.platform,
                      size: 36,
                    ),
                    title: tr(
                      context,
                      '$platformName 扫码登录',
                      '$platformName QR sign-in',
                    ),
                    subtitle: isNeedsVerification
                        ? tr(
                            context,
                            '网易易盾验证 · 继续原码',
                            'Yidun verification · Current code',
                          )
                        : null,
                    trailing: IconButton(
                      key: const ValueKey('mobile-qr-close'),
                      tooltip: _completed
                          ? tr(context, '完成并关闭', 'Done')
                          : tr(context, '取消并关闭', 'Cancel & close'),
                      onPressed: _cancelOrClose,
                      icon: Icon(Icons.close_rounded, color: t.muted),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(pad, 10, pad, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (displayMethods.length > 1 &&
                              !isNeedsVerification &&
                              phase != QrPhase.verifying &&
                              phase != QrPhase.confirmed) ...[
                            MobileSegmentedTabs<String>(
                              options: displayMethods,
                              selected: selectedMethod ?? methods.keys.first,
                              enabled: canSwitchMethod,
                              onSelect: _selectMethod,
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (!isNeedsVerification &&
                              !qqConsentRecovery &&
                              phase != QrPhase.confirmed &&
                              phase != QrPhase.verifying) ...[
                            MobileSegmentedTabs<_QrPresentationMode>(
                              options: [
                                MobileSegmentOption(
                                  key: const ValueKey(
                                    'mobile-qr-mode-same-phone',
                                  ),
                                  value: _QrPresentationMode.samePhone,
                                  icon: Icons.smartphone_rounded,
                                  label: tr(context, '本机登录', 'This phone'),
                                ),
                                MobileSegmentOption(
                                  key: const ValueKey(
                                    'mobile-qr-mode-cross-device',
                                  ),
                                  value: _QrPresentationMode.crossDevice,
                                  icon: Icons.devices_rounded,
                                  label: tr(
                                    context,
                                    '另一台设备扫',
                                    'Another device',
                                  ),
                                ),
                              ],
                              selected: _mode,
                              onSelect: (next) {
                                if (_mode != next) setState(() => _mode = next);
                              },
                            ),
                            const SizedBox(height: 12),
                          ],
                          if (!qqConsentRecovery) ...[
                            Center(
                              child: isNeedsVerification
                                  ? _MobileQrVerificationCard(
                                      key: ValueKey(
                                        'mobile-qr-verification-card-${widget.platform.name}',
                                      ),
                                      verificationOpen: isVerificationOpen,
                                      submitting: isVerificationSubmitting,
                                      expiresAt: view?.expiresAt,
                                    )
                                  : _MobileQrCodeBox(
                                      key: ValueKey(
                                        'mobile-qr-code-box-${widget.platform.name}',
                                      ),
                                      size: qrSize,
                                      quietPadding:
                                          _mode ==
                                              _QrPresentationMode.crossDevice
                                          ? 20
                                          : 14,
                                      phase: phase,
                                      view: view,
                                      brandTint: tint,
                                      failureKind: statusCopy.failureKind,
                                      verifyingLabel:
                                          statusCopy.verifyingOverlayLabel,
                                      onRefresh: canRefresh ? _refresh : null,
                                    ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          if (_mode == _QrPresentationMode.crossDevice &&
                              isPollingPhase &&
                              hasCode &&
                              phase == QrPhase.waiting)
                            _QrLightSwitch(
                              key: ValueKey('light-$_attempt'),
                              bridge: widget.bridge,
                            ),
                          _MobileQrStatusSummary(
                            badgeLabel: statusCopy.liveBadgeLabel,
                            badgeIcon: statusCopy.liveBadgeIcon,
                            badgeTone: statusCopy.liveBadgeTone,
                            headline: statusCopy.headline,
                            subtitle: statusCopy.subtitle,
                            guidanceNote: statusCopy.guidanceNote,
                            tone: statusCopy.tone,
                            compact: phase == QrPhase.waiting && !isRetrying,
                          ),
                          if (_samePhoneFeedback case final fb?
                              when isPollingPhase &&
                                  _mode == _QrPresentationMode.samePhone) ...[
                            const SizedBox(height: 8),
                            MobileInfoCallout(
                              key: const ValueKey('mobile-qr-samephone-status'),
                              icon: fb.tone == MobileTone.success
                                  ? Icons.check_circle_outline_rounded
                                  : fb.tone == MobileTone.warning
                                  ? Icons.info_outline_rounded
                                  : Icons.sync_rounded,
                              tone: fb.tone,
                              text: fb.text,
                            ),
                          ],
                          const SizedBox(height: 12),
                          // Primary & secondary action stack (thumb-first)
                          if (showSamePhoneTools) ...[
                            FilledButton.icon(
                              key: const ValueKey('mobile-qr-save-and-open'),
                              onPressed: (_savingQr || _openingApp)
                                  ? null
                                  : _saveAndOpenOfficialApp,
                              icon: Icon(
                                _savingQr
                                    ? Icons.downloading_rounded
                                    : _openingApp
                                    ? Icons.open_in_new_rounded
                                    : Icons.save_alt_rounded,
                                size: 18,
                              ),
                              label: Text(
                                _savingQr
                                    ? tr(context, '正在保存…', 'Saving…')
                                    : _openingApp
                                    ? tr(
                                        context,
                                        '正在打开 $appName…',
                                        'Opening $appName…',
                                      )
                                    : tr(
                                        context,
                                        '保存二维码并打开 $appName',
                                        'Save QR & open $appName',
                                      ),
                                maxLines: 2,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(height: 8),
                            _ResponsiveActionPair(
                              first: OutlinedButton.icon(
                                key: const ValueKey('mobile-qr-save-only'),
                                onPressed: (_savingQr || _openingApp)
                                    ? null
                                    : _saveQrOnly,
                                icon: Icon(
                                  savedForThisAttempt
                                      ? Icons.check_rounded
                                      : Icons.photo_library_outlined,
                                  size: 16.5,
                                ),
                                label: Text(
                                  savedForThisAttempt
                                      ? tr(context, '再次保存', 'Save again')
                                      : tr(context, '仅保存', 'Save only'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              second: OutlinedButton.icon(
                                key: const ValueKey('mobile-qr-open-app'),
                                onPressed: (_savingQr || _openingApp)
                                    ? null
                                    : _openOfficialAppOnly,
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 16.5,
                                ),
                                label: Text(
                                  tr(context, '打开 $appName', 'Open $appName'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ] else if (showOpenAppInScanned) ...[
                            OutlinedButton.icon(
                              key: const ValueKey('mobile-qr-open-app'),
                              onPressed: _openingApp
                                  ? null
                                  : _openOfficialAppOnly,
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 17,
                              ),
                              label: Text(
                                tr(
                                  context,
                                  '切回 $appName 确认',
                                  'Open $appName to confirm',
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          _MobileQrPhaseActions(
                            phase: phase,
                            failureKind: statusCopy.failureKind,
                            prioritizeQqWindow: statusCopy.prioritizeQqWindow,
                            needsVerification: isNeedsVerification,
                            verificationOpen: isVerificationOpen,
                            verificationSubmitting: isVerificationSubmitting,
                            canRequestVerification: canRequestVerification,
                            canFallbackWebsite:
                                canFallbackWebsite && !qqConsentRecovery,
                            canSwitchToWechat: canSwitchToWechat,
                            checking: isChecking,
                            retrying: isRetrying,
                            pollCount: pollCount,
                            canCheck: canCheck,
                            canRefresh: canRefresh,
                            primaryCheck:
                                phase == QrPhase.scanned ||
                                _mode == _QrPresentationMode.crossDevice ||
                                !showSamePhoneTools,
                            onCheck: () => _requestCheck(),
                            onRequestVerification: _requestVerification,
                            onFallbackWebsite: _fallbackToWebsite,
                            onSwitchToQqWindow: canUseQqWindow
                                ? _switchToQqWindow
                                : null,
                            onSwitchToWechat: () => _selectMethod('wechat'),
                            onRefresh: _refresh,
                            onCancel: _cancelOrClose,
                            onDone: _tryCompletePop,
                          ),
                          if (showQqWindowSwitch) ...[
                            const SizedBox(height: 6),
                            TextButton.icon(
                              key: const ValueKey('mobile-qr-switch-qq-window'),
                              onPressed: _switchToQqWindow,
                              icon: const Icon(
                                Icons.open_in_browser_rounded,
                                size: 16,
                              ),
                              label: Text(
                                tr(context, '改用官方 QQ 登录', 'Official QQ sign-in'),
                              ),
                            ),
                          ],
                          if (!isNeedsVerification &&
                              phase != QrPhase.confirmed &&
                              !qqConsentRecovery) ...[
                            const SizedBox(height: 10),
                            MobileGroupCard(
                              key: const ValueKey('mobile-qr-options-card'),
                              backgroundColor: t.surfaceMuted,
                              radius: NeonRadius.md,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  MobileFocusablePress(
                                    key: const ValueKey(
                                      'mobile-qr-options-toggle',
                                    ),
                                    onTap: () => setState(
                                      () => _showOptions = !_showOptions,
                                    ),
                                    semanticsLabel: isQqMobileMethod
                                        ? tr(
                                            context,
                                            '扫码说明与选项（含截屏与右上角已确认指引）',
                                            'Tips & options (capture & Check guide)',
                                          )
                                        : tr(
                                            context,
                                            '扫码说明与选项',
                                            'Tips & options',
                                          ),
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
                                              isQqMobileMethod
                                                  ? tr(
                                                      context,
                                                      '扫码说明与选项（截屏 / 右上角「已确认」）',
                                                      'Tips & options (capture / Check)',
                                                    )
                                                  : tr(
                                                      context,
                                                      '扫码说明与选项',
                                                      'Tips & options',
                                                    ),
                                              style: NeonTypography.bodySmall(t)
                                                  .copyWith(color: t.ink),
                                            ),
                                          ),
                                          Icon(
                                            _showOptions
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
                                    child: !_showOptions
                                        ? const SizedBox.shrink()
                                        : Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              12,
                                              0,
                                              12,
                                              12,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              spacing: 8,
                                              children: [
                                                if (isPollingPhase &&
                                                    _mode ==
                                                        _QrPresentationMode
                                                            .samePhone) ...[
                                                  Divider(
                                                    height: 1,
                                                    thickness: 0.7,
                                                    color: t.hairline,
                                                  ),
                                                  Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          tr(
                                                            context,
                                                            '返回时自动检查当前码',
                                                            'Auto-check on return',
                                                          ),
                                                          style: NeonTypography
                                                              .bodySmall(t)
                                                              .copyWith(
                                                                color: t.ink,
                                                              ),
                                                        ),
                                                      ),
                                                      Semantics(
                                                        label: tr(
                                                          context,
                                                          '返回应用自动检查当前码',
                                                          'Auto-check current code on return',
                                                        ),
                                                        toggled:
                                                            _autoCheckOnResume,
                                                        child: Switch(
                                                          key: const ValueKey(
                                                            'mobile-qr-auto-resume-toggle',
                                                          ),
                                                          value:
                                                              _autoCheckOnResume,
                                                          onChanged: (value) {
                                                            setState(
                                                              () =>
                                                                  _autoCheckOnResume =
                                                                      value,
                                                            );
                                                            widget
                                                                .onAutoCheckOnResumeChanged
                                                                ?.call(value);
                                                          },
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                                Text(
                                                  key: const ValueKey(
                                                    'mobile-qr-third-party-limit',
                                                  ),
                                                  _mode ==
                                                          _QrPresentationMode
                                                              .crossDevice
                                                      ? tr(
                                                          context,
                                                          '用另一台设备上的 $appName 扫码确认。二维码仅本轮临时展示，不记录内容、不写入剪贴板、不自动分享。',
                                                          'Scan with $appName on another device. Private, never logged, copied, or shared.',
                                                        )
                                                      : '${mobileThirdPartyQrLimitationNote(context, widget.platform, selectedMethod)} ${tr(context, '二维码私密，不记录内容、不复制剪贴板、不自动发给他人。', 'QR codes stay private — never logged, copied, or shared.')}',
                                                  style:
                                                      NeonTypography.bodySmall(
                                                        t,
                                                      ).copyWith(height: 1.44),
                                                ),
                                              ],
                                            ),
                                          ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              tr(
                                context,
                                '二维码私密，不记录、不写入剪贴板。',
                                'Private QR — never logged or copied to clipboard.',
                              ),
                              textAlign: TextAlign.center,
                              style: NeonTypography.bodySmall(t)
                                  .copyWith(fontSize: 11.5, color: t.subtle),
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

class _ResponsiveActionPair extends StatelessWidget {
  const _ResponsiveActionPair({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    final metrics = context.neonMetrics;
    if (metrics.isCompact && metrics.isLargeText) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [first, second],
      );
    }
    return Row(
      spacing: 8,
      children: [
        Expanded(child: first),
        Expanded(child: second),
      ],
    );
  }
}

class _QrLightSwitch extends StatefulWidget {
  const _QrLightSwitch({required this.bridge, super.key});

  final MobileAccountBridge bridge;

  @override
  State<_QrLightSwitch> createState() => _QrLightSwitchState();
}

class _QrLightSwitchState extends State<_QrLightSwitch>
    with WidgetsBindingObserver {
  bool enabled = false;
  int revision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (enabled) unawaited(widget.bridge.setQrLight(false));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (enabled && state != AppLifecycleState.resumed) {
      unawaited(_toggle(false));
    }
  }

  Future<void> _toggle(bool value) async {
    final request = ++revision;
    setState(() => enabled = value);
    final applied = await widget.bridge.setQrLight(value);
    if (!mounted || request != revision || applied || !value) return;
    setState(() => enabled = false);
    showNeonToast(
      context,
      tr(context, '暂时无法调整亮度', 'Brightness adjustment unavailable'),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: MobileGroupCard(
      backgroundColor: context.neon.surfaceMuted,
      radius: NeonRadius.md,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        spacing: 9,
        children: [
          Icon(
            Icons.brightness_high_rounded,
            size: 17,
            color: context.neon.accentInk,
          ),
          Expanded(
            child: Text(
              tr(context, '临时提亮并保持常亮', 'Brighten and keep screen on'),
              style: NeonTypography.bodyMedium(context.neon),
            ),
          ),
          Switch.adaptive(
            key: const ValueKey('mobile-qr-screen-light'),
            value: enabled,
            onChanged: _toggle,
          ),
        ],
      ),
    ),
  );
}

class _MobileQrCodeBox extends StatelessWidget {
  const _MobileQrCodeBox({
    required this.size,
    required this.quietPadding,
    required this.phase,
    required this.view,
    required this.brandTint,
    required this.failureKind,
    required this.onRefresh,
    this.verifyingLabel,
    super.key,
  });

  final double size;
  final double quietPadding;
  final QrPhase phase;
  final QrLoginView? view;
  final Color brandTint;
  final _QrFailureKind failureKind;
  final String? verifyingLabel;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    final hasData = view?.data?.trim().isNotEmpty == true;
    final hasImage = view?.image != null && view!.image!.isNotEmpty;
    final hasCode = hasData || hasImage;

    Widget qrContent;
    if (hasData) {
      qrContent = QrImageView(
        data: view!.data!,
        version: QrVersions.auto,
        backgroundColor: Colors.white,
        padding: EdgeInsets.zero,
        gapless: true,
        errorCorrectionLevel: QrErrorCorrectLevel.M,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.square,
          color: Colors.black,
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: Colors.black,
        ),
      );
    } else if (hasImage) {
      qrContent = Image.memory(
        view!.image!,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        filterQuality: isJpegBytes(view!.image!)
            ? FilterQuality.medium
            : FilterQuality.none,
      );
    } else {
      qrContent = const SizedBox.shrink();
    }

    final Widget? overlay = switch (phase) {
      QrPhase.preparing => _QrOverlay(
        key: const ValueKey('mobile-overlay-preparing'),
        surfaceColor: Colors.white,
        icon: Icons.qr_code_2_rounded,
        iconColor: brandTint,
        badgeColor: brandTint.withValues(alpha: .12),
        label: tr(context, '正在获取二维码…', 'Getting QR code…'),
      ),
      QrPhase.scanned => _QrOverlay(
        key: const ValueKey('mobile-overlay-scanned'),
        surfaceColor: Colors.white.withValues(alpha: .91),
        icon: Icons.check_circle_rounded,
        iconColor: const Color(0xFF138356),
        badgeColor: const Color(0xFFE3F7EE),
        label: tr(context, '已扫码 · 请确认', 'Scanned · Confirm'),
      ),
      QrPhase.verifying => _QrOverlay(
        key: ValueKey('mobile-overlay-verifying-${verifyingLabel ?? "d"}'),
        surfaceColor: Colors.white.withValues(alpha: .93),
        icon: verifyingLabel?.contains('保存') == true
            ? Icons.key_rounded
            : Icons.verified_user_rounded,
        iconColor: const Color(0xFF138356),
        badgeColor: const Color(0xFFE3F7EE),
        label: verifyingLabel ?? tr(context, '正在核验…', 'Verifying…'),
      ),
      QrPhase.confirmed => _QrOverlay(
        key: const ValueKey('mobile-overlay-confirmed'),
        surfaceColor: Colors.white.withValues(alpha: .96),
        icon: Icons.check_rounded,
        iconColor: Colors.white,
        badgeColor: const Color(0xFF138356),
        label: tr(context, '登录成功', 'Signed in'),
      ),
      QrPhase.expired => _QrOverlay(
        key: const ValueKey('mobile-overlay-expired'),
        surfaceColor: Colors.white.withValues(alpha: .92),
        icon: Icons.refresh_rounded,
        iconColor: const Color(0xFFC9782D),
        badgeColor: const Color(0xFFFCF3E8),
        label: tr(context, '已过期 · 点击刷新', 'Expired · Refresh'),
        onTap: onRefresh,
      ),
      QrPhase.cancelled => _QrOverlay(
        key: const ValueKey('mobile-overlay-cancelled'),
        surfaceColor: Colors.white.withValues(alpha: .92),
        icon: Icons.refresh_rounded,
        iconColor: const Color(0xFF5D6C82),
        badgeColor: const Color(0xFFF1F5FA),
        label: tr(context, '点击重新获取', 'Get new code'),
        onTap: onRefresh,
      ),
      QrPhase.failed => _QrOverlay(
        key: ValueKey('mobile-overlay-failed-${failureKind.name}'),
        surfaceColor: Colors.white.withValues(alpha: .94),
        icon: switch (failureKind) {
          _QrFailureKind.security => Icons.gpp_maybe_rounded,
          _QrFailureKind.timeout => Icons.timer_off_rounded,
          _QrFailureKind.network => Icons.wifi_off_rounded,
          _ => Icons.error_outline_rounded,
        },
        iconColor:
            failureKind == _QrFailureKind.security ||
                failureKind == _QrFailureKind.timeout
            ? const Color(0xFFC9782D)
            : const Color(0xFFD64556),
        badgeColor:
            failureKind == _QrFailureKind.security ||
                failureKind == _QrFailureKind.timeout
            ? const Color(0xFFFCF3E8)
            : const Color(0xFFFDECEF),
        label: tr(context, '点此重试', 'Tap to retry'),
        onTap: onRefresh,
      ),
      QrPhase.waiting =>
        hasCode
            ? null
            : _QrOverlay(
                key: const ValueKey('mobile-overlay-empty'),
                surfaceColor: Colors.white,
                icon: Icons.qr_code_2_rounded,
                iconColor: brandTint,
                badgeColor: brandTint.withValues(alpha: .12),
                label: tr(context, '获取中…', 'Loading…'),
              ),
    };

    return SizedBox.square(
      dimension: size,
      child: AspectRatio(
        aspectRatio: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: t.isDark
                  ? Colors.white.withValues(alpha: .18)
                  : t.hairlineStrong,
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: t.shadow.withValues(alpha: t.isDark ? .45 : .10),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(19),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Container(
                  color: Colors.white,
                  padding: EdgeInsets.all(quietPadding),
                  child: hasCode
                      ? Center(
                          child: RepaintBoundary(
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: qrContent,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                AnimatedSwitcher(
                  duration: reduced ? Duration.zero : NeonMotion.control,
                  switchInCurve: NeonMotion.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: overlay ?? const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QrOverlay extends StatelessWidget {
  const _QrOverlay({
    required this.surfaceColor,
    required this.icon,
    required this.iconColor,
    required this.badgeColor,
    required this.label,
    this.onTap,
    super.key,
  });

  final Color surfaceColor;
  final IconData icon;
  final Color iconColor;
  final Color badgeColor;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      color: surfaceColor,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: badgeColor,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 23, color: iconColor),
          ),
          const SizedBox(height: 9),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF162030),
              fontFamilyFallback: NeonTypography.fontFallback,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return MobileFocusablePress(
      onTap: onTap,
      semanticsLabel: label,
      pressedScale: 0.97,
      child: content,
    );
  }
}

class _MobileQrVerificationCard extends StatelessWidget {
  const _MobileQrVerificationCard({
    required this.verificationOpen,
    required this.submitting,
    this.expiresAt,
    super.key,
  });

  final bool verificationOpen;
  final bool submitting;
  final DateTime? expiresAt;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final active = verificationOpen || submitting;
    final tone = active ? MobileTone.accent : MobileTone.warning;
    final (bg, fg, border) = resolveMobileTone(t, tone);
    final expiryText = expiresAt == null ? null : _expiryCaption(expiresAt);

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: fg.withValues(alpha: t.isDark ? .22 : .14),
              shape: BoxShape.circle,
              border: Border.all(color: fg.withValues(alpha: .32)),
            ),
            child: Icon(
              submitting
                  ? Icons.sync_rounded
                  : verificationOpen
                  ? Icons.verified_user_rounded
                  : Icons.gpp_maybe_rounded,
              size: 26,
              color: fg,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            submitting
                ? tr(context, '正在提交验证结果', 'Submitting verification')
                : verificationOpen
                ? tr(context, '安全验证进行中', 'Verification in progress')
                : tr(context, '需要完成安全验证', 'Security verification needed'),
            textAlign: TextAlign.center,
            style: NeonTypography.titleMedium(t).copyWith(fontSize: 15.5),
          ),
          const SizedBox(height: 4),
          Text(
            submitting
                ? tr(
                    context,
                    '已收到校验结果，正在等待平台确认',
                    'Waiting for platform confirmation',
                  )
                : verificationOpen
                ? tr(
                    context,
                    '请在弹出的隔离验证窗口中完成验证',
                    'Complete verification in the isolated window',
                  )
                : tr(
                    context,
                    '原二维码已隐藏 · 网易易盾交互验证',
                    'Original code hidden · NetEase Yidun check',
                  ),
            textAlign: TextAlign.center,
            style: NeonTypography.bodySmall(t),
          ),
          if (expiryText != null) ...[
            const SizedBox(height: 10),
            MobileTonePill(
              label: expiryText,
              tone: MobileTone.neutral,
              icon: Icons.schedule_rounded,
              compact: true,
            ),
          ],
        ],
      ),
    );
  }
}

class _MobileQrStatusSummary extends StatelessWidget {
  const _MobileQrStatusSummary({
    required this.badgeLabel,
    required this.badgeIcon,
    required this.badgeTone,
    required this.headline,
    required this.tone,
    this.subtitle,
    this.guidanceNote,
    this.compact = false,
  });

  final String badgeLabel;
  final IconData badgeIcon;
  final MobileTone badgeTone;
  final String headline;
  final String? subtitle;
  final String? guidanceNote;
  final MobileTone tone;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final headlineColor = switch (tone) {
      MobileTone.accent => t.accentInk,
      MobileTone.secondary => t.accentSecondary,
      MobileTone.success => t.success,
      MobileTone.warning => t.warning,
      MobileTone.danger => t.danger,
      MobileTone.neutral => t.ink,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        MobileTonePill(
          key: const ValueKey('mobile-qr-live-status-pill'),
          label: badgeLabel,
          tone: badgeTone,
          icon: badgeIcon,
          compact: true,
        ),
        if (!compact) ...[
          const SizedBox(height: 6),
          Text(
            headline,
            textAlign: TextAlign.center,
            style: NeonTypography.titleMedium(t)
                .copyWith(fontSize: 15, color: headlineColor),
          ),
        ],
        if (subtitle != null && subtitle!.isNotEmpty) ...[
          SizedBox(height: compact ? 6 : 3),
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: NeonTypography.bodySmall(t).copyWith(
              color: tone == MobileTone.warning || tone == MobileTone.danger
                  ? t.ink
                  : t.muted,
              height: 1.4,
            ),
          ),
        ],
        if (guidanceNote != null && guidanceNote!.isNotEmpty) ...[
          const SizedBox(height: 8),
          MobileInfoCallout(
            key: const ValueKey('mobile-qr-guidance-note'),
            icon: Icons.lightbulb_outline_rounded,
            tone: MobileTone.neutral,
            text: guidanceNote!,
          ),
        ],
      ],
    );
  }
}

class _MobileQrPhaseActions extends StatelessWidget {
  const _MobileQrPhaseActions({
    required this.phase,
    required this.failureKind,
    required this.prioritizeQqWindow,
    required this.needsVerification,
    required this.verificationOpen,
    required this.verificationSubmitting,
    required this.canRequestVerification,
    required this.canFallbackWebsite,
    required this.canSwitchToWechat,
    required this.checking,
    required this.retrying,
    required this.pollCount,
    required this.canCheck,
    required this.canRefresh,
    required this.primaryCheck,
    required this.onCheck,
    required this.onRequestVerification,
    required this.onFallbackWebsite,
    required this.onSwitchToQqWindow,
    required this.onSwitchToWechat,
    required this.onRefresh,
    required this.onCancel,
    required this.onDone,
  });

  final QrPhase phase;
  final _QrFailureKind failureKind;
  final bool prioritizeQqWindow;
  final bool needsVerification;
  final bool verificationOpen;
  final bool verificationSubmitting;
  final bool canRequestVerification;
  final bool canFallbackWebsite;
  final bool canSwitchToWechat;
  final bool checking;
  final bool retrying;
  final int pollCount;
  final bool canCheck;
  final bool canRefresh;
  final bool primaryCheck;
  final VoidCallback onCheck;
  final VoidCallback onRequestVerification;
  final VoidCallback onFallbackWebsite;
  final VoidCallback? onSwitchToQqWindow;
  final VoidCallback onSwitchToWechat;
  final VoidCallback onRefresh;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final isRetry = phase == QrPhase.failed || phase == QrPhase.cancelled;
    final isExpired = phase == QrPhase.expired;
    final isPolling =
        !needsVerification &&
        (phase == QrPhase.waiting || phase == QrPhase.scanned);
    final prioritizeWebsiteFallback =
        phase == QrPhase.failed &&
        failureKind == _QrFailureKind.security &&
        canFallbackWebsite &&
        !canSwitchToWechat;

    final checkLabel = checking
        ? (retrying
              ? tr(context, '正在重试检查…', 'Retrying check…')
              : tr(context, '正在检查原码…', 'Checking code…'))
        : tr(context, '我已确认，检查结果', 'Check current code');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (needsVerification) ...[
          FilledButton.icon(
            key: const ValueKey('mobile-qr-verify'),
            onPressed: canRequestVerification ? onRequestVerification : null,
            icon: Icon(
              verificationSubmitting
                  ? Icons.sync_rounded
                  : verificationOpen
                  ? Icons.hourglass_top_rounded
                  : Icons.verified_user_rounded,
              size: 18,
            ),
            label: Text(
              verificationSubmitting
                  ? tr(context, '正在提交验证…', 'Submitting…')
                  : verificationOpen
                  ? tr(context, '等待安全验证…', 'Waiting for verification…')
                  : tr(context, '开始安全验证', 'Start verification'),
            ),
          ),
          if (canFallbackWebsite)
            OutlinedButton.icon(
              key: const ValueKey('mobile-qr-fallback-website'),
              onPressed: onFallbackWebsite,
              icon: const Icon(Icons.open_in_browser_rounded, size: 17),
              label: Text(tr(context, '改用官网登录', 'Use website sign-in')),
            ),
        ] else if (isPolling) ...[
          if (primaryCheck)
            FilledButton.icon(
              key: const ValueKey('mobile-qr-check'),
              onPressed: canCheck ? onCheck : null,
              icon: Icon(
                checking ? Icons.sync_rounded : Icons.task_alt_rounded,
                size: 18,
              ),
              label: Text(checkLabel),
            )
          else
            FilledButton.tonalIcon(
              key: const ValueKey('mobile-qr-check'),
              onPressed: canCheck ? onCheck : null,
              icon: Icon(
                checking ? Icons.sync_rounded : Icons.task_alt_rounded,
                size: 17,
              ),
              label: Text(checkLabel),
            ),
          _ResponsiveActionPair(
            first: OutlinedButton.icon(
              key: const ValueKey('mobile-qr-refresh'),
              onPressed: canRefresh ? onRefresh : null,
              icon: const Icon(Icons.refresh_rounded, size: 16.5),
              label: Text(
                tr(context, '刷新二维码', 'Refresh code'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            second: TextButton(
              key: const ValueKey('mobile-qr-cancel'),
              onPressed: onCancel,
              child: Text(tr(context, '取消登录', 'Cancel')),
            ),
          ),
        ] else if (isRetry || isExpired) ...[
          if (phase == QrPhase.failed && onSwitchToQqWindow != null) ...[
            FilledButton.icon(
              key: ValueKey(
                prioritizeQqWindow
                    ? 'mobile-qr-switch-qq-window'
                    : 'mobile-qr-retry',
              ),
              onPressed: prioritizeQqWindow ? onSwitchToQqWindow : onRefresh,
              icon: Icon(
                prioritizeQqWindow
                    ? Icons.open_in_browser_rounded
                    : Icons.refresh_rounded,
                size: 18,
              ),
              label: Text(
                prioritizeQqWindow
                    ? tr(context, '改用官方 QQ 扫码', 'Use official QQ sign-in')
                    : tr(context, '重试扫码', 'Try again'),
              ),
            ),
            OutlinedButton.icon(
              key: ValueKey(
                prioritizeQqWindow
                    ? 'mobile-qr-retry'
                    : 'mobile-qr-switch-qq-window',
              ),
              onPressed: prioritizeQqWindow ? onRefresh : onSwitchToQqWindow,
              icon: Icon(
                prioritizeQqWindow
                    ? Icons.refresh_rounded
                    : Icons.open_in_browser_rounded,
                size: 17,
              ),
              label: Text(
                prioritizeQqWindow
                    ? tr(context, '重试应用内扫码', 'Retry in-app QR')
                    : tr(context, '改用官方 QQ 扫码', 'Use official QQ sign-in'),
              ),
            ),
            if (canSwitchToWechat)
              OutlinedButton.icon(
                key: const ValueKey('mobile-qr-switch-wechat'),
                onPressed: onSwitchToWechat,
                icon: const Icon(Icons.qr_code_2_rounded, size: 17),
                label: Text(tr(context, '改用微信扫码', 'Switch to WeChat QR')),
              ),
            if (canFallbackWebsite)
              TextButton.icon(
                key: const ValueKey('mobile-qr-fallback-website'),
                onPressed: onFallbackWebsite,
                icon: const Icon(Icons.language_rounded, size: 16),
                label: Text(tr(context, '官网手动同步', 'Manual web sync')),
              ),
          ] else if (canSwitchToWechat) ...[
            FilledButton.icon(
              key: const ValueKey('mobile-qr-switch-wechat'),
              onPressed: onSwitchToWechat,
              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
              label: Text(tr(context, '改用微信扫码', 'Switch to WeChat QR')),
            ),
            if (canFallbackWebsite)
              OutlinedButton.icon(
                key: const ValueKey('mobile-qr-fallback-website'),
                onPressed: onFallbackWebsite,
                icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                label: Text(tr(context, '改用官网登录', 'Use website sign-in')),
              ),
            OutlinedButton.icon(
              key: const ValueKey('mobile-qr-retry'),
              onPressed: canRefresh ? onRefresh : null,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(tr(context, '重试扫码', 'Retry')),
            ),
          ] else if (prioritizeWebsiteFallback) ...[
            FilledButton.icon(
              key: const ValueKey('mobile-qr-fallback-website'),
              onPressed: onFallbackWebsite,
              icon: const Icon(Icons.open_in_browser_rounded, size: 18),
              label: Text(tr(context, '改用官网登录', 'Use website sign-in')),
            ),
            OutlinedButton.icon(
              key: const ValueKey('mobile-qr-retry'),
              onPressed: canRefresh ? onRefresh : null,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(tr(context, '重试扫码', 'Retry')),
            ),
          ] else ...[
            FilledButton.icon(
              key: ValueKey(isRetry ? 'mobile-qr-retry' : 'mobile-qr-refresh'),
              onPressed: canRefresh ? onRefresh : null,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(
                isRetry
                    ? tr(context, '重试', 'Try again')
                    : tr(context, '刷新二维码', 'Refresh QR code'),
              ),
            ),
            if (canFallbackWebsite)
              OutlinedButton.icon(
                key: const ValueKey('mobile-qr-fallback-website'),
                onPressed: onFallbackWebsite,
                icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                label: Text(tr(context, '改用官网登录', 'Use website sign-in')),
              ),
          ],
          TextButton(
            key: const ValueKey('mobile-qr-cancel'),
            onPressed: onCancel,
            child: Text(tr(context, '关闭', 'Close')),
          ),
        ] else if (phase == QrPhase.confirmed) ...[
          FilledButton.icon(
            key: const ValueKey('mobile-qr-done'),
            onPressed: onDone,
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(tr(context, '完成', 'Done')),
          ),
        ] else ...[
          TextButton(
            key: const ValueKey('mobile-qr-cancel'),
            onPressed: onCancel,
            child: Text(tr(context, '取消', 'Cancel')),
          ),
        ],
      ],
    );
  }
}

final class _MobileQrStatusCopy {
  const _MobileQrStatusCopy({
    required this.liveBadgeLabel,
    required this.liveBadgeIcon,
    required this.liveBadgeTone,
    required this.headline,
    required this.tone,
    this.subtitle,
    this.guidanceNote,
    this.failureKind = _QrFailureKind.none,
    this.prioritizeQqWindow = false,
    this.verifyingOverlayLabel,
  });

  final String liveBadgeLabel;
  final IconData liveBadgeIcon;
  final MobileTone liveBadgeTone;
  final String headline;
  final String? subtitle;
  final String? guidanceNote;
  final MobileTone tone;
  final _QrFailureKind failureKind;
  final bool prioritizeQqWindow;
  final String? verifyingOverlayLabel;
}

bool _isSecurityVerificationText(String? text) {
  if (text == null || text.isEmpty) return false;
  const keywords = [
    '安全验证',
    '额外验证',
    '二次验证',
    '风控',
    '滑动验证',
    '图形验证',
    '短信验证',
    '人脸验证',
    '人机验证',
    '实名验证',
    '验证码',
  ];
  for (final k in keywords) {
    if (text.contains(k)) return true;
  }
  return false;
}

final RegExp _qqDiagCodePattern = RegExp(r'\bQ0[1-9]\b');

bool _isQqCallbackFailure({
  required AccountPlatform platform,
  required QrPhase phase,
  required String? methodId,
  required String detail,
  String? rawDetail,
}) {
  if (platform != AccountPlatform.qq || phase != QrPhase.failed) return false;
  if (methodId == 'wechat') return false;
  final combined = '${rawDetail ?? ''}\n$detail';
  const keywords = [
    'QQ 互联',
    '授权回调',
    '回调路径',
    '回调片段',
    '回调含',
    '跳转地址',
    '手机 QQ 授权会话',
  ];
  for (final k in keywords) {
    if (combined.contains(k)) return true;
  }
  return _qqDiagCodePattern.hasMatch(combined);
}

_QrFailureKind _classifyFailure(String detail, {bool qqCallback = false}) {
  if (!qqCallback && _isSecurityVerificationText(detail)) {
    return _QrFailureKind.security;
  }
  if (detail.contains('超时')) return _QrFailureKind.timeout;
  if (detail.contains('网络') ||
      detail.contains('连接') ||
      detail.contains('波动') ||
      detail.contains('限流')) {
    return _QrFailureKind.network;
  }
  return _QrFailureKind.verification;
}

String _expiryCaption(DateTime? expiresAt, {bool forVerification = false}) {
  if (expiresAt == null) {
    return forVerification
        ? appLanguage.value.text('受原二维码时限约束', 'Original expiry applies')
        : appLanguage.value.text('仅本轮临时有效', 'Valid for this round only');
  }
  final remaining = expiresAt.difference(DateTime.now());
  if (remaining.inSeconds <= 0) {
    return appLanguage.value.text('即将过期', 'Expiring soon');
  }
  if (remaining.inMinutes >= 1) {
    final minutes = (remaining.inSeconds / 60).ceil();
    return appLanguage.value.text(
      '约 $minutes 分钟内有效',
      'Expires in ~$minutes min',
    );
  }
  return forVerification
      ? appLanguage.value.text('请尽快完成验证', 'Verify soon')
      : appLanguage.value.text('请尽快扫码确认', 'Scan soon');
}

_MobileQrStatusCopy _describeMobileQrStatus({
  required BuildContext context,
  required AccountPlatform platform,
  required QrPhase phase,
  required String platformName,
  required String? methodId,
  required String? methodLabel,
  required String appName,
  required QrLoginView? view,
  required String? profileName,
  required String? fallbackError,
  required bool manualCheckPending,
  required bool autoResumeChecking,
  required bool crossDevice,
  required bool autoCheck,
  required bool manualCheckJustFinished,
  required bool canFallbackWebsite,
  required bool canSwitchToWechat,
  required bool canUseQqWindow,
}) {
  final sanitizedCustom = sanitizeMobileAccountMessage(
    view?.message,
    fallback: phase == QrPhase.verifying
        ? tr(
            context,
            '正在核验账号信息并保存凭据',
            'Verifying account and saving credentials',
          )
        : tr(context, '登录状态核验异常，请重试', 'Could not verify sign-in. Try again.'),
  );
  final hasCustom = sanitizedCustom != null && sanitizedCustom.isNotEmpty;
  final isQq = platform == AccountPlatform.qq;
  final isWechat = isQq && methodId == 'wechat';
  final pollCount = view?.pollCount ?? 0;
  final checking =
      view?.checking == true &&
      (view?.manualCheck == true || view?.needsVerification == true);
  final retrying = view?.retrying == true;
  final needsVerification = view?.needsVerification == true;
  final verificationOpen = view?.verificationOpen == true;

  return switch (phase) {
    QrPhase.preparing => _MobileQrStatusCopy(
      liveBadgeLabel: tr(context, '正在获取二维码…', 'Getting QR code…'),
      liveBadgeIcon: Icons.hourglass_top_rounded,
      liveBadgeTone: MobileTone.neutral,
      headline: tr(context, '正在准备登录二维码…', 'Preparing QR code…'),
      subtitle: tr(context, '请稍候片刻', 'Just a moment'),
      tone: MobileTone.neutral,
    ),
    QrPhase.waiting => () {
      final (badgeLabel, badgeIcon, badgeTone) = retrying
          ? (
              pollCount > 0
                  ? tr(
                      context,
                      '网络波动 · 自动重试（已查 $pollCount 次）',
                      'Retrying · $pollCount checks',
                    )
                  : tr(
                      context,
                      '网络波动 · 正在自动重试',
                      'Connection unstable · Retrying',
                    ),
              Icons.sync_problem_rounded,
              MobileTone.warning,
            )
          : autoResumeChecking && (checking || manualCheckPending)
          ? (
              tr(context, '已返回 · 自动检查原码中…', 'Returned · Auto-checking…'),
              Icons.sync_rounded,
              MobileTone.accent,
            )
          : checking || manualCheckPending
          ? (
              pollCount > 0
                  ? tr(
                      context,
                      '正在检查当前码（已查 $pollCount 次）…',
                      'Checking code · $pollCount checks',
                    )
                  : tr(context, '正在检查扫码状态…', 'Checking scan status…'),
              Icons.sync_rounded,
              MobileTone.accent,
            )
          : manualCheckJustFinished
          ? (
              tr(
                context,
                '已检查当前码 · 暂未收到扫码',
                'Checked ($pollCount) · No scan yet',
              ),
              Icons.radar_rounded,
              MobileTone.warning,
            )
          : (
              tr(
                context,
                '等待扫码 · ${_expiryCaption(view?.expiresAt)}',
                'Waiting · ${_expiryCaption(view?.expiresAt)}',
              ),
              Icons.qr_code_scanner_rounded,
              MobileTone.neutral,
            );
      final defaultSubtitle = retrying
          ? tr(
              context,
              '当前二维码仍有效，正在自动重试。',
              'Code is still valid. Retrying automatically.',
            )
          : crossDevice
          ? tr(
              context,
              '用另一台设备上的 $appName 扫码确认。',
              'Scan and confirm with $appName on another device.',
            )
          : manualCheckJustFinished
          ? tr(
              context,
              '暂未收到扫码，请在 $appName 相册扫码确认后再检查。',
              'No scan yet. Scan the saved code in $appName, confirm, then check again.',
            )
          : !autoCheck
          ? tr(
              context,
              '保存后在 $appName 相册扫码，返回点检查。',
              'Save, scan from gallery in $appName, then tap Check here.',
            )
          : tr(
              context,
              '保存二维码后在 $appName 相册扫码，返回自动检查。',
              'Save QR, scan from gallery in $appName, then return to auto-check.',
            );
      return _MobileQrStatusCopy(
        liveBadgeLabel: badgeLabel,
        liveBadgeIcon: badgeIcon,
        liveBadgeTone: badgeTone,
        headline: tr(
          context,
          '使用 $appName 扫码并确认',
          'Scan & confirm with $appName',
        ),
        subtitle: hasCustom ? sanitizedCustom : defaultSubtitle,
        tone: retrying || manualCheckJustFinished
            ? MobileTone.warning
            : MobileTone.neutral,
      );
    }(),
    QrPhase.scanned => () {
      if (view?.awaitingSession == true) {
        return _MobileQrStatusCopy(
          liveBadgeLabel: tr(context, '手机已确认', 'Confirmed'),
          liveBadgeIcon: Icons.check_circle_outline_rounded,
          liveBadgeTone: MobileTone.accent,
          headline: tr(context, '正在等待平台签发会话', 'Waiting for login session'),
          subtitle: tr(
            context,
            '无需重新扫码，收到会话后会自动核验曲库账号。',
            'No need to scan again — verifying your account automatically.',
          ),
          tone: MobileTone.accent,
        );
      }
      if (needsVerification) {
        final isSubmitting = !verificationOpen && checking;
        return _MobileQrStatusCopy(
          liveBadgeLabel: isSubmitting
              ? tr(context, '正在提交验证结果…', 'Submitting verification…')
              : verificationOpen
              ? tr(context, '验证窗口已打开 · 等待完成', 'Verification window open')
              : tr(context, '需要安全验证（8821）', 'Security check required (8821)'),
          liveBadgeIcon: isSubmitting
              ? Icons.sync_rounded
              : verificationOpen
              ? Icons.verified_user_rounded
              : Icons.gpp_maybe_rounded,
          liveBadgeTone: isSubmitting || verificationOpen
              ? MobileTone.accent
              : MobileTone.warning,
          headline: isSubmitting
              ? tr(context, '正在提交网易云安全验证…', 'Submitting NetEase check…')
              : verificationOpen
              ? tr(context, '请在验证窗口中完成验证', 'Complete check in window')
              : tr(context, '网易云要求完成安全验证', 'NetEase verification needed'),
          subtitle: hasCustom
              ? sanitizedCustom
              : tr(
                  context,
                  '通过网易易盾交互验证后将继续当前二维码登录，无需重新扫码。',
                  'Pass Yidun verification to continue with the current code.',
                ),
          guidanceNote: tr(
            context,
            '验证期间仍受原码有效时限约束；如遇风控限制可点击「改用官网登录」。',
            'Original code expiry still applies. Use website sign-in if blocked.',
          ),
          tone: isSubmitting || verificationOpen
              ? MobileTone.accent
              : MobileTone.warning,
        );
      }
      return _MobileQrStatusCopy(
        liveBadgeLabel: retrying
            ? tr(
                context,
                '网络波动 · 等待确认（已查 $pollCount 次）',
                'Retrying · $pollCount checks',
              )
            : checking || manualCheckPending
            ? tr(context, '已扫码 · 正在检查确认结果…', 'Scanned · Checking…')
            : manualCheckJustFinished
            ? tr(
                context,
                '刚已检查原码（已查 $pollCount 次）· 待确认',
                'Checked ($pollCount) · Awaiting confirm',
              )
            : tr(context, '已扫码 · 等待确认', 'Scanned · Confirm login'),
        liveBadgeIcon: retrying
            ? Icons.sync_problem_rounded
            : Icons.check_circle_outline_rounded,
        liveBadgeTone: retrying ? MobileTone.warning : MobileTone.accent,
        headline: tr(context, '已扫码，请在 $appName 点击确认', 'Confirm in $appName'),
        subtitle: hasCustom
            ? sanitizedCustom
            : tr(
                context,
                '在 $appName 点击“确认登录”后切回应用将自动完成，也可点下方立即检查当前码。',
                'Tap confirm in $appName and return here, or check the current code now.',
              ),
        tone: retrying ? MobileTone.warning : MobileTone.accent,
      );
    }(),
    QrPhase.verifying => () {
      if (isQq &&
          !isWechat &&
          hasCustom &&
          sanitizedCustom.contains('QQ 互联') &&
          sanitizedCustom.contains('窗口')) {
        return _MobileQrStatusCopy(
          liveBadgeLabel: tr(
            context,
            '已扫码 · 等待 QQ 互联授权',
            'Awaiting QQ Connect',
          ),
          liveBadgeIcon: Icons.open_in_new_rounded,
          liveBadgeTone: MobileTone.secondary,
          headline: tr(context, '请在官方授权页确认', 'Approve in QQ Connect'),
          subtitle: sanitizedCustom,
          tone: MobileTone.secondary,
          verifyingOverlayLabel: tr(context, '等待 QQ 互联', 'QQ Connect'),
        );
      }
      final isSaving =
          hasCustom &&
          (sanitizedCustom.contains('保存') ||
              sanitizedCustom.contains('凭据') ||
              sanitizedCustom.contains('钥匙串'));
      return _MobileQrStatusCopy(
        liveBadgeLabel: isSaving
            ? tr(context, '正在保存本机凭据…', 'Saving credentials…')
            : tr(context, '已确认 · 正在核验账号', 'Confirmed · Verifying'),
        liveBadgeIcon: isSaving
            ? Icons.key_rounded
            : Icons.verified_user_rounded,
        liveBadgeTone: MobileTone.accent,
        headline: isSaving
            ? tr(context, '正在安全保存凭据…', 'Saving credentials…')
            : tr(context, '正在核验本人账号…', 'Verifying account…'),
        subtitle: isSaving
            ? tr(
                context,
                '正在将登录会话写入${mobileCredentialStoreLabel(context)}',
                'Writing session to ${mobileCredentialStoreLabel(context)}',
              )
            : (hasCustom
                  ? sanitizedCustom
                  : tr(context, '确认已收到，正在核验账号资料', 'Verifying your profile')),
        tone: MobileTone.accent,
        verifyingOverlayLabel: isSaving
            ? tr(context, '保存凭据…', 'Saving…')
            : tr(context, '正在核验…', 'Verifying…'),
      );
    }(),
    QrPhase.confirmed => _MobileQrStatusCopy(
      liveBadgeLabel: tr(context, '已核验并保存', 'Verified & saved'),
      liveBadgeIcon: Icons.check_circle_rounded,
      liveBadgeTone: MobileTone.success,
      headline: tr(context, '登录成功', 'Signed in'),
      subtitle: profileName != null && profileName.trim().isNotEmpty
          ? tr(context, '欢迎，$profileName', 'Welcome, $profileName')
          : tr(context, '已连接到 $platformName', 'Connected to $platformName'),
      tone: MobileTone.success,
    ),
    QrPhase.expired => _MobileQrStatusCopy(
      liveBadgeLabel: pollCount > 0
          ? tr(
              context,
              '已过期（已查 $pollCount 次 · 未登录）',
              'Expired ($pollCount checks)',
            )
          : tr(context, '二维码已过期 · 未登录', 'Expired · Signed out'),
      liveBadgeIcon: Icons.timer_off_rounded,
      liveBadgeTone: MobileTone.warning,
      headline: tr(context, '当前二维码已过期', 'QR code expired'),
      subtitle: hasCustom
          ? sanitizedCustom
          : tr(
              context,
              '旧二维码已失效，请点击刷新获取新一轮二维码（需重新保存）。',
              'Refresh for a new QR code and save it again.',
            ),
      guidanceNote: canFallbackWebsite
          ? tr(
              context,
              '可刷新重新扫码，或改用官网登录后手动同步。',
              'Refresh the code or sign in on the website and sync.',
            )
          : null,
      tone: MobileTone.warning,
    ),
    QrPhase.cancelled => _MobileQrStatusCopy(
      liveBadgeLabel: tr(context, '本次扫码已取消', 'Scan canceled'),
      liveBadgeIcon: Icons.cancel_outlined,
      liveBadgeTone: MobileTone.neutral,
      headline: tr(context, '登录已取消', 'Sign-in canceled'),
      subtitle: hasCustom
          ? sanitizedCustom
          : tr(context, '如需继续，请重新获取二维码。', 'Get a new code to sign in.'),
      tone: MobileTone.neutral,
    ),
    QrPhase.failed => () {
      final detail = hasCustom
          ? sanitizedCustom
          : (sanitizeMobileAccountMessage(
                  fallbackError,
                  fallback: tr(
                    context,
                    '扫码登录未完成，请重试',
                    'QR sign-in incomplete. Try again.',
                  ),
                ) ??
                tr(context, '网络异常，请重试', 'Network error. Try again.'));
      if (canUseQqWindow && !isWechat) {
        final reauth = detail.contains('QQ 互联要求重新登录');
        if (reauth ||
            detail.contains('无法加载 QQ 互联授权页面') ||
            detail.contains('无法加载 QQ 授权页面')) {
          return _MobileQrStatusCopy(
            liveBadgeLabel: tr(
              context,
              '授权未完成 · 未登录',
              'Access incomplete · Signed out',
            ),
            liveBadgeIcon: reauth
                ? Icons.open_in_new_rounded
                : Icons.wifi_off_rounded,
            liveBadgeTone: MobileTone.warning,
            headline: reauth
                ? tr(context, 'QQ 互联要求重新登录', 'QQ Connect needs a fresh login')
                : tr(context, 'QQ 授权页未能加载', 'QQ authorization failed'),
            subtitle: reauth
                ? tr(
                    context,
                    '请用同一 QQ 改用「官方 QQ 扫码」，确认后会自动读取曲库。',
                    'Use official QQ sign-in with the same QQ account to auto-sync your library.',
                  )
                : tr(
                    context,
                    '请检查网络后重试，或改用官方 QQ 扫码。',
                    'Check your connection or use official QQ sign-in.',
                  ),
            guidanceNote: canSwitchToWechat
                ? tr(
                    context,
                    '微信扫码可能会登录到不同的 QQ 音乐账号。',
                    'WeChat may use a different QQ Music account.',
                  )
                : null,
            tone: MobileTone.warning,
            failureKind: _QrFailureKind.qqConsent,
            prioritizeQqWindow: reauth,
          );
        }
      }
      final qqCb = _isQqCallbackFailure(
        platform: platform,
        phase: phase,
        methodId: methodId,
        detail: detail,
        rawDetail: view?.message ?? fallbackError,
      );
      final kind = _classifyFailure(detail, qqCallback: qqCb);
      final guidance = canUseQqWindow
          ? (canSwitchToWechat
                ? tr(
                    context,
                    '用同一 QQ 在官方扫码页确认即可自动读取曲库；微信可能对应不同账号。',
                    'Official QQ sign-in syncs the same QQ account; WeChat may use another account.',
                  )
                : tr(
                    context,
                    '也可改用官方 QQ 扫码，确认后自动读取曲库。',
                    'Try official QQ sign-in to sync automatically.',
                  ))
          : canSwitchToWechat
          ? tr(
              context,
              '也可改用微信扫码（注意可能对应不同账号）。',
              'WeChat QR is also available (may link a different account).',
            )
          : platform == AccountPlatform.soda &&
                kind == _QrFailureKind.verification
          ? tr(
              context,
              '若手机提示无法访问，请刷新二维码并在已登录的抖音 App 扫一扫中识别。',
              'Refresh the code and scan from inside a signed-in Douyin app.',
            )
          : canFallbackWebsite
          ? tr(
              context,
              '可重试扫码，或改用官网登录后手动同步。',
              'Retry QR sign-in or sign in on the website and sync manually.',
            )
          : null;
      return switch (kind) {
        _QrFailureKind.security => _MobileQrStatusCopy(
          liveBadgeLabel: tr(context, '安全校验提示 · 未登录', 'Security check'),
          liveBadgeIcon: Icons.gpp_maybe_rounded,
          liveBadgeTone: MobileTone.warning,
          headline: tr(context, '需要额外安全验证', 'Additional verification needed'),
          subtitle: detail,
          guidanceNote: guidance,
          tone: MobileTone.warning,
          failureKind: kind,
          prioritizeQqWindow: qqCb && canUseQqWindow,
        ),
        _QrFailureKind.timeout => _MobileQrStatusCopy(
          liveBadgeLabel: tr(context, '请求超时 · 未登录', 'Timed out'),
          liveBadgeIcon: Icons.timer_off_rounded,
          liveBadgeTone: MobileTone.warning,
          headline: tr(context, '检查超时，未完成登录', 'Sign-in timed out'),
          subtitle: detail,
          guidanceNote: guidance,
          tone: MobileTone.warning,
          failureKind: kind,
          prioritizeQqWindow: qqCb && canUseQqWindow,
        ),
        _QrFailureKind.network => _MobileQrStatusCopy(
          liveBadgeLabel: tr(context, '网络异常 · 未登录', 'Network error'),
          liveBadgeIcon: Icons.wifi_off_rounded,
          liveBadgeTone: MobileTone.danger,
          headline: tr(context, '网络连接异常', 'Network connection failed'),
          subtitle: detail,
          guidanceNote: guidance,
          tone: MobileTone.danger,
          failureKind: kind,
          prioritizeQqWindow: qqCb && canUseQqWindow,
        ),
        _ => _MobileQrStatusCopy(
          liveBadgeLabel: tr(context, '核验未通过 · 未登录', 'Verification failed'),
          liveBadgeIcon: Icons.error_outline_rounded,
          liveBadgeTone: MobileTone.danger,
          headline: tr(context, '扫码登录未完成', 'Sign-in incomplete'),
          subtitle: detail,
          guidanceNote: guidance,
          tone: MobileTone.danger,
          failureKind: kind,
          prioritizeQqWindow: qqCb && canUseQqWindow,
        ),
      };
    }(),
  };
}
