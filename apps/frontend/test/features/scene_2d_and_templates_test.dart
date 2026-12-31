import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/ai/ai_inference_router.dart';
import 'package:social_studio_mobile/core/ai/local_script_generator.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/core/native_engine/pro_templates_catalog.dart';
import 'package:social_studio_mobile/features/director/ai_director_service.dart';
import 'package:social_studio_mobile/features/director/local_director_planner.dart';
import 'package:social_studio_mobile/features/studio/studio_feature_flags.dart';

import '../support/app_harness.dart';
import '../support/fixtures.dart';

class _FakeRouter extends Fake implements AiInferenceRouter {
  _FakeRouter(this.nextReply);
  final String Function() nextReply;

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
      AiRoutedResult(text: nextReply());
}

AiInferenceRouter _testRouter({String? reply}) {
  final text = reply ??
      '{"title":"Compound Effect","hook":"Why 1% daily compounds 37x","narrationLines":["Small daily gains look flat at first.","After week four exponential returns kick in."],"scenes2d":[],"summary":"Planned 2D showcase"}';
  return _FakeRouter(() => text);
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

  test('ProTemplatesCatalog builds valid showcase scenes for all 20 templates', () {
    for (final t in ProTemplatesCatalog.templates) {
      final scenes = ProTemplatesCatalog.buildShowcaseScenes(
        templateId: t.id,
        title: t.name,
        hook: 'Testing deterministic Canvas frame draw',
        hasSpeakerVideo: false,
        totalDurationMs: 16000,
      );
      expect(scenes, isNotEmpty);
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

  test('AiInferenceRouter.decodeJsonObject recovers truncated JSON storyBeats from SLM token limits', () {
    const truncated = '{"title":"Ad Fix","hook":"Meta Ads?","storyBeats":[{"startMs":0,"endMs":4000,"visualType":"hook","headline":"Why Ads Fail"},{"startMs":4000,"endMs":9000,"visualType":"counter","head';
    final decoded = AiInferenceRouter.decodeJsonObject(truncated);
    expect(decoded['title'], 'Ad Fix');
    final beats = decoded['storyBeats'] as List;
    expect(beats.length, greaterThanOrEqualTo(1));
    expect((beats.first as Map)['headline'], 'Why Ads Fail');
  });

  appTest('Studio tab opens 2D engine picker from FAB cleanly', (tester) async {
    StudioFeatureFlags.ai2dVideo = true;
    addTearDown(StudioFeatureFlags.resetDefaults);
    await pumpApp(tester, seededBackend(), location: '/studio');
    await settle(tester);

    expect(find.byKey(const Key('studio.fabPlus')), findsOneWidget);
    await tester.tap(find.byKey(const Key('studio.fabPlus')));
    await settle(tester);

    expect(find.byKey(const Key('studio.fab.ai2d')), findsOneWidget);
    expect(find.byKey(const Key('studio.fab.videoEditor')), findsOneWidget);
    expect(find.byKey(const Key('studio.fab.autoClipper')), findsOneWidget);
    await tester.tap(find.byKey(const Key('studio.fab.ai2d')));
    await settle(tester);

    expect(find.text('Configure CLI Agents'), findsOneWidget);
    expect(find.text('Google Antigravity'), findsOneWidget);
    expect(find.text('Claude Code'), findsOneWidget);
  });

  test('LocalScriptGenerator supports 120s (2-minute) multi-act scripts cleanly', () async {
    var callIdx = 0;
    final responses = [
      '{"headline":"Deep Work Economics","hookCandidates":["Why context switching cuts your real output in half"],"onScreenHook":"Stop Switching Tabs","scenes":[{"purpose":"hook","spokenLine":"Most creators think they lack hours when they really lose forty percent of focus to context switching.","onScreenText":"40% Focus Lost","shot":"motion_graphic","action":"Reveal metric"},{"purpose":"setup","spokenLine":"Every slack ping or phone buzz resets working memory for nearly twenty three minutes of shallow recovery.","onScreenText":"23m Recovery Penalty","shot":"motion_graphic","action":"Bar chart"},{"purpose":"value","spokenLine":"When you batch recording, writing, and editing into protected blocks your weekly output multiplies rapidly.","onScreenText":"Batch Three Blocks","shot":"motion_graphic","action":"Flowchart"}],"cta":"Save this focus checklist","caption":"Build deep work blocks","hashtags":["#productivity"]}',
      '{"scenes":[{"purpose":"proof","spokenLine":"Across four weeks of tracked sprints, batching lifted published videos from two per week to six cleanly.","onScreenText":"2x to 6x Output","shot":"motion_graphic","action":"Line climb"},{"purpose":"value","spokenLine":"Start day one with ninety distraction free minutes before touching inbox, notifications, or analytics dashboards.","onScreenText":"First 90 Minutes","shot":"motion_graphic","action":"Checklist"},{"purpose":"cta","spokenLine":"Pick one focus block tomorrow morning and measure what ships by Friday.","onScreenText":"Ship By Friday","shot":"motion_graphic","action":"CTA card"}]}',
    ];
    final router = _FakeRouter(() {
      final r = responses[callIdx < responses.length ? callIdx : responses.length - 1];
      callIdx++;
      return r;
    });

    final scriptGen = LocalScriptGenerator(router);
    final scriptOut = await scriptGen.generateTopicScript(
      topic: 'Why deep focus compounds creator output',
      durationSec: 120,
    );
    expect(scriptOut.job.piece, isNotNull);
  });

  test('ProTemplatesCatalog and LocalHookScorer reject generic placeholders and schema-echo prefixes', () {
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

    expect(
      LocalHookScorer.pickBest(['Why small systems outperform willpower every week'], 'Fallback hook copy'),
      'Why small systems outperform willpower every week',
    );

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
