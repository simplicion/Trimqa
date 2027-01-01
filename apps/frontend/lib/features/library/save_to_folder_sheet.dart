import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/media/video_thumbnails.dart';
import '../../core/native_engine/media_engine_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import 'vault_provider.dart';

/// Centralized bottom sheet for saving any generated script, carousel, text post, or video
/// into a local Library folder (with search and inline folder creation).
class SaveToFolderSheet extends ConsumerStatefulWidget {
  const SaveToFolderSheet({
    super.key,
    required this.defaultTitle,
    required this.content,
    this.category = VaultNoteCategory.script,
    this.tags = const ['trend-lab'],
    this.pieceId,
    this.isVideo = false,
    this.localVideoPath,
    this.remoteVideoUrl,
    this.videoAuthToken,
    this.durationMs = 0,
  });

  final String defaultTitle;
  final String content;
  final VaultNoteCategory category;
  final List<String> tags;
  final String? pieceId;
  final bool isVideo;
  final String? localVideoPath;
  final String? remoteVideoUrl;
  final String? videoAuthToken;
  final int durationMs;

  static Future<VaultFolder?> show(
    BuildContext context, {
    required String defaultTitle,
    required String content,
    VaultNoteCategory category = VaultNoteCategory.script,
    List<String> tags = const ['trend-lab'],
    String? pieceId,
  }) {
    return showModalBottomSheet<VaultFolder>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SaveToFolderSheet(
          defaultTitle: defaultTitle,
          content: content,
          category: category,
          tags: tags,
          pieceId: pieceId,
        ),
      ),
    );
  }

  /// Opens the same Folder Picker + "+ New Folder" sheet to download or copy a finished video
  /// strictly locally into the user's phone Library (`syncToCloud: false`).
  static Future<VaultFolder?> showVideo(
    BuildContext context, {
    required String defaultTitle,
    String? localVideoPath,
    String? remoteVideoUrl,
    String? videoAuthToken,
    int durationMs = 0,
    List<String> tags = const ['studio-render', 'local-only'],
    String? pieceId,
  }) {
    return showModalBottomSheet<VaultFolder>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SaveToFolderSheet(
          defaultTitle: defaultTitle,
          content: '',
          tags: tags,
          pieceId: pieceId,
          isVideo: true,
          localVideoPath: localVideoPath,
          remoteVideoUrl: remoteVideoUrl,
          videoAuthToken: videoAuthToken,
          durationMs: durationMs,
        ),
      ),
    );
  }

  @override
  ConsumerState<SaveToFolderSheet> createState() => _SaveToFolderSheetState();
}

class _SaveToFolderSheetState extends ConsumerState<SaveToFolderSheet> {
  final _searchCtl = TextEditingController();
  late final _titleCtl = TextEditingController(text: widget.defaultTitle);
  final _newFolderCtl = TextEditingController();
  String _query = '';
  bool _creatingFolder = false;
  bool _saving = false;

  @override
  void dispose() {
    _searchCtl.dispose();
    _titleCtl.dispose();
    _newFolderCtl.dispose();
    super.dispose();
  }

