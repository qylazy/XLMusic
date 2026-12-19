import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/cloud_library.dart';

const _channel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
const _qq = AccountPlatform.qq;
const _web = (platform: _qq, web: true);
const _editorial = (platform: _qq, web: false);
const _playlists = CloudSection.playlists;
const _favorites = CloudSection.favorites;
const _recommendations = CloudSection.recommendations;
const _daily = CloudSection.daily;
const _playlistUrl = 'https://y.qq.com/n/ryqq_v2/playlist/81';
const _privateUrl = 'https://y.qq.com/n/ryqq_v2/playlist/82';
const _trackUrl = 'https://y.qq.com/n/ryqq_v2/songDetail/SyntheticLike';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'web sign-in exposes only editorial reads on the QQ API source',
    () async {
      final h = await _Harness.open();
      final accounts = h.accounts;
      final cloud = h.cloud;
      expect(cloud.sources(_recommendations), isEmpty);
      await accounts.openWebsite(_qq);
      h.snapshot = _snapshot(state: 'signedOut');
      await accounts.syncWebsite(_qq);
      expect(cloud.sources(_recommendations), isEmpty);
      await expectLater(accounts.recommendations(_qq), throwsA(_unauthorized));

      h.snapshot = _snapshot();
      await accounts.signInQqWindow();
      expect(cloud.sources(_recommendations), [_editorial]);
      expect(cloud.sources(_favorites), [_web]);
      expect(cloud.sources(_playlists), [_web]);
      expect(cloud.label(_editorial), 'QQ 音乐');
      expect(accounts.state(_qq).authorized, isFalse);
      expect(accounts.state(_qq).profile, isNull);
      await expectLater(accounts.likes(_qq), throwsA(_unauthorized));
      await expectLater(accounts.playlists(_qq), throwsA(_unauthorized));
      await expectLater(accounts.tracks(_qq, '0:201'), throwsA(_unauthorized));
      await expectLater(accounts.tracks(_qq, '81'), throwsA(_unauthorized));
      await expectLater(accounts.tracks(_qq, 'public:81'), throwsA(_notFound));

      h.steps.addAll([
        _featured(List.generate(21, (i) => i + 11)),
        _detail(31, 'FeaturedTrack'),
        _featured([41]),
      ]);
      await cloud.load(_recommendations, _editorial);
      final first = cloud.page(_recommendations, _editorial);
      expect(first.items.length, 20);
      expect(first.hasMore, isTrue);
      expect(first.personalized, isFalse);
      await expectLater(accounts.tracks(_qq, 'public:31'), throwsA(_notFound));
      await cloud.load(_recommendations, _editorial, more: true);
      expect(
        cloud.page(_recommendations, _editorial).items.last.id,
        'public:31',
      );
      await cloud.load(_recommendations, _editorial, playlistId: 'public:31');
      expect(
        cloud
            .page(_recommendations, _editorial, playlistId: 'public:31')
            .items
            .single
            .id,
        'FeaturedTrack',
      );
      await cloud.load(_recommendations, _editorial, refresh: true);
      expect(
        cloud.page(_recommendations, _editorial).items.single.id,
        'public:41',
      );
      expect(
        cloud.page(_recommendations, _editorial, playlistId: 'public:31').items,
        isEmpty,
      );
      await expectLater(accounts.tracks(_qq, 'public:31'), throwsA(_notFound));
      expect(h.nativeCalls, ['webOpen', 'webSnapshot', 'qqWebSignIn']);
    },
  );

  test(
    'automatic QQ playlists read only confirmed public URLs and page tracks',
    () async {
      final h = await _Harness.open();
      final accounts = h.accounts;
      final cloud = h.cloud;
      await accounts.signInQqWindow();
      expect(accounts.hasAutomaticQqLibrary, isTrue);
      expect(cloud.isAutomaticQq(_web), isTrue);
      expect(cloud.isAutomaticQq(_editorial), isFalse);
      expect(cloud.page(_playlists, _web).items.first.id, _playlistUrl);
      expect(cloud.page(_favorites, _web).items.single.id, _trackUrl);
      for (final invalid in [
        'https://y.qq.com/n/ryqq_v2/playlist/83',
        'https://y.qq.com/n/ryqq_v2/playlist/081',
        '$_playlistUrl?extra=1',
        'https://other.example/n/ryqq_v2/playlist/81',
        'public:81',
        _trackUrl,
      ]) {
        await cloud.load(_playlists, _web, playlistId: invalid);
        expect(
          cloud.page(_playlists, _web, playlistId: invalid).loaded,
          isFalse,
        );
        await expectLater(
          accounts.qqWebsitePlaylistTracks(invalid),
          throwsA(_error(AccountErrorCode.invalidInput)),
        );
      }
      h.steps.addAll([
        _detail(81, 'FirstTrack', total: 2),
        _detail(81, 'SecondTrack', offset: 1, total: 2),
        _detail(82, 'Unreachable', code: 1000),
      ]);
      await cloud.load(_playlists, _web, playlistId: _playlistUrl);
      expect(
        cloud.page(_playlists, _web, playlistId: _playlistUrl).hasMore,
        isTrue,
      );
      await cloud.load(_playlists, _web, playlistId: _playlistUrl, more: true);
      final detail = cloud.page(_playlists, _web, playlistId: _playlistUrl);
      expect(detail.items.map((item) => item.id), [
        'FirstTrack',
        'SecondTrack',
      ]);
      expect(detail.hasMore, isFalse);
      await cloud.load(_playlists, _web, playlistId: _privateUrl);
      final unavailable = cloud.page(_playlists, _web, playlistId: _privateUrl);
      expect(unavailable.error, '此 QQ 音乐歌单的公开曲目不可用');
      expect(unavailable.items, isEmpty);
      expect(accounts.hasAutomaticQqLibrary, isTrue);
      expect(h.nativeCalls.where((method) => method != 'qqLibraryPage'), [
        'qqWebSignIn',
      ]);
      expect(h.libraryCalls.map((args) => args['playlistId']), [
        _playlistUrl,
        _playlistUrl,
        _privateUrl,
      ]);

      await accounts.syncWebsite(_qq);
      expect(accounts.hasAutomaticQqLibrary, isFalse);
      expect(cloud.isAutomaticQq(_web), isFalse);
      expect(cloud.page(_playlists, _web).items.first.id, _playlistUrl);
      await cloud.load(_playlists, _web, playlistId: _playlistUrl);
      expect(
        cloud.page(_playlists, _web, playlistId: _playlistUrl).items,
        isEmpty,
      );
      expect(h.nativeCalls.where((method) => method != 'qqLibraryPage'), [
        'qqWebSignIn',
        'webSnapshot',
      ]);
    },
  );

  for (final action in ['invalidate', 'replace', 'logout']) {
    test(
      '$action releases both QQ caches and cancels late public reads',
      () async {
        final h = await _Harness.open();
        final accounts = h.accounts;
        final cloud = h.cloud;
        await accounts.signInQqWindow();
        h.steps.addAll([
          _featured([31]),
          _detail(81, 'OriginalTrack'),
        ]);
        await cloud.load(_recommendations, _editorial);
        await cloud.load(_playlists, _web, playlistId: _playlistUrl);

        final started = Completer<void>();
        final reply = Completer<QrResponse>();
        h.steps.add((method, params) {
          expect(
            method,
            action == 'replace' ? 'CgiGetDiss' : 'get_hot_recommend',
          );
          started.complete();
          return reply.future;
        });
        final pending = action == 'replace'
            ? cloud.load(
                _playlists,
                _web,
                playlistId: _playlistUrl,
                refresh: true,
              )
            : cloud.load(_recommendations, _editorial, refresh: true);
        await started.future;
        switch (action) {
          case 'invalidate':
            await _event('webInvalidated');
          case 'replace':
            await accounts.signInQqWindow();
          case 'logout':
            await accounts.logout(_qq);
            expect(h.nativeCalls, contains('webClear'));
        }
        await pending;
        expect(accounts.hasAutomaticQqLibrary, action == 'replace');
        expect(
          cloud.page(_playlists, _web, playlistId: _playlistUrl).items,
          isEmpty,
        );
        expect(cloud.page(_recommendations, _editorial).items, isEmpty);

        reply.complete(
          _response({
            'v_hot': [_card(31)],
            'songlist': [
              {'mid': 'LateTrack', 'title': '迟到曲目'},
            ],
          }),
        );
        if (action != 'replace') await accounts.signInQqWindow();
        await expectLater(
          accounts.tracks(_qq, 'public:31'),
          throwsA(_notFound),
        );
        h.steps.addAll([
          _featured([41]),
          _detail(81, 'NewTrack'),
        ]);
        await cloud.load(_recommendations, _editorial);
        await cloud.load(_playlists, _web, playlistId: _playlistUrl);
        expect(
          cloud.page(_recommendations, _editorial).items.single.id,
          'public:41',
        );
        expect(
          cloud
              .page(_playlists, _web, playlistId: _playlistUrl)
              .items
              .single
              .id,
          'NewTrack',
        );
      },
    );
  }

  test(
    'automatic QQ extends both snapshot lists and can read a new playlist',
    () async {
      final h = await _Harness.open();
      await h.accounts.signInQqWindow();
      final cloud = h.cloud;
      expect(cloud.page(_favorites, _web).items.single.id, _trackUrl);
      expect(cloud.page(_playlists, _web).items.first.id, _playlistUrl);

      final secondFavorites = Completer<void>();
      final releaseFavorites = Completer<void>();
      final expanded = _qqPlaylist(124);
      h.readLibrary = (args) async {
        final offset = args['offset'] as int;
        final limit = args['limit'] as int;
        final section = args['section'] as String;
        expect(limit, 20);
        if (section == 'favorites' && offset == 20) {
          secondFavorites.complete();
          await releaseFavorites.future;
        }
        if (section == 'tracks') expect(args['playlistId'], expanded);
        final end = (offset + limit).clamp(0, 125);
        return _libraryPage([
          for (var index = offset; index < end; index++)
            section == 'playlists' ? _qqPlaylist(index) : _qqTrack(index),
        ], nextOffset: end < 125 ? end : null);
      };

      final favorites = cloud.loadAll(_favorites, _web);
      expect(cloud.page(_favorites, _web).items.single.id, _trackUrl);
      await secondFavorites.future;
      expect(cloud.page(_favorites, _web).items, hasLength(20));
      releaseFavorites.complete();
      await favorites;
      await cloud.loadAll(_playlists, _web);
      expect(cloud.page(_favorites, _web).items, hasLength(125));
      expect(cloud.page(_playlists, _web).items.last.id, expanded);
      await cloud.loadAll(_playlists, _web, playlistId: expanded);
      expect(
        cloud.page(_playlists, _web, playlistId: expanded).items,
        hasLength(125),
      );
      expect(cloud.page(_favorites, _web).hasMore, isFalse);
      for (final section in ['favorites', 'playlists', 'tracks']) {
        expect(
          h.libraryCalls
              .where((args) => args['section'] == section)
              .map((args) => args['offset']),
          [0, 20, 40, 60, 80, 100, 120],
        );
      }
    },
  );

  test(
    'automatic QQ tries missing snapshot likes and reads daily songs',
    () async {
      final h = await _Harness.open();
      h.snapshot = _snapshot(showsFavorites: false);
      await h.accounts.signInQqWindow();
      expect(h.cloud.sources(_favorites), [_web]);
      expect(h.cloud.page(_favorites, _web).loaded, isFalse);
      expect(h.cloud.sources(_daily), [_web]);
      h.readLibrary = (args) {
        final section = args['section'];
        expect(args['offset'], 0);
        return switch (section) {
          'favorites' => _libraryPage([_qqTrack(1)]),
          'daily' => _libraryPage([_qqTrack(2)]),
          _ => fail('Unexpected QQ library section $section'),
        };
      };
      await h.cloud.loadAll(_favorites, _web);
      await h.cloud.loadAll(_daily, _web);
      expect(h.cloud.page(_favorites, _web).items.single.id, _qqTrack(1));
      expect(h.cloud.page(_daily, _web).items.single.id, _qqTrack(2));
      expect(h.cloud.page(_daily, _web).personalized, isTrue);
      expect(h.cloud.sources(_recommendations), [_editorial]);
    },
  );

  test(
    'old QQ native reader keeps snapshot items and exposes a hint',
    () async {
      final h = await _Harness.open();
      await h.accounts.signInQqWindow();
      await h.cloud.loadAll(_favorites, _web);
      final favorites = h.cloud.page(_favorites, _web);
      expect(favorites.items.single.id, _trackUrl);
      expect(favorites.error, '此版本暂不支持自动读取完整 QQ 音乐曲库');
      expect(favorites.loading, isFalse);
      expect(favorites.hasMore, isFalse);
      expect(h.libraryCalls.single['offset'], 0);
    },
  );

  test(
    'replacing automatic QQ drops late pages from the previous user',
    () async {
      final h = await _Harness.open();
      await h.accounts.signInQqWindow();
      final secondStarted = Completer<void>();
      final oldPage = Completer<Object?>();
      h.readLibrary = (args) {
        if (args['offset'] == 0) {
          return _libraryPage([_qqTrack(1)], nextOffset: 20);
        }
        secondStarted.complete();
        return oldPage.future;
      };

      final loading = h.cloud.loadAll(_favorites, _web);
      await secondStarted.future;
      expect(h.cloud.page(_favorites, _web).items.single.id, _qqTrack(1));
      await h.accounts.signInQqWindow();
      await loading;
      expect(h.cloud.page(_favorites, _web).items.single.id, _trackUrl);

      h.readLibrary = (args) {
        expect(args['offset'], 0);
        return _libraryPage([_qqTrack(3)]);
      };
      oldPage.complete(_libraryPage([_qqTrack(2)]));
      await h.cloud.loadAll(_favorites, _web);
      expect(h.cloud.page(_favorites, _web).items.single.id, _qqTrack(3));
    },
  );

  test(
    'QQ website snapshot alone cannot enable public reads without its provider',
    () async {
      final h = await _Harness.open(realProvider: false);
      await h.accounts.signInQqWindow();
      expect(h.cloud.sources(_playlists), [_web]);
      expect(h.cloud.sources(_recommendations), isEmpty);
      expect(h.cloud.isAutomaticQq(_web), isFalse);
      await expectLater(
        h.accounts.recommendations(_qq),
        throwsA(_error(AccountErrorCode.unsupported)),
      );
    },
  );
}

