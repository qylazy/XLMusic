import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/word_lyric_text.dart';

class _Deck extends Deck {
  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async => position.value = value;
  @override
  Future<void> jump(int index) => throw UnimplementedError();
  @override
  Future<void> open(List<LibraryTrack> items, int start) =>
      throw UnimplementedError();
  @override
  Future<void> setVolume(double value) => throw UnimplementedError();
}

const line = LyricLine(
  timeMs: 1000,
  text: 'AA BB',
  words: [
    LyricWord(text: 'AA ', startMs: 1000, endMs: 2000),
    LyricWord(text: 'BB', startMs: 3000, endMs: 5000),
  ],
);

void main() {
  Future<_Deck> show(
    WidgetTester tester, {
    bool reduced = false,
    double width = 200,
  }) async {
    final deck = _Deck();
    addTearDown(deck.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Center(
            child: SizedBox(
              width: width,
              child: DefaultTextStyle(
                style: const TextStyle(fontFamily: 'Ahem', fontSize: 20),
                child: WordLyricText(
                  line: line,
                  deck: deck,
                  highlight: Colors.green,
                  baseColor: Colors.grey,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return deck;
  }

  Rect highlighted(WidgetTester tester) {
    final clip = find.descendant(
      of: find.byType(WordLyricText),
      matching: find.byType(ClipPath),
    );
    return tester
        .widget<ClipPath>(clip)
        .clipper!
        .getClip(tester.getSize(clip))
        .getBounds();
  }

  testWidgets(
    'real intervals drive continuous sweep, pause, rewind and inter-word silence',
    (tester) async {
      final deck = await show(tester);
      Future<double> at(int ms) async {
        await deck.seek(Duration(milliseconds: ms));
        await tester.pump();
        return highlighted(tester).width;
      }

      expect(await at(900), 0);
      final half = await at(1500);
      final beforeGap = await at(2000);
      expect(half, closeTo(beforeGap / 2, .01));
      expect(await at(2900), beforeGap);
      final halfway = await at(4000);
      final full = await at(5200);
      expect(halfway, closeTo((beforeGap + full) / 2, .01));
      expect(full, greaterThan(beforeGap));
      expect(await at(1500), half);
      await deck.toggle();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(highlighted(tester).width, greaterThan(half));
      await deck.toggle();
      await tester.pumpAndSettle();
      expect(highlighted(tester).width, half);
      expect(await at(0), 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('reduced motion advances a whole timed unit and then waits', (
    tester,
  ) async {
    final deck = await show(tester, reduced: true);
    await deck.toggle();
    await deck.seek(const Duration(milliseconds: 1100));
    await tester.pump();
    final first = highlighted(tester).width;
    await deck.seek(const Duration(milliseconds: 1700));
    await tester.pump();
    expect(highlighted(tester).width, first);
    expect(first, greaterThan(0));
    await deck.seek(const Duration(milliseconds: 3000));
    await tester.pump();
    expect(highlighted(tester).width, greaterThan(first));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'wrapped text only reveals the second visual row at its real start',
    (tester) async {
      final deck = await show(tester, width: 65);
      await deck.seek(const Duration(milliseconds: 2200));
      await tester.pump();
      final first = highlighted(tester);
      await deck.seek(const Duration(milliseconds: 4100));
      await tester.pump();
      expect(highlighted(tester).bottom, greaterThan(first.bottom));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
