import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../app_language.dart';
import '../collection_store.dart';
import '../design.dart';
import '../diagnostic_log.dart';
import '../local_audio.dart';
import '../local_mix.dart';
import '../local_taste.dart';
import '../sense/recommend.dart' show SenseMode, parseSenseIntent, senseWork;
import '../sense/storage.dart';
import '../track_art.dart';
import 'neon.dart';

/// Opens the mobile bottom sheet for finding acoustically or stylistically
/// similar local tracks using [LocalAudioIndex].
Future<void> showMobileLocalAudioSheet(
  BuildContext context,
  CollectionStore store, {
  LibraryTrack? seed,
}) {
  if (store.audio == null) {
    showNeonToast(
      context,
      tr(
        context,
        '本机音频特征索引当前不可用',
        'On-device sound matching is unavailable right now',
      ),
      tone: NeonNoticeTone.warning,
    );
    return Future<void>.value();
  }
  return showNeonSheet<void>(
    context,
    maxHeightFraction: 0.94,
    builder: (_) => _MobileLocalAudioSheet(store: store, initialSeed: seed),
  );
}

/// Opens the mobile bottom sheet for on-device smart mixes ("从曲库选歌") and
/// "continue from current track" ("接着当前歌曲播").
Future<void> showMobileLocalMixSheet(
  BuildContext context,
  CollectionStore store, {
  bool segue = false,
}) {
  if (store.audio == null) {
    showNeonToast(
      context,
      tr(
        context,
        '本机智能选歌当前不可用',
        'On-device local mixes are unavailable right now',
      ),
      tone: NeonNoticeTone.warning,
    );
    return Future<void>.value();
  }
  return showNeonSheet<void>(
    context,
    maxHeightFraction: 0.94,
    builder: (_) => _MobileLocalMixSheet(
      store: store,
      initialMode: segue ? LocalList.segue : LocalList.request,
    ),
  );
}

/// Truthful local audio analysis progress card built on [NeonProgressMeter].
class NeonLocalAnalysisCard extends StatelessWidget {
  const NeonLocalAnalysisCard({required this.index, super.key});

  final LocalAudioIndex index;

  @override
  Widget build(BuildContext context) {
    final total = index.tracks.length;
    if (total == 0 ||
        (!index.busy && !index.paused && !index.error && index.failed == 0)) {
      return const SizedBox.shrink();
    }
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final String status = index.error
        ? tr(context, '暂时无法分析本机歌曲', 'Sound analysis unavailable')
        : index.paused
        ? tr(context, '声音分析已暂停', 'Sound analysis paused')
        : index.busy
        ? tr(context, '正在本机分析声音特征', 'Analyzing audio on device')
        : tr(
            context,
            '${index.failed} 首无法读取声音特征',
            '${index.failed} tracks unreadable for audio matching',
          );
    final tone = index.error
        ? NeonStatusTone.danger
        : index.paused || index.failed > 0 && !index.busy
        ? NeonStatusTone.warning
        : NeonStatusTone.accent;
    final fraction = total > 0 ? index.processed / total : 0.0;
    final valueLabel = (index.busy || index.paused) && !index.error
        ? '${index.processed} / $total'
        : index.failed > 0
        ? '${index.ready} / $total'
        : '';

    return Container(
      margin: EdgeInsets.fromLTRB(pad, 6, pad, 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(color: t.hairline, width: 0.8),
      ),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: NeonProgressMeter(
              label: status,
              valueLabel: valueLabel,
              fraction: index.error ? 1.0 : fraction,
              tone: tone,
            ),
          ),
          if (index.busy || index.paused)
            NeonPillButton(
              label: index.paused
                  ? tr(context, '继续', 'Resume')
                  : tr(context, '暂停', 'Pause'),
              tone: NeonButtonTone.tonal,
              compact: true,
              onPressed: index.toggle,
            )
          else
            NeonPillButton(
              label: tr(context, '重试', 'Retry'),
              tone: NeonButtonTone.secondary,
              compact: true,
              onPressed: index.retry,
            ),
        ],
      ),
    );
  }
}

class _MobileLocalAudioSheet extends StatefulWidget {
  const _MobileLocalAudioSheet({required this.store, this.initialSeed});

