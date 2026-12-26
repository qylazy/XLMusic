import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/collection_page.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/motion.dart';
import 'package:xl_music/src/music_row_ui.dart';
import 'package:xl_music/src/playback_popover.dart';

Widget _screen(Widget body, {bool reduced = false}) => MaterialApp(
  theme: musicTheme(),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(
        size: const Size(800, 600),
        disableAnimations: reduced,
      ),
      child: body,
    ),
  ),
);

void main() {
  testWidgets(
    'desktop row actions preserve keyboard activation, label and hit target',
    (tester) async {
      var row = 0, action = 0;
      await tester.pumpWidget(
        _screen(
          Center(
            child: MusicRowSurface(
              onTap: () => row++,
              builder: (_, _) => SizedBox.square(
                dimension: 36,
                child: MusicRowAction(
                  tooltip: 'Remove this song',
                  onPressed: () => action++,
                  icon: const Icon(Icons.close),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byTooltip('Remove this song');
      expect(tester.getSize(button), const Size.square(36));
      expect(tester.getSemantics(button).tooltip, 'Remove this song');
      await tester.tapAt(tester.getTopLeft(button) + const Offset(3, 3));
      expect(action, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(action, 3);
      expect(row, 0);
    },
  );

  testWidgets(
    'scrolling never starts a delayed reveal beyond the first few rows',
    (tester) async {
      await tester.pumpWidget(
        _screen(const StaggeredEntrance(index: 24, child: Text('No delay'))),
      );
      expect(
        find.descendant(
          of: find.byType(StaggeredEntrance),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets('macOS keeps dark pages black and light pages tinted', (
    tester,
  ) async {
    for (final brightness in [Brightness.dark, Brightness.light]) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(brightness),
          theme: musicTheme(brightness),
          home: Builder(
            builder: (context) {
              expect(
                AmbientAura.showPageBackground(context),
                brightness == Brightness.light,
              );
              if (brightness == Brightness.dark) {
                expect(
                  Theme.of(context).scaffoldBackgroundColor,
                  const Color(0xff000000),
                );
              }
              return const SizedBox();
            },
          ),
        ),
      );
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final reduced in [false, true]) {
    testWidgets(
      'rapid navigation keeps only the new pane interactive, reduced=$reduced',
      (tester) async {
        final taps = <String>[];
        Future<void> select(String name) => tester.pumpWidget(
          _screen(
            PageFadeSlide(
              child: GestureDetector(
                key: ValueKey(name),
                behavior: HitTestBehavior.opaque,
                onTap: () => taps.add(name),
                child: Center(child: Text(name)),
              ),
            ),
            reduced: reduced,
          ),
        );
        await select('one');
        await select('two');
        await tester.pump(const Duration(milliseconds: 48));
        await select('three');
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.text('one'), findsNothing);
        expect(find.text('two'), reduced ? findsNothing : findsOneWidget);
        expect(find.text('two').hitTestable(), findsNothing);
        expect(find.text('three').hitTestable(), findsOneWidget);
        await tester.tap(find.text('three'));
        await tester.pumpAndSettle();
        expect(taps, ['three']);
        expect(find.text('two'), findsNothing);
      },
    );
  }

  testWidgets(
    'edge menu flips towards free space and can reverse without a jump',
    (tester) async {
      await tester.pumpWidget(
        _screen(
          Align(
            alignment: Alignment.topRight,
            child: PlaybackPopover(
              label: 'Options',
              icon: Icons.more_horiz_rounded,
              width: 180,
              openOnHover: false,
              builder: (context, dismiss) =>
                  const SizedBox(height: 72, child: Text('Menu')),
            ),
          ),
        ),
      );
      final trigger = find.byType(PlaybackPopover);
      final menu = find.text('Menu');
      Future<void> toggle() async {
        await tester.tap(trigger);
        await tester.pump();
      }

      await toggle();
      await tester.pump(const Duration(milliseconds: 64));
      final scale = find.ancestor(
        of: menu,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Transform &&
              widget.alignment is Alignment &&
              (widget.alignment! as Alignment).x > .6,
        ),
      );
      expect(scale, findsOneWidget);
      expect((tester.widget<Transform>(scale).alignment! as Alignment).y, -1);
      expect(
        tester.getTopLeft(menu).dy,
        greaterThan(tester.getBottomLeft(trigger).dy),
      );
      expect(tester.getTopRight(menu).dx, lessThan(800));
      final opened = tester.getRect(menu);
      await toggle();
      await tester.pump(const Duration(milliseconds: 32));
      final reversing = tester.getRect(menu);
      expect(reversing.width, lessThan(opened.width));
      await toggle();
      expect(tester.getRect(menu), reversing);
      await tester.pumpAndSettle();
      expect(tester.getRect(menu).width, closeTo(180, 0.01));
      await toggle();
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
    },
  );

  testWidgets(
    'all wide list actions keep title, album and clock under their headers',
    (tester) async {
      final position = ValueNotifier(Duration.zero);
      addTearDown(position.dispose);
      final track = LibraryTrack(
        title: 'Track',
        artist: 'Artist',
        album: 'Album',
        durationMs: 183000,
        path: '/fixtures/demo.flac',
      );
      for (final (reorderable, removable) in [
        (false, false),
        (false, true),
        (true, true),
      ]) {
        await tester.pumpWidget(
          _screen(
            Column(
              children: [
                TrackTableColumns(
                  reorderable: reorderable,
                  removable: removable,
                ),
                for (final active in [true, false])
                  CollectionTrackRow(
                    index: active ? 0 : 1,
                    track: track,
                    wide: true,
                    active: active,
                    playing: active,
                    position: position,
                    favorite: false,
                    onTap: () {},
                    onToggleFavorite: active ? () {} : null,
                    onTogglePlayback: () {},
                    onPlayNext: active ? null : () {},
                    onAddToPlaylist: active ? () {} : null,
                    onRemove: removable ? () {} : null,
                    removeTooltip: removable ? 'Remove' : null,
                    dragIndex: reorderable ? (active ? 0 : 1) : null,
                    artwork: (side) => SizedBox.square(dimension: side),
                  ),
              ],
            ),
          ),
        );
        for (final (heading, value) in [
          ('标题', 'Track'),
          ('专辑', 'Album'),
          ('时长', '3:03'),
        ]) {
          double x(Finder finder) => heading == '时长'
              ? tester.getTopRight(finder).dx
              : tester.getTopLeft(finder).dx;
          expect(find.text(value), findsNWidgets(2));
          for (final row in [find.text(value).first, find.text(value).last]) {
            expect(
              x(row),
              closeTo(x(find.text(heading)), 0.01),
              reason: heading,
            );
          }
        }
      }
    },
  );
}
