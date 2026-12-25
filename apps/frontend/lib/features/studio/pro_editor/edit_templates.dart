import 'package:flutter/material.dart';

import '../../../core/native_engine/edit_ir.dart';
import '../caption_catalog.dart';
import '../caption_template_apply.dart';
import 'pro_clips_sync.dart';
import 'text_templates.dart';

/// 1-tap Pro Edit Template combining look, caption styling, transition polish,
/// and subtle visual FX inside the Pro Video Editor data model.
class ProEditRecipe {
  const ProEditRecipe({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.accent,
    required this.icon,
    required this.captionTemplateId,
    required this.filter,
    this.textTemplateId,
    this.effectType,
    this.effectIntensity = 0.35,
    this.transitionType = 'dissolve',
    this.maxLoudnessLufs = -14.0,
  });

  final String id;
  final String name;
  final String subtitle;
  final Color accent;
  final IconData icon;
  final String captionTemplateId;
  final EditIrFilter filter;
  final String? textTemplateId;
  final String? effectType;
  final double effectIntensity;
  final String transitionType;
  final double maxLoudnessLufs;

  MobileEditIr apply(MobileEditIr ir, {String? languageCode, String? hookText}) {
    var next = ProClipsSync.setClipFilter(ir, filter);
    // Apply curated transition + vignette/glow feel in proEngine
    final existingPro = Map<String, dynamic>.from(next.proEngine ?? const {});
    final effects = <Map<String, dynamic>>[
      if (effectType != null) {'effect': effectType, 'intensity': effectIntensity},
    ];
    existingPro['effects'] = effects;
    existingPro['transitions'] = [
      {'transitionType': transitionType, 'durationSec': 0.35},
    ];
    final audioMaster = Map<String, dynamic>.from(
      (existingPro['audioMaster'] as Map?) ?? const {},
    );
    audioMaster['maxLoudnessLufs'] = maxLoudnessLufs;
    audioMaster['equalizerPreset'] ??= 'voice_clarity';
    existingPro['audioMaster'] = audioMaster;
    next = next.copyWith(proEngine: existingPro);

    // Restyle any existing speech captions using the curated Caption V2 catalog
    if (next.captions.any((c) => c.kind == 'caption') &&
        CaptionCatalog.byId(captionTemplateId) != null) {
      next = CaptionTemplateApply.applyTemplate(
        next,
        captionTemplateId,
        languageCode: languageCode,
      );
    }

    // Add optional clean white/orange title badge if no manual title exists yet
    if (textTemplateId != null &&
        hookText != null &&
        hookText.trim().isNotEmpty &&
        !next.captions.any((c) => c.kind == 'title')) {
      final tpl = TextTemplate.byId(textTemplateId!);
      if (tpl != null) {
        final endMs = (tpl.defaultSeconds * 1000).clamp(1200, next.durationMs);
        next = next.copyWith(
          captions: [
            ...next.captions,
            EditIrCaption(
              id: 'tpl_title_${DateTime.now().millisecondsSinceEpoch}',
              kind: 'title',
              startMs: 0,
              endMs: endMs,
              text: hookText.trim(),
              style: tpl.style(),
            ),
          ],
        );
      }
    }
    return next;
  }
}

final proEditRecipes = <ProEditRecipe>[
  ProEditRecipe(
    id: 'clean_founder',
    name: 'Clean Founder',
    subtitle: 'Crisp studio daylight, sharp voice EQ, white & orange hook',
    accent: const Color(0xFFEA580C),
    icon: Icons.work_outline_rounded,
    captionTemplateId: 'FOUNDER_PUNCH',
    textTemplateId: 'clean_editorial',
    transitionType: 'dissolve',
    filter: EditIrFilter(
      preset: 'NORMAL',
      contrast: 1.06,
      saturation: 1.04,
      highlights: -0.08,
      shadows: 0.14,
      clarity: 0.18,
      sharpen: 0.22,
      vibrance: 0.12,
    ),
  ),
  ProEditRecipe(
    id: 'fast_viral',
    name: 'High-Retention Reel',
    subtitle: 'Punchy contrast, kinetic spotlight captions, dynamic beat energy',
    accent: const Color(0xFFF59E0B),
    icon: Icons.bolt_rounded,
    captionTemplateId: 'SPOTLIGHT_WORD',
    textTemplateId: 'bold_title',
    effectType: 'zoomPulse',
    effectIntensity: 0.28,
    transitionType: 'whipPan',
    filter: EditIrFilter(
      preset: 'VIVID',
      contrast: 1.12,
      saturation: 1.08,
      clarity: 0.24,
      vibrance: 0.20,
      sharpen: 0.28,
      vignette: 0.18,
    ),
  ),
  ProEditRecipe(
    id: 'podcast_gold',
    name: 'Podcast Authority',
    subtitle: 'Warm studio tone, balanced duo captions, clean voice mastering',
    accent: const Color(0xFF38BDF8),
    icon: Icons.mic_rounded,
    captionTemplateId: 'PODCAST_DUO',
    textTemplateId: 'lower_third',
    transitionType: 'dissolve',
    filter: EditIrFilter(
      preset: 'NORMAL',
      temperature: 0.10,
      contrast: 1.05,
      shadows: 0.12,
      highlights: -0.10,
      noiseReduction: 0.20,
      sharpen: 0.18,
    ),
  ),
  ProEditRecipe(
    id: 'minimal_white_orange',
    name: 'Minimal White & Orange',
    subtitle: 'Editorial high-key clarity, clean minimal captions & soft fade',
    accent: const Color(0xFFFFFFFF),
    icon: Icons.auto_awesome_rounded,
    captionTemplateId: 'MUMBAI_STUDIO',
    textTemplateId: 'subscribe_cta',
    transitionType: 'fadeToBlack',
    filter: EditIrFilter(
      preset: 'NORMAL',
      exposure: 0.08,
      whites: 0.10,
      clarity: 0.12,
      vibrance: 0.10,
      vignette: 0.10,
    ),
  ),
  ProEditRecipe(
    id: 'cinematic_film',
    name: 'Cinematic Documentary',
    subtitle: 'Subtle film grain, teal-orange balance, lifted blacks & vignette',
    accent: const Color(0xFF10B981),
    icon: Icons.movie_creation_outlined,
    captionTemplateId: 'LIQUID_GLASS',
    textTemplateId: 'quote',
    effectType: 'filmGrain',
    effectIntensity: 0.25,
    transitionType: 'fadeToBlack',
    filter: EditIrFilter(
      preset: 'CINEMATIC_TEAL_ORANGE',
      contrast: 1.08,
      fade: 0.15,
      vignette: 0.32,
      highlights: -0.15,
      shadows: 0.16,
      clarity: 0.15,
    ),
  ),
];
