import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'collection_store.dart';
import 'design.dart';
import 'local_audio.dart';
import 'local_audio_ui.dart';
import 'local_mix.dart';
import 'local_taste.dart';
import 'sense/storage.dart';
import 'sense/recommend.dart' show parseSenseIntent, senseWork, SenseMode;

Future<void> showLocalMix(
  BuildContext context,
  CollectionStore store, {
  bool segue = false,
}) => showDialog<void>(
  context: context,
  builder: (dialogContext) => Dialog(
    backgroundColor: context.palette.panel,
    child: SizedBox(
      width: 868,
      height: 680,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: LocalMixPanel(
          store: store,
          initial: segue ? LocalList.segue : LocalList.request,
          onExit: () => Navigator.pop(dialogContext),
        ),
      ),
    ),
  ),
);

class LocalMixPanel extends StatefulWidget {
  const LocalMixPanel({
    super.key,
    required this.store,
    this.initial = LocalList.request,
    required this.onExit,
    this.embedded = false,
    this.memory,
    this.otherSource,
  });
  final CollectionStore store;
  final LocalList initial;
  final VoidCallback onExit;
  final VoidCallback? memory;
  final String? otherSource;
  final bool embedded;
  @override
  State<LocalMixPanel> createState() => _LocalMixPanelState();
}

class _LocalMixPanelState extends State<LocalMixPanel> {
  final input = TextEditingController();
  late LocalList mode = widget.initial;
  LocalFlow flow = LocalFlow.steady;
  String request = '';
  int variation = 0;
  Set<String> previousWorks = {};
  final scroll = ScrollController();
  String get favorites => t('我的收藏', 'Favorites');
  List<String> saved = [];
  bool loaded = false, writing = false;
  LocalTaste? _taste;
  Record? _mixKey;
  List<LocalPick> _cache = const [];
  late final Listenable? _changes = widget.store.audio!.tasteChanges;
  void _invalidate() {
    if (mounted) setState(() => _taste = null);
  }

