import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/vault_item.dart';
import '../../library/library_asset_picker_sheet.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'character_studio_sheet.dart';
import 'skills_picker_sheet.dart';

/// Unlimited personal Editing Styles manager & selector.
/// Users can create custom styles with prompt guidelines, reference MP4 videos,
/// default skills, and automatic AI-learned style memory.
class EditingStylesManagerSheet extends ConsumerStatefulWidget {
  const EditingStylesManagerSheet({super.key, this.selectedStyleId});

  final String? selectedStyleId;

  static Future<VideoAgentEditingStyle?> show(BuildContext context, {String? selectedStyleId}) {
    return showModalBottomSheet<VideoAgentEditingStyle>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => EditingStylesManagerSheet(selectedStyleId: selectedStyleId),
    );
  }

  @override
  ConsumerState<EditingStylesManagerSheet> createState() => _EditingStylesManagerSheetState();
}

class _EditingStylesManagerSheetState extends ConsumerState<EditingStylesManagerSheet> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final asyncStyles = ref.watch(optimisticVideoStylesProvider);
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      padding: EdgeInsets.fromLTRB(20, 14, 20, MediaQuery.of(context).padding.bottom + 18),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.palette_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'My Editing Styles & References',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, color: textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          Text(
            'Create unlimited custom styles with prompt guidelines & reference MP4 videos.',
            style: TextStyle(fontSize: 12, color: textSecondary),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('editingStyle.openCharactersBtn'),
            onPressed: () => CharacterStudioSheet.show(context, selectionEnabled: false),
            icon: const Icon(Icons.face_retouching_natural_rounded, size: 17),
            label: const Text('Build & Edit Speaking Characters'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.primary,
              side: BorderSide(color: AppTheme.primary.withValues(alpha: 0.45)),
              minimumSize: const Size(double.infinity, 40),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _search = v.trim().toLowerCase()),
                  style: TextStyle(color: textPrimary, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Search my styles...',
                    hintStyle: TextStyle(color: textSecondary),
                    prefixIcon: Icon(Icons.search_rounded, color: textSecondary, size: 19),
                    filled: true,
                    fillColor: surface,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: () async {
                  final created = await EditingStyleEditorSheet.show(context);
                  if (created != null) {
                    ref.invalidate(videoAgentStylesProvider);
                  }
                },
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New Style'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: asyncStyles.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Text('Could not load editing styles: $err', style: TextStyle(color: textSecondary)),
              ),
              data: (styles) {
                final filtered = _search.isEmpty
                    ? styles
                    : styles
                        .where((s) => '${s.name} ${s.description ?? ""} ${s.guidelinesPrompt}'
                            .toLowerCase()
                            .contains(_search))
                        .toList();

                if (filtered.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 36),
                          const SizedBox(height: 10),
                          Text(
                            'No custom editing styles yet',
                            style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Tap "New Style" to upload reference MP4 videos and save your editing instructions.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: textSecondary, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final s = filtered[idx];
                    final isSelected = s.id == widget.selectedStyleId;
                    return InkWell(
                      onTap: () => Navigator.of(context).pop(s),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSelected ? AppTheme.primary : border,
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.name,
                                    style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 14.5),
                                  ),
                                ),
                                if (s.isDefault)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppTheme.success.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text('Default', style: TextStyle(color: AppTheme.success, fontSize: 10.5)),
                                  ),
                                IconButton(
                                  icon: Icon(Icons.edit_outlined, size: 18, color: textSecondary),
                                  tooltip: 'Edit style',
                                  onPressed: () async {
                                    final updated = await EditingStyleEditorSheet.show(context, existing: s);
                                    if (updated != null) ref.invalidate(videoAgentStylesProvider);
                                  },
                                ),
                                IconButton(
                                  icon: Icon(Icons.delete_outline_rounded, size: 18, color: AppTheme.error),
                                  tooltip: 'Delete style',
                                  onPressed: ref.watch(isActionInFlightProvider('video_style:delete:${s.id}'))
                                      ? null
                                      : () async {
                                          await ref.read(inFlightActionsProvider.notifier).runExclusive(
                                            'video_style:delete:${s.id}',
                                            () async {
                                              final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
                                              final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
                                              final overlay = ref.read(
                                                optimisticVideoStylesOverlayForProjectProvider(projectKey).notifier,
                                              );
                                              final epoch = overlay.markDeleted(s.id);
                                              try {
                                                await ref.read(videoAgentApiProvider).deleteStyle(
                                                      s.id,
                                                      projectId: effectiveProjectId,
                                                    );
                                                overlay.commitSuccess(s.id, epoch);
                                                ref.invalidate(videoAgentStylesProvider);
                                              } catch (e) {
                                                overlay.rollback(s.id, epoch);
                                                showGlobalError('Could not delete style: ${errorText(e)}');
                                              }
                                            },
                                          );
                                        },
                                ),
                              ],
                            ),
                            Text(
                              s.guidelinesPrompt,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textSecondary, fontSize: 12),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                _MiniBadge(
                                  icon: Icons.video_library_rounded,
                                  label: '${s.referenceAssets.length} ref files',
                                  color: textSecondary,
                                ),
                                _MiniBadge(
                                  icon: Icons.repeat_rounded,
                                  label: '${s.usageCount} uses',
                                  color: textSecondary,
                                ),
                                if (s.learnedNotesMd != null && s.learnedNotesMd!.isNotEmpty)
                                  _MiniBadge(
                                    icon: Icons.psychology_rounded,
                                    label: 'Memory learned',
                                    color: AppTheme.primary,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: color, fontSize: 11)),
      ],
    );
  }
}

