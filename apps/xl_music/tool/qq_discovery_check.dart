import 'dart:convert';
import 'dart:io';

import 'package:xl_music/src/accounts/connection.dart';
import 'package:xl_music/src/accounts/models.dart';
import 'package:xl_music/src/accounts/qq_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';

// The provider checks credential shape locally. The transport below permits
// only anonymous editorial and public playlist requests.
const _localCredential =
    '{"v":1,"id":"1","key":"offline-probe","type":2,'
    '"encryptedUin":"","expiresAt":null}';

Future<void> main() async {
  const host = 'u.y.qq.com';
  final endpoint = Uri.https(host, '/cgi-bin/musicu.fcg');
  final send = qrTransportFor([host]);
  final provider = QqQrProvider(
    transport: (request, op) {
      if (request.uri != endpoint ||
          request.method != 'POST' ||
          request.headers.keys.any(
            (key) =>
                const {'cookie', 'authorization'}.contains(key.toLowerCase()),
          )) {
        throw invalidAccountResponse;
      }
      final body = jsonDecode(utf8.decode(request.body!)) as Map;
      final comm = body['comm'] as Map;
      final rpc = body['req'] as Map;
      final params = rpc['param'] as Map;
      final publicRead = switch ((rpc['module'], rpc['method'])) {
        ('playlist.HotRecommendServer', 'get_hot_recommend') =>
          params.length == 2 && params['async'] == 1 && params['cmd'] == 2,
        ('music.srfDissInfo.DissInfo', 'CgiGetDiss') =>
          params.length == 8 &&
              params['disstid'] is int &&
              (params['disstid'] as int) > 0 &&
              params['dirid'] == 0 &&
              params['enc_host_uin'] == '' &&
              params['song_begin'] is int &&
              params['song_num'] == 2 &&
              params['tag'] == true &&
              params['userinfo'] == true &&
              params['orderlist'] == true,
        _ => false,
      };
      if (!publicRead ||
          body.length != 2 ||
          rpc.length != 3 ||
          comm.length != 4 ||
          comm['g_tk'] != 5381 ||
          comm['ct'] != 24 ||
          comm['cv'] != 0 ||
          comm['platform'] != 'yqq') {
        throw invalidAccountResponse;
      }
      return send(request, op);
    },
  );
  final op = AccountOperation();
  try {
    final first = await provider.recommendations(_localCredential, 0, 2, op);
    if (first.items.isEmpty || first.personalized) throw invalidAccountResponse;
    final seen = first.items.map((item) => item.id).toSet();
    var count = first.items.length;
    var covers = first.items.where((item) => item.coverUrl != null).length;
    var next = first.nextOffset;
    while (next != null) {
      final page = await provider.recommendations(
        _localCredential,
        next,
        2,
        op,
      );
      if (page.personalized || page.items.any((item) => !seen.add(item.id))) {
        throw invalidAccountResponse;
      }
      count += page.items.length;
      covers += page.items.where((item) => item.coverUrl != null).length;
      next = page.nextOffset;
    }
    final id = first.items.first.id;
    final tracks = await provider.page(_localCredential, id, 0, 2, op);
    if (tracks.items.isEmpty || tracks.nextOffset == null) {
      throw invalidAccountResponse;
    }
    final nextTracks = await provider.page(
      _localCredential,
      id,
      tracks.nextOffset!,
      2,
      op,
    );
    if (nextTracks.items.isEmpty || covers == 0) throw invalidAccountResponse;
    stdout.writeln('QQ editorial playlists: $count');
    stdout.writeln('QQ playlist cover URLs: $covers');
    stdout.writeln(
      'QQ public tracks: ${tracks.items.length} + ${nextTracks.items.length}',
    );
  } on AccountException catch (error) {
    stderr.writeln('QQ discovery check failed (${error.code.name})');
    exitCode = 1;
  } finally {
    op.cancel();
  }
}
