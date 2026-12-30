import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'cloud_library.dart';
import 'cloud_track_reference.dart';
import 'playback.dart';
import 'sense/models.dart';
import 'unified_music.dart';

typedef OwnerOf = String? Function(CloudSource source);

String? savedRowId(MusicRow row, OwnerOf ownerOf) {
  if (row is LocalMusicRow) return senseTrackId(row.track);
  final cloud = row as CloudMusicRow;
  final owner = ownerOf(cloud.source);
  return owner == null ? null : senseCloudId(cloud, owner);
}

MusicRow? musicRowOf(LibraryTrack track) =>
    track is TransientTrack ? track.musicRow : LocalMusicRow(track);

extension VersionDetails on MusicRow {
  int get lengthMs => switch (this) {
    LocalMusicRow(:final track) => track.durationMs,
    CloudMusicRow(:final item) => item.durationMs,
  };
  String get albumName => switch (this) {
    LocalMusicRow(:final track) => track.album,
    CloudMusicRow(:final item) => item.album,
  };
}

// A path or provider ID can be reused for a different recording. Bind the
// choice to the displayed metadata too, without saving another local path.
final _stamps = Expando<String>();
String _stamp(MusicRow row) {
  final Object key = switch (row) {
    LocalMusicRow(:final track) => track,
    CloudMusicRow(:final item) => item,
  };
  return _stamps[key] ??= sha256
      .convert(
        utf8.encode(
          jsonEncode([
            row.title,
            row.artist,
            row.albumName,
            row.lengthMs,
            if (row is CloudMusicRow) row.item.kugouAlbumId,
          ]),
        ),
      )
      .toString();
}

final _id = RegExp(r'^(local|cloud):[0-9a-f]{64}$');
final _hash = RegExp(r'^[0-9a-f]{64}$');

/// Only explicit decisions enter collections.json. A self-link means
/// "keep this separately" and prevents a tentative duplicate match.
final class VersionChoice {
  const VersionChoice._(
    this.origin,
    this.fromStamp,
    this.target,
    this.toStamp,
    this._reference,
  );

  final String origin, fromStamp, target, toStamp;
  final Map<String, Object?>? _reference;
  bool get separate => origin == target;
  CloudSource? get targetSource => _reference == null
      ? null
      : readCloudTrackReference(_reference, null)?.row.source;

  /// A -> B must never silently become A -> C. Reject cycles and chains
  /// even when both links arrive in one batch or a damaged file.
  static bool direct(Map<String, VersionChoice> choices) =>
      choices.values.every(
        (link) => link.separate || choices[link.target]?.separate != false,
      );

  static Map<String, VersionChoice> parse(Object? data) {
    if (data is! Map<String, dynamic>) return const {};
    final choices = {
      for (final entry in data.entries)
        entry.key: ?read(entry.key, entry.value),
    };
    if (!direct(choices)) {
      final targets = {
        for (final link in choices.values)
          if (!link.separate) link.target,
      };
      final origins = {
        for (final link in choices.values)
          if (!link.separate) link.origin,
      };
      choices.removeWhere(
        (_, link) =>
            !link.separate &&
            (targets.contains(link.origin) || origins.contains(link.target)),
      );
    }
    return Map.unmodifiable(choices);
  }

  static VersionChoice? choose(MusicRow from, MusicRow to, OwnerOf ownerOf) {
    final origin = savedRowId(from, ownerOf);
    final target = savedRowId(to, ownerOf);
    if (origin == null || target == null) return null;
    Map<String, Object?>? reference;
    if (to is CloudMusicRow && origin != target) {
      final owner = ownerOf(to.source);
      if (owner == null) return null;
      reference = _safeReference(to, owner);
      if (reference == null) return null;
    }
    return VersionChoice._(origin, _stamp(from), target, _stamp(to), reference);
  }

  static Map<String, Object?>? _safeReference(CloudMusicRow row, String owner) {
    final ref = cloudTrackReference(row, owner, row.lengthMs);
    if (ref == null) return null;
    // No URL, session handle, artwork or plugin grant belongs in a choice.
    ref['cover'] = null;
    if (jsonEncode(ref).length > 4096 ||
        readCloudTrackReference(ref, null) == null) {
      return null;
    }
    return ref;
  }

  bool appliesTo(MusicRow row, OwnerOf ownerOf) =>
      savedRowId(row, ownerOf) == origin && _stamp(row) == fromStamp;

  MusicRow? resolve(
    OwnerOf ownerOf,
    LibraryTrack? Function(String) local,
    MusicRow? Function(String) loaded,
  ) {
    if (separate) return null;
    MusicRow? row = loaded(target);
    if (row == null) {
      if (target.startsWith('local:')) {
        final track = local(target);
        if (track == null) return null;
        row = LocalMusicRow(track);
      } else {
        final record = readCloudTrackReference(_reference, null);
        if (record == null || ownerOf(record.row.source) != record.account) {
          return null;
        }
        row = record.row;
      }
    }
    return savedRowId(row, ownerOf) == target && _stamp(row) == toStamp
        ? row
        : null;
  }

  Map<String, Object?> toJson() => {
    'from': fromStamp,
    'to': target,
    'stamp': toStamp,
    if (_reference != null) 'track': _reference,
  };

  static VersionChoice? read(String origin, Object? data) {
    if (data case {'from': String from, 'to': String target, 'stamp': String to}
        when _id.hasMatch(origin) &&
            _id.hasMatch(target) &&
            _hash.hasMatch(from) &&
            _hash.hasMatch(to)) {
      Map<String, Object?>? ref;
      if (origin != target && target.startsWith('cloud:')) {
        final record = readCloudTrackReference(data['track'], null);
        if (record == null ||
            senseCloudId(record.row, record.account) != target ||
            _stamp(record.row) != to) {
          return null;
        }
        ref = _safeReference(record.row, record.account);
        if (ref == null) return null;
      }
      return VersionChoice._(origin, from, target, to, ref);
    }
    return null;
  }
}
