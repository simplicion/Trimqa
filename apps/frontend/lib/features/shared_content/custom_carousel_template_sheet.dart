import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/billing/plan_access_guard.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/vault_item.dart';
import '../library/library_asset_picker_sheet.dart';
import '../library/vault_provider.dart';
import '../projects/project_provider.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/cli_agents_sheet.dart';
import '../video_agent/widgets/skills_picker_sheet.dart';
import 'carousel_jobs_provider.dart';
import 'carousel_v2_models.dart';

typedef CustomCarouselTemplateEditorSheet = CustomCarouselTemplateSheet;

class CustomCarouselTemplateEditorResult {
  const CustomCarouselTemplateEditorResult({
    this.session,
    this.savedInPlace = false,
    this.templateId,
  });

  final CarouselRenderSessionV2? session;
  final bool savedInPlace;
  final String? templateId;
}

const _kCarouselSwatchHelpers = <(String name, String hex)>[
  ('Cobalt', '#311B92'),
  ('Lime', '#B8EB48'),
  ('Emerald', '#10B981'),
  ('Amber', '#F59E0B'),
  ('Crimson', '#E11D48'),
  ('Obsidian', '#09090B'),
  ('Warm Cream', '#FAF8F5'),
];

const _kCarouselOverrideTools = <(String key, String label)>[
  ('stock_search', 'Stock Photos'),
  ('rembg_cutout', 'Subject Cutouts'),
  ('panoramic_bridge', 'Panoramic Bridges'),
  ('playwright_html', 'Playwright Chromium HTML'),
  ('fast_canvas', 'Fast Deterministic Renderer'),
];

/// Unified Create & In-Place Edit sheet for Custom Carousel Templates:
/// supports Fast / Pro Visual / Brand Custom tiers, Style & Color prompt,
/// up to 5 Library references (including pending uploads), Linked Skills,
/// Brand Identity toggle, Aspect & Slide Count defaults, Tool Overrides,
/// CLI Engine, Default Template toggle, and read-only Capsule Memory.
Future<CustomCarouselTemplateEditorResult?> showCustomCarouselTemplateSheet(
  BuildContext context, {
  CarouselTemplateV2? existingTemplate,
  bool rebuildWithAi = false,
  String? initialName,
  String? initialPrompt,
  List<String> initialReferenceUrls = const [],
}) {
  return showModalBottomSheet<CustomCarouselTemplateEditorResult>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.92,
      child: CustomCarouselTemplateSheet(
        existingTemplate: existingTemplate,
        rebuildWithAi: rebuildWithAi,
        initialName: initialName,
        initialPrompt: initialPrompt,
        initialReferenceUrls: initialReferenceUrls,
      ),
    ),
  );
}

class CustomCarouselTemplateSheet extends ConsumerStatefulWidget {
  const CustomCarouselTemplateSheet({
    super.key,
    this.existingTemplate,
    this.rebuildWithAi = false,
    this.initialName,
    this.initialPrompt,
    this.initialReferenceUrls = const [],
  });

  final CarouselTemplateV2? existingTemplate;
  final bool rebuildWithAi;
  final String? initialName;
  final String? initialPrompt;
  final List<String> initialReferenceUrls;

  @override
  ConsumerState<CustomCarouselTemplateSheet> createState() => _CustomCarouselTemplateSheetState();
}

class _CustomCarouselTemplateSheetState extends ConsumerState<CustomCarouselTemplateSheet> {
  static const int _maxRefs = 5;

  late final TextEditingController _nameCtl;
  late final TextEditingController _promptCtl;
  late final TextEditingController _colorCtl;

  late String _renderTier; // 'fast' | 'pro_visual' | 'brand_custom'
  late String _customFormat; // '4:5' | '1:1'
  late int _slideCount;
  late bool _useBrandIdentity;
  late bool _useStockPhotos;
  late bool _useCutouts;
  late bool _usePanoramic;
  late bool _generatePdf;
  late bool _isDefault;
  late Set<String> _skillIds;
  String? _linkedCharacterId;
  late Map<String, String> _toolOverrides;
  bool _showAdvancedTools = false;

  VideoAgentProvider? _selectedProvider;
  final List<_CustomTemplateRef> _references = [];
  bool _submitting = false;
  bool _uploadingRef = false;
  String? _activeSessionId;
  String? _error;

  bool get _isEditing => widget.existingTemplate != null;

