import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../core/native_engine/media_engine_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import 'url_media_import_sheet.dart';
import 'vault_provider.dart';

const int kMaxLibraryUploadBytes = 500 * 1024 * 1024; // 500 MB local library ceiling
const int kMaxLibraryMediaDurationMs = 605 * 1000; // 10 minutes (+5s tolerance)

Future<({String? error, int durationMs})> validateLibraryCandidateLimits({
  required String name,
  required VaultItemType type,
  required int sizeBytes,
  String? localPath,
}) async {
  if (sizeBytes > kMaxLibraryUploadBytes) {
    return (
      error: '"$name" is ${VaultItem.formatBytes(sizeBytes)} — max accepted file size is 500 MB.',
      durationMs: 0,
    );
  }
  var durationMs = 0;
  if ((type == VaultItemType.video || type == VaultItemType.audio) &&
      localPath != null &&
      localPath.isNotEmpty) {
    try {
      final info = await MediaEngineService.getVideoInfo(localPath);
      durationMs = info.durationMs;
      if (durationMs > kMaxLibraryMediaDurationMs) {
        final mins = durationMs ~/ 60000;
        final secs = (durationMs % 60000) ~/ 1000;
        return (
          error: '"$name" is ${mins}m ${secs}s — max supported duration is 10 minutes.',
          durationMs: durationMs,
        );
      }
    } catch (_) {
      // Headless/desktop fallback: backend ffprobe enforces 5-min duration cap authoritatively
    }
  }
  return (error: null, durationMs: durationMs);
}

void showVaultActionSheet(BuildContext context, WidgetRef ref, {String? targetFolderId}) {
  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetTop),
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: AppDecorations.iconBadge(AppTheme.primary, radius: 8),
                    child: Icon(Icons.add_to_photos_rounded, color: AppTheme.primary, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Add to Library',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
            const Divider(height: 16),
            _ActionTile(
              key: const Key('library.action.newFolder'),
              icon: Icons.create_new_folder_rounded,
              color: AppTheme.textPrimary,
              title: 'New Folder',
              subtitle: 'Group clips & scripts',
              onTap: () {
                Navigator.pop(ctx);
                showCreateFolderDialog(context, ref, parentId: targetFolderId);
              },
            ),
            _ActionTile(
              key: const Key('library.action.importFiles'),
              icon: Icons.upload_file_rounded,
              color: AppTheme.success,
              title: 'Import Files',
              subtitle: 'Videos, photos, audio & documents (auto-detected)',
              onTap: () {
                Navigator.pop(ctx);
                importAllFilesToLibrary(context, ref, folderId: targetFolderId);
              },
            ),
            _ActionTile(
              key: const Key('library.action.importUrl'),
              icon: Icons.link_rounded,
              color: AppTheme.accent,
              title: 'Import from URL',
              subtitle: 'Any social link: videos, photos, audio & carousels',
              onTap: () {
                Navigator.pop(ctx);
                showUrlMediaImportSheet(context, ref, targetFolderId: targetFolderId);
              },
            ),
            _ActionTile(
              key: const Key('library.action.newNoteOrScript'),
              icon: Icons.edit_note_rounded,
              color: AppTheme.warning,
              title: 'New Note or Script',
              subtitle: 'Write a quick note or teleprompter script',
              onTap: () {
                Navigator.pop(ctx);
                showCreateNoteDialog(context, ref, folderId: targetFolderId);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Container(
        width: 42,
        height: 42,
        decoration: AppDecorations.iconBadge(color, radius: 10),
        child: Icon(icon, color: color, size: 22),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
      subtitle: Text(subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11)),
      onTap: onTap,
    );
  }
}

