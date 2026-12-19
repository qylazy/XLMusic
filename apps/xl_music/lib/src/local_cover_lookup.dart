import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts.dart';
import 'cloud_cover.dart';
import 'collection_store.dart';

class LocalCoverScope extends InheritedNotifier<LocalCoverLookup> {
  const LocalCoverScope({
    required LocalCoverLookup lookup,
    required super.child,
    super.key,
  }) : super(notifier: lookup);

  static LocalCoverLookup? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LocalCoverScope>()?.notifier;
}

/// Resolves visible tracks through the existing catalog search. The resolver
/// only sends title and artist. File paths and audio stay on the device.
class LocalCoverLookup extends ChangeNotifier {
  LocalCoverLookup(this._accounts, this._collections) {
    _accounts.addListener(_refresh);
    _collections.addListener(_refresh);
    _refresh();
  }

  final AccountController _accounts;
  final CollectionStore _collections;
  List<({AccountPlatform platform, bool web, int revision})> _sources = [];
  AccountOperation _operation = AccountOperation();
  final _pending = <(LibraryTrack, bool), Completer<Uint8List?>>{};
  LibraryTrack? _playing;
  bool _reading = false;
  final _cache = <(LibraryTrack, bool), Future<Uint8List?>>{};
  final _matchedCovers = <LibraryTrack, (AccountPlatform, Uri)>{};

  void _refresh() {
    final next = [
      if (_collections.lookupLocalCovers)
        for (final account in _accounts.states)
          if (account.installed &&
              account.enabled &&
              _accounts.supportsTrackSearch(
                account.platform,
                web: !account.authorized,
              ))
            (
              platform: account.platform,
              web: !account.authorized,
              revision: _accounts.streamSessionRevision(
                account.platform,
                web: !account.authorized,
              ),
            ),
    ];
    if (listEquals(_sources, next)) return;
    _sources = next;
    _operation.cancel();
    _operation = AccountOperation();
    _clearQueue();
    notifyListeners();
  }

  Future<Uint8List?>? find(
    LibraryTrack track, {
    bool playing = false,
    bool highResolution = false,
  }) {
    if (_sources.isEmpty ||
        track.title.trim().isEmpty ||
        track.artist.trim().isEmpty ||
        (track.album.trim().isEmpty && track.durationMs <= 0)) {
      return null;
    }
    final query = '${track.title.trim()} ${track.artist.trim()}';
    if (query.length > 120) return null;
    if (playing) _playing = track;
    final key = (track, highResolution);
    if (_cache.remove(key) case final cached?) {
      _cache[key] = cached;
      return cached;
    }
    if (_pending.length >= 20 && !playing) return null;
    final result = Completer<Uint8List?>();
    _pending[key] = result;
    _cache[key] = result.future;
    if (_cache.length > 80) _cache.remove(_cache.keys.first);
    unawaited(_readNext());
    return result.future;
  }

  Future<void> _readNext() async {
    if (_reading || _pending.isEmpty) return;
    _reading = true;
    try {
      while (_pending.isNotEmpty) {
        final active = _playing;
        final key = active == null
            ? _pending.keys.first
            : [
                    (active, true),
                    (active, false),
                  ].where(_pending.containsKey).firstOrNull ??
                  _pending.keys.first;
        final result = _pending.remove(key)!;
        result.complete(await _resolve(key, _operation, _sources));
      }
    } finally {
      _reading = false;
    }
  }

  Future<Uint8List?> _resolve(
    (LibraryTrack, bool) key,
    AccountOperation operation,
    List<({AccountPlatform platform, bool web, int revision})> sources,
  ) async {
    final (track, highResolution) = key;
    Future<Uint8List?> fetch(AccountPlatform platform, Uri url) async {
      if (highResolution) {
        final bytes = await loadCloudCover(
          platform,
          url,
          operation,
          highResolution: true,
        );
        if (bytes != null) return bytes;
        operation.check();
      }
      return loadCloudCover(platform, url, operation);
    }

    try {
      if (_matchedCovers[track] case (final platform, final url)) {
        return await fetch(platform, url);
      }
      for (final source in sources) {
        operation.check();
        try {
          final page = await _accounts.searchTracks(
            source.platform,
            '${track.title.trim()} ${track.artist.trim()}',
            web: source.web,
            search: operation,
          );
          operation.check();
          final cover = _selectCover(track, page.items);
          if (cover == null) continue;
          final bytes = await fetch(source.platform, cover);
          operation.check();
          if (bytes != null) {
            _matchedCovers[track] = (source.platform, cover);
            if (_matchedCovers.length > 80) {
              _matchedCovers.remove(_matchedCovers.keys.first);
            }
            return bytes;
          }
        } on AccountException catch (error) {
          operation.check();
          if (error.code == AccountErrorCode.busy) _cache.remove(key);
        }
      }
    } catch (_) {
      // An account change or a missing cover leaves the local placeholder.
    }
    return null;
  }

  void clearCache() {
    _operation.cancel();
    _operation = AccountOperation();
    _clearQueue();
  }

  void _clearQueue() {
    for (final result in _pending.values) {
      result.complete(null);
    }
    _pending.clear();
    _cache.clear();
    _matchedCovers.clear();
  }

  @override
  void dispose() {
    _accounts.removeListener(_refresh);
    _collections.removeListener(_refresh);
    _operation.cancel();
    _clearQueue();
    super.dispose();
  }
}

@visibleForTesting
bool matchesLocalCover(LibraryTrack track, AccountItem item) {
  if (_normalize(track.title) != _normalize(item.name) ||
      !_artistsMatch(track.artist, item.subtitle)) {
    return false;
  }
  final hasDurations = track.durationMs > 0 && item.durationMs > 0;
  if (hasDurations && (track.durationMs - item.durationMs).abs() > 2500) {
    return false;
  }
  if (track.album.trim().isNotEmpty && item.album.trim().isNotEmpty) {
    return _normalize(track.album) == _normalize(item.album);
  }
  return hasDurations;
}

String _normalize(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

bool _artistsMatch(String left, String right) {
  if (_normalize(left) == _normalize(right)) return true;
  final separator = RegExp(r'[、，,;；]|\s+[&/+]\s+');
  Set<String> artists(String text) => text
      .split(separator)
      .map(_normalize)
      .where((name) => name.isNotEmpty)
      .toSet();
  final names = artists(left);
  return names.isNotEmpty && setEquals(names, artists(right));
}

Uri? _selectCover(LibraryTrack track, Iterable<AccountItem> items) {
  final candidates = [
    for (final item in items)
      if (item.coverUrl != null && matchesLocalCover(track, item)) item,
  ];
  final covers = candidates.map((item) => item.coverUrl!).toSet();
  if (covers.length <= 1) return covers.firstOrNull;
  if (track.album.trim().isNotEmpty && track.durationMs > 0) {
    final exact = {
      for (final item in candidates)
        if (_normalize(track.album) == _normalize(item.album) &&
            item.durationMs > 0 &&
            (track.durationMs - item.durationMs).abs() <= 500)
          item.coverUrl!,
    };
    if (exact.length == 1) return exact.single;
  }
  return null;
}
