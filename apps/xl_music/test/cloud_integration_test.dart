import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/cloud_library.dart';

const _qq = (platform: AccountPlatform.qq, web: false);
const _qqWebsite = (platform: AccountPlatform.qq, web: true);
const _netease = (platform: AccountPlatform.netease, web: false);
const _favorites = CloudSection.favorites;
const _playlists = CloudSection.playlists;
const _recommendations = CloudSection.recommendations;
const _qqUser = 12345678;
const _qqOwner = 'fixture-encrypted-qq-owner';
const _qqToken = 'fixture-private-qq-key';
const _neteaseUser = 24681357;
const _neteaseToken = 'fixture-private-netease-cookie';
const _qrKey = 'cloud-integration-qr-key';
const _qrCode = 'cloud-integration-wx-code';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('QQ and NetEase keep cloud pages and authorization isolated', () async {
    final root = await Directory.systemTemp.createTemp('xl-cloud-integration-');
    addTearDown(() => root.delete(recursive: true));
    final boundary = _Boundary(root);
    var accounts = boundary.createController();
    var cloud = CloudLibrary(accounts);
    addTearDown(() {
      cloud.dispose();
      accounts.dispose();
    });

    for (final source in [_qq, _netease]) {
      await accounts.install(source.platform);
      await accounts.setEnabled(source.platform, true);
    }
    await _expectHidden(cloud, _qq);
    await _expectHidden(cloud, _netease);
    expect(boundary.requests, 0);

    boundary.neteaseReplies.addAll([
      ('/login/qrcode/unikey', _json({'code': 200, 'unikey': _qrKey})),
      (
        '/login/qrcode/client/login',
        _json({'code': 803}, cookies: {'MUSIC_U': _neteaseToken}),
      ),
      _neteaseProfile,
    ]);
    await Future.wait([
      accounts.startQrLogin(_qq.platform, method: 'wechat'),
      accounts.startQrLogin(_netease.platform, method: 'app'),
    ]);
    expect(accounts.qrLogin(_qq.platform)?.phase, QrPhase.confirmed);
    expect(accounts.qrLogin(_netease.platform)?.phase, QrPhase.confirmed);
    expect(accounts.state(_qq.platform).profile?.id, '$_qqUser');
    expect(accounts.state(_netease.platform).profile?.id, '$_neteaseUser');
    _expectSources(cloud, [_qq, _netease]);
    expect(
      boundary.credentials.keys,
      unorderedEquals([_qq.platform, _netease.platform]),
    );
    expect(boundary.credentials[_qq.platform], contains(_qqToken));
    expect(boundary.credentials[_netease.platform], contains(_neteaseToken));

    boundary.queueNeteaseTracks(1703, 1803, '网易云本人喜欢', locateLikes: true);
    final qqLikes = cloud.load(_favorites, _qq);
    final neteaseLikes = cloud.load(_favorites, _netease);
    expect(cloud.page(_favorites, _qq).loading, isTrue);
    expect(cloud.page(_favorites, _netease).loading, isTrue);
    await Future.wait([qqLikes, neteaseLikes]);
    _expectPage(cloud.page(_favorites, _qq), [
      ('8801', 'QQ 本人喜欢'),
    ], hasMore: true);
    _expectPage(cloud.page(_favorites, _netease), [('1803', '网易云本人喜欢')]);
    await cloud.load(_favorites, _qq, more: true);
    _expectPage(cloud.page(_favorites, _qq), [
      ('8801', 'QQ 本人喜欢'),
      ('8802', 'QQ 另一首喜欢'),
    ]);

    boundary.neteaseReplies.addAll([_neteaseProfile, _neteasePlaylists]);
    await Future.wait([
      cloud.load(_playlists, _qq),
      cloud.load(_playlists, _netease),
    ]);
    _expectPage(cloud.page(_playlists, _qq), [
      ('0:201', 'QQ 喜欢歌单'),
      ('781:7', 'QQ 自建歌单'),
    ]);
    _expectPage(cloud.page(_playlists, _netease), [
      ('1701', '网易云收藏的他人歌单'),
      ('1702', '网易云自建歌单'),
      ('1703', '网易云本人喜欢歌单'),
    ]);
    final qqPlaylist = cloud.page(_playlists, _qq).items[1].id;
    final neteasePlaylist = cloud.page(_playlists, _netease).items[1].id;
    boundary.queueNeteaseTracks(1702, 1802, '网易云自建曲目');
    await Future.wait([
      cloud.load(_playlists, _qq, playlistId: qqPlaylist),
      cloud.load(_playlists, _netease, playlistId: neteasePlaylist),
    ]);
    _expectPage(cloud.page(_playlists, _qq, playlistId: qqPlaylist), [
      ('8803', 'QQ 自建曲目'),
    ]);
    _expectPage(cloud.page(_playlists, _netease, playlistId: neteasePlaylist), [
      ('1802', '网易云自建曲目'),
    ]);

    boundary.neteaseReplies.addAll([
      _neteaseProfile,
      (
        '/v1/discovery/recommend/resource',
        _neteaseJson({
          'recommend': [
            {'id': 1704, 'name': '网易云个性化推荐'},
          ],
        }),
      ),
    ]);
    await Future.wait([
      cloud.load(_recommendations, _qq),
      cloud.load(_recommendations, _netease),
    ]);
    _expectPage(cloud.page(_recommendations, _qq), [('public:781', 'QQ 公开推荐')]);
    _expectPage(cloud.page(_recommendations, _netease), [
      ('1704', '网易云个性化推荐'),
    ], personalized: true);
    final qqRecommendation = cloud.page(_recommendations, _qq).items.single.id;
    final neteaseRecommendation = cloud
        .page(_recommendations, _netease)
        .items
        .single
        .id;
    boundary.queueNeteaseTracks(1704, 1804, '网易云推荐曲目');
    await Future.wait([
      cloud.load(_recommendations, _qq, playlistId: qqRecommendation),
      cloud.load(_recommendations, _netease, playlistId: neteaseRecommendation),
    ]);
    _expectPage(
      cloud.page(_recommendations, _qq, playlistId: qqRecommendation),
      [('8804', 'QQ 公开推荐曲目')],
    );
    _expectPage(
      cloud.page(_recommendations, _netease, playlistId: neteaseRecommendation),
      [('1804', '网易云推荐曲目')],
    );
    expect(boundary.neteaseReplies, isEmpty);
    await _expectSettings(root, qqLinked: true, neteaseLinked: true);

    final beforeLogout = boundary.requests;
    final nativeBeforeLogout = boundary.nativeCalls.length;
    await accounts.logout(_qq.platform);
    expect(
      accounts.state(_qq.platform).authorization,
      AccountAuthorization.signedOut,
    );
    expect(accounts.state(_qq.platform).profile, isNull);
    expect(accounts.state(_netease.platform).authorized, isTrue);
    _expectSources(cloud, [_netease]);
    await _expectHidden(
      cloud,
      _qq,
      playlistId: qqPlaylist,
      recommendationId: qqRecommendation,
    );
    expect(boundary.requests, beforeLogout);
    expect(boundary.nativeCalls.skip(nativeBeforeLogout), [
      ('webClear', _qq.platform),
      ('secretDelete', _qq.platform),
    ]);
    expect(boundary.credentials.keys, [_netease.platform]);
    _expectPage(cloud.page(_favorites, _netease), [('1803', '网易云本人喜欢')]);
    boundary.queueNeteaseTracks(1702, 1802, '网易云自建曲目');
    await cloud.load(
      _playlists,
      _netease,
      playlistId: neteasePlaylist,
      refresh: true,
    );
    _expectPage(cloud.page(_playlists, _netease, playlistId: neteasePlaylist), [
      ('1802', '网易云自建曲目'),
    ]);
    await _expectSettings(root, qqLinked: false, neteaseLinked: true);

    void reopen() {
      cloud.dispose();
      accounts.dispose();
      accounts = boundary.createController();
      cloud = CloudLibrary(accounts);
    }

    reopen();
    boundary.neteaseReplies.add(_neteaseProfile);
    final restored = Completer<void>();
    void onRestore() {
      if (accounts.state(_netease.platform).authorized &&
          !restored.isCompleted) {
        restored.complete();
      }
    }

    accounts.addListener(onRestore);
    final nativeBeforeRestore = boundary.nativeCalls.length;
    await accounts.load();
    await restored.future.timeout(const Duration(seconds: 5));
    accounts.removeListener(onRestore);
    expect(boundary.nativeCalls.skip(nativeBeforeRestore), [
      ('secretRead', _netease.platform),
    ]);
    _expectSources(cloud, [_netease]);
    for (final section in CloudSection.values) {
      _expectEmpty(cloud.page(section, _netease));
    }
    _expectEmpty(
      cloud.page(_recommendations, _netease, playlistId: neteaseRecommendation),
    );
    boundary.queueNeteaseTracks(1703, 1803, '网易云本人喜欢', locateLikes: true);
    await cloud.load(_favorites, _netease);
    _expectPage(cloud.page(_favorites, _netease), [('1803', '网易云本人喜欢')]);
    expect(boundary.neteaseReplies, isEmpty);

    // The OS may remove the secret while the account's link metadata still exists.
    boundary.credentials.remove(_netease.platform);
    reopen();
    final beforeMissingSecret = boundary.requests;
    final nativeBeforeMissingSecret = boundary.nativeCalls.length;
    await accounts.load();
    await accounts.recheckQrLogin(_netease.platform);
    expect(boundary.nativeCalls.skip(nativeBeforeMissingSecret), [
      ('secretRead', _netease.platform),
      ('secretDelete', _netease.platform),
    ]);
    expect(
      accounts.state(_netease.platform).authorization,
      AccountAuthorization.signedOut,
    );
    expect(accounts.state(_netease.platform).profile, isNull);
    _expectSources(cloud, []);
    await _expectHidden(
      cloud,
      _netease,
      playlistId: neteasePlaylist,
      recommendationId: neteaseRecommendation,
    );
    expect(boundary.requests, beforeMissingSecret);
    await _expectSettings(root, qqLinked: false, neteaseLinked: false);
  }, timeout: const Timeout(Duration(seconds: 20)));

  test(
    'direct QQ is preferred and the explicit website keeps its own library',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'xl-cloud-qq-sources-',
      );
      final boundary = _Boundary(root);
      final accounts = boundary.createController();
      final cloud = CloudLibrary(accounts);
      addTearDown(() async {
        cloud.dispose();
        accounts.dispose();
        await root.delete(recursive: true);
      });
      await accounts.install(_qq.platform);
      await accounts.setEnabled(_qq.platform, true);
      await accounts.startQrLogin(_qq.platform, method: 'wechat');
      await cloud.loadAll(_favorites, _qq);
      await accounts.signInQqWindow();

      expect(cloud.sources(_favorites), [_qq, _qqWebsite]);
      expect(cloud.sources(_playlists), [_qq, _qqWebsite]);
      expect(cloud.sources(_recommendations), [_qq]);
      expect(cloud.isAutomaticQq(_qq), isFalse);
      expect(cloud.page(_favorites, _qq).items.map((item) => item.id), [
        '8801',
        '8802',
      ]);
      await cloud.loadAll(_favorites, _qqWebsite);
      expect(cloud.page(_favorites, _qqWebsite).items.single.id, _websiteTrack);
      expect(cloud.page(_favorites, _qq).items.first.id, '8801');
    },
  );
}

