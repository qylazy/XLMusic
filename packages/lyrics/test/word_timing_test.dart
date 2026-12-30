import 'package:test/test.dart';
import 'package:xl_lyrics/xl_lyrics.dart';

const _plain = '[00:01]A B\n[00:04]C';
const _units = [
  LyricWord(text: 'A ', startMs: 1000, endMs: 1450),
  LyricWord(text: 'B', startMs: 1750, endMs: 2100),
];
const _timed = LyricPayload(text: _plain, wordTimings: {1000: _units});

class _Version implements LyricProvider {
  _Version(
    this.source,
    this.payload, {
    this.duration = 200000,
    this.title = 'Sky',
    this.album = 'Light',
  });
  @override
  final LyricSource source;
  final LyricPayload payload;
  final int duration;
  final String title;
  final String album;
  int calls = 0;
  @override
  Set<String> get hosts => const {'fixture.invalid'};
  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async =>
      [
        LyricCandidate(
          source: source,
          id: '1',
          title: title,
          artist: 'Mira',
          album: album,
          durationMs: duration,
        ),
      ];
  @override
  Future<LyricPayload> fetch(LyricHttp http, LyricCandidate candidate) async {
    calls++;
    return payload;
  }
}

class _SeveralVersions extends _Version {
  _SeveralVersions() : super(LyricSource.netease, _timed);

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async =>
      [
        ...await super.search(http, query),
        for (final (id, drift) in [('2', 0), ('3', 0), ('4', 2000)])
          LyricCandidate(
            source: source,
            id: id,
            title: title,
            artist: 'Mira',
            album: album,
            durationMs: duration + drift,
          ),
      ];

  @override
  Future<LyricPayload> fetch(LyricHttp http, LyricCandidate candidate) async =>
      candidate.id == '4' ? _timed : const LyricPayload(text: _plain);
}

