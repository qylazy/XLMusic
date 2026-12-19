part of 'qq_qr.dart';

final class _QqPlaylistSnapshot {
  _QqPlaylistSnapshot(this.session);

  final crypto.Digest session;
  List<AccountItem>? created;
  String? favoritesOwner;
}

final class _QqCredential {
  const _QqCredential(
    this.id,
    this.key,
    this.loginType,
    this.encryptedUin,
    this.expiresAt,
  );

  factory _QqCredential.fromMusicu(Map<String, Object?> data, int type) {
    final id = _id(data['str_musicid']) ?? _id(data['musicid']);
    final key = data['musickey'] ?? data['qm_keyst'];
    final encryptedUin = _text(data['encryptUin'] ?? data['encrypt_uin']);
    final created = _nonNegative(data['musickeyCreateTime']);
    final lifetime = _nonNegative(data['keyExpiresIn']);
    final expires =
        created != null && created > 0 && lifetime != null && lifetime > 0
        ? created + lifetime
        : null;
    if (id == null ||
        key is! String ||
        !_cookieValue.hasMatch(key) ||
        encryptedUin.length > 512) {
      throw invalidAccountResponse;
    }
    final credential = _QqCredential(id, key, type, encryptedUin, expires);
    credential.checkExpiry();
    return credential;
  }

  factory _QqCredential.decode(String raw) {
    if (raw.length > 8192) throw _unauthorized;
    final Object? value;
    try {
      value = jsonDecode(raw);
    } on FormatException {
      throw _unauthorized;
    }
    if (value
        case {
          'v': 1,
          'id': String id,
          'key': String key,
          'type': int type,
          'encryptedUin': String encryptedUin,
          'expiresAt': int? expiresAt,
        }
        when _id(id) != null &&
            _cookieValue.hasMatch(key) &&
            (type == 1 || type == 2) &&
            encryptedUin.length <= 512) {
      final credential = _QqCredential(id, key, type, encryptedUin, expiresAt);
      credential.checkExpiry();
      return credential;
    }
    throw _unauthorized;
  }

  final String id;
  final String key;
  final int loginType;
  final String encryptedUin;
  final int? expiresAt;

  void checkExpiry() {
    if (expiresAt case final expiry?
        when expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000) {
      throw _unauthorized;
    }
  }

  String encode() => jsonEncode({
    'v': 1,
    'id': id,
    'key': key,
    'type': loginType,
    'encryptedUin': encryptedUin,
    'expiresAt': expiresAt,
  });

  String cookie({bool forStream = false}) => _cookies({
    'uin': id,
    'qqmusic_uin': id,
    'qm_keyst': key,
    'qqmusic_key': key,
    if (forStream) 'tmeLoginType': '$loginType',
    if (forStream && loginType == 1) 'wxuin': id,
  });
}

Future<Map<String, Object?>> _musicuRequest(
  QqQrProvider provider,
  String module,
  String method,
  Map<String, Object> param,
  AccountOperation op, {
  _QqCredential? account,
  int? loginType,
  bool includeAuthToken = false,
}) async {
  final slot = account == null ? 'req' : 'req_0';
  try {
    final body = await _sendMusicu(
      provider,
      {
        slot: {'module': module, 'method': method, 'param': param},
      },
      op,
      account: account,
      loginType: loginType,
      includeAuthToken: includeAuthToken,
    );
    return _musicuData(body, slot, isLogin: loginType != null);
  } on AccountException catch (error) {
    if (account == null &&
        loginType == null &&
        error.code == AccountErrorCode.unauthorized) {
      // An anonymous endpoint cannot report on the saved QR session.
      throw _forbidden;
    }
    rethrow;
  }
}

