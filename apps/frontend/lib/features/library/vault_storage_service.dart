import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/models/vault_item.dart';

class VaultStorageService {
  String _folderKey(String? userId, String? projectId) =>
      '180_vault_folders_${userId ?? 'global'}_${projectId ?? 'global'}_v3';
  String _itemsKey(String? userId, String? projectId) =>
      '180_vault_items_${userId ?? 'global'}_${projectId ?? 'global'}_v3';

  String _folderLegacyKey(String? userId, String? projectId) =>
      '180_vault_folders_${userId ?? 'global'}_${projectId ?? 'global'}_v2';
  String _itemsLegacyKey(String? userId, String? projectId) =>
      '180_vault_items_${userId ?? 'global'}_${projectId ?? 'global'}_v2';

  static const _legacyMockFolderIds = {'folder-reels', 'folder-hooks', 'folder-broll'};
  static const _legacyMockItemIds = {'item-hook-1', 'item-hashtag-1', 'item-script-1'};

  String? _findMigratedValue(SharedPreferences prefs, String prefix, String projectSuffix) {
    for (final k in prefs.getKeys()) {
      if (k.startsWith(prefix) && k.endsWith(projectSuffix)) {
        final v = prefs.getString(k);
        if (v != null && v.isNotEmpty) return v;
      }
    }
    return null;
  }

  Future<List<VaultFolder>> loadFolders({String? userId, String? projectId}) async {
    final prefs = await SharedPreferences.getInstance();
    var raw = prefs.getString(_folderKey(userId, projectId));
    if (raw == null || raw.isEmpty) {
      raw = prefs.getString(_folderLegacyKey(userId, projectId));
    }
    if (raw == null || raw.isEmpty) {
      final p = projectId ?? 'global';
      raw = _findMigratedValue(prefs, '180_vault_folders_', '_${p}_v3') ??
          _findMigratedValue(prefs, '180_vault_folders_', '_${p}_v2');
    }
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return list
            .map((e) => VaultFolder.fromJson((e as Map).cast<String, dynamic>()))
            .where((f) => !_legacyMockFolderIds.contains(f.id))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> saveFolders(List<VaultFolder> folders, {String? userId, String? projectId}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(folders.map((f) => f.toJson()).toList());
    await prefs.setString(_folderKey(userId, projectId), raw);
  }

  Future<List<VaultItem>> loadItems({String? userId, String? projectId}) async {
    final prefs = await SharedPreferences.getInstance();
    var raw = prefs.getString(_itemsKey(userId, projectId));
    if (raw == null || raw.isEmpty) {
      raw = prefs.getString(_itemsLegacyKey(userId, projectId));
    }
    if (raw == null || raw.isEmpty) {
      final p = projectId ?? 'global';
      raw = _findMigratedValue(prefs, '180_vault_items_', '_${p}_v3') ??
          _findMigratedValue(prefs, '180_vault_items_', '_${p}_v2');
    }
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return list
            .map((e) => VaultItem.fromJson((e as Map).cast<String, dynamic>()))
            .where((i) =>
                !_legacyMockItemIds.contains(i.id) &&
                !_legacyMockFolderIds.contains(i.folderId))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> saveItems(List<VaultItem> items, {String? userId, String? projectId}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(items.map((i) => i.toJson()).toList());
    await prefs.setString(_itemsKey(userId, projectId), raw);
  }
}

