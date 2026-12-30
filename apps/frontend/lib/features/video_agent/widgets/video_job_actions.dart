import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/config/app_config.dart';
import '../../../core/media/gallery_saver.dart';
import '../../../core/providers.dart';
import '../../../core/services/active_tasks_service.dart';
import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../data/video_agent_api.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'cli_agents_sheet.dart';

String jobResumeActionKey(String jobId) => 'video_job:resume:$jobId';
String jobCancelActionKey(String jobId) => 'video_job:cancel:$jobId';
String jobDeleteActionKey(String jobId) => 'video_job:delete:$jobId';
String jobCheckpointDeleteActionKey(String jobId) => 'video_job:checkpoint:$jobId';

class VideoDownloadState {
  const VideoDownloadState({
    required this.jobId,
    required this.status,
    required this.progress,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.savedPath,
    this.error,
  });

  final String jobId;
  final String status; // 'downloading' | 'completed' | 'failed'
  final double progress;
  final int receivedBytes;
  final int totalBytes;
  final String? savedPath;
  final String? error;

  bool get isDownloading => status == 'downloading';
}

/// Manages resilient background video downloads across screens & app switches:
/// - On Android: hands off to [VideoDownloadService] (Foreground Service with live OS
///   notification progress bar, CDN -> API fallback, and MediaStore Gallery save).
/// - On other platforms: downloads via Dio into [GallerySaver] and tracks progress in [ActiveTasksNotifier].
class VideoDownloadManager {
  VideoDownloadManager._();

  static const _deviceChannel = MethodChannel('com.workspace180.socialmanager/device');
  static const _eventsChannel = EventChannel('com.workspace180.socialmanager/video_downloads');

  static final ValueNotifier<Map<String, VideoDownloadState>> states =
      ValueNotifier<Map<String, VideoDownloadState>>(const {});

  static StreamSubscription<dynamic>? _eventSub;
  static ActiveTasksNotifier? _tasksNotifier;
  static final Map<String, String?> _jobProjectIds = {};
  static final Map<String, Completer<bool>> _pendingCompleters = {};
  static final Map<String, void Function(double)> _progressCallbacks = {};

