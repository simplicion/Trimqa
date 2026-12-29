import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/native_engine/device_media_handoff_service.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/util/audit_timestamps.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/radial_arc_fab.dart';
import '../../data/models/vault_item.dart';
import '../dashboard/studio_dashboard_screen.dart';
import '../projects/project_provider.dart';
import '../studio/teleprompter_setup_sheet.dart';
import '../studio/video_thumbnails.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/edit_destination_sheet.dart';
import '../shared_content/content_viewer_sheet.dart';
import 'url_media_import_sheet.dart';
import 'vault_action_sheet.dart';
import 'vault_provider.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool _selectingFolders = false;
  final Set<String> _selectedFolderIds = <String>{};
  bool _selectingItems = false;
  final Set<String> _selectedItemIds = <String>{};
  Timer? _compressPollTimer;
  bool _fabOpen = false;

  @override
  void dispose() {
    _compressPollTimer?.cancel();
    super.dispose();
  }

  void _syncCompressionPolling(List<VaultItem> items, bool online) {
    final hasInFlight = online && items.any((i) => i.isUploading || i.isCompressing);
    if (hasInFlight && _compressPollTimer == null) {
      _compressPollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        if (!mounted) return;
        ref.read(vaultItemsProvider.notifier).refreshFromServer();
      });
    } else if (!hasInFlight && _compressPollTimer != null) {
      _compressPollTimer?.cancel();
      _compressPollTimer = null;
    }
  }

  void _shootWithFolderTeleprompter(BuildContext context, WidgetRef ref, VaultFolder folder) {
    final activeProjectId = ref.read(activeProjectProvider).valueOrNull?.id;
    final allItems = ref.read(vaultItemsProvider).valueOrNull ?? [];
    final folderItems = allItems.where((i) => i.folderId == folder.id).toList();
    final scriptNotes = folderItems.where((i) => i.type == VaultItemType.note).toList();
    final script = scriptNotes.isNotEmpty ? scriptNotes.first.noteContent : null;
    final hook = scriptNotes.isNotEmpty ? scriptNotes.first.name : null;
    final existingScriptId = scriptNotes.isNotEmpty ? scriptNotes.first.id : null;

    showTeleprompterSetupSheet(
      context,
      projectId: activeProjectId,
      initialFolder: folder,
      prefillHook: hook,
      prefillScript: script,
      existingScriptId: existingScriptId,
    );
  }

  void _openItemInStudio(BuildContext context, WidgetRef ref, VaultItem item) {
    if (item.isFailed) {
      showError(
        context,
        item.compressionError ?? 'This item failed processing and cannot be used.',
      );
      return;
    }
    final activeProjectId = ref.read(activeProjectProvider).valueOrNull?.id;

    if (item.type == VaultItemType.video ||
        item.type == VaultItemType.audio ||
        item.type == VaultItemType.image) {
      final canAttachAsLibraryItem = (item.r2Key != null &&
              item.r2Key!.isNotEmpty &&
              (item.preferredPlaybackUrl?.isNotEmpty ?? false)) ||
          item.isUploading ||
          item.isCompressing ||
          VaultItemsNotifier.activeUploadFor(item.id) != null;
      if (item.type == VaultItemType.video) {
        showEditDestinationSheet(
          context,
          ref,
          localVideoPath: canAttachAsLibraryItem ? null : item.localPath,
          initialLibraryItems: canAttachAsLibraryItem ? [item] : null,
          projectId: activeProjectId,
          pieceId: item.pieceId,
          initialDurationSec: item.durationMs > 0 ? (item.durationMs / 1000).ceil() : null,
          onOpenTimelineEditor: () => context.push(
            '/studio/session${activeProjectId != null ? '?projectId=$activeProjectId' : ''}',
            extra: {
              'sourcePath': item.localPath ?? item.preferredPlaybackUrl,
              'hook': item.name,
            },
          ),
        );
        return;
      }
      final localPath = item.localPath;
      if (!canAttachAsLibraryItem && (localPath == null || localPath.trim().isEmpty)) return;
      open2dAnimationFlow(
        context,
        ref,
        projectId: activeProjectId,
        calendarPieceId: item.pieceId,
        initialPrompt: 'Create an animated 2D video incorporating "${item.name}".',
        initialAttachmentPaths: canAttachAsLibraryItem ? null : [localPath!],
        initialLibraryItems: canAttachAsLibraryItem ? [item] : null,
        initialVoiceMode: item.type == VaultItemType.audio ? 'audio_file' : null,
      );
    }
  }

  void _shootWithTeleprompter(BuildContext context, WidgetRef ref, VaultItem item) {
    final activeProjectId = ref.read(activeProjectProvider).valueOrNull?.id;
    final allFolders = ref.read(vaultFoldersProvider).valueOrNull ?? [];
    final currentFolder = item.folderId != null
        ? allFolders.where((f) => f.id == item.folderId).firstOrNull
        : null;

    showTeleprompterSetupSheet(
      context,
      projectId: activeProjectId,
      initialFolder: currentFolder,
      prefillHook: item.name,
      prefillScript: item.noteContent,
      existingScriptId: item.id,
    );
  }

  Future<void> _showRenameItemDialog(BuildContext context, WidgetRef ref, VaultItem item) async {
    final result = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (_) => _RenameFileDialog(initialName: item.name),
    );
    if (result == null || result == item.name) return;
    await ref.read(vaultItemsProvider.notifier).renameItem(item.id, result);
    if (context.mounted) showSuccess(context, 'Renamed to "$result"');
  }

  Future<void> _showMoveDialog(BuildContext context, WidgetRef ref, VaultItem item) async {
    final folders = ref.read(vaultFoldersProvider).valueOrNull ?? [];
    final selectedFolderId = await AppBottomSheet.show<String?>(
      context: context,
      title: 'Move to Folder',
      subtitle: 'Select destination for "${item.name}"',
      icon: Icon(Icons.drive_file_move_rounded, color: AppTheme.primary, size: 22),
      actionsBuilder: (sheetCtx) => [
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: AppTheme.border),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () => Navigator.pop(sheetCtx, null),
          child: const Text('Cancel'),
        ),
      ],
      builder: (ctx) => Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            leading: Icon(Icons.home_outlined, color: AppTheme.textPrimary),
            title: const Text('Main Library (Root)'),
            subtitle: const Text('Move out of folder onto main Library screen', style: TextStyle(fontSize: 11.5)),
            selected: item.folderId == null,
            selectedTileColor: AppTheme.primary.withValues(alpha: 0.15),
            onTap: () => Navigator.pop(ctx, ''),
          ),
          const Divider(),
          ...folders.map(
            (f) => ListTile(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
              leading: Icon(Icons.folder_rounded, color: AppTheme.textPrimary),
              title: Text(f.name),
              selected: item.folderId == f.id,
              selectedTileColor: AppTheme.primary.withValues(alpha: 0.15),
              onTap: () => Navigator.pop(ctx, f.id),
            ),
          ),
        ],
        ),
      ),
    );

    if (selectedFolderId != null && context.mounted) {
      final newFolderId = selectedFolderId.isEmpty ? null : selectedFolderId;
      await ref.read(vaultItemsProvider.notifier).moveItem(item.id, newFolderId);
      if (context.mounted) showSuccess(context, 'Moved "${item.name}"');
    }
  }

  void _showNoteModal(BuildContext context, WidgetRef ref, VaultItem item) {
    showModalBottomSheet(
      context: context,
    useRootNavigator: true,
      backgroundColor: AppTheme.surfaceElevated,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        expand: false,
        builder: (ctx, scroll) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: ListView(
            controller: scroll,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: item.noteCategory.color.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      item.noteCategory.label.toUpperCase(),
                      style: TextStyle(
                        color: item.noteCategory.color,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Edit Note',
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    onPressed: () {
                      Navigator.pop(ctx);
                      showCreateNoteDialog(context, ref, existing: item);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                item.name,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border.withValues(alpha: 0.5)),
                ),
                child: SelectableText(
                  item.noteContent ?? '(Empty note)',
                  style: const TextStyle(fontSize: 14, height: 1.5, color: Colors.white),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy Text'),
                      onPressed: () async {
                        if (item.noteContent != null && item.noteContent!.isNotEmpty) {
                          await Clipboard.setData(ClipboardData(text: item.noteContent!));
                          if (context.mounted) {
                            showSuccess(context, 'Copied note content to clipboard');
                          }
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                      icon: const Icon(Icons.videocam_rounded, size: 18),
                      label: const Text('Teleprompter'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _shootWithTeleprompter(context, ref, item);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showFolderActionsSheet(BuildContext context, WidgetRef ref, VaultFolder folder) async {
    await AppBottomSheet.show<void>(
      context: context,
      title: folder.name,
      icon: Icon(Icons.folder_rounded, color: AppTheme.textPrimary, size: 22),
      builder: (ctx) => Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
            leading: Icon(Icons.note_add_rounded, color: AppTheme.accent),
            title: const Text('Add Note or Script'),
            onTap: () {
              Navigator.pop(ctx);
              showCreateNoteDialog(context, ref, folderId: folder.id);
            },
          ),
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
            leading: Icon(Icons.upload_file_rounded, color: AppTheme.success),
            title: const Text('Import Files'),
            onTap: () {
              Navigator.pop(ctx);
              importAllFilesToLibrary(context, ref, folderId: folder.id);
            },
          ),
          if (!folder.isProtected) ...[
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(Icons.edit_rounded, color: AppTheme.textPrimary),
              title: const Text('Rename Folder'),
              onTap: () {
                Navigator.pop(ctx);
                showCreateFolderDialog(context, ref, existing: folder);
              },
            ),
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
              title: Text('Delete Folder', style: TextStyle(color: AppTheme.error)),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await confirm(
                  context,
                  title: 'Delete folder "${folder.name}"?',
                  message: 'This removes the folder and any files inside it.',
                  action: 'Delete',
                  destructive: true,
                );
                if (ok && context.mounted) {
                  try {
                    await ref.read(vaultFoldersProvider.notifier).deleteFolder(folder.id);
                    if (context.mounted) showSuccess(context, 'Folder deleted');
                  } catch (e) {
                    if (context.mounted) showError(context, errorText(e));
                  }
                }
              },
            ),
          ] else
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(Icons.lock_outline_rounded, color: AppTheme.textMuted),
              title: const Text('Protected Required Assets'),
              subtitle: const Text('Reference images in use by custom templates cannot be deleted directly.'),
            ),
        ],
      ),
      ),
    );
  }

  Future<void> _showFileActionsSheet(BuildContext context, WidgetRef ref, VaultItem item) async {
    final isNote = item.type == VaultItemType.note;
    final isVideo = item.type == VaultItemType.video;
    final isAudio = item.type == VaultItemType.audio;
    final isImage = item.type == VaultItemType.image;
    final isReady = item.isProcessedReady;
    final canPreview = item.canPreviewImmediately;
    final canEditNow = !item.isFailed;
    final canShareNow = item.canShareImmediately || VaultItemsNotifier.activeUploadFor(item.id) != null;

    await AppBottomSheet.show<void>(
      context: context,
      title: item.name,
      icon: Icon(
        isNote
            ? Icons.edit_note_rounded
            : isVideo
                ? Icons.videocam_rounded
                : isAudio
                    ? Icons.audiotrack_rounded
                    : Icons.insert_drive_file_rounded,
        color: AppTheme.textPrimary,
        size: 22,
      ),
      builder: (ctx) => Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          if (!isNote) ...[
            _LibraryProcessedSizeSummaryCard(item: item),
            const SizedBox(height: 8),
          ],
          if (isNote && (item.noteContent?.isNotEmpty ?? false))
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(Icons.copy_rounded, color: AppTheme.textPrimary),
              title: const Text('Copy Script / Note'),
              onTap: () async {
                Navigator.pop(ctx);
                await Clipboard.setData(ClipboardData(text: item.noteContent!));
                if (context.mounted) showSuccess(context, 'Copied to clipboard');
              },
            ),
          if (isNote)
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(Icons.visibility_rounded, color: AppTheme.primary),
              title: const Text('View / Edit Note'),
              onTap: () {
                Navigator.pop(ctx);
                _showNoteModal(context, ref, item);
              },
            ),
          if (isVideo || isAudio || isImage)
            ListTile(
              key: const Key('library.sheet.preview'),
              enabled: canPreview,
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(
                isImage ? Icons.image_outlined : Icons.play_circle_fill_rounded,
                color: canPreview ? AppTheme.primary : AppTheme.textMuted,
              ),
              title: Text(isImage ? 'Preview Image' : 'Play / Preview'),
              subtitle: item.isFailed
                  ? Text('Processing failed', style: TextStyle(fontSize: 11, color: AppTheme.error))
                  : !canPreview
                      ? Text('Preparing preview…', style: TextStyle(fontSize: 11, color: AppTheme.warning))
                      : Text(
                          !isReady
                              ? 'Instant preview · Optimizing in background'
                              : (isVideo ? 'Adaptive ${item.formatBadgeLabel} stream' : item.formatBadgeLabel),
                          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
              onTap: !canPreview
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      _showMediaPreviewModal(context, item);
                    },
            ),
          if (isVideo || isAudio || isImage)
            ListTile(
              key: const Key('library.sheet.editInStudio'),
              enabled: canEditNow,
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(
                Icons.movie_creation_rounded,
                color: canEditNow ? AppTheme.success : AppTheme.textMuted,
              ),
              title: const Text('Edit in Studio'),
              subtitle: item.isFailed
                  ? Text('Unavailable (processing failed)', style: TextStyle(fontSize: 11, color: AppTheme.error))
                  : item.isUploading
                      ? Text(
                          'Start immediately · Uploads & optimizes in background',
                          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        )
                      : item.isCompressing
                          ? Text(
                              'Start immediately · Optimizes automatically before render',
                              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                            )
                          : null,
              onTap: !canEditNow
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      _openItemInStudio(context, ref, item);
                    },
            ),
          if (isNote)
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(Icons.videocam_rounded, color: AppTheme.primary),
              title: const Text('Shoot with Teleprompter'),
              onTap: () {
                Navigator.pop(ctx);
                _shootWithTeleprompter(context, ref, item);
              },
            ),
          if (!isNote)
            ListTile(
              key: const Key('library.sheet.share'),
              enabled: canShareNow,
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(
                Icons.ios_share_rounded,
                color: canShareNow ? AppTheme.textPrimary : AppTheme.textMuted,
              ),
              title: const Text('Share'),
              subtitle: item.isFailed
                  ? Text('Unavailable (processing failed)', style: TextStyle(fontSize: 11, color: AppTheme.error))
                  : !isReady && canShareNow
                      ? Text(
                          'Share now · Cloud link syncs when optimization finishes',
                          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        )
                      : null,
              onTap: !canShareNow
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      await _shareProcessedItem(context, item);
                    },
            ),
          ListTile(
            key: const Key('library.sheet.rename'),
            shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
            leading: Icon(Icons.drive_file_rename_outline_rounded, color: AppTheme.textPrimary),
            title: const Text('Rename'),
            onTap: () {
              Navigator.pop(ctx);
              _showRenameItemDialog(context, ref, item);
            },
          ),
          if (!item.isProtected)
            ListTile(
              key: const Key('library.sheet.move'),
              shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
              leading: Icon(Icons.drive_file_move_rounded, color: AppTheme.textPrimary),
              title: const Text('Move to Another Folder'),
              onTap: () {
                Navigator.pop(ctx);
                _showMoveDialog(context, ref, item);
              },
            ),
          ListTile(
            key: const Key('library.sheet.delete'),
            shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
            leading: Icon(
              item.isProtected ? Icons.lock_outline_rounded : Icons.delete_outline_rounded,
              color: item.isProtected ? AppTheme.textMuted : AppTheme.error,
            ),
            title: Text(
              item.isProtected ? 'Protected Reference Asset' : 'Delete',
              style: TextStyle(color: item.isProtected ? AppTheme.textMuted : AppTheme.error),
            ),
            subtitle: item.isProtected
                ? Text(
                    'Used in ${item.protectedReason ?? "a custom template or editing style"}. Delete that template first to remove this file.',
                    style: const TextStyle(fontSize: 11.5),
                  )
                : null,
            onTap: () async {
              if (item.isProtected) {
                Navigator.pop(ctx);
                showError(
                  context,
                  'Locked: used by ${item.protectedReason ?? "a custom template or style"}. Delete that template first.',
                );
                return;
              }
              Navigator.pop(ctx);
              final ok = await confirm(
                context,
                title: 'Delete "${item.name}"?',
                message: 'This removes the item and all processed cloud chunks from your Library.',
                action: 'Delete',
                destructive: true,
              );
              if (ok && context.mounted) {
                try {
                  await ref.read(vaultItemsProvider.notifier).deleteItem(item.id);
                  if (context.mounted) showSuccess(context, 'Deleted');
                } catch (e) {
                  if (context.mounted) showError(context, errorText(e));
                }
              }
            },
          ),
        ],
      ),
      ),
    );
  }

  Future<void> _shareProcessedItem(BuildContext context, VaultItem item) async {
    try {
      final local = item.localPath;
      if (!kIsWeb && local != null && local.isNotEmpty && File(local).existsSync()) {
        if (item.type == VaultItemType.video) {
          await DeviceMediaHandoffService.openVideoInExternalApp(
            local,
            preferInstagramEdits: false,
            title: item.name,
          );
          return;
        }
        await SharePlus.instance.share(
          ShareParams(files: [XFile(local)], text: item.name),
        );
        return;
      }
      var url = item.preferredPlaybackUrl ?? '';
      if (url.isEmpty) {
        final activeFuture = VaultItemsNotifier.activeUploadFor(item.id);
        if (activeFuture != null) {
          if (context.mounted) showInfo(context, 'Finishing upload to prepare share link…');
          final settled = await activeFuture;
          url = settled.preferredPlaybackUrl ?? settled.r2Url ?? '';
        }
      }
      if (url.isNotEmpty) {
        await SharePlus.instance.share(
          ShareParams(text: '${item.name}\n$url', subject: item.name),
        );
        return;
      }
      if (context.mounted) showError(context, 'Media file is not available to share yet.');
    } catch (e) {
      if (context.mounted) showError(context, '$e');
    }
  }

  bool _isCarouselFolder(VaultFolder folder, List<VaultItem> allItems) {
    final isCar = folder.kind == 'carousel' || folder.name.startsWith('Carousel - ');
    if (!isCar) return false;
    return allItems.any((it) => it.folderId == folder.id && it.type == VaultItemType.image);
  }

  void _showMediaPreviewModal(BuildContext context, VaultItem item) {
    final pid = ref.read(activeProjectIdProvider) ?? '';
    final allFolders = ref.read(vaultFoldersProvider).valueOrNull ?? const <VaultFolder>[];
    final allItems = ref.read(vaultItemsProvider).valueOrNull ?? const <VaultItem>[];
    final folder = item.folderId == null
        ? null
        : allFolders.where((f) => f.id == item.folderId).firstOrNull;
    if (folder != null && _isCarouselFolder(folder, allItems) && item.type == VaultItemType.image) {
      final folderItems = allItems.where((it) => it.folderId == folder.id).toList();
      final slides = folderItems.where((it) => it.type == VaultItemType.image).toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      final idx = slides.indexWhere((it) => it.id == item.id);
      showContentViewerSheet(
        context,
        target: ContentViewerTarget.libraryCarouselFolder(
          projectId: pid,
          folder: folder,
          items: folderItems,
          initialIndex: idx < 0 ? 0 : idx,
          onViewRawFiles: () => _openFolderFullScreen(context, ref, folder),
        ),
      );
      return;
    }

    showContentViewerSheet(
      context,
      target: ContentViewerTarget.vaultItem(
        projectId: pid,
        item: item,
        onEditInStudio: (item.type == VaultItemType.video || item.type == VaultItemType.audio || item.type == VaultItemType.image) && !item.isFailed
            ? () => _openItemInStudio(context, ref, item)
            : null,
        onShare: item.canShareImmediately ? () => _shareProcessedItem(context, item) : null,
        onRename: () => _showRenameItemDialog(context, ref, item),
      ),
    );
  }

  void _openFolderFullScreen(
    BuildContext context,
    WidgetRef ref,
    VaultFolder folder, {
    String? highlightItemId,
  }) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullScreenFolderView(
          folderId: folder.id,
          highlightItemId: highlightItemId,
          onOpenItem: (item) {
            if (item.type == VaultItemType.note) {
              _showNoteModal(context, ref, item);
            } else {
              _showFileActionsSheet(context, ref, item);
            }
          },
          onHoldItem: (item) => _showFileActionsSheet(context, ref, item),
          onShootFolder: (f) => _shootWithFolderTeleprompter(context, ref, f),
        ),
      ),
    );
  }

  bool _handlingTarget = false;

  void _consumePendingTargetIfReady(List<VaultFolder> folders, List<VaultItem> allItems) {
    if (_handlingTarget || !mounted) return;
    final target = ref.read(pendingLibraryTargetProvider);
    if (target == null) return;
    _handlingTarget = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handlingTarget = false;
      if (!mounted) return;
      final current = ref.read(pendingLibraryTargetProvider);
      if (current == null) return;
      ref.read(pendingLibraryTargetProvider.notifier).state = null;

      final matchedItem = current.itemId == null
          ? null
          : allItems.where((it) => it.id == current.itemId).firstOrNull;
      final targetFolderId = current.folderId ?? matchedItem?.folderId;
      if (targetFolderId != null) {
        final folder = folders.where((f) => f.id == targetFolderId).firstOrNull;
        if (folder != null) {
          _openFolderFullScreen(context, ref, folder, highlightItemId: matchedItem?.id);
          return;
        }
      }
      if (matchedItem != null) {
        if (matchedItem.type == VaultItemType.note) {
          _showNoteModal(context, ref, matchedItem);
        } else {
          _showFileActionsSheet(context, ref, matchedItem);
        }
      }
    });
  }

  Future<void> _deleteSelectedFolders(List<VaultFolder> folders) async {
    final ids = _selectedFolderIds.intersection({for (final f in folders) if (!f.isProtected) f.id});
    if (ids.isEmpty) {
      showError(context, 'Protected system folders cannot be deleted.');
      return;
    }
    final ok = await confirm(
      context,
      title: 'Delete ${ids.length} folder${ids.length == 1 ? '' : 's'}?',
      message: 'Selected folders and the files inside them will be deleted.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(vaultFoldersProvider.notifier).deleteFolders(ids);
      if (!mounted) return;
      setState(() {
        _selectedFolderIds.clear();
        _selectingFolders = false;
      });
      showSuccess(context, 'Deleted ${ids.length} folder${ids.length == 1 ? '' : 's'}');
    } catch (e) {
      if (mounted) showError(context, errorText(e));
    }
  }

  Future<void> _deleteSelectedItems(List<VaultItem> items) async {
    final ids = _selectedItemIds.intersection({for (final i in items) if (!i.isProtected) i.id});
    if (ids.isEmpty) {
      showError(context, 'Referenced assets in Required Assets are locked until their template or style is deleted.');
      return;
    }
    final ok = await confirm(
      context,
      title: 'Delete ${ids.length} item${ids.length == 1 ? '' : 's'}?',
      message: 'Selected files and scripts will be permanently removed from your Library.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(vaultItemsProvider.notifier).deleteItems(ids);
      if (!mounted) return;
      setState(() {
        _selectedItemIds.clear();
        _selectingItems = false;
      });
      showSuccess(context, 'Deleted ${ids.length} item${ids.length == 1 ? '' : 's'}');
    } catch (e) {
      if (mounted) showError(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeFolderId = ref.watch(activeFolderIdProvider);
    final foldersAsync = ref.watch(vaultFoldersProvider);
    final itemsAsync = ref.watch(vaultItemsProvider);
    final folders = ref.watch(currentViewFoldersProvider);
    final items = ref.watch(filteredVaultItemsProvider);
    final allFolders = foldersAsync.valueOrNull ?? [];
    final allItems = itemsAsync.valueOrNull ?? [];
    final search = ref.watch(vaultSearchQueryProvider);
    final activeFilter = ref.watch(vaultTypeFilterProvider);
    final online = ref.watch(outboxProvider.select((o) => o.online));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncCompressionPolling(allItems, online);
    });

    final pendingTarget = ref.watch(pendingLibraryTargetProvider);
    if (pendingTarget != null && !foldersAsync.isLoading && !itemsAsync.isLoading) {
      _consumePendingTargetIfReady(allFolders, allItems);
    }

    return Scaffold(
      appBar: workspaceAppBar(context, ref),
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 72),
        child: _LibraryRadialFab(
          mainButtonKey: const Key('library.fabPlus'),
          heroTag: 'library.vault.fab',
          open: _fabOpen,
          onToggle: () => setState(() => _fabOpen = !_fabOpen),
          targetFolderId: null,
        ),
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(vaultFoldersProvider);
              ref.invalidate(vaultItemsProvider);
            },
            child: CustomScrollView(
          slivers: [
            // ── Search & Filter Header ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      onChanged: (v) => ref.read(vaultSearchQueryProvider.notifier).state = v,
                      style: TextStyle(fontSize: 13.5, color: AppTheme.textPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Search clips, folders, scripts...',
                        hintStyle: TextStyle(fontSize: 13.5, color: AppTheme.textMuted),
                        prefixIcon: Icon(Icons.search_rounded, size: 19, color: AppTheme.textMuted),
                        suffixIcon: search.isNotEmpty
                            ? IconButton(
                                icon: Icon(Icons.close_rounded, size: 18, color: AppTheme.textMuted),
                                onPressed: () => ref.read(vaultSearchQueryProvider.notifier).state = '',
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        filled: true,
                        fillColor: AppTheme.surface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppTheme.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppTheme.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: AppTheme.primary),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const _LibraryStorageQuotaBar(),
                    const _LibraryBackgroundActivityBanner(),
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _FilterChip(
                            label: 'All',
                            icon: Icons.grid_view_rounded,
                            selected: activeFilter == 'all',
                            onTap: () => ref.read(vaultTypeFilterProvider.notifier).state = 'all',
                          ),
                          _FilterChip(
                            label: 'Folders',
                            icon: Icons.folder_outlined,
                            selected: activeFilter == 'folder',
                            onTap: () => ref.read(vaultTypeFilterProvider.notifier).state = 'folder',
                          ),
                          _FilterChip(
                            label: 'Videos',
                            icon: Icons.videocam_outlined,
                            selected: activeFilter == 'video',
                            onTap: () => ref.read(vaultTypeFilterProvider.notifier).state = 'video',
                          ),
                          _FilterChip(
                            label: 'Audio',
                            icon: Icons.audiotrack_outlined,
                            selected: activeFilter == 'audio',
                            onTap: () => ref.read(vaultTypeFilterProvider.notifier).state = 'audio',
                          ),
                          _FilterChip(
                            label: 'Scripts',
                            icon: Icons.description_outlined,
                            selected: activeFilter == 'note',
                            onTap: () => ref.read(vaultTypeFilterProvider.notifier).state = 'note',
                          ),
                          _FilterChip(
                            label: 'Photos',
                            icon: Icons.image_outlined,
                            selected: activeFilter == 'image',
                            onTap: () => ref.read(vaultTypeFilterProvider.notifier).state = 'image',
                          ),
                          _FilterChip(
                            label: 'Docs',
                            icon: Icons.article_outlined,
                            selected: activeFilter == 'document',
                            onTap: () => ref.read(vaultTypeFilterProvider.notifier).state = 'document',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Folders List (with 5-type content breakdown) ──
            if (folders.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppSectionTitleBar(
                        title: 'Folders',
                        infoTopicId: 'library_workspace',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _CountBadge(count: folders.length),
                            const SizedBox(width: 8),
                            _SectionActionPill(
                              key: const Key('library.folders.selectBtn'),
                              label: _selectingFolders ? 'Done' : 'Select',
                              active: _selectingFolders,
                              onTap: () => setState(() {
                                _selectingFolders = !_selectingFolders;
                                if (!_selectingFolders) _selectedFolderIds.clear();
                              }),
                            ),
                          ],
                        ),
                      ),
                      if (_selectingFolders)
                        _BulkSelectionBar(
                          selectAllKey: const Key('library.folders.selectAllBtn'),
                          deleteKey: const Key('library.folders.deleteSelectedBtn'),
                          selectedCount: _selectedFolderIds.intersection({for (final f in folders) f.id}).length,
                          totalCount: folders.length,
                          onToggleSelectAll: () {
                            final visibleIds = {for (final f in folders) f.id};
                            final allSelected = visibleIds.every(_selectedFolderIds.contains);
                            setState(() {
                              if (allSelected) {
                                _selectedFolderIds.removeAll(visibleIds);
                              } else {
                                _selectedFolderIds.addAll(visibleIds);
                              }
                            });
                          },
                          onDelete: () => _deleteSelectedFolders(folders),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) {
                      final folder = folders[i];
                      final counts = _FolderContentCounts.fromItems(
                        allItems.where((it) => it.folderId == folder.id),
                      );
                      final isSelected = _selectedFolderIds.contains(folder.id);

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _FolderCard(
                          folder: folder,
                          counts: counts,
                          selecting: _selectingFolders,
                          selected: isSelected,
                          onTap: () {
                            if (_selectingFolders) {
                              setState(() {
                                if (isSelected) {
                                  _selectedFolderIds.remove(folder.id);
                                } else {
                                  _selectedFolderIds.add(folder.id);
                                }
                              });
                            } else if (_isCarouselFolder(folder, allItems)) {
                              final folderItems = allItems.where((it) => it.folderId == folder.id).toList();
                              showContentViewerSheet(
                                context,
                                target: ContentViewerTarget.libraryCarouselFolder(
                                  projectId: ref.read(activeProjectIdProvider) ?? '',
                                  folder: folder,
                                  items: folderItems,
                                  onViewRawFiles: () => _openFolderFullScreen(context, ref, folder),
                                ),
                              );
                            } else {
                              _openFolderFullScreen(context, ref, folder);
                            }
                          },
                          onLongPress: () => _showFolderActionsSheet(context, ref, folder),
                        ),
                      );
                    },
                    childCount: folders.length,
                  ),
                ),
              ),
            ],

            // ── Loose Root Files Section (strictly unfiled items; folder files stay inside folders) ──
            if (items.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppSectionTitleBar(
                        title: 'Files & Scripts',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _CountBadge(count: items.length),
                            if (items.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              _SectionActionPill(
                                key: const Key('library.items.selectBtn'),
                                label: _selectingItems ? 'Done' : 'Select',
                                active: _selectingItems,
                                onTap: () => setState(() {
                                  _selectingItems = !_selectingItems;
                                  if (!_selectingItems) _selectedItemIds.clear();
                                }),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (_selectingItems && items.isNotEmpty)
                        _BulkSelectionBar(
                          selectAllKey: const Key('library.items.selectAllBtn'),
                          deleteKey: const Key('library.items.deleteSelectedBtn'),
                          selectedCount: _selectedItemIds.intersection({for (final it in items) it.id}).length,
                          totalCount: items.length,
                          onToggleSelectAll: () {
                            final visibleIds = {for (final it in items) it.id};
                            final allSelected = visibleIds.every(_selectedItemIds.contains);
                            setState(() {
                              if (allSelected) {
                                _selectedItemIds.removeAll(visibleIds);
                              } else {
                                _selectedItemIds.addAll(visibleIds);
                              }
                            });
                          },
                          onDelete: () => _deleteSelectedItems(items),
                        ),
                    ],
                  ),
                ),
              ),

            if (items.isEmpty && folders.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyView(
                  icon: Icons.video_collection_rounded,
                  title: search.isNotEmpty ? 'No matching items' : 'Library is empty',
                  message: search.isNotEmpty
                      ? 'Try different keywords.'
                      : 'Add clips, scripts, or folders to begin.',
                  actionLabel: 'Add',
                  onAction: () => showVaultActionSheet(context, ref),
                ),
              )
            else if (items.isEmpty && activeFolderId != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      'No files here yet.',
                      style: AppTextStyles.caption(AppTheme.textSecondary),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, 4, AppSpacing.md, 96),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) {
                      final item = items[i];
                      final isSelected = _selectedItemIds.contains(item.id);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _VaultItemTile(
                          item: item,
                          selecting: _selectingItems,
                          selected: isSelected,
                          onTap: () {
                            if (_selectingItems) {
                              setState(() {
                                if (isSelected) {
                                  _selectedItemIds.remove(item.id);
                                } else {
                                  _selectedItemIds.add(item.id);
                                }
                              });
                            } else if (item.type == VaultItemType.note) {
                              _showNoteModal(context, ref, item);
                            } else {
                              _showFileActionsSheet(context, ref, item);
                            }
                          },
                          onLongPress: () => _showFileActionsSheet(context, ref, item),
                        ),
                      );
                    },
                    childCount: items.length,
                  ),
                ),
              ),
          ],
        ),
      ),
          if (_fabOpen)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _fabOpen = false),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  color: Colors.black.withValues(alpha: 0.36),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BulkSelectionBar extends StatelessWidget {
  const _BulkSelectionBar({
    required this.selectedCount,
    required this.totalCount,
    required this.onToggleSelectAll,
    required this.onDelete,
    this.selectAllKey,
    this.deleteKey,
  });

  final int selectedCount;
  final int totalCount;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onDelete;
  final Key? selectAllKey;
  final Key? deleteKey;

  @override
  Widget build(BuildContext context) {
    final allSelected = totalCount > 0 && selectedCount == totalCount;
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$selectedCount selected',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
            ),
          ),
          TextButton(
            key: selectAllKey,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
            ),
            onPressed: onToggleSelectAll,
            child: Text(allSelected ? 'Clear' : 'Select all'),
          ),
          TextButton.icon(
            key: deleteKey,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
              foregroundColor: AppTheme.error,
            ),
            onPressed: selectedCount == 0 ? null : onDelete,
            icon: const Icon(Icons.delete_outline_rounded, size: 16),
            label: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}

