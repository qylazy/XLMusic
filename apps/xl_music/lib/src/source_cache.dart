part of 'sources.dart';

final class _SourceFlight {
  String? _cancelled;
  HttpClient? client;

  Future<HttpClient> open(
    Uri uri, {
    bool useSystemProxy = false,
    Future<int?> Function()? mobileProxyPort,
  }) async {
    const ioDeadline = SourceStore._ioDeadline;
    const rejectRoute = FormatException('拒绝代理或跳转');
    check();

    Future<List<InternetAddress>> lookup() =>
        InternetAddress.lookup(uri.host).timeout(ioDeadline);

    // Check DNS first. Only an explicitly enabled, local HTTPS proxy may
    // resolve Fake-IP addresses, and it never sees plain HTTP requests.
    final checkedAddresses =
        useSystemProxy && (Platform.isMacOS || Platform.isWindows || Platform.isAndroid)
        ? await lookup()
        : null;
    check();
    final proxyPort =
        checkedAddresses != null && containsOnlySourceFakeIps(checkedAddresses)
        ? (Platform.isAndroid ? await mobileProxyPort?.call() : systemConnectPort(uri)) ??
              (throw const FormatException(
                '此音源域名使用 Fake-IP，但系统没有适用的 127.0.0.1 HTTPS 代理',
              ))
        : null;

    final client = HttpClient()
      ..connectionTimeout = ioDeadline
      ..autoUncompress = false
      ..findProxy = (target) {
        if (target != uri) throw rejectRoute;
        return proxyPort == null ? 'DIRECT' : 'PROXY 127.0.0.1:$proxyPort';
      };
    this.client = client;
    client.connectionFactory = (target, proxy, port) async {
      if (target != uri) throw rejectRoute;
      if (proxyPort != null) {
        if (proxy != '127.0.0.1' || port != proxyPort) throw rejectRoute;
        check();
        // Dart performs CONNECT and authenticates the original HTTPS host.
        return Socket.startConnect(InternetAddress.loopbackIPv4, proxyPort);
      }
      if (proxy != null || port != null) throw rejectRoute;
      final addresses = checkedAddresses ?? await lookup();
      if (addresses.isEmpty || !addresses.every(SourceStore.isPublicAddress)) {
        throw const FormatException('音源域名指向内网或保留地址，请检查代理的 Fake-IP 设置');
      }
      // Connect to the checked address while authenticating the original TLS host.
      check();
      final task = await Socket.startConnect(addresses.first, 443);
      return ConnectionTask.fromSocket(
        task.socket.then((socket) {
          try {
            check();
            return SecureSocket.secure(socket, host: uri.host);
          } on FormatException {
            socket.destroy();
            rethrow;
          }
        }),
        task.cancel,
      );
    };
    return client;
  }

  void check() {
    final reason = _cancelled;
    if (reason != null) throw FormatException(reason);
  }

  void cancel(String reason) {
    _cancelled ??= reason;
    client?.close(force: true);
  }
}

typedef _CachedAudio = ({File file, int size, DateTime used});

extension on SourceStore {
  static const _cacheBytesPerSource = 256 * 1024 * 1024;
  static const _cacheFilesPerSource = 64;
  static const _extensions = ['ogg', 'flac', 'wav', 'mp3'];

  Directory _folder(String id) => Directory(p.join(_cache.path, id));

  Future<List<String>> _cacheIds() async {
    if (!await SourceStore._ensureDirectory(_cache, create: false)) return [];
    final ids = <String>[];
    await for (final entry in _cache.list(followLinks: false)) {
      final id = p.basename(entry.path);
      if ((entry is Directory || entry is Link) && SourceStore._validId(id)) {
        ids.add(id);
      }
    }
    return ids..sort();
  }

