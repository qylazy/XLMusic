import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'account_page.dart' as account_ui;
import 'account_ui.dart';
import 'accounts.dart';
import 'app_language.dart';
import 'design.dart';
import 'motion.dart';
import 'playlist_health.dart';
import 'playlist_match.dart';
import 'unified_music.dart';
import 'version_choice.dart';

part 'playlist_choice_ui.dart';

Future<void> showPlaylistCheck(
  BuildContext context,
  PlaylistSession session,
  String label, {
  bool single = false,
}) => showDialog<void>(
  context: context,
  builder: (_) => _CheckWindow(session, label, single),
);

String _platform(BuildContext context, MusicPlatform? source) {
  if (source == null) return tr(context, '本机', 'Local');
  return localizedPlatformName(context, source);
}

String _source(BuildContext context, MusicRow row) =>
    _platform(context, row is CloudMusicRow ? row.source.platform : null);

String _reason(BuildContext context, TrackConcern issue) => switch (issue) {
  TrackConcern.outsideLibrary => tr(
    context,
    '文件不在曲库中',
    'File outside the library',
  ),
  TrackConcern.unreadable => tr(
    context,
    '文件缺失、为空或无法访问',
    'File missing, empty or inaccessible',
  ),
  TrackConcern.external => tr(
    context,
    '需到原平台播放',
    'Play on the original service',
  ),
  TrackConcern.disconnected => tr(
    context,
    '请检查平台连接或重新登录',
    'Check connection or sign in again',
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
    '上次选的版本暂不可用',
    'Your selected version is unavailable',
  ),
};

class _CheckWindow extends StatefulWidget {
  const _CheckWindow(this.session, this.label, this.single);
  final bool single;
  final PlaylistSession session;
  final String label;
  @override
  State<_CheckWindow> createState() => _CheckWindowState();
}

