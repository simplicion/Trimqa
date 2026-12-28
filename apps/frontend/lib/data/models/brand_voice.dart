import '../../core/content_languages.dart';
import '../../core/util/json.dart';

/// Per-project brand identity (`BrandVoiceProfile`).
///
/// The backend stores `tone, targetAudience, sampleViralPosts, forbiddenWords, defaultHashtags,
/// standardCtas, metadata`. Content pillars and the hook style have no column, so they live in
/// `metadata.contentPillars` / `metadata.hookStyle` / `metadata.hooks`.
class BrandVoice {
  BrandVoice({
    this.id,
    required this.projectId,
    this.tone = '',
    this.targetAudience = '',
    this.sampleViralPosts = const [],
    this.forbiddenWords = const [],
    this.defaultHashtags = const [],
    this.standardCtas = const [],
    this.contentPillars = const [],
    this.hookStyle = '',
    this.hooks = const [],
    this.logoUrl,
    this.primaryColor,
    this.secondaryColor,
    this.accentColor,
    this.font,
    this.captionStylePreset,
    this.brandType,
    this.industry,
    this.mission,
    this.primaryGoal,
    this.contentLanguages = ProjectContentLanguages.defaults,
    this.metadata = const {},
    this.createdAt,
    this.updatedAt,
  });

  final String? id;
  final String projectId;
  final String tone;
  final String targetAudience;
  final List<String> sampleViralPosts;
  final List<String> forbiddenWords;
  final List<String> defaultHashtags;
  final List<String> standardCtas;
  final List<String> contentPillars;
  final String hookStyle;
  final List<String> hooks;
  final String? logoUrl;
  final String? primaryColor;
  final String? secondaryColor;
  final String? accentColor;
  final String? font;
  final String? captionStylePreset;
  final String? brandType;
  final String? industry;
  final String? mission;
  final String? primaryGoal;
  final ProjectContentLanguages contentLanguages;
  final Json metadata;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// True when the server returned its synthetic default (no row yet).
  bool get isUnsaved => id == null;

  /// User-facing restricted words / guardrails text (`10–100` chars on new projects).
  String get restrictedGuidelines {
    final metaText = jStr(metadata['restrictedGuidelines']);
    if (metaText != null && metaText.isNotEmpty) return metaText;
    return forbiddenWords.join(', ');
  }

  /// Effective secondary color (prefers explicit `secondaryColor`, falls back to legacy `accentColor`).
  String? get effectiveSecondaryColor => secondaryColor ?? accentColor;

  factory BrandVoice.fromJson(Json j, {String? projectId}) {
    final meta = jMap(j['metadata']);
    final brand = jMap(meta['brand']);
    final colors = jMap(j['colors'] ?? meta['colors'] ?? brand['colors']);
    final objectives = jMap(meta['objectives'] ?? brand['objectives']);
    final secondaryHex = jStr(colors['secondary'] ?? meta['secondaryColor'] ?? colors['accent'] ?? meta['accentColor']);
    return BrandVoice(
      id: jStr(j['id']),
      projectId: jStr(j['projectId']) ?? projectId ?? '',
      tone: jStr(j['tone'] ?? brand['tone']) ?? '',
      targetAudience: jStr(j['targetAudience'] ?? j['audience'] ?? brand['audience']) ?? '',
      sampleViralPosts: jStrList(j['sampleViralPosts']),
      forbiddenWords: jStrList(j['forbiddenWords']),
      defaultHashtags: jStrList(j['defaultHashtags']),
      standardCtas: jStrList(j['standardCtas']),
      contentPillars: jStrList(meta['contentPillars'] ?? brand['contentPillars'] ?? j['contentPillars']),
      hookStyle: jStr(meta['hookStyle']) ?? '',
      hooks: jStrList(meta['hooks']),
      logoUrl: jStr(j['logoUrl'] ?? meta['logoUrl'] ?? brand['logoUrl']),
      primaryColor: jStr(colors['primary'] ?? meta['primaryColor']),
      secondaryColor: secondaryHex,
      accentColor: jStr(colors['accent'] ?? meta['accentColor']) ?? secondaryHex,
      font: jStr(j['font'] ?? meta['font'] ?? brand['font']),
      captionStylePreset: jStr(j['captionStylePreset'] ?? meta['captionStylePreset'] ?? brand['captionStylePreset']),
      brandType: jStr(j['brandType'] ?? meta['brandType'] ?? brand['brandType']),
      industry: jStr(j['industry'] ?? meta['industry'] ?? brand['industry']),
      mission: jStr(j['description'] ?? j['positioning'] ?? meta['mission'] ?? brand['description'] ?? brand['positioning']),
      primaryGoal: jStr(meta['primaryGoal'] ?? objectives['primary']),
      contentLanguages: ProjectContentLanguages.fromJson(meta['contentLanguages']),
      metadata: meta,
      createdAt: jDate(j['createdAt']),
      updatedAt: jDate(j['updatedAt']),
    );
  }

