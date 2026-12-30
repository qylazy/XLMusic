import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../account_ui.dart';
import '../account_web_ui.dart';
import '../accounts.dart' hide AccountPage;
import '../app_language.dart';
import '../design.dart';
import 'account_mobile_channel.dart';
import 'account_web_panel.dart';
import 'linked_player.dart';
import 'neon_motion.dart';
import 'neon_primitives.dart';
import 'neon_sheets.dart';
import 'neon_tokens.dart';

/// Holds per-platform ephemeral UI state for the mobile account screens.
final class MobilePlatformSessionState {
  bool showHosts = false;
  bool showSpotifyConfig = false;
  bool showWebFallback = false;
  bool showConnectLibrary = false;
  bool qqAutoSignInSession = false;

  bool loadingPlaylists = false;
  bool playlistsLoaded = false;
  bool loadingTracks = false;
  bool loadingDevices = false;

  int playlistsRequestId = 0;
  int tracksRequestId = 0;
  int devicesRequestId = 0;

  List<AccountItem> playlists = const [];
  int? playlistsNextOffset;
  String? playlistsError;
  AccountItem? selectedPlaylist;

  List<AccountItem> tracks = const [];
  int? tracksNextOffset;
  String? tracksError;

  List<AccountDevice> devices = const [];
  String? selectedDeviceId;

  AccountWebActionKind? webAction;
  String? webTargetName;
  String? webTargetId;
  bool webInvalidated = false;
  AccountException? webError;
  bool hadWebSnapshot = false;
  bool webActionInFlight = false;
  String? sodaError;

  AccountWebContext get webContext => AccountWebContext(
    lastAction: webAction,
    lastTargetName: webTargetName,
    lastTargetId: webTargetId,
    snapshotInvalidated: webInvalidated,
    lastError: webError,
  );

  void clearApiLibraryData() {
    showConnectLibrary = false;
    loadingPlaylists = false;
    playlistsLoaded = false;
    loadingTracks = false;
    loadingDevices = false;
    playlistsRequestId++;
    tracksRequestId++;
    devicesRequestId++;
    playlists = const [];
    playlistsNextOffset = null;
    playlistsError = null;
    selectedPlaylist = null;
    tracks = const [];
    tracksNextOffset = null;
    tracksError = null;
    devices = const [];
    selectedDeviceId = null;
  }

  void clearWebContext() {
    showWebFallback = false;
    qqAutoSignInSession = false;
    webAction = null;
    webTargetName = null;
    webTargetId = null;
    webInvalidated = false;
    webError = null;
    hadWebSnapshot = false;
    webActionInFlight = false;
  }

  void clearAll() {
    clearApiLibraryData();
    clearWebContext();
    sodaError = null;
  }
}

