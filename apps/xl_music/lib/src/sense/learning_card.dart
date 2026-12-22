import 'package:material_ui/material_ui.dart';

import '../design.dart';
import '../app_language.dart' show tr;

/// A refined, lightweight interactive prompt card for XL Sense music memory.
///
/// Supports both a compact floating presentation above the player bar
/// (`compact: true`, ~380 px down to 280 px) and an inline presentation inside
/// the XL Sense view (`compact: false`).
class LearningCard extends StatelessWidget {
  const LearningCard({
    required this.question,
    required this.choices,
    required this.onChoice,
    required this.onLater,
    required this.onDismiss,
    required this.onPause,
    required this.onWrite,
    required this.contextLabel,
    this.compact = false,
    this.comparison = false,
    super.key,
  });

  final String question;
  final List<String> choices;
  final ValueChanged<int> onChoice;
  final VoidCallback onLater;
  final VoidCallback onDismiss;
  final VoidCallback onPause;
  final VoidCallback onWrite;
  final String contextLabel;
  final bool compact;
  final bool comparison;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = p.isDark;
    final gold = p.accentWarm;
    final goldInk = dark
        ? Color.lerp(gold, Colors.white, .12)!
        : Color.lerp(gold, p.ink, .16)!;
    final radius = BorderRadius.circular(compact ? 18 : 16);

    final surface = compact
        ? p.panel
        : Color.alphaBlend(gold.withValues(alpha: dark ? .045 : .03), p.panel);
    final borderColor = Color.lerp(p.line, gold, dark ? .20 : .10)!;