void _expectSources(CloudLibrary cloud, List<CloudSource> sources) {
  for (final section in CloudSection.values) {
    expect(
      cloud.sources(section),
      unorderedEquals(sources),
      reason: section.name,
    );
  }
}

Future<void> _expectHidden(
  CloudLibrary cloud,
  CloudSource source, {
  String? playlistId,
  String? recommendationId,
}) async {
  for (final (section, id) in [
    for (final section in CloudSection.values) (section, null),
    if (playlistId != null) (_playlists, playlistId),
    if (recommendationId != null) (_recommendations, recommendationId),
  ]) {
    expect(cloud.sources(section), isNot(contains(source)));
    _expectEmpty(cloud.page(section, source, playlistId: id));
    await cloud.load(section, source, playlistId: id, refresh: true);
    _expectEmpty(cloud.page(section, source, playlistId: id));
  }
}

void _expectEmpty(CloudPage page) {
  expect(page.loaded, isFalse);
  expect(page.loading, isFalse);
  expect(page.items, isEmpty);
  expect(page.hasMore, isFalse);
  expect(page.personalized, isFalse);
  expect(page.error, isNull);
}

void _expectPage(
  CloudPage page,
  List<(String, String)> items, {
  bool hasMore = false,
  bool personalized = false,
}) {
  expect(page.error, isNull);
  expect(page.loaded, isTrue);
  expect(page.loading, isFalse);
  expect(page.items.map((item) => (item.id, item.name)), orderedEquals(items));
  expect(page.hasMore, hasMore);
  expect(page.personalized, personalized);
}

