part of 'page.dart';

class _TokenStrip extends StatelessWidget {
  const _TokenStrip({
    required this.budget,
    required this.chatTokens,
    required this.estimatedChat,
    required this.lastUsage,
    required this.reused,
  });

  final SenseBudget budget;
  final int chatTokens;
  final bool estimatedChat;
  final String? lastUsage;
  final bool reused;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    return ListenableBuilder(
      listenable: budget,
      builder: (context, _) {
        final limit = budget.limit == SenseBudget.unlimited
            ? t('不限', 'unlimited')
            : budget.limit.toString();
        final parts = [
          '${t("本次对话", "Chat")} ${estimatedChat ? "≈" : ""}$chatTokens tokens',
          if (lastUsage != null)
            '${reused ? t("复用缓存", "Cached") : t("上次", "Last")} $lastUsage',
          '${t("今日", "Today")} ${budget.estimated ? "≈" : ""}${budget.used} / $limit',
        ];
        if (chatTokens == 0 && !reused) return const SizedBox.shrink();
        return Tooltip(
          message: parts.skip(1).join(' · '),
          child: Text(
            reused && chatTokens == 0
                ? t('已复用 · 0 tokens', 'Cached · 0 tokens')
                : parts.first,
            style: TextStyle(
              fontSize: 12,
              color: p.muted,
              fontWeight: FontWeight.w500,
            ),
          ),
        );
      },
    );
  }
}

