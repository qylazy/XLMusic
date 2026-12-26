import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/account_page.dart';
import 'package:xl_music/src/accounts.dart' hide AccountPage;
import 'package:xl_music/src/design.dart';

const apple = AccountPlatform.apple;
const spotify = AccountPlatform.spotify;
const playlist = 'desktop:playlist:1234567890ABCDEF';
const song = 'desktop:track:ABCDABCDABCDABCD';
const spotifySong = '12345678901234567890ab';

final class _Players {
  final calls = <String>[];
  bool playing = true;
  bool closed = false;
  bool denied = false;
  Completer<Object?>? pending;
  Map<String, Object?>? last;
  Future<Object?> call(String method, Map<String, Object?> args) async {
    calls.add(method);
    last = args;
    final music = args['provider'] == 'apple';
    expect(args['provider'], anyOf('apple', 'spotify'));
    final track = {
      'name': '夜航',
      'subtitle': '星云',
      'album': '群岛',
      'durationMs': 189500,
      'id': music ? song : spotifySong,
    };
    switch (method) {
      case 'desktopStatus':
      case 'desktopConnect':
        if (pending != null) return pending!.future;
        if (denied) {
          throw PlatformException(code: 'forbidden', message: '请允许自动化');
        }
        if (closed && method == 'desktopStatus') {
          throw PlatformException(code: 'unavailable');
        }
        closed = false;
        return {'state': playing ? 'playing' : 'paused', 'track': track};
      case 'desktopPlaylists':
        return {
          'items': [
            {'id': playlist, 'name': '本机歌单'},
          ],
          'hasMore': true,
        };
      case 'desktopTracks':
        expect(args['id'], playlist);
        return {
          'items': [track],
          'hasMore': false,
        };
      case 'desktopPlay':
      case 'desktopNext':
      case 'desktopPrevious':
      case 'desktopPause':
      case 'desktopResume':
        playing = method != 'desktopPause';
        return null;
    }
    fail('Unexpected native request $method');
  }
}

Matcher _code(AccountErrorCode code) =>
    isA<AccountException>().having((error) => error.code, 'code', code);

