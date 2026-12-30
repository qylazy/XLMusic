import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../account_ui.dart' show AccountPlatformIcon, localizedPlatformName;
import '../ai/ai_connections.dart' show AiConnections, AiException;
import '../app_language.dart';
import '../cloud_collection_art.dart';
import '../desktop_platform.dart';
import '../design.dart' show clockText;
import '../diagnostic_log.dart';
import '../sense/budget.dart';
import '../sense/controller.dart';
import '../sense/journal.dart' show TasteSupport;
import '../sense/portrait_axes.dart' show portraitAxes;
import '../sense/recommend.dart' show SenseFallbackReason, SenseFilter;
import '../track_art.dart';
import '../unified_music.dart';
import 'neon.dart';

/// Mobile-aware async guard that logs diagnostics and shows a floating Neon
/// toast safely positioned above [NeonDockInset].
Future<void> mobileSenseGuard(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error, stack) {
    diagnosticLog.record(
      DiagnosticEvent.actionFailed,
      error: error,
      stack: stack,
    );
    if (!context.mounted) return;
    final text = error is AiException
        ? tr(context, error.message, error.english)
        : error.toString();
    showNeonToast(context, text, tone: NeonNoticeTone.danger);
  }
}

/// Formats integers with thousands separators for token metrics.
String mobileSenseNumber(int n) => n.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m[1]},',
);

/// Extracts album text for either a local or cloud row.
String mobileSenseAlbumOf(MusicRow row) => switch (row) {
  LocalMusicRow(:final track) => track.album,
  CloudMusicRow(:final item) => item.album,
};

/// Extracts track duration in milliseconds for either a local or cloud row.
int mobileSenseDurationMsOf(MusicRow row) => switch (row) {
  LocalMusicRow(:final track) => track.durationMs,
  CloudMusicRow(:final item) => item.durationMs,
};

/// Tabular formatted duration text (`m:ss`), or null when unknown.
String? mobileSenseDurationText(MusicRow row) {
  final ms = mobileSenseDurationMsOf(row);
  if (ms <= 0) return null;
  return clockText(Duration(milliseconds: ms));
}

/// Builds authentic local or cloud artwork widget with platform badge.
Widget mobileSenseTrackArtwork(MusicRow row, {double size = 48}) =>
    switch (row) {
      LocalMusicRow(:final track) => TrackArt(
        track: track,
        size: size,
        showBadge: false,
      ),
      CloudMusicRow(:final source, :final item) => CloudPlaylistArt(
        seed: row.key.hashCode,
        platform: source.platform,
        coverUrl: item.coverUrl,
        isWeb: source.web,
        size: size,
        showBadge: false,
      ),
    };

/// Optional platform badge rendered beside cloud track titles.
Widget? mobileSensePlatformBadge(MusicRow row, {double size = 15}) =>
    switch (row) {
      CloudMusicRow(:final source) => AccountPlatformIcon(
        platform: source.platform,
        size: size,
      ),
      _ => null,
    };

/// Localized header title for each category in `senseLabelGroups`.
String mobileSenseGroupLabel(BuildContext context, String groupKey) =>
    switch (groupKey) {
      'genre' => tr(context, '曲风', 'Genre'),
      'language' => tr(context, '语种', 'Language'),
      'mood' => tr(context, '情绪', 'Mood'),
      'scene' => tr(context, '场景', 'Scene'),
      'melody' => tr(context, '旋律特点', 'Melody'),
      'voice' => tr(context, '人声质感', 'Vocals'),
      'arrangement' => tr(context, '编曲配器', 'Arrangement'),
      'theme' => tr(context, '歌词主题', 'Themes'),
      'decade' => tr(context, '年代', 'Era'),
      _ => groupKey,
    };

/// Localized label for a portrait taste axis key.
String mobileSenseAxisLabel(BuildContext context, String key) {
  final names = portraitAxes[key];
  if (names == null) return key;
  return tr(context, names.$1, names.$2);
}

/// Sentinel used by budget pickers to denote a custom limit.
const int mobileCustomBudget = -1;

/// Standard budget presets matching desktop XL Sense.
const List<int> mobileBudgetOptions = [
  ...SenseBudget.limits,
  mobileCustomBudget,
];

/// Localized label for a token budget limit option.
String mobileSenseBudgetLabel(BuildContext context, int limit) =>
    switch (limit) {
      0 => tr(context, '关闭', 'Off'),
      SenseBudget.unlimited => tr(context, '不限制', 'Unlimited'),
      mobileCustomBudget => tr(context, '自定义', 'Custom'),
      1000000 ||
      5000000 ||
      10000000 => tr(context, '${limit ~/ 10000} 万', '${limit ~/ 1000000}M'),
      _ => mobileSenseNumber(limit),
    };

/// Localized summary of today's XL Sense token usage.
String mobileSenseBudgetUsage(BuildContext context, SenseBudget budget) => tr(
  context,
  '今日 ${budget.calls} 次 · ${budget.estimated ? '约 ' : ''}${mobileSenseNumber(budget.used)} tokens',
  'Today · ${budget.calls} ${budget.calls == 1 ? 'call' : 'calls'} · ${budget.estimated ? '~' : ''}${mobileSenseNumber(budget.used)} tokens',
);

/// Explains how personal signals shaped a preview run.
String mobileSenseImpact(
  BuildContext context,
  SenseController c,
  SenseRun run,
) {
  String t(String zh, String en) => tr(context, zh, en);
  if (c.showingDaily && run.model == null) return '';
  final boosted = c.results.where((r) => run.influenced.contains(r.id)).length;
  final personal = c.results
      .where((r) => run.byListening.contains(r.id))
      .length;
  final saved = c.results.where((r) => run.favorites.contains(r.id)).length;
  final excluded = run.stats.filtered[SenseFilter.rule] ?? 0;
  final repeats = run.stats.filtered[SenseFilter.duplicate] ?? 0;
  return [
    if (boosted > 0)
      t('$boosted 首匹配你的音乐偏好', '$boosted matched your preferences'),
    if (boosted == 0 && personal > 0)
      t(
        '$personal 首参考了你的收听和收藏记录',
        '$personal informed by listening and favorites',
      ),
    if (saved > 0) t('$saved 首来自收藏', '$saved favorites'),
    if (excluded > 0) t('按要求排除 $excluded 首', '$excluded excluded by rules'),
    if (repeats > 0) t('合并 $repeats 个重复版本', '$repeats duplicates omitted'),
  ].join(' · ');
}

