import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/providers.dart';
import '../../../core/routing/app_navigation.dart';
import '../../../core/services/active_tasks_service.dart';
import '../../../core/services/media_upload_service.dart';
import '../../../core/state/optimistic_ui.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/vault_item.dart';
import '../../projects/project_provider.dart';
import '../data/video_agent_api.dart';
import '../models/video_agent_models.dart';
import '../widgets/agent_provider_sheet.dart';
import '../widgets/create_2d_video_sheet.dart';

final videoAgentApiProvider = Provider<VideoAgentApi>(
  (ref) => VideoAgentApi(ref.watch(apiClientProvider)),
);

/// Active project scope for AI 2D Studio (every connected engine, render job,
/// custom style, custom skill, credit balance & history stays 100% isolated per project).
final activeVideoAgentProjectIdProvider = Provider<String?>((ref) {
  return ref.watch(activeProjectProvider).valueOrNull?.id ?? ref.watch(activeProjectIdProvider);
});

final videoAgentAccountsProvider = FutureProvider.autoDispose<VideoAgentAccountsSnapshot>((ref) async {
  final projectId = ref.watch(activeVideoAgentProjectIdProvider);
  if (projectId == null || projectId.isEmpty) {
    return const VideoAgentAccountsSnapshot(accounts: [], hasConnectedAgent: false);
  }
  return ref.read(videoAgentApiProvider).fetchAccounts(projectId: projectId);
});

final videoRenderJobsProvider = FutureProvider.autoDispose<List<VideoRenderJob>>((ref) async {
  final projectId = ref.watch(activeVideoAgentProjectIdProvider);
  if (projectId == null || projectId.isEmpty) return const [];
  final list = await ref.read(videoAgentApiProvider).listJobs(
        projectId: projectId,
        grouped: true,
      );
  final projectKey = projectId;
  scheduleMicrotask(() {
    try {
      ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier).pruneReconciled(list);
    } catch (_) {}
  });
  return list;
});

final videoAgentSkillsProvider = FutureProvider.autoDispose<VideoSkillsCatalog>((ref) async {
  final projectId = ref.watch(activeVideoAgentProjectIdProvider);
  if (projectId == null || projectId.isEmpty) {
    return const VideoSkillsCatalog(skills: [], categories: []);
  }
  return ref.read(videoAgentApiProvider).listSkills(projectId: projectId);
});

final videoAgentStylesProvider = FutureProvider.autoDispose<List<VideoAgentEditingStyle>>((ref) async {
  final projectId = ref.watch(activeVideoAgentProjectIdProvider);
  if (projectId == null || projectId.isEmpty) return const [];
  return ref.read(videoAgentApiProvider).listStyles(projectId: projectId);
});

final videoAgentCharactersProvider = FutureProvider.autoDispose<List<VideoAgentCharacter>>((ref) async {
  final projectId = ref.watch(activeVideoAgentProjectIdProvider);
  if (projectId == null || projectId.isEmpty) return const [];
  return ref.read(videoAgentApiProvider).listCharacters(projectId: projectId);
});

final videoAgentCalendarAutomationsProvider =
    FutureProvider.autoDispose.family<CalendarAutomationOverview, String>((ref, calendarId) async {
  final overview = await ref.read(videoAgentApiProvider).listCalendarAutomations(calendarId);
  scheduleMicrotask(() {
    try {
      ref.read(optimisticCalendarAutomationsOverlayProvider(calendarId).notifier).pruneReconciled(overview.automations);
    } catch (_) {}
  });
  return overview;
});

// ─────────────────────────────────────────────────────────────────────────────
// Project-isolated Optimistic UI overlays — keep render jobs, styles, skills,
// and calendar automations instant on tap and 100% isolated per projectId.
// ─────────────────────────────────────────────────────────────────────────────

