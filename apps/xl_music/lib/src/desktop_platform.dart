import 'dart:io' show Platform;

/// Window, tray and keyboard integrations belong to desktop shells.
/// Keep OS-specific codecs, permissions and shell integrations in their hosts.
bool get hasDesktopWorkspace => Platform.isMacOS || Platform.isWindows;
/// Sharing playback state and library features does not require a desktop UI.
bool get hasMusicWorkspace => hasDesktopWorkspace || Platform.isAndroid;
bool get windowsDesktop => Platform.isWindows;

String get credentialStoreZh => Platform.isWindows
    ? 'Windows 本机加密存储'
    : Platform.isMacOS
    ? 'macOS 钥匙串'
    : '系统凭据存储';

String get credentialStoreEn => Platform.isWindows
    ? 'encrypted storage for this Windows user'
    : Platform.isMacOS
    ? 'macOS Keychain'
    : 'system credential storage';