/// Explains model/on-device origin and token usage for a completed preview run.
String mobileSenseUsageSummary(
  BuildContext context,
  SenseController c,
  SenseRun run,
) {
  String t(String zh, String en) => tr(context, zh, en);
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
    return '${run.model ?? "AI"} · ${t("本次 AI 用量", "AI usage")} ${run.estimated ? "≈" : ""}${mobileSenseNumber(run.tokens)} tokens';
  }
  final source = run.fallback || (run.model == null && !c.showingDaily)
      ? t('本地推荐', 'On device')
      : run.model ?? t('今日推荐缓存', 'Cached daily mix');
  final memory = run.personalizedDaily
      ? t('已结合音乐记忆 · ', 'Music memory · ')
      : '';
  return '$memory$source · ${t('本次', 'This mix')} ${run.estimated ? '≈' : ''}${mobileSenseNumber(run.tokens)} tokens';
}

/// Localized listening trend copy.
String mobileSenseTrendText(BuildContext context, ListeningTrend a) => tr(
  context,
  '近 7 天，你听了 ${a.artist} 的 ${a.tracks} 首歌，共 ${a.plays} 次。',
  'You listened to ${a.tracks} tracks by ${a.artist} ${a.plays} times in the last 7 days.',
);

/// Localized recent change copy.
String mobileSenseChangeText(
  BuildContext context,
  String artist,
  String reason,
) => switch (reason) {
  'favorite' => tr(context, '你收藏了 $artist 的歌', 'You saved music by $artist'),
  'unfavorite' => tr(
    context,
    '你取消收藏了 $artist 的歌',
    'You removed music by $artist from favorites',
  ),
  _ => tr(
    context,
    '你把 $artist 的歌加入了歌单',
    'You added music by $artist to a playlist',
  ),
};

/// Localized basis for learned long-term taste evidence.
String mobileSenseTasteBasis(BuildContext context, TasteSupport support) {
  String t(String zh, String en) => tr(context, zh, en);
  final actions = [
    if (support.picks) t('点播', 'Direct picks'),
    if (support.favorites) t('收藏', 'Favorites'),
    if (support.playlists) t('加入歌单', 'Playlist adds'),
  ].join(t('、', ', '));
  final days = support.days;
  return t(
    '近 90 天 · $actions记录（$days 天）',
    '$actions on $days ${days == 1 ? "day" : "days"} in the last 90 days',
  );
}

/// Localized duration scope text for interactive learning answers.
String mobileSenseScopeText(BuildContext ctx, LearningScope s) => switch (s) {
  LearningScope.session => tr(ctx, '仅本次', 'Session'),
  LearningScope.week => tr(ctx, '7 天', '7 days'),
  LearningScope.permanent => tr(ctx, '长期', 'Long term'),
};

/// Explains the exact target and scope of one interactive learning button.
String mobileSenseChoiceDetail(
  BuildContext context,
  LearningPrompt prompt,
  LearningChoice choice,
) {
  if (prompt.topic == LearningTopic.compare) return '';
  String t(String zh, String en) => tr(context, zh, en);
  final scope = mobileSenseScopeText(context, choice.scope ?? prompt.scope);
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

/// Explains the active or overridden effect of a saved learning answer.
String mobileSenseLearningEffect(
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

/// Splits legacy `question → answer` combined strings for display.
({String question, String answer}) mobileSenseAnswerParts(String text) {
  final split = text.lastIndexOf(' → ');
  return split < 0
      ? (question: '', answer: text)
      : (question: text.substring(0, split), answer: text.substring(split + 3));
}

/// Honest explanation text for fallback or daily mix reasons.
String? mobileSenseReasonExplanation(BuildContext context, SenseResult item) {
  String t(String zh, String en) => tr(context, zh, en);
  String platformName() => switch (item.row) {
    CloudMusicRow(:final source) => localizedPlatformName(
      context,
      source.platform,
    ),
    _ => t('音乐平台', 'your music service'),
  };
  return switch (SenseFallbackReason.read(item.reason)) {
    SenseFallbackReason.aiFeed => t(
      '这首歌也在${platformName()}的每日推荐里。AI 从候选中选中了它，没有注明具体参考了哪首歌。',
      'This song was also in the daily mix on ${platformName()}. The AI selected it without citing a specific song.',
    ),
    SenseFallbackReason.fillFeed => t(
      '这首歌也在${platformName()}的每日推荐里。AI 没有选它，XL Sense 按本机排序补进了歌单。',
      'This song was also in the daily mix on ${platformName()}. XL Sense added it using the on-device ranking, outside the AI selection.',
    ),
    SenseFallbackReason.ai => t(
      'AI 从候选歌里选了这首，没有注明具体参考了哪首歌。',
      'The AI picked this track without citing a specific song.',
    ),
    SenseFallbackReason.fill => t(
      '这首歌不在 AI 返回的名单里，XL Sense 按本机排序选它补进歌单。',
      'This track was outside the AI selection. XL Sense added it using the on-device ranking.',
    ),
    SenseFallbackReason.variety => t(
      '这首歌没有可展示的收藏、收听记录或偏好依据。',
      'There is no specific favorite, play or preference to show for this pick.',
    ),
    null => null,
  };
}

// ---------------------------------------------------------------------------
// Consent & Authorization Sheets (matching desktop product permissions)
// ---------------------------------------------------------------------------

/// Confirms searching connected catalogs with the exact keywords & platforms.
Future<bool> confirmMobileCatalogSearch(
  BuildContext context,
  List<String> terms,
  List<String> platforms,
) {
  String t(String zh, String en) => tr(context, zh, en);
  final tokens = context.neon;
  return showNeonConfirmSheet(
    context,
    title: t('在平台曲库找歌', 'Search music catalogs'),
    icon: Icons.travel_explore_rounded,
    message: t(
      '将以下关键词发给 ${platforms.join('、')}。跳过后只用已载入的歌曲。',
      'Send these keywords to ${platforms.join(', ')}. Skip to use loaded tracks only.',
    ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final term in terms)
              NeonStatusPill(label: term, tone: NeonStatusTone.accent),
          ],
        ),
        Text(
          t(
            '允许后，选中「联网找歌」时会直接搜索已连接的平台。可在「音乐记忆 → 学习与隐私」中关闭。',
            'When Search catalogs is selected, XL Sense will search connected platforms without asking again. Change this in Music memory → Learning & privacy.',
          ),
          style: NeonTypography.bodySmall(tokens),
        ),
      ],
    ),
    confirmLabel: t('始终允许搜索', 'Always allow'),
    cancelLabel: t('跳过', 'Skip'),
  );
}

