import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'updates.dart';

enum UpdateIssue {
  credential,
  permission,
  repository,
  network,
  rateLimit,
  signature,
  asset,
  noRelease,
  unsupported,
  busy,
  installation,
  storage,
}

final class UpdateException implements Exception {
  const UpdateException(this.issue);
  final UpdateIssue issue;
  @override
  String toString() => 'UpdateException(${issue.name})';
}

@immutable
final class AvailableUpdate {
  const AvailableUpdate({
    required this.version,
    required this.notes,
    required this.name,
    required this.build,
    required this.length,
    required this.signature,
    required this.assetId,
    required this.digest,
  });
  final String version, notes, name, signature, digest;
  final int build, length;
  final int? assetId;

  Map<String, Object> installArguments({String? url}) => {
    if (url == null) 'assetId': assetId! else 'url': url,
    'version': version,
    'build': build,
    'length': length,
    if (name.endsWith('.apk') || name.endsWith('-windows-x64.zip'))
      'sha256': digest
    else
      'signature': signature,
    'format': name.split('.').last,
  };
}

abstract interface class UpdateFeed {
  bool get private;
  String get repository;
  Future<AvailableUpdate?> latest(String? token);
  Future<Map<String, Object>> installer(AvailableUpdate release, String? token);
}

const _invalidAsset = UpdateException(UpdateIssue.asset);
const _permission = UpdateException(UpdateIssue.permission);
const _network = UpdateException(UpdateIssue.network);

/// GitHub chooses the latest non-draft stable release. Treat every field
/// obtained from the API as untrusted until it matches the signed manifest.
final class GitHubReleaseFeed implements UpdateFeed {
  GitHubReleaseFeed({
    this.repository = Updates.repo,
    this.private = Updates.private,
    this.publicKey = Updates.publicKey,
    String? target,
    this.current = Updates.version,
  }) : target = target ?? Updates.target;

  @override
  final String repository;
  @override
  final bool private;
  final String current, target, publicKey;

  static const _api = 'api.github.com';
  static const _cdns = {
    'release-assets.githubusercontent.com',
    'objects.githubusercontent.com',
  };
  static final _repo = RegExp(
    r'^[a-zA-Z0-9_-](?:[a-zA-Z0-9_.-]{0,98}[a-zA-Z0-9_-])?/[a-zA-Z0-9_-](?:[a-zA-Z0-9_.-]{0,98}[a-zA-Z0-9_-])?$',
  );

  Future<T> _request<T>(
    String? token,
    Future<T> Function(_Download) task,
  ) async {
    if (!_repo.hasMatch(repository) ||
        (private && repository != 'qylazy/XLMusic')) {
      throw const UpdateException(UpdateIssue.repository);
    }
    if (private && !validToken(token)) {
      throw const UpdateException(UpdateIssue.credential);
    }
    try {
      return await _attempt(token, task);
    } on UpdateException catch (error) {
      // Retry only idempotent public reads, never a rejected signature or an
      // HTTP rate limit. Each attempt opens a fresh connection.
      if (private || error.issue != UpdateIssue.network) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      return _attempt(null, task);
    }
  }

  Future<T> _attempt<T>(
    String? token,
    Future<T> Function(_Download) task,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..autoUncompress = false
      ..findProxy = (_) => 'DIRECT';
    try {
      return await task(_Download(client, repository, private ? token : null))
          .timeout(const Duration(seconds: 25));
    } on UpdateException {
      rethrow;
    } on ManifestHttpException catch (error) {
      if (error.status == 429) {
        throw const UpdateException(UpdateIssue.rateLimit);
      }
      if (error.status == 404) {
        throw const UpdateException(UpdateIssue.noRelease);
      }
      if (error.status == 403) throw _permission;
      if (error.status >= 500) throw _network;
      throw _invalidAsset;
    } on IOException {
      throw _network;
    } on TimeoutException {
      throw _network;
    } catch (_) {
      throw _invalidAsset;
    } finally {
      client.close(force: true);
    }
  }

  // Only a scoped read token belongs here, never a deploy key or password.
  static bool validToken(String? value) =>
      value != null &&
      RegExp(r'^github_pat_[A-Za-z0-9_]{24,220}$').hasMatch(value);

