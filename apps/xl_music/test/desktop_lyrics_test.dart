import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_music/src/design.dart';
import 'package:xl_music/src/desktop_lyrics_settings.dart';
import 'package:path/path.dart' as p;
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_lyrics/xl_lyrics.dart';
import 'package:xl_music/src/desktop_lyrics.dart';
import 'package:xl_music/src/desktop_lyrics_protocol.dart';
import 'package:xl_music/src/lyrics_controller.dart';
import 'package:xl_music/src/playback.dart';

final class _Deck extends Deck {
  @override
  Future<void> open(List<LibraryTrack> items, int start) async {
    tracks = items;
    await jump(start);
  }

  @override
  Future<void> jump(int index) async {
    this.index = index;
    duration = Duration(milliseconds: current?.durationMs ?? 0);
    position.value = Duration.zero;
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
  Future<void> setVolume(double value) async => volume = value;
}

const _tracks = [
  LibraryTrack(
    path: '/private/secret/track-1.mp3',
    title: '第一首',
    artist: '歌手',
    album: 'private-album',
    durationMs: 9000,
  ),
  LibraryTrack(
    path: '/private/secret/track-2.mp3',
    title: '第二首',
    artist: 'file:///private/artist-token',
    album: 'private-album',
    durationMs: 9000,
  ),
];

final class _Lyrics implements LyricProvider {
  @override
  LyricSource get source => LyricSource.qq;
  @override
  Set<String> get hosts => const {};

  @override
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query) async =>
      [
        LyricCandidate(
          source: source,
          id: 'private-source-id',
          title: query.title,
          artist: query.artist,
          durationMs: query.durationMs,
          extra: const {'credential': 'private-provider-token'},
        ),
      ];

  @override
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate) async {
    if (candidate.title != '第一首') return null;
    return const LyricPayload(
      text: '[00:01]初夏\n[00:05]接着唱',
      translation: '[00:01]Summer',
      romanization: '[00:01]chu xia',
      wordTimings: {
        1000: [
          LyricWord(text: '初', startMs: 1000, endMs: 1500),
          LyricWord(text: '夏', startMs: 1600, endMs: 2000),
        ],
      },
    );
  }
}

