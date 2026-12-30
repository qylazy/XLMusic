part of 'playlist_check_ui.dart';

Future<void> _insertVersion(PlaylistSession s, MusicRow row) async {
  if (!s.active) return;
  final player = s.playback;
  if (player != null) {
    await player.insertAndPlay(row, limit: 10000);
  } else if (row is LocalMusicRow) {
    await s.store.deck.insertAndPlay(row.track, limit: 10000);
  }
}

class _PreviewButton extends StatelessWidget {
  const _PreviewButton({required this.session, required this.row});
  final PlaylistSession session;
  final MusicRow row;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr(context, '插入队列并播放', 'Insert and play'),
    onPressed: () => guard(context, () => _insertVersion(session, row)),
    icon: Icon(
      Icons.play_circle_outline_rounded,
      size: 22,
      color: context.palette.accentInk,
    ),
  );
}

class _ChooseVersion extends StatefulWidget {
  const _ChooseVersion({
    required this.session,
    required this.issue,
    required this.onChoose,
    required this.saving,
  });
  final PlaylistSession session;
  final VersionIssue issue;
  final Future<void> Function(Map<MusicRow, MusicRow?>) onChoose;
  final bool saving;
  @override
  State<_ChooseVersion> createState() => _ChooseVersionState();
}

class _ChooseVersionState extends State<_ChooseVersion> {
  final _text = TextEditingController();
  Timer? _typing;
  int _request = 0;
  bool _loading = false;
  bool _online = false;
  String? _feedback;
  String? _playing;
  String? _confirm;
  List<MusicRow> _matches = [];
  PlaylistSession get s => widget.session;
  VersionIssue get issue => widget.issue;
  MusicRow get original => issue.original;
  bool get group => issue.members.length > 1;
  String t(String zh, String en) => tr(context, zh, en);

  @override
  void initState() {
    super.initState();
    if (!group) unawaited(_lookup());
  }

  @override
  void dispose() {
    _typing?.cancel();
    s.cancelSearch();
    _text.dispose();
    super.dispose();
  }

  String get _term => _text.text.trim().isNotEmpty
      ? _text.text.trim()
      : [
          original.title,
          original.artist,
        ].where((t) => t.trim().isNotEmpty).join(' ');
  bool get _safeTerm =>
      _term.trim().isNotEmpty &&
      _term.length <= 100 &&
      !_term.contains(RegExp(r'://|[/\\][^ ]*[/\\]|[?#\x00-\x1f]'));

  void _change() {
    s.cancelSearch();
    _request++;
    _typing?.cancel();
    setState(() {
      _matches = [];
      _loading = true;
      _online = false;
      _confirm = null;
      _feedback = null;
    });
    _typing = Timer(const Duration(milliseconds: 180), _lookup);
  }

  Future<void> _lookup({bool online = false}) async {
    _typing?.cancel();
    final request = ++_request;
    final text = _text.text;
    setState(() {
      _loading = true;
      _online = online;
      _feedback = null;
      _confirm = null;
    });
    try {
      if (online) {
        final stats = await s.search(_term);
        if (!mounted || _request != request || !s.active) return;
        if (stats.failed > 0) {
          _feedback = t(
            '${stats.failed} 个平台未返回结果，稍后可重试',
            '${stats.failed} services could not respond. Try again later.',
          );
        } else {
          _feedback = t('已搜索连接的平台', 'Linked services searched');
        }
      }
      final results = await s.alternatives(original, query: text);
      if (!mounted || _request != request || !s.active) return;
      final picked = issue.suggested;
      _matches =
          picked != null && text.trim().isEmpty && s.problem(picked) == null
          ? [picked, ...results.where((r) => r.key != picked.key)]
          : results;
    } catch (_) {
      if (!mounted || _request != request) return;
      _feedback = t('搜索失败，请重试', 'Search failed. Try again.');
    } finally {
      if (mounted && _request == request) setState(() => _loading = false);
    }
  }