    final card = Semantics(
      container: true,
      label: tr(context, 'XL Sense 音乐记忆互动', 'XL Sense music memory prompt'),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: radius,
          border: Border.all(color: borderColor),
          boxShadow: compact
              ? [
                  BoxShadow(
                    color: p.shadow.withValues(alpha: dark ? .54 : .18),
                    blurRadius: dark ? 31 : 28,
                    spreadRadius: -4,
                    offset: const Offset(0, 10),
                  ),
                  BoxShadow(
                    color: gold.withValues(alpha: dark ? .09 : .05),
                    blurRadius: 16,
                    spreadRadius: -6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : [
                  BoxShadow(
                    color: p.shadow.withValues(alpha: dark ? .26 : .05),
                    blurRadius: 14,
                    spreadRadius: -5,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Material(
            type: MaterialType.transparency,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  stops: const [0.0, 0.36, 1.0],
                  colors: [
                    gold.withValues(alpha: dark ? .085 : .06),
                    gold.withValues(alpha: dark ? .02 : .012),
                    Colors.transparent,
                  ],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Subtle golden hairline shimmer along the top edge.
                  SizedBox(
                    height: 1.5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            gold.withValues(alpha: 0),
                            gold.withValues(alpha: dark ? .46 : .34),
                            gold.withValues(alpha: dark ? .18 : .12),
                            gold.withValues(alpha: 0),
                          ],
                          stops: const [0.0, 0.22, 0.65, 1.0],
                        ),
                      ),
                    ),
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) => _buildBody(
                      context: context,
                      maxWidth: constraints.maxWidth,
                      p: p,
                      gold: gold,
                      goldInk: goldInk,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (!compact) return card;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: card,
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required double maxWidth,
    required MusicPalette p,
    required Color gold,
    required Color goldInk,
  }) {
    final narrow = maxWidth < 320;
    final horizontalPadding = compact
        ? (narrow ? 13.0 : 17.0)
        : (narrow ? 13.0 : 18.0);
    final topPadding = compact
        ? (narrow ? 12.0 : 15.0)
        : (narrow ? 12.0 : 14.0);
    final bottomPadding = compact
        ? (narrow ? 9.0 : 11.0)
        : (narrow ? 11.0 : 13.0);
    final innerWidth = (maxWidth - horizontalPadding * 2).clamp(
      120.0,
      double.infinity,
    );
    final trimmedContext = contextLabel.trim();
    final trimmedQuestion = question.trim();
    final showInlineContext = trimmedContext.isNotEmpty && !narrow;
    final showStackedContext = trimmedContext.isNotEmpty && narrow;

    final badgeLabel = !compact && maxWidth >= 390
        ? tr(context, 'XL Sense · 音乐记忆', 'XL Sense · Memory')
        : 'XL Sense';

    Widget choice(int i, {bool paired = false}) => _LearningChoiceChip(
      label: choices[i],
      compact: compact,
      maxWidth: innerWidth,
      palette: p,
      gold: gold,
      goldInk: goldInk,
      letter: paired && i < 2 ? (i == 0 ? 'A' : 'B') : null,
      secondary: paired && i >= 2,
      onTap: () => onChoice(i),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topPadding,
        horizontalPadding,
        bottomPadding,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _SenseBadge(
                label: badgeLabel,
                gold: gold,
                goldInk: goldInk,
                isDark: p.isDark,
              ),
              if (showInlineContext) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: _ContextCaption(label: trimmedContext, palette: p),
                ),
              ],
            ],
          ),
          if (showStackedContext) ...[
            const SizedBox(height: 6),
            _ContextCaption(label: trimmedContext, palette: p),
          ],
          SizedBox(height: compact ? 8 : 10),
          Text(
            trimmedQuestion,
            style: TextStyle(
              color: p.ink,
              fontSize: compact
                  ? (narrow ? 14.0 : 15.0)
                  : (narrow ? 14.0 : 15.0),
              fontWeight: FontWeight.w600,
              height: 1.45,
              letterSpacing: -0.15,
              fontFamilyFallback: musicFontFallback,
            ),
          ),
          if (choices.isNotEmpty) ...[
            SizedBox(height: compact ? 10 : 12),
            if (comparison && choices.length == 4 && innerWidth >= 220)
              Column(
                children: [
                  for (final start in [0, 2]) ...[
                    if (start == 2) const SizedBox(height: 7),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: choice(start, paired: true)),
                          const SizedBox(width: 8),
                          Expanded(child: choice(start + 1, paired: true)),
                        ],
                      ),
                    ),
                  ],
                ],
              )
            else
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [for (var i = 0; i < choices.length; i++) choice(i)],
              ),
          ],
          SizedBox(height: compact ? 10 : 12),
          Container(
            height: 1,
            color: p.line.withValues(alpha: p.isDark ? .68 : .8),
          ),
          SizedBox(height: compact ? 6 : 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              _CardActionButton(
                label: tr(context, '自己说说', 'Write my own'),
                icon: Icons.edit_outlined,
                emphasized: true,
                compact: compact,
                palette: p,
                gold: gold,
                goldInk: goldInk,
                onTap: onWrite,
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: narrow ? 0 : 2,
                runSpacing: 2,
                children: [
                  _CardActionButton(
                    label: tr(context, '稍后', 'Later'),
                    compact: compact,
                    palette: p,
                    gold: gold,
                    goldInk: goldInk,
                    onTap: onLater,
                  ),
                  _CardActionButton(
                    label: tr(context, '忽略', 'Dismiss'),
                    compact: compact,
                    palette: p,
                    gold: gold,
                    goldInk: goldInk,
                    onTap: onDismiss,
                  ),
                  _CardActionButton(
                    label: tr(context, '暂停互动', 'Pause prompts'),
                    compact: compact,
                    palette: p,
                    gold: gold,
                    goldInk: goldInk,
                    onTap: onPause,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SenseBadge extends StatelessWidget {
  const _SenseBadge({
    required this.label,
    required this.gold,
    required this.goldInk,
    required this.isDark,
  });

  final String label;
  final Color gold;
  final Color goldInk;
  final bool isDark;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: gold.withValues(alpha: isDark ? .14 : .09),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: gold.withValues(alpha: isDark ? .28 : .20)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome_rounded, size: 11.5, color: goldInk),
          const SizedBox(width: 4.5),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(
              color: goldInk,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              height: 1.2,
              letterSpacing: 0.1,
              fontFamilyFallback: musicFontFallback,
            ),
          ),
        ],
      ),
    ),
  );
}

class _ContextCaption extends StatelessWidget {
  const _ContextCaption({required this.label, required this.palette});

  final String label;
  final MusicPalette palette;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.music_note_rounded, size: 12, color: palette.subtle),
        const SizedBox(width: 3.5),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: TextStyle(
              color: palette.muted,
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              height: 1.25,
              fontFamilyFallback: musicFontFallback,
            ),
          ),
        ),
      ],
    ),
  );
}

class _LearningChoiceChip extends StatefulWidget {
  const _LearningChoiceChip({
    required this.label,
    this.letter,
    required this.secondary,
    required this.compact,
    required this.maxWidth,
    required this.palette,
    required this.gold,
    required this.goldInk,
    required this.onTap,
  });

  final String label;
  final String? letter;
  final bool secondary;
  final bool compact;
  final double maxWidth;
  final MusicPalette palette;
  final Color gold;
  final Color goldInk;
  final VoidCallback onTap;

  @override
  State<_LearningChoiceChip> createState() => _LearningChoiceChipState();
}