class _SeedSurfaceCard extends StatelessWidget {
  const _SeedSurfaceCard({
    required this.child,
    this.tinted = false,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final bool tinted;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: tinted
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  p.accentSoft,
                  Color.lerp(p.accentSoft, p.panel, p.isDark ? .35 : .45)!,
                ],
              )
            : null,
        color: tinted ? null : p.panelMuted,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: tinted
              ? p.accent.withValues(alpha: p.isDark ? .40 : .32)
              : p.line,
        ),
        boxShadow: tinted
            ? [
                BoxShadow(
                  color: p.accent.withValues(alpha: p.isDark ? .12 : .10),
                  blurRadius: 14,
                  spreadRadius: -4,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(15),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class _SeedScopeCard extends StatelessWidget {
  const _SeedScopeCard({
    required this.target,
    required this.connected,
    required this.online,
    required this.loading,
    required this.busy,
    required this.failures,
    required this.named,
    required this.onNamedChanged,
    required this.onLoadOnline,
  });

  final SenseTarget? target;
  final bool connected;
  final bool online;
  final bool loading;
  final bool busy;
  final int failures;
  final bool named;
  final ValueChanged<bool> onNamedChanged;
  final VoidCallback onLoadOnline;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    return _SeedSurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (target != null) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                t('结合具体作品分析与对话', 'Discuss specific songs'),
                style: TextStyle(
                  color: p.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  named
                      ? t(
                          '发送作品与统计给 ${target!.provider.label}，支持分批分析与追问。',
                          'Share tracks and totals with ${target!.provider.label} for deeper analysis and follow-up.',
                        )
                      : t(
                          '仅发送匿名编号、标签与汇总，不含歌名和歌手。',
                          'Sends aliases, tags and totals only, without titles or artists.',
                        ),
                  style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
                ),
              ),
              value: named,
              onChanged: busy ? null : onNamedChanged,
            ),
            Divider(height: 16, color: p.line),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  online
                      ? Icons.cloud_done_outlined
                      : Icons.library_music_outlined,
                  size: 18,
                  color: online ? p.accentInk : p.muted,
                ),
              ),
              Expanded(
                child: Text(
                  !online
                      ? t(
                          '本地收藏、歌单和听歌记录',
                          'Local favorites, playlists and listens',
                        )
                      : failures == 0
                      ? t('已加入平台收藏和歌单', 'Platform music included')
                      : t(
                          '部分已加入 · $failures 项失败',
                          'Partial results · $failures unavailable',
                        ),
                  style: TextStyle(color: p.muted, fontSize: 13),
                ),
              ),
            ],
          ),
          if (connected && !online) ...[
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 38),
                  fixedSize: Size.infinite,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  shape: const RoundedRectangleBorder(
                    borderRadius: actionButtonRadius,
                  ),
                ),
                onPressed: busy ? null : onLoadOnline,
                icon: Icon(
                  loading ? Icons.sync_rounded : Icons.cloud_outlined,
                  size: 17,
                ),
                label: Text(
                  loading
                      ? t('读取中…', 'Loading…')
                      : t('读取平台收藏和歌单', 'Include platform music'),
                  maxLines: 2,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SeedSummaryStrip extends StatelessWidget {
  const _SeedSummaryStrip({
    required this.sample,
    required this.named,
    required this.hasRows,
    required this.target,
    required this.budget,
    required this.request,
  });

  final PortraitSample? sample;
  final bool named;
  final bool hasRows;
  final SenseTarget? target;
  final SenseBudget budget;
  final PortraitRequest? request;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final favoriteText = !hasRows
        ? t('0 首', '0 tracks')
        : sample == null
        ? t('准备中…', 'Preparing…')
        : named
        ? t(
            '${sample!.favoriteCount} 首（待发送 ${sample!.includedCount} 首）',
            '${sample!.favoriteCount} (${sample!.includedCount} included)',
          )
        : t(
            '${sample!.favoriteCount} 首（匿名统计）',
            '${sample!.favoriteCount} (aliases)',
          );
    final recipientText = target == null
        ? t('未连接模型', 'Not connected')
        : [
            target!.provider.label,
            if (target!.model.isNotEmpty) target!.model,
          ].join(' · ');
    return ListenableBuilder(
      listenable: budget,
      builder: (context, _) {
        final budgetText = !budget.enabled
            ? t('已关闭', 'Off')
            : budget.limit == SenseBudget.unlimited
            ? t('不限', 'Unlimited')
            : () {
                final remaining = (budget.limit - budget.used).clamp(
                  0,
                  budget.limit,
                );
                return request == null
                    ? t('剩余 $remaining tokens', '$remaining left')
                    : t(
                        '至少需要 ${request!.reservation} · 剩余 $remaining',
                        'Minimum ${request!.reservation} · $remaining left',
                      );
              }();

        Widget fact(IconData icon, String label, String value) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, size: 15, color: p.muted),
            ),
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: p.muted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    value,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );

        return _SeedSurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 7,
            children: [
              fact(
                Icons.favorite_border_rounded,
                t('去重收藏', 'Favorites'),
                favoriteText,
              ),
              fact(Icons.hub_outlined, t('接收方', 'Recipient'), recipientText),
              fact(
                Icons.data_usage_rounded,
                t('今日额度', 'Daily budget'),
                budgetText,
              ),
              if (named &&
                  sample != null &&
                  sample!.includedCount < sample!.favoriteCount)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    t(
                      '已过滤排除项或名称不适合发送的曲目。',
                      'Exclusions or unsafe metadata were filtered.',
                    ),
                    style: TextStyle(color: p.muted, fontSize: 11.5),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PortraitCard extends StatelessWidget {
  const _PortraitCard({
    required this.result,
    required this.hasDialogue,
    required this.eligible,
    required this.skippedTrials,
    required this.busy,
    required this.onToggleTrial,
  });

  final MusicPortrait result;
  final bool hasDialogue;
  final bool Function(TasteNote) eligible;
  final Set<String> skippedTrials;
  final bool busy;
  final void Function(String id, bool selected) onToggleTrial;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final notes = result.notes.where(eligible).toList();
    bool temporary(TasteNote note) => note.kind == 'explore' && !note.locked;
    final suggestions = notes.where(temporary).toList();
    final preferences = notes.where((n) => !temporary(n)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SeedSurfaceCard(
          tinted: true,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t(hasDialogue ? '根据你的回答' : '你的音乐口味', 'What stands out'),
                style: TextStyle(
                  color: p.accentInk,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                result.summary,
                style: TextStyle(
                  fontSize: 15.5,
                  height: 1.6,
                  color: p.ink,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (result.next.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  result.next,
                  style: TextStyle(color: p.muted, fontSize: 13, height: 1.45),
                ),
              ],
            ],
          ),
        ),
        if (preferences.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            t('我会记住', 'What I’ll remember'),
            style: TextStyle(
              color: p.ink,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final n in preferences)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: p.panelMuted,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.line),
                  ),
                  child: Text(
                    '${n.less ? t("少听", "Less") : t("多听", "More")} · ${n.value}${n.locked ? t(" · 锁定", " · pinned") : ""}',
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            t('未来 7 天多推荐（可选）', 'Recommend more for 7 days (optional)'),
            style: TextStyle(
              color: p.ink,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final n in suggestions)
                FilterChip(
                  label: Text(n.value),
                  selected: !skippedTrials.contains(n.id),
                  selectedColor: p.accentSoft,
                  checkmarkColor: p.accentInk,
                  showCheckmark: true,
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: skippedTrials.contains(n.id) ? p.muted : p.accentInk,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: busy
                      ? null
                      : (selected) => onToggleTrial(n.id, selected),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _DialogueQuestionCard extends StatelessWidget {
  const _DialogueQuestionCard({
    required this.question,
    required this.choices,
    required this.answer,
    required this.busy,
    required this.replying,
    required this.providerLabel,
    required this.onPickChoice,
    required this.onChanged,
    required this.onClear,
  });

  final String? question;
  final List<String> choices;
  final TextEditingController answer;
  final bool busy;
  final bool replying;
  final String providerLabel;
  final ValueChanged<String> onPickChoice;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.lineStrong),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              question ??
                  t('有想补充的再说，也可以直接确认', 'Add a note or confirm your profile'),
              style: TextStyle(
                color: p.ink,
                fontWeight: FontWeight.w700,
                fontSize: 15.5,
                height: 1.45,
              ),
            ),
            if (choices.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final choice in choices)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _DialogueChoiceOption(
                    label: choice,
                    selected: answer.text == choice,
                    enabled: !busy,
                    onTap: () =>
                        onPickChoice(answer.text == choice ? '' : choice),
                  ),
                ),
            ],
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('sense-seed-reply'),
              controller: answer,
              enabled: !busy,
              maxLines: 3,
              minLines: 1,
              maxLength: 140,
              onChanged: onChanged,
              decoration: InputDecoration(
                counterText: '',
                hintText: question == null
                    ? t(
                        '可选，例如“通勤时喜欢轻快一点”',
                        'Optional, e.g. “I like upbeat music on my commute”',
                      )
                    : t('也可以自己回答', 'Or type your own reply'),
                suffixIcon: replying
                    ? IconButton(
                        tooltip: t('清空回答', 'Clear reply'),
                        onPressed: busy ? null : onClear,
                        icon: const Icon(Icons.close_rounded, size: 18),
                      )
                    : null,
              ),
            ),
            if (replying) ...[
              const SizedBox(height: 10),
              Text(
                t(
                  '仅向 $providerLabel 发送画像摘要、分项结论和本轮问答。',
                  'Only the profile summary, dimensions and this exchange go to $providerLabel.',
                ),
                style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DialogueChoiceOption extends StatefulWidget {
  const _DialogueChoiceOption({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_DialogueChoiceOption> createState() => _DialogueChoiceOptionState();
}

class _DialogueChoiceOptionState extends State<_DialogueChoiceOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final selected = widget.selected;
    return Semantics(
      button: true,
      selected: selected,
      child: TactilePress(
        enabled: widget.enabled,
        pressedScale: .985,
        hoverScale: 1.01,
        borderRadius: BorderRadius.circular(12),
        onHoverChanged: (v) => setState(() => _hovered = v),
        child: AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          curve: Motion.easeOut,
          decoration: BoxDecoration(
            color: selected
                ? p.accentSoft
                : (_hovered && widget.enabled ? p.panelHover : p.panelMuted),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? p.accentInk
                  : (_hovered && widget.enabled
                        ? p.accent.withValues(alpha: .42)
                        : p.lineStrong),
              width: selected ? 1.3 : 1.0,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.enabled ? widget.onTap : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: AnimatedSwitcher(
                        duration: Motion.duration(context, Motion.fast),
                        transitionBuilder: (child, anim) => ScaleTransition(
                          scale: Tween(begin: .75, end: 1.0).animate(anim),
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                        child: Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          key: ValueKey(selected),
                          size: 18,
                          color: selected ? p.accentInk : p.muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.label,
                        softWrap: true,
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 14,
                          height: 1.5,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DisclosureSection extends StatelessWidget {
  const _DisclosureSection({
    required this.title,
    required this.children,
    this.storageId,
    this.subtitle,
    this.icon,
  });

  final String title;
  final String? storageId;
  final String? subtitle;
  final IconData? icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      clipBehavior: Clip.antiAlias,
      color: p.panelMuted.withValues(alpha: .55),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.line),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          // Distinguish the expansion flag from the parent scroll offset.
          key: PageStorageKey('sense-section-${storageId ?? title}'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          visualDensity: VisualDensity.compact,
          leading: icon == null ? null : Icon(icon, size: 17, color: p.muted),
          title: Text(
            title,
            style: TextStyle(
              color: p.ink,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: subtitle == null
              ? null
              : Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.muted, fontSize: 11.5),
                ),
          children: children,
        ),
      ),
    );
  }
}
