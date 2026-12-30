import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../library.dart';
import 'landing_art.dart';
import 'neon.dart';

/// Opens the Android-first local music import sheet with honest permission vs.
/// copy explanations, live [Catalog.importCount] progress, and remembered
/// folder management.
Future<void> showMobileImport(
  BuildContext context, {
  required Catalog catalog,
  required Future<int?> Function(bool folder, {MusicImport action}) addMusic,
  bool hasPlayer = false,
}) async {
  final summary = await showNeonSheet<String>(
    context,
    maxHeightFraction: 0.90,
    builder: (sheetContext) =>
        MobileImportSheet(catalog: catalog, addMusic: addMusic),
  );
  if (!context.mounted || summary == null) return;
  final layout = context.neonMetrics;
  final controls = layout.useSideRail ? 0.0 : layout.dockHeight;
  final mini = hasPlayer ? layout.miniPlayerHeight + layout.dockGap : 0;
  showNeonToast(
    context,
    summary,
    tone: NeonNoticeTone.success,
    bottomMargin: controls + mini + 16,
  );
}

/// Sheet content for [showMobileImport]. Exposes optional folder hooks so
/// widget tests on host platforms can verify saved-folder rescanning and
/// forgetting without Android platform channels.
class MobileImportSheet extends StatefulWidget {
  const MobileImportSheet({
    required this.catalog,
    required this.addMusic,
    super.key,
    this.loadFolders,
    this.forgetFolder,
  });

  final Catalog catalog;
  final Future<int?> Function(bool folder, {MusicImport action}) addMusic;
  final Future<List<MusicFolder>> Function()? loadFolders;
  final Future<void> Function(MusicFolder folder)? forgetFolder;

  @override
  State<MobileImportSheet> createState() => _MobileImportSheetState();
}

class _MobileImportSheetState extends State<MobileImportSheet> {
  final _scroll = ScrollController();
  List<MusicFolder> _folders = const [];
  bool _loadingFolders = false;
  MusicImport? _activeAction;
  bool _activeFolderFlag = false;
  String? _errorMessage;
  String? _resultMessage;

