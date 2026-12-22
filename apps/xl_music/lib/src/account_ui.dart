import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'accounts/models.dart' hide AccountPage;
import 'design.dart';
import 'motion.dart';

/// Concrete loopback Redirect URI example users can copy directly into the
/// Spotify Developer Dashboard. Actual PKCE runtime ports are assigned by OS.
const spotifyRedirectUriExample = 'http://127.0.0.1:8000/callback';

/// Only used when this build did not register the Soda QR provider.
const sodaClientOnlyNote = '当前版本不支持扫码登录。登录在官方客户端内完成，XLMusic 无法读取该客户端的歌单或登录状态。';

/// Visual identity and truthful capability boundary copy for each supported
/// music platform.
final class AccountPlatformMeta {
  const AccountPlatformMeta({
    required this.icon,
    required this.lightTint,
    required this.darkTint,
    required this.limitNote,
  });

  final IconData icon;
  final Color lightTint;
  final Color darkTint;
  final String limitNote;

  Color tint(MusicPalette p) => p.isDark ? darkTint : lightTint;

  static AccountPlatformMeta of(MusicPlatform platform) => switch (platform) {
    PluginPlatform(:final color) => AccountPlatformMeta(
      icon: Icons.extension_rounded,
      lightTint: _badgeColor(color),
      darkTint: _badgeColor(color),
      limitNote: '由本地平台插件提供',
    ),
    AccountPlatform.apple => const AccountPlatformMeta(
      icon: Icons.music_note_rounded,
      lightTint: Color(0xffd6456b),
      darkTint: Color(0xfff385a2),
      limitNote: '系统授权不返回 Apple 账号标识。当前无法单独读取 Apple Music 的「我喜欢的」。未授权或 MusicKit 不可用时，可在隔离官网手动同步可见歌单与曲目。',
    ),
    AccountPlatform.spotify => const AccountPlatformMeta(
      icon: Icons.graphic_eq_rounded,
      lightTint: Color(0xff138a5e),
      darkTint: Color(0xff4cd99c),
      limitNote: '采用官方 OAuth PKCE 本机回调授权，申请 user-library-read（读取已喜欢歌曲）与个人歌单读取权限；播放控制依赖当前活动或显式选中的 Spotify Connect 设备。',
    ),
    AccountPlatform.netease => const AccountPlatformMeta(
      icon: Icons.album_rounded,
      lightTint: Color(0xffc94343),
      darkTint: Color(0xfff07f7f),
      limitNote:
          '通过原生隔离官网窗口登录与浏览；仅在手动点击同步时只读读取当前可见昵称、歌单与曲目，网页会话不等同于 API 授权或远程控播。',
    ),
    AccountPlatform.qq => const AccountPlatformMeta(
      icon: Icons.queue_music_rounded,
      lightTint: Color(0xff1e8a64),
      darkTint: Color(0xff5cd4a6),
      limitNote: '通过原生隔离官网窗口登录与浏览；站内登录态仅保留在隔离会话中，仅在手动同步时只读读取页面可见曲库，不采集凭据或私钥。',
    ),
    AccountPlatform.kugou => const AccountPlatformMeta(
      icon: Icons.headphones_rounded,
      lightTint: Color(0xff2573d6),
      darkTint: Color(0xff6ea8fe),
      limitNote: '通过原生隔离官网窗口登录与浏览；仅在手动同步且个人页已展示可识别收藏区时读取可见条目，不提供接口控播或后台轮询。',
    ),
    AccountPlatform.soda => const AccountPlatformMeta(
      icon: Icons.bubble_chart_rounded,
      lightTint: Color(0xff725cd6),
      darkTint: Color(0xffafa4f8),
      limitNote: '用抖音扫码后，可只读查看喜欢的歌曲、个人歌单和推荐歌单。XLMusic 与汽水音乐客户端的登录状态相互独立。',
    ),
  };
}

Color _badgeColor(String hex) =>
    Color(0xff000000 | int.parse(hex.substring(1), radix: 16));

/// Shared for account setup, QR sign-in, filters and music titles. The parent
/// supplies the accessible platform or account label.
class AccountPlatformIcon extends StatelessWidget {
  const AccountPlatformIcon({
    required this.platform,
    required this.size,
    super.key,
  });

  final MusicPlatform? platform;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (platform case final PluginPlatform plugin) {
      final color = _badgeColor(plugin.color);
      final bytes = plugin.iconBytes;
      final radius = BorderRadius.circular(size * .26);
      Widget fallback() => DecoratedBox(
        decoration: BoxDecoration(color: color, borderRadius: radius),
        child: Padding(
          padding: EdgeInsets.all(size * .12),
          child: FittedBox(
            child: Text(
              plugin.badge,
              style: TextStyle(
                height: 1,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: color.computeLuminance() > .18
                    ? Colors.black
                    : Colors.white,
              ),
            ),
          ),
        ),
      );
      return ExcludeSemantics(
        child: SizedBox.square(
          key: ValueKey('platform-badge-${plugin.id}'),
          dimension: size,
          child: bytes == null
              ? fallback()
              : ClipRRect(
                  borderRadius: radius,
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => fallback(),
                  ),
                ),
        ),
      );
    }
    final source = platform;
    if (source is! AccountPlatform) {
      return Icon(
        Icons.laptop_mac_rounded,
        size: size,
        color: context.palette.muted,
      );
    }
    // These two macOS icons have 10% transparent padding on each side.
    // The other original assets are already edge to edge.
    final inset =
        source == AccountPlatform.netease || source == AccountPlatform.qq;
    final image = Image.asset(
      source.iconAsset,
      width: size,
      height: size,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
    );
    final radius = BorderRadius.circular(size * .23);
    final p = context.palette;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: p.ink.withValues(alpha: p.isDark ? .15 : .09),
          width: .65,
        ),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: inset ? Transform.scale(scale: 1.25, child: image) : image,
      ),
    );
  }
}

enum AccountBadgeTone { neutral, accent, secondary, warm, danger }

/// Semantic status chip with consistent XLMusic Day/Night styling.
class AccountStatusPill extends StatelessWidget {
  const AccountStatusPill({
    required this.label,
    required this.tone,
    super.key,
    this.icon,
    this.compact = false,
  });

