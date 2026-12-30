import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/desktop_platform.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/ai/ai_connections.dart';
import 'package:xl_music/src/cloud_library.dart';
import 'package:xl_music/src/cloud_playback.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/plugin_registry.dart';
import 'package:xl_music/src/sense/book.dart';
import 'package:xl_music/src/sense/controller.dart';
import 'package:xl_music/src/sense/budget.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/recommend.dart';
import 'package:xl_music/src/sense/profile.dart';
import 'package:xl_music/src/sources.dart';
import 'package:xl_music/src/unified_music.dart';

final class _Library extends Fake implements Library {
  final tracks = <LibraryTrack>[];
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => tracks.skip(offset).take(limit).toList();
}

// Only the output device is stubbed. Selections, seeks, queue mutations and
// ownership checks all go through the desktop playback engine.
final class _Output extends Fake implements PlaybackOutput {
  final loaded = <String>[];
  @override
  Stream<({int source, Duration time})> get clock => const Stream.empty();
  @override
  Stream<({int source, bool failed})> get endings => const Stream.empty();
  @override
  Future<Duration?> load(
    String path,
    int source, {
    required bool Function() cancelled,
  }) async {
    loaded.add(path);
    return const Duration(minutes: 3);
  }

  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> seek(Duration time) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

final class _Platform extends Fake
    implements
        QrAccountProvider,
        QrStreamProvider,
        QrSearchProvider,
        QrRecommendationsProvider,
        QrDailyProvider {
  int suggestions = 0;
  bool personalized = true;
  List<AccountItem> suggestedSongs = const [];
  Future<void> Function()? duringSuggestions;
  @override
  Future<AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    suggestions++;
    await duringSuggestions?.call();
    return AccountPage(
      [
        if (suggestedSongs.isNotEmpty)
          const AccountItem('921', '平台精选 · 轻快', ''),
        const AccountItem('925', '今日推荐', ''),
      ],
      null,
      personalized: personalized,
    );
  }

  final pages = <String?>[];
  final feedOffsets = <int>[];
  AccountPage Function(int offset)? feed;
  @override
  Future<AccountPage> daily(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    feedOffsets.add(offset);
    return feed?.call(offset) ?? AccountPage([], null);
  }

