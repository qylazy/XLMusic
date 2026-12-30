// Separate Android entry point for scripts/check-android.sh. This is not part
// of the shipped application. Use only on a disposable Android emulator.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/kugou_qr.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/netease_qr.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';
import 'package:xl_music/src/ai/ai_connections.dart';
import 'package:xl_music/src/local_audio.dart';
import 'package:xl_music/src/mobile/account_qr_export.dart';
import 'package:xl_music/src/playback.dart';
import 'package:xl_music/src/sources.dart';

const _mobile = MethodChannel('com.xinglanzhenke.xlmusic/mobile');
const _accounts = MethodChannel('com.xinglanzhenke.xlmusic/accounts');
const _qrDecoder = MethodChannel('xl.probe.qr');
const _online = bool.fromEnvironment('XL_ONLINE_QR_PROBE');
var _failures = 0;

void _report(String text) => debugPrintSynchronously('XL-PROBE $text');

void _expect(bool condition, String code) {
  if (!condition) throw _ProbeFailure(code);
}

class _ProbeFailure implements Exception {
  const _ProbeFailure(this.code);
  final String code;
}

Future<void> _test(String name, Future<void> Function() body) async {
  try {
    await body().timeout(const Duration(seconds: 35));
    _report('PASS $name');
  } catch (error, stack) {
    _failures++;
    // Keep QR sessions, addresses and other user data out of logcat.
    final reason = switch (error) {
      _ProbeFailure(:final code) => code,
      PlatformException(:final code) => code,
      AccountException(:final code) => code.name,
      ProcessException(:final errorCode) => 'process-$errorCode',
      _ => error.runtimeType.toString(),
    };
    final location = RegExp(r'android_probe\.dart:(\d+)')
        .firstMatch(stack.toString())?[1];
    _report('FAIL $name $reason line=$location');
  }
}

Future<void> _secret(String group, String provider) async {
  Future<Object?> call(String method, [String? value]) =>
      _accounts.invokeMethod<Object?>('$group$method', {
        'provider': provider,
        'value': ?value,
      });
  _expect(await call('Read') == null, 'expected-empty');
  try {
    await call('Write', 'probe-only-一');
    _expect(await call('Read') == 'probe-only-一', 'initial');
    await call('Write', 'probe-only-二');
    _expect(await call('Read') == 'probe-only-二', 'rotation');
  } finally {
    await call('Delete');
  }
  _expect(await call('Read') == null, 'delete');
}

Future<void> _plugin(Directory dir, String name) async {
  final worker = await _mobile.invokeMethod<String>('workerPath');
  _expect(worker != null && await File(worker).exists(), 'missing-worker');
  final store = SourceStore(dir, workerPath: worker);
  final asset = await rootBundle.load('assets/plugins/$name.xlplugin');
  final info = await store.inspectBytes(Uint8List.sublistView(asset));
  _expect(info.id == 'org.xlmusic.$name', 'id');
  await store.install(info);
  final active = (await store.list()).single;
  _expect(active.enabled, 'disabled');
  try {
    if (name == 'sense') {
      _expect(
        active.signatureStatus == SourceSignatureStatus.official,
        'publisher',
      );
      final result = await store.rankCandidates(active, AccountOperation(), [
        for (var i = 0; i < 8; i++)
          {
            'artist': i,
            'score': 100 * i,
            'familiar': i.isEven,
            'recent': false,
          },
      ]);
      _expect(result.toSet().length == 8, 'ranking');
    } else {
      final description = await store.classification(
        active,
        AccountOperation(),
      );
      _expect(description['modes'] is List, 'modes');
      final response = await store.classification(
        active,
        AccountOperation(),
        mode: 'genre',
        tracks: [
          {'title': 'Piano Etude', 'artist': '钢琴独奏', 'album': '古典钢琴'},
        ],
      );
      _expect(response.isNotEmpty, 'prediction');
    }
    await store.setEnabled(active, false);
    _expect(!(await store.list()).single.enabled, 'disable');
    await store.setEnabled(active, true);
    _expect((await store.list()).single.enabled, 'enable');
  } finally {
    await store.uninstall(active);
  }
  _expect((await store.list()).isEmpty, 'uninstall');
}

