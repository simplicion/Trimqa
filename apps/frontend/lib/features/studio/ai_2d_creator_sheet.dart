import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/native_engine/pro_templates_catalog.dart';
import '../../core/native_engine/scene_2d.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../director/ai_2d_director_service.dart';
import '../projects/project_provider.dart';
import '../studio/studio_drafts_service.dart';

Future<void> showAi2dCreatorSheet(
  BuildContext context, {
  String? projectId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Ai2dCreatorSheet(projectId: projectId),
  );
}

enum Ai2dInputMode { promptOnly, voiceTo2d, editVideo }

class Ai2dCreatorSheet extends ConsumerStatefulWidget {
  const Ai2dCreatorSheet({super.key, this.projectId});
  final String? projectId;

  @override
  ConsumerState<Ai2dCreatorSheet> createState() => _Ai2dCreatorSheetState();
}

class _Ai2dCreatorSheetState extends ConsumerState<Ai2dCreatorSheet> {
  Ai2dInputMode _mode = Ai2dInputMode.promptOnly;
  String? _videoPath;
  String _selectedTemplateId = 'obsidian_minimal';
  String _category = 'All';
  String _query = '';
  String _aspect = '9:16';
  int _durationSec = 16;

  final _searchCtl = TextEditingController();
  final _promptCtl = TextEditingController();

  bool _generating = false;
  String _stage = '';
  double _progress = 0;

  @override
  void dispose() {
    _searchCtl.dispose();
    _promptCtl.dispose();
    super.dispose();
  }

