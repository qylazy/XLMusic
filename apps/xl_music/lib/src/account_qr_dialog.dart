import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

import 'package:qr_flutter/qr_flutter.dart';

import 'account_ui.dart';
import 'accounts.dart' hide AccountPage;
import 'design.dart';
import 'motion.dart';

/// Opens the focused in-app QR login dialog for [platform].
///
/// Returns `true` when the platform finishes authorization and `false` when the
/// user cancels or dismisses the dialog.
Future<bool> showAccountQrLoginDialog(
  BuildContext context, {
  required AccountController controller,
  required AccountPlatform platform,
  String? initialMethod,
  VoidCallback? onFallbackToWebsite,
  VoidCallback? onSwitchToQqWindow,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => AccountQrLoginDialog(
      controller: controller,
      platform: platform,
      initialMethod: initialMethod,
      onFallbackToWebsite: onFallbackToWebsite,
      onSwitchToQqWindow: onSwitchToQqWindow,
    ),
  );
  return result == true;
}

/// Folia-inspired in-app QR login dialog with dual-theme styling, responsive
/// compact/desktop layouts, method switching, same-QR manual status checks,
/// interactive security-verification waiting mode, website fallback routing,
/// stale-attempt isolation, route-safe completion, and guaranteed cancellation
/// on any dismissal path.
class AccountQrLoginDialog extends StatefulWidget {
  const AccountQrLoginDialog({
    required this.controller,
    required this.platform,
    this.initialMethod,
    this.onFallbackToWebsite,
    this.onSwitchToQqWindow,
    super.key,
  });

  final AccountController controller;
  final AccountPlatform platform;
  final String? initialMethod;
  final VoidCallback? onFallbackToWebsite;
  final VoidCallback? onSwitchToQqWindow;

  @override
  State<AccountQrLoginDialog> createState() => _AccountQrLoginDialogState();
}

class _AccountQrLoginDialogState extends State<AccountQrLoginDialog> {
  String? _selectedMethod;
  int _attempt = 0;
  bool _completed = false;
  bool _pendingSuccessPop = false;
  bool _dismissed = false;
  bool _ownsLogin = false;
  bool _localCancelled = false;
  bool _manualCheckRequested = false;
  bool _manualCheckPending = false;
  bool _verificationTapLocked = false;
  int _manualCheckBaselinePolls = 0;
  int? _manualCheckFinishedPolls;
  String? _localError;
  QrLoginView? _supersededView;
  QrLoginView? _displayedView;
  ModalRoute<dynamic>? _dialogRoute;
  Animation<double>? _secondaryAnimation;

  @override
  void initState() {
    super.initState();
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
      _localError = tr(context, '当前平台暂不支持扫码登录', 'QR sign-in unavailable');
    }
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
    widget.controller.removeListener(_onControllerChanged);
    if (!_dismissed && !_completed && _ownsLogin) {
      _ownsLogin = false;
      widget.controller.cancelLogin(widget.platform);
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

  void _onControllerChanged() {
    if (!mounted || _dismissed) return;
    final current = widget.controller.qrLogin(widget.platform);
    // Other platforms may restore sessions while this dialog is open.
    // Ignore those notifications even if the background poll count changed.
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
        _manualCheckFinishedPolls = null;
      } else if (current.checking) {
        _manualCheckPending = false;
      } else if (current.pollCount > _manualCheckBaselinePolls) {
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _manualCheckFinishedPolls = current.pollCount;
      } else if (current.retrying) {
        _manualCheckRequested = false;
        _manualCheckPending = false;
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
    final route = _dialogRoute ?? ModalRoute.of(context);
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
      _verificationTapLocked = false;
      _manualCheckBaselinePolls = 0;
      _manualCheckFinishedPolls = null;
      _supersededView = previous;
    });