void main() {
  test('translation and LRC offsets retain real word intervals and pauses', () {
    final timeline = LyricTimeline.parse(
      const LyricPayload(
        text: '[offset:+300]\n$_plain',
        translation: '[00:01]甲乙\n[00:04]丙',
        wordTimings: {1000: _units},
      ),
    );
    expect(timeline.timingLabel, '逐词');
    final line = timeline.lines.first;
    expect(line.translation, '甲乙');
    expect(line.timeMs, 700);
    expect(line.words.first.startMs, 700);
    expect(line.words.first.endMs, 1150);
    expect(line.words.last.startMs, 1450);
    expect(line.words.last.endMs, 1800);
    expect(line.words.map((w) => w.text).join(), line.text);
    expect(() => line.words.clear(), throwsUnsupportedError);
    expect(timeline.lines.last.words, isEmpty);
  });

  test(
    'enhanced LRC takes explicit starts and endings, never invents timing',
    () {
      final t = LyricTimeline.parse(
        const LyricPayload(
          text:
              '[00:01]<00:01.010>One <00:01.55>two<00:02>\n'
              '[00:04]三<00:04.4>四\n'
              '[00:05]<00:05>未<00:06>完',
        ),
      );
      expect(t.lines.first.words.map((w) => w.startMs), [1010, 1550]);
      expect(t.lines.first.words.last.endMs, 2000);
      expect(t.lines[1].words.last.endMs, 5000);
      expect(t.lines.last.words, isEmpty);
      expect(t.lines.last.text, '未完');
    },
  );

  test('invalid text, shifted lines, reversed, overlapping or oversized spans keep plain LRC', () {
    for (final words in [
      [_units.first],
      _units.reversed.toList(),
      [_units.first, const LyricWord(text: '错', startMs: 1750, endMs: 2100)],
      [_units.first, const LyricWord(text: 'B', startMs: 1400, endMs: 2300)],
      [_units.first, const LyricWord(text: 'B', startMs: 1750, endMs: 1700)],
      [_units.first, const LyricWord(text: 'B', startMs: 1750, endMs: 7600)],
      [const LyricWord(text: 'A ', startMs: 900, endMs: 1234), _units.last],
      List.filled(515, _units.first),
    ]) {
      final t = LyricTimeline.parse(
        LyricPayload(text: _plain, wordTimings: {1000: words}),
      );
      expect(t.lines.first.text, 'A B');
      expect(t.timingLabel, '逐行');
      expect(t.wordSynced, isFalse);
    }
    expect(LyricTimeline.parse(_timed, durationMs: 1600).wordSynced, isFalse);
    expect(
      LyricTimeline.parse(const LyricPayload(text: 'abc')).timingLabel,
      '纯文本',
    );
    expect(
      LyricTimeline.parse(const LyricPayload(instrumental: true)).timingLabel,
      '纯音乐',
    );
  });

  Future<ResolvedLyrics?> pick(
    List<_Version> providers, {
    LyricSource? preferred,
  }) async {
    const query = LyricQuery(
      title: 'Sky',
      artist: 'Mira',
      album: 'Light',
      durationMs: 200000,
    );
    final lookup = LyricLookup();
    addTearDown(lookup.close);
    final hits = rankLyrics(query, await lookup.search(providers, query));
    return resolveLyrics(
      lookup,
      {for (final p in providers) p.source: p},
      hits,
      query.durationMs,
      preferredSource: preferred,
    );
  }

  test('a weak automatic fallback must still identify the same song', () async {
    for (final query in [
      const LyricQuery(title: 'Sky', artist: '', durationMs: 200000),
      const LyricQuery(title: 'Sky', artist: 'Another', durationMs: 200000),
      const LyricQuery(title: 'Sky (Live)', artist: 'Mira', durationMs: 200000),
      const LyricQuery(title: 'Sea', artist: 'Mira', durationMs: 200000),
    ]) {
      final client = LyricLookup();
      addTearDown(client.close);
      final provider = _Version(LyricSource.qq, _timed);
      final ranked = rankLyrics(query, await client.search([provider], query));
      expect(ranked.single.sameSong, isFalse);
      expect(
        await resolveLyrics(
          client,
          {provider.source: provider},
          ranked,
          query.durationMs,
        ),
        isNull,
        reason: query.keyword,
      );
      expect(provider.calls, 0);
      // The same candidate remains available by explicit manual selection.
      expect(
        await client.fetch(provider, ranked.single.candidate),
        same(_timed),
      );
    }
    final provisional = _Version(LyricSource.soda, _timed, duration: 0);
    final picked = await pick([provisional]);
    expect(picked?.match.sameSong, isTrue);
    expect(picked?.match.eligible, isFalse);
  });
  test(
    'a concert header cannot silently override a studio recording',
    () async {
      final concert = _Version(
        LyricSource.kugou,
        const LyricPayload(
          text: '[00:00]Sky (2024 演唱会) - Mira\n$_plain',
          wordTimings: {1000: _units},
        ),
      );
      final studio = _Version(LyricSource.qq, const LyricPayload(text: _plain));
      final selected = await pick([concert, studio], preferred: concert.source);
      expect(selected?.match.candidate.source, studio.source);
      expect(await pick([concert]), isNull);
    },
  );

  test('header checks require the same credit and a new version label', () {
    LyricMatch candidate(String name) => LyricMatch(
      candidate: LyricCandidate(
        id: '1',
        source: LyricSource.kugou,
        title: name,
        artist: 'Mira',
      ),
      score: 98,
      eligible: true,
      reason: 'match',
    );
    final plain = candidate('Sky');
    for (final line in ['Sky （演唱会） - Mira', 'Mira — Sky (Live)']) {
      final result = reviewLyricHeading(plain, line);
      expect(result.eligible, isFalse);
      expect(result.score, 70);
    }
    for (final line in [
      'We live to sing',
      'Moon (Live) - Mira',
      'Sky (Live) - Another Artist',
      'Sky (Live)',
      'Sky - Mira',
    ]) {
      expect(reviewLyricHeading(plain, line), same(plain));
    }
    final fallback = rankLyrics(
      const LyricQuery(title: '天光', artist: '林', durationMs: 255000),
      const [
        LyricCandidate(
          source: LyricSource.kugou,
          id: '2',
          title: '天光',
          artist: '林',
          durationMs: 249000,
        ),
      ],
    ).single;
    expect(fallback.eligible, isFalse);
    expect(
      reviewLyricHeading(fallback, '天光 (Live) - 林 (Lin)').score,
      fallback.score - 28,
    );
    final liveQuery = rankLyrics(
      const LyricQuery(title: '天光 (Live)', artist: '林', durationMs: 255000),
      [fallback.candidate],
    ).single;
    expect(
      reviewLyricHeading(liveQuery, '天光 (Live) - 林 (Lin)'),
      same(liveQuery),
    );
    final concert = candidate('Sky (Live)');
    expect(reviewLyricHeading(concert, 'Sky (Live) - Mira'), same(concert));
  });

  test(
    'selects a usable 95-point candidate when versions are ambiguous',
    () async {
      final one = _Version(
        LyricSource.lrclib,
        const LyricPayload(text: _plain),
        album: 'Album 1',
      );
      final two = _Version(LyricSource.kugou, _timed, album: 'Album 2');
      final result = await pick([one, two]);
      expect(result?.match.score, 95);
      expect(result?.match.candidate.source, LyricSource.kugou);
      expect(result?.match.eligible, isFalse);
      expect(result?.timeline.usable, isTrue);
    },
  );

  test(
    'verified 95-point words beat 100-point lines for the same recording',
    () async {
      final line = _Version(
        LyricSource.qq,
        const LyricPayload(text: _plain, translation: '[00:01]甲乙\n[00:04]丙'),
      );
      final word = _Version(LyricSource.soda, _timed, duration: 203000);
      final result = await pick([line, word], preferred: LyricSource.qq);
      expect(result?.match.score, 95);
      expect(result?.match.candidate.source, LyricSource.soda);
      expect(result?.timeline.wordSynced, isTrue);
      expect(result!.timeline.lines.first.translation, '甲乙');
      expect(LyricTimeline.parse(result.payload).lines.last.translation, '丙');
    },
  );

  test('fills only matching missing lines, keeping offsets and original translations', () async {
    final main = _Version(
      LyricSource.kugou,
      const LyricPayload(
        text: '[offset:1000]\n[00:02]A B\n[00:05]C\n[00:08]D\n[00:11]E',
        translation: '[00:05]已有',
        wordTimings: {
          2000: [
            LyricWord(text: 'A ', startMs: 2000, endMs: 2450),
            LyricWord(text: 'B', startMs: 2750, endMs: 3100),
          ],
        },
      ),
    );
    final other = _Version(
      LyricSource.qq,
      const LyricPayload(
        text: '[00:01.411]a b!\n[00:04]C\n[00:07]Different\n[00:10.501]E',
        translation: '[00:01.411]补充\n[00:04]替换\n[00:07]错句\n[00:10.501]错时',
      ),
    );
    final result = (await pick([main, other]))!;
    expect(result.timeline.lines.map((l) => l.translation), [
      '补充',
      '已有',
      '',
      '',
    ]);
    expect(result.timeline.lines.first.words.first.startMs, 1000);
  });

  test('preferred words win within five points but lose at seven', () async {
    final kugou = _Version(LyricSource.kugou, _timed);
    final close = _Version(LyricSource.soda, _timed, album: '');
    final weaker = _Version(
      LyricSource.soda,
      _timed,
      album: '',
      duration: 202000,
    );
    final near = await pick([kugou, close], preferred: LyricSource.soda);
    expect(near?.match.score, 95);
    expect(near?.match.candidate.source, LyricSource.soda);
    final far = await pick([weaker, kugou], preferred: LyricSource.soda);
    expect(weaker.calls, 1);
    expect(far?.match.score, 100);
    expect(far?.match.candidate.source, LyricSource.kugou);
  });

  test('uses the preferred source when timing coverage is equal', () async {
    final qq = _Version(LyricSource.qq, _timed, duration: 203000);
    final soda = _Version(LyricSource.soda, _timed);
    final result = await pick([soda, qq], preferred: LyricSource.qq);
    expect(result?.match.candidate.source, LyricSource.qq);
  });

  test(
    'keeps available translations when verified line timing is equivalent',
    () async {
      final qq = _Version(LyricSource.qq, const LyricPayload(text: _plain));
      final netease = _Version(
        LyricSource.netease,
        const LyricPayload(text: _plain, translation: '[00:01]甲乙\n[00:04]丙'),
      );
      final result = await pick([qq, netease], preferred: LyricSource.qq);
      expect(result?.match.candidate.source, LyricSource.netease);
      expect(result?.timeline.lines.first.translation, '甲乙');
    },
  );

  test(
    'keeps looking for word timing after three verified line results',
    () async {
      final provider = _SeveralVersions();
      const query = LyricQuery(
        title: 'Sky',
        artist: 'Mira',
        album: 'Light',
        durationMs: 200000,
      );
      final lookup = LyricLookup();
      addTearDown(lookup.close);
      final matches = await lookup.searchMatches([provider], query);
      final result = await resolveLyrics(
        lookup,
        {provider.source: provider},
        matches,
        query.durationMs,
      );
      expect(result?.match.candidate.id, '4');
      expect(result?.timeline.wordSynced, isTrue);
    },
  );

  test(
    'a competing duration disqualifies a word version before fetch',
    () async {
      final conflicting = _Version(LyricSource.soda, _timed, duration: 204500);
      final line = _Version(LyricSource.qq, const LyricPayload(text: _plain));
      final result = await pick([conflicting, line]);
      expect(conflicting.calls, 0);
      expect(result?.timeline.timingLabel, '逐行');
    },
  );

  test(
    'low confidence, wrong versions, and invalid timing cannot displace lines',
    () async {
      final rejected = _Version(LyricSource.soda, _timed, duration: 210000);
      final live = _Version(LyricSource.netease, _timed, title: 'Sky (Live)');
      final bad = _Version(
        LyricSource.amll,
        const LyricPayload(
          text: '[00:01]X Y\n[00:04]Z',
          wordTimings: {1000: _units},
        ),
      );
      final line = _Version(
        LyricSource.qq,
        const LyricPayload(text: _plain, translation: '[00:01]甲乙\n[00:04]丙'),
      );
      final result = await pick([rejected, live, bad, line]);
      expect(rejected.calls, 0);
      expect(live.calls, 0);
      expect(result?.match.candidate.source, LyricSource.qq);
      expect(result?.timeline.timingLabel, '逐行');
    },
  );
}
