import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Reusable JSON "Brand Episode Recipe" (pattern inspired by capsule-cinema, Apache-2.0):
/// swaps only the episode topic/script while preserving consistent template, aspect,
/// duration, creation mode, caption preset, and creative style across episodes.
class BrandEpisodeRecipe {
  const BrandEpisodeRecipe({
    required this.id,
    required this.name,
    required this.templateId,
    required this.aspect,
    required this.durationSec,
    required this.mode,
    required this.promptStyle,
    this.captionTemplateId = 'SPOTLIGHT_WORD',
    this.notes = '',
  });

  final String id;
  final String name;
  final String templateId;
  final String aspect; // '9:16' | '16:9' | '1:1'
  final int durationSec;
  final String mode; // 'promptOnly' | 'voiceTo2d' | 'editVideo'
  final String promptStyle;
  final String captionTemplateId;
  final String notes;

  Map<String, dynamic> toJson() => {
    'version': 1,
    'id': id,
    'name': name,
    'templateId': templateId,
    'aspect': aspect,
    'durationSec': durationSec,
    'mode': mode,
    'promptStyle': promptStyle,
    'captionTemplateId': captionTemplateId,
    if (notes.isNotEmpty) 'notes': notes,
  };

  static const _validAspects = {'9:16', '16:9', '1:1'};
  static const _validModes = {'promptOnly', 'voiceTo2d', 'editVideo'};

  static BrandEpisodeRecipe? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString().trim() ?? '';
    final templateId = raw['templateId']?.toString().trim() ?? '';
    if (name.isEmpty || templateId.isEmpty) return null;
    final rawAspect = raw['aspect']?.toString().trim() ?? '9:16';
    final rawMode = raw['mode']?.toString().trim() ?? 'promptOnly';
    final rawDur = (raw['durationSec'] as num?)?.toInt() ?? 30;
    final id = raw['id']?.toString().trim();
    return BrandEpisodeRecipe(
      id: (id != null && id.isNotEmpty) ? id : 'recipe_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      templateId: templateId,
      aspect: _validAspects.contains(rawAspect) ? rawAspect : '9:16',
      durationSec: rawDur.clamp(12, 180),
      mode: _validModes.contains(rawMode) ? rawMode : 'promptOnly',
      promptStyle: raw['promptStyle']?.toString().trim() ?? '',
      captionTemplateId: raw['captionTemplateId']?.toString().trim().isNotEmpty == true
          ? raw['captionTemplateId'].toString().trim()
          : 'SPOTLIGHT_WORD',
      notes: raw['notes']?.toString().trim() ?? '',
    );
  }
}

/// Local SharedPreferences store for reusable Brand Episode Recipes with JSON import/export.
class BrandEpisodeRecipesStore {
  BrandEpisodeRecipesStore._();

  static const _storageKey = 'studio.brand_episode_recipes.v1';

  /// Clean starter recipes users can load immediately and customize by swapping topics.
  static const List<BrandEpisodeRecipe> starterRecipes = [
    BrandEpisodeRecipe(
      id: 'starter_founder_insight',
      name: 'Founder Insight 30s',
      templateId: 'obsidian_minimal',
      aspect: '9:16',
      durationSec: 30,
      mode: 'promptOnly',
      promptStyle: 'Open with a bold contrarian hook, show 3 clean takeaway cards, close with a sharp CTA.',
      captionTemplateId: 'SPOTLIGHT_WORD',
      notes: 'Consistent weekly founder monologue format',
    ),
    BrandEpisodeRecipe(
      id: 'starter_data_breakdown',
      name: 'Data Breakdown 45s',
      templateId: 'architect_blueprint',
      aspect: '9:16',
      durationSec: 45,
      mode: 'promptOnly',
      promptStyle: 'Lead with the headline metric, animate a comparison bar chart, summarize one actionable lesson.',
      captionTemplateId: 'KEYWORD_POP',
      notes: 'High-retention numbers & chart episode',
    ),
    BrandEpisodeRecipe(
      id: 'starter_quick_tip',
      name: 'Quick Tip 16s',
      templateId: 'warm_cream_editorial',
      aspect: '9:16',
      durationSec: 16,
      mode: 'promptOnly',
      promptStyle: 'Single punchy problem, immediate 1-step visual solution, crisp kinetic typography.',
      captionTemplateId: 'MINIMAL_CLEAN',
      notes: 'Fast vertical tip format',
    ),
  ];

  static Future<List<BrandEpisodeRecipe>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return List<BrandEpisodeRecipe>.from(starterRecipes);
      final decoded = jsonDecode(raw);
      if (decoded is! List) return List<BrandEpisodeRecipe>.from(starterRecipes);
      final items = [for (final item in decoded) ?BrandEpisodeRecipe.fromJson(item)];
      return items.isEmpty ? List<BrandEpisodeRecipe>.from(starterRecipes) : items;
    } catch (_) {
      return List<BrandEpisodeRecipe>.from(starterRecipes);
    }
  }

  static Future<void> _saveAll(List<BrandEpisodeRecipe> recipes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode([for (final r in recipes) r.toJson()]));
  }

  static Future<List<BrandEpisodeRecipe>> save(BrandEpisodeRecipe recipe) async {
    final current = List<BrandEpisodeRecipe>.from(await load());
    current.removeWhere((r) => r.name.toLowerCase() == recipe.name.toLowerCase() || r.id == recipe.id);
    current.insert(0, recipe);
    await _saveAll(current);
    return current;
  }

  static Future<List<BrandEpisodeRecipe>> remove(String id) async {
    final current = List<BrandEpisodeRecipe>.from(await load());
    current.removeWhere((r) => r.id == id);
    await _saveAll(current);
    return current;
  }

  static String exportJson(BrandEpisodeRecipe recipe) =>
      const JsonEncoder.withIndent('  ').convert(recipe.toJson());

  static BrandEpisodeRecipe? parseImportJson(String raw) {
    try {
      return BrandEpisodeRecipe.fromJson(jsonDecode(raw.trim()));
    } catch (_) {
      return null;
    }
  }
}
