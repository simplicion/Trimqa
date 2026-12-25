import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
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
  return ref.read(videoAgentApiProvider).listJobs(projectId: projectId);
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
  return ref.read(videoAgentApiProvider).listCalendarAutomations(calendarId);
});

// ─────────────────────────────────────────────────────────────────────────────
// Project-isolated Optimistic UI overlays — keep render jobs, styles, skills,
// and calendar automations instant on tap and 100% isolated per projectId.
// ─────────────────────────────────────────────────────────────────────────────

final optimisticVideoJobsOverlayForProjectProvider = StateNotifierProvider.family<
    OptimisticOverlayNotifier<VideoRenderJob>,
    OptimisticOverlayState<VideoRenderJob>,
    String>(
  (ref, projectKey) => OptimisticOverlayNotifier<VideoRenderJob>(idOf: (j) => j.id),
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
  (ref, calendarId) =>
      OptimisticOverlayNotifier<VideoCalendarAutomation>(idOf: (a) => a.id),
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
}) async {
  final effectiveProjectId = projectId ?? ref.read(activeVideoAgentProjectIdProvider);
  final VideoAgentAccountsSnapshot? cached =
      ref.read(videoAgentAccountsProvider).valueOrNull;
  late VideoAgentAccountsSnapshot snapshot;
  if (cached == null) {
    try {
      snapshot = await ref.read(videoAgentAccountsProvider.future);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open AI 2D Studio: ${errorText(e)}')),
        );
      }
      return null;
    }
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
  );
}
