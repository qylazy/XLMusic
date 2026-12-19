import 'package:test/test.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

const track = LyricQuery(
  title: '春',
  artist: '星河',
  album: '四季',
  durationMs: 204024,
);
LyricCandidate song({
  String title = '春',
  String artist = '星河',
  String album = '四季',
  int ms = 204000,
  LyricSource source = LyricSource.netease,
  String id = '1',
  Map<LyricSource, Set<String>> links = const {},
}) => LyricCandidate(
  source: source,
  id: id,
  title: title,
  artist: artist,
  album: album,
  durationMs: ms,
  recordingIds: links,
);

void main() {
  LyricMatch score(LyricCandidate c) => rankLyrics(track, [c]).single;

  test('exact metadata and punctuation normalization, album is optional', () {
    expect(score(song()).score, 100);
    final other = score(song(title: '《 春 》', album: '', ms: 205525));
    expect(other.score, 93);
    expect(other.eligible, isTrue);
    expect(other.reason, contains('1.5 秒'));
    expect(other.reason, isNot(contains('item.')));
  });

  test('matches verified bilingual artist credits for the same recording', () {
    const afterglow = LyricQuery(
      title: 'Afterglow',
      artist: '山田凉介 / 净汉',
      album: 'Afterglow',
      durationMs: 232000,
    );
    final matches = rankLyrics(afterglow, [
      song(
        id: 'netease',
        title: 'Afterglow',
        artist: '山田涼介 / 净汉',
        album: 'Afterglow',
        ms: 232202,
      ),
      song(
        id: 'soda',
        source: LyricSource.soda,
        title: 'Afterglow',
        artist: 'Ryosuke Yamada/JEONGHAN',
        album: '',
        ms: 232000,
      ),
      song(
        id: 'different-guest',
        title: 'Afterglow',
        artist: '山田涼介 / Another artist',
        album: 'Afterglow',
        ms: 232202,
      ),
    ]);
    expect(matches.where((m) => m.eligible).map((m) => m.candidate.id), [
      'netease',
      'soda',
    ]);
    expect(matches.last.reason, '合作歌手不同');
  });

  test(
    'a bilingual suffix can match a verified song title in either direction',
    () {
      const original = LyricQuery(
        title: '假贵族',
        artist: '门尼',
        durationMs: 220400,
      );
      final bilingual = song(
        title: '假贵族（The Guilt）',
        artist: '门尼',
        ms: 220000,
        album: '',
      );
      final match = rankLyrics(original, [bilingual]).single;
      expect(match.eligible, isTrue);
      expect(match.score, 95);
      expect(
        rankLyrics(bilingual, [
          song(title: '假贵族', artist: '门尼', ms: 220400, album: ''),
        ]).single.eligible,
        isTrue,
      );

      final others = [
        song(title: '假贵族（The Guilt）', artist: '全景舟', ms: 220000),
        song(title: '假贵族（The Guilt）', artist: '门尼', ms: 234000),
        song(title: '假贵族（The Guilt）(Live)', artist: '门尼', ms: 220000),
        song(title: '假贵族（Take Two）', artist: '门尼', ms: 220000),
        song(title: '巴拉莱卡（The Rod）', artist: '门尼', ms: 220000),
      ];
      expect(
        rankLyrics(original, others).every((match) => !match.eligible),
        isTrue,
      );
      expect(
        rankLyrics(bilingual, [
          song(title: '假贵族（Another Song）', artist: '门尼', ms: 220000, album: ''),
        ]).single.eligible,
        isFalse,
      );
    },
  );

  test(
    'short titles, missing artists and substring credits never auto select',
    () {
      for (final row in [
        song(title: '春天'),
        song(title: '秋'),
        song(artist: '星河少年'),
        song(artist: '未知歌手'),
        song(artist: ''),
        song(artist: '另一位 / 星河'),
        song(artist: '另一位 feat. 星河'),
      ]) {
        expect(score(row).eligible, isFalse, reason: row.keyword);
        expect(score(row).score, lessThan(88));
      }
      const unknown = LyricQuery(title: '春', artist: '', durationMs: 204024);
      expect(rankLyrics(unknown, [song(artist: '')]).single.eligible, isFalse);
    },
  );

  test(
    'alternate versions never slip through even with identical duration',
    () {
      for (final suffix in [
        ' (Live)',
        '（现场版）',
        ' - Radio Edit',
        ' (Acoustic)',
        ' [DJ Remix]',
        ' (Remastered 2024)',
        ' (Instrumental)',
        ' (钢琴版)',
        ' (Cover)',
        '（粤语）',
        ' - Sped Up',
        '（翻唱）',
        ' - Demo',
        ' (Slowed)',
      ]) {
        expect(
          score(song(title: '春$suffix')).eligible,
          isFalse,
          reason: suffix,
        );
      }
      const live = LyricQuery(
        title: '春 (Live)',
        artist: '星河',
        durationMs: 204024,
      );
      expect(rankLyrics(live, [song(title: '春（现场版）')]).single.eligible, isTrue);
      expect(
        rankLyrics(live, [
          song(title: '春 (Live in Paris 2017)'),
        ]).single.eligible,
        isFalse,
      );
      const remix = LyricQuery(
        title: '春 (Sea Remix)',
        artist: '星河',
        durationMs: 204024,
      );
      expect(
        rankLyrics(remix, [song(title: '春 (Moon Remix)')]).single.eligible,
        isFalse,
      );
    },
  );

  test(
    'feat credits move across fields, retain lead and reject a different guest',
    () {
      const source = LyricQuery(
        title: 'Ｓｋｙ (feat. June)',
        artist: 'JANE',
        durationMs: 204024,
      );
      expect(searchMetadata(source).keyword, 'Sky JANE');
      final rows = rankLyrics(source, [
        song(title: 'sky', artist: 'Jane/June'),
        song(title: 'Sky', artist: 'Jane / July'),
        song(title: 'Sky', artist: 'Jack / June'),
        song(title: 'Sky', artist: 'June / Jane'),
      ]);
      expect(
        rows.where((m) => m.eligible).single.candidate.artist,
        'Jane/June',
      );
      expect(rows.first.score, 95);
      const ac = LyricQuery(title: '春', artist: 'AC/DC', durationMs: 204024);
      expect(rankLyrics(ac, [song(artist: 'AC')]).single.eligible, isFalse);
    },
  );

  test('unknown time, absolute cutoff and relative cutoff are hard gates', () {
    expect(score(song(ms: 0)).eligible, isFalse);
    expect(score(song(ms: 208524)).eligible, isTrue);
    expect(score(song(ms: 208525)).eligible, isFalse);
    const short = LyricQuery(title: '春', artist: '星河', durationMs: 30000);
    expect(rankLyrics(short, [song(ms: 30901)]).single.eligible, isFalse);
    const missing = LyricQuery(title: '春', artist: '星河');
    expect(rankLyrics(missing, [song()]).single.eligible, isFalse);
  });

  test('near tie for competing albums blocks all, duplicate copies do not', () {
    const partial = LyricQuery(title: '春', artist: '星河', durationMs: 204024);
    final rows = [
      song(album: ''),
      song(),
      song(album: '新编', source: LyricSource.qq),
    ];
    expect(rankLyrics(partial, rows).any((m) => m.eligible), isFalse);
    expect(rankLyrics(partial, rows.reversed).first.reason, contains('核对版本'));
    expect(rankLyrics(track, rows).where((m) => m.eligible), hasLength(2));
    expect(
      rankLyrics(track, [
        song(),
        song(source: LyricSource.qq),
      ]).every((m) => m.eligible),
      isTrue,
    );
    expect(
      rankLyrics(track, [
        song(artist: '星河 / 甲'),
        song(artist: '星河 / 乙'),
      ]).any((m) => m.eligible),
      isFalse,
    );
  });

  test('AMLL requires an explicit verified ID and matching version, not a similar title', () {
    LyricCandidate amll([String title = '春']) => song(
      title: title,
      ms: 0,
      source: LyricSource.amll,
      links: {
        LyricSource.netease: {'1', '2'},
      },
    );
    LyricMatch result(List<LyricCandidate> rows) => rankLyrics(
      track,
      rows,
    ).singleWhere((m) => m.candidate.source == LyricSource.amll);
    for (final rows in [
      [amll()],
      [amll(), song(id: '3')],
      [amll(), song(source: LyricSource.qq)],
      [amll(), song(ms: 216000)],
      [amll(), song(album: '别的专辑')],
      [amll('春 (Live)'), song()],
      [amll(), song(artist: '同名歌手')],
    ]) {
      expect(result(rows).eligible, isFalse);
    }
    final matched = result([amll(), song(id: '2', album: '合辑'), song()]);
    expect(matched.eligible, isTrue);
    expect(matched.reason, contains('ID'));
    expect(matched.candidate.durationMs, 204000);
  });
}
