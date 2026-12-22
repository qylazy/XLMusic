part of 'source_ui.dart';

Future<bool?> _showSourceInstallDialog(BuildContext context, SourceInfo info) =>
    _showSourceReview(context, info, install: true);

Future<void> _showSourceDetailsDialog(
  BuildContext context,
  SourceInfo info,
  SourceCacheStats? cache,
  VoidCallback? onClearCache,
) async {
  await _showSourceReview(
    context,
    info,
    install: false,
    cache: cache,
    onClearCache: onClearCache,
  );
}

/// Install and details show the very same approved manifest, including
/// exactly which UI entries would disappear if this extension were enabled.
Future<bool?> _showSourceReview(
  BuildContext context,
  SourceInfo info, {
  required bool install,
  SourceCacheStats? cache,
  VoidCallback? onClearCache,
}) => showDialog<bool>(
  context: context,
  builder: (dialogContext) {
    final p = dialogContext.palette;
    final screen = MediaQuery.sizeOf(dialogContext);
    final tight = screen.width < 520 || screen.height < 500;
    final title = install
        ? tr(context, '安装「${info.name}」？', 'Install “${info.name}”?')
        : tr(context, '${info.name} · 权限与签名', '${info.name} · Permissions');
    final changes = info.contributes;
    final actions = info.platform?.actions ?? const <PluginTrackAction>[];
    final permissions = info.permissions.where((p) => p != 'ui.extend');
    final qualities =
        info.qualities ??
        (info.isLegacy && !install ? defaultSourceQualities : const <String>[]);

    Widget heading(String title) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: p.ink,
        ),
      ),
    );
    Widget note(String text) => Text(
      text,
      style: TextStyle(fontSize: 12.5, height: 1.5, color: p.muted),
    );

    return AlertDialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: tight ? 14 : 28,
        vertical: tight ? 10 : 24,
      ),
      titlePadding: tight ? const EdgeInsets.fromLTRB(20, 16, 20, 8) : null,
      contentPadding: tight ? const EdgeInsets.fromLTRB(20, 8, 20, 12) : null,
      actionsPadding: tight ? const EdgeInsets.fromLTRB(16, 0, 16, 12) : null,
      title: Row(
        children: [
          _PluginMark(source: info, size: tight ? 28 : 34),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: tight ? 16 : 18),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (screen.height * (tight ? .55 : .62)).clamp(
              120.0,
              520.0,
            ),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${info.kind(context)} · v${info.version}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: p.accentInk,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    _SignatureTrustBadge(
                      status: info.signatureStatus,
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                note(info.id),
                if (info.name.length > 18) note(info.name),
                const SizedBox(height: 10),
                if (info.classifier) ...[
                  note(
                    tr(
                      context,
                      '安装不会发送歌曲信息。只有手动开始 AI 分类，才会将所选歌曲的歌名、歌手和专辑发给指定服务，可能产生费用。',
                      'Installation sends no song information. When you start AI classification, the selected service receives song titles, artists and albums. Charges may apply.',
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                _SignatureVerificationCard(
                  status: info.signatureStatus,
                  publisherKey: info.publisherKey,
                  compact: tight,
                ),
                if (!info.isLegacy) ...[
                  heading(tr(context, '启用后', 'When enabled')),
                  note(info.features(context)),
                  if (info.searchable) ...[
                    const SizedBox(height: 6),
                    note(
                      tr(
                        context,
                        '在全局搜索中输入的${info.permissions.contains('search.artists') ? '歌曲和歌手' : '歌曲'}搜索词会交给「${info.name}」处理。'
                            '${info.hosts.isEmpty ? '此插件没有联网权限。' : '搜索词可能随请求发往下列域名。'}',
                        'Global ${info.permissions.contains('search.artists') ? 'song and artist' : 'song'} queries go to ${info.name}. '
                            '${info.hosts.isEmpty ? 'This plugin works offline.' : 'Queries may be sent to the domains below.'}',
                      ),
                    ),
                  ],
                ],
                if (changes.isNotEmpty) ...[
                  heading(
                    tr(
                      context,
                      '界面改动 · ui.extend',
                      'Interface changes · ui.extend',
                    ),
                  ),
                  note(
                    tr(
                      context,
                      info.hiddenCount > 0
                          ? '将隐藏 ${info.hiddenCount} 个入口，数据保留。停用或卸载即可恢复原有布局。'
                          : '停用或卸载即可恢复原有布局。',
                      info.hiddenCount > 0
                          ? 'Hides ${info.hiddenCount} shortcut(s) and preserves your data. Disable or uninstall to restore the layout.'
                          : 'Disable or uninstall to restore the layout.',
                    ),
                  ),
                  const SizedBox(height: 6),
                  _InterfaceChanges(changes: changes),
                ],
                if (info.hosts.isNotEmpty) ...[
                  heading(tr(context, '允许访问的域名', 'Allowed domains')),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final host in info.hosts)
                        _SourceHostChip(host: host, compact: tight),
                    ],
                  ),
                  if (info.isLegacy) ...[
                    const SizedBox(height: 4),
                    note(
                      tr(
                        context,
                        '播放器只会从获准的公网 HTTPS 域名获取音频。',
                        'Audio is fetched from approved public HTTPS domains only.',
                      ),
                    ),
                  ],
                ] else if (info.classifier) ...[
                  const SizedBox(height: 8),
                  note(
                    tr(
                      context,
                      '插件不能自行联网。离线分类在本机完成，AI 请求由 XLMusic 处理。',
                      'The plugin cannot connect to the network directly. Offline classification runs locally. XLMusic handles AI requests.',
                    ),
                  ),
                ] else if (!info.searchable) ...[
                  const SizedBox(height: 8),
                  note(tr(context, '此插件没有联网权限。', 'This plugin works offline.')),
                ],
                if (actions.isNotEmpty) ...[
                  heading(tr(context, '本平台的歌曲菜单', 'Platform track menu')),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final action in actions)
                        _SourceHostChip(host: action.title, compact: tight),
                    ],
                  ),
                ],
                if (permissions.isNotEmpty) ...[
                  heading(
                    install
                        ? tr(context, '申请的权限', 'Requested permissions')
                        : tr(context, '已授予权限', 'Approved permissions'),
                  ),
                  for (final perm in permissions) ...[
                    _PermissionRow(permission: perm, legacy: info.isLegacy),
                    const SizedBox(height: 5),
                  ],
                ],
                if (qualities.isNotEmpty) ...[
                  heading(tr(context, '音质档位', 'Audio quality')),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final q in qualities)
                        _SourceHostChip(
                          host: sourceQualityLabel(q),
                          compact: true,
                        ),
                    ],
                  ),
                  if (info.qualities == null) ...[
                    const SizedBox(height: 4),
                    note(
                      tr(
                        context,
                        '此插件未声明固定档位，以上为播放器默认档位。',
                        'These are the default quality options.',
                      ),
                    ),
                  ],
                ],
                if (!install && info.hasAudio) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: note(
                          cache == null
                              ? tr(context, '暂无音频缓存', 'No cached audio')
                              : tr(
                                  context,
                                  '音频缓存 ${cache.files} 首 · ${formatSourceBytes(cache.bytes)}',
                                  '${cache.files} cached · ${formatSourceBytes(cache.bytes)}',
                                ),
                        ),
                      ),
                      if (cache != null && onClearCache != null)
                        TextButton(
                          onPressed: () {
                            Navigator.pop(dialogContext);
                            onClearCache();
                          },
                          child: Text(tr(context, '清理缓存', 'Clear cache')),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        if (install)
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(context, '取消', 'Cancel')),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, install),
          child: Text(
            install
                ? tr(context, '安装并启用', 'Install and enable')
                : tr(context, '关闭', 'Close'),
          ),
        ),
      ],
    );
  },
);

