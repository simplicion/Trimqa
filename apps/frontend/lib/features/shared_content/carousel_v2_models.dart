import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/providers.dart';
import '../projects/project_provider.dart';
import 'carousel_slide_renderer.dart';

String resolveCarouselMediaUrl(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return s;
  if (s.startsWith('http://') || s.startsWith('https://')) return s;
  final base = AppConfig.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
  return s.startsWith('/') ? '$base$s' : '$base/$s';
}

const kCarouselCategoriesV2 = <String>[
  'All',
  'Default / Favorites',
  'Educational',
  'Storyteller',
  'Comparison',
  'Data',
  'Quote',
  'Scrapbook',
  'Product',
  'My Custom',
];

const kCarouselRenderTiersV2 = <(String key, String label)>[
  ('all', 'All Tiers'),
  ('fast', 'Fast'),
  ('pro_visual', 'Pro Visual'),
  ('brand_custom', 'Brand Custom'),
];

class CarouselSampleSlideV2 {
  const CarouselSampleSlideV2({
    required this.index,
    required this.layout,
    required this.eyebrow,
    required this.headline,
    required this.body,
    required this.footerHandle,
    this.highlightWords = const [],
    this.bullets = const [],
    this.ctaLabel,
  });

  final int index;
  final String layout;
  final String eyebrow;
  final String headline;
  final String body;
  final String footerHandle;
  final List<String> highlightWords;
  final List<String> bullets;
  final String? ctaLabel;

  factory CarouselSampleSlideV2.fromJson(Map<String, dynamic> j, [int fallbackIndex = 0]) {
    return CarouselSampleSlideV2(
      index: (j['index'] is num) ? (j['index'] as num).toInt() : fallbackIndex,
      layout: (j['layout'] ?? 'bullets').toString(),
      eyebrow: (j['eyebrow'] ?? '').toString(),
      headline: (j['headline'] ?? '').toString(),
      body: (j['body'] ?? '').toString(),
      footerHandle: (j['footerHandle'] ?? '@trimqa').toString(),
      highlightWords: j['highlightWords'] is List
          ? (j['highlightWords'] as List).map((e) => e.toString()).toList()
          : const [],
      bullets: j['bullets'] is List ? (j['bullets'] as List).map((e) => e.toString()).toList() : const [],
      ctaLabel: j['ctaLabel']?.toString(),
    );
  }
}

class CarouselDesignTokensV2 {
  const CarouselDesignTokensV2({
    required this.bgHex,
    required this.surfaceHex,
    required this.accentHex,
    required this.secondaryHex,
    required this.textHex,
    required this.headlineFont,
    required this.bodyFont,
    required this.styleTag,
  });

  final String bgHex;
  final String surfaceHex;
  final String accentHex;
  final String secondaryHex;
  final String textHex;
  final String headlineFont;
  final String bodyFont;
  final String styleTag;

  Color get bgColor => _parseHex(bgHex, const Color(0xFFFFFFFF));
  Color get surfaceColor => _parseHex(surfaceHex, const Color(0xFFF3F4F6));
  Color get accentColor => _parseHex(accentHex, const Color(0xFF311B92));
  Color get secondaryColor => _parseHex(secondaryHex, const Color(0xFFB8EB48));
  Color get inkColor => _parseHex(textHex, const Color(0xFF111827));

  static Color _parseHex(String raw, Color fallback) {
    final s = raw.trim();
    final m = RegExp(r'^#([0-9A-Fa-f]{6})$').firstMatch(s);
    if (m == null) return fallback;
    return Color(int.parse('FF${m.group(1)}', radix: 16));
  }

  factory CarouselDesignTokensV2.fromJson(Map<String, dynamic> j) {
    return CarouselDesignTokensV2(
      bgHex: (j['bgHex'] ?? j['bg'] ?? '#FFFFFF').toString(),
      surfaceHex: (j['surfaceHex'] ?? j['surface'] ?? '#F3F4F6').toString(),
      accentHex: (j['accentHex'] ?? j['accent'] ?? '#311B92').toString(),
      secondaryHex: (j['secondaryHex'] ?? j['secondary'] ?? '#B8EB48').toString(),
      textHex: (j['textHex'] ?? j['text'] ?? '#111827').toString(),
      headlineFont: (j['headlineFont'] ?? 'Plus Jakarta Sans').toString(),
      bodyFont: (j['bodyFont'] ?? 'Inter').toString(),
      styleTag: (j['styleTag'] ?? 'Modern Carousel').toString(),
    );
  }
}

class CarouselTemplateV2 {
  const CarouselTemplateV2({
    required this.id,
    required this.archetypeKey,
    required this.name,
    required this.category,
    required this.description,
    required this.aspectRatio,
    required this.slideCountDefault,
    required this.isSystem,
    required this.isFavorite,
    required this.isRecommended,
    required this.avgPerformanceScore,
    required this.supportsCutouts,
    required this.supportsPanoramic,
    required this.designTokens,
    required this.sampleSlides,
    this.renderTier = 'pro_visual',
    this.colorGuidelines = '',
    this.useBrandIdentity = true,
    this.defaultSkillIds = const [],
    this.linkedCharacterId,
    this.useStockPhotos = true,
    this.useCutouts = true,
    this.usePanoramic = false,
    this.generatePdf = true,
    this.toolOverrides = const {},
    this.isDefault = false,
    this.useCount = 0,
    this.hasCapsule = false,
    this.capsuleRenderCount = 0,
    this.learnedSummaryMd = '',
    this.previewSlideUrls = const [],
    this.referenceImageUrls = const [],
    this.referenceAssetIds = const [],
    this.generatedByProvider,
  });

