import 'dart:convert';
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
import 'package:social_studio_mobile/core/ai/local_script_generator.dart';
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
    expect(find.byKey(const Key('ai2d.draftScriptBtn')), findsOneWidget);
  });

  test('LocalScriptGenerator + Ai2dDirectorService support 120s (2-minute) multi-act scripts and 16+ Scene2D beats', () async {
    final store = _MemStore();
    var callIdx = 0;
    final responses = [
      // 1. LocalScriptGenerator Act 1
      '{"headline":"Deep Work Economics","hookCandidates":["Why context switching cuts your real output in half"],"onScreenHook":"Stop Switching Tabs","scenes":[{"purpose":"hook","spokenLine":"Most creators think they lack hours when they really lose forty percent of focus to context switching.","onScreenText":"40% Focus Lost","shot":"motion_graphic","action":"Reveal metric"},{"purpose":"setup","spokenLine":"Every slack ping or phone buzz resets working memory for nearly twenty three minutes of shallow recovery.","onScreenText":"23m Recovery Penalty","shot":"motion_graphic","action":"Bar chart"},{"purpose":"value","spokenLine":"When you batch recording, writing, and editing into protected blocks your weekly output multiplies rapidly.","onScreenText":"Batch Three Blocks","shot":"motion_graphic","action":"Flowchart"}],"cta":"Save this focus checklist","caption":"Build deep work blocks","hashtags":["#productivity"]}',
      // 2. LocalScriptGenerator Act 2 continuation (>75s word gap)
      '{"scenes":[{"purpose":"proof","spokenLine":"Across four weeks of tracked sprints, batching lifted published videos from two per week to six cleanly.","onScreenText":"2x to 6x Output","shot":"motion_graphic","action":"Line climb"},{"purpose":"value","spokenLine":"Start day one with ninety distraction free minutes before touching inbox, notifications, or analytics dashboards.","onScreenText":"First 90 Minutes","shot":"motion_graphic","action":"Checklist"},{"purpose":"cta","spokenLine":"Pick one focus block tomorrow morning and measure what ships by Friday.","onScreenText":"Ship By Friday","shot":"motion_graphic","action":"CTA card"}]}',
      // 3. Ai2dDirectorService Act 1 (0..60s)
      '{"title":"Deep Work Economics","hook":"Why context switching halves output","narrationLines":[],"metricValue":"40%","metricLabel":"Focus Recovery","bullets":["Batch writing","Lock 90m blocks","Track weekly ships"],"ctaText":"LOCK YOUR BLOCK","storyBeats":[{"visualType":"hook","headline":"40% Focus Tax"},{"visualType":"hook","headline":"The 23 Minute Reset"},{"visualType":"barChart","headline":"Shallow vs Deep","items":["Multitask","Batch","Flow"],"points":[25,74,95]},{"visualType":"flowchart","headline":"Three Step System","items":["Mute Feeds","Batch Script","Ship Edit"]},{"visualType":"counter","headline":"Recovery Saved","value":"2.8x"},{"visualType":"lineChart","headline":"Weekly Velocity","points":[18,34,56,82,96]},{"visualType":"checklist","headline":"Morning Protocol","items":["Phone Away","One Tab","Timer On"]},{"visualType":"comparison","headline":"Old vs Protected","leftLabel":"Reactive pings","rightLabel":"Deep Sprint"}]}',
      // 4. Ai2dDirectorService Act 2 (60..120s)
      '{"title":"Deep Work Economics","hook":"Why context switching halves output","narrationLines":[],"metricValue":"3.0x","metricLabel":"Weekly Output","bullets":["Batch writing","Lock 90m blocks","Track weekly ships"],"ctaText":"LOCK YOUR BLOCK","storyBeats":[{"visualType":"concept","headline":"Cognitive Residue Loop","iconConcept":"bolt"},{"visualType":"counter","headline":"Weekly Output Lift","value":"3.0x"},{"visualType":"waveform","headline":"Quiet Environment Edge"},{"visualType":"barChart","headline":"Completion by Mode","items":["Adhoc","Fixed"],"points":[32,91]},{"visualType":"checklist","headline":"Daily Rules","items":["Batch Hooks","Edit Once","Publish"]},{"visualType":"lineChart","headline":"4 Week Compound","points":[20,38,59,80,98]},{"visualType":"callout","headline":"Protect Morning Hours"},{"visualType":"cta","headline":"Lock Your First Block","value":"START TOMORROW"}]}',
    ];
    final backend = _MultiReplyBackend(() {
      final r = responses[callIdx < responses.length ? callIdx : responses.length - 1];
      callIdx++;
      return r;
    });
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
    await backend.install(LocalModelCatalog.proDirector, onProgress: (_) {});
    await mgr.downloadAndActivate(LocalModelTier.proDirector);
    final router = AiInferenceRouter(
      settings: AiSettingsRepository(store),
      byokClient: CloudByokClient(),
      localModels: mgr,
    );

    final scriptGen = LocalScriptGenerator(router);
    final scriptOut = await scriptGen.generateTopicScript(
      topic: 'Why deep focus compounds creator output',
      durationSec: 120,
    );
    final brief = jsonDecode(scriptOut.job.piece!.videoScriptOrHooks) as Map<String, dynamic>;
    final prodScenes = (brief['productionScript'] as Map)['scenes'] as List;
    expect(prodScenes.length, greaterThanOrEqualTo(5));

    final director = Ai2dDirectorService(router);
    final draft = await director.createFromPromptOnly(
      prompt: 'Why deep focus compounds creator output',
      templateId: 'obsidian_minimal',
      targetDurationSec: 120,
      scriptLines: [
        for (final s in prodScenes) (s as Map)['spokenLine'].toString(),
      ],
    );
    expect(draft.ir.durationMs, 120000);
    expect(draft.ir.scenes2d.length, greaterThanOrEqualTo(14));
    // Adjacent beats must never share visualType due to _enforceBeatVariety
    for (var i = 1; i < draft.ir.scenes2d.length - 1; i++) {
      expect(draft.ir.scenes2d[i].role != draft.ir.scenes2d[i - 1].role, isTrue);
    }
    expect(draft.ir.captions.length, greaterThanOrEqualTo(5));
  });

  test('Ai2dDirectorService base-level sanitizer blocks bad CTA, placeholders, dangling charts & snaps to speech segments', () {
    expect(
      Ai2dDirectorService.joinNarrationLines(['First sentence.', 'Second sentence!', 'Third sentence']),
      'First sentence. Second sentence! Third sentence.',
    );

    final voiceSegs = [
      (text: 'Stop relying on motivation alone.', startMs: 0, endMs: 4200),
      (text: 'Small systems compound every week.', startMs: 4380, endMs: 8900),
      (text: 'Track habits inside one checklist.', startMs: 9080, endMs: 14100),
      (text: 'Avoid vague advice and measure output.', startMs: 14280, endMs: 19300),
      (text: 'Start your one percent routine today.', startMs: 19480, endMs: 24326),
    ];

    final cleaned = Ai2dDirectorService.sanitizeAndAlignBeats(
      totalMs: 24326,
      voiceSegs: voiceSegs,
      title: '1% Daily Systems',
      hook: 'Why Daily Systems Beat Motivation',
      ctaText: 'START YOUR SYSTEM',
      beats: const [
        // Beat 0 forced to hook even if LLM emitted flowchart
        StoryBeat2D(startMs: 0, endMs: 4000, visualType: 'flowchart', headline: 'System vs Wait', items: ['Plan', 'Act', 'Repeat']),
        // Generic comparison placeholder -> demoted to concept
        StoryBeat2D(startMs: 4000, endMs: 8000, visualType: 'comparison', headline: 'Two Approaches', leftLabel: 'Problem', rightLabel: 'Solution'),
        // Dangling preposition + bare "Low" barChart -> demoted to concept/diversity
        StoryBeat2D(startMs: 8000, endMs: 12000, visualType: 'barChart', headline: 'Aim for three', items: ['High Pressure', 'Low', 'Framework for'], points: [10, 50, 90]),
        // Invalid counter value (non-numeric) -> demoted
        StoryBeat2D(startMs: 12000, endMs: 16000, visualType: 'counter', headline: 'Design the Mundane', value: 'REPEATABLE'),
        // Bare numeric CTA "8" -> replaced with safe ctaText
        StoryBeat2D(startMs: 16000, endMs: 24000, visualType: 'cta', headline: 'Build Today', value: '8'),
      ],
    );

    expect(cleaned.length, 5);
    expect(cleaned.first.visualType, 'hook');
    expect(cleaned.last.visualType, 'cta');
    expect(cleaned.last.value, 'START YOUR SYSTEM');
    expect(cleaned[1].visualType, isNot('comparison'));
    expect(cleaned[2].visualType, isNot('barChart'));
    expect(cleaned[3].visualType, isNot('counter'));

    // Exact 1-to-1 contiguous sentence boundary alignment with preserved trailing ms
    expect(cleaned[0].startMs, 0);
    expect(cleaned[0].endMs, 4200);
    expect(cleaned[1].startMs, 4200);
    expect(cleaned[1].endMs, 8900);
    expect(cleaned[4].endMs, 24326);

    // Adjacent beats remain diverse
    for (var i = 1; i < cleaned.length; i++) {
      expect(cleaned[i].visualType, isNot(cleaned[i - 1].visualType));
    }

    // ProTemplatesCatalog defense-in-depth rejects bare "8" CTA & generic "Problem"/"Solution"
    final scenes = ProTemplatesCatalog.buildBeatDrivenFull2dScenes(
      templateId: 'warm_cream_editorial',
      aspect: '9:16',
      beats: const [
        StoryBeat2D(startMs: 0, endMs: 4000, visualType: 'comparison', headline: 'Contrast', leftLabel: 'Problem', rightLabel: 'Solution'),
        StoryBeat2D(startMs: 4000, endMs: 8000, visualType: 'cta', headline: 'Act Now', value: '8'),
      ],
    );
    final leftTxtNode = scenes[0].nodes.firstWhere((n) => n.id.endsWith('_left_txt'));
    final rightTxtNode = scenes[0].nodes.firstWhere((n) => n.id.endsWith('_right_txt'));
    expect(leftTxtNode.text, isNot('Problem'));
    expect(rightTxtNode.text, isNot('Solution'));
    final twNode = scenes[1].nodes.firstWhere((n) => n.id.endsWith('_typewriter'));
    expect(twNode.text, 'FOLLOW FOR MORE');

    // LocalHookScorer prefers solid AI candidate (>= 55) over fallback
    expect(
      LocalHookScorer.pickBest(['Why small systems outperform willpower every week'], 'Fallback hook copy'),
      'Why small systems outperform willpower every week',
    );

    // Schema-echo prefix stripping on flowchart/checklist rows
    final flowScenes = ProTemplatesCatalog.buildBeatDrivenFull2dScenes(
      templateId: 'warm_cream_editorial',
      aspect: '9:16',
      beats: const [
        StoryBeat2D(
          startMs: 0,
          endMs: 4000,
          visualType: 'flowchart',
          headline: 'Loop',
          items: ['stage1: Define Action', 'stage2: Set Reminder', 'concept: Build Habit'],
        ),
      ],
    );
    final panel = flowScenes[0].nodes.firstWhere((n) => n.id.endsWith('_panel'));
    expect(panel.rows.map((r) => r.label).toList(), ['Define Action', 'Set Reminder', 'Build Habit']);
  });
}

class _MultiReplyBackend extends _FakeBackend {
  _MultiReplyBackend(this.nextReply);
  final String Function() nextReply;
  @override
  Future<String> generateText({
    required LocalModelSpec spec,
    required String systemPrompt,
    required String userPrompt,
    Map<String, Object?>? jsonSchema,
    double temperature = 0.7,
    int maxOutputTokens = 1400,
  }) async =>
      nextReply();
}
