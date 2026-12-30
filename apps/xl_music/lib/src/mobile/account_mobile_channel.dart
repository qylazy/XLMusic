import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../account_ui.dart';
import '../accounts.dart' hide AccountPage;
import '../app_language.dart';
import 'neon_motion.dart';
import 'neon_tokens.dart';

/// Method channel hosted by Android for mobile-only account operations.
///
/// Methods:
/// - `saveQr({'provider': platform.name, 'png': Uint8List})` -> `bool`
/// - `openAuthApp({'provider': platform.name, 'method': qrMethod})` -> `bool`
/// - `mediaAccess()` -> `bool`
/// - `requestMediaAccess()` -> opens system notification/media access settings
const mobileAccountsChannel = MethodChannel('com.xinglanzhenke.xlmusic/mobile');

/// An explicitly selected song from a read-only website snapshot. Only its
/// public catalogue identifier can leave the app, never a WebView address.
final class MobileCatalogSong {
  const MobileCatalogSong._(this.platform, this.id, this.region);

  final AccountPlatform platform;
  final String id;
  final String? region;

  static final _routes = <AccountPlatform, RegExp>{
    AccountPlatform.apple: RegExp(
      r'https://music\.apple\.com/([a-z]{2})/song/([1-9][0-9]{0,19})',
    ),
    AccountPlatform.netease: RegExp(
      r'https://music\.163\.com/#/song\?id=([1-9][0-9]{0,19})',
    ),
    AccountPlatform.qq: RegExp(
      r'https://y\.qq\.com/n/ryqq_v2/songDetail/([A-Za-z0-9]{1,32})',
    ),
    AccountPlatform.kugou: RegExp(
      r'https://www\.kugou\.com/mixsong/([a-z0-9]{1,32})\.html',
    ),
  };

  static MobileCatalogSong? parse(AccountPlatform platform, String route) {
    final match = _routes[platform]?.matchAsPrefix(route);
    if (match == null || match.end != route.length) return null;
    return MobileCatalogSong._(
      platform,
      match.group(match.groupCount)!,
      platform == AccountPlatform.apple ? match.group(1) : null,
    );
  }
}

/// Typed bridge to `com.xinglanzhenke.xlmusic/mobile`.
///
/// Handles missing-plugin and platform errors gracefully without ever logging
/// QR payloads, PNG bytes, or account credentials.
final class MobileAccountBridge {
  const MobileAccountBridge([MethodChannel channel = mobileAccountsChannel])
    : _channel = channel;

  final MethodChannel _channel;

