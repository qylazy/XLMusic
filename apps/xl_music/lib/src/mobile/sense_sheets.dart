import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../account_ui.dart' show localizedPlatformName;
import '../ai/ai_connections.dart';
import '../app_language.dart';
import '../desktop_platform.dart';
import '../sense/budget.dart';
import '../sense/controller.dart';
import '../sense/journal.dart' show validTaste;
import '../sense/models.dart';
import '../sense/recommend.dart';
import '../unified_music.dart';
import 'neon.dart';
import 'sense_shared.dart';

// ---------------------------------------------------------------------------
// Mix Options Bottom Sheet
// ---------------------------------------------------------------------------

/// Mobile bottom sheet for configuring Mix options (AI requests/picks, platform
/// playlists & favorites, catalog search, auto-fill radio, and token budget).
Future<void> showMobileSenseOptionsSheet(
  BuildContext context, {
  required SenseController controller,
  required bool refresh,
  required bool search,
  required bool aiEnabled,
  required bool radio,
  required ValueChanged<bool> onRefreshChanged,
  required ValueChanged<bool> onSearchChanged,
  required ValueChanged<bool> onAiChanged,
  required ValueChanged<bool> onRadioChanged,
  required VoidCallback onAiSettings,
  required VoidCallback onAccounts,
  required VoidCallback onOpenPrivacy,
}) => showNeonSheet<void>(
  context,
  maxHeightFraction: 0.88,
  builder: (sheetCtx) {
    var localRefresh = refresh;
    var localSearch = search;
    var localAi = aiEnabled;
    var localRadio = radio;

    return StatefulBuilder(
      builder: (ctx, setSheetState) {
        final pad = ctx.neonMetrics.pagePadding;
        String l(String zh, String en) => tr(ctx, zh, en);

        return ListenableBuilder(
          listenable: Listenable.merge([
            controller,
            controller.budget,
            controller.memory,
            controller.ai,
          ]),
          builder: (ctx, _) {
            final aiAvailable =
                controller.hasModel && controller.budget.enabled;
            final providerLabel = controller.ai == null
                ? null
                : tr(
                    ctx,
                    controller.ai!.selected.label,
                    controller.ai!.selected.englishLabel,
                  );
            final modelName = controller.hasModel
                ? controller.ai!.state(controller.ai!.selected).model
                : '';
            final aiSubtitle = !controller.hasModel
                ? l('未连接 AI 服务', 'Not connected')
                : !controller.budget.enabled
                ? l('AI 额度已关闭', 'AI budget off')
                : [
                    ?providerLabel,
                    if (modelName.isNotEmpty) modelName,
                  ].join(' · ');

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NeonSheetHeader(title: l('选歌选项', 'Mix options')),
                Flexible(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(pad, 14, pad, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 14,
                      children: [
                        NeonGroupCard(
                          title: l('选歌范围与 AI', 'Sources & AI'),
                          children: [
                            if (aiAvailable)
                              NeonListRow(
                                icon: Icons.auto_awesome_rounded,
                                title: l('AI 理解与选歌', 'AI requests and picks'),
                                subtitle: aiSubtitle,
                                trailing: Switch(
                                  value: localAi,
                                  onChanged: (v) {
                                    setSheetState(() => localAi = v);
                                    onAiChanged(v);
                                  },
                                ),
                                onTap: () {
                                  final next = !localAi;
                                  setSheetState(() => localAi = next);
                                  onAiChanged(next);
                                },
                              )
                            else
                              NeonListRow(
                                icon: Icons.auto_awesome_outlined,
                                title: l('AI 理解与选歌', 'AI requests and picks'),
                                subtitle: aiSubtitle,
                                showChevron: true,
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  if (!controller.hasModel) {
                                    onAiSettings();
                                  } else {
                                    onOpenPrivacy();
                                  }
                                },
                              ),
                            if (controller.connected) ...[
                              NeonListRow(
                                icon: Icons.cloud_download_outlined,
                                title: l('加入平台收藏和歌单', 'Include platform music'),
                                trailing: Switch(
                                  value: localRefresh,
                                  onChanged: (v) {
                                    setSheetState(() => localRefresh = v);
                                    onRefreshChanged(v);
                                  },
                                ),
                                onTap: () {
                                  final next = !localRefresh;
                                  setSheetState(() => localRefresh = next);
                                  onRefreshChanged(next);
                                },
                              ),
                              NeonListRow(
                                icon: Icons.travel_explore_rounded,
                                title: l('联网找歌', 'Search catalogs'),
                                subtitle: controller.memory.alwaysAllowSearch
                                    ? null
                                    : l('首次搜索前询问确认', 'Asks before searching'),
                                trailing: Switch(
                                  value: localSearch,
                                  onChanged: (v) {
                                    setSheetState(() => localSearch = v);
                                    onSearchChanged(v);
                                  },
                                ),
                                onTap: () {
                                  final next = !localSearch;
                                  setSheetState(() => localSearch = next);
                                  onSearchChanged(next);
                                },
                              ),
                            ] else
                              NeonListRow(
                                icon: Icons.cloud_outlined,
                                title: l('连接音乐平台', 'Connect music accounts'),
                                showChevron: true,
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  onAccounts();
                                },
                              ),
                          ],
                        ),
                        NeonGroupCard(
                          title: l('播放与续播', 'Playback'),
                          children: [
                            NeonListRow(
                              icon: Icons.all_inclusive_rounded,
                              title: l('智能续播', 'Auto-fill radio'),
                              subtitle: l(
                                '剩余 ≤3 首自动补歌，不用 AI',
                                'Auto-fills at ≤3 left · 0 AI tokens',
                              ),
                              trailing: Switch(
                                value: localRadio,
                                onChanged: (v) {
                                  setSheetState(() => localRadio = v);
                                  onRadioChanged(v);
                                },
                              ),
                              onTap: () {
                                final next = !localRadio;
                                setSheetState(() => localRadio = next);
                                onRadioChanged(next);
                              },
                            ),
                          ],
                        ),
                        NeonGroupCard(
                          title: l('额度与服务', 'Budget & services'),
                          children: [
                            NeonListRow(
                              icon: Icons.data_usage_rounded,
                              title: l('每日 AI 额度', 'Daily AI budget'),
                              subtitle: mobileSenseBudgetUsage(
                                ctx,
                                controller.budget,
                              ),
                              valueText: mobileSenseBudgetLabel(
                                ctx,
                                controller.budget.limit,
                              ),
                              showChevron: true,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                onOpenPrivacy();
                              },
                            ),
                            if (controller.ai != null)
                              NeonListRow(
                                icon: Icons.receipt_long_outlined,
                                title: l('AI 请求明细', 'AI request history'),
                                showChevron: true,
                                onTap: () {
                                  Navigator.of(ctx).pop();
                                  showMobileAiUsageSheet(
                                    context,
                                    controller.ai!,
                                  );
                                },
                              ),
                            NeonListRow(
                              icon: Icons.hub_outlined,
                              title: l('管理 AI 服务', 'AI services'),
                              valueText: providerLabel ?? l('未连接', 'Not set'),
                              showChevron: true,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                onAiSettings();
                              },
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
        );
      },
    );
  },
);

// ---------------------------------------------------------------------------
// Why This Song & Preference Feedback Sheet
// ---------------------------------------------------------------------------

/// Mobile bottom sheet explaining why a track was picked and allowing the user
/// to lock artist preferences, edit local tags, remember exclusions, or skip.
Future<void> showMobileWhySheet(
  BuildContext context,
  SenseController c,
  SenseResult item,
) async {
  String l(String zh, String en) => tr(context, zh, en);
  final artist = item.row.artist.trim();
  final explanation = mobileSenseReasonExplanation(context, item);
  final localRow = item.row is LocalMusicRow ? item.row as LocalMusicRow : null;
  final cloudRow = item.row is CloudMusicRow ? item.row as CloudMusicRow : null;

  final decision = await showNeonSheet<String>(
    context,
    maxHeightFraction: 0.85,
    builder: (ctx) {
      final t = ctx.neon;
      final pad = ctx.neonMetrics.pagePadding;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 12),
            child: Row(
              spacing: 12,
              children: [
                NeonArtwork(
                  image: mobileSenseTrackArtwork(item.row, size: 52),
                  seed: item.row.title.hashCode,
                  size: 52,
                  radius: 12,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [
                      Text(
                        item.row.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.titleMedium(t),
                      ),
                      Text(
                        [
                          if (artist.isNotEmpty) artist,
                          if (cloudRow != null)
                            localizedPlatformName(ctx, cloudRow.source.platform)
                          else
                            l('本机曲库', 'Local library'),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 0.8, thickness: 0.8, color: t.hairline),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(pad, 14, pad, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: t.accentSoft,
                      borderRadius: NeonRadius.card,
                      border: Border.all(color: t.activeBorder, width: 0.8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Row(
                          spacing: 6,
                          children: [
                            Icon(
                              Icons.auto_awesome_rounded,
                              size: 16,
                              color: t.accentInk,
                            ),
                            Text(
                              l('推荐理由', 'Why this song'),
                              style: NeonTypography.labelSmall(t)
                                  .copyWith(color: t.accentInk),
                            ),
                          ],
                        ),
                        Text(
                          item.reason,
                          style: NeonTypography.bodyLarge(t)
                              .copyWith(color: t.ink, fontSize: 15),
                        ),
                        if (explanation != null)
                          Text(
                            explanation,
                            style: NeonTypography.bodySmall(t)
                                .copyWith(color: t.muted, height: 1.48),
                          ),
                      ],
                    ),
                  ),
                  if (validTaste(artist))
                    NeonGroupCard(
                      title: l('偏好调整', 'Preferences'),
                      children: [
                        NeonListRow(
                          icon: Icons.thumb_up_alt_outlined,
                          title: l('多推荐 $artist', 'More by $artist'),
                          onTap: () => Navigator.of(ctx).pop('more'),
                        ),
                        NeonListRow(
                          icon: Icons.thumb_down_alt_outlined,
                          title: l('少推荐 $artist', 'Less by $artist'),
                          subtitle: l('不移除收藏', 'Keeps favorites'),
                          onTap: () => Navigator.of(ctx).pop('less'),
                        ),
                      ],
                    ),
                  NeonGroupCard(
                    children: [
                      if (c.canRemember)
                        NeonListRow(
                          icon: Icons.push_pin_outlined,
                          title: l('记住当前排除条件', 'Remember exclusions'),
                          subtitle: describeIntent(
                            SenseIntent(
                              scene: c.intent.scene,
                              excludedArtist: c.intent.excludedArtist,
                              excludeLive: c.intent.excludeLive,
                              exceptArtist: c.intent.exceptArtist,
                              excludedTags: c.intent.excludedTags,
                            ),
                            english: c.english,
                          ),
                          onTap: () => Navigator.of(ctx).pop('remember'),
                        ),
                      if (localRow != null)
                        NeonListRow(
                          icon: Icons.sell_outlined,
                          title: l('编辑本地歌曲标签', 'Edit local song tags'),
                          onTap: () => Navigator.of(ctx).pop('tags'),
                        ),
                      NeonListRow(
                        icon: Icons.close_rounded,
                        title: l('这次不听这首', 'Skip in this mix'),
                        destructive: true,
                        onTap: () => Navigator.of(ctx).pop('remove'),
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
  );
  if (!context.mounted || decision == null) return;
  switch (decision) {
    case 'remove':
      c.remove(item.id);
    case 'more' || 'less':
      await mobileSenseGuard(context, () async {
        await c.journal.edit(
          null,
          TasteNote(artist, less: decision == 'less', locked: true),
        );
        if (context.mounted) {
          showNeonToast(
            context,
            l('已记住，下次选歌时生效', 'Saved for your next mix'),
            tone: NeonNoticeTone.success,
          );
        }
      });
    case 'remember':
      await confirmMobileRememberExclusions(context, c);
    case 'tags':
      if (localRow != null) {
        await showMobileTagEditorSheet(context, c, localRow);
      }
  }
}

// ---------------------------------------------------------------------------
// Edit Local Song Tags Sheet
// ---------------------------------------------------------------------------

/// Mobile bottom sheet for manually tagging a local track across all categories.
Future<void> showMobileTagEditorSheet(
  BuildContext context,
  SenseController c,
  LocalMusicRow row,
) async {
  String l(String zh, String en) => tr(context, zh, en);
  final values = c.tags.labels(row.track).toSet();
  final saved = await showNeonSheet<bool>(
    context,
    maxHeightFraction: 0.90,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final t = ctx.neon;
        final pad = ctx.neonMetrics.pagePadding;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: row.title,
              subtitle: values.isEmpty
                  ? null
                  : l('已选 ${values.length} 个', '${values.length} selected'),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, 14, pad, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [
                    for (final entry in senseLabelGroups.entries)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          Text(
                            mobileSenseGroupLabel(ctx, entry.key),
                            style: NeonTypography.labelSmall(t),
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final tag in entry.value)
                                if (tag != '纯音乐' || entry.key == 'genre')
                                  NeonChip(
                                    label: tag,
                                    selected: values.contains(tag),
                                    onTap: () => setSheetState(() {
                                      if (values.contains(tag)) {
                                        values.remove(tag);
                                      } else {
                                        values.add(tag);
                                      }
                                    }),
                                  ),
                            ],
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            Divider(height: 0.8, thickness: 0.8, color: t.hairline),
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 12, pad, 14),
              child: Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: NeonPillButton(
                      label: l('取消', 'Cancel'),
                      tone: NeonButtonTone.secondary,
                      expanded: true,
                      onPressed: () => Navigator.of(ctx).pop(false),
                    ),
                  ),
                  Expanded(
                    child: NeonPillButton(
                      label: l('保存标签', 'Save tags'),
                      expanded: true,
                      onPressed: () => Navigator.of(ctx).pop(true),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
  if (context.mounted && saved == true) {
    await mobileSenseGuard(context, () async {
      await c.tags.setLabels(row.track, values.toList());
      if (context.mounted) {
        showNeonToast(
          context,
          l('标签已保存', 'Tags saved'),
          tone: NeonNoticeTone.success,
        );
      }
    });
  }
}

// ---------------------------------------------------------------------------
// Remember Exclusions, Save Mix/Recipe, and Saved Book Manager
// ---------------------------------------------------------------------------

/// Confirms remembering the active request's exclusion rules permanently.
Future<void> confirmMobileRememberExclusions(
  BuildContext context,
  SenseController c,
) async {
  final i = c.intent;
  final rule = SenseIntent(
    scene: i.scene,
    excludedArtist: i.excludedArtist,
    excludeLive: i.excludeLive,
    exceptArtist: i.exceptArtist,
    excludedTags: i.excludedTags,
  );
  final ok = await showNeonConfirmSheet(
    context,
    title: tr(context, '记住排除条件', 'Remember exclusions'),
    icon: Icons.push_pin_outlined,
    message:
        '${describeIntent(rule, english: c.english)}\n\n${tr(context, '对今后的推荐生效。可在「音乐记忆」中随时删除。', 'Applies to future recommendations. Remove it anytime in Music memory.')}',
    confirmLabel: tr(context, '记住', 'Remember'),
    cancelLabel: tr(context, '取消', 'Cancel'),
  );
  if (!ok || !context.mounted) return;
  await mobileSenseGuard(context, () async {
    await c.book.remember(rule);
    if (context.mounted) {
      showNeonToast(
        context,
        tr(context, '已记住排除条件', 'Exclusions saved'),
        tone: NeonNoticeTone.success,
      );
    }
  });
}

/// Bottom sheet to save the current preview as either a fixed playlist or a
/// reusable dynamic recipe.
Future<void> showMobileSaveMixSheet(
  BuildContext context,
  SenseController c, {
  bool initialRecipe = false,
  bool allowModeSwitch = true,
}) async {
  String l(String zh, String en) => tr(context, zh, en);
  final intent = c.intent;
  final preview = c.results;
  final nameController = TextEditingController();
  var recipe = initialRecipe;

  final result = await showNeonSheet<({String name, bool recipe})>(
    context,
    waitForDismissal: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final pad = ctx.neonMetrics.pagePadding;
        final trimmed = nameController.text.trim();
        final duplicate =
            trimmed.isNotEmpty &&
            (recipe
                ? c.book.recipes.containsKey(trimmed)
                : c.book.mixes.containsKey(trimmed));
        final valid = trimmed.isNotEmpty && !duplicate;

        void submit() {
          if (valid) Navigator.of(ctx).pop((name: trimmed, recipe: recipe));
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: recipe
                  ? l('保存动态听法', 'Save recipe')
                  : l('保存歌单', 'Save mix'),
              subtitle: recipe
                  ? l('按条件离线重选，不用 AI', 'Regenerates locally · 0 AI')
                  : l(
                      '固定保存 ${preview.length} 首',
                      'Saves ${preview.length} tracks',
                    ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, 14, pad, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    if (allowModeSwitch && c.savedName == null)
                      NeonSegmentedControl<bool>(
                        selected: recipe,
                        onChanged: (v) => setSheetState(() => recipe = v),
                        segments: [
                          NeonSegment(
                            value: false,
                            label: l('固定歌单', 'Fixed mix'),
                            icon: Icons.queue_music_rounded,
                          ),
                          NeonSegment(
                            value: true,
                            label: l('动态听法', 'Recipe'),
                            icon: Icons.bookmark_outline_rounded,
                          ),
                        ],
                      ),
                    TextField(
                      key: const ValueKey('mobile-sense-save-name'),
                      controller: nameController,
                      autofocus: true,
                      maxLength: 48,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setSheetState(() {}),
                      onSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        hintText: recipe
                            ? l('如：深夜慢歌不听现场', 'e.g. Late-night slow picks')
                            : l('输入歌单名称', 'Enter mix name'),
                        errorText: duplicate
                            ? l('名称已存在，请换一个', 'Name already used')
                            : null,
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
                            onPressed: valid ? submit : null,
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
  if (!context.mounted || result == null) return;
  if (!identical(preview, c.results)) {
    showNeonToast(
      context,
      l('预览已变化，请重新保存', 'Mix changed. Please save again.'),
      tone: NeonNoticeTone.warning,
    );
    return;
  }
  await mobileSenseGuard(context, () async {
    if (result.recipe) {
      await c.book.saveRecipe(result.name, intent);
    } else {
      await c.save(result.name);
    }
    if (context.mounted) {
      showNeonToast(
        context,
        l('已保存「${result.name}」', 'Saved “${result.name}”'),
        tone: NeonNoticeTone.success,
      );
    }
  });
}

/// Bottom sheet displaying all saved fixed mixes & reusable dynamic recipes.
Future<void> showMobileSavedBookSheet(
  BuildContext context,
  SenseController c,
  ValueChanged<SenseIntent> onRunRecipe,
) async {
  final book = c.book;
  final chosen = await showNeonSheet<({String name, bool recipe})>(
    context,
    maxHeightFraction: 0.86,
    builder: (ctx) => ListenableBuilder(
      listenable: book,
      builder: (ctx, _) {
        final t = ctx.neon;
        final pad = ctx.neonMetrics.pagePadding;
        String l(String zh, String en) => tr(ctx, zh, en);
        final mixes = book.mixes.entries.toList();
        final recipes = book.recipes.entries.toList();

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: l('保存的歌单与听法', 'Saved mixes & recipes'),
              subtitle: l(
                '歌单 ${mixes.length} 个 · 听法 ${recipes.length} 个',
                '${mixes.length} mixes · ${recipes.length} recipes',
              ),
            ),
            Flexible(
              child: mixes.isEmpty && recipes.isEmpty
                  ? NeonEmptyState(
                      icon: Icons.bookmarks_outlined,
                      title: l('还没有保存内容', 'Nothing saved yet'),
                      description: '',
                    )
                  : SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(pad, 14, pad, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 16,
                        children: [
                          if (mixes.isNotEmpty)
                            NeonGroupCard(
                              title: l(
                                '固定歌单 (${mixes.length})',
                                'Fixed mixes (${mixes.length})',
                              ),
                              children: [
                                for (final entry in mixes)
                                  NeonListRow(
                                    icon: Icons.queue_music_rounded,
                                    title: entry.key,
                                    subtitle: l(
                                      '${entry.value.length} 首',
                                      englishCount(entry.value.length, 'track'),
                                    ),
                                    onTap: () => Navigator.of(ctx)
                                        .pop((name: entry.key, recipe: false)),
                                    trailing: NeonIconPill(
                                      icon: Icons.delete_outline_rounded,
                                      size: 38,
                                      iconSize: 19,
                                      color: t.muted,
                                      tooltip: l('删除', 'Delete'),
                                      onPressed: () async {
                                        final ok = await showNeonConfirmSheet(
                                          ctx,
                                          title: l('确认删除？', 'Delete mix?'),
                                          message: entry.key,
                                          confirmLabel: l('删除', 'Delete'),
                                          cancelLabel: l('取消', 'Cancel'),
                                          destructive: true,
                                          icon: Icons.delete_outline_rounded,
                                        );
                                        if (ok && ctx.mounted) {
                                          await mobileSenseGuard(
                                            ctx,
                                            () => book.removeMix(entry.key),
                                          );
                                          if (ctx.mounted &&
                                              book.mixes.isEmpty &&
                                              book.recipes.isEmpty) {
                                            Navigator.of(ctx).pop();
                                          }
                                        }
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          if (recipes.isNotEmpty)
                            NeonGroupCard(
                              title: l(
                                '动态听法 (${recipes.length})',
                                'Dynamic recipes (${recipes.length})',
                              ),
                              children: [
                                for (final entry in recipes)
                                  NeonListRow(
                                    icon: Icons.bookmark_outline_rounded,
                                    title: entry.key,
                                    subtitle: () {
                                      final desc = describeIntent(
                                        entry.value,
                                        english: c.english,
                                      );
                                      return desc.isEmpty
                                          ? l(
                                              '听法 · 按可用曲库重新选歌',
                                              'Recipe · regenerate locally',
                                            )
                                          : desc;
                                    }(),
                                    onTap: () => Navigator.of(ctx)
                                        .pop((name: entry.key, recipe: true)),
                                    trailing: NeonIconPill(
                                      icon: Icons.delete_outline_rounded,
                                      size: 38,
                                      iconSize: 19,
                                      color: t.muted,
                                      tooltip: l('删除', 'Delete'),
                                      onPressed: () async {
                                        final ok = await showNeonConfirmSheet(
                                          ctx,
                                          title: l('确认删除？', 'Delete recipe?'),
                                          message: entry.key,
                                          confirmLabel: l('删除', 'Delete'),
                                          cancelLabel: l('取消', 'Cancel'),
                                          destructive: true,
                                          icon: Icons.delete_outline_rounded,
                                        );
                                        if (ok && ctx.mounted) {
                                          await mobileSenseGuard(
                                            ctx,
                                            () => book.removeRecipe(entry.key),
                                          );
                                          if (ctx.mounted &&
                                              book.mixes.isEmpty &&
                                              book.recipes.isEmpty) {
                                            Navigator.of(ctx).pop();
                                          }
                                        }
                                      },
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
  if (!context.mounted || chosen == null) return;
  if (chosen.recipe) {
    if (book.recipes[chosen.name] case final intent?) onRunRecipe(intent);
  } else {
    c.openMix(chosen.name);
  }
}

// ---------------------------------------------------------------------------
// Custom Budget Picker & AI Usage History Sheet
// ---------------------------------------------------------------------------

/// Applies a preset or prompts for a custom daily token budget limit.
Future<void> selectMobileBudget(
  BuildContext context,
  SenseBudget budget,
  int choice,
) async {
  var resolved = choice;
  if (choice == mobileCustomBudget) {
    final entered = await showMobileBudgetCustomSheet(context, budget);
    if (entered == null || !context.mounted) return;
    resolved = entered;
  }
  await mobileSenseGuard(context, () => budget.setLimit(resolved));
}

/// Bottom sheet allowing exact integer entry for custom daily token budget.
Future<int?> showMobileBudgetCustomSheet(
  BuildContext context,
  SenseBudget budget,
) async {
  String l(String zh, String en) => tr(context, zh, en);
  final formKey = GlobalKey<FormState>();
  final input = TextEditingController(
    text: budget.limit < 0 ? '' : budget.limit.toString(),
  );
  final value = await showNeonSheet<int>(
    context,
    waitForDismissal: true,
    builder: (ctx) {
      final pad = ctx.neonMetrics.pagePadding;
      void save() {
        if (!formKey.currentState!.validate()) return;
        Navigator.of(ctx).pop(int.parse(input.text.trim(), radix: 10));
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NeonSheetHeader(
            title: l('自定义每日额度', 'Custom daily budget'),
            subtitle: l(
              '输入 0 关闭 AI 解析，或输入不少于 416 的整数',
              'Enter 0 to disable AI, or an integer ≥ 416',
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, 14, pad, 16),
                child: Form(
                  key: formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      TextFormField(
                        key: const ValueKey('mobile-custom-budget-input'),
                        controller: input,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => save(),
                        decoration: InputDecoration(
                          labelText: 'Tokens',
                          hintText: '1000000',
                        ),
                        validator: (text) {
                          final parsed = int.tryParse(
                            text?.trim() ?? '',
                            radix: 10,
                          );
                          if (parsed == null ||
                              !SenseBudget.validLimit(parsed)) {
                            return l(
                              '请输入 0 或至少 416 的整数',
                              'Enter 0 or an integer ≥ 416',
                            );
                          }
                          return null;
                        },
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
                              onPressed: save,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
  input.dispose();
  return value;
}

/// Mobile Neon bottom sheet displaying 30-day local AI request history.
Future<void> showMobileAiUsageSheet(BuildContext context, AiConnections ai) =>
    showNeonSheet<void>(
      context,
      maxHeightFraction: 0.90,
      builder: (_) => _MobileAiUsageSheet(history: ai.usage),
    );

class _MobileAiUsageSheet extends StatefulWidget {
  const _MobileAiUsageSheet({required this.history});

  final AiUsageHistory history;

  @override
  State<_MobileAiUsageSheet> createState() => _MobileAiUsageSheetState();
}

class _MobileAiUsageSheetState extends State<_MobileAiUsageSheet> {
  bool _todayOnly = false;
  Timer? _rollover;

  @override
  void initState() {
    super.initState();
    _scheduleRollover();
  }

  void _scheduleRollover() {
    final now = DateTime.now();
    _rollover = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        if (mounted) {
          setState(() {});
          _scheduleRollover();
        }
      },
    );
  }

  @override
  void dispose() {
    _rollover?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    String l(String zh, String en) => tr(context, zh, en);

    return ListenableBuilder(
      listenable: widget.history,
      builder: (ctx, _) {
        final rows = widget.history.rows;
        final now = DateTime.now();
        final todayRows = rows
            .where((e) => DateUtils.isSameDay(e.time.toLocal(), now))
            .toList();
        final visible = _todayOnly ? todayRows : rows;

        Widget summaryCard(bool isToday, List<AiUsageRow> items) {
          final total = items.fold<int>(0, (sum, r) => sum + (r.tokens ?? 0));
          final approx = items.any((r) => r.estimated);
          final selected = isToday == _todayOnly;
          return Expanded(
            child: NeonPress(
              onTap: () => setState(() => _todayOnly = isToday),
              pressedScale: 0.98,
              haptic: NeonHapticKind.selection,
              selected: selected,
              child: AnimatedContainer(
                duration: NeonMotion.resolve(ctx, NeonMotion.quick),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: selected ? t.accentSoft : t.surfaceMuted,
                  borderRadius: NeonRadius.card,
                  border: Border.all(
                    color: selected ? t.activeBorder : t.hairline,
                    width: 0.85,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      isToday ? l('今天', 'Today') : l('近 30 天', 'Last 30 days'),
                      style: NeonTypography.labelSmall(t)
                          .copyWith(color: selected ? t.accentInk : t.muted),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        '${approx ? "≈ " : ""}${mobileSenseNumber(total)}',
                        style: NeonTypography.titleLarge(t)
                            .copyWith(fontFeatures: NeonTypography.tabular),
                      ),
                    ),
                    Text(
                      'tokens · ${items.length} ${l("次", "calls")}',
                      style: NeonTypography.tabularCaption(t),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: l('AI 请求明细', 'AI request history'),
              subtitle: l(
                '仅在本机保留 30 天 · ≈ 为估算',
                'Stored locally for 30 days · ≈ estimated',
              ),
            ),
            Flexible(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 14, pad, 10),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 10,
                        children: [
                          Row(
                            spacing: 10,
                            children: [
                              summaryCard(true, todayRows),
                              summaryCard(false, rows),
                            ],
                          ),
                          if (widget.history.failed)
                            NeonStatusPill(
                              label: l(
                                '部分记录未能读写，统计可能不完整',
                                'Some records could not be read or saved',
                              ),
                              tone: NeonStatusTone.danger,
                              icon: Icons.error_outline_rounded,
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (visible.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: NeonEmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: l('暂无请求记录', 'No requests yet'),
                        description: l(
                          '发起授权后的 AI 选歌、画像或追问后，这里会记录每次用量。',
                          'Authorized AI mixes, profiles, and follow-ups appear here.',
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(pad, 4, pad, 20),
                      sliver: SliverList.separated(
                        itemCount: visible.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final r = visible[i];
                          final time = r.time
                              .toLocal()
                              .toIso8601String()
                              .substring(0, 19)
                              .replaceFirst('T', ' ');
                          final (statusLabel, statusTone) = switch (r.outcome) {
                            AiOutcome.success => (
                              l('成功', 'Success'),
                              NeonStatusTone.success,
                            ),
                            AiOutcome.cancelled => (
                              l('已取消', 'Cancelled'),
                              NeonStatusTone.neutral,
                            ),
                            AiOutcome.failed => (
                              l('失败', 'Failed'),
                              NeonStatusTone.danger,
                            ),
                          };
                          return Container(
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              color: t.surface,
                              borderRadius: NeonRadius.control,
                              border: Border.all(
                                color: t.hairline,
                                width: 0.75,
                              ),
                            ),
                            child: Row(
                              spacing: 10,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    spacing: 3,
                                    children: [
                                      Text(
                                        l(r.purpose.zh, r.purpose.en),
                                        style: NeonTypography.bodyLarge(t)
                                            .copyWith(fontSize: 14),
                                      ),
                                      Text(
                                        [
                                          l(
                                            r.provider.label,
                                            r.provider.englishLabel,
                                          ),
                                          if (r.model.isNotEmpty) r.model,
                                        ].join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: NeonTypography.bodySmall(t),
                                      ),
                                      Text(
                                        time,
                                        style: NeonTypography.tabularCaption(t)
                                            .copyWith(color: t.subtle),
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  spacing: 5,
                                  children: [
                                    Text(
                                      r.tokens == null
                                          ? l('未知', 'Unknown')
                                          : '${r.estimated ? "≈ " : ""}${mobileSenseNumber(r.tokens!)}',
                                      style: NeonTypography.tabularCaption(t)
                                          .copyWith(color: t.ink, fontSize: 13),
                                    ),
                                    NeonStatusPill(
                                      label: statusLabel,
                                      tone: statusTone,
                                      compact: true,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Daily Mix & Readiness Subpage
// ---------------------------------------------------------------------------

/// Opens the mobile Daily Mix, Discovery Settings, and AI Readiness page.
Future<void> openMobileSenseDaily(
  BuildContext context, {
  required SenseController controller,
  required VoidCallback onAiSettings,
  required VoidCallback onAccounts,
  required VoidCallback onOpenPrivacy,
  required VoidCallback onBuildPortrait,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => MobileSenseDailyPage(
      controller: controller,
      onAiSettings: onAiSettings,
      onAccounts: onAccounts,
      onOpenPrivacy: onOpenPrivacy,
      onBuildPortrait: onBuildPortrait,
    ),
  ),
);

/// Full mobile page for Daily Mix settings, non-AI platform discovery,
/// daily AI consent, and readiness progress meters.
class MobileSenseDailyPage extends StatelessWidget {
  const MobileSenseDailyPage({
    required this.controller,
    required this.onAiSettings,
    required this.onAccounts,
    required this.onOpenPrivacy,
    required this.onBuildPortrait,
    super.key,
  });

  final SenseController controller;
  final VoidCallback onAiSettings;
  final VoidCallback onAccounts;
  final VoidCallback onOpenPrivacy;
  final VoidCallback onBuildPortrait;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    String l(String zh, String en) => tr(context, zh, en);

    return Scaffold(
      key: const ValueKey('mobile-sense-daily-page'),
      backgroundColor: t.canvas,
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            c,
            c.memory,
            c.journal,
            c.store,
            c.ai,
            c.budget,
          ]),
          builder: (context, _) {
            final g = c.progress;
            final hasProfile = c.journal.portrait.isNotEmpty;
            final allowed = c.learning && c.hasModel && c.budget.enabled;
            final readinessLabel = hasProfile
                ? l('已就绪 · 已有画像', 'Ready · Profile saved')
                : g.fraction >= 1
                ? l('已就绪 · 100%', 'Ready · 100%')
                : '${(g.fraction * 100).floor()}%';

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NeonPageHeader(
                  title: c.canDaily
                      ? l('每日 AI 推荐', 'Daily AI mix')
                      : l('每日推荐与进度', 'Daily mix & readiness'),
                  onBack: () => Navigator.of(context).pop(),
                  backTooltip: l('返回', 'Back'),
                  actions: [
                    if ((c.showingDaily && c.canDaily) || c.showingMemoryMix)
                      NeonIconPill(
                        icon: Icons.refresh_rounded,
                        tooltip: l('刷新今日推荐', 'Refresh daily mix'),
                        onPressed: c.busy
                            ? null
                            : () {
                                Navigator.of(context).pop();
                                mobileSenseGuard(context, c.refreshDailyMix);
                              },
                      ),
                  ],
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      pad,
                      8,
                      pad,
                      metrics.padding.bottom + 24,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: metrics.maxContentWidth,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 16,
                          children: [
                            // Learning & Non-AI Discovery
                            NeonGroupCard(
                              title: l('每日选歌', 'Daily mix'),
                              children: [
                                NeonListRow(
                                  icon: Icons.graphic_eq_rounded,
                                  title: l('从听歌习惯学习', 'Learn from listening'),
                                  subtitle: !c.store.historyEnabled
                                      ? l(
                                          '播放历史已关闭，学习暂停',
                                          'Listening history is off',
                                        )
                                      : null,
                                  trailing: Switch(
                                    value: c.memory.enabled,
                                    onChanged: (v) => mobileSenseGuard(
                                      context,
                                      () => c.memory.setEnabled(v),
                                    ),
                                  ),
                                  onTap: () => mobileSenseGuard(
                                    context,
                                    () =>
                                        c.memory.setEnabled(!c.memory.enabled),
                                  ),
                                ),
                                if (hasMusicWorkspace && !c.canDaily) ...[
                                  if (c.connected) ...[
                                    NeonListRow(
                                      key: const ValueKey(
                                        'mobile-sense-memory-platforms',
                                      ),
                                      icon: Icons.explore_outlined,
                                      title: l(
                                        '从已登录平台发现新歌',
                                        'Find music on connected services',
                                      ),
                                      subtitle: l(
                                        '避开已载入日推',
                                        'Skips loaded daily picks',
                                      ),
                                      trailing: Switch(
                                        value: c.daily.memoryPlatforms,
                                        onChanged: (v) => mobileSenseGuard(
                                          context,
                                          () => c.configureMemoryMix(
                                            platforms: v,
                                          ),
                                        ),
                                      ),
                                      onTap: () => mobileSenseGuard(
                                        context,
                                        () => c.configureMemoryMix(
                                          platforms: !c.daily.memoryPlatforms,
                                        ),
                                      ),
                                    ),
                                    if (c.learning &&
                                        c.daily.memoryPlatforms &&
                                        c.canSearchMemoryArtists)
                                      NeonListRow(
                                        key: const ValueKey(
                                          'mobile-sense-memory-artist-search',
                                        ),
                                        icon: Icons.person_search_outlined,
                                        title: l(
                                          '按偏好歌手找新歌',
                                          'Search by favorite artists',
                                        ),
                                        subtitle: l(
                                          '最多发送 3 位歌手名，不发画像与记录',
                                          'Up to 3 artist names · no profile/history',
                                        ),
                                        trailing: Switch(
                                          value: c.daily.memorySearch,
                                          onChanged: (v) => mobileSenseGuard(
                                            context,
                                            () => c.configureMemoryMix(
                                              searchArtists: v,
                                            ),
                                          ),
                                        ),
                                        onTap: () => mobileSenseGuard(
                                          context,
                                          () => c.configureMemoryMix(
                                            searchArtists:
                                                !c.daily.memorySearch,
                                          ),
                                        ),
                                      ),
                                  ] else
                                    NeonListRow(
                                      icon: Icons.cloud_outlined,
                                      title: l(
                                        '连接音乐平台发现更多新歌',
                                        'Connect streaming services',
                                      ),
                                      showChevron: true,
                                      onTap: () {
                                        Navigator.of(context).pop();
                                        onAccounts();
                                      },
                                    ),
                                ],
                                NeonListRow(
                                  icon: Icons.format_list_numbered_rounded,
                                  title: l('每次推荐数量', 'Songs per mix'),
                                  valueText: l(
                                    '${c.daily.count} 首',
                                    englishCount(c.daily.count, 'track'),
                                  ),
                                  stackedBottom: NeonSegmentedControl<int>(
                                    selected: c.daily.count,
                                    onChanged: (n) => mobileSenseGuard(
                                      context,
                                      () => c.setDailyCount(n),
                                    ),
                                    segments: [
                                      for (final n in [10, 20, 30, 50])
                                        NeonSegment(
                                          value: n,
                                          label: l('$n 首', '$n'),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),

                            if ((c.showingDaily && c.canDaily) ||
                                c.showingMemoryMix)
                              NeonPillButton(
                                label: l('刷新今日推荐', 'Refresh today’s mix'),
                                icon: Icons.refresh_rounded,
                                tone: NeonButtonTone.tonal,
                                expanded: true,
                                onPressed: c.busy
                                    ? null
                                    : () {
                                        Navigator.of(context).pop();
                                        mobileSenseGuard(
                                          context,
                                          c.refreshDailyMix,
                                        );
                                      },
                              ),

                            // Daily AI Mix Controls
                            NeonGroupCard(
                              title: l('每日 AI 推荐', 'Daily AI mix'),
                              children: [
                                NeonListRow(
                                  key: const ValueKey(
                                    'mobile-sense-daily-switch',
                                  ),
                                  icon: Icons.auto_awesome_rounded,
                                  title: l('开启每日 AI 推荐', 'Daily AI mix'),
                                  subtitle: !allowed
                                      ? (!c.store.historyEnabled
                                            ? l(
                                                '需先开启播放历史',
                                                'Enable listening history first',
                                              )
                                            : !c.learning
                                            ? l(
                                                '需先开启听歌学习',
                                                'Enable learning first',
                                              )
                                            : !c.hasModel
                                            ? l(
                                                '需先连接 AI 服务',
                                                'Connect AI first',
                                              )
                                            : l(
                                                '需先开启 AI 每日额度',
                                                'Enable AI budget first',
                                              ))
                                      : null,
                                  trailing: Switch(
                                    value: c.dailyEnabled,
                                    onChanged: !allowed && !c.dailyEnabled
                                        ? null
                                        : (v) async {
                                            if (!v) {
                                              await mobileSenseGuard(
                                                context,
                                                () => c.configureDaily(
                                                  false,
                                                  c.daily.count,
                                                ),
                                              );
                                              return;
                                            }
                                            await authorizeMobileDaily(
                                              context,
                                              c,
                                            );
                                          },
                                  ),
                                ),
                                if (hasMusicWorkspace &&
                                    c.dailyEnabled &&
                                    c.daily.platformDiscovery)
                                  NeonListRow(
                                    key: const ValueKey(
                                      'mobile-sense-daily-search',
                                    ),
                                    icon: Icons.travel_explore_rounded,
                                    title: l(
                                      '新歌不足时联网补选',
                                      'Find more songs online',
                                    ),
                                    subtitle: l(
                                      '仅发送歌名和歌手搜索平台',
                                      'Searches catalogs by title & artist only',
                                    ),
                                    trailing: Switch(
                                      value: c.daily.searchMissing,
                                      onChanged: c.busy
                                          ? null
                                          : (v) => mobileSenseGuard(
                                              context,
                                              () => c.setDailySearch(v),
                                            ),
                                    ),
                                    onTap: c.busy
                                        ? null
                                        : () => mobileSenseGuard(
                                            context,
                                            () => c.setDailySearch(
                                              !c.daily.searchMissing,
                                            ),
                                          ),
                                  ),
                                if (!c.hasModel)
                                  NeonListRow(
                                    icon: Icons.hub_outlined,
                                    title: l('去连接 AI 服务', 'Connect AI service'),
                                    showChevron: true,
                                    onTap: () {
                                      Navigator.of(context).pop();
                                      onAiSettings();
                                    },
                                  )
                                else if (!c.budget.enabled)
                                  NeonListRow(
                                    icon: Icons.data_usage_rounded,
                                    title: l('开启 AI 每日额度', 'Enable AI budget'),
                                    showChevron: true,
                                    onTap: onOpenPrivacy,
                                  ),
                              ],
                            ),

                            // Readiness Card
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: t.surface,
                                borderRadius: NeonRadius.card,
                                border: Border.all(
                                  color: t.hairline,
                                  width: 0.8,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 14,
                                children: [
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      Text(
                                        l('每日 AI 推荐准备度', 'Daily AI readiness'),
                                        style: NeonTypography.titleMedium(t),
                                      ),
                                      NeonStatusPill(
                                        label: readinessLabel,
                                        tone: hasProfile || g.fraction >= 1
                                            ? NeonStatusTone.success
                                            : NeonStatusTone.accent,
                                        showDot: true,
                                      ),
                                    ],
                                  ),
                                  if (!hasProfile)
                                    NeonProgressMeter(
                                      label: l(
                                        '收听与收藏',
                                        'Listening & favorites',
                                      ),
                                      valueLabel:
                                          '${(g.detailedFraction * 100).floor()}%',
                                      fraction: g.detailedFraction,
                                      tone: g.detailedFraction >= 1
                                          ? NeonStatusTone.success
                                          : NeonStatusTone.accent,
                                    ),
                                  if (g.platformArtistDays > 0 ||
                                      c.memory.platformLearning)
                                    NeonProgressMeter(
                                      label: l('平台点播', 'Platform picks'),
                                      valueLabel:
                                          '${g.platformArtistDays} / ${ListeningProgress.platformGoal}',
                                      fraction:
                                          g.platformArtistDays /
                                          ListeningProgress.platformGoal,
                                      tone:
                                          g.platformArtistDays >=
                                              ListeningProgress.platformGoal
                                          ? NeonStatusTone.success
                                          : NeonStatusTone.accent,
                                    ),
                                  MobileSenseDisclosureCard(
                                    title: l('查看 5 项详细指标', 'View 5 metrics'),
                                    icon: Icons.bar_chart_rounded,
                                    initiallyExpanded: false,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      spacing: 12,
                                      children: [
                                        Text(
                                          hasProfile
                                              ? l(
                                                  '已确认音乐画像，可直接使用每日 AI 推荐。',
                                                  'Your confirmed profile is ready for daily AI mixes.',
                                                )
                                              : l(
                                                  '近 90 天收听与收藏达 70 分，或平台点播达 100 位歌手·天即就绪。',
                                                  'Qualify over 90 days via Listening & favorites (70%) or Platform picks (100 artist-days).',
                                                ),
                                          style: NeonTypography.bodySmall(t),
                                        ),
                                        for (final (label, value, goal) in [
                                          (
                                            l('有效收听（小时）', 'Listening hours'),
                                            g.hours,
                                            5,
                                          ),
                                          (
                                            l('不同歌曲', 'Distinct tracks'),
                                            g.distinct,
                                            100,
                                          ),
                                          (
                                            l('不同搜索词', 'Saved searches'),
                                            g.searches,
                                            10,
                                          ),
                                          (
                                            l('收藏', 'Favorites'),
                                            g.favorites,
                                            20,
                                          ),
                                          (l('活跃天数', 'Active days'), g.days, 5),
                                        ])
                                          NeonProgressMeter(
                                            label: label,
                                            valueLabel:
                                                '${value is double ? value.toStringAsFixed(1) : value} / $goal',
                                            fraction: value / goal,
                                            tone: value >= goal
                                                ? NeonStatusTone.success
                                                : NeonStatusTone.accent,
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (c.hasModel && c.budget.enabled)
                                    NeonPillButton(
                                      label: hasProfile
                                          ? l('更新音乐画像', 'Update music profile')
                                          : l(
                                              '用收藏和歌单提前生成画像',
                                              'Build profile from favorites',
                                            ),
                                      icon: Icons.auto_awesome_outlined,
                                      tone: NeonButtonTone.tonal,
                                      expanded: true,
                                      onPressed: onBuildPortrait,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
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
}

// ---------------------------------------------------------------------------
// Learning & Privacy + AI Token Budget Subpage
// ---------------------------------------------------------------------------

/// Opens the mobile Learning, Privacy, AI Budget, and Data Management page.
Future<void> openMobileSensePrivacy(
  BuildContext context, {
  required SenseController controller,
  required VoidCallback onAiSettings,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => MobileSensePrivacyPage(
      controller: controller,
      onAiSettings: onAiSettings,
    ),
  ),
);

/// Full mobile page for XL Sense learning switches, platform search permission,
/// daily AI token budget management, and clearing signals/tags/exclusion rules.
class MobileSensePrivacyPage extends StatelessWidget {
  const MobileSensePrivacyPage({
    required this.controller,
    required this.onAiSettings,
    super.key,
  });

  final SenseController controller;
  final VoidCallback onAiSettings;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = context.neon;
    final metrics = context.neonMetrics;
    final pad = metrics.pagePadding;
    String l(String zh, String en) => tr(context, zh, en);

    return Scaffold(
      key: const ValueKey('mobile-sense-privacy-page'),
      backgroundColor: t.canvas,
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            c,
            c.store,
            c.plugins,
            c.memory,
            c.budget,
            c.tags,
            c.book,
            c.ai,
          ]),
          builder: (context, _) {
            final m = c.memory;
            final budget = c.budget;
            final book = c.book;
            final isCustom =
                budget.limit != 0 && !SenseBudget.limits.contains(budget.limit);
            final budgetFraction =
                budget.limit == SenseBudget.unlimited || budget.limit <= 0
                ? 0.0
                : (budget.used / budget.limit).clamp(0.0, 1.0);

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NeonPageHeader(
                  title: l('学习与隐私', 'Learning & privacy'),
                  onBack: () => Navigator.of(context).pop(),
                  backTooltip: l('返回', 'Back'),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      pad,
                      8,
                      pad,
                      metrics.padding.bottom + 24,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: metrics.maxContentWidth,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 16,
                          children: [
                            // Learning & Search Switches
                            NeonGroupCard(
                              title: l('学习与权限', 'Learning & permissions'),
                              children: [
                                NeonListRow(
                                  key: const ValueKey('mobile-sense-learning'),
                                  icon: Icons.psychology_outlined,
                                  title: l('从听歌习惯学习', 'Learn from listening'),
                                  subtitle: c.plugins.firstRecommender == null
                                      ? l(
                                          '需启用推荐插件',
                                          'Enable recommendation plugin',
                                        )
                                      : !c.store.historyEnabled
                                      ? l('播放历史已关闭', 'Listening history is off')
                                      : l(
                                          '本地保留 90 天，平台明细仅本次',
                                          '90d local · session only for streaming',
                                        ),
                                  trailing: Switch(
                                    value: m.enabled,
                                    onChanged: (v) => mobileSenseGuard(
                                      context,
                                      () => m.setEnabled(v),
                                    ),
                                  ),
                                  onTap: () => mobileSenseGuard(
                                    context,
                                    () => m.setEnabled(!m.enabled),
                                  ),
                                ),
                                if ((m.enabled && c.connected) ||
                                    m.platformLearning)
                                  NeonListRow(
                                    icon: Icons.cloud_sync_outlined,
                                    title: l(
                                      '记住平台听歌习惯',
                                      'Remember platform habits',
                                    ),
                                    subtitle: l(
                                      '跨账号保留 90 天汇总，关闭即删',
                                      '90d summaries · turn off to delete',
                                    ),
                                    trailing: Switch(
                                      value: m.platformLearning,
                                      onChanged: (v) => mobileSenseGuard(
                                        context,
                                        () => m.setPlatformLearning(v),
                                      ),
                                    ),
                                    onTap: () => mobileSenseGuard(
                                      context,
                                      () => m.setPlatformLearning(
                                        !m.platformLearning,
                                      ),
                                    ),
                                  ),
                                if (c.connected || m.alwaysAllowSearch)
                                  NeonListRow(
                                    key: const ValueKey(
                                      'mobile-sense-allow-search',
                                    ),
                                    icon: Icons.travel_explore_rounded,
                                    title: l(
                                      '始终允许联网找歌',
                                      'Always allow catalog searches',
                                    ),
                                    subtitle: l(
                                      '发送关键词至已连接平台',
                                      'Sends search terms to platforms',
                                    ),
                                    trailing: Switch(
                                      value: m.alwaysAllowSearch,
                                      onChanged: (v) => mobileSenseGuard(
                                        context,
                                        () => m.setAlwaysAllowSearch(v),
                                      ),
                                    ),
                                    onTap: () => mobileSenseGuard(
                                      context,
                                      () => m.setAlwaysAllowSearch(
                                        !m.alwaysAllowSearch,
                                      ),
                                    ),
                                  ),
                              ],
                            ),

                            // Daily AI Token Budget
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: t.surface,
                                borderRadius: NeonRadius.card,
                                border: Border.all(
                                  color: t.hairline,
                                  width: 0.8,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 12,
                                children: [
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        spacing: 8,
                                        children: [
                                          Icon(
                                            Icons.data_usage_rounded,
                                            size: 19,
                                            color: t.accentInk,
                                          ),
                                          Flexible(
                                            child: Text(
                                              l(
                                                'AI 解析每日额度',
                                                'Daily AI token budget',
                                              ),
                                              style: NeonTypography.titleMedium(
                                                t,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      NeonStatusPill(
                                        label: mobileSenseBudgetLabel(
                                          context,
                                          budget.limit,
                                        ),
                                        tone: !budget.enabled
                                            ? NeonStatusTone.neutral
                                            : NeonStatusTone.accent,
                                      ),
                                    ],
                                  ),
                                  if (budget.limit > 0)
                                    NeonProgressMeter(
                                      label: l('今日已用', 'Used today'),
                                      valueLabel:
                                          '${budget.estimated ? "≈ " : ""}${mobileSenseNumber(budget.used)} / ${mobileSenseNumber(budget.limit)}',
                                      fraction: budgetFraction,
                                      tone: budgetFraction > 0.9
                                          ? NeonStatusTone.warning
                                          : NeonStatusTone.accent,
                                      caption: l(
                                        '今日 ${budget.calls} 次调用 · 仅统计 XL Sense 请求',
                                        '${budget.calls} calls today · XL Sense requests only',
                                      ),
                                    )
                                  else
                                    Text(
                                      '${mobileSenseBudgetUsage(context, budget)} · ${l("仅统计 XL Sense", "XL Sense only")}',
                                      style: NeonTypography.bodySmall(t),
                                    ),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      NeonChip(
                                        label: l('关闭', 'Off'),
                                        selected: budget.limit == 0,
                                        onTap: () => selectMobileBudget(
                                          context,
                                          budget,
                                          0,
                                        ),
                                      ),
                                      for (final option in mobileBudgetOptions)
                                        NeonChip(
                                          label:
                                              option == mobileCustomBudget &&
                                                  isCustom
                                              ? '${l("自定义", "Custom")} (${mobileSenseNumber(budget.limit)})'
                                              : mobileSenseBudgetLabel(
                                                  context,
                                                  option,
                                                ),
                                          selected: option == mobileCustomBudget
                                              ? isCustom
                                              : budget.limit == option,
                                          onTap: () => selectMobileBudget(
                                            context,
                                            budget,
                                            option,
                                          ),
                                        ),
                                    ],
                                  ),
                                  if (budget.limit == SenseBudget.unlimited)
                                    Text(
                                      l(
                                        '不限额度时仍会统计今日用量，AI 服务商自身的计费和限额仍然适用。',
                                        'Usage is still tracked. Provider charges and rate limits apply.',
                                      ),
                                      style: NeonTypography.bodySmall(t)
                                          .copyWith(color: t.subtle),
                                    ),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      if (c.ai != null)
                                        NeonPillButton(
                                          label: l(
                                            'AI 请求明细',
                                            'Request history',
                                          ),
                                          icon: Icons.receipt_long_outlined,
                                          tone: NeonButtonTone.secondary,
                                          compact: true,
                                          onPressed: () =>
                                              showMobileAiUsageSheet(
                                                context,
                                                c.ai!,
                                              ),
                                        ),
                                      NeonPillButton(
                                        label: c.hasModel
                                            ? l('管理 AI 服务', 'AI services')
                                            : l('连接 AI 服务', 'Connect AI'),
                                        icon: Icons.hub_outlined,
                                        tone: c.hasModel
                                            ? NeonButtonTone.secondary
                                            : NeonButtonTone.tonal,
                                        compact: true,
                                        onPressed: () {
                                          Navigator.of(context).pop();
                                          onAiSettings();
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),

                            // Data Management & Exclusion Rules
                            if (m.count > 0 ||
                                m.hasPlatformSummaries ||
                                c.tags.count > 0 ||
                                book.rules.isNotEmpty)
                              NeonGroupCard(
                                title: l(
                                  '管理记录、标签与排除条件',
                                  'Manage signals, tags & exclusions',
                                ),
                                children: [
                                  NeonListRow(
                                    icon: Icons.history_toggle_off_rounded,
                                    title: l(
                                      '听歌行为 · ${m.count} 条',
                                      'Listening signals · ${m.count}',
                                    ),
                                    subtitle: m.hasPlatformSummaries
                                        ? l(
                                            '含平台汇总',
                                            'Includes streaming summaries',
                                          )
                                        : null,
                                    trailing:
                                        m.count > 0 || m.hasPlatformSummaries
                                        ? NeonPillButton(
                                            label: l('清空', 'Clear'),
                                            tone: NeonButtonTone.danger,
                                            compact: true,
                                            onPressed: () async {
                                              final ok =
                                                  await showNeonConfirmSheet(
                                                    context,
                                                    title: l(
                                                      '清空听歌行为？',
                                                      'Clear signals?',
                                                    ),
                                                    message: l(
                                                      '删除自动偏好和每日摘要，保留锁定偏好、播放历史、标签和歌单。',
                                                      'Removes learned preferences and daily logs. Locked items, history, tags, and mixes stay.',
                                                    ),
                                                    confirmLabel: l(
                                                      '清空',
                                                      'Clear',
                                                    ),
                                                    cancelLabel: l(
                                                      '取消',
                                                      'Cancel',
                                                    ),
                                                    destructive: true,
                                                    icon: Icons
                                                        .delete_outline_rounded,
                                                  );
                                              if (ok && context.mounted) {
                                                await mobileSenseGuard(
                                                  context,
                                                  m.clear,
                                                );
                                              }
                                            },
                                          )
                                        : null,
                                  ),
                                  NeonListRow(
                                    icon: Icons.sell_outlined,
                                    title: l(
                                      '本地歌曲标签 · ${c.tags.count} 首',
                                      'Tagged tracks · ${c.tags.count}',
                                    ),
                                    trailing: c.tags.count > 0
                                        ? NeonPillButton(
                                            label: l('清空', 'Clear'),
                                            tone: NeonButtonTone.danger,
                                            compact: true,
                                            onPressed: () async {
                                              final ok =
                                                  await showNeonConfirmSheet(
                                                    context,
                                                    title: l(
                                                      '清空标签？',
                                                      'Clear tags?',
                                                    ),
                                                    message: l(
                                                      '移除分类结果和手动标注，已保存的歌单不受影响。',
                                                      'Removes imported and custom tags. Saved mixes stay intact.',
                                                    ),
                                                    confirmLabel: l(
                                                      '清空',
                                                      'Clear',
                                                    ),
                                                    cancelLabel: l(
                                                      '取消',
                                                      'Cancel',
                                                    ),
                                                    destructive: true,
                                                    icon: Icons
                                                        .delete_outline_rounded,
                                                  );
                                              if (ok && context.mounted) {
                                                await mobileSenseGuard(
                                                  context,
                                                  c.tags.clear,
                                                );
                                              }
                                            },
                                          )
                                        : null,
                                  ),
                                  for (final rule in book.rules)
                                    NeonListRow(
                                      icon: Icons.block_rounded,
                                      title: describeIntent(
                                        rule,
                                        english: c.english,
                                      ),
                                      subtitle: rule.scene.isEmpty
                                          ? l('全部场景生效', 'All scenes')
                                          : l(
                                              '仅在「${rule.scene}」生效',
                                              '${rule.scene} only',
                                            ),
                                      trailing: NeonIconPill(
                                        icon: Icons.close_rounded,
                                        size: 38,
                                        iconSize: 18,
                                        color: t.muted,
                                        tooltip: l('移除规则', 'Forget rule'),
                                        onPressed: () => mobileSenseGuard(
                                          context,
                                          () => book.forgetRule(rule),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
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
}
