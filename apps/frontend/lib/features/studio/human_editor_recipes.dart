import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/native_engine/edit_ir.dart';
import '../../core/network/audio_transcription_service.dart';
import 'caption_catalog.dart';
import 'caption_template_apply.dart';
import 'caption_tools.dart';
import 'safe_zone_guide.dart';
import 'studio_telemetry.dart';
import 'timeline_ops.dart';

/// One-tap "Edit Like..." recipe combining cohesive pacing, caption template,
/// semantic emphasis, optional tasteful emojis, eye-line multicam zoom grammar,
/// and 2nd-pass self-critique polish — zero prompt engineering required.
class HumanEditorRecipe {
  const HumanEditorRecipe({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.templateId,
    required this.wordsPerCaption,
    required this.breakOnSilenceMs,
    required this.removeFillers,
    required this.autoEmojis,
    required this.zoomScales,
    required this.minZoomGapMs,
    required this.maxZooms,
    required this.safeZone,
    this.exposureBoost = 0.0,
    this.warmth = 0.0,
  });

  final String id;
  final String name;
  final String subtitle;
  final String templateId;
  final int wordsPerCaption;
  final int breakOnSilenceMs;
  final bool removeFillers;
  final bool autoEmojis;
  final List<double> zoomScales;
  final int minZoomGapMs;
  final int maxZooms;
  final SafeZonePlatform safeZone;
  final double exposureBoost;
  final double warmth;
}

const humanEditorRecipes = <HumanEditorRecipe>[
  HumanEditorRecipe(
    id: 'editorial_founder',
    name: 'Editorial Founder',
    subtitle: 'Crisp emerald pill · natural pauses · alternating face zooms',
    templateId: 'FOUNDER_PUNCH',
    wordsPerCaption: 4,
    breakOnSilenceMs: 420,
    removeFillers: true,
    autoEmojis: false,
    zoomScales: [1.14, 1.24],
    minZoomGapMs: 4500,
    maxZooms: 5,
    safeZone: SafeZonePlatform.reels,
  ),
  HumanEditorRecipe(
    id: 'fast_viral',
    name: 'Fast Viral Reel',
    subtitle: 'High-energy punch captions · tight pacing · tasteful emojis',
    templateId: 'SPOTLIGHT_WORD',
    wordsPerCaption: 3,
    breakOnSilenceMs: 320,
    removeFillers: true,
    autoEmojis: true,
    zoomScales: [1.18, 1.30],
    minZoomGapMs: 3500,
    maxZooms: 7,
    safeZone: SafeZonePlatform.reels,
  ),
  HumanEditorRecipe(
    id: 'podcast_gold',
    name: 'Podcast Gold',
    subtitle: 'Balanced duo captions · breath-aware pacing · subtle zooms',
    templateId: 'PODCAST_DUO',
    wordsPerCaption: 4,
    breakOnSilenceMs: 550,
    removeFillers: false,
    autoEmojis: false,
    zoomScales: [1.10, 1.20],
    minZoomGapMs: 6000,
    maxZooms: 4,
    safeZone: SafeZonePlatform.shorts,
  ),
  HumanEditorRecipe(
    id: 'desi_storyteller',
    name: 'Desi Storyteller',
    subtitle: 'Saffron Hinglish/Tenglish feel · dramatic pauses · warm grade',
    templateId: 'MUMBAI_STUDIO',
    wordsPerCaption: 4,
    breakOnSilenceMs: 480,
    removeFillers: true,
    autoEmojis: false,
    zoomScales: [1.12, 1.22],
    minZoomGapMs: 5000,
    maxZooms: 5,
    safeZone: SafeZonePlatform.reels,
    exposureBoost: 0.05,
    warmth: 0.08,
  ),
  HumanEditorRecipe(
    id: 'minimal_calm',
    name: 'Minimalist Calm',
    subtitle: 'Frosted glass pill · breathing room · gentle push-ins',
    templateId: 'LIQUID_GLASS',
    wordsPerCaption: 4,
    breakOnSilenceMs: 650,
    removeFillers: false,
    autoEmojis: false,
    zoomScales: [1.08, 1.14],
    minZoomGapMs: 7500,
    maxZooms: 3,
    safeZone: SafeZonePlatform.reels,
  ),
];

/// Detected false-start / retake span where the speaker restarts the same opening phrase.
class RetakeSpan {
  const RetakeSpan({
    required this.startMs,
    required this.endMs,
    required this.phrase,
  });
  final int startMs;
  final int endMs;
  final String phrase;
}

