import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/vault_item.dart';
import '../library/library_asset_picker_sheet.dart';
import '../projects/project_provider.dart';
import '../video_agent/models/video_agent_models.dart';
import '../video_agent/providers/video_agent_providers.dart';
import '../video_agent/widgets/cli_agents_sheet.dart';
import 'carousel_slide_renderer.dart';
import 'carousel_template_detail_sheet.dart';
import 'carousel_v2_models.dart';

class CustomCarouselTemplate {
  const CustomCarouselTemplate({
    required this.id,
    required this.name,
    required this.prompt,
    required this.designSpec,
  });

  final String id;
  final String name;
  final String prompt;
  final CarouselDesignSpec designSpec;

  factory CustomCarouselTemplate.fromJson(Map<String, dynamic> json) {
    final specRaw = json['designSpec'];
    final spec = specRaw is Map
        ? CarouselDesignSpec.fromJson(Map<String, dynamic>.from(specRaw))
        : CarouselDesignSpec.presets.first;
    return CustomCarouselTemplate(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Custom Template').toString(),
      prompt: (json['prompt'] ?? '').toString(),
      designSpec: spec,
    );
  }
}

final customCarouselTemplatesProvider = FutureProvider.autoDispose<List<CustomCarouselTemplate>>((ref) async {
  final v2 = await ref.watch(carouselTemplatesV2Provider.future);
  return v2.templates
      .where((t) => !t.isSystem)
      .map(
        (t) => CustomCarouselTemplate(
          id: t.id,
          name: t.name,
          prompt: t.description,
          designSpec: t.toCarouselDesignSpec(),
        ),
      )
      .toList();
});

/// Preserved entrypoint returning `CarouselDesignSpec?` for existing callers like Shared Content.
Future<CarouselDesignSpec?> showCarouselTemplatePickerSheet(
  BuildContext context, {
  required CarouselDesignSpec currentSpec,
  String sampleHeadline = 'Stop losing viewers in the first 2 seconds',
  String sampleBody = 'Lead with tension, show proof fast, and keep every slide scannable.',
  String brandLabel = 'TRIMQA',
}) async {
  final picked = await showCarouselTemplatePickerV2(
    context,
    currentTemplateId: currentSpec.presetId,
    sampleHeadline: sampleHeadline,
    sampleBody: sampleBody,
    brandLabel: brandLabel,
  );
  return picked?.toCarouselDesignSpec();
}

/// Full Carousel Engine v2 Template Gallery returning the rich `CarouselTemplateV2` (with archetype,
/// sample slides, design tokens, favorite state, and custom template ID).
Future<CarouselTemplateV2?> showCarouselTemplatePickerV2(
  BuildContext context, {
  String? currentTemplateId,
  String sampleHeadline = 'Stop losing viewers in the first 2 seconds',
  String sampleBody = 'Lead with tension, show proof fast, and keep every slide scannable.',
  String brandLabel = 'TRIMQA',
}) {
  return showModalBottomSheet<CarouselTemplateV2>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.92,
      child: _CarouselTemplatePickerSheet(
        currentTemplateId: currentTemplateId,
        sampleHeadline: sampleHeadline,
        sampleBody: sampleBody,
        brandLabel: brandLabel,
      ),
    ),
  );
}

class _CarouselTemplatePickerSheet extends ConsumerStatefulWidget {
  const _CarouselTemplatePickerSheet({
    required this.currentTemplateId,
    required this.sampleHeadline,
    required this.sampleBody,
    required this.brandLabel,
  });

  final String? currentTemplateId;
  final String sampleHeadline;
  final String sampleBody;
  final String brandLabel;

  @override
  ConsumerState<_CarouselTemplatePickerSheet> createState() => _CarouselTemplatePickerSheetState();
}

class _CarouselTemplatePickerSheetState extends ConsumerState<_CarouselTemplatePickerSheet> {
  String _selectedCategory = 'All';
  String _searchQuery = '';
  final _searchCtl = TextEditingController();

  // Custom reference template builder state
  bool _creatingCustom = false;
  final _nameCtl = TextEditingController();
  final _promptCtl = TextEditingController();
  String _customFormat = '4:5';
  VideoAgentProvider? _selectedProvider;
  final List<_AttachedReference> _references = [];
  bool _submittingCustom = false;
  CarouselRenderSessionV2? _buildSession;
  Timer? _pollTimer;
  String? _error;

  @override
  void dispose() {
    _pollTimer?.cancel();
    _searchCtl.dispose();
    _nameCtl.dispose();
    _promptCtl.dispose();
    super.dispose();
  }

