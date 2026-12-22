import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/ai/local_script_generator.dart';
import '../../core/native_engine/pro_templates_catalog.dart';
import '../../core/native_engine/scene_2d.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../director/ai_2d_director_service.dart';
import '../projects/project_provider.dart';
import '../studio/studio_drafts_service.dart';
import 'brand_episode_recipes_store.dart';
import 'caption_catalog.dart';

Future<void> showAi2dCreatorSheet(
  BuildContext context, {
  String? projectId,
  String? initialPrompt,
  String? initialScript,
  String? initialTemplateId,
  List<Scene2D> initialScenes = const [],
  void Function(StudioDraft draft)? onDraftCreated,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Ai2dCreatorSheet(
      projectId: projectId,
      initialPrompt: initialPrompt,
      initialScript: initialScript,
      initialTemplateId: initialTemplateId,
      initialScenes: initialScenes,
      onDraftCreated: onDraftCreated,
    ),
  );
}

enum Ai2dInputMode { promptOnly, voiceTo2d, editVideo }

class Ai2dCreatorSheet extends ConsumerStatefulWidget {
  const Ai2dCreatorSheet({
    super.key,
    this.projectId,
    this.initialPrompt,
    this.initialScript,
    this.initialTemplateId,
    this.initialScenes = const [],
    this.onDraftCreated,
  });
  final String? projectId;
  final String? initialPrompt;
  final String? initialScript;
  final String? initialTemplateId;
  final List<Scene2D> initialScenes;
  final void Function(StudioDraft draft)? onDraftCreated;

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
  String _recipeCaptionTemplateId = 'SPOTLIGHT_WORD';
  String _recipeStyleNotes = '';
  List<BrandEpisodeRecipe> _recipes = BrandEpisodeRecipesStore.starterRecipes;

  final _searchCtl = TextEditingController();
  final _promptCtl = TextEditingController();
  final _scriptCtl = TextEditingController();
  bool _showScriptEditor = false;
  bool _draftingScript = false;
  String? _draftTitle;
  String? _draftHook;