typedef _Step = FutureOr<QrResponse> Function(String, Map<String, Object?>);

class _Harness {
  final steps = <_Step>[];
  final nativeCalls = <String>[];
  final libraryCalls = <Map<Object?, Object?>>[];
  FutureOr<Object?> Function(Map<Object?, Object?>)? readLibrary;
  var snapshot = _snapshot();
  late final AccountController accounts;
  late final CloudLibrary cloud;

  static Future<_Harness> open({bool realProvider = true}) async {
    final h = _Harness();
    final root = await Directory.systemTemp.createTemp('qq-website-library-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.arguments['provider'], 'qq');
      h.nativeCalls.add(call.method);
      if (call.method == 'qqLibraryPage') {
        final args = call.arguments as Map<Object?, Object?>;
        h.libraryCalls.add(args);
        final read = h.readLibrary;
        if (read == null) throw MissingPluginException();
        return read(args);
      }
      return switch (call.method) {
        'qqWebSignIn' || 'webSnapshot' => h.snapshot,
        'webOpen' || 'webClose' || 'webClear' || 'secretDelete' => null,
        _ => fail('Unexpected native call ${call.method}'),
      };
    });
    h.accounts = AccountController.withDependencies(
      root: root,
      qrProviders: {if (realProvider) _qq: QqQrProvider(transport: h.request)},
    );
    h.cloud = CloudLibrary(h.accounts);
    addTearDown(() async {
      h.cloud.dispose();
      h.accounts.dispose();
      messenger.setMockMethodCallHandler(_channel, null);
      await root.delete(recursive: true);
      expect(h.steps, isEmpty);
    });
    await h.accounts.install(_qq);
    await h.accounts.setEnabled(_qq, true);
    return h;
  }

  Future<QrResponse> request(QrRequest request, AccountOperation op) async {
    op.check();
    expect(request.uri, Uri.https('u.y.qq.com', '/cgi-bin/musicu.fcg'));
    expect(request.method, 'POST');
    expect(request.headers.keys, isNot(contains('cookie')));
    expect(request.headers.keys, isNot(contains('authorization')));
    final body = jsonDecode(utf8.decode(request.body!)) as Map<String, Object?>;
    expect(body.keys, unorderedEquals(['comm', 'req']));
    expect(body['comm'], {'g_tk': 5381, 'ct': 24, 'platform': 'yqq', 'cv': 0});
    final req = body['req'] as Map<String, Object?>;
    expect(steps, isNotEmpty);
    return steps.removeAt(0)(
      req['method'] as String,
      req['param'] as Map<String, Object?>,
    );
  }
}

