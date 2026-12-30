import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:xl_core_bridge/xl_core_bridge.dart';

final class ManifestHttpException extends HttpException {
  ManifestHttpException(this.status) : super('获取更新清单失败（HTTP $status）');
  final int status;
}

abstract final class Updates {
  static const version = String.fromEnvironment(
    'XL_ANDROID_VERSION',
    defaultValue: '0.6.1+26',
  );
  static const private = bool.fromEnvironment('XL_GITHUB_PRIVATE');
  static String get target => Abi.current().toString().replaceFirst('_', '-');
  static const repo = String.fromEnvironment('XL_GITHUB_REPO');
  static const publicKey = String.fromEnvironment('XL_UPDATE_PUBLIC_KEY');
  static bool get configured =>
      repo.trim().isNotEmpty && publicKey.trim().isNotEmpty;

  static Future<ReleaseInfo?> check() async {
    if (!configured) throw StateError('未配置更新仓库或公钥');
    if (private) throw StateError('请通过私有更新中心检查新版本');
    final endpoint = Uri.parse(await updateEndpoint(repo: repo));
    final manifest = await fetchManifest(endpoint);
    // Never display metadata extracted from the unverified network response.
    return checkRelease(
      manifest: manifest,
      publicKey: publicKey,
      current: version,
      target: target,
      repo: repo,
    );
  }

  static const _hosts = {
    'github.com',
    'release-assets.githubusercontent.com',
    'objects.githubusercontent.com',
    'github-releases.githubusercontent.com',
  };
  static const _maxBytes = 256 * 1024;
  static const _deadline = Duration(seconds: 15);

  static Future<String> fetchManifest(Uri endpoint) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..autoUncompress = false
      ..findProxy = (_) => 'DIRECT';
    try {
      return await _read(client, endpoint).timeout(_deadline);
    } on TimeoutException {
      throw const HttpException('检查更新超时，请稍后重试');
    } on HandshakeException {
      throw const HttpException('无法验证 GitHub 的安全连接');
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _read(HttpClient client, Uri uri) async {
    for (var redirects = 0; redirects <= 4; redirects++) {
      if (uri.scheme != 'https' ||
          uri.authority != uri.host ||
          uri.hasFragment ||
          !_hosts.contains(uri.host)) {
        throw const FormatException('更新地址不受信任');
      }
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.listen(null).cancel();
        if (location == null || location.isEmpty) {
          throw const FormatException('更新地址跳转无效');
        }
        uri = uri.resolve(location);
        continue;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw ManifestHttpException(response.statusCode);
      }
      final encoding = response.headers.value(
        HttpHeaders.contentEncodingHeader,
      );
      if (encoding != null && encoding.toLowerCase() != 'identity') {
        throw const FormatException('更新清单编码不受支持');
      }
      final length = response.contentLength;
      const tooLarge = FormatException('更新清单超过 256 KiB');
      if (length > _maxBytes) throw tooLarge;
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (buffer.length + chunk.length > _maxBytes) throw tooLarge;
        buffer.add(chunk);
      }
      if (buffer.isEmpty || (length >= 0 && buffer.length != length)) {
        throw const FormatException('更新清单不完整');
      }
      return utf8.decode(buffer.takeBytes());
    }
    throw const FormatException('更新地址跳转次数过多');
  }
}
