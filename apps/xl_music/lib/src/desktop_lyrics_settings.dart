import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'desktop_lyrics.dart';
import 'design.dart';
import 'motion.dart';

const _website = 'https://gc.xinglanzhenke.com/';
const _controlsChannel = MethodChannel('com.xinglanzhenke.xlmusic/controls');

const _lyricColors = [
  (hex: 0xf4e8d4, zh: '暖米白', en: 'Warm ivory'),
  (hex: 0xffffff, zh: '纯白', en: 'Pure white'),
  (hex: 0xffd45a, zh: '琥珀黄', en: 'Amber'),
  (hex: 0x87edcb, zh: '薄荷绿', en: 'Mint'),
  (hex: 0x92caff, zh: '晴空蓝', en: 'Sky blue'),
  (hex: 0xffa2bb, zh: '樱花粉', en: 'Blossom pink'),
  (hex: 0x172136, zh: '深海蓝', en: 'Deep navy'),
];

AnimationStyle _dialogMotion(BuildContext context) => AnimationStyle(
  duration: Motion.duration(context, Motion.smooth),
  reverseDuration: Motion.duration(context, Motion.menu),
  curve: Motion.easeOut,
  reverseCurve: Curves.easeInCubic,
);

Future<void> showDesktopLyricsSettings(
  BuildContext context,
  DesktopLyricsController controller,
) => showDialog<void>(
  context: context,
  animationStyle: _dialogMotion(context),
  builder: (_) => _DesktopLyricsDialog(controller: controller),
);

class _DesktopLyricsDialog extends StatelessWidget {
  const _DesktopLyricsDialog({required this.controller});

  final DesktopLyricsController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      String t(String zh, String en) => tr(context, zh, en);
      final a = controller.appearance;
      final p = context.palette;
      final screen = MediaQuery.sizeOf(context);
      final tight = screen.width < 460 || screen.height < 500;
      final hInset = screen.width < 420 ? 12.0 : 24.0;
      final vInset = screen.height < 500 ? 12.0 : 24.0;
      final radius = tight ? 18.0 : 22.0;
      final bodyPad = tight ? 14.0 : 20.0;
      final credit = t(
        '本应用的桌面歌词由「歌词桌面」提供。如需更多功能，请前往歌词桌面官网下载。',
        'Powered by Lyrics Desktop. For more features, download the full app from its official website.',
      );