Future<void> _loopbackModel(Directory root) async {
  // A fixture inside the disposable package exercises the Android network
  // policy and Keystore without using a provider account or leaving the AVD.
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var requests = 0;
  final sub = server.listen((request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join());
    final valid =
        request.method == 'POST' &&
        request.uri.path == '/v1/chat/completions' &&
        request.headers.value('authorization') == null &&
        body['model'] == 'xl-loopback' &&
        body['messages'].single['content'] == 'Reply with OK only.';
    if (valid) requests++;
    request.response
      ..statusCode = valid ? 200 : 400
      ..headers.contentType = ContentType.json
      ..write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'OK'},
            },
          ],
          'usage': {
            'prompt_tokens': 8,
            'completion_tokens': 2,
            'total_tokens': 10,
          },
        }),
      );
    await request.response.close();
  });
  AiConnections create() => AiConnections(
    root: root,
    nativeCall: (method, args) => _accounts.invokeMethod<Object?>(method, args),
  );
  const provider = AiProvider.custom;
  var ai = create();
  try {
    await ai.load();
    await ai.save(
      provider,
      apiKey: '',
      model: 'xl-loopback',
      baseUrl: 'http://127.0.0.1:${server.port}/v1',
    );
    ai.dispose();
    ai = create();
    await ai.load();
    await ai.prepare(provider);
    _expect(
      ai.selected == provider && ai.state(provider).configured,
      'restore',
    );
    await ai.test(provider);
    _expect(requests == 1 && ai.state(provider).tested, 'handshake');
    final usage = ai.usage.rows.single;
    _expect(
      usage.tokens == 10 &&
          !usage.estimated &&
          usage.outcome == AiOutcome.success,
      'usage',
    );
    await ai.disconnect(provider);
    _expect(!ai.state(provider).configured, 'remove');
  } finally {
    ai.dispose();
    await sub.cancel();
    await server.close(force: true);
  }
}

Future<void> _qr(QrAccountProvider provider, String method) async {
  final op = AccountOperation();
  try {
    final qr = await provider.start(method, op);
    _expect(
      qr.data?.isNotEmpty == true || qr.image?.isNotEmpty == true,
      'empty',
    );
    final png = await exportQrToPng(
      QrLoginView(
        phase: QrPhase.waiting,
        method: method,
        image: qr.image,
        data: qr.data,
      ),
    );
    _expect(png != null && isPngBytes(png), 'render');
    _expect(
      await _qrDecoder.invokeMethod<bool>('roundTrip', {
            'png': png,
            'text': qr.data,
            'source': qr.image,
          }) ==
          true,
      'decode',
    );
    // Never display, save or approve a live session. Verify one pending poll.
    await Future<void>.delayed(qr.interval);
    final response = await provider.poll(qr, op);
    _expect(
      response.phase == QrPhase.waiting && response.credential == null,
      response.phase.name,
    );
  } finally {
    op.cancel();
  }
}

Future<void> _play(NativeDeck deck, LibraryTrack track) async {
  await deck.open([track], 0).timeout(const Duration(seconds: 8));
  _expect(deck.current?.path == track.path && deck.playing, 'open');
  Future<void> advanced(int ms) async {
    final timer = Stopwatch()..start();
    while (deck.position.value.inMilliseconds < ms &&
        timer.elapsedMilliseconds < 2500) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    _expect(deck.position.value.inMilliseconds >= ms, 'clock-$ms');
  }

  await advanced(180);
  await deck.pause();
  _expect(!deck.playing, 'pause');
  await deck.seek(const Duration(seconds: 2));
  await deck.toggle();
  await advanced(2170);
  await deck.pause();
}

