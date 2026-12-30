import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

import 'account_ui.dart';
import 'accounts.dart' hide AccountPage;
import 'cloud_collection_art.dart';
import 'cloud_library.dart';
import 'design.dart';
import 'motion.dart';
import 'music_row_ui.dart';
import 'playlist_order.dart';
import 'plugin_features.dart';

export 'cloud_collection_art.dart';

/// Top-level view mode inside the Playlists section when one or more online
/// account sources are connected.
enum PlaylistViewMode {
  cloudPlaylists(CloudSection.playlists),
  daily(CloudSection.daily),
  recommendations(CloudSection.recommendations),
  local(null);

  const PlaylistViewMode(this.section);
  final CloudSection? section;
  String get extensionId => section?.name ?? 'local';
}

final RegExp _sensitiveCloudErrorPattern = RegExp(
  r'(set-cookie|cookie\s*(?:=|%3d)|authorization\s*:|bearer\s+\S+|'
  r'session[_-]?id|session[_-]?key|access_?token|refresh_?token|'
  r'client_secret|password|https?://[^\s]*[?#]|'
  r'SocketException|HttpException|HandshakeException|FormatException|'
  r'ClientException|PlatformException|StackTrace|\bException:|#0\s+)',
  caseSensitive: false,
);

/// Returns a safe, user-facing Chinese error message for cloud playback or
/// isolated-website actions without leaking tokens, cookies, or stack traces.
String sanitizeCloudActionError(
  Object error, {
  String fallback = '操作未完成，请稍后重试',
}) {
  if (error is AccountException) {
    final trimmed = error.message.trim();
    if (trimmed.isNotEmpty && !_sensitiveCloudErrorPattern.hasMatch(trimmed)) {
      return trimmed;
    }
    return switch (error.code) {
      AccountErrorCode.noDevice => appLanguage.value.text(
        '未检测到可用的 Spotify 播放设备，请先打开 Spotify 后重试',
        'Open Spotify on a playback device and try again.',
      ),
      AccountErrorCode.unauthorized => appLanguage.value.text(
        '当前平台登录状态已失效，请重新授权',
        'Session expired. Sign in again.',
      ),
      AccountErrorCode.busy => appLanguage.value.text(
        '当前平台正在处理另一项请求，请稍后重试',
        'Another request is in progress. Try again shortly.',
      ),
      AccountErrorCode.rateLimited => appLanguage.value.text(
        '平台请求过于频繁，请稍后重试',
        'Too many requests. Try again later.',
      ),
      AccountErrorCode.webClosed => appLanguage.value.text(
        '官方隔离窗口尚未打开或已关闭，请先打开官网页面',
        'Open the website in the isolated window first.',
      ),
      AccountErrorCode.cancelled => appLanguage.value.text('操作已取消', 'Canceled'),
      _ => fallback,
    };
  }
  return fallback;
}

/// Whether [source] can invoke real playback control (`accounts.play`) via
/// MusicKit or Spotify Connect. Read-only platforms and isolated-website
/// sources always resolve to `false`.
bool canCloudSourceControlPlayback(
  AccountController accounts,
  CloudSource source,
) {
  if (source.web || source.platform is! AccountPlatform) return false;
  final state = accounts.state(source.account);
  return state.installed &&
      state.enabled &&
      state.authorized &&
      state.capabilities.canControlPlayback;
}

class PlaylistViewModeBar extends StatefulWidget {
  const PlaylistViewModeBar({
    required this.mode,
    required this.modes,
    required this.localCount,
    required this.compact,
    required this.onSelect,
    required this.order,
    super.key,
  });

  final PlaylistViewMode mode;
  final List<PlaylistViewMode> modes;
  final int localCount;
  final bool compact;
  final ValueChanged<PlaylistViewMode> onSelect;
  final PlaylistOrder order;

  @override
  State<PlaylistViewModeBar> createState() => _PlaylistViewModeBarState();
}

class _PlaylistViewModeBarState extends State<PlaylistViewModeBar> {
  PlaylistViewMode? _hovered;

