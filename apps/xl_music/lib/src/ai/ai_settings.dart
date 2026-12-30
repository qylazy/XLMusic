import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../design.dart';
import '../desktop_platform.dart';
import '../motion.dart';
import '../playback_popover.dart';
import '../settings_group.dart';
import 'ai_connections.dart';
import 'ai_usage_view.dart';

part 'ai_settings_controls.dart';

const _plan = AiProvider.chatgpt;
const _subscriptions = [_plan, AiProvider.ollama];
final _keys = AiProvider.values
    .where((p) => !_subscriptions.contains(p))
    .toList();
String _name(BuildContext context, AiProvider provider) =>
    tr(context, provider.label, provider.englishLabel);

class AiSettingsCard extends StatelessWidget {
  const AiSettingsCard({super.key, required this.connections});
  final AiConnections connections;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SettingsGroup(
      title: tr(context, 'AI 服务', 'AI services'),
      icon: Icons.auto_awesome_rounded,
      rows: [
        ListenableBuilder(
          listenable: connections,
          builder: (context, _) {
            final active = connections.selected;
            final connected = connections.state(active).configured;
            final configured = AiProvider.values
                .where((v) => connections.state(v).configured)
                .length;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              child: TactilePress(
                key: const ValueKey('ai-open'),
                hoverScale: 1.006,
                pressedScale: .985,
                onTap: () => showAiConnections(context, connections),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 8,
                  ),
                  child: Row(
                    spacing: 11,
                    children: [
                      _TileIcon(
                        connected ? Icons.check_rounded : Icons.hub_outlined,
                        active: connected,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 3,
                          children: [
                            Text(
                              connected
                                  ? _name(context, active)
                                  : tr(
                                      context,
                                      '连接 AI 服务',
                                      'Connect a service',
                                    ),
                              style: TextStyle(
                                fontSize: 14,
                                color: p.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              configured == 0
                                  ? tr(
                                      context,
                                      '订阅方案或 API Key',
                                      'Plan or API key',
                                    )
                                  : tr(
                                      context,
                                      '已配置 $configured 项',
                                      '$configured configured',
                                    ),
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: p.subtle,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        ListTile(
          key: const ValueKey('ai-usage'),
          leading: Icon(Icons.receipt_long_outlined, color: p.muted, size: 20),
          title: Text(
            tr(context, 'AI 请求明细', 'AI request history'),
            style: TextStyle(fontSize: 14, color: p.ink),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: p.subtle,
            size: 20,
          ),
          onTap: () => showAiUsage(context, connections),
        ),
      ],
    );
  }
}

Future<void> showAiConnections(
  BuildContext context,
  AiConnections connections,
) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(
      alpha: context.palette.isDark ? .58 : .29,
    ),
    transitionDuration: Motion.duration(context, Motion.page),
    transitionBuilder: (_, animation, _, child) {
      final progress = animation.drive(CurveTween(curve: Motion.emphasized));
      return FadeTransition(
        opacity: progress,
        child: SlideTransition(
          position: progress.drive(
            Tween(begin: const Offset(0, .02), end: Offset.zero),
          ),
          child: ScaleTransition(
            scale: progress.drive(Tween(begin: .95, end: 1)),
            child: child,
          ),
        ),
      );
    },
    pageBuilder: (_, _, _) => _ConnectionsDialog(connections),
  );
}

class _ConnectionsDialog extends StatefulWidget {
  const _ConnectionsDialog(this.connections);
  final AiConnections connections;
  @override
  State<_ConnectionsDialog> createState() => _ConnectionsDialogState();
}

class _ConnectionsDialogState extends State<_ConnectionsDialog> {
  AiConnections get _ai => widget.connections;
  late AiProvider _provider = _ai.selected;
  final _key = TextEditingController();
  final _url = TextEditingController();
  final _model = TextEditingController();
  final _formScroll = ScrollController();
  final _navigation = ScrollController();
  AiProvider? _hovered;
  bool _working = false;
  bool _authorizing = false;
  bool _saved = false;
  bool _tested = false;
  bool _dirty = false;
  AiException? _error;

  @override
  void initState() {
    super.initState();
    _populate();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _ai.load();
      if (mounted && !_working && !_dirty) {
        await _pick(_ai.selected);
      }
    });
  }

  @override
  void dispose() {
    if (_authorizing) _ai.cancel();
    _key.dispose();
    _url.dispose();
    _model.dispose();
    _formScroll.dispose();
    _navigation.dispose();
    super.dispose();
  }

  void _populate() {
    final state = _ai.state(_provider);
    _key.clear();
    _url.text = state.baseUrl;
    _model.text = state.model;
    _dirty = false;
  }

  void _onEdit(String _) {
    if (!_dirty || _error != null || _saved) {
      setState(() {
        _dirty = true;
        _saved = false;
        _error = null;
      });
    }
  }

  Future<void> _pick(AiProvider provider) async {
    if (_working || _ai.busy != null) return;
    FocusScope.of(context).unfocus();
    if (_formScroll.hasClients) _formScroll.jumpTo(0);
    setState(() {
      _provider = provider;
      _error = null;
      _saved = false;
      _populate();
    });
    if (_ai.state(provider).configured ||
        provider == _plan && _ai.hasPlanRegistration) {
      await _run(() async {
        await _ai.prepare(provider);
        if (!mounted) return;
        _populate();
        if (provider == _plan &&
            _ai.state(_plan).configured &&
            _ai.state(_plan).models.isEmpty) {
          await _ai.refreshModels();
        }
      });
    }
    if (mounted && _provider == _plan) await _welcome();
  }

  Future<void> _run(Future<void> Function() action, {bool auth = false}) async {
    if (_working || _ai.busy != null || !mounted) return;
    setState(() {
      _working = true;
      _authorizing = auth;
      _error = null;
      _saved = false;
    });
    try {
      await action();
    } on AiException catch (e) {
      if (e != AiException.cancelled) _error = e;
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _authorizing = false;
        });
      }
    }
  }

