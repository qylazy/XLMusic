import 'dart:io';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/main.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/player_preferences.dart';
import 'package:xl_music/src/sources.dart';

import 'cloud_ui_output.dart';

class _EmptyLibrary extends Fake implements Library {
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => const [];
}

void main() {
  for (final compact in [false, true]) {
    testWidgets('smart transitions follow settings, compact = $compact', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = compact
          ? const Size(320, 640)
          : const Size(1700, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      if (compact) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await appLanguage.select(AppLanguage.english);
        addTearDown(() => appLanguage.select(AppLanguage.chinese));
      }

      final root = Directory.systemTemp.createTempSync('xl-settings-screen-');
      addTearDown(() => root.deleteSync(recursive: true));
      final deck = PlaybackDeck(OfflineCloudOutput());
      addTearDown(deck.dispose);
      final preferences = PlayerPreferences(startPage: StartPage.library);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            servicesProvider.overrideWith(
              (_) async => (
                library: _EmptyLibrary(),
                deck: deck,
                sources: SourceStore(root),
              ),
            ),
          ],
          child: MusicApp(preferences: preferences),
        ),
      );
      await tester.pumpAndSettle();
      if (compact) {
        expect(find.text('Add your music'), findsOneWidget);
        expect(find.text('Add music'), findsWidgets);
      } else {
        await appLanguage.select(AppLanguage.english);
        addTearDown(() => appLanguage.select(AppLanguage.chinese));
        await tester.pumpAndSettle();
        expect(find.text('Add your music'), findsOneWidget);
        for (final (page, title) in [
          ('favorites', 'No favorites yet'),
          ('history', 'Recently played'),
          ('plugins', 'Plugins'),
        ]) {
          await tester.tap(find.byKey(ValueKey('nav-$page')));
          await tester.pumpAndSettle();
          expect(find.text(title), findsWidgets);
        }
        await appLanguage.select(AppLanguage.chinese);
        await tester.pumpAndSettle();
        expect(find.text('插件中心'), findsWidgets);
      }
      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await tester.pumpAndSettle();
      // The scroll viewport must not cut off shadows at the card margins.
      final settings = find.byKey(const PageStorageKey('settings-main-scroll'));
      expect(tester.widget<ListView>(settings).clipBehavior, Clip.none);
      final clip = tester.widget<ClipRect>(
        find.ancestor(of: settings, matching: find.byType(ClipRect)).first,
      );
      final size = tester.getSize(settings);
      final bounds = clip.clipper!.getClip(size);
      expect(bounds.left, lessThan(0));
      expect(bounds.right, greaterThan(size.width));
      expect(bounds.top, 0);
      expect(bounds.bottom, size.height);
      if (!compact) {
        final rect = tester.getRect(settings);
        final cards = tester.getRect(
          find.byKey(const ValueKey('settings-card-columns')),
        );
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(of: settings, matching: find.byType(Scrollable))
                  .first,
            )
            .position;
        expect(rect.left, lessThan(cards.left - 100));
        expect(rect.right, greaterThan(cards.right + 100));
        for (final x in [rect.left + 8, rect.right - 8]) {
          final before = position.pixels;
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: Offset(x, rect.center.dy),
              scrollDelta: const Offset(0, 100),
            ),
          );
          await tester.pumpAndSettle();
          expect(position.pixels, greaterThan(before));
        }
        position.jumpTo(0);
        await tester.pumpAndSettle();
      }
      final skip = find.byKey(const ValueKey('settings-skip-on-failure'));
      await tester.ensureVisible(skip);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(skip).value, isFalse);
      await tester.tap(skip);
      await tester.pumpAndSettle();
      expect(deck.skipOnFailure, isTrue);
      final toggle = find.byKey(const ValueKey('settings-smart-transition'));
      final length = find.byKey(const ValueKey('settings-transition-6'));
      final below = find.byKey(const ValueKey('settings-track-notification'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(find.text(compact ? 'Smart transition' : '智能过渡'), findsOneWidget);
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(length, findsNothing);
      final initial = tester.getTopLeft(below).dy;
      await tester.tap(toggle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final middle = tester.getTopLeft(below).dy;
      await tester.pumpAndSettle();
      final end = tester.getTopLeft(below).dy;
      if (compact) {
        expect(middle, end);
      } else {
        expect(middle, inExclusiveRange(initial, end));
      }
      expect(deck.smartTransition, isTrue);
      expect(deck.transitionSeconds, 4);
      await tester.ensureVisible(length);
      await tester.pumpAndSettle();
      await tester.tap(length);
      await tester.pumpAndSettle();
      expect(preferences.transitionSeconds, 6);
      expect(deck.transitionSeconds, 6);
      expect(deck.fadePlayback, isFalse);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(deck.smartTransition, isFalse);
      expect(length, findsNothing);
      expect(deck.transitionSeconds, 6);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
