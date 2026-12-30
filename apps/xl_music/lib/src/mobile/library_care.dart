import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../account_ui.dart';
import '../accounts.dart';
import '../app_language.dart';
import '../cloud_library.dart';
import '../cloud_playback.dart';
import '../collection_store.dart';
import '../design.dart';
import '../diagnostic_log.dart';
import '../playback.dart';
import '../playlist_health.dart';
import '../playlist_match.dart';
import '../playlist_rotation.dart';
import '../unified_music.dart';
import '../version_choice.dart';
import 'neon.dart';

/// Human-readable bilingual reason for each [TrackConcern] in mobile playlist
/// care.
String mobileTrackConcernLabel(BuildContext context, TrackConcern concern) =>
    switch (concern) {
      TrackConcern.outsideLibrary => tr(
        context,
        '文件不在曲库中',
        'File outside the library',
      ),
      TrackConcern.unreadable => tr(
        context,
        '文件缺失、为空或无法访问',
        'File missing, empty, or inaccessible',
      ),
      TrackConcern.external => tr(
        context,
        '需到原平台播放',
        'Play on the original service',
      ),
      TrackConcern.disconnected => tr(
        context,
        '平台未连接或登录已失效',
        'Check platform connection or sign in again',
      ),
      TrackConcern.unavailable => tr(
        context,
        '平台标记此版本不可用',
        'Service reports this version unavailable',
      ),
      TrackConcern.denied => tr(
        context,
        '最近未能获得完整播放授权',
        'Full playback was recently declined',
      ),
      TrackConcern.recentFailure => tr(
        context,
        '最近一次播放失败，可重试',
        'Last playback failed. Try again.',
      ),
      TrackConcern.replacementUnavailable => tr(
        context,
        '所选替代版本暂不可用',
        'Your selected replacement is unavailable',
      ),
    };

String _mobilePlatformName(BuildContext context, MusicPlatform? source) {
  if (source == null) return tr(context, '本机', 'Local');
  return localizedPlatformName(context, source);
}

String _mobileRowSourceName(BuildContext context, MusicRow row) =>
    _mobilePlatformName(
      context,
      row is CloudMusicRow ? row.source.platform : null,
    );

Widget _mobileRowOriginBadge(
  BuildContext context,
  MusicRow row, {
  double size = 24,
}) {
  if (row is CloudMusicRow) {
    return AccountPlatformIcon(platform: row.source.platform, size: size);
  }
  final t = context.neon;
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: t.surfaceMuted,
      borderRadius: BorderRadius.circular(size * 0.28),
      border: Border.all(color: t.hairline, width: 0.7),
    ),
    alignment: Alignment.center,
    child: Icon(Icons.smartphone_rounded, size: size * 0.62, color: t.muted),
  );
}

Future<void> _insertPreviewRow(PlaylistSession session, MusicRow row) async {
  if (!session.active) return;
  final player = session.playback;
  if (player != null) {
    await player.insertAndPlay(row, limit: 10000);
  } else if (row is LocalMusicRow) {
    await session.store.deck.insertAndPlay(row.track, limit: 10000);
  }
}