  void _hover(PlaylistViewMode mode, bool active) {
    if (active && _hovered != mode) {
      setState(() => _hovered = mode);
    } else if (!active && _hovered == mode) {
      setState(() => _hovered = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final modes = widget.modes;
    final overrides = {
      for (final item in PluginFeatures.of(
        context,
      ).compose('playlistTabs', modes.map((mode) => mode.extensionId)))
        item.id: item,
    };
    final highlighted = modes.contains(_hovered) ? _hovered! : widget.mode;
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final textStyle = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontSize: widget.compact ? 12 : 12.5,
        fontWeight: FontWeight.w600,
      ),
    );
    final pad = widget.compact ? 10.0 : 14.0;
    final iconSize = widget.compact ? 14.0 : 15.0;
    final height = widget.compact ? 34.0 : 40.0;
    var width = 0.0;
    Rect? indicator;
    final buttons = <Widget>[];
    for (final item in modes) {
      final (id, defaultLabel, defaultIcon) = switch (item) {
        PlaylistViewMode.cloudPlaylists => (
          'cloud',
          tr(context, '个人歌单', 'My playlists'),
          Icons.queue_music_rounded,
        ),
        PlaylistViewMode.daily => (
          'daily',
          tr(context, '每日推荐', 'Daily picks'),
          Icons.calendar_today_rounded,
        ),
        PlaylistViewMode.recommendations => (
          'recommendations',
          tr(context, '推荐歌单', 'Featured playlists'),
          Icons.auto_awesome_rounded,
        ),
        PlaylistViewMode.local => (
          'local',
          tr(context, '本地歌单', 'Local playlist'),
          Icons.folder_outlined,
        ),
      };
      final change = overrides[item.extensionId];
      final base = change?.label ?? defaultLabel;
      final label = item == PlaylistViewMode.local && widget.localCount > 0
          ? '$base (${widget.localCount})'
          : base;
      final icon = pluginFeatureIcon(change?.icon, defaultIcon);
      final text = TextPainter(
        text: TextSpan(text: label, style: textStyle),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final segmentWidth = text.width.ceilToDouble() + pad * 2 + iconSize + 5;
      text.dispose();
      if (item == highlighted) {
        indicator = Rect.fromLTWH(width, 0, segmentWidth, height);
      }
      width += segmentWidth;
      buttons.add(
        widget.order.tile(
          item.name,
          label,
          Semantics(
            key: ValueKey('playlist-mode-$id'),
            selected: item == widget.mode,
            child: TactilePress(
              onTap: () => widget.onSelect(item),
              hoverScale: 1,
              pressedScale: .975,
              onHoverChanged: (active) => _hover(item, active),
              child: SizedBox(
                width: segmentWidth,
                height: height,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: iconSize,
                      color: item == highlighted ? p.accentInk : p.muted,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      maxLines: 1,
                      style: textStyle.copyWith(
                        color: item == highlighted ? p.ink : p.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    final target = textDirection == TextDirection.rtl
        ? Rect.fromLTWH(width - indicator!.right, 0, indicator.width, height)
        : indicator!;
    final rest = RRect.fromRectAndRadius(target, Radius.circular(height / 2));
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: p.panelMuted,
          borderRadius: BorderRadius.circular(height / 2 + 4),
          border: Border.all(color: p.line),
        ),
        child: TweenAnimationBuilder<RRect>(
          tween: _PlaylistDropletTween(rest),
          duration: Motion.duration(context, Motion.normal),
          child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
          builder: (context, drop, row) => Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                child: IgnorePointer(
                  child: Transform.translate(
                    offset: drop.outerRect.topLeft,
                    child: Transform.scale(
                      alignment: Alignment.centerLeft,
                      scaleX: drop.width / target.width,
                      child: SizedBox(
                        key: const ValueKey('playlist-mode-droplet'),
                        width: target.width,
                        height: height,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: p.panel,
                            borderRadius: BorderRadius.only(
                              topLeft: drop.tlRadius,
                              topRight: drop.trRadius,
                              bottomLeft: drop.blRadius,
                              bottomRight: drop.brRadius,
                            ),
                            border: Border.all(
                              color: p.accent.withValues(alpha: .25),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              row!,
            ],
          ),
        ),
      ),
    );
  }
}

/// The front of the highlight pulls a short, rounded tail as it travels.
class _PlaylistDropletTween extends Tween<RRect> {
  _PlaylistDropletTween(RRect target) : super(end: target);

  @override
  RRect lerp(double t) {
    final from = begin!;
    final to = end!;
    final base = RRect.lerp(from, to, Motion.easeOut.transform(t))!;
    final distance = to.center.dx - from.center.dx;
    final pull =
        math.sin(t * math.pi) * (distance.abs() * .11).clamp(0.0, 28.0);
    if (pull <= .001) return base;
    final left = distance > 0 ? pull : 0.0;
    final right = distance < 0 ? pull : 0.0;
    final tailHeight = lerpDouble(0, 2.5, math.sin(t * math.pi))!;
    return RRect.fromRectAndCorners(
      Rect.fromLTRB(
        base.left - left,
        base.top,
        base.right + right,
        base.bottom,
      ),
      topLeft: Radius.elliptical(
        base.tlRadiusX + left,
        base.tlRadiusY - (left > 0 ? tailHeight : 0),
      ),
      bottomLeft: Radius.elliptical(
        base.blRadiusX + left,
        base.blRadiusY - (left > 0 ? tailHeight : 0),
      ),
      topRight: Radius.elliptical(
        base.trRadiusX + right,
        base.trRadiusY - (right > 0 ? tailHeight : 0),
      ),
      bottomRight: Radius.elliptical(
        base.brRadiusX + right,
        base.brRadiusY - (right > 0 ? tailHeight : 0),
      ),
    );
  }
}

/// Compact source selector. Account identity is accessible on hover and focus.
class CloudSourceBar extends StatelessWidget {
  const CloudSourceBar({
    required this.cloudLibrary,
    required this.section,
    required this.sources,
    required this.selectedSource,
    required this.compact,
    required this.onSelectCloud,
    this.onSelectAll,
    this.allSelected = false,
    this.showLocalPill = false,
    this.localLabel,
    this.localCount = 0,
    this.onSelectLocal,
    super.key,
  });

  final CloudLibrary cloudLibrary;
  final CloudSection section;
  final List<CloudSource> sources;
  final CloudSource? selectedSource;
  final bool compact;
  final ValueChanged<CloudSource> onSelectCloud;
  final VoidCallback? onSelectAll;
  final bool allSelected;
  final bool showLocalPill;
  final String? localLabel;
  final int localCount;
  final VoidCallback? onSelectLocal;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final localLabel =
        this.localLabel ?? tr(context, '本地喜欢', 'Local favorites');
    Widget button({
      required Key key,
      required String label,
      required Widget icon,
      required bool selected,
      required VoidCallback onPressed,
    }) => Semantics(
      key: key,
      selected: selected,
      child: IconButton(
        tooltip: label,
        icon: icon,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          fixedSize: const Size.square(36),
          minimumSize: const Size.square(36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.zero,
          backgroundColor: selected ? p.accentSoft : Colors.transparent,
          foregroundColor: selected ? p.accentInk : p.muted,
          side: BorderSide(
            color: selected
                ? p.accent.withValues(alpha: .5)
                : Colors.transparent,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
    );
    Widget platformButton(CloudSource source) {
      return button(
        key: ValueKey(
          'cloud-source-${section.name}-${source.platform.name}-${source.web ? "web" : "api"}',
        ),
        label: cloudLibrary.label(source),
        icon: AccountPlatformIcon(
          platform: source.platform,
          key: cloudLibrary.isAutomaticQq(source)
              ? const ValueKey('cloud-auto-qq-badge')
              : null,
          size: 23,
        ),
        selected: selectedSource == source,
        onPressed: () => onSelectCloud(source),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (onSelectAll != null)
            button(
              key: ValueKey('all-source-${section.name}'),
              label: tr(context, '全部来源', 'All sources'),
              icon: const Icon(Icons.apps_rounded, size: 20),
              selected: allSelected,
              onPressed: onSelectAll!,
            ),
          for (final source in sources) platformButton(source),
          if (showLocalPill && onSelectLocal != null)
            button(
              key: ValueKey('local-source-${section.name}'),
              label: localCount > 0 ? '$localLabel ($localCount)' : localLabel,
              icon: const Icon(Icons.laptop_mac_rounded, size: 18),
              selected: selectedSource == null && !allSelected,
              onPressed: onSelectLocal!,
            ),
        ],
      ),
    );
  }
}

class CollectionRefreshButton extends StatelessWidget {
  const CollectionRefreshButton({
    required this.loading,
    required this.onRefresh,
    this.tooltip = '刷新',
    this.manual = false,
    super.key,
  });

  final bool loading;
  final VoidCallback onRefresh;
  final String tooltip;
  final bool manual;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: loading ? tr(context, '正在读取曲库', 'Loading library') : tooltip,
    onPressed: loading ? null : onRefresh,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(36),
      fixedSize: const Size.square(36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
      foregroundColor: context.palette.muted,
    ),
    icon: loading
        ? const Icon(Icons.hourglass_top_rounded, size: 18)
        : Icon(manual ? Icons.sync_rounded : Icons.refresh_rounded, size: 19),
  );
}

/// Keep information that changes the action or identifies recommendation origin.
class CloudContextStrip extends StatelessWidget {
  const CloudContextStrip({
    required this.cloudLibrary,
    required this.section,
    required this.source,
    required this.page,
    required this.busy,
    this.onRefresh,
    this.onSyncWebsite,
    super.key,
  });

  final CloudLibrary cloudLibrary;
  final CloudSection section;
  final CloudSource source;
  final CloudPage page;
  final bool busy;
  final VoidCallback? onRefresh;
  final VoidCallback? onSyncWebsite;

  @override
  Widget build(BuildContext context) {
    final manual = source.web && !cloudLibrary.isAutomaticQq(source);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        if (manual)
          AccountStatusPill(
            label: tr(context, '官网当前页手动同步', 'Sync current page manually'),
            tone: AccountBadgeTone.secondary,
            icon: Icons.language_rounded,
            compact: true,
          ),
        if (section == CloudSection.recommendations &&
            page.loaded &&
            !page.loading &&
            page.items.isNotEmpty)
          AccountStatusPill(
            key: ValueKey(
              page.personalized
                  ? 'cloud-rec-personalized-badge'
                  : 'cloud-rec-curated-badge',
            ),
            label: page.personalized
                ? tr(context, '个性化推荐', 'Made for you')
                : tr(context, '平台精选', 'Featured'),
            tone: page.personalized
                ? AccountBadgeTone.accent
                : AccountBadgeTone.secondary,
            icon: page.personalized
                ? Icons.auto_awesome_rounded
                : Icons.explore_outlined,
            compact: true,
          ),
        if (manual && onSyncWebsite != null)
          CollectionRefreshButton(
            key: ValueKey('cloud-web-sync-${source.platform.name}'),
            loading: busy,
            manual: true,
            tooltip: tr(context, '手动同步当前页', 'Sync current page'),
            onRefresh: onSyncWebsite!,
          )
        else if (onRefresh != null)
          CollectionRefreshButton(
            key: ValueKey(
              'cloud-refresh-${section.name}-${source.platform.name}',
            ),
            loading: page.loading,
            onRefresh: () {
              CloudPlaylistArt.retryMissing(source.platform);
              onRefresh!();
            },
          ),
      ],
    );
  }
}

/// Guidance banner displayed after opening an item in the isolated website
/// window via `accounts.navigateWebsite(platform, item.id)`.
class CloudWebGuidanceBanner extends StatelessWidget {
  const CloudWebGuidanceBanner({
    required this.targetName,
    required this.busy,
    required this.compact,
    required this.onSync,
    required this.onDismiss,
    this.platformName,
    this.statusMessage,
    super.key,
  });

  final String targetName;
  final String? platformName;
  final String? statusMessage;
  final bool busy;
  final bool compact;
  final VoidCallback onSync;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final prefix = platformName == null || platformName!.isEmpty
        ? ''
        : '$platformName · ';
    final body = statusMessage != null && statusMessage!.isNotEmpty
        ? statusMessage!
        : tr(
            context,
            '已在官方隔离窗口打开「$prefix$targetName」，页面加载后请点击「手动同步当前页」更新展示。',
            'Opened “$prefix$targetName”. Sync the page when it finishes loading.',
          );
    return Container(
      key: const ValueKey('cloud-web-guidance-banner'),
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 7 : 9,
      ),
      decoration: BoxDecoration(
        color: p.accentSecondary.withValues(alpha: p.isDark ? .16 : .09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.accentSecondary.withValues(alpha: .32)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.open_in_browser_rounded,
            size: 16,
            color: p.accentSecondary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              body,
              maxLines: compact ? 2 : 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 11.8 : 12.2,
                color: p.ink,
                height: 1.38,
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonal(
            key: const ValueKey('cloud-web-guidance-sync'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: const TextStyle(
                fontFamily: 'PingFang SC',
                fontFamilyFallback: musicFontFallback,
                fontSize: 11.8,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: busy ? null : onSync,
            child: Text(
              busy
                  ? tr(context, '同步中…', 'Syncing…')
                  : tr(context, '手动同步当前页', 'Sync current page'),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: tr(context, '关闭提示', 'Dismiss'),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 24, height: 24),
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 15, color: p.muted),
          ),
        ],
      ),
    );
  }
}

/// Zero-IO height-matched prototype for [CloudTrackRow] so [ListView.builder]
/// computes O(1) scroll extents across long online track lists.
class CloudTrackRowPrototype extends StatelessWidget {
  const CloudTrackRowPrototype({required this.wide, super.key});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: wide ? 12 : 10,
          vertical: wide ? 8 : 7,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: Colors.transparent),
        ),
        child: Row(
          children: [
            SizedBox.square(dimension: wide ? 40 : 42),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'A',
                    maxLines: 1,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 2),
                  Text('B', maxLines: 1, style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The row action is supplied by the parent for the exact page on screen.
class CloudTracksView extends StatelessWidget {
  const CloudTracksView({
    required this.section,
    required this.source,
    required this.page,
    required this.wide,
    this.loadOriginalCovers = true,
    required this.busy,
    required this.emptyTitle,
    required this.emptyCaption,
    required this.onRetry,
    this.isAutomaticQq = false,
    this.onRefresh,
    this.onPlayTrack,
    this.bufferingId,
    this.playingId,
    this.onOpenWebTrack,
    this.onSyncWebsite,
    this.listKey,
    this.order,
    this.orderId,
    super.key,
  });

  final CloudSection section;
  final CloudSource source;
  final CloudPage page;
  final bool wide;
  final bool loadOriginalCovers;
  final bool busy;
  final bool isAutomaticQq;
  final String emptyTitle;
  final String emptyCaption;
  final VoidCallback? onRefresh;
  final VoidCallback onRetry;
  final ValueChanged<int>? onPlayTrack;
  final String? bufferingId;
  final String? playingId;
  final ValueChanged<AccountItem>? onOpenWebTrack;
  final VoidCallback? onSyncWebsite;
  final Key? listKey;
  final PlaylistOrder? order;
  final String Function(AccountItem)? orderId;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = page.items;
    final canPlay = onPlayTrack != null;
    final isWeb = source.web;
    final isManualWeb = isWeb && !isAutomaticQq;
    final canOpenWeb = isManualWeb && onOpenWebTrack != null;

    if (items.isEmpty) {
      if (page.loading) {
        return _CloudLoadingCard(
          label: section == CloudSection.daily
              ? tr(context, '正在读取每日推荐…', 'Loading daily picks…')
              : tr(context, '正在读取账号曲目…', 'Loading tracks…'),
        );
      }
      if (page.error != null) {
        return _CloudMessageCard(
          icon: Icons.cloud_off_rounded,
          title: section == CloudSection.daily
              ? tr(context, '未能读取每日推荐', 'Could not load daily picks')
              : tr(context, '未能读取账号曲目', 'Could not load tracks'),
          caption: page.error!,
          isError: true,
          actionLabel: tr(context, '重试', 'Retry'),
          onAction: onRetry,
        );
      }
      return _CloudMessageCard(
        icon: isManualWeb ? Icons.language_rounded : Icons.music_note_rounded,
        title: emptyTitle,
        caption: emptyCaption,
        actionLabel: isManualWeb
            ? (onSyncWebsite != null
                  ? tr(context, '手动同步当前页', 'Sync current page')
                  : null)
            : (onRefresh != null ? tr(context, '重新加载', 'Reload') : null),
        onAction: isManualWeb ? onSyncWebsite : onRefresh,
        actionDisabled: busy,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page.error != null) ...[
          CloudInlineErrorBar(
            message: page.error!,
            busy: page.loading,
            onRetry: onRetry,
          ),
          const SizedBox(height: 6),
        ],
        if (wide) ...[
          _CloudTrackColumns(
            actionLabel: canOpenWeb
                ? tr(context, '官网', 'Website')
                : canPlay
                ? tr(context, '播放', 'Play')
                : '',
          ),
          Divider(height: 1, thickness: 1, color: p.line),
          const SizedBox(height: 4),
        ],
        Expanded(
          child: ListView.builder(
            key: listKey,
            padding: const EdgeInsets.only(bottom: 12),
            prototypeItem: CloudTrackRowPrototype(wide: wide),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final row = CloudTrackRow(
                key: ValueKey(
                  'cloud-track-${source.platform.name}-${source.web ? 'web' : 'api'}-${item.id}',
                ),
                index: index,
                item: item,
                platform: source.platform,
                wide: wide,
                loadOriginalCover: loadOriginalCovers,
                canPlay: canPlay,
                isWeb: canOpenWeb,
                busy: busy,
                buffering: bufferingId == item.id,
                playing: playingId == item.id,
                onPlay: canPlay ? () => onPlayTrack!(index) : null,
                onOpenWeb: canOpenWeb ? () => onOpenWebTrack!(item) : null,
              );
              return order?.tile(orderId!(item), item.name, row) ?? row;
            },
          ),
        ),
      ],
    );
  }
}

class _CloudTrackColumns extends StatelessWidget {
  const _CloudTrackColumns({required this.actionLabel});

  final String actionLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w600,
      color: p.subtle,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text('#', textAlign: TextAlign.center, style: style),
          ),
          const SizedBox(width: 62),
          Expanded(
            flex: 5,
            child: Text(tr(context, '标题', 'Title'), style: style),
          ),
          const SizedBox(width: 14),
          Expanded(
            flex: 3,
            child: Text(tr(context, '艺人 / 信息', 'Artist / Info'), style: style),
          ),
          const SizedBox(width: 14),
          SizedBox(
            width: 82,
            child: Text(actionLabel, textAlign: TextAlign.right, style: style),
          ),
        ],
      ),
    );
  }
}