/// Determines when an authoritative [server] job snapshot is strictly fresher than
/// an in-flight or settled [patch] so live server progress & completion ALWAYS flow through.
bool shouldRenderJobYieldToServer(
  VideoRenderJob patch,
  VideoRenderJob server,
  bool settled,
) {
  // Always yield when server has strictly newer timestamp or higher attempt count.
  if (server.updatedAt != null &&
      patch.updatedAt != null &&
      server.updatedAt!.isAfter(patch.updatedAt!)) {
    return true;
  }
  if (server.attemptCount > patch.attemptCount) {
    return true;
  }
  if (server.completedAt != null && patch.completedAt == null) {
    return true;
  }
  if (server.progressPercent > patch.progressPercent) {
    return true;
  }
  // If patch is waiting in QUEUED and server already entered an active rendering stage or completed:
  if (patch.status == 'QUEUED' &&
      (server.isCompleted || (server.isActive && server.status != 'QUEUED'))) {
    return true;
  }

  if (!settled) {
    // While the API request is still in-flight, keep hiding stale FAILED / prior-attempt responses.
    return false;
  }

  // Once settled, yield as soon as server matches checkpoint/terminal mutations or differs post-update.
  if (patch.hasSourceBundle == false && server.hasSourceBundle == false) {
    return true;
  }
  if (server.status == patch.status &&
      server.progressPercent == patch.progressPercent &&
      server.progressMessage == patch.progressMessage &&
      server.hasSourceBundle == patch.hasSourceBundle) {
    return true;
  }
  if (server.updatedAt != null && patch.updatedAt == null) {
    return true;
  }
  return false;
}

/// Determines when a server calendar automation row is fresher than an optimistic patch.
bool shouldCalendarAutomationYieldToServer(
  VideoCalendarAutomation patch,
  VideoCalendarAutomation server,
  bool settled,
) {
  if (server.updatedAt != null &&
      patch.updatedAt != null &&
      server.updatedAt!.isAfter(patch.updatedAt!)) {
    return true;
  }
  if (!settled) return false;
  if (server.status == patch.status) return true;
  if (server.isPosted && !patch.isPosted) return true;
  if (server.updatedAt != null && patch.updatedAt == null) return true;
  return false;
}

final optimisticVideoJobsOverlayForProjectProvider = StateNotifierProvider.family<
    OptimisticOverlayNotifier<VideoRenderJob>,
    OptimisticOverlayState<VideoRenderJob>,
    String>(
  (ref, projectKey) {
    final notifier = OptimisticOverlayNotifier<VideoRenderJob>(
      idOf: (j) => j.id,
      shouldYieldToServer: shouldRenderJobYieldToServer,
    );
    unawaited(_hydratePersistedOptimisticJobs(notifier, projectKey));
    return notifier;
  },
);

String _optJobsPrefsKey(String? projectId) => 'trimqa_opt_video_jobs_${projectId ?? ''}';

Future<void> _hydratePersistedOptimisticJobs(
  OptimisticOverlayNotifier<VideoRenderJob> notifier,
  String projectKey,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_optJobsPrefsKey(projectKey));
    if (raw == null || raw.isEmpty) return;
    final list = jsonDecode(raw);
    if (list is! List) return;
    final now = DateTime.now();
    final surviving = <Map<String, dynamic>>[];
    var modified = false;
    for (final e in list) {
      if (e is! Map) continue;
      final entry = Map<String, dynamic>.from(e);
      final job = VideoRenderJob.fromJson(entry);
      // Expire stale orphaned optimistic entries older than 6 hours so cards don't haunt forever,
      // while failing genuinely interrupted active uploads older than 20 minutes after cold restart.
      final ageMins = job.queuedAt != null ? now.difference(job.queuedAt!).inMinutes : 0;
      if (ageMins > 360) {
        modified = true;
        continue;
      }
      if (job.id.startsWith('opt_render_') && !kIsWeb && Platform.isAndroid) {
        final nativeBatch = await MediaUploadBridge.getPendingJobBatchStatus(job.id);
        if (nativeBatch != null) {
          if (nativeBatch['submitted'] == true || nativeBatch['cancelled'] == true) {
            modified = true;
            continue;
          }
          final nativeErr = nativeBatch['error']?.toString();
          if (nativeErr != null && nativeErr.isNotEmpty) {
            final failedRecover = job.copyWith(
              status: 'FAILED',
              errorMessage: nativeErr,
              progressMessage: 'Upload or creation failed',
            );
            notifier.applyUpsert(failedRecover);
            surviving.add({...entry, 'status': 'FAILED', 'errorMessage': nativeErr});
            modified = true;
            continue;
          }
        }
      }
      final staleLimitMins = (!kIsWeb && Platform.isAndroid) ? 120 : 20;
      if (job.isActive && ageMins >= staleLimitMins && job.id.startsWith('opt_render_')) {
        final failedRecover = job.copyWith(
          status: 'FAILED',
          errorMessage: 'Upload interrupted while app was closed. Retry from Studio.',
          progressMessage: 'Upload interrupted',
        );
        notifier.applyUpsert(failedRecover);
        surviving.add({...entry, 'status': 'FAILED', 'errorMessage': failedRecover.errorMessage});
        modified = true;
        continue;
      }
      notifier.applyUpsert(job);
      surviving.add(entry);
    }
    if (modified) {
      if (surviving.isEmpty) {
        await prefs.remove(_optJobsPrefsKey(projectKey));
      } else {
        await prefs.setString(_optJobsPrefsKey(projectKey), jsonEncode(surviving));
      }
    }
  } catch (_) {}
}