/// Runs "听遍收藏" / "少播重复" for the frozen visible list and presents a
/// floating Neon toast with one-tap Undo.
Future<void> runMobilePlaylistRotation(
  BuildContext context, {
  required CollectionStore store,
  required List<MusicRow> items,
  required String label,
  CloudLibrary? cloud,
  CloudPlayback? playback,
  bool favorites = false,
  bool complete = true,
  bool Function()? listValid,
  Object? scope,
  VoidCallback? onStarting,
}) async {
  if (!complete) {
    showNeonToast(
      context,
      tr(
        context,
        '当前列表尚未载入完成，请先刷新或等待载入完成后再试',
        'Wait for all tracks to finish loading or retry before sorting.',
      ),
      tone: NeonNoticeTone.warning,
    );
    return;
  }

  final session = PlaylistSession(
    store,
    items,
    cloud: cloud,
    playback: playback,
    complete: complete,
    listValid: listValid,
    scope: scope,
  );
  onStarting?.call();
  final request = RotationRequest(store);
  final continuing = request.continuing;
  final undoLabel = tr(context, '撤销', 'Undo');
  final restoredText = tr(context, '已恢复原队列', 'Queue restored');
  final expiredText = tr(
    context,
    '队列已变化，无法撤销',
    'The queue changed. Cannot undo.',
  );

  try {
    final watch = session.store.versions;
    await session.check();
    if (!context.mounted) return;
    if (!request.active ||
        !session.active ||
        !identical(watch, session.store.versions)) {
      showNeonToast(
        context,
        tr(
          context,
          '播放或曲库已变化，请重新尝试',
          'Playback or library changed. Try again.',
        ),
        tone: NeonNoticeTone.warning,
      );
      return;
    }

    final report = session.plan();
    final mix = await request.collection(session, report);
    if (!context.mounted) return;
    if (!request.active || !session.active) {
      showNeonToast(
        context,
        tr(
          context,
          '播放或曲库已变化，请重新尝试',
          'Playback or library changed. Try again.',
        ),
        tone: NeonNoticeTone.warning,
      );
      return;
    }

    final picks = [for (final i in mix.order) report.playable[i]];
    if (picks.isEmpty) {
      showNeonToast(
        context,
        report.playable.isEmpty
            ? tr(
                context,
                '这批歌曲暂时无法加入队列，可以先检查歌单',
                'No tracks can be queued. Check this list first.',
              )
            : tr(
                context,
                '这批歌曲都在播放或已插队',
                'All these songs are already playing or queued next',
              ),
        tone: NeonNoticeTone.warning,
      );
      return;
    }

    final edit = await request.schedule(session, picks);
    if (!context.mounted) return;
    if (continuing && edit == null) {
      showNeonToast(
        context,
        tr(context, '正在切歌，请稍后再试', 'Track is changing. Try again shortly.'),
        tone: NeonNoticeTone.warning,
      );
      return;
    }

    final count = picks.length;
    final folded =
        mix.folded +
        session.rows.length -
        report.playable.length -
        report.unavailable;
    final deck = session.store.deck;
    if (deck.tracks.length >= count &&
        musicRowOf(deck.tracks[deck.tracks.length - count])?.key ==
            picks.first.key &&
        musicRowOf(deck.tracks.last)?.key == picks.last.key) {
      session.store.markPass(
        count: count,
        recent: mix.recent,
        folded: folded,
        forgotten: mix.forgotten,
      );
    }

    final lead = continuing && deck.mode == PlayMode.repeatOne
        ? tr(
            context,
            '已安排 $count 首，保留单曲循环',
            'Queued $count tracks. Repeat one kept',
          )
        : continuing
        ? tr(context, '接着听 $count 首', 'Queued $count tracks next')
        : tr(context, '顺序听 $count 首', 'Playing $count tracks in order');
    final details = <String>[
      if (mix.recent > 0 && mix.recent < count)
        tr(
          context,
          '近期听过的 ${mix.recent} 首靠后',
          '${mix.recent} recent moved back',
        )
      else if (mix.forgotten > 0)
        tr(context, '含 ${mix.forgotten} 首久未收听', '${mix.forgotten} rediscovered')
      else if (mix.skipped > 0)
        tr(
          context,
          '常跳过的 ${mix.skipped} 首靠后',
          '${mix.skipped} skipped moved back',
        ),
      if (folded > 0) tr(context, '避开 $folded 首重复', '$folded repeats avoided'),
      if (report.unavailable > 0)
        tr(
          context,
          '跳过 ${report.unavailable} 首不可用',
          '${report.unavailable} unavailable',
        ),
    ];

    final messenger = ScaffoldMessenger.maybeOf(context);
    showNeonToast(
      context,
      [lead, ...details].join(' · '),
      tone: NeonNoticeTone.success,
      duration: const Duration(seconds: 4),
      actionLabel: edit == null ? null : undoLabel,
      onAction: edit == null
          ? null
          : () => unawaited(() async {
              final restored = await edit.undo();
              if (context.mounted) {
                showNeonToast(
                  context,
                  restored ? restoredText : expiredText,
                  tone: restored ? NeonNoticeTone.info : NeonNoticeTone.warning,
                );
              } else if (messenger != null && messenger.mounted) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(restored ? restoredText : expiredText),
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            }()),
    );
  } catch (error, stack) {
    diagnosticLog.record(
      DiagnosticEvent.actionFailed,
      error: error,
      stack: stack,
    );
    if (context.mounted) {
      showNeonToast(
        context,
        tr(context, '整理播放顺序失败，请重试', 'Could not reorder playback. Try again.'),
        tone: NeonNoticeTone.danger,
      );
    }
  } finally {
    session.close();
  }
}

/// Opens the full-height mobile Smart Playlist Care sheet ("检查收藏" / "检查歌单").
Future<void> showMobilePlaylistCheckSheet(
  BuildContext context,
  PlaylistSession session,
  String label, {
  bool single = false,
  VoidCallback? onAccounts,
  VoidCallback? onLoadAll,
}) => showNeonSheet<void>(
  context,
  maxHeightFraction: 0.94,
  builder: (_) => _MobilePlaylistCheckSheet(
    session: session,
    label: label,
    single: single,
    onAccounts: onAccounts,
    onLoadAll: onLoadAll,
  ),
);

class _MobilePlaylistCheckSheet extends StatefulWidget {
  const _MobilePlaylistCheckSheet({
    required this.session,
    required this.label,
    required this.single,
    this.onAccounts,
    this.onLoadAll,
  });

