part of '../accounts.dart';

/// A control connection to the installed player. No provider credential is
/// imported and no catalog or subscription rights follow from this permission.
final class DesktopPlayerStatus {
  const DesktopPlayerStatus(this.state, this.track, {this.hasLibrary = true});
  final String state;
  final AccountItem? track;
  final bool hasLibrary;
  bool get playing => state == 'playing';
}

enum DesktopPlayerAction { previous, next, refresh }

final _desktopPlaylist = RegExp(r'^desktop:playlist:[0-9a-fA-F]{16}$');
final _desktopTrack = RegExp(r'^desktop:track:[0-9a-fA-F]{16}$');
final _spotifyTrack = RegExp(r'^[A-Za-z0-9]{22}$');

AccountItem _desktopItem(
  AccountPlatform platform,
  Object? item, {
  bool playlist = false,
  bool displayOnly = false,
}) {
  if (item case {'id': String id, 'name': String name}
      when name.trim().isNotEmpty) {
    final pattern = platform == AccountPlatform.spotify
        ? _spotifyTrack
        : playlist
        ? _desktopPlaylist
        : _desktopTrack;
    if (displayOnly ? id == 'desktop:now' : pattern.hasMatch(id)) {
      return AccountItem(
        id,
        name.trim(),
        item['subtitle'] is String ? item['subtitle'] as String : '',
        album: item['album'] is String ? item['album'] as String : '',
        durationMs: accountTrackDuration(item['durationMs']),
        coverUrl: cloudCoverUrl(platform, item['coverUrl']),
      );
    }
  }
  throw invalidAccountResponse;
}

DesktopPlayerStatus _desktopStatus(AccountPlatform platform, Object? raw) {
  if (raw case {'state': String state}
      when const {'playing', 'paused', 'stopped'}.contains(state)) {
    final hasLibrary = raw['library'] != false;
    return DesktopPlayerStatus(
      state,
      raw['track'] == null
          ? null
          : _desktopItem(platform, raw['track'], displayOnly: !hasLibrary),
      hasLibrary: hasLibrary,
    );
  }
  throw invalidAccountResponse;
}

extension DesktopPlayerConnections on AccountController {
  DesktopPlayerStatus? playerStatus(AccountPlatform platform) =>
      state(platform).enabled ? _slots[platform]!.desktopStatus : null;

  /// Consume a live Android transport snapshot only for an existing local
  /// link. A late event cannot reconnect after logout or grant library access.
  void updateLinkedPlayer(AccountPlatform platform, Object? value) {
    if (_disposed || !canConnectPlayer(platform)) return;
    final current = state(platform);
    if (!current.desktop || !current.enabled || current.busy) return;
    final slot = _slots[platform]!;
    if (slot.desktopStatus?.hasLibrary == true) return;
    DesktopPlayerStatus? next;
    if (value != null) {
      if (value is! Map || value['library'] != false) return;
      try {
        next = _desktopStatus(platform, value);
      } on AccountException {
        return;
      }
    }
    final old = slot.desktopStatus;
    if (old?.state == next?.state &&
        old?.track?.name == next?.track?.name &&
        old?.track?.subtitle == next?.track?.subtitle &&
        old?.track?.album == next?.track?.album &&
        old?.track?.durationMs == next?.track?.durationMs) {
      return;
    }
    slot.desktopStatus = next;
    slot.authorization = next == null
        ? AccountAuthorization.unavailable
        : AccountAuthorization.authorized;
    _changed();
  }

  bool canConnectPlayer(AccountPlatform platform) =>
      _nativeCall != null &&
      (hasMusicWorkspace || !identical(_nativeCall, _channelCall)) &&
      (platform == AccountPlatform.spotify ||
          platform == AccountPlatform.apple);

  bool canStartPlayerConnection(AccountPlatform platform) =>
      canConnectPlayer(platform) && !_slots[platform]!.config.linked;

  /// The only code path allowed to launch an external player or request
  /// system Automation permission. Called from an explicit button press.
  Future<void> connectPlayer(AccountPlatform platform) =>
      _run(platform, (slot, operation) async {
        if (!canConnectPlayer(platform)) throw _desktopUnsupported;
        if (slot.config.linked && !slot.config.desktop) {
          throw const AccountException(AccountErrorCode.busy, '请先断开当前的云端连接');
        }
        final status = _desktopStatus(
          platform,
          await operation.wait(_invoke(platform, 'desktopConnect')),
        );
        await _serialize(slot, () async {
          operation.check();
          await _writeConfig(
            platform,
            slot,
            slot.config.copyWith(
              installed: true,
              enabled: true,
              desktop: true,
              linked: false,
            ),
          );
          operation.check();
          _activateDesktop(platform, slot, status);
        });
      }, connectingDesktop: true);

