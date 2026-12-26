import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'accounts/connection.dart';
import 'accounts/models.dart';
import 'sources.dart';

/// The result of composing enabled declarations with one host surface.
/// A contribution can only reference a command validated by the worker.
final class FeatureEntry {
  const FeatureEntry(
    this.id, {
    this.label,
    this.icon,
    this.command,
    this.platform,
  });

  final String id;
  final String? label, icon, command;
  final PluginPlatform? platform;
  bool get added => command != null;
}

typedef _Rule = ({
  String owner,
  PluginPlatform? platform,
  PluginContribution change,
});

final class FeatureSet {
  const FeatureSet._(this._slots);
  static const empty = FeatureSet._({});
  final Map<String, List<_Rule>> _slots;

  bool has(String slot) => _slots.containsKey(slot);

  // The journal always starts from host defaults. Removal takes precedence
  // over modification. A plugin cannot target another plugin's entry.
  List<FeatureEntry> compose(String slot, Iterable<String> builtins) {
    final result = [for (final key in builtins) FeatureEntry(key)];
    for (final rule in _slots[slot] ?? const <_Rule>[]) {
      final c = rule.change;
      final current = result.indexWhere((entry) => entry.id == c.id);
      final FeatureEntry value;
      if (c.op == 'add') {
        value = FeatureEntry(
          '${rule.owner}:${c.id}',
          label: c.label,
          icon: c.icon,
          command: c.command,
          platform: rule.platform,
        );
      } else {
        if (current < 0) continue;
        final previous = result.removeAt(current);
        if (c.op == 'remove') continue;
        value = FeatureEntry(
          c.id,
          label: c.label ?? previous.label,
          icon: c.icon ?? previous.icon,
        );
      }
      final position = c.position ?? (current < 0 ? result.length : current);
      result.insert(position.clamp(0, result.length), value);
    }
    return result;
  }
}

final class _Activation {
  _Activation(this.store, this.info) {
    platform = info.platform?.activate(
      info.permissions.contains('artwork.fetch')
          ? (target, limit, cancelled) async {
              if (!live) return null;
              final operation = AccountOperation();
              unawaited(cancelled.then((_) => operation.cancel()));
              return read(
                operation,
                () => store.platformArtwork(info, target, limit, operation),
              );
            }
          : null,
    );
  }

  final SourceStore store;
  final SourceInfo info;
  late final PluginPlatform? platform;
  late final recommender = info.permissions.contains('recommend.rank')
      ? RankPlugin._(this)
      : null;
  late final classifier = info.permissions.contains('ai.classify')
      ? ClassifierPlugin._(this)
      : null;
  final _calls = <AccountOperation>{};
  bool live = true;

  Future<T> read<T>(
    AccountOperation op,
    Future<T> Function() action, {
    bool awaitCleanup = false,
  }) async {
    if (!live) throw accountCancelled;
    op.check();
    _calls.add(op);
    try {
      final result = await (awaitCleanup ? action() : op.wait(action()));
      op.check();
      return result;
    } finally {
      _calls.remove(op);
    }
  }

  void dispose() {
    live = false;
    classifier?._labels.clear();
    for (final op in _calls.toList()) {
      op.cancel();
    }
    _calls.clear();
  }
}

/// Bound to a single activation. A fresh install, changed package or
/// permission revocation cannot reuse or finish a previous run.
final class ClassifierPlugin {
  ClassifierPlugin._(this._owner);
  final _Activation _owner;
  SourceInfo get info => _owner.info;
  bool get active => _owner.live;
  final _labels = <String, String?>{};
  bool contains(String key) => active && _labels.containsKey(key);
  String? cached(String key) => _labels[key];
  void remember(String key, String? label) {
    if (!active) return;
    _labels.remove(key);
    _labels[key] = label;
    if (_labels.length > 50000) _labels.remove(_labels.keys.first);
  }

  Future<Map<String, dynamic>> request(
    AccountOperation op, {
    String? mode,
    List<Map<String, String>>? tracks,
    Future<List<String?>> Function()? predict,
  }) => _owner.read(
    op,
    () => _owner.store.classification(
      info,
      op,
      mode: mode,
      tracks: tracks,
      predict: predict,
    ),
    // The AI client cancels the transport as soon as op is cancelled. Let
    // it record usage and release the connection before exposing Retry.
    awaitCleanup: predict != null,
  );
}

/// A ranker never receives stable identifiers, track metadata or account state.
final class RankPlugin {
  RankPlugin._(this._owner);
  final _Activation _owner;
  String get id => _owner.info.id;
  bool get active => _owner.live;
  Future<List<int>> rank(
    AccountOperation op,
    List<Map<String, Object>> candidates,
  ) => _owner.read(
    op,
    () => _owner.store.rankCandidates(_owner.info, op, candidates),
  );
}

