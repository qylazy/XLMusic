import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/unified_music.dart';

class _Player extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = items;
    await jump(start);
  }

  @override
  Future<void> jump(int index) async {
    this.index = index;
    updateDuration(current!.durationMs);
  }

  void updateDuration(int ms) {
    duration = Duration(milliseconds: ms);
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async => position.value = value;
  @override
  Future<void> setVolume(double value) async => volume = value;
}

LibraryTrack _track(String title, {int ms = 200000, String artist = '声部'}) =>
    LibraryTrack(
      path: '/private/local/$title.mp3',
      title: title,
      artist: artist,
      album: '录音',
      durationMs: ms,
    );

class _Source implements LyricProvider {
  _Source([this.source = LyricSource.qq, this.album = '录音']);
  @override
  final LyricSource source;
  final String album;
  @override
  Set<String> get hosts => const {'example.invalid'};
  final queries = <LyricQuery>[];
  final fetches = <String>[];
  Completer<void>? slow;
  Completer<void>? searchGate;
  bool failed = false;

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async {
    queries.add(query);
    if (searchGate != null) await searchGate!.future;
    if (failed) throw const FormatException('private lookup must stay hidden');
    return [
      LyricCandidate(
        source: source,
        id: queries.length.toString(),
        title: query.title,
        artist: '声部',
        album: album,
        durationMs: 200000,
        extra: const {'key': 'transient'},
      ),
    ];
  }

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async {
    fetches.add(candidate.id);
    if (source == LyricSource.soda) {
      return const LyricPayload(
        text: '[00:01]初夏\n[00:05]第二句',
        wordTimings: {
          1000: [
            LyricWord(text: '初', startMs: 1000, endMs: 1420),
            LyricWord(text: '夏', startMs: 1490, endMs: 2600),
          ],
        },
      );
    }
    if (candidate.title == '慢') await slow?.future;
    return LyricPayload(text: '[00:01]${candidate.title}\n[00:05]第二句');
  }
}