/// Full-screen folder browser hiding shell chrome & bottom navigation.
class _FullScreenFolderView extends ConsumerStatefulWidget {
  const _FullScreenFolderView({
    required this.folderId,
    required this.onOpenItem,
    required this.onHoldItem,
    required this.onShootFolder,
    this.highlightItemId,
  });

  final String folderId;
  final void Function(VaultItem item) onOpenItem;
  final void Function(VaultItem item) onHoldItem;
  final void Function(VaultFolder folder) onShootFolder;
  final String? highlightItemId;

  @override
  ConsumerState<_FullScreenFolderView> createState() => _FullScreenFolderViewState();
}

class _FullScreenFolderViewState extends ConsumerState<_FullScreenFolderView> {
  bool _selecting = false;
  final Set<String> _selectedIds = <String>{};
  bool _fabOpen = false;

  Future<void> _deleteSelected(List<VaultItem> items) async {
    final ids = _selectedIds.intersection({for (final it in items) it.id});
    if (ids.isEmpty) return;
    final ok = await confirm(
      context,
      title: 'Delete ${ids.length} item${ids.length == 1 ? '' : 's'}?',
      message: 'Selected files will be permanently removed from this folder.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ref.read(vaultItemsProvider.notifier).deleteItems(ids);
    if (!mounted) return;
    setState(() {
      _selectedIds.clear();
      _selecting = false;
    });
    showSuccess(context, 'Deleted ${ids.length} item${ids.length == 1 ? '' : 's'}');
  }

  @override
  Widget build(BuildContext context) {
    final allFolders = ref.watch(vaultFoldersProvider).valueOrNull ?? [];
    final folder = allFolders.where((f) => f.id == widget.folderId).firstOrNull;
    final allItems = ref.watch(vaultItemsProvider).valueOrNull ?? [];
    final items = allItems.where((i) => i.folderId == widget.folderId).toList();
    final selectedVisibleCount = _selectedIds.intersection({for (final it in items) it.id}).length;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        leading: BackButton(
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              folder?.name ?? 'Folder',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (folder != null)
              AuditMicroLine(
                showIcon: false,
                fontSize: 10,
                text: buildAuditSummary(
                  createdAt: folder.createdAt,
                  updatedAt: folder.updatedAt,
                  createdVerb: 'Created',
                  updatedVerb: 'Edited',
                ),
              ),
          ],
        ),
        actions: [
          if (items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: _SectionActionPill(
                  key: const Key('library.folder.selectBtn'),
                  label: _selecting ? 'Done' : 'Select',
                  active: _selecting,
                  onTap: () => setState(() {
                    _selecting = !_selecting;
                    if (!_selecting) _selectedIds.clear();
                  }),
                ),
              ),
            ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: _LibraryBackgroundActivityBanner(),
              ),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: EmptyView(
                      icon: Icons.folder_open_rounded,
                      title: 'Folder is empty',
                      message: 'Import files, paste a link, or add a note/script.',
                      actionLabel: folder != null ? 'Shoot with Teleprompter' : null,
                      onAction: folder != null ? () => widget.onShootFolder(folder) : null,
                    ),
                  )
                : Column(
                    children: [
                      if (_selecting)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(AppSpacing.md, 4, AppSpacing.md, 4),
                          child: _BulkSelectionBar(
                            selectAllKey: const Key('library.folder.selectAllBtn'),
                            deleteKey: const Key('library.folder.deleteSelectedBtn'),
                            selectedCount: selectedVisibleCount,
                            totalCount: items.length,
                            onToggleSelectAll: () {
                              final visibleIds = {for (final it in items) it.id};
                              final allSelected = visibleIds.every(_selectedIds.contains);
                              setState(() {
                                if (allSelected) {
                                  _selectedIds.removeAll(visibleIds);
                                } else {
                                  _selectedIds.addAll(visibleIds);
                                }
                              });
                            },
                            onDelete: () => _deleteSelected(items),
                          ),
                        ),
                      Expanded(
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xxl),
                          itemCount: items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final item = items[i];
                            final isSelected = _selectedIds.contains(item.id);
                            return _VaultItemTile(
                              item: item,
                              selecting: _selecting,
                              selected: isSelected || item.id == widget.highlightItemId,
                              onTap: () {
                                if (_selecting) {
                                  setState(() {
                                    if (isSelected) {
                                      _selectedIds.remove(item.id);
                                    } else {
                                      _selectedIds.add(item.id);
                                    }
                                  });
                                } else {
                                  widget.onOpenItem(item);
                                }
                              },
                              onLongPress: () => widget.onHoldItem(item),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
          if (_fabOpen)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _fabOpen = false),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  color: Colors.black.withValues(alpha: 0.36),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: _LibraryRadialFab(
        mainButtonKey: const Key('library.folder.fabPlus'),
        heroTag: 'library.folder.fab',
        open: _fabOpen,
        onToggle: () => setState(() => _fabOpen = !_fabOpen),
        targetFolderId: widget.folderId,
      ),
    );
  }
}

