import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/billing/plan_access_guard.dart';
import '../../../core/native_engine/media_engine_service.dart';
import '../../../core/services/active_tasks_service.dart';
import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/content_calendar.dart';
import '../../../data/models/vault_item.dart';
import '../../library/library_asset_picker_sheet.dart';
import '../../library/vault_provider.dart';
import '../../../core/media/video_thumbnails.dart';
import '../data/video_agent_api.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import '../../shared_content/carousel_template_picker_sheet.dart';
import '../../shared_content/carousel_v2_models.dart';
import 'advanced_video_settings_sheet.dart';
import 'cli_agents_sheet.dart';
import 'editing_style_sheet.dart';
import 'video_agent_settings_screen.dart';
import 'video_job_actions.dart';
import 'video_render_player_screen.dart';

export 'advanced_video_settings_sheet.dart' show Create2dInputMode;

const String kDefaultVideoEnhancePrompt =
    'Enhance my attached video clip with crisp 2D motion graphics, dynamic hook framing, animated visual callout cards, synchronized high-contrast captions, and subtle background pulse while keeping my spoken voice clear.';

const String _kDefaultVoiceVisualsPrompt =
    'Create crisp 2D animated visuals, kinetic typography captions, and motion cards synced accurately to my uploaded voiceover audio.';

/// Canonical calendar piece content type classification: 'text' | 'carousel' | 'video'.
String classifyCalendarPieceType(CalendarPiece piece) {
  final t = piece.contentType.toLowerCase().trim();
  if (t.contains('carousel') || t == 'slides') return 'carousel';
  if (t.contains('reel') || t.contains('video') || t.contains('short') || t.contains('tiktok')) {
    return 'video';
  }
  return 'text';
}

/// Optional Content Calendar batch scheduling payload passed into [Create2dVideoSheet]
/// so AI Auto Post reuses the existing AI 2D/3D Studio sheet directly.
class CalendarAutomationConfig {
  const CalendarAutomationConfig({
    required this.calendarId,
    required this.pieces,
    this.initialOverview,
  });

  final String calendarId;
  final List<CalendarPiece> pieces;
  final CalendarAutomationOverview? initialOverview;
}

/// Composer bottom sheet for queuing a server-side 2D/3D animation video render
/// or scheduling AI Auto Post on selected Content Calendar pieces.
class Create2dVideoSheet extends ConsumerStatefulWidget {
  const Create2dVideoSheet({
    super.key,
    required this.snapshot,
    this.projectId,
    this.calendarPieceId,
    this.initialPrompt,
    this.initialAttachmentPaths,
    this.initialLibraryItems,
    this.initialVoiceMode,
    this.initialDurationSec,
    this.initialInputMode,
    this.calendarAutomation,
  });

  final VideoAgentAccountsSnapshot snapshot;
  final String? projectId;
  final String? calendarPieceId;
  final String? initialPrompt;
  final List<String>? initialAttachmentPaths;
  final List<VaultItem>? initialLibraryItems;
  final String? initialVoiceMode;
  final int? initialDurationSec;
  final Create2dInputMode? initialInputMode;
  final CalendarAutomationConfig? calendarAutomation;

  @visibleForTesting
  static Future<List<String>> Function(List<String> allowedExtensions)? testPickFilesOverride;

