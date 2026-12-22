part of 'page.dart';

String _axisLabel(BuildContext context, String key) {
  final names = portraitAxes[key]!;
  return tr(context, names.$1, names.$2);
}

class _AxesView extends StatelessWidget {
  const _AxesView(this.c, {this.draft, this.focus});
  final SenseController c;
  final List<TasteAxis>? draft;
  final String? focus;
  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final p = context.palette;
    final saved = c.journal.axes;
    final values = draft == null ? saved : {for (final a in draft!) a.key: a};
    final keys = focus == null ? portraitAxes.keys : [focus!];
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final key in keys) _AxisRow(c, key, values[key], draft != null),
        if (draft == null && c.journal.previousPortrait.isNotEmpty)
          _DisclosureSection(
            icon: Icons.history_rounded,
            title: t('上次画像', 'Previous profile'),
            children: [
              Text(
                c.journal.previousPortrait,
                style: TextStyle(color: p.muted, height: 1.5),
              ),
            ],
          ),
      ],
    );
    if (focus != null) return body;
    return _DisclosureSection(
      icon: Icons.tune_rounded,
      title: t(
        '口味分析 · ${values.length} / ${portraitAxes.length} 项有线索',
        'Taste profile · ${values.length} / ${portraitAxes.length}',
      ),
      children: [body],
    );
  }
}

class _AxisRow extends StatelessWidget {
  const _AxisRow(this.c, this.id, this.axis, this.preview);
  final SenseController c;
  final String id;
  final TasteAxis? axis;
  final bool preview;
  Future<void> _edit(BuildContext context) async {
    String t(String zh, String en) => tr(context, zh, en);
    var text = '';
    final old = c.journal.portraitInputs;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          scrollable: true,
          title: Text(_axisLabel(context, id)),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (axis != null) Text(axis!.text),
                if (axis?.question.isNotEmpty == true) Text(axis!.question),
                TextField(
                  maxLength: 240,
                  minLines: 2,
                  maxLines: 4,
                  onChanged: (v) => refresh(() => text = v.trim()),
                  decoration: InputDecoration(
                    hintText: t('我更在意…', 'What matters to me…'),
                  ),
                ),
                Text(
                  t(
                    '将作为确认的长期偏好用于已授权的 AI 选歌。',
                    'Used as a confirmed preference in authorized AI mixes.',
                  ),
                  style: TextStyle(color: ctx.palette.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: PortraitCorpus.safe(text)
                  ? () => Navigator.pop(ctx, text)
                  : null,
              child: Text(t('保存', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (result != null && context.mounted && old == c.journal.portraitInputs) {
      await c.journal.reviewAxis(
        TasteAxis(id, result, trust: AxisTrust.confirmed),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => tr(context, zh, en);
    final p = context.palette;
    final a = axis;
    final old = preview ? c.journal.axes[id]?.text : a?.previous;
    final state = switch (a?.trust) {
      null => t('证据不足', 'Unknown'),
      AxisTrust.confirmed => t('已确认', 'Confirmed'),
      AxisTrust.supported => t('多处支持', 'Supported'),
      AxisTrust.rejected => t('已否定', 'Rejected'),
      AxisTrust.tentative => t('待验证', 'Tentative'),
    };
    final change = a == null
        ? ''
        : old == null || old.isEmpty
        ? t('新增', 'New')
        : old != a.text
        ? t('有变化', 'Changed')
        : '';
    return ExpansionTile(
      key: PageStorageKey('taste-axis-$id-$preview'),
      initiallyExpanded: preview && a != null,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 10),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      title: Wrap(
        spacing: 9,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            _axisLabel(context, id),
            style: TextStyle(
              color: p.ink,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
          Text(
            [state, if (change.isNotEmpty) change].join(' · '),
            style: TextStyle(
              color: a?.manual == true ? p.accentInk : p.muted,
              fontSize: 11.5,
            ),
          ),
        ],
      ),
      subtitle: a == null
          ? null
          : Text(
              a.text,
              style: TextStyle(
                color: p.muted,
                fontSize: 13,
                height: 1.45,
                decoration: a.trust == AxisTrust.rejected
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
      children: [
        if (a == null)
          Text(
            t(
              '暂时没有可靠依据，可以补充自己的判断。',
              'Not enough evidence yet. Add your own preference.',
            ),
          ),
        if (old != null && old.isNotEmpty && old != a?.text)
          Text(t('之前 · $old', 'Previously · $old')),
        if (a != null)
          for (final group in [
            (t('依据', 'Evidence'), a.sources),
            (t('反例', 'Counterexamples'), a.against),
          ])
            if (group.$2.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                group.$1,
                style: TextStyle(
                  fontSize: 12,
                  color: p.accentInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
              for (final line in group.$2)
                Text(
                  line,
                  style: TextStyle(fontSize: 12, color: p.muted, height: 1.6),
                ),
            ],
        if (a != null && a.question.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              a.question,
              style: TextStyle(color: p.ink, fontSize: 13),
            ),
          ),
        if (!preview)
          Wrap(
            children: [
              if (a != null)
                for (final trust in [AxisTrust.confirmed, AxisTrust.rejected])
                  if (a.trust != trust)
                    TextButton(
                      onPressed: () => guard(
                        context,
                        () => c.journal.reviewAxis(
                          TasteAxis(
                            id,
                            a.text,
                            trust: trust,
                            sources: a.sources,
                            against: a.against,
                          ),
                        ),
                      ),
                      child: Text(
                        trust == AxisTrust.confirmed
                            ? t('准确', 'Confirm')
                            : t('不准确', 'Reject'),
                      ),
                    ),
              TextButton(
                onPressed: () => guard(context, () => _edit(context)),
                child: Text(t('补充或纠正', 'Correct')),
              ),
              TextButton(
                onPressed: () => _seed(context, c, focus: id),
                child: Text(t('单独分析', 'Analyze separately')),
              ),
            ],
          ),
      ],
    );
  }
}