  Future<void> _pickVideo() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickVideo(source: ImageSource.gallery);
      if (picked != null && mounted) {
        setState(() => _videoPath = picked.path);
      }
    } catch (e) {
      if (mounted) showError(context, 'Could not pick video: $e');
    }
  }

  Future<void> _generate() async {
    final prompt = _promptCtl.text.trim();
    if (_mode == Ai2dInputMode.promptOnly && prompt.length < 6) {
      showError(context, 'Describe what 2D visuals or edits you want first.');
      return;
    }
    if (_mode == Ai2dInputMode.editVideo && prompt.length < 6) {
      showError(context, 'Describe how AI should edit this video first.');
      return;
    }
    if (_mode != Ai2dInputMode.promptOnly && (_videoPath == null || _videoPath!.isEmpty)) {
      showError(context, 'Select a video from your gallery first.');
      return;
    }

    setState(() {
      _generating = true;
      _stage = 'Preparing AI 2D Director...';
      _progress = 0.08;
    });

    try {
      final svc = ref.read(ai2dDirectorServiceProvider);
      final projectId = widget.projectId ?? ref.read(activeProjectProvider).valueOrNull?.id;
      final StudioDraft draft;
      switch (_mode) {
        case Ai2dInputMode.promptOnly:
          draft = await svc.createFromPromptOnly(
            prompt: prompt,
            templateId: _selectedTemplateId,
            aspect: _aspect,
            targetDurationSec: _durationSec,
            projectId: projectId,
            onProgress: (s, p) {
              if (mounted) setState(() { _stage = s; _progress = p; });
            },
          );
        case Ai2dInputMode.voiceTo2d:
          draft = await svc.createFull2dFromVideoVoice(
            sourcePath: _videoPath!,
            templateId: _selectedTemplateId,
            prompt: prompt,
            aspect: _aspect,
            projectId: projectId,
            onProgress: (s, p) {
              if (mounted) setState(() { _stage = s; _progress = p; });
            },
          );
        case Ai2dInputMode.editVideo:
          draft = await svc.enhanceUploadedVideo(
            sourcePath: _videoPath!,
            prompt: prompt,
            templateId: _selectedTemplateId,
            projectId: projectId,
            onProgress: (s, p) {
              if (mounted) setState(() { _stage = s; _progress = p; });
            },
          );
      }

      await ref.read(studioDraftsProvider.notifier).save(draft);
      if (!mounted) return;
      Navigator.of(context).pop();
      context.push('/studio/session', extra: {'draft': draft});
    } catch (e) {
      if (!mounted) return;
      setState(() => _generating = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = ProTemplatesCatalog.filter(query: _query, category: _category);
    final selectedTpl = ProTemplatesCatalog.byId(_selectedTemplateId);

    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      minChildSize: 0.55,
      maxChildSize: 0.96,
      expand: false,
      builder: (ctx, scrollCtl) => Container(
        decoration: AppDecorations.sheet(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.sm, AppSpacing.xs),
              child: Column(
                children: [
                  const AppSheetGrabHandle(),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: AppDecorations.iconBadge(AppTheme.primary, radius: 10),
                        child: Icon(Icons.auto_awesome_motion_rounded, color: AppTheme.primary, size: 19),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'AI 2D Video',
                          style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const AppInfoButton(topicId: 'studio_workflow'),
                      IconButton(
                        icon: Icon(Icons.close_rounded, color: AppTheme.textMuted),
                        onPressed: _generating ? null : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(color: AppTheme.border, height: 1),
            Expanded(
              child: ListView(
                controller: scrollCtl,
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.md,
                  MediaQuery.of(ctx).viewInsets.bottom + AppSpacing.xxl,
                ),
                children: [
                  // 3 Modes: Prompt-Only vs Video Voice -> Full 2D vs Edit Video
                  SegmentedButton<Ai2dInputMode>(
                    key: const Key('ai2d.modeSelector'),
                    segments: const [
                      ButtonSegment(
                        value: Ai2dInputMode.promptOnly,
                        icon: Icon(Icons.auto_awesome_rounded, size: 15),
                        label: Text('From Prompt', style: TextStyle(fontSize: 12)),
                      ),
                      ButtonSegment(
                        value: Ai2dInputMode.voiceTo2d,
                        icon: Icon(Icons.graphic_eq_rounded, size: 15),
                        label: Text('Voice → 2D', style: TextStyle(fontSize: 12)),
                      ),
                      ButtonSegment(
                        value: Ai2dInputMode.editVideo,
                        icon: Icon(Icons.video_file_rounded, size: 15),
                        label: Text('Edit Video', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: _generating ? null : (v) => setState(() => _mode = v.first),
                  ),
                  const SizedBox(height: 12),

                  if (_mode != Ai2dInputMode.promptOnly) ...[
                    SectionCard(
                      padding: const EdgeInsets.all(12),
                      onTap: _generating ? null : _pickVideo,
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: AppDecorations.iconBadge(AppTheme.primary, radius: 10),
                            child: Icon(
                              _mode == Ai2dInputMode.voiceTo2d ? Icons.record_voice_over_rounded : Icons.video_library_rounded,
                              color: AppTheme.primary,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _videoPath == null
                                      ? (_mode == Ai2dInputMode.voiceTo2d ? 'Select Video (Voice Only)' : 'Select Source Video')
                                      : _videoPath!.split(RegExp(r'[/\\]')).last,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                                ),
                                Text(
                                  _videoPath == null
                                      ? (_mode == Ai2dInputMode.voiceTo2d
                                          ? 'Extracts voice & builds full 2D animation'
                                          : 'Tap to choose clip from gallery')
                                      : 'Tap to replace video',
                                  style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_mode != Ai2dInputMode.editVideo) ...[
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: const Key('ai2d.aspectDropdown'),
                            initialValue: _aspect,
                            isExpanded: true,
                            dropdownColor: AppTheme.surfaceElevated,
                            decoration: fieldDecoration('Aspect Ratio'),
                            items: const [
                              DropdownMenuItem(value: '9:16', child: Text('9:16 Reel / Short')),
                              DropdownMenuItem(value: '16:9', child: Text('16:9 YouTube')),
                              DropdownMenuItem(value: '1:1', child: Text('1:1 Square')),
                            ],
                            onChanged: _generating ? null : (v) => setState(() => _aspect = v ?? '9:16'),
                          ),
                        ),
                        if (_mode == Ai2dInputMode.promptOnly) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              key: const Key('ai2d.durationDropdown'),
                              initialValue: _durationSec,
                              isExpanded: true,
                              dropdownColor: AppTheme.surfaceElevated,
                              decoration: fieldDecoration('Duration'),
                              items: const [
                                DropdownMenuItem(value: 12, child: Text('12s')),
                                DropdownMenuItem(value: 16, child: Text('16s')),
                                DropdownMenuItem(value: 24, child: Text('24s')),
                                DropdownMenuItem(value: 30, child: Text('30s')),
                              ],
                              onChanged: _generating ? null : (v) => setState(() => _durationSec = v ?? 16),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],

                  // 20 Minimalist Pro Templates (Search + Category Filter + Clean Swatches)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Pro Templates (${ProTemplatesCatalog.templates.length})',
                          style: AppTextStyles.sectionTitle(AppTheme.textPrimary),
                        ),
                      ),
                      Text(
                        selectedTpl.name,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.primary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('ai2d.templateSearch'),
                    controller: _searchCtl,
                    enabled: !_generating,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: fieldDecoration('Search templates', hint: 'Minimal, Cream, Blueprint, SaaS...').copyWith(
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 16),
                              onPressed: () {
                                _searchCtl.clear();
                                setState(() => _query = '');
                              },
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final cat in ProTemplatesCatalog.categories)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(cat),
                              selected: _category == cat,
                              onSelected: _generating ? null : (_) => setState(() => _category = cat),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 112,
                    child: filtered.isEmpty
                        ? Center(
                            child: Text('No matching templates', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                          )
                        : ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) => const SizedBox(width: 8),
                            itemBuilder: (_, idx) {
                              final t = filtered[idx];
                              final selected = t.id == _selectedTemplateId;
                              final bg = parseCssColor2D(t.bg) ?? Colors.black;
                              final surf = parseCssColor2D(t.surface) ?? Colors.black54;
                              final ink = parseCssColor2D(t.ink) ?? Colors.white;
                              final acc = parseCssColor2D(t.accent) ?? AppTheme.primary;
                              return InkWell(
                                key: Key('ai2d.tpl.${t.id}'),
                                borderRadius: AppRadius.mdAll,
                                onTap: _generating ? null : () => setState(() => _selectedTemplateId = t.id),
                                child: Container(
                                  width: 126,
                                  padding: const EdgeInsets.all(8),
                                  decoration: AppDecorations.card(
                                    color: bg,
                                    borderColor: selected ? AppTheme.primary : AppTheme.border,
                                    radius: AppRadius.md,
                                  ).copyWith(
                                    border: Border.all(
                                      color: selected ? AppTheme.primary : AppTheme.border,
                                      width: selected ? 2 : 1,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            width: 14,
                                            height: 14,
                                            decoration: BoxDecoration(color: acc, shape: BoxShape.circle),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Container(
                                              height: 14,
                                              decoration: BoxDecoration(
                                                color: surf,
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const Spacer(),
                                      Text(
                                        t.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 11.5),
                                      ),
                                      Text(
                                        t.category,
                                        maxLines: 1,
                                        style: TextStyle(color: ink.withValues(alpha: 0.68), fontSize: 9.5),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 14),

                  TextField(
                    key: const Key('ai2d.promptField'),
                    controller: _promptCtl,
                    enabled: !_generating,
                    minLines: 3,
                    maxLines: 5,
                    decoration: fieldDecoration(
                      switch (_mode) {
                        Ai2dInputMode.editVideo => 'How should AI edit this video in 2D?',
                        Ai2dInputMode.voiceTo2d => 'Creative focus (optional)',
                        Ai2dInputMode.promptOnly => 'Describe your 2D video',
                      },
                      hint: switch (_mode) {
                        Ai2dInputMode.editVideo =>
                          'Add top split-screen checklist at 4s, animated retention chart, punch zooms & word captions',
                        Ai2dInputMode.voiceTo2d =>
                          'Optional: emphasize data charts & comparisons in sync with the video voice',
                        Ai2dInputMode.promptOnly =>
                          'Explain compounding with animated growth bars, clear takeaways & voiceover',
                      },
                    ),
                  ),

                  if (_generating) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(value: _progress),
                    const SizedBox(height: 6),
                    Text(_stage, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                  ],
                  const SizedBox(height: 16),

                  FilledButton.icon(
                    key: const Key('ai2d.generateBtn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                    ),
                    onPressed: _generating ? null : _generate,
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: Text(_generating ? 'Creating 2D Timeline...' : 'Generate 2D Video'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
