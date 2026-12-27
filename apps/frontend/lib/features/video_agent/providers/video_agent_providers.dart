import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/services/active_tasks_service.dart';
import '../../../core/state/optimistic_ui.dart';
import '../../../core/widgets/common.dart';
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
  return ref.read(videoAgentApiProvider).fetchAccounts(projectId: projectId);
});

final videoRenderJobsProvider = FutureProvider.autoDispose<List<VideoRenderJob>>((ref) async {
  final projectId = ref.watch(activeVideoAgentProjectIdProvider);
  final list = await ref.read(videoAgentApiProvider).listJobs(projectId: projectId);
  final projectKey = projectId ?? '';
  scheduleMicrotask(() {
    try {
      ref.read(optimisticVideoJobsOverlayForProjectProvider(projectKey).notifier).pruneReconciled(list);
    } catch (_) {}
  });
  return list;
});

final videoAgentSkillsProvider = FutureProvider.autoDispose<VideoSkillsCatalog>((ref) async {
  final projectId = ref.watch(activeVideoAgentProjectIdProvider);
  return ref.read(videoAgentApiProvider).listSkills(projectId: projectId);
});

final videoAgentStylesProvider = FutureProvider.autoDispose<List<VideoAgentEditingStyle>>((ref) async {
  final projectId = ref.watch(activeVideoAgentProjectIdProvider);
  return ref.read(videoAgentApiProvider).listStyles(projectId: projectId);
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
  (ref, projectKey) => OptimisticOverlayNotifier<VideoRenderJob>(
    idOf: (j) => j.id,
    shouldYieldToServer: shouldRenderJobYieldToServer,
  ),
);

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
  String? initialVoiceMode,
  int? initialDurationSec,
  Create2dInputMode? initialInputMode,
}) async {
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

  return Create2dVideoSheet.show(
    context,
    snapshot: snapshot,
    projectId: effectiveProjectId,
    calendarPieceId: calendarPieceId,
    initialPrompt: initialPrompt,
    initialAttachmentPaths: initialAttachmentPaths,
    initialVoiceMode: initialVoiceMode,
    initialDurationSec: initialDurationSec,
    initialInputMode: initialInputMode,
  );
}

final Set<String> _cancelledOptimisticSubmissions = <String>{};

/// Marks an in-flight optimistic `opt_render_...` submission as cancelled so background
/// upload completion never submits a duplicate `createJob` request to the server.
void cancelOptimisticVideoSubmission(String tempId) {
  if (tempId.isNotEmpty) {
    _cancelledOptimisticSubmissions.add(tempId);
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

      final created = await api.createJob(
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
        tasksNotifier.dismiss('video:$tempId');
        return;
      }
      final msg = errorText(e);
      overlayNotifier.applyUpsert(
        initialJob.copyWith(
          status: 'FAILED',
          errorMessage: msg,
          progressMessage: 'Upload or creation failed',
        ),
      );
      tasksNotifier.fail('video:$tempId', msg);
    }
  }());

  return initialJob;
}