  final CollectionStore store;
  final LibraryTrack? initialSeed;

  @override
  State<_MobileLocalAudioSheet> createState() => _MobileLocalAudioSheetState();
}

class _MobileLocalAudioSheetState extends State<_MobileLocalAudioSheet> {
  final TextEditingController _search = TextEditingController();
  LibraryTrack? _seed;
  LocalTaste? _taste;
  Record? _relatedKey;
  List<RelatedTrack> _related = const [];
  String _query = '';

  LocalAudioIndex get _index => widget.store.audio!;
  late final Listenable? _tasteChanges = _index.tasteChanges;

  @override
  void initState() {
    super.initState();
    _tasteChanges?.addListener(_invalidateTaste);
    final initial = widget.initialSeed ?? widget.store.deck.current;
    _seed = _index.tracks.where((t) => t.path == initial?.path).firstOrNull;
    if (_seed != null) _index.prioritize(_seed!.path);
  }

  @override
  void dispose() {
    _tasteChanges?.removeListener(_invalidateTaste);
    _search.dispose();
    super.dispose();
  }

  void _invalidateTaste() {
    if (mounted) setState(() => _taste = null);
  }

  List<RelatedTrack> _relatedTo(LibraryTrack song) {
    final key = (song, _index.generation, _taste);
    if (_relatedKey != key) {
      _related = relatedByCredit(song, _index.tracks, taste: _taste);
      _relatedKey = key;
    }
    return _related;
  }

  String _reason(AudioMatch match) {
    final sound = match.bpm != null
        ? tr(context, '节奏接近', 'Similar tempo')
        : match.dynamics
        ? tr(context, '强弱变化接近', 'Similar dynamics')
        : tr(context, '音色接近', 'Similar tone');
    return [
      sound,
      if (match.bias case final bias? when bias.zh.isNotEmpty)
        tr(context, bias.zh, bias.en),
    ].join(' · ');
  }

