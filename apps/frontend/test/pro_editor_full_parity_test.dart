import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pro_video_editor/pro_video_editor.dart';
import 'package:social_studio_mobile/core/ai/ai_inference_router.dart';
import 'package:social_studio_mobile/core/native_engine/color_grade.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/core/network/audio_transcription_service.dart';
import 'package:social_studio_mobile/features/director/ai_director_service.dart';
import 'package:social_studio_mobile/features/director/local_director_planner.dart';
import 'package:social_studio_mobile/features/studio/caption_formatting.dart';
import 'package:social_studio_mobile/features/studio/clip_audio_fades.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/edit_templates.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_clips_sync.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_director_bridge.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/text_templates.dart';

class _SimRouter extends Fake implements AiInferenceRouter {
  _SimRouter(this.jsonReply);
  final String jsonReply;

  @override
  Future<AiRoutedResult> complete({
    required String systemPrompt,
    required String userPrompt,
    String task = 'general',
    Map<String, Object?>? jsonSchema,
    bool expectJson = false,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
    bool noCache = false,
    Future<String> Function()? studioServerCall,
  }) async =>
      AiRoutedResult(text: jsonReply);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MobileEditIr sampleTimeline({int durationMs = 10000}) => MobileEditIr(
        projectId: 'p_test',
        canvas: EditIrCanvas(aspect: '9:16', width: 1080, height: 1920, fps: 30),
        durationMs: durationMs,
        clips: [
          EditIrClip(
            id: 'c1',
            assetId: 'primary',
            sourceStartMs: 0,
            sourceEndMs: durationMs,
            timelineStartMs: 0,
            timelineEndMs: durationMs,
          ),
        ],
        sources: [
          EditIrSource(assetId: 'primary', durationMs: durationMs, width: 1080, height: 1920),
        ],
      );

  group('Caption Formatting Controls (Punctuation, Title Case, Curse Words)', () {
    test('defaults keep punctuation, format Title Case, and keep curse words', () {
      const prefs = TranscriptionPreferences.defaults;
      expect(prefs.punctuation, isTrue);
      expect(prefs.titleCase, isTrue);
      expect(prefs.showCurseWords, isTrue);

      final t = Transcript(
        language: 'en',
        durationMs: 3000,
        text: 'hello, fuck that!',
        words: [
          TranscriptWord(text: 'hello,', startMs: 0, endMs: 900),
          TranscriptWord(text: 'fuck', startMs: 950, endMs: 1600),
          TranscriptWord(text: 'that!', startMs: 1650, endMs: 2400),
        ],
      );
      final out = CaptionFormatting.formatTranscript(t, prefs);
      expect(out.words[0].text, 'Hello,');
      expect(out.words[1].text, 'Fuck');
      expect(out.words[2].text, 'That!');
    });

    test('disabling toggles removes punctuation, uses raw case, and masks profanity', () {
      const prefs = TranscriptionPreferences(
        punctuation: false,
        titleCase: false,
        showCurseWords: false,
      );
      final t = Transcript(
        language: 'en',
        durationMs: 3000,
        text: 'Hello, fuck that!',
        words: [
          TranscriptWord(text: 'Hello,', startMs: 0, endMs: 900),
          TranscriptWord(text: 'fuck', startMs: 950, endMs: 1600),
          TranscriptWord(text: 'that!', startMs: 1650, endMs: 2400),
        ],
      );
      final out = CaptionFormatting.formatTranscript(t, prefs);
      expect(out.words[0].text, 'Hello');
      expect(out.words[1].text, 'f***');
      expect(out.words[2].text, 'that');
    });
  });

