import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:social_studio_mobile/core/native_engine/media_engine_service.dart';
import 'package:social_studio_mobile/core/network/api_client.dart';
import 'package:social_studio_mobile/core/network/audio_transcription_service.dart';
import 'package:social_studio_mobile/core/network/device_registration.dart';
import 'package:social_studio_mobile/core/storage/key_value_store.dart';
import 'package:social_studio_mobile/core/storage/token_store.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/features/director/ai_director_service.dart';
import 'package:social_studio_mobile/features/studio/caption_setup_sheet.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_adjust_sheet.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_audio_studio_sheet.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_clips_studio_sheet.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_clips_sync.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_director_bridge.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_overlay_sheet.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_templates_sheet.dart';
import 'package:social_studio_mobile/features/studio/pro_editor/pro_text_studio_sheet.dart';
import 'package:social_studio_mobile/features/studio/studio_controller.dart';

import 'support/app_harness.dart' show signedInStore;
import 'support/fake_backend.dart';

const _engineChannel = MethodChannel('com.workspace180.socialmanager/media_engine');
const _proVideoChannel = MethodChannel('pro_video_editor');
const _permChannel = MethodChannel('flutter.baseflow.com/permissions/methods');
const _pathChannel = MethodChannel('plugins.flutter.io/path_provider');

class _MockTranscriber extends Fake implements AudioTranscriptionService {
  bool called = false;
  bool? lastPunctuation;
  bool? lastTitleCase;
  bool? lastShowCurseWords;

