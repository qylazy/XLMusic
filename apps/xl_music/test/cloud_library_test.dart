import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/cloud_library.dart';

const _netease = AccountPlatform.netease;
const _qq = AccountPlatform.qq;
const _netApi = (platform: _netease, web: false);
const _qqApi = (platform: _qq, web: false);
const _netWeb = (platform: _netease, web: true);
const _spotify = AccountPlatform.spotify;
const _spotifyApi = (platform: _spotify, web: false);
const _favorites = CloudSection.favorites;
const _playlists = CloudSection.playlists;
const _recommendations = CloudSection.recommendations;
const _daily = CloudSection.daily;
const _playlistUrl = 'https://music.163.com/#/playlist?id=17';
const _trackUrl = 'https://music.163.com/#/song?id=19';

typedef _Call = ({String section, String? playlistId, int offset, int limit});

final class _Provider
    implements
        QrAccountProvider,
        QrLikesProvider,
        QrFavoriteProvider,
        QrRecommendationsProvider,
        QrDailyProvider {
  @override
  final methods = const {'app': '音乐 App'};
  @override
  final hosts = const ['qr.example.test'];
  final calls = <_Call>[];
  final edits = <(String, bool)>[];
  AccountException? writeError;
  @override
  Future<void> setFavorite(
    String credential,
    String trackId,
    bool favorite,
    AccountOperation op,
  ) async {
    edits.add((trackId, favorite));
    if (writeError case final error?) throw error;
  }

  var account = const AccountProfile('first', '第一个昵称');
  FutureOr<AccountPage> Function(_Call)? respond;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      const QrChallenge(
        session: 'test-session',
        data: 'test-qr',
        interval: Duration(milliseconds: 1),
      );

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: 'fake-credential');

  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => account;

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) => _request((
    section: playlistId == null ? 'playlists' : 'tracks',
    playlistId: playlistId,
    offset: offset,
    limit: limit,
  ));

  @override
  Future<AccountPage> likes(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => _request((
    section: 'likes',
    playlistId: null,
    offset: offset,
    limit: limit,
  ));

  @override
  Future<AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => _request((
    section: 'recommendations',
    playlistId: null,
    offset: offset,
    limit: limit,
  ));

  @override
  Future<AccountPage> daily(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => _request((
    section: 'daily',
    playlistId: null,
    offset: offset,
    limit: limit,
  ));

  Future<AccountPage> _request(_Call call) async {
    calls.add(call);
    final handle = respond;
    if (handle != null) return handle(call);
    return AccountPage(
      [_item(call.playlistId ?? account.id)],
      null,
      personalized:
          call.section == 'recommendations' || call.section == 'daily',
    );
  }
}

final class _SpotifyCallback implements SpotifyCallback {
  @override
  Uri get redirectUri => Uri.parse('http://127.0.0.1:17293/callback');

  @override
  Future<String> get code async => 'fake-authorization-code';

  @override
  Future<void> close() async {}
}

AccountItem _item(String id) => AccountItem(id, '项目 $id', '音乐人');

Map<String, Object?> _websiteSnapshot({
  required String nickname,
  String state = 'signedIn',
  bool showsFavorites = false,
}) => {
  'state': state,
  'name': nickname,
  'message': '测试会话',
  'showsFavorites': showsFavorites,
  'playlists': state == 'signedIn'
      ? [
          {'id': _playlistUrl, 'name': '官网歌单', 'subtitle': ''},
        ]
      : [],
  'tracks': state == 'signedIn'
      ? [
          {'id': _trackUrl, 'name': '官网曲目', 'subtitle': ''},
        ]
      : [],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AccountController accounts;
  late CloudLibrary library;
  late _Provider netease;
  late _Provider qq;
  late List<String> websiteCalls;
  late Map<String, Object?> snapshot;
  late SpotifyTransport spotifyTransport;
  late DateTime now;

  setUp(() {
    netease = _Provider();
    qq = _Provider();
    websiteCalls = [];
    snapshot = _websiteSnapshot(nickname: '官网昵称');
    now = DateTime(2026, 12, 18, 12);
    spotifyTransport = (_, _) async => fail('Unexpected Spotify request');
    final secrets = <String, String>{};
    accounts = AccountController.withDependencies(
      qrProviders: {_netease: netease, _qq: qq},
      defaultSpotifyClientId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      spotifyCallback: (_, _) async => _SpotifyCallback(),
      nativeCall: (method, args) async {
        final platform = args['provider'] as String;
        switch (method) {
          case 'secretRead':
            return secrets[platform];
          case 'secretWrite':
            secrets[platform] = args['value'] as String;
          case 'secretDelete':
            secrets.remove(platform);
          case 'webOpen':
          case 'webClose':
          case 'webClear':
          case 'webNavigate':
            websiteCalls.add(method);
          case 'webSnapshot':
            websiteCalls.add(method);
            return snapshot;
          case 'openExternal':
            break;
          default:
            fail('Unexpected native call $method');
        }
        return null;
      },
      spotifyTransport: (request, operation) =>
          spotifyTransport(request, operation),
    );
    library = CloudLibrary(accounts, clock: () => now);
  });

  tearDown(() {
    library.dispose();
    accounts.dispose();
  });

  Future<void> enable(AccountPlatform platform) async {
    await accounts.install(platform);
    await accounts.setEnabled(platform, true);
  }

  Future<void> connect(AccountPlatform platform) async {
    await enable(platform);
    await accounts.login(platform);
  }

  for (final source in [_netApi, _qqApi]) {
    test(
      'favorites write succeeds after a list read fails for ${source.platform}',
      () async {
        final provider = source == _netApi ? netease : qq;
        await connect(source.platform);
        final entered = Completer<void>();
        final read = Completer<AccountPage>();
        provider.respond = (call) {
          entered.complete();
          return read.future;
        };
        final loading = library.loadAll(_favorites, source);
        await entered.future;
        final item = _item('81');
        final add = library.setFavorite(
          source,
          item,
          true,
          canWrite: () => true,
        );
        expect(provider.edits, isEmpty);
        read.completeError(
          const AccountException(AccountErrorCode.forbidden, 'read denied'),
        );
        await loading;
        await add;
        expect(provider.edits, [('81', true)]);
        expect(library.page(_favorites, source).items, [item]);

        provider.writeError = const AccountException(
          AccountErrorCode.forbidden,
          'write denied',
        );
        await expectLater(
          library.setFavorite(source, item, false, canWrite: () => true),
          throwsA(isA<AccountException>()),
        );
        expect(library.page(_favorites, source).items, [item]);

        provider.writeError = null;
        await library.setFavorite(source, item, false, canWrite: () => true);
        expect(provider.edits, [('81', true), ('81', false), ('81', false)]);
        expect(library.page(_favorites, source).items, isEmpty);
      },
    );
  }

  test(
    'login exposes sources without loading and dispatches each API route',
    () async {
      var notifications = 0;
      library.addListener(() => notifications++);
      await enable(_netease);
      expect(library.sources(_favorites), isEmpty);
      await library.load(_playlists, _netApi);
      await accounts.login(_netease);
      expect(notifications, greaterThan(0));
      for (final section in CloudSection.values) {
        expect(library.sources(section), [_netApi]);
        expect(library.page(section, _netApi).loaded, isFalse);
      }
      expect(library.label(_netApi), '网易云音乐 · 第一个昵称');
      expect(netease.calls, isEmpty);

      await library.load(_favorites, _netApi);
      await library.load(_recommendations, _netApi);
      await library.load(_playlists, _netApi);
      await library.load(_recommendations, _netApi, playlistId: 'rec');
      await library.load(_playlists, _netApi, playlistId: 'saved');
      expect(netease.calls.map((call) => (call.section, call.playlistId)), [
        ('likes', null),
        ('recommendations', null),
        ('playlists', null),
        ('tracks', 'rec'),
        ('tracks', 'saved'),
      ]);
      expect(library.page(_recommendations, _netApi).personalized, isTrue);
      expect(
        library
            .page(_recommendations, _netApi, playlistId: 'rec')
            .items
            .single
            .id,
        'rec',
      );
      expect(
        library.page(_playlists, _netApi, playlistId: 'rec').loaded,
        isFalse,
      );
    },
  );

  for (final (section, id, route) in [
    (_favorites, null, 'likes'),
    (_playlists, null, 'playlists'),
    (_playlists, 'saved', 'tracks'),
    (_recommendations, null, 'recommendations'),
  ]) {
    test('loadAll publishes each $route page and reads past 100', () async {
      await connect(_netease);
      final secondStarted = Completer<void>();
      final releaseSecond = Completer<void>();
      netease.respond = (call) async {
        expect((call.section, call.playlistId), (route, id));
        if (call.offset == 20) {
          secondStarted.complete();
          await releaseSecond.future;
        }
        const total = 125;
        final end = (call.offset + call.limit).clamp(0, total);
        return AccountPage([
          if (call.offset > 0)
            AccountItem('${call.offset - 1}', '重复曲目', '其他音乐人'),
          for (var index = call.offset; index < end; index++) _item('$index'),
        ], end == total ? null : end);
      };

      final all = library.loadAll(section, _netApi, playlistId: id);
      await secondStarted.future;
      final duplicate = library.loadAll(section, _netApi, playlistId: id);
      final single = library.load(section, _netApi, playlistId: id, more: true);
      final partial = library.page(section, _netApi, playlistId: id);
      final stillPartial = library.watchPage(section, _netApi, playlistId: id);
      expect(stillPartial(), isTrue);
      expect(partial.items, hasLength(20));
      expect(partial.loading, isTrue);
      releaseSecond.complete();
      await Future.wait([all, duplicate, single]);

      final complete = library.page(section, _netApi, playlistId: id);
      expect(stillPartial(), isFalse);
      final stillComplete = library.watchPage(section, _netApi, playlistId: id);
      expect(stillComplete(), isTrue);
      expect(complete.items.map((item) => item.id), [
        for (var index = 0; index < 125; index++) '$index',
      ]);
      expect(identical(complete.items[19], partial.items[19]), isTrue);
      expect(complete.hasMore, isFalse);
      expect(complete.loading, isFalse);
      await library.loadAll(section, _netApi, playlistId: id);
      expect(stillComplete(), isTrue);
      expect(netease.calls.map((call) => call.offset), [
        0,
        20,
        40,
        60,
        80,
        100,
        120,
      ]);
    });
  }

  test('loadAll retains partial data and resumes after a rate limit', () async {
    await connect(_netease);
    await connect(_qq);
    var rateLimited = true;
    var firstPageDenied = false;
    final secondStarted = Completer<void>();
    final releaseSecond = Completer<void>();
    netease.respond = (call) async {
      if (call.offset == 20 && rateLimited) {
        secondStarted.complete();
        await releaseSecond.future;
        throw const AccountException(AccountErrorCode.rateLimited, 'test');
      }
      if (call.offset == 0 && firstPageDenied) {
        throw const AccountException(AccountErrorCode.rateLimited, 'test');
      }
      return AccountPage([
        _item('${call.offset}'),
      ], call.offset == 0 ? 20 : null);
    };

    final loading = library.loadAll(_favorites, _netApi);
    await secondStarted.future;
    await library.loadAll(_favorites, _qqApi);
    expect(library.page(_favorites, _qqApi).loaded, isTrue);
    releaseSecond.complete();
    await loading;
    final partial = library.page(_favorites, _netApi);
    expect(partial.items.single.id, '0');
    expect(partial.hasMore, isTrue);
    expect(partial.error, '平台请求过于频繁，请稍后重试');

    rateLimited = false;
    await library.loadAll(_favorites, _netApi);
    final complete = library.page(_favorites, _netApi);
    expect(complete.items.map((item) => item.id), ['0', '20']);
    expect(complete.error, isNull);
    firstPageDenied = true;
    await library.loadAll(_favorites, _netApi, refresh: true);
    expect(library.page(_favorites, _netApi).items, complete.items);
    firstPageDenied = false;
    await library.loadAll(_favorites, _netApi);
    expect(netease.calls.map((call) => call.offset), [0, 20, 20, 0, 0, 20]);
  });

  test(
    'loadAll traverses empty pages and stops a repeating provider',
    () async {
      await connect(_netease);
      netease.respond = (call) => switch (call.offset) {
        0 => AccountPage([_item('first')], 20),
        20 => AccountPage([], 40),
        _ => AccountPage([_item('repeated')], call.offset + 20),
      };

      await library.loadAll(_favorites, _netApi);
      expect(library.page(_favorites, _netApi).items.map((item) => item.id), [
        'first',
        'repeated',
      ]);
      expect(library.page(_favorites, _netApi).hasMore, isFalse);
      expect(netease.calls.map((call) => call.offset), [
        0,
        20,
        40,
        60,
        80,
        100,
      ]);
    },
  );

  test(
    'daily songs have their own cursor and expire on the local date',
    () async {
      await connect(_netease);
      netease.respond = (call) => switch (call.section) {
        'daily' => AccountPage(
          [_item('${now.day}:${call.offset}')],
          call.offset == 0 ? 30 : null,
          personalized: true,
        ),
        'recommendations' => AccountPage([_item('playlist')], null),
        _ => fail('Unexpected route ${call.section}'),
      };

      await library.load(_daily, _netApi, playlistId: 'playlist');
      await library.loadAll(_daily, _netApi);
      await library.loadAll(_recommendations, _netApi);
      await library.loadAll(_daily, _netApi);
      expect(library.page(_daily, _netApi).items.map((item) => item.id), [
        '18:0',
        '18:30',
      ]);
      expect(library.page(_daily, _netApi).personalized, isTrue);
      expect(
        library.page(_recommendations, _netApi).items.single.id,
        'playlist',
      );

      now = DateTime(2026, 12, 19);
      expect(library.page(_daily, _netApi).loaded, isFalse);
      expect(library.matchingTracks(_netApi, ''), isEmpty);
      await library.loadAll(_daily, _netApi);
      expect(library.page(_daily, _netApi).items.map((item) => item.id), [
        '19:0',
        '19:30',
      ]);
      expect(netease.calls.map((call) => (call.section, call.offset)), [
        ('daily', 0),
        ('daily', 30),
        ('recommendations', 0),
        ('daily', 0),
        ('daily', 30),
      ]);
    },
  );

  test('loadAll restarts a daily read that crosses midnight', () async {
    await connect(_netease);
    final secondStarted = Completer<void>();
    final oldPage = Completer<AccountPage>();
    netease.respond = (call) {
      if (call.offset == 20) {
        secondStarted.complete();
        return oldPage.future;
      }
      if (now.day == 18) return AccountPage([_item('yesterday')], 20);
      return AccountPage([_item('today')], null);
    };

    final all = library.loadAll(_daily, _netApi);
    await secondStarted.future;
    now = DateTime(2026, 12, 19);
    oldPage.complete(AccountPage([_item('late')], null));
    await all;
    expect(library.page(_daily, _netApi).items.single.id, 'today');
    expect(netease.calls.map((call) => call.offset), [0, 20, 0]);
  });

  test(
    'appends by provider offset and keeps cached rows on manual retry',
    () async {
      await connect(_netease);
      var failPage = false;
      netease.respond = (call) {
        if (failPage) {
          throw const AccountException(
            AccountErrorCode.network,
            'https://example.test/?credential=fake-private-value',
          );
        }
        return switch (call.offset) {
          0 => AccountPage([_item('one')], 9),
          9 => AccountPage([_item('one'), _item('two')], 9),
          _ => fail('Unexpected offset ${call.offset}'),
        };
      };

      await library.load(_favorites, _netApi);
      await library.load(_favorites, _netApi);
      expect(netease.calls, hasLength(1));
      final first = library.page(_favorites, _netApi);
      expect(first.loaded && first.hasMore, isTrue);
      expect(() => first.items.clear(), throwsUnsupportedError);

      failPage = true;
      await library.load(_favorites, _netApi, more: true);
      final failed = library.page(_favorites, _netApi);
      expect(failed.items, first.items);
      expect(failed.hasMore, isTrue);
      expect(failed.error, '无法连接音乐平台，请重试');
      await library.load(_favorites, _netApi);
      expect(netease.calls, hasLength(2));

      failPage = false;
      await library.load(_favorites, _netApi, more: true);
      final appended = library.page(_favorites, _netApi);
      expect(appended.items.map((item) => item.id), ['one', 'two']);
      expect(appended.hasMore, isFalse);
      expect(appended.error, isNull);
      await library.load(_favorites, _netApi, more: true);
      await library.load(_favorites, _netApi, refresh: true);
      expect(netease.calls.map((call) => call.offset), [0, 9, 9, 0]);
      expect(library.page(_favorites, _netApi).items.single.id, 'one');
    },
  );

  test(
    'queues behind plugin hydration and keeps other platforms independent',
    () async {
      await connect(_qq);
      await enable(_netease);
      final pluginStarted = Completer<void>();
      final pluginResult = Completer<AccountPage>();
      final favoriteStarted = Completer<void>();
      final favoriteResult = Completer<AccountPage>();
      netease.respond = (call) {
        switch (call.section) {
          case 'playlists':
            pluginStarted.complete();
            return pluginResult.future;
          case 'likes':
            favoriteStarted.complete();
            return favoriteResult.future;
          default:
            return AccountPage([_item('recommended')], null);
        }
      };

      Future<void>? favorite;
      library.addListener(() {
        if (favorite == null &&
            library.sources(_favorites).contains(_netApi) &&
            !library.page(_favorites, _netApi).loading) {
          favorite = library.load(_favorites, _netApi);
        }
      });
      await accounts.login(_netease);
      final plugin = accounts.playlists(_netease);
      await pluginStarted.future;
      final duplicate = library.load(_favorites, _netApi, refresh: true);
      final recommendations = library.load(_recommendations, _netApi);
      await library.load(_favorites, _qqApi);
      expect(netease.calls.map((call) => call.section), ['playlists']);
      expect(library.page(_favorites, _netApi).loading, isTrue);
      expect(library.page(_favorites, _qqApi).loaded, isTrue);

      pluginResult.complete(AccountPage([], null));
      await plugin;
      await favoriteStarted.future;
      expect(netease.calls.map((call) => call.section), ['playlists', 'likes']);
      favoriteResult.complete(AccountPage([_item('liked')], null));
      await Future.wait([favorite!, duplicate, recommendations]);
      expect(netease.calls.map((call) => call.section), [
        'playlists',
        'likes',
        'recommendations',
      ]);
      expect(library.page(_favorites, _netApi).error, isNull);
    },
  );

  test(
    'refresh supersedes an in-flight next page and serializes duplicate loads',
    () async {
      await connect(_netease);
      final moreStarted = Completer<void>();
      final moreResult = Completer<AccountPage>();
      var item = 'initial';
      netease.respond = (call) {
        if (call.offset == 0) return AccountPage([_item(item)], 20);
        moreStarted.complete();
        return moreResult.future;
      };

      await library.load(_playlists, _netApi);
      final more = library.load(_playlists, _netApi, more: true);
      await moreStarted.future;
      item = 'refreshed';
      final refresh = library.load(_playlists, _netApi, refresh: true);
      final duplicate = library.load(_playlists, _netApi, refresh: true);
      expect(library.page(_playlists, _netApi).items.single.id, 'initial');
      moreResult.complete(AccountPage([_item('superseded')], null));
      await Future.wait([more, refresh, duplicate]);
      expect(netease.calls.map((call) => call.offset), [0, 20, 0]);
      expect(library.page(_playlists, _netApi).items.single.id, 'refreshed');
    },
  );

  test(
    'account changes, logout and expiry evict data and queued results',
    () async {
      await connect(_netease);
      await connect(_qq);
      await library.load(_playlists, _netApi);
      await library.load(_playlists, _qqApi);

      netease.account = const AccountProfile('second', '第二个昵称');
      await accounts.login(_netease);
      expect(library.label(_netApi), '网易云音乐 · 第二个昵称');
      expect(library.page(_playlists, _netApi).loaded, isFalse);
      expect(library.page(_playlists, _qqApi).loaded, isTrue);

      final started = Completer<void>();
      final lateResult = Completer<AccountPage>();
      netease.respond = (call) {
        if (call.offset == 0) return AccountPage([_item('partial')], 20);
        started.complete();
        return lateResult.future;
      };
      final inFlight = library.loadAll(_playlists, _netApi);
      await started.future;
      expect(library.page(_playlists, _netApi).items.single.id, 'partial');
      final queued = library.load(_favorites, _netApi);
      await accounts.logout(_netease);
      await Future.wait([inFlight, queued]);
      expect(library.sources(_playlists), [_qqApi]);
      expect(library.page(_playlists, _netApi).loading, isFalse);

      netease.respond = null;
      await accounts.login(_netease);
      lateResult.complete(AccountPage([_item('late')], null));
      expect(library.page(_playlists, _netApi).items, isEmpty);
      expect(netease.calls.map((call) => call.section), [
        'playlists',
        'playlists',
        'playlists',
      ]);
      await library.load(_playlists, _netApi);
      expect(library.page(_playlists, _netApi).items.single.id, 'second');

      netease.respond = (_) => throw const AccountException(
        AccountErrorCode.unauthorized,
        'fake credential expired',
      );
      await library.load(_playlists, _netApi, refresh: true);
      expect(library.sources(_playlists), [_qqApi]);
      expect(library.page(_playlists, _netApi).items, isEmpty);
      expect(library.page(_playlists, _qqApi).loaded, isTrue);
    },
  );

  test('reconnecting the same account clears cached details', () async {
    await connect(_netease);
    const id = 'saved';
    await library.load(_playlists, _netApi, playlistId: id);
    accounts.cancelLogin(_netease);
    expect(library.page(_playlists, _netApi, playlistId: id).loaded, isTrue);
    await accounts.login(_netease);
    expect(library.page(_playlists, _netApi, playlistId: id).loaded, isFalse);
    await library.load(_playlists, _netApi, playlistId: id);
    await accounts.logout(_netease);
    await accounts.login(_netease);
    expect(library.page(_playlists, _netApi, playlistId: id).items, isEmpty);
  });

  test(
    'offers a reconnect hint only for Spotify likes with an old grant',
    () async {
      const hint = '请退出登录并重新连接 Spotify，授权读取喜欢的音乐';
      const legacyScopes =
          'playlist-read-private user-read-playback-state '
          'user-modify-playback-state';
      var newGrant = false;
      var reads = 0;
      spotifyTransport = (request, _) async {
        switch (request.uri.path) {
          case '/api/token':
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'access_token': 'fake-access',
                'refresh_token': 'fake-refresh',
                'token_type': 'Bearer',
                'expires_in': 3600,
                'scope': newGrant
                    ? '$legacyScopes user-library-read'
                    : legacyScopes,
              }),
            );
          case '/v1/me':
            return const SpotifyResponse(
              200,
              body: '{"id":"spotifyid","display_name":"测试"}',
            );
          case '/v1/me/tracks':
            reads++;
            return newGrant
                ? const SpotifyResponse(200, body: '{"items":[],"next":null}')
                : const SpotifyResponse(
                    403,
                    body: '{"error":"fake-private-value"}',
                  );
          case '/v1/me/playlists':
            throw const AccountException(AccountErrorCode.forbidden, hint);
          default:
            fail('Unexpected Spotify path ${request.uri.path}');
        }
      };

      await connect(_spotify);
      expect(library.sources(_recommendations), isNot(contains(_spotifyApi)));
      await library.load(_favorites, _spotifyApi);
      expect(library.page(_favorites, _spotifyApi).error, hint);
      await library.load(_favorites, _spotifyApi);
      expect(reads, 1);
      await library.load(_playlists, _spotifyApi);
      expect(library.page(_playlists, _spotifyApi).error, '当前账号没有访问此曲库的权限');

      await connect(_netease);
      netease.respond = (_) =>
          throw const AccountException(AccountErrorCode.forbidden, hint);
      await library.load(_favorites, _netApi);
      expect(library.page(_favorites, _netApi).error, '当前账号没有访问此曲库的权限');

      await accounts.logout(_spotify);
      newGrant = true;
      await accounts.login(_spotify);
      expect(library.page(_favorites, _spotifyApi).error, isNull);
      await library.load(_favorites, _spotifyApi);
      await library.load(_favorites, _spotifyApi);
      expect(library.page(_favorites, _spotifyApi).loaded, isTrue);
      expect(reads, 2);
    },
  );

  test('projects only the current manual website snapshot', () async {
    await connect(_netease);
    await accounts.openWebsite(_netease);
    expect(library.sources(_playlists), [_netApi]);
    await accounts.syncWebsite(_netease);
    expect(library.sources(_playlists), [_netApi, _netWeb]);
    expect(library.sources(_favorites), [_netApi]);
    expect(library.sources(_recommendations), [_netApi]);
    expect(library.label(_netWeb), '网易云音乐 官网 · 官网昵称');
    expect(library.page(_playlists, _netWeb).items.single.id, _playlistUrl);
    expect(library.page(_favorites, _netWeb).items, isEmpty);

    snapshot = _websiteSnapshot(nickname: '新官网昵称', showsFavorites: true);
    await accounts.syncWebsite(_netease);
    expect(library.label(_netWeb), '网易云音乐 官网 · 新官网昵称');
    expect(library.sources(_favorites), [_netApi, _netWeb]);
    expect(library.page(_favorites, _netWeb).items.single.id, _trackUrl);
    await library.load(_playlists, _netWeb, refresh: true);
    await library.loadAll(_playlists, _netWeb, refresh: true);
    await library.load(_playlists, _netWeb, playlistId: _playlistUrl);
    expect(
      library.page(_playlists, _netWeb, playlistId: _playlistUrl).loaded,
      isFalse,
    );
    expect(websiteCalls, ['webOpen', 'webSnapshot', 'webSnapshot']);
    expect(netease.calls, isEmpty);

    snapshot = _websiteSnapshot(nickname: '', state: 'signedOut');
    await accounts.syncWebsite(_netease);
    expect(library.sources(_playlists), [_netApi]);
    expect(library.page(_playlists, _netWeb).items, isEmpty);
    snapshot = _websiteSnapshot(nickname: '官网昵称');
    await accounts.syncWebsite(_netease);
    await accounts.setEnabled(_netease, false);
    expect(library.sources(_playlists), isEmpty);
    expect(library.page(_playlists, _netWeb).loaded, isFalse);
  });
}
