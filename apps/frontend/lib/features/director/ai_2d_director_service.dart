import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/ai/agent_skill_packs.g.dart';
import '../../core/ai/ai_inference_router.dart';
import '../../core/ai/local_script_generator.dart';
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
        'required': ['title', 'hook', 'narrationLines', 'metricValue', 'metricLabel', 'bullets', 'ctaText', 'storyBeats'],
      };

  /// Mode A: Prompt-Only / Script-to-2D Video Generation
  /// (Full Script + Voiceover + Music + SFX + Full Free-Hand 2D Scenes up to 180s).
  Future<StudioDraft> createFromPromptOnly({
    required String prompt,
    required String templateId,
    String aspect = '9:16',
    int targetDurationSec = 16,
    List<String> scriptLines = const [],
    List<({String text, int startMs, int endMs})> transcriptSegments = const [],
    String? voiceAssetPathOverride,
    String? titleOverride,
    String? hookOverride,
    String? projectId,
    void Function(String stage, double progress)? onProgress,
  }) async {
    final tpl = ProTemplatesCatalog.byId(templateId);
    final dims = _aspectDimensions(aspect);
    final clampedSec = targetDurationSec.clamp(8, 180);
    final durMs = clampedSec * 1000;

    // 1. Acquire spoken narration script: use caller's scriptLines / transcriptSegments if provided;
    // otherwise for long-form (>= 45s) draft a full multi-act script via LocalScriptGenerator first.
    var effectiveScriptLines = [
      for (final l in scriptLines)
        if (l.trim().isNotEmpty) l.trim(),
    ];
    var effectiveTitle = titleOverride?.trim() ?? '';
    var effectiveHook = hookOverride?.trim() ?? '';

    if (effectiveScriptLines.isEmpty &&
        transcriptSegments.isEmpty &&
        clampedSec >= 45 &&
        _router.shouldUseDirectLocalOrByok) {
      onProgress?.call('Writing ${clampedSec}s script with Local AI...', 0.10);
      try {
        final scriptGen = LocalScriptGenerator(_router);
        final scriptOut = await scriptGen.generateTopicScript(
          topic: prompt,
          durationSec: clampedSec,
          projectId: projectId ?? 'ai_2d',
          platforms: aspect == '16:9' ? const ['youtube', 'linkedin'] : const ['instagram', 'youtube'],
          format: 'reel',
        );
        final piece = scriptOut.job.piece;
        final rawBrief = piece?.videoScriptOrHooks.trim() ?? '';
        final brief = rawBrief.isNotEmpty
            ? (jsonDecode(rawBrief) as Map).cast<String, dynamic>()
            : <String, dynamic>{};
        final prod = brief['productionScript'];
        final scenes = prod is Map ? (prod['scenes'] as List? ?? const []) : const [];
        effectiveScriptLines = [
          for (final s in scenes)
            if (s is Map && (s['spokenLine']?.toString().trim().isNotEmpty ?? false))
              s['spokenLine'].toString().trim(),
        ];
        if (effectiveTitle.isEmpty && piece != null) {
          effectiveTitle = piece.headline.trim();
        }
        if (effectiveHook.isEmpty) {
          effectiveHook = (brief['spokenHook']?.toString() ?? '').trim();
        }
      } catch (e) {
        debugPrint('[Ai2dDirectorService] Long-form LocalScriptGenerator pre-pass skipped: $e');
      }
    }

    // Build initial narration text & optional estimated transcript context for scene choreography
    var narrationText = transcriptSegments.isNotEmpty
        ? joinNarrationLines(transcriptSegments.map((s) => s.text))
        : joinNarrationLines(effectiveScriptLines);
    var voicePath = (voiceAssetPathOverride != null && voiceAssetPathOverride.isNotEmpty)
        ? voiceAssetPathOverride
        : null;
    var actualVoiceDurMs = transcriptSegments.isNotEmpty
        ? math.max(durMs, transcriptSegments.last.endMs)
        : durMs;
    var voiceSegs = List<({String text, int startMs, int endMs})>.from(transcriptSegments);

    // On Android, synthesize real sentence-chunked WAV audio when caller didn't pre-supply an audio file.
    if (voicePath == null &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        narrationText.trim().isNotEmpty) {
      onProgress?.call('Generating on-device studio voiceover...', 0.30);
      try {
        final docs = await getApplicationDocumentsDirectory();
        final outWav = '${docs.path}/voiceovers/ai2d_${DateTime.now().millisecondsSinceEpoch}.wav';
        final tts = await MediaEngineService.synthesizeSpeechSegmented(
          text: narrationText,
          outputPath: outWav,
          rate: 1.02,
          pitch: 1.0,
        );
        voicePath = tts.path;
        actualVoiceDurMs = math.max(durMs, tts.durationMs + 700);
        if (tts.segments.isNotEmpty) {
          voiceSegs = tts.segments;
        }
      } catch (_) {}
    }

    if (voiceSegs.isEmpty && effectiveScriptLines.isNotEmpty) {
      voiceSegs = _estimateSegmentsFromLines(effectiveScriptLines, actualVoiceDurMs);
    }

    final transcriptContext = voiceSegs.isNotEmpty
        ? voiceSegs.map((s) => '[${(s.startMs / 1000).toStringAsFixed(1)}s] ${s.text}').join('\n')
        : null;
    final actualDurSec = (actualVoiceDurMs / 1000.0).round().clamp(8, 180);

    onProgress?.call('Planning free-hand 2D storyboard with AI Director...', 0.48);
    var plan = await _planWithAi(
      prompt: prompt,
      template: tpl,
      aspect: aspect,
      durationSec: actualDurSec,
      hasSpeakerVideo: false,
      transcriptContext: transcriptContext,
      targetBeatCount: voiceSegs.length >= 4 && voiceSegs.length <= 22 ? voiceSegs.length : null,
    );

    if (effectiveScriptLines.isNotEmpty || voiceSegs.isNotEmpty) {
      plan = (
        title: effectiveTitle.isNotEmpty ? effectiveTitle : plan.title,
        hook: effectiveHook.isNotEmpty ? effectiveHook : plan.hook,
        narrationLines: effectiveScriptLines.isNotEmpty
            ? effectiveScriptLines
            : [for (final s in voiceSegs) s.text],
        metricValue: plan.metricValue,
        metricLabel: plan.metricLabel,
        bullets: plan.bullets,
        ctaText: plan.ctaText,
        storyBeats: plan.storyBeats,
        scenes2d: plan.scenes2d,
        sfxCues: plan.sfxCues,
      );
    }

    if (narrationText.trim().isEmpty) {
      narrationText = joinNarrationLines(plan.narrationLines);
    }

    if (voicePath == null &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        narrationText.trim().isNotEmpty) {
      onProgress?.call('Generating on-device studio voiceover...', 0.62);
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
        actualVoiceDurMs = math.max(actualVoiceDurMs, tts.durationMs + 700);
        if (tts.segments.isNotEmpty) voiceSegs = tts.segments;
      } catch (_) {}
    }

    onProgress?.call('Synthesizing procedural soundtrack & SFX...', 0.76);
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
        beats: sanitizeAndAlignBeats(
          beats: plan.storyBeats,
          totalMs: actualVoiceDurMs,
          voiceSegs: voiceSegs,
          title: plan.title,
          hook: plan.hook,
          metricLabel: plan.metricLabel,
          ctaText: plan.ctaText,
        ),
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
      targetBeatCount: postCutCaptions.length >= 4 && postCutCaptions.length <= 22
          ? postCutCaptions.length
          : null,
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
        beats: sanitizeAndAlignBeats(
          beats: plan.storyBeats,
          totalMs: finalDurMs,
          voiceSegs: postCutCaptions,
          title: plan.title,
          hook: plan.hook,
          metricLabel: plan.metricLabel,
          ctaText: plan.ctaText,
        ),
      );
    } else {
      scenes = ProTemplatesCatalog.buildBeatDrivenFull2dScenes(
        templateId: tpl.id,
        aspect: aspect,
        beats: sanitizeAndAlignBeats(
          beats: _defaultVoiceBeats(plan: plan, durSec: durSec),
          totalMs: finalDurMs,
          voiceSegs: postCutCaptions,
          title: plan.title,
          hook: plan.hook,
          metricLabel: plan.metricLabel,
          ctaText: plan.ctaText,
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
    int? targetBeatCount,
  }) async {
    final skillsBlock = AgentSkillPacks.buildPromptBlock(
      format: '2d',
      maxSkills: 5,
    );
    final totalBeats = (targetBeatCount ?? (durationSec / 6.5).round()).clamp(4, 22);
    final systemPrompt = '''
You are a 30-year veteran Motion Graphics & 2D Film Director with FULL creative freedom.
$skillsBlock

ACTIVE STYLE TEMPLATE: "${template.name}" (${template.id})
Palette: bg=${template.bg}, surface=${template.surface}, border=${template.surfaceBorder}, ink=${template.ink}, muted=${template.inkMuted}, accent=${template.accent}
Fonts: display="${template.fontDisplay}", body="${template.fontBody}", mono="${template.fontMono}"
Design Directives: ${template.promptDirectives}

Root rules:
- `narrationLines`: spoken sentences when no pre-written script was provided (concise conversational lines).
- `metricValue`: crisp hero stat like "3.2x" or "92%". `bullets`: 3 concise takeaways (3-6 words each).
- `storyBeats`: non-overlapping beats covering the requested window:
  * Beat 1 MUST use `visualType: "hook"` with a punchy 3-6 word headline grounded in the opening line.
  * Final beat MUST use `visualType: "cta"` with a 2-5 word action phrase in `value` (letters only, e.g. "Start Your Daily System", NEVER a bare number).
  * NEVER repeat `visualType` consecutively; limit `barChart` and `lineChart` to max 2 per 6 beats by mixing in `concept`, `callout`, `waveform`, `checklist`, `flowchart`, `comparison`, and `counter`.
- Populate each beat's matching fields (use "" or [] when unused; keep strings crisp <=6 words):
  * `counter`: real numeric `value` tied to the line (e.g. "1%", "37x", "20m"), `items=[]`, `points=[]`.
  * `barChart`: 3 complete 1-2 word category labels in `items` (never bare "Low"/"High" or dangling words like "for"/"to"/"of") + matching `points` (20..98) ordered meaningfully.
  * `lineChart`: 5 `points` trend values (15..98).
  * `flowchart`: 3 sequential stage strings in `items` (2-4 words each).
  * `checklist`: 3 crisp rules in `items`.
  * `comparison`: two concrete contrasting phrases drawn from the script in `leftLabel` and `rightLabel` (NEVER copy generic words like "Problem", "Solution", "Old", or "New").
- Keep headlines 3-7 words, kicker 1-2 words max, Latin text only, no markdown `**`. Return strict compact JSON.
''';

    if (!_router.shouldUseDirectLocalOrByok) {
      return _fallbackPlan(prompt: prompt, template: template, durationSec: durationSec);
    }

    List<StoryBeat2D> parseBeats(List<dynamic> rawList) => [
          for (final raw in rawList)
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

    List<({double atSec, String type})> parseBeatSfx(List<dynamic> rawList) => [
          for (final raw in rawList)
            if (raw is Map && (raw['sfx']?.toString().trim().isNotEmpty ?? false))
              (
                atSec: ((raw['startMs'] as num?)?.toDouble() ?? 0.0) / 1000.0,
                type: raw['sfx'].toString().trim().toLowerCase(),
              ),
        ];

    try {
      // Split long-form (>= 55s, e.g. 2-minute 120s videos) into Act 1 & Act 2 choreography passes
      // so compact 2B/4B on-device models produce 16-20 varied beats cleanly with zero truncation.
      final useTwoActs = durationSec >= 55;
      final act1Count = useTwoActs ? (totalBeats / 2).ceil() : totalBeats;
      final totalMs = durationSec * 1000;
      final splitMs = (totalMs * 0.5).round();

      String sliceTranscript(String? full, {required bool firstHalf}) {
        if (full == null || full.trim().isEmpty) return '';
        final lines = full.split('\n').where((l) => l.trim().isNotEmpty).toList();
        if (lines.length <= 2) return full;
        final mid = (lines.length / 2).ceil();
        return (firstHalf ? lines.take(mid) : lines.skip(mid)).join('\n');
      }

      final act1Transcript = useTwoActs ? sliceTranscript(transcriptContext, firstHalf: true) : (transcriptContext ?? '');
      final act1EndMs = useTwoActs ? splitMs : totalMs;

      final res = await _router.complete(
        systemPrompt: systemPrompt,
        userPrompt: '''
Creator request: "$prompt"
Aspect: $aspect | Total Duration: ${totalMs}ms | Uploaded speaker video: $hasSpeakerVideo.
${useTwoActs ? 'ACT 1 WINDOW: 0ms to ${act1EndMs}ms (start with `hook`, end with proof/comparison — do NOT add CTA yet).' : ''}
${act1Transcript.trim().isNotEmpty ? 'TIMED VOICEOVER SCRIPT:\n$act1Transcript\n' : ''}
Output `title`, `hook`, `narrationLines`, `metricValue`, `metricLabel`, `bullets`, `ctaText`, and $act1Count varied `storyBeats[]` items covering ${useTwoActs ? '0..${act1EndMs}ms' : '0..${totalMs}ms'} synced to the timestamps.
''',
        jsonSchema: _plan2dSchema,
        expectJson: true,
        temperature: 0.45,
        maxOutputTokens: useTwoActs ? 2400 : 2800,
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
      final rawBeats1 = (j['storyBeats'] as List?) ?? const [];
      final beats = <StoryBeat2D>[...parseBeats(rawBeats1)];
      final sfxCollected = <({double atSec, String type})>[...parseBeatSfx(rawBeats1)];

      if (useTwoActs) {
        final act2Count = math.max(4, totalBeats - beats.length);
        final act2Transcript = sliceTranscript(transcriptContext, firstHalf: false);
        try {
          final res2 = await _router.complete(
            systemPrompt: systemPrompt,
            userPrompt: '''
Continuing the same video ("${title.isNotEmpty ? title : prompt}") into ACT 2 (${splitMs}ms to ${totalMs}ms).
Aspect: $aspect | Already covered in Act 1: ${beats.map((b) => b.headline).join(' | ')}.
${act2Transcript.trim().isNotEmpty ? 'TIMED VOICEOVER SCRIPT (ACT 2):\n$act2Transcript\n' : ''}
Output `storyBeats[]` with $act2Count NEW varied visual beats covering ${splitMs}ms..${totalMs}ms, progressing deeper into examples/frameworks/data and ending cleanly with `visualType: "cta"` (with a 2-5 word action phrase in `value`, NEVER a bare number). Repeat `title`, `hook`, `narrationLines: []`, `metricValue`, `metricLabel`, `bullets`, `ctaText`.
''',
            jsonSchema: _plan2dSchema,
            expectJson: true,
            temperature: 0.48,
            maxOutputTokens: 2400,
          );
          final j2 = AiInferenceRouter.decodeJsonObject(res2.text);
          final rawBeats2 = (j2['storyBeats'] as List?) ?? const [];
          final act2Parsed = parseBeats(rawBeats2);
          beats.addAll(act2Parsed);
          sfxCollected.addAll(parseBeatSfx(rawBeats2));
        } catch (e) {
          debugPrint('[Ai2dDirectorService] Act 2 choreography notice: $e');
        }
      }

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
      final sfx = rootSfx.isNotEmpty ? rootSfx : sfxCollected;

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
    final targetCount = (durSec / 6.0).round().clamp(4, 22);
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
        items: const ['Base', 'Audit', 'Refine', 'Scale'],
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
        headline: 'Retention & Output Climb',
        subline: plan.metricLabel,
        points: const [18, 28, 34, 58, 76, 94],
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'comparison',
        kicker: 'CONTRAST',
        headline: 'Surface Fixes vs Deep Systems',
        leftLabel: 'Manual hacks stall fast',
        rightLabel: 'Repeatable loops compound',
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'waveform',
        kicker: 'CORE THESIS',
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
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'concept',
        kicker: 'MECHANISM',
        headline: 'Why First Principles Win Long-Term',
        subline: plan.narrationLines.length > 2 ? plan.narrationLines[2] : plan.metricLabel,
        iconConcept: 'bolt',
      ),
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'callout',
        kicker: 'KEY INSIGHT',
        headline: plan.narrationLines.length > 3 ? plan.narrationLines[3] : plan.hook,
        iconConcept: 'target',
      ),
    ];
    final bodyTarget = math.max(3, targetCount - 1);
    final picked = <StoryBeat2D>[];
    for (var i = 0; i < bodyTarget; i++) {
      picked.add(seed[i % seed.length]);
    }
    picked.add(
      StoryBeat2D(
        startMs: 0,
        endMs: 0,
        visualType: 'cta',
        kicker: 'NEXT STEP',
        headline: plan.title,
        value: plan.ctaText,
      ),
    );
    return _enforceBeatVariety(picked);
  }

  /// Joins spoken sentences cleanly without producing duplicate punctuation (`..`, `?.`, `!.`).
  @visibleForTesting
  static String joinNarrationLines(Iterable<String> lines) {
    final cleaned = <String>[];
    for (final raw in lines) {
      final s = _cleanText(raw);
      if (s.isEmpty) continue;
      if (RegExp(r'[.!?…]$').hasMatch(s)) {
        cleaned.add(s);
      } else {
        cleaned.add('$s.');
      }
    }
    return cleaned.join(' ');
  }

  static String _cleanText(String? raw) {
    if (raw == null) return '';
    return raw
        .replaceAll('**', '')
        .replaceAll('__', '')
        .replaceAll('`', '')
        .replaceAll(RegExp(r'\.{2,}'), '.')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _cleanRowLabel(String? raw) {
    final s = _cleanText(raw).replaceFirst(
      RegExp(r'^(?:stage|step|concept|item|rule|point|phase)\s*\d*\s*[:\-]\s*', caseSensitive: false),
      '',
    );
    return s.trim();
  }

  static const _genericComparisonTokens = {
    'problem',
    'solution',
    'old',
    'new',
    'bad',
    'good',
    'before',
    'after',
    'left',
    'right',
    'option a',
    'option b',
    'item 1',
    'item 2',
    'pros',
    'cons',
    'vs',
    'versus',
  };

  static const _bareBarLabels = {
    'low',
    'high',
    'medium',
    'med',
    'more',
    'less',
    'yes',
    'no',
    'none',
    'all',
    'one',
    'two',
  };

  static const _danglingEndWords = {
    'for',
    'to',
    'of',
    'with',
    'and',
    'or',
    'the',
    'a',
    'an',
    'in',
    'on',
    'at',
    'by',
    'from',
    'is',
    'are',
    'was',
    'were',
    'be',
    'but',
    'as',
    'than',
    'your',
    'our',
    'their',
    'this',
    'that',
    'into',
    'build',
    'make',
    'let\'s',
    'lets',
  };

  static bool _isUsableCtaLabel(String? raw) {
    final s = _cleanText(raw);
    if (s.length < 3 || s.length > 42) return false;
    final letterCount = RegExp(r'[A-Za-z]').allMatches(s).length;
    return letterCount >= 2;
  }

  static bool _isGenericComparisonLabel(String? raw) {
    final s = _cleanText(raw).toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), '').trim();
    if (s.length < 3) return true;
    return _genericComparisonTokens.contains(s);
  }

  static bool _hasCleanBarLabel(String raw) {
    final s = _cleanText(raw);
    if (s.length < 2) return false;
    if (!RegExp(r'[A-Za-z]').hasMatch(s)) return false;
    final lower = s.toLowerCase();
    if (_bareBarLabels.contains(lower)) return false;
    final words = lower.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return false;
    if (_danglingEndWords.contains(words.last)) return false;
    return true;
  }

  static bool _hasCleanRowItem(String raw) {
    final s = _cleanText(raw);
    if (s.length < 3) return false;
    if (!RegExp(r'[A-Za-z]').hasMatch(s)) return false;
    final words = s.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty || _danglingEndWords.contains(words.last)) return false;
    return true;
  }

  static bool _isValidCounterValue(String? raw) {
    final s = _cleanText(raw);
    if (s.isEmpty || s.length > 12) return false;
    return RegExp(r'^[$€£¥+\-]?\d+(?:[.,]\d+)?\s*[%xXkKmMbB+sSmMhHdD/]*$').hasMatch(s);
  }

  static bool _isValidLinePoints(List<double> pts) {
    if (pts.length < 2) return false;
    final finite = pts.where((p) => p.isFinite).toList();
    if (finite.length < 2) return false;
    final minP = finite.reduce(math.min);
    final maxP = finite.reduce(math.max);
    return (maxP - minP) >= 5.0;
  }

  static bool _isValidBarData(List<String> items, List<double> pts) {
    if (items.length < 2 || pts.length < 2) return false;
    final count = math.min(items.length, math.min(pts.length, 4));
    if (count < 2) return false;
    for (var i = 0; i < count; i++) {
      if (!_hasCleanBarLabel(items[i])) return false;
      if (!pts[i].isFinite || pts[i] <= 0) return false;
    }
    final slicePts = pts.take(count).toList();
    final minP = slicePts.reduce(math.min);
    final maxP = slicePts.reduce(math.max);
    return (maxP - minP) >= 1.0;
  }

  static bool _isBeatDataValidForType(String type, StoryBeat2D b) => switch (type) {
        'hook' => true,
        'cta' => true,
        'concept' => true,
        'callout' => true,
        'waveform' => true,
        'counter' => _isValidCounterValue(b.value),
        'barChart' => _isValidBarData(b.items, b.points),
        'lineChart' => _isValidLinePoints(b.points),
        'flowchart' || 'checklist' => b.items.where(_hasCleanRowItem).length >= 2,
        'comparison' => !_isGenericComparisonLabel(b.leftLabel) && !_isGenericComparisonLabel(b.rightLabel),
        _ => false,
      };

  /// Base-level semantic sanitizer, visual-diversity enforcer, and sentence-boundary
  /// timeline aligner applied before compiling any [StoryBeat2D] list into `Scene2D` nodes.
  @visibleForTesting
  static List<StoryBeat2D> sanitizeAndAlignBeats({
    required List<StoryBeat2D> beats,
    required int totalMs,
    List<({String text, int startMs, int endMs})> voiceSegs = const [],
    String title = '',
    String hook = '',
    String metricLabel = '',
    String ctaText = '',
  }) {
    if (beats.isEmpty) return const [];
    final safeTotalMs = math.max(1200, totalMs);
    final fallbackTitle = _cleanText(title).isNotEmpty ? _cleanText(title) : 'Key Takeaway';
    final fallbackHook = _cleanText(hook).isNotEmpty ? _cleanText(hook) : fallbackTitle;
    final safeCta = _isUsableCtaLabel(ctaText) ? _cleanText(ctaText) : 'FOLLOW FOR MORE';

    final sanitized = <StoryBeat2D>[];
    for (var i = 0; i < beats.length; i++) {
      final raw = beats[i];
      final cleanItems = [
        for (final it in raw.items)
          if (_cleanText(it).isNotEmpty) _cleanText(it),
      ];
      final cleanPts = [
        for (final p in raw.points)
          if (p.isFinite) p,
      ];
      var left = _cleanText(raw.leftLabel);
      var right = _cleanText(raw.rightLabel);
      if ((_isGenericComparisonLabel(left) || _isGenericComparisonLabel(right)) && cleanItems.length >= 2) {
        if (!_isGenericComparisonLabel(cleanItems[0]) && !_isGenericComparisonLabel(cleanItems[1])) {
          left = cleanItems[0];
          right = cleanItems[1];
        }
      }
      final headline = _cleanText(raw.headline).length >= 3
          ? _cleanText(raw.headline)
          : (i == 0 ? fallbackHook : fallbackTitle);
      final kicker = _cleanText(raw.kicker).isNotEmpty ? _cleanText(raw.kicker) : null;
      final sublineRaw = _cleanText(raw.subline);
      final subline = sublineRaw.isNotEmpty ? sublineRaw : null;
      final valRaw = _cleanText(raw.value);

      final normalized = StoryBeat2D(
        startMs: raw.startMs,
        endMs: raw.endMs,
        visualType: raw.visualType,
        kicker: kicker,
        headline: headline,
        subline: subline,
        value: valRaw.isNotEmpty ? valRaw : null,
        items: cleanItems,
        points: cleanPts,
        iconConcept: raw.iconConcept,
        leftLabel: left.isNotEmpty ? left : null,
        rightLabel: right.isNotEmpty ? right : null,
      );

      var targetType = normalized.visualType;
      if (i == 0) {
        targetType = 'hook';
      } else if (i == beats.length - 1 && beats.length >= 2) {
        targetType = 'cta';
      } else if (targetType == 'hook' || targetType == 'cta') {
        targetType = 'concept';
      }

      if (targetType != 'hook' && targetType != 'cta' && !_isBeatDataValidForType(targetType, normalized)) {
        // Demote cleanly without inventing fake numbers or placeholder labels.
        targetType = 'concept';
      }

      // Compute final validated fields per resolved type.
      String? resolvedValue = normalized.value;
      String? resolvedSubline = normalized.subline;
      if (targetType == 'cta') {
        if (_isUsableCtaLabel(normalized.value)) {
          resolvedValue = normalized.value;
        } else if (_isUsableCtaLabel(normalized.subline)) {
          resolvedValue = normalized.subline;
        } else {
          resolvedValue = safeCta;
        }
      } else if (targetType == 'counter' && (resolvedSubline == null || resolvedSubline.isEmpty)) {
        final ml = _cleanText(metricLabel);
        resolvedSubline = normalized.kicker ?? (ml.isNotEmpty ? ml : null);
      }

      sanitized.add(
        StoryBeat2D(
          startMs: normalized.startMs,
          endMs: normalized.endMs,
          visualType: targetType,
          kicker: targetType == 'hook' ? (normalized.kicker ?? 'START HERE') : normalized.kicker,
          headline: normalized.headline,
          subline: resolvedSubline,
          value: resolvedValue,
          items: targetType == 'barChart'
              ? normalized.items.take(4).toList()
              : (targetType == 'flowchart' || targetType == 'checklist'
                  ? normalized.items.map(_cleanRowLabel).where(_hasCleanRowItem).take(3).toList()
                  : normalized.items),
          points: targetType == 'barChart'
              ? normalized.points.take(math.min(normalized.items.length, 4)).toList()
              : normalized.points,
          iconConcept: normalized.iconConcept,
          leftLabel: normalized.leftLabel,
          rightLabel: normalized.rightLabel,
        ),
      );
    }

    // Rolling-window visual diversity pass (never repeats adjacent types, caps charts at <=2 per 6 beats,
    // and never fabricates numeric data when rotating away from an overused chart).
    const safeTextTypes = ['concept', 'callout', 'waveform'];
    const richOrder = ['counter', 'comparison', 'checklist', 'flowchart', 'barChart', 'lineChart', 'concept', 'callout', 'waveform'];
    for (var i = 1; i < sanitized.length - 1; i++) {
      final cur = sanitized[i];
      final prevType = sanitized[i - 1].visualType;
      final nextRawType = sanitized[i + 1].visualType;
      final windowStart = math.max(0, i - 5);
      final windowCounts = <String, int>{};
      for (var w = windowStart; w < i; w++) {
        final wt = sanitized[w].visualType;
        windowCounts[wt] = (windowCounts[wt] ?? 0) + 1;
      }
      final isChart = cur.visualType == 'barChart' || cur.visualType == 'lineChart';
      final needsSwap = cur.visualType == prevType ||
          cur.visualType == nextRawType && i == sanitized.length - 2 ||
          (isChart && (windowCounts[cur.visualType] ?? 0) >= 2) ||
          (windowCounts[cur.visualType] ?? 0) >= 2;
      if (!needsSwap) continue;

      String chosen = safeTextTypes.first;
      var bestScore = 999;
      for (final cand in richOrder) {
        if (cand == prevType) continue;
        if (i == sanitized.length - 2 && cand == nextRawType) continue;
        if (!_isBeatDataValidForType(cand, cur)) continue;
        final recent = windowCounts[cand] ?? 0;
        if (recent >= 2) continue;
        // Prefer least-recently/least-frequently used type in the rolling window
        final globalCount = sanitized.take(i).where((b) => b.visualType == cand).length;
        final score = recent * 10 + globalCount;
        if (score < bestScore) {
          bestScore = score;
          chosen = cand;
        }
      }
      if (chosen == prevType) {
        chosen = safeTextTypes.firstWhere((t) => t != prevType, orElse: () => 'callout');
      }
      sanitized[i] = StoryBeat2D(
        startMs: cur.startMs,
        endMs: cur.endMs,
        visualType: chosen,
        kicker: cur.kicker,
        headline: cur.headline,
        subline: cur.subline,
        value: chosen == 'counter' ? cur.value : null,
        items: chosen == 'barChart'
            ? cur.items.take(4).toList()
            : (chosen == 'flowchart' || chosen == 'checklist'
                ? cur.items.map(_cleanRowLabel).where(_hasCleanRowItem).take(3).toList()
                : cur.items),
        points: cur.points,
        iconConcept: cur.iconConcept,
        leftLabel: cur.leftLabel,
        rightLabel: cur.rightLabel,
      );
    }

    // Snap contiguous beat boundaries to voiceover sentence segments when available.
    final validSegs = voiceSegs
        .where((s) => s.endMs > s.startMs && s.startMs >= 0 && s.startMs < safeTotalMs)
        .toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));

    final starts = List<int>.filled(sanitized.length, 0);
    final ends = List<int>.filled(sanitized.length, safeTotalMs);

    if (validSegs.isNotEmpty && sanitized.length <= validSegs.length) {
      // Partition sentence segments contiguously across beats so zero cuts fall mid-sentence.
      var cursor = 0;
      for (var i = 0; i < sanitized.length; i++) {
        final endSegIdx = ((i + 1) * validSegs.length / sanitized.length).round().clamp(i + 1, validSegs.length) - 1;
        final clampedEndIdx = math.max(i, math.min(validSegs.length - 1, endSegIdx));
        final minEnd = math.min(safeTotalMs, cursor + 1200);
        final maxEnd = math.max(minEnd, safeTotalMs - (sanitized.length - 1 - i) * 1200);
        final beatEnd = i == sanitized.length - 1
            ? safeTotalMs
            : validSegs[clampedEndIdx].endMs.clamp(minEnd, maxEnd);
        starts[i] = cursor;
        ends[i] = beatEnd;
        cursor = beatEnd;
      }
    } else {
      final aligned = _alignBeatsToDuration(sanitized, safeTotalMs);
      for (var i = 0; i < aligned.length; i++) {
        starts[i] = aligned[i].startMs;
        ends[i] = aligned[i].endMs;
      }
      if (validSegs.isNotEmpty && sanitized.length > 1) {
        final boundaries = {
          for (final s in validSegs) ...[s.startMs, s.endMs],
        }.toList()
          ..sort();
        for (var i = 0; i < sanitized.length - 1; i++) {
          final rawEnd = ends[i];
          int? nearest;
          var bestDist = 1400;
          for (final b in boundaries) {
            final d = (b - rawEnd).abs();
            if (d <= bestDist && b >= starts[i] + 1200 && b <= ends[i + 1] - 1200) {
              bestDist = d;
              nearest = b;
            }
          }
          if (nearest != null) {
            ends[i] = nearest;
            starts[i + 1] = nearest;
          }
        }
        starts[0] = 0;
        ends[sanitized.length - 1] = safeTotalMs;
      }
    }

    return [
      for (var i = 0; i < sanitized.length; i++)
        StoryBeat2D(
          startMs: starts[i],
          endMs: i == sanitized.length - 1 ? safeTotalMs : math.max(starts[i] + 1200, ends[i]),
          visualType: sanitized[i].visualType,
          kicker: sanitized[i].kicker,
          headline: sanitized[i].headline,
          subline: sanitized[i].subline,
          value: sanitized[i].value,
          items: sanitized[i].items,
          points: sanitized[i].points,
          iconConcept: sanitized[i].iconConcept,
          leftLabel: sanitized[i].leftLabel,
          rightLabel: sanitized[i].rightLabel,
        ),
    ];
  }

  static List<StoryBeat2D> _enforceBeatVariety(List<StoryBeat2D> beats) {
    if (beats.length <= 2) return beats;
    const cycle = [
      'concept',
      'callout',
      'waveform',
    ];
    final out = <StoryBeat2D>[];
    for (var i = 0; i < beats.length; i++) {
      final b = beats[i];
      if (i == 0 || i == beats.length - 1 || b.visualType != out.last.visualType) {
        out.add(b);
      } else {
        final nextType = cycle.firstWhere(
          (t) => t != out.last.visualType,
          orElse: () => 'concept',
        );
        out.add(StoryBeat2D(
          startMs: b.startMs,
          endMs: b.endMs,
          visualType: nextType,
          kicker: b.kicker,
          headline: b.headline,
          subline: b.subline,
          value: null,
          items: b.items,
          points: b.points,
          iconConcept: b.iconConcept,
          leftLabel: b.leftLabel,
          rightLabel: b.rightLabel,
        ));
      }
    }
    return out;
  }

  static List<({String text, int startMs, int endMs})> _estimateSegmentsFromLines(
    List<String> lines,
    int totalMs,
  ) {
    final clean = [
      for (final l in lines)
        if (l.trim().isNotEmpty) l.trim(),
    ];
    if (clean.isEmpty) return const [];
    final wordCounts = [
      for (final l in clean)
        math.max(2, l.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length),
    ];
    final totalWords = wordCounts.fold<int>(0, (a, b) => a + b);
    var cursor = 0.0;
    final out = <({String text, int startMs, int endMs})>[];
    for (var i = 0; i < clean.length; i++) {
      final share = (wordCounts[i] / math.max(1, totalWords)) * totalMs;
      final startMs = cursor.round();
      cursor += share;
      final endMs = i == clean.length - 1 ? totalMs : cursor.round();
      out.add((
        text: clean[i],
        startMs: startMs,
        endMs: math.max(startMs + 400, endMs),
      ));
    }
    return out;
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