  /// Explicitly launch a local player. Does not request notification access,
  /// connect a session, start playback, or transmit any song/account data.
  Future<bool> openPlayerApp(AccountPlatform platform) async {
    if (platform != AccountPlatform.apple &&
        platform != AccountPlatform.spotify) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('openPlayerApp', {
            'provider': platform.name,
          }) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openCatalogSong(MobileCatalogSong song) async {
    try {
      return await _channel.invokeMethod<bool>('openCatalogSong', {
            'provider': song.platform.name,
            'id': song.id,
            'region': ?song.region,
          }) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> setQrLight(bool enabled) => _qrWindow('qrLight', enabled);

  /// While a login sheet is open, keep lyrics off the external scanner and
  /// request a neutral Android recents thumbnail. No QR data crosses here.
  Future<bool> setQrScreen(bool enabled) => _qrWindow('qrScreen', enabled);

  Future<bool> _qrWindow(String method, bool enabled) async {
    try {
      return await _channel.invokeMethod<bool>(method, {'enabled': enabled}) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Saves a white-bordered QR PNG to the device gallery.
  Future<bool> saveQr(AccountPlatform platform, Uint8List pngBytes) async {
    if (pngBytes.isEmpty) return false;
    try {
      final result = await _channel.invokeMethod<Object?>(
        'saveQr',
        <String, Object?>{'provider': platform.name, 'png': pngBytes},
      );
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<Map<String, int>> loginImageCounts() async {
    try {
      final data = await _channel.invokeMethod<Object?>('loginImageCounts');
      if (data is! Map) return const {};
      return {
        for (final entry in data.entries)
          if (entry.key is String && entry.value is int)
            (entry.key as String): entry.value as int,
      };
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    }
  }

  Future<int?> cleanLoginImages(AccountPlatform platform) async {
    try {
      return await _channel.invokeMethod<int>('cleanLoginImages', {
        'provider': platform.name,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Launches the official third-party app used to scan/authorize [platform]
  /// with [method] (e.g. `qq`, `wechat`, `app`, `kugou`, `douyin`).
  Future<bool> openAuthApp(AccountPlatform platform, String method) async {
    try {
      final result = await _channel.invokeMethod<Object?>(
        'openAuthApp',
        <String, Object?>{'provider': platform.name, 'method': method},
      );
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Queries whether Android notification-listener / local media access is
  /// granted. Returns `null` when the mobile channel is unavailable.
  Future<bool?> mediaAccess() async {
    try {
      final result = await _channel.invokeMethod<Object?>('mediaAccess');
      return result is bool ? result : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return false;
    }
  }

  /// Opens the Android system settings screen for notification / media access.
  Future<bool> requestMediaAccess() async {
    try {
      final result = await _channel.invokeMethod<Object?>('requestMediaAccess');
      return result is bool ? result : true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// Mobile-appropriate encrypted credential store name (never cites macOS
/// Keychain on Android).
String mobileCredentialStoreLabel(BuildContext context) =>
    tr(context, '本机加密存储', 'encrypted device storage');

/// Localized display name for the third-party app responsible for scanning or
/// handling authorization for [platform] and [method].
String mobileAuthAppName(
  BuildContext context,
  AccountPlatform platform,
  String? method,
) {
  if (platform == AccountPlatform.qq) {
    if (method == 'wechat') return tr(context, '微信', 'WeChat');
    return tr(context, '手机 QQ', 'QQ');
  }
  return switch (platform) {
    AccountPlatform.netease => tr(context, '网易云音乐', 'NetEase Cloud Music'),
    AccountPlatform.kugou => tr(context, '酷狗音乐', 'KuGou Music'),
    AccountPlatform.soda =>
      method == 'douyin'
          ? tr(context, '抖音', 'Douyin')
          : tr(context, '汽水音乐', 'Soda Music'),
    AccountPlatform.apple => 'Apple Music',
    AccountPlatform.spotify => 'Spotify',
    AccountPlatform.qq => tr(context, '手机 QQ', 'QQ'),
  };
}

/// Bilingual method label for QR scan methods.
String mobileQrMethodLabel(
  BuildContext context,
  AccountPlatform platform,
  String methodId,
  String rawLabel,
) {
  if (platform == AccountPlatform.qq) {
    if (methodId == 'qq') return tr(context, '手机 QQ 扫码', 'QQ mobile QR');
    if (methodId == 'wechat') return tr(context, '微信扫码', 'WeChat QR');
  }
  if (platform == AccountPlatform.netease &&
      (methodId == 'app' || methodId == 'netease')) {
    return tr(context, '网易云音乐扫码', 'NetEase Cloud Music');
  }
  if (platform == AccountPlatform.kugou && methodId == 'kugou') {
    return tr(context, '酷狗音乐扫码', 'KuGou Music');
  }
  if (platform == AccountPlatform.soda && methodId == 'douyin') {
    return tr(context, '抖音扫码', 'Douyin QR');
  }
  return rawLabel;
}

/// Truthful third-party scanner / album recognition notice per platform and
/// QR scan method.
String mobileThirdPartyQrLimitationNote(
  BuildContext context,
  AccountPlatform platform,
  String? method,
) {
  if (platform == AccountPlatform.qq) {
    if (method == 'wechat') {
      return tr(
        context,
        '仅限微信「扫一扫 → 相册」识别（不支持 QQ 音乐 App 扫码）。微信风控有时会限制相册识别登录码，如提示受限可改用「另一台设备扫」或切换手机 QQ；微信可能对应不同的 QQ 音乐账号。',
        'Scan from gallery inside WeChat only (not QQ Music). WeChat may restrict gallery scans on some login codes—switch to "Another device" or QQ if blocked. WeChat may link to a different QQ Music account.',
      );
    }
    return tr(
      context,
      '用手机 QQ「扫一扫 → 相册」识别。若再次出现二维码，点「临时允许截屏」，截屏后点「打开 QQ」。在手机 QQ 同意后切回，若仍停在扫码页，点右上角「已确认」。',
      'Scan from gallery inside QQ only (not QQ Music). For a second code, tap “Allow capture”, take a screenshot and tap “Open QQ”. After approving in QQ, return here. If the code remains, tap “Check” at the top right.',
    );
  }
  if (platform == AccountPlatform.netease) {
    return tr(
      context,
      '请在网易云音乐 App「扫一扫」中点击相册选择刚保存的二维码并确认。如触发安全验证（8821），切回后点「开始安全验证」或改用官网登录。',
      'Open Scan in NetEase Cloud Music and choose the saved QR image from your gallery. If security check (8821) appears, complete verification or use website sign-in.',
    );
  }
  if (platform == AccountPlatform.kugou) {
    return tr(
      context,
      '请在酷狗音乐 App「扫一扫」中选择相册里的二维码并确认；若提示相册识别受限，可切换到「另一台设备扫」。',
      'Open Scan in KuGou Music and pick the saved QR from your gallery. Switch to "Another device" if gallery scanning is restricted.',
    );
  }
  if (platform == AccountPlatform.soda) {
    return tr(
      context,
      '汽水登录码由抖音授权，请在已登录的抖音 App「扫一扫 → 相册」识别，不要用系统相机或浏览器打开。仅支持曲库只读与完整直连曲目播放。',
      'Soda login codes are authorized by Douyin. Scan from gallery in a signed-in Douyin app—do not open with the camera or browser. Library is read-only.',
    );
  }
  return tr(
    context,
    '部分第三方应用可能限制从相册识别登录码；如遇限制，请切换到「另一台设备扫」。',
    'Some third-party apps restrict scanning login QR codes from the gallery. Switch to "Another device" if blocked.',
  );
}

final RegExp _mobileSensitiveErrorPattern = RegExp(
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

/// Redacts sensitive query strings, cookies, tokens, and raw exception traces
/// before any error or status copy is displayed in UI.
String? sanitizeMobileAccountMessage(String? raw, {required String fallback}) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  if (_mobileSensitiveErrorPattern.hasMatch(trimmed)) return fallback;
  if (trimmed.contains('\n')) {
    final firstLine = trimmed
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    if (firstLine.isEmpty || _mobileSensitiveErrorPattern.hasMatch(firstLine)) {
      return fallback;
    }
    return firstLine;
  }
  return trimmed;
}

String mobileSafeErrorText(
  BuildContext context,
  Object error, {
  String? fallback,
}) {
  final defaultFallback =
      fallback ?? tr(context, '操作未完成，请稍后重试', 'Action failed. Try again.');
  if (error is AccountException) {
    return sanitizeMobileAccountMessage(
          error.message,
          fallback: defaultFallback,
        ) ??
        defaultFallback;
  }
  return defaultFallback;
}

/// Visual tone mapped onto [NeonTokens].
enum MobileTone { neutral, accent, secondary, success, warning, danger }

(Color bg, Color fg, Color border) resolveMobileTone(
  NeonTokens t,
  MobileTone tone,
) => switch (tone) {
  MobileTone.accent => (
    t.accentSoft,
    t.accentInk,
    t.accent.withValues(alpha: t.isDark ? .34 : .26),
  ),
  MobileTone.secondary => (
    Color.alphaBlend(
      t.accentSecondary.withValues(alpha: t.isDark ? .18 : .10),
      t.surface,
    ),
    t.accentSecondary,
    t.accentSecondary.withValues(alpha: t.isDark ? .34 : .26),
  ),
  MobileTone.success => (
    t.successSoft,
    t.success,
    t.success.withValues(alpha: t.isDark ? .36 : .28),
  ),
  MobileTone.warning => (
    t.warningSoft,
    t.warning,
    t.warning.withValues(alpha: t.isDark ? .38 : .30),
  ),
  MobileTone.danger => (
    t.dangerSoft,
    t.danger,
    t.danger.withValues(alpha: t.isDark ? .38 : .30),
  ),
  MobileTone.neutral => (t.surfaceMuted, t.muted, t.hairline),
};

/// Inset grouped surface card following Neon Gallery Paper / Obsidian OLED.
class MobileGroupCard extends StatelessWidget {
  const MobileGroupCard({
    required this.child,
    super.key,
    this.padding,
    this.borderColor,
    this.backgroundColor,
    this.radius = NeonRadius.lg,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? borderColor;
  final Color? backgroundColor;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final borderRadius = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor ?? t.surface,
        borderRadius: borderRadius,
        border: Border.all(color: borderColor ?? t.hairline, width: 0.9),
        boxShadow: t.isDark
            ? null
            : [
                BoxShadow(
                  color: t.shadow.withValues(alpha: .06),
                  blurRadius: 14,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: padding == null
            ? child
            : Padding(padding: padding!, child: child),
      ),
    );
  }
}

/// Section heading with optional trailing badge or action.
class MobileSectionHeader extends StatelessWidget {
  const MobileSectionHeader({
    required this.title,
    super.key,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: NeonTypography.labelSmall(t).copyWith(
                    fontSize: 12.5,
                    color: t.muted,
                    letterSpacing: 0.15,
                  ),
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(subtitle!, style: NeonTypography.bodySmall(t)),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ],
    );
  }
}

/// Crisp status capsule using [NeonTokens] and tabular numerals.
class MobileTonePill extends StatelessWidget {
  const MobileTonePill({
    required this.label,
    required this.tone,
    super.key,
    this.icon,
    this.compact = false,
  });

  final String label;
  final MobileTone tone;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final (bg, fg, border) = resolveMobileTone(t, tone);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8.5 : 10,
        vertical: compact ? 3.5 : 4.5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(NeonRadius.pill),
        border: Border.all(color: border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: compact ? 12.5 : 13.5, color: fg),
            const SizedBox(width: 4.5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NeonTypography.labelSmall(t).copyWith(
                fontSize: compact ? 11.2 : 11.8,
                color: fg,
                fontFeatures: NeonTypography.tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Soft tinted inline callout card for capability disclosures, warnings, and
/// privacy notes. Never overflows on narrow widths or 2x system text scales.
class MobileInfoCallout extends StatelessWidget {
  const MobileInfoCallout({
    required this.icon,
    required this.text,
    this.tone = MobileTone.neutral,
    this.title,
    this.trailing,
    super.key,
  });

  final IconData icon;
  final String text;
  final MobileTone tone;
  final String? title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final (bg, fg, border) = resolveMobileTone(t, tone);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: NeonRadius.control,
        border: Border.all(color: border, width: 0.85),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(icon, size: 16.5, color: fg),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title != null && title!.isNotEmpty) ...[
                  Text(
                    title!,
                    style: NeonTypography.labelLarge(t).copyWith(
                      fontSize: 13,
                      color: tone == MobileTone.neutral ? t.ink : fg,
                    ),
                  ),
                  const SizedBox(height: 2.5),
                ],
                Text(
                  text,
                  style: NeonTypography.bodySmall(t).copyWith(
                    color: tone == MobileTone.neutral ? t.muted : t.ink,
                    height: 1.44,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

/// Keyboard-accessible tactile surface wrapping [NeonPress] with visible focus
/// outline and Enter/Space activation for external keyboards and D-pad users.
class MobileFocusablePress extends StatefulWidget {
  const MobileFocusablePress({
    required this.child,
    super.key,
    this.onTap,
    this.enabled = true,
    this.borderRadius = NeonRadius.control,
    this.pressedScale = 0.98,
    this.haptic = NeonHapticKind.selection,
    this.semanticsLabel,
    this.selected,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool enabled;
  final BorderRadius borderRadius;
  final double pressedScale;
  final NeonHapticKind haptic;
  final String? semanticsLabel;
  final bool? selected;

  @override
  State<MobileFocusablePress> createState() => _MobileFocusablePressState();
}

class _MobileFocusablePressState extends State<MobileFocusablePress> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final active = widget.enabled && widget.onTap != null;
    return FocusableActionDetector(
      enabled: active,
      onShowFocusHighlight: (value) {
        if (_focused != value) setState(() => _focused = value);
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (active) {
              NeonHaptics.trigger(widget.haptic);
              widget.onTap?.call();
            }
            return null;
          },
        ),
      },
      child: NeonPress(
        enabled: active,
        onTap: widget.onTap,
        pressedScale: widget.pressedScale,
        borderRadius: widget.borderRadius,
        haptic: widget.haptic,
        semanticsLabel: widget.semanticsLabel,
        selected: widget.selected,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: widget.borderRadius,
            border: _focused
                ? Border.all(color: t.accentInk, width: 1.8)
                : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Option descriptor for [MobileSegmentedTabs].
@immutable
final class MobileSegmentOption<T> {
  const MobileSegmentOption({
    required this.value,
    required this.label,
    this.icon,
    this.key,
  });

  final T value;
  final String label;
  final IconData? icon;
  final Key? key;
}

/// Tactile, keyboard-navigable segmented pill bar that adapts gracefully to
/// narrow widths and large system fonts.
class MobileSegmentedTabs<T> extends StatelessWidget {
  const MobileSegmentedTabs({
    required this.options,
    required this.selected,
    required this.onSelect,
    this.enabled = true,
    super.key,
  });

  final List<MobileSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final metrics = context.neonMetrics;
    final stack =
        options.length > 2 && (metrics.isCompact || metrics.isLargeText);
    return Container(
      padding: const EdgeInsets.all(3.5),
      decoration: BoxDecoration(
        color: t.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: t.hairline, width: 0.8),
      ),
      child: stack
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 3,
              children: [
                for (final option in options) _buildTab(context, option),
              ],
            )
          : Row(
              spacing: 3,
              children: [
                for (final option in options)
                  Expanded(child: _buildTab(context, option)),
              ],
            ),
    );
  }

  Widget _buildTab(BuildContext context, MobileSegmentOption<T> option) {
    final t = context.neon;
    final isSelected = option.value == selected;
    return MobileFocusablePress(
      key: option.key,
      enabled: enabled,
      selected: isSelected,
      semanticsLabel: option.label,
      borderRadius: BorderRadius.circular(10.5),
      pressedScale: 0.975,
      onTap: enabled ? () => onSelect(option.value) : null,
      child: AnimatedContainer(
        duration: NeonMotion.resolve(context, NeonMotion.control),
        curve: NeonMotion.emphasized,
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? t.surfaceElevated : Colors.transparent,
          borderRadius: BorderRadius.circular(10.5),
          border: Border.all(
            color: isSelected ? t.hairlineStrong : Colors.transparent,
            width: 0.75,
          ),
          boxShadow: isSelected && !t.isDark
              ? [
                  BoxShadow(
                    color: t.shadow.withValues(alpha: .08),
                    blurRadius: 6,
                    offset: const Offset(0, 1.5),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (option.icon != null) ...[
              Icon(
                option.icon,
                size: 15.5,
                color: isSelected
                    ? t.accentInk
                    : enabled
                    ? t.muted
                    : t.subtle,
              ),
              const SizedBox(width: 5.5),
            ],
            Flexible(
              child: Text(
                option.label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.labelLarge(t).copyWith(
                  fontSize: 12.8,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? t.ink
                      : enabled
                      ? t.muted
                      : t.subtle,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mobile-friendly allowed host domain chips section.
class MobileHostDisclosureList extends StatelessWidget {
  const MobileHostDisclosureList({required this.state, super.key});

  final AccountState state;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final hosts = effectiveAccountHosts(state);
    final scopeNote = describeAccountHostScope(state);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (scopeNote != null) ...[
          Text(
            scopeNote,
            style: NeonTypography.bodySmall(t).copyWith(height: 1.44),
          ),
          const SizedBox(height: 8),
        ],
        if (hosts.isEmpty)
          Text(
            tr(context, '无外部接口域名', 'No external domains'),
            style: NeonTypography.bodySmall(t),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final host in hosts)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8.5,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: t.surfaceMuted,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: t.hairline, width: 0.75),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 11.5,
                        color: t.subtle,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        host,
                        style: NeonTypography.labelSmall(t).copyWith(
                          fontSize: 11.2,
                          color: t.muted,
                          fontFeatures: NeonTypography.tabular,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