  Future<List<_CachedAudio>> _entries(String id) async {
    final folder = _folder(id);
    if (await SourceStore._type(folder) == FileSystemEntityType.link ||
        !await SourceStore._ensureDirectory(folder, create: false)) {
      return [];
    }
    final entries = <_CachedAudio>[];
    await for (final session in folder.list(followLinks: false)) {
      if (session is! Directory) continue;
      final name = p.basename(session.path);
      if (!name.startsWith('asset-') && !name.startsWith('track-')) continue;
      for (final extension in _extensions) {
        final file = File(p.join(session.path, 'track.$extension'));
        if (await SourceStore._type(file) != FileSystemEntityType.file) {
          continue;
        }
        final stat = await file.stat();
        entries.add((file: file, size: stat.size, used: stat.modified));
        break;
      }
    }
    return entries;
  }

  Future<void> _clearSourceCache(String id, String reason) async {
    _cancelFetch(id, reason);
    if (!await SourceStore._ensureDirectory(_cache, create: false)) return;
    final folder = _folder(id);
    switch (await SourceStore._type(folder)) {
      case FileSystemEntityType.link:
        await Link(folder.path).delete();
      case FileSystemEntityType.directory:
        await folder.delete(recursive: true);
      default:
        break;
    }
  }

  Future<void> _pruneStaging(Directory folder) async {
    final cutoff = DateTime.now().subtract(const Duration(minutes: 10));
    await for (final entry in folder.list(followLinks: false)) {
      if (entry is Directory &&
          p.basename(entry.path).startsWith('download-') &&
          (await entry.stat()).modified.isBefore(cutoff)) {
        await _removeSession(entry);
      }
    }
  }

  Future<void> _removeSession(Directory directory) async {
    try {
      if (await SourceStore._type(directory) ==
          FileSystemEntityType.directory) {
        await directory.delete(recursive: true);
      }
    } on PathNotFoundException {
      // A concurrent cleanup removed the staging directory.
    }
  }

  Future<File?> _cachedFile(Directory session) async {
    final type = await SourceStore._type(session);
    if (type == FileSystemEntityType.notFound) return null;
    if (type == FileSystemEntityType.link) {
      await Link(session.path).delete();
      return null;
    }
    if (type != FileSystemEntityType.directory) {
      throw const FormatException('音源缓存路径不可访问');
    }
    for (final extension in _extensions) {
      final file = File(p.join(session.path, 'track.$extension'));
      if (await SourceStore._type(file) != FileSystemEntityType.file) continue;
      if (await file.length() > SourceStore._audioLimit) break;
      try {
        if (await SourceStore._audioExtension(file) != extension) break;
      } on FormatException {
        break;
      }
      await file.setLastModified(DateTime.now());
      return file;
    }
    await _removeSession(session);
    return null;
  }

  Future<void> _makeRoom(String id, int incoming) async {
    final entries = await _entries(id)
      ..sort((a, b) {
        final recent = a.used.compareTo(b.used);
        return recent == 0 ? a.file.path.compareTo(b.file.path) : recent;
      });
    var bytes =
        incoming + entries.fold(0, (total, entry) => total + entry.size);
    var count = entries.length + 1;
    for (final entry in entries) {
      if (count <= _cacheFilesPerSource && bytes <= _cacheBytesPerSource) break;
      await _removeSession(entry.file.parent);
      bytes -= entry.size;
      count--;
    }
  }

