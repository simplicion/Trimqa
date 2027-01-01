import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/providers.dart';
import '../../core/util/json.dart';
import '../../data/models/vault_item.dart';
import '../auth/auth_provider.dart';
import '../projects/project_provider.dart';

final librarySyncProvider = Provider<LibrarySync>((ref) => LibrarySync(ref));

bool isSystemRequiredAssetsFolder(VaultFolder f) =>
    f.isProtected ||
    f.kind == 'required_assets' ||
    f.id.startsWith('req_') ||
    f.name.trim().toLowerCase() == 'required assets';

/// Keeps the library's metadata (folders, clip names, take order, calendar-piece links, notes) in the database while
/// the media files stay on this phone. Pushes go through the offline outbox; pulls merge into the local cache.
/// The library keeps working offline: a failed sync leaves the local copy untouched and is retried next time.
class LibrarySync {
  LibrarySync(this._ref);
  final Ref _ref;
  static const _deviceKey = 'studio_library_device_id';
  String? _deviceId;

  String? get _projectId => _ref.read(activeProjectProvider).valueOrNull?.id;

  bool _canSyncWithProject(String? projectId) {
    final uid = _ref.read(sessionProvider).valueOrNull?.user.id;
    // Strict project isolation: when signed in, never issue an unscoped /library/sync call without projectId.
    if (uid != null && (projectId == null || projectId.trim().isEmpty)) {
      return false;
    }
    return true;
  }

