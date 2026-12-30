import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../ai/ai_connections.dart';
import '../app_language.dart';
import 'neon.dart';
import 'sense_sheets.dart' show showMobileAiUsageSheet;

export 'ai_classifier.dart' show MobileClassifierPage;

String _name(BuildContext context, AiProvider provider) =>
    tr(context, provider.label, provider.englishLabel);

class MobileAiPage extends StatelessWidget {
  const MobileAiPage({super.key, required this.connections});
  final AiConnections connections;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: connections,
    builder: (context, _) {
      String t(String zh, String en) => tr(context, zh, en);
      final ai = connections;
      final selected = ai.state(ai.selected);
      final neon = context.neon;
      final metrics = context.neonMetrics;
      final pad = metrics.pagePadding;
      Widget provider(AiProvider item) {
        final state = ai.state(item);
        final current = state.configured && ai.selected == item;
        return NeonListRow(
          key: ValueKey('ai-${item.name}'),
          title: _name(context, item),
          subtitle: state.configured && state.modelLabel.isNotEmpty
              ? state.modelLabel
              : null,
          icon: current
              ? Icons.check_circle_rounded
              : item == AiProvider.chatgpt
              ? Icons.auto_awesome_outlined
              : item == AiProvider.custom
              ? Icons.dns_outlined
              : Icons.key_rounded,
          iconColor: current ? context.neon.accent : null,
          valueText: current
              ? t('默认', 'Default')
              : state.configured
              ? t('已连接', 'Connected')
              : null,
          showChevron: true,
          onTap: !ai.loaded || ai.busy != null
              ? null
              : () {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => _ConnectionPage(ai: ai, provider: item),
                    ),
                  );
                },
        );
      }

      return Scaffold(
        backgroundColor: neon.canvas,
        appBar: AppBar(
          backgroundColor: neon.canvas,
          foregroundColor: neon.ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            t('AI 服务', 'AI services'),
            style: NeonTypography.titleMedium(neon).copyWith(fontSize: 18),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: metrics.maxContentWidth),
              child: ListView(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, 28),
                children: [
                  NeonGroupCard(
                    children: [
                      NeonListRow(
                        title: t('默认服务', 'Default service'),
                        subtitle: selected.configured
                            ? [
                                _name(context, ai.selected),
                                if (selected.modelLabel.isNotEmpty)
                                  selected.modelLabel,
                              ].join(' · ')
                            : t('尚未连接', 'Not connected'),
                        icon: Icons.hub_outlined,
                      ),
                      NeonListRow(
                        title: t('AI 请求明细', 'AI request history'),
                        icon: Icons.receipt_long_outlined,
                        showChevron: true,
                        onTap: () => showMobileAiUsageSheet(context, ai),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  NeonGroupCard(
                    title: t('订阅方案', 'Subscriptions'),
                    children: [
                      provider(AiProvider.chatgpt),
                      provider(AiProvider.ollama),
                    ],
                  ),
                  const SizedBox(height: 18),
                  NeonGroupCard(
                    title: 'API Key',
                    children: [
                      for (final item in AiProvider.values)
                        if (item.acceptsKey &&
                            item != AiProvider.ollama &&
                            item != AiProvider.custom)
                          provider(item),
                    ],
                  ),
                  const SizedBox(height: 18),
                  NeonGroupCard(
                    title: t('自定义服务', 'Custom service'),
                    children: [provider(AiProvider.custom)],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _ConnectionPage extends StatefulWidget {
  const _ConnectionPage({required this.ai, required this.provider});
  final AiConnections ai;
  final AiProvider provider;
  @override
  State<_ConnectionPage> createState() => _ConnectionPageState();
}

class _ConnectionPageState extends State<_ConnectionPage> {
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _endpoint = TextEditingController();
  AiConnections get ai => widget.ai;
  AiProvider get provider => widget.provider;
  AiConnectionState get state => ai.state(provider);
  String t(String zh, String en) => tr(context, zh, en);
  bool _opened = false, _running = false;
  AiException? _error;
  bool get busy => _running || ai.busy != null;
  bool get dirty =>
      _key.text.isNotEmpty ||
      _model.text != state.model ||
      _endpoint.text != state.baseUrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_prepare());
    });
  }

  @override
  void dispose() {
    if (_running && ai.busy == provider) ai.cancel();
    _key.dispose();
    _model.dispose();
    _endpoint.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function() operation, {
    String? success,
  }) async {
    if (busy || !mounted) return;
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      await operation();
      if (mounted && success != null) showNeonToast(context, success);
    } on AiException catch (failure) {
      if (mounted && failure != AiException.cancelled) _error = failure;
    } catch (_) {
      if (mounted) _error = AiException.unavailable;
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  void _fill() {
    if (!mounted) return;
    _key.clear();
    _model.text = state.model;
    _endpoint.text = state.baseUrl;
    _opened = true;
  }

  Future<void> _prepare() => _run(() async {
    await ai.prepare(provider);
    _fill();
  });

  Future<void> _commit({bool test = false}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final first = !state.configured;
    await _run(() async {
      if (provider.acceptsKey && (first || dirty)) {
        await ai.save(
          provider,
          apiKey: _key.text,
          model: _model.text,
          baseUrl: _endpoint.text,
        );
        _fill();
      }
      if (test && mounted) await ai.test(provider);
    }, success: test ? t('连接测试通过', 'Connection verified') : t('已保存', 'Saved'));
  }

  Future<void> _signIn({bool add = false, int? slot}) => _run(() async {
    await ai.connectChatGpt(newAccount: add, slot: slot);
    if (mounted && ai.showPlanWelcome) {
      await ai.acknowledgePlan();
      if (mounted) {
        showNeonToast(context, t('ChatGPT 已连接', 'ChatGPT connected'));
      }
    }
  });

  Future<void> _remove() async {
    final agreed = await showNeonConfirmSheet(
      context,
      title: t(
        '断开 ${_name(context, provider)}？',
        'Disconnect ${_name(context, provider)}?',
      ),
      message: provider == AiProvider.chatgpt
          ? t(
              '将请求撤销当前账号的授权，移除本机授权信息。不会取消你的订阅。',
              'Request revocation and remove the local sign-in for this account. Your subscription stays active.',
            )
          : t(
              '将从此设备移除保存在 Android 安全存储中的密钥。不会注销服务或取消订阅。',
              'Remove the encrypted key from this device. Your service and subscription stay active.',
            ),
      confirmLabel: t('断开连接', 'Disconnect'),
      cancelLabel: t('取消', 'Cancel'),
      destructive: true,
    );
    if (!agreed || !mounted) return;
    await _run(() async {
      await ai.disconnect(provider);
      _fill();
    });
  }

  Future<void> _choose({required bool effort}) => showNeonActionSheet(
    context,
    title: effort ? t('推理强度', 'Reasoning effort') : t('选择模型', 'Select model'),
    actions: [
      for (final choice
          in effort ? ['', ...state.effortsFor(state.model)] : state.models)
        NeonActionItem(
          label: choice.isEmpty
              ? t('跟随模型默认值', 'Model default')
              : effort
              ? choice
              : state.displayNames[choice] ?? choice,
          subtitle: !effort && state.displayNames[choice] != choice
              ? choice
              : null,
          icon: effort ? Icons.tune_rounded : Icons.auto_awesome_outlined,
          selected: choice == (effort ? state.effort : state.model),
          onTap: () => _run(
            () => effort
                ? ai.save(provider, effort: choice)
                : ai.save(provider, model: choice),
          ),
        ),
    ],
  );

  List<Widget> _plan() => [
    NeonGroupCard(
      title: t('ChatGPT 账号', 'ChatGPT accounts'),
      children: [
        for (final account in ai.accounts)
          NeonListRow(
            title: account.label,
            subtitle: !account.connected
                ? t('重新授权', 'Sign in again')
                : account.slot == ai.activeAccount
                ? t('当前账号', 'Current account')
                : t('切换账号', 'Switch account'),
            icon: account.slot == ai.activeAccount && account.connected
                ? Icons.check_circle_rounded
                : Icons.account_circle_outlined,
            onTap: busy
                ? null
                : () => account.connected
                      ? _run(() => ai.switchAccount(account.slot))
                      : _signIn(slot: account.slot),
          ),
        NeonListRow(
          title: ai.accounts.isEmpty
              ? t('登录 ChatGPT', 'Sign in to ChatGPT')
              : t('添加账号', 'Add account'),
          icon: Icons.add_rounded,
          showChevron: true,
          onTap: busy ? null : () => _signIn(add: ai.accounts.isNotEmpty),
        ),
      ],
    ),
    if (ai.planSignedIn || state.configured)
      NeonGroupCard(
        title: t('模型与用量', 'Models and usage'),
        children: [
          if (state.models.isNotEmpty)
            NeonListRow(
              title: t('当前模型', 'Model'),
              subtitle: state.modelLabel,
              showChevron: true,
              onTap: busy ? null : () => _choose(effort: false),
            ),
          if (state.models.isNotEmpty &&
              state.effortsFor(state.model).isNotEmpty)
            NeonListRow(
              title: t('推理强度', 'Reasoning effort'),
              valueText: state.effort.isEmpty
                  ? t('默认', 'Default')
                  : state.effort,
              showChevron: true,
              onTap: busy ? null : () => _choose(effort: true),
            ),
          NeonListRow(
            title: t('刷新可用模型', 'Refresh models'),
            icon: Icons.refresh_rounded,
            onTap: busy ? null : () => _run(ai.refreshModels),
          ),
          NeonListRow(
            title: t('管理用量', 'Manage usage'),
            icon: Icons.open_in_new_rounded,
            onTap: busy ? null : () => _run(ai.manageUsage),
          ),
        ],
      ),
  ];

  Widget _field(
    TextEditingController field,
    String label, {
    bool obscure = false,
    String? hint,
  }) => TextField(
    controller: field,
    enabled: !busy,
    obscureText: obscure,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: !obscure,
    textInputAction: TextInputAction.next,
    keyboardType: obscure ? TextInputType.visiblePassword : TextInputType.url,
    onChanged: (_) => setState(() => _error = null),
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      border: const OutlineInputBorder(borderRadius: NeonRadius.control),
    ),
  );

  List<Widget> _api() => [
    if (provider == AiProvider.custom) ...[
      _field(_endpoint, t('服务地址', 'Endpoint'), hint: 'https://example.com/v1'),
      Text(
        t(
          '兼容 Chat Completions；远程须 HTTPS，本机允许 HTTP 和空密钥。',
          'Chat Completions compatible. HTTPS for remote; HTTP/no key on localhost.',
        ),
        style: NeonTypography.bodySmall(context.neon),
      ),
    ] else
      NeonGroupCard(
        children: [
          NeonListRow(
            title: t('服务地址', 'Endpoint'),
            icon: Icons.lock_outline_rounded,
            subtitle: state.baseUrl,
          ),
        ],
      ),
    _field(_model, 'Model ID', hint: provider.defaultModel),
    _field(
      _key,
      'API Key',
      obscure: true,
      hint: state.configured
          ? t('留空沿用已保存密钥', 'Leave blank to keep the key')
          : null,
    ),
    Text(
      t(
        '密钥仅存于本机安全存储，换地址需重填。',
        'Stored locally via Keystore. Re-enter if endpoint changes.',
      ),
      style: NeonTypography.bodySmall(context.neon),
    ),
    NeonPillButton(
      onPressed: busy || (!dirty && state.configured) ? null : _commit,
      label: t('保存', 'Save'),
      icon: Icons.check_rounded,
      expanded: true,
    ),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ai,
    builder: (context, _) {
      final neon = context.neon;
      final metrics = context.neonMetrics;
      final pad = metrics.pagePadding;
      final reduced = NeonMotion.reduced(context);
      return Scaffold(
        backgroundColor: neon.canvas,
        appBar: AppBar(
          backgroundColor: neon.canvas,
          foregroundColor: neon.ink,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            _name(context, provider),
            style: NeonTypography.titleMedium(neon).copyWith(fontSize: 18),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: metrics.maxContentWidth),
              child: ListView(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, 28),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  if (busy) ...[
                    if (reduced)
                      Divider(height: 2, thickness: 2, color: neon.accent)
                    else
                      const LinearProgressIndicator(minHeight: 2),
                    if (ai.busy == provider)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: ai.cancel,
                          child: Text(t('取消', 'Cancel')),
                        ),
                      ),
                  ],
                  if (_error case final e?) ...[
                    Container(
                      decoration: BoxDecoration(
                        color: neon.dangerSoft,
                        borderRadius: NeonRadius.card,
                        border: Border.all(
                          color: neon.danger.withValues(alpha: .32),
                          width: 0.8,
                        ),
                      ),
                      child: NeonListRow(
                        title: t(e.message, e.english),
                        icon: Icons.error_outline_rounded,
                        iconColor: neon.danger,
                        onTap: !_opened ? _prepare : null,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_opened)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 16,
                      children: [
                        if (provider == AiProvider.chatgpt)
                          ..._plan()
                        else
                          ..._api(),
                        if (provider.acceptsKey || state.configured)
                          NeonGroupCard(
                            footer: t(
                              '发送短句测试，可能产生费用。',
                              'Sends a short test prompt; charges may apply.',
                            ),
                            children: [
                              NeonListRow(
                                title: provider.acceptsKey
                                    ? t('保存并测试', 'Save and test')
                                    : t('测试连接', 'Test connection'),
                                icon: Icons.network_check_rounded,
                                valueText: state.tested && !dirty
                                    ? t('已验证', 'Verified')
                                    : null,
                                onTap: busy ? null : () => _commit(test: true),
                              ),
                            ],
                          ),
                        if (state.configured ||
                            (provider == AiProvider.chatgpt && ai.planSignedIn))
                          NeonGroupCard(
                            children: [
                              if (state.configured)
                                NeonListRow(
                                  title: ai.selected == provider
                                      ? t('当前默认服务', 'Default service')
                                      : t('设为默认', 'Set as default'),
                                  icon: ai.selected == provider
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  onTap: busy || ai.selected == provider
                                      ? null
                                      : () => _run(() => ai.select(provider)),
                                ),
                              NeonListRow(
                                title: t('断开连接', 'Disconnect'),
                                icon: Icons.link_off_rounded,
                                destructive: true,
                                onTap: busy ? null : _remove,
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
    },
  );
}