  Future<({File file, bool cached})> _fetchOne(
    SourceInfo info,
    String title,
    String artist,
    String quality,
    SourceTrackId? trackId, {
    bool useSystemProxy = false,
    AccountOperation? cancellation,
  }) =>
      SourceStore._serialize(SourceStore._fetchQueue, _key(info.id), () async {
        if (!info.permissions.contains('audio.resolve') ||
            (!info.isLegacy && trackId?.sourceId != info.id)) {
          throw const FormatException('此插件不提供通用点歌');
        }
        if (info.qualities?.contains(quality) == false) {
          throw const FormatException('音源不支持所选音质');
        }
        final key = sha256.convert(
          utf8.encode(
            jsonEncode([info._digest, title, artist, quality, trackId?.value]),
          ),
        );
        final flight = _SourceFlight();
        final folder = _folder(info.id);
        final destination = Directory(p.join(folder.path, 'asset-$key'));
        final prepared = await _withState(info.id, () async {
          cancellation?.check();
          await _current(info, active: true);
          await SourceStore._ensureDirectory(_cache);
          await SourceStore._ensureDirectory(folder);
          await _pruneStaging(folder);
          final current = await _cachedFile(destination);
          if (current != null) return (cached: current, staging: null);
          final staging = await folder.createTemp('download-');
          SourceStore._flights[_key(info.id)] = flight;
          return (cached: null, staging: staging);
        });
        if (prepared.cached case final file?) return (file: file, cached: true);
        final staging = prepared.staging!;
        final detach = cancellation?.onCancel(() => flight.cancel('已取消平台取址'));
        try {
          flight.check();
          final resolved = await _request({
            'action': 'resolve',
            'package': info._package,
            'title': title,
            'artist': artist,
            'quality': quality,
            if (trackId != null) 'trackId': trackId.value,
          });
          if (resolved is! String) throw const FormatException('音源进程响应无效');
          final uri = Uri.parse(resolved);
          if (uri.scheme != 'https' ||
              uri.authority != uri.host ||
              uri.hasFragment ||
              !info.hosts.contains(uri.host)) {
            throw const FormatException('音源返回了未授权的地址');
          }
          await _withState(info.id, () async {
            flight.check();
            await _current(info, active: true);
          });
          final filename = await _download(
            uri,
            staging,
            flight,
            useSystemProxy: useSystemProxy,
          );
          return await _withState(info.id, () async {
            flight.check();
            await _current(info, active: true);
            final current = await _cachedFile(destination);
            if (current != null) return (file: current, cached: true);
            final file = File(p.join(staging.path, filename));
            await _makeRoom(info.id, await file.length());
            await staging.rename(destination.path);
            return (
              file: File(p.join(destination.path, filename)),
              cached: false,
            );
          });
        } on TimeoutException {
          throw const FormatException('连接音源超时');
        } on IOException {
          flight.check();
          throw const FormatException('音频获取失败，请检查网络和可用空间');
        } finally {
          detach?.call();
          SourceStore._flights.remove(_key(info.id));
          await _removeSession(staging);
        }
      });

  Future<String> _download(
    Uri uri,
    Directory staging,
    _SourceFlight flight, {
    required bool useSystemProxy,
  }) async {
    const ioDeadline = SourceStore._ioDeadline;
    const audioLimit = SourceStore._audioLimit;
    final client = await flight.open(
      uri,
      useSystemProxy: useSystemProxy,
      mobileProxyPort: mobileProxyPort,
    );
    try {
      final request = await client.getUrl(uri).timeout(ioDeadline);
      flight.check();
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(ioDeadline);
      flight.check();
      final mime = response.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (response.statusCode != HttpStatus.ok ||
          (!mime.startsWith('audio/') && mime != 'application/ogg') ||
          mime.contains('mpegurl') ||
          mime.contains('scpls') ||
          response.contentLength > audioLimit) {
        throw const FormatException('需要不跳转的单曲音频，最大 64 MiB');
      }
      final partial = File(p.join(staging.path, 'download.part'));
      final handle = await partial.open(mode: FileMode.write);
      final elapsed = Stopwatch()..start();
      var size = 0;
      try {
        await for (final chunk in response.timeout(ioDeadline)) {
          flight.check();
          size += chunk.length;
          if (size > audioLimit ||
              elapsed.elapsed > const Duration(seconds: 90)) {
            throw const FormatException('音频超过 64 MiB 或下载超时');
          }
          await handle.writeFrom(chunk);
        }
        await handle.flush();
      } finally {
        await handle.close();
      }
      if (response.contentLength >= 0 && response.contentLength != size) {
        throw const FormatException('音频下载不完整');
      }
      final extension = await SourceStore._audioExtension(partial);
      final filename = 'track.$extension';
      await partial.rename(p.join(staging.path, filename));
      return filename;
    } finally {
      flight.client = null;
      client.close(force: true);
    }
  }
}