  final String id;
  final String archetypeKey;
  final String name;
  final String category;
  final String description;
  final String aspectRatio;
  final int slideCountDefault;
  final bool isSystem;
  final bool isFavorite;
  final bool isRecommended;
  final double avgPerformanceScore;
  final bool supportsCutouts;
  final bool supportsPanoramic;
  final CarouselDesignTokensV2 designTokens;
  final List<CarouselSampleSlideV2> sampleSlides;
  final String renderTier;
  final String colorGuidelines;
  final bool useBrandIdentity;
  final List<String> defaultSkillIds;
  final String? linkedCharacterId;
  final bool useStockPhotos;
  final bool useCutouts;
  final bool usePanoramic;
  final bool generatePdf;
  final Map<String, dynamic> toolOverrides;
  final bool isDefault;
  final int useCount;
  final bool hasCapsule;
  final int capsuleRenderCount;
  final String learnedSummaryMd;
  final List<String> previewSlideUrls;
  final List<String> referenceImageUrls;
  final List<String> referenceAssetIds;
  final String? generatedByProvider;

  String get renderTierLabel {
    switch (renderTier.toLowerCase()) {
      case 'fast':
        return 'Fast';
      case 'brand_custom':
        return 'Brand Custom';
      default:
        return 'Pro Visual';
    }
  }

  int get totalPreviewCount =>
      previewSlideUrls.isNotEmpty
          ? previewSlideUrls.length
          : (localPreviewAssets.isNotEmpty ? localPreviewAssets.length : sampleSlides.length);

  /// Bundled Playwright-rendered flagship PNG/WebP previews shipped offline inside the app.
  List<String> get localPreviewAssets {
    if (!isSystem) return const [];
    final count = sampleSlides.isNotEmpty ? sampleSlides.length : slideCountDefault;
    return [
      for (int i = 0; i < count.clamp(1, 6); i++)
        'assets/carousel_previews/${archetypeKey}_s${i + 1}.webp',
    ];
  }

  CarouselDesignSpec toCarouselDesignSpec() {
    return CarouselDesignSpec(
      presetId: archetypeKey == 'custom_html' ? id : archetypeKey,
      theme: archetypeKey,
      layoutStyle: supportsCutouts ? 'split_header' : 'classic_card',
      visualMotif: supportsPanoramic ? 'paper_grain' : 'orb_glow',
      background: designTokens.bgColor,
      surface: designTokens.surfaceColor,
      ink: designTokens.inkColor,
      accent: designTokens.accentColor,
      secondaryAccent: designTokens.secondaryColor,
      designSummary: name,
      userPrompt: description,
    );
  }

  CarouselTemplateV2 copyWith({bool? isFavorite, bool? isDefault}) {
    return CarouselTemplateV2(
      id: id,
      archetypeKey: archetypeKey,
      name: name,
      category: category,
      description: description,
      aspectRatio: aspectRatio,
      slideCountDefault: slideCountDefault,
      isSystem: isSystem,
      isFavorite: isFavorite ?? this.isFavorite,
      isRecommended: isRecommended,
      avgPerformanceScore: avgPerformanceScore,
      supportsCutouts: supportsCutouts,
      supportsPanoramic: supportsPanoramic,
      designTokens: designTokens,
      sampleSlides: sampleSlides,
      renderTier: renderTier,
      colorGuidelines: colorGuidelines,
      useBrandIdentity: useBrandIdentity,
      defaultSkillIds: defaultSkillIds,
      linkedCharacterId: linkedCharacterId,
      useStockPhotos: useStockPhotos,
      useCutouts: useCutouts,
      usePanoramic: usePanoramic,
      generatePdf: generatePdf,
      toolOverrides: toolOverrides,
      isDefault: isDefault ?? this.isDefault,
      useCount: useCount,
      hasCapsule: hasCapsule,
      capsuleRenderCount: capsuleRenderCount,
      learnedSummaryMd: learnedSummaryMd,
      previewSlideUrls: previewSlideUrls,
      referenceImageUrls: referenceImageUrls,
      referenceAssetIds: referenceAssetIds,
      generatedByProvider: generatedByProvider,
    );
  }

