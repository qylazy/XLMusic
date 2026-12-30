import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'design.dart';

import 'release_feed.dart';
import 'update_controller.dart';
import 'updates.dart';

class UpdateCard extends StatelessWidget {
  const UpdateCard(this.controller, {super.key});
  final UpdateController? controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.line),
        boxShadow: [
          BoxShadow(
            color: p.shadow.withValues(alpha: p.isDark ? .34 : .07),
            blurRadius: 16,
            spreadRadius: -4,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(Icons.info_outline_rounded, color: p.accentInk),
                Text(
                  tr(context, '关于与更新', 'About and updates'),
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  tr(
                    context,
                    'XLMusic · 当前版本 ${Updates.version}',
                    'XLMusic · Version ${Updates.version}',
                  ),
                  style: TextStyle(color: p.muted, fontSize: 13),
                ),
              ],
            ),
            const Divider(height: 28),
            c == null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr(context, '软件更新', 'Software update'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr(
                          context,
                          '此开发版未配置更新仓库和公钥。',
                          'This build has no update repository or signing key.',
                        ),
                        style: TextStyle(color: p.muted),
                      ),
                    ],
                  )
                : ListenableBuilder(
                    listenable: c,
                    builder: (context, _) => _panel(context, c),
                  ),
          ],
        ),
      ),
    );
  }

  Widget _panel(BuildContext context, UpdateController c) {
    final p = context.palette;
    String t(String cn, String en) => tr(context, cn, en);
    final update = c.release;
    final installing = c.phase == UpdatePhase.installing;
    final failed = c.phase == UpdatePhase.error;
    final date = c.checked?.toLocal();
    final timestamp = date?.toString().substring(0, 16);
    final status = switch (c.phase) {
      UpdatePhase.idle =>
        c.private && !c.connected
            ? t(
                '连接私有仓库后即可检查更新',
                'Connect your private repository to check for updates',
              )
            : t('软件更新', 'Software update'),
      UpdatePhase.checking => t('正在检查更新…', 'Checking for updates…'),
      UpdatePhase.current =>
        c.issue == UpdateIssue.noRelease
            ? t('仓库尚未发布正式版', 'No stable release published yet')
            : t('已是最新版本', 'Up to date'),
      UpdatePhase.available => t(
        '发现新版本 ${update!.version}',
        'Version ${update.version} is available',
      ),
      UpdatePhase.installing => t('正在准备更新…', 'Preparing update…'),
      UpdatePhase.error => _issue(context, c.issue),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(13),
              ),
              child: SizedBox.square(
                dimension: 40,
                child: Center(
                  child: c.busy
                      ? SizedBox.square(
                          dimension: 19,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.accent,
                          ),
                        )
                      : Icon(
                          failed
                              ? Icons.info_outline_rounded
                              : c.phase == UpdatePhase.current
                              ? Icons.verified_outlined
                              : Icons.system_update_alt_rounded,
                          color: p.accent,
                          size: 22,
                        ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    status,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 5,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (c.private)
                        Icon(
                          c.connected
                              ? Icons.lock_outline_rounded
                              : Icons.lock_open_rounded,
                          size: 14,
                          color: p.muted,
                        ),
                      Text(
                        c.repository,
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                      if (c.private)
                        Text(
                          c.connected
                              ? t('已连接', 'Connected')
                              : t('私有', 'Private'),
                          style: TextStyle(color: p.muted, fontSize: 12),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (update != null && !failed) ...[
          const SizedBox(height: 14),
          if (update.notes.trim().isNotEmpty)
            SelectableText(
              update.notes.trim(),
              style: TextStyle(fontSize: 13, height: 1.58, color: p.ink),
            ),
          const SizedBox(height: 6),
          Text(
            c.canInstall
                ? update.name.endsWith('-windows-x64.zip')
                      ? t(
                          'Windows x64 · 安装时将重启播放器',
                          'Windows x64 · The player will restart',
                        )
                      : 'macOS  ·  ${(update.length / 1048576).toStringAsFixed(1)} MB'
                : t(
                    '当前系统暂不支持应用内安装',
                    'In-app install is unavailable on this system',
                  ),
            style: TextStyle(color: p.muted, fontSize: 12),
          ),
        ],
        const SizedBox(height: 15),
        Wrap(
          runSpacing: 7,
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (c.private && !c.connected)
              FilledButton.icon(
                key: const ValueKey('updates-connect'),
                style: actionButtonStyle,
                onPressed: c.busy ? null : () => _credentials(context, c),
                icon: const Icon(Icons.key_rounded, size: 18),
                label: Text(t('连接私有仓库', 'Connect repository')),
              ),
            if (c.phase == UpdatePhase.available && c.canInstall)
              FilledButton.icon(
                key: const ValueKey('updates-install'),
                style: actionButtonStyle,
                onPressed: c.install,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(t('下载并安装', 'Download and install')),
              ),
            if (c.connected)
              OutlinedButton.icon(
                key: const ValueKey('updates-check'),
                style: actionButtonStyle,
                onPressed: c.busy ? null : () => c.check(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(t('检查更新', 'Check for updates')),
              ),
            if (c.private && c.connected)
              TextButton(
                key: const ValueKey('updates-manage'),
                style: actionButtonStyle,
                onPressed: c.busy ? null : () => _credentials(context, c),
                child: Text(t('管理连接', 'Manage access')),
              ),
            if (timestamp != null && !installing)
              Text(
                t('上次检查  $timestamp', 'Last check  $timestamp'),
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
          ],
        ),
        Divider(height: 32, color: p.muted.withValues(alpha: .17)),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('自动检查更新', 'Automatically check for updates'),
                    style: TextStyle(
                      color: p.ink,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    t(
                      '每天检查一次，确认后再下载安装。',
                      'Check daily. Downloads start with your approval.',
                    ),
                    style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Switch(
              key: const ValueKey('updates-automatic'),
              value: c.automatic,
              onChanged: c.busy ? null : c.setAutomatic,
            ),
          ],
        ),
      ],
    );
  }

  void _credentials(BuildContext context, UpdateController c) {
    unawaited(showDialog<void>(context: context, builder: (_) => _Access(c)));
  }
}

String _issue(BuildContext context, UpdateIssue? issue) {
  String t(String cn, String en) => tr(context, cn, en);
  return switch (issue) {
    UpdateIssue.credential => t(
      '请填写 GitHub 细粒度令牌',
      'Enter a GitHub fine-grained token.',
    ),
    UpdateIssue.permission => t(
      '请确认令牌未过期，且能读取此仓库',
      'Check token expiration and read access.',
    ),
    UpdateIssue.rateLimit => t(
      'GitHub 请求过于频繁，请稍后再试',
      'GitHub rate limit reached. Try later.',
    ),
    UpdateIssue.repository => t(
      '请检查 GitHub 仓库地址',
      'Check the GitHub repository.',
    ),
    UpdateIssue.network => t(
      '暂时无法连接 GitHub，请稍后再试',
      'Could not connect to GitHub. Try again later.',
    ),
    UpdateIssue.signature => t(
      '发布清单校验失败，已停止更新',
      'Manifest verification failed. Update stopped.',
    ),
    UpdateIssue.asset => t(
      '安装包信息不一致，请重新检查',
      'Package details changed. Please check again.',
    ),
    UpdateIssue.storage => t(
      '无法读写本机更新设置，请重试',
      'Could not access local update settings.',
    ),
    UpdateIssue.unsupported => t(
      '此版本不支持应用内安装',
      'In-app install is unavailable for this version.',
    ),
    UpdateIssue.busy => t('安装程序正在运行', 'The installer is already running.'),
    _ => t('更新未完成，请重试', 'Update interrupted. Please try again.'),
  };
}

class _Access extends StatefulWidget {
  const _Access(this.controller);
  final UpdateController controller;
  @override
  State<_Access> createState() => _AccessState();
}

class _AccessState extends State<_Access> {
  final _value = TextEditingController();
  bool _submitted = false;
  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final c = widget.controller;
    if (c.busy) return;
    setState(() => _submitted = true);
    await c.check(connect: _value.text.trim());
    if (mounted && c.connected && c.phase != UpdatePhase.error) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String cn, String en) => tr(context, cn, en);
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => AlertDialog(
        scrollable: true,
        title: Text(t('连接私有更新', 'Private updates')),
        content: SizedBox(
          width: 410,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                t(
                  '创建 GitHub 细粒度令牌，只选择 ${c.repository}，将 Contents 设为只读。令牌保存在本机。',
                  'Create a fine-grained token for ${c.repository} only. Set Contents to read-only. It stays on this device.',
                ),
                style: const TextStyle(height: 1.55),
              ),
              TextButton.icon(
                key: const ValueKey('updates-github'),
                onPressed: c.busy ? null : c.openCredentialPage,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text(t('前往 GitHub 创建', 'Create on GitHub')),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('updates-token'),
                controller: _value,
                enabled: !c.busy,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                decoration: InputDecoration(
                  hintText: 'github_pat_…',
                  labelText: c.connected
                      ? t('替换只读令牌', 'Replace read token')
                      : t('只读令牌', 'Read token'),
                ),
                onSubmitted: (_) => _save(),
              ),
              if (_submitted && c.phase == UpdatePhase.error)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _issue(context, c.issue),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (c.connected)
            TextButton(
              onPressed: c.busy
                  ? null
                  : () async {
                      await c.disconnect();
                      if (context.mounted && !c.connected) {
                        Navigator.pop(context);
                      }
                    },
              child: Text(t('断开连接', 'Disconnect')),
            ),
          TextButton(
            onPressed: c.busy ? null : () => Navigator.pop(context),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('updates-validate'),
            onPressed: c.busy ? null : _save,
            child: Text(
              c.busy ? t('验证中…', 'Checking…') : t('验证并保存', 'Verify and save'),
            ),
          ),
        ],
      ),
    );
  }
}