  Future<void> _play(List<LibraryTrack> items, [int? start]) async {
    try {
      await widget.store.deck.openRecommendations(
        items,
        start ?? 0,
        pickedTrack: start != null,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.actionFailed,
        error: error,
        stack: stack,
      );
      if (mounted) {
        showNeonToast(
          context,
          tr(context, '播放失败，请重试', 'Playback failed. Try again.'),
          tone: NeonNoticeTone.danger,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;

    return ListenableBuilder(
      listenable: Listenable.merge([_index, widget.store, widget.store.deck]),
      builder: (context, _) {
        final song = _seed == null
            ? null
            : _index.tracks.where((s) => s.path == _seed!.path).firstOrNull;
        if (song != null) _taste ??= _index.readTaste?.call();
        final selection = song == null ? null : _index.matches(song, _taste);
        final acoustic = selection?.songs ?? const <AudioMatch>[];
        final related = song != null && acoustic.isEmpty
            ? _relatedTo(song)
            : const <RelatedTrack>[];
        final items = song == null
            ? (_query.isEmpty
                  ? _index.tracks
                  : _index.tracks
                        .where(
                          (s) => '${s.title} ${s.artist} ${s.album}'
                              .toLowerCase()
                              .contains(_query),
                        )
                        .toList())
            : [
                for (final m in acoustic) m.track,
                for (final m in related) m.track,
              ];

        final summary = song == null
            ? ''
            : related.isNotEmpty
            ? (_index.skipped(song.path) || _index.error
                  ? tr(context, '暂以歌手和风格匹配', 'Matched by artist or style')
                  : _index.vector(song) == null || _index.incomplete
                  ? tr(
                      context,
                      '声音分析中，暂按歌手和风格匹配',
                      'Analyzing sound · matched by artist or style',
                    )
                  : tr(context, '暂按歌手和风格匹配', 'Matched by artist or style'))
            : '';

        final waiting =
            song != null &&
            !_index.error &&
            !_index.skipped(song.path) &&
            (_index.busy || _index.paused);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: tr(context, '找相似的歌', 'Find similar'),
              subtitle: song == null
                  ? tr(
                      context,
                      '${_index.tracks.length} 首',
                      englishCount(_index.tracks.length, 'track'),
                    )
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  if (song != null && items.isNotEmpty)
                    NeonPillButton(
                      label: tr(context, '播放全部', 'Play all'),
                      icon: Icons.play_arrow_rounded,
                      compact: true,
                      onPressed: () => unawaited(_play(items)),
                    ),
                  NeonIconPill(
                    icon: Icons.close_rounded,
                    tooltip: tr(context, '关闭', 'Close'),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 12, pad, 6),
              child: song == null
                  ? NeonSearchField(
                      controller: _search,
                      hintText: tr(
                        context,
                        '搜索参考歌曲或歌手',
                        'Search reference song or artist',
                      ),
                      onChanged: (value) =>
                          setState(() => _query = value.trim().toLowerCase()),
                      onClear: () => setState(() => _query = ''),
                    )
                  : Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: t.surface,
                        borderRadius: NeonRadius.card,
                        border: Border.all(color: t.hairline, width: 0.8),
                      ),
                      child: Row(
                        spacing: 12,
                        children: [
                          NeonArtwork(
                            image: TrackArt(
                              track: song,
                              size: 46,
                              showBadge: false,
                            ),
                            seed: song.path.hashCode,
                            size: 46,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: NeonTypography.bodyLarge(t),
                                ),
                                if (song.artist.trim().isNotEmpty)
                                  Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: NeonTypography.bodySmall(t),
                                  ),
                              ],
                            ),
                          ),
                          NeonPillButton(
                            label: tr(context, '换一首', 'Change'),
                            tone: NeonButtonTone.secondary,
                            compact: true,
                            onPressed: () {
                              _search.clear();
                              setState(() {
                                _seed = null;
                                _query = '';
                              });
                            },
                          ),
                        ],
                      ),
                    ),
            ),
            if (summary.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 2, pad, 6),
                child: Text(
                  summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.bodySmall(t),
                ),
              ),
            Expanded(
              child: items.isEmpty
                  ? NeonEmptyState(
                      icon: Icons.graphic_eq_rounded,
                      title: song == null
                          ? _index.tracks.isEmpty
                                ? tr(
                                    context,
                                    '本机曲库还没有歌曲',
                                    'Your local library is empty',
                                  )
                                : tr(context, '没有匹配的歌曲', 'No matching songs')
                          : _index.skipped(song.path)
                          ? tr(
                              context,
                              '暂时无法读取这首歌的声音',
                              'Could not read audio for this song',
                            )
                          : _index.error
                          ? tr(
                              context,
                              '声音分析暂时不可用',
                              'Could not analyze your library',
                            )
                          : waiting
                          ? _index.paused
                                ? tr(
                                    context,
                                    '继续分析以按声音匹配',
                                    'Resume analysis to compare sound',
                                  )
                                : tr(
                                    context,
                                    '正在比较本机曲库里的歌曲…',
                                    'Comparing local tracks…',
                                  )
                          : tr(
                              context,
                              '曲库里暂时没有合适的相似歌曲',
                              'No close matches found in your library',
                            ),
                      description:
                          song != null && (selection?.excluded ?? 0) > 0
                          ? tr(
                              context,
                              '已按你的偏好排除 ${selection!.excluded} 首。',
                              '${selection.excluded} excluded by your preferences.',
                            )
                          : song != null && !waiting
                          ? tr(
                              context,
                              '可以换一首参考歌曲再试。',
                              'Try picking a different reference song.',
                            )
                          : tr(
                              context,
                              '试试搜索歌名或歌手关键词。',
                              'Try searching by title or artist.',
                            ),
                    )
                  : ListView.builder(
                      key: ValueKey('mobile-similar-${song?.path ?? 'pick'}'),
                      padding: EdgeInsets.fromLTRB(pad, 2, pad, 12),
                      itemCount: items.length,
                      itemBuilder: (context, i) {
                        final track = items[i];
                        final isPicker = song == null;
                        final reason = acoustic.isNotEmpty
                            ? _reason(acoustic[i])
                            : related.isEmpty
                            ? ''
                            : related[i].sameArtist
                            ? tr(context, '同一位歌手', 'Same artist')
                            : tr(
                                context,
                                '同风格 · ${related[i].tag}',
                                'Shared style · ${related[i].tag}',
                              );
                        final isCurrent =
                            widget.store.deck.current?.path == track.path;
                        final artist = track.artist.trim().isEmpty
                            ? tr(context, '未知艺术家', 'Unknown artist')
                            : track.artist.trim();
                        return NeonTrackTile(
                          key: ValueKey('sim_${track.path}'),
                          title: track.title,
                          subtitle: artist,
                          artwork: TrackArt(
                            track: track,
                            size: 48,
                            showBadge: false,
                          ),
                          artworkSeed: track.path.hashCode,
                          durationText: track.durationMs > 0
                              ? clockText(
                                  Duration(milliseconds: track.durationMs),
                                )
                              : null,
                          reasonChip: reason.isEmpty
                              ? null
                              : NeonStatusPill(
                                  label: reason,
                                  tone: NeonStatusTone.accent,
                                  compact: true,
                                ),
                          isCurrent: !isPicker && isCurrent,
                          isPlaying:
                              !isPicker &&
                              isCurrent &&
                              widget.store.deck.playing,
                          position: widget.store.deck.position,
                          isFavorite:
                              !isPicker && widget.store.isFavorite(track),
                          onToggleFavorite: isPicker
                              ? null
                              : () => unawaited(
                                  widget.store.toggleFavorite(track),
                                ),
                          trailing: isPicker
                              ? Icon(
                                  Icons.chevron_right_rounded,
                                  color: t.subtle,
                                  size: 20,
                                )
                              : null,
                          onTap: () {
                            if (isPicker) {
                              setState(() {
                                _seed = track;
                                _index.prioritize(track.path);
                              });
                            } else {
                              unawaited(_play(items, i));
                            }
                          },
                        );
                      },
                    ),
            ),
            NeonLocalAnalysisCard(index: _index),
          ],
        );
      },
    );
  }
}

