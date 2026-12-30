// Hidden Windows bundle self-test. No user settings, output device, account,
// entitlement, plugin downloads, remote services or external browser required.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show Endian;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts.dart';
import 'cloud_library.dart';
import 'cloud_playback.dart';
import 'collection_store.dart';
import 'cover_store.dart';
import 'desktop_lyrics.dart';
import 'desktop_lyrics_protocol.dart';
import 'home.dart';
import 'library.dart';
import 'local_audio.dart';
import 'playback.dart';
import 'plugin_registry.dart';
import 'sense/controller.dart';
import 'sense/memory.dart';
import 'sense/models.dart';
import 'sources.dart';

Future<void> verifyWindowsPackage(
  void Function(Library, NativeDeck, SourceStore) mount,
) async {
  var stage = 21;
  // The native runner suppresses its window and selects a temporary store
  // before Dart starts. Fail closed if either end didn't select that mode.
  const account = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
  final watchdog = Timer(const Duration(seconds: 80), () => exit(stage));
  Directory? sandbox;
  NativeDeck? deck;
  var frameworkFailed = false;
  FlutterError.onError = (details) {
    frameworkFailed = true;
    FlutterError.presentError(details);
  };
  var status = 0;
  void check(bool ok) {
    if (!ok) throw StateError('Package check failed at stage $stage');
  }

  try {
    check(await account.invokeMethod<bool>('verification') == true);
    const window = MethodChannel('com.xinglanzhenke.xlmusic/window');
    for (final language in ['en', 'zh']) {
      check(
        await window.invokeMethod<String>('language', language) == language,
      );
    }
    final root = sandbox = await Directory.systemTemp.createTemp('xl-package ');
    stage = 22;
    await initializeBundledCore();
    final library = LocalLibrary(root);
    final wav = File(p.join(root.path, '本机 音频.wav'));
    await wav.writeAsBytes(_fixture());
    check(await importTracks(dbPath: library.db, paths: [wav.path]) == 1);
    final song = (await library.search('音频', 0, 5)).single;
    check(song.durationMs == 6000);
    stage = 23;
    final store = LocalFeatureStore(root);
    final vector = await store.analyze(song.path);
    check(validAudioFeatures(vector) && (vector![11] - 120).abs() < 2);
    await store.update([], [
      AudioFeatureRow(path: song.path, stamp: 'v1', data: jsonEncode(vector)),
    ]);
    check((await store.read()).single.path == song.path);
    await File(p.join(root.path, 'cover.png')).writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    final cover = await CoverStore.instance.load(song);
    check(cover != null);
    stage = 24;
    final sources = SourceStore(root);
    final package = await rootBundle.load('assets/plugins/sense.xlplugin');
    check(
      (await sources.inspectBytes(Uint8List.sublistView(package))).id ==
          'org.xlmusic.sense',
    );
    stage = 25;
    for (final (key, provider) in [
      ('secret', 'netease'),
      ('aiSecret', 'chatgpt'),
    ]) {
      final args = {'provider': provider};
      const probe = 'offline fixture 测试';
      check(await account.invokeMethod<String>('${key}Read', args) == null);
      await account.invokeMethod<void>('${key}Write', {
        ...args,
        'value': probe,
      });
      check(await account.invokeMethod<String>('${key}Read', args) == probe);
      await account.invokeMethod<void>('${key}Delete', args);
      check(await account.invokeMethod<String>('${key}Read', args) == null);
    }
    stage = 30;
    final lyrics = WindowsLyricsTransport();
    try {
      await lyrics.send({'type': 'hello'});
      await lyrics.send({
        'type': 'snapshot',
        'title': 'Sample',
        'artist': '测试',
        'cover': cover,
        'durationMs': 6000,
        'positionMs': 300,
        'playing': false,
        'showWords': true,
        'appearance': const DesktopAppearance(
          desktop: true,
          island: true,
        ).toJson(),
        'lines': [
          {
            'startMs': 0,
            'endMs': 1500,
            'text': '测试',
            'translation': 'Test\ncè shì',
            'words': [
              {'text': '测试', 'startMs': 0, 'endMs': 1500},
            ],
          },
        ],
      });
      await lyrics.send({'type': 'verifyLayout'});
      await lyrics.send({'type': 'clock', 'positionMs': 900, 'playing': true});
      await lyrics.send({'type': 'clear'});
    } finally {
      await lyrics.close();
    }
    stage = 26;
    final engine = deck = await NativeDeck.create(
      systemSession: false,
      root: root,
    );
    final native = engine.player.platform as NativePlayer;
    await native.setProperty('ao', 'null');
    await native.setProperty('vo', 'null');
    await native.setProperty('mute', 'yes');
    stage = 31;
    await verifyDesktopSense(root, library, engine, song);
    stage = 26;
    await engine.open([song], 0);
    for (
      var i = 0;
      i < 150 && engine.position.value.inMilliseconds < 100;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    check(engine.playing && engine.position.value.inMilliseconds >= 100);
    await engine.pause();
    await engine.seek(const Duration(seconds: 2));
    await engine.prepareForExit();
    engine.dispose();
    await engine.closed;
    deck = null;
    stage = 27;
    final restored = deck = await NativeDeck.create(
      systemSession: true,
      root: root,
    );
    check(restored.current?.path == song.path && !restored.playing);
    stage = 28;
    mount(library, restored, sources);
    bool hasHome(Element root) {
      if (root.widget is Home) return true;
      var result = false;
      root.visitChildren((child) {
        result = result || hasHome(child);
      });
      return result;
    }

    for (var i = 0; i < 160; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final element = WidgetsBinding.instance.rootElement;
      if (element != null && hasHome(element)) break;
    }
    check(hasHome(WidgetsBinding.instance.rootElement!) && !frameworkFailed);
    stage = 38;
    check(
      await WidgetsBinding.instance.handleRequestAppExit() ==
          AppExitResponse.exit,
    );
    runApp(const SizedBox.shrink());
    await WidgetsBinding.instance.endOfFrame;
    check(!frameworkFailed);
  } catch (error, trace) {
    debugPrint(
      'Windows package verification stage $stage: ${error.runtimeType}\n$trace',
    );
    status = stage;
  } finally {
    // Preserve the first failure. An exception escaping a GUI entrypoint
    // leaves the runner alive until the watchdog reports the wrong stage.
    stage = status == 0 ? 33 : status;
    if (deck != null) {
      try {
        deck.dispose();
        await deck.closed.timeout(const Duration(seconds: 12));
      } catch (error) {
        if (status == 0) status = error is TimeoutException ? 34 : 33;
      }
    }
    stage = status == 0 ? 29 : status;
    if (sandbox != null) {
      try {
        await cleanVerificationDirectory(sandbox);
      } catch (error) {
        if (status == 0) {
          status = error is FileSystemException
              ? switch (error.osError?.errorCode) {
                  5 => 35,
                  32 || 33 => 36,
                  145 => 37,
                  _ => 29,
                }
              : 29;
        }
      }
    }
    watchdog.cancel();
  }
  if (status == 0 && frameworkFailed) status = 28;
  exit(status);
}

/// Only called for an isolated, generated directory. The last media handle
/// can outlive player.dispose() by five seconds on Windows. Retry transient
/// locks and races with the final pending write, never hide a permanent error.
Future<void> cleanVerificationDirectory(Directory root) async {
  for (var attempt = 0; ; attempt++) {
    try {
      await root.delete(recursive: true);
      return;
    } on FileSystemException catch (error) {
      if ((error is PathNotFoundException ||
              const {2, 3}.contains(error.osError?.errorCode)) &&
          !await root.exists()) {
        return;
      }
      if (attempt >= 16 ||
          !const {2, 3, 5, 32, 33, 145}.contains(error.osError?.errorCode)) {
        rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 45 * (attempt + 1)));
    }
  }
}

