part of 'page.dart';

String _scopeText(BuildContext ctx, LearningScope s) => switch (s) {
  LearningScope.session => tr(ctx, '仅本次', 'Session'),
  LearningScope.week => tr(ctx, '7 天', '7 days'),
  LearningScope.permanent => tr(ctx, '长期', 'Long term'),
};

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
    await c.askFollowUp(target, a);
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
  var text = replace?.text ?? '';
  var scope = replace?.scope ?? q.scope;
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
              TextFormField(
                initialValue: text,
                onChanged: (v) => refresh(() => text = v),
                maxLength: 400,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  hintText: t('喜欢这种旋律，但不太喜欢这种唱腔…', 'I like the melody, but…'),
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
              Text(
                t(
                  '用于后续选歌，请勿填隐私信息。',
                  'Used for future mixes. Avoid private info.',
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
          if (c.hasModel && c.budget.enabled)
            TextButton(
              onPressed: text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(t('保存并追问', 'Save & ask AI')),
            ),
          FilledButton(
            onPressed: text.trim().isEmpty
                ? null
                : () => Navigator.pop(ctx, false),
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
    await c.reviseAnswer(replace, text.trim(), scope);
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
    child: _LearningPanel(widget.c, widget.q, compact: true),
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
          question: q.text,
          choices: q.options,
          compact: compact,
          contextLabel: q.generated
              ? t('AI 互动', 'AI chat')
              : c.aiInteractions
              ? t('本地提问', 'Local question')
              : switch (q.topic) {
                  LearningTopic.skips => t('此刻心情', 'Right now'),
                  LearningTopic.compare => t('两首选一选', 'Compare'),
                  LearningTopic.portrait => t('核对音乐画像', 'Review profile'),
                  LearningTopic.explore => t('探索 · 7 天', 'Explore · 7 days'),
                  LearningTopic.followUp => t('再聊一句', 'Follow-up'),
                  _ => t('音乐记忆', 'Music memory'),
                },
          onChoice: (i) {
            if (q.topic == LearningTopic.portrait && i != 0) {
              write();
              return;
            }
            final messenger = ScaffoldMessenger.of(context);
            final label = t('已记住，下次选歌时生效', 'Saved for your next mix');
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
      t('安静', 'Quiet'),
      t('适中', 'Moderate'),
      t('活跃', 'Active'),
      t('深度学习', 'Deep'),
    ];
    final descriptions = [
      t('仅手动提问', 'Manual prompts only'),
      t('每 10 首左右提问', 'About every 10 tracks'),
      t('每 4 首左右提问', 'About every 4 tracks'),
      t('听完、收藏、连续跳过时主动提问', 'Ask on listens, saves and repeated skips'),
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
                  t('记忆互动', 'Learning prompts'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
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
                          '每次触发提问时，会将已听歌曲的歌名、歌手、标签、时段、听歌行为、歌手近 7 天播放次数和最近 4 条问答发给 ${target.provider.label}（${target.model}）。会消耗 token，AI 不可用时使用本地提问。',
                          'Each prompt shares the track title, artist, tags, time of day, listening action, weekly artist plays and up to four recent answers with ${target.provider.label} (${target.model}). Uses tokens. Local questions are used when AI is unavailable.',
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
            if (!c.askingAI &&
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
                    if (c.aiInteractions &&
                        !c.askingAI &&
                        c.pendingQuestion == null) {
                      message(
                        context,
                        t(
                          '还没有听歌记录，听过一首歌再来聊吧',
                          'Listen to a song first, then come back to chat.',
                        ),
                      );
                    }
                  },
                  child: Text(
                    c.questionDeferred
                        ? t('继续回答', 'Resume question')
                        : t('现在问我', 'Ask me now'),
                  ),
                ),
              ),
          ],
        ],
        if (log.current.isNotEmpty)
          ExpansionTile(
            title: Text(
              t(
                '我的回答 · ${log.current.length}',
                'My answers · ${log.current.length}',
              ),
            ),
            children: [
              for (final a in log.current)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(a.text, style: const TextStyle(fontSize: 13)),
                  subtitle: Text(_scopeText(context, a.scope)),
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
                        PopupMenuItem(
                          value: 'edit',
                          child: Text(t('纠正', 'Correct')),
                        ),
                      if (c.learning &&
                          !log.paused &&
                          c.hasModel &&
                          c.budget.enabled)
                        PopupMenuItem(
                          value: 'ai',
                          child: Text(t('让 AI 追问', 'Ask AI')),
                        ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(t('删除', 'Delete')),
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
