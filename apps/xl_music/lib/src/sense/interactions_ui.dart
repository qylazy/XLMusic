part of 'page.dart';

String _scopeText(BuildContext ctx, LearningScope s) => switch (s) {
  LearningScope.session => tr(ctx, '仅本次', 'Session'),
  LearningScope.week => tr(ctx, '7 天', '7 days'),
  LearningScope.permanent => tr(ctx, '长期', 'Long term'),
};

String _choiceDetail(
  BuildContext context,
  LearningPrompt prompt,
  LearningChoice choice,
) {
  if (prompt.topic == LearningTopic.compare) return '';
  String t(String zh, String en) => tr(context, zh, en);
  final scope = _scopeText(context, choice.scope ?? prompt.scope);
  final english = languageOf(context) == AppLanguage.english;
  final label = learningLabel(choice.tag, english: english);
  final scene = learningLabel(choice.scene, english: english);
  final impact = switch (choice.effect) {
    LearningEffect.onlyTrack => t('仅这首', 'Track only'),
    LearningEffect.onlyPair => t('仅这两首', 'These two only'),
    LearningEffect.fewer => t('少推荐', 'Less'),
    LearningEffect.artist when scene.isNotEmpty => t('仅$scene', '$scene only'),
    LearningEffect.artist => t('多听这位歌手', 'More by artist'),
    LearningEffect.tag =>
      choice.less
          ? t('少听 $label', 'Less $label')
          : t('多听 $label', 'More $label'),
    _ => '',
  };
  return choice.effect == LearningEffect.pass
      ? t('不记录', 'Not saved')
      : '$impact · $scope';
}

String _learningEffect(
  BuildContext context,
  SenseController c,
  LearningAnswer a, {
  bool superseded = false,
}) {
  String t(String zh, String en) => tr(context, zh, en);
  if (!c.learning) return t('学习已暂停，回答已保留', 'Saved while learning is off');
  if (c.excludedAnswer(a)) {
    return t('排除条件优先，这条回答暂不生效', 'An exclusion takes priority');
  }
  final subject = a.artist.isNotEmpty ? a.artist : a.tag;
  if (subject.isNotEmpty &&
      c.journal.entries.any(
        (n) =>
            n.locked &&
            (n.scene.isEmpty || n.scene == a.scene) &&
            n.tag == a.tag.isNotEmpty &&
            n.value.toLowerCase() == subject.toLowerCase(),
      )) {
    return t('以锁定的偏好为准', 'Your locked preference takes priority');
  }
  if (superseded) return t('以较新的回答为准', 'A newer answer takes priority');
  if (subject.isNotEmpty) {
    final label = a.tag.isEmpty
        ? subject
        : learningLabel(subject, english: c.english);
    final effect = a.less
        ? t('少推荐 $label', 'Less $label')
        : t('多推荐 $label', 'More $label');
    return a.scene.isEmpty
        ? effect
        : t(
            '仅在${a.scene}时$effect',
            '$effect · ${learningLabel(a.scene, english: true)} only',
          );
  }
  if (a.onlySong) {
    if (a.votes.length > 1) {
      return t(
        '只记这两首，不推断歌手或风格',
        'Only these two tracks, no artist or style preference',
      );
    }
    return t('只记这首，不推断歌手或风格', 'Only this track, no artist or genre preference');
  }
  if (a.votes.isNotEmpty) {
    if (a.votes.values.every((v) => v == 0)) {
      return t('已恢复普通排序', 'Track rating cleared');
    }
    return a.votes.values.any((v) => v < 0)
        ? t('降低歌曲优先级', 'Lower track priority')
        : t('提高歌曲优先级', 'Higher track priority');
  }
  return t('只作备注，授权后供 AI 参考', 'Note only, for authorized AI mixes');
}

// Old answers store the question and choice in one string. Separate them
// for display only. A scope-only edit must preserve the original votes.
({String question, String answer}) _answerParts(String text) {
  final split = text.lastIndexOf(' → ');
  return split < 0
      ? (question: '', answer: text)
      : (question: text.substring(0, split), answer: text.substring(split + 3));
}

