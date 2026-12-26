import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../accounts.dart';
import '../cloud_library.dart';
import '../cloud_playback.dart';
import '../unified_music.dart';
import 'models.dart';
import 'recommend.dart';
import 'storage.dart';

/// A mix is a snapshot of references, never a snapshot of playback credentials.
/// Stable local hashes are resolved against the current library. Cloud IDs are
/// usable only under the account/plugin revision that saved them.
class MixRef {
  const MixRef(
    this.id,
    this.title,
    this.artist, {
    this.remote,
    this.kugouAlbumId,
    this.album = '',
    this.duration = 0,
  });
  final String id, title, artist, album;
  final int duration;
  final String? remote;
  final int? kugouAlbumId;

  factory MixRef.fromRow(String id, MusicRow row) {
    final item = row is CloudMusicRow ? row.item : null;
    // Some web sources identify music with a full page URL. Keep the
    // account-scoped digest only and resolve from a future catalog snapshot.
    final remote = item?.id;
    final stable =
        remote != null &&
        remote.isNotEmpty &&
        remote.length <= 256 &&
        !remote.contains(RegExp(r'://|[?#\x00-\x1f]'));
    return MixRef(
      id,
      row.title,
      row.artist,
      remote: stable ? remote : null,
      kugouAlbumId: item?.kugouAlbumId,
      album: item?.album ?? '',
      duration: item?.durationMs ?? 0,
    );
  }

  MusicRow? resolve(
    Map<String, MusicRow> library,
    Iterable<CloudSource> sources,
    CloudPlayback playback,
  ) {
    final known = library[id];
    if (id.startsWith('local:')) {
      return known is LocalMusicRow && senseTrackId(known.track) == id
          ? known
          : null;
    }
    // A catalog snapshot can outlive an account or a plugin revision.
    if (known is CloudMusicRow && sources.contains(known.source)) {
      final account = playback.historyAccount(known.source);
      if (account != null && senseCloudId(known, account) == id) return known;
    }
    if (remote == null) return null;
    for (final source in sources) {
      final account = playback.historyAccount(source);
      if (account == null) continue;
      final row = CloudMusicRow(
        source,
        AccountItem(
          remote!,
          title,
          artist,
          album: album,
          kugouAlbumId: kugouAlbumId,
          durationMs: duration,
        ),
      );
      if (senseCloudId(row, account) == id) return row;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'remote': remote,
    if (kugouAlbumId != null) 'kugouAlbumId': kugouAlbumId,
    'album': album,
    'duration': duration,
  };
  factory MixRef.fromJson(Map<String, dynamic> data) => MixRef(
    data['id'],
    data['title'],
    data['artist'],
    remote: data['remote'],
    kugouAlbumId: kugouAlbumIdOf(data['kugouAlbumId']),
    album: data['album'],
    duration: data['duration'],
  );
}

class SenseBook extends ChangeNotifier {
  SenseBook(Directory? root)
    : _file = root == null ? null : File('${root.path}/sense-book.json');
  final File? _file;
  Map<String, List<MixRef>> _mixes = {};
  Map<String, SenseIntent> _recipes = {};
  List<SenseIntent> _rules = [];
  Map<String, List<MixRef>> get mixes => Map.unmodifiable(_mixes);
  Map<String, SenseIntent> get recipes => Map.unmodifiable(_recipes);
  List<SenseIntent> get rules => List.unmodifiable(_rules);
  Future<void> _pending = Future.value();
  Future<void> flush() => _pending;
  bool _disposed = false;
  static const _limit = 8 * 1024 * 1024;

  Future<void> load() async {
    final file = _file;
    if (file == null) return;
    final data = await readSenseFile(file.path, limit: _limit);
    if (data == null) return;
    final mixes = (data['mixes'] as Map<String, dynamic>).map(
      (name, items) => MapEntry(
        name,
        (items as List)
            .cast<Map<String, dynamic>>()
            .map(MixRef.fromJson)
            .toList(growable: false),
      ),
    );
    final recipes = (data['recipes'] as Map<String, dynamic>).map(
      (name, item) => MapEntry(name, SenseIntent.fromJson(item)),
    );
    final rules = (data['rules'] as List)
        .cast<Map<String, dynamic>>()
        .map(SenseIntent.fromJson)
        .toList();
    _mixes = mixes;
    _recipes = recipes;
    _rules = rules;
  }

  Future<void> saveMix(String name, List<MixRef> items) =>
      _edit((mixes, recipes, rules) {
        _checkName(name, mixes);
        if (items.isEmpty || items.length > 128) {
          throw const FormatException('请先选择歌曲');
        }
        mixes[name.trim()] = List.unmodifiable(items);
      });
  Future<void> saveRecipe(String name, SenseIntent intent) =>
      _edit((mixes, recipes, rules) {
        _checkName(name, recipes);
        recipes[name.trim()] = intent.copyWith(remember: false);
      });
  void _checkName(String name, Map<String, Object> items) {
    if (name.trim().isEmpty ||
        name.length > 48 ||
        items.containsKey(name.trim())) {
      throw const FormatException('请输入不重复的名称，最多 48 字');
    }
  }

  Future<void> removeMix(String name) =>
      _edit((mixes, recipes, rules) => mixes.remove(name));
  Future<void> removeRecipe(String name) =>
      _edit((mixes, recipes, rules) => recipes.remove(name));
  Future<void> forgetRule(SenseIntent rule) =>
      _edit((mixes, recipes, rules) => rules.remove(rule));
  Future<void> remember(SenseIntent intent) => _edit((mixes, recipes, rules) {
    final rule = SenseIntent(
      scene: intent.scene,
      excludedArtist: intent.excludedArtist,
      excludeLive: intent.excludeLive,
      exceptArtist: intent.exceptArtist,
      excludedTags: intent.excludedTags,
    );
    if (!rule.excludeLive &&
        rule.excludedArtist.isEmpty &&
        rule.excludedTags.isEmpty) {
      throw const FormatException('没有可保存的排除条件');
    }
    if (!rules.any(
      (r) => jsonEncode(r.toJson()) == jsonEncode(rule.toJson()),
    )) {
      rules.add(rule);
    }
  });

  Future<void> _edit(
    void Function(
      Map<String, List<MixRef>>,
      Map<String, SenseIntent>,
      List<SenseIntent>,
    )
    modify,
  ) {
    final next = _pending.then((_) async {
      final mixes = {..._mixes}, recipes = {..._recipes}, rules = [..._rules];
      modify(mixes, recipes, rules);
      if (_file case final file?) {
        await writeSenseFile(file.path, {
          'mixes': mixes,
          'recipes': recipes,
          'rules': rules,
        }, limit: _limit);
      }
      _mixes = mixes;
      _recipes = recipes;
      _rules = rules;
      if (!_disposed) notifyListeners();
    });
    _pending = next.catchError((Object _) {});
    return next;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