  /// Stable id of this install: other devices know a clip's file is not on them.
  Future<String> deviceId() async {
    if (_deviceId != null) return _deviceId!;
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceKey);
    if (id == null) {
      id = const Uuid().v4();
      await prefs.setString(_deviceKey, id);
    }
    return _deviceId = id;
  }

  Future<void> push({
    String? projectId,
    List<VaultFolder> folders = const [],
    List<VaultItem> items = const [],
    List<String> deletedFolderIds = const [],
    List<String> deletedItemIds = const [],
  }) async {
    final effectiveProjectId = projectId ?? _projectId;
    if (!_canSyncWithProject(effectiveProjectId)) return;
    // Never push protected system folders (e.g. Required Assets) across devices/projects; server owns them.
    final safeFolders = folders.where((f) => !isSystemRequiredAssetsFolder(f)).toList();
    final safeDeletedFolders = deletedFolderIds.where((id) => !id.startsWith('req_')).toList();
    if (safeFolders.isEmpty && items.isEmpty && safeDeletedFolders.isEmpty && deletedItemIds.isEmpty) return;
    try {
      await _ref.read(socialApiProvider).pushStudioLibrary({
        if (effectiveProjectId != null && effectiveProjectId.isNotEmpty) 'projectId': effectiveProjectId,
        'deviceId': await deviceId(),
        'folders': [for (final f in safeFolders) f.toJson()],
        'items': [for (final i in items) i.toJson()],
        'deletedFolderIds': safeDeletedFolders,
        'deletedItemIds': deletedItemIds,
      });
    } catch (e) {
      // Network failures are already queued by the outbox; anything else is retried with the next change.
      debugPrint('[LibrarySync] push failed: $e');
    }
  }

  /// Awaited push used before cloud multipart upload so newly created local folders exist on the server.
  Future<void> pushStrict({
    String? projectId,
    List<VaultFolder> folders = const [],
    List<VaultItem> items = const [],
  }) async {
    final effectiveProjectId = projectId ?? _projectId;
    if (!_canSyncWithProject(effectiveProjectId)) return;
    final safeFolders = folders.where((f) => !isSystemRequiredAssetsFolder(f)).toList();
    if (safeFolders.isEmpty && items.isEmpty) return;
    await _ref.read(socialApiProvider).pushStudioLibrary({
      if (effectiveProjectId != null && effectiveProjectId.isNotEmpty) 'projectId': effectiveProjectId,
      'deviceId': await deviceId(),
      'folders': [for (final f in safeFolders) f.toJson()],
      'items': [for (final i in items) i.toJson()],
      'deletedFolderIds': const <String>[],
      'deletedItemIds': const <String>[],
    });
  }

  /// Server rows for this project, or null when offline / unreachable / project unresolved.
  Future<({List<Json> folders, List<Json> items, Json? storage})?> pull({String? projectId}) async {
    if (!_ref.read(outboxProvider).online) return null;
    final effectiveProjectId = projectId ?? _projectId;
    if (!_canSyncWithProject(effectiveProjectId)) return null;
    try {
      return await _ref.read(socialApiProvider).pullStudioLibrary(projectId: effectiveProjectId);
    } catch (e) {
      debugPrint('[LibrarySync] pull failed: $e');
      return null;
    }
  }

  /// Merges server items into [local]: newer server metadata wins, but a file path is only kept for clips recorded on
  /// this phone. Server deletions are applied. Local items the server has never seen are pushed.
  Future<List<VaultItem>> mergeItems(
    List<VaultItem> local,
    List<Json> server, {
    String? projectId,
    bool pushUnsynced = true,
  }) async {
    final me = await deviceId();
    final byId = {for (final i in local) i.id: i};
    final seen = <String>{};
    for (final row in server) {
      final id = jStrOr(row['id'], '');
      if (id.isEmpty) continue;
      seen.add(id);
      if (row['deletedAt'] != null) {
        byId.remove(id);
        continue;
      }
      final mine = jStr(row['deviceId']) == me;
      final remote = VaultItem.fromJson({...row, if (!mine) 'localPath': null});
      final existing = byId[id];
      final serverProgressed = existing != null &&
          (existing.isUploading || existing.isCompressing) &&
          (remote.isCloudReady || remote.isFailed || remote.isCompressing);
      if (existing == null) {
        byId[id] = remote;
      } else if (serverProgressed || remote.updatedAt.isAfter(existing.updatedAt)) {
        byId[id] = remote.copyWith(localPath: existing.localPath);
      }
    }
    final unsynced = local.where((i) => !seen.contains(i.id) && !i.isExplicitLocalOnlyDraft).toList();
    if (pushUnsynced && unsynced.isNotEmpty) {
      await push(projectId: projectId, items: unsynced);
    }
    return byId.values.toList();
  }

  Future<List<VaultFolder>> mergeFolders(
    List<VaultFolder> local,
    List<Json> server, {
    String? projectId,
    bool pushUnsynced = true,
  }) async {
    final serverReqIds = <String>{};
    for (final row in server) {
      if (row['deletedAt'] != null) continue;
      final f = VaultFolder.fromJson(row);
      if (isSystemRequiredAssetsFolder(f)) {
        serverReqIds.add(f.id);
      }
    }

    final byId = <String, VaultFolder>{};
    for (final f in local) {
      // Drop stale or foreign Required Assets placeholders whenever server returned the canonical one for this project.
      if (serverReqIds.isNotEmpty && isSystemRequiredAssetsFolder(f) && !serverReqIds.contains(f.id)) {
        continue;
      }
      byId[f.id] = f;
    }

    final seen = <String>{};
    for (final row in server) {
      final id = jStrOr(row['id'], '');
      if (id.isEmpty) continue;
      seen.add(id);
      if (row['deletedAt'] != null) {
        byId.remove(id);
        continue;
      }
      final remote = VaultFolder.fromJson(row);
      final existing = byId[id];
      if (existing == null || remote.updatedAt.isAfter(existing.updatedAt)) byId[id] = remote;
    }

    // Enforce at most one system Required Assets folder even offline.
    var seenRequiredAssets = false;
    final deduped = <VaultFolder>[];
    for (final f in byId.values) {
      if (isSystemRequiredAssetsFolder(f)) {
        if (seenRequiredAssets && !serverReqIds.contains(f.id)) continue;
        if (seenRequiredAssets) continue;
        seenRequiredAssets = true;
      }
      deduped.add(f);
    }

    final unsynced = local.where((f) => !seen.contains(f.id) && !isSystemRequiredAssetsFolder(f)).toList();
    if (pushUnsynced && unsynced.isNotEmpty) {
      await push(projectId: projectId, folders: unsynced);
    }
    return deduped;
  }
}
