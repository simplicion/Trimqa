import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/config/app_config.dart';
import '../../core/media/video_thumbnails.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/social_api_client.dart';
import '../../core/providers.dart';
import '../../core/services/active_tasks_service.dart';
import '../../core/services/media_upload_service.dart';
import '../../core/storage/clip_store.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import '../auth/auth_provider.dart';
import '../projects/project_provider.dart';
import 'device_url_media_extractor.dart';
import 'library_sync.dart';
import 'vault_storage_service.dart';

final vaultStorageServiceProvider = Provider<VaultStorageService>((ref) => VaultStorageService());
final clipStoreProvider = Provider<ClipStore>((ref) => ClipStore());

final activeFolderIdProvider = StateProvider<String?>((ref) => null);
final vaultSearchQueryProvider = StateProvider<String>((ref) => '');
final vaultTypeFilterProvider = StateProvider<String>((ref) => 'all');
final serverLibraryStorageProvider = StateProvider<LibraryStorageUsage?>((ref) => null);
final libraryUploadProgressProvider = StateProvider<Map<String, double>>((ref) => const {});

/// Effective 2 GB per-account cloud storage meter (server truth when online, local estimate fallback offline).
final libraryStorageUsageProvider = Provider<LibraryStorageUsage>((ref) {
  final server = ref.watch(serverLibraryStorageProvider);
  if (server != null) return server;
  final items = ref.watch(vaultItemsProvider).valueOrNull ?? const <VaultItem>[];
  var used = 0;
  var count = 0;
  for (final it in items) {
    if (it.r2Key != null && it.r2Key!.isNotEmpty) {
      used += it.fileSizeBytes;
      count++;
    }
  }
  const quota = 2147483648;
  return LibraryStorageUsage(
    quotaBytes: quota,
    usedBytes: used,
    remainingBytes: (quota - used).clamp(0, quota),
    assetCount: count,
  );
});

final vaultFoldersProvider =
    AsyncNotifierProvider<VaultFoldersNotifier, List<VaultFolder>>(VaultFoldersNotifier.new);

class VaultFoldersNotifier extends AsyncNotifier<List<VaultFolder>> {
  int _syncGen = 0;
  bool _disposed = false;

  VaultStorageService get _storage => ref.read(vaultStorageServiceProvider);
  String? get _userId => ref.watch(sessionProvider).valueOrNull?.user.id;
  String? get _projectId => ref.watch(activeProjectProvider).valueOrNull?.id;
  String? get _currentUserId => ref.read(sessionProvider).valueOrNull?.user.id;
  String? get _currentProjectId => ref.read(activeProjectProvider).valueOrNull?.id;

  LibrarySync get _sync => ref.read(librarySyncProvider);

  @override
  Future<List<VaultFolder>> build() async {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _syncGen++;
    });
    final gen = ++_syncGen;
    final uid = _userId;
    final pid = _projectId;
    final storage = _storage;
    final sync = _sync;
    final activeFolderCtrl = ref.read(activeFolderIdProvider.notifier);

    ref.listen<AsyncValue<dynamic>>(activeProjectProvider, (prev, next) {
      if (prev?.valueOrNull?.id != next.valueOrNull?.id) {
        activeFolderCtrl.state = null;
      }
    });
    // Signed-in users must have an active project resolved before loading/syncing Library folders.
    // This prevents the async Project-ID race from pulling all projects or leaking P1 folders into P2.
    if (uid != null && pid == null) {
      return const <VaultFolder>[];
    }
    final local = _dedupeRequiredFolders(
      await storage.loadFolders(userId: uid, projectId: pid),
    );
    if (_disposed || gen != _syncGen) return local;
    // Return local folders immediately so Library opens in 0ms offline or on slow networks,
    // while reconciling server changes asynchronously in the background.
    unawaited(_syncInBackground(
      local,
      gen: gen,
      storage: storage,
      sync: sync,
      userId: uid,
      projectId: pid,
    ));
    return local;
  }

  List<VaultFolder> _dedupeRequiredFolders(List<VaultFolder> input) {
    var seenReq = false;
    final out = <VaultFolder>[];
    for (final f in input) {
      if (isSystemRequiredAssetsFolder(f)) {
        if (seenReq) continue;
        seenReq = true;
      }
      out.add(f);
    }
    return out;
  }

  Future<void> refreshFromServer() async {
    final uid = _currentUserId;
    final pid = _currentProjectId;
    if (uid != null && pid == null) return;
    await _syncInBackground(
      state.valueOrNull ?? const <VaultFolder>[],
      gen: _syncGen,
      storage: _storage,
      sync: _sync,
      userId: uid,
      projectId: pid,
    );
  }

  Future<void> _syncInBackground(
    List<VaultFolder> baseline, {
    required int gen,
    required VaultStorageService storage,
    required LibrarySync sync,
    required String? userId,
    required String? projectId,
  }) async {
    if (userId != null && projectId == null) return;
    try {
      final server = await sync.pull(projectId: projectId);
      if (server == null || _disposed || gen != _syncGen) return;
      final current = state.valueOrNull ?? baseline;
      final merged = await sync.mergeFolders(
        current,
        server.folders,
        projectId: projectId,
      );
      if (_disposed || gen != _syncGen) return;
      await storage.saveFolders(merged, userId: userId, projectId: projectId);
      if (_disposed || gen != _syncGen) return;
      state = AsyncData(merged);
    } catch (_) {
      // Offline / race cancellation leaves current project state intact cleanly.
    }
  }

  static String normalizeFolderName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Folder';
    return trimmed.length <= 64 ? trimmed : trimmed.substring(0, 64).trimRight();
  }

  Future<List<VaultFolder>> _safeCurrent() async {
    final cached = state.valueOrNull;
    if (cached != null) return cached;
    try {
      return await future.timeout(const Duration(milliseconds: 250));
    } catch (_) {
      return state.valueOrNull ?? const <VaultFolder>[];
    }
  }

  Future<VaultFolder> createFolder({
    required String name,
    int colorValue = 0xFF18181B,
    String? parentId,
  }) async {
    final uid = _currentUserId;
    final pid = _currentProjectId;
    final normalizedName = normalizeFolderName(name);
    if (normalizedName.toLowerCase() == 'required assets') {
      throw ApiException(
        kind: ApiErrorKind.conflict,
        statusCode: 409,
        code: 'PROTECTED_FOLDER',
        message: '"Required Assets" is a reserved system folder.',
      );
    }
    final current = await _safeCurrent();
    final newFolder = VaultFolder(
      id: const Uuid().v4(),
      name: normalizedName,
      colorValue: colorValue,
      parentId: parentId,
    );
    final updated = [...current, newFolder];
    state = AsyncData(updated);
    await _storage.saveFolders(updated, userId: uid, projectId: pid);
    _sync.push(projectId: pid, folders: [newFolder]);
    return newFolder;
  }

  Future<void> renameFolder(String id, String newName, {int? colorValue}) async {
    final current = await _safeCurrent();
    final target = current.where((f) => f.id == id).firstOrNull;
    if (target != null && target.isProtected) {
      throw ApiException(
        kind: ApiErrorKind.conflict,
        statusCode: 409,
        code: 'PROTECTED_FOLDER',
        message: '${target.name} cannot be renamed.',
      );
    }
    final cleanName = normalizeFolderName(newName);
    final updated = current.map((f) {
      if (f.id == id) {
        return f.copyWith(
          name: cleanName,
          colorValue: colorValue ?? f.colorValue,
        );
      }
      return f;
    }).toList();
    final uid = _currentUserId;
    final pid = _currentProjectId;
    state = AsyncData(updated);
    await _storage.saveFolders(updated, userId: uid, projectId: pid);
    _sync.push(projectId: pid, folders: updated.where((f) => f.id == id).toList());
  }

  Future<void> deleteFolder(String id) async {
    await deleteFolders([id]);
  }

  /// Removes multiple folders, their direct children, and all items inside them in a single persistence pass.
  Future<void> deleteFolders(Iterable<String> ids) async {
    final targetIds = ids.toSet();
    if (targetIds.isEmpty) return;
    final current = await _safeCurrent();
    final protectedTarget = current.where((f) => targetIds.contains(f.id) && f.isProtected).firstOrNull;
    if (protectedTarget != null) {
      throw ApiException(
        kind: ApiErrorKind.conflict,
        statusCode: 409,
        code: 'PROTECTED_FOLDER',
        message: '"${protectedTarget.name}" is a protected system folder and cannot be deleted.',
      );
    }
    final allRemovedIds = <String>{
      for (final f in current)
        if ((targetIds.contains(f.id) || (f.parentId != null && targetIds.contains(f.parentId))) && !f.isProtected) f.id,
    };
    if (allRemovedIds.isEmpty) return;

    final currentItems = ref.read(vaultItemsProvider).valueOrNull ?? const <VaultItem>[];
    final lockedInside = currentItems
        .where((it) => it.folderId != null && allRemovedIds.contains(it.folderId) && it.isProtected)
        .firstOrNull;
    if (lockedInside != null) {
      throw ApiException(
        kind: ApiErrorKind.conflict,
        statusCode: 409,
        code: 'ASSET_IN_USE',
        message:
            '"${lockedInside.name}" is used by ${lockedInside.protectedReason ?? "a template or editing style"}. Delete that template/style first.',
      );
    }

    final uid = _currentUserId;
    final pid = _currentProjectId;
    final updated = current.where((f) => !allRemovedIds.contains(f.id)).toList();
    state = AsyncData(updated);
    await _storage.saveFolders(updated, userId: uid, projectId: pid);
    _sync.push(projectId: pid, deletedFolderIds: allRemovedIds.toList());

    await ref.read(vaultItemsProvider.notifier).deleteItemsInFolders(allRemovedIds);

    final activeId = ref.read(activeFolderIdProvider);
    if (activeId != null && allRemovedIds.contains(activeId)) {
      ref.read(activeFolderIdProvider.notifier).state = null;
    }
  }
}

