import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'accounts.dart';
import 'cloud_library.dart';

sealed class MusicRow {
  const MusicRow();

  String get key;
  String get title;
  String get artist;
}

final class LocalMusicRow extends MusicRow {
  const LocalMusicRow(this.track);

  final LibraryTrack track;
  @override
  String get key => track.path;
  @override
  String get title => track.title;
  @override
  String get artist => track.artist;
}

final class CloudMusicRow extends MusicRow {
  const CloudMusicRow(this.source, this.item);

  final CloudSource source;
  final AccountItem item;
  @override
  String get key => 'cloud:${source.platform.name}:${source.web}:${item.id}';
  @override
  String get title => item.name;
  @override
  String get artist => item.subtitle;
}
