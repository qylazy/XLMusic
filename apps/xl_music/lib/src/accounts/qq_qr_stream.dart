part of 'qq_qr.dart';

const _qqAudioHosts = {
  'dl.stream.qqmusic.qq.com',
  'isure.stream.qqmusic.qq.com',
  'isure6.stream.qqmusic.qq.com',
  'ws.stream.qqmusic.qq.com',
};

Future<Uri> _readQqStream(
  QqQrProvider provider,
  String raw,
  String trackId,
  AccountOperation op,
) async {
  try {
    return await _qqStreamGrant(provider, raw, trackId, op);
  } on AccountException catch (error) {
    if (identical(error, invalidAccountResponse)) throw qrStreamInvalidResponse;
    rethrow;
  }
}

Future<Uri> _qqStreamGrant(
  QqQrProvider provider,
  String raw,
  String trackId,
  AccountOperation op,
) async {
  op.check();
  final numericTrackId = _id(trackId);
  final numericId = numericTrackId == null
      ? null
      : int.tryParse(numericTrackId);
  if (!_mid.hasMatch(trackId) ||
      (numericTrackId != null && numericId == null)) {
    throw const AccountException(AccountErrorCode.invalidInput, 'QQ 音乐歌曲标识无效');
  }
  final account = _QqCredential.decode(raw);
  await _qqSelfProfile(provider, account, op);
  // Legacy library rows can carry a numeric song ID instead of a song MID.
  final details = await _musicuRequest(
    provider,
    'music.pf_song_detail_svr',
    'get_song_detail_yqq',
    numericId == null ? {'song_mid': trackId} : {'song_id': numericId},
    op,
    account: account,
  );
  final track = _object(details['track_info']);
  final songMid = track['mid'];
  if (songMid is! String ||
      !_mid.hasMatch(songMid) ||
      (numericId == null ? songMid != trackId : _id(track['id']) != trackId)) {
    throw invalidAccountResponse;
  }
  if (track['type'] case final type?) {
    final songType = _nonNegative(type);
    if (songType == null) throw invalidAccountResponse;
    if (songType != 0) {
      throw const AccountException(
        AccountErrorCode.unsupported,
        '此 QQ 音乐媒体类型暂不支持直接播放',
      );
    }
  }
  final file = _object(track['file']);
  final primaryMid = file['media_mid'];
  final mediaMid = primaryMid == ''
      ? file['strMediaMid']
      : primaryMid ?? file['strMediaMid'];
  if (mediaMid == null || mediaMid == '') throw qrStreamAddressMissing;
  if (mediaMid is! String || !_mid.hasMatch(mediaMid)) {
    throw invalidAccountResponse;
  }
  if (_nonNegative(file['size_128mp3']) == 0) throw qrStreamAddressMissing;
  final filename = 'M500$mediaMid.mp3';
  final legacyFilename = 'M500$mediaMid$mediaMid.mp3';
  final guid = '${1000000000 + Random.secure().nextInt(1 << 32)}';
  account.checkExpiry();
  final body = await _sendMusicu(
    provider,
    {
      'req': {
        'module': 'CDN.SrfCdnDispatchServer',
        'method': 'GetCdnDispatch',
        'param': {'guid': guid, 'calltype': 0, 'userip': ''},
      },
      'req_0': {
        'module': 'vkey.GetVkeyServer',
        'method': 'CgiGetVkey',
        'param': {
          'guid': guid,
          'songmid': [songMid],
          'songtype': [0],
          'uin': account.id,
          'loginflag': 1,
          'platform': '20',
          'filename': [filename],
        },
      },
    },
    op,
    account: account,
    includeAuthToken: true,
    isStream: true,
  );
  final grant = _musicuData(body, 'req_0', isStream: true);
  final rows = _rows(grant['midurlinfo'] ?? const []);
  if (rows.isEmpty) throw qrStreamAddressMissing;
  final item = rows.singleOrNull ?? (throw invalidAccountResponse);
  if (item['songmid'] != songMid) throw invalidAccountResponse;
  final grantCode = _nonNegative(grant['retcode'] ?? 0);
  final result = _nonNegative(item['result']);
  final subcode = _nonNegative(item['subcode'] ?? 0);
  if (grantCode == null || result == null || subcode == null) {
    throw invalidAccountResponse;
  }
  final purl = item['purl'];
  final needsPayment = _qqFlag(item['pneed']);
  final needsPurchase = _qqFlag(item['pneedbuy']);
  if (needsPurchase == true ||
      (purl is String && purl.isNotEmpty && purl == item['opi30surl']) ||
      [
        'is_try',
        'isTry',
        'preview',
      ].any((field) => _qqFlag(item[field]) == true)) {
    throw qrStreamNotAuthorized;
  }
  if (_qqFlag(item['drm']) == true ||
      [
        'encrypt_key',
        'ekey',
      ].any((field) => item[field] != null && item[field] != '')) {
    throw qrStreamUnsafeMedia;
  }
  if (grantCode != 0 ||
      result != 0 ||
      purl == null ||
      purl == '' ||
      (needsPayment == true && needsPurchase == null)) {
    throw qrStreamAddressMissing;
  }
  final issuedFile = item['filename'];
  if (issuedFile is! String ||
      (issuedFile != filename && issuedFile != legacyFilename) ||
      purl is! String) {
    throw invalidAccountResponse;
  }
  // With a doubled filename the service can echo the request in filename
  // while granting the canonical single-MID path with subcode 1.
  final String grantedFile;
  if (subcode == 0) {
    grantedFile = issuedFile;
  } else if (subcode == 1 && issuedFile == legacyFilename) {
    grantedFile = filename;
  } else {
    throw qrStreamAddressMissing;
  }
  final url = _qqAudioUrl(
    purl,
    grant['sip'],
    _qqDispatchSip(body),
    grantedFile,
  );
  final query = url.queryParameters;
  final key = query['vkey'];
  final issuedKey = item['vkey'];
  final uin = query['uin'];
  if (key == null ||
      ((issuedKey != null || subcode == 1) && issuedKey != key) ||
      (query['guid'] != null && query['guid'] != guid) ||
      (uin != null && uin.isNotEmpty && uin != '0' && uin != account.id)) {
    throw invalidAccountResponse;
  }
  return url;
}

