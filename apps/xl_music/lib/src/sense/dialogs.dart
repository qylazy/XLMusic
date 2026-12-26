part of 'page.dart';

Future<bool> _confirm(
  BuildContext context,
  String title,
  String text,
  String yes, {
  bool skip = false,
  String? decline,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        constraints: hasDesktopWorkspace
            ? const BoxConstraints(minWidth: 280, maxWidth: 500)
            : null,
        title: Text(title),
        scrollable: true,
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              decline ??
                  (skip ? tr(ctx, '跳过', 'Skip') : tr(ctx, '取消', 'Cancel')),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

Future<void> _editTags(
  BuildContext context,
  SenseController c,
  LocalMusicRow row,
) async {
  final values = c.tags.labels(row.track).toSet();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        scrollable: true,
        content: SizedBox(
          width: 500,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  ctx,
                  '标签只保存在本机，下次生成时生效。',
                  'Tags stay on this device and apply to future mixes.',
                ),
              ),
              for (final group in senseLabelGroups.values) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final tag in group)
                      if (tag != '纯音乐' || group == senseLabelGroups['genre'])
                        FilterChip(
                          label: Text(tag),
                          selected: values.contains(tag),
                          onSelected: (selected) => update(() {
                            if (selected) {
                              values.add(tag);
                            } else {
                              values.remove(tag);
                            }
                          }),
                        ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr(ctx, '取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(ctx, '保存', 'Save')),
          ),
        ],
      ),
    ),
  );
  if (context.mounted && ok == true) {
    await guard(context, () => c.tags.setLabels(row.track, values.toList()));
  }
}

Future<void> _remember(BuildContext context, SenseController c) async {
  final i = c.intent;
  final rule = SenseIntent(
    scene: i.scene,
    excludedArtist: i.excludedArtist,
    excludeLive: i.excludeLive,
    exceptArtist: i.exceptArtist,
    excludedTags: i.excludedTags,
  );
  if (!await _confirm(
    context,
    tr(context, '记住排除条件', 'Remember exclusions'),
    '${describeIntent(rule, english: c.english)}\n\n${tr(context, '对今后的推荐生效。可在音乐记忆中删除。', 'Applies to future recommendations. Remove it in Music memory.')}',
    tr(context, '记住', 'Remember'),
  )) {
    return;
  }
  if (context.mounted) {
    await guard(context, () async {
      await c.book.remember(rule);
      if (context.mounted) {
        message(context, tr(context, '已记住排除条件', 'Exclusions saved'));
      }
    });
  }
}

Future<void> _save(
  BuildContext context,
  SenseController c, {
  bool recipe = false,
}) async {
  var name = '';
  final intent = c.intent;
  final preview = c.results;
  final entered = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final valid =
            name.isNotEmpty &&
            !(recipe
                ? c.book.recipes.containsKey(name)
                : c.book.mixes.containsKey(name));
        void save() {
          if (valid) Navigator.pop(ctx, name);
        }

        return AlertDialog(
          title: Text(
            recipe
                ? tr(ctx, '保存听法', 'Save recipe')
                : tr(ctx, '保存歌单', 'Save mix'),
          ),
          scrollable: true,
          content: SizedBox(
            width: 380,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  recipe
                      ? tr(
                          ctx,
                          '下次按这些条件在本地重新选歌。',
                          'Save the criteria. Run again without calling AI.',
                        )
                      : tr(
                          ctx,
                          '仅保存在 XL Sense。平台歌曲会在播放时检查授权。',
                          'Saved in XL Sense only. Platform access is checked at playback.',
                        ),
                ),
                const SizedBox(height: 16),
                TextField(
                  autofocus: true,
                  maxLength: 48,
                  onChanged: (s) => update(() => name = s.trim()),
                  onSubmitted: (_) => save(),
                  decoration: InputDecoration(
                    hintText: tr(ctx, '输入名称', 'Name'),
                    errorText: name.isNotEmpty && !valid
                        ? tr(ctx, '名称已存在', 'Name already used')
                        : null,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr(ctx, '取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: valid ? save : null,
              child: Text(tr(ctx, '保存', 'Save')),
            ),
          ],
        );
      },
    ),
  );
  if (!context.mounted || entered == null) return;
  if (!identical(preview, c.results)) {
    message(
      context,
      tr(context, '预览已变化，请重新保存', 'Mix changed. Please save again.'),
    );
    return;
  }
  await guard(context, () async {
    if (recipe) {
      await c.book.saveRecipe(entered, intent);
    } else {
      await c.save(entered);
    }
    if (context.mounted) {
      message(context, tr(context, '已保存「$entered」', 'Saved “$entered”'));
    }
  });
}

