import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'accounts/connection.dart' show AccountOperation;
import 'accounts/models.dart' show AccountItem, AccountPage;
import 'music_platform.dart';
import 'source_system_proxy.dart';

export 'music_platform.dart' show PluginPlatform, PluginTrackAction;

part 'source_cache.dart';
part 'source_models.dart';
part 'source_catalog.dart';

final class SourceStore {
  SourceStore(
    Directory root, {
    String? workerPath,
    this.mobileProxyPort,
    Map<String, String> trustedPublishers = const {},
  }) : _plugins = Directory(p.join(root.absolute.path, 'sources')),
       _state = Directory(p.join(root.absolute.path, 'source-state')),
       _cache = Directory(p.join(root.absolute.path, 'source-cache')),
       _trustedPublishers = Map.unmodifiable(trustedPublishers),
       _worker =
           workerPath ??
           p.join(
             p.dirname(Platform.resolvedExecutable),
             Platform.isWindows ? 'xl-source-worker.exe' : 'xl-source-worker',
           );

  final Directory _plugins, _state, _cache;
  final Map<String, String> _trustedPublishers;
  static final _stateQueue = <String, Future<void>>{};
  static final _fetchQueue = <String, Future<void>>{};
  static final _flights = <String, _SourceFlight>{};
  static final _reads = <String, Set<_SourceFlight>>{};
  final String _worker;
  final Future<int?> Function()? mobileProxyPort;

  // Notify the workspace only after the approved package has been published.
  // Calls on a different store must still pass that store's publisher policy.
  final _updates = StreamController<SourceChange>.broadcast(sync: true);
  Stream<SourceChange> get changes => _updates.stream;
  final _inventories = StreamController<SourceInventory>.broadcast(sync: true);
  Stream<SourceInventory> get snapshots => _inventories.stream;
  int _revision = 0;
  int get revision => _revision;
  void _changed(String id, SourceInfo? active) {
    for (final read in _reads.remove(_key(id)) ?? const <_SourceFlight>{}) {
      read.cancel('平台插件状态已变更');
    }
    _revision++;
    _updates.add((id: id, active: active));
  }

  static const _packageLimit = 256 * 1024;
  static const _audioLimit = 64 * 1024 * 1024;
  static const _workerDeadline = Duration(seconds: 4);
  static const _ioDeadline = Duration(seconds: 12);

  Future<Object> _request(Map<String, Object> request) async {
    final catalog = request['action'] == 'catalog';
    final input = utf8.encode(jsonEncode(request));
    if (input.length >
        (catalog
                ? 2252
                : request['action'] == 'classify'
                ? 640
                : 540) *
            1024) {
      throw const FormatException('音源请求过大');
    }
    if (!(Platform.isLinux || Platform.isMacOS || Platform.isWindows || Platform.isAndroid) ||
        !await File(_worker).exists()) {
      throw const ProcessException('xl-source-worker', [], '此版本未安装音源运行时');
    }
    final process = await Process.start(
      _worker,
      const [],
      includeParentEnvironment: false,
      environment: {
        if (Platform.isWindows && Platform.environment['SystemRoot'] != null)
          'SystemRoot': Platform.environment['SystemRoot']!,
      },
    );
    var exited = false;
    try {
      final output = BytesBuilder(copy: false);
      process.stdin.add(input);
      await Future.wait<void>([
        process.stdin.close(),
        process.stderr.drain<void>(),
        process.stdout.forEach((data) {
          if (output.length + data.length > (catalog ? 129 : 32) * 1024) {
            throw const FormatException('音源进程输出异常');
          }
          output.add(data);
        }),
        process.exitCode.then((code) {
          exited = true;
          if (code != 0) throw const FormatException('音源进程已中止');
        }),
      ], eagerError: true).timeout(_workerDeadline);
      final reply = jsonDecode(utf8.decode(output.takeBytes()));
      if (reply case {'error': String error}) throw FormatException(error);
      if (reply case {'result': Object result}) return result;
      throw const FormatException('音源进程响应无效');
    } on TimeoutException {
      throw const FormatException('音源进程超时');
    } finally {
      if (!exited) process.kill(ProcessSignal.sigkill);
    }
  }