  bool _generating = false;
  String _stage = '';
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialPrompt != null && widget.initialPrompt!.trim().isNotEmpty) {
      _promptCtl.text = widget.initialPrompt!.trim();
    }
    if (widget.initialScript != null && widget.initialScript!.trim().isNotEmpty) {
      _scriptCtl.text = widget.initialScript!.trim();
      _showScriptEditor = true;
    }
    if (widget.initialTemplateId != null &&
        ProTemplatesCatalog.templates.any((t) => t.id == widget.initialTemplateId)) {
      _selectedTemplateId = widget.initialTemplateId!;
    }
    _loadRecipes();
  }

  Future<void> _loadRecipes() async {
    final loaded = await BrandEpisodeRecipesStore.load();
    if (mounted) setState(() => _recipes = loaded);
  }

  void _applyRecipe(BrandEpisodeRecipe r) {
    final validTpl = ProTemplatesCatalog.templates.any((t) => t.id == r.templateId)
        ? r.templateId
        : _selectedTemplateId;
    final validMode = switch (r.mode) {
      'voiceTo2d' => Ai2dInputMode.voiceTo2d,
      'editVideo' => Ai2dInputMode.editVideo,
      _ => Ai2dInputMode.promptOnly,
    };
    const allowedDurs = [12, 16, 24, 30, 45, 60, 90, 120, 180];
    final snappedDur = allowedDurs.reduce(
      (a, b) => (a - r.durationSec).abs() <= (b - r.durationSec).abs() ? a : b,
    );
    setState(() {
      _mode = validMode;
      _selectedTemplateId = validTpl;
      _aspect = r.aspect;
      _durationSec = snappedDur;
      _recipeCaptionTemplateId = CaptionCatalog.byId(r.captionTemplateId)?.id ?? 'SPOTLIGHT_WORD';
      _recipeStyleNotes = r.promptStyle;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Loaded recipe "${r.name}" (${r.aspect}, ${snappedDur}s).')),
    );
  }

  Future<void> _saveCurrentAsRecipe() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _RecipeTextDialog(
        title: 'Save Episode Recipe',
        label: 'Recipe name',
        hint: 'e.g. Weekly Tech Myth 30s',
        actionLabel: 'Save',
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final recipe = BrandEpisodeRecipe(
      id: 'recipe_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      templateId: _selectedTemplateId,
      aspect: _aspect,
      durationSec: _durationSec,
      mode: _mode.name,
      promptStyle: _recipeStyleNotes.isNotEmpty ? _recipeStyleNotes : _promptCtl.text.trim(),
      captionTemplateId: _recipeCaptionTemplateId,
    );
    final updated = await BrandEpisodeRecipesStore.save(recipe);
    if (!mounted) return;
    setState(() => _recipes = updated);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved recipe "$name".')));
  }

  Future<void> _importRecipeJson() async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _RecipeTextDialog(
        title: 'Import Recipe JSON',
        hint: '{"name":"...","templateId":"obsidian_minimal","aspect":"9:16","durationSec":30}',
        actionLabel: 'Import',
        minLines: 4,
        maxLines: 8,
      ),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    final parsed = BrandEpisodeRecipesStore.parseImportJson(raw);
    if (parsed == null) {
      showError(context, 'Invalid recipe JSON. Include at least "name" and "templateId".');
      return;
    }
    final updated = await BrandEpisodeRecipesStore.save(parsed);
    if (!mounted) return;
    setState(() => _recipes = updated);
    _applyRecipe(parsed);
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    _promptCtl.dispose();
    _scriptCtl.dispose();
    super.dispose();
  }

  Future<void> _draftScriptWithAi() async {
    final topic = _promptCtl.text.trim();
    if (topic.length < 6) {
      showError(context, 'Enter your topic or prompt first.');
      return;
    }
    setState(() => _draftingScript = true);
    try {
      final router = ref.read(aiInferenceRouterProvider);
      final gen = LocalScriptGenerator(router);
      final out = await gen.generateTopicScript(
        topic: topic,
        durationSec: _durationSec,
        platforms: _aspect == '16:9' ? const ['youtube', 'linkedin'] : const ['instagram', 'youtube'],
      );
      final piece = out.job.piece;
      final rawBrief = piece?.videoScriptOrHooks.trim() ?? '';
      final brief = rawBrief.isNotEmpty
          ? (jsonDecode(rawBrief) as Map).cast<String, dynamic>()
          : <String, dynamic>{};
      final prod = brief['productionScript'];
      final scenes = prod is Map ? (prod['scenes'] as List? ?? const []) : const [];
      final lines = [
        for (final s in scenes)
          if (s is Map && (s['spokenLine']?.toString().trim().isNotEmpty ?? false))
            s['spokenLine'].toString().trim(),
      ];
      if (!mounted) return;
      setState(() {
        _draftTitle = piece?.headline;
        _draftHook = brief['spokenHook']?.toString();
        _scriptCtl.text = lines.join('\n\n');
        _showScriptEditor = true;
        _draftingScript = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _draftingScript = false);
      showError(context, 'Script generation failed: $e');
    }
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
    final rawPrompt = _promptCtl.text.trim();
    final prompt = _recipeStyleNotes.isNotEmpty && rawPrompt.isNotEmpty && !rawPrompt.contains(_recipeStyleNotes)
        ? '$rawPrompt\nStyle directive: $_recipeStyleNotes'
        : rawPrompt;
    if (_mode == Ai2dInputMode.promptOnly && rawPrompt.length < 6) {
      showError(context, 'Describe what 2D visuals or edits you want first.');
      return;
    }
    if (_mode == Ai2dInputMode.editVideo && rawPrompt.length < 6) {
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
          final manualLines = _scriptCtl.text
              .split(RegExp(r'\n+'))
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList();
          draft = await svc.createFromPromptOnly(
            prompt: prompt,
            templateId: _selectedTemplateId,
            aspect: _aspect,
            targetDurationSec: _durationSec,
            scriptLines: manualLines,
            precomputedScenes: _selectedTemplateId == widget.initialTemplateId ? widget.initialScenes : const [],
            titleOverride: _draftTitle,
            hookOverride: _draftHook,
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
      widget.onDraftCreated?.call(draft);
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
                                DropdownMenuItem(value: 45, child: Text('45s')),
                                DropdownMenuItem(value: 60, child: Text('60s (1m)')),
                                DropdownMenuItem(value: 90, child: Text('90s')),
                                DropdownMenuItem(value: 120, child: Text('120s (2m)')),
                                DropdownMenuItem(value: 180, child: Text('180s (3m)')),
                              ],
                              onChanged: _generating ? null : (v) => setState(() => _durationSec = v ?? 16),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Reusable Brand Episode Recipes (topic swap -> consistent format)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Episode Recipes',
                          style: AppTextStyles.sectionTitle(AppTheme.textPrimary),
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('ai2d.saveRecipeBtn'),
                        onPressed: _generating ? null : _saveCurrentAsRecipe,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 15),
                        label: const Text('Save', style: TextStyle(fontSize: 12)),
                      ),
                      TextButton.icon(
                        key: const Key('ai2d.importRecipeBtn'),
                        onPressed: _generating ? null : _importRecipeJson,
                        icon: const Icon(Icons.file_upload_outlined, size: 15),
                        label: const Text('Import', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  SizedBox(
                    height: 38,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _recipes.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        final r = _recipes[idx];
                        final isStarter = r.id.startsWith('starter_');
                        return InputChip(
                          key: Key('ai2d.recipe.${r.id}'),
                          label: Text(r.name, style: const TextStyle(fontSize: 11.5)),
                          onPressed: _generating ? null : () => _applyRecipe(r),
                          avatar: IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            tooltip: 'Copy recipe JSON',
                            icon: const Icon(Icons.copy_rounded, size: 13),
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: BrandEpisodeRecipesStore.exportJson(r)));
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Copied "${r.name}" recipe JSON.')),
                                );
                              }
                            },
                          ),
                          onDeleted: (_generating || isStarter)
                              ? null
                              : () async {
                                  final updated = await BrandEpisodeRecipesStore.remove(r.id);
                                  if (mounted) setState(() => _recipes = updated);
                                },
                        );
                      },
                    ),
                  ),
                  if (_recipeStyleNotes.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: AppDecorations.card(
                        color: AppTheme.surfaceElevated,
                        borderColor: AppTheme.border,
                        radius: AppRadius.sm,
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.style_rounded, size: 14, color: AppTheme.primary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Captions: ${CaptionCatalog.byId(_recipeCaptionTemplateId)?.name ?? _recipeCaptionTemplateId} · $_recipeStyleNotes',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                            ),
                          ),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            icon: const Icon(Icons.close_rounded, size: 14),
                            onPressed: () => setState(() => _recipeStyleNotes = ''),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),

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

                  if (_mode == Ai2dInputMode.promptOnly) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('ai2d.draftScriptBtn'),
                            onPressed: (_generating || _draftingScript) ? null : _draftScriptWithAi,
                            icon: Icon(_draftingScript ? Icons.hourglass_top_rounded : Icons.description_outlined, size: 16),
                            label: Text(_draftingScript
                                ? 'Writing Script...'
                                : 'Draft ${_durationSec >= 60 ? '${(_durationSec / 60).toStringAsFixed(_durationSec % 60 == 0 ? 0 : 1)}m ' : '${_durationSec}s '}Script First'),
                          ),
                        ),
                        if (_scriptCtl.text.trim().isNotEmpty && !_showScriptEditor)
                          TextButton(
                            onPressed: () => setState(() => _showScriptEditor = true),
                            child: const Text('Show'),
                          ),
                      ],
                    ),
                    if (_showScriptEditor) ...[
                      const SizedBox(height: 8),
                      TextField(
                        key: const Key('ai2d.scriptField'),
                        controller: _scriptCtl,
                        enabled: !_generating,
                        minLines: 4,
                        maxLines: 8,
                        decoration: fieldDecoration(
                          'Voiceover Script (each line = spoken beat)',
                          hint: 'Generated script lines appear here...',
                        ),
                      ),
                    ],
                  ],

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

class _RecipeTextDialog extends StatefulWidget {
  const _RecipeTextDialog({
    required this.title,
    required this.actionLabel,
    this.label,
    this.hint,
    this.minLines = 1,
    this.maxLines = 1,
  });

  final String title;
  final String actionLabel;
  final String? label;
  final String? hint;
  final int minLines;
  final int maxLines;

  @override
  State<_RecipeTextDialog> createState() => _RecipeTextDialogState();
}

class _RecipeTextDialogState extends State<_RecipeTextDialog> {
  final _ctl = TextEditingController();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctl,
        autofocus: true,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(_ctl.text.trim()), child: Text(widget.actionLabel)),
      ],
    );
  }
}
