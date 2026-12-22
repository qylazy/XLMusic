import 'models.dart';

const cloudCoverThumbnailSize = 300;
const cloudCoverMaxDimension = 600;
const cloudCoverHighResolutionSize = 800;
const _smallThumbnailSize = 150;

final _urlPattern = RegExp(
  r'^(https?)://([a-z0-9.-]+)(?::([0-9]+))?(/[^?#]*)(?:\?([^#]*))?$',
  caseSensitive: false,
);
final _nonPrintable = RegExp(r'[^!-~]');
final _qqPlaylistPath = RegExp(
  r'^/music_cover/([A-Za-z0-9_-]{1,128})/(?:0|[1-9][0-9]{0,3})$',
);
final _qqAlbumPath = RegExp(
  r'^/music/photo_new/T002R(90|150|180|300|500|600|800|1000)x\1M000([A-Za-z0-9]{14})\.jpg$',
);
final _qqArtistPath = RegExp(
  r'^/music/photo_new/T001R(90|150|180|300|500|600|800|1000)x\1M000([A-Za-z0-9]{14})(_(?:[0-9]{1,3}))?\.jpg$',
);
final _neteaseLegacyPath = RegExp(
  r'^/[A-Za-z0-9_-]{1,128}={0,2}/[0-9]{1,20}\.jpg$',
);
final _neteaseImagePath = RegExp(r'^/[A-Za-z0-9_-]{22}==/[0-9]{1,20}\.jpg$');
const _neteaseImageHosts = {
  'p1.music.126.net',
  'p2.music.126.net',
  'p3.music.126.net',
  'p4.music.126.net',
};
final _neteaseObjectPath = RegExp(
  r'^/obj/[A-Za-z0-9_-]{1,64}/[0-9]{1,20}/(?:[a-f0-9]{4}/){3}[a-f0-9]{32}\.(?:jpg|png)$',
);
final _neteaseSize = RegExp(r'^param=([1-9][0-9]{0,2})y\1$');
const _neteaseThumbnailQuery =
    'param=${cloudCoverThumbnailSize}y$cloudCoverThumbnailSize';
final _spotifyImagePath = RegExp(r'^/image/[a-f0-9]{40}$');
final _spotifyMosaicPath = RegExp(r'^/(?:60|300|640)/([a-f0-9]{160})$');
const _appleHosts = {
  'is1-ssl.mzstatic.com',
  'is2-ssl.mzstatic.com',
  'is3-ssl.mzstatic.com',
  'is4-ssl.mzstatic.com',
  'is5-ssl.mzstatic.com',
};
final _applePath = RegExp(
  r'^/image/thumb/(?:Music|Features|Video|FuseSocial)[0-9]{0,3}/v4/'
  r'(?:[a-f0-9]{2}/){3}[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}/'
  r'[A-Za-z0-9][A-Za-z0-9_.-]{0,159}/'
  r'([1-9][0-9]{0,2})x([1-9][0-9]{0,2})(?:bb)?\.(?:jpg|jpeg|png)$',
);

// Resolve missing artwork lazily, only when online artwork is enabled.
Uri kugouArtworkLookup(String hash) => Uri.https(
  'm.kugou.com',
  '/app/i/getSongInfo.php',
  {'hash': hash.toUpperCase(), 'cmd': 'playInfo'},
);

/// Normalizes known CDN cover URLs for account items.
Uri? cloudCoverUrl(AccountPlatform platform, Object? raw) {
  final source = switch (raw) {
    String value => value,
    Uri value => value.toString(),
    _ => null,
  };
  if (source == null || source.length > 512 || _nonPrintable.hasMatch(source)) {
    return null;
  }

  final match = _urlPattern.firstMatch(source);
  if (match == null) return null;
  final scheme = match[1]!.toLowerCase();
  final host = match[2]!.toLowerCase();
  final port = match[3];
  final path = match[4]!;
  final query = match[5];
  if (port != null && port != (scheme == 'https' ? '443' : '80')) return null;

  switch (platform) {
    case AccountPlatform.soda:
      if (scheme == 'https' &&
          query == null &&
          RegExp(r'^p[0-9]+-luna\.douyinpic\.com$').hasMatch(host) &&
          RegExp(r'^/img/tos-[a-z0-9-]+/[a-zA-Z0-9_~:-]+\.image$')
              .hasMatch(path)) {
        return Uri.parse(source);
      }
      return null;
    case AccountPlatform.kugou:
      if (scheme == 'https' &&
          host == 'm.kugou.com' &&
          path == '/app/i/getSongInfo.php' &&
          query != null &&
          RegExp(r'^hash=[A-F0-9]{32}&cmd=playInfo$').hasMatch(query)) {
        return Uri.parse(source);
      }
      if (query == null &&
          host == 'imge.kugou.com' &&
          RegExp(r'^/stdmusic/[0-9]+/[0-9]{8}/[0-9a-zA-Z_-]+\.jpg$')
              .hasMatch(path)) {
        return Uri.https(host, path);
      }
      return null;
    case AccountPlatform.qq:
      return _qqCoverUrl(host, path, query);
    case AccountPlatform.netease:
      return _neteaseCoverUrl(host, path, query);
    case AccountPlatform.spotify:
      if (scheme != 'https' || query != null) return null;
      if (host == 'i.scdn.co' && _spotifyImagePath.hasMatch(path)) {
        return Uri.https(host, path);
      }
      if (host == 'mosaic.scdn.co') {
        final mosaic = _spotifyMosaicPath.firstMatch(path);
        if (mosaic != null) {
          return Uri.https(host, '/$cloudCoverThumbnailSize/${mosaic[1]}');
        }
      }
      return null;
    case AccountPlatform.apple:
      if (scheme != 'https' || query != null || !_appleHosts.contains(host)) {
        return null;
      }
      final artwork = _applePath.firstMatch(path);
      if (artwork == null ||
          int.parse(artwork[1]!) > cloudCoverThumbnailSize ||
          int.parse(artwork[2]!) > cloudCoverThumbnailSize) {
        return null;
      }
      return Uri.https(host, path);
  }
}

