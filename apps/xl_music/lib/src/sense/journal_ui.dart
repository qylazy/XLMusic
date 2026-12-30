part of 'page.dart';

Future<void> _seed(BuildContext context, SenseController c, {String? focus}) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          PopScope<void>(canPop: false, child: _SeedDialog(c, focus)),
    );

class _SeedDialog extends StatefulWidget {
  const _SeedDialog(this.c, this.focus);
  final String? focus;
  final SenseController c;
  @override
  State<_SeedDialog> createState() => _SeedState();
}

class _SeedState extends State<_SeedDialog> {
  SenseController get c => widget.c;
  final op = AccountOperation();
  bool loading = false, online = false, analyzing = false;
  SenseActivity? _progress;
  late bool learn = c.memory.enabled, remember = c.memory.platformLearning;
  List<SenseSong> rows = [];
  late ProfileSnapshot snapshot;
  String skill = '';
  bool named = false;
  int chatTokens = 0;
  bool estimatedChat = false;
  String? lastUsage, analysisStep;
  final completedBatches = <Object, List<Object>>{};
  bool reused = false;
  final answer = TextEditingController();
  final skippedTrials = <String>{};
  final dialogue = <Map<String, String>>[];
  bool get replying => named && draft != null && answer.text.trim().isNotEmpty;
  Map<String, String> get turn => {
    if (draft!.question case final question?)
      'question': question
    else
      'context': draft!.summary,
    'answer': answer.text.trim(),
  };

  void compose(String value) {
    answer.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(prepare);
  }

  PortraitRequest? request, analyzed;
  PortraitSample? sample;
  SenseTarget? recipient;

