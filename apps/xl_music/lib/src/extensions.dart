import 'package:material_ui/material_ui.dart';

import 'update_card.dart';
import 'update_controller.dart';

import 'app_language.dart';
import 'design.dart';
import 'motion.dart';
import 'playback.dart';
import 'source_ui.dart';
import 'sources.dart';
import 'updates.dart';

class SourcePage extends StatelessWidget {
  const SourcePage(this.store, this.deck, {super.key});
  final SourceStore store;
  final Deck deck;

  @override
  Widget build(BuildContext context) =>
      SourcesSection(store: store, deck: deck);
}

class UpdatePage extends StatelessWidget {
  const UpdatePage({super.key, this.onBack, this.controller});
  final VoidCallback? onBack;
  final UpdateController? controller;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final wide = MediaQuery.sizeOf(context).width >= 800;

    final side = wide ? 72.0 : 56.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsDetailHeading(
          title: tr(context, '关于与更新', 'About and updates'),
          onBack: onBack,
        ),
        SizedBox(height: wide ? 22 : 16),
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                StaggeredEntrance(
                  index: 0,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(
                              p.panel,
                              p.accentSoft,
                              p.isDark ? .26 : .38,
                            )!,
                            p.panel,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: p.line),
                        boxShadow: [
                          BoxShadow(
                            color: p.shadow.withValues(
                              alpha: p.isDark ? .36 : .08,
                            ),
                            blurRadius: 18,
                            spreadRadius: -4,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: StudioWaveBackdrop(
                              color: p.accent,
                              opacity: p.isDark ? .12 : .09,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 18,
                            ),
                            child: Row(
                              children: [
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(18),
                                    boxShadow: [
                                      BoxShadow(
                                        color: p.accent.withValues(
                                          alpha: p.isDark ? .22 : .18,
                                        ),
                                        blurRadius: 16,
                                        spreadRadius: -2,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Image.asset(
                                    appBrandAsset(context),
                                    width: side,
                                    height: side,
                                    excludeFromSemantics: true,
                                  ),
                                ),
                                const SizedBox(width: 18),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'XLMusic',
                                        style: Theme.of(context)
                                            .textTheme
                                            .headlineSmall
                                            ?.copyWith(
                                              color: p.ink,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.6,
                                            ),
                                      ),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 3.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: p.panelMuted.withValues(
                                            alpha: .88,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                          border: Border.all(color: p.line),
                                        ),
                                        child: Text(
                                          tr(
                                            context,
                                            '当前版本  ${Updates.version}',
                                            'Version  ${Updates.version}',
                                          ),
                                          style: TextStyle(
                                            color: p.muted,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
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
                ),
                SizedBox(height: wide ? 18 : 14),
                StaggeredEntrance(index: 1, child: UpdateCard(controller)),
                const SizedBox(height: 14),
                // Open-source licenses row
                StaggeredEntrance(
                  index: 2,
                  child: _ActionRowCard(
                    icon: Icons.description_outlined,
                    title: tr(context, '开源许可', 'Open-source licenses'),
                    subtitle: tr(
                      context,
                      'XLMusic · GPL-3.0 及第三方许可',
                      'XLMusic · GPL-3.0 and third-party licenses',
                    ),
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: 'XLMusic',
                      applicationVersion: Updates.version,
                      applicationLegalese: 'XLMusic · GPL-3.0-only',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ActionRowCard extends StatefulWidget {
  const _ActionRowCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_ActionRowCard> createState() => _ActionRowCardState();
}

class _ActionRowCardState extends State<_ActionRowCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TactilePress(
      onTap: widget.onTap,
      pressedScale: 0.99,
      onHoverChanged: (v) => setState(() => _hovered = v),
      child: AnimatedContainer(
        duration: Motion.duration(
          context,
          _hovered ? Motion.fast : Motion.release,
        ),
        curve: Motion.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          color: _hovered ? p.rowHover : p.panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _hovered ? p.accent : p.line),
        ),
        child: Row(
          children: [
            Icon(
              widget.icon,
              size: 20,
              color: _hovered ? p.accentInk : p.muted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle,
                    style: TextStyle(fontSize: 12, color: p.muted),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: _hovered ? p.ink : p.subtle,
            ),
          ],
        ),
      ),
    );
  }
}
