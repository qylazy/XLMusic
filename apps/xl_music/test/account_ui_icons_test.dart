import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/account_ui.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/cloud_collection_art.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/music_row_ui.dart';

import 'review_frame.dart';

AssetImage _asset(AccountPlatform platform) =>
    AssetImage('assets/platforms/${platform.name}-music.png');

void main() {
  setUpAll(loadReviewFonts);

  test('six native bindings expose unique v2 identities, scoped capabilities and bundled icons', () {
    final native = AccountPluginManifest.builtins;
    expect(native.keys, unorderedEquals(AccountPlatform.values));
    expect(native, hasLength(6));
    for (final strings in [
      native.keys.map((p) => p.id),
      native.keys.map((p) => p.iconAsset),
      native.keys.map((p) => p.badge),
    ]) {
      expect(strings.toSet(), hasLength(native.length));
    }
    for (final platform in native.keys) {
      expect(platform.hostManaged, isTrue);
      expect(platform.apiVersion, 2);
      expect(platform.iconAsset, _asset(platform).assetName);
      expect(platform.color, matches(RegExp(r'^#[0-9A-F]{6}$')));
      expect(
        platform.permissions,
        containsAll(['library.playlists', 'catalog.fetch', 'artwork.fetch']),
      );
      expect(
        platform.allows('audio.resolve'),
        const {
          AccountPlatform.netease,
          AccountPlatform.qq,
          AccountPlatform.kugou,
          AccountPlatform.soda,
        }.contains(platform),
      );
      expect(
        platform.permissions.toSet(),
        hasLength(platform.permissions.length),
      );
      expect(platform.manifest.hosts, isNotEmpty);
    }
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      'bundled platform icons in account, QR, filter and title sizes (${brightness.name})',
      (tester) async {
        final boundary = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: musicTheme(brightness),
            home: Scaffold(
              body: Builder(
                builder: (context) => RepaintBoundary(
                  key: boundary,
                  child: ColoredBox(
                    color: context.palette.canvas,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final platform in AccountPlatform.values)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 16,
                              children: [
                                for (final size in const [44.0, 34.0, 23.0])
                                  AccountPlatformIcon(
                                    platform: platform,
                                    size: size,
                                  ),
                                SizedBox(
                                  width: 145,
                                  child: MusicTrackTitle(
                                    title: musicPlatformName(platform),
                                    sourceLabel: musicPlatformName(platform),
                                    color: context.palette.ink,
                                    platform: platform,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final context = tester.element(find.byType(Scaffold));
        await tester.runAsync(
          () => Future.wait([
            for (final platform in AccountPlatform.values)
              precacheImage(_asset(platform), context),
          ]),
        );
        await tester.pumpAndSettle();
        for (final platform in AccountPlatform.values) {
          final images = find.image(_asset(platform));
          expect(images, findsNWidgets(4));
          expect(images.evaluate().map((e) => e.size), [
            for (final size in const [44.0, 34.0, 23.0, 18.0])
              Size.square(size),
          ]);
          expect(
            find.descendant(
              of: find.byTooltip(musicPlatformName(platform)),
              matching: images,
            ),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        await captureReviewFrame(
          tester,
          boundary,
          'platform-icons-${brightness.name}',
        );
      },
    );
  }

  testWidgets('local tracks and plugin art retain their own identities', (
    tester,
  ) async {
    final png = await tester.runAsync(
      () => rootBundle.load(_asset(AccountPlatform.kugou).assetName),
    );
    PluginPlatform plugin(String id, String? icon) => PluginPlatform(
      id: 'example.$id',
      displayName: 'Example',
      badge: 'ST',
      color: '#5166BD',
      iconPng: icon,
      actions: const [],
      permissions: const [],
    );
    final image = plugin(
      'image',
      base64Encode(
        png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              const AccountPlatformIcon(platform: null, size: 18),
              AccountPlatformIcon(platform: image, size: 18),
              AccountPlatformIcon(platform: plugin('name', null), size: 18),
              AccountPlatformIcon(
                platform: plugin('broken', 'not-a-png'),
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.laptop_mac_rounded), findsOneWidget);
    expect(find.text('ST'), findsNWidgets(2));
    expect(tester.widget<Image>(find.byType(Image)).image, isA<MemoryImage>());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'covers stay unobstructed and the title retains its platform tooltip',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                CloudPlaylistArt(
                  seed: 17,
                  platform: AccountPlatform.qq,
                  size: 64,
                  loadOriginal: false,
                ),
                SizedBox(
                  width: 100,
                  child: MusicTrackTitle(
                    title: 'A long song title that must truncate before its platform icon',
                    color: Colors.black,
                    platform: AccountPlatform.qq,
                    sourceLabel: 'QQ 音乐 · Example',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final art = find.byType(CloudPlaylistArt);
      expect(tester.widget<CloudPlaylistArt>(art).showBadge, isFalse);
      expect(
        find.descendant(of: art, matching: find.byType(AccountPlatformIcon)),
        findsNothing,
      );
      expect(find.byTooltip('QQ 音乐 · Example'), findsOneWidget);
      expect(find.image(_asset(AccountPlatform.qq)), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
