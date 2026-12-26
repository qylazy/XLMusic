part of 'page.dart';

class _MemoryEntryButton extends StatelessWidget {
  const _MemoryEntryButton({
    required this.active,
    required this.narrow,
    required this.onPressed,
  });

  final bool active;
  final bool narrow;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final label = tr(context, '音乐记忆', 'Music memory');
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: OutlinedButton.icon(
          key: const ValueKey('sense-memory-entry'),
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 36),
            fixedSize: const Size.fromHeight(36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 12),
            backgroundColor: active ? p.accentSoft : p.panel,
            foregroundColor: active ? p.accentInk : p.ink,
            side: BorderSide(
              color: active ? p.accent.withValues(alpha: .55) : p.lineStrong,
            ),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFamilyFallback: musicFontFallback,
            ),
            shape: const RoundedRectangleBorder(
              borderRadius: actionButtonRadius,
            ),
          ),
          icon: Icon(
            active ? Icons.auto_awesome_rounded : Icons.auto_awesome_outlined,
            size: 16,
          ),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

class _SenseOptionsButton extends StatelessWidget {
  const _SenseOptionsButton({
    required this.connected,
    required this.aiAvailable,
    required this.aiProviderLabel,
    required this.refresh,
    required this.search,
    required this.ai,
    required this.onRefreshChanged,
    required this.onSearchChanged,
    required this.onAiChanged,
  });

  final bool connected;
  final bool aiAvailable;
  final String? aiProviderLabel;
  final bool refresh;
  final bool search;
  final bool ai;
  final ValueChanged<bool> onRefreshChanged;
  final ValueChanged<bool> onSearchChanged;
  final ValueChanged<bool> onAiChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    final activeCount =
        (connected && refresh ? 1 : 0) +
        (connected && search ? 1 : 0) +
        (aiAvailable && ai ? 1 : 0);
    final optionCount = (connected ? 2 : 0) + (aiAvailable ? 1 : 0);
    final label = t('选歌选项', 'Mix options');

    return PlaybackPopover(
      key: const ValueKey('sense-options'),
      label: label,
      icon: Icons.tune_rounded,
      above: false,
      openOnHover: false,
      selected: activeCount > 0,
      width: 312,
      preferredHeight: 62.0 + optionCount * 66.0,
      panelRadius: 16,
      builder: (context, close) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  activeCount == 0
                      ? t('本地处理', 'On device')
                      : t('已开 $activeCount 项', '$activeCount on'),
                  style: TextStyle(
                    color: activeCount == 0 ? p.subtle : p.accentInk,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Divider(height: 1, color: p.line),
            if (connected) ...[
              _OptionMenuRow(
                icon: Icons.cloud_download_outlined,
                title: hasDesktopWorkspace
                    ? t('加入平台收藏和歌单', 'Include platform music')
                    : t('载入平台歌单', 'Load playlists'),
                subtitle: hasDesktopWorkspace
                    ? t('不限额度时读取全部', 'Load all with unlimited budget')
                    : null,
                value: refresh,
                onChanged: onRefreshChanged,
              ),
              Divider(height: 1, color: p.line),
              _OptionMenuRow(
                icon: Icons.travel_explore_rounded,
                title: t('联网找歌', 'Search catalogs'),
                value: search,
                onChanged: onSearchChanged,
              ),
            ],
            if (aiAvailable) ...[
              if (connected) Divider(height: 1, color: p.line),
              _OptionMenuRow(
                icon: Icons.auto_awesome_rounded,
                title: t('AI 理解与选歌', 'AI requests and picks'),
                subtitle: t(
                  '${aiProviderLabel ?? 'AI'} · 消耗 token',
                  '${aiProviderLabel ?? 'AI'} · Uses tokens',
                ),
                value: ai,
                onChanged: onAiChanged,
              ),
            ],
          ],
        ),
      ),
      trigger: hasDesktopWorkspace
          ? Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: p.isDark ? p.panelMuted : p.panel,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  Icon(Icons.tune_rounded, size: 15, color: p.muted),
                  Text(
                    t('选项', 'Options'),
                    style: TextStyle(fontSize: 12, color: p.ink),
                  ),
                  if (activeCount > 0)
                    Text(
                      '· $activeCount',
                      style: TextStyle(fontSize: 12, color: p.accentInk),
                    ),
                ],
              ),
            )
          : Container(
              constraints: const BoxConstraints(minHeight: 34),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: activeCount > 0 ? p.accentSoft : p.panel,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: activeCount > 0
                      ? p.accent.withValues(alpha: .55)
                      : p.lineStrong,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  Icon(
                    Icons.tune_rounded,
                    size: 15,
                    color: activeCount > 0 ? p.accentInk : p.muted,
                  ),
                  Text(
                    activeCount > 0 ? '$label · $activeCount' : label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: activeCount > 0 ? p.accentInk : p.ink,
                    ),
                  ),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 16,
                    color: activeCount > 0 ? p.accentInk : p.muted,
                  ),
                ],
              ),
            ),
    );
  }
}

class _OptionMenuRow extends StatelessWidget {
  const _OptionMenuRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 2),
        child: Row(
          spacing: 10,
          children: [
            Icon(icon, size: 18, color: value ? p.accentInk : p.muted),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle case final hint?)
                    Text(
                      hint,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 11.5,
                        height: 1.35,
                      ),
                    ),
                ],
              ),
            ),
            Switch(
              value: value,
              onChanged: onChanged,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickSceneChip extends StatefulWidget {
  const _QuickSceneChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  State<_QuickSceneChip> createState() => _QuickSceneChipState();
}

class _QuickSceneChipState extends State<_QuickSceneChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = widget.onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: TactilePress(
        enabled: enabled,
        onTap: widget.onPressed,
        pressedScale: .96,
        hoverScale: 1.025,
        borderRadius: BorderRadius.circular(11),
        onHoverChanged: (v) => setState(() => _hovered = v),
        child: AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          curve: Motion.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered && enabled ? p.accentSoft : p.panelMuted,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: _hovered && enabled
                  ? p.accent.withValues(alpha: p.isDark ? .38 : .30)
                  : p.line,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(
                widget.icon,
                size: 15,
                color: enabled ? p.accentInk : p.subtle,
              ),
              Text(
                widget.label,
                style: TextStyle(
                  color: enabled ? (_hovered ? p.accentInk : p.ink) : p.subtle,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
