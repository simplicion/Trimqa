import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/models/vault_item.dart';

class VaultStorageService {
  /// Copies any transient picker/temp/downloaded media file into durable app storage
  /// (`<appDocuments>/trimqa_library/<folderId|root>/<id>_<name>`) so files stay intact locally
  /// without cloud storage or OS cache eviction.
  Future<({String path, int sizeBytes})> persistLocalMediaFile({
    required String sourcePath,
    required String itemId,
    String? folderId,
    String? preferredFilename,
  }) async {
    final src = File(sourcePath);
    if (!await src.exists()) {
      throw FileSystemException('Source file does not exist', sourcePath);
    }
    final docs = await getApplicationDocumentsDirectory();
    final folderSeg = (folderId ?? 'root').replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final dir = Directory('${docs.path}/trimqa_library/$folderSeg');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final rawName = (preferredFilename ?? sourcePath.split(RegExp(r'[/\\]')).last).trim();
    final safeName = rawName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final cleanName = safeName.isEmpty ? 'media.mp4' : safeName;
    final dest = File('${dir.path}/${itemId}_$cleanName');
    if (src.absolute.path != dest.absolute.path) {
      await src.copy(dest.path);
    }
    final sizeBytes = await dest.length();
    return (path: dest.path, sizeBytes: sizeBytes);
  }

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

  Future<List<VaultFolder>> loadFolders({String? userId, String? projectId}) async {
    final prefs = await SharedPreferences.getInstance();
    var raw = prefs.getString(_folderKey(userId, projectId));
    if (raw == null || raw.isEmpty) {
      raw = prefs.getString(_folderLegacyKey(userId, projectId));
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