  static bool get _isAndroidNative {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  static void _ensureListening() {
    if (_eventSub != null || !_isAndroidNative) return;
    try {
      _eventSub = _eventsChannel.receiveBroadcastStream().listen(
        (raw) {
          if (raw is! Map) return;
          final map = Map<String, dynamic>.from(raw);
          final jobId = map['jobId']?.toString() ?? '';
          if (jobId.isEmpty) return;
          final status = map['status']?.toString() ?? 'downloading';
          final progress = ((map['progress'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
          final received = (map['receivedBytes'] as num?)?.toInt() ?? 0;
          final total = (map['totalBytes'] as num?)?.toInt() ?? 0;
          final title = map['title']?.toString() ?? 'Trimqa Video';
          final savedPath = map['savedPath']?.toString();
          final error = map['error']?.toString();

          final next = VideoDownloadState(
            jobId: jobId,
            status: status,
            progress: progress,
            receivedBytes: received,
            totalBytes: total,
            savedPath: savedPath,
            error: error,
          );
          _updateState(next, title: title);
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  static void _updateState(VideoDownloadState next, {String title = 'Trimqa Video'}) {
    states.value = {...states.value, next.jobId: next};
    _progressCallbacks[next.jobId]?.call(next.progress);

    final pct = (next.progress * 100).round().clamp(0, 100);
    final notifier = _tasksNotifier;
    if (notifier != null) {
      if (next.status == 'downloading') {
        final mbRecv = next.receivedBytes > 0 ? (next.receivedBytes / (1024 * 1024)).toStringAsFixed(1) : null;
        final mbTot = next.totalBytes > 0 ? (next.totalBytes / (1024 * 1024)).toStringAsFixed(1) : null;
        final stage = (mbRecv != null && mbTot != null)
            ? 'Downloading ($pct% · $mbRecv / $mbTot MB)'
            : (pct > 0 ? 'Downloading ($pct%)...' : 'Downloading video...');
        notifier.upsert(
          ActiveTaskItem(
            id: 'download:${next.jobId}',
            kind: 'video_export',
            projectId: _jobProjectIds[next.jobId],
            title: title,
            stage: stage,
            progress: pct,
            status: ActiveTaskStatus.running,
            updatedAt: DateTime.now(),
            route: '/video-agent/${next.jobId}',
          ),
          notify: false,
        );
      } else if (next.status == 'completed') {
        notifier.complete(
          'download:${next.jobId}',
          stage: 'Saved to Gallery (Movies/Trimqa)',
          route: '/video-agent/${next.jobId}',
        );
        _progressCallbacks.remove(next.jobId);
        _pendingCompleters.remove(next.jobId)?.complete(true);
      } else if (next.status == 'failed') {
        notifier.fail(
          'download:${next.jobId}',
          next.error ?? 'Could not download video.',
        );
        _progressCallbacks.remove(next.jobId);
        _pendingCompleters.remove(next.jobId)?.complete(false);
      }
    } else if (next.status != 'downloading') {
      _progressCallbacks.remove(next.jobId);
      _pendingCompleters.remove(next.jobId)?.complete(next.status == 'completed');
    }
  }

  static Future<void> _ensureNotificationPermission() async {
    if (!_isAndroidNative) return;
    try {
      final st = await Permission.notification.status;
      if (!st.isGranted) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Safe no-op in widget tests / unsupported OS versions
    }
  }

  static Future<bool> download(
    BuildContext context,
    VideoRenderJob job, {
    WidgetRef? ref,
    void Function(double fraction)? onProgress,
  }) async {
    final url = job.outputVideoUrl;
    final hasFallback = job.id.isNotEmpty;
    if ((url == null || url.isEmpty) && !hasFallback) return false;

    if (ref != null) {
      _tasksNotifier = ref.read(activeTasksProvider.notifier);
    }
    _jobProjectIds[job.id] = job.projectId;
    if (onProgress != null) {
      _progressCallbacks[job.id] = onProgress;
    }

    final messenger = ScaffoldMessenger.maybeOf(context);
    final existing = states.value[job.id];
    if (existing?.isDownloading == true) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Download already in progress — track live progress in notifications.')),
      );
      return _pendingCompleters[job.id]?.future ?? Future.value(true);
    }

    final shortId = job.id.length >= 8 ? job.id.substring(0, 8) : job.id;
    final fileName = 'trimqa_2d_${shortId}_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final displayTitle = (job.socialTitle != null && job.socialTitle!.trim().isNotEmpty)
        ? job.socialTitle!.trim()
        : 'Trimqa 2D Video';

    final token = ref != null ? await ref.read(tokenStoreProvider).accessToken : null;
    final fallbackUrl = hasFallback ? '${AppConfig.apiBaseUrl}/api/v1/video-agent/jobs/${job.id}/media' : null;

    if (_isAndroidNative) {
      await _ensureNotificationPermission();
      _ensureListening();
      final completer = Completer<bool>();
      _pendingCompleters[job.id] = completer;

      _updateState(
        VideoDownloadState(jobId: job.id, status: 'downloading', progress: 0.0),
        title: displayTitle,
      );

      try {
        final started = await _deviceChannel.invokeMethod<bool>('startBackgroundVideoDownload', {
          'jobId': job.id,
          'primaryUrl': url ?? '',
          'fallbackUrl': fallbackUrl ?? '',
          'authToken': token ?? '',
          'fileName': fileName,
          'title': displayTitle,
        });
        if (started == true) {
          messenger?.showSnackBar(
            const SnackBar(
              content: Text('Downloading in background — see notification bar for live progress.'),
            ),
          );
          return await completer.future;
        }
      } catch (_) {
        _pendingCompleters.remove(job.id);
        // Fall through to in-process Dio download
      }
    }

    messenger?.showSnackBar(
      const SnackBar(content: Text('Downloading video to device...')),
    );
    return _downloadViaDio(
      messenger: messenger,
      jobId: job.id,
      url: url,
      fallbackUrl: fallbackUrl,
      token: token,
      fileName: fileName,
      displayTitle: displayTitle,
    );
  }

  static Future<bool> _downloadViaDio({
    ScaffoldMessengerState? messenger,
    required String jobId,
    required String? url,
    required String? fallbackUrl,
    required String? token,
    required String fileName,
    required String displayTitle,
  }) async {
    _updateState(
      VideoDownloadState(jobId: jobId, status: 'downloading', progress: 0.0),
      title: displayTitle,
    );
    File? tempFile;
    try {
      final dir = await getTemporaryDirectory();
      final savePath = '${dir.path}/$fileName';
      tempFile = File(savePath);

      final cdnDio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 30),
          followRedirects: true,
        ),
      );
      final apiDio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(minutes: 10),
          followRedirects: true,
        ),
      );

      bool downloaded = false;
      Object? lastErr;

      if (url != null && url.isNotEmpty) {
        try {
          await cdnDio.download(
            url,
            savePath,
            onReceiveProgress: (received, total) {
              final frac = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
              _updateState(
                VideoDownloadState(
                  jobId: jobId,
                  status: 'downloading',
                  progress: frac,
                  receivedBytes: received,
                  totalBytes: total,
                ),
                title: displayTitle,
              );
            },
          );
          if (await tempFile.exists() && await tempFile.length() > 1024) {
            downloaded = true;
          }
        } catch (e) {
          lastErr = e;
        }
      }

      if (!downloaded && fallbackUrl != null && fallbackUrl.isNotEmpty) {
        await apiDio.download(
          fallbackUrl,
          savePath,
          options: Options(
            headers: {
              if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
            },
          ),
          onReceiveProgress: (received, total) {
            final frac = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
            _updateState(
              VideoDownloadState(
                jobId: jobId,
                status: 'downloading',
                progress: frac,
                receivedBytes: received,
                totalBytes: total,
              ),
              title: displayTitle,
            );
          },
        );
        if (await tempFile.exists() && await tempFile.length() > 1024) {
          downloaded = true;
        }
      }

      if (!downloaded) {
        throw lastErr ?? Exception('Video file download returned empty data.');
      }

      final ok = await GallerySaver.saveVideo(savePath, name: fileName);
      _updateState(
        VideoDownloadState(jobId: jobId, status: ok ? 'completed' : 'failed', progress: 1.0),
        title: displayTitle,
      );
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(ok ? 'Saved to your phone gallery (Movies/Trimqa)!' : 'Saved to device storage.'),
          ),
        );
      }
      return ok;
    } catch (e) {
      _updateState(
        VideoDownloadState(jobId: jobId, status: 'failed', progress: 0.0, error: errorText(e)),
        title: displayTitle,
      );
      if (messenger != null && messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Could not download video: ${errorText(e)}')),
        );
      }
      return false;
    } finally {
      try {
        if (tempFile != null && await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
    }
  }
}