Future<void> _saved(
  BuildContext context,
  SenseController c,
  ValueChanged<SenseIntent> preview,
) async {
  final book = c.book;
  final chosen = await showDialog<({String name, bool recipe})>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(ctx, '歌单和听法', 'Mixes & recipes')),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: ListenableBuilder(
          listenable: book,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final recipe in [false, true])
                for (final name in recipe ? book.recipes.keys : book.mixes.keys)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      recipe
                          ? Icons.bookmark_outline_rounded
                          : Icons.queue_music_rounded,
                    ),
                    title: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      recipe
                          ? tr(ctx, '听法 · 重新选歌', 'Recipe · regenerate')
                          : tr(
                              ctx,
                              '歌单 · ${book.mixes[name]!.length} 首',
                              'Mix · ${book.mixes[name]!.length} tracks',
                            ),
                    ),
                    onTap: () =>
                        Navigator.pop(ctx, (name: name, recipe: recipe)),
                    trailing: IconButton(
                      tooltip: tr(ctx, '删除', 'Delete'),
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        if (await _confirm(
                              ctx,
                              tr(ctx, '确认删除？', 'Delete saved item?'),
                              name,
                              tr(ctx, '删除', 'Delete'),
                            ) &&
                            ctx.mounted) {
                          await guard(
                            ctx,
                            () => recipe
                                ? book.removeRecipe(name)
                                : book.removeMix(name),
                          );
                          if (ctx.mounted &&
                              book.recipes.isEmpty &&
                              book.mixes.isEmpty) {
                            Navigator.pop(ctx);
                          }
                        }
                      },
                    ),
                  ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(tr(ctx, '关闭', 'Close')),
        ),
      ],
    ),
  );
  if (!context.mounted || chosen == null) return;
  if (chosen.recipe) {
    if (book.recipes[chosen.name] case final intent?) preview(intent);
  } else {
    c.openMix(chosen.name);
  }
}

const _customBudget = -1;
const _budgetOptions = [...SenseBudget.limits, _customBudget];

Future<void> _selectBudget(
  BuildContext context,
  SenseBudget budget,
  int choice,
) async {
  if (choice == _customBudget) {
    final form = GlobalKey<FormState>();
    int? amount;
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) {
        void save() {
          if (!form.currentState!.validate()) return;
          form.currentState!.save();
          Navigator.pop(ctx, amount);
        }

        return AlertDialog(
          title: Text(tr(ctx, '自定义每日额度', 'Custom daily budget')),
          content: Form(
            key: form,
            child: TextFormField(
              key: const ValueKey('custom-budget-input'),
              autofocus: true,
              initialValue: budget.limit < 0 ? '' : budget.limit.toString(),
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Tokens',
                helperText: tr(ctx, '输入 0 关闭 AI 解析', 'Enter 0 to disable AI'),
              ),
              validator: (text) {
                final value = int.tryParse(text?.trim() ?? '', radix: 10);
                if (value == null || !SenseBudget.validLimit(value)) {
                  return tr(
                    ctx,
                    '请输入 0 或至少 416 的整数',
                    'Enter 0 or an integer ≥ 416',
                  );
                }
                return null;
              },
              onSaved: (text) => amount = int.parse(text!.trim(), radix: 10),
              onFieldSubmitted: (_) => save(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr(ctx, '取消', 'Cancel')),
            ),
            FilledButton(onPressed: save, child: Text(tr(ctx, '保存', 'Save'))),
          ],
        );
      },
    );
    if (result == null || !context.mounted) return;
    choice = result;
  }
  await guard(context, () => budget.setLimit(choice));
}

String _budgetLabel(BuildContext context, int limit) => switch (limit) {
  0 => tr(context, '关闭', 'Off'),
  SenseBudget.unlimited => tr(context, '不限制', 'Unlimited'),
  _customBudget => tr(context, '自定义', 'Custom'),
  1000000 ||
  5000000 ||
  10000000 => tr(context, '${limit ~/ 10000} 万', '${limit ~/ 1000000}M'),
  _ => '$limit',
};