Future<Map<String, Object?>> _sendMusicu(
  QqQrProvider provider,
  Map<String, Object> calls,
  AccountOperation op, {
  _QqCredential? account,
  int? loginType,
  bool includeAuthToken = false,
  bool isStream = false,
}) async {
  final gtk = account == null ? 5381 : _hash33(account.key, 5381);
  final comm = <String, Object>{
    'g_tk': gtk,
    'ct': 24,
    if (account == null) ...{
      'platform': 'yqq',
      'cv': 0,
      if (loginType == 1) 'tmeAppID': 'qqmusic',
      if (loginType != null) 'tmeLoginType': '$loginType',
    } else ...{
      'platform': 'yqq.json',
      'cv': 4747474,
      'format': 'json',
      'uin': account.id,
      'g_tk_new_20200303': gtk,
      'tmeLoginType': '${account.loginType}',
      if (includeAuthToken) 'authst': account.key,
    },
  };
  try {
    final response = await provider._send(
      QrRequest(
        Uri.https(_musicuHost, '/cgi-bin/musicu.fcg'),
        method: 'POST',
        headers: {
          'content-type': 'application/x-www-form-urlencoded',
          'origin': _musicOrigin,
          'referer': '$_musicOrigin/',
          if (account != null) 'cookie': account.cookie(forStream: isStream),
          if (includeAuthToken) 'cache-control': _noCache,
        },
        body: utf8.encode(jsonEncode({'comm': comm, ...calls})),
      ),
      op,
    );
    return _object(jsonDecode(response.text));
  } on FormatException {
    throw invalidAccountResponse;
  }
}

Map<String, Object?> _musicuData(
  Map<String, Object?> body,
  String slot, {
  bool isLogin = false,
  bool isStream = false,
}) {
  _checkMusicuCode(body['code'], isLogin: isLogin, isStream: isStream);
  final result = _object(body[slot]);
  _checkMusicuCode(result['code'], isLogin: isLogin, isStream: isStream);
  final data = _object(result['data']);
  for (final field in ['code', 'subcode']) {
    if (data[field] case final code?) {
      _checkMusicuCode(code, isLogin: isLogin, isStream: isStream);
    }
  }
  return data;
}

void _checkMusicuCode(
  Object? value, {
  required bool isLogin,
  bool isStream = false,
}) {
  final code = _nonNegative(value);
  if (code == 0) return;
  throw switch (code) {
    1000 || 104400 || 104401 => _unauthorized,
    104003 when isStream => qrStreamAddressMissing,
    20279 => const AccountException(
      AccountErrorCode.forbidden,
      'QQ 音乐登录设备达到平台限制，请在 QQ 音乐处理后重试',
    ),
    20272 || 20274 => const AccountException(
      AccountErrorCode.forbidden,
      'QQ 音乐账号绑定异常，请在官方客户端检查账号',
    ),
    20277 || 20278 || 20450 => _forbidden,
    104604 => const AccountException(
      AccountErrorCode.rateLimited,
      'QQ 音乐登录请求过于频繁，请稍后重试',
    ),
    final code? when isLogin => AccountException(
      AccountErrorCode.forbidden,
      'QQ 音乐拒绝了登录请求（状态码 $code）',
    ),
    _ => invalidAccountResponse,
  };
}

Future<AccountProfile> _readQqProfile(
  QqQrProvider provider,
  String raw,
  AccountOperation op,
) async {
  op.check();
  final account = _QqCredential.decode(raw);
  return (await _qqSelfProfile(provider, account, op)).profile;
}

Future<({AccountProfile profile, String encryptedUin})> _qqSelfProfile(
  QqQrProvider provider,
  _QqCredential account,
  AccountOperation op,
) async {
  final data = await _musicuRequest(
    provider,
    'music.UserInfo.userInfoServer',
    'GetLoginUserInfo',
    {},
    op,
    account: account,
  );
  final info = _object(data['info']);
  // The self-profile RPC can omit the music ID. Its uin can be a QQ number.
  final musicIds = [_id(info['str_musicid']), _id(info['musicid'])].nonNulls;
  if (musicIds.any((id) => id != account.id)) {
    throw const AccountException(
      AccountErrorCode.unauthorized,
      'QQ 音乐本人资料与当前账号不匹配，请重新扫码',
    );
  }
  final message = _text(data['errMsg']);
  if (message.isNotEmpty && message != 'OK') throw invalidAccountResponse;
  final name = [
    _text(info['nick']),
    _text(info['nickname']),
    _text(info['name']),
  ].firstWhere((value) => value.isNotEmpty, orElse: () => '');
  if (musicIds.isEmpty && name.isEmpty) {
    throw const AccountException(
      AccountErrorCode.invalidResponse,
      'QQ 音乐本人资料缺少可核验的账号信息',
    );
  }
  return (
    profile: AccountProfile(account.id, name.isEmpty ? account.id : name),
    encryptedUin: _text(info['encrypt_uin'] ?? info['encryptUin']),
  );
}

