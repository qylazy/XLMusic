import 'package:material_ui/material_ui.dart';

import 'account_ui.dart';
import 'accounts/models.dart' hide AccountPage;
import 'design.dart';
import 'motion.dart';

/// Tracks the user's most recent manual website session action for contextual
/// guidance and recovery hints after navigation or snapshot invalidation.
enum AccountWebActionKind { open, login, library, playlist, track }

/// UI-side contextual metadata paired with the read-only [AccountWebSnapshot]
/// exposed by [AccountController.webSnapshot].
final class AccountWebContext {
  const AccountWebContext({
    this.lastAction,
    this.lastTargetName,
    this.lastTargetId,
    this.snapshotInvalidated = false,
    this.lastError,
  });

  final AccountWebActionKind? lastAction;
  final String? lastTargetName;
  final String? lastTargetId;
  final bool snapshotInvalidated;
  final AccountException? lastError;
}

/// Whether this platform currently exposes the manual isolated-website sync
/// workspace.
///
/// NetEase, QQ, and Kugou use isolated website sessions once enabled.
/// Apple Music exposes website sync as a fallback whenever MusicKit native
/// authorization is not active (unavailable, denied, restricted, or signedOut).
bool supportsWebSessionSync(AccountState state) {
  if (!state.installed ||
      !state.enabled ||
      !state.capabilities.canOpenWebsite) {
    return false;
  }
  if (state.platform == AccountPlatform.apple && state.authorized) {
    return false;
  }
  return true;
}

/// Truthful capability boundary note for each platform card, updating website
/// session platforms to reflect manual read-only snapshot support without
/// altering shared [AccountPlatformMeta].
String describePlatformBoundaryNote(
  AccountState state, {
  bool hasQrLogin = false,
}) {
  if (hasQrLogin) {
    if (state.platform == AccountPlatform.soda) {
      return AccountPlatformMeta.of(AccountPlatform.soda).limitNote;
    }
    if (state.platform == AccountPlatform.qq ||
        state.platform == AccountPlatform.netease) {
      return '应用内扫码后可查看喜欢、歌单和每日推荐，按账号权限点播。';
    }
    return '应用内扫码后可查看个人歌单与曲目。';
  }
  return switch (state.platform) {
    AccountPlatform.apple =>
      state.authorized
          ? '系统原生授权不返回 Apple 账号标识；当前由 macOS MusicKit 提供曲库读取与系统播放器控制，也可按需打开隔离官网。'
          : '优先使用 macOS MusicKit 原生授权；不可用或未授权时，可降级使用隔离官网窗口并手动同步当前页面可见歌单与曲目。',
    AccountPlatform.spotify => AccountPlatformMeta.of(
      AccountPlatform.spotify,
    ).limitNote,
    AccountPlatform.netease =>
      '通过原生隔离官网窗口登录与浏览；仅在你手动点击同步时只读读取当前可见昵称、歌单与曲目，网页会话不等同于 API 授权或远程控播。',
    AccountPlatform.qq =>
      '通过原生隔离官网窗口登录与浏览；站内登录态仅保留在隔离会话中，仅在手动同步时只读读取页面可见曲库，不采集凭据或私钥。',
    AccountPlatform.kugou =>
      '通过原生隔离官网窗口登录与浏览；仅在手动同步且个人页已展示可识别收藏区时读取可见条目，不提供接口控播或后台轮询。',
    AccountPlatform.soda => sodaClientOnlyNote,
  };
}

/// Computes a truthful status pill for the isolated website session.
/// Labels deliberately distinguish web session state from API authorization.
(String label, AccountBadgeTone tone, IconData icon) describeWebSnapshotStatus(
  AccountWebSnapshot? snapshot, {
  required bool invalidated,
  required bool hasError,
}) {
  if (snapshot != null) {
    return switch (snapshot.state) {
      'signedIn' => (
        '网页已登录',
        AccountBadgeTone.secondary,
        Icons.language_rounded,
      ),
      'signedOut' => (
        '网页未登录',
        AccountBadgeTone.warm,
        Icons.person_off_outlined,
      ),
      'loading' => ('同步读取中…', AccountBadgeTone.accent, Icons.sync_rounded),
      _ => ('状态待确认', AccountBadgeTone.warm, Icons.help_outline_rounded),
    };
  }
  if (hasError) {
    return ('会话需恢复', AccountBadgeTone.warm, Icons.warning_amber_rounded);
  }
  if (invalidated) {
    return ('待重新同步', AccountBadgeTone.neutral, Icons.refresh_rounded);
  }
  return ('未同步', AccountBadgeTone.neutral, Icons.public_outlined);
}

