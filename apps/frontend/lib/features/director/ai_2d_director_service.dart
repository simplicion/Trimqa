import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/ai/agent_skill_packs.g.dart';
import '../../core/ai/ai_inference_router.dart';
import '../../core/native_engine/media_engine_service.dart';
import '../../core/native_engine/pro_templates_catalog.dart';
import '../../core/providers.dart';
import '../studio/studio_drafts_service.dart';

final ai2dDirectorServiceProvider = Provider<Ai2dDirectorService>((ref) {
  return Ai2dDirectorService(ref.read(aiInferenceRouterProvider));
});

/// Autonomous Prompt-to-2D Video & Video-to-2D Enhancement Director.
/// Gives the AI full free-hand access to the `SceneGraph2D` vector/motion engine while
/// inheriting cohesive styling from the 20 Minimalist-to-Editorial Pro Templates.
class Ai2dDirectorService {
  Ai2dDirectorService(this._router);

  final AiInferenceRouter _router;

  static Map<String, Object?> get _plan2dSchema => {
        'type': 'object',
        'properties': {
          'title': {'type': 'string'},
          'hook': {'type': 'string'},
          'narrationLines': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'metricValue': {'type': 'string'},
          'metricLabel': {'type': 'string'},
          'bullets': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'ctaText': {'type': 'string'},
          'scenes2d': {
            'type': 'array',
            'items': {'type': 'object'},
          },
          'sfxCues': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'atSec': {'type': 'number'},
                'type': {'type': 'string'},
              },
            },
          },
          'summary': {'type': 'string'},
        },
        'required': ['title', 'hook', 'narrationLines', 'scenes2d'],
      };

  /// Mode A: Prompt-Only 2D Video Generation (Voiceover + Music + SFX + Full Free-Hand 2D Scenes).
  Future<StudioDraft> createFromPromptOnly({
    required String prompt,
    required String templateId,
    String aspect = '9:16',
    int targetDurationSec = 16,
    String? projectId,
    void Function(String stage, double progress)? onProgress,
  }) async {
    final tpl = ProTemplatesCatalog.byId(templateId);
    final dims = _aspectDimensions(aspect);
    final durMs = targetDurationSec.clamp(8, 90) * 1000;

    onProgress?.call('Planning free-hand 2D storyboard with AI Director...', 0.15);
    final plan = await _planWithAi(
      prompt: prompt,
      template: tpl,
      aspect: aspect,
      durationSec: targetDurationSec,
      hasSpeakerVideo: false,
    );

    final narrationText = plan.narrationLines.join('. ');
    String? voicePath;
    var actualVoiceDurMs = durMs;
    var voiceSegs = <({String text, int startMs, int endMs})>[];

    onProgress?.call('Generating on-device studio voiceover...', 0.42);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android && narrationText.trim().isNotEmpty) {
      try {
        final docs = await getApplicationDocumentsDirectory();
        final outWav = '${docs.path}/voiceovers/ai2d_${DateTime.now().millisecondsSinceEpoch}.wav';
        final tts = await MediaEngineService.synthesizeSpeechSegmented(
          text: narrationText,
          outputPath: outWav,
          rate: 1.03,
          pitch: 1.0,
        );
        voicePath = tts.path;
        actualVoiceDurMs = math.max(8000, tts.durationMs + 700);
        voiceSegs = tts.segments;
      } catch (_) {
        // If TTS engine unavailable in headless/test environment, continue with visual timing cleanly
      }
    }

    onProgress?.call('Synthesizing procedural soundtrack & SFX...', 0.65);
    var sfxPaths = <String, String>{};
    String? musicPath;
    String baseCanvasPath = '';
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final pack = await MediaEngineService.synthesizeAudioPack(
          mood: tpl.bgmMood,
          bpm: tpl.bgmBpm,
          bars: math.max(4, (actualVoiceDurMs / 2400).ceil()),
        );
        sfxPaths = pack.sfx;
        musicPath = pack.musicPath;
        baseCanvasPath = await MediaEngineService.ensureBaseCanvas(
          width: dims.width,
          height: dims.height,
          colorHex: tpl.bg,
        );
      } catch (_) {}
    }

    onProgress?.call('Assembling synchronized 2D timeline...', 0.86);
    final rawScenes = plan.scenes2d.isNotEmpty
        ? _fitScenesToDuration(plan.scenes2d, actualVoiceDurMs)
        : ProTemplatesCatalog.buildShowcaseScenes(
            templateId: tpl.id,
            title: plan.title,
            hook: plan.hook,
            metricValue: plan.metricValue,
            metricLabel: plan.metricLabel,
            bullets: plan.bullets,
            ctaText: plan.ctaText,
            hasSpeakerVideo: false,
            totalDurationMs: actualVoiceDurMs,
          );

    final captions = _buildSyncedCaptions(
      segments: voiceSegs,
      fallbackLines: plan.narrationLines,
      totalMs: actualVoiceDurMs,
      template: tpl,
      hasSplitVideo: false,
    );

    final sfxList = _buildSfxTrack(
      cues: plan.sfxCues,
      scenes: rawScenes,
      sfxPaths: sfxPaths,
      totalMs: actualVoiceDurMs,
    );

    final sourcePaths = <String, String>{
      if (baseCanvasPath.isNotEmpty) 'primary': baseCanvasPath,
      'vo_1': ?voicePath,
      'music_bg': ?musicPath,
      for (final e in sfxPaths.entries) 'sfx_${e.key}': e.value,
    };

    final ir = MobileEditIr(
      projectId: projectId ?? 'ai_2d',
      canvas: EditIrCanvas(
        aspect: aspect,
        width: dims.width,
        height: dims.height,
        fps: 30,
        background: tpl.bg,
      ),
      durationMs: actualVoiceDurMs,
      sources: [
        EditIrSource(
          assetId: 'primary',
          durationMs: actualVoiceDurMs,
          width: dims.width,
          height: dims.height,
        ),
        if (voicePath != null)
          EditIrSource(
            assetId: 'vo_1',
            durationMs: actualVoiceDurMs,
            width: 1,
            height: 1,
          ),
      ],
      clips: [
        EditIrClip(
          id: 'c_canvas',
          assetId: 'primary',
          sourceStartMs: 0,
          sourceEndMs: actualVoiceDurMs,
          timelineStartMs: 0,
          timelineEndMs: actualVoiceDurMs,
        ),
      ],
      captions: captions,
      scenes2d: rawScenes,
      audio: EditIrAudio(
        originalVolumeDb: -60,
        music: musicPath == null
            ? const []
            : [
                EditIrMusic(
                  id: 'bgm_1',
                  timelineStartMs: 0,
                  timelineEndMs: actualVoiceDurMs,
                  source: {'kind': 'file', 'path': musicPath, 'label': '${tpl.name} Groove'},
                  volumeDb: -16,
                  fadeInMs: 400,
                  fadeOutMs: 800,
                  duck: EditIrDuck(enabled: true, duckDb: -9, attackMs: 80, releaseMs: 280),
                ),
              ],
        sfx: sfxList,
        voiceovers: voicePath == null
            ? const []
            : [
                EditIrVoiceover(
                  id: 'vo_main',
                  timelineStartMs: 120,
                  durationMs: math.max(1000, actualVoiceDurMs - 400),
                  assetId: 'vo_1',
                  volumeDb: 0,
                ),
              ],
        speechRangesMs: [
          for (final seg in voiceSegs) [seg.startMs, seg.endMs],
        ],
      ),
    );

    final id = 'draft_2d_${DateTime.now().millisecondsSinceEpoch}';
    onProgress?.call('Ready', 1.0);
    return StudioDraft(
      id: id,
      title: plan.title,
      sourcePath: baseCanvasPath,
      sourcePaths: sourcePaths,
      ir: ir,
      updatedAt: DateTime.now(),
      projectId: projectId,
      hook: plan.hook,
      script: narrationText,
    );
  }

  /// Mode B: Enhance Existing Video with Prompt-Driven Free-Hand 2D Motion & SFX.
  Future<StudioDraft> enhanceUploadedVideo({
    required String sourcePath,
    required String prompt,
    required String templateId,
    String? projectId,
    void Function(String stage, double progress)? onProgress,
  }) async {
    final tpl = ProTemplatesCatalog.byId(templateId);
    onProgress?.call('Analyzing footage frames & pacing...', 0.18);

    int durationMs = 15000;
    int width = 1080;
    int height = 1920;
    double fps = 30;
    List<List<int>> silences = const [];

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final info = await MediaEngineService.getVideoInfo(sourcePath);
        durationMs = math.max(2000, info.durationMs);
        width = info.displayWidth > 0 ? info.displayWidth : 1080;
        height = info.displayHeight > 0 ? info.displayHeight : 1920;
        fps = info.frameRate ?? 30;
        final sil = await MediaEngineService.detectSilences(sourcePath: sourcePath);
        silences = [for (final s in sil) [s.startMs, s.endMs]];
      } catch (_) {}
    }

    final aspect = width > height
        ? '16:9'
        : (width == height ? '1:1' : '9:16');
    final normDims = _aspectDimensions(aspect);
    final canvasW = width >= 1080 ? (width.isOdd ? width - 1 : width) : normDims.width;
    final canvasH = height >= 1080 ? (height.isOdd ? height - 1 : height) : normDims.height;
    final durSec = (durationMs / 1000.0).round().clamp(6, 180);

    onProgress?.call('Directing 2D overlays, split-screens & SFX...', 0.5);
    final plan = await _planWithAi(
      prompt: prompt,
      template: tpl,
      aspect: aspect,
      durationSec: durSec,
      hasSpeakerVideo: true,
    );

    onProgress?.call('Synthesizing procedural SFX & ambient mix...', 0.78);
    var sfxPaths = <String, String>{};
    String? musicPath;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final pack = await MediaEngineService.synthesizeAudioPack(
          mood: tpl.bgmMood,
          bpm: tpl.bgmBpm,
          bars: math.max(4, (durationMs / 2400).ceil()),
        );
        sfxPaths = pack.sfx;
        musicPath = pack.musicPath;
      } catch (_) {}
    }

    final scenes = plan.scenes2d.isNotEmpty
        ? _fitScenesToDuration(plan.scenes2d, durationMs)
        : ProTemplatesCatalog.buildShowcaseScenes(
            templateId: tpl.id,
            title: plan.title,
            hook: plan.hook,
            metricValue: plan.metricValue,
            metricLabel: plan.metricLabel,
            bullets: plan.bullets,
            ctaText: plan.ctaText,
            hasSpeakerVideo: true,
            totalDurationMs: durationMs,
          );

    final sfxList = _buildSfxTrack(
      cues: plan.sfxCues,
      scenes: scenes,
      sfxPaths: sfxPaths,
      totalMs: durationMs,
    );

    final sourcePaths = <String, String>{
      'primary': sourcePath,
      'music_bg': ?musicPath,
      for (final e in sfxPaths.entries) 'sfx_${e.key}': e.value,
    };

    final ir = MobileEditIr(
      projectId: projectId ?? 'ai_2d',
      canvas: EditIrCanvas(
        aspect: aspect,
        width: canvasW,
        height: canvasH,
        fps: fps,
        background: tpl.bg,
      ),
      durationMs: durationMs,
      sources: [
        EditIrSource(
          assetId: 'primary',
          durationMs: durationMs,
          width: width,
          height: height,
        ),
      ],
      clips: [
        EditIrClip(
          id: 'c_main',
          assetId: 'primary',
          sourceStartMs: 0,
          sourceEndMs: durationMs,
          timelineStartMs: 0,
          timelineEndMs: durationMs,
          voiceCleanup: true,
        ),
      ],
      zooms: [
        EditIrZoom(
          id: 'z_hook',
          startMs: 300,
          endMs: math.min(durationMs, 2200),
          scale: 1.08,
          centerX: 0.5,
          centerY: 0.42,
        ),
      ],
      scenes2d: scenes,
      audio: EditIrAudio(
        originalVolumeDb: 0,
        music: musicPath == null
            ? const []
            : [
                EditIrMusic(
                  id: 'bgm_1',
                  timelineStartMs: 0,
                  timelineEndMs: durationMs,
                  source: {'kind': 'file', 'path': musicPath, 'label': '${tpl.name} Groove'},
                  volumeDb: -18,
                  fadeInMs: 400,
                  fadeOutMs: 700,
                  duck: EditIrDuck(enabled: true, duckDb: -10, attackMs: 80, releaseMs: 280),
                ),
              ],
        sfx: sfxList,
        speechRangesMs: silences.isEmpty ? [[0, durationMs]] : const [],
      ),
    );

    final id = 'draft_2d_${DateTime.now().millisecondsSinceEpoch}';
    onProgress?.call('Ready', 1.0);
    return StudioDraft(
      id: id,
      title: '${plan.title} · 2D',
      sourcePath: sourcePath,
      sourcePaths: sourcePaths,
      ir: ir,
      updatedAt: DateTime.now(),
      projectId: projectId,
      hook: plan.hook,
    );
  }

  Future<({
    String title,
    String hook,
    List<String> narrationLines,
    String metricValue,
    String metricLabel,
    List<String> bullets,
    String ctaText,
    List<Scene2D> scenes2d,
    List<({double atSec, String type})> sfxCues,
  })> _planWithAi({
    required String prompt,
    required ProTemplate2D template,
    required String aspect,
    required int durationSec,
    required bool hasSpeakerVideo,
  }) async {
    final skillsBlock = AgentSkillPacks.buildPromptBlock(
      format: '2d',
      maxSkills: 5,
    );
    final systemPrompt = '''
You are a 30-year veteran Motion Graphics & 2D Film Director with FULL creative freedom.
$skillsBlock

ACTIVE STYLE TEMPLATE: "${template.name}" (${template.id})
Palette: bg=${template.bg}, surface=${template.surface}, border=${template.surfaceBorder}, ink=${template.ink}, muted=${template.inkMuted}, accent=${template.accent}
Fonts: display="${template.fontDisplay}", body="${template.fontBody}", mono="${template.fontMono}"
Design Directives: ${template.promptDirectives}

You may freely invent ANY custom 2D animations in `scenes2d[]` using:
- backdrop modes: solid, linearGradient, radialGlow, dotGrid, lineGrid (use transparent if full-screen speaker)
- videoSlot.layout: ${hasSpeakerVideo ? 'fullscreen, split_bottom (splitRatio 0.42), split_top' : 'none'}
- nodes[]: card, rect, pillBadge, circle, ring, arc (sweepAngleDeg), svgPath (ANY custom SVG pathData within 100x100 viewBox!), line, arrow, text, typewriter, counter (fromValue, toValue, prefix, suffix), barChart (items:[{label,value,highlight}]), lineChart (points:[]), checklist (kicker, rows:[{label,atMs,highlight}]), waveform, group.
- Easing: linear, easeOutCubic, easeInOutCubic, easeOutBack, spring.
- Keep safe margins (x in 0.12..0.88, y in 0.10..0.84) and high legibility contrast.

Return ONLY strict JSON matching the schema.
''';

    final userPrompt = '''
Creator request: "$prompt"
Aspect: $aspect | Duration: ${durationSec}s | Uploaded speaker video: $hasSpeakerVideo.
Design a complete storyboard with sharp narrationLines and custom animated scenes2d (3 to 5 scenes spanning 0..${durationSec * 1000}ms) plus sfxCues (pop, click, whoosh, snap, chime).
''';

    if (!_router.shouldUseDirectLocalOrByok) {
      return _fallbackPlan(prompt: prompt, template: template);
    }

    try {
      final res = await _router.complete(
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        jsonSchema: _plan2dSchema,
        expectJson: true,
        temperature: 0.55,
        maxOutputTokens: 2048,
      );
      final j = AiInferenceRouter.decodeJsonObject(res.text);
      final title = (j['title']?.toString() ?? '').trim();
      final hook = (j['hook']?.toString() ?? '').trim();
      final narr = ((j['narrationLines'] as List?) ?? const [])
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final bullets = ((j['bullets'] as List?) ?? const [])
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final scenes = [
        for (final s in (j['scenes2d'] as List?) ?? const [])
          if (s is Map) Scene2D.fromJson(s.cast<String, dynamic>()),
      ].where((s) => s.endMs > s.startMs && s.nodes.isNotEmpty).toList();
      final sfx = [
        for (final c in (j['sfxCues'] as List?) ?? const [])
          if (c is Map)
            (
              atSec: (c['atSec'] as num?)?.toDouble() ?? 0.0,
              type: (c['type']?.toString() ?? 'pop').toLowerCase(),
            ),
      ];

      return (
        title: title.isNotEmpty ? title : _deriveTitle(prompt),
        hook: hook.isNotEmpty ? hook : _deriveTitle(prompt),
        narrationLines: narr.isNotEmpty ? narr : _fallbackNarration(prompt),
        metricValue: (j['metricValue']?.toString() ?? '').trim().isNotEmpty
            ? j['metricValue'].toString().trim()
            : '3.4x',
        metricLabel: (j['metricLabel']?.toString() ?? '').trim().isNotEmpty
            ? j['metricLabel'].toString().trim()
            : 'Impact Score',
        bullets: bullets.isNotEmpty ? bullets : _fallbackBullets(),
        ctaText: (j['ctaText']?.toString() ?? '').trim().isNotEmpty
            ? j['ctaText'].toString().trim()
            : '180 SOCIAL STUDIO',
        scenes2d: scenes,
        sfxCues: sfx,
      );
    } catch (_) {
      return _fallbackPlan(prompt: prompt, template: template);
    }
  }

  ({
    String title,
    String hook,
    List<String> narrationLines,
    String metricValue,
    String metricLabel,
    List<String> bullets,
    String ctaText,
    List<Scene2D> scenes2d,
    List<({double atSec, String type})> sfxCues,
  }) _fallbackPlan({required String prompt, required ProTemplate2D template}) {
    final cleanTitle = _deriveTitle(prompt);
    return (
      title: cleanTitle,
      hook: cleanTitle,
      narrationLines: _fallbackNarration(prompt),
      metricValue: '3.4x',
      metricLabel: 'Retention Lift',
      bullets: _fallbackBullets(),
      ctaText: '180 SOCIAL STUDIO',
      scenes2d: const [],
      sfxCues: const [
        (atSec: 0.15, type: 'pop'),
        (atSec: 3.8, type: 'whoosh'),
        (atSec: 8.9, type: 'click'),
        (atSec: 13.4, type: 'chime'),
      ],
    );
  }

  List<Scene2D> _fitScenesToDuration(List<Scene2D> raw, int totalMs) {
    final maxRawEnd = raw.map((s) => s.endMs).fold(1, math.max);
    final ratio = totalMs / maxRawEnd;
    return [
      for (final s in raw)
        Scene2D(
          id: s.id,
          startMs: (s.startMs * ratio).round().clamp(0, totalMs - 200),
          endMs: (s.endMs * ratio).round().clamp(200, totalMs),
          templateId: s.templateId,
          role: s.role,
          backdrop: s.backdrop,
          videoSlot: s.videoSlot,
          nodes: s.nodes,
          safeZoneAvoidFace: s.safeZoneAvoidFace,
          enter: s.enter,
          exit: s.exit,
        ),
    ];
  }

  List<EditIrCaption> _buildSyncedCaptions({
    required List<({String text, int startMs, int endMs})> segments,
    required List<String> fallbackLines,
    required int totalMs,
    required ProTemplate2D template,
    required bool hasSplitVideo,
  }) {
    final items = segments.isNotEmpty
        ? segments
        : () {
            final count = math.max(1, fallbackLines.length);
            final slice = (totalMs / count).round();
            return [
              for (var i = 0; i < count; i++)
                (
                  text: fallbackLines[i],
                  startMs: i * slice,
                  endMs: math.min(totalMs, (i + 1) * slice - 60),
                ),
            ];
          }();

    final isDark = _isDarkColor(template.bg);
    final out = <EditIrCaption>[];
    for (var i = 0; i < items.length; i++) {
      final seg = items[i];
      final wordsRaw = seg.text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      if (wordsRaw.isEmpty) continue;
      final segDur = math.max(300, seg.endMs - seg.startMs);
      final wordStep = segDur / wordsRaw.length;
      final irWords = [
        for (var wIdx = 0; wIdx < wordsRaw.length; wIdx++)
          EditIrWord(
            text: wordsRaw[wIdx],
            startMs: seg.startMs + (wIdx * wordStep).round(),
            endMs: seg.startMs + ((wIdx + 1) * wordStep).round(),
            highlight: wIdx == wordsRaw.length - 1,
          ),
      ];
      out.add(
        EditIrCaption(
          id: 'cap2d_$i',
          kind: 'caption',
          startMs: seg.startMs,
          endMs: math.max(seg.startMs + 250, seg.endMs),
          text: seg.text,
          words: irWords,
          style: {
            'preset': 'SPOTLIGHT_WORD',
            'animation': 'word_box',
            'fontFamily': template.fontBody,
            'fontWeight': 700,
            'fontSizePx': 50,
            'textColor': isDark ? '#FAFAFA' : '#18181B',
            'highlightColor': template.captionText,
            'wordActiveBgColor': template.captionPillBg,
            'wordActiveBgRadiusPx': template.cardRadiusPx > 0 ? 12 : 0,
            'wordActiveBgPadPx': 10,
            'strokeWidthPx': 0,
            'shadow': isDark,
            'positionX': 0.5,
            'positionY': hasSplitVideo ? 0.88 : 0.86,
            'maxWidthFraction': 0.84,
          },
        ),
      );
    }
    return out;
  }

  List<EditIrSfx> _buildSfxTrack({
    required List<({double atSec, String type})> cues,
    required List<Scene2D> scenes,
    required Map<String, String> sfxPaths,
    required int totalMs,
  }) {
    final normalized = <({int atMs, String type})>[];
    for (final c in cues) {
      normalized.add((atMs: (c.atSec * 1000).round().clamp(0, totalMs - 100), type: c.type));
    }
    if (normalized.isEmpty) {
      for (var i = 0; i < scenes.length; i++) {
        normalized.add((
          atMs: (scenes[i].startMs + 100).clamp(0, totalMs - 100),
          type: i == 0 ? 'snap' : (i == scenes.length - 1 ? 'chime' : 'whoosh'),
        ));
      }
    }
    return [
      for (var i = 0; i < normalized.length; i++)
        EditIrSfx(
          id: 'sfx_2d_$i',
          timelineStartMs: normalized[i].atMs,
          source: sfxPaths.containsKey(normalized[i].type)
              ? {'kind': 'file', 'path': sfxPaths[normalized[i].type]!}
              : {'kind': 'asset', 'assetId': 'sfx_${normalized[i].type}'},
          volumeDb: -6,
        ),
    ];
  }

  static ({int width, int height}) _aspectDimensions(String aspect) => switch (aspect) {
        '16:9' => (width: 1920, height: 1080),
        '1:1' => (width: 1080, height: 1080),
        '4:5' => (width: 1080, height: 1350),
        _ => (width: 1080, height: 1920),
      };

  static bool _isDarkColor(String hex) {
    final clean = hex.replaceAll('#', '');
    if (clean.length != 6) return true;
    final r = int.tryParse(clean.substring(0, 2), radix: 16) ?? 0;
    final g = int.tryParse(clean.substring(2, 4), radix: 16) ?? 0;
    final b = int.tryParse(clean.substring(4, 6), radix: 16) ?? 0;
    return (0.299 * r + 0.587 * g + 0.114 * b) < 140;
  }

  static String _deriveTitle(String prompt) {
    final clean = prompt.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) return '2D AI Reel';
    return clean.length <= 44 ? clean : '${clean.substring(0, 41)}...';
  }

  static List<String> _fallbackNarration(String prompt) {
    final topic = _deriveTitle(prompt);
    return [
      'Most creators overlook why $topic actually converts',
      'When your visuals lock tightly to key metrics viewers stay watching',
      'Build clean motion stories fast with 180 Social Studio',
    ];
  }

  static List<String> _fallbackBullets() => const [
        'Hook establishes clear tension inside 2 seconds',
        'Animated data & vectors clarify one core insight',
        'Synced voiceover and SFX lock pacing to the end',
      ];
}
