import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/design.dart';

double contrast(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  return (max(l1, l2) + .05) / (min(l1, l2) + .05);
}

void main() {
  for (final mode in Brightness.values) {
    test('legible primary, secondary and selected text in $mode', () {
      final theme = musicTheme(mode);
      final colors = theme.extension<MusicPalette>()!;
      expect(theme.brightness, mode);
      expect(colors.brightness, mode);
      expect(
        contrast(colors.accent, colors.onAccent),
        greaterThanOrEqualTo(4.5),
      );
      for (final background in [colors.canvas, colors.panel, colors.rail]) {
        for (final text in [colors.ink, colors.muted]) {
          expect(contrast(text, background), greaterThanOrEqualTo(4.5));
        }
      }
      expect(
        contrast(colors.accentInk, colors.accentSoft),
        greaterThanOrEqualTo(4.5),
      );
    });
  }
  test('white and black workspaces share the sky blue accent', () {
    expect(MusicPalette.light.canvas, const Color(0xffffffff));
    expect(MusicPalette.dark.canvas, const Color(0xff000000));
    expect(MusicPalette.dark.rail, MusicPalette.dark.canvas);
    expect(MusicPalette.light.accent, const Color(0xff74c6f5));
    expect(MusicPalette.dark.accent, MusicPalette.light.accent);
  });
  test('custom surfaces follow Material theme interpolation', () {
    final day = musicTheme(Brightness.light);
    final night = musicTheme(Brightness.dark);
    final mid = ThemeData.lerp(day, night, .5).extension<MusicPalette>()!;
    expect(
      mid.canvas,
      Color.lerp(MusicPalette.light.canvas, MusicPalette.dark.canvas, .5),
    );
    expect(
      mid.ink,
      Color.lerp(MusicPalette.light.ink, MusicPalette.dark.ink, .5),
    );
  });
}