  /// Body for `POST /brand-voice/:projectId` (and `brandProfile` in project create).
  Json toJson() => {
        'tone': tone,
        'targetAudience': targetAudience,
        'sampleViralPosts': sampleViralPosts,
        'forbiddenWords': forbiddenWords,
        'defaultHashtags': defaultHashtags,
        'standardCtas': standardCtas,
        'logoUrl': logoUrl,
        if (font != null) 'font': font,
        if (captionStylePreset != null) 'captionStylePreset': captionStylePreset,
        if (brandType != null && brandType!.isNotEmpty) 'brandType': brandType,
        if (industry != null && industry!.isNotEmpty) 'industry': industry,
        if (mission != null && mission!.isNotEmpty) ...{
          'description': mission,
          'positioning': mission,
        },
        if (primaryGoal != null && primaryGoal!.isNotEmpty)
          'objectives': {'primary': primaryGoal},
        'colors': {
          if (primaryColor != null) 'primary': primaryColor,
          if (effectiveSecondaryColor != null) 'secondary': effectiveSecondaryColor,
          'accent': ?(accentColor ?? secondaryColor),
        },
        'metadata': {
          ...metadata,
          'contentPillars': contentPillars,
          'hookStyle': hookStyle,
          'hooks': hooks,
          if (brandType != null && brandType!.isNotEmpty) 'brandType': brandType,
          if (industry != null && industry!.isNotEmpty) 'industry': industry,
          if (mission != null && mission!.isNotEmpty) 'mission': mission,
          if (primaryGoal != null && primaryGoal!.isNotEmpty) 'primaryGoal': primaryGoal,
          if (logoUrl != null) 'logoUrl': logoUrl,
          if (primaryColor != null) 'primaryColor': primaryColor,
          if (effectiveSecondaryColor != null) 'secondaryColor': effectiveSecondaryColor,
          'accentColor': ?(accentColor ?? secondaryColor),
          if (font != null) 'font': font,
          if (captionStylePreset != null) 'captionStylePreset': captionStylePreset,
          'contentLanguages': contentLanguages.toJson(),
        },
      };

  /// Body for multi-step setup persistence so `projectSetupCompleted` / `setupStep` update atomically.
  Json toSetupJson({required bool completeSetup, required int setupStep}) => {
        ...toJson(),
        'completeSetup': completeSetup,
        'setupStep': setupStep,
        'metadata': {
          ...toJson()['metadata'] as Json,
          'projectSetupCompleted': completeSetup,
          'setupStep': setupStep,
        },
      };

  BrandVoice copyWith({
    String? tone,
    String? targetAudience,
    List<String>? sampleViralPosts,
    List<String>? forbiddenWords,
    List<String>? defaultHashtags,
    List<String>? standardCtas,
    List<String>? contentPillars,
    String? hookStyle,
    List<String>? hooks,
    Object? logoUrl = _keep,
    Object? primaryColor = _keep,
    Object? secondaryColor = _keep,
    Object? accentColor = _keep,
    Object? font = _keep,
    Object? captionStylePreset = _keep,
    Object? brandType = _keep,
    Object? industry = _keep,
    Object? mission = _keep,
    Object? primaryGoal = _keep,
    ProjectContentLanguages? contentLanguages,
    Json? metadata,
  }) =>
      BrandVoice(
        id: id,
        projectId: projectId,
        tone: tone ?? this.tone,
        targetAudience: targetAudience ?? this.targetAudience,
        sampleViralPosts: sampleViralPosts ?? this.sampleViralPosts,
        forbiddenWords: forbiddenWords ?? this.forbiddenWords,
        defaultHashtags: defaultHashtags ?? this.defaultHashtags,
        standardCtas: standardCtas ?? this.standardCtas,
        contentPillars: contentPillars ?? this.contentPillars,
        hookStyle: hookStyle ?? this.hookStyle,
        hooks: hooks ?? this.hooks,
        logoUrl: identical(logoUrl, _keep) ? this.logoUrl : logoUrl as String?,
        primaryColor: identical(primaryColor, _keep) ? this.primaryColor : primaryColor as String?,
        secondaryColor: identical(secondaryColor, _keep) ? this.secondaryColor : secondaryColor as String?,
        accentColor: identical(accentColor, _keep) ? this.accentColor : accentColor as String?,
        font: identical(font, _keep) ? this.font : font as String?,
        captionStylePreset: identical(captionStylePreset, _keep) ? this.captionStylePreset : captionStylePreset as String?,
        brandType: identical(brandType, _keep) ? this.brandType : brandType as String?,
        industry: identical(industry, _keep) ? this.industry : industry as String?,
        mission: identical(mission, _keep) ? this.mission : mission as String?,
        primaryGoal: identical(primaryGoal, _keep) ? this.primaryGoal : primaryGoal as String?,
        contentLanguages: contentLanguages ?? this.contentLanguages,
        metadata: metadata ?? this.metadata,
      );

  static const tonePresets = [
    'Professional & authoritative',
    'Friendly & conversational',
    'Bold & energetic',
    'Witty & playful',
    'Inspirational',
    'Educational',
  ];

  /// Caption template ids a brand can default to (caption_catalog.dart). Older brand profiles may still hold an
  /// older id; CaptionCatalog.canonicalId maps it to its current template.
  static const captionStylePresets = [
    'SPOTLIGHT_WORD',
    'GLASS_PILL',
    'CINEMA_SUBTITLE',
    'IMPACT_BOLD',
  ];

  static const fontPresets = [
    'Inter',
    'Outfit',
    'Poppins',
    'Montserrat',
    'Roboto',
    'Playfair Display',
  ];

  static const industryPresets = [
    'Tech & AI',
    'B2B SaaS & Startups',
    'E-Commerce & DTC',
    'Finance & Investing',
    'Fitness & Health',
    'Real Estate',
    'Coaching & Education',
    'Marketing & Agency',
    'Creator & Media',
    'Lifestyle & Fashion',
  ];

  static const primaryGoalPresets = [
    'Audience Growth & Virality',
    'Inbound Lead Generation',
    'Thought Leadership & Authority',
    'Community Building',
    'Direct Sales & Conversions',
  ];
}

/// Marks a copyWith argument as "not passed" (distinct from an explicit null).
const Object _keep = Object();