final vaultItemsProvider =
    AsyncNotifierProvider<VaultItemsNotifier, List<VaultItem>>(VaultItemsNotifier.new);

class VaultItemsNotifier extends AsyncNotifier<List<VaultItem>> {
  static final Map<String, Future<VaultItem>> _inFlightCloudUploads = <String, Future<VaultItem>>{};
  static final Map<String, Future<VaultItem>> _inFlightFileSignatures = <String, Future<VaultItem>>{};

  static Future<VaultItem>? activeUploadFor(String assetId) => _inFlightCloudUploads[assetId];

  /// Resolves when a Library asset (currently uploading, URL-importing, or compressing)
  /// has a usable cloud key (`r2Key` + `r2Url`) for backend rendering, without blocking UI selection.
  Future<VaultItem> waitUntilCloudKeyReady(String assetId) async {
    final active = _inFlightCloudUploads[assetId];
    if (active != null) {
      final res = await active;
      if ((res.r2Key?.isNotEmpty ?? false) && (res.r2Url?.isNotEmpty ?? false)) {
        return res;
      }
    }
    final deadline = DateTime.now().add(const Duration(minutes: 10));
    while (DateTime.now().isBefore(deadline)) {
      final list = state.valueOrNull ?? const <VaultItem>[];
      final found = list.where((e) => e.id == assetId).firstOrNull;
      if (found != null) {
        if (found.isFailed) {
          throw Exception(found.compressionError ?? '"${found.name}" failed media processing.');
        }
        if ((found.r2Key?.isNotEmpty ?? false) && (found.r2Url?.isNotEmpty ?? false)) {
          return found;
        }
      }
      await Future.delayed(const Duration(seconds: 3));
      await refreshFromServer().catchError((_) {});
    }
    throw Exception('Timed out waiting for "$assetId" cloud upload.');
  }

  int _syncGen = 0;
  bool _disposed = false;

  VaultStorageService get _storage => ref.read(vaultStorageServiceProvider);
  String? get _userId => ref.watch(sessionProvider.select((s) => s.valueOrNull?.user.id));
  String? get _projectId => ref.watch(activeProjectProvider.select((p) => p.valueOrNull?.id));
  String? get _currentUserId => ref.read(sessionProvider).valueOrNull?.user.id;
  String? get _currentProjectId => ref.read(activeProjectProvider).valueOrNull?.id;

  LibrarySync get _sync => ref.read(librarySyncProvider);