final _qqAudioUrlPattern = RegExp(
  r'^(?:https://([a-z0-9.]+)(?::443)?/|/?)([A-Za-z0-9.]+)\?([^#]+)$',
);
final _qqAudioRootPattern = RegExp(r'^https://([a-z0-9.]+)(?::443)?/?$');
final _qqDispatchHttpRoot = RegExp(r'^http://([a-z0-9.]+)/?$');
final _qqAudioQueryField = RegExp(r'^([a-z]+)=[A-Za-z0-9_-]+$');
final _qqAudioSourceField = RegExp(r'^src=M500[A-Za-z0-9]{14}\.mp3$');

Uri _qqAudioUrl(String purl, Object? sip, Object? dispatch, String filename) {
  // Validate raw path and query before URI normalization. This also excludes
  // preview filenames, encrypted files, nested paths and URL redirection.
  if (purl.length > 4096 || _unsafeUrl.hasMatch(purl)) {
    throw invalidAccountResponse;
  }
  final parts = _qqAudioUrlPattern.firstMatch(purl);
  if (parts == null || parts[2] != filename) {
    throw invalidAccountResponse;
  }
  final host =
      parts[1] ??
      _qqAudioHost(sip) ??
      _qqAudioHost(dispatch, fromDispatch: true);
  if (host == null &&
      (sip == null || sip is List && sip.isEmpty) &&
      (dispatch == null || dispatch is List && dispatch.isEmpty)) {
    throw qrStreamAddressMissing;
  }
  if (!_qqAudioHosts.contains(host)) throw invalidAccountResponse;
  final query = parts[3]!;
  final fields = <String>{};
  for (final field in query.split('&')) {
    // Some grants name an origin MP3 separately from the authorized URL path.
    final name = switch (field) {
      'uin=' => 'uin',
      _ when field.startsWith('src=') =>
        _qqAudioSourceField.hasMatch(field) ? 'src' : null,
      _ => _qqAudioQueryField.firstMatch(field)?[1],
    };
    if (name == null ||
        !const {
          'vkey',
          'guid',
          'uin',
          'fromtag',
          'sdtfrom',
          'platform',
          'src',
        }.contains(name) ||
        !fields.add(name)) {
      throw invalidAccountResponse;
    }
  }
  return Uri.parse('https://$host/${parts[2]}?$query');
}

Object? _qqDispatchSip(Map<String, Object?> envelope) {
  final dispatch = envelope['req'];
  if (dispatch is! Map<String, Object?> ||
      _nonNegative(dispatch['code']) != 0) {
    return null;
  }
  final data = dispatch['data'];
  if (data is! Map<String, Object?> ||
      _nonNegative(data['retcode'] ?? 0) != 0) {
    return null;
  }
  return data['sip'];
}

String? _qqAudioHost(Object? sip, {bool fromDispatch = false}) {
  if (sip is! List<Object?>) return null;
  for (final value in sip.whereType<String>()) {
    if (_unsafeUrl.hasMatch(value)) continue;
    // The official dispatch can advertise HTTP roots. Only reuse the host
    // of an allowlisted root, and always request HTTPS.
    final host =
        _qqAudioRootPattern.firstMatch(value)?[1] ??
        (fromDispatch ? (_qqDispatchHttpRoot.firstMatch(value)?[1]) : null);
    if (_qqAudioHosts.contains(host)) return host;
  }
  return null;
}