  final String label;
  final AccountBadgeTone tone;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, fg, border) = switch (tone) {
      AccountBadgeTone.accent => (
        p.accentSoft,
        p.accentInk,
        p.accent.withValues(alpha: .26),
      ),
      AccountBadgeTone.secondary => (
        p.accentSecondary.withValues(alpha: p.isDark ? .16 : .10),
        p.accentSecondary,
        p.accentSecondary.withValues(alpha: .26),
      ),
      AccountBadgeTone.warm => (
        p.accentWarm.withValues(alpha: p.isDark ? .17 : .11),
        p.accentWarm,
        p.accentWarm.withValues(alpha: .30),
      ),
      AccountBadgeTone.danger => (
        p.danger.withValues(alpha: p.isDark ? .17 : .10),
        p.danger,
        p.danger.withValues(alpha: .30),
      ),
      AccountBadgeTone.neutral => (p.panelMuted, p.muted, p.line),
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 9.5,
        vertical: compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: compact ? 12 : 13, color: fg),
            const SizedBox(width: 4.5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 11 : 11.5,
                fontWeight: FontWeight.w600,
                color: fg,
                height: 1.15,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Computes the primary truthful status badge for a platform.
/// Never claims a platform is logged in unless installed, enabled, and
/// explicitly authorized.
(String label, AccountBadgeTone tone, IconData icon) describePrimaryStatus(
  AccountState state, {
  String? spotifyClientId,
  bool hasQrLogin = false,
}) {
  final caps = state.capabilities;
  if (!state.installed) {
    return ('未安装', AccountBadgeTone.neutral, Icons.radio_button_unchecked);
  }
  if (!state.enabled) {
    return (
      '已安装 · 已停用',
      AccountBadgeTone.neutral,
      Icons.power_settings_new_rounded,
    );
  }

  if (state.platform == AccountPlatform.soda && !hasQrLogin) {
    return ('仅本机客户端', AccountBadgeTone.neutral, Icons.open_in_new_rounded);
  }

  if (state.platform == AccountPlatform.spotify &&
      (spotifyClientId == null || spotifyClientId.isEmpty)) {
    return ('待配置 Client ID', AccountBadgeTone.warm, Icons.key_rounded);
  }

  if (hasQrLogin) {
    return switch (state.authorization) {
      AccountAuthorization.authorized => (
        '已授权',
        AccountBadgeTone.accent,
        Icons.verified_user_rounded,
      ),
      AccountAuthorization.authorizing => (
        '扫码中…',
        AccountBadgeTone.accent,
        Icons.qr_code_scanner_rounded,
      ),
      AccountAuthorization.unavailable => (
        '会话待恢复',
        AccountBadgeTone.warm,
        Icons.sync_problem_rounded,
      ),
      _ => ('未登录', AccountBadgeTone.neutral, Icons.qr_code_2_rounded),
    };
  }

  if (state.platform == AccountPlatform.apple) {
    return switch (state.authorization) {
      AccountAuthorization.authorized => (
        '已授权',
        AccountBadgeTone.accent,
        Icons.verified_user_rounded,
      ),
      AccountAuthorization.authorizing => (
        '授权中…',
        AccountBadgeTone.accent,
        Icons.sync_rounded,
      ),
      AccountAuthorization.denied => (
        '未授权（已拒绝）',
        AccountBadgeTone.warm,
        Icons.gpp_maybe_rounded,
      ),
      AccountAuthorization.restricted => (
        '受系统限制',
        AccountBadgeTone.warm,
        Icons.admin_panel_settings_outlined,
      ),
      AccountAuthorization.unavailable => (
        'MusicKit 不可用',
        AccountBadgeTone.warm,
        Icons.info_outline_rounded,
      ),
      AccountAuthorization.signedOut => (
        '未授权',
        AccountBadgeTone.neutral,
        Icons.lock_open_rounded,
      ),
    };
  }

  if (!caps.canAuthorize) {
    if (caps.canOpenWebsite) {
      return (
        '仅隔离官网',
        AccountBadgeTone.secondary,
        Icons.open_in_browser_rounded,
      );
    }
    return ('无开放登录', AccountBadgeTone.warm, Icons.block_rounded);
  }

  return switch (state.authorization) {
    AccountAuthorization.authorized => (
      '已授权',
      AccountBadgeTone.accent,
      Icons.verified_user_rounded,
    ),
    AccountAuthorization.authorizing => (
      '授权中…',
      AccountBadgeTone.accent,
      Icons.sync_rounded,
    ),
    AccountAuthorization.denied => (
      '未授权（已拒绝）',
      AccountBadgeTone.warm,
      Icons.gpp_maybe_rounded,
    ),
    AccountAuthorization.restricted => (
      '受系统限制',
      AccountBadgeTone.warm,
      Icons.admin_panel_settings_outlined,
    ),
    AccountAuthorization.unavailable => (
      '当前环境不可用',
      AccountBadgeTone.warm,
      Icons.info_outline_rounded,
    ),
    AccountAuthorization.signedOut => (
      '未登录授权',
      AccountBadgeTone.neutral,
      Icons.lock_open_rounded,
    ),
  };
}

/// Three-pillar permission matrix explicitly separating:
/// 1) Login / OAuth authorization
/// 2) Library / playlist read permission
/// 3) Playback control permission
class AccountPermissionStrip extends StatelessWidget {
  const AccountPermissionStrip({
    required this.state,
    this.spotifyClientId,
    this.hasQrLogin = false,
    super.key,
  });

  final AccountState state;
  final String? spotifyClientId;
  final bool hasQrLogin;

  @override
  Widget build(BuildContext context) {
    final caps = state.capabilities;
    final activeAuthorized =
        state.installed && state.enabled && state.authorized;
    final isApple = state.platform == AccountPlatform.apple;
    final isSpotify = state.platform == AccountPlatform.spotify;
    final isSoda = state.platform == AccountPlatform.soda;
    final sodaWithoutQr = isSoda && !hasQrLogin && !caps.canAuthorize;
    final spotifyMissingClient =
        isSpotify && (spotifyClientId == null || spotifyClientId!.isEmpty);

    final (authText, authTone) = sodaWithoutQr
        ? ('登录：仅在客户端', AccountBadgeTone.neutral)
        : isApple && (!state.installed || !state.enabled)
        ? ('登录：启用后检测 MusicKit', AccountBadgeTone.neutral)
        : isApple && state.authorization == AccountAuthorization.unavailable
        ? ('登录：MusicKit 不可用', AccountBadgeTone.warm)
        : spotifyMissingClient
        ? ('登录：需先配置 Client ID', AccountBadgeTone.warm)
        : !caps.canAuthorize
        ? ('登录：仅站内隔离会话', AccountBadgeTone.secondary)
        : activeAuthorized
        ? ('登录：已授权', AccountBadgeTone.accent)
        : state.authorization == AccountAuthorization.authorizing
        ? ('登录：等待确认', AccountBadgeTone.accent)
        : state.authorization == AccountAuthorization.denied
        ? ('登录：已拒绝', AccountBadgeTone.warm)
        : state.authorization == AccountAuthorization.restricted
        ? ('登录：受系统限制', AccountBadgeTone.warm)
        : ('登录：未授权', AccountBadgeTone.neutral);

    final (readText, readTone) = isApple && (!state.installed || !state.enabled)
        ? ('读取歌单：启用并授权后可用', AccountBadgeTone.neutral)
        : spotifyMissingClient
        ? ('读取歌单：配置并授权后可用', AccountBadgeTone.neutral)
        : !caps.canReadPlaylists
        ? (caps.canOpenWebsite
              ? (isApple
                    ? ('读取歌单：可降级官网只读', AccountBadgeTone.secondary)
                    : ('读取歌单：官网手动只读', AccountBadgeTone.secondary))
              : ('读取歌单：不支持', AccountBadgeTone.neutral))
        : activeAuthorized
        ? ('读取歌单：已就绪', AccountBadgeTone.accent)
        : state.installed && state.enabled
        ? ('读取歌单：需先授权', AccountBadgeTone.warm)
        : ('读取歌单：启用并授权后可用', AccountBadgeTone.neutral);

    final (playText, playTone) = isApple && (!state.installed || !state.enabled)
        ? ('播放权限：启用并授权后可用', AccountBadgeTone.neutral)
        : spotifyMissingClient
        ? ('播放权限：配置并授权后可用', AccountBadgeTone.neutral)
        : hasQrLogin && state.platform.allows('audio.resolve')
        ? (
            activeAuthorized ? '播放权限：按单曲授权' : '播放权限：需先授权',
            activeAuthorized ? AccountBadgeTone.accent : AccountBadgeTone.warm,
          )
        : !caps.canControlPlayback
        ? ('播放权限：不支持接口控播', AccountBadgeTone.neutral)
        : activeAuthorized
        ? (
            isApple ? '播放权限：系统播放器' : '播放权限：Spotify Connect',
            AccountBadgeTone.accent,
          )
        : state.installed && state.enabled
        ? ('播放权限：需先授权', AccountBadgeTone.warm)
        : ('播放权限：启用并授权后可用', AccountBadgeTone.neutral);

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _PermissionChip(
          icon: Icons.verified_user_outlined,
          label: authText,
          tone: authTone,
        ),
        _PermissionChip(
          icon: Icons.queue_music_rounded,
          label: readText,
          tone: readTone,
        ),
        _PermissionChip(
          icon: Icons.play_circle_outline_rounded,
          label: playText,
          tone: playTone,
        ),
      ],
    );
  }
}

