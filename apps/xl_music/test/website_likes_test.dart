import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/website.dart';

void main() {
  const track = 'https://y.qq.com/n/ryqq_v2/songDetail/favorite';

  Map<String, Object?> response({
    String state = 'signedIn',
    List<Object?> tracks = const [],
  }) => {
    'state': state,
    'name': '',
    'message': '官网会话状态',
    'playlists': const [],
    'tracks': tracks,
  };

  test('reads the native favorites flag on a signed-in snapshot', () {
    final data = response(
      tracks: [
        {'id': track, 'name': '曲目', 'subtitle': '艺人'},
      ],
    )..['showsFavorites'] = true;

    final snapshot = readWebsiteSnapshot(AccountPlatform.qq, data);

    expect(snapshot.showsFavorites, isTrue);
    expect(snapshot.tracks.single.sourceUrl, Uri.parse(track));
  });

  test('defaults to false for absent flags and values other than true', () {
    final data = response();
    expect(
      readWebsiteSnapshot(AccountPlatform.qq, data).showsFavorites,
      isFalse,
    );

    for (final value in [false, null, 'true', 1]) {
      data['showsFavorites'] = value;
      expect(
        readWebsiteSnapshot(AccountPlatform.qq, data).showsFavorites,
        isFalse,
      );
    }
  });

  test('discards the favorites flag outside signed-in snapshots', () {
    for (final state in ['signedOut', 'unknown', 'loading']) {
      final data = response(state: state)..['showsFavorites'] = true;
      expect(
        readWebsiteSnapshot(AccountPlatform.qq, data).showsFavorites,
        isFalse,
      );
    }
  });
}
