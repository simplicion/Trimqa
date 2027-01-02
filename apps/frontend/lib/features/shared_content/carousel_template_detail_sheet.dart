import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'carousel_v2_models.dart';

enum CarouselDetailActionType { useTemplate, setDefault, editWithCli, deleteTemplate }

class CarouselTemplateDetailResult {
  const CarouselTemplateDetailResult({
    required this.action,
    required this.isFavorite,
  });

  final CarouselDetailActionType action;
  final bool isFavorite;
}

/// Opens a Contentdrips-style full template preview sheet with a horizontally scrollable
/// PageView across all 5-6 sample slides of the template, Favorite toggle, and Use action.
Future<CarouselTemplateDetailResult?> showCarouselTemplateDetailSheet(
  BuildContext context, {
  required CarouselTemplateV2 template,
  String? customHeadline,
  String? customBrandLabel,
  Future<bool> Function(bool nextFavorite)? onToggleFavorite,
  Future<void> Function(CarouselTemplateV2 template)? onSetDefault,
}) {
  return showModalBottomSheet<CarouselTemplateDetailResult>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.9,
      child: CarouselTemplateDetailSheet(
        template: template,
        customHeadline: customHeadline,
        customBrandLabel: customBrandLabel,
        onToggleFavorite: onToggleFavorite,
        onSetDefault: onSetDefault,
      ),
    ),
  );
}

class CarouselTemplateDetailSheet extends StatefulWidget {
  const CarouselTemplateDetailSheet({
    super.key,
    required this.template,
    this.customHeadline,
    this.customBrandLabel,
    this.onToggleFavorite,
    this.onSetDefault,
  });

  final CarouselTemplateV2 template;
  final String? customHeadline;
  final String? customBrandLabel;
  final Future<bool> Function(bool nextFavorite)? onToggleFavorite;
  final Future<void> Function(CarouselTemplateV2 template)? onSetDefault;

  @override
  State<CarouselTemplateDetailSheet> createState() => _CarouselTemplateDetailSheetState();
}

