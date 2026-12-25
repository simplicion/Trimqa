import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/ai_command_edit_bar.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../projects/project_provider.dart';

/// Generates a collision-safe local timestamp script filename: `YYYY-MM-DD_HH-mm`,
/// appending `-2`, `-3`, ... if any item in [existingNames] already uses that name.
String generateTeleprompterScriptFilename(
  DateTime localNow,
  Iterable<String> existingNames,
) {
  final y = localNow.year.toString().padLeft(4, '0');
  final m = localNow.month.toString().padLeft(2, '0');
  final d = localNow.day.toString().padLeft(2, '0');
  final hh = localNow.hour.toString().padLeft(2, '0');
  final mm = localNow.minute.toString().padLeft(2, '0');
  final base = '$y-$m-${d}_$hh-$mm';

  final taken = existingNames.map((n) => n.trim().toLowerCase()).toSet();
  if (!taken.contains(base.toLowerCase())) return base;

  var suffix = 2;
  while (taken.contains('$base-$suffix'.toLowerCase())) {
    suffix++;
  }
  return '$base-$suffix';
}

/// Computes spoken word count for [script].
int countTeleprompterWords(String script) {
  final text = script.trim();
  if (text.isEmpty) return 0;
  return text.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).length;
}

/// Computes estimated speaking duration in seconds from [wordCount] and [wordsPerMinute].
int estimateSpeakingSeconds(int wordCount, int wordsPerMinute) {
  if (wordCount <= 0) return 0;
  final clampedWpm = wordsPerMinute.clamp(60, 260);
  return ((wordCount / clampedWpm) * 60).round();
}