  final PlaylistSession session;
  final String label;
  final bool single;
  final VoidCallback? onAccounts;
  final VoidCallback? onLoadAll;

  @override
  State<_MobilePlaylistCheckSheet> createState() =>
      _MobilePlaylistCheckSheetState();
}

class _MobilePlaylistCheckSheetState extends State<_MobilePlaylistCheckSheet> {
  final ScrollController _scroll = ScrollController();

  PlaylistReport? _report;
  VersionIssue? _detail;
  int _tab = 0;
  int _done = 0;
  int _total = 0;
  bool _saving = false;
  bool _batch = false;
  List<VersionIssue> _repairs = const [];
  List<VersionIssue> _folds = const [];
  String? _notice;
  Map<String, VersionChoice?>? _undo;
  Map<String, VersionChoice>? _edited;

  PlaylistSession get _session => widget.session;

  List<List<VersionIssue>> get _sections => [
    _report!.attention,
    _report!.duplicates,
    _report!.saved,
  ];

  List<VersionIssue> get _shown =>
      _batch ? (_tab == 0 ? _repairs : _folds) : _sections[_tab];

  @override
  void initState() {
    super.initState();
    _session.cloud?.addListener(_observe);
    _session.store.addListener(_observe);
    _session.playback?.accounts.addListener(_observe);
    unawaited(_scan());
  }

  @override
  void dispose() {
    _session.cloud?.removeListener(_observe);
    _session.store.removeListener(_observe);
    _session.playback?.accounts.removeListener(_observe);
    _session.close();
    _scroll.dispose();
    super.dispose();
  }

  void _observe() {
    if (mounted && !_session.active) setState(() {});
  }

  Future<void> _scan() async {
    setState(() {
      _report = null;
      _detail = null;
      _done = 0;
      _total = 0;
      _notice = null;
      _batch = false;
    });
    _session.resetChecks();
    await _session.check(
      progress: (done, total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      },
    );
    if (!mounted) return;
    await _refresh();
  }