  group('ProClipsSync Clip Controls & Silence Cutting', () {
    test('supports split, duplicate, mirror, speed, volume, fades, opacity, extractAudio & delete', () {
      var ir = sampleTimeline(durationMs: 10000);
      ir = ProClipsSync.splitClipAtMs(ir, 4000);
      expect(ir.clips.length, 2);
      expect(ir.clips[0].timelineEndMs, 4000);
      expect(ir.clips[1].timelineStartMs, 4000);

      ir = ProClipsSync.duplicateClipAt(ir, 0);
      expect(ir.clips.length, 3);
      expect(ir.durationMs, 14000);

      ir = ProClipsSync.toggleClipMirror(ir, 1);
      expect(ir.clips[1].flipH, isTrue);

      ir = ProClipsSync.setClipOpacity(ir, 0.55, index: 1);
      expect(ir.clips[1].opacity, closeTo(0.55, 0.001));

      ir = ProClipsSync.setClipAudioFades(ir, 0, fadeInMs: 400, fadeOutMs: 600);
      expect(ir.clips[0].audioFadeInMs, 400);
      expect(ir.clips[0].audioFadeOutMs, 600);
      expect(clipPreviewGainWithDeclick(ir, 0, 200), closeTo(0.5, 0.05));

      ir = ProClipsSync.extractClipAudio(ir, 0, extractedAssetId: 'ext_1');
      expect(ir.clips[0].volumeDb, -60.0);
      expect(ir.audio.voiceovers.length, 1);

      ir = ProClipsSync.deleteClipAt(ir, 1);
      expect(ir.clips.length, 2);
    });

    test('plans and ripple-cuts long silences while shifting captions cleanly', () {
      var ir = sampleTimeline(durationMs: 8000).copyWith(
        captions: [
          EditIrCaption(
            id: 'c1',
            kind: 'caption',
            startMs: 4500,
            endMs: 6000,
            text: 'Second part',
          ),
        ],
      );
      final words = [
        TranscriptWord(text: 'First', startMs: 100, endMs: 900),
        TranscriptWord(text: 'Second', startMs: 3600, endMs: 4400),
      ];
      final plan = ProClipsSync.planSilenceCuts(ir, words: words);
      expect(plan.cutCount, 1);
      expect(plan.savedMs, greaterThan(2000));

      ir = ProClipsSync.cutSilences(ir, plan.timelineRanges);
      expect(ir.durationMs, lessThan(8000));
      expect(ir.captions.first.startMs, lessThan(4500));
    });
  });