/// Runs in the isolated package check only. Exercise the bundled worker,
/// a real local mix and a disk round trip, without accounts or an AI key.
Future<void> verifyDesktopSense(
  Directory sandbox,
  Library library,
  Deck deck,
  LibraryTrack song, {
  String? workerPath,
}) async {
  final scratch = await sandbox.createTemp('推荐 ');
  final sources = SourceStore(scratch, workerPath: workerPath);
  final plugin = await sources.inspectBytes(
    Uint8List.sublistView(
      await rootBundle.load('assets/plugins/sense.xlplugin'),
    ),
  );
  await sources.install(plugin);
  final plugins = PluginRegistry(sources);
  final accounts = AccountController.withDependencies();
  final cloud = CloudLibrary(accounts, plugins: plugins);
  final player = CloudPlayback(deck, accounts, plugins: plugins);
  final store = CollectionStore(null, deck, library);
  try {
    await plugins.load();
    final controller = SenseController(
      scratch,
      store,
      cloud,
      player,
      plugins,
      null,
    );
    final id = senseTrackId(song);
    try {
      await controller.load(store.load());
      controller.select(plugins.recommender(plugin.id)!);
      await controller.memory.setEnabled(true);
      await store.toggleFavorite(song);
      await controller.generate();
      if (id == null ||
          !controller.ready ||
          controller.budget.calls != 0 ||
          !controller.results.any((result) => result.id == id)) {
        throw StateError('Local selection did not include the fixture');
      }
      await controller.flush();
    } finally {
      controller.dispose();
    }
    final memory = SenseMemory(scratch, deck, store);
    try {
      await memory.load();
      if (memory.events
              .where((event) => event.id == id && event.reason == 'favorite')
              .length !=
          1) {
        throw StateError('Favorite signal failed to round-trip');
      }
    } finally {
      memory.dispose();
    }
  } finally {
    store.dispose();
    player.dispose();
    cloud.dispose();
    accounts.dispose();
    plugins.dispose();
  }
}

Uint8List _fixture() {
  const rate = 16000;
  final pcm = ByteData(44 + 2 * rate * 6);
  final bytes = pcm.buffer.asUint8List();
  void u16(int i, int v) => pcm.setUint16(i, v, Endian.little);
  void u32(int i, int v) => pcm.setUint32(i, v, Endian.little);
  bytes.setAll(0, 'RIFF'.codeUnits);
  u32(4, bytes.length - 8);
  bytes.setAll(8, 'WAVEfmt '.codeUnits);
  u32(16, 16);
  u16(20, 1);
  u16(22, 1);
  u32(24, rate);
  u32(28, rate * 2);
  u16(32, 2);
  u16(34, 16);
  bytes.setAll(36, 'data'.codeUnits);
  u32(40, bytes.length - 44);
  for (var i = 0; i < rate * 6; i++) {
    final t = i / rate;
    final sample =
        math.sin(2 * math.pi * 225 * t) *
        (.1 + .9 * math.exp(-10 * (2 * t % 1)));
    pcm.setInt16(44 + 2 * i, (sample * 24000).round(), Endian.little);
  }
  return bytes;
}