class _PermissionChip extends StatelessWidget {
  const _PermissionChip({
    required this.icon,
    required this.label,
    required this.tone,
  });

  final IconData icon;
  final String label;
  final AccountBadgeTone tone;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, fg, border) = switch (tone) {
      AccountBadgeTone.accent => (
        p.accentSoft.withValues(alpha: p.isDark ? .85 : .9),
        p.accentInk,
        p.accent.withValues(alpha: .22),
      ),
      AccountBadgeTone.secondary => (
        p.accentSecondary.withValues(alpha: p.isDark ? .14 : .08),
        p.accentSecondary,
        p.accentSecondary.withValues(alpha: .22),
      ),
      AccountBadgeTone.warm => (
        p.accentWarm.withValues(alpha: p.isDark ? .14 : .08),
        p.accentWarm,
        p.accentWarm.withValues(alpha: .25),
      ),
      AccountBadgeTone.danger => (
        p.danger.withValues(alpha: .12),
        p.danger,
        p.danger.withValues(alpha: .25),
      ),
      AccountBadgeTone.neutral => (p.panelMuted, p.muted, p.line),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Additional macOS native isolated-window and interactive security-verification
/// hosts enforced by `AccountPolicy.swift` and `NeteaseVerification.swift`.
/// Merged with `capabilities.hosts` without duplicates so consent dialogs and
/// platform cards disclose every trusted host truthfully.
const _neteaseNativeExtraHosts = <String>[
  'p1.music.126.net',
  'p2.music.126.net',
  'p3.music.126.net',
  'p4.music.126.net',
  'p5.music.126.net',
  'p6.music.126.net',
  'dl2.reg.163.com',
  'ac.dun.163.com',
  'cstaticdun.126.net',
  'cstaticdun1.126.net',
  'acstatic-dun.126.net',
  'c.dun.163.com',
  'c.dun.163yun.com',
  'c-v6.dun.163.com',
  'ac.dun.163yun.com',
  'ac-v6.dun.163yun.com',
  'necaptcha.nosdn.127.net',
  'necaptcha1.nosdn.127.net',
  'nos.netease.com',
];

const _qqNativeExtraHosts = <String>[
  'imgcache.qq.com',
  'qq-web.cdn-go.cn',
  'xui.ptlogin2.qq.com',
  'qpic.y.qq.com',
  'y.gtimg.cn',
  'dl.stream.qqmusic.qq.com',
  'isure.stream.qqmusic.qq.com',
  'isure6.stream.qqmusic.qq.com',
  'ws.stream.qqmusic.qq.com',
  'ssl.xui.ptlogin2.qq.com',
  'x.ptlogin2.qq.com',
  'ssl.ptlogin2.graph.qq.com',
  'captcha.qq.com',
  't.captcha.qq.com',
];

const _kugouNativeExtraHosts = <String>['m.kugou.com'];

/// Returns the deduplicated official host list for [state], including macOS
/// native isolated-window login and security-verification endpoints when the
/// platform exposes a native website/verification host.
List<String> effectiveAccountHosts(AccountState state) {
  final base = state.capabilities.hosts;
  if (!state.capabilities.canOpenWebsite) {
    return base;
  }
  final extra = switch (state.platform) {
    AccountPlatform.netease => _neteaseNativeExtraHosts,
    AccountPlatform.qq => _qqNativeExtraHosts,
    AccountPlatform.kugou => _kugouNativeExtraHosts,
    _ => const <String>[],
  };
  if (extra.isEmpty) return base;
  return List.unmodifiable({...base, ...extra});
}

/// Concise authorization disclosure explaining the purpose of native isolated
/// website and interactive security-verification domains.
String? describeAccountHostScope(AccountState state) {
  if (state.platform == AccountPlatform.soda &&
      state.capabilities.canAuthorize) {
    return '用于抖音扫码、账号验证和曲库读取。搜索关键词发送至汽水曲库服务，点播时连接音频服务。';
  }
  if (!state.capabilities.canOpenWebsite) return null;
  return switch (state.platform) {
    AccountPlatform.netease =>
      '用于网易云扫码、网易易盾安全验证、曲库和封面。点播时连接 m 加数字开头的 music.126.net 音频域名。',
    AccountPlatform.qq => '用于手机 QQ 或微信扫码、QQ 互联授权、曲库与点播。QQ 登录窗口从 imgcache.qq.com 和 qq-web.cdn-go.cn 加载界面资源。',
    AccountPlatform.kugou =>
      state.capabilities.canAuthorize
          ? '用于酷狗扫码、云收藏、歌曲搜索、封面与点播。官网会话独立。'
          : '用于访问隔离官网，网页会话与本机客户端相互独立。',
    _ => null,
  };
}

/// Host domain chips matching XLMusic's extension card language.
class AccountHostChips extends StatelessWidget {
  const AccountHostChips({required this.hosts, super.key});

  final List<String> hosts;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (hosts.isEmpty) {
      return Text('无外部接口域名', style: TextStyle(fontSize: 11.5, color: p.subtle));
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final host in hosts)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 3.5),
            decoration: BoxDecoration(
              color: p.panelMuted,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: p.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline_rounded, size: 11, color: p.subtle),
                const SizedBox(width: 4),
                Text(
                  host,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: p.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Dismissible inline alert banner for `AccountException` or status feedback.
class AccountNoticeBanner extends StatelessWidget {
  const AccountNoticeBanner({
    required this.messageText,
    required this.isError,
    required this.onDismiss,
    super.key,
    this.detailText,
  });

  final String messageText;
  final String? detailText;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final accent = isError ? p.danger : p.accent;
    return AnimatedContainer(
      duration: Motion.duration(context, Motion.fast),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: isError
            ? p.danger.withValues(alpha: p.isDark ? .14 : .07)
            : p.accentSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: .32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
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
                  messageText,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                    height: 1.4,
                  ),
                ),
                if (detailText != null && detailText!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detailText!,
                    style: TextStyle(fontSize: 12, color: p.muted, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: '关闭提示',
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

Widget _accountDialogTitle(
  AccountPlatform platform,
  String title,
  bool tight,
) => Row(
  children: [
    AccountPlatformIcon(platform: platform, size: tight ? 28 : 32),
    const SizedBox(width: 10),
    Expanded(
      child: Text(
        title,
        style: TextStyle(
          fontFamily: 'PingFang SC',
          fontFamilyFallback: musicFontFallback,
          fontSize: tight ? 16 : 18,
        ),
      ),
    ),
  ],
);

/// User choice from the explicit first-time consent dialog for QR-capable
/// platform accounts.
enum AccountQrConsentChoice { cancel, installOnly, installEnableAndScan }

/// Concise explicit consent dialog shown before installing & enabling a
/// QR-capable platform account for the first time. Guarantees zero network
/// requests until the user explicitly confirms.
Future<AccountQrConsentChoice> showAccountQrConsentDialog(
  BuildContext context,
  AccountState state,
) async {
  final caps = state.capabilities;
  final hosts = effectiveAccountHosts(state);
  final hostScope = describeAccountHostScope(state);
  final isSoda = state.platform == AccountPlatform.soda;
  final isNetease = state.platform == AccountPlatform.netease;
  final isQq = state.platform == AccountPlatform.qq;
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 500 || screen.height < 480;

  final choice = await showDialog<AccountQrConsentChoice>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        key: ValueKey('account-qr-consent-${state.platform.name}'),
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 14 : 28,
          vertical: tight ? 12 : 24,
        ),
        title: _accountDialogTitle(
          state.platform,
          isSoda ? '启用「${caps.name}」并抖音扫码登录？' : '启用「${caps.name}」并扫码登录？',
          tight,
        ),
        content: DefaultTextStyle.merge(
          style: const TextStyle(
            fontFamily: 'PingFang SC',
            fontFamilyFallback: musicFontFallback,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 460,
              maxHeight: (screen.height * 0.62).clamp(160.0, 420.0),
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
                        _DialogScopeLine(
                          supported: true,
                          label: isSoda
                              ? '请用已登录的官方抖音 App 扫码。可只读查看喜欢的歌曲、个人歌单和推荐歌单。'
                              : isQq
                              ? '用手机 QQ 或微信扫码。如需继续授权或重新登录，请按 QQ 互联窗口的提示操作。'
                              : '应用内扫码登录，查看个人歌单与曲目。',
                        ),
                        const SizedBox(height: 4),
                        _DialogScopeLine(
                          supported: true,
                          label: isSoda
                              ? '登录凭据保存在 macOS 钥匙串，可随时退出并清除。与本机汽水音乐客户端的登录状态相互独立。'
                              : isNetease
                              ? '登录凭据保存在 macOS 钥匙串。如需网易易盾验证，可在隔离窗口完成。'
                              : isQq
                              ? '登录凭据保存在 macOS 钥匙串，可随时退出并清除。'
                              : '凭据保存在 macOS 钥匙串，可随时退出或卸载清理',
                        ),
                        const SizedBox(height: 4),
                        _DialogScopeLine(
                          supported: state.platform.allows('audio.resolve'),
                          label: isQq || isNetease
                              ? '查看喜欢、歌单与每日推荐，按账号权限点播。默认匿名加载封面缩略图。'
                              : '支持歌曲及歌手搜索，可播放平台提供的完整直连音频。收藏仅保存在本机。',
                        ),
                      ],
                    ),
                  ),
                  if (hosts.isNotEmpty) ...[
                    SizedBox(height: tight ? 9 : 11),
                    Text(
                      '允许访问的官方域名（${hosts.length}）',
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
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext)
                    .pop(AccountQrConsentChoice.installOnly),
            child: const Text('仅安装'),
          ),
          FilledButton.icon(
            key: const ValueKey('account-qr-consent-confirm'),
            onPressed: () =>
                Navigator.of(dialogContext)
                    .pop(AccountQrConsentChoice.installEnableAndScan),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
            label: const Text('确认并扫码'),
          ),
        ],
      );
    },
  );
  return choice ?? AccountQrConsentChoice.cancel;
}