  @override
  Future<List<VaultItem>> build() async {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _syncGen++;
    });
    final gen = ++_syncGen;
    final uid = _userId;
    final pid = _projectId;
    final storage = _storage;
    final sync = _sync;
    final store = ref.read(clipStoreProvider);
    final serverStorageNotifier = ref.read(serverLibraryStorageProvider.notifier);
    final tasksNotifier = ref.read(activeTasksProvider.notifier);

    if (uid != null && pid == null) {
      return const <VaultItem>[];
    }
    final items = await _rescueCachedTakes(
      await storage.loadItems(userId: uid, projectId: pid),
      userId: uid,
      projectId: pid,
      store: store,
      storage: storage,
    );
    if (_disposed || gen != _syncGen) return items;
    final reconciled = await _reconcilePersistedNativeUploads(items, uid, pid, storage: storage);
    if (_disposed || gen != _syncGen) return reconciled;
    final withBgUrlImports = await _reconcileCompletedBackgroundUrlDownloads(
      reconciled,
      uid,
      pid,
      storage: storage,
    );
    if (_disposed || gen != _syncGen) return withBgUrlImports;
    unawaited(_syncInBackground(
      withBgUrlImports,
      gen: gen,
      storage: storage,
      sync: sync,
      serverStorageNotifier: serverStorageNotifier,
      tasksNotifier: tasksNotifier,
      userId: uid,
      projectId: pid,
    ));
    return withBgUrlImports;
  }

  Future<List<VaultItem>> _reconcilePersistedNativeUploads(
    List<VaultItem> items,
    String? uid,
    String? pid, {
    VaultStorageService? storage,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return items;
    var changed = false;
    final out = <VaultItem>[];
    for (final it in items) {
      if (it.compressionStatus != 'uploading') {
        out.add(it);
        continue;
      }
      final snap = await MediaUploadBridge.getNativeSnapshot(it.id);
      if (snap == null) {
        out.add(it);
        continue;
      }
      if (snap.status == 'completed') {
        changed = true;
        out.add(it.copyWith(compressionStatus: 'queued'));
      } else if (snap.status == 'failed' || snap.status == 'cancelled') {
        changed = true;
        out.add(it.copyWith(
          compressionStatus: 'failed',
          compressionError: snap.error ?? 'Upload interrupted.',
        ));
      } else {
        out.add(it);
      }
    }
    if (changed) {
      await (storage ?? _storage).saveItems(out, userId: uid, projectId: pid);
    }
    return out;
  }

  /// Imports items finished by Android's `LibraryUrlDownloadService` while Trimqa was backgrounded or killed.
  Future<void> ingestBackgroundUrlDownloads() async {
    final uid = _currentUserId;
    final pid = _currentProjectId;
    final current = state.valueOrNull ?? await _storage.loadItems(userId: uid, projectId: pid);
    final updated = await _reconcileCompletedBackgroundUrlDownloads(current, uid, pid, storage: _storage);
    if (!_disposed && updated.length != current.length) {
      state = AsyncData(updated);
    }
  }

  Future<List<VaultItem>> _reconcileCompletedBackgroundUrlDownloads(
    List<VaultItem> items,
    String? uid,
    String? pid, {
    VaultStorageService? storage,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return items;
    List<dynamic>? completedRaw;
    try {
      const ch = MethodChannel('com.workspace180.socialmanager/device');
      completedRaw = await ch.invokeListMethod<dynamic>('consumeCompletedBackgroundUrlImports', {
        'userId': uid,
        'projectId': pid,
      });
    } on MissingPluginException {
      return items;
    } catch (_) {
      return items;
    }
    if (completedRaw == null || completedRaw.isEmpty) return items;

    final existingIds = items.map((e) => e.id).toSet();
    final appended = <VaultItem>[];
    for (final entry in completedRaw) {
      if (entry is! Map) continue;
      final m = Map<String, dynamic>.from(entry);
      final id = m['id']?.toString() ?? '';
      if (id.isEmpty || existingIds.contains(id)) continue;
      existingIds.add(id);
      final typeStr = m['type']?.toString() ?? 'video';
      final localPath = m['localPath']?.toString();
      if (typeStr == 'video' && localPath != null && localPath.isNotEmpty) {
        try {
          await VideoThumbnails.frameFor(localPath);
        } catch (_) {}
      }
      appended.add(
        VaultItem(
          id: id,
          folderId: m['folderId']?.toString(),
          name: m['name']?.toString() ?? 'Imported Media',
          type: VaultItemType.fromString(typeStr),
          localPath: localPath,
          mimeType: m['mimeType']?.toString(),
          fileSizeBytes: (m['fileSizeBytes'] as num?)?.toInt() ?? 0,
          durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
          compressionStatus: 'none',
          tags: (m['tags'] as List?)?.map((e) => e.toString()).toList() ?? const ['url-import', 'local-only'],
        ),
      );
    }
    if (appended.isEmpty) return items;
    final out = [...appended, ...items];
    await (storage ?? _storage).saveItems(out, userId: uid, projectId: pid);
    return out;
  }

  Future<void> _syncInBackground(
    List<VaultItem> baseline, {
    required int gen,
    required VaultStorageService storage,
    required LibrarySync sync,
    required StateController<LibraryStorageUsage?> serverStorageNotifier,
    required ActiveTasksNotifier tasksNotifier,
    required String? userId,
    required String? projectId,
  }) async {
    if (userId != null && projectId == null) return;
    try {
      final server = await sync.pull(projectId: projectId);
      if (server == null || _disposed || gen != _syncGen) return;
      if (server.storage != null) {
        serverStorageNotifier.state = LibraryStorageUsage.fromJson(server.storage!);
      }
      final current = state.valueOrNull ?? baseline;
      final merged = await sync.mergeItems(current, server.items, projectId: projectId);
      if (_disposed || gen != _syncGen) return;
      for (final it in merged) {
        if (it.isProcessedReady) {
          tasksNotifier.dismiss('lib_process:${it.id}');
        } else if (it.isFailed) {
          tasksNotifier.fail('lib_process:${it.id}', it.compressionError ?? 'Processing failed');
        }
      }
      await storage.saveItems(merged, userId: userId, projectId: projectId);
      if (_disposed || gen != _syncGen) return;
      state = AsyncData(merged);
    } catch (_) {
      // Offline / race cancellation leaves current project state intact cleanly.
    }
  }

  Future<void> refreshFromServer() async {
    final uid = _currentUserId;
    final pid = _currentProjectId;
    if (uid != null && pid == null) return;
    final baseline = state.valueOrNull ?? const <VaultItem>[];
    await _syncInBackground(
      baseline,
      gen: _syncGen,
      storage: _storage,
      sync: _sync,
      serverStorageNotifier: ref.read(serverLibraryStorageProvider.notifier),
      tasksNotifier: ref.read(activeTasksProvider.notifier),
      userId: uid,
      projectId: pid,
    );
  }

  /// One-time move of takes recorded before clips were stored durably (they pointed into the OS cache).
  Future<List<VaultItem>> _rescueCachedTakes(
    List<VaultItem> items, {
    required String? userId,
    required String? projectId,
    ClipStore? store,
    VaultStorageService? storage,
  }) async {
    var changed = false;
    final ClipStore clipStore = store ?? ref.read(clipStoreProvider);
    final out = <VaultItem>[];
    for (final it in items) {
      String? moved;
      try {
        moved = await clipStore.rescueIfTemporary(it.localPath, projectId: projectId);
      } catch (_) {
        moved = null; // Left in place; the next load retries.
      }
      if (moved != null) changed = true;
      out.add(moved == null ? it : it.copyWith(localPath: moved));
    }
    if (changed) await (storage ?? _storage).saveItems(out, userId: userId, projectId: projectId);
    return out;
  }

  Future<List<VaultItem>> _safeCurrent() async {
    final cached = state.valueOrNull;
    if (cached != null) return cached;
    try {
      return await future.timeout(const Duration(milliseconds: 250));
    } catch (_) {
      return state.valueOrNull ?? const <VaultItem>[];
    }
  }

  Future<VaultItem> addItem({
    String? folderId,
    required String name,
    required VaultItemType type,
    String? localPath,
    String? r2Key,
    String? r2Url,
    String? mimeType,
    String compressionStatus = 'none',
    int fileSizeBytes = 0,
    int durationMs = 0,
    String? noteContent,
    VaultNoteCategory noteCategory = VaultNoteCategory.general,
    List<String> tags = const [],
    String? pieceId,
    int? takeIndex,
    bool syncToCloud = true,
  }) async {
    final current = await _safeCurrent();
    final resolvedTags = syncToCloud
        ? tags
        : <String>{...tags, 'local-only'}.toList();
    final newItem = VaultItem(
      id: const Uuid().v4(),
      folderId: folderId,
      name: name.trim(),
      type: type,
      localPath: localPath,
      r2Key: r2Key,
      r2Url: r2Url,
      mimeType: mimeType,
      compressionStatus: compressionStatus,
      fileSizeBytes: fileSizeBytes,
      durationMs: durationMs,
      noteContent: noteContent,
      noteCategory: noteCategory,
      tags: resolvedTags,
      pieceId: pieceId,
      takeIndex: takeIndex,
    );
    final uid = _currentUserId;
    final pid = _currentProjectId;
    final updated = [newItem, ...current];
    state = AsyncData(updated);
    await _storage.saveItems(updated, userId: uid, projectId: pid);
    if (syncToCloud) {
      _sync.push(projectId: pid, items: [newItem]);
    }
    return newItem;
  }

  /// Reserves 2 GB cloud quota on the server and uploads the local file in chunks
  /// using Android Foreground Service so screen lock or app close does not cancel it.
  /// The backend compression worker compresses the file and frees raw R2 storage afterward.
  Future<VaultItem> addAndUploadCloudFile({
    String? folderId,
    required String filename,
    required VaultItemType type,
    required String localPath,
    required int sizeBytes,
    String? mimeType,
    int durationMs = 0,
    List<String> tags = const [],
  }) async {
    final cleanName = filename.trim();
    final uid = _currentUserId;
    final pid = _currentProjectId;
    final sigKey = '${pid ?? 'global'}:${folderId ?? 'root'}:${cleanName.toLowerCase()}:$sizeBytes';
    final existingInFlight = _inFlightFileSignatures[sigKey];
    if (existingInFlight != null) {
      return existingInFlight;
    }

    final existingItems = state.valueOrNull ?? const <VaultItem>[];
    final duplicate = existingItems.where((it) {
      if (it.folderId != folderId) return false;
      if (it.name.trim().toLowerCase() != cleanName.toLowerCase()) return false;
      final effectiveRaw = it.rawSizeBytes > 0 ? it.rawSizeBytes : it.fileSizeBytes;
      final sizeMatches = effectiveRaw == sizeBytes || (it.localPath != null && it.localPath == localPath);
      if (!sizeMatches) return false;
      return it.compressionStatus == 'uploading' ||
          it.compressionStatus == 'media_queued' ||
          it.compressionStatus == 'queued' ||
          it.compressionStatus == 'compressing' ||
          it.compressionStatus == 'ready';
    }).firstOrNull;
    if (duplicate != null) {
      return duplicate;
    }

    final socialApi = ref.read(socialApiProvider);
    final apiClient = ref.read(apiClientProvider);
    final assetId = 'lib_${const Uuid().v4().replaceAll('-', '').substring(0, 20)}';

    final startRes = await socialApi.startLibraryMultipartUpload({
      'assetId': assetId,
      'projectId': ?pid,
      'folderId': ?folderId,
      'name': cleanName,
      'filename': cleanName,
      'mimeType': ?mimeType,
      'sizeBytes': sizeBytes,
      'durationMs': durationMs,
      'deviceId': await _sync.deviceId(),
    });

    if (startRes['storage'] is Map) {
      ref.read(serverLibraryStorageProvider.notifier).state =
          LibraryStorageUsage.fromJson(Map<String, dynamic>.from(startRes['storage'] as Map));
    }

    final key = startRes['key']?.toString() ?? '';
    final uploadId = startRes['uploadId']?.toString() ?? '';
    final partSize = (startRes['partSizeBytes'] as num?)?.toInt() ?? (8 * 1024 * 1024);
    final rawParts = (startRes['parts'] as List?)?.whereType<Map>().toList() ?? const [];

    final uploadingItem = VaultItem(
      id: assetId,
      folderId: folderId,
      name: cleanName,
      type: type,
      localPath: localPath,
      r2Key: key,
      mimeType: mimeType,
      compressionStatus: 'uploading',
      fileSizeBytes: sizeBytes,
      rawSizeBytes: sizeBytes,
      durationMs: durationMs,
      tags: tags,
    );
    final current = await _safeCurrent();
    final withNew = [uploadingItem, ...current.where((i) => i.id != assetId)];
    state = AsyncData(withNew);
    await _storage.saveItems(withNew, userId: uid, projectId: pid);

    void setProgress(double frac) {
      ref.read(libraryUploadProgressProvider.notifier).update((m) => {...m, assetId: frac.clamp(0.0, 1.0)});
      ref.read(activeTasksProvider.notifier).upsert(
            ActiveTaskItem(
              id: 'lib_upload:$assetId',
              kind: 'library_upload',
              projectId: pid,
              title: 'Library: ${filename.trim()}',
              stage: 'Uploading (${(frac * 100).round()}%)...',
              progress: (frac * 100).round().clamp(1, 99),
              status: ActiveTaskStatus.running,
              updatedAt: DateTime.now(),
              route: '/library',
            ),
            notify: false,
          );
    }

    setProgress(0.02);

    final runFuture = () async {
      try {
        Map<String, dynamic>? completeRes;
        if (!kIsWeb && Platform.isAndroid) {
          final token = await apiClient.tokens.accessToken;
          final baseUrl = apiClient.dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '');
          completeRes = await MediaUploadBridge.tryUploadMultipartNatively(
            taskId: assetId,
            title: filename.trim(),
            filePath: localPath,
            sizeBytes: sizeBytes,
            partSizeBytes: partSize,
            parts: rawParts.map((p) => Map<String, dynamic>.from(p)).toList(),
            completeApiUrl: '$baseUrl${SocialApi.base}/library/uploads/multipart/complete',
            completeBody: {
              'assetId': assetId,
              'projectId': ?pid,
              'key': key,
              'uploadId': uploadId,
              'sizeBytes': sizeBytes,
            },
            authToken: token,
            onProgress: (sent, total) {
              if (total > 0) setProgress(sent / total);
            },
          );
        }

        if (completeRes == null) {
          final directDio = Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 30),
              sendTimeout: const Duration(minutes: 10),
              receiveTimeout: const Duration(minutes: 3),
            ),
          );
          await MediaUploadBridge.uploadPartsViaDio(
            dio: directDio,
            filePath: localPath,
            sizeBytes: sizeBytes,
            partSizeBytes: partSize,
            parts: rawParts.map((p) => Map<String, dynamic>.from(p)).toList(),
            onProgress: (sent, total) {
              if (total > 0) setProgress(sent / total);
            },
            onComplete: (completedParts) async {
              completeRes = await socialApi.completeLibraryMultipartUpload({
                'assetId': assetId,
                'key': key,
                'uploadId': uploadId,
                'sizeBytes': sizeBytes,
                'parts': completedParts,
              });
            },
            onAbort: () => socialApi.abortLibraryMultipartUpload({
              'assetId': assetId,
              'key': key,
              'uploadId': uploadId,
            }),
          );
        }

        ref.read(libraryUploadProgressProvider.notifier).update((m) => {...m}..remove(assetId));
        ref.read(activeTasksProvider.notifier).dismiss('lib_upload:$assetId');

        final rawAsset = completeRes?['asset'];
        final settled = rawAsset is Map
            ? VaultItem.fromJson({...Map<String, dynamic>.from(rawAsset), 'localPath': localPath})
            : uploadingItem.copyWith(compressionStatus: 'queued');
        if (settled.isCompressing) {
          ref.read(activeTasksProvider.notifier).upsert(
                ActiveTaskItem(
                  id: 'lib_process:$assetId',
                  kind: 'library_upload',
                  projectId: pid,
                  title: 'Library: ${filename.trim()}',
                  stage: 'Processing & optimizing (HLS)...',
                  progress: 85,
                  status: ActiveTaskStatus.running,
                  updatedAt: DateTime.now(),
                  route: '/library',
                ),
                notify: false,
              );
        } else {
          ref.read(activeTasksProvider.notifier).dismiss('lib_process:$assetId');
        }
        if (completeRes?['storage'] is Map) {
          ref.read(serverLibraryStorageProvider.notifier).state =
              LibraryStorageUsage.fromJson(Map<String, dynamic>.from(completeRes!['storage'] as Map));
        }
        await updateItemLocalOnly(settled);
        return settled;
      } catch (e) {
        ref.read(libraryUploadProgressProvider.notifier).update((m) => {...m}..remove(assetId));
        ref.read(activeTasksProvider.notifier).fail('lib_upload:$assetId', e.toString());
        final latestList = (state.valueOrNull ?? []).where((i) => i.id != assetId).toList();
        state = AsyncData(latestList);
        await _storage.saveItems(latestList, userId: uid, projectId: pid);
        unawaited(socialApi.abortLibraryMultipartUpload({
          'assetId': assetId,
          'key': key,
          'uploadId': uploadId,
        }).catchError((_) {}));
        if (e is ApiException) rethrow;
        rethrow;
      } finally {
        _inFlightCloudUploads.remove(assetId);
        _inFlightFileSignatures.remove(sigKey);
      }
    }();
    _inFlightCloudUploads[assetId] = runFuture;
    _inFlightFileSignatures[sigKey] = runFuture;
    return runFuture;
  }

  Future<void> updateItemLocalOnly(VaultItem item) async {
    final current = await _safeCurrent();
    final updated = current.map((i) => i.id == item.id ? item : i).toList();
    state = AsyncData(updated);
    await _storage.saveItems(updated, userId: _currentUserId, projectId: _currentProjectId);
  }

  /// Uploads an existing local-only recorded/saved file (e.g. a Teleprompter clip) to Cloudflare R2
  /// using its existing `assetId`, then queues it for backend Media Worker compression and raw cleanup.
  /// If the upload fails or is aborted, the local recording stays untouched on the user's device.
  Future<VaultItem> uploadLocalItemToCloud(String itemId) async {
    final active = _inFlightCloudUploads[itemId];
    if (active != null) return active;

    final pid = _currentProjectId;
    final current = await _safeCurrent();
    final item = current.where((i) => i.id == itemId).firstOrNull;
    if (item == null) {
      throw Exception('Clip not found in Library.');
    }
    if (item.isCompressing || item.isCloudReady) {
      return item;
    }
    final localPath = item.localPath?.trim() ?? '';
    if (localPath.isEmpty) {
      throw Exception('Local video file path is missing on this device.');
    }
    int sizeBytes = item.fileSizeBytes;
    if (!kIsWeb) {
      final f = File(localPath);
      if (!await f.exists()) {
        throw Exception('Recorded file could not be found on this device.');
      }
      sizeBytes = await f.length();
    }
    if (sizeBytes <= 0) {
      throw Exception('Recorded file is empty and cannot be uploaded.');
    }
    const maxBytes = 300 * 1024 * 1024;
    if (sizeBytes > maxBytes) {
      throw ApiException(
        kind: ApiErrorKind.validation,
        statusCode: 413,
        code: 'FILE_TOO_LARGE',
        message: '"${item.name}" is ${VaultItem.formatBytes(sizeBytes)} — max upload size is 300 MB.',
      );
    }
    if ((item.type == VaultItemType.video || item.type == VaultItemType.audio) &&
        item.durationMs > 605 * 1000) {
      throw ApiException(
        kind: ApiErrorKind.validation,
        statusCode: 413,
        code: 'MEDIA_TOO_LONG',
        message: '"${item.name}" exceeds the 10-minute maximum limit.',
      );
    }

    // Ensure the target folder exists on the server before reserving R2 upload slots.
    if (item.folderId != null && item.folderId!.isNotEmpty) {
      final folders =
          ref.read(vaultFoldersProvider).valueOrNull ?? (await ref.read(vaultFoldersProvider.future)) ?? const <VaultFolder>[];
      final targetFolder = folders.where((f) => f.id == item.folderId).firstOrNull;
      if (targetFolder != null && !isSystemRequiredAssetsFolder(targetFolder)) {
        await _sync.pushStrict(projectId: pid, folders: [targetFolder]);
      }
    }

    final spec = item.resolveUploadFileSpec();
    final effectiveMime = (item.mimeType != null && item.mimeType!.isNotEmpty)
        ? item.mimeType!
        : _mimeForSpec(item.type, spec.ext);
    final cloudTags = <String>{
      ...item.tags.where((t) => t != 'local-only' && t != 'offline-saved'),
      'cloud-library',
    }.toList();

    final socialApi = ref.read(socialApiProvider);
    final apiClient = ref.read(apiClientProvider);

    final startRes = await socialApi.startLibraryMultipartUpload({
      'assetId': item.id,
      'projectId': ?pid,
      'folderId': ?item.folderId,
      'name': item.name,
      'filename': spec.uploadFilename,
      'mimeType': effectiveMime,
      'sizeBytes': sizeBytes,
      'durationMs': item.durationMs,
      'pieceId': ?item.pieceId,
      'takeIndex': ?item.takeIndex,
      'tags': cloudTags,
      'deviceId': await _sync.deviceId(),
    });

    if (startRes['storage'] is Map) {
      ref.read(serverLibraryStorageProvider.notifier).state =
          LibraryStorageUsage.fromJson(Map<String, dynamic>.from(startRes['storage'] as Map));
    }

    final key = startRes['key']?.toString() ?? '';
    final uploadId = startRes['uploadId']?.toString() ?? '';
    final partSize = (startRes['partSizeBytes'] as num?)?.toInt() ?? (8 * 1024 * 1024);
    final rawParts = (startRes['parts'] as List?)?.whereType<Map>().toList() ?? const [];

    final uploadingItem = item.copyWith(
      r2Key: key,
      mimeType: effectiveMime,
      compressionStatus: 'uploading',
      fileSizeBytes: sizeBytes,
      rawSizeBytes: sizeBytes,
      tags: cloudTags,
    );
    await updateItemLocalOnly(uploadingItem);

    void setProgress(double frac) {
      ref.read(libraryUploadProgressProvider.notifier).update((m) => {...m, item.id: frac.clamp(0.0, 1.0)});
      ref.read(activeTasksProvider.notifier).upsert(
            ActiveTaskItem(
              id: 'lib_upload:${item.id}',
              kind: 'library_upload',
              projectId: pid,
              title: 'Library: ${item.name}',
              stage: 'Uploading (${(frac * 100).round()}%)...',
              progress: (frac * 100).round().clamp(1, 99),
              status: ActiveTaskStatus.running,
              updatedAt: DateTime.now(),
              route: '/library',
            ),
            notify: false,
          );
    }

    setProgress(0.02);

    final runFuture = () async {
      try {
        Map<String, dynamic>? completeRes;
        if (!kIsWeb && Platform.isAndroid) {
          final token = await apiClient.tokens.accessToken;
          final baseUrl = apiClient.dio.options.baseUrl.replaceAll(RegExp(r'/+$'), '');
          completeRes = await MediaUploadBridge.tryUploadMultipartNatively(
            taskId: item.id,
            title: item.name,
            filePath: localPath,
            sizeBytes: sizeBytes,
            partSizeBytes: partSize,
            parts: rawParts.map((p) => Map<String, dynamic>.from(p)).toList(),
            completeApiUrl: '$baseUrl${SocialApi.base}/library/uploads/multipart/complete',
            completeBody: {
              'assetId': item.id,
              'projectId': ?pid,
              'key': key,
              'uploadId': uploadId,
              'sizeBytes': sizeBytes,
            },
            authToken: token,
            onProgress: (sent, total) {
              if (total > 0) setProgress(sent / total);
            },
          );
        }

        if (completeRes == null) {
          final directDio = Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 30),
              sendTimeout: const Duration(minutes: 10),
              receiveTimeout: const Duration(minutes: 3),
            ),
          );
          await MediaUploadBridge.uploadPartsViaDio(
            dio: directDio,
            filePath: localPath,
            sizeBytes: sizeBytes,
            partSizeBytes: partSize,
            parts: rawParts.map((p) => Map<String, dynamic>.from(p)).toList(),
            onProgress: (sent, total) {
              if (total > 0) setProgress(sent / total);
            },
            onComplete: (completedParts) async {
              completeRes = await socialApi.completeLibraryMultipartUpload({
                'assetId': item.id,
                'key': key,
                'uploadId': uploadId,
                'sizeBytes': sizeBytes,
                'parts': completedParts,
              });
            },
            onAbort: () => socialApi.abortLibraryMultipartUpload({
              'assetId': item.id,
              'key': key,
              'uploadId': uploadId,
            }),
          );
        }

        ref.read(libraryUploadProgressProvider.notifier).update((m) => {...m}..remove(item.id));
        ref.read(activeTasksProvider.notifier).dismiss('lib_upload:${item.id}');

        final rawAsset = completeRes?['asset'];
        final settled = rawAsset is Map
            ? VaultItem.fromJson({
                ...Map<String, dynamic>.from(rawAsset),
                'localPath': localPath,
                if ((rawAsset['tags'] as List?)?.isEmpty ?? true) 'tags': cloudTags,
              })
            : uploadingItem.copyWith(compressionStatus: 'media_queued');
        if (settled.isCompressing) {
          ref.read(activeTasksProvider.notifier).upsert(
                ActiveTaskItem(
                  id: 'lib_process:${item.id}',
                  kind: 'library_upload',
                  projectId: pid,
                  title: 'Library: ${item.name}',
                  stage: 'Compressing & deleting raw file...',
                  progress: 85,
                  status: ActiveTaskStatus.running,
                  updatedAt: DateTime.now(),
                  route: '/library',
                ),
                notify: false,
              );
        } else {
          ref.read(activeTasksProvider.notifier).dismiss('lib_process:${item.id}');
        }
        if (completeRes?['storage'] is Map) {
          ref.read(serverLibraryStorageProvider.notifier).state =
              LibraryStorageUsage.fromJson(Map<String, dynamic>.from(completeRes!['storage'] as Map));
        }
        await updateItemLocalOnly(settled);
        return settled;
      } catch (e) {
        ref.read(libraryUploadProgressProvider.notifier).update((m) => {...m}..remove(item.id));
        ref.read(activeTasksProvider.notifier).fail('lib_upload:${item.id}', e.toString());
        // Preserve the user's local video intact if cloud upload failed or aborted.
        final restored = item.copyWith(
          compressionStatus: 'none',
          clearCloudFields: true,
          fileSizeBytes: sizeBytes,
        );
        await updateItemLocalOnly(restored);
        unawaited(socialApi.abortLibraryMultipartUpload({
          'assetId': item.id,
          'key': key,
          'uploadId': uploadId,
        }).catchError((_) {}));
        rethrow;
      } finally {
        _inFlightCloudUploads.remove(item.id);
      }
    }();
    _inFlightCloudUploads[item.id] = runFuture;
    return runFuture;
  }

  /// Uploads every local-only media file inside [folderId] to Cloudflare R2 so the Media Worker
  /// can compress each file and delete raw storage automatically.
  Future<({int uploaded, int failed, String? firstError})> uploadFolderLocalItemsToCloud(String folderId) async {
    final current = await _safeCurrent();
    final candidates = current
        .where((i) => i.folderId == folderId && i.needsCloudUpload)
        .toList();
    var uploaded = 0;
    var failed = 0;
    String? firstError;
    for (final item in candidates) {
      try {
        await uploadLocalItemToCloud(item.id);
        uploaded++;
      } catch (e) {
        failed++;
        firstError ??= errorText(e);
        if (e is ApiException && e.statusCode == 413) {
          break;
        }
      }
    }
    return (uploaded: uploaded, failed: failed, firstError: firstError);
  }

  static String _mimeForSpec(VaultItemType type, String ext) {
    final lower = ext.toLowerCase();
    if (lower == 'mov') return 'video/quicktime';
    if (lower == 'webm') return 'video/webm';
    if (lower == 'mkv') return 'video/x-matroska';
    if (lower == 'mp4' || lower == 'm4v') return 'video/mp4';
    if (lower == 'png') return 'image/png';
    if (lower == 'webp') return 'image/webp';
    if (lower == 'jpg' || lower == 'jpeg') return 'image/jpeg';
    if (lower == 'mp3') return 'audio/mpeg';
    if (lower == 'm4a') return 'audio/mp4';
    if (lower == 'wav') return 'audio/wav';
    if (lower == 'pdf') return 'application/pdf';
    return switch (type) {
      VaultItemType.video => 'video/mp4',
      VaultItemType.audio => 'audio/mpeg',
      VaultItemType.image => 'image/jpeg',
      _ => 'application/octet-stream',
    };
  }

  Future<void> renameItem(String id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final cleanName = trimmed.length <= 200 ? trimmed : trimmed.substring(0, 200).trimRight();
    final current = await _safeCurrent();
    VaultItem? renamed;
    final updated = current.map((i) {
      if (i.id == id) {
        renamed = i.copyWith(name: cleanName);
        return renamed!;
      }
      return i;
    }).toList();
    if (renamed == null) return;
    final uid = _currentUserId;
    final pid = _currentProjectId;
    state = AsyncData(updated);
    await _storage.saveItems(updated, userId: uid, projectId: pid);
    if (!renamed!.isExplicitLocalOnlyDraft) {
      _sync.push(projectId: pid, items: [renamed!]);
    }
  }

  Future<void> updateItem(VaultItem item) async {
    final uid = _currentUserId;
    final pid = _currentProjectId;
    final current = await _safeCurrent();
    final updated = current.map((i) => i.id == item.id ? item : i).toList();
    state = AsyncData(updated);
    await _storage.saveItems(updated, userId: uid, projectId: pid);
    if (!item.isExplicitLocalOnlyDraft) {
      _sync.push(projectId: pid, items: [item]);
    }
  }

  Future<void> deleteItem(String id) async {
    await deleteItems([id]);
  }

  /// Removes multiple library items and any owned clip files in a single atomic persistence/sync batch.
  Future<void> deleteItems(Iterable<String> ids) async {
    final targetIds = ids.toSet();
    if (targetIds.isEmpty) return;
    final current = await _safeCurrent();
    final protected = current.where((i) => targetIds.contains(i.id) && i.isProtected).firstOrNull;
    if (protected != null) {
      throw ApiException(
        kind: ApiErrorKind.conflict,
        statusCode: 409,
        code: 'ASSET_IN_USE',
        message:
            '"${protected.name}" cannot be deleted while referenced by ${protected.protectedReason ?? "a custom template or editing style"}.',
      );
    }
    final removed = current.where((i) => targetIds.contains(i.id)).toList();
    if (removed.isEmpty) return;
    final updated = current.where((i) => !targetIds.contains(i.id)).toList();
    final uid = _currentUserId;
    final pid = _currentProjectId;
    state = AsyncData(updated);
    await _storage.saveItems(updated, userId: uid, projectId: pid);
    await _deleteOwnedFiles(removed);
    // Recompute/clear cached server storage immediately when cloud items are removed
    if (removed.any((r) => r.r2Key != null && r.r2Key!.isNotEmpty)) {
      ref.read(serverLibraryStorageProvider.notifier).state = null;
    }
    final serverDeleteIds = [
      for (final r in removed)
        if (!r.isExplicitLocalOnlyDraft) r.id,
    ];
    if (serverDeleteIds.isNotEmpty) {
      _sync.push(projectId: pid, deletedItemIds: serverDeleteIds);
    }
  }

  Future<void> deleteItemsInFolder(String folderId) async {
    await deleteItemsInFolders({folderId});
  }

  Future<void> deleteItemsInFolders(Set<String> folderIds) async {
    if (folderIds.isEmpty) return;
    final uid = _currentUserId;
    final pid = _currentProjectId;
    final current = await _safeCurrent();
    final removed = current.where((i) => i.folderId != null && folderIds.contains(i.folderId)).toList();
    if (removed.isEmpty) return;
    final updated = current.where((i) => i.folderId == null || !folderIds.contains(i.folderId)).toList();
    state = AsyncData(updated);
    await _storage.saveItems(updated, userId: uid, projectId: pid);
    await _deleteOwnedFiles(removed);
    if (removed.any((r) => r.r2Key != null && r.r2Key!.isNotEmpty)) {
      ref.read(serverLibraryStorageProvider.notifier).state = null;
    }
    final serverDeleteIds = [
      for (final r in removed)
        if (!r.isExplicitLocalOnlyDraft) r.id,
    ];
    if (serverDeleteIds.isNotEmpty) {
      _sync.push(projectId: pid, deletedItemIds: serverDeleteIds);
    }
  }

  /// Frees the space of deleted takes recorded in the app; files picked from the gallery are never touched.
  Future<void> _deleteOwnedFiles(List<VaultItem> removed) async {
    final store = ref.read(clipStoreProvider);
    for (final it in removed) {
      try {
        await store.deleteIfOwned(it.localPath);
      } catch (_) {
        // The item is already gone from the library; a leftover file only costs space.
      }
    }
  }

  Future<void> moveItem(String itemId, String? newFolderId) async {
    final current = await _safeCurrent();
    final target = current.where((i) => i.id == itemId).firstOrNull;
    if (target != null && target.isProtected) {
      throw ApiException(
        kind: ApiErrorKind.conflict,
        statusCode: 409,
        code: 'ASSET_IN_USE',
        message:
            '"${target.name}" is locked in Required Assets while used by ${target.protectedReason ?? "a template or style"}.',
      );
    }
    VaultItem? moved;
    final updated = current.map((i) {
      if (i.id == itemId) {
        moved = i.copyWith(folderId: newFolderId);
        return moved!;
      }
      return i;
    }).toList();
    if (moved == null) return;
    final uid = _currentUserId;
    final pid = _currentProjectId;
    state = AsyncData(updated);
    await _storage.saveItems(updated, userId: uid, projectId: pid);
    if (!moved!.isExplicitLocalOnlyDraft) {
      _sync.push(projectId: pid, items: [moved!]);
    }
  }
}

