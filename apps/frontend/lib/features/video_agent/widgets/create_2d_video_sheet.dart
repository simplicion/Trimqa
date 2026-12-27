import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/native_engine/media_engine_service.dart';
import '../../../core/services/active_tasks_service.dart';
import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/vault_item.dart';
import '../../library/library_asset_picker_sheet.dart';
import '../../library/vault_provider.dart';
import '../../studio/video_thumbnails.dart';
import '../data/video_agent_api.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';
import 'character_studio_sheet.dart';
import 'cli_agents_sheet.dart';
import 'editing_style_sheet.dart';
import 'skills_picker_sheet.dart';
import 'video_agent_settings_screen.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

/// How the creator wants to seed the AI 2D Motion Studio render.
enum Create2dInputMode { video, script, voice }

const String kDefaultVideoEnhancePrompt =
    'Enhance my attached video clip with crisp 2D motion graphics, dynamic hook framing, animated visual callout cards, synchronized high-contrast captions, and subtle background pulse while keeping my spoken voice clear.';

const String _kDefaultVoiceVisualsPrompt =
    'Create crisp 2D animated visuals, kinetic typography captions, and motion cards synced accurately to my uploaded voiceover audio.';

/// Composer bottom sheet for queuing a server-side 2D/3D animation video render.
class Create2dVideoSheet extends ConsumerStatefulWidget {
  const Create2dVideoSheet({
    super.key,
    required this.snapshot,
    this.projectId,
    this.calendarPieceId,
    this.initialPrompt,
    this.initialAttachmentPaths,
    this.initialVoiceMode,
    this.initialDurationSec,
    this.initialInputMode,
  });

  final VideoAgentAccountsSnapshot snapshot;
  final String? projectId;
  final String? calendarPieceId;
  final String? initialPrompt;
  final List<String>? initialAttachmentPaths;
  final String? initialVoiceMode;
  final int? initialDurationSec;
  final Create2dInputMode? initialInputMode;

  @visibleForTesting
  static Future<List<String>> Function(List<String> allowedExtensions)? testPickFilesOverride;

  static Future<VideoRenderJob?> show(
    BuildContext context, {
    required VideoAgentAccountsSnapshot snapshot,
    String? projectId,
    String? calendarPieceId,
    String? initialPrompt,
    List<String>? initialAttachmentPaths,
    String? initialVoiceMode,
    int? initialDurationSec,
    Create2dInputMode? initialInputMode,
  }) {
    return showModalBottomSheet<VideoRenderJob>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => Create2dVideoSheet(
        snapshot: snapshot,
        projectId: projectId,
        calendarPieceId: calendarPieceId,
        initialPrompt: initialPrompt,
        initialAttachmentPaths: initialAttachmentPaths,
        initialVoiceMode: initialVoiceMode,
        initialDurationSec: initialDurationSec,
        initialInputMode: initialInputMode,
      ),
    );
  }

  @override
  ConsumerState<Create2dVideoSheet> createState() => _Create2dVideoSheetState();
}

class _Create2dVideoSheetState extends ConsumerState<Create2dVideoSheet> {
  late VideoAgentProvider _selectedProvider;
  late Create2dInputMode _inputMode;
  late final TextEditingController _promptController;
  String _aspectRatio = '9:16';
  int? _durationSec;
  String _stylePreset = 'clean_white_orange';
  VideoAgentEditingStyle? _selectedCustomStyle;
  bool _appliedDefaultStyle = false;
  bool _voiceCustomizedByUser = false;
  String _voiceMode = 'ai_voice';
  String _voiceId = 'ryan';
  bool _enhanceMedia = true;
  bool _stabilizeVolume = true;
  String _upscaleQuality = 'hd_1080';
  VideoAgentCharacter? _speakingCharacter;
  bool _useStockImages = false;
  bool _useBackgroundMusic = false;
  bool _useSoundEffects = false;
  bool _useVideoEffects = false;
  final _voiceStyleController = TextEditingController();
  Set<String> _selectedSkillIds = {
    'builtin:reel-caption-sync-engine',
    'builtin:2d-animation',
  };
  final List<_PendingAttachment> _pendingAttachments = [];
  final StreamController<double> _uploadProgressController = StreamController<double>.broadcast();
  bool _handedOffToBackground = false;
  String? _error;
  VideoRenderJob? _activeJob;
  Timer? _pollTimer;

  void _refreshAttachmentsUi([VoidCallback? fn]) {
    if (!mounted) return;
    if (fn != null) {
      setState(fn);
    } else {
      setState(() {});
    }
  }

  void _removeAttachment(_PendingAttachment item) {
    item.cancelled = true;
    _refreshAttachmentsUi(() => _pendingAttachments.remove(item));
  }

  static const _maxVideos = 12;
  static const _maxImages = 10;
  static const _maxAudios = 5;
  static const _maxTotalAttachments = 24;
  static const _maxTotalBytes = 1024 * 1024 * 1024;
  static const _maxVideoBytes = 300 * 1024 * 1024;
  // Compress on-device before upload only when a single video approaches/exceeds the 300 MB upload
  // limit (or a multi-clip batch > 600 MB); normal clips (<= 280 MB) upload directly 0% -> 100%.
  static const _compressThresholdBytes = 280 * 1024 * 1024;
  static const _batchCompressThresholdBytes = 600 * 1024 * 1024;
  static const _compressTargetBytes = 280 * 1024 * 1024;
  static const _maxImageBytes = 2 * 1024 * 1024;
  static const _maxAudioBytes = 10 * 1024 * 1024;

