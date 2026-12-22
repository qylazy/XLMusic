import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/accounts/catalog_media.dart';
import 'package:xl_music/src/accounts/kugou_qr.dart';
import 'package:xl_music/src/accounts/soda_qr.dart';
import 'package:xl_music/src/accounts/qr_http.dart';
import 'package:xl_music/src/cloud_track_reference.dart';
import 'package:xl_music/src/unified_music.dart';

QrResponse reply(Object body) => QrResponse(200, utf8.encode(jsonEncode(body)));
void main() {
  final hash = 'a' * 32;
  for (final kg in [true, false]) {
    test('catalog, credits and queue restoration kg=$kg', () async {
      Future<QrResponse> transport(QrRequest req, AccountOperation op) async {
        expect(req.headers.containsKey('cookie'), false);
        expect(req.uri.toString(), isNot(contains('secret')));
        expect(req.uri.queryParameters['keyword'], 'Test');
        return kg
            ? reply({
                'status': 1,
                'error_code': 0,
                'data': {
                  'total': 2,
                  'lists': [
                    {
                      'FileHash': hash,
                      'AlbumID': '1008840',
                      'SongName': 'Song',
                      'SingerName': 'Test',
                      'Duration': 180,
                    },
                  ],
                },
              })
            : reply({
                'errno': 0,
                'data': {
                  'has_more': true,
                  'list': [
                    {
                      'source': 'qishui',
                      'title': 'Song',
                      'item_id': '123',
                      'author_info': {'name': 'Test'},
                      'duration': 180,
                    },
                  ],
                },
              });
      }

      final CatalogMedia p = kg
          ? KugouQrProvider(transport: transport)
          : SodaQrProvider(transport: transport);
      final op = AccountOperation();
      final page = await p.searchTracks('secret', 'Test', 0, 1, op);
      expect(page.nextOffset, 1);
      expect(page.items.single.durationMs, 180000);
      expect(
        (await p.searchArtists('secret', 'Test', 0, 1, op)).items.single.name,
        'Test',
      );
      final row = CloudMusicRow((
        platform: p.mediaPlatform,
        web: false,
      ), page.items.single);
      final data = cloudTrackReference(row, 'b' * 64, 180000);
      expect(readCloudTrackReference(data, null)?.row.key, row.key);
      expect(
        readCloudTrackReference(data, null)?.row.item.kugouAlbumId,
        kg ? 1008840 : null,
      );
      expect(
        readCloudTrackReference({
          ...data!,
          'kugouAlbumId': '-1',
        }, null)?.row.item.kugouAlbumId,
        isNull,
      );
      expect(readCloudTrackReference({...data, 'web': true}, null), isNull);
    });
  }
  test('KuGou verifies the recording, origin and trial flag', () {
    expect(
      () =>
          kugouGrant(reply({'status': 0, 'errcode': 0, 'error': '需要付费'}), hash),
      throwsA(qrStreamNotAuthorized),
    );
    final grant = {
      'hash': hash,
      'url': 'https://sharefs.kugou.com/test.mp3',
      'errcode': '0',
      'status': '1',
      'timeLength': '240',
    };
    expect(kugouGrant(reply(grant), hash).host, 'sharefs.kugou.com');
    final backup = {
      ...grant,
      'url': '',
      'backup_url': [
        'https://fake.example.com/fs',
        'https://sharefs.tx.kugou.com/test.mp3',
      ],
    };
    expect(kugouGrant(reply(backup), hash).host, 'sharefs.tx.kugou.com');
    expect(
      () => kugouGrant(reply({...backup, 'is_trial': 1}), hash),
      throwsA(isA<AccountException>()),
    );
    for (final patch in [
      {'hash': 'b' * 32},
      {'url': 'https://sharefs.kugou.com.example.org/path'},
      {'is_free_part': 1},
      {'is_trial': true},
      {'is_free_part': '1'},
      {'url': 'http://sharefs.kugou.com/test'},
    ]) {
      expect(
        () => kugouGrant(reply({...grant, ...patch}), hash),
        throwsA(isA<AccountException>()),
      );
    }
  });
  test('Soda accepts a matching complete direct stream only', () {
    Uri read(Map<String, Object> fields) => sodaGrant(
      reply({
        'status_code': 0,
        'track': {
          'id': '123',
          'duration': 180000,
          'audio_info': {
            'play_info_list': [
              {
                'main_play_url': 'https://v3-luna.douyinvod.com/test',
                'duration': 180,
                ...fields,
              },
            ],
          },
        },
      }),
      '123',
    );
    expect(read({}).scheme, 'https');
    for (final patch in [
      {'play_auth': 'protected'},
      {'duration': 30},
      {'main_play_url': 'https://invalid.test/file'},
    ]) {
      expect(() => read(patch), throwsA(isA<AccountException>()));
    }
  });
}
