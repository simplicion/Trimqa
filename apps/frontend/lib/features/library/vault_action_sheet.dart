import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import 'url_media_import_sheet.dart';
import 'vault_provider.dart';

void showVaultActionSheet(BuildContext context, WidgetRef ref) {
  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    backgroundColor: AppTheme.surfaceElevated,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetTop),
    builder: (ctx) => SafeArea(
      child: Padding(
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
              icon: Icons.create_new_folder_rounded,
              color: AppTheme.textPrimary,
              title: 'New Folder',
              subtitle: 'Group clips & scripts',
              onTap: () {
                Navigator.pop(ctx);
                showCreateFolderDialog(context, ref);
              },
            ),
            _ActionTile(
              icon: Icons.video_library_rounded,
              color: AppTheme.success,
              title: 'Import Videos & Photos',
              subtitle: 'Select media from device',
              onTap: () {
                Navigator.pop(ctx);
                _pickMediaFiles(context, ref);
              },
            ),
            _ActionTile(
              icon: Icons.audiotrack_rounded,
              color: const Color(0xFF8B5CF6),
              title: 'Import Audio / Voice',
              subtitle: 'MP3, M4A, WAV voiceovers & music',
              onTap: () {
                Navigator.pop(ctx);
                importAudioToLibrary(context, ref);
              },
            ),
            _ActionTile(
              icon: Icons.link_rounded,
              color: AppTheme.accent,
              title: 'Import from URL',
              subtitle: 'Download video or audio',
              onTap: () {
                Navigator.pop(ctx);
                showUrlMediaImportSheet(context, ref);
              },
            ),
            _ActionTile(
              icon: Icons.edit_note_rounded,
              color: AppTheme.warning,
              title: 'New Note or Script',
              subtitle: 'Hooks, hashtags & scripts',
              onTap: () {
                Navigator.pop(ctx);
                showCreateNoteDialog(context, ref);
              },
            ),
            _ActionTile(
              icon: Icons.description_rounded,
              color: AppTheme.primary,
              title: 'Import Document',
              subtitle: 'PDF, TXT & briefs',
              onTap: () {
                Navigator.pop(ctx);
                _pickDocuments(context, ref);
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

Future<void> _pickMediaFiles(BuildContext context, WidgetRef ref) =>
    importVideosToLibrary(context, ref);

/// Prompts to pick one or more audio/voice files and uploads them to Library's 2 GB R2 cloud.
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
    final online = ref.read(outboxProvider).online;
    final added = <VaultItem>[];

    for (final file in result) {
      final length = await file.length() ?? 0;
      final path = file.path;
      if (path != null && path.isNotEmpty && length > 0 && online) {
        try {
          final uploaded = await itemsNotifier.addAndUploadCloudFile(
            folderId: targetFolderId,
            filename: file.name,
            type: VaultItemType.audio,
            localPath: path,
            sizeBytes: length,
            mimeType: _mimeFromFilename(file.name, VaultItemType.audio),
            tags: ['audio', 'cloud-library'],
          );
          added.add(uploaded);
        } on ApiException catch (e) {
          if (e.statusCode == 413 && context.mounted) {
            _showStorageFullPrompt(context);
            break;
          }
          rethrow;
        }
      } else {
        final item = await itemsNotifier.addItem(
          folderId: targetFolderId,
          name: file.name,
          type: VaultItemType.audio,
          localPath: path,
          fileSizeBytes: length,
          tags: ['audio', 'offline-saved'],
        );
        added.add(item);
      }
    }

    if (added.isNotEmpty && context.mounted) {
      showSuccess(
        context,
        online
            ? 'Uploaded ${added.length} audio file${added.length > 1 ? 's' : ''} to cloud Library'
            : 'Saved ${added.length} audio file${added.length > 1 ? 's' : ''} offline',
      );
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

void _showStorageFullPrompt(BuildContext context) {
  showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AlertDialog(
      title: const Text('2 GB Library Storage Full'),
      content: const Text(
        'Your Trimqa Library has reached its 2 GB cloud storage limit. Delete some older videos or files from Library to free space before uploading more.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
      ],
    ),
  );
}

/// Prompts to pick one or more videos/photos/audio and uploads them via Library's 2 GB R2 cloud pipeline
/// (using Android Foreground Service so closing the app or locking the screen keeps the upload alive).
Future<List<VaultItem>> importVideosToLibrary(
  BuildContext context,
  WidgetRef ref, {
  String? folderId,
  bool includeAudio = false,
}) async {
  try {
    final targetFolderId = folderId ?? ref.read(activeFolderIdProvider);
    final itemsNotifier = ref.read(vaultItemsProvider.notifier);
    final online = ref.read(outboxProvider).online;
    final added = <VaultItem>[];

    if (includeAudio) {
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
        final length = await file.length() ?? 0;
        final path = file.path;
        if (path != null && path.isNotEmpty && length > 0 && online) {
          try {
            final uploaded = await itemsNotifier.addAndUploadCloudFile(
              folderId: targetFolderId,
              filename: file.name,
              type: type,
              localPath: path,
              sizeBytes: length,
              mimeType: _mimeFromFilename(file.name, type),
              tags: [type.name, 'cloud-library'],
            );
            added.add(uploaded);
          } on ApiException catch (e) {
            if (e.statusCode == 413 && context.mounted) {
              _showStorageFullPrompt(context);
              break;
            }
            rethrow;
          }
        } else {
          final item = await itemsNotifier.addItem(
            folderId: targetFolderId,
            name: file.name,
            type: type,
            localPath: path,
            fileSizeBytes: length,
            tags: [type.name, 'offline-saved'],
          );
          added.add(item);
        }
      }
    } else {
      final picker = ImagePicker();
      final mediaList = await picker.pickMultipleMedia();
      if (mediaList.isEmpty) return added;

      for (final file in mediaList) {
        final lower = file.name.toLowerCase();
        final isVideo = lower.endsWith('.mp4') ||
            lower.endsWith('.mov') ||
            lower.endsWith('.webm') ||
            lower.endsWith('.m4v') ||
            file.mimeType?.startsWith('video/') == true;
        final type = isVideo ? VaultItemType.video : VaultItemType.image;
        final length = await file.length();

        if (online) {
          try {
            final uploaded = await itemsNotifier.addAndUploadCloudFile(
              folderId: targetFolderId,
              filename: file.name,
              type: type,
              localPath: file.path,
              sizeBytes: length,
              mimeType: file.mimeType ?? _mimeFromFilename(file.name, type),
              tags: [isVideo ? 'video' : 'photo', 'cloud-library'],
            );
            added.add(uploaded);
          } on ApiException catch (e) {
            if (e.statusCode == 413 && context.mounted) {
              _showStorageFullPrompt(context);
              break;
            }
            rethrow;
          }
        } else {
          final item = await itemsNotifier.addItem(
            folderId: targetFolderId,
            name: file.name,
            type: type,
            localPath: file.path,
            fileSizeBytes: length,
            tags: [isVideo ? 'video' : 'photo', 'offline-saved'],
          );
          added.add(item);
        }
      }
    }

    if (added.isNotEmpty && context.mounted) {
      showSuccess(
        context,
        online
            ? 'Uploaded ${added.length} file${added.length > 1 ? 's' : ''} to cloud Library (optimizing in background)'
            : 'Saved ${added.length} file${added.length > 1 ? 's' : ''} offline (Internet unavailable for cloud sync)',
      );
    }
    return added;
  } catch (e) {
    if (context.mounted) showError(context, 'Failed to import media: ${errorText(e)}');
    return const [];
  }
}

Future<void> _pickDocuments(BuildContext context, WidgetRef ref) async {
  try {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'doc', 'docx', 'txt', 'md', 'rtf', 'csv', 'pptx', 'xlsx'],
    );
    if (result.isEmpty || !context.mounted) return;

    final activeFolderId = ref.read(activeFolderIdProvider);
    final itemsNotifier = ref.read(vaultItemsProvider.notifier);
    final online = ref.read(outboxProvider).online;
    var addedCount = 0;

    for (final file in result) {
      var size = 0;
      if (file.path != null) {
        try {
          size = await XFile(file.path!).length();
        } catch (_) {}
      }
      if (file.path != null && file.path!.isNotEmpty && size > 0 && online) {
        try {
          await itemsNotifier.addAndUploadCloudFile(
            folderId: activeFolderId,
            filename: file.name,
            type: VaultItemType.document,
            localPath: file.path!,
            sizeBytes: size,
            mimeType: _mimeFromFilename(file.name, VaultItemType.document),
            tags: ['document', if (file.extension != null) file.extension!],
          );
        } on ApiException catch (e) {
          if (e.statusCode == 413 && context.mounted) {
            _showStorageFullPrompt(context);
            break;
          }
          rethrow;
        }
      } else {
        await itemsNotifier.addItem(
          folderId: activeFolderId,
          name: file.name,
          type: VaultItemType.document,
          localPath: file.path,
          fileSizeBytes: size,
          tags: ['document', if (file.extension != null) file.extension!],
        );
      }
      addedCount++;
    }

    if (addedCount > 0 && context.mounted) {
      showSuccess(context, 'Imported $addedCount document${addedCount > 1 ? 's' : ''}');
    }
  } catch (e) {
    if (context.mounted) showError(context, 'Failed to import documents: ${errorText(e)}');
  }
}