/// Unified file importer: copies videos, photos, audios, and documents locally into app Library storage.
Future<List<VaultItem>> importAllFilesToLibrary(
  BuildContext context,
  WidgetRef ref, {
  String? folderId,
}) async {
  try {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const [
        'mp4', 'mov', 'webm', 'mkv', 'm4v', '3gp', 'avi',
        'png', 'jpg', 'jpeg', 'webp', 'gif', 'heic', 'heif', 'svg',
        'mp3', 'm4a', 'wav', 'aac', 'ogg', 'flac', 'opus',
        'pdf', 'doc', 'docx', 'txt', 'md', 'rtf', 'csv', 'pptx', 'xlsx', 'srt', 'vtt',
      ],
    );
    if (picked.isEmpty) return const [];

    final targetFolderId = folderId ?? ref.read(activeFolderIdProvider);
    final itemsNotifier = ref.read(vaultItemsProvider.notifier);
    final storage = ref.read(vaultStorageServiceProvider);
    final seenPickedKeys = <String>{};
    final uniquePicked = <PlatformFile>[];
    final uniqueLengths = <int>[];
    final uniqueDurations = <int>[];
    final limitErrors = <String>[];
    for (final file in picked) {
      final length = await file.length() ?? 0;
      final dedupKey = '${file.name.trim().toLowerCase()}:$length:${file.path}';
      if (!seenPickedKeys.add(dedupKey)) continue;
      final detected = classifyLibraryFileType(file.name);
      final check = await validateLibraryCandidateLimits(
        name: file.name,
        type: detected,
        sizeBytes: length,
        localPath: file.path,
      );
      if (check.error != null) {
        limitErrors.add(check.error!);
        continue;
      }
      uniquePicked.add(file);
      uniqueLengths.add(length);
      uniqueDurations.add(check.durationMs);
    }

    if (limitErrors.isNotEmpty && context.mounted) {
      showError(context, limitErrors.first);
    }
    if (uniquePicked.isEmpty) return const [];

    final detectedTypes = [for (final f in uniquePicked) classifyLibraryFileType(f.name)];
    var summary = LibraryImportDetectionSummary.fromTypes(detectedTypes, completed: 0, active: true);
    ref.read(libraryImportBatchProvider.notifier).state = summary;

    final added = <VaultItem>[];
    final failedNames = <String>[];
    for (var i = 0; i < uniquePicked.length; i++) {
      final file = uniquePicked[i];
      final type = detectedTypes[i];
      final durationMs = uniqueDurations[i];
      try {
        var localPath = file.path;
        var length = uniqueLengths[i];
        if (localPath != null && localPath.isNotEmpty) {
          final durable = await storage.persistLocalMediaFile(
            sourcePath: localPath,
            itemId: const Uuid().v4().replaceAll('-', '').substring(0, 16),
            folderId: targetFolderId,
            preferredFilename: file.name,
          );
          localPath = durable.path;
          length = durable.sizeBytes;
        }
        final item = await itemsNotifier.addItem(
          folderId: targetFolderId,
          name: file.name,
          type: type,
          localPath: localPath,
          mimeType: _mimeFromFilename(file.name, type),
          fileSizeBytes: length,
          durationMs: durationMs,
          compressionStatus: 'none',
          tags: [type.name, 'local-only'],
          syncToCloud: false,
        );
        added.add(item);
      } catch (_) {
        failedNames.add(file.name);
      }
      summary = LibraryImportDetectionSummary.fromTypes(
        detectedTypes,
        completed: i + 1,
        active: i + 1 < uniquePicked.length,
      );
      ref.read(libraryImportBatchProvider.notifier).state = summary;
    }

    ref.read(libraryImportBatchProvider.notifier).state = null;
    if (added.isNotEmpty && context.mounted) {
      final addedSummary = LibraryImportDetectionSummary.fromTypes([for (final a in added) a.type]);
      showSuccess(context, 'Saved ${addedSummary.breakdownLabel} locally on device');
    }
    if (failedNames.isNotEmpty && context.mounted) {
      showError(
        context,
        'Could not import ${failedNames.length} file${failedNames.length == 1 ? '' : 's'}: ${failedNames.take(2).join(', ')}',
      );
    }
    return added;
  } catch (e) {
    ref.read(libraryImportBatchProvider.notifier).state = null;
    if (context.mounted) showError(context, 'Failed to import files: ${errorText(e)}');
    return const [];
  }
}

