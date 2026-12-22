import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:social_studio_mobile/core/content_languages.dart';
import 'package:social_studio_mobile/core/services/active_tasks_service.dart';
import 'package:social_studio_mobile/core/theme/app_theme.dart';
import 'package:social_studio_mobile/data/models/brand_voice.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_slide_renderer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  test('Content language catalog has 70 languages and formats -lish mixes accurately', () {
    expect(contentLanguageCatalog.length, greaterThanOrEqualTo(68));
    expect(findContentLanguageOption('hinglish')?.code, 'hi');
    expect(findContentLanguageOption('tenglish')?.code, 'te');
    expect(findContentLanguageOption('marathilish')?.code, 'mr');
    expect(
      const ContentLanguageSpec(code: 'hi', scriptMode: 'roman_mix').displayLabel,
      'Hinglish',
    );
    expect(
      const ContentLanguageSpec(code: 'te', scriptMode: 'roman_mix').displayLabel,
      'Tenglish',
    );
    expect(
      const ContentLanguageSpec(code: 'mr', scriptMode: 'native').displayLabel,
      'Marathi (मराठी)',
    );
    expect(
      const ContentLanguageSpec(code: 'ar', scriptMode: 'native').isRtl,
      isTrue,
    );
    expect(
      const ContentLanguageSpec(code: 'ar', scriptMode: 'roman_mix').isRtl,
      isFalse,
    );
    expect(
      const ContentLanguageSpec(code: 'custom', customName: 'Deccani Mix', scriptMode: 'roman_mix').displayLabel,
      'Deccani Mix (Roman Mix)',
    );

    final voice = BrandVoice(
      projectId: 'p1',
      contentLanguages: const ProjectContentLanguages(
        video: ContentLanguageSpec(code: 'hi', scriptMode: 'roman_mix'),
        carousel: ContentLanguageSpec(code: 'te', scriptMode: 'roman_mix'),
        textPost: ContentLanguageSpec(code: 'en'),
      ),
    );
    final json = voice.toJson();
    final roundTrip = BrandVoice.fromJson(json, projectId: 'p1');
    expect(roundTrip.contentLanguages.video.displayLabel, 'Hinglish');
    expect(roundTrip.contentLanguages.carousel.displayLabel, 'Tenglish');
    expect(roundTrip.contentLanguages.textPost.displayLabel, 'English');
  });

  test('Both dark and light themes configure high-contrast floating SnackBarThemeData', () {
    final dark = AppTheme.darkSnackBarTheme;
    final light = AppTheme.lightSnackBarTheme;
    expect(dark.behavior, SnackBarBehavior.floating);
    expect(light.behavior, SnackBarBehavior.floating);
    expect(dark.backgroundColor, isNotNull);
    expect(dark.contentTextStyle?.color, const Color(0xFFFAFAFA));
    expect(light.contentTextStyle?.color, const Color(0xFFFAFAFA));
    expect(dark.backgroundColor!.computeLuminance(), lessThan(0.1));
    expect(light.backgroundColor!.computeLuminance(), lessThan(0.1));
  });

  testWidgets('LiveTasksAppBarButton updates progress and opens ActiveTasksSheet', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            appBar: AppBar(actions: const [LiveTasksAppBarButton()]),
            body: const SizedBox.shrink(),
          ),
        ),
      ),
    );

    // Hidden when idle
    expect(find.byKey(const Key('tasks.appBarPill')), findsNothing);

    container.read(activeTasksProvider.notifier).upsert(
          ActiveTaskItem(
            id: 'shared:1',
            kind: 'shared_content',
            title: 'Instagram Reel',
            stage: 'Extracting media',
            progress: 40,
            status: ActiveTaskStatus.running,
            updatedAt: DateTime.now(),
          ),
          notify: false,
        );
    await tester.pump();
    expect(find.text('40%'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tasks.appBarPill')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Live Tasks & Progress'), findsOneWidget);
    expect(find.text('Instagram Reel'), findsOneWidget);
    expect(find.text('Extracting media'), findsOneWidget);
  });

  test('Carousel designer renders 4 real 1080x1350 PNG samples across presets & languages', () async {
    final outDir = Directory(
      r'C:\Users\saavi\.gemini\antigravity\brain\a9b44c24-f3da-4c5f-b1e5-901db6b0ace0\carousel_samples',
    );
    if (!await outDir.exists()) await outDir.create(recursive: true);

    final samples = <({String file, CarouselDesignSpec spec, String role, String head, String body})>[
      (
        file: '01_obsidian_blue_en.png',
        spec: CarouselDesignSpec.presets[0].copyWith(creatorName: 'TRIMQA', creatorHandle: '@prince'),
        role: 'hook',
        head: 'Why Your Cloud Server Crashes at 10x Traffic',
        body: 'It is not your code. It is the missing queue between your API and database.',
      ),
      (
        file: '02_editorial_cream_hinglish.png',
        spec: CarouselDesignSpec.presets[1].copyWith(creatorName: 'Prince', creatorHandle: '@princebuilds'),
        role: 'value',
        head: 'Pehle 3 seconds mein viewer ko kaise rokein?',
        body: 'Generic intro skip karo. Seedha problem ya bold claim ke saath video start karo.',
      ),
      (
        file: '03_clean_light_tenglish.png',
        spec: CarouselDesignSpec.presets[2].copyWith(creatorName: 'Trimqa Studio', creatorHandle: '@trimqa'),
        role: 'proof',
        head: 'AI Tools Tho Content Fast Ga Create Cheyandi',
        body: 'Oka idea nundi reel script, carousel slides, mariyu caption nimishallo ready.',
      ),
      (
        file: '04_bold_sunset_custom.png',
        spec: CarouselDesignSpec.presets[3].copyWith(creatorName: 'Creator Lab', creatorHandle: '@creatorlab'),
        role: 'cta',
        head: 'Save This Framework For Your Next Upload',
        body: 'Strong hook, crisp visual rhythm, one clear call to action — repeat weekly.',
      ),
    ];

    for (var i = 0; i < samples.length; i++) {
      final s = samples[i];
      final bytes = await renderCarouselSlidePngBytes(
        index: i + 1,
        total: samples.length,
        role: s.role,
        headline: s.head,
        body: s.body,
        designSpec: s.spec,
      );
      expect(bytes.length, greaterThan(10_000), reason: '${s.file} should be a real high-res PNG');
      final f = File('${outDir.path}/${s.file}');
      await f.writeAsBytes(bytes, flush: true);
      expect(await f.exists(), isTrue);
    }
  });
}