class _MobileLocalMixSheet extends StatefulWidget {
  const _MobileLocalMixSheet({
    required this.store,
    this.initialMode = LocalList.request,
  });

  final CollectionStore store;
  final LocalList initialMode;

  @override
  State<_MobileLocalMixSheet> createState() => _MobileLocalMixSheetState();
}

class _MobileLocalMixSheetState extends State<_MobileLocalMixSheet> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  late LocalList _mode = widget.initialMode;
  LocalFlow _flow = LocalFlow.steady;
  String _request = '';
  int _variation = 0;
  Set<String> _previousWorks = const {};
  List<String> _saved = const [];
  bool _loaded = false;
  bool _writing = false;
  LocalTaste? _taste;
  Record? _mixKey;
  List<LocalPick> _cache = const [];

  LocalAudioIndex get _index => widget.store.audio!;
  late final Listenable? _tasteChanges = _index.tasteChanges;
  String get _rulesPath => '${_index.root.path}/local_mix_rules.json';
  String get _favoritesKeyword => tr(context, '我的收藏', 'Favorites');

  bool get _isSegue => _mode == LocalList.segue;
  bool get _isCustom => _mode == LocalList.request && _request.isNotEmpty;
  bool get _isForYou => _mode == LocalList.request && _request.isEmpty;

  @override
  void initState() {
    super.initState();
    _tasteChanges?.addListener(_invalidateTaste);
    unawaited(_loadSavedRules());
  }

  @override
  void dispose() {
    _tasteChanges?.removeListener(_invalidateTaste);
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  void _invalidateTaste() {
    if (mounted) setState(() => _taste = null);
  }

  Future<void> _loadSavedRules() async {
    try {
      final data = await readSenseFile(_rulesPath);
      if (mounted) {
        setState(() {
          _saved =
              (data?['requests'] as List?)?.whereType<String>().toList() ?? [];
          _loaded = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _toggleSavedRule(String text) async {
    if (_writing || !_loaded) return;
    setState(() => _writing = true);
    final existed = _saved.contains(text);
    final next = [if (!existed) text, ..._saved.where((item) => item != text)];
    try {
      await writeSenseFile(_rulesPath, {'requests': next});
      if (mounted) {
        setState(() => _saved = next);
        showNeonToast(
          context,
          existed
              ? tr(context, '已移除保存的筛选条件', 'Removed saved filter')
              : tr(context, '已保存筛选条件，下次打开自动更新', 'Saved filter'),
          tone: NeonNoticeTone.success,
        );
      }
    } catch (_) {
      if (mounted) {
        showNeonToast(
          context,
          tr(context, '保存筛选条件失败', 'Could not save filter'),
          tone: NeonNoticeTone.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  void _scrollTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _runQuery(String text) {
    final trimmed = text.trim();
    if (_input.text != trimmed) {
      _input.value = TextEditingValue(
        text: trimmed,
        selection: TextSelection.collapsed(offset: trimmed.length),
      );
    }
    _scrollTop();
    setState(() {
      _mode = LocalList.request;
      _request = trimmed;
    });
  }

  void _switchMode(LocalList next) {
    _input.clear();
    _scrollTop();
    setState(() {
      _mode = next;
      _request = '';
    });
  }

  String _presetLabel(LocalList item) => switch (item) {
    LocalList.request => tr(context, '为你推荐', 'For you'),
    LocalList.repeats => tr(context, '最近常听', 'On repeat'),
    LocalList.treasures => tr(context, '很久没听', 'Rediscover'),
    LocalList.nights => tr(context, '深夜听过', 'Late-night'),
    LocalList.finishes => tr(context, '经常听完', 'Often finished'),
    LocalList.unplayed => tr(context, '未播收藏', 'Unplayed favorites'),
    LocalList.familiarSound => tr(context, '像你常听', 'Like repeats'),
    LocalList.segue => tr(context, '接着当前播', 'Continue'),
  };

  String _description(
    LocalTaste taste,
    String? currentTitle,
  ) => switch (_mode) {
    LocalList.request when _request == _favoritesKeyword => tr(
      context,
      '你收藏的本机歌曲',
      'Your local favorites',
    ),
    LocalList.request when _isCustom => tr(
      context,
      '“$_request”的选歌结果',
      'Results for “$_request”',
    ),
    LocalList.request => [
      if (taste.favorites.isNotEmpty) tr(context, '收藏', 'favorites'),
      if (taste.hasChosenPlays) tr(context, '常听的歌', 'listening history'),
      if (taste.notes.isNotEmpty || taste.votes.isNotEmpty)
        tr(context, '偏好', 'preferences'),
    ].join(languageOf(context) == AppLanguage.english ? ', ' : '、'),
    LocalList.repeats => tr(
      context,
      '近 7 天听过至少两次的歌',
      'Played at least twice in 7 days',
    ),
    LocalList.treasures => tr(
      context,
      '以前喜欢、最近 30 天没听的歌',
      'Favorites unplayed in 30 days',
    ),
    LocalList.nights => tr(context, '曾在深夜听完的歌', 'Songs finished late at night'),
    LocalList.finishes => tr(
      context,
      '听完至少两次且很少中途跳过',
      'Finished at least twice and rarely skipped',
    ),
    LocalList.unplayed => tr(
      context,
      '已收藏，近 90 天没有收听记录',
      'Favorites without plays in 90 days',
    ),
    LocalList.familiarSound => tr(
      context,
      '听感接近常听歌曲，近一周未听',
      'Similar to your repeats, unplayed this week',
    ),
    LocalList.segue =>
      currentTitle == null
          ? tr(context, '接着当前歌曲播', 'Continue from now playing')
          : tr(context, '从《$currentTitle》接着播', 'Continue from $currentTitle'),
  };

  Widget _buildEmpty(LocalTaste taste, bool needsSound) {
    final current = widget.store.deck.current;
    final noHistory =
        (!_isCustom && !_isSegue && !_isForYou ||
            needsLocalHistory(_request)) &&
        !taste.learning;
    final unsupported = _isCustom && unsupportedLocalRequest(_request);
    final missingAnchor =
        _isSegue ||
        (_isCustom &&
            parseSenseIntent(_request).mode == SenseMode.similar &&
            !_request.contains('《'));
    final waiting = needsSound && _index.incomplete && !_index.error;

    final (title, detail) = switch (true) {
      _ when _index.tracks.isEmpty => (
        tr(context, '本机曲库还没有歌', 'No local music yet'),
        tr(context, '导入本地音乐后即可按条件离线选歌。', 'Import songs to build local mixes.'),
      ),
      _ when noHistory => (
        tr(context, '已暂停学习听歌习惯', 'Listening history is off'),
        tr(
          context,
          '这组选歌需要收听记录，你也可以先听听本机收藏。',
          'This mix needs listening history. You can still play favorites.',
        ),
      ),
      _ when unsupported => (
        tr(context, '本机暂不支持该条件', 'This filter isn’t available offline'),
        tr(
          context,
          '可以试试歌手、歌名、节奏快慢或收藏。',
          'Try an artist, title, tempo, or favorites.',
        ),
      ),
      _
          when (_mode == LocalList.unplayed || _request == _favoritesKeyword) &&
              taste.favorites.isEmpty =>
        (
          tr(context, '还没有本机收藏', 'No local favorites yet'),
          tr(
            context,
            '给喜欢的本机歌曲点亮爱心即可在这里筛选。',
            'Tap the heart on a local song to include it here.',
          ),
        ),
      _
          when missingAnchor &&
              (current == null ||
                  !_index.tracks.any((s) => s.path == current.path)) =>
        (
          tr(context, '请先播放一首本机歌曲', 'Play a local song first'),
          tr(
            context,
            '也可以点击右上角“找相似”，直接选择参考歌曲。',
            'Or tap Find similar to pick any local track as reference.',
          ),
        ),
      _ when _mode == LocalList.familiarSound && !taste.hasChosenPlays => (
        tr(context, '还不知道你常听哪首歌', 'No repeat picks yet'),
        tr(
          context,
          '在不同日期主动点播同一首歌后即可为你寻找听感接近的作品。',
          'Play the same song on different days to unlock this mix.',
        ),
      ),
      _ when waiting => (
        _index.paused
            ? tr(context, '继续分析以按声音选歌', 'Resume analysis to match by sound')
            : tr(context, '正在本机匹配声音…', 'Matching local songs…'),
        tr(
          context,
          '按歌名、歌手和收藏筛选无需等待。',
          'Title, artist, and favorite filters are ready immediately.',
        ),
      ),
      _ when needsSound && _index.error => (
        tr(context, '暂时无法按声音选歌', 'Sound matching unavailable'),
        tr(context, '可点击下方重试，或先听本机收藏。', 'Tap Retry below, or play favorites.'),
      ),
      _ when _isForYou => (
        tr(context, '没有符合偏好设置的歌曲', 'Nothing matches your preferences'),
        tr(
          context,
          '检查是否排除了过多歌手或风格。',
          'Check if too many artists or styles are excluded.',
        ),
      ),
      _ when _isCustom => (
        tr(context, '没找到符合要求的歌曲', 'No matching songs'),
        tr(context, '试试更简短的关键词或减少条件。', 'Try fewer filters or another keyword.'),
      ),
      _ => (
        tr(context, '暂时没有匹配的歌曲', 'No matches yet'),
        _description(taste, null),
      ),
    };

    return NeonEmptyState(
      icon: Icons.auto_awesome_motion_rounded,
      title: title,
      description: detail,
      primaryLabel: !_isForYou
          ? tr(context, '看看为你推荐', 'See picks for you')
          : null,
      onPrimary: !_isForYou ? () => _runQuery('') : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = context.neonMetrics.pagePadding;
    final deck = widget.store.deck;
    final needsSound =
        _isSegue ||
        _mode == LocalList.familiarSound ||
        _isCustom && usesLocalSound(_request);

    return ListenableBuilder(
      listenable: Listenable.merge([_index, deck, widget.store]),
      builder: (context, _) {
        final taste = _taste ??=
            _index.readTaste?.call() ??
            LocalTaste(
              tracks: _index.tracks,
              labels: (_) => const [],
              favorites: widget.store.favorites.map((s) => s.path).toSet(),
              votes: const {},
              events: const [],
              notes: const [],
              rules: const [],
              now: DateTime.now(),
              learning: false,
            );
        final current = deck.current;
        final english = languageOf(context) == AppLanguage.english;
        final key = (
          taste,
          _index.generation,
          _mode,
          _request,
          _flow,
          _variation,
          english,
          needsSound ? current?.path : null,
          needsSound ? _index.ready : null,
          _isForYou && !_index.incomplete,
        );
        if (_mixKey != key) {
          _cache = localMix(
            tracks: _index.tracks,
            taste: taste,
            vector: _index.vector,
            mode: _mode,
            request: _request,
            current: current,
            flow: _flow,
            variation: _variation,
            previousWorks: _previousWorks,
            english: english,
          );
          _mixKey = key;
        }
        final songs = _cache;
        final canVary = _isForYou && songs.length > 1;
        final varyLabel = _index.tracks.length > songs.length
            ? tr(context, '换一批', 'New picks')
            : tr(context, '换顺序', 'Shuffle');

        Future<void> play([int? index]) async {
          final items = [for (final s in songs) s.track];
          try {
            if (_isSegue && index == null && current != null) {
              await deck.queueLocalMix(current, items);
              if (context.mounted) {
                Navigator.of(context).pop();
                showNeonToast(
                  context,
                  tr(
                    context,
                    '已安排接下来播放 ${items.length} 首',
                    'Queued ${items.length} tracks next',
                  ),
                  tone: NeonNoticeTone.success,
                );
              }
            } else {
              await deck.openRecommendations(
                items,
                index ?? 0,
                pickedTrack: index != null,
                scene: _isCustom ? parseSenseIntent(_request).scene : '',
              );
              if (context.mounted) Navigator.of(context).pop();
            }
          } catch (error, stack) {
            diagnosticLog.record(
              DiagnosticEvent.actionFailed,
              error: error,
              stack: stack,
            );
            if (context.mounted) {
              showNeonToast(
                context,
                tr(context, '播放失败，请重试', 'Playback failed. Try again.'),
                tone: NeonNoticeTone.danger,
              );
            }
          }
        }

        final selectedChip =
            _mode == LocalList.request && _request == _favoritesKeyword
            ? 'favorites'
            : _mode.name;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: _isSegue
                  ? tr(context, '接着当前歌曲播', 'Continue playing')
                  : tr(context, '本机选歌', 'Local picks'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  NeonIconPill(
                    icon: Icons.graphic_eq_rounded,
                    tooltip: tr(context, '找相似的歌', 'Find similar'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      unawaited(
                        showMobileLocalAudioSheet(context, widget.store),
                      );
                    },
                  ),
                  NeonIconPill(
                    icon: Icons.close_rounded,
                    tooltip: tr(context, '关闭', 'Close'),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 10, pad, 8),
              child: NeonSearchField(
                controller: _input,
                hintText: tr(
                  context,
                  '试试“收藏里的慢歌，不要现场版”',
                  'Try “slow favorites without live”',
                ),
                onSubmitted: _runQuery,
                onClear: () => _runQuery(''),
                trailing: NeonIconPill(
                  icon: Icons.arrow_forward_rounded,
                  filled: true,
                  tooltip: tr(context, '按条件选歌', 'Apply filter'),
                  onPressed: () => _runQuery(_input.text),
                ),
              ),
            ),
            NeonFilterChipBar<String>(
              selected: selectedChip,
              onSelected: (value) {
                if (value == 'favorites') {
                  _runQuery(_favoritesKeyword);
                  return;
                }
                final target = LocalList.values.firstWhere(
                  (m) => m.name == value,
                  orElse: () => LocalList.request,
                );
                if (target == LocalList.request) {
                  _runQuery('');
                } else {
                  _switchMode(target);
                }
              },
              items: [
                NeonChipItem(
                  value: LocalList.request.name,
                  label: _presetLabel(LocalList.request),
                  icon: Icons.auto_awesome_rounded,
                ),
                NeonChipItem(
                  value: 'favorites',
                  label: _favoritesKeyword,
                  icon: Icons.favorite_outline_rounded,
                ),
                for (final item in const [
                  LocalList.repeats,
                  LocalList.treasures,
                  LocalList.nights,
                  LocalList.finishes,
                  LocalList.unplayed,
                  LocalList.familiarSound,
                  LocalList.segue,
                ])
                  NeonChipItem(value: item.name, label: _presetLabel(item)),
              ],
            ),
            if (_saved.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: Row(
                  spacing: 8,
                  children: [
                    for (final rule in _saved)
                      InputChip(
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(
                            rule,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        selected: _isCustom && _request == rule,
                        onPressed: () => _runQuery(rule),
                        onDeleted: _writing
                            ? null
                            : () => unawaited(_toggleSavedRule(rule)),
                        deleteButtonTooltipMessage: tr(
                          context,
                          '移除此筛选',
                          'Remove saved filter',
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (_isSegue) ...[
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 10, pad, 4),
                child: NeonSegmentedControl<LocalFlow>(
                  selected: _flow,
                  onChanged: (next) => setState(() => _flow = next),
                  segments: [
                    NeonSegment(
                      value: LocalFlow.steady,
                      label: tr(context, '自然衔接', 'Smooth'),
                    ),
                    NeonSegment(
                      value: LocalFlow.rise,
                      label: tr(context, '逐渐加快', 'Speed up'),
                    ),
                    NeonSegment(
                      value: LocalFlow.relax,
                      label: tr(context, '逐渐放慢', 'Slow down'),
                    ),
                  ],
                ),
              ),
            ],
            if (songs.isNotEmpty ||
                (_isCustom && !unsupportedLocalRequest(_request)))
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 10, pad, 6),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (songs.isNotEmpty)
                      NeonPillButton(
                        label: _isSegue
                            ? tr(context, '接着播', 'Play next')
                            : tr(
                                context,
                                '播放 ${songs.length} 首',
                                'Play ${songs.length}',
                              ),
                        icon: _isSegue
                            ? Icons.queue_music_rounded
                            : Icons.play_arrow_rounded,
                        compact: true,
                        onPressed: () => unawaited(play()),
                      ),
                    if (canVary)
                      NeonIconPill(
                        icon: Icons.shuffle_rounded,
                        filled: true,
                        size: 38,
                        iconSize: 19,
                        tooltip: varyLabel,
                        onPressed: () {
                          _scrollTop();
                          setState(() {
                            _previousWorks = {
                              for (final s in songs) senseWork(s.track.title),
                            };
                            _variation++;
                          });
                        },
                      ),
                    if (_isCustom &&
                        _request != _favoritesKeyword &&
                        !_saved.contains(_request) &&
                        !unsupportedLocalRequest(_request))
                      NeonIconPill(
                        icon: Icons.bookmark_add_outlined,
                        filled: true,
                        size: 38,
                        iconSize: 19,
                        tooltip: tr(context, '保存条件', 'Save filter'),
                        onPressed: _writing || !_loaded
                            ? null
                            : () => unawaited(_toggleSavedRule(_request)),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: songs.isEmpty
                  ? _buildEmpty(taste, needsSound)
                  : ListView.builder(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(pad, 2, pad, 14),
                      itemCount: songs.length,
                      itemBuilder: (context, i) {
                        final pick = songs[i];
                        final track = pick.track;
                        final isCurrent = current?.path == track.path;
                        final artist = track.artist.trim().isEmpty
                            ? tr(context, '未知艺术家', 'Unknown artist')
                            : track.artist.trim();
                        return NeonTrackTile(
                          key: ValueKey('mix_${track.path}'),
                          title: track.title,
                          subtitle: artist,
                          artwork: TrackArt(
                            track: track,
                            size: 48,
                            showBadge: false,
                          ),
                          artworkSeed: track.path.hashCode,
                          durationText: track.durationMs > 0
                              ? clockText(
                                  Duration(milliseconds: track.durationMs),
                                )
                              : null,
                          isCurrent: isCurrent,
                          isPlaying: isCurrent && deck.playing,
                          position: deck.position,
                          isFavorite: widget.store.isFavorite(track),
                          onToggleFavorite: () =>
                              unawaited(widget.store.toggleFavorite(track)),
                          onTap: () => unawaited(play(i)),
                        );
                      },
                    ),
            ),
            if (needsSound) NeonLocalAnalysisCard(index: _index),
          ],
        );
      },
    );
  }
}
