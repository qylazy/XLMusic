import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'cloud_library.dart';
import 'cloud_playback.dart';
import 'collection_store.dart';
import 'design.dart';
import 'motion.dart';
import 'playback.dart';
import 'playlist_check_ui.dart';
import 'playlist_health.dart';
import 'playlist_rotation.dart';
import 'unified_music.dart';
import 'version_choice.dart';

void _notice(BuildContext context, String text, UpcomingEdit? edit) {
  final messenger = ScaffoldMessenger.of(context);
  final expired = tr(context, '队列已变化，无法撤销', 'The queue changed. Cannot undo.');
  final done = tr(context, '已恢复原队列', 'Queue restored');
  message(
    context,
    text,
    actionLabel: tr(context, '撤销', 'Undo'),
    onRetry: edit == null
        ? null
        : () async {
            final restored = await edit.undo();
            if (messenger.mounted) {
              messenger.showSnackBar(
                SnackBar(
                  content: Text(restored ? done : expired),
                  duration: const Duration(seconds: 2),
                ),
              );
            }
          },
  );
}

Future<void> tidyUpcoming(BuildContext context, CollectionStore store) async {
  final request = RotationRequest(store);
  final result = await request.tidyQueue();
  if (!context.mounted) return;
  final folded = result.result.folded;
  final count = result.result.order.length;
  final single = store.deck.mode == PlayMode.repeatOne;
  if (result.edit == null) {
    message(
      context,
      tr(context, '当前没有可调整的待播歌曲', 'No upcoming tracks to reorder right now'),
    );
    return;
  }
  final text = [
    tr(context, '已重排待播歌曲', 'Up next reordered'),
    if (folded > 0) tr(context, '已避开 $folded 首重复歌曲', '$folded repeats avoided'),
    if (count > 0 && !single) tr(context, '顺序播放', 'In order'),
    if (single) tr(context, '保留单曲循环', 'Repeat one kept'),
  ].join(' · ');
  _notice(context, text, result.edit);
}

/// Both actions operate on a frozen view of the current tab and filter.
class PlaylistActions extends StatefulWidget {
  const PlaylistActions({
    super.key,
    required this.store,
    required this.items,
    required this.label,
    this.cloud,
    this.playback,
    this.favorites = false,
    this.complete = true,
    this.compact = false,
    this.missing = 0,
    this.listValid,
    this.detail = false,
    this.onStarting,
  });
  final CollectionStore store;
  final List<MusicRow> Function() items;
  final String label;
  final CloudLibrary? cloud;
  final CloudPlayback? playback;
  final bool favorites, complete, compact;
  final bool detail;
  final bool Function()? listValid;
  final int missing;
  final VoidCallback? onStarting;
  @override
  State<PlaylistActions> createState() => _PlaylistActionsState();
}

class _PlaylistActionsState extends State<PlaylistActions> {
  PlaylistSession? _running;
  String t(String zh, String en) => tr(context, zh, en);
  PlaylistSession session() => PlaylistSession(
    widget.store,
    widget.items(),
    cloud: widget.cloud,
    playback: widget.playback,
    complete: widget.complete,
    listValid: widget.listValid,
    scope: widget.key,
  );

  @override
  void dispose() {
    _running?.close();
    super.dispose();
  }

  Future<void> _listen() async {
    if (_running != null) return;
    final s = session();
    widget.onStarting?.call();
    final request = RotationRequest(widget.store);
    final continuing = request.continuing;
    setState(() => _running = s);
    try {
      final watch = s.store.versions;
      await s.check();
      if (!mounted) return;
      if (!request.active || !s.active || !identical(watch, s.store.versions)) {
        message(
          context,
          t('播放或曲库已变化，请重新选择', 'Playback or library changed. Try again.'),
        );
        return;
      }
      final report = s.plan();
      final mix = await request.collection(s, report);
      if (!mounted) return;
      if (!request.active || !s.active) {
        message(
          context,
          t('播放或曲库已变化，请重新选择', 'Playback or library changed. Try again.'),
        );
        return;
      }
      final picks = [for (final i in mix.order) report.playable[i]];
      if (picks.isEmpty) {
        message(
          context,
          report.playable.isEmpty
              ? t(
                  '这批歌曲暂时无法加入队列，可以先检查歌单',
                  'No tracks can be queued. Check this list first.',
                )
              : t('这批歌曲都在播放或已插队', 'All these songs are playing or queued next'),
        );
        return;
      }
      final edit = await request.schedule(s, picks);
      if (!mounted) return;
      if (continuing && edit == null) {
        message(
          context,
          t('正在切歌，请稍后再试', 'The track is changing. Try again shortly.'),
        );
        return;
      }
      final count = picks.length;
      final folded =
          mix.folded +
          s.rows.length -
          report.playable.length -
          report.unavailable;
      final deck = s.store.deck;
      if (deck.tracks.length >= count &&
          musicRowOf(deck.tracks[deck.tracks.length - count])?.key ==
              picks.first.key &&
          musicRowOf(deck.tracks.last)?.key == picks.last.key) {
        s.store.markPass(
          count: count,
          recent: mix.recent,
          folded: folded,
          forgotten: mix.forgotten,
        );
      }
      final lead = continuing && deck.mode == PlayMode.repeatOne
          ? t('已安排 $count 首，保留单曲循环', 'Queued $count tracks. Repeat one kept')
          : continuing
          ? t('接着听 $count 首', 'Queued $count tracks next')
          : t('顺序听 $count 首', 'Playing $count in order');
      final details = [
        if (mix.recent > 0 && mix.recent < count)
          t(
            '近期听过的 ${mix.recent} 首排在后面',
            '${mix.recent} recent tracks moved back',
          )
        else if (mix.forgotten > 0)
          t('含 ${mix.forgotten} 首久未收听', '${mix.forgotten} older listens')
        else if (mix.skipped > 0)
          t(
            '常跳过的 ${mix.skipped} 首排在后面',
            '${mix.skipped} often skipped tracks moved back',
          ),
        if (folded > 0) t('已避开 $folded 首重复歌曲', '$folded repeats avoided'),
        if (report.unavailable > 0)
          t(
            '跳过 ${report.unavailable} 首不可用',
            '${report.unavailable} unavailable',
          ),
      ];
      _notice(context, [lead, ...details].join(' · '), edit);
    } finally {
      s.close();
      if (mounted) setState(() => _running = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.detail) return _buttons(context, double.infinity);
    // The detail pane shares its row with the back, refresh and play actions.
    // Size labels against the remaining space, including translated text.
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buttons(context, constraints.maxWidth),
    );
  }