void main() {
  test('Windows media sessions control playback without fabricating library access', () async {
    var playing = true;
    var sentCatalogAction = false;
    final controller = AccountController.withDependencies(nativeCall: (method, arguments) async {
      if (method == 'desktopStatus' || method == 'desktopConnect') {
        return {
          'state': playing ? 'playing' : 'paused',
          'library': false,
          'track': {'id': 'desktop:now', 'name': '当前曲目', 'subtitle': '测试'},
        };
      }
      if (method == 'desktopPause' || method == 'desktopResume') {
        playing = method == 'desktopResume';
        return null;
      }
      sentCatalogAction = true;
      return null;
    });
    addTearDown(controller.dispose);
    for (final platform in [apple, spotify]) {
      await controller.connectPlayer(platform);
      expect(controller.playerStatus(platform)!.track!.name, '当前曲目');
      expect(controller.state(platform).capabilities.canReadPlaylists, isFalse);
      expect(controller.state(platform).capabilities.canControlPlayback, isTrue);
      await controller.pause(platform);
      expect(controller.playerStatus(platform)!.playing, isFalse);
      await controller.resume(platform);
      expect(controller.playerStatus(platform)!.playing, isTrue);
      await expectLater(controller.playlists(platform), throwsA(_code(AccountErrorCode.unsupported)));
      await expectLater(controller.play(platform, platform == apple ? song : spotifySong), throwsA(_code(AccountErrorCode.unsupported)));
      await expectLater(controller.play(platform, 'desktop:now'),
          throwsA(_code(platform == apple ? AccountErrorCode.unsupported : AccountErrorCode.invalidInput)));
      expect(sentCatalogAction, isFalse);
    }
  });

  test('Apple Music desktop reads stable library identifiers, routes controls and rejects cloud commands', () async {
    final native = _Players();
    final c = AccountController.withDependencies(nativeCall: native.call);
    addTearDown(c.dispose);
    await c.connectPlayer(apple);
    expect(native.calls, ['desktopConnect']);
    expect(c.state(apple).desktop, isTrue);
    expect(c.state(apple).authorized, isTrue);
    expect(c.state(apple).capabilities.canReadPlaylists, isTrue);
    expect(c.state(apple).capabilities.canControlPlayback, isTrue);
    expect(c.state(apple).capabilities.canAuthorize, isFalse);
    expect(c.supportsTrackSearch(apple), isFalse);
    expect(c.supportsArtistSearch(apple), isFalse);
    expect(c.supportsRecommendations(apple), isFalse);
    expect(c.supportsLikes(apple), isFalse);
    expect(c.playerStatus(apple)!.track!.album, '群岛');
    final lists = await c.playlists(apple, offset: 4, limit: 1);
    expect(lists.nextOffset, 5);
    expect(native.last, {'provider': 'apple', 'offset': 4, 'limit': 1});
    final tracks = await c.tracks(apple, lists.items.single.id);
    expect(tracks.items.single.durationMs, 189500);
    expect(tracks.items.single.subtitle, '星云');
    await c.play(apple, tracks.items.single.id);
    await c.pause(apple);
    expect(c.playerStatus(apple)!.playing, isFalse);
    await c.resume(apple);
    await c.controlPlayer(apple, DesktopPlayerAction.next);
    expect(c.playerStatus(apple)!.playing, isTrue);
    await expectLater(
      c.login(apple),
      throwsA(_code(AccountErrorCode.unsupported)),
    );
    await expectLater(
      c.tracks(apple, song),
      throwsA(_code(AccountErrorCode.invalidInput)),
    );
    await expectLater(
      c.play(apple, playlist),
      throwsA(_code(AccountErrorCode.invalidInput)),
    );
    await c.logout(apple);
    expect(c.state(apple).desktop, isFalse);
    expect(c.playerStatus(apple), isNull);
    expect(native.calls, [
      'desktopConnect',
      'desktopPlaylists',
      'desktopTracks',
      'desktopPlay',
      'desktopStatus',
      'desktopPause',
      'desktopStatus',
      'desktopResume',
      'desktopStatus',
      'desktopNext',
      'desktopStatus',
    ]);
  });

  test('Spotify desktop without Client ID gets transport only and never claims imported likes', () async {
    final native = _Players();
    final c = AccountController.withDependencies(nativeCall: native.call);
    addTearDown(c.dispose);
    await c.connectPlayer(spotify);
    expect(c.state(spotify).capabilities.canReadPlaylists, isFalse);
    expect(c.state(spotify).capabilities.canControlPlayback, isTrue);
    expect(c.supportsLikes(spotify), isFalse);
    expect(c.supportsArtistSearch(spotify), isFalse);
    expect(c.supportsTrackSearch(spotify), isFalse);
    expect(c.playerStatus(spotify)!.track!.id, spotifySong);
    await c.play(spotify, spotifySong);
    await expectLater(
      c.readSpotifyProfile(),
      throwsA(_code(AccountErrorCode.unsupported)),
    );
    await expectLater(
      c.playlists(spotify),
      throwsA(_code(AccountErrorCode.unsupported)),
    );
    await expectLater(
      c.likes(spotify),
      throwsA(_code(AccountErrorCode.unsupported)),
    );
    await c.setEnabled(spotify, false);
    expect(c.playerStatus(spotify), isNull);
    await c.setEnabled(spotify, true);
    expect(c.state(spotify).authorized, isTrue);
    await c.logout(spotify);
    expect(native.calls, [
      'desktopConnect',
      'desktopPlay',
      'desktopStatus',
      'desktopStatus',
    ]);
  });

  test('Only explicit connect may launch, silently restore both, tolerate closed player and reconnect', () async {
    final root = await Directory.systemTemp.createTemp('xl-players-');
    addTearDown(() => root.delete(recursive: true));
    final native = _Players();
    AccountController build() =>
        AccountController.withDependencies(root: root, nativeCall: native.call);
    final first = build();
    await first.load();
    expect(native.calls, isEmpty);
    await first.connectPlayer(apple);
    await first.connectPlayer(spotify);
    first.dispose();
    native.calls.clear();
    final restored = build();
    await restored.load();
    expect(native.calls, ['desktopStatus', 'desktopStatus']);
    expect(restored.state(apple).authorized, isTrue);
    expect(restored.state(spotify).authorized, isTrue);
    restored.dispose();
    native.calls.clear();
    native.closed = true;
    final reopened = build();
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.state(apple).authorized, isFalse);
    expect(reopened.state(apple).desktop, isTrue);
    expect(reopened.state(spotify).authorized, isFalse);
    expect(native.calls, ['desktopStatus', 'desktopStatus']);
    await reopened.connectPlayer(apple);
    expect(reopened.state(apple).authorized, isTrue);
    expect(native.calls.last, 'desktopConnect');
    expect(
      (await root
              .list(recursive: true)
              .where((e) => e is File)
              .cast<File>()
              .asyncMap((file) => file.readAsString())
              .join())
          .contains('夜航'),
      isFalse,
    );
  });

  test('permission denied, malformed statuses and unsupported providers cannot install a linked session', () async {
    final native = _Players()..denied = true;
    final c = AccountController.withDependencies(nativeCall: native.call);
    addTearDown(c.dispose);
    await expectLater(
      c.connectPlayer(apple),
      throwsA(_code(AccountErrorCode.forbidden)),
    );
    expect(c.state(apple).installed, isFalse);
    await expectLater(
      c.connectPlayer(AccountPlatform.kugou),
      throwsA(_code(AccountErrorCode.unsupported)),
    );
    native.pending = Completer<Object?>()
      ..complete({
        'state': 'playing',
        'track': {'id': 'spoof', 'name': 'Bad'},
      });
    await expectLater(
      c.connectPlayer(spotify),
      throwsA(_code(AccountErrorCode.invalidResponse)),
    );
    expect(c.state(spotify).installed, isFalse);
    expect(native.calls, ['desktopConnect', 'desktopConnect']);
  });

  testWidgets(
    'Onboarding one click, album, compact controls, refresh and disconnect',
    (tester) async {
      final native = _Players();
      final c = AccountController.withDependencies(nativeCall: native.call);
      addTearDown(c.dispose);
      await c.load();
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 460);
      await tester.pumpWidget(
        MaterialApp(
          theme: musicTheme(Brightness.dark),
          home: Scaffold(body: AccountPage(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      expect(native.calls, isEmpty);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap(find.byKey(const ValueKey('desktop-connect-spotify')));
      expect(find.text('本机已连接'), findsOneWidget);
      expect(find.text('夜航'), findsOneWidget);
      expect(find.text('星云 · 群岛'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tap(find.byTooltip('暂停本机播放'));
      await tap(find.byTooltip('继续本机播放'));
      await tap(find.byTooltip('本机下一首'));
      await tap(find.byTooltip('本机上一首'));
      await tap(find.byTooltip('刷新本机播放状态'));
      expect(native.calls.where((m) => m == 'desktopConnect').length, 1);
      expect(
        native.calls,
        containsAll([
          'desktopPause',
          'desktopResume',
          'desktopNext',
          'desktopPrevious',
        ]),
      );
      await tap(find.text('断开连接'));
      expect(c.state(spotify).desktop, isFalse);
      expect(find.text('夜航'), findsNothing);
    },
  );
}
