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
  String _searchQuery = '';
  final _searchCtl = TextEditingController();

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _openCustomSheet({
    String? initialName,
    String? initialPrompt,
    List<String> initialReferenceUrls = const [],
  }) async {
    final session = await showCustomCarouselTemplateSheet(
      context,
      initialName: initialName,
      initialPrompt: initialPrompt,
      initialReferenceUrls: initialReferenceUrls,
    );
    if (!mounted) return;
    if (session != null) {
      ref.invalidate(carouselTemplatesV2Provider);
      setState(() => _selectedCategory = 'My Custom');
      if (session.isCompleted && session.templateId != null) {
        try {
          final fresh = await ref.refresh(carouselTemplatesV2Provider.future);
          if (!mounted) return;
          final built = fresh.templates.where((t) => t.id == session.templateId).firstOrNull;
          if (built != null) {
            unawaited(_openTemplateDetail(built));
          }
        } catch (_) {}
      }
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
    );
    if (res == null || !mounted) return;

    if (res.action == CarouselDetailActionType.useTemplate) {
      Navigator.of(context).pop(tpl.copyWith(isFavorite: res.isFavorite));
    } else if (res.action == CarouselDetailActionType.deleteTemplate && !tpl.isSystem && projectId != null) {
      await CarouselV2Api.deleteCustomTemplate(ref, projectId: projectId, templateId: tpl.id);
      ref.invalidate(carouselTemplatesV2Provider);
    } else if (res.action == CarouselDetailActionType.editWithCli) {
      await _openCustomSheet(
        initialName: '${tpl.name} v2',
        initialPrompt: tpl.description,
        initialReferenceUrls: tpl.referenceImageUrls,
      );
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
                      'Tap any template to swipe 5–6 sample slides or create a custom template.',
                      style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                    ),
                  ],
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
                          : (bundledFirst != null
                              ? Image.asset(
                                  bundledFirst,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => fallbackWidget,
                                )
                              : fallbackWidget),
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