  Future<void> _pickGalleryReferences() async {
    if (_references.length >= 4) return;
    try {
      final picker = ImagePicker();
      final files = await picker.pickMultiImage(imageQuality: 85, maxWidth: 1440);
      if (files.isEmpty || !mounted) return;
      final remaining = 4 - _references.length;
      setState(() {
        for (final f in files.take(remaining)) {
          _references.add(_AttachedReference(label: f.name, localPath: f.path));
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not pick gallery images: $e');
    }
  }

  Future<void> _pickLibraryReferences() async {
    if (_references.length >= 4) return;
    final items = await LibraryAssetPickerSheet.show(
      context,
      allowedTypes: const {VaultItemType.image},
      multiSelect: true,
      title: 'Attach Reference Screenshots (up to 4)',
    );
    if (items == null || items.isEmpty || !mounted) return;
    final remaining = 4 - _references.length;
    setState(() {
      for (final item in items.take(remaining)) {
        final remote = item.r2Url?.isNotEmpty == true ? item.r2Url : null;
        final local = item.localPath?.isNotEmpty == true ? item.localPath : null;
        if (remote != null || local != null) {
          _references.add(_AttachedReference(label: item.name, remoteUrl: remote, localPath: local));
        }
      }
    });
  }

  Future<void> _buildCustomTemplate() async {
    final name = _nameCtl.text.trim();
    final prompt = _promptCtl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a template name (min 2 chars).');
      return;
    }
    if (prompt.length < 3 && _references.isEmpty) {
      setState(() => _error = 'Describe the style or attach 1-4 reference carousel screenshots.');
      return;
    }

    final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
    if (projectId == null || projectId.isEmpty) {
      setState(() => _error = 'Select a project first.');
      return;
    }

    setState(() {
      _submittingCustom = true;
      _error = null;
    });

    try {
      final uploadedUrls = <String>[];
      for (final r in _references.take(4)) {
        if (r.remoteUrl != null && r.remoteUrl!.isNotEmpty) {
          uploadedUrls.add(r.remoteUrl!);
        } else if (r.localPath != null && File(r.localPath!).existsSync()) {
          final bytes = await File(r.localPath!).readAsBytes();
          final url = await CarouselV2Api.uploadReferenceImageBytes(
            ref,
            projectId: projectId,
            bytes: bytes,
            filename: r.label,
          );
          if (url != null && url.isNotEmpty) uploadedUrls.add(url);
        }
      }

      final session = await CarouselV2Api.startCustomTemplateBuild(
        ref,
        projectId: projectId,
        name: name,
        prompt: prompt.isNotEmpty ? prompt : 'Replicate visual grammar of attached reference screenshots',
        referenceUrls: uploadedUrls,
        aspectRatio: _customFormat,
        provider: _selectedProvider?.apiValue,
      );

      if (!mounted) return;
      setState(() => _buildSession = session);
      _startPollingCustomSession(projectId, session.id);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submittingCustom = false;
          _error = 'Failed to build custom template: $e';
        });
      }
    }
  }

  void _startPollingCustomSession(String projectId, String sessionId) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      try {
        final updated = await CarouselV2Api.getRenderSession(ref, projectId: projectId, sessionId: sessionId);
        if (!mounted) return;
        setState(() => _buildSession = updated);
        if (updated.isFinished) {
          _pollTimer?.cancel();
          setState(() => _submittingCustom = false);
          ref.invalidate(carouselTemplatesV2Provider);
          if (updated.isCompleted && updated.templateId != null) {
            final newTemplateId = updated.templateId!;
            setState(() {
              _creatingCustom = false;
              _selectedCategory = 'My Custom';
              _buildSession = null;
              _nameCtl.clear();
              _promptCtl.clear();
              _references.clear();
            });
            try {
              final fresh = await ref.refresh(carouselTemplatesV2Provider.future);
              if (!mounted) return;
              final built = fresh.templates.where((t) => t.id == newTemplateId).firstOrNull;
              if (built != null) {
                unawaited(_openTemplateDetail(built));
              }
            } catch (_) {}
          } else if (updated.isFailed) {
            setState(() => _error = updated.errorMessage ?? 'Template builder failed.');
          }
        }
      } catch (_) {}
    });
  }

  Future<void> _openTemplateDetail(CarouselTemplateV2 tpl) async {
    final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
    final res = await showCarouselTemplateDetailSheet(
      context,
      template: tpl,
      customHeadline: widget.sampleHeadline,
      customBrandLabel: widget.brandLabel,
      onToggleFavorite: (nextFav) async {
        if (projectId == null || projectId.isEmpty) return nextFav;
        final confirmed = await CarouselV2Api.toggleFavorite(
          ref,
          projectId: projectId,
          templateId: tpl.id,
          favorite: nextFav,
        );
        ref.invalidate(carouselTemplatesV2Provider);
        return confirmed;
      },
    );
    if (res == null || !mounted) return;

    if (res.action == CarouselDetailActionType.useTemplate) {
      Navigator.of(context).pop(tpl.copyWith(isFavorite: res.isFavorite));
    } else if (res.action == CarouselDetailActionType.deleteTemplate && !tpl.isSystem && projectId != null) {
      await CarouselV2Api.deleteCustomTemplate(ref, projectId: projectId, templateId: tpl.id);
      ref.invalidate(carouselTemplatesV2Provider);
    } else if (res.action == CarouselDetailActionType.editWithCli) {
      setState(() {
        _creatingCustom = true;
        _nameCtl.text = '${tpl.name} v2';
        _promptCtl.text = tpl.description;
        _references
          ..clear()
          ..addAll(
            tpl.referenceImageUrls.take(4).toList().asMap().entries.map(
                  (e) => _AttachedReference(label: 'Ref ${e.key + 1}', remoteUrl: e.value),
                ),
          );
      });
    }
  }

  List<CarouselTemplateV2> _filterTemplates(List<CarouselTemplateV2> all) {
    final q = _searchQuery.trim().toLowerCase();
    return all.where((t) {
      if (_selectedCategory == 'Favorites' && !t.isFavorite) return false;
      if (_selectedCategory == 'My Custom' && t.isSystem && t.category != 'Custom') return false;
      if (_selectedCategory != 'All' &&
          _selectedCategory != 'Favorites' &&
          _selectedCategory != 'My Custom' &&
          t.category.toLowerCase() != _selectedCategory.toLowerCase()) {
        return false;
      }
      if (q.isNotEmpty) {
        final hit = t.name.toLowerCase().contains(q) ||
            t.category.toLowerCase().contains(q) ||
            t.description.toLowerCase().contains(q);
        if (!hit) return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final templatesAsync = ref.watch(carouselTemplatesV2Provider);
    final allTemplates = templatesAsync.valueOrNull?.templates ?? buildOfflineFlagshipTemplatesV2();
    final filtered = _filterTemplates(allTemplates);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        const Center(child: AppSheetGrabHandle()),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Carousel Templates',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tap any template to swipe 5-6 sample slides or build from references.',
                      style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                key: const Key('carouselPicker.customBtn'),
                onPressed: () => setState(() {
                  _creatingCustom = !_creatingCustom;
                  _error = null;
                }),
                icon: Icon(_creatingCustom ? Icons.close_rounded : Icons.add_photo_alternate_outlined, size: 17),
                label: Text(_creatingCustom ? 'Close' : 'Custom'),
              ),
            ],
          ),
        ),
        if (!_creatingCustom) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
            child: TextField(
              key: const Key('carouselPicker.searchField'),
              controller: _searchCtl,
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                hintText: 'Search templates, styles, categories...',
                prefixIcon: const Icon(Icons.search_rounded, size: 19),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () {
                          _searchCtl.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                isDense: true,
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              itemCount: kCarouselCategoriesV2.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final cat = kCarouselCategoriesV2[i];
                final selected = _selectedCategory == cat;
                return ChoiceChip(
                  key: Key('carouselPicker.cat.$cat'),
                  avatar: cat == 'Favorites' ? const Icon(Icons.star_rounded, size: 14, color: Color(0xFFF59E0B)) : null,
                  label: Text(cat, style: const TextStyle(fontSize: 12)),
                  selected: selected,
                  onSelected: (_) => setState(() => _selectedCategory = cat),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            children: [
              if (_creatingCustom) _buildCustomBuilderCard(context),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: Text(
                      'No templates match "$_selectedCategory"${_searchQuery.isNotEmpty ? ' for "$_searchQuery"' : ''}.',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                    ),
                  ),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 0.66,
                  ),
                  itemBuilder: (_, idx) {
                    final tpl = filtered[idx];
                    final selected = widget.currentTemplateId == tpl.id || widget.currentTemplateId == tpl.archetypeKey;
                    return _TemplateGalleryCard(
                      template: tpl,
                      selected: selected,
                      headline: widget.sampleHeadline,
                      body: widget.sampleBody,
                      brandLabel: widget.brandLabel,
                      onTap: () => _openTemplateDetail(tpl),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCustomBuilderCard(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.primary.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: AppTheme.primary, size: 18),
              const SizedBox(width: 8),
              const Text('Create Custom Template From References', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('carouselCustom.nameField'),
            controller: _nameCtl,
            decoration: const InputDecoration(labelText: 'Template Name', hintText: 'e.g. Lime Agency Cutout'),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('carouselCustom.promptField'),
            controller: _promptCtl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Style Prompt (colors, fonts, layout rules)',
              hintText: 'Match attached reference screenshots: white background, purple rounded blocks, lime pill highlight.',
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('carouselCustom.galleryBtn'),
                  onPressed: _references.length >= 4 || _submittingCustom ? null : _pickGalleryReferences,
                  icon: const Icon(Icons.photo_library_outlined, size: 16),
                  label: Text('Gallery (${_references.length}/4)', style: const TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('carouselCustom.libraryBtn'),
                  onPressed: _references.length >= 4 || _submittingCustom ? null : _pickLibraryReferences,
                  icon: const Icon(Icons.folder_copy_outlined, size: 16),
                  label: const Text('From Library', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
          if (_references.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (int i = 0; i < _references.length; i++)
                  Chip(
                    label: Text(_references[i].label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                    onDeleted: _submittingCustom ? null : () => setState(() => _references.removeAt(i)),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: '4:5', label: Text('4:5 Portrait')),
              ButtonSegment(value: '1:1', label: Text('1:1 Square')),
            ],
            selected: {_customFormat},
            onSelectionChanged: (s) => setState(() => _customFormat = s.first),
          ),
          const SizedBox(height: 10),
          Builder(
            builder: (ctx) {
              final accountsSnap = ref.watch(videoAgentAccountsProvider).valueOrNull;
              final projectId = ref.watch(activeProjectProvider).valueOrNull?.id;
              final hasConn = accountsSnap?.hasConnectedAgent ?? false;
              final activeProv = _selectedProvider ??
                  accountsSnap?.bestAvailableProvider ??
                  VideoAgentProvider.antigravity;
              return InkWell(
                key: const Key('carouselCustom.cliSelectorBtn'),
                borderRadius: BorderRadius.circular(12),
                onTap: _submittingCustom
                    ? null
                    : () async {
                        final picked = await CliAgentsManagerSheet.showSelector(
                          ctx,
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
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(activeProv.icon, size: 17, color: activeProv.accentColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'CLI Agent: ${activeProv.shortLabel}${!hasConn ? ' (or Trimqa Fallback)' : ''}',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const Icon(Icons.swap_horiz_rounded, size: 17),
                    ],
                  ),
                ),
              );
            },
          ),
          if (_buildSession != null) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _buildSession!.progressPercent / 100.0, minHeight: 6),
            const SizedBox(height: 6),
            Text(
              '${_buildSession!.progressMessage} (${_buildSession!.progressPercent}%)',
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('carouselCustom.buildBtn'),
            onPressed: _submittingCustom ? null : _buildCustomTemplate,
            icon: _submittingCustom
                ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.auto_fix_high_rounded, size: 17),
            label: Text(_submittingCustom ? 'Analyzing & Rendering Sample Slides...' : 'Build 6-Slide Template'),
          ),
        ],
      ),
    );
  }
}