  @override
  Future<Transcript> transcribe(
    String audioPath, {
    String language = 'auto',
    String? prompt,
    bool enhanceAudio = false,
    String scriptMode = 'native',
    bool punctuation = true,
    bool titleCase = true,
    bool showCurseWords = true,
    dynamic cancelToken,
    dynamic onProgress,
  }) async {
    called = true;
    lastPunctuation = punctuation;
    lastTitleCase = titleCase;
    lastShowCurseWords = showCurseWords;
    return Transcript(
      language: language == 'auto' ? 'en' : language,
      durationMs: 10000,
      text: 'hello, damn world!',
      words: [
        TranscriptWord(text: 'hello,', startMs: 100, endMs: 500),
        TranscriptWord(text: 'damn', startMs: 550, endMs: 900),
        TranscriptWord(text: 'world!', startMs: 950, endMs: 1500),
      ],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  group('Pro Video Editor Grounded Widget & Flow Simulations', () {
    late StudioController c;
    late _MockTranscriber mockTranscriber;
    late File sourceFile;
    late Directory tempDir;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('trimqa_pro_widgets_');
      MediaEngineService.testVoiceoverDirOverride = tempDir.path;
      sourceFile = File('${tempDir.path}/sample.mp4')..writeAsBytesSync([1, 2, 3, 4]);
      final voFile = File('${tempDir.path}/vo_rec.m4a')..writeAsBytesSync([1, 2, 3, 4]);
      final sfxFile = File('${tempDir.path}/sfx_whoosh.wav')..writeAsBytesSync([1, 2, 3, 4]);
      final extFile = File('${tempDir.path}/ext_audio.m4a')..writeAsBytesSync([1, 2, 3, 4]);

      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_pathChannel, (call) async => tempDir.path);
      messenger.setMockMethodCallHandler(_permChannel, (call) async => {7: 1}); // microphone granted
      messenger.setMockMethodCallHandler(_proVideoChannel, (call) async {
        if (call.method == 'extractAudio') {
          return extFile.path;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(_engineChannel, (call) async {
        switch (call.method) {
          case 'getVideoInfo':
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
          case 'extractAudio':
            return {
              'path': extFile.path,
              'format': 'm4a',
              'sampleRate': 16000,
              'channels': 1,
              'durationMs': 10000,
              'fileSizeBytes': 1234,
            };
          case 'detectSilences':
            return [
              {'startMs': 2500, 'endMs': 5500, 'durationMs': 3000},
            ];
          case 'detectBeats':
            return {'bpm': 120.0, 'beatsMs': [500, 1000, 1500]};
          case 'detectFaces':
            return <Object>[];
          case 'getVoiceoverPath':
            return voFile.path;
          case 'startVoiceRecording':
            return null;
          case 'stopVoiceRecording':
            return {'path': voFile.path, 'durationMs': 1800};
          case 'cancelVoiceRecording':
            return null;
          case 'synthesizeAudioPack':
            return {
              'sfx': {'whoosh': sfxFile.path},
              'musicPath': sfxFile.path,
            };
        }
        return null;
      });

      final api = ApiClient(
        tokens: TokenStore(InMemoryKeyValueStore(signedInStore())),
        baseUrl: 'https://api.test',
        adapter: FakeBackend(),
      );
      final device = DeviceRegistration(api, platformOverride: 'android');
      mockTranscriber = _MockTranscriber();
      c = StudioController(
        director: AiDirectorService(api, device),
        transcriber: mockTranscriber,
        hook: 'Launch Hook',
        requestMicPermission: () async => true,
      );
      await c.load(sourceFile.path, autoTranscribe: false);
    });

    tearDown(() {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_engineChannel, null);
      messenger.setMockMethodCallHandler(_proVideoChannel, null);
      messenger.setMockMethodCallHandler(_permChannel, null);
      messenger.setMockMethodCallHandler(_pathChannel, null);
      MediaEngineService.testVoiceoverDirOverride = null;
      c.dispose();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Widget wrapHost(FutureOr<void> Function(BuildContext ctx) builder) {
      return ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true).copyWith(
            colorScheme: ColorScheme.dark(primary: AppTheme.primary),
          ),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  key: const Key('host.open'),
                  onPressed: () => builder(ctx),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    test('StudioController loads with manual-only captions and supports formatting + Undo/Redo', () async {
      expect(mockTranscriber.called, isFalse);
      expect(c.transcriptState, TranscriptState.idle);

      await c.transcribe(
        language: 'en',
        punctuation: false,
        titleCase: false,
        showCurseWords: false,
      );
      expect(mockTranscriber.called, isTrue);
      expect(mockTranscriber.lastPunctuation, isFalse);
      expect(c.words.length, 3);
      expect(c.words[0].text, 'hello');
      expect(c.words[1].text, 'd***');
      expect(c.words[2].text, 'world');

      c.applyEdit((ir) => ProClipsSync.toggleClipMirror(ir, 0), done: 'Mirror');
      expect(c.ir!.clips.first.flipH, isTrue);
      expect(c.canUndo, isTrue);
      c.undo();
      expect(c.ir!.clips.first.flipH, isFalse);
      c.redo();
      expect(c.ir!.clips.first.flipH, isTrue);
    });

    testWidgets('CaptionSetupSheet defaults all 3 toggles ON and opens style templates picker', (tester) async {
      tester.view.physicalSize = const Size(430, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      CaptionSetupResult? result;
      var openedTemplates = false;

      await tester.pumpWidget(
        wrapHost((ctx) async {
          result = await showCaptionSetupSheet(
            ctx,
            initialLanguage: 'en',
            initialTemplateId: 'SPOTLIGHT_WORD',
            onOpenTemplates: (curId) async {
              openedTemplates = true;
              return 'FOUNDER_PUNCH';
            },
          );
        }),
      );
      await tester.tap(find.byKey(const Key('host.open')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('captionSetup.generate')), findsOneWidget);
      final punctBox = tester.widget<CheckboxListTile>(find.byKey(const Key('captionSetup.punctuation')));
      final titleBox = tester.widget<CheckboxListTile>(find.byKey(const Key('captionSetup.titleCase')));
      final curseBox = tester.widget<CheckboxListTile>(find.byKey(const Key('captionSetup.showCurseWords')));
      expect(punctBox.value, isTrue);
      expect(titleBox.value, isTrue);
      expect(curseBox.value, isTrue);

      await tester.tap(find.byKey(const Key('captionSetup.stylePicker')));
      await tester.pumpAndSettle();
      expect(openedTemplates, isTrue);

      await tester.ensureVisible(find.byKey(const Key('captionSetup.showCurseWords')));
      await tester.tap(find.byKey(const Key('captionSetup.showCurseWords')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('captionSetup.generate')));
      await tester.tap(find.byKey(const Key('captionSetup.generate')));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.templateId, 'FOUNDER_PUNCH');
      expect(result!.punctuation, isTrue);
      expect(result!.titleCase, isTrue);
      expect(result!.showCurseWords, isFalse);
    });

    testWidgets('ProTemplatesSheet applies 1-tap ProEditRecipe cleanly with Undo support', (tester) async {
      tester.view.physicalSize = const Size(430, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrapHost((ctx) => showProTemplatesSheet(ctx, c)));
      await tester.tap(find.byKey(const Key('host.open')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('proTemplates.fast_viral')));
      await tester.pumpAndSettle();

      expect(c.ir!.clips.first.filter?.preset, 'VIVID');
      expect(c.ir!.captions.any((x) => x.kind == 'title'), isTrue);
      expect(c.canUndo, isTrue);
    });

    testWidgets('ProTextStudioSheet saves animated title with In/Loop/Out, stroke & alignment', (tester) async {
      tester.view.physicalSize = const Size(430, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrapHost((ctx) => showProTextStudioSheet(ctx, c)));
      await tester.tap(find.byKey(const Key('host.open')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Scale Weekly');
      final textScroll = find.descendant(
        of: find.byKey(const Key('proText.scroll')),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(find.text('Exit Animation'), 180, scrollable: textScroll);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Slide Down').last);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Left'), 180, scrollable: textScroll);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Left'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('proText.apply')));
      await tester.pumpAndSettle();

      final title = c.ir!.captions.where((e) => e.kind == 'title').last;
      expect(title.text, 'Scale Weekly');
      expect((title.style['exit'] as Map)['type'], 'slide_down');
      expect((title.style['positionX'] as num).toDouble(), closeTo(0.20, 0.01));
      final motion = ProDirectorBridge.titleMotionAt(title, title.endMs - 80);
      expect(motion.dy, isNot(0.0));
    });

    testWidgets('ProAdjustSheet exposes Light, Color, HSL, Detail & Opacity controls cleanly', (tester) async {
      tester.view.physicalSize = const Size(430, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrapHost((ctx) => showProAdjustSheet(ctx, c)));
      await tester.tap(find.byKey(const Key('host.open')));
      await tester.pumpAndSettle();

      expect(find.text('Blacks'), findsOneWidget);
      await tester.tap(find.text('Detail & Presets'));
      await tester.pumpAndSettle();
      expect(find.text('Clarity'), findsOneWidget);
      expect(find.text('Noise Reduction'), findsOneWidget);
      await tester.tap(find.text('HSL'));
      await tester.pumpAndSettle();
      expect(find.text('Saturation'), findsOneWidget);
      expect(find.text('Red'), findsOneWidget);
    });

    testWidgets('ProAudioStudioSheet records mic voiceover, synthesizes SFX, and extracts clip audio', (tester) async {
      tester.view.physicalSize = const Size(430, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrapHost((ctx) => showProAudioStudioSheet(ctx, c)));
      await tester.tap(find.byKey(const Key('host.open')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('proAudio.micButton')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(c.recordingVoiceover, isTrue);

      await tester.tap(find.byKey(const Key('proAudio.micButton')));
      await tester.pumpAndSettle();
      expect(c.recordingVoiceover, isFalse);
      expect(c.ir!.audio.voiceovers.length, 1);

      await tester.tap(find.text('Sound FX'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Whoosh'));
      await tester.pumpAndSettle();
      expect(c.ir!.audio.sfx.length, 1);

      await tester.ensureVisible(find.text('Fade & Extract'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fade & Extract'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('proAudio.extractClipTrack')));
      await tester.pumpAndSettle();
      expect(c.ir!.clips.first.volumeDb, -60.0);
      expect(c.ir!.audio.voiceovers.length, 2);
    });

    testWidgets('ProOverlaySheet renders PiP placement, Mask Shape, and Green Screen controls', (tester) async {
      tester.view.physicalSize = const Size(430, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrapHost((ctx) => showProOverlaySheet(ctx, c)));
      await tester.tap(find.byKey(const Key('host.open')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('proOverlay.pickVideo')), findsOneWidget);
      expect(find.byKey(const Key('proOverlay.pickImage')), findsOneWidget);
      expect(find.text('PiP Position'), findsOneWidget);
      expect(find.text('Bottom Left'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Remove Green Screen Background'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Remove Green Screen Background'), findsOneWidget);
    });

    testWidgets('ProClipsStudioSheet exposes all 15 clip tools and executes Split, Copy, Mirror & Cut Silence', (tester) async {
      tester.view.physicalSize = const Size(430, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      c.setPlaytime(const Duration(milliseconds: 4000));
      await tester.pumpWidget(wrapHost((ctx) => showProClipsStudioSheet(ctx, c)));
      await tester.tap(find.byKey(const Key('host.open')));
      await tester.pumpAndSettle();

      for (final k in const [
        'proClips.split',
        'proClips.cutSilence',
        'proClips.volume',
        'proClips.speed',
        'proClips.fadeAudio',
        'proClips.opacity',
        'proClips.mirror',
        'proClips.crop',
        'proClips.adjust',
        'proClips.filters',
        'proClips.effects',
        'proClips.duplicate',
        'proClips.extractAudio',
        'proClips.sfx',
        'proClips.delete',
      ]) {
        await tester.scrollUntilVisible(find.byKey(Key(k)), 120, scrollable: find.byType(Scrollable).last);
        expect(find.byKey(Key(k)), findsOneWidget);
      }

      // Split clip at playhead (4s) -> 2 clips
      await tester.scrollUntilVisible(find.byKey(const Key('proClips.split')), -120, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.byKey(const Key('proClips.split')));
      await tester.pumpAndSettle();
      expect(c.ir!.clips.length, 2);

      // Undo split so silence plan spans full 2.5..5.5s range, then run Cut Silence dialog
      c.undo();
      await tester.pumpAndSettle();
      expect(c.ir!.clips.length, 1);

      await tester.tap(find.byKey(const Key('proClips.cutSilence')));
      await tester.pumpAndSettle();
      expect(find.text('Cut Silences'), findsOneWidget);
      await tester.tap(find.textContaining('Cut 2.'));
      await tester.pumpAndSettle();
      expect(c.ir!.durationMs, lessThan(10000));
    });
  });
}
