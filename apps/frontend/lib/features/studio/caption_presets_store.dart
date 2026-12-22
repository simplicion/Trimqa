import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'caption_catalog.dart';
import 'caption_template_apply.dart';

/// User-saved custom caption preset (`captioncat` MIT pattern): pairs a base V2 template id with light overrides.
/// Import also auto-detects CaptionCat `schemaVersion: 1` ECS preset JSON (Copyright 2026 Shikhar Srivastava, MIT)
/// and maps colors, font size, casing, and position into a native editable preset with zero extra runtime.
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

/// Pure-Dart converter for CaptionCat `schemaVersion: 1` ECS preset JSON -> [CustomCaptionPreset].
/// Format adapted from ItisShikhar/captioncat (MIT, Copyright 2026 Shikhar Srivastava).
class CaptionCatDartImporter {
  CaptionCatDartImporter._();

  static const _namedColors = <String, String>{
    'white': '#FFFFFF',
    'black': '#000000',
    'yellow': '#FFFF00',
    'red': '#EF4444',
    'green': '#22C55E',
    'lime': '#2CFF05',
    'blue': '#3B82F6',
    'cyan': '#06B6D4',
    'magenta': '#EC4899',
    'orange': '#F97316',
    'purple': '#A855F7',
    'gold': '#FFD700',
  };

  static bool isCaptionCatJson(Object? raw) {
    if (raw is! Map) return false;
    final design = raw['design'];
    return raw['schemaVersion'] == 1 && design is Map && design['entity'] == 'viewport';
  }

  static String? parseCssHex6(Object? input) {
    if (input is! String) return null;
    final s = input.trim().toLowerCase();
    if (_namedColors.containsKey(s)) return _namedColors[s];
    if (RegExp(r'^#[0-9a-f]{3}$').hasMatch(s)) {
      return '#${s[1]}${s[1]}${s[2]}${s[2]}${s[3]}${s[3]}'.toUpperCase();
    }
    if (RegExp(r'^#[0-9a-f]{6}([0-9a-f]{2})?$').hasMatch(s)) {
      return s.substring(0, 7).toUpperCase();
    }
    final m = RegExp(r'^rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)(?:\s*,\s*([\d.]+))?\s*\)$').firstMatch(s);
    if (m != null) {
      String h(String? v) => (double.tryParse(v ?? '0') ?? 0).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
      return '#${h(m.group(1))}${h(m.group(2))}${h(m.group(3))}';
    }
    return null;
  }

  static Map<String, dynamic>? _findEntity(Object? node, bool Function(Map<String, dynamic>) test) {
    if (node is! Map) return null;
    final map = Map<String, dynamic>.from(node);
    if (test(map)) return map;
    final children = map['children'];
    if (children is List) {
      for (final ch in children) {
        final hit = _findEntity(ch, test);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  static Map<String, dynamic>? _findComp(Map<String, dynamic>? ent, String name) {
    final comps = ent?['components'];
    if (comps is! List) return null;
    for (final c in comps) {
      if (c is Map && c['component'] == name) return Map<String, dynamic>.from(c);
    }
    return null;
  }

  static Object? _leafVal(Object? node) => node is Map ? node['value'] : null;

  static String? _paintHex(Object? paintNode) {
    final v = _leafVal(paintNode);
    if (v is! Map) return null;
    if (v['type'] == 'solid') return parseCssHex6(v['color']);
    final stops = v['stops'];
    if (stops is List && stops.isNotEmpty && stops.first is Map) {
      return parseCssHex6((stops.first as Map)['color']);
    }
    return null;
  }

  static CustomCaptionPreset? convert(Object? raw) {
    if (!isCaptionCatJson(raw)) return null;
    final doc = Map<String, dynamic>.from(raw as Map);
    final rawId = (doc['id']?.toString() ?? '').trim();
    if (rawId.isEmpty) return null;
    final name = (doc['name']?.toString().trim().isNotEmpty == true) ? doc['name'].toString().trim() : rawId;
    final design = doc['design'];

    final page = _findEntity(design, (e) => e['entity'] == 'page');
    final wordDefault = _findEntity(design, (e) => e['id'] == 'word:default');
    final wordCurrent = _findEntity(design, (e) => e['id'] == 'word:current');
    final active = (wordCurrent != null && wordCurrent['styleSource'] != 'default') ? wordCurrent : null;

    final textProps = (_findComp(wordDefault, 'text')?['props'] as Map?)?.cast<String, dynamic>() ?? const {};
    final fontProps = (_findComp(wordDefault, 'font')?['props'] as Map?)?.cast<String, dynamic>() ?? const {};
    final activeTextProps = (_findComp(active, 'text')?['props'] as Map?)?.cast<String, dynamic>() ?? const {};
    final pageBgProps = (_findComp(page, 'backgroundStyle')?['props'] as Map?)?.cast<String, dynamic>() ?? const {};
    final activeBgProps = (_findComp(active, 'backgroundStyle')?['props'] as Map?)?.cast<String, dynamic>() ?? const {};

    final textColor = _paintHex(textProps['color']);
    final activeColor = _paintHex(activeTextProps['color']);
    final bgColor = _leafVal(pageBgProps['enabled']) == false ? null : _paintHex(pageBgProps['fill']);
    final activeBgColor = _leafVal(activeBgProps['enabled']) == false ? null : _paintHex(activeBgProps['fill']);
    final rawSize = (_leafVal(fontProps['size']) as num?)?.toDouble();
    final rawCase = (_leafVal(textProps['caseTransform']) ?? _leafVal(activeTextProps['caseTransform']) ?? '').toString().toLowerCase();
    final textCase = rawCase == 'uppercase' || rawCase == 'upper'
        ? 'upper'
        : rawCase == 'capitalize' || rawCase == 'title'
            ? 'title'
            : 'none';

    // Pick best matching native base template (prefer imported CC_<id> if bundled, else closest layout look).
    final candidateId = 'CC_${rawId.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_').toUpperCase()}';
    final baseTemplateId = CaptionCatalog.byId(candidateId)?.id ??
        (activeBgColor != null
            ? (CaptionCatalog.byId('CC_GOLDEN_TICKET')?.id ?? 'WORD_BOX_SLIDE')
            : bgColor != null
                ? (CaptionCatalog.byId('CC_HIGH_ALERT')?.id ?? 'GLASS_PILL')
                : (CaptionCatalog.byId('CC_PUNCH')?.id ?? 'SPOTLIGHT_WORD'));

    final colors = <String, String>{
      'text': ?textColor,
      'active': ?activeColor,
      'background': ?bgColor,
    };

    final baseRange = CaptionCatalog.byId(baseTemplateId)?.sizeRangePx;
    final clampedSize = rawSize == null
        ? null
        : baseRange != null
            ? rawSize.clamp(baseRange.min, baseRange.max).toDouble()
            : rawSize.clamp(16.0, 140.0).toDouble();

    return CustomCaptionPreset(
      id: 'cc_${rawId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')}',
      name: name,
      templateId: baseTemplateId,
      overrides: CaptionOverrides(
        colors: colors,
        sizePx: clampedSize,
        textCase: textCase,
      ),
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

  /// Accepts both native 180 preset JSON and CaptionCat `schemaVersion: 1` ECS preset JSON.
  static CustomCaptionPreset? parseImportJson(String raw) {
    try {
      final decoded = jsonDecode(raw.trim());
      if (CaptionCatDartImporter.isCaptionCatJson(decoded)) {
        return CaptionCatDartImporter.convert(decoded);
      }
      return CustomCaptionPreset.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }
}