/// Downloads a rendered MP4 using [VideoDownloadManager] (with OS background notification progress
/// on Android and gallery saving into Movies/Trimqa).
Future<bool> downloadVideoToGallery(
  BuildContext context,
  VideoRenderJob job, {
  WidgetRef? ref,
  void Function(double fraction)? onProgress,
}) =>
    VideoDownloadManager.download(context, job, ref: ref, onProgress: onProgress);

/// Returns true when text looks like an internal video generation prompt rather than social post copy.
bool looksLikeRenderDirectivePrompt(String? raw) {
  final s = (raw ?? '').trim().toLowerCase();
  if (s.isEmpty) return true;
  const markers = [
    'enhance my attached video clip',
    'crisp 2d motion graphics',
    'dynamic hook framing',
    'animated visual callout cards',
    'synchronized high-contrast captions',
    'while keeping my spoken voice clear',
    'render this 2d motion video',
    'create a 2d animated video',
    'create a 2d animation',
    'make a 2d animated video',
  ];
  var hits = 0;
  for (final m in markers) {
    if (s.contains(m)) hits++;
  }
  if (s.startsWith('enhance my attached') ||
      s.startsWith('create a 2d animated') ||
      s.startsWith('create a 2d animation') ||
      s.startsWith('render this 2d')) {
    return true;
  }
  if (s.contains('\nhook:') && (s.contains('\nscript:') || s.contains('\nvoiceover:'))) {
    return true;
  }
  return hits >= 2;
}