/// Shared by collections, search, the player and UI. Activation never runs JS
/// or sends a network request. No plugin receives the AccountController.
final class PluginRegistry extends ChangeNotifier {
  PluginRegistry(this.store) {
    _edits = store.changes.listen(_apply);
    _snapshots = store.snapshots.listen(_reconcile);
  }

  final SourceStore store;
  final _active = SplayTreeMap<String, _Activation>();
  late final StreamSubscription<SourceChange> _edits;
  late final StreamSubscription<SourceInventory> _snapshots;
  bool _disposed = false;
  FeatureSet _features = FeatureSet.empty;

  FeatureSet get features => _features;
  Iterable<PluginPlatform> get platforms =>
      _active.values.map((entry) => entry.platform).whereType<PluginPlatform>();
  RankPlugin? recommender(String id) => _active[id]?.recommender;
  RankPlugin? get firstRecommender =>
      _active.values.map((a) => a.recommender).nonNulls.firstOrNull;
  ClassifierPlugin? classifier(String id) => _active[id]?.classifier;
  PluginPlatform? byId(String id) => _active[id]?.platform;
  PluginPlatform? byName(String name) =>
      name.startsWith('plugin.') ? byId(name.substring(7)) : null;
  bool contains(PluginPlatform platform) =>
      identical(byId(platform.id), platform);
  String? revision(PluginPlatform platform) =>
      contains(platform) ? _active[platform.id]!.info.revision : null;

  Future<void> load() async {
    try {
      // A simultaneous install/disable publishes its own event. Retry the
      // snapshot in that case so existing plugins are not skipped on startup.
      while (!_disposed) {
        final before = store.revision;
        await store.inventory();
        if (store.revision == before) break;
      }
    } on FileSystemException {
      if (!_disposed) _removeAll();
    } on FormatException {
      if (!_disposed) _removeAll();
    }
  }

  void _removeAll() {
    if (_active.isEmpty) return;
    for (final entry in _active.values) {
      entry.dispose();
    }
    _active.clear();
    _publish();
  }

  void _reconcile(SourceInventory snapshot) {
    if (_disposed) return;
    final live = {
      for (final s in snapshot.sources)
        if (s.enabled && !s.isLegacy) s.id: s,
    };
    var changed = false;
    for (final id in {..._active.keys, ...live.keys}) {
      if (_replace(id, live[id])) changed = true;
    }
    if (changed) _publish();
  }

  void _apply(SourceChange event) {
    if (!_disposed && _replace(event.id, event.active)) _publish();
  }

  bool _replace(String id, SourceInfo? next) {
    final old = _active[id];
    if (next?.isLegacy == true) next = null;
    if (old?.info.revision == next?.revision) return false;
    _active.remove(id)?.dispose();
    if (next != null) _active[id] = _Activation(store, next);
    return true;
  }

  void _publish() {
    final slots = <String, List<_Rule>>{};
    for (final entry in _active.values) {
      for (final change in entry.info.contributes) {
        (slots[change.slot] ??= []).add((
          owner: entry.info.id,
          platform: entry.platform,
          change: change,
        ));
      }
    }
    _features = slots.isEmpty ? FeatureSet.empty : FeatureSet._(slots);
    notifyListeners();
  }

  Future<AccountPage> catalog(
    PluginPlatform platform,
    PluginQuery operation, {
    int offset = 0,
    int limit = 50,
    String? query,
    String? section,
    String? playlistId,
    String? trackId,
    String? actionId,
    AccountOperation? cancellation,
  }) async {
    if (!contains(platform)) throw accountCancelled;
    final entry = _active[platform.id]!;
    final op = AccountOperation();
    final detach = cancellation?.onCancel(op.cancel);
    try {
      op.check();
      return await entry.read(
        op,
        () => store.catalog(
          entry.info,
          operation,
          query: query,
          section: section,
          playlistId: playlistId,
          actionId: actionId,
          trackId: trackId,
          offset: offset,
          limit: limit,
          cancellation: op,
        ),
      );
    } finally {
      detach?.call();
    }
  }

  Future<File> audio(
    PluginPlatform platform,
    AccountItem item,
    Future<void> cancelled,
  ) async {
    if (!contains(platform) || !platform.allows('audio.resolve')) {
      throw accountCancelled;
    }
    final entry = _active[platform.id]!;
    final op = AccountOperation();
    unawaited(cancelled.then((_) => op.cancel()));
    final qualities = entry.info.qualities;
    final quality = qualities == null || qualities.contains('standard')
        ? 'standard'
        : qualities.first;
    final result = await entry.read(
      op,
      () => store.fetchTrack(
        sources: [entry.info],
        title: item.name,
        artist: item.subtitle,
        quality: quality,
        trackId: SourceTrackId(platform.id, item.id),
        cancellation: op,
      ),
    );
    return result.file;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_edits.cancel());
    unawaited(_snapshots.cancel());
    for (final entry in _active.values) {
      entry.dispose();
    }
    _active.clear();
    super.dispose();
  }
}
