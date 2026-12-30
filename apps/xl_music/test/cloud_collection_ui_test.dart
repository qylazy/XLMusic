import 'dart:ui' show PointerDeviceKind;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/playlist_order.dart';
import 'package:xl_music/src/app_language.dart';
import 'package:xl_music/src/account_page.dart';
import 'package:xl_music/src/accounts.dart' as accounts show AccountPage;
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/accounts/spotify.dart';
import 'package:xl_music/src/cloud_collection.dart';
import 'package:xl_music/src/cloud_cover.dart';
import 'package:xl_music/src/collection_page.dart';
import 'package:xl_music/src/collection_store.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/home.dart';
import 'package:xl_music/src/library.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/representative_art.dart';
import 'package:xl_music/src/sources.dart';
import 'package:xl_music/src/track_art.dart';
import 'package:xl_music/src/unified_music.dart';

import 'cloud_ui_output.dart';

/// Test-only offline synthetic album cover artworks (opaque, rich gradients and
/// distinct geometric motifs rendered via `dart:ui` with zero network access).
final Map<int, Uint8List> _syntheticCovers = <int, Uint8List>{};

Future<Uint8List> _encodeSyntheticCoverPng(
  int variant, {
  int size = 160,
}) async {
  final s = size.toDouble();
  final rect = ui.Rect.fromLTWH(0, 0, s, s);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, rect);
  final paint = ui.Paint()..isAntiAlias = true;

  switch (variant % 6) {
    case 0:
      // Midnight Indigo -> Electric Cyan + Coral Sun + Acoustic Bars
      paint.shader = ui.Gradient.linear(
        ui.Offset.zero,
        ui.Offset(s, s),
        const [Color(0xFF14214A), Color(0xFF1B5DA8), Color(0xFF00B8CC)],
        const [0.0, 0.52, 1.0],
      );
      canvas.drawRect(rect, paint);
      paint.shader = null;

      paint.color = const Color(0xFFFF5E7E);
      canvas.drawCircle(ui.Offset(s * 0.74, s * 0.28), s * 0.20, paint);
      paint.color = const Color(0xFFFFD166);
      canvas.drawCircle(ui.Offset(s * 0.74, s * 0.28), s * 0.09, paint);

      paint.color = const Color(0xFFE8FBFF);
      const bars = [0.24, 0.42, 0.32, 0.52, 0.36, 0.22];
      for (var i = 0; i < bars.length; i++) {
        final bh = s * bars[i];
        final bx = s * (0.14 + i * 0.11);
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(bx, s * 0.84 - bh, s * 0.065, bh),
            ui.Radius.circular(s * 0.03),
          ),
          paint,
        );
      }

    case 1:
      // Warm Sunset Coral -> Golden Apricot + Horizon Arch + Concentric Rings
      paint.shader = ui.Gradient.linear(
        ui.Offset(0, s),
        ui.Offset(s, 0),
        const [Color(0xFFD94436), Color(0xFFF08A3C), Color(0xFFF9D36B)],
        const [0.0, 0.50, 1.0],
      );
      canvas.drawRect(rect, paint);
      paint.shader = null;

      paint.color = const Color(0xFF7B213B);
      canvas.drawCircle(ui.Offset(s * 0.24, s * 0.86), s * 0.44, paint);

      paint
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = s * 0.038
        ..color = const Color(0xFFFFF5E1);
      for (var i = 1; i <= 3; i++) {
        canvas.drawCircle(ui.Offset(s * 0.72, s * 0.34), s * i * 0.11, paint);
      }
      paint
        ..style = ui.PaintingStyle.fill
        ..color = const Color(0xFFFFF5E1);
      canvas.drawCircle(ui.Offset(s * 0.72, s * 0.34), s * 0.055, paint);

    case 2:
      // Deep Emerald -> Turquoise Lagoon + Coastal Triangles + Coral Sun
      paint.shader = ui.Gradient.linear(
        const ui.Offset(0, 0),
        ui.Offset(s, s),
        const [Color(0xFF0A5C48), Color(0xFF149E8E), Color(0xFF78E2C8)],
        const [0.0, 0.55, 1.0],
      );
      canvas.drawRect(rect, paint);
      paint.shader = null;

      paint.color = const Color(0xFFFF785A);
      canvas.drawCircle(ui.Offset(s * 0.26, s * 0.28), s * 0.14, paint);

      final ridgeBack = ui.Path()
        ..moveTo(0, s * 0.86)
        ..lineTo(s * 0.38, s * 0.38)
        ..lineTo(s * 0.76, s * 0.86)
        ..close();
      paint.color = const Color(0xFF0E3F3D);
      canvas.drawPath(ridgeBack, paint);

      final ridgeFront = ui.Path()
        ..moveTo(s * 0.32, s)
        ..lineTo(s * 0.72, s * 0.44)
        ..lineTo(s * 1.08, s)
        ..close();
      paint.color = const Color(0xFFE7FFF8);
      canvas.drawPath(ridgeFront, paint);

    case 3:
      // Royal Violet -> Electric Purple -> Sky Blue + Bauhaus Diamond
      paint.shader = ui.Gradient.linear(
        ui.Offset.zero,
        ui.Offset(s, s),
        const [Color(0xFF3E1887), Color(0xFF7E3AF2), Color(0xFF4CA9FF)],
        const [0.0, 0.50, 1.0],
      );
      canvas.drawRect(rect, paint);
      paint.shader = null;

      final diamond = ui.Path()
        ..moveTo(s * 0.50, s * 0.14)
        ..lineTo(s * 0.84, s * 0.50)
        ..lineTo(s * 0.50, s * 0.86)
        ..lineTo(s * 0.16, s * 0.50)
        ..close();
      paint.color = const Color(0xFFFCD34D);
      canvas.drawPath(diamond, paint);

      paint.color = const Color(0xFF28105C);
      canvas.drawCircle(ui.Offset(s * 0.50, s * 0.50), s * 0.16, paint);
      paint.color = const Color(0xFFF3F0FF);
      canvas.drawCircle(ui.Offset(s * 0.50, s * 0.50), s * 0.06, paint);

    case 4:
      // Crimson Wine -> Vivid Rose -> Peach Gold + Brass Arcs
      paint.shader = ui.Gradient.linear(
        ui.Offset(s, 0),
        ui.Offset(0, s),
        const [Color(0xFF8C1940), Color(0xFFDE4B7B), Color(0xFFF7AE62)],
        const [0.0, 0.55, 1.0],
      );
      canvas.drawRect(rect, paint);
      paint.shader = null;

      paint
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = s * 0.055
        ..color = const Color(0xFFFFF1E6);
      for (var i = 1; i <= 3; i++) {
        final rad = s * (0.16 + i * 0.17);
        canvas.drawArc(
          ui.Rect.fromCircle(center: ui.Offset(0, s), radius: rad),
          -math.pi * 0.5,
          math.pi * 0.5,
          false,
          paint,
        );
      }
      paint
        ..style = ui.PaintingStyle.fill
        ..color = const Color(0xFF34102A);
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(s * 0.58, s * 0.16, s * 0.26, s * 0.26),
          ui.Radius.circular(s * 0.05),
        ),
        paint,
      );

    default:
      // Deep Marine -> Lagoon Teal -> Warm Amber + Diagonal Prism
      paint.shader = ui.Gradient.linear(
        ui.Offset.zero,
        ui.Offset(s, s),
        const [Color(0xFF0E2A47), Color(0xFF1F7A8C), Color(0xFFE9C46A)],
        const [0.0, 0.55, 1.0],
      );
      canvas.drawRect(rect, paint);
      paint.shader = null;

      final prism = ui.Path()
        ..moveTo(s * 0.15, s * 0.80)
        ..lineTo(s * 0.52, s * 0.16)
        ..lineTo(s * 0.86, s * 0.80)
        ..close();
      paint.color = const Color(0xFFF4F1DE);
      canvas.drawPath(prism, paint);
      paint.color = const Color(0xFFE76F51);
      canvas.drawCircle(ui.Offset(s * 0.52, s * 0.58), s * 0.13, paint);
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw StateError(
        'Failed to encode synthetic cover PNG (variant $variant)',
      );
    }
    return Uint8List.fromList(data.buffer.asUint8List());
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<void> _ensureSyntheticCoversReady() async {
  if (_syntheticCovers.length == 6) return;
  for (var i = 0; i < 6; i++) {
    _syntheticCovers[i] = await _encodeSyntheticCoverPng(i);
  }
}

Uint8List _syntheticCover(int variant) => _syntheticCovers[variant % 6]!;

Uint8List _coverForUrl(Uri url) {
  final path = url.path;
  if (path.endsWith('/r1.jpg')) return _syntheticCover(0);
  if (path.endsWith('/r2.jpg')) return _syntheticCover(1);
  if (path.endsWith('/r3.jpg')) return _syntheticCover(2);
  if (path.endsWith('/code.jpg')) return _syntheticCover(3);
  if (path.endsWith('/jazz.jpg')) return _syntheticCover(4);
  if (path.contains('fast_b')) return _syntheticCover(1);
  if (path.contains('slow_a')) return _syntheticCover(0);
  return _syntheticCover(path.hashCode.abs());
}

const _validSpotifyClientId = '0123456789abcdef0123456789abcdef';

String? _resolvedReviewDir() {
  final dir = Platform.environment['XL_CLOUD_REVIEW_DIR']?.trim();
  if (dir != null && dir.isNotEmpty) return dir;
  final frameDir = Platform.environment['XL_FRAME_DIR']?.trim();
  if (frameDir != null && frameDir.isNotEmpty) return frameDir;
  return null;
}

Future<void> _loadReviewFonts() async {
  Future<void> register(String family, File file) async {
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }

  final cjkOverride = Platform.environment['XL_CJK_FONT']?.trim();
  final chinese = File(
    cjkOverride != null && cjkOverride.isNotEmpty
        ? cjkOverride
        : '/System/Library/Fonts/STHeiti Light.ttc',
  );
  final latin = File('/System/Library/Fonts/SFNS.ttf');
  for (final family in [
    'Roboto',
    'Ahem',
    'FlutterTest',
    '.AppleSystemUIFont',
    'SF Pro Text',
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
  ]) {
    await register(family, chinese);
    await register(family, latin);
  }
  await register('PingFang SC', chinese);
  await register('PingFang SC', latin);
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

LibraryTrack _localTrack(int n, {String? title}) => LibraryTrack(
  path: '/music/local_$n.flac',
  title: title ?? '本地曲目 $n',
  artist: '本地歌手',
  album: '本地专辑',
  durationMs: 195000,
);

class _MemoryLibrary implements Library {
  _MemoryLibrary(List<LibraryTrack> initial) : files = [...initial];
  final List<LibraryTrack> files;

  @override
  Future<int?> pick({required bool folder}) async => 0;

  @override
  Future<void> remove(LibraryTrack track) async {
    files.removeWhere((t) => t.path == track.path);
  }

  @override
  Future<List<LibraryTrack>> search(
    String query,
    int offset,
    int limit,
  ) async => files.skip(offset).take(limit).toList();
}

class _TestDeck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = List.unmodifiable(items);
    index = start;
    playing = items.isNotEmpty;
    if (items.isNotEmpty) {
      duration = Duration(milliseconds: current!.durationMs);
    }
    notifyListeners();
  }

  @override
  Future<void> jump(int target) async {
    index = target;
    notifyListeners();
  }

  @override
  Future<void> toggle() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async => position.value = value;

  @override
  Future<void> setVolume(double value) async {
    volume = value;
    notifyListeners();
  }
}