/// Filtered items based on active folder, search query, and type filter
final filteredVaultItemsProvider = Provider<List<VaultItem>>((ref) {
  final items = ref.watch(vaultItemsProvider).valueOrNull ?? [];
  final activeFolderId = ref.watch(activeFolderIdProvider);
  final search = ref.watch(vaultSearchQueryProvider).trim().toLowerCase();
  final typeFilter = ref.watch(vaultTypeFilterProvider);

  return items.where((item) {
    // Type filter
    if (typeFilter == 'folder') return false;
    if (typeFilter != 'all') {
      if (typeFilter == 'video' && item.type != VaultItemType.video) return false;
      if (typeFilter == 'audio' && item.type != VaultItemType.audio) return false;
      if (typeFilter == 'image' && item.type != VaultItemType.image) return false;
      if (typeFilter == 'note' && item.type != VaultItemType.note) return false;
      if (typeFilter == 'document' && item.type != VaultItemType.document) return false;
    }

    // Without an active search query, strictly scope to current folder OR unfiled root items (folderId == null).
    if (search.isEmpty) {
      if ((item.folderId ?? '') != (activeFolderId ?? '')) {
        return false;
      }
    } else {
      // In global search, match against search query
      final matchesSearch = item.name.toLowerCase().contains(search) ||
          (item.noteContent?.toLowerCase().contains(search) ?? false) ||
          item.tags.any((t) => t.toLowerCase().contains(search));
      if (!matchesSearch) return false;
    }

    return true;
  }).toList();
});