Uri? _qqCoverUrl(
  String host,
  String path,
  String? query, {
  int size = cloudCoverThumbnailSize,
}) {
  if (host == 'qpic.y.qq.com' && (query == null || query == 'n=1')) {
    final playlist = _qqPlaylistPath.firstMatch(path);
    if (playlist != null) {
      return Uri.https(host, '/music_cover/${playlist[1]}/$size');
    }
  }
  if ((host == 'y.gtimg.cn' || host == 'y.qq.com') &&
      (query == null || query == 'max_age=2592000')) {
    final album = _qqAlbumPath.firstMatch(path);
    if (album != null) {
      return Uri.https(
        'y.gtimg.cn',
        '/music/photo_new/T002R${size}x${size}M000${album[2]}.jpg',
      );
    }
    final artist = _qqArtistPath.firstMatch(path);
    if (artist != null) {
      return Uri.https(
        'y.gtimg.cn',
        '/music/photo_new/T001R${size}x${size}M000${artist[2]}${artist[3] ?? ""}.jpg',
      );
    }
  }
  return null;
}

Uri? _neteaseCoverUrl(String host, String path, String? query) {
  // Keep accepting the older p1/p2 addresses while requiring the provider's
  // full image key for additional hosts and resize parameters.
  final legacyHost = host == 'p1.music.126.net' || host == 'p2.music.126.net';
  if (legacyHost &&
      (query == null || query == _neteaseThumbnailQuery) &&
      _neteaseLegacyPath.hasMatch(path)) {
    return Uri.https(host, path);
  }
  final knownPath =
      _isNeteaseImagePath(host, path) ||
      ((host == 'p5.music.126.net' || host == 'p6.music.126.net') &&
          _neteaseObjectPath.hasMatch(path));
  if (!knownPath) return null;
  if (query != null) {
    final resize = _neteaseSize.firstMatch(query);
    if (resize == null || int.parse(resize[1]!) > cloudCoverMaxDimension) {
      return null;
    }
  }
  return Uri.https(host, path);
}

bool _isNeteaseImagePath(String host, String path) =>
    _neteaseImageHosts.contains(host) && _neteaseImagePath.hasMatch(path);

/// Whether a validated request uses the NetEase CDN that mislabels PNGs.
bool neteaseThumbnailMayBeMislabeledPng(Uri thumbnail) =>
    _isNeteaseImagePath(thumbnail.host, thumbnail.path);

/// Returns a bounded anonymous image request for a supported cover URL.
/// A smaller request is available only where the CDN honors the smaller size.
Uri? cloudCoverRequestUrl(
  AccountPlatform platform,
  Uri url, {
  bool smaller = false,
  bool highResolution = false,
}) {
  final cover = cloudCoverUrl(platform, url);
  if (cover == null) return null;
  if (highResolution && !smaller) {
    const size = cloudCoverHighResolutionSize;
    return switch (platform) {
      AccountPlatform.kugou when cover.host == 'm.kugou.com' => cover,
      AccountPlatform.kugou => cover.replace(
        path: cover.path.replaceFirst(
          RegExp(r'^/stdmusic/[0-9]+/'),
          '/stdmusic/800/',
        ),
      ),
      AccountPlatform.soda => cover,
      AccountPlatform.qq => _qqCoverUrl(
        cover.host,
        cover.path,
        null,
        size: size,
      ),
      AccountPlatform.netease => cover.replace(query: 'param=${size}y$size'),
      AccountPlatform.apple => cover.replace(
        path:
            '${cover.path.substring(0, cover.path.lastIndexOf('/') + 1)}'
            '${size}x$size${_appleSizeSuffix(cover.path)}',
      ),
      AccountPlatform.spotify when cover.host == 'mosaic.scdn.co' =>
        cover.replace(path: cover.path.replaceFirst('/300/', '/640/')),
      _ => null,
    };
  }
  if (!smaller) {
    return platform == AccountPlatform.netease
        ? cover.replace(query: _neteaseThumbnailQuery)
        : cover;
  }

  const size = _smallThumbnailSize;
  return switch (platform) {
    AccountPlatform.qq => _qqCoverUrl(cover.host, cover.path, null, size: size),
    // The object CDN can ignore the resize parameter entirely.
    AccountPlatform.netease when _isNeteaseImagePath(cover.host, cover.path) =>
      cover.replace(query: 'param=${size}y$size'),
    _ => null,
  };
}

String _appleSizeSuffix(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  return name.replaceFirst(RegExp(r'^[0-9]+x[0-9]+'), '');
}
