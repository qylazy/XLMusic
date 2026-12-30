import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/cloud_playback.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/diagnostic_log.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/playlist_health.dart';
import 'package:xl_music/src/playlist_rotation.dart';
import 'package:xl_music/src/unified_music.dart';

import '../tool/check_decoder.dart' as decoder;
import '../tool/deck_test.dart' show openSilentDeck, until;

const _source = (platform: AccountPlatform.qq, web: false);
const _netease = (platform: AccountPlatform.netease, web: false);
const _songs = [
  AccountItem('23401', '云端曲目一', '歌手'),
  AccountItem('23402', '云端曲目二', '歌手'),
];
const _credential = 'fake-private-cookie';
const _token = 'fake-signed-link';
const _duration = Duration(seconds: 10);
const _host = 'dl.stream.qqmusic.qq.com';
const _neteaseHost = 'm701.music.126.net';
const _alternateNeteaseHost = 'm801.music.126.net';
const _signedPath =
    '/20261218090102/0123456789abcdef0123456789abcdef'
    '/jdyyaac/obj/test/12/abcdef0123456789abcdef0123456789.m4a';
const _signedQuery = 'signature=$_token%2B%2F&part=one&part=two&flag';
const _neteaseForbidden = '网易云音乐的音频服务器拒绝请求（HTTP 403），请重试';
final _cdnGroupsUri = Uri.https('music.163.com', '/api/cdns');
const _cdnGroups = {
  'code': 200,
  'data': [
    ['m1.music.126.net', 'm2.music.126.net'],
    [_neteaseHost, _alternateNeteaseHost],
  ],
};
final _sampleMp3 = [0xff, 0xfb, 0x90, 0x64, ...List.filled(416, 0)];

Uri _qq(String path) => Uri.https(_host, path, {'vkey': _token});

Uri _signedNetease([String host = _neteaseHost]) =>
    Uri.parse('https://$host$_signedPath?$_signedQuery');

Future<void> _serveCdnGroups(HttpRequest request, Object body) async {
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(body));
  await request.response.close();
}

Future<void> _serveFullRange(HttpRequest request, List<int> audio) async {
  request.response.statusCode = 206;
  request.response.headers.contentType = ContentType('audio', 'mpeg');
  request.response.headers.set(
    HttpHeaders.contentRangeHeader,
    'bytes 0-${audio.length - 1}/${audio.length}',
  );
  request.response.contentLength = audio.length;
  request.response.add(audio);
  await request.response.close();
}

Future<void> _serveRawAudio(
  HttpRequest request,
  int status,
  List<String> headers,
  List<int> body,
) async {
  final socket = await request.response.detachSocket(writeHeaders: false);
  try {
    socket.write(
      [
        'HTTP/1.1 $status Fixture',
        'Connection: close',
        ...headers,
        '',
        '',
      ].join('\r\n'),
    );
    socket.add(body);
    await socket.flush();
  } finally {
    await socket.close();
  }
}

Future<void> _deny(HttpRequest request, int status) async {
  request.response.statusCode = status;
  request.response.cookies.add(Cookie('session', _credential));
  request.response.write('private response: $_credential ${request.uri}');
  await request.response.close();
}

final class _Account extends Fake
    implements QrAccountProvider, QrStreamProvider {
  @override
  final methods = const {'app': '音乐 App'};
  @override
  final hosts = const ['qr.example.invalid'];
  final reads = <String>[];
  String profileId = 'test-account';
  Future<AccountPage> Function()? readPage;
  FutureOr<Uri> Function(String) track = (id) => _qq('/$id.mp3');

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      QrChallenge(
        session: Object(),
        data: 'synthetic',
        interval: const Duration(milliseconds: 1),
      );

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: _credential);

  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => AccountProfile(profileId, '测试账号');

  @override
  Future<Uri> streamUri(
    String credential,
    String id,
    AccountOperation op,
  ) async {
    expect(credential, _credential);
    reads.add(id);
    return track(id);
  }

  @override
  Future<AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) async => await readPage?.call() ?? AccountPage([], null);
}

base class _StandardMp3Account extends _Account
    implements QrStandardMp3StreamProvider {
  final mp3Reads = <String>[];
  late FutureOr<Uri> Function(String) mp3;

  @override
  Future<Uri> standardMp3StreamUri(
    String credential,
    String id,
    AccountOperation op,
  ) async {
    expect(credential, _credential);
    op.check();
    mp3Reads.add(id);
    return mp3(id);
  }
}

final class _AlternateMp3Account extends _StandardMp3Account
    implements QrAlternateMp3StreamProvider {
  final alternateReads = <String>[];
  late FutureOr<Uri> Function(AccountOperation) alternate;

  @override
  Future<Uri> alternateMp3StreamUri(
    String credential,
    String id,
    AccountOperation op,
  ) async {
    expect(credential, _credential);
    op.check();
    alternateReads.add(id);
    return alternate(op);
  }
}

final class _LoopbackOverride extends HttpOverrides {}

final class _LocalNetwork extends Fake implements HttpClient {
  _LocalNetwork(this._port, this.urls);

  final _client = _LoopbackOverride().createHttpClient(null);
  final int _port;
  final List<Uri> urls;

  @override
  set findProxy(String Function(Uri)? value) {
    expect(value?.call(_qq('/test')), 'DIRECT');
    _client.findProxy = value;
  }

  @override
  set autoUncompress(bool value) => _client.autoUncompress = value;
  @override
  set connectionTimeout(Duration? value) => _client.connectionTimeout = value;

  @override
  Future<HttpClientRequest> getUrl(Uri uri) {
    urls.add(uri);
    return _client.getUrl(
      Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: _port,
        path: uri.path,
        query: uri.hasQuery ? uri.query : null,
      ),
    );
  }

  @override
  void close({bool force = false}) => _client.close(force: force);
}

final class _SilentOutput extends Fake implements PlaybackOutput {
  @override
  Stream<({int source, Duration time})> get clock => ticks.stream;
  @override
  Stream<({int source, bool failed})> get endings => finishes.stream;
  final ticks = StreamController<({int source, Duration time})>.broadcast(
    sync: true,
  );
  final finishes = StreamController<({int source, bool failed})>.broadcast(
    sync: true,
  );
  final paths = <String>[];
  final seeks = <Duration>[];
  int? source;
  bool playing = false;
  double volume = 100;

  @override
  Future<void> setVolume(double value) async => volume = value;

  @override
  Future<Duration?> load(
    String path,
    int source, {
    required bool Function() cancelled,
  }) async {
    expect(File(path).existsSync(), isTrue);
    paths.add(path);
    this.source = source;
    return _duration;
  }

  @override
  Future<void> resume() async => playing = true;
  @override
  Future<void> pause() async => playing = false;
  @override
  Future<void> seek(Duration time) async => seeks.add(time);

  @override
  Future<void> stop() async {
    if (source != null) expect(File(paths.last).existsSync(), isTrue);
    source = null;
    playing = false;
  }

  @override
  Future<void> dispose() async {
    await stop();
    await ticks.close();
    await finishes.close();
  }
}

final class _Library extends Fake implements Library {
  _Library(this.tracks);
  final List<LibraryTrack> tracks;

  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => tracks;
}

List<int> _box(String type, List<int> data) {
  final size = data.length + 8;
  return [
    size >> 24,
    (size >> 16) & 255,
    (size >> 8) & 255,
    size & 255,
    ...type.codeUnits,
    ...data,
  ];
}