  @override
  Future<AvailableUpdate?> latest(String? token) => _request(token, (
    download,
  ) async {
    // Public releases have a stable download URL independent of the REST quota.
    final raw = private ? await download.latest() : null;
    if (raw != null &&
        (raw['draft'] != false ||
            raw['prerelease'] != false ||
            raw['assets'] is! List)) {
      throw _invalidAsset;
    }
    Map<String, dynamic> asset(String name) {
      final matches = (raw!['assets'] as List)
          .whereType<Map<String, dynamic>>()
          .where((a) => a['name'] == name);
      if (matches.length != 1) throw _invalidAsset;
      final a = matches.first;
      if (a['state'] != 'uploaded' ||
          a['id'] is! int ||
          (a['id'] as int) < 1 ||
          a['size'] is! int ||
          (a['size'] as int) < 1) {
        throw _invalidAsset;
      }
      return a;
    }

    final String manifest;
    if (private) {
      final metadata = asset('xlmusic-update.json');
      manifest = utf8.decode(
        await download.manifest(metadata['id'] as int, metadata['size'] as int),
      );
    } else {
      manifest = await Updates.fetchManifest(
        Uri.https(
          'github.com',
          '/$repository/releases/latest/download/xlmusic-update.json',
        ),
      );
    }
    final ReleaseInfo? info;
    try {
      info = await checkRelease(
        manifest: manifest,
        publicKey: publicKey,
        current: current,
        target: target,
        repo: repository,
      );
    } catch (e) {
      // The verifier reports this only after validating the manifest, its
      // repository and the release version. A Mac-only release is normal.
      if ((target.startsWith('android-') || target == 'windows-x64') &&
          e.toString().contains('此版本未提供当前平台的安装包')) {
        throw const UpdateException(UpdateIssue.noRelease);
      }
      throw const UpdateException(UpdateIssue.signature);
    }
    if (info == null) return null;
    final payload = jsonDecode(
      jsonDecode(manifest)['payload'] as String,
    ) as Map<String, dynamic>;
    if (payload['repo'] != repository ||
        info.version != payload['version'] ||
        (raw != null && raw['tag_name'] != 'v${info.version}') ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(info.version)) {
      throw _invalidAsset;
    }
    final signed = (payload['assets'] as List)
        .whereType<Map<String, dynamic>>()
        .singleWhere((a) => a['target'] == target);
    final name = signed['name'] as String;
    if (info.url !=
        'https://github.com/$repository/releases/download/v${info.version}/$name') {
      throw _invalidAsset;
    }
    final remote = private ? asset(name) : null;
    final digest = signed['sha256'] as String;
    final reported = remote?['digest'];
    if (reported != null && reported != 'sha256:$digest') throw _invalidAsset;
    if (target == 'android-arm64' || target == 'windows-x64') {
      // The target, filename, build and SHA-256 are covered by the envelope.
      // Rust has also checked the separate signature over the package digest.
      final match = RegExp(
        target == 'windows-x64'
            ? r'^XLMusic-(\d+\.\d+\.\d+)-([1-9]\d{0,8})-windows-x64\.zip$'
            : r'^XLMusic-(\d+\.\d+\.\d+)-([1-9]\d{0,8})-arm64-v8a\.apk$',
      ).firstMatch(name);
      final build = int.tryParse(match?.group(2) ?? '');
      final length = remote?['size'] as int? ?? 0;
      if (match?.group(1) != info.version ||
          signed.containsKey('sparkle') ||
          build == null ||
          build <= (int.tryParse(current.split('+').last) ?? 0) ||
          length > 256 * 1024 * 1024) {
        throw _invalidAsset;
      }
      return AvailableUpdate(
        version: info.version,
        notes: info.notes,
        name: name,
        build: build,
        length: length,
        signature: signed['signature'] as String,
        assetId: remote?['id'] as int?,
        digest: digest,
      );
    }
    if (!RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*\.(zip|dmg)$').hasMatch(name)) {
      throw _invalidAsset;
    }
    if (signed['sparkle'] case {
      'build': int build,
      'length': int length,
      'signature': String signature,
    }) {
      if (length <= 0 ||
          (remote != null && length != remote['size']) ||
          length > 2147483648 ||
          build <= (int.tryParse(current.split('+').last) ?? 0) ||
          signature.length != 88 ||
          base64Decode(signature).length != 64) {
        throw _invalidAsset;
      }
      return AvailableUpdate(
        version: info.version,
        notes: info.notes,
        name: name,
        build: build,
        length: length,
        signature: signature,
        assetId: remote?['id'] as int?,
        digest: digest,
      );
    }
    throw const UpdateException(UpdateIssue.unsupported);
  });

  @override
  Future<Map<String, Object>> installer(
    AvailableUpdate release,
    String? token,
  ) async {
    // Revalidate the signed contents (and the asset ID for private repos)
    // so a replacement cannot be installed under previously reviewed notes.
    final fresh = await latest(token);
    if (fresh == null ||
        fresh.assetId != release.assetId ||
        fresh.version != release.version ||
        fresh.build != release.build ||
        fresh.length != release.length ||
        fresh.name != release.name ||
        fresh.digest != release.digest ||
        fresh.notes != release.notes ||
        fresh.signature != release.signature) {
      throw _invalidAsset;
    }
    if (private && target == 'windows-x64') {
      throw const UpdateException(UpdateIssue.unsupported);
    }
    if (private && target != 'android-arm64') return fresh.installArguments();
    final url = await _request(
      private ? token : null,
      (d) => private
          ? d.privateRedirect(fresh.assetId!)
          : d.publicRedirect(fresh.version, fresh.name),
    );
    return fresh.installArguments(url: url);
  }
}

