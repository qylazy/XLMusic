import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../design.dart';
import 'ai_connections.dart';

String _number(int n) => n.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m[1]},',
);

Future<void> showAiUsage(BuildContext context, AiConnections ai) =>
    showDialog<void>(context: context, builder: (_) => _UsageDialog(ai.usage));

class _UsageDialog extends StatefulWidget {
  const _UsageDialog(this.history);
  final AiUsageHistory history;
  @override
  State<_UsageDialog> createState() => _UsageDialogState();
}

class _UsageDialogState extends State<_UsageDialog> {
  bool today = false;
  Timer? rollover;
  void _schedule() {
    final now = DateTime.now();
    rollover = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () {
        if (mounted) {
          setState(() {});
          _schedule();
        }
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void dispose() {
    rollover?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    String t(String zh, String en) => tr(context, zh, en);
    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      backgroundColor: p.panel,
      child: SizedBox(
        width: 700,
        height: 590,
        child: ListenableBuilder(
          listenable: widget.history,
          builder: (ctx, _) {
            final rows = widget.history.rows;
            final now = DateTime.now();
            final current = rows
                .where((e) => DateUtils.isSameDay(e.time.toLocal(), now))
                .toList();
            final visible = today ? current : rows;
            Widget total(bool day, List<AiUsageRow> items) {
              final sum = items.fold<int>(0, (n, r) => n + (r.tokens ?? 0));
              final approximate = items.any((r) => r.estimated);
              final active = day == today;
              return Expanded(
                child: Material(
                  color: active ? p.accentSoft : p.panelMuted,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    onTap: () => setState(() => today = day),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            day
                                ? t('今天', 'Today')
                                : t('近 30 天', 'Last 30 days'),
                            style: TextStyle(
                              color: active ? p.accentInk : p.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 5),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${approximate ? "≈ " : ""}${_number(sum)}',
                              style: TextStyle(
                                color: p.ink,
                                fontWeight: FontWeight.bold,
                                fontSize: 22,
                              ),
                            ),
                          ),
                          Text(
                            'tokens · ${items.length} ${t("次", "calls")}',
                            style: TextStyle(fontSize: 12, color: p.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }

            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('AI 请求明细', 'AI request history'),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 18,
                            color: p.ink,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: t('关闭', 'Close'),
                        icon: const Icon(Icons.close_rounded, size: 19),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  Expanded(
                    child: CustomScrollView(
                      primary: false,
                      slivers: [
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  total(true, current),
                                  const SizedBox(width: 10),
                                  total(false, rows),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                t(
                                  '仅在本机保留 30 天 · ≈ 为估算，未知用量不计入总量',
                                  'Stored locally for 30 days · ≈ estimated, unknown amounts excluded',
                                ),
                                style: TextStyle(fontSize: 12, color: p.muted),
                              ),
                              if (widget.history.failed)
                                Text(
                                  t(
                                    '部分记录未能读写，统计可能不完整。',
                                    'Some records could not be read or saved.',
                                  ),
                                  style: TextStyle(color: p.danger),
                                ),
                              const SizedBox(height: 8),
                            ],
                          ),
                        ),
                        visible.isEmpty
                            ? SliverFillRemaining(
                                hasScrollBody: false,
                                child: Center(
                                  child: Text(
                                    t('暂无请求记录', 'No requests yet'),
                                    style: TextStyle(color: p.muted),
                                  ),
                                ),
                              )
                            : SliverList.separated(
                                itemCount: visible.length,
                                separatorBuilder: (_, _) =>
                                    Divider(height: 1, color: p.line),
                                itemBuilder: (ctx, i) {
                                  final r = visible[i];
                                  final time = r.time
                                      .toLocal()
                                      .toIso8601String()
                                      .substring(0, 19)
                                      .replaceFirst('T', ' ');
                                  final status = switch (r.outcome) {
                                    AiOutcome.success => t('成功', 'Success'),
                                    AiOutcome.cancelled => t(
                                      '已取消',
                                      'Cancelled',
                                    ),
                                    AiOutcome.failed => t('失败', 'Failed'),
                                  };
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            spacing: 3,
                                            children: [
                                              Text(
                                                t(r.purpose.zh, r.purpose.en),
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  color: p.ink,
                                                ),
                                              ),
                                              Text(
                                                time,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: p.muted,
                                                ),
                                              ),
                                              Text(
                                                [
                                                  t(
                                                    r.provider.label,
                                                    r.provider.englishLabel,
                                                  ),
                                                  if (r.model.isNotEmpty)
                                                    r.model,
                                                ].join(' · '),
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: p.muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          spacing: 4,
                                          children: [
                                            Text(
                                              r.tokens == null
                                                  ? t('未知', 'Unknown')
                                                  : '${r.estimated ? "≈ " : ""}${_number(r.tokens!)} tokens',
                                              style: TextStyle(
                                                color: p.ink,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13,
                                              ),
                                            ),
                                            Text(
                                              status,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    r.outcome ==
                                                        AiOutcome.failed
                                                    ? p.danger
                                                    : p.muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