/// Folders for current view (root folders or subfolders)
final currentViewFoldersProvider = Provider<List<VaultFolder>>((ref) {
  final folders = ref.watch(vaultFoldersProvider).valueOrNull ?? [];
  final activeFolderId = ref.watch(activeFolderIdProvider);
  final search = ref.watch(vaultSearchQueryProvider).trim().toLowerCase();
  final typeFilter = ref.watch(vaultTypeFilterProvider);

  // If filtering for only media/notes, hide folders unless looking for all
  if (typeFilter != 'all' && typeFilter != 'folder') return [];

  return folders.where((f) {
    if (search.isNotEmpty) {
      return f.name.toLowerCase().contains(search);
    }
    return f.parentId == activeFolderId;
  }).toList();
});

/// Target folder/item requested when navigating directly from Calendar/Activity into Library.
class LibraryNavigationTarget {
  const LibraryNavigationTarget({this.folderId, this.itemId});
  final String? folderId;
  final String? itemId;
}

final pendingLibraryTargetProvider = StateProvider<LibraryNavigationTarget?>((ref) => null);

/// Classifies any local filename into a Library asset type automatically.
VaultItemType classifyLibraryFileType(String filename) {
  final lower = filename.toLowerCase().trim();
  final dot = lower.lastIndexOf('.');
  final ext = dot >= 0 ? lower.substring(dot) : '';
  const videoExts = {'.mp4', '.mov', '.webm', '.mkv', '.m4v', '.3gp', '.avi'};
  const audioExts = {'.mp3', '.m4a', '.wav', '.aac', '.ogg', '.flac', '.opus'};
  const imageExts = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.svg', '.heic', '.heif'};
  if (videoExts.contains(ext)) return VaultItemType.video;
  if (audioExts.contains(ext)) return VaultItemType.audio;
  if (imageExts.contains(ext)) return VaultItemType.image;
  return VaultItemType.document;
}