class CloudTrackRow extends StatelessWidget {
  const CloudTrackRow({
    required this.index,
    required this.item,
    required this.platform,
    required this.wide,
    required this.canPlay,
    required this.loadOriginalCover,
    this.buffering = false,
    this.playing = false,
    this.sourceLabel,
    this.externalLabel,
    this.activeIndicator,
    this.onRemove,
    this.onUnfavorite,
    this.unified = false,
    this.playLast = false,
    required this.isWeb,
    required this.busy,
    this.onPlay,
    this.onOpenWeb,
    super.key,
  });

  final int index;
  final AccountItem item;
  final MusicPlatform platform;
  final bool wide;
  final bool canPlay;
  final bool buffering;
  final bool playing;
  final String? sourceLabel;
  final String? externalLabel;
  final Widget? activeIndicator;
  final VoidCallback? onRemove;
  final VoidCallback? onUnfavorite;
  final bool unified;
  final bool playLast;
  final bool loadOriginalCover;
  final bool isWeb;
  final bool busy;
  final VoidCallback? onPlay;
  final VoidCallback? onOpenWeb;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final seed = Object.hash(platform, item.id, item.name);
    final subtitle = item.subtitle.trim();
    final menu = trackCommands(
      context,
      title: item.name,
      artist: item.subtitle,
      album: item.album,
      platform: platform,
      item: item,
    );
    final interactiveTap = canPlay && !busy && !buffering
        ? onPlay
        : isWeb && !busy
        ? onOpenWeb
        : null;

