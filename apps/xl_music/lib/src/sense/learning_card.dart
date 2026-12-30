import 'package:material_ui/material_ui.dart';

import '../app_language.dart' show tr;
import '../design.dart';

/// One decision per card. Outcomes stay visible without a hover or a second
/// dialog, including when the window is narrow or text is magnified.
class LearningCard extends StatelessWidget {
  const LearningCard({
    required this.question,
    required this.choices,
    required this.effects,
    required this.onChoice,
    required this.onLater,
    required this.onDismiss,
    required this.onPause,
    required this.onWrite,
    required this.contextLabel,
    this.hasNeutralChoice = false,
    this.compact = false,
    this.comparison = false,
    super.key,
  }) : assert(choices.length == effects.length);

  final String question, contextLabel;
  final List<String> choices, effects;
  final ValueChanged<int> onChoice;
  final VoidCallback onLater, onDismiss, onPause, onWrite;
  final bool compact, comparison, hasNeutralChoice;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    Widget option(int i) {
      final paired = comparison && i < 2;
      final label = choices[i];
      final detail = effects[i];
      return OutlinedButton(
        onPressed: () => onChoice(i),
        style:
            OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              backgroundColor: p.panelMuted,
              foregroundColor: p.ink,
              side: BorderSide(color: p.line),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              minimumSize: const Size(0, 38),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ).copyWith(
              side: WidgetStateProperty.resolveWith(
                (states) => BorderSide(
                  color:
                      states.contains(WidgetState.focused) ||
                          states.contains(WidgetState.hovered)
                      ? p.accentInk
                      : p.line,
                ),
              ),
            ),
        child: Row(
          children: [
            if (paired) ...[
              Text(
                i == 0 ? 'A' : 'B',
                style: TextStyle(
                  color: p.accentInk,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  color: p.ink,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
            ),
            if (detail.isNotEmpty) ...[
              const SizedBox(width: 8),
              Flexible(
                fit: FlexFit.tight,
                child: Text(
                  detail,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 12,
                    color: p.muted,
                    fontWeight: FontWeight.normal,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    Widget action(String label, VoidCallback callback) => TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        minimumSize: const Size(32, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: p.muted,
        textStyle: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          fontFamilyFallback: musicFontFallback,
        ),
      ),
      onPressed: callback,
      child: Text(label),
    );
    return Semantics(
      container: true,
      label: t('XL Sense 音乐记忆互动', 'XL Sense music memory prompt'),
      child: Container(
        constraints: BoxConstraints(maxWidth: compact ? 380 : double.infinity),
        decoration: BoxDecoration(
          color: p.panel,
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(16),
          boxShadow: compact
              ? [
                  BoxShadow(
                    color: p.shadow.withValues(alpha: p.isDark ? .50 : .12),
                    blurRadius: 22,
                    offset: const Offset(0, 7),
                  ),
                ]
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.graphic_eq_rounded,
                      color: p.accentInk,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        contextLabel,
                        style: TextStyle(
                          color: p.muted,
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                    ),
                    action(t('暂停互动', 'Pause prompts'), onPause),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  question,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (_, constraints) {
                    if (comparison &&
                        choices.length == 4 &&
                        constraints.maxWidth >= 224) {
                      return Column(
                        children: [
                          for (final start in [0, 2]) ...[
                            if (start > 0) const SizedBox(height: 6),
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(child: option(start)),
                                  const SizedBox(width: 6),
                                  Expanded(child: option(start + 1)),
                                ],
                              ),
                            ),
                          ],
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < choices.length; i++) ...[
                          if (i > 0) const SizedBox(height: 6),
                          option(i),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 6),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    action(t('自己说说', 'Write my own'), onWrite),
                    Wrap(
                      children: [
                        action(t('稍后', 'Later'), onLater),
                        if (!hasNeutralChoice)
                          Tooltip(
                            message: t('关闭问题，不记录偏好', 'Dismiss without saving'),
                            child: action(t('说不准', 'Not sure'), onDismiss),
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