class _LibraryRadialFab extends ConsumerWidget {
  const _LibraryRadialFab({
    required this.mainButtonKey,
    required this.heroTag,
    required this.open,
    required this.onToggle,
    this.targetFolderId,
  });

  final Key mainButtonKey;
  final String heroTag;
  final bool open;
  final VoidCallback onToggle;
  final String? targetFolderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RadialArcFab(
      mainButtonKey: mainButtonKey,
      heroTag: heroTag,
      open: open,
      onToggle: onToggle,
      closedTooltip: 'Add to Library',
      openTooltip: 'Close add menu',
      showLabels: false,
      items: [
        RadialArcFabItem(
          key: const Key('library.action.newFolder'),
          icon: Icons.create_new_folder_rounded,
          color: const Color(0xFF475569),
          tooltip: 'New Folder',
          onTap: () {
            if (open) onToggle();
            showCreateFolderDialog(context, ref, parentId: targetFolderId);
          },
        ),
        RadialArcFabItem(
          key: const Key('library.action.importFiles'),
          icon: Icons.upload_file_rounded,
          color: AppTheme.success,
          tooltip: 'Import Files',
          onTap: () {
            if (open) onToggle();
            importAllFilesToLibrary(context, ref, folderId: targetFolderId);
          },
        ),
        RadialArcFabItem(
          key: const Key('library.action.importUrl'),
          icon: Icons.link_rounded,
          color: AppTheme.accent,
          tooltip: 'Import from URL',
          onTap: () {
            if (open) onToggle();
            showUrlMediaImportSheet(context, ref, targetFolderId: targetFolderId);
          },
        ),
        RadialArcFabItem(
          key: const Key('library.action.newNoteOrScript'),
          icon: Icons.edit_note_rounded,
          color: AppTheme.warning,
          tooltip: 'New Note or Script',
          onTap: () {
            if (open) onToggle();
            showCreateNoteDialog(context, ref, folderId: targetFolderId);
          },
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final activeBlue = isLight ? AppTheme.primary : const Color(0xFF60A5FA);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? AppTheme.primary.withValues(alpha: 0.14) : AppTheme.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? AppTheme.primary.withValues(alpha: 0.45) : AppTheme.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: selected ? activeBlue : AppTheme.textSecondary),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? activeBlue : AppTheme.textSecondary,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}

class _SectionActionPill extends StatelessWidget {
  const _SectionActionPill({
    super.key,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? AppTheme.primary.withValues(alpha: 0.14) : AppTheme.surfaceElevated,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 26,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active ? AppTheme.primary.withValues(alpha: 0.45) : AppTheme.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: active ? AppTheme.primary : AppTheme.accent,
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryBackgroundActivityBanner extends ConsumerWidget {
  const _LibraryBackgroundActivityBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batch = ref.watch(libraryImportBatchProvider);
    final urlJobs = ref.watch(libraryUrlDownloadsProvider);
    final uploadProgress = ref.watch(libraryUploadProgressProvider);

    if (batch == null && urlJobs.isEmpty && uploadProgress.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (batch != null)
            Container(
              key: const Key('library.importBatchBanner'),
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.upload_file_rounded, size: 15, color: AppTheme.primary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Importing ${batch.total} file${batch.total == 1 ? '' : 's'} (${batch.completed}/${batch.total})',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    batch.breakdownLabel,
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
                  ),
                  if (batch.total > 0) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (batch.completed / batch.total).clamp(0.05, 1.0),
                        minHeight: 4,
                        backgroundColor: AppTheme.borderSubtle,
                        color: AppTheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          for (final job in urlJobs)
            Container(
              key: Key('library.urlJobBanner.${job.jobId}'),
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: (job.status == 'failed'
                        ? AppTheme.error
                        : job.status == 'completed'
                            ? AppTheme.success
                            : AppTheme.accent)
                    .withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: (job.status == 'failed'
                          ? AppTheme.error
                          : job.status == 'completed'
                              ? AppTheme.success
                              : AppTheme.accent)
                      .withValues(alpha: 0.38),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        job.status == 'failed'
                            ? Icons.error_outline_rounded
                            : job.status == 'completed'
                                ? Icons.check_circle_rounded
                                : Icons.downloading_rounded,
                        size: 16,
                        color: job.status == 'failed'
                            ? AppTheme.error
                            : job.status == 'completed'
                                ? AppTheme.success
                                : AppTheme.accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          job.stage,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                        ),
                      ),
                      Text(
                        job.status == 'failed' ? 'Failed' : '${job.progress}%',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: job.status == 'failed' ? AppTheme.error : AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  if (job.isRunning) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (job.progress / 100.0).clamp(0.05, 1.0),
                        minHeight: 4,
                        backgroundColor: AppTheme.borderSubtle,
                        color: AppTheme.accent,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _FolderContentCounts {
  const _FolderContentCounts({
    this.videos = 0,
    this.scripts = 0,
    this.notes = 0,
    this.audios = 0,
    this.images = 0,
    this.documents = 0,
  });

  final int videos;
  final int scripts;
  final int notes;
  final int audios;
  final int images;
  final int documents;

  int get total => videos + scripts + notes + audios + images + documents;

  factory _FolderContentCounts.fromItems(Iterable<VaultItem> items) {
    var videos = 0;
    var scripts = 0;
    var notes = 0;
    var audios = 0;
    var images = 0;
    var documents = 0;
    for (final it in items) {
      switch (it.type) {
        case VaultItemType.video:
          videos++;
        case VaultItemType.note:
          if (it.noteCategory == VaultNoteCategory.script) {
            scripts++;
          } else {
            notes++;
          }
        case VaultItemType.audio:
          audios++;
        case VaultItemType.image:
          images++;
        case VaultItemType.document:
          documents++;
      }
    }
    return _FolderContentCounts(
      videos: videos,
      scripts: scripts,
      notes: notes,
      audios: audios,
      images: images,
      documents: documents,
    );
  }
}

class _FolderCard extends StatelessWidget {
  const _FolderCard({
    required this.folder,
    required this.counts,
    required this.onTap,
    required this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });

  final VaultFolder folder;
  final _FolderContentCounts counts;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final activeBlue = isLight ? AppTheme.primary : const Color(0xFF60A5FA);
    final auditLabel = buildAuditSummary(
          createdAt: folder.createdAt,
          updatedAt: folder.updatedAt,
          createdVerb: 'Created',
          updatedVerb: 'Edited',
        ) ??
        'Created ${fmtAuditDateTime(folder.createdAt)}';

    return Material(
      color: selected ? AppTheme.primary.withValues(alpha: 0.08) : AppTheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppTheme.primary.withValues(alpha: 0.5) : AppTheme.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (selecting) ...[
                    Icon(
                      selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      color: selected ? activeBlue : AppTheme.textMuted,
                      size: 19,
                    ),
                    const SizedBox(width: 9),
                  ],
                  if (folder.coverImageUrl != null && folder.coverImageUrl!.isNotEmpty)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: Image.network(
                          folder.coverImageUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.folder_rounded,
                            color: activeBlue,
                            size: 26,
                          ),
                        ),
                      ),
                    )
                  else
                    Icon(
                      folder.isProtected ? Icons.folder_special_rounded : Icons.folder_rounded,
                      color: activeBlue,
                      size: 26,
                    ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          folder.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          folder.isProtected
                              ? 'Protected references used by templates & styles'
                              : auditLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  _CountBadge(count: counts.total),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.textMuted),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                key: const Key('library.folderTypeStatsRow'),
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _FolderTypeStat(icon: Icons.videocam_outlined, label: 'Videos', count: counts.videos),
                    const SizedBox(width: 6),
                    _FolderTypeStat(icon: Icons.description_outlined, label: 'Scripts', count: counts.scripts),
                    const SizedBox(width: 6),
                    _FolderTypeStat(icon: Icons.sticky_note_2_outlined, label: 'Notes', count: counts.notes),
                    const SizedBox(width: 6),
                    _FolderTypeStat(icon: Icons.audiotrack_outlined, label: 'Audios', count: counts.audios),
                    const SizedBox(width: 6),
                    _FolderTypeStat(icon: Icons.image_outlined, label: 'Images', count: counts.images),
                    const SizedBox(width: 6),
                    _FolderTypeStat(icon: Icons.article_outlined, label: 'Documents', count: counts.documents),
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

class _FolderTypeStat extends StatelessWidget {
  const _FolderTypeStat({
    required this.icon,
    required this.label,
    required this.count,
  });

  final IconData icon;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final active = count > 0;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final activeBlue = isLight ? AppTheme.primary : const Color(0xFF60A5FA);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: active ? AppTheme.surfaceElevated : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? AppTheme.border : AppTheme.borderSubtle,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: active ? activeBlue : AppTheme.textMuted),
          const SizedBox(width: 4),
          Text(
            '$count $label',
            style: TextStyle(
              fontSize: 11,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? AppTheme.textPrimary : AppTheme.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _LibraryStorageQuotaBar extends ConsumerWidget {
  const _LibraryStorageQuotaBar();

  static String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = ref.watch(libraryStorageUsageProvider);
    final pct = (usage.usedFraction * 100).round().clamp(0, 100);
    final color = usage.isFull
        ? AppTheme.error
        : pct >= 85
            ? AppTheme.warning
            : AppTheme.primary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: usage.isFull ? AppTheme.error.withValues(alpha: 0.45) : AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_done_outlined, size: 14, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  usage.isFull
                      ? 'Cloud storage full (${_fmtBytes(usage.usedBytes)} / 2.00 GB) — delete files to add more'
                      : 'Cloud Library · ${_fmtBytes(usage.usedBytes)} / 2.00 GB used',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: usage.isFull ? AppTheme.error : AppTheme.textSecondary),
                ),
              ),
              Text(
                '$pct%',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: usage.usedFraction,
              minHeight: 4,
              backgroundColor: AppTheme.borderSubtle,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _VaultItemTile extends StatelessWidget {
  const _VaultItemTile({
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });

  final VaultItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final isNote = item.type == VaultItemType.note;
    final isVideo = item.type == VaultItemType.video;
    final isAudio = item.type == VaultItemType.audio;
    final isImage = item.type == VaultItemType.image;
    final fileTypeLabel = isVideo
        ? 'Video'
        : isAudio
            ? 'Audio'
            : isImage
                ? 'Image'
                : isNote
                    ? item.noteCategory.label
                    : 'Document';
    final edited = isMeaningfullyUpdated(item.createdAt, item.updatedAt);
    final dateLabel = edited
        ? 'Added ${fmtAuditDateTime(item.createdAt)} · Edited ${fmtAuditDateTime(item.updatedAt)}'
        : 'Added ${fmtAuditDateTime(item.createdAt)}';
    final formattedSavings = item.formattedSizeWithSavings;
    final sizeLabel = formattedSavings.isNotEmpty
        ? formattedSavings
        : (isNote ? '${(item.noteContent?.length ?? 0)} chars' : '0 B');

    return Material(
      color: selected ? AppTheme.primary.withValues(alpha: 0.08) : AppTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppTheme.primary.withValues(alpha: 0.5) : AppTheme.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (selecting) ...[
                    Icon(
                      selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      color: selected ? AppTheme.primary : AppTheme.textMuted,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                  ],
                  _VaultMediaLeading(item: item),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.name,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13.5,
                                  color: AppTheme.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (item.isProtected) ...[
                              const SizedBox(width: 6),
                              Icon(Icons.lock_outline_rounded, size: 14, color: AppTheme.textMuted),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$sizeLabel · $fileTypeLabel${item.isUploading ? " · Uploading…" : item.isCompressing ? " · Processing…" : item.isFailed ? " · Failed" : item.isCloudReady ? " · ${item.formatBadgeLabel}" : ""}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: item.isFailed
                                ? AppTheme.error
                                : item.isCompressing
                                    ? AppTheme.warning
                                    : AppTheme.textMuted,
                          ),
                        ),
                        const SizedBox(height: 2),
                        AuditMicroLine(
                          showIcon: false,
                          fontSize: 10,
                          text: dateLabel,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (isNote && item.noteContent != null && item.noteContent!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Text(
                    item.noteContent!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders an automatic video frame thumbnail for videos, an image preview for photos,
/// and a crisp icon badge for scripts/notes/documents.
class _VaultMediaLeading extends StatelessWidget {
  const _VaultMediaLeading({required this.item});
  final VaultItem item;

  Widget _iconFallback(Color color, IconData icon) => Container(
        width: 44,
        height: 44,
        decoration: AppDecorations.iconBadge(color, radius: 10),
        child: Icon(icon, color: color, size: 22),
      );

  @override
  Widget build(BuildContext context) {
    if (item.type == VaultItemType.note) {
      return _iconFallback(item.noteCategory.color, Icons.edit_note_rounded);
    }
    if (item.type == VaultItemType.audio) {
      return _iconFallback(AppTheme.accentBlue, Icons.audiotrack_rounded);
    }
    if (item.type == VaultItemType.image) {
      final path = item.localPath;
      if (!kIsWeb && path != null && path.isNotEmpty && File(path).existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.file(
            File(path),
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            cacheWidth: 160,
            errorBuilder: (_, _, _) => _iconFallback(AppTheme.primary, Icons.image_rounded),
          ),
        );
      }
      final netImg = item.thumbnailUrl ?? item.r2Url;
      if (netImg != null && netImg.isNotEmpty) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.network(
            netImg,
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            cacheWidth: 160,
            errorBuilder: (_, _, _) => _iconFallback(AppTheme.primary, Icons.image_rounded),
          ),
        );
      }
      return _iconFallback(AppTheme.primary, Icons.image_rounded);
    }
    if (item.type == VaultItemType.video) {
      if (item.thumbnailUrl != null && item.thumbnailUrl!.isNotEmpty) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.network(
                  item.thumbnailUrl!,
                  fit: BoxFit.cover,
                  cacheWidth: 160,
                  errorBuilder: (_, _, _) => _iconFallback(AppTheme.success, Icons.videocam_rounded),
                ),
                Container(color: Colors.black.withValues(alpha: 0.22)),
                const Center(
                  child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 18),
                ),
              ],
            ),
          ),
        );
      }
      final path = item.localPath;
      if (!kIsWeb && path != null && VideoThumbnails.isLocalVideo(path)) {
        return FutureBuilder<String?>(
          future: VideoThumbnails.frameFor(path),
          builder: (context, snap) {
            final thumbPath = snap.data;
            if (thumbPath != null && thumbPath.isNotEmpty && File(thumbPath).existsSync()) {
              return ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.file(
                        File(thumbPath),
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        errorBuilder: (_, _, _) => _iconFallback(AppTheme.success, Icons.videocam_rounded),
                      ),
                      Container(color: Colors.black.withValues(alpha: 0.22)),
                      const Center(
                        child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 18),
                      ),
                    ],
                  ),
                ),
              );
            }
            return _iconFallback(AppTheme.success, Icons.videocam_rounded);
          },
        );
      }
      return _iconFallback(AppTheme.success, Icons.videocam_rounded);
    }
    return _iconFallback(AppTheme.accent, Icons.description_rounded);
  }
}