Future<void> showCreateFolderDialog(BuildContext context, WidgetRef ref, {VaultFolder? existing}) async {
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
          maxLength: 15,
          inputFormatters: [LengthLimitingTextInputFormatter(15)],
          decoration: fieldDecoration('Folder Name', hint: 'Max 15 characters'),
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
      final activeFolderId = ref.read(activeFolderIdProvider);
      await ref.read(vaultFoldersProvider.notifier).createFolder(
            name: name,
            colorValue: monochromeColor,
            parentId: activeFolderId,
          );
      if (context.mounted) showSuccess(context, 'Folder "$name" created');
    }
  }
}

Future<void> showCreateNoteDialog(BuildContext context, WidgetRef ref, {VaultItem? existing}) async {
  final isEdit = existing != null;
  final titleController = TextEditingController(text: existing?.name ?? '');
  final contentController = TextEditingController(text: existing?.noteContent ?? '');
  final tagsController = TextEditingController(text: existing?.tags.join(', ') ?? '');
  var selectedCategory = existing?.noteCategory ?? VaultNoteCategory.hook;

  final saved = await AppBottomSheet.show<bool>(
    context: context,
    title: isEdit ? 'Edit Note' : 'Create Note / Hook / Script',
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
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
        ),
        onPressed: () {
          if (titleController.text.trim().isEmpty && contentController.text.trim().isEmpty) return;
          Navigator.pop(sheetCtx, true);
        },
        child: Text(isEdit ? 'Save' : 'Create Note'),
      ),
    ],
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Category', style: Theme.of(ctx).textTheme.labelMedium),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: VaultNoteCategory.values.map((cat) {
                final isSelected = selectedCategory == cat;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(cat.label),
                    selected: isSelected,
                    selectedColor: cat.color.withValues(alpha: 0.25),
                    labelStyle: TextStyle(
                      color: isSelected ? cat.color : AppTheme.textSecondary,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 12,
                    ),
                    onSelected: (_) => setState(() => selectedCategory = cat),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: titleController,
            decoration: fieldDecoration('Title', hint: 'Title'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: contentController,
            maxLines: 5,
            decoration: fieldDecoration(
              'Content / Script / Hooks',
              hint: selectedCategory == VaultNoteCategory.hashtag
                  ? '#reels #growth #creator'
                  : 'Enter hooks, keywords, or script...',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: tagsController,
            decoration: fieldDecoration('Tags (comma-separated)', hint: 'tags'),
          ),
        ],
      ),
    ),
  );

  if (saved == true && context.mounted) {
    final title = titleController.text.trim().isEmpty ? 'Untitled Note' : titleController.text.trim();
    final content = contentController.text.trim();
    final tags = splitList(tagsController.text);

    if (isEdit) {
      await ref.read(vaultItemsProvider.notifier).updateItem(
            existing.copyWith(
              name: title,
              noteContent: content,
              noteCategory: selectedCategory,
              tags: tags,
            ),
          );
      if (context.mounted) showSuccess(context, 'Note updated');
    } else {
      final activeFolderId = ref.read(activeFolderIdProvider);
      await ref.read(vaultItemsProvider.notifier).addItem(
            folderId: activeFolderId,
            name: title,
            type: VaultItemType.note,
            noteContent: content,
            noteCategory: selectedCategory,
            tags: tags,
          );
      if (context.mounted) showSuccess(context, 'Note "$title" saved');
    }
  }
}