/// Prompts to pick audio files and stores them locally inside the Library folder.
Future<List<VaultItem>> importAudioToLibrary(
  BuildContext context,
  WidgetRef ref, {
  String? folderId,
}) async {
  try {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp3', 'm4a', 'wav', 'aac', 'ogg', 'flac', 'opus'],
    );
    if (result.isEmpty || !context.mounted) return const [];

    final targetFolderId = folderId ?? ref.read(activeFolderIdProvider);
    final itemsNotifier = ref.read(vaultItemsProvider.notifier);
    final storage = ref.read(vaultStorageServiceProvider);
    final added = <VaultItem>[];

    for (final file in result) {
      var length = await file.length() ?? 0;
      var path = file.path;
      final check = await validateLibraryCandidateLimits(
        name: file.name,
        type: VaultItemType.audio,
        sizeBytes: length,
        localPath: path,
      );
      if (check.error != null) {
        if (context.mounted) showError(context, check.error!);
        continue;
      }
      if (path != null && path.isNotEmpty) {
        final durable = await storage.persistLocalMediaFile(
          sourcePath: path,
          itemId: const Uuid().v4().replaceAll('-', '').substring(0, 16),
          folderId: targetFolderId,
          preferredFilename: file.name,
        );
        path = durable.path;
        length = durable.sizeBytes;
      }
      final item = await itemsNotifier.addItem(
        folderId: targetFolderId,
        name: file.name,
        type: VaultItemType.audio,
        localPath: path,
        mimeType: _mimeFromFilename(file.name, VaultItemType.audio),
        fileSizeBytes: length,
        durationMs: check.durationMs,
        compressionStatus: 'none',
        tags: ['audio', 'local-only'],
        syncToCloud: false,
      );
      added.add(item);
    }

    if (added.isNotEmpty && context.mounted) {
      showSuccess(context, 'Saved ${added.length} audio file${added.length > 1 ? 's' : ''} locally');
    }
    return added;
  } catch (e) {
    if (context.mounted) showError(context, 'Failed to import audio: ${errorText(e)}');
    return const [];
  }
}

String _mimeFromFilename(String name, VaultItemType type) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.mp4')) return 'video/mp4';
  if (lower.endsWith('.mov')) return 'video/quicktime';
  if (lower.endsWith('.webm')) return 'video/webm';
  if (lower.endsWith('.mkv')) return 'video/x-matroska';
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.mp3')) return 'audio/mpeg';
  if (lower.endsWith('.m4a')) return 'audio/mp4';
  if (lower.endsWith('.wav')) return 'audio/wav';
  if (lower.endsWith('.pdf')) return 'application/pdf';
  return switch (type) {
    VaultItemType.video => 'video/mp4',
    VaultItemType.image => 'image/jpeg',
    VaultItemType.audio => 'audio/mpeg',
    VaultItemType.document => 'application/pdf',
    VaultItemType.note => 'text/plain',
  };
}

/// Prompts to pick videos/photos/audio and stores them locally inside the Library folder.
Future<List<VaultItem>> importVideosToLibrary(
  BuildContext context,
  WidgetRef ref, {
  String? folderId,
  bool includeAudio = false,
  bool imagesOnly = false,
}) async {
  try {
    final targetFolderId = folderId ?? ref.read(activeFolderIdProvider);
    final itemsNotifier = ref.read(vaultItemsProvider.notifier);
    final storage = ref.read(vaultStorageServiceProvider);
    final added = <VaultItem>[];

    final seenBatchKeys = <String>{};
    if (includeAudio && !imagesOnly) {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mp4', 'mov', 'webm', 'mkv', 'm4v', 'png', 'jpg', 'jpeg', 'webp', 'mp3', 'm4a', 'wav', 'aac', 'ogg', 'flac', 'pdf', 'txt', 'doc', 'docx'],
      );
      if (picked.isEmpty) return added;
      for (final file in picked) {
        final ext = (file.extension ?? file.name.split('.').last).toLowerCase();
        final type = const {'mp4', 'mov', 'webm', 'mkv', 'm4v'}.contains(ext)
            ? VaultItemType.video
            : const {'mp3', 'm4a', 'wav', 'aac', 'ogg', 'flac', 'opus'}.contains(ext)
                ? VaultItemType.audio
                : const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'svg'}.contains(ext)
                    ? VaultItemType.image
                    : VaultItemType.document;
        var length = await file.length() ?? 0;
        final dedupKey = '${file.name}|$length|${file.path ?? ''}';
        if (!seenBatchKeys.add(dedupKey)) continue;
        var path = file.path;
        final check = await validateLibraryCandidateLimits(
          name: file.name,
          type: type,
          sizeBytes: length,
          localPath: path,
        );
        if (check.error != null) {
          if (context.mounted) showError(context, check.error!);
          continue;
        }
        if (path != null && path.isNotEmpty) {
          final durable = await storage.persistLocalMediaFile(
            sourcePath: path,
            itemId: const Uuid().v4().replaceAll('-', '').substring(0, 16),
            folderId: targetFolderId,
            preferredFilename: file.name,
          );
          path = durable.path;
          length = durable.sizeBytes;
        }
        final item = await itemsNotifier.addItem(
          folderId: targetFolderId,
          name: file.name,
          type: type,
          localPath: path,
          mimeType: _mimeFromFilename(file.name, type),
          fileSizeBytes: length,
          durationMs: check.durationMs,
          compressionStatus: 'none',
          tags: [type.name, 'local-only'],
          syncToCloud: false,
        );
        added.add(item);
      }
    } else {
      final picker = ImagePicker();
      final mediaList = imagesOnly
          ? await picker.pickMultiImage(imageQuality: 92, maxWidth: 2160)
          : await picker.pickMultipleMedia();
      if (mediaList.isEmpty) return added;

      for (final file in mediaList) {
        final lower = file.name.toLowerCase();
        final isVideo = lower.endsWith('.mp4') ||
            lower.endsWith('.mov') ||
            lower.endsWith('.webm') ||
            lower.endsWith('.m4v') ||
            file.mimeType?.startsWith('video/') == true;
        final type = isVideo ? VaultItemType.video : VaultItemType.image;
        var length = await file.length();
        final dedupKey = '${file.name}|$length|${file.path}';
        if (!seenBatchKeys.add(dedupKey)) continue;
        final check = await validateLibraryCandidateLimits(
          name: file.name,
          type: type,
          sizeBytes: length,
          localPath: file.path,
        );
        if (check.error != null) {
          if (context.mounted) showError(context, check.error!);
          continue;
        }
        var localPath = file.path;
        final durable = await storage.persistLocalMediaFile(
          sourcePath: localPath,
          itemId: const Uuid().v4().replaceAll('-', '').substring(0, 16),
          folderId: targetFolderId,
          preferredFilename: file.name,
        );
        localPath = durable.path;
        length = durable.sizeBytes;
        final item = await itemsNotifier.addItem(
          folderId: targetFolderId,
          name: file.name,
          type: type,
          localPath: localPath,
          mimeType: file.mimeType ?? _mimeFromFilename(file.name, type),
          fileSizeBytes: length,
          durationMs: check.durationMs,
          compressionStatus: 'none',
          tags: [isVideo ? 'video' : 'photo', 'local-only'],
          syncToCloud: false,
        );
        added.add(item);
      }
    }

    if (added.isNotEmpty && context.mounted) {
      showSuccess(context, 'Saved ${added.length} file${added.length > 1 ? 's' : ''} locally in Library');
    }
    return added;
  } catch (e) {
    if (context.mounted) showError(context, 'Failed to import media: ${errorText(e)}');
    return const [];
  }
}

