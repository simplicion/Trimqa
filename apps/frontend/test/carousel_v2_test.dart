import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:social_studio_mobile/features/planner/carousel_sheet.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_slide_renderer.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_template_detail_sheet.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_template_picker_sheet.dart';
import 'package:social_studio_mobile/features/shared_content/carousel_v2_models.dart';
import 'package:social_studio_mobile/features/shared_content/custom_carousel_template_sheet.dart';

void main() {
  test('buildOfflineFlagshipTemplatesV2 provides 10 archetypes including screenshot styles with 5-6 slides each', () {
    final list = buildOfflineFlagshipTemplatesV2();
    expect(list.length, 10);

    final keys = list.map((e) => e.archetypeKey).toSet();
    expect(keys.contains('business_colorblock_cutout'), isTrue);
    expect(keys.contains('scrapbook_collage_panoramic'), isTrue);

    for (final tpl in list) {
      expect(tpl.sampleSlides.length, greaterThanOrEqualTo(5));
      expect(tpl.localPreviewAssets.length, greaterThanOrEqualTo(5));
    }

    final fastCount = list.where((t) => t.renderTier == 'fast').length;
    final proCount = list.where((t) => t.renderTier == 'pro_visual').length;
    final customCount = list.where((t) => t.renderTier == 'brand_custom').length;
    expect(fastCount, 4);
    expect(proCount, 4);
    expect(customCount, 2);
  });

  testWidgets('CarouselTemplateDetailSheet supports horizontal 5-6 slide PageView swipe, Favorite star, and Use action', (tester) async {
    final tpl = buildOfflineFlagshipTemplatesV2().firstWhere(
      (t) => t.archetypeKey == 'business_colorblock_cutout',
    );
    bool? favReturned;
    CarouselTemplateDetailResult? popped;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                popped = await showCarouselTemplateDetailSheet(
                  ctx,
                  template: tpl,
                  onToggleFavorite: (next) async {
                    favReturned = next;
                    return next;
                  },
                );
              },
              child: const Text('Open Detail'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Detail'));
    await tester.pumpAndSettle();

    expect(find.text('Swipe to preview slides (1 / 6)'), findsOneWidget);
    expect(find.byType(Image), findsWidgets);

    await tester.drag(find.byKey(const Key('carouselDetail.slidePageView')), const Offset(-320, 0));
    await tester.pumpAndSettle();
    expect(find.text('Swipe to preview slides (2 / 6)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('carouselDetail.favoriteBtn')));
    await tester.pumpAndSettle();
    expect(favReturned, isTrue);

    expect(find.byKey(const Key('carouselDetail.setDefaultBtn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('carouselDetail.useTemplateBtn')));
    await tester.pumpAndSettle();

    expect(popped?.action, CarouselDetailActionType.useTemplate);
    expect(popped?.isFavorite, isTrue);
  });

  testWidgets('CarouselTemplatePickerSheet filters categories, searches, and opens dedicated CustomCarouselTemplateSheet (Library-only, no Gallery)', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  showCarouselTemplatePickerV2(ctx, currentTemplateId: 'sys_editorial_bold');
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Picker'));
    await tester.pumpAndSettle();

    expect(find.text('Carousel Templates'), findsOneWidget);
    expect(find.byKey(const Key('carouselPicker.cat.All')), findsOneWidget);
    expect(find.byKey(const Key('carouselPicker.cat.Default / Favorites')), findsOneWidget);
    expect(find.byKey(const Key('carouselPicker.tier.fast')), findsOneWidget);
    expect(find.byKey(const Key('carouselPicker.tier.pro_visual')), findsOneWidget);
    expect(find.byKey(const Key('carouselPicker.tier.brand_custom')), findsOneWidget);

    await tester.drag(find.byKey(const Key('carouselPicker.cat.All')), const Offset(-650, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('carouselPicker.cat.Scrapbook')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('carouselPicker.searchField')), 'Journal');
    await tester.pumpAndSettle();
    expect(find.text('Journal Scrapbook'), findsOneWidget);
    expect(find.text('Market Value Cutout'), findsNothing);

    // Tapping Custom opens the unified CustomCarouselTemplateEditorSheet with tiers, Skills, Brand Identity, Library & Device refs
    await tester.tap(find.byKey(const Key('carouselPicker.customBtn')));
    await tester.pumpAndSettle();
    expect(find.text('Create Custom Template'), findsOneWidget);
    expect(find.byKey(const Key('carouselCustom.tierToggle')), findsOneWidget);
    expect(find.byKey(const Key('carouselCustom.colorField')), findsOneWidget);
    final editorScroll = find.descendant(
      of: find.byType(CustomCarouselTemplateSheet),
      matching: find.byType(Scrollable),
    ).first;
    final libBtnFinder = find.byKey(const Key('carouselCustom.libraryBtn'));
    await tester.scrollUntilVisible(libBtnFinder, 200, scrollable: editorScroll);
    expect(libBtnFinder, findsOneWidget);
    expect(find.byKey(const Key('carouselCustom.deviceBtn')), findsOneWidget);
    final cliBtnFinder = find.byKey(const Key('carouselCustom.cliSelectorBtn'));
    await tester.scrollUntilVisible(cliBtnFinder, 200, scrollable: editorScroll);
    expect(cliBtnFinder, findsOneWidget);

    final skillsFinder = find.byKey(const Key('carouselCustom.skillsBtn'));
    await tester.scrollUntilVisible(skillsFinder, 200, scrollable: editorScroll);
    expect(skillsFinder, findsOneWidget);
    final brandCbFinder = find.byKey(const Key('carouselCustom.brandIdentityCheckbox'));
    await tester.scrollUntilVisible(brandCbFinder, 200, scrollable: editorScroll);
    expect(brandCbFinder, findsOneWidget);

    final spec = CarouselDesignSpec.presets.first;
    expect(spec.presetId, isNotEmpty);
  });

  testWidgets('CarouselSheet renders clean 3-decision studio (Topic/Script, Engine, Library+Device photos, Templates)', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CarouselSheet(
              projectId: 'proj_1',
              title: '5 Hooks That Double Saves',
              initialPrompt: 'Slide 1: Stop scrolling\nSlide 2: Show proof fast',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('carouselSheet.modeToggle')), findsOneWidget);
    expect(find.byKey(const Key('carouselSheet.engineBtn')), findsOneWidget);
    expect(find.byKey(const Key('carouselSheet.promptField')), findsOneWidget);
    expect(find.byKey(const Key('carouselSheet.attachMediaBtn')), findsOneWidget);
    expect(find.byKey(const Key('carouselSheet.attachDeviceBtn')), findsOneWidget);
    expect(find.text('From Device'), findsOneWidget);
  });
}
