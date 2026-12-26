import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xl_music/src/music_platform.dart';
import 'package:xl_music/src/plugin_registry.dart';
import 'package:xl_music/src/accounts/models.dart' show AccountException;
import 'package:xl_music/src/source_system_proxy.dart';
import 'package:xl_music/src/sources.dart';

void main() {
  final root = File('Cargo.toml').existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  final workerName = Platform.isWindows
      ? 'xl-source-worker.exe'
      : 'xl-source-worker';
  final target =
      Platform.environment['CARGO_TARGET_DIR'] ?? p.join(root.path, 'target');
  final bundle = Platform.environment['XL_TEST_BUNDLE_DIR'];
  final worker = p.join(bundle ?? p.join(target, 'debug'), workerName);
  final sample = File(p.join(root.path, 'sdk', 'examples', 'bach.xlplugin'));
  late Directory temp;
  late SourceStore store;
  late File source;

  setUpAll(() {
    expect(
      File(worker).existsSync(),
      isTrue,
      reason: 'Run cargo build -p xl-source-worker before the desktop integration tests.',
    );
  });
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('xl-source-test-');
    store = SourceStore(temp, workerPath: worker);
    source = await sample.copy(p.join(temp.path, 'input.xlplugin'));
  });
  tearDown(() async => temp.delete(recursive: true));

  test(
    'only the verified Sense package and its exact legacy payload are official',
    () async {
      final package = File(
        p.join(
          root.path,
          'apps',
          'xl_music',
          'assets',
          'plugins',
          'sense.xlplugin',
        ),
      );
      final signed = await store.inspect(package);
      expect(signed.publisherKey, isNotNull);
      expect(signed.signatureStatus, SourceSignatureStatus.official);
      final envelope = jsonDecode(await package.readAsString());
      final original = envelope['payload'] as String;
      await source.writeAsString(original);
      expect(
        (await store.inspect(source)).signatureStatus,
        SourceSignatureStatus.official,
      );
      await source.writeAsString('$original ');
      expect(
        (await store.inspect(source)).signatureStatus,
        SourceSignatureStatus.unsigned,
      );
      envelope['payload'] = '$original ';
      await source.writeAsString(jsonEncode(envelope));
      await expectLater(store.inspect(source), throwsA(isA<FormatException>()));
    },
  );

  test(
    'native platform identities stay reserved for every package type',
    () async {
      final examples = Directory(p.join(root.path, 'sdk', 'examples'));
      for (final name in ['strings', 'classifier', 'studio', 'bach']) {
        final json = jsonDecode(
          await File(p.join(examples.path, '$name.xlplugin')).readAsString(),
        );
        for (final account in AccountPlatform.values) {
          json['manifest']['id'] = account.id;
          await source.writeAsString(jsonEncode(json));
          await expectLater(
            store.inspect(source),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                'permission',
                contains('内置账号插件'),
              ),
            ),
          );
        }
      }
      expect(await store.list(), isEmpty);
    },
  );

  test(
    'install commits the exact permission snapshot and persists switches',
    () async {
      final info = await store.inspect(source);
      expect(info.enabled, isFalse);
      expect(info.hosts, ['upload.wikimedia.org']);
      expect(() => info.hosts.add('extra.example.org'), throwsUnsupportedError);
      await source.writeAsString('{}');
      await store.install(info);
      await expectLater(store.install(info), throwsFormatException);
      final reloaded = SourceStore(temp, workerPath: worker);
      final installed = (await reloaded.list()).single;
      expect(installed.id, info.id);
      expect(installed.enabled, isTrue);
      await reloaded.setEnabled(installed, false);
      expect((await store.list()).single.enabled, isFalse);
      await expectLater(
        store.fetch(installed, 'BWV 1007', '', 'standard'),
        throwsFormatException,
      );
      await store.setEnabled(installed, true);
      expect((await reloaded.list()).single.enabled, isTrue);
      await reloaded.uninstall(installed);
      expect(await store.list(), isEmpty);
      await expectLater(
        store.fetch(installed, 'BWV 1007', '', 'standard'),
        throwsFormatException,
      );
    },
  );

  test(
    'rejects oversized files, unknown permissions and stale approvals',
    () async {
      final info = await store.inspect(source);
      await store.install(info);
      final pkg = jsonDecode(await sample.readAsString());
      pkg['manifest']['permissions'].add('network');
      await source.writeAsString(jsonEncode(pkg));
      await expectLater(store.inspect(source), throwsFormatException);
      await source.writeAsBytes(Uint8List(256 * 1024 + 1));
      await expectLater(store.inspect(source), throwsFormatException);
      final installed = File(
        p.join(temp.path, 'sources', '${info.id}.xlplugin'),
      );
      await installed.writeAsString('{}');
      await expectLater(
        store.fetch(info, 'BWV 1007', '', 'standard'),
        throwsFormatException,
      );
      expect(await store.list(), isEmpty);
    },
  );

  test(
    'real worker rejects an infinite resolver and an undeclared host',
    () async {
      final pkg = jsonDecode(await sample.readAsString());
      for (final code in [
        "() => { while (true) {} }",
        "() => 'https://other.example.org/song.wav'",
      ]) {
        pkg['code'] = code;
        await source.writeAsString(jsonEncode(pkg));
        final info = await store.inspect(source);
        await store.install(info);
        await expectLater(
          store.fetch(info, 'test', '', 'standard'),
          throwsFormatException,
        );
        await expectLater(
          HttpOverrides.runZoned(
            () => store.fetchTrack(
              sources: [info],
              title: 'test',
              quality: 'standard',
              useSystemProxy: true,
            ),
            createHttpClient: (_) =>
                throw StateError('Unexpected HTTP request'),
          ),
          throwsA(isA<SourceFetchException>()),
        );
        await store.uninstall(info);
      }
    },
  );

  test('only public IPs can be pinned to the approved hostname', () {
    for (final address in [
      '127.0.0.1',
      '192.168.1.1',
      '10.10.1.1',
      '100.64.10.20',
      '172.31.255.1',
      '198.18.0.27',
      '169.254.169.254',
      '192.0.2.1',
      '255.255.255.255',
      '::1',
      '::ffff:10.0.0.1',
      'fe80::1',
      'fd00::1',
      'ff02::1',
      '2001:db8::1',
      '2002:7f00:1::',
      '64:ff9b::7f00:1',
    ]) {
      expect(
        SourceStore.isPublicAddress(InternetAddress(address)),
        isFalse,
        reason: address,
      );
    }
    expect(SourceStore.isPublicAddress(InternetAddress('1.1.1.1')), isTrue);
    expect(
      SourceStore.isPublicAddress(InternetAddress('2606:4700:4700::1111')),
      isTrue,
    );
  });

  test(
    'Windows uses only the explicit local HTTPS route and honors bypasses',
    () {
      final uri = Uri.parse('https://api.example.com/v1');
      int? port(String value, [String bypass = '']) =>
          windowsConnectPort(uri, value, bypass);
      const local = '127.0.0.1:7890';
      expect(port(local), 7890);
      expect(port('http=other:80;https=$local', '<local>;*.example.org'), 7890);
      for (final bypass in [
        '*',
        'localhost;*.example.com',
        'https://api.*:443',
        'api.ex*le.com',
      ]) {
        expect(port(local, bypass), isNull, reason: bypass);
      }
      for (final entry in [
        'http=$local',
        'https=$local;https=$local',
        'localhost:7890',
        '127.0.0.1:65536',
        '127.0.0.1:0',
        '127.0.0.1:80@elsewhere',
        'proxy:7890',
        'socks://$local',
      ]) {
        expect(port(entry), isNull, reason: entry);
      }
      expect(
        windowsConnectPort(Uri.parse('https://intranet'), local, '<local>'),
        isNull,
      );
      expect(
        windowsConnectPort(Uri.parse('http://api.example.com'), local, ''),
        isNull,
      );
    },
  );

  test(
    'system proxy eligibility requires only IPv4 addresses in 198.18/15',
    () {
      const fakeIp = '198.18.0.27';
      bool eligible(List<String> addresses) => containsOnlySourceFakeIps(
        addresses.map(InternetAddress.new).toList(),
      );

      expect(eligible([]), isFalse);
      expect(eligible(['198.18.0.0', fakeIp, '198.19.255.255']), isTrue);
      for (final address in [
        '198.17.255.255',
        '198.20.0.0',
        '10.0.0.1',
        '127.0.0.1',
        '192.0.2.1',
        '8.8.8.8',
        '::ffff:198.18.0.27',
        '2606:4700:4700::1111',
      ]) {
        expect(eligible([address]), isFalse, reason: address);
        expect(eligible([fakeIp, address]), isFalse, reason: address);
      }
    },
  );

  Future<File> fetch(SourceInfo info, _Reply reply) => HttpOverrides.runZoned(
    () => store.fetch(info, 'BWV 1007', 'Chris', 'standard'),
    createHttpClient: (_) => _Client(reply),
  );

  test('v2 registry authorizes real catalog, audio and actions only for the original activation', () async {
    final input = File(
      p.join(root.path, 'sdk', 'examples', 'strings.xlplugin'),
    );
    final info = await store.inspect(input);
    final registry = PluginRegistry(store);
    addTearDown(registry.dispose);
    await store.install(info);
    final plugin = registry.byId(info.id)!;
    expect(plugin.badge, 'ST');
    final lists = await registry.catalog(plugin, PluginQuery.playlists);
    expect(lists.items.single.name, '大提琴独奏');
    final songs = await registry.catalog(
      plugin,
      PluginQuery.tracks,
      section: 'playlists',
      playlistId: lists.items.single.id,
    );
    final item = songs.items.single;
    expect(item.id, 'bwv1007-prelude-chris');
    for (final query in [
      PluginQuery.favorites,
      PluginQuery.daily,
      PluginQuery.search,
    ]) {
      expect(
        (await registry.catalog(
          plugin,
          query,
          query: query == PluginQuery.search ? 'Chris' : null,
        )).items.single.id,
        item.id,
      );
    }
    expect(
      (await registry.catalog(
        plugin,
        PluginQuery.artists,
        query: '巴赫',
      )).items.single.name,
      'Chris',
    );
    expect(
      (await registry.catalog(
        plugin,
        PluginQuery.action,
        actionId: 'performer',
        trackId: item.id,
      )).items.single.id,
      item.id,
    );
    final urls = <Uri>[];
    final media = await HttpOverrides.runZoned(
      () => registry.audio(plugin, item, Completer<void>().future),
      createHttpClient: (_) =>
          _Client(_Reply(_ogg(), 'audio/ogg'), onUrl: urls.add),
    );
    expect(urls.single.host, 'upload.wikimedia.org');
    expect(await media.readAsBytes(), _ogg());
    await store.setEnabled(info, false);
    expect(registry.platforms, isEmpty);
    await store.setEnabled(info, true);
    await expectLater(
      registry.catalog(plugin, PluginQuery.playlists),
      throwsA(isA<AccountException>()),
    );
    await expectLater(
      registry.audio(plugin, item, Completer<void>().future),
      throwsA(isA<AccountException>()),
    );
    final next = registry.byId(info.id)!;
    final installed = File(p.join(temp.path, 'sources', '${info.id}.xlplugin'));
    await installed.writeAsString(' ', mode: FileMode.append);
    await expectLater(
      registry.catalog(next, PluginQuery.daily),
      throwsFormatException,
    );
    await registry.load();
    expect(registry.platforms, isEmpty);
  });

  test(
    'uses a private file name, accepts an Ogg audio packet and clears cache',
    () async {
      final info = await store.inspect(source);
      await store.install(info);
      final ogg = _ogg();
      final file = await fetch(info, _Reply(ogg, 'application/ogg'));
      expect(p.isWithin(temp.path, file.path), isTrue);
      expect(p.basename(file.path), 'track.ogg');
      expect(await file.readAsBytes(), ogg);
      await store.uninstall(info);
      expect(await file.exists(), isFalse);
    },
  );

  test('rejects redirects, oversized responses and disguised playlists, leaving no partial files', () async {
    final info = await store.inspect(source);
    await store.install(info);
    final playlist = utf8.encode('#EXTM3U\nfile:///private/local.wav\n');
    for (final reply in [
      _Reply(playlist, 'audio/mpeg', statusCode: 302),
      _Reply(playlist, 'audio/mpeg', size: 64 * 1024 * 1024 + 1),
      _Reply(playlist, 'audio/mpeg'),
      _Reply(playlist, 'audio/x-mpegurl'),
      _Reply(playlist, 'text/html'),
      _Reply(playlist, 'audio/mpeg', size: 1024),
    ]) {
      await expectLater(fetch(info, reply), throwsFormatException);
    }
    final cache = Directory(p.join(temp.path, 'source-cache', info.id));
    expect(await cache.list().toList(), isEmpty);
  });

  Future<SourceInfo> installSource(
    String id, {
    List<String>? qualities,
    String code = "({quality}) => 'https://upload.wikimedia.org/' + quality",
  }) async {
    final package = jsonDecode(await sample.readAsString()) as Map;
    final manifest = package['manifest'] as Map;
    manifest['id'] = id;
    manifest['name'] = id;
    if (qualities != null) manifest['qualities'] = qualities;
    package['code'] = code;
    final file = File(p.join(temp.path, '$id.xlplugin'));
    await file.writeAsString(jsonEncode(package));
    final info = await store.inspect(file);
    await store.install(info);
    return info;
  }

  test(
    'fallback is explicit, ordered and reports the actual source and quality',
    () async {
      final unavailable = await installSource(
        'demo.unavailable',
        code: "() => { throw Error('private data') }",
      );
      final unsupported = await installSource(
        'demo.unsupported',
        qualities: ['standard'],
      );
      final preferred = await installSource(
        'demo.preferred',
        qualities: ['high', 'standard'],
      );
      final untouched = await installSource('demo.untouched');
      expect(preferred.qualities, ['high', 'standard']);
      expect(preferred.permissions, ['audio.resolve']);
      final urls = <Uri>[];
      Future<SourceFetchResult> run({bool allowFallback = false}) =>
          HttpOverrides.runZoned(
            () => store.fetchTrack(
              sources: [unavailable, unsupported, preferred, untouched],
              title: 'Test',
              artist: 'Artist',
              quality: 'high',
              allowFallback: allowFallback,
            ),
            createHttpClient: (_) =>
                _Client(_Reply(_ogg(), 'audio/ogg'), onUrl: urls.add),
          );
      await expectLater(
        run(),
        throwsA(
          isA<SourceFetchException>()
              .having((e) => e.attempts.map((a) => a.source.id), 'attempts', [
                unavailable.id,
              ])
              .having(
                (e) => e.message,
                'message',
                isNot(contains('private data')),
              ),
        ),
      );
      expect(urls, isEmpty);
      final result = await run(allowFallback: true);
      expect(result.source.id, preferred.id);
      expect(result.quality, 'high');
      expect(result.fromCache, isFalse);
      expect(result.attempts.map((a) => a.source.id), [
        unavailable.id,
        unsupported.id,
        preferred.id,
      ]);
      expect(result.attempts.map((a) => a.status), [
        SourceAttemptStatus.failed,
        SourceAttemptStatus.skipped,
        SourceAttemptStatus.succeeded,
      ]);
      expect(urls.single.path, '/high');

      await store.setEnabled(preferred, false);
      final next = await run(allowFallback: true);
      expect(next.source.id, untouched.id);
      expect(next.attempts[2].message, contains('停用'));
      expect(next.fromCache, isFalse);
    },
  );

  test(
    'scoped track IDs are never sent to another source or replaced by metadata',
    () async {
      final first = await installSource('demo.first');
      final origin = await installSource(
        'demo.origin',
        code: "({trackId}) => 'https://upload.wikimedia.org/' + encodeURIComponent(trackId)",
      );
      final urls = <Uri>[];
      Future<SourceFetchResult> run() => HttpOverrides.runZoned(
        () => store.fetchTrack(
          sources: [first, origin],
          title: 'Test',
          quality: 'standard',
          trackId: SourceTrackId(origin.id, 'catalog/123'),
          allowFallback: true,
        ),
        createHttpClient: (_) =>
            _Client(_Reply(_ogg(), 'audio/ogg'), onUrl: urls.add),
      );
      final result = await run();
      expect(result.source.id, origin.id);
      expect(result.attempts.first.status, SourceAttemptStatus.skipped);
      expect(urls.single.toString(), endsWith('/catalog%2F123'));
      await store.setEnabled(origin, false);
      await expectLater(run(), throwsA(isA<SourceFetchException>()));
      expect(urls, hasLength(1));
    },
  );

  test('cache deduplicates concurrent fetches and separates requested quality and source', () async {
    final first = await installSource('demo.first');
    final second = await installSource('demo.second');
    final urls = <Uri>[];
    final tracks = await HttpOverrides.runZoned(
      () async {
        final duplicate = await Future.wait([
          store.fetch(first, 'Test', 'Artist', 'standard'),
          SourceStore(
            temp,
            workerPath: worker,
          ).fetch(first, 'Test', 'Artist', 'standard'),
        ]);
        final high = await store.fetch(first, 'Test', 'Artist', 'high');
        final other = await store.fetch(second, 'Test', 'Artist', 'standard');
        return [...duplicate, high, other];
      },
      createHttpClient: (_) =>
          _Client(_Reply(_ogg(), 'audio/ogg'), onUrl: urls.add),
    );
    expect(urls.map((url) => url.path), ['/standard', '/high', '/standard']);
    expect(tracks[0].path, tracks[1].path);
    expect(tracks.map((track) => track.path).toSet(), hasLength(3));
    final stats = await store.cacheStats();
    expect(stats.map((row) => (row.sourceId, row.files, row.bytes)), [
      (first.id, 2, 2 * _ogg().length),
      (second.id, 1, _ogg().length),
    ]);
    final local = File(p.join(temp.path, 'local.ogg'));
    await local.writeAsBytes(_ogg());
    await store.clearCache(sourceId: first.id);
    expect(await tracks[0].exists(), isFalse);
    expect(await tracks[3].exists(), isTrue);
    await store.uninstall(second);
    expect(await store.cacheStats(), isEmpty);
    expect(await local.exists(), isTrue);
  });

  test(
    'cache evicts by age and enforces byte and file limits per source',
    () async {
      final info = await store.inspect(source);
      await store.install(info);
      final cache = Directory(p.join(temp.path, 'source-cache', info.id));
      Future<File> seed(String name, int age) async {
        final file = File(p.join(cache.path, 'track-$name', 'track.ogg'));
        await file.parent.create(recursive: true);
        await file.writeAsBytes(_ogg());
        await file.setLastModified(
          DateTime.now().subtract(Duration(seconds: age)),
        );
        return file;
      }

      for (var i = 0; i < 64; ++i) {
        await seed('$i', 100 - i);
      }
      await fetch(info, _Reply(_ogg(), 'audio/ogg'));
      expect(await Directory(p.join(cache.path, 'track-0')).exists(), isFalse);
      expect((await store.cacheStats()).single.files, 64);

      final oversized = await seed('old-oversized', 1000);
      final handle = await oversized.open(mode: FileMode.append);
      await handle.truncate(256 * 1024 * 1024);
      await handle.close();
      await oversized.setLastModified(
        DateTime.now().subtract(const Duration(days: 1)),
      );
      await HttpOverrides.runZoned(
        () => store.fetch(info, 'BWV 1007', 'Chris', 'high'),
        createHttpClient: (_) => _Client(_Reply(_ogg(), 'audio/ogg')),
      );
      expect(await oversized.exists(), isFalse);
      expect((await store.cacheStats()).single.files, 64);
    },
  );

  test('disabling a source while fetching prevents a cache commit', () async {
    final info = await store.inspect(source);
    await store.install(info);
    final requested = Completer<void>();
    final release = Completer<void>();
    final pending = HttpOverrides.runZoned(
      () => store.fetch(info, 'BWV 1007', '', 'standard'),
      createHttpClient: (_) => _Client(
        _Reply(_ogg(), 'audio/ogg'),
        onUrl: (_) => requested.complete(),
        responseReady: release.future,
      ),
    );
    final failed = expectLater(pending, throwsFormatException);
    await requested.future;
    await SourceStore(temp, workerPath: worker).setEnabled(info, false);
    release.complete();
    await failed;
    expect(await store.cacheStats(), isEmpty);
    expect(
      await Directory(p.join(temp.path, 'source-cache', info.id))
          .list()
          .toList(),
      isEmpty,
    );
  });

  test('signed approval, trust and downgrade protection survive reload and uninstall', () async {
    final signed = File(
      p.join(root.path, 'sdk', 'examples', 'bach-signed.xlplugin'),
    );
    final info = await store.inspect(signed);
    expect(info.signatureStatus, SourceSignatureStatus.verified);
    expect(info.publisherKey, isNotNull);
    expect(info.qualities, ['standard']);
    final trusted = SourceStore(
      temp,
      workerPath: worker,
      trustedPublishers: {info.id: info.publisherKey!},
    );
    final pinned = await trusted.inspect(signed);
    expect(pinned.signatureStatus, SourceSignatureStatus.trusted);
    await store.install(info);
    await HttpOverrides.runZoned(
      () => trusted.fetch(pinned, 'BWV 1007', 'Chris', 'standard'),
      createHttpClient: (_) => _Client(_Reply(_ogg(), 'audio/ogg')),
    );
    expect(
      (await trusted.list()).single.signatureStatus,
      SourceSignatureStatus.trusted,
    );

    final envelope = jsonDecode(await signed.readAsString()) as Map;
    await source.writeAsString(envelope['payload'] as String);
    final unsigned = await store.inspect(source);
    expect(unsigned.signatureStatus, SourceSignatureStatus.unsigned);
    expect(unsigned.id, info.id);
    final installed = File(p.join(temp.path, 'sources', '${info.id}.xlplugin'));
    await installed.writeAsString(envelope['payload'] as String);
    final other = await installSource('demo.unbroken');
    final inventory = await trusted.inventory();
    expect(inventory.sources.single.id, other.id);
    expect(inventory.issues.single.id, info.id);
    await expectLater(
      trusted.fetch(pinned, 'BWV 1007', '', 'standard'),
      throwsFormatException,
    );

    await trusted.uninstallBroken(inventory.issues.single);
    expect(await installed.exists(), isFalse);
    expect(await store.cacheStats(), isEmpty);
    final reloaded = SourceStore(temp, workerPath: worker);
    await expectLater(reloaded.install(unsigned), throwsFormatException);
    await reloaded.install(info);
    await reloaded.uninstall(info);
    await expectLater(reloaded.install(unsigned), throwsFormatException);

    envelope['payload'] = '${envelope['payload']} ';
    await source.writeAsString(jsonEncode(envelope));
    await expectLater(reloaded.inspect(source), throwsFormatException);
  });

  test('a pre-existing unsigned installation migrates without changing package bytes', () async {
    final original = await store.inspect(source);
    final legacy = File(
      p.join(temp.path, 'sources', '${original.id}.xlplugin'),
    );
    await legacy.parent.create();
    final bytes = [0xef, 0xbb, 0xbf, ...await source.readAsBytes()];
    await legacy.writeAsBytes(bytes);
    final info = (await store.list()).single;
    expect(info.signatureStatus, SourceSignatureStatus.unsigned);
    expect(await legacy.readAsBytes(), bytes);
    await store.uninstall(info);
    await source.writeAsBytes(bytes);
    final bom = await store.inspect(source);
    await store.install(bom);
    expect((await store.list()).single.id, original.id);
    expect(await legacy.readAsBytes(), bytes);
  });

  test('files added after migration require approval before use', () async {
    expect(await store.list(), isEmpty);
    final info = await store.inspect(source);
    final installed = File(p.join(temp.path, 'sources', '${info.id}.xlplugin'));
    await installed.parent.create();
    await source.copy(installed.path);
    await expectLater(
      store.fetch(info, 'BWV 1007', '', 'standard'),
      throwsFormatException,
    );
    final inventory = await store.inventory();
    expect(inventory.sources, isEmpty);
    expect(inventory.issues.single.message, contains('缺少批准记录'));
    await store.uninstallBroken(inventory.issues.single);
    await store.install(info);
    expect((await store.list()).single.id, info.id);
  });
}

