import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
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
  VideoAgentAccountsSnapshot snapshot;
  try {
    snapshot = await ref.refresh(videoAgentAccountsProvider.future);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open AI 2D Studio: ${errorText(e)}')),
      );
    }
    return null;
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
