import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../desktop_platform.dart';
import '../accounts.dart' show AccountOperation;
import '../account_ui.dart' show localizedPlatformName;
import '../ai/ai_connections.dart' show AiConnections, AiException, AiProvider;
import '../app_language.dart';
import '../cloud_collection_art.dart';
import '../design.dart';
import '../motion.dart';
import '../local_mix_ui.dart';
import '../local_audio_ui.dart' show LocalEmpty;
import '../local_mix.dart' show localTempoTrend;
import '../music_row_ui.dart';
import '../playback_popover.dart';
import '../settings_group.dart';
import '../track_art.dart';
import '../unified_music.dart';
import 'budget.dart';
import 'controller.dart';
import 'inspector.dart';
import 'journal.dart';
import 'learning_card.dart';
import 'models.dart';
import 'profile.dart';
import 'portrait_axes.dart';
import 'progress_ui.dart';
import 'recommend.dart';

part 'desktop_page.dart';
part 'axes_ui.dart';
part 'daily_ui.dart';
part 'listening_ui.dart';
part 'interactions_ui.dart';
part 'dialogs.dart';
part 'journal_ui.dart';
part 'options_ui.dart';
part 'seed_widgets.dart';

class SensePage extends StatefulWidget {
  const SensePage({required this.controller, this.addMusic, super.key});
  final SenseController controller;
  final Future<void> Function(bool folder)? addMusic;
  @override
  State<SensePage> createState() => _SensePageState.forPlatform();
}

