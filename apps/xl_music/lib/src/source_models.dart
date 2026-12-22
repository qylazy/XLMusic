part of 'sources.dart';

typedef SourceChange = ({String id, SourceInfo? active});

enum SourceSignatureStatus { unsigned, verified, trusted, official }

// The worker verifies Ed25519 before returning a publisher key. Older releases
// shipped one unsigned ranker, so recognize only those exact bytes.
const _sensePublisher = '/VPbLuNaaEGZd2Jbkb65xJyLESrsV/zAyR7NPO8f6gY=';
const _legacySenseDigest =
    '41a89065880e70f34531bd5312a364265c7fa7cb33afafbd614555d2b1f0c3fa';

/// An immutable approval snapshot. Editing the imported file cannot change
/// either the package being installed or the permissions shown to the user.
final class SourceInfo {
  SourceInfo._(
    this._package,
    this._bytes,
    this._digest,
    this.enabled,
    Map<String, dynamic> metadata,
    Map<String, String> trustedPublishers,
  ) : id = metadata['id'] as String,
      name = metadata['name'] as String,
      version = metadata['version'] as String,
      hosts = List<String>.unmodifiable(metadata['hosts'] as List),
      permissions = List<String>.unmodifiable(metadata['permissions'] as List),
      qualities = switch (metadata['qualities']) {
        final List values => List<String>.unmodifiable(values),
        _ => null,
      },
      publisherKey = metadata['publisherKey'] as String?,
      signatureStatus =
          metadata['id'] == 'org.xlmusic.sense' &&
              (metadata['publisherKey'] == _sensePublisher ||
                  _digest == _legacySenseDigest)
          ? SourceSignatureStatus.official
          : switch (metadata['publisherKey']) {
              null => SourceSignatureStatus.unsigned,
              final String key when trustedPublishers[metadata['id']] == key =>
                SourceSignatureStatus.trusted,
              _ => SourceSignatureStatus.verified,
            } {
    final descriptor = metadata['platform'] as Map<String, dynamic>?;
    platform = descriptor == null
        ? null
        : PluginPlatform(
            id: id,
            displayName: name,
            badge: descriptor['badge'] as String,
            color: descriptor['color'] as String,
            iconPng: descriptor['iconPng'] as String?,
            actions: List.unmodifiable([
              for (final item in descriptor['actions'] as List? ?? const [])
                PluginTrackAction(
                  item['id'] as String,
                  item['title'] as String,
                ),
            ]),
            permissions: permissions,
          );
    contributes = List.unmodifiable([
      for (final item in metadata['contributes'] as List? ?? const [])
        PluginContribution._(item as Map<String, dynamic>),
    ]);
  }

  late final PluginPlatform? platform;
  late final List<PluginContribution> contributes;
  bool get isLegacy => platform == null && contributes.isEmpty;
  String get revision => _digest;

  final String id, name, version;
  final List<String> hosts, permissions;
  final List<String>? qualities;
  final bool enabled;
  final String? publisherKey;
  final SourceSignatureStatus signatureStatus;
  final String _package, _digest;
  final Uint8List _bytes;
}

/// A host-owned extension point. No plugin code executes for these operations.
final class PluginContribution {
  PluginContribution._(Map<String, dynamic> json)
    : slot = json['slot'] as String,
      op = json['op'] as String,
      id = json['id'] as String,
      label = json['label'] as String?,
      icon = json['icon'] as String?,
      command = json['command'] as String?,
      position = json['position'] as int?;

  final String slot, op, id;
  final String? label, icon, command;
  final int? position;

  String get description {
    final area = switch (slot) {
      'navigation' => '侧栏',
      'playlistTabs' => '歌单页签',
      'trackMenu' => '歌曲菜单',
      _ => slot,
    };
    final target = switch (id) {
      'library' => '本地音乐',
      'favorites' => '我喜欢的',
      'playlists' => slot == 'playlistTabs' ? '个人歌单' : '歌单',
      'history' => '最近播放',
      'search' => '搜索',
      'local' => '本地歌单',
      'daily' => '每日推荐',
      'recommendations' => '推荐歌单',
      'playNext' => '下一首播放',
      'addToPlaylist' => '添加到歌单',
      'moveUp' => '上移一位',
      'moveDown' => '下移一位',
      _ => id,
    };
    final action = switch (command) {
      'open.albums' => '打开本地专辑',
      'open.sense' => '打开音乐推荐',
      'open.classifier' => '打开本地歌曲分类预览',
      'open.artists' => '打开本地歌手',
      'open.queue' => '展开播放队列',
      'open.player' => '展开播放页',
      'play.shuffle' => '随机播放本地曲库并替换队列',
      'open.platformPlaylists' => '打开此平台的歌单',
      'open.platformFavorites' => '打开此平台的喜欢列表',
      'copy.title' => '复制歌名',
      'copy.artist' => '复制歌手',
      'copy.track' => '复制歌名和歌手',
      'search.artist' => '全局搜索歌手',
      'search.title' => '全局搜索歌名',
      'search.album' => '全局搜索专辑名',
      _ => command,
    };
    final changes = [
      if (label != null && op == 'modify') '改名为「$label」',
      if (icon != null && op == 'modify') '更换图标',
      if (position != null) '移到第 ${position! + 1} 位',
    ];
    return [
      switch (op) {
        'add' => '$area新增「$label」 · $action',
        'remove' => '$area移除「$target」',
        _ => '$area「$target」',
      },
      ...changes,
    ].join('，');
  }
}

final class SourceInventory {
  SourceInventory._(Iterable<SourceInfo> sources, Iterable<SourceIssue> issues)
    : sources = List.unmodifiable(sources),
      issues = List.unmodifiable(issues);

  final List<SourceInfo> sources;
  final List<SourceIssue> issues;
}

final class SourceIssue {
  const SourceIssue._(this.id, this.enabled, this.message, this._snapshot);
  final String id, message;
  final bool enabled;
  final String? _snapshot;
}

/// An opaque track ID in the namespace of a single source.
final class SourceTrackId {
  const SourceTrackId(this.sourceId, this.value);
  final String sourceId, value;
}

enum SourceAttemptStatus { succeeded, skipped, failed }

final class SourceAttempt {
  const SourceAttempt._(this.source, this.status, this.message);
  final SourceInfo source;
  final SourceAttemptStatus status;
  final String message;
}

final class SourceFetchResult {
  SourceFetchResult._(
    this.file,
    this.source,
    this.quality,
    this.fromCache,
    Iterable<SourceAttempt> attempts,
  ) : attempts = List.unmodifiable(attempts);

  final File file;
  final SourceInfo source;
  final String quality;
  final bool fromCache;
  final List<SourceAttempt> attempts;
}

final class SourceFetchException implements Exception {
  SourceFetchException._(this.message, Iterable<SourceAttempt> attempts)
    : attempts = List.unmodifiable(attempts);

  final String message;
  final List<SourceAttempt> attempts;

  @override
  String toString() => message;
}

final class SourceCacheStats {
  const SourceCacheStats._(this.sourceId, this.files, this.bytes);
  final String sourceId;
  final int files, bytes;
}