    try {
      await widget.controller.startQrLogin(widget.platform, method: method);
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
        _tryCompletePop();
        return;
      }
      setState(() {
        _supersededView = null;
        _manualCheckRequested = false;
        _manualCheckPending = false;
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
          _localCancelled = true;
        });
        return;
      }
      setState(() {
        _supersededView = null;
        _manualCheckRequested = false;
        _manualCheckPending = false;
        _localError = _sanitizeQrMessage(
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
        _localError = tr(
          context,
          '扫码登录出现异常，请重试',
          'QR sign-in failed. Try again.',
        );
      });
    }
  }

  void _cancelOrClose() {
    if (_completed) {
      _tryCompletePop();
      return;
    }
    if (_dismissed) return;
    _invalidateOnExit();
    if (!mounted) return;
    final route = _dialogRoute ?? ModalRoute.of(context);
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

  void _requestCheck() {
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
      _manualCheckBaselinePolls = view.pollCount;
      _manualCheckFinishedPolls = null;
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
    final route = _dialogRoute ?? ModalRoute.of(context);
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
    final route = _dialogRoute ?? ModalRoute.of(context);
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
    unawaited(_startAttempt(method));
  }

  void _handleRefreshShortcut() {
    if (_dismissed || _completed) return;
    final view = _activeView();
    final phase = _effectivePhase();
    if (phase == QrPhase.scanned && view?.needsVerification == true) {
      return;
    }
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
    final p = context.palette;
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.width < 700 || screen.height < 520;

    final state = widget.controller.state(widget.platform);
    final caps = state.capabilities;
    final meta = AccountPlatformMeta.of(widget.platform);
    final tint = meta.tint(p);
    final methods = widget.controller.qrMethods(widget.platform);
    final selectedMethod =
        _selectedMethod ?? (methods.isNotEmpty ? methods.keys.first : null);
    final methodLabel = selectedMethod != null ? methods[selectedMethod] : null;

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
        !_isQqWechatMethod(widget.platform, selectedMethod, methodLabel) &&
        methods.containsKey('wechat');
    final canFallbackWebsite =
        caps.canOpenWebsite &&
        (isNeedsVerification ||
            phase == QrPhase.failed ||
            (phase == QrPhase.expired &&
                _isSecurityVerificationMessage(view?.message)));

    final canUseQqWindow =
        widget.platform == AccountPlatform.qq &&
        widget.onSwitchToQqWindow != null;
    final statusCopy = _describeQrStatus(
      canUseQqWindow: canUseQqWindow,
      platform: widget.platform,
      phase: phase,
      platformName: caps.name,
      methodId: selectedMethod,
      methodLabel: methodLabel,
      view: view,
      profileName: state.profile?.name,
      fallbackError: _localError,
      manualCheckPending: _manualCheckPending,
      manualCheckJustFinished:
          _manualCheckFinishedPolls != null &&
          view != null &&
          view.pollCount == _manualCheckFinishedPolls &&
          !isChecking &&
          !isRetrying,
      canFallbackWebsite: canFallbackWebsite,
      canSwitchToWechat: canSwitchToWechat,
    );
    final qqConsentRecovery =
        statusCopy.failureKind == _QrFailureKind.qqConsent;
    final displayMethods = <String, String>{
      if (widget.platform == AccountPlatform.qq && methods.containsKey('qq'))
        'qq': tr(context, '手机 QQ 扫码', 'QQ mobile QR'),
      for (final entry in methods.entries)
        if (widget.platform != AccountPlatform.qq || entry.key != 'qq')
          entry.key: _displayMethodLabel(
            platform: widget.platform,
            methodId: entry.key,
            rawLabel: entry.value,
          ),
    };
    final displayMethodLabel = selectedMethod != null
        ? displayMethods[selectedMethod]
        : null;
    final headerSubtitle =
        widget.platform == AccountPlatform.qq &&
            (phase == QrPhase.verifying || qqConsentRecovery)
        ? tr(context, '应用内扫码 · 手机已确认', 'Confirmed on phone')
        : isNeedsVerification
        ? tr(
            context,
            '网易易盾官方交互验证 · 通过后继续当前码',
            'Complete NetEase Yidun verification to continue with this code.',
          )
        : _headerSubtitle(
            platform: widget.platform,
            methodId: selectedMethod,
            methodLabel: displayMethodLabel ?? methodLabel,
          );

    final qrSize = compact ? 156.0 : 204.0;

    final Widget qrSurface = isNeedsVerification
        ? _QrVerificationCard(
            key: ValueKey('qr-verification-card-${widget.platform.name}'),
            size: qrSize,
            compact: compact,
            brandTint: tint,
            verificationOpen: isVerificationOpen,
            submitting: isVerificationSubmitting,
            expiresAt: view?.expiresAt,
          )
        : _QrCodeCard(
            key: ValueKey('qr-code-box-${widget.platform.name}'),
            size: qrSize,
            phase: phase,
            view: view,
            brandTint: tint,
            failureKind: statusCopy.failureKind,
            verifyingLabel: statusCopy.verifyingOverlayLabel,
            onRefresh: canRefresh ? _refresh : null,
          );

    final methodBar =
        displayMethods.length > 1 &&
            !isNeedsVerification &&
            phase != QrPhase.verifying &&
            phase != QrPhase.confirmed
        ? _QrMethodSwitcher(
            methods: displayMethods,
            selectedId: selectedMethod,
            enabled: canSwitchMethod,
            onSelect: _selectMethod,
          )
        : null;

    final statusSection = _QrStatusBlock(
      liveBadgeLabel: statusCopy.liveBadgeLabel,
      liveBadgeIcon: statusCopy.liveBadgeIcon,
      liveBadgeTone: statusCopy.liveBadgeTone,
      headline: statusCopy.headline,
      subtitle: statusCopy.subtitle,
      guidanceNote: statusCopy.guidanceNote,
      tone: statusCopy.tone,
      centered: !compact || qqConsentRecovery,
      allowMultilineSubtitle: statusCopy.preserveFullSubtitle,
    );

    final actionSection = _QrActionRow(
      phase: phase,
      failureKind: statusCopy.failureKind,
      prioritizeQqWindow: statusCopy.prioritizeQqWindow,
      needsVerification: isNeedsVerification,
      verificationOpen: isVerificationOpen,
      verificationSubmitting: isVerificationSubmitting,
      canRequestVerification: canRequestVerification,
      canFallbackWebsite: canFallbackWebsite && !qqConsentRecovery,
      canSwitchToWechat: canSwitchToWechat,
      checking: isChecking,
      retrying: isRetrying,
      pollCount: pollCount,
      canCheck: canCheck,
      canRefresh: canRefresh,
      centered: !compact || qqConsentRecovery,
      onCheck: _requestCheck,
      onRequestVerification: _requestVerification,
      onFallbackWebsite: _fallbackToWebsite,
      onSwitchToQqWindow: canUseQqWindow ? _switchToQqWindow : null,
      onSwitchToWechat: () => _selectMethod('wechat'),
      onRefresh: _refresh,
      onCancel: _cancelOrClose,
      onDone: _tryCompletePop,
    );

    final showQqWindowSwitch =
        canUseQqWindow &&
        phase != QrPhase.failed &&
        phase != QrPhase.confirmed &&
        phase != QrPhase.verifying &&
        !isNeedsVerification;

    final qqWindowSwitchLink = showQqWindowSwitch
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Align(
              alignment: compact ? Alignment.centerLeft : Alignment.center,
              child: TextButton.icon(
                key: const ValueKey('qr-switch-qq-window-button'),
                style: TextButton.styleFrom(
                  foregroundColor: p.accentSecondary,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  textStyle: const TextStyle(
                    fontFamily: 'PingFang SC',
                    fontFamilyFallback: musicFontFallback,
                    fontSize: 11.6,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: _switchToQqWindow,
                icon: const Icon(Icons.open_in_new_rounded, size: 14),
                label: Text(
                  tr(
                    context,
                    '改用官方 QQ 扫码 · 自动读取曲库',
                    'Use QQ QR and sync library',
                  ),
                ),
              ),
            ),
          )
        : null;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _invalidateOnExit();
        }
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          SingleActivator(
            LogicalKeyboardKey.keyR,
            meta: !Platform.isWindows,
            control: Platform.isWindows,
          ): _handleRefreshShortcut,
          const SingleActivator(LogicalKeyboardKey.f5): _handleRefreshShortcut,
        },
        child: Focus(
          autofocus: true,
          child: Dialog(
            key: ValueKey('qr-login-dialog-${widget.platform.name}'),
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
                maxWidth: compact ? 580 : 468,
                maxHeight: (screen.height - (compact ? 24 : 48)).clamp(
                  240.0,
                  680.0,
                ),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AmbientAura(
                      color: tint,
                      secondaryColor: p.accent,
                      alignment: const Alignment(-0.4, -1.25),
                      radius: 1.35,
                      intensity: p.isDark ? 0.14 : 0.08,
                    ),
                  ),
                  SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      compact ? 18 : 24,
                      compact ? 14 : 18,
                      compact ? 18 : 24,
                      compact ? 16 : 22,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Header: brand badge + platform & method name + close button
                        Row(
                          children: [
                            AccountPlatformIcon(
                              platform: widget.platform,
                              size: 34,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr(
                                      context,
                                      '${caps.name}扫码登录',
                                      '${caps.name} QR sign-in',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: compact ? 15 : 16,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.25,
                                      color: p.ink,
                                    ),
                                  ),
                                  if (headerSubtitle != null &&
                                      headerSubtitle.isNotEmpty)
                                    Text(
                                      headerSubtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.8,
                                        fontWeight: FontWeight.w500,
                                        color: p.muted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('qr-close-button'),
                              tooltip: _completed
                                  ? tr(context, '完成并关闭', 'Done')
                                  : tr(
                                      context,
                                      '关闭并取消扫码（Esc）',
                                      'Cancel scan (Esc)',
                                    ),
                              visualDensity: VisualDensity.compact,
                              onPressed: _cancelOrClose,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 19,
                                color: p.muted,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: compact ? 12 : 16),
                        if (qqConsentRecovery) ...[
                          statusSection,
                          const SizedBox(height: 16),
                          actionSection,
                        ] else if (compact)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              qrSurface,
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (methodBar != null) ...[
                                      methodBar,
                                      const SizedBox(height: 10),
                                    ],
                                    statusSection,
                                    const SizedBox(height: 12),
                                    actionSection,
                                    ?qqWindowSwitchLink,
                                  ],
                                ),
                              ),
                            ],
                          )
                        else
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              if (methodBar != null) ...[
                                methodBar,
                                const SizedBox(height: 14),
                              ],
                              qrSurface,
                              const SizedBox(height: 14),
                              statusSection,
                              const SizedBox(height: 16),
                              actionSection,
                              ?qqWindowSwitchLink,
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

enum _QrFailureKind {
  none,
  security,
  timeout,
  network,
  verification,
  qqConsent,
}

final class _QrStatusCopy {
  const _QrStatusCopy({
    required this.liveBadgeLabel,
    required this.liveBadgeIcon,
    required this.liveBadgeTone,
    required this.headline,
    required this.tone,
    this.subtitle,
    this.guidanceNote,
    this.preserveFullSubtitle = false,
    this.failureKind = _QrFailureKind.none,
    this.prioritizeQqWindow = false,
    this.verifyingOverlayLabel,
  });

  final String liveBadgeLabel;
  final IconData liveBadgeIcon;
  final AccountBadgeTone liveBadgeTone;
  final String headline;
  final String? subtitle;
  final String? guidanceNote;
  final AccountBadgeTone tone;
  final bool preserveFullSubtitle;
  final _QrFailureKind failureKind;
  final bool prioritizeQqWindow;
  final String? verifyingOverlayLabel;
}

final RegExp _sensitiveOrRawExceptionPattern = RegExp(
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

String? _sanitizeQrMessage(String? raw, {required String fallback}) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  if (_sensitiveOrRawExceptionPattern.hasMatch(trimmed)) {
    return fallback;
  }
  if (trimmed.contains('\n')) {
    final firstLine = trimmed
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    if (firstLine.isEmpty ||
        _sensitiveOrRawExceptionPattern.hasMatch(firstLine)) {
      return fallback;
    }
    return firstLine;
  }
  return trimmed;
}

