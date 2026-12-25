import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../projects/project_provider.dart';
import 'carousel_slide_renderer.dart';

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
  final projectId = ref.watch(activeProjectProvider).valueOrNull?.id;
  try {
    final res = await ref.watch(apiClientProvider).get(
      '/api/v1/social-media/ai/carousel-templates',
      query: {if (projectId != null && projectId.isNotEmpty) 'projectId': projectId},
    );
    final raw = res['templates'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => CustomCarouselTemplate.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
  } catch (_) {}
  return const [];
});

/// Bottom sheet showing the 20 curated templates + user's custom AI templates
/// with live 4:5 previews and a "Create Your Template" flow.
Future<CarouselDesignSpec?> showCarouselTemplatePickerSheet(
  BuildContext context, {
  required CarouselDesignSpec currentSpec,
  String sampleHeadline = 'Stop losing viewers in the first 2 seconds',
  String sampleBody = 'Lead with tension, show proof fast, and keep every slide scannable.',
  String brandLabel = 'TRIMQA',
}) {
  return showModalBottomSheet<CarouselDesignSpec>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => _CarouselTemplatePickerSheet(
      currentSpec: currentSpec,
      sampleHeadline: sampleHeadline,
      sampleBody: sampleBody,
      brandLabel: brandLabel,
    ),
  );
}

class _CarouselTemplatePickerSheet extends ConsumerStatefulWidget {
  const _CarouselTemplatePickerSheet({
    required this.currentSpec,
    required this.sampleHeadline,
    required this.sampleBody,
    required this.brandLabel,
  });

  final CarouselDesignSpec currentSpec;
  final String sampleHeadline;
  final String sampleBody;
  final String brandLabel;

  @override
  ConsumerState<_CarouselTemplatePickerSheet> createState() => _CarouselTemplatePickerSheetState();
}

class _CarouselTemplatePickerSheetState extends ConsumerState<_CarouselTemplatePickerSheet> {
  bool _creatingCustom = false;
  final _nameCtl = TextEditingController();
  final _promptCtl = TextEditingController();
  CarouselDesignSpec? _previewSpec;
  bool _generatingPreview = false;
  bool _savingTemplate = false;
  String? _error;

  @override
  void dispose() {
    _nameCtl.dispose();
    _promptCtl.dispose();
    super.dispose();
  }

  Future<void> _generateLivePreview() async {
    final prompt = _promptCtl.text.trim();
    if (prompt.length < 3) {
      setState(() => _error = 'Describe colors, typography, mood, and layout (min 3 chars).');
      return;
    }
    setState(() {
      _generatingPreview = true;
      _error = null;
    });
    try {
      final res = await ref.read(apiClientProvider).post(
        '/api/v1/social-media/ai/carousel-templates/preview',
        body: {
          'prompt': prompt,
          'slides': [
            {'index': 1, 'role': 'hook', 'headline': widget.sampleHeadline, 'body': widget.sampleBody},
          ],
        },
      );
      if (res['designSpec'] is Map && mounted) {
        final spec = CarouselDesignSpec.fromJson(Map<String, dynamic>.from(res['designSpec'] as Map));
        setState(() => _previewSpec = spec);
      }
    } catch (e) {
      if (mounted) {
        // Fallback local deterministic preview if offline
        final lower = prompt.toLowerCase();
        final matched = CarouselDesignSpec.presets.firstWhere(
          (p) => lower.contains(p.presetId.replaceAll('_', ' ')) || lower.contains((p.designSummary ?? '').toLowerCase()),
          orElse: () => CarouselDesignSpec.presets[2],
        );
        setState(() {
          _previewSpec = CarouselDesignSpec(
            presetId: 'custom_preview',
            theme: matched.theme,
            layoutStyle: matched.layoutStyle,
            visualMotif: matched.visualMotif,
            background: matched.background,
            surface: matched.surface,
            ink: matched.ink,
            accent: matched.accent,
            secondaryAccent: matched.secondaryAccent,
            userPrompt: prompt,
            designSummary: _nameCtl.text.trim().isNotEmpty ? _nameCtl.text.trim() : 'Custom Style Preview',
          );
          _error = null;
        });
      }
    } finally {
      if (mounted) setState(() => _generatingPreview = false);
    }
  }