final class _FullQrProvider
    implements QrAccountProvider, QrLikesProvider, QrRecommendationsProvider {
  _FullQrProvider({
    required this.profileValue,
    required this.onPlaylists,
    required this.onTracks,
    required this.onLikes,
    required this.onRecommendations,
    this.hosts = const ['music.163.com'],
  });

  AccountProfile profileValue;
  @override
  final Map<String, String> methods = const {'app': 'App 扫码'};
  @override
  final List<String> hosts;

  Future<accounts.AccountPage> Function(int offset, int limit) onPlaylists;
  Future<accounts.AccountPage> Function(
    String playlistId,
    int offset,
    int limit,
  )
  onTracks;
  Future<accounts.AccountPage> Function(int offset, int limit) onLikes;
  Future<accounts.AccountPage> Function(int offset, int limit)
  onRecommendations;

  @override
  Future<QrChallenge> start(String method, AccountOperation op) async =>
      const QrChallenge(
        session: 's1',
        data: 'https://example.com/qr',
        interval: Duration(milliseconds: 10),
      );

  @override
  Future<QrPoll> poll(QrChallenge challenge, AccountOperation op) async =>
      const QrPoll(QrPhase.confirmed, credential: 'cred-1');

  @override
  Future<AccountProfile> profile(
    String credential,
    AccountOperation op,
  ) async => profileValue;

  @override
  Future<accounts.AccountPage> page(
    String credential,
    String? playlistId,
    int offset,
    int limit,
    AccountOperation op,
  ) => playlistId == null
      ? onPlaylists(offset, limit)
      : onTracks(playlistId, offset, limit);

  @override
  Future<accounts.AccountPage> likes(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => onLikes(offset, limit);

  @override
  Future<accounts.AccountPage> recommendations(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => onRecommendations(offset, limit);
}

final class _ListeningProvider extends _FullQrProvider
    implements QrDailyProvider, QrStreamProvider, QrFavoriteProvider {
  _ListeningProvider({
    required super.profileValue,
    required super.onPlaylists,
    required super.onTracks,
    required super.onLikes,
    required super.onRecommendations,
    required this.onDaily,
    super.hosts,
  });

  final Future<accounts.AccountPage> Function(int offset, int limit) onDaily;
  final requestedIds = <String>[];
  final favoriteWrites = <(String, bool)>[];

  @override
  Future<void> setFavorite(
    String credential,
    String trackId,
    bool favorite,
    AccountOperation op,
  ) async {
    favoriteWrites.add((trackId, favorite));
  }

  @override
  Future<accounts.AccountPage> daily(
    String credential,
    int offset,
    int limit,
    AccountOperation op,
  ) => onDaily(offset, limit);

  @override
  Future<Uri> streamUri(
    String credential,
    String trackId,
    AccountOperation op,
  ) async {
    requestedIds.add(trackId);
    throw const AccountException(
      AccountErrorCode.forbidden,
      'cookie=secret-value',
    );
  }
}

final class _FakeSpotifyCallback implements SpotifyCallback {
  _FakeSpotifyCallback(this.codeValue);
  final String codeValue;

  @override
  Uri get redirectUri => Uri.parse('http://127.0.0.1:43210/callback');

  @override
  Future<String> get code => Future.value(codeValue);

  @override
  Future<void> close() async {}
}

Widget _wrapHome({
  required Library library,
  required Deck deck,
  required AccountController accountsController,
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  GlobalKey? boundaryKey,
  ValueNotifier<bool>? largeEnglish,
}) {
  Widget app = MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: musicTheme(brightness),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(disableAnimations: disableAnimations),
      child: inner!,
    ),
    home: Home(
      library: library,
      deck: deck,
      sources: SourceStore(Directory.systemTemp),
      lyricProviders: const <LyricProvider>[],
      accounts: accountsController,
    ),
  );
  if (largeEnglish != null) {
    app = ValueListenableBuilder<bool>(
      valueListenable: largeEnglish,
      child: app,
      builder: (context, english, child) => MediaQuery(
        data: MediaQueryData.fromView(View.of(context))
            .copyWith(textScaler: TextScaler.linear(english ? 1.18 : 1)),
        child: AppLanguageScope(
          language: english ? AppLanguage.english : AppLanguage.chinese,
          child: child!,
        ),
      ),
    );
  }
  if (boundaryKey != null) {
    app = RepaintBoundary(key: boundaryKey, child: app);
  }
  return app;
}

Future<void> _authorizeQr(
  WidgetTester tester,
  AccountController controller,
  AccountPlatform platform,
) async {
  await controller.install(platform);
  await controller.setEnabled(platform, true);
  unawaited(controller.startQrLogin(platform));
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (controller.state(platform).authorized) break;
  }
  expect(controller.state(platform).authorized, isTrue);
}

Future<void> _authorizeSpotify(AccountController controller) async {
  await controller.install(AccountPlatform.spotify);
  await controller.setSpotifyClientId(_validSpotifyClientId);
  await controller.setEnabled(AccountPlatform.spotify, true);
  await controller.login(AccountPlatform.spotify);
  expect(controller.state(AccountPlatform.spotify).authorized, isTrue);
}

Future<void> _dragPlaylistItem(
  WidgetTester tester,
  Finder from,
  Finder to,
) async {
  final gesture = await tester.startGesture(tester.getCenter(from));
  await tester.pump(const Duration(milliseconds: 550));
  await gesture.moveTo(tester.getCenter(to));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> _pumpCloudIdle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 40));
  await tester.pumpAndSettle();
}

/// Waits for native async decoding of all mounted `CloudPlaylistArt` images
/// and settles the fade-in transition so decoded frames are fully painted
/// before capturing or inspecting pixels.
Future<void> _settleOriginalCovers(
  WidgetTester tester, {
  int? expectedReady,
  int maxSteps = 40,
}) async {
  final coverImages = find.descendant(
    of: find.byType(CloudPlaylistArt),
    matching: find.byType(Image),
  );
  final coverRawImages = find.descendant(
    of: find.byType(CloudPlaylistArt),
    matching: find.byType(RawImage),
  );

  for (var i = 0; i < maxSteps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump();
    final imageCount = coverImages.evaluate().length;
    final rawWidgets = tester.widgetList<RawImage>(coverRawImages).toList();
    final readyCount = rawWidgets.where((r) => r.image != null).length;
    final matchesExpected = expectedReady == null
        ? readyCount > 0
        : readyCount >= expectedReady;
    if (imageCount > 0 && readyCount == imageCount && matchesExpected) {
      break;
    }
  }
  await tester.pumpAndSettle();
  if (expectedReady != null) {
    final readyCount = tester
        .widgetList<RawImage>(coverRawImages)
        .where((r) => r.image != null)
        .length;
    expect(readyCount, expectedReady);
  }
}

