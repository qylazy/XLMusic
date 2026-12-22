// Opt-in post-release check. Uses public endpoints and never launches an installer.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';
import 'package:xl_music/src/release_feed.dart';
import 'package:xl_music/src/updates.dart';

void main() {
  test(
    'public stable release can be downloaded and verified without credentials',
    () async {
      expect(Updates.private, isFalse);
      expect(Updates.repo, 'qylazy/XLMusic');
      await initializeBundledCore(
        executableDirectory: Directory(
          Platform.environment['XL_TEST_BUNDLE_DIR']!,
        ),
      );
      final feed = GitHubReleaseFeed(current: '0.5.0+18');
      final release = (await feed.latest(null))!;
      expect('${release.version}+${release.build}', Updates.version);
      final args = await feed.installer(release, null);
      final url = Uri.parse(args['url'] as String);
      final client = HttpClient()..autoUncompress = false;
      try {
        final request = await client.getUrl(url);
        request.followRedirects = false;
        final response = await request.close();
        expect(response.statusCode, 200);
        expect(response.contentLength, release.length);
        expect((await sha256.bind(response).first).toString(), release.digest);
      } finally {
        client.close(force: true);
      }
      expect(await GitHubReleaseFeed().latest(null), isNull);
    },
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