/// Interactive isolated-website session workspace for NetEase, QQ, Kugou, and
/// Apple Music (fallback when MusicKit is not authorized).
class AccountWebSessionPanel extends StatelessWidget {
  const AccountWebSessionPanel({
    required this.state,
    required this.snapshot,
    required this.webContext,
    required this.compact,
    required this.onNavigateLogin,
    required this.onNavigateLibrary,
    required this.onSync,
    required this.onSelectPlaylist,
    required this.onSelectTrack,
    this.qqAutoSignInSession = false,
    this.onQqWindowSignIn,
    this.onOpenFavorites,
    this.onOpenPlaylists,
    super.key,
  });

  final AccountState state;
  final AccountWebSnapshot? snapshot;
  final AccountWebContext webContext;
  final bool compact;

  final VoidCallback onNavigateLogin;
  final VoidCallback onNavigateLibrary;
  final VoidCallback onSync;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final ValueChanged<AccountItem> onSelectTrack;
  final bool qqAutoSignInSession;
  final VoidCallback? onQqWindowSignIn;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isAppleFallback = state.platform == AccountPlatform.apple;
    final hasError = webContext.lastError != null;
    final (webLabel, webTone, webIcon) = describeWebSnapshotStatus(
      snapshot,
      invalidated: webContext.snapshotInvalidated,
      hasError: hasError,
    );
    final isLoadingSnapshot = snapshot?.state == 'loading';
    final syncLabel = isLoadingSnapshot && state.busy ? '同步中…' : '同步官网状态';

    return Container(
      key: ValueKey('account-web-panel-${state.platform.name}'),
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 11 : 13),
      decoration: BoxDecoration(
        color: p.panelMuted.withValues(alpha: p.isDark ? .82 : .74),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: snapshot?.state == 'signedIn'
              ? p.accentSecondary.withValues(alpha: .30)
              : p.line,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Header: title + truthful web session status + explicit API distinction
          Wrap(
            spacing: 7,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.language_rounded,
                    size: 15,
                    color: p.accentSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isAppleFallback
                        ? '官网降级会话'
                        : qqAutoSignInSession && snapshot?.state == 'signedIn'
                        ? '官方 QQ 扫码会话'
                        : '官网隔离会话',
                    style: TextStyle(
                      fontSize: 12.8,
                      fontWeight: FontWeight.w700,
                      color: p.ink,
                    ),
                  ),
                ],
              ),
              AccountStatusPill(
                label: webLabel,
                tone: webTone,
                icon: webIcon,
                compact: true,
              ),
              const AccountStatusPill(
                label: '网页会话 · 非 API 授权',
                tone: AccountBadgeTone.neutral,
                icon: Icons.layers_outlined,
                compact: true,
              ),
            ],
          ),

          const SizedBox(height: 8),

          // 2. Explicit privacy & manual-only read disclosure
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.line),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1.5),
                  child: Icon(
                    Icons.visibility_outlined,
                    size: 14,
                    color: p.muted,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    isAppleFallback
                        ? 'MusicKit 未授权或不可用时可改用隔离官网：仅在点击同步时读取官网可见昵称、歌单与曲目，不采集凭据，也不自动后台同步。'
                        : qqAutoSignInSession && snapshot?.state == 'signedIn'
                        ? '本次登录可自动读取喜欢、歌单和每日推荐，按账号权限点播。默认匿名加载封面缩略图。'
                        : '仅在你点击同步时读取当前官网可见昵称、歌单与曲目；登录操作完全留在官方隔离窗口内，不采集 Cookie 或密码，也不自动后台轮询。',
                    style: TextStyle(
                      fontSize: 11.6,
                      color: p.muted,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // The QQ automatic session manages its own library reads.
          if (!qqAutoSignInSession || snapshot?.state != 'signedIn') ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                TactilePress(
                  enabled: !state.busy,
                  pressedScale: 0.96,
                  child: OutlinedButton.icon(
                    key: ValueKey('account-web-login-${state.platform.name}'),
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
                    onPressed: state.busy ? null : onNavigateLogin,
                    icon: const Icon(Icons.login_rounded, size: 14.5),
                    label: const Text('官网登录页'),
                  ),
                ),
                TactilePress(
                  enabled: !state.busy,
                  pressedScale: 0.96,
                  child: OutlinedButton.icon(
                    key: ValueKey('account-web-library-${state.platform.name}'),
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
                    onPressed: state.busy ? null : onNavigateLibrary,
                    icon: const Icon(Icons.library_music_outlined, size: 14.5),
                    label: const Text('官网曲库页'),
                  ),
                ),
                TactilePress(
                  enabled: !state.busy,
                  pressedScale: 0.96,
                  child: FilledButton.tonalIcon(
                    key: ValueKey('account-web-sync-${state.platform.name}'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      textStyle: const TextStyle(
                        fontFamily: 'PingFang SC',
                        fontFamilyFallback: musicFontFallback,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: state.busy ? null : onSync,
                    icon: const Icon(Icons.sync_rounded, size: 14.5),
                    label: Text(syncLabel),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 10),
          ],
          // 4. Contextual snapshot view or recovery path
          _WebSessionBody(
            state: state,
            snapshot: snapshot,
            webContext: webContext,
            qqAutoSignInSession: qqAutoSignInSession,
            onQqWindowSignIn: onQqWindowSignIn,
            onOpenFavorites: onOpenFavorites,
            onOpenPlaylists: onOpenPlaylists,
            onNavigateLogin: onNavigateLogin,
            onNavigateLibrary: onNavigateLibrary,
            onSync: onSync,
            onSelectPlaylist: onSelectPlaylist,
            onSelectTrack: onSelectTrack,
          ),
        ],
      ),
    );
  }
}