  Future<void> _play(MusicRow row) async {
    if (_playing != null || !s.active) return;
    setState(() => _playing = row.key);
    try {
      await _insertVersion(s, row);
      if (mounted && s.active && s.problem(row) == TrackConcern.denied) {
        _feedback = _reason(context, TrackConcern.denied);
      }
    } catch (_) {
      if (mounted) _feedback = t('暂时无法播放此版本', 'This version could not play');
    } finally {
      if (mounted) setState(() => _playing = null);
    }
  }

  Future<void> _connections(AccountPlatform target) async {
    final accounts = s.playback?.accounts;
    if (accounts == null) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: ctx.palette.panel,
        insetPadding: const EdgeInsets.all(18),
        child: SizedBox(
          width: 840,
          height: 690,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _platform(ctx, target),
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                      tooltip: tr(ctx, '关闭', 'Close'),
                    ),
                  ],
                ),
                Expanded(
                  child: account_ui.AccountPage(
                    controller: accounts,
                    cloudPlayback: s.playback,
                    initialPlatform: target,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final services = s.searchable
        .map((s) => _platform(context, s.platform))
        .join(' / ');
    final options = group ? issue.members : _matches;
    final label = group
        ? t(
            '选择一个版本用于整张列表播放，也可以保留所有版本。',
            'Choose one copy for list playback, or keep all versions.',
          )
        : t(
            '先找本机和已载入的歌曲。联网时只搜索下方歌名和歌手。',
            'Search the loaded library first. Online search sends the displayed terms only.',
          );
    final sourceNote = issue.concern == null
        ? ''
        : _reason(context, issue.concern!);
    final connection =
        issue.concern == TrackConcern.disconnected && original is CloudMusicRow
        ? (original as CloudMusicRow).source
        : issue.choice?.targetSource;
    final service = connection?.platform;
    final padding = narrow ? 12.0 : 24.0;
    return ListView(
      key: const ValueKey('version-options'),
      padding: EdgeInsets.fromLTRB(padding, 14, padding, 16),
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Text(
                original.title,
                style: TextStyle(
                  color: p.ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (group)
              TextButton(
                key: const ValueKey('keep-versions'),
                onPressed:
                    widget.saving ||
                        !issue.members.every((r) => s.canChoose(r, r))
                    ? null
                    : () => widget.onChoose({
                        for (final member in issue.members) member: member,
                      }),
                child: Text(t('分开保留', 'Keep separate')),
              ),
            if (!group && issue.choice != null)
              TextButton(
                onPressed: widget.saving
                    ? null
                    : () => widget.onChoose({original: null}),
                child: Text(t('恢复原样', 'Reset')),
              ),
          ],
        ),
        if (!group)
          Text(
            [
              original.artist,
              _source(context, original),
              sourceNote,
            ].where((e) => e.isNotEmpty).join(' · '),
            style: TextStyle(fontSize: 13, color: p.accentInk),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        const SizedBox(height: 6),
        Text(
          label,
          style: TextStyle(color: p.muted, fontSize: 13, height: 1.5),
        ),
        if (!group) ...[
          if (service is AccountPlatform &&
              s.playback != null &&
              !s.playback!.canPlay(connection!))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _connections(service),
                icon: const Icon(Icons.link_rounded, size: 17),
                label: Text(
                  t(
                    '检查 ${_platform(context, service)} 连接',
                    'Manage ${_platform(context, service)}',
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Row(
            spacing: 7,
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  key: const ValueKey('search-versions'),
                  style: const TextStyle(fontSize: 14),
                  onChanged: (_) => _change(),
                  onSubmitted: (_) => _lookup(),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    hintText: _term.isEmpty
                        ? t('歌名或歌手', 'Title or artist')
                        : _term,
                    suffixIcon: _text.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: t('清空', 'Clear'),
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _text.clear();
                              _change();
                            },
                          ),
                  ),
                ),
              ),
              if (services.isNotEmpty)
                Tooltip(
                  message: t(
                    '向 $services 发送「$_term」',
                    'Search $services for “$_term”',
                  ),
                  child: OutlinedButton(
                    key: const ValueKey('online-versions'),
                    onPressed: _loading || widget.saving || !_safeTerm
                        ? null
                        : () => _lookup(online: true),
                    child: Text(t('联网查找', 'Search online')),
                  ),
                ),
            ],
          ),
          if (services.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                services,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ),
          if (issue.concern == TrackConcern.denied ||
              issue.concern == TrackConcern.unavailable ||
              issue.concern == TrackConcern.recentFailure)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed:
                    _playing != null ||
                        (original is CloudMusicRow &&
                            s.playback?.canQueue(original) != true)
                    ? null
                    : () => _play(original),
                icon: const Icon(Icons.replay_rounded, size: 16),
                label: Text(t('重试播放原曲', 'Retry original playback')),
              ),
            ),
        ],
        const SizedBox(height: 12),
        if (_loading)
          InlineBusyIndicator(
            label: _online
                ? t('正在联网查找', 'Searching online')
                : t('查找中', 'Searching'),
          )
        else if (_feedback != null)
          Text(_feedback!, style: TextStyle(color: p.muted, fontSize: 12.5)),
        if (!_loading && options.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 38, horizontal: 12),
            child: Text(
              t(
                '暂时没有匹配版本。试试更短的歌名，或先把文件重新导入本地曲库。',
                'No matching copy. Try a shorter title or reimport the file into your library.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(color: p.muted, fontSize: 14, height: 1.6),
            ),
          ),
        for (final row in options) ...[
          _option(row, narrow),
          Divider(height: 1, color: p.line),
        ],
      ],
    );
  }

  Widget _option(MusicRow row, bool narrow) {
    final p = context.palette;
    final recommended = issue.suggested?.key == row.key;
    final manual =
        issue.needsReview || !group && versionMatchScore(original, row) < 100;
    final saved = recommended && issue.choice != null;
    final confirm = _confirm == row.key;
    final canSave =
        s.canChoose(original, row) &&
        !widget.saving &&
        (!group || issue.members.every((m) => m == row || s.canChoose(m, row)));
    final choose = FilledButton(
      key: ValueKey('use-${row.key}'),
      style: FilledButton.styleFrom(
        backgroundColor: recommended || confirm ? p.accent : p.panelMuted,
        foregroundColor: recommended || confirm ? p.onAccent : p.ink,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        minimumSize: const Size(0, 36),
      ),
      onPressed: !canSave || saved
          ? null
          : () {
              if (manual && !confirm) {
                setState(() => _confirm = row.key);
                return;
              }
              widget.onChoose({
                for (final member in issue.members)
                  if (member != row) member: row,
              });
            },
      child: Text(
        saved
            ? t('已选用', 'Selected')
            : confirm
            ? t('确认关联', 'Confirm link')
            : t('就听这版', 'Use this copy'),
      ),
    );
    final play = IconButton(
      tooltip: t('插入队列并播放', 'Insert and play'),
      onPressed: _playing == null && s.problem(row) == null
          ? () => _play(row)
          : null,
      icon: Icon(
        _playing == row.key
            ? Icons.hourglass_top_rounded
            : Icons.play_circle_outline_rounded,
        size: 23,
        color: p.accentInk,
      ),
    );
    final details = [
      row.artist,
      row.albumName,
      _source(context, row),
      if (row.lengthMs > 0) clockText(Duration(milliseconds: row.lengthMs)),
    ].where((e) => e.isNotEmpty).join(' · ');
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          row.title,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: p.ink,
            fontSize: 14,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 3),
        Text(
          details,
          style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.4),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (row is LocalMusicRow)
          Tooltip(
            message: row.key,
            child: Text(
              row.key,
              textDirection: TextDirection.ltr,
              style: TextStyle(fontSize: 11.5, color: p.subtle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (!saved && (recommended || manual || !canSave && !widget.saving))
          Text(
            !canSave && !widget.saving
                ? t('连接来源后再选择', 'Connect the service first')
                : manual
                ? t(
                    '版本信息有差异，请核对后再确认',
                    'Different or incomplete details. Check before confirming.',
                  )
                : t('建议保留', 'Suggested'),
            style: TextStyle(color: p.accentInk, fontSize: 12),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 10,
            children: [
              AccountPlatformIcon(
                platform: row is CloudMusicRow ? row.source.platform : null,
                size: 22,
              ),
              Expanded(child: info),
              if (!narrow) ...[play, choose],
            ],
          ),
          if (narrow)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [play, choose],
            ),
        ],
      ),
    );
  }
}