String _qqTrack(int index) =>
    'https://y.qq.com/n/ryqq_v2/songDetail/Track$index';
String _qqPlaylist(int index) =>
    'https://y.qq.com/n/ryqq_v2/playlist/${1000 + index}';

Map<String, Object?> _libraryPage(List<String> ids, {int? nextOffset}) => {
  'items': [
    for (final id in ids) {'id': id, 'name': '曲库项目', 'subtitle': ''},
  ],
  'nextOffset': ?nextOffset,
};

Map<String, Object?> _snapshot({
  String state = 'signedIn',
  bool showsFavorites = true,
}) => {
  'state': state,
  'name': state == 'signedIn' ? '合成用户' : '',
  'message': '',
  'showsFavorites': showsFavorites,
  'playlists': [
    if (state == 'signedIn')
      for (final url in [_playlistUrl, _privateUrl])
        {'id': url, 'name': '测试歌单', 'subtitle': ''},
  ],
  'tracks': [
    if (state == 'signedIn' && showsFavorites)
      {'id': _trackUrl, 'name': '测试喜欢曲目', 'subtitle': ''},
  ],
};

Future<void> _event(String method) => TestDefaultBinaryMessengerBinding
    .instance
    .defaultBinaryMessenger
    .handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall(method, {'provider': 'qq'})),
      null,
    );

