import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// The window and every route share one choice. 'system' stores the preference
/// itself, so changing the OS appearance after relaunch still works.
final appearance = Appearance();

final class Appearance extends ValueNotifier<ThemeMode> {
  Appearance() : super(ThemeMode.light);

  Future<void> _pending = Future<void>.value();
  Future<void> get saved => _pending;

  Future<void> restore(Directory root) async {
    final preference = File(p.join(root.path, 'appearance.txt'));
    try {
      final saved = (await preference.readAsString()).trim();
      value = ThemeMode.values.asNameMap()[saved] ?? ThemeMode.light;
    } on FileSystemException {
      // Fresh install or inaccessible preferences. Playback remains usable.
    } on FormatException {
      // Ignore an invalid text encoding, just like an unknown mode.
    }
    addListener(() {
      final selected = value.name;
      // Serialize rapid taps, and replace only when the new data is complete.
      _pending = _pending.then((_) async {
        try {
          final temp = File('${preference.path}.tmp');
          await temp.writeAsString(selected, flush: true);
          await temp.rename(preference.path);
        } on FileSystemException catch (error) {
          debugPrint('未能记住外观设置 · ${error.message}');
        }
      });
    });
  }
}