  static const _videoExts = {'mp4', 'mov', 'webm', 'mkv', 'm4v'};
  static const _imageExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'svg'};
  static const _audioExts = {'mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac', 'opus'};

  static const _builtInStylePresets = [
    ('clean_white_orange', 'White & Orange (Default)'),
    ('kinetic_explainer', 'Kinetic Explainer'),
    ('3d_studio', '3D Studio (PBR)'),
    ('data_story', 'Animated Charts'),
    ('saas_demo', 'SaaS Product'),
    ('minimal_editorial', 'Editorial'),
  ];

  static String _normalizeVoiceMode(String? raw) {
    return switch (raw?.trim()) {
      'audio_file' || 'custom_audio' => 'custom_audio',
      'original_audio' => 'original_audio',
      'silent' => 'silent',
      'ai_voice' => 'ai_voice',
      _ => 'ai_voice',
    };
  }

  static Create2dInputMode _inferInitialMode({
    Create2dInputMode? explicit,
    List<String>? attachmentPaths,
    String? voiceMode,
  }) {
    if (explicit != null) return explicit;
    if (attachmentPaths != null && attachmentPaths.isNotEmpty) {
      final hasVideo = attachmentPaths.any((p) => _videoExts.contains(p.split('.').last.toLowerCase()));
      if (hasVideo) return Create2dInputMode.video;
      final hasAudio = attachmentPaths.any((p) => _audioExts.contains(p.split('.').last.toLowerCase()));
      if (hasAudio) return Create2dInputMode.voice;
    }
    if (voiceMode == 'custom_audio') return Create2dInputMode.voice;
    if (voiceMode == 'original_audio') return Create2dInputMode.video;
    return Create2dInputMode.script;
  }

  @override
  void initState() {
    super.initState();
    _selectedProvider = widget.snapshot.bestAvailableProvider ?? VideoAgentProvider.antigravity;
    final normalizedVoice = widget.initialVoiceMode != null ? _normalizeVoiceMode(widget.initialVoiceMode) : null;
    _inputMode = _inferInitialMode(
      explicit: widget.initialInputMode,
      attachmentPaths: widget.initialAttachmentPaths,
      voiceMode: normalizedVoice,
    );

    final initialText = widget.initialPrompt?.trim() ?? '';
    _promptController = TextEditingController(
      text: initialText.isNotEmpty
          ? initialText
          : (_inputMode == Create2dInputMode.video ? kDefaultVideoEnhancePrompt : ''),
    );

    if (normalizedVoice != null) {
      _voiceMode = normalizedVoice;
      _voiceCustomizedByUser = true;
    } else {
      _voiceMode = switch (_inputMode) {
        Create2dInputMode.video => 'original_audio',
        Create2dInputMode.voice => 'custom_audio',
        Create2dInputMode.script => 'ai_voice',
      };
    }

    if (widget.initialDurationSec != null) {
      const allowed = [15, 30, 60, 90, 120, 180, 300];
      _durationSec = allowed.firstWhere(
        (d) => d >= widget.initialDurationSec!,
        orElse: () => 300,
      );
    }

    final preAttachments = widget.initialAttachmentPaths;
    if (preAttachments != null && preAttachments.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _enqueueLocalPaths(preAttachments);
      });
    }
  }

  void _selectInputMode(Create2dInputMode mode) {
    if (_inputMode == mode) return;
    setState(() {
      _inputMode = mode;
      _error = null;
      final currentPrompt = _promptController.text.trim();
      if (mode == Create2dInputMode.video) {
        _speakingCharacter = null;
        if (currentPrompt.isEmpty) {
          _promptController.text = kDefaultVideoEnhancePrompt;
        }
        if (!_voiceCustomizedByUser) _voiceMode = 'original_audio';
      } else if (mode == Create2dInputMode.script) {
        if (currentPrompt == kDefaultVideoEnhancePrompt) {
          _promptController.clear();
        }
        if (!_voiceCustomizedByUser) _voiceMode = 'ai_voice';
      } else if (mode == Create2dInputMode.voice) {
        if (currentPrompt == kDefaultVideoEnhancePrompt) {
          _promptController.clear();
        }
        if (!_voiceCustomizedByUser) _voiceMode = 'custom_audio';
      }
    });
  }

  void _emitAggregateUploadProgress() {
    if (_uploadProgressController.isClosed) return;
    final active = _pendingAttachments.where((a) => !a.cancelled && a.error == null).toList();
    if (active.isEmpty) {
      _uploadProgressController.add(1.0);
      return;
    }
    final avg = active.fold<double>(0.0, (sum, a) => sum + (a.uploaded != null ? 1.0 : a.progress)) /
        active.length;
    _uploadProgressController.add(avg.clamp(0.0, 1.0));
  }

  Future<void> _enqueueLocalPaths(List<String> paths) async {
    if (!mounted) return;
    final api = ref.read(videoAgentApiProvider);
    final entries = <({String filename, String ext, int sizeBytes, String? localPath, Uint8List? bytes})>[];
    for (final p in paths) {
      final f = File(p);
      if (!f.existsSync()) continue;
      entries.add((
        filename: p.split(Platform.pathSeparator).last.split('/').last,
        ext: p.split('.').last.toLowerCase(),
        sizeBytes: f.lengthSync(),
        localPath: p,
        bytes: null,
      ));
    }
    await _handleSelectedFiles(api: api, entries: entries);
  }

  Future<void> _handleSelectedFiles({
    required VideoAgentApi api,
    required List<({String filename, String ext, int sizeBytes, String? localPath, Uint8List? bytes})> entries,
  }) async {
    int vCount = _pendingAttachments.where((a) => !a.cancelled && a.category == 'video').length;
    int iCount = _pendingAttachments.where((a) => !a.cancelled && a.category == 'image').length;
    int aCount = _pendingAttachments.where((a) => !a.cancelled && a.category == 'audio').length;
    int totalCount = _pendingAttachments.where((a) => !a.cancelled).length;
    int totalBytes = _pendingAttachments
        .where((a) => !a.cancelled)
        .fold<int>(0, (sum, a) => sum + a.sizeBytes);
    final batchProjectedTotal = totalBytes + entries.fold<int>(0, (sum, e) => sum + e.sizeBytes);
    final canCompressOnDevice = MediaEngineService.testCompressVideoOverride != null || (!kIsWeb && Platform.isAndroid);

    for (final entry in entries) {
      if (totalCount >= _maxTotalAttachments) {
        _refreshAttachmentsUi(() => _error = 'Max $_maxTotalAttachments total attachments allowed.');
        break;
      }
      if (entry.sizeBytes <= 0) {
        _refreshAttachmentsUi(() => _error = '"${entry.filename}" is empty.');
        continue;
      }
      if (totalBytes + entry.sizeBytes > _maxTotalBytes) {
        _refreshAttachmentsUi(
          () => _error = 'Total media exceeds the 1 GB (1024 MB) limit. Please remove or trim a clip.',
        );
        break;
      }

      final ext = entry.ext.toLowerCase();
      if (_videoExts.contains(ext)) {
        if (vCount >= _maxVideos) {
          _refreshAttachmentsUi(() => _error = 'Max $_maxVideos video clips allowed.');
          break;
        }
        vCount++;
        totalCount++;
        totalBytes += entry.sizeBytes;
        final shouldCompress = entry.localPath != null &&
            (entry.sizeBytes > _maxVideoBytes ||
                (canCompressOnDevice &&
                    (entry.sizeBytes > _compressThresholdBytes ||
                        batchProjectedTotal > _batchCompressThresholdBytes)));
        if (shouldCompress) {
          _startCompressAndUploadVideo(
            api: api,
            filename: entry.filename,
            sizeBytes: entry.sizeBytes,
            localPath: entry.localPath!,
            remainingVideoSlots: (_maxVideos - vCount + 1).clamp(1, _maxVideos),
          );
        } else if (entry.sizeBytes > _maxVideoBytes) {
          _refreshAttachmentsUi(
            () => _error = '"${entry.filename}" exceeds 300 MB and no local file path is available for compression.',
          );
        } else {
          _startBackgroundUpload(
            api: api,
            category: 'video',
            filename: entry.filename,
            sizeBytes: entry.sizeBytes,
            localPath: entry.localPath,
            bytes: entry.bytes,
          );
        }
      } else if (_audioExts.contains(ext)) {
        if (aCount >= _maxAudios) {
          _refreshAttachmentsUi(() => _error = 'Max $_maxAudios audio files allowed.');
          break;
        }
        if (entry.sizeBytes > _maxAudioBytes) {
          _refreshAttachmentsUi(() => _error = '"${entry.filename}" exceeds 10 MB limit for audio files.');
          continue;
        }
        aCount++;
        totalCount++;
        totalBytes += entry.sizeBytes;
        _startBackgroundUpload(
          api: api,
          category: 'audio',
          filename: entry.filename,
          sizeBytes: entry.sizeBytes,
          localPath: entry.localPath,
          bytes: entry.bytes,
        );
      } else if (_imageExts.contains(ext)) {
        if (iCount >= _maxImages) {
          _refreshAttachmentsUi(() => _error = 'Max $_maxImages images allowed.');
          break;
        }
        if (entry.sizeBytes > _maxImageBytes) {
          _refreshAttachmentsUi(() => _error = '"${entry.filename}" exceeds 2 MB limit for image files.');
          continue;
        }
        iCount++;
        totalCount++;
        totalBytes += entry.sizeBytes;
        _startBackgroundUpload(
          api: api,
          category: 'image',
          filename: entry.filename,
          sizeBytes: entry.sizeBytes,
          localPath: entry.localPath,
          bytes: entry.bytes,
        );
      } else {
        _refreshAttachmentsUi(() => _error = 'Unsupported format ".$ext" for "${entry.filename}".');
      }
    }
  }

  /// Accepts oversized videos (e.g. 500 MB / 1 GB+), compresses/chunks them on-device
  /// under 300 MB via Media3 Transformer, then uploads via resilient R2 multipart chunks.
  void _startCompressAndUploadVideo({
    required VideoAgentApi api,
    required String filename,
    required int sizeBytes,
    required String localPath,
    required int remainingVideoSlots,
  }) {
    late final _PendingAttachment item;
    final completer = Completer<UploadedVideoAsset>();
    final allAssetsCompleter = Completer<List<UploadedVideoAsset>>();
    completer.future.ignore();
    allAssetsCompleter.future.ignore();
    item = _PendingAttachment(
      id: '${DateTime.now().microsecondsSinceEpoch}_${_pendingAttachments.length}',
      category: 'video',
      filename: filename,
      sizeBytes: sizeBytes,
      uploadFuture: completer.future,
      uploadAllFuture: allAssetsCompleter.future,
      localPath: localPath,
    )..optimizing = true;

    _refreshAttachmentsUi(() {
      _error = null;
      _pendingAttachments.add(item);
    });

    unawaited(() async {
      try {
        final canRunNative = MediaEngineService.testCompressVideoOverride != null || (!kIsWeb && Platform.isAndroid);
        if (!canRunNative) {
          throw Exception('Automatic compression for videos over 300 MB requires Android device encoding.');
        }

        final tempDir = MediaEngineService.testVoiceoverDirOverride != null
            ? Directory(MediaEngineService.testVoiceoverDirOverride!)
            : await getTemporaryDirectory();
        final outDir = Directory('${tempDir.path}/trimqa_upload_opt');
        if (!outDir.existsSync()) outDir.createSync(recursive: true);
        final baseName = filename.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
        final destPath = '${outDir.path}/${DateTime.now().millisecondsSinceEpoch}_$baseName.mp4';

        final compressed = await MediaEngineService.compressVideoForUpload(
          sourcePath: localPath,
          destPath: destPath,
          maxBytes: _compressTargetBytes,
          maxChunks: remainingVideoSlots,
          onProgress: (p) {
            if (item.cancelled) return;
            item.optimizeProgress = p.clamp(0.0, 1.0);
            item.progress = (p * 0.45).clamp(0.0, 0.45);
            _emitAggregateUploadProgress();
            _refreshAttachmentsUi();
          },
        );

        if (item.cancelled) {
          final err = Exception('Upload cancelled.');
          if (!completer.isCompleted) completer.completeError(err);
          if (!allAssetsCompleter.isCompleted) allAssetsCompleter.completeError(err);
          return;
        }

        final paths = compressed.paths;
        if (paths.isEmpty) {
          throw Exception('Video optimization produced no output files.');
        }

        // First segment reuses the primary attachment tile; any extra segments attach automatically
        // and are awaited together in uploadAllFuture before backend job creation runs.
        item.optimizing = false;
        item.optimizeProgress = 1.0;
        if (!kIsWeb && Platform.isAndroid && paths.length == 1 && (item.nativeTaskId == null || item.nativeTaskId!.isEmpty)) {
          item.nativeTaskId = 'studio_cmp_${item.id}';
        }

        final extraSegmentFutures = <Future<UploadedVideoAsset>>[];
        for (int idx = 1; idx < paths.length; idx++) {
          final segPath = paths[idx];
          final segFile = File(segPath);
          final segSize = await segFile.length();
          final segName = segPath.split(Platform.pathSeparator).last.split('/').last;
          final child = _startBackgroundUpload(
            api: api,
            category: 'video',
            filename: segName,
            sizeBytes: segSize,
            localPath: segPath,
            isAutoChildSegment: true,
          );
          extraSegmentFutures.add(child.uploadFuture);
        }

        final firstPath = paths.first;
        final firstName = paths.length > 1
            ? firstPath.split(Platform.pathSeparator).last.split('/').last
            : (filename.toLowerCase().endsWith('.mp4') ? filename : '$filename.mp4');

        final uploaded = await api.uploadAttachment(
          filePath: firstPath,
          filename: firstName,
          nativeTaskId: item.nativeTaskId,
          onProgress: (sent, total) {
            if (item.cancelled || total <= 0) return;
            item.progress = (0.45 + (sent / total) * 0.55).clamp(0.45, 1.0);
            _emitAggregateUploadProgress();
            _refreshAttachmentsUi();
          },
        );
        item.progress = 1.0;
        item.uploaded = uploaded;
        item.allUploaded = [uploaded];
        _emitAggregateUploadProgress();
        if (!completer.isCompleted) completer.complete(uploaded);
        _refreshAttachmentsUi();

        final extraUploaded = extraSegmentFutures.isEmpty
            ? const <UploadedVideoAsset>[]
            : await Future.wait(extraSegmentFutures);
        item.allUploaded = [uploaded, ...extraUploaded];
        if (!allAssetsCompleter.isCompleted) {
          allAssetsCompleter.complete(item.allUploaded!);
        }
      } catch (e) {
        item.optimizing = false;
        item.error = errorText(e);
        if (!completer.isCompleted) completer.completeError(e);
        if (!allAssetsCompleter.isCompleted) allAssetsCompleter.completeError(e);
        _refreshAttachmentsUi();
      }
    }());
  }

  void _retryAttachment(_PendingAttachment item) {
    if (item.cancelled || item.isAutoChildSegment) return;
    final api = ref.read(videoAgentApiProvider);
    final shouldCompress = item.category == 'video' &&
        item.localPath != null &&
        item.sizeBytes > _compressThresholdBytes;
    _refreshAttachmentsUi(() {
      item.cancelled = true;
      _pendingAttachments.remove(item);
      _error = null;
    });
    if (shouldCompress) {
      final vCount = _pendingAttachments.where((a) => !a.cancelled && a.category == 'video').length;
      _startCompressAndUploadVideo(
        api: api,
        filename: item.filename,
        sizeBytes: item.sizeBytes,
        localPath: item.localPath!,
        remainingVideoSlots: (_maxVideos - vCount).clamp(1, _maxVideos),
      );
    } else {
      _startBackgroundUpload(
        api: api,
        category: item.category,
        filename: item.filename,
        sizeBytes: item.sizeBytes,
        localPath: item.localPath,
        bytes: item.bytes,
      );
    }
  }

  _PendingAttachment _startBackgroundUpload({
    required VideoAgentApi api,
    required String category,
    required String filename,
    required int sizeBytes,
    String? localPath,
    Uint8List? bytes,
    bool isAutoChildSegment = false,
  }) {
    late final _PendingAttachment item;
    final completer = Completer<UploadedVideoAsset>();
    final allFuture = completer.future.then((u) => [u]);
    completer.future.ignore();
    allFuture.ignore();
    final itemId = '${DateTime.now().microsecondsSinceEpoch}_${_pendingAttachments.length}';
    final nativeTaskId = (!kIsWeb && Platform.isAndroid && localPath != null && localPath.isNotEmpty)
        ? 'studio_$itemId'
        : null;
    item = _PendingAttachment(
      id: itemId,
      category: category,
      filename: filename,
      sizeBytes: sizeBytes,
      uploadFuture: completer.future,
      uploadAllFuture: allFuture,
      localPath: localPath,
      bytes: bytes,
      isAutoChildSegment: isAutoChildSegment,
      nativeTaskId: nativeTaskId,
    );
    _refreshAttachmentsUi(() {
      _error = null;
      _pendingAttachments.add(item);
    });
    unawaited(() async {
      try {
        final uploaded = await api.uploadAttachment(
          filePath: localPath ?? '',
          fileBytes: bytes,
          filename: filename,
          nativeTaskId: nativeTaskId,
          onProgress: (sent, total) {
            if (item.cancelled || total <= 0) return;
            item.progress = (sent / total).clamp(0.0, 1.0);
            _emitAggregateUploadProgress();
            _refreshAttachmentsUi();
          },
        );
        item.progress = 1.0;
        item.uploaded = uploaded;
        item.allUploaded = [uploaded];
        _emitAggregateUploadProgress();
        if (!completer.isCompleted) completer.complete(uploaded);
        _refreshAttachmentsUi();
      } catch (e) {
        item.error = errorText(e);
        if (!completer.isCompleted) completer.completeError(e);
        _refreshAttachmentsUi();
      }
    }());
    return item;
  }

  void _applyCustomStyle(VideoAgentEditingStyle style) {
    setState(() {
      _selectedCustomStyle = style;
      _stylePreset = style.name;
      if (style.defaultSkillIds.isNotEmpty) {
        _selectedSkillIds = {
          'builtin:reel-caption-sync-engine',
          'builtin:2d-animation',
          ...style.defaultSkillIds,
        };
      }
      if (style.preferredAspectRatio != null &&
          const {'9:16', '16:9', '1:1'}.contains(style.preferredAspectRatio)) {
        _aspectRatio = style.preferredAspectRatio!;
      }
      if (widget.initialVoiceMode == null &&
          !_voiceCustomizedByUser &&
          style.preferredVoiceMode != null &&
          const {'ai_voice', 'original_audio', 'custom_audio', 'silent'}
              .contains(style.preferredVoiceMode)) {
        _voiceMode = style.preferredVoiceMode!;
      }
      if (style.preferredVoiceId != null && kAllowedVideoVoiceIds.contains(style.preferredVoiceId)) {
        _voiceId = style.preferredVoiceId!;
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    if (!_handedOffToBackground && !_uploadProgressController.isClosed) {
      unawaited(_uploadProgressController.close());
    }
    _promptController.dispose();
    _voiceStyleController.dispose();
    super.dispose();
  }

  void _startPolling(String jobId) {
    _pollTimer?.cancel();
    final effectiveProjectId = widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      try {
        final updated = await ref.read(videoAgentApiProvider).getJob(jobId, projectId: effectiveProjectId);
        if (!mounted) return;
        setState(() => _activeJob = updated);
        if (!updated.isActive) {
          _pollTimer?.cancel();
          ref.invalidate(videoRenderJobsProvider);
          ref.invalidate(videoAgentAccountsProvider);
        }
      } catch (_) {}
    });
  }

  Future<void> _openEngineSelector() async {
    final effectiveProjectId = widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);
    final picked = await CliAgentsManagerSheet.showSelector(
      context,
      projectId: effectiveProjectId,
      selectedProvider: _selectedProvider,
    );
    if (picked != null && mounted) {
      ref.invalidate(videoAgentAccountsProvider);
      setState(() => _selectedProvider = picked);
    }
  }

  Future<void> _pickAttachments({List<String>? allowedExtensions}) async {
    final exts = allowedExtensions ?? [..._videoExts, ..._imageExts, ..._audioExts];
    final testPicker = Create2dVideoSheet.testPickFilesOverride;
    if (testPicker != null) {
      try {
        final pickedPaths = await testPicker(exts);
        if (pickedPaths.isEmpty) return;
        await _enqueueLocalPaths(pickedPaths);
      } catch (e) {
        _refreshAttachmentsUi(() => _error = errorText(e));
      }
      return;
    }

    // Open the centralized Library File Selector Bottom Sheet so users attach
    // files stored/uploaded in their 2 GB Library without duplicate uploads.
    final selected = await LibraryAssetPickerSheet.show(
      context,
      allowedTypes: {
        VaultItemType.video,
        VaultItemType.image,
        VaultItemType.audio,
        if (_inputMode == Create2dInputMode.script) VaultItemType.note,
      },
      multiSelect: true,
      title: 'Select Media from Library',
    );
    if (!mounted || selected == null || selected.isEmpty) return;

    await _attachLibraryItems(selected);
  }

  Future<void> _attachLibraryItems(List<VaultItem> items) async {
    final api = ref.read(videoAgentApiProvider);
    final localFallbackEntries = <({String filename, String ext, int sizeBytes, String? localPath, Uint8List? bytes})>[];

    for (final it in items) {
      if (it.type == VaultItemType.note) {
        final noteText = (it.noteContent ?? '').trim();
        if (noteText.isNotEmpty) {
          final existing = _promptController.text.trim();
          _promptController.text = existing.isEmpty ? noteText : '$existing\n\n$noteText';
        }
        continue;
      }

      if (it.r2Key != null && it.r2Key!.isNotEmpty && it.r2Url != null && it.r2Url!.isNotEmpty) {
        final category = switch (it.type) {
          VaultItemType.video => 'video',
          VaultItemType.audio => 'audio',
          VaultItemType.image => 'image',
          _ => 'video',
        };
        final ready = UploadedVideoAsset(
          key: it.r2Key!,
          url: it.r2Url!,
          category: category,
          filename: it.name,
          mimeType: it.mimeType ?? (category == 'video' ? 'video/mp4' : category == 'audio' ? 'audio/mpeg' : 'image/jpeg'),
          sizeBytes: it.fileSizeBytes > 0 ? it.fileSizeBytes : 1024,
        );
        final attachment = _PendingAttachment(
          id: 'lib_${it.id}_${DateTime.now().microsecondsSinceEpoch}',
          category: category,
          filename: it.name,
          sizeBytes: ready.sizeBytes,
          uploadFuture: Future.value(ready),
          uploadAllFuture: Future.value([ready]),
          localPath: it.localPath,
        )
          ..progress = 1.0
          ..uploaded = ready
          ..allUploaded = [ready];
        _refreshAttachmentsUi(() {
          _error = null;
          _pendingAttachments.add(attachment);
        });
        continue;
      }

      // If this Library asset is actively uploading to R2 right now, await that existing
      // upload future instead of starting a redundant duplicate upload.
      final activeLibFuture = VaultItemsNotifier.activeUploadFor(it.id);
      if (activeLibFuture != null) {
        final category = switch (it.type) {
          VaultItemType.video => 'video',
          VaultItemType.audio => 'audio',
          VaultItemType.image => 'image',
          _ => 'video',
        };
        final completer = Completer<UploadedVideoAsset>();
        final allFuture = completer.future.then((u) => [u]);
        completer.future.ignore();
        allFuture.ignore();
        final attachment = _PendingAttachment(
          id: 'lib_wait_${it.id}_${DateTime.now().microsecondsSinceEpoch}',
          category: category,
          filename: it.name,
          sizeBytes: it.fileSizeBytes > 0 ? it.fileSizeBytes : 1024,
          uploadFuture: completer.future,
          uploadAllFuture: allFuture,
          localPath: it.localPath,
          nativeTaskId: (!kIsWeb && Platform.isAndroid) ? it.id : null,
        )..progress = 0.25;
        _refreshAttachmentsUi(() {
          _error = null;
          _pendingAttachments.add(attachment);
        });
        unawaited(() async {
          try {
            final settled = await activeLibFuture;
            final ready = UploadedVideoAsset(
              key: settled.r2Key ?? '',
              url: settled.r2Url ?? '',
              category: category,
              filename: settled.name,
              mimeType: settled.mimeType ??
                  (category == 'video'
                      ? 'video/mp4'
                      : category == 'audio'
                          ? 'audio/mpeg'
                          : 'image/jpeg'),
              sizeBytes: settled.fileSizeBytes > 0 ? settled.fileSizeBytes : 1024,
            );
            attachment.progress = 1.0;
            attachment.uploaded = ready;
            attachment.allUploaded = [ready];
            _emitAggregateUploadProgress();
            if (!completer.isCompleted) completer.complete(ready);
            _refreshAttachmentsUi();
          } catch (e) {
            attachment.error = errorText(e);
            if (!completer.isCompleted) completer.completeError(e);
            _refreshAttachmentsUi();
          }
        }());
        continue;
      }

      if (it.localPath != null && it.localPath!.isNotEmpty) {
        final f = File(it.localPath!);
        if (await f.exists()) {
          final ext = it.name.contains('.') ? it.name.split('.').last.toLowerCase() : 'mp4';
          localFallbackEntries.add((
            filename: it.name,
            ext: ext,
            sizeBytes: await f.length(),
            localPath: it.localPath,
            bytes: null,
          ));
        }
      }
    }

    if (localFallbackEntries.isNotEmpty) {
      await _handleSelectedFiles(api: api, entries: localFallbackEntries);
    }
  }

  Future<void> _openAdvancedSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => _AdvancedVideoSettingsSheet(
        inputMode: _inputMode,
        aspectRatio: _aspectRatio,
        durationSec: _durationSec,
        stylePreset: _stylePreset,
        selectedCustomStyle: _selectedCustomStyle,
        voiceMode: _voiceMode,
        voiceId: _voiceId,
        voiceStyleController: _voiceStyleController,
        selectedSkillIds: _selectedSkillIds,
        enhanceMedia: _enhanceMedia,
        upscaleQuality: _upscaleQuality,
        stabilizeVolume: _stabilizeVolume,
        speakingCharacter: _speakingCharacter,
        useStockImages: _useStockImages,
        useBackgroundMusic: _useBackgroundMusic,
        useSoundEffects: _useSoundEffects,
        useVideoEffects: _useVideoEffects,
        builtInStylePresets: _builtInStylePresets,
        onAspectRatioChanged: (v) => setState(() => _aspectRatio = v),
        onDurationChanged: (v) => setState(() => _durationSec = v),
        onCustomStyleSelected: _applyCustomStyle,
        onPresetStyleSelected: (preset) {
          setState(() {
            _selectedCustomStyle = null;
            _stylePreset = preset;
            if (preset == '3d_studio') {
              _selectedSkillIds = {
                ..._selectedSkillIds,
                'builtin:3d-pbr-cinematic-engine',
              };
            }
          });
        },
        onSkillsChanged: (next) => setState(() => _selectedSkillIds = next),
        onVoiceModeChanged: (v) => setState(() {
          _voiceCustomizedByUser = true;
          _voiceMode = v;
        }),
        onVoiceIdChanged: (v) => setState(() => _voiceId = v),
        onEnhanceMediaChanged: (v) => setState(() => _enhanceMedia = v),
        onUpscaleQualityChanged: (v) => setState(() => _upscaleQuality = v),
        onStabilizeVolumeChanged: (v) => setState(() => _stabilizeVolume = v),
        onSpeakingCharacterChanged: (c) => setState(() => _speakingCharacter = c),
        onUseStockImagesChanged: (v) => setState(() => _useStockImages = v),
        onUseBackgroundMusicChanged: (v) => setState(() => _useBackgroundMusic = v),
        onUseSoundEffectsChanged: (v) => setState(() => _useSoundEffects = v),
        onUseVideoEffectsChanged: (v) => setState(() => _useVideoEffects = v),
      ),
    );
  }

  String _activeStyleDisplayName() {
    if (_selectedCustomStyle != null) return _selectedCustomStyle!.name;
    return _builtInStylePresets
        .firstWhere((e) => e.$1 == _stylePreset, orElse: () => ('', _stylePreset))
        .$2;
  }

  String _voiceModeSummaryLabel() {
    return switch (_voiceMode) {
      'original_audio' => 'Keep Video Speech',
      'custom_audio' => 'My Audio File',
      'silent' => 'Music / Silent',
      _ => 'AI Voice',
    };
  }

  void _submit() {
    final activeItems = _pendingAttachments.where((a) => !a.cancelled).toList();
    if (activeItems.any((a) => a.error != null)) {
      setState(() => _error = 'Remove failed attachment(s) before creating video.');
      return;
    }

    var prompt = _promptController.text.trim();
    final hasVideo = activeItems.any((a) => a.category == 'video');
    final hasAudio = activeItems.any((a) => a.category == 'audio');

    if (_inputMode == Create2dInputMode.script) {
      if (prompt.length < 5) {
        setState(() => _error = 'Enter your video script or describe what to create.');
        return;
      }
    } else if (_inputMode == Create2dInputMode.video) {
      if (prompt.isEmpty) prompt = kDefaultVideoEnhancePrompt;
      if (!hasVideo && prompt == kDefaultVideoEnhancePrompt) {
        setState(() => _error = 'Upload a video clip first, or switch to Script mode.');
        return;
      }
    } else if (_inputMode == Create2dInputMode.voice) {
      if (!hasAudio && prompt.length < 5) {
        setState(() => _error = 'Upload a voice / audio file first.');
        return;
      }
      if (prompt.length < 5) {
        prompt = _kDefaultVoiceVisualsPrompt;
      }
    }

    final effectiveProjectId = widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider);
    final api = ref.read(videoAgentApiProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final overlayNotifier =
        container.read(optimisticVideoJobsOverlayForProjectProvider(effectiveProjectId ?? '').notifier);
    final tasksNotifier = container.read(activeTasksProvider.notifier);

    final readyAssets = <UploadedVideoAsset>[];
    final pendingUploadBatches = <Future<List<UploadedVideoAsset>>>[];
    final pendingNativeTaskIds = <String>[];
    for (final item in activeItems.where((a) => !a.isAutoChildSegment)) {
      if (item.allUploaded != null) {
        readyAssets.addAll(item.allUploaded!);
      } else {
        pendingUploadBatches.add(item.uploadAllFuture);
        if (!item.optimizing && item.nativeTaskId != null && item.nativeTaskId!.isNotEmpty) {
          pendingNativeTaskIds.add(item.nativeTaskId!);
        }
      }
    }

    _handedOffToBackground = true;
    final tempJob = submit2dVideoOptimisticallyInBackground(
      api: api,
      overlayNotifier: overlayNotifier,
      tasksNotifier: tasksNotifier,
      invalidateJobs: () => container.invalidate(videoRenderJobsProvider),
      prompt: prompt,
      provider: _selectedProvider,
      projectId: effectiveProjectId,
      calendarPieceId: widget.calendarPieceId,
      styleId: _selectedCustomStyle?.id,
      skillIds: _selectedSkillIds.toList(),
      instructions: {
        'inputMode': _inputMode.name,
        'aspectRatio': _aspectRatio,
        'durationMode': _inputMode == Create2dInputMode.script && _durationSec != null ? 'flexible' : 'auto',
        if (_inputMode == Create2dInputMode.script && _durationSec != null) 'durationSec': _durationSec,
        'style': _stylePreset,
        'voiceMode': _voiceMode,
        'voiceId': _voiceId,
        'enhanceMedia': _enhanceMedia,
        'denoiseVoice': _enhanceMedia,
        'enhanceBeauty': _enhanceMedia,
        'stabilizeVolume': _stabilizeVolume,
        'upscaleQuality': _upscaleQuality,
        'useStockImages': _useStockImages,
        'useBackgroundMusic': _useBackgroundMusic,
        'useSoundEffects': _useSoundEffects,
        'useVideoEffects': _useVideoEffects,
        if (_inputMode != Create2dInputMode.video && _speakingCharacter != null)
          'speakingCharacterId': _speakingCharacter!.id,
        if (_voiceMode == 'ai_voice' &&
            _voiceId.startsWith('gemini_') &&
            _voiceStyleController.text.trim().isNotEmpty)
          'voiceStyle': _voiceStyleController.text.trim(),
      },
      readyAssets: readyAssets,
      pendingUploads: const [],
      pendingUploadBatches: pendingUploadBatches,
      pendingNativeTaskIds: pendingNativeTaskIds,
      uploadProgressStream: pendingUploadBatches.isEmpty ? null : _uploadProgressController.stream,
    );

    if (pendingUploadBatches.isNotEmpty) {
      unawaited(
        Future.wait(pendingUploadBatches.map((f) => f.then<void>((_) {}, onError: (_) {}))).whenComplete(() {
          if (!_uploadProgressController.isClosed) {
            unawaited(_uploadProgressController.close());
          }
        }),
      );
    }

    Navigator.of(context).pop(tempJob);
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    InputDecoration fieldDeco(String label, {String? hint}) => InputDecoration(
          labelText: label,
          hintText: hint,
          hintStyle: TextStyle(color: textSecondary, fontSize: 12),
          labelStyle: TextStyle(color: textSecondary, fontSize: 12),
          filled: true,
          fillColor: surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        );

    final primaryExts = switch (_inputMode) {
      Create2dInputMode.video => [..._videoExts, ..._imageExts, ..._audioExts],
      Create2dInputMode.voice => [..._audioExts, ..._imageExts, ..._videoExts],
      Create2dInputMode.script => [..._imageExts, ..._videoExts, ..._audioExts],
    };

    final mediaHelperText = switch (_inputMode) {
      Create2dInputMode.video => 'Up to 12 clips (1 GB total) · Plus extra images (2 MB) & audio (10 MB)',
      Create2dInputMode.voice => 'Voice/Audio (10 MB) plus optional extra video clips & images',
      Create2dInputMode.script => 'Add extra video clips, images (2 MB) or audio files (10 MB)',
    };

    final promptLabel = switch (_inputMode) {
      Create2dInputMode.video => 'Enhancement Instructions',
      Create2dInputMode.script => 'Script / Prompt',
      Create2dInputMode.voice => 'Visual Notes (Optional)',
    };

    final promptHint = switch (_inputMode) {
      Create2dInputMode.video => 'Keep defaults or describe edits, captions & graphics on top of your video...',
      Create2dInputMode.script => 'Paste your spoken script or describe scenes, hook, motion graphics & 3D objects...',
      Create2dInputMode.voice => 'Optional: leave blank and AI creates visuals & captions directly from your voiceover',
    };

    final summaryParts = <String>[
      _activeStyleDisplayName(),
      _aspectRatio,
      if (_inputMode == Create2dInputMode.script)
        (_durationSec == null ? 'Auto' : '~${_durationSec}s'),
      _voiceModeSummaryLabel(),
      if (_enhanceMedia) (_upscaleQuality == 'uhd_2k' ? '2K' : '1080p'),
    ];

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.auto_awesome_motion_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'AI 2D Studio',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, color: textSecondary),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_activeJob != null) ...[
                    _SameScreenJobTracker(
                      job: _activeJob!,
                      projectId: widget.projectId,
                      surface: surface,
                      border: border,
                      textPrimary: textPrimary,
                      textSecondary: textSecondary,
                      onJobUpdated: (updated) {
                        setState(() => _activeJob = updated);
                        if (updated.isActive) _startPolling(updated.id);
                      },
                      onNewPrompt: () {
                        _pollTimer?.cancel();
                        setState(() => _activeJob = null);
                      },
                    ),
                  ] else ...[
                    // 3-Way Creation Mode Switcher (Video Upload | Script/Prompt | Voice/Audio)
                    Container(
                      key: const Key('videoAgent.modeSelector'),
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _ModePillButton(
                              key: const Key('videoAgent.mode.video'),
                              icon: Icons.video_file_rounded,
                              label: 'Video',
                              selected: _inputMode == Create2dInputMode.video,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                              onTap: () => _selectInputMode(Create2dInputMode.video),
                            ),
                          ),
                          Expanded(
                            child: _ModePillButton(
                              key: const Key('videoAgent.mode.script'),
                              icon: Icons.edit_note_rounded,
                              label: 'Script',
                              selected: _inputMode == Create2dInputMode.script,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                              onTap: () => _selectInputMode(Create2dInputMode.script),
                            ),
                          ),
                          Expanded(
                            child: _ModePillButton(
                              key: const Key('videoAgent.mode.voice'),
                              icon: Icons.mic_rounded,
                              label: 'Voice',
                              selected: _inputMode == Create2dInputMode.voice,
                              textPrimary: textPrimary,
                              textSecondary: textSecondary,
                              onTap: () => _selectInputMode(Create2dInputMode.voice),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Apply user's default saved Editing Style silently if available
                    Consumer(
                      builder: (_, ref, _) {
                        final rawStyles =
                            ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];
                        final visibleStyles =
                            rawStyles.where((s) => !s.name.toLowerCase().contains('dark cyan')).toList();
                        if (!_appliedDefaultStyle && rawStyles.isNotEmpty) {
                          _appliedDefaultStyle = true;
                          final def = visibleStyles.where((s) => s.isDefault).firstOrNull;
                          if (def != null) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _applyCustomStyle(def);
                            });
                          }
                        }
                        return const SizedBox.shrink();
                      },
                    ),

                    Builder(builder: (_) {
                      final liveSnap = ref.watch(videoAgentAccountsProvider).valueOrNull ?? widget.snapshot;
                      final acc = liveSnap.accountFor(_selectedProvider);
                      final connectedCount = liveSnap.accounts.where((a) => a.connected).length;
                      final isExhausted = acc.connected && acc.isQuotaActivelyExhausted;
                      final statusColor = !acc.connected
                          ? textSecondary
                          : (isExhausted ? AppTheme.warning : AppTheme.success);
                      final subtitleText = !acc.connected
                          ? 'Tap to search & connect an AI CLI engine'
                          : isExhausted
                              ? 'Credits exhausted · Auto-failover or switch ($connectedCount linked)'
                              : '${acc.accountLabel?.trim().isNotEmpty == true ? acc.accountLabel!.trim() : "Ready"} · Auto-failover ($connectedCount linked)';

                      return InkWell(
                        key: const Key('videoAgent.engineSelector'),
                        onTap: _openEngineSelector,
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isExhausted ? AppTheme.warning.withValues(alpha: 0.65) : border,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: _selectedProvider.accentColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(
                                  _selectedProvider.icon,
                                  size: 18,
                                  color: _selectedProvider.accentColor,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            _selectedProvider.displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textPrimary,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: statusColor.withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            !acc.connected
                                                ? 'Link'
                                                : (isExhausted ? 'Quota Out' : (acc.isDefault ? 'Primary' : 'Auto')),
                                            style: TextStyle(
                                              color: statusColor,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitleText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: textSecondary, fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: AppTheme.primary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.search_rounded, size: 14, color: AppTheme.primary),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Switch',
                                      style: TextStyle(
                                        color: AppTheme.primary,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    if (widget.snapshot.accountFor(_selectedProvider).isQuotaActivelyExhausted) ...[
                      const SizedBox(height: 10),
                      _QuotaWarningBanner(
                        account: widget.snapshot.accountFor(_selectedProvider),
                        textPrimary: textPrimary,
                        onReconnect: () async {
                          final nav = Navigator.of(context);
                          final linked = await AgentConnectFlowSheet.show(
                            context,
                            provider: _selectedProvider,
                            projectId: widget.projectId ?? ref.read(activeVideoAgentProjectIdProvider),
                          );
                          if (linked == true && mounted) {
                            ref.invalidate(videoAgentAccountsProvider);
                            nav.pop();
                          }
                        },
                        onOpenSettings: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
                          );
                        },
                      ),
                    ],
                    const SizedBox(height: 12),

                    // Primary Upload Area first for Video & Voice modes
                    if (_inputMode != Create2dInputMode.script) ...[
                      _MediaSectionBlock(
                        inputMode: _inputMode,
                        pendingAttachments: _pendingAttachments,
                        helperText: mediaHelperText,
                        surface: surface,
                        border: border,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onPickMedia: () => _pickAttachments(allowedExtensions: primaryExts),
                        onRemoveItem: _removeAttachment,
                        onRetryItem: _retryAttachment,
                      ),
                      const SizedBox(height: 12),
                    ],

                    TextField(
                      key: const Key('videoAgent.promptField'),
                      controller: _promptController,
                      maxLines: _inputMode == Create2dInputMode.script ? 4 : (_inputMode == Create2dInputMode.voice ? 2 : 3),
                      style: TextStyle(color: textPrimary, fontSize: 13.5),
                      decoration: fieldDeco(promptLabel, hint: promptHint),
                    ),
                    const SizedBox(height: 12),

                    // Extra media & reference files strip in Script mode
                    if (_inputMode == Create2dInputMode.script) ...[
                      _MediaSectionBlock(
                        inputMode: _inputMode,
                        pendingAttachments: _pendingAttachments,
                        helperText: mediaHelperText,
                        surface: surface,
                        border: border,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        onPickMedia: () => _pickAttachments(allowedExtensions: primaryExts),
                        onRemoveItem: _removeAttachment,
                        onRetryItem: _retryAttachment,
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Advanced Settings Trigger Row (opens separate modal sheet)
                    InkWell(
                      key: const Key('videoAgent.advancedSettingsButton'),
                      onTap: _openAdvancedSettings,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: border),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.tune_rounded, size: 18, color: AppTheme.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Advanced Settings',
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    summaryParts.join(' · '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textSecondary, fontSize: 11.5),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Edit',
                              style: TextStyle(
                                color: AppTheme.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.primary),
                          ],
                        ),
                      ),
                    ),

                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!, style: TextStyle(color: AppTheme.error, fontSize: 12)),
                    ],
                  ],
                ],
              ),
            ),
          ),
          if (_activeJob == null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _submit,
                icon: const Icon(Icons.cloud_upload_rounded),
                label: const Text(
                  'Create Video',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModePillButton extends StatelessWidget {
  const _ModePillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.textPrimary,
    required this.textSecondary,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: selected ? Colors.white : textSecondary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? Colors.white : textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MediaSectionBlock extends StatelessWidget {
  const _MediaSectionBlock({
    required this.inputMode,
    required this.pendingAttachments,
    required this.helperText,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.onPickMedia,
    required this.onRemoveItem,
    required this.onRetryItem,
  });

  final Create2dInputMode inputMode;
  final List<_PendingAttachment> pendingAttachments;
  final String helperText;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onPickMedia;
  final ValueChanged<_PendingAttachment> onRemoveItem;
  final ValueChanged<_PendingAttachment> onRetryItem;

  @override
  Widget build(BuildContext context) {
    final headerText = switch (inputMode) {
      Create2dInputMode.video => 'Clips & Media (${pendingAttachments.length})',
      Create2dInputMode.voice => 'Voice & Media (${pendingAttachments.length})',
      Create2dInputMode.script => 'Media & Reference Files (${pendingAttachments.length})',
    };
    final failedItem = pendingAttachments.where((a) => !a.cancelled && a.error != null).firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          headerText,
          style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        SizedBox(
          key: const Key('videoAgent.mediaPreviewStrip'),
          height: 82,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: pendingAttachments.length + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              if (idx == 0) {
                return _AddMediaTile(
                  key: const Key('videoAgent.addMediaTile'),
                  label: '+ Add',
                  icon: Icons.add_circle_outline_rounded,
                  onTap: onPickMedia,
                  surface: surface,
                  border: border,
                  textSecondary: textSecondary,
                );
              }
              final item = pendingAttachments[idx - 1];
              return _AttachmentPreviewTile(
                key: ValueKey('att_videoAgent_${item.id}'),
                item: item,
                surface: surface,
                border: border,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                onRemove: () => onRemoveItem(item),
                onRetry: () => onRetryItem(item),
              );
            },
          ),
        ),
        if (failedItem != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Icon(Icons.error_outline_rounded, size: 14, color: AppTheme.error),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    failedItem.error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: AppTheme.error, fontWeight: FontWeight.w500),
                  ),
                ),
                TextButton(
                  key: const Key('videoAgent.retryUploadBtn'),
                  onPressed: () => onRetryItem(failedItem),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: const Size(0, 28),
                  ),
                  child: const Text('Retry', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            helperText,
            style: TextStyle(fontSize: 11, color: textSecondary),
          ),
        ),
      ],
    );
  }
}

