import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/release_feed.dart';
import 'package:xl_music/src/updates.dart';

final _endpoint = Uri.parse(
  'https://github.com/example/XLMusic/releases/latest/download/xlmusic-update.json',
);

Future<String> _fetch(List<_Response> responses) async {
  final client = _Client(responses.iterator);
  try {
    return await HttpOverrides.runZoned(
      () => Updates.fetchManifest(_endpoint),
      createHttpClient: (_) => client,
    );
  } finally {
    expect(client.closed, isTrue);
    expect(client.replies.moveNext(), isFalse);
  }
}

void main() {
  _privateUpdateTests();
  test('the displayed version and app manifest match the desktop release', () {
    const releaseVersion = '0.6.1+26';
    final workspaceManifest = File('apps/xl_music/pubspec.yaml');
    final manifest = workspaceManifest.existsSync()
        ? workspaceManifest
        : File('pubspec.yaml');
    expect(Updates.version, releaseVersion);
    expect(manifest.readAsLinesSync(), contains('version: $releaseVersion'));
  });

  test('unconfigured builds make no requests', () async {
    await HttpOverrides.runZoned(
      () => expectLater(Updates.check(), throwsStateError),
      createHttpClient: (_) => fail('unexpected HTTP request'),
    );
  }, skip: Updates.configured);

  test(
    'follows GitHub release redirects and preserves the signed text',
    () async {
      const body = '{"payload":"更新公告","signature":"test"}';
      final bytes = utf8.encode(body);
      final result = await _fetch([
        _Response.redirect(
          '/example/XLMusic/releases/download/v0.2.0/xlmusic-update.json',
        ),
        _Response.redirect(
          'https://release-assets.githubusercontent.com/asset?x=1',
        ),
        _Response([
          bytes.sublist(0, 14),
          bytes.sublist(14),
        ], length: bytes.length),
      ]);
      expect(result, body);
    },
  );

  test('validates every redirect before issuing another request', () async {
    for (final url in [
      'http://github.com/file',
      'https://github.com.evil.test/file',
      'https://user@github.com/file',
      'https://github.com:8080/file',
      '//evil.test',
      'https://github.com/file#fragment',
      'https://localhost/file',
    ]) {
      await expectLater(
        _fetch([_Response.redirect(url)]),
        throwsFormatException,
      );
    }
    await expectLater(
      _fetch(List.generate(5, (_) => _Response.redirect('/loop'))),
      throwsFormatException,
    );
  });

  test('bounds streamed bytes and rejects malformed or partial data', () async {
    const limit = 256 * 1024;
    for (final response in [
      _Response([], length: limit + 1),
      _Response([
        Uint8List(limit),
        [1],
      ]),
      _Response([
        [1],
      ], length: 2),
      _Response([
        [0xff],
      ]),
      _Response([]),
      _Response([
        [1],
      ], encoding: 'gzip'),
    ]) {
      await expectLater(_fetch([response]), throwsFormatException);
    }
    await expectLater(
      _fetch([_Response([], statusCode: 404)]),
      throwsA(isA<HttpException>()),
    );
  });
}

class _Client extends Fake implements HttpClient {
  _Client(this.replies);
  final Iterator<_Response> replies;
  final requests = <(Uri, _Request)>[];
  bool closed = false;
  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  String Function(Uri)? findProxy;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    expect(findProxy!(url), 'DIRECT');
    expect(autoUncompress, isFalse);
    expect(connectionTimeout, isNotNull);
    expect(replies.moveNext(), isTrue, reason: 'unexpected request to $url');
    final request = _Request(replies.current);
    requests.add((url, request));
    return request;
  }

  @override
  void close({bool force = false}) => closed = force;
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.reply);
  final _Response reply;
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, isFalse);
    expect(headers.value(HttpHeaders.acceptEncodingHeader), 'identity');
    return reply;
  }
}

class _Headers extends Fake implements HttpHeaders {
  final _values = <String, String>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _values[name] = value.toString();
  @override
  String? value(String name) => _values[name];
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(
    this.chunks, {
    this.statusCode = 200,
    int length = -1,
    String? encoding,
  }) : contentLength = length {
    if (encoding != null) {
      headers.set(HttpHeaders.contentEncodingHeader, encoding);
    }
  }

