import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/media/video_thumbnails.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import 'vault_action_sheet.dart';
import 'vault_provider.dart';

/// Reusable modal bottom sheet allowing any feature (AI 2D Studio, Posts, Caption Editor)
/// to pick single or multiple assets directly from the user's offline Library, search
/// across folders, or import new media files straight into Library.
class LibraryAssetPickerSheet extends ConsumerStatefulWidget {
  const LibraryAssetPickerSheet({
    super.key,
    this.allowedTypes = const {
      VaultItemType.video,
      VaultItemType.image,
      VaultItemType.audio,
      VaultItemType.document,
      VaultItemType.note,
    },
    this.multiSelect = true,
    this.maxSelection,
    this.title = 'Select from Library',
  });

  final Set<VaultItemType> allowedTypes;
  final bool multiSelect;
  final int? maxSelection;
  final String title;

  static Future<List<VaultItem>?> show(
    BuildContext context, {
    Set<VaultItemType> allowedTypes = const {
      VaultItemType.video,
      VaultItemType.image,
      VaultItemType.audio,
    },
    bool multiSelect = true,
    int? maxSelection,
    String title = 'Select from Library',
  }) {
    return showModalBottomSheet<List<VaultItem>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => LibraryAssetPickerSheet(
        allowedTypes: allowedTypes,
        multiSelect: multiSelect,
        maxSelection: maxSelection,
        title: title,
      ),
    );
  }

  @override
  ConsumerState<LibraryAssetPickerSheet> createState() => _LibraryAssetPickerSheetState();
}

class _LibraryAssetPickerSheetState extends ConsumerState<LibraryAssetPickerSheet> {
  String? _currentFolderId;
  String _search = '';
  String _typeFilter = 'all';
  final Set<String> _selectedIds = <String>{};
  bool _uploading = false;

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  IconData _iconFor(VaultItem item) => switch (item.type) {
        VaultItemType.video => Icons.videocam_rounded,
        VaultItemType.audio => Icons.audiotrack_rounded,
        VaultItemType.image => Icons.image_rounded,
        VaultItemType.document => Icons.article_rounded,
        VaultItemType.note => Icons.description_rounded,
      };