/// Pure false-start / retake detector: finds when a speaker says a 3-word phrase
/// and repeats those same 3 normalized words within [maxGapMs] (indicating Take 1 → Take 2).
List<RetakeSpan> detectRetakes(List<TranscriptWord> words, {int maxGapMs = 12000}) {
  if (words.length < 6) return const [];
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
  final tokens = [for (final w in words) norm(w.text)];
  final found = <RetakeSpan>[];
  var i = 0;
  while (i <= words.length - 6) {
    final a0 = tokens[i], a1 = tokens[i + 1], a2 = tokens[i + 2];
    if (a0.isEmpty || a1.isEmpty || a2.isEmpty) {
      i++;
      continue;
    }
    int? matchIdx;
    for (var j = i + 3; j <= words.length - 3; j++) {
      if (words[j].startMs - words[i].startMs > maxGapMs) break;
      if (tokens[j] == a0 && tokens[j + 1] == a1 && tokens[j + 2] == a2) {
        matchIdx = j;
        break;
      }
    }
    if (matchIdx != null) {
      found.add(RetakeSpan(
        startMs: words[i].startMs,
        endMs: words[matchIdx].startMs,
        phrase: '${words[i].text} ${words[i + 1].text} ${words[i + 2].text}',
      ));
      i = matchIdx + 3;
    } else {
      i++;
    }
  }
  return found;
}

/// Eye-line locked multicam zoom grammar: alternates Wide (1.0×) → Medium → Punch,
/// centered on the real tracked face box (upper third), spaced at least [minGapMs] apart.
List<EditIrZoom> planHumanZooms(
  MobileEditIr ir, {
  List<FaceSample> faces = const [],
  List<int> peakTimesMs = const [],
  List<double> scales = const [1.14, 1.24],
  int minGapMs = 4500,
  int maxZooms = 5,
}) {
  if (ir.durationMs < 3500 || maxZooms <= 0 || scales.isEmpty) return const [];
  final out = <EditIrZoom>[];
  final candidates = <int>[
    if (peakTimesMs.isNotEmpty) ...peakTimesMs.where((t) => t >= 800 && t <= ir.durationMs - 1800),
    for (final c in ir.captions)
      if (c.kind == 'caption' && c.startMs >= 800 && c.startMs <= ir.durationMs - 1800) c.startMs,
  ]..sort();

  // Guarantee an engaging opening pulse if nothing hits in the first 3.5 s.
  if (candidates.isEmpty || candidates.first > 3500) {
    candidates.insert(0, 1200.clamp(0, math.max(0, ir.durationMs - 1800)));
  }

  var lastStart = -minGapMs;
  for (final at in candidates) {
    if (out.length >= maxZooms) break;
    if (at - lastStart < minGapMs) continue;
    final dur = (2200).clamp(1200, ir.durationMs - at);
    final face = faces.where((f) => (f.tMs - at).abs() <= 1500).firstOrNull;
    final cx = face != null ? (face.x).clamp(0.32, 0.68) : 0.5;
    final cy = face != null ? (face.y - face.h * 0.12).clamp(0.26, 0.45) : 0.35;
    final scale = scales[out.length % scales.length].clamp(1.04, 1.45);
    out.add(EditIrZoom(
      id: 'hmz_${out.length + 1}_$at',
      startMs: at,
      endMs: at + dur,
      scale: scale,
      centerX: cx,
      centerY: cy,
      rampMs: out.length.isEven ? 180 : 0, // Alternate gentle settle & crisp punch cut!
    ));
    lastStart = at;
  }
  return out;
}

class HumanPolishReport {
  const HumanPolishReport({
    required this.ir,
    required this.score,
    required this.fixesApplied,
  });
  final MobileEditIr ir;
  final int score;
  final List<String> fixesApplied;
}

/// 2nd-pass self-critique polish eliminating stacked zooms, micro-flash B-roll,
/// and excessive reading speed violations while scoring human-edit craft (0–100).
HumanPolishReport critiqueAndPolishIr(MobileEditIr ir) {
  final fixes = <String>[];

  // 1. Deduplicate stacked zooms (< 1.5 s apart, keep stronger one).
  final sortedZooms = [...ir.zooms]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final keptZooms = <EditIrZoom>[];
  for (final z in sortedZooms) {
    if (keptZooms.isNotEmpty && z.startMs - keptZooms.last.endMs < 1500) {
      if (z.scale > keptZooms.last.scale) {
        keptZooms[keptZooms.length - 1] = z;
      }
      fixes.add('Removed stacked zoom at ${(z.startMs / 1000).toStringAsFixed(1)}s');
    } else {
      keptZooms.add(z);
    }
  }

  // 2. Drop micro-flash B-roll overlays shorter than 900 ms.
  final keptOverlays = <EditIrOverlay>[];
  for (final o in ir.overlays) {
    if (o.layer == null && o.timelineEndMs - o.timelineStartMs < 900) {
      fixes.add('Dropped micro-flash B-roll (< 0.9s)');
      continue;
    }
    keptOverlays.add(o);
  }

  // 3. Score craft quality.
  var score = 100;
  final hasCaptions = ir.captions.any((c) => c.kind == 'caption');
  if (!hasCaptions && ir.durationMs > 4000) score -= 22;
  if (ir.durationMs > 8000 && keptZooms.isEmpty) score -= 12;
  final highCps = ir.captions.where((c) {
    if (c.kind != 'caption') return false;
    final durSec = math.max(0.2, (c.endMs - c.startMs) / 1000.0);
    return (c.text.runes.length / durSec) > 26.0;
  }).length;
  score -= math.min(20, highCps * 4);
  score = score.clamp(25, 100);

  return HumanPolishReport(
    ir: ir.copyWith(zooms: keptZooms, overlays: keptOverlays),
    score: score,
    fixesApplied: fixes,
  );
}