Future<void> _aiQuestion(
  BuildContext context,
  SenseController c,
  LearningAnswer a,
) async {
  String t(String zh, String en) => tr(context, zh, en);
  await c.prepareDailyTarget();
  if (!context.mounted || !c.hasModel) return;
  final target = senseTarget(c.ai!);
  final accepted = await _confirm(
    context,
    t('让 AI 继续问', 'Ask a follow-up'),
    '${t('仅把这条问答发送给 ${target.provider.label}（${target.model}），生成一个追问。', 'Share this answer with ${target.provider.label} (${target.model}) for a follow-up.')}\n\n${a.text}',
    t('继续', 'Continue'),
  );
  if (!accepted || !context.mounted) return;
  try {
    final status = await c.askFollowUp(target, a);
    if (status != null && context.mounted) message(context, status);
  } on AiException catch (e) {
    if (context.mounted) message(context, t(e.message, e.english));
  } on FormatException {
    if (context.mounted) {
      message(
        context,
        t('AI 没有返回有效的问题，回答已保留', 'Invalid follow-up. Your answer is saved.'),
      );
    }
  }
}

Future<void> _writeLearning(
  BuildContext context,
  SenseController c,
  LearningPrompt q, {
  LearningAnswer? replace,
}) async {
  String t(String zh, String en) => tr(context, zh, en);
  final initial = _answerParts(replace?.text ?? '');
  var text = initial.answer;
  var scope = replace?.scope ?? q.scope;
  bool unchanged() => replace != null && text.trim() == initial.answer;
  String preview() {
    if (text.trim().isEmpty) {
      return t(
        '比如「多听爵士」或「少听摇滚」。请勿填写隐私信息。',
        'Try “prefer jazz” or “less rock”. Avoid private details.',
      );
    }
    final order = unchanged() ? replace! : c.previewAnswer(text.trim(), scope);
    return '${_learningEffect(context, c, order)} · ${_scopeText(context, scope)}';
  }

  bool canSave() =>
      unchanged() || text.trim().isNotEmpty && text.trim().length <= 400;
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) => AlertDialog(
        title: Text(replace == null ? q.text : t('纠正记忆', 'Edit memory')),
        scrollable: true,
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (initial.question.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    initial.question,
                    style: TextStyle(color: ctx.palette.muted),
                  ),
                ),
              TextFormField(
                initialValue: text,
                onChanged: (v) => refresh(() => text = v),
                maxLength: 400,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  hintText: t(
                    '比如，最近喜欢轻快的歌',
                    'For example, I like upbeat songs lately',
                  ),
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final s in LearningScope.values)
                    ChoiceChip(
                      label: Text(_scopeText(ctx, s)),
                      selected: scope == s,
                      onSelected: (_) => refresh(() => scope = s),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  preview(),
                  style: TextStyle(fontSize: 12, color: ctx.palette.muted),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('取消', 'Cancel')),
          ),
          if (c.hasModel && c.budget.enabled)
            TextButton(
              onPressed: !canSave() ? null : () => Navigator.pop(ctx, true),
              child: Text(t('保存并追问', 'Save & ask AI')),
            ),
          FilledButton(
            onPressed: !canSave() ? null : () => Navigator.pop(ctx, false),
            child: Text(t('保存', 'Save')),
          ),
        ],
      ),
    ),
  );
  if (result == null || !context.mounted || !c.learning) return;
  final host = Navigator.of(context).overlay!;
  if (replace != null) {
    if (!c.interactions.current.contains(replace)) return;
    await c.reviseAnswer(
      replace,
      unchanged() ? replace.text : text.trim(),
      scope,
    );
  } else {
    if (c.pendingQuestion != q) return;
    await c.answerLearning(q, -1, written: text, scope: scope);
  }
  if (result && host.mounted && c.interactions.current.isNotEmpty) {
    await _aiQuestion(host.context, c, c.interactions.current.first);
  }
}

class _TimedLearningCard extends StatefulWidget {
  _TimedLearningCard(this.c, this.q) : super(key: ObjectKey(q));
  final SenseController c;
  final LearningPrompt q;
  @override
  State<_TimedLearningCard> createState() => _TimedLearningCardState();
}