Future<void> _persistOptimisticJob(String? projectId, VideoRenderJob job) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final key = _optJobsPrefsKey(projectId);
    final raw = prefs.getString(key);
    final existing = <Map<String, dynamic>>[];
    if (raw != null && raw.isNotEmpty) {
      final dec = jsonDecode(raw);
      if (dec is List) {
        for (final e in dec) {
          if (e is Map && e['id'] != job.id) {
            existing.add(Map<String, dynamic>.from(e));
          }
        }
      }
    }
    existing.add({
      'id': job.id,
      'projectId': job.projectId,
      'provider': job.provider.apiValue,
      'prompt': job.prompt,
      'status': job.status,
      'progressPercent': job.progressPercent,
      'progressMessage': job.progressMessage,
      'errorMessage': job.errorMessage,
      'queuedAt': job.queuedAt?.toIso8601String(),
    });
    await prefs.setString(key, jsonEncode(existing));
  } catch (_) {}
}

Future<void> _removePersistedOptimisticJob(String? projectId, String tempId) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final key = _optJobsPrefsKey(projectId);
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return;
    final dec = jsonDecode(raw);
    if (dec is! List) return;
    final next = dec.where((e) => e is Map && e['id'] != tempId).toList();
    if (next.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, jsonEncode(next));
    }
  } catch (_) {}
}

/// Default-keyed overlay provider scoped automatically to the active project.
final optimisticVideoJobsOverlayProvider = optimisticVideoJobsOverlayForProjectProvider('');

/// Merged live + optimistic render jobs list watched by Studio & History UI (project-isolated).
final optimisticVideoRenderJobsProvider =
    Provider.autoDispose<AsyncValue<List<VideoRenderJob>>>((ref) {
  final projectKey = ref.watch(activeVideoAgentProjectIdProvider) ?? '';
  final base = ref.watch(videoRenderJobsProvider);
  final overlay = ref.watch(optimisticVideoJobsOverlayForProjectProvider(projectKey));
  final notifier = ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier);
  overlay;
  if (base is AsyncLoading && (overlay.inserted.isNotEmpty || overlay.patches.isNotEmpty)) {
    return AsyncValue.data(notifier.merge(const <VideoRenderJob>[]));
  }
  return base.whenData((list) => notifier.merge(list));
});

final optimisticVideoStylesOverlayForProjectProvider = StateNotifierProvider.family<
    OptimisticOverlayNotifier<VideoAgentEditingStyle>,
    OptimisticOverlayState<VideoAgentEditingStyle>,
    String>(
  (ref, projectKey) => OptimisticOverlayNotifier<VideoAgentEditingStyle>(idOf: (s) => s.id),
);

final optimisticVideoStylesProvider =
    Provider.autoDispose<AsyncValue<List<VideoAgentEditingStyle>>>((ref) {
  final projectKey = ref.watch(activeVideoAgentProjectIdProvider) ?? '';
  final base = ref.watch(videoAgentStylesProvider);
  final overlay = ref.watch(optimisticVideoStylesOverlayForProjectProvider(projectKey));
  final notifier = ref.read(optimisticVideoStylesOverlayForProjectProvider(projectKey).notifier);
  overlay;
  return base.whenData((list) => notifier.merge(list));
});

final optimisticDeletedSkillIdsForProjectProvider =
    StateProvider.family<Set<String>, String>((ref, projectKey) => const <String>{});

final optimisticVideoSkillsProvider =
    Provider.autoDispose<AsyncValue<VideoSkillsCatalog>>((ref) {
  final projectKey = ref.watch(activeVideoAgentProjectIdProvider) ?? '';
  final base = ref.watch(videoAgentSkillsProvider);
  final deletedIds = ref.watch(optimisticDeletedSkillIdsForProjectProvider(projectKey));
  if (deletedIds.isEmpty) return base;
  return base.whenData(
    (cat) => VideoSkillsCatalog(
      skills: cat.skills.where((s) => !deletedIds.contains(s.id)).toList(),
      categories: cat.categories,
    ),
  );
});

