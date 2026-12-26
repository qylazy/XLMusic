import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/website.dart';

void main() {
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
