import 'package:material_ui/material_ui.dart';
import 'package:xl_core_bridge/xl_core_bridge.dart';

import 'app_language.dart';
import 'collection_store.dart';
import 'design.dart';
import 'local_audio.dart';
import 'local_taste.dart';
import 'track_art.dart';

class LocalAudioButton extends StatelessWidget {
  const LocalAudioButton({super.key, required this.store});
  final CollectionStore store;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () => showLocalAudio(context, store),
    icon: const Icon(Icons.graphic_eq_rounded, size: 18),
    label: Text(tr(context, '找相似的歌', 'Find similar')),
  );
}

/// Shared by the library, XL Sense and the per-song "similar" picker.
class LocalTrackRow extends StatelessWidget {
  const LocalTrackRow({
    super.key,
    required this.track,
    required this.onTap,
    this.store,
    this.reason = '',
    this.picker = false,
    this.current = false,
  });
  final LibraryTrack track;
  final String reason;
  final bool picker, current;
  final VoidCallback onTap;
  final CollectionStore? store;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final roomy = box.maxWidth >= 560;
        final compact = box.maxWidth < 390;
        final artist = track.artist.trim();
        final hint = reason.isNotEmpty
            ? reason
            : (roomy && track.album != track.title ? track.album : '');
        final secondary = [
          artist,
          if (!roomy && !compact) hint,
        ].where((v) => v.isNotEmpty).join(' · ');
        final duration = clockText(Duration(milliseconds: track.durationMs));
        return Material(
          color: current ? p.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            hoverColor: p.accentSoft.withValues(alpha: .4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                spacing: 12,
                children: [
                  TrackArt(track: track, size: 38),
                  Expanded(
                    flex: 5,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: current ? p.accentInk : p.ink,
                          ),
                        ),
                        if (secondary.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            secondary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.muted, fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (roomy)
                    Expanded(
                      flex: 4,
                      child: Tooltip(
                        message: hint,
                        child: Text(
                          hint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: reason.isNotEmpty ? p.muted : p.subtle,
                          ),
                        ),
                      ),
                    ),
                  if (roomy && track.durationMs > 0)
                    Text(
                      duration,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  if (!picker && store != null)
                    ListenableBuilder(
                      listenable: store!,
                      builder: (context, _) {
                        final favorite = store!.isFavorite(track);
                        return IconButton(
                          tooltip: favorite
                              ? tr(context, '取消收藏', 'Remove from favorites')
                              : tr(context, '收藏', 'Add to favorites'),
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => guard(
                            context,
                            () => store!.toggleFavorite(track),
                          ),
                          icon: FavoriteGlyph(
                            selected: favorite,
                            size: 17,
                            color: favorite
                                ? (p.isDark
                                      ? const Color(0xfff47892)
                                      : const Color(0xffde4a6b))
                                : p.subtle,
                          ),
                        );
                      },
                    ),
                  Icon(
                    picker
                        ? Icons.chevron_right_rounded
                        : Icons.play_arrow_rounded,
                    semanticLabel: picker
                        ? tr(context, '用这首歌找相似', 'Use as reference')
                        : tr(context, '从这首开始播放', 'Play from this track'),
                    color: current ? p.accentInk : p.muted,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Only shown when sound measurements are relevant. Library searches and
/// saved filters never have to wait for background analysis.
class LocalAnalysisStatus extends StatelessWidget {
  const LocalAnalysisStatus({super.key, required this.index});
  final LocalAudioIndex index;
  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final p = context.palette;
    final total = index.tracks.length;
    if (total == 0 ||
        (!index.busy && !index.paused && !index.error && index.failed == 0)) {
      return const SizedBox.shrink();
    }
    final status = index.error
        ? t('暂时无法分析歌曲', 'Analysis unavailable')
        : index.paused
        ? t('声音分析已暂停', 'Sound analysis paused')
        : index.busy
        ? t('正在本机分析歌曲', 'Analyzing on this device')
        : t('${index.failed} 首歌无法分析', '${index.failed} unreadable tracks');
    final progress = (index.busy || index.paused) && !index.error
        ? ' · ${index.processed}/$total'
        : '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index.busy && !index.error)
          LinearProgressIndicator(minHeight: 2, value: index.processed / total),
        Row(
          children: [
            Expanded(
              child: Text(
                '$status$progress',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ),
            if (index.busy || index.paused)
              TextButton(
                onPressed: index.toggle,
                child: Text(
                  index.paused ? t('继续分析', 'Resume') : t('暂停', 'Pause'),
                ),
              )
            else
              TextButton(onPressed: index.retry, child: Text(t('重试', 'Retry'))),
          ],
        ),
      ],
    );
  }
}

class LocalEmpty extends StatelessWidget {
  const LocalEmpty({
    super.key,
    required this.title,
    this.detail = '',
    this.action,
  });
  final String title, detail;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              color: context.palette.ink,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
          if (detail.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                detail,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: context.palette.muted),
              ),
            ),
          if (action case final button?)
            Padding(padding: const EdgeInsets.only(top: 12), child: button),
        ],
      ),
    ),
  );
}