final optimisticCalendarAutomationsOverlayProvider = StateNotifierProvider.family<
    OptimisticOverlayNotifier<VideoCalendarAutomation>,
    OptimisticOverlayState<VideoCalendarAutomation>,
    String>(
  (ref, calendarId) => OptimisticOverlayNotifier<VideoCalendarAutomation>(
    idOf: (a) => a.id,
    shouldYieldToServer: shouldCalendarAutomationYieldToServer,
  ),
);

final optimisticCalendarAutomationsProvider = Provider.autoDispose
    .family<AsyncValue<CalendarAutomationOverview>, String>((ref, calendarId) {
  final base = ref.watch(videoAgentCalendarAutomationsProvider(calendarId));
  final overlay = ref.watch(optimisticCalendarAutomationsOverlayProvider(calendarId));
  final notifier = ref.read(optimisticCalendarAutomationsOverlayProvider(calendarId).notifier);
  overlay;
  return base.whenData(
    (overview) => CalendarAutomationOverview(
      calendarId: overview.calendarId,
      projectId: overview.projectId,
      defaultTimezone: overview.defaultTimezone,
      automations: notifier.merge(overview.automations),
      connectedAccounts: overview.connectedAccounts,
    ),
  );
});

/// Entry point when the user taps "2D Animation Video":
/// - First time (no connected engine in THIS project): opens [AgentProviderSheet] so
///   they pick Claude Code or Google Antigravity and sign in for this project.
/// - Returning user in this project: opens [Create2dVideoSheet] directly.
Future<VideoRenderJob?> open2dAnimationFlow(
  BuildContext context,
  WidgetRef ref, {
  String? projectId,
  String? calendarPieceId,
  String? initialPrompt,
  List<String>? initialAttachmentPaths,
  List<VaultItem>? initialLibraryItems,
  String? initialVoiceMode,
  int? initialDurationSec,
  Create2dInputMode? initialInputMode,
  bool navigateToStudioOnSubmit = true,
}) async {
  final router = GoRouter.maybeOf(context);
  final effectiveProjectId = projectId ?? ref.read(activeVideoAgentProjectIdProvider);
  final VideoAgentAccountsSnapshot? cached =
      ref.read(videoAgentAccountsProvider).valueOrNull;
  late VideoAgentAccountsSnapshot snapshot;
  if (cached == null) {
    var done = false;
    BuildContext? dialogCtx;
    final loaderTimer = Timer(const Duration(milliseconds: 120), () {
      if (done || !context.mounted) return;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (dCtx) {
          if (done) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (dCtx.mounted) Navigator.of(dCtx).pop();
            });
          } else {
            dialogCtx = dCtx;
          }
          return const PopScope(
            canPop: false,
            child: Center(
              child: Card(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4)),
                      SizedBox(width: 14),
                      Text('Opening AI 2D Studio...'),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    });

    void closeLoader() {
      done = true;
      loaderTimer.cancel();
      final d = dialogCtx;
      dialogCtx = null;
      if (d != null && d.mounted) {
        Navigator.of(d).pop();
      }
    }

    try {
      // Force a live refresh rather than reading a potentially stale AsyncError future
      snapshot = await ref.refresh(videoAgentAccountsProvider.future);
    } catch (e) {
      closeLoader();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open AI 2D Studio: ${errorText(e)}')),
        );
      }
      return null;
    }
    closeLoader();
  } else {
    snapshot = cached;
    ref.invalidate(videoAgentAccountsProvider);
  }

  if (!context.mounted) return null;

  if (!snapshot.hasConnectedAgent) {
    final connected = await AgentProviderSheet.show(context, projectId: effectiveProjectId);
    if (connected != true || !context.mounted) return null;
    snapshot = await ref.refresh(videoAgentAccountsProvider.future);
    if (!context.mounted || !snapshot.hasConnectedAgent) return null;
  }

  final job = await Create2dVideoSheet.show(
    context,
    snapshot: snapshot,
    projectId: effectiveProjectId,
    calendarPieceId: calendarPieceId,
    initialPrompt: initialPrompt,
    initialAttachmentPaths: initialAttachmentPaths,
    initialLibraryItems: initialLibraryItems,
    initialVoiceMode: initialVoiceMode,
    initialDurationSec: initialDurationSec,
    initialInputMode: initialInputMode,
  );
  if (job != null && navigateToStudioOnSubmit && router != null) {
    final currentPath = router.routerDelegate.currentConfiguration.uri.path;
    if (currentPath != '/studio') {
      navigateToRouter(router, '/studio');
    }
  }
  return job;
}

