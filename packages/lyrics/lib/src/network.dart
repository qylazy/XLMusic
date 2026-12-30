import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'api.dart';
import 'match.dart';

/// One short-lived session per search/fetch. Only trusted adapters can supply
/// hosts. User-installed JS audio resolvers don't have access to this client.
final class SourceHttp implements LyricHttp {
  SourceHttp(Set<String> hosts) : _hosts = Set.unmodifiable(hosts);

  final Set<String> _hosts;
  final _client = HttpClient()
    ..userAgent = 'XLMusic/0.1'
    ..connectionTimeout = const Duration(seconds: 4);
  static const _maxBytes = 3 * 1024 * 1024;

  void close() => _client.close(force: true);

  @override
  Future<String> request(
    Uri url, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    if (url.scheme != 'https' ||
        !_hosts.contains(url.host) ||
        url.port != 443 ||
        url.userInfo.isNotEmpty ||
        url.hasFragment ||
        url.toString().length > 8192 ||
        (body?.length ?? 0) > 8192 ||
        headers.keys.any(
          (key) => !const {
            'user-agent',
            'accept',
            'referer',
            'content-type',
          }.contains(key.toLowerCase()),
        )) {
      throw const FormatException('歌词源请求超出权限');
    }
    final req = await _client.openUrl(body == null ? 'GET' : 'POST', url);
    req.followRedirects = false;
    headers.forEach(req.headers.set);
    if (body != null) req.add(utf8.encode(body));
    final res = await req.close();
    if (res.statusCode != HttpStatus.ok || res.contentLength > _maxBytes) {
      throw const HttpException('歌词源响应异常');
    }
    var remaining = _maxBytes;
    return res
        .map((bytes) {
          remaining -= bytes.length;
          if (remaining < 0) throw const FormatException('歌词响应过大');
          return bytes;
        })
        .transform(utf8.decoder)
        .join();
  }
}