final class _Download {
  _Download(this.client, this.repo, this.token);
  final HttpClient client;
  final String repo;
  final String? token;
  Uri _uri(String suffix) =>
      Uri.https(GitHubReleaseFeed._api, '/repos/$repo/releases/$suffix');

  Future<HttpClientResponse> _get(Uri url, {bool binary = false}) async {
    final api = url.host == GitHubReleaseFeed._api;
    final publicAsset =
        token == null &&
        url.host == 'github.com' &&
        url.path.startsWith('/$repo/releases/download/');
    if (url.scheme != 'https' ||
        url.authority != url.host ||
        url.hasFragment ||
        (api
            ? !url.path.startsWith('/repos/$repo/releases')
            : !publicAsset && !GitHubReleaseFeed._cdns.contains(url.host))) {
      throw _invalidAsset;
    }
    final request = await client.getUrl(url);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (api) {
      request.headers.set(
        HttpHeaders.acceptHeader,
        binary ? 'application/octet-stream' : 'application/vnd.github+json',
      );
      request.headers.set('X-GitHub-Api-Version', '2026-03-10');
      if (token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
    }
    final response = await request.close();
    if (response.statusCode == 401) throw _permission;
    if (response.statusCode == 429 ||
        response.statusCode == 403 &&
            response.headers.value('x-ratelimit-remaining') == '0') {
      throw const UpdateException(UpdateIssue.rateLimit);
    }
    if (response.statusCode == 403) throw _permission;
    if (response.statusCode >= 500) throw _network;
    return response;
  }

  Future<Uint8List> _read(HttpClientResponse response, int max) async {
    final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
    if (response.statusCode != 200 ||
        (encoding != null && encoding.toLowerCase() != 'identity') ||
        response.contentLength > max) {
      throw _invalidAsset;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final data in response) {
      if (bytes.length + data.length > max) throw _invalidAsset;
      bytes.add(data);
    }
    if (bytes.isEmpty ||
        response.contentLength >= 0 && response.contentLength != bytes.length) {
      throw _invalidAsset;
    }
    return bytes.takeBytes();
  }

  Future<Map<String, dynamic>> latest() async {
    final r = await _get(_uri('latest'));
    if (r.statusCode == 404) {
      // A private repository without releases and a token without permission
      // both yield 404. Only a successful listing proves read access.
      await r.listen(null).cancel();
      final probe = await _get(
        Uri.https(GitHubReleaseFeed._api, '/repos/$repo/releases', {
          'per_page': '1',
        }),
      );
      if (probe.statusCode == 404) {
        throw token != null
            ? _permission
            : const UpdateException(UpdateIssue.repository);
      }
      if (jsonDecode(utf8.decode(await _read(probe, 1024 * 1024))) is List) {
        throw const UpdateException(UpdateIssue.noRelease);
      }
      throw _invalidAsset;
    }
    return jsonDecode(utf8.decode(await _read(r, 1024 * 1024)))
        as Map<String, dynamic>;
  }

  Future<Uri> _location(HttpClientResponse r) async {
    final location = r.headers.value(HttpHeaders.locationHeader);
    await r.listen(null).cancel();
    if (r.statusCode != HttpStatus.found ||
        location == null ||
        location.length > 8192) {
      throw _invalidAsset;
    }
    final uri = Uri.parse(location);
    if (uri.scheme != 'https' ||
        uri.authority != uri.host ||
        uri.hasFragment ||
        !GitHubReleaseFeed._cdns.contains(uri.host)) {
      throw _invalidAsset;
    }
    return uri;
  }

  Future<Uint8List> manifest(int id, int size) async {
    const max = 256 * 1024;
    if (size < 1 || size > max) throw _invalidAsset;
    var r = await _get(_uri('assets/$id'), binary: true);
    for (var i = 0; r.isRedirect && i < 4; i++) {
      r = await _get(await _location(r), binary: true);
    }
    final result = await _read(r, max);
    if (result.length != size) throw _invalidAsset;
    return result;
  }

  Future<String> privateRedirect(int id) async =>
      (await _location(await _get(_uri('assets/$id'), binary: true)))
          .toString();

  Future<String> publicRedirect(String version, String name) async {
    final url = Uri.https(
      'github.com',
      '/$repo/releases/download/v$version/$name',
    );
    return (await _location(await _get(url, binary: true))).toString();
  }
}