/// Confirms per-visit AI music-memory selection or personalized request mode.
Future<bool> confirmMobileMixConsent(
  BuildContext context,
  SenseTarget target, {
  required bool editor,
}) {
  String t(String zh, String en) => tr(context, zh, en);
  final model = target.model.trim();
  final provider = tr(
    context,
    target.provider.label,
    target.provider.englishLabel,
  );
  final service = model.isEmpty
      ? provider
      : t('$provider（$model）', '$provider ($model)');
  return showNeonConfirmSheet(
    context,
    title: editor
        ? t('根据你的要求和音乐记忆推荐', 'Personalize song requests')
        : t('用音乐记忆选歌', 'Pick songs with music memory'),
    icon: Icons.auto_awesome_rounded,
    message: t(
      editor
          ? '本次打开 XL Sense 期间，$service 会根据你的要求和音乐记忆选歌，并说明理由。\n\n'
                '发送内容包括你的要求、相似推荐的当前歌名和歌手、画像、偏好及互动回答、曲库标签汇总、收藏与近 7 天收听示例，以及候选歌名和歌手。联网找歌只用歌名和歌手。\n\n'
                '不限额度时会发送全部符合条件的收藏、近 7 天收听及本地选歌候选，曲库较大时会分批提炼。每次请求都会消耗 token。'
          : '本次打开 XL Sense 期间，快捷选歌和换一批会把音乐画像、偏好及互动回答、曲库标签汇总、候选歌名和歌手、收藏与收听概况及参考歌曲发给 $service，消耗 token。可在选歌选项中关闭。',
      editor
          ? 'For this visit, share your request, current track for similarity, profile, preferences and learning answers, library tag summary, sample favorites, recent listening and candidate credits with $service.\n\nUnlimited mode includes all eligible favorites, recent plays and local candidates, in batches if needed. Each call uses tokens. Catalogs receive only artist and title.'
          : 'For this visit, quick picks and new mixes share your music profile, preferences and learning answers, library tag summary, candidate titles and artists, favorite and listening summaries, and reference songs with $service. This uses tokens. Turn it off in Mix options.',
    ),
    confirmLabel: t('允许并选歌', 'Allow and pick'),
    cancelLabel: t('取消', 'Cancel'),
  );
}

/// Confirms enabling or upgrading Daily AI Mixes with full disclosure.
Future<bool> confirmMobileDailyConsent(
  BuildContext context,
  AiConnections ai, {
  required bool upgrade,
}) {
  String t(String zh, String en) => tr(context, zh, en);
  final provider = tr(context, ai.selected.label, ai.selected.englishLabel);
  final model = senseTarget(ai).model;
  final full = hasMusicWorkspace;
  return showNeonConfirmSheet(
    context,
    title: upgrade
        ? t('每日 AI 推荐现在会结合音乐记忆', 'Daily mixes now use music memory')
        : t('开启每日 AI 推荐？', 'Enable daily AI mixes?'),
    icon: Icons.insights_rounded,
    message: t(
      full
          ? '资料足够或确认画像后，每天首次打开时结合本机曲库、平台收藏和每日推荐，避开收藏和听过的作品。新歌不足时，只用 AI 建议的歌名和歌手在已连接平台搜索，可在每日推荐里关闭。\n\n'
                '$provider ($model) 会收到画像、偏好、互动回答、标签汇总、候选歌名与歌手、收藏和近 7 天收听概况。不限额度时会分批提炼符合条件的作品。每周最多自动更新一次画像，设置限额时为手动使用预留 2,400 tokens。'
          : '学习达标或确认画像后，每天首次打开 XL Sense 时会向 $provider ($model) 发送临时编号、音乐标签和汇总统计，自动生成推荐并最多每周更新一次画像。设置限额时会保留 2,400 tokens 供主动使用。',
      full
          ? 'Once ready, read favorites and daily feeds to avoid saved and previously heard tracks. When short of new music, search connected services using only suggested titles and artists. You can turn this off in Daily Mix.\n\n'
                'Share your profile, preferences, answers, tag summary, candidate credits, favorites and 7-day listening summary with $provider ($model). Unlimited mode processes eligible tracks in batches. Profiles update at most weekly. Daily caps reserve 2,400 tokens for manual use.'
          : 'After readiness or profile confirmation, send anonymous IDs, music tags and aggregates to $provider ($model) for daily mixes and weekly profile updates. With a daily cap, reserves 2,400 tokens for manual requests.',
    ),
    confirmLabel: t('允许自动生成', 'Allow automatic generation'),
    cancelLabel: upgrade ? t('使用本机选歌', 'Choose on device') : t('取消', 'Cancel'),
  );
}