  Future<void> _saveInto(VaultFolder? folder) async {
    if (_saving) return;
    setState(() => _saving = true);
    String? tempDownloadPath;
    try {
      final rawTitle = _titleCtl.text.trim().isEmpty ? widget.defaultTitle : _titleCtl.text.trim();
      final itemTitle = rawTitle.replaceAll(RegExp(r'\s+'), ' ');
      if (widget.isVideo) {
        String? srcPath = widget.localVideoPath;
        if (srcPath == null || srcPath.isEmpty || !await File(srcPath).exists()) {
          final remoteUrl = widget.remoteVideoUrl?.trim();
          if (remoteUrl == null || remoteUrl.isEmpty) {
            throw StateError('No local file or video URL available to save.');
          }
          final tmpDir = await getTemporaryDirectory();
          tempDownloadPath = '${tmpDir.path}/trimqa_lib_dl_${DateTime.now().microsecondsSinceEpoch}.mp4';
          final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), receiveTimeout: const Duration(minutes: 5)));
          final headers = <String, dynamic>{
            if (widget.videoAuthToken != null && widget.videoAuthToken!.isNotEmpty)
              'Authorization': 'Bearer ${widget.videoAuthToken}',
          };
          await dio.download(remoteUrl, tempDownloadPath, options: Options(headers: headers));
          srcPath = tempDownloadPath;
        }
        final itemId = const Uuid().v4().replaceAll('-', '').substring(0, 16);
        final safeStem = itemTitle.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
        final durable = await ref.read(vaultStorageServiceProvider).persistLocalMediaFile(
              sourcePath: srcPath,
              itemId: itemId,
              folderId: folder?.id,
              preferredFilename: safeStem.toLowerCase().endsWith('.mp4') ? safeStem : '$safeStem.mp4',
            );
        var resolvedDurMs = widget.durationMs;
        if (resolvedDurMs <= 0) {
          try {
            resolvedDurMs = (await MediaEngineService.getVideoInfo(durable.path)).durationMs;
          } catch (_) {}
        }
        await VideoThumbnails.frameFor(durable.path);
        await ref.read(vaultItemsProvider.notifier).addItem(
              folderId: folder?.id,
              name: itemTitle,
              type: VaultItemType.video,
              localPath: durable.path,
              mimeType: 'video/mp4',
              compressionStatus: 'none',
              fileSizeBytes: durable.sizeBytes,
              durationMs: resolvedDurMs,
              tags: {...widget.tags, 'local-only'}.toList(),
              pieceId: widget.pieceId,
              syncToCloud: false,
            );
      } else {
        await ref.read(vaultItemsProvider.notifier).addItem(
              folderId: folder?.id,
              name: itemTitle,
              type: VaultItemType.note,
              noteContent: widget.content,
              noteCategory: widget.category,
              tags: widget.tags,
              pieceId: widget.pieceId,
            );
      }
      if (!mounted) return;
      final router = GoRouter.maybeOf(context);
      final messenger = ScaffoldMessenger.maybeOf(context);
      final targetNotifier = ref.read(pendingLibraryTargetProvider.notifier);
      final msg = folder == null ? 'Saved "$itemTitle" to Library' : 'Saved "$itemTitle" in "${folder.name}"';
      Navigator.of(context).pop(folder);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          action: router == null
              ? null
              : SnackBarAction(
                  label: 'Open Library',
                  onPressed: () {
                    targetNotifier.state = folder != null
                        ? LibraryNavigationTarget(folderId: folder.id)
                        : null;
                    router.go('/library');
                  },
                ),
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (tempDownloadPath != null) {
        unawaited(File(tempDownloadPath).delete().catchError((_) => File(tempDownloadPath!)));
      }
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _createAndSave() async {
    final name = _newFolderCtl.text.trim();
    if (name.isEmpty) {
      showError(context, 'Enter a folder name (max 15 chars)');
      return;
    }
    setState(() => _saving = true);
    try {
      final folder = await ref.read(vaultFoldersProvider.notifier).createFolder(
            name: name,
            colorValue: 0xFF18181B,
          );
      setState(() => _saving = false);
      await _saveInto(folder);
    } catch (e) {
      if (mounted) showError(context, e);
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final foldersAsync = ref.watch(vaultFoldersProvider);
    final folders = (foldersAsync.valueOrNull ?? const <VaultFolder>[])
        .where((f) => _query.isEmpty || f.name.toLowerCase().contains(_query.toLowerCase()))
        .toList();

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: AppSheetGrabHandle()),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.create_new_folder_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Save to Folder', style: Theme.of(context).textTheme.titleLarge),
                  ),
                  TextButton.icon(
                    onPressed: _saving ? null : () => setState(() => _creatingFolder = !_creatingFolder),
                    icon: Icon(_creatingFolder ? Icons.close_rounded : Icons.add_rounded, size: 18),
                    label: Text(_creatingFolder ? 'Cancel' : 'New Folder'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _titleCtl,
                maxLength: 80,
                decoration: fieldDecoration('Item title', hint: 'Title inside folder'),
              ),
              if (_creatingFolder) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _newFolderCtl,
                        autofocus: true,
                        maxLength: 15,
                        inputFormatters: [LengthLimitingTextInputFormatter(15)],
                        decoration: fieldDecoration('New folder name', hint: 'Max 15 characters'),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: _saving ? null : _createAndSave,
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: const Text('Create Folder & Save'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                controller: _searchCtl,
                onChanged: (v) => setState(() => _query = v.trim()),
                decoration: fieldDecoration(
                  'Search folders',
                  prefix: const Icon(Icons.search_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: foldersAsync.isLoading && folders.isEmpty
                    ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          ListTile(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            leading: Container(
                              width: 36,
                              height: 36,
                              decoration: AppDecorations.iconBadge(AppTheme.textSecondary, radius: 9),
                              child: Icon(Icons.folder_open_rounded, color: AppTheme.textSecondary, size: 18),
                            ),
                            title: const Text('Library Root (No Folder)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: _saving ? null : () => _saveInto(null),
                          ),
                          const Divider(height: 8),
                          if (folders.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Text(
                                _query.isEmpty ? 'No folders yet. Tap "New Folder" above.' : 'No folders match "$_query".',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                              ),
                            )
                          else
                            for (final f in folders)
                              ListTile(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                leading: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: AppDecorations.iconBadge(AppTheme.primary, radius: 9),
                                  child: Icon(Icons.folder_rounded, color: AppTheme.primary, size: 18),
                                ),
                                title: Text(
                                  f.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                ),
                                trailing: _saving
                                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Icon(Icons.chevron_right_rounded),
                                onTap: _saving ? null : () => _saveInto(f),
                              ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
