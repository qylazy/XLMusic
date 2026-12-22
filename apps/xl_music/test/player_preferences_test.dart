import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/player_preferences.dart';

void main() {
  test(
    'player preferences and custom shortcuts survive closing the app',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-settings-');
      addTearDown(() => root.delete(recursive: true));
      final settings = PlayerPreferences();
      addTearDown(settings.dispose);
      await settings.restore(root);
      expect(settings.accent, ThemeAccent.sky);
      expect(settings.startPage, StartPage.playlists);
      expect(settings.autoPlay, false);
      expect(settings.skipOnFailure, false);
      expect(settings.smartTransition, isFalse);
      expect(settings.transitionSeconds, 4);
      expect(settings.globalShortcut(PlayerCommand.next), isNull);

      final shortcut = ShortcutBinding(
        LogicalKeyboardKey.keyG.keyId,
        PhysicalKeyboardKey.keyG.usbHidUsage,
        6,
        'G',
      );
      await Future.wait([
        settings.update(
          accent: ThemeAccent.sage,
          startPage: StartPage.favorites,
        ),
        settings.update(
          background: true,
          autoPlay: true,
          skipOnFailure: true,
          fade: true,
          smartTransition: true,
          transitionSeconds: 6,
          notification: true,
        ),
        settings.setShortcut(PlayerCommand.next, shortcut, global: true),
        settings.setShortcut(PlayerCommand.search, null, global: false),
      ]);
      final restored = PlayerPreferences();
      addTearDown(restored.dispose);
      await restored.restore(root);
      expect(restored.skipOnFailure, isTrue);
      expect(restored.accent, ThemeAccent.sage);
      expect(restored.startPage, StartPage.favorites);
      expect(restored.transitionSeconds, 6);
      expect([
        restored.background,
        restored.autoPlay,
        restored.fade,
        restored.smartTransition,
        restored.notification,
      ], everyElement(isTrue));
      expect(
        restored.globalShortcut(PlayerCommand.next)?.toJson(),
        shortcut.toJson(),
      );
      expect(restored.localShortcut(PlayerCommand.search), isNull);
      expect(
        restored.shortcutConflict(
          PlayerCommand.favorite,
          shortcut,
          global: true,
        ),
        PlayerCommand.next.zh,
      );
    },
  );

  test(
    'keeps text notifications from older settings and ignores artwork',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-settings-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/player-settings.json');
      await file.writeAsString(
        '{"notification":true,"notificationArtwork":true}',
      );
      final settings = PlayerPreferences();
      addTearDown(settings.dispose);
      await settings.restore(root);
      expect(settings.notification, isTrue);
      await settings.update(accent: ThemeAccent.iris);
      expect(await file.readAsString(), isNot(contains('notificationArtwork')));
      final restored = PlayerPreferences();
      addTearDown(restored.dispose);
      await restored.restore(root);
      expect(restored.accent, ThemeAccent.iris);
      expect(restored.notification, isTrue);
    },
  );

  test(
    'transition length is bounded, remembered and independent of pause',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-settings-');
      addTearDown(() => root.delete(recursive: true));
      await File('${root.path}/player-settings.json').writeAsString(
        '{"transitionSeconds":123,"smartTransition":"yes","fade":true}',
      );
      final settings = PlayerPreferences();
      addTearDown(settings.dispose);
      await settings.restore(root);
      expect(settings.fade, isTrue);
      expect(settings.smartTransition, isFalse);
      expect(settings.transitionSeconds, 4);
      await settings.update(smartTransition: true, transitionSeconds: 2);
      await settings.update(smartTransition: false, transitionSeconds: -1);
      final restored = PlayerPreferences();
      addTearDown(restored.dispose);
      await restored.restore(root);
      expect(restored.fade, isTrue);
      expect(restored.smartTransition, isFalse);
      expect(restored.transitionSeconds, 2);
    },
  );
}