class LibraryImportDetectionSummary {
  const LibraryImportDetectionSummary({
    this.videos = 0,
    this.audios = 0,
    this.images = 0,
    this.documents = 0,
    this.completed = 0,
    this.total = 0,
    this.active = false,
  });

  final int videos;
  final int audios;
  final int images;
  final int documents;
  final int completed;
  final int total;
  final bool active;

  factory LibraryImportDetectionSummary.fromTypes(
    Iterable<VaultItemType> types, {
    int completed = 0,
    bool active = false,
  }) {
    var v = 0, a = 0, im = 0, d = 0;
    for (final t in types) {
      switch (t) {
        case VaultItemType.video:
          v++;
        case VaultItemType.audio:
          a++;
        case VaultItemType.image:
          im++;
        case VaultItemType.document:
        case VaultItemType.note:
          d++;
      }
    }
    final total = v + a + im + d;
    return LibraryImportDetectionSummary(
      videos: v,
      audios: a,
      images: im,
      documents: d,
      completed: completed,
      total: total,
      active: active,
    );
  }

  String get breakdownLabel =>
      '$videos video${videos == 1 ? '' : 's'} · $audios audio · $images image${images == 1 ? '' : 's'} · $documents doc${documents == 1 ? '' : 's'}';
}

final libraryImportBatchProvider = StateProvider<LibraryImportDetectionSummary?>((ref) => null);

class LibraryUrlDownloadTask {
  const LibraryUrlDownloadTask({
    required this.jobId,
    required this.url,
    required this.status,
    required this.progress,
    required this.stage,
    this.folderId,
    this.extractAudio = false,
    this.error,
  });

  final String jobId;
  final String url;
  final String status; // queued | downloading | processing | completed | failed
  final int progress;
  final String stage;
  final String? folderId;
  final bool extractAudio;
  final String? error;

  bool get isRunning => status == 'queued' || status == 'downloading' || status == 'processing';

  LibraryUrlDownloadTask copyWith({
    String? status,
    int? progress,
    String? stage,
    String? error,
  }) =>
      LibraryUrlDownloadTask(
        jobId: jobId,
        url: url,
        status: status ?? this.status,
        progress: progress ?? this.progress,
        stage: stage ?? this.stage,
        folderId: folderId,
        extractAudio: extractAudio,
        error: error ?? this.error,
      );
}

final libraryUrlDownloadsProvider =
    StateNotifierProvider<LibraryUrlDownloadsNotifier, List<LibraryUrlDownloadTask>>(
  (ref) => LibraryUrlDownloadsNotifier(ref),
);

class LibraryUrlDownloadsNotifier extends StateNotifier<List<LibraryUrlDownloadTask>> {
  LibraryUrlDownloadsNotifier(this._ref) : super(const []) {
    if (!kIsWeb && Platform.isAndroid) {
      unawaited(_restoreActiveAndroidJobs());
    }
  }
  final Ref _ref;
  final Set<String> _polling = <String>{};
  static const _deviceChannel = MethodChannel('com.workspace180.socialmanager/device');
  static const _urlEventChannel = EventChannel('com.workspace180.socialmanager/library_url_downloads');
  StreamSubscription<dynamic>? _androidEventSub;

  @override
  void dispose() {
    _androidEventSub?.cancel();
    super.dispose();
  }

