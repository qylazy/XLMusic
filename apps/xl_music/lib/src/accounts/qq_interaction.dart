part of 'qq_qr.dart';

// Playlist search has its own response shape and uses the same first-party
// music service as the account library. Use playlist IDs (never song MIDs).
Future<AccountPage> _searchQqPlaylists(
  QqQrProvider provider,
  String? credential,
  String query,
  int offset,
  int limit,
  AccountOperation op,
) async {
  _checkQqPage(offset, limit, op);
  if (credential == null) throw _unauthorized;
  if (offset % limit != 0) throw invalidAccountResponse;
  final page = offset ~/ limit + 1;
  final data = await _musicuRequest(
    provider,
    'music.search.SearchCgiService',
    'DoSearchForQQMusicDesktop',
    {
      'query': query,
      'search_type': 3,
      'remoteplace': 'sizer.newclient.playlist',
      'page_num': page,
      'num_per_page': limit,
      'grp': 1,
    },
    op,
    account: _QqCredential.decode(credential),
  );
  final meta = _object(data['meta']);
  final body = _object(data['body']);
  final section = body['songlist'];
  final rows = section is Map ? section['list'] : body['item_songlist'];
  if (rows is! List ||
      rows.length > limit ||
      (meta['curpage'] != null && _nonNegative(meta['curpage']) != page)) {
    throw invalidAccountResponse;
  }
  final total = _nonNegative(meta['sum']) ?? _nonNegative(meta['estimate_sum']);
  final more =
      rows.length == limit &&
      (total != null && total > 0
          ? offset + limit < total
          : (_nonNegative(meta['nextpage']) ?? 0) > page);
  return AccountPage(
    rows.map((raw) {
      final row = _object(raw);
      final id = int.tryParse(_id(row['dissid']) ?? '');
      final title = _playlistSearchText(row['dissname']);
      if (id == null || title.isEmpty) throw invalidAccountResponse;
      final creator = row['creator'];
      final owner = _playlistSearchText(
        (creator is Map ? creator['name'] : null) ?? row['nickname'],
      );
      return AccountItem(
        '$id',
        title,
        owner,
        sourceUrl: _qqPlaylistUrl(id),
        coverUrl:
            cloudCoverUrl(AccountPlatform.qq, row['imgurl']) ??
            _qqPlaylistCover(row),
      );
    }),
    more ? offset + limit : null,
  );
}

String _playlistSearchText(Object? value) =>
    _text(value)
        .replaceAll(RegExp(r'</?em>', caseSensitive: false), '')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .trim();

Future<AccountPage> _searchQq(
  QqQrProvider provider,
  String? credential,
  String query,
  int offset,
  int limit,
  AccountOperation op, {
  bool artists = false,
}) async {
  _checkQqPage(offset, limit, op);
  if (offset % limit != 0) throw invalidAccountResponse;
  if (credential != null) _QqCredential.decode(credential);
  // The public catalog has a separate request surface from the account API.
  // Search terms can be sent without sharing the user's session cookies.
  final page = offset ~/ limit + 1;
  final response = await provider._send(
    QrRequest(
      Uri.https(_qqCatalogHost, '/soso/fcgi-bin/client_search_cp', {
        'format': 'json',
        'w': query,
        'p': '$page',
        'n': '$limit',
        't': artists ? '9' : '0',
      }),
      headers: {'referer': _musicHome},
    ),
    op,
  );
  try {
    final body = _object(jsonDecode(response.text));
    _checkMusicuCode(body['code'], isLogin: false);
    final data = _object(body['data']);
    if (data[artists ? 'singer' : 'song']
        case {
          'list': List rows,
          'totalnum': int total,
          'curpage': int actualPage,
        }
        when rows.length <= limit && total >= 0 && actualPage == page) {
      return AccountPage(
        rows.map(
          (row) => artists ? _artistFromQqSearch(row) : _song(_object(row)),
        ),
        rows.length == limit && offset + limit < total ? offset + limit : null,
      );
    }
  } on FormatException {
    throw invalidAccountResponse;
  } on AccountException catch (error) {
    if (error.code == AccountErrorCode.unauthorized) throw _forbidden;
    rethrow;
  }
  throw invalidAccountResponse;
}