class _InterfaceChanges extends StatelessWidget {
  const _InterfaceChanges({required this.changes});

  final List<PluginContribution> changes;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.panelMuted,
        borderRadius: actionButtonRadius,
      ),
      child: Column(
        spacing: 9,
        children: [
          for (final change in changes)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  switch (change.op) {
                    'add' => Icons.add_circle_outline_rounded,
                    'remove' => Icons.remove_circle_outline_rounded,
                    _ => Icons.edit_outlined,
                  },
                  color: change.op == 'remove' ? p.danger : p.accentInk,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    change.command == 'open.classifier'
                        ? tr(
                            context,
                            '侧栏新增「${change.label}」 · 打开歌曲分类',
                            'Adds “${change.label}” to the sidebar for song classification',
                          )
                        : change.description,
                    style: TextStyle(color: p.ink, fontSize: 12.5, height: 1.4),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SignatureVerificationCard extends StatelessWidget {
  const _SignatureVerificationCard({
    required this.status,
    required this.publisherKey,
    required this.compact,
  });

  final SourceSignatureStatus status;
  final String? publisherKey;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (
      IconData icon,
      String heading,
      String body,
      Color tone,
      Color bg,
    ) = switch (status) {
      SourceSignatureStatus.official => (
        Icons.verified_rounded,
        tr(context, '官方插件', 'Official plugin'),
        publisherKey == null
            ? tr(
                context,
                '文件指纹与 XLMusic 旧版内置插件一致。',
                'Matches the bundled plugin from an earlier XLMusic release.',
              )
            : tr(
                context,
                '已验证 XLMusic 插件发布签名。',
                'Verified the XLMusic plugin signature.',
              ),
        p.accentInk,
        p.accentSoft,
      ),
      SourceSignatureStatus.trusted => (
        Icons.verified_rounded,
        tr(context, '签名有效 · 可信发布者', 'Valid signature · Trusted publisher'),
        tr(
          context,
          'Ed25519 签名验证通过，且公钥与本应用配置的可信发布者匹配。安装后该标识将持续绑定此公钥。',
          'The Ed25519 signature matches a trusted publisher. Installing binds this plugin ID to the publisher’s public key.',
        ),
        p.accentInk,
        p.accentSoft.withValues(alpha: p.isDark ? .48 : .72),
      ),
      SourceSignatureStatus.verified => (
        Icons.vpn_key_outlined,
        tr(context, '签名有效 · 未知发布者', 'Valid signature · Unknown publisher'),
        tr(
          context,
          'Ed25519 签名有效，发布者尚未验证。安装前请核对下方公钥。插件标识会持续绑定此公钥，卸载后仍保留绑定以防被替换。',
          'The Ed25519 signature is valid. Verify the public key below before installing this unknown publisher’s plugin. The plugin ID will stay bound to the key after removal.',
        ),
        p.isDark
            ? p.accentSecondary
            : Color.lerp(p.accentSecondary, p.ink, .16)!,
        p.accentSecondary.withValues(alpha: p.isDark ? .14 : .08),
      ),
      SourceSignatureStatus.unsigned => (
        Icons.gpp_maybe_outlined,
        tr(context, '未签名插件', 'Unsigned plugin'),
        tr(
          context,
          '此文件未经发布者签名验证，请仅安装可信来源。',
          'The publisher cannot be verified. Only install files from sources you trust.',
        ),
        p.isDark ? p.accentWarm : Color.lerp(p.accentWarm, p.ink, .18)!,
        p.accentWarm.withValues(alpha: p.isDark ? .14 : .08),
      ),
    };

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 10 : 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tone.withValues(alpha: .32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: tone),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  heading,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: p.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            body,
            style: TextStyle(fontSize: 12, color: p.ink, height: 1.48),
          ),
          if (publisherKey != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: p.panel.withValues(alpha: p.isDark ? .78 : .90),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.line),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      tr(
                        context,
                        'Ed25519 公钥：${sourceKeyPreview(publisherKey!)}',
                        'Ed25519 public key · ${sourceKeyPreview(publisherKey!)}',
                      ),
                      style: TextStyle(
                        fontSize: 11,
                        color: p.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Tooltip(
                    message: tr(context, '复制完整公钥', 'Copy full public key'),
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 26,
                        minHeight: 26,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        unawaited(
                          Clipboard.setData(ClipboardData(text: publisherKey!)),
                        );
                        message(
                          context,
                          tr(context, '已复制发布者公钥', 'Publisher key copied'),
                        );
                      },
                      icon: Icon(Icons.copy_rounded, size: 14, color: p.muted),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({required this.permission, required this.legacy});

  final bool legacy;

  final String permission;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (title, detail) = sourcePermissionDetail(
      permission,
      legacy: legacy,
      english:
          context
              .dependOnInheritedWidgetOfExactType<AppLanguageScope>()
              ?.language ==
          AppLanguage.english,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.panelMuted.withValues(alpha: p.isDark ? .65 : .80),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$title · $permission',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: p.ink,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            detail,
            style: TextStyle(fontSize: 11.5, color: p.muted, height: 1.4),
          ),
        ],
      ),
    );
  }
}

