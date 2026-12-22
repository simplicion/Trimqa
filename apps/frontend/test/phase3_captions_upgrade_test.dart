import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/core/native_engine/edit_ir.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/network/audio_transcription_service.dart';
import 'package:social_studio_mobile/core/network/device_registration.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/features/director/ai_director_service.dart';
import 'package:social_studio_mobile/features/studio/caption_catalog.dart';
import 'package:social_studio_mobile/features/studio/caption_customize_sheet.dart';
import 'package:social_studio_mobile/features/studio/caption_template_apply.dart';
import 'package:social_studio_mobile/features/studio/caption_templates_panel.dart';
import 'package:social_studio_mobile/features/studio/caption_tools.dart';
import 'package:social_studio_mobile/features/studio/studio_controller.dart';
import 'package:social_studio_mobile/features/studio/timeline_ops.dart';

import 'support/app_harness.dart' show signedInStore;
import 'support/fake_backend.dart';

const _engines = [
  MethodChannel('com.workspace180.social_studio_mobile/media_engine'),
  MethodChannel('com.workspace180.socialmanager/media_engine'),
];

void main() {
  test('CaptionTools.toAss emits valid ASS v4+ script with karaoke tags', () {
    final base = TimelineOps.initial(projectId: 'p', durationMs: 5000, width: 1080, height: 1920);
    final ir = base.copyWith(
      captions: [
        EditIrCaption(
          id: 'c1',
          startMs: 500,
          endMs: 1800,
          text: 'Hello world',
          words: [
            EditIrWord(text: 'Hello', startMs: 500, endMs: 1100),
            EditIrWord(text: 'world', startMs: 1100, endMs: 1800),
          ],
          style: TimelineOps.captionStyle('IMPACT_BOLD'),
        ),
      ],
    );
    final ass = CaptionTools.toAss(ir);
    expect(ass, contains('[Script Info]'));
    expect(ass, contains('PlayResX: 1080'));
    expect(ass, contains('PlayResY: 1920'));
    expect(ass, contains('[V4+ Styles]'));
    expect(ass, contains(r'{\kf60}Hello {\kf70}world'));
    expect(ass, contains('Dialogue: 0,0:00:00.50,0:00:01.80'));
  });

  test('TimelineOps.autoCaptions supports filler removal, silence break, CPS budget, and pre-roll', () {
    final base = TimelineOps.initial(projectId: 'p', durationMs: 12000, width: 1080, height: 1920);
    final words = <TranscriptWord>[
      TranscriptWord(text: 'um', startMs: 200, endMs: 350),
      TranscriptWord(text: 'Hello', startMs: 400, endMs: 650),
      TranscriptWord(text: 'there', startMs: 700, endMs: 950),
      // 450ms silence break (> 350ms)
      TranscriptWord(text: 'friend', startMs: 1400, endMs: 1800),
      TranscriptWord(text: 'today', startMs: 1850, endMs: 2200),
    ];
    final ir = TimelineOps.autoCaptions(
      base,
      words,
      wordsPerCaption: 5,
      removeFillers: true,
      breakOnSilenceMs: 350,
      preRollMs: 45,
    );
    expect(ir.captions.length, 2);
    expect(ir.captions[0].text, 'Hello there');
    expect(ir.captions[0].startMs, 355);
    expect(ir.captions[1].text, 'friend today');
    expect(ir.captions[1].startMs, 1355);

    // Regression: tight real-speech gaps (15ms < 45ms pre-roll) must stay grouped as multi-word phrases.
    final tight = TimelineOps.autoCaptions(
      base,
      [
        TranscriptWord(text: 'Great', startMs: 116, endMs: 453),
        TranscriptWord(text: 'captions', startMs: 468, endMs: 1100),
        TranscriptWord(text: 'turn', startMs: 1115, endMs: 1410),
      ],
      wordsPerCaption: 3,
      maxCharsPerSecond: 32.0,
      preRollMs: 45,
    );
    expect(tight.captions.length, 1);
    expect(tight.captions[0].text, 'Great captions turn');
    expect(tight.captions[0].startMs, 71);
  });

  testWidgets('CaptionCustomizeSheet custom HEX picker & numeric size input work', (tester) async {
    CaptionOverrides? applied;
    final t = CaptionCatalog.byId('SPOTLIGHT_WORD')!;
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: CaptionCustomizeSheet(
            template: t,
            initial: const CaptionOverrides(),
            onApply: (o, _) => applied = o,
            onReset: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open custom HSV/HEX color dialog for text color.
    await tester.tap(find.byKey(const ValueKey('custom-color-btn-text')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('custom-color-hex')), '#FF5500');
    await tester.tap(find.byKey(const ValueKey('custom-color-save')));
    await tester.pumpAndSettle();

    // Enter explicit numeric font size.
    final sizeField = find.byKey(const ValueKey('customize-size-input'));
    await tester.enterText(sizeField, '72');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final applyBtn = find.byKey(const ValueKey('customize-apply'));
    await tester.ensureVisible(applyBtn);
    await tester.tap(applyBtn);
    expect(applied?.colors['text'], '#FF5500');
    expect(applied?.sizePx, 72);
  });

  group('StudioController captions UX invariants', () {
    late StudioController c;
    late File source;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() async {
      for (final e in _engines) {
        messenger.setMockMethodCallHandler(e, (call) async {
          if (call.method == 'getVideoInfo') {
            return {
              'durationMs': 10000,
              'width': 1080,
              'height': 1920,
              'rotation': 0,
              'displayWidth': 1080,
              'displayHeight': 1920,
              'hasVideo': true,
              'hasAudio': true,
              'frameRate': 30.0,
            };
          }
          if (call.method == 'detectSilences') return <Object>[];
          throw PlatformException(code: 'ENGINE_UNAVAILABLE', message: 'STT unavailable in test');
        });
      }
      source = File('${Directory.systemTemp.path}/p3_cap_${DateTime.now().microsecondsSinceEpoch}.mp4')
        ..writeAsBytesSync([1, 2, 3, 4]);
      final api = ApiClient(
        tokens: TokenStore(InMemoryKeyValueStore(signedInStore())),
        baseUrl: 'https://api.test',
        adapter: FakeBackend(),
      );
      final device = DeviceRegistration(api, platformOverride: 'android');
      c = StudioController(
        director: AiDirectorService(api, device),
        transcriber: AudioTranscriptionService(api, device),
        script: 'This script should NOT silently replace a failed transcript.',
      );
      await c.load(source.path);
      for (var i = 0; i < 100 && c.transcriptState == TranscriptState.running; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });

    tearDown(() {
      for (final e in _engines) {
        messenger.setMockMethodCallHandler(e, null);
      }
      c.dispose();
      if (source.existsSync()) source.deleteSync();
    });

    test('transcribe() surfaces real failure instead of silently substituting script', () {
      expect(c.transcriptState, TranscriptState.failed);
      expect(c.transcriptError, isNotNull);
      expect(c.words, isEmpty);
    });

    testWidgets('selecting a template before captions exist persists & enables Customize', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: CaptionTemplatesPanel(
              controller: c,
              animate: false,
              onEdit: (op, {done}) => c.apply(op),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('templates-customize'))).onPressed, isNull);
      final target = CaptionCatalog.byId('BLACK_GOLD')!;
      await tester.scrollUntilVisible(
        find.byKey(ValueKey('caption-template-${target.id}')),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(ValueKey('caption-template-${target.id}')));
      await tester.pumpAndSettle();

      expect(c.selectedCaptionTemplateId, 'BLACK_GOLD');
      expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('templates-customize'))).onPressed, isNotNull);
    });
  });
}