class _TimedLearningCardState extends State<_TimedLearningCard> {
  Timer? timer;
  void arm() {
    timer?.cancel();
    timer = Timer(const Duration(seconds: 18), () {
      if (widget.c.pendingQuestion == widget.q) {
        widget.c.dismissQuestion(later: true, automatic: true);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    arm();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => timer?.cancel(),
    onExit: (_) => arm(),
    child: Focus(
      canRequestFocus: false,
      onFocusChange: (hasFocus) {
        if (hasFocus) {
          timer?.cancel();
        } else {
          arm();
        }
      },
      child: _LearningPanel(widget.c, widget.q, compact: true),
    ),
  );
}

class _LearningPanel extends StatelessWidget {
  const _LearningPanel(this.c, this.q, {this.compact = false});
  final SenseController c;
  final LearningPrompt q;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    void write() {
      final host = Navigator.of(context).overlay!;
      c.dismissQuestion(later: true);
      guard(host.context, () async {
        try {
          await _writeLearning(host.context, c, q);
        } finally {
          if (host.mounted && c.pendingQuestion == q) c.resumeQuestion();
        }
      });
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: compact ? 380 : double.infinity,
        maxHeight: MediaQuery.sizeOf(context).height * (compact ? .65 : .32),
      ),
      child: SingleChildScrollView(
        primary: false,
        clipBehavior: Clip.hardEdge,
        key: ObjectKey(q),
        child: LearningCard(
          comparison: q.topic == LearningTopic.compare,
          hasNeutralChoice: q.choices.any(
            (c) => c.effect == LearningEffect.pass,
          ),
          question: q.text,
          choices: q.options,
          compact: compact,
          effects: [
            for (final choice in q.choices) _choiceDetail(context, q, choice),
          ],
          contextLabel: [
            q.generated
                ? t('AI 选题', 'AI suggestion')
                : t('音乐记忆', 'Music memory'),
            if (q.context.isNotEmpty) q.context,
          ].join(' · '),
          onChoice: (i) {
            if (q.choices[i].effect == LearningEffect.pass) {
              c.dismissQuestion();
              return;
            }
            final messenger = ScaffoldMessenger.of(context);
            final undo = t('撤销', 'Undo');
            final width = math.min(
              320.0,
              MediaQuery.sizeOf(context).width - 24,
            );
            final actionColor = context.palette.accentInk;
            guard(context, () async {
              if (c.pendingQuestion != q) return;
              final saving = c.answerLearning(q, i);
              final a = c.interactions.current.firstOrNull;
              final scope = a == null ? '' : _scopeText(context, a.scope);
              final label = a == null ? '' : _learningEffect(context, c, a);
              await saving;
              if (!messenger.mounted || a == null) return;
              messenger.removeCurrentSnackBar();
              messenger.showSnackBar(
                SnackBar(
                  behavior: SnackBarBehavior.floating,
                  width: width,
                  persist: false,
                  duration: const Duration(seconds: 4),
                  content: Text('$label · $scope'),
                  action: SnackBarAction(
                    label: undo,
                    textColor: actionColor,
                    onPressed: () {
                      c.forgetAnswer(a);
                    },
                  ),
                ),
              );
            });
          },
          onWrite: write,
          onLater: () => c.dismissQuestion(later: true),
          onDismiss: () => c.dismissQuestion(),
          onPause: () => guard(
            context,
            () =>
                c.configureInteractions(c.interactions.frequency, paused: true),
          ),
        ),
      ),
    );
  }
}

class _LearningSettings extends StatelessWidget {
  const _LearningSettings(this.c);
  final SenseController c;
  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final log = c.interactions;
    final labels = [
      t('仅手动', 'Manual'),
      t('适中', 'Moderate'),
      t('活跃', 'Active'),
      t('更常问', 'Frequent'),
    ];
    final descriptions = [
      t('仅手动提问', 'Manual prompts only'),
      t('每听约 10 首，有值得确认的偏好时再问。', 'After about 10 tracks, only if useful.'),
      t('每听约 4 首，有值得确认的偏好时再问。', 'After about 4 tracks, only if useful.'),
      t(
        '主动听歌、收藏或反复跳过同一首时才可能提问。一天内不重复问同一首。',
        'May ask about songs you choose, save or repeatedly skip. Once per track per day.',
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 28, color: context.palette.line),
        if (c.learning) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  t('偶尔问问我', 'Ask about my taste'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              if (!log.paused &&
                  !c.askingAI &&
                  (c.pendingQuestion == null || c.questionDeferred))
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () {
                      if (c.questionDeferred) {
                        c.resumeQuestion();
                        return;
                      }
                      c.askNow();
                    },
                    child: Text(
                      c.questionDeferred
                          ? t('继续回答', 'Resume question')
                          : t('现在问我', 'Ask me now'),
                    ),
                  ),
                ),
              Switch(
                value: !log.paused,
                onChanged: (v) => guard(
                  context,
                  () => c.configureInteractions(log.frequency, paused: !v),
                ),
              ),
            ],
          ),
          if (!log.paused) ...[
            ExpansionTile(
              key: const PageStorageKey('sense-interaction-frequency'),
              tilePadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                t(
                  '提问频率 · ${labels[log.frequency.index]}',
                  'Prompt frequency · ${labels[log.frequency.index]}',
                ),
                style: TextStyle(color: context.palette.muted, fontSize: 13),
              ),
              children: [
                if (c.hasModel)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('AI 互动', 'AI chat'),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      Switch(
                        value: c.aiInteractions,
                        onChanged: (enabled) => guard(context, () async {
                          if (!enabled) {
                            await c.setAiInteractions(null);
                            return;
                          }
                          await c.prepareDailyTarget();
                          if (!context.mounted || !c.hasModel) return;
                          final target = senseTarget(c.ai!);
                          final accepted = await _confirm(
                            context,
                            t('开启 AI 互动？', 'Enable AI chat?'),
                            t(
                              '本地能判断的直接问。需要 AI 帮忙区分听歌偏好时，会将已听歌曲的歌名、歌手、标签、时段、听歌行为、歌手近 7 天播放次数和最近最多 4 条问答发给 ${target.provider.label}（${target.model}），消耗 token。只记录你确认的选择。',
                              'Local questions stay on this device. For AI suggestions, ${target.provider.label} (${target.model}) receives the track title, artist, tags, time of day, listening action, weekly artist plays and up to four recent answers. Uses tokens. Only your choices are saved.',
                            ),
                            t('开启', 'Enable'),
                          );
                          if (accepted && context.mounted) {
                            await c.setAiInteractions(target);
                          }
                        }),
                      ),
                    ],
                  ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final f in LearningFrequency.values)
                      Tooltip(
                        message: descriptions[f.index],
                        child: ChoiceChip(
                          label: Text(labels[f.index]),
                          selected: log.frequency == f,
                          onSelected: (_) =>
                              guard(context, () => c.configureInteractions(f)),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    descriptions[log.frequency.index],
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.palette.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

class _AnswerRow extends StatelessWidget {
  const _AnswerRow(this.c, this.a, this.active);
  final SenseController c;
  final LearningAnswer a;
  final bool active;
  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final log = c.interactions;
    final parts = _answerParts(a.text);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (parts.question.isNotEmpty)
            Text(
              parts.question,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: context.palette.muted,
              ),
            ),
          Text(
            parts.answer,
            style: const TextStyle(
              fontSize: 14,
              height: 1.6,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      minVerticalPadding: 10,
      dense: true,
      subtitle: Text(
        '${_scopeText(context, a.scope)} · ${_learningEffect(context, c, a, superseded: !active)}',
        style: TextStyle(
          fontSize: 12,
          color: context.palette.muted,
          height: 1.5,
        ),
      ),
      trailing: PopupMenuButton<String>(
        onSelected: (v) => guard(context, () async {
          if (v == 'delete') {
            await c.forgetAnswer(a);
          } else if (v == 'edit') {
            await _writeLearning(
              context,
              c,
              LearningPrompt(LearningTopic.followUp, '', const []),
              replace: a,
            );
          } else if (v == 'ai') {
            await _aiQuestion(context, c, a);
          }
        }),
        itemBuilder: (_) => [
          if (c.learning)
            PopupMenuItem(value: 'edit', child: Text(t('纠正', 'Correct'))),
          if (c.learning && !log.paused && c.hasModel && c.budget.enabled)
            PopupMenuItem(value: 'ai', child: Text(t('让 AI 追问', 'Ask AI'))),
          PopupMenuItem(value: 'delete', child: Text(t('删除', 'Delete'))),
        ],
      ),
    );
  }
}
