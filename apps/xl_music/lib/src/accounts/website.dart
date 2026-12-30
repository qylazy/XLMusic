import 'dart:convert';

import 'models.dart';

part 'website_evidence.dart';

const websiteClosed = AccountException(
  AccountErrorCode.webClosed,
  '官网窗口已关闭，请重新打开后同步',
);

const invalidWebsiteResponse = AccountException(
  AccountErrorCode.invalidResponse,
  '官网返回了无法识别的会话数据，请重新同步',
);

const invalidWebsiteDestination = AccountException(
  AccountErrorCode.invalidInput,
  '请打开官网入口或本次同步中显示的歌单或曲目',
);

AccountWebSnapshot readWebsiteSnapshot(AccountPlatform platform, Object? data) {
  if (data case {'xlWebsiteEvidence': String json}) {
    data = {
      ..._desktopEvidence(platform, json, data['selectedPlaylist']),
      'historyAccountKey': data['verifiedAccountKey'],
    };
  }
  if (data
      case {
        'state': String state,
        'name': String name,
        'message': String message,
        'playlists': List playlists,
        'tracks': List tracks,
      }
      when _states.contains(state) &&
          _text(name, 160) &&
          _text(message, 512) &&
          (name.isEmpty ||
              (_letter.hasMatch(name) && !_privateName.hasMatch(name))) &&
          (state == 'signedIn' ||
              (name.isEmpty && playlists.isEmpty && tracks.isEmpty))) {
    return AccountWebSnapshot(
      state: state,
      name: name,
      message: message,
      playlists: _items(playlists, _playlistRoutes[platform]!),
      tracks: _items(tracks, _trackRoutes[platform]!),
      showsFavorites: state == 'signedIn' && data['showsFavorites'] == true,
      historyAccountKey: switch (data['historyAccountKey']) {
        final String key
            when state == 'signedIn' &&
                platform == AccountPlatform.qq &&
                RegExp(r'^[ue]:[a-f0-9]{64}$').stringMatch(key) == key =>
          key,
        _ => null,
      },
    );
  }
  throw invalidWebsiteResponse;
}

AccountPage readQqLibraryPage(
  Object? data,
  String section,
  int offset,
  int limit,
) {
  if (data case {'xlQqPage': String json}) {
    if (json.length > 512000) throw invalidWebsiteResponse;
    try {
      data = jsonDecode(json);
    } on FormatException {
      throw invalidWebsiteResponse;
    }
    if (data case {'items': List items}) {
      if (items.length > limit) throw invalidWebsiteResponse;
      for (final row in items.whereType<Map>()) {
        if (!_validQqCover(row['coverUrl'])) row.remove('coverUrl');
      }
    }
  }
  if (data case {'items': List rows} when rows.length <= limit) {
    final next = data['nextOffset'];
    if (next != null &&
        (next is! int ||
            next <= offset ||
            next < offset + rows.length ||
            next > 2147483647)) {
      throw invalidWebsiteResponse;
    }
    final route = section == 'playlists' ? _qqPlaylistRoute : _qqTrackRoute;
    return AccountPage(
      _items(rows, route, readCover: true),
      next as int?,
      personalized: section == 'daily',
    );
  }
  throw invalidWebsiteResponse;
}

bool _validQqCover(Object? value) {
  if (value is! String || value.length > 2048) return false;
  final uri = accountHttpsUri(value);
  if (uri == null || uri.hasQuery || uri.hasFragment || uri.hasPort) {
    return false;
  }
  return const {
        'y.gtimg.cn',
        'qpic.y.qq.com',
        'qpic.y.gtimg.cn',
      }.contains(uri.host) ||
      (uri.host == 'y.qq.com' &&
          uri.path.startsWith('/mediastyle/global/img/cover_'));
}

/// Apply the same strict form accepted by the Swift website bridge. The
/// embedded browser never gets to nominate an arbitrary media host.
Uri? verifiedQqWebsiteUri(String raw) {
  if (raw.length > 4096 || !_qqMedia.hasMatch(raw)) return null;
  final names = <String>{};
  for (final field in raw.substring(raw.indexOf('?') + 1).split('&')) {
    if (_qqField.matchAsPrefix(field)?.end != field.length ||
        !names.add(field.substring(0, field.indexOf('=')))) {
      return null;
    }
  }
  return names.contains('vkey') ? accountHttpsUri(raw) : null;
}