/// Navigates straight to the multi-platform post composer (Instagram, YouTube, Facebook, LinkedIn)
/// prefilled with the rendered R2 MP4 and AI-generated Title & Caption (never leaking raw render prompts).
void openSocialPostWithVideo(BuildContext context, VideoRenderJob job, {String? projectId}) {
  final url = job.outputVideoUrl;
  if (url == null || url.isEmpty) return;

  final effectiveProjectId = (projectId != null && projectId.isNotEmpty) ? projectId : job.projectId;
  final query = effectiveProjectId != null && effectiveProjectId.isNotEmpty
      ? '?projectId=${Uri.encodeComponent(effectiveProjectId)}'
      : '';
  final cleanCaption = (job.socialCaption != null &&
          job.socialCaption!.trim().isNotEmpty &&
          !looksLikeRenderDirectivePrompt(job.socialCaption))
      ? job.socialCaption!.trim()
      : null;
  final cleanTitle = (job.socialTitle != null &&
          job.socialTitle!.trim().isNotEmpty &&
          !looksLikeRenderDirectivePrompt(job.socialTitle))
      ? job.socialTitle!.trim()
      : null;

  context.push(
    '/posts/new$query',
    extra: <String, dynamic>{
      'mediaUrls': <String>[url],
      'mediaType': 'video',
      'videoJobId': job.id,
      'projectId': ?effectiveProjectId,
      'title': ?cleanTitle,
      'content': ?cleanCaption,
      if (job.outputThumbnailUrl != null) 'thumbnailUrl': job.outputThumbnailUrl,
    },
  );
}

/// Resumes a paused/failed job optimistically using its saved R2 checkpoint workspace.
/// - Deduplicates rapid multi-taps synchronously via [inFlightActionsProvider].
/// - Immediately updates the UI card to active `QUEUED` state before the API returns.
/// - Rolls back cleanly with an error banner if the backend rejects the resume.
Future<VideoRenderJob?> resumeOrSwitchAccountForJob(
  BuildContext context,
  WidgetRef ref,
  VideoRenderJob job,
) {
  return ref.read(inFlightActionsProvider.notifier).runExclusive<VideoRenderJob?>(
    jobResumeActionKey(job.id),
    () async {
      // Use warm account snapshot immediately if present so there is zero UI stall.
      final VideoAgentAccountsSnapshot? cached =
          ref.read(videoAgentAccountsProvider).valueOrNull;
      late VideoAgentAccountsSnapshot snapshot;
      if (cached == null) {
        try {
          snapshot = await ref.read(videoAgentAccountsProvider.future);
        } catch (e) {
          showGlobalError('Could not check account status: ${errorText(e)}');
          return null;
        }
      } else {
        snapshot = cached;
      }
      if (!context.mounted) return null;

      final defaultProv = snapshot.defaultProvider;
      final activeAccount =
          defaultProv != null ? snapshot.accountFor(defaultProv) : null;
      final needsSwitch = activeAccount == null ||
          !activeAccount.connected ||
          activeAccount.isQuotaActivelyExhausted;

      VideoAgentProvider? targetProvider = defaultProv;
      if (needsSwitch || job.isQuotaExhausted) {
        final otherAvailable = snapshot.accounts
            .where((a) => a.connected && !a.isQuotaActivelyExhausted)
            .firstOrNull;
        final waitLabel = activeAccount?.quotaResetLabel;

        final isLight = AppTheme.isLightOf(context);
        final bg = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
        final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
        final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
        final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

        bool openCliSheet = false;
        final chosen = await showModalBottomSheet<VideoAgentProvider?>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: bg,
          barrierColor: Colors.black.withValues(alpha: 0.72),
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            side: BorderSide(color: border),
          ),
          builder: (ctx) => Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              20,
              20,
              MediaQuery.of(ctx).padding.bottom + 28,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.bolt_rounded, color: AppTheme.warning),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Continue From Checkpoint',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  needsSwitch
                      ? 'Your ${activeAccount?.provider.displayName ?? "AI"} credits are exhausted${waitLabel != null ? " (resets in $waitLabel)" : ""}. '
                          '${job.hasSourceBundle ? "Your progress is safely saved — connect another ID or switch engines to resume without starting over." : "Connect another account to continue this video."}'
                      : 'Continue this video from your saved progress using ${activeAccount.provider.displayName}.',
                  style: TextStyle(fontSize: 13, color: textSecondary, height: 1.4),
                ),
                const SizedBox(height: 16),
                if (!needsSwitch)
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.of(ctx).pop(activeAccount.provider),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text('Continue with ${activeAccount.provider.displayName}'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.success,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                      ),
                    ),
                  ),
                if (otherAvailable != null &&
                    otherAvailable.provider != activeAccount?.provider) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.of(ctx).pop(otherAvailable.provider),
                      icon: const Icon(Icons.swap_horiz_rounded),
                      label: Text('Switch to ${otherAvailable.provider.displayName} & Continue'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('videoAgent.resumeChooseCliBtn'),
                    onPressed: () {
                      openCliSheet = true;
                      Navigator.of(ctx).pop(null);
                    },
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('Switch or Connect AI CLI Engine'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: textPrimary,
                      side: BorderSide(color: border),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        VideoAgentProvider? picked = chosen;
        if (picked == null && openCliSheet && context.mounted) {
          picked = await CliAgentsManagerSheet.showSelector(
            context,
            projectId: ref.read(activeVideoAgentProjectIdProvider),
            selectedProvider: otherAvailable?.provider ?? activeAccount?.provider ?? job.provider,
          );
          if (picked != null) {
            ref.invalidate(videoAgentAccountsProvider);
          }
        }
        if (picked == null) return null;
        targetProvider = picked;
      }

      return _executeResumeOptimistic(ref, job, targetProvider);
    },
  );
}