bool _isSecurityVerificationMessage(String? text) {
  if (text == null || text.isEmpty) return false;
  const securityKeywords = [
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
  for (final keyword in securityKeywords) {
    if (text.contains(keyword)) return true;
  }
  return false;
}

final RegExp _qqCallbackDiagCodePattern = RegExp(r'\bQ0[1-9]\b');

bool _isQqConnectCallbackFailure({
  required AccountPlatform platform,
  required QrPhase phase,
  required String? methodId,
  required String? methodLabel,
  required String detail,
  String? rawDetail,
}) {
  if (platform != AccountPlatform.qq || phase != QrPhase.failed) return false;
  if (_isQqWechatMethod(platform, methodId, methodLabel)) return false;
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
  for (final keyword in keywords) {
    if (combined.contains(keyword)) return true;
  }
  return _qqCallbackDiagCodePattern.hasMatch(combined);
}

_QrFailureKind _classifyQrFailure(
  String detail, {
  bool isQqConnectCallbackFailure = false,
}) {
  if (!isQqConnectCallbackFailure && _isSecurityVerificationMessage(detail)) {
    return _QrFailureKind.security;
  }
  if (detail.contains('超时')) {
    return _QrFailureKind.timeout;
  }
  if (detail.contains('网络') ||
      detail.contains('连接') ||
      detail.contains('波动') ||
      detail.contains('限流')) {
    return _QrFailureKind.network;
  }
  return _QrFailureKind.verification;
}

String _displayMethodLabel({
  required AccountPlatform platform,
  required String methodId,
  required String rawLabel,
}) {
  if (platform == AccountPlatform.qq) {
    if (methodId == 'qq') {
      return appLanguage.value.text('手机 QQ 扫码', 'QQ mobile QR');
    }
    if (methodId == 'wechat') {
      return appLanguage.value.text('微信扫码', 'WeChat QR');
    }
  }
  return rawLabel;
}

bool _isQqWechatMethod(
  AccountPlatform platform,
  String? methodId,
  String? label,
) {
  if (platform != AccountPlatform.qq) return false;
  if (methodId == 'wechat') return true;
  return label?.contains('微信') == true;
}

String? _headerSubtitle({
  required AccountPlatform platform,
  required String? methodId,
  required String? methodLabel,
}) {
  if (platform == AccountPlatform.qq) {
    return _isQqWechatMethod(platform, methodId, methodLabel)
        ? appLanguage.value.text(
            '仅限微信扫此码 · 不支持 QQ 音乐 App 直接扫',
            'Scan with WeChat, not QQ Music',
          )
        : appLanguage.value.text(
            '仅限手机 QQ 扫此码 · 不支持 QQ 音乐 App 直接扫',
            'Scan with QQ, not QQ Music',
          );
  }
  if (platform == AccountPlatform.netease) {
    return appLanguage.value.text(
      '网易云音乐 App 扫码',
      'Scan with NetEase Cloud Music',
    );
  }
  if (platform == AccountPlatform.soda) {
    return methodLabel != null && methodLabel.isNotEmpty
        ? appLanguage.value.text(
            '$methodLabel · 曲库只读',
            '$methodLabel · Read only',
          )
        : appLanguage.value.text('官方抖音扫码 · 曲库只读', 'Douyin QR · Read only');
  }
  return methodLabel;
}

_QrStatusCopy _describeQrStatus({
  required AccountPlatform platform,
  required QrPhase phase,
  required String platformName,
  required String? methodId,
  required String? methodLabel,
  required QrLoginView? view,
  required String? profileName,
  required String? fallbackError,
  required bool manualCheckPending,
  required bool manualCheckJustFinished,
  required bool canFallbackWebsite,
  required bool canSwitchToWechat,
  required bool canUseQqWindow,
}) {
  final sanitizedCustom = _sanitizeQrMessage(
    view?.message,
    fallback: phase == QrPhase.verifying
        ? appLanguage.value.text(
            '正在核验账号信息并保存凭据',
            'Verifying account and saving credentials',
          )
        : appLanguage.value.text(
            '登录状态核验异常，请重试',
            'Could not verify sign-in. Try again.',
          ),
  );
  final hasCustom = sanitizedCustom != null && sanitizedCustom.isNotEmpty;
  final isSoda = platform == AccountPlatform.soda;
  final isQq = platform == AccountPlatform.qq;
  final isQqWechat = _isQqWechatMethod(platform, methodId, methodLabel);
  final isNetease = platform == AccountPlatform.netease;
  final pollCount = view?.pollCount ?? 0;
  final checking =
      view?.checking == true &&
      (view?.manualCheck == true || view?.needsVerification == true);
  final retrying = view?.retrying == true;
  final needsVerification = view?.needsVerification == true;
  final verificationOpen = view?.verificationOpen == true;
  final hasCode =
      (view?.data?.trim().isNotEmpty == true) ||
      (view?.image != null && view!.image!.isNotEmpty);

  return switch (phase) {
    QrPhase.preparing => _QrStatusCopy(
      liveBadgeLabel: appLanguage.value.text('正在获取二维码…', 'Getting QR code…'),
      liveBadgeIcon: Icons.hourglass_top_rounded,
      liveBadgeTone: AccountBadgeTone.neutral,
      headline: appLanguage.value.text('正在准备二维码…', 'Preparing QR code…'),
      subtitle: appLanguage.value.text('请稍候片刻', 'Please wait'),
      tone: AccountBadgeTone.neutral,
    ),
    QrPhase.waiting => () {
      final (badgeLabel, badgeIcon, badgeTone) = retrying
          ? (
              checking
                  ? appLanguage.value.text(
                      '网络波动，正在自动重试检查…',
                      'Connection interrupted. Retrying…',
                    )
                  : (pollCount > 0
                        ? appLanguage.value.text(
                            '网络临时波动 · 将自动重试（已查 $pollCount 次）',
                            'Retrying · $pollCount checks',
                          )
                        : appLanguage.value.text(
                            '网络临时波动 · 将自动重试检查',
                            'Connection interrupted. Retrying…',
                          )),
              Icons.sync_problem_rounded,
              AccountBadgeTone.warm,
            )
          : checking
          ? (
              pollCount == 0
                  ? appLanguage.value.text(
                      '正在首次检查扫码状态…',
                      'Checking scan status…',
                    )
                  : appLanguage.value.text(
                      '正在检查扫码结果（已查 $pollCount 次）…',
                      'Checking scan status · $pollCount checks',
                    ),
              Icons.sync_rounded,
              AccountBadgeTone.accent,
            )
          : manualCheckPending
          ? (
              appLanguage.value.text(
                '已发起检查，正在查询原码结果…',
                'Checking the current code…',
              ),
              Icons.sync_rounded,
              AccountBadgeTone.accent,
            )
          : manualCheckJustFinished
          ? (
              appLanguage.value.text(
                '刚已检查原码（已查 $pollCount 次）· 暂未收到扫码',
                'No scan yet · $pollCount checks',
              ),
              Icons.radar_rounded,
              AccountBadgeTone.warm,
            )
          : (
              appLanguage.value.text('等待扫码', 'Waiting for scan'),
              Icons.qr_code_scanner_rounded,
              AccountBadgeTone.neutral,
            );
      final expiryText = _expiryHint(view?.expiresAt);
      final defaultSubtitle = retrying
          ? appLanguage.value.text(
              '当前二维码仍有效，可等待自动重试或点下方立即检查',
              'This code is valid. Wait or check now.',
            )
          : manualCheckJustFinished
          ? (isQq
                ? (isQqWechat
                      ? appLanguage.value.text(
                          '刚已查过当前二维码，暂未收到微信扫码记录；请使用微信扫一扫（不支持 QQ 音乐 App 直接扫）',
                          'No scan yet. Use WeChat to scan the code.',
                        )
                      : appLanguage.value.text(
                          '刚已查过当前二维码，暂未收到手机 QQ 扫码记录；请使用手机 QQ 扫一扫（不支持 QQ 音乐 App 直接扫）',
                          'No scan yet. Use QQ to scan the code.',
                        ))
                : isNetease
                ? appLanguage.value.text(
                    '刚已查过当前二维码，暂未收到扫码记录；请用网易云音乐 App 扫码确认后再点检查',
                    'Scan and confirm in NetEase Cloud Music, then check again.',
                  )
                : appLanguage.value.text(
                    '刚已查过当前二维码，暂未收到扫码或确认记录；请确认扫码后再试',
                    'Scan and confirm, then check again.',
                  ))
          : isQq
          ? appLanguage.value.text(
              '$expiryText · 手机确认后自动登录',
              '$expiryText · Confirm on your phone',
            )
          : isNetease
          ? appLanguage.value.text(
              '$expiryText · 扫码确认后自动登录，也可手动检查原码',
              '$expiryText · Confirm the scan or check now',
            )
          : isSoda
          ? appLanguage.value.text(
              '$expiryText · 请勿用相机或浏览器打开',
              '$expiryText · Use the app to scan',
            )
          : expiryText;
      return _QrStatusCopy(
        liveBadgeLabel: badgeLabel,
        liveBadgeIcon: badgeIcon,
        liveBadgeTone: badgeTone,
        headline: _waitingHeadline(
          platform: platform,
          platformName: platformName,
          methodId: methodId,
          methodLabel: methodLabel,
        ),
        subtitle: hasCustom ? sanitizedCustom : defaultSubtitle,
        tone: retrying || manualCheckJustFinished
            ? AccountBadgeTone.warm
            : AccountBadgeTone.neutral,
        preserveFullSubtitle:
            hasCustom || retrying || manualCheckJustFinished || isQq,
      );
    }(),
    QrPhase.scanned => () {
      if (view?.awaitingSession == true) {
        return _QrStatusCopy(
          liveBadgeLabel: appLanguage.value.text('手机已确认', 'Confirmed on phone'),
          liveBadgeIcon: Icons.check_circle_outline_rounded,
          liveBadgeTone: AccountBadgeTone.accent,
          headline: appLanguage.value.text(
            '正在等待平台返回登录会话',
            'Waiting for the sign-in session',
          ),
          subtitle: appLanguage.value.text(
            '不用重新扫码，收到会话后会自动验证曲库账号。',
            'Your library will be verified automatically. No need to scan again.',
          ),
          tone: AccountBadgeTone.accent,
        );
      }
      if (needsVerification) {
        final isSubmitting = !verificationOpen && checking;
        final (badgeLabel, badgeIcon, badgeTone) = isSubmitting
            ? (
                appLanguage.value.text(
                  '正在提交安全验证结果…',
                  'Submitting verification…',
                ),
                Icons.sync_rounded,
                AccountBadgeTone.accent,
              )
            : verificationOpen
            ? (
                appLanguage.value.text(
                  '验证窗口已打开 · 等待完成',
                  'Waiting for verification',
                ),
                Icons.verified_user_rounded,
                AccountBadgeTone.accent,
              )
            : (
                appLanguage.value.text('需要安全验证 · 等待发起', 'Verification needed'),
                Icons.gpp_maybe_rounded,
                AccountBadgeTone.warm,
              );
        final headline = isSubmitting
            ? appLanguage.value.text(
                '正在提交网易云安全验证…',
                'Submitting NetEase verification…',
              )
            : verificationOpen
            ? appLanguage.value.text(
                '请在验证窗口中完成安全验证',
                'Complete verification in the new window',
              )
            : appLanguage.value.text('网易云安全验证', 'NetEase verification');
        final subtitle = hasCustom
            ? sanitizedCustom
            : isSubmitting
            ? appLanguage.value.text(
                '正在向网易云音乐提交安全验证结果',
                'Submitting verification to NetEase',
              )
            : verificationOpen
            ? appLanguage.value.text(
                '网易易盾官方交互验证窗口已打开，完成验证后将自动提交并继续当前二维码。',
                'Complete Yidun verification to continue with this code.',
              )
            : appLanguage.value.text(
                '网易云音乐要求完成安全验证后才能继续当前二维码登录。',
                'Complete NetEase verification to continue.',
              );
        final expiryText = _expiryHint(view?.expiresAt, forVerification: true);
        final guidance = isSubmitting
            ? appLanguage.value.text(
                '已收到网易易盾验证结果，正在使用当前二维码提交；验证码通过后仍须平台确认（如需请在网易云音乐 App 确认），请勿重复发起验证。',
                'Verification submitted. Confirm in NetEase Cloud Music if prompted.',
              )
            : verificationOpen
            ? appLanguage.value.text(
                '已由网易易盾在原生隔离窗口弹出官方交互验证；通过后将自动继续当前码（仍须平台确认），$expiryText。',
                'Complete Yidun verification in the isolated window, then confirm. $expiryText',
              )
            : appLanguage.value.text(
                '点击「开始安全验证」将由网易易盾在原生隔离窗口弹出官方交互验证，通过后继续当前码（仍须平台确认），$expiryText。',
                'Start Yidun verification in an isolated window, then confirm. $expiryText',
              );
        return _QrStatusCopy(
          liveBadgeLabel: badgeLabel,
          liveBadgeIcon: badgeIcon,
          liveBadgeTone: badgeTone,
          headline: headline,
          subtitle: subtitle,
          guidanceNote: guidance,
          tone: isSubmitting || verificationOpen
              ? AccountBadgeTone.accent
              : AccountBadgeTone.warm,
          preserveFullSubtitle: true,
        );
      }
      final (badgeLabel, badgeIcon, badgeTone) = retrying
          ? (
              checking
                  ? appLanguage.value.text(
                      '网络波动，正在重试确认结果…',
                      'Connection interrupted. Retrying…',
                    )
                  : appLanguage.value.text(
                      '网络波动 · 等待重试确认（已查 $pollCount 次）',
                      'Retrying · $pollCount checks',
                    ),
              Icons.sync_problem_rounded,
              AccountBadgeTone.warm,
            )
          : checking || manualCheckPending
          ? (
              appLanguage.value.text('已扫码 · 正在检查确认结果…', 'Scanned · Checking…'),
              Icons.sync_rounded,
              AccountBadgeTone.accent,
            )
          : manualCheckJustFinished
          ? (
              appLanguage.value.text(
                '刚已检查原码（已查 $pollCount 次）· 等待手机确认',
                'Waiting for confirmation · $pollCount checks',
              ),
              Icons.check_circle_outline_rounded,
              AccountBadgeTone.accent,
            )
          : (
              appLanguage.value.text(
                '已扫码 · 等待手机确认',
                'Scanned · Confirm on phone',
              ),
              Icons.check_circle_outline_rounded,
              AccountBadgeTone.accent,
            );
      final scannedHeadline = isSoda
          ? appLanguage.value.text('已扫码，请在抖音 App 上确认', 'Confirm in Douyin')
          : isQq
          ? (isQqWechat
                ? appLanguage.value.text('已扫码，请在微信上确认', 'Confirm in WeChat')
                : appLanguage.value.text('已扫码，请在手机 QQ 上确认', 'Confirm in QQ'))
          : appLanguage.value.text('已扫码，请在手机上确认', 'Confirm on your phone');
      final defaultScannedSubtitle = retrying
          ? appLanguage.value.text(
              '网络临时波动，当前二维码仍有效；手机点确认后可点击下方按钮立即检查',
              'Code still valid. Confirm on your phone, then check again.',
            )
          : manualCheckJustFinished
          ? (isQq
                ? (isQqWechat
                      ? appLanguage.value.text(
                          '刚已检查原码，暂未收到确认；请在微信点击“确认登录”后再点检查',
                          'Confirm in WeChat and check again.',
                        )
                      : appLanguage.value.text(
                          '刚已检查原码，暂未收到确认；请在手机 QQ 点击“确认登录”后再点检查',
                          'Confirm in QQ and check again.',
                        ))
                : isNetease
                ? appLanguage.value.text(
                    '刚已检查原码，暂未收到确认；请在网易云音乐 App 点击确认后再点检查',
                    'Confirm in NetEase Cloud Music and check again.',
                  )
                : appLanguage.value.text(
                    '刚已检查原码，请确认已在手机上点击确认登录',
                    'Confirm sign-in on your phone.',
                  ))
          : isQq
          ? (isQqWechat
                ? appLanguage.value.text(
                    '请在微信内点击确认登录，确认后自动完成，也可点击下方按钮立即检查原码',
                    'Confirm in WeChat or check the current code.',
                  )
                : appLanguage.value.text(
                    '请在手机 QQ 内点击确认登录，确认后自动完成，也可点击下方按钮立即检查原码',
                    'Confirm in QQ or check the current code.',
                  ))
          : isNetease
          ? (!hasCode
                ? appLanguage.value.text(
                    '安全验证已提交，仍须平台确认；请在网易云音乐 App 点击确认，或点下方检查结果',
                    'Verification sent. Confirm in NetEase Cloud Music or check now.',
                  )
                : appLanguage.value.text(
                    '请在网易云音乐 App 上点击确认，确认后自动完成，也可点击下方按钮立即检查原码',
                    'Confirm in NetEase Cloud Music or check now.',
                  ))
          : appLanguage.value.text(
              '在手机上确认后会自动完成，也可点击下方按钮立即检查原码',
              'Confirm on your phone or check now.',
            );
      return _QrStatusCopy(
        liveBadgeLabel: badgeLabel,
        liveBadgeIcon: badgeIcon,
        liveBadgeTone: badgeTone,
        headline: scannedHeadline,
        subtitle: hasCustom ? sanitizedCustom : defaultScannedSubtitle,
        tone: retrying ? AccountBadgeTone.warm : AccountBadgeTone.accent,
        preserveFullSubtitle: true,
      );
    }(),
    QrPhase.verifying => () {
      if (isQq &&
          !isQqWechat &&
          hasCustom &&
          sanitizedCustom.contains('QQ 互联') &&
          sanitizedCustom.contains('窗口')) {
        return _QrStatusCopy(
          liveBadgeLabel: appLanguage.value.text(
            '已扫码 · 等待授权',
            'Scanned · Awaiting access',
          ),
          liveBadgeIcon: Icons.open_in_new_rounded,
          liveBadgeTone: AccountBadgeTone.secondary,
          headline: appLanguage.value.text(
            '请在官方窗口确认授权',
            'Approve access in the browser',
          ),
          subtitle: sanitizedCustom,
          tone: AccountBadgeTone.secondary,
          preserveFullSubtitle: true,
          verifyingOverlayLabel: appLanguage.value.text(
            '等待 QQ 互联',
            'Waiting for QQ Connect',
          ),
        );
      }
      final isSaving =
          hasCustom &&
          (sanitizedCustom.contains('保存') || sanitizedCustom.contains('钥匙串'));
      return _QrStatusCopy(
        liveBadgeLabel: isSaving
            ? appLanguage.value.text('正在保存凭据…', 'Saving credentials…')
            : appLanguage.value.text(
                '已确认 · 正在核验账号',
                'Confirmed · Verifying account',
              ),
        liveBadgeIcon: isSaving
            ? Icons.key_rounded
            : Icons.verified_user_rounded,
        liveBadgeTone: AccountBadgeTone.accent,
        headline: isSaving
            ? appLanguage.value.text('正在保存登录凭据…', 'Saving sign-in credentials…')
            : appLanguage.value.text('正在核验登录…', 'Verifying sign-in…'),
        subtitle: hasCustom
            ? sanitizedCustom
            : appLanguage.value.text(
                '确认已收到，正在核验账号信息',
                'Verifying your account',
              ),
        tone: AccountBadgeTone.accent,
        preserveFullSubtitle: true,
        verifyingOverlayLabel: isSaving
            ? appLanguage.value.text('保存凭据…', 'Saving credentials…')
            : appLanguage.value.text('正在核验…', 'Verifying…'),
      );
    }(),
    QrPhase.confirmed => _QrStatusCopy(
      liveBadgeLabel: appLanguage.value.text('已验证并保存', 'Verified and saved'),
      liveBadgeIcon: Icons.check_circle_rounded,
      liveBadgeTone: AccountBadgeTone.accent,
      headline: appLanguage.value.text('登录成功', 'Signed in'),
      subtitle: profileName != null && profileName.isNotEmpty
          ? appLanguage.value.text('欢迎，$profileName', 'Welcome, $profileName')
          : appLanguage.value.text(
              '已连接到 $platformName',
              'Connected to $platformName',
            ),
      tone: AccountBadgeTone.accent,
    ),
    QrPhase.expired => _QrStatusCopy(
      liveBadgeLabel: pollCount > 0
          ? appLanguage.value.text(
              '已超时失效（已查 $pollCount 次 · 未登录）',
              'Expired · $pollCount checks',
            )
          : appLanguage.value.text('已超时失效 · 未登录', 'Expired · Signed out'),
      liveBadgeIcon: Icons.timer_off_rounded,
      liveBadgeTone: AccountBadgeTone.warm,
      headline: appLanguage.value.text('二维码已过期', 'Code expired'),
      subtitle: hasCustom
          ? sanitizedCustom
          : appLanguage.value.text('点击刷新获取新的二维码', 'Refresh for a new code'),
      guidanceNote: canFallbackWebsite
          ? appLanguage.value.text(
              '可点击「刷新二维码」重新扫码，或「改用官网登录」在官方隔离窗口完成后手动同步。',
              'Refresh the code or sign in on the website and sync manually.',
            )
          : null,
      tone: AccountBadgeTone.warm,
      preserveFullSubtitle: true,
    ),
    QrPhase.cancelled => _QrStatusCopy(
      liveBadgeLabel: appLanguage.value.text('本次扫码已取消', 'Scan canceled'),
      liveBadgeIcon: Icons.cancel_outlined,
      liveBadgeTone: AccountBadgeTone.neutral,
      headline: appLanguage.value.text('登录已取消', 'Sign-in canceled'),
      subtitle:
          hasCustom &&
              sanitizedCustom !=
                  appLanguage.value.text('登录已取消', 'Sign-in canceled')
          ? sanitizedCustom
          : appLanguage.value.text(
              '如需登录请重新获取二维码',
              'Get a new code to sign in.',
            ),
      tone: AccountBadgeTone.neutral,
      preserveFullSubtitle: hasCustom,
    ),
    QrPhase.failed => () {
      final detail = hasCustom
          ? sanitizedCustom
          : (_sanitizeQrMessage(
                  fallbackError,
                  fallback: appLanguage.value.text(
                    '扫码登录未完成，请重试',
                    'QR sign-in incomplete. Try again.',
                  ),
                ) ??
                appLanguage.value.text(
                  '网络异常，请重试',
                  'Network error. Try again.',
                ));
      if (canUseQqWindow && !isQqWechat) {
        final reauth = detail.contains('QQ 互联要求重新登录');
        if (reauth ||
            detail.contains('无法加载 QQ 互联授权页面') ||
            detail.contains('无法加载 QQ 授权页面')) {
          return _QrStatusCopy(
            liveBadgeLabel: appLanguage.value.text(
              '授权未完成 · 未登录',
              'Access incomplete · Signed out',
            ),
            liveBadgeIcon: reauth
                ? Icons.open_in_new_rounded
                : Icons.wifi_off_rounded,
            liveBadgeTone: AccountBadgeTone.warm,
            headline: reauth
                ? appLanguage.value.text(
                    'QQ 互联要求重新登录',
                    'QQ Connect needs a new sign-in',
                  )
                : appLanguage.value.text(
                    'QQ 授权页未能加载',
                    'QQ authorization failed',
                  ),
            subtitle: reauth
                ? appLanguage.value.text(
                    '请用同一 QQ 在官方窗口扫码确认，登录后会自动读取曲库。',
                    'Scan with the same QQ account. Your library will load automatically.',
                  )
                : appLanguage.value.text(
                    '请检查网络后重试应用内扫码，也可以用同一 QQ 在官方窗口扫码。',
                    'Check your connection or scan with the same QQ account on the website.',
                  ),
            guidanceNote: canSwitchToWechat
                ? appLanguage.value.text(
                    '微信扫码可能会登录到不同的音乐账号。',
                    'WeChat may use a different music account.',
                  )
                : null,
            tone: AccountBadgeTone.warm,
            preserveFullSubtitle: true,
            failureKind: _QrFailureKind.qqConsent,
            prioritizeQqWindow: reauth,
          );
        }
      }
      final isQqConnectCallbackFailure = _isQqConnectCallbackFailure(
        platform: platform,
        phase: phase,
        methodId: methodId,
        methodLabel: methodLabel,
        detail: detail,
        rawDetail: view?.message ?? fallbackError,
      );
      final prioritizeQqWindow = isQqConnectCallbackFailure && canUseQqWindow;
      final failureKind = _classifyQrFailure(
        detail,
        isQqConnectCallbackFailure: isQqConnectCallbackFailure,
      );
      final String? guidanceNote = canUseQqWindow
          ? (canSwitchToWechat
                ? appLanguage.value.text(
                    '用同一 QQ 在官方窗口扫码即可自动读取曲库。微信可能对应不同账号。',
                    'Scan with the same QQ account to sync. WeChat may use a different account.',
                  )
                : appLanguage.value.text(
                    '也可在官方窗口用手机 QQ 扫码，确认后自动读取曲库。',
                    'Scan with QQ in the browser to sync automatically.',
                  ))
          : canSwitchToWechat
          ? appLanguage.value.text(
              '也可改用微信扫码，微信可能对应不同账号。',
              'WeChat may use another account.',
            )
          : isSoda && failureKind == _QrFailureKind.verification
          ? appLanguage.value.text(
              '若手机提示无法访问页面，请刷新二维码，用已登录的抖音 App 扫一扫。',
              'Refresh the code and scan with the Douyin app.',
            )
          : canFallbackWebsite
          ? appLanguage.value.text(
              '可重试扫码，或改用官网登录后手动同步。',
              'Scan again or sign in on the web and sync manually.',
            )
          : null;
      return switch (failureKind) {
        _QrFailureKind.security => _QrStatusCopy(
          liveBadgeLabel: appLanguage.value.text(
            '安全校验提示 · 未登录',
            'Security check · Signed out',
          ),
          liveBadgeIcon: Icons.gpp_maybe_rounded,
          liveBadgeTone: AccountBadgeTone.warm,
          headline: appLanguage.value.text(
            '需要额外安全验证（未登录）',
            'Verification required',
          ),
          subtitle: detail,
          guidanceNote: guidanceNote,
          tone: AccountBadgeTone.warm,
          preserveFullSubtitle: true,
          failureKind: failureKind,
          prioritizeQqWindow: prioritizeQqWindow,
        ),
        _QrFailureKind.timeout => _QrStatusCopy(
          liveBadgeLabel: appLanguage.value.text(
            '请求超时 · 未登录',
            'Timed out · Signed out',
          ),
          liveBadgeIcon: Icons.timer_off_rounded,
          liveBadgeTone: AccountBadgeTone.warm,
          headline: appLanguage.value.text('检查超时，未完成登录', 'Sign-in timed out'),
          subtitle: detail,
          guidanceNote: guidanceNote,
          tone: AccountBadgeTone.warm,
          preserveFullSubtitle: true,
          failureKind: failureKind,
          prioritizeQqWindow: prioritizeQqWindow,
        ),
        _QrFailureKind.network => _QrStatusCopy(
          liveBadgeLabel: appLanguage.value.text(
            '网络异常 · 未登录',
            'Offline · Signed out',
          ),
          liveBadgeIcon: Icons.wifi_off_rounded,
          liveBadgeTone: AccountBadgeTone.danger,
          headline: appLanguage.value.text(
            '网络异常，未完成登录',
            'Network error · Sign-in incomplete',
          ),
          subtitle: detail,
          guidanceNote: guidanceNote,
          tone: AccountBadgeTone.danger,
          preserveFullSubtitle: true,
          failureKind: failureKind,
          prioritizeQqWindow: prioritizeQqWindow,
        ),
        _ => _QrStatusCopy(
          liveBadgeLabel: appLanguage.value.text(
            '核验未通过 · 未登录',
            'Verification failed',
          ),
          liveBadgeIcon: Icons.error_outline_rounded,
          liveBadgeTone: AccountBadgeTone.danger,
          headline: appLanguage.value.text('扫码登录未完成', 'Sign-in incomplete'),
          subtitle: detail,
          guidanceNote: guidanceNote,
          tone: AccountBadgeTone.danger,
          preserveFullSubtitle: true,
          failureKind: failureKind,
          prioritizeQqWindow: prioritizeQqWindow,
        ),
      };
    }(),
  };
}

String _waitingHeadline({
  required AccountPlatform platform,
  required String platformName,
  required String? methodId,
  required String? methodLabel,
}) {
  final raw = methodLabel?.trim();
  if (platform == AccountPlatform.qq) {
    return _isQqWechatMethod(platform, methodId, raw)
        ? appLanguage.value.text('请使用微信 App 扫一扫', 'Scan with WeChat')
        : appLanguage.value.text('请使用手机 QQ 扫一扫', 'Scan with QQ');
  }
  if (platform == AccountPlatform.netease) {
    return appLanguage.value.text(
      '请使用网易云音乐 App 扫一扫',
      'Scan with NetEase Cloud Music',
    );
  }
  if (platform == AccountPlatform.soda) {
    if (raw == null || raw.isEmpty || raw.contains('抖音')) {
      return appLanguage.value.text(
        '请使用已登录的抖音 App 扫一扫',
        'Scan with Douyin while signed in',
      );
    }
  }
  if (raw == null || raw.isEmpty) {
    return appLanguage.value.text(
      '请使用 $platformName App 扫一扫',
      'Scan with $platformName',
    );
  }
  final target = raw.endsWith('扫码')
      ? raw.substring(0, raw.length - 2).trim()
      : raw;
  if (target.isEmpty) {
    return platform == AccountPlatform.soda
        ? appLanguage.value.text(
            '请使用已登录的抖音 App 扫一扫',
            'Scan with Douyin while signed in',
          )
        : appLanguage.value.text(
            '请使用 $platformName App 扫一扫',
            'Scan with $platformName',
          );
  }
  if (appLanguage.value == AppLanguage.english) return 'Scan with $target';
  final startsAscii = RegExp(r'^[A-Za-z0-9]').hasMatch(target);
  final endsAscii = RegExp(r'[A-Za-z0-9]$').hasMatch(target);
  final prefix = startsAscii ? '请使用 ' : '请使用';
  final suffix = endsAscii ? ' 扫一扫' : '扫一扫';
  return '$prefix$target$suffix';
}

String _expiryHint(DateTime? expiresAt, {bool forVerification = false}) {
  if (expiresAt == null) {
    return forVerification
        ? appLanguage.value.text(
            '仍受原二维码有效时限约束',
            'The original expiry time still applies',
          )
        : appLanguage.value.text(
            '二维码仅在当前窗口临时展示',
            'This code is only shown in this window',
          );
  }
  final remaining = expiresAt.difference(DateTime.now());
  if (remaining.inSeconds <= 0) {
    return forVerification
        ? appLanguage.value.text('当前二维码即将超时', 'Code expiring soon')
        : appLanguage.value.text('二维码即将过期', 'Code expiring soon');
  }
  if (remaining.inMinutes >= 1) {
    final minutes = (remaining.inSeconds / 60).ceil();
    return forVerification
        ? appLanguage.value.text(
            '原码约 $minutes 分钟内有效',
            'Original code expires in about $minutes min',
          )
        : appLanguage.value.text(
            '约 $minutes 分钟内有效',
            'Expires in about $minutes min',
          );
  }
  return forVerification
      ? appLanguage.value.text('请尽快完成安全验证', 'Complete verification soon')
      : appLanguage.value.text('请尽快扫码', 'Scan soon');
}

String _compactVerificationExpiryHint(DateTime expiresAt) {
  final remaining = expiresAt.difference(DateTime.now());
  if (remaining.inSeconds <= 0) {
    return appLanguage.value.text('即将超时', 'Expiring soon');
  }
  if (remaining.inMinutes >= 1) {
    final minutes = (remaining.inSeconds / 60).ceil();
    return appLanguage.value.text('约 $minutes 分钟有效', 'About $minutes min left');
  }
  return appLanguage.value.text('请尽快验证', 'Verify soon');
}

class _QrMethodSwitcher extends StatelessWidget {
  const _QrMethodSwitcher({
    required this.methods,
    required this.selectedId,
    required this.enabled,
    required this.onSelect,
  });

  final Map<String, String> methods;
  final String? selectedId;
  final bool enabled;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.line),
      ),
      child: Wrap(
        spacing: 3,
        runSpacing: 3,
        children: [
          for (final entry in methods.entries)
            _MethodPill(
              key: ValueKey('qr-method-${entry.key}'),
              label: entry.value,
              selected: entry.key == selectedId,
              enabled: enabled,
              onTap: () => onSelect(entry.key),
            ),
        ],
      ),
    );
  }
}