/// Explicit consent dialog shown before installing a platform account plugin.
enum AccountInstallChoice { cancel, install, connect }

Future<AccountInstallChoice> showAccountInstallDialog(
  BuildContext context,
  AccountState state,
) async {
  final caps = state.capabilities;
  final hosts = effectiveAccountHosts(state);
  final hostScope = describeAccountHostScope(state);
  final meta = AccountPlatformMeta.of(state.platform);
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 500 || screen.height < 480;
  final supportsNativeApi =
      state.platform == AccountPlatform.apple ||
      state.platform == AccountPlatform.spotify;

  final authScopeLabel = switch (state.platform) {
    AccountPlatform.apple => '启用后由 macOS MusicKit 发起系统授权（安装与启用均不会自动弹窗）',
    AccountPlatform.spotify => '配置公开 Client ID 后支持官方 OAuth PKCE 授权',
    AccountPlatform.soda => '此版本仅可打开本机汽水音乐客户端',
    _ => '不提供 API 登录授权（登录操作留在官方隔离窗口内完成）',
  };
  final readScopeLabel = switch (state.platform) {
    AccountPlatform.apple =>
      'MusicKit 授权后可在「歌单」查看个人歌单、曲目和平台提供的推荐歌单。默认匿名加载封面缩略图。',
    AccountPlatform.spotify => 'PKCE 授权含 user-library-read（读取已喜欢歌曲）与个人歌单读取权限，登录后可在「我喜欢的」「歌单」直接查看（暂不含推荐歌单）',
    AccountPlatform.soda => '无法从本机客户端同步曲库',
    _ => '不支持 API 读库；仅在手动点击同步时只读读取当前官网可见条目',
  };
  final playScopeLabel = switch (state.platform) {
    AccountPlatform.apple => 'MusicKit 授权后可由系统播放器执行播放、暂停与继续',
    AccountPlatform.spotify => 'PKCE 授权后可控制活动或选中的 Spotify Connect 设备',
    AccountPlatform.soda => '不支持接口播放控制',
    _ => '不支持接口远程控播（播放留在官方网页内完成）',
  };

  final approved = await showDialog<AccountInstallChoice>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 14 : 28,
          vertical: tight ? 12 : 24,
        ),
        title: _accountDialogTitle(
          state.platform,
          '安装「${caps.name}」账号插件？',
          tight,
        ),
        content: DefaultTextStyle.merge(
          style: const TextStyle(
            fontFamily: 'PingFang SC',
            fontFamilyFallback: musicFontFallback,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 460,
              maxHeight: (screen.height * 0.58).clamp(140.0, 420.0),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    caps.description,
                    style: TextStyle(color: p.ink, fontSize: 13.5, height: 1.5),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: p.panelMuted,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '能力与边界',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.ink,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _DialogScopeLine(
                          supported: supportsNativeApi,
                          label: authScopeLabel,
                        ),
                        const SizedBox(height: 4),
                        _DialogScopeLine(
                          supported: supportsNativeApi,
                          label: readScopeLabel,
                        ),
                        const SizedBox(height: 4),
                        _DialogScopeLine(
                          supported: supportsNativeApi,
                          label: playScopeLabel,
                        ),
                        const SizedBox(height: 4),
                        _DialogScopeLine(
                          supported: caps.canOpenWebsite,
                          label: caps.canOpenWebsite
                              ? '可在原生隔离 HTTPS 窗口打开官方网页'
                              : state.platform == AccountPlatform.soda
                              ? '无内置官网隔离窗口；启用后可手动打开本机官方签名版客户端'
                              : '无内置官网隔离窗口',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    state.platform == AccountPlatform.soda
                        ? sodaClientOnlyNote
                        : meta.limitNote,
                    style: TextStyle(
                      fontSize: 12,
                      color: p.accentWarm,
                      height: 1.48,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '允许访问的官方域名',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.muted,
                    ),
                  ),
                  if (hostScope != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      hostScope,
                      style: TextStyle(
                        fontSize: 11.4,
                        color: p.muted,
                        height: 1.45,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  AccountHostChips(hosts: hosts),
                  const SizedBox(height: 12),
                  Text(
                    supportsNativeApi
                        ? '「安装插件」仅保存本地配置。「启用并连接」会直接进入授权或设置。'
                        : '安装仅写入本机配置，之后仍需手动开启开关才会生效。',
                    style: TextStyle(
                      fontSize: 12,
                      color: p.muted,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(AccountInstallChoice.cancel),
            child: const Text('取消'),
          ),
          if (supportsNativeApi)
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(AccountInstallChoice.install),
              child: const Text('安装插件'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(
              supportsNativeApi
                  ? AccountInstallChoice.connect
                  : AccountInstallChoice.install,
            ),
            child: Text(supportsNativeApi ? '启用并连接' : '安装插件'),
          ),
        ],
      );
    },
  );
  return approved ?? AccountInstallChoice.cancel;
}