String _budgetUsage(BuildContext context, SenseBudget budget) => tr(
  context,
  '今日 ${budget.calls} 次 · ${budget.estimated ? '约 ' : ''}${budget.used} token',
  'Today · ${budget.calls} ${budget.calls == 1 ? 'call' : 'calls'} · ${budget.estimated ? '~' : ''}${budget.used} tokens',
);

class SenseSettingsCard extends StatelessWidget {
  const SenseSettingsCard({required this.controller, super.key});
  final SenseController controller;
  @override
  Widget build(BuildContext context) {
    final c = controller;
    return ListenableBuilder(
      listenable: Listenable.merge([
        c,
        c.plugins,
        c.memory,
        c.tags,
        c.book,
        c.budget,
        c.store,
      ]),
      builder: (context, _) {
        if (!c.ready ||
            (c.plugins.firstRecommender == null &&
                !c.memory.enabled &&
                !c.memory.alwaysAllowSearch &&
                c.memory.count == 0 &&
                c.tags.count == 0 &&
                c.book.rules.isEmpty &&
                c.book.mixes.isEmpty &&
                c.book.recipes.isEmpty &&
                c.budget.calls == 0)) {
          return const SizedBox.shrink();
        }
        return SettingsGroup(
          title: 'XL Sense',
          icon: Icons.graphic_eq_rounded,
          rows: [
            SettingRow(
              icon: Icons.psychology_outlined,
              title: tr(context, '学习与隐私', 'Learning & privacy'),
              description: c.learning && c.plugins.firstRecommender != null
                  ? tr(context, '学习中', 'Learning active')
                  : tr(context, '学习已暂停', 'Learning paused'),
              onTap: () => _memory(context, c),
            ),
            SettingRow(
              icon: Icons.auto_awesome_outlined,
              title: tr(context, '音乐记忆', 'Music memory'),
              onTap: () => _journal(context, c),
            ),
            SettingRow(
              icon: Icons.manage_search_rounded,
              title: tr(context, '学习记录', 'Learning activity'),
              description: tr(
                context,
                '${c.memory.count} 条记录',
                '${c.memory.count} events',
              ),
              onTap: () => showSenseInspector(context, c),
            ),
            SettingRow(
              icon: Icons.data_usage_rounded,
              title: tr(context, 'AI 解析每日额度', 'Daily AI token budget'),
              description: _budgetUsage(context, c.budget),
              trailing: SettingChoice<int>(
                key: const ValueKey('sense-budget'),
                selection: c.budget.limit,
                values: _budgetOptions,
                label: (value) => _budgetLabel(context, value),
                onSelect: (value) => _selectBudget(context, c.budget, value),
              ),
            ),
          ],
        );
      },
    );
  }
}

