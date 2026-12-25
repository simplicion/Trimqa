import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/state/optimistic_ui.dart';
import '../../../core/widgets/common.dart';
import '../data/video_agent_api.dart';
import '../models/video_agent_models.dart';
import '../widgets/agent_provider_sheet.dart';
import '../widgets/create_2d_video_sheet.dart';

final videoAgentApiProvider = Provider<VideoAgentApi>(
  (ref) => VideoAgentApi(ref.watch(apiClientProvider)),
);

final videoAgentAccountsProvider = FutureProvider.autoDispose<VideoAgentAccountsSnapshot>((ref) async {
  return ref.read(videoAgentApiProvider).fetchAccounts();
});

final videoRenderJobsProvider = FutureProvider.autoDispose<List<VideoRenderJob>>((ref) async {
  return ref.read(videoAgentApiProvider).listJobs();
});

final videoAgentSkillsProvider = FutureProvider.autoDispose<VideoSkillsCatalog>((ref) async {
  return ref.read(videoAgentApiProvider).listSkills();
});

final videoAgentStylesProvider = FutureProvider.autoDispose<List<VideoAgentEditingStyle>>((ref) async {
  return ref.read(videoAgentApiProvider).listStyles();
});

final videoAgentCalendarAutomationsProvider =
    FutureProvider.autoDispose.family<CalendarAutomationOverview, String>((ref, calendarId) async {
  return ref.read(videoAgentApiProvider).listCalendarAutomations(calendarId);
});

// ─────────────────────────────────────────────────────────────────────────────
// Optimistic UI overlays — keep render jobs, styles, skills, and calendar
// automations instant on tap and immune to multi-tap or stale poll flicker.
// ─────────────────────────────────────────────────────────────────────────────

final optimisticVideoJobsOverlayProvider = StateNotifierProvider<
    OptimisticOverlayNotifier<VideoRenderJob>,
    OptimisticOverlayState<VideoRenderJob>>(
  (ref) => OptimisticOverlayNotifier<VideoRenderJob>(idOf: (j) => j.id),
);

/// Merged live + optimistic render jobs list watched by Studio & History UI.
final optimisticVideoRenderJobsProvider =
    Provider.autoDispose<AsyncValue<List<VideoRenderJob>>>((ref) {
  final base = ref.watch(videoRenderJobsProvider);
  final overlay = ref.watch(optimisticVideoJobsOverlayProvider);
  final notifier = ref.read(optimisticVideoJobsOverlayProvider.notifier);
  // Ensure provider rebuilds when overlay changes while still using merge helper.
  overlay;
  return base.whenData((list) => notifier.merge(list));
});

final optimisticVideoStylesOverlayProvider = StateNotifierProvider<
    OptimisticOverlayNotifier<VideoAgentEditingStyle>,
    OptimisticOverlayState<VideoAgentEditingStyle>>(
  (ref) => OptimisticOverlayNotifier<VideoAgentEditingStyle>(idOf: (s) => s.id),
);

final optimisticVideoStylesProvider =
    Provider.autoDispose<AsyncValue<List<VideoAgentEditingStyle>>>((ref) {
  final base = ref.watch(videoAgentStylesProvider);
  final overlay = ref.watch(optimisticVideoStylesOverlayProvider);
  final notifier = ref.read(optimisticVideoStylesOverlayProvider.notifier);
  overlay;
  return base.whenData((list) => notifier.merge(list));
});

final optimisticDeletedSkillIdsProvider =
    StateProvider<Set<String>>((ref) => const <String>{});

final optimisticVideoSkillsProvider =
    Provider.autoDispose<AsyncValue<VideoSkillsCatalog>>((ref) {
  final base = ref.watch(videoAgentSkillsProvider);
  final deletedIds = ref.watch(optimisticDeletedSkillIdsProvider);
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
/// - First time (no connected engine): opens [AgentProviderSheet] so they pick
///   Claude Code or Google Antigravity and sign in to their isolated account.
/// - Returning user: opens [Create2dVideoSheet] directly.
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
    // Revalidate in background while opening instantly with warm cache.
    ref.invalidate(videoAgentAccountsProvider);
  }

  if (!context.mounted) return null;

  if (!snapshot.hasConnectedAgent) {
    final connected = await AgentProviderSheet.show(context);
    if (connected != true || !context.mounted) return null;
    snapshot = await ref.refresh(videoAgentAccountsProvider.future);
    if (!context.mounted || !snapshot.hasConnectedAgent) return null;
  }

  return Create2dVideoSheet.show(
    context,
    snapshot: snapshot,
    projectId: projectId,
    calendarPieceId: calendarPieceId,
    initialPrompt: initialPrompt,
    initialAttachmentPaths: initialAttachmentPaths,
    initialVoiceMode: initialVoiceMode,
    initialDurationSec: initialDurationSec,
  );
}
