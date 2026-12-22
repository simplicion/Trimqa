import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/native_engine/edit_ir.dart';

/// Saved user color-grading adjustment preset (persisted locally via SharedPreferences).
class SavedAdjustmentPreset {
  const SavedAdjustmentPreset({
    required this.id,
    required this.name,
    required this.filter,
  });

  final String id;
  final String name;
  final EditIrFilter filter;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'filter': filter.toJson(),
  };

  static SavedAdjustmentPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString().trim() ?? '';
    final filterMap = raw['filter'];
    if (name.isEmpty || filterMap is! Map) return null;
    final id = raw['id']?.toString().trim();
    return SavedAdjustmentPreset(
      id: (id != null && id.isNotEmpty) ? id : 'adj_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      filter: EditIrFilter.fromJson(Map<String, dynamic>.from(filterMap)),
    );
  }
}

/// Persistent store for user-saved Adjust color grades (`Save adjustment` in the reference editor).
class AdjustmentPresetsStore {
  AdjustmentPresetsStore._();

  static const _storageKey = 'studio.saved_adjustments.v1';

  static Future<List<SavedAdjustmentPreset>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded) ?SavedAdjustmentPreset.fromJson(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _saveAll(List<SavedAdjustmentPreset> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode([for (final i in items) i.toJson()]));
  }

  static Future<List<SavedAdjustmentPreset>> save(String name, EditIrFilter filter) async {
    final cleanName = name.trim();
    final current = List<SavedAdjustmentPreset>.from(await load());
    if (cleanName.isEmpty) return current;
    final next = SavedAdjustmentPreset(
      id: 'adj_${DateTime.now().millisecondsSinceEpoch}',
      name: cleanName,
      filter: filter,
    );
    current.removeWhere((p) => p.name.toLowerCase() == cleanName.toLowerCase());
    current.insert(0, next);
    await _saveAll(current);
    return current;
  }

  static Future<List<SavedAdjustmentPreset>> remove(String id) async {
    final current = List<SavedAdjustmentPreset>.from(await load());
    current.removeWhere((p) => p.id == id);
    await _saveAll(current);
    return current;
  }
}
