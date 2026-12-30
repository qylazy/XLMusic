part of 'account_page.dart';

/// A single entry per service. All credential, permission and player actions
/// still go through AccountPage and its existing consent and recovery flows.
class _AccountDirectory extends StatelessWidget {
  const _AccountDirectory({
    required this.controller,
    required this.states,
    required this.compact,
    required this.qrBusy,
    required this.onManage,
    required this.onQuick,
    required this.onConnectPlayer,
    required this.onInstall,
    required this.onEnable,
  });

  final AccountController controller;
  final List<AccountState> states;
  final bool compact;
  final bool Function(AccountPlatform) qrBusy;
  final ValueChanged<AccountPlatform> onManage;
  final ValueChanged<AccountState> onQuick,
      onConnectPlayer,
      onInstall,
      onEnable;

  bool _signedIn(AccountState state) =>
      state.installed &&
      state.enabled &&
      (state.authorized || _webProfile(state) != null);

  AccountWebSnapshot? _webProfile(AccountState s) {
    if (!s.installed || !s.enabled || s.desktop || !supportsWebSessionSync(s)) {
      return null;
    }
    final web = controller.webSnapshot(s.platform);
    return web?.state == 'signedIn' ? web : null;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ordered = [
      for (final s in states)
        if (_signedIn(s)) s,
      for (final s in states)
        if (!_signedIn(s) && controller.qrMethods(s.platform).isNotEmpty) s,
      for (final s in states)
        if (!_signedIn(s) && controller.qrMethods(s.platform).isEmpty) s,
    ];
    return Material(
      key: const ValueKey('account-directory'),
      color: p.panel,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.line),
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (index, state) in ordered.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                thickness: 1,
                color: p.line,
                indent: compact ? 56 : 70,
                endIndent: compact ? 10 : 16,
              ),
            _row(context, state),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, AccountState s) {
    final p = context.palette;
    final platform = s.platform;
    final title = localizedPlatformName(context, platform);
    final web = _webProfile(s);
    final qr = controller.qrMethods(platform).isNotEmpty;
    final scanning = qrBusy(platform);
    final signedIn = _signedIn(s);
    final qrRetry =
        s.installed &&
        s.enabled &&
        s.authorization == AccountAuthorization.unavailable;
    final player = controller.canStartPlayerConnection(platform);
    final name = (s.authorized ? s.profile?.name : web?.name)?.trim() ?? '';
    final busy = s.busy || scanning;
    String t(String cn, String en) => tr(context, cn, en);
    void manage() => onManage(platform);

    final String status;
    String? label;
    VoidCallback? action;
    if (busy) {
      status = scanning
          ? t('等待扫码确认', 'Waiting for confirmation')
          : t('正在连接…', 'Connecting…');
    } else if (s.installed && !s.enabled) {
      status = t('已停用', 'Disabled');
      label = t('启用', 'Enable');
      action = () => onEnable(s);
    } else if (signedIn) {
      final detail = s.desktop
          ? t('本机已连接', 'Local player connected')
          : s.authorized
          ? t('已登录', 'Signed in')
          : t('网页登录', 'Signed in on web');
      status = name.isEmpty || s.desktop ? detail : '$detail · $name';
      if (qr && s.authorized && s.capabilities.canReadPlaylists) {
        label = t('查看歌单', 'Playlists');
        action = () => onQuick(s);
      }
    } else if (qr) {
      status = qrRetry ? t('登录状态待确认', 'Check sign-in') : t('未登录', 'Signed out');
      label = qrRetry ? t('重新检查', 'Retry') : t('扫码登录', 'Scan to sign in');
      action = () => onQuick(s);
    } else if (player) {
      status = windowsDesktop
          ? t('请先在播放器中播放一首歌', 'Start a song in the desktop app first.')
          : t(
              '首次连接会打开播放器并请求自动化权限',
              'Opens the player and requests Automation access.',
            );
      label = t('连接本机', 'Connect player');
      action = () => onConnectPlayer(s);
    } else {
      status = platform == AccountPlatform.soda
          ? t('仅支持官方客户端', 'Official app only')
          : t('未连接', 'Not connected');
      if (!s.installed) {
        label = t('设置', 'Set up');
        action = () => onInstall(s);
      }
    }

    final manageLabel = t('管理 $title', 'Manage $title');
    return InkWell(
      key: ValueKey('account-row-${platform.name}'),
      onTap: manage,
      hoverColor: p.panelHover,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          compact ? 12 : 18,
          compact ? 10 : 14,
          8,
          compact ? 10 : 14,
        ),
        child: Row(
          children: [
            AccountPlatformIcon(platform: platform, size: compact ? 32 : 38),
            SizedBox(width: compact ? 12 : 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: p.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    status,
                    maxLines: player && !signedIn ? 3 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: signedIn ? p.accentInk : p.muted,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: compact ? 6 : 12),
            if (label != null)
              OutlinedButton(
                key: ValueKey(
                  qr && !(s.installed && !s.enabled)
                      ? 'account-quick-qr-${platform.name}'
                      : 'account-action-${platform.name}',
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(82, 36),
                  padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 15),
                ),
                onPressed: action,
                child: Text(label),
              ),
            if (!compact) const SizedBox(width: 6),
            IconButton(
              key: ValueKey('account-manage-${platform.name}'),
              tooltip: manageLabel,
              icon: Icon(Icons.chevron_right_rounded, color: p.muted, size: 21),
              onPressed: manage,
            ),
          ],
        ),
      ),
    );
  }
}
