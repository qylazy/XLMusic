// Windows runs through windows-release.ps1. On macOS run from apps/xl_music
// with a cached Flutter SDK and ffmpeg on PATH:
// XL_TEST_BUNDLE_DIR=/path/to/XLMusic.app/Contents/MacOS \
//   FLUTTER_SUPPRESS_ANALYTICS=true /usr/bin/sandbox-exec \
//   -p '(version 1) (allow default) (deny network*) (allow network-bind network-inbound (local ip "localhost:*")) (allow network-outbound (remote ip "localhost:*"))' \
//   flutter --no-version-check test \
//   --no-pub -j1 -r expanded tool/mac_cloud_playback_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/cloud_library.dart';
import 'package:xl_music/src/cloud_playback.dart';
import 'package:xl_music/src/playback.dart';

const _qq = (platform: AccountPlatform.qq, web: true);
const _favorites = CloudSection.favorites;
const _itemCount = 127;
const _firstIndex = 100;
const _secondIndex = _itemCount - 1;
const _grant = 'xlSyntheticCloudGrant';
final _historyKey = 'u:${'a' * 64}';
const _accountsChannel = MethodChannel('com.xinglanzhenke.xlmusic/accounts');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final bundlePath = Platform.environment['XL_TEST_BUNDLE_DIR'] ?? '';
  if ((Platform.isMacOS || Platform.isWindows) && bundlePath.isNotEmpty) {
    setUpAll(() async {
      final root = await Directory.systemTemp.createTemp('xl-mpv-acceptance-');
      addTearDown(() => root.delete(recursive: true));
      final bundle = Directory(
        await Directory(bundlePath).resolveSymbolicLinks(),
      );
      MediaKit.ensureInitialized(libmpv: await _bundledMpv(bundle, root));
    });
  }
  for (final identified in [false, true]) {
    _testQueue(binding, bundlePath, identified: identified);
  }
}

