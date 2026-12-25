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

import 'support/app_harness.dart' show signedInStore;
import 'support/fake_backend.dart';

const _engines = [
  MethodChannel('com.workspace180.social_studio_mobile/media_engine'),
  MethodChannel('com.workspace180.socialmanager/media_engine'),
];

void main() {
  test('CaptionTools.toAss emits valid ASS v4+ script with karaoke tags', () {
    final base = MobileEditIr(
      projectId: 'p',
      canvas: EditIrCanvas(width: 1080, height: 1920),
      durationMs: 5000,
      clips: [EditIrClip(id: 'c1', sourceStartMs: 0, sourceEndMs: 5000, timelineStartMs: 0, timelineEndMs: 5000)],
    );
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
          style: CaptionTemplateApply.captionStyle('IMPACT_BOLD'),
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

  test('CaptionTemplateApply.regroup handles maxWords splitting without losing words', () {
    final base = MobileEditIr(
      projectId: 'p',
      canvas: EditIrCanvas(width: 1080, height: 1920),
      durationMs: 12000,
      clips: [EditIrClip(id: 'c1', sourceStartMs: 0, sourceEndMs: 12000, timelineStartMs: 0, timelineEndMs: 12000)],
      captions: [
        EditIrCaption(
          id: 'raw',
          startMs: 400,
          endMs: 2200,
          text: 'Hello there friend today',
          words: [
            EditIrWord(text: 'Hello', startMs: 400, endMs: 650),
            EditIrWord(text: 'there', startMs: 700, endMs: 950),
            EditIrWord(text: 'friend', startMs: 1400, endMs: 1800),
            EditIrWord(text: 'today', startMs: 1850, endMs: 2200),
          ],
        ),
      ],
    );
    final ir = CaptionTemplateApply.regroup(base, 2);
    expect(ir.captions.length, 2);
    expect(ir.captions[0].text, 'Hello there');
    expect(ir.captions[1].text, 'friend today');
  });

  testWidgets('CaptionCustomizeSheet custom HEX picker works without duplicate size input', (tester) async {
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

    // Duplicate size input lives on the main Captions sheet only.
    expect(find.byKey(const ValueKey('customize-size-input')), findsNothing);

    // Open custom HSV/HEX color dialog for text color.
    await tester.tap(find.byKey(const ValueKey('custom-color-btn-text')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('custom-color-hex')), '#FF5500');
    await tester.tap(find.byKey(const ValueKey('custom-color-save')));
    await tester.pumpAndSettle();

    final applyBtn = find.byKey(const ValueKey('customize-apply'));
    await tester.ensureVisible(applyBtn);
    await tester.tap(applyBtn);
    expect(applied?.colors['text'], '#FF5500');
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

    test('transcribe() surfaces real failure instead of silently substituting script', () async {
      expect(c.transcriptState, TranscriptState.idle);
      await c.transcribe();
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
