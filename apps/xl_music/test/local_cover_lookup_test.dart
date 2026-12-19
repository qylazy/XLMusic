import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/local_cover_lookup.dart';

void main() {
  const track = LibraryTrack(
    path: '/library/demo.flac',
    title: 'Evening',
    artist: 'The Quartet',
    album: 'Late Sessions',
    durationMs: 180000,
  );

  test('catalog covers require the same artist and edition', () {
    expect(
      matchesLocalCover(
        track,
        const AccountItem(
          '1',
          'Evening',
          'The Quartet',
          album: 'Late Sessions',
          durationMs: 180200,
        ),
      ),
      isTrue,
    );
    for (final other in const [
      AccountItem('2', 'Evening', 'Another Artist', album: 'Late Sessions'),
      AccountItem('3', 'Evening (Live)', 'The Quartet', album: 'Late Sessions'),
      AccountItem(
        '4',
        'Evening',
        'The Quartet',
        album: 'Live',
        durationMs: 180000,
      ),
      AccountItem(
        '5',
        'Evening',
        'The Quartet',
        album: 'Late Sessions',
        durationMs: 170000,
      ),
      AccountItem('6', 'Evening', 'The Quartet'),
    ]) {
      expect(matchesLocalCover(track, other), isFalse, reason: other.id);
    }
    expect(
      matchesLocalCover(
        track,
        const AccountItem('7', 'Evening', 'The Quartet', durationMs: 181000),
      ),
      isTrue,
    );
  });
}
