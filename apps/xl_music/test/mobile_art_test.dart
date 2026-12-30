import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts.dart' show AccountPlatform;
import 'package:xl_music/src/cloud_collection_art.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/mobile/neon_tokens.dart';
import 'package:xl_music/src/mobile/track_art_android.dart';
import 'package:xl_music/src/track_art.dart';

void main() {
  testWidgets(
    'mobile artwork follows a track across sizes, not its album or path',
    (t) async {
      Future<CustomPainter> draw(
        String title,
        String path,
        double size,
        Brightness mode,
      ) async {
        await t.pumpWidget(
          MaterialApp(
            theme: neonMobileTheme(mode),
            home: Center(
              child: TrackArt(
                track: LibraryTrack(
                  path: path,
                  title: title,
                  album: 'Scales',
                  artist: 'Sample',
                  durationMs: 4000,
                ),
                size: size,
                borderRadius: BorderRadius.circular(8),
                loader: (_) async => null,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final art = find.byType(AndroidTrackPlaceholderArt);
        expect(t.getSize(art), Size.square(size));
        return t
            .widget<CustomPaint>(
              find.descendant(of: art, matching: find.byType(CustomPaint)),
            )
            .painter!;
      }

      final small = await draw(
        'Index Sweep 067',
        '/original',
        40,
        Brightness.light,
      );
      final large = await draw(
        '  index sweep 067 ',
        '/copied',
        300,
        Brightness.light,
      );
      final other = await draw(
        'Index Sweep 066',
        '/other',
        40,
        Brightness.light,
      );
      final night = await draw(
        'Index Sweep 067',
        '/original',
        40,
        Brightness.dark,
      );
      expect(large.shouldRepaint(small), isFalse);
      expect(other.shouldRepaint(small), isTrue);
      expect(night.shouldRepaint(small), isTrue);
    },
  );

  testWidgets(
    'mobile and desktop keep separate offline artwork, with no requests',
    (t) async {
      for (final mobile in [true, false]) {
        await t.pumpWidget(
          MaterialApp(
            theme: mobile ? neonMobileTheme(Brightness.light) : musicTheme(),
            home: Row(
              children: [
                TrackArt(
                  track: const LibraryTrack(
                    path: '/local',
                    title: 'Sample',
                    album: 'Day',
                    artist: 'One',
                    durationMs: 12000,
                  ),
                  loader: (_) async => null,
                ),
                CloudPlaylistArt(
                  seed: 22,
                  platform: AccountPlatform.netease,
                  loadOriginal: false,
                  coverUrl: Uri.parse('https://example.invalid/unused'),
                  loader: (_, _, _) =>
                      fail('offline fallback must not send requests'),
                ),
              ],
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(
          find.byType(AndroidTrackPlaceholderArt),
          mobile ? findsNWidgets(2) : findsNothing,
        );
        expect(
          find.byType(RecordArt),
          mobile ? findsNothing : findsNWidgets(2),
        );
      }
    },
  );
}
