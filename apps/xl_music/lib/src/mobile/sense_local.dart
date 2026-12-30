import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import '../app_language.dart';
import '../collection_store.dart';
import '../design.dart' show clockText;
import '../local_audio.dart';
import '../local_mix.dart';
import '../local_taste.dart';
import '../sense/controller.dart';
import '../sense/recommend.dart' show SenseMode, parseSenseIntent, senseWork;
import '../sense/storage.dart';
import '../track_art.dart';
import '../unified_music.dart';
import 'neon.dart';
import 'sense_shared.dart';
import 'sense_sheets.dart' show showMobileTagEditorSheet;

// ---------------------------------------------------------------------------
// Background Local Audio Feature Analysis Progress Card
// ---------------------------------------------------------------------------

/// Neon progress card reflecting real on-device acoustic analysis state.
class MobileLocalAnalysisCard extends StatelessWidget {
  const MobileLocalAnalysisCard({
    required this.index,
    super.key,
    this.alwaysShowWhenIncomplete = false,
  });

  final LocalAudioIndex index;
  final bool alwaysShowWhenIncomplete;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    String l(String zh, String en) => tr(context, zh, en);

    return ListenableBuilder(
      listenable: index,
      builder: (context, _) {
        final total = index.tracks.length;
        final visible =
            total > 0 &&
            (index.busy ||
                index.paused ||
                index.error ||
                index.failed > 0 ||
                (alwaysShowWhenIncomplete && index.incomplete));
        if (!visible) return const SizedBox.shrink();

        final status = index.error
            ? l('暂时无法分析歌曲声音', 'Sound analysis unavailable')
            : index.paused
            ? l('声音分析已暂停', 'Sound analysis paused')
            : index.busy
            ? l('正在本机后台分析声音特征', 'Analyzing audio on device')
            : l(
                '${index.failed} 首歌无法读取音频特征',
                '${index.failed} unreadable tracks',
              );
        final tone =
            index.error || (!index.busy && !index.paused && index.failed > 0)
            ? NeonStatusTone.warning
            : index.paused
            ? NeonStatusTone.neutral
            : NeonStatusTone.accent;

        return Container(
          key: const ValueKey('mobile-local-analysis-card'),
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
                  valueLabel: index.error ? '—' : '${index.processed}/$total',
                  fraction: total == 0 ? 0 : index.processed / total,
                  tone: tone,
                ),
              ),
              if (index.busy || index.paused)
                NeonPillButton(
                  label: index.paused ? l('继续', 'Resume') : l('暂停', 'Pause'),
                  tone: NeonButtonTone.secondary,
                  compact: true,
                  onPressed: index.toggle,
                )
              else
                NeonPillButton(
                  label: l('重试', 'Retry'),
                  tone: NeonButtonTone.tonal,
                  compact: true,
                  onPressed: index.retry,
                ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Mobile Find Similar Bottom Sheet (Acoustic + Metadata Fallback)
// ---------------------------------------------------------------------------

/// Opens the mobile Find Similar sheet backed by real [LocalAudioIndex]
/// acoustic similarity and honest artist/style fallbacks.
Future<void> showMobileLocalSimilar(
  BuildContext context,
  CollectionStore store, {
  LibraryTrack? seed,
}) => showNeonSheet<void>(
  context,
  maxHeightFraction: 0.94,
  builder: (_) => _MobileLocalSimilarSheet(store: store, initialSeed: seed),
);

class _MobileLocalSimilarSheet extends StatefulWidget {
  const _MobileLocalSimilarSheet({required this.store, this.initialSeed});

  final CollectionStore store;
  final LibraryTrack? initialSeed;

  @override
  State<_MobileLocalSimilarSheet> createState() =>
      _MobileLocalSimilarSheetState();
}

class _MobileLocalSimilarSheetState extends State<_MobileLocalSimilarSheet> {
  final _searchController = TextEditingController();
  LibraryTrack? _seed;
  LocalTaste? _taste;
  Record? _relatedKey;
  List<RelatedTrack> _related = const [];
  String _query = '';

  LocalAudioIndex get _index => widget.store.audio!;
  late final Listenable? _changes = _index.tasteChanges;

  String t(String zh, String en) => tr(context, zh, en);

  void _invalidate() {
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

  @override
  void initState() {
    super.initState();
    _changes?.addListener(_invalidate);
    final current = widget.initialSeed ?? widget.store.deck.current;
    _seed = _index.tracks.where((tr) => tr.path == current?.path).firstOrNull;
    if (_seed != null) _index.prioritize(_seed!.path);
  }

  @override
  void dispose() {
    _changes?.removeListener(_invalidate);
    _searchController.dispose();
    super.dispose();
  }

  void _play(List<LibraryTrack> items, [int? start]) =>
      mobileSenseGuard(context, () async {
        await widget.store.deck.openRecommendations(
          items,
          start ?? 0,
          pickedTrack: start != null,
        );
        if (mounted) Navigator.of(context).pop();
      });

  void _clearSeed() {
    _searchController.clear();
    setState(() {
      _seed = null;
      _query = '';
    });
  }

  String _matchReason(AudioMatch m) {
    final sound = m.bpm != null
        ? t('节奏接近 · ${m.bpm} BPM', 'Similar tempo · ${m.bpm} BPM')
        : m.dynamics
        ? t('强弱变化接近', 'Similar dynamics')
        : t('音色接近', 'Similar tone');
    return [
      sound,
      if (m.bias case final b? when b.zh.isNotEmpty) t(b.zh, b.en),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.neon;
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
                          (s) => '${s.title} ${s.artist}'
                              .toLowerCase()
                              .contains(_query),
                        )
                        .toList())
            : [
                for (final m in acoustic) m.track,
                for (final m in related) m.track,
              ];
        final explanation = song == null
            ? ''
            : related.isNotEmpty
            ? (_index.skipped(song.path) || _index.error
                  ? t('暂按歌手和风格匹配', 'Matched by artist or style')
                  : _index.vector(song) == null || _index.incomplete
                  ? t(
                      '声音分析中，暂按歌手和风格匹配',
                      'Analyzing sound · matched by artist or style',
                    )
                  : t('暂按歌手和风格匹配', 'Matched by artist or style'))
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
              title: t('找相似的歌', 'Find similar'),
              subtitle: song == null
                  ? t(
                      '${_index.tracks.length} 首',
                      englishCount(_index.tracks.length, 'track'),
                    )
                  : null,
              trailing: song != null && items.isNotEmpty
                  ? NeonPillButton(
                      label: t('播放全部', 'Play all'),
                      icon: Icons.play_arrow_rounded,
                      compact: true,
                      onPressed: () => _play(items),
                    )
                  : null,
            ),
            Flexible(
              child: CustomScrollView(
                key: ValueKey(song?.path ?? 'picker'),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 12, pad, 10),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 12,
                        children: [
                          if (song == null)
                            NeonSearchField(
                              key: const ValueKey(
                                'mobile-local-reference-search',
                              ),
                              controller: _searchController,
                              hintText: t('搜索歌名或歌手', 'Search songs or artists'),
                              onChanged: (v) => setState(
                                () => _query = v.trim().toLowerCase(),
                              ),
                            )
                          else
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: tokens.surfaceMuted,
                                borderRadius: NeonRadius.card,
                                border: Border.all(
                                  color: tokens.hairline,
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                spacing: 12,
                                children: [
                                  NeonArtwork(
                                    image: TrackArt(
                                      track: song,
                                      size: 48,
                                      showBadge: false,
                                    ),
                                    seed: song.path.hashCode,
                                    size: 48,
                                    radius: 10,
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      spacing: 2,
                                      children: [
                                        Text(
                                          song.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: NeonTypography.bodyLarge(
                                            tokens,
                                          ),
                                        ),
                                        if (song.artist.trim().isNotEmpty)
                                          Text(
                                            song.artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: NeonTypography.bodySmall(
                                              tokens,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  NeonPillButton(
                                    label: t('换一首', 'Change'),
                                    tone: NeonButtonTone.secondary,
                                    compact: true,
                                    onPressed: _clearSeed,
                                  ),
                                ],
                              ),
                            ),
                          if (explanation.isNotEmpty)
                            Text(
                              explanation,
                              style: NeonTypography.bodySmall(tokens),
                            ),
                          MobileLocalAnalysisCard(index: _index),
                        ],
                      ),
                    ),
                  ),
                  if (items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: NeonEmptyState(
                        icon: Icons.graphic_eq_rounded,
                        title: song == null
                            ? (_index.tracks.isEmpty
                                  ? t(
                                      '本机曲库里还没有歌',
                                      'Your local library is empty',
                                    )
                                  : t(
                                      '没找到这首歌，试试歌手名',
                                      'Try searching for the artist',
                                    ))
                            : _index.skipped(song.path)
                            ? t('暂时读不到这首歌的声音', 'Could not read the audio')
                            : _index.error
                            ? t('声音分析暂时不可用', 'Could not analyze your library')
                            : waiting
                            ? (_index.paused
                                  ? t(
                                      '继续分析，就能比较歌曲的声音',
                                      'Resume to compare sounds',
                                    )
                                  : t(
                                      '正在比较本机曲库里的歌曲…',
                                      'Comparing local tracks…',
                                    ))
                            : t('曲库里暂时没有合适的歌', 'No close matches in library'),
                        description:
                            song != null && (selection?.excluded ?? 0) > 0
                            ? t(
                                '已按照你的偏好排除 ${selection!.excluded} 首。',
                                '${selection.excluded} excluded by your preferences.',
                              )
                            : song != null && !waiting
                            ? t(
                                '可以换一首参考歌曲再试。',
                                'Try a different reference track.',
                              )
                            : '',
                        primaryLabel: song != null && !waiting
                            ? t('换一首参考歌', 'Pick another song')
                            : null,
                        onPrimary: song != null && !waiting ? _clearSeed : null,
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(pad, 0, pad, 20),
                      sliver: SliverList.builder(
                        itemCount: items.length,
                        itemBuilder: (ctx, i) {
                          final track = items[i];
                          final reason = acoustic.isNotEmpty
                              ? _matchReason(acoustic[i])
                              : related.isEmpty
                              ? ''
                              : related[i].sameArtist
                              ? t('同一位歌手 · 回退结果', 'Same artist · fallback')
                              : t(
                                  '同风格 · ${related[i].tag}',
                                  'Shared style · ${related[i].tag}',
                                );
                          final isCurrent =
                              widget.store.deck.current?.path == track.path;
                          return NeonTrackTile(
                            key: ValueKey(track.path),
                            title: track.title,
                            subtitle: track.artist.trim().isEmpty
                                ? track.album
                                : track.artist,
                            durationText: track.durationMs > 0
                                ? clockText(
                                    Duration(milliseconds: track.durationMs),
                                  )
                                : null,
                            artwork: TrackArt(
                              track: track,
                              size: 48,
                              showBadge: false,
                            ),
                            artworkSeed: track.path.hashCode,
                            isCurrent: song != null && isCurrent,
                            isPlaying: widget.store.deck.playing,
                            position: widget.store.deck.position,
                            isFavorite: widget.store.isFavorite(track),
                            onToggleFavorite: song == null
                                ? null
                                : () => mobileSenseGuard(
                                    ctx,
                                    () => widget.store.toggleFavorite(track),
                                  ),
                            reasonChip: reason.isEmpty
                                ? null
                                : NeonStatusPill(
                                    label: reason,
                                    tone: acoustic.isNotEmpty
                                        ? NeonStatusTone.accent
                                        : NeonStatusTone.neutral,
                                    compact: true,
                                  ),
                            trailing: song == null
                                ? Icon(
                                    Icons.chevron_right_rounded,
                                    size: 20,
                                    color: tokens.subtle,
                                  )
                                : null,
                            onTap: () {
                              if (song == null) {
                                setState(() {
                                  _seed = track;
                                  _index.prioritize(track.path);
                                });
                              } else {
                                _play(items, i);
                              }
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Mobile Local Song Picker View (Embedded inside MobileSensePage)
// ---------------------------------------------------------------------------

enum _LocalPreset {
  forYou,
  favorites,
  repeats,
  treasures,
  nights,
  finishes,
  unplayed,
  familiarSound,
  segue,
}

/// Mobile-first Local Song Picker using the real [LocalAudioIndex] and
/// [localMix] engine, integrated directly into [MobileSensePage]'s sliver flow.
class MobileLocalSenseView extends StatefulWidget {
  const MobileLocalSenseView({
    required this.controller,
    required this.headerSlivers,
    required this.onOpenMemory,
    this.scrollController,
    super.key,
  });

  final SenseController controller;
  final List<Widget> headerSlivers;
  final VoidCallback onOpenMemory;
  final ScrollController? scrollController;

  @override
  State<MobileLocalSenseView> createState() => _MobileLocalSenseViewState();
}

class _MobileLocalSenseViewState extends State<MobileLocalSenseView> {
  final _input = TextEditingController();
  late final ScrollController _scroll =
      widget.scrollController ?? ScrollController();
  bool get _ownsScroll => widget.scrollController == null;

  LocalList _mode = LocalList.request;
  LocalFlow _flow = LocalFlow.steady;
  String _request = '';
  int _variation = 0;
  Set<String> _previousWorks = const {};
  List<String> _savedRules = const [];
  bool _rulesLoaded = false;
  bool _writingRules = false;

  LocalTaste? _taste;
  Record? _mixKey;
  List<LocalPick> _cache = const [];

  SenseController get c => widget.controller;
  CollectionStore get _store => c.store;
  LocalAudioIndex get _index => _store.audio!;
  late final Listenable? _tasteChanges = _index.tasteChanges;

  String get _rulesPath => '${_index.root.path}/local_mix_rules.json';
  String get _favoritesToken => t('我的收藏', 'Favorites');

  String t(String zh, String en) => tr(context, zh, en);

  bool get _isSegue => _mode == LocalList.segue;
  bool get _isCustom => _mode == LocalList.request && _request.isNotEmpty;
  bool get _isForYou => _mode == LocalList.request && _request.isEmpty;

  _LocalPreset get _activePreset {
    if (_mode == LocalList.request) {
      return _request == _favoritesToken
          ? _LocalPreset.favorites
          : _LocalPreset.forYou;
    }
    return switch (_mode) {
      LocalList.request => _LocalPreset.forYou,
      LocalList.repeats => _LocalPreset.repeats,
      LocalList.treasures => _LocalPreset.treasures,
      LocalList.nights => _LocalPreset.nights,
      LocalList.finishes => _LocalPreset.finishes,
      LocalList.unplayed => _LocalPreset.unplayed,
      LocalList.familiarSound => _LocalPreset.familiarSound,
      LocalList.segue => _LocalPreset.segue,
    };
  }

  void _invalidateTaste() {
    if (mounted) setState(() => _taste = null);
  }

  @override
  void initState() {
    super.initState();
    _tasteChanges?.addListener(_invalidateTaste);
    _loadSavedRules();
  }

  @override
  void dispose() {
    _tasteChanges?.removeListener(_invalidateTaste);
    if (_ownsScroll) _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _loadSavedRules() async {
    try {
      final data = await readSenseFile(_rulesPath);
      if (mounted) {
        setState(() {
          _savedRules =
              (data?['requests'] as List?)?.whereType<String>().toList() ??
              const [];
          _rulesLoaded = true;
        });
      }
    } catch (e) {
      if (mounted) {
        showNeonToast(context, e.toString(), tone: NeonNoticeTone.danger);
      }
    }
  }

  Future<void> _toggleSavedRule(String text) =>
      mobileSenseGuard(context, () async {
        if (_writingRules || !_rulesLoaded) return;
        setState(() => _writingRules = true);
        final removing = _savedRules.contains(text);
        final next = [
          if (!removing) text,
          ..._savedRules.where((s) => s != text),
        ];
        try {
          await writeSenseFile(_rulesPath, {'requests': next});
          if (mounted) {
            setState(() => _savedRules = next);
            showNeonToast(
              context,
              removing
                  ? t('已移除条件「$text」', 'Removed “$text”')
                  : t('已保存条件「$text」', 'Saved filter “$text”'),
              tone: NeonNoticeTone.success,
            );
          }
        } finally {
          if (mounted) setState(() => _writingRules = false);
        }
      });

  void _runRequest(String text) {
    final trimmed = text.trim();
    if (_input.text != trimmed) _input.text = trimmed;
    FocusScope.of(context).unfocus();
    setState(() {
      _mode = LocalList.request;
      _request = trimmed;
    });
  }

  void _selectPreset(_LocalPreset preset) {
    FocusScope.of(context).unfocus();
    switch (preset) {
      case _LocalPreset.forYou:
        _runRequest('');
      case _LocalPreset.favorites:
        _runRequest(_favoritesToken);
      case _LocalPreset.repeats:
        _switchMode(LocalList.repeats);
      case _LocalPreset.treasures:
        _switchMode(LocalList.treasures);
      case _LocalPreset.nights:
        _switchMode(LocalList.nights);
      case _LocalPreset.finishes:
        _switchMode(LocalList.finishes);
      case _LocalPreset.unplayed:
        _switchMode(LocalList.unplayed);
      case _LocalPreset.familiarSound:
        _switchMode(LocalList.familiarSound);
      case _LocalPreset.segue:
        _switchMode(LocalList.segue);
    }
  }

  void _switchMode(LocalList next) {
    _input.clear();
    setState(() {
      _mode = next;
      _request = '';
    });
  }

  String _presetLabel(_LocalPreset preset) => switch (preset) {
    _LocalPreset.forYou => t('为你推荐', 'For you'),
    _LocalPreset.favorites => t('我的收藏', 'Favorites'),
    _LocalPreset.repeats => t('最近常听', 'On repeat'),
    _LocalPreset.treasures => t('很久没听', 'Rediscover'),
    _LocalPreset.nights => t('深夜听过', 'Late-night'),
    _LocalPreset.finishes => t('经常听完', 'Often finished'),
    _LocalPreset.unplayed => t('未听收藏', 'Unplayed'),
    _LocalPreset.familiarSound => t('像你常听', 'Like repeats'),
    _LocalPreset.segue => t('接着当前播', 'Continue'),
  };

  String _description(LocalTaste taste, String? currentTitle) =>
      switch (_mode) {
        LocalList.request when _request == _favoritesToken => t(
          '你收藏的本机歌曲',
          'Your local favorites',
        ),
        LocalList.request when _isCustom => t(
          '「$_request」的选歌结果',
          'Results for “$_request”',
        ),
        LocalList.request => [
          if (taste.favorites.isNotEmpty) t('收藏', 'favorites'),
          if (taste.hasChosenPlays) t('常听的歌', 'listening history'),
          if (taste.notes.isNotEmpty || taste.votes.isNotEmpty)
            t('偏好', 'preferences'),
        ].join(languageOf(context) == AppLanguage.english ? ', ' : '、'),
        LocalList.repeats => t(
          '近 7 天听过至少两次的歌',
          'Played at least twice in 7 days',
        ),
        LocalList.treasures => t(
          '以前喜欢、最近 30 天没听的歌',
          'Old favorites you haven’t heard in 30 days',
        ),
        LocalList.nights => t('曾在深夜听完的歌', 'Songs you finished late at night'),
        LocalList.finishes => t(
          '听完至少两次，很少中途切走',
          'Finished at least twice and rarely skipped',
        ),
        LocalList.unplayed => t(
          '已收藏，近 90 天没有收听记录',
          'Favorites with no plays recorded in 90 days',
        ),
        LocalList.familiarSound => t(
          '听感接近你常听的歌，最近一周没听过',
          'Like your repeats, unplayed this week',
        ),
        LocalList.segue =>
          currentTitle == null
              ? t('接着当前歌曲播', 'Continue from now playing')
              : t('从《$currentTitle》接着播', 'Continue from $currentTitle'),
      };

  Widget _buildEmpty(LocalTaste taste, bool needsSound) {
    final current = _store.deck.current;
    final noHistory =
        (!_isCustom && !_isSegue && !_isForYou ||
            needsLocalHistory(_request)) &&
        !taste.learning;
    final unsupported = _isCustom && unsupportedLocalRequest(_request);
    final missingSeed =
        _isSegue ||
        (_isCustom &&
            parseSenseIntent(_request).mode == SenseMode.similar &&
            !_request.contains('《'));
    final wait = needsSound && _index.incomplete && !_index.error;

    final (title, detail) = switch (true) {
      _ when _index.tracks.isEmpty => (
        t('本机曲库还没有歌', 'No local music yet'),
        t('在曲库里添加歌曲，就能在这里选歌。', 'Add songs to your library to start.'),
      ),
      _ when noHistory => (
        t('已暂停学习听歌习惯', 'Listening history is off'),
        t(
          '这组歌需要收听记录。你也可以直接听收藏或开启学习。',
          'This mix needs listening history. You can still play favorites.',
        ),
      ),
      _ when unsupported => (
        t('本机暂时不能按这个条件找歌', 'This filter isn’t available offline'),
        t(
          '可试试歌手、歌名、快慢或收藏，或切到「综合推荐」用 AI 理解。',
          'Try an artist, title, tempo, or switch to Mixed / AI.',
        ),
      ),
      _
          when (_mode == LocalList.unplayed || _request == _favoritesToken) &&
              taste.favorites.isEmpty =>
        (
          t('还没有本机收藏', 'No local favorites yet'),
          t('给喜欢的歌点一下爱心，就能在这里找到。', 'Tap the heart on a song to find it here.'),
        ),
      _
          when missingSeed &&
              (current == null ||
                  !_index.tracks.any((s) => s.path == current.path)) =>
        (
          t('先播放一首本机歌曲', 'Play a local song first'),
          t(
            '也可以点「找相似的歌」，直接选一首作参考。',
            'Or pick any reference track with Find similar.',
          ),
        ),
      _ when _mode == LocalList.familiarSound && !taste.hasChosenPlays => (
        t('还不知道你常听哪首', 'No repeat picks yet'),
        t(
          '主动点播同一首歌两天后，就可以用它来找相似的歌。',
          'Pick the same song on different days to find more like it.',
        ),
      ),
      _ when wait => (
        _index.paused
            ? t('继续分析就能按声音选歌', 'Resume to match by sound')
            : t('正在本机分析歌曲声音…', 'Analyzing local songs…'),
        t(
          '按歌名、歌手和收藏选歌不用等待。',
          'Title, artist, and favorite filters are ready now.',
        ),
      ),
      _ when needsSound && _index.error => (
        t('暂时无法按声音选歌', 'Sound matching unavailable'),
        t('可以重试，或先听听本机收藏。', 'Try again, or play your favorites.'),
      ),
      _ when _isForYou => (
        t('没有符合偏好设置的歌', 'Nothing matches your preferences'),
        t(
          '可以在「音乐记忆」里查看排除的歌手和风格。',
          'Review excluded artists and styles in Music memory.',
        ),
      ),
      _ when _isCustom => (
        t('没找到符合要求的歌', 'No matching songs'),
        t('试试歌名、歌手，或者减少一个条件。', 'Try a title, artist, or fewer filters.'),
      ),
      _ when _mode == LocalList.familiarSound => (
        t('没找到听感接近的歌', 'No similar tracks yet'),
        t('试试「找相似的歌」，换一首作参考。', 'Try another reference with Find similar.'),
      ),
      _ when _isSegue => (
        t('暂时没法接着这首歌选', 'No suitable tracks to follow this one'),
        t('试试另一首本机歌曲。', 'Try another local track.'),
      ),
      _ => (t('暂时没有这样的歌', 'No matches yet'), _description(taste, null)),
    };

    return NeonEmptyState(
      icon: Icons.graphic_eq_rounded,
      title: title,
      description: detail,
      primaryLabel: (_isForYou || noHistory)
          ? t('打开音乐记忆', 'Music memory')
          : t('看看为你推荐', 'See your picks'),
      onPrimary: (_isForYou || noHistory)
          ? widget.onOpenMemory
          : () => _runRequest(''),
      secondaryLabel: missingSeed ? t('找相似的歌', 'Find similar') : null,
      onSecondary: missingSeed
          ? () => showMobileLocalSimilar(context, _store)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final deck = _store.deck;
    final needsSound =
        _isSegue ||
        _mode == LocalList.familiarSound ||
        (_isCustom && usesLocalSound(_request));

    return ListenableBuilder(
      listenable: Listenable.merge([_index, deck, _store]),
      builder: (context, _) {
        final taste = _taste ??=
            _index.readTaste?.call() ??
            LocalTaste(
              tracks: _index.tracks,
              labels: (_) => const [],
              favorites: _store.favorites.map((s) => s.path).toSet(),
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
        final showSummary = _isCustom || _isSegue;
        final summary = showSummary ? _description(taste, current?.title) : '';
        final canVary = _isForYou && songs.length > 1;
        final swapLabel = _index.tracks.length > songs.length
            ? t('换一批', 'New picks')
            : t('换个顺序', 'Shuffle');

        void play([int? startIndex]) => mobileSenseGuard(context, () async {
          final items = songs.map((s) => s.track).toList();
          if (_isSegue && startIndex == null && current != null) {
            await deck.queueLocalMix(current, items);
            if (context.mounted) {
              showNeonToast(
                context,
                t('已加入接下来播放', 'Added to play next'),
                tone: NeonNoticeTone.success,
              );
            }
          } else {
            await deck.openRecommendations(
              items,
              startIndex ?? 0,
              pickedTrack: startIndex != null,
              scene: _isCustom ? parseSenseIntent(_request).scene : '',
            );
          }
        });

        void reshuffle() {
          setState(() {
            _previousWorks = {for (final s in songs) senseWork(s.track.title)};
            _variation++;
          });
        }

        return CustomScrollView(
          controller: _scroll,
          slivers: [
            ...widget.headerSlivers,
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 6, pad, 10),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    // Local Search + Find Similar button
                    NeonSearchField(
                      key: const ValueKey('mobile-local-search-field'),
                      controller: _input,
                      hintText: t('筛选本地歌曲', 'Filter local songs'),
                      onSubmitted: _runRequest,
                      onClear: () => _runRequest(''),
                      trailing: NeonIconPill(
                        key: const ValueKey('mobile-local-similar-btn'),
                        icon: Icons.graphic_eq_rounded,
                        filled: true,
                        tooltip: t('找相似的歌', 'Find similar'),
                        onPressed: () =>
                            showMobileLocalSimilar(context, _store),
                      ),
                    ),

                    // Saved Local Filter Chips
                    if (_savedRules.isNotEmpty)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 8,
                          children: [
                            for (final rule in _savedRules)
                              GestureDetector(
                                onLongPress: _writingRules
                                    ? null
                                    : () => showNeonActionSheet(
                                        context,
                                        title: rule,
                                        actions: [
                                          NeonActionItem(
                                            icon: Icons.play_arrow_rounded,
                                            label: t('使用此选歌条件', 'Apply filter'),
                                            onTap: () => _runRequest(rule),
                                          ),
                                          NeonActionItem(
                                            icon: Icons.delete_outline_rounded,
                                            label: t(
                                              '移除这条保存条件',
                                              'Remove saved filter',
                                            ),
                                            destructive: true,
                                            onTap: () => _toggleSavedRule(rule),
                                          ),
                                        ],
                                      ),
                                child: NeonChip(
                                  label: rule,
                                  icon: Icons.bookmark_outline_rounded,
                                  selected: _isCustom && _request == rule,
                                  onTap: () => _runRequest(rule),
                                ),
                              ),
                            if (_isCustom && _savedRules.contains(_request))
                              NeonIconPill(
                                icon: Icons.bookmark_remove_outlined,
                                size: 36,
                                iconSize: 18,
                                color: tokens.muted,
                                tooltip: t('移除此保存条件', 'Remove saved filter'),
                                onPressed: _writingRules
                                    ? null
                                    : () => _toggleSavedRule(_request),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Horizontal Quick Scene Filter Bar (all LocalList modes)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: NeonFilterChipBar<_LocalPreset>(
                  selected: _isCustom && _request != _favoritesToken
                      ? null
                      : _activePreset,
                  onSelected: _selectPreset,
                  items: [
                    for (final preset in _LocalPreset.values)
                      NeonChipItem(value: preset, label: _presetLabel(preset)),
                  ],
                ),
              ),
            ),

            // Segue Tempo Flow selector + Summary & Action bar + Analysis status
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 0, pad, 10),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    if (_isSegue)
                      NeonSegmentedControl<LocalFlow>(
                        selected: _flow,
                        onChanged: (next) => setState(() => _flow = next),
                        segments: [
                          NeonSegment(
                            value: LocalFlow.steady,
                            label: t('自然衔接', 'Smooth'),
                          ),
                          NeonSegment(
                            value: LocalFlow.rise,
                            label: t('逐渐加快', 'Speed up'),
                          ),
                          NeonSegment(
                            value: LocalFlow.relax,
                            label: t('逐渐放慢', 'Slow down'),
                          ),
                        ],
                      ),
                    if (needsSound) MobileLocalAnalysisCard(index: _index),
                    if (songs.isNotEmpty ||
                        (_isCustom && !unsupportedLocalRequest(_request)))
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: [
                          if (summary.isNotEmpty)
                            Text(
                              summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: NeonTypography.bodySmall(tokens),
                            ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (songs.isNotEmpty)
                                NeonPillButton(
                                  key: const ValueKey('mobile-local-play-all'),
                                  label: _isSegue
                                      ? t('接着播', 'Play next')
                                      : t(
                                          '播放 ${songs.length} 首',
                                          'Play ${songs.length}',
                                        ),
                                  icon: _isSegue
                                      ? Icons.queue_music_rounded
                                      : Icons.play_arrow_rounded,
                                  compact: true,
                                  onPressed: () => play(),
                                ),
                              if (canVary)
                                NeonIconPill(
                                  icon: Icons.shuffle_rounded,
                                  filled: true,
                                  size: 38,
                                  iconSize: 19,
                                  tooltip: swapLabel,
                                  onPressed: reshuffle,
                                ),
                              if (_isCustom &&
                                  _request != _favoritesToken &&
                                  !_savedRules.contains(_request) &&
                                  !unsupportedLocalRequest(_request))
                                NeonIconPill(
                                  icon: Icons.bookmark_add_outlined,
                                  filled: true,
                                  size: 38,
                                  iconSize: 19,
                                  tooltip: t('保存条件', 'Save filter'),
                                  onPressed: _writingRules || !_rulesLoaded
                                      ? null
                                      : () => _toggleSavedRule(_request),
                                ),
                            ],
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),

            // Empty State or Track Results
            if (songs.isEmpty)
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: NeonDockInset.of(context) + 20,
                ),
                sliver: SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildEmpty(taste, needsSound),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  pad,
                  0,
                  pad,
                  NeonDockInset.of(context) + 24,
                ),
                sliver: SliverList.builder(
                  itemCount: songs.length,
                  itemBuilder: (ctx, i) {
                    final pick = songs[i];
                    final track = pick.track;
                    final isCurrent = current?.path == track.path;
                    return NeonStagger(
                      index: i,
                      child: NeonTrackTile(
                        key: ValueKey(track.path),
                        title: track.title,
                        subtitle: [
                          if (track.artist.trim().isNotEmpty) track.artist,
                          if (track.album.trim().isNotEmpty &&
                              track.album != track.title)
                            track.album,
                        ].join(' · '),
                        durationText: track.durationMs > 0
                            ? clockText(
                                Duration(milliseconds: track.durationMs),
                              )
                            : null,
                        artwork: TrackArt(
                          track: track,
                          size: 48,
                          showBadge: false,
                        ),
                        artworkSeed: track.path.hashCode,
                        isCurrent: isCurrent,
                        isPlaying: deck.playing,
                        position: deck.position,
                        isFavorite: _store.isFavorite(track),
                        favoriteTooltip: _store.isFavorite(track)
                            ? t('取消收藏', 'Remove from favorites')
                            : t('收藏', 'Add to favorites'),
                        onToggleFavorite: () => mobileSenseGuard(
                          ctx,
                          () => _store.toggleFavorite(track),
                        ),
                        moreTooltip: t('更多操作', 'More actions'),
                        onMore: () {
                          showNeonActionSheet(
                            ctx,
                            title: track.title,
                            subtitle: [
                              if (track.artist.trim().isNotEmpty) track.artist,
                              if (pick.reason.isNotEmpty) pick.reason,
                            ].join(' · '),
                            actions: [
                              NeonActionItem(
                                icon: Icons.play_arrow_rounded,
                                label: t('从这首开始播放', 'Play from here'),
                                onTap: () => play(i),
                              ),
                              NeonActionItem(
                                icon: Icons.sell_outlined,
                                label: t('编辑歌曲标签', 'Edit tags'),
                                onTap: () => showMobileTagEditorSheet(
                                  ctx,
                                  c,
                                  LocalMusicRow(track),
                                ),
                              ),
                              NeonActionItem(
                                icon: Icons.graphic_eq_rounded,
                                label: t('找相似的歌', 'Find similar'),
                                onTap: () => showMobileLocalSimilar(
                                  ctx,
                                  _store,
                                  seed: track,
                                ),
                              ),
                            ],
                          );
                        },
                        onTap: () => play(i),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