class _AdvancedVideoSettingsSheet extends ConsumerStatefulWidget {
  const _AdvancedVideoSettingsSheet({
    required this.inputMode,
    required this.aspectRatio,
    required this.durationSec,
    required this.stylePreset,
    required this.selectedCustomStyle,
    required this.voiceMode,
    required this.voiceId,
    required this.voiceStyleController,
    required this.selectedSkillIds,
    required this.enhanceMedia,
    required this.upscaleQuality,
    required this.stabilizeVolume,
    required this.speakingCharacter,
    required this.useStockImages,
    required this.useBackgroundMusic,
    required this.useSoundEffects,
    required this.useVideoEffects,
    required this.builtInStylePresets,
    required this.onAspectRatioChanged,
    required this.onDurationChanged,
    required this.onCustomStyleSelected,
    required this.onPresetStyleSelected,
    required this.onSkillsChanged,
    required this.onVoiceModeChanged,
    required this.onVoiceIdChanged,
    required this.onEnhanceMediaChanged,
    required this.onUpscaleQualityChanged,
    required this.onStabilizeVolumeChanged,
    required this.onSpeakingCharacterChanged,
    required this.onUseStockImagesChanged,
    required this.onUseBackgroundMusicChanged,
    required this.onUseSoundEffectsChanged,
    required this.onUseVideoEffectsChanged,
  });

