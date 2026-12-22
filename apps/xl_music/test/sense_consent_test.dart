import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sense/memory.dart';

import 'cloud_ui_output.dart';

class _Library extends Fake implements Library {}

void main() {
  test(
    'catalog consent survives relaunch independently of listening data',
    () async {
      final dir = await Directory.systemTemp.createTemp('xl-sense-consent-');
      final deck = PlaybackDeck(OfflineCloudOutput());
      final store = CollectionStore(null, deck, _Library());
      var memory = SenseMemory(dir, deck, store);
      addTearDown(() async {
        memory.dispose();
        store.dispose();
        deck.dispose();
        await deck.closed;
        await dir.delete(recursive: true);
      });

      Future<void> restart() async {
        memory.dispose();
        memory = SenseMemory(dir, deck, store);
        await memory.load();
      }

      final file = File('${dir.path}/sense-memory.json');
      // Existing installations and malformed permission values must ask first.
      for (final extra in [
        <String, Object>{},
        {'alwaysAllowSearch': 'true'},
      ]) {
        await file.writeAsString(
          jsonEncode({'version': 1, 'enabled': true, 'events': [], ...extra}),
        );
        await restart();
        expect(memory.enabled, isTrue);
        expect(memory.alwaysAllowSearch, isFalse);
      }
      await memory.setEnabled(false);
      await memory.setAlwaysAllowSearch(true);
      await memory.clear();
      await restart();
      expect(memory.alwaysAllowSearch, isTrue);
      expect(memory.enabled, isFalse);
      expect(memory.events, isEmpty);
      await memory.setAlwaysAllowSearch(false);
      await restart();
      expect(memory.alwaysAllowSearch, isFalse);
    },
  );
}
