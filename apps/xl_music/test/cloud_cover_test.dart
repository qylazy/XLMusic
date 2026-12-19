import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/accounts/cloud_cover_url.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/cloud_collection_art.dart';
import 'package:xl_music/src/cloud_cover.dart';
import 'package:xl_music/src/design.dart';

// Deterministic 4x4 synthetic baseline JPEG (no external assets or network).
final Uint8List _validJpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAA'
  'A6ABAAMAAAABAAEAAKACAAQAAAABAAAABKADAAQAAAABAAAABAAAAAD/7QA4UGhvdG9zaG9wIDMu'
  'MAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgABAAEAwEiAAIR'
  'AQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAAB'
  'fQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5'
  'OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeo'
  'qaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMB'
  'AQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYS'
  'QVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNU'
  'VVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5'
  'usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAgICAgICAwICAwQDAwME'
  'BQQEBAQFBwUFBQUFBwgHBwcHBwcICAgICAgICAoKCgoKCgsLCwsLDQ0NDQ0NDQ0NDf/bAEMBAgIC'
  'AwMDBgMDBg0JBwkNDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0NDQ0N'
  'Df/dAAQAAf/aAAwDAQACEQMRAD8A8booor9wP5rP/9k=',
);

// Two 1x1 frames with different colors, encoded as APNG.
final _animatedPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACGFjVEwAAAACAAAAAPONk3AAAAAa'
  'ZmNUTAAAAAAAAAABAAAAAQAAAAAAAAAAAAEAAQAAVirfMQAAAA1JREFUeJxj+M/A8B8ABQAB/4mZ'
  'PR0AAAAaZmNUTAAAAAEAAAABAAAAAQAAAAAAAAAAAAEAAQAAzVk15QAAABFmZEFUAAAAAnicY2D4'
  'z/AfAAQBAf9i5+mcAAAAAElFTkSuQmCC',
);

const _neteaseImagePath = '/AAAAAAAAAAAAAAAAAAAAAA==/109951165432109876.jpg';
final _neteaseImageUrl = Uri.https('p2.music.126.net', _neteaseImagePath);
final _neteaseImage300 = _neteaseImageUrl.replace(query: 'param=300y300');
final _neteaseImage150 = _neteaseImageUrl.replace(query: 'param=150y150');

const _maxCoverBytes = 512 * 1024;

final _qqRawUrl = Uri.parse(
  'http://qpic.y.qq.com/music_cover/AbC_123-xyz/600?n=1',
);
final _qqExpectedUrl = Uri.parse(
  'https://qpic.y.qq.com/music_cover/AbC_123-xyz/300',
);
final _neteaseRawUrl = Uri.parse(
  'http://p1.music.126.net/AbCdEf123456==/109951165432109876.jpg',
);
final _neteaseExpectedUrl = Uri.parse(
  'https://p1.music.126.net/AbCdEf123456==/109951165432109876.jpg?param=300y300',
);
final _neteaseP2RawUrl = Uri.parse(
  'https://p2.music.126.net:443/XyZ_987-/1234567890.jpg?param=300y300',
);
final _neteaseP2ExpectedUrl = Uri.parse(
  'https://p2.music.126.net/XyZ_987-/1234567890.jpg?param=300y300',
);

/// Generates a real decodable PNG offline via `dart:ui` at the requested size.
Future<Uint8List> _encodeSyntheticPng({
  required int width,
  required int height,
  Color color = const Color(0xFF1F7A8C),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint()..color = color;
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    paint,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw StateError('Failed to encode synthetic PNG ($width x $height)');
    }
    return Uint8List.fromList(data.buffer.asUint8List());
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Widget _wrapArt(Widget child) => MaterialApp(
  theme: musicTheme(Brightness.light),
  home: Scaffold(body: Center(child: child)),
);

Future<void> _settleImageWork(
  WidgetTester tester, {
  int rounds = 4,
  Duration wait = const Duration(milliseconds: 25),
}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(wait));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxSteps = 40,
  Duration stepDelay = const Duration(milliseconds: 15),
}) async {
  for (var i = 0; i < maxSteps; i++) {
    await tester.runAsync(() => Future<void>.delayed(stepDelay));
    await tester.pump();
    if (predicate()) return;
  }
}

