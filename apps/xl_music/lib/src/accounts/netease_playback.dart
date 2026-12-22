part of 'netease_qr.dart';

const _playerPath = '/song/enhance/player/url/v1';
const _outerMediaPath = '/song/media/outer/url';
const _maxStreamDurationDriftMs = 100;

enum _PlaybackLevel {
  standard(128000),
  higher(192000),
  exhigh(320000);

  const _PlaybackLevel(this.maxBitrate);

  // Nominal tier ceiling. AAC can report a lower encoded bitrate.
  final int maxBitrate;
}

typedef _TrackAuthorization = ({
  int duration,
  int maxBitrate,
  _PlaybackLevel level,
});

// The official Web player recognizes m<digits>.music.126.net. Full tracks
// use the time-stamped media path, with the response's MD5 as the file name.
final _signedTrackUrl = RegExp(
  r'^https?://m[0-9]+\.music\.126\.net/[0-9]{14}/[0-9a-f]{32}'
  r'/(ymusic|jdymusic|yaac|yyaac|jdyyaac)(?:/[A-Za-z0-9_-]+)+'
  r'/([0-9a-f]{32}\.(?:mp3|m4a))(?:\?[!-~]+)?$',
);

_TrackAuthorization _authorizePlayback(Map<String, dynamic> body, String id) {
  if (body case {'songs': [], 'privileges': []}) {
    throw qrStreamAddressMissing;
  }
  if (body
      case {
        'songs': [{'id': final songId, 'dt': int duration}],
        'privileges': [
          final Map<String, dynamic> privilege &&
              {'id': final privilegeId, 'st': int status, 'pl': int bitrate},
        ],
      }
      when _id(songId) == id && _id(privilegeId) == id && duration > 0) {
    if (status == -200 && bitrate == 0) throw qrStreamVersionUnavailable;
    if (status < 0 || bitrate <= 0) throw qrStreamNotAuthorized;

    var maxBitrate = bitrate;
    if (privilege['playMaxBr'] case final value?) {
      if (value is! int) throw qrStreamInvalidResponse;
      if (value <= 0) throw qrStreamNotAuthorized;
      maxBitrate = min(maxBitrate, value);
    }
    for (final field in const ['plLevel', 'playMaxBrLevel', 'maxBrLevel']) {
      final limit = switch (privilege[field]) {
        null => maxBitrate,
        'none' => throw qrStreamNotAuthorized,
        'standard' => _PlaybackLevel.standard.maxBitrate,
        'higher' => _PlaybackLevel.higher.maxBitrate,
        'exhigh' ||
        'lossless' ||
        'hires' ||
        'jyeffect' ||
        'sky' ||
        'jymaster' => _PlaybackLevel.exhigh.maxBitrate,
        _ => throw qrStreamInvalidResponse,
      };
      maxBitrate = min(maxBitrate, limit);
    }

    final level = _PlaybackLevel.values.lastWhere(
      (level) => level.maxBitrate <= maxBitrate,
      orElse: () => _PlaybackLevel.standard,
    );
    return (duration: duration, maxBitrate: maxBitrate, level: level);
  }
  throw qrStreamInvalidResponse;
}

