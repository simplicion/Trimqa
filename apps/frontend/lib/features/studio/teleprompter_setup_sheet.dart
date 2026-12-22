import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/ai_command_edit_bar.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../projects/project_provider.dart';

/// Shows the dedicated Teleprompter & Library Folder setup sheet before shooting.
Future<void> showTeleprompterSetupSheet(
  BuildContext context, {
  String? projectId,
  VaultFolder? initialFolder,
  String? prefillScript,
  String? prefillHook,
  String? postId,
  String? pieceId,
  String? existingScriptId,
}) {
  return showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => TeleprompterSetupSheet(
      projectId: projectId,
      initialFolder: initialFolder,
      prefillScript: prefillScript,
      prefillHook: prefillHook,
      postId: postId,
      pieceId: pieceId,
      existingScriptId: existingScriptId,
    ),
  );
}

class TeleprompterSetupSheet extends ConsumerStatefulWidget {
  const TeleprompterSetupSheet({
    super.key,
    this.projectId,
    this.initialFolder,
    this.prefillScript,
    this.prefillHook,
    this.postId,
    this.pieceId,
    this.existingScriptId,
  });

  final String? projectId;
  final VaultFolder? initialFolder;
  final String? prefillScript;
  final String? prefillHook;
  final String? postId;
  final String? pieceId;
  final String? existingScriptId;

  @override
  ConsumerState<TeleprompterSetupSheet> createState() => _TeleprompterSetupSheetState();
}

class _TeleprompterSetupSheetState extends ConsumerState<TeleprompterSetupSheet> {
  late final TextEditingController _folderNameCtl;
  late final TextEditingController _scriptCtl;

  bool _createNewFolder = true;
  String? _selectedFolderId;
  String? _resolvedScriptId;
  String? _resolvedFolderId;
  static const int _monochromeFolderColor = 0xFF18181B;
  static const double _speed = 1.2;
  static const double _fontSize = 22.0;
  bool _saving = false;
  String? _prevScriptBackup;

  @override
  void initState() {
    super.initState();
    _resolvedScriptId = widget.existingScriptId;
    final nowFormatted = DateFormat('MMM d, h:mm a').format(DateTime.now());
    _folderNameCtl = TextEditingController(
      text: widget.initialFolder?.name ?? 'Take Shoot · $nowFormatted',
    );
    _scriptCtl = TextEditingController(text: widget.prefillScript ?? '');

    if (widget.initialFolder != null) {
      _createNewFolder = false;
      _selectedFolderId = widget.initialFolder!.id;
      _resolvedFolderId = widget.initialFolder!.id;
    } else if (widget.existingScriptId != null) {
      final scriptItem = (ref.read(vaultItemsProvider).valueOrNull ?? const <VaultItem>[])
          .where((i) => i.id == widget.existingScriptId)
          .firstOrNull;
      if (scriptItem?.folderId != null) {
        _createNewFolder = false;
        _selectedFolderId = scriptItem!.folderId;
        _resolvedFolderId = scriptItem.folderId;
      }
    }
  }

  @override
  void dispose() {
    _folderNameCtl.dispose();
    _scriptCtl.dispose();
    super.dispose();
  }