class _CheckWindowState extends State<_CheckWindow> {
  PlaylistSession get session => widget.session;
  PlaylistReport? _report;
  VersionIssue? _detail;
  int _tab = 0;
  int _done = 0, _total = 0;
  bool _saving = false, _batch = false;
  List<VersionIssue> _repairs = const [];
  List<VersionIssue> _folds = const [];
  String? _notice;
  Map<String, VersionChoice?>? _undo;
  Map<String, VersionChoice>? _edited;
  String t(String zh, String en) => tr(context, zh, en);
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    session.cloud?.addListener(_observe);
    session.store.addListener(_observe);
    session.playback?.accounts.addListener(_observe);
    unawaited(_scan());
  }

  void _observe() {
    if (mounted && !session.active) setState(() {});
  }

  Future<void> _scan() async {
    setState(() {
      _report = null;
      _detail = null;
      _done = _total = 0;
      _notice = null;
      _batch = false;
    });
    session.resetChecks();
    await session.check(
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

  @override
  void dispose() {
    session.cloud?.removeListener(_observe);
    session.store.removeListener(_observe);
    session.playback?.accounts.removeListener(_observe);
    session.close();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _refresh({int? prefer}) async {
    final result = await session.scanReport();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _report = result;
      _detail = null;
      _batch = false;
      if (result == null) {
        session.close();
        return;
      }
      _repairs = session.complete
          ? result.attention
                .where(
                  (e) =>
                      e.choice == null &&
                      e.suggested != null &&
                      session.canChoose(e.original, e.suggested!),
                )
                .toList()
          : const [];
      _folds = session.complete
          ? result.duplicates
                .where(
                  (issue) =>
                      issue.suggested != null &&
                      !issue.needsReview &&
                      issue.members.every(
                        (r) =>
                            r == issue.suggested ||
                            session.canChoose(r, issue.suggested!),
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

  List<List<VersionIssue>> get _sections => [
    _report!.attention,
    _report!.duplicates,
    _report!.saved,
  ];

  Future<void> _write(Map<MusicRow, MusicRow?> edits) async {
    if (_saving || !session.active) return;
    final before = session.store.versions;
    final old = <String, VersionChoice?>{};
    for (final row in edits.keys) {
      final id = savedRowId(row, session.ownerOf);
      if (id != null) old[id] = before[id];
    }
    await _change(() => session.commit(edits, before), () {
      _undo = old;
      _edited = session.store.versions;
      _notice = edits.values.every((r) => r == null)
          ? t('已恢复原来的播放方式', 'Original playback restored')
          : t('已记住，下次播放整张列表时生效', 'Saved for the next time you play this list');
    });
  }

  Future<void> _revert() => _change(
    () => session.store.updateVersions(
      _edited!,
      _undo!,
      active: () => session.active,
    ),
    () {
      _undo = null;
      _notice = t('已撤销上次整理', 'Last change undone');
    },
  );

  Future<void> _change(
    Future<bool> Function() work,
    VoidCallback success,
  ) async {
    if (_saving) return;
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await work();
    } catch (_) {
      // Keep raw file paths and provider details out of the dialog.
    }
    if (!mounted) return;
    if (!saved) {
      _notice = t(
        '未能保存，已重新核对可用版本',
        'Could not save. Available versions rechecked.',
      );
      _undo = null;
      await _refresh(prefer: _tab);
      return;
    }
    success();
    await _refresh(prefer: _tab);
  }

  void _back() {
    if (_saving) return;
    session.cancelSearch();
    setState(() {
      _detail = null;
      _batch = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 620 || size.height < 535;
    final valid = session.active;
    final report = _report;
    final detail = valid ? _detail : null;
    final sub = detail != null || _batch && valid;
    final total = session.rows.length;
    final title = detail != null
        ? t('选择版本', 'Choose a version')
        : _batch
        ? t('确认整理', 'Review changes')
        : t('歌单体检', 'Playlist check');
    final changes = session.changes;
    final status = !session.complete
        ? t(
            '仅检查已载入的 $total 首，完整列表请先刷新',
            'Only $total loaded tracks checked. Refresh for the full list.',
          )
        : [
            t('共 $total 首', '$total tracks'),
            if (changes != null && _notice == null && !sub)
              if (changes.added == 0 && changes.gone == 0)
                t('与上次检查一致', 'No changes')
              else ...[
                if (changes.added > 0)
                  t('新增 ${changes.added} 项', '${changes.added} new'),
                if (changes.gone > 0)
                  t('减少 ${changes.gone} 项', '${changes.gone} cleared'),
              ],
          ].join(' · ');
    final isEmpty = report != null && _sections.every((s) => s.isEmpty);
    final count = report == null ? 2 : _shown.length;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = isEmpty
        ? 344.0
        : detail != null && detail.members.length == 1
        ? 552.0
        : (detail == null
                  ? 252.0 + count * (size.width < 600 ? 110 : 88) * scale
                  : 252.0 +
                        detail.members.length *
                            (size.width < 600 ? 148 : 103) *
                            scale)
              .clamp(354.0, 668.0);
    return Dialog(
      key: const ValueKey('playlist-check-window'),
      insetPadding: EdgeInsets.all(compact ? 10 : 26),
      backgroundColor: p.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: p.line),
      ),
      child: AnimatedContainer(
        curve: Motion.easeOut,
        duration: Motion.duration(context, Motion.normal),
        width: 756,
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 12 : 24,
                compact ? 8 : 18,
                12,
                compact ? 8 : 16,
              ),
              child: Row(
                spacing: 10,
                children: [
                  if (sub)
                    IconButton(
                      onPressed: _saving ? null : _back,
                      tooltip: t('返回', 'Back'),
                      icon: const Icon(Icons.arrow_back_rounded, size: 20),
                    )
                  else if (!compact)
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: p.accentSoft,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        Icons.playlist_add_check_rounded,
                        size: 25,
                        color: p.accentInk,
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: p.ink,
                            fontSize: compact ? 17 : 20,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (valid)
                          Text(
                            '${widget.label}  ·  $status',
                            style: TextStyle(color: p.muted, fontSize: 12.5),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  if (!sub && report != null && valid)
                    IconButton(
                      onPressed: _saving ? null : _scan,
                      tooltip: t('重新检查', 'Check again'),
                      icon: const Icon(Icons.refresh_rounded, size: 19),
                    ),
                  IconButton(
                    tooltip: t('关闭', 'Close'),
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.line),
            Expanded(
              child: !valid
                  ? _center(
                      Icons.sync_rounded,
                      t('曲库或账号已更改', 'Library or account changed'),
                      t('请关闭后重新检查。', 'Close this window and check again.'),
                    )
                  : report == null
                  ? _progress()
                  : detail != null
                  ? _ChooseVersion(
                      session: session,
                      issue: detail,
                      onChoose: _write,
                      saving: _saving,
                    )
                  : isEmpty
                  ? _center(
                      Icons.check_circle_outline_rounded,
                      t('未发现需要处理的问题', 'No issues found'),
                      t(
                        '没有发现失效标记或疑似重复。平台播放权限会在播放时确认。',
                        'No unavailable flags or likely duplicates. Streaming access is checked at playback.',
                      ),
                    )
                  : _overview(report, compact),
            ),
            if (valid && report != null && (!isEmpty || _notice != null))
              _footer(compact),
          ],
        ),
      ),
    );
  }

  Widget _center(IconData icon, String label, String note) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: context.palette.accentInk, size: 40),
          const SizedBox(height: 12),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 17,
              color: context.palette.ink,
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 410),
            child: Text(
              note,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.palette.muted,
                height: 1.5,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _progress() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _total > 0
                ? t(
                    '正在检查本机文件  $_done / $_total',
                    'Checking local files  $_done / $_total',
                  )
                : t('正在核对曲目', 'Checking tracks'),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: 268,
            child: LinearProgressIndicator(
              value: _total == 0 ? null : _done / _total,
            ),
          ),
        ],
      ),
    ),
  );

  List<VersionIssue> get _shown => _batch
      ? _tab == 0
            ? _repairs
            : _folds
      : _sections[_tab];

  Widget _overview(PlaylistReport report, bool compact) {
    final p = context.palette;
    final items = _shown;
    final labels = [
      t('待处理', 'To review'),
      t('疑似重复', 'Duplicates'),
      t('已选择', 'Saved'),
    ];
    final note = _batch && _tab == 0
        ? t(
            '请核对每首歌的替代版本。确认后用于整张列表播放，原曲会保留。',
            'Check each replacement before applying it to list playback. Originals stay intact.',
          )
        : _batch
        ? t(
            '以下各组将按建议只播一个版本。原歌单、收藏和文件都不会删除。',
            'Keep the suggested version of each group for playback. All originals stay intact.',
          )
        : switch (_tab) {
            0 when _repairs.isNotEmpty => t(
              '${_repairs.length} 首找到了相近版本，核对后即可使用。播放权限会在播放时确认。',
              'Found close copies for ${_repairs.length} tracks. Review before using. Access is checked at playback.',
            ),
            0 => t(
              '可从本机或已连接的平台找回歌曲。播放权限会在播放时确认。',
              'Find another copy in your library or linked services. Playback access is checked on demand.',
            ),
            1 => t(
              '歌名和歌手相同，确认后才合并播放。缺少时长的版本需单独核对。',
              'Same title and credits. Copies without a duration need separate review.',
            ),
            _ => t(
              '这些选择用于整张列表播放。点播原曲仍可听原版。',
              'Choices apply to full-list playback. You can still select an original directly.',
            ),
          };
    final pad = compact ? 14.0 : 24.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            pad,
            compact ? 8 : 14,
            pad,
            compact ? 6 : 12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_batch)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 5,
                    children: [
                      for (final (i, section) in _sections.indexed)
                        Semantics(
                          selected: i == _tab,
                          button: true,
                          child: InkWell(
                            key: ValueKey('check-tab-$i'),
                            onTap: _saving
                                ? null
                                : () {
                                    if (_scroll.hasClients) _scroll.jumpTo(0);
                                    setState(() => _tab = i);
                                  },
                            borderRadius: BorderRadius.circular(11),
                            child: AnimatedContainer(
                              duration: Motion.duration(context, Motion.menu),
                              curve: Motion.easeOut,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(11),
                                color: i == _tab
                                    ? p.accentSoft
                                    : Colors.transparent,
                              ),
                              child: Text(
                                '${labels[i]}  ${section.length}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: i == _tab ? p.accentInk : p.muted,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (!_batch) const SizedBox(height: 8),
              Text(
                note,
                maxLines: compact ? 2 : 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.45),
              ),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? _center(
                  Icons.done_rounded,
                  t('这里没有项目', 'Nothing here'),
                  t(
                    '可切换分类查看其他检查结果。',
                    'Choose a different tab to review other results.',
                  ),
                )
              : Scrollbar(
                  controller: _scroll,
                  child: ListView.separated(
                    controller: _scroll,
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    itemCount: items.length,
                    itemBuilder: (context, i) => _issue(items[i], compact),
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: p.line),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _issue(VersionIssue issue, bool compact) {
    final row = issue.original;
    final p = context.palette;
    final suggested = issue.suggested;
    final problem = issue.concern;
    final duplicate = issue.members.length > 1;
    final sources = issue.members
        .map((m) => _source(context, m))
        .toSet()
        .join('、');
    final subtitle = [
      if (issue.newIssue) t('新增', 'New'),
      if (row.artist.isNotEmpty) row.artist,
      if (problem != null || issue.choice != null) _source(context, row),
      if (duplicate)
        t('${issue.members.length} 个版本', '${issue.members.length} copies'),
      if (duplicate) sources,
    ].join(' · ');
    final detail = problem != null && suggested == null
        ? _reason(context, problem)
        : issue.choice?.separate == true
        ? t('分开保留', 'Keep separate')
        : issue.needsReview
        ? t('缺少时长，请试听核对', 'Missing duration. Listen and compare.')
        : suggested == null
        ? ''
        : [
            if (problem != null && !_batch) _reason(context, problem),
            duplicate ? t('建议保留', 'Suggested') : t('播放版本', 'Play instead'),
            if (suggested.title != row.title) suggested.title,
            _source(context, suggested),
            if (row.artist != suggested.artist) suggested.artist,
            if (suggested.albumName.isNotEmpty) suggested.albumName,
            if (suggested.lengthMs > 0)
              clockText(Duration(milliseconds: suggested.lengthMs)),
          ].join(' · ');
    final color = problem != null ? p.accentInk : p.muted;
    final icon = problem != null
        ? Icons.info_outline_rounded
        : duplicate
        ? Icons.layers_outlined
        : Icons.check_circle_outline_rounded;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        spacing: 12,
        children: [
          if (!compact)
            DecoratedBox(
              decoration: BoxDecoration(
                color: problem != null ? p.accentSoft : p.panelMuted,
                borderRadius: BorderRadius.circular(11),
              ),
              child: SizedBox.square(
                dimension: 38,
                child: Icon(icon, size: 20, color: color),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.title,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  subtitle,
                  style: TextStyle(color: p.muted, fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: TextStyle(color: color, fontSize: 12.5),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (_batch && suggested != null)
            _PreviewButton(session: session, row: suggested)
          else if (!_batch)
            if (issue.choice != null && problem == null)
              TextButton(
                onPressed: _saving ? null : () => _write({row: null}),
                child: Text(t('恢复原样', 'Reset')),
              )
            else
              OutlinedButton(
                key: ValueKey('inspect-${row.key}'),
                onPressed: _saving
                    ? null
                    : () => setState(() {
                        _detail = issue;
                        _notice = null;
                      }),
                child: Text(
                  duplicate || suggested != null
                      ? t('对比版本', 'Compare')
                      : t('找版本', 'Find a copy'),
                ),
              ),
        ],
      ),
    );
  }

  Widget _footer(bool compact) {
    final p = context.palette;
    final repairing = _tab == 0 && _repairs.isNotEmpty;
    final folding =
        _detail == null && (repairing || _tab == 1 && _folds.isNotEmpty);
    final note =
        _notice ??
        t(
          '选择只保存在本机，不修改原歌单。',
          'Saved on this device. Your playlists stay intact.',
        );
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.line)),
        color: p.panelMuted.withValues(alpha: .38),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 22,
        vertical: compact ? 6 : 12,
      ),
      child: Row(
        spacing: 6,
        children: [
          Expanded(
            child: Text(
              note,
              style: TextStyle(fontSize: 12.5, color: p.muted),
              maxLines: compact ? 3 : 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_notice != null && _undo != null)
            TextButton(
              onPressed: _saving ? null : _revert,
              child: Text(t('撤销', 'Undo')),
            ),
          if (folding)
            FilledButton(
              key: const ValueKey('batch-versions'),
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
                        _write({
                          for (final issue in _shown)
                            for (final member in issue.members)
                              if (member != issue.suggested)
                                member: issue.suggested,
                        });
                      }
                    },
              child: Text(
                repairing
                    ? _batch
                          ? t('确认使用', 'Use copies')
                          : t(
                              '核对 ${_repairs.length} 首',
                              'Review ${_repairs.length}',
                            )
                    : _batch
                    ? t('确认合并播放', 'Confirm')
                    : t('批量整理', 'Review all'),
              ),
            ),
          if (!_batch && _detail == null && !folding)
            OutlinedButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: Text(t('完成', 'Done')),
            ),
        ],
      ),
    );
  }
}