/// Lets the user pick any connected or newly configured AI CLI model and resumes the same video card with it.
Future<VideoRenderJob?> switchModelAndResumeJob(
  BuildContext context,
  WidgetRef ref,
  VideoRenderJob job,
) {
  return ref.read(inFlightActionsProvider.notifier).runExclusive<VideoRenderJob?>(
    jobResumeActionKey(job.id),
    () async {
      final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
      final effectiveProjectId = (job.projectId != null && job.projectId!.isNotEmpty)
          ? job.projectId!
          : (projectKey.isNotEmpty ? projectKey : null);
      final picked = await CliAgentsManagerSheet.showSelector(
        context,
        projectId: effectiveProjectId,
        selectedProvider: job.provider,
      );
      if (picked == null) return null;
      ref.invalidate(videoAgentAccountsProvider);
      return _executeResumeOptimistic(ref, job, picked);
    },
  );
}

Future<VideoRenderJob?> _executeResumeOptimistic(
  WidgetRef ref,
  VideoRenderJob job,
  VideoAgentProvider? provider,
) async {
  final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
  final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
  final overlay = ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier);
  final effectiveProvider = provider ?? job.provider;
  final nowUtc = DateTime.now().toUtc();
  final optimistic = job.copyWith(
    provider: effectiveProvider,
    status: 'QUEUED',
    progressPercent: job.progressPercent < 5 ? 5 : job.progressPercent,
    progressMessage: 'Resuming from checkpoint...',
    clearError: true,
    clearCompletedAt: true,
    updatedAt: nowUtc,
  );
  final epoch = overlay.applyPatch(job.id, optimistic);

  try {
    final resumed = await ref.read(videoAgentApiProvider).resumeJob(
          jobId: job.id,
          provider: provider,
          projectId: effectiveProjectId,
        );
    final settledResumed = resumed.updatedAt != null
        ? resumed
        : resumed.copyWith(updatedAt: DateTime.now().toUtc());
    overlay.commitSuccess(job.id, epoch, serverItem: settledResumed);
    ref.invalidate(videoRenderJobsProvider);
    ref.invalidate(videoAgentAccountsProvider);
    showGlobalSuccess('Resuming video from saved checkpoint!');
    return resumed;
  } catch (e) {
    overlay.rollback(job.id, epoch);
    showGlobalError('Could not resume: ${errorText(e)}');
    return null;
  }
}