AccountItem _artistFromQqSearch(Object? row) {
  if (row case {'singerMID': String id, 'singerName': String name}
      when _mid.hasMatch(id) && name.trim().isNotEmpty) {
    return AccountItem(
      id,
      name,
      '',
      coverUrl: cloudCoverUrl(AccountPlatform.qq, (row as Map)['singerPic']),
    );
  }
  throw invalidAccountResponse;
}

Future<void> _setQqFavorite(
  QqQrProvider provider,
  String credential,
  String trackId,
  bool favorite,
  AccountOperation op,
) async {
  if (!_mid.hasMatch(trackId)) throw invalidAccountResponse;
  final account = _QqCredential.decode(credential);
  await _qqSelfProfile(provider, account, op);
  final id = int.tryParse(trackId);
  final details = await _musicuRequest(
    provider,
    'music.pf_song_detail_svr',
    'get_song_detail_yqq',
    id == null ? {'song_mid': trackId} : {'song_id': id},
    op,
    account: account,
  );
  final track = _object(details['track_info']);
  final songId = int.tryParse(_id(track['id']) ?? '');
  if (songId == null ||
      (id == null ? track['mid'] != trackId : songId != id) ||
      _nonNegative(track['type'] ?? 0) != 0) {
    throw invalidAccountResponse;
  }
  final directory = await _qqFavoriteDirectory(provider, account, op);
  final gtk = _hash33(account.key, 5381);
  final payload = utf8.encode(
    jsonEncode({
      'comm': {
        'ct': 24,
        'cv': 4747474,
        'platform': 'yqq.json',
        'uin': account.id,
        'qq': account.id,
        'authst': account.key,
        'tmeLoginType': account.loginType,
        'g_tk': gtk,
        'g_tk_new_20200303': gtk,
        'format': 'json',
        'inCharset': 'utf-8',
        'outCharset': 'utf-8',
        'notice': 0,
        'need_new_code': 1,
      },
      'req_0': {
        'module': 'music.musicasset.PlaylistDetailWrite',
        'method': favorite ? 'AddSonglist' : 'DelSonglist',
        'param': {
          'dirId': directory,
          'v_songInfo': [
            {'songId': songId, 'songType': 0},
          ],
        },
      },
    }),
  );
  account.checkExpiry();
  final response = await provider._send(
    QrRequest(
      Uri.https(_signedMusicHost, '/cgi-bin/musics.fcg', {
        '_': '${DateTime.now().millisecondsSinceEpoch}',
        'encoding': 'ag-1',
        'sign': _qqRequestSignature(payload),
      }),
      method: 'POST',
      headers: {
        'content-type': 'text/plain',
        'origin': _musicOrigin,
        'referer': _musicHome,
        'cache-control': _noCache,
        'cookie': account.cookie(forStream: true),
      },
      body: ascii.encode(_qqEncryptRequest(payload)),
    ),
    op,
  );
  try {
    final bytes = response.bytes;
    final decoded = bytes.isNotEmpty && bytes.first == 123
        ? bytes
        : [
            for (var i = 0; i < bytes.length; i++)
              bytes[i] ^ _qqResponseMask[i % _qqResponseMask.length],
          ];
    final body = _object(jsonDecode(utf8.decode(decoded)));
    _checkMusicuCode(body['code'], isLogin: false);
    final reply = _object(body['req_0']);
    _checkMusicuCode(reply['code'], isLogin: false);
    final data = reply['data'];
    if (data != null) {
      final fields = _object(data);
      for (final field in ['code', 'subcode', 'retCode']) {
        if (fields[field] case final code?) {
          _checkMusicuCode(code, isLogin: false);
        }
      }
    }
  } on FormatException {
    throw invalidAccountResponse;
  }
}

