import 'package:test/test.dart';
import 'package:xl_lyrics/src/api.dart';
import 'package:xl_lyrics/src/timeline.dart';

LyricTimeline parse(String text, [String translation = '']) =>
    LyricTimeline.parse(LyricPayload(text: text, translation: translation));

void main() {
  test(
    'uses integer milliseconds, optional fractions and enhanced word tags',
    () {
      final timeline = parse(
        '\ufeff[00:03:45]C\r\n'
        '[0:1]<00:01.010>A<00:01.150>1\r'
        '[00:02.3]B\n'
        '[01:02.6789]D\n'
        '[02:03,004]E\n'
        '[105:00.05]F',
      );
      expect(timeline.synced, isTrue);
      expect(timeline.lines.map((l) => l.text), [
        'A1',
        'B',
        'C',
        'D',
        'E',
        'F',
      ]);
      expect(timeline.lines.map((l) => l.timeMs), [
        1000,
        2300,
        3450,
        62678,
        123004,
        6300050,
      ]);
      expect(() => timeline.lines.clear(), throwsUnsupportedError);
    },
  );

  test('expands repeated time tags, groups simultaneous voices and preserves later refrains', () {
    final timeline = parse(
      '[00:03] [00:01.0][00:01.000]A\n'
      '[00:01.0]B\n'
      '[00:02]C\n'
      '[00:01]A\n'
      'untimed annotation',
    );
    expect(timeline.lines.map((l) => l.text), ['A\nB', 'C', 'A']);
    expect(timeline.lines.map((l) => l.timeMs), [1000, 2000, 3000]);
  });

  test('offset is global, positive advances, negative delays and zero is the floor', () {
    final timeline = parse(
      '[00:00.30]A\n[00:02.20]B\n[Offset: +700]',
      '[00:00.30]甲\n[00:02.20]乙',
    );
    expect(timeline.lines.map((l) => l.timeMs), [0, 1500]);
    expect(timeline.lines.map((l) => l.translation), ['甲', '乙']);
    final shifted = parse(
      '[offset:-750]\n[00:01]A',
      '[offset:+750]\n[00:02.5]甲',
    );
    expect(shifted.lines.single.timeMs, 1750);
    expect(shifted.lines.single.translation, '甲');
  });

  test('translation is attached at most once and the closest match wins', () {
    final timeline = parse(
      '[00:01]A\n[00:01.40]B\n[00:03]C\n[00:05]D\n[00:08]E',
      '[00:01.24]approximate\n[00:01.40]乙\n[00:03.501]too far\n[00:05.5]丁\n[00:08]E',
    );
    expect(timeline.lines.map((l) => l.translation), ['', '乙', '', '丁', '']);
    final near = parse('[00:01]A\n[00:01.30]B', '[00:01.18]乙');
    expect(near.lines.map((l) => l.translation), ['', '乙']);
  });

  test(
    'active index supports precise boundaries and seeks in either direction',
    () {
      final timeline = parse('[00:01.001]A\n[00:04]B\n[00:05.5]C');
      for (final (ms, expected) in [
        (1000, -1),
        (1001, 0),
        (3999, 0),
        (4000, 1),
        (5500, 2),
        (99999, 2),
        (4001, 1),
        (-1, -1),
      ]) {
        expect(timeline.activeIndex(Duration(milliseconds: ms)), expected);
      }
      expect(
        parse('[00:00]A').activeIndex(const Duration(microseconds: -1)),
        -1,
      );
    },
  );

  test(
    'untimed text keeps source order and uses only unambiguous line pairing',
    () {
      final timeline = parse(' [ti:Test]\n A\nA\n B\nA ', '甲\n乙\n甲');
      expect(timeline.synced, isFalse);
      expect(timeline.safeForAuto(0), isTrue);
      expect(timeline.lines.map((l) => l.text), ['A', 'B', 'A']);
      expect(timeline.lines.map((l) => l.translation), ['甲', '乙', '甲']);
      expect(timeline.activeIndex(const Duration(seconds: 10)), -1);
      expect(
        parse('A\nB', '甲').lines.every((l) => l.translation.isEmpty),
        isTrue,
      );
    },
  );

  test(
    'rejects empty, metadata, unavailable, invalid timing and HTML responses',
    () {
      for (final text in [
        '',
        '\ufeff\r\n',
        '[ar:Name]\n[al:Album]\n[by:Author]\n[length:3:00]',
        '[00:00]作词：A\n[00:00.50]作曲 : B\n[00:01]Lyrics by C',
        '[00:01.00]暂无歌词\n[00:02.00]//\n[00:03.00]♪',
        '[00:63]bad\n[-1:00]bad\n[00:01.9999999999]bad',
        '[00:01]No Lyrics Found\n[00:02]歌词加载失败',
        'www.example.com\nhttps://example.com/lyrics',
        '<!DOCTYPE html>\n<html><body>Service down</body></html>',
        '<script>other()</script>\n[00:00]A\n[00:01]B',
        '403 Forbidden\nAccess denied',
      ]) {
        final timeline = parse(text);
        expect(timeline.usable, isFalse, reason: text);
        expect(timeline.safeForAuto(100000), isFalse);
        expect(timeline.activeIndex(Duration.zero), -1);
      }
    },
  );

  test('explicit instrumentals are distinct from missing lyrics or a song interlude', () {
    for (final timeline in [
      LyricTimeline.parse(const LyricPayload(instrumental: true)),
      parse('[00:01.2]纯音乐，请欣赏！'),
    ]) {
      expect(timeline.instrumental, isTrue);
      expect(timeline.usable, isTrue);
      expect(timeline.safeForAuto(123000), isTrue);
      expect(timeline.synced, isFalse);
      expect(timeline.lines, isEmpty);
      expect(timeline.activeIndex(Duration.zero), -1);
    }
    final withInterlude = parse('[00:01]A\n[00:02][Instrumental]\n[00:03]B');
    expect(withInterlude.instrumental, isFalse);
    expect(withInterlude.lines.map((l) => l.text), ['A', 'B']);
  });

  test(
    'automatic selection requires sufficient content and plausible timestamps',
    () {
      for (final text in ['A', '[00:00]A', '[00:00][00:00]A']) {
        final single = parse(text);
        expect(single.usable, isTrue);
        expect(single.safeForAuto(5000), isFalse);
      }
      final timeline = parse('[00:02]A\n[00:12]B');
      expect(timeline.safeForAuto(0), isTrue);
      expect(timeline.safeForAuto(11900), isTrue);
      expect(timeline.safeForAuto(5000), isFalse);
      expect(parse('[00:10]A\n[00:10.1]B').safeForAuto(10000), isFalse);
    },
  );

  test(
    'rejects oversized input, repeated tag expansion and huge timelines',
    () {
      final expansion = '[00:01]' * 32;
      for (final text in [
        'x' * (512 * 1024 + 1),
        '歌' * 180000,
        'x\n' * 4097,
        '[00:01]' * 33 + 'A',
        '${expansion}A\n' * 129,
        '$expansion${'a' * 10000}\n' * 2,
        '[1440:00]A',
      ]) {
        expect(parse(text).usable, isFalse);
      }
      final main = parse('[00:01]A\n[00:02]B', '歌' * 180000);
      expect(main.safeForAuto(3000), isTrue);
      expect(main.lines.every((line) => line.translation.isEmpty), isTrue);
    },
  );
}
