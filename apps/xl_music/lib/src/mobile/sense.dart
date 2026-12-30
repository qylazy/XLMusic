import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../account_ui.dart' show AccountPlatformIcon;
import '../ai/ai_connections.dart' show AiException, AiProvider;
import '../app_language.dart';
import '../desktop_platform.dart';
import '../sense/budget.dart';
import '../sense/catalog.dart' show SenseCatalog;
import '../sense/controller.dart';
import '../sense/recommend.dart';
import '../unified_music.dart';
import 'neon.dart';
import 'sense_inspector.dart';
import 'sense_local.dart';
import 'sense_memory.dart';
import 'sense_shared.dart';
import 'sense_sheets.dart';

export 'sense_inspector.dart'
    show MobileSenseInspectorPage, openMobileSenseInspector;
export 'sense_local.dart'
    show MobileLocalAnalysisCard, MobileLocalSenseView, showMobileLocalSimilar;
export 'sense_memory.dart'
    show
        MobileSenseMemoryPage,
        MobileSensePortraitPage,
        openMobileSenseMemory,
        openMobileSensePortrait,
        showMobileEditAxisSheet,
        showMobileEditNoteSheet,
        showMobileMemoryFilesSheet;
export 'sense_shared.dart'
    show MobileSenseLearningCard, MobileSenseProgressCard, MobileSenseQueueBar;
export 'sense_sheets.dart'
    show
        MobileSenseDailyPage,
        MobileSensePrivacyPage,
        openMobileSenseDaily,
        openMobileSensePrivacy,
        showMobileAiUsageSheet,
        showMobileSaveMixSheet,
        showMobileSavedBookSheet,
        showMobileSenseOptionsSheet,
        showMobileTagEditorSheet,
        showMobileWhySheet;

/// Full Android mobile XL Sense tab page designed for [NeonAppScaffold].
///
/// Covers all macOS XL Sense capabilities with mobile-native navigation,
/// bottom sheets, and [NeonDockInset] clearance:
/// - Empty-library onboarding with folder/file import and account linking
/// - Seamless switch between Local Picks (with sound similarity & tempo segue)
///   and Mixed / AI Picks (natural language prompts, platform search, and daily
///   recommendations)
/// - Real authorization/consent flows, live AI progress & cancellation, track
///   recommendation reasons & preference feedback, dynamic Auto-fill radio,
///   saved mixes/recipes, Daily Mix & readiness, Music Memory Center with
///   conversational portrait editing, Interactive Q&A, AI token budget, and the
///   offline 4-tab Learning Inspector.
class MobileSensePage extends StatefulWidget {
  const MobileSensePage({
    required this.controller,
    this.active = true,
    this.entrance = kAlwaysCompleteAnimation,
    required this.addMusic,
    required this.onAiSettings,
    required this.onAccounts,
    super.key,
  });

  final SenseController controller;

  /// The shell keeps inactive pages mounted to preserve their scroll state.
  final bool active;
  final Animation<double> entrance;
  final Future<void> Function(bool folder) addMusic;
  final VoidCallback onAiSettings;
  final VoidCallback onAccounts;

  @override
  State<MobileSensePage> createState() => _MobileSensePageState();
}