/// Modal editor to create or edit an Editing Style with MP4 reference uploads + guidelines + default skills.
class EditingStyleEditorSheet extends ConsumerStatefulWidget {
  const EditingStyleEditorSheet({super.key, this.existing});
  final VideoAgentEditingStyle? existing;

  static Future<VideoAgentEditingStyle?> show(BuildContext context, {VideoAgentEditingStyle? existing}) {
    return showModalBottomSheet<VideoAgentEditingStyle>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => EditingStyleEditorSheet(existing: existing),
    );
  }

  @override
  ConsumerState<EditingStyleEditorSheet> createState() => _EditingStyleEditorSheetState();
}

class _EditingStyleEditorSheetState extends ConsumerState<EditingStyleEditorSheet> {
  late final TextEditingController _nameCtl;
  late final TextEditingController _guidelinesCtl;
  late final List<UploadedVideoAsset> _refs;
  late Set<String> _skillIds;
  late bool _isDefault;
  bool _uploading = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtl = TextEditingController(text: e?.name ?? '');
    _guidelinesCtl = TextEditingController(text: e?.guidelinesPrompt ?? '');
    _refs = List<UploadedVideoAsset>.from(e?.referenceAssets ?? const []);
    _skillIds = Set<String>.from(e?.defaultSkillIds ?? const []);
    _isDefault = e?.isDefault ?? false;
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _guidelinesCtl.dispose();
    super.dispose();
  }

  Future<void> _pickReferences() async {
    if (_refs.length >= 6) {
      setState(() => _error = 'Max 6 reference files per editing style.');
      return;
    }
    final picked = await LibraryAssetPickerSheet.show(
      context,
      allowedTypes: const {VaultItemType.video, VaultItemType.image, VaultItemType.audio},
      multiSelect: true,
      title: 'Select Reference Assets',
    );
    if (!mounted || picked == null || picked.isEmpty) return;

    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      for (final item in picked) {
        if (_refs.length >= 6) break;
        if (item.r2Key != null && item.r2Key!.isNotEmpty && item.r2Url != null && item.r2Url!.isNotEmpty) {
          if (mounted) {
            setState(() => _refs.add(UploadedVideoAsset(
                  key: item.r2Key!,
                  url: item.r2Url!,
                  category: item.type.name,
                  filename: item.name,
                  mimeType: item.mimeType ?? (item.type == VaultItemType.video ? 'video/mp4' : 'image/jpeg'),
                  sizeBytes: item.fileSizeBytes > 0 ? item.fileSizeBytes : 1024,
                )));
          }
          continue;
        }
        final path = item.localPath;
        if (path != null && path.isNotEmpty && await File(path).exists()) {
          final uploaded = await ref.read(videoAgentApiProvider).uploadAttachment(
                filePath: path,
                filename: item.name,
              );
          if (mounted) setState(() => _refs.add(uploaded));
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    final name = _nameCtl.text.trim();
    final guidelines = _guidelinesCtl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a style name (min 2 chars).');
      return;
    }
    if (guidelines.length < 8) {
      setState(() => _error = 'Describe the editing guidelines (colors, cuts, captions, vibe).');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final api = ref.read(videoAgentApiProvider);
      final effectiveProjectId = ref.read(activeVideoAgentProjectIdProvider);
      final saved = widget.existing == null
          ? await api.createStyle(
              name: name,
              guidelinesPrompt: guidelines,
              referenceAssets: _refs,
              defaultSkillIds: _skillIds.toList(),
              isDefault: _isDefault,
              projectId: effectiveProjectId,
            )
          : await api.updateStyle(
              styleId: widget.existing!.id,
              name: name,
              guidelinesPrompt: guidelines,
              referenceAssets: _refs,
              defaultSkillIds: _skillIds.toList(),
              isDefault: _isDefault,
              projectId: effectiveProjectId,
            );
      if (mounted) Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final learned = widget.existing?.learnedNotesMd;
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 24,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.auto_fix_high_rounded, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.existing == null ? 'Create Editing Style' : 'Edit Style Profile',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: textSecondary),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Style Name', style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            TextField(
              controller: _nameCtl,
              style: TextStyle(color: textPrimary),
              decoration: InputDecoration(
                hintText: 'e.g. Clean White & Orange Studio / Fast Reels',
                hintStyle: TextStyle(color: textSecondary, fontSize: 12.5),
                filled: true,
                fillColor: surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              ),
            ),
            const SizedBox(height: 12),
            Text('Editing Guidelines & Rules', style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            TextField(
              controller: _guidelinesCtl,
              maxLines: 4,
              style: TextStyle(color: textPrimary, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Describe typography, hex colors, caption placement, cut speed, SVG motion overlays, audio feel...',
                hintStyle: TextStyle(color: textSecondary, fontSize: 12),
                filled: true,
                fillColor: surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.video_library_rounded, size: 17, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Reference Media (${_refs.length}/6)',
                          style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: (_uploading || _saving || _refs.length >= 6) ? null : _pickReferences,
                        icon: _uploading
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.add_rounded, size: 17),
                        label: Text(_uploading ? 'Uploading…' : 'Add MP4 / Image', style: const TextStyle(fontSize: 12)),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.primary,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        ),
                      ),
                    ],
                  ),
                  if (_refs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Optional: attach up to 6 reference clips or screenshots to match pacing and look.',
                        style: TextStyle(color: textSecondary, fontSize: 11.5),
                      ),
                    )
                  else ...[
                    const SizedBox(height: 8),
                    for (var i = 0; i < _refs.length; i++) ...[
                      if (i > 0) Divider(height: 10, color: border),
                      Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              _refs[i].category == 'video'
                                  ? Icons.videocam_rounded
                                  : Icons.image_rounded,
                              size: 16,
                              color: AppTheme.primary,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _refs[i].filename.isNotEmpty ? _refs[i].filename : 'Reference ${i + 1}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  '${_refs[i].category.toUpperCase()} · ${(_refs[i].sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
                                  style: TextStyle(color: textSecondary, fontSize: 10.5),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(Icons.close_rounded, size: 17, color: textSecondary),
                            onPressed: () => setState(() => _refs.removeAt(i)),
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            InkWell(
              onTap: () async {
                final picked = await SkillsPickerSheet.show(context, initialSelectedIds: _skillIds);
                if (picked != null && mounted) setState(() => _skillIds = picked);
              },
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.auto_stories_rounded, size: 18, color: AppTheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Linked Skills',
                        style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      _skillIds.isEmpty ? 'Optional' : '${_skillIds.length} selected',
                      style: TextStyle(color: textSecondary, fontSize: 12),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 18, color: textSecondary),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            InkWell(
              onTap: () => CharacterStudioSheet.show(context, selectionEnabled: false),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.face_retouching_natural_rounded, size: 18, color: AppTheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Speaking Characters',
                        style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      'Create / Edit',
                      style: TextStyle(color: textSecondary, fontSize: 12),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right_rounded, size: 18, color: textSecondary),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            SwitchListTile(
              value: _isDefault,
              onChanged: (v) => setState(() => _isDefault = v),
              contentPadding: EdgeInsets.zero,
              activeTrackColor: AppTheme.primary,
              title: Text('Use as default editing style', style: TextStyle(color: textPrimary, fontSize: 13)),
            ),
            if (learned != null && learned.isNotEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.psychology_rounded, size: 15, color: AppTheme.primary),
                        const SizedBox(width: 6),
                        Text(
                          'Style Memory',
                          style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      learned,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: textSecondary, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_error != null) ...[
              Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_rounded),
                label: Text(_saving ? 'Saving Style...' : 'Save Editing Style'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