  factory CarouselTemplateV2.fromJson(Map<String, dynamic> j) {
    final rawSlides = j['sampleSlides'] is List ? (j['sampleSlides'] as List) : const [];
    final parsedSlides = <CarouselSampleSlideV2>[];
    for (int i = 0; i < rawSlides.length; i++) {
      final item = rawSlides[i];
      if (item is Map) {
        parsedSlides.add(CarouselSampleSlideV2.fromJson(Map<String, dynamic>.from(item), i));
      }
    }
    return CarouselTemplateV2(
      id: (j['id'] ?? '').toString(),
      archetypeKey: (j['archetypeKey'] ?? 'editorial_bold').toString(),
      name: (j['name'] ?? 'Carousel Template').toString(),
      category: (j['category'] ?? 'Educational').toString(),
      description: (j['description'] ?? '').toString(),
      aspectRatio: (j['aspectRatio'] ?? '4:5').toString(),
      slideCountDefault: (j['slideCountDefault'] is num) ? (j['slideCountDefault'] as num).toInt() : 6,
      isSystem: j['isSystem'] == true,
      isFavorite: j['isFavorite'] == true,
      isRecommended: j['isRecommended'] == true,
      avgPerformanceScore: (j['avgPerformanceScore'] is num) ? (j['avgPerformanceScore'] as num).toDouble() : 0.0,
      supportsCutouts: j['supportsCutouts'] == true,
      supportsPanoramic: j['supportsPanoramic'] == true,
      designTokens: CarouselDesignTokensV2.fromJson(
        j['designTokens'] is Map ? Map<String, dynamic>.from(j['designTokens'] as Map) : const {},
      ),
      sampleSlides: parsedSlides,
      renderTier: (j['renderTier'] ?? 'pro_visual').toString(),
      colorGuidelines: (j['colorGuidelines'] ?? '').toString(),
      useBrandIdentity: j['useBrandIdentity'] != false,
      defaultSkillIds: j['defaultSkillIds'] is List
          ? (j['defaultSkillIds'] as List).map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
          : const [],
      linkedCharacterId: j['linkedCharacterId']?.toString(),
      useStockPhotos: j['useStockPhotos'] != false,
      useCutouts: j['useCutouts'] != false,
      usePanoramic: j['usePanoramic'] == true,
      generatePdf: j['generatePdf'] != false,
      toolOverrides: j['toolOverrides'] is Map
          ? Map<String, dynamic>.from(j['toolOverrides'] as Map)
          : const {},
      isDefault: j['isDefault'] == true,
      useCount: (j['useCount'] is num) ? (j['useCount'] as num).toInt() : 0,
      hasCapsule: j['hasCapsule'] == true,
      capsuleRenderCount: (j['capsuleRenderCount'] is num) ? (j['capsuleRenderCount'] as num).toInt() : 0,
      learnedSummaryMd: (j['learnedSummaryMd'] ?? '').toString(),
      previewSlideUrls: j['previewSlideUrls'] is List
          ? (j['previewSlideUrls'] as List)
              .map((e) => resolveCarouselMediaUrl(e.toString()))
              .where((u) => u.isNotEmpty)
              .toList()
          : const [],
      referenceImageUrls: j['referenceImageUrls'] is List
          ? (j['referenceImageUrls'] as List).map((e) => e.toString()).where((u) => u.isNotEmpty).toList()
          : const [],
      referenceAssetIds: j['referenceAssetIds'] is List
          ? (j['referenceAssetIds'] as List).map((e) => e.toString()).where((u) => u.isNotEmpty).toList()
          : const [],
      generatedByProvider: j['generatedByProvider']?.toString(),
    );
  }
}

