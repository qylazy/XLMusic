import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'release_feed.dart';

// Only called after rechecking the signed release against the reviewed offer.
Future<Object?> windowsUpdateCall(
  String method,
  Map<String, Object>? args,
) async {
  final root = File(Platform.resolvedExecutable).parent;
  final helper = File(p.join(root.path, 'xl-updater.exe'));
  if (method == 'available') return helper.exists();
  if (method != 'install' || args == null || args['format'] != 'zip') {
    throw const UpdateException(UpdateIssue.unsupported);
  }
  final url = Uri.parse(args['url'] as String);
  final digest = args['sha256'] as String;
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
      url.scheme != 'https' ||
      url.port != 443 ||
      url.userInfo.isNotEmpty ||
      !const {
        'release-assets.githubusercontent.com',
        'objects.githubusercontent.com',
        'github-releases.githubusercontent.com',
      }.contains(url.host)) {
    throw const UpdateException(UpdateIssue.asset);
  }
  final work = await root.parent.createTemp('.xl-update-');
  final zip = File(p.join(work.path, 'package.zip'));
  final client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 15);
  var handedOff = false;
  try {
    final request = await client.getUrl(url);
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 30));
    const limit = 256 * 1024 * 1024;
    if (response.statusCode != 200 || response.contentLength > limit) {
      throw const UpdateException(UpdateIssue.asset);
    }
    var bytes = 0;
    await response
        .timeout(const Duration(seconds: 30))
        .map((chunk) {
          bytes += chunk.length;
          if (bytes > limit) throw const UpdateException(UpdateIssue.asset);
          return chunk;
        })
        .pipe(zip.openWrite());
    if ((await sha256.bind(zip.openRead()).first).toString() != digest) {
      throw const UpdateException(UpdateIssue.signature);
    }
    final installer = await helper.copy(p.join(work.path, 'xl-updater.exe'));
    await Process.start(
      installer.path,
      ['$pid', digest],
      workingDirectory: work.path,
      mode: ProcessStartMode.detached,
    );
    handedOff = true;
    final ready = File(p.join(work.path, 'ready'));
    final failed = File(p.join(work.path, 'failed'));
    for (var i = 0; i < 300; i++) {
      if (await failed.exists()) break;
      if (await ready.exists()) {
        await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw const UpdateException(UpdateIssue.installation);
  } on TimeoutException {
    throw const UpdateException(UpdateIssue.network);
  } on SocketException {
    throw const UpdateException(UpdateIssue.network);
  } finally {
    client.close(force: true);
    if (!handedOff) await work.delete(recursive: true);
  }
}
