part of 'sources.dart';

enum PluginQuery {
  playlists,
  recommendations,
  daily,
  favorites,
  tracks,
  search,
  artists,
  action,
}

extension SourceCatalogOperations on SourceStore {
  Future<List<int>> rankCandidates(
    SourceInfo info,
    AccountOperation operation,
    List<Map<String, Object>> candidates,
  ) {
    if (!info.permissions.contains('recommend.rank') ||
        candidates.isEmpty ||
        candidates.length > 128) {
      throw const FormatException('推荐排序请求无效');
    }
    return _readPlatform(info, operation, (_) async {
      final reply = await _request({
        'action': 'rank',
        'package': info._package,
        'candidates': candidates,
      });
      if (reply case {'order': List order}
          when order.length == candidates.length &&
              order.every((i) => i is int && i >= 0 && i < order.length) &&
              order.toSet().length == order.length) {
        return order.cast<int>();
      }
      throw const FormatException('推荐排序结果无效');
    });
  }

  /// Only the host may call a model. The isolated worker sees the metadata and
  /// an ordered list of validated labels, never the request or provider reply.
  Future<Map<String, dynamic>> classification(
    SourceInfo info,
    AccountOperation operation, {
    String? mode,
    List<Map<String, String>>? tracks,
    Future<List<String?>> Function()? predict,
  }) {
    if (!info.permissions.contains('ai.classify')) {
      throw const FormatException('未获准分类歌曲');
    }
    return _readPlatform(info, operation, (flight) async {
      final predictions = await predict?.call();
      if (predictions != null) await _approved(info, flight);
      operation.check();
      final result = await _request({
        'action': mode == null ? 'describe' : 'classify',
        'package': info._package,
        'mode': ?mode,
        'tracks': ?tracks,
        'predictions': ?predictions,
      });
      if (result is! Map<String, dynamic>) {
        throw const FormatException('分类结果无效');
      }
      return result;
    });
  }

  /// Recheck approval on both sides of the worker and each network round trip.
  /// The JS process can ask for one GET. It never gets the HTTP client, headers
  /// or credentials and cannot chain a response into another fetch.
  Future<AccountPage> catalog(
    SourceInfo info,
    PluginQuery operation, {
    int offset = 0,
    int limit = 50,
    String? section,
    String? playlistId,
    String? query,
    String? actionId,
    String? trackId,
    AccountOperation? cancellation,
  }) async {
    if (info.platform == null) throw const FormatException('未声明音乐平台');
    final input = <String, Object>{
      'action': 'catalog',
      'package': info._package,
      'operation': operation.name,
      'offset': offset,
      'limit': limit,
      'section': ?section,
      'playlistId': ?playlistId,
      'query': ?query,
      'actionId': ?actionId,
      'trackId': ?trackId,
    };
    return _readPlatform(info, cancellation, (flight) async {
      var result = await _request(input);
      if (result case {'url': String url}) {
        final uri = _approvedUri(info, url, 'catalog.fetch');
        await _approved(info, flight);
        final bytes = await _readPublic(
          uri,
          flight,
          json: true,
          maxBytes: 256 * 1024,
        );
        await _approved(info, flight);
        result = await _request({...input, 'response': utf8.decode(bytes)});
      }
      if (result is! Map<String, dynamic> || result['items'] is! List) {
        throw const FormatException('平台未返回有效的曲库页');
      }
      return AccountPage(
        [
          for (final item in result['items'] as List)
            AccountItem(
              item['id'] as String,
              item['name'] as String,
              item['subtitle'] as String? ?? '',
              album: item['album'] as String? ?? '',
              durationMs: item['durationMs'] as int? ?? 0,
              coverUrl: item['coverUrl'] == null
                  ? null
                  : _approvedUri(
                      info,
                      item['coverUrl'] as String,
                      'artwork.fetch',
                    ),
            ),
        ],
        result['nextOffset'] as int?,
        personalized: result['personalized'] == true,
      );
    });
  }

  Future<Uint8List> platformArtwork(
    SourceInfo info,
    Uri target,
    int maxBytes,
    AccountOperation operation,
  ) {
    final uri = _approvedUri(info, target.toString(), 'artwork.fetch');
    return _readPlatform(
      info,
      operation,
      (flight) => _readPublic(
        uri,
        flight,
        json: false,
        maxBytes: maxBytes.clamp(1, 2 * 1024 * 1024),
      ),
    );
  }

  Future<void> _approved(SourceInfo info, _SourceFlight flight) =>
      _withState(info.id, () async {
        flight.check();
        await _current(info, active: true);
        flight.check();
      });

  Future<T> _readPlatform<T>(
    SourceInfo info,
    AccountOperation? operation,
    Future<T> Function(_SourceFlight flight) run,
  ) async {
    operation?.check();
    final key = _key(info.id);
    final reads = SourceStore._reads.putIfAbsent(key, () => {});
    final flight = _SourceFlight();
    reads.add(flight);
    final unregister = operation?.onCancel(() => flight.cancel('平台请求已取消'));
    try {
      await _approved(info, flight);
      final result = await run(flight);
      await _approved(info, flight);
      return result;
    } on TimeoutException {
      throw const FormatException('读取平台内容超时');
    } on IOException {
      flight.check();
      throw const FormatException('无法连接平台或读取插件文件');
    } finally {
      unregister?.call();
      flight.cancel('平台请求已结束');
      reads.remove(flight);
      if (reads.isEmpty && identical(reads, SourceStore._reads[key])) {
        SourceStore._reads.remove(key);
      }
    }
  }

  static Uri _approvedUri(SourceInfo info, String raw, String permission) {
    final uri = Uri.tryParse(raw);
    if (!info.permissions.contains(permission) ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.authority != uri.host ||
        uri.hasFragment ||
        !info.hosts.contains(uri.host) ||
        !raw.startsWith('https://${uri.host}') ||
        raw.contains(RegExp(r'[\s\\\x00-\x1f\x7f]'))) {
      throw const FormatException('该插件未获准访问此地址');
    }
    return uri;
  }

  static Future<Uint8List> _readPublic(
    Uri uri,
    _SourceFlight flight, {
    required bool json,
    required int maxBytes,
  }) async {
    final client = await flight.open(uri);
    Future<Uint8List> read() async {
      final request = await client.getUrl(uri);
      flight.check();
      request.followRedirects = false;
      request.headers
        ..set(
          HttpHeaders.acceptHeader,
          json ? 'application/json' : 'image/jpeg, image/png',
        )
        ..set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      flight.check();
      final type = response.headers.contentType?.mimeType.toLowerCase() ?? '';
      final allowed = json
          ? type == 'application/json' ||
                (type.startsWith('application/') && type.endsWith('+json'))
          : const {'image/jpeg', 'image/png'}.contains(type);
      if (response.statusCode != HttpStatus.ok ||
          !allowed ||
          response.contentLength == 0 ||
          response.contentLength > maxBytes) {
        throw const FormatException('平台返回的数据格式或大小不符合要求');
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in response) {
        flight.check();
        if (data.length + chunk.length > maxBytes) {
          throw const FormatException('平台返回的内容过大');
        }
        data.add(chunk);
      }
      if (response.contentLength >= 0 &&
          response.contentLength != data.length) {
        throw const FormatException('平台返回的内容不完整');
      }
      return data.takeBytes();
    }

    try {
      return await read().timeout(SourceStore._ioDeadline);
    } finally {
      flight.client = null;
      client.close(force: true);
    }
  }
}
