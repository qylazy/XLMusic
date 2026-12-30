import 'dart:async';

import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, rootBundle;
import 'package:material_ui/material_ui.dart';

import '../accounts.dart' show AccountOperation;
import '../ai/ai_connections.dart' show AiException, AiProvider;
import '../app_language.dart';
import '../local_mix.dart' show localTempoTrend;
import '../sense/budget.dart';
import '../sense/controller.dart';
import '../sense/journal.dart' show validTaste;
import '../sense/models.dart';
import '../sense/portrait_axes.dart';
import '../sense/profile.dart';
import '../sense/recommend.dart';
import 'neon.dart';
import 'sense_inspector.dart';
import 'sense_shared.dart';
import 'sense_sheets.dart';

// ---------------------------------------------------------------------------
// Public Sub-Route Openers
// ---------------------------------------------------------------------------

/// Opens the mobile Music Memory Center subpage (Overview & AI Portrait,
/// Preferences & Rules, and Interactive Q&A).
Future<void> openMobileSenseMemory(
  BuildContext context, {
  required SenseController controller,
  required VoidCallback onAiSettings,
  required VoidCallback onAccounts,
  int initialTab = 0,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => MobileSenseMemoryPage(
      controller: controller,
      onAiSettings: onAiSettings,
      onAccounts: onAccounts,
      initialTab: initialTab,
    ),
  ),
);

/// Opens the mobile Conversational Music Portrait Wizard subpage.
Future<void> openMobileSensePortrait(
  BuildContext context, {
  required SenseController controller,
  required VoidCallback onAiSettings,
  VoidCallback? onOpenPrivacy,
  String? focus,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => MobileSensePortraitPage(
      controller: controller,
      onAiSettings: onAiSettings,
      onOpenPrivacy: onOpenPrivacy,
      focus: focus,
    ),
  ),
);

// ---------------------------------------------------------------------------
// Music Memory Center Subpage
// ---------------------------------------------------------------------------

enum _MemoryTab { overview, preferences, qa }

/// Mobile-first Music Memory Center covering on-device learning status,
/// AI music portrait & 10-axis taste analysis, recent listening trends,
/// preference & exclusion management, interactive Q&A, and Markdown files.
class MobileSenseMemoryPage extends StatefulWidget {
  const MobileSenseMemoryPage({
    required this.controller,
    required this.onAiSettings,
    required this.onAccounts,
    super.key,
    this.initialTab = 0,
  });

  final SenseController controller;
  final VoidCallback onAiSettings;
  final VoidCallback onAccounts;
  final int initialTab;

  @override
  State<MobileSenseMemoryPage> createState() => _MobileSenseMemoryPageState();
}

class _MobileSenseMemoryPageState extends State<MobileSenseMemoryPage> {
  late _MemoryTab _tab = _MemoryTab
      .values[widget.initialTab.clamp(0, _MemoryTab.values.length - 1)];
  final _prefInput = TextEditingController();

  SenseController get c => widget.controller;
  String t(String zh, String en) => tr(context, zh, en);