Future<void> showLocalAudio(
  BuildContext context,
  CollectionStore store, [
  LibraryTrack? seed,
]) => showDialog<void>(
  context: context,
  builder: (_) => _AudioDialog(store, seed),
);

class _AudioDialog extends StatefulWidget {
  const _AudioDialog(this.store, this.seed);
  final CollectionStore store;
  final LibraryTrack? seed;
  @override
  State<_AudioDialog> createState() => _AudioDialogState();
}

class _AudioDialogState extends State<_AudioDialog> {
  LocalAudioIndex get index => widget.store.audio!;
  LibraryTrack? seed;
  LocalTaste? _taste;
  Record? _relatedKey;
  List<RelatedTrack> _related = const [];
  List<RelatedTrack> _relatedTo(LibraryTrack song) {
    final key = (song, index.generation, _taste);
    if (_relatedKey != key) {
      _related = relatedByCredit(song, index.tracks, taste: _taste);
      _relatedKey = key;
    }
    return _related;
  }

  late final Listenable? _changes = index.tasteChanges;
  void _invalidate() {
    if (mounted) setState(() => _taste = null);
  }

  @override
  void dispose() {
    _changes?.removeListener(_invalidate);
    super.dispose();
  }

  String query = '';
  @override
  void initState() {
    super.initState();
    _changes?.addListener(_invalidate);
    final current = widget.seed ?? widget.store.deck.current;
    seed = index.tracks.where((t) => t.path == current?.path).firstOrNull;
    if (seed != null) index.prioritize(seed!.path);
  }

  void play(List<LibraryTrack> items, [int? start]) => guard(context, () async {
    await widget.store.deck.openRecommendations(
      items,
      start ?? 0,
      pickedTrack: start != null,
    );
    if (mounted) Navigator.pop(context);
  });

  void change() => setState(() {
    seed = null;
    query = '';
  });

