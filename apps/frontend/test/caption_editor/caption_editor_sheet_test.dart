import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/features/caption_editor/caption_editor_models.dart';
import 'package:social_studio_mobile/features/caption_editor/caption_editor_sheet.dart';
import 'package:social_studio_mobile/features/captions/caption_catalog.dart';
import 'package:social_studio_mobile/features/video_agent/models/video_agent_models.dart';

void main() {
  test('CaptionEditorRenderSpec serializes 17 color controls, checkboxes, cropMode, 2K, SFX & stock BGM without HSL', () {
    expect(CaptionCatalog.templates.length, greaterThanOrEqualTo(52));
    final spec = CaptionEditorRenderSpec(
      clips: const [
        CaptionEditorClip(
          id: 'c1',
          filename: 'reel.mp4',
          mimeType: 'video/mp4',
          r2Key: 'library-media/u1/a1/reel.mp4',
          durationMs: 12000,
          flipH: true,
          cropMode: 'fill',
          speed: 1.5,
          transition: 'whipPan',
        ),
      ],
      autoSettings: const CaptionEditorAutoSettings(
        autoCaptions: true,
        autoCutSilences: true,
        cleanVoiceNoise: true,
        levelVolume: true,
        enhanceVideoQuality: true,
        stabilizeVideo: true,
        autoEmoji: true,
        keywordEmphasis: true,
        faceAvoid: true,
      ),
      captionTemplateId: CaptionCatalog.templates.last.id,
      colorGrade: const CaptionEditorColorGrade(
        preset: 'warm_film',
        brightness: 0.1,
        contrast: 0.2,
        sharpness: 0.3,
      ),
      textOverlays: const [
        CaptionEditorTextOverlay(id: 't1', text: 'HOOK', expandToFullVideo: true),
      ],
      mediaOverlays: const [
        CaptionEditorMediaOverlay(
          id: 'm1',
          filename: 'broll.png',
          mimeType: 'image/png',
          r2Key: 'library-media/u1/i1/broll.png',
          layout: 'split_top_bottom',
          chromaKey: true,
        ),
      ],
      audio: const CaptionEditorAudioSettings(
        bgmUrl: 'https://cdn.pixabay.com/download/audio/demo.mp3',
        bgmTitle: 'Creator Beat',
        sfx: [
          CaptionEditorSfxItem(
            id: 's1',
            title: 'Whoosh',
            url: 'https://cdn.freesound.org/previews/0/1_lq.mp3',
            atMs: 1200,
          ),
        ],
      ),
      exportMode: 'green_screen',
      upscaleQuality: 'uhd_2k',
      extractAudioFormat: 'mp3',
    );

    final payload = spec.toRequestPayload(projectId: 'proj_1');
    expect(payload['projectId'], 'proj_1');
    expect(payload['captionTemplateId'], CaptionCatalog.templates.last.id);
    expect(payload['exportMode'], 'green_screen');
    expect(payload['upscaleQuality'], 'uhd_2k');
    expect(payload['extractAudioFormat'], 'mp3');
    expect((payload['clips'] as List).first['cropMode'], 'fill');
    expect((payload['bgm'] as Map)['url'], 'https://cdn.pixabay.com/download/audio/demo.mp3');
    expect((payload['sfx'] as List).length, 1);

    final auto = payload['auto'] as Map<String, dynamic>;
    expect(auto['stabilizeVideo'], isTrue);
    expect(auto['autoCutSilences'], isTrue);
    expect(auto['cleanVoiceNoise'], isTrue);
    expect(auto['autoEmoji'], isTrue);
    expect(auto['faceAvoid'], isTrue);

    final grade = payload['colorGrade'] as Map<String, dynamic>;
    expect(grade.length, 17);
    expect(grade.containsKey('hsl'), isFalse);
  });

  test('parseSrtSegments strips BOM + HTML tags and VideoRenderJob parses captionEditorOutputs', () {
    const srt = '\uFEFF1\n00:00:00,500 --> 00:00:02,000\n<i>Hello</i> world <b>today</b>\n\n2\n00:00:02,500 --> 00:00:04,000\nBuild faster\n';
    final segs = parseSrtSegments(srt);
    expect(segs.length, 2);
    expect(segs[0].text, 'Hello world today');
    expect(segs[0].startMs, 500);
    expect(segs[0].endMs, 2000);
    expect(segs[0].words.length, 3);
    expect(segs[1].text, 'Build faster');

    final job = VideoRenderJob.fromJson({
      'id': 'j1',
      'provider': 'KILO_CODE',
      'prompt': 'Shorts Caption Editor',
      'status': 'COMPLETED',
      'progressPercent': 100,
      'jobType': 'caption_editor',
      'captionEditorOutputs': {
        'srtUrl': 'https://cdn.180workspace.com/subtitles.srt',
        'vttUrl': 'https://cdn.180workspace.com/subtitles.vtt',
        'assUrl': 'https://cdn.180workspace.com/subtitles.ass',
        'extractedAudioUrl': 'https://cdn.180workspace.com/audio.mp3',
        'extractedAudioFormat': 'mp3',
      },
    });
    expect(job.jobType, 'caption_editor');
    expect(job.captionEditorOutputs?.hasAny, isTrue);
    expect(job.captionEditorOutputs?.srtUrl, 'https://cdn.180workspace.com/subtitles.srt');
    expect(job.captionEditorOutputs?.extractedAudioFormat, 'mp3');
  });

  testWidgets('CaptionEditorSheet shows Attach Media sheet first when empty', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(body: CaptionEditorSheet()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('captionEditor.attachSheet')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.attachFromLibrary')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.attachFromGallery')), findsOneWidget);
  });

  testWidgets('CaptionEditorSheet 40/60 UI exposes all Auto checkboxes, 9:16 crop, 17 Color sliders, and Stock Audio/SFX', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            body: CaptionEditorSheet(
              autoPrepareOnOpen: false,
              initialClips: [
                CaptionEditorClip(
                  id: 'c1',
                  filename: 'demo.mp4',
                  mimeType: 'video/mp4',
                  r2Key: 'library-media/u1/a1/demo.mp4',
                  durationMs: 10000,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('captionEditor.fullScreen')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.runPrepareButton')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.recipe.clean_founder')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.check.autoCaptions')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.check.autoCutFillers')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.check.stabilizeVideo')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.check.autoReframe')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.check.autoEmoji')), findsOneWidget);
    expect(captionLookRecipes.length, 5);
    final roundTripGrade = CaptionEditorColorGrade.fromEditIrFilter(
      captionLookRecipes.first.colorGrade.toEditIrFilter(),
    );
    expect(roundTripGrade.contrast, closeTo(captionLookRecipes.first.colorGrade.contrast, 0.001));

    // Switch to Clips tab -> verify 9:16 framing chips exist
    await tester.tap(find.byKey(const Key('captionEditor.tab.2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('captionEditor.crop.fit')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.crop.fill')), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.crop.focus')), findsOneWidget);

    // Switch to Color tab -> 17 color controls + Save Look, zero HSL
    await tester.tap(find.byKey(const Key('captionEditor.tab.4')));
    await tester.pumpAndSettle();
    expect(find.text('17 Color Controls'), findsOneWidget);
    expect(find.byKey(const Key('captionEditor.saveColorPreset')), findsOneWidget);
    expect(find.text('Light (7)'), findsOneWidget);
    expect(find.text('Color (4)'), findsOneWidget);
    expect(find.text('Detail (5)'), findsOneWidget);
    expect(find.textContaining('HSL'), findsNothing);

    // Switch to Audio & Overlay tab -> verify Stock Music & SFX
    await tester.tap(find.byKey(const Key('captionEditor.tab.5')));
    await tester.pumpAndSettle();
    expect(find.text('Stock Music'), findsOneWidget);
    expect(find.text('Add SFX Here'), findsOneWidget);
  });
}