List<int> _mp4(String track, String codec) {
  final entry = _box('stsd', [0, 0, 0, 0, 0, 0, 0, 1, ..._box(codec, [])]);
  final handler = _box('hdlr', [...List.filled(8, 0), ...track.codeUnits]);
  final info = _box('minf', _box('stbl', entry));
  return [
    ..._box('ftyp', [...'M4A '.codeUnits, 0, 0, 0, 0]),
    ..._box('moov', _box('trak', _box('mdia', [...handler, ...info]))),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory cache;
  late AccountController accounts;
  late _Account qq;
  late _Account netease;
  late PlaybackDeck deck;
  late _SilentOutput output;
  _SilentOutput? standby;
  late CloudPlayback playback;
  late HttpServer server;
  late List<Uri> urls;
  late List<String> errors;
  late Future<void> Function(HttpRequest) serve;

  Future<void> enable(AccountPlatform platform) async {
    await accounts.install(platform);
    await accounts.setEnabled(platform, true);
    await accounts.startQrLogin(platform);
    expect(accounts.state(platform).authorized, isTrue);
  }

  CloudPlayback openPlayback({bool android = false}) =>
      CloudPlayback.withDependencies(
        deck,
        accounts,
        createClient: () => _LocalNetwork(server.port, urls),
        temporaryRoot: cache,
        android: android,
      );

  AccountController createAccounts() => AccountController.withDependencies(
    qrProviders: {AccountPlatform.qq: qq, AccountPlatform.netease: netease},
    nativeCall: (method, _) async => null,
  );

  Future<void> playNetease() async {
    await playback.play(_netease, _songs, 0);
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xl-cloud-test-');
    cache = await Directory('${root.path}/cache').create();
    qq = _Account();
    netease = _Account();
    accounts = createAccounts();
    await enable(AccountPlatform.qq);
    standby = null;
    output = _SilentOutput();
    deck = PlaybackDeck(
      output,
      root: root,
      createTransitionOutput: () async => standby = _SilentOutput(),
    );
    errors = [];
    deck.errors.stream.listen(errors.add);
    urls = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    serve = (request) async {
      request.response.headers.contentType = ContentType('audio', 'mpeg');
      request.response.add(_sampleMp3);
      await request.response.close();
    };
    server.listen((request) async {
      expect(request.headers.value('cookie'), isNull);
      expect(request.headers.value('authorization'), isNull);
      expect(request.headers.value('referer'), isNull);
      expect(request.headers.value('origin'), isNull);
      await serve(request);
    });
    playback = openPlayback();
  });

  tearDown(() async {
    playback.dispose();
    deck.dispose();
    await deck.closed;
    accounts.dispose();
    await server.close(force: true);
    await root.delete(recursive: true);
  });

  test('playlist care never resolves audio for inspection or queued rows and drops revoked targets', () async {
    final store = CollectionStore(
      null,
      deck,
      _Library([]),
      historyAccount: playback.historyAccount,
    );
    addTearDown(store.dispose);
    await store.load();
    final current = CloudMusicRow(_source, _songs.first);
    final other = CloudMusicRow(_source, _songs.last);
    const missing = CloudMusicRow(
      _source,
      AccountItem('gone', 'Unavailable', 'Artist', versionUnavailable: true),
    );
    final session = PlaylistSession(store, [
      current,
      other,
      missing,
    ], playback: playback);
    await session.check();
    expect(session.report().attention.single.concern, TrackConcern.unavailable);
    expect(await session.commit({missing: other}, store.versions), isTrue);
    expect(session.ordinary().map((r) => r.key), [current.key, other.key]);
    expect(urls, isEmpty);
    await playback.play(_source, _songs, 0);
    final track = deck.current;
    expect(urls, hasLength(1));
    final request = RotationRequest(store);
    final report = session.report();
    expect((await request.collection(session, report)).order, [1]);
    final edit = await request.schedule(session, [other]);
    expect(edit, isNotNull);
    expect(deck.current, same(track));
    expect(urls, hasLength(1));
    await accounts.logout(AccountPlatform.qq);
    expect(session.active, isFalse);
    expect(await edit!.undo(), isFalse);
    expect(await session.commit({missing: current}, store.versions), isFalse);
    expect(urls, hasLength(1));
  });

  test('platform playlist starts are distinct from explicitly picking its first track', () async {
    await playback.play(_source, _songs, 0, pickedTrack: false);
    expect(deck.automaticSelection, isTrue);
    expect(deck.recommendationScene, isNull);
    await playback.play(_source, _songs, 0);
    expect(deck.automaticSelection, isFalse);
    await playback.playRows(
      [CloudMusicRow(_source, _songs.first)],
      0,
      repeatAll: true,
      pickedTrack: false,
    );
    expect(deck.mode, PlayMode.repeatAll);
    expect(deck.automaticSelection, isTrue);
  });

  test('play next inserts a cloud history entry without switching or fetching audio', () async {
    final local = LibraryTrack(
      path: (File('${root.path}/local.wav')..createSync()).path,
      title: '正播放',
      artist: '',
      album: '',
      durationMs: 0,
    );
    await deck.open([local], 0);
    await deck.seek(const Duration(seconds: 1));
    final row = CloudMusicRow(_source, _songs.first);
    await playback.playNextRow(row);

    expect(deck.current, same(local));
    expect(deck.position.value, const Duration(seconds: 1));
    expect(deck.tracks.map((track) => track.title), [local.title, row.title]);
    expect(qq.reads, isEmpty);
    expect(urls, isEmpty);
    await deck.step(1);
    expect(qq.reads, [row.item.id]);
    expect(deck.current?.title, row.title);
  });

  test(
    'logging out removes pending cloud inserts and keeps local next songs',
    () async {
      LibraryTrack local(String title) => LibraryTrack(
        path: (File('${root.path}/$title.wav')..createSync()).path,
        title: title,
        artist: '',
        album: '',
        durationMs: 0,
      );
      final current = local('当前歌曲');
      final next = local('本地下一首');
      await deck.open([current], 0);
      await playback.playNextRow(CloudMusicRow(_source, _songs.first));
      await deck.playNext(next);
      await accounts.logout(AccountPlatform.qq);
      expect(deck.tracks, [current, next]);
      expect(deck.current, same(current));
      await deck.step(1);
      expect(deck.current, same(next));
      expect(qq.reads, isEmpty);
      expect(urls, isEmpty);
    },
  );

  test('an invalid QQ grant is renewed once for the same song', () async {
    final grant = _qq('/renewed-uri.mp3');
    qq.track = (_) {
      if (qq.reads.length == 1) throw qrStreamInvalidResponse;
      return grant;
    };
    await playback.play(_source, _songs, 0);
    expect(qq.reads, [_songs.first.id, _songs.first.id]);
    expect(urls, [grant]);
    expect(deck.playing, isTrue);
    final log = utf8.decode(await diagnosticLog.snapshot());
    expect(log, contains('streamGrantRetry source=qq result=invalidGrant'));
    expect(
      log,
      matches(
        RegExp(r'streamHttpResponse source=qq operation=[0-9]+ status=200'),
      ),
    );
    expect(log, isNot(contains(_token)));
    expect(log, isNot(contains(_credential)));
  });

  test(
    'a persistently invalid grant ends with a platform-specific error',
    () async {
      qq.track = (_) => throw qrStreamInvalidResponse;
      await playback.play(_source, _songs, 0);
      await Future<void>.delayed(Duration.zero);
      expect(qq.reads, [_songs.first.id, _songs.first.id]);
      expect(urls, isEmpty);
      expect(errors.single, 'QQ 音乐返回的播放地址信息无法识别，请重试');
    },
  );

  test('NetEase can renew an invalid grant using standard MP3 within the same account', () async {
    accounts.dispose();
    final grant = Uri.https(
      _neteaseHost,
      '/20261218090102/0123456789abcdef0123456789abcdef'
      '/jdymusic/obj/test/12/abcdef0123456789abcdef0123456789.mp3',
      {'signature': _token},
    );
    final provider = _StandardMp3Account();
    provider.track = (_) => throw qrStreamInvalidResponse;
    provider.mp3 = (_) => grant;
    netease = provider;
    accounts = createAccounts();
    playback.dispose();
    playback = openPlayback();
    await enable(AccountPlatform.netease);
    await playNetease();
    expect(provider.reads, [_songs.first.id]);
    expect(provider.mp3Reads, [_songs.first.id]);
    expect(urls, [grant]);
    expect(deck.playing, isTrue);
  });

  test(
    'smart transition keeps both authorized files only during the handoff',
    () async {
      await enable(AccountPlatform.netease);
      netease.track = (id) => Uri.https(_neteaseHost, '/$id.mp3');
      deck.smartTransition = true;
      final rows = [
        CloudMusicRow(_source, _songs.first),
        CloudMusicRow(_netease, _songs.last),
      ];
      await playback.playRows(rows, 0);
      expect(netease.reads, isEmpty);
      final source = output.source!;
      output.ticks.add((source: source, time: const Duration(seconds: 8)));
      await until(() => cache.listSync().length == 2);
      await until(() => standby?.playing == true);
      final incoming = standby!;
      output.ticks.add((source: source, time: const Duration(seconds: 9)));
      incoming.ticks.add((
        source: incoming.source!,
        time: const Duration(seconds: 1),
      ));
      await until(() => output.volume < 100 && incoming.volume > 0);
      expect(deck.index, 0);
      expect(playback.matchesRow(rows.first, deck.current), isTrue);
      expect(output.playing && incoming.playing, isTrue);
      expect(File(output.paths.single).existsSync(), isTrue);
      expect(File(incoming.paths.single).existsSync(), isTrue);
      output.finishes.add((source: source, failed: false));
      await until(() => deck.index == 1 && cache.listSync().length == 1);
      expect(output.playing, isFalse);
      expect(incoming.volume, deck.volume);
      expect(
        playback.isCurrentCloudTrack(deck.current! as TransientTrack),
        isTrue,
      );
      expect(deck.position.value, const Duration(seconds: 1));
      expect(File(output.paths.single).existsSync(), isFalse);
      expect(File(incoming.paths.single).existsSync(), isTrue);
      expect(qq.reads, [_songs.first.id]);
      expect(netease.reads, [_songs.last.id]);
      expect(urls, hasLength(2));
      await accounts.logout(AccountPlatform.netease);
      await until(() => !deck.playing && cache.listSync().isEmpty);
      expect(deck.tracks.single.title, rows.first.title);
      expect(errors, isEmpty);
    },
  );

  test(
    'mixed favorites loop through sources and history follows the account',
    () async {
      await enable(AccountPlatform.netease);
      netease.track = (id) => Uri.https(_neteaseHost, '/$id.mp3');
      final local = File('${root.path}/mixed-local.wav')..createSync();
      final track = LibraryTrack(
        path: local.path,
        title: '本地曲目',
        artist: '',
        album: '',
        durationMs: 10000,
      );
      final store = CollectionStore(
        root,
        deck,
        _Library([track]),
        historyAccount: playback.historyAccount,
      );
      addTearDown(store.dispose);
      await store.load();
      final rows = [
        LocalMusicRow(track),
        CloudMusicRow(_source, _songs.first),
        CloudMusicRow(_netease, _songs.last),
      ];
      await playback.playRows(rows, 0, repeatAll: true);
      expect(deck.mode, PlayMode.repeatAll);
      expect(deck.current, track);

      Future<void> end(int next) async {
        output.finishes.add((source: output.source!, failed: false));
        await until(() => deck.index == next && deck.playing);
      }

      await end(1);
      expect(qq.reads, [_songs.first.id]);
      for (var n = 1; n <= 3; n++) {
        output.ticks.add((
          source: output.source!,
          time: Duration(milliseconds: n * 100),
        ));
      }
      await store.createPlaylist('flush');
      expect(store.historyRows.single.key, rows[1].key);
      await end(2);
      expect(netease.reads, [_songs.last.id]);
      await end(0);
      expect(deck.current, track);

      await accounts.logout(AccountPlatform.qq);
      await until(() => deck.tracks.length == 2);
      expect(deck.current, track);
      expect(deck.playing, isTrue);
      expect(deck.tracks.last.title, _songs.last.name);
      expect(store.historyRows, isEmpty);
    },
  );

  test(
    'inserts a search result without invalidating the existing cloud queue',
    () async {
      await playback.play(_source, _songs, 0);
      final original = deck.tracks.toList();
      const result = AccountItem(
        '23403',
        '搜到的歌曲',
        '歌手',
        album: '录音室专辑',
        durationMs: 185000,
      );
      await playback.insertAndPlay(
        const CloudMusicRow(_source, result),
        limit: 3,
      );
      expect(deck.tracks, [original[0], deck.current!, original[1]]);
      expect(deck.index, 1);
      expect(deck.current?.title, result.name);
      expect(deck.current?.album, result.album);
      expect(deck.current?.durationMs, result.durationMs);
      expect(deck.playing, isTrue);
      await playback.insertAndPlay(
        const CloudMusicRow(_source, result),
        limit: 3,
      );
      expect(deck.tracks.length, 3);
      await deck.step(1);
      expect(deck.current, same(original[1]));
      expect(qq.reads, ['23401', result.id, '23402']);
      await accounts.logout(AccountPlatform.qq);
      await until(() => deck.tracks.isEmpty);
    },
  );

  test('opens on demand, pauses and seeks through Deck, then releases on selection and exit', () async {
    expect(playback.canPlay(_source), isTrue);
    expect(playback.canPlay(_netease), isFalse);
    expect(
      playback.canPlay((platform: AccountPlatform.apple, web: false)),
      isFalse,
    );

    await playback.play(_source, _songs, 0);
    final first = File(output.paths.single);
    expect(first.existsSync(), isTrue);
    if (!Platform.isWindows) {
      expect((await first.parent.stat()).mode & 0x1ff, 0x1c0);
    }
    expect(
      deck.tracks.map((track) => track.title),
      _songs.map((item) => item.name),
    );
    expect(
      deck.tracks.map((track) => track.path),
      everyElement(startsWith('cloud-track:')),
    );
    expect(qq.reads, ['23401']);
    expect(deck.playing, isTrue);
    expect(deck.duration, _duration);

    output.ticks.add((
      source: output.source!,
      time: const Duration(seconds: 1),
    ));
    expect(deck.position.value, const Duration(seconds: 1));
    await deck.toggle();
    expect(output.playing, isFalse);
    await deck.seek(const Duration(seconds: 4));
    expect(output.seeks.last, const Duration(seconds: 4));
    await deck.toggle();
    expect(output.playing, isTrue);
    expect(qq.reads, ['23401']);

    await deck.step(1);
    expect(qq.reads, ['23401', '23402']);
    expect(first.existsSync(), isFalse);
    expect(deck.current?.title, _songs.last.name);
    output.finishes.add((source: output.source!, failed: false));
    await deck.savePlaybackState();
    expect(cache.listSync(), isEmpty);
    await deck.toggle();
    await deck.prepareForExit();
    expect(deck.current, isNull);
    expect(output.playing, isFalse);
    expect(cache.listSync(), isEmpty);
    expect(errors, isEmpty);
  });

  test(
    'a denied first row stays selected and never probes the rest of the queue',
    () async {
      qq.track = (_) =>
          throw const AccountException(AccountErrorCode.forbidden, _token);
      final denied = deck.errors.stream.first;
      await playback.play(_source, _songs, 0);
      expect(deck.current?.title, _songs.first.name);
      expect(deck.playing, isFalse);
      expect(qq.reads, ['23401']);
      expect(await denied, '音乐平台拒绝了播放授权请求');
      expect(urls, isEmpty);
      expect(cache.listSync(), isEmpty);
    },
  );

  for (final (source, host, status) in [
    (_source, _host, 401),
    (_netease, 'm801.music.126.net', 403),
  ]) {
    test(
      '${source.platform.name} refreshes a CDN $status for the selected song',
      () async {
        final isQq = source == _source;
        if (!isQq) await enable(source.platform);
        final account = isQq ? qq : netease;
        final grants = [
          Uri.https(host, '/first.mp3', {'key': _token}),
          Uri.https(host, '/first.mp3', {'key': '$_token-refreshed'}),
        ];
        account.track = (_) => grants[account.reads.length - 1];
        final serveAudio = serve;
        final ranges = <String?>[];
        serve = (request) async {
          ranges.add(request.headers.value(HttpHeaders.rangeHeader));
          if (request.uri.query == grants.first.query) {
            return _deny(request, status);
          }
          await serveAudio(request);
        };

        await playback.play(source, _songs, 0);

        expect(account.reads, [_songs.first.id, _songs.first.id]);
        expect((isQq ? netease : qq).reads, isEmpty);
        expect(urls, grants);
        expect(ranges, [null, isQq ? null : 'bytes=0-']);
        expect(output.paths, hasLength(1));
        expect(deck.playing, isTrue);
        expect(errors, isEmpty);
      },
    );
  }

  group('NetEase standard MP3 recovery', () {
    late _StandardMp3Account provider;
    final original = _signedNetease();
    final refreshed = original.replace(
      path: original.path
          .replaceFirst('/jdyyaac/', '/jdymusic/')
          .replaceFirst('.m4a', '.mp3'),
      query: 'signature=synthetic-mp3',
    );

    setUp(() async {
      playback.dispose();
      accounts.dispose();
      netease = provider = _StandardMp3Account();
      provider.track = (_) => original;
      provider.mp3 = (_) => refreshed;
      accounts = createAccounts();
      playback = openPlayback();
      await enable(AccountPlatform.netease);
    });

    test(
      'a manual retry with a full grant restores recommendation eligibility',
      () async {
        final row = CloudMusicRow(_netease, _songs.first);
        provider.track = (_) => throw qrStreamNotAuthorized;
        await playNetease();
        expect(playback.recentlyDenied(row), isTrue);
        expect(playback.canQueue(row), isTrue);
        final store = CollectionStore(
          null,
          deck,
          _Library([]),
          historyAccount: playback.historyAccount,
        );
        addTearDown(store.dispose);
        await store.load();
        final session = PlaylistSession(store, [row], playback: playback);
        expect(session.report().attention.single.concern, TrackConcern.denied);
        expect(session.report().playable, isEmpty);

        provider.track = (_) => original;
        await playNetease();
        expect(output.paths, hasLength(1));
        expect(playback.recentlyDenied(row), isFalse);
        expect(session.report().attention, isEmpty);
        expect(session.report().playable, [row]);
      },
    );

    for (final (status, alternate) in [
      (401, false),
      (403, false),
      (403, true),
    ]) {
      test(
        'uses one MP3 refresh after $status with alternate CDN $alternate',
        () async {
          final recovery = refreshed.replace(host: _alternateNeteaseHost);
          final ranges = <String?>[];
          serve = (request) {
            ranges.add(request.headers.value(HttpHeaders.rangeHeader));
            if (urls.last == original) return _deny(request, status);
            if (urls.last == _cdnGroupsUri) {
              return _serveCdnGroups(request, _cdnGroups);
            }
            if (alternate && urls.last == refreshed) return _deny(request, 403);
            return _serveFullRange(request, _sampleMp3);
          };

          await playNetease();

          expect(provider.reads, [_songs.first.id]);
          expect(provider.mp3Reads, [_songs.first.id]);
          expect(qq.reads, isEmpty);
          expect(urls, [
            original,
            refreshed,
            if (alternate) ...[_cdnGroupsUri, recovery],
          ]);
          expect(ranges, [
            null,
            'bytes=0-',
            if (alternate) ...[null, 'bytes=0-'],
          ]);
          expect(await File(output.paths.single).readAsBytes(), _sampleMp3);
          expect(deck.playing, isTrue);
          expect(errors, isEmpty);
        },
      );
    }

    test(
      'keeps ordinary refresh for an initially authorized MP3 grant',
      () async {
        provider.track = (_) => refreshed;
        serve = (request) => urls.length == 1
            ? _deny(request, 403)
            : _serveFullRange(request, _sampleMp3);

        await playNetease();

        expect(provider.reads, [_songs.first.id, _songs.first.id]);
        expect(provider.mp3Reads, isEmpty);
        expect(urls, [refreshed, refreshed]);
        expect(deck.playing, isTrue);
        expect(errors, isEmpty);
      },
    );

    test('rejects an incomplete range from the refreshed MP3 grant', () async {
      serve = (request) => urls.last == original
          ? _deny(request, 403)
          : _serveRawAudio(request, 206, [
              'Content-Type: audio/mpeg',
              'Content-Length: ${_sampleMp3.length}',
              'Content-Range: bytes 0-${_sampleMp3.length - 1}/${_sampleMp3.length + 1}',
            ], _sampleMp3);

      await playNetease();

      expect(provider.reads, [_songs.first.id]);
      expect(provider.mp3Reads, [_songs.first.id]);
      expect(urls, [original, refreshed]);
      expect(errors, ['音乐平台返回的音频无法安全播放']);
      expect(output.paths, isEmpty);
      expect(cache.listSync(), isEmpty);
    });

    for (final (reason, error) in [
      ('incomplete authorization', qrStreamNotAuthorized),
      ('missing address', qrStreamAddressMissing),
      ('malformed grant', qrStreamInvalidResponse),
      ('unsafe media', qrStreamUnsafeMedia),
      (
        'expired session',
        const AccountException(AccountErrorCode.unauthorized, _credential),
      ),
    ]) {
      test('stops on $reason from the MP3 grant lookup', () async {
        provider.mp3 = (_) => throw error;
        serve = (request) => _deny(request, 403);

        await playNetease();
        await deck.savePlaybackState();

        final expired = error.code == AccountErrorCode.unauthorized;
        final row = CloudMusicRow(_netease, _songs.first);
        expect(playback.recentlyDenied(row), error == qrStreamNotAuthorized);
        expect(
          playback.recentlyDenied(CloudMusicRow(_netease, _songs.last)),
          isFalse,
        );
        expect(
          playback.recentlyDenied(CloudMusicRow(_source, _songs.first)),
          isFalse,
        );
        expect(provider.reads, [_songs.first.id]);
        expect(provider.mp3Reads, [_songs.first.id]);
        expect(urls, [original]);
        expect(errors, [
          if (!expired)
            switch (error) {
              qrStreamInvalidResponse => '网易云音乐返回的播放地址信息无法识别，请重试',
              qrStreamNotAuthorized => '网易云音乐暂未提供完整版，可能仅限试听或当前账号无播放权限',
              _ => error.message,
            },
        ]);
        expect(accounts.state(AccountPlatform.netease).authorized, !expired);
        if (expired) expect(deck.tracks, isEmpty);
        expect(output.paths, isEmpty);
      });
    }

    for (final logout in [false, true]) {
      test(
        'drops a late MP3 grant after ${logout ? 'logout' : 'track change'}',
        () async {
          final started = Completer<void>();
          final pending = Completer<Uri>();
          final nextGrant = Uri.https(_neteaseHost, '/next.mp3');
          provider.track = (id) => id == _songs.first.id ? original : nextGrant;
          provider.mp3 = (_) {
            started.complete();
            return pending.future;
          };
          final serveAudio = serve;
          serve = (request) =>
              urls.last == original ? _deny(request, 403) : serveAudio(request);

          final playing = playback.play(_netease, _songs, 0);
          await started.future.timeout(const Duration(seconds: 2));
          final change = logout
              ? accounts.logout(AccountPlatform.netease)
              : deck.step(1);
          try {
            await playing.timeout(const Duration(seconds: 2));
          } finally {
            pending.complete(refreshed);
          }
          await change;
          await deck.savePlaybackState();

          expect(provider.reads, [
            _songs.first.id,
            if (!logout) _songs.last.id,
          ]);
          expect(provider.mp3Reads, [_songs.first.id]);
          expect(urls, [original, if (!logout) nextGrant]);
          expect(output.paths, hasLength(logout ? 0 : 1));
          expect(deck.current?.title, logout ? isNull : _songs.last.name);
          expect(errors, isEmpty);
        },
      );
    }
  });

  group('NetEase official MP3 recovery', () {
    const signedHost = 'm704.music.126.net';
    const otherSignedHost = 'm804.music.126.net';
    const original403 = '网易云音乐已授权，音频服务器拒绝了请求（HTTP 403），请重试';
    final digest = md5.convert(_sampleMp3).toString();
    final original = _signedNetease(signedHost);
    final refreshed = Uri.parse(
      'https://$otherSignedHost/20261218090203/0123456789abcdef0123456789abcdef'
      '/jdymusic/obj/test/12/$digest.mp3?$_signedQuery',
    );
    final official = Uri.parse(
      'https://m801.music.126.net/20261218090304/abcdef0123456789abcdef0123456789'
      '/ymusic/obj/test/12/$digest.mp3?source=outer&$_signedQuery',
    );
    late _AlternateMp3Account provider;

    setUp(() async {
      playback.dispose();
      accounts.dispose();
      netease = provider = _AlternateMp3Account();
      provider.track = (_) => original;
      provider.mp3 = (_) => refreshed;
      provider.alternate = (_) => official;
      accounts = createAccounts();
      playback = openPlayback();
      await enable(AccountPlatform.netease);
      serve = (request) => _deny(request, 403);
    });

    for (final grouped in [true, false]) {
      test(
        'Android m804 recovery requires a unique official group: $grouped',
        () async {
          playback.dispose();
          playback = openPlayback(android: true);
          final alternate = official.replace(host: _neteaseHost);
          serve = (request) {
            if (urls.last == _cdnGroupsUri) {
              return _serveCdnGroups(
                request,
                !grouped
                    ? {
                        'code': 200,
                        'data': [
                          [signedHost, otherSignedHost],
                        ],
                      }
                    : _cdnGroups,
              );
            }
            if (urls.last == alternate) {
              expect(
                request.headers.value(HttpHeaders.rangeHeader),
                'bytes=0-',
              );
              return _serveFullRange(request, _sampleMp3);
            }
            return _deny(request, 403);
          };
          await playNetease();
          expect(urls, [
            original,
            refreshed,
            official,
            _cdnGroupsUri,
            if (grouped) alternate,
          ]);
          expect(provider.alternateReads, [_songs.first.id]);
          expect(deck.playing, grouped);
          expect(errors, grouped ? isEmpty : [original403]);
        },
      );
    }

    test(
      'Android stops at an entitlement refusal even on paired hosts',
      () async {
        playback.dispose();
        playback = openPlayback(android: true);
        provider.alternate = (_) => throw qrStreamNotAuthorized;
        await playNetease();
        expect(urls, [original, refreshed]);
        expect(output.paths, isEmpty);
      },
    );

    test(
      'Android never guesses a mirror for an unlisted official host',
      () async {
        playback.dispose();
        playback = openPlayback(android: true);
        final other = official.replace(host: signedHost);
        provider.alternate = (_) => other;
        await playNetease();
        expect(urls, [original, refreshed, other]);
        expect(errors, [original403]);
      },
    );

    test('Android rejects a mirror payload with a different digest', () async {
      playback.dispose();
      playback = openPlayback(android: true);
      final alternate = official.replace(host: _neteaseHost);
      serve = (request) {
        if (urls.last == _cdnGroupsUri) {
          return _serveCdnGroups(request, _cdnGroups);
        }
        if (urls.last == alternate) {
          return _serveFullRange(request, [..._sampleMp3.take(419), 1]);
        }
        return _deny(request, 403);
      };
      await playNetease();
      expect(urls.last, alternate);
      expect(output.paths, isEmpty);
      expect(errors, [original403]);
    });

    for (final initial in [original, refreshed]) {
      test(
        'uses one official MP3 after two CDN 403s for ${initial.pathSegments.last.split('.').last}',
        () async {
          provider.track = (_) => initial;
          final ranges = <String?>[];
          serve = (request) {
            ranges.add(request.headers.value(HttpHeaders.rangeHeader));
            if (urls.last != official) return _deny(request, 403);
            expect(request.uri.path, official.path);
            expect(request.uri.query, official.query);
            return _serveFullRange(request, _sampleMp3);
          };

          await playNetease();

          expect(provider.reads, [_songs.first.id]);
          expect(provider.mp3Reads, [_songs.first.id]);
          expect(provider.alternateReads, [_songs.first.id]);
          expect(qq.reads, isEmpty);
          expect(urls, [initial, refreshed, official]);
          expect(ranges, [null, 'bytes=0-', 'bytes=0-']);
          expect(await File(output.paths.single).readAsBytes(), _sampleMp3);
          expect(deck.playing, isTrue);
          expect(errors, isEmpty);
        },
      );
    }

    for (final (firstStatus, refreshedStatus) in [
      (401, 403),
      (403, 401),
      (403, 404),
    ]) {
      test(
        'skips the official route after CDN $firstStatus then $refreshedStatus',
        () async {
          serve = (request) => _deny(
            request,
            urls.last == original ? firstStatus : refreshedStatus,
          );

          await playNetease();

          expect(provider.alternateReads, isEmpty);
          expect(urls, [original, refreshed]);
          expect(output.paths, isEmpty);
        },
      );
    }

    test('keeps the ordinary refresh for other NetEase CDN roots', () async {
      final other = refreshed.replace(host: 'm11.music.126.net');
      provider.mp3 = (_) => other;

      await playNetease();

      expect(urls, [original, other]);
      expect(provider.alternateReads, isEmpty);
      expect(output.paths, isEmpty);
    });

    for (final (reason, error) in [
      ('trial or denied permissions', qrStreamNotAuthorized),
      ('DRM', qrStreamUnsafeMedia),
      ('missing standard grant', qrStreamAddressMissing),
    ]) {
      test('stops before official lookup for $reason', () async {
        provider.mp3 = (_) => throw error;

        await playNetease();

        expect(urls, [original]);
        expect(provider.alternateReads, isEmpty);
        expect(errors, [
          error == qrStreamNotAuthorized
              ? '网易云音乐暂未提供完整版，可能仅限试听或当前账号无播放权限'
              : error.message,
        ]);
        expect(output.paths, isEmpty);
      });
    }

    for (final (reason, returned) in [
      ('the denied standard MP3 URL', refreshed),
      ('an untrusted CDN', official.replace(host: 'media.example.test')),
      ('an HTTP URL', official.replace(scheme: 'http')),
      (
        'a different track digest',
        official.replace(path: official.path.replaceFirst(digest, 'f' * 32)),
      ),
    ]) {
      test('skips downloading $reason and keeps the CDN 403', () async {
        provider.alternate = (_) => returned;

        await playNetease();

        expect(provider.alternateReads, [_songs.first.id]);
        expect(urls, [original, refreshed]);
        expect(errors, [original403]);
        expect(output.paths, isEmpty);
      });
    }

    for (final (reason, error, message) in [
      (
        'a platform 404',
        const AccountException(AccountErrorCode.notFound, '404'),
        original403,
      ),
      ('an unusable external address', qrStreamAddressMissing, original403),
      (
        'DRM during authorization revalidation',
        qrStreamUnsafeMedia,
        qrStreamUnsafeMedia.message,
      ),
      (
        'lost playback authorization',
        qrStreamNotAuthorized,
        '网易云音乐暂未提供完整版，可能仅限试听或当前账号无播放权限',
      ),
      (
        'a platform permission rejection',
        const AccountException(AccountErrorCode.forbidden, _credential),
        '音乐平台拒绝了播放授权请求',
      ),
      (
        'an expired session',
        const AccountException(AccountErrorCode.unauthorized, _credential),
        null,
      ),
    ]) {
      test('classifies $reason from official lookup', () async {
        provider.alternate = (_) => throw error;

        await playNetease();
        await deck.savePlaybackState();

        expect(provider.alternateReads, [_songs.first.id]);
        expect(urls, [original, refreshed]);
        expect(errors, [?message]);
        expect(
          accounts.state(AccountPlatform.netease).authorized,
          message != null,
        );
        if (message == null) expect(deck.tracks, isEmpty);
        expect(output.paths, isEmpty);
      });
    }

    for (final (reason, reply)
        in <(String, Future<void> Function(HttpRequest))>[
          ('404', (request) => _deny(request, 404)),
          ('another 403', (request) => _deny(request, 403)),
          (
            'a digest mismatch',
            (request) => _serveFullRange(request, [..._sampleMp3.take(419), 1]),
          ),
          (
            'an oversized body',
            (request) => _serveRawAudio(request, 200, [
              'Content-Type: audio/mpeg',
              'Content-Length: ${96 * 1024 * 1024 + 1}',
            ], []),
          ),
          (
            'a partial response',
            (request) => _serveRawAudio(request, 206, [
              'Content-Type: audio/mpeg',
              'Content-Length: 420',
              'Content-Range: bytes 0-419/421',
            ], _sampleMp3),
          ),
          (
            'a redirect',
            (request) async {
              request.response.statusCode = 302;
              request.response.headers.set(
                HttpHeaders.locationHeader,
                '$refreshed',
              );
              await request.response.close();
            },
          ),
        ]) {
      test(
        'keeps the CDN 403 and cleans up after $reason from official CDN',
        () async {
          serve = (request) =>
              urls.last == official ? reply(request) : _deny(request, 403);

          await playNetease();

          expect(urls, [original, refreshed, official]);
          expect(provider.alternateReads, [_songs.first.id]);
          expect(errors, [original403]);
          expect(output.paths, isEmpty);
          expect(cache.listSync(), isEmpty);
        },
      );
    }

    test('the user can retry after the final CDN 403', () async {
      serve = (request) =>
          urls.last == official && provider.alternateReads.length == 2
          ? _serveFullRange(request, _sampleMp3)
          : _deny(request, 403);

      await playNetease();
      expect(errors, [original403]);
      expect(deck.current?.title, _songs.first.name);
      expect(deck.playing, isFalse);

      await deck.toggle();

      expect(urls, [
        original,
        refreshed,
        official,
        original,
        refreshed,
        official,
      ]);
      expect(provider.alternateReads, List.filled(2, _songs.first.id));
      expect(deck.playing, isTrue);
    });

    for (final logout in [false, true]) {
      test(
        'cancels the official lookup on ${logout ? 'logout' : 'track change'}',
        () async {
          final started = Completer<void>();
          final stopped = Completer<void>();
          final lateUri = Completer<Uri>();
          final next = _signedNetease(otherSignedHost);
          provider.track = (id) => id == _songs.last.id ? next : original;
          provider.alternate = (op) {
            op.onCancel(stopped.complete);
            started.complete();
            return lateUri.future;
          };
          serve = (request) async {
            if (urls.last != next) return _deny(request, 403);
            request.response.headers.contentType = ContentType('audio', 'mpeg');
            request.response.add(_sampleMp3);
            await request.response.close();
          };

          final playing = playNetease();
          await started.future.timeout(const Duration(seconds: 2));
          final changed = logout
              ? accounts.logout(AccountPlatform.netease)
              : deck.step(1);
          try {
            await stopped.future.timeout(const Duration(seconds: 2));
            await changed.timeout(const Duration(seconds: 2));
          } finally {
            lateUri.complete(official);
          }
          await playing;
          await deck.savePlaybackState();

          expect(urls, [original, refreshed, if (!logout) next]);
          expect(provider.alternateReads, [_songs.first.id]);
          expect(output.paths, hasLength(logout ? 0 : 1));
          expect(deck.current?.title, logout ? isNull : _songs.last.name);
          expect(errors, isEmpty);
        },
      );
    }
  });

  test(
    'NetEase retries the same refreshed grant with one complete range',
    () async {
      await enable(AccountPlatform.netease);
      final grant = _signedNetease();
      final audio = _mp4('soun', 'mp4a');
      netease.track = (_) => grant;
      final ranges = <String?>[];
      serve = (request) {
        ranges.add(request.headers.value(HttpHeaders.rangeHeader));
        return ranges.length == 1
            ? _deny(request, 403)
            : _serveFullRange(request, audio);
      };

      await playNetease();

      expect(netease.reads, [_songs.first.id, _songs.first.id]);
      expect(urls, [grant, grant]);
      expect(ranges, [null, 'bytes=0-']);
      expect(await File(output.paths.single).readAsBytes(), audio);
      expect(deck.playing, isTrue);
      expect(errors, isEmpty);
    },
  );

  test('NetEase rejects an unsolicited 206 on the initial GET', () async {
    await enable(AccountPlatform.netease);
    final grant = _signedNetease();
    netease.track = (_) => grant;
    serve = (request) => _serveFullRange(request, _sampleMp3);

    await playNetease();

    expect(netease.reads, [_songs.first.id]);
    expect(urls, [grant]);
    expect(errors, ['音乐平台暂时无法提供音频，请重试']);
    expect(output.paths, isEmpty);
    expect(cache.listSync(), isEmpty);
  });

  group('NetEase range response validation', () {
    const range = 'Content-Range: bytes 0-419/420';
    const length = 'Content-Length: 420';
    for (final (name, status, headers, body) in [
      (
        'partial range',
        206,
        ['Content-Range: bytes 0-419/500', length],
        _sampleMp3,
      ),
      (
        'nonzero start',
        206,
        ['Content-Range: bytes 1-420/421', length],
        _sampleMp3,
      ),
      (
        'unknown total',
        206,
        ['Content-Range: bytes 0-419/*', length],
        _sampleMp3,
      ),
      ('missing range', 206, [length], _sampleMp3),
      ('multiple ranges', 206, [range, range, length], _sampleMp3),
      (
        'comma-separated ranges',
        206,
        ['$range, bytes 0-419/420', length],
        _sampleMp3,
      ),
      ('missing content length', 206, [range], _sampleMp3),
      ('multiple content lengths', 206, [range, length, length], _sampleMp3),
      (
        'multiple content types',
        206,
        [range, length, 'Content-Type: multipart/byteranges; boundary=test'],
        _sampleMp3,
      ),
      (
        'inconsistent content length',
        206,
        [range, 'Content-Length: 419'],
        _sampleMp3.take(419).toList(),
      ),
      (
        'truncated content',
        206,
        [range, length],
        _sampleMp3.take(419).toList(),
      ),
      ('range on a 200', 200, [range, length], _sampleMp3),
    ]) {
      test('rejects $name', () async {
        await enable(AccountPlatform.netease);
        final grant = _signedNetease();
        netease.track = (_) => grant;
        serve = (request) => urls.length == 1
            ? _deny(request, 403)
            : _serveRawAudio(request, status, [
                'Content-Type: audio/mpeg',
                ...headers,
              ], body);

        await playNetease();

        expect(netease.reads, [_songs.first.id, _songs.first.id]);
        expect(urls, [grant, grant]);
        expect(errors, hasLength(1));
        expect(errors.single, isNot(contains(_token)));
        expect(output.paths, isEmpty);
        expect(cache.listSync(), isEmpty);
      });
    }

    test('a complete range must still pass the media format check', () async {
      await enable(AccountPlatform.netease);
      final grant = _signedNetease();
      netease.track = (_) => grant;
      serve = (request) => urls.length == 1
          ? _deny(request, 403)
          : _serveFullRange(request, _mp4('soun', 'enca'));

      await playNetease();

      expect(urls, [grant, grant]);
      expect(errors, ['音乐平台返回的音频无法安全播放']);
      expect(output.paths, isEmpty);
      expect(cache.listSync(), isEmpty);
    });
  });

  group('NetEase same-group CDN recovery', () {
    for (final (host, alternate) in [
      (_neteaseHost, _alternateNeteaseHost),
      (_alternateNeteaseHost, _neteaseHost),
    ]) {
      test(
        'keeps the refreshed path and query when switching from $host',
        () async {
          await enable(AccountPlatform.netease);
          final first = Uri.https(host, '/first.mp3');
          final refreshed = _signedNetease(host);
          final recovery = _signedNetease(alternate);
          final audio = _mp4('soun', 'mp4a');
          netease.track = (_) => netease.reads.length == 1 ? first : refreshed;
          final ranges = <String?>[];
          serve = (request) {
            final target = urls.last;
            expect(request.method, 'GET');
            ranges.add(request.headers.value(HttpHeaders.rangeHeader));
            if (target == _cdnGroupsUri) {
              expect(request.uri.toString(), '/api/cdns');
              expect(
                request.headers.value(HttpHeaders.acceptEncodingHeader),
                'identity',
              );
              return _serveCdnGroups(request, _cdnGroups);
            }
            if (target == recovery) {
              expect(request.uri.toString(), '$_signedPath?$_signedQuery');
              return _serveFullRange(request, audio);
            }
            return _deny(request, 403);
          };

          await playNetease();

          expect(urls, [first, refreshed, _cdnGroupsUri, recovery]);
          expect(ranges, [null, 'bytes=0-', null, 'bytes=0-']);
          expect(netease.reads, [_songs.first.id, _songs.first.id]);
          expect(qq.reads, isEmpty);
          expect(await File(output.paths.single).readAsBytes(), audio);
          expect(deck.playing, isTrue);
          expect(errors, isEmpty);
        },
      );
    }

    for (final (name, body) in [
      ('non-success code', {..._cdnGroups, 'code': 403}),
      (
        'separate groups',
        {
          'code': 200,
          'data': [
            [_neteaseHost],
            [_alternateNeteaseHost],
          ],
        },
      ),
      (
        'ambiguous membership',
        {
          'code': 200,
          'data': [
            [_neteaseHost, _alternateNeteaseHost],
            [_neteaseHost],
          ],
        },
      ),
      (
        'invalid members',
        {
          'code': 200,
          'data': [
            [_neteaseHost, _alternateNeteaseHost, 4],
          ],
        },
      ),
      ('oversize list', {..._cdnGroups, 'padding': 'x' * (32 * 1024)}),
    ]) {
      test('keeps the original 403 with $name', () async {
        await enable(AccountPlatform.netease);
        final grant = _signedNetease();
        netease.track = (_) => grant;
        serve = (request) => urls.last == _cdnGroupsUri
            ? _serveCdnGroups(request, body)
            : _deny(request, 403);

        await playNetease();

        expect(urls, [grant, grant, _cdnGroupsUri]);
        expect(errors, [_neteaseForbidden]);
        expect(output.paths, isEmpty);
      });
    }

    for (final (name, location) in [
      ('same-host', '/other'),
      ('cross-host', 'https://$_neteaseHost$_signedPath?$_signedQuery'),
    ]) {
      test('refuses $name redirection from the alternate CDN', () async {
        await enable(AccountPlatform.netease);
        final grant = _signedNetease();
        final alternate = _signedNetease(_alternateNeteaseHost);
        netease.track = (_) => grant;
        serve = (request) async {
          if (urls.last == _cdnGroupsUri) {
            return _serveCdnGroups(request, _cdnGroups);
          }
          if (urls.last != alternate) return _deny(request, 403);
          request.response.statusCode = 302;
          request.response.headers.set(HttpHeaders.locationHeader, location);
          await request.response.close();
        };

        await playNetease();

        expect(urls, [grant, grant, _cdnGroupsUri, alternate]);
        expect(errors, ['音乐平台返回的音频无法安全播放']);
        expect(output.paths, isEmpty);
      });
    }

    test('does not follow a redirect from the public CDN list', () async {
      await enable(AccountPlatform.netease);
      final grant = _signedNetease();
      netease.track = (_) => grant;
      serve = (request) async {
        if (urls.last != _cdnGroupsUri) return _deny(request, 403);
        request.response.statusCode = 302;
        request.response.headers.set(HttpHeaders.locationHeader, '/other');
        await request.response.close();
      };

      await playNetease();

      expect(urls, [grant, grant, _cdnGroupsUri]);
      expect(errors, [_neteaseForbidden]);
      expect(output.paths, isEmpty);
    });

    test('a redirect target cannot trigger a host swap', () async {
      await enable(AccountPlatform.netease);
      final grant = _signedNetease();
      final redirected = grant.resolve('/blocked');
      netease.track = (_) => grant;
      serve = (request) async {
        if (urls.length != 2) return _deny(request, 403);
        request.response.statusCode = 302;
        request.response.headers.set(HttpHeaders.locationHeader, '/blocked');
        await request.response.close();
      };

      await playNetease();

      expect(urls, [grant, grant, redirected]);
      expect(errors, [_neteaseForbidden]);
      expect(output.paths, isEmpty);
    });

    test('keeps the original 403 if the CDN list stalls', () async {
      await enable(AccountPlatform.netease);
      final grant = _signedNetease();
      final release = Completer<void>();
      netease.track = (_) => grant;
      serve = (request) async {
        if (urls.last != _cdnGroupsUri) return _deny(request, 403);
        request.response.headers.contentType = ContentType.json;
        request.response.write('{');
        await request.response.flush();
        await release.future;
        await request.response.close();
      };

      try {
        await playNetease().timeout(const Duration(seconds: 6));
      } finally {
        release.complete();
      }

      expect(urls, [grant, grant, _cdnGroupsUri]);
      expect(errors, [_neteaseForbidden]);
      expect(output.paths, isEmpty);
    });

    for (final (name, first, refreshed, status) in [
      (
        'a previously failed alternate',
        _signedNetease(_alternateNeteaseHost),
        _signedNetease(),
        403,
      ),
      (
        'a nonproduction signed path',
        _signedNetease(),
        Uri.https(_neteaseHost, '/unsigned.m4a'),
        403,
      ),
      (
        'an unapproved CDN hostname',
        _signedNetease(),
        _signedNetease('m11.music.126.net'),
        403,
      ),
      ('a 401 on the Range request', _signedNetease(), _signedNetease(), 401),
    ]) {
      test('skips CDN recovery for $name', () async {
        await enable(AccountPlatform.netease);
        netease.track = (_) => netease.reads.length == 1 ? first : refreshed;
        serve = (request) => _deny(request, urls.length == 1 ? 403 : status);

        await playNetease();

        expect(urls, [first, refreshed]);
        expect(errors, ['网易云音乐的音频服务器拒绝请求（HTTP $status），请重试']);
        expect(output.paths, isEmpty);
      });
    }

    test('stops when the alternate also rejects the request', () async {
      await enable(AccountPlatform.netease);
      final grant = _signedNetease();
      netease.track = (_) => grant;
      serve = (request) => urls.last == _cdnGroupsUri
          ? _serveCdnGroups(request, _cdnGroups)
          : _deny(request, 403);

      await playNetease();

      expect(urls, [
        grant,
        grant,
        _cdnGroupsUri,
        _signedNetease(_alternateNeteaseHost),
      ]);
      expect(netease.reads, [_songs.first.id, _songs.first.id]);
      expect(errors, [_neteaseForbidden]);
      expect(output.paths, isEmpty);
    });

    test('checks the public CDN groups anew for a subsequent play', () async {
      await enable(AccountPlatform.netease);
      final grant = _signedNetease();
      final alternate = _signedNetease(_alternateNeteaseHost);
      final audio = _mp4('soun', 'mp4a');
      var lookups = 0;
      netease.track = (_) => grant;
      serve = (request) async {
        if (urls.last == _cdnGroupsUri) {
          return _serveCdnGroups(
            request,
            ++lookups == 1
                ? _cdnGroups
                : {
                    'code': 200,
                    'data': [
                      [_neteaseHost],
                      [_alternateNeteaseHost],
                    ],
                  },
          );
        }
        if (urls.last == alternate) return _serveFullRange(request, audio);
        return _deny(request, 403);
      };

      await playNetease();
      expect(deck.playing, isTrue);
      await playNetease();

      expect(urls, [
        grant,
        grant,
        _cdnGroupsUri,
        alternate,
        grant,
        grant,
        _cdnGroupsUri,
      ]);
      expect(errors, [_neteaseForbidden]);
      expect(output.paths, hasLength(1));
      expect(cache.listSync(), isEmpty);
    });

    for (final (code, message) in [
      (AccountErrorCode.forbidden, '音乐平台拒绝了播放授权请求'),
      (AccountErrorCode.unauthorized, null),
      (AccountErrorCode.invalidResponse, '音乐平台暂时无法提供音频，请重试'),
    ]) {
      test(
        'never checks CDN groups when the refreshed grant API returns ${code.name}',
        () async {
          await enable(AccountPlatform.netease);
          final grant = _signedNetease();
          netease.track = (_) {
            if (netease.reads.length == 1) return grant;
            throw AccountException(code, '$_credential $_token');
          };
          serve = (request) => _deny(request, 403);

          await playNetease();
          await deck.savePlaybackState();

          expect(urls, [grant]);
          expect(netease.reads, [_songs.first.id, _songs.first.id]);
          expect(errors, [?message]);
          expect(
            accounts.state(AccountPlatform.netease).authorized,
            message != null,
          );
          if (message == null) expect(deck.tracks, isEmpty);
          expect(output.paths, isEmpty);
        },
      );
    }

    for (final logout in [false, true]) {
      test(
        'cancels a pending CDN list on ${logout ? 'logout' : 'track change'}',
        () async {
          await enable(AccountPlatform.netease);
          final grant = _signedNetease();
          final nextGrant = Uri.https(_neteaseHost, '/next.mp3');
          netease.track = (id) => id == _songs.first.id ? grant : nextGrant;
          final started = Completer<void>();
          final release = Completer<void>();
          final serveAudio = serve;
          serve = (request) async {
            if (urls.last == nextGrant) return serveAudio(request);
            if (urls.last != _cdnGroupsUri) return _deny(request, 403);
            started.complete();
            await release.future;
            await _serveCdnGroups(request, _cdnGroups);
          };

          final playing = playback.play(_netease, _songs, 0);
          try {
            await started.future.timeout(const Duration(seconds: 2));
            if (logout) {
              await accounts.logout(AccountPlatform.netease);
            } else {
              await deck.step(1);
            }
            await playing.timeout(const Duration(seconds: 2));
          } finally {
            release.complete();
          }

          expect(urls, [grant, grant, _cdnGroupsUri, if (!logout) nextGrant]);
          expect(netease.reads, [
            _songs.first.id,
            _songs.first.id,
            if (!logout) _songs.last.id,
          ]);
          expect(output.paths, hasLength(logout ? 0 : 1));
          expect(deck.current?.title, logout ? isNull : _songs.last.name);
          expect(errors, isEmpty);
        },
      );
    }
  });

  test('QQ website refresh uses the same website source', () async {
    final reads = <String>[];
    final grants = [_qq('/web-initial'), _qq('/web-refresh')];
    playback.dispose();
    accounts.dispose();
    accounts = AccountController.withDependencies(
      qrProviders: {
        AccountPlatform.qq: QqQrProvider(
          transport: (_, _) async => fail('unexpected QR transport'),
        ),
      },
      nativeCall: (method, arguments) async {
        switch (method) {
          case 'qqWebSignIn':
            return {
              'state': 'signedIn',
              'name': '测试账号',
              'message': '',
              'playlists': [],
              'tracks': [],
            };
          case 'qqStreamUri':
            expect(arguments['provider'], 'qq');
            reads.add(arguments['trackId'] as String);
            return grants[reads.length - 1].toString();
          default:
            return null;
        }
      },
    );
    playback = openPlayback();
    await accounts.install(AccountPlatform.qq);
    await accounts.setEnabled(AccountPlatform.qq, true);
    await accounts.signInQqWindow();
    final serveAudio = serve;
    serve = (request) => request.uri.path == grants.first.path
        ? _deny(request, 403)
        : serveAudio(request);

    await playback.play((platform: AccountPlatform.qq, web: true), _songs, 0);

    expect(reads, [_songs.first.id, _songs.first.id]);
    expect(urls, grants);
    expect(deck.playing, isTrue);
    expect(errors, isEmpty);
  });

  for (final (refreshPath, paths) in [
    ('/entry', ['/entry', '/blocked']),
    ('/blocked', ['/entry', '/blocked']),
    ('/new-entry', ['/entry', '/blocked', '/new-entry']),
  ]) {
    test('refresh via $refreshPath avoids targets already requested', () async {
      qq.track = (_) => _qq(qq.reads.length == 1 ? '/entry' : refreshPath);
      serve = (request) async {
        if (request.uri.path == '/blocked') return _deny(request, 403);
        request.response.statusCode = 302;
        request.response.headers.set('location', '/blocked?vkey=$_token');
        await request.response.close();
      };

      await playback.play(_source, _songs, 0);
      await Future<void>.delayed(Duration.zero);

      expect(qq.reads, [_songs.first.id, _songs.first.id]);
      expect(urls.map((url) => url.path), paths);
      expect(errors, ['QQ 音乐的音频服务器拒绝请求（HTTP 403），请重试']);
      expect(output.paths, isEmpty);
      expect(cache.listSync(), isEmpty);
    });
  }

  test(
    'two CDN denials stop with a fixed message using the last status',
    () async {
      await enable(AccountPlatform.netease);
      netease.track = (_) => Uri.https(
        'm801.music.126.net',
        '/private-${netease.reads.length}',
        {'key': _token},
      );
      serve = (request) => _deny(request, urls.length == 1 ? 403 : 401);

      await playback.play(_netease, _songs, 0);
      await Future<void>.delayed(Duration.zero);

      expect(netease.reads, [_songs.first.id, _songs.first.id]);
      expect(qq.reads, isEmpty);
      expect(urls, hasLength(2));
      expect(errors, ['网易云音乐的音频服务器拒绝请求（HTTP 401），请重试']);
      expect(deck.current?.title, _songs.first.name);
      expect(output.paths, isEmpty);
      expect(cache.listSync(), isEmpty);
    },
  );

  test('a fresh grant is rejected if its CDN host fails validation', () async {
    qq.track = (_) => qq.reads.length == 1
        ? _qq('/first')
        : Uri.https('example.invalid', '/refresh', {'key': _token});
    serve = (request) => _deny(request, 401);

    await playback.play(_source, _songs, 0);
    await Future<void>.delayed(Duration.zero);

    expect(qq.reads, [_songs.first.id, _songs.first.id]);
    expect(urls, [_qq('/first')]);
    expect(errors, ['音乐平台返回的音频无法安全播放']);
    expect(cache.listSync(), isEmpty);
  });

  for (final (code, message) in [
    (AccountErrorCode.forbidden, '音乐平台拒绝了播放授权请求'),
    (AccountErrorCode.rateLimited, '平台请求过于频繁，请稍后重试'),
  ]) {
    test('stops on ${code.name} from the refreshed grant API', () async {
      qq.track = (_) {
        if (qq.reads.length == 1) return _qq('/first');
        throw AccountException(code, '$_credential $_token');
      };
      serve = (request) => _deny(request, 401);

      await playback.play(_source, _songs, 0);
      await Future<void>.delayed(Duration.zero);

      expect(qq.reads, [_songs.first.id, _songs.first.id]);
      expect(urls, [_qq('/first')]);
      expect(errors, [message]);
      expect(output.paths, isEmpty);
    });
  }

  test('other CDN error statuses do not refresh the grant', () async {
    for (final status in [404, 410, 429, 500, 206]) {
      serve = (request) => _deny(request, status);
      await playback.play(_source, _songs, 0);
    }
    await Future<void>.delayed(Duration.zero);

    expect(qq.reads, List.filled(5, _songs.first.id));
    expect(urls, List.filled(5, _qq('/${_songs.first.id}.mp3')));
    expect(errors, [
      '这首歌的云端音频当前不可用',
      '这首歌的云端音频当前不可用',
      '平台请求过于频繁，请稍后重试',
      '音乐平台暂时无法提供音频，请重试',
      '音乐平台暂时无法提供音频，请重试',
    ]);
    expect(output.paths, isEmpty);
  });

  test(
    'drops a refreshed grant that arrives after the user selects another song',
    () async {
      final lookup = Completer<void>();
      final lateGrant = Completer<Uri>();
      qq.track = (id) {
        if (id == _songs.last.id) return _qq('/second');
        if (qq.reads.length == 1) return _qq('/first');
        lookup.complete();
        return lateGrant.future;
      };
      final serveAudio = serve;
      serve = (request) => request.uri.path == '/first'
          ? _deny(request, 403)
          : serveAudio(request);
      final playing = playback.play(_source, _songs, 0);
      await lookup.future;

      final next = deck.step(1);
      await playing;
      lateGrant.complete(_qq('/stale'));
      await next;

      expect(qq.reads, [_songs.first.id, _songs.first.id, _songs.last.id]);
      expect(urls.map((url) => url.path), ['/first', '/second']);
      expect(deck.current?.title, _songs.last.name);
      expect(deck.playing, isTrue);
      expect(errors, isEmpty);
    },
  );

  test('logout before the CDN denial prevents refresh', () async {
    final started = Completer<void>();
    final reply = Completer<void>();
    serve = (request) async {
      started.complete();
      await reply.future;
      await _deny(request, 401);
    };
    final playing = playback.play(_source, _songs, 0);
    await started.future;

    await accounts.logout(AccountPlatform.qq);
    reply.complete();
    await playing;
    await deck.savePlaybackState();

    expect(qq.reads, [_songs.first.id]);
    expect(urls, hasLength(1));
    expect(deck.tracks, isEmpty);
    expect(cache.listSync(), isEmpty);
    expect(errors, isEmpty);
  });

  test('logout discards a refresh already in progress', () async {
    final lookup = Completer<void>();
    final lateGrant = Completer<Uri>();
    qq.track = (_) {
      if (qq.reads.length == 1) return _qq('/first');
      lookup.complete();
      return lateGrant.future;
    };
    serve = (request) => _deny(request, 401);
    final playing = playback.play(_source, _songs, 0);
    await lookup.future;

    await accounts.logout(AccountPlatform.qq);
    lateGrant.complete(_qq('/stale'));
    await playing;
    await deck.savePlaybackState();

    expect(qq.reads, [_songs.first.id, _songs.first.id]);
    expect(urls, [_qq('/first')]);
    expect(deck.tracks, isEmpty);
    expect(cache.listSync(), isEmpty);
    expect(errors, isEmpty);
  });

  test(
    'waits for pagination and drops a late grant after selecting another row',
    () async {
      final page = Completer<AccountPage>();
      final pageStarted = Completer<void>();
      qq.readPage = () {
        pageStarted.complete();
        return page.future;
      };
      final paging = accounts.playlists(AccountPlatform.qq);
      await pageStarted.future;

      final stale = Completer<Uri>();
      final lookup = Completer<void>();
      qq.track = (id) {
        if (id != '23401') return _qq('/second');
        lookup.complete();
        return stale.future;
      };
      final playing = playback.play(_source, _songs, 0);
      await Future<void>.delayed(Duration.zero);
      expect(qq.reads, isEmpty);
      page.complete(AccountPage([], null));
      await paging;
      await lookup.future;

      final next = deck.step(1);
      await playing;
      stale.complete(_qq('/stale'));
      await next;
      expect(qq.reads, ['23401', '23402']);
      expect(urls.map((url) => url.path), ['/second']);
      expect(deck.current?.title, _songs.last.name);
      expect(errors, isEmpty);
    },
  );

  test(
    'rejects foreign hosts, HTTP, credentials, and cross-CDN redirects',
    () async {
      final invalid = [
        'https://evil.invalid/file',
        'https://dl.stream.qqmusic.qq.com.evil.invalid/file',
        'http://$_host/file',
        'https://user@$_host/file',
        'https://$_host:444/file',
        'https://$_host/file#fragment',
      ];
      for (final value in invalid) {
        qq.track = (_) => Uri.parse(value);
        await playback.play(_source, _songs, 0);
      }
      expect(urls, isEmpty);
      expect(output.paths, isEmpty);
      qq.track = (_) => _qq('/redirect');
      serve = (request) async {
        request.response.statusCode = 302;
        request.response.headers.set(
          'location',
          'https://ws.stream.qqmusic.qq.com/other',
        );
        await request.response.close();
      };
      await playback.play(_source, _songs, 0);
      await Future<void>.delayed(Duration.zero);
      expect(urls.map((url) => url.path), ['/redirect']);
      expect(output.paths, isEmpty);
      expect(errors, hasLength(invalid.length + 1));
      expect(cache.listSync(), isEmpty);
    },
  );

  test('accepts same-host redirects and M4A with MPEG MIME, rejects video and encrypted M4A', () async {
    await enable(AccountPlatform.netease);
    netease.track = (_) => Uri.https('m801.music.126.net', '/redirect');
    var data = _mp4('soun', 'mp4a');
    serve = (request) async {
      if (request.uri.path == '/redirect') {
        request.response.statusCode = 302;
        request.response.headers.set('location', '/audio');
        request.response.cookies.add(Cookie('session', _credential));
      } else {
        request.response.headers.contentType = ContentType('audio', 'mpeg');
        request.response.add(data);
      }
      await request.response.close();
    };
    await playback.play(_netease, _songs, 0);
    expect(deck.playing, isTrue);
    expect(
      (deck.current as TransientTrack).coverPlatform,
      AccountPlatform.netease,
    );
    expect(urls.map((url) => url.path), ['/redirect', '/audio']);
    expect(output.paths, hasLength(1));

    data = _mp4('vide', 'avc1');
    await playback.play(_netease, _songs, 0);
    expect(deck.playing, isFalse);
    expect(cache.listSync(), isEmpty);
    data = _mp4('soun', 'enca');
    await playback.play(_netease, _songs, 0);
    await Future<void>.delayed(Duration.zero);
    expect(output.paths, hasLength(1));
    expect(errors, hasLength(2));
    expect(cache.listSync(), isEmpty);
  });

  test(
    'rejects non-audio payloads even when declared as binary or audio',
    () async {
      for (final mime in [
        'application/octet-stream',
        'text/html',
        'audio/mpeg',
      ]) {
        serve = (request) async {
          request.response.headers.contentType = ContentType.parse(mime);
          request.response.write('<html>$_token</html>');
          await request.response.close();
        };
        await playback.play(_source, _songs, 0);
      }
      await Future<void>.delayed(Duration.zero);
      expect(output.paths, isEmpty);
      expect(errors, everyElement('音乐平台返回的音频无法安全播放'));
      expect(errors, hasLength(3));
      expect(cache.listSync(), isEmpty);
    },
  );

  group('restart with platform tracks', () {
    late LibraryTrack local;
    late Completer<String> credential;

    AccountController storedAccounts() => AccountController.withDependencies(
      root: root,
      qrProviders: {AccountPlatform.qq: qq},
      nativeCall: (method, _) async {
        if (method == 'secretRead') return await credential.future;
        return null;
      },
    );

    setUp(() async {
      playback.dispose();
      accounts.dispose();
      credential = Completer<String>();
      accounts = storedAccounts();
      await enable(AccountPlatform.qq);
      playback = openPlayback();
      local = LibraryTrack(
        path: (File('${root.path}/local.wav')..createSync()).path,
        title: '本地',
        artist: '',
        album: '',
        durationMs: _duration.inMilliseconds,
      );
    });

    Future<void> restart() async {
      await deck.prepareForExit();
      playback.dispose();
      deck.dispose();
      await deck.closed;
      accounts.dispose();
      expect(cache.listSync(), isEmpty);
      urls.clear();
      qq.reads.clear();
      output = _SilentOutput();
      deck = PlaybackDeck(output, root: root);
      deck.errors.stream.listen(errors.add);
      await deck.restorePlaybackState();
      accounts = storedAccounts();
      playback = openPlayback();
      // The native credential read can remain pending after load completes.
      await accounts.load();
    }

    test(
      'resumes the exact duplicate and its play-next entry on demand',
      () async {
        final row = CloudMusicRow(_source, _songs.first);
        final next = CloudMusicRow(_source, _songs.last);
        await playback.playRows([row, LocalMusicRow(local), row], 2);
        final oldHandle = deck.current!.path;
        await deck.setMode(PlayMode.repeatOne);
        await playback.playNextRow(next);
        await deck.setVolume(37);
        const position = Duration(milliseconds: 4321);
        await deck.seek(position);
        await restart();
        final restoring = playback.restoreQueue();
        await Future<void>.delayed(Duration.zero);
        expect(deck.current, isNull);
        credential.complete(_credential);
        await restoring;

        expect(deck.tracks.map((t) => t.title), [
          row.title,
          local.title,
          row.title,
          next.title,
        ]);
        expect(deck.index, 2);
        expect(deck.current!.path, isNot(oldHandle));
        expect(
          playback.isCurrentCloudTrack(deck.current! as TransientTrack),
          isTrue,
        );
        expect(deck.mode, PlayMode.repeatOne);
        expect(deck.volume, 37);
        expect(output.volume, 37);
        expect(deck.position.value, position);
        expect(deck.duration, _duration);
        expect(playback.matchesRow(next, deck.upcomingTrack), isTrue);
        expect(deck.playing, isFalse);
        expect(qq.reads, isEmpty);
        expect(urls, isEmpty);
        expect(output.paths, isEmpty);

        await deck.toggle();
        expect(qq.reads, [row.item.id]);
        expect(output.seeks, [position]);
        expect(deck.playing, isTrue);
        output.finishes.add((source: output.source!, failed: false));
        await deck.savePlaybackState();
        expect(deck.index, 3);
        expect(qq.reads, [row.item.id, next.item.id]);
        await accounts.logout(AccountPlatform.qq);
        await deck.savePlaybackState();
        expect(deck.tracks.single.path, local.path);
        expect(cache.listSync(), isEmpty);
        expect(errors, isEmpty);
      },
    );

    test(
      'a different account cannot inherit the saved cloud selection',
      () async {
        await playback.playRows([
          CloudMusicRow(_source, _songs.first),
          LocalMusicRow(local),
        ], 0);
        await deck.seek(const Duration(seconds: 4));
        qq.profileId = 'different-account';
        await restart();
        credential.complete(_credential);
        await playback.restoreQueue();
        expect(accounts.state(AccountPlatform.qq).profile?.id, qq.profileId);
        expect(deck.tracks.single.path, local.path);
        expect(deck.position.value, Duration.zero);
        expect(deck.playing, isFalse);
        expect(output.paths, isEmpty);
        expect(qq.reads, isEmpty);
      },
    );

    test(
      'manual playback wins while the old session is being checked',
      () async {
        await playback.play(_source, _songs, 1);
        await restart();
        final pending = playback.restoreQueue();
        await deck.open([local], 0);
        await deck.pause();
        credential.complete(_credential);
        await pending;
        await deck.resumeOnStartup();
        expect(deck.tracks.single.path, local.path);
        expect(deck.playing, isFalse);
        expect(qq.reads, isEmpty);
      },
    );

    test('partial restore keeps the original queue and remaps progress until a user edit', () async {
      await playback.playRows([
        CloudMusicRow(_source, _songs.first),
        LocalMusicRow(local),
        CloudMusicRow(_source, _songs.last),
      ], 1);
      final initial = qq.profileId;
      qq.profileId = 'not-the-owner';
      await restart();
      credential.complete(_credential);
      await playback.restoreQueue();
      expect(deck.tracks.single.path, local.path);
      await deck.resumeOnStartup();
      expect(deck.playing, isTrue);
      await deck.seek(const Duration(seconds: 6));
      await deck.pause();
      qq.profileId = initial;
      await restart();
      await playback.restoreQueue();
      expect(deck.tracks, hasLength(3));
      expect(deck.index, 1);
      expect(deck.current!.path, local.path);
      expect(deck.position.value, const Duration(seconds: 6));
      expect(qq.reads, isEmpty);
    });

    test('clearing the queue wins over a late account restore', () async {
      await playback.play(_source, _songs, 1);
      await restart();
      final restoring = playback.restoreQueue();
      await deck.clearQueue();
      credential.complete(_credential);
      await restoring;
      expect(deck.tracks, isEmpty);
      await restart();
      await playback.restoreQueue();
      expect(deck.tracks, isEmpty);
      expect(qq.reads, isEmpty);
    });
  });

  test('logout discards an active transfer without resurrecting a stale local queue', () async {
    final local = File('${root.path}/local.wav')..createSync();
    final track = LibraryTrack(
      path: local.path,
      title: '本地',
      artist: '',
      album: '',
      durationMs: 0,
    );
    final collection = CollectionStore(root, deck, _Library([track]));
    addTearDown(collection.dispose);
    await collection.load();
    await deck.open([track], 0);
    await deck.savePlaybackState();
    final snapshot = File(p.join(root.path, 'playback.json'));
    expect(
      jsonDecode(await snapshot.readAsString())['tracks'][0]['path'],
      local.path,
    );

    final coverUrl = Uri.parse(
      'https://y.gtimg.cn/music/photo_new/T002R300x300M00000123456789AbCd.jpg',
    );
    final first = _songs.first;
    await playback.play(_source, [
      AccountItem(
        first.id,
        first.name,
        first.subtitle,
        coverUrl: coverUrl,
        sourceUrl: _qq('/private.mp3'),
      ),
      _songs.last,
    ], 0);
    final cloudTrack = deck.current as TransientTrack;
    expect(cloudTrack.coverPlatform, AccountPlatform.qq);
    expect(cloudTrack.coverUrl, same(coverUrl));
    final queuedTrack = deck.tracks[1] as TransientTrack;
    expect(queuedTrack.coverPlatform, AccountPlatform.qq);
    expect(queuedTrack.coverUrl, isNull);
    final clock = output.source!;
    for (var n = 1; n <= 3; n++) {
      output.ticks.add((source: clock, time: Duration(milliseconds: n * 100)));
    }
    await collection.toggleFavorite(cloudTrack);
    await collection.createPlaylist('测试');
    await collection.addToPlaylist(collection.playlists.single.id, cloudTrack);
    expect(collection.history, isEmpty);
    expect(collection.favorites, isEmpty);
    await deck.savePlaybackState();
    expect(await snapshot.readAsString(), contains(first.name));
    final blobs = root.listSync().whereType<File>().where(
      (file) => file.path.endsWith('.json'),
    );
    for (final file in blobs) {
      final value = await file.readAsString();
      expect(value, isNot(contains(cloudTrack.path)));
      expect(value, isNot(contains(queuedTrack.path)));
      expect(value, isNot(contains(cache.path)));
      final encodedCachePath = jsonEncode(cache.path);
      expect(
        value,
        isNot(
          contains(encodedCachePath.substring(1, encodedCachePath.length - 1)),
        ),
      );
      expect(value, isNot(contains(_host)));
      expect(value, isNot(contains(_token)));
      expect(value, isNot(contains(_credential)));
      expect(value, isNot(contains(qq.profileId)));
      if (file.path != snapshot.path) {
        expect(value, isNot(contains(_songs.first.name)));
        expect(value, isNot(contains(coverUrl.toString())));
      }
    }

    final started = Completer<void>();
    final finish = Completer<void>();
    serve = (request) async {
      request.response.headers.contentType = ContentType('audio', 'mpeg');
      request.response.add([0xff, 0xfb, 0x90, 0x64, ...List.filled(2048, 0)]);
      await request.response.flush();
      started.complete();
      await finish.future;
      await request.response.close();
    };
    final next = deck.jump(1);
    await started.future;
    await accounts.logout(AccountPlatform.qq);
    await next;
    finish.complete();
    await deck.savePlaybackState();
    expect(deck.tracks, isEmpty);
    expect(cache.listSync(), isEmpty);
    final cleared = await snapshot.readAsString();
    expect(jsonDecode(cleared)['tracks'], isEmpty);
    expect(cleared, isNot(contains(first.name)));
    expect(cleared, isNot(contains(coverUrl.toString())));
    expect(errors, isEmpty);
  });

  test(
    'real libmpv decodes CDN MP3 and M4A from private files with null output',
    () async {
      MediaKit.ensureInitialized(libmpv: await decoder.preparePlayer(root));
      final (nativeDeck, backend) = await openSilentDeck();
      final nativePlayback = CloudPlayback.withDependencies(
        nativeDeck,
        accounts,
        createClient: () => _LocalNetwork(server.port, urls),
        temporaryRoot: cache,
      );
      final errors = <String>[];
      final subscription = nativeDeck.errors.stream.listen(errors.add);
      try {
        final music = decoder.generateFormats(
          root,
          cases: decoder.formats.where(
            (format) =>
                {'mpeg-layer3.mp3', 'aac.m4a'}.contains(format.filename),
          ),
        );
        for (final file in music.values) {
          serve = (request) async {
            request.response.headers.contentType = ContentType('audio', 'mpeg');
            await request.response.addStream(file.openRead());
            await request.response.close();
          };
          await nativePlayback.play(_source, [_songs.first], 0);
          await until(
            () => nativeDeck.position.value > const Duration(milliseconds: 100),
          );
          expect(nativeDeck.playing, isTrue, reason: errors.join('\n'));
          expect(await backend.getProperty('current-ao'), 'null');
          expect(cache.listSync(), hasLength(1));
        }
        expect(music, hasLength(2));
        await nativeDeck.prepareForExit();
        expect(cache.listSync(), isEmpty);
      } finally {
        await subscription.cancel();
        nativePlayback.dispose();
        nativeDeck.dispose();
        await nativeDeck.closed;
      }
    },
    skip:
        !decoder.nativeDecoderAvailable ||
        (Platform.isMacOS &&
            Process.runSync('/usr/bin/which', ['ffmpeg']).exitCode != 0),
  );
}