Future<void> _expectSettings(
  Directory root, {
  required bool qqLinked,
  required bool neteaseLinked,
}) async {
  final settings = Directory(p.join(root.path, 'accounts-v1'));
  expect(await root.list().map((entity) => entity.path).toList(), [
    settings.path,
  ]);
  expect(
    await settings.list().map((entity) => entity.path).toList(),
    unorderedEquals([
      p.join(settings.path, 'qq.json'),
      p.join(settings.path, 'netease.json'),
    ]),
  );
  for (final (platform, linked) in [
    ('qq', qqLinked),
    ('netease', neteaseLinked),
  ]) {
    final file = File(p.join(settings.path, '$platform.json'));
    expect(jsonDecode(await file.readAsString()), {
      'version': 1,
      'installed': true,
      'enabled': true,
      'linked': linked,
    });
  }
}

final class _Boundary {
  _Boundary(this.root);

  final Directory root;
  final credentials = <AccountPlatform, String>{};
  final nativeCalls = <(String, AccountPlatform)>[];
  final neteaseReplies = Queue<(String, QrResponse)>();
  int requests = 0;

  AccountController createController() => AccountController.withDependencies(
    root: root,
    qrProviders: {
      _qq.platform: QqQrProvider(transport: _transport(_qqReply)),
      _netease.platform: NeteaseQrProvider(
        transport: _transport(_neteaseReply),
      ),
    },
    spotifyTransport: (_, _) async => fail('Unexpected Spotify request'),
    nativeCall: (method, args) async {
      final platform = AccountPlatform.values.byName(
        args['provider'] as String,
      );
      expect([_qq.platform, _netease.platform], contains(platform));
      nativeCalls.add((method, platform));
      switch (method) {
        case 'secretWrite':
          credentials[platform] = args['value'] as String;
        case 'secretRead':
          return credentials[platform];
        case 'secretDelete':
          credentials.remove(platform);
        case 'qqWebSignIn':
          return {
            'state': 'signedIn',
            'name': '合成官网账号',
            'message': '',
            'showsFavorites': true,
            'playlists': [],
            'tracks': [_websiteTrackRow],
          };
        case 'qqLibraryPage':
          expect(args['section'], 'favorites');
          expect(args['offset'], 0);
          return {
            'items': [_websiteTrackRow],
          };
        case 'webClear':
          break;
        default:
          fail('Unexpected native method $method');
      }
      return null;
    },
  );

