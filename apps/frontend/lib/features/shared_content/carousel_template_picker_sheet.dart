import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../projects/project_provider.dart';
import 'carousel_slide_renderer.dart';
import 'carousel_template_detail_sheet.dart';
import 'carousel_v2_models.dart';
import 'custom_carousel_template_sheet.dart';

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
  String _selectedTier = 'all';
  String _searchQuery = '';
  final _searchCtl = TextEditingController();

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _openCustomSheet({
    CarouselTemplateV2? existingTemplate,
    bool rebuildWithAi = false,
  }) async {
    final res = await showCustomCarouselTemplateSheet(
      context,
      existingTemplate: existingTemplate,
      rebuildWithAi: rebuildWithAi,
    );
    if (!mounted) return;
    if (res != null) {
      ref.invalidate(carouselTemplatesV2Provider);
      setState(() => _selectedCategory = 'My Custom');
      final builtId = res.session?.templateId ?? res.templateId;
      if ((res.savedInPlace || (res.session?.isCompleted ?? false)) && builtId != null) {
        try {
          final fresh = await ref.refresh(carouselTemplatesV2Provider.future);
          if (!mounted) return;
          final built = fresh.templates.where((t) => t.id == builtId).firstOrNull;
          if (built != null) {
            unawaited(_openTemplateDetail(built));
          }
        } catch (_) {}
      }
    }
  }

  Future<void> _setAsDefault(CarouselTemplateV2 tpl) async {
    final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
    if (projectId == null || projectId.isEmpty) return;
    try {
      await CarouselV2Api.setDefaultTemplate(ref, projectId: projectId, templateId: tpl.id);
      ref.invalidate(carouselTemplatesV2Provider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('"${tpl.name}" set as default Carousel template.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not set default template: $e')),
        );
      }
    }
  }

  Future<void> _deleteCustomTemplate(CarouselTemplateV2 tpl) async {
    final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
    if (projectId == null || projectId.isEmpty || tpl.isSystem) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Carousel Template?'),
        content: Text('Delete "${tpl.name}" permanently from this project?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await CarouselV2Api.deleteCustomTemplate(ref, projectId: projectId, templateId: tpl.id);
      ref.invalidate(carouselTemplatesV2Provider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete template: $e')),
        );
      }
    }
  }

  Future<void> _openCardMenu(CarouselTemplateV2 tpl) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.check_circle_outline_rounded),
              title: const Text('Use This Template'),
              onTap: () => Navigator.of(ctx).pop('use'),
            ),
            ListTile(
              leading: const Icon(Icons.slideshow_rounded),
              title: const Text('Preview Slides'),
              onTap: () => Navigator.of(ctx).pop('preview'),
            ),
            ListTile(
              leading: Icon(tpl.isDefault ? Icons.push_pin_rounded : Icons.push_pin_outlined),
              title: Text(tpl.isDefault ? 'Default Template ✓' : 'Set as Default'),
              onTap: () => Navigator.of(ctx).pop('default'),
            ),
            if (!tpl.isSystem) ...[
              ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: const Text('Edit Template Settings'),
                onTap: () => Navigator.of(ctx).pop('edit'),
              ),
              ListTile(
                leading: const Icon(Icons.auto_fix_high_rounded),
                title: const Text('Rebuild Layout with AI'),
                onTap: () => Navigator.of(ctx).pop('rebuild'),
              ),
              ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
                title: Text('Delete Template', style: TextStyle(color: AppTheme.error)),
                onTap: () => Navigator.of(ctx).pop('delete'),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'use':
        Navigator.of(context).pop(tpl);
        break;
      case 'preview':
        await _openTemplateDetail(tpl);
        break;
      case 'default':
        await _setAsDefault(tpl);
        break;
      case 'edit':
        await _openCustomSheet(existingTemplate: tpl, rebuildWithAi: false);
        break;
      case 'rebuild':
        await _openCustomSheet(existingTemplate: tpl, rebuildWithAi: true);
        break;
      case 'delete':
        await _deleteCustomTemplate(tpl);
        break;
    }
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
      onSetDefault: (picked) => _setAsDefault(picked),
    );
    if (res == null || !mounted) return;

    if (res.action == CarouselDetailActionType.useTemplate) {
      Navigator.of(context).pop(tpl.copyWith(isFavorite: res.isFavorite));
    } else if (res.action == CarouselDetailActionType.setDefault) {
      await _setAsDefault(tpl);
    } else if (res.action == CarouselDetailActionType.deleteTemplate && !tpl.isSystem && projectId != null) {
      await CarouselV2Api.deleteCustomTemplate(ref, projectId: projectId, templateId: tpl.id);
      ref.invalidate(carouselTemplatesV2Provider);
    } else if (res.action == CarouselDetailActionType.editWithCli) {
      await _openCustomSheet(existingTemplate: tpl, rebuildWithAi: false);
    }
  }

  List<CarouselTemplateV2> _filterTemplates(List<CarouselTemplateV2> all) {
    final q = _searchQuery.trim().toLowerCase();
    return all.where((t) {
      if ((_selectedCategory == 'Default / Favorites' || _selectedCategory == 'Favorites') &&
          !t.isFavorite &&
          !t.isDefault) {
        return false;
      }
      if (_selectedCategory == 'My Custom' && t.isSystem) return false;
      if (_selectedCategory != 'All' &&
          _selectedCategory != 'Default / Favorites' &&
          _selectedCategory != 'Favorites' &&
          _selectedCategory != 'My Custom' &&
          t.category.toLowerCase() != _selectedCategory.toLowerCase()) {
        return false;
      }
      if (_selectedTier != 'all' && t.renderTier.toLowerCase() != _selectedTier) return false;
      if (q.isNotEmpty) {
        final hit = t.name.toLowerCase().contains(q) ||
            t.category.toLowerCase().contains(q) ||
            t.renderTierLabel.toLowerCase().contains(q) ||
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
                child: Text(
                  'Carousel Templates',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                ),
              ),
              FilledButton.tonalIcon(
                key: const Key('carouselPicker.customBtn'),
                onPressed: () => _openCustomSheet(),
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 17),
                label: const Text('Custom'),
              ),
            ],
          ),
        ),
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
          height: 36,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            scrollDirection: Axis.horizontal,
            itemCount: kCarouselRenderTiersV2.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final item = kCarouselRenderTiersV2[i];
              return ChoiceChip(
                key: Key('carouselPicker.tier.${item.$1}'),
                label: Text(item.$2, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                selected: _selectedTier == item.$1,
                onSelected: (_) => setState(() => _selectedTier = item.$1),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 38,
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
                avatar: (cat == 'Default / Favorites' || cat == 'Favorites')
                    ? const Icon(Icons.star_rounded, size: 14, color: Color(0xFFF59E0B))
                    : null,
                label: Text(cat, style: const TextStyle(fontSize: 12)),
                selected: selected,
                onSelected: (_) => setState(() => _selectedCategory = cat),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            children: [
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
                    childAspectRatio: 0.64,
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
                      onLongPress: () => _openCardMenu(tpl),
                      onMoreTap: () => _openCardMenu(tpl),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TemplateGalleryCard extends StatelessWidget {
  const _TemplateGalleryCard({
    required this.template,
    required this.selected,
    required this.headline,
    required this.body,
    required this.brandLabel,
    required this.onTap,
    this.onLongPress,
    this.onMoreTap,
  });

  final CarouselTemplateV2 template;
  final bool selected;
  final String headline;
  final String body;
  final String brandLabel;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMoreTap;

  @override
  Widget build(BuildContext context) {
    final spec = template.toCarouselDesignSpec();
    final hasPreviewUrl = template.previewSlideUrls.isNotEmpty;
    final hasCustomRefFallback = !template.isSystem && !hasPreviewUrl && template.referenceImageUrls.isNotEmpty;
    final bundledFirst = template.localPreviewAssets.firstOrNull;
    final fallbackWidget = Center(
      child: CarouselSlidePreviewCard(
        spec: spec,
        headline: template.sampleSlides.isNotEmpty ? template.sampleSlides.first.headline : headline,
        body: template.sampleSlides.isNotEmpty ? template.sampleSlides.first.body : body,
        brandLabel: brandLabel,
      ),
    );

    return InkWell(
      key: Key('carouselPicker.card.${template.id}'),
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      onLongPress: onLongPress,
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
                              errorBuilder: (_, _, _) => bundledFirst != null
                                  ? Image.asset(
                                      bundledFirst,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => fallbackWidget,
                                    )
                                  : fallbackWidget,
                            )
                          : hasCustomRefFallback
                          ? Image.network(
                              template.referenceImageUrls.first,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => fallbackWidget,
                            )
                          : (bundledFirst != null
                              ? Image.asset(
                                  bundledFirst,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => fallbackWidget,
                                )
                              : fallbackWidget),
                    ),
                  ),
                  if (template.isDefault)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Default ✓',
                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                    )
                  else if (template.isRecommended)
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
                  if (onMoreTap != null)
                    Positioned(
                      top: 2,
                      right: 2,
                      child: InkWell(
                        onTap: onMoreTap,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.more_vert_rounded, size: 14, color: Colors.white),
                        ),
                      ),
                    ),
                  if (template.isFavorite)
                    const Positioned(
                      bottom: 5,
                      right: 5,
                      child: Icon(Icons.star_rounded, size: 16, color: Color(0xFFF59E0B)),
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
              '${template.renderTierLabel} · ${template.aspectRatio} · ${template.slideCountDefault}s',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
            ),
            if (!template.isSystem) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 4,
                runSpacing: 3,
                children: [
                  if (template.defaultSkillIds.isNotEmpty)
                    _CardMiniBadge(label: '${template.defaultSkillIds.length} skills'),
                  if (template.useBrandIdentity)
                    const _CardMiniBadge(label: 'Brand ID', color: Color(0xFF0EA5E9)),
                  if (template.hasCapsule || template.useCount > 0)
                    _CardMiniBadge(
                      label: template.hasCapsule ? 'Mem ${template.capsuleRenderCount}' : '${template.useCount}x',
                      color: const Color(0xFF10B981),
                    ),
                ],
              ),
              if (template.referenceImageUrls.isNotEmpty) ...[
                const SizedBox(height: 4),
                SizedBox(
                  height: 18,
                  child: Row(
                    children: [
                      for (final refUrl in template.referenceImageUrls.take(4))
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: Image.network(
                              refUrl,
                              width: 18,
                              height: 18,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const SizedBox(width: 18, height: 18),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _CardMiniBadge extends StatelessWidget {
  const _CardMiniBadge({required this.label, this.color});
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: c)),
    );
  }
}