class _MobileSensePageState extends State<MobileSensePage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();

  bool _inputFocused = false;
  bool _typing = false;
  bool _importing = false;
  bool _preparing = false;
  bool _manualOptionsPicked = false;
  bool _showMixDetails = false;
  bool _ai = true;
  bool _search = hasMusicWorkspace;
  bool _refresh = false;
  bool _radio = false;

  String _started = '';
  bool _priming = false;
  Timer? _midnight;
  Timer? _pulseTimer;
  ListeningTrend? _pulseTrend;
  AiProvider? _dailyPreparing;
  SenseTarget? _promptedDailyTarget;
  SenseTarget? _approvedMixTarget;
  SenseTarget? _approvedEditorTarget;

  SenseController get c => widget.controller;
  bool get _aiAvailable => c.hasModel && c.budget.enabled;
  String t(String zh, String en) => tr(context, zh, en);

  @override
  void initState() {
    super.initState();
    _inputFocus.addListener(_onInputFocus);
    c.pulse.addListener(_onPulse);
    widget.entrance.addStatusListener(_onEntrance);
  }

  // Automatic ranking and consent can both start work after the first build.
  // Wait until the tab has actually arrived. A pass through this tab during
  // rapid navigation must not initiate a daily mix or show a prompt.
  void _onEntrance(AnimationStatus status) {
    if (status == AnimationStatus.completed && widget.active) setState(() {});
  }

  // Use a small slice of each transition frame for purely local work. The
  // actual mix is still built from the live catalog after entry completes.
  void _prepareMix() {
    final tracks = c.store.allTracks;
    if (_priming || tracks.length <= 500 || c.busy) return;
    _priming = true;
    void advance(int cursor) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !widget.active ||
            widget.entrance.status != AnimationStatus.forward ||
            !identical(c.store.allTracks, tracks)) {
          _priming = false;
          return;
        }
        final next = SenseCatalog.prepareLocalSlice(tracks, cursor);
        if (next < tracks.length) {
          advance(next);
        } else {
          _priming = false;
        }
      });
    }

    advance(0);
  }

  @override
  void didUpdateWidget(MobileSensePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entrance != widget.entrance) {
      oldWidget.entrance.removeStatusListener(_onEntrance);
      widget.entrance.addStatusListener(_onEntrance);
    }
    if (oldWidget.active && !widget.active) {
      _approvedMixTarget = null;
      _approvedEditorTarget = null;
      _midnight?.cancel();
      _midnight = null;
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.pulse.removeListener(_onPulse);
      widget.controller.pulse.addListener(_onPulse);
      _pulseTimer?.cancel();
      _pulseTrend = null;
      _started = '';
      _dailyPreparing = null;
      _promptedDailyTarget = null;
      _approvedMixTarget = null;
      _approvedEditorTarget = null;
    }
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _pulseTimer?.cancel();
    widget.entrance.removeStatusListener(_onEntrance);
    c.pulse.removeListener(_onPulse);
    _inputFocus
      ..removeListener(_onInputFocus)
      ..dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onInputFocus() {
    if (_inputFocused != _inputFocus.hasFocus) {
      setState(() => _inputFocused = _inputFocus.hasFocus);
    }
  }

  void _onPulse() {
    _pulseTimer?.cancel();
    final next = c.pulse.value;
    if (!mounted) return;
    setState(() => _pulseTrend = next);
    if (next != null) {
      _pulseTimer = Timer(const Duration(seconds: 6), () {
        if (mounted) setState(() => _pulseTrend = null);
      });
    }
  }

  void _requestChanged(String text) {
    final typing = text.trim().isNotEmpty;
    if (typing != _typing) setState(() => _typing = typing);
  }

  Future<void> _importMusic(bool folder) async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await widget.addMusic(folder);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _openPrivacy() {
    openMobileSensePrivacy(
      context,
      controller: c,
      onAiSettings: widget.onAiSettings,
    );
  }

  void _openPortrait({String? focus}) {
    openMobileSensePortrait(
      context,
      controller: c,
      onAiSettings: widget.onAiSettings,
      onOpenPrivacy: _openPrivacy,
      focus: focus,
    );
  }

  void _openDaily() {
    openMobileSenseDaily(
      context,
      controller: c,
      onAiSettings: widget.onAiSettings,
      onAccounts: widget.onAccounts,
      onOpenPrivacy: _openPrivacy,
      onBuildPortrait: () => _openPortrait(),
    );
  }

  void _openMemory({int initialTab = 0}) {
    openMobileSenseMemory(
      context,
      controller: c,
      onAiSettings: widget.onAiSettings,
      onAccounts: widget.onAccounts,
      initialTab: initialTab,
    );
  }

  void _checkDailyConsent() {
    if (!c.ready || !c.needsDailyConsent || !c.learning || !c.budget.enabled) {
      return;
    }
    final target = senseTarget(c.ai!);
    if (_promptedDailyTarget == target) return;
    _promptedDailyTarget = target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.active ||
          c.localOnly == true ||
          !c.needsDailyConsent ||
          !c.learning ||
          !c.budget.enabled ||
          senseTarget(c.ai!) != target ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      authorizeMobileDaily(context, c, upgrade: true);
    });
  }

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
              !widget.active ||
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
              showNeonToast(
                context,
                t(e.message, e.english),
                tone: NeonNoticeTone.danger,
              );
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
      if (!widget.active || ModalRoute.of(context)?.isCurrent == false) {
        _started = '';
        return;
      }
      c.generate(template: const SenseIntent(), automatic: true);
    });
  }

  Future<bool> _approveSearch(List<String> terms, List<String> platforms) {
    if (!mounted || !widget.active) return Future.value(false);
    return confirmMobileCatalogSearch(context, terms, platforms);
  }

  Future<void> _submit() {
    if (!_typing &&
        c.showingMemoryMix &&
        !c.canDaily &&
        !_manualOptionsPicked &&
        !_refresh) {
      FocusScope.of(context).unfocus();
      return mobileSenseGuard(context, c.refreshDailyMix);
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
    if (!widget.active || c.busy || !c.ready) return;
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
        hasMusicWorkspace &&
        (interpret ||
            template?.mode == SenseMode.similar ||
            (template?.mode == SenseMode.discover &&
                _search &&
                c.canSearchPlatforms));
    final initialText = _input.text.trim();
    final request = repeatRequest ? prior.request : initialText;

    if ((editor || !interpret) && _ai && _aiAvailable) {
      if (_preparing) return;
      final ai = c.ai!;
      final provider = ai.selected;
      if (hasMusicWorkspace && ai.state(provider).model.isEmpty) {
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
            showNeonToast(
              context,
              t(e.message, e.english),
              tone: NeonNoticeTone.danger,
            );
          }
          return;
        } finally {
          _preparing = false;
        }
        if (!mounted ||
            !widget.active ||
            c.busy ||
            ai.selected != provider ||
            !_aiAvailable ||
            _input.text.trim() != initialText) {
          return;
        }
      }
      final target = senseTarget(ai);
      if ((editor ? _approvedEditorTarget : _approvedMixTarget) != target) {
        final approved = await confirmMobileMixConsent(
          context,
          target,
          editor: editor,
        );
        if (!mounted ||
            !widget.active ||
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
    await c.generate(
      remix: remix,
      text: interpret ? request : '',
      template: interpret ? null : template ?? const SenseIntent(),
      mixTarget: mixTarget,
      useAi: _ai && _aiAvailable && interpret,
      refresh: !remix && _refresh && c.connected,
      search: (!remix || editor) && c.connected && _search
          ? _approveSearch
          : null,
    );
  }

  void _openOptionsSheet() {
    showMobileSenseOptionsSheet(
      context,
      controller: c,
      refresh: _refresh,
      search: _search,
      aiEnabled: _ai,
      radio: _radio,
      onRefreshChanged: (v) => setState(() => _refresh = v),
      onSearchChanged: (v) => setState(() {
        _manualOptionsPicked = true;
        _search = v;
      }),
      onAiChanged: (v) => setState(() {
        _manualOptionsPicked = true;
        _ai = v;
      }),
      onRadioChanged: (v) => setState(() => _radio = v),
      onAiSettings: widget.onAiSettings,
      onAccounts: widget.onAccounts,
      onOpenPrivacy: _openPrivacy,
    );
  }

  void _openMoreMixActions(String summary) {
    final ready = c.ready && !c.busy;
    showNeonActionSheet(
      context,
      title:
          c.savedName ??
          (c.showingDaily
              ? t('今日 AI 推荐', 'Daily AI mix')
              : c.showingMemoryMix
              ? t('今日推荐', 'Today’s mix')
              : t('推荐预览', 'Your mix')),
      actions: [
        if ((c.showingDaily && c.canDaily) || c.showingMemoryMix)
          NeonActionItem(
            icon: Icons.refresh_rounded,
            label: t('刷新今日推荐', 'Refresh daily mix'),
            onTap: ready
                ? () => mobileSenseGuard(context, c.refreshDailyMix)
                : null,
          ),
        NeonActionItem(
          icon: Icons.queue_music_rounded,
          label: t('保存为固定歌单', 'Save as fixed mix'),
          onTap: ready
              ? () => showMobileSaveMixSheet(
                  context,
                  c,
                  initialRecipe: false,
                  allowModeSwitch: false,
                )
              : null,
        ),
        if (c.savedName == null)
          NeonActionItem(
            icon: Icons.bookmark_add_outlined,
            label: t('保存为动态听法', 'Save as recipe'),
            onTap: ready
                ? () => showMobileSaveMixSheet(
                    context,
                    c,
                    initialRecipe: true,
                    allowModeSwitch: false,
                  )
                : null,
          ),
        if (c.savedName == null && _typing && summary.isNotEmpty)
          NeonActionItem(
            icon: Icons.shuffle_rounded,
            label: t('换一批', 'Remix'),
            onTap: ready ? () => _preview(c.intent, true) : null,
          ),
        if (c.canRemember)
          NeonActionItem(
            icon: Icons.push_pin_outlined,
            label: t('记住排除条件', 'Remember exclusions'),
            onTap: ready
                ? () => confirmMobileRememberExclusions(context, c)
                : null,
          ),
        if (c.savedName == null && (c.previewRun != null || c.showingDaily))
          NeonActionItem(
            icon: Icons.manage_search_rounded,
            label: t('查看推荐过程', 'View ranking details'),
            onTap: () => openMobileSenseInspector(context, c, ranking: true),
          ),
      ],
    );
  }

  List<Widget> _buildSharedHeaderSlivers({
    required bool working,
    required bool localAvailable,
    required bool inLocalMode,
  }) {
    final tokens = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final ready = c.ready && !c.busy;
    final hasSaved = c.book.mixes.isNotEmpty || c.book.recipes.isNotEmpty;
    final hasMemory =
        c.journal.portrait.isNotEmpty ||
        c.journal.entries.isNotEmpty ||
        c.learning;
    final mixedLabel = c.connected
        ? t('综合推荐', 'Mixed')
        : c.hasModel && c.budget.enabled
        ? t('AI 选歌', 'AI mixes')
        : t('更多推荐', 'More');

    return [
      NeonSliverHeader(
        title: 'XL Sense',
        actions: [
          if (working)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: NeonPillButton(
                label: t('停止', 'Stop'),
                icon: Icons.stop_rounded,
                tone: NeonButtonTone.danger,
                compact: true,
                onPressed: c.cancel,
              ),
            )
          else ...[
            if (hasSaved)
              NeonIconPill(
                key: const ValueKey('mobile-sense-saved-btn'),
                icon: Icons.bookmarks_outlined,
                tooltip: t('保存的歌单和听法', 'Saved mixes and recipes'),
                onPressed: ready
                    ? () => showMobileSavedBookSheet(context, c, (intent) {
                        if (inLocalMode) setState(() => c.localOnly = false);
                        // Reapplying saved filters is a local operation.
                        // A live AI mix or catalogue search needs its own
                        // action, even after a previous preview was approved.
                        if (!widget.active || c.busy || !c.ready) return;
                        FocusScope.of(context).unfocus();
                        unawaited(
                          mobileSenseGuard(
                            context,
                            () => c.generate(template: intent),
                          ),
                        );
                      })
                    : null,
              ),
            NeonIconPill(
              key: const ValueKey('mobile-sense-daily-btn'),
              icon: Icons.insights_rounded,
              active: c.canDaily,
              tooltip: c.canDaily
                  ? t('每日 AI 推荐', 'Daily AI mix')
                  : t('学习进度与每日推荐', 'Daily mix & readiness'),
              onPressed: c.ready ? _openDaily : null,
            ),
            Stack(
              clipBehavior: Clip.none,
              children: [
                NeonIconPill(
                  key: const ValueKey('mobile-sense-memory-btn'),
                  icon: hasMemory
                      ? Icons.auto_awesome_rounded
                      : Icons.auto_awesome_outlined,
                  active: hasMemory,
                  tooltip: t('音乐记忆', 'Music memory'),
                  onPressed: c.ready ? _openMemory : null,
                ),
                if (c.pendingQuestion != null)
                  PositionedDirectional(
                    top: 6,
                    end: 6,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.accent,
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox.square(dimension: 7),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
      if (localAvailable && !working)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 2, pad, 6),
          sliver: SliverToBoxAdapter(
            child: NeonSegmentedControl<bool>(
              key: const ValueKey('mobile-sense-mode-switch'),
              selected: inLocalMode,
              onChanged: (local) => setState(() => c.localOnly = local),
              segments: [
                NeonSegment(value: true, label: t('本机选歌', 'Local picks')),
                NeonSegment(value: false, label: mixedLabel),
              ],
            ),
          ),
        ),
      if (c.radio || c.canUndo)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 2, pad, 8),
          sliver: SliverToBoxAdapter(child: MobileSenseQueueBar(controller: c)),
        ),
      if (c.showLearningCard || c.askingAI || _pulseTrend != null)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 2, pad, 10),
          sliver: SliverToBoxAdapter(
            child: c.showLearningCard
                ? MobileSenseLearningCard(
                    controller: c,
                    prompt: c.pendingQuestion!,
                  )
                : c.askingAI
                ? MobileSenseProgressCard(
                    activity: c.followUpProgress,
                    compact: true,
                    fallbackStatus: t('正在准备互动问题…', 'Preparing a question…'),
                    onCancel: c.dismissQuestion,
                  )
                : _MobileLearningPulseBanner(
                    trend: _pulseTrend!,
                    onTap: () {
                      setState(() => _pulseTrend = null);
                      _openMemory();
                    },
                    onDismiss: () => setState(() => _pulseTrend = null),
                  ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.neon;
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
      builder: (context, _) {
        if (!c.ready) {
          return ColoredBox(
            color: tokens.canvas,
            child: CustomScrollView(
              slivers: [
                const NeonSliverHeader(title: 'XL Sense'),
                SliverPadding(
                  padding: EdgeInsets.only(bottom: NeonDockInset.of(context)),
                  sliver: SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 12,
                        children: [
                          if (NeonMotion.reduced(context))
                            Icon(
                              Icons.graphic_eq_rounded,
                              size: 28,
                              color: tokens.accentInk,
                            )
                          else
                            SizedBox.square(
                              dimension: 26,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.3,
                                color: tokens.accent,
                              ),
                            ),
                          Text(
                            t('正在准备音乐记忆…', 'Loading XL Sense…'),
                            style: NeonTypography.bodySmall(tokens),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        // Empty library & no connected platforms state
        final isEmptyWorkspace =
            c.store.allTracks.isEmpty &&
            !c.connected &&
            c.store.bookmarks.isEmpty &&
            c.results.isEmpty &&
            !c.busy;
        if (isEmptyWorkspace) {
          return _buildEmptyWorkspace(context);
        }

        final localAvailable =
            c.store.audio != null && c.store.allTracks.isNotEmpty;
        final defaultLocal = !c.connected && c.daily.recipient.isEmpty;
        final inLocalMode = localAvailable && (c.localOnly ?? defaultLocal);
        final working = !inLocalMode && c.busy && c.activity != null;

        if (inLocalMode) {
          return ColoredBox(
            color: tokens.canvas,
            child: MobileLocalSenseView(
              controller: c,
              scrollController: _scroll,
              headerSlivers: _buildSharedHeaderSlivers(
                working: false,
                localAvailable: true,
                inLocalMode: true,
              ),
              onOpenMemory: _openMemory,
            ),
          );
        }

        if (widget.active && ModalRoute.of(context)?.isCurrent != false) {
          if (widget.entrance.isCompleted) {
            _checkDailyConsent();
            _startOnce();
          } else {
            _prepareMix();
          }
        }
        return ColoredBox(
          color: tokens.canvas,
          child: _buildMixedWorkspace(
            context,
            localAvailable: localAvailable,
            working: working,
          ),
        );
      },
    );
  }

  Widget _buildEmptyWorkspace(BuildContext context) {
    final tokens = context.neon;
    final hasMemory =
        c.journal.portrait.isNotEmpty ||
        c.journal.entries.isNotEmpty ||
        c.learning;
    return ColoredBox(
      color: tokens.canvas,
      child: CustomScrollView(
        slivers: [
          NeonSliverHeader(
            title: 'XL Sense',
            actions: [
              NeonIconPill(
                key: const ValueKey('mobile-sense-memory-btn'),
                icon: hasMemory
                    ? Icons.auto_awesome_rounded
                    : Icons.auto_awesome_outlined,
                active: hasMemory,
                tooltip: t('音乐记忆', 'Music memory'),
                onPressed: _openMemory,
              ),
            ],
          ),
          SliverPadding(
            padding: EdgeInsets.only(bottom: NeonDockInset.of(context) + 16),
            sliver: SliverFillRemaining(
              hasScrollBody: false,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  NeonEmptyState(
                    icon: Icons.graphic_eq_rounded,
                    title: t('先把喜欢的歌加到曲库', 'Add music to get started'),
                    description: t(
                      '导入本地歌曲，或连接音乐平台。',
                      'Import local songs, or connect streaming accounts.',
                    ),
                    primaryLabel: _importing
                        ? t('正在添加…', 'Adding…')
                        : t('添加音乐文件夹', 'Add folder'),
                    primaryIcon: Icons.create_new_folder_outlined,
                    onPrimary: _importing ? null : () => _importMusic(true),
                    secondaryLabel: t('添加歌曲', 'Add songs'),
                    secondaryIcon: Icons.add_rounded,
                    onSecondary: _importing ? null : () => _importMusic(false),
                  ),
                  NeonPillButton(
                    key: const ValueKey('mobile-sense-empty-accounts'),
                    label: t('连接音乐平台', 'Connect music accounts'),
                    icon: Icons.cloud_outlined,
                    tone: NeonButtonTone.ghost,
                    compact: true,
                    onPressed: widget.onAccounts,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMixedWorkspace(
    BuildContext context, {
    required bool localAvailable,
    required bool working,
  }) {
    final tokens = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final ready = c.ready && !c.busy;
    final selected = working ? const <SenseResult>[] : c.results;

    final retrySearch =
        c.connected &&
        _search &&
        c.activity?.canRetry == true &&
        c.previewRun?.terms.isEmpty == true;
    final intent = c.intent;
    final style =
        intent.tags.contains('嘻哈') &&
            c.activity?.request.contains('旋律说唱') == true
        ? '旋律说唱'
        : '';
    final searchIntent = style.isNotEmpty
        ? intent.copyWith(queries: [style])
        : intent;
    final canSearch =
        searchIntent.tags.isNotEmpty ||
        searchIntent.artist.isNotEmpty ||
        searchIntent.keyword.isNotEmpty ||
        searchIntent.referenceArtist.isNotEmpty;

    final quickModes = <(SenseMode, String)>[
      if (c.learning &&
          c.memory.events.any(
            (e) =>
                e.weight > 0 &&
                (e.reason == 'listen' || e.reason == 'completed'),
          ))
        (SenseMode.resume, t('最近常听', 'Recent')),
      (SenseMode.discover, t('发现新歌', 'Discover')),
      if (c.deck.current != null) (SenseMode.similar, t('相似歌曲', 'Similar')),
    ];

    final sharedReason =
        c.savedName == null &&
            selected.length >= 3 &&
            selected.first.reason.isNotEmpty &&
            selected.every((e) => e.reason == selected.first.reason)
        ? selected.first.reason
        : null;
    final platformCount = selected.where((r) => r.row is CloudMusicRow).length;
    final localCount = selected.length - platformCount;
    final impact = c.previewRun == null
        ? ''
        : mobileSenseImpact(context, c, c.previewRun!);
    final summary = describeIntent(c.intent, english: c.english);
    final usage = !c.busy && c.savedName == null && c.previewRun != null
        ? mobileSenseUsageSummary(context, c, c.previewRun!)
        : '';
    final showUsage =
        usage.isNotEmpty && (c.previewRun!.tokens > 0 || c.showingMemoryMix);

    return CustomScrollView(
      controller: _scroll,
      slivers: [
        ..._buildSharedHeaderSlivers(
          working: working,
          localAvailable: localAvailable,
          inLocalMode: false,
        ),

        // Composer + Quick Scenes + Progress + Notices + Results Header
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 4, pad, 8),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                if (!working) _buildComposer(context, ready),

                if (!working && !_typing && quickModes.isNotEmpty)
                  _buildQuickBar(context, quickModes, ready),

                // Show progress card only while actively working or failed.
                if (c.activity != null && (c.busy || c.activity!.failed))
                  MobileSenseProgressCard(
                    key: ObjectKey(c.activity),
                    activity: c.activity,
                    showRequest: true,
                    collapsibleWhenDone: false,
                    onCancel: c.busy ? c.cancel : null,
                    onRetry: () {
                      final activity = c.activity!;
                      if (activity.discoverShortcut) {
                        _preview(const SenseIntent(mode: SenseMode.discover));
                        return;
                      }
                      if (activity.similarShortcut) {
                        _preview(const SenseIntent(mode: SenseMode.similar));
                        return;
                      }
                      _input.text = activity.request;
                      _requestChanged(activity.request);
                      _preview();
                    },
                  )
                else if (c.busy)
                  MobileSenseProgressCard(
                    key: ObjectKey(c.selectionProgress),
                    activity: c.selectionProgress,
                    compact: true,
                    fallbackStatus: t('正在选歌…', 'Picking songs…'),
                    onCancel: c.cancel,
                  ),

                // Notice Banner (including Daily Retry / Online Supplement)
                if (c.notice case final warning?)
                  _MobileNoticeCard(controller: c, message: warning),

                // Missing tracks summary
                if (!working && c.missing.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: tokens.warningSoft,
                      borderRadius: NeonRadius.card,
                      border: Border.all(
                        color: tokens.warning.withValues(alpha: .32),
                        width: 0.8,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Text(
                          c.missingSummary,
                          style: NeonTypography.bodySmall(tokens)
                              .copyWith(color: tokens.ink, height: 1.45),
                        ),
                        if (c.showingDaily && c.canDaily)
                          NeonPillButton(
                            label: t('刷新今日推荐', 'Refresh daily mix'),
                            icon: Icons.refresh_rounded,
                            tone: NeonButtonTone.secondary,
                            compact: true,
                            onPressed: ready
                                ? () => mobileSenseGuard(
                                    context,
                                    c.refreshDailyMix,
                                  )
                                : null,
                          ),
                      ],
                    ),
                  ),

                // Empty Result Recovery Actions
                if (!c.busy &&
                    selected.isEmpty &&
                    c.activity?.failed != true &&
                    (c.generated || c.notice != null))
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (retrySearch && canSearch)
                        NeonPillButton(
                          key: const ValueKey('mobile-sense-search-no-ai'),
                          label: t(
                            style.isEmpty
                                ? '直接搜曲库 · 不用 AI'
                                : '搜「$style」· 不用 AI',
                            'Search catalogs without AI',
                          ),
                          icon: Icons.travel_explore_rounded,
                          tone: NeonButtonTone.tonal,
                          compact: true,
                          onPressed: () => c.generate(
                            template: searchIntent,
                            search: _approveSearch,
                          ),
                        ),
                      if (c.connected && !_search && _typing)
                        NeonPillButton(
                          label: t('去平台找歌', 'Search catalogs'),
                          icon: Icons.travel_explore_rounded,
                          tone: NeonButtonTone.tonal,
                          compact: true,
                          onPressed: () {
                            setState(() => _search = true);
                            _preview();
                          },
                        ),
                      if (c.connected && !_refresh && !retrySearch)
                        NeonPillButton(
                          label: t('加入平台收藏和歌单后再选', 'Load playlists and retry'),
                          icon: Icons.cloud_download_outlined,
                          tone: NeonButtonTone.secondary,
                          compact: true,
                          onPressed: () {
                            setState(() => _refresh = true);
                            _preview();
                          },
                        ),
                      if (_typing ||
                          (c.generated && c.intent.mode != SenseMode.auto))
                        NeonPillButton(
                          label: t('不限条件，帮我选', 'Start fresh'),
                          tone: NeonButtonTone.ghost,
                          compact: true,
                          onPressed: () {
                            _input.clear();
                            _requestChanged('');
                            _preview(const SenseIntent());
                          },
                        ),
                      if (!c.connected)
                        NeonPillButton(
                          label: t('连接音乐平台', 'Connect accounts'),
                          icon: Icons.cloud_outlined,
                          tone: NeonButtonTone.secondary,
                          compact: true,
                          onPressed: widget.onAccounts,
                        ),
                      if (c.store.allTracks.isEmpty)
                        NeonPillButton(
                          label: t('添加本地音乐', 'Add local music'),
                          icon: Icons.add_rounded,
                          tone: NeonButtonTone.secondary,
                          compact: true,
                          onPressed: _importing
                              ? null
                              : () => _importMusic(false),
                        ),
                    ],
                  ),

                // Results Header & Action Strip
                if (selected.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: _buildResultsHeader(
                      context,
                      ready: ready,
                      totalCount: selected.length,
                      platformCount: platformCount,
                      localCount: localCount,
                      impact: impact,
                      summary: summary,
                      sharedReason: sharedReason,
                      usage: showUsage ? usage : '',
                    ),
                  ),
              ],
            ),
          ),
        ),

        // Results Song List
        if (selected.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              pad,
              0,
              pad,
              NeonDockInset.of(context) + 24,
            ),
            sliver: SliverAnimatedOpacity(
              opacity: c.busy ? 0.45 : 1.0,
              duration: NeonMotion.resolve(context, NeonMotion.control),
              sliver: SliverList.builder(
                itemCount: selected.length,
                itemBuilder: (ctx, index) =>
                    _buildTrackRow(ctx, selected, index, ready: ready),
              ),
            ),
          )
        else
          SliverToBoxAdapter(
            child: SizedBox(height: NeonDockInset.of(context) + 24),
          ),
      ],
    );
  }

  Widget _buildComposer(BuildContext context, bool ready) {
    final tokens = context.neon;
    final showRefresh = c.connected && _refresh;
    final showSearch = c.connected && _search;
    final showAi = _ai && _aiAvailable;
    final activeCount =
        (showRefresh ? 1 : 0) + (showSearch ? 1 : 0) + (showAi ? 1 : 0);
    final primaryAction = _typing || c.results.isEmpty;
    final actionLabel = _typing
        ? t('按要求选歌', 'Find songs')
        : c.results.isEmpty
        ? t('帮我选歌', 'Pick songs')
        : t('换一批', 'New mix');

    return AnimatedContainer(
      key: const ValueKey('mobile-sense-composer'),
      duration: NeonMotion.resolve(context, NeonMotion.quick),
      curve: NeonMotion.easeOut,
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 6, 4),
      decoration: BoxDecoration(
        color: _inputFocused ? tokens.surface : tokens.surfaceMuted,
        borderRadius: BorderRadius.circular(NeonRadius.md),
        border: Border.all(
          color: _inputFocused ? tokens.accent : tokens.hairline,
          width: _inputFocused ? 1.2 : 0.8,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: 4,
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('mobile-sense-request'),
              controller: _input,
              focusNode: _inputFocus,
              onChanged: _requestChanged,
              minLines: 1,
              maxLines: 3,
              maxLength: 256,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submit(),
              style: NeonTypography.bodyMedium(tokens).copyWith(fontSize: 15),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                counterText: '',
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                hintText: t('想听什么…', 'What do you want to hear?'),
                hintMaxLines: 1,
                hintStyle: TextStyle(
                  color: tokens.subtle,
                  fontSize: 14.5,
                  fontFamilyFallback: NeonTypography.fontFallback,
                ),
              ),
            ),
          ),
          if (_typing)
            NeonIconPill(
              icon: Icons.cancel_rounded,
              size: 34,
              iconSize: 17,
              color: tokens.subtle,
              tooltip: t('清空输入', 'Clear'),
              onPressed: () {
                _input.clear();
                _requestChanged('');
              },
            ),
          Badge(
            isLabelVisible: activeCount > 0,
            backgroundColor: tokens.accent,
            smallSize: 7,
            child: NeonIconPill(
              key: const ValueKey('mobile-sense-options-btn'),
              icon: Icons.tune_rounded,
              size: 36,
              iconSize: 18,
              active: activeCount > 0,
              color: activeCount > 0 ? tokens.accentInk : tokens.muted,
              tooltip: activeCount > 0
                  ? t('选歌选项（$activeCount 项已开）', 'Mix options ($activeCount on)')
                  : t('选歌选项', 'Mix options'),
              onPressed: _openOptionsSheet,
            ),
          ),
          Tooltip(
            message: actionLabel,
            child: NeonPress(
              key: const ValueKey('mobile-sense-generate-btn'),
              enabled: ready,
              onTap: ready ? _submit : null,
              pressedScale: 0.94,
              haptic: NeonHapticKind.light,
              semanticsLabel: actionLabel,
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: !ready
                      ? tokens.surfaceMuted
                      : primaryAction
                      ? tokens.accent
                      : tokens.accentSoft,
                  borderRadius: BorderRadius.circular(18),
                  border: primaryAction || !ready
                      ? null
                      : Border.all(color: tokens.activeBorder, width: 0.8),
                ),
                child: Icon(
                  primaryAction
                      ? Icons.auto_awesome_rounded
                      : Icons.shuffle_rounded,
                  size: 18,
                  color: !ready
                      ? tokens.subtle
                      : primaryAction
                      ? tokens.onAccent
                      : tokens.accentInk,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickBar(
    BuildContext context,
    List<(SenseMode, String)> quickModes,
    bool ready,
  ) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      spacing: 8,
      children: [
        for (final (mode, label) in quickModes)
          NeonChip(
            key: ValueKey('mobile-sense-${mode.name}'),
            label: label,
            onTap: ready ? () => _preview(SenseIntent(mode: mode)) : null,
          ),
      ],
    ),
  );

  Widget _buildResultsHeader(
    BuildContext context, {
    required bool ready,
    required int totalCount,
    required int platformCount,
    required int localCount,
    required String impact,
    required String summary,
    required String? sharedReason,
    required String usage,
  }) {
    final tokens = context.neon;
    final heading =
        c.savedName ??
        (c.showingDaily
            ? t('今日 AI 推荐', 'Daily AI mix')
            : c.showingMemoryMix
            ? t('今日推荐', 'Today’s mix')
            : t('推荐预览', 'Your mix'));
    final hasExtraInfo =
        !c.busy &&
        c.savedName == null &&
        (platformCount > 0 ||
            localCount > 0 ||
            impact.isNotEmpty ||
            sharedReason != null ||
            usage.isNotEmpty ||
            c.previewRun != null ||
            c.showingDaily);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Text(
                heading,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.titleMedium(tokens)
                    .copyWith(fontSize: 18),
              ),
            ),
            Text(
              t('$totalCount 首', englishCount(totalCount, 'track')),
              style: NeonTypography.tabularCaption(tokens),
            ),
            if (hasExtraInfo)
              NeonIconPill(
                key: const ValueKey('mobile-sense-mix-details'),
                icon: _showMixDetails
                    ? Icons.expand_less_rounded
                    : Icons.info_outline_rounded,
                size: 32,
                iconSize: 18,
                active: _showMixDetails,
                color: _showMixDetails ? tokens.accentInk : tokens.muted,
                tooltip: t('推荐说明', 'Mix details'),
                onPressed: () =>
                    setState(() => _showMixDetails = !_showMixDetails),
              ),
          ],
        ),
        if (_showMixDetails && hasExtraInfo)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: NeonRadius.control,
              border: Border.all(color: tokens.hairline, width: 0.75),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                if (platformCount > 0 || localCount > 0)
                  Text(
                    [
                      if (platformCount > 0)
                        t('平台 $platformCount 首', '$platformCount streaming'),
                      if (localCount > 0)
                        t('本机 $localCount 首', '$localCount local'),
                    ].join(' · '),
                    style: NeonTypography.labelSmall(tokens)
                        .copyWith(color: tokens.accentInk),
                  ),
                if (impact.isNotEmpty)
                  Text(impact, style: NeonTypography.bodySmall(tokens)),
                if (sharedReason != null)
                  Text(
                    sharedReason,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.bodySmall(tokens),
                  ),
                if (usage.isNotEmpty)
                  Text(
                    usage,
                    style: NeonTypography.tabularCaption(tokens)
                        .copyWith(color: tokens.subtle),
                  ),
                if (c.previewRun != null || c.showingDaily)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: NeonPillButton(
                      label: t('查看推荐过程', 'Ranking details'),
                      tone: NeonButtonTone.ghost,
                      compact: true,
                      onPressed: () =>
                          openMobileSenseInspector(context, c, ranking: true),
                    ),
                  ),
              ],
            ),
          ),
        if (!c.busy &&
            c.showingDaily &&
            platformCount == 0 &&
            (c.connected || c.cloud.accounts.connectionIssues.isNotEmpty) &&
            c.missing.isEmpty &&
            !c.dailyFailed)
          _MobilePlatformGapCard(controller: c),
        LayoutBuilder(
          builder: (context, constraints) {
            final metrics = context.neonMetrics;
            final playBtn = NeonPillButton(
              key: const ValueKey('mobile-sense-play-all'),
              label: t('播放全部', 'Play all'),
              icon: Icons.play_arrow_rounded,
              compact: true,
              onPressed: ready
                  ? () => mobileSenseGuard(
                      context,
                      () => c.play(continuous: _radio),
                    )
                  : null,
            );
            final appendBtn = c.deck.current != null
                ? NeonIconPill(
                    key: const ValueKey('mobile-sense-append'),
                    icon: Icons.playlist_add_rounded,
                    size: 38,
                    iconSize: 20,
                    filled: true,
                    tooltip: t('追加队列', 'Append to queue'),
                    onPressed: ready
                        ? () => mobileSenseGuard(context, c.append)
                        : null,
                  )
                : null;
            final trailingActions = [
              NeonIconPill(
                key: const ValueKey('mobile-sense-radio-toggle'),
                icon: Icons.all_inclusive_rounded,
                size: 38,
                iconSize: 19,
                active: _radio,
                filled: !_radio,
                tooltip: _radio
                    ? t('智能续播已开启', 'Auto-fill on')
                    : t('智能续播', 'Auto-fill'),
                onPressed: () => setState(() => _radio = !_radio),
              ),
              NeonIconPill(
                key: const ValueKey('mobile-sense-save-btn'),
                icon: Icons.bookmark_add_outlined,
                size: 38,
                iconSize: 19,
                filled: true,
                tooltip: t('保存', 'Save'),
                onPressed: ready
                    ? () => showMobileSaveMixSheet(context, c)
                    : null,
              ),
              NeonIconPill(
                key: const ValueKey('mobile-sense-more-btn'),
                icon: Icons.more_horiz_rounded,
                size: 38,
                iconSize: 20,
                filled: true,
                tooltip: t('更多操作', 'More actions'),
                onPressed: ready ? () => _openMoreMixActions(summary) : null,
              ),
            ];
            if (metrics.isLargeText || constraints.maxWidth < 320) {
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [playBtn, ?appendBtn, ...trailingActions],
              );
            }
            return Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Row(
                    spacing: 8,
                    children: [
                      Flexible(child: playBtn),
                      ?appendBtn,
                    ],
                  ),
                ),
                ...trailingActions,
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildTrackRow(
    BuildContext context,
    List<SenseResult> selected,
    int index, {
    required bool ready,
  }) {
    final item = selected[index];
    final row = item.row;
    final localRow = row is LocalMusicRow ? row : null;
    final cloudRow = row is CloudMusicRow ? row : null;
    final isCurrent = c.player.matchesRow(row, c.deck.current);
    final artist = row.artist.trim().isEmpty
        ? t('未知艺术家', 'Unknown artist')
        : row.artist;
    final album = mobileSenseAlbumOf(row).trim();

    void openTrackMenu() {
      if (!ready) return;
      showNeonActionSheet(
        context,
        title: row.title,
        subtitle: artist,
        actions: [
          NeonActionItem(
            icon: Icons.play_arrow_rounded,
            label: t('从这首开始播放', 'Play from here'),
            onTap: () => mobileSenseGuard(
              context,
              () => c.play(index: index, continuous: _radio),
            ),
          ),
          if (c.savedName == null)
            NeonActionItem(
              icon: Icons.auto_awesome_outlined,
              label: t('推荐理由与偏好', 'Why & preferences'),
              subtitle: item.reason.isEmpty ? null : item.reason,
              onTap: () => showMobileWhySheet(context, c, item),
            ),
          if (localRow != null)
            NeonActionItem(
              icon: Icons.sell_outlined,
              label: t('编辑歌曲标签', 'Edit tags'),
              onTap: () => showMobileTagEditorSheet(context, c, localRow),
            ),
          NeonActionItem(
            icon: Icons.close_rounded,
            label: t('从本次预览移除', 'Remove from preview'),
            destructive: true,
            onTap: () => c.remove(item.id),
          ),
        ],
      );
    }

    return NeonStagger(
      key: ValueKey(item.id),
      index: index,
      child: NeonSwipeActionTile(
        endActionIcon: Icons.close_rounded,
        endActionLabel: t('移除', 'Remove'),
        onEndAction: ready ? () => c.remove(item.id) : null,
        child: NeonTrackTile(
          title: row.title,
          subtitle: [
            artist,
            if (album.isNotEmpty && album != row.title) album,
          ].join(' · '),
          durationText: mobileSenseDurationText(row),
          artwork: mobileSenseTrackArtwork(row, size: 48),
          artworkSeed: row.key.hashCode,
          titleBadge: cloudRow == null
              ? null
              : AccountPlatformIcon(
                  platform: cloudRow.source.platform,
                  size: 14,
                ),
          isCurrent: isCurrent,
          isPlaying: c.deck.playing,
          position: c.deck.position,
          isFavorite: localRow != null && c.store.isFavorite(localRow.track),
          onToggleFavorite: localRow == null
              ? null
              : () => mobileSenseGuard(
                  context,
                  () => c.store.toggleFavorite(localRow.track),
                ),
          moreTooltip: t('歌曲操作', 'Track actions'),
          onMore: ready ? openTrackMenu : null,
          onLongPress: ready ? openTrackMenu : null,
          onTap: ready
              ? () => mobileSenseGuard(
                  context,
                  () => c.play(index: index, continuous: _radio),
                )
              : null,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Inline Status Banners: Learning Pulse, Daily Notice, Platform Gap
// ---------------------------------------------------------------------------

class _MobileLearningPulseBanner extends StatelessWidget {
  const _MobileLearningPulseBanner({
    required this.trend,
    required this.onTap,
    required this.onDismiss,
  });

  final ListeningTrend trend;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final tokens = context.neon;
    return NeonPress(
      onTap: onTap,
      pressedScale: 0.985,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: tokens.accentSoft,
          borderRadius: NeonRadius.card,
          border: Border.all(color: tokens.activeBorder, width: 0.85),
        ),
        child: Row(
          spacing: 10,
          children: [
            Icon(Icons.auto_awesome_rounded, size: 18, color: tokens.accentInk),
            Expanded(
              child: Text(
                mobileSenseTrendText(context, trend),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.bodySmall(tokens)
                    .copyWith(color: tokens.ink, fontWeight: FontWeight.w500),
              ),
            ),
            NeonIconPill(
              icon: Icons.close_rounded,
              size: 32,
              iconSize: 16,
              color: tokens.muted,
              onPressed: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileNoticeCard extends StatelessWidget {
  const _MobileNoticeCard({required this.controller, required this.message});

  final SenseController controller;
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (!c.dailyFailed || !c.canDaily) {
      return NeonBanner(message: message, tone: NeonNoticeTone.info);
    }
    if (c.results.isEmpty && mobileOnlineSupplementAvailable(c)) {
      return NeonBanner(
        message: message,
        tone: NeonNoticeTone.warning,
        actionLabel: tr(context, '联网补选', 'Find online'),
        onAction: c.busy
            ? null
            : () => mobileSenseGuard(
                context,
                () => confirmMobileOnlineSupplement(context, c),
              ),
      );
    }
    return NeonBanner(
      message: message,
      tone: NeonNoticeTone.warning,
      actionLabel: tr(context, '重试', 'Retry'),
      onAction: c.busy
          ? null
          : () => mobileSenseGuard(context, c.retryDailyMix),
    );
  }
}

class _MobilePlatformGapCard extends StatelessWidget {
  const _MobilePlatformGapCard({required this.controller});
  final SenseController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final tokens = context.neon;
    String l(String zh, String en) => tr(context, zh, en);
    final report = c.daily.sources;
    final line = switch (report) {
      _ when !c.connected => l(
        '音乐平台连接未恢复，这次只从本机曲库选歌。',
        'Music services could not reconnect. This mix uses your local library.',
      ),
      null => l('这份已保存的歌单只包含本机歌曲。', 'This saved mix only has local tracks.'),
      _ when report.unanswered > 0 && report.verified == 0 => l(
        '联网补选时有 ${report.unanswered} 首搜索失败，本次没有补入平台歌曲。',
        'Search failed for ${report.unanswered} suggestions. No streaming tracks were added.',
      ),
      _ when report.searched > 0 && report.verified == 0 => l(
        '联网核对了 ${report.searched} 首，未找到可用的匹配版本。',
        'No eligible versions matched ${report.searched} extra suggestions.',
      ),
      _ when report.feeds == 0 => l(
        '已连接的平台没有提供每日歌单。',
        'Connected services did not offer a daily playlist.',
      ),
      _ when report.failed == report.feeds => l(
        '平台歌单加载失败。',
        'Could not load the platform playlists.',
      ),
      _ when report.received == 0 => l(
        '平台今日没有返回歌曲。',
        'Today’s platform feeds returned no tracks.',
      ),
      _ when report.eligible == 0 => l(
        '平台返回 ${report.received} 首，排除熟歌、重复和不可用版本后没有新歌。',
        'No new eligible tracks remained after filtering ${report.received} feed results.',
      ),
      _ => l('这次只选中了本机歌曲。', 'Only local tracks were selected for this mix.'),
    };

    return Container(
      key: const ValueKey('mobile-sense-platform-gap'),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: tokens.surfaceMuted,
        borderRadius: NeonRadius.control,
        border: Border.all(color: tokens.hairline, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.cloud_outlined,
                  size: 17,
                  color: tokens.muted,
                ),
              ),
              Expanded(
                child: Text(line, style: NeonTypography.bodySmall(tokens)),
              ),
            ],
          ),
          if (mobileOnlineSupplementAvailable(c))
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: NeonPillButton(
                label: l('联网补选', 'Find online'),
                tone: NeonButtonTone.tonal,
                compact: true,
                onPressed: c.busy
                    ? null
                    : () => mobileSenseGuard(
                        context,
                        () => confirmMobileOnlineSupplement(context, c),
                      ),
              ),
            )
          else if (c.canDaily &&
              (report == null || report.feeds > 0 || c.canSearchPlatforms))
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: NeonPillButton(
                label: l('重新选歌', 'Refresh'),
                tone: NeonButtonTone.secondary,
                compact: true,
                onPressed: c.busy
                    ? null
                    : () => mobileSenseGuard(context, c.refreshDailyMix),
              ),
            ),
        ],
      ),
    );
  }
}