  @override
  void initState() {
    super.initState();
    final ex = widget.existingTemplate;
    _nameCtl = TextEditingController(text: ex?.name ?? widget.initialName ?? '');
    _promptCtl = TextEditingController(text: ex?.description ?? widget.initialPrompt ?? '');
    _colorCtl = TextEditingController(text: ex?.colorGuidelines ?? '');
    _renderTier = ex?.renderTier ?? 'pro_visual';
    _customFormat = ex?.aspectRatio == '1:1' ? '1:1' : '4:5';
    _slideCount = (ex?.slideCountDefault ?? 6).clamp(3, 12);
    _useBrandIdentity = ex?.useBrandIdentity ?? true;
    _useStockPhotos = ex?.useStockPhotos ?? (_renderTier != 'fast');
    _useCutouts = ex?.useCutouts ?? (_renderTier != 'fast');
    _usePanoramic = ex?.usePanoramic ?? false;
    _generatePdf = ex?.generatePdf ?? true;
    _isDefault = ex?.isDefault ?? false;
    _linkedCharacterId = ex?.linkedCharacterId;
    _skillIds = ex != null && ex.defaultSkillIds.isNotEmpty
        ? Set<String>.from(ex.defaultSkillIds)
        : Set<String>.from(_defaultSkillsForTier(_renderTier));
    _toolOverrides = {
      if (ex != null)
        for (final e in ex.toolOverrides.entries)
          e.key.toString(): e.value.toString(),
    };

    final initUrls = ex != null ? ex.referenceImageUrls : widget.initialReferenceUrls;
    final initIds = ex?.referenceAssetIds ?? const <String>[];
    for (int i = 0; i < initUrls.length && i < _maxRefs; i++) {
      _references.add(
        _CustomTemplateRef(
          label: 'Ref ${i + 1}',
          remoteUrl: initUrls[i],
          assetId: i < initIds.length ? initIds[i] : null,
        ),
      );
    }
  }

  Set<String> _defaultSkillsForTier(String tier) {
    switch (tier) {
      case 'fast':
        return {'carousel-hook-psychology', 'carousel-cta-conversion'};
      case 'brand_custom':
        return {
          'carousel-hook-psychology',
          'carousel-layout-grammar',
          'carousel-stock-cutouts',
          'carousel-cta-conversion',
          'carousel-qa-critique',
        };
      default:
        return {
          'carousel-hook-psychology',
          'carousel-layout-grammar',
          'carousel-stock-cutouts',
          'carousel-cta-conversion',
        };
    }
  }

  Future<void> _onTierChanged(String tier) async {
    if (tier == 'brand_custom') {
      final allowed = await guardPlanFeature(
        context,
        ref,
        featureKey: 'carousel_brand_custom',
        title: 'Brand Custom AI Carousel Templates',
        message: 'Cloning custom HTML/CSS carousel templates from your screenshots unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).',
      );
      if (!allowed || !mounted) return;
    }
    setState(() {
      _renderTier = tier;
      if (tier == 'fast') {
        _useStockPhotos = false;
        _useCutouts = false;
        _usePanoramic = false;
      } else if (tier == 'pro_visual') {
        _useStockPhotos = true;
        _useCutouts = true;
      } else {
        _useStockPhotos = true;
      }
      if (!_isEditing) {
        _skillIds = _defaultSkillsForTier(tier);
      }
    });
  }