Future<AccountPage> _readQqPage(
  QqQrProvider provider,
  String raw,
  String? playlistId,
  int offset,
  int limit,
  AccountOperation op,
) async {
  _checkQqPage(offset, limit, op);
  var snapshot = provider._playlistSnapshot;
  try {
    final account = _QqCredential.decode(raw);
    if (playlistId == null) {
      final session = crypto.sha256.convert(utf8.encode(raw));
      if (offset == 0 || snapshot == null || snapshot.session != session) {
        snapshot = provider._playlistSnapshot = _QqPlaylistSnapshot(session);
      }
      return await _qqPlaylists(provider, account, snapshot, offset, limit, op);
    }

    final public = QqQrProvider.isPublicPlaylist(playlistId);
    final id = public
        ? playlistId.substring(_qqPublicPlaylistPrefix.length)
        : playlistId;
    final match = _playlistId.firstMatch(id);
    final tid = int.tryParse(match?.group(1) ?? '');
    final directory = match?.group(2);
    if (tid == null ||
        (tid == 0 && directory == null) ||
        (public && directory != null)) {
      throw const AccountException(
        AccountErrorCode.invalidInput,
        'QQ 音乐歌单标识无效',
      );
    }
    final dirId = directory == null ? 0 : int.parse(directory);
    return await _qqPlaylistTracks(
      provider,
      tid,
      dirId,
      offset,
      limit,
      op,
      account: public ? null : account,
    );
  } on AccountException catch (error) {
    op.check();
    if (identical(provider._playlistSnapshot, snapshot)) {
      if (error.code == AccountErrorCode.unauthorized) {
        provider._playlistSnapshot = null;
      }
    } else if (playlistId == null) {
      throw accountCancelled;
    }
    rethrow;
  }
}

Future<AccountPage> _qqPlaylistTracks(
  QqQrProvider provider,
  int tid,
  int dirId,
  int offset,
  int limit,
  AccountOperation op, {
  _QqCredential? account,
  bool personalized = false,
}) async {
  final selfLikes = tid == 0 && dirId == _qqLikesDirectory;
  final data = await _musicuRequest(
    provider,
    'music.srfDissInfo.DissInfo',
    'CgiGetDiss',
    {
      'disstid': tid,
      'dirid': dirId,
      'tag': true,
      'song_begin': offset,
      'song_num': limit,
      'userinfo': true,
      'orderlist': true,
      'enc_host_uin': dirId > 0 ? account!.encryptedUin : '',
    },
    op,
    account: account,
    includeAuthToken: account != null,
  );
  if (selfLikes) _checkQqLikesOwner(data, account!);
  if (data['dirinfo'] case final info? when personalized) {
    final directory = _object(info);
    final returnedId =
        directory['id'] ?? directory['tid'] ?? directory['disstid'];
    if (returnedId != null && _nonNegative(returnedId) != tid) {
      throw invalidAccountResponse;
    }
  }
  final songs = _rows(data['songlist']).map(_song).toList();
  // Older replies omit songlist_size and use an empty list as the end marker.
  // When the service supplies its page size and total, detect a missing page.
  final total = _nonNegative(data['total_song_num']);
  if (songs.isEmpty &&
      data['songlist_size'] != null &&
      total != null &&
      offset < total) {
    throw invalidAccountResponse;
  }
  return AccountPage(
    songs,
    _nextOffset(data, songs.length, offset, limit, 'total_song_num'),
    personalized: personalized,
  );
}

void _checkQqPage(int offset, int limit, AccountOperation op) {
  op.check();
  if (offset < 0 || limit < 1 || limit > 100 || offset > 2147483647 - limit) {
    throw const AccountException(AccountErrorCode.invalidInput, 'QQ 音乐分页参数无效');
  }
}