class _LearningChoiceChipState extends State<_LearningChoiceChip> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final dark = p.isDark;
    final gold = widget.gold;
    final active = _hovered || _focused || _pressed;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 140);
    final radius = BorderRadius.circular(widget.compact ? 10 : 11);

    final featured = widget.letter != null;
    final fill = _pressed
        ? Color.alphaBlend(
            gold.withValues(alpha: dark ? .22 : .15),
            p.panelHover,
          )
        : active
        ? Color.alphaBlend(
            gold.withValues(alpha: dark ? .15 : .10),
            p.panelHover,
          )
        : Color.alphaBlend(
            gold.withValues(alpha: featured ? (dark ? .14 : .085) : 0),
            featured ? p.panel : p.panelMuted,
          );

    final border = _focused
        ? gold.withValues(alpha: dark ? .72 : .64)
        : active
        ? gold.withValues(alpha: dark ? .46 : .38)
        : Color.lerp(p.line, gold, featured ? .38 : .04)!;

    return Semantics(
      button: true,
      label: widget.label,
      child: AnimatedScale(
        scale: reduced || !_pressed ? 1.0 : 0.975,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            onHover: (v) {
              if (_hovered != v) setState(() => _hovered = v);
            },
            onHighlightChanged: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            onFocusChange: (v) {
              if (_focused != v) setState(() => _focused = v);
            },
            borderRadius: radius,
            splashFactory: NoSplash.splashFactory,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            focusColor: Colors.transparent,
            mouseCursor: SystemMouseCursors.click,
            child: AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              constraints: BoxConstraints(
                minHeight: featured
                    ? 44
                    : widget.compact
                    ? 30
                    : 32,
                maxWidth: widget.maxWidth,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 10.5 : 12,
                vertical: widget.compact ? 5.5 : 6.5,
              ),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: radius,
                border: Border.all(color: border, width: _focused ? 1.3 : 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: widget.secondary
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (widget.letter case final letter?) ...[
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: gold.withValues(alpha: .2),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        letter,
                        style: TextStyle(
                          color: widget.goldInk,
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Tooltip(
                      message: widget.label,
                      child: Text(
                        widget.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.secondary && !active ? p.muted : p.ink,
                          fontSize: widget.compact ? 12.5 : 13,
                          fontWeight: featured
                              ? FontWeight.w600
                              : FontWeight.w500,
                          height: 1.3,
                          fontFamilyFallback: musicFontFallback,
                        ),
                      ),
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
}

class _CardActionButton extends StatefulWidget {
  const _CardActionButton({
    required this.label,
    required this.compact,
    required this.palette,
    required this.gold,
    required this.goldInk,
    required this.onTap,
    this.icon,
    this.emphasized = false,
  });

  final String label;
  final IconData? icon;
  final bool emphasized;
  final bool compact;
  final MusicPalette palette;
  final Color gold;
  final Color goldInk;
  final VoidCallback onTap;

  @override
  State<_CardActionButton> createState() => _CardActionButtonState();
}

class _CardActionButtonState extends State<_CardActionButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final dark = p.isDark;
    final gold = widget.gold;
    final active = _hovered || _focused || _pressed;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 130);
    final radius = BorderRadius.circular(8);

    final Color bg;
    final Color fg;
    final Border? border;
    if (widget.emphasized) {
      bg = _pressed
          ? gold.withValues(alpha: dark ? .22 : .16)
          : active
          ? gold.withValues(alpha: dark ? .16 : .12)
          : gold.withValues(alpha: dark ? .09 : .065);
      fg = widget.goldInk;
      border = Border.all(
        color: gold.withValues(
          alpha: _focused
              ? (dark ? .65 : .55)
              : active
              ? (dark ? .36 : .28)
              : (dark ? .20 : .16),
        ),
      );
    } else {
      bg = _pressed
          ? p.panelHover
          : active
          ? p.panelMuted
          : Colors.transparent;
      fg = active ? p.ink : p.subtle;
      border = _focused
          ? Border.all(color: gold.withValues(alpha: dark ? .55 : .45))
          : null;
    }

    return Semantics(
      button: true,
      label: widget.label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (v) {
            if (_hovered != v) setState(() => _hovered = v);
          },
          onHighlightChanged: (v) {
            if (_pressed != v) setState(() => _pressed = v);
          },
          onFocusChange: (v) {
            if (_focused != v) setState(() => _focused = v);
          },
          borderRadius: radius,
          splashFactory: NoSplash.splashFactory,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: Colors.transparent,
          mouseCursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 28),
            padding: EdgeInsets.symmetric(
              horizontal: widget.emphasized ? 9 : 7,
              vertical: 4,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: radius,
              border: border,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[
                  Icon(
                    widget.icon,
                    size: widget.compact ? 13 : 13.5,
                    color: fg,
                  ),
                  const SizedBox(width: 4.5),
                ],
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: widget.compact ? 11.5 : 12,
                      fontWeight: widget.emphasized
                          ? FontWeight.w600
                          : FontWeight.w500,
                      height: 1.25,
                      fontFamilyFallback: musicFontFallback,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