  Future<void> _refresh({int? prefer}) async {
    final result = await _session.scanReport();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _report = result;
      _detail = null;
      _batch = false;
      if (result == null) {
        _session.close();
        return;
      }
      _repairs = _session.complete
          ? result.attention
                .where(
                  (e) =>
                      e.choice == null &&
                      e.suggested != null &&
                      _session.canChoose(e.original, e.suggested!),
                )
                .toList()
          : const [];
      _folds = _session.complete
          ? result.duplicates
                .where(
                  (issue) =>
                      issue.suggested != null &&
                      !issue.needsReview &&
                      issue.members.every(
                        (r) =>
                            r == issue.suggested ||
                            _session.canChoose(r, issue.suggested!),
                      ),
                )
                .toList()
          : const [];
      final newTab = _sections.indexWhere((s) => s.any((i) => i.newIssue));
      final first = newTab >= 0
          ? newTab
          : _sections.indexWhere((s) => s.isNotEmpty);
      _tab = prefer != null && _sections[prefer].isNotEmpty
          ? prefer
          : math.max(0, first);
      if (widget.single && prefer == null) {
        _detail = _sections[_tab].firstOrNull;
      }
    });
  }

  Future<void> _write(Map<MusicRow, MusicRow?> edits) async {
    if (_saving || !_session.active) return;
    final before = _session.store.versions;
    final old = <String, VersionChoice?>{};
    for (final row in edits.keys) {
      final id = savedRowId(row, _session.ownerOf);
      if (id != null) old[id] = before[id];
    }
    await _commitWork(() => _session.commit(edits, before), () {
      _undo = old;
      _edited = _session.store.versions;
      _notice = edits.values.every((r) => r == null)
          ? tr(context, '已恢复原来的播放方式', 'Original playback restored')
          : tr(context, '已记住，下次播放整张列表时生效', 'Saved for full-list playback');
    });
  }

  Future<void> _revert() => _commitWork(
    () => _session.store.updateVersions(
      _edited!,
      _undo!,
      active: () => _session.active,
    ),
    () {
      _undo = null;
      _notice = tr(context, '已撤销上次操作', 'Last change undone');
    },
  );

  Future<void> _commitWork(
    Future<bool> Function() work,
    VoidCallback onSuccess,
  ) async {
    if (_saving) return;
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await work();
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    if (!saved) {
      _notice = tr(
        context,
        '未能保存，已重新核对可用版本',
        'Could not save. Rechecked available copies.',
      );
      _undo = null;
      await _refresh(prefer: _tab);
      return;
    }
    onSuccess();
    await _refresh(prefer: _tab);
  }

  void _back() {
    if (_saving) return;
    _session.cancelSearch();
    setState(() {
      _detail = null;
      _batch = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final valid = _session.active;
    final report = _report;
    final detail = valid ? _detail : null;
    final inSub = detail != null || (_batch && valid);
    final total = _session.rows.length;
    final changes = _session.changes;

    final title = detail != null
        ? tr(context, '选择版本', 'Choose a version')
        : _batch
        ? tr(context, '确认变更清单', 'Review changes')
        : tr(context, '歌单检查与维护', 'Playlist check');

    final statusParts = <String>[
      widget.label,
      if (!_session.complete)
        tr(context, '仅已载入的 $total 首', '$total loaded tracks')
      else
        tr(context, '共 $total 首', englishCount(total, 'track')),
      if (_session.complete && changes != null && _notice == null && !inSub)
        if (changes.added == 0 && changes.gone == 0)
          tr(context, '与上次检查一致', 'No changes')
        else ...[
          if (changes.added > 0)
            tr(context, '新增 ${changes.added}', '${changes.added} new'),
          if (changes.gone > 0)
            tr(context, '减少 ${changes.gone}', '${changes.gone} cleared'),
        ],
    ];

    final isEmpty = report != null && _sections.every((s) => s.isEmpty);

    return Column(
      key: const ValueKey('mobile-playlist-check-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonSheetHeader(
          title: title,
          subtitle: valid ? statusParts.join(' · ') : null,
          leading: inSub
              ? NeonIconPill(
                  icon: Icons.arrow_back_ios_new_rounded,
                  iconSize: 18,
                  tooltip: tr(context, '返回', 'Back'),
                  onPressed: _saving ? null : _back,
                )
              : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              if (!inSub && report != null && valid)
                NeonIconPill(
                  icon: Icons.refresh_rounded,
                  tooltip: tr(context, '重新检查', 'Check again'),
                  onPressed: _saving ? null : () => unawaited(_scan()),
                ),
              NeonIconPill(
                icon: Icons.close_rounded,
                tooltip: tr(context, '关闭', 'Close'),
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        if (valid && !_session.complete)
          Container(
            margin: EdgeInsets.fromLTRB(pad, 10, pad, 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: t.warningSoft,
              borderRadius: NeonRadius.control,
              border: Border.all(
                color: t.warning.withValues(alpha: .35),
                width: 0.8,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: t.warning,
                    ),
                    Expanded(
                      child: Text(
                        tr(
                          context,
                          '仅检查已载入的 $total 首，暂不提供批量确认与少播重复。',
                          'Only $total loaded tracks checked. Batch actions require the full list.',
                        ),
                        style: NeonTypography.bodySmall(t)
                            .copyWith(color: t.ink),
                      ),
                    ),
                  ],
                ),
                if (widget.onLoadAll != null)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: NeonPillButton(
                      label: tr(context, '继续加载全部', 'Load all'),
                      tone: NeonButtonTone.secondary,
                      compact: true,
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onLoadAll!();
                      },
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: !valid
              ? NeonEmptyState(
                  icon: Icons.sync_rounded,
                  title: tr(context, '曲库或账号已更改', 'Library or account changed'),
                  description: tr(
                    context,
                    '当前列表状态已更新，请关闭后重新发起检查。',
                    'The list changed while checking. Close and check again.',
                  ),
                  primaryLabel: tr(context, '关闭', 'Close'),
                  onPrimary: () => Navigator.of(context).pop(),
                )
              : report == null
              ? _buildScanning(pad)
              : detail != null
              ? _MobileVersionPicker(
                  session: _session,
                  issue: detail,
                  saving: _saving,
                  onChoose: _write,
                  onAccounts: widget.onAccounts == null
                      ? null
                      : () {
                          Navigator.of(context).pop();
                          widget.onAccounts!();
                        },
                )
              : isEmpty
              ? NeonEmptyState(
                  icon: Icons.check_circle_outline_rounded,
                  title: tr(context, '未发现问题', 'No issues found'),
                  description: '',
                )
              : _buildOverview(report, pad),
        ),
        if (valid &&
            report != null &&
            (_notice != null ||
                _undo != null ||
                (_detail == null &&
                    ((_tab == 0 && _repairs.isNotEmpty) ||
                        (_tab == 1 && _folds.isNotEmpty)))))
          _buildFooter(pad),
      ],
    );
  }

  Widget _buildScanning(double pad) {
    final fraction = _total > 0 ? _done / _total : 0.25;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(pad + 8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: NeonProgressMeter(
            label: _total > 0
                ? tr(context, '正在检查本机文件', 'Checking local files')
                : tr(context, '正在核对曲目状态', 'Checking track status'),
            valueLabel: _total > 0 ? '$_done / $_total' : '…',
            fraction: fraction,
          ),
        ),
      ),
    );
  }

  Widget _buildOverview(PlaylistReport report, double pad) {
    final t = context.neon;
    final items = _shown;
    final note = _batch && _tab == 0
        ? tr(
            context,
            '核对替代版本，确认后仅用于整表播放，原文件保留。',
            'Review replacements. Originals and files stay untouched.',
          )
        : _batch
        ? tr(
            context,
            '每组重复将只播建议版本，原歌单与文件不变。',
            'Each group uses the suggested copy. Originals stay intact.',
          )
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 10, pad, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              if (!_batch)
                NeonSegmentedControl<int>(
                  selected: _tab,
                  onChanged: (next) {
                    if (_saving) return;
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                    setState(() => _tab = next);
                  },
                  segments: [
                    NeonSegment(
                      value: 0,
                      label: tr(context, '待处理', 'To review'),
                      badge: '${report.attention.length}',
                    ),
                    NeonSegment(
                      value: 1,
                      label: tr(context, '疑似重复', 'Duplicates'),
                      badge: '${report.duplicates.length}',
                    ),
                    NeonSegment(
                      value: 2,
                      label: tr(context, '已选择', 'Saved'),
                      badge: '${report.saved.length}',
                    ),
                  ],
                ),
              if (note.isNotEmpty)
                Text(note, style: NeonTypography.bodySmall(t)),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? NeonEmptyState(
                  icon: Icons.done_rounded,
                  title: tr(context, '没有项目', 'Nothing here'),
                  description: '',
                )
              : ListView.separated(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(pad, 4, pad, 14),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) =>
                      _buildIssueCard(items[index]),
                ),
        ),
      ],
    );
  }

  Widget _buildIssueCard(VersionIssue issue) {
    final t = context.neon;
    final row = issue.original;
    final suggested = issue.suggested;
    final problem = issue.concern;
    final isDuplicate = issue.members.length > 1;
    final sources = issue.members
        .map((m) => _mobileRowSourceName(context, m))
        .toSet()
        .join(' · ');

    final subtitle = [
      if (row.artist.trim().isNotEmpty) row.artist.trim(),
      if (problem != null || issue.choice != null)
        _mobileRowSourceName(context, row),
      if (isDuplicate)
        tr(
          context,
          '${issue.members.length} 个版本 · $sources',
          '${issue.members.length} copies · $sources',
        ),
    ].join(' · ');

    final String? problemBadge = problem != null && !_batch
        ? mobileTrackConcernLabel(context, problem)
        : problem != null && suggested == null
        ? mobileTrackConcernLabel(context, problem)
        : null;

    final String? suggestionBadge = issue.choice?.separate == true
        ? tr(context, '已设为分开保留', 'Kept separate')
        : issue.needsReview
        ? tr(context, '缺少时长信息，请试听后核对', 'Missing duration. Preview and compare.')
        : suggested == null
        ? null
        : [
            isDuplicate
                ? tr(context, '建议保留', 'Suggested')
                : tr(context, '替代版本', 'Replacement'),
            if (suggested.title != row.title) suggested.title,
            _mobileRowSourceName(context, suggested),
            if (suggested.lengthMs > 0)
              clockText(Duration(milliseconds: suggested.lengthMs)),
          ].join(' · ');

    final suggestionTone = issue.needsReview
        ? NeonStatusTone.warning
        : isDuplicate || problem != null
        ? NeonStatusTone.accent
        : NeonStatusTone.success;

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(color: t.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              _mobileRowOriginBadge(context, row, size: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Row(
                      spacing: 6,
                      children: [
                        Expanded(
                          child: Text(
                            row.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: NeonTypography.bodyLarge(t),
                          ),
                        ),
                        if (issue.newIssue)
                          NeonStatusPill(
                            label: tr(context, '新增', 'New'),
                            tone: NeonStatusTone.accent,
                            compact: true,
                          ),
                      ],
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (problemBadge != null || suggestionBadge != null)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (problemBadge != null)
                  NeonStatusPill(
                    label: problemBadge,
                    tone: NeonStatusTone.warning,
                    compact: true,
                  ),
                if (suggestionBadge != null)
                  NeonStatusPill(
                    label: suggestionBadge,
                    tone: suggestionTone,
                    compact: true,
                  ),
              ],
            ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_batch && suggested != null)
                  NeonPillButton(
                    label: tr(context, '试听', 'Preview'),
                    icon: Icons.play_circle_outline_rounded,
                    tone: NeonButtonTone.tonal,
                    compact: true,
                    onPressed: () =>
                        unawaited(_insertPreviewRow(_session, suggested)),
                  )
                else if (!_batch) ...[
                  if (issue.choice != null && problem == null)
                    NeonPillButton(
                      label: tr(context, '恢复原样', 'Reset'),
                      tone: NeonButtonTone.secondary,
                      compact: true,
                      onPressed: _saving
                          ? null
                          : () => unawaited(_write({row: null})),
                    )
                  else
                    NeonPillButton(
                      key: ValueKey('mobile-inspect-${row.key}'),
                      label: isDuplicate || suggested != null
                          ? tr(context, '对比版本', 'Compare')
                          : tr(context, '找回副本', 'Find copy'),
                      icon: isDuplicate || suggested != null
                          ? Icons.compare_arrows_rounded
                          : Icons.search_rounded,
                      tone: NeonButtonTone.tonal,
                      compact: true,
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                              _detail = issue;
                              _notice = null;
                            }),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(double pad) {
    final t = context.neon;
    final repairing = _tab == 0 && _repairs.isNotEmpty;
    final canBatch =
        _detail == null && (repairing || (_tab == 1 && _folds.isNotEmpty));
    final note = _notice;

    return Container(
      padding: EdgeInsets.fromLTRB(pad, 10, pad, 14),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.hairline, width: 0.8)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (note != null || _undo != null)
            Row(
              spacing: 8,
              children: [
                if (note != null)
                  Expanded(
                    child: Text(
                      note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodySmall(t),
                    ),
                  )
                else
                  const Spacer(),
                if (_notice != null && _undo != null)
                  NeonPillButton(
                    label: tr(context, '撤销', 'Undo'),
                    icon: Icons.undo_rounded,
                    tone: NeonButtonTone.secondary,
                    compact: true,
                    onPressed: _saving ? null : () => unawaited(_revert()),
                  ),
              ],
            ),
          if (canBatch)
            NeonPillButton(
              key: const ValueKey('mobile-batch-versions'),
              expanded: true,
              loading: _saving,
              label: _batch
                  ? (repairing
                        ? tr(
                            context,
                            '确认替换 ${_repairs.length} 首',
                            'Confirm ${_repairs.length} replacements',
                          )
                        : tr(
                            context,
                            '确认合并 ${_folds.length} 组重复',
                            'Confirm ${_folds.length} groups',
                          ))
                  : (repairing
                        ? tr(
                            context,
                            '核对并替换 ${_repairs.length} 首',
                            'Review ${_repairs.length} replacements',
                          )
                        : tr(
                            context,
                            '核对并合并 ${_folds.length} 组重复',
                            'Review ${_folds.length} duplicate groups',
                          )),
              onPressed: _saving
                  ? null
                  : () {
                      if (!_batch) {
                        if (_scroll.hasClients) _scroll.jumpTo(0);
                        setState(() {
                          _batch = true;
                          _notice = null;
                        });
                      } else {
                        final edits = <MusicRow, MusicRow?>{};
                        for (final issue in repairing ? _repairs : _folds) {
                          for (final member in issue.members) {
                            if (member != issue.suggested) {
                              edits[member] = issue.suggested;
                            }
                          }
                        }
                        unawaited(_write(edits));
                      }
                    },
            ),
        ],
      ),
    );
  }
}