  Future<void> _uploadNewToFolder() async {
    setState(() => _uploading = true);
    try {
      final imagesOnly =
          widget.allowedTypes.length == 1 && widget.allowedTypes.contains(VaultItemType.image);
      final added = await importVideosToLibrary(
        context,
        ref,
        folderId: _currentFolderId,
        includeAudio: widget.allowedTypes.contains(VaultItemType.audio),
        imagesOnly: imagesOnly,
      );
      if (mounted && added.isNotEmpty) {
        setState(() {
          if (!widget.multiSelect) {
            _selectedIds
              ..clear()
              ..add(added.first.id);
          } else {
            for (final it in added) {
              if (widget.allowedTypes.contains(it.type)) {
                _selectedIds.add(it.id);
              }
            }
          }
        });
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    final allFolders = ref.watch(vaultFoldersProvider).valueOrNull ?? const <VaultFolder>[];
    final allItems = ref.watch(vaultItemsProvider).valueOrNull ?? const <VaultItem>[];
    final q = _search.trim().toLowerCase();

    final currentFolder = _currentFolderId == null
        ? null
        : allFolders.where((f) => f.id == _currentFolderId).firstOrNull;

    final visibleFolders = q.isNotEmpty || _typeFilter != 'all'
        ? const <VaultFolder>[]
        : allFolders.where((f) => f.parentId == _currentFolderId).toList();

    final visibleItems = allItems.where((it) {
      if (!widget.allowedTypes.contains(it.type)) return false;
      if (_typeFilter != 'all' && it.type.name != _typeFilter) return false;
      if (q.isNotEmpty) {
        return it.name.toLowerCase().contains(q) ||
            (it.noteContent?.toLowerCase().contains(q) ?? false) ||
            it.tags.any((t) => t.toLowerCase().contains(q));
      }
      return it.folderId == _currentFolderId || (_currentFolderId == null && q.isEmpty && it.folderId == null);
    }).toList();

    final selectedItems = allItems
        .where((i) => _selectedIds.contains(i.id) && !i.isFailed)
        .toList();

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Container(
        height: MediaQuery.of(context).size.height * 0.85,
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 14,
        ),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (currentFolder != null)
                IconButton(
                  icon: Icon(Icons.arrow_back_rounded, color: textPrimary, size: 20),
                  onPressed: () => setState(() => _currentFolderId = currentFolder.parentId),
                  visualDensity: VisualDensity.compact,
                )
              else
                Icon(Icons.folder_copy_rounded, color: AppTheme.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      currentFolder != null ? currentFolder.name : widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: textPrimary),
                    ),
                    Text(
                      'Saved offline on this device · ${allItems.length} items',
                      style: TextStyle(fontSize: 11, color: textSecondary),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                key: const Key('libraryPicker.uploadBtn'),
                onPressed: _uploading ? null : _uploadNewToFolder,
                icon: _uploading
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_photo_alternate_rounded, size: 16),
                label: Text(
                  _uploading ? 'Saving…' : 'Import',
                  style: const TextStyle(fontSize: 12),
                ),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  side: BorderSide(color: border),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('libraryPicker.searchField'),
            onChanged: (v) => setState(() => _search = v),
            style: TextStyle(fontSize: 13.5, color: textPrimary),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search Library files & folders...',
              hintStyle: TextStyle(fontSize: 13, color: textSecondary),
              prefixIcon: Icon(Icons.search_rounded, size: 18, color: textSecondary),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              filled: true,
              fillColor: surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: border),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final chip in <(String, String)>[
                  ('all', 'All'),
                  if (widget.allowedTypes.contains(VaultItemType.video)) ('video', 'Video'),
                  if (widget.allowedTypes.contains(VaultItemType.image)) ('image', 'Images'),
                  if (widget.allowedTypes.contains(VaultItemType.audio)) ('audio', 'Audio'),
                  if (widget.allowedTypes.contains(VaultItemType.note)) ('note', 'Scripts & Notes'),
                  if (widget.allowedTypes.contains(VaultItemType.document)) ('document', 'Documents'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(chip.$2, style: const TextStyle(fontSize: 11.5)),
                      selected: _typeFilter == chip.$1,
                      onSelected: (_) => setState(() => _typeFilter = chip.$1),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: (visibleFolders.isEmpty && visibleItems.isEmpty)
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_open_rounded, size: 38, color: textSecondary),
                          const SizedBox(height: 8),
                          Text(
                            'No matching files in this folder yet. Tap Import to add media into Library.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, color: textSecondary),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    children: [
                      for (final folder in visibleFolders)
                        ListTile(
                          leading: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(Icons.folder_rounded, color: AppTheme.primary, size: 19),
                          ),
                          title: Text(folder.name, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: textPrimary)),
                          subtitle: Text(
                            'Updated ${DateFormat('MMM d').format(folder.updatedAt)}',
                            style: TextStyle(fontSize: 11, color: textSecondary),
                          ),
                          trailing: Icon(Icons.chevron_right_rounded, color: textSecondary),
                          onTap: () => setState(() => _currentFolderId = folder.id),
                        ),
                      for (final item in visibleItems)
                        Builder(
                          builder: (_) {
                            final missingLocal = !kIsWeb &&
                                item.type != VaultItemType.note &&
                                !item.hasCloudCopy &&
                                !item.isUploading &&
                                !item.isCompressing &&
                                !item.isFailed &&
                                (item.localPath == null ||
                                    item.localPath!.isEmpty ||
                                    !File(item.localPath!).existsSync());
                            final canSelect = !item.isFailed && !missingLocal;
                            final checked = canSelect && _selectedIds.contains(item.id);
                            final statusText = missingLocal
                                ? 'Stored on original device only'
                                : item.isUploading
                                    ? 'Uploading · Use now'
                                    : item.isCompressing
                                        ? 'Optimizing in background · Use now'
                                        : item.isFailed
                                            ? 'Failed'
                                            : item.hasCloudCopy
                                                ? 'Cloud · ${item.formatBadgeLabel}'
                                                : 'On Device';
                            final hasLocalImg = !kIsWeb &&
                                item.type == VaultItemType.image &&
                                item.localPath != null &&
                                item.localPath!.isNotEmpty &&
                                File(item.localPath!).existsSync();
                            final hasPreviewThumb = item.type == VaultItemType.image &&
                                item.r2Url != null &&
                                item.r2Url!.isNotEmpty;
                            return ListTile(
                              key: ValueKey('lib_pick_${item.id}'),
                              enabled: canSelect,
                              leading: Container(
                                width: 38,
                                height: 38,
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  color: surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: checked
                                        ? AppTheme.primary
                                        : (missingLocal ? AppTheme.warning.withValues(alpha: 0.5) : border),
                                  ),
                                ),
                                child: hasLocalImg
                                    ? Image.file(
                                        File(item.localPath!),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Icon(_iconFor(item), color: textSecondary, size: 19),
                                      )
                                    : hasPreviewThumb
                                        ? Image.network(
                                            item.r2Url!,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, _, _) => Icon(
                                              _iconFor(item),
                                              color: canSelect ? (checked ? AppTheme.primary : textSecondary) : textSecondary.withValues(alpha: 0.45),
                                              size: 19,
                                            ),
                                          )
                                        : (item.type == VaultItemType.video && !missingLocal && item.localPath != null && VideoThumbnails.isLocalVideo(item.localPath))
                                            ? FutureBuilder<String?>(
                                                future: VideoThumbnails.frameFor(item.localPath!),
                                                builder: (_, snap) {
                                                  final tp = snap.data;
                                                  if (tp != null && File(tp).existsSync()) {
                                                    return Image.file(File(tp), fit: BoxFit.cover);
                                                  }
                                                  return Icon(_iconFor(item), color: canSelect ? (checked ? AppTheme.primary : textSecondary) : textSecondary.withValues(alpha: 0.45), size: 19);
                                                },
                                              )
                                            : Icon(
                                                missingLocal ? Icons.phonelink_erase_rounded : _iconFor(item),
                                                color: canSelect ? (checked ? AppTheme.primary : textSecondary) : textSecondary.withValues(alpha: 0.45),
                                                size: 19,
                                              ),
                              ),
                              title: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13.5,
                                  color: canSelect ? textPrimary : textSecondary,
                                ),
                              ),
                              subtitle: Text(
                                '${item.fileSizeBytes > 0 ? _fmtBytes(item.fileSizeBytes) : (item.type == VaultItemType.note ? "Note" : "0 MB")} · $statusText',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: item.isFailed
                                      ? AppTheme.error
                                      : missingLocal
                                          ? AppTheme.warning
                                          : textSecondary,
                                ),
                              ),
                              trailing: item.isFailed
                                  ? Icon(
                                      Icons.error_outline_rounded,
                                      size: 18,
                                      color: AppTheme.error,
                                    )
                                  : missingLocal
                                      ? Icon(Icons.phonelink_erase_rounded, size: 18, color: AppTheme.warning)
                                      : Icon(
                                          checked
                                              ? (widget.multiSelect ? Icons.check_box_rounded : Icons.radio_button_checked)
                                              : (widget.multiSelect ? Icons.check_box_outline_blank_rounded : Icons.radio_button_off),
                                          color: checked ? AppTheme.primary : textSecondary,
                                        ),
                              onTap: () {
                                if (missingLocal) {
                                  showInfo(
                                    context,
                                    '"${item.name}" is stored on the original device only and is unavailable here.',
                                  );
                                  return;
                                }
                                if (!canSelect) {
                                  showInfo(
                                    context,
                                    item.compressionError ?? 'This file failed processing and cannot be used.',
                                  );
                                  return;
                                }
                                setState(() {
                                  if (!widget.multiSelect) {
                                    _selectedIds
                                      ..clear()
                                      ..add(item.id);
                                  } else if (checked) {
                                    _selectedIds.remove(item.id);
                                  } else if (widget.maxSelection == null || _selectedIds.length < widget.maxSelection!) {
                                    _selectedIds.add(item.id);
                                  }
                                });
                              },
                            );
                          },
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          Builder(
            builder: (_) {
              return ElevatedButton(
                key: const Key('libraryPicker.confirmAddBtn'),
                onPressed: selectedItems.isEmpty ? null : () => Navigator.of(context).pop(selectedItems),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  selectedItems.isEmpty
                      ? 'Select Files to Add'
                      : 'Add ${selectedItems.length} File${selectedItems.length > 1 ? 's' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
              );
            },
          ),
        ],
      ),
    ),
    );
  }
}
