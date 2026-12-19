part of 'qq_qr.dart';

// QQ reserves this directory under each account for its liked songs.
const _qqLikesDirectory = 201;
const _qqPublicPlaylistPrefix = 'public:';
const _qqFeaturedPlaylistType = 10014;
const _qqDailyPlaylistSubtype = 510;

Future<AccountPage> _readQqDaily(
  QqQrProvider provider,
  String raw,
  int offset,
  int limit,
  AccountOperation op,
) async {
  _checkQqPage(offset, limit, op);
  final account = _QqCredential.decode(raw);
  // The same feed is also served to guests. Confirm the account session
  // independently before treating its daily card as personalized.
  await _qqSelfProfile(provider, account, op);
  final day = _qqDayStart();
  final feed = await _musicuRequest(
    provider,
    'music.recommend.RecommendFeed',
    'get_recommend_feed',
    {'direction': 0, 'page': 1, 'v_cache': [], 'v_uniq': [], 's_num': 0},
    op,
    account: account,
    includeAuthToken: true,
  );
  if (feed['retcode'] case final code?) {
    _checkMusicuCode(code, isLogin: false);
  }
  const unavailable = AccountException(
    AccountErrorCode.notFound,
    'QQ 音乐没有返回当前账号今天的每日推荐',
  );
  final cards = _rows(feed['v_shelf'])
      .expand((shelf) => _rows(shelf['v_niche'] ?? const []))
      .expand((niche) => _rows(niche['v_card'] ?? const []))
      .where((card) => _nonNegative(card['subtype']) == _qqDailyPlaylistSubtype)
      .toList();
  if (cards.isEmpty) throw unavailable;
  final card = cards.singleOrNull ?? (throw invalidAccountResponse);
  final id = int.tryParse(_id(card['id']) ?? '');
  final time = _nonNegative(card['time']);
  if (id == null || time == null) throw invalidAccountResponse;
  if (time < day ||
      time >= day + Duration.secondsPerDay ||
      _qqDayStart() != day) {
    throw unavailable;
  }
  final tracks = await _qqPlaylistTracks(
    provider,
    id,
    0,
    offset,
    limit,
    op,
    account: account,
    personalized: true,
  );
  if (_qqDayStart() != day) throw unavailable;
  return tracks;
}

int _qqDayStart() {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  const shanghai = 8 * Duration.secondsPerHour;
  return ((now + shanghai) ~/ Duration.secondsPerDay) * Duration.secondsPerDay -
      shanghai;
}

void _checkQqLikesOwner(Map<String, Object?> data, _QqCredential account) {
  final info = data['dirinfo'] == null
      ? const <String, Object?>{}
      : _object(data['dirinfo']);
  final directory = info['dirid'];
  final ownDirectory = info['owndir'];
  final isOwner = ownDirectory == true || _nonNegative(ownDirectory) == 1;
  final owner = _text(info['encrypt_uin']);
  // Older sessions can lack the encrypted UIN. Require QQ's ownership flag
  // when the request cannot name the account's encrypted owner explicitly.
  if ((directory != null && _nonNegative(directory) != _qqLikesDirectory) ||
      (ownDirectory != null && !isOwner) ||
      (account.encryptedUin.isEmpty && !isOwner) ||
      (owner.isNotEmpty &&
          account.encryptedUin.isNotEmpty &&
          owner != account.encryptedUin)) {
    throw invalidAccountResponse;
  }
}

Future<AccountPage> _readQqRecommendations(
  QqQrProvider provider,
  int offset,
  int limit,
  AccountOperation op,
) async {
  _checkQqPage(offset, limit, op);

  // This endpoint returns the full editorial list. Page over the same list
  // until the caller starts again, even if QQ updates its selection meanwhile.
  var playlists = provider._featuredPlaylists;
  if (offset == 0 || playlists == null) {
    final load = provider._featuredLoad = Object();
    final data = await _musicuRequest(
      provider,
      'playlist.HotRecommendServer',
      'get_hot_recommend',
      {'async': 1, 'cmd': 2},
      op,
    );
    final featured = <int, AccountItem>{};
    for (final row in _rows(data['v_hot'])) {
      final type = _nonNegative(row['type']);
      if (type == null) throw invalidAccountResponse;
      if (type != _qqFeaturedPlaylistType) continue;
      final tid = int.tryParse(_id(row['content_id']) ?? '');
      final title = _text(row['title']);
      final listeners = _nonNegative(row['listen_num']);
      if (tid == null || title.isEmpty) throw invalidAccountResponse;
      featured.putIfAbsent(
        tid,
        () => AccountItem(
          '$_qqPublicPlaylistPrefix$tid',
          title,
          listeners == null ? '' : '$listeners 次收听',
          sourceUrl: _qqPlaylistUrl(tid),
          coverUrl: _qqPlaylistCover(row),
        ),
      );
    }
    playlists = List.unmodifiable(featured.values);
    op.check();
    if (identical(provider._featuredLoad, load)) {
      provider._featuredPlaylists = playlists;
      provider._shownFeaturedIds.clear();
    }
  }
  final end = offset + limit;
  final page = AccountPage(
    playlists.skip(offset).take(limit),
    end < playlists.length ? end : null,
    personalized: false,
  );
  if (identical(provider._featuredPlaylists, playlists)) {
    provider._shownFeaturedIds.addAll(page.items.map((item) => item.id));
  }
  return page;
}