  factory _Response.redirect(String location) =>
      _Response([], statusCode: 302)
        ..headers.set(HttpHeaders.locationHeader, location);

  final List<List<int>> chunks;
  @override
  final headers = _Headers();
  @override
  final int contentLength;
  @override
  final int statusCode;
  @override
  bool get isRedirect => statusCode == 302;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.fromIterable(chunks).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _repository = 'qylazy/XLMusic';
// This key belongs only to the signed dummy archive in fixtures. Its seed
// was discarded at generation time. No release machine key is needed in CI.
const _testKey = 'wTtAp/zOeEeuCE4Lt2N1i1IEgUoYZ5UbSiSLjlq90sI=';
final _token = 'github_pat_${List.filled(35, 'M').join()}';

GitHubReleaseFeed _feed({
  String current = '0.5.1+19',
  String target = 'macos-arm64',
}) => GitHubReleaseFeed(
  repository: _repository,
  publicKey: _testKey,
  private: true,
  current: current,
  target: target,
);

_Response _json(Object value) => _Response([utf8.encode(jsonEncode(value))]);
Matcher _issue(UpdateIssue expected) =>
    throwsA(isA<UpdateException>().having((e) => e.issue, 'issue', expected));

Future<T> _mockHub<T>(
  List<_Response> replies,
  Future<T> Function() load, {
  void Function(_Client)? inspect,
}) async {
  final client = _Client(replies.iterator);
  try {
    return await HttpOverrides.runZoned(load, createHttpClient: (_) => client);
  } finally {
    expect(client.closed, isTrue);
    expect(client.replies.moveNext(), isFalse);
    inspect?.call(client);
  }
}

List<_Response> _assets({
  String? redirect,
  int id = 910,
  bool corrupt = false,
  String? digest,
  int? length,
  bool redirectOnly = false,
}) {
  final dir = Directory('apps/xl_music/test').existsSync()
      ? 'apps/xl_music/test'
      : 'test';
  var fixture = File('$dir/fixtures/signed-update.json').readAsStringSync();
  if (corrupt) fixture = fixture.replaceAll('离线测试版', '离线篡改版');
  final bytes = utf8.encode(fixture);
  final payload = jsonDecode(jsonDecode(fixture)['payload'] as String);
  final file = payload['assets'][0] as Map;
  return [
    _json({
      'tag_name': 'v0.6.0',
      'draft': false,
      'prerelease': false,
      'body': 'ignore unsigned text',
      'assets': [
        {
          'state': 'uploaded',
          'id': 808,
          'name': 'xlmusic-update.json',
          'size': bytes.length,
        },
        {
          'state': 'uploaded',
          'id': id,
          'name': file['name'],
          'size': length ?? file['sparkle']['length'],
          'digest': digest ?? 'sha256:${file['sha256']}',
        },
      ],
    }),
    if (redirect != null) _Response.redirect(redirect),
    if (!redirectOnly) _Response([bytes], length: bytes.length),
  ];
}

void _privateUpdateTests() {
  test('public feed retries a transient failure once and respects HTTP rate limits', () async {
    final feed = GitHubReleaseFeed(repository: _repository, private: false);
    for (final statuses in [[429], [503, 429]]) {
      await expectLater(_mockHub([
        for (final code in statuses) _Response([], statusCode: code),
      ], () => feed.latest(_token), inspect: (client) {
        expect(client.requests, hasLength(statuses.length));
        for (final (url, request) in client.requests) {
          expect(url.host, 'github.com');
          expect(request.headers.value(HttpHeaders.authorizationHeader), isNull);
        }
      }), _issue(UpdateIssue.rateLimit));
    }
  });

  test('private access rejects credentials and repository overrides before networking', () async {
    await HttpOverrides.runZoned(() async {
      for (final token in [null, '', 'old-token', '$_token\n', '$_token bad']) {
        await expectLater(
          _feed().latest(token),
          _issue(UpdateIssue.credential),
        );
      }
      await expectLater(
        GitHubReleaseFeed(
          private: true,
          repository: 'Other/Repo',
        ).latest(_token),
        _issue(UpdateIssue.repository),
      );
    }, createHttpClient: (_) => fail('unexpected network'));
  });

  test(
    'private 404 distinguishes an empty accessible repo from denied access',
    () async {
      for (final allowed in [false, true]) {
        await expectLater(
          _mockHub(
            [
              _Response([], statusCode: 404),
              allowed ? _json([]) : _Response([], statusCode: 404),
            ],
            () => _feed().latest(_token),
            inspect: (c) {
              expect(c.requests.last.$1.path, '/repos/$_repository/releases');
              expect(c.requests.last.$1.query, 'per_page=1');
            },
          ),
          _issue(allowed ? UpdateIssue.noRelease : UpdateIssue.permission),
        );
      }
    },
  );

  test('private feed separates rate limiting, permission, service and asset errors', () async {
    for (final (code, issue) in [
      (401, UpdateIssue.permission),
      (403, UpdateIssue.permission),
      (429, UpdateIssue.rateLimit),
      (503, UpdateIssue.network),
      (200, UpdateIssue.asset),
    ]) {
      await expectLater(
        _mockHub([
          _Response([], statusCode: code),
        ], () => _feed().latest(_token)),
        _issue(issue),
      );
    }
    final limited = _Response([], statusCode: 403)
      ..headers.set('x-ratelimit-remaining', '0');
    await expectLater(
      _mockHub([limited], () => _feed().latest(_token)),
      _issue(UpdateIssue.rateLimit),
    );
  });

  test(
    'a manifest redirect cannot leak the token or leave the release CDN',
    () async {
      for (final location in [
        'https://api.github.com/repos/$_repository/releases/another',
        'https://objects.githubusercontent.com.invalid/file',
        'http://objects.githubusercontent.com/file',
        'https://user@objects.githubusercontent.com/file',
        'https://release-assets.githubusercontent.com:3333/file',
        'https://release-assets.githubusercontent.com/file#fragment',
      ]) {
        await expectLater(
          _mockHub(
            _assets(redirect: location, redirectOnly: true),
            () => _feed().latest(_token),
            inspect: (c) => expect(c.requests, hasLength(2)),
          ),
          _issue(UpdateIssue.asset),
        );
      }
    },
  );

  group(
    'signed native update bridge',
    () {
      setUpAll(() async {
        final bundle = Platform.environment['XL_TEST_BUNDLE_DIR'];
        if (bundle == null) {
          await RustLib.init();
        } else {
          await initializeBundledCore(executableDirectory: Directory(bundle));
        }
      });
      final directory = Platform.environment['XL_TEST_RELEASE_DIR'];
      if (directory != null) {
        test('built player verifies the staged public release with offline GitHub replies', () async {
          expect(Updates.repo, _repository);
          expect(Updates.private, isFalse);
          expect(Updates.configured, isTrue);
          final bytes = await File('$directory/xlmusic-update.json')
              .readAsBytes();
          final data = jsonDecode(
            jsonDecode(utf8.decode(bytes))['payload'] as String,
          );
          final files = data['assets'] as List;
          List<_Response> responses() => [
            _Response.redirect('https://github.com/${Updates.repo}/releases/download/v${data['version']}/xlmusic-update.json'),
            _Response.redirect('https://release-assets.githubusercontent.com/manifest'),
            _Response([bytes], length: bytes.length),
          ];
          for (final raw in files) {
            final name = raw['name'] as String;
            final android = raw['target'] == 'android-arm64';
            final digestOnly = android || raw['target'] == 'windows-x64';
            final length = digestOnly ? 0 : await File('$directory/$name').length();
            final target = raw['target'] as String;
            final before = GitHubReleaseFeed(
              current: android ? '0.5.1+24' : '0.5.1+19',
              target: target,
            );
            final pending = await _mockHub(
              responses(),
              () => before.latest(null),
            );
            expect(pending!.version, Updates.version.split('+').first);
            if (android) {
              expect(pending.build, greaterThan(24));
              expect(name, 'XLMusic-${pending.version}-${pending.build}-arm64-v8a.apk');
            } else {
              expect(pending.build.toString(), Updates.version.split('+').last);
            }
            expect(pending.name, name);
            expect(pending.notes, isNotEmpty);
            expect(pending.length, length);
            final args = await _mockHub(
              [...responses(), _Response.redirect('https://release-assets.githubusercontent.com/test?sig=test')],
              () => before.installer(pending, null),
              inspect: (client) {
                expect(client.requests.first.$1.path, '/${Updates.repo}/releases/latest/download/xlmusic-update.json');
                expect(client.requests.last.$1.path, '/${Updates.repo}/releases/download/v${pending.version}/$name');
                for (final (url, request) in client.requests) {
                  expect(url.host, isNot('api.github.com'));
                  expect(request.headers.value(HttpHeaders.authorizationHeader), isNull);
                }
              },
            );
            expect(args['url'], 'https://release-assets.githubusercontent.com/test?sig=test');
            expect(args.containsKey('assetId'), isFalse);
            if (digestOnly) {
              expect(args['sha256'], raw['sha256']);
            } else {
              expect(args['signature'], raw['sparkle']['signature']);
            }
            expect(
              await _mockHub(
                responses(),
                () => GitHubReleaseFeed(target: target).latest(_token),
              ),
              isNull,
            );
          }
        });
      }
      test('Android update uses its own signed asset and checks it again before install', () async {
        // The one-time signing seed for this small fixture was discarded.
        final dir = Directory('apps/xl_music/test').existsSync()
            ? 'apps/xl_music/test/fixtures'
            : 'test/fixtures';
        final key = File('$dir/android-update-public.txt')
            .readAsStringSync()
            .trim();
        final signed = File('$dir/signed-android-update.json')
            .readAsStringSync();
        final signedBytes = utf8.encode(signed);
        const name = 'XLMusic-0.6.0-20-arm64-v8a.apk';
        const location = 'https://release-assets.githubusercontent.com/android';
        _Response metadata([String? override]) =>
            _Response([utf8.encode(override ?? signed)]);
        GitHubReleaseFeed android({
          bool private = false,
          String current = '0.5.1+19',
        }) => GitHubReleaseFeed(
          repository: _repository,
          publicKey: key,
          private: private,
          target: 'android-arm64',
          current: current,
        );
        final feed = android();
        final release = await _mockHub([metadata()], () => feed.latest(null));
        expect(release!.name, name);
        expect(release.build, 20);
        expect(release.assetId, isNull);
        expect(release.length, 0);
        expect(release.notes, '安卓模拟更新');
        final installed = await _mockHub(
          [metadata(), _Response.redirect(location)],
          () => feed.installer(release, null),
          inspect: (client) {
            expect(
              client.requests.last.$1.path,
              '/$_repository/releases/download/v0.6.0/$name',
            );
            for (final (_, request) in client.requests) {
              expect(
                request.headers.value(HttpHeaders.authorizationHeader),
                isNull,
              );
            }
          },
        );
        expect(installed, {
          'format': 'apk',
          'build': 20,
          'url': location,
          'length': 0,
          'version': '0.6.0',
          'sha256': release.digest,
        });
        final tampered = signed.replaceFirst('安卓模拟更新', '替换说明');
        await expectLater(
          _mockHub([metadata(tampered)], () => feed.installer(release, null)),
          _issue(UpdateIssue.signature),
        );
        await expectLater(
          _mockHub([
            metadata(),
          ], () => android(current: '0.5.1+20').latest(null)),
          _issue(UpdateIssue.asset),
        );
        await expectLater(
          _mockHub([
            metadata(),
            _Response.redirect('https://example.org/bad'),
          ], () => feed.installer(release, null)),
          _issue(UpdateIssue.asset),
        );
        final private = android(private: true);
        List<_Response> replies() => [
          _json({
            'tag_name': 'v0.6.0',
            'draft': false,
            'prerelease': false,
            'assets': [
              {
                'state': 'uploaded',
                'id': 41,
                'name': 'xlmusic-update.json',
                'size': signedBytes.length,
              },
              {
                'state': 'uploaded',
                'id': 42,
                'name': name,
                'size': 67,
                'digest': 'sha256:${release.digest}',
              },
            ],
          }),
          metadata(),
        ];
        final update = await _mockHub(replies(), () => private.latest(_token));
        expect(update!.assetId, 42);
        final args = await _mockHub(
          [...replies(), _Response.redirect(location)],
          () => private.installer(update, _token),
          inspect: (client) {
            expect(
              client.requests.last.$1.path,
              '/repos/$_repository/releases/assets/42',
            );
            for (final (url, _) in client.requests) {
              expect(url.host, 'api.github.com');
            }
          },
        );
        expect(args, {...installed, 'length': 67});
        expect(args.toString(), isNot(contains(_token)));
      });
      test(
        'a signed Mac-only release is not treated as a bad Android signature',
        () async {
          await expectLater(
            _mockHub(
              _assets(),
              () => _feed(target: 'android-arm64').latest(_token),
            ),
            _issue(UpdateIssue.noRelease),
          );
        },
      );
      test('real Ed25519 verification accepts both architectures and only sends access to GitHub API', () async {
        if (Platform.isMacOS) {
          expect(Updates.target, isIn(['macos-arm64', 'macos-x64']));
        }
        for (final target in ['macos-x64', 'macos-arm64']) {
          final feed = _feed(target: target);
          final release = await _mockHub(
            _assets(
              redirect: 'https://release-assets.githubusercontent.com/demo',
            ),
            () => feed.latest(_token),
            inspect: (c) {
              expect(c.requests.map((r) => r.$1.path), [
                '/repos/$_repository/releases/latest',
                '/repos/$_repository/releases/assets/808',
                '/demo',
              ]);
              expect(
                c.requests[1].$2.headers.value(HttpHeaders.acceptHeader),
                'application/octet-stream',
              );
              for (final (url, request) in c.requests) {
                expect(
                  request.headers.value(HttpHeaders.authorizationHeader),
                  url.host == 'api.github.com' ? 'Bearer $_token' : null,
                );
              }
            },
          );
          expect(release?.notes, '离线测试版');
          expect(release?.build, 20);
          expect(release?.name, 'XLMusic.zip');
          final args = await _mockHub(
            _assets(),
            () => feed.installer(release!, _token),
          );
          expect(
            args.keys,
            unorderedEquals([
              'assetId',
              'length',
              'build',
              'signature',
              'format',
              'version',
            ]),
          );
          expect(args['assetId'], 910);
          expect(args['length'], 15);
          expect(args['format'], 'zip');
          expect(args.toString(), isNot(contains(_token)));
        }
      });
      test('rejects altered notes, bad size or hash and release substitutions after review', () async {
        final feed = _feed();
        await expectLater(
          _mockHub(_assets(corrupt: true), () => feed.latest(_token)),
          _issue(UpdateIssue.signature),
        );
        for (final fixture in [
          _assets(length: 14),
          _assets(digest: 'sha256:wrong'),
        ]) {
          await expectLater(
            _mockHub(fixture, () => feed.latest(_token)),
            _issue(UpdateIssue.asset),
          );
        }
        final release = await _mockHub(_assets(), () => feed.latest(_token));
        await expectLater(
          _mockHub(_assets(id: 911), () => feed.installer(release!, _token)),
          _issue(UpdateIssue.asset),
        );
      });
      test('same or older version has no install action, newer version needs higher build', () async {
        for (final current in ['0.6.0+19', '0.7.0+21']) {
          expect(
            await _mockHub(
              _assets(),
              () => _feed(current: current).latest(_token),
            ),
            isNull,
          );
        }
        await expectLater(
          _mockHub(_assets(), () => _feed(current: '0.5.0+20').latest(_token)),
          _issue(UpdateIssue.asset),
        );
      });
    },
    skip:
        !Platform.environment.containsKey(
              'FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR',
            ) &&
            !Platform.environment.containsKey('XL_TEST_BUNDLE_DIR')
        ? 'Run scripts/xl check to build the native bridge'
        : false,
  );
}