/// Opens the simplified Shoot Video script editor before launching the Teleprompter Camera.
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
    useSafeArea: true,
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
  late final TextEditingController _scriptCtl;

  int _wpm = 130;
  bool _wpmInitialized = false;
  static const double _cameraScrollSpeed = 1.2;
  static const double _fontSize = 22.0;
  String? _prevScriptBackup;
  String? _resolvedScriptId;
  String? _resolvedFolderId;

  @override
  void initState() {
    super.initState();
    _resolvedScriptId = widget.existingScriptId;
    _resolvedFolderId = widget.initialFolder?.id;
    _scriptCtl = TextEditingController(text: widget.prefillScript ?? '');

    if (_resolvedFolderId == null && widget.existingScriptId != null) {
      final scriptItem = (ref.read(vaultItemsProvider).valueOrNull ?? const <VaultItem>[])
          .where((i) => i.id == widget.existingScriptId)
          .firstOrNull;
      if (scriptItem?.folderId != null) {
        _resolvedFolderId = scriptItem!.folderId;
      }
    }
  }

  @override
  void dispose() {
    _scriptCtl.dispose();
    super.dispose();
  }

  int get _wordCount => countTeleprompterWords(_scriptCtl.text);
  int get _estReadSeconds => estimateSpeakingSeconds(_wordCount, _wpm);

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData('text/plain');
    if (data?.text != null && mounted) {
      setState(() => _scriptCtl.text = data!.text!);
      showInfo(context, 'Pasted from clipboard');
    }
  }

  void _launchCamera({
    required String? folderId,
    required String? folderName,
  }) {
    final effectiveProjectId = widget.projectId ?? ref.read(activeProjectProvider).valueOrNull?.id;
    final scriptText = _scriptCtl.text.trim();
    final hookText = widget.prefillHook?.trim() ?? '';
    final nav = GoRouter.of(context);
    Navigator.of(context).pop();
    nav.push(
      '/camera',
      extra: {
        'projectId': effectiveProjectId,
        'folderId': folderId,
        'folderName': folderName,
        'script': scriptText,
        'hook': hookText,
        'speed': _cameraScrollSpeed,
        'fontSize': _fontSize,
        'postId': widget.postId,
        'pieceId': widget.pieceId,
      },
    );
  }

  Future<void> _openLaunchActionSheet() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          MediaQuery.of(ctx).padding.bottom + 20,
        ),
        decoration: AppDecorations.sheet(color: AppTheme.surfaceElevated),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppSheetGrabHandle(),
            const SizedBox(height: 14),
            Text(
              'Open Teleprompter Camera',
              style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
            ),
            const SizedBox(height: 6),
            Text(
              'Start recording immediately or save your script to a folder first.',
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('teleprompter.saveOption'),
                    onPressed: () => Navigator.of(ctx).pop('save'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      side: BorderSide(color: AppTheme.border),
                    ),
                    icon: const Icon(Icons.save_outlined, size: 18),
                    label: const Text(
                      'Save',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    key: const Key('teleprompter.skipAndShoot'),
                    onPressed: () => Navigator.of(ctx).pop('skip'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: const Icon(Icons.videocam_rounded, size: 18),
                    label: const Text(
                      'Skip & Shoot',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (!mounted || action == null) return;
    if (action == 'skip') {
      _launchCamera(folderId: _resolvedFolderId, folderName: widget.initialFolder?.name);
      return;
    }
    if (action == 'save') {
      final savedTarget = await showModalBottomSheet<({String? folderId, String? folderName})>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _SaveScriptLocationSheet(
          scriptText: _scriptCtl.text.trim(),
          hookText: widget.prefillHook?.trim() ?? '',
          initialFolderId: _resolvedFolderId,
          existingScriptId: _resolvedScriptId,
          pieceId: widget.pieceId,
        ),
      );
      if (!mounted || savedTarget == null) return;
      _resolvedFolderId = savedTarget.folderId;
      _launchCamera(folderId: savedTarget.folderId, folderName: savedTarget.folderName);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pid = widget.projectId ?? ref.watch(activeProjectProvider).valueOrNull?.id;
    if (!_wpmInitialized && pid != null) {
      final brandWpm = ref.watch(brandVoiceProvider(pid)).valueOrNull?.contentLanguages.video.spokenWpm;
      if (brandWpm != null && brandWpm > 0) {
        _wpm = brandWpm.clamp(80, 220);
        _wpmInitialized = true;
      }
    }

    final wordCount = _wordCount;
    final readSec = _estReadSeconds;

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.55,
      maxChildSize: 0.96,
      builder: (ctx, scroll) => Container(
        decoration: AppDecorations.sheet(color: AppTheme.surfaceElevated),
        child: ListView(
          controller: scroll,
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom + 24,
          ),
          children: [
            const AppSheetGrabHandle(),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Shoot Video',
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
            const SizedBox(height: 10),

            Row(
              children: [
                Icon(Icons.description_rounded, color: AppTheme.accent, size: 18),
                const SizedBox(width: 8),
                Text('Script', style: AppTextStyles.sectionTitle(AppTheme.textPrimary)),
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
            const SizedBox(height: 8),

            // Large single-focus script editor
            TextField(
              key: const Key('teleprompter.scriptInput'),
              controller: _scriptCtl,
              minLines: 10,
              maxLines: 18,
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontSize: 15.5, height: 1.5, color: AppTheme.textPrimary),
              decoration: InputDecoration(
                hintText: 'Write or paste your video script...',
                hintStyle: TextStyle(color: AppTheme.textMuted, fontSize: 13.5),
                contentPadding: const EdgeInsets.all(16),
                filled: true,
                fillColor: AppTheme.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: AppTheme.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: AppTheme.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: AppTheme.primary, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Dynamic word count, speaking duration in seconds, and configurable speaking speed
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(Icons.timer_outlined, size: 16, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$wordCount words · ~$readSec seconds',
                          key: const Key('teleprompter.statsText'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      PopupMenuButton<int>(
                        tooltip: 'Speaking speed (WPM)',
                        onSelected: (wpm) => setState(() => _wpm = wpm),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 100, child: Text('Slow · 100 WPM')),
                          PopupMenuItem(value: 130, child: Text('Normal · 130 WPM')),
                          PopupMenuItem(value: 160, child: Text('Fast · 160 WPM')),
                          PopupMenuItem(value: 190, child: Text('Rapid · 190 WPM')),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$_wpm WPM',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(Icons.arrow_drop_down_rounded, size: 16, color: AppTheme.textSecondary),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            if (_scriptCtl.text.trim().isNotEmpty) ...[
              AiCommandEditBar(
                projectId: widget.projectId,
                contentType: 'video_script',
                hintText: 'Ask AI: "Turn into Hinglish", "Tenglish", "Tighter hook"...',
                getCurrentContent: () => {
                  'script': _scriptCtl.text,
                  'lines': _scriptCtl.text
                      .split(RegExp(r'\n+'))
                      .map((e) => e.trim())
                      .where((e) => e.isNotEmpty)
                      .toList(),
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
              const SizedBox(height: 14),
            ],

            ElevatedButton.icon(
              key: const Key('teleprompter.openCamera'),
              onPressed: _openLaunchActionSheet,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.videocam_rounded, size: 20, color: Colors.white),
              label: const Text(
                'Open Teleprompter Camera',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _SaveLocationMode { defaultLocation, existingFolder, newFolder }

class _SaveScriptLocationSheet extends ConsumerStatefulWidget {
  const _SaveScriptLocationSheet({
    required this.scriptText,
    required this.hookText,
    this.initialFolderId,
    this.existingScriptId,
    this.pieceId,
  });

  final String scriptText;
  final String hookText;
  final String? initialFolderId;
  final String? existingScriptId;
  final String? pieceId;

  @override
  ConsumerState<_SaveScriptLocationSheet> createState() => _SaveScriptLocationSheetState();
}

class _SaveScriptLocationSheetState extends ConsumerState<_SaveScriptLocationSheet> {
  late final TextEditingController _filenameCtl;
  late final TextEditingController _newFolderCtl;
  late _SaveLocationMode _mode;
  String? _selectedFolderId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existingItems = ref.read(vaultItemsProvider).valueOrNull ?? const <VaultItem>[];
    final existingFolders = ref.read(vaultFoldersProvider).valueOrNull ?? const <VaultFolder>[];

    final defaultFilename = generateTeleprompterScriptFilename(
      DateTime.now(),
      existingItems.map((i) => i.name),
    );
    _filenameCtl = TextEditingController(text: defaultFilename);
    _newFolderCtl = TextEditingController();

    if (widget.initialFolderId != null && existingFolders.any((f) => f.id == widget.initialFolderId)) {
      _mode = _SaveLocationMode.existingFolder;
      _selectedFolderId = widget.initialFolderId;
    } else {
      _mode = _SaveLocationMode.defaultLocation;
      _selectedFolderId = existingFolders.firstOrNull?.id;
    }
  }

  @override
  void dispose() {
    _filenameCtl.dispose();
    _newFolderCtl.dispose();
    super.dispose();
  }

  Future<void> _confirmAndSave() async {
    setState(() => _saving = true);
    try {
      final foldersNotifier = ref.read(vaultFoldersProvider.notifier);
      final itemsNotifier = ref.read(vaultItemsProvider.notifier);
      final existingFolders = ref.read(vaultFoldersProvider).valueOrNull ?? const <VaultFolder>[];
      final existingItems = ref.read(vaultItemsProvider).valueOrNull ?? const <VaultItem>[];

      String? targetFolderId;
      String? targetFolderName;

      if (_mode == _SaveLocationMode.newFolder) {
        final name = _newFolderCtl.text.trim();
        if (name.isEmpty) {
          showError(context, 'Enter a folder name.');
          setState(() => _saving = false);
          return;
        }
        final created = await foldersNotifier.createFolder(name: name, colorValue: 0xFF18181B);
        targetFolderId = created.id;
        targetFolderName = created.name;
      } else if (_mode == _SaveLocationMode.existingFolder && _selectedFolderId != null) {
        targetFolderId = _selectedFolderId;
        targetFolderName = existingFolders
            .where((f) => f.id == _selectedFolderId)
            .firstOrNull
            ?.name;
      } else {
        targetFolderId = null;
        targetFolderName = 'Default Library';
      }

      // Compute collision-free filename inside chosen location
      final scopedItems = existingItems.where((i) => i.folderId == targetFolderId).toList();
      final rawName = _filenameCtl.text.trim();
      final desiredName = rawName.isEmpty
          ? generateTeleprompterScriptFilename(DateTime.now(), scopedItems.map((i) => i.name))
          : (scopedItems.any((i) => i.id != widget.existingScriptId && i.name.trim().toLowerCase() == rawName.toLowerCase())
              ? generateTeleprompterScriptFilename(DateTime.now(), scopedItems.map((i) => i.name))
              : rawName);

      final desiredBody = widget.scriptText.isNotEmpty ? widget.scriptText : widget.hookText;

      VaultItem? existing;
      if (widget.existingScriptId != null) {
        existing = existingItems.where((i) => i.id == widget.existingScriptId).firstOrNull;
      }
      if (existing != null) {
        await itemsNotifier.updateItem(existing.copyWith(
          name: desiredName,
          noteContent: desiredBody,
          folderId: targetFolderId,
        ));
      } else {
        await itemsNotifier.addItem(
          folderId: targetFolderId,
          name: desiredName,
          type: VaultItemType.note,
          noteCategory: VaultNoteCategory.script,
          noteContent: desiredBody,
          pieceId: widget.pieceId,
        );
      }

      if (!mounted) return;
      Navigator.of(context).pop((folderId: targetFolderId, folderName: targetFolderName));
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showError(context, 'Could not save script: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingFolders = ref.watch(vaultFoldersProvider).valueOrNull ?? const <VaultFolder>[];

    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20,
      ),
      decoration: AppDecorations.sheet(color: AppTheme.surfaceElevated),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppSheetGrabHandle(),
            const SizedBox(height: 14),
            Text('Save Script', style: AppTextStyles.sheetTitle(AppTheme.textPrimary)),
            const SizedBox(height: 12),
            TextField(
              key: const Key('teleprompter.filenameInput'),
              controller: _filenameCtl,
              style: TextStyle(fontSize: 14, color: AppTheme.textPrimary),
              decoration: fieldDecoration('Filename (YYYY-MM-DD_HH-mm)'),
            ),
            const SizedBox(height: 14),
            Text('Save Location', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
            const SizedBox(height: 8),
            SegmentedButton<_SaveLocationMode>(
              segments: [
                const ButtonSegment(value: _SaveLocationMode.defaultLocation, label: Text('Default')),
                if (existingFolders.isNotEmpty)
                  const ButtonSegment(value: _SaveLocationMode.existingFolder, label: Text('Existing')),
                const ButtonSegment(value: _SaveLocationMode.newFolder, label: Text('New Folder')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 12),
            if (_mode == _SaveLocationMode.existingFolder && existingFolders.isNotEmpty)
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _selectedFolderId ?? existingFolders.first.id,
                dropdownColor: AppTheme.surfaceElevated,
                decoration: fieldDecoration('Choose folder', prefix: const Icon(Icons.folder_rounded, size: 18)),
                items: existingFolders
                    .map((f) => DropdownMenuItem(value: f.id, child: Text(f.name, overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: (v) => setState(() => _selectedFolderId = v),
              )
            else if (_mode == _SaveLocationMode.newFolder)
              TextField(
                key: const Key('teleprompter.newFolderInput'),
                controller: _newFolderCtl,
                style: TextStyle(fontSize: 14, color: AppTheme.textPrimary),
                decoration: fieldDecoration('New folder name', prefix: const Icon(Icons.create_new_folder_rounded, size: 18)),
              )
            else
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.folder_special_outlined, size: 18, color: AppTheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Saves directly to your Library root folder.',
                        style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              key: const Key('teleprompter.confirmSave'),
              onPressed: _saving ? null : _confirmAndSave,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: _saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.check_rounded, color: Colors.white),
              label: Text(
                _saving ? 'Saving...' : 'Save & Open Camera',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
