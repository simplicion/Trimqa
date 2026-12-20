import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/ai/agent_skill_packs.g.dart';
import '../../core/ai/ai_inference_router.dart';
import '../../core/native_engine/media_engine_service.dart';
import '../../core/native_engine/pro_templates_catalog.dart';
import '../../core/network/audio_transcription_service.dart';
import '../../core/providers.dart';
import '../studio/studio_drafts_service.dart';

final ai2dDirectorServiceProvider = Provider<Ai2dDirectorService>((ref) {
  return Ai2dDirectorService(
    ref.read(aiInferenceRouterProvider),
    transcriber: ref.read(transcriptionServiceProvider),
  );
});

/// Autonomous Prompt-to-2D Video & Video-to-2D Enhancement Director.
/// Gives the AI full free-hand access to the `SceneGraph2D` vector/motion engine while
/// inheriting cohesive styling from the 20 Minimalist-to-Editorial Pro Templates.
class Ai2dDirectorService {
  Ai2dDirectorService(this._router, {AudioTranscriptionService? transcriber})
      : _transcriber = transcriber;

  final AiInferenceRouter _router;
  final AudioTranscriptionService? _transcriber;

  static Map<String, Object?> get _plan2dSchema => {
        'type': 'object',
        'additionalProperties': false,
        'properties': {
          'title': {'type': 'string'},
          'hook': {'type': 'string'},
          'metricValue': {'type': 'string'},
          'metricLabel': {'type': 'string'},
          'bullets': {
            'type': 'array',
            'items': {'type': 'string'},
          },
          'ctaText': {'type': 'string'},
          'storyBeats': {
            'type': 'array',
            'items': {
              'type': 'object',
              'additionalProperties': false,
              'properties': {
                'startMs': {'type': 'integer'},
                'endMs': {'type': 'integer'},
                'visualType': {
                  'type': 'string',
                  'enum': [
                    'hook',
                    'concept',
                    'counter',
                    'barChart',
                    'lineChart',
                    'flowchart',
                    'checklist',
                    'comparison',
                    'waveform',
                    'callout',
                    'cta',
                  ],
                },
                'kicker': {'type': 'string'},
                'headline': {'type': 'string'},
                'subline': {'type': 'string'},
                'value': {'type': 'string'},
                'items': {
                  'type': 'array',
                  'items': {'type': 'string'},
                },
                'points': {
                  'type': 'array',
                  'items': {'type': 'number'},
                },
                'leftLabel': {'type': 'string'},
                'rightLabel': {'type': 'string'},
                'iconConcept': {
                  'type': 'string',
                  'enum': ['shield', 'growth', 'target', 'funnel', 'rocket', 'check', 'lock', 'bolt', 'chart', 'spark'],
                },
                'sfx': {
                  'type': 'string',
                  'enum': ['pop', 'chime', 'whoosh', 'snap', 'click'],
                },
              },
              'required': [
                'startMs',
                'endMs',
                'visualType',
                'kicker',
                'headline',
                'subline',
                'value',
                'items',
                'points',
                'leftLabel',
                'rightLabel',
                'iconConcept',
                'sfx',
              ],
            },
          },
        },
        'required': ['title', 'hook', 'metricValue', 'metricLabel', 'bullets', 'ctaText', 'storyBeats'],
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
    final List<Scene2D> rawScenes;
    if (plan.scenes2d.isNotEmpty) {
      rawScenes = _fitScenesToDuration(plan.scenes2d, actualVoiceDurMs);
    } else if (plan.storyBeats.isNotEmpty) {
      rawScenes = ProTemplatesCatalog.buildBeatDrivenFull2dScenes(
        templateId: tpl.id,
        aspect: aspect,
        beats: _alignBeatsToDuration(plan.storyBeats, actualVoiceDurMs),
      );
    } else {
      rawScenes = ProTemplatesCatalog.buildShowcaseScenes(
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
    }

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

  /// Mode C: Video Voice -> Full 2D Motion Graphic Video (uses ONLY the uploaded video's speech audio,
  /// strips speaker camera frames cleanly behind an animated full-screen 2D canvas driven by Local Gemma 4).
  Future<StudioDraft> createFull2dFromVideoVoice({
    required String sourcePath,
    required String templateId,
    String prompt = '',
    String aspect = '9:16',
    List<({String text, int startMs, int endMs})> transcriptSegments = const [],
    List<List<int>> silencesOverride = const [],
    int? durationMsOverride,
    String? projectId,
    void Function(String stage, double progress)? onProgress,
  }) async {
    final tpl = ProTemplatesCatalog.byId(templateId);
    final dims = _aspectDimensions(aspect);
    onProgress?.call('Extracting voice track & pacing...', 0.14);

    var rawDurationMs = durationMsOverride ?? 30000;
    var detectedSilences = silencesOverride;
    String voiceAssetPath = sourcePath;

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final info = await MediaEngineService.getVideoInfo(sourcePath);
        if (durationMsOverride == null) {
          rawDurationMs = math.max(3000, info.durationMs);
        }
        if (detectedSilences.isEmpty) {
          final sil = await MediaEngineService.detectSilences(sourcePath: sourcePath);
          detectedSilences = [for (final s in sil) [s.startMs, s.endMs]];
        }
        final docs = await getApplicationDocumentsDirectory();
        final audioOut = '${docs.path}/voiceovers/voice_src_${DateTime.now().millisecondsSinceEpoch}.m4a';
        final extracted = await MediaEngineService.extractAudio(
          sourcePath: sourcePath,
          destPath: audioOut,
          format: SttAudioFormat.m4a,
        );
        if (extracted.path.isNotEmpty) {
          voiceAssetPath = extracted.path;
        }
      } catch (_) {}
    }

    // Auto-transcribe extracted voice when the caller did not supply segments.
    // Fails gracefully when offline so 100% on-device Gemma 4 workflows never block.
    var effectiveTranscriptSegments = transcriptSegments;
    if (effectiveTranscriptSegments.isEmpty &&
        _transcriber != null &&
        voiceAssetPath.isNotEmpty) {
      onProgress?.call('Transcribing voice track for scene sync...', 0.28);
      try {
        final transcript = await _transcriber.transcribe(voiceAssetPath);
        effectiveTranscriptSegments = _groupTranscriptWords(transcript.words);
      } catch (e) {
        debugPrint('[Ai2dDirectorService] Auto-transcription skipped/offline: $e');
      }
    }

    // Build silence-tightened speech chunks (> 480ms dead gaps removed cleanly with 110ms breath padding)
    final keptRanges = _computeSpeechRangesAfterSilenceTrim(
      rawDurationMs: rawDurationMs,
      silencesMs: detectedSilences,
    );
    final voiceoverSegments = <EditIrVoiceover>[];
    final speechRangesTimeline = <List<int>>[];
    var tlCursor = 0;
    for (var i = 0; i < keptRanges.length; i++) {
      final srcStart = keptRanges[i][0];
      final srcEnd = keptRanges[i][1];
      final segDur = math.max(250, srcEnd - srcStart);
      voiceoverSegments.add(
        EditIrVoiceover(
          id: 'vo_cut_$i',
          timelineStartMs: tlCursor,
          sourceStartMs: srcStart,
          durationMs: segDur,
          assetId: 'vo_src',
          volumeDb: 0,
          fadeInMs: i == 0 ? 40 : 18,
          fadeOutMs: i == keptRanges.length - 1 ? 80 : 18,
        ),
      );
      speechRangesTimeline.add([tlCursor, tlCursor + segDur]);
      tlCursor += segDur;
    }
    final finalDurMs = math.max(4000, tlCursor);
    final durSec = (finalDurMs / 1000.0).round().clamp(6, 180);

    // Map transcript segments across silence cuts into post-cut timeline milliseconds
    final postCutCaptions = _remapSegmentsAcrossCuts(effectiveTranscriptSegments, keptRanges);
    final transcriptSummary = postCutCaptions.isNotEmpty
        ? postCutCaptions.map((s) => '[${(s.startMs / 1000).toStringAsFixed(1)}s] ${s.text}').join('\n')
        : (prompt.trim().isNotEmpty ? prompt.trim() : 'Creator voiceover explainer reel');

    onProgress?.call('Choreographing full 2D motion scenes with Local AI...', 0.45);
    final effectivePrompt = prompt.trim().isNotEmpty
        ? prompt.trim()
        : 'Create a rhythmic, dynamic full 2D motion graphic video synchronized strictly to this voiceover';
    final plan = await _planWithAi(
      prompt: effectivePrompt,
      template: tpl,
      aspect: aspect,
      durationSec: durSec,
      hasSpeakerVideo: false,
      transcriptContext: transcriptSummary,
    );

    onProgress?.call('Synthesizing matching BGM & SFX on-device...', 0.72);
    var sfxPaths = <String, String>{};
    String? musicPath;
    String baseCanvasPath = '';
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final pack = await MediaEngineService.synthesizeAudioPack(
          mood: tpl.bgmMood,
          bpm: tpl.bgmBpm,
          bars: math.max(4, (finalDurMs / 2400).ceil()),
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

    onProgress?.call('Building SceneGraph2D timeline & synced captions...', 0.90);
    final List<Scene2D> scenes;
    if (plan.scenes2d.isNotEmpty && plan.scenes2d.length >= (durSec >= 35 ? 6 : 4)) {
      scenes = _fitScenesToDuration(plan.scenes2d, finalDurMs);
    } else if (plan.storyBeats.isNotEmpty) {
      scenes = ProTemplatesCatalog.buildBeatDrivenFull2dScenes(
        templateId: tpl.id,
        aspect: aspect,
        beats: _alignBeatsToDuration(plan.storyBeats, finalDurMs),
      );
    } else {
      scenes = ProTemplatesCatalog.buildBeatDrivenFull2dScenes(
        templateId: tpl.id,
        aspect: aspect,
        beats: _alignBeatsToDuration(
          _defaultVoiceBeats(plan: plan, durSec: durSec),
          finalDurMs,
        ),
      );
    }

    final captions = _buildSyncedCaptions(
      segments: postCutCaptions,
      fallbackLines: plan.narrationLines,
      totalMs: finalDurMs,
      template: tpl,
      hasSplitVideo: false,
    );

    final sfxList = _buildSfxTrack(
      cues: plan.sfxCues,
      scenes: scenes,
      sfxPaths: sfxPaths,
      totalMs: finalDurMs,
    );

    final sourcePaths = <String, String>{
      if (baseCanvasPath.isNotEmpty) 'primary': baseCanvasPath,
      'vo_src': voiceAssetPath,
      'music_bg': ?musicPath,
      for (final e in sfxPaths.entries) 'sfx_${e.key}': e.value,
    };

    final ir = MobileEditIr(
      projectId: projectId ?? 'ai_2d_voice',
      canvas: EditIrCanvas(
        aspect: aspect,
        width: dims.width,
        height: dims.height,
        fps: 30,
        background: tpl.bg,
      ),
      durationMs: finalDurMs,
      sources: [
        EditIrSource(
          assetId: 'primary',
          durationMs: finalDurMs,
          width: dims.width,
          height: dims.height,
        ),
        EditIrSource(
          assetId: 'vo_src',
          durationMs: rawDurationMs,
          width: 1,
          height: 1,
        ),
      ],
      clips: [
        EditIrClip(
          id: 'c_canvas',
          assetId: 'primary',
          sourceStartMs: 0,
          sourceEndMs: finalDurMs,
          timelineStartMs: 0,
          timelineEndMs: finalDurMs,
        ),
      ],
      captions: captions,
      scenes2d: scenes,
      audio: EditIrAudio(
        originalVolumeDb: -60,
        music: musicPath == null
            ? const []
            : [
                EditIrMusic(
                  id: 'bgm_1',
                  timelineStartMs: 0,
                  timelineEndMs: finalDurMs,
                  source: {'kind': 'file', 'path': musicPath, 'label': '${tpl.name} Groove'},
                  volumeDb: -16,
                  fadeInMs: 400,
                  fadeOutMs: 800,
                  duck: EditIrDuck(enabled: true, duckDb: -12, attackMs: 60, releaseMs: 260),
                ),
              ],
        sfx: sfxList,
        voiceovers: voiceoverSegments,
        speechRangesMs: speechRangesTimeline,
      ),
    );

    final id = 'draft_voice2d_${DateTime.now().millisecondsSinceEpoch}';
    onProgress?.call('Ready', 1.0);
    return StudioDraft(
      id: id,
      title: '${plan.title} · 2D Motion',
      sourcePath: baseCanvasPath.isNotEmpty ? baseCanvasPath : sourcePath,
      sourcePaths: sourcePaths,
      ir: ir,
      updatedAt: DateTime.now(),
      projectId: projectId,
      hook: plan.hook,
      script: transcriptSummary,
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
    List<StoryBeat2D> storyBeats,
    List<Scene2D> scenes2d,
    List<({double atSec, String type})> sfxCues,
  })> _planWithAi({
    required String prompt,
    required ProTemplate2D template,
    required String aspect,
    required int durationSec,
    required bool hasSpeakerVideo,
    String? transcriptContext,
  }) async {
    final skillsBlock = AgentSkillPacks.buildPromptBlock(
      format: '2d',
      maxSkills: 5,
    );
    final beatCount = (durationSec / 7.0).round().clamp(4, 10);
    final systemPrompt = '''
You are a 30-year veteran Motion Graphics & 2D Film Director with FULL creative freedom.
$skillsBlock

ACTIVE STYLE TEMPLATE: "${template.name}" (${template.id})
Palette: bg=${template.bg}, surface=${template.surface}, border=${template.surfaceBorder}, ink=${template.ink}, muted=${template.inkMuted}, accent=${template.accent}
Fonts: display="${template.fontDisplay}", body="${template.fontBody}", mono="${template.fontMono}"
Design Directives: ${template.promptDirectives}

Root rules:
- `metricValue`: crisp hero stat like "3.2x" or "92%". `bullets`: 3 concise takeaways (3-6 words each).
- `storyBeats`: $beatCount non-overlapping beats covering 0..${durationSec * 1000}ms (start with `hook`, end with `cta`, NEVER repeat visualType twice in a row).
- Populate each beat's matching fields (use "" or [] when unused; keep strings ultra-short <=5 words):
  * `counter`: numeric `value` (e.g. "92%", "3.1x"), `items=[]`, `points=[]`.
  * `barChart`: 3 short `items` labels (1-2 words max) + matching `points` (20..98).
  * `lineChart`: 5 `points` trend values (15..98).
  * `flowchart`: 3 sequential stage strings in `items` (2-4 words each).
  * `checklist`: 3 crisp rules in `items`.
  * `comparison`: concise `leftLabel` (Problem) and `rightLabel` (Solution).
- Keep headlines 3-7 words, kicker 1-2 words max, Latin text only. Return strict compact JSON.
''';

    final userPrompt = '''
Creator request: "$prompt"
Aspect: $aspect | Total Duration: ${durationSec * 1000}ms | Uploaded speaker video: $hasSpeakerVideo.
${transcriptContext != null && transcriptContext.trim().isNotEmpty ? 'TIMED VOICEOVER SCRIPT:\n$transcriptContext\n' : ''}
Output `title`, `hook`, `metricValue`, `metricLabel`, `bullets`, `ctaText`, and $beatCount varied `storyBeats[]` items synced to the spoken timestamps.
''';

    if (!_router.shouldUseDirectLocalOrByok) {
      return _fallbackPlan(prompt: prompt, template: template, durationSec: durationSec);
    }

    try {
      final res = await _router.complete(
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        jsonSchema: _plan2dSchema,
        expectJson: true,
        temperature: 0.45,
        maxOutputTokens: 2600,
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
      final rawBeats = (j['storyBeats'] as List?) ?? const [];
      final beats = <StoryBeat2D>[
        for (final raw in rawBeats)
          if (raw is Map && (raw['headline']?.toString().trim().isNotEmpty ?? false))
            StoryBeat2D(
              startMs: (raw['startMs'] as num?)?.toInt() ?? 0,
              endMs: (raw['endMs'] as num?)?.toInt() ?? 0,
              visualType: raw['visualType']?.toString() ?? 'concept',
              kicker: raw['kicker']?.toString(),
              headline: raw['headline'].toString().trim(),
              subline: (raw['subline'] ?? raw['description'])?.toString(),
              value: raw['value']?.toString(),
              items: [
                for (final it in (raw['items'] as List?) ?? const [])
                  if (it.toString().trim().isNotEmpty) it.toString().trim(),
              ],
              points: [
                for (final pt in (raw['points'] as List?) ?? const [])
                  if (pt is num) pt.toDouble(),
              ],
              iconConcept: raw['iconConcept']?.toString(),
              leftLabel: raw['leftLabel']?.toString(),
              rightLabel: raw['rightLabel']?.toString(),
            ),
      ];
      final scenes = [
        for (final s in (j['scenes2d'] as List?) ?? const [])
          if (s is Map) Scene2D.fromJson(s.cast<String, dynamic>()),
      ].where((s) => s.endMs > s.startMs && s.nodes.isNotEmpty).toList();
      final rootSfx = [
        for (final c in (j['sfxCues'] as List?) ?? const [])
          if (c is Map)
            (
              atSec: (c['atSec'] as num?)?.toDouble() ?? 0.0,
              type: (c['type']?.toString() ?? 'pop').toLowerCase(),
            ),
      ];
      final beatSfx = <({double atSec, String type})>[
        for (final raw in rawBeats)
          if (raw is Map && (raw['sfx']?.toString().trim().isNotEmpty ?? false))
            (
              atSec: ((raw['startMs'] as num?)?.toDouble() ?? 0.0) / 1000.0,
              type: raw['sfx'].toString().trim().toLowerCase(),
            ),
      ];
      final sfx = rootSfx.isNotEmpty ? rootSfx : beatSfx;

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
        storyBeats: beats,
        scenes2d: scenes,
        sfxCues: sfx,
      );
    } catch (_) {
      return _fallbackPlan(prompt: prompt, template: template, durationSec: durationSec);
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
    List<StoryBeat2D> storyBeats,
    List<Scene2D> scenes2d,
    List<({double atSec, String type})> sfxCues,
  }) _fallbackPlan({
    required String prompt,
    required ProTemplate2D template,
    int durationSec = 16,
  }) {
    final cleanTitle = _deriveTitle(prompt);
    return (
      title: cleanTitle,
      hook: cleanTitle,
      narrationLines: _fallbackNarration(prompt),
      metricValue: '3.4x',
      metricLabel: 'Retention Lift',
      bullets: _fallbackBullets(),
      ctaText: '180 SOCIAL STUDIO',
      storyBeats: const [],
      scenes2d: const [],
      sfxCues: [
        const (atSec: 0.15, type: 'pop'),
        const (atSec: 3.8, type: 'whoosh'),
        (atSec: (durationSec * 0.55).clamp(5.0, 45.0), type: 'click'),
        (atSec: math.max(8.0, durationSec - 2.2), type: 'chime'),
      ],
    );
  }

  static List<StoryBeat2D> _alignBeatsToDuration(List<StoryBeat2D> beats, int totalMs) {
    if (beats.isEmpty) return const [];
    final allExplicit = beats.every((b) => b.endMs > b.startMs);
    if (allExplicit) {
      final maxEnd = beats.map((b) => b.endMs).fold(1, math.max);
      final ratio = totalMs / maxEnd;
      return [
        for (final b in beats)
          StoryBeat2D(
            startMs: (b.startMs * ratio).round().clamp(0, totalMs - 200),
            endMs: (b.endMs * ratio).round().clamp(200, totalMs),
            visualType: b.visualType,
            kicker: b.kicker,
            headline: b.headline,
            subline: b.subline,
            value: b.value,
            items: b.items,
            points: b.points,
            iconConcept: b.iconConcept,
            leftLabel: b.leftLabel,
            rightLabel: b.rightLabel,
          ),
      ];
    }
    final step = totalMs / beats.length;
    return [
      for (var i = 0; i < beats.length; i++)
        StoryBeat2D(
          startMs: (i * step).round(),
          endMs: i == beats.length - 1 ? totalMs : ((i + 1) * step).round(),
          visualType: beats[i].visualType,
          kicker: beats[i].kicker,
          headline: beats[i].headline,
          subline: beats[i].subline,
          value: beats[i].value,
          items: beats[i].items,
          points: beats[i].points,
          iconConcept: beats[i].iconConcept,
          leftLabel: beats[i].leftLabel,
          rightLabel: beats[i].rightLabel,
        ),
    ];
  }

  static List<StoryBeat2D> _defaultVoiceBeats({
    required ({
      String title,
      String hook,
      List<String> narrationLines,
      String metricValue,
      String metricLabel,
      List<String> bullets,
      String ctaText,
      List<StoryBeat2D> storyBeats,
      List<Scene2D> scenes2d,
      List<({double atSec, String type})> sfxCues,
    }) plan,
    required int durSec,
  }) {
    final targetCount = (durSec / 5.5).round().clamp(4, 12);
    final seed = <StoryBeat2D>[
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'hook',
        kicker: plan.title,
        headline: plan.hook,
        iconConcept: 'spark',
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'counter',
        kicker: 'KEY SIGNAL',
        headline: plan.metricLabel,
        value: plan.metricValue,
        subline: plan.metricLabel,
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'barChart',
        kicker: 'BREAKDOWN',
        headline: 'Impact Across Iterations',
        items: const ['Raw', 'Audit', 'Reframe', 'Pass'],
        points: const [24, 48, 72, 96],
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'flowchart',
        kicker: 'WORKFLOW',
        headline: plan.title,
        items: plan.bullets,
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'lineChart',
        kicker: 'TRAJECTORY',
        headline: 'Retention & Approval Climb',
        subline: plan.metricLabel,
        points: const [18, 28, 34, 58, 76, 94],
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'comparison',
        kicker: 'CONTRAST',
        headline: 'What Fails vs What Passes',
        leftLabel: 'Direct claims trigger bans',
        rightLabel: 'Smart creative passes fast',
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'waveform',
        kicker: 'VOICE INSIGHT',
        headline: plan.narrationLines.firstOrNull ?? plan.hook,
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'checklist',
        kicker: 'ACTION STEPS',
        headline: plan.title,
        items: plan.bullets,
      ),
    ];
    final picked = seed.take(math.max(3, targetCount - 1)).toList()
      ..add(
        StoryBeat2D(
          startMs: 0,
          endMs: 0,
          visualType: 'cta',
          kicker: 'NEXT STEP',
          headline: plan.title,
          value: plan.ctaText,
        ),
      );
    return picked;
  }