  final Create2dInputMode inputMode;
  final String aspectRatio;
  final int? durationSec;
  final String stylePreset;
  final VideoAgentEditingStyle? selectedCustomStyle;
  final String voiceMode;
  final String voiceId;
  final TextEditingController voiceStyleController;
  final Set<String> selectedSkillIds;
  final bool enhanceMedia;
  final String upscaleQuality;
  final bool stabilizeVolume;
  final VideoAgentCharacter? speakingCharacter;
  final bool useStockImages;
  final bool useBackgroundMusic;
  final bool useSoundEffects;
  final bool useVideoEffects;
  final List<(String, String)> builtInStylePresets;
  final ValueChanged<String> onAspectRatioChanged;
  final ValueChanged<int?> onDurationChanged;
  final ValueChanged<VideoAgentEditingStyle> onCustomStyleSelected;
  final ValueChanged<String> onPresetStyleSelected;
  final ValueChanged<Set<String>> onSkillsChanged;
  final ValueChanged<String> onVoiceModeChanged;
  final ValueChanged<String> onVoiceIdChanged;
  final ValueChanged<bool> onEnhanceMediaChanged;
  final ValueChanged<String> onUpscaleQualityChanged;
  final ValueChanged<bool> onStabilizeVolumeChanged;
  final ValueChanged<VideoAgentCharacter?> onSpeakingCharacterChanged;
  final ValueChanged<bool> onUseStockImagesChanged;
  final ValueChanged<bool> onUseBackgroundMusicChanged;
  final ValueChanged<bool> onUseSoundEffectsChanged;
  final ValueChanged<bool> onUseVideoEffectsChanged;