void _testQueue(
  TestWidgetsFlutterBinding binding,
  String bundlePath, {
  required bool identified,
}) {
  test(
    'bundled mpv plays QQ website favorites past row 100 and cleans up on logout '
    '(stable account: $identified)',
    () async {
      final root = await Directory.systemTemp.createTemp('xl-qq-acceptance-');
      addTearDown(() => root.delete(recursive: true));
      final deck = await NativeDeck.create(root: root, systemSession: false);
      addTearDown(() async {
        deck.dispose();
        await deck.closed;
      });
      final native = deck.player.platform as NativePlayer;
      await _configureSilence(native);

      final fixture = _QqFixture(identified: identified);
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_accountsChannel, fixture.call);
      addTearDown(() {
        messenger.setMockMethodCallHandler(_accountsChannel, null);
      });
      final accounts = AccountController(root);
      addTearDown(accounts.dispose);
      final cloud = CloudLibrary(accounts);
      addTearDown(cloud.dispose);
      final errors = <String>[];
      final subscription = deck.errors.stream.listen(errors.add);
      addTearDown(subscription.cancel);
      final http = _FixtureHttp({
        _audioUri(_firstIndex): await _silentMp3(12),
        _audioUri(_secondIndex): await _silentMp3(16),
      });

      await HttpOverrides.runZoned(() async {
        await accounts.install(_qq.platform);
        await accounts.setEnabled(_qq.platform, true);
        expect(cloud.sources(_favorites), isEmpty);
        await accounts.signInQqWindow();
        expect(accounts.webSnapshot(_qq.platform)?.state, 'signedIn');
        expect(cloud.isAutomaticQq(_qq), isTrue);
        expect(cloud.sources(_favorites), [_qq]);

        await cloud.loadAll(_favorites, _qq);
        final page = cloud.page(_favorites, _qq);
        expect(page.error, isNull);
        expect(page.loaded, isTrue);
        expect(page.loading, isFalse);
        expect(page.hasMore, isFalse);
        expect(page.items.map((item) => item.id), [
          for (var index = 0; index < _itemCount; index++) _songUrl(index),
        ]);
        expect(fixture.pageOffsets.first, 0);
        expect(fixture.pageOffsets.last, greaterThanOrEqualTo(100));
        expect(http.requests, isEmpty);

        final playback = CloudPlayback(deck, accounts);
        addTearDown(playback.dispose);
        expect(playback.canPlay(_qq), isTrue);
        await playback.play(_qq, page.items, _firstIndex);
        final firstFile = await _expectPlaying(
          deck,
          native,
          page.items[_firstIndex],
          _firstIndex,
          seconds: 12,
        );
        expect(deck.tracks, hasLength(_itemCount));
        expect(fixture.streamIndices, [_firstIndex]);
        expect(http.requests, [_audioUri(_firstIndex)]);

        await deck.toggle();
        expect(deck.playing, isFalse);
        expect(await native.getProperty('pause'), 'yes');
        final paused = deck.position.value;
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(deck.position.value, paused);

        const target = Duration(seconds: 5);
        await deck.seek(target);
        await _waitFor('paused seek at 5 seconds', () async {
          final position = double.tryParse(
            await native.getProperty('time-pos'),
          );
          return position != null &&
              (position - target.inSeconds).abs() < 0.35 &&
              await native.getProperty('seeking') == 'no';
        });
        expect(deck.position.value, target);
        expect(deck.playing, isFalse);
        expect(await native.getProperty('pause'), 'yes');
        await _expectSilence(native);
        await deck.toggle();
        await _waitFor(
          'playback advances after seek',
          () async =>
              deck.playing &&
              deck.position.value > target + const Duration(milliseconds: 120),
        );

        await _expectSilence(native);
        await deck.jump(_secondIndex);
        final secondFile = await _expectPlaying(
          deck,
          native,
          page.items[_secondIndex],
          _secondIndex,
          seconds: 16,
        );
        expect(secondFile.path, isNot(firstFile.path));
        await _waitFor('release of the first temporary MP3', () async {
          return !await firstFile.exists();
        });
        expect(fixture.streamIndices, [_firstIndex, _secondIndex]);
        expect(http.requests, [
          _audioUri(_firstIndex),
          _audioUri(_secondIndex),
        ]);
        await deck.savePlaybackState();
        // V2 restores queue positions, never grants, player handles or files.
        final snapshot = File(p.join(root.path, 'playback.json'));
        final cursor = File(p.join(root.path, 'playback-cursor.json'));
        final json = await snapshot.readAsString();
        final saved = jsonDecode(json) as Map;
        expect(saved['version'], 2);
        expect(saved['index'], _secondIndex);
        final owner = playback.historyAccount(_qq);
        expect(owner, identified ? matches(r'^[a-f0-9]{64}$') : isNull);
        final rows = saved['tracks'] as List;
        expect(rows, hasLength(_itemCount));
        for (final (i, row) in rows.indexed) {
          expect(row, {
            'cloud': !identified
                ? null
                : {
                    'platform': 'qq',
                    'web': true,
                    'account': owner,
                    'id': _songUrl(i),
                    'title': page.items[i].name,
                    'artist': page.items[i].subtitle,
                    'durationMs': greaterThanOrEqualTo(0),
                    'cover': null,
                  },
          }, reason: 'Row ${i + 1}');
        }
        for (final private in [
          _grant,
          _historyKey,
          _audioUri(_firstIndex).host,
          'cloud-track:',
          firstFile.path,
          secondFile.path,
        ]) {
          expect(json, isNot(contains(private)));
        }
        expect(await cursor.exists(), isFalse);

        await accounts.logout(_qq.platform);
        expect(fixture.signedIn, isFalse);
        expect(fixture.calls, containsAllInOrder(['webClear', 'secretDelete']));
        expect(accounts.webSnapshot(_qq.platform), isNull);
        expect(playback.canPlay(_qq), isFalse);
        expect(cloud.sources(_favorites), isEmpty);
        expect(cloud.page(_favorites, _qq).items, isEmpty);
        await _waitFor(
          'logout stops mpv and releases the second MP3',
          () async {
            return deck.tracks.isEmpty &&
                !deck.playing &&
                await native.getProperty('idle-active') == 'yes' &&
                !await secondFile.exists();
          },
        );
        await deck.savePlaybackState();
        expect(jsonDecode(await snapshot.readAsString())['tracks'], isEmpty);
        expect(await cursor.exists(), isFalse);
        expect(fixture.streamIndices, [_firstIndex, _secondIndex]);
        expect(http.requests, [
          _audioUri(_firstIndex),
          _audioUri(_secondIndex),
        ]);
        expect(errors, isEmpty);
        final config = File(p.join(root.path, 'accounts-v1', 'qq.json'));
        expect(jsonDecode(await config.readAsString()), {
          'version': 1,
          'installed': true,
          'enabled': true,
          'linked': false,
        });
      }, createHttpClient: (_) => http.client());
    },
    skip: !(Platform.isMacOS || Platform.isWindows)
        ? 'macOS and Windows only'
        : bundlePath.isEmpty
        ? 'Set XL_TEST_BUNDLE_DIR to the directory containing the executable'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<String> _bundledMpv(Directory bundle, Directory root) async {
  if (Platform.isWindows) {
    final dll = File(p.join(bundle.path, 'libmpv-2.dll'));
    expect(dll.existsSync(), isTrue);
    return dll.path;
  }
  expect(p.basename(bundle.path), 'MacOS');
  expect(p.basename(bundle.parent.path), 'Contents');
  final frameworks = p.join(bundle.parent.path, 'Frameworks');
  final copies = await root.createTemp('bundled-mpv-');
  // Load in dependency order to satisfy the app frameworks' @rpath references
  // inside flutter_tester. Ad-hoc signing applies only to disposable copies.
  for (final name in const [
    'Mbedcrypto',
    'Mbedx509',
    'Mbedtls',
    'Avutil',
    'Swresample',
    'Swscale',
    'Avcodec',
    'Avformat',
    'Avfilter',
    'Mpv',
  ]) {
    final source = File(p.join(frameworks, '$name.framework', name));
    final copy = await source.copy(p.join(copies.path, name));
    final signed = await Process.run('/usr/bin/codesign', [
      '--force',
      '--sign',
      '-',
      '--timestamp=none',
      copy.path,
    ]);
    expect(signed.exitCode, 0, reason: 'Signing copy of ${source.path}');
    DynamicLibrary.open(copy.path);
  }
  stdout.writeln('libmpv source: $frameworks');
  return p.join(copies.path, 'Mpv');
}

Future<void> _configureSilence(NativePlayer native) async {
  for (final entry in const {
    'ao': 'null',
    'mute': 'yes',
    'vo': 'null',
    'force-window': 'no',
    'cache-on-disk': 'no',
    'save-position-on-quit': 'no',
  }.entries) {
    await native.setProperty(entry.key, entry.value);
    expect(await native.getProperty(entry.key), entry.value, reason: entry.key);
  }
  expect(await native.getProperty('options/config'), 'no');
  expect(
    (await native.getProperty('demuxer-lavf-o')).split(','),
    contains('protocol_whitelist=file'),
  );
  await _expectSilence(native);
}

Future<void> _expectSilence(NativePlayer native) async {
  expect(await native.getProperty('ao'), 'null');
  expect(await native.getProperty('mute'), 'yes');
}

Future<File> _expectPlaying(
  NativeDeck deck,
  NativePlayer native,
  AccountItem item,
  int index, {
  required int seconds,
}) async {
  await _waitFor('decoded playback of row ${index + 1}', () async {
    return deck.index == index &&
        deck.current?.title == item.name &&
        deck.playing &&
        deck.position.value > const Duration(milliseconds: 120) &&
        await native.getProperty('current-ao') == 'null';
  });
  await _expectSilence(native);
  expect(await native.getProperty('audio-codec-name'), startsWith('mp3'));
  expect(await native.getProperty('audio-params/samplerate'), '44100');
  expect(deck.duration.inMilliseconds, closeTo(seconds * 1000, 400));
  final path = await native.getProperty('path');
  expect(p.isAbsolute(path), isTrue, reason: 'mpv must decode a local file');
  final file = File(path);
  expect(await file.exists(), isTrue);
  return file;
}

Future<void> _waitFor(String action, Future<bool> Function() ready) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 5)) {
    if (await ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for $action');
}

String _mid(int index) => 'ZxLFixture${(index + 1).toString().padLeft(4, '0')}';
String _songUrl(int index) =>
    'https://y.qq.com/n/ryqq_v2/songDetail/${_mid(index)}';

Uri _audioUri(int index) => Uri.https(
  'dl.stream.qqmusic.qq.com',
  '/M500${_mid(index)}${_mid(index)}.mp3',
  const {'vkey': _grant, 'uin': '0', 'fromtag': '66'},
);

final class _QqFixture {
  _QqFixture({required this.identified});
  final bool identified;
  final calls = <String>[];
  final pageOffsets = <int>[];
  final streamIndices = <int>[];
  var signedIn = false;
  var _nextOffset = 0;

  Future<Object?> call(MethodCall call) async {
    final args = (call.arguments as Map).cast<String, Object?>();
    expect(args['provider'], 'qq', reason: call.method);
    calls.add(call.method);
    switch (call.method) {
      case 'qqWebSignIn':
        expect(args['attempt'], isNotEmpty);
        signedIn = true;
        return {
          'state': 'signedIn',
          'name': 'Synthetic QQ Music',
          if (identified) 'historyAccountKey': _historyKey,
          'message': '',
          'playlists': [],
          'tracks': [],
          'showsFavorites': true,
        };
      case 'qqLibraryPage':
        expect(signedIn, isTrue);
        expect(
          args.keys,
          unorderedEquals(['provider', 'section', 'offset', 'limit']),
        );
        expect(args['section'], 'favorites');
        final offset = args['offset'] as int;
        final limit = args['limit'] as int;
        expect(limit, inInclusiveRange(1, 100));
        expect(offset, _nextOffset);
        expect(offset, lessThan(_itemCount));
        pageOffsets.add(offset);
        final end = _nextOffset = math.min(
          offset + math.min(limit, 20),
          _itemCount,
        );
        return {
          'items': [
            for (var index = offset; index < end; index++)
              {
                'id': _songUrl(index),
                'name': 'Fixture song ${index + 1}',
                'subtitle': 'Fixture artist',
              },
          ],
          'nextOffset': end < _itemCount ? end : null,
        };
      case 'qqStreamUri':
        expect(signedIn, isTrue);
        expect(args.keys, unorderedEquals(['provider', 'trackId']));
        final id = args['trackId'];
        for (final index in [_firstIndex, _secondIndex]) {
          if (id == _mid(index) || id == _songUrl(index)) {
            streamIndices.add(index);
            return _audioUri(index).toString();
          }
        }
        fail('Unexpected QQ track requested for playback');
      case 'webClose':
      case 'secretRead':
      case 'secretDelete':
        return null;
      case 'webClear':
        signedIn = false;
        return null;
      default:
        fail('Unexpected native account call ${call.method}');
    }
  }
}

Future<List<int>> _silentMp3(int seconds) async {
  final encoded = await Process.run('ffmpeg', [
    '-v',
    'error',
    '-nostdin',
    '-f',
    'lavfi',
    '-i',
    'anullsrc=r=44100:cl=mono',
    '-t',
    '$seconds',
    '-c:a',
    'libmp3lame',
    '-b:a',
    '128k',
    '-f',
    'mp3',
    'pipe:1',
  ], stdoutEncoding: null);
  expect(
    encoded.exitCode,
    0,
    reason: 'Encoding synthetic MP3: ${encoded.stderr}',
  );
  return encoded.stdout as List<int>;
}

final class _FixtureHttp {
  _FixtureHttp(this.audio);

  final Map<Uri, List<int>> audio;
  final requests = <Uri>[];

  HttpClient client() => _HttpClient(this);
}

final class _HttpClient extends Fake implements HttpClient {
  _HttpClient(this.fixture);

  final _FixtureHttp fixture;
  @override
  Duration? connectionTimeout;
  @override
  bool autoUncompress = true;
  @override
  String Function(Uri)? findProxy;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    fixture.requests.add(url);
    final bytes = fixture.audio[url];
    if (bytes == null) {
      fail('Unexpected HTTP request to ${url.host}${url.path}');
    }
    return _HttpRequest(bytes);
  }

  @override
  void close({bool force = false}) {}
}

final class _HttpRequest extends Fake implements HttpClientRequest {
  _HttpRequest(this.bytes);

  final List<int> bytes;
  @override
  bool followRedirects = true;
  @override
  final HttpHeaders headers = _AudioHeaders();
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, isFalse);
    return _AudioResponse(bytes);
  }
}

final class _AudioHeaders extends Fake implements HttpHeaders {
  @override
  ContentType get contentType => ContentType('audio', 'mpeg');
  @override
  String? value(String name) =>
      name.toLowerCase() == HttpHeaders.contentTypeHeader ? 'audio/mpeg' : null;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

final class _AudioResponse extends StreamView<List<int>>
    implements HttpClientResponse {
  _AudioResponse(List<int> bytes)
    : contentLength = bytes.length,
      super(Stream.value(bytes));

  @override
  final int contentLength;
  @override
  int get statusCode => HttpStatus.ok;
  @override
  final HttpHeaders headers = _AudioHeaders();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