  @override
  void dispose() {
    _prefInput.dispose();
    super.dispose();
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

  void _openPrivacy() {
    openMobileSensePrivacy(
      context,
      controller: c,
      onAiSettings: widget.onAiSettings,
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

  void _openToolsSheet() {
    final j = c.journal;
    showNeonActionSheet(
      context,
      title: t('音乐记忆工具', 'Music memory tools'),
      actions: [
        NeonActionItem(
          icon: Icons.manage_search_rounded,
          label: t('学习记录', 'Learning activity'),
          onTap: () => openMobileSenseInspector(context, c),
        ),
        NeonActionItem(
          icon: Icons.insights_rounded,
          label: t('每日推荐与准备度', 'Daily mix & readiness'),
          onTap: _openDaily,
        ),
        NeonActionItem(
          icon: Icons.tune_rounded,
          label: t('学习与隐私 · AI 额度', 'Learning, privacy & AI budget'),
          subtitle: mobileSenseBudgetUsage(context, c.budget),
          onTap: _openPrivacy,
        ),
        if (j.directory != null || j.documents.isNotEmpty)
          NeonActionItem(
            icon: Icons.folder_outlined,
            label: t('本地记忆文件', 'Local memory files'),
            onTap: () => showMobileMemoryFilesSheet(context, c),
          ),
      ],
    );
  }

  Future<void> _submitQuickPreference() async {
    final input = _prefInput.text.trim();
    if (input.isEmpty) {
      await showMobileEditNoteSheet(context, c);
      return;
    }
    final draft = sensePreference(input, allowArtist: true);
    if (draft == null || !validTaste(draft.value)) {
      showNeonToast(
        context,
        t(
          '一次写一个偏好，例如「多听粤语」或「少听摇滚」。',
          'Enter one preference, such as “prefer Adele” or “less rock”.',
        ),
        tone: NeonNoticeTone.warning,
      );
      return;
    }
    await showMobileEditNoteSheet(context, c, draft: draft);
    if (mounted &&
        c.journal.entries.any(
          (n) => n.id == draft.id && n.less == draft.less && n.locked,
        )) {
      _prefInput.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;

    return Scaffold(
      key: const ValueKey('mobile-sense-memory-page'),
      backgroundColor: tokens.canvas,
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            c.journal,
            c,
            c.memory,
            c.book,
            c.plugins,
            c.store,
            c.budget,
            c.ai,
          ]),
          builder: (context, _) {
            final pendingDot = c.pendingQuestion != null || c.askingAI;
            final prefCount = c.journal.entries.length + c.book.rules.length;
            final answerCount = c.interactions.current.length;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NeonPageHeader(
                  title: t('音乐记忆', 'Music memory'),
                  onBack: () => Navigator.of(context).pop(),
                  backTooltip: t('返回', 'Back'),
                  actions: [
                    NeonIconPill(
                      icon: Icons.manage_search_rounded,
                      tooltip: t('学习记录', 'Learning activity'),
                      onPressed: () => openMobileSenseInspector(context, c),
                    ),
                    NeonIconPill(
                      icon: Icons.tune_rounded,
                      tooltip: t('学习与隐私', 'Learning & privacy'),
                      onPressed: _openPrivacy,
                    ),
                    NeonIconPill(
                      icon: Icons.more_horiz_rounded,
                      tooltip: t('更多工具', 'More tools'),
                      onPressed: _openToolsSheet,
                    ),
                  ],
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 2, pad, 10),
                  child: NeonSegmentedControl<_MemoryTab>(
                    selected: _tab,
                    onChanged: (next) => setState(() => _tab = next),
                    segments: [
                      NeonSegment(
                        value: _MemoryTab.overview,
                        label: t('概览与画像', 'Overview'),
                      ),
                      NeonSegment(
                        value: _MemoryTab.preferences,
                        label: t('偏好与规则', 'Preferences'),
                        badge: prefCount > 0 ? '$prefCount' : null,
                      ),
                      NeonSegment(
                        value: _MemoryTab.qa,
                        label: t('偶尔问我', 'Q&A'),
                        badge: pendingDot
                            ? '●'
                            : answerCount > 0
                            ? '$answerCount'
                            : null,
                      ),
                    ],
                  ),
                ),
                Divider(height: 0.8, thickness: 0.8, color: tokens.hairline),
                Expanded(
                  child: NeonFadeSlide(
                    child: KeyedSubtree(
                      key: ValueKey(_tab),
                      child: switch (_tab) {
                        _MemoryTab.overview => _buildOverview(context),
                        _MemoryTab.preferences => _buildPreferences(context),
                        _MemoryTab.qa => _buildQa(context),
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildOverview(BuildContext context) {
    final tokens = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final j = c.journal;
    final hasPortrait = j.portrait.isNotEmpty;
    final hasActivity =
        (c.learning && c.store.audio != null && c.memory.events.isNotEmpty) ||
        c.trends.isNotEmpty ||
        c.changes.isNotEmpty ||
        c.book.rules.isNotEmpty;

    return SingleChildScrollView(
      key: const PageStorageKey('mobile-memory-overview'),
      padding: EdgeInsets.fromLTRB(pad, 14, pad, metrics.padding.bottom + 24),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: metrics.maxContentWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              _MobileLearningStatusCard(
                controller: c,
                onOpenPrivacy: _openPrivacy,
              ),

              // AI Music Profile Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: NeonRadius.card,
                  border: Border.all(
                    color: hasPortrait ? tokens.activeBorder : tokens.hairline,
                    width: 0.85,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 19,
                          color: tokens.accentInk,
                        ),
                        Expanded(
                          child: Text(
                            t('AI 音乐画像', 'Music profile'),
                            style: NeonTypography.titleMedium(tokens),
                          ),
                        ),
                        if (hasPortrait)
                          NeonIconPill(
                            icon: Icons.more_horiz_rounded,
                            size: 36,
                            iconSize: 19,
                            color: tokens.muted,
                            tooltip: t('画像选项', 'Profile options'),
                            onPressed: () {
                              showNeonActionSheet(
                                context,
                                title: t('画像管理', 'Manage profile'),
                                actions: [
                                  NeonActionItem(
                                    icon: Icons.delete_outline_rounded,
                                    label: t(
                                      '移除 AI 画像及其偏好',
                                      'Remove AI profile and its preferences',
                                    ),
                                    subtitle: t(
                                      '保留手动锁定偏好与收听记录',
                                      'Manual locks and listening history stay intact',
                                    ),
                                    destructive: true,
                                    onTap: () async {
                                      final ok = await showNeonConfirmSheet(
                                        context,
                                        title: t(
                                          '移除 AI 画像？',
                                          'Remove AI profile?',
                                        ),
                                        message: t(
                                          '同时移除画像生成的偏好，保留手动设置和收听记录。',
                                          'This also removes profile suggestions. Manual preferences and listening history are kept.',
                                        ),
                                        confirmLabel: t('移除', 'Remove'),
                                        cancelLabel: t('取消', 'Cancel'),
                                        destructive: true,
                                        icon: Icons.delete_outline_rounded,
                                      );
                                      if (ok && context.mounted) {
                                        await mobileSenseGuard(
                                          context,
                                          () => j.confirm([], portrait: ''),
                                        );
                                      }
                                    },
                                  ),
                                ],
                              );
                            },
                          ),
                      ],
                    ),
                    if (hasPortrait && j.corrected)
                      NeonStatusPill(
                        label: t(
                          '你修正过偏好，选歌时已停用下方旧摘要',
                          'Summary paused after your correction',
                        ),
                        tone: NeonStatusTone.warning,
                        icon: Icons.info_outline_rounded,
                      ),
                    if (hasPortrait)
                      _MobileProfileText(
                        key: ValueKey(j.portrait),
                        text: j.portrait,
                      )
                    else
                      Text(
                        c.hasModel
                            ? t(
                                '结合收藏与听歌记录生成，确认后保存。',
                                'Generated from your music and saved after review.',
                              )
                            : t(
                                '连接 AI 服务后可生成音乐画像。',
                                'Connect an AI service to build a profile.',
                              ),
                        style: NeonTypography.bodySmall(tokens),
                      ),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (c.hasModel || hasPortrait)
                          NeonPillButton(
                            key: const ValueKey('mobile-sense-build-portrait'),
                            label: hasPortrait
                                ? t('更新音乐画像', 'Update profile')
                                : t('生成音乐画像', 'Build music profile'),
                            icon: hasPortrait
                                ? Icons.refresh_rounded
                                : Icons.auto_awesome_outlined,
                            compact: true,
                            onPressed: () => _openPortrait(),
                          ),
                        if (!c.hasModel)
                          NeonPillButton(
                            label: t('连接 AI 服务', 'Connect AI service'),
                            icon: Icons.hub_outlined,
                            tone: NeonButtonTone.tonal,
                            compact: true,
                            onPressed: widget.onAiSettings,
                          ),
                        if (hasPortrait)
                          MobilePortraitUpdateBadge(j.portraitUpdatedAt),
                      ],
                    ),
                    if (hasPortrait) ...[
                      Divider(
                        height: 1,
                        thickness: 0.75,
                        color: tokens.hairline,
                      ),
                      _MobileAxesSection(
                        controller: c,
                        onAnalyzeAxis: (id) => _openPortrait(focus: id),
                      ),
                    ],
                  ],
                ),
              ),

              if (hasActivity) _MobileRecentListeningCard(controller: c),

              // Quick Access to Local Markdown Memory Files & Daily Mix
              NeonGroupCard(
                title: t('延伸入口', 'More'),
                children: [
                  NeonListRow(
                    icon: Icons.insights_rounded,
                    title: t('每日推荐与准备度', 'Daily mix & readiness'),
                    valueText: c.canDaily
                        ? t('AI 已开启', 'AI on')
                        : '${(c.progress.fraction * 100).floor()}%',
                    showChevron: true,
                    onTap: _openDaily,
                  ),
                  if (j.directory != null || j.documents.isNotEmpty)
                    NeonListRow(
                      icon: Icons.folder_outlined,
                      title: t('本地记忆文件', 'Local memory files'),
                      showChevron: true,
                      onTap: () => showMobileMemoryFilesSheet(context, c),
                    ),
                ],
              ),

              if (j.failed || c.memory.writeFailed || c.interactions.failed)
                NeonBanner(
                  message: t(
                    '记忆文件读写失败，请检查本机存储格式与权限。',
                    'Failed to read or write memory files. Check storage permissions.',
                  ),
                  tone: NeonNoticeTone.danger,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreferences(BuildContext context) {
    final tokens = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final notes = c.journal.entries;
    final rules = c.book.rules;

    return SingleChildScrollView(
      key: const PageStorageKey('mobile-memory-preferences'),
      padding: EdgeInsets.fromLTRB(pad, 14, pad, metrics.padding.bottom + 24),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: metrics.maxContentWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              // Quick natural language preference input
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: NeonRadius.card,
                  border: Border.all(color: tokens.hairline, width: 0.8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    Text(
                      t('添加偏好', 'Add preference'),
                      style: NeonTypography.titleMedium(tokens)
                          .copyWith(fontSize: 15.5),
                    ),
                    Row(
                      spacing: 8,
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey(
                              'mobile-sense-preference-input',
                            ),
                            controller: _prefInput,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _submitQuickPreference(),
                            decoration: InputDecoration(
                              hintText: t(
                                '例如：多听粤语、少听摇滚',
                                'e.g. prefer Adele, less rock',
                              ),
                            ),
                          ),
                        ),
                        NeonIconPill(
                          icon: Icons.arrow_forward_rounded,
                          filled: true,
                          active: true,
                          tooltip: t('添加偏好', 'Add preference'),
                          onPressed: _submitQuickPreference,
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              if (notes.isEmpty)
                NeonEmptyState(
                  icon: Icons.favorite_border_rounded,
                  title: t('还没有偏好', 'No preferences yet'),
                  description: '',
                  primaryLabel: t('手动添加偏好', 'Add preference'),
                  primaryIcon: Icons.add_rounded,
                  onPrimary: () => showMobileEditNoteSheet(context, c),
                )
              else
                NeonGroupCard(
                  title: t(
                    '歌手与风格偏好 (${notes.length})',
                    'Artists & styles (${notes.length})',
                  ),
                  dividerIndent: 16,
                  children: [
                    for (final note in notes) _buildNoteRow(context, note),
                  ],
                ),

              if (rules.isNotEmpty)
                NeonGroupCard(
                  title: t(
                    '全局与场景排除规则 (${rules.length})',
                    'Exclusion rules (${rules.length})',
                  ),
                  children: [
                    for (final rule in rules)
                      NeonListRow(
                        icon: Icons.block_rounded,
                        title: describeIntent(rule, english: c.english),
                        subtitle: rule.scene.isEmpty
                            ? t('全部场景生效', 'All scenes')
                            : t('仅在「${rule.scene}」生效', '${rule.scene} only'),
                        trailing: NeonIconPill(
                          icon: Icons.close_rounded,
                          size: 38,
                          iconSize: 18,
                          color: tokens.muted,
                          tooltip: t('删除规则', 'Forget rule'),
                          onPressed: () => mobileSenseGuard(
                            context,
                            () => c.book.forgetRule(rule),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoteRow(BuildContext context, TasteNote n) {
    final tokens = context.neon;
    final j = c.journal;
    final support = j.supportFor(n);
    final meta = [
      n.recording.isNotEmpty
          ? t('录音', 'Recording')
          : n.tag
          ? t('标签', 'Tag')
          : t('歌手', 'Artist'),
      if (n.scene.isNotEmpty) n.scene,
      n.locked
          ? t('已锁定', 'Locked')
          : n.until != null
          ? t(
              'AI · 有效至 ${n.until!.toLocal().toString().split(' ').first}',
              'AI · Until ${n.until!.toLocal().toString().split(' ').first}',
            )
          : j.fromPortrait(n)
          ? t('来自画像', 'From profile')
          : c.learning
          ? t('本地学习', 'Learned locally')
          : t('已暂停使用', 'Paused'),
      if (support != null) ...[
        t('${support.days} 天', '${support.days} days'),
        if (n.tag) t('${support.artists} 位歌手', '${support.artists} artists'),
        t(
          '${support.platform ? "至少 " : ""}${support.works} 首',
          '${support.platform ? "≥ " : ""}${support.works} tracks',
        ),
      ],
    ].join(' · ');

    return NeonListRow(
      leading: NeonStatusPill(
        label: n.less ? t('少听', 'Less') : t('多听', 'More'),
        tone: n.less ? NeonStatusTone.warning : NeonStatusTone.accent,
        compact: true,
      ),
      title: n.value,
      subtitle: meta,
      onTap: n.recording.isNotEmpty
          ? null
          : () => showMobileEditNoteSheet(context, c, old: n),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (n.recording.isEmpty)
            NeonIconPill(
              icon: n.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
              size: 36,
              iconSize: 18,
              active: n.locked,
              color: n.locked ? tokens.accentInk : tokens.subtle,
              tooltip: n.locked ? t('解锁', 'Unlock') : t('锁定', 'Lock'),
              onPressed: () =>
                  mobileSenseGuard(context, () => j.edit(n, n.pin(!n.locked))),
            ),
          NeonIconPill(
            icon: Icons.delete_outline_rounded,
            size: 36,
            iconSize: 18,
            color: tokens.subtle,
            tooltip: t('删除', 'Delete'),
            onPressed: () => mobileSenseGuard(context, () => j.edit(n, null)),
          ),
        ],
      ),
    );
  }

  Widget _buildQa(BuildContext context) {
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final log = c.interactions;
    final answers = log.current.toList();
    final activeSet = c.activeAnswers;
    final freqLabels = [
      t('仅手动', 'Manual'),
      t('适中', 'Moderate'),
      t('活跃', 'Active'),
      t('更常问', 'Frequent'),
    ];
    final freqDesc = [
      t('仅在你点「现在问我」时提问。', 'Only asks when you tap Ask me now.'),
      t('每听约 10 首，有值得确认的偏好时再问。', 'After about 10 tracks, only if useful.'),
      t('每听约 4 首，有值得确认的偏好时再问。', 'After about 4 tracks, only if useful.'),
      t(
        '主动听歌、收藏或反复跳过同一首时才可能提问。一天内不重复问同一首。',
        'May ask about songs you choose, save, or repeatedly skip. Once per track per day.',
      ),
    ];

    return SingleChildScrollView(
      key: const PageStorageKey('mobile-memory-qa'),
      padding: EdgeInsets.fromLTRB(pad, 14, pad, metrics.padding.bottom + 24),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: metrics.maxContentWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (c.pendingQuestion case final q?)
                MobileSenseLearningCard(controller: c, prompt: q)
              else if (c.askingAI)
                MobileSenseProgressCard(
                  activity: c.followUpProgress,
                  compact: true,
                  fallbackStatus: t('正在准备互动问题…', 'Preparing a question…'),
                  onCancel: c.dismissQuestion,
                ),

              if (!c.learning)
                NeonEmptyState(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: t('开启学习后可使用互动提问', 'Enable learning for Q&A'),
                  description: '',
                  primaryLabel: t('去开启学习', 'Learning settings'),
                  onPrimary: _openPrivacy,
                )
              else ...[
                NeonGroupCard(
                  title: t('偶尔问问我', 'Ask about my taste'),
                  footer: !log.paused ? freqDesc[log.frequency.index] : null,
                  children: [
                    NeonListRow(
                      icon: Icons.question_answer_outlined,
                      title: t('开启互动提问', 'Interactive prompts'),
                      subtitle: log.paused
                          ? t('互动已暂停', 'Prompts paused')
                          : null,
                      trailing: Switch(
                        value: !log.paused,
                        onChanged: (v) => mobileSenseGuard(
                          context,
                          () => c.configureInteractions(
                            log.frequency,
                            paused: !v,
                          ),
                        ),
                      ),
                    ),
                    if (!log.paused) ...[
                      NeonListRow(
                        icon: Icons.schedule_rounded,
                        title: t('提问频率', 'Prompt frequency'),
                        valueText: freqLabels[log.frequency.index],
                        stackedBottom: NeonSegmentedControl<LearningFrequency>(
                          selected: log.frequency,
                          onChanged: (f) => mobileSenseGuard(
                            context,
                            () => c.configureInteractions(f),
                          ),
                          segments: [
                            for (final f in LearningFrequency.values)
                              NeonSegment(value: f, label: freqLabels[f.index]),
                          ],
                        ),
                      ),
                      if (c.hasModel)
                        NeonListRow(
                          icon: Icons.auto_awesome_outlined,
                          title: t('AI 选题', 'AI questions'),
                          subtitle: t(
                            '仅本机问题不足时调用 AI',
                            'Used only when local prompts are not enough',
                          ),
                          trailing: Switch(
                            value: c.aiInteractions,
                            onChanged: (enabled) => mobileSenseGuard(context, () async {
                              if (!enabled) {
                                await c.setAiInteractions(null);
                                return;
                              }
                              await c.prepareDailyTarget();
                              if (!context.mounted || !c.hasModel) return;
                              final target = senseTarget(c.ai!);
                              final provider = tr(
                                context,
                                target.provider.label,
                                target.provider.englishLabel,
                              );
                              final accepted = await showNeonConfirmSheet(
                                context,
                                title: t('开启 AI 选题？', 'Enable AI questions?'),
                                icon: Icons.auto_awesome_rounded,
                                message: t(
                                  '本地能判断的直接问。需要 AI 帮忙区分听歌偏好时，会将已听歌曲的歌名、歌手、标签、时段、听歌行为、歌手近 7 天播放次数和最近最多 4 条问答发给 $provider（${target.model}），消耗 token。只记录你确认的选择。',
                                  'Local questions stay on device. For AI suggestions, $provider (${target.model}) receives track title, artist, tags, time of day, action, 7-day artist plays and up to 4 recent answers. Uses tokens.',
                                ),
                                confirmLabel: t('开启', 'Enable'),
                                cancelLabel: t('取消', 'Cancel'),
                              );
                              if (accepted && context.mounted) {
                                await c.setAiInteractions(target);
                              }
                            }),
                          ),
                        ),
                    ],
                  ],
                ),
                if (!log.paused &&
                    !c.askingAI &&
                    (c.pendingQuestion == null || c.questionDeferred))
                  NeonPillButton(
                    key: const ValueKey('mobile-sense-ask-now'),
                    label: c.questionDeferred
                        ? t('继续回答待答问题', 'Resume question')
                        : t('现在问我一个问题', 'Ask me now'),
                    icon: Icons.chat_outlined,
                    tone: NeonButtonTone.tonal,
                    expanded: true,
                    onPressed: () {
                      if (c.questionDeferred) {
                        c.resumeQuestion();
                      } else {
                        c.askNow();
                      }
                    },
                  ),
              ],

              // Saved Answers
              if (answers.isNotEmpty) ...[
                NeonSectionHeader(
                  title: t('我的回答', 'My answers'),
                  countLabel: '${answers.length}',
                  padding: const EdgeInsets.only(top: 4),
                ),
                for (final a in answers)
                  _buildAnswerCard(context, a, activeSet.contains(a)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAnswerCard(
    BuildContext context,
    LearningAnswer a,
    bool isActive,
  ) {
    final tokens = context.neon;
    final parts = mobileSenseAnswerParts(a.text);
    final scope = mobileSenseScopeText(context, a.scope);
    final effect = mobileSenseLearningEffect(
      context,
      c,
      a,
      superseded: !isActive,
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(color: tokens.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    if (parts.question.isNotEmpty)
                      Text(
                        parts.question,
                        style: NeonTypography.bodySmall(tokens),
                      ),
                    Text(
                      parts.answer,
                      style: NeonTypography.bodyLarge(tokens)
                          .copyWith(fontSize: 14.5),
                    ),
                  ],
                ),
              ),
              NeonIconPill(
                icon: Icons.more_horiz_rounded,
                size: 36,
                iconSize: 19,
                color: tokens.muted,
                tooltip: t('操作', 'Actions'),
                onPressed: () {
                  showNeonActionSheet(
                    context,
                    title: parts.answer,
                    actions: [
                      if (c.learning)
                        NeonActionItem(
                          icon: Icons.edit_outlined,
                          label: t('纠正或修改期限', 'Correct or edit duration'),
                          onTap: () => mobileSenseGuard(
                            context,
                            () => showMobileWriteLearningSheet(
                              context,
                              c,
                              const LearningPrompt(
                                LearningTopic.followUp,
                                '',
                                [],
                              ),
                              replace: a,
                            ),
                          ),
                        ),
                      if (c.learning &&
                          !c.interactions.paused &&
                          c.hasModel &&
                          c.budget.enabled)
                        NeonActionItem(
                          icon: Icons.auto_awesome_outlined,
                          label: t('让 AI 追问', 'Ask AI follow-up'),
                          onTap: () => mobileSenseGuard(
                            context,
                            () => confirmMobileAiFollowUp(context, c, a),
                          ),
                        ),
                      NeonActionItem(
                        icon: Icons.delete_outline_rounded,
                        label: t('删除回答', 'Delete answer'),
                        destructive: true,
                        onTap: () =>
                            mobileSenseGuard(context, () => c.forgetAnswer(a)),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              NeonStatusPill(
                label: scope,
                tone: NeonStatusTone.neutral,
                compact: true,
              ),
              NeonStatusPill(
                label: effect,
                tone: isActive ? NeonStatusTone.accent : NeonStatusTone.warning,
                compact: true,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Overview Cards: Learning Status, 10-Axis Profile, Recent Listening
// ---------------------------------------------------------------------------

class _MobileLearningStatusCard extends StatelessWidget {
  const _MobileLearningStatusCard({
    required this.controller,
    required this.onOpenPrivacy,
  });

  final SenseController controller;
  final VoidCallback onOpenPrivacy;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final tokens = context.neon;
    String t(String zh, String en) => tr(context, zh, en);
    final journal = c.journal;
    final learned = journal.entries
        .where((n) => journal.supportFor(n) != null)
        .toList();
    final main = learned.where((n) => n.scene.isEmpty).firstOrNull;
    final support = main == null ? null : journal.supportFor(main);
    final resumeCloud =
        c.daily.recipient.isNotEmpty || c.interactions.aiRecipient.isNotEmpty;
    final canEnable =
        c.ready && c.store.historyEnabled && c.plugins.firstRecommender != null;
    final observing = journal.observing;
    final week = c.memory.week;
    final activeAnswers = c.activeAnswers.length;
    final showPlatformMetric =
        c.memory.platformLearning ||
        week.platformDays.isNotEmpty ||
        c.connected;

    final title = !c.memory.enabled
        ? t('本机学习已关闭', 'On-device learning is off')
        : !c.learning
        ? t('学习已暂停', 'Learning paused')
        : learned.isEmpty
        ? t('正在了解你的听歌习惯', 'Learning from your listening')
        : t(
            '从听歌记录学到 ${learned.length} 条偏好',
            '${learned.length} preferences learned from plays',
          );

    return Container(
      key: const ValueKey('mobile-sense-learning-status'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(color: tokens.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 8,
            children: [
              Icon(
                c.learning
                    ? Icons.graphic_eq_rounded
                    : Icons.pause_circle_outline_rounded,
                size: 19,
                color: c.learning ? tokens.accentInk : tokens.muted,
              ),
              Expanded(
                child: Text(title, style: NeonTypography.titleMedium(tokens)),
              ),
              NeonStatusPill(
                label: c.learning ? t('学习中', 'Active') : t('已暂停', 'Paused'),
                tone: c.learning
                    ? NeonStatusTone.success
                    : NeonStatusTone.neutral,
                showDot: true,
                compact: true,
              ),
            ],
          ),
          if (!c.learning) ...[
            Text(
              !c.store.historyEnabled
                  ? t(
                      '请先在设置中开启播放历史。',
                      'Turn on listening history in Settings first.',
                    )
                  : c.plugins.firstRecommender == null
                  ? t(
                      '启用推荐插件后可从听歌记录学习。',
                      'Enable the recommendation plugin to learn.',
                    )
                  : t(
                      '本地记录保留 90 天，平台明细仅本次使用。',
                      '90 days locally; streaming details stay in this session.',
                    ),
              style: NeonTypography.bodySmall(tokens),
            ),
            if (!c.memory.enabled && canEnable) ...[
              if (resumeCloud)
                Text(
                  t(
                    '恢复时，之前授权的 AI 互动或每日推荐也可能恢复并消耗用量。',
                    'Resuming may also resume authorized AI prompts or daily picks and use tokens.',
                  ),
                  style: NeonTypography.bodySmall(tokens)
                      .copyWith(color: tokens.warning),
                ),
              if (c.memory.platformLearning)
                Text(
                  t(
                    '已允许在本机跨账号保留平台歌手和场景汇总 90 天。',
                    'Artist and context summaries may be kept across accounts for 90 days.',
                  ),
                  style: NeonTypography.bodySmall(tokens),
                ),
              NeonPillButton(
                key: const ValueKey('mobile-sense-start-local-learning'),
                label: resumeCloud
                    ? t('恢复学习', 'Resume learning')
                    : t('开启本机学习', 'Start learning on this device'),
                icon: Icons.graphic_eq_rounded,
                expanded: true,
                onPressed: () =>
                    mobileSenseGuard(context, () => c.memory.setEnabled(true)),
              ),
            ],
          ] else ...[
            if (week.localPicks > 0 ||
                week.platformDays.isNotEmpty ||
                activeAnswers > 0 ||
                c.memory.events.isNotEmpty)
              Container(
                key: const ValueKey('mobile-sense-weekly-summary'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tokens.surfaceMuted,
                  borderRadius: NeonRadius.control,
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    _WeeklyMetricTile(
                      label: t('本机主动点播 · 7 天', 'Local picks · 7d'),
                      value: t('${week.localPicks} 次', '${week.localPicks}'),
                    ),
                    if (showPlatformMetric)
                      _WeeklyMetricTile(
                        label: c.memory.platformLearning
                            ? t('平台歌手 · 7 天', 'Streaming · 7d')
                            : t('本次平台歌手', 'This session'),
                        value: t(
                          '${week.platformDays.length} 位歌手',
                          '${week.platformDays.length} artists',
                        ),
                      ),
                    _WeeklyMetricTile(
                      label: t('生效的回答', 'Active answers'),
                      value: t('$activeAnswers 条', '$activeAnswers'),
                    ),
                  ],
                ),
              ),
            if (main != null && support != null) ...[
              Text(
                mobileSenseTasteBasis(context, support),
                style: NeonTypography.labelSmall(tokens)
                    .copyWith(color: tokens.accentInk),
              ),
              Text(
                t(
                  '其中有${support.platform ? "至少 " : ""}${support.works} 首${main.tag ? "「${main.value}」风格的歌" : "${main.value} 的歌"}，会优先推荐。',
                  'I’ll recommend more ${main.value} based on ${support.platform ? "at least " : ""}${support.works} tracks.',
                ),
                style: NeonTypography.bodySmall(tokens).copyWith(height: 1.5),
              ),
            ] else if (observing != null &&
                journal.eligible(TasteNote(observing.artist))) ...[
              Text(
                mobileSenseTasteBasis(context, observing.support),
                style: NeonTypography.labelSmall(tokens)
                    .copyWith(color: tokens.accentInk),
              ),
              Text(
                observing.support.works < 2
                    ? t(
                        '还不确定你是否也喜欢 ${observing.artist} 的其他歌，暂不记为长期偏好。',
                        'Waiting for more evidence before remembering ${observing.artist} long-term.',
                      )
                    : t(
                        '你选过 ${observing.artist} 的多首歌。再听一段时间，看看是否要长期多推荐这位歌手。',
                        'You chose several songs by ${observing.artist}. More picks can make this long-term.',
                      ),
                style: NeonTypography.bodySmall(tokens).copyWith(height: 1.5),
              ),
              if (observing.support.days >= 2 && observing.support.works < 2)
                NeonPillButton(
                  key: const ValueKey('mobile-sense-confirm-artist'),
                  label: t(
                    '也喜欢其他歌，记为长期偏好',
                    'Like their other songs · Remember artist',
                  ),
                  icon: Icons.push_pin_outlined,
                  tone: NeonButtonTone.tonal,
                  compact: true,
                  onPressed: c.busy
                      ? null
                      : () => mobileSenseGuard(context, () async {
                          final note = TasteNote(
                            observing.artist,
                            locked: true,
                          );
                          if (journal.eligible(note)) {
                            await journal.edit(null, note);
                          }
                        }),
                ),
            ],
            if (!c.memory.platformLearning &&
                c.memory.events.any((e) => e.id.startsWith('cloud:')))
              NeonPress(
                onTap: onOpenPrivacy,
                child: Text(
                  t(
                    '平台播放仅计本次 · 去开启保留歌手汇总 →',
                    'Platform plays are session only · Manage in Privacy →',
                  ),
                  style: NeonTypography.bodySmall(tokens)
                      .copyWith(color: tokens.accentInk),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _WeeklyMetricTile extends StatelessWidget {
  const _WeeklyMetricTile({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 96),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          Text(label, style: NeonTypography.labelSmall(t)),
          Text(
            value,
            style: NeonTypography.titleMedium(t)
                .copyWith(fontSize: 15.5, fontFeatures: NeonTypography.tabular),
          ),
        ],
      ),
    );
  }
}

class _MobileProfileText extends StatefulWidget {
  const _MobileProfileText({required this.text, super.key});
  final String text;

  @override
  State<_MobileProfileText> createState() => _MobileProfileTextState();
}

class _MobileProfileTextState extends State<_MobileProfileText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.neon;
    final style = NeonTypography.bodyMedium(tokens).copyWith(height: 1.6);
    return LayoutBuilder(
      builder: (ctx, box) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          textDirection: Directionality.of(ctx),
          textScaler: MediaQuery.textScalerOf(ctx),
          maxLines: 4,
        )..layout(maxWidth: box.maxWidth);
        final isLong = painter.didExceedMaxLines;
        painter.dispose();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            if (isLong && !_expanded)
              Text(
                widget.text,
                style: style,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              )
            else
              SelectableText(widget.text, style: style),
            if (isLong)
              NeonPillButton(
                label: _expanded
                    ? tr(ctx, '收起', 'Show less')
                    : tr(ctx, '展开全文', 'Read more'),
                icon: _expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                tone: NeonButtonTone.ghost,
                compact: true,
                onPressed: () => setState(() => _expanded = !_expanded),
              ),
          ],
        );
      },
    );
  }
}

class _MobileAxesSection extends StatelessWidget {
  const _MobileAxesSection({
    required this.controller,
    this.draft,
    this.focus,
    this.onAnalyzeAxis,
  });

  final SenseController controller;
  final List<TasteAxis>? draft;
  final String? focus;
  final ValueChanged<String>? onAnalyzeAxis;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final tokens = context.neon;
    String l(String zh, String en) => tr(context, zh, en);
    final saved = c.journal.axes;
    final values = draft == null ? saved : {for (final a in draft!) a.key: a};
    final keys = focus == null ? portraitAxes.keys : [focus!];

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final key in keys)
          _MobileAxisCard(
            controller: c,
            id: key,
            axis: values[key],
            preview: draft != null,
            onAnalyze: onAnalyzeAxis == null ? null : () => onAnalyzeAxis!(key),
          ),
        if (draft == null && c.journal.previousPortrait.isNotEmpty)
          MobileSenseDisclosureCard(
            icon: Icons.history_rounded,
            title: l('上次画像', 'Previous profile'),
            child: Text(
              c.journal.previousPortrait,
              style: NeonTypography.bodySmall(tokens).copyWith(height: 1.5),
            ),
          ),
      ],
    );

    if (focus != null) return content;
    return MobileSenseDisclosureCard(
      icon: Icons.tune_rounded,
      title: l(
        '口味分析 · ${values.length} / ${portraitAxes.length} 项有线索',
        'Taste dimensions · ${values.length} / ${portraitAxes.length}',
      ),
      child: content,
    );
  }
}

class _MobileAxisCard extends StatelessWidget {
  const _MobileAxisCard({
    required this.controller,
    required this.id,
    required this.axis,
    required this.preview,
    this.onAnalyze,
  });

  final SenseController controller;
  final String id;
  final TasteAxis? axis;
  final bool preview;
  final VoidCallback? onAnalyze;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final tokens = context.neon;
    String l(String zh, String en) => tr(context, zh, en);
    final a = axis;
    final old = preview ? c.journal.axes[id]?.text : a?.previous;
    final (stateLabel, stateTone) = switch (a?.trust) {
      null => (l('证据不足', 'Unknown'), NeonStatusTone.neutral),
      AxisTrust.confirmed => (l('已确认', 'Confirmed'), NeonStatusTone.success),
      AxisTrust.supported => (l('多处支持', 'Supported'), NeonStatusTone.accent),
      AxisTrust.rejected => (l('已否定', 'Rejected'), NeonStatusTone.danger),
      AxisTrust.tentative => (l('待验证', 'Tentative'), NeonStatusTone.warning),
    };
    final change = a == null
        ? ''
        : old == null || old.isEmpty
        ? l('新增', 'New')
        : old != a.text
        ? l('有变化', 'Changed')
        : '';

    return MobileSenseDisclosureCard(
      key: ValueKey('mobile-axis-$id-$preview'),
      initiallyExpanded: preview && a != null,
      title:
          '${mobileSenseAxisLabel(context, id)} · $stateLabel${change.isEmpty ? "" : " · $change"}',
      subtitle: a?.text,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (a == null)
            Text(
              l(
                '暂时没有可靠依据，可以补充自己的判断。',
                'Not enough evidence yet. Add your own preference.',
              ),
              style: NeonTypography.bodySmall(tokens),
            )
          else
            Row(
              spacing: 8,
              children: [
                NeonStatusPill(
                  label: stateLabel,
                  tone: stateTone,
                  compact: true,
                ),
                if (change.isNotEmpty)
                  NeonStatusPill(
                    label: change,
                    tone: NeonStatusTone.neutral,
                    compact: true,
                  ),
              ],
            ),
          if (a != null)
            Text(
              a.text,
              style: NeonTypography.bodyMedium(tokens).copyWith(
                decoration: a.trust == AxisTrust.rejected
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
          if (old != null && old.isNotEmpty && old != a?.text)
            Text(
              l('之前 · $old', 'Previously · $old'),
              style: NeonTypography.bodySmall(tokens)
                  .copyWith(color: tokens.subtle),
            ),
          if (a != null)
            for (final group in [
              (l('依据', 'Evidence'), a.sources),
              (l('反例', 'Counterexamples'), a.against),
            ])
              if (group.$2.isNotEmpty) ...[
                Text(
                  group.$1,
                  style: NeonTypography.labelSmall(tokens)
                      .copyWith(color: tokens.accentInk),
                ),
                for (final line in group.$2)
                  Text(
                    '• $line',
                    style: NeonTypography.bodySmall(tokens)
                        .copyWith(height: 1.45),
                  ),
              ],
          if (a != null && a.question.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: tokens.surfaceMuted,
                borderRadius: NeonRadius.control,
              ),
              child: Text(
                a.question,
                style: NeonTypography.bodySmall(tokens)
                    .copyWith(color: tokens.ink),
              ),
            ),
          if (!preview)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (a != null && a.trust != AxisTrust.confirmed)
                  NeonPillButton(
                    label: l('准确', 'Confirm'),
                    icon: Icons.check_rounded,
                    tone: NeonButtonTone.tonal,
                    compact: true,
                    onPressed: () => mobileSenseGuard(
                      context,
                      () => c.journal.reviewAxis(
                        TasteAxis(
                          id,
                          a.text,
                          trust: AxisTrust.confirmed,
                          sources: a.sources,
                          against: a.against,
                        ),
                      ),
                    ),
                  ),
                if (a != null && a.trust != AxisTrust.rejected)
                  NeonPillButton(
                    label: l('不准确', 'Reject'),
                    icon: Icons.close_rounded,
                    tone: NeonButtonTone.secondary,
                    compact: true,
                    onPressed: () => mobileSenseGuard(
                      context,
                      () => c.journal.reviewAxis(
                        TasteAxis(
                          id,
                          a.text,
                          trust: AxisTrust.rejected,
                          sources: a.sources,
                          against: a.against,
                        ),
                      ),
                    ),
                  ),
                NeonPillButton(
                  label: l('补充或纠正', 'Correct'),
                  tone: NeonButtonTone.secondary,
                  compact: true,
                  onPressed: () => showMobileEditAxisSheet(context, c, id, a),
                ),
                if (onAnalyze != null)
                  NeonPillButton(
                    label: l('单独分析', 'Analyze'),
                    tone: NeonButtonTone.ghost,
                    compact: true,
                    onPressed: onAnalyze,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _MobileRecentListeningCard extends StatelessWidget {
  const _MobileRecentListeningCard({required this.controller});
  final SenseController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final tokens = context.neon;
    String l(String zh, String en) => tr(context, zh, en);
    final trends = c.trends;
    final top = trends.take(4).toList()
      ..sort((a, b) => b.last.compareTo(a.last));
    final today = DateUtils.dateOnly(DateTime.now());
    final previous = DateTime(today.year, today.month, today.day - 1);

    String dateTag(DateTime d) {
      if (!d.isBefore(today)) return l('今天', 'Today');
      if (!d.isBefore(previous)) return l('昨天', 'Yesterday');
      return '${d.month}/${d.day}';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(color: tokens.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (c.store.audio case final index? when c.learning)
            ListenableBuilder(
              listenable: index,
              builder: (context, _) {
                if (index.incomplete || c.memory.events.length < 6) {
                  return const SizedBox.shrink();
                }
                final trend = localTempoTrend(
                  tracks: index.tracks,
                  events: c.memory.events,
                  vector: index.vector,
                  now: DateTime.now(),
                );
                if (trend == null ||
                    trend.previous == null ||
                    (trend.median - trend.previous!).abs() < 10) {
                  return const SizedBox.shrink();
                }
                return NeonStatusPill(
                  icon: Icons.speed_rounded,
                  tone: NeonStatusTone.accent,
                  label: trend.median > trend.previous!
                      ? l(
                          '这周本机点播节奏更快 (~${trend.median} BPM)',
                          'Faster local picks this week (~${trend.median} BPM)',
                        )
                      : l(
                          '这周本机点播节奏更慢 (~${trend.median} BPM)',
                          'Slower local picks this week (~${trend.median} BPM)',
                        ),
                );
              },
            ),
          if (top.isNotEmpty) ...[
            Text(
              l('最近常听 · 近 7 天', 'Recent artists · 7 days'),
              style: NeonTypography.titleMedium(tokens)
                  .copyWith(fontSize: 15.5),
            ),
            for (final a in top)
              NeonProgressMeter(
                label: '${a.artist} · ${dateTag(a.last)}',
                valueLabel: a.previous > 0
                    ? l(
                        '${a.plays} 次 (上周 ${a.previous})',
                        '${a.plays} (prev ${a.previous})',
                      )
                    : l('${a.plays} 次', '${a.plays} plays'),
                fraction: trends.first.plays == 0
                    ? 0
                    : a.plays / trends.first.plays,
              ),
          ],
          if (c.changes.isNotEmpty) ...[
            Text(
              l('最近的变化', 'Recent changes'),
              style: NeonTypography.titleMedium(tokens)
                  .copyWith(fontSize: 15.5),
            ),
            for (final e in c.changes)
              Row(
                spacing: 8,
                children: [
                  NeonStatusPill(label: dateTag(e.time), compact: true),
                  Expanded(
                    child: Text(
                      mobileSenseChangeText(context, e.artist, e.reason),
                      style: NeonTypography.bodySmall(tokens)
                          .copyWith(color: tokens.ink),
                    ),
                  ),
                ],
              ),
          ],
          if (c.book.rules.isNotEmpty)
            Text(
              '${l("已排除", "Exclusions")} · ${c.book.rules.map((i) => describeIntent(i, english: c.english)).join("、")}',
              style: NeonTypography.bodySmall(tokens),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Supporting Sheets: Edit Note, Edit Axis, Local Memory Files
// ---------------------------------------------------------------------------

/// Mobile bottom sheet for creating or editing a locked long-term preference.
Future<void> showMobileEditNoteSheet(
  BuildContext context,
  SenseController c, {
  TasteNote? old,
  TasteNote? draft,
}) async {
  String l(String zh, String en) => tr(context, zh, en);
  final initial = draft ?? old;
  var isTag = initial?.tag ?? false;
  var less = initial?.less ?? false;
  final nameController = TextEditingController(
    text: isTag ? '' : (initial?.value ?? ''),
  );
  var selectedTag = isTag ? initial!.value : senseTags.first;
  var scene = old?.scene ?? '';

  await showNeonSheet<void>(
    context,
    waitForDismissal: true,
    maxHeightFraction: 0.90,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final tokens = ctx.neon;
        final pad = ctx.neonMetrics.pagePadding;
        final canSave = isTag || validTaste(nameController.text);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: old == null
                  ? l('确认长期偏好', 'Confirm preference')
                  : l('编辑长期偏好', 'Edit preference'),
              subtitle: less ? l('不移除收藏', 'Keeps favorites') : null,
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, 14, pad, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    NeonSegmentedControl<bool>(
                      selected: isTag,
                      onChanged: (v) => setSheetState(() => isTag = v),
                      segments: [
                        NeonSegment(value: false, label: l('歌手', 'Artist')),
                        NeonSegment(value: true, label: l('标签', 'Tag')),
                      ],
                    ),
                    NeonSegmentedControl<bool>(
                      selected: less,
                      onChanged: (v) => setSheetState(() => less = v),
                      segments: [
                        NeonSegment(value: false, label: l('多听', 'More')),
                        NeonSegment(value: true, label: l('少听', 'Less')),
                      ],
                    ),
                    if (!isTag)
                      TextField(
                        controller: nameController,
                        maxLength: 80,
                        onChanged: (_) => setSheetState(() {}),
                        decoration: InputDecoration(
                          labelText: l('歌手名', 'Artist'),
                          hintText: l('输入歌手名称', 'Enter artist name'),
                        ),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          Text(
                            l(
                              '选择音乐标签 · $selectedTag',
                              'Music tag · $selectedTag',
                            ),
                            style: NeonTypography.labelSmall(tokens),
                          ),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final tag in senseTags)
                                NeonChip(
                                  label: tag,
                                  selected: selectedTag == tag,
                                  onTap: () =>
                                      setSheetState(() => selectedTag = tag),
                                ),
                            ],
                          ),
                        ],
                      ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Text(
                          l('适用场景或时段', 'Scene or time'),
                          style: NeonTypography.labelSmall(tokens),
                        ),
                        NeonFilterChipBar<String>(
                          padding: EdgeInsets.zero,
                          selected: scene,
                          onSelected: (v) => setSheetState(() => scene = v),
                          items: [
                            for (final s in [
                              '',
                              ...senseScenes,
                              ...sensePeriods,
                            ])
                              NeonChipItem(
                                value: s,
                                label: s.isEmpty ? l('全部场景', 'All scenes') : s,
                              ),
                          ],
                        ),
                      ],
                    ),
                    Row(
                      spacing: 10,
                      children: [
                        Expanded(
                          child: NeonPillButton(
                            label: l('取消', 'Cancel'),
                            tone: NeonButtonTone.secondary,
                            expanded: true,
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ),
                        Expanded(
                          child: NeonPillButton(
                            label: l('保存并锁定', 'Save and lock'),
                            expanded: true,
                            onPressed: !canSave
                                ? null
                                : () => mobileSenseGuard(ctx, () async {
                                    await c.journal.edit(
                                      old,
                                      TasteNote(
                                        isTag
                                            ? selectedTag
                                            : nameController.text.trim(),
                                        scene: scene,
                                        tag: isTag,
                                        less: less,
                                        locked: true,
                                      ),
                                    );
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                  }),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  nameController.dispose();
}

/// Mobile bottom sheet for manually correcting one portrait taste dimension.
Future<void> showMobileEditAxisSheet(
  BuildContext context,
  SenseController c,
  String id,
  TasteAxis? axis,
) async {
  String l(String zh, String en) => tr(context, zh, en);
  final input = TextEditingController();
  final old = c.journal.portraitInputs;
  final savedText = await showNeonSheet<String>(
    context,
    waitForDismissal: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final tokens = ctx.neon;
        final pad = ctx.neonMetrics.pagePadding;
        final trimmed = input.text.trim();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(title: mobileSenseAxisLabel(ctx, id)),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, 14, pad, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    if (axis != null)
                      Text(axis.text, style: NeonTypography.bodySmall(tokens)),
                    if (axis?.question.isNotEmpty == true)
                      Text(
                        axis!.question,
                        style: NeonTypography.bodySmall(tokens)
                            .copyWith(color: tokens.ink),
                      ),
                    TextField(
                      controller: input,
                      autofocus: true,
                      maxLength: 240,
                      minLines: 2,
                      maxLines: 4,
                      onChanged: (_) => setSheetState(() {}),
                      decoration: InputDecoration(
                        hintText: l('我更在意…', 'What matters to me…'),
                      ),
                    ),
                    Row(
                      spacing: 10,
                      children: [
                        Expanded(
                          child: NeonPillButton(
                            label: l('取消', 'Cancel'),
                            tone: NeonButtonTone.secondary,
                            expanded: true,
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ),
                        Expanded(
                          child: NeonPillButton(
                            label: l('保存', 'Save'),
                            expanded: true,
                            onPressed: PortraitCorpus.safe(trimmed)
                                ? () => Navigator.of(ctx).pop(trimmed)
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  input.dispose();
  if (savedText != null && context.mounted && old == c.journal.portraitInputs) {
    await mobileSenseGuard(
      context,
      () => c.journal.reviewAxis(
        TasteAxis(id, savedText, trust: AxisTrust.confirmed),
      ),
    );
  }
}

/// Mobile bottom sheet for read-only inspection of Markdown memory files.
Future<void> showMobileMemoryFilesSheet(
  BuildContext context,
  SenseController c,
) {
  final j = c.journal;
  final fileKeys = [
    'MEMORY.md',
    'PROFILE.md',
    'RULES.md',
    ...(j.documents.keys.where((k) => k.startsWith('memories/')).toList()
      ..sort((a, b) => b.compareTo(a))),
  ];
  return showNeonSheet<void>(
    context,
    maxHeightFraction: 0.90,
    builder: (ctx) {
      final tokens = ctx.neon;
      final pad = ctx.neonMetrics.pagePadding;
      String l(String zh, String en) => tr(ctx, zh, en);

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NeonSheetHeader(
            title: l('本地记忆文件', 'Local memory files'),
            subtitle: l('只读预览', 'Read-only'),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(pad, 14, pad, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  if (j.directory != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: tokens.surfaceMuted,
                        borderRadius: NeonRadius.control,
                        border: Border.all(color: tokens.hairline, width: 0.75),
                      ),
                      child: Row(
                        spacing: 8,
                        children: [
                          Expanded(
                            child: SelectableText(
                              j.directory!.path,
                              style: NeonTypography.bodySmall(tokens)
                                  .copyWith(fontSize: 11.5),
                            ),
                          ),
                          NeonIconPill(
                            icon: Icons.copy_rounded,
                            size: 36,
                            iconSize: 17,
                            tooltip: l('复制路径', 'Copy path'),
                            onPressed: () {
                              unawaited(
                                Clipboard.setData(
                                  ClipboardData(text: j.directory!.path),
                                ),
                              );
                              showNeonToast(
                                ctx,
                                l('已复制目录路径', 'Directory path copied'),
                                tone: NeonNoticeTone.success,
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  for (final file in fileKeys)
                    MobileSenseDisclosureCard(
                      icon: Icons.description_outlined,
                      title: file,
                      child: SelectableText(
                        (j.documents[file] ?? '').trim().isEmpty
                            ? l('（暂无内容）', '(Empty)')
                            : j.documents[file]!,
                        style: NeonTypography.bodySmall(tokens)
                            .copyWith(fontSize: 12, height: 1.5),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

// ---------------------------------------------------------------------------
// Conversational Music Portrait Wizard Subpage
// ---------------------------------------------------------------------------

/// Full mobile conversational wizard for building or updating the AI music
/// profile, reviewing send contents, chatting across multiple turns, toggling
/// 7-day trial directions, and explicitly confirming before writing to memory.
class MobileSensePortraitPage extends StatefulWidget {
  const MobileSensePortraitPage({
    required this.controller,
    required this.onAiSettings,
    super.key,
    this.onOpenPrivacy,
    this.focus,
  });

  final SenseController controller;
  final VoidCallback onAiSettings;
  final VoidCallback? onOpenPrivacy;
  final String? focus;

  @override
  State<MobileSensePortraitPage> createState() =>
      _MobileSensePortraitPageState();
}

class _MobileSensePortraitPageState extends State<MobileSensePortraitPage> {
  SenseController get c => widget.controller;
  final _op = AccountOperation();
  final _answer = TextEditingController();
  final _skippedTrials = <String>{};
  final _dialogue = <Map<String, String>>[];
  final _completedBatches = <Object, List<Object>>{};

  bool _loading = false;
  bool _online = false;
  bool _analyzing = false;
  bool _named = false;
  bool _reused = false;
  bool _estimatedChat = false;
  int _chatTokens = 0;
  int _failures = 0;
  int _pages = 0;
  int _items = 0;
  String _skill = '';
  String? _lastUsage;
  String? _analysisStep;
  String? _error;
  SenseActivity? _progress;
  late bool _learn = c.memory.enabled;
  late bool _remember = c.memory.platformLearning;
  List<SenseSong> _rows = const [];
  late ProfileSnapshot _snapshot;
  PortraitRequest? _request;
  PortraitRequest? _analyzed;
  PortraitSample? _sample;
  SenseTarget? _recipient;
  MusicPortrait? _draft;

  bool get _busy => _loading || _analyzing;
  bool get _replying =>
      _named && _draft != null && _answer.text.trim().isNotEmpty;

  Map<String, String> get _turn => {
    if (_draft!.question case final question?)
      'question': question
    else
      'context': _draft!.summary,
    'answer': _answer.text.trim(),
  };

  String t(String zh, String en) => tr(context, zh, en);

  @override
  void initState() {
    super.initState();
    c.beginProfileDialog();
    _localSnapshot();
    _loadSkill();
  }

  @override
  void dispose() {
    _op.cancel();
    c.endProfileDialog();
    _answer.dispose();
    super.dispose();
  }

  void _localSnapshot() {
    _online = false;
    _pages = _items = _failures = 0;
    _named = false;
    _skippedTrials.clear();
    _answer.clear();
    _dialogue.clear();
    _draft = null;
    _analyzed = null;
    final catalog = c.portraitCatalog()
      ..snapshot(
        includeHistory: c.learning,
        includePlatforms: false,
        portrait: true,
      );
    _snapshot = c.captureProfile();
    _rows = catalog
        .songs(verifiedOnly: true)
        .where((s) => s.id.startsWith('local:'))
        .toList();
  }

  void _refreshInputs() {
    _completedBatches.clear();
    _localSnapshot();
    _prepare();
    _error = t(
      '账号或记忆已变化，已重新读取本地样本。请确认范围后再分析。',
      'Account or memory changed. Local samples refreshed. Review the scope before analyzing again.',
    );
  }

  Future<void> _loadSkill() async {
    try {
      _skill = await rootBundle.loadString(portraitAsset, cache: false);
      if (mounted) setState(_prepare);
    } catch (_) {
      if (mounted) {
        setState(() => _error = t('画像规则加载失败', 'Profile rules unavailable'));
      }
    }
  }

  void _compose(String value) {
    _answer.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(_prepare);
  }

  void _prepare() {
    _request = null;
    _error = null;
    if (_skill.isEmpty) return;
    if (_draft != null) {
      _request = _replying ? _analyzed!.followUp(_draft!, _turn) : _analyzed;
      if (_replying &&
          c.budget.limit != SenseBudget.unlimited &&
          _request!.reservation > c.budget.limit - c.budget.used) {
        _error = t(
          '今日额度不足。清空未发送的回答后可确认当前画像，或在设置中调整额度。',
          'Not enough budget to continue chatting. Clear your unsent reply to confirm this draft or adjust the daily budget.',
        );
        _request = null;
      }
      return;
    }
    try {
      if (_snapshot.guard == c.analysisGuard) _snapshot = c.captureProfile();
      _sample = portraitSample(
        _rows,
        c.learning ? c.memory.events : null,
        platform: _online,
        failures: _failures,
        pages: _pages,
        items: _items,
        rules: c.book.rules,
        eligible: c.journal.eligible,
      );
      _request = portraitRequest(
        _skill,
        _sample!,
        english: c.english,
        named: _named,
        focus: widget.focus,
        previous: c.journal.axes.values.toList(),
        answers: c.profileAnswers,
        allowLargeInput:
            c.budget.localTest && c.budget.limit == SenseBudget.unlimited,
        available: c.budget.limit == SenseBudget.unlimited
            ? 0x7fffffff
            : c.budget.limit - c.budget.used,
        seen: _named ? const {} : c.journal.seen,
        old: c.journal.entries.where((n) => n.until != null).toList(),
      );
    } on StateError catch (e) {
      final needed = e.message.split(':').last;
      _error = _named
          ? t(
              '完整清单至少需预留 $needed tokens，今日剩余额度不足。请在 XL Sense 设置中调整每日额度。尚未发送。',
              'The full list needs a reservation of at least $needed tokens. Adjust your daily budget in XL Sense settings. Nothing sent.',
            )
          : t(
              '今日额度不足以分析一条完整证据。',
              'Not enough budget for one complete finding.',
            );
    } on FormatException catch (e) {
      _error = switch (e.message) {
        'unchanged' => t(
          '证据没有变化，继续使用已确认画像。',
          'No new evidence. Keeping the confirmed profile.',
        ),
        _ => t(
          '缺少主动选择记录，请先收藏歌曲或加入平台样本。',
          'Add favorites or include platform samples.',
        ),
      };
    }
  }

  Future<void> _loadPlatformSamples() async {
    final progress = SenseActivity('', c.english)
      ..step(t('读取平台收藏和歌单', 'Loading platform favorites & playlists'));
    setState(() {
      _loading = true;
      _error = null;
      _progress = progress;
    });
    try {
      final before = c.analysisGuard;
      final catalog = c.portraitCatalog();
      await catalog.refresh(
        _op,
        includeDaily: false,
        allFavorites: true,
        fullLibrary: c.budget.limit == SenseBudget.unlimited,
      );
      if (!mounted) return;
      if (before != c.analysisGuard) {
        _refreshInputs();
        return;
      }
      progress.step(
        t('整理可用样本', 'Preparing music samples'),
        catalog.sampledItems > 0
            ? t(
                '已读取 ${catalog.sampledItems} 条',
                '${catalog.sampledItems} items',
              )
            : '',
      );
      _snapshot = c.captureProfile();
      catalog.snapshot(includeHistory: c.learning, portrait: true);
      _failures = catalog.failures;
      _pages = catalog.sampledPages;
      _items = catalog.sampledItems;
      _rows = catalog.songs(verifiedOnly: true);
      _online = true;
      _prepare();
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          if (identical(_progress, progress)) _progress = null;
        });
      }
    }
  }

  Future<void> _analyze(SenseTarget target) async {
    _analysisStep = null;
    final progress = SenseActivity('', c.english)
      ..step(
        target.model.isEmpty
            ? t('连接 AI 模型', 'Connecting to AI model')
            : _replying
            ? t('整理本轮回答', 'Preparing your answer')
            : t('准备音乐样本与偏好', 'Preparing music samples'),
        target.model.isEmpty
            ? tr(context, target.provider.label, target.provider.englishLabel)
            : _replying || _sample == null
            ? ''
            : t(
                '去重收藏 ${_sample!.favoriteCount} 首 · 已纳入 ${_sample!.includedCount} 首',
                '${_sample!.favoriteCount} favorites · ${_sample!.includedCount} included',
              ),
      );
    setState(() {
      _analyzing = true;
      _error = null;
      _progress = progress;
    });
    try {
      final req = _request!;
      final response = _replying ? _turn : null;
      if (response != null && _recipient != target) throw AiException.cancelled;
      if (!_snapshot.validFor(c)) throw AiException.cancelled;
      if (target.model.isEmpty) {
        final ai = c.ai!;
        await ai.prepare(target.provider);
        if (!mounted) return;
        if (ai.selected != target.provider || !c.hasModel) {
          throw AiException.needsSetup;
        }
        if (target.provider == AiProvider.chatgpt &&
            senseTarget(ai).model.isEmpty) {
          await ai.refreshModels();
          if (!mounted) return;
        }
        if (ai.selected != target.provider || senseTarget(ai).model.isEmpty) {
          throw AiException.needsSetup;
        }
        if (!_snapshot.validFor(c)) throw AiException.cancelled;
        target = senseTarget(ai);
      }
      final cacheKey = (_snapshot.guard, target, req.key);
      final cached = c.portraitCache;
      MusicPortrait result;
      if (cached != null &&
          cached.$1 == cacheKey &&
          !cached.$2.notes.any((n) => n.expired)) {
        progress.step(t('读取本次分析缓存', 'Loading cached analysis'));
        result = cached.$2;
        _reused = true;
        _lastUsage = '0';
      } else {
        final reply = await c.analyzeProfile(
          req,
          _op,
          target,
          progress: progress,
          valid: () => mounted && _snapshot.validFor(c),
          completed: _completedBatches,
          onStep: (i, count) {
            if (mounted) {
              setState(
                () => _analysisStep = i > count
                    ? t('交叉复核…', 'Reviewing…')
                    : t('分析第 $i / $count 批', 'Batch $i / $count'),
              );
            }
          },
          onUsage: (tokens, estimated) {
            _chatTokens += tokens;
            _estimatedChat |= estimated;
            progress.tokens += tokens;
            progress.estimated |= estimated;
            _reused = false;
            _lastUsage = '${estimated ? "≈" : ""}$tokens';
            c.portraitUsage = '$_lastUsage tokens';
          },
        );
        if (!mounted) return;
        _op.check();
        if (!_snapshot.validFor(c) || senseTarget(c.ai!) != target) {
          throw AiException.cancelled;
        }
        progress.step(t('校验画像与证据', 'Verifying profile & evidence'));
        result = parsePortrait(reply, req);
        result = (
          summary: result.summary,
          axes: result.axes,
          next: result.next,
          question: result.question,
          choices: result.choices,
          evidence: result.evidence,
          notes: result.notes
              .where(
                (n) =>
                    n.kind != 'explore' ||
                    n.locked ||
                    c.journal.eligible(n) &&
                        !c.book.rules.any(
                          (r) => r.excludedTags.contains(n.value),
                        ),
              )
              .toList(),
        );
        if (widget.focus != null &&
            !result.axes.any((a) => a.key == widget.focus)) {
          _error = t(
            '这个维度暂时缺少可靠证据，原有判断已保留。',
            'Not enough evidence for this dimension. Previous conclusion kept.',
          );
          return;
        }
        if (result.notes.isEmpty && result.axes.isEmpty) {
          _error = '${result.summary} ${result.question ?? result.next}';
          return;
        }
        _completedBatches.clear();
        c.portraitCache = (cacheKey, result);
      }
      if (response != null) {
        _dialogue.add(response);
        _answer.clear();
      } else {
        _dialogue.clear();
      }
      c.portraitTrace = (c.portraitGuard, req, result);
      _recipient = target;
      _analyzed = req;
      _draft = result;
      _prepare();
    } catch (e) {
      progress.markFailure();
      if (!mounted) return;
      if (e == AiException.cancelled && !_snapshot.validFor(c)) {
        _refreshInputs();
        return;
      }
      _error = switch (e) {
        AiException.cancelled => t(
          '分析中断，请检查 AI 连接后重试。原有记忆已保留。',
          'Analysis interrupted. Check the AI connection and retry. Memory unchanged.',
        ),
        AiException ex => t(ex.message, ex.english),
        FormatException(message: 'review-id') => t(
          '重试后仍有无效的证据编号，原画像已保留。',
          'Invalid evidence IDs after retry. Profile unchanged.',
        ),
        FormatException(message: 'review-json') => t(
          '重试后仍未收到完整的画像 JSON，原画像已保留。',
          'Invalid profile JSON after retry. Profile unchanged.',
        ),
        FormatException(message: 'review-evidence') => t(
          '重试后画像字段或依据仍不符合要求，原画像已保留。',
          'Profile fields or supporting evidence failed validation after retry. Profile unchanged.',
        ),
        FormatException() => t(
          '画像格式或证据校验未通过，已保留原有记忆。',
          'Invalid profile format or evidence. Memory unchanged.',
        ),
        StateError() => t('今日 AI 额度不足。请调整额度后再试。', 'Daily AI budget exceeded.'),
        _ => t(
          '未得到可用的音乐画像，请重试。原有记忆已保留。',
          'No usable profile returned. Your existing memory is unchanged.',
        ),
      };
      if (_analysisStep != null) {
        _error = '${_analysisStep!.replaceAll("…", "")} · $_error';
        if (_completedBatches.isNotEmpty) {
          _error =
              '$_error ${t("在此页面重试会复用已完成的相同批次。", "Retry here to reuse completed unchanged batches.")}';
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _analyzing = false;
          if (identical(_progress, progress)) _progress = null;
        });
      }
    }
  }

  Future<void> _handleClose() async {
    final current = _progress;
    if (current != null) {
      final stop = await showNeonConfirmSheet(
        context,
        title: _loading
            ? t('停止读取？', 'Stop loading?')
            : t('停止分析？', 'Stop analysis?'),
        message: t(
          '关闭后将丢失本次进度，已保存的画像不受影响。',
          'Closing discards this run. Your saved profile stays unchanged.',
        ),
        confirmLabel: t('停止并关闭', 'Stop and close'),
        cancelLabel: t('继续', 'Continue'),
        destructive: true,
        icon: Icons.stop_circle_outlined,
      );
      if (!mounted || !stop || !identical(current, _progress)) return;
      _op.cancel();
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _confirmDraft(MusicPortrait result) async {
    if (!c.hasModel ||
        !_snapshot.validFor(c) ||
        _recipient != senseTarget(c.ai!) ||
        result.notes.any((n) => !c.journal.eligible(n) || n.expired)) {
      setState(
        () => _error = t('数据已变化，请关闭后重新分析。', 'Data changed. Reopen to analyze.'),
      );
      return;
    }
    if (widget.focus case final key?) {
      await c.journal.reviewAxis(result.axes.firstWhere((a) => a.key == key));
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final trialEnd = DateTime.now().add(const Duration(days: 7));
    await c.journal.confirm(
      result.notes
          .where(
            (n) =>
                c.journal.eligible(n) &&
                (n.kind != 'explore' ||
                    n.locked ||
                    !_skippedTrials.contains(n.id)),
          )
          .map(
            (n) => n.kind == 'explore' && n.tag && !n.locked
                ? TasteNote(n.value, tag: true, kind: n.kind, until: trialEnd)
                : n,
          )
          .toList(),
      portrait: result.summary,
      axes: result.axes,
      seen: _analyzed!.signatures,
      preserve: c.journal.entries
          .where(
            (n) => n.until != null && !result.notes.any((v) => v.id == n.id),
          )
          .toList(),
    );
    if (_learn && _remember != c.memory.platformLearning) {
      await c.memory.setPlatformLearning(_remember);
    }
    await c.memory.setEnabled(_learn);
    c.portraitTrace = (c.portraitGuard, _analyzed!, result);
    if (mounted) {
      showNeonToast(
        context,
        t('已确认并保存音乐画像', 'Music profile saved'),
        tone: NeonNoticeTone.success,
      );
      Navigator.of(context).pop();
    }
  }

  Widget _buildRequestDisclosure(
    PortraitRequest req,
    SenseTarget target,
    MusicPortrait? result,
    bool reviewingDraft,
  ) {
    final tokens = context.neon;
    final provider = tr(
      context,
      target.provider.label,
      target.provider.englishLabel,
    );
    return MobileSenseDisclosureCard(
      icon: Icons.article_outlined,
      title: reviewingDraft
          ? t('查看判断依据', 'View evidence')
          : c.budget.limit == SenseBudget.unlimited
          ? t('查看实际发送内容', 'Review request')
          : t(
              '查看发送内容 · 至少需 ${mobileSenseNumber(req.reservation)} tokens',
              'Review request · min ${mobileSenseNumber(req.reservation)} tokens',
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(
            req.draft != null
                ? t(
                    '仅发送画像摘要、分项结论和本轮问答。',
                    'Only the profile summary, dimensions, and this turn are shared.',
                  )
                : _named
                ? t(
                    '发送作品信息、标签、收听统计、长期互动回答和历史画像分项给 $provider。不会上传音频、路径或账号凭据。',
                    'Song credits, listening totals, long-term answers, and prior dimensions go to $provider. No audio or credentials.',
                  )
                : t(
                    '仅向 $provider 发送临时编号、音乐标签和汇总统计，不含歌名和歌手。',
                    'Only aliases, tags, and totals go to $provider, without titles or artists.',
                  ),
            style: NeonTypography.bodySmall(tokens),
          ),
          Text(
            [
              'XL Sense $portraitVersion',
              if (target.model.isNotEmpty) target.model,
              if (req.draft == null && _named && _sample != null)
                t(
                  '去重收藏 ${_sample!.favoriteCount} 首 · 已纳入 ${_sample!.includedCount} 首',
                  'Favorites ${_sample!.favoriteCount} · Included ${_sample!.includedCount}',
                ),
              if (reviewingDraft && c.portraitUsage != null) c.portraitUsage!,
            ].join(' · '),
            style: NeonTypography.tabularCaption(tokens),
          ),
          for (final e in req.refs.entries)
            if ((reviewingDraft || req.draft == null) &&
                (!reviewingDraft ||
                    (result != null &&
                        result.notes.any((n) => n.id == e.value.note.id))))
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: tokens.surfaceMuted,
                  borderRadius: NeonRadius.control,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      '${e.key} · ${e.value.note.value}',
                      style: NeonTypography.labelLarge(tokens)
                          .copyWith(fontSize: 13),
                    ),
                    Text(
                      e.value.describe(c.english),
                      style: NeonTypography.bodySmall(tokens),
                    ),
                  ],
                ),
              ),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: tokens.surfaceMuted,
              borderRadius: NeonRadius.control,
              border: Border.all(color: tokens.hairline, width: 0.75),
            ),
            child: SelectableText(
              req.prompt,
              style: NeonTypography.bodySmall(tokens)
                  .copyWith(fontSize: 11.5, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    final target = c.hasModel ? senseTarget(c.ai!) : null;
    final result = _draft;
    final reviewingDraft = result != null && !_replying;
    final canAnalyze =
        target != null &&
        _request != null &&
        _rows.isNotEmpty &&
        c.budget.enabled;
    final title = widget.focus != null
        ? mobileSenseAxisLabel(context, widget.focus!)
        : result == null
        ? (c.journal.portrait.isEmpty
              ? t('生成音乐画像', 'Build music profile')
              : t('更新音乐画像', 'Update profile'))
        : t('聊聊你的音乐', 'Your music taste');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleClose());
      },
      child: Scaffold(
        key: const ValueKey('mobile-sense-portrait-page'),
        backgroundColor: tokens.canvas,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NeonPageHeader(
                title: title,
                subtitle: (_chatTokens > 0 || _reused)
                    ? [
                        _reused && _chatTokens == 0
                            ? t('复用缓存 · 0 tokens', 'Cached · 0 tokens')
                            : t(
                                '本次对话 ${_estimatedChat ? "≈" : ""}${mobileSenseNumber(_chatTokens)} tokens',
                                'Chat ${_estimatedChat ? "≈" : ""}${mobileSenseNumber(_chatTokens)} tokens',
                              ),
                        if (_lastUsage != null)
                          '${_reused ? t("缓存", "Cached") : t("上次", "Last")} $_lastUsage',
                        t(
                          '今日 ${c.budget.estimated ? "≈" : ""}${mobileSenseNumber(c.budget.used)}',
                          'Today ${c.budget.estimated ? "≈" : ""}${mobileSenseNumber(c.budget.used)}',
                        ),
                      ].join(' · ')
                    : null,
                onBack: _handleClose,
                backTooltip: _busy ? t('停止', 'Stop') : t('返回', 'Back'),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 20),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: metrics.maxContentWidth,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 14,
                        children: [
                          if (result == null)
                            ..._buildSetupStep(context, target)
                          else
                            ..._buildDraftStep(
                              context,
                              result,
                              target,
                              reviewingDraft,
                            ),
                          if (_error != null)
                            NeonBanner(
                              message: _error!,
                              tone: NeonNoticeTone.danger,
                            ),
                          if (_busy && _progress != null)
                            MobileSenseProgressCard(
                              key: ObjectKey(_progress),
                              activity: _progress,
                              compact: true,
                              onCancel: _handleClose,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Sticky Thumb-Friendly Action Bar
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surfaceElevated,
                  border: Border(
                    top: BorderSide(color: tokens.hairline, width: 0.8),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(pad, 10, pad, 12),
                    child: Row(
                      spacing: 10,
                      children: [
                        Expanded(
                          child: NeonPillButton(
                            label: _busy ? t('停止', 'Stop') : t('取消', 'Cancel'),
                            tone: _busy
                                ? NeonButtonTone.danger
                                : NeonButtonTone.secondary,
                            expanded: true,
                            onPressed: _handleClose,
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: result == null
                              ? NeonPillButton(
                                  key: const ValueKey(
                                    'mobile-sense-portrait-start',
                                  ),
                                  label: _analyzing
                                      ? (_analysisStep ??
                                            t('分析中…', 'Analyzing…'))
                                      : t('开始 AI 分析', 'Analyze with AI'),
                                  icon: Icons.auto_awesome_rounded,
                                  loading: _analyzing,
                                  expanded: true,
                                  onPressed: _busy || !canAnalyze
                                      ? null
                                      : () => _analyze(target),
                                )
                              : _replying
                              ? NeonPillButton(
                                  key: const ValueKey(
                                    'mobile-sense-portrait-send',
                                  ),
                                  label: _analyzing
                                      ? t('分析中…', 'Analyzing…')
                                      : t('发送回答', 'Send reply'),
                                  icon: Icons.send_rounded,
                                  loading: _analyzing,
                                  expanded: true,
                                  onPressed: _busy || !canAnalyze
                                      ? null
                                      : () => _analyze(target),
                                )
                              : NeonPillButton(
                                  key: const ValueKey(
                                    'mobile-sense-portrait-confirm',
                                  ),
                                  label: widget.focus != null
                                      ? t('确认此项', 'Confirm dimension')
                                      : t('确认画像', 'Confirm profile'),
                                  icon: Icons.check_rounded,
                                  expanded: true,
                                  onPressed: _busy
                                      ? null
                                      : () => mobileSenseGuard(
                                          context,
                                          () => _confirmDraft(result),
                                        ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSetupStep(BuildContext context, SenseTarget? target) {
    final tokens = context.neon;
    final providerLabel = target == null
        ? t('未连接模型', 'Not connected')
        : [
            tr(context, target.provider.label, target.provider.englishLabel),
            if (target.model.isNotEmpty) target.model,
          ].join(' · ');
    final favoriteText = _rows.isEmpty
        ? t('0 首', '0 tracks')
        : _sample == null
        ? t('准备中…', 'Preparing…')
        : _named
        ? t(
            '${_sample!.favoriteCount} 首（待发送 ${_sample!.includedCount} 首）',
            '${_sample!.favoriteCount} (${_sample!.includedCount} included)',
          )
        : t(
            '${_sample!.favoriteCount} 首（匿名统计）',
            '${_sample!.favoriteCount} (aliases)',
          );
    final budgetText = !c.budget.enabled
        ? t('已关闭', 'Off')
        : c.budget.limit == SenseBudget.unlimited
        ? t('不限', 'Unlimited')
        : () {
            final remaining = (c.budget.limit - c.budget.used).clamp(
              0,
              c.budget.limit,
            );
            return _request == null
                ? t(
                    '剩余 ${mobileSenseNumber(remaining)}',
                    '${mobileSenseNumber(remaining)} left',
                  )
                : t(
                    '至少需 ${mobileSenseNumber(_request!.reservation)} · 剩余 ${mobileSenseNumber(remaining)}',
                    'Min ${mobileSenseNumber(_request!.reservation)} · ${mobileSenseNumber(remaining)} left',
                  );
          }();

    return [
      if (c.journal.portrait.isNotEmpty)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: NeonRadius.card,
            border: Border.all(color: tokens.hairline, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                t('当前已保存画像', 'Current saved profile'),
                style: NeonTypography.labelSmall(tokens),
              ),
              Text(
                c.journal.portrait,
                style: NeonTypography.bodySmall(tokens)
                    .copyWith(color: tokens.ink, height: 1.5),
              ),
            ],
          ),
        ),
      NeonGroupCard(
        title: t('分析模式与样本范围', 'Mode & sample scope'),
        children: [
          if (target != null)
            NeonListRow(
              icon: Icons.chat_outlined,
              title: t('结合具体作品分析与对话', 'Discuss specific songs'),
              subtitle: _named
                  ? t('发送作品信息，支持多轮追问', 'Shares tracks for follow-up chat')
                  : t('仅发送匿名编号与统计', 'Aliases and totals only'),
              trailing: Switch(
                value: _named,
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _named = v;
                        _prepare();
                      }),
              ),
            ),
          NeonListRow(
            icon: _online
                ? Icons.cloud_done_outlined
                : Icons.library_music_outlined,
            title: _online
                ? t('已加入平台收藏和歌单', 'Platform music included')
                : t('本地收藏、歌单和听歌记录', 'Local favorites, playlists & listens'),
            subtitle: _online && _failures > 0
                ? t('部分已加入 · $_failures 项失败', 'Partial · $_failures failed')
                : null,
            stackedBottom: c.connected && !_online
                ? NeonPillButton(
                    label: _loading
                        ? t('读取中…', 'Loading…')
                        : t('读取平台收藏和歌单', 'Include platform music'),
                    icon: _loading ? null : Icons.cloud_download_outlined,
                    loading: _loading,
                    tone: NeonButtonTone.tonal,
                    compact: true,
                    expanded: true,
                    onPressed: _busy
                        ? null
                        : () => mobileSenseGuard(context, _loadPlatformSamples),
                  )
                : null,
          ),
        ],
      ),
      NeonGroupCard(
        title: t('发送摘要与额度', 'Summary & budget'),
        footer:
            _named &&
                _sample != null &&
                _sample!.includedCount < _sample!.favoriteCount
            ? t(
                '已过滤排除项或名称不适合发送的曲目。',
                'Exclusions or unsafe metadata were filtered.',
              )
            : null,
        children: [
          NeonListRow(
            icon: Icons.favorite_border_rounded,
            title: t('去重收藏', 'Favorites'),
            valueText: favoriteText,
          ),
          NeonListRow(
            icon: Icons.hub_outlined,
            title: t('接收方', 'Recipient'),
            valueText: providerLabel,
          ),
          NeonListRow(
            icon: Icons.data_usage_rounded,
            title: t('今日额度', 'Daily budget'),
            valueText: budgetText,
          ),
        ],
      ),
      if (_rows.isEmpty || target == null || !c.budget.enabled)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: NeonRadius.card,
            border: Border.all(color: tokens.hairline, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              if (_rows.isEmpty)
                Text(
                  t(
                    '样本不足。请先收藏歌曲或读取平台收藏和歌单。',
                    'Add favorites or load platform samples first.',
                  ),
                  style: NeonTypography.bodySmall(tokens),
                ),
              if (target == null)
                Text(
                  t(
                    '请先连接 AI 服务后再生成画像。',
                    'Connect an AI service first to build a profile.',
                  ),
                  style: NeonTypography.bodySmall(tokens),
                )
              else if (!c.budget.enabled)
                Text(
                  t(
                    '请先在「学习与隐私」中开启 AI 每日额度。',
                    'Enable XL Sense daily AI budget first.',
                  ),
                  style: NeonTypography.bodySmall(tokens),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (target == null)
                    NeonPillButton(
                      label: t('连接 AI 服务', 'Connect AI'),
                      icon: Icons.hub_outlined,
                      compact: true,
                      onPressed: widget.onAiSettings,
                    )
                  else if (!c.budget.enabled && widget.onOpenPrivacy != null)
                    NeonPillButton(
                      label: t('开启 AI 额度', 'Enable budget'),
                      icon: Icons.data_usage_rounded,
                      compact: true,
                      onPressed: widget.onOpenPrivacy,
                    ),
                  NeonPillButton(
                    label: t('手动添加偏好', 'Add preference'),
                    icon: Icons.add_rounded,
                    tone: NeonButtonTone.secondary,
                    compact: true,
                    onPressed: _busy
                        ? null
                        : () => showMobileEditNoteSheet(context, c),
                  ),
                ],
              ),
            ],
          ),
        ),
      if (_rows.isNotEmpty && target != null && _request != null)
        _buildRequestDisclosure(_request!, target, null, false),
    ];
  }

  List<Widget> _buildDraftStep(
    BuildContext context,
    MusicPortrait result,
    SenseTarget? target,
    bool reviewingDraft,
  ) {
    final tokens = context.neon;
    final notes = result.notes.where(c.journal.eligible).toList();
    bool isTemporary(TasteNote n) => n.kind == 'explore' && !n.locked;
    final suggestions = notes.where(isTemporary).toList();
    final preferences = notes.where((n) => !isTemporary(n)).toList();
    final provider = target == null
        ? 'AI'
        : tr(context, target.provider.label, target.provider.englishLabel);

    return [
      if (_dialogue.isNotEmpty)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: NeonRadius.card,
            border: Border.all(color: tokens.hairline, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(
                _dialogue.length == 1
                    ? t('你刚才的回答', 'Your reply')
                    : t(
                        '第 ${_dialogue.length} 轮回答',
                        'Reply #${_dialogue.length}',
                      ),
                style: NeonTypography.labelSmall(tokens),
              ),
              Text(
                _dialogue.last['answer']!,
                style: NeonTypography.bodyMedium(tokens),
              ),
              if (_dialogue.length > 1)
                MobileSenseDisclosureCard(
                  title: t(
                    '查看更早的 ${_dialogue.length - 1} 轮对话',
                    'Earlier ${_dialogue.length - 1} turns',
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      for (final pair in _dialogue.take(
                        _dialogue.length - 1,
                      )) ...[
                        if (pair['question'] case final q?)
                          Text(q, style: NeonTypography.bodySmall(tokens)),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.accentSoft,
                              borderRadius: NeonRadius.control,
                            ),
                            child: Text(
                              pair['answer']!,
                              style: NeonTypography.bodySmall(tokens)
                                  .copyWith(color: tokens.ink),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      if (widget.focus == null) ...[
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            borderRadius: NeonRadius.card,
            border: Border.all(color: tokens.activeBorder, width: 0.9),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                t(
                  _dialogue.isNotEmpty ? '根据你的回答' : '你的音乐口味',
                  'What stands out',
                ),
                style: NeonTypography.labelSmall(tokens)
                    .copyWith(color: tokens.accentInk),
              ),
              Text(
                result.summary,
                style: NeonTypography.bodyLarge(tokens)
                    .copyWith(fontSize: 15.5, height: 1.55),
              ),
              if (result.next.trim().isNotEmpty)
                Text(
                  result.next,
                  style: NeonTypography.bodySmall(tokens)
                      .copyWith(color: tokens.muted, height: 1.48),
                ),
            ],
          ),
        ),
        if (preferences.isNotEmpty) ...[
          Text(
            t('确认后我会记住', 'What I’ll remember'),
            style: NeonTypography.labelLarge(tokens),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final n in preferences)
                NeonStatusPill(
                  label:
                      '${n.less ? t("少听", "Less") : t("多听", "More")} · ${n.value}${n.locked ? t(" · 锁定", " · pinned") : ""}',
                  tone: n.less
                      ? NeonStatusTone.warning
                      : NeonStatusTone.neutral,
                ),
            ],
          ),
        ],
        if (suggestions.isNotEmpty) ...[
          Text(
            t('未来 7 天多推荐（可选）', 'Recommend more for 7 days (optional)'),
            style: NeonTypography.labelLarge(tokens),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final n in suggestions)
                NeonChip(
                  label: n.value,
                  selected: !_skippedTrials.contains(n.id),
                  onTap: _busy
                      ? null
                      : () => setState(() {
                          if (_skippedTrials.contains(n.id)) {
                            _skippedTrials.remove(n.id);
                          } else {
                            _skippedTrials.add(n.id);
                          }
                        }),
                ),
            ],
          ),
        ],
      ],
      _MobileAxesSection(
        controller: c,
        draft: result.axes,
        focus: widget.focus,
      ),
      if (_named)
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: NeonRadius.card,
            border: Border.all(color: tokens.hairlineStrong, width: 0.9),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Text(
                result.question ??
                    t('有想补充的再说，也可以直接确认', 'Add a note or confirm your profile'),
                style: NeonTypography.titleMedium(tokens)
                    .copyWith(fontSize: 15),
              ),
              for (final choice in result.choices)
                NeonPress(
                  enabled: !_busy,
                  pressedScale: 0.985,
                  haptic: NeonHapticKind.selection,
                  selected: _answer.text == choice,
                  onTap: () => _compose(_answer.text == choice ? '' : choice),
                  child: AnimatedContainer(
                    duration: NeonMotion.resolve(context, NeonMotion.quick),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: _answer.text == choice
                          ? tokens.accentSoft
                          : tokens.surfaceMuted,
                      borderRadius: NeonRadius.control,
                      border: Border.all(
                        color: _answer.text == choice
                            ? tokens.activeBorder
                            : tokens.hairline,
                      ),
                    ),
                    child: Row(
                      spacing: 10,
                      children: [
                        Icon(
                          _answer.text == choice
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 18,
                          color: _answer.text == choice
                              ? tokens.accentInk
                              : tokens.muted,
                        ),
                        Expanded(
                          child: Text(
                            choice,
                            style: NeonTypography.bodyMedium(tokens).copyWith(
                              fontWeight: _answer.text == choice
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              TextField(
                key: const ValueKey('mobile-sense-portrait-reply'),
                controller: _answer,
                enabled: !_busy,
                minLines: 1,
                maxLines: 3,
                maxLength: 140,
                onChanged: (_) => setState(_prepare),
                decoration: InputDecoration(
                  counterText: '',
                  hintText: result.question == null
                      ? t(
                          '可选，例如“通勤时喜欢轻快一点”',
                          'Optional, e.g. “upbeat music on my commute”',
                        )
                      : t('也可以自己回答', 'Or type your own reply'),
                  suffixIcon: _replying
                      ? IconButton(
                          tooltip: t('清空回答', 'Clear reply'),
                          onPressed: _busy ? null : () => _compose(''),
                          icon: const Icon(Icons.close_rounded, size: 18),
                        )
                      : null,
                ),
              ),
              if (_replying)
                Text(
                  t(
                    '仅向 $provider 发送画像摘要、分项结论和本轮问答。',
                    'Only the profile summary, dimensions, and this turn go to $provider.',
                  ),
                  style: NeonTypography.bodySmall(tokens),
                ),
            ],
          ),
        ),
      if (_error == null)
        MobileSenseDisclosureCard(
          icon: Icons.tune_rounded,
          title: t('学习设置', 'Learning settings'),
          subtitle: _learn
              ? t('确认后持续学习听歌习惯', 'Keep learning on')
              : t('确认后暂停自动学习', 'Keep learning off'),
          child: Column(
            children: [
              NeonListRow(
                title: t('持续学习听歌习惯', 'Keep learning'),
                trailing: Switch(
                  value: _learn,
                  onChanged: _busy ? null : (v) => setState(() => _learn = v),
                ),
              ),
              if (_learn)
                NeonListRow(
                  title: t('记住平台听歌习惯', 'Remember platform habits'),
                  trailing: Switch(
                    value: _remember,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _remember = v),
                  ),
                ),
            ],
          ),
        ),
      if (_rows.isNotEmpty && target != null && _request != null)
        _buildRequestDisclosure(_request!, target, result, reviewingDraft),
    ];
  }
}