  QrTransport _transport(QrResponse Function(QrRequest) reply) =>
      (request, op) async {
        op.check();
        expect(request.uri.scheme, 'https');
        requests++;
        return reply(request);
      };

  QrResponse _neteaseReply(QrRequest request) {
    final path = request.uri.path;
    expect(request.uri.host, 'music.163.com');
    expect(request.method, 'POST');
    expect(
      request.headers['Cookie'],
      path.startsWith('/weapi/login/') ? isNull : 'MUSIC_U=$_neteaseToken',
    );
    expect(
      neteaseReplies,
      isNotEmpty,
      reason: 'Unexpected NetEase request $path',
    );
    final (expectedPath, response) = neteaseReplies.removeFirst();
    expect(path, '/weapi$expectedPath');
    return response;
  }

  void queueNeteaseTracks(
    int playlistId,
    int trackId,
    String title, {
    bool locateLikes = false,
  }) {
    neteaseReplies.addAll([
      _neteaseProfile,
      if (locateLikes) _neteasePlaylists,
      (
        '/v6/playlist/detail',
        _neteaseJson({
          'playlist': {
            'id': playlistId,
            'trackIds': [
              {'id': trackId},
            ],
          },
        }),
      ),
      (
        '/v3/song/detail',
        _neteaseJson({
          'songs': [
            {'id': trackId, 'name': title, 'ar': []},
          ],
        }),
      ),
    ]);
  }
}

const _websiteTrack = 'https://y.qq.com/n/ryqq_v2/songDetail/SyntheticWebsite';
const _websiteTrackRow = {'id': _websiteTrack, 'name': '官网喜欢', 'subtitle': ''};

final _neteaseProfile = (
  '/nuser/account/get',
  _neteaseJson({
    'account': {'id': _neteaseUser},
    'profile': {'userId': _neteaseUser, 'nickname': '网易云集成账号'},
  }),
);

final _neteasePlaylists = (
  '/user/playlist',
  _neteaseJson({
    'playlist': [
      {'id': 1701, 'name': '网易云收藏的他人歌单', 'specialType': 5, 'userId': 98765432},
      {'id': 1702, 'name': '网易云自建歌单', 'specialType': 0, 'userId': _neteaseUser},
      {
        'id': 1703,
        'name': '网易云本人喜欢歌单',
        'specialType': 5,
        'userId': _neteaseUser,
      },
    ],
    'more': false,
  }),
);

