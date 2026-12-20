import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/ai/ai_inference_router.dart';
import 'package:social_studio_mobile/core/ai/ai_settings_repository.dart';
import 'package:social_studio_mobile/core/ai/cloud_byok_client.dart';
import 'package:social_studio_mobile/core/ai/device_capability_service.dart';
import 'package:social_studio_mobile/core/ai/local_litert_engine.dart';
import 'package:social_studio_mobile/core/ai/local_model_catalog.dart';
import 'package:social_studio_mobile/core/ai/local_model_manager.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/core/native_engine/pro_templates_catalog.dart';
import 'package:social_studio_mobile/core/network/audio_transcription_service.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/features/director/ai_2d_director_service.dart';
import 'package:social_studio_mobile/features/director/ai_director_service.dart';
import 'package:social_studio_mobile/features/director/local_director_planner.dart';
import 'package:social_studio_mobile/features/studio/scene_2d_painter.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

class _MemStore implements KeyValueStore {
  final Map<String, String> data = {};
  @override
  Future<void> delete(String key) async => data.remove(key);
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
}

class _FakeBackend implements LocalLlmBackend {
  InstalledLocalModel? model;
  String reply = '{"title":"Compound Effect","hook":"Why 1% daily compounds 37x","narrationLines":["Small daily gains look flat at first.","After week four exponential returns kick in."],"scenes2d":[],"summary":"Planned 2D showcase"}';

  @override
  Future<void> ensureInitialized() async {}
  @override
  Future<void> activate(String installationId) async {}
  @override
  Future<String> generateText({
    required LocalModelSpec spec,
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
  }) async =>
      reply;

  @override
  Future<void> install(LocalModelSpec spec, {required void Function(int percent) onProgress, dynamic cancelToken}) async {
    model = InstalledLocalModel(spec: spec, installationId: spec.id, isActive: true, sizeBytes: spec.sizeBytes);
  }

  @override
  Future<List<InstalledLocalModel>> listInstalled() async => model != null ? [model!] : [];
  @override
  Future<void> uninstall(String installationId) async => model = null;
  @override
  Future<void> unloadModel() async {}
}

AiInferenceRouter _testRouter({String? reply}) {
  final store = _MemStore();
  final backend = _FakeBackend();
  if (reply != null) backend.reply = reply;
  final mgr = LocalModelManager(
    capabilityService: DeviceCapabilityService(
      fetcher: () async => const DeviceCapabilities(
        platform: 'android',
        totalRamBytes: 16 * 1024 * 1024 * 1024,
        availRamBytes: 8 * 1024 * 1024 * 1024,
        freeDiskBytes: 25 * 1024 * 1024 * 1024,
        totalDiskBytes: 128 * 1024 * 1024 * 1024,
        lowMemory: false,
        abis: ['arm64-v8a'],
        deviceModel: '16GB Flagship',
      ),
    ),
    backend: backend,
    store: store,
  );
  // Seed installed tier so router invokes local backend
  backend.install(LocalModelCatalog.proDirector, onProgress: (_) {});
  mgr.downloadAndActivate(LocalModelTier.proDirector);
  return AiInferenceRouter(
    settings: AiSettingsRepository(store),
    byokClient: CloudByokClient(),
    localModels: mgr,
  );
}

class _FakeTranscriber extends Fake implements AudioTranscriptionService {
  _FakeTranscriber({this.transcript, this.fail = false});
  final Transcript? transcript;
  final bool fail;
  int calls = 0;