  String t(String zh, String en) => tr(context, zh, en);
  String _reason(AudioMatch m) {
    final sound = m.bpm != null
        ? t('节奏接近', 'Similar tempo')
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
    final p = context.palette;
    return Dialog(
      backgroundColor: p.panel,
      insetPadding: const EdgeInsets.all(20),
      child: SizedBox(
        width: 680,
        height: 630,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 14),
          child: ListenableBuilder(
            listenable: index,
            builder: (context, _) {
              final song = seed == null
                  ? null
                  : index.tracks.where((s) => s.path == seed!.path).firstOrNull;
              if (song != null) _taste ??= index.readTaste?.call();
              final selection = song == null
                  ? null
                  : index.matches(song, _taste);
              final acoustic = selection?.songs ?? const <AudioMatch>[];
              final related = song != null && acoustic.isEmpty
                  ? _relatedTo(song)
                  : const <RelatedTrack>[];
              final items = song == null
                  ? (query.isEmpty
                        ? index.tracks
                        : index.tracks
                              .where(
                                (s) => '${s.title} ${s.artist}'
                                    .toLowerCase()
                                    .contains(query),
                              )
                              .toList())
                  : [
                      for (final m in acoustic) m.track,
                      for (final m in related) m.track,
                    ];
              final label = song == null
                  ? t(
                      '选一首歌，在本机曲库里找听感接近的歌。',
                      'Pick a song to find similar tracks in your local library.',
                    )
                  : related.isNotEmpty
                  ? (index.skipped(song.path) || index.error
                        ? t(
                            '暂时无法比较声音，先按歌手和风格找歌。',
                            'Sound matching unavailable. These share an artist or style.',
                          )
                        : index.vector(song) == null || index.incomplete
                        ? t(
                            '声音分析尚未完成，先按歌手和风格找歌。',
                            'While sound matching is pending, try these artists or styles.',
                          )
                        : t(
                            '没找到听感接近的歌，这些歌的歌手或风格相同。',
                            'No close sound matches. These share an artist or style.',
                          ))
                  : acoustic.isEmpty
                  ? ''
                  : (selection!.excluded > 0 ||
                        acoustic.any((m) => (m.bias?.bonus ?? 0) != 0))
                  ? t(
                      '按听感找歌，再按你的音乐记忆排序。',
                      'Matched by sound, ordered with your music memory.',
                    )
                  : t(
                      '按节奏、音色和强弱变化找到了这些歌。',
                      'Matched by tempo, tone and dynamics.',
                    );
              final wait =
                  song != null &&
                  !index.error &&
                  !index.skipped(song.path) &&
                  (index.busy || index.paused);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('找相似的歌', 'Find similar'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: p.ink,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: t('关闭', 'Close'),
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: CustomScrollView(
                      key: ValueKey(song?.path),
                      slivers: [
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (song == null)
                                TextField(
                                  key: const ValueKey('local-reference-search'),
                                  decoration: InputDecoration(
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                    ),
                                    hintText: t(
                                      '搜索歌名或歌手',
                                      'Search songs or artists',
                                    ),
                                  ),
                                  onChanged: (v) => setState(
                                    () => query = v.trim().toLowerCase(),
                                  ),
                                )
                              else
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.panelMuted,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Row(
                                    spacing: 10,
                                    children: [
                                      TrackArt(track: song, size: 44),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              t('参考歌曲', 'Reference'),
                                              style: TextStyle(
                                                color: p.muted,
                                                fontSize: 12,
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              [song.title, song.artist]
                                                  .where((s) => s.isNotEmpty)
                                                  .join(' · '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: p.ink,
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      TextButton(
                                        style: actionButtonStyle,
                                        onPressed: change,
                                        child: Text(t('换一首', 'Change')),
                                      ),
                                    ],
                                  ),
                                ),
                              if (label.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            color: p.muted,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                      if (song != null && items.isNotEmpty)
                                        FilledButton.icon(
                                          style: actionButtonStyle,
                                          onPressed: () => play(items),
                                          icon: const Icon(
                                            Icons.play_arrow_rounded,
                                            size: 18,
                                          ),
                                          label: Text(t('播放全部', 'Play all')),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (items.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: LocalEmpty(
                              title: song == null
                                  ? index.tracks.isEmpty
                                        ? t(
                                            '本机曲库里还没有歌',
                                            'Your local library is empty',
                                          )
                                        : t(
                                            '没找到这首歌，试试歌手名',
                                            'Try searching for the artist',
                                          )
                                  : index.skipped(song.path)
                                  ? t('暂时读不到这首歌的声音', 'Could not read the audio')
                                  : index.error
                                  ? t(
                                      '声音分析暂时不可用',
                                      'Could not analyze your library',
                                    )
                                  : wait
                                  ? index.paused
                                        ? t(
                                            '继续分析，就能比较歌曲的声音',
                                            'Resume to compare sounds',
                                          )
                                        : t(
                                            '正在比较本机曲库里的歌曲…',
                                            'Comparing local tracks…',
                                          )
                                  : t(
                                      '曲库里暂时没有合适的歌',
                                      'No close matches in your library',
                                    ),
                              detail:
                                  song != null && (selection?.excluded ?? 0) > 0
                                  ? t(
                                      '已按照你的偏好排除 ${selection!.excluded} 首。',
                                      '${selection.excluded} excluded by your preferences.',
                                    )
                                  : song != null && !wait
                                  ? t(
                                      '可以换一首参考歌曲再试。',
                                      'Try a different reference track.',
                                    )
                                  : '',
                            ),
                          )
                        else
                          SliverList.builder(
                            itemCount: items.length,
                            itemBuilder: (context, i) {
                              final track = items[i];
                              return LocalTrackRow(
                                key: ValueKey(track.path),
                                track: track,
                                store: widget.store,
                                picker: song == null,
                                reason: acoustic.isNotEmpty
                                    ? _reason(acoustic[i])
                                    : related.isEmpty
                                    ? ''
                                    : related[i].sameArtist
                                    ? t('同一位歌手', 'Same artist')
                                    : t(
                                        '同风格 · ${related[i].tag}',
                                        'Shared style · ${related[i].tag}',
                                      ),
                                onTap: () => song == null
                                    ? setState(() {
                                        seed = track;
                                        index.prioritize(track.path);
                                      })
                                    : play(items, i),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                  LocalAnalysisStatus(index: index),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