void _expectSafeAnonymousRequest(_RecordedCoverRequest recorded, Uri expected) {
  expect(recorded.uri, expected);
  expect(recorded.client.autoUncompress, isFalse);
  expect(recorded.client.userAgent, isNull);
  expect(recorded.client.connectionTimeout, const Duration(seconds: 5));
  expect(recorded.client.findProxy, isNotNull);
  expect(recorded.client.findProxy!(expected), 'DIRECT');
  expect(recorded.request.followRedirects, isFalse);
  expect(recorded.request.persistentConnection, isFalse);
  expect(recorded.request.headers.values, {
    'accept': ['image/jpeg, image/png'],
    'accept-encoding': ['identity'],
  });
  expect(recorded.request.headers.values.containsKey('cookie'), isFalse);
  expect(recorded.request.headers.values.containsKey('authorization'), isFalse);
  expect(recorded.request.headers.values.containsKey('referer'), isFalse);
  expect(recorded.request.headers.values.containsKey('user-agent'), isFalse);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Uint8List png16;
  late Uint8List png32Alt;
  late Uint8List png600Square;
  late Uint8List png800Square;
  late Uint8List pngWide601;
  late Uint8List pngTall601;

  setUpAll(() async {
    png16 = await _encodeSyntheticPng(width: 16, height: 16);
    png32Alt = await _encodeSyntheticPng(
      width: 32,
      height: 32,
      color: const Color(0xFFE07A5F),
    );
    png600Square = await _encodeSyntheticPng(
      width: 600,
      height: 600,
      color: const Color(0xFF3D405B),
    );
    png800Square = await _encodeSyntheticPng(width: 800, height: 800);
    pngWide601 = await _encodeSyntheticPng(width: 601, height: 16);
    pngTall601 = await _encodeSyntheticPng(width: 16, height: 601);

    // Sanity check: oversized-dimension fixtures are valid small-byte PNGs.
    expect(png600Square.length, lessThan(_maxCoverBytes));
    expect(pngWide601.length, lessThan(_maxCoverBytes));
    expect(pngTall601.length, lessThan(_maxCoverBytes));
  });

  setUp(() {
    CloudPlaylistArt.defaultLoader = loadCloudCover;
    CloudPlaylistArt.clearCache();
  });

  tearDown(() {
    CloudPlaylistArt.defaultLoader = loadCloudCover;
    CloudPlaylistArt.clearCache();
  });

  group('cloudCoverUrl whitelist and normalization', () {
    test('normalizes valid QQ and NetEase CDN URLs to strict HTTPS', () {
      expect(cloudCoverUrl(AccountPlatform.qq, _qqRawUrl), _qqExpectedUrl);
      expect(
        cloudCoverUrl(
          AccountPlatform.qq,
          'http://QPIC.Y.QQ.COM:80/music_cover/sample_id-01/0',
        ),
        Uri.parse('https://qpic.y.qq.com/music_cover/sample_id-01/300'),
      );
      expect(
        cloudCoverUrl(
          AccountPlatform.qq,
          'https://qpic.y.qq.com:443/music_cover/sample_id-01/300?n=1',
        ),
        Uri.parse('https://qpic.y.qq.com/music_cover/sample_id-01/300'),
      );

      expect(
        cloudCoverUrl(AccountPlatform.netease, _neteaseRawUrl),
        Uri.parse(
          'https://p1.music.126.net/AbCdEf123456==/109951165432109876.jpg',
        ),
      );
      expect(
        cloudCoverUrl(AccountPlatform.netease, _neteaseP2RawUrl),
        Uri.parse('https://p2.music.126.net/XyZ_987-/1234567890.jpg'),
      );
      expect(
        cloudCoverUrl(
          AccountPlatform.netease,
          'http://P2.MUSIC.126.NET:80/abc_123=/42.jpg',
        ),
        Uri.parse('https://p2.music.126.net/abc_123=/42.jpg'),
      );
    });

    test(
      'rejects forged, non-whitelisted, cross-platform, and unsupported URLs',
      () {
        const badQq = <Object?>[
          null,
          42,
          '',
          'https://evil.example/music_cover/abc/300',
          'https://qpic.y.qq.com.evil.example/music_cover/abc/300',
          'https://sub.qpic.y.qq.com/music_cover/abc/300',
          'https://y.gtimg.cn/music/photo_new/T002R300x300M000abc.jpg',
          'https://p1.music.126.net/AbCdEf123456==/109951165432109876.jpg',
          'https://user:pass@qpic.y.qq.com/music_cover/abc/300',
          'https://qpic.y.qq.com:8443/music_cover/abc/300',
          'http://qpic.y.qq.com:443/music_cover/abc/300',
          'https://qpic.y.qq.com:80/music_cover/abc/300',
          'https://qpic.y.qq.com/music_cover/abc/300#fragment',
          'https://qpic.y.qq.com/music_cover/abc/300?n=1&token=secret',
          'https://qpic.y.qq.com/music_cover/abc/300?n=2',
          'https://qpic.y.qq.com/music_cover/../secret/300',
          'https://qpic.y.qq.com/music_cover/abc/0300',
          'https://qpic.y.qq.com/music_cover/abc/10000',
          'file:///music_cover/abc/300',
          'https://qpic.y.qq.com/music_cover/abc /300',
          'https://qpic.y.qq.com/music_cover/abc\n/300',
        ];
        for (final raw in badQq) {
          expect(
            cloudCoverUrl(AccountPlatform.qq, raw),
            isNull,
            reason: 'Expected QQ rejection for $raw',
          );
        }

        final tooLongQq = 'https://qpic.y.qq.com/music_cover/${'a' * 500}/300';
        expect(cloudCoverUrl(AccountPlatform.qq, tooLongQq), isNull);

        const badNetease = <Object?>[
          'https://p3.music.126.net/abc/123.jpg',
          'https://music.126.net/abc/123.jpg',
          'https://p1.music.126.net.evil.example/abc/123.jpg',
          'https://qpic.y.qq.com/music_cover/abc/300',
          'https://token@p1.music.126.net/abc/123.jpg',
          'https://p1.music.126.net:8443/abc/123.jpg',
          'http://p1.music.126.net:443/abc/123.jpg',
          'https://p1.music.126.net/abc/123.jpg#frag',
          'https://p1.music.126.net/abc/123.jpg?param=600y600',
          'https://p1.music.126.net/abc/123.jpg?param=300y300&cookie=1',
          'https://p1.music.126.net/abc/123.png',
          'https://p1.music.126.net/abc/123.svg',
          'https://p1.music.126.net/a/b/123.jpg',
          'https://p1.music.126.net/../123.jpg',
          'https://127.0.0.1/abc/123.jpg',
          'data:image/jpeg;base64,/9j/4AAQ',
        ];
        for (final raw in badNetease) {
          expect(
            cloudCoverUrl(AccountPlatform.netease, raw),
            isNull,
            reason: 'Expected NetEase rejection for $raw',
          );
        }

        for (final platform in [
          AccountPlatform.apple,
          AccountPlatform.spotify,
          AccountPlatform.kugou,
          AccountPlatform.soda,
        ]) {
          expect(cloudCoverUrl(platform, _qqRawUrl), isNull);
          expect(cloudCoverUrl(platform, _neteaseRawUrl), isNull);
        }
      },
    );
  });

  group('loadCloudCover real transport and validation', () {
    test('loads QQ PNG and NetEase JPEG (both image/jpeg and image/jpg) without credentials', () async {
      final harness = _CoverHttpHarness((uri) {
        if (uri == _qqExpectedUrl) {
          return _FakeHttpResponse.bytes(
            png16,
            contentType: 'image/png',
            headers: {'content-encoding': 'IDENTITY'},
          );
        }
        if (uri == _neteaseExpectedUrl) {
          return _FakeHttpResponse.bytes(_validJpeg, contentType: 'image/jpg');
        }
        if (uri == _neteaseP2ExpectedUrl) {
          return _FakeHttpResponse.bytes(_validJpeg, contentType: 'image/jpeg');
        }
        fail('Unexpected URI: $uri');
      });

      await harness.run(() async {
        final qqBytes = await loadCloudCover(
          AccountPlatform.qq,
          _qqRawUrl,
          AccountOperation(),
        );
        expect(qqBytes, isNotNull);
        expect(qqBytes, orderedEquals(png16));

        final neteaseJpgBytes = await loadCloudCover(
          AccountPlatform.netease,
          _neteaseRawUrl,
          AccountOperation(),
        );
        expect(neteaseJpgBytes, isNotNull);
        expect(neteaseJpgBytes, orderedEquals(_validJpeg));

        final neteaseJpegBytes = await loadCloudCover(
          AccountPlatform.netease,
          _neteaseP2RawUrl,
          AccountOperation(),
        );
        expect(neteaseJpegBytes, isNotNull);
        expect(neteaseJpegBytes, orderedEquals(_validJpeg));
      });

      expect(harness.requests, hasLength(3));
      _expectSafeAnonymousRequest(harness.requests[0], _qqExpectedUrl);
      _expectSafeAnonymousRequest(harness.requests[1], _neteaseExpectedUrl);
      _expectSafeAnonymousRequest(harness.requests[2], _neteaseP2ExpectedUrl);
      for (final client in harness.clients) {
        expect(client.closed, isTrue);
        expect(client.forceClosed, isTrue);
      }
    });

    test('accepts uppercase/parameterized image/jpg MIME and rejects invalid bytes under image/jpg', () async {
      // Fake JPEG magic bytes (FF D8 FF ... FF D9) with corrupt interior.
      final fakeMagicJpeg = Uint8List.fromList([
        0xff,
        0xd8,
        0xff,
        0xe0,
        0x00,
        0x01,
        0x02,
        0x03,
        0xff,
        0xd9,
      ]);
      // Truncated JPEG missing EOI marker.
      final truncatedJpeg = _validJpeg.sublist(0, _validJpeg.length - 4);

      final validHarness = _CoverHttpHarness(
        (_) => _FakeHttpResponse.bytes(
          _validJpeg,
          contentType: 'IMAGE/JPG; charset=binary',
        ),
      );
      final ok = await validHarness.run(
        () => loadCloudCover(
          AccountPlatform.netease,
          _neteaseRawUrl,
          AccountOperation(),
        ),
      );
      expect(ok, orderedEquals(_validJpeg));

      final invalidPayloads = <String, Uint8List>{
        'png bytes served as image/jpg': png16,
        'plain text served as image/jpg': Uint8List.fromList(
          utf8.encode('<html>not an image</html>'),
        ),
        'truncated jpeg served as image/jpg': truncatedJpeg,
        'corrupt jpeg with valid magic served as image/jpg': fakeMagicJpeg,
      };

      for (final entry in invalidPayloads.entries) {
        final harness = _CoverHttpHarness(
          (_) => _FakeHttpResponse.bytes(entry.value, contentType: 'image/jpg'),
        );
        final result = await harness.run(
          () => loadCloudCover(
            AccountPlatform.netease,
            _neteaseRawUrl,
            AccountOperation(),
          ),
        );
        expect(result, isNull, reason: 'Should reject ${entry.key}');
        expect(harness.clients.single.closed, isTrue);
      }
    });

    test(
      'allows PNG labeled image/jpg only on verified NetEase image paths',
      () async {
        final harness = _CoverHttpHarness(
          (_) => _FakeHttpResponse.bytes(png16, contentType: 'image/jpg'),
        );
        for (final host in ['p1', 'p2', 'p3', 'p4']) {
          final url = _neteaseImageUrl.replace(host: '$host.music.126.net');
          expect(
            await harness.run(
              () => loadCloudCover(
                AccountPlatform.netease,
                url,
                AccountOperation(),
              ),
            ),
            orderedEquals(png16),
          );
          _expectSafeAnonymousRequest(
            harness.requests.last,
            url.replace(query: 'param=300y300'),
          );
        }
        expect(
          await harness.run(
            () => loadCloudCover(
              AccountPlatform.qq,
              _qqRawUrl,
              AccountOperation(),
            ),
          ),
          isNull,
        );
        expect(harness.requests, hasLength(5));
      },
    );

    test(
      'rejects damaged and animated PNGs even under the CDN MIME exception',
      () async {
        for (final (bytes, mime) in [
          (_animatedPng, 'image/png'),
          (_animatedPng, 'image/jpg'),
          (Uint8List.sublistView(png16, 0, png16.length - 12), 'image/jpg'),
          (png16, 'image/jpeg'),
        ]) {
          final harness = _CoverHttpHarness(
            (_) => _FakeHttpResponse.bytes(bytes, contentType: mime),
          );
          expect(
            await harness.run(
              () => loadCloudCover(
                AccountPlatform.netease,
                _neteaseImageUrl,
                AccountOperation(),
              ),
            ),
            isNull,
          );
          expect(harness.requests, hasLength(1));
        }
      },
    );

    test('rejects redirects, non-200 status, disallowed MIME types, and compressed encodings', () async {
      final cases = <String, _FakeHttpResponse Function()>{
        '301 redirect': () => _FakeHttpResponse.bytes(
          _validJpeg,
          statusCode: HttpStatus.movedPermanently,
          contentType: 'image/jpeg',
          headers: {'location': 'https://p2.music.126.net/a/1.jpg'},
        ),
        '302 redirect': () => _FakeHttpResponse.bytes(
          _validJpeg,
          statusCode: HttpStatus.found,
          contentType: 'image/jpeg',
          headers: {'location': 'https://evil.example/cover.jpg'},
        ),
        '303 redirect': () => _FakeHttpResponse.bytes(
          _validJpeg,
          statusCode: HttpStatus.seeOther,
          contentType: 'image/jpeg',
          headers: {'location': 'https://p2.music.126.net/other/3.jpg'},
        ),
        '307 redirect': () => _FakeHttpResponse.bytes(
          _validJpeg,
          statusCode: HttpStatus.temporaryRedirect,
          contentType: 'image/jpeg',
          headers: {'location': 'https://p1.music.126.net/other/2.jpg'},
        ),
        '308 redirect': () => _FakeHttpResponse.bytes(
          _validJpeg,
          statusCode: HttpStatus.permanentRedirect,
          contentType: 'image/jpeg',
          headers: {'location': 'https://p1.music.126.net/other/4.jpg'},
        ),
        '404 not found': () => _FakeHttpResponse.bytes(
          _validJpeg,
          statusCode: HttpStatus.notFound,
          contentType: 'image/jpeg',
        ),
        '500 server error': () => _FakeHttpResponse.bytes(
          _validJpeg,
          statusCode: HttpStatus.internalServerError,
          contentType: 'image/jpeg',
        ),
        'image/svg+xml': () => _FakeHttpResponse.bytes(
          Uint8List.fromList(utf8.encode('<svg/>')),
          contentType: 'image/svg+xml',
        ),
        'image/webp': () =>
            _FakeHttpResponse.bytes(png16, contentType: 'image/webp'),
        'image/gif': () =>
            _FakeHttpResponse.bytes(png16, contentType: 'image/gif'),
        'image/pjpeg': () =>
            _FakeHttpResponse.bytes(_validJpeg, contentType: 'image/pjpeg'),
        'text/html': () => _FakeHttpResponse.bytes(
          Uint8List.fromList(utf8.encode('<html></html>')),
          contentType: 'text/html',
        ),
        'missing content-type': () => _FakeHttpResponse.bytes(_validJpeg),
        'png MIME with jpeg bytes': () =>
            _FakeHttpResponse.bytes(_validJpeg, contentType: 'image/png'),
        'png MIME with corrupt png magic': () => _FakeHttpResponse.bytes(
          Uint8List.fromList([
            0x89,
            0x50,
            0x4e,
            0x47,
            0x0d,
            0x0a,
            0x1a,
            0x0a,
            1,
            2,
            3,
          ]),
          contentType: 'image/png',
        ),
        'gzip content-encoding': () => _FakeHttpResponse.bytes(
          png16,
          contentType: 'image/png',
          headers: {'content-encoding': 'gzip'},
        ),
        'br content-encoding': () => _FakeHttpResponse.bytes(
          _validJpeg,
          contentType: 'image/jpg',
          headers: {'content-encoding': 'br'},
        ),
      };

      for (final entry in cases.entries) {
        final harness = _CoverHttpHarness((_) => entry.value());
        final result = await harness.run(
          () => loadCloudCover(
            AccountPlatform.netease,
            _neteaseImageUrl,
            AccountOperation(),
          ),
        );
        expect(result, isNull, reason: 'Should reject ${entry.key}');
        // Redirects must never trigger a second request.
        expect(harness.requests, hasLength(1), reason: entry.key);
        expect(harness.clients.single.closed, isTrue);
      }
    });

    test(
      'retries an oversized image once using the smaller official thumbnail',
      () async {
        final cases = [
          (
            AccountPlatform.netease,
            _neteaseImageUrl,
            _neteaseImage300,
            _neteaseImage150,
            _FakeHttpResponse.bytes(pngWide601, contentType: 'image/jpg'),
            'image/jpg',
          ),
          (
            AccountPlatform.qq,
            _qqRawUrl,
            _qqExpectedUrl,
            _qqExpectedUrl.replace(path: '/music_cover/AbC_123-xyz/150'),
            _FakeHttpResponse.stream(
              Stream.value(png16),
              contentLength: _maxCoverBytes + 1,
              contentType: 'image/png',
            ),
            'image/png',
          ),
          (
            AccountPlatform.qq,
            Uri.https(
              'y.qq.com',
              '/music/photo_new/T002R500x500M0000123456789abcd.jpg',
            ),
            Uri.https(
              'y.gtimg.cn',
              '/music/photo_new/T002R300x300M0000123456789abcd.jpg',
            ),
            Uri.https(
              'y.gtimg.cn',
              '/music/photo_new/T002R150x150M0000123456789abcd.jpg',
            ),
            _FakeHttpResponse.stream(
              Stream.value(Uint8List(_maxCoverBytes + 1)),
              contentType: 'image/png',
            ),
            'image/png',
          ),
        ];
        for (final (platform, source, original, smaller, tooLarge, mime)
            in cases) {
          final harness = _CoverHttpHarness((uri) {
            if (uri == original) return tooLarge;
            expect(uri, smaller);
            return _FakeHttpResponse.bytes(png16, contentType: mime);
          });
          expect(
            await harness.run(
              () => loadCloudCover(platform, source, AccountOperation()),
            ),
            orderedEquals(png16),
          );
          expect(harness.requests, hasLength(2));
          _expectSafeAnonymousRequest(harness.requests.first, original);
          _expectSafeAnonymousRequest(harness.requests.last, smaller);
          expect(harness.clients.every((client) => client.forceClosed), isTrue);
        }
      },
    );

    test(
      'cancellation during an oversized download prevents the smaller request',
      () async {
        final operation = AccountOperation();
        final response = _FakeHttpResponse.stream(
          Stream.value(Uint8List(_maxCoverBytes + 1)).map((chunk) {
            operation.cancel();
            return chunk;
          }),
          contentType: 'image/jpg',
        );
        final harness = _CoverHttpHarness((_) => response);
        expect(
          await harness.run(
            () => loadCloudCover(
              AccountPlatform.netease,
              _neteaseImageUrl,
              operation,
            ),
          ),
          isNull,
        );
        expect(response.readStarted.isCompleted, isTrue);
        expect(harness.requests, hasLength(1));
        expect(harness.clients.every((client) => client.forceClosed), isTrue);
      },
    );

    test('rejects zero-length, byte-oversized, and dimension-oversized images while allowing 600x600', () async {
      // Declared contentLength == 0 -> rejected without reading body stream.
      final emptyResponse = _FakeHttpResponse.stream(
        const Stream.empty(),
        contentLength: 0,
        contentType: 'image/png',
      );
      final emptyHarness = _CoverHttpHarness((_) => emptyResponse);
      expect(
        await emptyHarness.run(
          () =>
              loadCloudCover(AccountPlatform.qq, _qqRawUrl, AccountOperation()),
        ),
        isNull,
      );
      expect(emptyResponse.readStarted.isCompleted, isFalse);

      // Declared contentLength > 512 KiB -> rejected before streaming body.
      final declaredTooLarge = _FakeHttpResponse.stream(
        Stream.value(png16),
        contentLength: _maxCoverBytes + 1,
        contentType: 'image/png',
      );
      final declaredHarness = _CoverHttpHarness((_) => declaredTooLarge);
      expect(
        await declaredHarness.run(
          () =>
              loadCloudCover(AccountPlatform.qq, _qqRawUrl, AccountOperation()),
        ),
        isNull,
      );
      expect(declaredTooLarge.readStarted.isCompleted, isFalse);

      // Unknown contentLength (-1) streaming > 512 KiB -> rejected mid-stream.
      final streamedTooLarge = _FakeHttpResponse.stream(
        Stream.fromIterable([
          Uint8List(_maxCoverBytes),
          Uint8List.fromList([1]),
        ]),
        contentLength: -1,
        contentType: 'image/png',
      );
      final streamedHarness = _CoverHttpHarness((_) => streamedTooLarge);
      expect(
        await streamedHarness.run(
          () =>
              loadCloudCover(AccountPlatform.qq, _qqRawUrl, AccountOperation()),
        ),
        isNull,
      );
      expect(streamedTooLarge.readStarted.isCompleted, isTrue);

      // Valid PNG exceeding _maxDimension (601x16 and 16x601) -> rejected.
      for (final oversized in [pngWide601, pngTall601]) {
        final dimHarness = _CoverHttpHarness(
          (_) => _FakeHttpResponse.bytes(oversized, contentType: 'image/png'),
        );
        expect(
          await dimHarness.run(
            () => loadCloudCover(
              AccountPlatform.qq,
              _qqRawUrl,
              AccountOperation(),
            ),
          ),
          isNull,
        );
      }

      // Boundary 600x600 valid PNG within 512 KiB -> accepted.
      final boundaryHarness = _CoverHttpHarness(
        (_) => _FakeHttpResponse.bytes(png600Square, contentType: 'image/png'),
      );
      final accepted = await boundaryHarness.run(
        () => loadCloudCover(AccountPlatform.qq, _qqRawUrl, AccountOperation()),
      );
      expect(accepted, orderedEquals(png600Square));
    });

    test(
      'forged URLs and pre-cancelled operations never create an HttpClient',
      () async {
        final harness = _CoverHttpHarness(
          (_) => fail('No HTTP request should ever be created'),
        );

        await harness.run(() async {
          final forgedCases = <(AccountPlatform, Uri)>[
            (
              AccountPlatform.qq,
              Uri.parse('https://evil.example/music_cover/abc/300'),
            ),
            (
              AccountPlatform.qq,
              Uri.parse('https://user:pass@qpic.y.qq.com/music_cover/abc/300'),
            ),
            (
              AccountPlatform.netease,
              Uri.parse('https://p3.music.126.net/abc/123.jpg'),
            ),
            (
              AccountPlatform.netease,
              Uri.parse('https://p1.music.126.net/abc/123.jpg?param=999y999'),
            ),
            (AccountPlatform.netease, _qqRawUrl),
            (AccountPlatform.qq, _neteaseRawUrl),
            (AccountPlatform.spotify, _neteaseRawUrl),
            (AccountPlatform.kugou, _qqRawUrl),
          ];

          for (final (platform, uri) in forgedCases) {
            expect(
              await loadCloudCover(platform, uri, AccountOperation()),
              isNull,
            );
          }

          final cancelled = AccountOperation()..cancel();
          expect(
            await loadCloudCover(AccountPlatform.qq, _qqRawUrl, cancelled),
            isNull,
          );
        });

        expect(harness.createdCount, 0);
      },
    );

    test('cancel force-closes active request and direct loadCloudCover enforces max 4 concurrent slots', () async {
      final openGates = <Completer<void>>[];
      final harness = _CoverHttpHarness(
        (_) => _FakeHttpResponse.bytes(png16, contentType: 'image/png'),
        onOpen: (_, _) {
          final gate = Completer<void>();
          openGates.add(gate);
          return gate.future;
        },
      );

      await harness.run(() async {
        final ops = List.generate(4, (_) => AccountOperation());
        final futures = <Future<Uint8List?>>[
          for (var i = 0; i < 4; i++)
            loadCloudCover(
              AccountPlatform.qq,
              Uri.parse('https://qpic.y.qq.com/music_cover/slot_$i/300'),
              ops[i],
            ),
        ];

        await Future<void>.delayed(Duration.zero);
        expect(harness.createdCount, 4);
        expect(openGates, hasLength(4));

        // 5th concurrent direct load is dropped before creating HttpClient.
        final fifth = await loadCloudCover(
          AccountPlatform.qq,
          Uri.parse('https://qpic.y.qq.com/music_cover/slot_4/300'),
          AccountOperation(),
        );
        expect(fifth, isNull);
        expect(harness.createdCount, 4);

        // Cancelling slot 0 force-closes its client and frees a slot.
        ops[0].cancel();
        expect(await futures[0], isNull);
        expect(harness.clients[0].closed, isTrue);
        expect(harness.clients[0].forceClosed, isTrue);

        // Now a new call can acquire the freed slot.
        final replacement = loadCloudCover(
          AccountPlatform.qq,
          Uri.parse('https://qpic.y.qq.com/music_cover/slot_5/300'),
          AccountOperation(),
        );
        await Future<void>.delayed(Duration.zero);
        expect(harness.createdCount, 5);

        for (final gate in openGates) {
          if (!gate.isCompleted) gate.complete();
        }

        expect(await futures[1], orderedEquals(png16));
        expect(await futures[2], orderedEquals(png16));
        expect(await futures[3], orderedEquals(png16));
        expect(await replacement, orderedEquals(png16));
      });

      // Cancelling mid-stream while reading body chunks force-closes and cancels subscription.
      final chunks = StreamController<List<int>>();
      var streamCancelled = false;
      chunks.onCancel = () => streamCancelled = true;
      final streamResponse = _FakeHttpResponse.stream(
        chunks.stream,
        contentType: 'image/jpg',
      );
      final streamHarness = _CoverHttpHarness((_) => streamResponse);
      await streamHarness.run(() async {
        final op = AccountOperation();
        final pending = loadCloudCover(
          AccountPlatform.netease,
          _neteaseRawUrl,
          op,
        );
        await streamResponse.readStarted.future;
        chunks.add(_validJpeg.sublist(0, 16));
        await Future<void>.delayed(Duration.zero);
        op.cancel();
        expect(await pending, isNull);
        expect(streamHarness.clients.single.closed, isTrue);
        expect(streamHarness.clients.single.forceClosed, isTrue);
        expect(streamCancelled, isTrue);
      });
      await chunks.close();
    });
  });

  group('CloudPlaylistArt widget offline acceptance', () {
    testWidgets('a cached thumbnail upgrades to HD when the same cover grows', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      final hd = _neteaseImageUrl.replace(query: 'param=800y800');
      final harness = _CoverHttpHarness(
        (uri) => _FakeHttpResponse.bytes(
          uri == hd ? png800Square : png16,
          contentType: 'image/jpg',
        ),
      );
      Widget cover(double size) => _wrapArt(
        CloudPlaylistArt(
          seed: 10,
          platform: AccountPlatform.netease,
          coverUrl: _neteaseImageUrl,
          size: size,
        ),
      );
      Uint8List? shownBytes() {
        final images = tester.widgetList<Image>(find.byType(Image));
        final image = images.firstOrNull?.image;
        if (image is! ResizeImage) return null;
        return (image.imageProvider as MemoryImage).bytes;
      }

      await harness.run(() async {
        await tester.pumpWidget(cover(48));
        await _waitUntil(tester, () => shownBytes() != null);
        expect(shownBytes(), orderedEquals(png16));
        await tester.pumpWidget(cover(330));
        await _waitUntil(
          tester,
          () => shownBytes()?.length == png800Square.length,
        );
        expect(shownBytes(), orderedEquals(png800Square));
        expect(
          (tester.widget<Image>(find.byType(Image)).image as ResizeImage).width,
          660,
        );
        await tester.pumpWidget(cover(48));
        await _waitUntil(tester, () => shownBytes()?.length == png16.length);
        expect(shownBytes(), orderedEquals(png16));
      });
      expect(harness.requests.map((request) => request.uri), [
        _neteaseImage300,
        hd,
      ]);
    });

    testWidgets('missing HD artwork falls back to the same cover thumbnail', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      final hd = _neteaseImageUrl.replace(query: 'param=800y800');
      final harness = _CoverHttpHarness((uri) {
        if (uri == hd) {
          return _FakeHttpResponse.bytes(
            Uint8List(0),
            contentType: 'image/png',
            statusCode: HttpStatus.notFound,
          );
        }
        expect(uri, _neteaseImage300);
        return _FakeHttpResponse.bytes(png16, contentType: 'image/jpg');
      });
      await harness.run(() async {
        await tester.pumpWidget(
          _wrapArt(
            CloudPlaylistArt(
              seed: 11,
              platform: AccountPlatform.netease,
              coverUrl: _neteaseImageUrl,
              size: 320,
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.byType(RawImage).evaluate().isNotEmpty,
        );
        expect(find.byType(RawImage), findsOneWidget);
      });
      expect(harness.requests.map((request) => request.uri), [
        hd,
        _neteaseImage300,
      ]);
    });

    testWidgets(
      'uses anonymous thumbnail and artwork sizes appropriate to the surface',
      (tester) async {
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.resetDevicePixelRatio);
        final spotify = Uri.parse('https://i.scdn.co/image/${'a' * 40}');
        final apple = Uri.parse(
          'https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/a0/fc/89/'
          'a0fc891e-df66-64e1-31ec-cda7b746e295/602772345213.jpg/300x300bb.jpg',
        );
        final items = [
          (AccountPlatform.qq, _qqRawUrl, _qqExpectedUrl, 32.0),
          (AccountPlatform.netease, _neteaseRawUrl, _neteaseExpectedUrl, 64.0),
          (AccountPlatform.spotify, spotify, spotify, 38.0),
          (
            AccountPlatform.apple,
            apple,
            Uri.parse(apple.toString().replaceFirst('300x300', '800x800')),
            200.0,
          ),
        ];
        final harness = _CoverHttpHarness(
          (_) => _FakeHttpResponse.bytes(png16, contentType: 'image/png'),
        );
        await harness.run(() async {
          await tester.pumpWidget(
            _wrapArt(
              Wrap(
                children: [
                  for (final (platform, url, _, size) in items)
                    CloudPlaylistArt(
                      seed: platform.index,
                      platform: platform,
                      coverUrl: url,
                      size: size,
                      showBadge: platform != AccountPlatform.apple,
                    ),
                ],
              ),
            ),
          );
          expect(find.byType(RecordArt), findsNWidgets(4));
          await _waitUntil(
            tester,
            () => find.byType(RawImage).evaluate().length == 4,
          );
          await _settleImageWork(tester);
        });

        expect(harness.requests, hasLength(4));
        expect(find.byType(RecordArt), findsNothing);
        expect(find.byType(Icon), findsOneWidget);
        for (final (platform, url, expected, size) in items) {
          _expectSafeAnonymousRequest(
            harness.requests.singleWhere((r) => r.uri == expected),
            expected,
          );
          final finder = find.byKey(
            ValueKey('cloud_cover_${platform.name}_$url'),
          );
          expect(tester.getSize(finder), Size.square(size));
          final image = tester.widget<Image>(finder);
          expect((image.image as ResizeImage).width, (size * 2).round());
          expect(image.gaplessPlayback, platform == AccountPlatform.apple);
        }
      },
    );

    testWidgets(
      'disabled and missing covers make zero network requests and render RecordArt',
      (tester) async {
        final harness = _CoverHttpHarness(
          (_) => fail('Disabled or missing covers must not touch the network'),
        );

        await harness.run(() async {
          await tester.pumpWidget(
            _wrapArt(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CloudPlaylistArt(
                    seed: 11,
                    platform: AccountPlatform.qq,
                    coverUrl: _qqRawUrl,
                    loadOriginal: false,
                    size: 64,
                  ),
                  const SizedBox(width: 12),
                  const CloudPlaylistArt(
                    seed: 22,
                    platform: AccountPlatform.netease,
                    size: 64,
                  ),
                ],
              ),
            ),
          );
          await _settleImageWork(tester);
        });

        expect(harness.createdCount, 0);
        expect(find.byType(RecordArt), findsNWidgets(2));
        expect(find.byType(Image), findsNothing);
      },
    );

    testWidgets(
      'toggle exposes its state and loads anonymous thumbnails only while enabled',
      (tester) async {
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetDevicePixelRatio);

        final harness = _CoverHttpHarness((uri) {
          if (uri == _qqExpectedUrl) {
            return _FakeHttpResponse.bytes(png16, contentType: 'image/png');
          }
          if (uri == _neteaseExpectedUrl) {
            return _FakeHttpResponse.bytes(
              _validJpeg,
              contentType: 'image/jpg',
            );
          }
          fail('Unexpected URI: $uri');
        });

        await harness.run(() async {
          var enabled = false;
          await tester.pumpWidget(
            _wrapArt(
              StatefulBuilder(
                builder: (context, setState) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CloudCoverToggleButton(
                      enabled: enabled,
                      compact: false,
                      onToggle: () => setState(() => enabled = !enabled),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CloudPlaylistArt(
                          seed: 1,
                          platform: AccountPlatform.qq,
                          coverUrl: _qqRawUrl,
                          loadOriginal: enabled,
                          size: 64,
                        ),
                        const SizedBox(width: 12),
                        CloudPlaylistArt(
                          seed: 2,
                          platform: AccountPlatform.netease,
                          coverUrl: _neteaseRawUrl,
                          loadOriginal: enabled,
                          size: 64,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
          await _settleImageWork(tester);

          // Initially disabled: zero requests and local design sleeves only.
          expect(harness.createdCount, 0);
          expect(find.byType(RecordArt), findsNWidgets(2));
          expect(find.byType(Image), findsNothing);
          expect(find.text('显示原始封面'), findsOneWidget);
          expect(
            tester.getSemantics(find.bySemanticsLabel('原始封面')),
            isSemantics(
              isToggled: false,
              hasToggledState: true,
              hasTapAction: true,
              hint: cloudOriginalCoverTooltip,
            ),
          );

          // Enable via CloudCoverToggleButton -> real loadCloudCover executes.
          await tester.tap(find.byType(CloudCoverToggleButton));
          await tester.pump();
          await _waitUntil(
            tester,
            () => find.byType(Image).evaluate().length == 2,
          );
          await _settleImageWork(tester);

          expect(find.text('关闭原始封面'), findsOneWidget);
          expect(
            tester.getSemantics(find.bySemanticsLabel('原始封面')),
            isSemantics(
              isToggled: true,
              hasTapAction: true,
              hint: cloudOriginalCoverActiveTooltip,
            ),
          );
          expect(harness.requests, hasLength(2));
          final qqReq = harness.requests.singleWhere(
            (r) => r.uri == _qqExpectedUrl,
          );
          final neteaseReq = harness.requests.singleWhere(
            (r) => r.uri == _neteaseExpectedUrl,
          );
          _expectSafeAnonymousRequest(qqReq, _qqExpectedUrl);
          _expectSafeAnonymousRequest(neteaseReq, _neteaseExpectedUrl);

          final qqImageFinder = find.byKey(
            ValueKey('cloud_cover_qq_$_qqRawUrl'),
          );
          final neteaseImageFinder = find.byKey(
            ValueKey('cloud_cover_netease_$_neteaseRawUrl'),
          );
          expect(qqImageFinder, findsOneWidget);
          expect(neteaseImageFinder, findsOneWidget);
          expect(find.byType(RecordArt), findsNothing);

          // Verify bounded decoded width (size 64 * dpr 2.0 = 128).
          final qqImage = tester.widget<Image>(qqImageFinder);
          expect(qqImage.image, isA<ResizeImage>());
          expect((qqImage.image as ResizeImage).width, 128);
          expect(
            (qqImage.image as ResizeImage).imageProvider,
            isA<MemoryImage>(),
          );

          // Turn toggle OFF -> immediately returns to RecordArt with no extra HTTP.
          await tester.tap(find.byType(CloudCoverToggleButton));
          await tester.pump();
          await _settleImageWork(tester);
          expect(find.byType(Image), findsNothing);
          expect(find.byType(RecordArt), findsNWidgets(2));
          expect(harness.requests, hasLength(2));
        });

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'bad responses (redirect, invalid image/jpg, SVG, oversized) safely fall back to RecordArt',
      (tester) async {
        final redirectUrl = Uri.parse(
          'https://p1.music.126.net/redirect_case/1001.jpg',
        );
        final corruptJpgUrl = Uri.parse(
          'https://p1.music.126.net/corrupt_jpg/1002.jpg',
        );
        final svgUrl = Uri.parse(
          'https://qpic.y.qq.com/music_cover/svg_case/300',
        );
        final bigDimUrl = Uri.parse(
          'https://qpic.y.qq.com/music_cover/big_dim/300',
        );
        final bigBytesUrl = Uri.parse(
          'https://qpic.y.qq.com/music_cover/big_bytes/300',
        );

        final harness = _CoverHttpHarness((uri) {
          if (uri.path == '/redirect_case/1001.jpg') {
            return _FakeHttpResponse.bytes(
              _validJpeg,
              statusCode: HttpStatus.found,
              contentType: 'image/jpg',
              headers: {'location': 'https://evil.example/redirect.jpg'},
            );
          }
          if (uri.path == '/corrupt_jpg/1002.jpg') {
            return _FakeHttpResponse.bytes(
              png16, // PNG bytes mislabeled as image/jpg
              contentType: 'image/jpg',
            );
          }
          if (uri.path == '/music_cover/svg_case/300') {
            return _FakeHttpResponse.bytes(
              Uint8List.fromList(utf8.encode('<svg></svg>')),
              contentType: 'image/svg+xml',
            );
          }
          if (uri.path.startsWith('/music_cover/big_dim/')) {
            return _FakeHttpResponse.bytes(
              pngWide601,
              contentType: 'image/png',
            );
          }
          if (uri.path.startsWith('/music_cover/big_bytes/')) {
            return _FakeHttpResponse.stream(
              Stream.value(png16),
              contentLength: _maxCoverBytes + 1,
              contentType: 'image/png',
            );
          }
          fail('Unexpected URI: $uri');
        });

        await harness.run(() async {
          await tester.pumpWidget(
            _wrapArt(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  CloudPlaylistArt(
                    seed: 1,
                    platform: AccountPlatform.netease,
                    coverUrl: redirectUrl,
                    loadOriginal: true,
                    size: 56,
                  ),
                  CloudPlaylistArt(
                    seed: 2,
                    platform: AccountPlatform.netease,
                    coverUrl: corruptJpgUrl,
                    loadOriginal: true,
                    size: 56,
                  ),
                  CloudPlaylistArt(
                    seed: 3,
                    platform: AccountPlatform.qq,
                    coverUrl: svgUrl,
                    loadOriginal: true,
                    size: 56,
                  ),
                  CloudPlaylistArt(
                    seed: 4,
                    platform: AccountPlatform.qq,
                    coverUrl: bigDimUrl,
                    loadOriginal: true,
                    size: 56,
                  ),
                  CloudPlaylistArt(
                    seed: 5,
                    platform: AccountPlatform.qq,
                    coverUrl: bigBytesUrl,
                    loadOriginal: true,
                    size: 56,
                  ),
                ],
              ),
            ),
          );
          await _waitUntil(
            tester,
            () =>
                harness.requests.length == 7 &&
                harness.clients.every((c) => c.closed),
          );
          await _settleImageWork(tester);
        });

        expect(harness.requests, hasLength(7));
        expect(find.byType(Image), findsNothing);
        expect(find.byType(RecordArt), findsNWidgets(5));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'forged and non-whitelisted URLs in CloudPlaylistArt make zero network requests and fall back safely',
      (tester) async {
        final harness = _CoverHttpHarness(
          (_) => fail('Forged or non-whitelisted URL must never touch network'),
        );

        await harness.run(() async {
          await tester.pumpWidget(
            _wrapArt(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  CloudPlaylistArt(
                    seed: 1,
                    platform: AccountPlatform.qq,
                    coverUrl: Uri.parse(
                      'https://evil.example/music_cover/abc/300',
                    ),
                    loadOriginal: true,
                    size: 56,
                  ),
                  CloudPlaylistArt(
                    seed: 2,
                    platform: AccountPlatform.netease,
                    coverUrl: Uri.parse(
                      'https://user:secret@p1.music.126.net/abc/123.jpg',
                    ),
                    loadOriginal: true,
                    size: 56,
                  ),
                  CloudPlaylistArt(
                    seed: 3,
                    platform: AccountPlatform.netease,
                    coverUrl: Uri.parse(
                      'https://p1.music.126.net:8443/abc/123.jpg',
                    ),
                    loadOriginal: true,
                    size: 56,
                  ),
                  CloudPlaylistArt(
                    seed: 4,
                    platform: AccountPlatform.qq,
                    coverUrl: _neteaseRawUrl,
                    loadOriginal: true,
                    size: 56,
                  ),
                  CloudPlaylistArt(
                    seed: 5,
                    platform: AccountPlatform.spotify,
                    coverUrl: _qqRawUrl,
                    loadOriginal: true,
                    size: 56,
                  ),
                ],
              ),
            ),
          );
          await _settleImageWork(tester);
        });

        expect(harness.createdCount, 0);
        expect(find.byType(Image), findsNothing);
        expect(find.byType(RecordArt), findsNWidgets(5));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switching URL, disabling loadOriginal, and disposing widget cancel in-flight HTTP and ignore stale responses',
      (tester) async {
        final urlA = Uri.parse('https://qpic.y.qq.com/music_cover/cover_a/300');
        final urlB = Uri.parse('https://p1.music.126.net/cover_b/2002.jpg');
        final urlC = Uri.parse('https://qpic.y.qq.com/music_cover/cover_c/300');
        final urlD = Uri.parse('https://qpic.y.qq.com/music_cover/cover_d/300');

        final gateA = Completer<void>();
        final gateC = Completer<void>();
        final gateD = Completer<void>();

        final harness = _CoverHttpHarness(
          (uri) {
            if (uri.path == '/music_cover/cover_a/300') {
              return _FakeHttpResponse.bytes(png16, contentType: 'image/png');
            }
            if (uri.path == '/cover_b/2002.jpg') {
              return _FakeHttpResponse.bytes(
                _validJpeg,
                contentType: 'image/jpg',
              );
            }
            if (uri.path == '/music_cover/cover_c/300') {
              return _FakeHttpResponse.bytes(
                png32Alt,
                contentType: 'image/png',
              );
            }
            if (uri.path == '/music_cover/cover_d/300') {
              return _FakeHttpResponse.bytes(png16, contentType: 'image/png');
            }
            fail('Unexpected URI: $uri');
          },
          onOpen: (uri, _) {
            if (uri.path == '/music_cover/cover_a/300') return gateA.future;
            if (uri.path == '/music_cover/cover_c/300') return gateC.future;
            if (uri.path == '/music_cover/cover_d/300') return gateD.future;
            return null;
          },
        );

        await harness.run(() async {
          // 1) Mount cover A -> stays in-flight on gateA.
          await tester.pumpWidget(
            _wrapArt(
              CloudPlaylistArt(
                seed: 10,
                platform: AccountPlatform.qq,
                coverUrl: urlA,
                loadOriginal: true,
                size: 64,
              ),
            ),
          );
          await _waitUntil(tester, () => harness.requests.length == 1);
          expect(harness.clients[0].closed, isFalse);

          // 2) Switch to cover B before A completes -> A is force-closed, B renders.
          await tester.pumpWidget(
            _wrapArt(
              CloudPlaylistArt(
                seed: 10,
                platform: AccountPlatform.netease,
                coverUrl: urlB,
                loadOriginal: true,
                size: 64,
              ),
            ),
          );
          await _waitUntil(
            tester,
            () => find
                .byKey(ValueKey('cloud_cover_netease_$urlB'))
                .evaluate()
                .isNotEmpty,
          );
          expect(harness.clients[0].closed, isTrue);
          expect(harness.clients[0].forceClosed, isTrue);

          // Complete A late -> stale response must be ignored; B stays rendered.
          gateA.complete();
          await _settleImageWork(tester);
          expect(find.byKey(ValueKey('cloud_cover_qq_$urlA')), findsNothing);
          expect(
            find.byKey(ValueKey('cloud_cover_netease_$urlB')),
            findsOneWidget,
          );

          // 3) Switch to cover C, then turn loadOriginal OFF while C is pending.
          await tester.pumpWidget(
            _wrapArt(
              CloudPlaylistArt(
                seed: 10,
                platform: AccountPlatform.qq,
                coverUrl: urlC,
                loadOriginal: true,
                size: 64,
              ),
            ),
          );
          await _waitUntil(tester, () => harness.requests.length == 3);
          final clientC = harness.clients[2];
          expect(clientC.closed, isFalse);

          await tester.pumpWidget(
            _wrapArt(
              CloudPlaylistArt(
                seed: 10,
                platform: AccountPlatform.qq,
                coverUrl: urlC,
                loadOriginal: false,
                size: 64,
              ),
            ),
          );
          await tester.pump();
          expect(clientC.closed, isTrue);
          expect(clientC.forceClosed, isTrue);

          gateC.complete();
          await _settleImageWork(tester);
          expect(find.byType(Image), findsNothing);
          expect(find.byType(RecordArt), findsOneWidget);

          // 4) Mount cover D, then dispose/unmount widget while D is pending.
          await tester.pumpWidget(
            _wrapArt(
              CloudPlaylistArt(
                seed: 10,
                platform: AccountPlatform.qq,
                coverUrl: urlD,
                loadOriginal: true,
                size: 64,
              ),
            ),
          );
          await _waitUntil(tester, () => harness.requests.length == 4);
          final clientD = harness.clients[3];
          expect(clientD.closed, isFalse);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          expect(clientD.closed, isTrue);
          expect(clientD.forceClosed, isTrue);

          gateD.complete();
          await _settleImageWork(tester);
        });

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'shared album artwork survives one row leaving and drops late results after an account change',
      (tester) async {
        final oldCover = Completer<Uint8List?>();
        final newCover = Completer<Uint8List?>();
        var loads = 0;
        var cancelled = 0;
        CloudPlaylistArt.defaultLoader = (_, _, operation) {
          operation.onCancel(() => cancelled++);
          return ++loads == 1 ? oldCover.future : newCover.future;
        };
        Widget rows(int count) => _wrapArt(
          Row(
            children: [
              for (var i = 0; i < count; i++)
                CloudPlaylistArt(
                  seed: i,
                  platform: AccountPlatform.qq,
                  coverUrl: _qqExpectedUrl,
                  size: 36,
                ),
            ],
          ),
        );

        await tester.pumpWidget(rows(2));
        expect(loads, 1);
        await tester.pumpWidget(rows(1));
        expect(cancelled, 0);

        // Reuse the same element and URL for a new account.
        CloudPlaylistArt.clearCache();
        await tester.pumpWidget(rows(1));
        expect(cancelled, 1);
        expect(loads, 2);
        oldCover.complete(png16);
        await tester.pump();
        await tester.pump();
        expect(find.byType(Image), findsNothing);
        expect(find.byType(RecordArt), findsOneWidget);

        newCover.complete(png32Alt);
        await _settleImageWork(tester);
        await tester.pumpWidget(rows(2));
        await _settleImageWork(tester);
        expect(loads, 2);
        expect(find.byType(RawImage), findsNWidgets(2));
        for (final image in tester.widgetList<Image>(find.byType(Image))) {
          final provider = (image.image as ResizeImage).imageProvider;
          expect((provider as MemoryImage).bytes, same(png32Alt));
        }
      },
    );

    testWidgets(
      'multiple covers queue strictly at max 4 concurrent HTTP loads and complete in order',
      (tester) async {
        final gates = <String, Completer<void>>{};
        var active = 0;
        var peakActive = 0;

        final harness = _CoverHttpHarness(
          (uri) {
            final isNetease = uri.host == 'p1.music.126.net';
            return _FakeHttpResponse.bytes(
              isNetease ? _validJpeg : png16,
              contentType: isNetease ? 'image/jpg' : 'image/png',
            );
          },
          onOpen: (uri, _) async {
            active++;
            if (active > peakActive) peakActive = active;
            final gate = gates.putIfAbsent(uri.path, Completer<void>.new);
            try {
              await gate.future;
            } finally {
              active--;
            }
          },
        );

        final items = <(AccountPlatform, Uri)>[
          for (var i = 0; i < 7; i++)
            if (i.isEven)
              (
                AccountPlatform.qq,
                Uri.parse('https://qpic.y.qq.com/music_cover/queue_$i/300'),
              )
            else
              (
                AccountPlatform.netease,
                Uri.parse('https://p1.music.126.net/queue_$i/${3000 + i}.jpg'),
              ),
        ];

        await harness.run(() async {
          await tester.pumpWidget(
            _wrapArt(
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < items.length; i++)
                    CloudPlaylistArt(
                      seed: i + 1,
                      platform: items[i].$1,
                      coverUrl: items[i].$2,
                      loadOriginal: true,
                      size: 52,
                    ),
                ],
              ),
            ),
          );

          // Wait for initial batch: strictly 4 active, 3 waiting in queue.
          await _waitUntil(tester, () => harness.requests.length == 4);
          await _settleImageWork(tester, rounds: 2);
          expect(harness.requests, hasLength(4));
          expect(peakActive, 4);
          expect(find.byType(Image), findsNothing);

          // Release first 2 -> exactly 2 queued items start (total 6 started).
          gates['/music_cover/queue_0/300']!.complete();
          gates['/queue_1/3001.jpg']!.complete();
          await _waitUntil(tester, () => harness.requests.length == 6);
          await _settleImageWork(tester, rounds: 2);
          expect(harness.requests, hasLength(6));
          expect(peakActive, lessThanOrEqualTo(4));

          // Release remaining gates -> 7th item runs and all 7 render Image.
          for (final gate in gates.values) {
            if (!gate.isCompleted) gate.complete();
          }
          await _waitUntil(tester, () => harness.requests.length == 7);
          for (final gate in gates.values) {
            if (!gate.isCompleted) gate.complete();
          }
          await _waitUntil(
            tester,
            () => find.byType(Image).evaluate().length == 7,
          );
          await _settleImageWork(tester);
        });

        expect(peakActive, 4);
        expect(harness.requests, hasLength(7));
        expect(find.byType(Image), findsNWidgets(7));
        expect(find.byType(RecordArt), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cancelling queued covers via unmount or disabling loadOriginal prevents network requests while others continue',
      (tester) async {
        final gates = <String, Completer<void>>{};
        final harness = _CoverHttpHarness(
          (_) => _FakeHttpResponse.bytes(png16, contentType: 'image/png'),
          onOpen: (uri, _) {
            final gate = gates.putIfAbsent(uri.path, Completer<void>.new);
            return gate.future;
          },
        );

        final urls = [
          for (var i = 0; i < 7; i++)
            Uri.parse('https://qpic.y.qq.com/music_cover/qcancel_$i/300'),
        ];

        await harness.run(() async {
          Widget buildRow({
            required bool includeFifth,
            required bool sixthEnabled,
          }) => _wrapArt(
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < urls.length; i++)
                  if (includeFifth || i != 4)
                    CloudPlaylistArt(
                      key: ValueKey('art-$i'),
                      seed: i + 10,
                      platform: AccountPlatform.qq,
                      coverUrl: urls[i],
                      loadOriginal: i == 5 ? sixthEnabled : true,
                      size: 52,
                    ),
              ],
            ),
          );

          await tester.pumpWidget(
            buildRow(includeFifth: true, sixthEnabled: true),
          );
          await _waitUntil(tester, () => harness.requests.length == 4);

          // Unmount index 4 and disable loadOriginal on index 5 while both are queued.
          await tester.pumpWidget(
            buildRow(includeFifth: false, sixthEnabled: false),
          );
          await tester.pump();

          // Complete the first 4 -> index 6 runs; index 4 and 5 must NEVER request.
          for (var i = 0; i < 4; i++) {
            gates['/music_cover/qcancel_$i/300']!.complete();
          }
          await _waitUntil(tester, () => harness.requests.length == 5);
          gates['/music_cover/qcancel_6/300']!.complete();
          await _waitUntil(
            tester,
            () => find.byType(Image).evaluate().length == 5,
          );
          await _settleImageWork(tester);
        });

        final requestedPaths = harness.requests.map((r) => r.uri.path).toList();
        expect(requestedPaths, isNot(contains('/music_cover/qcancel_4/300')));
        expect(requestedPaths, isNot(contains('/music_cover/qcancel_5/300')));
        expect(requestedPaths, contains('/music_cover/qcancel_6/300'));
        expect(harness.requests, hasLength(5));
        expect(find.byType(Image), findsNWidgets(5));
        expect(find.byType(RecordArt), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

typedef _ResponseHandler = _FakeHttpResponse Function(Uri uri);
typedef _OpenHook = Future<void>? Function(Uri uri, _FakeHttpClient client);

final class _RecordedCoverRequest {
  _RecordedCoverRequest({
    required this.uri,
    required this.client,
    required this.request,
  });

  final Uri uri;
  final _FakeHttpClient client;
  final _FakeHttpRequest request;
}

final class _CoverHttpHarness {
  _CoverHttpHarness(this._handler, {this.onOpen});

  final _ResponseHandler _handler;
  final _OpenHook? onOpen;
  final clients = <_FakeHttpClient>[];
  final requests = <_RecordedCoverRequest>[];
  int createdCount = 0;

  Future<T> run<T>(Future<T> Function() body) => HttpOverrides.runZoned(
    body,
    createHttpClient: (context) {
      expect(context, isNull);
      createdCount++;
      final client = _FakeHttpClient(this);
      clients.add(client);
      return client;
    },
  );
}

final class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this._harness);

  final _CoverHttpHarness _harness;
  bool closed = false;
  bool forceClosed = false;

  @override
  bool autoUncompress = true;

  @override
  Duration? connectionTimeout;

  @override
  String? userAgent = 'Dart/test';

  @override
  String Function(Uri)? findProxy;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final request = _FakeHttpRequest(() => _harness._handler(url));
    _harness.requests.add(
      _RecordedCoverRequest(uri: url, client: this, request: request),
    );
    final hook = _harness.onOpen?.call(url, this);
    if (hook != null) {
      await hook;
    }
    if (closed) {
      throw const HttpException('Connection closed');
    }
    return request;
  }

  @override
  void close({bool force = false}) {
    closed = true;
    if (force) forceClosed = true;
  }
}