  bool get _busy => widget.catalog.importing || _activeAction != null;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _revealStatus() {
    if (!_scroll.hasClients || _scroll.offset <= 0) return;
    if (NeonMotion.reduced(context)) {
      _scroll.jumpTo(0);
    } else {
      unawaited(
        _scroll.animateTo(
          0,
          duration: NeonMotion.release,
          curve: NeonMotion.emphasized,
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_refreshFolders());
  }

  Future<List<MusicFolder>> _fetchFolders() {
    final override = widget.loadFolders;
    if (override != null) return override();
    final lib = widget.catalog.library;
    if (lib is LocalLibrary) return lib.folders();
    return Future<List<MusicFolder>>.value(const []);
  }

  Future<void> _performForget(MusicFolder folder) {
    final override = widget.forgetFolder;
    if (override != null) return override(folder);
    final lib = widget.catalog.library;
    if (lib is LocalLibrary) return lib.forgetFolder(folder);
    return Future<void>.value();
  }

  Future<void> _refreshFolders() async {
    if (!mounted) return;
    setState(() => _loadingFolders = true);
    try {
      final loaded = await _fetchFolders();
      if (!mounted) return;
      setState(() => _folders = loaded);
    } on PlatformException {
      // Non-Android hosts or unavailable channels safely report no saved trees.
    } on MissingPluginException {
      // Ignore in test hosts without Android document plugin registered.
    } catch (_) {
      // Keep the sheet usable even if saved-folder metadata cannot be queried.
    } finally {
      if (mounted) setState(() => _loadingFolders = false);
    }
  }

  Future<void> _runImport(bool folder, MusicImport action) async {
    if (_busy) return;
    setState(() {
      _activeAction = action;
      _activeFolderFlag = folder;
      _errorMessage = null;
      _resultMessage = null;
    });
    if (action == MusicImport.rescan) _revealStatus();
    int? added;
    try {
      added = await widget.addMusic(folder, action: action);
    } catch (error) {
      if (mounted) {
        final raw = switch (error) {
          MusicImportError(code: 'permission')
              when action == MusicImport.scan =>
            tr(
              context,
              '未获得音乐访问权限，仍可手动选择文件或文件夹',
              'Audio access was denied. You can still pick files or a folder.',
            ),
          MusicImportError(code: 'permission') => tr(
            context,
            '无法读取此位置，请重新选择文件夹',
            'This location is unavailable. Choose the folder again.',
          ),
          MusicImportError(code: 'busy') => tr(
            context,
            '请先完成当前选择',
            'Finish the current selection first.',
          ),
          MusicImportError() => tr(
            context,
            '无法导入，请检查文件格式、权限和剩余空间',
            'Could not import. Check file formats, permissions and storage space.',
          ),
          StateError() => error.message,
          _ => '',
        };
        setState(() {
          _errorMessage = raw.trim().isEmpty
              ? tr(
                  context,
                  '未能完成导入，请检查权限后重试',
                  'Import could not finish. Check permissions and try again.',
                )
              : raw.trim();
        });
      }
    } finally {
      if (mounted) {
        setState(() => _activeAction = null);
      }
    }
    if (!mounted) return;
    await _refreshFolders();
    if (!mounted) return;
    if (added == null) {
      if (_errorMessage != null) _revealStatus();
      return;
    }
    final summary = added > 0
        ? tr(
            context,
            '新增或更新了 $added 首歌曲',
            'Added or updated ${englishCount(added, 'track')}',
          )
        : tr(
            context,
            '没有找到新歌，已有的歌曲已跳过',
            'No new tracks. Existing songs were skipped.',
          );
    final failed = _folders.where((folder) => folder.unavailable).length;
    if (action == MusicImport.rescan && failed > 0) {
      final retry = tr(
        context,
        '$failed 个文件夹未能完整读取。请检查连接、空间和授权后重试。',
        'Could not finish scanning ${englishCount(failed, 'folder')}. Check connectivity, storage and permissions, then retry.',
      );
      final warning = added > 0 ? '$summary\n$retry' : retry;
      setState(() => _errorMessage = warning);
      _revealStatus();
      return;
    }
    if (added > 0 &&
        action != MusicImport.rescan &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(summary);
    } else {
      setState(() => _resultMessage = summary);
      _revealStatus();
    }
  }

  Future<void> _confirmForget(MusicFolder folder) async {
    if (_busy) return;
    final displayName = _folderTitle(folder);
    final confirmed = await showNeonConfirmSheet(
      context,
      icon: Icons.folder_off_outlined,
      title: tr(context, '不再记住「$displayName」？', 'Forget “$displayName”?'),
      message: tr(
        context,
        '仅停止重扫，已导入歌曲与原文件均会保留。',
        'Only stops rescanning. Imported songs and original files stay untouched.',
      ),
      confirmLabel: tr(context, '取消记住', 'Forget'),
      cancelLabel: tr(context, '保留', 'Keep'),
    );
    if (!confirmed || !mounted) return;
    try {
      await _performForget(folder);
      if (!mounted) return;
      await _refreshFolders();
      if (!mounted) return;
      showNeonToast(
        context,
        tr(context, '已取消记住「$displayName」', 'Forgot “$displayName”'),
        tone: NeonNoticeTone.success,
      );
    } catch (_) {
      if (!mounted) return;
      showNeonToast(
        context,
        tr(context, '暂时无法更新文件夹列表', 'Could not update saved folders'),
        tone: NeonNoticeTone.danger,
      );
    }
  }

  String _folderTitle(MusicFolder folder) {
    final trimmed = folder.name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final tail = folder.uri.split('/').last.trim();
    return tail.isNotEmpty ? tail : tr(context, '已授权文件夹', 'Authorized folder');
  }

  String _progressTitle(BuildContext context) => switch (_activeAction) {
    MusicImport.scan => tr(context, '正在扫描', 'Scanning'),
    MusicImport.rescan => tr(context, '重新扫描中', 'Rescanning'),
    MusicImport.pick when _activeFolderFlag => tr(
      context,
      '导入文件夹',
      'Importing folder',
    ),
    _ => tr(context, '导入中', 'Importing'),
  };

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    final pad = context.neonMetrics.pagePadding;

    return ListenableBuilder(
      listenable: widget.catalog,
      builder: (context, _) {
        final busy = _busy;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeonSheetHeader(
              title: tr(context, '导入音乐', 'Import music'),
              trailing: NeonIconPill(
                icon: Icons.close_rounded,
                size: 38,
                iconSize: 20,
                tooltip: tr(context, '关闭', 'Close'),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(pad, 12, pad, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    NeonAnimatedSize(
                      child: busy
                          ? NeonImportProgressCard(
                              catalog: widget.catalog,
                              title: _progressTitle(context),
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (_errorMessage != null || _resultMessage != null)
                      Semantics(
                        liveRegion: true,
                        child: _errorMessage != null
                            ? NeonBanner(
                                key: const ValueKey('import-error-banner'),
                                message: _errorMessage!,
                                tone: NeonNoticeTone.warning,
                              )
                            : NeonBanner(
                                key: const ValueKey('import-result-banner'),
                                message: _resultMessage!,
                              ),
                      ),
                    NeonGroupCard(
                      dividerIndent: 56,
                      children: [
                        NeonListRow(
                          key: const ValueKey('import-option-scan'),
                          icon: Icons.radar_rounded,
                          iconColor: t.success,
                          title: tr(context, '扫描本机音乐', 'Scan device'),
                          subtitle: tr(
                            context,
                            '需音频权限 · 直接读取',
                            'Audio permission · Direct read',
                          ),
                          showChevron: true,
                          enabled: !busy,
                          onTap: () => _runImport(false, MusicImport.scan),
                        ),
                        NeonListRow(
                          key: const ValueKey('import-option-folder'),
                          icon: Icons.create_new_folder_outlined,
                          title: tr(context, '选择文件夹', 'Pick folder'),
                          subtitle: tr(
                            context,
                            '只读所选目录，可重扫',
                            'Read selected folder · Rescan later',
                          ),
                          showChevron: true,
                          enabled: !busy,
                          onTap: () => _runImport(true, MusicImport.pick),
                        ),
                        NeonListRow(
                          key: const ValueKey('import-option-files'),
                          icon: Icons.audio_file_outlined,
                          title: tr(context, '选择音频文件', 'Pick files'),
                          subtitle: tr(
                            context,
                            '可多选，导入副本',
                            'Copy selected tracks',
                          ),
                          showChevron: true,
                          enabled: !busy,
                          onTap: () => _runImport(false, MusicImport.pick),
                        ),
                      ],
                    ),
                    if (_folders.isNotEmpty || _loadingFolders)
                      _RememberedFoldersSection(
                        folders: _folders,
                        loading: _loadingFolders,
                        busy: busy,
                        titleOf: _folderTitle,
                        onRescan: () => _runImport(false, MusicImport.rescan),
                        onForget: _confirmForget,
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        tr(
                          context,
                          '不会修改或删除手机中的原文件',
                          'Original files on your device are never modified',
                        ),
                        textAlign: TextAlign.center,
                        style: NeonTypography.bodySmall(t)
                            .copyWith(fontSize: 12, color: t.subtle),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RememberedFoldersSection extends StatelessWidget {
  const _RememberedFoldersSection({
    required this.folders,
    required this.loading,
    required this.busy,
    required this.titleOf,
    required this.onRescan,
    required this.onForget,
  });

  final List<MusicFolder> folders;
  final bool loading;
  final bool busy;
  final String Function(MusicFolder folder) titleOf;
  final VoidCallback onRescan;
  final ValueChanged<MusicFolder> onForget;

  @override
  Widget build(BuildContext context) {
    final t = context.neon;
    if (folders.isEmpty && loading) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 2, 8),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: Row(
                  spacing: 6,
                  children: [
                    Flexible(
                      child: Text(
                        tr(context, '已记住的文件夹', 'Saved folders'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NeonTypography.labelSmall(t)
                            .copyWith(fontSize: 12.5, color: t.muted),
                      ),
                    ),
                    Text(
                      '${folders.length}',
                      style: NeonTypography.tabularCaption(t),
                    ),
                  ],
                ),
              ),
              NeonPillButton(
                key: const ValueKey('import-option-rescan'),
                label: tr(context, '重新扫描', 'Rescan'),
                icon: Icons.refresh_rounded,
                tone: NeonButtonTone.tonal,
                compact: true,
                onPressed: busy ? null : onRescan,
              ),
            ],
          ),
        ),
        NeonGroupCard(
          dividerIndent: 56,
          children: [
            for (final folder in folders)
              NeonListRow(
                key: ValueKey('saved-folder-${folder.uri}'),
                icon: Icons.folder_outlined,
                title: titleOf(folder),
                subtitle: folder.unavailable
                    ? tr(context, '上次读取不完整，请重试', 'Incomplete scan. Try again.')
                    : null,
                trailing: NeonIconPill(
                  key: ValueKey('forget-folder-${folder.uri}'),
                  icon: Icons.link_off_rounded,
                  size: 38,
                  iconSize: 18,
                  color: t.muted,
                  tooltip: tr(context, '取消记住文件夹', 'Forget folder'),
                  onPressed: busy ? null : () => onForget(folder),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
