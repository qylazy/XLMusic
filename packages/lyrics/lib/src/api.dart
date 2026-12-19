/// Public metadata only. A provider never receives a local file path.
enum LyricSource { netease, qq, lrclib, soda, kugou, amll }

class LyricQuery {
  const LyricQuery({
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationMs = 0,
    this.recording,
    this.freeform = false,
  });
  final String title;
  final String artist;
  final String album;
  final int durationMs;

  /// Public catalog ID, supplied by the player for a known cloud recording.
  final ({LyricSource source, String id})? recording;

  /// An edited search phrase rather than structured recording metadata.
  final bool freeform;

  String get keyword =>
      [title.trim(), artist.trim()].where((s) => s.isNotEmpty).join(' ');
}

class LyricCandidate extends LyricQuery {
  const LyricCandidate({
    required this.source,
    required this.id,
    required super.title,
    super.artist,
    super.album,
    super.durationMs,
    this.extra = const {},
    this.recordingIds = const {},
    this.payload,
  });
  final LyricSource source;
  final String id;

  /// Provider-specific identifiers, never persisted in the local cache.
  final Map<String, String> extra;

  /// Public catalog links declared by a source, used only within this lookup.
  final Map<LyricSource, Set<String>> recordingIds;
  final LyricPayload? payload;
}

/// One sung unit (syllable, character, or word) on the recording clock.
/// Adjacent texts concatenate to the visible line, including punctuation.
final class LyricWord {
  const LyricWord({
    required this.text,
    required this.startMs,
    required this.endMs,
  });

  final String text;
  final int startMs;
  final int endMs;
}

class LyricPayload {
  const LyricPayload({
    this.text = '',
    this.translation = '',
    this.translations = const {},
    this.romanization = '',
    this.instrumental = false,
    this.wordTimings = const {},
  });

  /// Standard LRC, or plain text if no timestamps are available.
  final String text;
  final String translation;
  final Map<String, String> translations;
  final String romanization;
  final bool instrumental;

  /// Keys and values use the original absolute timestamps before LRC offset.
  final Map<int, List<LyricWord>> wordTimings;
}

abstract interface class LyricHttp {
  /// UTF-8 response. Pass a body for POST, otherwise GET.
  Future<String> request(
    Uri url, {
    String? body,
    Map<String, String> headers = const {},
  });
}

abstract interface class LyricProvider {
  LyricSource get source;
  Set<String> get hosts;
  Future<List<LyricCandidate>> search(LyricHttp http, LyricQuery query);
  Future<LyricPayload?> fetch(LyricHttp http, LyricCandidate candidate);
}

extension LyricSourceLabel on LyricSource {
  String get label => switch (this) {
    LyricSource.netease => '网易云音乐',
    LyricSource.qq => 'QQ 音乐',
    LyricSource.lrclib => 'LRCLIB',
    LyricSource.soda => '汽水音乐',
    LyricSource.kugou => '酷狗音乐',
    LyricSource.amll => 'AMLL DB',
  };
}