Future<void> showCreateFolderDialog(
  BuildContext context,
  WidgetRef ref, {
  VaultFolder? existing,
  String? parentId,
}) async {
  final isEdit = existing != null;
  final nameController = TextEditingController(text: existing?.name ?? '');
  const monochromeColor = 0xFF18181B;

  final created = await AppBottomSheet.show<bool>(
    context: context,
    title: isEdit ? 'Rename Folder' : 'New Folder',
    icon: Icon(
      isEdit ? Icons.edit_rounded : Icons.create_new_folder_rounded,
      color: AppTheme.textPrimary,
      size: 22,
    ),
    actionsBuilder: (sheetCtx) => [
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: AppTheme.border),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
        ),
        onPressed: () => Navigator.pop(sheetCtx, false),
        child: const Text('Cancel'),
      ),
      const SizedBox(width: 12),
      ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
        ),
        onPressed: () {
          if (nameController.text.trim().isEmpty) return;
          Navigator.pop(sheetCtx, true);
        },
        child: Text(isEdit ? 'Save' : 'Create'),
      ),
    ],
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: nameController,
          autofocus: true,
          maxLength: 64,
          inputFormatters: [LengthLimitingTextInputFormatter(64)],
          decoration: fieldDecoration('Folder Name', hint: 'Up to 64 characters'),
        ),
      ],
    ),
  );

  if (created == true && context.mounted) {
    final name = nameController.text.trim();
    if (isEdit) {
      await ref.read(vaultFoldersProvider.notifier).renameFolder(
            existing.id,
            name,
            colorValue: monochromeColor,
          );
      if (context.mounted) showSuccess(context, 'Folder updated');
    } else {
      final activeFolderId = parentId ?? ref.read(activeFolderIdProvider);
      await ref.read(vaultFoldersProvider.notifier).createFolder(
            name: name,
            colorValue: monochromeColor,
            parentId: activeFolderId,
          );
      if (context.mounted) showSuccess(context, 'Folder "$name" created');
    }
  }
}