Future<void> _memory(BuildContext context, SenseController c) {
  final budget = c.budget;
  final m = c.memory;
  final book = c.book;
  String t(String zh, String en) => tr(context, zh, en);
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      Widget clear(
        String title,
        String explanation,
        Future<void> Function() action,
      ) => TextButton(
        onPressed: () async {
          if (await _confirm(ctx, title, explanation, t('清空', 'Clear')) &&
              ctx.mounted) {
            await guard(ctx, action);
          }
        },
        child: Text(t('清空', 'Clear')),
      );
      return AlertDialog(
        title: Text(t('学习与隐私', 'Learning & privacy')),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              c,
              c.store,
              c.plugins,
              m,
              budget,
              c.tags,
              book,
            ]),
            builder: (ctx, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  key: const ValueKey('sense-learning'),
                  value: m.enabled,
                  title: Text(t('从听歌习惯学习', 'Learn from listening')),
                  onChanged: (v) => guard(ctx, () => m.setEnabled(v)),
                  subtitle: Text(
                    c.plugins.firstRecommender == null
                        ? t(
                            '启用推荐插件后才会学习。',
                            'Enable a recommendation plugin to learn.',
                          )
                        : !c.store.historyEnabled
                        ? t(
                            '播放历史已关闭，学习暂停。',
                            'Listening history is off. Learning paused.',
                          )
                        : t(
                            '本地记录保留 90 天，平台明细仅本次使用。关闭后停止记录和使用。',
                            'Local signals last up to 90 days. Platform details stay in this session. Turning learning off pauses collection and use.',
                          ),
                  ),
                ),
                if ((m.enabled && c.connected) || m.platformLearning)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: m.platformLearning,
                    title: Text(t('记住平台听歌习惯', 'Remember platform habits')),
                    subtitle: Text(
                      t(
                        '跨账号保留 90 天的歌手和场景汇总，关闭即删除。',
                        'With learning on, keep daily artist, scene and feedback totals across accounts for 90 days. Turn off to delete.',
                      ),
                    ),
                    onChanged: (v) =>
                        guard(ctx, () => m.setPlatformLearning(v)),
                  ),
                if (c.connected || m.alwaysAllowSearch) ...[
                  const Divider(),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    key: const ValueKey('sense-allow-search'),
                    value: m.alwaysAllowSearch,
                    title: Text(t('始终允许联网找歌', 'Always allow catalog searches')),
                    subtitle: Text(
                      t(
                        '联网找歌会把关键词发给音乐平台。关闭后每次先询问。',
                        'Search sends keywords to connected platforms. Turn off to ask each time.',
                      ),
                    ),
                    onChanged: (v) =>
                        guard(ctx, () => m.setAlwaysAllowSearch(v)),
                  ),
                ],
                const Divider(),
                Text(
                  t('AI 解析每日额度', 'Daily AI token budget'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                _Note(
                  t(
                    '${_budgetUsage(ctx, budget)}。只统计 XL Sense。',
                    '${_budgetUsage(ctx, budget)}. XL Sense only.',
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final value in _budgetOptions)
                      ChoiceChip(
                        label: Text(_budgetLabel(ctx, value)),
                        selected: value == _customBudget
                            ? !SenseBudget.limits.contains(budget.limit)
                            : budget.limit == value,
                        showCheckmark: false,
                        onSelected: (_) => _selectBudget(ctx, budget, value),
                      ),
                  ],
                ),
                if (!SenseBudget.limits.contains(budget.limit))
                  _Note(_budgetLabel(ctx, budget.limit)),
                if (budget.limit == SenseBudget.unlimited)
                  _Note(
                    t(
                      '不限额度时，AI 服务商仍可能收费。',
                      'Provider charges may still apply.',
                    ),
                  ),
                if (!c.hasModel)
                  _Note(t('本地选歌无需连接 AI。', 'Local mixes need no setup.')),
                if (m.count > 0 ||
                    m.hasPlatformSummaries ||
                    c.tags.count > 0 ||
                    book.rules.isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      t('管理记录、标签与排除条件', 'Manage history, tags and exclusions'),
                    ),
                    children: [
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          t(
                            '听歌行为 · ${m.count}',
                            'Listening signals · ${m.count}',
                          ),
                        ),
                        subtitle: m.hasPlatformSummaries
                            ? Text(
                                t(
                                  '另存有平台汇总，清空时一并删除。',
                                  'Clearing also removes saved streaming summaries.',
                                ),
                              )
                            : null,
                        trailing: _ifAny(
                          m.count + (m.hasPlatformSummaries ? 1 : 0),
                          clear(
                            t('清空听歌行为？', 'Clear signals?'),
                            t(
                              '删除自动偏好和每日摘要，保留锁定偏好、播放历史、标签和歌单。',
                              'History, tags and saved mixes will remain.',
                            ),
                            m.clear,
                          ),
                        ),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          t(
                            '本地歌曲标签 · ${c.tags.count}',
                            'Tagged tracks · ${c.tags.count}',
                          ),
                        ),
                        trailing: _ifAny(
                          c.tags.count,
                          clear(
                            t('清空标签？', 'Clear tags?'),
                            t(
                              '这会移除分类结果和手动标注，已保存的歌单不受影响。',
                              'Removes imported and custom tags. Saved playlists stay intact.',
                            ),
                            c.tags.clear,
                          ),
                        ),
                      ),
                      for (final rule in book.rules)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(describeIntent(rule, english: c.english)),
                          trailing: IconButton(
                            tooltip: t('忘记', 'Forget'),
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () =>
                                guard(ctx, () => book.forgetRule(rule)),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('完成', 'Done')),
          ),
        ],
      );
    },
  );
}

Widget? _ifAny(int count, Widget action) => count > 0 ? action : null;
