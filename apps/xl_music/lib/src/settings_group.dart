import 'package:material_ui/material_ui.dart';

import 'design.dart';
import 'motion.dart';

/// Shared card framing for preferences and optional connection settings.
class SettingsGroup extends StatelessWidget {
  static const compactWidth = 326.0;

  const SettingsGroup({
    required this.title,
    required this.rows,
    this.icon,
    super.key,
  });
  final String title;
  final List<Widget> rows;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        animationDuration: Motion.duration(context, Motion.normal),
        color: p.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                spacing: 12,
                children: [
                  if (icon != null)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.accentSoft,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: SizedBox.square(
                        dimension: 28,
                        child: Icon(icon, size: 18, color: p.accentInk),
                      ),
                    ),
                  Flexible(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (var index = 0; index < rows.length; index++) ...[
              if (index > 0)
                LayoutBuilder(
                  builder: (context, bounds) => Divider(
                    height: 1,
                    indent: bounds.maxWidth < compactWidth ? 16 : 56,
                    endIndent: 16,
                    color: p.line,
                  ),
                ),
              rows[index],
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