  static List<List<int>> _computeSpeechRangesAfterSilenceTrim({
    required int rawDurationMs,
    required List<List<int>> silencesMs,
  }) {
    if (silencesMs.isEmpty) {
      return [[0, math.max(1000, rawDurationMs)]];
    }
    const minCutGapMs = 460;
    const padMs = 110;
    final cuts = <List<int>>[];
    for (final gap in silencesMs) {
      if (gap.length < 2) continue;
      final gs = gap[0].clamp(0, rawDurationMs);
      final ge = gap[1].clamp(0, rawDurationMs);
      final gd = ge - gs;
      if (gs <= 80 && gd >= 350) {
        cuts.add([0, math.max(0, ge - 80)]);
      } else if (ge >= rawDurationMs - 250 && gd >= 350) {
        cuts.add([math.min(rawDurationMs, gs + 140), rawDurationMs]);
      } else if (gd >= minCutGapMs) {
        final cs = gs + padMs;
        final ce = ge - padMs;
        if (ce - cs >= 220) cuts.add([cs, ce]);
      }
    }
    if (cuts.isEmpty) {
      return [[0, math.max(1000, rawDurationMs)]];
    }
    cuts.sort((a, b) => a[0].compareTo(b[0]));
    final kept = <List<int>>[];
    var cursor = 0;
    for (final c in cuts) {
      if (c[0] > cursor + 150) {
        kept.add([cursor, c[0]]);
      }
      if (c[1] > cursor) cursor = c[1];
    }
    if (rawDurationMs - cursor > 150) {
      kept.add([cursor, rawDurationMs]);
    }
    return kept.isEmpty ? [[0, math.max(1000, rawDurationMs)]] : kept;
  }

