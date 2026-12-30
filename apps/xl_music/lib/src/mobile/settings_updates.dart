import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../release_feed.dart';
import '../update_controller.dart';
import '../updates.dart';
import 'neon.dart';
import 'settings_channel.dart';

/// Mobile-native About & Software Updates card designed for Android.
///
/// Replaces desktop centered dialogs with [showNeonSheet] for private GitHub
/// token management, clearly reports unsigned/dev build status, never triggers
/// unrequested downloads, and integrates Android's `releases` channel method.
class MobileUpdateCard extends StatelessWidget {
  const MobileUpdateCard({
    super.key,
    required this.updates,
    required this.bridge,
  });

  final UpdateController? updates;
  final MobileSettingsBridge bridge;

  Future<void> _openReleases(BuildContext context) async {
    final ok = await bridge.releases();
    if (!context.mounted) return;
    if (!ok) {
      showNeonToast(
        context,
        tr(
          context,
          '暂时无法打开发布页面，请在浏览器访问 GitHub Releases',
          'Could not open the releases page. Visit GitHub Releases in your browser.',
        ),
        tone: NeonNoticeTone.warning,
      );
    }
  }

  Future<void> _openPrivateAccessSheet(
    BuildContext context,
    UpdateController controller,
  ) => showNeonSheet<void>(
    context,
    builder: (ctx) => _PrivateAccessSheet(controller: controller),
  );

