part of 'website.dart';

/// Normalize the visible rows returned by the embedded desktop DOM reader.
/// readWebsiteSnapshot runs the same final schema/route checks as on macOS.
Map<String, Object?> _desktopEvidence(
  AccountPlatform platform,
  String json,
  Object? selected,
) {
  if (json.length > 512000) throw invalidWebsiteResponse;
  final Object? input;
  try {
    input = jsonDecode(json);
  } on FormatException {
    throw invalidWebsiteResponse;
  }
  if (input is! Map<String, dynamic>) throw invalidWebsiteResponse;
  Map<String, Object?> notice(String state, String message) => {
    'state': state,
    'name': '',
    'message': message,
    'playlists': const [],
    'tracks': const [],
  };
  if (input['loading'] == true) return notice('loading', '官网页面正在加载，请稍后同步');
  final signedIn = input['signedIn'] == true;
  final signedOut = input['signedOut'] == true;
  if (signedIn == signedOut) return notice('unknown', '请在官网完成登录后重新同步');
  if (signedOut) return notice('signedOut', '请在官网登录后同步');
  String display(Object? value) =>
      value is String && _text(value, 160) ? value.trim() : '';
  final name = display(input['name']);
  final library = input['library'] == true;
  final selectedList =
      selected is String &&
      selected.isNotEmpty &&
      _canonicalItem(platform, input['playlistPage'], true) == selected;
  List<Map<String, String>> items(Object? rows, bool playlist) {
    if (rows == null) return const [];
    if (rows is! List || rows.length > 100) throw invalidWebsiteResponse;
    final result = <Map<String, String>>[];
    for (final row in rows.whereType<Map>()) {
      final id = _canonicalItem(platform, row['href'], playlist);
      final title = display(row['name']);
      if (id != null && title.isNotEmpty) {
        result.add({
          'id': id,
          'name': title,
          'subtitle': display(row['subtitle']),
        });
      }
    }
    return result;
  }

  final playlists = items(library ? input['playlists'] : null, true);
  final tracks = items(
    library
        ? input['libraryTracks']
        : selectedList
        ? input['playlistTracks']
        : null,
    false,
  );
  return {
    'state': 'signedIn',
    'name': _letter.hasMatch(name) && !_privateName.hasMatch(name) ? name : '',
    'message': playlists.isEmpty && tracks.isEmpty
        ? '已登录，请打开个人曲库或歌单后同步'
        : '已同步页面中可见的曲库条目',
    'playlists': playlists,
    'tracks': tracks,
    'showsFavorites': library && input['showsFavorites'] == true,
  };
}

/// Accept the official page's legacy routes, never arbitrary URL parameters,
/// account links, media addresses, redirects or user-info components.
String? _canonicalItem(AccountPlatform platform, Object? raw, bool playlist) {
  if (raw is! String || raw.length > 2048 || _unsafeRoute.hasMatch(raw)) {
    return null;
  }
  final route = (playlist ? _playlistRoutes : _trackRoutes)[platform];
  if (route == null) return null;
  if (route.matchAsPrefix(raw)?.end == raw.length) return raw;
  String? normalized;
  switch (platform) {
    case AccountPlatform.netease:
      final match = _neteaseLink.firstMatch(raw);
      if (match != null) {
        normalized = 'https://music.163.com/#/${match[1]!}?id=${match[2]!}';
      }
    case AccountPlatform.qq:
      final match = _qqLink.firstMatch(raw);
      if (match == null) break;
      final label = match[1] ?? match[3];
      normalized =
          'https://y.qq.com/n/ryqq_v2/${label == 'playlist' ? 'playlist/' : 'songDetail/'}${(match[2] ?? match[4])!}';
    case AccountPlatform.kugou:
      final match = _kugouLink.firstMatch(raw);
      if (match != null) {
        normalized = 'https://www.kugou.com/${match[1]!}${playlist ? '/' : ''}';
      }
    case AccountPlatform.apple:
      final match = _appleLink.firstMatch(raw);
      if (match == null) break;
      final type = match[2];
      if ((type == 'album') != (match[4] != null)) break;
      if (type == 'album' && !_trackNumber.hasMatch(match[3]!)) break;
      normalized =
          'https://music.apple.com/${match[1]!}/${type == 'album' ? 'song' : type!}/${(match[4] ?? match[3])!}';
    default:
      return null;
  }
  if (normalized == null ||
      route.matchAsPrefix(normalized)?.end != normalized.length) {
    return null;
  }
  return normalized;
}

final _unsafeRoute = RegExp(r'[\x00-\x20\\\x7f]|/\.\.?/');
final _trackNumber = RegExp(
  '^$_number'
  r'$',
);
final _neteaseLink = RegExp(
  r'^https://music\.163\.com/(?:(?:my/)?m/)?(playlist|song)\?id=([1-9]\d{0,19})$',
);
final _qqLink = RegExp(
  r'^https://y\.qq\.com/n/(?:ryqq(?:_v2)?/(playlist|songDetail)/([A-Za-z0-9]{1,32})/?|yqq/(playlist|song)/([A-Za-z0-9]{1,32})\.html)$',
);
final _kugouLink = RegExp(
  r'^https://(?:www\.)?kugou\.com/(songlist/gcid_[a-z0-9]{1,48}|mixsong/[a-z0-9]{1,32}\.html)/?$',
);
final _appleLink = RegExp(
  r'^https://music\.apple\.com/(library|[a-z]{2})/(playlist|song|album)/(?:[^/?#]+/)?([a-zA-Z0-9_.-]{1,98})/?(?:\?i=([1-9]\d{0,19}))?$',
);