/// A lookup owns all live requests for one track. Closing a lookup cancels
/// both ongoing IO and any subsequent fetches scheduled by stale futures.
final class LyricLookup {
  LyricLookup({this.timeout = const Duration(seconds: 6)});
  final Duration timeout;
  final _clients = <SourceHttp>{};
  LyricCandidate? _earlyItem;
  Future<LyricPayload?>? _earlyFetch;
  bool _closed = false;
  final failures = <LyricSource, String>{};

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close();
    }
    _clients.clear();
    _earlyItem = null;
    _earlyFetch = null;
  }

  Future<T?> _run<T>(
    LyricProvider provider,
    Future<T> Function(LyricHttp) action, {
    Duration? budget,
  }) async {
    if (_closed) return null;
    if (budget != null && budget <= Duration.zero) {
      failures[provider.source] = '请求超时';
      return null;
    }
    final client = SourceHttp(provider.hosts);
    _clients.add(client);
    try {
      final result = await action(client)
          .timeout(budget != null && budget < timeout ? budget : timeout);
      return _closed ? null : result;
    } on TimeoutException {
      failures[provider.source] = '请求超时';
    } on FormatException {
      failures[provider.source] = '响应格式异常';
    } catch (_) {
      // Socket and protocol errors can contain keywords and lookup keys.
      failures[provider.source] = '暂时无法连接';
    } finally {
      _clients.remove(client);
      client.close();
    }
    return null;
  }

  Future<List<LyricCandidate>> search(
    Iterable<LyricProvider> sources,
    LyricQuery query, {
    Duration? budget,
    void Function(LyricProvider, List<LyricCandidate>)? onPage,
  }) async {
    if (query.title.trim().isEmpty ||
        utf8.encode(query.keyword).length > 1024) {
      return const [];
    }
    final lists = await Future.wait(
      sources.map((provider) async {
        final rows = await _run(
          provider,
          (http) => provider.search(http, query),
          budget: budget,
        );
        if (rows == null) return const <LyricCandidate>[];
        final ids = <String>{};
        final page = rows
            .take(20)
            .where(
              (c) =>
                  c.source == provider.source &&
                  c.id.isNotEmpty &&
                  ids.add(c.id) &&
                  c.title.isNotEmpty &&
                  c.title.length <= 512 &&
                  c.artist.length <= 512 &&
                  c.album.length <= 512 &&
                  c.id.length <= 256,
            )
            .toList();
        if (!_closed && page.isNotEmpty) onPage?.call(provider, page);
        return page;
      }),
    );
    return lists.expand((rows) => rows).toList();
  }

  /// Try additional public catalogue queries for sources with no verified
  /// match. Always score the merged results against the original recording.
  Future<List<LyricMatch>> searchMatches(
    Iterable<LyricProvider> sources,
    LyricQuery track, {
    void Function(LyricMatch, LyricPayload)? onPreview,
  }) async {
    final rows = await search(
      sources,
      searchMetadata(track),
      onPage: onPreview == null
          ? null
          : (provider, page) {
              if (_earlyFetch != null || _closed) return;
              // Only one verified recording may start early. Sharing this request
              // with the final resolver avoids downloading the same lyrics twice.
              final first = rankLyrics(track, page).firstOrNull;
              if (first == null || !first.eligible || first.score < 95) return;
              final item = first.candidate;
              _earlyItem = item;
              final pending = _earlyFetch = _run<LyricPayload?>(
                provider,
                (http) => provider.fetch(http, item),
              );
              unawaited(
                pending.then((payload) {
                  if (_closed || payload == null) return;
                  try {
                    onPreview(first, payload);
                  } catch (_) {
                    // The preview is opportunistic. A failed renderer must
                    // neither abort the final lookup nor leak source data.
                  }
                }),
              );
            },
    );
    final original = rankLyrics(track, rows);
    if (_closed) return const [];
    final confirmed = {
      for (final match in original)
        if (match.eligible ||
            (track.durationMs <= 0 && match.reason == '缺少录音时长'))
          match.candidate.source,
    };
    final links = <LyricSource, String>{};
    for (final match in original.where((match) => match.eligible)) {
      final candidate = match.candidate;
      if (candidate.source == LyricSource.netease ||
          candidate.source == LyricSource.qq) {
        links.putIfAbsent(candidate.source, () => candidate.id);
      }
    }
    final variants = fallbackSearchMetadata(track);

    final additions = await Future.wait(
      sources
          .where(
            (source) =>
                !confirmed.contains(source.source) &&
                !failures.containsKey(source.source),
          )
          .map((source) async {
            final queries = [
              if (source.source == LyricSource.amll)
                for (final entry in links.entries)
                  if ((source: entry.key, id: entry.value) != track.recording)
                    LyricQuery(
                      title: track.title,
                      artist: track.artist,
                      album: track.album,
                      durationMs: track.durationMs,
                      recording: (source: entry.key, id: entry.value),
                    ),
              ...variants,
            ];
            final clock = Stopwatch()..start();
            final found = <LyricCandidate>[];
            for (final query in queries) {
              if (_closed || clock.elapsed >= timeout) break;
              found.addAll(
                await search([source], query, budget: timeout - clock.elapsed),
              );
              if (_closed || failures.containsKey(source.source)) break;
              if (rankLyrics(track, [...rows, ...found]).any(
                (match) =>
                    match.candidate.source == source.source && match.eligible,
              )) {
                break;
              }
            }
            return found;
          }),
    );
    if (_closed) return const [];
    if (additions.every((page) => page.isEmpty)) return original;
    final combined = {for (final row in rows) (row.source, row.id): row};
    for (final row in additions.expand((page) => page)) {
      combined.putIfAbsent((row.source, row.id), () => row);
    }
    return rankLyrics(track, combined.values);
  }

  Future<LyricPayload?> fetch(
    LyricProvider provider,
    LyricCandidate item, {
    Duration? budget,
  }) async {
    if (_closed || provider.source != item.source) return null;
    if (identical(_earlyItem, item)) return _earlyFetch;
    return _run<LyricPayload?>(
      provider,
      (http) => provider.fetch(http, item),
      budget: budget,
    );
  }
}
