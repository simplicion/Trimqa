import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/config/app_config.dart';
import '../../../core/media/gallery_saver.dart';
import '../../../core/providers.dart';
import '../../../core/services/active_tasks_service.dart';
import '../../../core/state/optimistic_ui.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../models/video_agent_models.dart';
import '../providers/video_agent_providers.dart';
import 'agent_connect_flow_sheet.dart';

String jobResumeActionKey(String jobId) => 'video_job:resume:$jobId';
String jobCancelActionKey(String jobId) => 'video_job:cancel:$jobId';
String jobDeleteActionKey(String jobId) => 'video_job:delete:$jobId';
String jobCheckpointDeleteActionKey(String jobId) => 'video_job:checkpoint:$jobId';

/// Downloads a rendered MP4 (trying direct CDN first, then falling back to the authenticated
/// backend stream endpoint if CDN is blocked/throttled by the mobile carrier) and saves it into
/// the device gallery via [GallerySaver].
Future<bool> downloadVideoToGallery(
  BuildContext context,
  VideoRenderJob job, {
  WidgetRef? ref,
  void Function(double fraction)? onProgress,
}) async {
  final url = job.outputVideoUrl;
  final hasFallback = job.id.isNotEmpty;
  if ((url == null || url.isEmpty) && !hasFallback) return false;

  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.showSnackBar(const SnackBar(content: Text('Downloading video to device...')));

  File? tempFile;
  try {
    final dir = await getTemporaryDirectory();
    final shortId = job.id.length >= 8 ? job.id.substring(0, 8) : job.id;
    final fileName = 'trimqa_2d_${shortId}_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final savePath = '${dir.path}/$fileName';
    tempFile = File(savePath);

    final cdnDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 25),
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
            if (total > 0) onProgress?.call((received / total).clamp(0.0, 1.0));
          },
        );
        if (await tempFile.exists() && await tempFile.length() > 1024) {
          downloaded = true;
        }
      } catch (e) {
        lastErr = e;
      }
    }

    if (!downloaded && hasFallback) {
      final token = ref != null
          ? await ref.read(tokenStoreProvider).accessToken
          : null;
      final proxyUrl = '${AppConfig.apiBaseUrl}/api/v1/video-agent/jobs/${job.id}/media';
      await apiDio.download(
        proxyUrl,
        savePath,
        options: Options(
          headers: {
            if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
        ),
        onReceiveProgress: (received, total) {
          if (total > 0) onProgress?.call((received / total).clamp(0.0, 1.0));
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
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(ok ? 'Saved to your phone gallery (Movies/Trimqa)!' : 'Saved to device storage.'),
        ),
      );
    }
    return ok;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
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

/// Navigates straight to the multi-platform post composer (Instagram, YouTube, Facebook, LinkedIn)
/// prefilled with the rendered R2 MP4.
void openSocialPostWithVideo(BuildContext context, VideoRenderJob job, {String? projectId}) {
  final url = job.outputVideoUrl;
  if (url == null || url.isEmpty) return;

  final query = projectId != null && projectId.isNotEmpty ? '?projectId=${Uri.encodeComponent(projectId)}' : '';
  context.push(
    '/posts/new$query',
    extra: <String, dynamic>{
      'mediaUrls': <String>[url],
      'mediaType': 'video',
      'content': job.prompt,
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

        VideoAgentProvider? linkedProvider;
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
                const SizedBox(height: 8),
                for (final prov in VideoAgentProvider.values) ...[
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.of(ctx).pop(null);
                        final linked = await AgentConnectFlowSheet.show(
                          context,
                          provider: prov,
                          projectId: ref.read(activeVideoAgentProjectIdProvider),
                        );
                        if (linked == true) {
                          linkedProvider = prov;
                          ref.invalidate(videoAgentAccountsProvider);
                        }
                      },
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                      label: Text('Sign in new ${prov.displayName} ID & Continue'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: textPrimary,
                        side: BorderSide(color: border),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
              ],
            ),
          ),
        );
        final picked = chosen ?? linkedProvider;
        if (picked == null) return null;
        targetProvider = picked;
      }

      return _executeResumeOptimistic(ref, job, targetProvider);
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
  final optimistic = job.copyWith(
    provider: effectiveProvider,
    status: 'QUEUED',
    progressPercent: job.progressPercent < 5 ? 5 : job.progressPercent,
    progressMessage: 'Resuming from checkpoint...',
    clearError: true,
  );
  final epoch = overlay.applyPatch(job.id, optimistic);

  try {
    final resumed = await ref.read(videoAgentApiProvider).resumeJob(
          jobId: job.id,
          provider: provider,
          projectId: effectiveProjectId,
        );
    overlay.commitSuccess(job.id, epoch, serverItem: resumed);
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

/// Immediately flips an active job to CANCELLED in UI and syncs cancellation in background.
Future<void> cancelVideoJobOptimistically(WidgetRef ref, VideoRenderJob job) async {
  await ref.read(inFlightActionsProvider.notifier).runExclusive(
    jobCancelActionKey(job.id),
    () async {
      final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
      final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
      final overlay = ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier);
      if (job.id.startsWith('opt_render_')) {
        cancelOptimisticVideoSubmission(job.id);
        overlay.markDeleted(job.id);
        ref.read(activeTasksProvider.notifier).dismiss('video:${job.id}');
        showGlobalSuccess('Upload & render cancelled');
        return;
      }
      final epoch = overlay.applyPatch(
        job.id,
        job.copyWith(
          status: 'CANCELLED',
          progressMessage: 'Cancelled by user',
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

/// Immediately removes a finished/failed job from history after confirmation and rolls back on error.
Future<bool> deleteVideoJobOptimistically(WidgetRef ref, VideoRenderJob job) async {
  final result = await ref.read(inFlightActionsProvider.notifier).runExclusive<bool>(
    jobDeleteActionKey(job.id),
    () async {
      final projectKey = ref.read(activeVideoAgentProjectIdProvider) ?? '';
      final effectiveProjectId = projectKey.isNotEmpty ? projectKey : null;
      final overlay = ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier);
      final epoch = overlay.markDeleted(job.id);
      try {
        await ref.read(videoAgentApiProvider).deleteJob(job.id, projectId: effectiveProjectId);
        overlay.commitSuccess(job.id, epoch);
        ref.invalidate(videoRenderJobsProvider);
        ref.invalidate(videoAgentAccountsProvider);
        showGlobalSuccess('Render entry deleted');
        return true;
      } catch (e) {
        overlay.rollback(job.id, epoch);
        showGlobalError('Could not delete render: ${errorText(e)}');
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