/// First-time mobile consent sheet for non-QR platforms (Apple Music / Spotify).
Future<AccountInstallChoice> showMobileInstallConsentSheet(
  BuildContext context,
  AccountState state,
) async {
  final platform = state.platform;
  final platformName = localizedPlatformName(context, platform);
  final hosts = effectiveAccountHosts(state);
  final isApple = platform == AccountPlatform.apple;
  final isSpotify = platform == AccountPlatform.spotify;

  final choice = await showNeonSheet<AccountInstallChoice>(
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
              Navigator.of(sheetContext).pop(AccountInstallChoice.cancel),
        },
        child: Focus(
          autofocus: true,
          child: Column(
            key: ValueKey('mobile-install-consent-${platform.name}'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NeonSheetHeader(
                leading: AccountPlatformIcon(platform: platform, size: 36),
                title: tr(
                  sheetContext,
                  '启用「$platformName」？',
                  'Set up $platformName?',
                ),
                subtitle: tr(
                  sheetContext,
                  '按需启用 · 仅在操作后联网',
                  'Opt-in · Connects only on action',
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
                            if (isApple) ...[
                              _InstallScopeLine(
                                supported: true,
                                text: tr(
                                  sheetContext,
                                  'Android 版不含开发者令牌，支持隔离官网同步歌单，以及本机媒体联动控播。',
                                  'No developer token on Android. Use isolated web sync for playlists and local media controls.',
                                ),
                              ),
                              _InstallScopeLine(
                                supported: false,
                                text: tr(
                                  sheetContext,
                                  '不采集 Apple ID 密码；无法单独读取「我喜欢的」。',
                                  'No Apple ID capture; separate Favorites are unavailable.',
                                ),
                              ),
                            ] else if (isSpotify) ...[
                              _InstallScopeLine(
                                supported: true,
                                text: tr(
                                  sheetContext,
                                  '云端支持官方 OAuth PKCE（仅需公开 Client ID）与 Spotify Connect；也支持免配置本机媒体联动。',
                                  'Supports official OAuth PKCE (public Client ID only), Spotify Connect, and zero-config local media controls.',
                                ),
                              ),
                              _InstallScopeLine(
                                supported: true,
                                text: tr(
                                  sheetContext,
                                  '令牌仅存于${mobileCredentialStoreLabel(sheetContext)}，可随时注销清理。',
                                  'Tokens stay in ${mobileCredentialStoreLabel(sheetContext)} and can be revoked anytime.',
                                ),
                              ),
                            ] else ...[
                              _InstallScopeLine(
                                supported: state.capabilities.canOpenWebsite,
                                text: state.capabilities.description,
                              ),
                            ],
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
                          FilledButton(
                            key: const ValueKey('mobile-install-connect'),
                            onPressed: () {
                              NeonHaptics.trigger(NeonHapticKind.light);
                              Navigator.of(sheetContext)
                                  .pop(AccountInstallChoice.connect);
                            },
                            child: Text(
                              tr(sheetContext, '启用并继续', 'Enable & continue'),
                            ),
                          ),
                          Row(
                            spacing: 8,
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () =>
                                      Navigator.of(sheetContext)
                                          .pop(AccountInstallChoice.install),
                                  child: Text(
                                    tr(sheetContext, '仅安装', 'Install only'),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: TextButton(
                                  onPressed: () =>
                                      Navigator.of(sheetContext)
                                          .pop(AccountInstallChoice.cancel),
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
                                    .pop(AccountInstallChoice.cancel),
                            child: Text(tr(sheetContext, '取消', 'Cancel')),
                          ),
                          OutlinedButton(
                            onPressed: () =>
                                Navigator.of(sheetContext)
                                    .pop(AccountInstallChoice.install),
                            child: Text(
                              tr(sheetContext, '仅安装', 'Install only'),
                            ),
                          ),
                          Expanded(
                            child: FilledButton(
                              key: const ValueKey('mobile-install-connect'),
                              onPressed: () {
                                NeonHaptics.trigger(NeonHapticKind.light);
                                Navigator.of(sheetContext)
                                    .pop(AccountInstallChoice.connect);
                              },
                              child: Text(
                                tr(sheetContext, '启用并继续', 'Enable & continue'),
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
  return choice ?? AccountInstallChoice.cancel;
}

class _InstallScopeLine extends StatelessWidget {
  const _InstallScopeLine({required this.supported, required this.text});

  final bool supported;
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
            supported
                ? Icons.check_circle_outline_rounded
                : Icons.info_outline_rounded,
            size: 15.5,
            color: supported ? t.accentInk : t.muted,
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

/// Mobile destructive confirmation sheet for uninstalling a platform account.
Future<bool> showMobileUninstallSheet(
  BuildContext context,
  AccountState state,
) {
  final name = localizedPlatformName(context, state.platform);
  return showNeonConfirmSheet(
    context,
    title: tr(context, '卸载「$name」账号插件？', 'Uninstall $name?'),
    message: tr(
      context,
      '将移除本机配置并清理该平台的加密凭据与隔离网页会话。本地音乐与独立歌词源不受影响。',
      'Removes local settings, encrypted credentials, and isolated web sessions for this platform. Local music and lyric sources stay untouched.',
    ),
    confirmLabel: tr(context, '确认卸载', 'Uninstall'),
    cancelLabel: tr(context, '取消', 'Cancel'),
    destructive: true,
    icon: Icons.delete_outline_rounded,
  );
}

/// Complete mobile account detail workspace for any of the 6 platforms.
class MobileAccountDetailView extends StatelessWidget {
  const MobileAccountDetailView({
    required this.controller,
    this.localSectionKey,
    required this.state,
    required this.session,
    required this.webSnapshot,
    required this.hasQrLogin,
    this.onCleanLoginImages,
    required this.supportsQqWindowSignIn,
    required this.qqAutoSignInSession,
    required this.hasQqWechatMethod,
    required this.qrActive,
    required this.canUsePlayer,
    required this.canStartPlayer,
    required this.playerStatus,
    required this.mediaAccess,
    required this.spotifyClientId,
    required this.onOpenLibrary,
    required this.onInstall,
    required this.onToggleEnabled,
    required this.onUninstall,
    required this.onStartQrLogin,
    required this.onStartQqWindowSignIn,
    required this.onStartQqWechatQr,
    required this.onRecheckQrLogin,
    required this.onLogin,
    required this.onCancelLogin,
    required this.onLogout,
    required this.onConnectPlayer,
    this.onOpenPlayerApp,
    required this.onPlayerAction,
    required this.onRequestMediaAccess,
    required this.onRefreshMediaAccess,
    required this.onOpenWebsite,
    required this.onToggleWebFallback,
    required this.onNavigateWebLogin,
    required this.onNavigateWebLibrary,
    required this.onSyncWebsite,
    required this.onSelectWebPlaylist,
    required this.onSelectWebTrack,
    required this.onOpenSodaClient,
    required this.onToggleHosts,
    required this.onToggleSpotifyConfig,
    required this.onSaveSpotifyClientId,
    required this.onSaveAndConnectSpotify,
    required this.onClearSpotifyClientId,
    required this.onOpenSpotifyDashboard,
    required this.onOpenSpotifyAccessSettings,
    required this.onReadSpotifyProfile,
    required this.onRefreshDevices,
    required this.onSelectDevice,
    required this.onToggleConnectLibrary,
    required this.onRefreshPlaylists,
    required this.onLoadMorePlaylists,
    required this.onSelectPlaylist,
    required this.onRetryTracks,
    required this.onLoadMoreTracks,
    required this.onPlayTrack,
    required this.onPause,
    required this.onResume,
    super.key,
  });

  final AccountController controller;
  final AccountState state;
  final MobilePlatformSessionState session;
  final AccountWebSnapshot? webSnapshot;
  final bool hasQrLogin;
  final VoidCallback? onCleanLoginImages;
  final bool supportsQqWindowSignIn;
  final bool qqAutoSignInSession;
  final bool hasQqWechatMethod;
  final bool qrActive;
  final bool canUsePlayer;
  final bool canStartPlayer;
  final DesktopPlayerStatus? playerStatus;
  final bool? mediaAccess;
  final Key? localSectionKey;
  final String? spotifyClientId;

  final ValueChanged<bool> onOpenLibrary;
  final VoidCallback onInstall;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback onUninstall;
  final VoidCallback onStartQrLogin;
  final VoidCallback onStartQqWindowSignIn;
  final VoidCallback onStartQqWechatQr;
  final VoidCallback onRecheckQrLogin;
  final VoidCallback onLogin;
  final VoidCallback onCancelLogin;
  final VoidCallback onLogout;
  final VoidCallback onConnectPlayer;
  final VoidCallback? onOpenPlayerApp;
  final ValueChanged<DesktopPlayerAction> onPlayerAction;
  final VoidCallback onRequestMediaAccess;
  final VoidCallback onRefreshMediaAccess;
  final VoidCallback onOpenWebsite;
  final VoidCallback onToggleWebFallback;
  final VoidCallback onNavigateWebLogin;
  final VoidCallback onNavigateWebLibrary;
  final VoidCallback onSyncWebsite;
  final ValueChanged<AccountItem> onSelectWebPlaylist;
  final ValueChanged<AccountItem> onSelectWebTrack;
  final VoidCallback onOpenSodaClient;
  final VoidCallback onToggleHosts;
  final VoidCallback onToggleSpotifyConfig;
  final Future<void> Function(String value) onSaveSpotifyClientId;
  final Future<void> Function(String value) onSaveAndConnectSpotify;
  final Future<void> Function() onClearSpotifyClientId;
  final VoidCallback onOpenSpotifyDashboard;
  final Future<void> Function() onOpenSpotifyAccessSettings;
  final VoidCallback onReadSpotifyProfile;
  final VoidCallback onRefreshDevices;
  final ValueChanged<String?> onSelectDevice;
  final VoidCallback onToggleConnectLibrary;
  final VoidCallback onRefreshPlaylists;
  final VoidCallback onLoadMorePlaylists;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final VoidCallback onRetryTracks;
  final VoidCallback onLoadMoreTracks;
  final ValueChanged<AccountItem> onPlayTrack;
  final VoidCallback onPause;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final platform = state.platform;
    final platformName = localizedPlatformName(context, platform);
    final caps = state.capabilities;
    final isApple = platform == AccountPlatform.apple;
    final isSpotify = platform == AccountPlatform.spotify;
    final isSoda = platform == AccountPlatform.soda;
    final activeAuthorized =
        state.installed && state.enabled && state.authorized;
    final qrRestoreFailed =
        hasQrLogin &&
        state.installed &&
        state.enabled &&
        state.authorization == AccountAuthorization.unavailable;
    final showWebSync = !state.desktop && supportsWebSessionSync(state);
    final webSignedIn = showWebSync && webSnapshot?.state == 'signedIn';
    final expandWebPanel =
        showWebSync &&
        (isApple ||
            !hasQrLogin ||
            session.showWebFallback ||
            (qqAutoSignInSession && webSignedIn));
    final showLocalMediaCard =
        (isApple || isSpotify) && (canUsePlayer || mediaAccess != null);
    final showSpotifyConfigCard =
        isSpotify &&
        !state.desktop &&
        state.installed &&
        (session.showSpotifyConfig ||
            (state.enabled && !activeAuthorized && spotifyClientId == null));
    final canOpenApiLibrary =
        activeAuthorized &&
        (!state.desktop || (isApple && playerStatus?.hasLibrary == true)) &&
        caps.canReadPlaylists;

    return Column(
      key: ValueKey('mobile-account-detail-${platform.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PlatformHeroCard(
          state: state,
          platformName: platformName,
          hasQrLogin: hasQrLogin,
          supportsQqWindowSignIn: supportsQqWindowSignIn,
          qqAutoSignInSession: qqAutoSignInSession,
          hasQqWechatMethod: hasQqWechatMethod,
          qrActive: qrActive,
          qrRestoreFailed: qrRestoreFailed,
          webSnapshot: webSnapshot,
          webSignedIn: webSignedIn,
          spotifyClientId: spotifyClientId,
          canOpenApiLibrary: canOpenApiLibrary,
          canStartPlayer:
              canStartPlayer || (showLocalMediaCard && !activeAuthorized),
          mediaAccess: mediaAccess,
          onOpenLibrary: onOpenLibrary,
          onInstall: onInstall,
          onToggleEnabled: onToggleEnabled,
          onStartQrLogin: onStartQrLogin,
          onStartQqWindowSignIn: onStartQqWindowSignIn,
          onStartQqWechatQr: onStartQqWechatQr,
          onRecheckQrLogin: onRecheckQrLogin,
          onLogin: onLogin,
          onCancelLogin: onCancelLogin,
          onConnectPlayer: onConnectPlayer,
          onNavigateWebLogin: onNavigateWebLogin,
          onToggleSpotifyConfig: onToggleSpotifyConfig,
          onReadSpotifyProfile: onReadSpotifyProfile,
        ),

        const SizedBox(height: 14),

        if (onCleanLoginImages != null) ...[
          MobileGroupCard(
            child: NeonListRow(
              key: ValueKey('mobile-account-clean-images-${platform.name}'),
              icon: Icons.qr_code_rounded,
              title: tr(context, '清理相册中的登录码', 'Remove saved login codes'),
              showChevron: true,
              onTap: onCleanLoginImages,
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Keep session capabilities directly visible on Apple/Spotify;
        // tuck behind on-demand disclosure in Management for QR platforms.
        if (isApple || isSpotify)
          _SessionCapabilitiesCard(
            controller: controller,
            state: state,
            webSnapshot: webSnapshot,
          ),

        // Apple Music Android-honest capability disclosure
        if (isApple) ...[
          const SizedBox(height: 12),
          MobileInfoCallout(
            key: const ValueKey('mobile-apple-android-note'),
            icon: Icons.info_outline_rounded,
            tone:
                state.authorization == AccountAuthorization.denied ||
                    state.authorization == AccountAuthorization.restricted
                ? MobileTone.warning
                : MobileTone.neutral,
            text: state.authorization == AccountAuthorization.denied
                ? tr(
                    context,
                    '资料库权限已拒绝；可使用下方官网同步或本机媒体联动。',
                    'Library access denied. Use website sync or local media controls below.',
                  )
                : state.authorization == AccountAuthorization.restricted
                ? tr(
                    context,
                    '设备策略受限；可使用官网同步或本机媒体联动。',
                    'Restricted by device policy. Use website sync or local media controls.',
                  )
                : tr(
                    context,
                    'Android 版不含开发者令牌，通过官网同步歌单、本机媒体联动控播；无法单独读取「我喜欢的」。',
                    'No developer token on Android. Use website sync for playlists and local media link for controls; separate Favorites are unavailable.',
                  ),
          ),
        ],

        // Soda Music official client launch (compact, no duplicate prose)
        if (isSoda && state.installed && state.enabled) ...[
          if (session.sodaError != null) ...[
            MobileInfoCallout(
              icon: Icons.error_outline_rounded,
              tone: MobileTone.danger,
              text: session.sodaError!,
            ),
            const SizedBox(height: 10),
          ],
          OutlinedButton.icon(
            key: const ValueKey('mobile-soda-open-client'),
            onPressed: state.busy ? null : onOpenSodaClient,
            icon: const Icon(Icons.launch_rounded, size: 17),
            label: Text(tr(context, '打开汽水音乐', 'Open Soda Music')),
          ),
        ],

        // Local Media Linkage card for Apple Music & Spotify
        if (showLocalMediaCard) ...[
          const SizedBox(height: 14),
          MobilePlayerUpdates(
            key: localSectionKey,
            controller: controller,
            state: state,
            mediaAccess: mediaAccess,
            child: _LocalMediaLinkageCard(
              platform: platform,
              platformName: platformName,
              state: state,
              playerStatus: playerStatus,
              mediaAccess: mediaAccess,
              canStartPlayer: canStartPlayer,
              onConnectPlayer: onConnectPlayer,
              onOpenPlayerApp: onOpenPlayerApp,
              onPlayerAction: onPlayerAction,
              onPause: onPause,
              onResume: onResume,
              onLogout: onLogout,
              onOpenLibrary: () => onOpenLibrary(false),
              onRequestMediaAccess: onRequestMediaAccess,
              onRefreshMediaAccess: onRefreshMediaAccess,
            ),
          ),
        ],

        // Spotify Cloud PKCE configuration & Spotify Connect controls
        if (isSpotify && !state.desktop && state.installed) ...[
          if (showSpotifyConfigCard) ...[
            const SizedBox(height: 14),
            _MobileSpotifyConfigCard(
              currentClientId: spotifyClientId,
              busy: state.busy,
              canConnectDirectly: state.enabled && !state.authorized,
              onSave: onSaveSpotifyClientId,
              onSaveAndConnect: onSaveAndConnectSpotify,
              onClear: onClearSpotifyClientId,
              onDashboard: onOpenSpotifyDashboard,
              onOpenAccessSettings: onOpenSpotifyAccessSettings,
            ),
          ],
          if (activeAuthorized && caps.canControlPlayback) ...[
            const SizedBox(height: 14),
            _MobileSpotifyConnectCard(
              busy: state.busy,
              loadingDevices: session.loadingDevices,
              devices: session.devices,
              selectedDeviceId: session.selectedDeviceId,
              showLibrary: session.showConnectLibrary,
              loadingPlaylists: session.loadingPlaylists,
              playlists: session.playlists,
              playlistsHasMore: session.playlistsNextOffset != null,
              playlistsError: session.playlistsError,
              selectedPlaylist: session.selectedPlaylist,
              loadingTracks: session.loadingTracks,
              tracks: session.tracks,
              tracksHasMore: session.tracksNextOffset != null,
              tracksError: session.tracksError,
              onRefreshDevices: onRefreshDevices,
              onSelectDevice: onSelectDevice,
              onResume: onResume,
              onPause: onPause,
              onToggleLibrary: onToggleConnectLibrary,
              onRefreshPlaylists: onRefreshPlaylists,
              onLoadMorePlaylists: onLoadMorePlaylists,
              onSelectPlaylist: onSelectPlaylist,
              onRetryTracks: onRetryTracks,
              onLoadMoreTracks: onLoadMoreTracks,
              onPlayTrack: onPlayTrack,
            ),
          ],
        ],

        // Isolated Website Sync Panel (Apple primary, QQ auto-session, or backup)
        if (expandWebPanel) ...[
          const SizedBox(height: 14),
          MobileAccountWebPanel(
            state: state,
            snapshot: webSnapshot,
            webContext: session.webContext,
            qqAutoSignInSession: qqAutoSignInSession,
            onQqWindowSignIn: supportsQqWindowSignIn
                ? onStartQqWindowSignIn
                : null,
            onOpenWebLibrary: webSignedIn ? () => onOpenLibrary(true) : null,
            onClearSession: (webSignedIn || isApple || !hasQrLogin)
                ? onLogout
                : null,
            onNavigateLogin: onNavigateWebLogin,
            onNavigateLibrary: onNavigateWebLibrary,
            onSync: onSyncWebsite,
            onSelectPlaylist: onSelectWebPlaylist,
            onSelectTrack: onSelectWebTrack,
          ),
        ],

        // Platform management, toggles, domains & uninstall
        const SizedBox(height: 16),
        MobileSectionHeader(title: tr(context, '管理', 'Management')),
        const SizedBox(height: 8),
        MobileGroupCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state.installed) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.power_settings_new_rounded,
                        size: 19,
                        color: state.enabled ? t.accentInk : t.muted,
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr(
                                context,
                                '启用「$platformName」',
                                'Enable $platformName',
                              ),
                              style: NeonTypography.bodyLarge(t),
                            ),
                            if (!state.enabled)
                              Text(
                                tr(
                                  context,
                                  '已停用，凭据已保留',
                                  'Disabled · Credentials kept',
                                ),
                                style: NeonTypography.bodySmall(t),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        label: tr(
                          context,
                          '启用 $platformName',
                          'Enable $platformName',
                        ),
                        toggled: state.enabled,
                        child: Switch(
                          key: ValueKey(
                            'mobile-enable-switch-${platform.name}',
                          ),
                          value: state.enabled,
                          onChanged: state.busy ? null : onToggleEnabled,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 0.8, color: t.hairline),
              ],
              if (!isApple && !isSpotify) ...[
                _CollapsibleCapabilitiesRow(
                  controller: controller,
                  state: state,
                  webSnapshot: webSnapshot,
                ),
                Divider(height: 1, thickness: 0.8, color: t.hairline),
              ],
              if (isSpotify && !state.desktop && state.installed) ...[
                _ManagementActionRow(
                  key: const ValueKey('mobile-spotify-config-toggle'),
                  icon: Icons.tune_rounded,
                  title: session.showSpotifyConfig
                      ? tr(context, '收起云端配置', 'Hide cloud setup')
                      : tr(context, 'Spotify 云端配置', 'Spotify cloud setup'),
                  subtitle: spotifyClientId != null
                      ? tr(context, '已配置 Client ID', 'Client ID set')
                      : null,
                  onTap: state.busy ? null : onToggleSpotifyConfig,
                ),
                Divider(height: 1, thickness: 0.8, color: t.hairline),
              ],
              if (hasQrLogin && showWebSync && !qqAutoSignInSession) ...[
                _ManagementActionRow(
                  key: ValueKey('mobile-web-fallback-toggle-${platform.name}'),
                  icon: Icons.language_rounded,
                  title: session.showWebFallback
                      ? tr(context, '收起官网同步', 'Hide website sync')
                      : tr(context, '备用官网同步', 'Backup website sync'),
                  trailing: Icon(
                    session.showWebFallback
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: t.muted,
                  ),
                  onTap: onToggleWebFallback,
                ),
                Divider(height: 1, thickness: 0.8, color: t.hairline),
              ],
              if (state.installed &&
                  !state.desktop &&
                  caps.canOpenWebsite &&
                  !supportsQqWindowSignIn &&
                  !isApple) ...[
                _ManagementActionRow(
                  key: ValueKey('mobile-open-website-${platform.name}'),
                  icon: Icons.open_in_browser_rounded,
                  title: tr(context, '打开官方隔离网页', 'Open isolated website'),
                  onTap: state.enabled && !state.busy ? onOpenWebsite : null,
                ),
                Divider(height: 1, thickness: 0.8, color: t.hairline),
              ],
              _ManagementActionRow(
                key: ValueKey('mobile-hosts-toggle-${platform.name}'),
                icon: Icons.public_rounded,
                title: tr(
                  context,
                  '允许访问的官方域名（${effectiveAccountHosts(state).length}）',
                  'Allowed official domains (${effectiveAccountHosts(state).length})',
                ),
                trailing: Icon(
                  session.showHosts
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  color: t.muted,
                ),
                onTap: onToggleHosts,
              ),
              if (session.showHosts) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: MobileHostDisclosureList(state: state),
                ),
              ],
              if (state.installed &&
                  (state.authorized ||
                      state.desktop ||
                      qrRestoreFailed ||
                      webSignedIn ||
                      !state.enabled)) ...[
                Divider(height: 1, thickness: 0.8, color: t.hairline),
                _ManagementActionRow(
                  key: ValueKey('mobile-logout-${platform.name}'),
                  icon: Icons.logout_rounded,
                  title: state.desktop
                      ? tr(context, '断开本机媒体联动', 'Disconnect local player')
                      : state.authorized || qrRestoreFailed
                      ? tr(context, '退出登录', 'Sign out')
                      : webSignedIn
                      ? tr(context, '清除网页会话', 'Clear web session')
                      : tr(context, '清除本机凭据', 'Clear credentials'),
                  onTap: state.busy ? null : onLogout,
                ),
              ],
              if (state.installed) ...[
                Divider(height: 1, thickness: 0.8, color: t.hairline),
                _ManagementActionRow(
                  key: ValueKey('mobile-uninstall-${platform.name}'),
                  icon: Icons.delete_outline_rounded,
                  title: tr(context, '卸载插件', 'Uninstall plugin'),
                  destructive: true,
                  onTap: state.busy ? null : onUninstall,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _PlatformHeroCard extends StatelessWidget {
  const _PlatformHeroCard({
    required this.state,
    required this.platformName,
    required this.hasQrLogin,
    required this.supportsQqWindowSignIn,
    required this.qqAutoSignInSession,
    required this.hasQqWechatMethod,
    required this.qrActive,
    required this.qrRestoreFailed,
    required this.webSnapshot,
    required this.webSignedIn,
    required this.spotifyClientId,
    required this.canOpenApiLibrary,
    required this.canStartPlayer,
    required this.mediaAccess,
    required this.onOpenLibrary,
    required this.onInstall,
    required this.onToggleEnabled,
    required this.onStartQrLogin,
    required this.onStartQqWindowSignIn,
    required this.onStartQqWechatQr,
    required this.onRecheckQrLogin,
    required this.onLogin,
    required this.onCancelLogin,
    required this.onConnectPlayer,
    required this.onNavigateWebLogin,
    required this.onToggleSpotifyConfig,
    required this.onReadSpotifyProfile,
  });

  final AccountState state;
  final String platformName;
  final bool hasQrLogin;
  final bool supportsQqWindowSignIn;
  final bool qqAutoSignInSession;
  final bool hasQqWechatMethod;
  final bool qrActive;
  final bool qrRestoreFailed;
  final AccountWebSnapshot? webSnapshot;
  final bool webSignedIn;
  final String? spotifyClientId;
  final bool canOpenApiLibrary;
  final bool canStartPlayer;
  final bool? mediaAccess;

  final ValueChanged<bool> onOpenLibrary;
  final VoidCallback onInstall;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback onStartQrLogin;
  final VoidCallback onStartQqWindowSignIn;
  final VoidCallback onStartQqWechatQr;
  final VoidCallback onRecheckQrLogin;
  final VoidCallback onLogin;
  final VoidCallback onCancelLogin;
  final VoidCallback onConnectPlayer;
  final VoidCallback onNavigateWebLogin;
  final VoidCallback onToggleSpotifyConfig;
  final VoidCallback onReadSpotifyProfile;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final platform = state.platform;
    final tint = AccountPlatformMeta.of(platform).tint(context.palette);
    final activeAuthorized =
        state.installed && state.enabled && state.authorized;
    final isApple = platform == AccountPlatform.apple;
    final isSpotify = platform == AccountPlatform.spotify;
    final isSoda = platform == AccountPlatform.soda;

    final (statusLabel, statusTone, statusIcon) = _heroStatus(context);
    final profileName =
        (activeAuthorized
                ? state.profile?.name
                : webSignedIn
                ? webSnapshot?.name
                : null)
            ?.trim();
    final profileId = activeAuthorized ? state.profile?.id.trim() : null;

    return MobileGroupCard(
      borderColor: activeAuthorized
          ? t.accent.withValues(alpha: t.isDark ? .38 : .30)
          : webSignedIn
          ? t.accentSecondary.withValues(alpha: t.isDark ? .38 : .28)
          : t.hairline,
      child: Stack(
        children: [
          Positioned.fill(
            child: NeonAmbientBackdrop(
              primary: tint,
              secondary: t.accent,
              intensity: t.isDark ? 0.16 : 0.08,
              primaryAlignment: const Alignment(-0.7, -1.1),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                  Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    AccountPlatformIcon(platform: platform, size: 46),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            platformName,
                            style: NeonTypography.titleLarge(
                              t,
                              compact: context.neonMetrics.isCompact,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              MobileTonePill(
                                key: ValueKey(
                                  'mobile-hero-status-${platform.name}',
                                ),
                                label: statusLabel,
                                tone: statusTone,
                                icon: statusIcon,
                                compact: true,
                              ),
                              if (state.busy && !qrActive)
                                MobileTonePill(
                                  label: tr(context, '处理中…', 'Working…'),
                                  tone: MobileTone.accent,
                                  icon: Icons.sync_rounded,
                                  compact: true,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (activeAuthorized || webSignedIn) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: t.surfaceElevated.withValues(
                        alpha: t.isDark ? .82 : .92,
                      ),
                      borderRadius: NeonRadius.control,
                      border: Border.all(color: t.hairline),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          state.desktop
                              ? Icons.smartphone_rounded
                              : webSignedIn && !activeAuthorized
                              ? Icons.language_rounded
                              : Icons.account_circle_outlined,
                          size: 18,
                          color: webSignedIn && !activeAuthorized
                              ? t.accentSecondary
                              : t.accentInk,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                state.desktop
                                    ? tr(
                                        context,
                                        '本机媒体联动',
                                        'Local player linked',
                                      )
                                    : (profileName != null &&
                                          profileName.isNotEmpty)
                                    ? profileName
                                    : tr(
                                        context,
                                        '已连接 $platformName',
                                        'Connected to $platformName',
                                      ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NeonTypography.bodyLarge(t),
                              ),
                              if (profileId != null && profileId.isNotEmpty)
                                Text(
                                  'ID: $profileId',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: NeonTypography.tabularCaption(t),
                                )
                              else if (webSignedIn && !activeAuthorized)
                                Text(
                                  qqAutoSignInSession
                                      ? tr(context, '官方 QQ 网页会话', 'Official QQ web')
                                      : tr(context, '官网会话', 'Web session'),
                                  style: NeonTypography.bodySmall(t),
                                ),
                            ],
                          ),
                        ),
                        if (isSpotify && activeAuthorized && !state.desktop)
                          TextButton(
                            key: const ValueKey(
                              'mobile-spotify-refresh-profile',
                            ),
                            onPressed: state.busy ? null : onReadSpotifyProfile,
                            child: Text(
                              state.profile == null
                                  ? tr(context, '读取资料', 'Load')
                                  : tr(context, '刷新', 'Refresh'),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (canOpenApiLibrary || webSignedIn) ...[
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      key: ValueKey(
                        'mobile-detail-open-library-${platform.name}',
                      ),
                      onPressed: state.busy
                          ? null
                          : () => onOpenLibrary(!canOpenApiLibrary),
                      icon: const Icon(Icons.library_music_rounded, size: 18),
                      label: Text(
                        !canOpenApiLibrary
                            ? tr(context, '前往官网曲库', 'Open web library')
                            : tr(
                                context,
                                '前往 $platformName 曲库',
                                'Open $platformName library',
                              ),
                      ),
                    ),
                  ],
                ] else ...[
                  if (_heroSubtitle(context) case final hint?
                      when hint.isNotEmpty) ...[
                    Text(
                      hint,
                      style: NeonTypography.bodySmall(t)
                          .copyWith(color: t.muted, height: 1.4),
                    ),
                    const SizedBox(height: 12),
                  ],
                  _buildSignInCtas(context),
                ],
                if (supportsQqWindowSignIn && !activeAuthorized) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (hasQqWechatMethod)
                        OutlinedButton.icon(
                          key: const ValueKey('mobile-qq-wechat-qr'),
                          onPressed: state.busy ? null : onStartQqWechatQr,
                          icon: const Icon(Icons.qr_code_2_rounded, size: 16.5),
                          label: Text(tr(context, '微信扫码', 'WeChat QR')),
                        ),
                      OutlinedButton.icon(
                        key: const ValueKey('mobile-qq-official-signin'),
                        onPressed: state.busy ? null : onStartQqWindowSignIn,
                        icon: const Icon(
                          Icons.open_in_browser_rounded,
                          size: 16.5,
                        ),
                        label: Text(
                          webSignedIn
                              ? tr(context, '重新官方 QQ 登录', 'Official QQ again')
                              : tr(context, '官方 QQ 登录', 'Official QQ'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (isSoda && activeAuthorized) ...[
                  const SizedBox(height: 6),
                  Text(
                    tr(context, '只读曲库 · 支持搜索与播放', 'Read-only · Search & play'),
                    style: NeonTypography.bodySmall(t),
                  ),
                ],
                if (isApple &&
                    state.installed &&
                    state.enabled &&
                    !state.desktop &&
                    !activeAuthorized &&
                    !webSignedIn) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('mobile-apple-open-web-login'),
                    onPressed: state.busy ? null : onNavigateWebLogin,
                    icon: const Icon(Icons.language_rounded, size: 17),
                    label: Text(
                      tr(context, '打开 Apple Music 官网登录', 'Sign in on web'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSignInCtas(BuildContext context) {
    final platform = state.platform;
    final isSpotify = platform == AccountPlatform.spotify;
    final isApple = platform == AccountPlatform.apple;
    final isSoda = platform == AccountPlatform.soda;

    if (qrRestoreFailed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          FilledButton.icon(
            key: ValueKey('mobile-qr-recheck-${platform.name}'),
            onPressed: state.busy ? null : onRecheckQrLogin,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(tr(context, '重试恢复登录', 'Retry restore')),
          ),
          OutlinedButton.icon(
            key: ValueKey('mobile-qr-rescan-${platform.name}'),
            onPressed: state.busy ? null : onStartQrLogin,
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
            label: Text(tr(context, '重新扫码', 'Scan again')),
          ),
        ],
      );
    }

    if (hasQrLogin) {
      return FilledButton.icon(
        key: ValueKey('mobile-qr-start-${platform.name}'),
        onPressed: state.busy ? null : onStartQrLogin,
        icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
        label: Text(
          !state.installed
              ? (isSoda
                    ? tr(context, '抖音扫码登录', 'Douyin QR sign-in')
                    : supportsQqWindowSignIn
                    ? tr(context, '手机 QQ 扫码登录', 'QQ QR sign-in')
                    : tr(context, '扫码登录', 'Scan to sign in'))
              : !state.enabled
              ? tr(context, '启用并扫码登录', 'Enable & scan')
              : isSoda
              ? tr(context, '抖音扫码登录', 'Douyin QR sign-in')
              : supportsQqWindowSignIn
              ? tr(context, '手机 QQ 扫码登录', 'QQ QR sign-in')
              : tr(context, '扫码登录', 'Scan to sign in'),
        ),
      );
    }

    if (state.installed && !state.enabled) {
      return FilledButton.icon(
        key: ValueKey('mobile-enable-cta-${platform.name}'),
        onPressed: state.busy ? null : () => onToggleEnabled(true),
        icon: const Icon(Icons.power_settings_new_rounded, size: 18),
        label: Text(tr(context, '启用「$platformName」', 'Enable $platformName')),
      );
    }

    if (isSpotify && state.authorization == AccountAuthorization.authorizing) {
      return OutlinedButton.icon(
        key: const ValueKey('mobile-spotify-cancel-login'),
        onPressed: onCancelLogin,
        icon: const Icon(Icons.close_rounded, size: 18),
        label: Text(tr(context, '取消 Spotify 登录', 'Cancel sign-in')),
      );
    }

    if (!state.installed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (canStartPlayer)
            FilledButton.icon(
              key: ValueKey('mobile-hero-local-connect-${platform.name}'),
              onPressed: state.busy ? null : onConnectPlayer,
              icon: const Icon(Icons.smartphone_rounded, size: 18),
              label: Text(
                tr(context, '连接本机 $platformName', 'Link local $platformName'),
              ),
            ),
          if (isSpotify)
            OutlinedButton.icon(
              key: const ValueKey('mobile-spotify-cloud-setup'),
              onPressed: state.busy ? null : onInstall,
              icon: const Icon(Icons.cloud_outlined, size: 17),
              label: Text(
                tr(context, '配置 Spotify 云端曲库', 'Set up cloud library'),
              ),
            )
          else if (isApple)
            OutlinedButton.icon(
              key: const ValueKey('mobile-apple-install-web'),
              onPressed: state.busy ? null : onInstall,
              icon: const Icon(Icons.language_rounded, size: 17),
              label: Text(tr(context, '启用官网同步', 'Set up website sync')),
            )
          else
            FilledButton(
              key: ValueKey('mobile-install-${platform.name}'),
              onPressed: state.busy ? null : onInstall,
              child: Text(tr(context, '安装', 'Install')),
            ),
        ],
      );
    }

    if (isSpotify && !state.desktop) {
      if (spotifyClientId == null || spotifyClientId!.isEmpty) {
        return FilledButton.tonalIcon(
          key: const ValueKey('mobile-spotify-open-config'),
          onPressed: state.busy ? null : onToggleSpotifyConfig,
          icon: const Icon(Icons.key_rounded, size: 17),
          label: Text(
            tr(context, '填写公开 Client ID 连接云端', 'Set public Client ID'),
          ),
        );
      }
      if (state.capabilities.canAuthorize) {
        return FilledButton.icon(
          key: const ValueKey('mobile-spotify-cloud-login'),
          onPressed: state.busy ? null : onLogin,
          icon: const Icon(Icons.login_rounded, size: 18),
          label: Text(tr(context, '连接 Spotify 云曲库', 'Connect Spotify cloud')),
        );
      }
    }

    if (isApple && !state.desktop && state.capabilities.canAuthorize) {
      return FilledButton.icon(
        key: const ValueKey('mobile-apple-authorize'),
        onPressed: state.busy ? null : onLogin,
        icon: const Icon(Icons.login_rounded, size: 18),
        label: Text(tr(context, '授权 Apple Music', 'Authorize Apple Music')),
      );
    }

    return const SizedBox.shrink();
  }

  (String, MobileTone, IconData) _heroStatus(BuildContext context) {
    if (state.desktop && state.enabled) {
      return state.authorized
          ? (
              tr(context, '本机媒体已连接', 'Local player linked'),
              MobileTone.success,
              Icons.smartphone_rounded,
            )
          : (
              tr(context, '本机联动待重连', 'Reconnect local player'),
              MobileTone.warning,
              Icons.smartphone_rounded,
            );
    }
    if (webSignedIn && !state.authorized) {
      return (
        qqAutoSignInSession
            ? tr(context, '官方 QQ 网页已连接', 'QQ web connected')
            : tr(context, '官网会话已登录', 'Signed in on web'),
        MobileTone.secondary,
        Icons.language_rounded,
      );
    }
    if (state.platform == AccountPlatform.apple &&
        state.installed &&
        state.enabled &&
        !state.authorized &&
        state.authorization == AccountAuthorization.unavailable) {
      return (
        tr(context, '支持官网与本机联动', 'Web & local ready'),
        MobileTone.neutral,
        Icons.language_rounded,
      );
    }
    final (label, tone, icon) = describePrimaryStatus(
      state,
      spotifyClientId: spotifyClientId,
      hasQrLogin: hasQrLogin,
    );
    final mapped = switch (tone) {
      AccountBadgeTone.accent =>
        state.authorized ? MobileTone.success : MobileTone.accent,
      AccountBadgeTone.secondary => MobileTone.secondary,
      AccountBadgeTone.warm => MobileTone.warning,
      AccountBadgeTone.danger => MobileTone.danger,
      AccountBadgeTone.neutral => MobileTone.neutral,
    };
    return (label, mapped, icon);
  }

  String? _heroSubtitle(BuildContext context) {
    final p = state.platform;
    if (hasQrLogin) {
      return switch (p) {
        AccountPlatform.soda => tr(
          context,
          '使用抖音 App 扫码，只读曲库。',
          'Scan with Douyin for a read-only library.',
        ),
        _ => null,
      };
    }
    if (p == AccountPlatform.apple) {
      return tr(
        context,
        '官网同步歌单，或联动本机 Apple Music 播放。',
        'Sync playlists on the website or link local Apple Music playback.',
      );
    }
    if (p == AccountPlatform.spotify) {
      return tr(
        context,
        '云端曲库与 Spotify Connect，或联动本机播放。',
        'Cloud library with Spotify Connect, or local playback link.',
      );
    }
    return state.capabilities.description;
  }
}

class _CollapsibleCapabilitiesRow extends StatefulWidget {
  const _CollapsibleCapabilitiesRow({
    required this.controller,
    required this.state,
    required this.webSnapshot,
  });

  final AccountController controller;
  final AccountState state;
  final AccountWebSnapshot? webSnapshot;

  @override
  State<_CollapsibleCapabilitiesRow> createState() =>
      _CollapsibleCapabilitiesRowState();
}

class _CollapsibleCapabilitiesRowState
    extends State<_CollapsibleCapabilitiesRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ManagementActionRow(
          key: ValueKey('mobile-capabilities-toggle-${widget.state.platform.name}'),
          icon: Icons.verified_user_outlined,
          title: tr(context, '支持的功能', 'Capabilities'),
          trailing: Icon(
            _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            color: t.muted,
          ),
          onTap: () => setState(() => _expanded = !_expanded),
        ),
        NeonAnimatedSize(
          child: !_expanded
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: _SessionCapabilitiesPills(
                    controller: widget.controller,
                    state: widget.state,
                    webSnapshot: widget.webSnapshot,
                  ),
                ),
        ),
      ],
    );
  }
}

class _SessionCapabilitiesCard extends StatelessWidget {
  const _SessionCapabilitiesCard({
    required this.controller,
    required this.state,
    required this.webSnapshot,
  });

  final AccountController controller;
  final AccountState state;
  final AccountWebSnapshot? webSnapshot;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return MobileGroupCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(context, '支持的功能', 'Capabilities'),
            style: NeonTypography.labelSmall(t)
                .copyWith(fontSize: 12.2, color: t.muted),
          ),
          const SizedBox(height: 8),
          _SessionCapabilitiesPills(
            controller: controller,
            state: state,
            webSnapshot: webSnapshot,
          ),
        ],
      ),
    );
  }
}

class _SessionCapabilitiesPills extends StatelessWidget {
  const _SessionCapabilitiesPills({
    required this.controller,
    required this.state,
    required this.webSnapshot,
  });

  final AccountController controller;
  final AccountState state;
  final AccountWebSnapshot? webSnapshot;

  @override
  Widget build(BuildContext context) {
    final platform = state.platform;
    // A provider manifest describes its full integration. The chips describe
    // the actual session, including read-only web snapshots and local control.
    final enabled = state.installed && state.enabled;
    final activeApi = enabled && state.authorized;
    final isWeb = enabled && !activeApi && webSnapshot?.state == 'signedIn';
    final active = activeApi || isWeb;
    final automaticQq =
        platform == AccountPlatform.qq && controller.hasAutomaticQqLibrary;
    final canLikes = isWeb
        ? platform.manifest.webFavorites &&
              (automaticQq || webSnapshot?.showsFavorites == true)
        : activeApi && controller.supportsLikes(platform);
    final canPlaylists =
        isWeb || (activeApi && state.capabilities.canReadPlaylists);
    final canDaily = active && controller.supportsDaily(platform, web: isWeb);
    final canRecs = isWeb
        ? platform == AccountPlatform.qq &&
              controller.qqRecommendationsWebsite != null
        : activeApi && controller.supportsRecommendations(platform);
    final canSearch =
        active && controller.supportsTrackSearch(platform, web: isWeb);
    final canFavWrite =
        active && controller.supportsFavoriteWrite(platform, web: isWeb);
    final canPlay =
        (active && controller.supportsStream(platform, web: isWeb)) ||
        (activeApi && state.capabilities.canControlPlayback);

    final chips = <(String, bool)>[
      (tr(context, '个人歌单', 'Playlists'), canPlaylists),
      (tr(context, '我喜欢的', 'Favorites'), canLikes),
      (tr(context, '每日推荐', 'Daily picks'), canDaily),
      (tr(context, '推荐歌单', 'Recommendations'), canRecs),
      (tr(context, '平台搜索', 'Search'), canSearch),
      (tr(context, '同步收藏', 'Sync favorites'), canFavWrite),
      (
        state.desktop
            ? tr(context, '本机播控', 'Local controls')
            : platform == AccountPlatform.spotify
            ? 'Spotify Connect'
            : tr(context, '应用内点播', 'In-app playback'),
        canPlay,
      ),
    ];

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (label, supported) in chips)
          MobileTonePill(
            label: label,
            tone: supported ? MobileTone.accent : MobileTone.neutral,
            icon: supported ? Icons.check_rounded : Icons.remove_rounded,
            compact: true,
          ),
      ],
    );
  }
}

class _LocalMediaLinkageCard extends StatelessWidget {
  const _LocalMediaLinkageCard({
    required this.platform,
    required this.platformName,
    required this.state,
    required this.playerStatus,
    required this.mediaAccess,
    required this.canStartPlayer,
    required this.onConnectPlayer,
    required this.onOpenPlayerApp,
    required this.onPlayerAction,
    required this.onPause,
    required this.onResume,
    required this.onLogout,
    required this.onOpenLibrary,
    required this.onRequestMediaAccess,
    required this.onRefreshMediaAccess,
  });

  final AccountPlatform platform;
  final String platformName;
  final AccountState state;
  final DesktopPlayerStatus? playerStatus;
  final bool? mediaAccess;
  final bool canStartPlayer;
  final VoidCallback onConnectPlayer;
  final VoidCallback? onOpenPlayerApp;
  final ValueChanged<DesktopPlayerAction> onPlayerAction;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onLogout;
  final VoidCallback onOpenLibrary;
  final VoidCallback onRequestMediaAccess;
  final VoidCallback onRefreshMediaAccess;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final linkedLocal = state.installed && state.enabled && state.desktop;
    final activeLocal = linkedLocal && state.authorized;
    final cloudLinked =
        state.installed && state.enabled && state.authorized && !state.desktop;
    final needsPermission = mediaAccess == false;
    final openAppLabel = tr(context, '打开 $platformName', 'Open $platformName');
    final openAppKey = ValueKey('mobile-local-open-app-${platform.name}');

    return MobileGroupCard(
      key: ValueKey('mobile-local-media-card-${platform.name}'),
      borderColor: activeLocal
          ? t.success.withValues(alpha: t.isDark ? .40 : .32)
          : t.hairline,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.smartphone_rounded,
                    size: 17,
                    color: activeLocal ? t.success : t.accentInk,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      tr(
                        context,
                        '本机 $platformName 媒体联动',
                        'Local $platformName media link',
                      ),
                      style: NeonTypography.labelLarge(t)
                          .copyWith(fontSize: 14),
                    ),
                  ),
                ],
              ),
              if (mediaAccess != null)
                MobileTonePill(
                  key: ValueKey('mobile-media-access-pill-${platform.name}'),
                  label: mediaAccess!
                      ? tr(context, '已授权', 'Granted')
                      : tr(context, '需通知权限', 'Needs access'),
                  tone: mediaAccess! ? MobileTone.success : MobileTone.warning,
                  icon: mediaAccess!
                      ? Icons.verified_outlined
                      : Icons.notifications_paused_outlined,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            tr(
              context,
              '同步本机 $platformName 正在播放并控制切歌，不导入账号凭据。',
              'Syncs now-playing info and controls local $platformName playback. Never imports credentials.',
            ),
            style: NeonTypography.bodySmall(t).copyWith(height: 1.42),
          ),
          if (needsPermission) ...[
            const SizedBox(height: 10),
            MobileInfoCallout(
              icon: Icons.security_rounded,
              tone: MobileTone.warning,
              text: tr(
                context,
                '请前往系统设置开启 XLMusic 的通知读取权限，返回后自动刷新。',
                'Enable notification access for XLMusic in system settings; status refreshes when you return.',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: ValueKey('mobile-media-access-request-${platform.name}'),
                  onPressed: onRequestMediaAccess,
                  icon: const Icon(Icons.settings_outlined, size: 17),
                  label: Text(tr(context, '前往系统授权', 'Grant access')),
                ),
                OutlinedButton.icon(
                  key: ValueKey('mobile-media-access-recheck-${platform.name}'),
                  onPressed: onRefreshMediaAccess,
                  icon: const Icon(Icons.refresh_rounded, size: 16.5),
                  label: Text(tr(context, '重新检测', 'Recheck')),
                ),
              ],
            ),
          ],
          if (activeLocal && playerStatus != null) ...[
            const SizedBox(height: 12),
            _MobileLocalTransport(
              status: playerStatus!,
              busy: state.busy,
              onAction: onPlayerAction,
              onPause: onPause,
              onResume: onResume,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (playerStatus!.hasLibrary)
                  FilledButton.tonalIcon(
                    onPressed: state.busy ? null : onOpenLibrary,
                    icon: const Icon(Icons.library_music_outlined, size: 16.5),
                    label: Text(
                      tr(context, '查看本机歌单', 'Browse local playlists'),
                    ),
                  ),
                OutlinedButton.icon(
                  key: openAppKey,
                  onPressed: onOpenPlayerApp,
                  icon: const Icon(Icons.open_in_new_rounded, size: 16.5),
                  label: Text(openAppLabel),
                ),
                OutlinedButton.icon(
                  key: ValueKey('mobile-local-disconnect-${platform.name}'),
                  onPressed: state.busy ? null : onLogout,
                  icon: const Icon(Icons.link_off_rounded, size: 16.5),
                  label: Text(tr(context, '断开本机联动', 'Disconnect')),
                ),
              ],
            ),
          ] else if (activeLocal) ...[
            const SizedBox(height: 10),
            MobileInfoCallout(
              icon: Icons.music_note_rounded,
              tone: MobileTone.neutral,
              text: tr(
                context,
                '已开启本机媒体联动。可先打开 $platformName 播放歌曲，此处将自动同步正在播放与播控。',
                'Local media link is active. Open $platformName and play a song to sync playback info and controls automatically.',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: openAppKey,
                  onPressed: onOpenPlayerApp,
                  icon: const Icon(Icons.open_in_new_rounded, size: 16.5),
                  label: Text(openAppLabel),
                ),
                OutlinedButton.icon(
                  key: ValueKey('mobile-local-connect-${platform.name}'),
                  onPressed: state.busy || needsPermission
                      ? null
                      : onConnectPlayer,
                  icon: const Icon(Icons.refresh_rounded, size: 16.5),
                  label: Text(tr(context, '重新连接本机', 'Reconnect player')),
                ),
                OutlinedButton.icon(
                  key: ValueKey('mobile-local-disconnect-${platform.name}'),
                  onPressed: state.busy ? null : onLogout,
                  icon: const Icon(Icons.link_off_rounded, size: 16.5),
                  label: Text(tr(context, '断开本机联动', 'Disconnect')),
                ),
              ],
            ),
          ] else if (cloudLinked) ...[
            const SizedBox(height: 10),
            MobileInfoCallout(
              icon: Icons.cloud_done_outlined,
              tone: MobileTone.neutral,
              text: tr(
                context,
                '当前已连接云端曲库；如需切换为本机媒体联动，请先退出当前云端授权。',
                'Cloud library is active. Sign out of cloud access first to switch to local media linkage.',
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: openAppKey,
                onPressed: onOpenPlayerApp,
                icon: const Icon(Icons.open_in_new_rounded, size: 16.5),
                label: Text(openAppLabel),
              ),
            ),
          ] else ...[
            const SizedBox(height: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                (needsPermission
                    ? OutlinedButton.icon
                    : FilledButton.tonalIcon)(
                  key: ValueKey('mobile-local-connect-${platform.name}'),
                  onPressed: state.busy || needsPermission
                      ? null
                      : onConnectPlayer,
                  icon: const Icon(Icons.link_rounded, size: 17.5),
                  label: Text(
                    linkedLocal
                        ? tr(context, '重新连接本机', 'Reconnect player')
                        : tr(
                            context,
                            '连接本机 $platformName',
                            'Connect local $platformName',
                          ),
                  ),
                ),
                OutlinedButton.icon(
                  key: openAppKey,
                  onPressed: onOpenPlayerApp,
                  icon: const Icon(Icons.open_in_new_rounded, size: 17),
                  label: Text(openAppLabel),
                ),
              ],
            ),
            if (!canStartPlayer && !linkedLocal) ...[
              const SizedBox(height: 6),
              Text(
                tr(
                  context,
                  '可先点「$openAppLabel」去官方应用播歌，再回来连接本机媒体会话。',
                  'Tap "$openAppLabel" to start a song first, then return here to connect.',
                ),
                style: NeonTypography.bodySmall(t).copyWith(fontSize: 11.5),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _MobileLocalTransport extends StatelessWidget {
  const _MobileLocalTransport({
    required this.status,
    required this.busy,
    required this.onAction,
    required this.onPause,
    required this.onResume,
  });

  final DesktopPlayerStatus status;
  final bool busy;
  final ValueChanged<DesktopPlayerAction> onAction;
  final VoidCallback onPause;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final track = status.track;
    final subtitle = [
      if (track != null && track.subtitle.isNotEmpty) track.subtitle,
      if (track != null && track.album.isNotEmpty) track.album,
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.all(12),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track?.name ??
                          (status.playing
                              ? tr(context, '正在播放', 'Now playing')
                              : tr(context, '暂无正在播放的歌曲', 'Nothing playing')),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodyLarge(t),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: tr(context, '刷新状态', 'Refresh'),
                onPressed: busy
                    ? null
                    : () => onAction(DesktopPlayerAction.refresh),
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceEvenly,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              IconButton.filledTonal(
                tooltip: tr(context, '上一首', 'Previous'),
                onPressed: busy
                    ? null
                    : () => onAction(DesktopPlayerAction.previous),
                icon: const Icon(Icons.skip_previous_rounded, size: 22),
              ),
              FilledButton.icon(
                onPressed: busy ? null : (status.playing ? onPause : onResume),
                icon: Icon(
                  status.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  size: 20,
                ),
                label: Text(
                  status.playing
                      ? tr(context, '暂停', 'Pause')
                      : tr(context, '继续', 'Play'),
                ),
              ),
              IconButton.filledTonal(
                tooltip: tr(context, '下一首', 'Next'),
                onPressed: busy
                    ? null
                    : () => onAction(DesktopPlayerAction.next),
                icon: const Icon(Icons.skip_next_rounded, size: 22),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MobileSpotifyConfigCard extends StatefulWidget {
  const _MobileSpotifyConfigCard({
    required this.currentClientId,
    required this.busy,
    required this.canConnectDirectly,
    required this.onSave,
    required this.onSaveAndConnect,
    required this.onClear,
    required this.onDashboard,
    required this.onOpenAccessSettings,
  });

  final String? currentClientId;
  final bool busy;
  final bool canConnectDirectly;
  final Future<void> Function(String value) onSave;
  final Future<void> Function(String value) onSaveAndConnect;
  final Future<void> Function() onClear;
  final VoidCallback onDashboard;
  final Future<void> Function() onOpenAccessSettings;

  @override
  State<_MobileSpotifyConfigCard> createState() =>
      _MobileSpotifyConfigCardState();
}

class _MobileSpotifyConfigCardState extends State<_MobileSpotifyConfigCard> {
  late final TextEditingController _input;
  String? _validationError;
  bool _copiedRedirect = false;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: widget.currentClientId ?? '');
  }

  @override
  void didUpdateWidget(_MobileSpotifyConfigCard oldWidget) {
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
      setState(
        () => _validationError = tr(
          context,
          '请输入 32 位十六进制公开 Client ID，或点击「清除配置」。',
          'Enter a 32-char hexadecimal Client ID, or clear the setting.',
        ),
      );
      return;
    }
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(trimmed)) {
      setState(
        () => _validationError = tr(
          context,
          'Client ID 应为 32 位十六进制字符（可在 Spotify Developer Dashboard 获取）。',
          'Client ID must be 32 hexadecimal characters from Spotify Developer Dashboard.',
        ),
      );
      return;
    }
    setState(() => _validationError = null);
    if (connect && widget.canConnectDirectly) {
      await widget.onSaveAndConnect(trimmed);
    } else {
      await widget.onSave(trimmed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final hasId = (widget.currentClientId ?? '').isNotEmpty;

    return MobileGroupCard(
      key: const ValueKey('mobile-spotify-config-card'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.key_rounded, size: 17, color: t.accentInk),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  tr(context, 'Spotify OAuth PKCE 配置', 'Spotify OAuth PKCE'),
                  style: NeonTypography.labelLarge(t).copyWith(fontSize: 14),
                ),
              ),
              MobileTonePill(
                label: hasId
                    ? tr(context, '已配置', 'Configured')
                    : tr(context, '未配置', 'Not set'),
                tone: hasId ? MobileTone.success : MobileTone.warning,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            tr(
              context,
              '在开发者面板注册下方回调地址，填入公开 32 位 Client ID（无需 Client Secret）。',
              'Register this loopback redirect URI in Spotify Dashboard and enter your public 32-char Client ID.',
            ),
            style: NeonTypography.bodySmall(t).copyWith(height: 1.4),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: t.surfaceMuted,
              borderRadius: NeonRadius.control,
              border: Border.all(color: t.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.link_rounded, size: 16, color: t.accentInk),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SelectableText(
                        spotifyRedirectUriExample,
                        key: const ValueKey('mobile-spotify-redirect-uri'),
                        style: TextStyle(
                          fontSize: 12.2,
                          color: t.ink,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    if (!(context.neonMetrics.isCompact &&
                        context.neonMetrics.isLargeText))
                      TextButton.icon(
                        key: const ValueKey('mobile-spotify-copy-redirect'),
                        onPressed: () async {
                          await Clipboard.setData(
                            const ClipboardData(
                              text: spotifyRedirectUriExample,
                            ),
                          );
                          if (mounted) setState(() => _copiedRedirect = true);
                        },
                        icon: Icon(
                          _copiedRedirect
                              ? Icons.check_rounded
                              : Icons.content_copy_rounded,
                          size: 14.5,
                        ),
                        label: Text(
                          _copiedRedirect
                              ? tr(context, '已复制', 'Copied')
                              : tr(context, '复制', 'Copy'),
                        ),
                      ),
                  ],
                ),
                if (context.neonMetrics.isCompact &&
                    context.neonMetrics.isLargeText)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      key: const ValueKey('mobile-spotify-copy-redirect'),
                      onPressed: () async {
                        await Clipboard.setData(
                          const ClipboardData(text: spotifyRedirectUriExample),
                        );
                        if (mounted) setState(() => _copiedRedirect = true);
                      },
                      icon: Icon(
                        _copiedRedirect
                            ? Icons.check_rounded
                            : Icons.content_copy_rounded,
                        size: 14.5,
                      ),
                      label: Text(
                        _copiedRedirect
                            ? tr(context, '已复制', 'Copied')
                            : tr(context, '复制', 'Copy'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('mobile-spotify-dashboard'),
              onPressed: widget.busy ? null : widget.onDashboard,
              icon: const Icon(Icons.open_in_new_rounded, size: 15.5),
              label: Text(
                tr(context, '打开 Spotify 开发者面板', 'Spotify Developer Dashboard'),
              ),
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const ValueKey('mobile-spotify-client-id-input'),
            controller: _input,
            enabled: !widget.busy,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            style: TextStyle(
              fontSize: 13.5,
              color: t.ink,
              fontFamily: 'monospace',
            ),
            decoration: InputDecoration(
              labelText: 'Spotify Client ID',
              hintText: tr(
                context,
                '输入 32 位十六进制公开 Client ID',
                '32-char hexadecimal Client ID',
              ),
              errorText: _validationError,
            ),
            onChanged: (_) {
              if (_validationError != null) {
                setState(() => _validationError = null);
              }
            },
            onSubmitted: (_) {
              if (!widget.busy) _submit(connect: widget.canConnectDirectly);
            },
          ),
          const SizedBox(height: 8),
          Text(
            tr(
              context,
              '权限：喜欢的歌曲、个人歌单与 Spotify Connect 播控；刷新令牌最长有效 6 个月。',
              'Scopes: liked songs, playlists, and Spotify Connect playback. Refresh tokens expire after 6 months.',
            ),
            style: NeonTypography.bodySmall(t)
                .copyWith(fontSize: 11.8, color: t.subtle, height: 1.4),
          ),
          const SizedBox(height: 12),
          if (widget.canConnectDirectly) ...[
            FilledButton.icon(
              key: const ValueKey('mobile-spotify-save-connect'),
              onPressed: widget.busy ? null : () => _submit(connect: true),
              icon: const Icon(Icons.login_rounded, size: 17.5),
              label: Text(tr(context, '保存并连接云曲库', 'Save & connect')),
            ),
            const SizedBox(height: 8),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                key: const ValueKey('mobile-spotify-save-id'),
                onPressed: widget.busy ? null : () => _submit(),
                child: Text(tr(context, '仅保存 Client ID', 'Save Client ID')),
              ),
              if (hasId)
                OutlinedButton(
                  key: const ValueKey('mobile-spotify-clear-id'),
                  onPressed: widget.busy
                      ? null
                      : () async {
                          setState(() => _validationError = null);
                          await widget.onClear();
                        },
                  child: Text(tr(context, '清除配置', 'Clear')),
                ),
              TextButton.icon(
                key: const ValueKey('mobile-spotify-access-settings'),
                onPressed: widget.busy ? null : widget.onOpenAccessSettings,
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: Text(
                  tr(context, '管理 Spotify 应用授权', 'Manage app access'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MobileSpotifyConnectCard extends StatelessWidget {
  const _MobileSpotifyConnectCard({
    required this.busy,
    required this.loadingDevices,
    required this.devices,
    required this.selectedDeviceId,
    required this.showLibrary,
    required this.loadingPlaylists,
    required this.playlists,
    required this.playlistsHasMore,
    required this.playlistsError,
    required this.selectedPlaylist,
    required this.loadingTracks,
    required this.tracks,
    required this.tracksHasMore,
    required this.tracksError,
    required this.onRefreshDevices,
    required this.onSelectDevice,
    required this.onResume,
    required this.onPause,
    required this.onToggleLibrary,
    required this.onRefreshPlaylists,
    required this.onLoadMorePlaylists,
    required this.onSelectPlaylist,
    required this.onRetryTracks,
    required this.onLoadMoreTracks,
    required this.onPlayTrack,
  });

  final bool busy;
  final bool loadingDevices;
  final List<AccountDevice> devices;
  final String? selectedDeviceId;
  final bool showLibrary;
  final bool loadingPlaylists;
  final List<AccountItem> playlists;
  final bool playlistsHasMore;
  final String? playlistsError;
  final AccountItem? selectedPlaylist;
  final bool loadingTracks;
  final List<AccountItem> tracks;
  final bool tracksHasMore;
  final String? tracksError;

  final VoidCallback onRefreshDevices;
  final ValueChanged<String?> onSelectDevice;
  final VoidCallback onResume;
  final VoidCallback onPause;
  final VoidCallback onToggleLibrary;
  final VoidCallback onRefreshPlaylists;
  final VoidCallback onLoadMorePlaylists;
  final ValueChanged<AccountItem> onSelectPlaylist;
  final VoidCallback onRetryTracks;
  final VoidCallback onLoadMoreTracks;
  final ValueChanged<AccountItem> onPlayTrack;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return MobileGroupCard(
      key: const ValueKey('mobile-spotify-connect-card'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.devices_rounded, size: 17.5, color: t.accentInk),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  tr(
                    context,
                    'Spotify Connect 播控设备',
                    'Spotify Connect devices',
                  ),
                  style: NeonTypography.labelLarge(t).copyWith(fontSize: 14),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('mobile-spotify-refresh-devices'),
                onPressed: busy || loadingDevices ? null : onRefreshDevices,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(
                  loadingDevices
                      ? tr(context, '刷新中…', 'Refreshing…')
                      : tr(context, '刷新设备', 'Refresh'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (devices.isEmpty)
            Text(
              loadingDevices
                  ? tr(
                      context,
                      '正在获取可控的 Spotify Connect 设备…',
                      'Loading Spotify Connect devices…',
                    )
                  : tr(
                      context,
                      '未发现可控设备。请先在手机或电脑上打开 Spotify 播放，再点击「刷新设备」（需要 Spotify Premium）。',
                      'No controllable devices found. Start Spotify on a device and tap Refresh (requires Premium).',
                    ),
              style: NeonTypography.bodySmall(t).copyWith(height: 1.44),
            )
          else
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                _ConnectDeviceChip(
                  label: tr(context, '自动（活动设备）', 'Auto (active)'),
                  selected: selectedDeviceId == null,
                  active: false,
                  onTap: busy ? null : () => onSelectDevice(null),
                ),
                for (final device in devices)
                  _ConnectDeviceChip(
                    key: ValueKey('mobile-spotify-device-${device.id}'),
                    label: '${device.name} · ${device.type}',
                    selected: selectedDeviceId == device.id,
                    active: device.active,
                    onTap: busy ? null : () => onSelectDevice(device.id),
                  ),
              ],
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('mobile-spotify-resume'),
                onPressed: busy ? null : onResume,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(tr(context, '继续播放', 'Resume')),
              ),
              OutlinedButton.icon(
                key: const ValueKey('mobile-spotify-pause'),
                onPressed: busy ? null : onPause,
                icon: const Icon(Icons.pause_rounded, size: 18),
                label: Text(tr(context, '暂停', 'Pause')),
              ),
              TextButton.icon(
                key: const ValueKey('mobile-spotify-connect-playlists-toggle'),
                onPressed: onToggleLibrary,
                icon: Icon(
                  showLibrary
                      ? Icons.expand_less_rounded
                      : Icons.queue_music_rounded,
                  size: 17,
                ),
                label: Text(
                  showLibrary
                      ? tr(context, '收起快速选歌', 'Hide quick pick')
                      : tr(context, '快速选歌推送', 'Quick pick'),
                ),
              ),
            ],
          ),
          if (showLibrary) ...[
            const SizedBox(height: 12),
            Divider(height: 1, thickness: 0.8, color: t.hairline),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr(
                      context,
                      '歌单（${playlists.length}${playlistsHasMore ? '+' : ''}）',
                      'Playlists (${playlists.length}${playlistsHasMore ? '+' : ''})',
                    ),
                    style: NeonTypography.labelLarge(t).copyWith(fontSize: 13),
                  ),
                ),
                TextButton(
                  onPressed: busy || loadingPlaylists
                      ? null
                      : onRefreshPlaylists,
                  child: Text(tr(context, '刷新', 'Refresh')),
                ),
              ],
            ),
            if (playlistsError != null) ...[
              MobileInfoCallout(
                icon: Icons.error_outline_rounded,
                tone: MobileTone.warning,
                text: playlistsError!,
              ),
              const SizedBox(height: 8),
            ],
            if (playlists.isEmpty)
              Text(
                loadingPlaylists
                    ? tr(context, '正在读取歌单…', 'Loading playlists…')
                    : tr(context, '暂无可读歌单', 'No playlists'),
                style: NeonTypography.bodySmall(t),
              )
            else ...[
              for (final playlist in playlists)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: MobileFocusablePress(
                    onTap: () => onSelectPlaylist(playlist),
                    selected: selectedPlaylist?.id == playlist.id,
                    semanticsLabel: playlist.name,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: selectedPlaylist?.id == playlist.id
                            ? t.accentSoft
                            : t.surfaceMuted,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              playlist.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: NeonTypography.bodyLarge(t).copyWith(
                                fontSize: 13.5,
                                color: selectedPlaylist?.id == playlist.id
                                    ? t.accentInk
                                    : t.ink,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 17,
                            color: t.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (playlistsHasMore)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: busy || loadingPlaylists
                        ? null
                        : onLoadMorePlaylists,
                    child: Text(tr(context, '加载更多歌单', 'More playlists')),
                  ),
                ),
            ],
            if (selectedPlaylist != null) ...[
              const SizedBox(height: 10),
              Text(
                tr(
                  context,
                  '「${selectedPlaylist!.name}」曲目',
                  'Tracks in ${selectedPlaylist!.name}',
                ),
                style: NeonTypography.labelLarge(t).copyWith(fontSize: 13),
              ),
              const SizedBox(height: 6),
              if (tracksError != null)
                MobileInfoCallout(
                  icon: Icons.error_outline_rounded,
                  tone: MobileTone.warning,
                  text: tracksError!,
                  trailing: TextButton(
                    onPressed: busy || loadingTracks ? null : onRetryTracks,
                    child: Text(tr(context, '重试', 'Retry')),
                  ),
                )
              else if (tracks.isEmpty)
                Text(
                  loadingTracks
                      ? tr(context, '正在读取曲目…', 'Loading tracks…')
                      : tr(context, '此歌单暂无可播曲目', 'No playable tracks'),
                  style: NeonTypography.bodySmall(t),
                )
              else ...[
                for (final track in tracks)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: t.surfaceMuted,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: NeonTypography.bodyLarge(t)
                                      .copyWith(fontSize: 13.5),
                                ),
                                if (track.subtitle.isNotEmpty)
                                  Text(
                                    track.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: NeonTypography.bodySmall(t)
                                        .copyWith(fontSize: 11.5),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: tr(
                              context,
                              '推送至 Spotify Connect 播放',
                              'Play on Spotify Connect',
                            ),
                            onPressed: busy ? null : () => onPlayTrack(track),
                            icon: Icon(
                              Icons.play_circle_outline_rounded,
                              color: t.accentInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (tracksHasMore)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: busy || loadingTracks
                          ? null
                          : onLoadMoreTracks,
                      child: Text(tr(context, '加载更多曲目', 'More tracks')),
                    ),
                  ),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

class _ConnectDeviceChip extends StatelessWidget {
  const _ConnectDeviceChip({
    required this.label,
    required this.selected,
    required this.active,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return MobileFocusablePress(
      enabled: onTap != null,
      selected: selected,
      semanticsLabel: label,
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: NeonMotion.resolve(context, NeonMotion.quick),
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? t.accentSoft : t.surfaceMuted,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? t.accent.withValues(alpha: .50) : t.hairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: t.success,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                active ? tr(context, '$label · 活动中', '$label · Active') : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.labelSmall(t).copyWith(
                  fontSize: 12.2,
                  color: selected ? t.accentInk : t.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ManagementActionRow extends StatelessWidget {
  const _ManagementActionRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.destructive = false,
    this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool destructive;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final enabled = onTap != null;
    final fg = !enabled
        ? t.subtle
        : destructive
        ? t.danger
        : t.ink;
    final iconColor = !enabled
        ? t.subtle
        : destructive
        ? t.danger
        : t.muted;

    return MobileFocusablePress(
      enabled: enabled,
      onTap: onTap,
      semanticsLabel: title,
      borderRadius: BorderRadius.zero,
      pressedScale: 0.99,
      haptic: destructive ? NeonHapticKind.medium : NeonHapticKind.selection,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 54),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Icon(icon, size: 19, color: iconColor),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: NeonTypography.bodyLarge(t).copyWith(color: fg),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: NeonTypography.bodySmall(t)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing ??
                  Icon(Icons.chevron_right_rounded, size: 19, color: t.subtle),
            ],
          ),
        ),
      ),
    );
  }
}