List<int> _ogg() => [
  ...'OggS'.codeUnits,
  0,
  2,
  ...Uint8List(20),
  1,
  30,
  1,
  ...'vorbis'.codeUnits,
  ...Uint8List(23),
];

// Only HTTP is stubbed. The .xlplugin, worker subprocess, permissions and
// cache are real. No network access or audio device is required for these tests.
class _Client extends Fake implements HttpClient {
  _Client(this.response, {this.onUrl, this.responseReady});
  final void Function(Uri)? onUrl;
  final Future<void>? responseReady;
  final _Reply response;
  @override
  Duration? connectionTimeout;
  @override
  bool autoUncompress = true;
  @override
  String Function(Uri)? findProxy;
  @override
  Future<ConnectionTask<Socket>> Function(Uri, String?, int?)?
  connectionFactory;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    expect(url.host, 'upload.wikimedia.org');
    expect(findProxy!(url), 'DIRECT');
    expect(connectionFactory, isNotNull);
    expect(autoUncompress, isFalse);
    onUrl?.call(url);
    return _Request(response, responseReady);
  }

  @override
  void close({bool force = false}) => expect(force, isTrue);
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.response, this.responseReady);
  final Future<void>? responseReady;
  final _Reply response;
  @override
  bool followRedirects = true;
  @override
  HttpHeaders get headers => _Headers('application/ogg');
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, isFalse);
    await responseReady;
    return response;
  }
}

class _Headers extends Fake implements HttpHeaders {
  _Headers(String type) : contentType = ContentType.parse(type);
  @override
  ContentType? contentType;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Reply extends Stream<List<int>> implements HttpClientResponse {
  _Reply(this.body, String mime, {this.statusCode = 200, int? size})
    : headers = _Headers(mime),
      contentLength = size ?? body.length;

  final List<int> body;
  @override
  final int statusCode;
  @override
  final HttpHeaders headers;
  @override
  final int contentLength;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(body).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