Future<_ResolveRequest?> _showResolveTrackDialog(
  BuildContext context, {
  required SourceInfo primary,
  required List<SourceInfo> allEnabled,
}) => showDialog<_ResolveRequest>(
  context: context,
  builder: (_) => _ResolveTrackDialog(primary: primary, allEnabled: allEnabled),
);

class _ResolveTrackDialog extends StatefulWidget {
  const _ResolveTrackDialog({required this.primary, required this.allEnabled});

  final SourceInfo primary;
  final List<SourceInfo> allEnabled;

  @override
  State<_ResolveTrackDialog> createState() => _ResolveTrackDialogState();
}

class _ResolveTrackDialogState extends State<_ResolveTrackDialog> {
  final _titleController = TextEditingController();
  final _artistController = TextEditingController();
  late final List<String> _qualities;
  late String _quality;
  bool _allowFallback = false;
  bool _useSystemProxy = false;
  late List<SourceInfo> _fallbackOrder;
  late Set<String> _approvedFallbackIds;

  @override
  void initState() {
    super.initState();
    final declared = widget.primary.qualities;
    _qualities = declared != null && declared.isNotEmpty
        ? declared
        : defaultSourceQualities;
    _quality = _qualities.first;
    _fallbackOrder = [
      for (final s in widget.allEnabled)
        if (s.id != widget.primary.id) s,
    ];
    _approvedFallbackIds = {for (final s in _fallbackOrder) s.id};
  }

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    super.dispose();
  }

  void _moveFallback(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _fallbackOrder.length) return;
    setState(() {
      final item = _fallbackOrder.removeAt(index);
      _fallbackOrder.insert(target, item);
    });
  }

  void _submit() {
    final approvedFallbacks = _allowFallback
        ? [
            for (final s in _fallbackOrder)
              if (_approvedFallbackIds.contains(s.id)) s,
          ]
        : const <SourceInfo>[];
    Navigator.pop<_ResolveRequest>(context, (
      title: _titleController.text,
      artist: _artistController.text,
      quality: _quality,
      allowFallback: _allowFallback && approvedFallbacks.isNotEmpty,
      fallbacks: approvedFallbacks,
      useSystemProxy: _useSystemProxy,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final screen = MediaQuery.sizeOf(context);
    final tight = screen.width < 520 || screen.height < 500;
    final hasOthers = _fallbackOrder.isNotEmpty;
    final approvedCount = _fallbackOrder
        .where((s) => _approvedFallbackIds.contains(s.id))
        .length;

    return AlertDialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: tight ? 14 : 28,
        vertical: tight ? 10 : 24,
      ),
      titlePadding: tight ? const EdgeInsets.fromLTRB(20, 14, 20, 8) : null,
      contentPadding: tight ? const EdgeInsets.fromLTRB(20, 8, 20, 10) : null,
      actionsPadding: tight ? const EdgeInsets.fromLTRB(16, 0, 16, 10) : null,
      title: Row(
        children: [
          Expanded(
            child: Text(
              widget.primary.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: tight ? 16 : 18),
            ),
          ),
          const SizedBox(width: 8),
          _SignatureTrustBadge(
            status: widget.primary.signatureStatus,
            compact: true,
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: (screen.height * (tight ? 0.54 : 0.60)).clamp(
            150.0,
            480.0,
          ),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _titleController,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: tr(context, '歌名', 'Song title'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _artistController,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: tr(context, '歌手（选填）', 'Artist (optional)'),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(
                    tr(context, '请求音质', 'Audio quality'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.muted,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    widget.primary.qualities != null
                        ? tr(context, '插件声明档位', 'Plugin options')
                        : tr(context, '默认档位', 'Default options'),
                    style: TextStyle(fontSize: 11, color: p.subtle),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final q in _qualities)
                    _QualityChoicePill(
                      label: sourceQualityLabel(q),
                      selected: _quality == q,
                      onTap: () => setState(() => _quality = q),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: EdgeInsets.all(tight ? 10 : 12),
                decoration: BoxDecoration(
                  color: p.panelMuted.withValues(alpha: p.isDark ? .62 : .78),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: _allowFallback
                        ? p.accent.withValues(alpha: .35)
                        : p.line,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr(context, '失败换源授权', 'Allow fallback sources'),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: p.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                hasOthers
                                    ? tr(
                                        context,
                                        '默认仅使用当前音源。开启后仅在主音源失败时按顺序尝试已批准的备用源。',
                                        'Try approved alternatives in order only if the main source fails.',
                                      )
                                    : tr(
                                        context,
                                        '当前仅启用 1 个音源，不会自动切换其他音源。',
                                        'Only one source is enabled. No fallback is available.',
                                      ),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: p.muted,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (hasOthers)
                          Switch(
                            value: _allowFallback,
                            onChanged: (v) =>
                                setState(() => _allowFallback = v),
                          ),
                      ],
                    ),
                    if (hasOthers && _allowFallback) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: p.accentWarm.withValues(
                            alpha: p.isDark ? .13 : .08,
                          ),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: p.accentWarm.withValues(alpha: .28),
                          ),
                        ),
                        child: Text(
                          tr(
                            context,
                            '换源时将向下方已勾选音源发送歌名、歌手与同一档位「$_quality」（宿主不自动降档，每次切换前重新校验权限与域名白名单）。',
                            'Selected sources receive the same title, artist, and quality ($_quality). Permissions and domains are checked before each attempt.',
                          ),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: p.ink,
                            height: 1.42,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (var i = 0; i < _fallbackOrder.length; i++) ...[
                        _FallbackSourceOption(
                          index: i,
                          total: _fallbackOrder.length,
                          source: _fallbackOrder[i],
                          checked: _approvedFallbackIds.contains(
                            _fallbackOrder[i].id,
                          ),
                          supportsQuality:
                              _fallbackOrder[i].qualities?.contains(_quality) ??
                              true,
                          onChanged: (v) {
                            setState(() {
                              if (v) {
                                _approvedFallbackIds.add(_fallbackOrder[i].id);
                              } else {
                                _approvedFallbackIds.remove(
                                  _fallbackOrder[i].id,
                                );
                              }
                            });
                          },
                          onMoveUp: i > 0 ? () => _moveFallback(i, -1) : null,
                          onMoveDown: i < _fallbackOrder.length - 1
                              ? () => _moveFallback(i, 1)
                              : null,
                        ),
                        if (i < _fallbackOrder.length - 1)
                          const SizedBox(height: 6),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Semantics(
                toggled: _useSystemProxy,
                label: tr(context, '本次允许使用系统代理', 'Use system proxy this time'),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () =>
                        setState(() => _useSystemProxy = !_useSystemProxy),
                    child: AnimatedContainer(
                      duration: Motion.duration(context, Motion.fast),
                      width: double.infinity,
                      padding: EdgeInsets.symmetric(
                        horizontal: tight ? 8 : 10,
                        vertical: tight ? 7 : 8,
                      ),
                      decoration: BoxDecoration(
                        color: _useSystemProxy
                            ? p.accentWarm.withValues(
                                alpha: p.isDark ? .11 : .06,
                              )
                            : p.panelMuted.withValues(
                                alpha: p.isDark ? .42 : .58,
                              ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _useSystemProxy
                              ? p.accentWarm.withValues(alpha: .36)
                              : p.line,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 24,
                            height: 24,
                            child: Checkbox(
                              key: const ValueKey(
                                'resolve-system-proxy-checkbox',
                              ),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              value: _useSystemProxy,
                              onChanged: (v) =>
                                  setState(() => _useSystemProxy = v ?? false),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 2,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      tr(
                                        context,
                                        '本次允许使用系统代理',
                                        'Use system proxy this time',
                                      ),
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: p.ink,
                                      ),
                                    ),
                                    Text(
                                      tr(context, '仅本次有效', 'Once only'),
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: _useSystemProxy
                                            ? (p.isDark
                                                  ? p.accentWarm
                                                  : Color.lerp(
                                                      p.accentWarm,
                                                      p.ink,
                                                      .18,
                                                    )!)
                                            : p.subtle,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  tr(
                                    context,
                                    '默认关闭；只在遇到 Fake-IP（198.18.0.0/15）等解析受限情况时连接系统设置中的本机代理，代理可获知访问域名。',
                                    'Off by default. For restricted DNS such as Fake IP (198.18.0.0/15), the configured local proxy may see requested domains.',
                                  ),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: p.muted,
                                    height: 1.4,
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
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr(context, '取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(
            _allowFallback && approvedCount > 0
                ? tr(
                    context,
                    '获取并播放（含 $approvedCount 备用源）',
                    'Play ($approvedCount backups)',
                  )
                : tr(context, '获取并播放', 'Fetch and play'),
          ),
        ),
      ],
    );
  }
}

class _QualityChoicePill extends StatelessWidget {
  const _QualityChoicePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: TactilePress(
        onTap: onTap,
        pressedScale: 0.95,
        child: AnimatedContainer(
          duration: Motion.duration(context, Motion.fast),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
          decoration: BoxDecoration(
            color: selected ? p.accentSoft : p.panelMuted,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? p.accent.withValues(alpha: p.isDark ? .48 : .38)
                  : p.line,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? p.accentInk : p.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _FallbackSourceOption extends StatelessWidget {
  const _FallbackSourceOption({
    required this.index,
    required this.total,
    required this.source,
    required this.checked,
    required this.supportsQuality,
    required this.onChanged,
    required this.onMoveUp,
    required this.onMoveDown,
  });

  final int index;
  final int total;
  final SourceInfo source;
  final bool checked;
  final bool supportsQuality;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: checked ? p.accent.withValues(alpha: .32) : p.line,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Checkbox(
            visualDensity: VisualDensity.compact,
            value: checked,
            onChanged: (v) => onChanged(v ?? false),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 3,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${index + 1}. ${source.name}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                    if (!supportsQuality)
                      Text(
                        tr(
                          context,
                          '不支持当前音质（将跳过）',
                          'Quality unavailable · Skipped',
                        ),
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: p.accentWarm,
                        ),
                      ),
                  ],
                ),
                if (source.hosts.isNotEmpty)
                  Text(
                    source.hosts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.subtle),
                  ),
              ],
            ),
          ),
          if (total > 1) ...[
            IconButton(
              tooltip: tr(context, '上移优先级', 'Move up'),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: EdgeInsets.zero,
              onPressed: onMoveUp,
              icon: Icon(
                Icons.arrow_upward_rounded,
                size: 15,
                color: onMoveUp == null
                    ? p.subtle.withValues(alpha: .4)
                    : p.muted,
              ),
            ),
            IconButton(
              tooltip: tr(context, '下移优先级', 'Move down'),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: EdgeInsets.zero,
              onPressed: onMoveDown,
              icon: Icon(
                Icons.arrow_downward_rounded,
                size: 15,
                color: onMoveDown == null
                    ? p.subtle.withValues(alpha: .4)
                    : p.muted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _showFetchAttemptsDialog(
  BuildContext context, {
  required String title,
  required List<SourceAttempt> attempts,
  SourceFetchResult? result,
  String? errorMessage,
}) {
  final screen = MediaQuery.sizeOf(context);
  final tight = screen.width < 520 || screen.height < 500;

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final p = dialogContext.palette;
      return AlertDialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: tight ? 14 : 28,
          vertical: tight ? 10 : 24,
        ),
        titlePadding: tight ? const EdgeInsets.fromLTRB(20, 16, 20, 8) : null,
        contentPadding: tight ? const EdgeInsets.fromLTRB(20, 8, 20, 12) : null,
        actionsPadding: tight ? const EdgeInsets.fromLTRB(16, 0, 16, 12) : null,
        title: Text(
          result != null
              ? tr(context, '「$title」解析记录', 'Attempts for “$title”')
              : tr(context, '「$title」获取失败', 'Could not fetch “$title”'),
          style: TextStyle(fontSize: tight ? 16 : 18),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 460,
            maxHeight: (screen.height * (tight ? 0.52 : 0.56)).clamp(
              140.0,
              440.0,
            ),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (result != null) ...[
                  Text(
                    tr(
                      context,
                      '成功来源：${result.source.name} · 请求音质：${sourceQualityLabel(result.quality)} · ${result.fromCache ? '使用音频缓存' : '新获取并缓存'}',
                      'Source: ${result.source.name} · Quality: ${sourceQualityLabel(result.quality)} · ${result.fromCache ? "Cached" : "Downloaded"}',
                    ),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.accentInk,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                ] else if (attempts.isEmpty && errorMessage != null) ...[
                  Text(
                    errorMessage,
                    style: TextStyle(fontSize: 13, color: p.danger),
                  ),
                ],
                for (final attempt in attempts) ...[
                  _AttemptRow(attempt: attempt),
                  const SizedBox(height: 7),
                ],
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr(context, '知道了', 'Got it')),
          ),
        ],
      );
    },
  );
}

class _AttemptRow extends StatelessWidget {
  const _AttemptRow({required this.attempt});

  final SourceAttempt attempt;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (
      IconData icon,
      String statusText,
      Color tone,
    ) = switch (attempt.status) {
      SourceAttemptStatus.succeeded => (
        Icons.check_circle_outline_rounded,
        tr(context, '成功', 'Success'),
        p.accentInk,
      ),
      SourceAttemptStatus.skipped => (
        Icons.skip_next_rounded,
        tr(context, '跳过', 'Skipped'),
        p.accentWarm,
      ),
      SourceAttemptStatus.failed => (
        Icons.error_outline_rounded,
        tr(context, '失败', 'Failed'),
        p.danger,
      ),
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.panelMuted.withValues(alpha: p.isDark ? .65 : .80),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: tone),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        attempt.source.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: p.ink,
                        ),
                      ),
                    ),
                    Text(
                      statusText,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: tone,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  attempt.message,
                  style: TextStyle(fontSize: 11.5, color: p.muted, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool?> _showUninstallSourceDialog(
  BuildContext context,
  SourceInfo source,
) => showDialog<bool>(
  context: context,
  builder: (dialogContext) {
    final p = dialogContext.palette;
    final signedNote = source.publisherKey != null
        ? tr(
            context,
            '将保留发布者公钥绑定，防止其他签名的插件冒用该标识。',
            'The publisher key remains linked to prevent another publisher from taking over the ID.',
          )
        : '';
    return AlertDialog(
      title: Text(
        tr(
          context,
          '卸载${source.kind(context)}？',
          'Uninstall ${source.kind(context)}?',
        ),
      ),
      content: Text(
        tr(
          dialogContext,
          '将移除「${source.name}」${source.hasAudio ? '及其音频缓存' : ''}。'
              '${source.contributes.isEmpty ? '' : '该插件对界面的改动会一并撤销。'}${signedNote.isEmpty ? '' : '\n$signedNote'}',
          'Remove “${source.name}”${source.hasAudio ? " and its cached audio" : ""}?'
              '${source.contributes.isEmpty ? "" : " This also removes its interface changes."}${signedNote.isEmpty ? "" : "\n$signedNote"}',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(tr(context, '取消', 'Cancel')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: p.danger,
            foregroundColor: p.onDanger,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(tr(context, '卸载', 'Uninstall')),
        ),
      ],
    );
  },
);

Future<bool?> _showUninstallBrokenDialog(
  BuildContext context,
  SourceIssue issue,
) => showDialog<bool>(
  context: context,
  builder: (dialogContext) {
    final p = dialogContext.palette;
    return AlertDialog(
      title: Text(tr(context, '卸载异常插件？', 'Remove broken plugin?')),
      content: Text(
        tr(
          context,
          '将移除异常安装项「${issue.id}」并清理其音频缓存。\n原因：${issue.message}',
          'Remove “${issue.id}” and its audio cache?\nReason: ${issue.message}',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(tr(context, '取消', 'Cancel')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: p.danger,
            foregroundColor: p.onDanger,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(tr(context, '确认移除', 'Remove')),
        ),
      ],
    );
  },
);

Future<bool?> _showClearCacheDialog(
  BuildContext context, {
  String? sourceLabel,
  String? sourceId,
}) => showDialog<bool>(
  context: context,
  builder: (dialogContext) {
    final p = dialogContext.palette;
    return AlertDialog(
      title: Text(
        sourceLabel != null
            ? tr(context, '清理音源缓存？', 'Clear audio cache?')
            : tr(context, '清理全部音源缓存？', 'Clear all audio caches?'),
      ),
      content: Text(
        sourceLabel != null
            ? tr(
                context,
                '将删除「$sourceLabel」的已缓存音频文件，不影响你的本地曲库和已安装插件。',
                'Delete cached audio for “$sourceLabel”? Your library and plugins will stay intact.',
              )
            : tr(
                context,
                '将删除所有音源插件的已缓存音频文件，不影响你的本地曲库和已安装插件。',
                'Delete cached audio for all sources? Your library and plugins will stay intact.',
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(tr(context, '取消', 'Cancel')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: p.danger,
            foregroundColor: p.onDanger,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(tr(context, '清理', 'Clear')),
        ),
      ],
    );
  },
);