final Set<String> _cancelledOptimisticSubmissions = <String>{};

/// Marks an in-flight optimistic `opt_render_...` submission as cancelled so background
/// upload completion never submits a duplicate `createJob` request to the server.
void cancelOptimisticVideoSubmission(String tempId, {String? projectId}) {
  if (tempId.isNotEmpty) {
    _cancelledOptimisticSubmissions.add(tempId);
    unawaited(MediaUploadBridge.cancelPendingJobBatch(tempId));
    unawaited(_removePersistedOptimisticJob(projectId, tempId));
  }
}

bool isOptimisticVideoSubmissionCancelled(String tempId) =>
    _cancelledOptimisticSubmissions.contains(tempId);

/// Captures provider dependencies up front so closing [Create2dVideoSheet] immediately
/// runs pending media uploads and job creation safely in the background without losing progress.
VideoRenderJob submit2dVideoOptimisticallyInBackground({
  required VideoAgentApi api,
  required OptimisticOverlayNotifier<VideoRenderJob> overlayNotifier,
  required ActiveTasksNotifier tasksNotifier,
  required VoidCallback invalidateJobs,
  required String prompt,
  required VideoAgentProvider provider,
  required String? projectId,
  required String? calendarPieceId,
  required String? styleId,
  required List<String> skillIds,
  required Map<String, dynamic> instructions,
  required List<UploadedVideoAsset> readyAssets,
  required List<Future<UploadedVideoAsset>> pendingUploads,
  List<Future<List<UploadedVideoAsset>>> pendingUploadBatches = const [],
  List<String> pendingNativeTaskIds = const [],
  required Stream<double>? uploadProgressStream,
}) {
  final tempId = 'opt_render_${DateTime.now().microsecondsSinceEpoch}';
  final hasPending = pendingUploads.isNotEmpty || pendingUploadBatches.isNotEmpty;
  final initialJob = VideoRenderJob(
    id: tempId,
    projectId: projectId,
    provider: provider,
    prompt: prompt,
    status: 'QUEUED',
    progressPercent: hasPending ? 2 : 5,
    progressMessage: hasPending ? 'Uploading media in background...' : 'Starting AI render...',
    queuedAt: DateTime.now(),
  );

  int tempEpoch = overlayNotifier.applyUpsert(initialJob);
  unawaited(_persistOptimisticJob(projectId, initialJob));
  tasksNotifier.upsert(
    ActiveTaskItem(
      id: 'video:$tempId',
      kind: 'video_export',
      projectId: projectId,
      title: 'AI 2D Video',
      stage: initialJob.progressMessage!,
      progress: initialJob.progressPercent,
      status: ActiveTaskStatus.running,
      updatedAt: DateTime.now(),
      route: '/studio',
    ),
    notify: false,
  );

  StreamSubscription<double>? sub;
  if (uploadProgressStream != null) {
    sub = uploadProgressStream.listen((frac) {
      final pct = (frac * 18).round().clamp(1, 18);
      final stage = 'Uploading media (${(frac * 100).round().clamp(0, 100)}%)...';
      tempEpoch = overlayNotifier.applyUpsert(
        initialJob.copyWith(progressPercent: pct, progressMessage: stage),
      );
      tasksNotifier.upsert(
        ActiveTaskItem(
          id: 'video:$tempId',
          kind: 'video_export',
          projectId: projectId,
          title: 'AI 2D Video',
          stage: stage,
          progress: pct,
          status: ActiveTaskStatus.running,
          updatedAt: DateTime.now(),
          route: '/studio',
        ),
        notify: false,
      );
    });
  }

  unawaited(() async {
    try {
      // Arm native Android job-batch chaining before awaiting uploads so even if the user
      // kills/swipes the app mid-upload or turns off their phone, MediaUploadService still
      // finishes uploading chunks and immediately POSTs /video-agent/jobs to the server.
      bool nativeBatchArmed = false;
      if (!kIsWeb &&
          Platform.isAndroid &&
          pendingUploads.isEmpty &&
          pendingNativeTaskIds.isNotEmpty &&
          pendingNativeTaskIds.length == pendingUploadBatches.length) {
        final baseUrl = api.apiBaseUrl;
        final authToken = await api.getCurrentAccessToken();
        if (baseUrl != null && baseUrl.isNotEmpty) {
          nativeBatchArmed = await MediaUploadBridge.attachPendingJobBatch(
            batchId: tempId,
            taskIds: pendingNativeTaskIds,
            readyAssets: readyAssets.map((a) => a.toJson()).toList(),
            createJobUrl: '$baseUrl/api/v1/video-agent/jobs',
            createJobBody: api.buildCreateJobPayload(
              prompt: prompt,
              provider: provider,
              instructions: instructions,
              projectId: projectId,
              calendarPieceId: calendarPieceId,
              skillIds: skillIds,
              styleId: styleId,
            ),
            authToken: authToken,
          );
        }
      }

      final uploaded = <UploadedVideoAsset>[...readyAssets];
      for (final f in pendingUploads) {
        if (isOptimisticVideoSubmissionCancelled(tempId)) {
          await sub?.cancel();
          sub = null;
          tasksNotifier.dismiss('video:$tempId');
          return;
        }
        uploaded.add(await f);
      }
      for (final batchFuture in pendingUploadBatches) {
        if (isOptimisticVideoSubmissionCancelled(tempId)) {
          final activeSub = sub;
          sub = null;
          if (activeSub != null) unawaited(activeSub.cancel());
          tasksNotifier.dismiss('video:$tempId');
          return;
        }
        uploaded.addAll(await batchFuture);
      }
      final activeSub = sub;
      sub = null;
      if (activeSub != null) unawaited(activeSub.cancel());

      if (isOptimisticVideoSubmissionCancelled(tempId)) {
        tasksNotifier.dismiss('video:$tempId');
        return;
      }

      tempEpoch = overlayNotifier.applyUpsert(
        initialJob.copyWith(
          progressPercent: 20,
          progressMessage: 'Sending to AI cloud engine...',
        ),
      );

      VideoRenderJob? created;
      var nativeSubmittedWithoutBody = false;
      if (nativeBatchArmed) {
        for (int poll = 0; poll < 130; poll++) {
          if (isOptimisticVideoSubmissionCancelled(tempId)) {
            tasksNotifier.dismiss('video:$tempId');
            return;
          }
          final status = await MediaUploadBridge.getPendingJobBatchStatus(tempId);
          if (status != null) {
            if (status['submitted'] == true) {
              if (status['createdJobJson'] != null) {
                try {
                  final decoded = jsonDecode(status['createdJobJson'].toString());
                  if (decoded is Map && decoded['job'] is Map) {
                    created = VideoRenderJob.fromJson(Map<String, dynamic>.from(decoded['job'] as Map));
                  }
                } catch (_) {}
              }
              nativeSubmittedWithoutBody = created == null;
              break;
            }
            if (status['cancelled'] == true) {
              tasksNotifier.dismiss('video:$tempId');
              return;
            }
            final batchErr = status['error']?.toString();
            if (batchErr != null && batchErr.isNotEmpty) {
              // e.g. JWT refreshed in Dart while upload ran — fall through to api.createJob()
              break;
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      }

      if (nativeSubmittedWithoutBody) {
        overlayNotifier.rollback(tempId, tempEpoch);
        unawaited(_removePersistedOptimisticJob(projectId, tempId));
        tasksNotifier.dismiss('video:$tempId');
        invalidateJobs();
        return;
      }

      created ??= await api.createJob(
        prompt: prompt,
        provider: provider,
        projectId: projectId,
        calendarPieceId: calendarPieceId,
        styleId: styleId,
        skillIds: skillIds,
        sourceAssets: uploaded,
        instructions: instructions,
      );

      overlayNotifier.rollback(tempId, tempEpoch);
      unawaited(_removePersistedOptimisticJob(projectId, tempId));
      if (isOptimisticVideoSubmissionCancelled(tempId)) {
        tasksNotifier.dismiss('video:$tempId');
        return;
      }
      overlayNotifier.applyServerInsert(created);
      tasksNotifier.dismiss('video:$tempId');
      invalidateJobs();
    } catch (e) {
      await sub?.cancel();
      if (isOptimisticVideoSubmissionCancelled(tempId)) {
        unawaited(_removePersistedOptimisticJob(projectId, tempId));
        tasksNotifier.dismiss('video:$tempId');
        return;
      }
      final msg = errorText(e);
      final failedPatch = initialJob.copyWith(
        status: 'FAILED',
        errorMessage: msg,
        progressMessage: 'Upload or creation failed',
      );
      overlayNotifier.applyUpsert(failedPatch);
      unawaited(_persistOptimisticJob(projectId, failedPatch));
      tasksNotifier.fail('video:$tempId', msg);
    }
  }());

  return initialJob;
}
