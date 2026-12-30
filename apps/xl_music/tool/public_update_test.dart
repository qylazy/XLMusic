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
      const override = String.fromEnvironment('XL_TEST_TARGET');
      final target = override.isEmpty ? Updates.target : override;
      final feed = GitHubReleaseFeed(
        current: target == 'android-arm64' ? '0.5.1+24' : '0.5.1+19',
        target: target,
      );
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
        if (target == 'windows-x64' || target == 'android-arm64') {
          expect(args['sha256'], release.digest);
          expect(
            response.contentLength,
            inInclusiveRange(1, 256 * 1024 * 1024),
          );
        } else {
          expect(response.contentLength, release.length);
        }
        expect((await sha256.bind(response).first).toString(), release.digest);
      } finally {
        client.close(force: true);
      }
      expect(await GitHubReleaseFeed(target: target).latest(null), isNull);
    },
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