Future<List<AccountItem>> _readQqCreatedPlaylists(
  QqQrProvider provider,
  _QqCredential account,
  AccountOperation op,
) async {
  final data = await _musicuRequest(
    provider,
    'music.musicasset.PlaylistBaseRead',
    'GetPlaylistByUin',
    {'uin': account.id},
    op,
    account: account,
  );
  // GetPlaylistByUin has no offset. Verify completion before treating the
  // result as the full created section of the combined library.
  final created = _rows(data['v_playlist']);
  final createdTotal = _nonNegative(data['total']);
  if (_qqFlag(data['bFinish']) == false ||
      (createdTotal != null && createdTotal > created.length)) {
    throw const AccountException(
      AccountErrorCode.invalidResponse,
      'QQ 音乐只返回了部分自建歌单，请稍后重试',
    );
  }
  return List.unmodifiable(created.map((row) => _playlist(row, owned: true)));
}

Future<AccountPage> _qqPlaylists(
  QqQrProvider provider,
  _QqCredential account,
  _QqPlaylistSnapshot snapshot,
  int offset,
  int limit,
  AccountOperation op,
) async {
  void checkSnapshot() {
    op.check();
    if (!identical(provider._playlistSnapshot, snapshot)) {
      throw accountCancelled;
    }
  }

  var created = snapshot.created;
  if (created == null) {
    final loaded = await _readQqCreatedPlaylists(provider, account, op);
    checkSnapshot();
    created = snapshot.created ??= loaded;
  }
  final end = min(offset + limit, created.length);
  final items = offset < end ? created.sublist(offset, end) : <AccountItem>[];
  final next = offset + items.length;
  if (next < created.length) return AccountPage(items, next);
  var owner = account.encryptedUin;
  if (owner.isEmpty) {
    // Earlier QR credentials could omit the encrypted account ID required by
    // the favorites RPC. Recover it from the authenticated self profile.
    owner = snapshot.favoritesOwner ?? '';
    if (owner.isEmpty) {
      final profile = await _qqSelfProfile(provider, account, op);
      checkSnapshot();
      if (profile.encryptedUin.isNotEmpty) {
        owner = snapshot.favoritesOwner ??= profile.encryptedUin;
      }
    }
  }
  if (owner.isEmpty) return AccountPage(items, null);

  final favoriteOffset = max(0, offset - created.length);
  final remaining = limit - items.length;
  final favorites = await _musicuRequest(
    provider,
    'music.musicasset.PlaylistFavRead',
    'GetPlaylistFavInfo_v2',
    {'uin': owner, 'offset': favoriteOffset, 'size': max(1, remaining)},
    op,
    account: account,
  );
  checkSnapshot();
  final rows = _rows(favorites['v_list']);
  if (rows.isEmpty &&
      favoriteOffset == 0 &&
      _qqFlag(favorites['hide']) == true) {
    throw _forbidden;
  }
  final favoriteTotal = _nonNegative(favorites['total']);
  if (rows.isEmpty &&
      (_qqFlag(favorites['hasmore']) == true ||
          (favoriteTotal != null && favoriteOffset < favoriteTotal))) {
    throw invalidAccountResponse;
  }
  final favoriteNext = _nextOffset(
    favorites,
    rows.length,
    favoriteOffset,
    max(1, remaining),
    'total',
  );
  if (remaining == 0) return AccountPage(items, rows.isEmpty ? null : next);
  items.addAll(rows.map((row) => _playlist(row, owned: false)));
  return AccountPage(
    items,
    favoriteNext == null ? null : created.length + favoriteNext,
  );
}

final _positiveId = RegExp(r'^[1-9][0-9]{0,19}$');
final _playlistId = RegExp(r'^(0|[1-9][0-9]{0,18})(?::([1-9][0-9]{0,9}))?$');
final _mid = RegExp(r'^[A-Za-z0-9]{1,32}$');

String? _id(Object? value) {
  final string = value is int ? '$value' : _text(value);
  return _positiveId.hasMatch(string) ? string : null;
}

String _text(Object? value) => value is String ? value.trim() : '';

