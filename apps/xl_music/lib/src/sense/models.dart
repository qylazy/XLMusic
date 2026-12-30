import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../playback.dart';
import '../unified_music.dart';

String _key(String source) => sha256.convert(utf8.encode(source)).toString();

// The library uses immutable track objects. Drop their digests with them.
final _identifiers = Expando<String>();

String? senseTrackId(LibraryTrack track) {
  if (track is TransientTrack) {
    final row = track.musicRow;
    final account = track.historyAccount;
    if (row == null || account == null) return null;
    return senseCloudId(row, account);
  }
  if (track.path.isEmpty) return null;
  return _identifiers[track] ??= 'local:${_key(track.path)}';
}

// The same immutable catalog item can be listed in several sections. Identity
// is still scoped by account, platform and API vs website on every lookup.
final _cloudIdentifiers = Expando<(String, String, bool, String)>();

String senseCloudId(CloudMusicRow row, String account) {
  final cached = _cloudIdentifiers[row.item];
  final source = row.source;
  if (cached != null &&
      cached.$1 == account &&
      cached.$2 == source.platform.name &&
      cached.$3 == source.web) {
    return cached.$4;
  }
  final id = 'cloud:${_key(jsonEncode([account, row.key]))}';
  _cloudIdentifiers[row.item] = (account, source.platform.name, source.web, id);
  return id;
}

class SenseEvent {
  const SenseEvent({
    required this.id,
    required this.time,
    required this.scene,
    required this.weight,
    required this.session,
    required this.reason,
    this.heardMs = 0,
    this.recommended = false,
    this.automatic = false,
    this.unknownOrigin = false,
  });
  final String id, scene, session, reason;
  final int heardMs;
  final bool recommended;

  /// Non-selected queue entries (including restored queues) are weaker
  /// signals than a track the listener deliberately started.
  final bool automatic;
  // Old records may carry a listening duration without a queue origin.
  final bool unknownOrigin;
  bool get isPlay => reason == 'listen' || reason == 'completed';
  bool get isSave => reason == 'favorite' || reason == 'playlist';
  bool get direct =>
      isSave || (isPlay && !unknownOrigin && !recommended && !automatic);
  double get preferenceWeight {
    if (!isPlay) return weight;
    if (recommended) return 0;
    return automatic || unknownOrigin ? weight * .5 : weight;
  }

  final DateTime time;
  final double weight;
}

class SenseSong {
  const SenseSong({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.durationMs = 0,
    this.tags = const [],
    this.favorite = false,
    this.recent = false,
    this.discovery = false,
    this.inPlaylist = false,
    this.trackOnly = false,
  });
  final String id, title, artist, album;
  final int durationMs;
  final List<String> tags;
  final bool favorite, recent, discovery, inPlaylist;

  /// This track has a specific correction. Do not generalize its evidence.
  final bool trackOnly;
}

/// A bounded, local preference. A negative preference demotes, never bans.
class TasteNote {
  const TasteNote(
    this.value, {
    this.tag = false,
    this.scene = '',
    this.less = false,
    this.locked = false,
    this.recording = '',
    this.until,
    this.kind = '',
  });
  final String value, scene;
  final bool tag, less, locked;
  final String recording, kind;
  final DateTime? until;
  bool get expired => until != null && !until!.isAfter(DateTime.now());
  String get id => recording.isNotEmpty
      ? recording
      : _key(jsonEncode([tag, scene, value.trim().toLowerCase()]));
  TasteNote pin(bool pin) =>
      TasteNote(value, tag: tag, scene: scene, less: less, locked: pin);
}

String recordingKey(SenseSong song) {
  String clean(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return _key(
    jsonEncode([
      clean(song.artist),
      clean(song.title),
      if (song.durationMs > 0) (song.durationMs / 1000).round() else song.id,
    ]),
  );
}