Future<void> _audio(Directory root, Directory work) async {
  final fixtures = Directory(p.join(root.path, 'formats'));
  final paths =
      fixtures.listSync().whereType<File>().map((f) => f.path).toList()..sort();
  _expect(paths.isNotEmpty, 'fixtures');
  await initializeBundledCore();
  final db = p.join(work.path, 'library.sqlite');
  await importTracks(dbPath: db, paths: paths);
  final tracks = await findTracks(dbPath: db, query: '', limit: 100, offset: 0);
  _report('INDEX ${tracks.length}/${paths.length}');
  await _test('import-progress', () async {
    final file = p.join(work.path, 'flat-files.sqlite');
    final batch = [...paths, ...List<String>.filled(128, paths.first)];
    final first = await importMusicFiles(dbPath: file, paths: batch).toList();
    _expect(first.first.checked == 128 && first.first.updated == null, 'page');
    _expect(first.last.checked == batch.length, 'done');
    _expect(first.last.updated == tracks.length, 'same formats');
    final repeat = await importMusicFiles(dbPath: file, paths: paths).last;
    _expect(repeat.updated == 0, 'unchanged');
    var rejected = false;
    try {
      await importMusicFiles(
        dbPath: file,
        paths: ['${work.path}/missing.wav'],
      ).last;
    } catch (_) {
      rejected = true;
    }
    _expect(rejected, 'missing file');
  });
  final mp3 = tracks.singleWhere((t) => t.path.endsWith('.mp3'));
  await _test('local-audio-features', () async {
    final features = await analyzeLocalAudio(path: mp3.path);
    _expect(validAudioFeatures(features), 'invalid-vector');
    final store = LocalFeatureStore(work);
    await store.update([], [
      AudioFeatureRow(path: mp3.path, stamp: 'test', data: features.toString()),
    ]);
    _expect((await store.read()).single.path == mp3.path, 'cache');
    await store.update([mp3.path], []);
    _expect((await store.read()).isEmpty, 'clear');
  });
  await _test('import-aliases', () async {
    final copies = await Directory(
      p.join(work.path, 'files', 'imports', 'a' * 64),
    ).create(recursive: true);
    final picked = await File(mp3.path)
        .copy(p.join(copies.path, p.basename(mp3.path)));
    for (final (index, first, next) in [
      (1, picked.path, mp3.path),
      (2, mp3.path, picked.path),
    ]) {
      final file = p.join(work.path, 'import-$index.sqlite');
      Future<int> add(String path) async =>
          (await importMusicFiles(dbPath: file, paths: [path]).last).updated!;
      _expect(await add(first) == 1, 'initial');
      _expect(await add(next) == 0, 'duplicate');
      _expect(await add(next) == 0, 'repeat');
      final saved = await findTracks(
        dbPath: file,
        query: '',
        limit: 10,
        offset: 0,
      );
      _expect(
        await FileSystemEntity.identical(saved.single.path, first),
        'retained',
      );
      await removeTrack(dbPath: file, path: saved.single.path);
      _expect(await add(next) == 1, 'reimport');
    }
  });
  final deck = await NativeDeck.create(systemSession: false);
  try {
    await deck.setVolume(0);
    for (final path in paths) {
      await _test('audio-${p.basename(path)}', () async {
        final track = tracks
            .where((t) => p.basename(t.path) == p.basename(path))
            .firstOrNull;
        if (track != null) {
          _expect(
            await FileSystemEntity.identical(track.path, path),
            'file-identity',
          );
        }
        _expect(track != null, 'no-index');
        await _play(deck, track!);
      });
    }
  } finally {
    deck.dispose();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final root = await getApplicationSupportDirectory();
  if (!Platform.isAndroid ||
      !root.path.contains('/com.xinglanzhenke.xl_music.probe/')) {
    _report('ABORT isolated-package-required');
    return;
  }
  final temp = await root.createTemp('acceptance-');
  try {
    await _test('keystore-music', () => _secret('secret', 'qq'));
    await _test('keystore-ai', () => _secret('aiSecret', 'openai'));
    await _test('loopback-model', () => _loopbackModel(temp));
    for (final name in ['sense', 'classifier']) {
      await _test(
        'worker-$name',
        () async => _plugin(await temp.createTemp(name), name),
      );
    }
    await _test('media-permission-query', () async {
      _expect(await _mobile.invokeMethod<bool>('mediaAccess') != null, 'media');
      _expect(
        await _mobile.invokeMethod<bool>('overlayAccess') != null,
        'overlay',
      );
    });
    final direct = await _qrDecoder.invokeMethod<bool>('directGallery') == true;
    await _test(direct ? 'gallery-synthetic' : 'qr-legacy-render', () async {
      const payload = 'https://example.invalid/xlmusic-synthetic-qr';
      final png = await exportQrToPng(
        const QrLoginView(phase: QrPhase.waiting, method: 'app', data: payload),
      );
      _expect(
        await _qrDecoder.invokeMethod<bool>('roundTrip', {
              'png': png,
              'text': payload,
            }) ==
            true,
        'decode',
      );
      if (!direct) return; // Earlier Android uses a user-selected SAF file.
      const provider = {'provider': 'qq'};
      Future<int> count() async =>
          (await _mobile.invokeMapMethod<String, int>(
            'loginImageCounts',
          ))?['qq'] ??
          0;
      _expect(
        png != null &&
            await _mobile.invokeMethod<bool>('saveQr', {
                  ...provider,
                  'png': png,
                }) ==
                true,
        'save',
      );
      _expect(await count() > 0, 'registered');
      await _mobile.invokeMethod<int>('cleanLoginImages', {
        'provider': 'netease',
      });
      _expect(await count() > 0, 'provider scope');
      _expect(
        (await _mobile.invokeMethod<int>('cleanLoginImages', provider))! > 0,
        'clean',
      );
      _expect(await count() == 0, 'receipts');
      _expect(
        await _mobile.invokeMethod<int>('cleanLoginImages', provider) == 0,
        'repeat',
      );
    });
    if (_online) {
      await Future.wait([
        for (final provider in <QrAccountProvider>[
          NeteaseQrProvider(),
          QqQrProvider(),
          KugouQrProvider(),
          SodaQrProvider(root: temp),
        ])
          for (final method in provider.methods.keys)
            _test('qr-$method', () => _qr(provider, method)),
      ]);
    }
    await _audio(root, temp);
  } catch (error) {
    _report('ABORT ${error.runtimeType}');
    _failures++;
  } finally {
    await temp.delete(recursive: true);
  }
  _report('DONE failures=$_failures');
}
