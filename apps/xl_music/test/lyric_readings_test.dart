import 'package:flutter_test/flutter_test.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/lyric_readings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'simplified Cantonese uses song-wide hints, keeping supplied lines',
    () async {
      const lines = [
        LyricLine(timeMs: 0, text: '遇过很多的损友', romanization: 'from provider'),
        LyricLine(timeMs: 1000, text: '曾话过要戒烟但讲了就算'),
        LyricLine(timeMs: 2000, text: '但对返工厌倦'),
        LyricLine(timeMs: 3000, text: 'Only English'),
      ];
      final result = await missingReadings(lines, '', ReadingMode.automatic);
      expect(result.keys, [lines[1], lines[2]]);
      expect(
        result[lines[1]],
        'cang4 waa6 gwo3 jiu3 gaai3 jin1 daan6 gong2 liu5 zau6 syun3',
      );
      expect(result[lines[2]], 'daan6 deoi3 faan1 gung1 jim3 gyun6');
    },
  );
  test('uses metadata or explicit mode for ambiguous Han lyrics', () async {
    const line = LyricLine(timeMs: 0, text: '你好');
    Future<String?> read(String title, ReadingMode mode) async =>
        (await missingReadings([line], title, mode))[line];
    expect(await read('', ReadingMode.automatic), 'nǐ hǎo');
    expect(await read('粵語版', ReadingMode.automatic), 'nei5 hou2');
    expect(await read('', ReadingMode.jyutping), 'nei5 hou2');
    expect(await read('粤语版', ReadingMode.pinyin), 'nǐ hǎo');
    expect(await read('', ReadingMode.sourceOnly), isNull);
    expect(
      await missingReadings(
        [line, const LyricLine(timeMs: 10, text: 'きみ')],
        '',
        ReadingMode.automatic,
      ),
      isEmpty,
    );
  });
}
