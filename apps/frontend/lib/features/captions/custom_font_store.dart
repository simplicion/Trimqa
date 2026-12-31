import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CustomFontEntry {
  const CustomFontEntry({required this.family, required this.path});
  final String family;
  final String path;

  Map<String, dynamic> toJson() => {'family': family, 'path': path};

  static CustomFontEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final family = raw['family']?.toString().trim() ?? '';
    final path = raw['path']?.toString().trim() ?? '';
    if (family.isEmpty || path.isEmpty) return null;
    return CustomFontEntry(family: family, path: path);
  }
}

/// Manages user-imported `.ttf` / `.otf` caption fonts locally inside app support storage.
/// Safe: never leaves the device, registers into Flutter via [FontLoader], and passes the
/// exact file path to Android Media3 export.
class CustomFontStore {
  CustomFontStore._();
  static const _prefsKey = 'trimqa_custom_fonts_v1';
  static final Set<String> _loaded = {};

  static Future<List<CustomFontEntry>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final valid = <CustomFontEntry>[];
      for (final item in decoded) {
        final e = CustomFontEntry.fromJson(item);
        if (e != null && File(e.path).existsSync()) {
          valid.add(e);
          await _register(e);
        }
      }
      return valid;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _register(CustomFontEntry entry) async {
    if (_loaded.contains(entry.family)) return;
    try {
      final bytes = await File(entry.path).readAsBytes();
      final loader = FontLoader(entry.family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      _loaded.add(entry.family);
    } catch (_) {}
  }

  static Future<CustomFontEntry?> pickAndImport() async {
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['ttf', 'otf'],
    );
    final file = res.firstOrNull;
    if (file?.path == null) return null;
    final src = File(file!.path!);
    final ext = file.extension?.toLowerCase() == 'otf' ? 'otf' : 'ttf';
    final rawName = file.name.replaceAll(RegExp(r'\.(ttf|otf)$', caseSensitive: false), '');
    final family = rawName.replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'), '').trim();
    final safeName = family.isEmpty ? 'CustomFont_${DateTime.now().millisecondsSinceEpoch}' : family;
    final supportDir = await getApplicationSupportDirectory();
    final fontDir = Directory('${supportDir.path}/custom_fonts');
    if (!fontDir.existsSync()) fontDir.createSync(recursive: true);
    final dest = File('${fontDir.path}/${safeName.replaceAll(' ', '_')}.$ext');
    await src.copy(dest.path);

    final entry = CustomFontEntry(family: safeName, path: dest.path);
    await _register(entry);
    final existing = await load();
    final next = [
      entry,
      ...existing.where((e) => e.family != entry.family),
    ];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(next.map((e) => e.toJson()).toList()));
    return entry;
  }
}