class _LibraryProcessedSizeSummaryCard extends StatelessWidget {
  const _LibraryProcessedSizeSummaryCard({required this.item});

  final VaultItem item;

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final rawText = item.rawSizeBytes > 0 ? VaultItem.formatBytes(item.rawSizeBytes) : '—';
    final processedBytes = item.effectiveFinalSizeBytes;
    final processedText = item.isProcessedReady && processedBytes > 0
        ? VaultItem.formatBytes(processedBytes)
        : (item.isCompressing || item.isUploading ? 'Processing…' : '—');
    final pct = item.savingsPercent;

    return Container(
      key: const Key('library.sheet.sizeCard'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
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
                    Text('Original Raw', style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
                    const SizedBox(height: 2),
                    Text(
                      rawText,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                    ),
                  ],
                ),
              ),
              Icon(Icons.arrow_forward_rounded, size: 16, color: AppTheme.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Processed (${item.formatBadgeLabel})',
                        style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted)),
                    const SizedBox(height: 2),
                    Text(
                      pct > 0 ? '$processedText (-$pct%)' : processedText,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: item.isProcessedReady
                            ? AppTheme.success
                            : (item.isFailed ? AppTheme.error : AppTheme.warning),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          AuditMicroLine(
            padding: const EdgeInsets.only(top: 6),
            fontSize: 10,
            text: buildAuditSummary(
              createdAt: item.createdAt,
              updatedAt: item.updatedAt,
              createdVerb: 'Added',
              updatedVerb: 'Edited',
            ),
          ),
          if (!item.isProcessedReady) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (!item.isFailed)
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  )
                else
                  Icon(Icons.error_outline_rounded, size: 14, color: AppTheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.isFailed
                        ? (item.compressionError ?? 'Processing failed. Delete and re-upload.')
                        : 'Processing into compressed 360p + 1080p chunks. Raw file deletes automatically once done.',
                    style: TextStyle(
                      fontSize: 11,
                      color: item.isFailed ? AppTheme.error : AppTheme.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}



class _RenameFileDialog extends StatefulWidget {
  const _RenameFileDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameFileDialog> createState() => _RenameFileDialogState();
}

class _RenameFileDialogState extends State<_RenameFileDialog> {
  late final TextEditingController _ctl = TextEditingController(text: widget.initialName);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _ctl.text.trim();
    if (trimmed.isNotEmpty) Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename File'),
      content: TextField(
        key: const Key('library.rename.field'),
        controller: _ctl,
        autofocus: true,
        maxLength: 200,
        decoration: const InputDecoration(
          labelText: 'File Name',
          hintText: 'Enter file name',
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('library.rename.saveBtn'),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
