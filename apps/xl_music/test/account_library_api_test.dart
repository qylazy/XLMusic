import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';

import 'accounts_test.dart' show Harness, apple, failure, jsonReply, spotify;

const _likesPlatform = AccountPlatform.netease;
const _recommendationsPlatform = AccountPlatform.qq;
const _credential = 'library-test-credential';
const _entry = AccountItem('Track17', '测试歌曲', '测试艺人');
const _appleEntry = {'id': 'Track17', 'name': '测试歌曲', 'subtitle': '测试艺人'};
const _legacyScopes =
    'playlist-read-private user-read-playback-state user-modify-playback-state';

class _QrProvider implements QrAccountProvider {
  @override
  final methods = const {'app': '音乐 App'};

  @override
  final hosts = const ['qr.example.test'];

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'test-qr-data',
        interval: const Duration(milliseconds: 1),
      );

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: _credential);

  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => const AccountProfile('test', '测试账号');

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async => fail('The optional routes must not request playlists');
}

final class _QrLikes extends _QrProvider implements QrLikesProvider {
  final calls = <(String, int, int)>[];
  FutureOr<AccountPage> Function(AccountOperation)? respond;

  @override
  Future<AccountPage> likes(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    calls.add((credential, offset, limit));
    final handler = respond;
    if (handler != null) return handler(op);
    return AccountPage([_entry], offset + limit);
  }
}

final class _QrRecommendations extends _QrProvider
    implements QrRecommendationsProvider {
  @override
  Future<AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    expect((credential, offset, limit), (_credential, 0, 20));
    return AccountPage([_entry], null, personalized: true);
  }
}