    final title = MusicTrackTitle(
      title: item.name,
      color: activeIndicator == null ? p.ink : p.accentInk,
      platform: platform,
      sourceLabel: sourceLabel ?? musicPlatformName(platform),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: MusicRowSurface(
        onTap: interactiveTap,
        builder: (hovered, focused) => Container(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 12 : 10,
            vertical: wide ? 8 : 7,
          ),
          decoration: musicRowDecoration(p, hovered, focused),
          child: Row(
            children: [
              if (wide) ...[
                SizedBox(
                  width: 28,
                  child:
                      activeIndicator ??
                      (hovered && canPlay
                          ? Icon(
                              Icons.play_arrow_rounded,
                              size: 18,
                              color: p.ink,
                            )
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '${index + 1}'.padLeft(2, '0'),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.subtle,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            )),
                ),
                const SizedBox(width: 10),
              ],
              CloudPlaylistArt(
                seed: seed,
                platform: platform,
                coverUrl: item.coverUrl,
                loadOriginal: loadOriginalCover,
                size: wide ? 40 : 42,
              ),
              const SizedBox(width: 12),
              if (wide && !unified) ...[
                Expanded(flex: 5, child: title),
                const SizedBox(width: 14),
                Expanded(
                  flex: 3,
                  child: Text(
                    subtitle.isEmpty ? '—' : subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: p.muted),
                  ),
                ),
                const SizedBox(width: 10),
              ] else
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: p.muted),
                        ),
                      ],
                    ],
                  ),
                ),
              if (!wide && activeIndicator != null) activeIndicator!,
              const SizedBox(width: 8),
              if (playLast && menu.isNotEmpty)
                TrackOptions(menu: menu, size: wide ? 36 : 30),
              SizedBox(
                width: playLast
                    ? (wide ? 36 : 30)
                    : wide && !unified
                    ? 82
                    : null,
                child: Align(
                  alignment: playLast
                      ? Alignment.center
                      : Alignment.centerRight,
                  child: buffering
                      ? Semantics(
                          key: ValueKey('cloud-buffering-${item.id}'),
                          label: tr(
                            context,
                            '正在缓冲「${item.name}」',
                            'Buffering “${item.name}”',
                          ),
                          liveRegion: true,
                          child: SizedBox.square(
                            dimension: 32,
                            child: Center(
                              child: Motion.reduced(context)
                                  ? Icon(
                                      Icons.hourglass_top_rounded,
                                      size: 20,
                                      color: p.accentInk,
                                    )
                                  : SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: p.accent,
                                      ),
                                    ),
                            ),
                          ),
                        )
                      : canPlay
                      ? IconButton(
                          key: ValueKey('cloud-play-${item.id}'),
                          tooltip: externalLabel == null
                              ? tr(
                                  context,
                                  '${playing ? '暂停' : '播放'}「${item.name}」',
                                  '${playing ? "Pause" : "Play"} “${item.name}”',
                                )
                              : tr(
                                  context,
                                  '使用$externalLabel播放「${item.name}」',
                                  'Play “${item.name}” with $externalLabel',
                                ),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          onPressed: busy ? null : onPlay,
                          icon: externalLabel == null
                              ? TrackPlayGlyph(
                                  playing: playing,
                                  size: 30,
                                  color: busy ? p.subtle : p.accent,
                                )
                              : Icon(
                                  Icons.devices_rounded,
                                  size: 22,
                                  color: busy ? p.subtle : p.accent,
                                ),
                        )
                      : isWeb
                      ? IconButton(
                          key: ValueKey('cloud-web-open-${item.id}'),
                          tooltip: tr(
                            context,
                            '在官网打开「${item.name}」',
                            'Open “${item.name}” on the website',
                          ),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 32,
                            height: 32,
                          ),
                          onPressed: busy ? null : onOpenWeb,
                          icon: Icon(
                            Icons.open_in_new_rounded,
                            size: 18,
                            color: busy ? p.subtle : p.accentSecondary,
                          ),
                        )
                      : Tooltip(
                          message: tr(
                            context,
                            '仅供浏览，无法加入播放队列',
                            'Preview only. Cannot add to queue.',
                          ),
                          child: Icon(
                            Icons.visibility_outlined,
                            size: 17,
                            color: p.subtle,
                          ),
                        ),
                ),
              ),
              if (onUnfavorite != null) const SizedBox(width: 10),
              if (onUnfavorite != null)
                SizedBox.square(
                  dimension: 36,
                  child: MusicRowAction(
                    key: ValueKey('cloud-unfavorite-${item.id}'),
                    favorite: true,
                    tooltip: tr(context, '取消收藏', 'Remove from favorites'),
                    onPressed: onUnfavorite,
                    icon: FavoriteGlyph(
                      selected: true,
                      size: 20,
                      color: p.isDark
                          ? const Color(0xfff47892)
                          : const Color(0xffde4a6b),
                    ),
                  ),
                ),
              if (!playLast && menu.isNotEmpty)
                TrackOptions(menu: menu, size: wide ? 36 : 30),
              if (onRemove != null)
                SizedBox.square(
                  dimension: 30,
                  child: MusicRowAction(
                    tooltip: tr(context, '删除此条记录', 'Remove from history'),
                    onPressed: onRemove,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 17,
                      color: hovered ? p.danger : p.subtle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Zero-IO height-matched prototype for [CloudPlaylistRow].
class CloudPlaylistRowPrototype extends StatelessWidget {
  const CloudPlaylistRowPrototype({required this.wide, super.key});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: wide ? 12 : 10,
          vertical: wide ? 10 : 8,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: Colors.transparent),
        ),
        child: Row(
          children: [
            SizedBox.square(dimension: wide ? 52 : 46),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'A',
                    maxLines: 1,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 3),
                  Text('B', maxLines: 1, style: TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Interleave sources so that a large library cannot bury every other
/// platform. The row carries its source even if two providers use the same ID.
/// Merges playlist sources without allowing a long library to bury the others.
class MergedPlaylistsView extends StatelessWidget {
  const MergedPlaylistsView({
    required this.pages,
    required this.cloudLibrary,
    required this.wide,
    required this.lowHeight,
    required this.loadOriginalCovers,
    required this.localIds,
    required this.localBuilder,
    required this.onOpen,
    required this.onRetry,
    required this.order,
    required this.itemKey,
    super.key,
  });

  final Map<CloudSource, CloudPage> pages;
  final CloudLibrary cloudLibrary;
  final bool wide;
  final bool lowHeight;
  final bool loadOriginalCovers;
  final List<String> localIds;
  final IndexedWidgetBuilder localBuilder;
  final void Function(CloudSource, AccountItem) onOpen;
  final ValueChanged<CloudSource> onRetry;
  final PlaylistOrder order;
  final String Function(CloudSource, AccountItem) itemKey;

  @override
  Widget build(BuildContext context) {
    final rows = <(CloudSource?, int, String)>[];
    for (var i = 0; ; i++) {
      final before = rows.length;
      for (final entry in pages.entries) {
        if (i < entry.value.items.length) {
          rows.add((entry.key, i, itemKey(entry.key, entry.value.items[i])));
        }
      }
      if (i < localIds.length) rows.add((null, i, localIds[i]));
      if (rows.length == before) break;
    }
    final errors = pages.entries.where((e) => e.value.error != null);
    if (rows.isEmpty && errors.isEmpty) {
      if (pages.values.any(
        (p) => p.loading || (!p.loaded && p.error == null),
      )) {
        return _CloudLoadingCard(
          label: tr(context, '正在读取账号歌单…', 'Loading playlists…'),
        );
      }
      return _CloudMessageCard(
        icon: Icons.queue_music_rounded,
        title: tr(context, '暂无歌单', 'No playlists'),
        caption: tr(
          context,
          '新建本地歌单，或在音乐平台创建或收藏歌单后刷新。',
          'Create a local playlist or save one on the music service, then refresh.',
        ),
      );
    }

    final ordered = order.apply(rows, (row) => row.$3);
    return LayoutBuilder(
      builder: (context, box) => CustomScrollView(
        key: const PageStorageKey('merged-playlists'),
        scrollCacheExtent: const ScrollCacheExtent.pixels(64),
        slivers: [
          for (final entry in errors)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CloudInlineErrorBar(
                  message:
                      '${cloudLibrary.label(entry.key)} · ${entry.value.error}',
                  busy: entry.value.loading,
                  onRetry: () => onRetry(entry.key),
                ),
              ),
            ),
          SliverGrid.builder(
            gridDelegate: playlistGrid(box, wide: wide),
            itemCount: ordered.length,
            itemBuilder: (context, i) {
              final (source, index, id) = ordered[i];
              if (source == null) return localBuilder(context, index);
              final item = pages[source]!.items[index];
              final web = source.web && !cloudLibrary.isAutomaticQq(source);
              return order.tile(
                id,
                item.name,
                _CloudPlaylistTile(
                  key: ValueKey(
                    'cloud-pl-${source.platform.name}-${source.web ? 'web' : 'api'}-${item.id}',
                  ),
                  item: item,
                  platform: source.platform,
                  loadOriginalCover: loadOriginalCovers,
                  isWeb: web,
                  onOpen:
                      web && cloudLibrary.accounts.state(source.account).busy
                      ? null
                      : () => onOpen(source, item),
                ),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 14)),
        ],
      ),
    );
  }
}

/// Lazy-built online playlists / recommendations overview supporting:
/// - Editorial list rows for personal playlists (O(1) prototype height)
/// - Crisp responsive card grid for recommended playlists
/// - Pagination ("加载更多"), refresh, empty/error retry
/// - Website manual sync snapshot track preview when synced
class CloudPlaylistsView extends StatelessWidget {
  const CloudPlaylistsView({
    required this.section,
    required this.source,
    required this.page,
    required this.wide,
    required this.lowHeight,
    required this.busy,
    required this.onRefresh,
    required this.onRetry,
    required this.onOpenPlaylist,
    this.isAutomaticQq = false,
    this.loadOriginalCovers = true,
    this.onSyncWebsite,
    this.webSnapshotTracks = const [],
    this.onOpenWebTrack,
    this.order,
    this.itemKey,
    super.key,
  });

  final CloudSection section;
  final CloudSource source;
  final CloudPage page;
  final bool wide;
  final bool lowHeight;
  final bool busy;
  final bool isAutomaticQq;
  final bool loadOriginalCovers;
  final VoidCallback onRefresh;
  final VoidCallback onRetry;
  final ValueChanged<AccountItem> onOpenPlaylist;
  final VoidCallback? onSyncWebsite;
  final List<AccountItem> webSnapshotTracks;
  final ValueChanged<AccountItem>? onOpenWebTrack;
  final PlaylistOrder? order;
  final String Function(CloudSource, AccountItem)? itemKey;

  Widget _draggable(AccountItem item, Widget child) =>
      order?.tile(itemKey!(source, item), item.name, child) ?? child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = page.items;
    final isRec = section == CloudSection.recommendations;
    final isWeb = source.web;
    final isManualWeb = isWeb && !isAutomaticQq;

    if (items.isEmpty && (!isManualWeb || webSnapshotTracks.isEmpty)) {
      if (page.loading) {
        return _CloudLoadingCard(
          label: isRec
              ? tr(context, '正在读取推荐歌单…', 'Loading featured playlists…')
              : tr(context, '正在读取账号歌单…', 'Loading playlists…'),
        );
      }
      if (page.error != null) {
        return _CloudMessageCard(
          icon: Icons.cloud_off_rounded,
          title: isRec
              ? tr(context, '未能读取推荐歌单', 'Could not load featured playlists')
              : tr(context, '未能读取账号歌单', 'Could not load your playlists'),
          caption: page.error!,
          isError: true,
          actionLabel: tr(context, '重试', 'Retry'),
          onAction: onRetry,
        );
      }
      return _CloudMessageCard(
        icon: isManualWeb
            ? Icons.language_rounded
            : isRec
            ? Icons.auto_awesome_rounded
            : Icons.queue_music_rounded,
        title: isManualWeb
            ? tr(context, '当前官网页暂未同步到歌单', 'Playlists have not synced yet')
            : isRec
            ? tr(context, '暂无可展示的推荐歌单', 'No featured playlists available')
            : tr(
                context,
                '该账号暂无可展示的个人歌单',
                'No playlists available for this account',
              ),
        caption: isManualWeb
            ? tr(
                context,
                '请在官方隔离窗口打开你的个人歌单页，再点击「手动同步当前页」读取可见歌单',
                'Open your playlists in the isolated window, then sync the current page.',
              )
            : isRec
            ? tr(context, '稍后刷新，查看平台最新推荐。', 'Refresh later for new picks.')
            : tr(
                context,
                '在音乐平台创建或收藏歌单后，刷新这里就能看到。',
                'Create or save a playlist on the service, then refresh here.',
              ),
        actionLabel: isManualWeb
            ? tr(context, '手动同步当前页', 'Sync current page')
            : tr(context, '重新加载', 'Reload'),
        onAction: isManualWeb ? onSyncWebsite : onRefresh,
        actionDisabled: busy,
      );
    }

    if (isRec) {
      return CloudRecommendationGrid(
        pages: {source: page},
        order: order,
        itemKey: itemKey,
        wide: wide,
        lowHeight: lowHeight,
        loadOriginalCovers: loadOriginalCovers,
        label: (_) => '',
        onRetry: (_) => onRetry(),
        onOpen: (_, item) => onOpenPlaylist(item),
      );
    }

    // Personal playlists (API, automatic QQ snapshot, or manual website snapshot)
    if (isManualWeb && webSnapshotTracks.isNotEmpty) {
      // Website snapshot can expose both visible playlists and currently open
      // page tracks after the user navigates and clicks manual sync.
      return CustomScrollView(
        key: ValueKey('cloud-web-playlists-${source.platform.name}'),
        slivers: [
          if (items.isNotEmpty)
            SliverList(
              delegate: SliverChildBuilderDelegate((context, i) {
                final item = items[i];
                return _draggable(
                  item,
                  _CloudPlaylistRow(
                    key: ValueKey(
                      'cloud-pl-web-${source.platform.name}-${item.id}',
                    ),
                    item: item,
                    platform: source.platform,
                    wide: wide,
                    isWeb: true,
                    busy: busy,
                    loadOriginalCover: loadOriginalCovers,
                    onOpen: () => onOpenPlaylist(item),
                  ),
                );
              }, childCount: items.length),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
              child: Row(
                children: [
                  Icon(
                    Icons.music_note_rounded,
                    size: 15,
                    color: p.accentSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    tr(
                      context,
                      '当前官网页已同步曲目（${webSnapshotTracks.length} 首）',
                      'Synced from the current page · ${webSnapshotTracks.length} tracks',
                    ),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverList(
            delegate: SliverChildBuilderDelegate((context, i) {
              final track = webSnapshotTracks[i];
              return CloudTrackRow(
                key: ValueKey(
                  'cloud-web-snap-track-${source.platform.name}-${track.id}',
                ),
                index: i,
                item: track,
                platform: source.platform,
                wide: wide,
                loadOriginalCover: loadOriginalCovers,
                canPlay: false,
                isWeb: onOpenWebTrack != null,
                busy: busy,
                onOpenWeb: onOpenWebTrack == null
                    ? null
                    : () => onOpenWebTrack!(track),
              );
            }, childCount: webSnapshotTracks.length),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page.error != null) ...[
          CloudInlineErrorBar(
            message: page.error!,
            busy: page.loading,
            onRetry: onRetry,
          ),
          const SizedBox(height: 6),
        ],
        Expanded(
          child: ListView.builder(
            key: PageStorageKey(
              'cloud-playlists-${source.platform.name}-${isWeb ? 'web' : 'api'}',
            ),
            padding: const EdgeInsets.only(bottom: 14),
            prototypeItem: CloudPlaylistRowPrototype(wide: wide),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              return _draggable(
                item,
                _CloudPlaylistRow(
                  key: ValueKey(
                    'cloud-pl-${source.platform.name}-${isWeb ? 'web' : 'api'}-${item.id}',
                  ),
                  item: item,
                  platform: source.platform,
                  wide: wide,
                  isWeb: isManualWeb,
                  busy: busy,
                  loadOriginalCover: loadOriginalCovers,
                  onOpen: () => onOpenPlaylist(item),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CloudPlaylistRow extends StatelessWidget {
  const _CloudPlaylistRow({
    required this.item,
    required this.platform,
    required this.wide,
    required this.isWeb,
    required this.busy,
    required this.onOpen,
    this.loadOriginalCover = true,
    super.key,
  });

  final AccountItem item;
  final MusicPlatform platform;
  final bool wide;
  final bool isWeb;
  final bool busy;
  final bool loadOriginalCover;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final subtitle = item.subtitle.trim();
    final seed = Object.hash(platform, item.id, item.name);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MusicRowSurface(
        onTap: busy ? null : onOpen,
        builder: (hovered, focused) => Container(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 12 : 10,
            vertical: wide ? 10 : 8,
          ),
          decoration: BoxDecoration(
            color: hovered
                ? (p.isDark ? p.panelHover : p.panel)
                : p.panel.withValues(alpha: p.isDark ? .76 : .92),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: focused
                  ? p.accent
                  : hovered
                  ? p.lineStrong
                  : p.line,
            ),
          ),
          child: Row(
            children: [
              CloudPlaylistArt(
                seed: seed,
                platform: platform,
                coverUrl: item.coverUrl,
                loadOriginal: loadOriginalCover,
                size: wide ? 52 : 46,
                showBadge: false,
                isWeb: isWeb,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MusicTrackTitle(
                      title: item.name,
                      platform: platform,
                      color: p.ink,
                      sourceLabel: isWeb
                          ? tr(
                              context,
                              '${musicPlatformName(platform)} 官网',
                              '${musicPlatformName(platform)} website',
                            )
                          : musicPlatformName(platform),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: p.muted),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isWeb)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8.5,
                    vertical: 4.5,
                  ),
                  decoration: BoxDecoration(
                    color: p.accentSecondary.withValues(
                      alpha: p.isDark ? .16 : .10,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: p.accentSecondary.withValues(alpha: .28),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.open_in_new_rounded,
                        size: 13.5,
                        color: p.accentSecondary,
                      ),
                      if (wide) ...[
                        const SizedBox(width: 4),
                        Text(
                          tr(context, '官网打开', 'Open website'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: p.accentSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              else
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: hovered ? p.ink : p.subtle,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interleave provider rankings and keep the source on every item.
Iterable<({CloudSource source, AccountItem item})> interleavedCloudItems(
  Map<CloudSource, CloudPage> pages,
) sync* {
  final cursors = {
    for (final entry in pages.entries) entry.key: entry.value.items.iterator,
  };
  while (cursors.isNotEmpty) {
    final exhausted = <CloudSource>[];
    for (final entry in cursors.entries) {
      if (entry.value.moveNext()) {
        yield (source: entry.key, item: entry.value.current);
      } else {
        exhausted.add(entry.key);
      }
    }
    for (final source in exhausted) {
      cursors.remove(source);
    }
  }
}

class CloudSourceErrors extends StatelessWidget {
  const CloudSourceErrors({
    required this.pages,
    required this.label,
    required this.onRetry,
    super.key,
  });

  final Map<CloudSource, CloudPage> pages;
  final String Function(CloudSource) label;
  final ValueChanged<CloudSource> onRetry;

  @override
  Widget build(BuildContext context) {
    final errors = pages.entries.where((entry) => entry.value.error != null);
    if (errors.isEmpty) return const SizedBox.shrink();
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 96),
      child: SingleChildScrollView(
        child: Column(
          spacing: 6,
          children: [
            for (final entry in errors)
              CloudInlineErrorBar(
                message: [
                  label(entry.key),
                  entry.value.error!,
                ].where((value) => value.isNotEmpty).join(' · '),
                busy: entry.value.loading,
                onRetry: () => onRetry(entry.key),
              ),
          ],
        ),
      ),
    );
  }
}

const _compactPlaylistTileHeight = 104.0;

SliverGridDelegateWithFixedCrossAxisCount playlistGrid(
  BoxConstraints viewport, {
  required bool wide,
}) {
  // Two rows, the two intervening gaps, then half of the third row.
  final compact = (viewport.maxHeight - 24) / 2.5 < _compactPlaylistTileHeight;
  final rowGap = compact ? 6.0 : 12.0;
  final columnGap = compact ? 8.0 : 12.0;
  final preferredWidth = compact
      ? (wide ? 176.0 : 136.0)
      : (wide ? 150.0 : 124.0);
  final columns =
      ((viewport.maxWidth + columnGap) / (preferredWidth + columnGap))
          .floor()
          .clamp(1, 12);
  final tileWidth = (viewport.maxWidth - (columns - 1) * columnGap) / columns;
  final rowBudget = ((viewport.maxHeight - 2 * rowGap) / 2.5).clamp(
    32.0,
    double.infinity,
  );
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: columnGap,
    mainAxisSpacing: rowGap,
    mainAxisExtent: math.min(rowBudget, compact ? 96 : tileWidth + 46),
  );
}

class CloudRecommendationGrid extends StatelessWidget {
  const CloudRecommendationGrid({
    required this.pages,
    required this.wide,
    required this.lowHeight,
    required this.loadOriginalCovers,
    required this.label,
    required this.onRetry,
    required this.onOpen,
    this.order,
    this.itemKey,
    super.key,
  });

  final Map<CloudSource, CloudPage> pages;
  final bool wide;
  final bool lowHeight;
  final bool loadOriginalCovers;
  final String Function(CloudSource) label;
  final ValueChanged<CloudSource> onRetry;
  final void Function(CloudSource, AccountItem) onOpen;
  final PlaylistOrder? order;
  final String Function(CloudSource, AccountItem)? itemKey;

  @override
  Widget build(BuildContext context) {
    final sourceItems = interleavedCloudItems(pages);
    final ordering = order;
    final items = ordering == null
        ? sourceItems.toList()
        : ordering.apply(sourceItems, (row) => itemKey!(row.source, row.item));
    final loading = pages.values.any(
      (page) => page.loading || (!page.loaded && page.error == null),
    );
    final failed = pages.values.any((page) => page.error != null);
    if (items.isEmpty && !failed) {
      return loading
          ? _CloudLoadingCard(
              label: tr(context, '正在读取推荐歌单…', 'Loading featured playlists…'),
            )
          : _CloudMessageCard(
              icon: Icons.auto_awesome_rounded,
              title: tr(
                context,
                '暂无可展示的推荐歌单',
                'No featured playlists available',
              ),
              caption: tr(
                context,
                '稍后刷新，查看平台最新推荐。',
                'Refresh later for new picks.',
              ),
            );
    }
    return Column(
      children: [
        if (failed) ...[
          CloudSourceErrors(pages: pages, label: label, onRetry: onRetry),
          const SizedBox(height: 6),
        ],
        if (loading && !failed)
          InlineBusyIndicator(
            label: tr(context, '正在载入推荐歌单', 'Loading featured playlists'),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => GridView.builder(
              key: PageStorageKey(
                pages.length == 1
                    ? 'cloud-rec-grid-${pages.keys.single.platform.name}'
                    : 'cloud-rec-grid-all',
              ),
              padding: const EdgeInsets.only(bottom: 12),
              scrollCacheExtent: const ScrollCacheExtent.pixels(64),
              gridDelegate: playlistGrid(box, wide: wide),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final (:source, :item) = items[index];
                final tile = _CloudPlaylistTile(
                  key: ValueKey('cloud-rec-${source.platform.name}-${item.id}'),
                  item: item,
                  platform: source.platform,
                  personalized: pages[source]!.personalized,
                  loadOriginalCover: loadOriginalCovers,
                  onOpen: () => onOpen(source, item),
                );
                return ordering?.tile(
                      itemKey!(source, item),
                      item.name,
                      tile,
                    ) ??
                    tile;
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _CloudPlaylistTile extends StatelessWidget {
  const _CloudPlaylistTile({
    required this.item,
    required this.platform,
    required this.loadOriginalCover,
    required this.onOpen,
    this.personalized,
    this.isWeb = false,
    super.key,
  });

  final AccountItem item;
  final MusicPlatform platform;
  final bool? personalized;
  final bool loadOriginalCover;
  final bool isWeb;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => PlaylistCoverTile(
    title: item.name,
    platform: platform,
    isWeb: isWeb,
    subtitle: [
      if (personalized != null)
        personalized!
            ? tr(context, '个性推荐', 'For you')
            : tr(context, '平台精选', 'Featured'),
      if (item.subtitle.trim().isNotEmpty) item.subtitle.trim(),
    ].join(' · '),
    onOpen: onOpen,
    cover: (size, hovered) => CloudPlaylistArt(
      seed: Object.hash(platform, item.id, item.name),
      platform: platform,
      coverUrl: item.coverUrl,
      loadOriginal: loadOriginalCover,
      size: size,
      elevated: hovered,
      isRecommendation: personalized != null,
      isWeb: isWeb,
      showBadge: false,
    ),
  );
}

/// Shared borderless cover treatment for online and local playlists.
class PlaylistCoverTile extends StatefulWidget {
  const PlaylistCoverTile({
    required this.title,
    required this.subtitle,
    required this.cover,
    required this.onOpen,
    this.platform,
    this.isWeb = false,
    this.action,
    super.key,
  });

  final String title;
  final String subtitle;
  final MusicPlatform? platform;
  final bool isWeb;
  final Widget Function(double size, bool hovered) cover;
  final VoidCallback? onOpen;
  final Widget? action;

  @override
  State<PlaylistCoverTile> createState() => _PlaylistCoverTileState();
}

class _PlaylistCoverTileState extends State<PlaylistCoverTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final title = MusicTrackTitle(
      title: widget.title,
      platform: widget.platform,
      color: _hovered ? p.accentInk : p.ink,
      sourceLabel: widget.isWeb
          ? tr(
              context,
              '${musicPlatformName(widget.platform)} 官网',
              '${musicPlatformName(widget.platform)} website',
            )
          : musicPlatformName(widget.platform),
    );
    final subtitle = Text(
      widget.subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: p.muted),
    );
    return TactilePress(
      onTap: widget.onOpen,
      enabled: widget.onOpen != null,
      hoverScale: 1,
      pressedScale: .975,
      onHoverChanged: (value) => setState(() => _hovered = value),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxHeight < _compactPlaylistTileHeight) {
            final scale = MediaQuery.textScalerOf(context);
            final showSubtitle =
                widget.subtitle.isNotEmpty &&
                box.maxHeight >=
                    scale.scale(14) * 1.5 + scale.scale(12) * 1.5 + 2;
            return Row(
              spacing: 8,
              children: [
                widget.cover(math.min(box.maxHeight - 4, 50), _hovered),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(child: title),
                      if (showSubtitle) Flexible(child: subtitle),
                    ],
                  ),
                ),
                ?widget.action,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, artBox) => Center(
                    child: SizedBox.square(
                      dimension: artBox.biggest.shortestSide,
                      child: AnimatedScale(
                        scale: _hovered && !Motion.reduced(context) ? 1.025 : 1,
                        curve: Motion.easeOut,
                        duration: Motion.duration(
                          context,
                          _hovered ? Motion.fast : Motion.release,
                        ),
                        child: widget.cover(
                          artBox.biggest.shortestSide,
                          _hovered,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                spacing: 4,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        title,
                        if (widget.subtitle.isNotEmpty) subtitle,
                      ],
                    ),
                  ),
                  ?widget.action,
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Detail screen for an online playlist or recommended playlist, supporting
/// back navigation, refresh, paginated tracks, and capability-truthful playback.
class CloudPlaylistDetailView extends StatelessWidget {
  const CloudPlaylistDetailView({
    required this.cloudLibrary,
    required this.section,
    required this.source,
    required this.playlist,
    required this.page,
    required this.personalized,
    required this.wide,
    required this.lowHeight,
    required this.busy,
    required this.onBack,
    required this.onRefresh,
    required this.onRetry,
    this.headerBuilder,
    this.loadOriginalCovers = true,
    this.onPlayTrack,
    this.bufferingId,
    this.playAllButton,
    this.listTools,
    this.playingId,
    super.key,
  });

  final CloudLibrary cloudLibrary;
  final CloudSection section;
  final CloudSource source;
  final AccountItem playlist;
  final CloudPage page;
  final bool personalized;
  final Widget Function(Widget)? headerBuilder;
  final bool wide;
  final bool lowHeight;
  final bool busy;
  final bool loadOriginalCovers;
  final VoidCallback onBack;
  final VoidCallback onRefresh;
  final VoidCallback onRetry;
  final ValueChanged<int>? onPlayTrack;
  final String? bufferingId;
  final Widget? playAllButton;
  final Widget? listTools;
  final String? playingId;

  Widget _layoutHeader(Widget child) => headerBuilder?.call(child) ?? child;

  Widget _backAndTools(Widget back) {
    final tools = listTools;
    if (tools == null) return back;
    return LayoutBuilder(
      builder: (_, space) => Row(
        children: [
          Expanded(child: back),
          ConstrainedBox(
            // Reserve space for Back, but let it reclaim unused label space
            // when the actions have reduced to icons.
            constraints: BoxConstraints(
              maxWidth: (space.maxWidth * .7).clamp(96, double.infinity),
            ),
            child: tools,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final compactHeader = !wide || lowHeight;
    final isRec = section == CloudSection.recommendations;
    final isAutoQq = cloudLibrary.isAutomaticQq(source);
    final seed = Object.hash(source.platform, playlist.id, playlist.name);
    final subtitle = playlist.subtitle.trim();
    final metaParts = [
      if (subtitle.isNotEmpty) subtitle,
      if (page.loaded)
        tr(
          context,
          '${page.items.length}${page.hasMore ? '+' : ''} 首',
          '${page.items.length}${page.hasMore ? '+' : ''} tracks',
        )
      else if (page.loading)
        tr(context, '正在读取曲目…', 'Loading tracks…'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _layoutHeader(
          Row(
            children: [
              Expanded(
                child: _backAndTools(
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TactilePress(
                      onTap: onBack,
                      pressedScale: 0.96,
                      child: Container(
                        key: const ValueKey('cloud-detail-back'),
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: p.panel,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.line),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.arrow_back_rounded,
                              size: 17,
                              color: p.ink,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                compactHeader && listTools != null
                                    ? tr(context, '返回歌单', 'Back')
                                    : isRec
                                    ? tr(
                                        context,
                                        '返回推荐歌单',
                                        'Back to featured playlists',
                                      )
                                    : tr(context, '返回歌单', 'Back to playlists'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: p.ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              CollectionRefreshButton(
                key: const ValueKey('cloud-detail-refresh'),
                loading: page.loading,
                onRefresh: () {
                  CloudPlaylistArt.retryMissing(source.platform);
                  onRefresh();
                },
              ),
              if (playAllButton != null &&
                  MediaQuery.sizeOf(context).width >= 560) ...[
                const SizedBox(width: 6),
                playAllButton!,
              ],
            ],
          ),
        ),
        SizedBox(height: lowHeight ? 6 : 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(compactHeader ? 16 : 20),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: p.panel.withValues(alpha: p.isDark ? .82 : .94),
              borderRadius: BorderRadius.circular(compactHeader ? 16 : 20),
              border: Border.all(color: p.line),
              boxShadow: [
                BoxShadow(
                  color: p.shadow,
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: StudioWaveBackdrop(
                    color: AccountPlatformMeta.of(source.platform).tint(p),
                    opacity: p.isDark ? .09 : .07,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(compactHeader ? 11 : 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      CloudPlaylistArt(
                        seed: seed,
                        platform: source.platform,
                        coverUrl: playlist.coverUrl,
                        loadOriginal: loadOriginalCovers,
                        size: compactHeader ? 58 : 96,
                        elevated: true,
                        showBadge: false,
                        isRecommendation: isRec,
                      ),
                      SizedBox(width: compactHeader ? 12 : 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Tooltip(
                                  message: cloudLibrary.label(source),
                                  child: AccountPlatformIcon(
                                    platform: source.platform,
                                    size: 20,
                                  ),
                                ),
                                if (isRec)
                                  AccountStatusPill(
                                    label: personalized
                                        ? tr(context, '个性化推荐', 'Made for you')
                                        : tr(context, '平台精选', 'Featured'),
                                    tone: personalized
                                        ? AccountBadgeTone.accent
                                        : AccountBadgeTone.secondary,
                                    compact: true,
                                  ),
                              ],
                            ),
                            SizedBox(height: compactHeader ? 4 : 6),
                            Text(
                              playlist.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compactHeader ? 16.5 : 21,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.45,
                                color: p.ink,
                              ),
                            ),
                            if (metaParts.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                metaParts.join('  ·  '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: compactHeader ? 12 : 12.8,
                                  color: p.muted,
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
            ),
          ),
        ),
        SizedBox(height: lowHeight ? 8 : 12),
        Expanded(
          child: CloudTracksView(
            listKey: ValueKey(
              'cloud-detail-tracks-${source.platform.name}-${playlist.id}',
            ),
            section: section,
            source: source,
            page: page,
            wide: wide,
            loadOriginalCovers: loadOriginalCovers,
            busy: busy,
            isAutomaticQq: isAutoQq,
            emptyTitle: tr(context, '该歌单暂无可展示的曲目', 'No tracks available'),
            emptyCaption: tr(
              context,
              '请确认当前账号能访问该歌单，或稍后刷新。',
              'Check access to this playlist or refresh later.',
            ),
            onRefresh: onRefresh,
            onRetry: onRetry,
            onPlayTrack: onPlayTrack,
            bufferingId: bufferingId,
            playingId: playingId,
          ),
        ),
      ],
    );
  }
}

class CloudInlineErrorBar extends StatelessWidget {
  const CloudInlineErrorBar({
    required this.message,
    required this.busy,
    required this.onRetry,
    super.key,
  });

  final String message;
  final bool busy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: p.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.danger.withValues(alpha: .30)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 15, color: p.danger),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.ink),
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 26),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: busy ? null : onRetry,
            child: Text(tr(context, '重试', 'Retry')),
          ),
        ],
      ),
    );
  }
}

class _CloudLoadingCard extends StatelessWidget {
  const _CloudLoadingCard({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduced = Motion.reduced(context);
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.line),
          boxShadow: [
            BoxShadow(
              color: p.shadow,
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (reduced)
              Icon(Icons.hourglass_top_rounded, size: 18, color: p.accentInk)
            else
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: p.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CloudMessageCard extends StatelessWidget {
  const _CloudMessageCard({
    required this.icon,
    required this.title,
    required this.caption,
    this.isError = false,
    this.actionLabel,
    this.onAction,
    this.actionDisabled = false,
  });

  final IconData icon;
  final String title;
  final String caption;
  final bool isError;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool actionDisabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: SingleChildScrollView(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 380),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isError ? p.danger.withValues(alpha: .32) : p.line,
            ),
            boxShadow: [
              BoxShadow(
                color: p.shadow,
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isError
                      ? p.danger.withValues(alpha: p.isDark ? .18 : .10)
                      : p.accentSoft,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  icon,
                  size: 21,
                  color: isError ? p.danger : p.accentInk,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: p.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                caption,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.48),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 14),
                TactilePress(
                  enabled: !actionDisabled,
                  pressedScale: 0.96,
                  child: FilledButton(
                    key: const ValueKey('cloud-empty-retry'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                    ),
                    onPressed: actionDisabled ? null : onAction,
                    child: Text(actionLabel!),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