class _WebSessionBody extends StatelessWidget {
  const _WebSessionBody({
    required this.state,
    required this.snapshot,
    required this.webContext,
    required this.qqAutoSignInSession,
    required this.onQqWindowSignIn,
    required this.onOpenFavorites,
    required this.onOpenPlaylists,
    required this.onNavigateLogin,
    required this.onNavigateLibrary,
    required this.onSync,
    required this.onSelectPlaylist,
    required this.onSelectTrack,
  });

  final AccountState state;
  final AccountWebSnapshot? snapshot;
  final AccountWebContext webContext;
  final bool qqAutoSignInSession;
  final VoidCallback? onQqWindowSignIn;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;
  final VoidCallback onNavigateLogin;
  final VoidCallback onNavigateLibrary;
  final VoidCallback onSync;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final ValueChanged<AccountItem> onSelectTrack;

  @override
  Widget build(BuildContext context) {
    final current = snapshot;

    // Active snapshot exists
    if (current != null) {
      return switch (current.state) {
        'signedIn' => _SignedInWebContent(
          platformName: state.capabilities.name,
          busy: state.busy,
          snapshot: current,
          lastTargetId: webContext.lastTargetId,
          qqAutoSignInSession: qqAutoSignInSession,
          onOpenFavorites: onOpenFavorites,
          onOpenPlaylists: onOpenPlaylists,
          onNavigateLibrary: onNavigateLibrary,
          onSync: onSync,
          onSelectPlaylist: onSelectPlaylist,
          onSelectTrack: onSelectTrack,
        ),
        'signedOut' => _WebRecoveryCard(
          icon: Icons.person_off_outlined,
          tone: AccountBadgeTone.warm,
          title: '官网会话当前未登录',
          message: current.message.isNotEmpty
              ? current.message
              : '请先在${state.capabilities.name}官网窗口中完成登录，再点击同步。',
          hint: '完成登录后若停留在个人主页或我的音乐页面，同步可一并读取可见歌单与曲目。',
          actions: [
            _RecoveryAction(
              label: '去官网登录页',
              icon: Icons.login_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onNavigateLogin,
            ),
            _RecoveryAction(
              label: '登录后重新同步',
              icon: Icons.sync_rounded,
              enabled: !state.busy,
              onPressed: onSync,
            ),
          ],
        ),
        'loading' => _WebRecoveryCard(
          icon: Icons.hourglass_top_rounded,
          tone: AccountBadgeTone.accent,
          title: state.busy ? '正在同步官网会话…' : '官网页面仍在加载或已切换',
          message: current.message.isNotEmpty
              ? current.message
              : '请等待隔离窗口中的官网页面加载完成，然后重新同步。',
          hint: state.busy
              ? '单次只读读取最多等待数秒，不会修改网页内容。'
              : '确认官网内容已渲染后点击「重新同步」，或返回官网曲库页。',
          actions: state.busy
              ? const []
              : [
                  _RecoveryAction(
                    label: '重新同步',
                    icon: Icons.sync_rounded,
                    primary: true,
                    enabled: !state.busy,
                    onPressed: onSync,
                  ),
                  _RecoveryAction(
                    label: '打开官网曲库页',
                    icon: Icons.library_music_outlined,
                    enabled: !state.busy,
                    onPressed: onNavigateLibrary,
                  ),
                ],
        ),
        _ => _WebRecoveryCard(
          icon: Icons.help_outline_rounded,
          tone: AccountBadgeTone.warm,
          title: '暂无法确认官网状态',
          message: current.message.isNotEmpty
              ? current.message
              : '未在当前页面识别到明确登录态或曲库区域，可能处于跳转验证、超时或页面结构变动。',
          hint: '可重新打开官网登录页或曲库页，待页面稳定后再手动同步。',
          actions: [
            _RecoveryAction(
              label: '打开官网登录页',
              icon: Icons.login_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onNavigateLogin,
            ),
            _RecoveryAction(
              label: '打开官网曲库页',
              icon: Icons.library_music_outlined,
              enabled: !state.busy,
              onPressed: onNavigateLibrary,
            ),
            _RecoveryAction(
              label: '重新同步',
              icon: Icons.sync_rounded,
              enabled: !state.busy,
              onPressed: onSync,
            ),
          ],
        ),
      };
    }

    // No snapshot: error recovery path first
    if (webContext.lastError case final error?) {
      final isClosed = error.code == AccountErrorCode.webClosed;
      final isTimeout = error.code == AccountErrorCode.timeout;
      return _WebRecoveryCard(
        icon: isClosed
            ? Icons.tab_unselected_rounded
            : isTimeout
            ? Icons.timer_off_outlined
            : Icons.error_outline_rounded,
        tone: AccountBadgeTone.warm,
        title: isClosed
            ? '官网隔离窗口已关闭或未打开'
            : isTimeout
            ? '官网操作超时'
            : '官网同步未完成',
        message: error.message,
        hint: isClosed
            ? '为保护隔离会话，窗口关闭后不会自动重开；请手动重新打开登录页或曲库页，就绪后再同步。'
            : isTimeout
            ? '请确认隔离窗口页面已正常加载且网络连接正常，再尝试重新同步或重新打开曲库页。'
            : '若页面已跳转、登录状态过期或站点结构变化，可先回到官方页面再重新同步。',
        actions: [
          if (isClosed && onQqWindowSignIn != null)
            _RecoveryAction(
              label: '重新 QQ 扫码',
              icon: Icons.qr_code_scanner_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onQqWindowSignIn!,
            ),
          _RecoveryAction(
            label: isClosed ? '重新打开登录页' : '打开官网登录页',
            icon: Icons.login_rounded,
            primary: isClosed && onQqWindowSignIn == null,
            enabled: !state.busy,
            onPressed: onNavigateLogin,
          ),
          _RecoveryAction(
            label: isClosed ? '重新打开曲库页' : '打开官网曲库页',
            icon: Icons.library_music_outlined,
            enabled: !state.busy,
            onPressed: onNavigateLibrary,
          ),
          if (!isClosed)
            _RecoveryAction(
              label: '重新同步',
              icon: Icons.sync_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onSync,
            ),
        ],
      );
    }

    // No snapshot after user navigated to a playlist / track / login / library
    if (webContext.lastAction != null) {
      return switch (webContext.lastAction!) {
        AccountWebActionKind.playlist => _WebRecoveryCard(
          icon: Icons.playlist_play_rounded,
          tone: AccountBadgeTone.accent,
          title: '已在官网窗口打开歌单',
          message: webContext.lastTargetName != null
              ? '当前官网窗口已跳转至歌单「${webContext.lastTargetName}」，原有快照已自动清空。'
              : '当前官网窗口已跳转至所选歌单，原有快照已自动清空。',
          hint: '等待官网歌单页面渲染出曲目列表后，点击「同步当前页曲目」即可读取该歌单的可见曲目。',
          actions: [
            _RecoveryAction(
              label: '同步当前页曲目',
              icon: Icons.sync_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onSync,
            ),
            _RecoveryAction(
              label: '返回官网曲库页',
              icon: Icons.library_music_outlined,
              enabled: !state.busy,
              onPressed: onNavigateLibrary,
            ),
          ],
        ),
        AccountWebActionKind.track => _WebRecoveryCard(
          icon: Icons.music_note_rounded,
          tone: AccountBadgeTone.accent,
          title: '已在官网窗口打开单曲',
          message: webContext.lastTargetName != null
              ? '已在官方隔离窗口打开单曲「${webContext.lastTargetName}」，请直接在官网页面内操作播放。'
              : '已在官方隔离窗口打开所选单曲，请直接在官网页面内操作播放。',
          hint: '如需切换其他歌单或查看曲库，可回到官网曲库页后再次手动同步。',
          actions: [
            _RecoveryAction(
              label: '返回官网曲库页',
              icon: Icons.library_music_outlined,
              primary: true,
              enabled: !state.busy,
              onPressed: onNavigateLibrary,
            ),
            _RecoveryAction(
              label: '重新同步',
              icon: Icons.sync_rounded,
              enabled: !state.busy,
              onPressed: onSync,
            ),
          ],
        ),
        AccountWebActionKind.login => _WebRecoveryCard(
          icon: Icons.login_rounded,
          tone: AccountBadgeTone.accent,
          title: '已打开官网登录页',
          message:
              '请在${state.capabilities.name}官方隔离窗口内完成登录（网页会话独立于扫码/API 授权，不会自动切换为已授权）。完成后请点击「登录完成后同步」。',
          hint: '登录完成后如仍停留在登录页或首页，可先点击「前往官网曲库页」进入个人曲库后再同步，以只读读取可见昵称、歌单与曲目。',
          actions: [
            _RecoveryAction(
              label: '登录完成后同步',
              icon: Icons.sync_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onSync,
            ),
            _RecoveryAction(
              label: '前往官网曲库页',
              icon: Icons.library_music_outlined,
              enabled: !state.busy,
              onPressed: onNavigateLibrary,
            ),
          ],
        ),
        AccountWebActionKind.library ||
        AccountWebActionKind.open => _WebRecoveryCard(
          icon: Icons.library_music_outlined,
          tone: AccountBadgeTone.neutral,
          title: webContext.lastAction == AccountWebActionKind.library
              ? '已打开官网曲库页'
              : '已打开官网隔离窗口',
          message: '待${state.capabilities.name}页面加载完成并展示曲库内容后，点击同步读取可见条目。',
          hint: '若页面提示尚未登录，请先在隔离窗口内登录或切换至官网登录页。',
          actions: [
            _RecoveryAction(
              label: '页面就绪后同步',
              icon: Icons.sync_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onSync,
            ),
            _RecoveryAction(
              label: '去官网登录页',
              icon: Icons.login_rounded,
              enabled: !state.busy,
              onPressed: onNavigateLogin,
            ),
          ],
        ),
      };
    }

    // Snapshot was invalidated externally (window closed or page navigated away)
    if (webContext.snapshotInvalidated) {
      return _WebRecoveryCard(
        icon: Icons.refresh_rounded,
        tone: AccountBadgeTone.warm,
        title: '官网会话快照已失效',
        message: '官网窗口已关闭或页面已发生跳转，先前读取的快照已清除，避免展示过期数据。',
        hint: '请重新打开官网页面，或确认当前隔离窗口处于目标页面后再次手动同步。',
        actions: [
          if (onQqWindowSignIn != null)
            _RecoveryAction(
              label: '重新 QQ 扫码',
              icon: Icons.qr_code_scanner_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onQqWindowSignIn!,
            ),
          _RecoveryAction(
            label: '打开官网曲库页',
            icon: Icons.library_music_outlined,
            primary: onQqWindowSignIn == null,
            enabled: !state.busy,
            onPressed: onNavigateLibrary,
          ),
          _RecoveryAction(
            label: '打开官网登录页',
            icon: Icons.login_rounded,
            enabled: !state.busy,
            onPressed: onNavigateLogin,
          ),
          _RecoveryAction(
            label: '重新同步',
            icon: Icons.sync_rounded,
            enabled: !state.busy,
            onPressed: onSync,
          ),
        ],
      );
    }

    // Fresh initial unsynced state
    return _WebRecoveryCard(
      icon: Icons.touch_app_outlined,
      tone: AccountBadgeTone.neutral,
      title: '尚未同步官网会话',
      message:
          '先点击上方「官网登录页」或「官网曲库页」主动打开${state.capabilities.name}隔离窗口，页面加载完成后再手动点击「同步官网状态」。',
      hint: '同步后可直接点选歌单或曲目在官网窗口中打开，点选歌单后可再次同步读取该歌单曲目。',
      actions: const [],
    );
  }
}