class _MobileVersionPicker extends StatefulWidget {
  const _MobileVersionPicker({
    required this.session,
    required this.issue,
    required this.saving,
    required this.onChoose,
    this.onAccounts,
  });

  final PlaylistSession session;
  final VersionIssue issue;
  final bool saving;
  final Future<void> Function(Map<MusicRow, MusicRow?>) onChoose;
  final VoidCallback? onAccounts;

  @override
  State<_MobileVersionPicker> createState() => _MobileVersionPickerState();
}

class _MobileVersionPickerState extends State<_MobileVersionPicker> {
  final TextEditingController _search = TextEditingController();
  Timer? _debounce;
  int _request = 0;
  bool _loading = false;
  bool _online = false;
  String? _feedback;
  String? _playingKey;
  String? _confirmKey;
  List<MusicRow> _matches = const [];

  PlaylistSession get _s => widget.session;
  VersionIssue get _issue => widget.issue;
  MusicRow get _original => _issue.original;
  bool get _isGroup => _issue.members.length > 1;

  String get _term => _search.text.trim().isNotEmpty
      ? _search.text.trim()
      : [
          _original.title,
          _original.artist,
        ].where((part) => part.trim().isNotEmpty).join(' ');

  bool get _safeTerm =>
      _term.trim().isNotEmpty &&
      _term.length <= 100 &&
      !_term.contains(RegExp(r'://|[/\\][^ ]*[/\\]|[?#\x00-\x1f]'));