  @override
  Future<Transcript> transcribe(String audioPath, {String language = 'auto', dynamic cancelToken}) async {
    calls++;
    if (fail) throw Exception('network offline');
    return transcript!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ProTemplatesCatalog contains 20 valid minimalist templates and builds full Scene2D timelines', () {
    expect(ProTemplatesCatalog.templates.length, 20);
    for (final t in ProTemplatesCatalog.templates) {
      final scenes = ProTemplatesCatalog.buildShowcaseScenes(
        templateId: t.id,
        title: '${t.name} Demo',
        hook: 'Clear visual storytelling wins attention.',
        hasSpeakerVideo: false,
        totalDurationMs: 16000,
      );
      expect(scenes.length, 4);
      final ir = MobileEditIr(
        projectId: 'p1',
        canvas: EditIrCanvas(aspect: '9:16', width: 1080, height: 1920, fps: 30, background: t.bg),
        durationMs: 16000,
        clips: [EditIrClip(id: 'c1', assetId: 'primary', sourceStartMs: 0, sourceEndMs: 16000, timelineStartMs: 0, timelineEndMs: 16000)],
        scenes2d: scenes,
      );
      final roundTrip = MobileEditIr.fromJson(ir.toJson());
      expect(roundTrip.scenes2d.length, 4);
    }
  });

  test('Scene2DPainter renders all 20 templates and custom vector primitives cleanly across frames', () {
    for (final t in ProTemplatesCatalog.templates) {
      final scenes = ProTemplatesCatalog.buildShowcaseScenes(
        templateId: t.id,
        title: t.name,
        hook: 'Testing deterministic Canvas frame draw',
        hasSpeakerVideo: false,
        totalDurationMs: 16000,
      );
      final painter = Scene2DPainter(scenes: scenes, tMs: 4500, canvasWidth: 1080);
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec);
      painter.paint(canvas, const Size(540, 960));
      rec.endRecording();
    }
  });

  test('LocalDirectorPlanner supports free-hand addScene2D, applyProTemplate and addSfx operations', () async {
    final router = _testRouter(
      reply: '''
{"reply":"Applied custom 2D chart and SFX","summary":"Added 2D scene and SFX","operations":[
  {"type":"applyProTemplate","templateId":"swiss_mono_print","title":"Sprint 01","hook":"Zero clutter"},
  {"type":"addScene2D","scene":{"id":"freehand_chart","startMs":2000,"endMs":6000,"backdrop":{"mode":"solid","primaryColor":"#09090B"},"nodes":[{"id":"c","type":"barChart","x":0.5,"y":0.5,"width":0.8,"height":0.3,"items":[{"label":"A","value":40},{"label":"B","value":90,"highlight":true}]}]}},
  {"type":"addSfx","sfxType":"whoosh","startSec":2.0}
]}
''',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final planner = LocalDirectorPlanner(router);
    final baseIr = MobileEditIr(
      projectId: 'p1',
      canvas: EditIrCanvas(aspect: '9:16', width: 1080, height: 1920, fps: 30, background: '#09090B'),
      durationMs: 10000,
      clips: [EditIrClip(id: 'c1', assetId: 'primary', sourceStartMs: 0, sourceEndMs: 10000, timelineStartMs: 0, timelineEndMs: 10000)],
    );
    final res = await planner.plan(
      prompt: 'Add a 2D bar chart animation with Swiss Mono Print style and whoosh sound',
      history: const [],
      media: MediaAnalysis(durationMs: 10000, width: 1080, height: 1920),
      currentIr: baseIr,
    );
    expect(res.rejectedOperations, isEmpty);
    expect(res.editIr.scenes2d.any((s) => s.id == 'freehand_chart'), isTrue);
    expect(res.editIr.audio.sfx.length, 1);
  });

  test('Ai2dDirectorService createFromPromptOnly produces synced zero-footage StudioDraft', () async {
    final router = _testRouter();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final svc = Ai2dDirectorService(router);
    final draft = await svc.createFromPromptOnly(
      prompt: 'Why 1% daily improvements compound 37x per year',
      templateId: 'warm_cream_editorial',
      aspect: '9:16',
      targetDurationSec: 16,
      projectId: 'proj_1',
    );
    expect(draft.ir.scenes2d.length, 4);
    expect(draft.ir.captions.isNotEmpty, isTrue);
    expect(draft.ir.audio.sfx.length, 4);
    expect(draft.ir.canvas.background, '#FBF7F2');
  });

  test('Ai2dDirectorService createFull2dFromVideoVoice trims silences and expands local LLM storyBeats cleanly', () async {
    final router = _testRouter(
      reply: '''
{"title":"Meta Ad Pass","hook":"Why Meta rejects profitable ads","metricValue":"3.1x","metricLabel":"Approval Rate","ctaText":"PART 2 · LANDING PAGE","storyBeats":[
  {"visualType":"hook","kicker":"META ADS","headline":"Why Ads Get Rejected","iconConcept":"shield"},
  {"visualType":"counter","kicker":"DATA","headline":"Review Pass Improvement","value":"3.1x","subline":"APPROVAL RATE"},
  {"visualType":"barChart","kicker":"AUDIT","headline":"Policy Risk Reduction","items":["Raw","Edit","Safe","Scale"],"points":[88,54,22,8]},
  {"visualType":"lineChart","kicker":"SCALE","headline":"Account Longevity Climb","points":[15,32,48,74,95]},
  {"visualType":"flowchart","kicker":"SYSTEM","headline":"3-Step Creative Flow","items":["Spot Flags","Build Safe Visual","Sync Page"]},
  {"visualType":"cta","kicker":"PART 2","headline":"Landing Page Next","value":"FOLLOW NOW"}
]}
''',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final svc = Ai2dDirectorService(router);
    final draft = await svc.createFull2dFromVideoVoice(
      sourcePath: '/tmp/sample_voice.mov',
      templateId: 'architect_blueprint',
      aspect: '16:9',
      durationMsOverride: 24000,
      silencesOverride: const [
        [0, 580],
        [10000, 11100],
      ],
      transcriptSegments: const [
        (text: 'Kya Meta aapka ad reject kar raha hai', startMs: 600, endMs: 4200),
        (text: 'Creative smartly design karo pehle', startMs: 11200, endMs: 18500),
      ],
    );
    expect(draft.ir.canvas.width, 1920);
    expect(draft.ir.canvas.height, 1080);
    expect(draft.ir.audio.originalVolumeDb, -60);
    expect(draft.ir.audio.voiceovers.length, greaterThanOrEqualTo(2));
    expect(draft.ir.scenes2d.length, 6);
    expect(draft.ir.scenes2d.every((s) => s.videoSlot == null), isTrue);
    expect(draft.ir.captions.length, 2);
  });

  test('Ai2dDirectorService createFull2dFromVideoVoice auto-transcribes when segments omitted and falls back when offline', () async {
    final router = _testRouter(
      reply: '{"title":"Meta Fix","hook":"Stop burning ad spend","narrationLines":["Audit your ad hook","Simplify the landing visual"],"storyBeats":[]}',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final onlineTranscriber = _FakeTranscriber(
      transcript: Transcript(
        language: 'en',
        durationMs: 12000,
        text: 'Stop wasting budget on rejected creatives today',
        words: [
          TranscriptWord(text: 'Stop', startMs: 700, endMs: 1100),
          TranscriptWord(text: 'wasting', startMs: 1150, endMs: 1650),
          TranscriptWord(text: 'budget', startMs: 1700, endMs: 2200),
          TranscriptWord(text: 'on', startMs: 2250, endMs: 2500),
          TranscriptWord(text: 'rejected', startMs: 2550, endMs: 3100),
          TranscriptWord(text: 'creatives', startMs: 6500, endMs: 7200),
          TranscriptWord(text: 'today', startMs: 7250, endMs: 7900),
        ],
      ),
    );
    final svcOnline = Ai2dDirectorService(router, transcriber: onlineTranscriber);
    final draftOnline = await svcOnline.createFull2dFromVideoVoice(
      sourcePath: '/tmp/sample_voice.mov',
      templateId: 'obsidian_minimal',
      durationMsOverride: 12000,
      silencesOverride: const [[0, 600]],
    );
    expect(onlineTranscriber.calls, 1);
    expect(draftOnline.ir.captions.length, 2);
    expect(draftOnline.ir.captions.first.text, 'Stop wasting budget on rejected');

    final offlineTranscriber = _FakeTranscriber(fail: true);
    final svcOffline = Ai2dDirectorService(router, transcriber: offlineTranscriber);
    final draftOffline = await svcOffline.createFull2dFromVideoVoice(
      sourcePath: '/tmp/sample_voice.mov',
      templateId: 'obsidian_minimal',
      durationMsOverride: 12000,
      silencesOverride: const [[0, 600]],
    );
    expect(offlineTranscriber.calls, 1);
    expect(draftOffline.ir.captions, isNotEmpty);
  });

  test('AiInferenceRouter.decodeJsonObject recovers truncated JSON storyBeats from SLM token limits', () {
    const truncated = '{"title":"Ad Fix","hook":"Meta Ads?","storyBeats":[{"startMs":0,"endMs":4000,"visualType":"hook","headline":"Why Ads Fail"},{"startMs":4000,"endMs":9000,"visualType":"counter","head';
    final decoded = AiInferenceRouter.decodeJsonObject(truncated);
    expect(decoded['title'], 'Ad Fix');
    final beats = decoded['storyBeats'] as List;
    expect(beats.length, greaterThanOrEqualTo(1));
    expect((beats.first as Map)['headline'], 'Why Ads Fail');
  });

  appTest('Studio tab shows AI 2D Video action and searchable 20-template sheet filters cleanly', (tester) async {
    await pumpApp(tester, seededBackend(), location: '/studio');
    await settle(tester);

    expect(find.text('AI 2D Video'), findsOneWidget);
    await tester.tap(find.text('AI 2D Video'));
    await settle(tester);

    expect(find.text('Pro Templates (20)'), findsOneWidget);
    expect(find.text('From Prompt'), findsOneWidget);
    expect(find.text('Voice → 2D'), findsOneWidget);
    expect(find.text('Edit Video'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('ai2d.templateSearch')), 'Blueprint');
    await tester.pump();
    expect(find.text('Architect Blueprint'), findsOneWidget);
    expect(find.byKey(const Key('ai2d.tpl.obsidian_minimal')), findsNothing);
  });
}