class _CarouselTemplateDetailSheetState extends State<CarouselTemplateDetailSheet> {
  late final PageController _pageController;
  int _pageIndex = 0;
  late bool _isFavorite;
  late bool _isDefault = widget.template.isDefault;
  bool _savingFav = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(viewportFraction: 0.84);
    _isFavorite = widget.template.isFavorite;
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _toggleFav() async {
    if (_savingFav) return;
    final next = !_isFavorite;
    setState(() {
      _isFavorite = next;
      _savingFav = true;
    });
    try {
      if (widget.onToggleFavorite != null) {
        final confirmed = await widget.onToggleFavorite!(next);
        if (mounted) setState(() => _isFavorite = confirmed);
      }
    } catch (_) {
      if (mounted) setState(() => _isFavorite = !next);
    } finally {
      if (mounted) setState(() => _savingFav = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tpl = widget.template;
    final hasUrls = tpl.previewSlideUrls.isNotEmpty;
    final localAssets = tpl.localPreviewAssets;
    final slideCount = hasUrls
        ? tpl.previewSlideUrls.length
        : (localAssets.isNotEmpty
            ? localAssets.length
            : (tpl.sampleSlides.isNotEmpty ? tpl.sampleSlides.length : tpl.slideCountDefault));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        const Center(child: AppSheetGrabHandle()),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            tpl.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${tpl.category} · $slideCount slides',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (tpl.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        tpl.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                key: const Key('carouselDetail.setDefaultBtn'),
                tooltip: _isDefault ? 'Default template' : 'Set as default template',
                onPressed: () async {
                  setState(() => _isDefault = true);
                  if (widget.onSetDefault != null) {
                    await widget.onSetDefault!(tpl);
                  } else if (mounted) {
                    Navigator.of(context).pop(
                      CarouselTemplateDetailResult(
                        action: CarouselDetailActionType.setDefault,
                        isFavorite: _isFavorite,
                      ),
                    );
                  }
                },
                icon: Icon(
                  _isDefault ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  color: _isDefault ? AppTheme.primary : AppTheme.textSecondary,
                ),
              ),
              IconButton(
                key: const Key('carouselDetail.favoriteBtn'),
                tooltip: _isFavorite ? 'Remove favorite' : 'Favorite template',
                onPressed: _toggleFav,
                icon: Icon(
                  _isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: _isFavorite ? const Color(0xFFF59E0B) : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Text(
                'Swipe to preview slides (${_pageIndex + 1} / $slideCount)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
              ),
              const Spacer(),
              if (tpl.supportsCutouts)
                _FeatureTag(label: 'Cutouts'),
              if (tpl.supportsPanoramic) ...[
                const SizedBox(width: 6),
                _FeatureTag(label: 'Panoramic'),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: PageView.builder(
            key: const Key('carouselDetail.slidePageView'),
            controller: _pageController,
            itemCount: slideCount,
            onPageChanged: (i) => setState(() => _pageIndex = i),
            itemBuilder: (_, idx) {
              final sampleFallback = _SampleSlideFrame(
                template: tpl,
                slide: idx < tpl.sampleSlides.length
                    ? tpl.sampleSlides[idx]
                    : CarouselSampleSlideV2(
                        index: idx,
                        layout: 'bullets',
                        eyebrow: 'SLIDE ${idx + 1}',
                        headline: idx == 0 && (widget.customHeadline?.isNotEmpty == true)
                            ? widget.customHeadline!
                            : tpl.name,
                        body: tpl.description,
                        footerHandle: widget.customBrandLabel ?? '@yourbrand',
                      ),
                overrideFirstHeadline: idx == 0 ? widget.customHeadline : null,
                overrideBrandLabel: widget.customBrandLabel,
              );
              final bundled = idx < localAssets.length ? localAssets[idx] : null;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: AspectRatio(
                  aspectRatio: tpl.aspectRatio == '1:1' ? 1.0 : 4 / 5,
                  child: hasUrls
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Image.network(
                            tpl.previewSlideUrls[idx],
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => bundled != null
                                ? Image.asset(bundled, fit: BoxFit.cover, errorBuilder: (_, _, _) => sampleFallback)
                                : sampleFallback,
                          ),
                        )
                      : (bundled != null
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(18),
                              child: Image.asset(bundled, fit: BoxFit.cover, errorBuilder: (_, _, _) => sampleFallback),
                            )
                          : sampleFallback),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (int i = 0; i < slideCount; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: _pageIndex == i ? 20 : 7,
                height: 7,
                decoration: BoxDecoration(
                  color: _pageIndex == i ? AppTheme.primary : AppTheme.borderSubtle,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Row(
            children: [
              if (!tpl.isSystem) ...[
                IconButton.outlined(
                  key: const Key('carouselDetail.deleteBtn'),
                  tooltip: 'Delete custom template',
                  onPressed: () => Navigator.of(context).pop(
                    CarouselTemplateDetailResult(
                      action: CarouselDetailActionType.deleteTemplate,
                      isFavorite: _isFavorite,
                    ),
                  ),
                  icon: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const Key('carouselDetail.editCliBtn'),
                  onPressed: () => Navigator.of(context).pop(
                    CarouselTemplateDetailResult(
                      action: CarouselDetailActionType.editWithCli,
                      isFavorite: _isFavorite,
                    ),
                  ),
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                  label: const Text('Edit'),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FilledButton.icon(
                  key: const Key('carouselDetail.useTemplateBtn'),
                  onPressed: () => Navigator.of(context).pop(
                    CarouselTemplateDetailResult(
                      action: CarouselDetailActionType.useTemplate,
                      isFavorite: _isFavorite,
                    ),
                  ),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Use This Template'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FeatureTag extends StatelessWidget {
  const _FeatureTag({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
      ),
    );
  }
}

/// Renders rich native preview card for each archetype slide (including Business Color-Block
/// & Scrapbook Journal grid paper with binder clip).
class _SampleSlideFrame extends StatelessWidget {
  const _SampleSlideFrame({
    required this.template,
    required this.slide,
    this.overrideFirstHeadline,
    this.overrideBrandLabel,
  });

  final CarouselTemplateV2 template;
  final CarouselSampleSlideV2 slide;
  final String? overrideFirstHeadline;
  final String? overrideBrandLabel;

  @override
  Widget build(BuildContext context) {
    final t = template.designTokens;
    final headline = (overrideFirstHeadline?.isNotEmpty == true) ? overrideFirstHeadline! : slide.headline;
    final brand = (overrideBrandLabel?.isNotEmpty == true) ? overrideBrandLabel! : slide.footerHandle;
    final isScrapbook = template.archetypeKey == 'scrapbook_collage_panoramic';
    final isColorBlock = template.archetypeKey == 'business_colorblock_cutout';

    if (isScrapbook) {
      return Container(
        decoration: BoxDecoration(
          color: t.bgColor,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 14, offset: const Offset(0, 6))],
        ),
        padding: const EdgeInsets.all(14),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                color: t.surfaceColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFCBD5E1)),
              ),
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: t.accentColor,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      slide.eyebrow,
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    headline,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      fontStyle: FontStyle.italic,
                      height: 1.15,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (slide.body.isNotEmpty)
                    Text(
                      slide.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, height: 1.4, color: Color(0xFF334155)),
                    ),
                  if (slide.bullets.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final b in slide.bullets.take(3))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• $b', style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B))),
                      ),
                  ],
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(brand, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569))),
                      Text(slide.ctaLabel ?? 'Swipe ->', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0F766E))),
                    ],
                  ),
                ],
              ),
            ),
            Positioned(
              top: -6,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  width: 36,
                  height: 12,
                  decoration: BoxDecoration(
                    color: const Color(0xFF334155),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (isColorBlock) {
      return Container(
        decoration: BoxDecoration(
          color: t.bgColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 12, offset: const Offset(0, 6))],
        ),
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: const Color(0xFFEEF2FF), borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    slide.eyebrow,
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: t.accentColor),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(color: t.secondaryColor, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    '0${slide.index + 1}',
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              headline,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                height: 1.12,
                color: t.accentColor,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: slide.index.isEven ? t.secondaryColor : t.accentColor,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (slide.body.isNotEmpty)
                      Text(
                        slide.body,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          height: 1.38,
                          color: slide.index.isEven ? const Color(0xFF0F172A) : Colors.white,
                        ),
                      ),
                    for (final b in slide.bullets.take(3))
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(
                          '+ $b',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: slide.index.isEven ? const Color(0xFF0F172A) : Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(brand, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(color: t.accentColor, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    slide.ctaLabel ?? 'Swipe ->',
                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: t.bgColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: t.accentColor.withValues(alpha: 0.25)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 12, offset: const Offset(0, 6))],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: t.accentColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              slide.eyebrow,
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: t.accentColor),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            headline,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              height: 1.14,
              color: t.inkColor,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: t.surfaceColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: t.accentColor.withValues(alpha: 0.16)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (slide.body.isNotEmpty)
                  Text(
                    slide.body,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: t.inkColor.withValues(alpha: 0.88)),
                  ),
                for (final b in slide.bullets.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(
                      '• $b',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: t.inkColor.withValues(alpha: 0.86)),
                    ),
                  ),
              ],
            ),
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(brand, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: t.inkColor.withValues(alpha: 0.65))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: t.accentColor,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  slide.ctaLabel ?? 'Swipe ->',
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
