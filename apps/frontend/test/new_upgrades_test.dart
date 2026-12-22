import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:social_studio_mobile/core/native_engine/pro_templates_catalog.dart';
import 'package:social_studio_mobile/features/studio/brand_episode_recipes_store.dart';
import 'package:social_studio_mobile/features/studio/caption_catalog.dart';
import 'package:social_studio_mobile/features/studio/caption_presets_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BrandEpisodeRecipesStore', () {
    test('loads clean starter recipes referencing real ProTemplatesCatalog IDs', () async {
      final starters = await BrandEpisodeRecipesStore.load();
      expect(starters.length, 3);
      final validIds = ProTemplatesCatalog.templates.map((t) => t.id).toSet();
      for (final r in starters) {
        expect(validIds.contains(r.templateId), isTrue, reason: 'Missing templateId ${r.templateId}');
      }
    });

    test('saves, exports, imports, and deletes custom recipes', () async {
      const custom = BrandEpisodeRecipe(
        id: 'recipe_test_1',
        name: 'Weekly Myth Buster',
        templateId: 'obsidian_minimal',
        aspect: '9:16',
        durationSec: 45,
        mode: 'promptOnly',
        promptStyle: 'Open with a surprising myth.',
        captionTemplateId: 'SPOTLIGHT_WORD',
      );
      await BrandEpisodeRecipesStore.save(custom);
      final loaded = await BrandEpisodeRecipesStore.load();
      expect(loaded.first.name, 'Weekly Myth Buster');

      final raw = BrandEpisodeRecipesStore.exportJson(custom);
      final imported = BrandEpisodeRecipesStore.parseImportJson(raw);
      expect(imported, isNotNull);
      expect(imported!.durationSec, 45);
      expect(imported.templateId, 'obsidian_minimal');

      expect(BrandEpisodeRecipesStore.parseImportJson('{"bad":true}'), isNull);
      expect(BrandEpisodeRecipesStore.parseImportJson('not-json'), isNull);

      final afterDelete = await BrandEpisodeRecipesStore.remove('recipe_test_1');
      expect(afterDelete.any((r) => r.id == 'recipe_test_1'), isFalse);
    });
  });

  group('CaptionCatDartImporter', () {
    test('parses CaptionCat schemaVersion 1 ECS JSON into CustomCaptionPreset', () {
      final doc = jsonEncode({
        'id': 'punch',
        'name': 'Punch',
        'schemaVersion': 1,
        'design': {
          'entity': 'viewport',
          'id': 'viewport',
          'children': [
            {
              'entity': 'compositionArea',
              'id': 'compositionArea',
              'children': [
                {
                  'entity': 'page',
                  'id': 'page',
                  'children': [
                    {
                      'entity': 'row',
                      'id': 'row:default',
                      'children': [
                        {
                          'entity': 'word',
                          'id': 'word:default',
                          'components': [
                            {
                              'component': 'text',
                              'props': {
                                'color': {
                                  'type': 'paint',
                                  'value': {'type': 'solid', 'color': 'rgb(255,255,255)'},
                                },
                                'caseTransform': {'type': 'string', 'value': 'uppercase'},
                              },
                            },
                            {
                              'component': 'font',
                              'props': {
                                'size': {'type': 'number', 'value': 56},
                              },
                            },
                          ],
                        },
                        {
                          'entity': 'word',
                          'id': 'word:current',
                          'components': [
                            {
                              'component': 'text',
                              'props': {
                                'color': {
                                  'type': 'paint',
                                  'value': {'type': 'solid', 'color': 'yellow'},
                                },
                              },
                            },
                          ],
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      });

      final preset = CaptionPresetsStore.parseImportJson(doc);
      expect(preset, isNotNull);
      expect(preset!.name, 'Punch');
      expect(CaptionCatalog.byId(preset.templateId), isNotNull);
      expect(preset.overrides.colors['text'], '#FFFFFF');
      expect(preset.overrides.colors['active'], '#FFFF00');
      expect(preset.overrides.textCase, 'upper');
    });

    test('still parses native 180 preset JSON unchanged', () {
      final native = jsonEncode({
        'id': 'cp_1',
        'name': 'My Gold',
        'templateId': 'BLACK_GOLD',
        'overrides': {
          'colors': {'active': '#FFD700'},
          'sizePx': 50,
        },
      });
      final preset = CaptionPresetsStore.parseImportJson(native);
      expect(preset, isNotNull);
      expect(preset!.templateId, 'BLACK_GOLD');
      expect(preset.overrides.colors['active'], '#FFD700');
      expect(preset.overrides.sizePx, 50);
    });
  });
}