  void prepare() {
    request = null;
    error = null;
    if (skill.isEmpty) return;
    if (draft != null) {
      request = replying ? analyzed!.followUp(draft!, turn) : analyzed;
      if (replying &&
          c.budget.limit != SenseBudget.unlimited &&
          request!.reservation > c.budget.limit - c.budget.used) {
        error = t(
          '今日额度不足。清空未发送的回答后可确认当前画像，或在设置中调整额度。',
          'Not enough budget to continue chatting. Clear your unsent reply to confirm this draft or adjust the daily budget.',
        );
        request = null;
      }
      return;
    }
    try {
      // Rebuilding the preview includes answers added since the last preview.
      // Never rebind a stale catalog to a different account or privacy state.
      if (snapshot.guard == c.analysisGuard) snapshot = c.captureProfile();
      sample = portraitSample(
        rows,
        c.learning ? c.memory.events : null,
        platform: online,
        failures: failures,
        pages: pages,
        items: items,
        rules: c.book.rules,
        eligible: c.journal.eligible,
      );
      request = portraitRequest(
        skill,
        sample!,
        english: c.english,
        named: named,
        focus: widget.focus,
        previous: c.journal.axes.values.toList(),
        answers: c.profileAnswers,
        allowLargeInput:
            c.budget.localTest && c.budget.limit == SenseBudget.unlimited,
        available: c.budget.limit == SenseBudget.unlimited
            ? 0x7fffffff
            : c.budget.limit - c.budget.used,
        seen: named ? const {} : c.journal.seen,
        old: c.journal.entries.where((n) => n.until != null).toList(),
      );
    } on StateError catch (e) {
      final needed = e.message.split(':').last;
      error = named
          ? t(
              '完整清单至少需预留 $needed tokens，今日剩余额度不足。请在 XL Sense 设置中调整每日额度。尚未发送。',
              'The full list needs a reservation of at least $needed tokens. Adjust your daily budget in XL Sense settings. Nothing sent.',
            )
          : t(
              '今日额度不足以分析一条完整证据。',
              'Not enough budget for one complete finding.',
            );
    } on FormatException catch (e) {
      error = switch (e.message) {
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

  Future<void> loadSkill() async {
    try {
      skill = await rootBundle.loadString(portraitAsset, cache: false);
      if (mounted) setState(prepare);
    } catch (_) {
      if (mounted) {
        setState(() => error = t('画像规则加载失败', 'Profile rules unavailable'));
      }
    }
  }

  MusicPortrait? draft;
  String? error;
  String t(String zh, String en) => tr(context, zh, en);
  int failures = 0, pages = 0, items = 0;
  @override
  void initState() {
    super.initState();
    c.beginProfileDialog();
    _localSnapshot();
    loadSkill();
  }

  void _localSnapshot() {
    online = false;
    pages = items = failures = 0;
    named = false;
    skippedTrials.clear();
    answer.clear();
    dialogue.clear();
    draft = null;
    analyzed = null;
    final catalog = c.portraitCatalog()
      ..snapshot(
        includeHistory: c.learning,
        includePlatforms: false,
        portrait: true,
      );
    snapshot = c.captureProfile();
    rows = catalog
        .songs(verifiedOnly: true)
        .where((s) => s.id.startsWith('local:'))
        .toList();
  }

  void _refreshInputs() {
    completedBatches.clear();
    _localSnapshot();
    prepare();
    error = t(
      '账号或记忆已变化，已重新读取本地样本。请确认范围后再分析。',
      'Account or memory changed. Local samples refreshed. Review the scope before analyzing again.',
    );
  }

  Future<void> _load() async {
    final progress = SenseActivity('', c.english);
    progress.step(t('读取平台收藏和歌单', 'Loading platform favorites & playlists'));
    setState(() {
      loading = true;
      error = null;
      _progress = progress;
    });
    try {
      final before = c.analysisGuard;
      final catalog = c.portraitCatalog();
      await catalog.refresh(
        op,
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
      snapshot = c.captureProfile();
      catalog.snapshot(includeHistory: c.learning, portrait: true);
      failures = catalog.failures;
      pages = catalog.sampledPages;
      items = catalog.sampledItems;
      rows = catalog.songs(verifiedOnly: true);
      online = true;
      prepare();
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
          if (identical(_progress, progress)) _progress = null;
        });
      }
    }
  }

  Future<void> _analyze(SenseTarget target) async {
    analysisStep = null;
    final progress = SenseActivity('', c.english);
    progress.step(
      target.model.isEmpty
          ? t('连接 AI 模型', 'Connecting to AI model')
          : replying
          ? t('整理本轮回答', 'Preparing your answer')
          : t('准备音乐样本与偏好', 'Preparing music samples'),
      target.model.isEmpty
          ? target.provider.label
          : replying || sample == null
          ? ''
          : t(
              '去重收藏 ${sample!.favoriteCount} 首 · 已纳入 ${sample!.includedCount} 首',
              '${sample!.favoriteCount} favorites · ${sample!.includedCount} included',
            ),
    );
    setState(() {
      analyzing = true;
      error = null;
      _progress = progress;
    });
    try {
      final req = request!;
      final response = replying ? turn : null;
      if (response != null && recipient != target) throw AiException.cancelled;
      if (!snapshot.validFor(c)) throw AiException.cancelled;
      // At startup the index has only the provider. Bind the actual
      // saved endpoint and model before metering, caching or comparing replies.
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
        if (!snapshot.validFor(c)) throw AiException.cancelled;
        target = senseTarget(ai);
      }
      final cacheKey = (snapshot.guard, target, req.key);
      final cached = c.portraitCache;
      MusicPortrait result;
      if (cached != null &&
          cached.$1 == cacheKey &&
          !cached.$2.notes.any((n) => n.expired)) {
        progress.step(t('读取本次分析缓存', 'Loading cached analysis'));
        result = cached.$2;
        reused = true;
        lastUsage = '0';
      } else {
        if (progress.status == t('连接 AI 模型', 'Connecting to AI model')) {
          progress.step(
            t('准备音乐样本与偏好', 'Preparing music samples'),
            sample == null
                ? ''
                : t(
                    '去重收藏 ${sample!.favoriteCount} 首 · 已纳入 ${sample!.includedCount} 首',
                    '${sample!.favoriteCount} favorites · ${sample!.includedCount} included',
                  ),
          );
        }
        final reply = await c.analyzeProfile(
          req,
          op,
          target,
          progress: progress,
          valid: () => mounted && snapshot.validFor(c),
          completed: completedBatches,
          onStep: (i, count) {
            if (mounted) {
              setState(
                () => analysisStep = i > count
                    ? t('交叉复核…', 'Reviewing…')
                    : t('分析第 $i / $count 批', 'Batch $i / $count'),
              );
            }
          },
          onUsage: (tokens, estimated) {
            chatTokens += tokens;
            estimatedChat |= estimated;
            progress.tokens += tokens;
            progress.estimated |= estimated;
            reused = false;
            lastUsage = '${estimated ? "≈" : ""}$tokens';
            c.portraitUsage = '$lastUsage tokens';
          },
        );
        if (!mounted) return;
        op.check();
        if (!snapshot.validFor(c) || senseTarget(c.ai!) != target) {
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
          error = t(
            '这个维度暂时缺少可靠证据，原有判断已保留。',
            'Not enough evidence for this dimension. Previous conclusion kept.',
          );
          return;
        }
        if (result.notes.isEmpty && result.axes.isEmpty) {
          error = '${result.summary} ${result.question ?? result.next}';
          return;
        }
        completedBatches.clear();
        c.portraitCache = (cacheKey, result);
      }
      if (response != null) {
        dialogue.add(response);
        answer.clear();
      } else {
        dialogue.clear();
      }
      c.portraitTrace = (c.portraitGuard, req, result);
      recipient = target;
      analyzed = req;
      draft = result;
      prepare();
    } catch (e) {
      progress.markFailure();
      if (!mounted) return;
      if (e == AiException.cancelled && !snapshot.validFor(c)) {
        _refreshInputs();
        return;
      }
      error = switch (e) {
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
      if (analysisStep != null) {
        error = '${analysisStep!.replaceAll("…", "")} · $error';
        if (completedBatches.isNotEmpty) {
          final hint = t(
            '在此窗口重试会复用已完成的相同批次。',
            'Retry here to reuse completed unchanged batches.',
          );
          error = '$error $hint';
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          analyzing = false;
          if (identical(_progress, progress)) _progress = null;
        });
      }
    }
  }

