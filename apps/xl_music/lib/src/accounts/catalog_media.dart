import 'dart:convert';

import 'cloud_cover_url.dart';
import 'connection.dart';
import 'models.dart';
import 'qr.dart';
import 'qr_http.dart';

typedef _Row = Map<String, dynamic>;
const kugouSearchHost = 'songsearch.kugou.com';
const sodaSearchHost = 'api-vehicle.volcengine.com';
const kugouMediaHost = 'm.kugou.com';

bool platformAudioHost(AccountPlatform platform, String host) =>
    switch (platform) {
      AccountPlatform.kugou => RegExp(
        r'^(sharefs|fs|webfs)(\.[a-z0-9-]+)?\.kugou\.com$',
      ).hasMatch(host),
      AccountPlatform.soda => RegExp(
        r'^v[0-9]+(-[a-z0-9-]+)*\.(douyinvod|bytecdn|bytedance|douyin)\.com$',
      ).hasMatch(host),
      _ => false,
    };

String _text(Object? value) =>
    value is String &&
        value.length <= 4096 &&
        !RegExp(r'[\x00-\x1f]').hasMatch(value)
    ? value.trim()
    : '';
int? _number(Object? v) => int.tryParse('$v');
final _hash = RegExp(r'^[a-fA-F0-9]{32}$');
final _id = RegExp(r'^[1-9][0-9]{0,19}$');

// These catalog requests contain no account cookies. Artist results are
// derived from credited performers, not invented artist IDs from track IDs.
mixin CatalogMedia
    implements QrSearchProvider, QrArtistSearchProvider, QrStreamProvider {
  AccountPlatform get mediaPlatform;
  Future<QrResponse> catalogRequest(QrRequest request, AccountOperation op);
  @override
  Future<AccountPage> searchTracks(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) => _search(query, offset, limit, op, false);
  @override
  Future<AccountPage> searchArtists(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) => _search(query, offset, limit, op, true);

  Future<AccountPage> _search(
    String query,
    int offset,
    int limit,
    AccountOperation op,
    bool artists,
  ) async {
    op.check();
    if (query.trim().isEmpty || offset < 0 || limit < 1 || limit > 10) {
      throw invalidAccountResponse;
    }
    final kg = mediaPlatform == AccountPlatform.kugou;
    const size = 10;
    final start = kg ? offset % size : 0;
    final uri = kg
        ? Uri.https(kugouSearchHost, '/song_search_v2', {
            'keyword': query,
            'page': '${offset ~/ size + 1}',
            'pagesize': '$size',
          })
        : Uri.https(sodaSearchHost, '/v2/search/type', {
            'keyword': query,
            'search_type': 'music',
            'limit': '$limit',
            'real_offset': '$offset',
            'search_source': 'qishui',
            'aid': '386088',
          });
    final root = _decode(await catalogRequest(QrRequest(uri), op));
    final data = root['data'];
    if (data is! _Row ||
        (kg
            ? root['status'] != 1 || _number(root['error_code']) != 0
            : root['errno'] != 0)) {
      throw invalidAccountResponse;
    }
    final list = data[kg ? 'lists' : 'list'];
    if (list is! List) throw invalidAccountResponse;
    final rows = list.skip(start).take(limit);
    final result = <String, AccountItem>{};
    for (final row in rows.whereType<_Row>()) {
      if (!kg && row['source'] != 'qishui') continue;
      final id = _text(row[kg ? 'FileHash' : 'item_id']).toLowerCase();
      final title = _text(row[kg ? 'SongName' : 'title']);
      final author = row['author_info'];
      final artist = _text(
        kg
            ? row['SingerName']
            : author is _Row
            ? author['name']
            : null,
      );
      if (!(kg ? _hash : _id).hasMatch(id) || title.isEmpty) continue;
      if (artists) {
        final singers = row['Singers'];
        final names = kg && singers is List
            ? singers.whereType<_Row>().map((v) => _text(v['name']))
            : artist.split(RegExp(r'\s*/\s*'));
        for (final name in names) {
          if (name.isEmpty ||
              !name.toLowerCase().contains(query.trim().toLowerCase())) {
            continue;
          }
          final key = name.toLowerCase();
          result[key] = AccountItem(key, name, '');
        }
      } else {
        final seconds = row[kg ? 'Duration' : 'duration'];
        result[id] = AccountItem(
          id,
          title,
          artist,
          kugouAlbumId: kg ? kugouAlbumIdOf(row['AlbumID']) : null,
          album: _text(row[kg ? 'AlbumName' : 'collection_name']),
          durationMs:
              seconds is num &&
                  seconds.isFinite &&
                  seconds > 0 &&
                  seconds < 86400
              ? (seconds * 1000).round()
              : 0,
          coverUrl: kg
              ? kugouArtworkLookup(id)
              : cloudCoverUrl(mediaPlatform, row['cover_url']),
        );
      }
    }
    final end = offset + rows.length;
    final more = kg
        ? end < (_number(data['total']) ?? end)
        : data['has_more'] == true;
    return AccountPage(
      result.values.take(limit),
      more && rows.isNotEmpty ? end : null,
    );
  }
}