/// Prepares the selected AI target, prompts for consent, and saves daily settings.
Future<void> authorizeMobileDaily(
  BuildContext context,
  SenseController c, {
  bool upgrade = false,
}) async {
  final ai = c.ai;
  if (ai == null || !c.hasModel) return;
  try {
    await c.prepareDailyTarget();
  } on AiException catch (error) {
    if (context.mounted) {
      showNeonToast(
        context,
        tr(context, error.message, error.english),
        tone: NeonNoticeTone.danger,
      );
    }
    return;
  }
  if (!context.mounted) return;
  final target = senseTarget(ai);
  final accepted = await confirmMobileDailyConsent(
    context,
    ai,
    upgrade: upgrade,
  );
  if (!context.mounted || !c.hasModel || target != senseTarget(ai)) return;
  if (upgrade && !c.needsDailyConsent) return;
  if (!accepted && !upgrade) return;
  await mobileSenseGuard(
    context,
    () => c.configureDaily(
      accepted,
      c.daily.count,
      searchMissing: accepted && hasMusicWorkspace,
    ),
  );
}

/// Checks if online supplement can be offered on the current daily mix.
bool mobileOnlineSupplementAvailable(SenseController c) =>
    c.canDaily &&
    c.daily.personalized &&
    c.daily.platformDiscovery &&
    !c.daily.searchMissing &&
    c.canSearchPlatforms;

/// Confirms enabling daily online supplement and immediately refreshes the mix.
Future<void> confirmMobileOnlineSupplement(
  BuildContext context,
  SenseController c,
) async {
  if (!mobileOnlineSupplementAvailable(c) || c.busy) return;
  final target = senseTarget(c.ai!);
  final revision = c.sourceRevision;
  final ok = await showNeonConfirmSheet(
    context,
    title: tr(context, '让每日推荐联网补选？', 'Find more songs online?'),
    icon: Icons.travel_explore_rounded,
    message: tr(
      context,
      '这次会重新生成歌单并消耗 AI 额度。以后新歌不足时，用 AI 建议的歌名和歌手在已连接平台搜索。不会把听歌记录发给搜索平台。可在「每日推荐」中关闭。',
      'Refresh this mix using your AI budget. When future mixes need more music, search connected services by suggested title and artist only. Your listening history stays out of searches. Turn off in Daily Mix.',
    ),
    confirmLabel: tr(context, '开启并刷新', 'Enable and refresh'),
    cancelLabel: tr(context, '取消', 'Cancel'),
  );
  if (!ok ||
      !context.mounted ||
      !mobileOnlineSupplementAvailable(c) ||
      c.busy ||
      revision != c.sourceRevision ||
      target != senseTarget(c.ai!)) {
    return;
  }
  await c.setDailySearch(true);
  if (context.mounted &&
      c.canDaily &&
      revision == c.sourceRevision &&
      c.daily.searchMissing &&
      target == senseTarget(c.ai!)) {
    await c.refreshDailyMix();
  }
}

/// Confirms sending a single learning answer to AI for a follow-up question.
Future<void> confirmMobileAiFollowUp(
  BuildContext context,
  SenseController c,
  LearningAnswer a,
) async {
  String t(String zh, String en) => tr(context, zh, en);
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
    title: t('让 AI 继续问', 'Ask a follow-up'),
    icon: Icons.auto_awesome_rounded,
    message:
        '${t('仅把这条问答发送给 $provider（${target.model}），生成一个追问。', 'Share this answer with $provider (${target.model}) for a follow-up.')}\n\n${a.text}',
    confirmLabel: t('继续', 'Continue'),
    cancelLabel: t('取消', 'Cancel'),
  );
  if (!accepted || !context.mounted) return;
  try {
    final status = await c.askFollowUp(target, a);
    if (status != null && context.mounted) {
      showNeonToast(context, status);
    }
  } on AiException catch (e) {
    if (context.mounted) {
      showNeonToast(
        context,
        t(e.message, e.english),
        tone: NeonNoticeTone.danger,
      );
    }
  } on FormatException {
    if (context.mounted) {
      showNeonToast(
        context,
        t('AI 没有返回有效的问题，回答已保留', 'Invalid follow-up. Your answer is saved.'),
        tone: NeonNoticeTone.warning,
      );
    }
  }
}