QrResponse _qqReply(QrRequest request) {
  switch (request.uri.path) {
    case '/connect/qrconnect':
      return QrResponse(
        200,
        utf8.encode('<img src="/connect/qrcode/$_qrKey">'),
      );
    case '/connect/qrcode/$_qrKey':
      return QrResponse(200, _qrImage);
    case '/connect/l/qrconnect':
      expect(request.uri.queryParameters['uuid'], _qrKey);
      return QrResponse(
        200,
        utf8.encode("window.wx_errcode=405; window.wx_code='$_qrCode';"),
      );
    case '/cgi-bin/musicu.fcg':
      return _qqMusicu(request);
    default:
      fail('Unexpected QQ request ${request.uri.path}');
  }
}

QrResponse _qqMusicu(QrRequest request) {
  expect(request.uri.host, 'u.y.qq.com');
  expect(request.method, 'POST');
  final encoded = utf8.decode(request.body!);
  final body = jsonDecode(encoded) as Map<String, Object?>;
  final slot = body.containsKey('req_0') ? 'req_0' : 'req';
  final rpc = body[slot] as Map<String, Object?>;
  final params = rpc['param'] as Map<String, Object?>;
  final comm = body['comm'] as Map<String, Object?>;
  final method = rpc['method'];
  final directory = (params['disstid'], params['dirid']);
  final isPublic =
      method == 'Login' ||
      method == 'get_hot_recommend' ||
      (method == 'CgiGetDiss' && directory == (781, 0));
  if (isPublic) {
    expect(slot, 'req');
    expect(request.headers['cookie'], isNull);
    expect(comm['uin'], isNull);
    expect(encoded, isNot(contains(_qqToken)));
  } else {
    expect(slot, 'req_0');
    expect(request.headers['cookie'], contains('qm_keyst=$_qqToken'));
    expect(comm['uin'], '$_qqUser');
  }
  expect(
    comm['authst'],
    !isPublic && method == 'CgiGetDiss' ? _qqToken : isNull,
  );

  final Map<String, Object?> data;
  switch (method) {
    case 'Login':
      expect(params['code'], _qrCode);
      data = {'musicid': _qqUser, 'musickey': _qqToken, 'encryptUin': _qqOwner};
    case 'GetLoginUserInfo':
      data = {
        'info': {'musicid': _qqUser, 'nick': 'QQ 集成账号'},
      };
    case 'GetPlaylistByUin':
      expect(params['uin'], '$_qqUser');
      data = {
        'v_playlist': [
          {'tid': 0, 'dirId': 201, 'dirName': 'QQ 喜欢歌单'},
          {'tid': 781, 'dirId': 7, 'dirName': 'QQ 自建歌单'},
        ],
      };
    case 'GetPlaylistFavInfo_v2':
      expect(params['uin'], _qqOwner);
      data = {'v_list': [], 'total': 0};
    case 'get_hot_recommend':
      data = {
        'v_hot': [
          {'type': 10014, 'content_id': 781, 'title': 'QQ 公开推荐'},
        ],
      };
    case 'CgiGetDiss':
      expect(params['enc_host_uin'], params['dirid'] == 0 ? '' : _qqOwner);
      data = switch ((directory, params['song_begin'])) {
        ((0, 201), 0) => _qqTracks(8801, 'QQ 本人喜欢', total: 2, liked: true),
        ((0, 201), 1) => _qqTracks(8802, 'QQ 另一首喜欢', total: 2, liked: true),
        ((781, 7), 0) => _qqTracks(8803, 'QQ 自建曲目'),
        ((781, 0), 0) => _qqTracks(8804, 'QQ 公开推荐曲目'),
        _ => fail('Unexpected QQ playlist or track offset $params'),
      };
    default:
      fail('Unexpected QQ musicu method $method');
  }
  return _json({
    'code': 0,
    slot: {'code': 0, 'data': data},
  });
}

Map<String, Object?> _qqTracks(
  int id,
  String name, {
  int total = 1,
  bool liked = false,
}) => {
  'songlist': [
    {'id': id, 'name': name},
  ],
  'total_song_num': total,
  if (liked) 'dirinfo': {'dirid': 201, 'owndir': true, 'encrypt_uin': _qqOwner},
};

QrResponse _neteaseJson(Map<String, Object?> fields) =>
    _json({'code': 200, ...fields});

QrResponse _json(
  Map<String, Object?> body, {
  Map<String, String> cookies = const {},
}) => QrResponse(200, utf8.encode(jsonEncode(body)), cookies: cookies);

final _qrImage = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==',
);