  @override
  ConsumerState<_AdvancedVideoSettingsSheet> createState() => _AdvancedVideoSettingsSheetState();
}

class _AdvancedVideoSettingsSheetState extends ConsumerState<_AdvancedVideoSettingsSheet> {
  late String _aspectRatio = widget.aspectRatio;
  late int? _durationSec = widget.durationSec;
  late String _stylePreset = widget.stylePreset;
  late VideoAgentEditingStyle? _selectedCustomStyle = widget.selectedCustomStyle;
  late String _voiceMode = widget.voiceMode;
  late String _voiceId = widget.voiceId;
  late Set<String> _selectedSkillIds = Set<String>.from(widget.selectedSkillIds);
  late bool _enhanceMedia = widget.enhanceMedia;
  late String _upscaleQuality = widget.upscaleQuality;
  late bool _stabilizeVolume = widget.stabilizeVolume;
  late VideoAgentCharacter? _speakingCharacter = widget.speakingCharacter;
  late bool _useStockImages = widget.useStockImages;
  late bool _useBackgroundMusic = widget.useBackgroundMusic;
  late bool _useSoundEffects = widget.useSoundEffects;
  late bool _useVideoEffects = widget.useVideoEffects;

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightOf(context);
    final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
    final surface = isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
    final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
    final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