  int get _wordCount {
    final text = _scriptCtl.text.trim();
    if (text.isEmpty) return 0;
    return text.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).length;
  }

  int get _estReadSeconds {
    final words = _wordCount;
    if (words == 0) return 0;
    final pid = widget.projectId ?? ref.read(activeProjectProvider).valueOrNull?.id;
    final langWpm = pid != null ? ref.read(brandVoiceProvider(pid)).valueOrNull?.contentLanguages.video.spokenWpm : null;
    final wpm = (langWpm ?? 130).clamp(80, 200);
    final baseSeconds = (words / wpm) * 60;
    return (baseSeconds / _speed).round();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    if (data?.text != null && mounted) {
      setState(() {
        _scriptCtl.text = data!.text!;
      });
      showInfo(context, 'Pasted from clipboard');
    }
  }

  Future<void> _startShooting() async {
    final effectiveProjectId = widget.projectId ?? ref.read(activeProjectProvider).valueOrNull?.id;
    final scriptText = _scriptCtl.text.trim();
    final hookText = widget.prefillHook?.trim() ?? '';

    setState(() => _saving = true);

    String targetFolderId = '';
    String targetFolderName = '';

    try {
      final foldersNotifier = ref.read(vaultFoldersProvider.notifier);
      final itemsNotifier = ref.read(vaultItemsProvider.notifier);

      if (_createNewFolder || _selectedFolderId == null) {
        final existingFolders = ref.read(vaultFoldersProvider).valueOrNull ?? const <VaultFolder>[];
        if (_resolvedFolderId != null) {
          final already = existingFolders.where((f) => f.id == _resolvedFolderId).firstOrNull;
          if (already != null) {
            targetFolderId = already.id;
            targetFolderName = already.name;
          }
        }
        if (targetFolderId.isEmpty) {
          final folderName = _folderNameCtl.text.trim().isEmpty
              ? 'Shoot · ${DateFormat('MMM d').format(DateTime.now())}'
              : _folderNameCtl.text.trim();
          final normalized = VaultFoldersNotifier.normalizeFolderName(folderName);
          final sameName = existingFolders
              .where((f) => f.name.trim().toLowerCase() == normalized.toLowerCase())
              .firstOrNull;
          if (sameName != null && widget.pieceId != null) {
            targetFolderId = sameName.id;
            targetFolderName = sameName.name;
          } else {
            final created = await foldersNotifier.createFolder(
              name: folderName,
              colorValue: _monochromeFolderColor,
            );
            targetFolderId = created.id;
            targetFolderName = created.name;
          }
          _resolvedFolderId = targetFolderId;
          _createNewFolder = false;
          _selectedFolderId = targetFolderId;
        }
      } else {
        targetFolderId = _selectedFolderId!;
        final existing = ref
            .read(vaultFoldersProvider)
            .valueOrNull
            ?.where((f) => f.id == targetFolderId)
            .firstOrNull;
        targetFolderName = existing?.name ?? 'Folder';
      }

      // Reuse or update an existing script in place instead of creating duplicate files on re-shoot.
      if (scriptText.isNotEmpty || hookText.isNotEmpty) {
        final desiredName = hookText.isNotEmpty ? hookText : '$targetFolderName Script';
        final desiredBody = scriptText.isNotEmpty ? scriptText : hookText;
        final existingItems = ref.read(vaultItemsProvider).valueOrNull ?? const <VaultItem>[];
        final scriptLookupId = _resolvedScriptId ?? widget.existingScriptId;

        VaultItem? matched;
        if (scriptLookupId != null) {
          matched = existingItems.where((i) => i.id == scriptLookupId).firstOrNull;
        }
        matched ??= existingItems
            .where((i) =>
                i.type == VaultItemType.note &&
                i.folderId == targetFolderId &&
                ((i.noteContent?.trim() ?? '') == desiredBody ||
                    i.name.trim().toLowerCase() == desiredName.trim().toLowerCase() ||
                    (widget.pieceId != null && i.pieceId == widget.pieceId)))
            .firstOrNull;

        if (matched != null) {
          _resolvedScriptId = matched.id;
          final nextFolderId = matched.folderId ?? targetFolderId;
          if (matched.name != desiredName ||
              (matched.noteContent ?? '').trim() != desiredBody ||
              matched.folderId != nextFolderId) {
            await itemsNotifier.updateItem(matched.copyWith(
              name: desiredName,
              noteContent: desiredBody,
              folderId: nextFolderId,
            ));
          }
        } else {
          final created = await itemsNotifier.addItem(
            folderId: targetFolderId,
            name: desiredName,
            type: VaultItemType.note,
            noteCategory: VaultNoteCategory.script,
            noteContent: desiredBody,
            pieceId: widget.pieceId,
          );
          _resolvedScriptId = created.id;
        }
      }

      if (!mounted) return;
      Navigator.of(context).pop();

      // Launch the Teleprompter Camera with complete context
      context.push(
        '/camera',
        extra: {
          'projectId': effectiveProjectId,
          'folderId': targetFolderId,
          'folderName': targetFolderName,
          'script': scriptText,
          'hook': hookText,
          'speed': _speed,
          'fontSize': _fontSize,
          'postId': widget.postId,
          'pieceId': widget.pieceId,
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showError(context, 'Could not set up shoot folder: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingFolders = ref.watch(vaultFoldersProvider).valueOrNull ?? [];
    final wordCount = _wordCount;
    final readSec = _estReadSeconds;

    return DraggableScrollableSheet(
      initialChildSize: 0.76,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => Container(
        decoration: AppDecorations.sheet(color: AppTheme.surfaceElevated),
        child: ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            // Grab handle
            const AppSheetGrabHandle(),
            const SizedBox(height: 16),

            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Teleprompter Camera',
                          style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const AppInfoButton(topicId: 'teleprompter_workflow'),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 20, color: AppTheme.textMuted),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Divider(color: AppTheme.border, height: 1),
            const SizedBox(height: 16),

            AppSectionTitleBar(
              title: 'Folder',
              uppercase: false,
            ),
            const SizedBox(height: 8),

            if (existingFolders.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: const Center(
                          child: Text('New Folder', maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        selected: _createNewFolder,
                        onSelected: (_) => setState(() => _createNewFolder = true),
                        selectedColor: AppTheme.primary.withValues(alpha: 0.2),
                        labelStyle: TextStyle(
                          fontSize: 13,
                          color: _createNewFolder ? AppTheme.primary : AppTheme.textSecondary,
                          fontWeight: _createNewFolder ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChoiceChip(
                        label: const Center(
                          child: Text('Existing Folder', maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        selected: !_createNewFolder,
                        onSelected: (_) => setState(() {
                          _createNewFolder = false;
                          _selectedFolderId ??= existingFolders.first.id;
                        }),
                        selectedColor: AppTheme.primary.withValues(alpha: 0.2),
                        labelStyle: TextStyle(
                          fontSize: 13,
                          color: !_createNewFolder ? AppTheme.primary : AppTheme.textSecondary,
                          fontWeight: !_createNewFolder ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            if (_createNewFolder) ...[
              TextField(
                controller: _folderNameCtl,
                style: TextStyle(fontSize: 14, color: AppTheme.textPrimary),
                decoration: fieldDecoration(
                  'Folder name',
                  prefix: const Icon(Icons.create_new_folder_rounded, size: 18),
                ),
              ),
            ] else ...[
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _selectedFolderId ?? existingFolders.first.id,
                decoration: fieldDecoration('Select folder', prefix: const Icon(Icons.folder_rounded, size: 18)),
                dropdownColor: AppTheme.surfaceElevated,
                items: existingFolders
                    .map((f) => DropdownMenuItem(
                          value: f.id,
                          child: Row(
                            children: [
                              Icon(Icons.folder_rounded, color: AppTheme.textPrimary, size: 18),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  f.name,
                                  style: const TextStyle(fontSize: 14),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ))
                    .toList(),
                onChanged: (id) => setState(() => _selectedFolderId = id),
              ),
            ],

            const SizedBox(height: 18),

            // ── SECTION 2: Script ──
            Row(
              children: [
                Icon(Icons.description_rounded, color: AppTheme.accent, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Script',
                  style: AppTextStyles.sectionTitle(AppTheme.textPrimary),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _pasteFromClipboard,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: Size.zero,
                  ),
                  icon: const Icon(Icons.content_paste_rounded, size: 14),
                  label: const Text('Paste', style: TextStyle(fontSize: 12)),
                ),
                if (_scriptCtl.text.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _scriptCtl.clear()),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      minimumSize: Size.zero,
                    ),
                    child: Text('Clear', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                  ),
              ],
            ),
            const SizedBox(height: 10),

            TextField(
              controller: _scriptCtl,
              minLines: 8,
              maxLines: 16,
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontSize: 15, height: 1.5, color: AppTheme.textPrimary),
              decoration: InputDecoration(
                hintText: 'Enter teleprompter script...',
                hintStyle: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                contentPadding: const EdgeInsets.all(16),
                filled: true,
                fillColor: AppTheme.surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppTheme.border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppTheme.border)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppTheme.primary, width: 1.5)),
              ),
            ),
            const SizedBox(height: 8),

            // Word count & read time indicator
            Row(
              children: [
                Icon(Icons.timer_outlined, size: 14, color: AppTheme.textMuted),
                const SizedBox(width: 4),
                Text(
                  '$wordCount words · ~$readSec seconds',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_scriptCtl.text.trim().isNotEmpty)
              AiCommandEditBar(
                projectId: widget.projectId,
                contentType: 'video_script',
                hintText: 'Ask AI: "Turn into Hinglish", "Tenglish", "Tighter hook"...',
                getCurrentContent: () => {
                  'title': _folderNameCtl.text.trim(),
                  'script': _scriptCtl.text,
                  'lines': _scriptCtl.text.split(RegExp(r'\n+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
                },
                canUndo: _prevScriptBackup != null,
                onUndo: () {
                  if (_prevScriptBackup != null) {
                    setState(() {
                      _scriptCtl.text = _prevScriptBackup!;
                      _prevScriptBackup = null;
                    });
                  }
                },
                onTransformed: (updated, _) {
                  final nextScript = updated['script']?.toString().trim();
                  if (nextScript != null && nextScript.isNotEmpty) {
                    setState(() {
                      _prevScriptBackup = _scriptCtl.text;
                      _scriptCtl.text = nextScript;
                    });
                  }
                },
              ),
            const SizedBox(height: 20),

            // ── ACTION BUTTON: Launch Teleprompter Camera ──
            ElevatedButton.icon(
              onPressed: _saving ? null : _startShooting,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.videocam_rounded, size: 20, color: Colors.white),
              label: Text(
                _saving ? 'Preparing Folder...' : 'Open Teleprompter Camera',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