  double _labelWidth(BuildContext context, String text, double size) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: size),
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  Widget _buttons(BuildContext context, double available) {
    final busy = _running != null;
    final width = MediaQuery.sizeOf(context).width;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final label = widget.favorites
        ? t('听遍收藏', 'Rediscover')
        : t('少播重复', 'Fewer repeats');
    final check = widget.favorites
        ? t('检查收藏', 'Check favorites')
        : t('检查歌单', 'Check playlist');
    final action = busy ? t('正在整理', 'Preparing') : label;
    // Allow for padding, icons and spacing in the two buttons.
    final actionWidth = available.isFinite
        ? _labelWidth(context, action, 13) + 60
        : 0;
    final small = width < 600 || available < actionWidth + 52;
    final narrow =
        small ||
        widget.compact ||
        (!widget.detail && width < 820 * scale) ||
        (available.isFinite &&
            available < actionWidth + _labelWidth(context, check, 14) + 64);
    final reason = !widget.complete
        ? t(
            '当前列表未完整载入，请先完成载入或重试',
            'Wait for all tracks to load or retry the failed source.',
          )
        : t(
            '先听最近少听的，疑似同版只播一次。保留正在听的歌和插队，替换后续队列并按顺序播放。单曲循环会保留。',
            'Play less recent tracks first, once per likely version. Replaces the upcoming queue in order, keeping the current song, Play Next and Repeat One.',
          );
    final enabled = !busy && widget.complete;
    final tooltip = widget.missing == 0
        ? check
        : '$check · ${t('${widget.missing} 首不在曲库中', '${widget.missing} missing from library')}';
    void inspect() => showPlaylistCheck(context, session(), widget.label);
    void listen() => unawaited(guard(context, _listen));
    final icon = busy
        ? SizedBox.square(
            dimension: 15,
            child: CircularProgressIndicator(
              color: context.palette.accentInk,
              strokeWidth: 2,
            ),
          )
        : const Icon(Icons.shuffle_rounded, size: 17);
    final checkIcon = Badge(
      isLabelVisible: widget.missing > 0,
      backgroundColor: context.palette.accent,
      child: const Icon(Icons.playlist_add_check_rounded, size: 20),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        if (narrow)
          IconButton(
            key: const ValueKey('check-list'),
            tooltip: tooltip,
            onPressed: busy ? null : inspect,
            icon: checkIcon,
          )
        else
          TextButton.icon(
            key: const ValueKey('check-list'),
            style: TextButton.styleFrom(foregroundColor: context.palette.muted),
            onPressed: busy ? null : inspect,
            icon: Tooltip(message: tooltip, child: checkIcon),
            label: Text(check),
          ),
        if (small)
          IconButton(
            key: const ValueKey('rotate-list'),
            tooltip: '$label · $reason',
            onPressed: enabled ? listen : null,
            icon: icon,
          )
        else
          Tooltip(
            message: reason,
            child: TactilePress(
              pressedScale: .97,
              child: OutlinedButton.icon(
                key: const ValueKey('rotate-list'),
                style: actionButtonStyle,
                onPressed: enabled ? listen : null,
                icon: icon,
                label: Text(action, style: const TextStyle(fontSize: 13)),
              ),
            ),
          ),
      ],
    );
  }
}
