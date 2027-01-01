import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/media/gallery_saver.dart';
import '../../core/native_engine/device_media_handoff_service.dart';
import '../../core/native_engine/media_engine_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/common.dart';
import '../../data/models/vault_item.dart';
import '../library/vault_provider.dart';
import '../projects/project_provider.dart';
import '../video_agent/widgets/edit_destination_sheet.dart';

/// Teleprompter camera with live script scrolling, customizable speed/font size,
/// multi-clip recording, and direct "Add to Library Folder" flow.
class CameraScreen extends ConsumerStatefulWidget {
  const CameraScreen({
    super.key,
    this.hook,
    this.script,
    this.projectId,
    this.postId,
    this.pieceId,
    this.folderId,
    this.folderName,
    this.speed = 1.2,
    this.fontSize = 22.0,
  });

  final String? hook;
  final String? script;
  final String? projectId;
  final String? postId;
  final String? pieceId;
  final String? folderId;
  final String? folderName;
  final double speed;
  final double fontSize;

  @override
  ConsumerState<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends ConsumerState<CameraScreen> with WidgetsBindingObserver {
  CameraController? _cam;
  List<CameraDescription> _cameras = const [];
  int _index = 0;
  Object? _error;
  bool _recording = false;
  bool _busy = false;
  bool _appResumed = true;
  int _seconds = 0;
  Timer? _timer;
  Timer? _scrollTimer;

  // Prompter & script state
  late String? _hook = widget.hook;
  late String? _script = widget.script;
  late String? _folderId = widget.folderId;
  late String? _folderName = widget.folderName;
  late double _speed = widget.speed;
  late double _fontSize = widget.fontSize;
  bool _prompterPaused = false;
  bool _prompterVisible = true;

  final _scrollCtl = ScrollController();

  // Multi-clip session tracking
  final List<VaultItem> _savedClips = [];

  bool get _hasScript => (_hook?.trim().isNotEmpty ?? false) || (_script?.trim().isNotEmpty ?? false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(DeviceMediaHandoffService.setKeepScreenOn(true));
    _init();
  }

  @override
  void dispose() {
    unawaited(DeviceMediaHandoffService.setKeepScreenOn(false));
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _scrollTimer?.cancel();
    _scrollCtl.dispose();
    _cam?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appResumed = true;
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _appResumed = false;
    }
    final cam = _cam;
    if (cam == null || !cam.value.isInitialized) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      unawaited(_handleBackgroundPause(cam));
    } else if (state == AppLifecycleState.resumed) {
      unawaited(DeviceMediaHandoffService.setKeepScreenOn(true));
      if (_cameras.isNotEmpty && _cam == null) {
        unawaited(_open(_cameras[_index]));
      }
    }
  }

  Future<void> _handleBackgroundPause(CameraController cam) async {
    if (_recording) {
      await _stop();
    }
    if (_cam == cam && !_busy) {
      _cam = null;
      await cam.dispose();
    }
  }

  Future<void> _init() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) throw 'No camera was found on this device.';
      final front = _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      _index = front >= 0 && _hasScript ? front : 0;
      await _open(_cameras[_index]);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(CameraDescription d) async {
    await _cam?.dispose();
    final cam = CameraController(d, ResolutionPreset.veryHigh, enableAudio: true);
    try {
      await cam.initialize();
      if (!mounted) {
        await cam.dispose();
        return;
      }
      setState(() {
        _cam = cam;
        _error = null;
      });
    } on CameraException catch (e) {
      await cam.dispose();
      if (mounted) {
        setState(() => _error = e.code == 'CameraAccessDenied' || e.code == 'AudioAccessDenied'
            ? 'Camera or microphone access is off. Allow it in Settings to record.'
            : 'Could not open the camera: ${e.description ?? e.code}');
      }
    }
  }

  Future<void> _flip() async {
    if (_cameras.length < 2 || _recording) return;
    _index = (_index + 1) % _cameras.length;
    await _open(_cameras[_index]);
  }

  Future<void> _start() async {
    final cam = _cam;
    if (cam == null || _busy || !cam.value.isInitialized) return;
    setState(() => _busy = true);
    try {
      await DeviceMediaHandoffService.setKeepScreenOn(true);
      await cam.startVideoRecording();
      setState(() {
        _recording = true;
        _seconds = 0;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _seconds++);
      });

      _startAutoScroll();
    } catch (e) {
      if (mounted) showError(context, 'Recording could not start: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startAutoScroll() {
    _scrollTimer?.cancel();
    if (_prompterPaused) return;

    _scrollTimer = Timer.periodic(const Duration(milliseconds: 30), (_) {
      if (_scrollCtl.hasClients &&
          !_prompterPaused &&
          _scrollCtl.offset < _scrollCtl.position.maxScrollExtent) {
        _scrollCtl.jumpTo(_scrollCtl.offset + _speed);
      }
    });
  }

  void _togglePrompterPause() {
    setState(() {
      _prompterPaused = !_prompterPaused;
    });
    if (!_prompterPaused && _recording) {
      _startAutoScroll();
    } else {
      _scrollTimer?.cancel();
    }
  }

  Future<void> _stop() async {
    final cam = _cam;
    if (cam == null || !_recording || _busy) return;
    _timer?.cancel();
    _scrollTimer?.cancel();
    final recordedSeconds = _seconds < 1 ? 1 : _seconds;

    setState(() {
      _recording = false;
      _busy = true;
    });

    try {
      if (!cam.value.isRecordingVideo) {
        if (mounted) showError(context, 'Camera recording session ended before saving.');
        return;
      }
      final recorded = await cam.stopVideoRecording();
      if (recorded.path.trim().isEmpty) {
        if (mounted) showError(context, 'Recording stopped too early — hold for at least 1 second.');
        return;
      }
      // Wait briefly for MediaMuxer to finish flushing the MP4 trailer on slower devices.
      final rawFile = File(recorded.path);
      for (var attempt = 0; attempt < 6; attempt++) {
        if (await rawFile.exists() && await rawFile.length() > 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!await rawFile.exists() || await rawFile.length() <= 0) {
        if (mounted) {
          showError(context, 'Recording could not be finalized on device storage. Please try again.');
        }
        return;
      }
      // Move the take out of the purgeable camera cache into durable app storage.
      final effectiveProjectId = widget.projectId ?? ref.read(activeProjectProvider).valueOrNull?.id;
      final persistedPath = await ref.read(clipStoreProvider).persist(recorded.path, projectId: effectiveProjectId);
      final persistedFile = File(persistedPath);
      if (!await persistedFile.exists() || await persistedFile.length() <= 0) {
        if (mounted) {
          showError(context, 'Could not store recorded clip locally on this device.');
        }
        return;
      }
      final file = XFile(persistedPath);
      if (!mounted) return;

      await _handleRecordedClip(file, recordedSeconds);
    } on CameraException catch (e) {
      if (e.code == 'INVALID_PATH') {
        if (mounted) showError(context, 'Recording stopped too fast to finalize file. Keep camera active for at least 1 second.');
      } else {
        if (mounted) showError(context, 'The recording could not be saved: ${e.description ?? e.code}');
      }
    } catch (e) {
      if (mounted) showError(context, 'The recording could not be saved: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Handles saving the clip locally on this device inside the project's Library folder.
  Future<void> _handleRecordedClip(XFile file, int durationSeconds) async {
    int fileSize = 0;
    try {
      fileSize = await file.length();
    } catch (_) {}
    if (fileSize <= 0) {
      try {
        fileSize = await File(file.path).length();
      } catch (_) {}
    }
    var resolvedDurationMs = durationSeconds * 1000;
    try {
      final info = await MediaEngineService.getVideoInfo(file.path);
      if (info.durationMs > 0) {
        resolvedDurationMs = info.durationMs;
      }
    } catch (_) {}
    final displayDurationSeconds = (resolvedDurationMs / 1000).round().clamp(1, 86400);

    final existingItems =
        ref.read(vaultItemsProvider).valueOrNull ?? (await ref.read(vaultItemsProvider.future)) ?? const <VaultItem>[];
    final pieceId = widget.pieceId;
    int takeNumber;
    if (pieceId != null) {
      final existingPieceTakes = existingItems
          .where((i) => i.pieceId == pieceId && i.type == VaultItemType.video)
          .toList();
      final maxTake = existingPieceTakes.fold<int>(0, (m, i) => (i.takeIndex ?? 0) > m ? i.takeIndex! : m);
      takeNumber = (maxTake > existingPieceTakes.length ? maxTake : existingPieceTakes.length) + 1;
    } else if (_folderId != null && _folderId!.isNotEmpty) {
      final existingFolderVideos = existingItems
          .where((i) => i.folderId == _folderId && i.type == VaultItemType.video)
          .length;
      takeNumber = existingFolderVideos + 1;
    } else {
      takeNumber = _savedClips.length + 1;
    }
    final cleanClipTitle = 'Clip $takeNumber';
    final clipFileName = '$cleanClipTitle (${_formatTimecode(resolvedDurationMs)})';

    Future<void> ensureDefaultFolder() async {
      if (_folderId != null && _folderId!.isNotEmpty) return;
      final folderName = (widget.folderName?.trim().isNotEmpty ?? false)
          ? widget.folderName!.trim()
          : 'Shoot · ${DateTime.now().month}/${DateTime.now().day}';
      try {
        final newFolder = await ref.read(vaultFoldersProvider.notifier).createFolder(name: folderName);
        _folderId = newFolder.id;
        _folderName = newFolder.name;
      } catch (_) {}
    }

    String? savedFolderId;
    VaultItem? saved;
    // Saves the take locally ONLY on user's device (no auto-upload to cloud/R2 until user clicks Cloud Upload in folder).
    Future<VaultItem?> saveTake() async {
      if (saved != null) return saved;
      await ensureDefaultFolder();
      try {
        final item = await ref.read(vaultItemsProvider.notifier).addItem(
              folderId: _folderId,
              name: clipFileName,
              type: VaultItemType.video,
              localPath: file.path,
              mimeType: 'video/mp4',
              compressionStatus: 'none',
              fileSizeBytes: fileSize,
              durationMs: resolvedDurationMs,
              tags: ['take-$takeNumber', 'teleprompter', 'local-only'],
              pieceId: pieceId,
              takeIndex: pieceId == null ? null : takeNumber,
              syncToCloud: false,
            );
        saved = item;
        savedFolderId = _folderId;
        if (mounted) setState(() => _savedClips.add(item));
        return item;
      } catch (e) {
        if (mounted) showError(context, 'The clip could not be saved: ${errorText(e)}');
        return null;
      }
    }

    // If app was backgrounded during stop (e.g., screen locked while shooting), persist locally right away so clip isn't lost.
    if (!_appResumed) {
      await saveTake();
      return;
    }

    Future<VaultFolder?> pickFolderWithSearch(BuildContext hostContext) async {
      final searchCtl = TextEditingController();
      final newFolderCtl = TextEditingController();
      bool showCreateRow = false;
      bool creatingFolder = false;

      Future<void> createAndPick(
        BuildContext dialogCtx,
        void Function(void Function()) setPickerState,
        String rawName,
      ) async {
        final clean = rawName.trim();
        if (clean.isEmpty) {
          showError(dialogCtx, 'Enter a folder name.');
          return;
        }
        setPickerState(() => creatingFolder = true);
        try {
          final created = await ref.read(vaultFoldersProvider.notifier).createFolder(
                name: clean,
                colorValue: 0xFF18181B,
              );
          if (dialogCtx.mounted) Navigator.of(dialogCtx).pop(created);
        } catch (e) {
          if (dialogCtx.mounted) {
            setPickerState(() => creatingFolder = false);
            showError(dialogCtx, errorText(e));
          }
        }
      }

      try {
        return await showModalBottomSheet<VaultFolder>(
          context: hostContext,
          useRootNavigator: true,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (pickerCtx) {
            return StatefulBuilder(
              builder: (ctx, setPickerState) {
                final allFolders = ref.read(vaultFoldersProvider).valueOrNull ?? [];
                final query = searchCtl.text.trim();
                final queryLower = query.toLowerCase();
                final filtered = queryLower.isEmpty
                    ? allFolders
                    : allFolders.where((f) => f.name.toLowerCase().contains(queryLower)).toList();

                return Container(
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.78),
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.lg,
                    MediaQuery.of(ctx).viewInsets.bottom + AppSpacing.lg,
                  ),
                  decoration: AppDecorations.sheet(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AppSheetGrabHandle(),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Select or Create Folder',
                              style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
                            ),
                          ),
                          FilledButton.tonalIcon(
                            key: const ValueKey('camera.toggleNewFolder'),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: const Size(0, 34),
                            ),
                            icon: Icon(
                              showCreateRow ? Icons.close_rounded : Icons.create_new_folder_rounded,
                              size: 16,
                            ),
                            label: Text(
                              showCreateRow ? 'Cancel' : 'New Folder',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                            onPressed: creatingFolder
                                ? null
                                : () => setPickerState(() {
                                      showCreateRow = !showCreateRow;
                                      if (showCreateRow && newFolderCtl.text.isEmpty && query.isNotEmpty) {
                                        newFolderCtl.text = query;
                                      }
                                    }),
                          ),
                        ],
                      ),
                      if (showCreateRow) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const ValueKey('camera.newFolderInput'),
                                controller: newFolderCtl,
                                autofocus: true,
                                maxLength: 64,
                                textInputAction: TextInputAction.done,
                                onSubmitted: creatingFolder
                                    ? null
                                    : (v) => createAndPick(ctx, setPickerState, v),
                                decoration: fieldDecoration(
                                  'New folder name…',
                                  prefix: const Icon(Icons.folder_outlined, size: 18),
                                ).copyWith(counterText: ''),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton(
                              key: const ValueKey('camera.createFolderSubmit'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primary,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
                              ),
                              onPressed: creatingFolder
                                  ? null
                                  : () => createAndPick(ctx, setPickerState, newFolderCtl.text),
                              child: creatingFolder
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                    )
                                  : const Text('Create', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextField(
                        controller: searchCtl,
                        onChanged: (_) => setPickerState(() {}),
                        decoration: fieldDecoration(
                          'Search folders...',
                          prefix: const Icon(Icons.search_rounded, size: 18),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Flexible(
                        child: filtered.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.symmetric(vertical: 20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('No folders found', style: AppTextStyles.caption(AppTheme.textSecondary)),
                                    if (query.isNotEmpty) ...[
                                      const SizedBox(height: 10),
                                      FilledButton.tonalIcon(
                                        icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                                        label: Text('Create "$query"'),
                                        onPressed: creatingFolder
                                            ? null
                                            : () => createAndPick(ctx, setPickerState, query),
                                      ),
                                    ],
                                  ],
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                itemCount: filtered.length,
                                separatorBuilder: (_, _) => const SizedBox(height: 6),
                                itemBuilder: (_, idx) {
                                  final folder = filtered[idx];
                                  final isCurrent = folder.id == _folderId;
                                  return ListTile(
                                    shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                                    tileColor: isCurrent
                                        ? AppTheme.primary.withValues(alpha: 0.14)
                                        : AppTheme.surface,
                                    leading: Icon(
                                      Icons.folder_rounded,
                                      color: isCurrent ? AppTheme.primary : AppTheme.textPrimary,
                                    ),
                                    title: Text(
                                      folder.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                                        color: AppTheme.textPrimary,
                                      ),
                                    ),
                                    trailing: isCurrent
                                        ? Icon(Icons.check_circle_rounded, color: AppTheme.primary, size: 20)
                                        : null,
                                    onTap: () => Navigator.of(ctx).pop(folder),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      } finally {
        searchCtl.dispose();
        newFolderCtl.dispose();
      }
    }

    // Show simplified 2-step post-recording action sheet: Save | Retake | Shoot Next Clip
    if (!mounted) return;
    final hasStickyFolder = _folderId != null && _folderId!.trim().isNotEmpty;

    await showPostShootClipSheet(
      context,
      clipTitle: cleanClipTitle,
      durationSeconds: displayDurationSeconds,
      initialActiveFolderName: hasStickyFolder ? _folderName : null,
      onSaveToActiveFolder: !hasStickyFolder
          ? null
          : () async {
              final item = await saveTake();
              if (item != null && mounted) {
                showInfo(context, '$cleanClipTitle saved locally in "${_folderName ?? 'Folder'}"');
              }
              return item != null ? (_folderName ?? 'Folder') : null;
            },
      onRetake: () {
        try {
          File(file.path).deleteSync();
        } catch (_) {}
        if (mounted) setState(() => _seconds = 0);
        if (_scrollCtl.hasClients) _scrollCtl.jumpTo(0);
      },
      onShootNextClip: () async {
        final item = await saveTake();
        if (item == null) return false;
        if (mounted) {
          setState(() => _seconds = 0);
          if (_folderName != null && _folderName!.trim().isNotEmpty) {
            showInfo(context, '$cleanClipTitle saved locally to $_folderName');
          }
        }
        if (_scrollCtl.hasClients) _scrollCtl.jumpTo(0);
        return true;
      },
      onAddToFolder: (pickerHostCtx) async {
        final picked = await pickFolderWithSearch(pickerHostCtx);
        if (picked == null) return null;
        _folderId = picked.id;
        _folderName = picked.name;
        if (saved != null) {
          if (savedFolderId != picked.id) {
            await ref.read(vaultItemsProvider.notifier).moveItem(saved!.id, picked.id);
            savedFolderId = picked.id;
          }
          if (mounted) showInfo(context, 'Saved locally to ${picked.name}');
          return picked.name;
        }
        final item = await saveTake();
        if (item != null && mounted) {
          showInfo(context, 'Saved locally to ${picked.name}');
        }
        return item != null ? picked.name : null;
      },
      onSaveToPhone: () async {
        return GallerySaver.saveVideo(
          file.path,
          name: 'Trimqa_${DateTime.now().millisecondsSinceEpoch}.mp4',
        );
      },
      onEditVideo: () async {
        if (await saveTake() == null) return false;
        if (!mounted) return false;
        await showEditDestinationSheet(
          context,
          ref,
          localVideoPath: file.path,
          projectId: widget.projectId,
          pieceId: widget.pieceId,
          initialDurationSec: displayDurationSeconds > 5 ? displayDurationSeconds : 30,
        );
        return true;
      },
      onOpenInstagramEdits: () async {
        if (await saveTake() == null) return;
        await DeviceMediaHandoffService.openVideoInExternalApp(
          file.path,
          preferInstagramEdits: true,
          title: clipFileName,
        );
      },
    );
  }

  /// Live in-camera script editor modal
  void _openScriptEditor() {
    final hookCtl = TextEditingController(text: _hook ?? '');
    final scriptCtl = TextEditingController(text: _script ?? '');

    showModalBottomSheet(
      context: context,
    useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceElevated,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.edit_note_rounded, color: AppTheme.accent),
                const SizedBox(width: 8),
                const Text('Teleprompter Script', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.content_paste_rounded, size: 14),
                  label: const Text('Paste'),
                  onPressed: () async {
                    final d = await Clipboard.getData('text/plain');
                    if (d?.text != null) scriptCtl.text = d!.text!;
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: hookCtl,
              decoration: fieldDecoration('Hook (optional)'),
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: scriptCtl,
              maxLines: 6,
              decoration: fieldDecoration('Paste or edit script...'),
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                setState(() {
                  _hook = hookCtl.text.trim().isEmpty ? null : hookCtl.text.trim();
                  _script = scriptCtl.text.trim().isEmpty ? null : scriptCtl.text.trim();
                });
                Navigator.of(ctx).pop();
              },
              child: const Text('Update Prompter'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cam = _cam;
    final mono = GoogleFonts.jetBrainsMono(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // ── Camera Preview ──
          if (cam != null && cam.value.isInitialized)
            Center(child: CameraPreview(cam))
          else if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: ErrorView(error: _error!, compact: true, onRetry: _init),
              ),
            )
          else
            Center(child: CircularProgressIndicator(color: AppTheme.primary)),

          // ── Camera Overlay UI ──
          SafeArea(
            child: Column(
              children: [
                // Top App Bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    children: [
                      // Close button
                      IconButton(
                        tooltip: 'Exit Camera',
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black54,
                          minimumSize: const Size(38, 38),
                          padding: const EdgeInsets.all(8),
                        ),
                        onPressed: _recording ? null : () => context.pop(),
                        icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                      ),
                      const SizedBox(width: 6),

                      // Folder pill (Expanded with ClipRect so it never overflows on narrow devices)
                      if (_folderName != null && _folderName!.isNotEmpty) ...[
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.folder_rounded, size: 13, color: Color(0xFF818CF8)),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        _folderName!,
                                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (_savedClips.isNotEmpty) ...[
                                      const SizedBox(width: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                        decoration: BoxDecoration(color: AppTheme.success, borderRadius: BorderRadius.circular(6)),
                                        child: Text(
                                          '${_savedClips.length}',
                                          style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ] else
                        const Spacer(),

                      // Timer pill (Always visible and centered)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(10),
                          border: _recording ? Border.all(color: AppTheme.error.withValues(alpha: 0.6)) : null,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_recording)
                              Container(
                                width: 8,
                                height: 8,
                                margin: const EdgeInsets.only(right: 5),
                                decoration: BoxDecoration(color: AppTheme.error, shape: BoxShape.circle),
                              ),
                            Text(
                              '${(_seconds ~/ 60).toString().padLeft(2, '0')}:${(_seconds % 60).toString().padLeft(2, '0')}',
                              style: mono.copyWith(fontSize: 12),
                            ),
                          ],
                        ),
                      ),

                      const Spacer(),

                      // Right Action Group: Prompter eye, script edit, flip camera
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_hasScript) ...[
                            IconButton(
                              tooltip: _prompterVisible ? 'Hide Prompter' : 'Show Prompter',
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.black54,
                                minimumSize: const Size(38, 38),
                                padding: const EdgeInsets.all(8),
                              ),
                              onPressed: () => setState(() => _prompterVisible = !_prompterVisible),
                              icon: Icon(
                                _prompterVisible ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                                color: Colors.white,
                                size: 19,
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          IconButton(
                            tooltip: 'Edit Script',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.black54,
                              minimumSize: const Size(38, 38),
                              padding: const EdgeInsets.all(8),
                            ),
                            onPressed: _recording ? null : _openScriptEditor,
                            icon: const Icon(Icons.edit_note_rounded, color: Colors.white, size: 20),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Switch camera',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.black54,
                              minimumSize: const Size(38, 38),
                              padding: const EdgeInsets.all(8),
                            ),
                            onPressed: _cameras.length > 1 && !_recording ? _flip : null,
                            icon: const Icon(Icons.flip_camera_ios_rounded, color: Colors.white, size: 19),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // ── Prompter Script Overlay ──
                if (_hasScript && _prompterVisible)
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.52),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Stack(
                        children: [
                          GestureDetector(
                            onTap: _togglePrompterPause,
                            child: ListView(
                              controller: _scrollCtl,
                              padding: const EdgeInsets.fromLTRB(16, 20, 16, 240),
                              children: [
                                if (_hook?.trim().isNotEmpty ?? false) ...[
                                  Text(
                                    'HOOK · EYE CONTACT AT LENS',
                                    style: TextStyle(
                                      color: AppTheme.accentBlue,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 11,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _hook!,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: _fontSize + 4,
                                      fontWeight: FontWeight.w900,
                                      height: 1.25,
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  Divider(color: Colors.white24, height: 1),
                                  const SizedBox(height: 18),
                                ],
                                if (_script?.trim().isNotEmpty ?? false)
                                  Text(
                                    _script!,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: _fontSize,
                                      height: 1.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                              ],
                            ),
                          ),

                          // Floating prompter indicator (Pause/Resume badge)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: InkWell(
                              onTap: _togglePrompterPause,
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: _prompterPaused ? Colors.amber.withValues(alpha: 0.9) : Colors.black54,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _prompterPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                                      size: 14,
                                      color: _prompterPaused ? Colors.black : Colors.white,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      _prompterPaused ? 'PAUSED' : 'SCROLLING',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.bold,
                                        color: _prompterPaused ? Colors.black : Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (!_hasScript)
                  Expanded(
                    child: Center(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.black54,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: const BorderSide(color: Colors.white24),
                          ),
                        ),
                        icon: const Icon(Icons.note_add_rounded, size: 18),
                        label: const Text('Paste Script for Teleprompter'),
                        onPressed: _openScriptEditor,
                      ),
                    ),
                  )
                else
                  const Spacer(),

                // ── Live Prompter Speed & Font Controls ──
                if (_hasScript)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.speed_rounded, color: Colors.white70, size: 16),
                          const SizedBox(width: 6),
                          Text(
                            '${_speed.toStringAsFixed(1)}x',
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                          Expanded(
                            child: Slider(
                              value: _speed,
                              min: 0.4,
                              max: 3.0,
                              divisions: 26,
                              activeColor: AppTheme.primary,
                              inactiveColor: Colors.white24,
                              onChanged: (v) => setState(() => _speed = v),
                            ),
                          ),
                          // Font Size controls
                          InkWell(
                            onTap: () => setState(() => _fontSize = (_fontSize - 2).clamp(16.0, 32.0)),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              child: Text('A-', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 12)),
                            ),
                          ),
                          InkWell(
                            onTap: () => setState(() => _fontSize = (_fontSize + 2).clamp(16.0, 32.0)),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              child: Text('A+', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // ── Shutter Button ──
                Padding(
                  padding: const EdgeInsets.only(bottom: 20, top: 6),
                  child: Semantics(
                    button: true,
                    label: _recording ? 'Stop recording' : 'Start recording',
                    child: GestureDetector(
                      onTap: cam == null || _busy ? null : (_recording ? _stop : _start),
                      child: Container(
                        width: 78,
                        height: 78,
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 4),
                        ),
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: _recording ? 30 : 62,
                            height: _recording ? 30 : 62,
                            decoration: BoxDecoration(
                              color: AppTheme.error,
                              borderRadius: BorderRadius.circular(_recording ? 8 : 40),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the clean, minimal post-recording bottom sheet (`Save`, `Retake`, `Shoot Next Clip`).
String _formatTimecode(int ms) {
  final secs = (ms / 1000).round().clamp(0, 86400);
  final m = (secs ~/ 60).toString().padLeft(2, '0');
  final s = (secs % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// The sheet stays locked (`isDismissible: false`, `enableDrag: false`) until the clip is saved
/// (or retaken), and `Shoot Next Clip` unlocks once a folder has been saved to in the session.
Future<void> showPostShootClipSheet(
  BuildContext context, {
  required String clipTitle,
  required int durationSeconds,
  required VoidCallback onRetake,
  required Future<bool> Function() onShootNextClip,
  required Future<String?> Function(BuildContext pickerHostCtx) onAddToFolder,
  required Future<bool> Function() onSaveToPhone,
  required Future<bool> Function() onEditVideo,
  required Future<void> Function() onOpenInstagramEdits,
  Future<String?> Function()? onSaveToActiveFolder,
  String? initialActiveFolderName,
}) {
  final displayDuration = '${durationSeconds}s';
  final formattedDuration = _formatTimecode(durationSeconds * 1000);

  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) {
      bool busyNext = false;
      String? savedFolderName;
      String? activeFolderName = initialActiveFolderName;

      return StatefulBuilder(
        builder: (modalCtx, setModalState) {
          final isClipSaved = savedFolderName != null;
          final hasTargetFolder = savedFolderName != null || activeFolderName != null;
          final canDismiss = isClipSaved && !busyNext;

          return PopScope(
            canPop: canDismiss,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && !isClipSaved) {
                showInfo(modalCtx, 'Save this clip to a folder or tap Retake first.');
              }
            },
            child: SafeArea(
              child: Container(
                padding: AppSpacing.sheetPadding,
                decoration: AppDecorations.sheet(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: AppDecorations.iconBadge(
                            isClipSaved ? AppTheme.success : AppTheme.primary,
                            radius: 12,
                          ),
                          child: Icon(
                            isClipSaved ? Icons.check_circle_rounded : Icons.videocam_rounded,
                            color: isClipSaved ? AppTheme.success : AppTheme.primary,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                clipTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.sheetTitle(AppTheme.textPrimary),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                savedFolderName != null
                                    ? 'Saved in "$savedFolderName" · $formattedDuration'
                                    : (activeFolderName != null
                                        ? 'Target folder: "$activeFolderName" · $formattedDuration'
                                        : 'Unsaved · $formattedDuration'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.caption(
                                  savedFolderName != null ? AppTheme.success : AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppStatPill(
                          label: displayDuration,
                          icon: Icons.timer_outlined,
                          color: AppTheme.primary,
                        ),
                        if (isClipSaved) ...[
                          const SizedBox(width: 6),
                          IconButton(
                            key: const ValueKey('camera.doneAfterSave'),
                            tooltip: 'Done',
                            onPressed: busyNext ? null : () => Navigator.of(modalCtx).pop(),
                            icon: Icon(Icons.check_rounded, color: AppTheme.success, size: 22),
                            style: IconButton.styleFrom(
                              backgroundColor: AppTheme.success.withValues(alpha: 0.14),
                              minimumSize: const Size(36, 36),
                            ),
                          ),
                        ] else if (hasTargetFolder && onSaveToActiveFolder != null) ...[
                          const SizedBox(width: 6),
                          IconButton(
                            key: const ValueKey('camera.saveActiveQuick'),
                            tooltip: 'Save locally & Done',
                            onPressed: busyNext
                                ? null
                                : () async {
                                    setModalState(() => busyNext = true);
                                    final savedName = await onSaveToActiveFolder();
                                    if (!modalCtx.mounted) return;
                                    setModalState(() => busyNext = false);
                                    if (savedName != null && modalCtx.mounted) {
                                      Navigator.of(modalCtx).pop();
                                    }
                                  },
                            icon: Icon(Icons.check_rounded, color: AppTheme.primary, size: 22),
                            style: IconButton.styleFrom(
                              backgroundColor: AppTheme.primary.withValues(alpha: 0.14),
                              minimumSize: const Size(36, 36),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      key: const ValueKey('camera.savePrimary'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                      ),
                      icon: const Icon(Icons.save_alt_rounded, size: 20, color: Colors.white),
                      label: Text(
                        isClipSaved ? 'Saved · More Options' : 'Save',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.white),
                      ),
                      onPressed: busyNext
                          ? null
                          : () async {
                              await showModalBottomSheet<void>(
                                context: modalCtx,
                                useRootNavigator: true,
                                isScrollControlled: true,
                                backgroundColor: Colors.transparent,
                                builder: (_) => _ClipSaveOptionsSheet(
                                  clipTitle: clipTitle,
                                  displayDuration: displayDuration,
                                  initialFolderName: savedFolderName ?? activeFolderName,
                                  initialAlreadySavedInFolder: savedFolderName != null,
                                  onFolderSaved: (name) {
                                    if (modalCtx.mounted) {
                                      setModalState(() {
                                        savedFolderName = name;
                                        activeFolderName = name;
                                      });
                                    }
                                  },
                                  onAddToFolder: onAddToFolder,
                                  onSaveToActiveFolder: onSaveToActiveFolder,
                                  onSaveToPhone: onSaveToPhone,
                                  onEditVideo: () async {
                                    final opened = await onEditVideo();
                                    if (opened && modalCtx.mounted) {
                                      Navigator.of(modalCtx).pop();
                                    }
                                    return opened;
                                  },
                                  onOpenInstagramEdits: onOpenInstagramEdits,
                                ),
                              );
                            },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('camera.retake'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                              side: BorderSide(color: AppTheme.border),
                              shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
                            ),
                            icon: Icon(Icons.replay_rounded, size: 18, color: AppTheme.error),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Retake',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.error),
                              ),
                            ),
                            onPressed: busyNext
                                ? null
                                : () {
                                    Navigator.of(modalCtx).pop();
                                    onRetake();
                                  },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.tonalIcon(
                            key: const ValueKey('camera.shootNext'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
                            ),
                            icon: busyNext
                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                : Icon(hasTargetFolder ? Icons.videocam_rounded : Icons.lock_outline_rounded, size: 18),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Shoot Next Clip',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ),
                            onPressed: (busyNext || !hasTargetFolder)
                                ? null
                                : () async {
                                    setModalState(() => busyNext = true);
                                    final ok = await onShootNextClip();
                                    if (!modalCtx.mounted) return;
                                    setModalState(() => busyNext = false);
                                    if (ok) Navigator.of(modalCtx).pop();
                                  },
                          ),
                        ),
                      ],
                    ),
                    if (!hasTargetFolder) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Save this clip to a folder first to unlock Shoot Next Clip.',
                        textAlign: TextAlign.center,
                        style: AppTextStyles.caption(AppTheme.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

class _ClipSaveOptionsSheet extends StatefulWidget {
  const _ClipSaveOptionsSheet({
    required this.clipTitle,
    required this.displayDuration,
    required this.onAddToFolder,
    required this.onSaveToPhone,
    required this.onEditVideo,
    required this.onOpenInstagramEdits,
    required this.onFolderSaved,
    this.onSaveToActiveFolder,
    this.initialFolderName,
    this.initialAlreadySavedInFolder = false,
  });

  final String clipTitle;
  final String displayDuration;
  final String? initialFolderName;
  final bool initialAlreadySavedInFolder;
  final void Function(String folderName) onFolderSaved;
  final Future<String?> Function(BuildContext pickerHostCtx) onAddToFolder;
  final Future<String?> Function()? onSaveToActiveFolder;
  final Future<bool> Function() onSaveToPhone;
  final Future<bool> Function() onEditVideo;
  final Future<void> Function() onOpenInstagramEdits;

  @override
  State<_ClipSaveOptionsSheet> createState() => _ClipSaveOptionsSheetState();
}

class _ClipSaveOptionsSheetState extends State<_ClipSaveOptionsSheet> {
  bool _savingFolder = false;
  bool _savingPhone = false;
  bool _savedPhone = false;
  bool _openingEdit = false;
  bool _openingExternal = false;
  late String? _folderName = widget.initialFolderName;
  late bool _savedInFolder = widget.initialAlreadySavedInFolder;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: AppSpacing.sheetPadding,
        decoration: AppDecorations.sheet(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppSheetGrabHandle(),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Save ${widget.clipTitle}', style: AppTextStyles.sheetTitle(AppTheme.textPrimary)),
                      const SizedBox(height: 2),
                      Text(
                        'Choose where to save or edit this clip',
                        style: AppTextStyles.caption(AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                AppStatPill(
                  label: widget.displayDuration,
                  icon: Icons.timer_outlined,
                  color: AppTheme.primary,
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: const ValueKey('camera.closeSaveOptions'),
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, size: 20, color: AppTheme.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_folderName != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: AppDecorations.statusBanner(
                  _savedInFolder ? AppTheme.success : AppTheme.primary,
                  radius: AppRadius.md,
                ),
                child: Row(
                  children: [
                    Icon(
                      _savedInFolder ? Icons.check_circle_rounded : Icons.folder_rounded,
                      color: _savedInFolder ? AppTheme.success : AppTheme.primary,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _savedInFolder
                            ? 'Saved in "$_folderName"'
                            : 'Active session folder: "$_folderName"',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _savedInFolder ? AppTheme.success : AppTheme.primary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    if (!_savedInFolder && widget.onSaveToActiveFolder != null)
                      TextButton(
                        key: const ValueKey('camera.changeFolder'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                        ),
                        onPressed: _savingFolder
                            ? null
                            : () async {
                                setState(() => _savingFolder = true);
                                final folderName = await widget.onAddToFolder(context);
                                if (!mounted) return;
                                setState(() {
                                  _savingFolder = false;
                                  if (folderName != null) {
                                    _folderName = folderName;
                                    _savedInFolder = true;
                                    widget.onFolderSaved(folderName);
                                  }
                                });
                              },
                        child: const Text('Change', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            // Row 1: Add Clip to Folder | Edit Video
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    key: const ValueKey('camera.addToFolder'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 46),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                    ),
                    icon: _savingFolder
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.create_new_folder_rounded, size: 18, color: Colors.white),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _savingFolder
                            ? 'Saving...'
                            : (_savedInFolder
                                ? 'Change Folder'
                                : (_folderName != null && widget.onSaveToActiveFolder != null
                                    ? 'Save to "$_folderName"'
                                    : 'Add Clip to Folder')),
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                      ),
                    ),
                    onPressed: _savingFolder
                        ? null
                        : () async {
                            setState(() => _savingFolder = true);
                            final folderName = (!_savedInFolder &&
                                    _folderName != null &&
                                    widget.onSaveToActiveFolder != null)
                                ? await widget.onSaveToActiveFolder!()
                                : await widget.onAddToFolder(context);
                            if (!mounted) return;
                            setState(() {
                              _savingFolder = false;
                              if (folderName != null) {
                                _folderName = folderName;
                                _savedInFolder = true;
                                widget.onFolderSaved(folderName);
                              }
                            });
                          },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('camera.editVideo'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 46),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                    ),
                    icon: _openingEdit
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.movie_edit, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Edit Video',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                    onPressed: _openingEdit
                        ? null
                        : () async {
                            setState(() => _openingEdit = true);
                            if (mounted) Navigator.of(context).pop();
                            await widget.onEditVideo();
                          },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Row 2: Save to Phone | Share icon button
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: OutlinedButton.icon(
                    key: const ValueKey('camera.saveToGallery'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 46),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
                    ),
                    icon: _savingPhone
                        ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(
                            _savedPhone ? Icons.download_done_rounded : Icons.download_rounded,
                            size: 18,
                            color: _savedPhone ? AppTheme.success : AppTheme.textPrimary,
                          ),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _savedPhone
                            ? 'Saved to Phone'
                            : (_savingPhone ? 'Saving to Phone…' : 'Save to Phone'),
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                    ),
                    onPressed: (_savingPhone || _savedPhone)
                        ? null
                        : () async {
                            setState(() => _savingPhone = true);
                            try {
                              final ok = await widget.onSaveToPhone();
                              if (!context.mounted) return;
                              setState(() {
                                _savingPhone = false;
                                _savedPhone = ok;
                              });
                              if (ok) {
                                showSuccess(context, 'Video saved to your phone gallery (Movies/Trimqa).');
                              }
                            } catch (_) {
                              if (!context.mounted) return;
                              setState(() => _savingPhone = false);
                              showError(context, 'Could not save video to your gallery. Please check storage permissions and try again.');
                            }
                          },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 1,
                  child: Semantics(
                    label: 'Share',
                    button: true,
                    child: Tooltip(
                      message: 'Share',
                      child: OutlinedButton(
                        key: const ValueKey('camera.openInstagramEdits'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 46),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                          side: BorderSide(color: AppTheme.border),
                          shape: RoundedRectangleBorder(borderRadius: AppRadius.smAll),
                        ),
                        onPressed: _openingExternal
                            ? null
                            : () async {
                                setState(() => _openingExternal = true);
                                try {
                                  await widget.onOpenInstagramEdits();
                                } catch (e) {
                                  if (context.mounted) showError(context, '$e');
                                } finally {
                                  if (mounted) setState(() => _openingExternal = false);
                                }
                              },
                        child: _openingExternal
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : Icon(Icons.share_rounded, size: 20, color: AppTheme.textPrimary),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