/// Opens a quick bottom-sheet confirmation before cancelling an active or pending video job.
Future<bool> confirmAndCancelVideoJobOptimistically(
  BuildContext context,
  WidgetRef ref,
  VideoRenderJob job,
) async {
  final isPending = job.status == 'QUEUED';
  final isLight = AppTheme.isLightOf(context);
  final surface = isLight ? const Color(0xFFFFFFFF) : const Color(0xFF121214);
  final border = isLight ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
  final textPrimary = isLight ? const Color(0xFF09090B) : const Color(0xFFFAFAFA);
  final textSecondary = isLight ? const Color(0xFF52525B) : const Color(0xFFA1A1AA);

  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppTheme.error.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.cancel_outlined, color: AppTheme.error, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    isPending ? 'Cancel Pending Video?' : 'Cancel Video Render?',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: textPrimary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              isPending
                  ? 'Remove this pending video from your project build queue before it starts?'
                  : 'Stop this ongoing video build? Any saved checkpoint progress stays available if you resume later.',
              style: TextStyle(fontSize: 13.5, color: textSecondary, height: 1.35),
            ),
            if (job.prompt.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: isLight ? const Color(0xFFF4F4F5) : const Color(0xFF18181B),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border),
                ),
                child: Text(
                  job.prompt.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: textPrimary),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('videoJob.keepBuildingBtn'),
                    onPressed: () => Navigator.of(ctx).pop(false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: textPrimary,
                      side: BorderSide(color: border),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    child: const Text('Keep Building', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    key: const Key('videoJob.confirmCancelBtn'),
                    onPressed: () => Navigator.of(ctx).pop(true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.error,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    child: const Text('Yes, Cancel', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  if (confirmed == true) {
    await cancelVideoJobOptimistically(ref, job);
    return true;
  }
  return false;
}

/// Immediately flips an active job to CANCELLED in UI and syncs cancellation in background.
Future<void> cancelVideoJobOptimistically(WidgetRef ref, VideoRenderJob job) async {
  await ref.read(inFlightActionsProvider.notifier).runExclusive(
    jobCancelActionKey(job.id),
    () async {
      final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
      final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
      final overlay = ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier);
      if (job.id.startsWith('opt_render_')) {
        cancelOptimisticVideoSubmission(job.id, projectId: effectiveProjectId);
        overlay.markDeleted(job.id);
        ref.read(activeTasksProvider.notifier).dismiss('video:${job.id}');
        showGlobalSuccess('Upload & render cancelled');
        return;
      }
      final nowUtc = DateTime.now().toUtc();
      final epoch = overlay.applyPatch(
        job.id,
        job.copyWith(
          status: 'CANCELLED',
          progressMessage: 'Cancelled by user',
          completedAt: nowUtc,
          updatedAt: nowUtc,
        ),
      );
      try {
        final cancelled = await ref.read(videoAgentApiProvider).cancelJob(
              job.id,
              projectId: effectiveProjectId,
            );
        overlay.commitSuccess(job.id, epoch, serverItem: cancelled);
        ref.invalidate(videoRenderJobsProvider);
        ref.invalidate(videoAgentAccountsProvider);
      } catch (e) {
        overlay.rollback(job.id, epoch);
        showGlobalError('Could not cancel render: ${errorText(e)}');
      }
    },
  );
}

/// Immediately removes a finished/failed job (or its full version family) from Studio + database.
Future<bool> deleteVideoJobOptimistically(
  WidgetRef ref,
  VideoRenderJob job, {
  bool deleteFamily = false,
}) =>
    _deleteVideoJobCore(
      job: job,
      deleteFamily: deleteFamily,
      runExclusive: (key, action) => ref.read(inFlightActionsProvider.notifier).runExclusive<bool>(key, action),
      readActiveProjectId: () => ref.read(activeVideoAgentProjectIdProvider) ?? '',
      readOverlay: (projectKey) => ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier),
      readApi: () => ref.read(videoAgentApiProvider),
      dismissTask: (taskId) => ref.read(activeTasksProvider.notifier).dismiss(taskId),
      invalidateAfter: () {
        ref.invalidate(videoRenderJobsProvider);
        ref.invalidate(videoAgentAccountsProvider);
      },
    );

/// Container-safe variant used after modal bottom sheets pop so `WidgetRef` disposal never aborts deletion.
Future<bool> deleteVideoJobFromContainer(
  ProviderContainer container,
  VideoRenderJob job, {
  bool deleteFamily = false,
}) =>
    _deleteVideoJobCore(
      job: job,
      deleteFamily: deleteFamily,
      runExclusive: (key, action) => container.read(inFlightActionsProvider.notifier).runExclusive<bool>(key, action),
      readActiveProjectId: () => container.read(activeVideoAgentProjectIdProvider) ?? '',
      readOverlay: (projectKey) => container.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier),
      readApi: () => container.read(videoAgentApiProvider),
      dismissTask: (taskId) => container.read(activeTasksProvider.notifier).dismiss(taskId),
      invalidateAfter: () {
        container.invalidate(videoRenderJobsProvider);
        container.invalidate(videoAgentAccountsProvider);
      },
    );