/// Samples rendered RGBA pixels inside each expected cover rect of [rendered]
/// to prove covers are opaque, vividly patterned (never blank light/dark gray),
/// and visually distinct across URLs.
Future<void> _verifyRenderedCoverPixels(
  WidgetTester tester,
  ui.Image rendered, {
  required GlobalKey boundaryKey,
  required double pixelRatio,
  required List<String> expectedCoverUrls,
  required String contextLabel,
}) async {
  final rgba = await tester.runAsync(
    () => rendered.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  expect(rgba, isNotNull, reason: '$contextLabel: raw RGBA must be readable');
  final bytes = rgba!.buffer.asUint8List();
  final imgW = rendered.width;
  final imgH = rendered.height;
  expect(imgW, greaterThan(0), reason: '$contextLabel: image width > 0');
  expect(imgH, greaterThan(0), reason: '$contextLabel: image height > 0');

  final boundaryOrigin = tester.getRect(find.byKey(boundaryKey)).topLeft;
  final coverAverages = <(double, double, double)>[];

  for (final url in expectedCoverUrls) {
    final imgFinder = find.byKey(ValueKey('cloud_cover_netease_$url'));
    expect(
      imgFinder,
      findsOneWidget,
      reason: '$contextLabel: cover Image missing for $url',
    );
    final rawFinder = find.descendant(
      of: imgFinder,
      matching: find.byType(RawImage),
    );
    expect(
      rawFinder,
      findsOneWidget,
      reason: '$contextLabel: decoded RawImage missing for $url',
    );
    expect(
      tester.widget<RawImage>(rawFinder).image,
      isNotNull,
      reason: '$contextLabel: ui.Image not decoded for $url',
    );
    expect(
      find.descendant(of: imgFinder, matching: find.byType(RecordArt)),
      findsNothing,
      reason:
          '$contextLabel: design sleeve should be replaced after fade for $url',
    );

    final rect = tester.getRect(imgFinder).shift(-boundaryOrigin);
    // Sample interior artwork area while staying clear of rounded corners and
    // the bottom-right platform badge.
    final x0 = ((rect.left + rect.width * 0.14) * pixelRatio).round().clamp(
      0,
      imgW - 1,
    );
    final x1 = ((rect.left + rect.width * 0.86) * pixelRatio).round().clamp(
      x0 + 1,
      imgW,
    );
    final y0 = ((rect.top + rect.height * 0.14) * pixelRatio).round().clamp(
      0,
      imgH - 1,
    );
    final y1 = ((rect.top + rect.height * 0.62) * pixelRatio).round().clamp(
      y0 + 1,
      imgH,
    );

    var total = 0;
    var chromatic = 0;
    var sumR = 0.0;
    var sumG = 0.0;
    var sumB = 0.0;
    final quantizedBuckets = <int>{};

    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        final idx = (y * imgW + x) * 4;
        final r = bytes[idx];
        final g = bytes[idx + 1];
        final b = bytes[idx + 2];
        final a = bytes[idx + 3];
        expect(
          a,
          255,
          reason: '$contextLabel: pixel ($x,$y) in $url must be opaque',
        );
        total++;
        sumR += r;
        sumG += g;
        sumB += b;
        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        if (maxC - minC >= 35) {
          chromatic++;
        }
        quantizedBuckets.add(((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5));
      }
    }

    expect(total, greaterThan(64), reason: '$contextLabel: sampled pixels');
    expect(
      chromatic / total,
      greaterThan(0.50),
      reason:
          '$contextLabel: cover $url must render colorful pixels, not blank gray',
    );
    expect(
      quantizedBuckets.length,
      greaterThanOrEqualTo(4),
      reason:
          '$contextLabel: cover $url must show patterned gradient/geometry, not a flat fill',
    );
    coverAverages.add((sumR / total, sumG / total, sumB / total));
  }

  for (var i = 0; i < coverAverages.length; i++) {
    for (var j = i + 1; j < coverAverages.length; j++) {
      final (r1, g1, b1) = coverAverages[i];
      final (r2, g2, b2) = coverAverages[j];
      final dist = (r1 - r2).abs() + (g1 - g2).abs() + (b1 - b2).abs();
      expect(
        dist,
        greaterThan(60),
        reason:
            '$contextLabel: covers ${expectedCoverUrls[i]} and ${expectedCoverUrls[j]} should have distinct color palettes',
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final reviewDir = _resolvedReviewDir();
  final explicitCjkFont = Platform.environment['XL_CJK_FONT']?.trim();

  setUpAll(() async {
    await _ensureSyntheticCoversReady();
    if (!Platform.isMacOS) return;
    if (reviewDir == null &&
        (explicitCjkFont == null || explicitCjkFont.isEmpty)) {
      return;
    }
    await _loadReviewFonts();
  });

  setUp(() {
    CloudPlaylistArt.defaultLoader = (platform, url, operation) async => null;
  });

  tearDown(() {
    CloudPlaylistArt.defaultLoader = loadCloudCover;
    CloudPlaylistArt.clearCache();
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'playlist hover moves a single droplet, reduced motion $reduced',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: musicTheme(),
            home: Scaffold(
              body: Center(
                child: MediaQuery(
                  data: MediaQueryData(disableAnimations: reduced),
                  child: PlaylistViewModeBar(
                    mode: PlaylistViewMode.cloudPlaylists,
                    modes: PlaylistViewMode.values,
                    localCount: 1,
                    compact: false,
                    order: PlaylistOrder('tabs', const [], (_, _) {}),
                    onSelect: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final drop = find.byKey(const ValueKey('playlist-mode-droplet'));
        final current = find.byKey(const ValueKey('playlist-mode-cloud'));
        final local = find.byKey(const ValueKey('playlist-mode-local'));
        expect(drop, findsOneWidget);
        expect(tester.getRect(drop), tester.getRect(current));

        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: tester.getCenter(local));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 65));
        expect(drop, findsOneWidget);
        if (!reduced) {
          final moving = tester.getRect(drop);
          expect(moving.center.dx, greaterThan(tester.getCenter(current).dx));
          expect(moving.center.dx, lessThan(tester.getCenter(local).dx));
          expect(moving.width, greaterThan(tester.getSize(local).width));
        }
        await tester.pumpAndSettle();
        expect(tester.getRect(drop), tester.getRect(local));

        await pointer.removePointer();
        await tester.pumpAndSettle();
        expect(drop, findsOneWidget);
        expect(tester.getRect(drop), tester.getRect(current));
      },
    );
  }

  test(
    'playlist cards fit two rows and half of the third in the visible area',
    () {
      for (final size in const [
        Size(480, 130),
        Size(1000, 310),
        Size(1560, 590),
      ]) {
        final grid = playlistGrid(
          BoxConstraints.tight(size),
          wide: size.width > 800,
        );
        expect(
          grid.mainAxisExtent! * 2.5 + grid.mainAxisSpacing * 2,
          lessThanOrEqualTo(size.height + .001),
        );
      }
    },
  );

  testWidgets('Daily mix aligns play and pause across sources', (tester) async {
    final position = ValueNotifier(Duration.zero);
    addTearDown(position.dispose);
    for (final wide in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(
            body: Column(
              children: [
                CloudTrackRow(
                  index: 0,
                  item: const AccountItem('test', 'Test', 'Singer'),
                  platform: AccountPlatform.qq,
                  wide: wide,
                  canPlay: true,
                  loadOriginalCover: false,
                  isWeb: false,
                  busy: false,
                  unified: true,
                  playLast: true,
                  onPlay: () {},
                ),
                CollectionTrackRow(
                  index: 1,
                  track: _localTrack(1),
                  wide: wide,
                  active: true,
                  playing: true,
                  position: position,
                  favorite: false,
                  onToggleFavorite: () {},
                  onPlayNext: () {},
                  onTogglePlayback: () {},
                  onTap: () {},
                  alignActions: true,
                  showPlayButton: true,
                  playLast: true,
                ),
              ],
            ),
          ),
        ),
      );
      final buttons = find.byType(TrackPlayGlyph);
      expect(buttons, findsNWidgets(2));
      expect(
        tester.getCenter(buttons.first).dx,
        tester.getCenter(buttons.last).dx,
      );
      expect(tester.getSize(buttons.first), tester.getSize(buttons.last));
    }
  });

  testWidgets(
    'Row hover switches without a fade, and Enter and Space activate the focused row',
    (tester) async {
      final position = ValueNotifier(Duration.zero);
      addTearDown(position.dispose);
      final played = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(
            body: Column(
              children: [
                for (var i = 0; i < 2; i++)
                  CollectionTrackRow(
                    index: i,
                    track: _localTrack(i),
                    wide: true,
                    active: i == 0,
                    playing: false,
                    position: position,
                    favorite: false,
                    onToggleFavorite: null,
                    onTap: () => played.add(i),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rows = find.byType(CollectionTrackRow);
      Color? background(int i) {
        final box = tester.widget<Container>(
          find
              .descendant(of: rows.at(i), matching: find.byType(Container))
              .first,
        );
        return (box.decoration! as BoxDecoration).color;
      }

      final activeBackground = background(0);
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(rows.first));
      await tester.pump();
      expect(background(0), isNot(activeBackground));
      expect(background(1), Colors.transparent);
      await mouse.moveTo(tester.getCenter(rows.last));
      await tester.pump();
      expect(background(0), activeBackground);
      expect(background(1), isNot(Colors.transparent));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(played, [0, 0]);
    },
  );

  testWidgets(
    'Album and artist artwork reuse a later track without overwriting a miss',
    (tester) async {
      final previous = TrackArt.defaultLoader;
      TrackArt.clearCache();
      addTearDown(() {
        TrackArt.defaultLoader = previous;
        TrackArt.clearCache();
      });
      final tracks = [_localTrack(1), _localTrack(2), _localTrack(3)];
      final reads = <String>[];
      TrackArt.defaultLoader = (track) async {
        reads.add(track.path);
        return track == tracks[1] ? _syntheticCovers.values.first : null;
      };
      for (final circular in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: musicTheme(),
            home: Scaffold(
              body: Center(
                child: RepresentativeArt(
                  key: ValueKey(circular),
                  tracks: tracks,
                  size: 100,
                  circular: circular,
                  elevated: false,
                ),
              ),
            ),
          ),
        );
        if (circular) {
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (find.byType(Image).evaluate().isEmpty &&
                DateTime.now().isBefore(deadline)) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              await tester.pump();
            }
          });
        }
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);
        expect(TrackArt.peekCached(tracks[0].path), isNull);
        expect(reads, [tracks[0].path, tracks[1].path]);
      }
    },
  );

  testWidgets(
    'History shows local and cloud entries and supports pause, delete and clear',
    (tester) async {
      final deck = _TestDeck();
      addTearDown(deck.dispose);
      final local = _localTrack(1);
      final identity = 'a' * 64;
      final store = CollectionStore(
        null,
        deck,
        _MemoryLibrary([local]),
        historyAccount: (_) => identity,
      );
      addTearDown(store.dispose);
      await store.load();
      const cloud = CloudMusicRow((
        platform: AccountPlatform.qq,
        web: false,
      ), AccountItem('abc', '远方', '山谷'));
      final online = TransientTrack(
        owner: Object(),
        title: cloud.title,
        artist: cloud.artist,
        resolve: (_) => throw StateError('The test does not resolve audio'),
        historyAccount: identity,
        musicRow: cloud,
      );
      for (final track in [local, online]) {
        await deck.open([track], 0);
        for (final time in [0, 100, 200]) {
          await deck.seek(Duration(milliseconds: time));
        }
      }
      await store.refresh();
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(),
          home: Scaffold(
            body: CollectionPage(
              section: CollectionSection.history,
              store: store,
              deck: deck,
              wide: true,
              lowHeight: false,
              onPlayTracks: deck.open,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(cloud.title), findsOneWidget);
      expect(find.text(local.title), findsOneWidget);
      expect(find.byTooltip('QQ 音乐'), findsOneWidget);
      expect(find.byTooltip('本地音乐'), findsOneWidget);
      expect(find.byType(CollectionTrackRow), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byKey(ValueKey('hist_${cloud.key}')),
          matching: find.image(
            const AssetImage('assets/platforms/qq-music.png'),
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(Switch), findsNothing);
      await store.setHistoryEnabled(false);
      await tester.pumpAndSettle();
      expect(store.historyEnabled, isFalse);
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey('hist_${cloud.key}')),
          matching: find.byTooltip('删除此条记录'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(cloud.title), findsNothing);
      expect(find.text(local.title), findsOneWidget);
      await tester.tap(find.text('清空记录'));
      await tester.pumpAndSettle();
      expect(store.historyRows, isEmpty);
      expect(find.text('已关闭播放历史记录'), findsOneWidget);
    },
  );

  testWidgets(
    'Signed-out keeps pure local experience; signed-in surfaces account identity, sidebar cloud hint, local switch, read-only vs playback control, pagination, empty/error retry',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final secrets = <String, String>{};
      final spotifyPlayed = <String>[];
      var neteaseLikesCalls = 0;
      var failFirstNeteaseLikes = true;
      var failFirstNeteasePlaylists = true;
      var emptyNeteasePlaylists = true;

      final neteaseProvider = _FullQrProvider(
        profileValue: const AccountProfile('ne-1', '林深听众'),
        onLikes: (offset, limit) async {
          neteaseLikesCalls++;
          if (failFirstNeteaseLikes) {
            failFirstNeteaseLikes = false;
            throw const AccountException(AccountErrorCode.network, '网络暂时不可用');
          }
          if (offset == 0) {
            return accounts.AccountPage([
              const AccountItem('ne-like-1', '夜航星', '不才 · 单曲'),
              const AccountItem('ne-like-2', '海屿你', '林深 · 海洋'),
            ], 2);
          }
          return accounts.AccountPage([
            const AccountItem('ne-like-3', '星河回响', '雾岚乐队'),
          ], null);
        },
        onPlaylists: (offset, limit) async {
          if (failFirstNeteasePlaylists) {
            failFirstNeteasePlaylists = false;
            throw const AccountException(AccountErrorCode.network, '歌单读取失败');
          }
          if (emptyNeteasePlaylists) {
            return accounts.AccountPage(const [], null);
          }
          return accounts.AccountPage([
            AccountItem(
              'ne-pl-1',
              '深夜雨声集',
              '24 首',
              coverUrl: Uri.parse('https://p1.music.126.net/rain.jpg'),
            ),
          ], null);
        },
        onTracks: (playlistId, offset, limit) async => accounts.AccountPage([
          const AccountItem('ne-tr-1', '雨滴序曲', '雨林室内乐'),
        ], null),
        onRecommendations: (offset, limit) async => accounts.AccountPage(
          [
            AccountItem(
              'ne-rec-1',
              '私人雷达 · 轻电子',
              '每日更新',
              coverUrl: Uri.parse('https://p2.music.126.net/radar.jpg'),
            ),
          ],
          null,
          personalized: true,
        ),
      );

      final controller = AccountController.withDependencies(
        clock: () => DateTime.utc(2026, 12, 18, 11, 0),
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            case 'openExternal':
              return null;
            default:
              return null;
          }
        },
        qrProviders: {AccountPlatform.netease: neteaseProvider},
        spotifyCallback: (state, timeout) async =>
            _FakeSpotifyCallback('code-sp'),
        spotifyTransport: (request, op) async {
          final path = request.uri.path;
          if (path == '/api/token') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'access_token': 'acc-sp',
                'token_type': 'Bearer',
                'expires_in': 3600,
                'refresh_token': 'ref-sp',
                'scope': spotifyScopes.join(' '),
              }),
            );
          }
          if (path == '/v1/me') {
            return SpotifyResponse(
              200,
              body: jsonEncode({'id': 'sp-1', 'display_name': '星岚听众'}),
            );
          }
          if (path == '/v1/me/tracks') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'items': [
                  {
                    'track': {
                      'id': 'spTr1',
                      'name': 'Daylight Drift',
                      'type': 'track',
                      'artists': [
                        {'name': 'Nordic Waves'},
                      ],
                    },
                  },
                ],
                'next': null,
              }),
            );
          }
          if (path == '/v1/me/playlists') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'items': [
                  {
                    'id': 'spPl1',
                    'name': 'Focus Flow',
                    'owner': {'display_name': '星岚听众'},
                  },
                ],
                'next': null,
              }),
            );
          }
          if (path == '/v1/me/player/devices') {
            return SpotifyResponse(
              200,
              body: jsonEncode({
                'devices': [
                  {
                    'id': 'devMac1',
                    'name': 'MacBook Pro',
                    'type': 'Computer',
                    'is_active': true,
                    'is_restricted': false,
                    'is_private_session': false,
                  },
                ],
              }),
            );
          }
          if (path == '/v1/me/player/play') {
            spotifyPlayed.add(request.body ?? '');
            return const SpotifyResponse(204);
          }
          return const SpotifyResponse(200, body: '{}');
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      final library = _MemoryLibrary([_localTrack(1, title: '本地晨风')]);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(
        _wrapHome(library: library, deck: deck, accountsController: controller),
      );
      await tester.pumpAndSettle();

      // 1. Signed-out: pure local Favorites & Playlists experience
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await tester.pumpAndSettle();
      expect(find.text('还没有收藏的歌曲'), findsOneWidget);
      expect(find.byType(CloudSourceBar), findsNothing);

      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await tester.pumpAndSettle();
      expect(find.text('还没有本地歌单'), findsOneWidget);
      expect(find.byType(PlaylistViewModeBar), findsNothing);

      // 2. Authorize NetEase + Spotify and check the sidebar hints.
      await _authorizeQr(tester, controller, AccountPlatform.netease);
      await _authorizeSpotify(controller);
      await _pumpCloudIdle(tester);

      for (final id in const ['favorites', 'playlists']) {
        final hint = tester.widget<Tooltip>(
          find.descendant(
            of: find.byKey(ValueKey('nav-$id')),
            matching: find.byType(Tooltip),
          ),
        );
        expect(hint.message, contains('已连接云端'));
      }

      // Both sources load immediately. A failed page must not hide the other source.
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await _pumpCloudIdle(tester);
      expect(find.textContaining('Spotify · 星岚听众'), findsNothing);
      expect(find.byTooltip('Spotify · 星岚听众'), findsWidgets);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cloud-source-favorites-netease-api')),
          matching: find.image(
            const AssetImage('assets/platforms/netease-music.png'),
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('all-source-favorites')),
        findsOneWidget,
      );
      expect(neteaseLikesCalls, 1);
      expect(find.byType(CloudInlineErrorBar), findsOneWidget);
      expect(find.text('Daylight Drift'), findsOneWidget);

      // Spotify supports playback control -> play button sends accounts.play without disrupting local Deck
      expect(find.byKey(const ValueKey('cloud-play-spTr1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cloud-play-spTr1')));
      await tester.pumpAndSettle();
      expect(spotifyPlayed.length, 1);
      expect(deck.tracks, isEmpty);

      // Switch to NetEase Favorites -> first load errors -> retry -> paginated tracks -> load more
      await tester.tap(
        find.byKey(const ValueKey('cloud-source-favorites-netease-api')),
      );
      await _pumpCloudIdle(tester);
      expect(find.text('未能读取账号曲目'), findsOneWidget);
      expect(neteaseLikesCalls, 1);

      await tester.tap(find.byKey(const ValueKey('cloud-empty-retry')));
      await _pumpCloudIdle(tester);
      expect(find.text('夜航星'), findsOneWidget);
      expect(find.text('海屿你'), findsOneWidget);

      // Read-only platform must NOT show fake play buttons or local favorite hearts
      expect(find.byKey(const ValueKey('cloud-play-ne-like-1')), findsNothing);
      expect(find.byTooltip('取消收藏'), findsNothing);
      expect(find.byTooltip('添加到歌单'), findsNothing);

      // Pagination is automatic, including after a failed first page.
      expect(neteaseLikesCalls, 3);
      expect(find.text('星河回响'), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud-load-more')), findsNothing);

      // Switch to Local Favorites anytime -> original local empty state works
      await tester.tap(find.byKey(const ValueKey('all-source-favorites')));
      await _pumpCloudIdle(tester);
      final store = tester
          .widget<CollectionPage>(find.byType(CollectionPage))
          .store;
      final local = library.files.single;
      await store.toggleFavorite(local);
      await _pumpCloudIdle(tester);
      expect(find.text('Daylight Drift'), findsOneWidget);
      expect(find.text('夜航星'), findsOneWidget);
      expect(find.text('本地晨风'), findsOneWidget);
      expect(
        tester.widget<UnifiedTrackList>(find.byType(UnifiedTrackList)).rows,
        hasLength(5),
      );
      final filter = find.descendant(
        of: find.byType(CollectionPage),
        matching: find.byType(TextField),
      );
      await tester.enterText(filter, '晨风');
      await _pumpCloudIdle(tester);
      expect(find.text('Daylight Drift'), findsNothing);
      expect(find.text('夜航星'), findsNothing);
      expect(find.text('本地晨风'), findsOneWidget);
      await tester.tap(find.byTooltip('清空筛选'));
      await _pumpCloudIdle(tester);
      await tester.tap(find.byTooltip('取消收藏'));
      await _pumpCloudIdle(tester);
      expect(store.isFavorite(local), isFalse);

      await tester.tap(find.byKey(const ValueKey('local-source-favorites')));
      await tester.pumpAndSettle();
      expect(find.text('还没有收藏的歌曲'), findsOneWidget);

      // A failed account does not hide playlists from another service.
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      expect(find.text('Focus Flow'), findsOneWidget);
      expect(find.byType(CloudInlineErrorBar), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(CloudInlineErrorBar),
          matching: find.text('重试'),
        ),
      );
      await _pumpCloudIdle(tester);
      expect(find.byType(CloudInlineErrorBar), findsNothing);
      expect(find.text('Focus Flow'), findsOneWidget);

      // Single-source filtering still exposes the account's empty/retry state.
      await tester.tap(
        find.byKey(const ValueKey('cloud-source-playlists-netease-api')),
      );
      await _pumpCloudIdle(tester);
      expect(find.text('该账号暂无可展示的个人歌单'), findsOneWidget);

      emptyNeteasePlaylists = false;
      await tester.tap(find.byKey(const ValueKey('cloud-empty-retry')));
      await _pumpCloudIdle(tester);
      expect(find.text('深夜雨声集'), findsOneWidget);

      // Local playlists remain fully available anytime (create a local playlist)
      await tester.tap(find.byKey(const ValueKey('playlist-mode-local')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建歌单').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '午后咖啡');
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();
      expect(find.text('午后咖啡'), findsOneWidget);

      // Ordinary re-entry leaves local mode and restores the merged overview.
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await _pumpCloudIdle(tester);
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      void expectMergedPlaylists() {
        expect(
          tester
              .widget<CloudSourceBar>(find.byType(CloudSourceBar))
              .allSelected,
          isTrue,
        );
        expect(find.text('Focus Flow'), findsOneWidget);
        expect(find.text('深夜雨声集'), findsOneWidget);
        expect(find.text('午后咖啡'), findsOneWidget);
        expect(find.text('3 个'), findsOneWidget);
      }

      expectMergedPlaylists();
      await tester.tap(find.text('深夜雨声集'));
      await _pumpCloudIdle(tester);
      expect(find.text('雨滴序曲'), findsOneWidget);
      expect(find.byKey(const ValueKey('cloud-play-ne-tr-1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('cloud-detail-back')));
      await _pumpCloudIdle(tester);
      expectMergedPlaylists();
      await tester.tap(find.text('午后咖啡'));
      await _pumpCloudIdle(tester);
      await tester.tap(find.text('返回歌单'));
      await _pumpCloudIdle(tester);
      expectMergedPlaylists();

      await tester.tap(
        find.byKey(const ValueKey('cloud-source-playlists-netease-api')),
      );
      await _pumpCloudIdle(tester);
      expect(find.text('Focus Flow'), findsNothing);
      expect(find.text('午后咖啡'), findsNothing);
      expect(find.text('深夜雨声集'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('all-source-playlists')));
      await _pumpCloudIdle(tester);
      expectMergedPlaylists();

      // Unmount Home cleanly (CloudLibrary disposed before AccountController)
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Cloud rows play by source and id during pagination, resume at 100 and separate daily songs from playlists',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final calls = <int>[];
      final dailyCalls = <int>[];
      final interrupted = Completer<accounts.AccountPage>();
      final provider = _ListeningProvider(
        profileValue: const AccountProfile('ne-full', '网易听众'),
        onLikes: (offset, limit) async {
          calls.add(offset);
          if (offset == 100 && !interrupted.isCompleted) {
            return interrupted.future;
          }
          return accounts.AccountPage([
            for (var i = offset; i < math.min(offset + limit, 101); i++)
              AccountItem('like$i', i < 2 ? '同名歌曲' : '我的歌曲 #$i', '歌手 $i'),
          ], offset < 100 ? offset + limit : null);
        },
        onDaily: (offset, limit) async {
          dailyCalls.add(offset);
          return accounts.AccountPage(
            [
              AccountItem(
                'daily$offset',
                '每日精选 $offset',
                '今日歌手',
                coverUrl: Uri.parse(
                  'https://p1.music.126.net/r${offset + 1}.jpg',
                ),
              ),
            ],
            offset == 0 ? 1 : null,
            personalized: true,
          );
        },
        onPlaylists: (offset, limit) async => accounts.AccountPage([
          AccountItem('pl$offset', offset == 0 ? '自建收藏夹' : '已收藏的歌单', '网易听众'),
        ], offset == 0 ? 1 : null),
        onTracks: (id, offset, limit) async => accounts.AccountPage([
          AccountItem(
            '${id}song$offset',
            '歌单曲目 $offset',
            '歌手',
            coverUrl: Uri.parse('https://p1.music.126.net/r${offset + 1}.jpg'),
          ),
        ], offset == 0 ? 1 : null),
        onRecommendations: (offset, limit) async => accounts.AccountPage([
          AccountItem('rec$offset', '推荐列表 $offset', '编辑精选'),
        ], offset == 0 ? 1 : null),
      );
      String? credential;
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          if (method == 'secretWrite') credential = args['value'] as String;
          if (method == 'secretRead') return credential;
          return null;
        },
        qrProviders: {AccountPlatform.netease: provider},
      );
      await controller.load();
      addTearDown(controller.dispose);
      await _authorizeQr(tester, controller, AccountPlatform.netease);
      CloudPlaylistArt.defaultLoader = (_, url, _) async => _coverForUrl(url);
      final deck = PlaybackDeck(OfflineCloudOutput());
      addTearDown(deck.dispose);
      await tester.pumpWidget(
        _wrapHome(
          library: _MemoryLibrary(const []),
          deck: deck,
          accountsController: controller,
        ),
      );
      await _pumpCloudIdle(tester);
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await _pumpCloudIdle(tester);
      expect(calls, [0, 20, 40, 60, 80, 100]);
      expect(controller.state(AccountPlatform.netease).busy, isTrue);
      expect(find.text('100+ 首'), findsOneWidget);
      expect(find.text('播放全部'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('cloud-play-like0')));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('cloud-buffering-like0')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('cloud-play-like1')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('cloud-buffering-like0')), findsNothing);
      expect(
        find.byKey(const ValueKey('cloud-buffering-like1')),
        findsOneWidget,
      );
      expect(provider.requestedIds, isEmpty);
      interrupted.completeError(
        const AccountException(AccountErrorCode.network, 'network'),
      );
      await _pumpCloudIdle(tester);
      expect(deck.tracks.length, 100);
      expect(deck.mode, PlayMode.repeatAll);
      expect(deck.index, 1);
      expect(deck.current, isA<TransientTrack>());
      expect(provider.requestedIds, ['like1']);
      expect(find.byKey(const ValueKey('cloud-buffering-like1')), findsNothing);
      expect(find.textContaining('播放失败'), findsOneWidget);
      expect(find.textContaining('secret-value'), findsNothing);
      expect(find.textContaining('已发送播放指令'), findsNothing);
      expect(find.text('重试'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await _pumpCloudIdle(tester);
      expect(calls, [0, 20, 40, 60, 80, 100]);
      await tester.tap(find.text('重试'));
      await _pumpCloudIdle(tester);
      expect(calls, [0, 20, 40, 60, 80, 100, 100]);
      expect(find.text('101 首'), findsOneWidget);
      expect(find.text('播放全部'), findsOneWidget);
      final scroll = find.descendant(
        of: find.byType(UnifiedTrackList),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('我的歌曲 #100'),
        420,
        scrollable: scroll,
      );
      await tester.tap(find.text('我的歌曲 #100'));
      await _pumpCloudIdle(tester);
      expect(deck.index, 100);
      expect(provider.requestedIds.last, 'like100');
      final playRect = tester.getRect(
        find.byKey(const ValueKey('cloud-play-like100')),
      );
      final heartRect = tester.getRect(
        find.byKey(const ValueKey('cloud-unfavorite-like100')),
      );
      expect(heartRect.left - playRect.right, greaterThanOrEqualTo(10));
      await tester.tap(find.byKey(const ValueKey('cloud-unfavorite-like100')));
      await _pumpCloudIdle(tester);
      expect(provider.favoriteWrites, [('like100', false)]);
      expect(find.text('100 首'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cloud-unfavorite-like100')),
        findsNothing,
      );
      expect(provider.requestedIds.last, 'like100');

      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      await tester.tap(find.text('已收藏的歌单'));
      await _pumpCloudIdle(tester);
      expect(
        find.byKey(const ValueKey('cloud-detail-cover-toggle')),
        findsNothing,
      );
      await _settleOriginalCovers(tester, expectedReady: 2);
      await tester.tap(find.text('歌单曲目 1'));
      await _pumpCloudIdle(tester);
      expect(provider.requestedIds.last, 'pl1song1');
      await tester.tap(find.byKey(const ValueKey('cloud-detail-back')));
      await _pumpCloudIdle(tester);
      await tester.tap(find.byKey(const ValueKey('playlist-mode-daily')));
      await _pumpCloudIdle(tester);
      expect(dailyCalls, [0, 1]);
      // Two daily rows, the transport cover, and the shelf's cover and disc.
      await _settleOriginalCovers(tester, expectedReady: 5);
      await tester.tap(find.byKey(const ValueKey('cloud-play-daily1')));
      await _pumpCloudIdle(tester);
      expect(provider.requestedIds.last, 'daily1');
      expect(deck.tracks.map((item) => item.title), ['每日精选 0', '每日精选 1']);
      expect(deck.index, 1);
      await tester.tap(
        find.byKey(const ValueKey('cloud-refresh-daily-netease')),
      );
      await _pumpCloudIdle(tester);
      expect(dailyCalls, [0, 1, 0, 1]);
      expect(
        find.byKey(const ValueKey('cloud-cover-toggle-daily-netease')),
        findsNothing,
      );
      await _settleOriginalCovers(tester, expectedReady: 5);
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await _pumpCloudIdle(tester);
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      await tester.tap(find.byKey(const ValueKey('playlist-mode-daily')));
      await _pumpCloudIdle(tester);
      await _settleOriginalCovers(tester, expectedReady: 5);
      expect(dailyCalls, [0, 1, 0, 1]);
      await tester.tap(
        find.byKey(const ValueKey('playlist-mode-recommendations')),
      );
      await _pumpCloudIdle(tester);
      await tester.tap(find.text('推荐列表 1'));
      await _pumpCloudIdle(tester);
      await tester.tap(find.text('歌单曲目 1'));
      await _pumpCloudIdle(tester);
      expect(provider.requestedIds.last, 'rec1song1');
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpCloudIdle(tester);
      expect(deck.tracks, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Daily recommendations merge sources, keep rows on a failed source, and filter',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var qqAttempts = 0;
      _ListeningProvider provider(AccountPlatform platform) {
        final qq = platform == AccountPlatform.qq;
        return _ListeningProvider(
          hosts: [qq ? 'y.qq.com' : 'music.163.com'],
          profileValue: AccountProfile(platform.name, qq ? '企鹅听众' : '云村听众'),
          onLikes: (_, _) async => accounts.AccountPage(const [], null),
          onPlaylists: (_, _) async => accounts.AccountPage(const [], null),
          onTracks: (_, _, _) async => accounts.AccountPage(const [], null),
          onRecommendations: (_, _) async =>
              accounts.AccountPage(const [], null),
          onDaily: (_, _) async {
            if (qq && ++qqAttempts == 1) {
              throw const AccountException(AccountErrorCode.network, '稍后再试');
            }
            return accounts.AccountPage(
              [AccountItem('same-id', qq ? 'QQ 今日歌曲' : '网易今日歌曲', '歌手')],
              null,
              personalized: true,
            );
          },
        );
      }

      final secrets = <String, String>{};
      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          if (method == 'secretWrite') {
            secrets[args['provider'] as String] = args['value'] as String;
          }
          if (method == 'secretRead') {
            return secrets[args['provider'] as String];
          }
          return null;
        },
        qrProviders: {
          AccountPlatform.netease: provider(AccountPlatform.netease),
          AccountPlatform.qq: provider(AccountPlatform.qq),
        },
      );
      await controller.load();
      addTearDown(controller.dispose);
      await _authorizeQr(tester, controller, AccountPlatform.netease);
      await _authorizeQr(tester, controller, AccountPlatform.qq);
      final deck = PlaybackDeck(OfflineCloudOutput());
      addTearDown(deck.dispose);
      await tester.pumpWidget(
        _wrapHome(
          library: _MemoryLibrary(const []),
          deck: deck,
          accountsController: controller,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      final localTab = find.byKey(const ValueKey('playlist-mode-local'));
      final personalTab = find.byKey(const ValueKey('playlist-mode-cloud'));
      bool? selected(Finder tab) =>
          tester.widget<Semantics>(tab).properties.selected;
      expect(selected(personalTab), isTrue);
      await _dragPlaylistItem(tester, localTab, personalTab);
      expect(
        tester.getCenter(localTab).dx,
        lessThan(tester.getCenter(personalTab).dx),
      );
      await tester.tap(find.byKey(const ValueKey('playlist-mode-daily')));
      await _pumpCloudIdle(tester);
      expect(find.text('网易今日歌曲'), findsOneWidget);
      expect(find.text('QQ 今日歌曲'), findsNothing);
      await tester.tap(find.text('重试'));
      await _pumpCloudIdle(tester);
      expect(qqAttempts, 2);
      expect(find.text('网易今日歌曲'), findsOneWidget);
      expect(find.text('QQ 今日歌曲'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cloud-source-daily-qq-api')));
      await _pumpCloudIdle(tester);
      expect(find.text('网易今日歌曲'), findsNothing);
      expect(find.text('QQ 今日歌曲'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('all-source-daily')));
      await _pumpCloudIdle(tester);
      final qqSong = find.text('QQ 今日歌曲');
      final neteaseSong = find.text('网易今日歌曲');
      await _dragPlaylistItem(tester, qqSong, neteaseSong);
      expect(
        tester.getCenter(qqSong).dy,
        lessThan(tester.getCenter(neteaseSong).dy),
      );
      await tester.tap(find.text('播放全部'));
      await _pumpCloudIdle(tester);
      expect(deck.tracks.map((track) => track.title), ['QQ 今日歌曲', '网易今日歌曲']);
      await tester.tap(find.byKey(const ValueKey('nav-library')));
      await _pumpCloudIdle(tester);
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);
      expect(selected(localTab), isTrue);
      expect(selected(personalTab), isFalse);
      expect(find.text('还没有本地歌单'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Recommendations merge personalized and curated results, keep detail pagination, and clear disconnected sources',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final secrets = <String, String>{};
      final pendingRec = Completer<accounts.AccountPage>();

      final neteaseProvider = _FullQrProvider(
        profileValue: const AccountProfile('ne-2', '云村听众'),
        onLikes: (o, l) async => accounts.AccountPage(const [], null),
        onPlaylists: (o, l) async => accounts.AccountPage([
          AccountItem(
            'ne-pl-a',
            '云村私藏歌单',
            '18 首',
            coverUrl: Uri.parse('https://p1.music.126.net/a.jpg'),
          ),
        ], null),
        onTracks: (id, offset, limit) async {
          if (offset == 0) {
            return accounts.AccountPage([
              AccountItem('$id-t1', '曲目一 ($id)', '歌手甲'),
            ], 1);
          }
          return accounts.AccountPage([
            AccountItem('$id-t2', '曲目二 ($id)', '歌手乙'),
          ], null);
        },
        onRecommendations: (o, l) => pendingRec.future,
      );

      final qqProvider = _FullQrProvider(
        profileValue: const AccountProfile('qq-1', 'QQ听众'),
        hosts: const ['y.qq.com'],
        onLikes: (o, l) async => accounts.AccountPage(const [], null),
        onPlaylists: (o, l) async => accounts.AccountPage([
          AccountItem(
            'qq-pl-b',
            'QQ 跑步歌单',
            '12 首',
            coverUrl: Uri.parse('https://qpic.y.qq.com/music_cover/b/300'),
          ),
        ], null),
        onTracks: (id, offset, limit) async => accounts.AccountPage([
          AccountItem('$id-qt1', 'QQ 曲目 ($id)', 'QQ 歌手'),
        ], null),
        onRecommendations: (o, l) async => accounts.AccountPage(
          [
            AccountItem(
              'qq-rec-1',
              '官方精选榜单',
              '编辑严选',
              coverUrl: Uri.parse('https://qpic.y.qq.com/music_cover/rec/300'),
            ),
          ],
          null,
          personalized: false,
        ),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            default:
              return null;
          }
        },
        qrProviders: {
          AccountPlatform.netease: neteaseProvider,
          AccountPlatform.qq: qqProvider,
        },
      );
      await controller.load();
      addTearDown(controller.dispose);
      await _authorizeQr(tester, controller, AccountPlatform.netease);
      await _authorizeQr(tester, controller, AccountPlatform.qq);

      final library = _MemoryLibrary(const []);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(
        _wrapHome(library: library, deck: deck, accountsController: controller),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);

      final neteaseList = find.text('云村私藏歌单');
      final qqList = find.text('QQ 跑步歌单');
      final qqInitiallyFirst =
          tester.getCenter(qqList).dx < tester.getCenter(neteaseList).dx;
      await _dragPlaylistItem(tester, qqList, neteaseList);
      expect(
        tester.getCenter(qqList).dx < tester.getCenter(neteaseList).dx,
        !qqInitiallyFirst,
      );

      // The first completed platform remains visible while the other loads.
      await tester.tap(
        find.byKey(const ValueKey('playlist-mode-recommendations')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('官方精选榜单'), findsOneWidget);
      expect(find.text('每日私人推荐'), findsNothing);
      expect(
        find.byKey(const ValueKey('cloud-rec-curated-badge')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('cloud-rec-personalized-badge')),
        findsNothing,
      );

      // Complete NetEase recommendations (personalized: true)
      pendingRec.complete(
        accounts.AccountPage(
          [
            AccountItem(
              'ne-rec-1',
              '每日私人推荐',
              '专属口味',
              coverUrl: Uri.parse('https://p1.music.126.net/rec1.jpg'),
            ),
          ],
          null,
          personalized: true,
        ),
      );
      await _pumpCloudIdle(tester);
      expect(find.text('每日私人推荐'), findsOneWidget);
      expect(find.text('官方精选榜单'), findsOneWidget);
      expect(find.text('个性推荐 · 专属口味'), findsOneWidget);
      expect(find.text('平台精选 · 编辑严选'), findsOneWidget);

      final recRefresh = find.byKey(
        const ValueKey('cloud-refresh-recommendations-all'),
      );
      expect(tester.getTopRight(recRefresh).dx, greaterThan(1000));
      final curated = find.text('官方精选榜单');
      final personal = find.text('每日私人推荐');
      final curatedInitiallyFirst =
          tester.getCenter(curated).dx < tester.getCenter(personal).dx;
      await _dragPlaylistItem(tester, curated, personal);
      expect(
        tester.getCenter(curated).dx < tester.getCenter(personal).dx,
        !curatedInitiallyFirst,
      );

      // Open recommendation detail -> verify tracks, pagination, and back
      await tester.tap(find.text('每日私人推荐'));
      await _pumpCloudIdle(tester);
      expect(find.text('曲目一 (ne-rec-1)'), findsOneWidget);
      expect(find.text('曲目二 (ne-rec-1)'), findsOneWidget);

      // Return from detail and switch to QQ recommendations (personalized: false -> 平台精选)
      await tester.tap(find.byKey(const ValueKey('cloud-detail-back')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('cloud-source-recommendations-qq-api')),
      );
      await _pumpCloudIdle(tester);
      expect(
        find.byKey(const ValueKey('cloud-rec-curated-badge')),
        findsOneWidget,
      );
      expect(find.text('平台精选'), findsOneWidget);
      expect(find.text('官方精选榜单'), findsOneWidget);
      // Must never bleed NetEase items
      expect(find.text('每日私人推荐'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('all-source-recommendations')),
      );
      await _pumpCloudIdle(tester);
      expect(find.text('每日私人推荐'), findsOneWidget);
      expect(find.text('官方精选榜单'), findsOneWidget);

      // Open QQ detail, then logout QQ -> detail immediately exits and cleans up
      await tester.tap(find.text('官方精选榜单'));
      await _pumpCloudIdle(tester);
      expect(find.text('QQ 曲目 (qq-rec-1)'), findsOneWidget);

      await controller.logout(AccountPlatform.qq);
      await _pumpCloudIdle(tester);
      expect(find.text('QQ 曲目 (qq-rec-1)'), findsNothing);
      expect(find.text('官方精选榜单'), findsNothing);
      expect(find.text('每日私人推荐'), findsOneWidget);

      // Logout NetEase as well -> returns cleanly to original local Playlists UI
      await controller.logout(AccountPlatform.netease);
      await _pumpCloudIdle(tester);
      expect(find.byType(PlaylistViewModeBar), findsNothing);
      expect(find.text('还没有本地歌单'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Original covers load lazily by default, fall back safely, cancel stale loads, and stay enabled across sources',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final coverCalls = <(AccountPlatform, Uri)>[];
      CloudPlaylistArt.defaultLoader = (platform, url, op) async {
        coverCalls.add((platform, url));
        if (url.path.contains('fail') &&
            coverCalls.where((entry) => entry == (platform, url)).length == 1) {
          return null;
        }
        if (url.path.contains('corrupt')) {
          return Uint8List.fromList([1, 2, 3, 4, 5]);
        }
        return _coverForUrl(url);
      };

      final secrets = <String, String>{};
      final neteaseProvider = _FullQrProvider(
        profileValue: const AccountProfile('ne-c', '封面测试'),
        onLikes: (o, l) async => accounts.AccountPage(const [], null),
        onPlaylists: (o, l) async => accounts.AccountPage([
          for (var i = 0; i < 30; i++)
            AccountItem(
              'pl-$i',
              '歌单 #$i',
              '${i + 5} 首',
              coverUrl: i == 1
                  ? Uri.parse('https://p1.music.126.net/fail_$i.jpg')
                  : i == 2
                  ? Uri.parse('https://p1.music.126.net/corrupt_$i.jpg')
                  : Uri.parse('https://p1.music.126.net/ok_$i.jpg'),
            ),
        ], null),
        onTracks: (id, o, l) async =>
            accounts.AccountPage([const AccountItem('t1', '测试曲', '歌手')], null),
        onRecommendations: (o, l) async => accounts.AccountPage(const [], null),
      );

      final qqProvider = _FullQrProvider(
        profileValue: const AccountProfile('qq-c', '无封测试'),
        hosts: const ['y.qq.com'],
        onLikes: (o, l) async => accounts.AccountPage(const [], null),
        onPlaylists: (o, l) async => accounts.AccountPage([
          // No coverUrl -> cover toggle must NOT appear for this list
          const AccountItem('qq-nocover', '无封歌单', '3 首'),
        ], null),
        onTracks: (id, o, l) async => accounts.AccountPage(const [], null),
        onRecommendations: (o, l) async => accounts.AccountPage(const [], null),
      );

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'secretWrite':
              secrets[args['provider'] as String] = args['value'] as String;
              return null;
            case 'secretRead':
              return secrets[args['provider'] as String];
            case 'secretDelete':
              secrets.remove(args['provider'] as String);
              return null;
            default:
              return null;
          }
        },
        qrProviders: {
          AccountPlatform.netease: neteaseProvider,
          AccountPlatform.qq: qqProvider,
        },
      );
      await controller.load();
      addTearDown(controller.dispose);
      await _authorizeQr(tester, controller, AccountPlatform.netease);
      await _authorizeQr(tester, controller, AccountPlatform.qq);

      final library = _MemoryLibrary(const []);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(
        _wrapHome(library: library, deck: deck, accountsController: controller),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await _pumpCloudIdle(tester);

      // A normal visit fetches the mounted rows, with no toggle interaction.
      await _settleOriginalCovers(tester);
      final toggleFinder = find.byKey(
        const ValueKey('cloud-cover-toggle-playlists-netease'),
      );
      expect(toggleFinder, findsNothing);

      expect(coverCalls.length, greaterThan(0));
      expect(coverCalls.length, lessThan(20));

      // Verify Image.memory uses bounded cacheWidth (ResizeImage), gaplessPlayback=false,
      // and never Image.network; corrupt cover fell back cleanly to RecordArt.
      final coverImages = find.descendant(
        of: find.byType(CloudPlaylistArt),
        matching: find.byType(Image),
      );
      final images = tester.widgetList<Image>(coverImages).toList();
      expect(images, isNotEmpty);
      for (final img in images) {
        expect(img.gaplessPlayback, isFalse);
        expect(img.image, isA<ResizeImage>());
        final resized = img.image as ResizeImage;
        expect(resized.imageProvider, isA<MemoryImage>());
        expect(resized.width, inInclusiveRange(48, 384));
      }
      expect(
        find.byKey(
          const ValueKey(
            'cloud_cover_netease_https://p1.music.126.net/corrupt_2.jpg',
          ),
        ),
        findsNothing,
      );

      // Refresh must recover a failed thumbnail even when the playlist and
      // cover URLs are unchanged. A loaded neighbour stays in memory.
      int requestsFor(String path) =>
          coverCalls.where((call) => call.$2.path == path).length;
      final recovered = find.byKey(
        const ValueKey(
          'cloud_cover_netease_https://p1.music.126.net/fail_1.jpg',
        ),
      );
      expect(recovered, findsNothing);
      expect(requestsFor('/fail_1.jpg'), 1);
      final cached = requestsFor('/ok_0.jpg');
      await tester.tap(
        find.byKey(const ValueKey('cloud-refresh-playlists-all')),
      );
      await _pumpCloudIdle(tester);
      await _settleOriginalCovers(tester);
      expect(requestsFor('/fail_1.jpg'), 2);
      expect(requestsFor('/ok_0.jpg'), cached);
      expect(recovered, findsOneWidget);

      // Detail also loads artwork directly, without an opt-in control.
      await tester.tap(find.text('歌单 #0'));
      await _pumpCloudIdle(tester);
      expect(
        find.byKey(const ValueKey('cloud-detail-cover-toggle')),
        findsNothing,
      );
      expect(
        find.byKey(
          const ValueKey(
            'cloud_cover_netease_https://p1.music.126.net/ok_0.jpg',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('cloud-detail-back')));
      await tester.pumpAndSettle();

      // A source without any covers does not offer an irrelevant toggle.
      await tester.tap(
        find.byKey(const ValueKey('cloud-source-playlists-qq-api')),
      );
      await _pumpCloudIdle(tester);
      expect(
        find.byKey(const ValueKey('cloud-cover-toggle-playlists-qq')),
        findsNothing,
      );

      // Returning to a platform restores its artwork without a toggle.
      await tester.tap(
        find.byKey(const ValueKey('cloud-source-playlists-netease-api')),
      );
      await _pumpCloudIdle(tester);
      await _settleOriginalCovers(tester);
      expect(coverImages, findsWidgets);

      // Changing accounts closes the old session's detail and reloads artwork.
      await tester.tap(find.text('歌单 #0'));
      await _pumpCloudIdle(tester);
      expect(find.text('测试曲'), findsOneWidget);

      await controller.logout(AccountPlatform.netease);
      await _pumpCloudIdle(tester);
      neteaseProvider.profileValue = const AccountProfile('ne-c-2', '新换账号');
      await _authorizeQr(tester, controller, AccountPlatform.netease);
      await _pumpCloudIdle(tester);
      // The previous session no longer owns a detail page.
      expect(find.text('测试曲'), findsNothing);
      expect(find.byType(CloudPlaylistDetailView), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('cloud-source-playlists-netease-api')),
      );
      await _pumpCloudIdle(tester);
      expect(find.byTooltip('网易云音乐 · 新换账号'), findsOneWidget);
      await _settleOriginalCovers(tester);
      expect(coverImages, findsWidgets);

      // Unit-level CloudPlaylistArt test: cancel() on URL change & dispose,
      // reject stale response, keep RecordArt sleeve during decode (no blank flash),
      // and never retain stale cover frame on source switch.
      final urlA = Uri.parse('https://p1.music.126.net/slow_a.jpg');
      final urlB = Uri.parse('https://p1.music.126.net/fast_b.jpg');
      final urlC = Uri.parse('https://p1.music.126.net/next_c.jpg');
      final completerA = Completer<Uint8List?>();
      final completerB = Completer<Uint8List?>();
      final completerC = Completer<Uint8List?>();
      var cancelledA = false;
      var cancelledB = false;
      var cancelledC = false;

      Future<Uint8List?> controlledLoader(
        AccountPlatform platform,
        Uri url,
        AccountOperation op,
      ) {
        if (url == urlA) {
          op.onCancel(() => cancelledA = true);
          return completerA.future;
        }
        if (url == urlB) {
          op.onCancel(() => cancelledB = true);
          return completerB.future;
        }
        op.onCancel(() => cancelledC = true);
        return completerC.future;
      }

      Widget buildSingleArt(Uri url) => MaterialApp(
        theme: musicTheme(Brightness.light),
        home: Scaffold(
          body: Center(
            child: CloudPlaylistArt(
              seed: 1,
              platform: AccountPlatform.netease,
              coverUrl: url,
              loadOriginal: true,
              size: 80,
              loader: controlledLoader,
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildSingleArt(urlA));
      await tester.pump();
      expect(cancelledA, isFalse);
      expect(find.byType(RecordArt), findsOneWidget);

      // Change URL from A -> B before A finishes: must cancel A immediately
      await tester.pumpWidget(buildSingleArt(urlB));
      await tester.pump();
      expect(cancelledA, isTrue);

      // Stale response for A arrives late -> must be dropped!
      completerA.complete(_syntheticCover(0));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('cloud_cover_netease_$urlA')), findsNothing);

      // Complete B -> immediately after bytes arrive (before async decode finishes),
      // Image.memory is mounted with gaplessPlayback=false while RecordArt sleeve
      // stays visible until first decoded frame (zero blank flash).
      completerB.complete(_syntheticCover(1));
      await tester.pump();
      await tester.pump();
      final imgBFinder = find.byKey(ValueKey('cloud_cover_netease_$urlB'));
      expect(imgBFinder, findsOneWidget);
      expect(tester.widget<Image>(imgBFinder).gaplessPlayback, isFalse);
      expect(find.byType(RawImage), findsNothing);
      expect(find.byType(RecordArt), findsOneWidget);

      // Once B finishes decoding & fade settles -> RawImage renders and RecordArt clears.
      await _settleOriginalCovers(tester, expectedReady: 1);
      expect(find.byType(RawImage), findsOneWidget);
      expect(find.byType(RecordArt), findsNothing);

      // Switch decoded B -> pending C: old B image vanishes immediately (no stale frame)
      // and RecordArt sleeve is displayed while C is loading.
      await tester.pumpWidget(buildSingleArt(urlC));
      await tester.pump();
      expect(imgBFinder, findsNothing);
      expect(find.byType(RawImage), findsNothing);
      expect(find.byType(RecordArt), findsOneWidget);
      expect(cancelledB, isFalse);
      expect(cancelledC, isFalse);

      // Unmount while C is still pending -> must cancel C!
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(cancelledC, isTrue);
      completerC.complete(_syntheticCover(2));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Website source displays manual sync boundary, opens item via navigateWebsite, and guides manual sync',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const webPlaylistId = 'https://music.163.com/#/playlist?id=1001';
      const webTrackId = 'https://music.163.com/#/song?id=2001';
      final navigated = <(String, String)>[];
      var syncCount = 0;
      var webSyncSignedOut = false;

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async {
          switch (method) {
            case 'webSnapshot':
              syncCount++;
              if (webSyncSignedOut) {
                return {
                  'state': 'signedOut',
                  'name': '',
                  'message': '当前未登录',
                  'showsFavorites': false,
                  'playlists': const <Object>[],
                  'tracks': const <Object>[],
                };
              }
              return {
                'state': 'signedIn',
                'name': '网页听众',
                'message': '已读取当前页',
                'showsFavorites': true,
                'playlists': [
                  {'id': webPlaylistId, 'name': '网页收藏歌单', 'subtitle': '官网可见'},
                ],
                'tracks': [
                  {
                    'id': webTrackId,
                    'name': syncCount == 1 ? '网页红心曲' : '同步后的新曲',
                    'subtitle': '网页歌手',
                  },
                ],
              };
            case 'webNavigate':
              navigated.add((
                args['provider'] as String,
                args['destination'] as String,
              ));
              return null;
            case 'webOpen':
            case 'webClose':
            case 'webClear':
              return null;
            default:
              return null;
          }
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await controller.install(AccountPlatform.netease);
      await controller.setEnabled(AccountPlatform.netease, true);
      await controller.openWebsite(AccountPlatform.netease);
      await controller.syncWebsite(AccountPlatform.netease);
      expect(syncCount, 1);

      final library = _MemoryLibrary(const []);
      final deck = _TestDeck();
      addTearDown(deck.dispose);

      await tester.pumpWidget(
        _wrapHome(library: library, deck: deck, accountsController: controller),
      );
      await tester.pumpAndSettle();

      // Favorites shows website source with manual sync disclosure
      await tester.tap(find.byKey(const ValueKey('nav-favorites')));
      await tester.pumpAndSettle();
      expect(find.text('官网当前页手动同步'), findsOneWidget);
      expect(find.text('网页红心曲'), findsOneWidget);
      // No fake play button on website source
      expect(
        find.byKey(const ValueKey('cloud-play-$webTrackId')),
        findsNothing,
      );

      // Tap website track -> navigateWebsite invalidates the ONLY signedIn snapshot,
      // yet manual sync guidance MUST stay visible (never dropping user into dead local empty state!)
      await tester.tap(
        find.byKey(const ValueKey('cloud-web-open-$webTrackId')),
      );
      await tester.pumpAndSettle();
      expect(navigated, [('netease', webTrackId)]);
      expect(controller.webSnapshot(AccountPlatform.netease), isNull);
      expect(
        find.byKey(const ValueKey('cloud-web-guidance-banner')),
        findsOneWidget,
      );

      // Sync while website is signedOut -> distinguishes non-signedIn state & keeps guidance visible
      webSyncSignedOut = true;
      await tester.tap(find.byKey(const ValueKey('cloud-web-guidance-sync')));
      await tester.pumpAndSettle();
      expect(syncCount, 2);
      expect(
        find.byKey(const ValueKey('cloud-web-guidance-banner')),
        findsOneWidget,
      );
      expect(find.textContaining('尚未登录'), findsWidgets);

      // Sync after signing in -> restores website source and updates track list
      webSyncSignedOut = false;
      await tester.tap(find.byKey(const ValueKey('cloud-web-guidance-sync')));
      await tester.pumpAndSettle();
      expect(syncCount, 3);
      expect(find.text('同步后的新曲'), findsOneWidget);

      // Playlists tab shows website playlist -> tapping navigates website (clears sole snapshot)
      // and still keeps manual sync guidance + sync action visible!
      await tester.tap(find.byKey(const ValueKey('nav-playlists')));
      await tester.pumpAndSettle();
      expect(find.text('网页收藏歌单'), findsOneWidget);
      await tester.tap(find.text('网页收藏歌单'));
      await tester.pumpAndSettle();
      expect(navigated.last, ('netease', webPlaylistId));
      expect(controller.webSnapshot(AccountPlatform.netease), isNull);
      expect(
        find.byKey(const ValueKey('cloud-web-guidance-banner')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('cloud-web-guidance-sync')));
      await tester.pumpAndSettle();
      expect(find.text('网页收藏歌单'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Account authorization entry points disclose Spotify user-library-read and likes/recommendations reading',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = AccountController.withDependencies(
        nativeCall: (method, args) async => null,
        qrProviders: {
          AccountPlatform.netease: _FullQrProvider(
            profileValue: const AccountProfile('1', 'u'),
            onLikes: (o, l) async => accounts.AccountPage(const [], null),
            onPlaylists: (o, l) async => accounts.AccountPage(const [], null),
            onTracks: (id, o, l) async => accounts.AccountPage(const [], null),
            onRecommendations: (o, l) async =>
                accounts.AccountPage(const [], null),
          ),
        },
      );
      await controller.load();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(Brightness.light),
          home: Scaffold(body: AccountPage(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      // Spotify install dialog discloses user-library-read
      final spotifyCard = find.byKey(const ValueKey('account-card-spotify'));
      await tester.scrollUntilVisible(
        spotifyCard,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(
        find.descendant(of: spotifyCard, matching: find.text('云端接入')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('user-library-read'), findsWidgets);
      expect(find.textContaining('读取已喜欢歌曲'), findsWidgets);
      await tester.tap(find.text('安装插件'));
      await tester.pumpAndSettle();

      // Spotify cloud options disclose the scopes when expanded.
      await tester.tap(
        find.descendant(of: spotifyCard, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      final cloud = find.byKey(const ValueKey('account-spotify-cloud-options'));
      await tester.ensureVisible(cloud);
      await tester.pumpAndSettle();
      await tester.tap(cloud);
      await tester.pumpAndSettle();
      expect(find.textContaining('user-library-read'), findsWidgets);
      expect(find.textContaining('读取已喜欢歌曲'), findsWidgets);

      // NetEase QR consent dialog discloses likes / recommendations reading
      final quickNetease = find.byKey(
        const ValueKey('account-quick-qr-netease'),
      );
      await tester.ensureVisible(quickNetease);
      await tester.pumpAndSettle();
      await tester.tap(quickNetease);
      await tester.pumpAndSettle();
      final consent = find.byKey(const ValueKey('account-qr-consent-netease'));
      for (final word in ['喜欢', '每日推荐', '按账号权限点播', '封面']) {
        expect(
          find.descendant(of: consent, matching: find.textContaining(word)),
          findsWidgets,
        );
      }
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // Verify compact 640x460 AccountPage renders Spotify PKCE disclosure cleanly without overflow
      tester.view.physicalSize = const Size(640, 460);
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(Brightness.dark),
          home: Scaffold(body: AccountPage(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('保存 Client ID'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('user-library-read'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Offscreen layout & real-font visual capture matrix across 640x460 and 1100x740, Day/Night, and reduced motion',
    (tester) async {
      final captureDir = reviewDir == null ? null : Directory(reviewDir);
      if (captureDir != null && !captureDir.existsSync()) {
        captureDir.createSync(recursive: true);
      }

      CloudPlaylistArt.defaultLoader = (platform, url, op) async =>
          _coverForUrl(url);

      Future<void> capture(
        GlobalKey key,
        String filename, {
        List<String> verifyCoverUrls = const <String>[],
      }) async {
        final shouldRender = captureDir != null || verifyCoverUrls.isNotEmpty;
        if (!shouldRender) return;
        final pixelRatio = captureDir != null ? 2.0 : 1.0;
        final image = await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          return boundary.toImage(pixelRatio: pixelRatio);
        });
        expect(image, isNotNull, reason: '$filename: toImage failed');
        try {
          if (verifyCoverUrls.isNotEmpty) {
            await _verifyRenderedCoverPixels(
              tester,
              image!,
              boundaryKey: key,
              pixelRatio: pixelRatio,
              expectedCoverUrls: verifyCoverUrls,
              contextLabel: filename,
            );
          }
          if (captureDir != null) {
            await tester.runAsync(() async {
              final data = await image!.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File(p.join(captureDir.path, filename));
              await file.writeAsBytes(data!.buffer.asUint8List(), flush: true);
            });
          }
        } finally {
          image!.dispose();
        }
      }

      final configs = [
        (const Size(1100, 740), Brightness.light, false, '1100x740_light'),
        (const Size(1100, 740), Brightness.dark, false, '1100x740_dark'),
        (const Size(640, 460), Brightness.light, true, '640x460_light_reduced'),
        (const Size(640, 460), Brightness.dark, true, '640x460_dark_reduced'),
      ];

      Future<void> settleVisibleCovers() async {
        final visible = find.byType(CloudPlaylistArt).evaluate().length;
        expect(visible, isPositive);
        await _settleOriginalCovers(tester, expectedReady: visible);
      }

      final captured = <String>[];
      for (final (size, brightness, reduced, tag) in configs) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final secrets = <String, String>{};
        final neteaseProvider = _ListeningProvider(
          profileValue: const AccountProfile('ne-v', '星岚云村'),
          onLikes: (o, l) async => accounts.AccountPage([
            AccountItem(
              'l1',
              '海风与灯塔',
              '林浅 · 潮汐集',
              coverUrl: Uri.parse('https://p1.music.126.net/r1.jpg'),
            ),
            AccountItem(
              'l2',
              '暮色列车',
              '城南乐队 · 夜行',
              coverUrl: Uri.parse('https://p2.music.126.net/r2.jpg'),
            ),
            AccountItem(
              'l3',
              '微光序曲',
              '室内弦乐团 · 晨雾',
              coverUrl: Uri.parse('https://p1.music.126.net/r3.jpg'),
            ),
          ], null),
          onDaily: (o, l) async => accounts.AccountPage(
            [
              AccountItem(
                'd1',
                '聆听山谷',
                '云野 · 远行',
                coverUrl: Uri.parse('https://p1.music.126.net/r3.jpg'),
              ),
              AccountItem(
                'd2',
                '地平线以南',
                '雾岚乐队 · 海岸',
                coverUrl: Uri.parse('https://p1.music.126.net/code.jpg'),
              ),
              AccountItem(
                'd3',
                'Sunlit Avenue',
                'Mira Fields · Elsewhere',
                coverUrl: Uri.parse('https://p2.music.126.net/r2.jpg'),
              ),
              AccountItem(
                'd4',
                '北极星来信',
                '林浅 · 繁星',
                coverUrl: Uri.parse('https://p1.music.126.net/r1.jpg'),
              ),
              AccountItem(
                'd5',
                '假日午后',
                '弦乐社 · 漫游',
                coverUrl: Uri.parse('https://p2.music.126.net/jazz.jpg'),
              ),
            ],
            null,
            personalized: true,
          ),
          onPlaylists: (o, l) async => accounts.AccountPage([
            AccountItem(
              'p1',
              '深夜编码纯音乐',
              '36 首 · 收藏',
              coverUrl: Uri.parse('https://p1.music.126.net/code.jpg'),
            ),
            AccountItem(
              'p2',
              '雨天咖啡馆爵士',
              '22 首 · 自建',
              coverUrl: Uri.parse('https://p2.music.126.net/jazz.jpg'),
            ),
          ], null),
          onTracks: (id, o, l) async => accounts.AccountPage([
            AccountItem(
              'dt1',
              'Rainy Prelude',
              'Trio Nocturne',
              coverUrl: Uri.parse('https://p2.music.126.net/jazz.jpg'),
            ),
            AccountItem(
              'dt2',
              'Harbor Glass',
              'Studio East',
              coverUrl: Uri.parse('https://p1.music.126.net/code.jpg'),
            ),
          ], null),
          onRecommendations: (o, l) async => accounts.AccountPage(
            [
              AccountItem(
                'r1',
                '私人雷达 · 轻声电音',
                '根据最近常听推荐',
                coverUrl: Uri.parse('https://p1.music.126.net/r1.jpg'),
              ),
              AccountItem(
                'r2',
                '午后器乐漫游',
                '每日个性化精选',
                coverUrl: Uri.parse('https://p2.music.126.net/r2.jpg'),
              ),
              AccountItem(
                'r3',
                '清晨海岸民谣',
                '清爽原声',
                coverUrl: Uri.parse('https://p1.music.126.net/r3.jpg'),
              ),
            ],
            null,
            personalized: true,
          ),
        );

        final controller = AccountController.withDependencies(
          nativeCall: (method, args) async {
            switch (method) {
              case 'secretWrite':
                secrets[args['provider'] as String] = args['value'] as String;
                return null;
              case 'secretRead':
                return secrets[args['provider'] as String];
              case 'secretDelete':
                secrets.remove(args['provider'] as String);
                return null;
              default:
                return null;
            }
          },
          qrProviders: {AccountPlatform.netease: neteaseProvider},
        );
        await controller.load();
        await _authorizeQr(tester, controller, AccountPlatform.netease);

        final library = _MemoryLibrary([_localTrack(1)]);
        final deck = PlaybackDeck(OfflineCloudOutput());
        final boundaryKey = GlobalKey();
        final largeEnglish = ValueNotifier(false);
        addTearDown(largeEnglish.dispose);

        await tester.pumpWidget(
          _wrapHome(
            library: library,
            deck: deck,
            accountsController: controller,
            brightness: brightness,
            disableAnimations: reduced,
            boundaryKey: boundaryKey,
            largeEnglish: largeEnglish,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Favorites
        await tester.tap(find.byKey(const ValueKey('nav-favorites')));
        await _pumpCloudIdle(tester);
        expect(find.text('海风与灯塔'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await settleVisibleCovers();
        final favFile = 'cloud_favorites_$tag.png';
        await capture(boundaryKey, favFile);
        if (captureDir != null) captured.add(favFile);

        // 2. Personal Playlists
        await tester.tap(find.byKey(const ValueKey('nav-playlists')));
        await _pumpCloudIdle(tester);
        expect(find.text('深夜编码纯音乐'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await settleVisibleCovers();
        final plFile = 'cloud_playlists_$tag.png';
        await capture(boundaryKey, plFile);
        if (captureDir != null) captured.add(plFile);

        await tester.tap(find.text('每日推荐'));
        await _pumpCloudIdle(tester);
        expect(find.text('聆听山谷'), findsOneWidget);
        expect(find.byKey(const ValueKey('cloud-play-d1')), findsOneWidget);
        expect(find.text('深夜编码纯音乐'), findsNothing);
        await settleVisibleCovers();
        final dailyFile = 'cloud_daily_$tag.png';
        await capture(boundaryKey, dailyFile);
        if (captureDir != null) captured.add(dailyFile);
        if (size.width < 1000) {
          await tester.drag(
            find.byType(CloudTracksView),
            const Offset(0, -400),
          );
          await _pumpCloudIdle(tester);
          expect(find.text('假日午后').hitTestable(), findsOneWidget);
          await settleVisibleCovers();
        }

        // Recommendation playlists remain separate from the daily songs.
        await tester.tap(
          find.byKey(const ValueKey('playlist-mode-recommendations')),
        );
        await _pumpCloudIdle(tester);
        expect(find.text('私人雷达 · 轻声电音'), findsOneWidget);
        expect(find.text('个性化推荐'), findsOneWidget);
        const recCoverUrls = <String>[
          'https://p1.music.126.net/r1.jpg',
          'https://p2.music.126.net/r2.jpg',
          'https://p1.music.126.net/r3.jpg',
        ];
        await settleVisibleCovers();
        expect(tester.takeException(), isNull);
        final recFile = 'cloud_recommendations_$tag.png';
        await capture(
          boundaryKey,
          recFile,
          verifyCoverUrls: size.width >= 1000 ? recCoverUrls : const <String>[],
        );
        if (captureDir != null) captured.add(recFile);

        // 4. Playlist detail
        await tester.tap(find.text('私人雷达 · 轻声电音'));
        await _pumpCloudIdle(tester);
        await settleVisibleCovers();
        expect(find.text('Rainy Prelude'), findsOneWidget);
        expect(tester.takeException(), isNull);
        final detailFile = 'cloud_detail_$tag.png';
        await capture(
          boundaryKey,
          detailFile,
          verifyCoverUrls: size.width >= 1000
              ? const <String>['https://p1.music.126.net/r1.jpg']
              : const <String>[],
        );
        if (captureDir != null) captured.add(detailFile);

        largeEnglish.value = true;
        await _pumpCloudIdle(tester);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('cloud-detail-back')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('rotate-list')).hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('check-list')));
        await _pumpCloudIdle(tester);
        expect(find.text('Playlist check'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Close').last);
        await _pumpCloudIdle(tester);
        if (captureDir != null) {
          await capture(boundaryKey, 'playlist_tools_english_$tag.png');
        }

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        controller.dispose();
        deck.dispose();
        await deck.closed;
      }

      if (captureDir != null) {
        for (final name in captured) {
          final f = File(p.join(captureDir.path, name));
          expect(f.existsSync(), isTrue);
          expect(f.lengthSync(), greaterThan(2048));
        }
      }
    },
  );
}