Future<void> showCreateNoteDialog(
  BuildContext context,
  WidgetRef ref, {
  VaultItem? existing,
  String? folderId,
}) async {
  final isEdit = existing != null;
  final titleController = TextEditingController(text: existing?.name ?? '');
  final contentController = TextEditingController(text: existing?.noteContent ?? '');
  var selectedCategory = existing?.noteCategory == VaultNoteCategory.script
      ? VaultNoteCategory.script
      : VaultNoteCategory.general;

  final saved = await AppBottomSheet.show<bool>(
    context: context,
    title: isEdit ? 'Edit Note / Script' : 'New Note or Script',
    icon: Icon(isEdit ? Icons.edit_note_rounded : Icons.note_add_rounded, color: AppTheme.primary, size: 24),
    actionsBuilder: (sheetCtx) => [
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: AppTheme.border),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
        ),
        onPressed: () => Navigator.pop(sheetCtx, false),
        child: const Text('Cancel'),
      ),
      const SizedBox(width: 12),
      ElevatedButton(
        key: const Key('library.note.saveBtn'),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
        ),
        onPressed: () {
          if (titleController.text.trim().isEmpty && contentController.text.trim().isEmpty) return;
          Navigator.pop(sheetCtx, true);
        },
        child: Text(isEdit ? 'Save Changes' : 'Save'),
      ),
    ],
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final isScript = selectedCategory == VaultNoteCategory.script;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    key: const Key('library.note.toggleNote'),
                    avatar: Icon(
                      Icons.sticky_note_2_rounded,
                      size: 16,
                      color: !isScript ? AppTheme.primary : AppTheme.textSecondary,
                    ),
                    label: const Center(child: Text('Note')),
                    selected: !isScript,
                    showCheckmark: false,
                    selectedColor: AppTheme.primary.withValues(alpha: 0.18),
                    labelStyle: TextStyle(
                      color: !isScript ? AppTheme.primary : AppTheme.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) => setState(() => selectedCategory = VaultNoteCategory.general),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ChoiceChip(
                    key: const Key('library.note.toggleScript'),
                    avatar: Icon(
                      Icons.description_rounded,
                      size: 16,
                      color: isScript ? AppTheme.success : AppTheme.textSecondary,
                    ),
                    label: const Center(child: Text('Script')),
                    selected: isScript,
                    showCheckmark: false,
                    selectedColor: AppTheme.success.withValues(alpha: 0.18),
                    labelStyle: TextStyle(
                      color: isScript ? AppTheme.success : AppTheme.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) => setState(() => selectedCategory = VaultNoteCategory.script),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('library.note.titleField'),
              controller: titleController,
              decoration: fieldDecoration('Title (optional)', hint: isScript ? 'e.g. Reel Script #1' : 'e.g. Hook Ideas'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('library.note.bodyField'),
              controller: contentController,
              minLines: 8,
              maxLines: 14,
              autofocus: true,
              textAlignVertical: TextAlignVertical.top,
              decoration: fieldDecoration(
                isScript ? 'Write your script...' : 'Write your note...',
                hint: isScript
                    ? 'Hook, body beats, and CTA for teleprompter or 2D studio...'
                    : 'Drop notes, hooks, captions, or ideas here...',
              ),
            ),
          ],
        );
      },
    ),
  );

  if (saved == true && context.mounted) {
    final fallbackTitle = selectedCategory == VaultNoteCategory.script ? 'Untitled Script' : 'Untitled Note';
    final content = contentController.text.trim();
    final autoTitle = content.split('\n').first.trim();
    final title = titleController.text.trim().isNotEmpty
        ? titleController.text.trim()
        : (autoTitle.isNotEmpty ? (autoTitle.length > 48 ? '${autoTitle.substring(0, 48)}...' : autoTitle) : fallbackTitle);
    final tags = [selectedCategory == VaultNoteCategory.script ? 'script' : 'note'];

    if (isEdit) {
      await ref.read(vaultItemsProvider.notifier).updateItem(
            existing.copyWith(
              name: title,
              noteContent: content,
              noteCategory: selectedCategory,
              tags: tags,
            ),
          );
      if (context.mounted) showSuccess(context, 'Saved "$title"');
    } else {
      final targetFolderId = folderId ?? ref.read(activeFolderIdProvider);
      await ref.read(vaultItemsProvider.notifier).addItem(
            folderId: targetFolderId,
            name: title,
            type: VaultItemType.note,
            noteContent: content,
            noteCategory: selectedCategory,
            tags: tags,
          );
      if (context.mounted) showSuccess(context, '${selectedCategory.label} "$title" saved');
    }
  }
}