int? _nonNegative(Object? value) {
  final number = value is int ? value : int.tryParse(_text(value));
  return number != null && number >= 0 ? number : null;
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) throw invalidAccountResponse;
  return value;
}

Iterable<Map<String, Object?>> _rows(Object? value) {
  if (value is! List<Object?>) throw invalidAccountResponse;
  return value.map(_object);
}

int? _nextOffset(
  Map<String, Object?> data,
  int count,
  int offset,
  int limit,
  String totalKey,
) {
  if (count > limit) throw invalidAccountResponse;
  final total = _nonNegative(data[totalKey]);
  final more = _qqFlag(data['hasmore']);
  if (count == 0) return null;
  final next = offset + count;
  if (more == true ||
      (total != null && next < total) ||
      (more == null && total == null && count == limit)) {
    return next;
  }
  return null;
}

bool? _qqFlag(Object? value) => switch (value) {
  true || 1 || '1' => true,
  false || 0 || '0' => false,
  null => null,
  _ => throw invalidAccountResponse,
};

AccountItem _playlist(Map<String, Object?> row, {required bool owned}) {
  final tid =
      int.tryParse(_id(row['tid'] ?? row['dissid'] ?? row['id']) ?? '') ?? 0;
  final dirId = owned ? _nonNegative(row['dirId'] ?? row['dirid']) ?? 0 : 0;
  final name = _text(
    row['dirName'] ?? row['dissname'] ?? row['name'] ?? row['title'],
  );
  if ((tid <= 0 && dirId <= 0) || name.isEmpty) throw invalidAccountResponse;
  final id = dirId > 0 ? '$tid:$dirId' : '$tid';
  final count = _nonNegative(row['songNum'] ?? row['songnum']);
  return AccountItem(
    id,
    name,
    count == null ? '' : '$count 首歌曲',
    sourceUrl: tid > 0 ? _qqPlaylistUrl(tid) : null,
    coverUrl: _qqPlaylistCover(row),
  );
}

Uri? _qqPlaylistCover(Map<String, Object?> row) {
  for (final field in [
    'cover',
    'picUrl',
    'picurl',
    'bigpicUrl',
    'albumPicUrl',
    'logo',
  ]) {
    final cover = cloudCoverUrl(AccountPlatform.qq, row[field]);
    if (cover != null) return cover;
  }
  return null;
}

Uri _qqPlaylistUrl(int tid) =>
    Uri.https(_musicSite, '/n/ryqq_v2/playlist/$tid');

AccountItem _song(Map<String, Object?> row) {
  final wrapped = row['musicData'] ?? row['track'];
  final data = wrapped == null ? row : _object(wrapped);
  final mid = _text(data['mid'] ?? data['songmid']);
  final hasMid = _mid.hasMatch(mid);
  final id = hasMid ? mid : _id(data['id'] ?? data['songid']);
  final name = _text(data['title'] ?? data['name'] ?? data['songname']);
  if (id == null || name.isEmpty) throw invalidAccountResponse;
  final singers = data['singer'];
  final artist = singers == null
      ? ''
      : _rows(singers)
            .map((singer) => _text(singer['name']))
            .where((name) => name.isNotEmpty)
            .join(' / ');
  return AccountItem(
    id,
    name,
    artist,
    sourceUrl: hasMid
        ? Uri.https(_musicSite, '/n/ryqq_v2/songDetail/$mid')
        : null,
    album: switch (data['album']) {
      Map album => _text(album['name'] ?? album['title'] ?? data['albumname']),
      _ => _text(data['albumname']),
    },
    durationMs: accountTrackDuration(data['interval'], seconds: true),
    coverUrl: _qqSongCover(data),
  );
}

Uri? _qqSongCover(Map<String, Object?> song) {
  final album = song['album'];
  final candidates = [
    if (album is Map<String, Object?>) album['mid'],
    song['albummid'],
    song['albumMid'],
  ];
  for (final candidate in candidates) {
    if (candidate is String && _mid.hasMatch(candidate)) {
      return Uri.https(
        'y.gtimg.cn',
        '/music/photo_new/T002R300x300M000$candidate.jpg',
      );
    }
  }
  return null;
}
