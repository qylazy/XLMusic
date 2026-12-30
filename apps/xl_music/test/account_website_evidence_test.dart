import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/website.dart';

void main() {
  test('QQ personal page accepts the verified owner outside page evidence', () {
    final key = 'u:${'a' * 64}';
    final raw = {
      'xlWebsiteEvidence': jsonEncode({
        'signedIn': true,
        'library': true,
        'historyAccountKey': key,
      }),
    };
    AccountWebSnapshot readKey(String? verified) => readWebsiteSnapshot(
      AccountPlatform.qq,
      {...raw, 'verifiedAccountKey': ?verified},
    );
    expect(readKey(null).historyAccountKey, isNull);
    expect(readKey('invalid').historyAccountKey, isNull);
    expect(readKey(key).historyAccountKey, key);
  });

  test('QQ desktop daily rows go through the same validation as on Mac', () {
    Object body({
      int next = 51,
      String cover = 'https://y.gtimg.cn/test.png',
    }) => {
      'xlQqPage': jsonEncode({
        'items': [
          {
            'id': 'https://y.qq.com/n/ryqq_v2/songDetail/test001',
            'name': 'Test',
            'subtitle': 'Artist',
            'durationMs': '30200',
            'coverUrl': cover,
          },
        ],
        'nextOffset': next,
      }),
    };
    final page = readQqLibraryPage(body(), 'daily', 50, 50);
    expect(page.items.single.coverUrl?.host, 'y.gtimg.cn');
    expect(page.items.single.durationMs, 30200);
    expect(page.personalized, isTrue);
    expect(page.nextOffset, 51);
    final invalid = body(cover: 'https://example.org/invalid');
    expect(
      readQqLibraryPage(invalid, 'daily', 50, 50).items.single.coverUrl,
      isNull,
    );
    for (final bad in [
      body(next: 50),
      {'xlQqPage': '{'},
      {'xlQqPage': 'x' * 512001},
    ]) {
      expect(
        () => readQqLibraryPage(bad, 'daily', 50, 50),
        throwsA(same(invalidWebsiteResponse)),
      );
    }
  });

  test('QQ playback only accepts bounded official single-track grants', () {
    const url = 'https://dl.stream.qqmusic.qq.com/M500test.mp3';
    const ok = '$url?vkey=sample&uin=&platform=web';
    expect(verifiedQqWebsiteUri(ok).toString(), ok);
    for (final invalid in [
      ok.replaceFirst('https:', 'http:'),
      ok.replaceFirst('dl.', 'example.'),
      ok.replaceFirst('M500', '../M500'),
      '$url?vkey=',
      '$url?uin=fixture',
      '$ok&vkey=test',
      '$ok&next=invalid',
      '$ok#hidden',
      '$ok\n',
      '$url?vkey=${'x' * 4096}',
    ]) {
      expect(verifiedQqWebsiteUri(invalid), isNull);
    }
  });

  Map<String, Object?> row(String url) => {
    'href': url,
    'name': 'Sample',
    'subtitle': '测试',
  };
  AccountWebSnapshot read(
    AccountPlatform provider,
    Map<String, Object?> evidence, {
    String? page,
  }) => readWebsiteSnapshot(provider, {
    'xlWebsiteEvidence': jsonEncode({'signedIn': true, ...evidence}),
    'selectedPlaylist': page,
  });

  test(
    'desktop page evidence is limited to visible canonical library entries',
    () {
      for (final (platform, list, canonicalList, song, canonicalSong) in [
        (
          AccountPlatform.netease,
          'https://music.163.com/my/m/playlist?id=3',
          'https://music.163.com/#/playlist?id=3',
          'https://music.163.com/song?id=4',
          'https://music.163.com/#/song?id=4',
        ),
        (
          AccountPlatform.apple,
          'https://music.apple.com/us/playlist/hello/pl.abc/',
          'https://music.apple.com/us/playlist/pl.abc',
          'https://music.apple.com/us/album/sample/7?i=4',
          'https://music.apple.com/us/song/4',
        ),
        (
          AccountPlatform.qq,
          'https://y.qq.com/n/yqq/playlist/3.html',
          'https://y.qq.com/n/ryqq_v2/playlist/3',
          'https://y.qq.com/n/ryqq/songDetail/abc/',
          'https://y.qq.com/n/ryqq_v2/songDetail/abc',
        ),
        (
          AccountPlatform.kugou,
          'https://kugou.com/songlist/gcid_abc',
          'https://www.kugou.com/songlist/gcid_abc/',
          'https://kugou.com/mixsong/abc.html',
          'https://www.kugou.com/mixsong/abc.html',
        ),
      ]) {
        final data = <String, Object?>{
          'name': 'person@example.invalid',
          'library': true,
          'showsFavorites': true,
          'playlists': [row(list), row(canonicalList), row(song)],
          'libraryTracks': [
            row(song),
            row(song),
            row('$song&token=ignored'),
            row(song.replaceFirst('https://', 'https://bad@')),
            row('file:///user/music.mp3'),
            row(list),
          ],
          'historyAccountKey': 'private',
        };
        final valid = read(platform, data);
        expect(valid.state, 'signedIn');
        expect(valid.name, isEmpty);
        expect(valid.showsFavorites, isTrue);
        expect(valid.historyAccountKey, isNull);
        expect(valid.playlists.single.id, canonicalList);
        expect(valid.tracks.single.id, canonicalSong);
        final stale = read(platform, {...data, 'signedOut': true});
        expect(stale.state, 'unknown');
        expect(stale.tracks, isEmpty);
        expect(stale.playlists, isEmpty);
        final playlist = {
          ...data,
          'library': false,
          'playlistPage': list,
          'playlistTracks': [row(song)],
        };
        expect(read(platform, playlist, page: 'another').tracks, isEmpty);
        expect(
          read(platform, playlist, page: canonicalList).tracks.single.id,
          canonicalSong,
        );
      }
    },
  );

  test(
    'desktop website reader rejects malformed, oversized or unrelated data',
    () {
      for (final value in ['{', '[]', jsonEncode('x' * 512000)]) {
        expect(
          () => readWebsiteSnapshot(AccountPlatform.apple, {
            'xlWebsiteEvidence': value,
          }),
          throwsA(same(invalidWebsiteResponse)),
        );
      }
      expect(
        () => read(AccountPlatform.apple, {
          'library': true,
          'playlists': List.filled(101, {}),
        }),
        throwsA(same(invalidWebsiteResponse)),
      );
      expect(read(AccountPlatform.qq, {'loading': true}).state, 'loading');
      expect(
        read(AccountPlatform.qq, {'signedIn': false, 'signedOut': true}).state,
        'signedOut',
      );
    },
  );
}
