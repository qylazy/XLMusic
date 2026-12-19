import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/cloud_cover_url.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/spotify.dart';

const _albumMid = '004cub0316PRb9';
const _qqAlbum =
    'https://y.gtimg.cn/music/photo_new/T002R300x300M000$_albumMid.jpg';
const _neteaseImage = '/0bk3Iqe2OZGBH2Iuyx7RzA==/109951170045577565.jpg';
const _neteaseObject =
    '/obj/wo7DlsKTwrbDjjjDjsOk/13747413739/d3a8/204a/c1af/'
    'c5077a5339b647883ca9eea0833a67d8.jpg';
const _applePath =
    '/image/thumb/Music211/v4/a0/fc/89/a0fc891e-df66-64e1-31ec-cda7b746e295/'
    '602772345213.jpg/300x300bb.jpg';

final _small = 'https://i.scdn.co/image/${'1' * 40}';
final _medium = 'https://i.scdn.co/image/${'2' * 40}';
final _large = 'https://i.scdn.co/image/${'3' * 40}';
final _mosaic = 'https://mosaic.scdn.co/300/${'4' * 160}';

void main() {
  test('QQ album and website playlist artwork normalize to HTTPS 300', () {
    const platform = AccountPlatform.qq;
    expect(cloudCoverUrl(platform, _qqAlbum), Uri.parse(_qqAlbum));
    for (final size in [90, 150, 300, 500, 800]) {
      expect(
        cloudCoverUrl(
          platform,
          'http://y.qq.com/music/photo_new/T002R${size}x${size}M000'
          '$_albumMid.jpg?max_age=2592000',
        ),
        Uri.parse(_qqAlbum),
      );
    }
    expect(
      cloudCoverUrl(
        platform,
        'http://qpic.y.qq.com/music_cover/Featured_01/600?n=1',
      ),
      Uri.parse('https://qpic.y.qq.com/music_cover/Featured_01/300'),
    );
  });

  test(
    'QQ catalog portrait sizes normalize without losing the image version',
    () {
      const artist =
          'y.gtimg.cn/music/photo_new/T001R150x150M0000025NhlN2yWrP4_11.jpg';
      expect(
        cloudCoverUrl(AccountPlatform.qq, 'http://$artist'),
        Uri.parse('https://${artist.replaceFirst('150x150', '300x300')}'),
      );
    },
  );

  test('NetEase known image and object hosts request a 300px thumbnail', () {
    const platform = AccountPlatform.netease;
    for (final (host, path) in [
      ('p1.music.126.net', _neteaseImage),
      ('p2.music.126.net', _neteaseImage),
      ('p3.music.126.net', _neteaseImage),
      ('p4.music.126.net', _neteaseImage),
      ('p5.music.126.net', _neteaseObject),
      ('p6.music.126.net', _neteaseObject),
    ]) {
      final input = Uri.parse('http://$host$path?param=140y140');
      final normalized = Uri.parse('https://$host$path');
      expect(cloudCoverUrl(platform, input), normalized);
      expect(
        cloudCoverRequestUrl(platform, normalized),
        normalized.replace(query: 'param=300y300'),
      );
      expect(
        cloudCoverRequestUrl(platform, normalized, smaller: true),
        path == _neteaseImage
            ? normalized.replace(query: 'param=150y150')
            : null,
      );
    }
  });

  test(
    'Apple Music accepts bounded artwork URLs from the existing channel',
    () {
      const platform = AccountPlatform.apple;
      final artwork = Uri.parse('https://is1-ssl.mzstatic.com$_applePath');
      expect(cloudCoverUrl(platform, artwork.toString()), artwork);
      expect(cloudCoverRequestUrl(platform, artwork), artwork);
    },
  );

  test('the expanded allowlist still rejects forged and oversized URLs', () {
    final untrusted = [
      (
        AccountPlatform.qq,
        _qqAlbum.replaceFirst('y.gtimg.cn', 'y.gtimg.cn.test'),
      ),
      (AccountPlatform.qq, _qqAlbum.replaceFirst(_albumMid, 'abc')),
      (AccountPlatform.qq, _qqAlbum.replaceFirst('300x300', '300x500')),
      (
        AccountPlatform.qq,
        _qqAlbum
            .replaceFirst('T002', 'T001')
            .replaceFirst('.jpg', '_invalid.jpg'),
      ),
      (AccountPlatform.qq, '$_qqAlbum?max_age=2592000&token=private'),
      (AccountPlatform.netease, 'https://p3.music.126.net/abc/123.jpg'),
      (
        AccountPlatform.netease,
        'https://p1.music.126.net/abc/123.jpg?param=600y600',
      ),
      (
        AccountPlatform.netease,
        'https://p4.music.126.net$_neteaseImage?param=999y999',
      ),
      (
        AccountPlatform.netease,
        'https://p4.music.126.net$_neteaseImage?param=200y300',
      ),
      (AccountPlatform.netease, 'https://p7.music.126.net$_neteaseObject'),
      (
        AccountPlatform.netease,
        'https://p6.music.126.net$_neteaseObject?token=private',
      ),
      (AccountPlatform.spotify, '$_medium?token=private'),
      (AccountPlatform.spotify, '$_medium#fragment'),
      (AccountPlatform.spotify, _medium.replaceFirst('https:', 'http:')),
      (
        AccountPlatform.spotify,
        _medium.replaceFirst('i.scdn.co', 'i.scdn.co:8443'),
      ),
      (
        AccountPlatform.spotify,
        _medium.replaceFirst('i.scdn.co', 'pl.scdn.co'),
      ),
      (AccountPlatform.spotify, _mosaic.replaceFirst('/300/', '/301/')),
      (AccountPlatform.spotify, 'https://i.scdn.co/image/${'a' * 39}%61'),
      (AccountPlatform.apple, 'https://user@is1-ssl.mzstatic.com$_applePath'),
      (AccountPlatform.apple, 'https://is1-ssl.mzstatic.com.test$_applePath'),
      (
        AccountPlatform.apple,
        'https://is1-ssl.mzstatic.com$_applePath?token=private',
      ),
      (
        AccountPlatform.apple,
        'https://is1-ssl.mzstatic.com${_applePath.replaceFirst('300x300', '800x800')}',
      ),
      (
        AccountPlatform.apple,
        'https://is1-ssl.mzstatic.com/image/thumb/other/300x300bb.jpg',
      ),
      (AccountPlatform.apple, _medium),
      (AccountPlatform.kugou, _qqAlbum),
      (AccountPlatform.soda, _medium),
    ];
    for (final (platform, url) in untrusted) {
      expect(cloudCoverUrl(platform, url), isNull, reason: url);
      expect(
        cloudCoverRequestUrl(platform, Uri.parse(url), smaller: true),
        isNull,
        reason: url,
      );
    }
  });

  test('Spotify playlist rows prefer 300px and retain safe fallbacks', () {
    final page = _page([
      {
        'id': 'OwnPlaylist',
        'name': 'My playlist',
        'images': [
          _image(_large, 640),
          _image(_small, 64),
          _image('https://other.invalid/cover.jpg', 300),
          _image(_medium, 300),
        ],
      },
      {
        'id': 'Uploaded',
        'name': 'My custom cover',
        'images': [_image(_medium, null), _image(_mosaic, 300)],
      },
      {
        'id': 'Collage',
        'name': 'Generated cover',
        'images': [_image(_mosaic.replaceFirst('/300/', '/640/'), 640)],
      },
      {
        'id': 'Unknown',
        'name': 'No supported cover',
        'images': [null, _image(_large, 640), _image('$_medium?token=x', 300)],
      },
    ], tracks: false);

    expect(page.items.map((item) => item.coverUrl), [
      Uri.parse(_medium),
      Uri.parse(_medium),
      Uri.parse(_mosaic),
      null,
    ]);
    expect(
      page.items.first.sourceUrl,
      Uri.https('open.spotify.com', '/playlist/OwnPlaylist'),
    );
    expect(page.nextOffset, 25);
  });

  test('Spotify liked songs and playlist details use their album images', () {
    final page = _page([
      {
        'track': _track('LikedSong', [
          _image(_small, 64),
          _image(_medium, 300),
        ]),
      },
      {
        'item': _track('PlaylistSong', [
          _image(_large, 640),
          _image(_small, 64),
        ]),
      },
      {'item': _track('NoArtwork', false)},
      {
        'item': _track('Local', [_image(_medium, 300)]),
        'is_local': true,
      },
    ], tracks: true);

    expect(page.items.map((item) => item.id), [
      'LikedSong',
      'PlaylistSong',
      'NoArtwork',
    ]);
    expect(page.items.map((item) => item.coverUrl), [
      Uri.parse(_medium),
      Uri.parse(_small),
      null,
    ]);
    expect(
      page.items.first.sourceUrl,
      Uri.https('open.spotify.com', '/track/LikedSong'),
    );
  });
}

Map<String, Object?> _image(String url, int? size) => {
  'url': url,
  'width': size,
  'height': size,
};

Map<String, Object?> _track(String id, Object images) => {
  'id': id,
  'name': id,
  'type': 'track',
  'album': {'images': images},
};

AccountPage _page(List<Object?> rows, {required bool tracks}) => spotifyPage(
  SpotifyResponse(
    200,
    body: jsonEncode({
      'items': rows,
      'limit': 5,
      'next': 'https://unused.invalid',
    }),
  ),
  20,
  10,
  tracks: tracks,
);
