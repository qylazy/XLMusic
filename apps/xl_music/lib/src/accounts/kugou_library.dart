part of 'kugou_qr.dart';

const _libraryPageInsteadOfData = AccountException(
  AccountErrorCode.invalidResponse,
  '酷狗云收藏返回了网页，未能读取歌单。可稍后重试或改用官网同步',
);

List<AccountItem> _libraryItems(
  QrResponse response,
  String uid,
  String? playlistId,
  AccountOperation op,
) {
  try {
    final body = response.text.trim();
    if (body.startsWith('<')) throw _libraryPageInsteadOfData;
    final rows = _libraryRows(jsonDecode(body), uid, playlistId, op);
    if (playlistId != null) return rows.map(_song).toList(growable: false);
    final ids = <String>{};
    return rows
        .map((value) {
          final row = _map(value);
          final id = _listId(row);
          if (id == null || !ids.add(id)) throw invalidAccountResponse;
          final title = _name(
            row['listName'] ?? row['listname'] ?? row['list_name'],
          );
          return AccountItem(id, title, '');
        })
        .toList(growable: false);
  } on FormatException {
    // Only fixed messages reach the caller, never the server's response.
  } on AccountException catch (error) {
    if (!identical(error, invalidAccountResponse)) rethrow;
  }
  throw AccountException(
    AccountErrorCode.invalidResponse,
    playlistId == null
        ? '酷狗未返回有效的云收藏歌单，请稍后重试或改用官网同步'
        : '酷狗未返回有效的歌单曲目，请稍后重试或改用官网同步',
  );
}

List<Object?> _libraryRows(
  Object? value,
  String uid,
  String? playlistId,
  AccountOperation op,
) {
  // The original personal centre uses {list: [...]} for type 16 and
  // a plain array for type 17. Accept a data wrapper only on explicit
  // success, checking errors in both the outer and inner objects.
  if (playlistId != null && value is List<Object?>) return value;
  var fields = _map(value);
  _checkLibraryFields(fields, uid, playlistId, op);
  if (fields.containsKey('data')) {
    if (fields.containsKey('list') || _integer(fields['status']) != 1) {
      throw invalidAccountResponse;
    }
    final data = fields['data'];
    if (data is List<Object?>) return data;
    fields = _map(data);
    _checkLibraryFields(fields, uid, playlistId, op);
    if (fields.containsKey('data')) throw invalidAccountResponse;
  }
  return _items(fields['list']);
}

void _checkLibraryFields(
  Map<String, Object?> fields,
  String uid,
  String? playlistId,
  AccountOperation op,
) {
  final hasStatus = fields.containsKey('status');
  for (final key in const [
    'error_code',
    'errno',
    'errcode',
    'errorCode',
    'code',
  ]) {
    if (hasStatus && key == 'error_code') continue;
    if (!fields.containsKey(key)) continue;
    final code = _integer(fields[key]);
    if (code != 0) {
      op.providerError = code;
      throw invalidAccountResponse;
    }
  }
  if (hasStatus) _acceptEnvelope(fields, op);
  if ((fields.containsKey('error') &&
          fields['error'] != '' &&
          _integer(fields['error']) != 0) ||
      (fields.containsKey('success') && fields['success'] != true) ||
      fields.containsKey('fail')) {
    throw invalidAccountResponse;
  }
  for (final key in const ['error_msg', 'errmsg', 'message', 'msg']) {
    if (!fields.containsKey(key)) continue;
    final message = fields[key];
    if (message is! String ||
        !const {
          '',
          'ok',
          'success',
          '成功',
        }.contains(message.trim().toLowerCase())) {
      throw invalidAccountResponse;
    }
  }
  for (final key in const ['userid', 'userId', 'user_id']) {
    if (fields.containsKey(key) && _id(fields[key]) != uid) {
      throw invalidAccountResponse;
    }
  }
  if (playlistId != null) _listId(fields, expected: playlistId);
  // totalSize is the storage space in bytes, not a list count. It may
  // be omitted and the website only uses it to draw a quota bar.
  if (fields['totalSize'] case final size?) {
    final bytes = switch (size) {
      num number => number,
      String text => num.tryParse(text),
      _ => null,
    };
    if (bytes == null || !bytes.isFinite || bytes < 0) {
      throw invalidAccountResponse;
    }
  }
}

String? _listId(Map<String, Object?> row, {String? expected}) {
  var id = expected;
  for (final key in const ['listID', 'listId', 'listid', 'list_id']) {
    if (!row.containsKey(key)) continue;
    final value = _opaqueId(row[key]);
    if (value == null || (id != null && id != value)) {
      throw invalidAccountResponse;
    }
    id = value;
  }
  return id;
}

final _audioSuffix = RegExp(
  r'\.(?:mp3|flac|ape|m4a|aac|ogg|wav|wma|kgm|kgg)$',
  caseSensitive: false,
);

AccountItem _song(Object? value) {
  final row = _map(value);
  final hash =
      row['fileHash'] ?? row['filehash'] ?? row['file_hash'] ?? row['hash'];
  if (hash is! String || !_trackHash.hasMatch(hash)) {
    throw invalidAccountResponse;
  }
  final filename = _optionalName(
    row['fileName'] ?? row['filename'] ?? row['file_name'],
  ).replaceFirst(_audioSuffix, '').trim();
  final split = filename.indexOf(' - ');
  final hasArtist = split > 0 && split + 3 < filename.length;
  final title = _optionalName(
    row['songName'] ?? row['songname'] ?? row['song_name'],
  );
  final artist = _optionalName(
    row['singerName'] ?? row['singername'] ?? row['singer_name'],
  );
  final durationMs = accountTrackDuration(row['durationMs']);
  return AccountItem(
    hash.toLowerCase(),
    title.isNotEmpty
        ? title
        : _name(hasArtist ? filename.substring(split + 3) : filename),
    artist.isNotEmpty
        ? artist
        : hasArtist
        ? filename.substring(0, split).trim()
        : '',
    coverUrl:
        cloudCoverUrl(
          AccountPlatform.kugou,
          _optionalName(row['album_img'] ?? row['cover'] ?? row['img'])
              .replaceAll('{size}', '300'),
        ) ??
        kugouArtworkLookup(hash),
    kugouAlbumId: kugouAlbumIdOf(
      row['album_id'] ??
          row['albumId'] ??
          row['albumID'] ??
          row['albumid'] ??
          row['AlbumID'],
    ),
    album: _optionalName(row['albumName'] ?? row['album_name']),
    durationMs: durationMs > 0
        ? durationMs
        : accountTrackDuration(row['fileTimeLen'] ?? row['file_time_len']),
  );
}