class _MethodPill extends StatelessWidget {
  const _MethodPill({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactilePress(
      enabled: enabled,
      onTap: enabled ? onTap : null,
      pressedScale: 0.96,
      child: AnimatedContainer(
        duration: Motion.duration(context, Motion.fast),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? p.panel : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected
                ? (p.isDark ? p.lineStrong : p.line)
                : Colors.transparent,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: p.shadow,
                    blurRadius: 6,
                    offset: const Offset(0, 1.5),
                  ),
                ]
              : const [],
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? p.ink
                : enabled
                ? p.muted
                : p.subtle,
          ),
        ),
      ),
    );
  }
}

/// Fixed 1:1 high-contrast pure-white QR card with explicit quiet zone and
/// phase overlays. Never distorts aspect ratio and never saves/exports the QR.
class _QrCodeCard extends StatelessWidget {
  const _QrCodeCard({
    required this.size,
    required this.phase,
    required this.view,
    required this.brandTint,
    required this.onRefresh,
    this.failureKind = _QrFailureKind.none,
    this.verifyingLabel,
    super.key,
  });

  final double size;
  final QrPhase phase;
  final QrLoginView? view;
  final Color brandTint;
  final _QrFailureKind failureKind;
  final String? verifyingLabel;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduced = Motion.reduced(context);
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
        filterQuality: FilterQuality.none,
      );
    } else {
      qrContent = const SizedBox.shrink();
    }

    final Widget? overlay = switch (phase) {
      QrPhase.preparing => _QrPhaseOverlay(
        key: const ValueKey('overlay-preparing'),
        surfaceColor: Colors.white,
        icon: Icons.qr_code_2_rounded,
        iconColor: brandTint,
        badgeColor: brandTint.withValues(alpha: .12),
        label: tr(context, '获取中…', 'Loading…'),
      ),
      QrPhase.scanned => _QrPhaseOverlay(
        key: const ValueKey('overlay-scanned'),
        surfaceColor: Colors.white.withValues(alpha: .90),
        icon: Icons.check_circle_rounded,
        iconColor: const Color(0xFF0B8173),
        badgeColor: const Color(0xFFE2F5F2),
        label: tr(context, '已扫码', 'Scanned'),
      ),
      QrPhase.verifying => _QrPhaseOverlay(
        key: ValueKey('overlay-verifying-${verifyingLabel ?? "default"}'),
        surfaceColor: Colors.white.withValues(alpha: .92),
        icon: verifyingLabel?.contains('保存') == true
            ? Icons.key_rounded
            : Icons.verified_user_rounded,
        iconColor: const Color(0xFF0B8173),
        badgeColor: const Color(0xFFE2F5F2),
        label: verifyingLabel ?? tr(context, '正在核验…', 'Verifying…'),
      ),
      QrPhase.confirmed => _QrPhaseOverlay(
        key: const ValueKey('overlay-confirmed'),
        surfaceColor: Colors.white.withValues(alpha: .96),
        icon: Icons.check_rounded,
        iconColor: Colors.white,
        badgeColor: const Color(0xFF0B8173),
        label: tr(context, '登录成功', 'Signed in'),
      ),
      QrPhase.expired => _QrPhaseOverlay(
        key: const ValueKey('overlay-expired'),
        surfaceColor: Colors.white.withValues(alpha: .90),
        icon: Icons.refresh_rounded,
        iconColor: const Color(0xFFC9782D),
        badgeColor: const Color(0xFFFCF3E8),
        label: tr(context, '点击刷新', 'Refresh'),
        onTap: onRefresh,
      ),
      QrPhase.cancelled => _QrPhaseOverlay(
        key: const ValueKey('overlay-cancelled'),
        surfaceColor: Colors.white.withValues(alpha: .92),
        icon: Icons.refresh_rounded,
        iconColor: const Color(0xFF5D6C82),
        badgeColor: const Color(0xFFF1F5FA),
        label: tr(context, '重新扫码', 'Scan again'),
        onTap: onRefresh,
      ),
      QrPhase.failed => () {
        final (icon, iconColor, badgeColor, label) = switch (failureKind) {
          _QrFailureKind.security => (
            Icons.gpp_maybe_rounded,
            const Color(0xFFC9782D),
            const Color(0xFFFCF3E8),
            tr(context, '重新扫码', 'Scan again'),
          ),
          _QrFailureKind.timeout => (
            Icons.timer_off_rounded,
            const Color(0xFFC9782D),
            const Color(0xFFFCF3E8),
            tr(context, '点此重试', 'Retry'),
          ),
          _QrFailureKind.network => (
            Icons.wifi_off_rounded,
            const Color(0xFFD64556),
            const Color(0xFFFDECEF),
            tr(context, '点此重试', 'Retry'),
          ),
          _ => (
            Icons.error_outline_rounded,
            const Color(0xFFD64556),
            const Color(0xFFFDECEF),
            tr(context, '点此重试', 'Retry'),
          ),
        };
        return _QrPhaseOverlay(
          key: ValueKey('overlay-failed-${failureKind.name}'),
          surfaceColor: Colors.white.withValues(alpha: .94),
          icon: icon,
          iconColor: iconColor,
          badgeColor: badgeColor,
          label: label,
          onTap: onRefresh,
        );
      }(),
      QrPhase.waiting =>
        hasCode
            ? null
            : _QrPhaseOverlay(
                key: const ValueKey('overlay-empty'),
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
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: p.isDark
                  ? Colors.white.withValues(alpha: .16)
                  : p.lineStrong,
            ),
            boxShadow: [
              BoxShadow(
                color: p.shadow,
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Pure white background + generous quiet zone around the QR code
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(14),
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
                  duration: reduced ? Duration.zero : Motion.normal,
                  switchInCurve: Motion.easeOut,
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

class _QrPhaseOverlay extends StatelessWidget {
  const _QrPhaseOverlay({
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
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: badgeColor,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 22, color: iconColor),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF182230),
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return content;
    return TactilePress(onTap: onTap, pressedScale: 0.97, child: content);
  }
}

/// Dedicated security-verification waiting card shown in place of the QR code
/// when NetEase requires interactive NECaptcha verification (`needsVerification`).
/// Completely hides the original QR code while preserving clear dual-theme
/// hierarchy and hard-timeout visibility.
class _QrVerificationCard extends StatelessWidget {
  const _QrVerificationCard({
    required this.size,
    required this.compact,
    required this.brandTint,
    required this.verificationOpen,
    required this.submitting,
    this.expiresAt,
    super.key,
  });

  final double size;
  final bool compact;
  final Color brandTint;
  final bool verificationOpen;
  final bool submitting;
  final DateTime? expiresAt;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final active = verificationOpen || submitting;
    final accent = active ? p.accent : p.accentWarm;
    final icon = submitting
        ? Icons.sync_rounded
        : verificationOpen
        ? Icons.verified_user_rounded
        : Icons.gpp_maybe_rounded;
    final title = submitting
        ? tr(context, '正在提交验证', 'Verifying')
        : verificationOpen
        ? tr(context, '安全验证进行中', 'Verifying…')
        : tr(context, '需要安全验证', 'Verification required');
    final caption = submitting
        ? tr(context, '已收到校验结果，等待平台确认', 'Waiting for the service to confirm')
        : verificationOpen
        ? tr(
            context,
            '请在弹出的原生隔离窗口完成验证',
            'Complete verification in the isolated window',
          )
        : tr(context, '原二维码已隐藏 · 网易易盾交互验证', 'Code hidden · Yidun verification');
    final expiryText = expiresAt != null
        ? _compactVerificationExpiryHint(expiresAt!)
        : null;

    final card = AnimatedContainer(
      duration: Motion.duration(context, Motion.fast),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 18,
        vertical: compact ? 14 : 16,
      ),
      decoration: BoxDecoration(
        color: active
            ? p.accentSoft.withValues(alpha: p.isDark ? .65 : .85)
            : p.accentWarm.withValues(alpha: p.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: accent.withValues(alpha: p.isDark ? .42 : .34),
        ),
        boxShadow: [
          BoxShadow(
            color: p.shadow,
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: compact ? 44 : 50,
            height: compact ? 44 : 50,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: p.isDark ? .22 : .14),
              shape: BoxShape.circle,
              border: Border.all(color: accent.withValues(alpha: .32)),
            ),
            child: Icon(icon, size: compact ? 22 : 25, color: accent),
          ),
          SizedBox(height: compact ? 8 : 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 13 : 14,
              fontWeight: FontWeight.w700,
              color: p.ink,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            caption,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 11 : 11.8,
              color: p.muted,
              height: 1.4,
            ),
          ),
          if (expiryText != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: p.panel.withValues(alpha: p.isDark ? .72 : .88),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: p.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.schedule_rounded, size: 11.5, color: p.muted),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      expiryText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.8,
                        fontWeight: FontWeight.w600,
                        color: p.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    if (compact) {
      return SizedBox(
        width: size,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: size),
          child: card,
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 312),
      child: SizedBox(width: double.infinity, child: card),
    );
  }
}