  @override
  Widget build(BuildContext context) {
    final c = updates;
    if (c == null) {
      return NeonGroupCard(
        key: const ValueKey('mobile-update-card'),
        title: tr(context, '关于与更新', 'About & updates'),
        children: [
          NeonListRow(
            icon: Icons.music_note_rounded,
            title: 'XLMusic',
            subtitle:
                'v${Updates.version} · ${kReleaseMode ? tr(context, '本地版', 'Local build') : tr(context, '开发版', 'Dev build')}',
            trailing: NeonPillButton(
              key: const ValueKey('mobile-updates-releases'),
              label: tr(context, '发布页', 'Releases'),
              tone: NeonButtonTone.secondary,
              compact: true,
              onPressed: () => unawaited(_openReleases(context)),
            ),
          ),
        ],
      );
    }

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => _buildControllerCard(context, c),
    );
  }

  Widget _buildControllerCard(BuildContext context, UpdateController c) {
    final t = context.neon;
    String label(String zh, String en) => tr(context, zh, en);

    final release = c.release;
    final failed = c.phase == UpdatePhase.error;
    final sizeLabel = release == null || release.length == 0
        ? ''
        : '${formatMobileBytes(release.length)} · ';

    final statusSummary = switch (c.phase) {
      UpdatePhase.idle =>
        c.private && !c.connected
            ? label('需连接私有仓库', 'Private repo')
            : 'v${Updates.version}',
      UpdatePhase.checking => label('正在检查更新…', 'Checking…'),
      UpdatePhase.current =>
        c.issue == UpdateIssue.noRelease
            ? label('暂无适配新版本', 'No newer release')
            : label('已是最新 · v${Updates.version}', 'Up to date · v${Updates.version}'),
      UpdatePhase.available => label(
        '发现新版本 ${release!.version}',
        'Version ${release.version} available',
      ),
      UpdatePhase.installing => label('正在准备更新…', 'Preparing update…'),
      UpdatePhase.error => _updateIssueText(context, c.issue),
    };

    return NeonGroupCard(
      key: const ValueKey('mobile-update-card'),
      title: label('关于与更新', 'About & updates'),
      children: [
        NeonListRow(
          icon: failed
              ? Icons.error_outline_rounded
              : c.phase == UpdatePhase.current
              ? Icons.verified_outlined
              : Icons.music_note_rounded,
          iconColor: failed
              ? t.danger
              : c.phase == UpdatePhase.current
              ? t.success
              : t.accentInk,
          title: 'XLMusic',
          subtitle: statusSummary,
          trailing: c.busy
              ? (NeonMotion.reduced(context)
                    ? Icon(Icons.sync_rounded, size: 18, color: t.accentInk)
                    : SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: t.accent,
                        ),
                      ))
              : c.private && !c.connected
              ? NeonPillButton(
                  key: const ValueKey('mobile-updates-connect'),
                  label: label('连接', 'Connect'),
                  compact: true,
                  onPressed: () => unawaited(_openPrivateAccessSheet(context, c)),
                )
              : c.phase == UpdatePhase.available && c.canInstall
              ? NeonPillButton(
                  key: const ValueKey('mobile-updates-install'),
                  label: label('更新', 'Update'),
                  compact: true,
                  onPressed: () => unawaited(c.install()),
                )
              : c.phase == UpdatePhase.available && !c.canInstall
              ? NeonPillButton(
                  key: const ValueKey('mobile-updates-open-release'),
                  label: label('下载', 'Download'),
                  compact: true,
                  onPressed: () => unawaited(_openReleases(context)),
                )
              : NeonPillButton(
                  key: const ValueKey('mobile-updates-check'),
                  label: label('检查更新', 'Check'),
                  tone: NeonButtonTone.secondary,
                  compact: true,
                  onPressed: () => unawaited(c.check()),
                ),
          stackedBottom: release != null && !failed
              ? Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: t.surfaceMuted,
                    borderRadius: BorderRadius.circular(NeonRadius.md),
                    border: Border.all(color: t.hairline, width: 0.7),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 5,
                    children: [
                      if (release.notes.trim().isNotEmpty)
                        Text(
                          release.notes.trim(),
                          style: NeonTypography.bodySmall(t)
                              .copyWith(color: t.ink, height: 1.46),
                        ),
                      Text(
                        c.canInstall
                            ? '$sizeLabel${label('下载后校验签名，再由系统确认安装', 'Verified signature before Android install')}'
                            : '$sizeLabel${label('请前往发布页下载更新安装包', 'Download package from Releases')}',
                        style: NeonTypography.bodySmall(t).copyWith(
                          fontFeatures: NeonTypography.tabular,
                          fontSize: 11.8,
                        ),
                      ),
                    ],
                  ),
                )
              : null,
        ),
        NeonListRow(
          icon: Icons.autorenew_rounded,
          title: label('自动检查更新', 'Auto-check updates'),
          subtitle: label('确认后才下载安装', 'Downloads only with approval'),
          trailing: Switch(
            key: const ValueKey('mobile-updates-automatic'),
            value: c.automatic,
            onChanged: c.busy ? null : (v) => unawaited(c.setAutomatic(v)),
          ),
        ),
        if (c.private && c.connected)
          NeonListRow(
            key: const ValueKey('mobile-updates-manage'),
            icon: Icons.lock_outline_rounded,
            title: label('管理私有仓库连接', 'Manage private repository'),
            showChevron: true,
            onTap: c.busy
                ? null
                : () => unawaited(_openPrivateAccessSheet(context, c)),
          ),
        if (!(c.phase == UpdatePhase.available && !c.canInstall))
          NeonListRow(
            key: const ValueKey('mobile-updates-releases'),
            icon: Icons.open_in_new_rounded,
            title: label('发布页', 'Releases'),
            showChevron: true,
            onTap: () => unawaited(_openReleases(context)),
          ),
      ],
    );
  }
}

class _PrivateAccessSheet extends StatefulWidget {
  const _PrivateAccessSheet({required this.controller});

  final UpdateController controller;

  @override
  State<_PrivateAccessSheet> createState() => _PrivateAccessSheetState();
}