abstract class _SensePageState extends State<SensePage> {
  _SensePageState();
  factory _SensePageState.forPlatform() => hasDesktopWorkspace
      ? _DesktopSensePageState()
      : _StandardSensePageState();

  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _previewStart = GlobalKey();
  bool _inputFocused = false;
  bool _short = false;
  bool _typing = false;
  String _started = '';
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    _inputFocus.addListener(_onInputFocus);
  }

  void _onInputFocus() {
    if (_inputFocused != _inputFocus.hasFocus) {
      setState(() => _inputFocused = _inputFocus.hasFocus);
    }
  }

  AiProvider? _dailyPreparing;
  void _startOnce() {
    if (!c.ready) return;
    if (c.daily.recipient.isNotEmpty &&
        c.learning &&
        c.budget.enabled &&
        c.dailyNeedsPreparation) {
      final service = c.ai!;
      if (service.busy != null || c.busy) return;
      final provider = service.selected;
      if (_dailyPreparing != provider) {
        _dailyPreparing = provider;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted ||
              !c.dailyNeedsPreparation ||
              c.busy ||
              service.selected != provider ||
              c.daily.recipient.isEmpty ||
              !c.learning ||
              !c.budget.enabled) {
            if (_dailyPreparing == provider) _dailyPreparing = null;
            return;
          }
          try {
            await c.prepareDailyTarget();
          } on AiException catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(t(e.message, e.english))));
            }
          } finally {
            if (mounted) setState(() {});
          }
        });
        return;
      }
    }
    final now = DateTime.now();
    _midnight ??= Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        _midnight = null;
        if (mounted) setState(() {});
      },
    );
    final key = c.canDaily
        ? '${now.year}-${now.month}-${now.day}-${c.daily.personalized}-${c.sourceRevision}'
        : 'memory-${now.year}-${now.month}-${now.day}-${c.sourceRevision}-${c.daily.memoryPlatforms}-${c.daily.memorySearch}';
    if (_started == key || c.busy) return;
    _started = key;
    // Navigating back to the same preview must not re-send artist searches.
    if (!c.canDaily && c.currentMemoryMix) return;
    if ((!c.canDaily &&
            !c.showingDaily &&
            !c.showingMemoryMix &&
            (c.generated || c.notice != null)) ||
        _typing) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || c.busy || _started != key || _input.text.isNotEmpty) {
        return;
      }
      c.generate(template: const SenseIntent(), automatic: true);
    });
  }

  void _requestChanged(String text) {
    final typing = text.trim().isNotEmpty;
    if (typing != _typing) setState(() => _typing = typing);
  }

  bool _preparing = false;
  bool _manualOptionsPicked = false;
  SenseTarget? _approvedMixTarget, _approvedEditorTarget;
  bool _ai = true,
      _search = hasDesktopWorkspace,
      _refresh = false,
      _radio = false;
  SenseController get c => widget.controller;

  Widget trackTitle(MusicRow row, bool active) {
    final platform = row is CloudMusicRow ? row.source.platform : null;
    final p = context.palette;
    return MusicTrackTitle(
      title: row.title,
      color: active ? p.accentInk : p.ink,
      platform: platform,
      sourceLabel: musicPlatformName(platform),
    );
  }

  Widget playingIndicator() => LiveEqGlyph(
    playing: c.deck.playing,
    position: c.deck.position,
    color: context.palette.accent,
    size: 14,
  );
  bool get _aiAvailable => c.hasModel && c.budget.enabled;
  String t(String zh, String en) => tr(context, zh, en);

  @override
  void dispose() {
    _midnight?.cancel();
    _inputFocus
      ..removeListener(_onInputFocus)
      ..dispose();
    _input.dispose();
    super.dispose();
  }

  Future<bool> _approve(List<String> terms, List<String> platforms) async {
    if (!mounted) return false;
    return _confirm(
      context,
      t('在平台曲库找歌', 'Search music catalogs'),
      '${t('将以下关键词发给 ${platforms.join('、')}。跳过后只用已载入的歌曲。', 'Send these keywords to ${platforms.join(', ')}. Skip to use loaded tracks only.')}\n\n'
      '${terms.join('  ·  ')}\n\n'
      '${t('允许后，选中「联网找歌」时会直接搜索已连接的平台。可在「音乐记忆」中关闭。', 'When Search catalogs is selected, XL Sense will search connected platforms without asking again. Change this in Music memory.')}',
      t('始终允许搜索', 'Always allow'),
      skip: true,
    );
  }

  String _usage(SenseRun run) {
    if (run.memoryMix case final mix?) {
      final matched = c.results
          .where((p) => mix.origins[p.id] == MemoryOrigin.artist)
          .length;
      final lists = c.results
          .where(
            (p) => switch (mix.origins[p.id]) {
              MemoryOrigin.personalized ||
              MemoryOrigin.playlist ||
              MemoryOrigin.library => true,
              _ => false,
            },
          )
          .length;
      return [
        t('本机选歌', 'On device'),
        if (matched > 0) t('按歌手找到 $matched 首', '$matched by artist'),
        if (lists > 0) t('平台歌单 $lists 首', '$lists from playlists'),
        if (mix.duplicateDaily > 0) t('已避开平台日推', 'Skipped loaded daily picks'),
        '0 tokens',
      ].join(' · ');
    }
    if (run.fallback && run.tokens > 0) {
      return '${run.model ?? "AI"} · ${t("本次 AI 用量", "AI usage")} ${run.estimated ? "≈" : ""}${run.tokens} tokens';
    }
    final source = run.fallback || (run.model == null && !c.showingDaily)
        ? t('本地推荐', 'On device')
        : run.model ?? t('今日推荐缓存', 'Cached daily mix');
    final memory = run.personalizedDaily
        ? t('已结合音乐记忆 · ', 'Music memory · ')
        : '';
    return '$memory$source · ${t('本次', 'This mix')} ${run.estimated ? '≈' : ''}${run.tokens} tokens';
  }

  Future<void> _submit() {
    // The default switches in the composer belong to typed requests.
    // Shuffling an on-device mix should not start a paid AI session.
    if (!_typing &&
        c.showingMemoryMix &&
        !c.canDaily &&
        !_manualOptionsPicked &&
        !_refresh) {
      FocusScope.of(context).unfocus();
      return guard(context, c.refreshDailyMix);
    }
    if (!_typing &&
        c.results.isNotEmpty &&
        c.savedName == null &&
        (!c.connected || !_search || c.previewRun?.terms.isNotEmpty == true) &&
        !_refresh) {
      return _preview(c.intent, true);
    }
    return _preview();
  }

  Future<void> _preview([SenseIntent? template, bool remix = false]) async {
    if (c.busy || !c.ready) return;
    FocusScope.of(context).unfocus();
    final prior = c.activity;
    final repeatRequest =
        remix &&
        prior != null &&
        !prior.similarShortcut &&
        !prior.discoverShortcut &&
        _ai &&
        _aiAvailable;
    final interpret = repeatRequest || (template == null && _typing);
    SenseTarget? mixTarget;
    final editor =
        hasDesktopWorkspace &&
        (interpret ||
            template?.mode == SenseMode.similar ||
            template?.mode == SenseMode.discover &&
                _search &&
                c.canSearchPlatforms);
    final initialText = _input.text.trim();
    final request = repeatRequest ? prior.request : initialText;
    if ((editor || !interpret) && _ai && _aiAvailable) {
      if (_preparing) return;
      final ai = c.ai!;
      final provider = ai.selected;
      if (hasDesktopWorkspace && ai.state(provider).model.isEmpty) {
        // Cold start restores only the configured flag. Resolve the actual
        // endpoint and model before asking for consent and pinning the target.
        _preparing = true;
        try {
          await ai.prepare(provider);
          if (provider == AiProvider.chatgpt &&
              ai.state(provider).configured &&
              ai.state(provider).model.isEmpty) {
            await ai.refreshModels();
          }
          if (!ai.state(provider).configured ||
              ai.state(provider).model.isEmpty) {
            throw AiException.needsSetup;
          }
        } on AiException catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(t(e.message, e.english))));
          }
          return;
        } finally {
          _preparing = false;
        }
        if (!mounted ||
            c.busy ||
            ai.selected != provider ||
            !_aiAvailable ||
            _input.text.trim() != initialText) {
          return;
        }
      }
      final target = senseTarget(ai);
      if ((editor ? _approvedEditorTarget : _approvedMixTarget) != target) {
        final model = target.model.trim();
        final provider = target.provider.label;
        final service = model.isEmpty
            ? provider
            : t('$provider（$model）', '$provider ($model)');
        final approved = await _confirm(
          context,
          editor
              ? t('根据你的要求和音乐记忆推荐', 'Personalize song requests')
              : t('用音乐记忆选歌', 'Pick songs with music memory'),
          t(
            editor
                ? '本次打开 XL Sense 期间，$service 会根据你的要求和音乐记忆选歌，并说明理由。\n\n'
                      '发送内容包括你的要求、相似推荐的当前歌名和歌手、画像、偏好及互动回答、曲库标签汇总、收藏与近 7 天收听示例，以及候选歌名和歌手。联网找歌只用歌名和歌手。\n\n'
                      '不限额度时会发送全部符合条件的收藏、近 7 天收听及本地选歌候选，曲库较大时会分批提炼。每次请求都会消耗 token。'
                : '本次打开 XL Sense 期间，快捷选歌和换一批会把音乐画像、偏好及互动回答、曲库标签汇总、候选歌名和歌手、收藏与收听概况及参考歌曲发给 $service，消耗 token。可在选歌选项中关闭。',
            editor
                ? 'For this visit, share your request, current track for similarity, profile, preferences and learning answers, library tag summary, sample favorites, recent listening and candidate credits with $service.\n\nUnlimited mode includes all eligible favorites, recent plays and local candidates, in batches if needed. Each call uses tokens. Catalogs receive only artist and title.'
                : 'For this visit, quick picks and new mixes share your music profile, preferences and learning answers, library tag summary, candidate titles and artists, favorite and listening summaries, and reference songs with $service. This uses tokens. Turn it off in Mix options.',
          ),
          t('允许并选歌', 'Allow and pick'),
        );
        if (!mounted ||
            !approved ||
            c.busy ||
            !_aiAvailable ||
            senseTarget(c.ai!) != target) {
          return;
        }
        if (editor) {
          if (_input.text.trim() != initialText) return;
          _approvedEditorTarget = target;
        } else {
          _approvedMixTarget = target;
        }
      }
      mixTarget = target;
    }
    _manualOptionsPicked = false;
    final previous = c.results;
    await c.generate(
      remix: remix,
      text: interpret ? request : '',
      template: interpret ? null : template ?? const SenseIntent(),
      mixTarget: mixTarget,
      useAi: _ai && _aiAvailable && interpret,
      refresh: !remix && _refresh && c.connected,
      search: (!remix || editor) && c.connected && _search ? _approve : null,
    );
    if (!mounted ||
        (hasDesktopWorkspace && c.activity != null) ||
        !_short ||
        identical(previous, c.results) ||
        c.results.isEmpty) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final start = _previewStart.currentContext;
      if (!mounted || start == null || c.busy) return;
      Scrollable.ensureVisible(
        start,
        duration: Motion.duration(context, Motion.smooth),
        curve: Motion.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        c,
        c.deck,
        c.store,
        c.journal,
        c.book,
        c.memory,
        c.budget,
        c.ai,
      ]),
      builder: (context, _) => buildLayout(context),
    );
  }

  Widget buildLayout(BuildContext context);
}