  static List<({String text, int startMs, int endMs})> _groupTranscriptWords(
    List<TranscriptWord> words, {
    int maxWordsPerCue = 5,
    int maxCueDurationMs = 2800,
  }) {
    if (words.isEmpty) return const [];
    final out = <({String text, int startMs, int endMs})>[];
    final buf = <TranscriptWord>[];

    void flush() {
      if (buf.isEmpty) return;
      final text = buf.map((w) => w.text.trim()).where((t) => t.isNotEmpty).join(' ');
      if (text.isNotEmpty) {
        out.add((
          text: text,
          startMs: buf.first.startMs,
          endMs: math.max(buf.first.startMs + 280, buf.last.endMs),
        ));
      }
      buf.clear();
    }

    for (final w in words) {
      if (w.text.trim().isEmpty) continue;
      if (buf.isNotEmpty &&
          (buf.length >= maxWordsPerCue ||
              (w.endMs - buf.first.startMs) > maxCueDurationMs)) {
        flush();
      }
      buf.add(w);
    }
    flush();
    return out;
  }

  static List<({String text, int startMs, int endMs})> _remapSegmentsAcrossCuts(
    List<({String text, int startMs, int endMs})> rawSegments,
    List<List<int>> keptRanges,
  ) {
    if (rawSegments.isEmpty) return const [];
    final out = <({String text, int startMs, int endMs})>[];
    var tlCursor = 0;
    for (final r in keptRanges) {
      final srcS = r[0];
      final srcE = r[1];
      final offset = tlCursor - srcS;
      for (final seg in rawSegments) {
        final ovS = math.max(seg.startMs, srcS);
        final ovE = math.min(seg.endMs, srcE);
        if (ovE - ovS >= 280) {
          out.add((
            text: seg.text,
            startMs: math.max(0, ovS + offset),
            endMs: math.max(100, ovE + offset),
          ));
        }
      }
      tlCursor += srcE - srcS;
    }
    return out;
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