  group('Pro Adjust Color Grading, Templates & Bridge Parity', () {
    test('builds 15-slider + 8-band HSL CustomVideoEffect and non-identity color grade matrix', () {
      final f = EditIrFilter(
        brightness: 1.08,
        contrast: 1.15,
        exposure: 0.25,
        highlights: -0.2,
        shadows: 0.3,
        whites: 0.15,
        blacks: -0.1,
        clarity: 0.35,
        saturation: 1.1,
        vibrance: 0.2,
        sharpen: 0.4,
        vignette: 0.3,
        fade: 0.12,
        noiseReduction: 0.25,
        hsl: {'orange': const HslBand(h: 0.1, s: 0.2, l: 0.15)},
      );
      final ir = ProClipsSync.setClipFilter(sampleTimeline(), f);
      final customFx = ProDirectorBridge.extractCustomAdjustEffects(ir);
      expect(customFx.length, 1);
      expect(customFx.first.id, 'trimqa.pro_adjust');
      expect(customFx.first.params['blacks'], closeTo(-0.1, 0.001));
      expect(customFx.first.params['clarity'], closeTo(0.35, 0.001));
      expect(customFx.first.params['hsl'], isA<Map>());

      final mat = gradeMatrix(f);
      expect(mat.length, 20);
      expect(mat[0], isNot(1.0));
    });

    test('applies ProEditRecipe and TextTemplate with title animations cleanly', () {
      final ir = proEditRecipes.first.apply(sampleTimeline(), hookText: 'Launch in 60s');
      expect(ir.clips.first.filter, isNotNull);
      expect(ir.captions.any((c) => c.kind == 'title'), isTrue);
      expect(TextTemplate.all.length, greaterThanOrEqualTo(6));
      final motion = ProDirectorBridge.titleMotionAt(ir.captions.first, 150);
      expect(motion.opacity, inInclusiveRange(0.0, 1.0));
    });

    test('compiles multi-clip VideoSegments and video Overlay composition', () {
      var ir = sampleTimeline(durationMs: 6000);
      ir = ProClipsSync.splitClipAtMs(ir, 3000);
      ir = ProClipsSync.toggleClipMirror(ir, 1);
      ir = ProClipsSync.addOverlay(
        ir,
        source: {'kind': 'file', 'path': '/tmp/broll.mp4'},
        mediaType: 'video',
        startMs: 500,
        durationMs: 2500,
        layout: 'pip',
      );
      final segments = ProDirectorBridge.buildVideoSegments(
        ir: ir,
        primaryVideo: EditorVideo.asset('assets/dummy.mp4'),
        sourcePaths: const {},
      );
      expect(segments.length, 2);
      expect(ProDirectorBridge.buildExportTransform(ir)?.flipX, isTrue);
      expect(ir.overlays.length, 1);
      expect(ir.overlays.first.isLayer, isTrue);
    });

    test('timelineMsForSource & nextSourceJumpMs skip excised cut-silence gaps smoothly', () {
      var ir = sampleTimeline(durationMs: 9000);
      ir = ProClipsSync.cutSilences(ir, const [(startMs: 2500, endMs: 5500)]);
      expect(ir.clips.length, 2);
      expect(ir.durationMs, 6000);
      expect(ProClipsSync.timelineMsForSource(ir, 1200), 1200);
      expect(ProClipsSync.timelineMsForSource(ir, 6500), 3500);
      expect(ProClipsSync.nextSourceJumpMs(ir, 1000), isNull);
      expect(ProClipsSync.nextSourceJumpMs(ir, 2800), 5500);
      expect(ProClipsSync.nextSourceJumpMs(ir, 9100), -1);
    });

    test('clip fades route cleanly into muted VideoSegments + synced VideoAudioTracks', () async {
      final tmp = File('${Directory.systemTemp.path}/fade_sim_${DateTime.now().microsecondsSinceEpoch}.mp4')
        ..writeAsBytesSync([0, 1, 2, 3]);
      addTearDown(() => tmp.existsSync() ? tmp.deleteSync() : null);

      var ir = sampleTimeline(durationMs: 6000);
      ir = ProClipsSync.setClipAudioFades(ir, 0, fadeInMs: 500, fadeOutMs: 700);
      final tracks = await ProDirectorBridge.buildAudioTracks(
        ir,
        mainVideoPath: tmp.path,
        sourcePaths: {'primary': tmp.path},
        videoDuration: const Duration(seconds: 6),
      );
      expect(tracks.length, 1);
      expect(tracks.first.fadeInDuration, const Duration(milliseconds: 500));
      expect(tracks.first.fadeOutDuration, const Duration(milliseconds: 700));
      expect(tracks.first.audioStartTime, Duration.zero);
      expect(tracks.first.audioEndTime, const Duration(milliseconds: 6000));

      final segs = ProDirectorBridge.buildVideoSegments(
        ir: ir,
        primaryVideo: EditorVideo.file(tmp.path),
        sourcePaths: {'primary': tmp.path},
      );
      expect(segs.first.volume, 0.0);
    });

    test('End-to-End AI Director simulation executes template, 15-slider Adjust, mirror, opacity, fades, captions & FX', () async {
      final router = _SimRouter('''
{
  "reply": "Applied Clean Founder look, lifted shadows/blacks, clarity, fade audio, opacity, captions & glow.",
  "summary": "Full AI Director edit",
  "operations": [
    {"type": "applyEditTemplate", "templateId": "clean_founder", "hookText": "Ship Fast"},
    {"type": "applyFilter", "preset": "CINEMATIC", "brightness": 1.05, "contrast": 1.12, "blacks": -0.14, "clarity": 0.32, "vibrance": 0.18, "vignette": 0.25, "noiseReduction": 0.15},
    {"type": "setClipOpacity", "clipId": "c1", "opacity": 0.88},
    {"type": "rotateClip", "clipId": "c1", "flipH": true},
    {"type": "fadeClipAudio", "clipId": "c1", "fadeInSec": 0.5, "fadeOutSec": 0.6},
    {"type": "autoCaptions", "preset": "SPOTLIGHT_WORD"},
    {"type": "proEffect", "effect": "glow", "intensity": 0.45},
    {"type": "proTransition", "transitionType": "whipPan", "durationSec": 0.4}
  ]
}
''');
      final planner = LocalDirectorPlanner(router);
      final media = MediaAnalysis(
        durationMs: 10000,
        width: 1080,
        height: 1920,
        words: [
          TranscriptWord(text: 'Build', startMs: 200, endMs: 600),
          TranscriptWord(text: 'fast', startMs: 650, endMs: 1000),
          TranscriptWord(text: 'ship', startMs: 1050, endMs: 1450),
          TranscriptWord(text: 'weekly', startMs: 1500, endMs: 2000),
        ],
      );

      final res = await planner.plan(
        prompt: 'Apply Clean Founder template, boost clarity and blacks, mirror clip, fade audio, add glowing whipPan and spotlight captions',
        history: const [],
        media: media,
        currentIr: sampleTimeline(durationMs: 10000),
      );

      expect(res.rejectedOperations, isEmpty);
      final ir = res.editIr;
      expect(ir.clips.first.opacity, closeTo(0.88, 0.01));
      expect(ir.clips.first.flipH, isTrue);
      expect(ir.clips.first.audioFadeInMs, 500);
      expect(ir.clips.first.audioFadeOutMs, 600);
      expect(ir.clips.first.filter?.blacks, closeTo(-0.14, 0.01));
      expect(ir.clips.first.filter?.clarity, closeTo(0.32, 0.01));
      expect(ir.captions.any((c) => c.kind == 'caption'), isTrue);
      expect(ir.captions.any((c) => c.kind == 'title'), isTrue);

      final customFx = ProDirectorBridge.extractCustomAdjustEffects(ir);
      expect(customFx.length, 1);
      expect(customFx.first.params['opacity'], closeTo(0.88, 0.01));
      expect(ProDirectorBridge.buildExportTransform(ir)?.flipX, isTrue);
      expect(ProDirectorBridge.extractPrimaryTransition(ir)?.type, ClipTransitionType.whipPan);
    });
  });
}
