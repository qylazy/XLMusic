import 'dart:io';

import 'package:xl_music/src/source_system_proxy.dart';
import 'package:xl_music/src/sources.dart';

Future<void> main(List<String> arguments) async {
  final online = arguments.length == 1 && arguments.single == '--online';
  if (arguments.isNotEmpty && !online) {
    stderr.writeln(
      'Usage: dart apps/xl_music/tool/check_source_proxy.dart [--online]',
    );
    exitCode = 64;
    return;
  }
  if (online && !Platform.isMacOS) {
    throw UnsupportedError('The system proxy smoke check requires macOS.');
  }

  final repo = Platform.script.resolve('../../../');
  final sample = File.fromUri(repo.resolve('sdk/examples/bach.xlplugin'));
  final workerName = Platform.isWindows
      ? 'xl-source-worker.exe'
      : 'xl-source-worker';
  final worker = File.fromUri(repo.resolve('target/debug/$workerName'));
  if (!await worker.exists()) {
    throw StateError('Run cargo build --locked -p xl-source-worker first.');
  }

  final temp = await Directory.systemTemp.createTemp('xl-source-proxy-check-');
  try {
    final store = SourceStore(temp, workerPath: worker.path);
    final source = await store.inspect(sample);
    const host = 'upload.wikimedia.org';
    if (source.id != 'org.xlmusic.bach' ||
        source.hosts.length != 1 ||
        source.hosts.single != host) {
      throw StateError('Unexpected Bach example manifest.');
    }
    await store.install(source);
    if ((await store.list()).single.id != source.id) {
      throw StateError('The installed example could not be loaded.');
    }

    File? audio;
    if (online) {
      // Confirm this environment can exercise the Fake-IP path before fetching.
      final addresses = await InternetAddress.lookup(host);
      if (!containsOnlySourceFakeIps(addresses)) {
        throw StateError('$host must resolve exclusively into 198.18.0.0/15.');
      }
      final sockets = _ProxySockets();
      Future<SourceFetchResult> fetch({bool useSystemProxy = false}) =>
          IOOverrides.runWithIOOverrides(
            () => store.fetchTrack(
              sources: [source],
              title: 'BWV 1007',
              quality: 'standard',
              useSystemProxy: useSystemProxy,
            ),
            sockets,
          );
      try {
        await fetch();
        throw StateError('The default request accepted a Fake-IP address.');
      } on SourceFetchException catch (error) {
        if (!error.message.contains('Fake-IP')) rethrow;
      }
      sockets.allowProxy = true;
      final downloaded = await fetch(useSystemProxy: true);
      sockets.allowProxy = false;
      audio = downloaded.file;
      final size = await audio.length();
      if (!sockets.connected ||
          downloaded.fromCache ||
          !audio.path.endsWith('.ogg') ||
          size == 0) {
        throw StateError(
          'Expected a freshly downloaded Ogg file through CONNECT.',
        );
      }
      final cached = await fetch();
      final stats = (await store.cacheStats()).single;
      if (!cached.fromCache ||
          cached.file.path != audio.path ||
          stats.sourceId != source.id ||
          stats.files != 1 ||
          stats.bytes != size) {
        throw StateError('The second request did not reuse the Ogg cache.');
      }
      stdout.writeln(
        'Default Fake-IP request blocked. Downloaded $size bytes via macOS CONNECT. Cache hit verified.',
      );
    } else {
      stdout.writeln(
        'Offline check passed. The worker inspected and loaded the installed Bach example.',
      );
    }

    await store.uninstall(source);
    if ((await store.list()).isNotEmpty ||
        (await store.cacheStats()).isNotEmpty ||
        (audio != null && await audio.exists())) {
      throw StateError(
        'Uninstall left the example or its cached audio behind.',
      );
    }
    stdout.writeln('Uninstall cleanup verified.');
  } finally {
    await temp.delete(recursive: true);
  }
}

final class _ProxySockets extends IOOverrides {
  bool allowProxy = false;
  bool connected = false;

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
  }) {
    if (!allowProxy || connected || host != InternetAddress.loopbackIPv4) {
      throw StateError(
        'The smoke check expected exactly one loopback connection.',
      );
    }
    connected = true;
    return super.socketStartConnect(host, port);
  }
}