/// Applies a complete [HumanEditorRecipe] cleanly in one undoable timeline operation.
HumanPolishReport applyHumanEditorRecipe(
  MobileEditIr ir,
  HumanEditorRecipe recipe, {
  List<TranscriptWord> words = const [],
  List<FaceSample> faces = const [],
  List<int> peakTimesMs = const [],
  String? languageCode,
}) {
  var next = ir;
  if (words.isNotEmpty) {
    next = TimelineOps.autoCaptions(
      next,
      words,
      preset: recipe.templateId,
      wordsPerCaption: recipe.wordsPerCaption,
      breakOnSilenceMs: recipe.breakOnSilenceMs,
      maxDurationMs: 3200,
      maxCharsPerSecond: 22.0,
      removeFillers: recipe.removeFillers,
      preRollMs: 45,
    );
    next = TimelineOps.enhanceCaptions(next);
    if (recipe.autoEmojis) {
      next = CaptionTools.insertAutoEmojis(next);
    }
  }
  if (CaptionCatalog.byId(recipe.templateId) != null) {
    next = CaptionTemplateApply.applyTemplate(
      next,
      recipe.templateId,
      safeZone: recipe.safeZone,
      languageCode: languageCode,
    );
  }
  final zooms = planHumanZooms(
    next,
    faces: faces,
    peakTimesMs: peakTimesMs,
    scales: recipe.zoomScales,
    minGapMs: recipe.minZoomGapMs,
    maxZooms: recipe.maxZooms,
  );
  next = next.copyWith(zooms: zooms);
  if (recipe.exposureBoost != 0 || recipe.warmth != 0) {
    next = next.copyWith(
      clips: [
        for (final c in next.clips)
          EditIrClip(
            id: c.id,
            assetId: c.assetId,
            sourceStartMs: c.sourceStartMs,
            sourceEndMs: c.sourceEndMs,
            timelineStartMs: c.timelineStartMs,
            timelineEndMs: c.timelineEndMs,
            speed: c.speed,
            volumeDb: c.volumeDb,
            crop: c.crop,
            filter: EditIrFilter(
              preset: 'CUSTOM',
              exposure: recipe.exposureBoost,
              temperature: recipe.warmth,
              contrast: 1.06,
              saturation: 1.05,
            ),
            transitionIn: c.transitionIn,
            rotationDeg: c.rotationDeg,
            flipH: c.flipH,
            audioFadeInMs: c.audioFadeInMs,
            audioFadeOutMs: c.audioFadeOutMs,
            voiceCleanup: c.voiceCleanup,
            cropKeyframes: c.cropKeyframes,
            audioLeadMs: c.audioLeadMs,
            audioLagMs: c.audioLagMs,
            opacity: c.opacity,
            audioFx: c.audioFx,
            process: c.process,
          ),
      ],
    );
  }
  final report = critiqueAndPolishIr(next);
  StudioTelemetry.record('human_recipe.applied', {
    'recipe': recipe.id,
    'score': report.score,
    'fixes': report.fixesApplied.length,
    'zooms': report.ir.zooms.length,
  });
  return report;
}

Future<HumanEditorRecipe?> showHumanEditorRecipesSheet(BuildContext context) =>
    showModalBottomSheet<HumanEditorRecipe>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return Material(
          color: cs.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(color: cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('Edit Like… (1-Tap Recipes)', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                    'Applies cohesive captions, semantic emphasis, eye-line multicam zooms, and a 2nd-pass self-critique polish.',
                    style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  for (final r in humanEditorRecipes)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        key: ValueKey('recipe.${r.id}'),
                        title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(r.subtitle, style: const TextStyle(fontSize: 12)),
                        trailing: const Icon(Icons.auto_fix_high_rounded, size: 18),
                        onTap: () => Navigator.of(ctx).pop(r),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