  Future<void> _pickDeviceReferences() async {
    if (_references.length >= _maxRefs || _uploadingRef) return;
    final remaining = _maxRefs - _references.length;
    final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
    if (projectId == null || projectId.isEmpty) {
      setState(() => _error = 'Select a project first.');
      return;
    }
    List<XFile> files = const [];
    try {
      files = await ImagePicker().pickMultiImage(limit: remaining, imageQuality: 92);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not access photo library: $e');
      }
      return;
    }
    if (files.isEmpty || !mounted) return;
    setState(() {
      _error = null;
      _uploadingRef = true;
    });
    try {
      const maxBytes = 15 * 1024 * 1024;
      for (final xfile in files.take(remaining)) {
        final bytes = await xfile.readAsBytes();
        if (bytes.length > maxBytes) {
          if (mounted) {
            setState(() => _error = '${xfile.name.isNotEmpty ? xfile.name : 'Selected image'} exceeds the 15 MB limit.');
          }
          continue;
        }
        final url = await CarouselV2Api.uploadReferenceImageBytes(
          ref,
          projectId: projectId,
          bytes: bytes,
          filename: xfile.name.isNotEmpty ? xfile.name : 'ref.png',
        );
        if (url != null && mounted && !_references.any((r) => r.remoteUrl == url)) {
          setState(() {
            _references.add(
              _CustomTemplateRef(
                label: xfile.name.isNotEmpty ? xfile.name : 'Device Photo',
                remoteUrl: url,
              ),
            );
          });
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Device upload failed: $e');
    } finally {
      if (mounted) setState(() => _uploadingRef = false);
    }
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _promptCtl.dispose();
    _colorCtl.dispose();
    super.dispose();
  }

  Future<void> _pickLibraryReferences() async {
    if (_references.length >= _maxRefs || _uploadingRef) return;
    final remaining = _maxRefs - _references.length;
    final items = await LibraryAssetPickerSheet.show(
      context,
      allowedTypes: const {VaultItemType.image},
      multiSelect: true,
      maxSelection: remaining,
      title: 'Select Reference Photos (up to $_maxRefs)',
    );
    if (items == null || items.isEmpty || !mounted) return;
    final projectId = ref.read(activeProjectProvider).valueOrNull?.id;

    setState(() {
      _error = null;
      _uploadingRef = true;
    });

    try {
      for (final item in items.take(remaining)) {
        String? remote = item.r2Url?.isNotEmpty == true ? item.r2Url! : null;
        if (remote == null) {
          final pendingFut = VaultItemsNotifier.activeUploadFor(item.id);
          if (pendingFut != null) {
            final settled = await pendingFut;
            if (settled.r2Url?.isNotEmpty == true) remote = settled.r2Url!;
          } else if (!kIsWeb &&
              item.localPath != null &&
              projectId != null &&
              projectId.isNotEmpty &&
              File(item.localPath!).existsSync()) {
            final bytes = await File(item.localPath!).readAsBytes();
            remote = await CarouselV2Api.uploadReferenceImageBytes(
              ref,
              projectId: projectId,
              bytes: bytes,
              filename: item.name,
            );
          }
        }
        if (remote == null) {
          if (mounted) {
            setState(() => _error = 'Could not upload "${item.name}" to cloud references.');
          }
          continue;
        }
        if (_references.any((r) => r.remoteUrl == remote)) continue;
        if (mounted) {
          setState(() {
            _references.add(
              _CustomTemplateRef(
                label: item.name,
                remoteUrl: remote!,
                assetId: item.id,
              ),
            );
          });
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Reference upload failed: $e');
    } finally {
      if (mounted) setState(() => _uploadingRef = false);
    }
  }

  Future<void> _openSkillsPicker() async {
    final chars = ref.read(videoAgentCharactersProvider).valueOrNull ?? const <VideoAgentCharacter>[];
    final initialChar = _linkedCharacterId != null
        ? chars.where((c) => c.id == _linkedCharacterId).firstOrNull
        : null;
    final res = await SkillsPickerSheet.show(
      context,
      initialSelectedIds: _skillIds,
      compatibleContentTypes: const {'carousel'},
      enableCharacterSelection: true,
      selectedCharacter: initialChar,
      onCharacterChanged: (picked) {
        if (mounted) {
          setState(() => _linkedCharacterId = picked?.id);
        }
      },
    );
    if (res != null && mounted) {
      setState(() => _skillIds = res);
    }
  }

  Future<void> _submit({required bool buildWithAi}) async {
    if (_uploadingRef) {
      setState(() => _error = 'Wait a moment — reference photo upload is finishing.');
      return;
    }
    final name = _nameCtl.text.trim();
    final prompt = _promptCtl.text.trim();
    final colorGuide = _colorCtl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a template name (at least 2 characters).');
      return;
    }
    if (buildWithAi && prompt.length < 3 && colorGuide.length < 3 && _references.isEmpty) {
      setState(() => _error = 'Describe the style or attach 1–$_maxRefs reference photos from Library.');
      return;
    }
    final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
    if (projectId == null || projectId.isEmpty) {
      setState(() => _error = 'Select a project first.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    final overridesPayload = <String, dynamic>{
      for (final e in _toolOverrides.entries)
        if (e.value == 'force_on' || e.value == 'force_off') e.key: e.value,
    };
    final refUrls = [for (final r in _references.take(_maxRefs)) r.remoteUrl];
    final refIds = [
      for (final r in _references.take(_maxRefs))
        if (r.assetId != null && r.assetId!.isNotEmpty) r.assetId!,
    ];

    try {
      if (_isEditing && !buildWithAi) {
        await CarouselV2Api.updateCustomTemplate(
          ref,
          projectId: projectId,
          templateId: widget.existingTemplate!.id,
          name: name,
          description: prompt,
          colorGuidelines: colorGuide,
          category: widget.existingTemplate!.category,
          renderTier: _renderTier,
          aspectRatio: _customFormat,
          slideCountDefault: _slideCount,
          useBrandIdentity: _useBrandIdentity,
          defaultSkillIds: _skillIds.toList(),
          linkedCharacterId: _linkedCharacterId,
          useStockPhotos: _useStockPhotos,
          useCutouts: _useCutouts,
          usePanoramic: _usePanoramic,
          generatePdf: _generatePdf,
          toolOverrides: overridesPayload,
          referenceUrls: refUrls,
          referenceAssetIds: refIds,
          isDefault: _isDefault,
        );
        if (!mounted) return;
        Navigator.of(context).pop(
          CustomCarouselTemplateEditorResult(
            savedInPlace: true,
            templateId: widget.existingTemplate!.id,
          ),
        );
        return;
      }

      if (_renderTier == 'brand_custom') {
        final allowed = await guardPlanFeature(
          context,
          ref,
          featureKey: 'carousel_brand_custom',
          title: 'Brand Custom AI Carousel Templates',
          message: 'Cloning custom HTML/CSS carousel templates from your screenshots unlocks on Creator (₹999/mo) and Pro (₹1,499/mo).',
        );
        if (!allowed || !mounted) return;
      }
      final created = await CarouselV2Api.createCustomTemplate(
        ref,
        projectId: projectId,
        name: name,
        prompt: prompt.isNotEmpty
            ? prompt
            : 'Match the layout, typography, colors, and cutout composition of attached reference screenshots.',
        colorGuidelines: colorGuide,
        category: widget.existingTemplate?.category ?? 'Custom',
        renderTier: _renderTier,
        referenceUrls: refUrls,
        referenceAssetIds: refIds,
        aspectRatio: _customFormat,
        slideCountDefault: _slideCount,
        useBrandIdentity: _useBrandIdentity,
        defaultSkillIds: _skillIds.toList(),
        linkedCharacterId: _linkedCharacterId,
        useStockPhotos: _useStockPhotos,
        useCutouts: _useCutouts,
        usePanoramic: _usePanoramic,
        generatePdf: _generatePdf,
        toolOverrides: overridesPayload,
        isDefault: _isDefault,
        buildWithAi: buildWithAi,
        rebuildTemplateId: widget.rebuildWithAi ? widget.existingTemplate?.id : null,
        provider: _selectedProvider?.apiValue,
      );
      if (!mounted) return;

      if (created.session != null) {
        ref.read(carouselJobsProvider.notifier).trackSession(
              projectId: projectId,
              title: name,
              session: created.session!,
            );
        setState(() {
          _activeSessionId = created.session!.id;
          _submitting = false;
        });
      } else {
        Navigator.of(context).pop(
          CustomCarouselTemplateEditorResult(
            savedInPlace: true,
            templateId: created.template?.id,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Could not save template: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracked = _activeSessionId != null ? ref.watch(carouselJobsProvider)[_activeSessionId!] : null;
    final session = tracked?.session;
    final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
    final projectId = ref.watch(activeProjectProvider).valueOrNull?.id;
    final hasConn = accountsSnap?.hasConnectedAgent ?? false;
    final activeProv =
        _selectedProvider ?? accountsSnap?.bestAvailableProvider ?? VideoAgentProvider.antigravity;
    final locked = session != null && !session.isFailed;
    final ex = widget.existingTemplate;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Center(
          child: Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(color: AppTheme.borderSubtle, borderRadius: BorderRadius.circular(2)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 16, 8),
          child: Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isEditing
                          ? (widget.rebuildWithAi ? 'Rebuild AI Template' : 'Edit Custom Template')
                          : 'Create Custom Template',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                    ),
                    Text(
                      'Configure capability tier, colors, skills, Brand Identity & references.',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
            children: [
              Text('Capability Tier', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                key: const Key('carouselCustom.tierToggle'),
                segments: const [
                  ButtonSegment(value: 'fast', label: Text('Fast')),
                  ButtonSegment(value: 'pro_visual', label: Text('Pro Visual')),
                  ButtonSegment(value: 'brand_custom', label: Text('Brand Custom')),
                ],
                selected: {_renderTier},
                onSelectionChanged: locked ? null : (s) => _onTierChanged(s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('carouselCustom.nameField'),
                controller: _nameCtl,
                enabled: !locked,
                decoration: const InputDecoration(
                  labelText: 'Template Name',
                  hintText: 'e.g. Lime Agency Cutout',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('carouselCustom.promptField'),
                controller: _promptCtl,
                enabled: !locked,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Style & Layout Guidelines Prompt',
                  hintText:
                      'Describe typography, card rhythm, whitespace, and cutout composition (or attach 1–5 references).',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('carouselCustom.colorField'),
                controller: _colorCtl,
                enabled: !locked,
                decoration: const InputDecoration(
                  labelText: 'Color Guidelines (Optional)',
                  hintText: 'e.g. Deep obsidian #09090B surface with amber #F59E0B highlight',
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final sw in _kCarouselSwatchHelpers)
                    ActionChip(
                      label: Text(sw.$1, style: const TextStyle(fontSize: 11)),
                      avatar: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: Color(int.parse('FF${sw.$2.substring(1)}', radix: 16)),
                          shape: BoxShape.circle,
                        ),
                      ),
                      onPressed: locked
                          ? null
                          : () {
                              final cur = _colorCtl.text.trim();
                              final add = '${sw.$1} (${sw.$2})';
                              _colorCtl.text = cur.isEmpty ? add : '$cur, $add';
                            },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('carouselCustom.libraryBtn'),
                      onPressed: (_references.length >= _maxRefs || _submitting || _uploadingRef || locked)
                          ? null
                          : _pickLibraryReferences,
                      icon: _uploadingRef
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.folder_copy_outlined, size: 17),
                      label: Text(_uploadingRef ? 'Uploading...' : 'Library (${_references.length}/$_maxRefs)',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('carouselCustom.deviceBtn'),
                      onPressed: (_references.length >= _maxRefs || _submitting || _uploadingRef || locked)
                          ? null
                          : _pickDeviceReferences,
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 17),
                      label: const Text('From Device', maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
              ),
              if (_references.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < _references.length; i++)
                      Chip(
                        avatar: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Image.network(
                            _references[i].remoteUrl,
                            width: 24,
                            height: 24,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Icon(Icons.image_outlined, size: 16),
                          ),
                        ),
                        label: Text(
                          _references[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        onDeleted: locked ? null : () => setState(() => _references.removeAt(i)),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: '4:5', label: Text('4:5')),
                        ButtonSegment(value: '1:1', label: Text('1:1')),
                      ],
                      selected: {_customFormat},
                      onSelectionChanged: locked ? null : (s) => setState(() => _customFormat = s.first),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _slideCount,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Slides', isDense: true),
                      items: [
                        for (int c = 3; c <= 12; c++)
                          DropdownMenuItem(value: c, child: Text('$c')),
                      ],
                      onChanged: locked ? null : (v) => setState(() => _slideCount = v ?? 6),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ListTile(
                key: const Key('carouselCustom.skillsBtn'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                tileColor: AppTheme.surfaceElevated,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: AppTheme.borderSubtle),
                ),
                leading: const Icon(Icons.extension_rounded, size: 20),
                title: const Text('Carousel Skills', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  '${_skillIds.length} skill(s) linked for hooks, layout & QA',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: locked ? null : _openSkillsPicker,
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                key: const Key('carouselCustom.brandIdentityCheckbox'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Brand Identity', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  'Uses project Name, Handle, Niche, Tone, CTAs & Language (colors come from template prompt).',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                ),
                value: _useBrandIdentity,
                onChanged: locked ? null : (v) => setState(() => _useBrandIdentity = v ?? true),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Free Stock Photos (Pexels / Pixabay)', style: TextStyle(fontSize: 13)),
                value: _useStockPhotos,
                onChanged: locked ? null : (v) => setState(() => _useStockPhotos = v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Transparent Subject Cutouts', style: TextStyle(fontSize: 13)),
                value: _useCutouts,
                onChanged: locked ? null : (v) => setState(() => _useCutouts = v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Seamless Panoramic Bridge Slides', style: TextStyle(fontSize: 13)),
                value: _usePanoramic,
                onChanged: locked ? null : (v) => setState(() => _usePanoramic = v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('LinkedIn Vector PDF Export', style: TextStyle(fontSize: 13)),
                value: _generatePdf,
                onChanged: locked ? null : (v) => setState(() => _generatePdf = v),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Set as Default Carousel Template', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: _isDefault,
                onChanged: locked ? null : (v) => setState(() => _isDefault = v),
              ),
              const SizedBox(height: 4),
              InkWell(
                onTap: () => setState(() => _showAdvancedTools = !_showAdvancedTools),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(
                        _showAdvancedTools ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        size: 18,
                        color: AppTheme.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Tool Overrides (Auto)',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
              if (_showAdvancedTools)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Column(
                    children: [
                      for (final tool in _kCarouselOverrideTools)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(child: Text(tool.$2, style: const TextStyle(fontSize: 12))),
                              DropdownButton<String>(
                                value: _toolOverrides[tool.$1] ?? 'auto',
                                isDense: true,
                                items: const [
                                  DropdownMenuItem(value: 'auto', child: Text('Auto')),
                                  DropdownMenuItem(value: 'force_on', child: Text('Force On')),
                                  DropdownMenuItem(value: 'force_off', child: Text('Disable')),
                                ],
                                onChanged: locked
                                    ? null
                                    : (v) => setState(() => _toolOverrides[tool.$1] = v ?? 'auto'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              InkWell(
                key: const Key('carouselCustom.cliSelectorBtn'),
                borderRadius: BorderRadius.circular(12),
                onTap: locked
                    ? null
                    : () async {
                        final picked = await CliAgentsManagerSheet.showSelector(
                          context,
                          projectId: projectId,
                          selectedProvider: activeProv,
                        );
                        if (picked != null && mounted) {
                          setState(() => _selectedProvider = picked);
                        }
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(activeProv.icon, size: 17, color: activeProv.accentColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'CLI Agent: ${activeProv.shortLabel}${!hasConn ? ' (or Trimqa Engine)' : ''}',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const Icon(Icons.swap_horiz_rounded, size: 17),
                    ],
                  ),
                ),
              ),
              if (ex != null && (ex.hasCapsule || ex.capsuleRenderCount > 0 || ex.learnedSummaryMd.isNotEmpty)) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Template Capsule Memory (${ex.capsuleRenderCount} renders)',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      if (ex.learnedSummaryMd.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          ex.learnedSummaryMd,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (session != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: session.isCompleted
                          ? AppTheme.success
                          : session.isFailed
                              ? AppTheme.error
                              : AppTheme.primary.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LinearProgressIndicator(value: session.progressPercent / 100.0, minHeight: 6),
                      const SizedBox(height: 8),
                      Text(
                        session.isCompleted
                            ? '$_slideCount-slide custom template is ready!'
                            : session.isFailed
                                ? (session.errorMessage ?? 'Template build failed.')
                                : '${session.progressMessage} (${session.progressPercent}%)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: session.isFailed ? AppTheme.error : AppTheme.textPrimary,
                        ),
                      ),
                      if (!session.isFinished) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Runs in background — you can close this sheet and receive a notification when finished.',
                          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
              ],
              const SizedBox(height: 16),
              if (session != null && session.isCompleted)
                FilledButton.icon(
                  key: const Key('carouselCustom.doneBtn'),
                  onPressed: () => Navigator.of(context).pop(
                    CustomCarouselTemplateEditorResult(session: session, templateId: session.templateId),
                  ),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Done — View Template'),
                )
              else if (session != null && !session.isFinished)
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(
                    CustomCarouselTemplateEditorResult(session: session, templateId: session.templateId),
                  ),
                  child: const Text('Continue in Background'),
                )
              else if (_isEditing && !widget.rebuildWithAi)
                FilledButton.icon(
                  key: const Key('carouselCustom.buildBtn'),
                  onPressed: _submitting ? null : () => _submit(buildWithAi: false),
                  icon: _submitting
                      ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save_rounded, size: 17),
                  label: Text(_submitting ? 'Saving Template...' : 'Save Changes'),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const Key('carouselCustom.buildBtn'),
                      onPressed: _submitting
                          ? null
                          : () => _submit(buildWithAi: _renderTier == 'brand_custom' || widget.rebuildWithAi),
                      icon: _submitting
                          ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.auto_fix_high_rounded, size: 17),
                      label: Text(
                        _submitting
                            ? 'Starting Template...'
                            : (_renderTier == 'brand_custom' || widget.rebuildWithAi)
                                ? 'Build $_slideCount-Slide AI Template'
                                : 'Save Custom Template',
                      ),
                    ),
                    if (_renderTier != 'brand_custom' && !widget.rebuildWithAi) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _submitting ? null : () => _submit(buildWithAi: true),
                        icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                        label: const Text('Save & Pre-Render Sample Preview Slides'),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CustomTemplateRef {
  const _CustomTemplateRef({required this.label, required this.remoteUrl, this.assetId});
  final String label;
  final String remoteUrl;
  final String? assetId;
}