  void _ensureAndroidListener() {
    if (_androidEventSub != null || kIsWeb || !Platform.isAndroid) return;
    try {
      _androidEventSub = _urlEventChannel.receiveBroadcastStream().listen(
        (event) {
          if (event is! Map || !mounted) return;
          final jobId = event['jobId']?.toString() ?? '';
          if (jobId.isEmpty) return;
          final status = event['status']?.toString() ?? 'downloading';
          final progress = (event['progress'] as num?)?.toInt() ?? 10;
          final stage = event['stage']?.toString() ?? 'Downloading...';
          final extractAudio = event['extractAudio'] == true;
          final err = event['error']?.toString();

          final exists = state.any((t) => t.jobId == jobId);
          if (exists) {
            state = state
                .map((t) => t.jobId == jobId
                    ? t.copyWith(status: status, progress: progress, stage: stage, error: err)
                    : t)
                .toList();
          } else if (status == 'downloading') {
            state = [
              LibraryUrlDownloadTask(
                jobId: jobId,
                url: event['url']?.toString() ?? '',
                status: status,
                progress: progress,
                stage: stage,
                folderId: event['folderId']?.toString(),
                extractAudio: extractAudio,
                error: err,
              ),
              ...state,
            ].take(8).toList();
          }

          if (status == 'completed') {
            _ref.read(activeTasksProvider.notifier).complete(
                  'lib_url:$jobId',
                  stage: stage,
                  route: '/library',
                );
            unawaited(_ref.read(vaultItemsProvider.notifier).ingestBackgroundUrlDownloads());
            showGlobalSuccess(extractAudio ? 'Extracted audio saved to Library' : 'Downloaded media saved to Library');
            Future<void>.delayed(const Duration(seconds: 4), () {
              if (mounted) state = state.where((t) => t.jobId != jobId).toList();
            });
          } else if (status == 'failed') {
            final msg = err ?? 'Could not download media from this link.';
            _ref.read(activeTasksProvider.notifier).fail('lib_url:$jobId', msg);
            showGlobalError(msg);
            Future<void>.delayed(const Duration(seconds: 6), () {
              if (mounted) state = state.where((t) => t.jobId != jobId).toList();
            });
          } else {
            _ref.read(activeTasksProvider.notifier).upsert(
                  ActiveTaskItem(
                    id: 'lib_url:$jobId',
                    kind: 'library_upload',
                    projectId: _ref.read(activeProjectProvider).valueOrNull?.id,
                    title: extractAudio ? 'URL Audio Import' : 'URL Media Import',
                    stage: stage,
                    progress: progress.clamp(5, 99),
                    status: ActiveTaskStatus.running,
                    updatedAt: DateTime.now(),
                    route: '/library',
                  ),
                  notify: false,
                );
          }
        },
        onError: (_) {},
      );
    } on MissingPluginException {
      // Headless widget tests without native Android channels fall through cleanly.
    } catch (_) {}
  }

  Future<void> _restoreActiveAndroidJobs() async {
    try {
      _ensureAndroidListener();
      final active = await _deviceChannel.invokeListMethod<dynamic>('getActiveBackgroundUrlDownloads');
      if (active != null && active.isNotEmpty && mounted) {
        final restored = <LibraryUrlDownloadTask>[];
        for (final raw in active) {
          if (raw is! Map) continue;
          final jid = raw['jobId']?.toString() ?? '';
          if (jid.isEmpty) continue;
          final task = LibraryUrlDownloadTask(
            jobId: jid,
            url: raw['url']?.toString() ?? '',
            status: raw['status']?.toString() ?? 'downloading',
            progress: (raw['progress'] as num?)?.toInt() ?? 15,
            stage: raw['stage']?.toString() ?? 'Downloading in background...',
            folderId: raw['folderId']?.toString(),
            extractAudio: raw['extractAudio'] == true,
          );
          restored.add(task);
          _ref.read(activeTasksProvider.notifier).upsert(
                ActiveTaskItem(
                  id: 'lib_url:$jid',
                  kind: 'library_upload',
                  projectId: _ref.read(activeProjectProvider).valueOrNull?.id,
                  title: task.extractAudio ? 'URL Audio Import' : 'URL Media Import',
                  stage: task.stage,
                  progress: task.progress,
                  status: ActiveTaskStatus.running,
                  updatedAt: DateTime.now(),
                  route: '/library',
                ),
                notify: false,
              );
        }
        if (restored.isNotEmpty && mounted) {
          state = [...restored, ...state.where((t) => !restored.any((r) => r.jobId == t.jobId))].take(8).toList();
        }
      }
      await _ref.read(vaultItemsProvider.notifier).ingestBackgroundUrlDownloads();
    } on MissingPluginException {
      // Ignored in tests
    } catch (_) {}
  }

  Future<void> startDownload({
    required String url,
    String? folderId,
    bool extractAudio = false,
  }) async {
    final userId = _ref.read(sessionProvider).valueOrNull?.user.id;
    final projectId = _ref.read(activeProjectProvider).valueOrNull?.id;
    final jobId = 'url_${DateTime.now().millisecondsSinceEpoch}';
    final initialTask = LibraryUrlDownloadTask(
      jobId: jobId,
      url: url,
      status: 'downloading',
      progress: 12,
      stage: kIsWeb ? 'Starting cloud import...' : 'Downloading in background...',
      folderId: folderId,
      extractAudio: extractAudio,
    );
    state = [initialTask, ...state.where((t) => t.jobId != jobId)].take(8).toList();

    _ref.read(activeTasksProvider.notifier).upsert(
          ActiveTaskItem(
            id: 'lib_url:$jobId',
            kind: 'library_upload',
            projectId: projectId,
            title: extractAudio ? 'URL Audio Import' : 'URL Media Import',
            stage: initialTask.stage,
            progress: initialTask.progress,
            status: ActiveTaskStatus.running,
            updatedAt: DateTime.now(),
            route: '/library',
          ),
        );

    if (!kIsWeb && Platform.isAndroid) {
      try {
        _ensureAndroidListener();
        final authToken = await _ref.read(tokenStoreProvider).accessToken;
        final specJson = jsonEncode({
          'jobId': jobId,
          'url': url,
          'userId': userId,
          'projectId': projectId,
          'folderId': folderId,
          'extractAudio': extractAudio,
          'apiBaseUrl': AppConfig.apiBaseUrl,
          'authToken': authToken ?? '',
        });
        await _deviceChannel.invokeMethod<bool>('startBackgroundUrlDownload', {'specJson': specJson});
        return;
      } on MissingPluginException {
        // Fallback to Dart extractor in widget tests or environments without Android Service
      }
    }

    if (!kIsWeb) {
      unawaited(_runDeviceFirstDownload(
        jobId: jobId,
        url: url,
        folderId: folderId,
        extractAudio: extractAudio,
      ));
      return;
    }

    final socialApi = _ref.read(socialApiProvider);
    final res = await socialApi.startLibraryUrlImport(
      url: url,
      projectId: projectId,
      folderId: folderId,
      extractAudio: extractAudio,
    );
    final rawJob = res['job'] is Map ? Map<String, dynamic>.from(res['job'] as Map) : <String, dynamic>{};
    final serverJobId = rawJob['id']?.toString() ?? jobId;
    if (_polling.add(serverJobId)) {
      unawaited(_pollUntilSettled(serverJobId));
    }
  }

  Future<void> _runDeviceFirstDownload({
    required String jobId,
    required String url,
    required String? folderId,
    required bool extractAudio,
  }) async {
    try {
      final ok = await _recoverOnDeviceAndUploadToCloud(
        jobId: jobId,
        url: url,
        folderId: folderId,
        extractAudio: extractAudio,
      );
      if (ok) return;

      // Tier 2: Stateless lightweight backend URL resolver (returns direct CDN links; ₹0 media storage/FFmpeg on server)
      if (!mounted) return;
      state = state
          .map((t) => t.jobId == jobId
              ? t.copyWith(status: 'downloading', progress: 22, stage: 'Resolving stream link...', error: null)
              : t)
          .toList();
      final socialApi = _ref.read(socialApiProvider);
      final resolved = await socialApi.resolveLibraryUrl(url: url, extractAudio: extractAudio);
      final rawItems = (resolved['items'] as List?)
              ?.whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList() ??
          const <Map<String, dynamic>>[];
      if (rawItems.isNotEmpty) {
        final title = resolved['title']?.toString() ?? 'Imported Media';
        final downloaded = await DeviceUrlMediaExtractor.downloadResolvedCandidates(
          title: title,
          rawCandidates: rawItems,
          extractAudio: extractAudio,
          onProgress: (pct, stage) {
            if (!mounted) return;
            state = state
                .map((t) => t.jobId == jobId
                    ? t.copyWith(status: 'downloading', progress: pct.clamp(20, 98), stage: stage, error: null)
                    : t)
                .toList();
          },
        );
        if (downloaded != null && downloaded.files.isNotEmpty) {
          final saved = await _saveExtractedToLocalLibrary(
            jobId: jobId,
            extracted: downloaded,
            folderId: folderId,
            extractAudio: extractAudio,
          );
          if (saved) return;
        }
      }

      const failMsg = 'Could not download media from this link (it may be private or require sign-in).';
      if (mounted) {
        state = state
            .map((t) => t.jobId == jobId ? t.copyWith(status: 'failed', progress: 0, stage: 'Download failed', error: failMsg) : t)
            .toList();
      }
      _ref.read(activeTasksProvider.notifier).fail('lib_url:$jobId', failMsg);
      showGlobalError(failMsg);
    } catch (e) {
      final msg = errorText(e);
      if (mounted) {
        state = state
            .map((t) => t.jobId == jobId ? t.copyWith(status: 'failed', progress: 0, stage: 'Download failed', error: msg) : t)
            .toList();
      }
      _ref.read(activeTasksProvider.notifier).fail('lib_url:$jobId', msg);
      showGlobalError(msg);
    }
  }

