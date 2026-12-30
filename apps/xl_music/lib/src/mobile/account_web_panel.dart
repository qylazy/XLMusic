import 'package:material_ui/material_ui.dart';

import '../account_ui.dart';
import '../account_web_ui.dart';
import '../accounts.dart' hide AccountPage;
import '../app_language.dart';
import 'account_mobile_channel.dart';
import 'neon_tokens.dart';

/// Mobile-native isolated website session & manual snapshot panel.
///
/// Used as a primary path for Apple Music on Android (where no Apple Music
/// developer token is bundled), for QQ official automatic web sessions, and as
/// a manual backup workspace for NetEase / QQ / KuGou.
class MobileAccountWebPanel extends StatelessWidget {
  const MobileAccountWebPanel({
    required this.state,
    required this.snapshot,
    required this.webContext,
    required this.onNavigateLogin,
    required this.onNavigateLibrary,
    required this.onSync,
    required this.onSelectPlaylist,
    required this.onSelectTrack,
    this.qqAutoSignInSession = false,
    this.onQqWindowSignIn,
    this.onOpenWebLibrary,
    this.onClearSession,
    super.key,
  });

  final AccountState state;
  final AccountWebSnapshot? snapshot;
  final AccountWebContext webContext;
  final VoidCallback onNavigateLogin;
  final VoidCallback onNavigateLibrary;
  final VoidCallback onSync;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final ValueChanged<AccountItem> onSelectTrack;
  final bool qqAutoSignInSession;
  final VoidCallback? onQqWindowSignIn;
  final VoidCallback? onOpenWebLibrary;
  final VoidCallback? onClearSession;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final platform = state.platform;
    final platformName = localizedPlatformName(context, platform);
    final isApple = platform == AccountPlatform.apple;
    final hasError = webContext.lastError != null;
    final (statusLabel, badgeTone, statusIcon) = describeWebSnapshotStatus(
      snapshot,
      invalidated: webContext.snapshotInvalidated,
      hasError: hasError,
    );
    final mobileTone = switch (badgeTone) {
      AccountBadgeTone.accent => MobileTone.accent,
      AccountBadgeTone.secondary => MobileTone.secondary,
      AccountBadgeTone.warm => MobileTone.warning,
      AccountBadgeTone.danger => MobileTone.danger,
      AccountBadgeTone.neutral => MobileTone.neutral,
    };
    final isLoading = snapshot?.state == 'loading';
    final isSignedIn = snapshot?.state == 'signedIn';