class _DialogScopeLine extends StatelessWidget {
  const _DialogScopeLine({required this.supported, required this.label});

  final bool supported;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            supported
                ? Icons.check_circle_outline_rounded
                : Icons.remove_circle_outline_rounded,
            size: 14,
            color: supported ? p.accent : p.subtle,
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.2,
              color: supported ? p.ink : p.muted,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}

/// Explicit confirmation dialog before uninstalling a platform account plugin.
Future<bool> showAccountUninstallDialog(
  BuildContext context,
  AccountState state,
) async {
  final caps = state.capabilities;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        title: Text('卸载「${caps.name}」账号插件？'),
        content: Text(
          '卸载将移除本机配置并清理该平台的本机授权令牌与隔离网页会话。本地音乐文件与独立歌词源不受影响。',
          style: TextStyle(color: p.muted, fontSize: 13.5, height: 1.55),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: p.onDanger,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认卸载'),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

/// Inline configuration surface for Spotify public Client ID (PKCE).
class AccountSpotifyConfigPanel extends StatefulWidget {
  const AccountSpotifyConfigPanel({
    required this.currentClientId,
    required this.busy,
    required this.onSave,
    required this.onClear,
    required this.onOpenAccessSettings,
    required this.onDashboard,
    required this.onConnect,
    super.key,
  });

  final String? currentClientId;
  final bool busy;
  final Future<void> Function(String value) onSave;
  final Future<void> Function() onClear;
  final Future<void> Function() onOpenAccessSettings;
  final VoidCallback onDashboard;
  final Future<void> Function(String value)? onConnect;

  @override
  State<AccountSpotifyConfigPanel> createState() =>
      _AccountSpotifyConfigPanelState();
}

class _AccountSpotifyConfigPanelState extends State<AccountSpotifyConfigPanel> {
  late final TextEditingController _input;
  String? _localValidation;
  bool _copiedRedirect = false;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: widget.currentClientId ?? '');
  }

  @override
  void didUpdateWidget(AccountSpotifyConfigPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentClientId != widget.currentClientId &&
        _input.text.trim() != (widget.currentClientId ?? '')) {
      _input.text = widget.currentClientId ?? '';
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit({bool connect = false}) async {
    final trimmed = _input.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _localValidation = '请输入 32 位十六进制公开 Client ID，或点击“清除配置”。');
      return;
    }
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(trimmed)) {
      setState(
        () => _localValidation =
            'Client ID 应为 32 位十六进制字符（在 Spotify Developer Dashboard 获取）。',
      );
      return;
    }
    setState(() => _localValidation = null);
    await (connect && widget.onConnect != null
        ? widget.onConnect!
        : widget.onSave)(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasId = (widget.currentClientId ?? '').isNotEmpty;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.key_rounded, size: 15, color: p.accentInk),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Spotify OAuth PKCE 配置',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ),
              AccountStatusPill(
                label: hasId ? '已配置 Client ID' : '未配置',
                tone: hasId ? AccountBadgeTone.accent : AccountBadgeTone.warm,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '在 Spotify 开发者面板登记下方回调地址，再填写公开的 Client ID。无需 Client Secret。',
            style: TextStyle(fontSize: 12, color: p.muted, height: 1.45),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.line),
            ),
            child: Row(
              children: [
                Icon(Icons.link_rounded, size: 14.5, color: p.accentInk),
                const SizedBox(width: 7),
                Expanded(
                  child: SelectableText(
                    spotifyRedirectUriExample,
                    key: const ValueKey('spotify-redirect-uri-example'),
                    style: TextStyle(
                      fontSize: 12,
                      color: p.ink,
                      fontFamily: 'Menlo',
                      fontFamilyFallback: const ['SF Mono', 'monospace'],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                TextButton.icon(
                  key: const ValueKey('spotify-copy-redirect-uri'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 28),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () async {
                    await Clipboard.setData(
                      const ClipboardData(text: spotifyRedirectUriExample),
                    );
                    if (mounted) {
                      setState(() => _copiedRedirect = true);
                    }
                  },
                  icon: Icon(
                    _copiedRedirect
                        ? Icons.check_rounded
                        : Icons.content_copy_rounded,
                    size: 13.5,
                  ),
                  label: Text(_copiedRedirect ? '已复制' : '复制'),
                ),
              ],
            ),
          ),
          TextButton.icon(
            key: const ValueKey('spotify-developer-dashboard'),
            onPressed: widget.busy ? null : widget.onDashboard,
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('打开 Spotify 开发者面板'),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _input,
            enabled: !widget.busy,
            autocorrect: false,
            enableSuggestions: false,
            style: TextStyle(
              fontSize: 12.5,
              color: p.ink,
              fontFamily: 'Menlo',
              fontFamilyFallback: const ['SF Mono', 'monospace'],
            ),
            decoration: InputDecoration(
              labelText: 'Spotify Client ID',
              hintText: '输入 32 位十六进制 Client ID',
              errorText: _localValidation,
              isDense: true,
            ),
            onChanged: (_) {
              if (_localValidation != null) {
                setState(() => _localValidation = null);
              }
            },
            onSubmitted: (_) {
              if (!widget.busy) _submit();
            },
          ),
          const SizedBox(height: 10),
          Text(
            '将申请读取已喜欢歌曲（user-library-read）、个人歌单和控制 Spotify Connect 的权限。',
            style: TextStyle(fontSize: 11.8, color: p.muted, height: 1.5),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.onConnect != null)
                FilledButton(
                  onPressed: widget.busy ? null : () => _submit(connect: true),
                  child: const Text('保存并连接'),
                ),
              TactilePress(
                enabled: !widget.busy,
                pressedScale: 0.96,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: widget.busy ? null : _submit,
                  child: const Text('保存 Client ID'),
                ),
              ),
              if (hasId)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: widget.busy
                      ? null
                      : () async {
                          setState(() => _localValidation = null);
                          await widget.onClear();
                        },
                  child: const Text('清除配置'),
                ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: const TextStyle(
                    fontFamily: 'PingFang SC',
                    fontFamilyFallback: musicFontFallback,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: widget.busy ? null : widget.onOpenAccessSettings,
                icon: const Icon(Icons.open_in_new_rounded, size: 14),
                label: const Text('管理应用授权'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Interactive library & playback workspace for authorized Apple Music / Spotify
/// platforms, featuring paginated playlists, paginated tracks, playback control,
/// and Spotify Connect device selection.
class AccountLibraryDrawer extends StatelessWidget {
  const AccountLibraryDrawer({
    required this.platform,
    required this.capabilities,
    required this.busy,
    required this.loadingPlaylists,
    required this.loadingTracks,
    required this.loadingDevices,
    required this.playlists,
    required this.playlistsHasMore,
    required this.selectedPlaylist,
    required this.tracks,
    required this.tracksHasMore,
    required this.devices,
    required this.selectedDeviceId,
    required this.onRefreshPlaylists,
    required this.onLoadMorePlaylists,
    required this.onSelectPlaylist,
    required this.onLoadMoreTracks,
    required this.onRefreshDevices,
    required this.onSelectDevice,
    this.canStream = false,
    required this.onPlayTrack,
    required this.onPause,
    required this.onResume,
    this.playlistsError,
    this.tracksError,
    this.onRetryTracks,
    super.key,
  });

  final AccountPlatform platform;
  final AccountCapabilities capabilities;
  final bool busy;
  final bool loadingPlaylists;
  final bool loadingTracks;
  final bool loadingDevices;
  final List<AccountItem> playlists;
  final bool playlistsHasMore;
  final AccountItem? selectedPlaylist;
  final List<AccountItem> tracks;
  final bool tracksHasMore;
  final List<AccountDevice> devices;
  final String? selectedDeviceId;
  final String? playlistsError;
  final String? tracksError;

  final VoidCallback onRefreshPlaylists;
  final VoidCallback onLoadMorePlaylists;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final VoidCallback onLoadMoreTracks;
  final VoidCallback? onRetryTracks;
  final VoidCallback onRefreshDevices;
  final ValueChanged<String?> onSelectDevice;
  final bool canStream;
  final ValueChanged<AccountItem> onPlayTrack;
  final VoidCallback onPause;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.panelMuted.withValues(alpha: p.isDark ? .8 : .75),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (capabilities.canControlPlayback) ...[
            _PlaybackControlSection(
              platform: platform,
              busy: busy,
              loadingDevices: loadingDevices,
              devices: devices,
              selectedDeviceId: selectedDeviceId,
              onRefreshDevices: onRefreshDevices,
              onSelectDevice: onSelectDevice,
              onPause: onPause,
              onResume: onResume,
            ),
            if (capabilities.canReadPlaylists) const SizedBox(height: 12),
          ],
          if (capabilities.canReadPlaylists)
            LayoutBuilder(
              builder: (context, constraints) {
                final split = constraints.maxWidth >= 540;
                final playlistPane = _PlaylistPane(
                  busy: busy,
                  loading: loadingPlaylists,
                  playlists: playlists,
                  hasMore: playlistsHasMore,
                  selectedId: selectedPlaylist?.id,
                  errorText: playlistsError,
                  onRefresh: onRefreshPlaylists,
                  onLoadMore: onLoadMorePlaylists,
                  onSelect: onSelectPlaylist,
                );
                final trackPane = _TrackPane(
                  busy: busy,
                  loading: loadingTracks,
                  showPlayControls:
                      canStream || capabilities.canControlPlayback,
                  selectedPlaylist: selectedPlaylist,
                  tracks: tracks,
                  hasMore: tracksHasMore,
                  errorText: tracksError,
                  onRetry: onRetryTracks,
                  onLoadMore: onLoadMoreTracks,
                  onPlay: onPlayTrack,
                );

                if (split) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: playlistPane),
                      const SizedBox(width: 12),
                      Expanded(flex: 6, child: trackPane),
                    ],
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    playlistPane,
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7.5,
                      ),
                      decoration: BoxDecoration(
                        color: p.panel,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'PKCE 授权权限说明',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 3.5),
                          Text(
                            '• user-library-read：读取已喜欢歌曲（登录后在「我喜欢的」展示）\n'
                            '• playlist-read-private：读取个人歌单与曲目（登录后在「歌单」展示）\n'
                            '• user-read/modify-playback-state：读取与控制 Spotify Connect 活动设备',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: p.muted,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    trackPane,
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

class _PlaybackControlSection extends StatelessWidget {
  const _PlaybackControlSection({
    required this.platform,
    required this.busy,
    required this.loadingDevices,
    required this.devices,
    required this.selectedDeviceId,
    required this.onRefreshDevices,
    required this.onSelectDevice,
    required this.onPause,
    required this.onResume,
  });

  final AccountPlatform platform;
  final bool busy;
  final bool loadingDevices;
  final List<AccountDevice> devices;
  final String? selectedDeviceId;
  final VoidCallback onRefreshDevices;
  final ValueChanged<String?> onSelectDevice;
  final VoidCallback onPause;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isSpotify = platform == AccountPlatform.spotify;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isSpotify
                        ? Icons.devices_rounded
                        : Icons.speaker_group_outlined,
                    size: 15,
                    color: p.accentInk,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isSpotify ? 'Spotify Connect 播放控制' : 'Apple Music 系统播放器控制',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                ],
              ),
              TactilePress(
                enabled: !busy,
                pressedScale: 0.95,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: busy ? null : onResume,
                  icon: const Icon(Icons.play_arrow_rounded, size: 16),
                  label: const Text('继续'),
                ),
              ),
              TactilePress(
                enabled: !busy,
                pressedScale: 0.95,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: busy ? null : onPause,
                  icon: const Icon(Icons.pause_rounded, size: 16),
                  label: const Text('暂停'),
                ),
              ),
              if (isSpotify)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    textStyle: const TextStyle(
                      fontFamily: 'PingFang SC',
                      fontFamilyFallback: musicFontFallback,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: busy || loadingDevices ? null : onRefreshDevices,
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: Text(loadingDevices ? '刷新中…' : '刷新设备'),
                ),
            ],
          ),
          if (isSpotify) ...[
            const SizedBox(height: 8),
            if (devices.isEmpty)
              Text(
                loadingDevices
                    ? '正在获取 Spotify Connect 设备…'
                    : '未发现可控设备。请先在 Mac 或其他设备打开 Spotify，再点击“刷新设备”。',
                style: TextStyle(fontSize: 11.8, color: p.muted, height: 1.45),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _DeviceChip(
                    label: '自动（当前活动设备）',
                    selected: selectedDeviceId == null,
                    active: false,
                    onTap: busy ? null : () => onSelectDevice(null),
                  ),
                  for (final device in devices)
                    _DeviceChip(
                      label: '${device.name} (${device.type})',
                      selected: selectedDeviceId == device.id,
                      active: device.active,
                      onTap: busy ? null : () => onSelectDevice(device.id),
                    ),
                ],
              ),
          ] else ...[
            const SizedBox(height: 4),
            Text(
              '点击下方曲目的播放按钮后，由 macOS 系统 MusicKit 播放器执行播放；支持暂停与继续。',
              style: TextStyle(fontSize: 11.8, color: p.muted, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

class _DeviceChip extends StatelessWidget {
  const _DeviceChip({
    required this.label,
    required this.selected,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactilePress(
      enabled: onTap != null,
      onTap: onTap,
      pressedScale: 0.96,
      child: AnimatedContainer(
        duration: Motion.duration(context, Motion.fast),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? p.accentSoft : p.panelMuted,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? p.accent.withValues(alpha: .48) : p.line,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active) ...[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.accent,
                ),
              ),
              const SizedBox(width: 5),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 210),
              child: Text(
                active ? '$label · 活动中' : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? p.accentInk : p.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistPane extends StatelessWidget {
  const _PlaylistPane({
    required this.busy,
    required this.loading,
    required this.playlists,
    required this.hasMore,
    required this.selectedId,
    required this.onRefresh,
    required this.onLoadMore,
    required this.onSelect,
    this.errorText,
  });

  final bool busy;
  final bool loading;
  final List<AccountItem> playlists;
  final bool hasMore;
  final String? selectedId;
  final String? errorText;
  final VoidCallback onRefresh;
  final VoidCallback onLoadMore;
  final ValueChanged<AccountItem> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '歌单（${playlists.length}${hasMore ? '+' : ''}）',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: const TextStyle(
                    fontFamily: 'PingFang SC',
                    fontFamilyFallback: musicFontFallback,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: busy || loading ? null : onRefresh,
                child: Text(loading ? '加载中…' : '刷新歌单'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (errorText != null && errorText!.isNotEmpty) ...[
            _InlineLibraryError(
              message: errorText!,
              busy: busy || loading,
              onRetry: onRefresh,
            ),
            const SizedBox(height: 6),
          ],
          if (playlists.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                loading ? '正在读取授权歌单…' : '暂无可读歌单，点击“刷新歌单”重新获取。',
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in playlists)
                  _SelectableItemRow(
                    title: item.name,
                    subtitle: item.subtitle,
                    selected: item.id == selectedId,
                    onTap: () => onSelect(item),
                  ),
                if (hasMore) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: busy || loading ? null : onLoadMore,
                      child: Text(loading ? '正在加载…' : '加载更多歌单'),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _TrackPane extends StatelessWidget {
  const _TrackPane({
    required this.busy,
    required this.loading,
    required this.showPlayControls,
    required this.selectedPlaylist,
    required this.tracks,
    required this.hasMore,
    required this.onLoadMore,
    required this.onPlay,
    this.errorText,
    this.onRetry,
  });

  final bool busy;
  final bool loading;
  final bool showPlayControls;
  final AccountItem? selectedPlaylist;
  final List<AccountItem> tracks;
  final bool hasMore;
  final String? errorText;
  final VoidCallback? onRetry;
  final VoidCallback onLoadMore;
  final ValueChanged<AccountItem> onPlay;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            selectedPlaylist == null
                ? '曲目列表'
                : '曲目 · ${selectedPlaylist!.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: p.ink,
            ),
          ),
          const SizedBox(height: 6),
          if (errorText != null &&
              errorText!.isNotEmpty &&
              onRetry != null) ...[
            _InlineLibraryError(
              message: errorText!,
              busy: busy || loading,
              onRetry: onRetry!,
            ),
            const SizedBox(height: 6),
          ],
          if (selectedPlaylist == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '选择左侧任意歌单查看其中的曲目。',
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            )
          else if (tracks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                loading ? '正在读取歌单曲目…' : '该歌单中暂无可显示曲目。',
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final track in tracks)
                  _TrackItemRow(
                    track: track,
                    showPlayButton: showPlayControls,
                    canPlay: showPlayControls && !busy,
                    onPlay: () => onPlay(track),
                  ),
                if (hasMore) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: const TextStyle(
                          fontFamily: 'PingFang SC',
                          fontFamilyFallback: musicFontFallback,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: busy || loading ? null : onLoadMore,
                      child: Text(loading ? '正在加载…' : '加载更多曲目'),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _SelectableItemRow extends StatefulWidget {
  const _SelectableItemRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SelectableItemRow> createState() => _SelectableItemRowState();
}

class _SelectableItemRowState extends State<_SelectableItemRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactilePress(
      onTap: widget.onTap,
      pressedScale: 0.985,
      onHoverChanged: (v) => setState(() => _hovered = v),
      child: AnimatedContainer(
        duration: Motion.duration(context, Motion.fast),
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: widget.selected
              ? p.accentSoft
              : _hovered
              ? p.panelHover
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: widget.selected
                ? p.accent.withValues(alpha: .32)
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: widget.selected ? p.accentInk : p.ink,
                    ),
                  ),
                  if (widget.subtitle.isNotEmpty)
                    Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.muted),
                    ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: widget.selected ? p.accentInk : p.subtle,
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineLibraryError extends StatelessWidget {
  const _InlineLibraryError({
    required this.message,
    required this.busy,
    required this.onRetry,
  });

  final String message;
  final bool busy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: p.isDark ? .14 : .07),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: p.danger.withValues(alpha: .28)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 14, color: p.danger),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: p.ink, height: 1.35),
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 26),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontFamily: 'PingFang SC',
                fontFamilyFallback: musicFontFallback,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: busy ? null : onRetry,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

class _TrackItemRow extends StatefulWidget {
  const _TrackItemRow({
    required this.track,
    required this.showPlayButton,
    required this.canPlay,
    required this.onPlay,
  });

  final AccountItem track;
  final bool showPlayButton;
  final bool canPlay;
  final VoidCallback onPlay;

  @override
  State<_TrackItemRow> createState() => _TrackItemRowState();
}

class _TrackItemRowState extends State<_TrackItemRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: Motion.duration(context, Motion.fast),
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: _hovered ? p.panelHover : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.track.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: p.ink,
                    ),
                  ),
                  if (widget.track.subtitle.isNotEmpty)
                    Text(
                      widget.track.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: p.muted),
                    ),
                ],
              ),
            ),
            if (widget.showPlayButton) ...[
              const SizedBox(width: 6),
              IconButton(
                tooltip: '播放「${widget.track.name}」',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                onPressed: widget.canPlay ? widget.onPlay : null,
                icon: Icon(
                  Icons.play_arrow_rounded,
                  size: 18,
                  color: widget.canPlay ? p.accentInk : p.subtle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
