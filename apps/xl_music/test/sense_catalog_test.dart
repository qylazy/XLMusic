import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/cloud_library.dart';
import 'package:xl_music/src/cloud_playback.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sense/book.dart';
import 'package:xl_music/src/sense/catalog.dart';
import 'package:xl_music/src/sense/recommend.dart';
import 'package:xl_music/src/sense/tags.dart';
import 'package:xl_music/src/unified_music.dart';

import 'cloud_ui_output.dart';

const _qq = AccountPlatform.qq;
const _net = AccountPlatform.netease;
const _local = LibraryTrack(
  path: '/secret/path.mp3',
  title: '本地歌曲',
  artist: '本地歌手',
  album: 'Jazz',
  durationMs: 210000,
);
const _terms = ['云歌手'];
const _credential = 'private-login-data';

final class _Library extends Fake implements Library {
  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => offset == 0 ? [_local] : [];
}

final class _MusicPlatform extends Fake
    implements QrAccountProvider, QrStreamProvider, QrSearchProvider {
  _MusicPlatform(this.id);
  final String id;
  String accountId = 'one';
  final searches = <String>[];
  final pages = <String?>[];
  final failedPages = <String?>{};
  final started = Completer<void>();
  Completer<void>? stall;
  @override
  final methods = const {'app': 'Music App'};
  @override
  final hosts = const ['music.example.invalid'];

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'test',
        interval: const Duration(milliseconds: 1),
      );
  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: _credential);
  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => AccountProfile(accountId, '测试账号');
  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    pages.add(playlistId);
    if (failedPages.remove(playlistId)) throw StateError('retryable');
    return AccountPage([
      if (playlistId == null)
        const AccountItem('21', '歌单而非歌曲', '用户')
      else
        const AccountItem('13', '歌单内歌曲', '云歌手'),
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
    if (!started.isCompleted) started.complete();
    await stall?.future;
    return AccountPage([
      AccountItem(id, '歌单外曲目$id', '云歌手', album: '专辑', durationMs: 185000),
      const AccountItem('43', '无关结果', '无关歌手'),
      const AccountItem(' ', '没有编号', '云歌手'),
      const AccountItem('42', '', '云歌手'),
    ], null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AccountController accounts;
  late CloudLibrary cloud;
  late CloudPlayback playback;
  late PlaybackDeck deck;
  late CollectionStore store;
  late SenseTags labels;
  late SenseCatalog catalog;
  late _MusicPlatform qq, netease;

  Future<void> enable(AccountPlatform platform) async {
    await accounts.install(platform);
    await accounts.setEnabled(platform, true);
    await accounts.startQrLogin(platform);
    expect(accounts.state(platform).authorized, isTrue);
  }

  SenseBook newBook() {
    final book = SenseBook(root);
    addTearDown(book.dispose);
    return book;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-sense-catalog-');
    qq = _MusicPlatform('902');
    netease = _MusicPlatform('903');
    accounts = AccountController.withDependencies(
      qrProviders: {_qq: qq, _net: netease},
      nativeCall: (method, args) async => null,
    );
    cloud = CloudLibrary(accounts);
    deck = PlaybackDeck(OfflineCloudOutput());
    playback = CloudPlayback(deck, accounts);
    store = CollectionStore(
      root,
      deck,
      _Library(),
      historyAccount: playback.historyAccount,
    );
    await store.load();
    labels = SenseTags(null);
    catalog = SenseCatalog(store, cloud, playback, labels);
  });

  tearDown(() async {
    store.dispose();
    playback.dispose();
    deck.dispose();
    await deck.closed;
    cloud.dispose();
    accounts.dispose();
    labels.dispose();
    await root.delete(recursive: true);
  });

  test('prepared local metadata still follows tag corrections', () async {
    final tracks = List.generate(
      750,
      (i) => LibraryTrack(
        path: '/music/$i.mp3',
        title: 'Track $i',
        artist: 'Test',
        album: 'Jazz',
        durationMs: 90000,
      ),
    )..add(_local);
    var offset = 0;
    while (offset < tracks.length) {
      final next = SenseCatalog.prepareLocalSlice(tracks, offset);
      expect(next, inInclusiveRange(offset + 1, tracks.length));
      offset = next;
    }
    expect(catalog.rows, isEmpty);
    expect(qq.searches, isEmpty);
    expect(netease.searches, isEmpty);
    catalog.snapshot();
    expect(catalog.songs().single.tags, ['爵士']);
    expect(catalog.songs(verifiedOnly: true).single.tags, isEmpty);
    await labels.setLabels(_local, ['民谣']);
    expect(catalog.songs().single.tags, ['民谣']);
    await labels.setLabels(_local, []);
    expect(catalog.songs().single.tags, ['爵士']);
  });

  test('a blocked recording stays in the library but not in recommendations', () async {
    await enable(_net);
    const row = CloudMusicRow(
      (platform: _net, web: false),
      AccountItem('356034', 'Young For You', 'GALA', versionUnavailable: true),
    );
    catalog.rows[catalog.key(row)!] = row;
    expect(catalog.songs().single.title, 'Young For You');
    expect(catalog.songs(forRecommendation: true), isEmpty);
    expect(playback.canQueue(row), isTrue);
  });

  test('only search authorized, playable sources after approval, even with empty playlists', () async {
    await enable(_qq);
    await enable(_net);
    catalog.snapshot();
    expect(catalog.rows.values.single.title, _local.title);
    var prompts = 0;
    await catalog.search(_terms, AccountOperation(), (terms, names) async {
      expect(terms, _terms);
      expect(names, hasLength(2));
      expect(qq.searches, isEmpty);
      expect(netease.searches, isEmpty);
      prompts++;
      return true;
    });
    expect(prompts, 1);
    expect(qq.searches, _terms);
    expect(netease.searches, _terms);
    expect(catalog.failures, 0);
    final songs = catalog.songs();
    expect(songs.where((s) => !s.discovery).single.tags, ['爵士']);
    expect(
      songs.where((s) => s.discovery).map((s) => s.title),
      unorderedEquals(['歌单外曲目902', '歌单外曲目903']),
    );
    final picks = recommendSense(
      songs: songs,
      events: const [],
      intent: parseSenseIntent('想听云歌手的歌'),
    );
    expect(picks.map((p) => p.id), unorderedEquals(catalog.discovered));
    expect(deck.tracks, isEmpty);
  });

  test('refresh retries cached errors on playlists and tracks without refetching valid pages', () async {
    await enable(_net);
    netease.failedPages.addAll([null, '21']);
    await catalog.refresh(AccountOperation());
    expect(netease.pages, [null]);
    await catalog.refresh(AccountOperation());
    expect(netease.pages, [null, null, '21']);
    await catalog.refresh(AccountOperation());
    expect(netease.pages, [null, null, '21', '21']);
    await catalog.refresh(AccountOperation());
    expect(netease.pages, [null, null, '21', '21']);
    catalog.snapshot();
    expect(catalog.songs().singleWhere((s) => s.inPlaylist).title, '歌单内歌曲');
    expect(catalog.songs().map((s) => s.title), isNot(contains('歌单而非歌曲')));
  });

  test(
    'no authorization, declined consent and cancelled prompt send no requests',
    () async {
      var prompts = 0;
      await catalog.search(_terms, AccountOperation(), (_, _) async {
        prompts++;
        return true;
      });
      expect(prompts, 0);
      await enable(_qq);
      await catalog.search(_terms, AccountOperation(), (_, _) async => false);
      await expectLater(
        catalog.search(_terms, AccountOperation()..cancel(), (_, _) async {
          fail('Do not prompt after cancellation');
        }),
        throwsA(isA<AccountException>()),
      );
      final op = AccountOperation();
      await expectLater(
        catalog.search(_terms, op, (_, _) async {
          op.cancel();
          return true;
        }),
        throwsA(isA<AccountException>()),
      );
      expect(qq.searches, isEmpty);
      expect(catalog.discovered, isEmpty);
    },
  );

  test(
    'a changed account invalidates approval and results arriving after logout',
    () async {
      await enable(_qq);
      await expectLater(
        catalog.search(_terms, AccountOperation(), (_, _) async {
          await accounts.logout(_qq);
          qq.accountId = 'two';
          await accounts.startQrLogin(_qq);
          return true;
        }),
        throwsStateError,
      );
      expect(qq.searches, isEmpty);
      qq.stall = Completer<void>();
      final task = catalog.search(
        _terms,
        AccountOperation(),
        (_, _) async => true,
      );
      await qq.started.future.timeout(const Duration(seconds: 2));
      await accounts.logout(_qq);
      qq.stall!.complete();
      await task;
      expect(catalog.discovered, isEmpty);
      expect(deck.tracks, isEmpty);
    },
  );

  test('URL-backed tracks save only their digest and require the same loaded account', () async {
    await enable(_qq);
    final row = CloudMusicRow(
      catalog.sources.first,
      const AccountItem(
        'https://example.invalid/song?token=private',
        'Song',
        'Artist',
      ),
    );
    final id = catalog.key(row)!;
    final ref = MixRef.fromRow(id, row);
    final book = newBook();
    await book.saveMix('网页', [ref]);
    final stored = await File('${root.path}/sense-book.json').readAsString();
    expect(stored, isNot(contains('https:')));
    expect(stored, isNot(contains('private')));
    expect(ref.resolve({}, catalog.sources, playback), isNull);
    expect(ref.resolve({id: row}, catalog.sources, playback), same(row));
    await accounts.logout(_qq);
    expect(ref.resolve({id: row}, catalog.sources, playback), isNull);
  });

  test('reloaded mixed lists respect missing files and account identity, including stale snapshots', () async {
    await enable(_qq);
    catalog.snapshot();
    await catalog.search(_terms, AccountOperation(), (_, _) async => true);
    final book = newBook();
    await book.saveMix('混合', [
      for (final row in catalog.rows.entries)
        MixRef.fromRow(row.key, row.value),
    ]);
    final saved = await File('${root.path}/sense-book.json').readAsString();
    expect(saved, isNot(contains(_local.path)));
    expect(saved, isNot(contains(_credential)));
    final reloaded = newBook();
    await reloaded.load();
    final mix = reloaded.mixes['混合']!;
    final local = mix.singleWhere((r) => r.remote == null);
    final cloudTrack = mix.singleWhere((r) => r.remote != null);
    expect(
      local.resolve(catalog.rows, catalog.sources, playback),
      isA<LocalMusicRow>(),
    );
    expect(local.resolve({}, catalog.sources, playback), isNull);
    expect(
      cloudTrack.resolve({}, catalog.sources, playback),
      isA<CloudMusicRow>(),
    );
    await accounts.logout(_qq);
    qq.accountId = 'two';
    await accounts.startQrLogin(_qq);
    expect(cloudTrack.resolve({}, catalog.sources, playback), isNull);
    expect(cloudTrack.resolve(catalog.rows, catalog.sources, playback), isNull);
    expect(catalog.songs().single.title, _local.title);
    await reloaded.removeMix('混合');
    final after = newBook();
    await after.load();
    expect(after.mixes, isEmpty);
  });

  test('recipes and explicit exclusions persist independently and can be forgotten', () async {
    final book = newBook();
    final intent = parseSenseIntent('以后写代码时别放现场版，想听中文');
    await Future.wait([
      book.saveRecipe('专注', intent),
      book.remember(intent),
      book.remember(intent),
    ]);
    await expectLater(book.saveRecipe(' 专注 ', intent), throwsFormatException);
    final other = newBook();
    await other.load();
    expect(other.rules.single.toJson(), {
      'mode': 'auto',
      'excludeLive': true,
      'scene': '专注',
    });
    expect(other.recipes['专注']!.remember, isFalse);
    expect(other.recipes['专注']!.tags, ['国语']);
    await other.forgetRule(other.rules.single);
    expect(other.recipes, hasLength(1));
    await other.removeRecipe('专注');
    final after = newBook();
    await after.load();
    expect(after.rules, isEmpty);
    expect(after.recipes, isEmpty);
  });
}