  @override
  void initState() {
    super.initState();
    if (!_isGroup) unawaited(_lookup());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _s.cancelSearch();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String _) {
    _s.cancelSearch();
    _request++;
    _debounce?.cancel();
    setState(() {
      _matches = const [];
      _loading = true;
      _online = false;
      _confirmKey = null;
      _feedback = null;
    });
    _debounce = Timer(const Duration(milliseconds: 180), _lookup);
  }

  Future<void> _lookup({bool online = false}) async {
    _debounce?.cancel();
    final ticket = ++_request;
    final text = _search.text;
    setState(() {
      _loading = true;
      _online = online;
      _feedback = null;
      _confirmKey = null;
    });
    try {
      if (online) {
        final stats = await _s.search(_term);
        if (!mounted || _request != ticket || !_s.active) return;
        _feedback = stats.failed > 0
            ? tr(
                context,
                '${stats.failed} 个平台未返回结果，稍后可重试',
                '${stats.failed} services did not respond. Try again later.',
              )
            : tr(context, '已搜索已连接的平台', 'Searched linked services');
      }
      final results = await _s.alternatives(_original, query: text);
      if (!mounted || _request != ticket || !_s.active) return;
      final suggested = _issue.suggested;
      _matches =
          suggested != null &&
              text.trim().isEmpty &&
              _s.problem(suggested) == null
          ? [suggested, ...results.where((r) => r.key != suggested.key)]
          : results;
    } catch (_) {
      if (mounted && _request == ticket) {
        _feedback = tr(context, '搜索失败，请重试', 'Search failed. Try again.');
      }
    } finally {
      if (mounted && _request == ticket) setState(() => _loading = false);
    }
  }