void main() {
  late _Player deck;
  late _Source provider;
  late LyricsController lyrics;
  const source = LyricSource.qq;
  void prepare([_Source? more, bool progressive = false]) {
    deck = _Player();
    provider = _Source();
    lyrics = LyricsController(
      deck,
      providers: [provider, ?more],
      progressive: progressive,
      debounce: const Duration(milliseconds: 50),
    );
    addTearDown(() {
      lyrics.dispose();
      deck.dispose();
    });
  }

  Future<void> resolve(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
  }

  testWidgets(
    'phone displays verified lyrics while another source waits, then upgrades once',
    (tester) async {
      final delayed = _Source(LyricSource.soda)..searchGate = Completer<void>();
      prepare(delayed, true);
      await lyrics.install([source, delayed.source]);
      await deck.open([_track('初夏')], 0);
      await resolve(tester);
      expect(lyrics.busy, isTrue);
      expect(lyrics.lines.first.text, '初夏');
      expect(lyrics.selected?.candidate.source, source);
      expect(lyrics.manual, isFalse);
      delayed.searchGate!.complete();
      await tester.pump();
      expect(lyrics.busy, isFalse);
      expect(lyrics.selected?.candidate.source, delayed.source);
      expect(lyrics.lines.first.words, hasLength(2));
      expect(provider.fetches, ['1']);
      expect(delayed.fetches, ['1']);
    },
  );

  testWidgets('a late mobile preview cannot replace a newer track', (
    tester,
  ) async {
    final delayed = _Source(LyricSource.soda)..searchGate = Completer<void>();
    prepare(delayed, true);
    provider.slow = Completer<void>();
    await lyrics.install([source, delayed.source]);
    await deck.open([_track('慢'), _track('新歌')], 0);
    await resolve(tester);
    await deck.jump(1);
    await resolve(tester);
    expect(lyrics.lines.first.text, '新歌');
    provider.slow!.complete();
    await tester.pump();
    expect(lyrics.lines.first.text, '新歌');
    delayed.searchGate!.complete();
    await tester.pump();
    expect(lyrics.selected?.candidate.title, '新歌');
  });

  testWidgets(
    'warms only the next song and replays cached lyrics without debounce',
    (tester) async {
      prepare();
      await lyrics.install([source]);
      await deck.open([_track('春'), _track('夏'), _track('秋')], 0);
      await deck.toggle();
      await resolve(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(provider.queries.map((q) => q.title), ['春', '夏']);
      expect(lyrics.lines.first.text, '春');
      expect(lyrics.busy, isFalse);
      await deck.toggle();
      await deck.jump(1);
      await tester.pump();
      expect(lyrics.lines.first.text, '夏');
      expect(lyrics.timingLabel(lyrics.candidates.single), isNotNull);
      await deck.jump(0);
      await tester.pump();
      expect(lyrics.cached, isTrue);
      expect(lyrics.lines.first.text, '春');
      expect(provider.fetches, hasLength(2));
    },
  );

  testWidgets('promotes in-flight lyrics and drops obsolete queue previews', (
    tester,
  ) async {
    prepare();
    await lyrics.install([source]);
    provider.slow = Completer<void>();
    await deck.open([_track('春'), _track('慢')], 0);
    await deck.toggle();
    await resolve(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(provider.fetches, hasLength(2));
    await deck.playNext(_track('插播'));
    await tester.pump(const Duration(seconds: 1));
    await deck.jump(1);
    await tester.pump();
    expect(lyrics.lines.first.text, '插播');
    await tester.pump(const Duration(seconds: 1));
    await deck.jump(2);
    await resolve(tester);
    expect(lyrics.busy, isTrue);
    provider.slow!.complete();
    await tester.pump();
    expect(lyrics.lines.first.text, '慢');
    expect(provider.queries.map((q) => q.title), ['春', '慢', '插播', '慢']);
  });

  test(
    'cloud lyrics survive restart with new handles and corrected duration',
    () async {
      final dir = await Directory.systemTemp.createTemp('xl-lyrics-restart');
      addTearDown(() => dir.delete(recursive: true));
      Future<void> run(String account, bool hit, int duration) async {
        final player = _Player();
        final api = _Source();
        final controller = LyricsController(
          player,
          root: dir,
          providers: [api],
          debounce: Duration.zero,
        );
        try {
          await controller.initialized;
          if (!controller.installed(source)) await controller.install([source]);
          final finished = Completer<void>();
          controller.addListener(() {
            if (!controller.busy && !finished.isCompleted) finished.complete();
          });
          await player.open([
            TransientTrack(
              owner: Object(),
              title: '初夏',
              artist: '声部',
              album: '录音',
              historyAccount: account,
              durationMs: duration,
              musicRow: const CloudMusicRow((
                platform: AccountPlatform.qq,
                web: false,
              ), AccountItem('001SampleMid01', '初夏', '声部')),
              resolve: (_) => throw StateError('no audio needed'),
            ),
          ], 0);
          await finished.future.timeout(const Duration(seconds: 5));
          expect(controller.lines, isNotEmpty);
          expect(controller.cached, hit);
          expect(api.queries.isEmpty, hit);
          expect(api.fetches.isEmpty, hit);
        } finally {
          controller.dispose();
          player.dispose();
        }
      }

      await run('a', false, 200000);
      await run('a', true, 200040);
      await run('b', false, 200040);
    },
  );

  testWidgets('passes the public QQ MID from a verified cloud row', (
    tester,
  ) async {
    prepare();
    await lyrics.install([source]);
    final track = TransientTrack(
      owner: Object(),
      title: '初夏',
      artist: '声部',
      album: '录音',
      durationMs: 200000,
      musicRow: const CloudMusicRow(
        (platform: AccountPlatform.qq, web: true),
        AccountItem(
          'https://y.qq.com/n/ryqq_v2/songDetail/001SampleMid01',
          '初夏',
          '声部',
        ),
      ),
      resolve: (_) => throw StateError('the lyric lookup cannot open audio'),
    );
    await deck.open([track], 0);
    await resolve(tester);
    expect(provider.queries.single.recording, (
      source: source,
      id: '001SampleMid01',
    ));
    expect(lyrics.lines, isNotEmpty);
  });

  testWidgets(
    'verified word timing wins over preferred lines, with shared lyric offset',
    (tester) async {
      final extra = _Source(LyricSource.soda);
      prepare(extra);
      await lyrics.install([source, extra.source]);
      await lyrics.setPreferredSource(source);
      await deck.open([_track('初夏'), _track('冬')], 0);
      await resolve(tester);
      expect(lyrics.selected!.candidate.source, extra.source);
      await lyrics.setOffset(500);
      expect(lyrics.activeIndex(const Duration(milliseconds: 1250)), -1);
      expect(lyrics.activeIndex(const Duration(milliseconds: 1500)), 0);
      expect(lyrics.playbackTimeFor(lyrics.lines.first).inMilliseconds, 1500);

      extra.failed = true;
      await deck.jump(1);
      await resolve(tester);
      expect(lyrics.selected!.candidate.source, source);
    },
  );

  testWidgets(
    'upgrade cached lines when a word source is added, keep pins and allow switching without IO',
    (tester) async {
      final extra = _Source(LyricSource.soda);
      prepare(extra);
      await lyrics.install([source]);
      await deck.open([_track('初夏'), _track('冬')], 0);
      await resolve(tester);
      expect(lyrics.timingLabel(lyrics.selected!), '逐行');
      await lyrics.install([extra.source]);
      await resolve(tester);
      expect(lyrics.selected!.candidate.source, extra.source);
      expect(lyrics.showWords, isTrue);
      expect(lyrics.lines.first.words.last.startMs, 1490);
      expect(
        lyrics.candidates.map(lyrics.timingLabel),
        containsAll(['逐词', '逐行']),
      );
      await lyrics.setDisplay(words: false);
      expect(lyrics.showWords, isFalse);
      expect(lyrics.wordSynced, isTrue);
      await lyrics.setDisplay(words: true);
      expect(lyrics.showWords, isTrue);
      expect(extra.fetches, hasLength(1));
      await deck.jump(1);
      await deck.jump(0);
      await resolve(tester);
      expect(lyrics.cached, isTrue);
      expect(lyrics.showWords, isTrue);
      expect(extra.fetches, hasLength(1));
      await lyrics.search('', source: source);
      await lyrics.choose(lyrics.candidates.single);
      expect(lyrics.manual, isTrue);
      expect(lyrics.wordSynced, isFalse);
      await lyrics.setEnabled(extra.source, false);
      await lyrics.setEnabled(extra.source, true);
      await resolve(tester);
      expect(lyrics.selected!.candidate.source, source);
      expect(lyrics.cached, isTrue);
      expect(extra.fetches, hasLength(1));
    },
  );

  testWidgets(
    'a title-only plugin request never guesses a singer but allows a manual pin',
    (tester) async {
      prepare(null, true);
      await lyrics.install([source]);
      await deck.open([_track('Prelude', artist: ''), _track('第二首')], 0);
      await resolve(tester);
      expect(lyrics.candidates, isNotEmpty);
      expect(lyrics.lines, isEmpty);
      expect(provider.fetches, isEmpty);
      await lyrics.choose(lyrics.candidates.first);
      expect(lyrics.lines.first.text, 'Prelude');
      await deck.jump(1);
      await resolve(tester);
      await deck.jump(0);
      await resolve(tester);
      expect(lyrics.manual, isTrue);
      expect(lyrics.cached, isTrue);
      expect(lyrics.lines.first.text, 'Prelude');
      await lyrics.rematch();
      expect(lyrics.lines, isEmpty);
      expect(lyrics.manual, isFalse);
    },
  );

  testWidgets('opt in, cached replay, manual pin and explicit reset', (
    tester,
  ) async {
    prepare();
    await lyrics.initialized;
    await deck.open([_track('东'), _track('西')], 0);
    await resolve(tester);
    expect(provider.queries, isEmpty);
    await lyrics.install([source]);
    await resolve(tester);
    expect(lyrics.lines.first.text, '东');
    expect(lyrics.activeIndex(const Duration(seconds: 5)), 1);
    expect(lyrics.cached, isFalse);
    expect(lyrics.manual, isFalse);
    await lyrics.search('手选', source: source);
    expect(lyrics.lines.first.text, '东');
    expect(lyrics.candidates.single.eligible, isFalse);
    await lyrics.choose(lyrics.candidates.single);
    expect(lyrics.manual, isTrue);
    await deck.jump(1);
    expect(lyrics.lines, isEmpty);
    await resolve(tester);
    expect(lyrics.lines.first.text, '西');
    await deck.jump(0);
    await resolve(tester);
    expect(lyrics.cached, isTrue);
    expect(lyrics.manual, isTrue);
    expect(lyrics.lines.first.text, '手选');
    expect(lyrics.selected!.candidate.extra, isEmpty);
    expect(provider.queries, hasLength(3));
    await lyrics.rematch();
    expect(lyrics.manual, isFalse);
    expect(lyrics.lines.first.text, '东');
    await lyrics.setEnabled(source, false);
    await resolve(tester);
    expect(lyrics.lines, isEmpty);
    expect(provider.queries, hasLength(4));
    await lyrics.setEnabled(source, true);
    await resolve(tester);
    expect(lyrics.cached, isTrue);
    await lyrics.uninstall(source);
    expect(lyrics.installed(source), isFalse);
    expect(lyrics.lines, isEmpty);
    await lyrics.install([source]);
    await resolve(tester);
    expect(lyrics.cached, isFalse);
    expect(provider.queries, hasLength(5));
  });

  testWidgets(
    'debounce skips and discard late fetches and stale manual choices',
    (tester) async {
      prepare();
      await lyrics.install([source]);
      provider.slow = Completer<void>();
      await deck.open([_track('快'), _track('慢'), _track('跳过')], 2);
      await deck.jump(1);
      await resolve(tester);
      expect(provider.queries.single.title, '慢');
      expect(lyrics.busy, isTrue);
      final old = lyrics.candidates.single;
      await deck.jump(0);
      await resolve(tester);
      expect(lyrics.lines.first.text, '快');
      provider.slow!.complete();
      await lyrics.choose(old);
      await deck.toggle();
      await deck.seek(const Duration(seconds: 18));
      await resolve(tester);
      expect(lyrics.lines.first.text, '快');
      expect(lyrics.busy, isFalse);
      expect(provider.fetches, hasLength(2));
    },
  );

  testWidgets(
    'rechecks the provisional lyrics and chooses verified words when duration arrives',
    (tester) async {
      final extra = _Source(LyricSource.soda, '');
      prepare(extra);
      await lyrics.install([source, extra.source]);
      await deck.open([_track('声部 - 新歌', artist: '', ms: 0)], 0);
      await resolve(tester);
      expect(lyrics.selected?.eligible, isFalse);
      expect(lyrics.selected!.candidate.source, source);
      expect(lyrics.lines, isNotEmpty);
      expect(provider.queries.single.keyword, '新歌 声部');
      deck.updateDuration(200001);
      await resolve(tester);
      expect(lyrics.selected?.eligible, isTrue);
      expect(lyrics.selected!.candidate.source, extra.source);
      expect(lyrics.wordSynced, isTrue);
      deck.updateDuration(200002);
      await resolve(tester);
      expect(provider.queries.map((query) => query.durationMs), [0, 200001]);
      expect(provider.fetches, hasLength(2));
    },
  );

  testWidgets('reject path-like tags and never leak a private failure', (
    tester,
  ) async {
    prepare();
    await lyrics.install([source]);
    await deck.open([_track('/Users/private/file.mp3'), _track('云')], 0);
    await resolve(tester);
    await lyrics.search(r'C:\Users\file.wav');
    await lyrics.search('https://local.invalid/record');
    expect(provider.queries, isEmpty);
    provider.failed = true;
    await deck.jump(1);
    await resolve(tester);
    expect(lyrics.failures[source], isNot(contains('private')));
    expect(lyrics.failures, hasLength(1));
    expect(lyrics.busy, isFalse);
    provider.failed = false;
    await lyrics.rematch();
    expect(lyrics.lines.first.text, '云');
    expect(lyrics.failures, isEmpty);
  });
}