      return Dialog(
        backgroundColor: p.panel,
        surfaceTintColor: Colors.transparent,
        elevation: p.isDark ? 16 : 12,
        shadowColor: p.shadow,
        insetPadding: EdgeInsets.symmetric(
          horizontal: hInset,
          vertical: vInset,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: p.line),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(
              440.0,
              math.max(280.0, screen.width - hInset * 2),
            ),
            maxHeight: math.min(
              680.0,
              math.max(240.0, screen.height - vInset * 2),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DialogHeader(
                  icon: Icons.subtitles_outlined,
                  title: t('桌面歌词与灵动岛', 'Desktop Lyrics & Island'),
                  tight: tight,
                  onClose: () => Navigator.pop(context),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  color: p.line.withValues(alpha: p.isDark ? .85 : .75),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      bodyPad,
                      tight ? 12 : 16,
                      bodyPad,
                      tight ? 12 : 16,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _SectionCard(
                          children: [
                            _ToggleRow(
                              icon: Icons.crop_7_5_rounded,
                              title: t('灵动岛', 'Island'),
                              description: t(
                                '鼠标悬停展开，移开收起',
                                'Hover to expand, move away to collapse',
                              ),
                              value: a.island,
                              tight: tight,
                              onChanged: (v) =>
                                  controller.updateAppearance(island: v),
                            ),
                            if (a.island)
                              _IslandStylePicker(
                                tight: tight,
                                attached: a.attachToNotch,
                                onChanged: (value) => controller
                                    .updateAppearance(attachToNotch: value),
                              ),
                          ],
                        ),
                        SizedBox(height: tight ? 10 : 12),
                        _SectionCard(
                          children: [
                            _ToggleRow(
                              icon: Icons.desktop_mac_outlined,
                              title: t('桌面歌词', 'Desktop lyrics'),
                              value: a.desktop,
                              tight: tight,
                              onChanged: (v) =>
                                  controller.updateAppearance(desktop: v),
                            ),
                            AnimatedSize(
                              duration: Motion.duration(context, Motion.smooth),
                              curve: Motion.easeOut,
                              alignment: Alignment.topCenter,
                              child: !a.desktop
                                  ? const SizedBox.shrink()
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        const _CardDivider(),
                                        _ToggleRow(
                                          icon: Icons.music_note_rounded,
                                          title: t(
                                            '显示歌名和歌手',
                                            'Show title and artist',
                                          ),
                                          value: a.info,
                                          tight: tight,
                                          onChanged: (v) => controller
                                              .updateAppearance(info: v),
                                        ),
                                        const _CardDivider(),
                                        _ToggleRow(
                                          icon: a.locked
                                              ? Icons.lock_outline_rounded
                                              : Icons.lock_open_rounded,
                                          title: t('锁定面板', 'Lock panel'),
                                          description: a.locked
                                              ? t(
                                                  '已锁定，鼠标可穿透',
                                                  'Clicks pass through the locked panel',
                                                )
                                              : t(
                                                  '拖动面板可移动，拖动右下角可缩放',
                                                  'Drag to move or resize from the lower right',
                                                ),
                                          value: a.locked,
                                          tight: tight,
                                          onChanged: (v) => controller
                                              .updateAppearance(locked: v),
                                        ),
                                        const _CardDivider(),
                                        _AlignmentRow(
                                          label: t('对齐方式', 'Alignment'),
                                          value: a.alignment,
                                          tight: tight,
                                          onChanged: (v) => controller
                                              .updateAppearance(alignment: v),
                                        ),
                                        const _CardDivider(),
                                        _ColorPickerSection(
                                          label: t('歌词颜色', 'Color'),
                                          value: a.color,
                                          tight: tight,
                                          onChanged: (v) => controller
                                              .updateAppearance(color: v),
                                        ),
                                        const _CardDivider(),
                                        _SliderSetting(
                                          icon: Icons.text_fields_rounded,
                                          label: t('字号', 'Font size'),
                                          value: a.size,
                                          min: 14,
                                          max: 64,
                                          suffix: ' pt',
                                          tight: tight,
                                          onChanged: (v) => controller
                                              .updateAppearance(size: v),
                                        ),
                                        const _CardDivider(),
                                        _SliderSetting(
                                          icon: Icons.opacity_rounded,
                                          label: t('背景不透明度', 'Opacity'),
                                          value: a.opacity,
                                          min: 0,
                                          max: 100,
                                          suffix: '%',
                                          tight: tight,
                                          onChanged: (v) => controller
                                              .updateAppearance(opacity: v),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        ),
                        if (controller.error case final error?) ...[
                          SizedBox(height: tight ? 10 : 12),
                          _ErrorBanner(message: error),
                        ],
                        SizedBox(height: tight ? 10 : 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 8,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  Icons.info_outline_rounded,
                                  size: 15,
                                  color: p.subtle,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  credit,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.5,
                                    color: p.subtle,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  color: p.line.withValues(alpha: p.isDark ? .85 : .75),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    tight ? 12 : 16,
                    tight ? 10 : 12,
                    tight ? 14 : 18,
                    tight ? 10 : 14,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: 8,
                    children: [
                      Flexible(
                        child: TextButton.icon(
                          style: actionButtonStyle,
                          onPressed: () => _showWebsiteDialog(context, credit),
                          icon: const Icon(Icons.open_in_new_rounded, size: 15),
                          label: Text(
                            t('更多设置', 'More settings'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      FilledButton(
                        style: actionButtonStyle.copyWith(
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 20),
                          ),
                        ),
                        onPressed: () => Navigator.pop(context),
                        child: Text(t('完成', 'Done')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Future<void> _showWebsiteDialog(
  BuildContext context,
  String credit,
) => showDialog<void>(
  context: context,
  animationStyle: _dialogMotion(context),
  builder: (ctx) {
    String t(String zh, String en) => tr(ctx, zh, en);
    final p = ctx.palette;
    final screen = MediaQuery.sizeOf(ctx);
    final tight = screen.width < 460 || screen.height < 500;
    final hInset = screen.width < 420 ? 12.0 : 24.0;
    final vInset = screen.height < 500 ? 12.0 : 24.0;
    final radius = tight ? 18.0 : 22.0;

    return Dialog(
      backgroundColor: p.panel,
      surfaceTintColor: Colors.transparent,
      elevation: p.isDark ? 16 : 12,
      shadowColor: p.shadow,
      insetPadding: EdgeInsets.symmetric(horizontal: hInset, vertical: vInset),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: p.line),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: math.min(420.0, math.max(260.0, screen.width - hInset * 2)),
          maxHeight: math.min(
            420.0,
            math.max(220.0, screen.height - vInset * 2),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DialogHeader(
                icon: Icons.public_rounded,
                title: t('歌词桌面官网', 'Lyrics Desktop'),
                tight: tight,
                onClose: () => Navigator.pop(ctx),
              ),
              Divider(
                height: 1,
                thickness: 1,
                color: p.line.withValues(alpha: p.isDark ? .85 : .75),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(tight ? 16 : 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        credit,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.55,
                          color: p.muted,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                        decoration: BoxDecoration(
                          color: p.panelMuted,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: p.line),
                        ),
                        child: Row(
                          spacing: 8,
                          children: [
                            Icon(
                              Icons.link_rounded,
                              size: 16,
                              color: p.accentInk,
                            ),
                            Expanded(
                              child: SelectableText(
                                _website,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: p.ink,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: t('复制链接', 'Copy link'),
                              style: IconButton.styleFrom(
                                minimumSize: const Size.square(32),
                                fixedSize: const Size.square(32),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => guard(ctx, () async {
                                await Clipboard.setData(
                                  const ClipboardData(text: _website),
                                );
                                if (ctx.mounted) {
                                  message(
                                    ctx,
                                    t('已复制官网链接', 'Website link copied'),
                                  );
                                }
                              }),
                              icon: Icon(
                                Icons.copy_rounded,
                                size: 15,
                                color: p.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(
                height: 1,
                thickness: 1,
                color: p.line.withValues(alpha: p.isDark ? .85 : .75),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  tight ? 14 : 18,
                  tight ? 10 : 12,
                  tight ? 14 : 18,
                  tight ? 10 : 14,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      style: actionButtonStyle,
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(t('返回', 'Back')),
                    ),
                    Flexible(
                      child: FilledButton.icon(
                        style: actionButtonStyle.copyWith(
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 16),
                          ),
                        ),
                        onPressed: () => guard(ctx, () async {
                          await _controlsChannel.invokeMethod<void>(
                            'openLyricsWebsite',
                            _website,
                          );
                        }),
                        icon: const Icon(Icons.open_in_new_rounded, size: 15),
                        label: Text(
                          t('前往官网下载', 'Visit website'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  },
);

class _DialogHeader extends StatelessWidget {
  const _DialogHeader({
    required this.icon,
    required this.title,
    required this.tight,
    required this.onClose,
  });

  final IconData icon;
  final String title;
  final bool tight;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        tight ? 16 : 20,
        tight ? 12 : 16,
        tight ? 10 : 14,
        tight ? 10 : 14,
      ),
      child: Row(
        spacing: 11,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: p.accentSoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: p.accent.withValues(alpha: p.isDark ? .30 : .22),
              ),
            ),
            child: SizedBox.square(
              dimension: tight ? 28 : 30,
              child: Icon(icon, size: 17, color: p.accentInk),
            ),
          ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: p.ink,
                  fontSize: tight ? 16 : 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  fontFamilyFallback: musicFontFallback,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: tr(context, '关闭', 'Close'),
            style: IconButton.styleFrom(
              minimumSize: const Size.square(34),
              fixedSize: const Size.square(34),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onClose,
            icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class _IslandStylePicker extends StatelessWidget {
  const _IslandStylePicker({
    required this.attached,
    required this.tight,
    required this.onChanged,
  });

  final bool attached;
  final bool tight;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget option(bool notch, String label) {
      final selected = attached == notch;
      return Expanded(
        child: Semantics(
          selected: selected,
          child: TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              backgroundColor: selected ? p.panel : null,
              foregroundColor: selected ? p.accentInk : p.muted,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
            onPressed: () {
              if (!selected) onChanged(notch);
            },
            child: Text(label),
          ),
        ),
      );
    }

    final inset = tight ? 14.0 : 16.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 0, inset, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: p.line.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                option(false, tr(context, '悬浮胶囊', 'Capsule')),
                option(true, tr(context, '贴合刘海', 'Notch')),
              ],
            ),
          ),
          if (attached)
            Text(
              tr(
                context,
                '无刘海的屏幕会自动使用悬浮胶囊',
                'Displays without a notch use the floating capsule.',
              ),
              style: TextStyle(fontSize: 12, color: p.muted),
            ),
        ],
      ),
    );
  }
}

class _CardDivider extends StatelessWidget {
  const _CardDivider();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Divider(
      height: 1,
      thickness: 1,
      indent: 14,
      endIndent: 14,
      color: p.line.withValues(alpha: p.isDark ? .80 : .75),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.tight,
    required this.onChanged,
    this.description,
  });

  final IconData icon;
  final String title;
  final String? description;
  final bool value;
  final bool tight;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tight ? 14 : 16,
        vertical: tight ? 9 : 11,
      ),
      child: Row(
        spacing: 10,
        children: [
          SizedBox(width: 20, child: Icon(icon, size: 17, color: p.muted)),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
                if (description case final detail?)
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: p.subtle,
                    ),
                  ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _AlignmentRow extends StatelessWidget {
  const _AlignmentRow({
    required this.label,
    required this.value,
    required this.tight,
    required this.onChanged,
  });

  final String label;
  final String value;
  final bool tight;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final options = [
      (
        id: 'left',
        icon: Icons.format_align_left_rounded,
        tooltip: tr(context, '左对齐', 'Left'),
      ),
      (
        id: 'center',
        icon: Icons.format_align_center_rounded,
        tooltip: tr(context, '居中', 'Center'),
      ),
      (
        id: 'right',
        icon: Icons.format_align_right_rounded,
        tooltip: tr(context, '右对齐', 'Right'),
      ),
    ];

    final index = options.indexWhere((o) => o.id == value).clamp(0, 2);
    final alignX = index == 0
        ? -1.0
        : index == 1
        ? 0.0
        : 1.0;

    final control = Container(
      height: 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.isDark ? p.panel : Color.lerp(p.panelMuted, p.line, .45),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.line),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedAlign(
              duration: Motion.duration(context, Motion.page),
              curve: Motion.emphasized,
              alignment: Alignment(alignX, 0),
              child: FractionallySizedBox(
                widthFactor: 1 / options.length,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.isDark ? p.panelHover : p.panel,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: p.accent.withValues(alpha: p.isDark ? .30 : .22),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: p.shadow.withValues(alpha: p.isDark ? .30 : .10),
                        blurRadius: 6,
                        offset: const Offset(0, 1.5),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final option in options)
                Expanded(
                  child: Tooltip(
                    message: option.tooltip,
                    child: Semantics(
                      button: true,
                      selected: value == option.id,
                      label: option.tooltip,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => onChanged(option.id),
                        child: Center(
                          child: Icon(
                            option.icon,
                            size: 17,
                            color: value == option.id ? p.accentInk : p.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    final heading = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        SizedBox(
          width: 20,
          child: Icon(
            Icons.format_align_left_rounded,
            size: 17,
            color: p.muted,
          ),
        ),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: p.ink,
            ),
          ),
        ),
      ],
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tight ? 14 : 16,
        vertical: tight ? 10 : 12,
      ),
      child: LayoutBuilder(
        builder: (context, bounds) {
          if (bounds.maxWidth < 270) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [heading, control],
            );
          }
          return Row(
            spacing: 12,
            children: [
              Expanded(child: heading),
              SizedBox(width: 136, child: control),
            ],
          );
        },
      ),
    );
  }
}

class _ColorPickerSection extends StatelessWidget {
  const _ColorPickerSection({
    required this.label,
    required this.value,
    required this.tight,
    required this.onChanged,
  });

  final String label;
  final int value;
  final bool tight;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tight ? 14 : 16,
        vertical: tight ? 10 : 12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 10,
            children: [
              SizedBox(
                width: 20,
                child: Icon(Icons.palette_outlined, size: 17, color: p.muted),
              ),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, bounds) {
              final swatches = [
                for (final item in _lyricColors)
                  _LyricColorSwatch(
                    hex: item.hex,
                    name: tr(context, item.zh, item.en),
                    selected: value == item.hex,
                    onTap: () => onChanged(item.hex),
                  ),
              ];
              if (bounds.maxWidth < _lyricColors.length * 36) {
                return Wrap(spacing: 8, runSpacing: 8, children: swatches);
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: swatches,
              );
            },
          ),
        ],
      ),
    );
  }
}

class _LyricColorSwatch extends StatelessWidget {
  const _LyricColorSwatch({
    required this.hex,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final int hex;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = Color(0xff000000 | hex);
    final isDarkSwatch = hex == 0x172136;
    final innerBorder = isDarkSwatch
        ? Colors.white.withValues(alpha: p.isDark ? .26 : .14)
        : (p.isDark
              ? Colors.white.withValues(alpha: .16)
              : p.lineStrong.withValues(alpha: .85));

    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: selected,
        label: name,
        child: TactilePress(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          pressedScale: .90,
          hoverScale: 1.10,
          child: AnimatedContainer(
            duration: Motion.duration(context, Motion.normal),
            curve: Motion.emphasized,
            width: 34,
            height: 34,
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? p.accentInk
                    : p.accentInk.withValues(alpha: 0),
                width: 2,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: (isDarkSwatch ? p.accent : color).withValues(
                          alpha: p.isDark ? .38 : .30,
                        ),
                        blurRadius: 10,
                        spreadRadius: -2,
                      ),
                    ]
                  : null,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: Border.all(color: innerBorder),
              ),
              child: AnimatedScale(
                scale: selected ? 1 : 0,
                duration: Motion.duration(context, Motion.normal),
                curve: selected ? Motion.spring : Motion.easeOut,
                child: Icon(
                  Icons.check_rounded,
                  size: 16,
                  color: isDarkSwatch ? Colors.white : const Color(0xff142029),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SliderSetting extends StatefulWidget {
  const _SliderSetting({
    required this.icon,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.suffix,
    required this.tight,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final int value;
  final int min;
  final int max;
  final String suffix;
  final bool tight;
  final ValueChanged<int> onChanged;

  @override
  State<_SliderSetting> createState() => _SliderSettingState();
}

class _SliderSettingState extends State<_SliderSetting> {
  double? _draft;

  @override
  void didUpdateWidget(covariant _SliderSetting oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _draft = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final current = (_draft ?? widget.value.toDouble()).clamp(
      widget.min.toDouble(),
      widget.max.toDouble(),
    );
    final readout = '${current.round()}${widget.suffix}';

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.tight ? 14 : 16,
        widget.tight ? 10 : 12,
        widget.tight ? 14 : 16,
        widget.tight ? 6 : 8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 10,
            children: [
              SizedBox(
                width: 20,
                child: Icon(widget.icon, size: 17, color: p.muted),
              ),
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ),
              Container(
                constraints: const BoxConstraints(minWidth: 52),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.panel,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: p.line),
                ),
                child: Text(
                  readout,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: p.accentInk,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                trackHeight: 4,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              ),
              child: Slider(
                value: current,
                min: widget.min.toDouble(),
                max: widget.max.toDouble(),
                semanticFormatterCallback: (v) =>
                    '${v.round()}${widget.suffix}',
                onChanged: (v) => setState(() => _draft = v.roundToDouble()),
                onChangeEnd: (v) {
                  final rounded = v.round();
                  setState(() => _draft = null);
                  widget.onChanged(rounded);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: p.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.danger.withValues(alpha: .32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline_rounded, size: 16, color: p.danger),
          ),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, height: 1.45, color: p.danger),
            ),
          ),
        ],
      ),
    );
  }
}