Future<int> _qqFavoriteDirectory(
  QqQrProvider provider,
  _QqCredential account,
  AccountOperation op,
) async {
  final data = await _musicuRequest(
    provider,
    'music.musicasset.PlaylistBaseRead',
    'GetPlaylistByUin',
    {'uin': account.id, 'bWithoutStatus': false},
    op,
    account: account,
  );
  final rows = _rows(data['v_playlist']);
  int? directory(Map<String, Object?> row) =>
      _nonNegative(row['dirId'] ?? row['dirid']);
  if (rows.any((row) => directory(row) == _qqLikesDirectory)) {
    return _qqLikesDirectory;
  }

  // On accounts with another internal directory number, bind it to the
  // content ID returned by the authenticated system-likes endpoint.
  final likes = await _musicuRequest(
    provider,
    'music.srfDissInfo.DissInfo',
    'CgiGetDiss',
    {
      'disstid': 0,
      'dirid': _qqLikesDirectory,
      'song_begin': 0,
      'song_num': 1,
      'userinfo': true,
      'enc_host_uin': account.encryptedUin,
    },
    op,
    account: account,
    includeAuthToken: true,
  );
  _checkQqLikesOwner(likes, account);
  final info = _object(likes['dirinfo']);
  final tid = _nonNegative(info['id'] ?? info['tid'] ?? info['disstid']);
  if (tid != null && tid > 0) {
    final matched = rows
        .where((row) => _nonNegative(row['tid']) == tid)
        .map(directory)
        .nonNulls
        .where((id) => id > 0)
        .toSet();
    if (matched.length == 1) return matched.single;
  }
  throw const AccountException(
    AccountErrorCode.notFound,
    'QQ 音乐未返回可核验的「我喜欢」歌单',
  );
}

// QQ's Web request format, adapted from Jixun Wu's MIT-licensed qmweb-sign.
// See assets/licenses/qmweb-sign.txt for the full notice.
String _qqRequestSignature(List<int> payload) {
  const first = [23, 14, 6, 36, 16, 7, 19];
  const last = [16, 1, 32, 12, 19, 27, 8, 5];
  const mask = [
    89,
    39,
    179,
    150,
    218,
    82,
    58,
    252,
    177,
    52,
    186,
    123,
    120,
    64,
    242,
    133,
    143,
    161,
    121,
    179,
  ];
  final digest = crypto.sha1.convert(payload);
  final hex = digest.toString();
  final middle = base64
      .encode([for (var i = 0; i < mask.length; i++) digest.bytes[i] ^ mask[i]])
      .replaceAll(RegExp(r'[/+=]'), '')
      .toLowerCase();
  return 'zzc${first.map((i) => hex[i]).join()}$middle${last.map((i) => hex[i]).join()}';
}

String _qqEncryptRequest(List<int> payload) {
  const key = [
    189,
    48,
    95,
    16,
    208,
    255,
    116,
    182,
    239,
    84,
    218,
    184,
    53,
    181,
    225,
    207,
  ];
  final random = Random.secure();
  final nonce = Uint8List.fromList(
    List.generate(12, (_) => random.nextInt(256)),
  );
  final cipher = GCMBlockCipher(AESEngine())
    ..init(
      true,
      AEADParameters(
        KeyParameter(Uint8List.fromList(key)),
        128,
        nonce,
        Uint8List(0),
      ),
    );
  return base64.encode([
    ...nonce,
    ...cipher.process(Uint8List.fromList(payload)),
  ]);
}

const _qqResponseMask = [
  122,
  63,
  140,
  29,
  94,
  155,
  47,
  10,
  108,
  77,
  126,
  139,
  31,
  58,
  92,
  157,
  14,
  43,
  111,
  74,
  129,
];