Future<void> _until(bool Function() test) async {
  final watch = Stopwatch()..start();
  while (!test()) {
    if (watch.elapsed > const Duration(seconds: 7)) {
      fail('Timed out waiting for a desktop lyrics event');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('island placement is optional, bounded and survives a restart', () {
    final legacy = const DesktopAppearance(island: true).toJson();
    expect(legacy, isNot(contains('islandTop')));
    expect(legacy, isNot(contains('hideIslandLandscape')));
    final restored = DesktopAppearance.read(legacy);
    expect(restored.islandTop, 5);
    expect(restored.hideIslandLandscape, isFalse);
    final settings = DesktopAppearance.read({
      ...legacy,
      'hideIslandLandscape': true,
      'islandTop': 1200,
    });
    expect(settings.islandTop, 96);
    expect(
      DesktopAppearance.read(settings.toJson()).hideIslandLandscape,
      isTrue,
    );
    expect(DesktopAppearance.read({'islandTop': -1}).islandTop, 0);
    expect(DesktopAppearance.read({'islandTop': '12'}).islandTop, 5);
  });

  test(
    'Windows lyrics share the snapshot protocol and validate controls',
    () async {
      const channel = MethodChannel('com.xinglanzhenke.xlmusic/desktop-lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final transport = WindowsLyricsTransport();
      addTearDown(transport.close);
      final controls = <(String, int?)>[];
      transport.onControl = (action, position) =>
          controls.add((action, position));
      Future<void> tap(String action, [Object? time]) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('control', {'action': action, 'positionMs': time}),
          ),
          (_) {},
        );
      }

      await transport.send({'type': 'hello'});
      final snapshot = desktopLyricsSnapshot(
        title: 'C:\\private\\music\\file.wav',
        artist: 'Sample',
        duration: 5000,
        position: 750,
        playing: false,
        synced: true,
        lines: const [],
      );
      await transport.send({
        ...snapshot.fields,
        'cover': Uint8List.fromList([1, 2]),
      });
      await transport.send({'type': 'clock', 'positionMs': 1000});
      await tap('next');
      await tap('seek', 1000);
      await tap('seek', '-1');
      await tap('seek', -1);
      await tap('seek', desktopLyricsMaxTime + 1);
      await tap('invalid');
      await transport.close();
      await tap('toggle');
      expect(controls, [('next', null), ('seek', 1000)]);
      expect(calls.map((call) => call.method), [
        'hello',
        'snapshot',
        'clock',
        'close',
      ]);
      expect(calls[1].arguments['title'], isNot(contains('private')));
      expect(calls[1].arguments['cover'], [1, 2]);
      await expectLater(
        transport.send({'type': 'hello'}),
        throwsFormatException,
      );
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'desktop controls and website fit a small window without launching a browser ($brightness)',
      (tester) async {
        const channel = MethodChannel(
          'com.xinglanzhenke.xlmusic/desktop-lyrics',
        );
        final messenger = tester.binding.defaultBinaryMessenger;
        final messages = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          messages.add(call.method);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(640, 460);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final deck = _Deck();
        final lyrics = LyricsController(deck, providers: [_Lyrics()]);
        final controller = DesktopLyricsController(
          null,
          deck,
          lyrics,
          nativeTransport: WindowsLyricsTransport.new,
        );
        addTearDown(() {
          controller.dispose();
          lyrics.dispose();
          deck.dispose();
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: musicTheme(brightness),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      showDesktopLyricsSettings(context, controller),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.textContaining('由「歌词桌面」提供'), findsOneWidget);
        await tester.tap(find.byType(Switch).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('贴合刘海'));
        await tester.pumpAndSettle();
        expect(controller.appearance.attachToNotch, isTrue);
        await tester.tap(find.text('悬浮胶囊'));
        await tester.pumpAndSettle();
        expect(controller.appearance.attachToNotch, isFalse);
        await tester.tap(find.byType(Switch).first);
        await tester.pumpAndSettle();
        final desktop = find.byType(Switch).last;
        await tester.ensureVisible(desktop);
        await tester.pumpAndSettle();
        await tester.tap(desktop);
        await tester.pumpAndSettle();
        expect(controller.appearance.desktop, isTrue);
        expect(find.text('锁定面板'), findsOneWidget);
        expect(find.byType(Slider), findsNWidgets(2));
        final opacity = find.byType(Slider).last;
        await tester.ensureVisible(opacity);
        await tester.pumpAndSettle();
        for (final value in [0, 100]) {
          final rect = tester.getRect(opacity);
          await tester.dragFrom(
            rect.center,
            Offset(value == 0 ? -rect.width : rect.width, 0),
          );
          await tester.pumpAndSettle();
          expect(controller.appearance.opacity, value);
          expect(find.text('$value%'), findsOneWidget);
          expect(
            tester.getBottomLeft(find.text('背景不透明度')).dy,
            lessThan(tester.getTopLeft(opacity).dy),
          );
          expect(tester.getRect(find.byType(Slider).first).left, rect.left);
          expect(tester.getRect(find.byType(Slider).first).right, rect.right);
        }
        await tester.tap(find.text('更多设置'));
        await tester.pumpAndSettle();
        expect(find.text('歌词桌面官网'), findsOneWidget);
        expect(find.text('https://gc.xinglanzhenke.com/'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await controller.setEnabled(false);
        expect(
          messages,
          containsAllInOrder(['hello', 'close', 'hello', 'close']),
        );
      },
    );
  }
  test('receiver replies require bounded and complete lines', () async {
    expect(
      await desktopLyricsReplies(
        Stream.fromIterable([utf8.encode('a'), utf8.encode('b\nc\n')]),
      ).map(utf8.decode).toList(),
      ['ab', 'c'],
    );
    for (final response in [
      List.filled(257, 32),
      [123],
      [10],
    ]) {
      await expectLater(
        desktopLyricsReplies(Stream.value(response)).drain<void>(),
        throwsFormatException,
      );
    }
  });

  group('offline macOS bridge', skip: !Platform.isMacOS, () {
    late Directory temporary;
    late Directory settings;
    late File events;
    late _Deck deck;
    late LyricsController lyrics;
    DesktopLyricsController? bridge;

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('xl-desktop-test-');
      settings = Directory(p.join(temporary.path, 'settings'));
      events = File(p.join(temporary.path, 'wire.jsonl'));
      deck = _Deck();
      lyrics = LyricsController(
        deck,
        providers: [_Lyrics()],
        debounce: Duration.zero,
      );
      await lyrics.initialized;
      await lyrics.install([LyricSource.qq]);
      bridge = null;
    });

    tearDown(() async {
      if (bridge != null) {
        await bridge!.setEnabled(false);
        bridge!.dispose();
      }
      lyrics.dispose();
      deck.dispose();
      await temporary.delete(recursive: true);
    });

    List<Map<String, dynamic>> wire() {
      if (!events.existsSync()) return [];
      // The producer can be between its write and newline when tests poll.
      final rows = events.readAsStringSync().split('\n')..removeLast();
      return rows
          .map((row) => jsonDecode(row) as Map<String, dynamic>)
          .toList();
    }

    Future<String> fixture({
      bool controls = false,
      bool wrongSequence = false,
      bool stall = false,
    }) async {
      final program = File(p.join(temporary.path, 'xl-lyrics-desktop'));
      await program.writeAsString('''#!/usr/bin/python3
import json, os, sys, time
controls = ${controls ? 'True' : 'False'}
assert sys.argv[1:] == ["--stdio-v1"]
for line in sys.stdin:
    msg = json.loads(line)
    assert msg["v"] == 1
    with open(${jsonEncode(events.path)}, "a", encoding="utf-8") as trace:
        trace.write(json.dumps(dict(pid=os.getpid(), **msg)) + "\\n")
    if ${stall ? 'True' : 'False'}:
        continue
    reply = "ready" if msg["type"] == "hello" else "ack"
    print(json.dumps(dict(v=1, type=reply, seq=msg["seq"] + ${wrongSequence ? 1 : 0})), flush=True)
    if controls and msg["type"] == "snapshot":
        controls = False
        for action in ["toggle", "seek", "next", "previous"]:
            time.sleep(0.15)
            event = dict(v=1, type="control", action=action)
            if action == "seek":
                event["positionMs"] = 3400
            print(json.dumps(event), flush=True)
''');
      final chmod = await Process.run('/bin/chmod', ['+x', program.path]);
      expect(chmod.exitCode, 0, reason: chmod.stderr.toString());
      return program.path;
    }

    test(
      'island controls arrive between ACKs while playback is paused',
      () async {
        final c = bridge = DesktopLyricsController(
          settings,
          deck,
          lyrics,
          helperPath: await fixture(controls: true),
        );
        await deck.open(_tracks, 0);
        await c.updateAppearance(island: true);
        await _until(() => deck.playing);
        await _until(() => deck.position.value.inMilliseconds == 3400);
        await _until(() => deck.index == 1);
        await _until(() => deck.index == 0);
        expect(c.connected, isTrue);
        expect(wire().where((row) => row['type'] == 'hello'), hasLength(1));
      },
    );

    test(
      'built-in displays sync independently, persist and stop together',
      () async {
        final helper = await fixture();
        final c = bridge = DesktopLyricsController(
          settings,
          deck,
          lyrics,
          helperPath: helper,
        );
        await c.load();
        expect(c.appearance.desktop, isFalse);
        await deck.open(_tracks, 0);
        await c.updateAppearance(island: true);
        await _until(() => c.connected);
        expect(
          wire().lastWhere((r) => r['type'] == 'snapshot')['appearance'],
          containsPair('desktop', false),
        );
        expect(c.appearance.attachToNotch, isFalse);
        await c.updateAppearance(attachToNotch: true);
        await _until(
          () => wire().any((r) => r['appearance']?['attachToNotch'] == true),
        );
        await Future.wait([
          c.updateAppearance(desktop: true),
          c.updateAppearance(
            locked: true,
            alignment: 'right',
            size: 34,
            opacity: 0,
            info: false,
          ),
        ]);
        await _until(
          () => wire().any((r) => r['appearance']?['locked'] == true),
        );
        expect(c.appearance.island, isTrue);
        await c.updateAppearance(island: false);
        await _until(
          () => wire().any((r) => r['appearance']?['island'] == false),
        );
        expect(c.enabled, isTrue);
        final saved = c.appearance.toJson();
        c.dispose();
        final restored = bridge = DesktopLyricsController(
          settings,
          deck,
          lyrics,
          helperPath: helper,
        );
        await restored.load();
        expect(restored.appearance.toJson(), saved);
        await restored.updateAppearance(desktop: false);
        expect(restored.enabled, isFalse);
        expect(restored.connected, isFalse);
      },
    );

    test(
      'install, explicit consent, clock, translations, switching and reconnect',
      () async {
        final helper = await fixture();
        bridge = DesktopLyricsController(
          settings,
          deck,
          lyrics,
          helperPath: helper,
        );
        final controller = bridge!;
        await controller.load();
        expect(controller.installed, isFalse);
        expect(controller.enabled, isFalse);
        await controller.setEnabled(true);
        expect(controller.enabled, isFalse);
        await controller.install();
        expect(controller.installed, isTrue);
        expect(controller.enabled, isFalse);
        expect(events.existsSync(), isFalse);

        await deck.open(_tracks, 0);
        await deck.toggle();
        await _until(() => lyrics.lines.isNotEmpty);
        await controller.setEnabled(true);
        await _until(() => controller.connected);
        final first = wire().singleWhere((row) => row['type'] == 'snapshot');
        expect(first, containsPair('title', '第一首'));
        expect(first, containsPair('playing', true));
        final line = (first['lines'] as List).first as Map<String, dynamic>;
        expect(line, containsPair('startMs', 1000));
        expect(line, containsPair('endMs', 5000));
        expect(line, containsPair('translation', 'Summer'));
        expect((line['words'] as List).last, {
          'text': '夏',
          'startMs': 1600,
          'endMs': 2000,
        });
        final initialPid = first['pid'] as int;

        await lyrics.setDisplay(
          words: false,
          translation: false,
          romanization: true,
        );
        await _until(
          () => wire().any((row) {
            if (row['type'] == 'snapshot' && row['lines'] is List) {
              final lines = row['lines'] as List;
              if (lines.isNotEmpty) {
                final line = lines.first as Map;
                return line['translation'] == 'chu xia' &&
                    (line['words'] as List).isEmpty;
              }
            }
            return false;
          }),
        );

        await deck.toggle();
        await _until(
          () => wire().any(
            (row) =>
                row['type'] == 'clock' &&
                row['playing'] == false &&
                row['positionMs'] == 0,
          ),
        );
        await deck.seek(const Duration(milliseconds: 1700));
        await _until(
          () => wire().any(
            (row) =>
                row['type'] == 'clock' &&
                row['playing'] == false &&
                row['positionMs'] == 1700,
          ),
        );
        await deck.jump(1);
        await _until(() => wire().any((row) => row['title'] == '第二首'));
        final next = wire().firstWhere((row) => row['title'] == '第二首');
        expect(next, containsPair('lines', isEmpty));
        expect(next, containsPair('artist', ''));
        expect(next, containsPair('positionMs', 0));

        expect(Process.killPid(initialPid, ProcessSignal.sigkill), isTrue);
        await _until(
          () => wire().any(
            (row) => row['pid'] != initialPid && row['title'] == '第二首',
          ),
        );
        await _until(() => controller.connected);
        final rows = wire();
        final replacement = rows.firstWhere((row) => row['pid'] != initialPid);
        expect(replacement, containsPair('seq', 0));
        expect(replacement, containsPair('type', 'hello'));
        expect(events.readAsStringSync(), isNot(contains('private-')));
        expect(
          jsonDecode(
            File(p.join(settings.path, 'desktop-lyrics-v1.json'))
                .readAsStringSync(),
          ),
          {'v': 1, 'enabled': true},
        );

        await controller.setEnabled(false);
        expect(controller.enabled, isFalse);
        expect(controller.connected, isFalse);
        expect(
          Process.killPid(replacement['pid'] as int, ProcessSignal.sigcont),
          isFalse,
        );
        final stopped = wire().length;
        await deck.toggle();
        await deck.jump(0);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(wire(), hasLength(stopped));
        await controller.uninstall();
        expect(controller.installed, isFalse);
        expect(settings.listSync(), isEmpty);
      },
    );

    test('persisted approval reloads and dispose reaps the process', () async {
      final helper = await fixture();
      final first = DesktopLyricsController(
        settings,
        deck,
        lyrics,
        helperPath: helper,
      );
      await first.install();
      await first.setEnabled(true);
      await _until(() => first.connected);
      final pid = wire().first['pid'] as int;
      first.dispose();
      await _until(() => !Process.killPid(pid, ProcessSignal.sigcont));

      final restored = bridge = DesktopLyricsController(
        settings,
        deck,
        lyrics,
        helperPath: helper,
      );
      await restored.load();
      expect(restored.installed, isTrue);
      expect(restored.enabled, isTrue);
      await _until(() => restored.connected);
      expect(wire().last['pid'], isNot(pid));
    });

    test('rejects a bad hello ACK without transmitting song data', () async {
      await deck.open(_tracks, 0);
      final controller = bridge = DesktopLyricsController(
        null,
        deck,
        lyrics,
        helperPath: await fixture(wrongSequence: true),
      );
      await controller.install();
      await controller.setEnabled(true);
      await _until(() => wire().length >= 2);
      expect(controller.connected, isFalse);
      expect(wire().map((row) => row['type']), everyElement('hello'));
      await controller.uninstall();
      expect(controller.installed, isFalse);
    });

    test('revocation aborts a child waiting in the handshake', () async {
      final controller = bridge = DesktopLyricsController(
        null,
        deck,
        lyrics,
        helperPath: await fixture(stall: true),
      );
      await controller.install();
      await controller.setEnabled(true);
      await _until(() => wire().isNotEmpty);
      final pid = wire().first['pid'] as int;
      await controller.setEnabled(false);
      expect(controller.connected, isFalse);
      expect(Process.killPid(pid, ProcessSignal.sigcont), isFalse);
      expect(wire(), hasLength(1));
    });

    test(
      'Dart launches and exchanges frames with the actual Swift receiver',
      () async {
        final root = Directory.current.path;
        final sdk =
            [
              p.join(root, 'sdk', 'desktop-lyrics'),
              p.normalize(p.join(root, '..', '..', 'sdk', 'desktop-lyrics')),
            ].firstWhere(
              (path) => File(p.join(path, 'Receiver.swift')).existsSync(),
            );
        final helper = p.join(temporary.path, 'receiver');
        final result = await Process.run('/usr/bin/xcrun', [
          'swiftc',
          '-parse-as-library',
          p.join(sdk, 'Receiver.swift'),
          p.join(sdk, 'tests', 'ReceiverHarness.swift'),
          '-o',
          helper,
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        await deck.open(_tracks, 0);
        await _until(() => lyrics.lines.isNotEmpty);
        final controller = bridge = DesktopLyricsController(
          null,
          deck,
          lyrics,
          helperPath: helper,
        );
        await controller.install();
        await controller.setEnabled(true);
        await _until(() => controller.connected);
        await deck.seek(const Duration(milliseconds: 2000));
        await Future<void>.delayed(const Duration(milliseconds: 1400));
        expect(controller.connected, isTrue);
        expect(controller.error, isNull);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