  Future<void> _pollUntilSettled(String jobId) async {
    try {
      final socialApi = _ref.read(socialApiProvider);
      for (var attempt = 0; attempt < 180; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!mounted) return;
        final res = await socialApi.getLibraryUrlImportJob(jobId);
        final rawJob = res['job'] is Map ? Map<String, dynamic>.from(res['job'] as Map) : null;
        if (rawJob == null) continue;

        final status = rawJob['status']?.toString() ?? 'downloading';
        final progress = (rawJob['progress'] as num?)?.toInt() ?? 25;
        final stage = rawJob['stage']?.toString() ?? 'Downloading...';
        final err = rawJob['error']?.toString();

        state = state
            .map((t) => t.jobId == jobId
                ? t.copyWith(status: status, progress: progress, stage: stage, error: err)
                : t)
            .toList();

        if (status == 'completed') {
          _ref.read(activeTasksProvider.notifier).complete(
                'lib_url:$jobId',
                stage: stage,
                route: '/library',
              );
          await _ref.read(vaultItemsProvider.notifier).refreshFromServer();
          showGlobalSuccess('Downloaded & optimized media to Library');
          await Future<void>.delayed(const Duration(seconds: 4));
          if (mounted) {
            state = state.where((t) => t.jobId != jobId).toList();
          }
          return;
        }
        if (status == 'failed') {
          final errCode = rawJob['errorCode']?.toString() ?? '';
          final currentTask = state.where((t) => t.jobId == jobId).firstOrNull;
          final shouldRecoverOnDevice = !kIsWeb &&
              currentTask != null &&
              (errCode == 'DATACENTER_BOT_BLOCK' ||
                  errCode == 'AUTH_REQUIRED' ||
                  DeviceUrlMediaExtractor.isSupportedSocialUrl(currentTask.url) ||
                  (err ?? '').contains('Server IP') ||
                  (err ?? '').contains('not a bot') ||
                  (err ?? '').contains('Could not download media from this'));

          if (shouldRecoverOnDevice) {
            final recovered = await _recoverOnDeviceAndUploadToCloud(
              jobId: jobId,
              url: currentTask.url,
              folderId: currentTask.folderId,
              extractAudio: currentTask.extractAudio,
            );
            if (recovered) {
              return;
            }
          }

          final finalErr = err ?? 'Could not download media from this link (it may be private or require sign-in).';
          state = state
              .map((t) => t.jobId == jobId
                  ? t.copyWith(status: 'failed', progress: 0, stage: 'Download failed', error: finalErr)
                  : t)
              .toList();
          _ref.read(activeTasksProvider.notifier).fail('lib_url:$jobId', finalErr);
          showGlobalError(finalErr);
          await Future<void>.delayed(const Duration(seconds: 6));
          if (mounted) {
            state = state.where((t) => t.jobId != jobId).toList();
          }
          return;
        }

        _ref.read(activeTasksProvider.notifier).upsert(
              ActiveTaskItem(
                id: 'lib_url:$jobId',
                kind: 'library_upload',
                projectId: _ref.read(activeProjectProvider).valueOrNull?.id,
                title: 'URL Media Import',
                stage: stage,
                progress: progress.clamp(5, 99),
                status: ActiveTaskStatus.running,
                updatedAt: DateTime.now(),
                route: '/library',
              ),
              notify: false,
            );
      }
    } catch (e) {
      _ref.read(activeTasksProvider.notifier).fail('lib_url:$jobId', e.toString());
    } finally {
      _polling.remove(jobId);
    }
  }

  void _updateDownloadProgress(String jobId, int pct, String stage, {required bool extractAudio}) {
    if (!mounted) return;
    state = state
        .map((t) => t.jobId == jobId
            ? t.copyWith(status: 'downloading', progress: pct.clamp(15, 98), stage: stage, error: null)
            : t)
        .toList();
    _ref.read(activeTasksProvider.notifier).upsert(
          ActiveTaskItem(
            id: 'lib_url:$jobId',
            kind: 'library_upload',
            projectId: _ref.read(activeProjectProvider).valueOrNull?.id,
            title: extractAudio ? 'URL Audio Import' : 'URL 1080p Import',
            stage: stage,
            progress: pct.clamp(15, 98),
            status: ActiveTaskStatus.running,
            updatedAt: DateTime.now(),
            route: '/library',
          ),
          notify: false,
        );
  }

  Future<bool> _saveExtractedToLocalLibrary({
    required String jobId,
    required DeviceExtractionResult extracted,
    required String? folderId,
    required bool extractAudio,
  }) async {
    try {
      final tooLong = extracted.files.where(
        (f) => (f.type == VaultItemType.video || f.type == VaultItemType.audio) && f.durationMs > 605 * 1000,
      );
      if (tooLong.isNotEmpty) {
        final msg = '"${tooLong.first.filename}" exceeds the 10-minute (600s) maximum import limit.';
        if (mounted) {
          state = state
              .map((t) => t.jobId == jobId
                  ? t.copyWith(status: 'failed', progress: 0, stage: 'Rejected', error: msg)
                  : t)
              .toList();
          _ref.read(activeTasksProvider.notifier).fail('lib_url:$jobId', msg);
        }
        showGlobalError(msg);
        return true;
      }

      final storage = _ref.read(vaultStorageServiceProvider);
      final total = extracted.files.length;
      for (var i = 0; i < total; i++) {
        final f = extracted.files[i];
        _updateDownloadProgress(
          jobId,
          80 + ((i + 1) * 18 ~/ total),
          'Saving ${i + 1}/$total to Local Library...',
          extractAudio: extractAudio,
        );
        final itemId = const Uuid().v4().replaceAll('-', '').substring(0, 16);
        final durable = await storage.persistLocalMediaFile(
          sourcePath: f.localPath,
          itemId: itemId,
          folderId: folderId,
          preferredFilename: f.filename,
        );
        if (f.type == VaultItemType.video) {
          await VideoThumbnails.frameFor(durable.path);
        }
        await _ref.read(vaultItemsProvider.notifier).addItem(
              folderId: folderId,
              name: f.filename,
              type: f.type,
              localPath: durable.path,
              mimeType: f.mimeType,
              fileSizeBytes: durable.sizeBytes,
              durationMs: f.durationMs,
              compressionStatus: 'none',
              tags: const ['url-import', 'local-only'],
              syncToCloud: false,
            );
      }

      if (!mounted) return true;
      state = state
          .map((t) => t.jobId == jobId
              ? t.copyWith(status: 'completed', progress: 100, stage: 'Saved to Library', error: null)
              : t)
          .toList();
      _ref.read(activeTasksProvider.notifier).complete(
            'lib_url:$jobId',
            stage: extractAudio ? 'Audio extracted to Local Library' : 'Downloaded to Local Library',
            route: '/library',
          );
      showGlobalSuccess(extractAudio ? 'Extracted audio to Local Library' : 'Saved media to Local Library');
      await Future<void>.delayed(const Duration(seconds: 4));
      if (mounted) {
        state = state.where((t) => t.jobId != jobId).toList();
      }
      return true;
    } finally {
      await Directory(extracted.workDir).delete(recursive: true).catchError((_) => Directory(extracted.workDir));
    }
  }

  Future<bool> _recoverOnDeviceAndUploadToCloud({
    required String jobId,
    required String url,
    required String? folderId,
    required bool extractAudio,
  }) async {
    DeviceExtractionResult? extracted;
    try {
      _updateDownloadProgress(jobId, 20, 'Downloading directly on device...', extractAudio: extractAudio);
      extracted = await DeviceUrlMediaExtractor.extractAndDownload(
        url: url,
        extractAudio: extractAudio,
        onProgress: (pct, stage) => _updateDownloadProgress(jobId, pct, stage, extractAudio: extractAudio),
      );
      if (extracted == null || extracted.files.isEmpty) {
        return false;
      }
      return await _saveExtractedToLocalLibrary(
        jobId: jobId,
        extracted: extracted,
        folderId: folderId,
        extractAudio: extractAudio,
      );
    } catch (_) {
      if (extracted != null) {
        await Directory(extracted.workDir).delete(recursive: true).catchError((_) => Directory(extracted!.workDir));
      }
      return false;
    }
  }
}
