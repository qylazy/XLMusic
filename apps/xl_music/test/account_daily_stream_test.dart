import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

const _qq = AccountPlatform.qq;
const _netease = AccountPlatform.netease;
const _channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
const _playlist = 'https://y.qq.com/n/ryqq_v2/playlist/231';
const _laterPlaylist = 'https://y.qq.com/n/ryqq_v2/playlist/232';
const _track = 'https://y.qq.com/n/ryqq_v2/songDetail/TestTrackA';
const _cover = 'https://qpic.y.qq.com/music_cover/Synthetic/300';
const _url = 'https://media.example.test/track?token=synthetic';
const _credential = 'synthetic-qr-credential';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('QQ stream denial rechecks the profile before clearing login', () async {
    final provider = _MediaProvider();
    final accounts = (await _Fixture.open(qq: provider)).accounts;
    await accounts.login(_qq);
    final revision = accounts.streamSessionRevision(_qq);
    provider.streamError = const AccountException(
      AccountErrorCode.unauthorized,
      'denied',
    );
    await expectLater(
      accounts.streamUri(_qq, 'TestTrackA'),
      throwsA(_error(AccountErrorCode.forbidden)),
    );
    expect(accounts.connectionIssues, isEmpty);
    expect(accounts.streamSessionRevision(_qq), revision);
    provider.profileRejected = true;
    await expectLater(
      accounts.streamUri(_qq, 'TestTrackA'),
      throwsA(_error(AccountErrorCode.unauthorized)),
    );
    expect(accounts.connectionIssues[_qq], AccountErrorCode.unauthorized);
    provider.profileRejected = false;
    await accounts.login(_qq);
    expect(accounts.connectionIssues, isEmpty);
  });

  test(
    'QR daily and stream use optional authorized provider capabilities',
    () async {
      final provider = _MediaProvider();
      final fixture = await _Fixture.open(netease: provider);
      final accounts = fixture.accounts;
      await fixture.enable(_netease);
      expect(accounts.supportsDaily(_netease), isTrue);
      expect(accounts.supportsStream(_netease), isTrue);
      expect(accounts.supportsDaily(_netease, web: true), isFalse);
      expect(accounts.supportsStream(_netease, web: true), isFalse);
      expect(accounts.supportsDaily(AccountPlatform.spotify), isFalse);
      expect(accounts.supportsStream(AccountPlatform.spotify), isFalse);
      final signedOut = accounts.streamSessionRevision(_netease);
      await expectLater(
        accounts.daily(_netease),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      await expectLater(
        accounts.streamUri(_netease, '123'),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );

      await accounts.login(_netease);
      final signedIn = accounts.streamSessionRevision(_netease);
      expect(signedIn, isNot(signedOut));
      final page = await accounts.daily(_netease, offset: 20, limit: 10);
      expect(page.personalized, isTrue);
      expect(page.nextOffset, 30);
      expect(provider.dailyCalls, [(_credential, 20, 10)]);
      expect(accounts.streamSessionRevision(_netease), signedIn);
      expect(await accounts.streamUri(_netease, '123'), Uri.parse(_url));
      expect(provider.streamCalls, [(_credential, '123')]);
      expect(accounts.streamSessionRevision(_netease), signedIn);
      expect(fixture.secretWrites, [_credential]);

      await accounts.login(_netease);
      final relinked = accounts.streamSessionRevision(_netease);
      expect(relinked, isNot(signedIn));
      provider.streamError = const AccountException(
        AccountErrorCode.unauthorized,
        '合成会话已过期',
      );
      await expectLater(
        accounts.streamUri(_netease, '123'),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      expect(accounts.state(_netease).authorized, isFalse);
      expect(accounts.streamSessionRevision(_netease), isNot(relinked));
    },
  );

  test(
    'alternate MP3 lookup stays bound to the authorized NetEase session',
    () async {
      final provider = _MediaProvider();
      final fixture = await _Fixture.open(netease: provider);
      final accounts = fixture.accounts;
      await fixture.enable(_netease);
      expect(accounts.supportsNeteaseAlternateMp3, isTrue);

      Future<Uri?> resolve(int revision, AccountOperation operation) =>
          accounts.alternateNeteaseMp3StreamUri(
            '123',
            sessionRevision: revision,
            playbackOperation: operation,
          );

      final signedOut = accounts.streamSessionRevision(_netease);
      await expectLater(
        resolve(signedOut, AccountOperation()),
        throwsA(_error(AccountErrorCode.unauthorized)),
      );
      await accounts.login(_netease);
      final current = accounts.streamSessionRevision(_netease);
      await expectLater(
        resolve(signedOut, AccountOperation()),
        throwsA(_error(AccountErrorCode.cancelled)),
      );
      await expectLater(
        resolve(current, AccountOperation()..cancel()),
        throwsA(_error(AccountErrorCode.cancelled)),
      );
      expect(provider.alternateCalls, isEmpty);

      expect(await resolve(current, AccountOperation()), Uri.parse(_url));
      expect(provider.alternateCalls, [(_credential, '123')]);
      expect(provider.streamCalls, isEmpty);
    },
  );

  test('QQ automatic library reads past 100 and opens a playlist from any visible page', () async {
    final fixture = await _Fixture.open();
    final accounts = fixture.accounts;
    await accounts.signInQqWindow();
    fixture.respond = (call) {
      expect(call.method, 'qqLibraryPage');
      final args = call.arguments as Map;
      expect(args['provider'], 'qq');
      return switch (args['section']) {
        'favorites' => _page([
          for (var i = 0; i < (args['offset'] == 0 ? 100 : 3); i++)
            _item(
              'https://y.qq.com/n/ryqq_v2/songDetail/Favorite${(args['offset'] as int) + i}',
            ),
        ], nextOffset: args['offset'] == 0 ? 100 : null),
        'playlists' => _page([
          _item(args['offset'] == 0 ? _playlist : _laterPlaylist),
        ], nextOffset: args['offset'] == 0 ? 1 : null),
        'tracks' => _page([_item(_track, coverUrl: _cover)]),
        'daily' => _page([_item(_track)]),
        _ => fail('Unexpected section'),
      };
    };
    final revision = accounts.streamSessionRevision(_qq, web: true);
    final first = await accounts.qqLibraryPage('favorites', limit: 100);
    final last = await accounts.qqLibraryPage(
      'favorites',
      offset: first.nextOffset!,
      limit: 100,
    );
    expect(first.items.length, 100);
    expect(last.items.length, 3);
    expect(last.items.last.id, endsWith('Favorite102'));
    expect(last.hasMore, isFalse);

    await expectLater(
      accounts.qqWebsitePlaylistTracks(_laterPlaylist),
      throwsA(_error(AccountErrorCode.invalidInput)),
    );
    final playlists = await accounts.qqLibraryPage('playlists', limit: 1);
    await accounts.qqLibraryPage(
      'playlists',
      offset: playlists.nextOffset!,
      limit: 1,
    );
    for (final id in [_playlist, _laterPlaylist]) {
      final tracks = await accounts.qqWebsitePlaylistTracks(
        id,
        offset: 200,
        limit: 100,
      );
      expect(tracks.items.single.sourceUrl, Uri.parse(_track));
      expect(tracks.items.single.coverUrl, Uri.parse(_cover));
      expect(fixture.calls.last.arguments, {
        'provider': 'qq',
        'section': 'tracks',
        'playlistId': id,
        'offset': 200,
        'limit': 100,
      });
    }
    expect(accounts.supportsDaily(_qq, web: true), isTrue);
    final daily = await accounts.daily(_qq, web: true, offset: 3, limit: 4);
    expect(daily.personalized, isTrue);
    expect(fixture.calls.last.arguments, {
      'provider': 'qq',
      'section': 'daily',
      'offset': 3,
      'limit': 4,
    });
    expect(accounts.streamSessionRevision(_qq, web: true), revision);
    expect(accounts.streamSessionRevision(_qq), revision);
    expect(fixture.publicPlaylistIds, isEmpty);

    await accounts.signInQqWindow();
    await expectLater(
      accounts.qqWebsitePlaylistTracks(_laterPlaylist),
      throwsA(_error(AccountErrorCode.invalidInput)),
    );
    expect(accounts.streamSessionRevision(_qq), isNot(revision));
  });

  test(
    'QQ validates native rows and pagination before authorizing a playlist',
    () async {
      final fixture = await _Fixture.open();
      final accounts = fixture.accounts;
      await accounts.signInQqWindow();
      for (final response in [
        _page([_item(_laterPlaylist)], nextOffset: 0),
        _page([_item(_laterPlaylist)], nextOffset: '1'),
        _page([_item(_laterPlaylist), _item('$_playlist?extra=1')]),
        _page(List.filled(101, _item(_laterPlaylist))),
      ]) {
        fixture.respond = (_) => response;
        await expectLater(
          accounts.qqLibraryPage('playlists', limit: 100),
          throwsA(_error(AccountErrorCode.invalidResponse)),
        );
        await expectLater(
          accounts.qqWebsitePlaylistTracks(_laterPlaylist),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
      }
      final calls = fixture.calls.length;
      await expectLater(
        accounts.qqLibraryPage('favorites', limit: 101),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
      await expectLater(
        accounts.qqLibraryPage('tracks'),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
      await expectLater(
        accounts.qqLibraryPage('unknown'),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
      expect(fixture.calls.length, calls);
    },
  );

  test(
    'QQ falls back for missing native capability on current visible playlists',
    () async {
      final fixture = await _Fixture.open();
      final accounts = fixture.accounts;
      await accounts.signInQqWindow();
      fixture.respond = (_) => throw MissingPluginException();
      final calls = fixture.calls.length;
      for (final id in [_laterPlaylist, '$_playlist?extra=1']) {
        await expectLater(
          accounts.qqWebsitePlaylistTracks(id),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
      }
      expect(fixture.calls.length, calls);
      expect(fixture.publicPlaylistIds, isEmpty);

      fixture.respond = (_) => _page([_item(_laterPlaylist)]);
      await accounts.qqLibraryPage('playlists', offset: 20);
      for (final (id, error) in [
        (_playlist, PlatformException(code: 'unsupported')),
        (_laterPlaylist, PlatformException(code: 'unavailable')),
        (_playlist, MissingPluginException()),
      ]) {
        fixture.respond = (_) => throw error;
        final page = await accounts.qqWebsitePlaylistTracks(id);
        expect(page.items.single.id, 'PublicTrack');
      }

      fixture.respond = (_) => throw PlatformException(code: 'unsupported');
      for (final section in ['favorites', 'playlists', 'daily']) {
        await expectLater(
          accounts.qqLibraryPage(section),
          throwsA(_error(AccountErrorCode.unsupported)),
        );
      }
      await accounts.signInQqWindow();
      final newSessionCalls = fixture.calls.length;
      await expectLater(
        accounts.qqWebsitePlaylistTracks(_laterPlaylist),
        throwsA(_error(AccountErrorCode.invalidInput)),
      );
      expect(fixture.calls.length, newSessionCalls);
      expect(fixture.publicPlaylistIds, [231, 232, 231]);
    },
  );

  test(
    'QQ surfaces native playlist errors without issuing another request',
    () async {
      final fixture = await _Fixture.open();
      final accounts = fixture.accounts;
      await accounts.signInQqWindow();
      final revision = accounts.streamSessionRevision(_qq, web: true);
      for (final (code, expected) in const [
        ('forbidden', AccountErrorCode.forbidden),
        ('not_found', AccountErrorCode.notFound),
        ('unauthorized', AccountErrorCode.unauthorized),
        ('timeout', AccountErrorCode.timeout),
        ('web_read_failed', AccountErrorCode.native),
      ]) {
        final message = '原生 QQ 曲库错误 $code';
        fixture.respond = (_) =>
            throw PlatformException(code: code, message: message);
        final calls = fixture.calls.length;
        await expectLater(
          accounts.qqWebsitePlaylistTracks(_playlist),
          throwsA(
            _error(expected)
                .having((error) => error.message, 'message', message),
          ),
        );
        expect(fixture.calls.length, calls + 1);
        expect(fixture.publicPlaylistIds, isEmpty);
      }
      expect(accounts.state(_qq).busy, isFalse);
      expect(accounts.streamSessionRevision(_qq, web: true), revision);

      fixture.respond = (_) => throw PlatformException(code: 'web_changed');
      await expectLater(
        accounts.qqWebsitePlaylistTracks(_playlist),
        throwsA(_error(AccountErrorCode.cancelled)),
      );
      expect(fixture.publicPlaylistIds, isEmpty);
      expect(accounts.streamSessionRevision(_qq, web: true), isNot(revision));
      expect(accounts.supportsStream(_qq, web: true), isFalse);
    },
  );

  test(
    'QQ cancels a pending playlist read before a late unsupported reply',
    () async {
      final fixture = await _Fixture.open();
      final accounts = fixture.accounts;
      await accounts.signInQqWindow();
      final started = Completer<void>();
      final reply = Completer<Object?>();
      fixture.respond = (_) {
        started.complete();
        return reply.future;
      };
      final pending = expectLater(
        accounts.qqWebsitePlaylistTracks(_playlist),
        throwsA(_error(AccountErrorCode.cancelled)),
      );
      await started.future;
      await _websiteEvent('webInvalidated');
      await pending;
      reply.completeError(PlatformException(code: 'unsupported'));
      await accounts.signInQqWindow();
      fixture.respond = (_) => _page([_item(_track)]);
      final page = await accounts.qqWebsitePlaylistTracks(_playlist);
      expect(page.items.single.id, _track);
      expect(fixture.publicPlaylistIds, isEmpty);
      expect(accounts.state(_qq).busy, isFalse);
    },
  );

  test('QQ resolves only automatic website streams including default editorial tracks', () async {
    final fixture = await _Fixture.open();
    final accounts = fixture.accounts;
    await accounts.openWebsite(_qq);
    await accounts.syncWebsite(_qq);
    expect(accounts.supportsStream(_qq, web: true), isFalse);
    expect(accounts.supportsDaily(_qq, web: true), isFalse);
    await expectLater(
      accounts.streamUri(_qq, _track, web: true),
      throwsA(_error(AccountErrorCode.webClosed)),
    );
    await accounts.signInQqWindow();
    expect(accounts.supportsStream(_qq, web: true), isTrue);
    expect(accounts.supportsStream(_qq), isTrue);
    fixture.respond = (call) {
      expect(call.method, 'qqStreamUri');
      return _url;
    };
    for (final (id, web) in [(_track, true), ('EditorialTrack', false)]) {
      expect(await accounts.streamUri(_qq, id, web: web), Uri.parse(_url));
      expect(fixture.calls.last.arguments, {'provider': 'qq', 'trackId': id});
    }
    for (final (bad, error) in [
      ('http://media.example.test/track', qrStreamUnsafeMedia),
      ('https:/track', qrStreamUnsafeMedia),
      ('https://user:pass@media.example.test/track', qrStreamUnsafeMedia),
      ('', qrStreamAddressMissing),
      ({'url': _url}, qrStreamInvalidResponse),
    ]) {
      fixture.respond = (_) => bad;
      await expectLater(
        accounts.streamUri(_qq, _track, web: true),
        throwsA(same(error)),
      );
    }
    expect(fixture.secretWrites, isEmpty);
  });

  test('QQ website stream failures carry only fixed diagnostics', () async {
    final fixture = await _Fixture.open();
    final accounts = fixture.accounts;
    await accounts.signInQqWindow();
    final revision = accounts.streamSessionRevision(_qq, web: true);
    for (final (code, error) in [
      ('stream_not_authorized', qrStreamNotAuthorized),
      ('stream_missing', qrStreamAddressMissing),
      ('stream_invalid', qrStreamInvalidResponse),
      ('stream_unsafe', qrStreamUnsafeMedia),
    ]) {
      fixture.respond = (call) {
        expect(call.method, 'qqStreamUri');
        throw PlatformException(code: code, message: '$_url $_credential');
      };
      final calls = fixture.calls.length;
      await expectLater(
        accounts.streamUri(_qq, _track, web: true),
        throwsA(same(error)),
      );
      expect(fixture.calls.length, calls + 1);
      expect(accounts.streamSessionRevision(_qq, web: true), revision);
    }
    for (final (code, error) in [
      ('forbidden', AccountErrorCode.forbidden),
      ('web_read_failed', AccountErrorCode.native),
    ]) {
      fixture.respond = (_) =>
          throw PlatformException(code: code, message: '$_url $_credential');
      await expectLater(
        accounts.streamUri(_qq, _track, web: true),
        throwsA(
          _error(error)
              .having((error) => error.message, 'message', 'QQ 音乐官网播放请求失败'),
        ),
      );
    }
    expect(fixture.secretWrites, isEmpty);
  });

  for (final action in ['webClosed', 'webInvalidated', 'switch', 'logout']) {
    test(
      '$action changes the QQ stream revision and cancels the pending result',
      () async {
        final fixture = await _Fixture.open();
        final accounts = fixture.accounts;
        await accounts.signInQqWindow();
        await fixture.enable(_netease);
        final revision = accounts.streamSessionRevision(_qq, web: true);
        final started = Completer<void>();
        final reply = Completer<String>();
        fixture.respond = (call) {
          expect(call.method, 'qqStreamUri');
          started.complete();
          return reply.future;
        };
        final pending = expectLater(
          accounts.streamUri(_qq, 'EditorialTrack'),
          throwsA(
            _error(
              action == 'webClosed'
                  ? AccountErrorCode.webClosed
                  : AccountErrorCode.cancelled,
            ),
          ),
        );
        await started.future;
        expect(accounts.state(_qq).busy, isTrue);
        expect(accounts.streamSessionRevision(_qq), revision);
        switch (action) {
          case 'switch':
            await accounts.openWebsite(_netease);
          case 'logout':
            await accounts.logout(_qq);
          default:
            await _websiteEvent(action);
        }
        await pending;
        reply.complete(_url);
        expect(accounts.streamSessionRevision(_qq, web: true), isNot(revision));
        expect(
          accounts.streamSessionRevision(_qq),
          accounts.streamSessionRevision(_qq, web: true),
        );
        expect(accounts.supportsStream(_qq, web: true), isFalse);
      },
    );
  }
}

TypeMatcher<AccountException> _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

Map<String, Object?> _item(String id, {String? coverUrl}) => {
  'id': id,
  'name': '测试项目',
  'subtitle': '测试艺人',
  'coverUrl': ?coverUrl,
};

Map<String, Object?> _page(
  List<Map<String, Object?>> items, {
  Object? nextOffset,
}) => {'items': items, 'nextOffset': nextOffset};

Future<void> _websiteEvent(String method) => TestDefaultBinaryMessengerBinding
    .instance
    .defaultBinaryMessenger
    .handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall(method, {'provider': 'qq'})),
      null,
    );

final class _Fixture {
  final calls = <MethodCall>[];
  final secretWrites = <Object?>[];
  final publicPlaylistIds = <int>[];
  late final AccountController accounts;
  FutureOr<Object?> Function(MethodCall)? respond;

  static Future<_Fixture> open({
    QrAccountProvider? netease,
    QrAccountProvider? qq,
  }) async {
    final fixture = _Fixture();
    final root = await Directory.systemTemp.createTemp('xl-daily-stream-test-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, fixture.native);
    fixture.accounts = AccountController.withDependencies(
      root: root,
      qrProviders: {
        _qq: qq ?? QqQrProvider(transport: fixture.publicDetail),
        _netease: ?netease,
      },
    );
    addTearDown(() async {
      fixture.accounts.dispose();
      messenger.setMockMethodCallHandler(_channel, null);
      await root.delete(recursive: true);
    });
    await fixture.enable(_qq);
    return fixture;
  }

  Future<void> enable(AccountPlatform platform) async {
    await accounts.install(platform);
    await accounts.setEnabled(platform, true);
  }

  Future<Object?> native(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'qqWebSignIn':
      case 'webSnapshot':
        return {
          'state': 'signedIn',
          'name': '测试账号',
          'message': '',
          'playlists': [_item(_playlist)],
          'tracks': [],
          'showsFavorites': true,
        };
      case 'qqLibraryPage':
      case 'qqStreamUri':
        return respond!(call);
      case 'secretWrite':
        secretWrites.add(call.arguments['value']);
      case 'secretRead':
        return secretWrites.lastOrNull;
      case 'webOpen':
      case 'webClose':
      case 'webClear':
      case 'secretDelete':
        break;
      default:
        fail('Unexpected method ${call.method}');
    }
    return null;
  }

  Future<QrResponse> publicDetail(
    QrRequest request,
    AccountOperation op,
  ) async {
    expect(request.headers, isNot(contains('cookie')));
    final body = jsonDecode(utf8.decode(request.body!)) as Map;
    expect(body['req']['method'], 'CgiGetDiss');
    publicPlaylistIds.add(body['req']['param']['disstid'] as int);
    return QrResponse(
      200,
      utf8.encode(
        jsonEncode({
          'code': 0,
          'req': {
            'code': 0,
            'data': {
              'total_song_num': 1,
              'songlist': [
                {'mid': 'PublicTrack', 'title': '公开曲目'},
              ],
            },
          },
        }),
      ),
    );
  }
}

final class _MediaProvider
    implements
        QrAccountProvider,
        QrDailyProvider,
        QrStreamProvider,
        QrStandardMp3StreamProvider,
        QrAlternateMp3StreamProvider {
  final dailyCalls = <(String, int, int)>[];
  final streamCalls = <(String, String)>[];
  final alternateCalls = <(String, String)>[];
  bool profileRejected = false;
  AccountException? streamError;

  @override
  Map<String, String> get methods => const {'app': '音乐 App'};
  @override
  List<String> get hosts => const [];
  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'synthetic-qr',
        interval: const Duration(milliseconds: 1),
      );
  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: _credential);
  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => profileRejected
      ? throw const AccountException(AccountErrorCode.unauthorized, 'expired')
      : const AccountProfile('test-user', '测试用户');
  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async => fail('Unexpected ordinary playlist request');
  @override
  Future<AccountPage> daily(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) async {
    dailyCalls.add((credential, offset, limit));
    return AccountPage([], offset + limit, personalized: true);
  }

  @override
  Future<Uri> streamUri(
    String credential,
    String id,
    AccountOperation op,
  ) async {
    streamCalls.add((credential, id));
    if (streamError case final error?) throw error;
    return Uri.parse(_url);
  }

  @override
  Future<Uri> standardMp3StreamUri(
    String credential,
    String id,
    AccountOperation op,
  ) async => fail('Unexpected standard MP3 request');

  @override
  Future<Uri> alternateMp3StreamUri(
    String credential,
    String id,
    AccountOperation op,
  ) async {
    op.check();
    alternateCalls.add((credential, id));
    return Uri.parse(_url);
  }
}