class _PrivateAccessSheetState extends State<_PrivateAccessSheet> {
  final TextEditingController _tokenController = TextEditingController();
  bool _submitted = false;

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _verifyAndSave() async {
    final c = widget.controller;
    if (c.busy) return;
    setState(() => _submitted = true);
    await c.check(connect: _tokenController.text.trim());
    if (mounted && c.connected && c.phase != UpdatePhase.error) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;
    final c = widget.controller;
    String label(String zh, String en) => tr(context, zh, en);

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NeonSheetHeader(
            title: label('连接私有更新仓库', 'Private update repository'),
            subtitle: c.repository,
            trailing: IconButton(
              tooltip: label('关闭', 'Close'),
              onPressed: c.busy ? null : () => Navigator.of(context).pop(),
              icon: Icon(Icons.close_rounded, color: t.muted),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(pad, 14, pad, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Text(
                    label(
                      '创建 GitHub 细粒度令牌，只选择 ${c.repository}，将 Contents 设为只读。令牌仅保存在本机安全存储中。',
                      'Create a fine-grained GitHub token scoped only to ${c.repository} with Contents read-only. It stays in secure device storage.',
                    ),
                    style: NeonTypography.bodyMedium(t)
                        .copyWith(color: t.muted, fontSize: 13.5),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: NeonPillButton(
                      key: const ValueKey('mobile-updates-github'),
                      label: label('前往 GitHub 创建', 'Create on GitHub'),
                      icon: Icons.open_in_new_rounded,
                      tone: NeonButtonTone.tonal,
                      compact: true,
                      onPressed: c.busy
                          ? null
                          : () => unawaited(c.openCredentialPage()),
                    ),
                  ),
                  TextField(
                    key: const ValueKey('mobile-updates-token'),
                    controller: _tokenController,
                    enabled: !c.busy,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      hintText: 'github_pat_…',
                      labelText: c.connected
                          ? label('替换只读令牌', 'Replace read token')
                          : label('只读令牌', 'Read token'),
                    ),
                    onSubmitted: (_) => unawaited(_verifyAndSave()),
                  ),
                  if (_submitted && c.phase == UpdatePhase.error)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: t.dangerSoft,
                        borderRadius: BorderRadius.circular(NeonRadius.sm),
                        border: Border.all(
                          color: t.danger.withValues(alpha: .30),
                        ),
                      ),
                      child: Text(
                        _updateIssueText(context, c.issue),
                        style: NeonTypography.bodySmall(t)
                            .copyWith(color: t.danger),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Row(
                    spacing: 10,
                    children: [
                      if (c.connected)
                        NeonPillButton(
                          key: const ValueKey('mobile-updates-disconnect'),
                          label: label('断开', 'Disconnect'),
                          tone: NeonButtonTone.danger,
                          compact: true,
                          onPressed: c.busy
                              ? null
                              : () async {
                                  await c.disconnect();
                                  if (context.mounted && !c.connected) {
                                    Navigator.of(context).pop();
                                  }
                                },
                        ),
                      Expanded(
                        child: NeonPillButton(
                          key: const ValueKey('mobile-updates-validate'),
                          label: c.busy
                              ? label('验证中…', 'Checking…')
                              : label('验证并保存', 'Verify & save'),
                          loading: c.busy,
                          expanded: true,
                          onPressed: c.busy
                              ? null
                              : () => unawaited(_verifyAndSave()),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _updateIssueText(BuildContext context, UpdateIssue? issue) {
  String label(String zh, String en) => tr(context, zh, en);
  return switch (issue) {
    UpdateIssue.credential => label(
      '请填写 GitHub 细粒度令牌',
      'Enter a GitHub fine-grained token.',
    ),
    UpdateIssue.permission => label(
      '请确认令牌未过期，且能读取此仓库',
      'Check token expiration and read access.',
    ),
    UpdateIssue.rateLimit => label(
      'GitHub 请求过于频繁，请稍后再试',
      'GitHub rate limit reached. Try again later.',
    ),
    UpdateIssue.repository => label(
      '请检查 GitHub 仓库地址',
      'Check the GitHub repository configuration.',
    ),
    UpdateIssue.network => label(
      '暂时无法连接 GitHub，请稍后再试',
      'Could not connect to GitHub. Try again later.',
    ),
    UpdateIssue.signature => label(
      '发布清单校验失败，已停止更新',
      'Manifest signature verification failed. Update stopped.',
    ),
    UpdateIssue.asset => label(
      '安装包信息不一致，请重新检查',
      'Package details changed. Please check again.',
    ),
    UpdateIssue.storage => label(
      '无法读写本机更新设置，请重试',
      'Could not access local update settings.',
    ),
    UpdateIssue.unsupported => label(
      '此版本不支持应用内安装',
      'In-app install is unavailable for this version.',
    ),
    UpdateIssue.busy => label('安装程序正在运行', 'The installer is already running.'),
    _ => label('更新未完成，请重试', 'Update interrupted. Please try again.'),
  };
}