class _StandardSensePageState extends _SensePageState {
  @override
  Widget buildLayout(BuildContext context) {
    final p = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        _startOnce();
        final narrow = box.maxWidth < 540;
        _short = box.maxHeight < 590;
        final ready = c.ready && !c.busy;
        final showRefresh = c.connected && _refresh;
        final showSearch = c.connected && _search;
        final showAi = _ai && _aiAvailable;
        final hasOptions = c.connected || _aiAvailable;
        final hasMemory =
            c.journal.portrait.isNotEmpty ||
            c.journal.entries.isNotEmpty ||
            c.learning;
        final selected = c.results;
        final impact = c.previewRun == null
            ? ''
            : _impact(context, c, c.previewRun!);
        final summary = describeIntent(c.intent, english: c.english);
        final usage = !c.busy && c.savedName == null && c.previewRun != null
            ? _usage(c.previewRun!)
            : '';
        final infoLines = [
          if (summary.isNotEmpty) summary,
          if (!c.busy && c.savedName == null && impact.isNotEmpty) impact,
          if (usage.isNotEmpty) usage,
        ].join('\n');
        final activeSummary = [
          if (showAi) ...[
            _typing ? t('AI 理解', 'Use AI') : t('AI 选歌', 'AI picks'),
            if (c.ai!.selected.label.isNotEmpty) c.ai!.selected.label,
            if (c.ai!.state(c.ai!.selected).model.isNotEmpty)
              c.ai!.state(c.ai!.selected).model,
          ],
          if (showRefresh) t('载入平台歌单', 'Load playlists'),
          if (showSearch) t('联网找歌', 'Search catalogs'),
          if (showAi) t('消耗 token', 'Uses tokens'),
        ].join(' · ');
        final quickModes = <(SenseMode, IconData, String)>[
          if (c.learning &&
              c.memory.events.any(
                (e) =>
                    e.weight > 0 &&
                    (e.reason == 'listen' || e.reason == 'completed'),
              ))
            (SenseMode.resume, Icons.history_rounded, t('最近常听', 'Recent')),
          (SenseMode.discover, Icons.explore_outlined, t('发现新歌', 'Discover')),
          if (c.deck.current != null)
            (SenseMode.similar, Icons.waves_rounded, t('相似歌曲', 'Similar')),
        ];

        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: narrow ? 6 : 16),
                  Row(
                    spacing: 6,
                    children: [
                      Expanded(
                        child: Text(
                          'XL Sense',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: narrow ? 24 : 30,
                            letterSpacing: -1.0,
                            fontWeight: FontWeight.w800,
                            color: p.ink,
                          ),
                        ),
                      ),
                      if (c.book.mixes.isNotEmpty || c.book.recipes.isNotEmpty)
                        IconButton(
                          tooltip: t('保存的歌单和听法', 'Saved mixes and recipes'),
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(36),
                            fixedSize: const Size.square(36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: ready
                              ? () => _saved(context, c, _preview)
                              : null,
                          icon: const Icon(Icons.bookmarks_outlined, size: 20),
                        ),
                      Tooltip(
                        message: t('学习进度与每日推荐', 'Learning and daily mix'),
                        child: TextButton(
                          key: const ValueKey('sense-growth'),
                          onPressed: c.ready
                              ? () => _dailyDialog(context, c)
                              : null,
                          style: TextButton.styleFrom(
                            foregroundColor: p.muted,
                            minimumSize: const Size.square(34),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              const Icon(Icons.insights_rounded, size: 16),
                              if (!narrow)
                                Text(
                                  c.dailyEnabled
                                      ? t('每日 AI 推荐', 'Daily AI mix')
                                      : t('每日推荐', 'Daily mix'),
                                  style: const TextStyle(fontSize: 13),
                                ),
                            ],
                          ),
                        ),
                      ),
                      _MemoryEntryButton(
                        active: hasMemory,
                        narrow: narrow,
                        onPressed: c.ready
                            ? () => _memoryHub(context, c)
                            : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  AnimatedContainer(
                    duration: Motion.duration(context, Motion.fast),
                    curve: Motion.easeOut,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: _inputFocused
                            ? p.accent.withValues(alpha: .76)
                            : p.lineStrong,
                        width: _inputFocused ? 1.4 : 1.0,
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.lerp(
                            p.panel,
                            p.accentSoft,
                            p.isDark ? .26 : .30,
                          )!,
                          p.panel,
                        ],
                      ),
                      boxShadow: [
                        if (_inputFocused)
                          BoxShadow(
                            color: p.accent.withValues(
                              alpha: p.isDark ? .20 : .15,
                            ),
                            blurRadius: 20,
                            spreadRadius: -3,
                          )
                        else
                          BoxShadow(
                            color: p.shadow.withValues(
                              alpha: p.isDark ? .30 : .06,
                            ),
                            blurRadius: 16,
                            spreadRadius: -4,
                            offset: const Offset(0, 5),
                          ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            key: const ValueKey('sense-request'),
                            controller: _input,
                            focusNode: _inputFocus,
                            onChanged: _requestChanged,
                            minLines: 1,
                            maxLines: 3,
                            maxLength: 256,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              suffixIcon: _typing
                                  ? IconButton(
                                      tooltip: t('清空输入', 'Clear request'),
                                      onPressed: () {
                                        _input.clear();
                                        _requestChanged('');
                                      },
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                      ),
                                    )
                                  : null,
                              counterText: '',
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              hintText: t(
                                '想听什么？比如：薛之谦，别放现场版',
                                'What would you like to hear?',
                              ),
                              hintMaxLines: 2,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 10,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            spacing: 8,
                            children: [
                              if (hasOptions)
                                Tooltip(
                                  message: activeSummary.isEmpty
                                      ? t('仅从已有歌曲中选', 'From loaded music only')
                                      : activeSummary,
                                  child: _SenseOptionsButton(
                                    connected: c.connected,
                                    aiAvailable: _aiAvailable,
                                    aiProviderLabel: c.ai?.selected.label,
                                    refresh: _refresh,
                                    search: _search,
                                    ai: _ai && _aiAvailable,
                                    onRefreshChanged: (v) =>
                                        setState(() => _refresh = v),
                                    onSearchChanged: (v) =>
                                        setState(() => _search = v),
                                    onAiChanged: (v) => setState(() => _ai = v),
                                  ),
                                ),
                              const Spacer(),
                              FilledButton(
                                key: const ValueKey('sense-generate'),
                                style: actionButtonStyle,
                                onPressed: ready ? _submit : null,
                                child: Text(
                                  _typing
                                      ? t('按要求选歌', 'Find songs')
                                      : selected.isEmpty
                                      ? t('帮我选歌', 'Pick songs')
                                      : t('换一批', 'New mix'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!_typing)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (mode, icon, label) in quickModes)
                          _QuickSceneChip(
                            key: ValueKey('sense-${mode.name}'),
                            icon: icon,
                            label: label,
                            onPressed: ready
                                ? () => _preview(SenseIntent(mode: mode))
                                : null,
                          ),
                      ],
                    ),
                  SenseSmoothSize(
                    child: c.activity != null
                        ? SenseProgressView(
                            key: ObjectKey(c.activity),
                            activity: c.activity,
                            showRequest: true,
                            collapsibleWhenDone: true,
                            onCancel: c.busy ? c.cancel : null,
                            margin: const EdgeInsets.only(top: 12),
                            retry: () {
                              final activity = c.activity!;
                              if (activity.similarShortcut) {
                                _preview(
                                  const SenseIntent(mode: SenseMode.similar),
                                );
                                return;
                              }
                              _input.text = activity.request;
                              _requestChanged(activity.request);
                              _preview();
                            },
                          )
                        : c.busy
                        ? SenseProgressView(
                            key: ObjectKey(c.selectionProgress),
                            activity: c.selectionProgress,
                            compact: true,
                            fallbackStatus: t('正在选歌…', 'Picking songs…'),
                            onCancel: c.cancel,
                            margin: const EdgeInsets.only(top: 12),
                          )
                        : const SizedBox.shrink(),
                  ),
                  if (c.generated) SizedBox(key: _previewStart, height: 14),
                  if (c.notice case final warning?) _Note(warning),
                  if (c.missing.isNotEmpty) _Note(c.missingSummary),
                  if (!c.busy &&
                      selected.isEmpty &&
                      (c.generated || c.notice != null)) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (c.connected && !_search && _typing)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.travel_explore_rounded),
                            label: Text(t('去平台找歌', 'Search catalogs')),
                            onPressed: () {
                              setState(() => _search = true);
                              _preview();
                            },
                          ),
                        if (c.connected && !_refresh)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.cloud_download_outlined),
                            label: Text(
                              t('载入平台歌单后再选', 'Load playlists and retry'),
                            ),
                            onPressed: () {
                              setState(() => _refresh = true);
                              _preview();
                            },
                          ),
                        if (_typing ||
                            c.generated && c.intent.mode != SenseMode.auto)
                          TextButton(
                            onPressed: () {
                              _input.clear();
                              _requestChanged('');
                              _preview(const SenseIntent());
                            },
                            child: Text(t('不限条件，帮我选', 'Start fresh')),
                          ),
                      ],
                    ),
                  ],
                  if (selected.isNotEmpty) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  '${c.savedName ?? (c.showingDaily ? t('今日 AI 推荐', 'Daily AI mix') : t('推荐预览', 'Your mix'))}  ·  ${selected.length}',
                                  style: TextStyle(
                                    color: p.ink,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 19,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (infoLines.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                Tooltip(
                                  message: infoLines,
                                  child: IconButton(
                                    key: const ValueKey('sense-mix-details'),
                                    onPressed: () =>
                                        showSenseInspector(context, c),
                                    style: IconButton.styleFrom(
                                      foregroundColor: p.subtle,
                                      minimumSize: const Size.square(28),
                                      fixedSize: const Size.square(28),
                                      padding: EdgeInsets.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    icon: const Icon(
                                      Icons.info_outline_rounded,
                                      size: 16,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (c.canRemember)
                          IconButton(
                            icon: const Icon(Icons.push_pin_outlined, size: 18),
                            tooltip: t('记住排除条件', 'Remember exclusions'),
                            onPressed: ready
                                ? () => _remember(context, c)
                                : null,
                          ),
                        if (c.savedName == null &&
                            _typing &&
                            summary.isNotEmpty)
                          IconButton(
                            icon: const Icon(Icons.shuffle_rounded),
                            tooltip: t('换一批', 'Remix'),
                            onPressed: ready
                                ? () => _preview(c.intent, true)
                                : null,
                          ),
                        if (c.savedName == null)
                          IconButton(
                            icon: const Icon(Icons.bookmark_add_outlined),
                            tooltip: t('保存听法', 'Save recipe'),
                            onPressed: ready
                                ? () => _save(context, c, recipe: true)
                                : null,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          style: actionButtonStyle,
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(t('播放全部', 'Play all')),
                          onPressed: ready
                              ? () => guard(
                                  context,
                                  () => c.play(continuous: _radio),
                                )
                              : null,
                        ),
                        if (c.deck.current != null)
                          OutlinedButton.icon(
                            style: actionButtonStyle,
                            icon: const Icon(Icons.playlist_add_rounded),
                            label: Text(t('追加队列', 'Append')),
                            onPressed: ready
                                ? () => guard(context, c.append)
                                : null,
                          ),
                        OutlinedButton.icon(
                          style: actionButtonStyle,
                          icon: const Icon(
                            Icons.library_add_outlined,
                            size: 17,
                          ),
                          label: Text(t('保存歌单', 'Save mix')),
                          onPressed: ready ? () => _save(context, c) : null,
                        ),
                        Tooltip(
                          message: t(
                            '顺序播放，剩余 3 首时自动补歌；手动改队列即停止。',
                            'Plays sequentially and adds local tracks with 3 left. Stops on queue edits.',
                          ),
                          child: _Option(
                            label: t('智能续播', 'Auto-fill'),
                            icon: Icons.all_inclusive_rounded,
                            selected: _radio,
                            onChanged: (v) => setState(() => _radio = v),
                          ),
                        ),
                      ],
                    ),
                    SenseQueueBar(controller: c),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
            SliverAnimatedOpacity(
              opacity: c.busy ? .45 : 1.0,
              duration: Motion.duration(context, Motion.normal),
              curve: Motion.easeOut,
              sliver: SliverList.builder(
                itemCount: selected.length,
                itemBuilder: (context, index) {
                  final item = selected[index];
                  final row = item.row;
                  final local = row is LocalMusicRow;
                  final active = c.player.matchesRow(row, c.deck.current);
                  return StaggeredEntrance(
                    key: ValueKey(item.id),
                    index: index,
                    offsetY: 10,
                    duration: Motion.normal,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: MusicRowSurface(
                        onTap: ready
                            ? () => guard(
                                context,
                                () => c.play(index: index, continuous: _radio),
                              )
                            : null,
                        builder: (hovered, focused) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: musicRowDecoration(
                            p,
                            hovered,
                            focused,
                            active: active,
                          ),
                          child: Row(
                            children: [
                              AnimatedScale(
                                scale: hovered && !Motion.reduced(context)
                                    ? 1.045
                                    : 1.0,
                                duration: Motion.duration(
                                  context,
                                  hovered ? Motion.fast : Motion.release,
                                ),
                                curve: hovered
                                    ? Motion.springSoft
                                    : Motion.easeOut,
                                child: switch (row) {
                                  LocalMusicRow(:final track) => TrackArt(
                                    track: track,
                                    size: 42,
                                  ),
                                  CloudMusicRow(:final source, :final item) =>
                                    CloudPlaylistArt(
                                      seed: row.key.hashCode,
                                      platform: source.platform,
                                      coverUrl: item.coverUrl,
                                      isWeb: source.web,
                                      size: 42,
                                    ),
                                },
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    trackTitle(row, active),
                                    const SizedBox(height: 2),
                                    if (c.savedName != null)
                                      Text(
                                        row.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: p.muted,
                                          fontSize: 12,
                                        ),
                                      )
                                    else
                                      Tooltip(
                                        message: t(
                                          '查看推荐理由，调整偏好',
                                          'Why this song? Adjust preferences',
                                        ),
                                        child: InkWell(
                                          key: ValueKey('sense-why-${item.id}'),
                                          onTap: ready
                                              ? () => guard(
                                                  context,
                                                  () => _why(context, c, item),
                                                )
                                              : null,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 3,
                                            ),
                                            child: Text.rich(
                                              TextSpan(
                                                children: [
                                                  if (row.artist.isNotEmpty)
                                                    TextSpan(
                                                      text:
                                                          '${row.artist}  ·  ',
                                                    ),
                                                  TextSpan(
                                                    text: '${item.reason}  ›',
                                                    style: TextStyle(
                                                      color: hovered
                                                          ? p.accentInk
                                                          : p.muted,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              maxLines: narrow ? 2 : 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: p.muted,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (active) playingIndicator(),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (local)
                                    IconButton(
                                      tooltip: t('编辑标签', 'Edit tags'),
                                      icon: const Icon(
                                        Icons.sell_outlined,
                                        size: 18,
                                      ),
                                      onPressed: ready
                                          ? () => _editTags(context, c, row)
                                          : null,
                                    ),
                                  IconButton(
                                    tooltip: t('从预览移除', 'Remove from preview'),
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 19,
                                    ),
                                    onPressed: ready
                                        ? () => c.remove(item.id)
                                        : null,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 36)),
          ],
        );
      },
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onChanged,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      toggled: selected,
      child: TextButton.icon(
        onPressed: () => onChanged(!selected),
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          animationDuration: Motion.duration(context, Motion.normal),
          foregroundColor: selected ? p.accentInk : p.muted,
          backgroundColor: selected ? p.accentSoft : Colors.transparent,
        ),
        icon: Icon(selected ? Icons.check_rounded : icon, size: 16),
        label: Text(label),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      text,
      style: TextStyle(color: context.palette.muted, fontSize: 13),
    ),
  );
}

class SenseQueueBar extends StatelessWidget {
  const SenseQueueBar({required this.controller, super.key});
  final SenseController controller;
  @override
  Widget build(BuildContext context) {
    final c = controller;
    final p = context.palette;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (!c.radio && !c.canUndo) return const SizedBox.shrink();
        return Row(
          children: [
            Icon(Icons.graphic_eq_rounded, size: 18, color: p.accentInk),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                c.radioHint ??
                    (c.radio
                        ? tr(context, '智能续播中', 'Auto-fill on')
                        : tr(context, '已追加推荐', 'Mix appended')),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.accentInk),
              ),
            ),
            if (c.canUndo)
              IconButton(
                tooltip: tr(context, '撤销追加', 'Undo append'),
                onPressed: () => guard(context, c.undo),
                icon: const Icon(Icons.undo_rounded, size: 18),
              ),
            if (c.radio)
              TextButton(
                onPressed: c.stopRadio,
                child: Text(tr(context, '结束续播', 'Stop auto-fill')),
              ),
          ],
        );
      },
    );
  }
}