class _QrStatusBlock extends StatelessWidget {
  const _QrStatusBlock({
    required this.liveBadgeLabel,
    required this.liveBadgeIcon,
    required this.liveBadgeTone,
    required this.headline,
    required this.tone,
    required this.centered,
    this.subtitle,
    this.guidanceNote,
    this.allowMultilineSubtitle = false,
  });

  final String liveBadgeLabel;
  final IconData liveBadgeIcon;
  final AccountBadgeTone liveBadgeTone;
  final String headline;
  final String? subtitle;
  final String? guidanceNote;
  final AccountBadgeTone tone;
  final bool centered;
  final bool allowMultilineSubtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final headlineColor = switch (tone) {
      AccountBadgeTone.accent => p.accentInk,
      AccountBadgeTone.warm => p.accentWarm,
      AccountBadgeTone.danger => p.danger,
      _ => p.ink,
    };
    final subtitleColor =
        allowMultilineSubtitle &&
            (tone == AccountBadgeTone.warm || tone == AccountBadgeTone.danger)
        ? p.ink
        : p.muted;

    return AnimatedSwitcher(
      duration: Motion.duration(context, Motion.fast),
      child: Column(
        key: ValueKey('$liveBadgeLabel::$headline::$subtitle::$guidanceNote'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: centered
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          AccountStatusPill(
            key: const ValueKey('qr-live-status-pill'),
            label: liveBadgeLabel,
            tone: liveBadgeTone,
            icon: liveBadgeIcon,
            compact: true,
          ),
          const SizedBox(height: 8),
          Text(
            headline,
            textAlign: centered ? TextAlign.center : TextAlign.start,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: headlineColor,
              height: 1.35,
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              maxLines: allowMultilineSubtitle ? null : 2,
              overflow: allowMultilineSubtitle
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.2,
                color: subtitleColor,
                height: 1.45,
              ),
            ),
          ],
          if (guidanceNote != null && guidanceNote!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              key: const ValueKey('qr-guidance-note'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 7.5,
              ),
              decoration: BoxDecoration(
                color: p.panelMuted,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.line),
              ),
              child: Text(
                guidanceNote!,
                textAlign: centered ? TextAlign.center : TextAlign.start,
                style: TextStyle(fontSize: 11.4, color: p.muted, height: 1.45),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QrActionRow extends StatelessWidget {
  const _QrActionRow({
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
    required this.centered,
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
  final bool centered;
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
    final p = context.palette;
    final isRetry = phase == QrPhase.failed || phase == QrPhase.cancelled;
    final isExpired = phase == QrPhase.expired;
    final primaryRefresh = isRetry || isExpired;
    final isPollingPhase =
        !needsVerification &&
        (phase == QrPhase.waiting || phase == QrPhase.scanned);
    final prioritizeWebsiteFallback =
        phase == QrPhase.failed &&
        failureKind == _QrFailureKind.security &&
        canFallbackWebsite &&
        !canSwitchToWechat;

    final buttonTextStyle = const TextStyle(
      fontFamily: 'PingFang SC',
      fontFamilyFallback: musicFontFallback,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
    );
    final secondaryTextStyle = const TextStyle(
      fontFamily: 'PingFang SC',
      fontFamilyFallback: musicFontFallback,
      fontSize: 12.2,
      fontWeight: FontWeight.w600,
    );

    Widget buildWebsiteFallbackButton({
      bool primary = false,
      bool tonal = false,
    }) {
      if (primary) {
        return TactilePress(
          pressedScale: 0.96,
          child: FilledButton.icon(
            key: const ValueKey('qr-fallback-website-button'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              textStyle: buttonTextStyle,
            ),
            onPressed: onFallbackWebsite,
            icon: const Icon(Icons.open_in_browser_rounded, size: 16),
            label: Text(tr(context, '改用官网登录', 'Use website')),
          ),
        );
      }
      if (tonal) {
        return TactilePress(
          pressedScale: 0.96,
          child: OutlinedButton.icon(
            key: const ValueKey('qr-fallback-website-button'),
            style: OutlinedButton.styleFrom(
              foregroundColor: p.accentInk,
              side: BorderSide(color: p.accent.withValues(alpha: .48)),
              backgroundColor: p.accentSoft.withValues(
                alpha: p.isDark ? .42 : .55,
              ),
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 13),
              textStyle: secondaryTextStyle,
            ),
            onPressed: onFallbackWebsite,
            icon: const Icon(Icons.open_in_browser_rounded, size: 15.5),
            label: Text(tr(context, '改用官网登录', 'Use website')),
          ),
        );
      }
      return OutlinedButton.icon(
        key: const ValueKey('qr-fallback-website-button'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: secondaryTextStyle,
        ),
        onPressed: onFallbackWebsite,
        icon: const Icon(Icons.open_in_browser_rounded, size: 15),
        label: Text(tr(context, '改用官网登录', 'Use website')),
      );
    }

    return Wrap(
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (needsVerification) ...[
          TactilePress(
            enabled: canRequestVerification,
            pressedScale: 0.96,
            child: FilledButton.icon(
              key: const ValueKey('qr-verify-button'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: buttonTextStyle,
              ),
              onPressed: canRequestVerification ? onRequestVerification : null,
              icon: Icon(
                verificationSubmitting
                    ? Icons.sync_rounded
                    : verificationOpen
                    ? Icons.hourglass_top_rounded
                    : Icons.verified_user_rounded,
                size: 16,
              ),
              label: Text(
                verificationSubmitting
                    ? tr(context, '正在提交验证…', 'Submitting…')
                    : verificationOpen
                    ? tr(context, '等待安全验证…', 'Waiting…')
                    : tr(context, '开始安全验证', 'Start verification'),
              ),
            ),
          ),
          if (canFallbackWebsite) buildWebsiteFallbackButton(),
        ] else if (isPollingPhase) ...[
          Tooltip(
            message: tr(
              context,
              '立即检查当前二维码的登录结果，不会刷新二维码（${Platform.isWindows ? "Ctrl + R" : "⌘R"}）',
              'Check sign-in without refreshing the code (${Platform.isWindows ? "Ctrl + R" : "⌘R"})',
            ),
            child: TactilePress(
              enabled: canCheck,
              pressedScale: 0.96,
              child: FilledButton.icon(
                key: const ValueKey('qr-check-button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  textStyle: buttonTextStyle,
                ),
                onPressed: canCheck ? onCheck : null,
                icon: Icon(
                  checking ? Icons.sync_rounded : Icons.task_alt_rounded,
                  size: 16,
                ),
                label: Text(
                  checking
                      ? (retrying
                            ? tr(context, '正在重试检查…', 'Retrying…')
                            : tr(context, '正在检查结果…', 'Checking…'))
                      : tr(context, '我已确认，检查结果', 'Check sign-in'),
                ),
              ),
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey('qr-refresh-button'),
            style: OutlinedButton.styleFrom(
              foregroundColor: p.muted,
              side: BorderSide(color: p.lineStrong),
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              textStyle: secondaryTextStyle,
            ),
            onPressed: canRefresh ? onRefresh : null,
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: Text(tr(context, '刷新二维码', 'Refresh code')),
          ),
        ] else if (primaryRefresh) ...[
          if (phase == QrPhase.failed && onSwitchToQqWindow != null) ...[
            FilledButton.icon(
              key: ValueKey(
                prioritizeQqWindow
                    ? 'qr-switch-qq-window-button'
                    : 'qr-retry-button',
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 13),
                textStyle: buttonTextStyle,
              ),
              onPressed: prioritizeQqWindow ? onSwitchToQqWindow : onRefresh,
              icon: Icon(
                prioritizeQqWindow
                    ? Icons.open_in_new_rounded
                    : Icons.refresh_rounded,
                size: 15.5,
              ),
              label: Text(
                prioritizeQqWindow
                    ? tr(context, '官方 QQ 扫码', 'QQ QR code')
                    : tr(context, '重试', 'Retry'),
              ),
            ),
            OutlinedButton.icon(
              key: ValueKey(
                prioritizeQqWindow
                    ? 'qr-retry-button'
                    : 'qr-switch-qq-window-button',
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: secondaryTextStyle,
              ),
              onPressed: prioritizeQqWindow ? onRefresh : onSwitchToQqWindow,
              icon: Icon(
                prioritizeQqWindow
                    ? Icons.refresh_rounded
                    : Icons.open_in_new_rounded,
                size: 15.5,
              ),
              label: Text(
                prioritizeQqWindow
                    ? tr(context, '重试', 'Retry')
                    : tr(context, '官方 QQ 扫码', 'QQ QR code'),
              ),
            ),
            if (canSwitchToWechat)
              OutlinedButton.icon(
                key: const ValueKey('qr-switch-wechat-button'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: secondaryTextStyle,
                ),
                onPressed: onSwitchToWechat,
                icon: const Icon(Icons.qr_code_2_rounded, size: 15.5),
                label: Text(tr(context, '改用微信扫码', 'Use WeChat')),
              ),
            if (canFallbackWebsite)
              TextButton(
                key: const ValueKey('qr-fallback-website-button'),
                style: TextButton.styleFrom(
                  foregroundColor: p.muted,
                  textStyle: secondaryTextStyle,
                ),
                onPressed: onFallbackWebsite,
                child: Text(tr(context, '官网手动同步', 'Manual web sync')),
              ),
          ] else if (canSwitchToWechat) ...[
            TactilePress(
              pressedScale: 0.96,
              child: FilledButton.icon(
                key: const ValueKey('qr-switch-wechat-button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  textStyle: buttonTextStyle,
                ),
                onPressed: onSwitchToWechat,
                icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                label: Text(tr(context, '改用微信扫码', 'Use WeChat')),
              ),
            ),
            if (canFallbackWebsite) buildWebsiteFallbackButton(tonal: true),
            OutlinedButton.icon(
              key: const ValueKey('qr-retry-button'),
              style: OutlinedButton.styleFrom(
                foregroundColor: p.muted,
                side: BorderSide(color: p.lineStrong),
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: secondaryTextStyle,
              ),
              onPressed: canRefresh ? onRefresh : null,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(tr(context, '重试', 'Retry')),
            ),
          ] else if (prioritizeWebsiteFallback) ...[
            buildWebsiteFallbackButton(primary: true),
            OutlinedButton.icon(
              key: const ValueKey('qr-retry-button'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: secondaryTextStyle,
              ),
              onPressed: canRefresh ? onRefresh : null,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(tr(context, '重试', 'Retry')),
            ),
          ] else ...[
            TactilePress(
              enabled: canRefresh,
              pressedScale: 0.96,
              child: FilledButton.icon(
                key: ValueKey(
                  isRetry ? 'qr-retry-button' : 'qr-refresh-button',
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  textStyle: buttonTextStyle,
                ),
                onPressed: canRefresh ? onRefresh : null,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(
                  isRetry
                      ? tr(context, '重试', 'Retry')
                      : tr(context, '刷新二维码', 'Refresh code'),
                ),
              ),
            ),
            if (canFallbackWebsite) buildWebsiteFallbackButton(),
          ],
        ] else if (phase == QrPhase.confirmed)
          TactilePress(
            pressedScale: 0.96,
            child: FilledButton.icon(
              key: const ValueKey('qr-done-button'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: buttonTextStyle,
              ),
              onPressed: onDone,
              icon: const Icon(Icons.check_rounded, size: 16),
              label: Text(tr(context, '完成', 'Done')),
            ),
          ),
        if (phase != QrPhase.confirmed)
          TextButton(
            key: const ValueKey('qr-cancel-button'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 11),
              textStyle: buttonTextStyle,
            ),
            onPressed: onCancel,
            child: Text(tr(context, '取消', 'Cancel')),
          ),
      ],
    );
  }
}