  static bool _validId(String id) {
    if (id.length > 128 || !id.contains('.')) return false;
    final labels = id.split('.');
    return RegExp(r'^[a-z]').hasMatch(id) &&
        !RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$')
            .hasMatch(labels.first) &&
        labels.every(
          (label) =>
              RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(label),
        );
  }

  static Future<T> _serialize<T>(
    Map<String, Future<void>> queue,
    String key,
    Future<T> Function() action,
  ) async {
    final previous = queue[key];
    final done = Completer<void>();
    queue[key] = done.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      done.complete();
      if (identical(queue[key], done.future)) queue.remove(key);
    }
  }

  String _key(String id) => p.join(_plugins.path, id);

  Future<T> _withState<T>(String id, Future<T> Function() action) {
    if (!_validId(id)) throw const FormatException('音源标识无效');
    return _withLock(id, action);
  }

  Future<T> _withLock<T>(String name, Future<T> Function() action) {
    return _serialize(_stateQueue, _key(name), () async {
      await _ensureDirectory(_state);
      final lock = File(p.join(_state.path, '$name.lock'));
      final type = await _type(lock);
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw const FormatException('音源批准记录不可访问');
      }
      final handle = await lock.open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.blockingExclusive);
        return await action();
      } finally {
        await handle.close();
      }
    });
  }

  static Future<FileSystemEntityType> _type(FileSystemEntity entry) =>
      FileSystemEntity.type(entry.path, followLinks: false);

  static Future<bool> _ensureDirectory(
    Directory folder, {
    bool create = true,
  }) async {
    var type = await _type(folder);
    if (type == FileSystemEntityType.notFound && create) {
      await folder.create(recursive: true);
      type = await _type(folder);
    }
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.directory) {
      throw const FormatException('音源数据目录不可访问');
    }
    return true;
  }

  Future<Uint8List> _readBytes(File file) async {
    if (await _type(file) != FileSystemEntityType.file) {
      throw const FormatException('找不到有效的音源文件');
    }
    final data = await file
        .openRead(0, _packageLimit + 1)
        .fold(BytesBuilder(copy: false), (buffer, bytes) => buffer..add(bytes));
    return data.takeBytes();
  }

  Future<SourceInfo> _load(Uint8List bytes, bool enabled) async {
    if (bytes.length > _packageLimit) {
      throw const FormatException('插件文件超过 256 KiB');
    }
    final package = utf8.decode(bytes);
    final data = await _request({'action': 'inspect', 'package': package});
    if (data is! Map<String, dynamic> ||
        data['id'] is! String ||
        !_validId(data['id'] as String) ||
        data['name'] is! String ||
        data['version'] is! String ||
        data['hosts'] is! List ||
        data['permissions'] is! List ||
        (data['qualities'] != null && data['qualities'] is! List) ||
        (data['publisherKey'] != null && data['publisherKey'] is! String)) {
      throw const FormatException('音源进程响应无效');
    }
    if (AccountPluginManifest.builtins.keys.any((p) => p.id == data['id'])) {
      throw const FormatException('该标识由内置账号插件保留');
    }
    return SourceInfo._(
      package,
      bytes,
      sha256.convert(bytes).toString(),
      enabled,
      data,
      _trustedPublishers,
    );
  }

  Future<SourceInfo> inspectBytes(Uint8List bytes) =>
      _load(Uint8List.fromList(bytes), false);

  Future<SourceInfo> inspect(File file) async {
    if (p.extension(file.path).toLowerCase() != '.xlplugin') {
      throw const FormatException('请选择 .xlplugin 文件');
    }
    return _load(await _readBytes(file), false);
  }

  File _file(String id, bool enabled) =>
      File(p.join(_plugins.path, '$id.xlplugin${enabled ? '' : '.off'}'));

  File _approval(String id) => File(p.join(_state.path, '$id.json'));

  static ({String id, bool enabled})? _entryName(FileSystemEntity entry) {
    if (entry is Directory) return null;
    final name = p.basename(entry.path);
    final enabled = name.endsWith('.xlplugin');
    final suffix = enabled ? '.xlplugin' : '.xlplugin.off';
    if (!name.endsWith(suffix)) return null;
    final id = name.substring(0, name.length - suffix.length);
    return _validId(id) ? (id: id, enabled: enabled) : null;
  }

  // Close the enumeration handle before reading approvals or starting a
  // worker. An open iterator can lock this directory on Windows throughout
  // every slow manifest validation.
  Future<List<({FileSystemEntity entry, String id, bool enabled})>>
  _pluginFiles() async => [
    await for (final entry in _plugins.list(followLinks: false))
      if (_entryName(entry) case final name?)
        (entry: entry, id: name.id, enabled: name.enabled),
  ];

  Future<void> _prepareStore() async {
    final marker = File(p.join(_state.path, 'migration-v1'));
    if (await _type(marker) == FileSystemEntityType.file) return;
    await _withLock('migration', () async {
      final type = await _type(marker);
      if (type == FileSystemEntityType.file) return;
      if (type != FileSystemEntityType.notFound) {
        throw const FormatException('音源迁移记录不可访问');
      }
      if (await _ensureDirectory(_plugins, create: false)) {
        for (final (:entry, :id, :enabled) in await _pluginFiles()) {
          if (entry is! File) continue;
          try {
            await _withState(id, () async {
              if (await _readApproval(id) != null ||
                  await _type(_file(id, !enabled)) !=
                      FileSystemEntityType.notFound) {
                return;
              }
              final bytes = await _readBytes(entry);
              if (bytes.length <= _packageLimit) {
                await _writeApproval(
                  id,
                  null,
                  sha256.convert(bytes).toString(),
                );
              }
            });
          } on FormatException {
            // Inventory will report this item without changing its approval.
          } on IOException {
            // Unreadable items still require individual review.
          }
        }
      }
      await marker.writeAsString('1', flush: true);
    });
  }

  Future<({String? key, String? digest, bool extensions})?> _readApproval(
    String id,
  ) async {
    final file = _approval(id);
    final type = await _type(file);
    if (type == FileSystemEntityType.notFound) return null;
    const invalid = FormatException('音源批准记录损坏');
    if (type != FileSystemEntityType.file || await file.length() > 512) {
      throw invalid;
    }
    try {
      final approval = jsonDecode(await file.readAsString());
      if (approval case {'key': final key, 'digest': final digest}) {
        if ((key == null || key is String && base64Decode(key).length == 32) &&
            (digest == null ||
                digest is String &&
                    RegExp(r'^[a-f0-9]{64}$').hasMatch(digest))) {
          return (
            key: key as String?,
            digest: digest as String?,
            extensions: approval['extensionVersion'] == 2,
          );
        }
      }
    } on FormatException {
      throw invalid;
    }
    throw invalid;
  }

  Future<void> _writeApproval(
    String id,
    String? key,
    String? digest, {
    bool extensions = false,
  }) async {
    final staging = await _state.createTemp('approval-');
    try {
      final file = File(p.join(staging.path, 'record'));
      await file.writeAsString(
        jsonEncode({
          'key': key,
          'digest': digest,
          if (extensions) 'extensionVersion': 2,
        }),
        flush: true,
      );
      await file.rename(_approval(id).path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  void _checkPublisher(SourceInfo info, String? pinnedKey) {
    if (pinnedKey != null && info.publisherKey != pinnedKey) {
      throw const FormatException('音源发布者签名与批准的公钥不符');
    }
    final trustedKey = _trustedPublishers[info.id];
    if (trustedKey != null && info.publisherKey != trustedKey) {
      throw const FormatException('音源发布者签名与可信公钥不符');
    }
  }

  Future<void> install(SourceInfo info) async {
    await _prepareStore();
    await _withState(info.id, () async {
      await _ensureDirectory(_plugins);
      if (await _type(_file(info.id, true)) != FileSystemEntityType.notFound ||
          await _type(_file(info.id, false)) != FileSystemEntityType.notFound) {
        throw const FormatException('已安装同一标识的音源，请先卸载旧版本');
      }
      final verified = await _load(info._bytes, false);
      final previous = await _readApproval(info.id);
      _checkPublisher(verified, previous?.key);
      final staging = await _plugins.createTemp('install-');
      try {
        final file = File(p.join(staging.path, 'package'));
        await file.writeAsBytes(verified._bytes, flush: true);
        // A crash here can leave an approval without a package. A package is
        // never published before its approval and any publisher pin are saved.
        await _writeApproval(
          info.id,
          verified.publisherKey,
          verified._digest,
          extensions: !verified.isLegacy,
        );
        await file.rename(_file(info.id, true).path);
        _changed(info.id, verified);
      } finally {
        await staging.delete(recursive: true);
      }
    });
  }

  Future<SourceInfo> _installed(String id, bool enabled) async {
    if (await _type(_file(id, !enabled)) != FileSystemEntityType.notFound) {
      throw const FormatException('发现重复的音源安装文件');
    }
    final approval = await _readApproval(id);
    if (approval == null) throw const FormatException('音源缺少批准记录，请重新安装');
    final bytes = await _readBytes(_file(id, enabled));
    final digest = sha256.convert(bytes).toString();
    if (approval.digest != digest) {
      throw const FormatException('音源安装文件已变化，请重新确认权限');
    }
    final info = await _load(bytes, enabled);
    if (info.id != id) throw const FormatException('文件名与音源标识不符');
    // Old migrations hashed arbitrary files without showing v2 permissions.
    if (!info.isLegacy && !approval.extensions) {
      throw const FormatException('功能扩展需要重新导入并确认权限');
    }
    _checkPublisher(info, approval.key);
    if (info.publisherKey != approval.key) {
      throw const FormatException('签名音源缺少批准记录，请重新安装');
    }
    return info;
  }

  Future<String?> _snapshot(File file) async {
    try {
      final type = await _type(file);
      if (type == FileSystemEntityType.file) {
        final stat = await file.stat();
        final digest = sha256.convert(await _readBytes(file));
        return '${stat.modified.microsecondsSinceEpoch}:${stat.size}:$digest';
      }
      if (type == FileSystemEntityType.link) {
        return 'link:${await Link(file.path).target()}';
      }
    } on IOException {
      // The failure can be displayed even if the file cannot be snapshotted.
    }
    return null;
  }

  Future<SourceInventory> inventory() async {
    await _prepareStore();
    final start = revision;
    final sources = <SourceInfo>[];
    final issues = <SourceIssue>[];
    SourceInventory publish() {
      final result = SourceInventory._(
        sources..sort((a, b) => a.id.compareTo(b.id)),
        issues..sort((a, b) => a.id.compareTo(b.id)),
      );
      if (revision == start) _inventories.add(result);
      return result;
    }

    if (!await _ensureDirectory(_plugins, create: false)) {
      return publish();
    }
    for (final (:id, :enabled, entry: _) in await _pluginFiles()) {
      final file = _file(id, enabled);
      try {
        await _withState(id, () async {
          if (await _type(file) == FileSystemEntityType.notFound) return;
          sources.add(await _installed(id, enabled));
        });
      } on FormatException catch (error) {
        issues.add(
          SourceIssue._(id, enabled, error.message, await _snapshot(file)),
        );
      } on ProcessException catch (error) {
        issues.add(
          SourceIssue._(id, enabled, error.message, await _snapshot(file)),
        );
      } on IOException {
        issues.add(
          SourceIssue._(id, enabled, '音源文件无法读取', await _snapshot(file)),
        );
      }
    }
    return publish();
  }

  Future<List<SourceInfo>> list() async => (await inventory()).sources.toList();

  Future<File> _current(SourceInfo info, {bool active = false}) async {
    await _ensureDirectory(_plugins, create: false);
    final enabled =
        await _type(_file(info.id, true)) != FileSystemEntityType.notFound;
    if (active && !enabled) throw const FormatException('音源未安装或已停用');
    if (enabled &&
        await _type(_file(info.id, false)) != FileSystemEntityType.notFound) {
      throw const FormatException('发现重复的音源安装文件');
    }
    final file = _file(info.id, enabled);
    final bytes = await _readBytes(file);
    final digest = sha256.convert(bytes).toString();
    final approval = await _readApproval(info.id);
    if (bytes.length > _packageLimit ||
        info._digest != digest ||
        approval == null ||
        (!info.isLegacy && !approval.extensions) ||
        approval.digest != digest ||
        info.publisherKey != approval.key) {
      throw const FormatException('音源文件已变化，请重新确认权限');
    }
    _checkPublisher(info, approval.key);
    return file;
  }

  Future<void> setEnabled(SourceInfo info, bool enabled) async {
    await _prepareStore();
    await _withState(info.id, () async {
      final file = await _current(info);
      final to = _file(info.id, enabled);
      if (file.path == to.path) return;
      await file.rename(to.path);
      if (!enabled) _cancelFetch(info.id, '音源已停用');
      _changed(info.id, enabled ? info : null);
    });
  }

  Future<void> uninstall(SourceInfo info) async {
    await _prepareStore();
    await _withState(info.id, () async {
      final file = await _current(info);
      // Clean before deleting the package so an interrupted removal is retryable.
      await _clearSourceCache(info.id, '音源已卸载');
      await file.delete();
      _changed(info.id, null);
      await _writeApproval(info.id, info.publisherKey, null);
    });
  }

  Future<void> uninstallBroken(SourceIssue issue) => _withState(
    issue.id,
    () async {
      await _ensureDirectory(_plugins, create: false);
      final file = _file(issue.id, issue.enabled);
      if (issue._snapshot == null || await _snapshot(file) != issue._snapshot) {
        throw const FormatException('音源已变化，请刷新列表');
      }
      try {
        await _installed(issue.id, issue.enabled);
      } on FormatException {
        await _clearSourceCache(issue.id, '音源已卸载');
        if (await _type(file) == FileSystemEntityType.link) {
          await Link(file.path).delete();
        } else {
          await file.delete();
        }
        _changed(issue.id, null);
        return;
      }
      throw const FormatException('音源已恢复，请刷新列表');
    },
  );

  void _cancelFetch(String id, String message) =>
      _flights[_key(id)]?.cancel(message);

  static void _validateTrack(
    String title,
    String artist,
    String quality,
    SourceTrackId? trackId,
  ) {
    if (title.trim().isEmpty ||
        utf8.encode(title).length > 1024 ||
        utf8.encode(artist).length > 1024 ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,32}$').hasMatch(quality)) {
      throw const FormatException('请检查曲名、歌手和音质参数');
    }
    if (trackId != null &&
        (!_validId(trackId.sourceId) ||
            trackId.value.trim().isEmpty ||
            utf8.encode(trackId.value).length > 1024 ||
            RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(trackId.value))) {
      throw const FormatException('插件曲目 ID 无效');
    }
  }

  Future<File> fetch(
    SourceInfo info,
    String title,
    String artist,
    String quality,
  ) async {
    _validateTrack(title, artist, quality, null);
    await _prepareStore();
    return (await _fetchOne(info, title, artist, quality, null)).file;
  }

  Future<SourceFetchResult> fetchTrack({
    required List<SourceInfo> sources,
    required String title,
    String artist = '',
    required String quality,
    bool allowFallback = false,
    bool useSystemProxy = false,
    SourceTrackId? trackId,
    AccountOperation? cancellation,
  }) async {
    _validateTrack(title, artist, quality, trackId);
    final selected = sources.toList(growable: false);
    await _prepareStore();
    final attempts = <SourceAttempt>[];
    final tried = <String>{};
    for (final source in allowFallback ? selected : selected.take(1)) {
      cancellation?.check();
      if (!tried.add(source.id)) continue;
      final skip =
          !source.permissions.contains('audio.resolve') ||
              (!source.isLegacy && trackId == null)
          ? '此插件不提供通用点歌'
          : trackId != null && trackId.sourceId != source.id
          ? '曲目 ID 仅适用于其原始音源'
          : source.qualities?.contains(quality) == false
          ? '音源不支持所选音质'
          : null;
      if (skip != null) {
        attempts.add(
          SourceAttempt._(source, SourceAttemptStatus.skipped, skip),
        );
        continue;
      }
      try {
        final track = await _fetchOne(
          source,
          title,
          artist,
          quality,
          trackId,
          useSystemProxy: useSystemProxy,
          cancellation: cancellation,
        );
        attempts.add(
          SourceAttempt._(
            source,
            SourceAttemptStatus.succeeded,
            track.cached ? '使用音频缓存' : '已获取音频',
          ),
        );
        return SourceFetchResult._(
          track.file,
          source,
          quality,
          track.cached,
          attempts,
        );
      } on FormatException catch (error) {
        attempts.add(
          SourceAttempt._(source, SourceAttemptStatus.failed, error.message),
        );
      } on ProcessException catch (error) {
        attempts.add(
          SourceAttempt._(source, SourceAttemptStatus.failed, error.message),
        );
      } on IOException {
        attempts.add(
          SourceAttempt._(source, SourceAttemptStatus.failed, '音源文件无法访问'),
        );
      }
    }
    final message = attempts.isEmpty
        ? '请选择音源'
        : attempts
              .map((attempt) => '${attempt.source.name}：${attempt.message}')
              .join('\n');
    throw SourceFetchException._(message, attempts);
  }

  Future<List<SourceCacheStats>> cacheStats() async {
    final result = <SourceCacheStats>[];
    for (final id in await _cacheIds()) {
      final entries = await _withState(id, () => _entries(id));
      if (entries.isEmpty) continue;
      result.add(
        SourceCacheStats._(
          id,
          entries.length,
          entries.fold(0, (total, entry) => total + entry.size),
        ),
      );
    }
    return List.unmodifiable(result);
  }

  Future<void> clearCache({String? sourceId}) async {
    for (final id in sourceId == null ? await _cacheIds() : [sourceId]) {
      await _withState(id, () => _clearSourceCache(id, '音源缓存已清理'));
    }
  }

  // Conservative subset of public unicast space. This also excludes mapped
  // IPv4, NAT64, Teredo and 6to4 addresses, and the common proxy Fake-IP range.
  static bool isPublicAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length == 4) {
      final a = b[0], n = b[1], c = b[2];
      return !(a == 0 ||
          a == 10 ||
          a == 127 ||
          a >= 224 ||
          a == 100 && n >= 64 && n <= 127 ||
          a == 169 && n == 254 ||
          a == 172 && n >= 16 && n <= 31 ||
          a == 192 &&
              (n == 168 ||
                  n == 0 && (c == 0 || c == 2) ||
                  n == 88 && c == 99) ||
          a == 198 && (n == 18 || n == 19 || n == 51 && c == 100) ||
          a == 203 && n == 0 && c == 113);
    }
    if (b.length != 16 || b[0] & 0xe0 != 0x20) return false;
    final prefix = (b[0] << 8) | b[1];
    return !(prefix == 0x2001 && (b[2] < 2 || b[2] == 0x0d && b[3] == 0xb8) ||
        prefix == 0x2002 ||
        prefix == 0x3ffe ||
        prefix == 0x3fff && b[2] < 16);
  }

  // Never hand the player an arbitrary response, URL or server-suggested name.
  // A playlist can reference another URL or a local file even with audio/* MIME.
  static Future<String> _audioExtension(File file) async {
    final input = await file.open();
    try {
      final header = await input.read(320);
      final text = latin1.decode(header);
      if (text.startsWith('OggS\x00\x02') &&
          header.length >= 28 &&
          header[26] > 0) {
        final offset = 27 + header[26];
        if (offset <= text.length &&
            (text.startsWith('\x01vorbis', offset) ||
                text.startsWith('OpusHead', offset))) {
          return 'ogg';
        }
      }
      if (header.length >= 42 &&
          text.startsWith('fLaC') &&
          header[4] & 0x7f == 0 &&
          text.startsWith('\x00\x00\x22', 5)) {
        return 'flac';
      }
      if (header.length >= 44 &&
          text.startsWith('RIFF') &&
          text.startsWith('WAVEfmt ', 8)) {
        return 'wav';
      }
      var frame = header;
      if (text.startsWith('ID3') &&
          header.length > 10 &&
          header.sublist(6, 10).every((b) => b < 128)) {
        final size = header.sublist(6, 10).fold<int>(0, (n, b) => (n << 7) | b);
        await input.setPosition(10 + size);
        frame = await input.read(4);
      }
      if (frame.length >= 4 &&
          frame[0] == 0xff &&
          frame[1] & 0xe6 == 0xe2 &&
          frame[1] & 0x18 != 8 &&
          frame[2] & 0xf0 != 0xf0 &&
          frame[2] & 0x0c != 0x0c) {
        return 'mp3';
      }
      throw const FormatException('仅接受 Ogg Vorbis/Opus、FLAC、WAV 或 MP3 单曲');
    } finally {
      await input.close();
    }
  }
}