  Future<void> _saveAndUseCustomTemplate() async {
    final name = _nameCtl.text.trim();
    final prompt = _promptCtl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Enter a template name to save.');
      return;
    }
    if (_previewSpec == null) {
      await _generateLivePreview();
      if (_previewSpec == null) return;
    }
    setState(() {
      _savingTemplate = true;
      _error = null;
    });
    try {
      final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
      final res = await ref.read(apiClientProvider).post(
        '/api/v1/social-media/ai/carousel-templates',
        body: {
          'name': name,
          'prompt': prompt.isNotEmpty ? prompt : name,
          if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
          if (_previewSpec != null)
            'designSpec': {
              'presetId': _previewSpec!.presetId,
              'theme': _previewSpec!.theme,
              'layoutStyle': _previewSpec!.layoutStyle,
              'visualMotif': _previewSpec!.visualMotif,
              'palette': {
                'background': '#${_previewSpec!.background.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}',
                'surface': '#${_previewSpec!.surface.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}',
                'ink': '#${_previewSpec!.ink.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}',
                'accent': '#${_previewSpec!.accent.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}',
              },
              'showIcons': _previewSpec!.showIcons,
              'slideIcons': _previewSpec!.slideIcons,
              'showSlideNumber': _previewSpec!.showSlideNumber,
              'showProgressBar': _previewSpec!.showProgressBar,
              'showSwipeHint': _previewSpec!.showSwipeHint,
              'alignment': _previewSpec!.alignment,
              'designSummary': name,
              'userPrompt': prompt,
            },
        },
      );
      ref.invalidate(customCarouselTemplatesProvider);
      CarouselDesignSpec finalSpec = _previewSpec!;
      if (res['template'] is Map && (res['template'] as Map)['designSpec'] is Map) {
        finalSpec = CarouselDesignSpec.fromJson(
          Map<String, dynamic>.from((res['template'] as Map)['designSpec'] as Map),
        );
      }
      if (mounted) Navigator.of(context).pop(finalSpec);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _savingTemplate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final customAsync = ref.watch(customCarouselTemplatesProvider);
    final customList = customAsync.valueOrNull ?? const <CustomCarouselTemplate>[];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      maxChildSize: 0.96,
      minChildSize: 0.55,
      builder: (_, scrollCtl) => ListView(
        controller: scrollCtl,
        padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.of(context).viewInsets.bottom + 28),
        children: [
          const AppSheetGrabHandle(),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.style_rounded, color: AppTheme.primary, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Carousel Templates',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              TextButton.icon(
                key: const Key('carousel.createTemplateToggle'),
                onPressed: () => setState(() {
                  _creatingCustom = !_creatingCustom;
                  _error = null;
                }),
                icon: Icon(_creatingCustom ? Icons.close_rounded : Icons.add_rounded, size: 17),
                label: Text(_creatingCustom ? 'Close' : 'Create Your Template'),
              ),
            ],
          ),

          if (_creatingCustom) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.primary.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Create Custom Template with AI',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('carousel.customTemplatePrompt'),
                    controller: _promptCtl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      hintText: 'Describe layout, colors, vibe & handle (e.g. "White & orange studio stripe, bold black headline, @myhandle")',
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    key: const Key('carousel.previewCustomTemplate'),
                    onPressed: _generatingPreview ? null : _generateLivePreview,
                    icon: _generatingPreview
                        ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_awesome_rounded, size: 17),
                    label: Text(_generatingPreview ? 'Generating Live Preview…' : 'Create & Preview'),
                  ),
                  if (_previewSpec != null) ...[
                    const SizedBox(height: 14),
                    Center(
                      child: SizedBox(
                        width: 184,
                        child: CarouselSlidePreviewCard(
                          spec: _previewSpec!,
                          headline: widget.sampleHeadline,
                          body: widget.sampleBody,
                          brandLabel: widget.brandLabel,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('carousel.customTemplateName'),
                      controller: _nameCtl,
                      decoration: const InputDecoration(
                        labelText: 'Template Name',
                        hintText: 'e.g. My Clean Studio Orange',
                        isDense: true,
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const Key('carousel.saveCustomTemplate'),
                      onPressed: _savingTemplate ? null : _saveAndUseCustomTemplate,
                      icon: _savingTemplate
                          ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.bookmark_add_rounded, size: 18),
                      label: Text(_savingTemplate ? 'Saving Template…' : 'Save Template'),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
                  ],
                ],
              ),
            ),
          ],

          if (customList.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'My Saved Templates (${customList.length})',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 10),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: customList.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.68,
              ),
              itemBuilder: (_, idx) {
                final tpl = customList[idx];
                final isSelected = widget.currentSpec.presetId == tpl.designSpec.presetId ||
                    widget.currentSpec.designSummary == tpl.name;
                return _TemplateGridItem(
                  label: tpl.name,
                  spec: tpl.designSpec,
                  selected: isSelected,
                  headline: widget.sampleHeadline,
                  body: widget.sampleBody,
                  brandLabel: widget.brandLabel,
                  onTap: () => Navigator.of(context).pop(tpl.designSpec),
                  onDelete: () async {
                    try {
                      final projectId = ref.read(activeProjectProvider).valueOrNull?.id;
                      await ref.read(apiClientProvider).delete(
                        '/api/v1/social-media/ai/carousel-templates/${tpl.id}${projectId != null && projectId.isNotEmpty ? '?projectId=$projectId' : ''}',
                      );
                      ref.invalidate(customCarouselTemplatesProvider);
                    } catch (_) {}
                  },
                );
              },
            ),
          ],

          const SizedBox(height: 16),
          Text(
            'Built-In Templates (${CarouselDesignSpec.presets.length})',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: CarouselDesignSpec.presets.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 0.68,
            ),
            itemBuilder: (_, idx) {
              final spec = CarouselDesignSpec.presets[idx];
              final isSelected = widget.currentSpec.presetId == spec.presetId;
              return _TemplateGridItem(
                label: spec.designSummary ?? spec.presetId,
                spec: spec,
                selected: isSelected,
                headline: widget.sampleHeadline,
                body: widget.sampleBody,
                brandLabel: widget.brandLabel,
                onTap: () => Navigator.of(context).pop(spec),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _TemplateGridItem extends StatelessWidget {
  const _TemplateGridItem({
    required this.label,
    required this.spec,
    required this.selected,
    required this.headline,
    required this.body,
    required this.brandLabel,
    required this.onTap,
    this.onDelete,
  });

  final String label;
  final CarouselDesignSpec spec;
  final bool selected;
  final String headline;
  final String body;
  final String brandLabel;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return InkWell(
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
              child: Center(
                child: CarouselSlidePreviewCard(
                  spec: spec,
                  headline: headline,
                  body: body,
                  brandLabel: brandLabel,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: spec.accent, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppTheme.primary : AppTheme.textPrimary,
                    ),
                  ),
                ),
                if (onDelete != null)
                  GestureDetector(
                    onTap: onDelete,
                    child: Icon(Icons.delete_outline_rounded, size: 16, color: AppTheme.error),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