SpotifyResponse _token(String scopes) => jsonReply({
  'access_token': 'library-test-access',
  'refresh_token': 'library-test-refresh',
  'token_type': 'Bearer',
  'expires_in': 3600,
  'scope': scopes,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Harness h;

  setUp(() async {
    h = Harness(await Directory.systemTemp.createTemp('xl-account-library-'));
  });

  tearDown(() async {
    h.app.dispose();
    await h.root.delete(recursive: true);
  });

  AccountController createQr({
    required _QrLikes likes,
    _QrRecommendations? recommendations,
  }) {
    final controller = AccountController.withDependencies(
      root: h.root,
      nativeCall: h.native,
      qrProviders: {
        _likesPlatform: likes,
        _recommendationsPlatform: ?recommendations,
      },
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<void> enableQr(AccountController app, AccountPlatform platform) async {
    await app.install(platform);
    await app.setEnabled(platform, true);
  }

  test(
    'optional QR capabilities are independent and use authorized pagination',
    () async {
      final likes = _QrLikes();
      final app = createQr(likes: likes, recommendations: _QrRecommendations());
      expect(app.supportsLikes(_likesPlatform), isTrue);
      expect(app.supportsRecommendations(_likesPlatform), isFalse);
      expect(app.supportsLikes(_recommendationsPlatform), isFalse);
      expect(app.supportsRecommendations(_recommendationsPlatform), isTrue);
      expect(app.supportsLikes(AccountPlatform.kugou), isFalse);

      await expectLater(
        app.likes(_likesPlatform),
        throwsA(failure(AccountErrorCode.inactive)),
      );
      await enableQr(app, _likesPlatform);
      await expectLater(
        app.likes(_likesPlatform),
        throwsA(failure(AccountErrorCode.unauthorized)),
      );
      await app.login(_likesPlatform);
      await expectLater(
        app.recommendations(_likesPlatform),
        throwsA(failure(AccountErrorCode.unsupported)),
      );
      await expectLater(
        app.likes(_likesPlatform, limit: 51),
        throwsA(failure(AccountErrorCode.invalidInput)),
      );
      await expectLater(
        app.likes(_likesPlatform, offset: 2147483647),
        throwsA(failure(AccountErrorCode.invalidInput)),
      );
      expect(likes.calls, isEmpty);
      final liked = await app.likes(_likesPlatform, offset: 3, limit: 5);
      expect(likes.calls, [(_credential, 3, 5)]);
      expect(liked.items.single, _entry);
      expect(liked.nextOffset, 8);
      expect(liked.personalized, isFalse);

      await enableQr(app, _recommendationsPlatform);
      await app.login(_recommendationsPlatform);
      final recommended = await app.recommendations(_recommendationsPlatform);
      expect(recommended.items.single, _entry);
      expect(recommended.hasMore, isFalse);
      expect(recommended.personalized, isTrue);
    },
  );

  test('QR expiry invalidates the credential and its persisted link', () async {
    final provider = _QrLikes();
    final app = createQr(likes: provider);
    await enableQr(app, _likesPlatform);
    await app.login(_likesPlatform);
    expect(h.secrets[_likesPlatform.name], _credential);

    provider.respond = (_) =>
        throw const AccountException(AccountErrorCode.unauthorized, '扫码授权已失效');
    await expectLater(
      app.likes(_likesPlatform),
      throwsA(failure(AccountErrorCode.unauthorized)),
    );
    expect(app.state(_likesPlatform).authorized, isFalse);
    expect(app.state(_likesPlatform).profile, isNull);
    expect(h.secrets, isEmpty);
    final restored = createQr(likes: provider);
    await restored.load();
    expect(restored.state(_likesPlatform).authorized, isFalse);
  });

  test('disabling the QR account cancels its pending request', () async {
    final provider = _QrLikes();
    final app = createQr(likes: provider);
    await enableQr(app, _likesPlatform);
    await app.login(_likesPlatform);
    final started = Completer<AccountOperation>();
    final result = Completer<AccountPage>();
    provider.respond = (op) {
      started.complete(op);
      return result.future;
    };

    final cancelled = expectLater(
      app.likes(_likesPlatform),
      throwsA(failure(AccountErrorCode.cancelled)),
    );
    final op = await started.future;
    await app.setEnabled(_likesPlatform, false);
    await cancelled;
    expect(op.check, throwsA(failure(AccountErrorCode.cancelled)));
    result.complete(AccountPage([_entry], null));
  });

  test('Apple distinguishes empty and unsupported collections from lost authorization', () async {
    const artwork =
        'https://is1-ssl.mzstatic.com/image/thumb/Music116/v4/01/23/45/'
        '01234567-89ab-cdef-0123-456789abcdef/test.jpg/300x300bb.jpg';
    await h.enable(apple);
    expect(h.app.supportsLikes(apple), isFalse);
    expect(h.app.supportsRecommendations(apple), isTrue);
    await h.app.login(apple);
    await expectLater(
      h.app.likes(apple),
      throwsA(failure(AccountErrorCode.unsupported)),
    );
    expect(h.calls.map((call) => call.$1), isNot(contains('appleLikes')));
    expect(h.app.state(apple).authorized, isTrue);

    h.onNative = (method, args) => switch (method) {
      'applePlaylists' => Future.value({'hasMore': false, 'items': []}),
      'appleRecommendations' => Future.value({
        'hasMore': true,
        'items': [
          {..._appleEntry, 'coverUrl': artwork},
        ],
      }),
      _ => null,
    };

    final playlists = await h.app.playlists(apple);
    expect(playlists.items, isEmpty);
    expect(playlists.hasMore, isFalse);
    expect(playlists.personalized, isFalse);
    final recommended = await h.app.recommendations(
      apple,
      offset: 10,
      limit: 100,
    );
    expect(recommended.items.single.id, _entry.id);
    expect(recommended.items.single.coverUrl, Uri.parse(artwork));
    expect(recommended.nextOffset, 110);
    expect(recommended.personalized, isTrue);
    final requests = Map.fromEntries(
      h.calls.map((call) => MapEntry(call.$1, call.$2)),
    );
    expect(requests['applePlaylists'], {
      'provider': 'apple',
      'offset': 0,
      'limit': 20,
    });
    expect(requests['appleRecommendations'], {
      'provider': 'apple',
      'offset': 10,
      'limit': 100,
    });

    h.onNative = (method, _) => switch (method) {
      'appleRecommendations' => Future.error(
        PlatformException(code: 'unsupported'),
      ),
      'applePlaylists' => Future.error(PlatformException(code: 'unauthorized')),
      _ => null,
    };
    await expectLater(
      h.app.recommendations(apple),
      throwsA(failure(AccountErrorCode.unsupported)),
    );
    expect(h.app.state(apple).authorized, isTrue);
    await expectLater(
      h.app.playlists(apple),
      throwsA(failure(AccountErrorCode.unauthorized)),
    );
    expect(h.app.state(apple).authorized, isFalse);
  });

  test(
    'Spotify requests the smallest scope set and reads saved tracks',
    () async {
      h.respond = (request, _) => switch (request.uri.path) {
        '/api/token' => _token('$_legacyScopes user-library-read'),
        '/v1/me' => jsonReply({'id': 'test'}),
        '/v1/me/tracks' => jsonReply({
          'items': [
            {
              'added_at': '2026-01-01T00:00:00Z',
              'track': {
                'id': 'Track17',
                'name': '测试歌曲',
                'type': 'track',
                'artists': [
                  {'name': '测试艺人'},
                ],
              },
            },
          ],
          'limit': 5,
          'next': 'https://api.spotify.com/v1/me/tracks?offset=12&limit=5',
        }),
        _ => fail('Unexpected Spotify route'),
      };
      final url = await h.login();
      expect(url.queryParameters['scope']!.split(' ').toSet(), {
        ..._legacyScopes.split(' '),
        'user-library-read',
      });
      expect(h.app.supportsLikes(spotify), isTrue);
      expect(h.app.supportsRecommendations(spotify), isFalse);
      await expectLater(
        h.app.recommendations(spotify),
        throwsA(failure(AccountErrorCode.unsupported)),
      );
      final liked = await h.app.likes(spotify, offset: 7, limit: 5);
      expect(h.requests.last.method, 'GET');
      expect(h.requests.last.uri.path, '/v1/me/tracks');
      expect(h.requests.last.uri.queryParameters, {
        'offset': '7',
        'limit': '5',
      });
      expect(
        h.requests.last.headers['Authorization'],
        'Bearer library-test-access',
      );
      final item = liked.items.single;
      expect(
        (item.id, item.name, item.subtitle),
        (_entry.id, _entry.name, _entry.subtitle),
      );
      expect(
        item.sourceUrl.toString(),
        'https://open.spotify.com/track/Track17',
      );
      expect(liked.nextOffset, 12);
      expect(liked.personalized, isFalse);

      h.respond = (_, _) => const SpotifyResponse(403);
      await expectLater(
        h.app.likes(spotify),
        throwsA(
          failure(AccountErrorCode.forbidden).having(
            (error) => error.message,
            'message',
            isNot(contains('重新连接')),
          ),
        ),
      );
      expect(h.app.state(spotify).authorized, isTrue);
    },
  );

  test(
    'Spotify legacy scopes refresh and saved-track 403 preserves access',
    () async {
      await h.login();
      await h.restart();
      h.date = h.date.add(const Duration(hours: 2));
      h.respond = (request, _) => switch (request.uri.path) {
        '/api/token' => _token(_legacyScopes),
        '/v1/me/tracks' => const SpotifyResponse(403),
        '/v1/me/playlists' => jsonReply({'items': []}),
        _ => fail('Unexpected Spotify route'),
      };

      await expectLater(
        h.app.likes(spotify),
        throwsA(
          failure(AccountErrorCode.forbidden).having(
            (error) => error.message,
            'message',
            contains('重新连接 Spotify'),
          ),
        ),
      );
      expect(h.requests.skip(2).map((request) => request.uri.path), [
        '/api/token',
        '/v1/me/tracks',
      ]);
      expect(h.app.state(spotify).authorized, isTrue);
      expect(h.secrets[spotify.name], contains('library-test-refresh'));
      expect((await h.app.playlists(spotify)).items, isEmpty);
    },
  );

  test(
    'Spotify saved-track 401 retries once and clears the expired grant',
    () async {
      await h.login();
      h.respond = (request, _) => switch (request.uri.path) {
        '/api/token' => _token('$_legacyScopes user-library-read'),
        '/v1/me/tracks' => const SpotifyResponse(401),
        _ => fail('Unexpected Spotify route'),
      };

      await expectLater(
        h.app.likes(spotify),
        throwsA(failure(AccountErrorCode.unauthorized)),
      );
      expect(h.requests.skip(2).map((request) => request.uri.path), [
        '/v1/me/tracks',
        '/api/token',
        '/v1/me/tracks',
      ]);
      expect(h.app.state(spotify).authorized, isFalse);
      expect(h.secrets, isEmpty);
    },
  );
}