    return MobileGroupCard(
      key: ValueKey('mobile-web-panel-${platform.name}'),
      borderColor: isSignedIn
          ? t.accentSecondary.withValues(alpha: t.isDark ? .42 : .32)
          : t.hairline,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.language_rounded,
                size: 17,
                color: t.accentSecondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isApple
                      ? tr(
                          context,
                          'Apple Music 官网同步',
                          'Apple Music web sync',
                        )
                      : qqAutoSignInSession && isSignedIn
                      ? tr(context, '官方 QQ 网页会话', 'Official QQ web')
                      : tr(context, '官网同步', 'Website sync'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.labelLarge(t).copyWith(fontSize: 14),
                ),
              ),
              const SizedBox(width: 8),
              MobileTonePill(
                label: statusLabel,
                tone: mobileTone,
                icon: statusIcon,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            qqAutoSignInSession && isSignedIn
                ? tr(
                    context,
                    '独立网页会话，自动读取曲库；封面默认匿名加载。',
                    'Isolated web session with auto-sync; artwork loads anonymously.',
                  )
                : tr(
                    context,
                    '独立网页会话，仅手动读取可见曲库，不采集密码或 Cookie。',
                    'Isolated web session. Manual read-only sync; no password or cookie capture.',
                  ),
            style: NeonTypography.bodySmall(t).copyWith(height: 1.4),
          ),
          if (!qqAutoSignInSession || !isSignedIn) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: ValueKey('mobile-web-login-${platform.name}'),
                  onPressed: state.busy ? null : onNavigateLogin,
                  icon: const Icon(Icons.login_rounded, size: 16.5),
                  label: Text(tr(context, '登录页', 'Sign-in')),
                ),
                OutlinedButton.icon(
                  key: ValueKey('mobile-web-library-${platform.name}'),
                  onPressed: state.busy ? null : onNavigateLibrary,
                  icon: const Icon(Icons.library_music_outlined, size: 16.5),
                  label: Text(tr(context, '曲库页', 'Library')),
                ),
                FilledButton.tonalIcon(
                  key: ValueKey('mobile-web-sync-${platform.name}'),
                  onPressed: state.busy ? null : onSync,
                  icon: const Icon(Icons.sync_rounded, size: 16.5),
                  label: Text(
                    isLoading && state.busy
                        ? tr(context, '同步中…', 'Syncing…')
                        : tr(context, '同步', 'Sync'),
                  ),
                ),
              ],
            ),
          ],
          _MobileWebBody(
            state: state,
            platformName: platformName,
            snapshot: snapshot,
            webContext: webContext,
            qqAutoSignInSession: qqAutoSignInSession,
            onQqWindowSignIn: onQqWindowSignIn,
            onOpenWebLibrary: onOpenWebLibrary,
            onNavigateLogin: onNavigateLogin,
            onNavigateLibrary: onNavigateLibrary,
            onSync: onSync,
            onSelectPlaylist: onSelectPlaylist,
            onSelectTrack: onSelectTrack,
          ),
          if (onClearSession != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: ValueKey('mobile-web-clear-${platform.name}'),
                onPressed: state.busy ? null : onClearSession,
                icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                label: Text(tr(context, '清除网页会话', 'Clear web session')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MobileWebBody extends StatelessWidget {
  const _MobileWebBody({
    required this.state,
    required this.platformName,
    required this.snapshot,
    required this.webContext,
    required this.qqAutoSignInSession,
    required this.onQqWindowSignIn,
    required this.onOpenWebLibrary,
    required this.onNavigateLogin,
    required this.onNavigateLibrary,
    required this.onSync,
    required this.onSelectPlaylist,
    required this.onSelectTrack,
  });

  final AccountState state;
  final String platformName;
  final AccountWebSnapshot? snapshot;
  final AccountWebContext webContext;
  final bool qqAutoSignInSession;
  final VoidCallback? onQqWindowSignIn;
  final VoidCallback? onOpenWebLibrary;
  final VoidCallback onNavigateLogin;
  final VoidCallback onNavigateLibrary;
  final VoidCallback onSync;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final ValueChanged<AccountItem> onSelectTrack;

  @override
  Widget build(BuildContext context) {
    final body = _buildContent(context);
    if (body == null) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(top: 10), child: body);
  }

  Widget? _buildContent(BuildContext context) {
    final current = snapshot;
    if (current != null) {
      return switch (current.state) {
        'signedIn' => _SignedInMobileWebSnapshot(
          platform: state.platform,
          platformName: platformName,
          busy: state.busy,
          snapshot: current,
          lastTargetId: webContext.lastTargetId,
          qqAutoSignInSession: qqAutoSignInSession,
          onOpenWebLibrary: onOpenWebLibrary,
          onNavigateLibrary: onNavigateLibrary,
          onSync: onSync,
          onSelectPlaylist: onSelectPlaylist,
          onSelectTrack: onSelectTrack,
        ),
        'signedOut' => _WebStateCard(
          icon: Icons.person_off_outlined,
          tone: MobileTone.warning,
          title: tr(context, '官网未登录', 'Signed out on website'),
          message: current.message.isNotEmpty
              ? current.message
              : tr(
                  context,
                  '在 $platformName 官网登录后再点击同步。',
                  'Sign in on $platformName first, then sync.',
                ),
          actions: [
            _WebCardAction(
              label: tr(context, '去登录', 'Sign in'),
              icon: Icons.login_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onNavigateLogin,
            ),
            _WebCardAction(
              label: tr(context, '同步', 'Sync'),
              icon: Icons.sync_rounded,
              enabled: !state.busy,
              onPressed: onSync,
            ),
          ],
        ),
        'loading' => _WebStateCard(
          icon: Icons.hourglass_top_rounded,
          tone: MobileTone.accent,
          title: state.busy
              ? tr(context, '正在同步…', 'Syncing…')
              : tr(context, '页面仍在加载', 'Page still loading'),
          message: current.message.isNotEmpty
              ? current.message
              : tr(context, '加载完成后再同步。', 'Sync once loaded.'),
          actions: state.busy
              ? const []
              : [
                  _WebCardAction(
                    label: tr(context, '重新同步', 'Sync again'),
                    icon: Icons.sync_rounded,
                    primary: true,
                    enabled: !state.busy,
                    onPressed: onSync,
                  ),
                ],
        ),
        _ => _WebStateCard(
          icon: Icons.help_outline_rounded,
          tone: MobileTone.warning,
          title: tr(context, '未识别到登录态', 'Status unknown'),
          message: current.message.isNotEmpty
              ? current.message
              : tr(
                  context,
                  '请切换到官网登录或曲库页后再同步。',
                  'Open sign-in or library page, then sync.',
                ),
          actions: [
            _WebCardAction(
              label: tr(context, '登录页', 'Sign-in'),
              icon: Icons.login_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onNavigateLogin,
            ),
            _WebCardAction(
              label: tr(context, '重新同步', 'Sync'),
              icon: Icons.sync_rounded,
              enabled: !state.busy,
              onPressed: onSync,
            ),
          ],
        ),
      };
    }

    if (webContext.lastError case final error?) {
      if (error.code == AccountErrorCode.webRuntime) {
        return _WebStateCard(
          icon: Icons.web_asset_off_rounded,
          tone: MobileTone.warning,
          title: tr(context, '无法打开网页登录页', 'Web sign-in unavailable'),
          message: error.message,
          actions: [
            _WebCardAction(
              label: tr(context, '重试', 'Retry'),
              icon: Icons.open_in_new_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onNavigateLogin,
            ),
          ],
        );
      }
      final isClosed = error.code == AccountErrorCode.webClosed;
      final isTimeout = error.code == AccountErrorCode.timeout;
      return _WebStateCard(
        icon: isClosed
            ? Icons.tab_unselected_rounded
            : isTimeout
            ? Icons.timer_off_outlined
            : Icons.error_outline_rounded,
        tone: MobileTone.warning,
        title: isClosed
            ? tr(context, '官网页面已关闭', 'Web page closed')
            : isTimeout
            ? tr(context, '同步超时', 'Sync timed out')
            : tr(context, '同步未完成', 'Sync incomplete'),
        message: error.message,
        actions: [
          if (isClosed && onQqWindowSignIn != null)
            _WebCardAction(
              label: tr(context, '官方 QQ 登录', 'Official QQ'),
              icon: Icons.qr_code_scanner_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onQqWindowSignIn!,
            ),
          _WebCardAction(
            label: tr(context, '登录页', 'Sign-in'),
            icon: Icons.login_rounded,
            primary: isClosed && onQqWindowSignIn == null,
            enabled: !state.busy,
            onPressed: onNavigateLogin,
          ),
          if (!isClosed)
            _WebCardAction(
              label: tr(context, '重试同步', 'Sync again'),
              icon: Icons.sync_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onSync,
            ),
        ],
      );
    }

    if (webContext.lastAction != null) {
      return switch (webContext.lastAction!) {
        AccountWebActionKind.playlist => _WebStateCard(
          icon: Icons.playlist_play_rounded,
          tone: MobileTone.accent,
          title: webContext.lastTargetName ?? tr(context, '已打开歌单', 'Playlist opened'),
          message: tr(
            context,
            '加载后点击下方同步当前页曲目。',
            'Tap sync after tracks load.',
          ),
          actions: [
            _WebCardAction(
              label: tr(context, '同步曲目', 'Sync tracks'),
              icon: Icons.sync_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onSync,
            ),
            _WebCardAction(
              label: tr(context, '返回曲库页', 'Library'),
              icon: Icons.library_music_outlined,
              enabled: !state.busy,
              onPressed: onNavigateLibrary,
            ),
          ],
        ),
        AccountWebActionKind.track => _WebStateCard(
          icon: Icons.music_note_rounded,
          tone: MobileTone.accent,
          title: webContext.lastTargetName ?? tr(context, '已打开单曲', 'Track opened'),
          message: tr(context, '请在官网页面内播放。', 'Play inside the website.'),
          actions: [
            _WebCardAction(
              label: tr(context, '返回曲库页', 'Library'),
              icon: Icons.library_music_outlined,
              primary: true,
              enabled: !state.busy,
              onPressed: onNavigateLibrary,
            ),
          ],
        ),
        AccountWebActionKind.login => _WebStateCard(
          icon: Icons.login_rounded,
          tone: MobileTone.accent,
          title: tr(context, '已打开官网登录页', 'Sign-in page opened'),
          message: tr(
            context,
            '在 $platformName 官网登录后点击同步。',
            'Sign in on $platformName, then tap Sync.',
          ),
          actions: [
            _WebCardAction(
              label: tr(context, '登录完成后同步', 'Sync after sign-in'),
              icon: Icons.sync_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onSync,
            ),
          ],
        ),
        AccountWebActionKind.library ||
        AccountWebActionKind.open => _WebStateCard(
          icon: Icons.library_music_outlined,
          tone: MobileTone.neutral,
          title: tr(context, '已打开官网页面', 'Website opened'),
          message: tr(
            context,
            '页面加载完成后点击同步。',
            'Tap sync once the page loads.',
          ),
          actions: [
            _WebCardAction(
              label: tr(context, '立即同步', 'Sync now'),
              icon: Icons.sync_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onSync,
            ),
          ],
        ),
      };
    }

    if (webContext.snapshotInvalidated) {
      return _WebStateCard(
        icon: Icons.refresh_rounded,
        tone: MobileTone.warning,
        title: tr(context, '官网快照已失效', 'Snapshot expired'),
        message: tr(
          context,
          '页面已切换或关闭，请重新同步。',
          'Page changed or closed. Sync again.',
        ),
        actions: [
          if (onQqWindowSignIn != null)
            _WebCardAction(
              label: tr(context, '官方 QQ 登录', 'Official QQ'),
              icon: Icons.qr_code_scanner_rounded,
              primary: true,
              enabled: !state.busy,
              onPressed: onQqWindowSignIn!,
            ),
          _WebCardAction(
            label: tr(context, '重新同步', 'Sync again'),
            icon: Icons.sync_rounded,
            primary: onQqWindowSignIn == null,
            enabled: !state.busy,
            onPressed: onSync,
          ),
        ],
      );
    }

    return null;
  }
}

class _SignedInMobileWebSnapshot extends StatelessWidget {
  const _SignedInMobileWebSnapshot({
    required this.platform,
    required this.platformName,
    required this.busy,
    required this.snapshot,
    required this.lastTargetId,
    required this.qqAutoSignInSession,
    required this.onOpenWebLibrary,
    required this.onNavigateLibrary,
    required this.onSync,
    required this.onSelectPlaylist,
    required this.onSelectTrack,
  });

  final AccountPlatform platform;
  final String platformName;
  final bool busy;
  final AccountWebSnapshot snapshot;
  final String? lastTargetId;
  final bool qqAutoSignInSession;
  final VoidCallback? onOpenWebLibrary;
  final VoidCallback onNavigateLibrary;
  final VoidCallback onSync;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final ValueChanged<AccountItem> onSelectTrack;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final hasName = snapshot.name.trim().isNotEmpty;
    final hasPlaylists = snapshot.playlists.isNotEmpty;
    final hasTracks = snapshot.tracks.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasName || snapshot.message.trim().isNotEmpty)
          Row(
            children: [
              Icon(
                Icons.account_circle_outlined,
                size: 16,
                color: t.accentSecondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  hasName ? snapshot.name : snapshot.message.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.bodyMedium(t).copyWith(color: t.ink),
                ),
              ),
            ],
          ),
        if (onOpenWebLibrary != null) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            key: ValueKey('mobile-web-open-library-${platform.name}'),
            onPressed: busy ? null : onOpenWebLibrary,
            icon: const Icon(Icons.library_music_rounded, size: 17.5),
            label: Text(
              qqAutoSignInSession
                  ? tr(context, '前往 QQ 音乐曲库', 'Open QQ Music library')
                  : tr(context, '前往官网曲库', 'Open web library'),
            ),
          ),
        ],
        if (!hasPlaylists && !hasTracks && !qqAutoSignInSession) ...[
          const SizedBox(height: 10),
          _WebStateCard(
            icon: Icons.inbox_outlined,
            tone: MobileTone.neutral,
            title: tr(context, '当前页未识别到歌单或曲目', 'No playlists or tracks found'),
            message: tr(
              context,
              '打开官网曲库页后再重新同步。',
              'Open your web library page and sync again.',
            ),
            actions: [
              _WebCardAction(
                label: tr(context, '曲库页', 'Web library'),
                icon: Icons.library_music_outlined,
                primary: true,
                enabled: !busy,
                onPressed: onNavigateLibrary,
              ),
              _WebCardAction(
                label: tr(context, '重新同步', 'Sync again'),
                icon: Icons.sync_rounded,
                enabled: !busy,
                onPressed: onSync,
              ),
            ],
          ),
        ],
        if (hasPlaylists) ...[
          const SizedBox(height: 10),
          _WebItemListBox(
            title: tr(
              context,
              '可见歌单（${snapshot.playlists.length}）',
              'Playlists (${snapshot.playlists.length})',
            ),
            icon: Icons.queue_music_rounded,
            trailingIcon: qqAutoSignInSession
                ? Icons.chevron_right_rounded
                : Icons.open_in_new_rounded,
            items: snapshot.playlists,
            selectedId: lastTargetId,
            busy: busy,
            onTap: onSelectPlaylist,
          ),
        ],
        if (hasTracks) ...[
          const SizedBox(height: 10),
          _WebItemListBox(
            title: snapshot.showsFavorites
                ? tr(
                    context,
                    '我喜欢的（${snapshot.tracks.length}）',
                    'Favorites (${snapshot.tracks.length})',
                  )
                : tr(
                    context,
                    '可见曲目（${snapshot.tracks.length}）',
                    'Tracks (${snapshot.tracks.length})',
                  ),
            icon: Icons.music_note_rounded,
            trailingIcon: qqAutoSignInSession
                ? (snapshot.showsFavorites ? Icons.chevron_right_rounded : null)
                : Icons.open_in_new_rounded,
            items: snapshot.tracks,
            selectedId: lastTargetId,
            busy: busy,
            onTap: qqAutoSignInSession
                ? (snapshot.showsFavorites ? onSelectTrack : null)
                : onSelectTrack,
          ),
        ],
        if (!hasPlaylists && hasTracks && !qqAutoSignInSession) ...[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: busy ? null : onNavigateLibrary,
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              label: Text(
                tr(context, '返回歌单列表', 'Back to playlists'),
                style: TextStyle(color: t.accentInk),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _WebItemListBox extends StatelessWidget {
  const _WebItemListBox({
    required this.title,
    required this.icon,
    required this.trailingIcon,
    required this.items,
    required this.selectedId,
    required this.busy,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final IconData? trailingIcon;
  final List<AccountItem> items;
  final String? selectedId;
  final bool busy;
  final ValueChanged<AccountItem>? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.surfaceMuted,
        borderRadius: NeonRadius.control,
        border: Border.all(color: t.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: t.accentSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.labelLarge(t).copyWith(fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.separated(
              shrinkWrap: true,
              primary: false,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final item = items[index];
                final selected = item.id == selectedId;
                final enabled = !busy && onTap != null;
                return MobileFocusablePress(
                  enabled: enabled,
                  onTap: enabled ? () => onTap!(item) : null,
                  borderRadius: BorderRadius.circular(10),
                  semanticsLabel: item.name,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? t.accentSecondary.withValues(
                              alpha: t.isDark ? .18 : .10,
                            )
                          : t.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected
                            ? t.accentSecondary.withValues(alpha: .36)
                            : t.hairline,
                        width: 0.75,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NeonTypography.bodyLarge(t).copyWith(
                                  fontSize: 13.5,
                                  color: selected ? t.accentSecondary : t.ink,
                                ),
                              ),
                              if (item.subtitle.trim().isNotEmpty)
                                Text(
                                  item.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: NeonTypography.bodySmall(t)
                                      .copyWith(fontSize: 11.5),
                                ),
                            ],
                          ),
                        ),
                        if (trailingIcon != null) ...[
                          const SizedBox(width: 8),
                          Icon(
                            trailingIcon,
                            size: 16,
                            color: selected ? t.accentSecondary : t.subtle,
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

final class _WebCardAction {
  const _WebCardAction({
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

class _WebStateCard extends StatelessWidget {
  const _WebStateCard({
    required this.icon,
    required this.tone,
    required this.title,
    required this.message,
    required this.actions,
  });

  final IconData icon;
  final MobileTone tone;
  final String title;
  final String message;
  final List<_WebCardAction> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final (bg, fg, border) = resolveMobileTone(t, tone);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: NeonRadius.control,
        border: Border.all(color: border, width: 0.85),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(icon, size: 17, color: fg),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: NeonTypography.labelLarge(t)
                          .copyWith(fontSize: 13.2),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      message,
                      style: NeonTypography.bodySmall(t)
                          .copyWith(color: t.ink, height: 1.42),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final action in actions)
                  if (action.primary)
                    FilledButton.tonalIcon(
                      onPressed: action.enabled ? action.onPressed : null,
                      icon: Icon(action.icon, size: 16),
                      label: Text(action.label),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: action.enabled ? action.onPressed : null,
                      icon: Icon(action.icon, size: 16),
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