class _SignedInWebContent extends StatelessWidget {
  const _SignedInWebContent({
    required this.platformName,
    required this.busy,
    required this.snapshot,
    required this.lastTargetId,
    required this.qqAutoSignInSession,
    required this.onOpenFavorites,
    required this.onOpenPlaylists,
    required this.onNavigateLibrary,
    required this.onSync,
    required this.onSelectPlaylist,
    required this.onSelectTrack,
  });

  final String platformName;
  final bool busy;
  final AccountWebSnapshot snapshot;
  final String? lastTargetId;
  final bool qqAutoSignInSession;
  final VoidCallback? onOpenFavorites;
  final VoidCallback? onOpenPlaylists;
  final VoidCallback onNavigateLibrary;
  final VoidCallback onSync;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final ValueChanged<AccountItem> onSelectTrack;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasName = snapshot.name.trim().isNotEmpty;
    final hasPlaylists = snapshot.playlists.isNotEmpty;
    final hasTracks = snapshot.tracks.isNotEmpty;
    final hasAnyItems = hasPlaylists || hasTracks;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Identity strip (truthful: never fabricates nickname)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
          decoration: BoxDecoration(
            color: p.accentSecondary.withValues(alpha: p.isDark ? .14 : .08),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.accentSecondary.withValues(alpha: .26)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.account_circle_outlined,
                    size: 16,
                    color: p.accentSecondary,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      hasName
                          ? '官网可见昵称：${snapshot.name}'
                          : '已确认 $platformName 官网网页登录（页面未显示公开昵称）',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.2,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
              if (qqAutoSignInSession) ...[
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const AccountStatusPill(
                      label: '手机 QQ 官方扫码 · 已自动读取',
                      tone: AccountBadgeTone.secondary,
                      icon: Icons.qr_code_scanner_rounded,
                      compact: true,
                    ),
                    if (snapshot.showsFavorites)
                      const AccountStatusPill(
                        label: '含我喜欢的',
                        tone: AccountBadgeTone.neutral,
                        icon: Icons.favorite_outline_rounded,
                        compact: true,
                      ),
                    if (onOpenFavorites != null && snapshot.showsFavorites)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 26),
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 11.4,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: onOpenFavorites,
                        icon: const Icon(
                          Icons.favorite_outline_rounded,
                          size: 13.5,
                        ),
                        label: const Text('打开我喜欢的'),
                      ),
                    if (onOpenPlaylists != null)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 26),
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 11.4,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: onOpenPlaylists,
                        icon: const Icon(Icons.playlist_play_rounded, size: 14),
                        label: const Text('打开歌单'),
                      ),
                  ],
                ),
              ],
              if (snapshot.message.trim().isNotEmpty) ...[
                const SizedBox(height: 3.5),
                Text(
                  snapshot.message,
                  style: TextStyle(fontSize: 11.6, color: p.muted, height: 1.4),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 10),

        if (!hasAnyItems && qqAutoSignInSession)
          Text(
            '曲库已连接，可前往「我喜欢的」和「歌单」查看。',
            style: TextStyle(fontSize: 12, color: p.muted),
          )
        else if (!hasAnyItems)
          _WebRecoveryCard(
            icon: Icons.inbox_outlined,
            tone: AccountBadgeTone.neutral,
            title: '当前官网页面暂无可读歌单或曲目',
            message: snapshot.message.trim().isNotEmpty
                ? snapshot.message
                : '当前页面未渲染出可识别的歌单或曲目列表，可能仍在首页或列表尚未加载完成。',
            hint: '请点击「前往官网曲库页」切至个人曲库，或等待歌单内容渲染完毕后再次点击「重新同步」。',
            actions: [
              _RecoveryAction(
                label: '前往官网曲库页',
                icon: Icons.library_music_outlined,
                primary: true,
                enabled: !busy,
                onPressed: onNavigateLibrary,
              ),
              _RecoveryAction(
                label: '重新同步',
                icon: Icons.sync_rounded,
                enabled: !busy,
                onPressed: onSync,
              ),
            ],
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final showBoth = hasPlaylists && hasTracks;
              final split = showBoth && constraints.maxWidth >= 520;

              final playlistPane = _WebItemPane(
                title: '官网可见歌单（${snapshot.playlists.length}）',
                emptyHint: '当前页面未显示歌单列表；如需切换其他歌单，可先返回官网曲库页后同步。',
                footerHint: qqAutoSignInSession
                    ? '点击歌单可在应用内查看曲目。'
                    : '点击歌单在官网窗口打开，待加载完成后再点「同步当前页曲目」读取曲目。',
                items: snapshot.playlists,
                highlightedId: lastTargetId,
                busy: busy,
                itemIcon: Icons.queue_music_rounded,
                actionTooltipPrefix: qqAutoSignInSession
                    ? '在应用内查看歌单'
                    : '在官网窗口打开歌单',
                trailingIcon: qqAutoSignInSession
                    ? Icons.chevron_right_rounded
                    : Icons.open_in_new_rounded,
                onTapItem: onSelectPlaylist,
                headerActionLabel: !hasPlaylists ? '返回曲库页' : null,
                onHeaderAction: !hasPlaylists ? onNavigateLibrary : null,
              );

              final autoQqTrackClickable =
                  qqAutoSignInSession &&
                  snapshot.showsFavorites &&
                  onOpenFavorites != null;
              final trackPane = _WebItemPane(
                title: snapshot.showsFavorites
                    ? '我喜欢的 / 官网可见曲目（${snapshot.tracks.length}）'
                    : '官网可见曲目（${snapshot.tracks.length}）',
                emptyHint: qqAutoSignInSession
                    ? '暂无曲目预览，请前往「我喜欢的」查看。'
                    : '当前页面未显示单曲列表；点选任意歌单并在页面加载后再次同步即可读取曲目。',
                footerHint: qqAutoSignInSession
                    ? (autoQqTrackClickable
                          ? '点击曲目可前往「我喜欢的」查看和点播。'
                          : '已自动读取曲目。')
                    : '点击曲目将在官网窗口打开对应单曲页，由你在官方网页内播放。',
                items: snapshot.tracks,
                highlightedId: lastTargetId,
                busy: busy,
                itemIcon: Icons.music_note_rounded,
                actionTooltipPrefix: qqAutoSignInSession
                    ? (autoQqTrackClickable ? '在应用内查看我喜欢的' : '本轮自动读取曲目')
                    : '在官网窗口打开单曲',
                trailingIcon: qqAutoSignInSession
                    ? (autoQqTrackClickable
                          ? Icons.chevron_right_rounded
                          : null)
                    : Icons.open_in_new_rounded,
                onTapItem: qqAutoSignInSession
                    ? (autoQqTrackClickable ? onSelectTrack : null)
                    : onSelectTrack,
              );

              if (split) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: playlistPane),
                    const SizedBox(width: 10),
                    Expanded(flex: 6, child: trackPane),
                  ],
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hasPlaylists) playlistPane,
                  if (hasPlaylists && hasTracks) const SizedBox(height: 10),
                  if (hasTracks) trackPane,
                  if (!hasPlaylists && hasTracks) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: busy ? null : onNavigateLibrary,
                        icon: const Icon(Icons.arrow_back_rounded, size: 14.5),
                        label: const Text('返回官网曲库页查看歌单'),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
      ],
    );
  }
}