  void _activateDesktop(
    AccountPlatform platform,
    _Slot slot,
    DesktopPlayerStatus status,
  ) {
    slot.desktopStatus = status;
    slot.grant = null;
    slot.profile = null;
    slot.authorization = AccountAuthorization.authorized;
    _forgetWebsite(platform);
  }

  Future<void> _restorePlayer(AccountPlatform platform, _Slot slot) async {
    if (!canConnectPlayer(platform)) return;
    try {
      final status = _desktopStatus(
        platform,
        await _invoke(platform, 'desktopStatus'),
      );
      if (_disposed || slot.accessBlocked != 0) return;
      _activateDesktop(platform, slot, status);
    } on AccountException {
      if (_disposed || slot.accessBlocked != 0) return;
      slot.desktopStatus = null;
      slot.authorization = AccountAuthorization.unavailable;
    }
  }

  Future<Object?> _playerCall(
    AccountPlatform platform,
    _Slot slot,
    AccountOperation operation,
    String method, [
    Map<String, Object?> args = const {},
  ]) async {
    if (!slot.config.desktop || slot.desktopStatus == null) {
      throw _desktopUnsupported;
    }
    try {
      return await operation.wait(_invoke(platform, method, args));
    } on AccountException catch (error) {
      if (error.code == AccountErrorCode.forbidden ||
          error.code == AccountErrorCode.unsupported) {
        operation.check();
        slot.desktopStatus = null;
        slot.authorization = AccountAuthorization.unavailable;
      }
      rethrow;
    }
  }

  Future<void> controlPlayer(
    AccountPlatform platform,
    DesktopPlayerAction action,
  ) => _run(platform, (slot, op) async {
    if (action != DesktopPlayerAction.refresh) {
      await _playerCall(
        platform,
        slot,
        op,
        action == DesktopPlayerAction.next ? 'desktopNext' : 'desktopPrevious',
      );
    }
    final raw = await _playerCall(platform, slot, op, 'desktopStatus');
    op.check();
    slot.desktopStatus = _desktopStatus(platform, raw);
  });

  Future<AccountPage> _playerPage(
    AccountPlatform platform,
    _Slot slot,
    AccountOperation op,
    String? id,
    int offset,
    int limit,
  ) async {
    if (platform != AccountPlatform.apple ||
        slot.desktopStatus?.hasLibrary == false) {
      throw _desktopCloudUnavailable;
    }
    if (id != null && !_desktopPlaylist.hasMatch(id)) throw _desktopBadID;
    final raw = await _playerCall(
      platform,
      slot,
      op,
      id == null ? 'desktopPlaylists' : 'desktopTracks',
      {'id': ?id, 'offset': offset, 'limit': limit},
    );
    if (raw case {'items': List rows, 'hasMore': bool more}
        when rows.length <= limit) {
      return AccountPage(
        rows.map((row) => _desktopItem(platform, row, playlist: id == null)),
        more ? offset + limit : null,
      );
    }
    throw invalidAccountResponse;
  }

  Future<void> _playerTransport(
    AccountPlatform platform,
    _Slot slot,
    AccountOperation op,
    String appleMethod,
    String? id,
  ) async {
    if (id != null && slot.desktopStatus?.hasLibrary == false) {
      throw _desktopUnsupported;
    }
    if (id != null &&
        !(platform == AccountPlatform.spotify ? _spotifyTrack : _desktopTrack)
            .hasMatch(id)) {
      throw _desktopBadID;
    }
    final method = switch (appleMethod) {
      'applePlay' => 'desktopPlay',
      'appleResume' => 'desktopResume',
      'applePause' => 'desktopPause',
      _ => throw _desktopUnsupported,
    };
    await _playerCall(platform, slot, op, method, {'id': ?id});
    op.check();
    final old = slot.desktopStatus!;
    slot.desktopStatus = DesktopPlayerStatus(
      method == 'desktopPause' ? 'paused' : 'playing',
      id == null || old.track?.id == id ? old.track : null,
      hasLibrary: old.hasLibrary,
    );
    try {
      final status = await op.wait(_invoke(platform, 'desktopStatus'));
      op.check();
      slot.desktopStatus = _desktopStatus(platform, status);
    } on AccountException {
      // The action succeeded. A stale status must never replay a command.
      op.check();
    }
  }
}

const _desktopUnsupported = AccountException(
  AccountErrorCode.unsupported,
  '请先连接本机播放器',
);
const _desktopCloudUnavailable = AccountException(
  AccountErrorCode.unsupported,
  '请先连接相应的云端曲库',
);
const _desktopBadID = AccountException(
  AccountErrorCode.invalidInput,
  '本机播放器无法识别这个项目',
);
