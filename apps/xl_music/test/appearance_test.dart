import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/appearance.dart';

void main() {
  late Directory root;
  Future<Appearance> start() async {
    final choice = Appearance();
    addTearDown(choice.dispose);
    await choice.restore(root);
    return choice;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-theme-');
    addTearDown(() => root.delete(recursive: true));
  });
  test(
    'day is the default, invalid local settings do not block launch',
    () async {
      expect((await start()).value, ThemeMode.light);
      final file = File('${root.path}/appearance.txt');
      await file.writeAsString('retired-mode');
      expect((await start()).value, ThemeMode.light);
      await file.writeAsBytes([0xff]);
      expect((await start()).value, ThemeMode.light);
    },
  );
  test('remembers the most recent choice even after rapid changes', () async {
    final first = await start();
    first.value = ThemeMode.dark;
    await first.saved;
    final next = await start();
    expect(next.value, ThemeMode.dark);
    next.value = ThemeMode.light;
    next.value = ThemeMode.dark;
    next.value = ThemeMode.system;
    await next.saved;
    final system = await start();
    expect(system.value, ThemeMode.system);
    system.value = ThemeMode.light;
    await system.saved;
    expect((await start()).value, ThemeMode.light);
    expect(await root.list().length, 1);
  });
}