Matcher _error(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);
final _unauthorized = _error(AccountErrorCode.unauthorized);
final _notFound = _error(AccountErrorCode.notFound);

Map<String, Object> _card(int id) => {
  'type': 10014,
  'content_id': id,
  'title': '合成精选 $id',
};

_Step _featured(List<int> ids) => (method, params) {
  expect(method, 'get_hot_recommend');
  expect(params, {'async': 1, 'cmd': 2});
  return _response({'v_hot': ids.map(_card).toList()});
};

_Step _detail(
  int id,
  String track, {
  int offset = 0,
  int total = 1,
  int code = 0,
}) => (method, params) {
  expect(method, 'CgiGetDiss');
  expect(params, {
    'disstid': id,
    'dirid': 0,
    'tag': true,
    'song_begin': offset,
    'song_num': 20,
    'userinfo': true,
    'orderlist': true,
    'enc_host_uin': '',
  });
  return _response({
    'total_song_num': total,
    'songlist': [
      {'mid': track, 'title': '合成曲目'},
    ],
  }, code: code);
};

QrResponse _response(Map<String, Object> data, {int code = 0}) => QrResponse(
  200,
  utf8.encode(
    jsonEncode({
      'code': 0,
      'req': {'code': code, 'data': data},
    }),
  ),
);