  String get path => '${widget.store.audio!.root.path}/local_mix_rules.json';
  String t(String zh, String en) => tr(context, zh, en);
  @override
  void initState() {
    super.initState();
    _changes?.addListener(_invalidate);
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await readSenseFile(path);
      if (mounted) {
        setState(() {
          saved =
              (data?['requests'] as List?)?.whereType<String>().toList() ?? [];
          loaded = true;
        });
      }
    } catch (e) {
      if (mounted) message(context, e);
    }
  }

  Future<void> _save(String text) => guard(context, () async {
    if (writing || !loaded) return;
    setState(() => writing = true);
    final next = [
      if (!saved.contains(text)) text,
      ...saved.where((s) => s != text),
    ];
    try {
      await writeSenseFile(path, {'requests': next});
      if (mounted) setState(() => saved = next);
    } finally {
      if (mounted) setState(() => writing = false);
    }
  });
  void run(String text) {
    if (input.text != text) input.text = text;
    _top();
    setState(() {
      mode = LocalList.request;
      request = text.trim();
    });
  }

  @override
  void dispose() {
    _changes?.removeListener(_invalidate);
    scroll.dispose();
    input.dispose();
    super.dispose();
  }

  void _top() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  bool get chain => mode == LocalList.segue;
  bool get custom => mode == LocalList.request && request.isNotEmpty;
  bool get forYou => mode == LocalList.request && request.isEmpty;

  void _switch(LocalList next) {
    input.clear();
    _top();
    setState(() {
      mode = next;
      request = '';
    });
  }

  String _name(LocalList item) => switch (item) {
    LocalList.request => t('为你推荐', 'For you'),
    LocalList.repeats => t('最近常听', 'On repeat'),
    LocalList.treasures => t('很久没听', 'Rediscover'),
    LocalList.nights => t('深夜听过的歌', 'Late-night plays'),
    LocalList.finishes => t('经常听完的歌', 'Often finished'),
    LocalList.unplayed => t('暂无收听记录的收藏', 'Favorites without plays'),
    LocalList.familiarSound => t('像你常听的歌', 'Like your repeats'),
    LocalList.segue => t('接着当前歌曲播', 'Continue from now playing'),
  };

  String _description(LocalTaste taste, String? current) => switch (mode) {
    LocalList.request when request == favorites => t(
      '你收藏的本机歌曲',
      'Your local favorites',
    ),
    LocalList.request when custom => t(
      '“$request”的选歌结果',
      'Results for “$request”',
    ),
    LocalList.request => [
      if (taste.favorites.isNotEmpty) t('收藏', 'favorites'),
      if (taste.hasChosenPlays) t('常听的歌', 'listening history'),
      if (taste.notes.isNotEmpty || taste.votes.isNotEmpty)
        t('偏好', 'preferences'),
    ].join(languageOf(context) == AppLanguage.english ? ', ' : '、'),
    LocalList.repeats => t('近 7 天听过至少两次的歌', 'Played at least twice in 7 days'),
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
      current == null
          ? _name(mode)
          : t('从《$current》接着播', 'Continue from $current'),
  };

  Widget _header(bool narrow, int total) {
    final p = context.palette;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.embedded ? 'XL Sense' : t('从曲库选歌', 'Local picks'),
                style: TextStyle(
                  color: p.ink,
                  fontSize: widget.embedded ? 24 : 19,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.4,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (!narrow || widget.embedded)
                Text(
                  t('本机曲库 · $total 首', 'Local library · $total tracks'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.muted, fontSize: 12),
                ),
            ],
          ),
        ),
        if (widget.memory != null)
          if (narrow)
            IconButton(
              tooltip: t('音乐记忆', 'Music memory'),
              onPressed: widget.memory,
              icon: const Icon(Icons.history_rounded, size: 19),
            )
          else
            TextButton.icon(
              style: actionButtonStyle,
              onPressed: widget.memory,
              icon: const Icon(Icons.history_rounded, size: 17),
              label: Text(t('音乐记忆', 'Music memory')),
            ),
        if (widget.embedded)
          OutlinedButton.icon(
            style: actionButtonStyle,
            onPressed: widget.onExit,
            icon: const Icon(Icons.swap_horiz_rounded, size: 17),
            label: Text(widget.otherSource ?? t('更多推荐', 'More mixes')),
          )
        else
          IconButton(
            tooltip: t('关闭', 'Close'),
            onPressed: widget.onExit,
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
      ],
    );
  }

  Widget _search(bool narrow) => Row(
    spacing: 10,
    children: [
      Expanded(
        child: TextField(
          controller: input,
          maxLength: 180,
          onSubmitted: run,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            counterText: '',
            hintText: narrow
                ? t('试试“收藏里的慢歌”', 'Try “slow favorites”')
                : t(
                    '想听什么？试试“收藏里的慢歌，不要现场版”',
                    'Try “slow favorites without live versions”',
                  ),
            hintMaxLines: 1,
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: ValueListenableBuilder(
              valueListenable: input,
              builder: (context, value, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (value.text.isNotEmpty)
                    IconButton(
                      tooltip: t('清空并返回推荐', 'Clear and show picks'),
                      onPressed: () => run(''),
                      icon: const Icon(Icons.clear_rounded, size: 17),
                    ),
                  IconButton(
                    tooltip: t('按要求选歌', 'Find songs'),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 19),
                    onPressed: () => run(input.text),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      if (narrow)
        IconButton(
          tooltip: t('找相似的歌', 'Find similar'),
          onPressed: () => showLocalAudio(context, widget.store),
          icon: const Icon(Icons.graphic_eq_rounded),
        )
      else
        LocalAudioButton(store: widget.store),
    ],
  );

  Widget _filters(double width) {
    final p = context.palette;
    final full =
        width >= (languageOf(context) == AppLanguage.english ? 530 : 440);
    final small =
        width < (languageOf(context) == AppLanguage.english ? 390 : 340);
    final main = [
      LocalList.request,
      if (!small) LocalList.repeats,
      if (full) LocalList.treasures,
    ];
    final more = LocalList.values.where((m) => !main.contains(m));
    final isMore = more.contains(mode);
    Widget tab(String title, bool selected, VoidCallback tap) => Semantics(
      selected: selected,
      child: TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 34),
          fixedSize: const Size.fromHeight(34),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          foregroundColor: selected ? p.accentInk : p.muted,
          backgroundColor: selected ? p.accentSoft : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        onPressed: tap,
        child: Text(title, style: const TextStyle(fontSize: 13)),
      ),
    );
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        tab(_name(LocalList.request), forYou, () => run('')),
        tab(favorites, request == favorites, () => run(favorites)),
        for (final item in main.skip(1))
          tab(_name(item), mode == item, () => _switch(item)),
        PopupMenuButton<LocalList>(
          tooltip: t('更多选歌方式', 'More ways to listen'),
          position: PopupMenuPosition.under,
          onSelected: _switch,
          itemBuilder: (context) => [
            for (final item in more)
              PopupMenuItem(
                value: item,
                child: Text(
                  _name(item),
                  style: TextStyle(color: item == mode ? p.accentInk : p.ink),
                ),
              ),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(
              color: isMore ? p.accentSoft : null,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t('更多', 'More'),
                  style: TextStyle(
                    color: isMore ? p.accentInk : p.muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: isMore ? p.accentInk : p.muted,
                  size: 16,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _saved() => SizedBox(
    height: 42,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: saved.length,
      separatorBuilder: (_, _) => const SizedBox(width: 6),
      itemBuilder: (context, i) {
        final s = saved[i];
        return InputChip(
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          selected: custom && request == s,
          onPressed: () => run(s),
          deleteButtonTooltipMessage: t(
            '移除这条选歌条件',
            'Remove this saved request',
          ),
          onDeleted: writing ? null : () => _save(s),
        );
      },
    ),
  );

  Widget _empty(LocalTaste taste, LocalAudioIndex index, bool needsSound) {
    final current = widget.store.deck.current;
    final noHistory =
        (!custom && !chain && !forYou || needsLocalHistory(request)) &&
        !taste.learning;
    final unsupported = custom && unsupportedLocalRequest(request);
    final missing =
        chain ||
        (custom &&
            parseSenseIntent(request).mode == SenseMode.similar &&
            !request.contains('《'));
    final wait = needsSound && index.incomplete && !index.error;
    final (title, detail) = switch (true) {
      _ when index.tracks.isEmpty => (
        t('本机曲库还没有歌', 'No local music yet'),
        t('在曲库里添加歌曲，就能在这里选歌。', 'Add songs to your library to start.'),
      ),
      _ when noHistory => (
        t('已暂停学习听歌习惯', 'Listening history is off'),
        t(
          '这组歌需要收听记录。你也可以直接听收藏。',
          'This mix needs listening history. You can still play favorites.',
        ),
      ),
      _ when unsupported => (
        t('本机暂时不能按这个条件找歌', 'This filter isn’t available offline'),
        t('可以试试歌手、歌名、快慢或收藏。', 'Try an artist, title, tempo or favorites.'),
      ),
      _
          when (mode == LocalList.unplayed || request == favorites) &&
              taste.favorites.isEmpty =>
        (
          t('还没有本机收藏', 'No local favorites yet'),
          t('给喜欢的歌点一下爱心，就能在这里找到。', 'Tap the heart on a song to find it here.'),
        ),
      _
          when missing &&
              (current == null ||
                  !index.tracks.any((s) => s.path == current.path)) =>
        (
          t('先播放一首本机歌曲', 'Play a local song first'),
          t('也可以点“找相似的歌”，直接选一首作参考。', 'Or pick a reference with Find similar.'),
        ),
      _ when mode == LocalList.familiarSound && !taste.hasChosenPlays => (
        t('还不知道你常听哪首', 'No repeat picks yet'),
        t(
          '主动点播同一首歌两天后，就可以用它来找相似的歌。',
          'Pick the same song on different days to find more like it.',
        ),
      ),
      _ when wait => (
        index.paused
            ? t('继续分析就能按声音选歌', 'Resume to match by sound')
            : t('正在本机找匹配的歌…', 'Matching local songs…'),
        t('按歌名、歌手和收藏选歌不用等待。', 'Title, artist and favorite filters are ready.'),
      ),
      _ when needsSound && index.error => (
        t('暂时无法按声音选歌', 'Sound matching unavailable'),
        t('可以重试，或先听听本机收藏。', 'Try again, or play your favorites.'),
      ),
      _ when forYou => (
        t('没有符合偏好设置的歌', 'Nothing matches your preferences'),
        t(
          '可以在音乐记忆里查看排除的歌手和风格。',
          'Review excluded artists and styles in Music memory.',
        ),
      ),
      _ when custom => (
        t('没找到符合要求的歌', 'No matching songs'),
        t('试试歌名、歌手，或者减少一个条件。', 'Try a title, artist or fewer filters.'),
      ),
      _ when mode == LocalList.familiarSound => (
        t('没找到听感接近的歌', 'No similar tracks yet'),
        t('试试“找相似的歌”，换一首作参考。', 'Try another song with Find similar.'),
      ),
      _ when chain => (
        t('暂时没法接着这首歌选', 'No suitable tracks to follow this one'),
        t('试试另一首本机歌曲。', 'Try another local track.'),
      ),
      _ => (t('暂时没有这样的歌', 'No matches yet'), _description(taste, null)),
    };
    return LocalEmpty(
      title: title,
      detail: detail,
      action: forYou || noHistory && widget.memory != null
          ? widget.memory == null
                ? null
                : OutlinedButton(
                    onPressed: widget.memory,
                    child: Text(t('音乐记忆', 'Music memory')),
                  )
          : OutlinedButton(
              onPressed: () => run(''),
              child: Text(t('看看为你推荐', 'See your picks')),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final index = widget.store.audio!;
    final deck = widget.store.deck;
    final needsSound =
        chain ||
        mode == LocalList.familiarSound ||
        custom && usesLocalSound(request);
    return ListenableBuilder(
      listenable: Listenable.merge([index, deck]),
      builder: (context, _) {
        final taste = _taste ??=
            index.readTaste?.call() ??
            LocalTaste(
              tracks: index.tracks,
              labels: (_) => [],
              favorites: widget.store.favorites.map((s) => s.path).toSet(),
              votes: {},
              events: [],
              notes: [],
              rules: [],
              now: DateTime.now(),
              learning: false,
            );
        final current = deck.current;
        final english = languageOf(context) == AppLanguage.english;
        // A transport redraw, an edited field or a background scan must not
        // re-rank the visible list. Only sound-based filters need live vectors.
        final key = (
          taste,
          index.generation,
          mode,
          request,
          flow,
          variation,
          english,
          needsSound ? current?.path : null,
          needsSound ? index.ready : null,
          forYou && !index.incomplete,
        );
        if (_mixKey != key) {
          _cache = localMix(
            tracks: index.tracks,
            taste: taste,
            vector: index.vector,
            mode: mode,
            request: request,
            current: current,
            flow: flow,
            variation: variation,
            previousWorks: previousWorks,
            english: english,
          );
          _mixKey = key;
        }
        final songs = _cache;
        final description = _description(taste, current?.title);
        final summary = forYou
            ? description.isEmpty
                  ? !taste.learning && widget.memory != null
                        ? t(
                            '先从曲库挑几首，开启音乐记忆后会参考你常听的歌',
                            'Turn on Music memory to include your listening history',
                          )
                        : t('先从你的曲库挑几首', 'Picks from your library')
                  : t('参考了你的$description', 'Based on your $description')
            : description;
        void play([int? i]) => guard(context, () async {
          final items = songs.map((s) => s.track).toList();
          if (chain && i == null) {
            await deck.queueLocalMix(current!, items);
            if (context.mounted && widget.embedded) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(t('已加入接下来播放', 'Added to play next'))),
              );
            }
          } else {
            await deck.openRecommendations(
              items,
              i ?? 0,
              pickedTrack: i != null,
              scene: custom ? parseSenseIntent(request).scene : '',
            );
          }
          if (mounted && !widget.embedded) widget.onExit();
        });
        void refresh() {
          _top();
          setState(() {
            previousWorks = {for (final s in songs) senseWork(s.track.title)};
            variation++;
          });
        }

        return LayoutBuilder(
          builder: (context, box) {
            final narrow = box.maxWidth < 530;
            final low = box.maxHeight < 460;
            final canVary = forYou && songs.length > 1;
            final swap = index.tracks.length > songs.length
                ? t('换一批', 'New picks')
                : t('换个顺序', 'Shuffle');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(narrow, index.tracks.length),
                SizedBox(height: low ? 6 : 14),
                _search(narrow),
                SizedBox(height: low ? 6 : 12),
                _filters(box.maxWidth),
                if (saved.isNotEmpty) _saved(),
                SizedBox(height: low ? 4 : 10),
                Divider(height: 1, color: p.line),
                Expanded(
                  child: CustomScrollView(
                    controller: scroll,
                    slivers: [
                      if (chain)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Wrap(
                              spacing: 6,
                              children: [
                                for (final f in LocalFlow.values)
                                  ChoiceChip(
                                    label: Text(
                                      [
                                        t('自然衔接', 'Smooth'),
                                        t('逐渐加快', 'Speed up'),
                                        t('逐渐放慢', 'Slow down'),
                                      ][f.index],
                                    ),
                                    selected: f == flow,
                                    onSelected: (_) => setState(() => flow = f),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      if (songs.isNotEmpty ||
                          custom && !unsupportedLocalRequest(request))
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: low ? 5 : 10,
                            ),
                            child: Row(
                              spacing: 6,
                              children: [
                                Expanded(
                                  child: Text(
                                    summary,
                                    style: TextStyle(
                                      color: p.muted,
                                      fontSize: 13,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (custom &&
                                    request != favorites &&
                                    !saved.contains(request) &&
                                    !unsupportedLocalRequest(request))
                                  IconButton(
                                    tooltip: t(
                                      '保存条件，下次自动更新歌曲',
                                      'Save filter, refresh songs on open',
                                    ),
                                    onPressed: writing || !loaded
                                        ? null
                                        : () => _save(request),
                                    icon: const Icon(
                                      Icons.playlist_add_rounded,
                                      size: 21,
                                    ),
                                  ),
                                if (canVary)
                                  if (narrow)
                                    IconButton(
                                      tooltip: swap,
                                      onPressed: refresh,
                                      icon: const Icon(
                                        Icons.shuffle_rounded,
                                        size: 18,
                                      ),
                                    )
                                  else
                                    TextButton.icon(
                                      style: actionButtonStyle,
                                      onPressed: refresh,
                                      icon: const Icon(
                                        Icons.shuffle_rounded,
                                        size: 17,
                                      ),
                                      label: Text(swap),
                                    ),
                                if (songs.isNotEmpty)
                                  FilledButton.icon(
                                    style: actionButtonStyle,
                                    onPressed: () => play(),
                                    icon: Icon(
                                      chain
                                          ? Icons.queue_music_rounded
                                          : Icons.play_arrow_rounded,
                                      size: 18,
                                    ),
                                    label: Text(
                                      chain
                                          ? t('接着播', 'Play next')
                                          : t(
                                              '播放 ${songs.length} 首',
                                              'Play ${songs.length}',
                                            ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      if (songs.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: _empty(taste, index, needsSound),
                        )
                      else
                        SliverList.builder(
                          itemCount: songs.length,
                          itemBuilder: (context, i) {
                            final s = songs[i];
                            return LocalTrackRow(
                              key: ValueKey(s.track.path),
                              store: widget.store,
                              track: s.track,
                              reason: s.reason,
                              current: current?.path == s.track.path,
                              onTap: () => play(i),
                            );
                          },
                        ),
                    ],
                  ),
                ),
                if (needsSound) LocalAnalysisStatus(index: index),
              ],
            );
          },
        );
      },
    );
  }
}