  Future<void> _close() async {
    final current = _progress;
    if (current != null) {
      final stop = await _confirm(
        context,
        loading ? t('停止读取？', 'Stop loading?') : t('停止分析？', 'Stop analysis?'),
        t(
          '关闭后将丢失本次进度，已保存的画像不受影响。',
          'Closing discards this run. Your saved profile stays unchanged.',
        ),
        t('停止并关闭', 'Stop and close'),
        decline: t('继续', 'Continue'),
      );
      // A reply may have arrived while the confirmation was visible.
      if (!mounted || !stop || !identical(current, _progress)) return;
      op.cancel();
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _confirmDraft(MusicPortrait result) async {
    if (!c.hasModel ||
        !snapshot.validFor(c) ||
        recipient != senseTarget(c.ai!) ||
        result.notes.any((n) => !c.journal.eligible(n) || n.expired)) {
      setState(
        () => error = t('数据已变化，请关闭后重新分析。', 'Data changed. Reopen to analyze.'),
      );
      return;
    }
    if (widget.focus case final key?) {
      await c.journal.reviewAxis(result.axes.firstWhere((a) => a.key == key));
      if (mounted) Navigator.pop(context);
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
                    !skippedTrials.contains(n.id)),
          )
          .map(
            (n) => n.kind == 'explore' && n.tag && !n.locked
                ? TasteNote(n.value, tag: true, kind: n.kind, until: trialEnd)
                : n,
          )
          .toList(),
      portrait: result.summary,
      axes: result.axes,
      seen: analyzed!.signatures,
      preserve: c.journal.entries
          .where(
            (n) => n.until != null && !result.notes.any((v) => v.id == n.id),
          )
          .toList(),
    );
    if (learn && remember != c.memory.platformLearning) {
      await c.memory.setPlatformLearning(remember);
    }
    await c.memory.setEnabled(learn);
    c.portraitTrace = (c.portraitGuard, analyzed!, result);
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    op.cancel();
    c.endProfileDialog();
    answer.dispose();
    super.dispose();
  }