    InputDecoration fieldDeco(String label, {String? hint}) => InputDecoration(
          labelText: label,
          hintText: hint,
          hintStyle: TextStyle(color: textSecondary, fontSize: 12),
          labelStyle: TextStyle(color: textSecondary, fontSize: 12),
          filled: true,
          fillColor: surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: border)),
        );

    final rawStyles = ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];
    final visibleStyles = rawStyles.where((s) => !s.name.toLowerCase().contains('dark cyan')).toList();
    final currentStyleValue =
        _selectedCustomStyle != null && visibleStyles.any((s) => s.id == _selectedCustomStyle!.id)
            ? 'custom:${_selectedCustomStyle!.id}'
            : 'preset:$_stylePreset';

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 14,
        bottom: MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom + 20,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.tune_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Advanced Settings',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: textPrimary),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('Done', style: TextStyle(color: AppTheme.primary, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('videoAgent.adv.aspectRatio'),
                          initialValue: _aspectRatio,
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 13),
                          decoration: fieldDeco('Aspect Ratio'),
                          items: const [
                            DropdownMenuItem(value: '9:16', child: Text('9:16 (Reels/Shorts)', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: '16:9', child: Text('16:9 (YouTube)', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: '1:1', child: Text('1:1 (Square)', overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _aspectRatio = v);
                              widget.onAspectRatioChanged(v);
                            }
                          },
                        ),
                      ),
                      if (widget.inputMode == Create2dInputMode.script) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<int?>(
                            key: const Key('videoAgent.adv.targetLength'),
                            initialValue: _durationSec,
                            isExpanded: true,
                            dropdownColor: surface,
                            style: TextStyle(color: textPrimary, fontSize: 13),
                            decoration: fieldDeco('Target Length'),
                            items: const [
                              DropdownMenuItem<int?>(value: null, child: Text('Auto (Matches Script)', overflow: TextOverflow.ellipsis)),
                              DropdownMenuItem<int?>(value: 15, child: Text('15 seconds')),
                              DropdownMenuItem<int?>(value: 30, child: Text('30 seconds')),
                              DropdownMenuItem<int?>(value: 60, child: Text('60 seconds (1 min)')),
                              DropdownMenuItem<int?>(value: 90, child: Text('90 seconds')),
                              DropdownMenuItem<int?>(value: 120, child: Text('2 minutes')),
                              DropdownMenuItem<int?>(value: 180, child: Text('3 minutes')),
                              DropdownMenuItem<int?>(value: 300, child: Text('5 minutes (max)')),
                            ],
                            onChanged: (v) {
                              setState(() => _durationSec = v);
                              widget.onDurationChanged(v);
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (widget.inputMode == Create2dInputMode.script) ...[
                    const SizedBox(height: 6),
                    Text(
                      _durationSec == null
                          ? 'Auto lets AI pace your video directly from your script.'
                          : 'Flexible guide: AI may trim 5–10s or extend up to +30s to deliver the full script cleanly.',
                      style: TextStyle(color: textSecondary, fontSize: 11),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('videoAgent.adv.editingStyle'),
                          initialValue: currentStyleValue,
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 13),
                          decoration: fieldDeco('Editing Style'),
                          items: [
                            for (final entry in widget.builtInStylePresets)
                              DropdownMenuItem(
                                value: 'preset:${entry.$1}',
                                child: Text(entry.$2, overflow: TextOverflow.ellipsis),
                              ),
                            for (final s in visibleStyles)
                              DropdownMenuItem(
                                value: 'custom:${s.id}',
                                child: Text('My: ${s.name}', overflow: TextOverflow.ellipsis),
                              ),
                            const DropdownMenuItem(
                              value: '__manage__',
                              child: Text('+ Manage / Create Style...', style: TextStyle(fontWeight: FontWeight.w600)),
                            ),
                          ],
                          onChanged: (val) async {
                            if (val == null) return;
                            if (val == '__manage__') {
                              final picked = await EditingStylesManagerSheet.show(
                                context,
                                selectedStyleId: _selectedCustomStyle?.id,
                              );
                              ref.invalidate(videoAgentStylesProvider);
                              if (picked != null && mounted) {
                                setState(() {
                                  _selectedCustomStyle = picked;
                                  _stylePreset = picked.name;
                                });
                                widget.onCustomStyleSelected(picked);
                              }
                              return;
                            }
                            if (val.startsWith('custom:')) {
                              final id = val.substring(7);
                              final found = visibleStyles.where((s) => s.id == id).firstOrNull;
                              if (found != null) {
                                setState(() {
                                  _selectedCustomStyle = found;
                                  _stylePreset = found.name;
                                });
                                widget.onCustomStyleSelected(found);
                              }
                            } else if (val.startsWith('preset:')) {
                              final preset = val.substring(7);
                              setState(() {
                                _selectedCustomStyle = null;
                                _stylePreset = preset;
                              });
                              widget.onPresetStyleSelected(preset);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          key: const Key('videoAgent.adv.skillsPicker'),
                          onTap: () async {
                            final picked = await SkillsPickerSheet.show(
                              context,
                              initialSelectedIds: _selectedSkillIds,
                              enableCharacterSelection: widget.inputMode != Create2dInputMode.video,
                              selectedCharacter: _speakingCharacter,
                              onCharacterChanged: (c) {
                                if (mounted) setState(() => _speakingCharacter = c);
                                widget.onSpeakingCharacterChanged(c);
                              },
                            );
                            if (picked != null && mounted) {
                              setState(() => _selectedSkillIds = picked);
                              widget.onSkillsChanged(picked);
                            }
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: InputDecorator(
                            decoration: fieldDeco('Editing Skills').copyWith(
                              suffixIcon: Icon(Icons.arrow_drop_down_rounded, color: textSecondary),
                            ),
                            child: Text(
                              '6 Base + ${_selectedSkillIds.length}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textPrimary, fontSize: 13),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (widget.inputMode != Create2dInputMode.video) ...[
                    const SizedBox(height: 10),
                    InkWell(
                      key: const Key('videoAgent.adv.speakingCharacter'),
                      onTap: () async {
                        final picked = await CharacterStudioSheet.show(
                          context,
                          selectedCharacterId: _speakingCharacter?.id,
                          selectionEnabled: true,
                        );
                        if (picked != null && mounted) {
                          setState(() => _speakingCharacter = picked);
                          widget.onSpeakingCharacterChanged(picked);
                        }
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _speakingCharacter != null
                                ? AppTheme.primary.withValues(alpha: 0.45)
                                : border,
                          ),
                        ),
                        child: Row(
                          children: [
                            if (_speakingCharacter != null)
                              CharacterRigAvatar(
                                visualSpec: _speakingCharacter!.visualSpecJson,
                                previewImageUrl: _speakingCharacter!.previewImageUrl,
                                size: 34,
                                borderRadius: 8,
                              )
                            else
                              Icon(Icons.face_retouching_natural_rounded, size: 20, color: AppTheme.primary),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _speakingCharacter != null
                                        ? 'Speaking Character: ${_speakingCharacter!.name}'
                                        : 'Speaking Character (Optional)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    _speakingCharacter != null
                                        ? _speakingCharacter!.descriptionPrompt
                                        : 'Create, edit or assign an animated presenter for Script/Voice',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textSecondary, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            if (_speakingCharacter != null)
                              IconButton(
                                tooltip: 'Clear Character',
                                visualDensity: VisualDensity.compact,
                                icon: Icon(Icons.close_rounded, size: 17, color: textSecondary),
                                onPressed: () {
                                  setState(() => _speakingCharacter = null);
                                  widget.onSpeakingCharacterChanged(null);
                                },
                              )
                            else
                              Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.primary),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('videoAgent.adv.voiceover'),
                          initialValue: _voiceMode,
                          isExpanded: true,
                          dropdownColor: surface,
                          style: TextStyle(color: textPrimary, fontSize: 13),
                          decoration: fieldDeco('Voiceover'),
                          items: const [
                            DropdownMenuItem(value: 'ai_voice', child: Text('AI Voice (Free)')),
                            DropdownMenuItem(value: 'original_audio', child: Text('Keep Video Speech')),
                            DropdownMenuItem(value: 'custom_audio', child: Text('My Audio File')),
                            DropdownMenuItem(value: 'silent', child: Text('Music / Silent')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _voiceMode = v);
                              widget.onVoiceModeChanged(v);
                            }
                          },
                        ),
                      ),
                      if (_voiceMode == 'ai_voice') ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: const Key('videoAgent.adv.voiceActor'),
                            initialValue: kAllowedVideoVoiceIds.contains(_voiceId) ? _voiceId : 'ryan',
                            isExpanded: true,
                            dropdownColor: surface,
                            style: TextStyle(color: textPrimary, fontSize: 13),
                            decoration: fieldDeco('Voice Actor'),
                            items: kVideoAgentVoices
                                .map((v) => DropdownMenuItem(
                                      value: v.id,
                                      child: Text(v.label, overflow: TextOverflow.ellipsis),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _voiceId = v);
                                widget.onVoiceIdChanged(v);
                              }
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (_voiceMode == 'ai_voice' && _voiceId.startsWith('gemini_')) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: widget.voiceStyleController,
                      style: TextStyle(color: textPrimary, fontSize: 12.5),
                      decoration: fieldDeco(
                        'Gemini Voice Mood (optional)',
                        hint: 'e.g. calm confident narrator, punchy energetic hook',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  // Enhancement & Volume Stabilization Controls inside Advanced Settings
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _enhanceMedia ? AppTheme.primary.withValues(alpha: 0.45) : border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.auto_fix_high_rounded,
                              size: 18,
                              color: _enhanceMedia ? AppTheme.primary : textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Upscale & Clean Audio',
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    _enhanceMedia
                                        ? 'Sharper video & clean voice'
                                        : 'Keep original footage & audio',
                                    style: TextStyle(color: textSecondary, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              key: const Key('videoAgent.enhanceToggle'),
                              value: _enhanceMedia,
                              activeTrackColor: AppTheme.primary,
                              onChanged: (val) {
                                setState(() => _enhanceMedia = val);
                                widget.onEnhanceMediaChanged(val);
                              },
                            ),
                          ],
                        ),
                        if (_enhanceMedia) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Text(
                                'Quality:',
                                style: TextStyle(color: textSecondary, fontSize: 11.5, fontWeight: FontWeight.w500),
                              ),
                              const SizedBox(width: 8),
                              ChoiceChip(
                                key: const Key('videoAgent.upscale1080p'),
                                label: const Text('1080p HD'),
                                selected: _upscaleQuality == 'hd_1080',
                                onSelected: (_) {
                                  setState(() => _upscaleQuality = 'hd_1080');
                                  widget.onUpscaleQualityChanged('hd_1080');
                                },
                                selectedColor: AppTheme.primary,
                                backgroundColor: bg,
                                side: BorderSide(color: _upscaleQuality == 'hd_1080' ? AppTheme.primary : border),
                                labelStyle: TextStyle(
                                  color: _upscaleQuality == 'hd_1080' ? Colors.white : textPrimary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              const SizedBox(width: 6),
                              ChoiceChip(
                                key: const Key('videoAgent.upscale2k'),
                                label: const Text('2K QHD'),
                                selected: _upscaleQuality == 'uhd_2k',
                                onSelected: (_) {
                                  setState(() => _upscaleQuality = 'uhd_2k');
                                  widget.onUpscaleQualityChanged('uhd_2k');
                                },
                                selectedColor: AppTheme.primary,
                                backgroundColor: bg,
                                side: BorderSide(color: _upscaleQuality == 'uhd_2k' ? AppTheme.primary : border),
                                labelStyle: TextStyle(
                                  color: _upscaleQuality == 'uhd_2k' ? Colors.white : textPrimary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 6),
                        Divider(height: 12, color: border),
                        Row(
                          children: [
                            Icon(
                              Icons.graphic_eq_rounded,
                              size: 18,
                              color: _stabilizeVolume ? AppTheme.primary : textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Auto Volume Stabilization',
                                    style: TextStyle(
                                      color: textPrimary,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    _stabilizeVolume
                                        ? 'Boosts quiet & tames loud audio to human level (-14 LUFS)'
                                        : 'Keep original clip volume levels',
                                    style: TextStyle(color: textSecondary, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              key: const Key('videoAgent.stabilizeVolumeToggle'),
                              value: _stabilizeVolume,
                              activeTrackColor: AppTheme.primary,
                              onChanged: (val) {
                                setState(() => _stabilizeVolume = val);
                                widget.onStabilizeVolumeChanged(val);
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Opt-in AI Media & Effects Checkboxes (all unchecked by default)
                  Material(
                    color: surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                          child: Text(
                            'AI Stock Media & Effects (Optional)',
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        CheckboxListTile(
                          key: const Key('videoAgent.adv.useStockImages'),
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primary,
                          checkColor: Colors.white,
                          value: _useStockImages,
                          onChanged: (v) {
                            final next = v == true;
                            setState(() => _useStockImages = next);
                            widget.onUseStockImagesChanged(next);
                          },
                          title: Text('Use open-source stock images', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('AI searches Pexels & Pixabay photos only when scenes need them', style: TextStyle(color: textSecondary, fontSize: 11)),
                        ),
                        CheckboxListTile(
                          key: const Key('videoAgent.adv.useBackgroundMusic'),
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primary,
                          checkColor: Colors.white,
                          value: _useBackgroundMusic,
                          onChanged: (v) {
                            final next = v == true;
                            setState(() => _useBackgroundMusic = next);
                            widget.onUseBackgroundMusicChanged(next);
                          },
                          title: Text('Use background music', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('Ducked royalty-free music bed matched to video tone', style: TextStyle(color: textSecondary, fontSize: 11)),
                        ),
                        CheckboxListTile(
                          key: const Key('videoAgent.adv.useSoundEffects'),
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primary,
                          checkColor: Colors.white,
                          value: _useSoundEffects,
                          onChanged: (v) {
                            final next = v == true;
                            setState(() => _useSoundEffects = next);
                            widget.onUseSoundEffectsChanged(next);
                          },
                          title: Text('Use sound effects', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('Transition whooshes, clicks, pops & audio cues', style: TextStyle(color: textSecondary, fontSize: 11)),
                        ),
                        CheckboxListTile(
                          key: const Key('videoAgent.adv.useVideoEffects'),
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: AppTheme.primary,
                          checkColor: Colors.white,
                          value: _useVideoEffects,
                          onChanged: (v) {
                            final next = v == true;
                            setState(() => _useVideoEffects = next);
                            widget.onUseVideoEffectsChanged(next);
                          },
                          title: Text('Use video effects', style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
                          subtitle: Text('Dynamic camera punch-ins, stamps & motion overlays', style: TextStyle(color: textSecondary, fontSize: 11)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SameScreenJobTracker extends ConsumerWidget {
  const _SameScreenJobTracker({
    required this.job,
    required this.onNewPrompt,
    required this.onJobUpdated,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    this.projectId,
  });

  final VideoRenderJob job;
  final VoidCallback onNewPrompt;
  final ValueChanged<VideoRenderJob> onJobUpdated;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final String? projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = job.isCompleted
        ? AppTheme.success
        : job.isFailed
            ? (job.isQuotaExhausted ? AppTheme.warning : AppTheme.error)
            : AppTheme.primary;
    final pct = job.progressPercent.clamp(0, 100);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    job.isCompleted
                        ? Icons.check_circle_rounded
                        : job.isFailed
                            ? Icons.error_outline_rounded
                            : Icons.auto_awesome_motion_rounded,
                    color: color,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      job.isCompleted ? 'Your 2D video is ready!' : job.stageLabel,
                      style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                  if (job.isActive)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$pct%',
                        style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                job.prompt,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: textPrimary, fontSize: 12.5),
              ),
              if (job.isActive) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: pct > 0 ? pct / 100.0 : null,
                    backgroundColor: border,
                    color: color,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  job.progressMessage != null && job.progressMessage!.trim().isNotEmpty
                      ? humanizeTechnicalText(job.progressMessage!)
                      : 'Creating your video...',
                  style: TextStyle(color: textSecondary, fontSize: 12),
                ),
              ],
              if (job.isFailed && job.errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(errorText(job.errorMessage!), style: TextStyle(color: AppTheme.error, fontSize: 12.5)),
              ],
              if (job.canContinue) ...[
                const SizedBox(height: 12),
                Builder(
                  builder: (_) {
                    final isResuming = ref.watch(isActionInFlightProvider(jobResumeActionKey(job.id)));
                    return SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: ElevatedButton.icon(
                        onPressed: isResuming
                            ? null
                            : () async {
                                final optimistic = job.copyWith(
                                  status: 'QUEUED',
                                  progressPercent: job.progressPercent < 5 ? 5 : job.progressPercent,
                                  progressMessage: 'Resuming from checkpoint...',
                                  clearError: true,
                                );
                                onJobUpdated(optimistic);
                                final resumed = await resumeOrSwitchAccountForJob(context, ref, job);
                                if (resumed != null) {
                                  onJobUpdated(resumed);
                                } else {
                                  onJobUpdated(job);
                                }
                              },
                        icon: isResuming
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                              )
                            : Icon(job.isQuotaExhausted ? Icons.swap_horiz_rounded : Icons.play_circle_filled_rounded),
                        label: Text(
                          isResuming
                              ? 'Resuming...'
                              : job.isQuotaExhausted
                                  ? (job.hasSourceBundle ? 'Switch Account & Continue' : 'Switch Account & Retry')
                                  : (job.hasSourceBundle ? 'Continue From Checkpoint' : 'Retry Video'),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.warning,
                          foregroundColor: Colors.black,
                        ),
                      ),
                    );
                  },
                ),
              ],
              if (job.isCompleted && job.outputVideoUrl != null) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: () => VideoRenderPlayerScreen.open(context, job),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Watch Video Now', style: TextStyle(fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.success,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ValueListenableBuilder<Map<String, VideoDownloadState>>(
                        valueListenable: VideoDownloadManager.states,
                        builder: (_, map, _) {
                          final dl = map[job.id];
                          final isDl = dl?.isDownloading == true;
                          final pctText = dl != null && dl.progress > 0 ? ' ${(dl.progress * 100).round()}%' : '';
                          return OutlinedButton.icon(
                            onPressed: isDl ? null : () => downloadVideoToGallery(context, job, ref: ref),
                            icon: isDl
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.download_rounded, size: 17),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(isDl ? 'Downloading$pctText' : 'Download', maxLines: 1, softWrap: false),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: textPrimary,
                              minimumSize: const Size(0, 42),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => openSocialPostWithVideo(context, job, projectId: projectId),
                        icon: Icon(Icons.send_rounded, size: 17, color: AppTheme.primary),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Post Social', maxLines: 1, softWrap: false),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.primary,
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: onNewPrompt,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Create Another Video'),
        ),
      ],
    );
  }
}

class _QuotaWarningBanner extends StatelessWidget {
  const _QuotaWarningBanner({
    required this.account,
    required this.textPrimary,
    required this.onReconnect,
    required this.onOpenSettings,
  });

  final VideoAgentAccount account;
  final Color textPrimary;
  final VoidCallback onReconnect;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final resetLabel = account.quotaResetLabel;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: AppTheme.warning, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${account.provider.displayName} credits exhausted'
                  '${resetLabel != null ? ' · Resets in $resetLabel' : ''}',
                  style: TextStyle(color: AppTheme.warning, fontSize: 12.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Switch to another engine or link a fresh ID so your next render starts immediately.',
            style: TextStyle(color: textPrimary, fontSize: 11.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: onReconnect,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.warning,
                  side: BorderSide(color: AppTheme.warning),
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                child: const Text('Link New ID', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
              ),
              TextButton(
                onPressed: onOpenSettings,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.primary,
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                child: const Text('View Credits', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PendingAttachment {
  _PendingAttachment({
    required this.id,
    required this.category,
    required this.filename,
    required this.sizeBytes,
    required this.uploadFuture,
    required this.uploadAllFuture,
    this.localPath,
    this.bytes,
    this.isAutoChildSegment = false,
    this.nativeTaskId,
  });

  final String id;
  final String category;
  final String filename;
  final int sizeBytes;
  final Future<UploadedVideoAsset> uploadFuture;
  final Future<List<UploadedVideoAsset>> uploadAllFuture;
  final String? localPath;
  final Uint8List? bytes;
  final bool isAutoChildSegment;
  String? nativeTaskId;
  bool optimizing = false;
  double optimizeProgress = 0.0;
  double progress = 0.0;
  UploadedVideoAsset? uploaded;
  List<UploadedVideoAsset>? allUploaded;
  String? error;
  bool cancelled = false;
}

class _AddMediaTile extends StatelessWidget {
  const _AddMediaTile({
    super.key,
    required this.onTap,
    required this.surface,
    required this.border,
    required this.textSecondary,
    this.label = '+ Add',
    this.icon = Icons.add_photo_alternate_outlined,
  });

  final VoidCallback onTap;
  final Color surface;
  final Color border;
  final Color textSecondary;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 82,
        height: 82,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: AppTheme.primary),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttachmentPreviewTile extends StatelessWidget {
  const _AttachmentPreviewTile({
    super.key,
    required this.item,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.onRemove,
    this.onRetry,
  });

  final _PendingAttachment item;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onRemove;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final isWorking = item.uploaded == null && item.error == null;
    // Keep one monotonic percentage across optimize (0-45%) and upload (45-100%)
    // so progress never jumps backwards from 100% to 45%.
    final pct = (item.progress * 100).round().clamp(0, 100);
    final statusLabel = item.optimizing ? 'Opt $pct%' : '$pct%';

    return GestureDetector(
      onTap: item.error != null ? onRetry : null,
      child: Container(
        width: 82,
        height: 82,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: item.error != null ? AppTheme.error : border,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildThumb(),
              if (isWorking)
                Container(
                  color: Colors.black.withValues(alpha: 0.62),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        statusLabel,
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              if (item.error != null)
                Container(
                  color: AppTheme.error.withValues(alpha: 0.55),
                  alignment: Alignment.center,
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.refresh_rounded, color: Colors.white, size: 20),
                      SizedBox(height: 2),
                      Text(
                        'Retry',
                        style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                  color: Colors.black.withValues(alpha: 0.65),
                  child: Text(
                    item.filename,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w500),
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: InkWell(
                  onTap: onRemove,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.close_rounded, color: Colors.white, size: 13),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildThumb() {
    if (item.category == 'image') {
      if (item.bytes != null) {
        return Image.memory(
          item.bytes!,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackBadge(Icons.image_rounded),
        );
      }
      if (item.localPath != null && item.localPath!.isNotEmpty) {
        return Image.file(
          File(item.localPath!),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackBadge(Icons.image_rounded),
        );
      }
      return _fallbackBadge(Icons.image_rounded);
    }
    if (item.category == 'video') {
      if (item.localPath != null && item.localPath!.isNotEmpty && VideoThumbnails.isLocalVideo(item.localPath)) {
        return FutureBuilder<String?>(
          future: VideoThumbnails.frameFor(item.localPath!),
          builder: (_, snap) {
            final p = snap.data;
            if (p != null) {
              return Image.file(
                File(p),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _fallbackBadge(Icons.videocam_rounded),
              );
            }
            return _fallbackBadge(Icons.videocam_rounded);
          },
        );
      }
      return _fallbackBadge(Icons.videocam_rounded);
    }
    return _fallbackBadge(Icons.graphic_eq_rounded);
  }

  Widget _fallbackBadge(IconData icon) {
    return Container(
      color: surface,
      alignment: Alignment.center,
      child: Icon(icon, color: textSecondary, size: 26),
    );
  }
}