  static Future<VideoRenderJob?> show(
    BuildContext context, {
    required VideoAgentAccountsSnapshot snapshot,
    String? projectId,
    String? calendarPieceId,
    String? initialPrompt,
    List<String>? initialAttachmentPaths,
    List<VaultItem>? initialLibraryItems,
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
        initialLibraryItems: initialLibraryItems,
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
  bool _providerCustomizedByUser = false;
  late Create2dInputMode _inputMode;
  late final TextEditingController _promptController;
  String _aspectRatio = '9:16';
  int? _durationSec;
  String _studioType = '2d'; // '2d' | '3d'
  String _stylePreset = 'clean_white_orange';
  VideoAgentEditingStyle? _selectedCustomStyle;
  CarouselTemplateV2? _selectedCarouselTemplate;
  bool _appliedDefaultStyle = false;
  bool _voiceCustomizedByUser = false;
  String _voiceMode = 'ai_voice';
  String _voiceId = 'auto';
  bool _enhanceMedia = true;
  bool _denoiseVoice = true;
  bool _enhanceBeauty = true;
  bool _stabilizeVolume = true;
  bool _stabilizeVideo = false;
  String _upscaleQuality = 'hd_1080';
  VideoAgentCharacter? _speakingCharacter;
  bool _useStockImages = false;
  bool _useBackgroundMusic = false;
  bool _useSoundEffects = false;
  bool _useVideoEffects = false;
  bool _useBrandIdentity = true;
  final _voiceStyleController = TextEditingController();
  Set<String> _selectedSkillIds = {
    'builtin:reel-caption-sync-engine',
    'builtin:2d-animation',
  };
  final List<_PendingAttachment> _pendingAttachments = [];
  final StreamController<double> _uploadProgressController = StreamController<double>.broadcast();
  bool _handedOffToBackground = false;
  bool _submitting = false;
  String? _error;
  VideoRenderJob? _activeJob;
  Timer? _pollTimer;

  // Calendar Automation batch state (active only when widget.calendarAutomation != null)
  int? _slideCount;
  final _carouselNoteCtl = TextEditingController();
  String _textToneNote = 'concise';
  final _maxTextLengthCtl = TextEditingController();
  TimeOfDay _postingTime = const TimeOfDay(hour: 18, minute: 0);
  String _timezone = 'UTC';
  String _delayedPolicy = 'auto_publish_when_ready';
  bool _calendarTzInitialized = false;
  bool _calendarDefaultsApplied = false;
  bool _calendarStyleRestored = false;
  bool _calendarCarouselRestored = false;
  bool _calendarAccountsInitialized = false;
  final Set<String> _selectedAccountIds = {};

  static const _commonTimezones = [
    'UTC',
    'Asia/Kolkata',
    'America/New_York',
    'America/Chicago',
    'America/Los_Angeles',
    'Europe/London',
    'Europe/Berlin',
    'Asia/Dubai',
    'Asia/Singapore',
    'Australia/Sydney',
  ];

  CalendarAutomationConfig? get _calCfg => widget.calendarAutomation;
  bool get _isCalendarMode => _calCfg != null;
  late final Set<String> _calTypes =
      _calCfg?.pieces.map(classifyCalendarPieceType).toSet() ?? const <String>{};
  bool get _calHasText => _calTypes.contains('text');
  bool get _calHasCarousel => _calTypes.contains('carousel');
  bool get _calHasVideo => _calTypes.contains('video');
  String get _postingTimeFormatted =>
      '${_postingTime.hour.toString().padLeft(2, '0')}:${_postingTime.minute.toString().padLeft(2, '0')}';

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
    _selectedProvider = widget.snapshot.bestAvailableProvider ?? VideoAgentProvider.kiloCode;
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
    if (_inputMode == Create2dInputMode.video) {
      _aspectRatio = 'original';
    }

    if (widget.initialDurationSec != null) {
      const allowed = [15, 30, 60, 90, 120, 180];
      _durationSec = allowed.firstWhere(
        (d) => d >= widget.initialDurationSec!,
        orElse: () => 180,
      );
    } else if (_isCalendarMode) {
      _durationSec = 60;
    }
    if (_stylePreset == '3d_studio' && hasPlanFeature(ref, 'video_3d')) {
      _studioType = '3d';
    }

    final preAttachments = widget.initialAttachmentPaths;
    final preLibrary = widget.initialLibraryItems;
    if ((preAttachments != null && preAttachments.isNotEmpty) ||
        (preLibrary != null && preLibrary.isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (preLibrary != null && preLibrary.isNotEmpty) {
          _attachLibraryItems(preLibrary);
        }
        if (preAttachments != null && preAttachments.isNotEmpty) {
          _enqueueLocalPaths(preAttachments);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant Create2dVideoSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_providerCustomizedByUser && widget.snapshot != oldWidget.snapshot) {
      final best = widget.snapshot.bestAvailableProvider;
      if (best != null && best != _selectedProvider) {
        _selectedProvider = best;
      }
    }
  }

  void _selectInputMode(Create2dInputMode mode) {
    if (_inputMode == mode) return;
    final chars = ref.read(videoAgentCharactersProvider).valueOrNull ?? const <VideoAgentCharacter>[];
    final tpl = _selectedCustomStyle;
    final tplChar = tpl?.linkedCharacterId != null
        ? chars.where((c) => c.id == tpl!.linkedCharacterId).firstOrNull
        : null;
    setState(() {
      _inputMode = mode;
      _error = null;
      final currentPrompt = _promptController.text.trim();
      if (mode == Create2dInputMode.video) {
        _speakingCharacter = null;
        if (currentPrompt.isEmpty) {
          _promptController.text = kDefaultVideoEnhancePrompt;
        }
        _voiceMode = 'original_audio';
        _voiceCustomizedByUser = false;
        final tplRatio = tpl?.preferredAspectRatio;
        _aspectRatio = (tplRatio != null && const {'9:16', '16:9', '1:1'}.contains(tplRatio))
            ? tplRatio
            : 'original';
        if (tpl != null) _stabilizeVideo = tpl.stabilizeVideo;
      } else if (mode == Create2dInputMode.script) {
        if (currentPrompt == kDefaultVideoEnhancePrompt) {
          _promptController.clear();
        }
        _speakingCharacter ??= tplChar;
        final tplVoiceMode = tpl?.preferredVoiceMode;
        _voiceMode = (!_voiceCustomizedByUser &&
                tplVoiceMode != null &&
                const {'ai_voice', 'silent'}.contains(tplVoiceMode))
            ? tplVoiceMode
            : (_voiceMode == 'original_audio' || _voiceMode == 'custom_audio' || !_voiceCustomizedByUser
                ? 'ai_voice'
                : _voiceMode);
        if (_aspectRatio == 'original') {
          final tplRatio = tpl?.preferredAspectRatio;
          _aspectRatio = (tplRatio != null && const {'9:16', '16:9', '1:1'}.contains(tplRatio))
              ? tplRatio
              : '9:16';
        }
      } else if (mode == Create2dInputMode.voice) {
        if (currentPrompt == kDefaultVideoEnhancePrompt) {
          _promptController.clear();
        }
        _speakingCharacter ??= tplChar;
        _voiceMode = 'custom_audio';
        _voiceCustomizedByUser = false;
        if (_aspectRatio == 'original') {
          final tplRatio = tpl?.preferredAspectRatio;
          _aspectRatio = (tplRatio != null && const {'9:16', '16:9', '1:1'}.contains(tplRatio))
              ? tplRatio
              : '9:16';
        }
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

  void _applyStyleFieldsOnly(
    VideoAgentEditingStyle style, {
    required VideoAgentCharacter? linkedChar,
    bool preserveTimingOverrides = false,
  }) {
    final rawRm = style.renderMode.toLowerCase();
    final normalizedMode = const {'normal', '2d', '3d'}.contains(rawRm) ? rawRm : '2d';
    _selectedCustomStyle = style;
    _studioType = normalizedMode;
    _stylePreset = style.name;
    _useBrandIdentity = style.useBrandIdentity;
    _enhanceMedia = style.enhanceMedia;
    _denoiseVoice = style.denoiseVoice;
    _enhanceBeauty = style.enhanceBeauty;
    _stabilizeVolume = style.stabilizeVolume;
    _stabilizeVideo = style.stabilizeVideo;
    _upscaleQuality = style.upscaleQuality;
    _useStockImages = style.useStockImages;
    _useBackgroundMusic = style.useBackgroundMusic;
    _useSoundEffects = style.useSoundEffects;
    _useVideoEffects = style.useVideoEffects;

    if (!preserveTimingOverrides) {
      final nextSkills = <String>{
        'builtin:reel-caption-sync-engine',
        if (normalizedMode == '3d')
          'builtin:3d-pbr-cinematic-engine'
        else if (normalizedMode == '2d')
          'builtin:2d-animation',
        ...style.defaultSkillIds,
      };
      _selectedSkillIds = nextSkills;

      final prefRatio = style.preferredAspectRatio;
      if (_inputMode == Create2dInputMode.video) {
        _aspectRatio = (prefRatio != null && const {'9:16', '16:9', '1:1'}.contains(prefRatio))
            ? prefRatio
            : 'original';
      } else if (prefRatio != null && const {'9:16', '16:9', '1:1'}.contains(prefRatio)) {
        _aspectRatio = prefRatio;
      } else if (_aspectRatio == 'original') {
        _aspectRatio = '9:16';
      }

      if (widget.initialDurationSec == null) {
        _durationSec = style.preferredDurationSec ?? (_isCalendarMode ? 60 : null);
      }
      if (widget.initialVoiceMode == null &&
          !_voiceCustomizedByUser &&
          _inputMode == Create2dInputMode.script) {
        final prefVm = style.preferredVoiceMode;
        if (prefVm != null && const {'ai_voice', 'silent'}.contains(prefVm)) {
          _voiceMode = prefVm;
        }
      }
      if (style.preferredVoiceId != null && kAllowedVideoVoiceIds.contains(style.preferredVoiceId)) {
        _voiceId = style.preferredVoiceId!;
      }
      _voiceStyleController.text = style.preferredVoiceStyle?.trim() ?? '';
    }
    if (_inputMode != Create2dInputMode.video) {
      _speakingCharacter = linkedChar;
    }
  }

  void _applyCustomStyle(VideoAgentEditingStyle style) {
    final chars = ref.read(videoAgentCharactersProvider).valueOrNull ?? const <VideoAgentCharacter>[];
    final linkedChar = style.linkedCharacterId != null
        ? chars.where((c) => c.id == style.linkedCharacterId).firstOrNull
        : null;
    setState(() {
      _applyStyleFieldsOnly(style, linkedChar: linkedChar);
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
    _carouselNoteCtl.dispose();
    _maxTextLengthCtl.dispose();
    super.dispose();
  }

  void _initCalendarDefaults(
    CalendarAutomationOverview? overview,
    VideoAgentAccountsSnapshot? accountsSnap,
    List<VideoAgentEditingStyle> styles,
  ) {
    final cfg = _calCfg;
    if (cfg == null) return;
    final visibleStyles = styles.where((s) => !s.name.toLowerCase().contains('dark cyan')).toList();
    final chars = ref.read(videoAgentCharactersProvider).valueOrNull ?? const <VideoAgentCharacter>[];
    final firstExisting = overview == null
        ? null
        : cfg.pieces.map((p) => overview.byPieceId[p.id]).whereType<VideoCalendarAutomation>().firstOrNull;

    if (!_calendarTzInitialized && overview != null) {
      _calendarTzInitialized = true;
      _timezone = overview.defaultTimezone.isNotEmpty ? overview.defaultTimezone : 'UTC';
      if (firstExisting != null) {
        final parts = firstExisting.postingTime.split(':');
        if (parts.length == 2) {
          final hh = int.tryParse(parts[0]) ?? 18;
          final mm = int.tryParse(parts[1]) ?? 0;
          _postingTime = TimeOfDay(hour: hh.clamp(0, 23), minute: mm.clamp(0, 59));
        }
        if (firstExisting.timezone.isNotEmpty) _timezone = firstExisting.timezone;
        _aspectRatio = firstExisting.aspectRatio;
        _durationSec = firstExisting.durationSec;
        _voiceMode = firstExisting.voiceMode;
        _voiceId = firstExisting.voiceId;
        _delayedPolicy = firstExisting.delayedPolicy == 'notify_hold'
            ? 'auto_publish_when_ready'
            : firstExisting.delayedPolicy;
        if (firstExisting.skillIds.isNotEmpty) _selectedSkillIds = {...firstExisting.skillIds};
        if (firstExisting.provider != null) {
          _selectedProvider = firstExisting.provider!;
          _providerCustomizedByUser = true;
        }
      }
    }

    if (!_calendarDefaultsApplied && accountsSnap != null) {
      _calendarDefaultsApplied = true;
      if (!_providerCustomizedByUser && accountsSnap.defaultProvider != null) {
        _selectedProvider = accountsSnap.defaultProvider!;
      }
    }

    if (!_calendarStyleRestored && visibleStyles.isNotEmpty) {
      _calendarStyleRestored = true;
      if (firstExisting?.styleId != null) {
        final found = visibleStyles.where((s) => s.id == firstExisting!.styleId).firstOrNull;
        if (found != null) {
          final linkedChar = found.linkedCharacterId != null
              ? chars.where((c) => c.id == found.linkedCharacterId).firstOrNull
              : null;
          _applyStyleFieldsOnly(found, linkedChar: linkedChar, preserveTimingOverrides: true);
          _appliedDefaultStyle = true;
        }
      } else if (_selectedCustomStyle == null) {
        final allow3d = hasPlanFeature(ref, 'video_3d');
        final def = visibleStyles.where((s) => s.isDefault && (allow3d || s.renderMode.toLowerCase() != '3d')).firstOrNull ??
            visibleStyles.where((s) => s.isOfficial && (allow3d || s.renderMode.toLowerCase() != '3d')).firstOrNull ??
            visibleStyles.first;
        final linkedChar = def.linkedCharacterId != null
            ? chars.where((c) => c.id == def.linkedCharacterId).firstOrNull
            : null;
        _applyStyleFieldsOnly(def, linkedChar: linkedChar);
        _appliedDefaultStyle = true;
      }
    }

    if (!_calendarCarouselRestored && _calHasCarousel) {
      _calendarCarouselRestored = true;
      final existingCarousel = overview == null
          ? null
          : cfg.pieces
              .map((p) => overview.byPieceId[p.id])
              .whereType<VideoCalendarAutomation>()
              .where((a) => a.contentType == 'carousel')
              .firstOrNull;
      if (existingCarousel != null) {
        final cfgSlide = (existingCarousel.productionConfig['slideCount'] as num?)?.toInt();
        if (cfgSlide != null && cfgSlide >= 2) _slideCount ??= cfgSlide.clamp(2, 12);
        final cfgPrompt = existingCarousel.productionConfig['designPrompt']?.toString();
        if (cfgPrompt != null && cfgPrompt.isNotEmpty && _carouselNoteCtl.text.isEmpty) {
          _carouselNoteCtl.text = cfgPrompt;
        }
      }
      final savedCarouselTplId = existingCarousel?.carouselTemplateId ??
          existingCarousel?.productionConfig['carouselTemplateId']?.toString();
      final carCatalog = ref.read(carouselTemplatesV2Provider).valueOrNull;
      if (carCatalog != null && carCatalog.templates.isNotEmpty && _selectedCarouselTemplate == null) {
        final matched = savedCarouselTplId != null && savedCarouselTplId.isNotEmpty
            ? carCatalog.templates.where((t) => t.id == savedCarouselTplId).firstOrNull
            : (carCatalog.templates.where((t) => t.isDefault).firstOrNull ??
                carCatalog.templates.where((t) => t.isRecommended).firstOrNull ??
                carCatalog.templates.first);
        if (matched != null) {
          _selectedCarouselTemplate = matched;
          _slideCount ??= matched.slideCountDefault;
        }
      } else if (_selectedCarouselTemplate == null) {
        Future.microtask(() async {
          try {
            final loaded = await ref.read(carouselTemplatesV2Provider.future);
            if (!mounted || _selectedCarouselTemplate != null) return;
            final matched = savedCarouselTplId != null && savedCarouselTplId.isNotEmpty
                ? loaded.templates.where((t) => t.id == savedCarouselTplId).firstOrNull
                : (loaded.templates.where((t) => t.isDefault).firstOrNull ??
                    loaded.templates.where((t) => t.isRecommended).firstOrNull ??
                    loaded.templates.firstOrNull);
            if (matched != null) {
              setState(() {
                _selectedCarouselTemplate = matched;
                _slideCount ??= matched.slideCountDefault;
              });
            }
          } catch (_) {}
        });
      }
    }

    if (!_calendarAccountsInitialized && overview != null) {
      _calendarAccountsInitialized = true;
      final existingMap = cfg.pieces
          .map((p) => overview.byPieceId[p.id])
          .whereType<VideoCalendarAutomation>()
          .firstOrNull;
      if (existingMap != null && existingMap.socialAccountIds.isNotEmpty) {
        for (final ch in overview.connectedAccounts) {
          if (existingMap.socialAccountIds.values.contains(ch.id) && _isChannelSelectable(ch)) {
            _selectedAccountIds.add(ch.id);
          }
        }
      } else {
        for (final ch in overview.connectedAccounts) {
          if (_isChannelSelectable(ch)) {
            _selectedAccountIds.add(ch.id);
          }
        }
      }
    }
  }

  bool _isChannelSelectable(ConnectedSocialChannel ch) {
    if (ch.reauthRequired) return false;
    return _calTypes.any((t) => ch.supportsKind(t));
  }

  String? _channelCompatibilityHint(ConnectedSocialChannel ch) {
    if (ch.reauthRequired) return 'Reconnect account in Social Accounts before enabling.';
    final supported = _calTypes.where((t) => ch.supportsKind(t)).toList();
    final blocked = _calTypes.where((t) => !ch.supportsKind(t)).toList();
    if (supported.isEmpty) {
      return ch.ineligibilityReason(blocked.first) ?? 'Not supported for selected content type.';
    }
    if (blocked.isNotEmpty) {
      return 'Receives ${supported.join(" & ")} only (${blocked.join(", ")} skipped automatically).';
    }
    return null;
  }

  Future<void> _pickPostingTime() async {
    final picked = await showTimePicker(context: context, initialTime: _postingTime);
    if (picked != null && mounted) {
      setState(() => _postingTime = picked);
    }
  }

  String _calendarSummaryText() {
    final cfg = _calCfg;
    if (cfg == null) return '';
    final dates = cfg.pieces
        .map((p) => p.dateScheduled)
        .whereType<DateTime>()
        .map((d) => DateTime(d.year, d.month, d.day))
        .toSet()
        .toList()
      ..sort();
    final fmt = DateFormat('MMM d');
    final startEnd = dates.isEmpty
        ? '${cfg.pieces.length} item(s)'
        : dates.length == 1
            ? fmt.format(dates.first)
            : '${fmt.format(dates.first)} -> ${fmt.format(dates.last)} (${dates.length} dates)';
    final counts = <String>[];
    final textCount = cfg.pieces.where((p) => classifyCalendarPieceType(p) == 'text').length;
    final carouselCount = cfg.pieces.where((p) => classifyCalendarPieceType(p) == 'carousel').length;
    final videoCount = cfg.pieces.where((p) => classifyCalendarPieceType(p) == 'video').length;
    if (textCount > 0) counts.add('$textCount Text');
    if (carouselCount > 0) counts.add('$carouselCount Carousel');
    if (videoCount > 0) counts.add('$videoCount Video');
    return '$startEnd · ${cfg.pieces.length} items (${counts.join(', ')})';
  }

  Future<void> _saveCalendarAutomation() async {
    final cfg = _calCfg;
    if (cfg == null || _submitting) return;
    final okPlan = await guardPlanFeature(
      context,
      ref,
      featureKey: 'auto_post',
      title: 'Calendar Auto-Posting Locked',
      message:
          'Automated calendar rendering & direct auto-posting unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
    );
    if (!okPlan || !mounted) return;
    if (_selectedAccountIds.isEmpty) {
      setState(() => _error = 'Select at least one compatible connected platform.');
      return;
    }
    await ref.read(inFlightActionsProvider.notifier).runExclusive(
      'calendar_auto:batch:${cfg.calendarId}',
      () async {
        if (mounted) {
          setState(() {
            _submitting = true;
            _error = null;
          });
        }
        final parsedMaxLen = int.tryParse(_maxTextLengthCtl.text.trim());
        try {
          await ref.read(videoAgentApiProvider).scheduleCalendarAi2dBatch(
                calendarId: cfg.calendarId,
                calendarPieceIds: cfg.pieces.map((p) => p.id).toList(),
                provider: _calHasVideo ? _selectedProvider : null,
                styleId: _selectedCustomStyle?.id,
                carouselTemplateId: _selectedCarouselTemplate?.id,
                skillIds: _selectedSkillIds.toList(),
                voiceMode: _voiceMode,
                voiceId: _voiceId,
                aspectRatio: _aspectRatio,
                durationSec: _durationSec ?? 60,
                postingTime: _postingTimeFormatted,
                timezone: _timezone,
                socialAccountIds: _selectedAccountIds.toList(),
                productionConfig: {
                  'renderMode': _selectedCustomStyle?.renderMode ?? _studioType,
                  'studioType': (_selectedCustomStyle?.renderMode ?? _studioType) == '3d' ? '3d' : '2d',
                  'stylePreset': _stylePreset,
                  'useBrandIdentity': _useBrandIdentity,
                  'enhanceMedia': _enhanceMedia,
                  'denoiseVoice': _denoiseVoice,
                  'enhanceBeauty': _enhanceBeauty,
                  'stabilizeVolume': _stabilizeVolume,
                  'stabilizeVideo': _stabilizeVideo,
                  'upscaleQuality': _upscaleQuality,
                  'useStockImages': _useStockImages,
                  'useBackgroundMusic': _useBackgroundMusic,
                  'useSoundEffects': _useSoundEffects,
                  'useVideoEffects': _useVideoEffects,
                  if (_calHasCarousel && _selectedCarouselTemplate != null)
                    'carouselTemplateId': _selectedCarouselTemplate!.id,
                  if (_calHasCarousel && _slideCount != null) 'slideCount': _slideCount,
                  if (_calHasCarousel && _carouselNoteCtl.text.trim().isNotEmpty)
                    'designPrompt': _carouselNoteCtl.text.trim(),
                  if (_calHasText) 'textTone': _textToneNote,
                  if (_calHasText && parsedMaxLen != null && parsedMaxLen >= 40) 'maxTextLength': parsedMaxLen,
                },
                delayedPolicy: _delayedPolicy,
              );
          ref.invalidate(videoAgentCalendarAutomationsProvider(cfg.calendarId));
          if (mounted) Navigator.of(context).pop(true);
        } catch (e) {
          if (mounted) {
            final handled = await handlePlanLockError(context, ref, e);
            if (!handled && mounted) {
              setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
            }
          }
        } finally {
          if (mounted) setState(() => _submitting = false);
        }
      },
    );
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
          if (updated.isFailed && updated.isQuotaExhausted && mounted) {
            unawaited(CliAgentsManagerSheet.showManager(context, projectId: effectiveProjectId));
          }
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
      setState(() {
        _selectedProvider = picked;
        _providerCustomizedByUser = true;
      });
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
    // files stored locally in their Library and compress before R2 upload.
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
      if (it.type != VaultItemType.note && it.isFailed) {
        _refreshAttachmentsUi(() {
          _error = '"${it.name}" failed media processing (${it.compressionError ?? "please retry upload"}).';
        });
        continue;
      }

      if (it.type == VaultItemType.note) {
        final noteText = (it.noteContent ?? '').trim();
        if (noteText.isNotEmpty) {
          final existing = _promptController.text.trim();
          _promptController.text = existing.isEmpty ? noteText : '$existing\n\n$noteText';
        }
        continue;
      }

      final uploadSpec = it.resolveUploadFileSpec();
      final category = switch (it.type) {
        VaultItemType.video => 'video',
        VaultItemType.audio => 'audio',
        VaultItemType.image => 'image',
        _ => 'video',
      };
      final mimeType = it.mimeType ??
          (category == 'video'
              ? 'video/mp4'
              : category == 'audio'
                  ? 'audio/mpeg'
                  : 'image/jpeg');

      // Priority 1: If actively uploading right now, attach immediately & await its live upload future in background.
      final activeLibFuture = VaultItemsNotifier.activeUploadFor(it.id);
      if (activeLibFuture != null) {
        final completer = Completer<UploadedVideoAsset>();
        final allFuture = completer.future.then((u) => [u]);
        completer.future.ignore();
        allFuture.ignore();
        final attachment = _PendingAttachment(
          id: 'lib_wait_${it.id}_${DateTime.now().microsecondsSinceEpoch}',
          category: category,
          filename: uploadSpec.uploadFilename,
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
            final settledSpec = settled.resolveUploadFileSpec();
            final ready = UploadedVideoAsset(
              key: settled.r2Key ?? '',
              url: settled.r2Url ?? '',
              category: category,
              filename: settledSpec.uploadFilename,
              mimeType: settled.mimeType ?? mimeType,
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

      // Priority 2: Uploaded raw or optimized (even while compressionStatus is still processing/queued):
      // attach immediately! Worker's resolveLibraryKeyForRender awaits optimization before sandbox starts.
      if (it.r2Key != null && it.r2Key!.isNotEmpty && it.r2Url != null && it.r2Url!.isNotEmpty) {
        final ready = UploadedVideoAsset(
          key: it.r2Key!,
          url: it.r2Url!,
          category: category,
          filename: uploadSpec.uploadFilename,
          mimeType: mimeType,
          sizeBytes: it.fileSizeBytes > 0 ? it.fileSizeBytes : 1024,
        );
        final attachment = _PendingAttachment(
          id: 'lib_${it.id}_${DateTime.now().microsecondsSinceEpoch}',
          category: category,
          filename: uploadSpec.uploadFilename,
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

      // Priority 3: Cloud URL/upload still finalizing (e.g. URL import in flight): wait cleanly in background.
      if (it.isUploading || it.isCompressing) {
        final completer = Completer<UploadedVideoAsset>();
        final allFuture = completer.future.then((u) => [u]);
        completer.future.ignore();
        allFuture.ignore();
        final attachment = _PendingAttachment(
          id: 'lib_sync_${it.id}_${DateTime.now().microsecondsSinceEpoch}',
          category: category,
          filename: uploadSpec.uploadFilename,
          sizeBytes: it.fileSizeBytes > 0 ? it.fileSizeBytes : 1024,
          uploadFuture: completer.future,
          uploadAllFuture: allFuture,
          localPath: it.localPath,
        )..progress = 0.5;
        _refreshAttachmentsUi(() {
          _error = null;
          _pendingAttachments.add(attachment);
        });
        unawaited(() async {
          try {
            final settled = await ref.read(vaultItemsProvider.notifier).waitUntilCloudKeyReady(it.id);
            final settledSpec = settled.resolveUploadFileSpec();
            final ready = UploadedVideoAsset(
              key: settled.r2Key ?? '',
              url: settled.r2Url ?? '',
              category: category,
              filename: settledSpec.uploadFilename,
              mimeType: settled.mimeType ?? mimeType,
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
        if (f.existsSync()) {
          localFallbackEntries.add((
            filename: uploadSpec.uploadFilename,
            ext: uploadSpec.ext,
            sizeBytes: f.lengthSync(),
            localPath: it.localPath,
            bytes: null,
          ));
          continue;
        }
      }

      _refreshAttachmentsUi(() {
        _error = '"${it.name}" is only stored on the original device and is not available locally or in Cloud Library.';
      });
    }

    if (localFallbackEntries.isNotEmpty) {
      await _handleSelectedFiles(api: api, entries: localFallbackEntries);
    }
  }

  Future<void> _openTemplatesSheet() async {
    final chosen = await EditingStylesManagerSheet.show(
      context,
      selectedStyleId: _selectedCustomStyle?.id,
    );
    if (chosen != null && mounted) {
      _applyCustomStyle(chosen);
    }
  }

  String _voiceModeSummaryLabel() {
    return switch (_voiceMode) {
      'original_audio' => 'Keep Video Speech',
      'custom_audio' => 'My Audio File',
      'silent' => 'Music / Silent',
      _ => 'AI Voice',
    };
  }

  Future<void> _submit() async {
    if (_submitting || _handedOffToBackground) return;
    final billing = readCreatorBilling(ref);
    final ent = billing?.entitlements;
    if (ent != null && ent.videosRemaining <= 0) {
      await showPlanUpgradeBottomSheet(
        context,
        ref,
        title: 'Monthly Video Limit Reached',
        message:
            'You have used all ${ent.maxVideosPerMonth} AI videos in this billing cycle. Upgrade your plan for more monthly renders.',
        requiredPlanId: billing?.effectivePlanId == 'starter_500' ? 'creator_1000' : 'pro_1500',
      );
      return;
    }
    final effectiveRenderMode = (_selectedCustomStyle?.renderMode ?? _studioType).toLowerCase();
    if (effectiveRenderMode == '3d' && !hasPlanFeature(ref, 'video_3d')) {
      await guardPlanFeature(
        context,
        ref,
        featureKey: 'video_3d',
        title: '3D Templates Locked',
        message: '3D AI Studio templates unlock on Creator (₹999/mo) and Pro (₹1,499/mo).',
      );
      return;
    }
    final maxDur = billing?.effectiveMaxDurationSec ?? 180;
    if (_inputMode == Create2dInputMode.script && _durationSec != null && _durationSec! > maxDur) {
      await showPlanUpgradeBottomSheet(
        context,
        ref,
        title: 'Video Duration Limit',
        message:
            'Your current plan supports videos up to ${maxDur ~/ 60}m ${maxDur % 60}s. Upgrade to Creator (₹999/mo) for up to 3-minute videos.',
        requiredPlanId: 'creator_1000',
      );
      return;
    }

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

    _submitting = true;
    _handedOffToBackground = true;
    setState(() {});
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
        if (_selectedCustomStyle != null) 'templateId': _selectedCustomStyle!.id,
        'renderMode': effectiveRenderMode,
        'studioType': effectiveRenderMode == '3d' ? '3d' : '2d',
        'inputMode': _inputMode.name,
        'aspectRatio': _aspectRatio,
        'durationMode': _inputMode == Create2dInputMode.script && _durationSec != null ? 'flexible' : 'auto',
        if (_inputMode == Create2dInputMode.script && _durationSec != null) 'durationSec': _durationSec,
        'style': _stylePreset,
        'voiceMode': _voiceMode,
        'voiceId': _voiceId,
        'enhanceMedia': _enhanceMedia,
        'denoiseVoice': _denoiseVoice,
        'enhanceBeauty': _enhanceBeauty,
        'stabilizeVolume': _stabilizeVolume,
        'stabilizeVideo': _stabilizeVideo,
        'upscaleQuality': _upscaleQuality,
        'useStockImages': _useStockImages,
        'useBackgroundMusic': _useBackgroundMusic,
        'useSoundEffects': _useSoundEffects,
        'useVideoEffects': _useVideoEffects,
        'useBrandIdentity': _useBrandIdentity,
        if (_inputMode != Create2dInputMode.video &&
            (_speakingCharacter?.id ?? _selectedCustomStyle?.linkedCharacterId) != null)
          'speakingCharacterId': _speakingCharacter?.id ?? _selectedCustomStyle!.linkedCharacterId!,
        if (_voiceMode == 'ai_voice' &&
            (_voiceId == 'auto' || _voiceId.startsWith('gemini_')) &&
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

    final calOverview = _isCalendarMode
        ? (ref.watch(videoAgentCalendarAutomationsProvider(_calCfg!.calendarId)).valueOrNull ??
            _calCfg!.initialOverview)
        : null;
    final calAccountsSnap = _isCalendarMode ? ref.watch(videoAgentAccountsProvider).valueOrNull : null;
    final calStyles = _isCalendarMode
        ? (ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[])
        : const <VideoAgentEditingStyle>[];
    if (_isCalendarMode &&
        ((calOverview != null && (!_calendarTzInitialized || !_calendarAccountsInitialized)) ||
            (!_calendarDefaultsApplied && calAccountsSnap != null) ||
            (!_calendarStyleRestored && calStyles.isNotEmpty))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _initCalendarDefaults(calOverview, calAccountsSnap, calStyles));
      });
    }
    final calConnectedAccounts = calOverview?.connectedAccounts ?? const <ConnectedSocialChannel>[];
    final calTzOptions = {
      ..._commonTimezones,
      if (_timezone.isNotEmpty) _timezone,
    }.toList();

    final activeModeLabel = (_selectedCustomStyle?.renderModeLabel ??
            (_studioType == 'normal' ? 'Normal' : (_studioType == '3d' ? '3D' : '2D')))
        .toUpperCase();
    final summaryParts = <String>[
      activeModeLabel,
      _aspectRatio,
      if (_inputMode == Create2dInputMode.script || _isCalendarMode)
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isCalendarMode ? 'AI Auto Post' : 'AI Studio',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                    ),
                    if (_isCalendarMode)
                      Text(
                        _calendarSummaryText(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: textSecondary),
                      ),
                  ],
                ),
              ),
              Builder(builder: (_) {
                final b = watchCreatorBilling(ref);
                final ent = b?.entitlements;
                final maxDur = b?.effectiveMaxDurationSec ?? 180;
                if (b == null) return const SizedBox.shrink();
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.primary.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    ent != null
                        ? '${ent.videosRemaining}/${ent.maxVideosPerMonth} left · ${maxDur}s'
                        : 'Max ${maxDur}s',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primary,
                    ),
                  ),
                );
              }),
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
                    if (!_isCalendarMode) ...[
                      // 3-Way Creation Mode Switcher (Video | Script | Audio)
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
                                label: 'Audio',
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
                    ],

                    // Apply user's default saved Template (or first official template) silently if available
                    Consumer(
                      builder: (_, ref, _) {
                        final visibleStyles =
                            ref.watch(videoAgentStylesProvider).valueOrNull ?? const <VideoAgentEditingStyle>[];
                        if (!_isCalendarMode && !_appliedDefaultStyle && visibleStyles.isNotEmpty) {
                          _appliedDefaultStyle = true;
                          final allow3d = hasPlanFeature(ref, 'video_3d');
                          final def = visibleStyles
                                  .where((s) => s.isDefault && (allow3d || s.renderMode.toLowerCase() != '3d'))
                                  .firstOrNull ??
                              visibleStyles
                                  .where((s) => s.isOfficial && (allow3d || s.renderMode.toLowerCase() != '3d'))
                                  .firstOrNull ??
                              visibleStyles.first;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && _selectedCustomStyle == null) _applyCustomStyle(def);
                          });
                        }
                        return const SizedBox.shrink();
                      },
                    ),

                    Builder(builder: (_) {
                      final liveSnap = ref.watch(videoAgentAccountsProvider).valueOrNull ?? widget.snapshot;
                      return Column(
                        children: [
                          VideoAgentEngineSelectorTile(
                            key: const Key('videoAgent.engineSelector'),
                            selectedProvider: _selectedProvider,
                            snapshot: liveSnap,
                            onTap: _openEngineSelector,
                            surface: surface,
                            border: border,
                            textPrimary: textPrimary,
                            textSecondary: textSecondary,
                          ),
                          if (liveSnap.accountFor(_selectedProvider).isQuotaActivelyExhausted ||
                              liveSnap.areOnlyFreeModelsExhausted) ...[
                            const SizedBox(height: 10),
                            _QuotaWarningBanner(
                              account: liveSnap.accountFor(_selectedProvider),
                              onlyFreeExhausted: liveSnap.areOnlyFreeModelsExhausted,
                              textPrimary: textPrimary,
                              onSwitchOrAddModel: _openEngineSelector,
                              onOpenSettings: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const VideoAgentSettingsScreen()),
                                );
                              },
                            ),
                          ],
                        ],
                      );
                    }),
                    const SizedBox(height: 12),

                    // Primary Upload Area first for Video & Voice modes (omitted in Calendar Automation mode)
                    if (!_isCalendarMode && _inputMode != Create2dInputMode.script) ...[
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

                    if (!_isCalendarMode) ...[
                      TextField(
                        key: const Key('videoAgent.promptField'),
                        controller: _promptController,
                        maxLines: _inputMode == Create2dInputMode.script ? 4 : (_inputMode == Create2dInputMode.voice ? 2 : 3),
                        style: TextStyle(color: textPrimary, fontSize: 13.5),
                        decoration: fieldDeco(promptLabel, hint: promptHint),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // Extra media & reference files strip in Script mode
                    if (!_isCalendarMode && _inputMode == Create2dInputMode.script) ...[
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

                    // Templates Selector Button (replaces Brand Identity checkbox + Advanced Settings row)
                    InkWell(
                      key: const Key('videoAgent.templatesButton'),
                      onTap: _openTemplatesSheet,
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _selectedCustomStyle != null
                                ? AppTheme.primary.withValues(alpha: 0.45)
                                : border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: AppTheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(Icons.auto_awesome_mosaic_rounded, size: 20, color: AppTheme.primary),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          _selectedCustomStyle != null
                                              ? _selectedCustomStyle!.name
                                              : 'Templates',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: textPrimary,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppTheme.primary.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          activeModeLabel,
                                          style: TextStyle(
                                            color: AppTheme.primary,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Templates · ${summaryParts.join(' · ')}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: textSecondary, fontSize: 11.5),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Browse',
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

                    if (_isCalendarMode) ...[
                      if (_calHasVideo) ...[
                        const SizedBox(height: 10),
                        Text('Video Settings', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 4),
                        Text(
                          'Configured via Selected Template above (${summaryParts.join(' · ')})',
                          style: TextStyle(color: textSecondary, fontSize: 11.5),
                        ),
                      ],
                      if (_calHasCarousel) ...[
                        const SizedBox(height: 14),
                        Text('Carousel Settings', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 8),
                        InkWell(
                          key: const Key('calendarAuto.carouselTemplateBtn'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () async {
                            final picked = await showCarouselTemplatePickerV2(
                              context,
                              currentTemplateId: _selectedCarouselTemplate?.id,
                            );
                            if (picked != null && mounted) {
                              setState(() {
                                _selectedCarouselTemplate = picked;
                                _slideCount ??= picked.slideCountDefault;
                              });
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: _selectedCarouselTemplate != null
                                    ? AppTheme.primary.withValues(alpha: 0.45)
                                    : border,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.view_carousel_rounded, size: 18, color: AppTheme.primary),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _selectedCarouselTemplate != null
                                        ? 'Carousel Template: ${_selectedCarouselTemplate!.name} (${_selectedCarouselTemplate!.aspectRatio})'
                                        : 'Carousel Template: Auto (Project Default / Top Rated)',
                                    style: TextStyle(color: textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Icon(Icons.chevron_right_rounded, size: 18, color: textSecondary),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<int?>(
                                initialValue: _slideCount,
                                isExpanded: true,
                                dropdownColor: surface,
                                style: TextStyle(color: textPrimary, fontSize: 12.5),
                                decoration: fieldDeco('Max Slides (Optional)'),
                                items: const [
                                  DropdownMenuItem<int?>(value: null, child: Text('Auto (Default)')),
                                  DropdownMenuItem<int?>(value: 5, child: Text('5 Slides')),
                                  DropdownMenuItem<int?>(value: 6, child: Text('6 Slides')),
                                  DropdownMenuItem<int?>(value: 7, child: Text('7 Slides')),
                                  DropdownMenuItem<int?>(value: 8, child: Text('8 Slides')),
                                  DropdownMenuItem<int?>(value: 10, child: Text('10 Slides')),
                                ],
                                onChanged: (v) => setState(() => _slideCount = v),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: _carouselNoteCtl,
                                style: TextStyle(color: textPrimary, fontSize: 12.5),
                                decoration: fieldDeco('Visual Note (optional)'),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_calHasText) ...[
                        const SizedBox(height: 14),
                        Text('Text Post Settings', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: DropdownButtonFormField<String>(
                                initialValue: _textToneNote,
                                isExpanded: true,
                                dropdownColor: surface,
                                style: TextStyle(color: textPrimary, fontSize: 12.5),
                                decoration: fieldDeco('Writing Style'),
                                items: const [
                                  DropdownMenuItem(value: 'concise', child: Text('Concise (Default)')),
                                  DropdownMenuItem(value: 'story', child: Text('Hook & Story')),
                                  DropdownMenuItem(value: 'educational', child: Text('Step-by-Step')),
                                ],
                                onChanged: (v) => setState(() => _textToneNote = v ?? 'concise'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: _maxTextLengthCtl,
                                keyboardType: TextInputType.number,
                                style: TextStyle(color: textPrimary, fontSize: 12.5),
                                decoration: fieldDeco('Max Chars', hint: 'Auto'),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 14),
                      Text('Posting Schedule', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              key: const Key('aiAutoPost.postingTime'),
                              onTap: _pickPostingTime,
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: surface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: border),
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.schedule_rounded, size: 18, color: AppTheme.primary),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('Posting Time', style: TextStyle(color: textSecondary, fontSize: 10.5)),
                                          Text(
                                            _postingTimeFormatted,
                                            style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700, fontSize: 13.5),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: const Key('aiAutoPost.timezone'),
                              initialValue: _timezone,
                              isExpanded: true,
                              dropdownColor: surface,
                              style: TextStyle(color: textPrimary, fontSize: 12.5),
                              decoration: fieldDeco('Timezone'),
                              items: calTzOptions
                                  .map((tz) => DropdownMenuItem(value: tz, child: Text(tz, overflow: TextOverflow.ellipsis)))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setState(() => _timezone = v);
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text('Platforms', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 6),
                      if (calConnectedAccounts.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: border),
                          ),
                          child: Text(
                            'No active social accounts connected on this project yet.',
                            style: TextStyle(color: textSecondary, fontSize: 12),
                          ),
                        )
                      else
                        Material(
                          color: surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: border),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: calConnectedAccounts.map((acc) {
                              final selectable = _isChannelSelectable(acc);
                              final hint = _channelCompatibilityHint(acc);
                              final checked = selectable && _selectedAccountIds.contains(acc.id);
                              return CheckboxListTile(
                                value: checked,
                                onChanged: !selectable
                                    ? null
                                    : (v) {
                                        setState(() {
                                          if (v == true) {
                                            _selectedAccountIds.add(acc.id);
                                          } else {
                                            _selectedAccountIds.remove(acc.id);
                                          }
                                        });
                                      },
                                dense: true,
                                activeColor: AppTheme.primary,
                                checkColor: Colors.white,
                                title: Row(
                                  children: [
                                    Text(
                                      acc.platformTitle,
                                      style: TextStyle(
                                        color: selectable ? textPrimary : textSecondary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        acc.username != null && acc.username!.isNotEmpty
                                            ? '@${acc.username}'
                                            : acc.accountName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: textSecondary, fontSize: 12),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: hint != null
                                    ? Text(
                                        hint,
                                        style: TextStyle(
                                          color: selectable ? AppTheme.primary : AppTheme.warning,
                                          fontSize: 11,
                                        ),
                                      )
                                    : null,
                              );
                            }).toList(),
                          ),
                        ),
                    ],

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
                key: _isCalendarMode ? const Key('aiAutoPost.setAutomationButton') : null,
                onPressed: _submitting ? null : (_isCalendarMode ? _saveCalendarAutomation : _submit),
                icon: Icon(_isCalendarMode ? Icons.auto_awesome_rounded : Icons.cloud_upload_rounded),
                label: Text(
                  _isCalendarMode
                      ? (_submitting ? 'Saving...' : 'Set Automation')
                      : (_submitting ? 'Starting...' : 'Create Video'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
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
                      job.isCompleted ? 'Your AI video is ready!' : job.stageLabel,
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
    required this.onlyFreeExhausted,
    required this.textPrimary,
    required this.onSwitchOrAddModel,
    required this.onOpenSettings,
  });

  final VideoAgentAccount account;
  final bool onlyFreeExhausted;
  final Color textPrimary;
  final VoidCallback onSwitchOrAddModel;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final resetLabel = account.quotaResetLabel;
    final headline = onlyFreeExhausted
        ? 'Free AI model credits exhausted'
        : '${account.provider.displayName} credits exhausted'
            '${resetLabel != null ? ' · Resets in $resetLabel' : ''}';
    final detail = onlyFreeExhausted
        ? 'Free model credits are currently empty. Add your own AI account or Custom API key to continue rendering.'
        : 'Hold or tap Configure CLI Agents to switch to another AI model or disconnect this account.';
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
                  headline,
                  style: TextStyle(color: AppTheme.warning, fontSize: 12.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            detail,
            style: TextStyle(color: textPrimary, fontSize: 11.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: onSwitchOrAddModel,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.warning,
                  side: BorderSide(color: AppTheme.warning),
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                child: Text(
                  onlyFreeExhausted ? 'Add AI Account' : 'Switch Model',
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(fontSize: 12),
                ),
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