final _qqMedia = RegExp(
  r'^https://(?:dl|isure|isure6|ws)\.stream\.qqmusic\.qq\.com/M500[A-Za-z0-9]{1,64}\.mp3\?',
);
final _qqField = RegExp(
  r'(?:src=M500[A-Za-z0-9]{14}\.mp3|uin=[A-Za-z0-9_-]*|(?:vkey|guid|fromtag|platform|sdtfrom)=[A-Za-z0-9_-]+)',
);

List<AccountItem> _items(
  List<Object?> rows,
  RegExp route, {
  bool readCover = false,
}) {
  if (rows.length > 100) throw invalidWebsiteResponse;
  final items = <AccountItem>[];
  final ids = <String>{};
  for (final row in rows) {
    if (row
        case {'id': String id, 'name': String name, 'subtitle': String subtitle}
        when id.length <= 2048 &&
            route.matchAsPrefix(id)?.end == id.length &&
            _text(name, 160) &&
            name.trim().isNotEmpty &&
            _text(subtitle, 160)) {
      if (ids.add(id)) {
        items.add(
          AccountItem(
            id,
            name,
            subtitle,
            sourceUrl: Uri.parse(id),
            album: switch (row['album']) {
              String album when _text(album, 160) => album.trim(),
              _ => '',
            },
            durationMs: accountTrackDuration(row['durationMs']),
            coverUrl: readCover ? accountHttpsUri(row['coverUrl']) : null,
          ),
        );
      }
    } else {
      throw invalidWebsiteResponse;
    }
  }
  return items;
}

bool _text(String value, int limit) =>
    value.length <= limit && !_invisibleControl.hasMatch(value);

const _states = {'signedIn', 'signedOut', 'unknown', 'loading'};
final _letter = RegExp(r'\p{L}', unicode: true);
final _privateName = RegExp(r'[@＠]|[0-9]{6}|[*＊]{2}');
final _invisibleControl = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
);

// The native reader emits canonical item URLs. Match the raw text so URI
// normalization cannot turn an unexpected host, route or query into valid input.
const _number = r'[1-9][0-9]{0,19}';
final _qqPlaylistRoute = RegExp(
  r'https://y\.qq\.com/n/ryqq_v2/playlist/'
  '($_number)',
);
final _qqTrackRoute = RegExp(
  r'https://y\.qq\.com/n/ryqq_v2/songDetail/[A-Za-z0-9]{1,32}',
);

int? qqWebsitePlaylistId(String url) {
  final match = _qqPlaylistRoute.matchAsPrefix(url);
  if (match == null || match.end != url.length) return null;
  return int.tryParse(match.group(1)!);
}

final _playlistRoutes = {
  AccountPlatform.netease: RegExp(
    r'https://music\.163\.com/#/playlist\?id='
    '$_number',
  ),
  AccountPlatform.qq: _qqPlaylistRoute,
  AccountPlatform.kugou: RegExp(
    r'https://www\.kugou\.com/songlist/gcid_[a-z0-9]{1,48}/',
  ),
  AccountPlatform.apple: RegExp(
    r'https://music\.apple\.com/(?:library/playlist/p\.[A-Za-z0-9_-]{1,96}|[a-z]{2}/playlist/pl\.[A-Za-z0-9_-]{1,90})',
  ),
};
final _trackRoutes = {
  AccountPlatform.netease: RegExp(
    r'https://music\.163\.com/#/song\?id='
    '$_number',
  ),
  AccountPlatform.qq: _qqTrackRoute,
  AccountPlatform.kugou: RegExp(
    r'https://www\.kugou\.com/mixsong/[a-z0-9]{1,32}\.html',
  ),
  AccountPlatform.apple: RegExp(
    r'https://music\.apple\.com/[a-z]{2}/song/'
    '$_number',
  ),
};
