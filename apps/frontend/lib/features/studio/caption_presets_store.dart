import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'caption_template_apply.dart';

/// User-saved custom caption preset (`captioncat` pattern): pairs a base V2 template id with light overrides.
class CustomCaptionPreset {
  const CustomCaptionPreset({
    required this.id,
    required this.name,
    required this.templateId,
    required this.overrides,
  });

  final String id;
  final String name;
  final String templateId;
  final CaptionOverrides overrides;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'templateId': templateId,
    'overrides': overrides.toJson(),
  };

  static CustomCaptionPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    final templateId = raw['templateId'];
    if (name is! String || name.trim().isEmpty || templateId is! String || templateId.trim().isEmpty) {
      return null;
    }
    return CustomCaptionPreset(
      id: (id is String && id.isNotEmpty) ? id : 'custom_${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      templateId: templateId.trim(),
      overrides: CaptionOverrides.fromJson(raw['overrides']),
    );
  }
}

/// Persistent local store for user-saved custom caption presets with JSON import/export.
class CaptionPresetsStore {
  CaptionPresetsStore._();

  static const _storageKey = 'studio.custom_caption_presets.v1';

  static Future<List<CustomCaptionPreset>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded) ?CustomCaptionPreset.fromJson(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _saveAll(List<CustomCaptionPreset> presets) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode([for (final p in presets) p.toJson()]));
  }

  static Future<List<CustomCaptionPreset>> save({
    required String name,
    required String templateId,
    required CaptionOverrides overrides,
  }) async {
    final current = List<CustomCaptionPreset>.from(await load());
    final cleanName = name.trim();
    if (cleanName.isEmpty) return current;
    final next = CustomCaptionPreset(
      id: 'cp_${DateTime.now().millisecondsSinceEpoch}',
      name: cleanName,
      templateId: templateId,
      overrides: overrides,
    );
    current.removeWhere((p) => p.name.toLowerCase() == cleanName.toLowerCase());
    current.insert(0, next);
    await _saveAll(current);
    return current;
  }

  static Future<List<CustomCaptionPreset>> remove(String id) async {
    final current = List<CustomCaptionPreset>.from(await load());
    current.removeWhere((p) => p.id == id);
    await _saveAll(current);
    return current;
  }

  static String exportJson(CustomCaptionPreset preset) => const JsonEncoder.withIndent('  ').convert(preset.toJson());

  static CustomCaptionPreset? parseImportJson(String raw) {
    try {
      return CustomCaptionPreset.fromJson(jsonDecode(raw.trim()));
    } catch (_) {
      return null;
    }
  }
}