_Row _decode(QrResponse response) {
  try {
    final value = jsonDecode(response.text);
    if (value is _Row) return value;
  } on FormatException {
    throw invalidAccountResponse;
  }
  throw invalidAccountResponse;
}

Uri _audio(AccountPlatform platform, Object? url) {
  final uri = Uri.tryParse(_text(url));
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.authority.contains('@') ||
      uri.hasFragment ||
      uri.path.length < 2 ||
      !platformAudioHost(platform, uri.host)) {
    throw qrStreamUnsafeMedia;
  }
  return uri;
}

Uri kugouGrant(QrResponse response, String id) {
  final data = _decode(response);
  if (_number(data['status']) != 1 || _number(data['errcode']) != 0) {
    if (_text(data['error']) == '需要付费') throw qrStreamNotAuthorized;
    throw qrStreamAddressMissing;
  }
  if (!_hash.hasMatch(id) ||
      _text(data['hash']).toLowerCase() != id.toLowerCase()) {
    throw qrStreamInvalidResponse;
  }
  bool flagged(Object? value) =>
      value == true || _number(value) == 1 || value == 'true';
  if (flagged(data['is_free_part']) ||
      data['free_part'] != null ||
      flagged(data['is_trial']) ||
      (_number(data['timeLength']) ?? 0) <= 0) {
    throw qrStreamNotAuthorized;
  }
  final backup = data['backup_url'];
  var rejected = false;
  for (final candidate in [data['url'], if (backup is List) ...backup]) {
    if (_text(candidate).isEmpty) continue;
    try {
      return _audio(AccountPlatform.kugou, candidate);
    } on AccountException {
      rejected = true;
    }
  }
  throw rejected ? qrStreamUnsafeMedia : qrStreamAddressMissing;
}

Uri sodaGrant(QrResponse response, String id) {
  if (response.bytes.isEmpty) throw qrStreamAddressMissing;
  final root = _decode(response);
  final track = root['track'] ?? root['track_info'];
  final status = root['status_info'];
  if (_number(root['status_code'] ?? 0) != 0 ||
      (status is _Row && _number(status['status_code'] ?? 0) != 0)) {
    throw qrStreamNotAuthorized;
  }
  if (track is! _Row || track['id'] != id || !_id.hasMatch(id)) {
    throw qrStreamInvalidResponse;
  }
  final duration = _number(track['duration']) ?? 0;
  final info = track['audio_info'];
  final player = root['track_player'];
  final entries = <dynamic>[];
  if (info is _Row && info['play_info_list'] is List) {
    entries.addAll(info['play_info_list'] as List);
  }
  if (player is _Row &&
      player['url_player_info'] is String &&
      player['url_player_info'] != '') {
    try {
      final meta = jsonDecode(player['url_player_info'] as String);
      if (meta is _Row && meta['PlayInfoList'] is List) {
        entries.addAll(meta['PlayInfoList'] as List);
      }
    } on FormatException {
      throw qrStreamInvalidResponse;
    }
  }
  if (entries.isEmpty) throw qrStreamAddressMissing;
  for (final entry in entries.whereType<_Row>()) {
    if ((entry['play_auth'] ?? entry['PlayAuth'] ?? '') != '' ||
        (entry['encrypt'] ?? entry['Encrypt'] ?? 0) != 0) {
      continue;
    }
    final length = double.tryParse('${entry['duration'] ?? entry['Duration']}');
    if (length == null ||
        !length.isFinite ||
        duration <= 0 ||
        ((length - duration).abs() > 2000 &&
            (length * 1000 - duration).abs() > 2000)) {
      continue;
    }
    final url = entry['main_play_url'] ?? entry['MainPlayUrl'];
    if (_text(url).isNotEmpty) return _audio(AccountPlatform.soda, url);
  }
  throw qrStreamNotAuthorized;
}