class _AttachedReference {
  const _AttachedReference({required this.label, this.localPath, this.remoteUrl});
  final String label;
  final String? localPath;
  final String? remoteUrl;
}

class _TemplateGalleryCard extends StatelessWidget {
  const _TemplateGalleryCard({
    required this.template,
    required this.selected,
    required this.headline,
    required this.body,
    required this.brandLabel,
    required this.onTap,
  });

  final CarouselTemplateV2 template;
  final bool selected;
  final String headline;
  final String body;
  final String brandLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final spec = template.toCarouselDesignSpec();
    final hasPreviewUrl = template.previewSlideUrls.isNotEmpty;

    return InkWell(
      key: Key('carouselPicker.card.${template.id}'),
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppTheme.primary : AppTheme.borderSubtle,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: hasPreviewUrl
                          ? Image.network(
                              template.previewSlideUrls.first,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => CarouselSlidePreviewCard(
                                spec: spec,
                                headline: template.sampleSlides.isNotEmpty ? template.sampleSlides.first.headline : headline,
                                body: body,
                                brandLabel: brandLabel,
                              ),
                            )
                          : Center(
                              child: CarouselSlidePreviewCard(
                                spec: spec,
                                headline: template.sampleSlides.isNotEmpty ? template.sampleSlides.first.headline : headline,
                                body: template.sampleSlides.isNotEmpty ? template.sampleSlides.first.body : body,
                                brandLabel: brandLabel,
                              ),
                            ),
                    ),
                  ),
                  if (template.isRecommended)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Best Pick',
                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                    ),
                  if (template.isFavorite)
                    const Positioned(
                      top: 5,
                      right: 5,
                      child: Icon(Icons.star_rounded, size: 17, color: Color(0xFFF59E0B)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(color: template.designTokens.accentColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    template.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppTheme.primary : AppTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${template.category} · ${template.totalPreviewCount} slides',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