Future<bool> _deleteVideoJobCore({
  required VideoRenderJob job,
  required bool deleteFamily,
  required Future<bool?> Function(String key, Future<bool> Function() action) runExclusive,
  required String Function() readActiveProjectId,
  required OptimisticOverlayNotifier<VideoRenderJob> Function(String projectKey) readOverlay,
  required VideoAgentApi Function() readApi,
  required void Function(String taskId) dismissTask,
  required VoidCallback invalidateAfter,
}) async {
  final result = await runExclusive(
    jobDeleteActionKey(job.id),
    () async {
      final projectKey = readActiveProjectId();
      final effectiveProjectId = (job.projectId != null && job.projectId!.isNotEmpty)
          ? job.projectId!
          : (projectKey.isNotEmpty ? projectKey : null);
      final overlay = readOverlay(projectKey);

      final idsToTombstone = <String>{
        job.id,
        if (deleteFamily) ...[
          job.rootJobId,
          for (final v in job.versions) v.id,
        ],
      };

      if (job.id.startsWith('opt_render_')) {
        cancelOptimisticVideoSubmission(job.id, projectId: effectiveProjectId);
        overlay.markDeleted(job.id);
        dismissTask('video:${job.id}');
        showGlobalSuccess('Video removed');
        return true;
      }

      final epochs = <String, int>{
        for (final id in idsToTombstone) id: overlay.markDeleted(id),
      };

      try {
        await readApi().deleteJob(
          job.id,
          projectId: effectiveProjectId,
          deleteFamily: deleteFamily,
        );
        for (final entry in epochs.entries) {
          overlay.commitSuccess(entry.key, entry.value);
        }
        invalidateAfter();
        showGlobalSuccess('Video deleted');
        return true;
      } catch (e) {
        for (final entry in epochs.entries) {
          overlay.rollback(entry.key, entry.value);
        }
        showGlobalError('Could not delete video: ${errorText(e)}');
        return false;
      }
    },
  );
  return result == true;
}

/// Immediately clears `hasSourceBundle` on checkpoint delete and rolls back on error.
Future<bool> deleteVideoCheckpointOptimistically(WidgetRef ref, VideoRenderJob job) async {
  final result = await ref.read(inFlightActionsProvider.notifier).runExclusive<bool>(
    jobCheckpointDeleteActionKey(job.id),
    () async {
      final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
      final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
      final overlay = ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier);
      if (job.id.startsWith('opt_render_')) return false;
      final epoch = overlay.applyPatch(job.id, job.copyWith(hasSourceBundle: false));
      try {
        await ref.read(videoAgentApiProvider).deleteCheckpoint(job.id, projectId: effectiveProjectId);
        overlay.commitSuccess(job.id, epoch);
        ref.invalidate(videoRenderJobsProvider);
        showGlobalSuccess('Checkpoint deleted');
        return true;
      } catch (e) {
        overlay.rollback(job.id, epoch);
        showGlobalError('Could not delete checkpoint: ${errorText(e)}');
        return false;
      }
    },
  );
  return result == true;
}

/// Immediately applies batch deletion/checkpoint cleanup in UI and syncs with backend.
Future<void> batchDeleteVideoJobsOptimistically(
  WidgetRef ref, {
  required List<VideoRenderJob> targets,
  required String target,
}) async {
  final isCheckpoints = target == 'checkpoints';
  final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
  final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
  final overlay = ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier);
  final epochs = <String, int>{};

  for (final job in targets) {
    epochs[job.id] = isCheckpoints
        ? overlay.applyPatch(job.id, job.copyWith(hasSourceBundle: false))
        : overlay.markDeleted(job.id);
  }

  try {
    final res = await ref.read(videoAgentApiProvider).batchDeleteJobs(
          jobIds: [for (final j in targets) j.id],
          target: target,
          projectId: effectiveProjectId,
        );
    for (final entry in epochs.entries) {
      overlay.commitSuccess(entry.key, entry.value);
    }
    final deleted = (res['deletedIds'] as List?)?.length ?? targets.length;
    ref.invalidate(videoRenderJobsProvider);
    ref.invalidate(videoAgentAccountsProvider);
    showGlobalSuccess(
      isCheckpoints ? 'Deleted $deleted checkpoint(s)' : 'Deleted $deleted render entry(s)',
    );
  } catch (e) {
    for (final entry in epochs.entries) {
      overlay.rollback(entry.key, entry.value);
    }
    showGlobalError('Could not complete batch delete: ${errorText(e)}');
  }
}