Uri _fullTrackUri(
  Map<String, dynamic> body,
  QrResponse response,
  String id,
  _TrackAuthorization authorization, {
  required _PlaybackLevel requestedLevel,
  required bool requireMp3,
}) {
  if (body case {'data': []}) throw qrStreamAddressMissing;
  if (body['data'] case [final Map<Object?, Object?> row]
      when _id(row['id']) == id) {
    switch (row['code']) {
      case 200:
        break;
      case 401 || 403:
        throw qrStreamNotAuthorized;
      case 404:
        throw qrStreamAddressMissing;
      case int code:
        throw NeteaseQrProvider._responseError(code, response, _playerPath);
      default:
        throw qrStreamInvalidResponse;
    }
    if (row['freeTrialInfo'] != null || _isTrial(row)) {
      throw qrStreamNotAuthorized;
    }
    if (_isEncrypted(row) || row['uf'] != null) throw qrStreamUnsafeMedia;
    if (row case {'url': null || ''}) throw qrStreamAddressMissing;
    // The catalogue and the encoded AAC/MP3 can report slightly different
    // durations for the same recording. Keep the bound relative for short clips.
    final durationTolerance = min(
      _maxStreamDurationDriftMs,
      authorization.duration ~/ 100,
    );
    if (row
        case {
          'url': String url,
          'type': String type,
          'encodeType': String encoding,
          'level': String level,
          'br': int bitrate,
          'size': int size,
          'time': int time,
          'expi': int expiry,
          'freeTrialInfo': null,
        }
        when bitrate > 0 &&
            size > 0 &&
            expiry > 0 &&
            time > 0 &&
            (time - authorization.duration).abs() <= durationTolerance) {
      final returnedLevel = _PlaybackLevel.values
          .where((candidate) => candidate.name == level)
          .firstOrNull;
      if (returnedLevel == null || returnedLevel.index > requestedLevel.index) {
        throw qrStreamInvalidResponse;
      }
      final media = switch ((type.toLowerCase(), encoding.toLowerCase())) {
        ('mp3', 'mp3') => 'mp3',
        ('m4a', 'aac') when !requireMp3 => 'm4a',
        _ => throw qrStreamUnsafeMedia,
      };
      final ceiling = min(authorization.maxBitrate, returnedLevel.maxBitrate);
      // NetEase reports values such as 128003 for nominal 128 kbps MP3.
      final standardBitrate = _PlaybackLevel.standard.maxBitrate;
      final nominalMp3 =
          media == 'mp3' &&
          returnedLevel == _PlaybackLevel.standard &&
          ceiling == standardBitrate &&
          bitrate < standardBitrate + 500;
      if (bitrate > ceiling && !nominalMp3) throw qrStreamInvalidResponse;
      final md5 = row['md5'];
      if (md5 is! String) throw qrStreamUnsafeMedia;
      return _signedTrackUri(url, '$md5.$media') ?? (throw qrStreamUnsafeMedia);
    }
    throw qrStreamInvalidResponse;
  }
  throw qrStreamInvalidResponse;
}

Uri? _signedTrackUri(String url, String fileName) {
  final match = _signedTrackUrl.firstMatch(url);
  if (match == null ||
      match.end != url.length ||
      match[2] != fileName ||
      (match[1] == 'yyaac' && !fileName.endsWith('.m4a')) ||
      url.contains('#') ||
      url.contains(r'\')) {
    return null;
  }
  // The official HTTPS Web player uses the same signed URL over HTTPS,
  // keeping its original CDN hostname, path and query intact.
  final httpsUrl = url.replaceFirst(RegExp(r'^http:'), 'https:');
  final uri = Uri.tryParse(httpsUrl);
  return uri?.toString() == httpsUrl ? uri : null;
}

bool _isTrial(Map<Object?, Object?> row) {
  final trial = row['freeTrialPrivilege'];
  final timeTrial = row['freeTimeTrialPrivilege'];
  return !_inactiveTrial(trial, const ['listenType', 'cannotListenReason']) ||
      !_inactiveTrial(timeTrial, const ['type', 'remainTime']);
}

bool _inactiveTrial(Object? value, List<String> fields) =>
    value == null ||
    (value is Map &&
        [
          'resConsumable',
          'userConsumable',
          ...fields,
        ].every((field) => const [null, false, 0].contains(value[field])));

bool _isEncrypted(Map<Object?, Object?> row) => const [
  'drm',
  'drmType',
  'encrypt',
  'encrypted',
  'isEncrypted',
  'encryptType',
  'encryptKey',
].any((field) => !const [null, false, 0].contains(row[field]));
