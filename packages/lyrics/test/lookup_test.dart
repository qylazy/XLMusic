import 'dart:async';

import 'package:test/test.dart';
import 'package:xl_lyrics/src/network.dart' show SourceHttp;
import 'package:xl_lyrics/xl_lyrics.dart';

const track = LyricQuery(title: 'Light', artist: 'J', durationMs: 200000);

class _Adapter implements LyricProvider {
  _Adapter(this.source, this.payload, {this.delay, this.fail = false});
  @override
  final LyricSource source;
  final LyricPayload? payload;
  final Completer<void>? delay;
  final bool fail;
  int fetches = 0;
  @override
  Set<String> get hosts => const {'source.invalid'};
  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    if (fail) throw const FormatException('private');
    await delay?.future;
    return [
      for (final i in ['1', '1', '2'])
        LyricCandidate(
          source: source,
          id: i,
          title: 'Light',
          artist: 'J',
          durationMs: 200000,
        ),
    ];
  }

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async {
    fetches++;
    return payload;
  }
}

class _AliasAdapter extends _Adapter {
  _AliasAdapter() : super(LyricSource.soda, null);
  final queries = <String>[];

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    queries.add(query.keyword);
    if (query.title != '假贵族') return const [];
    return const [
      LyricCandidate(
        source: LyricSource.soda,
        id: '1',
        title: '假贵族',
        artist: '门尼',
        durationMs: 220000,
      ),
      LyricCandidate(
        source: LyricSource.soda,
        id: '2',
        title: '假贵族 (Live)',
        artist: '门尼',
        durationMs: 220000,
      ),
    ];
  }
}

class _SearchAdapter extends _Adapter {
  _SearchAdapter(LyricSource source, this.results) : super(source, null);
  final List<LyricCandidate> Function(LyricQuery) results;
  final queries = <LyricQuery>[];

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    queries.add(query);
    return results(query);
  }
}