class _WebItemPane extends StatelessWidget {
  const _WebItemPane({
    required this.title,
    required this.emptyHint,
    required this.footerHint,
    required this.items,
    required this.highlightedId,
    required this.busy,
    required this.itemIcon,
    required this.actionTooltipPrefix,
    required this.onTapItem,
    this.trailingIcon = Icons.open_in_new_rounded,
    this.headerActionLabel,
    this.onHeaderAction,
  });

  final String title;
  final String emptyHint;
  final String footerHint;
  final List<AccountItem> items;
  final String? highlightedId;
  final bool busy;
  final IconData itemIcon;
  final String actionTooltipPrefix;
  final ValueChanged<AccountItem>? onTapItem;
  final IconData? trailingIcon;
  final String? headerActionLabel;
  final VoidCallback? onHeaderAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Container(
      padding: const EdgeInsets.all(10),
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
              Icon(itemIcon, size: 14.5, color: p.accentSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.2,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ),
              if (headerActionLabel != null && onHeaderAction != null)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 26),
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    textStyle: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: busy ? null : onHeaderAction,
                  child: Text(headerActionLabel!),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                emptyHint,
                style: TextStyle(fontSize: 11.6, color: p.muted, height: 1.45),
              ),
            )
          else ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.builder(
                shrinkWrap: true,
                primary: false,
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  final tapHandler = onTapItem;
                  return _WebItemRow(
                    item: item,
                    selected: item.id == highlightedId,
                    enabled: !busy && tapHandler != null,
                    tooltip: '$actionTooltipPrefix「${item.name}」',
                    trailingIcon: trailingIcon,
                    onTap: tapHandler == null ? null : () => tapHandler(item),
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            Text(
              footerHint,
              style: TextStyle(fontSize: 11, color: p.subtle, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

class _WebItemRow extends StatefulWidget {
  const _WebItemRow({
    required this.item,
    required this.selected,
    required this.enabled,
    required this.tooltip,
    required this.onTap,
    this.trailingIcon = Icons.open_in_new_rounded,
  });

  final AccountItem item;
  final bool selected;
  final bool enabled;
  final String tooltip;
  final VoidCallback? onTap;
  final IconData? trailingIcon;

  @override
  State<_WebItemRow> createState() => _WebItemRowState();
}

class _WebItemRowState extends State<_WebItemRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: TactilePress(
        enabled: widget.enabled,
        onTap: widget.enabled ? widget.onTap : null,
        pressedScale: 0.985,
        onHoverChanged: (v) => setState(() => _hovered = v),
        child: AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: widget.selected
                ? p.accentSecondary.withValues(alpha: p.isDark ? .18 : .10)
                : _hovered
                ? p.panelHover
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: widget.selected
                  ? p.accentSecondary.withValues(alpha: .36)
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
                      widget.item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.2,
                        fontWeight: widget.selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: widget.selected ? p.accentSecondary : p.ink,
                      ),
                    ),
                    if (widget.item.subtitle.trim().isNotEmpty)
                      Text(
                        widget.item.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: p.muted),
                      ),
                  ],
                ),
              ),
              if (widget.trailingIcon != null) ...[
                const SizedBox(width: 6),
                Icon(
                  widget.trailingIcon,
                  size: 14.5,
                  color: widget.selected ? p.accentSecondary : p.subtle,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

final class _RecoveryAction {
  const _RecoveryAction({
    required this.label,
    required this.icon,
    required this.enabled,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final IconData icon;
  final bool enabled;
  final VoidCallback onPressed;
  final bool primary;
}

class _WebRecoveryCard extends StatelessWidget {
  const _WebRecoveryCard({
    required this.icon,
    required this.tone,
    required this.title,
    required this.message,
    required this.hint,
    required this.actions,
  });

  final IconData icon;
  final AccountBadgeTone tone;
  final String title;
  final String message;
  final String hint;
  final List<_RecoveryAction> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, fg, border) = switch (tone) {
      AccountBadgeTone.accent => (
        p.accentSoft.withValues(alpha: p.isDark ? .65 : .8),
        p.accentInk,
        p.accent.withValues(alpha: .26),
      ),
      AccountBadgeTone.warm => (
        p.accentWarm.withValues(alpha: p.isDark ? .13 : .08),
        p.accentWarm,
        p.accentWarm.withValues(alpha: .30),
      ),
      _ => (p.panel, p.muted, p.line),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(icon, size: 15, color: fg),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 12.2,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      message,
                      style: TextStyle(
                        fontSize: 11.8,
                        color: p.ink,
                        height: 1.42,
                      ),
                    ),
                    if (hint.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        hint,
                        style: TextStyle(
                          fontSize: 11.2,
                          color: p.muted,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 9),
            Wrap(
              spacing: 8,
              runSpacing: 7,
              children: [
                for (final action in actions)
                  if (action.primary)
                    TactilePress(
                      enabled: action.enabled,
                      pressedScale: 0.96,
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          textStyle: const TextStyle(
                            fontFamily: 'PingFang SC',
                            fontFamilyFallback: musicFontFallback,
                            fontSize: 11.8,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: action.enabled ? action.onPressed : null,
                        icon: Icon(action.icon, size: 14),
                        label: Text(action.label),
                      ),
                    )
                  else
                    OutlinedButton.icon(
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
                      onPressed: action.enabled ? action.onPressed : null,
                      icon: Icon(action.icon, size: 14),
                      label: Text(action.label),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