  Widget _buildRequestDisclosure(
    PortraitRequest req,
    SenseTarget target,
    MusicPortrait? result,
    bool reviewingDraft,
  ) {
    final p = context.palette;
    return _DisclosureSection(
      icon: Icons.article_outlined,
      title: reviewingDraft
          ? t('查看判断依据', 'View evidence')
          : c.budget.limit == SenseBudget.unlimited
          ? t('查看发送内容', 'Review request')
          : t(
              '查看发送内容 · 至少需要 ${req.reservation} tokens',
              'Review request · minimum ${req.reservation} tokens',
            ),
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            req.draft != null
                ? t(
                    '仅发送画像摘要、分项结论和本轮问答。',
                    'Only the profile summary, dimensions and current exchange are shared.',
                  )
                : named
                ? t(
                    '发送作品信息、标签、收听统计、长期互动回答和历史画像分项给 ${target.provider.label}。',
                    'Song metadata, listening totals, long-term answers and prior profile dimensions go to ${target.provider.label}.',
                  )
                : t(
                    '仅向 ${target.provider.label} 发送临时编号、音乐标签和汇总统计。',
                    'Only aliases, tags and totals go to ${target.provider.label}.',
                  ),
            style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            [
              'XL Sense $portraitVersion',
              if (target.model.isNotEmpty) target.model,
              if (req.draft == null && named && sample != null)
                t(
                  '去重收藏 ${sample!.favoriteCount} 首 · 已纳入 ${sample!.includedCount} 首',
                  'Favorites ${sample!.favoriteCount} · Included ${sample!.includedCount}',
                ),
              if (reviewingDraft && c.portraitUsage != null) c.portraitUsage!,
            ].join('  ·  '),
            style: TextStyle(color: p.subtle, fontSize: 11.5),
          ),
        ),
        const SizedBox(height: 6),
        for (final e in req.refs.entries)
          if (reviewingDraft || req.draft == null)
            if (!reviewingDraft ||
                (result != null &&
                    result.notes.any((n) => n.id == e.value.note.id)))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${e.key} · ${e.value.note.value}',
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  e.value.describe(c.english),
                  style: TextStyle(color: p.muted, fontSize: 12),
                ),
              ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.line),
          ),
          child: SelectableText(
            req.prompt,
            style: TextStyle(color: p.muted, fontSize: 11.5, height: 1.45),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final target = c.hasModel ? senseTarget(c.ai!) : null;
    final result = draft;
    final busy = loading || analyzing;
    final reviewingDraft = result != null && !replying;
    final canAnalyze =
        target != null &&
        request != null &&
        rows.isNotEmpty &&
        c.budget.enabled;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            widget.focus != null
                ? _axisLabel(context, widget.focus!)
                : result == null
                ? c.journal.portrait.isEmpty
                      ? t('生成音乐画像', 'Build music profile')
                      : t('更新音乐画像', 'Update profile')
                : t('聊聊你的音乐', 'Your music taste'),
          ),
          _TokenStrip(
            budget: c.budget,
            chatTokens: chatTokens,
            estimatedChat: estimatedChat,
            lastUsage: lastUsage,
            reused: reused,
          ),
        ],
      ),
      scrollable: false,
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (result == null) ...[
                      if (c.journal.portrait.isNotEmpty) ...[
                        _SeedSurfaceCard(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(
                                t('当前已保存画像', 'Current profile'),
                                style: TextStyle(
                                  color: p.subtle,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                c.journal.portrait,
                                style: TextStyle(
                                  color: p.muted,
                                  fontSize: 13,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      _SeedScopeCard(
                        target: target,
                        connected: c.connected,
                        online: online,
                        loading: loading,
                        busy: busy,
                        failures: failures,
                        named: named,
                        onNamedChanged: (v) => setState(() {
                          named = v;
                          prepare();
                        }),
                        onLoadOnline: () => guard(context, _load),
                      ),
                      const SizedBox(height: 10),
                      _SeedSummaryStrip(
                        sample: sample,
                        named: named,
                        hasRows: rows.isNotEmpty,
                        target: target,
                        budget: c.budget,
                        request: request,
                      ),
                      if (rows.isEmpty ||
                          target == null ||
                          !c.budget.enabled) ...[
                        const SizedBox(height: 10),
                        if (rows.isEmpty)
                          Text(
                            t(
                              '样本不足。请先收藏歌曲或载入平台曲库。',
                              'Add favorites or load platform samples first.',
                            ),
                            style: TextStyle(color: p.muted, fontSize: 13),
                          ),
                        if (target == null)
                          Text(
                            t(
                              '请先在「设置 → AI 服务」连接模型。',
                              'Connect a model in Settings → AI services first.',
                            ),
                            style: TextStyle(color: p.muted, fontSize: 13),
                          )
                        else if (!c.budget.enabled)
                          Text(
                            t(
                              '请先在 XL Sense 设置中开启 AI 额度。',
                              'Enable the XL Sense AI budget first.',
                            ),
                            style: TextStyle(color: p.muted, fontSize: 13),
                          ),
                        if (target == null || rows.isEmpty)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => _editNote(context, c),
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: Text(
                                t('手动添加偏好', 'Add preference manually'),
                              ),
                            ),
                          ),
                      ],
                      if (rows.isNotEmpty && target != null) ...[
                        const SizedBox(height: 12),
                        if (request case final req?) ...[
                          _buildRequestDisclosure(req, target, null, false),
                        ],
                      ],
                    ] else ...[
                      if (dialogue.isNotEmpty) ...[
                        _SeedSurfaceCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(
                                dialogue.length == 1
                                    ? t('你刚才的回答', 'Your reply')
                                    : t(
                                        '第 ${dialogue.length} 轮回答',
                                        'Reply #${dialogue.length}',
                                      ),
                                style: TextStyle(
                                  color: p.subtle,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                dialogue.last['answer']!,
                                style: TextStyle(
                                  color: p.ink,
                                  fontSize: 13.5,
                                  height: 1.45,
                                ),
                              ),
                              if (dialogue.length > 1)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: _DisclosureSection(
                                    title: t(
                                      '查看更早的 ${dialogue.length - 1} 轮对话',
                                      'Earlier ${dialogue.length - 1} turns',
                                    ),
                                    children: [
                                      for (final pair in dialogue.take(
                                        dialogue.length - 1,
                                      )) ...[
                                        if (pair['question'] case final q?)
                                          Align(
                                            alignment: AlignmentDirectional
                                                .centerStart,
                                            child: Text(
                                              q,
                                              style: TextStyle(
                                                color: p.muted,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        Align(
                                          alignment:
                                              AlignmentDirectional.centerEnd,
                                          child: Container(
                                            margin: const EdgeInsets.symmetric(
                                              vertical: 6,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 7,
                                            ),
                                            decoration: BoxDecoration(
                                              color: p.accentSoft,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              pair['answer']!,
                                              style: TextStyle(
                                                color: p.ink,
                                                fontSize: 12.5,
                                              ),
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
                        const SizedBox(height: 12),
                      ],
                      if (widget.focus == null)
                        _PortraitCard(
                          result: result,
                          hasDialogue: dialogue.isNotEmpty,
                          eligible: c.journal.eligible,
                          skippedTrials: skippedTrials,
                          busy: busy,
                          onToggleTrial: (id, selected) => setState(() {
                            if (selected) {
                              skippedTrials.remove(id);
                            } else {
                              skippedTrials.add(id);
                            }
                          }),
                        ),
                      const SizedBox(height: 14),
                      _AxesView(c, draft: result.axes, focus: widget.focus),
                      if (named) ...[
                        const SizedBox(height: 14),
                        _DialogueQuestionCard(
                          question: result.question,
                          choices: result.choices,
                          answer: answer,
                          busy: busy,
                          replying: replying,
                          providerLabel: target?.provider.label ?? 'AI',
                          onPickChoice: compose,
                          onChanged: (_) => setState(prepare),
                          onClear: () => compose(''),
                        ),
                      ],
                      const SizedBox(height: 12),
                      if (error == null) ...[
                        _DisclosureSection(
                          icon: Icons.tune_rounded,
                          title: t('学习设置', 'Learning settings'),
                          subtitle: learn
                              ? t('持续学习已开启', 'Keep learning on')
                              : t('持续学习已关闭', 'Keep learning off'),
                          children: [
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              value: learn,
                              title: Text(t('持续学习听歌习惯', 'Keep learning')),
                              onChanged: busy
                                  ? null
                                  : (v) => setState(() => learn = v),
                            ),
                            if (learn)
                              SwitchListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                value: remember,
                                title: Text(
                                  t('记住平台听歌习惯', 'Remember platform habits'),
                                ),
                                onChanged: busy
                                    ? null
                                    : (v) => setState(() => remember = v),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (rows.isNotEmpty && target != null && request != null)
                        _buildRequestDisclosure(
                          request!,
                          target,
                          result,
                          reviewingDraft,
                        ),
                    ],
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.danger.withValues(alpha: .1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: p.danger.withValues(alpha: .35),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              size: 17,
                              color: p.danger,
                            ),
                            Expanded(
                              child: Text(
                                error!,
                                style: TextStyle(
                                  color: p.danger,
                                  fontSize: 13,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            SenseSmoothSize(
              alignment: Alignment.bottomCenter,
              child: busy && _progress != null
                  ? Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 200),
                        child: SingleChildScrollView(
                          child: SenseProgressView(
                            key: ObjectKey(_progress),
                            activity: _progress,
                            compact: true,
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _close,
          child: Text(busy ? t('停止', 'Stop') : t('取消', 'Cancel')),
        ),
        if (result == null)
          FilledButton(
            onPressed: busy || !canAnalyze ? null : () => _analyze(target),
            child: Text(
              analyzing
                  ? (analysisStep ?? t('分析中…', 'Analyzing…'))
                  : t('开始 AI 分析', 'Analyze with AI'),
            ),
          )
        else if (replying)
          FilledButton.icon(
            key: const ValueKey('sense-seed-send'),
            onPressed: busy || !canAnalyze ? null : () => _analyze(target),
            icon: const Icon(Icons.send_rounded, size: 16),
            label: Text(
              analyzing ? t('分析中…', 'Analyzing…') : t('发送回答', 'Send reply'),
            ),
          )
        else
          FilledButton(
            key: const ValueKey('sense-seed-confirm'),
            onPressed: busy
                ? null
                : () => guard(context, () => _confirmDraft(result)),
            child: Text(
              widget.focus != null
                  ? t('确认此项', 'Confirm dimension')
                  : t('确认画像', 'Confirm profile'),
            ),
          ),
      ],
    );
  }
}

Future<void> _editNote(
  BuildContext context,
  SenseController c, [
  TasteNote? old,
  TasteNote? draft,
]) async {
  String t(String zh, String en) => tr(context, zh, en);
  final initial = draft ?? old;
  var tag = initial?.tag ?? false, less = initial?.less ?? false;
  var name = tag ? '' : initial?.value ?? '',
      label = tag ? initial!.value : senseTags.first,
      scene = old?.scene ?? '';
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        scrollable: true,
        title: Text(
          old == null
              ? t('确认长期偏好', 'Confirm preference')
              : t('编辑长期偏好', 'Edit preference'),
        ),
        content: SizedBox(
          width: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final v in [false, true])
                    ChoiceChip(
                      label: Text(v ? t('标签', 'Tag') : t('歌手', 'Artist')),
                      selected: tag == v,
                      onSelected: (_) => update(() => tag = v),
                    ),
                ],
              ),
              if (!tag)
                TextFormField(
                  initialValue: name,
                  decoration: InputDecoration(labelText: t('歌手名', 'Artist')),
                  maxLength: 80,
                  onChanged: (v) => update(() => name = v),
                )
              else
                DropdownButton<String>(
                  isExpanded: true,
                  value: label,
                  items: [
                    for (final v in senseTags)
                      DropdownMenuItem(value: v, child: Text(v)),
                  ],
                  onChanged: (v) => update(() => label = v!),
                ),
              DropdownButton<String>(
                isExpanded: true,
                value: scene,
                items: [
                  for (final v in ['', ...senseScenes, ...sensePeriods])
                    DropdownMenuItem(
                      value: v,
                      child: Text(v.isEmpty ? t('全部场景', 'All scenes') : v),
                    ),
                ],
                onChanged: (v) => update(() => scene = v!),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final v in [false, true])
                    ChoiceChip(
                      label: Text(v ? t('少听', 'Less') : t('多听', 'More')),
                      selected: less == v,
                      onSelected: (_) => update(() => less = v),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                less
                    ? t(
                        '只减少推荐，不会移除收藏。保存后可随时修改。',
                        'Fewer recommendations. Favorites stay saved. Change this at any time.',
                      )
                    : t(
                        '选歌时会优先考虑，自动学习不会改动这条偏好。',
                        'Prioritized in future picks. Learning won’t override it.',
                      ),
                style: TextStyle(fontSize: 12, color: ctx.palette.muted),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: !tag && !validTaste(name)
                ? null
                : () => guard(ctx, () async {
                    await c.journal.edit(
                      old,
                      TasteNote(
                        tag ? label : name.trim(),
                        scene: scene,
                        tag: tag,
                        less: less,
                        locked: true,
                      ),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                  }),
            child: Text(t('保存并锁定', 'Save and lock')),
          ),
        ],
      ),
    ),
  );
}

Future<void> _memoryHub(BuildContext context, SenseController c) =>
    showDialog<void>(
      context: context,
      builder: (_) => _MemoryHubDialog(c, showSettingsEntries: true),
    );

Future<void> _journal(BuildContext context, SenseController c) =>
    showDialog<void>(
      context: context,
      builder: (_) => _MemoryHubDialog(c, showSettingsEntries: false),
    );

class _MemoryHubDialog extends StatelessWidget {
  const _MemoryHubDialog(this.c, {required this.showSettingsEntries});

  final SenseController c;
  final bool showSettingsEntries;

  // Measure once per layout, outside the activity listener. Both columns
  // may fit while the translated or enlarged toolbar labels do not.
  bool _labelsFit(
    BuildContext context,
    double available,
    String title,
    List<String> actions,
    String done,
  ) {
    final theme = Theme.of(context);
    final labelStyle =
        theme.textButtonTheme.style?.textStyle?.resolve({}) ??
        theme.textTheme.labelLarge;
    final width = TextPainter.computeWidth(
      text: TextSpan(
        children: [
          TextSpan(
            text: title,
            style: DefaultTextStyle.of(context).style
                .copyWith(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          TextSpan(text: [...actions, done].join(' '), style: labelStyle),
        ],
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    const iconAndPadding = 17 + 8 + 28;
    const doneAndSpacing = 12 + 14 + 16;
    return width + actions.length * iconAndPadding + doneAndSpacing <=
        available;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final j = c.journal;
    final title = t('音乐记忆', 'Music memory');
    final daily = t('每日推荐', 'Daily mix');
    final inspector = t('学习记录', 'Learning activity');
    final settings = t('学习与隐私', 'Learning & privacy');
    final files = t('本地记忆文件', 'Local files');
    final done = t('完成', 'Done');
    return Dialog(
      key: const ValueKey('sense-memory-window'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      clipBehavior: Clip.antiAlias,
      backgroundColor: p.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: p.lineStrong),
      ),
      child: SizedBox(
        width: 1080,

        child: LayoutBuilder(
          builder: (ctx, box) {
            final wide = box.maxWidth >= 760;
            final pad = box.maxWidth < 420 ? 12.0 : 22.0;
            // Reserve the files action while the journal finishes loading.
            final compact =
                box.maxWidth < (hasDesktopWorkspace ? 760 : 620) ||
                !_labelsFit(ctx, box.maxWidth - 2 * pad, title, [
                  if (showSettingsEntries) ...[
                    if (hasDesktopWorkspace) daily,
                    inspector,
                    settings,
                  ],
                  files,
                ], done);
            return ListenableBuilder(
              listenable: Listenable.merge([
                j,
                c,
                c.memory,
                c.book,
                c.plugins,
                c.store,
              ]),
              builder: (ctx, _) {
                final notes = j.entries;
                final hasPortrait = j.portrait.isNotEmpty;
                final activity =
                    (c.learning &&
                        c.store.audio != null &&
                        c.memory.events.isNotEmpty) ||
                    c.trends.isNotEmpty ||
                    c.changes.isNotEmpty ||
                    c.book.rules.isNotEmpty;
                Widget action(
                  String key,
                  IconData icon,
                  String label,
                  VoidCallback tap,
                ) => compact
                    ? IconButton(
                        key: ValueKey(key),
                        tooltip: label,
                        onPressed: tap,
                        icon: Icon(icon, size: 18, color: p.muted),
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 34,
                        ),
                        padding: EdgeInsets.zero,
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      )
                    : TextButton.icon(
                        key: ValueKey(key),
                        onPressed: tap,
                        icon: Icon(icon, size: 17),
                        label: Text(label),
                        style: TextButton.styleFrom(foregroundColor: p.muted),
                      );
                final overview = _overview(ctx, pad, activity);
                final preferences = _preferences(ctx, pad, wide, notes);
                return SizedBox(
                  height: !hasPortrait && !activity && notes.length <= 2
                      ? 400
                      : 740,
                  child: ScaffoldMessenger(
                    child: Scaffold(
                      backgroundColor: Colors.transparent,
                      resizeToAvoidBottomInset: false,
                      body: DefaultTabController(
                        length: 2,
                        child: Column(
                          children: [
                            Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: pad,
                                vertical: compact ? 8 : 12,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: p.ink,
                                        fontSize: compact ? 16 : 20,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (showSettingsEntries) ...[
                                    if (hasDesktopWorkspace)
                                      action(
                                        'sense-memory-daily',
                                        Icons.insights_rounded,
                                        daily,
                                        () => _dailyDialog(ctx, c),
                                      ),
                                    action(
                                      'sense-memory-inspector',
                                      Icons.manage_search_rounded,
                                      inspector,
                                      () => showSenseInspector(ctx, c),
                                    ),
                                    action(
                                      'sense-memory-settings',
                                      Icons.tune_rounded,
                                      settings,
                                      () => _memory(ctx, c),
                                    ),
                                  ],
                                  if (j.directory != null ||
                                      j.documents.isNotEmpty)
                                    action(
                                      'sense-memory-files',
                                      Icons.folder_outlined,
                                      files,
                                      () => _files(ctx),
                                    ),
                                  SizedBox(width: compact ? 2 : 14),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(40, 34),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                      ),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: () => Navigator.pop(ctx),
                                    child: Text(done),
                                  ),
                                ],
                              ),
                            ),
                            Divider(height: 1, color: p.line),
                            if (!wide)
                              TabBar(
                                labelColor: p.accentInk,
                                unselectedLabelColor: p.muted,
                                indicatorColor: p.accent,
                                dividerColor: p.line,
                                tabs: [
                                  Tab(text: t('画像与近况', 'Overview')),
                                  Tab(text: t('偏好管理', 'Preferences')),
                                ],
                              ),
                            Expanded(
                              child: wide
                                  ? Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(flex: 55, child: overview),
                                        VerticalDivider(
                                          width: 1,
                                          color: p.line,
                                        ),
                                        Expanded(flex: 45, child: preferences),
                                      ],
                                    )
                                  : TabBarView(
                                      children: [overview, preferences],
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _overview(BuildContext ctx, double pad, bool activity) {
    final p = ctx.palette;
    final j = c.journal;
    final hasPortrait = j.portrait.isNotEmpty;
    String t(String zh, String en) => tr(ctx, zh, en);
    return SingleChildScrollView(
      key: const PageStorageKey('memory-overview'),
      primary: false,
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _LearningStatus(c),
          if (c.hasModel || hasPortrait) ...[
            Divider(height: 30, color: p.line),
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 18, color: p.accentInk),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t('音乐画像', 'Music profile'),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: p.ink,
                    ),
                  ),
                ),
                if (hasPortrait)
                  PopupMenuButton<String>(
                    tooltip: t('画像选项', 'Profile options'),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size.square(26),
                      fixedSize: const Size.square(26),
                    ),
                    icon: Icon(Icons.more_horiz_rounded, color: p.muted),
                    onSelected: (_) async {
                      final ok = await _confirm(
                        ctx,
                        t('移除 AI 画像？', 'Remove AI profile?'),
                        t(
                          '同时移除画像生成的偏好，保留手动设置和收听记录。',
                          'This also removes profile suggestions. Manual preferences and listening history are kept.',
                        ),
                        t('移除', 'Remove'),
                      );
                      if (ok && ctx.mounted) {
                        await guard(ctx, () => j.confirm([], portrait: ''));
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'remove',
                        child: Text(
                          t(
                            '移除 AI 画像及其偏好',
                            'Remove AI profile and its preferences',
                          ),
                          style: TextStyle(color: p.danger),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (hasPortrait && j.corrected)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  t(
                    '你修正过偏好，选歌时已停用下面的旧摘要。',
                    'This summary is no longer used for picks after your correction.',
                  ),
                  style: TextStyle(color: p.accentInk, fontSize: 13),
                ),
              ),
            if (hasPortrait)
              _ProfileText(key: ValueKey(j.portrait), text: j.portrait)
            else
              Text(
                t(
                  '让 AI 总结你的听歌习惯。确认后才会保存。',
                  'Let AI summarize your listening. Review before saving.',
                ),
                style: TextStyle(fontSize: 14, height: 1.5, color: p.muted),
              ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 14,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  style: actionButtonStyle,
                  onPressed: () => _seed(ctx, c),
                  icon: Icon(
                    hasPortrait
                        ? Icons.refresh_rounded
                        : Icons.auto_awesome_outlined,
                    size: 17,
                  ),
                  label: Text(
                    hasPortrait
                        ? t('更新音乐画像', 'Update profile')
                        : t('生成音乐画像', 'Build music profile'),
                  ),
                ),
                if (hasPortrait) PortraitUpdateTime(j.portraitUpdatedAt),
              ],
            ),
            if (hasPortrait) ...[const SizedBox(height: 14), _AxesView(c)],
          ],
          if (activity) ...[
            Divider(height: 38, color: p.line),
            _RecentListening(c),
          ],
          if (!hasPortrait && !c.hasModel && activity)
            const SizedBox(height: 8),
          if (c.learning) _LearningSettings(c),
          if (j.failed || c.memory.writeFailed || c.interactions.failed)
            Text(
              t('记忆文件读写失败，请检查文件格式和权限。', 'Check file format and permissions.'),
              style: TextStyle(color: p.danger),
            ),
        ],
      ),
    );
  }

  Widget _preferences(
    BuildContext ctx,
    double pad,
    bool wide,
    List<TasteNote> notes,
  ) {
    final p = ctx.palette;
    String t(String zh, String en) => tr(ctx, zh, en);
    final answers = c.interactions.current.toList();
    final active = c.activeAnswers;
    return Material(
      color: wide ? p.panelMuted : p.panel,
      child: Padding(
        padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('推荐偏好', 'Preferences'),
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Tooltip(
                  message: t(
                    '锁定后不会随学习改变。删除后不会再自动生成相同偏好。',
                    'Locked preferences stay fixed. Deleted preferences are not learned again.',
                  ),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 17,
                    color: p.subtle,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _PreferenceInput(c),
            const SizedBox(height: 10),
            Expanded(
              child: ListView(
                key: const PageStorageKey('memory-preferences'),
                primary: false,
                padding: const EdgeInsets.only(bottom: 14),
                children: [
                  if (answers.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      t(
                        '我的回答 · ${answers.length}',
                        'My answers · ${answers.length}',
                      ),
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    _AnswerRow(
                      c,
                      answers.first,
                      active.contains(answers.first),
                    ),
                    if (answers.length > 1)
                      ExpansionTile(
                        key: const PageStorageKey('sense-learning-answers'),
                        tilePadding: EdgeInsets.zero,
                        title: Text(
                          t('更早的回答', 'Earlier replies'),
                          style: TextStyle(fontSize: 13, color: p.muted),
                        ),
                        children: [
                          for (final a in answers.skip(1))
                            _AnswerRow(c, a, active.contains(a)),
                        ],
                      ),
                    if (notes.isNotEmpty) Divider(height: 28, color: p.line),
                  ],
                  if (notes.isEmpty && answers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 22),
                      child: Text(
                        t(
                          '还没有歌手或风格偏好。可以告诉我「多听粤语」或「少听摇滚」。',
                          'No artist or style preferences yet. Try “prefer Adele”.',
                        ),
                        style: TextStyle(
                          color: p.muted,
                          height: 1.55,
                          fontSize: 13,
                        ),
                      ),
                    )
                  else if (notes.isNotEmpty) ...[
                    if (answers.isNotEmpty)
                      Text(
                        t('歌手与风格', 'Artists & styles'),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: p.ink,
                        ),
                      ),
                    for (final note in notes) ...[
                      _note(ctx, note),
                      Divider(height: 1, color: p.line),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _note(BuildContext ctx, TasteNote n) {
    final p = ctx.palette;
    final j = c.journal;
    final support = j.supportFor(n);
    String t(String zh, String en) => tr(ctx, zh, en);
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      visualDensity: VisualDensity.compact,
      title: Text(
        '${n.less ? t("少听", "Less") : t("多听", "More")} · ${n.value}',
        style: TextStyle(
          color: p.ink,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        [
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
            if (n.tag)
              t('${support.artists} 位歌手', '${support.artists} artists'),
            t(
              '${support.platform ? "至少 " : ""}${support.works} 首',
              '${support.platform ? "≥ " : ""}${support.works} tracks',
            ),
          ],
        ].join(' · '),
        style: TextStyle(color: p.muted, fontSize: 12),
      ),
      onTap: n.recording.isNotEmpty ? null : () => _editNote(ctx, c, n),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (n.recording.isEmpty)
            IconButton(
              tooltip: n.locked ? t('解锁', 'Unlock') : t('锁定', 'Lock'),
              icon: Icon(
                n.locked ? Icons.lock_outline : Icons.lock_open,
                size: 17,
                color: n.locked ? p.accentInk : p.subtle,
              ),
              onPressed: () => guard(ctx, () => j.edit(n, n.pin(!n.locked))),
            ),
          IconButton(
            tooltip: t('删除', 'Delete'),
            icon: Icon(Icons.delete_outline, size: 18, color: p.subtle),
            onPressed: () => guard(ctx, () => j.edit(n, null)),
          ),
        ],
      ),
    );
  }

  Future<void> _files(BuildContext context) {
    final j = c.journal;
    final p = context.palette;
    final fileKeys = [
      'MEMORY.md',
      'PROFILE.md',
      'RULES.md',
      ...(j.documents.keys.where((k) => k.startsWith('memories/')).toList()
        ..sort((a, b) => b.compareTo(a))),
    ];
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, '本地记忆文件', 'Local memory files')),
        scrollable: true,
        content: SizedBox(
          width: 720,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (j.directory != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SelectableText(
                    j.directory!.path,
                    style: TextStyle(color: p.subtle, fontSize: 11.5),
                  ),
                ),
              for (final file in fileKeys)
                ExpansionTile(
                  title: Text(
                    file,
                    style: TextStyle(color: p.ink, fontSize: 13),
                  ),
                  tilePadding: EdgeInsets.zero,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SelectableText(
                        j.documents[file] ?? '',
                        style: TextStyle(
                          color: p.muted,
                          fontSize: 12,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr(context, '完成', 'Done')),
          ),
        ],
      ),
    );
  }
}

class PortraitUpdateTime extends StatefulWidget {
  const PortraitUpdateTime(this.date, {super.key});
  final DateTime? date;
  @override
  State<PortraitUpdateTime> createState() => _PortraitUpdateTimeState();
}

class _PortraitUpdateTimeState extends State<PortraitUpdateTime> {
  Timer? _timer;
  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _timer?.cancel();
    final date = widget.date;
    final style = TextStyle(fontSize: 12, color: context.palette.subtle);
    if (date == null) {
      return Text(
        tr(context, '上次更新时间未知', 'Update time unavailable'),
        style: style,
      );
    }
    final age = DateTime.now().difference(date);
    final full = date
        .toLocal()
        .toIso8601String()
        .substring(0, 16)
        .replaceFirst('T', ' ');
    if (!age.isNegative && age.inHours < 24) {
      _timer = Timer(Duration(minutes: age.inMinutes + 1) - age, () {
        if (mounted) setState(() {});
      });
    }
    String t(String zh, String en) => tr(context, zh, en);
    final m = age.inMinutes, h = age.inHours;
    final label = age.isNegative || h >= 24
        ? t('更新于 $full', 'Updated $full')
        : m == 0
        ? t('刚刚更新', 'Updated just now')
        : h == 0
        ? t('$m 分钟前更新', 'Updated $m minute${m == 1 ? "" : "s"} ago')
        : t('$h 小时前更新', 'Updated $h hour${h == 1 ? "" : "s"} ago');
    return Tooltip(
      message: full,
      child: Text(label, style: style),
    );
  }
}

class _ProfileText extends StatefulWidget {
  const _ProfileText({required this.text, super.key});
  final String text;
  @override
  State<_ProfileText> createState() => _ProfileTextState();
}

class _ProfileTextState extends State<_ProfileText> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.copyWith(
      color: context.palette.ink,
      fontSize: 15,
      height: 1.65,
      fontWeight: FontWeight.w400,
    );
    return LayoutBuilder(
      builder: (ctx, box) {
        const lines = 6;
        final measure = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          textDirection: Directionality.of(ctx),
          textScaler: MediaQuery.textScalerOf(ctx),
          maxLines: lines,
        )..layout(maxWidth: box.maxWidth);
        final long = measure.didExceedMaxLines;
        measure.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (long && !expanded)
              Text(
                widget.text,
                style: style,
                maxLines: lines,
                overflow: TextOverflow.ellipsis,
              )
            else
              SelectableText(widget.text, style: style),
            if (long)
              TextButton.icon(
                onPressed: () => setState(() => expanded = !expanded),
                icon: Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 16,
                ),
                label: Text(
                  expanded
                      ? tr(ctx, '收起', 'Show less')
                      : tr(ctx, '展开全文', 'Read more'),
                ),
              ),
          ],
        );
      },
    );
  }
}