  final searches = <String>[];
  final offsets = <int>[];
  bool paged = false;
  bool searchFails = false;
  String account = 'first';
  @override
  final methods = const {'app': 'App'};
  @override
  final hosts = const ['example.invalid'];
  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'test',
        interval: const Duration(milliseconds: 1),
      );
  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: 'test-credential');
  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => AccountProfile(account, '测试账号');
  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    pages.add(playlistId);
    if (playlistId == '921') return AccountPage(suggestedSongs, null);
    return AccountPage([
      if (playlistId == null)
        const AccountItem('41', '我的云歌单', '')
      else
        const AccountItem('42', '云端单曲', '云歌手', durationMs: 180000),
    ], null);
  }

  @override
  Future<AccountPage> searchTracks(
    String? credential,
    String query,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    searches.add(query);
    if (searchFails) throw TimeoutException('fixture search');
    if (paged) {
      offsets.add(offset);
      return AccountPage([
        for (var i = 0; i < limit; i++)
          AccountItem(
            '${offset + i + 100}',
            '夜曲 ${offset == 0 ? i % 7 : offset + i}',
            query,
            durationMs: 181000,
          ),
      ], offset + limit);
    }
    return AccountPage([
      if (query == '艾热 星球坠落') ...[
        const AccountItem('500', '星球坠落', '艾热', versionUnavailable: true),
        const AccountItem('501', '星球坠落', '其他人'),
        const AccountItem('502', '星球坠落 (Live)', '艾热'),
        const AccountItem('503', '星球坠落 (伴奏)', '艾热'),
        const AccountItem('504', '星球坠落', '艾热、李佳隆'),
      ],
      if (query == '王以太 目不转睛') const AccountItem('505', '目不转睛', '王以太'),
      if (query == '薛之谦')
        for (var i = 0; i < 8; i++)
          AccountItem('${i + 80}', '搜索曲目 $i', query, durationMs: 181000),
      if (query == '林宥嘉') ...[
        const AccountItem('89', '说谎', '林宥嘉'),
        const AccountItem('90', '致林宥嘉', '其他歌手'),
      ],
    ], null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final root = File('Cargo.toml').existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  final target =
      Platform.environment['CARGO_TARGET_DIR'] ?? p.join(root.path, 'target');
  final worker = p.join(
    Platform.environment['XL_TEST_BUNDLE_DIR'] ?? p.join(target, 'debug'),
    Platform.isWindows ? 'xl-source-worker.exe' : 'xl-source-worker',
  );
  final bundle = File(
    p.join(
      root.path,
      'apps',
      'xl_music',
      'assets',
      'plugins',
      'sense.xlplugin',
    ),
  );
  late Directory dir;
  late _Library library;
  late _Output output;
  late _Platform platform;
  late AccountController accounts;
  late SourceStore sources;
  late SourceInfo package;
  late PluginRegistry registry;
  late CollectionStore store;
  late PlaybackDeck deck;
  late CloudLibrary cloud;
  late CloudPlayback player;
  late SenseController sense;

  Future<void> startSense({AiConnections? ai}) async {
    cloud = CloudLibrary(accounts, plugins: registry);
    sense = SenseController(dir, store, cloud, player, registry, ai);
    await sense.load(store.load());
    expect(sense.ready, isTrue, reason: sense.notice);
    sense.select(registry.recommender(package.id)!);
  }

  Future<List<String>> useModel(
    String reply, {
    String? retryReply,
    int? failAt,
    String Function(int)? review,
    String? dialogueReply,
    Future<void> Function(int, bool)? duringRequest,
  }) async {
    final prompts = <String>[];
    String? secret;
    final ai = AiConnections(
      root: dir,
      nativeCall: (method, args) async {
        if (method == 'aiSecretWrite') secret = args['value'] as String;
        if (method == 'aiSecretRead') return secret;
        return null;
      },
      transport: (request) async {
        final json = jsonDecode(request.body!);
        prompts.add(json['messages'].single['content'] as String);
        await duringRequest?.call(
          prompts.length,
          prompts.last.contains('"reports":'),
        );
        if (prompts.length == failAt) return const AiReply(503);
        return AiReply(
          200,
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content':
                      dialogueReply != null &&
                          prompts.last.contains('"dialogue":')
                      ? dialogueReply
                      : review != null && prompts.last.contains('"reports":')
                      ? review(
                          prompts.where((p) => p.contains('"reports":')).length,
                        )
                      : prompts.length > 1
                      ? retryReply ?? reply
                      : reply,
                },
              },
            ],
            'usage': {'total_tokens': 307},
          }),
        );
      },
    );
    addTearDown(ai.dispose);
    await ai.save(AiProvider.deepseek, apiKey: 'test-model-key');
    sense.dispose();
    cloud.dispose();
    await startSense(ai: ai);
    return prompts;
  }

  Future<void> connect() async {
    const qq = AccountPlatform.qq;
    await accounts.install(qq);
    await accounts.setEnabled(qq, true);
    await accounts.startQrLogin(qq);
    expect(sense.connected, isTrue);
  }

  LibraryTrack song(int i) => LibraryTrack(
    path: p.join(dir.path, '$i.wav'),
    title: '曲目 $i',
    artist: '歌手 ${i % 6}',
    album: i.isEven ? 'Jazz' : 'Rock',
    durationMs: 180000,
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xl-sense-controller-');
    sources = SourceStore(dir, workerPath: worker);
    registry = PluginRegistry(sources);
    package = await sources.inspect(bundle);
    await sources.install(package);
    library = _Library();
    library.tracks.addAll(List.generate(18, song));
    for (final row in library.tracks) {
      await File(row.path).create();
    }
    platform = _Platform();
    accounts = AccountController.withDependencies(
      qrProviders: {AccountPlatform.qq: platform},
      nativeCall: (_, _) async => null,
    );
    output = _Output();
    deck = PlaybackDeck(output);
    player = CloudPlayback(deck, accounts, plugins: registry);
    store = CollectionStore(
      dir,
      deck,
      library,
      historyAccount: player.historyAccount,
    );
    await startSense();
  });

  tearDown(() async {
    await sense.flush();
    sense.dispose();
    await store.refresh();
    store.dispose();
    player.dispose();
    deck.dispose();
    await deck.closed;
    cloud.dispose();
    registry.dispose();
    accounts.dispose();
    await dir.delete(recursive: true);
  });

  test('desktop exit drains a queued favorite and its resulting memory exactly once', () async {
    await sense.memory.setEnabled(true);
    final track = library.tracks.first;
    final favorite = store.toggleFavorite(track);
    // Quit while the collection is still waiting for disk.
    await sense.flush();
    expect(store.isFavorite(track), isTrue);
    final onDisk = jsonDecode(
      await File(p.join(dir.path, 'sense-memory.json')).readAsString(),
    ) as Map;
    expect(onDisk['events'], hasLength(1));
    await favorite;
    sense.dispose();
    cloud.dispose();
    await startSense();
    expect(sense.memory.events.single.id, senseTrackId(track));
    expect(sense.memory.events.single.reason, 'favorite');
    final unlike = store.toggleFavorite(track);
    await sense.flush();
    await unlike;
    sense.dispose();
    cloud.dispose();
    await startSense();
    expect(sense.memory.events.single.reason, 'unfavorite');
    expect(sense.budget.calls, 0);
  });

  test(
    'only current playlist membership supports a taste across restarts',
    () async {
      await sense.memory.setEnabled(true);
      final track = library.tracks.first;
      await store.createPlaylist('First');
      await store.createPlaylist('Second');
      final first = store.playlists.first.id;
      final second = store.playlists.last.id;
      await store.addToPlaylist(first, track);
      await store.addToPlaylist(second, track);
      await store.removeFromPlaylist(first, track);
      await sense.flush();
      expect(sense.journal.observing?.artist, track.artist);
      expect(sense.journal.observing?.support.playlists, isTrue);
      expect(sense.journal.observing?.support.picks, isFalse);
      expect(sense.preferenceHistory.single.reason, 'playlist');
      expect(sense.memory.week.localPicks, 0);
      await store.deletePlaylist(second);
      await sense.flush();
      expect(sense.journal.observing, isNull);
      expect(sense.memory.events.single.reason, 'playlist');
      expect(sense.preferenceHistory, isEmpty);
      sense.dispose();
      cloud.dispose();
      await startSense();
      expect(sense.journal.observing, isNull);
      await store.addToPlaylist(first, track);
      await sense.flush();
      expect(sense.journal.observing?.artist, track.artist);
      await store.removeFromPlaylist(first, track);
      await sense.flush();
      expect(sense.journal.observing, isNull);
    },
  );

  test('a favorite removed while learning is off cannot keep voting', () async {
    await sense.memory.setEnabled(true);
    final track = library.tracks.first;
    await store.toggleFavorite(track);
    await sense.flush();
    expect(sense.journal.observing?.artist, track.artist);
    expect(sense.journal.observing?.support.favorites, isTrue);
    expect(sense.journal.observing?.support.picks, isFalse);
    await sense.memory.setEnabled(false);
    await store.toggleFavorite(track);
    await sense.memory.setEnabled(true);
    await sense.flush();
    expect(sense.memory.events.single.reason, 'favorite');
    expect(sense.preferenceHistory, isEmpty);
    expect(sense.journal.observing, isNull);
  });

  test('response hints report activity without leaking raw output or changing completed results', () {
    final flow = SenseActivity('', false)
      ..step('选歌')
      ..accepted();
    expect(flow.responseHint, contains('已接收'));
    flow.receive('敏感内容');
    expect(flow.responseHint, contains('4'));
    expect(flow.responseHint, isNot(contains('敏感')));
    flow.step('校验');
    expect(flow.responseHint, isEmpty);
    flow.finish(5);
    flow.receive('late');
    flow.step('过期步骤');
    expect(flow.responseHint, isEmpty);
    expect(flow.status, contains('5'));
    expect(flow.steps, ['选歌', '校验']);
  });

  test('profile snapshot survives playback, new answers and undo through review and disk reload', () async {
    final prompts = await useModel(
      '{"axes":[]}',
      review: (_) => '{"status":"draft","summary":"喜欢节奏变化","next":"多听爵士","findings":["E1"]}',
      duringRequest: (i, review) async {
        if (i == 1) {
          await deck.open(library.tracks.take(3).toList(), 0);
          await store.toggleFavorite(library.tracks.first);
          await sense.answerLearning(
            sense.pendingQuestion!,
            -1,
            written: '途中新增的长期回答',
          );
          await sense.journal.flush();
        } else if (i == 2) {
          await deck.open([library.tracks[1]], 0);
          sense.askNow();
          await sense.answerLearning(
            sense.pendingQuestion!,
            -1,
            written: '本轮撤销',
          );
          await sense.forgetAnswer(sense.interactions.current.first);
        } else if (review) {
          sense.askNow();
          await sense.answerLearning(
            sense.pendingQuestion!,
            -1,
            written: '复核期间回答',
            scope: LearningScope.permanent,
          );
        }
      },
    );
    await connect();
    await sense.memory.setEnabled(true);
    await sense.configureInteractions(LearningFrequency.deep);
    await sense.budget.setLimit(SenseBudget.unlimited);
    sense.askNow();
    await sense.answerLearning(
      sense.pendingQuestion!,
      -1,
      written: '原有回答',
      scope: LearningScope.permanent,
    );
    final snapshot = sense.captureProfile();
    final sample = portraitSample([
      for (var i = 0; i < 1155; i++)
        SenseSong(
          id: 'local:$i',
          title: 'Song $i',
          artist: 'Singer ${i % 8}',
          favorite: true,
          tags: const ['爵士'],
        ),
    ], null);
    final request = portraitRequest(
      File(portraitAsset).readAsStringSync(),
      sample,
      english: false,
      available: 999999,
      allowLargeInput: true,
      named: true,
      answers: sense.profileAnswers,
    );
    final reply = await sense.analyzeProfile(
      request,
      AccountOperation(),
      senseTarget(sense.ai!),
      valid: () => snapshot.validFor(sense),
    );
    expect(prompts.length, greaterThan(3));
    expect(prompts.join(), contains('原有回答'));
    expect(prompts.join(), isNot(contains('途中新增')));
    expect(prompts.join(), isNot(contains('复核期间回答')));
    expect(prompts.where((p) => p.contains('"reports":')), hasLength(1));
    final result = parsePortrait(reply, request);
    expect(snapshot.validFor(sense), isTrue);
    await sense.journal.confirm(
      result.notes,
      portrait: result.summary,
      axes: result.axes,
    );
    await sense.memory.flush();
    await sense.journal.flush();
    sense.dispose();
    cloud.dispose();
    await startSense();
    expect(sense.journal.portrait, '喜欢节奏变化');
    expect(sense.interactions.current, hasLength(3));
    expect(sense.profileAnswers.toString(), contains('复核期间回答'));
  });

  test('withdrawal of captured evidence, privacy reset and account change invalidate snapshots', () async {
    await connect();
    await sense.memory.setEnabled(true);
    sense.askNow();
    await sense.answerLearning(
      sense.pendingQuestion!,
      -1,
      written: '原有回答',
      scope: LearningScope.permanent,
    );
    var snapshot = sense.captureProfile();
    await sense.reviseAnswer(
      sense.interactions.current.first,
      '修改回答',
      LearningScope.permanent,
    );
    expect(snapshot.validFor(sense), isFalse);
    snapshot = sense.captureProfile();
    await sense.forgetAnswer(sense.interactions.current.first);
    expect(snapshot.validFor(sense), isFalse);
    snapshot = sense.captureProfile();
    await sense.memory.clear();
    expect(snapshot.validFor(sense), isFalse);
    snapshot = sense.captureProfile();
    await accounts.logout(AccountPlatform.qq);
    platform.account = 'second';
    await accounts.startQrLogin(AccountPlatform.qq);
    expect(snapshot.validFor(sense), isFalse);
  });

  test('logout during a profile request stops subsequent batches and preserves existing profile', () async {
    final prompts = await useModel(
      '{"axes":[]}',
      duringRequest: (i, _) async {
        if (i == 1) await accounts.logout(AccountPlatform.qq);
      },
    );
    await connect();
    await sense.memory.setEnabled(true);
    await sense.budget.setLimit(SenseBudget.unlimited);
    await sense.journal.confirm([], portrait: '原画像');
    final snapshot = sense.captureProfile();
    final sample = portraitSample([
      for (var i = 0; i < 500; i++)
        SenseSong(
          id: 'local:$i',
          title: 'Song $i',
          artist: 'Singer ${i % 8}',
          favorite: true,
          tags: const ['爵士'],
        ),
    ], null);
    final request = portraitRequest(
      File(portraitAsset).readAsStringSync(),
      sample,
      english: false,
      available: 999999,
      allowLargeInput: true,
      named: true,
    );
    await expectLater(
      sense.analyzeProfile(
        request,
        AccountOperation(),
        senseTarget(sense.ai!),
        valid: () => snapshot.validFor(sense),
      ),
      throwsA(AiException.cancelled),
    );
    expect(prompts, hasLength(1));
    expect(sense.journal.portrait, '原画像');
  });

  test(
    'profile batches cover every record and meter the final review separately',
    () async {
      final prompts = await useModel(
        '{"axes":[]}',
        dialogueReply: '{"status":"draft","summary":"更重视节奏","next":"尝试轻快的爵士","question":"还有呢？"}',
        review: (_) => '{"status":"draft","summary":"收藏中有爵士","next":"尝试新风格","findings":["E1"]}',
      );
      await sense.budget.setLimit(SenseBudget.unlimited);
      final sample = portraitSample([
        for (var i = 0; i < 1172; i++)
          SenseSong(
            id: 'local:$i',
            title: 'Song $i',
            artist: 'Singer ${i % 8}',
            favorite: true,
            tags: const ['爵士'],
          ),
      ], null);
      final request = portraitRequest(
        File(portraitAsset).readAsStringSync(),
        sample,
        english: false,
        available: 999999,
        allowLargeInput: true,
        named: true,
      );
      final progress = SenseActivity('', false);
      final snapshots = <String>[];
      progress.addListener(() => snapshots.add(progress.detail));
      final reply = await sense.analyzeProfile(
        request,
        progress: progress,
        AccountOperation(),
        senseTarget(sense.ai!),
        valid: () => true,
      );
      expect(parsePortrait(reply, request).notes, hasLength(1));
      expect(prompts.length, greaterThan(2));
      expect(snapshots.first, contains('0/1172'));
      expect(snapshots, contains(contains('已分析 1172 条记录')));
      expect(progress.steps, contains('交叉复核各批结论'));
      expect(progress.status, contains('核对画像'));
      final payloads = prompts
          .map((p) => jsonDecode(p.split('\n').last) as Map)
          .toList();
      final review = payloads.removeLast();
      expect(review['reports'], hasLength(payloads.length));
      expect(
        payloads.expand((p) => (p['rows'] as Map).keys),
        orderedEquals(request.corpus.rows.keys),
      );
      final rows = sense.ai!.usage.rows;
      expect(rows, hasLength(prompts.length));
      expect(rows.first.purpose, AiPurpose.portrait);
      expect(rows.skip(1).map((r) => r.purpose), everyElement(AiPurpose.batch));
      var current = request;
      var draft = parsePortrait(reply, request);
      final initial = draft;
      final firstCount = prompts.length;
      for (var i = 1; i <= 4; i++) {
        current = current.followUp(draft, {'answer': '仅本轮回答$i'});
        final response = await sense.analyzeProfile(
          current,
          AccountOperation(),
          senseTarget(sense.ai!),
          valid: () => true,
          onStep: (_, _) => fail('follow-up restarted batching'),
        );
        expect(prompts, hasLength(firstCount + i));
        final wire = prompts.last;
        final data = jsonDecode(wire.split('\n').last) as Map;
        expect(
          data.keys,
          unorderedEquals([
            'lang',
            'summary',
            'next',
            'dimensions',
            'dialogue',
            'allowed',
          ]),
        );
        expect(data['dialogue']['answer'], '仅本轮回答$i');
        expect(data['summary'], draft.summary);
        expect(wire, isNot(contains('Song ')));
        expect(wire, isNot(contains('Singer ')));
        expect(wire, isNot(contains('仅本轮回答${i - 1}')));
        expect(sense.ai!.usage.rows.first.purpose, AiPurpose.dialogue);
        draft = parsePortrait(response, current);
        expect(draft.notes, initial.notes);
        expect(draft.evidence, initial.evidence);
        expect(draft.axes, initial.axes);
      }
    },
  );

  test('profile retry skips completed batches after a server outage', () async {
    final prompts = await useModel(
      '{"axes":[]}',
      failAt: 2,
      review: (n) => n == 1
          ? '{"findings":["E99999"]}'
          : '{"status":"draft","summary":"偏爱爵士","next":"探索","findings":["E1"]}',
    );
    await sense.budget.setLimit(SenseBudget.unlimited);
    final sample = portraitSample([
      for (var i = 0; i < 500; i++)
        SenseSong(
          id: 'local:$i',
          title: 'Song $i',
          artist: 'Singer ${i % 8}',
          favorite: true,
          tags: const ['爵士'],
        ),
    ], null);
    final request = portraitRequest(
      File(portraitAsset).readAsStringSync(),
      sample,
      english: false,
      available: 999999,
      allowLargeInput: true,
      named: true,
    );
    final saved = <Object, List<Object>>{};
    Future<String> run() => sense.analyzeProfile(
      request,
      AccountOperation(),
      senseTarget(sense.ai!),
      completed: saved,
      valid: () => true,
    );
    await expectLater(run(), throwsA(AiException.serverUnavailable));
    expect(saved, hasLength(1));
    await run();
    expect(prompts[2], prompts[1]);
    expect(prompts.where((p) => p == prompts.first), hasLength(1));
    expect(prompts.where((p) => p.contains('"reports":')), hasLength(2));
    expect(prompts.last, contains('上次输出未通过校验'));
  });

  test(
    'bundled ranker previews locally, including large catalogs without a model',
    () async {
      expect(package.id, 'org.xlmusic.sense');
      expect(
        package.permissions,
        unorderedEquals(['recommend.rank', 'ui.extend']),
      );
      expect(package.hosts, isEmpty);
      expect(sense.learning, isFalse);
      library.tracks.addAll([for (var i = 18; i < 512; i++) song(i)]);
      await store.refresh();
      await sense.generate(text: '想听爵士', useAi: true, limit: 12);
      expect(sense.results, hasLength(12), reason: sense.notice);
      expect(sense.results.map((p) => p.id).toSet(), hasLength(12));
      for (final pick in sense.results) {
        expect((pick.row as LocalMusicRow).track.album, 'Jazz');
        expect(pick.reason, isNotEmpty);
      }
      expect(sense.budget.calls, 0);
      expect(sense.generated, isTrue);
      expect(sense.busy, isFalse);
      expect(deck.tracks, isEmpty);
      expect(output.loaded, isEmpty);
      expect(platform.pages, isEmpty);
    },
  );

  for (final days in [1, 4, 5]) {
    test(
      'platform-only readiness after restart ($days active dates) preserves listening time',
      () async {
        sense.dispose();
        cloud.dispose();
        final now = DateTime.now();
        String day(int back) => DateTime(
          now.year,
          now.month,
          now.day - back,
        ).toIso8601String().substring(0, 10);
        await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
          jsonEncode({
            'version': 1,
            'enabled': true,
            'platformLearning': true,
            'events': [],
            'totals': [
              for (var i = 0; i < days; i++) ...[
                for (var n = 0; n < (i == 0 ? 120 : 20); n++)
                  [day(i), 'Artist $n', '上午', 'chosen', 1],
                [day(i), 'artist 1', '晚间', 'chosen', 2],
              ],
              [day(7), 'Passive', '上午', 'completed', 12],
              [day(8), 'Unknown', '上午', 'chosen', 1],
              [day(9), 'A & B', '上午', 'chosen', 1],
              [day(90), 'Expired', '上午', 'chosen', 1],
            ],
          }),
        );
        await startSense();
        expect(sense.journal.portrait, isEmpty);
        expect(sense.progress.platformArtistDays, days * 20);
        expect(sense.progress.ms, 0);
        expect(sense.progress.distinct, 0);
        expect(sense.mature, days == 5);
        expect(sense.canDaily, isFalse); // No automatic consent.
        expect(sense.budget.calls, 0);
        await sense.memory.setPlatformLearning(false);
        expect(sense.progress.platformArtistDays, 0);
        expect(sense.mature, isFalse);
        await sense.memory.setPlatformLearning(true);
        expect(sense.progress.platformArtistDays, 0);
      },
    );
  }

  test('weekly prompts use deliberate tracks and ignore skips, favorites and unknown origins', () async {
    final now = DateTime.now();
    final ids = library.tracks.map(senseTrackId).toList();
    await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
      jsonEncode({
        'version': 1,
        'enabled': true,
        'events': [
          [
            ids[0],
            now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
            '',
            1,
            'aa',
            'listen',
          ],
          for (final i in [0, 6, 12])
            [
              ids[i],
              now.millisecondsSinceEpoch,
              '',
              1,
              'ab',
              'listen',
              false,
              45000,
              false,
            ],
          for (final i in [1, 7, 13, 7])
            [ids[i], now.millisecondsSinceEpoch, '', 1, 'ab', 'listen'],
          [ids[0], now.millisecondsSinceEpoch, '', -2, 'ab', 'skip'],
          [ids[6], now.millisecondsSinceEpoch, '', 6, 'ab', 'favorite'],
        ],
      }),
    );
    await useModel('{}');
    final observation = sense.question!;
    expect(observation.plays, 3);
    expect(observation.tracks, 3);
    expect(observation.previous, 0);
    expect(sense.trends.first.plays, 4);
    expect(sense.trends.first.artist, isNot(observation.artist));
    expect(sense.pulse.value, isNull);
    await sense.answerTrend(observation, remember: false);
    expect(sense.question, isNull);
    expect(sense.journal.entries, isEmpty);
    await sense.generate(template: const SenseIntent());
    expect(sense.previewRun!.influenced, isNotEmpty);
    await sense.memory.clear();
    expect(sense.trends, isEmpty);
    expect(sense.pulse.value, isNull);
    await sense.generate(template: const SenseIntent());
    expect(sense.previewRun!.influenced, isEmpty);
  });

  test(
    'quick mixes send scoped music memory, honor mode and validate indices',
    () async {
      await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
        jsonEncode({
          'version': 1,
          'enabled': true,
          'events': [
            [
              senseTrackId(library.tracks.first),
              DateTime.now().millisecondsSinceEpoch,
              '',
              1,
              'ab',
              'listen',
              false,
              45000,
              false,
            ],
          ],
        }),
      );
      final prompts = await useModel('{"order":[2,2,999,-1,0]}');
      await sense.journal.confirm([], portrait: '偏爱舒缓旋律');
      await deck.open([library.tracks.first], 0);
      for (final mode in [SenseMode.resume, SenseMode.discover]) {
        await sense.generate(
          template: SenseIntent(mode: mode),
          mixTarget: senseTarget(sense.ai!),
          limit: 3,
        );
        expect(sense.previewRun!.fallback, false, reason: sense.notice);
        expect(sense.selectionProgress!.steps, contains('AI 编排歌单'));
        expect(sense.selectionProgress!.done, isTrue);
        expect(sense.selectionProgress!.status, contains('3'));
        expect(sense.results, hasLength(3), reason: sense.notice);
        expect(sense.previewRun!.tokens, 307);
        final prompt = prompts.last;
        expect(prompt, contains('偏爱舒缓旋律'));
        expect(prompt, contains('最近一组'));
        expect(prompt, isNot(contains(dir.path)));
        expect(prompt, isNot(contains(senseTrackId(library.tracks.first)!)));
        final rows = jsonDecode(prompt.split('\n').last) as List;
        expect(sense.results.first.row.title, rows[2][0]);
        expect(sense.results.map((r) => r.id).toSet(), hasLength(3));
      }
      expect(prompts, hasLength(2));
      await sense.budget.setLimit(0);
      await sense.generate(
        template: const SenseIntent(mode: SenseMode.discover),
        mixTarget: senseTarget(sense.ai!),
        limit: 3,
      );
      expect(sense.previewRun!.fallback, true);
      expect(sense.results, hasLength(3));
      expect(prompts, hasLength(2));
    },
  );

  test('similar discovers untagged outsiders, verifies editions and refills after artist filtering', () async {
    final prompts = await useModel(
      '{"songs":[["曲目 6","歌手 0","同歌手"],["星球坠落","艾热","副歌切换到旋律说唱"]]}',
      retryReply: '{"songs":[["目不转睛","王以太","轻快切分与旋律衔接"]]}',
    );
    await connect();
    await deck.open([library.tracks.first], 0);
    await sense.generate(
      template: const SenseIntent(mode: SenseMode.similar),
      mixTarget: senseTarget(sense.ai!),
      limit: 2,
      search: (_, _) async => true,
    );
    expect(sense.results.map((r) => r.row.title), [
      '星球坠落',
      '目不转睛',
    ], reason: sense.notice);
    expect(sense.results.first.reason, '副歌切换到旋律说唱');
    expect(prompts.first, contains('"当前":["曲目 0","歌手 0"'));
    expect(prompts.first, isNot(contains(dir.path)));
    expect(prompts.last, contains('补充不同作品'));
    expect(sense.previewRun!.tokens, 614);
    expect(sense.activity!.matchedCount, 2);
  }, skip: !hasDesktopWorkspace);

  test(
    'offline AI similarity accepts a different genre label without searching',
    () async {
      final prompts = await useModel('{"songs":[["曲目 1","歌手 1","副歌都使用切分节奏"]]}');
      await deck.open([library.tracks.first], 0);
      await sense.generate(
        template: const SenseIntent(mode: SenseMode.similar),
        mixTarget: senseTarget(sense.ai!),
        limit: 1,
      );
      expect(prompts.single, contains('仅从这些作品选'));
      expect(platform.searches, isEmpty);
      expect(sense.results.single.row.title, '曲目 1');
    },
    skip: !hasDesktopWorkspace,
  );

  test(
    'automatic prompts remember songs across intervening tracks and restart',
    () async {
      await sense.memory.setEnabled(true);
      await sense.configureInteractions(LearningFrequency.deep);
      for (final track in library.tracks.take(2)) {
        await store.toggleFavorite(track);
        expect(sense.pendingQuestion, isNotNull);
        sense.dismissQuestion();
      }
      await sense.interactions.save();
      await sense.memory.flush();
      sense.dispose();
      cloud.dispose();
      await startSense();
      await store.toggleFavorite(library.tracks.first);
      await store.toggleFavorite(library.tracks.first);
      expect(sense.pendingQuestion, isNull);
      sense.askNow();
      expect(sense.showLearningCard, isTrue);
      await sense.interactions.save();
    },
  );

  test('interactive answers survive restart, temporary mood stays local to session', () async {
    await sense.memory.setEnabled(true);
    await sense.configureInteractions(LearningFrequency.deep);
    await store.toggleFavorite(library.tracks.first);
    final q = sense.pendingQuestion!;
    expect(q.topic, LearningTopic.detail);
    expect(sense.showLearningCard, isTrue);
    sense.dismissQuestion(later: true);
    expect(sense.showLearningCard, isFalse);
    await store.toggleFavorite(library.tracks[1]);
    expect(sense.pendingQuestion, same(q));
    sense.resumeQuestion();
    await sense.answerLearning(q, 0);
    expect(sense.pendingQuestion, isNull);
    final first = sense.interactions.current.single;
    expect(first.onlySong, isTrue);
    expect(first.scope, LearningScope.permanent);
    expect(
      sense
          .inspectionCatalog()
          .songs()
          .firstWhere((song) => song.id == first.votes.keys.single)
          .trackOnly,
      isTrue,
    );
    await sense.answerLearning(q, 0);
    expect(sense.interactions.current.length, 1);
    sense.askNow();
    expect(sense.pendingQuestion!.topic, LearningTopic.explore);
    await sense.answerLearning(sense.pendingQuestion!, 1);
    expect(sense.interactions.current.first.tag, '轻快');
    expect(sense.interactions.current.first.scope, LearningScope.week);
    expect(sense.interactions.current.length, 2);
    sense.askNow();
    await sense.answerLearning(
      sense.pendingQuestion!,
      -1,
      written: '只想听爵士',
      scope: LearningScope.session,
    );
    expect(sense.interactions.current.length, 3);
    await sense.configureInteractions(LearningFrequency.quiet);
    await sense.memory.flush();
    sense.dispose();
    cloud.dispose();
    await startSense();
    expect(sense.interactions.frequency, LearningFrequency.quiet);
    expect(sense.interactions.current.length, 2);
    sense.askNow();
    expect(sense.pendingQuestion, isNotNull);
    expect(sense.showLearningCard, isTrue);
    await sense.configureInteractions(LearningFrequency.active, paused: true);
    expect(sense.pendingQuestion, isNull);
    await sense.forgetAnswer(sense.interactions.current.first);
    expect(sense.interactions.current.length, 1);
  });

  Future<void> seedListenedTrack() async {
    await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
      jsonEncode({
        'version': 1,
        'enabled': true,
        'events': [
          [
            senseTrackId(library.tracks.first),
            DateTime.now().millisecondsSinceEpoch,
            '',
            1,
            'ab',
            'listen',
            false,
            90000,
            false,
          ],
        ],
      }),
    );
  }

  Future<void> settleInteraction() async {
    for (var i = 0; i < 300 && sense.askingAI; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(sense.askingAI, isFalse);
  }

  List<Object?> event(
    int i,
    int daysAgo, {
    String scene = '',
    bool auto = false,
    bool suggested = false,
    bool skip = false,
    int secondsAgo = 0,
  }) {
    final now = DateTime.now();
    final time = daysAgo == 0
        ? now.subtract(Duration(seconds: secondsAgo))
        : DateTime(now.year, now.month, now.day - daysAgo, 20);
    return [
      senseTrackId(library.tracks[i]),
      time.millisecondsSinceEpoch,
      scene,
      skip ? -2 : 2,
      'ab',
      skip ? 'skip' : 'completed',
      suggested,
      skip ? 2000 : 180000,
      auto,
    ];
  }

  Future<List<String>> seedListening(List<List<Object?>> events) async {
    await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
      jsonEncode({'version': 1, 'enabled': true, 'events': events}),
    );
    final prompts = await useModel('{"focus":"contrast","tags":["低沉","弦乐"]}');
    await sense.configureInteractions(LearningFrequency.deep);
    await sense.setAiInteractions(senseTarget(sense.ai!));
    return prompts;
  }

  test('even frequent prompts ignore one-off plays, queues, repeats and unrelated skips', () async {
    final prompts = await seedListening([
      event(1, 8),
      event(2, 1, auto: true),
      event(2, 0, auto: true),
      event(3, 0, suggested: true),
      event(0, 0),
      event(0, 0),
      event(4, 0, skip: true),
      event(5, 0, skip: true),
    ]);
    for (final row in sense.memory.events.skip(1)) {
      sense.memory.onRecorded!(row);
      await settleInteraction();
      expect(sense.pendingQuestion, isNull, reason: row.reason);
    }
    expect(prompts, isEmpty);
    expect(sense.interactions.current, isEmpty);
  });

  test('the same artist on separate days can be contextual without becoming a global vote', () async {
    final prompts = await seedListening([
      event(0, 3, scene: '通勤'),
      event(6, 1, scene: '通勤'),
      event(1, 0),
    ]);
    sense.askNow();
    final q = sense.pendingQuestion!;
    expect(q.topic, LearningTopic.pattern);
    expect(q.context, contains('2 天'));
    expect(q.text, contains('通勤'));
    expect(q.generated, isFalse);
    expect(prompts, isEmpty);
    await sense.answerLearning(q, 0);
    final answer = sense.interactions.current.single;
    expect(answer.artist, '歌手 0');
    expect(answer.scene, '通勤');
    expect(answer.scope, LearningScope.permanent);
    expect(sense.profileAnswers, isEmpty);
    expect(store.rotationPreferences!().containsKey('歌手 0'), isFalse);
    expect(LearningAnswer.read({...answer.toJson(), 'scene': '失效场景'}), isNull);
    await sense.flush();
    sense.dispose();
    cloud.dispose();
    await startSense();
    final saved = sense.interactions.current.single;
    expect(saved.scene, '通勤');
    await sense.reviseAnswer(saved, saved.text, LearningScope.week);
    expect(sense.interactions.current.single.scene, '通勤');
    await sense.tags.setLabels(library.tracks[12], ['电子']);
    Future<double> rank(String scene) async {
      await sense.generate(template: SenseIntent(scene: scene));
      final pick = sense.previewRun!.order
          .where((e) => e.pick.id == senseTrackId(library.tracks[12]))
          .firstOrNull;
      if (scene == '运动') expect(pick, isNotNull);
      return pick?.pick.noteWeight ?? 0;
    }

    expect(await rank('通勤'), greaterThanOrEqualTo(6));
    expect(await rank('运动'), 0);
    await sense.forgetAnswer(sense.interactions.current.single);
    expect(await rank('通勤'), 0);
  });

  test(
    'a shared confirmed tag can be limited to just those two recordings',
    () async {
      final prompts = await seedListening([event(1, 2), event(2, 1)]);
      await sense.tags.setLabels(library.tracks[1], ['轻快', '国语']);
      await sense.tags.setLabels(library.tracks[2], ['轻快', '电子']);
      sense.memory.onRecorded!(sense.memory.events.last);
      final q = sense.pendingQuestion!;
      expect(q.topic, LearningTopic.pattern);
      expect(q.songs.map((s) => s.title), ['曲目 2', '曲目 1']);
      expect(q.text, contains('轻快'));
      await sense.answerLearning(q, q.options.indexOf('只喜欢这两首'));
      final a = sense.interactions.current.single;
      expect(a.votes.keys, unorderedEquals(q.songs.map((s) => s.id)));
      expect(a.onlySong, isTrue);
      expect(a.tag, isEmpty);
      expect(
        sense.inspectionCatalog().songs().where((s) => s.trackOnly),
        hasLength(2),
      );
      expect(prompts, isEmpty);
      expect(
        await sense.askFollowUp(senseTarget(sense.ai!), a),
        contains('先不追问'),
      );
      expect(prompts, isEmpty);
    },
  );

  test('two separate skips of a once-chosen track have a no-op and a temporary cooldown', () async {
    final prompts = await seedListening([
      event(0, 4),
      event(0, 2, skip: true),
      event(0, 1, skip: true),
      event(1, 0, skip: true),
    ]);
    sense.askNow();
    final q = sense.pendingQuestion!;
    expect(q.topic, LearningTopic.skips);
    expect(q.songs.single.title, '曲目 0');
    await sense.answerLearning(q, 0);
    expect(sense.interactions.current, isEmpty);
    sense.interactions.clearPrompts();
    sense.askNow();
    await sense.answerLearning(sense.pendingQuestion!, 1);
    final a = sense.interactions.current.single;
    expect(a.scope, LearningScope.week);
    expect(a.artist, isEmpty);
    expect(a.votes, {senseTrackId(library.tracks[0]): -1});
    expect(sense.profileAnswers, isEmpty);
    expect(prompts, isEmpty);
  });

  test('AI interactions use recent answers and the actual favorite, record only chosen tags', () async {
    await seedListenedTrack();
    final prompts = await useModel('{"focus":"contrast","tags":["旋律抓耳","细腻"]}');
    await sense.memory.setEnabled(true);
    await sense.configureInteractions(LearningFrequency.deep);
    sense.interactions.answers.add(
      LearningAnswer('上次很喜欢爵士', LearningScope.permanent),
    );
    expect(prompts, isEmpty);
    await sense.setAiInteractions(senseTarget(sense.ai!));
    await store.toggleFavorite(library.tracks.first);
    await settleInteraction();
    expect(prompts.single, contains('上次很喜欢爵士'));
    expect(prompts.single, contains('曲目 0'));
    expect(prompts.single, contains('"event":"favorite"'));
    expect(prompts.single, isNot(contains(dir.path)));
    expect(prompts.single, isNot(contains('曲目 13')));
    final q = sense.pendingQuestion!;
    expect(q.generated, isTrue);
    expect(q.topic, LearningTopic.contrast);
    expect(q.options, ['一听就记住的旋律', '细腻的唱法', '只喜欢这首']);
    expect(sense.tags.labels(library.tracks.first), isEmpty);
    await sense.answerLearning(q, 0);
    expect(sense.interactions.current.first.tag, '旋律抓耳');
    expect(sense.profileAnswers.first['tags'], ['旋律抓耳']);
    expect(sense.tags.labels(library.tracks.first), isEmpty);
    await sense.tags.setLabels(library.tracks[9], ['旋律抓耳']);
    await sense.tags.setLabels(library.tracks[10], ['细腻']);
    await sense.generate();
    double weight(int i) => sense.previewRun!.order
        .firstWhere((r) => r.pick.id == senseTrackId(library.tracks[i]))
        .pick
        .noteWeight;
    expect(weight(9), greaterThan(0));
    expect(weight(10), 0);
    await sense.forgetAnswer(sense.interactions.current.first);
    await sense.generate();
    expect(weight(9), 0);
    expect(sense.pendingQuestion, isNull);
    await store.toggleFavorite(library.tracks.first);
    await store.toggleFavorite(library.tracks.first);
    expect(prompts, hasLength(1));
    await sense.setAiInteractions(null);
    sense.askNow();
    expect(sense.pendingQuestion!.generated, isFalse);
    expect(prompts, hasLength(1));
  });

  test(
    'legacy replay prompts cannot create votes and artist trials expire',
    () async {
      await seedListenedTrack();
      final prompts = await useModel(
        '{"focus":"replay","question":"《曲目 0》值得再听一遍吗？","scope":"permanent"}',
        retryReply: '{"skip":true}',
      );
      await sense.setAiInteractions(senseTarget(sense.ai!));
      sense.askNow();
      await settleInteraction();
      expect(prompts.single, contains('"contrast"'));
      final prompt = sense.pendingQuestion!;
      expect(prompt.generated, isFalse);
      expect(prompt.options, isNot(contains('最近先少听')));
      await sense.answerLearning(prompt, prompt.options.indexOf('最近才有点喜欢这位歌手'));
      final answer = sense.interactions.current.single;
      expect(answer.scope, LearningScope.week);
      expect(answer.votes, isEmpty);
      expect(answer.artist, '歌手 0');
      expect(store.rotationPreferences!()['歌手 0'], 1);
      expect(sense.profileAnswers, isEmpty);
      expect(sense.pendingQuestion, isNull);
      sense.askNow();
      await settleInteraction();
      expect(prompts, hasLength(1));
      final cold = sense.pendingQuestion!;
      expect(cold.generated, isFalse);
      expect(cold.topic, LearningTopic.explore);
      expect(cold.songs, isEmpty);
      expect(sense.interactions.current.single, same(answer));
      await sense.answerLearning(cold, 0);
      sense.askNow();
      expect(sense.pendingQuestion!.text, isNot(cold.text));
      expect(prompts, hasLength(1));
    },
  );

  test('AI can skip a redundant follow-up without replacing a recommendation notice', () async {
    await seedListenedTrack();
    final prompts = await useModel('{"skip":true}');
    await sense.setAiInteractions(senseTarget(sense.ai!));
    sense.askNow();
    await settleInteraction();
    final q = sense.pendingQuestion!;
    expect(q.topic, LearningTopic.explore);
    await sense.answerLearning(q, 0);
    final before = sense.notice;
    final status = await sense.askFollowUp(
      senseTarget(sense.ai!),
      sense.interactions.current.single,
    );
    expect(status, contains('先不追问'));
    expect(sense.pendingQuestion, isNull);
    expect(sense.notice, before);
    expect(prompts, hasLength(2));
  });

  test(
    'difficult AI prompts and hidden labels do not become preferences',
    () async {
      await seedListenedTrack();
      await useModel(
        '{"focus":"replay","question":"请分析《曲目 0》的和弦再回答愿不愿再听？"}',
        retryReply: '{"question":"《曲目 0》让你放松吗？","options":[{"text":"有一点","tag":"摇滚","less":true},"没有"]}',
      );
      await sense.setAiInteractions(senseTarget(sense.ai!));
      sense.askNow();
      await settleInteraction();
      expect(sense.pendingQuestion!.generated, isFalse);
      expect(sense.pendingQuestion!.text, isNot(contains('和弦')));
      await sense.answerLearning(sense.pendingQuestion!, 1);
      final answer = sense.interactions.current.single;
      final message = await sense.askFollowUp(senseTarget(sense.ai!), answer);
      expect(message, contains('没有值得补充'));
      expect(sense.pendingQuestion, isNull);
      expect(sense.interactions.current.single, same(answer));
      expect(sense.interactions.current.single.tag, isEmpty);
      expect(sense.interactions.current.single.less, isFalse);
    },
  );

  test(
    'only heard tracks in the same listening session can be compared',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
        jsonEncode({
          'version': 1,
          'enabled': true,
          'events': [
            for (var i = 0; i < 3; i++)
              [
                senseTrackId(library.tracks[i]),
                now - 1000 + i,
                '',
                2,
                i == 0 ? 'aa' : 'ab',
                'completed',
                false,
                180000,
                false,
              ],
          ],
        }),
      );
      sense.dispose();
      cloud.dispose();
      await startSense();
      await deck.open([library.tracks[5]], 0);
      sense.askNow();
      final q = sense.pendingQuestion!;
      expect(q.topic, LearningTopic.compare);
      expect(q.options.take(2), ['曲目 2', '曲目 1']);
      await sense.answerLearning(q, 1);
      expect(sense.interactions.current.single.votes, {
        senseTrackId(library.tracks[1]): 1,
      });
      expect(sense.interactions.current.single.scope, LearningScope.week);
      expect(sense.pendingQuestion, isNull);
    },
  );

  test('a mixed statement never becomes an arbitrary label and only the latest answer wins', () async {
    await sense.memory.setEnabled(true);
    Future<void> say(String text) async {
      sense.askNow();
      await sense.answerLearning(
        sense.pendingQuestion!,
        -1,
        written: text,
        scope: LearningScope.permanent,
      );
    }

    await say('喜欢爵士，但不喜欢电子');
    expect(sense.interactions.current.single.tag, isEmpty);
    await say('我不喜欢歌手 0 的歌');
    expect(sense.interactions.current.first.artist, '歌手 0');
    expect(sense.interactions.current.first.less, isTrue);
    await sense.forgetAnswer(sense.interactions.current.first);
    await say('喜欢爵士');
    final earlier = sense.interactions.current.first;
    await say('不喜欢爵士');
    final latest = sense.interactions.current.first;
    expect(sense.activeAnswers, isNot(contains(earlier)));
    expect(sense.activeAnswers, contains(latest));
    expect(latest.tag, '爵士');
    expect(latest.less, isTrue);
    expect(
      sense.profileAnswers.where((a) => a.containsKey('tags')).single['less'],
      isTrue,
    );
    await sense.forgetAnswer(latest);
    expect(sense.activeAnswers, contains(earlier));
    expect(
      sense.profileAnswers.where((a) => a.containsKey('tags')).single['less'],
      isNull,
    );
    await sense.book.remember(
      const SenseIntent(excludedTags: ['爵士'], scene: '专注'),
    );
    expect(sense.activeAnswers, contains(earlier));
    await sense.book.remember(const SenseIntent(excludedTags: ['爵士']));
    expect(sense.excludedAnswer(earlier), isTrue);
    expect(sense.activeAnswers, isNot(contains(earlier)));
    expect(sense.profileAnswers.where((a) => a.containsKey('tags')), isEmpty);
    await sense.book.forgetRule(sense.book.rules.last);
    expect(sense.activeAnswers, contains(earlier));
    await sense.journal.confirm([
      const TasteNote('爵士', locked: true, less: true, tag: true),
    ]);
    expect(sense.activeAnswers, isNot(contains(earlier)));
  });

  test('AI interactions fall back locally on malformed answers', () async {
    await seedListenedTrack();
    final prompts = await useModel('not json');
    await sense.memory.setEnabled(true);
    await sense.setAiInteractions(senseTarget(sense.ai!));
    sense.askNow();
    await settleInteraction();
    expect(prompts, hasLength(1));
    expect(sense.pendingQuestion!.generated, isFalse);
    expect(sense.pendingQuestion!.options, isNotEmpty);
  });

  test('pausing AI interactions drops a late response', () async {
    await seedListenedTrack();
    final started = Completer<void>();
    final finish = Completer<void>();
    await useModel(
      '{"question":"《曲目 0》听起来如何？","options":["轻快","平静"]}',
      duringRequest: (_, _) async {
        started.complete();
        await finish.future;
      },
    );
    await sense.memory.setEnabled(true);
    await sense.setAiInteractions(senseTarget(sense.ai!));
    sense.askNow();
    await started.future.timeout(const Duration(seconds: 3));
    await sense.configureInteractions(LearningFrequency.deep, paused: true);
    finish.complete();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(sense.askingAI, isFalse);
    expect(sense.pendingQuestion, isNull);
  });

  test(
    'a dismissed question costs no extra tokens and makes no lasting inference',
    () async {
      await seedListenedTrack();
      final prompts = await useModel(
        '{"question":"《曲目 0》听着放松吗？","scope":"session","options":["当时挺放松","有点紧张"]}',
        retryReply: '{"question":"《曲目 0》听着放松吗?","options":["要","不要"]}',
      );
      await sense.memory.setEnabled(true);
      await sense.setAiInteractions(senseTarget(sense.ai!));
      sense.askNow();
      await settleInteraction();
      expect(sense.pendingQuestion!.generated, isFalse);
      expect(sense.pendingQuestion!.text, isNot(contains('听着放松吗')));
      sense.dismissQuestion();
      sense.askNow();
      await settleInteraction();
      expect(prompts, hasLength(1));
      expect(sense.interactions.current, isEmpty);
      expect(sense.pendingQuestion!.topic, LearningTopic.explore);
      expect(sense.pendingQuestion!.generated, isFalse);
      expect(sense.pendingQuestion!.text, isNot(contains('听着放松吗')));
    },
  );

  test('manual questions without actual listening start locally even with AI enabled', () async {
    final prompts = await useModel('not json');
    await sense.memory.setEnabled(true);
    await sense.configureInteractions(LearningFrequency.deep);
    await sense.setAiInteractions(senseTarget(sense.ai!));
    await deck.open([library.tracks.first], 0);
    await store.toggleFavorite(library.tracks.first);
    expect(sense.pendingQuestion, isNull);
    sense.askNow();
    await settleInteraction();
    expect(prompts, isEmpty);
    final prompt = sense.pendingQuestion!;
    expect(prompt.generated, isFalse);
    expect(prompt.songs, isEmpty);
    expect(prompt.topic, LearningTopic.explore);
    expect(prompt.scope, LearningScope.week);
    expect(prompt.choices.every((c) => c.tag.isNotEmpty), isTrue);
  });

  test(
    'queue playback and old events of unknown origin are not sent as choices',
    () async {
      final prompts = await seedListening([
        event(0, 2, auto: true),
        event(1, 1, suggested: true),
        event(3, 0).take(6).toList(),
      ]);
      sense.askNow();
      await settleInteraction();
      expect(prompts, isEmpty);
      expect(sense.pendingQuestion!.songs, isEmpty);
      expect(sense.pendingQuestion!.generated, isFalse);
    },
  );

  test('local question choices separate different qualities, not two ways of saying the same thing', () async {
    final prompts = await seedListening([event(0, 1)]);
    await sense.tags.setLabels(library.tracks[0], ['平静', '治愈', '弦乐']);
    sense.askNow();
    final prompt = sense.pendingQuestion!;
    expect(prompt.topic, LearningTopic.contrast);
    expect(prompt.generated, isFalse);
    expect(prompt.choices.map((c) => c.tag), contains('弦乐'));
    expect(
      prompt.choices.where((c) => {'平静', '治愈'}.contains(c.tag)),
      hasLength(1),
    );
    expect(prompts, isEmpty);
  });

  for (final (name, response) in [
    (
      'playback',
      '{"question":"下一首再放首周深，还是换个没听过的歌手？","options":["再来首周深","听个没听过的歌手","换个熟悉的歌手"]}',
    ),
    (
      'hidden instruction',
      '{"focus":"contrast","tags":["伤感","细腻"],"less":true}',
    ),
    (
      'playback option',
      '{"question":"《曲目 0》最让你记得什么？","options":["再来首周深","旋律"]}',
    ),
    ('equivalent alternatives', '{"focus":"contrast","tags":["错过","遗憾"]}'),
    ('unknown dimension', '{"focus":"contrast","tags":["温柔的风","细腻"]}'),
    ('same tag', '{"focus":"contrast","tags":["细腻","细腻"]}'),
    ('locked tag', '{"focus":"contrast","tags":["伤感","细腻"]}'),
  ]) {
    test('AI interactions reject $name without touching the queue', () async {
      await seedListenedTrack();
      final prompts = await useModel(response);
      await sense.memory.setEnabled(true);
      if (name == 'locked tag') {
        await sense.journal.edit(
          null,
          const TasteNote('伤感', tag: true, less: true, locked: true),
        );
      }
      await sense.setAiInteractions(senseTarget(sense.ai!));
      final queue = library.tracks.skip(1).take(2).toList();
      await deck.open(queue, 0);
      sense.askNow();
      await settleInteraction();
      expect(prompts.single, contains('曲目 0'));
      expect(prompts.single, isNot(contains('曲目 1')));
      final q = sense.pendingQuestion!;
      expect(q.generated, isFalse);
      expect(q.text, contains('曲目 0'));
      expect(q.options, isNot(contains('再来首周深')));
      expect(sense.interactions.current, isEmpty);
      await sense.answerLearning(q, 0);
      expect(sense.interactions.current.single.onlySong, isTrue);
      expect(deck.tracks, queue);
      expect(deck.index, 0);
    });
  }

  test('interactive AI follow-up only uses selected answer and supports continuing', () async {
    final prompts = await useModel(
      '{"question":"偏爱哪种节奏？","options":["舒缓","轻快"]}',
    );
    await sense.memory.setEnabled(true);
    sense.askNow();
    await sense.answerLearning(sense.pendingQuestion!, -1, written: '喜欢爵士');
    expect(prompts, isEmpty);
    final follow = sense.askFollowUp(
      senseTarget(sense.ai!),
      sense.interactions.current.first,
    );
    final flow = sense.followUpProgress!;
    expect(flow.status, contains('追问'));
    await follow;
    expect(sense.followUpProgress, isNull);
    expect(flow.status, contains('选项'));
    expect(prompts.single, contains('喜欢爵士'));
    expect(prompts.single, isNot(contains(dir.path)));
    expect(sense.pendingQuestion!.text, '偏爱哪种节奏？');
    await sense.answerLearning(sense.pendingQuestion!, 1);
    expect(sense.interactions.current.first.tag, '轻快');
  });

  test(
    'on-device daily mix uses answers and count without an AI account',
    () async {
      await sense.memory.setEnabled(true);
      await sense.setDailyCount(10);
      await sense.tags.setLabels(library.tracks[7], ['弦乐']);
      await sense.tags.setLabels(library.tracks[8], ['低沉']);
      sense.askNow();
      await sense.answerLearning(sense.pendingQuestion!, -1, written: '我喜欢弦乐');
      await sense.generate(automatic: true);
      expect(sense.showingMemoryMix, isTrue, reason: sense.notice);
      expect(sense.showingDaily, isFalse);
      expect(sense.results, hasLength(10));
      expect(
        sense.previewRun!.influenced,
        contains(senseTrackId(library.tracks[7])),
      );
      expect(sense.results.first.row.title, '曲目 7');
      final first = sense.results.map((r) => r.id).toList();
      await sense.generate(automatic: true);
      expect(sense.results.map((r) => r.id), first);
      expect(sense.budget.calls, 0);
      expect(platform.feedOffsets, isEmpty);
      expect(platform.suggestions, 0);
      expect(platform.searches, isEmpty);
    },
    skip: !hasDesktopWorkspace,
  );

  test(
    'a new memory mix rotates fresh works and respects dismissed covers',
    () async {
      await connect();
      await sense.setDailyCount(10);
      await sense.generate(automatic: true);
      final works = sense.results.map((r) => senseWork(r.row.title)).toSet();
      expect(works, hasLength(10));
      final dismissed = sense.results.first;
      sense.remove(dismissed.id);
      platform.suggestedSongs = [
        AccountItem('943', '${dismissed.row.title} (翻唱)', '其他歌手'),
      ];
      await sense.refreshDailyMix();
      final next = sense.results.map((r) => senseWork(r.row.title)).toSet();
      expect(next, hasLength(10));
      expect(next, isNot(contains(senseWork(dismissed.row.title))));
      expect(next.difference(works), hasLength(8));
      await sense.refreshDailyMix();
      expect(
        sense.results.map((r) => senseWork(r.row.title)),
        isNot(contains(senseWork(dismissed.row.title))),
      );
      expect(sense.budget.calls, 0);
      expect(platform.feedOffsets, isEmpty);
    },
    skip: !hasDesktopWorkspace,
  );

  test('memory mix discovers by artist and playlist without fetching or copying a daily feed', () async {
    final prompts = await useModel('should not be called');
    await connect();
    await sense.memory.setEnabled(true);
    await sense.journal.confirm([], portrait: '拒绝发送这份画像');
    await sense.journal.edit(null, const TasteNote('林宥嘉', locked: true));
    await sense.journal.edit(
      null,
      const TasteNote('冷门歌手', less: true, locked: true),
    );
    await sense.book.remember(const SenseIntent(excludedArtist: '被排除的歌手'));
    platform.suggestedSongs = [
      const AccountItem('801', '星河', '另一位歌手'),
      const AccountItem('802', '星河 (Live)', '其他歌手'),
      const AccountItem('803', '曲目 0 (翻唱)', '其他歌手'),
      const AccountItem('804', '不应出现', '被排除的歌手'),
      const AccountItem('805', '无法点播', '歌手乙', versionUnavailable: true),
    ];
    await sense.memory.setAlwaysAllowSearch(true);
    // A manual search grant is not a grant to send profile-based names daily.
    await sense.generate(automatic: true);
    expect(sense.showingMemoryMix, isTrue, reason: sense.notice);
    expect(platform.suggestions, 1);
    expect(platform.feedOffsets, isEmpty);
    expect(platform.pages, ['921']);
    expect(platform.searches, isEmpty);
    expect(
      sense.results.where((r) => senseWork(r.row.title) == '星河'),
      hasLength(1),
    );
    expect(
      sense.results.any((r) => ['不应出现', '无法点播'].contains(r.row.title)),
      isFalse,
    );
    expect(
      sense.results.where((r) => senseWork(r.row.title) == '曲目0'),
      hasLength(1),
    );
    expect(
      sense.previewRun!.memoryMix!.origins.values,
      contains(MemoryOrigin.personalized),
    );
    expect(prompts, isEmpty);
    await sense.configureMemoryMix(searchArtists: true);
    await sense.refreshDailyMix();
    expect(platform.searches, ['林宥嘉'], reason: sense.notice);
    expect(sense.results.map((r) => r.row.title), contains('说谎'));
    expect(sense.results.map((r) => r.row.title), isNot(contains('致林宥嘉')));
    expect(
      sense.previewRun!.memoryMix!.origins.values,
      contains(MemoryOrigin.artist),
    );
    expect(sense.previewRun!.tokens, 0);
    expect(prompts, isEmpty);
    expect(platform.feedOffsets, isEmpty);

    // The user opened the provider's own daily list. Its works, even covers
    // on another service or in local files, must now disappear from the mix.
    platform.feed = (_) => AccountPage([
      const AccountItem('900', '星河', '另一位歌手'),
      const AccountItem('901', '曲目0', '翻唱歌手'),
      const AccountItem('902', '说谎 (Live)', '林宥嘉'),
    ], null);
    await cloud.load(
      CloudSection.daily,
      cloud.sources(CloudSection.daily).single,
    );
    expect(platform.feedOffsets, [0]);
    expect(sense.currentMemoryMix, isTrue);
    expect(
      sense.results.map((r) => senseWork(r.row.title)),
      isNot(contains('说谎')),
    );
    expect(
      sense.results.map((r) => senseWork(r.row.title)),
      isNot(contains('星河')),
    );
    expect(platform.searches, ['林宥嘉']);
    await sense.refreshDailyMix();
    expect(platform.feedOffsets, [0]);
    expect(sense.previewRun!.memoryMix!.duplicateDaily, 3);
    expect(
      sense.results.map((r) => senseWork(r.row.title)),
      isNot(contains('说谎')),
    );
    expect(
      sense.results.map((r) => senseWork(r.row.title)),
      isNot(contains('星河')),
    );
    expect(
      sense.results.map((r) => senseWork(r.row.title)),
      isNot(contains('曲目0')),
    );
    await sense.configureMemoryMix(platforms: false);
    final before = platform.suggestions;
    await sense.refreshDailyMix();
    expect(platform.suggestions, before);
    expect(platform.feedOffsets, [0]);
    expect(sense.results.every((r) => r.id.startsWith('local:')), isTrue);
    expect(sense.daily.memorySearch, isFalse);
    expect(sense.daily.ids, isEmpty);
    expect(
      sense.results.map((r) => senseWork(r.row.title)),
      isNot(contains('曲目0')),
    );
    expect(prompts, isEmpty);
  }, skip: !hasDesktopWorkspace);

  test(
    'platform picks are supplemental and cannot survive a switch of accounts',
    () async {
      await connect();
      await sense.memory.setEnabled(true);
      await sense.setDailyCount(10);
      await sense.journal.edit(null, const TasteNote('歌手 1', locked: true));
      platform.suggestedSongs = [
        for (var i = 0; i < 25; i++)
          AccountItem('${501 + i}', '陌生歌曲 $i', '新歌手 $i'),
        const AccountItem('801', '第一账号专属', '歌手 1'),
      ];
      await sense.generate(automatic: true);
      final mix = sense.previewRun!.memoryMix!;
      expect(sense.results, hasLength(10));
      expect(
        sense.results.where((r) => mix.exploration.contains(r.id)).length,
        lessThanOrEqualTo(2),
      );
      expect(sense.results.map((r) => r.row.title), contains('第一账号专属'));
      await accounts.logout(AccountPlatform.qq);
      expect(sense.results, isEmpty);
      expect(sense.previewRun, isNull);
      platform.account = 'second';
      platform.suggestedSongs = [const AccountItem('801', '第二账号专属', '歌手 1')];
      await accounts.startQrLogin(AccountPlatform.qq);
      await sense.generate(automatic: true);
      expect(sense.results.map((r) => r.row.title), contains('第二账号专属'));
      expect(sense.results.map((r) => r.row.title), isNot(contains('第一账号专属')));
      expect(platform.feedOffsets, isEmpty);
      expect(sense.budget.calls, 0);
    },
    skip: !hasDesktopWorkspace,
  );

  test('without learning, discovery can use favorites but never sends artist searches', () async {
    await connect();
    platform.personalized = false;
    platform.suggestedSongs = [
      const AccountItem('920', '符合收藏的候选', '歌手 0'),
      const AccountItem('921', '无关热门单曲', '陌生人'),
    ];
    await store.toggleFavorite(library.tracks.first);
    await sense.memory.setEnabled(true);
    await sense.configureMemoryMix(searchArtists: true);
    await sense.memory.setEnabled(false);
    await sense.generate(automatic: true, refresh: true);
    expect(sense.learning, isFalse);
    expect(sense.showingMemoryMix, isTrue, reason: sense.notice);
    expect(sense.results.map((r) => r.row.title), contains('符合收藏的候选'));
    expect(sense.results.map((r) => r.row.title), isNot(contains('无关热门单曲')));
    expect(sense.results.map((r) => r.row.title), isNot(contains('曲目 0')));
    expect(sense.previewRun!.events, 0);
    expect(platform.suggestions, 1);
    expect(platform.feedOffsets, isEmpty);
    expect(platform.searches, isEmpty);
    expect(sense.budget.calls, 0);
  }, skip: !hasDesktopWorkspace);

  test('an editorial feed needs a real taste match, and service failures retain local music', () async {
    await connect();
    await sense.memory.setEnabled(true);
    platform.personalized = false;
    platform.suggestedSongs = [
      const AccountItem('920', '甲', '林宥嘉'),
      const AccountItem('921', '乙', '与口味无关'),
    ];
    await sense.journal.edit(null, const TasteNote('林宥嘉', locked: true));
    await sense.generate(automatic: true);
    expect(sense.results.map((r) => r.row.title), contains('甲'));
    expect(sense.results.map((r) => r.row.title), isNot(contains('乙')));
    expect(sense.previewRun!.memoryMix!.origins.values, [
      MemoryOrigin.playlist,
    ]);
    platform.searchFails = true;
    platform.duringSuggestions = () async => throw TimeoutException('fixture');
    await sense.configureMemoryMix(searchArtists: true);
    await sense.refreshDailyMix();
    expect(sense.results, isNotEmpty);
    expect(sense.results.every((r) => r.id.startsWith('local:')), isTrue);
    expect(sense.notice, contains('部分平台'));
    expect(sense.dailyFailed, isFalse);
    expect(platform.feedOffsets, isEmpty);
    expect(sense.budget.calls, 0);
  }, skip: !hasDesktopWorkspace);

  test(
    'revoking memory discovery while a provider is busy drops all late results',
    () async {
      await connect();
      await sense.memory.setEnabled(true);
      final started = Completer<void>(), release = Completer<void>();
      platform.suggestedSongs = [const AccountItem('920', '甲', '林宥嘉')];
      platform.duringSuggestions = () {
        started.complete();
        return release.future;
      };
      final task = sense.generate(automatic: true);
      await started.future.timeout(const Duration(seconds: 3));
      await sense.configureMemoryMix(platforms: false);
      release.complete();
      await task;
      expect(sense.busy, isFalse);
      expect(sense.results, isEmpty);
      expect(platform.pages, isEmpty);
      expect(platform.feedOffsets, isEmpty);
      await sense.refreshDailyMix();
      expect(sense.results, isNotEmpty);
      expect(sense.results.every((r) => r.id.startsWith('local:')), isTrue);
    },
    skip: !hasDesktopWorkspace,
  );

  test('interactive daily ranking uses current answers and forgets removed answers', () async {
    final prompts = await useModel('{"order":[1,0]}');
    await sense.memory.setEnabled(true);
    await sense.budget.setLimit(SenseBudget.unlimited);
    await sense.journal.confirm([], portrait: '已确认');
    await sense.configureDaily(true, 10);
    sense.askNow();
    await sense.answerLearning(sense.pendingQuestion!, -1, written: '偏爱老式合成器');
    await sense.forgetAnswer(sense.interactions.current.first);
    sense.askNow();
    await sense.answerLearning(sense.pendingQuestion!, -1, written: '想探索爵士小号');
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    expect(prompts.last, contains('想探索爵士小号'));
    expect(prompts.last, isNot(contains('偏爱老式合成器')));
  }, skip: !hasDesktopWorkspace);

  test('interactive song vote changes only that song, not the artist', () {
    const songs = [
      SenseSong(id: '1', title: '甲', artist: '歌手'),
      SenseSong(id: '2', title: '乙', artist: '歌手'),
    ];
    final picks = recommendSense(songs: songs, events: [], votes: {'1': 1});
    expect(picks.first.id, '1');
    expect(picks.first.noteWeight, 6);
    expect(picks.last.noteWeight, 0);
  });

  test('daily cold authorization survives transport failure and explicit retry', () async {
    String? saved;
    var calls = 0;
    AiConnections openAi() {
      final a = AiConnections(
        root: dir,
        nativeCall: (method, args) async {
          if (method == 'aiSecretWrite') saved = args['value'] as String;
          if (method == 'aiSecretRead') return saved;
          return null;
        },
        transport: (_) async {
          calls++;
          if (calls == 1) throw const SocketException('offline');
          return const AiReply(
            200,
            '{"choices":[{"message":{"content":"{\\"order\\":[0,1]}"}}],"usage":{"total_tokens":100}}',
          );
        },
      );
      addTearDown(a.dispose);
      return a;
    }

    await openAi().save(AiProvider.deepseek, apiKey: 'fixture-key');
    final cold = openAi();
    await cold.load();
    expect(cold.state(cold.selected).model, isEmpty);
    sense.dispose();
    cloud.dispose();
    await startSense(ai: cold);
    await sense.budget.setLimit(SenseBudget.unlimited);
    await sense.memory.setEnabled(true);
    await sense.journal.confirm([], portrait: '喜欢爵士乐');
    await sense.configureDaily(true, 10);
    await sense.generate(automatic: true);
    expect(sense.dailyFailed, isTrue, reason: sense.notice);
    expect(sense.canDaily, isTrue, reason: sense.notice);
    await sense.retryDailyMix();
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    expect(calls, 2);
    await sense.memory.flush();
    sense.dispose();
    cloud.dispose();
    final again = openAi();
    await again.load();
    await startSense(ai: again);
    expect(sense.canDaily, isFalse);
    await sense.prepareDailyTarget();
    expect(sense.canDaily, isTrue);
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue);
    expect(calls, 2);
    if (hasDesktopWorkspace) {
      // Simulate the grant written by a previous build before the model loaded.
      sense.daily.recipient = sha256
          .convert(
            utf8.encode(
              jsonEncode([again.selected.name, '', again.selected.baseUrl]),
            ),
          )
          .toString();
      expect(sense.needsDailyConsent, isTrue);
      expect(sense.canDaily, isFalse);
      await sense.configureDaily(true, 10);
      expect(sense.canDaily, isTrue);
      expect(sense.daily.attempt, isEmpty);
    }
  });

  test(
    'only opted-in deliberate platform choices reach the AI after restart',
    () async {
      final today = DateTime.now().toIso8601String().substring(0, 10);
      await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
        jsonEncode({
          'version': 1,
          'enabled': true,
          'platformLearning': true,
          'events': [],
          'totals': [
            [today, '最近主动听过', '上午', 'chosen', 1],
            [today, '最近主动听过', '通勤', 'chosen', 1],
            [today, '早期被动收听', '通勤', 'completed', 12],
            [today, '已屏蔽歌手', '通勤', 'chosen', 1],
            [today, '已移除歌手', '通勤', 'chosen', 1],
          ],
        }),
      );
      final prompts = await useModel('{"order":[0,1,2]}');
      await sense.budget.setLimit(SenseBudget.unlimited);
      await sense.journal.confirm([], portrait: '已确认');
      const suppressed = TasteNote('已移除歌手', locked: true);
      await sense.journal.edit(null, suppressed);
      await sense.journal.edit(suppressed, null);
      await sense.book.remember(const SenseIntent(excludedArtist: '已屏蔽歌手'));
      await sense.configureDaily(true, 10);
      await sense.generate(automatic: true);
      expect(prompts.last, contains('最近主动听过 · 1天'));
      expect(prompts.last, isNot(contains('早期被动收听')));
      expect(prompts.last, isNot(contains('已屏蔽歌手')));
      expect(prompts.last, isNot(contains('已移除歌手')));
      expect(sense.journal.entries, isEmpty);
      expect(sense.progress.days, 1);
      expect(sense.progress.distinct, 0);
      expect(sense.progress.ms, 0);
      await sense.memory.setPlatformLearning(false);
      expect(sense.progress.days, 0);
      await sense.refreshDailyMix();
      expect(prompts, hasLength(2));
      expect(prompts.last, isNot(contains('最近主动听过')));
    },
  );

  test(
    'daily reaches beyond a familiar feed page and refreshes on demand',
    () async {
      library.tracks.addAll([for (var i = 18; i < 157; i++) song(i)]);
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
        jsonEncode({
          'version': 1,
          'enabled': true,
          'events': [
            for (final track in library.tracks.take(128))
              [
                senseTrackId(track),
                timestamp,
                '',
                2,
                'ab',
                'completed',
                false,
                170000,
                true,
              ],
          ],
        }),
      );
      final prompts = await useModel('{"order":[0,1,2]}');
      await connect();
      await sense.budget.setLimit(SenseBudget.unlimited);
      await sense.journal.confirm([], portrait: '已确认');
      await sense.configureDaily(true, 30);
      var edition = 0;
      platform.feed = (offset) => AccountPage(
        [
          for (var i = 0; i < 15; i++)
            AccountItem(
              '${100 + offset + i}',
              offset == 0 ? '曲目 $i' : '平台新作 $edition $i',
              '平台歌手 $i',
              durationMs: 180000,
            ),
        ],
        offset == 0 ? 15 : null,
        personalized: true,
      );
      await sense.generate(automatic: true);
      expect(sense.showingDaily, isTrue, reason: sense.notice);
      expect(platform.feedOffsets, [0, 15]);
      expect(sense.daily.sources?.received, 30);
      expect(sense.daily.sources?.eligible, 15);
      expect(sense.daily.sources?.sent, 15);
      final saved = DailySettings(dir);
      await saved.load();
      expect(saved.sources?.toJson(), sense.daily.sources?.toJson());
      expect(sense.results, hasLength(30));
      expect(
        sense.results.where((e) => e.row is CloudMusicRow).length,
        greaterThanOrEqualTo(10),
      );
      expect(sense.results.any((e) => e.row.title == '曲目 0'), isFalse);
      expect(prompts.last, contains('平台新作 0'));
      final first = sense.results.map((e) => e.id).toList();
      await sense.generate(automatic: true);
      expect(sense.results.map((e) => e.id), first);
      expect(platform.feedOffsets, [0, 15]);
      expect(prompts, hasLength(1));
      edition++;
      await sense.refreshDailyMix();
      expect(platform.feedOffsets, [0, 15, 0, 15]);
      expect(prompts.last, contains('平台新作 1'));
      expect(prompts.last, isNot(contains('平台新作 0')));
      expect(platform.searches, isEmpty);
    },
  );

  test(
    'lower-priority platform candidates do not consume online discovery slots',
    () async {
      final prompts = await useModel(
        '{"order":[0,1],"more":[["星球坠落","艾热","旋律"],'
        '["目不转睛","王以太","律动"]]}',
      );
      await connect();
      await sense.memory.setEnabled(true);
      await sense.budget.setLimit(SenseBudget.unlimited);
      await sense.journal.confirm([], portrait: '已确认');
      await sense.journal.edit(
        null,
        const TasteNote('少听歌手', locked: true, less: true),
      );
      platform.feed = (_) => AccountPage(
        [
          for (var i = 0; i < 5; i++)
            AccountItem('feed$i', '不太想听 $i', '少听歌手', durationMs: 180000),
        ],
        null,
        personalized: true,
      );
      await sense.configureDaily(true, 10, searchMissing: true);
      await sense.generate(automatic: true);
      expect(sense.daily.sources?.sent, 5, reason: sense.notice);
      expect(prompts, hasLength(1));
      expect(platform.searches, ['艾热 星球坠落', '王以太 目不转睛']);
      expect(sense.results.any((e) => e.row.artist == '少听歌手'), isFalse);
      expect(sense.daily.sources?.verified, 2);
      expect(sense.results.where((e) => e.row is CloudMusicRow), hasLength(2));
    },
  );

  test(
    'daily supplements require a separate grant and reuse one AI reply',
    () async {
      final prompts = await useModel(
        '{"order":[0,1],"more":[["星球坠落","艾热","探索曲库"],'
        '["星球坠落","错误歌手","重复"],["目不转睛","王以太","律动"],'
        '["https://invalid","艺人","无效"],["曲目 0","歌手 0","听过"]]}',
      );
      await connect();
      await sense.memory.setEnabled(true);
      await sense.memory.setAlwaysAllowSearch(true);
      await sense.budget.setLimit(SenseBudget.unlimited);
      await sense.journal.confirm([], portrait: '已确认');
      await sense.configureDaily(true, 10);
      await sense.generate(automatic: true);
      expect(platform.searches, isEmpty);
      expect(prompts, hasLength(1));
      expect(prompts.last, isNot(contains('"more"')));
      expect(sense.results.every((e) => e.row is LocalMusicRow), isTrue);
      await sense.setDailySearch(true);
      await sense.refreshDailyMix();
      expect(prompts, hasLength(2));
      expect(prompts.last, contains('"more"'));
      expect(platform.searches, ['艾热 星球坠落', '王以太 目不转睛']);
      expect(sense.results, hasLength(10));
      expect(
        sense.results
            .map((e) => e.row)
            .whereType<CloudMusicRow>()
            .map((r) => r.item.id),
        unorderedEquals(['504', '505']),
      );
      expect(
        sense.results.singleWhere((r) => r.row.title == '星球坠落').reason,
        'AI 为你选了这首，换换口味',
      );
      expect(
        sense.results.singleWhere((r) => r.row.title == '目不转睛').reason,
        '律动',
      );
      expect(sense.daily.sources?.verified, 2);
      expect(sense.daily.sources?.searched, 2);
      expect(sense.results[2].row, isA<CloudMusicRow>());
      expect(sense.results[5].row, isA<CloudMusicRow>());
      final ordered = sense.results.map((r) => r.id).toList();
      await sense.generate(automatic: true);
      expect(sense.results.map((r) => r.id), ordered);
      expect(platform.searches, hasLength(2));
      expect(prompts, hasLength(2));
      await sense.setDailySearch(false);
      await sense.refreshDailyMix();
      expect(prompts, hasLength(3));
      expect(platform.searches, hasLength(2));
    },
  );

  test(
    'empty library still gets verified daily picks with explicit consent',
    () async {
      final prompts = await useModel(
        '{"order":[],"more":[["目不转睛","王以太","律动"]]}',
      );
      await connect();
      library.tracks.clear();
      await store.refresh();
      await sense.memory.setEnabled(true);
      await sense.budget.setLimit(SenseBudget.unlimited);
      await sense.journal.confirm([], portrait: '已确认');
      await sense.configureDaily(true, 10, searchMissing: true);
      await sense.generate(automatic: true);
      expect(sense.showingDaily, isTrue, reason: sense.notice);
      expect(prompts, hasLength(1));
      expect(sense.results.single.row.title, '目不转睛');
      expect(sense.daily.sources?.total, 0);
      expect(sense.daily.sources?.verified, 1);
    },
  );

  test(
    'daily distinguishes failed searches from no matches and keeps a good mix',
    () async {
      await useModel('{"order":[0],"more":[["目不转睛","王以太","律动"]]}');
      await connect();
      await sense.memory.setEnabled(true);
      await sense.budget.setLimit(SenseBudget.unlimited);
      await sense.journal.confirm([], portrait: '已确认');
      await sense.configureDaily(true, 10, searchMissing: true);
      platform.searchFails = true;
      await sense.generate(automatic: true);
      expect(sense.showingDaily, isTrue, reason: sense.notice);
      expect(sense.daily.sources?.searched, 1);
      expect(sense.daily.sources?.unanswered, 1);
      expect(sense.daily.sources?.verified, 0);
      final saved = DailySettings(dir);
      await saved.load();
      expect(saved.sources?.unanswered, 1);
      platform.searchFails = false;
      await sense.refreshDailyMix();
      expect(sense.daily.sources?.verified, 1);
      expect(sense.daily.sources?.unanswered, 0);
      final mixed = List.of(sense.daily.ids);
      expect(mixed.where((id) => id.startsWith('cloud:')), hasLength(1));
      platform.searchFails = true;
      await sense.refreshDailyMix();
      expect(sense.dailyFailed, isTrue);
      expect(sense.showingDaily, isTrue);
      expect(sense.results.map((r) => r.id), mixed);
      expect(sense.daily.sources?.verified, 1);
      expect(sense.notice, contains('已保留今日歌单'));
    },
  );

  test(
    'online discovery asks for works and verifies the exact artist and version',
    () async {
      final prompts = await useModel('{"songs":[["星球坠落","艾热","旋律说唱"]]}');
      await connect();
      await sense.memory.setEnabled(true);
      await sense.journal.confirm([], portrait: '清亮人声');
      await sense.generate(
        template: const SenseIntent(mode: SenseMode.discover),
        mixTarget: senseTarget(sense.ai!),
        limit: 1,
        search: (terms, _) async => true,
      );
      expect(sense.activity?.discoverShortcut, isTrue);
      expect(prompts.single, contains('清亮人声'));
      expect(prompts.single, contains('发现没听过的歌'));
      expect(platform.searches, ['艾热 星球坠落']);
      expect((sense.results.single.row as CloudMusicRow).item.id, '504');
    },
  );

  test('daily changes only once on the next local day', () async {
    final prompts = await useModel('{"order":[1,0]}');
    await sense.memory.setEnabled(true);
    await sense.budget.setLimit(SenseBudget.unlimited);
    await sense.journal.confirm([], portrait: '已确认');
    await sense.configureDaily(true, 10);
    await sense.generate(automatic: true);
    expect(prompts, hasLength(1));
    final yesterday = DateTime.now()
        .subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
    sense.daily.day = sense.daily.attempt = yesterday;
    await sense.setDailyCount(20);
    await sense.generate(automatic: true);
    expect(prompts, hasLength(2));
    expect(sense.results.length, greaterThan(10));
    final ids = sense.results.map((r) => r.id).toList();
    await sense.generate(automatic: true);
    expect(prompts, hasLength(2));
    expect(sense.results.map((r) => r.id), ids);
  });

  test('fixed daily order survives settings and failed refresh', () async {
    final prompts = await useModel(
      '{"order":[3,2,1,0]}',
      retryReply: 'bad reply',
    );
    await sense.memory.setEnabled(true);
    await sense.budget.setLimit(SenseBudget.unlimited);
    await sense.journal.confirm([], portrait: '已确认');
    await sense.configureDaily(true, 10);
    await sense.generate(automatic: true);
    final original = sense.results.map((r) => (r.id, r.reason)).toList();
    expect(original, hasLength(10));
    await sense.setDailyCount(20);
    await sense.book.remember(const SenseIntent(excludeLive: true));
    await sense.generate(automatic: true);
    expect(sense.results.map((r) => (r.id, r.reason)), original);
    expect(prompts, hasLength(1));
    await sense.refreshDailyMix();
    expect(prompts, hasLength(2));
    expect(sense.showingDaily, isTrue);
    expect(sense.notice, contains('已保留今日歌单'));
    expect(sense.results.map((r) => (r.id, r.reason)), original);
    await sense.generate(automatic: true);
    expect(prompts, hasLength(2));
    expect(sense.results.map((r) => (r.id, r.reason)), original);
  });

  test('today cache respects new exclusions without another model call or a fake missing file', () async {
    final prompts = await useModel('{"order":[0,1,2]}');
    await sense.memory.setEnabled(true);
    await sense.budget.setLimit(SenseBudget.unlimited);
    await sense.journal.confirm([], portrait: '已确认');
    await sense.configureDaily(true, 10);
    await sense.generate(automatic: true);
    final original = sense.results;
    expect(original, hasLength(10));
    final excluded = original.first.row.artist;
    final remaining = original
        .where((r) => r.row.artist != excluded)
        .map((r) => r.id)
        .toList();
    expect(remaining, isNotEmpty);
    await sense.book.remember(SenseIntent(excludedArtist: excluded));
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue);
    expect(sense.results.map((r) => r.id), remaining);
    expect(sense.notice, contains('排除条件'));
    expect(sense.missing, isEmpty);
    expect(prompts, hasLength(1));
    await sense.book.forgetRule(sense.book.rules.single);
    await sense.generate(automatic: true);
    expect(sense.results.map((r) => r.id), original.map((r) => r.id));
    expect(prompts, hasLength(1));
  });

  test(
    'legacy daily IDs recover saved tracks and summarize unknown titles',
    () async {
      final prompts = await useModel('{"order":[1,0]}');
      await connect();
      await sense.memory.setEnabled(true);
      await sense.budget.setLimit(SenseBudget.unlimited);
      await sense.journal.confirm([], portrait: '已确认');
      await sense.configureDaily(true, 10);
      await sense.generate(automatic: true);
      const row = CloudMusicRow((
        platform: AccountPlatform.qq,
        web: false,
      ), AccountItem('991', '找回的歌', '歌手'));
      final id = senseCloudId(row, player.historyAccount(row.source)!);
      await sense.book.saveMix('已保存', [MixRef.fromRow(id, row)]);
      sense.daily.ids = [id, 'local:unknown1', 'local:unknown2'];
      sense.daily.refs = {};
      await sense.generate(automatic: true);
      expect(sense.results.single.row.title, '找回的歌');
      expect(sense.daily.refs[id]?.remote, '991');
      expect(sense.missingSummary, '今日推荐已恢复 1 首，另有 2 首未能恢复');
      expect(prompts, hasLength(1));
    },
  );

  test('daily restores platform tracks without a feed and never fills unavailable slots', () async {
    final prompts = await useModel('{"order":[1,0]}');
    await connect();
    await sense.memory.setEnabled(true);
    await sense.budget.setLimit(SenseBudget.unlimited);
    await sense.journal.confirm([], portrait: '已确认');
    await sense.configureDaily(true, 10);
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    const row = CloudMusicRow((
      platform: AccountPlatform.qq,
      web: false,
    ), AccountItem('991', '平台限时推荐', '云歌手'));
    final id = senseCloudId(row, player.historyAccount(row.source)!);
    final ids = [
      sense.daily.ids.first,
      id,
      'local:missing',
      sense.daily.ids.last,
    ];
    sense.daily.ids = ids;
    sense.daily.refs[id] = MixRef.fromRow(id, row);
    await sense.daily.save();
    final ai = sense.ai;
    await sense.memory.flush();
    sense.dispose();
    cloud.dispose();
    await startSense(ai: ai);
    final calls = platform.pages.length;
    await sense.generate(automatic: true);
    expect(sense.results.map((r) => r.id), [ids.first, id, ids.last]);
    expect(sense.results[1].row.title, row.title);
    expect(sense.missing, hasLength(1));
    expect(sense.missingSummary, '今日推荐已恢复 3 首，另有 1 首未能恢复');
    expect(sense.daily.ids, ids);
    expect(prompts, hasLength(1));
    expect(platform.pages, hasLength(calls));
  });

  test('daily AI respects opt-in, readiness, private inputs and restart cache', () async {
    final prompts = await useModel('{"order":[3,2,1,0]}');
    await sense.memory.setEnabled(true);
    await sense.configureDaily(true, 10);
    await sense.generate(automatic: true);
    expect(prompts, isEmpty);
    await sense.journal.confirm([], portrait: '已确认');
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    expect(sense.results, hasLength(10));
    expect(
      prompts.single,
      hasDesktopWorkspace ? contains('已确认') : isNot(contains('歌手 0')),
    );
    expect(prompts.single, isNot(contains(dir.path)));
    expect(deck.current, isNull);
    final ids = sense.results.map((r) => r.id).toList();
    final ai = sense.ai;
    await sense.memory.flush();
    sense.dispose();
    cloud.dispose();
    final now = DateTime.now().millisecondsSinceEpoch;
    await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
      jsonEncode({
        'version': 1,
        'enabled': true,
        'events': [
          [ids[0], now - 2000, '', 1, 'ab', 'listen'],
          [ids[1], now - 1000, '', -2, 'ab', 'skip'],
          [ids[2], now, '', 2, 'ab', 'completed'],
        ],
      }),
    );
    await startSense(ai: ai);
    expect(
      sense.canDaily,
      true,
      reason:
          "learning ${sense.learning} mature ${sense.mature} enabled ${sense.dailyEnabled} profile ${sense.journal.portrait} ids ${sense.daily.ids.length} budget ${sense.budget.limit}",
    );
    expect(
      sense.memory.events.map((e) => e.reason),
      containsAll(['listen', 'skip', 'completed']),
    );
    await sense.generate(automatic: true);
    expect(sense.results.map((r) => r.id), ids);
    expect(prompts, hasLength(1));
    await sense.configureDaily(false, 10);
    expect(sense.daily.ids, isEmpty);
  });

  test(
    'daily memory is scoped and failed ranking retries only on demand',
    () async {
      final id = senseTrackId(library.tracks.first)!;
      await File(p.join(dir.path, 'sense-memory.json')).writeAsString(
        jsonEncode({
          'version': 1,
          'enabled': true,
          'events': [
            [
              id,
              DateTime.now().millisecondsSinceEpoch,
              '',
              1,
              'ab',
              'listen',
              false,
              45000,
              false,
            ],
            [
              id,
              DateTime.now().millisecondsSinceEpoch,
              '',
              6,
              'ab',
              'favorite',
            ],
          ],
        }),
      );
      final prompts = await useModel(
        '{}',
        retryReply: jsonEncode({
          'order': [1, 0],
          'via': [
            [1, 7, 0],
            [1, 0, 77],
            [1, 0, 0],
            [1, 1, 0],
            [0, 1, 0],
            [4, 1, 0],
            [2, 0, 'invented title'],
          ],
        }),
      );
      await store.toggleFavorite(library.tracks[2]);
      await sense.journal.confirm([], portrait: '偏好低音提琴');
      await sense.configureDaily(true, 10);
      await sense.generate(automatic: true);
      expect(sense.dailyFailed, isTrue, reason: sense.notice);
      expect(sense.notice, contains('歌单格式'));
      expect(sense.selectionProgress!.failedSteps, isNotEmpty);
      expect(sense.selectionProgress!.status, contains('本地'));
      expect(sense.results, hasLength(10));
      expect(sense.results.map((p) => p.row.title), isNot(contains('曲目 2')));
      expect(sense.results.map((p) => p.row.title), isNot(contains('曲目 0')));
      final prompt = prompts.single;
      expect(prompt, contains('偏好低音提琴'));
      expect(prompt, contains('"近7天常听":[["曲目 0","歌手 0",1]]'));
      expect(prompt, contains('"收藏示例":[["曲目 2","歌手 2"]]'));
      expect(prompt, contains('"via"'));
      expect(prompt, isNot(contains(dir.path)));
      expect(prompt, isNot(contains(id)));
      await sense.generate(automatic: true);
      expect(sense.notice, contains('歌单格式'));
      expect(prompts, hasLength(1));
      await sense.retryDailyMix();
      expect(sense.showingDaily, isTrue, reason: sense.notice);
      expect(sense.dailyFailed, isFalse);
      expect(sense.selectionProgress!.failedSteps, isEmpty);
      expect(sense.selectionProgress!.steps, contains('AI 挑选今日歌曲'));
      expect(sense.selectionProgress!.status, contains('10'));
      expect(sense.results.map((p) => p.row.title), isNot(contains('曲目 2')));
      expect(sense.results.map((p) => p.row.title), isNot(contains('曲目 0')));
      expect(sense.previewRun!.tokens, 307);
      final explanations = sense.results.map((pick) => pick.reason);
      expect(explanations, contains('AI 参考了你的收藏《曲目 2》'));
      expect(explanations, contains('AI 参考了近期点播的《曲目 0》'));
      expect(explanations.where((s) => s.startsWith('AI 参考了')), hasLength(2));
      expect(explanations.join(), isNot(contains('invented title')));
      final originalReasons = explanations.toList();
      final original = sense.results.map((r) => r.id).toList();
      final liked = sense.results.first;
      await store.toggleFavorite(
        library.tracks.firstWhere((s) => senseTrackId(s) == liked.id),
      );
      await sense.retryDailyMix();
      await sense.generate(automatic: true);
      expect(sense.results.map((r) => r.id), original);
      expect(sense.results.map((r) => r.reason), originalReasons);
      expect(prompts, hasLength(2));
      await sense.refreshDailyMix();
      expect(sense.results.map((r) => r.id), isNot(contains(liked.id)));
      expect(prompts, hasLength(3));
      await sense.configureDaily(false, 10);
      await sense.generate(automatic: true);
      expect(prompts, hasLength(3));
      expect(sense.results, isNotEmpty);
    },
    skip: !hasDesktopWorkspace,
  );

  test('daily links can cite every sent favorite past four and ignore malformed rows', () async {
    final prompts = await useModel(
      jsonEncode({
        'order': List.generate(7, (i) => i),
        'via': [
          for (var i = 0; i < 15; i++) [0, 0, -1],
          [8, 0, 0],
          [0, 0, 'untrusted'],
          for (var i = 0; i < 6; i++) [i, 0, i],
          [6, 0, 0],
          [6, 0, 6],
        ],
      }),
    );
    await sense.memory.setEnabled(true);
    for (final song in library.tracks.take(6)) {
      await store.toggleFavorite(song);
    }
    await sense.journal.confirm([], portrait: '偏爱吉他');
    await sense.configureDaily(true, 10);
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    expect(prompts.single, contains('最多10组'));
    final reasons = sense.results.map((r) => r.reason).toList();
    expect(reasons.where((r) => r.startsWith('AI 参考了')), hasLength(6));
    for (var i = 0; i < 6; i++) {
      expect(reasons, contains('AI 参考了你的收藏《曲目 $i》'));
    }
    expect(reasons.where((r) => r.startsWith('本机补选')), hasLength(3));
    expect(reasons.join(), isNot(contains('untrusted')));
    await sense.generate(automatic: true);
    expect(sense.results.map((r) => r.reason), reasons);
    expect(prompts, hasLength(1));
  }, skip: !hasDesktopWorkspace);

  test('partial daily order keeps AI cues and local fills distinct, including on cache replay', () async {
    final prompts = await useModel(
      jsonEncode({
        'order': [2, 2, -3, 999, 0],
        'via': [
          [999, 2, 1],
          [1, 2, 0],
          [0, 2, 77],
          [0, 2, 'invented'],
          [2, 2, 0],
          [2, 2, 1],
        ],
      }),
    );
    await sense.memory.setEnabled(true);
    await sense.journal.confirm([], portrait: '旋律');
    await sense.configureDaily(true, 10);
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    final rows = jsonDecode(prompts.single.split('\n').last) as List;
    expect(sense.results.first.row.title, rows[2][0]);
    expect(sense.results.first.reason, 'AI 推荐听听这首的副歌旋律');
    expect(sense.results[1].reason, 'AI 为你选了这首，换换口味');
    expect(
      sense.results.skip(2).map((r) => r.reason),
      everyElement('本机补选，换换口味'),
    );
    expect(sense.memory.events, isEmpty);
    final ids = sense.results.map((r) => r.id).toList();
    sense.daily.reasons[ids[0]] = '探索曲库';
    sense.daily.reasons[ids[1]] = 'Explore your library';
    await sense.daily.save();
    final ai = sense.ai!;
    sense.dispose();
    cloud.dispose();
    await startSense(ai: ai);
    await sense.generate(automatic: true);
    expect(sense.results.map((r) => r.id), ids);
    expect(
      sense.results.take(2).map((r) => r.reason),
      everyElement('换换口味，试试这首'),
    );
    expect(sense.results.last.reason, '本机补选，换换口味');
    expect(prompts, hasLength(1));
  }, skip: !hasDesktopWorkspace);

  test('daily explanation budget scales to 50 then shrinks before dropping candidates', () async {
    final prompts = await useModel(
      jsonEncode({
        'order': List.generate(50, (i) => i),
        'via': [
          for (var i = 0; i < 50; i++) [i, 2, i % 7],
        ],
      }),
    );
    for (var i = 18; i < 50; i++) {
      final track = song(i);
      await File(track.path).create();
      library.tracks.add(track);
    }
    await store.refresh();
    await connect();
    await sense.memory.setEnabled(true);
    await sense.journal.confirm([], portrait: '旋律');
    await sense.configureDaily(true, 50, searchMissing: true);
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    expect(prompts.single, contains('最多50组'));
    expect(prompts.single, contains('另推荐12首'));
    expect(sense.results, hasLength(50));
    expect(
      sense.results.map((r) => r.reason),
      everyElement(startsWith('AI 推荐听听')),
    );
    final bytes = utf8.encode(prompts.single).length;
    // Preserve the manual allowance, transport overhead, order and 12 extra picks.
    final floor = bytes + 2400 + 32 + 384 + 12 * 80;
    for (final (extra, expected) in [
      (50 * 16, 50),
      (50 * 16 - 1, 49),
      (0, 0),
    ]) {
      await sense.budget.setLimit(sense.budget.used + floor + extra);
      await sense.refreshDailyMix();
      expect(sense.dailyFailed, isFalse, reason: sense.notice);
      expect(sense.results, hasLength(50));
      expect(
        sense.results.where((r) => r.reason.startsWith('AI 推荐听听')),
        hasLength(expected),
      );
      expect(prompts.last.contains('"via"'), expected > 0);
    }
    expect(prompts, hasLength(4));
  }, skip: !hasDesktopWorkspace);

  test('manual AI mixes only attribute valid returned rows to AI', () async {
    final prompts = await useModel('{"order":[1,1,-5,9999]}');
    await sense.generate(
      template: const SenseIntent(),
      mixTarget: senseTarget(sense.ai!),
      limit: 4,
    );
    expect(prompts, hasLength(1));
    expect(sense.results, hasLength(4));
    expect(sense.results.first.reason, 'AI 为你选了这首，换换口味');
    expect(
      sense.results.skip(1).map((r) => r.reason),
      everyElement('本机补选，换换口味'),
    );
  }, skip: !hasDesktopWorkspace);

  test(
    'only actual daily feed entries get a platform daily explanation',
    () async {
      final prompts = await useModel('{"order":[1]}');
      library.tracks.clear();
      await store.refresh();
      await connect();
      platform.feed = (_) => AccountPage(
        [
          for (var i = 0; i < 4; i++)
            AccountItem('${100 + i}', '今日歌曲 $i', '艺人 $i', durationMs: 180000),
        ],
        null,
        personalized: true,
      );
      await sense.memory.setEnabled(true);
      await sense.journal.confirm([], portrait: '旋律');
      await sense.configureDaily(true, 10);
      await sense.generate(automatic: true);
      expect(sense.showingDaily, isTrue, reason: sense.notice);
      expect(prompts.single, contains('最多4组'));
      expect(sense.results, hasLength(4));
      expect(sense.results.first.reason, 'AI 选自平台每日推荐');
      expect(
        sense.results.skip(1).map((r) => r.reason),
        everyElement('本机补选 · 来自平台每日推荐'),
      );
      final saved = sense.results.map((r) => r.reason).toList();
      await sense.generate(automatic: true);
      expect(sense.results.map((r) => r.reason), saved);
      expect(prompts, hasLength(1));
    },
    skip: !hasDesktopWorkspace,
  );

  test('an artist connection to a saved song is factual even without a model citation', () async {
    await store.toggleFavorite(library.tracks.first);
    final prompts = await useModel(
      jsonEncode({
        'order': List.generate(17, (i) => i),
        'via': [
          for (var i = 0; i < 17; i++) [i, 2, 1],
        ],
      }),
    );
    await sense.memory.setEnabled(true);
    await sense.journal.confirm([], portrait: '旋律');
    await sense.configureDaily(true, 20);
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    expect(prompts.single, contains('曲目 0'));
    final linked = sense.results.singleWhere(
      (r) => r.reason.contains('《曲目 0》'),
    );
    expect(linked.row.artist, '歌手 0');
    expect(linked.reason, '你收藏过 TA 的《曲目 0》');
    expect(sense.results.where((r) => r.reason.startsWith('AI 参考')), isEmpty);
  }, skip: !hasDesktopWorkspace);

  test('a clipped favorite is never named and demotion takes priority over AI cues', () async {
    final title = '歌名' * 23;
    final track = LibraryTrack(
      path: library.tracks.first.path,
      title: title,
      artist: '歌手 0',
      album: '收藏',
      durationMs: 180000,
    );
    library.tracks[0] = track;
    await store.refresh();
    await store.toggleFavorite(track);
    final prompts = await useModel(
      jsonEncode({
        'order': List.generate(17, (i) => i),
        'via': [
          for (var i = 0; i < 17; i++) [i, 0, 0],
          for (var i = 0; i < 17; i++) [i, 2, 1],
        ],
      }),
    );
    await sense.memory.setEnabled(true);
    await sense.journal.confirm([], portrait: '旋律');
    await sense.journal.edit(
      null,
      const TasteNote('歌手 1', locked: true, less: true),
    );
    await sense.configureDaily(true, 20);
    await sense.generate(automatic: true);
    expect(sense.showingDaily, isTrue, reason: sense.notice);
    expect(prompts.single, contains('歌名' * 20));
    expect(prompts.single, isNot(contains(title)));
    expect(sense.results.map((r) => r.reason).join(), isNot(contains('歌名')));
    final demoted = sense.results.where((r) => r.row.artist == '歌手 1');
    expect(demoted, isNotEmpty);
    expect(demoted.map((r) => r.reason), everyElement(contains('少听偏好')));
  }, skip: !hasDesktopWorkspace);

  test('legacy daily consent stays local until confirmed', () async {
    final prompts = await useModel('{"order":[0,1]}');
    await sense.memory.setEnabled(true);
    await sense.journal.confirm([], portrait: '喜欢打击乐');
    await sense.configureDaily(true, 10);
    sense.daily.personalized = false;
    await sense.setDailyCount(20);
    expect(sense.needsDailyConsent, isTrue);
    await sense.generate(automatic: true);
    await sense.retryDailyMix();
    expect(prompts, isEmpty);
    expect(sense.results, isNotEmpty);
    await sense.configureDaily(true, 20);
    await sense.generate(automatic: true);
    expect(prompts.single, contains('喜欢打击乐'));
    expect(sense.needsDailyConsent, isFalse);
  }, skip: !hasDesktopWorkspace);

  test('low allowance keeps room for a manual request', () async {
    final prompts = await useModel('{"tags":["爵士"]}');
    await sense.memory.setEnabled(true);
    await sense.journal.confirm([], portrait: '已确认');
    await sense.budget.setLimit(3000);
    await sense.configureDaily(true, 30);
    await sense.generate(automatic: true);
    expect(prompts, isEmpty);
    expect(sense.results, isNotEmpty);
    expect(sense.notice, contains('额度不足'));
    await sense.retryDailyMix();
    expect(prompts, isEmpty);
    await sense.generate(text: '想听爵士', useAi: true);
    expect(prompts, hasLength(1));
  });

  test(
    'daily ranking keeps valid model order without reserving familiar slots',
    () {
      final groups = [
        for (int i = 0; i < 60; i++)
          i < 30
              ? 0
              : i < 40
              ? 1
              : i < 50
              ? 2
              : 3,
      ];
      final order = dailyOrder('{"order":[59,59,88,-1,1]}', groups, 30);
      expect(order.toSet(), hasLength(30));
      expect(
        [for (int g = 0; g < 4; g++) order.where((i) => groups[i] == g).length],
        [10, 0, 10, 10],
      );
      expect(dailyOrder('{"order":[1]}', [0, 0, 0], 30), [1, 0, 2]);
    },
  );

  test('growth counts valid listens and skips do not add time', () {
    final events = [
      for (int i = 0; i < 100; i++)
        SenseEvent(
          id: 's$i',
          time: DateTime(2026, 1, 1 + i % 5),
          scene: '',
          weight: 1,
          session: 's',
          reason: 'listen',
          heardMs: 180000,
        ),
      SenseEvent(
        id: 'skip',
        time: DateTime(2026, 3, 1),
        scene: '',
        weight: -1,
        session: 's',
        reason: 'skip',
        heardMs: 9000,
      ),
    ];
    final p = ListeningProgress(events, 0, 0);
    expect(p.hours, 5);
    expect(p.distinct, 100);
    expect(p.days, 5);
    expect(p.fraction, 1);
    expect(ListeningProgress([], 10, 20).fraction, lessThan(1));
    final combined = ListeningProgress(
      events,
      0,
      0,
      platformDates: {'2026-01-05', '2026-01-06', '2026-01-07'},
    );
    expect(combined.days, 7);
    expect(combined.ms, p.ms);
    expect(combined.distinct, p.distinct);
    final partial = ListeningProgress(
      events.take(50).toList(),
      0,
      0,
      platformDates: {'2026-01-01'},
      platformArtistDays: 75,
    );
    expect(partial.fraction, .75);
  });

  test('an explicit AI request sends just the intent, templates and budget fallback stay local', () async {
    final prompts = await useModel('{"tags":["爵士"]}');
    await sense.memory.setEnabled(true);
    await store.toggleFavorite(library.tracks.first);
    expect(sense.memory.count, 1);
    await sense.generate(text: '来点夜色里的即兴', useAi: true);
    expect(prompts.single, contains('来点夜色里的即兴'));
    for (final private in [
      dir.path,
      '曲目 0',
      '歌手 0',
      sense.memory.events.single.id,
      'test-model-key',
    ]) {
      expect(prompts.single, isNot(contains(private)));
    }
    expect(sense.budget.used, 307);
    expect(sense.results, hasLength(9));
    expect(sense.intent.tags, ['爵士']);
    await sense.book.saveRecipe('夜色', sense.intent);
    await sense.generate(template: sense.book.recipes['夜色'], useAi: true);
    expect(sense.results, hasLength(9));
    await sense.budget.setLimit(0);
    await sense.generate(text: '想听摇滚', useAi: true);
    expect(sense.intent.tags, ['摇滚']);
    expect(sense.results, hasLength(9));
    expect(prompts, hasLength(1));
    expect(sense.budget.calls, 1);
    await store.clearHistory();
    expect(sense.memory.events, isEmpty);
    expect(sense.book.recipes.keys, ['夜色']);
  });

  test(
    'Mac editor verifies song credits, avoids variants and refills once',
    () async {
      final prompts = await useModel(
        '{"songs":[["星球坠落","艾热","副歌旋律和说唱交替"],["找不到","甲","流畅旋律"]]}',
        retryReply: '{"songs":[["目不转睛","王以太","轻盈的旋律线"]]}',
      );
      await connect();
      await sense.journal.confirm([], portrait: '偏好抒情旋律');
      await store.toggleFavorite(library.tracks.first);
      var approvals = 0;
      final progress = <String>[];
      await sense.generate(
        text: '想听一些中文旋律说唱',
        useAi: true,
        mixTarget: senseTarget(sense.ai!),
        limit: 2,
        search: (terms, _) async {
          approvals++;
          final activity = sense.activity!;
          activity.addListener(() => progress.add(activity.detail));
          expect(terms, ['艾热 星球坠落', '甲 找不到']);
          return true;
        },
      );
      expect(sense.results.map((r) => r.row.title), [
        '星球坠落',
        '目不转睛',
      ], reason: sense.notice);
      expect(sense.results.first.row.artist, '艾热、李佳隆');
      expect(sense.results.first.reason, '副歌旋律和说唱交替');
      expect(prompts.first, contains('偏好抒情旋律'));
      expect(prompts.first, contains('曲目 0'));
      expect(prompts.first, isNot(contains(dir.path)));
      expect(prompts, hasLength(2));
      expect(approvals, 1);
      expect(sense.previewRun!.tokens, 614);
      expect(sense.activity!.done, isTrue);
      expect(sense.activity!.tokens, 614);
      expect(sense.activity!.candidates, hasLength(3));
      expect(sense.activity!.matchedCount, 2);
      expect(
        progress.any((s) => s.contains('目不转睛') && s.contains('1/1')),
        isTrue,
      );
      expect(platform.searches, ['艾热 星球坠落', '甲 找不到', '王以太 目不转睛']);
    },
    skip: !hasDesktopWorkspace,
  );

  test(
    'Mac editor respects skipped search without a second AI request',
    () async {
      final prompts = await useModel('{"songs":[["星球坠落","艾热","旋律说唱"]]}');
      await connect();
      await sense.generate(
        text: '想听点旋律说唱',
        useAi: true,
        mixTarget: senseTarget(sense.ai!),
        search: (_, _) async => false,
      );
      expect(prompts, hasLength(1));
      expect(platform.searches, isEmpty);
      expect(sense.previewRun!.fallback, isTrue);
      expect(sense.previewRun!.tokens, 307);
      expect(sense.notice, contains('本地选歌'));
    },
    skip: !hasDesktopWorkspace,
  );

  test(
    'Mac catalog continues after title deduplication and stops at the goal',
    () async {
      await connect();
      platform.paged = true;
      var approvals = 0;
      await sense.generate(
        text: '想听薛之谦',
        search: (_, _) async {
          approvals++;
          return true;
        },
      );
      expect(approvals, 1);
      expect(platform.offsets, [0, 10, 20, 30, 40, 50]);
      expect(sense.results.map((r) => r.row.title).toSet(), hasLength(20));
      expect(sense.previewRun!.platformResults, 60);
      expect(sense.previewRun!.stats.eligible, greaterThanOrEqualTo(50));
      platform.offsets.clear();
      await sense.generate(
        text: '想听薛之谦',
        limit: 7,
        search: (_, _) async => true,
      );
      expect(platform.offsets, [0]);
      expect(sense.results, hasLength(7));
    },
    skip: !hasDesktopWorkspace,
  );

  test('unknown names can leave the playlists only by approved catalog search; remix reuses verified results', () async {
    await connect();
    await sense.generate(text: '薛之谦');
    expect(sense.results, isEmpty);
    expect(platform.searches, isEmpty);
    await sense.generate(
      text: '想听薛之谦',
      search: (terms, platforms) async {
        expect(terms, ['薛之谦']);
        expect(platforms, hasLength(1));
        return true;
      },
    );
    expect(platform.searches, ['薛之谦']);
    if (hasDesktopWorkspace) expect(sense.notice, contains('找到 8 首'));
    expect(sense.results, hasLength(8));
    expect(
      sense.results.every(
        (p) => p.row is CloudMusicRow && p.row.artist == '薛之谦',
      ),
      isTrue,
    );
    final removed = sense.results.first.id;
    sense.remove(removed);
    await sense.generate(template: sense.intent, remix: true);
    expect(sense.results, hasLength(7));
    expect(sense.results.map((p) => p.id), isNot(contains(removed)));
    expect(platform.searches, hasLength(1));
    expect(sense.budget.calls, 0);
    expect(deck.tracks, isEmpty);
  });

  test('style search honors the named artist when AI misreads similar as the playing song', () async {
    final prompts = await useModel(
      '{"mode":"similar","keyword":"薛之谦","tags":["流行","国语"],"queries":["林宥嘉"]}',
    );
    await connect();
    await deck.open([library.tracks.first], 0);
    const request = '想听类似薛之谦类型的情歌';
    await sense.generate(
      text: request,
      useAi: true,
      refresh: true,
      search: (terms, _) async => true,
    );
    expect(prompts.single, contains(request));
    expect(sense.budget.calls, 1);
    expect(platform.searches, ['薛之谦', '林宥嘉']);
    final run = sense.previewRun!;
    expect(run.terms, platform.searches);
    expect(run.platforms, hasLength(1));
    expect(run.tokens, sense.budget.used);
    expect(run.tokens, greaterThan(0));
    expect(run.order, hasLength(9));
    expect(
      run.stats.candidates - run.stats.eligible,
      run.stats.filtered.values.fold<int>(0, (count, n) => count + n),
    );
    expect(sense.results, hasLength(9), reason: sense.notice);
    expect(sense.results.map((p) => p.row.artist).toSet(), {'薛之谦', '林宥嘉'});
    expect(describeIntent(sense.intent), contains('参考薛之谦的风格'));
    if (hasDesktopWorkspace) {
      expect(sense.notice, contains('找到 9 首'));
    } else {
      expect(sense.notice, isNull);
    }
    expect(deck.current?.path, library.tracks.first.path);
    expect(output.loaded, hasLength(1));
  });

  test('named artist style finds untagged platform songs without a playing reference', () async {
    await connect();
    await sense.generate(
      text: '想听类似薛之谦类型的情歌',
      refresh: true,
      search: (terms, platforms) async {
        expect(terms, ['薛之谦']);
        expect(platforms, hasLength(1));
        return true;
      },
    );
    expect(platform.searches, ['薛之谦']);
    expect(sense.results, hasLength(8), reason: sense.notice);
    expect(sense.results.every((p) => p.row.artist == '薛之谦'), isTrue);
    expect(deck.tracks, isEmpty);
    expect(sense.budget.calls, 0);
    await deck.open([library.tracks.first], 0);
    await sense.generate(template: sense.intent, remix: true);
    expect(sense.results, hasLength(8), reason: sense.notice);
    expect(sense.results.every((p) => p.row.artist == '薛之谦'), isTrue);
    expect(deck.current?.path, library.tracks.first.path);
    expect(platform.searches, hasLength(1));
  });

  test('pausing or clearing learning cancels pending preview and radio, keeps explicitly saved music', () async {
    await connect();
    await sense.memory.setEnabled(true);
    await sense.generate(limit: 6);
    await sense.save('保留歌单');
    await sense.play(continuous: true);
    expect(sense.radio, isTrue);
    final queue = deck.tracks;
    final asked = Completer<void>(), choice = Completer<bool>();
    final pending = sense.generate(
      text: '薛之谦',
      search: (terms, platforms) {
        asked.complete();
        return choice.future;
      },
    );
    await asked.future.timeout(const Duration(seconds: 3));
    await sense.memory.clear();
    choice.complete(true);
    await pending;
    expect(sense.radio, isFalse);
    expect(sense.generated, isFalse);
    expect(sense.results, isEmpty);
    expect(platform.searches, isEmpty);
    expect(deck.tracks, same(queue));
    await sense.generate();
    await sense.memory.setEnabled(false);
    expect(sense.results, isEmpty);
    sense.openMix('保留歌单');
    expect(sense.results, hasLength(6));
    await store.setHistoryEnabled(false);
    expect(sense.results, isEmpty);
  });

  test('refresh, save and reopen a mixed preview, append without interruption and revoke on account switch', () async {
    await connect();
    await sense.generate();
    expect(platform.pages, isEmpty);
    expect(sense.results.every((p) => p.row is LocalMusicRow), isTrue);
    await sense.generate(refresh: true);
    expect(platform.pages, [null, '41']);
    final mixed = sense.results.map((p) => p.id).toList();
    expect(mixed, hasLength(19), reason: sense.notice);
    expect(
      sense.results.where((p) => p.row is CloudMusicRow).single.row.title,
      '云端单曲',
    );
    await sense.save('通勤');
    // Throw away the platform's page cache and reconstruct from the saved mix.
    sense.dispose();
    cloud.dispose();
    await startSense();
    sense.openMix('通勤');
    expect(sense.results.map((p) => p.id), mixed);
    expect(sense.missing, isEmpty);
    expect(platform.pages, [null, '41']);
    expect(deck.current, isNull);
    final first = library.tracks.first;
    await deck.open([first], 0);
    await deck.seek(const Duration(seconds: 13));
    await sense.append();
    expect(sense.canUndo, isTrue);
    expect(deck.tracks.skip(1).map(senseTrackId), mixed);
    expect(deck.position.value, const Duration(seconds: 13));
    expect(output.loaded, [first.path]);
    await sense.undo();
    expect(sense.canUndo, isFalse);
    expect(deck.tracks, [first]);
    expect(output.loaded, [first.path]);
    final start = sense.results.indexWhere((p) => p.row is LocalMusicRow);
    await sense.play(index: start);
    expect(deck.playing, isTrue);
    expect(deck.tracks.map(senseTrackId), mixed);
    expect(senseTrackId(deck.current!), mixed[start]);
    await accounts.logout(AccountPlatform.qq);
    await deck.savePlaybackState();
    expect(sense.results, isEmpty);
    expect(deck.tracks.whereType<TransientTrack>(), isEmpty);
    expect(deck.playing, isTrue);
    platform.account = 'second';
    await accounts.startQrLogin(AccountPlatform.qq);
    sense.openMix('通勤');
    expect(sense.missing, ['云端单曲']);
    expect(sense.results, hasLength(18));
    expect(platform.pages, [null, '41']);
  });

  test('revoking the plugin cancels pending permission and prevents stale results after reactivation', () async {
    await connect();
    await sense.generate(limit: 3);
    expect(sense.results, hasLength(3));
    final asked = Completer<void>();
    final choice = Completer<bool>();
    final pending = sense.generate(
      template: const SenseIntent(keyword: '云歌手'),
      search: (terms, platforms) {
        asked.complete();
        return choice.future;
      },
    );
    await asked.future.timeout(const Duration(seconds: 3));
    expect(sense.busy, isTrue);
    final old = registry.firstRecommender!;
    await sources.setEnabled(package, false);
    expect(old.active, isFalse);
    expect(sense.busy, isFalse);
    expect(sense.results, isEmpty);
    expect(sense.generated, isFalse);
    await sources.setEnabled(package, true);
    sense.select(registry.firstRecommender!);
    await sense.generate(limit: 5);
    final current = sense.results;
    choice.complete(true);
    await pending;
    expect(sense.results, same(current));
    expect(current, hasLength(5));
    expect(platform.searches, isEmpty);
    expect(deck.tracks, isEmpty);
  });

  test('continuous playback refills once at three remaining, preserves the queue and stops on manual edits', () async {
    await sense.generate(limit: 5);
    await deck.setMode(PlayMode.shuffle);
    await sense.play(continuous: true);
    expect(deck.mode, PlayMode.sequential);
    expect(sense.radio, isTrue);
    final original = deck.tracks;
    expect(original, hasLength(5));
    await deck.step(1);
    expect(deck.tracks, same(original));
    final refill = Completer<void>();
    void changed() {
      if (sense.canUndo && !refill.isCompleted) refill.complete();
    }

    sense.addListener(changed);
    await deck.step(1);
    await refill.future.timeout(const Duration(seconds: 6));
    sense.removeListener(changed);
    expect(sense.radioHint, isNotNull);
    expect(deck.index, 2);
    expect(deck.tracks.take(original.length), original);
    expect(deck.tracks, hasLength(15));
    expect(deck.tracks.map(senseTrackId).toSet(), hasLength(15));
    expect(output.loaded, hasLength(3));
    expect(sense.budget.calls, 0);
    await deck.playNext(library.tracks.first);
    expect(sense.radio, isFalse);
    await sense.undo();
    expect(deck.tracks, hasLength(6));
    expect(deck.upcomingTrack, library.tracks.first);
    expect(output.loaded, hasLength(3));
  });

  test(
    'uninstall stops learning and radio without stopping or replacing playback',
    () async {
      await sense.memory.setEnabled(true);
      await sense.generate(limit: 4);
      await sense.play(continuous: true);
      final queue = deck.tracks;
      expect(sense.radio, isTrue);
      await sources.uninstall(package);
      expect(registry.firstRecommender, isNull);
      expect(sense.radio, isFalse);
      expect(sense.results, isEmpty);
      expect(deck.tracks, same(queue));
      expect(deck.playing, isTrue);
      expect(output.loaded, hasLength(1));
      await store.toggleFavorite(library.tracks.first);
      expect(sense.memory.events, isEmpty);
      await deck.step(1);
      expect(deck.tracks, same(queue));
      expect(sense.canUndo, isFalse);
    },
  );
}
