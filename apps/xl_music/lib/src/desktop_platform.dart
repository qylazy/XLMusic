import 'dart:io' show Platform;

/// Hosts that ship the full player, persistent queue and XL Sense workspace.
/// Keep OS-specific codecs, permissions and shell integrations in their hosts.
bool get hasDesktopWorkspace => Platform.isMacOS || Platform.isWindows;