  Future<void> _commit({bool test = false}) => _run(() async {
    final provider = _provider;
    final state = _ai.state(provider);
    if (provider.acceptsKey && (!state.configured || _dirty)) {
      await _ai.save(
        provider,
        apiKey: _key.text,
        model: _model.text,
        baseUrl: _url.text,
      );
      if (!mounted) return;
      _populate();
    }
    if (test) await _ai.test(provider);
    _saved = true;
    _tested = test;
  });

  Future<void> _signIn({bool add = false, int? slot}) async {
    await _run(
      () => _ai.connectChatGpt(newAccount: add, slot: slot),
      auth: true,
    );
    if (mounted) await _welcome();
  }

  Future<void> _welcome() async {
    if (!_ai.showPlanWelcome || _working || !mounted) return;
    final acknowledged = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, '正在使用 ChatGPT 方案', 'Using your ChatGPT plan')),
        content: Text(
          tr(
            context,
            '通过 ChatGPT 发起的 AI 请求会使用你的方案额度或点数。你可以在 ChatGPT 设置中管理用量。',
            'Eligible requests through ChatGPT use your plan or credits. Review and manage usage in ChatGPT settings.',
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(context, '知道了', 'Got it')),
          ),
        ],
      ),
    );
    if (mounted && acknowledged == true) {
      final earlier = _error;
      await _run(_ai.acknowledgePlan);
      if (mounted && earlier != null) setState(() => _error ??= earlier);
    }
  }

  Future<void> _disconnect() async {
    final plan = _provider == _plan;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          tr(
            context,
            '断开 ${_name(context, _provider)}？',
            'Disconnect ${_name(context, _provider)}?',
          ),
        ),
        content: Text(
          plan
              ? tr(
                  context,
                  '将撤销当前账号的授权，保留登录名称供下次连接。其他账号不受影响。',
                  'Revoke access for this account and remember its name for next time. Other accounts stay connected.',
                )
              : tr(
                  context,
                  '将从本机安全存储中移除密钥与模型设置。',
                  'Remove this key and model from secure storage on this device.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(context, '断开', 'Disconnect')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(() async {
        await _ai.disconnect(_provider);
        if (mounted) _populate();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      backgroundColor: p.panel,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.line),
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 708,
        height: 562,
        child: ListenableBuilder(
          listenable: _ai,
          builder: (context, _) => LayoutBuilder(
            builder: (context, bounds) {
              final compact = bounds.maxWidth < 590;
              final busy = _working || _ai.busy != null;
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 10, 8),
                    child: Row(
                      spacing: 10,
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          color: p.accentInk,
                          size: 20,
                        ),
                        Expanded(
                          child: Text(
                            tr(context, 'AI 服务', 'AI services'),
                            style: TextStyle(
                              color: p.ink,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: tr(context, 'AI 请求明细', 'AI request history'),
                          onPressed: () => showAiUsage(context, _ai),
                          icon: const Icon(
                            Icons.receipt_long_outlined,
                            size: 19,
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('ai-close'),
                          onPressed: () => Navigator.pop(context),
                          tooltip: tr(context, '关闭', 'Close'),
                          icon: const Icon(Icons.close_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: p.line),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!compact) ...[
                          SizedBox(
                            width: 178,
                            child: ColoredBox(
                              color: p.rail,
                              child: SingleChildScrollView(
                                controller: _navigation,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 6,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _section(tr(context, '订阅方案', 'Plans')),
                                    for (final v in _subscriptions)
                                      _navItem(v, busy),
                                    _section('API Key'),
                                    for (final v in _keys) _navItem(v, busy),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          VerticalDivider(width: 1, color: p.line),
                        ],
                        Expanded(
                          child: ListView(
                            controller: _formScroll,
                            padding: EdgeInsets.all(compact ? 16 : 24),
                            children: [
                              if (compact) ...[
                                _Picker<AiProvider>(
                                  key: const ValueKey('ai-provider'),
                                  value: _provider,
                                  values: [..._subscriptions, ..._keys],
                                  label: (v) => _name(context, v),
                                  onPick: busy ? null : _pick,
                                ),
                                const SizedBox(height: 15),
                              ],
                              TweenAnimationBuilder<double>(
                                key: ValueKey(_provider),
                                tween: Tween(begin: 0, end: 1),
                                duration: Motion.duration(
                                  context,
                                  Motion.normal,
                                ),
                                curve: Motion.easeOut,
                                builder: (_, t, child) => Opacity(
                                  opacity: t,
                                  child: Transform.translate(
                                    offset: Offset(0, 5 * (1 - t)),
                                    child: child,
                                  ),
                                ),
                                child: _editor(compact, busy, bounds.maxHeight),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 12, 10, 5),
    child: Text(
      title,
      style: TextStyle(
        color: context.palette.muted,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _navItem(AiProvider provider, bool busy) {
    final p = context.palette;
    final current = provider == _provider;
    final saved = _ai.state(provider).configured;
    final hovered = _hovered == provider;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Semantics(
        selected: current,
        child: TactilePress(
          key: ValueKey('ai-nav-${provider.name}'),
          hoverScale: 1.01,
          enabled: !busy,
          onTap: () => _pick(provider),
          onHoverChanged: (over) {
            if (mounted && (over || hovered)) {
              setState(() => _hovered = over ? provider : null);
            }
          },
          child: AnimatedContainer(
            duration: Motion.duration(context, Motion.menu),
            curve: Motion.easeOut,
            decoration: BoxDecoration(
              color: current
                  ? p.accentSoft
                  : hovered && !busy
                  ? p.panelHover
                  : p.rail,
              borderRadius: BorderRadius.circular(10),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              spacing: 5,
              children: [
                Expanded(
                  child: Text(
                    _name(context, provider),
                    style: TextStyle(
                      color: current ? p.accentInk : p.ink,
                      fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                      fontSize: 13,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (saved)
                  Icon(
                    _ai.selected == provider
                        ? Icons.check_circle_rounded
                        : Icons.circle,
                    size: _ai.selected == provider ? 15 : 7,
                    color: p.accentInk,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _editor(bool compact, bool busy, double height) {
    final p = context.palette;
    final current = _ai.state(_provider);
    final plan = _provider == _plan;
    final saved = current.configured;
    final active = saved && _ai.selected == _provider;
    final canDisconnect = saved || plan && _ai.planSignedIn;
    final limit = _error == AiException.planLimit;
    final invitation =
        !compact &&
        plan &&
        !canDisconnect &&
        _ai.accounts.isEmpty &&
        height > 390;
    final action = plan || saved && !_dirty
        ? tr(context, '测试连接', 'Test connection')
        : tr(context, '保存并测试', 'Save & test');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!invitation && (!compact || canDisconnect))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              spacing: 8,
              children: [
                if (!compact)
                  Expanded(
                    child: Text(
                      _name(context, _provider),
                      style: TextStyle(
                        color: p.ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (saved)
                  Flexible(
                    child: Text(
                      active
                          ? tr(context, '默认服务', 'Default')
                          : tr(context, '已配置', 'Configured'),
                      style: TextStyle(
                        color: p.accentInk,
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (compact) const Spacer(),
                if (canDisconnect)
                  IconButton(
                    key: const ValueKey('ai-disconnect'),
                    onPressed: busy ? null : _disconnect,
                    tooltip: tr(context, '断开连接', 'Disconnect'),
                    icon: Icon(
                      Icons.link_off_rounded,
                      size: 19,
                      color: p.muted,
                    ),
                  ),
              ],
            ),
          ),
        if (plan)
          ..._planFields(current, busy, invitation)
        else
          ..._keyFields(current, busy),
        const SizedBox(height: 15),
        if (!plan || saved) ...[
          _hint(
            tr(
              context,
              '测试只发送固定短句，会使用少量额度。',
              'A test sends a fixed short prompt and uses a small amount of credit.',
            ),
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!plan && (_dirty || !saved))
                FilledButton(
                  key: const ValueKey('ai-save'),
                  onPressed: busy ? null : _commit,
                  child: Text(tr(context, '保存', 'Save')),
                ),
              if (saved && !active && !_dirty)
                FilledButton(
                  key: const ValueKey('ai-default'),
                  onPressed: busy
                      ? null
                      : () => _run(() => _ai.select(_provider)),
                  child: Text(tr(context, '设为默认', 'Make default')),
                ),
              if (!limit)
                OutlinedButton(
                  key: const ValueKey('ai-test'),
                  onPressed: busy ? null : () => _commit(test: true),
                  child: Text(action),
                ),
            ],
          ),
        ],
        AnimatedSize(
          duration: Motion.duration(context, Motion.fast),
          curve: Motion.easeOut,
          alignment: Alignment.topLeft,
          child: _status(),
        ),
      ],
    );
  }

  Widget _status() {
    final p = context.palette;
    final error = _error;
    final notice = error != null
        ? tr(context, error.message, error.english)
        : _working
        ? (_authorizing
              ? tr(context, '请在浏览器中完成授权', 'Finish signing in in your browser')
              : tr(context, '处理中…', 'Working…'))
        : _saved
        ? (_tested
              ? tr(context, '连接正常', 'Connection verified')
              : tr(context, '已保存', 'Saved'))
        : '';
    if (notice.isEmpty) return const SizedBox.shrink();
    final color = error == null ? p.accentInk : p.danger;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          spacing: 7,
          children: [
            Icon(
              error != null
                  ? Icons.info_outline_rounded
                  : _working
                  ? Icons.schedule_rounded
                  : Icons.check_circle_outline_rounded,
              color: color,
              size: 17,
            ),
            Expanded(
              child: Text(notice, style: TextStyle(color: color, fontSize: 13)),
            ),
            if (_working)
              TextButton(
                onPressed: _ai.cancel,
                child: Text(tr(context, '取消', 'Cancel')),
              ),
          ],
        ),
      ),
    );
  }

  Widget _hint(String text) => Text(
    text,
    style: TextStyle(color: context.palette.muted, fontSize: 12.5, height: 1.5),
  );

  List<Widget> _keyFields(AiConnectionState current, bool busy) {
    final local = _provider == AiProvider.custom;
    return [
      if (_provider == AiProvider.ollama)
        _hint(
          tr(
            context,
            '使用 Ollama 账号的 API Key，云端请求计入该账号的方案额度。',
            'Use your Ollama account API key. Cloud requests count toward your plan.',
          ),
        )
      else if (local)
        _hint(
          tr(
            context,
            '支持兼容 OpenAI 的服务。本机服务可使用 HTTP 并留空密钥。',
            'Use an OpenAI-compatible endpoint. Local services may use HTTP without a key.',
          ),
        )
      else
        _hint(
          tr(
            context,
            '使用开发者 API 额度，密钥保存在$credentialStoreZh。',
            'Uses developer API credit. Your key stays in $credentialStoreEn.',
          ),
        ),
      if (local) ...[
        const SizedBox(height: 16),
        _input(
          'endpoint',
          _url,
          tr(context, '服务地址', 'Base URL'),
          'https://example.com/v1',
          busy,
        ),
      ],
      const SizedBox(height: 16),
      _input(
        'key',
        _key,
        'API Key',
        current.configured
            ? tr(context, '已保存，留空保留原密钥', 'Saved · leave blank to keep')
            : tr(context, '粘贴密钥', 'Paste key'),
        busy,
        secret: true,
      ),
      const SizedBox(height: 14),
      _input(
        'model',
        _model,
        tr(context, '模型', 'Model'),
        tr(context, '输入模型 ID', 'Model ID'),
        busy,
      ),
    ];
  }

  Widget _input(
    String name,
    TextEditingController controller,
    String label,
    String hint,
    bool busy, {
    bool secret = false,
  }) {
    return TextField(
      key: ValueKey('ai-$name'),
      controller: controller,
      enabled: !busy,
      onChanged: _onEdit,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      obscureText: secret,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        isDense: true,
      ),
      style: TextStyle(fontSize: 14, color: context.palette.ink),
    );
  }

  List<Widget> _planFields(
    AiConnectionState current,
    bool busy,
    bool invitation,
  ) {
    final slot = _ai.activeAccount;
    final accounts = _ai.accounts;
    final limit = _error == AiException.planLimit;
    final usageLabel = tr(context, '管理用量', 'Manage usage');
    final efforts = current.effortsFor(current.model);
    return [
      if (slot != null && accounts.length > 1) ...[
        _Picker<int>(
          key: const ValueKey('ai-account'),
          value: slot,
          values: [for (final a in accounts) a.slot],
          label: (i) => accounts[i].label,
          onPick: busy
              ? null
              : (i) => accounts[i].connected
                    ? _run(() => _ai.switchAccount(i))
                    : _signIn(slot: i),
        ),
        const SizedBox(height: 12),
      ] else if (slot != null) ...[
        _hint(accounts[slot].label),
        const SizedBox(height: 8),
      ],
      if (!current.configured) ...[
        if (_ai.planSignedIn)
          _hint(tr(context, '已登录，尚未授权使用方案。', 'Signed in without plan access.')),
        if (invitation) ...[
          const SizedBox(height: 34),
          const _ListeningMark(),
          const SizedBox(height: 22),
          Text(
            tr(context, '连接 ChatGPT', 'Connect ChatGPT'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: context.palette.ink,
            ),
          ),
          const SizedBox(height: 10),
        ],
        Text(
          tr(
            context,
            '使用 ChatGPT 方案额度或点数。\n登录和授权都在系统浏览器中完成。',
            'Use your ChatGPT plan or credits.\nSign in and approve access in your browser.',
          ),
          style: TextStyle(
            color: context.palette.muted,
            fontSize: 13,
            height: 1.6,
          ),
          textAlign: invitation ? TextAlign.center : TextAlign.left,
        ),
        const SizedBox(height: 22),
        Align(
          alignment: invitation ? Alignment.center : Alignment.centerLeft,
          child: FilledButton(
            key: const ValueKey('ai-authorize'),
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.isDark
                  ? Colors.white
                  : Colors.black,
              foregroundColor: context.palette.isDark
                  ? Colors.black
                  : Colors.white,
              minimumSize: const Size(0, 42),
              shape: const StadiumBorder(),
            ),
            onPressed: busy ? null : _signIn,
            child: const Text('Continue with ChatGPT'),
          ),
        ),
      ] else ...[
        Row(
          spacing: 6,
          children: [
            Expanded(
              child: _hint(
                tr(context, '正在使用 ChatGPT 方案', 'Using ChatGPT plan'),
              ),
            ),
            if (limit)
              FilledButton(
                onPressed: busy ? null : () => _run(_ai.manageUsage),
                child: Text(usageLabel),
              )
            else
              TextButton(
                onPressed: busy ? null : () => _run(_ai.manageUsage),
                child: Text(usageLabel),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          spacing: 4,
          children: [
            Expanded(
              child: current.models.isEmpty
                  ? _hint(tr(context, '暂无可选模型', 'No models available'))
                  : _Picker<String>(
                      key: const ValueKey('ai-plan-model'),
                      value: current.model,
                      values: current.models,
                      label: (v) => current.displayNames[v] ?? v,
                      onPick: busy
                          ? null
                          : (v) => _run(() => _ai.save(_plan, model: v)),
                    ),
            ),
            IconButton(
              onPressed: busy ? null : () => _run(_ai.refreshModels),
              tooltip: tr(context, '刷新模型', 'Refresh models'),
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
          ],
        ),
        if (current.models.isNotEmpty && efforts.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Text(tr(context, '思考强度', 'Reasoning effort')),
              const SizedBox(width: 16),
              Expanded(
                child: _Picker<String>(
                  key: const ValueKey('ai-plan-effort'),
                  value: current.effort,
                  values: ['', ...efforts],
                  label: (v) => switch (v) {
                    'none' => tr(context, '关闭', 'None'),
                    'minimal' => tr(context, '最低', 'Minimal'),
                    'low' => tr(context, '低', 'Low'),
                    'medium' => tr(context, '中', 'Medium'),
                    'high' => tr(context, '高', 'High'),
                    'xhigh' => tr(context, '极高', 'Extra high'),
                    _ => tr(context, '模型默认', 'Model default'),
                  },
                  onPick: busy
                      ? null
                      : (v) => _run(() => _ai.save(_plan, effort: v)),
                ),
              ),
            ],
          ),
          if (!current.levels.containsKey(current.model))
            _hint(
              tr(
                context,
                '服务未提供可选档位，部分强度可能不受支持。',
                'The service did not list supported levels. Some may be unavailable.',
              ),
            ),
        ],
      ],
      if (slot != null)
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            children: [
              TextButton(
                onPressed: busy ? null : () => _signIn(add: true),
                child: Text(tr(context, '添加账号', 'Add account')),
              ),
              if (current.configured)
                TextButton(
                  onPressed: busy ? null : _signIn,
                  child: Text(tr(context, '重新授权', 'Sign in again')),
                ),
            ],
          ),
        ),
    ];
  }
}