void main() {
  test(
    'a failed preview still shares its download with the resolver',
    () async {
      final client = LyricLookup();
      addTearDown(client.close);
      const lyrics = LyricPayload(text: '[00:01]a\n[00:02]b');
      final fast = _Adapter(LyricSource.netease, lyrics);
      final delay = Completer<void>();
      final slow = _Adapter(LyricSource.qq, null, delay: delay);
      var previews = 0;
      final pending = client.searchMatches(
        [fast, slow],
        track,
        onPreview: (_, payload) {
          previews++;
          throw const FormatException('preview unavailable');
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(previews, 1);
      delay.complete();
      final rows = await pending;
      final candidate = rows.firstWhere(
        (m) => m.candidate.source == fast.source,
      );
      expect(await client.fetch(fast, candidate.candidate), same(lyrics));
      expect(fast.fetches, 1);
      expect(client.failures, isEmpty);
    },
  );

  test(
    'retries a bilingual title without treating a live recording as equivalent',
    () async {
      final client = LyricLookup();
      addTearDown(client.close);
      final provider = _AliasAdapter();
      final matches = await client.searchMatches(
        [provider],
        const LyricQuery(
          title: '假贵族（The Guilt）',
          artist: '门尼',
          durationMs: 220000,
        ),
      );
      expect(provider.queries, ['假贵族(The Guilt) 门尼', '假贵族 门尼']);
      expect(matches.first.candidate.id, '1');
      expect(matches.first.eligible, isTrue);
      expect(matches.last.eligible, isFalse);
    },
  );

  test(
    'finds a live recording using a shorter query and verifies its suffix',
    () async {
      final client = LyricLookup();
      addTearDown(client.close);
      final provider = _AliasAdapter();
      final matches = await client.searchMatches(
        [provider],
        const LyricQuery(
          title: '假贵族（The Guilt） (Live)',
          artist: '门尼',
          durationMs: 220000,
        ),
      );
      expect(provider.queries, ['假贵族(The Guilt) (Live) 门尼', '假贵族 门尼']);
      expect(matches.first.candidate.id, '2');
      expect(matches.first.eligible, isTrue);
      expect(matches.last.reason, '录音版本不同');
    },
  );

  test('retries with the full duet and preserves catalogue spelling', () async {
    final client = LyricLookup();
    addTearDown(client.close);
    const duet = LyricQuery(
      title: 'Afterglow',
      artist: 'Mira / June',
      durationMs: 200000,
    );
    final provider = _SearchAdapter(LyricSource.kugou, (query) {
      if (query.keyword != 'Afterglow Mira / June') return [];
      return const [
        LyricCandidate(
          source: LyricSource.kugou,
          id: 'duet',
          title: 'Afterglow',
          artist: 'Mira / June',
          durationMs: 200000,
        ),
      ];
    });
    final match = (await client.searchMatches([provider], duet)).single;
    expect(match.eligible, isTrue);
    expect(provider.queries.map((q) => q.keyword), [
      'Afterglow Mira',
      'Afterglow Mira / June',
    ]);
  });

  test('AMLL retries the other verified platform ID after a miss', () async {
    final client = LyricLookup();
    addTearDown(client.close);
    final amll = _SearchAdapter(LyricSource.amll, (query) {
      if (query.recording != (source: LyricSource.qq, id: '1')) return [];
      return const [
        LyricCandidate(
          source: LyricSource.amll,
          id: 'ttml',
          title: 'Light',
          artist: 'J',
          recordingIds: {
            LyricSource.qq: {'1'},
          },
        ),
      ];
    });
    final matches = await client.searchMatches([
      _Adapter(LyricSource.netease, null),
      _Adapter(LyricSource.qq, null),
      amll,
    ], track);
    final match = matches.singleWhere((m) => m.candidate.id == 'ttml');
    expect(match.eligible, isTrue);
    expect(amll.queries.map((q) => q.recording), [
      null,
      (source: LyricSource.netease, id: '1'),
      (source: LyricSource.qq, id: '1'),
    ]);
  });

  test(
    'no HTTP, host changes, nonstandard ports, credentials, or cookies',
    () async {
      final http = SourceHttp({'source.invalid'});
      addTearDown(http.close);
      for (final url in [
        'http://source.invalid',
        'https://user@source.invalid',
        'https://source.invalid.evil.com',
        'https://sub.source.invalid',
        'https://source.invalid:8080',
        'https://source.invalid/path#fragment',
        'https://127.0.0.1',
        'file:///private/music',
      ]) {
        await expectLater(http.request(Uri.parse(url)), throwsFormatException);
      }
      for (final name in ['Cookie', 'Authorization', 'Host']) {
        await expectLater(
          http.request(
            Uri.https('source.invalid', '/'),
            headers: {name: 'private'},
          ),
          throwsFormatException,
        );
      }
    },
  );
  test('a timeout and a bad response do not hide healthy sources', () async {
    final slow = Completer<void>();
    final client = LyricLookup(timeout: const Duration(milliseconds: 40));
    addTearDown(client.close);
    final rows = await client.search([
      _Adapter(LyricSource.netease, null, delay: slow),
      _Adapter(LyricSource.qq, null, fail: true),
      _Adapter(LyricSource.soda, null),
    ], track);
    slow.complete();
    expect(rows.map((row) => row.id), ['1', '2']);
    expect(client.failures, {
      LyricSource.netease: '请求超时',
      LyricSource.qq: '响应格式异常',
    });
  });
  test(
    'stale answers are discarded after close and never trigger a fetch',
    () async {
      final slow = Completer<void>();
      final client = LyricLookup();
      final p = _Adapter(LyricSource.kugou, null, delay: slow);
      final pending = client.search([p], track);
      client.close();
      slow.complete();
      expect(await pending, isEmpty);
      expect(await client.search([p], track), isEmpty);
      expect(
        await client.fetch(
          p,
          const LyricCandidate(source: LyricSource.kugou, id: '1', title: 't'),
        ),
        isNull,
      );
      expect(p.fetches, 0);
    },
  );
  test(
    'compare valid candidates and prefer usable synchronized translated result',
    () async {
      final client = LyricLookup();
      addTearDown(client.close);
      const valid = '[00:01]a\n[00:02]b';
      final providers = [
        _Adapter(
          LyricSource.netease,
          const LyricPayload(text: '[00:01]a\n[12:00]b'),
        ),
        _Adapter(LyricSource.qq, const LyricPayload(instrumental: true)),
        _Adapter(LyricSource.soda, const LyricPayload(text: 'a\nb')),
        _Adapter(LyricSource.lrclib, const LyricPayload(text: valid)),
        _Adapter(
          LyricSource.kugou,
          const LyricPayload(text: valid, translation: '[00:01]甲\n[00:02]乙'),
        ),
      ];
      final rows = await client.search(providers, track);
      final result = await resolveLyrics(
        client,
        {for (final p in providers) p.source: p},
        rankLyrics(track, rows),
        track.durationMs,
      );
      expect(result?.match.candidate.source, LyricSource.kugou);
      expect(result?.timeline.lines.first.translation, '甲');
      expect(providers.every((p) => p.fetches == 2), isTrue);
    },
  );
}