class CarouselRenderSessionV2 {
  const CarouselRenderSessionV2({
    required this.id,
    required this.kind,
    required this.status,
    required this.progressPercent,
    required this.progressMessage,
    required this.provider,
    required this.format,
    required this.slideCount,
    this.topicOrPrompt = '',
    this.templateId,
    this.pieceId,
    this.postId,
    this.slideUrls = const [],
    this.pdfUrl,
    this.libraryFolderId,
    this.errorMessage,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String kind;
  final String status;
  final int progressPercent;
  final String progressMessage;
  final String provider;
  final String format;
  final int slideCount;
  final String topicOrPrompt;
  final String? templateId;
  final String? pieceId;
  final String? postId;
  final List<String> slideUrls;
  final String? pdfUrl;
  final String? libraryFolderId;
  final String? errorMessage;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isCompleted => status == 'completed';
  bool get isFailed => status == 'failed';
  bool get isFinished => isCompleted || isFailed;
  bool get isActive => !isFinished;

  factory CarouselRenderSessionV2.fromJson(Map<String, dynamic> j) {
    DateTime? parseDt(Object? raw) {
      final s = raw?.toString();
      return (s == null || s.isEmpty) ? null : DateTime.tryParse(s);
    }

    return CarouselRenderSessionV2(
      id: (j['id'] ?? '').toString(),
      kind: (j['kind'] ?? 'render_carousel').toString(),
      status: (j['status'] ?? 'queued').toString(),
      progressPercent: (j['progressPercent'] is num) ? (j['progressPercent'] as num).toInt() : 0,
      progressMessage: (j['progressMessage'] ?? '').toString(),
      provider: (j['provider'] ?? 'ANTIGRAVITY').toString(),
      format: (j['format'] ?? 'portrait').toString(),
      slideCount: (j['slideCount'] is num) ? (j['slideCount'] as num).toInt() : 6,
      topicOrPrompt: (j['topicOrPrompt'] ?? '').toString(),
      templateId: j['templateId']?.toString(),
      pieceId: j['pieceId']?.toString(),
      postId: j['postId']?.toString(),
      slideUrls: j['slideUrlsJson'] is List
          ? (j['slideUrlsJson'] as List).map((e) => e.toString()).where((u) => u.isNotEmpty).toList()
          : const [],
      pdfUrl: j['pdfUrl']?.toString(),
      libraryFolderId: j['libraryFolderId']?.toString(),
      errorMessage: j['errorMessage']?.toString(),
      createdAt: parseDt(j['createdAt']),
      updatedAt: parseDt(j['updatedAt']),
    );
  }
}

/// Offline-safe built-in copy of the 10 flagship Carousel Engine v2 archetypes (each with 5-6 sample slides).
List<CarouselTemplateV2> buildOfflineFlagshipTemplatesV2() {
  List<CarouselSampleSlideV2> buildDeck(String eyebrow, List<(String h, String b, List<String> bul, String? cta)> rows) {
    return [
      for (int i = 0; i < rows.length; i++)
        CarouselSampleSlideV2(
          index: i,
          layout: i == 0 ? 'hook' : i == rows.length - 1 ? 'cta' : 'bullets',
          eyebrow: i == 0 ? eyebrow : '0${i + 1} / 0${rows.length}',
          headline: rows[i].$1,
          body: rows[i].$2,
          bullets: rows[i].$3,
          ctaLabel: rows[i].$4,
          footerHandle: '@yourbrand',
        ),
    ];
  }

  return [
    CarouselTemplateV2(
      id: 'sys_business_colorblock_cutout',
      archetypeKey: 'business_colorblock_cutout',
      name: 'Market Value Cutout',
      category: 'Educational',
      renderTier: 'brand_custom',
      description: 'Crisp white cards with royal cobalt & lime blocks, transparent cutout portrait, and swipe footer.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: true,
      avgPerformanceScore: 0,
      supportsCutouts: true,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#FFFFFF',
        surfaceHex: '#F3F6FA',
        accentHex: '#311B92',
        secondaryHex: '#B8EB48',
        textHex: '#111827',
        headlineFont: 'Plus Jakarta Sans',
        bodyFont: 'Inter',
        styleTag: 'Color-Block Cutout',
      ),
      sampleSlides: buildDeck('@yourbrand', [
        ('Do You Know Your Market Value?', 'Positioning clearly is step one to scaling inbound leads.', [], 'Swipe ->'),
        ('Why Market Value Matters', 'Your positioning equals your strongest commercial moat.', ['Sets you apart from noise', 'Supports premium pricing', 'Attracts loyal buyers'], null),
        ('What Happens When You Ignore It?', 'Unclear positioning forces endless price discounts.', ['Confusing brand message', 'Weak retention'], null),
        ('How To Identify Your Value', 'Audit what buyers repeat before choosing you.', ['1. Study repeat customers', '2. Isolate differentiators', '3. Lead with one promise'], null),
        ('How We Help Unlock It', 'Research + crisp visual framing turns views into saves.', ['Clear visual grammar', 'Stock cutouts cleanly layered'], null),
        ('Ready To Elevate Your Value?', 'Save this checklist before launching your next deck.', [], 'Save & Follow'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_scrapbook_collage_panoramic',
      archetypeKey: 'scrapbook_collage_panoramic',
      name: 'Journal Scrapbook',
      category: 'Scrapbook',
      renderTier: 'brand_custom',
      description: 'Tactile tilted grid-paper sheets, binder clip accents, handwritten display headings, and pan cutouts.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: true,
      supportsPanoramic: true,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#1D2B36',
        surfaceHex: '#FAF9F5',
        accentHex: '#FDE047',
        secondaryHex: '#0F766E',
        textHex: '#0F172A',
        headlineFont: 'Caveat',
        bodyFont: 'Inter',
        styleTag: 'Panoramic Collage',
      ),
      sampleSlides: buildDeck('FIELD NOTES', [
        ('Why You Should Start Journaling', 'Clear Mind. Better Decisions.', [], 'Turn Page ->'),
        ('It Keeps You Focused On Goals', 'Write down every morning:', ['Daily priority target', 'Monthly milestone', 'One friction removed'], null),
        ('Spot Patterns Before Burnout', 'Ten quiet minutes reveals what drives your week.', [], null),
        ('Capture Raw Hooks Daily', 'Your sharpest ideas come straight from daily observations.', [], null),
        ('5-Minute Evening Reset', 'Ask three crisp questions before closing.', ['What moved forward?', 'What felt heavy?', 'First task tomorrow'], null),
        ('Save This For Tonight', 'Try three nights in a row to feel the clarity.', [], 'Save For Later'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_editorial_bold',
      archetypeKey: 'editorial_bold',
      name: 'Clean Editorial',
      category: 'Educational',
      renderTier: 'fast',
      description: 'High-contrast magazine typography with serif focal words and balanced whitespace.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: false,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#FAF8F5',
        surfaceHex: '#FFFFFF',
        accentHex: '#18181B',
        secondaryHex: '#2563EB',
        textHex: '#111827',
        headlineFont: 'Playfair Display',
        bodyFont: 'Inter',
        styleTag: 'Editorial Serif',
      ),
      sampleSlides: buildDeck('EDITORIAL', [
        ('Why Simple Systems Outlast Hype', 'Five rules behind memorable creator brands.', [], 'Read ->'),
        ('Clarity Beats Volume', 'One sharp insight outperforms seven vague reminders.', [], null),
        ('Teach From Real Proof', 'Show concrete examples and honest trade-offs.', [], null),
        ('Build Visual Consistency', 'Recognizable spacing builds recall before text is read.', [], null),
        ('Optimize For Bookmarks', 'High-utility slides naturally earn saves and shares.', [], null),
        ('Save For Your Next Sprint', 'Follow for weekly editorial breakdowns.', [], 'Save Post'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_tweet_thread_cards',
      archetypeKey: 'tweet_thread_cards',
      name: 'Thread Story Cards',
      category: 'Storyteller',
      renderTier: 'fast',
      description: 'Familiar minimalist social card frames with conversational pacing and crisp spacing.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: false,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#F1F5F9',
        surfaceHex: '#FFFFFF',
        accentHex: '#0F172A',
        secondaryHex: '#0284C7',
        textHex: '#0F172A',
        headlineFont: 'Inter',
        bodyFont: 'Inter',
        styleTag: 'Social Thread Card',
      ),
      sampleSlides: buildDeck('THREAD', [
        ('A mindset shift that changed how we publish:', 'Design slides like fast conversations, not flyers.', [], '1 / 6 ->'),
        ('Lead right inside the friction', 'Skip the warm-up sentence on Slide 1.', [], null),
        ('Keep one thought per card', 'Never cram two competing takeaways together.', [], null),
        ('Keep lines short for mobile', 'Maximum 3 lines per paragraph.', [], null),
        ('Leave generous whitespace', 'Let typography breathe on 4:5 canvases.', [], null),
        ('Want the repeatable checklist?', 'Save this thread before your next draft.', [], 'Save Thread'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_comparison_split',
      archetypeKey: 'comparison_split',
      name: 'Before vs After Split',
      category: 'Comparison',
      renderTier: 'pro_visual',
      description: 'High-contrast two-column comparison pairing old friction against your modern system.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: false,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#0F172A',
        surfaceHex: '#1E293B',
        accentHex: '#10B981',
        secondaryHex: '#EF4444',
        textHex: '#F8FAFC',
        headlineFont: 'Space Grotesk',
        bodyFont: 'Inter',
        styleTag: 'Split Comparison',
      ),
      sampleSlides: buildDeck('BEFORE VS AFTER', [
        ('Random Posting vs Systemized Carousels', 'Side-by-side breakdown of what earns saves.', [], 'Compare ->'),
        ('Vague Hook vs Specific Promise', 'Lead with who and what changes.', ['Before: "Growth tips"', 'After: "5 Hook Fixes"'], null),
        ('Wall Of Text vs 25 Words', 'Short copy raises completion rates.', ['Before: 120 dense words', 'After: crisp scannable card'], null),
        ('Flat Clipart vs Grounded Stock', 'Use clean real photos and cutouts.', [], null),
        ('Silent End vs Clear CTA', 'Ask for saves or one keyword.', [], null),
        ('Switch To System Mode', 'Save this side-by-side rubric for later.', [], 'Save Rubric'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_stat_impact_cover',
      archetypeKey: 'stat_impact_cover',
      name: 'Metric & Data Proof',
      category: 'Data',
      renderTier: 'pro_visual',
      description: 'Bold numeric callout slides built for LinkedIn PDF reports and B2B evidence storytelling.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: false,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#FFFFFF',
        surfaceHex: '#F8FAFC',
        accentHex: '#0066FF',
        secondaryHex: '#0F172A',
        textHex: '#0F172A',
        headlineFont: 'Space Grotesk',
        bodyFont: 'Inter',
        styleTag: 'Data & Proof',
      ),
      sampleSlides: buildDeck('DATA BRIEF', [
        ('3.2x More Saves In 6 Focused Slides', 'Why tighter decks outperform 15-slide dumps.', [], 'See Data ->'),
        ('0.8s Mobile Thumb Decision', 'Display size decides whether readers stop.', [], null),
        ('64px Safe Canvas Margins', 'Keep numbers clear of app chrome.', [], null),
        ('One Key Metric Per Visual', 'Remove chart clutter immediately.', [], null),
        ('Vector LinkedIn PDF Export', 'Crisp text at any zoom depth.', [], null),
        ('Save This Data Checklist', 'Apply before publishing your next B2B deck.', [], 'Bookmark'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_dark_gradient_minimal',
      archetypeKey: 'dark_gradient_minimal',
      name: 'Obsidian Neon Studio',
      category: 'Educational',
      renderTier: 'pro_visual',
      description: 'Deep studio dark mode with crisp cobalt badges and bordered cards built for AI & tech.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: true,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#09090B',
        surfaceHex: '#18181B',
        accentHex: '#3B82F6',
        secondaryHex: '#10B981',
        textHex: '#FAFAFA',
        headlineFont: 'Space Grotesk',
        bodyFont: 'Inter',
        styleTag: 'Tech Studio Dark',
      ),
      sampleSlides: buildDeck('AI WORKFLOW', [
        ('Ship Studio Carousels In 90 Seconds', 'Grounded assets + automated layout QA.', [], 'Explore ->'),
        ('Hook-First Structure', 'Every frame handles one clear message.', [], null),
        ('Real Commercial Stock', 'Automatic Pexels, Pixabay, and Library matching.', [], null),
        ('Browser DOM QA', 'Catch clipping and contrast automatically.', [], null),
        ('2x PNG + LinkedIn PDF', 'Ready across Instagram & LinkedIn.', [], null),
        ('Turn One Idea Into 6 Slides', 'Save this stack before your next campaign.', [], 'Save Stack'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_quote_typographic',
      archetypeKey: 'quote_typographic',
      name: 'Minimal Quote Card',
      category: 'Quote',
      renderTier: 'fast',
      description: 'Evergreen serif pull-quotes over calm linen paper tones with author pill attribution.',
      aspectRatio: '1:1',
      slideCountDefault: 5,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: false,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#F5EFE6',
        surfaceHex: '#FFFDF9',
        accentHex: '#B45309',
        secondaryHex: '#1F2937',
        textHex: '#1F2937',
        headlineFont: 'Playfair Display',
        bodyFont: 'Inter',
        styleTag: 'Minimal Quote',
      ),
      sampleSlides: buildDeck('PRINCIPLE', [
        ('"Systems beat bursts of willpower every single week."', 'Swipe for four corollaries.', [], 'Swipe ->'),
        ('"Make high-leverage creation the default habit."', 'Remove friction before willpower fades.', [], null),
        ('"Clarity makes simple visuals memorable."', 'Lead with one truth.', [], null),
        ('"Measure saves, refine hooks, repeat."', 'Let real data guide style.', [], null),
        ('Save This Quote Set', 'Revisit before your next sprint.', [], 'Save Set'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_checklist_blueprint',
      archetypeKey: 'checklist_blueprint',
      name: 'Step-by-Step Checklist',
      category: 'Educational',
      renderTier: 'fast',
      description: 'Numbered badge headers and tactical checkbox rows readers immediately bookmark.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: false,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#F8FAFC',
        surfaceHex: '#FFFFFF',
        accentHex: '#059669',
        secondaryHex: '#0F172A',
        textHex: '#0F172A',
        headlineFont: 'Plus Jakarta Sans',
        bodyFont: 'Inter',
        styleTag: 'Tactical Checklist',
      ),
      sampleSlides: buildDeck('CHECKLIST', [
        ('Pre-Publish Carousel Audit', '6 checks in under 60 seconds.', [], 'Start ->'),
        ('Step 1: Cover Hook', 'Readable in 0.8 seconds.', ['Under 10 words', 'One highlighted focus', 'Swipe indicator visible'], null),
        ('Step 2: Safe Margins', 'Clear of pagination overlays.', ['64px perimeter buffer', 'Zero clipped captions'], null),
        ('Step 3: Concrete Proof', 'Ground advice in real examples.', [], null),
        ('Step 4: Aligned Caption', 'Reinforce Slide 1 without repeating.', [], null),
        ('Save Before Publishing', 'Keep your feed consistent.', [], 'Save Audit'),
      ]),
    ),
    CarouselTemplateV2(
      id: 'sys_product_spotlight',
      archetypeKey: 'product_spotlight',
      name: 'Product & SaaS UI',
      category: 'Product',
      renderTier: 'pro_visual',
      description: 'Showcase frames with feature pills, clean focus blocks, and conversion CTA bar.',
      aspectRatio: '4:5',
      slideCountDefault: 6,
      isSystem: true,
      isFavorite: false,
      isRecommended: false,
      avgPerformanceScore: 0,
      supportsCutouts: true,
      supportsPanoramic: false,
      designTokens: const CarouselDesignTokensV2(
        bgHex: '#EFF6FF',
        surfaceHex: '#FFFFFF',
        accentHex: '#2563EB',
        secondaryHex: '#0F172A',
        textHex: '#0F172A',
        headlineFont: 'Plus Jakarta Sans',
        bodyFont: 'Inter',
        styleTag: 'Product Showcase',
      ),
      sampleSlides: buildDeck('PRODUCT TOUR', [
        ('One Focused Studio For Teams', 'Move straight from idea to finished slides.', [], 'Tour ->'),
        ('Zero Tab Switching', 'Draft, design, and schedule in one workflow.', [], null),
        ('Project Isolation', 'Brand voice, colors, and assets stay cleanly separated.', [], null),
        ('Instant Single-Slide Redo', 'Revise any frame without starting over.', [], null),
        ('Self-Learning Layouts', 'Prioritizes templates earning real saves.', [], null),
        ('Launch Your Next Campaign', 'Save this tour or comment below.', [], 'Try Now'),
      ]),
    ),
  ];
}

class CarouselTemplatesV2Result {
  const CarouselTemplatesV2Result({
    required this.templates,
    required this.recommendedArchetypeKey,
    this.defaultTemplateId,
  });

  final List<CarouselTemplateV2> templates;
  final String recommendedArchetypeKey;
  final String? defaultTemplateId;
}

final carouselTemplatesV2Provider = FutureProvider.autoDispose<CarouselTemplatesV2Result>((ref) async {
  final projectId = ref.watch(activeProjectProvider).valueOrNull?.id;
  if (projectId == null || projectId.isEmpty) {
    return CarouselTemplatesV2Result(
      templates: buildOfflineFlagshipTemplatesV2(),
      recommendedArchetypeKey: 'business_colorblock_cutout',
    );
  }
  try {
    final res = await ref.watch(apiClientProvider).get(
      '/api/v1/social-media/projects/$projectId/creative/templates',
    );
    final raw = res['templates'];
    final rec = (res['recommendedArchetypeKey'] ?? 'business_colorblock_cutout').toString();
    final defId = res['defaultTemplateId']?.toString();
    if (raw is List && raw.isNotEmpty) {
      return CarouselTemplatesV2Result(
        templates: raw.whereType<Map>().map((e) => CarouselTemplateV2.fromJson(Map<String, dynamic>.from(e))).toList(),
        recommendedArchetypeKey: rec,
        defaultTemplateId: defId,
      );
    }
  } catch (_) {}
  return CarouselTemplatesV2Result(
    templates: buildOfflineFlagshipTemplatesV2(),
    recommendedArchetypeKey: 'business_colorblock_cutout',
  );
});

class CarouselV2Api {
  static Future<bool> toggleFavorite(
    WidgetRef ref, {
    required String projectId,
    required String templateId,
    required bool favorite,
  }) async {
    final res = await ref.read(apiClientProvider).post(
      '/api/v1/social-media/projects/$projectId/creative/templates/$templateId/favorite',
      body: {'favorite': favorite},
    );
    return res['isFavorite'] == true;
  }

  static Future<String?> setDefaultTemplate(
    WidgetRef ref, {
    required String projectId,
    required String templateId,
  }) async {
    final res = await ref.read(apiClientProvider).post(
      '/api/v1/social-media/projects/$projectId/creative/templates/$templateId/set-default',
      body: const {},
    );
    return res['defaultTemplateId']?.toString();
  }

  static Future<String?> uploadReferenceImageBytes(
    WidgetRef ref, {
    required String projectId,
    required Uint8List bytes,
    required String filename,
  }) async {
    final lower = filename.toLowerCase();
    final ext = lower.endsWith('.png') ? 'image/png' : lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
    final res = await ref.read(apiClientProvider).post(
      '/api/v1/social-media/projects/$projectId/creative/templates/upload-reference',
      body: {
        'filename': filename,
        'contentType': ext,
        'dataBase64': base64Encode(bytes),
      },
    );
    return res['publicUrl']?.toString();
  }

  static Future<({CarouselRenderSessionV2? session, CarouselTemplateV2? template})> createCustomTemplate(
    WidgetRef ref, {
    required String projectId,
    required String name,
    required String prompt,
    String colorGuidelines = '',
    String category = 'Custom',
    String renderTier = 'pro_visual',
    required List<String> referenceUrls,
    List<String> referenceAssetIds = const [],
    String aspectRatio = '4:5',
    int slideCountDefault = 6,
    bool useBrandIdentity = true,
    List<String> defaultSkillIds = const [],
    String? linkedCharacterId,
    bool useStockPhotos = true,
    bool useCutouts = true,
    bool usePanoramic = false,
    bool generatePdf = true,
    Map<String, dynamic> toolOverrides = const {},
    bool isDefault = false,
    bool buildWithAi = true,
    String? rebuildTemplateId,
    String? provider,
    String? agentAccountId,
  }) async {
    final res = await ref.read(apiClientProvider).post(
      '/api/v1/social-media/projects/$projectId/creative/templates/custom',
      body: {
        'name': name,
        'prompt': prompt,
        'colorGuidelines': colorGuidelines,
        'category': category,
        'renderTier': renderTier,
        'referenceUrls': referenceUrls,
        if (referenceAssetIds.isNotEmpty) 'referenceAssetIds': referenceAssetIds,
        'aspectRatio': aspectRatio,
        'slideCountDefault': slideCountDefault,
        'useBrandIdentity': useBrandIdentity,
        'defaultSkillIds': defaultSkillIds,
        'linkedCharacterId': ?linkedCharacterId,
        'useStockPhotos': useStockPhotos,
        'useCutouts': useCutouts,
        'usePanoramic': usePanoramic,
        'generatePdf': generatePdf,
        'toolOverrides': toolOverrides,
        'isDefault': isDefault,
        'buildWithAi': buildWithAi,
        'rebuildTemplateId': ?rebuildTemplateId,
        'provider': ?provider,
        'agentAccountId': ?agentAccountId,
      },
    );
    final rawSess = res['session'];
    final rawTpl = res['template'];
    return (
      session: rawSess is Map ? CarouselRenderSessionV2.fromJson(Map<String, dynamic>.from(rawSess)) : null,
      template: rawTpl is Map ? CarouselTemplateV2.fromJson(Map<String, dynamic>.from(rawTpl)) : null,
    );
  }

  static Future<void> updateCustomTemplate(
    WidgetRef ref, {
    required String projectId,
    required String templateId,
    required String name,
    required String description,
    required String colorGuidelines,
    required String category,
    required String renderTier,
    required String aspectRatio,
    required int slideCountDefault,
    required bool useBrandIdentity,
    required List<String> defaultSkillIds,
    String? linkedCharacterId,
    required bool useStockPhotos,
    required bool useCutouts,
    required bool usePanoramic,
    required bool generatePdf,
    required Map<String, dynamic> toolOverrides,
    required List<String> referenceUrls,
    required List<String> referenceAssetIds,
    required bool isDefault,
  }) async {
    await ref.read(apiClientProvider).patch(
      '/api/v1/social-media/projects/$projectId/creative/templates/$templateId',
      body: {
        'name': name,
        'description': description,
        'colorGuidelines': colorGuidelines,
        'category': category,
        'renderTier': renderTier,
        'aspectRatio': aspectRatio,
        'slideCountDefault': slideCountDefault,
        'useBrandIdentity': useBrandIdentity,
        'defaultSkillIds': defaultSkillIds,
        'linkedCharacterId': linkedCharacterId,
        'useStockPhotos': useStockPhotos,
        'useCutouts': useCutouts,
        'usePanoramic': usePanoramic,
        'generatePdf': generatePdf,
        'toolOverrides': toolOverrides,
        'referenceUrls': referenceUrls,
        'referenceAssetIds': referenceAssetIds,
        'isDefault': isDefault,
      },
    );
  }

  static Future<void> deleteCustomTemplate(
    WidgetRef ref, {
    required String projectId,
    required String templateId,
  }) async {
    await ref.read(apiClientProvider).delete(
      '/api/v1/social-media/projects/$projectId/creative/templates/$templateId',
    );
  }

  static Future<CarouselRenderSessionV2> startRenderSession(
    WidgetRef ref, {
    required String projectId,
    required String topicOrPrompt,
    String mode = 'topic',
    String? templateId,
    String? renderTier,
    String? format,
    int? slideCount,
    bool? useStockPhotos,
    bool? useCutouts,
    bool? usePanoramic,
    bool? useBrandIdentity,
    String? provider,
    String? agentAccountId,
    List<String> attachedMediaUrls = const [],
    List<String> attachedAssetIds = const [],
    String? pieceId,
    String? postId,
  }) async {
    final res = await ref.read(apiClientProvider).post(
      '/api/v1/social-media/projects/$projectId/creative/sessions',
      body: {
        'topicOrPrompt': topicOrPrompt,
        'mode': mode,
        'templateId': ?templateId,
        'renderTier': ?renderTier,
        'format': ?format,
        'slideCount': ?slideCount,
        'useStockPhotos': ?useStockPhotos,
        'useCutouts': ?useCutouts,
        'usePanoramic': ?usePanoramic,
        'useBrandIdentity': ?useBrandIdentity,
        'provider': ?provider,
        'agentAccountId': ?agentAccountId,
        if (attachedMediaUrls.isNotEmpty) 'attachedMediaUrls': attachedMediaUrls,
        if (attachedAssetIds.isNotEmpty) 'attachedAssetIds': attachedAssetIds,
        'pieceId': ?pieceId,
        'postId': ?postId,
      },
    );
    return CarouselRenderSessionV2.fromJson(Map<String, dynamic>.from(res['session'] as Map));
  }

  static Future<List<CarouselRenderSessionV2>> listSessions(
    WidgetRef ref, {
    required String projectId,
  }) async {
    final res = await ref.read(apiClientProvider).get(
      '/api/v1/social-media/projects/$projectId/creative/sessions',
    );
    final raw = res['sessions'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => CarouselRenderSessionV2.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  static Future<CarouselRenderSessionV2> getRenderSession(
    WidgetRef ref, {
    required String projectId,
    required String sessionId,
  }) async {
    final res = await ref.read(apiClientProvider).get(
      '/api/v1/social-media/projects/$projectId/creative/sessions/$sessionId',
    );
    return CarouselRenderSessionV2.fromJson(Map<String, dynamic>.from(res['session'] as Map));
  }

  static Future<CarouselRenderSessionV2> regenerateSlide(
    WidgetRef ref, {
    required String projectId,
    required String sessionId,
    required int index,
    required String instruction,
    String? provider,
    String? agentAccountId,
  }) async {
    final res = await ref.read(apiClientProvider).post(
      '/api/v1/social-media/projects/$projectId/creative/sessions/$sessionId/slides/$index/regenerate',
      body: {
        'instruction': instruction,
        'provider': ?provider,
        'agentAccountId': ?agentAccountId,
      },
    );
    return CarouselRenderSessionV2.fromJson(Map<String, dynamic>.from(res['session'] as Map));
  }

  static Future<Map<String, dynamic>> getSessionCapsule(
    WidgetRef ref, {
    required String projectId,
    required String sessionId,
  }) async {
    final res = await ref.read(apiClientProvider).get(
      '/api/v1/social-media/projects/$projectId/creative/sessions/$sessionId/capsule',
    );
    final raw = res['capsule'];
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }
}