final class _FakeHttpRequest extends Fake implements HttpClientRequest {
  _FakeHttpRequest(this._buildResponse);

  final _FakeHttpResponse Function() _buildResponse;

  @override
  final _FakeHttpHeaders headers = _FakeHttpHeaders({});

  @override
  bool followRedirects = true;

  @override
  bool persistentConnection = true;

  @override
  Future<HttpClientResponse> close() async => _buildResponse();
}

final class _FakeHttpHeaders extends Fake implements HttpHeaders {
  _FakeHttpHeaders(Map<String, List<String>> initial)
    : values = {
        for (final entry in initial.entries)
          entry.key.toLowerCase(): List<String>.from(entry.value),
      };

  final Map<String, List<String>> values;

  @override
  ContentType? get contentType {
    final raw = value(HttpHeaders.contentTypeHeader);
    if (raw == null) return null;
    return ContentType.parse(raw);
  }

  @override
  String? value(String name) {
    final list = values[name.toLowerCase()];
    if (list == null || list.isEmpty) return null;
    return list.single;
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = [value.toString()];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    values.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  }
}

final class _FakeHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpResponse.bytes(
    Uint8List bytes, {
    int statusCode = HttpStatus.ok,
    int? contentLength,
    String? contentType,
    Map<String, String> headers = const {},
  }) : this.stream(
         Stream<List<int>>.value(bytes),
         statusCode: statusCode,
         contentLength: contentLength ?? bytes.length,
         contentType: contentType,
         headers: headers,
       );

  _FakeHttpResponse.stream(
    this._chunks, {
    this.statusCode = HttpStatus.ok,
    this.contentLength = -1,
    String? contentType,
    Map<String, String> headers = const {},
  }) : headers = _FakeHttpHeaders({
         for (final entry in headers.entries) entry.key: [entry.value],
         if (contentType != null) HttpHeaders.contentTypeHeader: [contentType],
       });

  final Stream<List<int>> _chunks;
  final readStarted = Completer<void>();

  @override
  final _FakeHttpHeaders headers;

  @override
  final int contentLength;

  @override
  final int statusCode;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (!readStarted.isCompleted) {
      readStarted.complete();
    }
    return _chunks.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