/// Bottom sheet for writing a free-form answer or editing an existing answer.
Future<void> showMobileWriteLearningSheet(
  BuildContext context,
  SenseController c,
  LearningPrompt q, {
  LearningAnswer? replace,
}) async {
  String t(String zh, String en) => tr(context, zh, en);
  final initial = mobileSenseAnswerParts(replace?.text ?? '');
  final controller = TextEditingController(text: initial.answer);
  var scope = replace?.scope ?? q.scope;

  bool unchanged() =>
      replace != null && controller.text.trim() == initial.answer;

  bool canSave() {
    final trimmed = controller.text.trim();
    return unchanged() || (trimmed.isNotEmpty && trimmed.length <= 400);
  }

  final askAi = await showNeonSheet<bool>(
    context,
    waitForDismissal: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final tokens = ctx.neon;
        final pad = ctx.neonMetrics.pagePadding;
        final trimmed = controller.text.trim();
        final previewText = trimmed.isEmpty
            ? t(
                '比如「多听爵士」或「少听摇滚」。请勿填写隐私信息。',
                'Try “prefer jazz” or “less rock”. Avoid private details.',
              )
            : () {
                final order = unchanged()
                    ? replace!
                    : c.previewAnswer(trimmed, scope);
                return '${mobileSenseLearningEffect(ctx, c, order)} · ${mobileSenseScopeText(ctx, scope)}';
              }();

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: replace == null ? q.text : t('纠正记忆', 'Edit memory'),
              subtitle: initial.question.isNotEmpty ? initial.question : null,
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, 14, pad, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    TextField(
                      key: const ValueKey('mobile-sense-write-learning'),
                      controller: controller,
                      autofocus: true,
                      maxLength: 400,
                      minLines: 2,
                      maxLines: 5,
                      onChanged: (_) => setSheetState(() {}),
                      decoration: InputDecoration(
                        hintText: t(
                          '比如，最近喜欢轻快的歌',
                          'For example, I like upbeat songs lately',
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Text(
                          t('生效期限', 'Duration'),
                          style: NeonTypography.labelSmall(tokens),
                        ),
                        NeonSegmentedControl<LearningScope>(
                          selected: scope,
                          onChanged: (v) => setSheetState(() => scope = v),
                          segments: [
                            for (final s in LearningScope.values)
                              NeonSegment(
                                value: s,
                                label: mobileSenseScopeText(ctx, s),
                              ),
                          ],
                        ),
                      ],
                    ),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: tokens.surfaceMuted,
                          borderRadius: NeonRadius.control,
                          border: Border.all(
                            color: tokens.hairline,
                            width: 0.75,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [
                            Icon(
                              Icons.auto_awesome_outlined,
                              size: 16,
                              color: tokens.accentInk,
                            ),
                            Expanded(
                              child: Text(
                                previewText,
                                style: NeonTypography.bodySmall(tokens),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Row(
                      spacing: 10,
                      children: [
                        Expanded(
                          child: NeonPillButton(
                            label: t('取消', 'Cancel'),
                            tone: NeonButtonTone.secondary,
                            expanded: true,
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ),
                        Expanded(
                          child: NeonPillButton(
                            label: t('保存', 'Save'),
                            expanded: true,
                            onPressed: !canSave()
                                ? null
                                : () => Navigator.of(ctx).pop(false),
                          ),
                        ),
                      ],
                    ),
                    if (c.hasModel && c.budget.enabled)
                      NeonPillButton(
                        label: t('保存并让 AI 追问', 'Save & ask AI'),
                        icon: Icons.auto_awesome_rounded,
                        tone: NeonButtonTone.tonal,
                        expanded: true,
                        onPressed: !canSave()
                            ? null
                            : () => Navigator.of(ctx).pop(true),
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
  final savedText = controller.text.trim();
  controller.dispose();
  if (askAi == null || !context.mounted || !c.learning) return;
  if (replace != null) {
    if (!c.interactions.current.contains(replace)) return;
    await c.reviseAnswer(
      replace,
      savedText == initial.answer ? replace.text : savedText,
      scope,
    );
  } else {
    if (c.pendingQuestion != q) return;
    await c.answerLearning(q, -1, written: savedText, scope: scope);
  }
  if (askAi && context.mounted && c.interactions.current.isNotEmpty) {
    await confirmMobileAiFollowUp(context, c, c.interactions.current.first);
  }
}

// ---------------------------------------------------------------------------
// Shared Neon Mobile Sense Components
// ---------------------------------------------------------------------------

/// Mobile Neon disclosure card with smooth chevron rotation & reduced motion.
class MobileSenseDisclosureCard extends StatefulWidget {
  const MobileSenseDisclosureCard({
    required this.title,
    required this.child,
    super.key,
    this.subtitle,
    this.icon,
    this.initiallyExpanded = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool initiallyExpanded;
  final Widget child;

  @override
  State<MobileSenseDisclosureCard> createState() =>
      _MobileSenseDisclosureCardState();
}

class _MobileSenseDisclosureCardState extends State<MobileSenseDisclosureCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    return Container(
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(color: t.hairline, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          NeonPress(
            onTap: () => setState(() => _expanded = !_expanded),
            pressedScale: 0.992,
            haptic: NeonHapticKind.selection,
            semanticsLabel: widget.title,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                spacing: 10,
                children: [
                  if (widget.icon != null)
                    Icon(widget.icon, size: 18, color: t.muted),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: NeonTypography.bodyLarge(t)
                              .copyWith(fontSize: 14),
                        ),
                        if (widget.subtitle != null &&
                            widget.subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.subtitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: NeonTypography.bodySmall(t),
                          ),
                        ],
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: NeonMotion.resolve(context, NeonMotion.quick),
                    curve: NeonMotion.easeOut,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: t.subtle,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(height: 0.8, thickness: 0.8, color: t.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: reduced
                  ? widget.child
                  : TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: NeonMotion.quick,
                      curve: NeonMotion.easeOut,
                      builder: (context, opacity, content) =>
                          Opacity(opacity: opacity, child: content),
                      child: widget.child,
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Relative update timestamp widget styled for Neon mobile layouts.
class MobilePortraitUpdateBadge extends StatefulWidget {
  const MobilePortraitUpdateBadge(this.date, {super.key});
  final DateTime? date;

  @override
  State<MobilePortraitUpdateBadge> createState() =>
      _MobilePortraitUpdateBadgeState();
}

class _MobilePortraitUpdateBadgeState extends State<MobilePortraitUpdateBadge> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _timer?.cancel();
    final t = context.neon;
    final date = widget.date;
    if (date == null) {
      return Text(
        tr(context, '上次更新时间未知', 'Update time unavailable'),
        style: NeonTypography.bodySmall(t).copyWith(color: t.subtle),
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
    final m = age.inMinutes;
    final h = age.inHours;
    final label = age.isNegative || h >= 24
        ? tr(context, '更新于 $full', 'Updated $full')
        : m == 0
        ? tr(context, '刚刚更新', 'Updated just now')
        : h == 0
        ? tr(context, '$m 分钟前更新', 'Updated $m minute${m == 1 ? "" : "s"} ago')
        : tr(context, '$h 小时前更新', 'Updated $h hour${h == 1 ? "" : "s"} ago');
    return Text(
      label,
      style: NeonTypography.tabularCaption(t).copyWith(color: t.subtle),
    );
  }
}

/// Active dynamic radio (Auto-fill) and Undo-append status banner.
class MobileSenseQueueBar extends StatelessWidget {
  const MobileSenseQueueBar({required this.controller, super.key});

  final SenseController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final tokens = context.neon;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (!c.radio && !c.canUndo) return const SizedBox.shrink();
        final headline =
            c.radioHint ??
            (c.radio
                ? tr(context, '智能续播中', 'Auto-fill active')
                : tr(context, '已追加队列', 'Appended to queue'));
        return Container(
          key: const ValueKey('mobile-sense-queue-bar'),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            borderRadius: NeonRadius.control,
            border: Border.all(color: tokens.activeBorder, width: 0.8),
          ),
          child: Row(
            spacing: 10,
            children: [
              Icon(
                c.radio
                    ? Icons.all_inclusive_rounded
                    : Icons.playlist_add_check_rounded,
                size: 18,
                color: tokens.accentInk,
              ),
              Expanded(
                child: Text(
                  headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NeonTypography.labelLarge(tokens)
                      .copyWith(color: tokens.accentInk),
                ),
              ),
              if (c.canUndo)
                NeonPillButton(
                  label: tr(context, '撤销', 'Undo'),
                  tone: NeonButtonTone.secondary,
                  compact: true,
                  onPressed: () => mobileSenseGuard(context, c.undo),
                ),
              if (c.radio)
                NeonPillButton(
                  label: tr(context, '停止', 'Stop'),
                  tone: NeonButtonTone.secondary,
                  compact: true,
                  onPressed: c.stopRadio,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Neon-styled live progress timeline for [SenseActivity] flows (selection,
/// AI streaming drafts, portrait analysis, and follow-up generation).
class MobileSenseProgressCard extends StatefulWidget {
  const MobileSenseProgressCard({
    super.key,
    this.activity,
    this.fallbackStatus = '',
    this.compact = false,
    this.showRequest = false,
    this.collapsibleWhenDone = false,
    this.onCancel,
    this.onRetry,
  });

  final SenseActivity? activity;
  final String fallbackStatus;
  final bool compact;
  final bool showRequest;
  final bool collapsibleWhenDone;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;

  @override
  State<MobileSenseProgressCard> createState() =>
      _MobileSenseProgressCardState();
}

class _MobileSenseProgressCardState extends State<MobileSenseProgressCard> {
  Timer? _elapsed;
  int _seconds = 0;
  bool _expanded = false;

  SenseActivity? get _activity => widget.activity;

  @override
  void initState() {
    super.initState();
    _attach(_activity);
  }

  @override
  void didUpdateWidget(MobileSenseProgressCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.activity, widget.activity)) {
      oldWidget.activity?.removeListener(_sync);
      _elapsed?.cancel();
      _elapsed = null;
      _seconds = 0;
      _expanded = false;
      _attach(widget.activity);
    }
  }

  void _attach(SenseActivity? a) {
    a?.addListener(_sync);
    if (a == null || !a.done) _startTimer();
  }

  void _startTimer() {
    _elapsed?.cancel();
    _elapsed = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) setState(() => _seconds = timer.tick);
    });
  }

  void _sync() {
    final a = _activity;
    if (a == null || a.done) {
      _elapsed?.cancel();
      _elapsed = null;
    } else if (_elapsed == null) {
      _startTimer();
    }
  }

  @override
  void dispose() {
    _elapsed?.cancel();
    _activity?.removeListener(_sync);
    super.dispose();
  }

  String _elapsedLabel(BuildContext context) {
    final m = _seconds ~/ 60;
    if (m == 0) return tr(context, '$_seconds 秒', '${_seconds}s');
    final s = (_seconds % 60).toString().padLeft(2, '0');
    return tr(context, '$m 分 $s 秒', '${m}m ${s}s');
  }

  String _cleanStep(String raw) =>
      raw.replaceFirst('正在', '').replaceFirst('等待确认联网找歌', '确认联网找歌');

  @override
  Widget build(BuildContext context) {
    final a = _activity;
    if (a == null) return _buildCard(context, null);
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) => _buildCard(context, a),
    );
  }

  Widget _buildCard(BuildContext context, SenseActivity? a) {
    final t = context.neon;
    final reduced = NeonMotion.reduced(context);
    String l(String zh, String en) => tr(context, zh, en);

    final done = a?.done ?? false;
    final failed = a?.failed ?? false;
    final steps = a?.steps ?? const <String>[];
    final collapsed = done && widget.collapsibleWhenDone && !_expanded;
    final showDetails = !done || !widget.collapsibleWhenDone || _expanded;
    final activeStatus = () {
      final raw = a?.status ?? '';
      if (raw.isNotEmpty) return raw;
      if (widget.fallbackStatus.isNotEmpty) return widget.fallbackStatus;
      return l('正在准备…', 'Preparing…');
    }();
    final detail = a?.detail ?? '';
    final hint = !done ? (a?.responseHint ?? '') : '';
    final showHint = hint.isNotEmpty && !detail.contains(hint);
    final entries =
        a?.candidates.entries ??
        const Iterable<MapEntry<String, String>>.empty();
    final pendingCredit = a?.pendingCredit ?? '';
    final candidateCount = entries.length + (pendingCredit.isEmpty ? 0 : 1);

    final firstVisible = done
        ? 0
        : math.max(0, steps.length - (widget.compact ? 1 : 2));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showRequest &&
            a != null &&
            a.request.isNotEmpty &&
            (!done || _expanded))
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
              decoration: BoxDecoration(
                color: t.surfaceMuted,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: t.hairline, width: 0.75),
              ),
              child: Text(
                a.request,
                style: NeonTypography.bodyMedium(t).copyWith(fontSize: 13.5),
              ),
            ),
          ),
        Container(
          key: const ValueKey('mobile-sense-progress-card'),
          decoration: BoxDecoration(
            color: !done
                ? Color.alphaBlend(
                    t.accent.withValues(alpha: t.isDark ? .09 : .05),
                    t.surface,
                  )
                : t.surface,
            borderRadius: NeonRadius.card,
            border: Border.all(
              color: failed
                  ? t.danger.withValues(alpha: .42)
                  : !done
                  ? t.activeBorder
                  : t.hairline,
              width: 0.85,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!done)
                SizedBox(
                  height: 2,
                  child: reduced
                      ? ColoredBox(color: t.accent)
                      : LinearProgressIndicator(
                          minHeight: 2,
                          color: t.accent,
                          backgroundColor: t.trackInactive.withValues(
                            alpha: .4,
                          ),
                        ),
                ),
              Padding(
                padding: collapsed
                    ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
                    : const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (done && widget.collapsibleWhenDone && a != null)
                      Row(
                        spacing: 8,
                        children: [
                          Expanded(
                            child: NeonPress(
                              onTap: () =>
                                  setState(() => _expanded = !_expanded),
                              pressedScale: 0.99,
                              haptic: NeonHapticKind.selection,
                              child: Row(
                                spacing: 8,
                                children: [
                                  Icon(
                                    a.failed
                                        ? Icons.error_outline_rounded
                                        : Icons.auto_awesome_rounded,
                                    size: 17,
                                    color: a.failed ? t.danger : t.accentInk,
                                  ),
                                  Expanded(
                                    child: Text(
                                      a.status,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: NeonTypography.labelLarge(t),
                                    ),
                                  ),
                                  if (steps.length > 1)
                                    Text(
                                      l(
                                        '${steps.length} 步',
                                        '${steps.length} steps',
                                      ),
                                      style: NeonTypography.tabularCaption(t),
                                    ),
                                  AnimatedRotation(
                                    turns: _expanded ? 0.5 : 0,
                                    duration: NeonMotion.resolve(
                                      context,
                                      NeonMotion.quick,
                                    ),
                                    child: Icon(
                                      Icons.expand_more_rounded,
                                      size: 18,
                                      color: t.subtle,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (a.canRetry && widget.onRetry != null)
                            NeonPillButton(
                              label: l('重试', 'Retry'),
                              icon: Icons.refresh_rounded,
                              tone: NeonButtonTone.tonal,
                              compact: true,
                              onPressed: widget.onRetry,
                            ),
                        ],
                      ),
                    if (showDetails) ...[
                      if (done && widget.collapsibleWhenDone)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Divider(
                            height: 0.8,
                            thickness: 0.8,
                            color: t.hairline,
                          ),
                        ),
                      for (var i = firstVisible; i < steps.length; i++)
                        _stepRow(
                          context,
                          label: _cleanStep(steps[i]),
                          completed: true,
                          failed: a?.failedSteps.contains(i) ?? false,
                          reduced: reduced,
                        ),
                      if (!done)
                        _stepRow(
                          context,
                          label: activeStatus,
                          completed: false,
                          failed: false,
                          reduced: reduced,
                          elapsed: _seconds > 0 ? _elapsedLabel(context) : null,
                          onCancel: widget.onCancel,
                        ),
                      if (detail.isNotEmpty || showHint)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: 28,
                            top: 4,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 6,
                            children: [
                              if (detail.isNotEmpty)
                                Text(
                                  detail,
                                  style: NeonTypography.bodySmall(t),
                                ),
                              if (showHint)
                                NeonStatusPill(
                                  label: hint,
                                  tone: NeonStatusTone.accent,
                                  showDot: true,
                                  compact: true,
                                ),
                            ],
                          ),
                        ),
                      if (entries.isNotEmpty || pendingCredit.isNotEmpty)
                        Container(
                          margin: const EdgeInsetsDirectional.only(
                            start: 8,
                            top: 10,
                          ),
                          padding: const EdgeInsetsDirectional.only(start: 14),
                          decoration: BoxDecoration(
                            border: BorderDirectional(
                              start: BorderSide(
                                color: done ? t.hairlineStrong : t.activeBorder,
                                width: 1.5,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 6,
                            children: [
                              Text(
                                l(
                                  'AI 候选 $candidateCount 首 · 已匹配 ${a!.matchedCount} 首',
                                  'AI suggestions $candidateCount · Matched ${a.matchedCount}',
                                ),
                                style: NeonTypography.labelSmall(t)
                                    .copyWith(color: t.accentInk),
                              ),
                              for (final entry in entries)
                                Text.rich(
                                  TextSpan(
                                    style: NeonTypography.bodySmall(t),
                                    children: [
                                      TextSpan(
                                        text: entry.key,
                                        style: TextStyle(
                                          color: t.ink,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      if (entry.value.isNotEmpty)
                                        TextSpan(text: '  ·  ${entry.value}'),
                                    ],
                                  ),
                                ),
                              if (pendingCredit.isNotEmpty)
                                Text(
                                  pendingCredit,
                                  style: NeonTypography.bodySmall(t)
                                      .copyWith(color: t.ink),
                                ),
                            ],
                          ),
                        ),
                      if (done && failed && (a?.tokens ?? 0) > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${a!.estimated ? "≈" : ""}${mobileSenseNumber(a.tokens)} tokens',
                            style: NeonTypography.tabularCaption(t),
                          ),
                        ),
                      if (done &&
                          !widget.collapsibleWhenDone &&
                          (a?.canRetry ?? false) &&
                          widget.onRetry != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: NeonPillButton(
                              label: l('重试', 'Retry'),
                              icon: Icons.refresh_rounded,
                              tone: NeonButtonTone.tonal,
                              compact: true,
                              onPressed: widget.onRetry,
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
      ],
    );
  }

  Widget _stepRow(
    BuildContext context, {
    required String label,
    required bool completed,
    required bool failed,
    required bool reduced,
    String? elapsed,
    VoidCallback? onCancel,
  }) {
    final t = context.neon;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: 10,
            children: [
              SizedBox.square(
                dimension: 18,
                child: !completed
                    ? (reduced
                          ? Icon(
                              Icons.more_horiz_rounded,
                              size: 17,
                              color: t.accentInk,
                            )
                          : CircularProgressIndicator(
                              strokeWidth: 2,
                              color: t.accentInk,
                            ))
                    : failed
                    ? Icon(
                        Icons.error_outline_rounded,
                        size: 17,
                        color: t.danger,
                      )
                    : Icon(
                        Icons.check_circle_rounded,
                        size: 17,
                        color: t.accentInk,
                      ),
              ),
              Expanded(
                child: Text(
                  label,
                  style: completed
                      ? NeonTypography.bodySmall(t)
                      : NeonTypography.bodyLarge(t).copyWith(fontSize: 13.5),
                ),
              ),
              if (elapsed != null)
                Text(elapsed, style: NeonTypography.tabularCaption(t)),
            ],
          ),
          if (onCancel != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: NeonPillButton(
                label: tr(context, '停止', 'Stop'),
                icon: Icons.stop_rounded,
                tone: NeonButtonTone.danger,
                compact: true,
                onPressed: onCancel,
              ),
            ),
        ],
      ),
    );
  }
}

/// Mobile-first Neon interactive Q&A learning card.
class MobileSenseLearningCard extends StatelessWidget {
  const MobileSenseLearningCard({
    required this.controller,
    required this.prompt,
    super.key,
  });

  final SenseController controller;
  final LearningPrompt prompt;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final q = prompt;
    final t = context.neon;
    final metrics = context.neonMetrics;
    String l(String zh, String en) => tr(context, zh, en);
    final comparison = q.topic == LearningTopic.compare;
    final hasNeutral = q.choices.any((ch) => ch.effect == LearningEffect.pass);
    final contextLabel = q.context.isNotEmpty
        ? q.context
        : (q.generated
              ? l('AI 选题', 'AI suggestion')
              : l('音乐记忆', 'Music memory'));

    void choose(int index) {
      if (q.choices[index].effect == LearningEffect.pass) {
        c.dismissQuestion();
        return;
      }
      mobileSenseGuard(context, () async {
        if (c.pendingQuestion != q) return;
        final saving = c.answerLearning(q, index);
        final a = c.interactions.current.firstOrNull;
        await saving;
        if (!context.mounted || a == null) return;
        final scope = mobileSenseScopeText(context, a.scope);
        final effect = mobileSenseLearningEffect(context, c, a);
        showNeonToast(
          context,
          '$effect · $scope',
          tone: NeonNoticeTone.success,
          actionLabel: l('撤销', 'Undo'),
          onAction: () => c.forgetAnswer(a),
          duration: const Duration(seconds: 4),
        );
      });
    }

    void writeOwn() {
      c.dismissQuestion(later: true);
      mobileSenseGuard(context, () async {
        try {
          await showMobileWriteLearningSheet(context, c, q);
        } finally {
          if (c.pendingQuestion == q) c.resumeQuestion();
        }
      });
    }

    Widget buildChoice(int i) {
      final choice = q.choices[i];
      final detail = mobileSenseChoiceDetail(context, q, choice);
      final paired = comparison && i < 2;
      return NeonPress(
        onTap: () => choose(i),
        pressedScale: 0.985,
        haptic: NeonHapticKind.light,
        semanticsLabel: '${choice.text} $detail',
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            color: t.surfaceMuted,
            borderRadius: NeonRadius.control,
            border: Border.all(color: t.hairline, width: 0.8),
          ),
          child: Row(
            spacing: 10,
            children: [
              if (paired)
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: t.accentSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    i == 0 ? 'A' : 'B',
                    style: NeonTypography.labelLarge(t)
                        .copyWith(color: t.accentInk, fontSize: 12.5),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: [
                    Text(
                      choice.text,
                      style: NeonTypography.bodyLarge(t).copyWith(fontSize: 14),
                    ),
                    if (detail.isNotEmpty)
                      Text(
                        detail,
                        style: NeonTypography.bodySmall(t)
                            .copyWith(fontSize: 11.5),
                      ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: t.subtle),
            ],
          ),
        ),
      );
    }

    return Semantics(
      container: true,
      label: l('XL Sense 音乐记忆互动', 'XL Sense music memory prompt'),
      child: Container(
        key: ObjectKey(q),
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: t.surface,
          borderRadius: NeonRadius.card,
          border: Border.all(color: t.activeBorder, width: 0.9),
          boxShadow: t.isDark
              ? null
              : [
                  BoxShadow(
                    color: t.shadow.withValues(alpha: .07),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(
                  q.generated
                      ? Icons.auto_awesome_rounded
                      : Icons.graphic_eq_rounded,
                  size: 16,
                  color: t.accentInk,
                ),
                Expanded(
                  child: Text(
                    contextLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.labelSmall(t)
                        .copyWith(color: t.accentInk),
                  ),
                ),
                NeonPress(
                  onTap: () => mobileSenseGuard(
                    context,
                    () => c.configureInteractions(
                      c.interactions.frequency,
                      paused: true,
                    ),
                  ),
                  haptic: NeonHapticKind.selection,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Text(
                      l('暂停互动', 'Pause'),
                      style: NeonTypography.labelSmall(t),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              q.text,
              style: NeonTypography.titleMedium(t).copyWith(fontSize: 15.5),
            ),
            const SizedBox(height: 12),
            if (comparison &&
                q.choices.length == 4 &&
                !metrics.isCompact &&
                !metrics.isLargeText)
              Column(
                spacing: 8,
                children: [
                  for (final start in [0, 2])
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: [
                          Expanded(child: buildChoice(start)),
                          Expanded(child: buildChoice(start + 1)),
                        ],
                      ),
                    ),
                ],
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  for (var i = 0; i < q.choices.length; i++) buildChoice(i),
                ],
              ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 6,
              children: [
                NeonPillButton(
                  label: l('自己说说', 'Write my own'),
                  icon: Icons.edit_outlined,
                  tone: NeonButtonTone.ghost,
                  compact: true,
                  onPressed: writeOwn,
                ),
                Wrap(
                  spacing: 4,
                  children: [
                    NeonPillButton(
                      label: l('稍后', 'Later'),
                      tone: NeonButtonTone.ghost,
                      compact: true,
                      onPressed: () => c.dismissQuestion(later: true),
                    ),
                    if (!hasNeutral)
                      NeonPillButton(
                        label: l('说不准', 'Not sure'),
                        tone: NeonButtonTone.ghost,
                        compact: true,
                        onPressed: () => c.dismissQuestion(),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