  Future<void> _preview(MusicRow row) async {
    if (_playingKey != null || !_s.active) return;
    setState(() => _playingKey = row.key);
    try {
      await _insertPreviewRow(_s, row);
      if (mounted && _s.active && _s.problem(row) == TrackConcern.denied) {
        _feedback = mobileTrackConcernLabel(context, TrackConcern.denied);
      }
    } catch (_) {
      if (mounted) {
        _feedback = tr(
          context,
          '暂时无法试听此版本',
          'This version could not play right now',
        );
      }
    } finally {
      if (mounted) setState(() => _playingKey = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final services = _s.searchable
        .map((source) => _mobilePlatformName(context, source.platform))
        .join(' / ');
    final options = _isGroup ? _issue.members : _matches;
    final sourceNote = _issue.concern == null
        ? ''
        : mobileTrackConcernLabel(context, _issue.concern!);
    final connection =
        _issue.concern == TrackConcern.disconnected &&
            _original is CloudMusicRow
        ? (_original as CloudMusicRow).source
        : _issue.choice?.targetSource;
    final service = connection?.platform;

    return ListView(
      key: const ValueKey('mobile-version-options'),
      padding: EdgeInsets.fromLTRB(pad, 12, pad, 16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: NeonRadius.card,
            border: Border.all(color: t.hairline, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Text(
                _original.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: NeonTypography.titleMedium(t),
              ),
              if (!_isGroup)
                Text(
                  [
                    _original.artist,
                    _mobileRowSourceName(context, _original),
                    sourceNote,
                  ].where((e) => e.isNotEmpty).join(' · '),
                  style: NeonTypography.bodySmall(t)
                      .copyWith(color: t.accentInk),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_isGroup)
                    NeonPillButton(
                      key: const ValueKey('mobile-keep-versions'),
                      label: tr(context, '分开保留', 'Keep separate'),
                      tone: NeonButtonTone.secondary,
                      compact: true,
                      onPressed:
                          widget.saving ||
                              !_issue.members.every((r) => _s.canChoose(r, r))
                          ? null
                          : () => unawaited(
                              widget.onChoose({
                                for (final m in _issue.members) m: m,
                              }),
                            ),
                    ),
                  if (!_isGroup && _issue.choice != null)
                    NeonPillButton(
                      label: tr(context, '恢复原样', 'Reset'),
                      tone: NeonButtonTone.secondary,
                      compact: true,
                      onPressed: widget.saving
                          ? null
                          : () => unawaited(widget.onChoose({_original: null})),
                    ),
                  if (!_isGroup &&
                      service is AccountPlatform &&
                      _s.playback != null &&
                      !_s.playback!.canPlay(connection!) &&
                      widget.onAccounts != null)
                    NeonPillButton(
                      label: tr(
                        context,
                        '检查 ${_mobilePlatformName(context, service)} 连接',
                        'Manage ${_mobilePlatformName(context, service)}',
                      ),
                      icon: Icons.link_rounded,
                      tone: NeonButtonTone.tonal,
                      compact: true,
                      onPressed: widget.onAccounts,
                    ),
                  if (!_isGroup &&
                      (_issue.concern == TrackConcern.denied ||
                          _issue.concern == TrackConcern.unavailable ||
                          _issue.concern == TrackConcern.recentFailure))
                    NeonPillButton(
                      label: tr(context, '重试播放原曲', 'Retry original'),
                      icon: Icons.replay_rounded,
                      tone: NeonButtonTone.secondary,
                      compact: true,
                      onPressed:
                          _playingKey != null ||
                              (_original is CloudMusicRow &&
                                  _s.playback?.canQueue(_original) != true)
                          ? null
                          : () => unawaited(_preview(_original)),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (!_isGroup) ...[
          const SizedBox(height: 12),
          NeonSearchField(
            controller: _search,
            hintText: _term.isEmpty
                ? tr(context, '输入歌名或歌手查找', 'Title or artist')
                : _term,
            loading: _loading && !_online,
            onChanged: _onSearchChanged,
            onSubmitted: (_) => unawaited(_lookup()),
            onClear: () => _onSearchChanged(''),
          ),
          if (services.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              spacing: 10,
              children: [
                Expanded(
                  child: Text(
                    tr(
                      context,
                      '仅发送关键词至 $services',
                      'Sends query to $services',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NeonTypography.bodySmall(t)
                        .copyWith(color: t.subtle),
                  ),
                ),
                NeonPillButton(
                  key: const ValueKey('mobile-online-versions'),
                  label: tr(context, '联网查找', 'Search online'),
                  icon: Icons.public_rounded,
                  tone: NeonButtonTone.tonal,
                  compact: true,
                  loading: _loading && _online,
                  onPressed: _loading || widget.saving || !_safeTerm
                      ? null
                      : () => unawaited(_lookup(online: true)),
                ),
              ],
            ),
          ],
        ],
        if (_feedback != null) ...[
          const SizedBox(height: 10),
          Text(_feedback!, style: NeonTypography.bodySmall(t)),
        ],
        const SizedBox(height: 12),
        if (_loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text(
                _online
                    ? tr(context, '正在联网查找候选版本…', 'Searching linked platforms…')
                    : tr(context, '正在检索本机与已载入曲目…', 'Searching loaded library…'),
                style: NeonTypography.bodySmall(t),
              ),
            ),
          )
        else if (options.isEmpty)
          NeonEmptyState(
            icon: Icons.find_in_page_outlined,
            title: tr(context, '没有匹配的版本', 'No matching copy found'),
            description: '',
          )
        else
          for (final row in options) ...[
            _buildCandidateCard(row),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildCandidateCard(MusicRow row) {
    final t = context.neon;
    final recommended = _issue.suggested?.key == row.key;
    final manual =
        _issue.needsReview ||
        (!_isGroup && versionMatchScore(_original, row) < 100);
    final saved = recommended && _issue.choice != null;
    final confirming = _confirmKey == row.key;
    final canSave =
        _s.canChoose(_original, row) &&
        !widget.saving &&
        (!_isGroup ||
            _issue.members.every((m) => m == row || _s.canChoose(m, row)));

    final meta = [
      row.artist,
      row.albumName,
      _mobileRowSourceName(context, row),
      if (row.lengthMs > 0) clockText(Duration(milliseconds: row.lengthMs)),
    ].where((e) => e.trim().isNotEmpty).join(' · ');

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: recommended ? t.activeRowFill : t.surface,
        borderRadius: NeonRadius.card,
        border: Border.all(
          color: recommended ? t.activeBorder : t.hairline,
          width: 0.85,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              _mobileRowOriginBadge(context, row, size: 22),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(
                      row.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: NeonTypography.bodyLarge(t),
                    ),
                    if (meta.isNotEmpty)
                      Text(
                        meta,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.bodySmall(t)
                            .copyWith(fontFeatures: NeonTypography.tabular),
                      ),
                    if (row is LocalMusicRow)
                      Text(
                        row.key,
                        textDirection: TextDirection.ltr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.labelSmall(t)
                            .copyWith(color: t.subtle),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (!saved && (recommended || manual || (!canSave && !widget.saving)))
            NeonStatusPill(
              label: !canSave && !widget.saving
                  ? tr(context, '请先连接该来源再选用', 'Connect this service first')
                  : manual
                  ? tr(
                      context,
                      '版本信息有差异，请核对后再确认',
                      'Details differ. Review before confirming.',
                    )
                  : tr(context, '建议保留', 'Suggested'),
              tone: !canSave && !widget.saving
                  ? NeonStatusTone.neutral
                  : manual
                  ? NeonStatusTone.warning
                  : NeonStatusTone.accent,
              compact: true,
            ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                NeonPillButton(
                  label: tr(context, '试听', 'Preview'),
                  icon: _playingKey == row.key
                      ? Icons.hourglass_top_rounded
                      : Icons.play_circle_outline_rounded,
                  tone: NeonButtonTone.secondary,
                  compact: true,
                  onPressed: _playingKey == null && _s.problem(row) == null
                      ? () => unawaited(_preview(row))
                      : null,
                ),
                NeonPillButton(
                  key: ValueKey('mobile-use-${row.key}'),
                  label: saved
                      ? tr(context, '已选用', 'Selected')
                      : confirming
                      ? tr(context, '确认关联', 'Confirm link')
                      : tr(context, '就听这版', 'Use this copy'),
                  tone: recommended || confirming
                      ? NeonButtonTone.primary
                      : NeonButtonTone.tonal,
                  compact: true,
                  onPressed: !canSave || saved
                      ? null
                      : () {
                          if (manual && !confirming) {
                            setState(() => _confirmKey = row.key);
                            return;
                          }
                          unawaited(
                            widget.onChoose({
                              for (final member in _issue.members)
                                if (member != row) member: row,
                            }),
                          );
                        },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
